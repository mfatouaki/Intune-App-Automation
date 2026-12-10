$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Legacy.Templates.ps1')
. (Join-Path $PSScriptRoot 'Sources.ps1')
. (Join-Path $PSScriptRoot 'Trust.ps1')
. (Join-Path $PSScriptRoot 'Readiness.ps1')
. (Join-Path $PSScriptRoot 'Deployments.ps1')
. (Join-Path $PSScriptRoot 'Credentials.ps1')
. (Join-Path $PSScriptRoot 'Recovery.ps1')
. (Join-Path $PSScriptRoot 'Templates.Registry.ps1')
. (Join-Path $PSScriptRoot 'Templates.Registered.ps1')
. (Join-Path $PSScriptRoot 'Templates.Json.ps1')
. (Join-Path $PSScriptRoot 'ApprovedCatalogue.ps1')
. (Join-Path $PSScriptRoot 'Detection.Generated.ps1')
. (Join-Path $PSScriptRoot 'App.Options.ps1')
. (Join-Path $PSScriptRoot 'Package.Cleanup.ps1')
. (Join-Path $PSScriptRoot 'App.Safety.ps1')
. (Join-Path $PSScriptRoot 'Packaging.Complex.ps1')

function Initialize-AF([string]$Root, [string]$DataDirectory = '') {
    $script:AFRoot = Assert-AppForgePlainPath $Root -Directory
    $script:AppForgeWorkspace = $script:AFRoot
    if (-not $DataDirectory) { $DataDirectory = Join-Path $script:AFRoot 'data' }
    $script:AppForgeRoot = Assert-AppForgePlainPath $DataDirectory
    $script:AppForgeCancellationPath = Join-Path $script:AppForgeRoot 'cancel.flag'
    $null = New-Item -ItemType Directory -Path $script:AppForgeRoot -Force
    $script:AFDatabase = Join-Path $script:AppForgeRoot 'state.sqlite'
    if (-not ('AppForgeGui.Sqlite' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'Sqlite.cs') }
    [AppForgeGui.Sqlite]::Initialize($script:AFDatabase,[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'schema.sql')))
    $null=Invoke-AFDb 'CREATE TABLE IF NOT EXISTS package_archives(release_id TEXT PRIMARY KEY,archived_at TEXT NOT NULL)' @{}
    Initialize-AFSafety
    $schema = Invoke-AFDb 'SELECT version FROM schema_info' @{}
    if ($schema.Rows.Count -ne 1 -or $schema.Rows[0]['version'] -ne 1) { throw 'Unsupported SQLite schema version.' }
    $script:AFConfigPath = Join-Path $script:AppForgeRoot 'configuration.json'
    if (-not (Test-Path -LiteralPath $script:AFConfigPath)) {
        $seed=Join-Path $script:AFRoot 'catalogue\configured-apps.json'
        if(-not (Test-Path -LiteralPath $seed -PathType Leaf)){$seed=Join-Path $script:AFRoot 'catalogue\apps.json'}
        $catalogue = [IO.File]::ReadAllText($seed) | ConvertFrom-Json
        $catalogue.apps=Select-AFApprovedBundledProfiles $catalogue.apps
        Write-AppForgeJSON $script:AFConfigPath @{ schemaVersion = 1; revision = 0; instanceId = [Guid]::NewGuid().ToString('N'); apps = @($catalogue.apps); connection = @{ tenantId = ''; clientId = ''; certificateThumbprint = '' }; tools = @{ intuneWinAppUtil = ''; expectedIntuneToolSha256 = ''; toolkitTemplate = ''; expectedToolkitHash = '' }; scheduler = @{ enabled = $false; intervalMinutes = 360; serviceAccount = ''; taskName = '' } }
    }
}
function Invoke-AFDb([string]$Sql, [hashtable]$Parameters = @{}) { return [AppForgeGui.Sqlite]::Run($script:AFDatabase,$Sql,$Parameters) }
function New-AFDbOperation([string]$Sql, [hashtable]$Parameters, [int]$RequiredChanges = -1) {
    $op = [AppForgeGui.DbOperation]::new(); $op.Sql = $Sql; $op.Parameters = $Parameters; $op.RequiredChanges = $RequiredChanges; return $op
}
function Get-AFActor { return [Security.Principal.WindowsIdentity]::GetCurrent().Name }
function New-AFAuditOperation([string]$Action, [string]$Subject, [string]$Message) {
    return New-AFDbOperation 'INSERT INTO audit(at,actor,action,subject,message) VALUES(@at,@actor,@action,@subject,@message)' @{ at = [DateTime]::UtcNow.ToString('o'); actor = Get-AFActor; action = $Action; subject = $Subject; message = $Message }
}
function Write-AFAudit([string]$Action, [string]$Subject, [string]$Message) {
    [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@((New-AFAuditOperation $Action $Subject $Message)))
}
function Get-AFRows([string]$Sql, [hashtable]$Parameters = @{}) { return ,@((Invoke-AFDb $Sql $Parameters).Rows.ToArray()) }
function Get-AFConfig { return Read-AppForgeJSON $script:AFConfigPath }
function Save-AFConfig($Config, [int]$ExpectedRevision) {
    $engineLock = Enter-AFEngine
    try {
    $lock = [IO.File]::Open((Join-Path $script:AppForgeRoot '.config.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try {
        $previous = Get-AFConfig
        if ($previous.revision -ne $ExpectedRevision) { throw 'Configuration changed elsewhere: refresh before saving.' }
        if ($Config.apps.Count -gt 2000) { throw 'Maximum 2000 application configurations.' }
        $ids = @{}
        $normalized = foreach ($app in @($Config.apps)) {
            $item = Convert-AFApp $app
            if ($ids.ContainsKey($item.id)) { throw 'Duplicate application ID.' }
            $ids[$item.id] = $true; $item
        }
        $Config.apps = @($normalized); $Config.revision = $previous.revision + 1
        Write-AppForgeJSON $script:AFConfigPath $Config
        Write-AFAudit 'configuration-saved' '' ('Revision ' + $Config.revision)
        return $Config
    } finally { $lock.Dispose() }
    } finally { $engineLock.Dispose() }
}
function Convert-AFApp($Raw) {
    $signaturePolicy=[string](Get-AppForgeProperty $Raw 'signaturePolicy' 'exactPublishers')
    $installerFamily=[string](Get-AppForgeProperty $Raw 'installerFamily' '')
    if($signaturePolicy -notin @('exactPublishers','wingetSigned')){throw 'Unknown installer signature policy.'}
    if($installerFamily -and $installerFamily -notin @('msi','wix','inno','nullsoft','burn','exe')){throw 'Unsupported installer family.'}
    if($signaturePolicy -eq 'wingetSigned' -and ($Raw.sourceType -ne 'winget' -or -not $installerFamily)){throw 'The WinGet manifest hash policy requires a WinGet source and an explicit installer family.'}
    $discovery=[string](Get-AppForgeProperty $Raw 'versionDiscovery' '')
    if($discovery -notin @('','microsoftIndex')){throw 'Invalid version discovery method.'}
    $registryName=[string](Get-AppForgeProperty $Raw 'registryDisplayName' '')
    $registryArgs=[string](Get-AppForgeProperty $Raw 'registryUninstallArgs' '')
    if($registryName){
        if($Raw.installerType -ne 'exe' -or $Raw.detectionType -ne 'registry' -or $registryName.Length -gt 240 -or -not $registryName.StartsWith('^') -or -not $registryName.EndsWith('$') -or $registryName -match '[\r\n]' -or $registryArgs -notin @('/S','/VERYSILENT /SUPPRESSMSGBOXES /NORESTART')){throw 'Invalid built-in registry detection/uninstall profile.'}
        $null=[regex]::new($registryName,[Text.RegularExpressions.RegexOptions]::IgnoreCase,[TimeSpan]::FromSeconds(1))
    }
    $rawCopy = $Raw | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $scriptDetection = $rawCopy.detectionType -eq 'script'
    if ($scriptDetection) { $rawCopy.detectionType = 'file'; $rawCopy.detectionPath = '%ProgramFiles%\AppForge-placeholder.exe' }
    # Explicit PSADT opt-in, not the legacy default.
    if ($null -eq $rawCopy.PSObject.Properties['usePsadt']) { $rawCopy | Add-Member -NotePropertyName usePsadt -NotePropertyValue $false }
    $normalized = Convert-AppForgeRecipe $rawCopy $null
    $complex=Convert-AFComplexPackaging (Get-AppForgeProperty $Raw 'packaging' $null) $normalized
    if($complex){$normalized|Add-Member packaging $complex -Force}
    if($signaturePolicy -ne 'exactPublishers'){$normalized|Add-Member signaturePolicy $signaturePolicy -Force}
    if($installerFamily){$normalized|Add-Member installerFamily $installerFamily -Force}
    $settingsMode=[string](Get-AppForgeProperty $Raw 'installerSettingsMode' 'fixed')
    $identitySource=[string](Get-AppForgeProperty $Raw 'registeredIdentitySource' 'fixed')
    if($settingsMode -notin @('fixed','manifest') -or $identitySource -notin @('fixed','manifest')){throw 'Installer settings/identity source must be fixed or manifest.'}
    if(($settingsMode -eq 'manifest' -or $identitySource -eq 'manifest') -and ($Raw.sourceType -ne 'winget' -or -not $installerFamily)){throw 'Manifest-driven settings require WinGet and an explicit installer family.'}
    if($settingsMode -eq 'manifest'){$normalized|Add-Member installerSettingsMode $settingsMode -Force}
    $registered=Get-AppForgeProperty $Raw 'registeredIdentity' $null
    if($registered){
        if($Raw.detectionType -ne 'registry' -or $registryName){throw 'Registered detection cannot be combined with another registry strategy.'}
        $registered=Convert-AFRegisteredIdentity $registered
        $uninstallMode=[string](Get-AppForgeProperty $Raw 'registeredUninstallMode' 'family')
        if($uninstallMode -notin @('family','fixed') -or ($uninstallMode -eq 'family' -and $installerFamily -notin @('inno','nullsoft','burn','msi','wix')) -or ($uninstallMode -eq 'fixed' -and -not $Raw.uninstallArgs)){throw 'Registered uninstall needs a supported installer family or exact silent arguments.'}
        $normalized|Add-Member registeredIdentity $registered -Force
        $normalized|Add-Member registeredUninstallMode $uninstallMode -Force
        if($identitySource -eq 'manifest'){$normalized|Add-Member registeredIdentitySource $identitySource -Force}
    }elseif($identitySource -eq 'manifest'){throw 'Manifest identity requires registered vendor detection.'}
    if ($scriptDetection) { $normalized.detectionType = 'script'; $normalized.detectionPath = [string](Get-AppForgeProperty $Raw 'detectionPath' '') }
    foreach ($field in @('trustedPublishers','detectionScriptPath','detectionScriptSha256','pilotGroupId','intent','supersededAppId','uninstallPrevious','selected','versionPattern')) {
        $default = if ($field -eq 'trustedPublishers') { @() } elseif ($field -in @('uninstallPrevious','selected')) { $false } elseif ($field -eq 'intent') { 'required' } else { '' }
        $normalized | Add-Member -NotePropertyName $field -NotePropertyValue (Get-AppForgeProperty $Raw $field $default) -Force
    }
    $null=Get-AFAppOptions $Raw
    foreach($field in @('cleanup','intuneRetention','architecture','minimumOS','dependencies','iconPath','updateOnly','deferIfRunning')){if($null -ne $Raw.PSObject.Properties[$field]){$normalized|Add-Member $field (Get-AppForgeProperty $Raw $field $null) -Force}}
    $normalized.trustedPublishers = @($normalized.trustedPublishers | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    $sourceManifest=[string](Get-AppForgeProperty $Raw 'localSourceManifest' 'latest.json')
    if($sourceManifest -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,119}\.json$'){throw 'Local/SMB manifest must be a simple JSON filename.'}
    if($null -ne $Raw.PSObject.Properties['localSourceManifest']){$normalized|Add-Member localSourceManifest $sourceManifest -Force}
    $output=[string](Get-AppForgeProperty $Raw 'detectionOutput' 'script')
    if($output -notin @('script','native')){throw 'Detection output must be script or native.'}
    if($output -eq 'native'){$normalized|Add-Member detectionOutput $output -Force}
    if ($normalized.trustedPublishers.Count -gt 20 -or @($normalized.trustedPublishers | Where-Object { $_.Length -gt 300 -or $_ -match '[\x00-\x1f*?]' }).Count) { throw 'Authenticode publishers require exact names without wildcards.' }
    if ($normalized.intent -notin @('required','available','uninstall')) { throw 'Invalid Intune assignment intent.' }
    foreach ($id in @($normalized.pilotGroupId,$normalized.supersededAppId)) { if ($id -and $id -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$') { throw 'Invalid Intune app or group GUID.' } }
    if ($scriptDetection -and ($normalized.detectionScriptPath -notmatch '^[a-zA-Z]:\\.+\.ps1$' -or $normalized.detectionScriptSha256 -notmatch '^[a-fA-F0-9]{64}$')) { throw 'Detection script requires a .ps1 path and an approved SHA-256.' }
    $normalized.selected = $normalized.selected -eq $true; $normalized.uninstallPrevious = $normalized.uninstallPrevious -eq $true
    $mode=[string](Get-AppForgeProperty $Raw 'psadtDeployMode' 'Silent')
    if($mode -notin @('Silent','Interactive','NonInteractive','Auto')){throw 'Invalid PSADT deployment mode.'}
    if($mode -ne 'Silent'){$normalized|Add-Member -NotePropertyName psadtDeployMode -NotePropertyValue $mode -Force}
    $normalized | Add-Member -NotePropertyName runAsAccount -NotePropertyValue (Get-AFRunAsAccount $Raw) -Force
    # Preserve absence on legacy profiles; an explicit empty list must not fall
    # back to a previously configured pilot GUID.
    if ($null -ne $rawCopy.PSObject.Properties['assignments']) {
        $normalized | Add-Member -NotePropertyName assignments -NotePropertyValue (Get-AFAssignments $Raw) -Force
    }
    $null=Get-AFAssignments $normalized
    $restart=[string](Get-AppForgeProperty $Raw 'restartBehavior' 'basedOnReturnCode')
    if ($restart -notin @('basedOnReturnCode','allow','force','suppress')) { throw 'Invalid Intune restart behavior.' }
    $normalized | Add-Member -NotePropertyName restartBehavior -NotePropertyValue $restart -Force
    if ($normalized.versionPattern) {
        if ($normalized.versionPattern.Length -gt 200) { throw 'Version pattern exceeds the length limit.' }
        $regex = [regex]::new($normalized.versionPattern, [Text.RegularExpressions.RegexOptions]::None, [TimeSpan]::FromSeconds(1))
        if ($regex.GetGroupNames() -notcontains 'version') { throw 'Version pattern requires a named (?<version>...) group.' }
    }
    if($discovery){$normalized|Add-Member -NotePropertyName versionDiscovery -NotePropertyValue $discovery -Force}
    if($registryName){$normalized|Add-Member -NotePropertyName registryDisplayName -NotePropertyValue $registryName -Force;$normalized|Add-Member -NotePropertyName registryUninstallArgs -NotePropertyValue $registryArgs -Force}
    $itemsPath=[string](Get-AppForgeProperty $Raw 'itemsPath' '')
    if($itemsPath -and $itemsPath -notmatch '^[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*$'){throw 'JSON collection path must use simple dotted field names.'}
    $selection=Get-AppForgeProperty $Raw 'sourceSelection' $null
    if($selection -is [hashtable]){$selection=[pscustomobject]$selection}
    if($selection){
        $properties=@($selection.PSObject.Properties)
        if($properties.Count -gt 12 -or @($properties|Where-Object {$_.Name -notmatch '^[A-Za-z0-9_]+$' -or $_.Value -isnot [string] -or $_.Value.Length -gt 200}).Count){throw 'JSON installer filters require at most twelve exact string fields.'}
    }
    if($itemsPath -or $selection){
        if($normalized.sourceType -ne 'json'){throw 'JSON collection selection requires a JSON source.'}
        $normalized|Add-Member itemsPath $itemsPath -Force
        $normalized|Add-Member sourceSelection $selection -Force
    }
    $fallbacks=Get-AppForgeProperty $Raw 'fallbackSources' @()
    $fallbacks=@($fallbacks)
    if($fallbacks.Count -gt 3){throw 'Maximum three explicitly configured alternate sources.'}
    if($fallbacks.Count){
        $checkedFallbacks=[Collections.Generic.List[object]]::new()
        $allowed=@('sourceType','packageId','repository','assetPattern','versionPattern','sourceURL','versionPath','urlPath','hashPath','downloadTemplate','checksumTemplate','downloadURL','expectedInstallerSha256','versionDiscovery','installerLocale','itemsPath','sourceSelection')
        foreach($fallback in $fallbacks){
            if($fallback -is [hashtable]){$fallback=[pscustomobject]$fallback}
            if(-not @($fallback.PSObject.Properties).Count -or @($fallback.PSObject.Properties|Where-Object {$_.Name -notin $allowed}).Count){throw 'Alternate sources cannot change commands, identity, trust rules, context or deployment settings.'}
            $candidate=$normalized|ConvertTo-Json -Depth 25|ConvertFrom-Json;$candidate.PSObject.Properties.Remove('fallbackSources')
            foreach($property in $fallback.PSObject.Properties){$candidate|Add-Member -NotePropertyName $property.Name -NotePropertyValue $property.Value -Force}
            $null=Convert-AFApp $candidate
            $checkedFallbacks.Add($fallback)
        }
        $normalized|Add-Member -NotePropertyName fallbackSources -NotePropertyValue @($checkedFallbacks.ToArray()) -Force
    }
    if((Get-AppForgeProperty (Get-AppForgeProperty $normalized 'packaging' $null) 'mode' '') -eq 'patch'){$normalized|Add-Member updateOnly $true -Force}
    return $normalized
}
function Get-AFApp([string]$Id) {
    $matches = @((Get-AFConfig).apps | Where-Object { $_.id -ceq $Id })
    if ($matches.Count -ne 1) { throw 'Application missing or duplicated.' }
    return Convert-AFApp $matches[0]
}
function Get-AFHash([string]$Text) {
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($algorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))).Replace('-','').ToLowerInvariant() } finally { $algorithm.Dispose() }
}
function Get-AFAppHash($App) {
    $copy = $App | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    foreach ($name in @('selected','reviewed','reviewedAt','monitored','suspended','updatePolicy')) { $copy.PSObject.Properties.Remove($name) }
    # Preserve hashes of legacy configurations using the existing default.
    if ((Get-AppForgeProperty $copy 'restartBehavior' 'basedOnReturnCode') -eq 'basedOnReturnCode') { $copy.PSObject.Properties.Remove('restartBehavior') }
    if ((Get-AFRunAsAccount $copy) -eq 'system') {$copy.PSObject.Properties.Remove('runAsAccount')}
    return Get-AFHash ((Convert-AppForgeCanonicalValue $copy) | ConvertTo-Json -Depth 25 -Compress)
}
# Installer hosts are always explicitly configured: never approve a domain from an arbitrary URL.
function Get-AppForgeAllowedHosts($Recipe) {
    return @(([string]$Recipe.downloadHosts).Split(',') | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ } | Select-Object -Unique)
}
function New-AFTemplates($App, [string]$Version, [string]$ResolvedMsiProductCode='', [string]$ResolvedDetectionVersion='', [string]$ResolvedMsiUpgradeCode='') {
    $detectionVersion=if($ResolvedDetectionVersion){$ResolvedDetectionVersion}else{[string](Get-AppForgeProperty (Get-AppForgeProperty $App 'registeredIdentity' $null) 'targetVersion' $Version)}
    if(-not $detectionVersion){$detectionVersion=$Version}
    $null=Convert-AppForgeVersion $detectionVersion
    $copy = $App | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    if ($copy.detectionType -eq 'msi' -and $copy.productCode -ceq 'auto') {
        if ($ResolvedMsiProductCode -notmatch '^\{[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\}$') { throw 'Automatic MSI detection requires the verified installer Product Code.' }
        $copy.productCode=$ResolvedMsiProductCode
    }
    if ($copy.detectionType -eq 'script') { $copy.detectionType = 'file'; $copy.detectionPath = '%ProgramFiles%\AppForge-placeholder.exe' }
    $templates = New-AppForgeTemplates $copy
    if ($copy.detectionType -eq 'msi') {
        # A new MSI version usually has a new ProductCode: "already installed" must look for any product of the same UpgradeCode.
        if ($ResolvedMsiUpgradeCode -match '^\{[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\}$') {
            $templates['Require-Installed.ps1'] = "`$ErrorActionPreference = 'Stop'`ntry {`n`$installer = New-Object -ComObject WindowsInstaller.Installer`nif (`$installer.RelatedProducts('" + $ResolvedMsiUpgradeCode.ToUpperInvariant() + "').Count -gt 0) { Write-Output 1 } else { Write-Output 0 }`nexit 0`n} catch { Write-Output 0; exit 0 }`n"
        } else { $null = $templates.Remove('Require-Installed.ps1') }
    }
    $running = @(Get-AppForgeProperty $App 'deferIfRunning' @() | ForEach-Object { $_ } | Where-Object { $_ } | ForEach-Object { ([string]$_).ToLowerInvariant() } | Sort-Object -Unique)
    # The names are written into a .cmd file: only plain executable names are allowed.
    if ($running.Count -gt 10 -or @($running | Where-Object { $_ -notmatch '^[A-Za-z0-9][A-Za-z0-9 ._+-]{0,63}\.exe$' }).Count) { throw 'Processes to wait for must be up to ten executable names such as chrome.exe.' }
    if ($running.Count -and $templates.ContainsKey('Install-AppForge.cmd')) {
        # Exit 1618 (registered as "retry" in Intune) instead of updating an application the user has open.
        $checks = @($running | ForEach-Object { 'tasklist /NH /FI "IMAGENAME eq ' + $_ + '" | find /I "' + $_ + '" >nul && exit /b 1618' }) -join "`r`n"
        $templates['Install-AppForge.cmd'] = ([string]$templates['Install-AppForge.cmd']).Replace("@echo off`r`n", "@echo off`r`n" + $checks + "`r`n")
    }
    if((Get-AppForgeProperty $App 'detectionOutput' 'script') -eq 'native'){
        $rule=New-AFNativeDetectionRule $App $detectionVersion $ResolvedMsiProductCode
        if($rule){$templates['detection-rule.json']=$rule|ConvertTo-Json -Depth 8}
    }
    if($App.detectionType -eq 'file'){
        # Some applications expose display text such as "Release 0.85" instead
        # of a numeric ProductVersion. Use the numeric Windows version resource
        # only when neither ProductVersion nor FileVersion can be compared.
        $readVersion=@'
$versionInfo = (Get-Item -LiteralPath $path).VersionInfo
$installed = $versionInfo.ProductVersion
if ($installed -notmatch '^\s*\d+(?:\.\d+){0,3}(?:\s|$)') { $installed = $versionInfo.FileVersion }
if ($installed -notmatch '^\s*\d+(?:\.\d+){0,3}(?:\s|$)') {
    $numeric = @($versionInfo.FileMajorPart,$versionInfo.FileMinorPart,$versionInfo.FileBuildPart,$versionInfo.FilePrivatePart)
    if (@($numeric | Where-Object { $_ -ne 0 }).Count -eq 0) { exit 1 }
    $installed = $numeric -join '.'
}
'@
        $templates['Detect-App.ps1']=$templates['Detect-App.ps1'].Replace('$installed = (Get-Item -LiteralPath $path).VersionInfo.ProductVersion',$readVersion)
    }
    if ($App.detectionType -eq 'script') {
        $path = Assert-AppForgePlainPath $App.detectionScriptPath
        if ((Get-Item -LiteralPath $path).Length -gt 1048576 -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $App.detectionScriptSha256) { throw 'Detection script changed or exceeds the size limit.' }
        $text = [IO.File]::ReadAllText($path)
        if (-not $text.Contains('__APPFORGE_VERSION__')) { throw 'Custom detection: include __APPFORGE_VERSION__; output text and exit 0 when detected, otherwise exit 1.' }
        $tokens = $null; $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseInput($text,[ref]$tokens,[ref]$errors)
        if ($errors.Count) { throw 'Invalid detection script.' }
        $templates['Detect-App.ps1'] = $text
    }
    if((Get-AppForgeProperty $App 'registryDisplayName' '') -or (Get-AppForgeProperty $App 'registeredIdentity' $null)){
        $registryTemplates=if(Get-AppForgeProperty $App 'registeredIdentity' $null){New-AFRegisteredTemplates $App}else{New-AFRegistryTemplates $App};foreach($key in $registryTemplates.Keys){$templates[$key]=$registryTemplates[$key]}
        if($App.usePsadt){
            $old='Start-ADTProcess -FilePath ([Environment]::ExpandEnvironmentVariables('+(Convert-AppForgeLiteral $copy.uninstallPath)+')) -ArgumentList '+(Convert-AppForgeLiteral $copy.uninstallArgs)
            $new='Start-ADTProcess -FilePath (Join-Path $env:SystemRoot ''System32\WindowsPowerShell\v1.0\powershell.exe'') -ArgumentList (''-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'' + (Join-Path $PSScriptRoot ''Uninstall-Vendor.ps1'') + ''"'')'
            if(-not $templates['Invoke-AppDeployToolkit.ps1'].Contains($old)){throw 'PSADT vendor uninstall template could not be bound.'}
            $templates['Invoke-AppDeployToolkit.ps1']=$templates['Invoke-AppDeployToolkit.ps1'].Replace($old,$new)
        }else{$templates['Uninstall-AppForge.cmd']='@echo off'+"`r`n"+'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0Uninstall-Vendor.ps1"'+"`r`n"+'exit /b %errorlevel%'}
    }
    $result = @{}
    foreach ($key in $templates.Keys) {
        $target=if($key -eq 'Detect-App.ps1'){$detectionVersion}else{$Version}
        $text = ([string]$templates[$key]).Replace('__APPFORGE_VERSION__',$target)
        # New packages use the current product branding. Existing immutable
        # releases retain their own launchers and are supported by content reading.
        $name=$key.Replace('Install-AppForge.cmd','Install-Application.cmd').Replace('Uninstall-AppForge.cmd','Uninstall-Application.cmd')
        $text=$text.Replace('Install-AppForge.cmd','Install-Application.cmd').Replace('Uninstall-AppForge.cmd','Uninstall-Application.cmd').Replace("AppScriptAuthor = 'AppForge'","AppScriptAuthor = 'Mehdi FATOUAKI'")
        if ($key -like '*.cmd') { $text = $text.Replace('@echo off',"@echo off`r`nsetlocal DisableDelayedExpansion") }
        $result[$name] = $text
    }
    if($App.usePsadt){
        $mode=[string](Get-AppForgeProperty $App 'psadtDeployMode' 'Silent')
        $result['intune-settings.json']=$result['intune-settings.json'].Replace('-DeployMode Silent','-DeployMode '+$mode)
        $result=New-AFJsonPsadtTemplates $App $Version $result
    }
    return $result
}
function Enter-AFEngine {
    return [IO.File]::Open((Join-Path $script:AppForgeRoot '.engine.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}
function New-AFJob([string]$AppId, [string]$Kind, [string]$RetryOf = '') {
    $id = [Guid]::NewGuid().ToString('N')
    [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
        (New-AFDbOperation "INSERT INTO jobs(id,app_id,kind,status,stage,message,started_at,retry_of) VALUES(@id,@app,@kind,'running','starting','',@at,@retry)" @{ id = $id; app = $AppId; kind = $Kind; at = [DateTime]::UtcNow.ToString('o'); retry = $(if ($RetryOf) { $RetryOf } else { $null }) }),
        (New-AFAuditOperation 'job-started' $id $Kind)))
    return $id
}
function Set-AFJob([string]$Id,[string]$Status,[string]$Stage,[string]$Message,[string]$ReleaseId = '') {
    $null = Invoke-AFDb 'UPDATE jobs SET status=@status,stage=@stage,message=@message,release_id=@release,finished_at=@at WHERE id=@id' @{ id = $Id; status = $Status; stage = $Stage; message = $Message; release = $ReleaseId; at = $(if ($Status -eq 'running') { $null } else { [DateTime]::UtcNow.ToString('o') }) }
}
function Repair-AFInterruptedJobs {
    $lock = Enter-AFEngine
    try {
        $null = Invoke-AFDb "UPDATE jobs SET status=CASE WHEN kind='publish' THEN 'uncertain' ELSE 'interrupted' END,stage='interrupted',message='Process interrupted; reconcile publication before resuming.',finished_at=@at WHERE status='running'" @{ at = [DateTime]::UtcNow.ToString('o') }
    } finally { $lock.Dispose() }
}
