# Metadata-only initialization: no Graph connection, download or installer execution.
function Initialize-CatalogueCommand([string]$Root,[string]$State){
    $engine=Join-Path $Root 'engine'
    foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
    foreach($name in @('Runner','Console.Model','Catalogue.Api')){. (Join-Path $Root ('lib\'+$name+'.ps1'))}
    Initialize-AF $engine ([IO.Path]::GetFullPath($State))
}
