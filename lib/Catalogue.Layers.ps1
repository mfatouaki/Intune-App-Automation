function Get-CatalogueIdentityKey($Entry) {
    if((Get-AppForgeProperty (Get-AppForgeProperty $Entry 'source' $null) 'type' '') -ne 'winget'){return ''}
    return ('winget|'+([string]$Entry.source.id).ToLowerInvariant()+'|'+(Get-AppForgeProperty $Entry 'context' 'system')+'|'+(Get-AppForgeProperty $Entry 'architecture' 'x64'))
}
function Read-CatalogueLayers([string]$Root,[string]$State) {
    $path=Get-CatalogueStorePath $State
    $seed=Join-Path $Root 'catalogue\ready-catalogue.json'
    if(-not [IO.File]::Exists($seed)){$seed=Join-Path $Root 'catalogue\apps.json'}
    $stamp=(Get-ConsoleConfigurationStamp $path)+'|'+(Get-ConsoleConfigurationStamp $seed)
    $cache=Get-Variable CatalogueLayerCache -Scope Script -ErrorAction SilentlyContinue
    if($cache -and $cache.Value.root -eq $Root -and $cache.Value.state -eq $State -and $cache.Value.stamp -ceq $stamp){return Copy-CatalogueObject $cache.Value.document}
    $base=Read-CatalogueMetadataJson $seed
    $saved=if([IO.File]::Exists($path)){Read-CatalogueMetadataJson $path}else{[pscustomobject]@{schemaVersion=1;apps=@()}}
    if($base.schemaVersion -ne 1 -or $saved.schemaVersion -ne 1 -or @($base.apps).Count -gt 20000 -or @($saved.apps).Count -gt 20000){throw 'Unsupported catalogue schema or profile count.'}
    $deleted=Get-AppForgeProperty $saved 'deletedIds' @();$deleted=@($deleted)
    $deletedSources=Get-AppForgeProperty $saved 'deletedSources' @();$deletedSources=@($deletedSources)
    if($deleted.Count -gt 20000 -or $deletedSources.Count -gt 20000 -or @($deleted|Where-Object {$_ -isnot [string] -or $_ -notmatch '^[A-Za-z0-9_-]{1,80}$'}).Count){throw 'Invalid catalogue deletion records.'}
    $trusted=Test-CatalogueBundledVerification $Root $seed
    $baseMap=@{};$baseKeys=@{}
    $validation=Get-Variable CatalogueValidationCache -Scope Script -ErrorAction SilentlyContinue
    if(-not $validation){$script:CatalogueValidationCache=@{}}
    foreach($entry in @($base.apps)){
        if($baseMap.ContainsKey($entry.id)){throw 'Duplicate bundled catalogue application ID.'}
        $baseMap[$entry.id]=$entry
        $baseKeys[$entry.id]=Get-CatalogueEditableKey $entry
        if($trusted -and $entry.catalogue.status -eq 'configured'){
            $script:CatalogueValidationCache[(Get-CatalogueSettingsKey $entry)]=''
        }
    }
    $map=@{};$identities=@{}
    foreach($entry in @($saved.apps)){
        if($map.ContainsKey($entry.id)){throw 'Duplicate saved catalogue application ID.'}
        $checked=if($trusted -and $baseKeys.ContainsKey($entry.id) -and $baseKeys[$entry.id] -ceq (Get-CatalogueEditableKey $entry)){$entry}else{Convert-CatalogueProfile $entry}
        $map[$checked.id]=$checked;$identity=Get-CatalogueIdentityKey $checked
        if($identity){$identities[$identity]=$checked.id}
    }
    $baseIds=@{}
    foreach($entry in @($base.apps)){
        if($baseIds.ContainsKey($entry.id)){throw 'Duplicate bundled catalogue application ID.'};$baseIds[$entry.id]=$true
        $identity=Get-CatalogueIdentityKey $entry
        if($map.ContainsKey($entry.id) -or $entry.id -in $deleted -or ($identity -and ($identities.ContainsKey($identity) -or $identity -in $deletedSources))){continue}
        $checked=if($trusted -and $entry.catalogue.status -eq 'configured'){$entry}else{Convert-CatalogueProfile $entry}
        $map[$checked.id]=$checked
        if($identity){$identities[$identity]=$checked.id}
    }
    if($map.Count -gt 20000){throw 'Combined catalogue exceeds 20000 profiles.'}
    $document=[pscustomobject]@{schemaVersion=1;catalogueVersion=(Get-AppForgeProperty $base 'catalogueVersion' '1');apps=@($map.Values|Sort-Object name,id);deletedIds=$deleted;deletedSources=$deletedSources}
    $script:CatalogueLayerCache=@{root=$Root;state=$State;stamp=$stamp;document=$document;baseKeys=$baseKeys}
    return Copy-CatalogueObject $document
}
function Export-ReadyCatalogue($Document,[string]$Path) {
    $path=Assert-AppForgePlainPath ([IO.Path]::GetFullPath($Path))
    if([IO.Path]::GetExtension($path) -ine '.json'){throw 'Choose a JSON output file.'}
    $entries=@(foreach($entry in @($Document.apps)){
        Assert-CatalogueDeclarativeProfile $entry
        if((Get-CatalogueMissingSettings $entry).Count){continue}
        $copy=Copy-CatalogueObject $entry
        $copy.PSObject.Properties.Remove('profile')
        foreach($pair in @(@('enabled',$false),@('autoPublish',$false),@('groups',@()),@('intuneAppId',''))){
            $property=$copy.PSObject.Properties[$pair[0]]
            if($property){$property.Value=$pair[1]}else{$copy.PSObject.Properties.Add([Management.Automation.PSNoteProperty]::new($pair[0],$pair[1]))}
        }
        $copy
    })
    $temp=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($temp,(@{schemaVersion=1;catalogueVersion='2.0';apps=$entries}|ConvertTo-Json -Depth 40 -Compress),[Text.UTF8Encoding]::new($false))
        if((Get-Item -LiteralPath $temp).Length -gt 67108864){throw 'Ready export exceeds 64 MB.'}
        if([IO.File]::Exists($path)){[IO.File]::Replace($temp,$path,[Management.Automation.Language.NullString]::Value)}else{[IO.File]::Move($temp,$path)}
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
    return @{count=$entries.Count;path=$path}
}
