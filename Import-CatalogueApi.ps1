#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ApiUrl,[string]$ConfigPath='',[string]$StateDirectory='')
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'lib\Delivery.ps1');Assert-UpdateDelivery $PSScriptRoot
if(-not $ConfigPath){$ConfigPath=Join-Path $PSScriptRoot 'apps.json'}
if(-not $StateDirectory){$StateDirectory=Join-Path $PSScriptRoot 'state'}
$engine=Join-Path $PSScriptRoot 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model','Catalogue.Api')){. (Join-Path $PSScriptRoot ('lib\'+$name+'.ps1'))}
Initialize-AF $engine ([IO.Path]::GetFullPath($StateDirectory))
$document=Read-UpdateConfiguration $ConfigPath;$stamp=Get-ConsoleConfigurationStamp $ConfigPath
$entries=Read-ConsoleApiProfiles $ApiUrl
$updated=Add-ConsoleCatalogueEntries $document $entries
$null=Save-ConsoleConfiguration $updated $ConfigPath $stamp
Write-Output (([string]($updated.apps.Count-$document.apps.Count))+' applications imported. Existing settings preserved; automatic publication is off for new apps. Open the console to choose groups and check/package them.')
