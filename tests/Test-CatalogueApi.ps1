# Metadata transport contracts only: no internet request.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($n in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$n+'.ps1'))}
foreach($n in @('Runner','Console.Model','Catalogue.Api')){. (Join-Path $root ('lib\'+$n+'.ps1'))}
$state=Join-Path $env:TEMP ('IAA-API-'+[guid]::NewGuid().ToString('N').Substring(0,8));Initialize-AF $engine $state
$script:checks=0
function Check($Condition,$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++;Write-Output ('PASS: '+$Name)}
function Reject($Action,$Name){$blocked=$false;try{& $Action|Out-Null}catch{$blocked=$true};Check $blocked $Name}
foreach($url in @('http://example.com/apps.json','https://user:password@example.com/apps.json','https://example.com/apps.json#fragment','https://example.com/file.exe','https://example.com/file.msi','https://example.com/file.zip')){Reject {Assert-ConsoleCatalogueUri $url} ('Metadata URI rejected: '+$url.Replace('user:password@','[userinfo]@'))}
Check ((Assert-ConsoleCatalogueUri 'https://example.com/apps.json').Scheme -eq 'https') 'HTTPS JSON endpoint accepted'
$stream=[IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes('{"id":"example"}'))
try{Check ((Read-ConsoleCatalogueStream $stream) -eq '{"id":"example"}') 'UTF-8 metadata read'}finally{$stream.Dispose()}
$stream=[IO.MemoryStream]::new((New-Object byte[] 67108865))
try{Reject {Read-ConsoleCatalogueStream $stream} 'Oversized response rejected while reading'}finally{$stream.Dispose()}
$stream=[IO.MemoryStream]::new([byte[]]@(255,255))
try{Reject {Read-ConsoleCatalogueStream $stream} 'Invalid UTF-8 rejected'}finally{$stream.Dispose()}
function Get-ConsoleCatalogueJson($Uri){return '{"id":"api-only","name":"API only","publisher":"Vendor","url":"https://vendor.example/setup.exe","version":"1.0"}'}
$entries=Read-ConsoleApiProfiles 'https://example.com/apps.json' $root
Check ($entries.Count -eq 1 -and $entries[0].catalogue.missing -contains 'Update source missing' -and -not $entries[0].enabled) 'API snapshot stays incomplete and inactive'
Reject {Convert-CatalogueMetadata @{schemaVersion=9;apps=@(@{id='wrong'})}} 'Unknown profile schema rejected'
Reject {Convert-CatalogueProfile @{id='wrong';source='invalid'}} 'Malformed nested metadata rejected'
Write-Output ('Checks: '+$script:checks+'. JSON fixture transport only; no network or executable download.')
