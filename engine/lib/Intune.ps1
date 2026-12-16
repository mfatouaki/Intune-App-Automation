. (Join-Path $PSScriptRoot 'Intune.Content.ps1')
. (Join-Path $PSScriptRoot 'Intune.Reports.ps1')
. (Join-Path $PSScriptRoot 'Intune.Relationships.ps1')
. (Join-Path $PSScriptRoot 'Intune.Retention.ps1')
function Import-AFGraphModule {
    $modules = Join-Path $script:AFRoot 'tools\PowerShellModules'
    if (Test-Path -LiteralPath $modules) { $env:PSModulePath = $modules + ';' + $env:PSModulePath }
    $module = Get-Module -ListAvailable Microsoft.Graph.Authentication | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $module -or $module.Version -lt [Version]'2.0') { throw 'Microsoft.Graph.Authentication is missing. Run Prepare-Tools.cmd.' }
    Import-Module $module.Path -ErrorAction Stop
}
function Get-AFCertificate($Connection) {
    $thumb = ([string]$Connection.certificateThumbprint).Replace(' ','')
    if ($thumb -notmatch '^[a-fA-F0-9]{40}$') { throw 'Invalid certificate thumbprint.' }
    $cert = Get-Item -LiteralPath ('Cert:\LocalMachine\My\' + $thumb) -ErrorAction SilentlyContinue
    if (-not $cert -or -not $cert.HasPrivateKey -or $cert.NotBefore.ToUniversalTime() -gt [DateTime]::UtcNow -or $cert.NotAfter.ToUniversalTime() -le [DateTime]::UtcNow) { throw 'A valid certificate with a private key is required in LocalMachine\My, accessible to the account running this tool.' }
    return $cert
}
function Disconnect-AFIntune {
    try {
        if (Get-Command Get-MgContext -ErrorAction SilentlyContinue) {
            if (Get-MgContext) { Disconnect-MgGraph | Out-Null }
        }
    } finally {
        if (Get-Variable AFGraphSecretCredential -Scope Script -ErrorAction SilentlyContinue) {
            if ($script:AFGraphSecretCredential) { $script:AFGraphSecretCredential.Password.Dispose() }
            $script:AFGraphSecretCredential=$null
        }
    }
}
function Connect-AFIntune([switch]$DelegatedTest) {
    $connection = (Get-AFConfig).connection
    if ($connection.tenantId -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$') { throw 'An authorized tenant GUID is required.' }
    Import-AFGraphModule
    Disconnect-AFIntune
    Set-MgRequestContext -MaxRetry 0 -ClientTimeout 120 | Out-Null
    try {
    if ($DelegatedTest) {
        Connect-MgGraph -TenantId $connection.tenantId -Scopes 'DeviceManagementApps.ReadWrite.All','Group.Read.All' -ContextScope Process -Environment Global -NoWelcome -ErrorAction Stop | Out-Null
    } else {
        if ($connection.clientId -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$') { throw 'Application registration GUID required.' }
        if ((Get-AFAuthenticationMethod $connection) -eq 'secret') {
            $credential=Get-AFClientSecretCredential $connection
            try {
                try {
                    Connect-MgGraph -TenantId $connection.tenantId -ClientSecretCredential $credential -ContextScope Process -Environment Global -NoWelcome -ErrorAction Stop | Out-Null
                    # Graph acquires/refreshes tokens lazily. The SDK retains the
                    # credential; disposing it here breaks the very first GET.
                    # Keep only SecureString-backed credentials for this session.
                    $script:AFGraphSecretCredential=$credential
                    $credential=$null
                }
                catch {
                    $code=[regex]::Match($_.Exception.Message,'AADSTS\d+').Value
                    throw ('Client-secret authentication failed. '+$code+' Check secret Value, expiration, tenant ID, client ID, administrator consent and network access.')
                }
            } finally { if ($credential) { $credential.Password.Dispose() } }
        } else {
            $certificate = Get-AFCertificate $connection
            Connect-MgGraph -TenantId $connection.tenantId -ClientId $connection.clientId -Certificate $certificate -ContextScope Process -Environment Global -NoWelcome -ErrorAction Stop | Out-Null
        }
    }
    $context = Assert-AFGraphContext
    Write-AFAudit 'intune-connected' $connection.tenantId $(if ($DelegatedTest) { 'Interactive account for manual testing.' } else { 'App Registration with '+(Get-AFAuthenticationMethod $connection)+'.' })
    return @{ connected = $true; mode = [string]$context.AuthType; tenantId = $context.TenantId; account = $context.Account }
    } catch { Disconnect-AFIntune; throw }
}
function Assert-AFGraphContext {
    $connection = (Get-AFConfig).connection
    $context = Get-MgContext
    if (-not $context -or $context.ContextScope -ne 'Process' -or $context.Environment -ne 'Global' -or $context.TenantId -ine $connection.tenantId -or $context.AuthType -notin @('AppOnly','Delegated') -or ($context.AuthType -eq 'AppOnly' -and $context.ClientId -ine $connection.clientId)) { throw 'Connect to the configured tenant before performing an Intune operation.' }
    if ($context.AuthType -eq 'Delegated' -and $context.Scopes -notcontains 'DeviceManagementApps.ReadWrite.All') { throw 'Missing DeviceManagementApps.ReadWrite.All permission.' }
    return $context
}
function Invoke-AppForgeGraph([string]$Method,[string]$Path,$Body = $null) {
    $null = Assert-AFGraphContext
    if ($Method -notin @('GET','POST','PATCH','DELETE') -or $Path -notmatch '^/(v1\.0|beta)/(deviceAppManagement/mobileApps(?:/[^?#]*)?|groups(?:/[a-fA-F0-9-]{36})?)(?:\?[^#]*)?$' -or $Path.Length -gt 4000) { throw 'Graph route is outside the approved connector.' }
    $params = @{ Method = $Method; Uri = 'https://graph.microsoft.com' + $Path; OutputType = 'PSObject'; ErrorAction = 'Stop' }
    if ($null -ne $Body) { $params.Body = $Body | ConvertTo-Json -Depth 35 -Compress; $params.ContentType = 'application/json' }
    try { return Invoke-MgGraphRequest @params }
    catch {
        $status = ''
        foreach ($name in @('ResponseStatusCode','StatusCode')) {
            $property = $_.Exception.PSObject.Properties[$name]
            if ($property -and $property.Value) { $status = [string]$property.Value; break }
        }
        if (-not $status -and $_.Exception.Response) { $status = [string]$_.Exception.Response.StatusCode }
        $details = if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $_.ErrorDetails.Message } else { $_.Exception.Message }
        # Do not expose tokens or whole HTTP headers in the interface.
        $details = $details -replace '(?i)Bearer\s+[^\s"<>]+', 'Bearer [redacted]'
        if ($details.Length -gt 2500) { $details = $details.Substring(0,2500) }
        $hint = if ($Method -eq 'GET') { 'Read-only: no deployment requested. Check Intune licensing, permissions and tenant restrictions.' } else { 'Change not confirmed: check the audit log and reconcile before retrying.' }
        throw ('Microsoft Graph ' + $Method + $(if ($status) { ' / HTTP ' + $status } else { '' }) + "`r`n" + $details + "`r`n" + $hint)
    }
}
function Get-AFGraphCollection([string]$Path,[int]$MaximumPages = 100) {
    $initial = [Uri]('https://graph.microsoft.com' + $Path)
    $items = [Collections.Generic.List[object]]::new()
    $next = $Path
    for ($page = 0; $next -and $page -lt $MaximumPages; $page++) {
        $response = Invoke-AppForgeGraph GET $next
        if ($null -eq (Get-AppForgeProperty $response 'value')) { throw 'Invalid Graph response: missing value collection. Do not interpret this as an empty list.' }
        foreach ($item in (Get-AppForgeProperty $response 'value' @())) { $items.Add($item) }
        $link = [string](Get-AppForgeProperty $response '@odata.nextLink' '')
        $next = ''
        if ($link) {
            $uri = [Uri]$link
            if ($uri.Scheme -ne 'https' -or $uri.DnsSafeHost -ne 'graph.microsoft.com' -or $uri.Port -ne 443 -or $uri.UserInfo -or $uri.Fragment -or $uri.AbsolutePath -cne $initial.AbsolutePath) { throw 'Unapproved Graph pagination link.' }
            $next = $uri.PathAndQuery
        }
    }
    if ($next) { throw 'Intune list incomplete: pagination limit reached. No changes made.' }
    return ,@($items.ToArray())
}
function Set-AppForgeGraphProgress([string]$Stage,[string]$Message,[int]$Percent = 0) {
    if ($script:AFPublishJob) { Set-AFJob $script:AFPublishJob 'running' $Stage $Message }
}
function Get-AFIntuneAppOrNull([string]$Id) {
    # Only a confirmed HTTP 404 means deleted; any other failure stays an error.
    try { return Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/' + $Id) }
    catch { if ($_.Exception.Message -match '^Microsoft Graph GET / HTTP (NotFound|404)\b') { return $null }; throw }
}
function Set-AFPublication([string]$Id,[string]$Phase,[string]$Message,[hashtable]$Fields = @{}) {
    $columns = @('phase=@phase','message=@message'); $params = @{ id = $Id; phase = $Phase; message = $Message }
    foreach ($name in $Fields.Keys) {
        if ($name -notin @('app_id','content_version','content_file_id','assignment_id','completed_at')) { throw 'Unsupported log field.' }
        $columns += $name + '=@' + $name; $params[$name] = $Fields[$name]
    }
    $null = Invoke-AFDb ('UPDATE publications SET ' + ($columns -join ',') + ' WHERE id=@id') $params
}
function New-AFIntuneBody($Release,[string]$Marker,$Content) {
    $m = $Release.manifest; $app = $m.app; Assert-AppForgeNativeDeployment $app
    $restart=[string](Get-AppForgeProperty $app 'restartBehavior' 'basedOnReturnCode')
    if ($restart -notin @('basedOnReturnCode','allow','force','suppress')) {throw 'Invalid restart behavior.'}
    # Intune owns restart notifications and reminders. Our close-app gate does
    # not override the application's configured restart policy or return codes.
    # Intune rejects displayName on detection-script rules (it is requirement-only).
    $rules = @(@{ '@odata.type' = '#microsoft.graph.win32LobAppPowerShellScriptRule'; ruleType = 'detection'; enforceSignatureCheck = $false; runAs32Bit = ((Get-AppForgeProperty $app 'architecture' 'x64') -eq 'x86'); scriptContent = [Convert]::ToBase64String([IO.File]::ReadAllBytes($m.detectionPath)); operationType = 'notConfigured'; operator = 'notConfigured' })
    if((Get-AppForgeProperty $app 'detectionOutput' 'script') -eq 'native' -and -not @(Get-AppForgeProperty $m 'patchCodes' @()|ForEach-Object {$_}).Count){
        $rulePath=Join-Path ([IO.Path]::GetDirectoryName($m.detectionPath)) 'detection-rule.json'
        if([IO.File]::Exists($rulePath)){$rules=@([IO.File]::ReadAllText($rulePath)|ConvertFrom-Json)}
        # An anchored vendor-registration search still requires script detection.
    }
    $codes = @(@{ returnCode = 0; type = 'success' },@{ returnCode = 1618; type = 'retry' },@{ returnCode = 1641; type = 'hardReboot' },@{ returnCode = 3010; type = 'softReboot' })
    if ($Content.setupFile -cnotin @('Install-Application.cmd','Install-AppForge.cmd')) { throw 'Unrecognized native installation launcher. Rebuild legacy toolkit packages.' }
    $installCommand='cmd.exe /d /c '+$Content.setupFile
    $uninstallCommand='cmd.exe /d /c '+$Content.setupFile.Replace('Install-','Uninstall-')
    $optionApp=$app|ConvertTo-Json -Depth 30|ConvertFrom-Json
    $iconFile=[string](Get-AppForgeProperty $m 'iconFile' '')
    if($iconFile){$optionApp|Add-Member iconPath $iconFile -Force}
    $options=Get-AFAppOptions $optionApp
    if($options.userExperience.enabled){$codes+=@{returnCode=1707;type='success'}}
    $os=@{}
    if($options.minimumOS -like 'v11_*'){
        $os['v10_1809']=$true
        $builds=@{v11_21H2=22000;v11_22H2=22621;v11_23H2=22631;v11_24H2=26100}
        $scriptContent=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('Write-Output ([Environment]::OSVersion.Version.Build)'))
        $rules+=@{'@odata.type'='#microsoft.graph.win32LobAppPowerShellScriptRule';ruleType='requirement';displayName='Minimum Windows build';runAsAccount='system';enforceSignatureCheck=$false;runAs32Bit=$false;scriptContent=$scriptContent;operationType='integer';operator='greaterThanOrEqual';comparisonValue=[string]$builds[$options.minimumOS]}
    }else{$os[$options.minimumOS]=$true}
    if($options.updateOnly){
        # Update-only: Intune offers the package only where the product is already installed (any version).
        $requirePath=Join-Path ([IO.Path]::GetDirectoryName($m.detectionPath)) 'Require-Installed.ps1'
        $manifestFiles=Get-AppForgeProperty $m 'files' @()
        $listed=@($manifestFiles|Where-Object {$_.relative -ceq 'Require-Installed.ps1'})
        if(-not [IO.File]::Exists($requirePath) -or $listed.Count -ne 1 -or (Get-FileHash -LiteralPath $requirePath -Algorithm SHA256).Hash -ine $listed[0].sha256){throw 'Update-only needs a verified installed-product check in this release: prepare the package again (MSI installers without an UpgradeCode are not supported).'}
        $rules+=@{'@odata.type'='#microsoft.graph.win32LobAppPowerShellScriptRule';ruleType='requirement';displayName='Already installed (update only)';runAsAccount=$(if((Get-AFRunAsAccount $app) -eq 'user'){'user'}else{'system'});enforceSignatureCheck=$false;runAs32Bit=((Get-AppForgeProperty $app 'architecture' 'x64') -eq 'x86');scriptContent=[Convert]::ToBase64String([IO.File]::ReadAllBytes($requirePath));operationType='integer';operator='equal';comparisonValue='1'}
    }
    $body=@{ '@odata.type' = '#microsoft.graph.win32LobApp'; displayName = $app.name + ' ' + $m.version; displayVersion = $m.version; description = $app.description; publisher = $app.vendor; notes = $Marker; fileName = $Content.name; setupFilePath = $Content.setupFile; installCommandLine = $installCommand; uninstallCommandLine = $uninstallCommand; applicableArchitectures = $(if($options.architecture -eq 'arm64'){'none'}elseif($options.architecture -eq 'x86'){'x86,x64'}else{$options.architecture}); allowedArchitectures=$(if($options.architecture -eq 'x86'){'x86,x64'}else{$options.architecture}); minimumSupportedOperatingSystem = $os; installExperience = @{ runAsAccount = (Get-AFRunAsAccount $app); deviceRestartBehavior = $restart }; rules = $rules; returnCodes = $codes }
    if($options.userExperience.enabled -and $options.userExperience.policy.mode -ceq 'notify' -and @($options.deferIfRunning).Count){
        $body.installExperience.maxRunTimeInMinutes=[Math]::Max(120,$options.userExperience.timeoutMinutes+15)
    }
    if($options.icon){$body.largeIcon=$options.icon}
    return $body
}
function Invoke-AFPublish([string]$ReleaseId,[string]$AutomaticPolicyId = '') {
    $lock = Enter-AFEngine; $jobId = ''; $publicationId = ''
    try {
        $release = Get-AFRelease $ReleaseId -Verify
        $approval = Get-AFApproval $ReleaseId
        $app = Get-AFApp $release.app_id
        Assert-AFVersionAllowed $app.id $release.version
        $resolved=Get-AppForgeProperty $release.manifest 'resolvedApplication' $app
        Assert-AFProfileContract $resolved $release.version
        if ($app.suspended -or (Get-AFApp $release.app_id).suspended) { throw 'Application is paused.' }
        $targets=Get-AFAssignments $app
        if (-not @($targets|Where-Object {-not $_.exclude}).Count) { throw 'Choose at least one included group before publication. Packaging does not require groups.' }
        $deploymentHash=Get-AFDeploymentHash $app
        $context = Assert-AFGraphContext
        if ($AutomaticPolicyId) {
            $policy = Get-AFAutomationPolicy $release.app_id -RequireEnabled
            if ($policy.id -cne $AutomaticPolicyId -or $context.AuthType -ne 'AppOnly' -or $policy.configuration_sha256 -ine (Get-AFAppHash $app)) { throw 'Automation policy changed or identity is not app-only: publication blocked.' }
        }
        if ((Get-AFRows 'SELECT id FROM publications WHERE release_id=@release' @{ release = $ReleaseId }).Count) { throw 'This version already has a publication attempt. Reconcile instead of creating a duplicate app.' }
        foreach($target in $targets){
            $group = Invoke-AppForgeGraph GET ('/v1.0/groups/' + $target.groupId + '?$select=id,displayName,securityEnabled')
            if ($group.id -ine $target.groupId -or $group.securityEnabled -ne $true) { throw ('Security group not confirmed: '+$target.groupId) }
        }
        $targetId = [string]$app.supersededAppId
        # Automated versions follow the latest confirmed publication of this
        # application, rather than repeatedly targeting the initial app GUID.
        if ($AutomaticPolicyId) { $targetId = '' }
        if (-not $targetId) {
            $prior = Get-AFRows "SELECT p.app_id FROM publications p JOIN releases r ON r.id=p.release_id WHERE r.app_id=@app AND p.tenant_id=@tenant AND p.phase='published-pilot' ORDER BY p.completed_at DESC LIMIT 1" @{ app = $release.app_id; tenant = $context.TenantId }
            if ($prior.Count) { $targetId = [string]$prior[0]['app_id'] }
        }
        if ($targetId) {
            $target = Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/' + $targetId)
            if ($target.id -ine $targetId -or (Get-AppForgeProperty $target '@odata.type') -ne '#microsoft.graph.win32LobApp' -or $target.publisher -ine $app.vendor -or (Get-AppForgeProperty $target.installExperience 'runAsAccount') -ne (Get-AFRunAsAccount $app)) { throw 'Incompatible superseded app: install context or publisher differs. Review the app ID.' }
            $queue = [Collections.Generic.Queue[string]]::new(); $queue.Enqueue($targetId); $visited = @{}
            while ($queue.Count) {
                $node = $queue.Dequeue()
                if ($visited.ContainsKey($node)) { continue }
                $visited[$node] = $true
                if ($visited.Count + 1 -gt 10) { throw 'The new version would exceed ten supersedence nodes. Review the Intune chain before publication.' }
                $relations = Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/' + $node + '/relationships')
                foreach ($relation in $relations) {
                    if ((Get-AppForgeProperty $relation '@odata.type') -ne '#microsoft.graph.mobileAppSupersedence' -or $relation.targetId -ieq $node -or ((Get-AppForgeProperty $relation 'sourceId') -and $relation.sourceId -ine $node)) { continue }
                    if ($relation.targetId -notmatch '^[a-fA-F0-9-]{36}$') { throw 'Inconsistent supersedence chain.' }
                    $queue.Enqueue([string]$relation.targetId)
                }
            }
        }
        Assert-AFNoUnresolvedDependencyUpdates $app.id
        $dependencies=Resolve-AFIntuneDependencies $app
        Test-AFDependencyGraph $app $dependencies
        $jobId = New-AFJob $release.app_id 'publish'; $script:AFPublishJob = $jobId
        $script:AppForgeShared = @{ shutdown = $false }
        $publicationId = [Guid]::NewGuid().ToString('N')
        $marker = 'IntuneAppAutomation/' + (Get-AFConfig).instanceId + '/' + $ReleaseId
        $work = Assert-AppForgePath (Join-Path $script:AppForgeRoot ('uploads\' + $publicationId))
        $null = New-Item -ItemType Directory -Path $work
        $build = @{ packagePath = $release.manifest.packagePath; manifest = @{ packageSha256 = $release.package_sha256 }; recipe = $app }
        $content = Read-AppForgeIntunePackage $build $work
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
            (New-AFDbOperation "INSERT INTO publications(id,release_id,approval_id,tenant_id,marker,phase,superseded_app_id,pilot_group_id,intent,started_at,message) VALUES(@id,@release,@approval,@tenant,@marker,'create-requested',@target,@group,@intent,@at,'Creation nouvelle app sans affectation demandee')" @{ id = $publicationId; release = $ReleaseId; approval = $approval.id; tenant = $context.TenantId; marker = $marker; target = $targetId; group = $app.pilotGroupId; intent = $app.intent; at = [DateTime]::UtcNow.ToString('o') }),
            (New-AFAuditOperation 'publication-requested' $ReleaseId 'New Win32 app, then assignments to selected groups.'),
            (New-AFDbOperation 'INSERT INTO publication_dependency_plans(publication_id,plan,updated_at) VALUES(@publication,@plan,@at)' @{publication=$publicationId;plan=(ConvertTo-Json -InputObject @($dependencies) -Depth 8 -Compress);at=[DateTime]::UtcNow.ToString('o')})))
        # Persist the entire selected plan before ANY remote mutation. Exclusions
        # are sent first so inclusion cannot briefly precede its protection.
        $targetOperations=foreach($target in $targets){New-AFDbOperation 'INSERT INTO publication_targets(publication_id,group_id,intent,exclude) VALUES(@publication,@group,@intent,@exclude)' @{publication=$publicationId;group=$target.groupId;intent=$target.intent;exclude=[int]$target.exclude}}
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@($targetOperations))
        $created = Invoke-AppForgeGraph POST '/beta/deviceAppManagement/mobileApps' (New-AFIntuneBody $release $marker $content)
        if ($created.id -notmatch '^[a-fA-F0-9-]{36}$') { throw 'Intune app creation not confirmed.' }
        $newId = [string]$created.id
        Set-AFPublication $publicationId 'app-created' 'App created without assignments.' @{ app_id = $newId }
        $base = '/v1.0/deviceAppManagement/mobileApps/' + $newId + '/microsoft.graph.win32LobApp/contentVersions'
        Set-AFPublication $publicationId 'content-requested' 'Content creation requested.'
        $version = Invoke-AppForgeGraph POST $base @{}
        if ($version.id -notmatch '^\d{1,12}$') { throw 'Intune content version not confirmed.' }
        Set-AFPublication $publicationId 'file-requested' 'File creation requested.' @{ content_version = [string]$version.id }
        $file = Invoke-AppForgeGraph POST ($base + '/' + $version.id + '/files') @{ '@odata.type' = '#microsoft.graph.mobileAppContentFile'; name = $content.name; size = [long]$content.size; sizeEncrypted = [long]$content.sizeEncrypted; manifest = $null; isDependency = $false }
        if ($file.id -notmatch '^[a-fA-F0-9-]{36}$') { throw 'Intune content file not confirmed.' }
        Set-AFPublication $publicationId 'upload' 'Uploading encrypted content.' @{ content_file_id = [string]$file.id }
        $filePath = $base + '/' + $version.id + '/files/' + $file.id
        $storage = Wait-AppForgeIntuneFile $filePath 'azureStorageUriRequestSuccess'
        Send-AppForgeEncryptedContent ([string]$storage.azureStorageUri) $content.path
        Set-AFPublication $publicationId 'commit-requested' 'Content validation requested.'
        $null = Invoke-AppForgeGraph POST ($filePath + '/commit') @{ fileEncryptionInfo = $content.encryption }
        $null = Wait-AppForgeIntuneFile $filePath 'commitFileSuccess'
        Set-AFPublication $publicationId 'activate-requested' 'Activating content for the new app only.'
        $null = Invoke-AppForgeGraph PATCH ('/beta/deviceAppManagement/mobileApps/' + $newId) @{ '@odata.type' = '#microsoft.graph.win32LobApp'; committedContentVersion = [string]$version.id }
        $active = Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/' + $newId)
        if ($active.committedContentVersion -ne [string]$version.id -or $active.displayVersion -ne $release.version) { throw 'Content activation not confirmed; no groups assigned.' }
        if ($targetId) {
            Set-AFPublication $publicationId 'supersedence-requested' 'Supersedence relationship requested.'
            $null = Set-AFIntuneSupersedence $newId $targetId $app.uninstallPrevious
            $relations = Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/' + $newId + '/relationships')
            if (-not @($relations | Where-Object { $_.targetId -ine $null -and $_.targetId -ieq $targetId -and (Get-AppForgeProperty $_ '@odata.type') -eq '#microsoft.graph.mobileAppSupersedence' }).Count) { throw 'Supersedence not confirmed; no assignments created.' }
        }
        Set-AFIntuneDependencies $newId $dependencies
        # Recheck approval and bytes immediately before making the app installable.
        $null = Get-AFApproval $ReleaseId
        Set-AFPublication $publicationId 'assign-requested' 'Selected assignments requested.'
        $assignmentPath='/beta/deviceAppManagement/mobileApps/'+$newId+'/assignments'
        foreach($target in @($targets|Sort-Object exclude -Descending)){
            $null=Get-AFApproval $ReleaseId
            if((Get-AFDeploymentHash (Get-AFApp $release.app_id)) -ine $deploymentHash){throw 'Groups changed during publication: stopped; reconciliation required.'}
            $assignment=Invoke-AppForgeGraph POST $assignmentPath (New-AFAssignmentBody $target)
            if(-not $assignment.id){throw 'Assignment not confirmed; no automatic retry.'}
            $null=Invoke-AFDb 'UPDATE publication_targets SET assignment_id=@assignment WHERE publication_id=@publication AND group_id=@group' @{assignment=[string]$assignment.id;publication=$publicationId;group=$target.groupId}
        }
        $remote=Get-AFGraphCollection $assignmentPath
        foreach($target in (Get-AFPublicationTargets ([PSCustomObject]@{id=$publicationId}))){
            if(@($remote|Where-Object {$_.id -ceq $target.id -and (Test-AFAssignmentMatch $_ $target)}).Count -ne 1){throw 'Assignment could not be verified. Reconciliation required.'}
        }
        if(-not (Test-AFDependencyRelationships (Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/'+$newId+'/relationships')) $dependencies)){throw 'Dependency verification failed.'}
        Set-AFPublication $publicationId 'published-pilot' 'Publication confirmed for selected groups; monitor installation in Intune.' @{ assignment_id = [string]$assignment.id; completed_at = [DateTime]::UtcNow.ToString('o') }
        Set-AFJob $jobId 'completed' 'published-pilot' 'Publication completed: only the configured groups and intents were applied.' $ReleaseId
        Write-AFAudit 'published-pilot' $ReleaseId ('New Intune object ' + $newId)
        $result = @{ appId = $newId; assignments=$targets; pilotGroupId = $app.pilotGroupId; productionAssigned = $false }
    } catch {
        if ($jobId) { Set-AFJob $jobId 'uncertain' 'reconcile-required' 'Publication not confirmed. Reconcile before taking further action.' $ReleaseId; Write-AFAudit 'publication-uncertain' $ReleaseId 'Check Intune objects and the audit log; no automatic retry.' }
        throw
    } finally { $script:AFPublishJob = ''; $lock.Dispose() }
    try{$followed=Sync-AFTrackedDependents $release.app_id;$result.dependenciesUpdated=$followed.updated}
    catch{$result.dependenciesUpdateError=$_.Exception.Message;Write-AFAudit 'tracked-dependency-follow-up' $release.app_id $_.Exception.Message}
    if ($targetId) {
        # Groups move to the new version so Company Portal lists it alone; supersedence upgrades existing installs.
        # Runs after the lock is released (Remove-AFSelectedAssignments takes it); a failure keeps the old groups and is reported.
        try {
            $previous = Get-AFRows "SELECT release_id FROM publications WHERE app_id=@app AND phase='published-pilot'" @{ app = $targetId }
            foreach ($row in $previous) { $null = Remove-AFSelectedAssignments ([string]$row['release_id']) -KeepAutomation }
            $result.previousAssignmentsRemoved = $previous.Count
        } catch {
            $result.previousAssignmentsError = $_.Exception.Message
            Write-AFAudit 'previous-assignments-kept' $ReleaseId $_.Exception.Message
        }
    }
    return $result
}
function Get-AFIntuneGroups {
    $groups=Get-AFGraphCollection '/v1.0/groups?$select=id,displayName,securityEnabled&$filter=securityEnabled eq true&$top=100'
    $tenant=(Get-AFConfig).connection.tenantId
    foreach ($group in $groups) {
        if ($group.id -match '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$' -and $group.displayName) {
            $null=Invoke-AFDb 'INSERT INTO group_labels(tenant_id,id,display_name,checked_at) VALUES(@tenant,@id,@name,@at) ON CONFLICT(tenant_id,id) DO UPDATE SET display_name=excluded.display_name,checked_at=excluded.checked_at' @{tenant=$tenant;id=$group.id;name=$group.displayName;at=[DateTime]::UtcNow.ToString('o')}
        }
    }
    return ,$groups
}
function Remove-AFPilotAssignment([string]$ReleaseId) {
    $owned=Get-AFRows 'SELECT t.publication_id FROM publication_targets t JOIN publications p ON p.id=t.publication_id WHERE p.release_id=@release' @{release=$ReleaseId}
    if($owned.Count){return Remove-AFSelectedAssignments $ReleaseId}
    $lock=Enter-AFEngine; $actionId=''; $publication=$null
    try {
        $context=Assert-AFGraphContext
        $rows=Get-AFRows 'SELECT * FROM publications WHERE release_id=@release AND tenant_id=@tenant' @{release=$ReleaseId;tenant=$context.TenantId}
        if ($rows.Count -ne 1 -or -not $rows[0]['app_id'] -or -not $rows[0]['assignment_id']) { throw 'A published, tracked assignment is required.' }
        $publication=[PSCustomObject]$rows[0]
        $base='/beta/deviceAppManagement/mobileApps/'+$publication.app_id
        $app=Invoke-AppForgeGraph GET $base
        if ((Get-AppForgeProperty $app 'notes' '') -cne $publication.marker) { throw 'Ownership marker not confirmed. Nothing removed.' }
        $assignments=Get-AFGraphCollection ($base+'/assignments')
        $matching=@($assignments|Where-Object { $_.id -ceq $publication.assignment_id })
        if ($matching.Count -ne 1 -or $matching[0].target.groupId -ine $publication.pilot_group_id -or $matching[0].intent -ine $publication.intent) { throw 'Assignment missing or changed in Intune: reconcile before attempting removal.' }
        $actionId=[Guid]::NewGuid().ToString('N'); $at=[DateTime]::UtcNow.ToString('o')
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
            (New-AFDbOperation "INSERT INTO deployment_actions(id,publication_id,kind,state,requested_by,requested_at,message) VALUES(@id,@publication,'remove-pilot','requested',@actor,@at,'Removing this tracked assignment only')" @{id=$actionId;publication=$publication.id;actor=Get-AFActor;at=$at}),
            (New-AFDbOperation 'UPDATE automation_policies SET enabled=0,changed_at=@at WHERE app_id=@app' @{at=$at;app=(Get-AFRelease $ReleaseId).app_id}),
            (New-AFAuditOperation 'pilot-removal-requested' $ReleaseId ('Assignment '+$publication.assignment_id+'; no other groups were changed.'))))
        $null=Invoke-AppForgeGraph DELETE ($base+'/assignments/'+[Uri]::EscapeDataString($publication.assignment_id))
        $remaining=Get-AFGraphCollection ($base+'/assignments')
        if (@($remaining|Where-Object {$_.id -ceq $publication.assignment_id}).Count) { throw 'Removal not confirmed.' }
        Set-AFPublication $publication.id 'pilot-removed' 'Tracked assignment removed. Intune application and other assignments preserved.'
        $null=Invoke-AFDb "UPDATE deployment_actions SET state='completed',completed_at=@at,message='Retrait pilote confirme' WHERE id=@id" @{id=$actionId;at=[DateTime]::UtcNow.ToString('o')}
        Write-AFAudit 'pilot-removed' $ReleaseId 'Automation disabled. No uninstall performed and no other groups changed.'
        return @{removed=$true;appId=$publication.app_id;pilotGroupId=$publication.pilot_group_id}
    } catch {
        if ($actionId) {
            Set-AFPublication $publication.id 'pilot-removal-uncertain' 'Removal not confirmed. Reconcile before retrying.'
            $null=Invoke-AFDb "UPDATE deployment_actions SET state='uncertain',message='Removal not confirmed; no automatic retry' WHERE id=@id" @{id=$actionId}
        }
        throw
    } finally { $lock.Dispose() }
}
function Get-AFIntuneApps { return Get-AFGraphCollection '/beta/deviceAppManagement/mobileApps?$top=100' }
function Get-AFPublicationReport([string]$ReleaseId,[switch]$PublicationOnly) {
    $null = Assert-AFGraphContext
    $rows = Get-AFRows 'SELECT * FROM publications WHERE release_id=@release' @{ release = $ReleaseId }
    if ($rows.Count -ne 1 -or $rows[0]['tenant_id'] -ine (Get-AFConfig).connection.tenantId) { throw 'No publication attempt found in this tenant.' }
    $p = $rows[0]; $id = [string]$p['app_id']
    if (-not $id) {
        $allApps = Get-AFIntuneApps
        $matches = @($allApps | Where-Object { $_.notes -ceq $p['marker'] })
        if ($matches.Count -ne 1) { throw 'Created app could not be identified uniquely. Check Intune before retrying publication.' }
        $id = [string]$matches[0].id
        Set-AFPublication $p['id'] 'app-found-reconciliation' 'App found by ownership marker; no changes made to Intune.' @{ app_id = $id }
    }
    $devices=@();$reportError=''
    if(-not $PublicationOnly){try{$devices=Get-AFDeviceInstallStatuses $id}catch{$reportError=$_.Exception.Message}}
    return @{ journal = $p; app = Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/' + $id); assignments = Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/' + $id + '/assignments'); deviceStatuses = $devices; deviceStatusesError=$reportError; note = 'Read-only. Supersedence does not guarantee downgrade support. Manage promotion or restore in Intune after validation.' }
}
function Confirm-AFPublication([string]$ReleaseId) {
    $lock=Enter-AFEngine
    try {
        $release=Get-AFRelease $ReleaseId -Verify -HistoricalConfiguration
        $report=Get-AFPublicationReport $ReleaseId -PublicationOnly; $publication=$report.journal
        if ($publication['phase'] -in @('pilot-removed','pilot-removal-uncertain')) { throw 'Assignment removal cannot be reconciled as a publication.' }
        $app=$report.app
        if ($app.notes -cne $publication['marker'] -or $app.displayVersion -cne $release.version -or -not $publication['content_version'] -or $app.committedContentVersion -cne $publication['content_version'] -or -not $publication['content_file_id']) { throw 'Content, version or ownership marker could not be confirmed. Status unchanged.' }
        $filePath='/v1.0/deviceAppManagement/mobileApps/'+$app.id+'/microsoft.graph.win32LobApp/contentVersions/'+$publication['content_version']+'/files/'+$publication['content_file_id']
        $file=Invoke-AppForgeGraph GET $filePath
        if ($file.uploadState -ine 'commitFileSuccess') { throw 'Intune has not validated the encrypted content.' }
        $target=[string]$publication['superseded_app_id']
        if ($target) {
            $relations=Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/'+$app.id+'/relationships')
            if (-not @($relations|Where-Object {(Get-AppForgeProperty $_ '@odata.type') -eq '#microsoft.graph.mobileAppSupersedence' -and $_.targetId -ieq $target}).Count) { throw 'Supersedence not confirmed.' }
        }
        $expectedDependencies=Get-AFPublicationDependencyPlan $publication $release.manifest.app
        if(-not (Test-AFDependencyRelationships (Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/'+$app.id+'/relationships')) $expectedDependencies)){throw 'Dependencies not confirmed.'}
        $verified=[Collections.Generic.List[object]]::new()
        foreach($target in (Get-AFPublicationTargets ([PSCustomObject]$publication))){
            $assignments=@($report.assignments|Where-Object {Test-AFAssignmentMatch $_ $target})
            if($assignments.Count -ne 1 -or -not $assignments[0].id){throw 'A configured assignment is missing or ambiguous. Status unchanged.'}
            if($target.id -and $target.id -cne $assignments[0].id){throw 'Assignment ID changed. Manual action required.'}
            $verified.Add(@{group=$target.groupId;assignment=[string]$assignments[0].id})
        }
        foreach($entry in $verified){$null=Invoke-AFDb 'UPDATE publication_targets SET assignment_id=@assignment WHERE publication_id=@publication AND group_id=@group' @{assignment=$entry.assignment;publication=$publication['id'];group=$entry.group}}
        Set-AFPublication $publication['id'] 'published-pilot' 'Publication confirmed by Graph reads; no remote changes.' @{app_id=[string]$app.id;assignment_id=[string]$verified[0].assignment;completed_at=[DateTime]::UtcNow.ToString('o')}
        $null=Invoke-AFDb "UPDATE jobs SET status='completed',stage='reconciled-pilot',message='Publication confirmee par lecture Intune',finished_at=@at WHERE release_id=@release AND kind='publish' AND status IN ('uncertain','interrupted')" @{release=$ReleaseId;at=[DateTime]::UtcNow.ToString('o')}
        Write-AFAudit 'publication-reconciled' $ReleaseId 'Content, version, supersedence and assignments verified by reads; no Graph POST/PATCH/DELETE.'
        $null=Invoke-AFDb "UPDATE deployment_actions SET state='completed',completed_at=@at,message='Recovered publication confirmed by Graph reads' WHERE publication_id=@publication AND kind='resume-publication' AND state IN ('requested','uncertain')" @{at=[DateTime]::UtcNow.ToString('o');publication=$publication['id']}
        return @{confirmed=$true;appId=$app.id;pilotGroupId=$publication['pilot_group_id']}
    } finally {$lock.Dispose()}
}
