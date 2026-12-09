# Offline contract: vendor checksum files (SHA256SUMS) as the trusted hash of a JSON source.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop';Set-StrictMode -Version 2
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Checksum-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$script:checks=0
function Check($Condition,$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++}
function Blocked([scriptblock]$Action,$Name){$failed=$false;try{& $Action|Out-Null}catch{$failed=$true};Check $failed $Name}
function Invoke-AppForgePublicDownload {throw 'Test attempted network access'}
try{
    $script:sums=('1'*64)+"  win64/en-US/Firefox Setup 162.0.exe`n"+('2'*64)+"  win64/fr/Firefox Setup 162.0.exe`n"+('3'*64)+" *node-v1-x64.msi`n"+('4'*64)+"  ../x/evil.exe`n"
    function Read-AppForgePublicText {$script:sums}
    $hosts=@('archive.mozilla.org','nodejs.org')
    Check ((Get-AFChecksumFileHash 'https://archive.mozilla.org/s' 'https://archive.mozilla.org/pub/162.0/win64/en-US/Firefox%20Setup%20162.0.exe' $hosts $data) -eq ('1'*64)) 'Full relative path selects the right locale'
    Check ((Get-AFChecksumFileHash 'https://nodejs.org/s' 'https://nodejs.org/dist/v1/node-v1-x64.msi' $hosts $data) -eq ('3'*64)) 'Binary-mode marker (*) is accepted'
    Blocked {Get-AFChecksumFileHash 'https://archive.mozilla.org/s' 'https://archive.mozilla.org/win64/de/Firefox%20Setup%20162.0.exe' $hosts $data} 'Installer missing from the checksum file is blocked'
    Blocked {Get-AFChecksumFileHash 'https://evil.example/s' 'https://archive.mozilla.org/a.exe' $hosts $data} 'Checksum file on an unapproved host is blocked'
    Blocked {Get-AFChecksumFileHash 'https://archive.mozilla.org/s' 'https://archive.mozilla.org/x/evil.exe' $hosts $data} 'Parent-path entries are ignored'
    $script:sums=('5'*64)+"  a.exe`n"+('6'*64)+"  a.exe`n"
    Blocked {Get-AFChecksumFileHash 'https://archive.mozilla.org/s' 'https://archive.mozilla.org/a.exe' $hosts $data} 'Ambiguous checksum lines are blocked'

    $entry=(Get-Content (Join-Path $root 'catalogue\ready-catalogue.json') -Raw|ConvertFrom-Json).apps|Where-Object id -eq 'mozilla-firefox'
    $app=Convert-UpdateApplication $entry
    Check ($app.sourceType -eq 'json' -and $app.checksumTemplate -like 'https://archive.mozilla.org/*/SHA256SUMS' -and -not $app.hashPath -and -not $app.urlPath -and $app.downloadTemplate) 'Firefox profile maps to JSON version + URL template + checksum file'
    Check (@($app.fallbackSources).Count -eq 1 -and @($app.fallbackSources)[0].sourceType -eq 'winget') 'WinGet stays as the alternate source'
    $both=$entry|ConvertTo-Json -Depth 20|ConvertFrom-Json;$both.source|Add-Member hashField 'sha' -Force
    Check (-not (Convert-UpdateApplication $both).hashPath) 'A checksum template replaces the JSON hash field'
    $bad=$entry|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.source.checksumTemplate='https://{version}.example/SHA256SUMS'
    Blocked {Convert-UpdateApplication $bad} 'Checksum host cannot be templated'
    $bad.source.checksumTemplate='http://archive.mozilla.org/{version}/SHA256SUMS'
    Blocked {Convert-UpdateApplication $bad} 'Checksum file must use HTTPS'
    Write-Output ("{0} checks passed." -f $script:checks)
}finally{Remove-Item -LiteralPath $data -Recurse -Force -ErrorAction SilentlyContinue}
