# Metadata-only compiler. It neither downloads installers nor runs third-party code.
function Get-CatalogueMergedInstallers($Manifest) {
    $Manifest=Copy-CatalogueObject $Manifest
    $items=Get-AppForgeProperty $Manifest 'Installers' @()
    $result=@(foreach($installer in @($items)){
        $merged=@{}
        foreach($property in $Manifest.PSObject.Properties){if($property.Name -ne 'Installers'){$merged[$property.Name]=$property.Value}}
        foreach($property in $installer.PSObject.Properties){$merged[$property.Name]=$property.Value}
        $switches=@{}
        foreach($level in @($Manifest,$installer)){
            $values=Get-AppForgeProperty $level 'InstallerSwitches' $null
            if($values){foreach($property in $values.PSObject.Properties){$switches[$property.Name]=$property.Value}}
        }
        $merged.InstallerSwitches=$switches
        $merged
    })
    return ,$result
}
function Get-CatalogueEnterpriseExclusion([string]$Id,$Manifest) {
    $name=[string](Get-AppForgeProperty $Manifest 'PackageName' '')
    if($Id -match '(?i)torproject|torbrowser|^whonix\.|^winscp\.|^videolan\.vlc$|amazon\.(?:workspaces|appstream)|horizonclient|lenovo\.commercialvantage' -or $name -match '(?i)\b(?:Tor Browser|WinSCP|VLC|Amazon WorkSpaces|Horizon Client|Lenovo Commercial Vantage)\b'){return 'Excluded by the enterprise catalogue selection.'}
    $tags=Get-AppForgeProperty $Manifest 'Tags' @()
    if(@($tags|Where-Object {$_ -match '^(?i:game|games|gaming|bittorrent|torrent|cryptocurrency|mining|anonymizer|tor)$'}).Count){return 'Outside the enterprise catalogue scope.'}
    if($Id -match '(?i)(?:\.|^)(?:beta|alpha|canary|nightly|insider|preview)(?:\.|$)'){return 'Prerelease channel excluded from the default catalogue.'}
    return ''
}
function Get-CatalogueMinimumOS($Installer) {
    $text=[string](Get-AppForgeProperty $Installer 'MinimumOSVersion' '')
    if(-not $text){return 'v10_21H1'}
    $version=Convert-AppForgeVersion $text
    if($version -gt [Version]'10.0.26100.0'){throw 'Minimum OS is newer than the supported Windows requirements.'}
    foreach($entry in @(@(19043,'v10_21H1'),@(19044,'v10_21H2'),@(19045,'v10_22H2'),@(22000,'v11_21H2'),@(22621,'v11_22H2'),@(22631,'v11_23H2'),@(26100,'v11_24H2'))){
        if($version -le [Version]('10.0.'+$entry[0]+'.0')){return $entry[1]}
    }
    throw 'Minimum OS cannot be represented by a supported Windows requirement.'
}
function New-CataloguePreparedProfile($Record,[string]$SignaturePolicy='wingetSigned') {
    $manifest=Get-AppForgeProperty $Record 'manifest' $Record
    $id=[string](Get-AppForgeProperty $manifest 'PackageIdentifier' (Get-AppForgeProperty $Record 'packageId' ''))
    # Same identifier rule as the runtime WinGet index lookup: '+' is valid (Notepad++, VCRedist.2015+).
    if($id -notmatch '^[A-Za-z0-9][A-Za-z0-9+_-]*(?:\.[A-Za-z0-9][A-Za-z0-9+_-]*)+$' -or $id.Length -gt 120){throw 'A valid WinGet package identifier is required.'}
    $excluded=Get-CatalogueEnterpriseExclusion $id $manifest
    if($excluded){throw $excluded}
    $version=[string](Get-AppForgeProperty $manifest 'PackageVersion' (Get-AppForgeProperty $Record 'version' ''))
    $null=Convert-AppForgeVersion $version
    $publisher=([string](Get-AppForgeProperty $manifest 'Publisher' '')).Trim()
    $name=([string](Get-AppForgeProperty $manifest 'PackageName' '')).Trim()
    if(-not $name -or -not $publisher){throw 'Application name and publisher metadata are required.'}
    $installers=@(foreach($installer in (Get-CatalogueMergedInstallers $manifest)){try{Convert-AFNestedInstallerMetadata $installer}catch{}})
    $selected=$null;$context='system';$architecture='x64';$reasons=[Collections.Generic.List[string]]::new()
    foreach($scope in @('system','user')){
      # x86 runs on x64 Windows: use it only when this scope has no x64/neutral installer.
      foreach($arch in @('x64','x86')){
        $families=@('msi','wix','inno','nullsoft','burn')|Where-Object {$wanted=$_;@($installers|Where-Object {$_.InstallerType -eq $wanted}).Count -gt 0}
        foreach($family in $families){
          foreach($format in @('installer','zip')){
            $recipe=[pscustomobject]@{installerType=$(if($family -in @('msi','wix')){'msi'}else{'exe'});installerFamily=$family;architecture=$arch;runAsAccount=$scope;installerLocale=''}
            if($format -eq 'zip'){$recipe|Add-Member packaging @{mode='zip';setupPath=''}}
            try{
                $candidate=Select-AFWinGetInstaller $installers $recipe
                $uri=[Uri]([string]$candidate.InstallerUrl)
                $uri=Assert-AppForgeDownloadUri ([string]$candidate.InstallerUrl) @($uri.DnsSafeHost.ToLowerInvariant())
                if([string]$candidate.InstallerSha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'Installer SHA-256 is absent.'}
                $extension=[IO.Path]::GetExtension($uri.AbsolutePath)
                if($extension -and $extension -notin @('.exe','.msi','.zip')){throw 'Unsupported installer download extension.'}
                if($extension -eq '.zip' -and (Get-AppForgeProperty $candidate 'ArchiveType' '') -ne 'zip'){throw 'ZIP downloads require declared nested installer metadata.'}
                $dependencies=Get-AppForgeProperty $candidate 'Dependencies' $null
                if($dependencies -and @($dependencies.PSObject.Properties).Count){throw 'Declared prerequisites require an explicit dependency profile.'}
                $codes=Get-AppForgeProperty $candidate 'InstallerSuccessCodes' @()
                if(@($codes|Where-Object {$_ -notin @(0,1641,3010)}).Count){throw 'Custom installer return codes need an explicit profile.'}
                $arguments=Get-AFInstallerArguments $candidate
                $identity=if($family -in @('msi','wix')){$null}else{Get-AFManifestIdentity $candidate}
                $minimumOS=Get-CatalogueMinimumOS $candidate
                $selected=$candidate;$context=$scope;$architecture=$arch
                break
            }catch{
                if($_.Exception.Message -notmatch '(?i)incompatible with the configured language'){$reasons.Add($_.Exception.Message)}
            }
          }
          if($selected){break}
        }
        if($selected){break}
      }
      if($selected){break}
    }
    if(-not $selected){
        $reason=@($reasons.ToArray()|Select-Object -Unique) -join ' | '
        if(-not $reason){$reason='No supported x64, x86 or neutral EXE or MSI installer with a known silent strategy.'}
        throw $reason
    }
    $type=if($family -in @('msi','wix')){'msi'}else{'exe'}
    $localId=('wg-'+($id -replace '[^A-Za-z0-9_-]','-')).ToLowerInvariant()
    if($localId.Length -gt 80){$localId=$localId.Substring(0,65)+'-'+(Get-AFHash $id).Substring(0,12)}
    $install=@{type=$type;family=$family;arguments=$arguments;argumentsMode='manifest';uninstallMethod='path';uninstallArguments='/qn /norestart'}
    $detection=@{type='msi';productCode='auto'}
    if($type -eq 'exe'){
        $install.uninstallMethod='registered';$install.uninstallArgumentsMode='family';$install.uninstallArguments=''
        $detection=@{type='registered';keyNames=@($identity.keyNames);displayName=$identity.displayName;publisher=$identity.publisher;valueName='DisplayVersion';identitySource='manifest'}
    }
    $hosts=@($uri.DnsSafeHost.ToLowerInvariant())
    if($uri.DnsSafeHost -eq 'github.com'){$hosts+=@('release-assets.githubusercontent.com','objects.githubusercontent.com')}
    $locale=[string](Get-AppForgeProperty $selected 'InstallerLocale' '')
    $path=(Get-AFWingetManifestPath $id)+'/'+$version+'/'+$id+'.installer.yaml'
    $profile=[pscustomobject]@{
        id=$localId;name=$name;publisher=$publisher;description=[string](Get-AppForgeProperty $manifest 'ShortDescription' '')
        source=@{type='winget';id=$id;versionDiscovery='microsoftIndex';installerLocale=$locale}
        context=$context;architecture=$architecture;minimumOS=$minimumOS
        installation=$install;detection=$detection;detectionOutput=$(if($type -eq 'msi'){'native'}else{'script'})
        signaturePolicy=$SignaturePolicy;allowedDownloadHosts=$hosts;trustedPublishers=@()
        enabled=$false;autoPublish=$false;groups=@();intuneAppId=''
        cleanup=@{enabled=$false;keepVersions=3;minimumAgeDays=30};intuneRetention=@{enabled=$false;keepVersions=3}
        catalogue=@{
            category='Applications';packageId=$id;version=$version;manifestUrl=('https://raw.githubusercontent.com/microsoft/winget-pkgs/master/'+$path)
            publisherUrl=[string](Get-AppForgeProperty $manifest 'PublisherUrl' '')
            installerTested=$false;verificationLevel='Metadata compiled';generatedBy='Metadata preparer 2.0'
            status='configured';missing=@();reason='';trustReviewRequired=$false
        }
    }
    if((Get-AppForgeProperty $selected 'ArchiveType' '') -eq 'zip'){$profile|Add-Member packaging @{mode='zip';setupPath=$selected.NestedSetupPath} -Force}
    if($profile.description.Length -gt 1000){$profile.description=$profile.description.Substring(0,1000)}
    # Configuration validation includes our command, identity, domain and trust contracts.
    $missing=Get-CatalogueMissingSettings $profile
    if($missing.Count){throw ($missing -join '; ')}
    return $profile
}
function Read-AFWinGetLocale([string]$Yaml) {
    # Top-level scalars and the Tags list only; complex values are optional metadata.
    $result=@{};$list=''
    foreach($line in ($Yaml -split '\r?\n')){
        if($line -match '^([A-Za-z][A-Za-z0-9]*):\s*(.*)$'){
            $list='';$key=$Matches[1];$value=$Matches[2]
            if(-not $value.Trim()){$list=$key;$result[$key]=@();continue}
            try{$result[$key]=Convert-AppForgeYamlScalar $value}catch{}
        }elseif($list -and $line -match '^\s*-\s+(.+)$'){try{$result[$list]=@($result[$list])+@(Convert-AppForgeYamlScalar $Matches[1])}catch{}}
        elseif($line -match '^\S'){$list=''}
    }
    return $result
}
# Adds WinGet packages missing from the catalogue, only when the preparer marks them complete.
# Existing, edited or deleted entries are never changed.
function Update-AFWingetCatalogue($Store,[string]$Root,[string]$State,[int]$Limit=200) {
    $work=Join-Path $State ('work\refresh-'+[Guid]::NewGuid().ToString('N').Substring(0,8));$null=New-Item -ItemType Directory -Path $work -Force
    $memoryPath=Join-Path $State 'sources\winget-refresh.json'
    try{
        $index=Get-AFCurrentWingetIndex $work
        $latest=@{}
        foreach($row in ([AppForgeGui.Sqlite]::Run($index,'SELECT i.id AS id,v.version AS version FROM manifest m JOIN ids i ON m.id=i.rowid JOIN versions v ON m.version=v.rowid',@{})).Rows){
            $version=[string]$row['version']
            if($version -notmatch '^\d+(?:\.\d+){0,3}$'){continue}
            try{$parsed=Convert-AppForgeVersion $version}catch{continue} # e.g. date stamps beyond Int32
            $key=([string]$row['id']).ToLowerInvariant()
            if(-not $latest.ContainsKey($key) -or $parsed -gt $latest[$key].parsed){$latest[$key]=@{id=[string]$row['id'];version=$version;parsed=$parsed}}
        }
        if($latest.Count -lt 1000){throw 'The Microsoft WinGet index looks incomplete. Catalogue unchanged.'}
        $known=@{};$products=@{};$removed=[Collections.Generic.List[string]]::new()
        foreach($entry in @($Store.apps)){
            $source=Get-AppForgeProperty $entry 'source' $null;$catalogue=Get-AppForgeProperty $entry 'catalogue' $null
            foreach($value in @((Get-AppForgeProperty $source 'id' ''),(Get-AppForgeProperty $catalogue 'wingetId' ''),(Get-AppForgeProperty $catalogue 'packageId' ''))){if($value){$known[([string]$value).ToLowerInvariant()]=$true}}
            $products[(Get-CatalogueProductKey $entry)]=$true
            if((Get-AppForgeProperty $source 'type' '') -eq 'winget' -and -not $latest.ContainsKey(([string]$source.id).ToLowerInvariant())){$removed.Add([string]$entry.name)}
        }
        foreach($identity in @(Get-AppForgeProperty $Store 'deletedSources' @())){$parts=([string]$identity).Split('|');if($parts.Count -gt 1){$known[$parts[1]]=$true}}
        $deletedIds=@(Get-AppForgeProperty $Store 'deletedIds' @())
        $report=Join-Path $Root 'catalogue\preparation-report.json'
        # Packages rejected only by the former x64-only rule are prepared again: x86 installers are now accepted.
        if([IO.File]::Exists($report)){foreach($item in @(([IO.File]::ReadAllText($report)|ConvertFrom-Json).entries)){if($item.packageId -and [string]$item.reason -notlike 'No supported x64/neutral*'){$known[([string]$item.packageId).ToLowerInvariant()]=$true}}}
        # Packages already rejected at the same version are not fetched again.
        $memory=@{}
        if([IO.File]::Exists($memoryPath)){foreach($property in ([IO.File]::ReadAllText($memoryPath)|ConvertFrom-Json).PSObject.Properties){$memory[$property.Name]=[string]$property.Value}}
        $pending=@($latest.GetEnumerator()|Where-Object {-not $known.ContainsKey($_.Key) -and $memory[$_.Key] -cne $_.Value.version}|ForEach-Object {$_.Value}|Sort-Object {$_.id})
        $entries=[Collections.Generic.List[object]]::new();$reasons=[Collections.Generic.List[string]]::new();$failed=0;$duplicates=0
        # shortcut: at most $Limit new packages per run (2-3 GitHub requests each); press Refresh again for the rest.
        foreach($package in @($pending|Select-Object -First $Limit)){
            Assert-AppForgeNotCancelled
            $id=$package.id;$key=$id.ToLowerInvariant()
            $base='https://raw.githubusercontent.com/microsoft/winget-pkgs/master/'+(Get-AFWingetManifestPath $id)+'/'+$package.version+'/'+$id
            try{
                $installer=Read-AFWinGetManifest (Read-AppForgePublicText ($base+'.installer.yaml') @('raw.githubusercontent.com') $work)
                $localeText=try{Read-AppForgePublicText ($base+'.locale.en-US.yaml') @('raw.githubusercontent.com') $work}catch{
                    $defaultLocale=[string](Read-AFWinGetLocale (Read-AppForgePublicText ($base+'.yaml') @('raw.githubusercontent.com') $work)).DefaultLocale
                    if($defaultLocale -notmatch '^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})*$'){throw 'Default locale missing.'}
                    Read-AppForgePublicText ($base+'.locale.'+$defaultLocale+'.yaml') @('raw.githubusercontent.com') $work
                }
            }catch{$failed++;continue}
            $memory[$key]=$package.version
            try{
                if($installer.packageId -cne $id -or $installer.version -cne $package.version){throw 'WinGet manifest identity or version differs from the index.'}
                $manifest=$installer.manifest|ConvertTo-Json -Depth 20|ConvertFrom-Json
                $locale=Read-AFWinGetLocale $localeText
                foreach($name in @('PackageName','Publisher','ShortDescription','PublisherUrl','Tags')){if($locale.ContainsKey($name)){$manifest|Add-Member $name $locale[$name] -Force}}
                $entry=New-CataloguePreparedProfile ([pscustomobject]@{packageId=$id;manifest=$manifest})
                $product=Get-CatalogueProductKey $entry
                if($entry.id -in $deletedIds -or $products.ContainsKey($product)){$duplicates++;continue}
                $products[$product]=$true;$entries.Add($entry)
            }catch{$reasons.Add($_.Exception.Message)}
        }
        Write-AppForgeJSON $memoryPath $memory
        $message='{0} complete applications added from WinGet; {1} not deployable without manual settings; {2} duplicates skipped.' -f $entries.Count,$reasons.Count,$duplicates
        if($reasons.Count){$message+=' Top reason: '+(@($reasons.ToArray()|Group-Object|Sort-Object Count -Descending)[0].Name)}
        if($failed){$message+=' '+$failed+' could not be read; they are retried next time.'}
        if($pending.Count -gt $Limit){$message+=' '+($pending.Count-$Limit)+' more new packages: run Refresh again.'}
        if($removed.Count){$message+=' '+$removed.Count+' catalogue entries are no longer in WinGet (kept): '+((@($removed.ToArray()|Sort-Object|Select-Object -First 5)) -join ', ')+$(if($removed.Count -gt 5){'...'}else{''})}
        return @{entries=@($entries.ToArray());message=$message;removed=@($removed.ToArray());pending=$pending.Count}
    }finally{if(Test-Path -LiteralPath $work){Remove-Item -LiteralPath $work -Recurse -Force}}
}
function Get-CatalogueProductKey($Entry) {
    $name=([string]$Entry.name).ToLowerInvariant()
    $name=$name -replace '\s*\((?:x64|64-bit|en-us|en)\)\s*',' ' -replace '\s+64-bit\b',''
    $version=[string](Get-AppForgeProperty $Entry.catalogue 'version' '')
    if($version){$name=$name -replace ('\s+v?'+[regex]::Escape($version)+'$'),''}
    $branch=''
    if([string]$Entry.source.id -match '\.(\d+(?:\.\d+)?)$'){$branch='|'+$Matches[1]}
    return (([string]$Entry.publisher).Trim().ToLowerInvariant()+'|'+($name -replace '\s+',' ').Trim()+'|'+$Entry.context+$branch)
}
function Invoke-CataloguePreparation([string]$MetadataPath,[string]$OutputPath,[string]$ReportPath,$ExistingApps=@(),[string]$SignaturePolicy='wingetSigned') {
    $metadataFile=Assert-AppForgePlainPath ([IO.Path]::GetFullPath($MetadataPath))
    $output=Assert-AppForgePlainPath ([IO.Path]::GetFullPath($OutputPath))
    $report=Assert-AppForgePlainPath ([IO.Path]::GetFullPath($ReportPath))
    if($metadataFile -in @($output,$report) -or $output -eq $report){throw 'Choose separate metadata, catalogue and report files.'}
    if(-not [IO.File]::Exists($metadataFile) -or (Get-Item -LiteralPath $metadataFile).Length -gt 268435456){throw 'Metadata JSONL is missing or exceeds 256 MB.'}
    if($SignaturePolicy -notin @('wingetSigned','exactPublishers')){throw 'Choose an explicit supported signature policy.'}
    $ready=@{};$products=@{};$sources=@{};$review=[Collections.Generic.List[object]]::new();$duplicates=0;$scanned=0
    foreach($entry in @($ExistingApps)){
        if(Get-CatalogueEnterpriseExclusion ([string]$entry.source.id) ([pscustomobject]@{PackageName=$entry.name})){continue}
        if((Get-CatalogueMissingSettings $entry).Count){continue}
        if($entry.source.type -eq 'winget'){$sources[[string]$entry.source.id]=$entry.id}
        $ready[$entry.id]=Convert-CatalogueProfile $entry
        $products[(Get-CatalogueProductKey $entry)]=$entry.id
    }
    $reader=[IO.StreamReader]::new($metadataFile,[Text.Encoding]::UTF8,$true)
    try{
        while(-not $reader.EndOfStream){
            $line=$reader.ReadLine();if(-not $line.Trim()){continue}
            $scanned++
            if($line.Length -gt 2097152){throw 'A metadata record exceeds 2 MB.'}
            $record=$line|ConvertFrom-Json
            $id=[string](Get-AppForgeProperty $record 'packageId' '')
            if($sources.ContainsKey($id)){$duplicates++;continue}
            try{
                $entry=New-CataloguePreparedProfile $record $SignaturePolicy
                $key=Get-CatalogueProductKey $entry
                if($products.ContainsKey($key)){$duplicates++;continue}
                $ready[$entry.id]=$entry;$sources[$id]=$entry.id;$products[$key]=$entry.id
            }catch{$review.Add(@{packageId=$id;reason=$_.Exception.Message})}
            if($scanned%1000 -eq 0){Write-Progress -Activity 'Compiling metadata-only catalogue' -Status ($scanned.ToString()+' records; '+$ready.Count+' complete profiles') -PercentComplete -1}
        }
    }finally{$reader.Dispose();Write-Progress -Activity 'Compiling metadata-only catalogue' -Completed}
    if($ready.Count -gt 20000){throw 'The ready catalogue exceeds 20000 profiles.'}
    $document=@{schemaVersion=1;catalogueVersion='2.0';updatedAtUtc=[DateTime]::UtcNow.ToString('o');description='Configuration-complete profiles. Runtime manifest/hash/signature checks remain mandatory. No installer was downloaded or tested to compile this catalogue.';apps=@($ready.Values|Sort-Object name,id)}
    $summary=@{schemaVersion=1;scanned=$scanned;complete=$ready.Count;duplicatesSkipped=$duplicates;needsReview=$review.Count;signaturePolicy=$SignaturePolicy;installerDownloads=0;installations=0;reasons=@($review.ToArray()|Group-Object {$_.reason}|Sort-Object Count -Descending|ForEach-Object {@{reason=$_.Name;count=$_.Count}});entries=@($review.ToArray())}
    foreach($item in @(@{path=$output;data=$document},@{path=$report;data=$summary})){
        $parent=[IO.Path]::GetDirectoryName($item.path);$null=New-Item -ItemType Directory -Path $parent -Force
        $temp=$item.path+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
        try{
            [IO.File]::WriteAllText($temp,($item.data|ConvertTo-Json -Depth 40 -Compress),[Text.UTF8Encoding]::new($false))
            if((Get-Item -LiteralPath $temp).Length -gt 67108864){throw 'Catalogue output exceeds 64 MB.'}
            if([IO.File]::Exists($item.path)){[IO.File]::Replace($temp,$item.path,[Management.Automation.Language.NullString]::Value)}else{[IO.File]::Move($temp,$item.path)}
        }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
    }
    return @{scanned=$scanned;complete=$ready.Count;duplicatesSkipped=$duplicates;needsReview=$review.Count;catalogue=$output;report=$report;bytes=(Get-Item -LiteralPath $output).Length}
}
