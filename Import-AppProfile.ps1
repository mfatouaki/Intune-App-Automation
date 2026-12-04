#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ProfilePath,[string]$ConfigPath='',[string]$StateDirectory='')
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'lib\Delivery.ps1')
Assert-UpdateDelivery $PSScriptRoot
if(-not $ConfigPath){$ConfigPath=Join-Path $PSScriptRoot 'apps.json'}
if(-not $StateDirectory){$StateDirectory=Join-Path $PSScriptRoot 'state'}
$engine=Join-Path $PSScriptRoot 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model')){. (Join-Path $PSScriptRoot ('lib\'+$name+'.ps1'))}
Initialize-AF $engine ([IO.Path]::GetFullPath($StateDirectory))
$document=Read-UpdateConfiguration $ConfigPath
$stamp=Get-ConsoleConfigurationStamp $ConfigPath
$entries=Read-ConsoleAppProfiles $ProfilePath
$updated=Add-ConsoleCatalogueEntries $document $entries
$null=Save-ConsoleConfiguration $updated $ConfigPath $stamp
Write-Output (([string]($updated.apps.Count-$document.apps.Count))+' application(s) added. Existing settings preserved. New apps have automatic publication off; choose groups before enabling it.')
