#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string[]]$ProfilePath,[ValidateSet('auto','profiles','winget','recipes','external')][string]$Format='auto',[string]$StateDirectory='', [switch]$ReplaceExisting,[switch]$EnrichExisting)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'lib\Delivery.ps1');Assert-UpdateDelivery $PSScriptRoot
if(-not $StateDirectory){$StateDirectory=Join-Path $PSScriptRoot 'state'}
. (Join-Path $PSScriptRoot 'lib\Catalogue.Command.ps1')
. Initialize-CatalogueCommand $PSScriptRoot $StateDirectory
$stamp=Get-ConsoleConfigurationStamp (Get-CatalogueStorePath $StateDirectory)
$entries=Read-CatalogueImport $ProfilePath $PSScriptRoot $Format
$result=Merge-CatalogueProfiles (Read-CatalogueStore $PSScriptRoot $StateDirectory) $entries -ReplaceExisting:$ReplaceExisting -EnrichExisting:$EnrichExisting
$null=Save-CatalogueStore $result.document $StateDirectory $stamp
Write-Output ('Catalogue: {0} added, {1} replaced, {2} existing IDs kept. No deployments changed.' -f $result.added,$result.updated,$result.skipped)
