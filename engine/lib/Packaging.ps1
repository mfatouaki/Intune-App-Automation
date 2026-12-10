. (Join-Path $PSScriptRoot 'Batch.ps1')
function Get-AFMsiIdentity([string]$Path,[string[]]$Transforms=@()) {
    # Read-only MSI database access. Never calls InstallProduct or executes an installer.
    $path=Assert-AppForgePlainPath $Path
    $installer=$null;$database=$null;$view=$null;$record=$null;$inspectionCopy=''
    try {
        $installer=New-Object -ComObject WindowsInstaller.Installer
        if($Transforms.Count){
            # Apply transforms to a private, disposable database copy. No product
            # installation, custom action or source-database modification occurs.
            $folder=Assert-AppForgePath (Join-Path $script:AppForgeRoot 'work\msi-inspection')
            $null=New-Item -ItemType Directory -Path $folder -Force
            $inspectionCopy=Join-Path $folder ([Guid]::NewGuid().ToString('N')+'.msi')
            Copy-Item -LiteralPath $path -Destination $inspectionCopy
            $database=$installer.OpenDatabase([string]$inspectionCopy,1)
            foreach($transform in $Transforms){
                $transform=Assert-AppForgePlainPath $transform
                if([IO.Path]::GetExtension($transform) -ine '.mst'){throw 'MSI metadata inspection requires an MST transform.'}
                $database.ApplyTransform([string]$transform,0)
            }
        }else{$database=$installer.OpenDatabase([string]$path,0)}
        $identity=@{}
        foreach($property in @('ProductCode','ProductVersion','ProductName','Manufacturer')) {
            $query="SELECT ``Value`` FROM ``Property`` WHERE ``Property`` = '$property'"
            $view=$database.OpenView([string]$query)
            $view.Execute()
            $record=$view.Fetch()
            if (-not $record) { throw ('MSI property missing: '+$property) }
            $identity[$property]=[string]$record.StringData(1)
            $null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($record);$record=$null
            $view.Close()
            $null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($view);$view=$null
        }
        # UpgradeCode is optional in MSI; it stays stable across versions and identifies older installs for update-only deployment.
        $view=$database.OpenView([string]"SELECT ``Value`` FROM ``Property`` WHERE ``Property`` = 'UpgradeCode'")
        $view.Execute()
        $record=$view.Fetch()
        $identity['UpgradeCode']=if($record){[string]$record.StringData(1)}else{''}
        if($record){$null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($record);$record=$null}
        $view.Close()
        $null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($view);$view=$null
        if ($identity.ProductCode -notmatch '^\{[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\}$') { throw 'Invalid installer Product Code.' }
        $null=Convert-AppForgeVersion $identity.ProductVersion
        return $identity
    } finally {
        foreach($com in @($record,$view,$database,$installer)) { if ($null -ne $com -and [Runtime.InteropServices.Marshal]::IsComObject($com)) { $null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($com) } }
        if($inspectionCopy -and [IO.File]::Exists($inspectionCopy)){[IO.File]::Delete((Assert-AppForgePath $inspectionCopy))}
    }
}
function Confirm-AFSignature([string]$Path, [string[]]$Publishers) {
    if (-not $Publishers.Count) { throw 'Configure exact approved Authenticode publisher names before packaging.' }
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or -not $signature.SignerCertificate) { throw ('Authenticode signature rejected: ' + $signature.Status) }
    $publisher = $signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false)
    if ($Publishers -notcontains $publisher) { throw ('Unapproved publisher: ' + $publisher + '. Review and explicitly update the publisher rules; publishers are never trusted automatically.') }
    return @{ status = 'Valid'; publisher = $publisher; subject = $signature.SignerCertificate.Subject; thumbprint = $signature.SignerCertificate.Thumbprint }
}
function Get-AFTools {
    $tools = (Get-AFConfig).tools
    if (-not $tools.intuneWinAppUtil) { throw 'Tools not configured. Open Connection and tools and select Configure tools.' }
    $path = Assert-AppForgePlainPath $tools.intuneWinAppUtil
    if ($tools.expectedIntuneToolSha256 -notmatch '^[a-fA-F0-9]{64}$' -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $tools.expectedIntuneToolSha256) { throw 'Microsoft packaging tool is not configured or its hash has changed.' }
    $signature = Get-AuthenticodeSignature -LiteralPath $path
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation(?:,|$)') { throw 'Packaging tool''s Microsoft signature rejected.' }
    return $tools
}
function Initialize-AFLocalTools {
    $null = & (Join-Path $script:AFRoot 'scripts\Initialize-Tools.ps1') -DataDirectory $script:AppForgeRoot
    return @{ configured = $true; message = 'Local tools verified and configured.' }
}
function Invoke-AFPrepare([string]$AppId,[switch]$DiscoverOnly,[string]$RetryOf = '',[int]$ExpectedRevision = -1) {
    $engineLock = Enter-AFEngine
    $jobId = ''
    try {
        if ($ExpectedRevision -ge 0 -and (Get-AFConfig).revision -ne $ExpectedRevision) { throw 'Configuration changed during the batch. Check the selection before restarting.' }
        $app = Get-AFApp $AppId
        if ($app.suspended) { throw 'Application is paused.' }
        $jobId = New-AFJob $AppId $(if ($DiscoverOnly) { 'discover' } else { 'prepare' }) $RetryOf
        $work = Assert-AppForgePath (Join-Path $script:AppForgeRoot ('work\' + $jobId))
        $null = New-Item -ItemType Directory -Path $work
        Set-AFJob $jobId 'running' 'discover' 'Reading version metadata.'
        $source = Resolve-AppForgeSource $app $work
        $packageApp=Get-AFResolvedPackageApp $app $source
        Assert-AFProfileContract $packageApp $source.version
        $sourceSettingsHash=Get-AFSourceSettingsHash $packageApp
        $null = Invoke-AFDb 'INSERT OR REPLACE INTO source_observations(app_id,version,installer_sha256,configuration_sha256,provenance,checked_at) VALUES(@app,@version,@hash,@config,@source,@at)' @{ app = $AppId; version = $source.version; hash = [string]$source.sha256; config = Get-AFAppHash $app; source = [string]$source.provenance; at = [DateTime]::UtcNow.ToString('o') }
        if ((Convert-AppForgeVersion $source.version) -lt (Convert-AppForgeVersion $app.version)) { throw 'Source version is below the configured minimum.' }
        if ($DiscoverOnly) {
            Set-AFJob $jobId 'completed' 'discovered' ('Available version: ' + $source.version)
            Write-AFAudit 'version-discovered' $AppId ([string]$source.version)
            return @{ jobId = $jobId; version = $source.version; published = $false }
        }
        $prior = Get-AFRows 'SELECT version FROM releases WHERE app_id=@app ORDER BY created_at DESC LIMIT 1' @{ app = $AppId }
        if ($prior.Count -and (Convert-AppForgeVersion $source.version) -lt (Convert-AppForgeVersion $prior[0]['version'])) { throw 'Source downgrade rejected. A restore must be explicitly configured and validated.' }
        $configHash = Get-AFPackageHash $app
        $existing = Get-AFRows 'SELECT id FROM releases WHERE app_id=@app AND version=@version AND configuration_sha256=@config ORDER BY created_at DESC LIMIT 1' @{ app = $AppId; version = $source.version; config = $configHash }
        if ($existing.Count) {
            $release = Get-AFRelease $existing[0]['id'] -Verify
            if ($release.installer_sha256 -ine $source.sha256) { throw 'Source contains a different installer for the same version. Review the configuration explicitly.' }
            $previousSettings=[string](Get-AppForgeProperty $release.manifest 'sourceSettingsSha256' '')
            $dynamicSettings=(Get-AppForgeProperty $app 'installerSettingsMode' 'fixed') -eq 'manifest' -or (Get-AppForgeProperty $app 'registeredIdentitySource' 'fixed') -eq 'manifest'
            if(($previousSettings -and $previousSettings -ine $sourceSettingsHash) -or ($dynamicSettings -and -not $previousSettings)){throw 'Source packaging settings changed for an already prepared version. Review and save the profile before creating another package.'}
            Set-AFJob $jobId 'completed' 'already-prepared' 'Version already prepared and integrity verified.' $release.id
            Clear-AFUpdateFailure $app.id
            return $release
        }
        $tools = Get-AFTools
        Assert-AFInstallerTrustPolicy $app $source
        $releaseId = [Guid]::NewGuid().ToString('N')
        $directory = Assert-AppForgePath (Join-Path $script:AppForgeRoot ('releases\' + $releaseId))
        $payload = Join-Path $directory 'payload'
        $null = New-Item -ItemType Directory -Path $payload
        if ($app.usePsadt) {
            $toolkit = Get-AppForgeToolkitInventory $tools.toolkitTemplate
            if ($toolkit.hash -ine $tools.expectedToolkitHash) { throw 'PSADT template changed.' }
            foreach ($file in $toolkit.files) {
                $target = Assert-AppForgePath (Join-Path $payload $file.relative)
                $null = New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($target)) -Force
                Copy-Item -LiteralPath $file.path -Destination $target
                if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ine $file.sha256) { throw 'PSADT copy failed integrity verification.' }
            }
        }
        $installerDirectory = if ($app.usePsadt) { Join-Path $payload 'Files' } else { $payload }
        $null = New-Item -ItemType Directory -Path $installerDirectory -Force
        $complex=Get-AppForgeProperty $packageApp 'packaging' $null
        $installer = if($complex){Join-Path $directory ('source-artifact'+(Get-AFSourceArtifactExtension $packageApp))}else{Join-Path $installerDirectory $app.installerName}
        Set-AFJob $jobId 'running' 'download' ('Downloading version ' + $source.version)
        if ($source.localFile) {
            $local = Assert-AFSourcePath $source.localFile
            if ((Get-Item -LiteralPath $local).Length -gt 536870912) { throw 'Installer exceeds 512 MiB.' }
            Copy-Item -LiteralPath $local -Destination $installer
        } else {
            if (-not @(Get-AppForgeAllowedHosts $app).Count) { throw 'Configure approved download domains.' }
            $null = Invoke-AppForgePublicDownload $source.url (Get-AppForgeAllowedHosts $app) $installer 536870912 1800
        }
        $artifact=$installer
        if($complex){
            $hash=Confirm-AFPackageArtifactHash $artifact $source $complex.mode
            $contents=Join-Path $payload 'Contents'
            if($complex.mode -eq 'zip'){Expand-AFPackageZip $artifact $contents}
            else{
                $target=Assert-AppForgePath (Join-Path $contents $complex.setupPath)
                $null=New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($target)) -Force
                Copy-Item -LiteralPath $artifact -Destination $target
            }
            Add-AFPackageFiles $packageApp $contents
            $installer=Assert-AppForgePath (Join-Path $contents $complex.setupPath)
            if(-not (Test-Path -LiteralPath $installer -PathType Leaf)){throw 'The configured setup path was not found in the package.'}
            # The known container hash authenticates its contents. Validate the
            # selected MSI/EXE format separately, then verify its signer below.
            $entrypointSource=@{sha256=(Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash}
            $null=Confirm-AppForgeInstaller $installer $app $entrypointSource
        }else{$hash = Confirm-AppForgeInstaller $installer $app $source}
        $signature = Confirm-AFPackageSignature $installer $app $source
        Set-AFJob $jobId 'running' 'package' 'Hash and installer trust policy verified. Packaging without running the installer.'
        $resolvedCode='';$upgradeCode='';$detectionVersion=[string]$source.version;$patchCodes=@()
        if ($app.installerType -eq 'msi' -and (-not $complex -or $complex.mode -ne 'patch')) {
            $transforms=@(if($complex){foreach($name in $complex.transforms){Join-Path $contents $name}})
            $msi=Get-AFMsiIdentity $installer $transforms
            $resolvedCode=$msi.ProductCode
            if($app.detectionType -eq 'msi' -and $app.productCode -cne 'auto' -and $app.productCode -ine $msi.ProductCode){throw 'Configured MSI Product Code differs from the verified installer.'}
            $upgradeCode=$msi.UpgradeCode
            if($app.detectionType -eq 'msi'){$detectionVersion=(Convert-AppForgeVersion $msi.ProductVersion).ToString()}
        }elseif($complex -and $complex.mode -eq 'patch'){
            $resolvedCode=$complex.targetProductCode
            if($app.detectionType -eq 'msi' -and $app.productCode -ine $resolvedCode){throw 'MSP detection must use the exact target MSI Product Code.'}
            $msp=Get-AFMspIdentity $installer
            if($msp.patchCode -ine $complex.patchCode -or $resolvedCode -notin $msp.targetProductCodes){throw 'MSP metadata does not match the configured Patch Code and target Product Code.'}
            $patchCodes=@($msp.patchCode)
        }elseif(Get-AppForgeProperty $packageApp 'registeredIdentity' $null){
            $target=[string](Get-AppForgeProperty $packageApp.registeredIdentity 'targetVersion' '')
            if($target){$detectionVersion=$target}
        }
        if($complex -and $complex.patches.Count){
            foreach($name in $complex.patches){
                $msp=Get-AFMspIdentity (Join-Path $contents $name)
                if($resolvedCode -notin $msp.targetProductCodes){throw 'An additional MSP targets a different MSI product.'}
                if($msp.patchCode -in $patchCodes){throw 'Duplicate MSI patch identity.'}
                $patchCodes+=@($msp.patchCode)
            }
        }
        $iconPath=[string](Get-AppForgeProperty $app 'iconPath' '')
        if($iconPath){$iconTarget=Join-Path $directory ('app-icon'+[IO.Path]::GetExtension($iconPath));Copy-Item -LiteralPath $iconPath -Destination $iconTarget}
        $templates = New-AFTemplates $packageApp $source.version $resolvedCode $detectionVersion $upgradeCode
        if($complex){
            $templates['Install-Application.cmd']=New-AFComplexInstallCommand $packageApp
            if($complex.mode -eq 'patch'){
                $templates['Require-Installed.ps1']="`$ErrorActionPreference='Stop'`ntry { `$msi=New-Object -ComObject WindowsInstaller.Installer; if(`$msi.ProductState('"+$complex.targetProductCode+"') -eq 5){Write-Output 1}else{Write-Output 0}; exit 0 } catch {Write-Output 0; exit 0}`n"
                $templates['Uninstall-Application.cmd']='@echo off'+"`r`n"+'msiexec.exe /package '+$complex.targetProductCode+' /uninstall '+$complex.patchCode+' /qn /norestart'+"`r`n"+'exit /b %ERRORLEVEL%'
            }elseif($app.installerType -eq 'msi'){
                $templates['Uninstall-Application.cmd']='@echo off'+"`r`n"+'msiexec.exe /x '+$resolvedCode+' /qn /norestart'+"`r`n"+'exit /b %ERRORLEVEL%'
            }
            if($patchCodes.Count){
                $templates['Detect-App.ps1']=New-AFMspDetectionScript $resolvedCode $patchCodes (Get-AFRunAsAccount $app) $(if($complex.mode -eq 'patch'){''}else{$detectionVersion})
                # Product-only detection would skip an MSP on an already installed
                # base product. Patch detection always checks real Installer state.
                $templates.Remove('detection-rule.json')
            }
        }
        if($templates.ContainsKey('app.json')){
            $deployment=$templates['app.json']|ConvertFrom-Json
            $deployment.install[0]|Add-Member -NotePropertyName sha256 -NotePropertyValue $hash.ToLowerInvariant() -Force
            $templates['app.json']=$deployment|ConvertTo-Json -Depth 20
        }
        foreach ($name in $templates.Keys) {
            # Windows PowerShell 5.1 needs the UTF-8 BOM to preserve non-ASCII
            # vendor identities. JSON and batch files retain their existing format.
            $encoding = [Text.UTF8Encoding]::new($name.EndsWith('.ps1',[StringComparison]::OrdinalIgnoreCase))
            [IO.File]::WriteAllText((Join-Path $directory $name),$templates[$name],$encoding)
            if ($name -in @('Invoke-AppDeployToolkit.ps1','JsonDeployment.ps1','JsonWorkflow.ps1','app.json','Uninstall-Vendor.ps1','Install-Application.cmd','Uninstall-Application.cmd')) { Copy-Item -LiteralPath (Join-Path $directory $name) -Destination (Join-Path $payload $name) }
        }
        $packageDir = Join-Path $directory 'package'
        $null = New-Item -ItemType Directory -Path $packageDir
        $setup = if ($app.usePsadt) { 'Invoke-AppDeployToolkit.exe' } else { 'Install-Application.cmd' }
        $args = '-c "' + $payload + '" -s "' + $setup + '" -o "' + $packageDir + '" -q'
        $process = Start-Process -FilePath $tools.intuneWinAppUtil -ArgumentList $args -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $work 'packager.log') -RedirectStandardError (Join-Path $work 'packager-error.log')
        $null = $process.Handle
        try {
            if (-not $process.WaitForExit(1800000)) { $process.Kill(); throw 'Packaging exceeded the 30-minute timeout.' }
            $process.WaitForExit(); $process.Refresh()
            if ($process.ExitCode -ne 0) { throw 'Microsoft packaging failed. Check the local log.' }
        } finally { $process.Dispose() }
        $packages = @(Get-ChildItem -LiteralPath $packageDir -Filter '*.intunewin' -File)
        if ($packages.Count -ne 1 -or $packages[0].Length -eq 0) { throw 'Exactly one intunewin package is required.' }
        $inventory = @(Get-ChildItem -LiteralPath $directory -Recurse -File | ForEach-Object { @{ relative = $_.FullName.Substring($directory.Length+1); sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() } })
        $metadata = @{ schemaVersion = 1; releaseId = $releaseId; app = $app; version = [string]$source.version; packagePath = $packages[0].FullName; packageSha256 = (Get-FileHash -LiteralPath $packages[0].FullName -Algorithm SHA256).Hash.ToLowerInvariant(); installerPath = $installer; installerSha256 = $hash.ToLowerInvariant(); detectionPath = Join-Path $directory 'Detect-App.ps1'; detectionSha256 = (Get-FileHash -LiteralPath (Join-Path $directory 'Detect-App.ps1') -Algorithm SHA256).Hash.ToLowerInvariant(); configurationSha256 = $configHash; iconFile=$(if($iconPath){$iconTarget}else{''}); signature = $signature; source = $source.provenance; files = $inventory; createdAt = [DateTime]::UtcNow.ToString('o'); installationTested = $false }
        $metadata.installerPath=$artifact
        if($complex){$metadata.packaging=$complex;$metadata.entrypointPath=$installer;$metadata.entrypointSha256=(Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()}
        if($patchCodes.Count){$metadata.patchProductCode=$resolvedCode;$metadata.patchCodes=$patchCodes}
        $metadata.sourceSettingsSha256=$sourceSettingsHash
        $metadata.detectionVersion=$detectionVersion
        $metadata.resolvedApplication=$packageApp
        $metadata.sourceAuthority=Get-AppForgeProperty $source 'authority' $null
        $json = (Convert-AppForgeCanonicalValue $metadata) | ConvertTo-Json -Depth 35 -Compress
        $metadataHash = Get-AFHash $json
        [IO.File]::WriteAllText((Join-Path $directory 'release.json'),$json,[Text.UTF8Encoding]::new($false))
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
            (New-AFDbOperation 'INSERT INTO releases(id,app_id,version,package_sha256,installer_sha256,detection_sha256,configuration_sha256,metadata_sha256,directory,metadata,created_at) VALUES(@id,@app,@version,@pkg,@installer,@detection,@config,@hash,@dir,@metadata,@at)' @{ id = $releaseId; app = $AppId; version = $source.version; pkg = $metadata.packageSha256; installer = $metadata.installerSha256; detection = $metadata.detectionSha256; config = $configHash; hash = $metadataHash; dir = $directory; metadata = $json; at = $metadata.createdAt }),
            (New-AFAuditOperation 'release-prepared' $releaseId 'Immutable package created; manual authorization required before publication. Nothing published.')))
        Set-AFJob $jobId 'completed' 'awaiting-pilot-authorization' 'Package prepared, without installation or publication.' $releaseId
        Clear-AFUpdateFailure $app.id
        return Get-AFRelease $releaseId
    } catch {
        if ($jobId) { Set-AFJob $jobId 'failed' 'blocked' ([string]$_.Exception.Message); Write-AFAudit 'prepare-failed' $jobId ([string]$_.Exception.Message) }
        throw
    } finally { $engineLock.Dispose() }
}
function Get-AFRelease([string]$Id,[switch]$Verify,[switch]$HistoricalConfiguration) {
    $rows = Get-AFRows 'SELECT * FROM releases WHERE id=@id' @{ id = $Id }
    if ($rows.Count -ne 1) { throw 'Prepared version not found.' }
    $record = [PSCustomObject]$rows[0]
    $record | Add-Member -NotePropertyName manifest -NotePropertyValue ($record.metadata | ConvertFrom-Json)
    if ($Verify) {
        if((Get-AFRows 'SELECT release_id FROM package_archives WHERE release_id=@id' @{id=$Id}).Count){throw 'This old release is archived: local package cache was cleaned; Intune content and audit history remain.'}
        $directory = Assert-AppForgePath $record.directory
        $manifestFile = Join-Path $directory 'release.json'
        if ((Get-AFHash ([IO.File]::ReadAllText($manifestFile))) -ine $record.metadata_sha256 -or (Get-AFHash $record.metadata) -ine $record.metadata_sha256) { throw 'Release manifest changed.' }
        foreach ($file in $record.manifest.files) {
            $path = Assert-AppForgePath (Join-Path $directory $file.relative)
            if (-not $path.StartsWith($directory + '\',[StringComparison]::OrdinalIgnoreCase) -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $file.sha256) { throw 'Prepared content changed: prepare and authorize a new package.' }
        }
        # Historical inspection/reconciliation may verify an older immutable
        # package after settings change. Publication/approval never use this flag.
        if (-not $HistoricalConfiguration) {
            $current=Get-AFApp $record.app_id
            $iconSnapshot=[string](Get-AppForgeProperty $record.manifest 'iconFile' '')
            $currentIcon=[string](Get-AppForgeProperty $current 'iconPath' '')
            if($iconSnapshot -and (-not $currentIcon -or (Get-FileHash -LiteralPath $currentIcon -Algorithm SHA256).Hash -ine (Get-FileHash -LiteralPath $iconSnapshot -Algorithm SHA256).Hash)){throw 'Application icon changed: prepare a new package to publish the new icon.'}
            # Old full-configuration hashes remain accepted when unchanged;
            # new package hashes do not include deployment group selections.
            $matches=$record.configuration_sha256 -ieq (Get-AFAppHash $current) -or $record.configuration_sha256 -ieq (Get-AFPackageHash $current)
            if (-not $matches -and (Get-AFPackageHash $current) -ine (Get-AFPackageHash (Convert-AFApp $record.manifest.app))) { throw 'Package configuration changed since preparation: prepare and authorize a new package.' }
        }
    }
    return $record
}
function Export-AFTestPlan([string]$ReleaseId,[string]$Destination) {
    $release = Get-AFRelease $ReleaseId -Verify
    $plan = @{ schemaVersion = 1; releaseId = $ReleaseId; metadataSha256 = $release.metadata_sha256; vmName = ''; cleanSnapshot = ''; testedBy = ''; testedAt = ''; steps = @{ install = $false; update = $false; detection = $false; uninstall = $false }; notes = 'Use a dedicated clean test VM. Mark each result true only after performing the test. Do not install packages on this packaging workstation.' }
    $target = Assert-AppForgePlainPath $Destination
    if (Test-Path -LiteralPath $target) { throw 'The file already exists; choose a new name.' }
    [IO.File]::WriteAllText($target,($plan | ConvertTo-Json -Depth 10),[Text.UTF8Encoding]::new($false))
    return $target
}
function Import-AFVmTest([string]$ReleaseId,[string]$ReportPath) {
    $lock = Enter-AFEngine
    try {
        $release = Get-AFRelease $ReleaseId -Verify
        $path = Assert-AppForgePlainPath $ReportPath
        if ((Get-Item -LiteralPath $path).Length -gt 1048576) { throw 'VM report exceeds the size limit.' }
        $json = [IO.File]::ReadAllText($path); $report = $json | ConvertFrom-Json
        if ($report.schemaVersion -ne 1 -or $report.releaseId -cne $ReleaseId -or $report.metadataSha256 -ine $release.metadata_sha256 -or -not $report.vmName -or -not $report.cleanSnapshot -or -not $report.testedBy -or -not $report.testedAt) { throw 'VM report is incomplete or refers to another version.' }
        $testDate = [DateTimeOffset]::Parse([string]$report.testedAt)
        if ($testDate.UtcDateTime -gt [DateTime]::UtcNow.AddMinutes(5) -or $testDate.UtcDateTime -lt [DateTime]::Parse($release.created_at).ToUniversalTime()) { throw 'Inconsistent test date.' }
        foreach ($name in @('install','update','detection','uninstall')) { if ((Get-AppForgeProperty $report.steps $name) -isnot [bool] -or (Get-AppForgeProperty $report.steps $name) -ne $true) { throw ('VM test not passed: ' + $name) } }
        $id = [Guid]::NewGuid().ToString('N')
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
            (New-AFDbOperation 'INSERT INTO vm_tests(id,release_id,report_sha256,report,recorded_by,recorded_at) VALUES(@id,@release,@hash,@report,@actor,@at)' @{ id = $id; release = $ReleaseId; hash = Get-AFHash $json; report = $json; actor = Get-AFActor; at = [DateTime]::UtcNow.ToString('o') }),
            (New-AFAuditOperation 'vm-report-recorded' $ReleaseId 'Manual test report imported; this tool did not execute a VM test.')))
        return $id
    } finally { $lock.Dispose() }
}
function Approve-AFRelease([string]$ReleaseId,[string]$Reason) {
    if (-not $Reason.Trim() -or $Reason.Length -gt 1000) { throw 'An authorization comment is required.' }
    $lock = Enter-AFEngine
    try {
        $release = Get-AFRelease $ReleaseId -Verify
        $id = [Guid]::NewGuid().ToString('N')
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
            (New-AFDbOperation 'INSERT INTO approvals(id,release_id,test_id,metadata_sha256,approved_by,approved_at,reason) VALUES(@id,@release,NULL,@hash,@actor,@at,@reason)' @{ id = $id; release = $ReleaseId; hash = $release.metadata_sha256; actor = Get-AFActor; at = [DateTime]::UtcNow.ToString('o'); reason = $Reason }),
            (New-AFAuditOperation 'release-approved' $ReleaseId $Reason)))
        return $id
    } finally { $lock.Dispose() }
}
function Get-AFApproval([string]$ReleaseId) {
    $release = Get-AFRelease $ReleaseId -Verify
    $approvals = Get-AFRows 'SELECT * FROM approvals WHERE release_id=@release AND revoked_at IS NULL AND metadata_sha256=@hash ORDER BY approved_at DESC LIMIT 1' @{ release = $ReleaseId; hash = $release.metadata_sha256 }
    if ($approvals.Count -ne 1) { throw 'Manual authorization of this exact package is required before publication.' }
    return [PSCustomObject]$approvals[0]
}
function Revoke-AFApproval([string]$ReleaseId) {
    $lock=Enter-AFEngine
    try {
    $null = Invoke-AFDb 'UPDATE approvals SET revoked_at=@at WHERE release_id=@release AND revoked_at IS NULL' @{ release = $ReleaseId; at = [DateTime]::UtcNow.ToString('o') }
    Write-AFAudit 'approval-revoked' $ReleaseId 'No Intune assignments removed; existing deployments remain active.'
    } finally {$lock.Dispose()}
}
