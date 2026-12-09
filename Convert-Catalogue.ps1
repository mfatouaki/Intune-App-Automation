#requires -Version 5.1
[CmdletBinding(DefaultParameterSetName='File')]
param([Parameter(Mandatory,ParameterSetName='File')][string[]]$InputPath,
 [Parameter(Mandatory,ParameterSetName='Api')][string]$ApiUrl,
 [Parameter(Mandatory)][string]$OutputPath,
 [ValidateSet('auto','profiles','winget','recipes','external')][string]$Format='auto',
 [string]$ReleasesPath='', [string]$StateDirectory='', [switch]$IncludeIncomplete)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'lib\Delivery.ps1');Assert-UpdateDelivery $PSScriptRoot
if(-not $StateDirectory){$StateDirectory=Join-Path $PSScriptRoot 'state'}
. (Join-Path $PSScriptRoot 'lib\Catalogue.Command.ps1')
. Initialize-CatalogueCommand $PSScriptRoot $StateDirectory
$entries=if($PSCmdlet.ParameterSetName -eq 'Api'){Read-ConsoleApiProfiles $ApiUrl $PSScriptRoot $Format}else{Read-CatalogueImport $InputPath $PSScriptRoot $Format $ReleasesPath}
$path=Assert-AppForgePlainPath ([IO.Path]::GetFullPath($OutputPath))
if([IO.Path]::GetExtension($path) -ine '.json'){throw 'Output must be a JSON file.'}
if([IO.File]::Exists($path)){throw 'Output exists. Choose a new file name.'}
if($IncludeIncomplete){
    $json=[pscustomobject]@{schemaVersion=1;apps=@($entries)}|ConvertTo-Json -Depth 40 -Compress
    if([Text.Encoding]::UTF8.GetByteCount($json) -gt 67108864){throw 'Converted catalogue exceeds 64 MB.'}
    [IO.File]::WriteAllText($path,$json,[Text.UTF8Encoding]::new($false))
    Write-Output ('Converted '+@($entries).Count+' metadata entries, including incomplete profiles.')
}else{
    $result=Export-ReadyCatalogue ([pscustomobject]@{apps=@($entries)}) $path
    Write-Output ('Exported '+$result.count+' complete profiles; '+(@($entries).Count-$result.count)+' incomplete entries excluded. Import this JSON in Catalogue.')
}
