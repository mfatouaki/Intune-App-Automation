# Offline contract: the catalogue preparer prefers x64, falls back to x86, and x86 apps are offered to x64 devices.
[CmdletBinding()]
param([string]$Root='')
$ErrorActionPreference='Stop'
if(-not $Root){$Root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))}
. (Join-Path $Root 'engine\lib\Core.ps1'); . (Join-Path $Root 'lib\Runner.ps1'); . (Join-Path $Root 'lib\Catalogue.Store.ps1'); . (Join-Path $Root 'lib\Catalogue.Preparer.ps1')
$script:checks=0
function Check($Condition,[string]$Message){if(-not $Condition){throw ('FAIL: '+$Message)};$script:checks++}
function New-Record([string[]]$Architectures){
    $installers=@($Architectures|ForEach-Object {[pscustomobject]@{Architecture=$_;InstallerType='msi';InstallerUrl=('https://download.contoso.com/tool-'+$_+'.msi');InstallerSha256=('A'*64);ProductCode='{11111111-2222-3333-4444-555555555555}'}})
    [pscustomobject]@{packageId='Contoso.Tool';manifest=[pscustomobject]@{PackageIdentifier='Contoso.Tool';PackageVersion='1.2.3';Publisher='Contoso';PackageName='Contoso Tool';Installers=$installers}}
}
$x86=New-CataloguePreparedProfile (New-Record @('x86'))
Check ($x86.architecture -eq 'x86') 'An x86-only package becomes a deployable x86 profile'
Check ($x86.catalogue.manifestUrl -match 'Contoso/Tool/1\.2\.3/') 'The x86 profile keeps the official manifest reference'
Check ((New-CataloguePreparedProfile (New-Record @('x86','x64'))).architecture -eq 'x64') 'x64 is preferred when both are published'
Check ((New-CataloguePreparedProfile (New-Record @('neutral'))).architecture -eq 'x64') 'Neutral installers stay x64 profiles'
$rejected=$false;try{$null=New-CataloguePreparedProfile (New-Record @('arm64'))}catch{$rejected=$_.Exception.Message -like 'No supported x64, x86*'}
Check $rejected 'arm64-only packages are still rejected'
# WinGet identifiers may contain '+' (Notepad++, VCRedist.2015+); other characters stay rejected.
$plus=New-Record @('x64');$plus.packageId='Notepad++.Notepad++';$plus.manifest.PackageIdentifier='Notepad++.Notepad++'
$plusProfile=New-CataloguePreparedProfile $plus
Check ($plusProfile.source.id -ceq 'Notepad++.Notepad++' -and $plusProfile.id -eq 'wg-notepad---notepad--') "WinGet identifiers containing '+' are accepted with a safe local ID"
$bad=New-Record @('x64');$bad.packageId='Contoso.Tool;x';$bad.manifest.PackageIdentifier='Contoso.Tool;x'
$rejected=$false;try{$null=New-CataloguePreparedProfile $bad}catch{$rejected=$_.Exception.Message -like 'A valid WinGet package identifier*'}
Check $rejected 'Other identifier characters are still rejected'
# Intune: an x86 app must stay applicable to x64 devices.
$publish=[IO.File]::ReadAllText((Join-Path $Root 'engine\lib\Intune.ps1'))
Check ($publish -match "allowedArchitectures=\`$\(if\(\`$options\.architecture -eq 'x86'\)\{'x86,x64'\}") 'x86 apps are allowed on x64 devices'
Write-Output ("{0} checks passed." -f $script:checks)
