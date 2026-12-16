# UI projections and atomic configuration edits. These helpers never run installers.
function Copy-ConsoleDraft($Value) {
    if($null -eq $Value){return $null}
    return (ConvertTo-Json -InputObject $Value -Depth 60 -Compress|ConvertFrom-Json)
}
function Get-ConsoleManagement($Entry) {
    if(-not [bool](Get-AppForgeProperty $Entry 'enabled' $false)){return 'Paused'}
    if([bool](Get-AppForgeProperty $Entry 'autoPublish' $false)){return 'Automatic'}
    return 'Check only'
}
function Set-ConsoleDraftManagement($Entry,[string]$Mode) {
    if($Mode -notin @('Paused','Check only','Automatic')){throw 'Choose Paused, Check only or Automatic.'}
    $Entry|Add-Member enabled ($Mode -ne 'Paused') -Force
    if($Mode -ne 'Paused'){$Entry|Add-Member autoPublish ($Mode -eq 'Automatic') -Force}
}
function Get-ConsoleIncludedGroups($Entry) {
    $groups=Get-AppForgeProperty $Entry 'groups' @()
    return @($groups|Where-Object {-not [bool](Get-AppForgeProperty $_ 'exclude' $false)})
}
function Test-ConsoleAutomaticEntry($Entry) {
    if(-not @(Get-ConsoleIncludedGroups $Entry).Count){throw 'Choose at least one included Intune group before enabling Automatic.'}
    $missing=Get-CatalogueMissingSettings $Entry
    if($missing.Count){throw ('Complete the application settings first: '+($missing -join '; '))}
}
function Set-ConsoleApplicationManagement([string]$Id,[string]$Mode) {
    if($script:Console.busy){throw 'Wait for the current operation.'}
    $original=$script:Console.document.apps
    $entries=@($original|Where-Object id -CEQ $Id)
    if($entries.Count -ne 1){throw 'Select a configured application.'}
    if((Get-ConsoleManagement $entries[0]) -eq $Mode){return}
    $draft=Copy-ConsoleDraft $entries[0]
    if($Mode -eq 'Automatic'){Test-ConsoleAutomaticEntry $draft}
    if($Mode -eq 'Check only'){
        $missing=Get-CatalogueMissingSettings $draft
        if($missing.Count){throw ('Complete the application settings first: '+($missing -join '; '))}
    }
    Set-ConsoleDraftManagement $draft $Mode
    $script:Console.document.apps=@(foreach($entry in $original){if($entry.id -ceq $Id){$draft}else{$entry}})
    try{Save-ConsoleDocument}catch{$script:Console.document.apps=$original;Update-ConsoleApplications;throw}
}
function Get-ConsoleGroupLabel($Entry,$Directory) {
    $groups=@(Get-ConsoleIncludedGroups $Entry)
    if(-not $groups.Count){return 'No groups'}
    if($groups.Count -gt 1){return ([string]$groups.Count+' groups')}
    $name=[string](Get-AppForgeProperty $groups[0] 'displayName' '')
    if(-not $name){$match=@($Directory|Where-Object id -EQ $groups[0].id);if($match.Count){$name=[string]$match[0].displayName}}
    if($name){return $name}
    return '1 group'
}
function Get-ConsoleApplicationIcon($Entry) {
    $path=[string](Get-AppForgeProperty $Entry 'iconPath' '')
    try{
        if($path -and $path -notmatch '^https?:' -and -not [IO.Path]::IsPathRooted($path)){$path=Join-Path $script:Console.root $path}
        if(-not $path -or $path -match '^https?:' -or -not [IO.File]::Exists($path)){
            if(-not $script:Console.iconIndex){
                $index=Join-Path $script:Console.root 'assets\app-icons\index.json'
                $script:Console.iconIndex=@{}
                if([IO.File]::Exists($index)){
                    $data=[IO.File]::ReadAllText($index)|ConvertFrom-Json
                    foreach($property in $data.PSObject.Properties){$script:Console.iconIndex[$property.Name]=[string]$property.Value}
                }
            }
            $sourceId=[string](Get-AppForgeProperty (Get-AppForgeProperty $Entry 'source' $null) 'id' '')
            $file=if($sourceId -and $script:Console.iconIndex.ContainsKey($sourceId)){$script:Console.iconIndex[$sourceId]}else{$script:Console.iconIndex[[string]$Entry.id]}
            if(-not $file -or $file -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]*\.(png|jpg|jpeg|ico)$'){return $null}
            $path=Join-Path $script:Console.root ('assets\app-icons\'+$file)
        }
        if(-not [IO.File]::Exists($path) -or ([IO.FileInfo]$path).Length -gt 1048576){return $null}
        if([IO.Path]::GetExtension($path).ToLowerInvariant() -notin @('.png','.jpg','.jpeg','.ico')){return $null}
        if(-not $script:Console.iconCache){$script:Console.iconCache=@{}}
        $key=$path+'|'+[IO.File]::GetLastWriteTimeUtc($path).Ticks
        if($script:Console.iconCache.ContainsKey($key)){return $script:Console.iconCache[$key]}
        $icon=[Windows.Media.Imaging.BitmapImage]::new();$icon.BeginInit();$icon.CacheOption='OnLoad';$icon.UriSource=[uri]$path;$icon.DecodePixelWidth=48;$icon.EndInit();$icon.Freeze()
        if($script:Console.iconCache.Count -ge 512){$script:Console.iconCache.Clear()}
        $script:Console.iconCache[$key]=$icon;return $icon
    }catch{return $null}
}
function Get-ConsoleApplicationRows($Entries,$Reports,$Directory) {
    foreach($entry in @($Entries)){
        $name=[string](Get-AppForgeProperty $entry 'name' $entry.id)
        $progress=Get-ConsoleAppProgress $entry $Reports $name
        $mode=Get-ConsoleManagement $entry
        $key=if($progress.status -match 'fail|error|blocked'){'UiDanger'}elseif($progress.status -match 'required|Deferred'){'UiWarning'}elseif($progress.status -in @('Published','Up to date','Update available','Prepared')){'UiAccent'}else{'UiMuted'}
        $initials=($name -replace '[^A-Za-z0-9]','').ToUpperInvariant();if($initials.Length -gt 2){$initials=$initials.Substring(0,2)}
        $source=Get-AppForgeProperty $entry 'source' $null
        [pscustomobject]@{id=$entry.id;name=$name;progress=$progress;management=$mode;initials=$initials
            icon=(Get-ConsoleApplicationIcon $entry);statusBrush=$script:Console.window.FindResource($key)
            enabled=[bool](Get-AppForgeProperty $entry 'enabled' $false);autoPublish=[bool](Get-AppForgeProperty $entry 'autoPublish' $false)
            groupLabel=(Get-ConsoleGroupLabel $entry $Directory);groups=$progress.groupCount
            source=(Get-CatalogueSourceLabel (Get-AppForgeProperty $source 'type' ''));context=(Get-AppForgeProperty $entry 'context' 'system')
            description=($name+' | '+(Get-CatalogueSourceLabel (Get-AppForgeProperty $source 'type' ''))+' | '+(Get-AppForgeProperty $entry 'context' 'system'))
            managementLabel=('Management for '+$name);actionsLabel=('Actions for '+$name)}
    }
}
function Select-ConsoleApplicationRows($Rows,[string]$Query,[string]$Filter='All apps') {
    foreach($row in @($Rows)){
        if($Query -and $row.name.IndexOf($Query,[StringComparison]::OrdinalIgnoreCase) -lt 0){continue}
        if($Filter -in @('Automatic','Check only','Paused') -and $row.management -ne $Filter){continue}
        if($Filter -eq 'Updates available' -and $row.progress.status -ne 'Update available'){continue}
        $row
    }
}
function Update-ConsoleApplications {
    $grid=$script:Console.controls.ApplicationsGrid
    $selectedId=if($grid.SelectedItem){$grid.SelectedItem.id}else{''}
    $rows=@(Get-ConsoleApplicationRows $script:Console.document.apps (Get-ConsoleReports $script:Console.state) $script:Console.groupDirectory)
    $query=$script:Console.controls.AppSearchBox.Text.Trim();$filter=[string]$script:Console.controls.AppFilterBox.SelectedItem
    $filtered=@(Select-ConsoleApplicationRows $rows $query $filter)
    $script:Console.renderingApplications=$true
    try{
        $grid.ItemsSource=$filtered
        if($selectedId){$grid.SelectedItem=@($filtered|Where-Object id -CEQ $selectedId)|Select-Object -First 1}
        if(-not $grid.SelectedItem -and $filtered.Count){$grid.SelectedItem=$filtered[0]}
    }finally{$script:Console.renderingApplications=$false}
    $automatic=@($rows|Where-Object management -EQ 'Automatic').Count;$checks=@($rows|Where-Object management -EQ 'Check only').Count;$paused=@($rows|Where-Object management -EQ 'Paused').Count
    $script:Console.controls.AppSummaryText.Text=('{0} applications  |  {1} automatic  |  {2} check only  |  {3} paused' -f $rows.Count,$automatic,$checks,$paused)
    $script:Console.controls.EmptyApplicationsText.Text=$(if($rows.Count){'No applications match your search.'}else{'Add an application to get started.'})
    $script:Console.controls.EmptyApplicationsText.Visibility=$(if($filtered.Count){'Collapsed'}else{'Visible'})
    Update-ConsoleActionState
}
function Receive-ConsoleManagement($Control) {
    if($script:Console.renderingApplications -or $Control -isnot [Windows.Controls.ComboBox] -or $Control.Tag -ne 'Management' -or -not $Control.DataContext){return}
    $row=$Control.DataContext;$mode=[string]$Control.SelectedItem
    if(-not $mode -or $row.management -eq $mode){return}
    try{Set-ConsoleApplicationManagement $row.id $mode}catch{
        $Control.SelectedItem=$row.management;$script:Console.controls.StatusText.Text=$_.Exception.Message
    }
}
function Show-ConsoleApplicationMenu($Button) {
    if($script:Console.busy -or -not $Button.DataContext){return}
    $row=$Button.DataContext;$script:Console.controls.ApplicationsGrid.SelectedItem=$row
    $menu=[Windows.Controls.ContextMenu]::new();$menu.PlacementTarget=$Button;$menu.Placement='Bottom'
    $menu.Resources.MergedDictionaries.Add($script:Console.window.Resources)
    foreach($pair in @(@('Configure application','EditAppButton'),@('Version safety and rollback','VersionSafetyButton'),@('Remove from configuration','RemoveAppButton'))){
        $item=[Windows.Controls.MenuItem]::new();$item.Header=$pair[0];$item.Tag=$pair[1]
        $item.IsEnabled=$script:Console.controls.ContainsKey($pair[1]) -and $script:Console.controls[$pair[1]].IsEnabled
        $item.Add_Click({$script:Console.controls[[string]$this.Tag].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))})
        $menu.Items.Add($item)|Out-Null
    }
    $Button.ContextMenu=$menu;$menu.IsOpen=$true
}
function Initialize-ConsoleApplicationControls {
    $controls=$script:Console.controls
    $controls.AppSearchBox.Add_TextChanged({Update-ConsoleApplications})
    $controls.AppFilterBox.Add_SelectionChanged({Update-ConsoleApplications})
    $controls.ApplicationsGrid.Add_SelectionChanged({if($_.OriginalSource -eq $script:Console.controls.ApplicationsGrid){Update-ConsoleActionState}})
    $controls.ApplicationsGrid.AddHandler([Windows.Controls.Primitives.Selector]::SelectionChangedEvent,[Windows.RoutedEventHandler]{Receive-ConsoleManagement $_.OriginalSource},$true)
    $controls.ApplicationsGrid.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent,[Windows.RoutedEventHandler]{if($_.OriginalSource -is [Windows.Controls.Button] -and $_.OriginalSource.Tag -eq 'AppMenu'){Show-ConsoleApplicationMenu $_.OriginalSource}},$true)
}
function Merge-ConsoleEditorDraft($Original,$Edited) {
    if(-not $Original){return $Edited}
    $result=Copy-ConsoleDraft $Original
    $owned=@{
        source=@('type','id','url','folder','manifest','versionDiscovery','installerLocale','assetPattern','versionPattern','versionField','urlField','hashField','downloadTemplate','checksumTemplate','itemsPath','select')
        installation=@('type','family','argumentsMode','arguments','uninstallMethod','uninstallPath','uninstallArguments','uninstallArgumentsMode')
        detection=@('type','path','valueName','productCode','displayNamePattern','keyNames','displayName','publisher','identitySource')
        assignmentSettings=@('notifications','deadlineDays','restartGraceMinutes')
    }
    foreach($property in $Edited.PSObject.Properties){
        $name=$property.Name;$value=Copy-ConsoleDraft $property.Value;$old=Get-AppForgeProperty $Original $name $null
        if($name -eq 'groups' -or $name -eq 'dependencies'){
            $value=@(foreach($item in @($value)){
                $localId=[string](Get-AppForgeProperty $item 'appId' '')
                $previous=@($old|Where-Object {
                    if($name -eq 'dependencies' -and $localId){(Get-AppForgeProperty $_ 'appId' '') -ieq $localId}
                    else{(Get-AppForgeProperty $_ 'id' '') -ieq $item.id -and ($name -ne 'dependencies' -or -not (Get-AppForgeProperty $_ 'appId' ''))}
                })|Select-Object -First 1
                if($previous){$merged=Copy-ConsoleDraft $previous;foreach($field in $item.PSObject.Properties){$merged|Add-Member $field.Name $field.Value -Force};$merged}else{$item}
            })
        }elseif($old -and $value -and $name -in @('source','installation','detection','assignmentSettings','cleanup','intuneRetention','userExperience','packaging')){
            if($name -notin @('source','installation','detection') -or (Get-AppForgeProperty $old 'type' '') -eq (Get-AppForgeProperty $value 'type' '')){
                $merged=Copy-ConsoleDraft $old
                if($owned.ContainsKey($name)){foreach($field in $owned[$name]){$merged.PSObject.Properties.Remove($field)}}
                foreach($field in $value.PSObject.Properties){$merged|Add-Member $field.Name $field.Value -Force}
                $value=$merged
            }
        }
        $result|Add-Member $name $value -Force
    }
    return $result
}
