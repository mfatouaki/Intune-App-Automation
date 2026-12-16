# Select metadata, never executable commands, from a JSON catalogue.
function Select-AFJsonInstaller($Document,$Recipe) {
    $path=[string](Get-AppForgeProperty $Recipe 'itemsPath' '')
    $selection=Get-AppForgeProperty $Recipe 'sourceSelection' $null
    if(-not $path -and -not $selection){return $Document}
    $items=$Document
    if($path){
        foreach($key in $path.Split('.')){
            if($null -eq $items -or $null -eq $items.PSObject.Properties[$key]){throw ('JSON installer collection missing: '+$path)}
            $items=$items.$key
        }
    }
    $matches=@(foreach($item in @($items)){
        $accept=$true
        if($selection){foreach($property in $selection.PSObject.Properties){
            $actual=Get-AppForgeProperty $item $property.Name $null
            if($null -eq $actual -or [string]$actual -cne [string]$property.Value){$accept=$false;break}
        }}
        if($accept){$item}
    })
    if($matches.Count -ne 1){throw ('JSON installer selector is ambiguous or incompatible: '+$matches.Count+' matches. Choose architecture, scope, channel and installer format explicitly.')}
    return $matches[0]
}
