# Application-centric workflow, shared by the UI and offline validation.
function Get-ConsoleAppProgress($Entry,$Reports,[string]$Name){
    $rows=@($Reports|Where-Object {
        $id=[string](Get-AppForgeProperty $_ 'appId' '')
        if($id){$id -ceq $Entry.id}else{$_.app -ceq $Name}
    }|Sort-Object time -Descending)
    $latest=if($rows.Count){$rows[0]}else{$null}
    $source=@($rows|Where-Object sourceVersion|Select-Object -First 1)
    # Publication confirms the new version; a source-only check cannot confirm Intune.
    $intune=@($rows|Where-Object {($_.status -eq 'Published' -and $_.sourceVersion) -or $_.intuneVersion}|Select-Object -First 1)
    $groupList=Get-AppForgeProperty $Entry 'groups' @()
    $included=@($groupList|Where-Object {-not (Get-AppForgeProperty $_ 'exclude' $false)})
    $enabled=[bool](Get-AppForgeProperty $Entry 'enabled' $false)
    $auto=[bool](Get-AppForgeProperty $Entry 'autoPublish' $false)
    $mode=if(-not $enabled){'Paused'}elseif($auto){'Automatic'}else{'Check only'}
    $status=if(-not $enabled){'Paused'}elseif($latest){$latest.status}else{'Not checked'}
    $detail=if($latest){$latest.detail}else{'Check versions to discover the latest release.'}
    if($enabled -and $auto -and -not $included.Count){$status='Groups required';$detail='Configure an included group before automatic publication.'}
    return [pscustomobject]@{
        sourceVersion=$(if($source.Count){$source[0].sourceVersion}else{'-'})
        intuneVersion=$(if($intune.Count){if($intune[0].status -eq 'Published'){$intune[0].sourceVersion}else{$intune[0].intuneVersion}}else{'-'})
        mode=$mode;status=$status;detail=$detail;groupCount=$included.Count
        lastChecked=$(if($latest){$latest.time}else{''})
    }
}
function Get-ConsoleSavedGroups([string]$State,[string]$Tenant){
    $folder=Join-Path $State 'logs'
    if(-not [IO.Directory]::Exists($folder)){return ,@()}
    foreach($file in @(Get-ChildItem -LiteralPath $folder -File -Filter 'console-*.json'|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 100)){
        try{
            if($file.Length -gt 4194304){continue}
            $report=[IO.File]::ReadAllText($file.FullName)|ConvertFrom-Json
            if($report.mode -eq 'Groups' -and $report.exitCode -eq 0 -and $report.connection.tenantId -ceq $Tenant){return ,@($report.data)}
        }catch{continue}
    }
    return ,@()
}
function Add-ConsoleNamedGroup($Group,[string]$Intent='required'){
    if(-not $Group -or $Group.id -notmatch '^[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}$'){throw 'Choose a group read from Intune, or enter its GUID manually.'}
    if($Intent -notin @('required','available','uninstall')){throw 'Choose a valid deployment intent.'}
    if(@($script:Editor.groups|Where-Object id -EQ $Group.id).Count){throw 'This group is already assigned.'}
    $script:Editor.groups.Add([pscustomobject]@{id=$Group.id;displayName=$Group.displayName;intent=$Intent;exclude=$false})
}
function Update-ConsoleAppDetails {
    $c=$script:Console.controls
    if(-not $c.ContainsKey('AppDetailName')){return}
    $row=$c.ApplicationsGrid.SelectedItem
    if(-not $row){$c.AppDetailName.Text='Choose an application';$c.AppDetailText.Text='Add from the catalogue or import your own JSON profile.';$c.AppDetailVersion.Text='';return}
    $entry=@($script:Console.document.apps|Where-Object id -CEQ $row.id)[0]
    $progress=$row.progress
    $c.AppDetailName.Text=$row.name
    $c.AppDetailVersion.Text=('Source '+$progress.sourceVersion+'   /   Intune '+$progress.intuneVersion)
    $groupNames=@(foreach($group in (Get-AppForgeProperty $entry 'groups' @())){
        $known=@($script:Console.groupDirectory|Where-Object id -EQ $group.id)
        $label=if($known.Count){$known[0].displayName}else{$group.id}
        $label+' ('+$group.intent+$(if(Get-AppForgeProperty $group 'exclude' $false){', excluded'}else{''})+')'
    })
    $c.AppDetailText.Text=$(if($progress.mode -eq $progress.status){$progress.status}else{$progress.mode+' | '+$progress.status})+' | '+$row.context+"`n"+$progress.detail+$(if($groupNames.Count){"`nGroups: "+($groupNames -join '; ')}else{"`nNo deployment group configured."})
}
function Update-ConsoleSourceVisibility {
    $type=Get-ConsoleEditorValue 'sourceType'
    $visible=@('sourceType')
    if($type -in @('json','evergreen')){$visible+=@('sourceUrl','versionField','urlField','hashField','downloadTemplate','checksumTemplate','itemsPath','sourceSelection')}
    elseif($type -eq 'github'){$visible+=@('sourceUrl','assetPattern','versionPattern')}
    elseif($type -eq 'winget'){$visible+=@('sourceUrl','versionDiscovery','installerLocale')}
    elseif($type -eq 'local'){$visible+=@('sourceUrl','localManifest')}
    foreach($name in @('sourceUrl','assetPattern','versionPattern','versionDiscovery','installerLocale','localManifest','versionField','urlField','hashField','downloadTemplate','checksumTemplate','itemsPath','sourceSelection')){
        $visibility=if($name -in $visible){'Visible'}else{'Collapsed'}
        $script:Editor.fields[$name].Visibility=$visibility
        $script:Editor.labels[$name].Visibility=$visibility
    }
    Update-ConsolePackagingVisibility
}
function Update-ConsolePackagingVisibility {
    if(-not $script:Editor -or -not $script:Editor.fields.ContainsKey('signaturePolicy')){return}
    $fields=$script:Editor.fields
    $winget=(Get-ConsoleEditorValue 'sourceType') -eq 'winget'
    $detect=Get-ConsoleEditorValue 'detectionType'
    $method=Get-ConsoleEditorValue 'uninstallMethod'
    $registered=$detect -eq 'registered'
    if(-not $winget){
        $fields.signaturePolicy.SelectedItem='exactPublishers'
        $fields.installArgsMode.SelectedItem='fixed'
        $fields.identitySource.SelectedItem='fixed'
    }
    $fields.signaturePolicy.IsEnabled=$winget
    $fields.installArgsMode.IsEnabled=$winget
    $fields.identitySource.IsEnabled=$winget
    $map=@{
        installerFamily=($winget -or $registered);installArgsMode=$winget
        registeredKeys=$registered;registeredName=$registered;registeredPublisher=$registered;identitySource=($registered -and $winget)
        uninstallArgsMode=($method -eq 'registered');uninstallPath=($method -eq 'path' -and (Get-ConsoleEditorValue 'installerType') -eq 'exe')
        displayNamePattern=($method -eq 'registry');productCode=($detect -eq 'msi')
        detectionPath=($detect -in @('file','registry'));detectionValue=($detect -in @('registry','registered'))
        uninstallArgs=($method -ne 'registered' -or (Get-ConsoleEditorValue 'uninstallArgsMode') -eq 'fixed')
    }
    foreach($name in $map.Keys){
        if($fields.ContainsKey($name)){$visibility=if($map[$name]){'Visible'}else{'Collapsed'};$fields[$name].Visibility=$visibility;$script:Editor.labels[$name].Visibility=$visibility}
    }
    $fields.installArgs.IsReadOnly=(Get-ConsoleEditorValue 'installArgsMode') -eq 'manifest'
    foreach($name in @('registeredKeys','registeredName','registeredPublisher')){$fields[$name].IsReadOnly=$winget -and (Get-ConsoleEditorValue 'identitySource') -eq 'manifest'}
    $script:Editor.labels.publishers.Text=$(if((Get-ConsoleEditorValue 'signaturePolicy') -eq 'wingetSigned'){'Exact signer pins (optional; any listed names remain mandatory)'}else{'Exact Authenticode publishers (semicolon separated)'})
}
