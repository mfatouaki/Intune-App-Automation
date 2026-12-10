# Bounded YAML metadata reader. No tags, aliases, evaluation or downloaded code.
function Read-AFWinGetManifest([string]$Yaml) {
    if ($Yaml.Length -gt 2097152) { throw 'WinGet manifest exceeds 2 MB.' }
    $nodes=[Collections.Generic.List[object]]::new()
    $rootFields=@('PackageIdentifier','PackageVersion','InstallerType','NestedInstallerType','NestedInstallerFiles','Scope','InstallerLocale','ProductCode','InstallerSwitches','AppsAndFeaturesEntries','Dependencies','Installers','MinimumOSVersion','InstallerSuccessCodes','UpgradeBehavior')
    $critical=@('PackageIdentifier','PackageVersion','Architecture','InstallerType','Scope','InstallerLocale','InstallerUrl','InstallerSha256','ProductCode','UpgradeCode','Silent','SilentWithProgress','Custom','Log','DisplayName','DisplayVersion','Publisher','MinimumOSVersion')
    $include=$false;$skipIndent=-1
    foreach($line in ($Yaml -split '\r?\n')) {
        if ($line.Contains([string][char]9)) { throw 'YAML tabs are unsupported.' }
        if (-not $line.Trim() -or $line.TrimStart().StartsWith('#') -or $line.Trim() -in @('---','...')) { continue }
        $indent=$line.Length-$line.TrimStart().Length;$text=$line.TrimStart()
        if($text -match '^(?<prefix>(?:-\s+)?[A-Za-z][A-Za-z0-9]*:)\s*(?<value>.*)$'){
            $text=$Matches.prefix+' '+(Remove-AFYamlComment $Matches.value)
        }elseif($text -match '^-\s+(?<value>.*)$'){
            $text='- '+(Remove-AFYamlComment $Matches.value)
        }
        if($skipIndent -ge 0){if($indent -gt $skipIndent){continue};$skipIndent=-1}
        if($indent -eq 0 -and $text -match '^([A-Za-z][A-Za-z0-9]*):'){
            $include=$Matches[1] -in $rootFields
        }
        if(-not $include){continue}
        if($text -match '^(?:-\s+)?([A-Za-z][A-Za-z0-9]*):\s*[|>][+-]?\s*$'){
            if($Matches[1] -in $critical){throw 'Multiline installer commands or identities are unsupported.'}
            $skipIndent=$indent
            continue
        }
        # Expand "- key: value" into a list item followed by its mapping.
        if($text -match '^-\s+([A-Za-z][A-Za-z0-9]*:\s*.*)$'){
            $nodes.Add(@{indent=$indent;text='-'})
            $nodes.Add(@{indent=$indent+2;text=$Matches[1]})
        }else{$nodes.Add(@{indent=$indent;text=$text})}
    }
    if($nodes.Count -gt 20000){throw 'WinGet manifest has too many metadata nodes.'}
    $cursor=@{index=0}
    function Read-AFManifestBlock($Nodes,$Cursor,[int]$Indent,[int]$Depth){
        if($Depth -gt 16){throw 'YAML metadata nesting exceeds the limit.'}
        $isList=$Nodes[$Cursor.index].text -match '^-(?:\s|$)'
        if($isList){
            $list=[Collections.Generic.List[object]]::new()
            while($Cursor.index -lt $Nodes.Count -and $Nodes[$Cursor.index].indent -eq $Indent -and $Nodes[$Cursor.index].text -match '^-(?:\s|$)'){
                $value=$Nodes[$Cursor.index].text.Substring(1).Trim();$Cursor.index++
                if($value){$list.Add((Convert-AppForgeYamlScalar $value))}
                elseif($Cursor.index -lt $Nodes.Count -and $Nodes[$Cursor.index].indent -gt $Indent){$list.Add((Read-AFManifestBlock $Nodes $Cursor $Nodes[$Cursor.index].indent ($Depth+1)))}
                else{throw 'Empty YAML sequence item.'}
            }
            return ,@($list.ToArray())
        }
        $map=@{}
        while($Cursor.index -lt $Nodes.Count -and $Nodes[$Cursor.index].indent -eq $Indent -and $Nodes[$Cursor.index].text -notmatch '^-(?:\s|$)'){
            $text=$Nodes[$Cursor.index].text
            if($text -notmatch '^([A-Za-z][A-Za-z0-9]*):\s*(.*)$'){throw 'Unsupported YAML metadata mapping.'}
            $key=$Matches[1];$value=$Matches[2]
            if($map.ContainsKey($key)){throw ('Duplicate YAML key: '+$key)}
            $Cursor.index++
            if($value){
                if($key -eq 'InstallerSuccessCodes' -and $value -match '^\[\s*\d+(?:\s*,\s*\d+)*\s*\]$'){
                    $map[$key]=@($value.Trim('[',']').Split(',')|ForEach-Object {[int]$_.Trim()})
                }
                elseif($value -in @('[]','{}')){$map[$key]=if($value -eq '[]'){@()}else{@{}}}
                elseif($value -match '^[\[{]' -and $key -notin $critical){$map[$key]=$value}
                else{$map[$key]=Convert-AppForgeYamlScalar $value}
            }elseif($Cursor.index -lt $Nodes.Count -and ($Nodes[$Cursor.index].indent -gt $Indent -or ($Nodes[$Cursor.index].indent -eq $Indent -and $Nodes[$Cursor.index].text -match '^-(?:\s|$)'))){
                $map[$key]=Read-AFManifestBlock $Nodes $Cursor $Nodes[$Cursor.index].indent ($Depth+1)
            }else{$map[$key]=$null}
        }
        return $map
    }
    if(-not $nodes.Count){throw 'WinGet metadata is empty.'}
    $document=Read-AFManifestBlock $nodes $cursor $nodes[0].indent 0
    if($cursor.index -ne $nodes.Count -or -not $document.ContainsKey('PackageIdentifier') -or -not $document.ContainsKey('PackageVersion') -or -not $document.ContainsKey('Installers')){throw 'Incomplete or malformed WinGet manifest.'}
    $installers=@(foreach($installer in @($document.Installers)){
        if($installer -isnot [Collections.IDictionary]){throw 'WinGet installers must be mappings.'}
        $merged=@{}
        foreach($key in $document.Keys){if($key -ne 'Installers'){$merged[$key]=$document[$key]}}
        foreach($key in $installer.Keys){$merged[$key]=$installer[$key]}
        $switches=@{}
        foreach($level in @($document,$installer)){
            if($level.ContainsKey('InstallerSwitches') -and $null -ne $level.InstallerSwitches){
                if($level.InstallerSwitches -isnot [Collections.IDictionary]){throw 'InstallerSwitches must be a mapping.'}
                foreach($key in $level.InstallerSwitches.Keys){$switches[$key]=$level.InstallerSwitches[$key]}
            }
        }
        $merged.InstallerSwitches=$switches
        $merged
    })
    if(-not $installers.Count){throw 'No installers found in WinGet metadata.'}
    return @{packageId=$document.PackageIdentifier;version=$document.PackageVersion;installers=$installers;manifest=$document}
}
function Get-AFInstallerArguments($Installer) {
    $type=[string](Get-AppForgeProperty $Installer 'InstallerType' '')
    $switches=Get-AppForgeProperty $Installer 'InstallerSwitches' @{}
    $silent=[string](Get-AppForgeProperty $switches 'Silent' '')
    if(-not $silent){$silent=[string](Get-AppForgeProperty $switches 'SilentWithProgress' '')}
    if(-not $silent){$silent=switch($type){'nullsoft'{'/S'};'inno'{'/SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART'};{$_ -in @('msi','wix','burn')}{'/quiet /norestart'};default{''}}}
    $custom=[string](Get-AppForgeProperty $switches 'Custom' '')
    $result=($silent+' '+$custom).Trim()
    if(-not $result -or $result.Length -gt 500 -or $result -match '[\x00-\x1f&|<>^%]' -or $result -match '<[A-Za-z]+>'){throw 'Silent installer arguments are absent or unsupported by direct packaging.'}
    return $result
}
function Get-AFManifestIdentity($Installer) {
    $code=[string](Get-AppForgeProperty $Installer 'ProductCode' '')
    $entries=Get-AppForgeProperty $Installer 'AppsAndFeaturesEntries' @();$entries=@($entries)
    $names=@($entries|ForEach-Object {[string](Get-AppForgeProperty $_ 'DisplayName' '')}|Where-Object {$_}|Select-Object -Unique)
    $codes=@($code)+@($entries|ForEach-Object {[string](Get-AppForgeProperty $_ 'ProductCode' '')}|Where-Object {$_})
    $codes=@($codes|Where-Object {$_ -and $_.Length -le 240 -and $_ -notmatch '[\\/\x00-\x1f*?]' }|Select-Object -Unique)
    if($code -and $codes -contains $code){$codes=@($code)}
    if(-not $codes.Count -and $names.Count -ne 1){throw 'A unique registered product identity is required.'}
    if($codes.Count -gt 1){throw 'Multiple registered product identities require an explicit profile.'}
    $publisher=if($entries.Count -eq 1){[string](Get-AppForgeProperty $entries[0] 'Publisher' '')}else{''}
    $targetVersion=if($entries.Count -eq 1){[string](Get-AppForgeProperty $entries[0] 'DisplayVersion' '')}else{''}
    if($targetVersion){$targetVersion=(Convert-AppForgeVersion $targetVersion).ToString()}
    return @{keyNames=$codes;displayName=$(if($names.Count -eq 1){$names[0]}else{''});publisher=$publisher;versionValue='DisplayVersion';targetVersion=$targetVersion}
}
function Select-AFWinGetInstaller($Installers,$Recipe) {
    $architecture=[string](Get-AppForgeProperty $Recipe 'architecture' 'x64')
    $scope=if((Get-AFRunAsAccount $Recipe) -eq 'user'){'user'}else{'machine'}
    $family=[string](Get-AppForgeProperty $Recipe 'installerFamily' '')
    $types=if($Recipe.installerType -eq 'msi'){@('msi','wix')}else{@('exe','inno','nullsoft','burn')}
    if($family){$types=@($family)}
    $locale=[string](Get-AppForgeProperty $Recipe 'installerLocale' '')
    $zipMode=(Get-AppForgeProperty (Get-AppForgeProperty $Recipe 'packaging' $null) 'mode' '') -eq 'zip'
    $ranked=@(foreach($rawCandidate in @($Installers)){
        try{$candidate=Convert-AFNestedInstallerMetadata $rawCandidate}catch{continue}
        $archive=(Get-AppForgeProperty $candidate 'ArchiveType' '') -eq 'zip'
        if($archive -ne $zipMode){continue}
        if($archive){
            $configuredPath=[string](Get-AppForgeProperty $Recipe.packaging 'setupPath' '')
            if($configuredPath -and $candidate.NestedSetupPath -cne $configuredPath){continue}
        }
        $arch=[string](Get-AppForgeProperty $candidate 'Architecture' '')
        $candidateScope=[string](Get-AppForgeProperty $candidate 'Scope' '')
        $candidateLocale=[string](Get-AppForgeProperty $candidate 'InstallerLocale' '')
        $type=[string](Get-AppForgeProperty $candidate 'InstallerType' '')
        if($arch -notin @($architecture,'neutral') -or $type -notin $types -or ($candidateScope -ne $scope -and ($scope -ne 'machine' -or $candidateScope))){continue}
        if($locale -and $candidateLocale -and $candidateLocale -ine $locale){continue}
        if(-not $locale -and $candidateLocale -and $candidateLocale -notin @('en-US','en')){continue}
        $score=0
        if($arch -ne $architecture){$score+=10}
        if(-not $candidateScope){$score+=2}
        if($locale){if($candidateLocale -ine $locale){$score+=1}}elseif($candidateLocale){$score+=1}
        [pscustomobject]@{score=$score;installer=$candidate}
    })
    if(-not $ranked.Count){throw ('WinGet '+$architecture+' installer '+$scope+' is incompatible with the configured language and installer family.')}
    $best=($ranked|Measure-Object -Property score -Minimum).Minimum
    $unique=@($ranked|Where-Object {$_.score -eq $best}|Group-Object {
        $settings=@{}
        foreach($field in @('InstallerUrl','InstallerSha256','InstallerType','ArchiveType','NestedSetupPath','InstallerSwitches','ProductCode','AppsAndFeaturesEntries','Dependencies','MinimumOSVersion','InstallerSuccessCodes')){$settings[$field]=Get-AppForgeProperty $_.installer $field $null}
        Get-AFHash ((Convert-AppForgeCanonicalValue $settings)|ConvertTo-Json -Depth 25 -Compress)
    }|ForEach-Object {$_.Group[0].installer})
    if($unique.Count -ne 1){throw 'WinGet installer selection is ambiguous. Configure its language, architecture or installer family.'}
    return $unique[0]
}
function Convert-AFNestedInstallerMetadata($Installer){
    if((Get-AppForgeProperty $Installer 'InstallerType' '') -ne 'zip'){return $Installer}
    $type=[string](Get-AppForgeProperty $Installer 'NestedInstallerType' '')
    if($type -notin @('msi','wix','inno','nullsoft','burn','exe')){throw 'ZIP installer needs a supported nested MSI/EXE installer family.'}
    $files=Get-AppForgeProperty $Installer 'NestedInstallerFiles' @()
    if($files.Count -ne 1){throw 'ZIP installer needs exactly one declared setup entry point.'}
    $path=Assert-AFPackageRelativePath ([string](Get-AppForgeProperty $files[0] 'RelativeFilePath' ''))
    if([IO.Path]::GetExtension($path) -ine $(if($type -in @('msi','wix')){'.msi'}else{'.exe'})){throw 'ZIP entry point extension does not match the nested installer type.'}
    $copy=@{}
    if($Installer -is [Collections.IDictionary]){foreach($key in $Installer.Keys){$copy[$key]=$Installer[$key]}}
    else{foreach($field in $Installer.PSObject.Properties){$copy[$field.Name]=$field.Value}}
    $copy.InstallerType=$type;$copy.ArchiveType='zip';$copy.NestedSetupPath=$path
    return $copy
}
function Get-AFResolvedPackageApp($App,$Source) {
    $resolved=$App|ConvertTo-Json -Depth 35|ConvertFrom-Json
    $mode=[string](Get-AppForgeProperty $App 'installerSettingsMode' 'fixed')
    $identitySource=[string](Get-AppForgeProperty $App 'registeredIdentitySource' 'fixed')
    if($mode -eq 'manifest' -or $identitySource -eq 'manifest'){
        $authority=Get-AppForgeProperty $Source 'authority' $null
        $metadata=Get-AppForgeProperty $Source 'installerMetadata' $null
        if((Get-AppForgeProperty $authority 'provider' '') -cne 'winget' -or -not $metadata -or (Get-AppForgeProperty $Source 'isFallback' $false)){throw 'Manifest-driven settings require the primary official WinGet manifest.'}
        if([string]$Source.installerMetadata.InstallerType -cne [string]$App.installerFamily){throw 'Installer family changed. Review the profile.'}
        $dependencies=Get-AppForgeProperty $metadata 'Dependencies' $null
        $properties=@(if($dependencies -is [Collections.IDictionary]){$dependencies.Keys}elseif($dependencies){$dependencies.PSObject.Properties})
        if($properties.Count){throw 'WinGet now declares prerequisites. Configure their Intune dependencies and review a fixed profile before packaging.'}
        $codes=Get-AppForgeProperty $metadata 'InstallerSuccessCodes' @()
        if(@($codes|Where-Object {$_ -notin @(0,1641,3010)}).Count){throw 'WinGet now declares custom success codes. Review the installer return-code policy.'}
        $minimum=[string](Get-AppForgeProperty $metadata 'MinimumOSVersion' '')
        if($minimum){
            $builds=@{v10_1809=17763;v10_1903=18362;v10_1909=18363;v10_2004=19041;v10_20H2=19042;v10_21H1=19043;v10_21H2=19044;v10_22H2=19045;v11_21H2=22000;v11_22H2=22621;v11_23H2=22631;v11_24H2=26100}
            $configured=[string](Get-AppForgeProperty $App 'minimumOS' 'v10_21H1')
            if((Convert-AppForgeVersion $minimum) -gt [Version]('10.0.'+$builds[$configured]+'.0')){throw 'The vendor minimum Windows version increased. Update the profile requirement before packaging.'}
        }
        if($mode -eq 'manifest'){$resolved.installArgs=Get-AFInstallerArguments $Source.installerMetadata}
        if($identitySource -eq 'manifest'){$resolved|Add-Member registeredIdentity (Get-AFManifestIdentity $Source.installerMetadata) -Force}
    }
    return Convert-AFApp $resolved
}
function Get-AFSourceSettingsHash($ResolvedApp) {
    # Include the resolved commands and actual vendor identity in release reuse.
    # The original app remains the configuration baseline used by publication.
    return Get-AFPackageHash $ResolvedApp
}
