# Declarative enrichment only. External PowerShell text is parsed, never run.
function Get-CatalogueSourceLabel([string]$Type){
    switch($Type.ToLowerInvariant()){'winget'{'WinGet'};'github'{'GitHub'};'local'{'Local folder'};{$_ -in @('json','evergreen','vendor')}{'Vendor source'};default{'External catalogue'}}
}
function Find-CatalogueIdentity($Templates,[string]$PackageId,[string]$Context,[string]$Architecture='x64'){
    if(-not $PackageId){return $null}
    $array=@($Templates)
    $cache=Get-Variable CatalogueIdentityIndex -Scope Script -ErrorAction SilentlyContinue
    if(-not $cache -or -not [object]::ReferenceEquals($cache.Value.templates,$Templates)){
        $map=@{}
        foreach($entry in $array){
            $identity=Get-AppForgeProperty (Get-AppForgeProperty $entry 'source' $null) 'id' (Get-AppForgeProperty $entry.catalogue 'wingetId' (Get-AppForgeProperty $entry.catalogue 'packageId' ''))
            $key=([string]$identity).ToLowerInvariant()+'|'+(Get-AppForgeProperty $entry 'context' 'system')+'|'+(Get-AppForgeProperty $entry 'architecture' 'x64')
            if($map.ContainsKey($key)){$map[$key]=$null}else{$map[$key]=$entry}
        }
        $script:CatalogueIdentityIndex=@{templates=$Templates;map=$map}
    }
    $key=$PackageId.ToLowerInvariant()+'|'+$Context+'|'+$Architecture
    if($script:CatalogueIdentityIndex.map.ContainsKey($key)){return $script:CatalogueIdentityIndex.map[$key]}
    return $null
}
function Add-CatalogueEvidence($Entry,[string]$Provider,[string]$Reference,[string[]]$Fields){
    $meta=$Entry.catalogue
    $evidenceData=Get-AppForgeProperty $meta 'evidence' @();$evidence=@($evidenceData)
    $record=[pscustomobject]@{provider=$Provider;reference=$Reference;fields=@($Fields);metadataOnly=$true}
    $key=$record|ConvertTo-Json -Depth 8 -Compress
    if(-not @($evidence|Where-Object {($_|ConvertTo-Json -Depth 8 -Compress) -ceq $key}).Count){$evidence+=@($record)}
    $meta|Add-Member evidence @($evidence|Select-Object -Last 12) -Force
}
function Get-CatalogueLiteralArguments([string]$Text){
    if($Text.Length -gt 131072){throw 'External recipe exceeds the metadata limit.'}
    $tokens=$null;$errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseInput($Text,[ref]$tokens,[ref]$errors)
    if($errors.Count){throw 'External recipe text has invalid syntax.'}
    $result=@{}
    foreach($table in $ast.FindAll({param($node) $node -is [Management.Automation.Language.HashtableAst]},$true)){
        foreach($pair in $table.KeyValuePairs){
            if($pair.Item1 -isnot [Management.Automation.Language.StringConstantExpressionAst]){continue}
            $key=$pair.Item1.Value
            if($key -notin @('fileType','silentArgs','softwareName','url','url64','checksum','checksum64')){continue}
            if($pair.Item2 -is [Management.Automation.Language.StatementBlockAst]){$statements=@($pair.Item2.Statements)}else{$statements=@($pair.Item2)}
            if($statements.Count -ne 1 -or $statements[0] -isnot [Management.Automation.Language.PipelineAst]){continue}
            $elements=@($statements[0].PipelineElements)
            if($elements.Count -ne 1 -or $elements[0] -isnot [Management.Automation.Language.CommandExpressionAst]){continue}
            $value=$elements[0].Expression
            if($value -isnot [Management.Automation.Language.StringConstantExpressionAst]){continue}
            if($result.ContainsKey($key) -and $result[$key] -cne $value.Value){throw ('Conflicting literal recipe metadata: '+$key)}
            $result[$key]=$value.Value
        }
    }
    return $result
}
function Get-CatalogueProductPattern([string]$Name){
    if(-not $Name -or $Name.Length -gt 160 -or $Name -match '[\r\n\[\]?]' -or $Name.Trim('*').Length -lt 4){return ''}
    # A wildcard product name is data, never a regular expression from a recipe.
    return '^'+[regex]::Escape($Name).Replace('\*','.*')+'$'
}
function Set-CatalogueRegistryIdentity($Entry,[string]$Pattern,[string]$UninstallArguments){
    if(-not $Pattern.StartsWith('^') -or -not $Pattern.EndsWith('$') -or $Pattern.Length -gt 240){return}
    $null=[regex]::new($Pattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase,[TimeSpan]::FromSeconds(1))
    if($Entry.installation.type -ne 'exe' -or $UninstallArguments -notin @('/S','/VERYSILENT /SUPPRESSMSGBOXES /NORESTART')){return}
    $root=if($Entry.context -eq 'user'){'HKCU:'}else{'HKLM:'}
    $Entry.detection=@{type='registry';path=($root+'\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall');valueName='DisplayVersion';displayNamePattern=$Pattern}
    $Entry.installation=Copy-CatalogueObject $Entry.installation
    $Entry.installation|Add-Member uninstallMethod 'registry' -Force
    $Entry.installation|Add-Member uninstallArguments $UninstallArguments -Force
}
function Merge-CatalogueMissingFields($Existing,$Incoming){
    $result=Copy-CatalogueObject $Existing
    $fields=[Collections.Generic.List[string]]::new();$conflicts=[Collections.Generic.List[string]]::new()
    foreach($group in @('source','installation','detection')){
        $old=Get-AppForgeProperty $result $group ([pscustomobject]@{})
        $new=Get-AppForgeProperty $Incoming $group ([pscustomobject]@{})
        $oldType=Get-AppForgeProperty $old 'type' ''; $newType=Get-AppForgeProperty $new 'type' ''
        $hadExistingDetectionPath=$group -eq 'detection' -and [bool](Get-AppForgeProperty $old 'path' '') -and -not [bool](Get-AppForgeProperty $old 'displayNamePattern' '')
        if($oldType -and $newType -and $oldType -ne $newType){$conflicts.Add($group+'.type');continue}
        foreach($property in $new.PSObject.Properties){
            if(-not $property.Value){continue}
            if($group -eq 'installation' -and $property.Name -eq 'uninstallMethod' -and $property.Value -eq 'registry' -and (Get-AppForgeProperty $old 'uninstallPath' '')){
                $conflicts.Add('installation.uninstallMethod');continue
            }
            if($group -eq 'detection' -and $property.Name -eq 'displayNamePattern' -and $hadExistingDetectionPath){
                $conflicts.Add('detection.displayNamePattern');continue
            }
            $present=Get-AppForgeProperty $old $property.Name $null
            if(-not $present){$old|Add-Member $property.Name $property.Value -Force;$fields.Add($group+'.'+$property.Name)}
            elseif(($present|ConvertTo-Json -Compress -Depth 12) -cne ($property.Value|ConvertTo-Json -Compress -Depth 12)){$conflicts.Add($group+'.'+$property.Name)}
        }
        $result|Add-Member $group $old -Force
    }
    foreach($name in @('publisher','name','architecture','signaturePolicy')){
        $value=Get-AppForgeProperty $Incoming $name ''
        if(-not (Get-AppForgeProperty $result $name '') -and $value){$result|Add-Member $name $value -Force;$fields.Add($name)}
    }
    $trustAdded=$false
    foreach($name in @('allowedDownloadHosts','trustedPublishers')){
        $oldData=Get-AppForgeProperty $result $name @();$newData=Get-AppForgeProperty $Incoming $name @();$old=@($oldData);$new=@($newData)
        if(-not $old.Count -and $new.Count){$result|Add-Member $name $new -Force;$fields.Add($name);$trustAdded=$true}
    }
    if($trustAdded){$result.catalogue|Add-Member trustReviewRequired $true -Force}
    $evidenceData=Get-AppForgeProperty $Incoming.catalogue 'evidence' @()
    foreach($record in @($evidenceData)){Add-CatalogueEvidence $result $record.provider $record.reference $record.fields}
    foreach($name in @('wingetId','observedVersion','observedInstallerUrl','observedSha256','externalDefinitionId')){
        $value=Get-AppForgeProperty $Incoming.catalogue $name ''
        if($value){$result.catalogue|Add-Member $name $value -Force}
    }
    $result.catalogue|Add-Member enrichmentFields @($fields.ToArray()) -Force
    $result.catalogue|Add-Member preservedConflicts @($conflicts.ToArray()) -Force
    $checked=Convert-CatalogueProfile $result
    if((Get-AppForgeProperty $Existing.catalogue 'status' '') -eq 'configured' -and $checked.catalogue.status -ne 'configured'){
        $kept=Copy-CatalogueObject $Existing
        $kept.catalogue|Add-Member enrichmentFields @() -Force
        $kept.catalogue|Add-Member preservedConflicts @('Incompatible external settings were not applied.') -Force
        return Convert-CatalogueProfile $kept
    }
    return $checked
}
function Convert-RecipeCatalogueMetadata($Document,$Templates){
    $recordData=Get-AppForgeProperty $Document 'packages' @();$records=@($recordData)
    return ,@(foreach($record in $records){
        $id=[string](Get-AppForgeProperty $record 'wingetId' '')
        $context=[string](Get-AppForgeProperty $record 'context' 'system')
        $architecture=[string](Get-AppForgeProperty $record 'architecture' 'x64')
        $template=Find-CatalogueIdentity $Templates $id $context $architecture
        $profile=New-CatalogueReference $(if($template){$template.id}elseif($id){$id}else{$record.id}) (Get-AppForgeProperty $record 'name' $record.id) (Get-AppForgeProperty $record 'publisher' '') $context
        $profile|Add-Member architecture $architecture
        if($id){$profile.source=@{type='winget';id=$id;versionDiscovery='microsoftIndex'};$profile.catalogue|Add-Member wingetId $id}
        $install=Get-CatalogueLiteralArguments (Get-AppForgeProperty $record 'installRecipeText' '')
        $uninstall=Get-CatalogueLiteralArguments (Get-AppForgeProperty $record 'uninstallRecipeText' '')
        $kind=Get-AppForgeProperty $record 'installerType' (Get-AppForgeProperty $install 'fileType' '')
        $args=Get-AppForgeProperty $install 'silentArgs' ''
        if($kind -eq 'msi' -and -not $args){$args='/qn /norestart'}
        $profile.installation=@{type=$kind;arguments=$args;uninstallPath='';uninstallArguments=''}
        if($kind -eq 'msi'){$profile.detection=@{type='msi';productCode='auto'}}
        elseif($kind -eq 'exe'){
            $pattern=Get-CatalogueProductPattern (Get-AppForgeProperty $uninstall 'softwareName' '')
            $installPattern=Get-CatalogueProductPattern (Get-AppForgeProperty $install 'softwareName' '')
            if($pattern -and $installPattern -eq $pattern){Set-CatalogueRegistryIdentity $profile $pattern (Get-AppForgeProperty $uninstall 'silentArgs' '')}
        }
        Add-CatalogueEvidence $profile 'Chocolatey' (Get-AppForgeProperty $record 'reference' '') @('installation.arguments','detection','installation.uninstallArguments')
        if($template){$profile=Merge-CatalogueMissingFields $template (Convert-CatalogueProfile $profile)}
        Convert-CatalogueProfile $profile
    })
}
function Convert-ExternalCatalogueMetadata($Document,$Templates){
    $records=if(Get-AppForgeProperty $Document 'items' $null){@($Document.items)}else{@($Document)}
    return ,@(foreach($record in $records){
        $isRecipe=[bool](Get-AppForgeProperty $record 'ProductName' '')
        $id=Get-AppForgeProperty $record 'wingetId' (Get-AppForgeProperty $record 'ShortName' (Get-AppForgeProperty $record 'id' (Get-AppForgeProperty $record 'Name' '')))
        if(-not $id){throw 'External metadata requires a stable application ID.'}
        $profile=New-CatalogueReference $id (Get-AppForgeProperty $record 'ProductName' (Get-AppForgeProperty $record 'Name' $id)) (Get-AppForgeProperty $record 'Manufacturer' (Get-AppForgeProperty $record 'Publisher' ''))
        if(Get-AppForgeProperty $record 'wingetId' ''){$profile.source=@{type='winget';id=$record.wingetId;versionDiscovery='microsoftIndex'}}
        $profile.catalogue|Add-Member observedVersion (Get-AppForgeProperty $record 'ProductVersion' (Get-AppForgeProperty $record 'Version' ''))
        if($isRecipe){
            $fileData=Get-AppForgeProperty $record 'Files' @();$files=@($fileData)
            if($files.Count -eq 1){
                $profile.catalogue|Add-Member observedInstallerUrl $files[0].URL
                if((Get-AppForgeProperty $files[0] 'HashType' '') -eq 'SHA256'){$profile.catalogue|Add-Member observedSha256 $files[0].FileHash}
            }
            # Arbitrary install/detection/pre-install scripts deliberately remain unconverted.
            $profile.catalogue|Add-Member adapterNote 'External recipe needs declarative commands and detection; scripts were not imported.'
        }else{
            $profile.catalogue|Add-Member observedInstallerUrl (Get-AppForgeProperty $record 'URI' '')
            $profile.catalogue|Add-Member observedSha256 (Get-AppForgeProperty $record 'SHA256' '')
            $profile.catalogue|Add-Member adapterNote 'Version/URL snapshot only. Configure a version-aware vendor feed and packaging identity.'
        }
        Add-CatalogueEvidence $profile $(if($isRecipe){'RuckZuck'}else{'Evergreen'}) (Get-AppForgeProperty $Document 'reference' '') @('catalogue.observedVersion','catalogue.observedInstallerUrl')
        Convert-CatalogueProfile $profile
    })
}
