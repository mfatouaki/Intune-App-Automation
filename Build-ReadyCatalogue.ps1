[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$MetadataPath,
    [string]$OutputPath=(Join-Path $PSScriptRoot 'catalogue\ready-catalogue.json'),
    [string]$ReportPath=(Join-Path $PSScriptRoot 'catalogue\preparation-report.json'),
    [string]$ExistingCatalogue=(Join-Path $PSScriptRoot 'catalogue\apps.json'),
    [ValidateSet('wingetSigned','exactPublishers')][string]$SignaturePolicy='wingetSigned'
)
$ErrorActionPreference='Stop'
$engine=Join-Path $PSScriptRoot 'engine\lib\Core.ps1'
if(-not [IO.File]::Exists($engine)){$engine=Join-Path (Split-Path -Parent $PSScriptRoot) 'AppForge-GUI\lib\Core.ps1'}
if(-not [IO.File]::Exists($engine)){throw 'The portable engine is missing.'}
. $engine
. (Join-Path $PSScriptRoot 'lib\Runner.ps1')
. (Join-Path $PSScriptRoot 'lib\Catalogue.Store.ps1')
. (Join-Path $PSScriptRoot 'lib\Catalogue.Preparer.ps1')
$existing=@()
if($ExistingCatalogue -and [IO.File]::Exists($ExistingCatalogue)){$document=Read-CatalogueMetadataJson $ExistingCatalogue;$existing=@($document.apps)}
Invoke-CataloguePreparation $MetadataPath $OutputPath $ReportPath $existing $SignaturePolicy
