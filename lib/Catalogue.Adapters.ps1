# Metadata-only converters. No installer requests or execution take place here.
. (Join-Path $PSScriptRoot 'Catalogue.Enrichment.ps1')
. (Join-Path $PSScriptRoot 'Catalogue.Preparer.ps1')
function Get-CatalogueTemplates([string]$Root){
    $consoleVariable=Get-Variable Console -Scope Script -ErrorAction SilentlyContinue
    $stateVariable=Get-Variable AppForgeRoot -Scope Script -ErrorAction SilentlyContinue
    $state=if($consoleVariable -and $consoleVariable.Value -and $consoleVariable.Value.root -eq $Root){$consoleVariable.Value.state}elseif($stateVariable -and $stateVariable.Value){[string]$stateVariable.Value}else{Join-Path $Root 'state'}
    return ,@((Read-CatalogueStore $Root $state).apps)
}
function Find-CatalogueTemplate($Templates,[string]$PackageId,[string]$Context){
    return @($Templates|Where-Object {(Get-AppForgeProperty (Get-AppForgeProperty $_ 'source' $null) 'id' '') -ieq $PackageId -and (Get-AppForgeProperty $_ 'context' 'system') -eq $Context -and $_.catalogue.status -eq 'configured'})|Select-Object -First 1
}
function New-CatalogueReference([string]$Id,[string]$Name,[string]$Publisher,[string]$Context='system'){
    $safe=$Id.ToLowerInvariant() -replace '[^a-z0-9_-]','-'
    if($safe.Length -gt 80){throw 'Application ID exceeds 80 characters.'}
    return [pscustomobject]@{id=$safe;name=$Name;publisher=$Publisher;context=$Context;source=[pscustomobject]@{};installation=[pscustomobject]@{};detection=[pscustomobject]@{};allowedDownloadHosts=@();trustedPublishers=@();catalogue=[pscustomobject]@{category='Imported';packageId=$Id;trustReviewRequired=$true}}
}
function Convert-WinGetCatalogueMetadata($Document,$Templates,[string]$Context='system'){
    $items=if(Get-AppForgeProperty $Document 'manifests' $null){@($Document.manifests)}elseif(Get-AppForgeProperty $Document 'apps' $null){@($Document.apps)}else{@($Document)}
    return ,@(foreach($record in $items){
        $manifest=Get-AppForgeProperty $record 'manifest' $record
        $pkg=Get-AppForgeProperty $record 'package' $null
        $id=[string](Get-AppForgeProperty $manifest 'PackageIdentifier' (Get-AppForgeProperty $pkg 'id' ''))
        if(-not $id){throw 'WinGet JSON requires PackageIdentifier (or package.id). Supply JSON manifests, not YAML or a search-only response.'}
        $architecture=Get-AppForgeProperty $record 'architecture' 'x64'
        $template=Find-CatalogueIdentity $Templates $id $Context $architecture
        $declaredInstallers=Get-AppForgeProperty $manifest 'Installers' @()
        if(@($declaredInstallers).Count){
            if(Get-CatalogueEnterpriseExclusion $id $manifest){continue}
            try{
                $prepared=New-CataloguePreparedProfile $record
                if($template){
                    if($template.catalogue.status -eq 'configured'){$prepared=Copy-CatalogueObject $template}
                    else{$prepared.id=$template.id}
                }
                Convert-CatalogueProfile $prepared
                continue
            }catch{$preparationReason=$_.Exception.Message}
        }
        $profile=New-CatalogueReference $(if($template){$template.id}else{$id}) (Get-AppForgeProperty $manifest 'PackageName' (Get-AppForgeProperty $pkg 'name' $id)) (Get-AppForgeProperty $manifest 'Publisher' (Get-AppForgeProperty $pkg 'publisher' '')) $Context
        $profile|Add-Member architecture $architecture -Force
        $profile.source=@{type='winget';id=$id;versionDiscovery='microsoftIndex'}
        $installerData=Get-AppForgeProperty $manifest 'Installers' (Get-AppForgeProperty $record 'installers' @())
        $installers=@($installerData)
        $candidates=@($installers|Where-Object {
            (Get-AppForgeProperty $_ 'Architecture' (Get-AppForgeProperty $_ 'architecture' '')) -in @($architecture,'neutral') -and
            (Get-AppForgeProperty $_ 'Scope' (Get-AppForgeProperty $manifest 'Scope' '')) -in @('',$(if($Context -eq 'user'){'user'}else{'machine'}))
        })
        if($candidates.Count -eq 1){
            $item=$candidates[0]
            $type=[string](Get-AppForgeProperty $item 'InstallerType' (Get-AppForgeProperty $item 'type' (Get-AppForgeProperty $manifest 'InstallerType' '')))
            $normalized=switch($type){'wix' {'msi'}; {$_ -in @('exe','inno','nullsoft','burn')} {'exe'};default {$type}}
                $switches=Get-AppForgeProperty $item 'InstallerSwitches' (Get-AppForgeProperty $manifest 'InstallerSwitches' $null)
                $silent=Get-AppForgeProperty $switches 'Silent' (Get-AppForgeProperty $switches 'SilentWithProgress' (Get-AppForgeProperty $item 'silentArgs' ''))
                if(-not $silent){$silent=switch($type){'nullsoft'{'/S'};'inno'{'/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'};{$_ -in @('wix','msi')}{'/qn /norestart'};default{''}}}
                $profile.installation=@{type=$normalized;arguments=$silent;uninstallPath='';uninstallArguments=''}
                $code=Get-AppForgeProperty $item 'ProductCode' (Get-AppForgeProperty $item 'productCode' '')
                if($normalized -eq 'msi'){$profile.detection=@{type='msi';productCode='auto'}}
                if($code -match '^\{[A-Fa-f0-9-]{36}\}$'){$profile.detection=@{type='msi';productCode=$code}}
                $features=Get-AppForgeProperty $item 'AppsAndFeaturesEntries' (Get-AppForgeProperty $manifest 'AppsAndFeaturesEntries' @())
                if(@($features).Count -eq 1 -and $type -in @('inno','nullsoft')){
                    $display=Get-AppForgeProperty (@($features)[0]) 'DisplayName' ''
                    if($display){Set-CatalogueRegistryIdentity $profile ('^'+[regex]::Escape($display)+'$') $(if($type -eq 'nullsoft'){'/S'}else{'/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'})}
                }
            $profile.catalogue|Add-Member observedInstallerUrl (Get-AppForgeProperty $item 'InstallerUrl' (Get-AppForgeProperty $item 'url' '')) -Force
            $profile.catalogue|Add-Member observedSha256 (Get-AppForgeProperty $item 'InstallerSha256' (Get-AppForgeProperty $item 'sha256' '')) -Force
        }elseif(-not $template){$profile.catalogue|Add-Member adapterNote 'Select a unique x64 installer matching context/language; metadata is missing or ambiguous.' -Force}
        Add-CatalogueEvidence $profile 'WinGet' $id @('installation','detection','catalogue.observedInstallerUrl','catalogue.observedSha256')
        $profile.catalogue|Add-Member metadataSource 'WinGet' -Force
        if($template){$profile=Merge-CatalogueMissingFields $template (Convert-CatalogueProfile $profile)}
        Convert-CatalogueProfile $profile
    })
}
function Convert-IntuneGetCatalogueMetadata($Definitions,$Releases,$Templates){
    $items=if(Get-AppForgeProperty $Definitions 'definitions' $null){@($Definitions.definitions)}else{@($Definitions)}
    $releaseItems=if($Releases){@((Get-AppForgeProperty $Releases 'payload' $Releases).releases)}else{@()}
    return ,@(foreach($definition in $items){
        $winget=[string](Get-AppForgeProperty $definition 'wingetId' '')
        $context=if((Get-AppForgeProperty $definition 'scope' 'machine') -eq 'user'){'user'}else{'system'}
        $architecture=[string](Get-AppForgeProperty $definition 'architecture' 'x64')
        $template=Find-CatalogueIdentity $Templates $winget $context $architecture
        $profile=New-CatalogueReference $(if($template){$template.id}elseif($winget){$winget}else{'external-'+$definition.id}) $definition.name $definition.publisher $context
        $profile|Add-Member architecture $architecture -Force
        $profile.catalogue|Add-Member wingetId $winget -Force
            if($winget){$profile.source=@{type='winget';id=$winget;versionDiscovery='microsoftIndex'}}
            $kind=if($definition.installerType -in @('wix','msi')){'msi'}elseif($definition.installerType -in @('exe','inno','nullsoft','burn')){'exe'}else{$definition.installerType}
            $profile.installation=@{type=$kind;arguments=(Get-AppForgeProperty $definition 'silentArgs' '');uninstallPath='';uninstallArguments=''}
            if($kind -eq 'msi'){$profile.detection=@{type='msi';productCode='auto'}}
            $pathData=Get-AppForgeProperty (Get-AppForgeProperty $definition 'installedIdentity' $null) 'executablePaths' @()
            $paths=@($pathData)
            if($paths.Count -eq 1){
                $base=if($context -eq 'user'){'%LOCALAPPDATA%\Programs\'}elseif((Get-AppForgeProperty $definition 'architecture' '') -eq 'x86'){'%ProgramFiles(x86)%\'}else{'%ProgramFiles%\'}
                $relative=[string]$paths[0]
                if($relative -notmatch '^(?:[A-Za-z]:|[\\/])' -and $relative -notmatch '(?:^|[\\/])\.\.(?:[\\/]|$)'){$profile.detection=@{type='file';path=($base+$relative.Replace('/','\'))}}
            }
            $pattern=Get-AppForgeProperty (Get-AppForgeProperty $definition 'installedIdentity' $null) 'displayNamePattern' ''
            if($definition.installerType -in @('nullsoft','inno') -and $pattern){
                $uninstall=if($definition.installerType -eq 'nullsoft'){'/S'}else{'/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'}
                Set-CatalogueRegistryIdentity $profile $pattern $uninstall
            }
            # These are candidates for administrator review, never implicitly approved.
            $sourceData=Get-AppForgeProperty $definition 'allowedInstallerSources' @()
            $profile.allowedDownloadHosts=@(@(foreach($source in @($sourceData)){([uri]$source.origin).DnsSafeHost})|Sort-Object -Unique)
            $publisherData=Get-AppForgeProperty $definition 'signaturePublishers' @()
            $profile.trustedPublishers=@($publisherData)
        Add-CatalogueEvidence $profile 'IntuneGet' ('lib/curated-catalog/definitions.json#'+$definition.id) @('installation.arguments','detection','allowedDownloadHosts','trustedPublishers')
        $profile.catalogue|Add-Member metadataSource 'External catalogue' -Force
        $profile.catalogue|Add-Member externalDefinitionId $definition.id -Force
        $matching=@($releaseItems|Where-Object {$_.candidate.appId -ceq $definition.id}|Sort-Object approvedAt -Descending)
        if($matching.Count){$profile.catalogue|Add-Member observedVersion $matching[0].candidate.version -Force;$profile.catalogue|Add-Member observedInstallerUrl $matching[0].candidate.installerUrl -Force;$profile.catalogue|Add-Member observedSha256 $matching[0].installerSha256 -Force}
        if($template){$profile=Merge-CatalogueMissingFields $template (Convert-CatalogueProfile $profile)}
        # No external marker detection or executable scripts are imported.
        Convert-CatalogueProfile $profile
    })
}
function Convert-GenericCatalogueMetadata($Document,$Templates){
    $schema=Get-AppForgeProperty $Document 'schemaVersion' $null
    if($null -ne $schema -and $schema -ne 1){throw 'Unsupported application catalogue schema.'}
    $items=if(Get-AppForgeProperty $Document 'apps' $null){@($Document.apps)}else{@($Document)}
    return ,@(foreach($item in $items){
        if(Get-AppForgeProperty $item 'source' $null){Convert-CatalogueProfile $item;continue}
        $id=Get-AppForgeProperty $item 'id' (Get-AppForgeProperty $item 'name' '')
        if(-not $id){throw 'Generic metadata requires id or name.'}
        $profile=New-CatalogueReference $id (Get-AppForgeProperty $item 'name' $id) (Get-AppForgeProperty $item 'publisher' '')
        # A fixed version and installer URL are a snapshot, not an update feed.
        foreach($pair in @(@('observedVersion','version'),@('observedInstallerUrl','url'),@('observedSha256','sha256'))){$profile.catalogue|Add-Member $pair[0] (Get-AppForgeProperty $item $pair[1] '') -Force}
        $profile.catalogue|Add-Member adapterNote 'Provide a version-aware update source and packaging settings; a download URL alone is not a feed.' -Force
        Convert-CatalogueProfile $profile
    })
}
function Convert-CatalogueMetadata($Document,[string]$Format='auto',$Templates=@(),$Releases=$null,[string]$Context='system'){
    if($Format -eq 'auto'){
        $sample=if(Get-AppForgeProperty $Document 'apps' $null){@($Document.apps)[0]}elseif(Get-AppForgeProperty $Document 'definitions' $null){@($Document.definitions)[0]}elseif($Document -is [array] -and $Document.Count){$Document[0]}else{$Document}
        $Format=if(Get-AppForgeProperty $Document 'packages' $null){'recipes'}elseif((Get-AppForgeProperty $sample 'PackageIdentifier' '') -or (Get-AppForgeProperty $sample 'manifest' $null) -or (Get-AppForgeProperty $sample 'package' $null) -or (Get-AppForgeProperty $Document 'manifests' $null)){'winget'}elseif((Get-AppForgeProperty $sample 'installedIdentity' $null) -and (Get-AppForgeProperty $sample 'wingetId' '')){'intuneget'}elseif((Get-AppForgeProperty $sample 'ProductName' '') -or (Get-AppForgeProperty $sample 'URI' '')){'external'}else{'profiles'}
    }
    $entries=switch($Format){
        'winget' {Convert-WinGetCatalogueMetadata $Document $Templates $Context}
        'intuneget' {Convert-IntuneGetCatalogueMetadata $Document $Releases $Templates}
        'profiles' {Convert-GenericCatalogueMetadata $Document $Templates}
        'recipes' {Convert-RecipeCatalogueMetadata $Document $Templates}
        'external' {Convert-ExternalCatalogueMetadata $Document $Templates}
        default {throw 'Supported adapters: auto, profiles, winget, recipes, external.'}
    }
    $entries=@($entries);if(-not $entries.Count -or $entries.Count -gt 20000){throw 'Import requires between 1 and 20000 applications.'}
    $ids=@{};foreach($entry in $entries){if($ids.ContainsKey($entry.id)){throw 'Duplicate application IDs within the import.'};$ids[$entry.id]=$true}
    return ,$entries
}
function Read-CatalogueImport([string[]]$Paths,[string]$Root,[string]$Format='auto',[string]$ReleasesPath=''){
    $templates=Get-CatalogueTemplates $Root;$releases=if($ReleasesPath){Read-CatalogueMetadataJson $ReleasesPath}else{$null}
    $result=[Collections.Generic.List[object]]::new();$ids=@{}
    foreach($path in $Paths){foreach($entry in (Convert-CatalogueMetadata (Read-CatalogueMetadataJson $path) $Format $templates $releases)){if($ids.ContainsKey($entry.id)){throw 'Duplicate app IDs across selected files. Import one version at a time.'};$ids[$entry.id]=$true;$result.Add($entry)}}
    return ,@($result.ToArray())
}
