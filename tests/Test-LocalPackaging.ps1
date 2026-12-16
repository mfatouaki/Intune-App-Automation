# End-to-end local packaging test. No installer execution or Graph connection.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$engine=Join-Path $root 'engine'
. (Join-Path $engine 'lib\Core.ps1')
. (Join-Path $engine 'lib\Packaging.ps1')
. (Join-Path $engine 'lib\Intune.ps1')
. (Join-Path $engine 'lib\Catalogue.ps1')
. (Join-Path $root 'lib\Reporting.ps1')
. (Join-Path $root 'lib\Reporting.Mail.ps1')
. (Join-Path $root 'lib\Runner.ps1')
$data=Join-Path $env:TEMP ('IAA-ScriptPkg-'+[guid]::NewGuid().ToString('N').Substring(0,6))
Initialize-AF $engine $data
$null=Initialize-AFLocalTools
$feed=Join-Path $data 'fixture-source';$null=New-Item -ItemType Directory -Path $feed
# Existing signed Microsoft packager is inert payload content, not an app to deploy.
$file=Join-Path $feed 'Fixture.exe'
Copy-Item -LiteralPath (Get-AFTools).intuneWinAppUtil -Destination $file
$hash=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
[IO.File]::WriteAllText((Join-Path $feed 'appforge-update.json'),(@{version='1.2.3';installer='Fixture.exe';sha256=$hash}|ConvertTo-Json))
$document=[pscustomobject]@{
 schemaVersion=1
 connection=[pscustomobject]@{tenantId='11111111-2222-3333-4444-555555555555';clientId='22222222-3333-4444-5555-666666666666';authenticationMethod='certificate';certificateThumbprint=('a'*40)}
 apps=@([pscustomobject]@{
  id='local-fixture';name='NON-DEPLOYABLE local fixture';publisher='Microsoft Corporation';enabled=$true;autoPublish=$false
  source=@{type='local';folder=$feed};trustedPublishers=@('Microsoft Corporation');allowedDownloadHosts=@()
  installation=@{type='exe';arguments='/S';uninstallPath='%ProgramFiles%\Fixture\uninstall.exe';uninstallArguments='/S'}
  detection=@{type='file';path='%ProgramFiles%\Fixture\Fixture.exe'}
  groups=@();intuneAppId=''
 })
}
$null=Set-UpdateEngineConfiguration $document
# Only Intune baseline transport is replaced. Sources, SQLite, verification,
# wrappers, Microsoft packaging and encrypted content parsing remain real.
function Get-UpdateIntuneBaseline($App){return @{version='1.0.0';appId='';newApplication=$true}}
function Invoke-AppForgeGraph {throw 'Unexpected Graph call in local-only test'}
$results=Invoke-SimpleUpdateCycle $document Prepare
if($results[0].status -cne 'Prepared'){throw ('Local Prepare failed: '+$results[0].detail)}
$rows=Get-AFRows 'SELECT id FROM releases WHERE app_id=@app' @{app='local-fixture'}
if($rows.Count -ne 1){throw 'Expected one immutable release'}
$release=Get-AFRelease $rows[0]['id'] -Verify
$upload=Join-Path $data 'encrypted-content';$null=New-Item -ItemType Directory -Path $upload
$content=Read-AppForgeIntunePackage @{packagePath=$release.manifest.packagePath;manifest=@{packageSha256=$release.package_sha256};recipe=$release.manifest.app} $upload
if($content.setupFile -cne 'Install-Application.cmd' -or $content.sizeEncrypted -le 0){throw 'Intune content metadata invalid'}
$repeat=Invoke-SimpleUpdateCycle $document Prepare
if($repeat[0].status -cne 'Prepared' -or (Get-AFRows 'SELECT id FROM releases WHERE app_id=@app' @{app='local-fixture'}).Count -ne 1){throw 'Repeated run did not reuse the immutable package'}
if((Get-AFRows 'SELECT id FROM publications').Count -or (Get-AFRows 'SELECT id FROM approvals').Count){throw 'Local prepare must not approve or publish'}
Write-Output 'PASS: JSON configuration -> real local source -> SHA256/signature -> silent wrappers -> Microsoft .intunewin packaging -> encrypted content verification -> package reuse; no Graph writes or installer execution.'
# Exercise the real entry point in a fresh PowerShell process, with SourceOnly.
$configPath=Join-Path $data 'launcher-config.json'
$sourceOnlyDocument=$document|ConvertTo-Json -Depth 20|ConvertFrom-Json
$sourceOnlyDocument.connection=[pscustomobject]@{tenantId='';clientId='';authenticationMethod='certificate';certificateThumbprint=''}
[IO.File]::WriteAllText($configPath,($sourceOnlyDocument|ConvertTo-Json -Depth 20))
$output=& powershell.exe -NoProfile -NonInteractive -File (Join-Path $root 'Update-IntuneApps.ps1') -ConfigPath $configPath -StateDirectory (Join-Path $data 'launcher-state') -Mode Check -SourceOnly 2>&1
if($LASTEXITCODE -ne 0 -or ($output -join "`n") -notmatch 'Source checked'){throw ('SourceOnly launcher failed: '+($output -join "`n"))}
$reports=@(Get-ChildItem -LiteralPath (Join-Path $data 'launcher-state\logs') -Filter 'run-*.json')
if($reports.Count -ne 1 -or ((Get-Content $reports[0].FullName -Raw|ConvertFrom-Json).results[0].sourceVersion -cne '1.2.3')){throw 'Launcher report missing or incorrect'}
Write-Output 'PASS: real noninteractive launcher, source-only discovery without Intune configuration, exit code and JSON run report.'
$manifest=Get-Content (Join-Path $feed 'appforge-update.json') -Raw|ConvertFrom-Json
$manifest.version='not-a-version'
[IO.File]::WriteAllText((Join-Path $feed 'appforge-update.json'),($manifest|ConvertTo-Json))
$output=& powershell.exe -NoProfile -NonInteractive -File (Join-Path $root 'Update-IntuneApps.ps1') -ConfigPath $configPath -StateDirectory (Join-Path $data 'launcher-state') -Mode Check -SourceOnly 2>&1
if($LASTEXITCODE -ne 2){throw 'Application source failure must return exit code 2'}
Write-Output 'PASS: malformed source version yields failure report and exit code 2.'
$document.apps[0].enabled=$false
[IO.File]::WriteAllText($configPath,($document|ConvertTo-Json -Depth 20))
$output=& powershell.exe -NoProfile -NonInteractive -File (Join-Path $root 'Update-IntuneApps.ps1') -ConfigPath $configPath -StateDirectory (Join-Path $data 'disabled-state') -Mode Publish 2>&1
if($LASTEXITCODE -ne 0 -or ($output -join "`n") -notmatch 'No enabled applications'){throw 'Disabled app launch must succeed without Graph authentication'}
Write-Output 'PASS: disabled applications do not trigger source access or Graph authentication, including Publish mode.'
Write-Output ('Fixture state: '+$data)
