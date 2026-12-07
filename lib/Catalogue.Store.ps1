# A single editable catalogue, stored beside operational state, independent of deployments.
function Copy-CatalogueObject($Value){return $Value|ConvertTo-Json -Depth 40|ConvertFrom-Json}
function Get-CatalogueMissingSettings($Entry){
    $missing=[Collections.Generic.List[string]]::new()
    if(-not (Get-AppForgeProperty $Entry 'name' '')){$missing.Add('Application name missing')}
    if(-not (Get-AppForgeProperty $Entry 'publisher' '')){$missing.Add('Publisher name missing')}
    $source=Get-AppForgeProperty $Entry 'source' $null
    if(-not $source -or -not (Get-AppForgeProperty $source 'type' '')){$missing.Add('Update source missing')}
    elseif($source.type -eq 'winget' -and -not (Get-AppForgeProperty $source 'id' '')){$missing.Add('WinGet package ID missing')}
    elseif($source.type -ne 'winget' -and $source.type -ne 'local' -and -not (Get-AppForgeProperty $source 'url' '')){$missing.Add('Update source URL missing')}
    $install=Get-AppForgeProperty $Entry 'installation' $null
    $kind=Get-AppForgeProperty $install 'type' ''
    if($kind -notin @('msi','exe')){$missing.Add('Supported EXE/MSI installer type missing')}
    if(-not (Get-AppForgeProperty $install 'arguments' '')){$missing.Add('Silent install arguments missing')}
    if($kind -eq 'exe'){
        $method=Get-AppForgeProperty $install 'uninstallMethod' 'path'
        if($method -eq 'registry'){
            if(-not (Get-AppForgeProperty (Get-AppForgeProperty $Entry 'detection' $null) 'displayNamePattern' '')){$missing.Add('Uninstall product identity missing')}
        }elseif(-not (Get-AppForgeProperty $install 'uninstallPath' '')){$missing.Add('Uninstall command missing')}
        if(-not (Get-AppForgeProperty $install 'uninstallArguments' '')){$missing.Add('Silent uninstall arguments missing')}
    }
    $detect=Get-AppForgeProperty $Entry 'detection' $null
    switch(Get-AppForgeProperty $detect 'type' ''){
        'msi' {if(-not (Get-AppForgeProperty $detect 'productCode' '')){$missing.Add('MSI detection identity missing')}}
        'file' {if(-not (Get-AppForgeProperty $detect 'path' '')){$missing.Add('Detection file path missing')}}
        'registry' {
            if(-not (Get-AppForgeProperty $detect 'path' '') -or -not (Get-AppForgeProperty $detect 'valueName' '')){$missing.Add('Detection registry path/value missing')}
        }
        default {$missing.Add('Detection method missing')}
    }
    $hosts=Get-AppForgeProperty $Entry 'allowedDownloadHosts' @()
    $publishers=Get-AppForgeProperty $Entry 'trustedPublishers' @()
    if(-not @($hosts).Count){$missing.Add('Approved download domains missing')}
    if(-not @($publishers).Count){$missing.Add('Approved Authenticode publishers missing')}
    if((Get-AppForgeProperty (Get-AppForgeProperty $Entry 'catalogue' $null) 'trustReviewRequired' $false) -eq $true){$missing.Add('Review imported domain/publisher trust settings')}
    if(-not $missing.Count){
        # Cache unchanged declarative settings within this process; browsing must not
        # revalidate every reviewed profile on each search or button refresh.
        $cacheVariable=Get-Variable CatalogueValidationCache -Scope Script -ErrorAction SilentlyContinue
        if(-not $cacheVariable){$script:CatalogueValidationCache=@{}}
        $settings=Copy-CatalogueObject $Entry;$settings.PSObject.Properties.Remove('catalogue')
        $key=$settings|ConvertTo-Json -Depth 40 -Compress
        if(-not $script:CatalogueValidationCache.ContainsKey($key)){
            $errorText='';try{$null=Convert-UpdateApplication $Entry}catch{$errorText=$_.Exception.Message}
            if($script:CatalogueValidationCache.Count -gt 1000){$script:CatalogueValidationCache.Clear()}
            $script:CatalogueValidationCache[$key]=$errorText
        }
        if($script:CatalogueValidationCache[$key]){$missing.Add($script:CatalogueValidationCache[$key])}
    }
    return ,@($missing.ToArray())
}
function Convert-CatalogueProfile($Entry){
    $copy=Copy-CatalogueObject $Entry
    if((Get-AppForgeProperty $copy 'id' '') -notmatch '^[A-Za-z0-9_-]{1,80}$'){throw 'Catalogue profiles require a unique ID (letters, numbers, underscores or hyphens).'}
    foreach($field in @('source','installation','detection','catalogue')){
        $value=Get-AppForgeProperty $copy $field $null
        if($null -ne $value -and $value -isnot [pscustomobject] -and $value -isnot [Collections.IDictionary]){throw ($field+' must be a JSON object.')}
    }
    if(-not (Get-AppForgeProperty $copy 'name' '')){$copy|Add-Member name $copy.id -Force}
    foreach($field in @('scriptContent','detectionScript','installScript','uninstallScript','detectionScriptPath','customDeploymentScriptPath')){
        if(Get-AppForgeProperty $copy $field ''){throw 'Catalogue imports accept declarative metadata, not executable scripts.'}
    }
    if(Get-AppForgeProperty (Get-AppForgeProperty $copy 'detection' $null) 'scriptContent' ''){throw 'Remote detection scripts are not accepted.'}
    $copy.PSObject.Properties.Remove('profile')
    $copy|Add-Member enabled $false -Force;$copy|Add-Member autoPublish $false -Force
    $copy|Add-Member groups @() -Force;$copy|Add-Member intuneAppId '' -Force
    $copy|Add-Member context (Get-AppForgeProperty $copy 'context' 'system') -Force
    $metadata=Get-AppForgeProperty $copy 'catalogue' ([pscustomobject]@{})
    foreach($pair in @(@('category','Custom'),@('packageId',$copy.id))){if(-not (Get-AppForgeProperty $metadata $pair[0] '')){$metadata|Add-Member $pair[0] $pair[1] -Force}}
    $copy|Add-Member catalogue $metadata -Force
    $missing=Get-CatalogueMissingSettings $copy
    $metadata|Add-Member status $(if($missing.Count){'source-review'}else{'configured'}) -Force
    $metadata|Add-Member missing $missing -Force
    $metadata|Add-Member reason $(if($missing.Count){$missing -join '; '}else{'Complete configuration. Installer verification occurs during packaging.'}) -Force
    return $copy
}
function Get-CatalogueStorePath([string]$State){return Join-Path $State 'catalogue.json'}
function Read-CatalogueStore([string]$Root,[string]$State){
    $path=Get-CatalogueStorePath $State
    $seed=if([IO.File]::Exists($path)){$path}else{Join-Path $Root 'catalogue\apps.json'}
    $doc=Read-CatalogueMetadataJson $seed
    if($doc.schemaVersion -ne 1){throw 'Unsupported catalogue schema.'}
    $ids=@{};$entries=@(foreach($entry in @($doc.apps)){
        if($ids.ContainsKey($entry.id)){throw 'Duplicate catalogue application ID.'};$ids[$entry.id]=$true
        Convert-CatalogueProfile $entry
    })
    return [pscustomobject]@{schemaVersion=1;apps=$entries}
}
function Read-CatalogueMetadataJson([string]$Path){
    $full=Assert-AppForgePlainPath ([IO.Path]::GetFullPath($Path))
    if([IO.Path]::GetExtension($full) -ine '.json' -or -not [IO.File]::Exists($full) -or (Get-Item -LiteralPath $full).Length -gt 1048576){throw 'Choose a JSON metadata file smaller than 1 MB.'}
    return [IO.File]::ReadAllText($full)|ConvertFrom-Json
}
function Save-CatalogueStore($Document,[string]$State,[string]$ExpectedStamp){
    $path=Get-CatalogueStorePath $State
    $null=New-Item -ItemType Directory -Path $State -Force
    $lock=[IO.File]::Open($path+'.lock',[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    $temp=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        if((Get-ConsoleConfigurationStamp $path) -cne $ExpectedStamp){throw 'Catalogue changed in another console. Reopen it before saving.'}
        if(@($Document.apps).Count -gt 500){throw 'Maximum 500 catalogue applications.'}
        $ids=@{};$entries=@(foreach($entry in @($Document.apps)){if($ids.ContainsKey($entry.id)){throw 'Duplicate catalogue ID.'};$ids[$entry.id]=$true;Convert-CatalogueProfile $entry})
        [IO.File]::WriteAllText($temp,([pscustomobject]@{schemaVersion=1;apps=$entries}|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
        if((Get-Item -LiteralPath $temp).Length -gt 1048576){throw 'Catalogue exceeds 1 MB; reduce its size.'}
        if([IO.File]::Exists($path)){[IO.File]::Replace($temp,$path,[Management.Automation.Language.NullString]::Value)}else{[IO.File]::Move($temp,$path)}
        return Get-ConsoleConfigurationStamp $path
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)};$lock.Dispose()}
}
function Merge-CatalogueProfiles($Document,$Entries,[switch]$ReplaceExisting){
    $copy=Copy-CatalogueObject $Document;$added=0;$updated=0;$skipped=0
    $map=@{};foreach($entry in @($copy.apps)){$map[$entry.id]=$entry}
    foreach($entry in @($Entries)){
        $checked=Convert-CatalogueProfile $entry
        if($map.ContainsKey($checked.id)){if(-not $ReplaceExisting){$skipped++;continue};$updated++}else{$added++}
        $map[$checked.id]=$checked
    }
    $copy.apps=@($map.Values|Sort-Object name,id)
    if($copy.apps.Count -gt 500){throw 'Maximum 500 catalogue applications.'}
    return @{document=$copy;added=$added;updated=$updated;skipped=$skipped}
}
function Get-ConsoleCatalogue([string]$Root){
    $consoleVariable=Get-Variable Console -Scope Script -ErrorAction SilentlyContinue
    $state=if($consoleVariable -and $consoleVariable.Value -and $consoleVariable.Value.root -eq $Root){$consoleVariable.Value.state}else{Join-Path $Root 'state'}
    return ,@((Read-CatalogueStore $Root $state).apps)
}
function Convert-LegacyDeploymentEntry($Entry){
    if(-not (Get-AppForgeProperty $Entry 'profile' '')){return $Entry}
    $raw=Convert-UpdateApplication $Entry
    $copy=Convert-EngineProfileToCatalogue $raw
    $defaults=@{id=$Entry.id;enabled=$false;autoPublish=$false;groups=@();intuneAppId=''}
    foreach($field in @('id','enabled','autoPublish','groups','intuneAppId')){$copy|Add-Member $field (Get-AppForgeProperty $Entry $field $defaults[$field]) -Force}
    return $copy
}
function Convert-EngineProfileToCatalogue($Raw){
    $source=switch($Raw.sourceType){
        'winget' {@{type='winget';id=$Raw.packageId;versionDiscovery='microsoftIndex'}}
        'github' {@{type='github';url=('https://github.com/'+$Raw.repository);assetPattern=$Raw.assetPattern;versionPattern=(Get-AppForgeProperty $Raw 'versionPattern' '')}}
        'json' {@{type='json';url=$Raw.sourceURL;versionField=$Raw.versionPath;urlField=$Raw.urlPath;hashField=$Raw.hashPath}}
        default {@{type=$Raw.sourceType}}
    }
    $registryName=Get-AppForgeProperty $Raw 'registryDisplayName' ''
    $result=[pscustomobject]@{id=$Raw.id;name=$Raw.name;publisher=$Raw.vendor;context=(Get-AFRunAsAccount $Raw);source=$source
        installation=@{type=$Raw.installerType;arguments=$Raw.installArgs;uninstallPath=$Raw.uninstallPath;uninstallArguments=$Raw.uninstallArgs;uninstallMethod=$(if($registryName){'registry'}else{'path'})}
        detection=@{type=$Raw.detectionType;path=$Raw.detectionPath;valueName=$Raw.detectionValue;productCode=$Raw.productCode;displayNamePattern=$registryName}
        allowedDownloadHosts=@(Get-AppForgeAllowedHosts $Raw);trustedPublishers=@($Raw.trustedPublishers)
        catalogue=@{category='Existing profiles';packageId=(Get-AppForgeProperty $Raw 'packageId' $Raw.id)}
    }
    if($registryName){$result.detection.path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall';$result.detection.valueName='DisplayVersion';$result.installation.uninstallArguments=Get-AppForgeProperty $Raw 'registryUninstallArgs' $Raw.uninstallArgs}
    foreach($field in @('description','uninstallPrevious','fallbackSources','detectionOutput','cleanup','intuneRetention','architecture','minimumOS','dependencies','iconPath','restartBehavior')){if($null -ne $Raw.PSObject.Properties[$field]){$result|Add-Member $field $Raw.$field -Force}}
    if($Raw.sourceType -eq 'json'){$result.source['itemsPath']=Get-AppForgeProperty $Raw 'itemsPath' ''; $result.source['select']=Get-AppForgeProperty $Raw 'sourceSelection' $null}
    if($Raw.sourceType -eq 'winget'){$result.source['installerLocale']=Get-AppForgeProperty $Raw 'installerLocale' ''; $result.source['versionDiscovery']=Get-AppForgeProperty $Raw 'versionDiscovery' 'microsoftIndex'}
    if($Raw.sourceType -eq 'local'){$result.source['folder']=Get-AppForgeProperty $Raw 'localSourceFolder' ''}
    $alternates=Get-AppForgeProperty $Raw 'fallbackSources' @()
    if(@($alternates).Count){$result|Add-Member fallbackSources @(foreach($alternate in $alternates){
        switch($alternate.sourceType){
            'json' {@{type='json';url=$alternate.sourceURL;versionField=$alternate.versionPath;urlField=$alternate.urlPath;hashField=$alternate.hashPath;itemsPath=(Get-AppForgeProperty $alternate 'itemsPath' '');select=(Get-AppForgeProperty $alternate 'sourceSelection' $null)}}
            'github' {@{type='github';url=('https://github.com/'+$alternate.repository);assetPattern=$alternate.assetPattern;versionPattern=(Get-AppForgeProperty $alternate 'versionPattern' '')}}
            'winget' {@{type='winget';id=$alternate.packageId;versionDiscovery=(Get-AppForgeProperty $alternate 'versionDiscovery' 'microsoftIndex');installerLocale=(Get-AppForgeProperty $alternate 'installerLocale' '')}}
            'local' {@{type='local';folder=$alternate.localSourceFolder}}
        }
    }) -Force}
    return $result
}
