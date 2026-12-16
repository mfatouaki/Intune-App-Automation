# Only the catalogue shipped with this runtime can use build-time validation.
# Imported JSON always passes the normal profile validator before it is saved.
function Get-CatalogueSettingsKey($Entry) {
    return [IntuneAppAutomation.MetadataClone]::Key($Entry,$true)
}
function Get-CatalogueEditableKey($Entry) {
    return [IntuneAppAutomation.MetadataClone]::Key($Entry,$false)
}
function Test-CatalogueBundledVerification([string]$Root,[string]$Path) {
    $expected=Join-Path $Root 'catalogue\ready-catalogue.json'
    if([IO.Path]::GetFullPath($Path) -ine [IO.Path]::GetFullPath($expected)){return $false}
    $inventory=Join-Path $Root 'runtime-files.json'
    if(-not [IO.File]::Exists($inventory)){return $false}
    $document=[IO.File]::ReadAllText($inventory)|ConvertFrom-Json
    $hashes=Get-AppForgeProperty $document 'hashes' $null
    # Inventory keys use forward slashes, as written by Update-RuntimeInventory.ps1.
    $hash=[string](Get-AppForgeProperty $hashes 'catalogue/ready-catalogue.json' '')
    if($hash -notmatch '^[a-fA-F0-9]{64}$'){return $false}
    return (Get-ConsoleConfigurationStamp $Path) -ieq $hash
}
