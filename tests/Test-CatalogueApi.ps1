[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model','Catalogue.Api')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$state=Join-Path $env:TEMP ('IAA-Api-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $state
$checks=0
function Check($condition,$name){if(-not $condition){throw ('FAIL: '+$name)};$script:checks++;Write-Output ('PASS: '+$name)}
function Reject($action,$name){$failed=$false;try{& $action|Out-Null}catch{$failed=$true};Check $failed $name}
$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json
$catalogue=Get-Content (Join-Path $root 'catalogue\apps.json') -Raw|ConvertFrom-Json
$ready=@($catalogue.apps|Where-Object {$_.catalogue.status -eq 'configured'})
$script:apiJson=@{apps=$ready}|ConvertTo-Json -Depth 30
function Get-ConsoleCatalogueJson($Uri){return $script:apiJson}
$entries=Read-ConsoleApiProfiles 'https://catalogue.example.com/profiles.json'
Check ($entries.Count -eq 34) 'API payload imports all 34 configured application profiles in one request'
Check (@($entries|Where-Object {$_.autoPublish -or $_.groups.Count -or $_.intuneAppId}).Count -eq 0) 'Remote profiles cannot enable publication or inject deployment targets'
$before=$document|ConvertTo-Json -Depth 30
$updated=Add-ConsoleCatalogueEntries $document $entries
Check (($updated.connection|ConvertTo-Json -Depth 20) -eq ($document.connection|ConvertTo-Json -Depth 20)) 'Bulk API import preserves saved Intune connection settings'
Check (($document|ConvertTo-Json -Depth 30) -eq $before) 'Import does not modify the original document before atomic save'
$config=Join-Path $state 'apps.json';$stamp=Save-ConsoleConfiguration $updated $config ''
$again=Add-ConsoleCatalogueEntries (Read-UpdateConfiguration $config) $entries
Check ($again.apps.Count -eq $updated.apps.Count) 'Repeated catalogue imports preserve existing apps and do not duplicate them'
Reject {Read-ConsoleApiProfiles 'http://catalogue.example.com/apps.json'} 'Unencrypted catalogue URLs are rejected'
Reject {Read-ConsoleApiProfiles 'https://user:password@catalogue.example.com/apps.json'} 'Credentials embedded in catalogue URLs are rejected'
$script:apiJson='{ "apps": [{"id":"missing-settings"}] }'
Reject {Read-ConsoleApiProfiles 'https://catalogue.example.com/apps.json'} 'Incomplete remote entries are rejected before they reach the configuration'
Check ((Get-ConsoleConfigurationStamp $config) -eq $stamp) 'Invalid catalogue payload leaves the saved configuration untouched'
$bytes=[Text.Encoding]::UTF8.GetBytes('{"apps":[]}');$stream=[IO.MemoryStream]::new($bytes)
try{Check ((Read-ConsoleCatalogueStream $stream) -eq '{"apps":[]}') 'Actual bounded response reader preserves JSON bytes'}finally{$stream.Dispose()}
$stream=[IO.MemoryStream]::new((New-Object byte[] 1048577))
try{Reject {Read-ConsoleCatalogueStream $stream} 'Oversized API responses are rejected while reading the stream'}finally{$stream.Dispose()}
Write-Output ('Checks: '+$checks+'. Real JSON validation, configuration persistence and stream limits; API transport is a fixture. No deployment.')
