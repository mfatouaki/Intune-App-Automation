# Application drafts are isolated until the final Save. Catalogue browsing is local
# metadata work; Graph reads start after Verify, Refresh list, or on the groups step of a verified connection.
function Invoke-ConsoleWizardAction([scriptblock]$Action) {
    try{$script:Wizard.controls.WErrorText.Text='';& $Action}catch{if($script:Wizard){$script:Wizard.controls.WErrorText.Text=$_.Exception.Message}}
}
function Update-ConsoleWizardState {
    if(-not $script:Wizard){return}
    $w=$script:Wizard;$c=$w.controls
    $pages=@('WConnectionPage','WApplicationPage','WGroupsPage','WSummaryPage')
    for($i=1;$i -le 4;$i++){
        $c[$pages[$i-1]].Visibility=$(if($i -eq $w.step){'Visible'}else{'Collapsed'})
        $c['WStep'+$i].Opacity=$(if($i -eq $w.step){1}else{0.55})
        $c['WNumber'+$i].SetResourceReference([Windows.Controls.Border]::BackgroundProperty,$(if($i -eq $w.step){'UiAccent'}else{'UiField'}))
        $c['WNumber'+$i].Child.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,$(if($i -eq $w.step){'UiAccentText'}else{'UiText'}))
    }
    $c.WBackButton.IsEnabled=$w.step -gt 1 -and -not $script:Console.busy
    $c.WCancelButton.IsEnabled=-not $script:Console.busy
    $c.WNextButton.Content=$(if($w.step -eq 4){'Save application'}elseif($w.step -eq 1 -and -not (Test-ConsoleVerifiedConnection)){'Continue offline'}else{'Continue'})
    $c.WNextButton.IsEnabled=-not $script:Console.busy -and ($w.step -ne 2 -or $null -ne $w.entry)
    foreach($name in @('WVerifyButton','WReadGroupsButton','WAdvancedButton','WDeploymentSettingsButton','WSummaryAdvancedButton')){$c[$name].IsEnabled=-not $script:Console.busy -and ($name -in @('WVerifyButton','WReadGroupsButton') -or $null -ne $w.entry)}
    $c.WRemoveGroupButton.IsEnabled=$null -ne $c.WGroupsGrid.SelectedItem
    if($w.step -eq 4){Update-ConsoleWizardSummary}
}
function Update-ConsoleWizardCatalogueView {
    if(-not $script:Wizard){return}
    $w=$script:Wizard;$query=$w.controls.WSearchBox.Text.Trim();$include=[bool]$w.controls.WIncompleteBox.IsChecked
    $selectedId=if($w.controls.WApplicationList.SelectedItem){$w.controls.WApplicationList.SelectedItem.entry.id}else{''}
    $rows=@($w.rows|Where-Object {($include -or $_.status -eq 'Complete') -and (-not $query -or $_.search.IndexOf($query,[StringComparison]::OrdinalIgnoreCase) -ge 0)})
    $w.renderingList=$true
    try{
        $w.controls.WApplicationList.ItemsSource=$rows
        if($selectedId){$w.controls.WApplicationList.SelectedItem=@($rows|Where-Object {$_.entry.id -ceq $selectedId})|Select-Object -First 1}
    }finally{$w.renderingList=$false}
    $w.controls.WCatalogueCount.Text=$(if($query){[string]$rows.Count+' apps match your search.'}else{[string]$rows.Count+' apps. Popular apps first. Type a name to search.'})
    $w.controls.WLoadingText.Visibility=$(if($w.operation -or -not $rows.Count){'Visible'}else{'Collapsed'})
    if(-not $w.operation){$w.controls.WLoadingText.Text='No applications match your search.'}
}
function Get-ConsoleWizardPopularFirst($Rows) {
    # Well-known apps first, in this order; the rest keep their catalogue order.
    $popular=@('Google Chrome Enterprise','Microsoft Edge','Mozilla Firefox','7-Zip','Adobe Acrobat Reader','Zoom Workplace','Cisco Webex','Webex','Visual Studio Code','Notepad++','Git for Windows','KeePassXC','Microsoft PowerBI Desktop','Microsoft Azure CLI','Microsoft Azure Storage Explorer','Node.js','PuTTY','Wireshark','LibreOffice','TeamViewer','paint.net','ShareX','Everything','PDF24 Creator','Foxit PDF Reader','Bitwarden','1Password','Audacity','GIMP','draw.io','Sublime Text','Obsidian','Notion','Signal','Microsoft .NET Runtime 8.0','Microsoft .NET Runtime 9.0')
    $rank=[Collections.Generic.Dictionary[string,int]]::new([StringComparer]::OrdinalIgnoreCase)
    for($i=0;$i -lt $popular.Count;$i++){$rank[$popular[$i]]=$i}
    $top=[object[]]::new($popular.Count);$rest=[Collections.Generic.List[object]]::new()
    foreach($row in @($Rows)){$at=-1;if($rank.TryGetValue([string]$row.name,[ref]$at) -and $null -eq $top[$at]){$top[$at]=$row}else{$rest.Add($row)}}
    return ,@(@($top|Where-Object {$null -ne $_})+@($rest))
}
function Start-ConsoleWizardCatalogue {
    if($script:Wizard.operation){return}
    $script:Wizard.controls.WLoadingText.Text='Loading catalogue profiles...';$script:Wizard.controls.WLoadingText.Visibility='Visible'
    $script:Wizard.operation=New-ConsoleCatalogueJob 'load' $null -ReadOnly
    $script:Wizard.workTimer.Start()
}
function Complete-ConsoleWizardCatalogue {
    if(-not $script:Wizard){return}
    $job=$script:Wizard.operation
    if(-not $job -or -not $job.async.IsCompleted){return}
    $script:Wizard.workTimer.Stop()
    try{
        $output=@($job.pipeline.EndInvoke($job.async))
        if($job.pipeline.Streams.Error.Count){throw $job.pipeline.Streams.Error[-1]}
        if(-not $output.Count){throw 'Catalogue returned no result.'}
        $result=$output[-1];$script:Console.catalogueStamp=$result.stamp
        $script:CatalogueLayerCache=$result.layerCache;$script:CatalogueValidationCache=$result.validationCache
        $script:Wizard.rows=@(foreach($row in $result.rows){
            $initials=([string]$row.name -replace '[^A-Za-z0-9]','').ToUpperInvariant();if($initials.Length -gt 2){$initials=$initials.Substring(0,2)}
            $row|Add-Member initials $initials -Force;$row|Add-Member publisher ([string](Get-AppForgeProperty $row.entry 'publisher' '')) -Force
            $row|Add-Member badge $(if($row.status -eq 'Complete'){''}else{'Needs settings'}) -Force;$row
        })
        $script:Wizard.rows=Get-ConsoleWizardPopularFirst $script:Wizard.rows
    }catch{$script:Wizard.controls.WErrorText.Text='Catalogue could not be loaded: '+$_.Exception.Message}
    finally{$job.pipeline.Dispose();$job.runspace.Dispose();$script:Wizard.operation=$null;Update-ConsoleWizardCatalogueView;Update-ConsoleWizardState}
}
function Select-ConsoleWizardEntry($Entry,[switch]$KeepGroups) {
    $w=$script:Wizard;$w.entry=Copy-ConsoleDraft $Entry
    if(-not $KeepGroups){
        $w.groups.Clear();$w.entry|Add-Member groups @() -Force;$w.entry|Add-Member intuneAppId '' -Force
        $w.entry|Add-Member enabled $false -Force;$w.entry|Add-Member autoPublish $false -Force
    }
    $missing=Get-CatalogueMissingSettings $w.entry;$w.missing=@($missing)
    if(-not $KeepGroups){$w.controls.WManagementBox.SelectedItem=$(if($missing.Count){'Paused'}else{'Check only'})}
    $c=$w.controls;$c.WSelectedName.Text=[string]$w.entry.name;$c.WSelectedPublisher.Text=[string](Get-AppForgeProperty $w.entry 'publisher' '')
    $c.WSelectedSource.Text=Get-CatalogueSourceLabel (Get-AppForgeProperty (Get-AppForgeProperty $w.entry 'source' $null) 'type' '')
    $c.WSelectedContext.Text=([string](Get-AppForgeProperty $w.entry 'context' 'system')).ToUpperInvariant()
    $c.WSelectedPackaging.Text=$(if($missing.Count){'Needs settings'}else{'Ready'})
    $c.WMissingText.Text=$(if($missing.Count){$missing -join "`n"}else{'Configuration complete.'})
    $c.WMissingText.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,$(if($missing.Count){'UiWarning'}else{'UiMuted'}))
    if(@($script:Console.document.apps|Where-Object id -CEQ $w.entry.id).Count){$c.WErrorText.Text='This application is already configured. Use Configure from its row menu.'}else{$c.WErrorText.Text=''}
    Update-ConsoleWizardState
}
function Edit-ConsoleWizardEntry([switch]$Custom,[int]$Tab=0) {
    $entry=if($Custom){$null}else{Copy-ConsoleDraft $script:Wizard.entry}
    if($entry){$entry|Add-Member groups @(Copy-ConsoleDraft @($script:Wizard.groups)) -Force}
    $dialog=New-ConsoleAppEditor $entry -DraftMode -CatalogueMode:$Custom
    if($Tab -gt 0){$script:Editor.tabs.SelectedIndex=$Tab}
    if($dialog.ShowDialog() -eq $true){
        $draft=$script:Editor.result
        if(-not $Custom){
            $script:Wizard.groups.Clear();foreach($group in @($draft.groups)){$script:Wizard.groups.Add($group)}
        }
        Select-ConsoleWizardEntry $draft -KeepGroups:(-not $Custom)
    }
}
function Sync-ConsoleWizardConnection {
    $from=$script:Wizard.controls;$to=$script:Console.controls
    foreach($pair in @(@('WTenantBox','TenantBox'),@('WClientBox','ClientBox'),@('WThumbprintBox','ThumbprintBox'),@('WExpiryBox','ExpiryBox'))){$to[$pair[1]].Text=$from[$pair[0]].Text}
    $to.AuthenticationBox.SelectedIndex=$from.WAuthenticationBox.SelectedIndex
    if($from.WSecretBox.Password){$to.SecretBox.Password=$from.WSecretBox.Password}
}
function Add-ConsoleWizardGroup {
    $c=$script:Wizard.controls;$chosen=$c.WGroupPicker.SelectedItem
    $id=$c.WGroupIdBox.Text.Trim();$name=''
    if(-not $id -and $chosen){$id=[string]$chosen.id;$name=[string]$chosen.displayName}
    if(-not $id){throw 'Choose a group from the list, or add one by ID.'}
    if($id -notmatch '^[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}$'){throw 'This group ID is not valid. Copy the object ID from Entra.'}
    if(@($script:Wizard.groups|Where-Object id -EQ $id).Count){throw 'This group is already selected.'}
    if(-not $name){$match=@($script:Console.groupDirectory|Where-Object id -EQ $id);if($match.Count){$name=[string]$match[0].displayName}}
    $script:Wizard.groups.Add([pscustomobject]@{id=$id;displayName=$name;intent=$(if($c.WIntentBox.SelectedValue){[string]$c.WIntentBox.SelectedValue}else{'required'});exclude=$false})
    $c.WGroupIdBox.Clear();$c.WGroupPicker.SelectedItem=$null;$c.WGroupPicker.Text='';Update-ConsoleWizardState
}
function Read-ConsoleWizardGroups {
    $script:Wizard.controls.WGroupsGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Cell,$true)|Out-Null
    $script:Wizard.controls.WGroupsGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Row,$true)|Out-Null
    $seen=@{}
    foreach($group in @($script:Wizard.groups)){
        if($group.id -notmatch '^[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}$' -or $group.intent -notin @('required','available','uninstall')){throw 'Each group needs a valid GUID and required, available or uninstall intent.'}
        if($seen.ContainsKey($group.id)){throw 'A group cannot have conflicting assignments.'};$seen[$group.id]=$true
    }
    return @(Copy-ConsoleDraft @($script:Wizard.groups))
}
function Update-ConsoleWizardSummary {
    $w=$script:Wizard;$c=$w.controls;if(-not $w.entry){return}
    $mode=[string]$c.WManagementBox.SelectedItem
    $c.WSummaryName.Text=[string]$w.entry.name
    $groups=@($w.groups|Where-Object {-not $_.exclude})
    $labels=@($groups|ForEach-Object {if($_.displayName){$_.displayName}else{$_.id}})
    $c.WSummaryDetails.Text=('Source: '+$c.WSelectedSource.Text+"`nInstallation context: "+$c.WSelectedContext.Text+"`nSettings: "+$c.WSelectedPackaging.Text+"`nGroups: "+$(if($labels.Count){$labels -join ', '}else{'No groups'}))
    $c.WManagementHint.Text=$(switch($mode){'Automatic'{'Discover, package and publish newer versions to your included groups when you click Publish to Intune or your scheduled task runs.'};'Paused'{'The application stays configured. Update checks and publication are disabled.'};default{'Discover available versions. Updates are not published automatically.'}})
    $valid=$true
    if($w.missing.Count -and $mode -ne 'Paused'){$c.WManagementHint.Text='This application needs settings. Save it as Paused, then complete its advanced settings.';$valid=$false}
    if($mode -eq 'Automatic' -and -not $groups.Count){$c.WManagementHint.Text='Automatic requires at least one included group. Go back to Groups or choose Check only.';$valid=$false}
    if(@($script:Console.document.apps|Where-Object id -CEQ $w.entry.id).Count){$c.WManagementHint.Text='This application ID is already configured.';$valid=$false}
    $c.WNextButton.IsEnabled=$valid -and -not $script:Console.busy
}
function Save-ConsoleWizardApplication {
    $w=$script:Wizard
    if(-not $w.entry){throw 'Choose an application first.'}
    $entry=Copy-ConsoleDraft $w.entry;$entry|Add-Member groups @(Read-ConsoleWizardGroups) -Force
    if($entry.id -notmatch '^[A-Za-z0-9_-]{1,80}$'){throw 'The application needs a valid local ID.'}
    $previous=$script:Console.document.apps
    if(@($previous|Where-Object id -CEQ $entry.id).Count){throw 'This application ID already exists.'}
    $mode=[string]$w.controls.WManagementBox.SelectedItem
    if($mode -eq 'Automatic'){Test-ConsoleAutomaticEntry $entry}
    $missing=Get-CatalogueMissingSettings $entry
    if($mode -ne 'Paused' -and $missing.Count){throw ('Complete the settings or save as Paused: '+($missing -join '; '))}
    Set-ConsoleDraftManagement $entry $mode
    $script:Console.document.apps=@($previous)+@($entry)
    try{Save-ConsoleDocument}catch{$script:Console.document.apps=$previous;Update-ConsoleApplications;throw}
    Close-ConsoleAddWizard -Saved
    $script:Console.controls.StatusText.Text='Application saved. No download or publication performed.'
}
function Move-ConsoleWizardNext {
    $w=$script:Wizard
    if($script:Console.busy){throw 'Wait for the current operation.'}
    if($w.step -eq 4){Save-ConsoleWizardApplication;return}
    if($w.step -eq 2 -and -not $w.entry){throw 'Choose an application or create a custom app.'}
    if($w.step -eq 3){$null=Read-ConsoleWizardGroups}
    $w.step++;Update-ConsoleWizardState
    # Fill the group list on arrival so nobody has to copy a group ID.
    if($w.step -eq 3 -and -not @($script:Console.groupDirectory).Count -and (Test-ConsoleVerifiedConnection)){
        try{Start-ConsoleAuthenticatedOperation Groups;$w.controls.WGroupListText.Text='Loading your groups from Intune...'}catch{$w.controls.WGroupListText.Text='Groups could not be read: '+$_.Exception.Message}
    }
}
function Update-ConsoleWizardGroupList {
    if(-not $script:Wizard){return}
    $c=$script:Wizard.controls;$groups=@($script:Console.groupDirectory|Sort-Object displayName);$c.WGroupPicker.ItemsSource=$groups
    $c.WGroupListText.Text=if($groups.Count){[string]$groups.Count+' groups from Intune. Type a few letters to find one.'}elseif(Test-ConsoleVerifiedConnection){'No groups loaded yet. Click Refresh list.'}else{'Connect to Intune in step 1 to choose groups from a list.'}
}
function Close-ConsoleAddWizard([switch]$Saved) {
    if(-not $script:Wizard){return}
    if($script:Console.busy){throw 'Wait for the current operation.'}
    $w=$script:Wizard;$w.workTimer.Stop();$w.searchTimer.Stop()
    if($w.operation){$w.operation.pipeline.Stop();$w.operation.pipeline.Dispose();$w.operation.runspace.Dispose();$w.operation=$null}
    $w.controls.WSecretBox.Clear();$w.entry=$null
    $script:Console.controls.WizardHost.Content=$null;$script:Console.controls.WizardHost.Visibility='Collapsed'
    $script:Console.controls.HomeSurface.Visibility='Visible';$script:Console.controls.HomeScrollViewer.Visibility='Visible';$script:Console.controls.Tabs.SelectedIndex=0
    $script:Wizard=$null
    if(-not $Saved){$script:Console.controls.StatusText.Text='Application draft discarded.'}
}
function Open-ConsoleAddWizard {
    if($script:Console.busy){throw 'Wait for the current operation.'}
    if($script:Wizard){return}
    $view=Read-ConsoleView (Join-Path $script:Console.root 'console\Wizard.xaml')
    $view.view.Resources.MergedDictionaries.Add($script:Console.window.Resources)
    $script:Wizard=@{view=$view.view;controls=$view.controls;step=$(if((Test-ConsoleVerifiedConnection) -or ((Get-AppForgeProperty $script:Console.document.connection 'tenantId' '') -and (Get-AppForgeProperty $script:Console.document.connection 'clientId' ''))){2}else{1});entry=$null;groups=[Collections.ObjectModel.ObservableCollection[object]]::new();rows=@();missing=@();operation=$null;renderingList=$false}
    $w=$script:Wizard;$c=$w.controls;$main=$script:Console.controls
    $main.HomeSurface.Visibility='Collapsed';$main.HomeScrollViewer.Visibility='Collapsed';$main.WizardHost.Content=$w.view;$main.WizardHost.Visibility='Visible';$main.Tabs.SelectedIndex=0
    foreach($pair in @(@('WTenantBox','TenantBox'),@('WClientBox','ClientBox'),@('WThumbprintBox','ThumbprintBox'),@('WExpiryBox','ExpiryBox'))){$c[$pair[0]].Text=$main[$pair[1]].Text}
    $c.WAuthenticationBox.SelectedIndex=$main.AuthenticationBox.SelectedIndex
    $c.WAuthenticationBox.Add_SelectionChanged({$secret=$script:Wizard.controls.WAuthenticationBox.SelectedIndex -eq 1;$script:Wizard.controls.WSecretPanel.Visibility=$(if($secret){'Visible'}else{'Collapsed'});$script:Wizard.controls.WCertificatePanel.Visibility=$(if($secret){'Collapsed'}else{'Visible'})})
    $c.WSecretPanel.Visibility=$(if($c.WAuthenticationBox.SelectedIndex -eq 1){'Visible'}else{'Collapsed'});$c.WCertificatePanel.Visibility=$(if($c.WAuthenticationBox.SelectedIndex -eq 1){'Collapsed'}else{'Visible'})
    $timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[TimeSpan]::FromMilliseconds(150);$timer.Add_Tick({Complete-ConsoleWizardCatalogue});$w.workTimer=$timer
    $searchTimer=[Windows.Threading.DispatcherTimer]::new();$searchTimer.Interval=[TimeSpan]::FromMilliseconds(180);$searchTimer.Add_Tick({$script:Wizard.searchTimer.Stop();Update-ConsoleWizardCatalogueView});$w.searchTimer=$searchTimer
    $c.WSearchBox.Add_TextChanged({$script:Wizard.searchTimer.Stop();$script:Wizard.searchTimer.Start()})
    $c.WIncompleteBox.Add_Checked({Update-ConsoleWizardCatalogueView});$c.WIncompleteBox.Add_Unchecked({Update-ConsoleWizardCatalogueView})
    $c.WApplicationList.Add_SelectionChanged({if(-not $script:Wizard.renderingList -and $script:Wizard.controls.WApplicationList.SelectedItem){Invoke-ConsoleWizardAction {Select-ConsoleWizardEntry $script:Wizard.controls.WApplicationList.SelectedItem.entry}}})
    $c.WBackButton.Add_Click({Invoke-ConsoleWizardAction {$script:Wizard.step--;Update-ConsoleWizardState}})
    $c.WNextButton.Add_Click({Invoke-ConsoleWizardAction {Move-ConsoleWizardNext}})
    $c.WCancelButton.Add_Click({Invoke-ConsoleWizardAction {Close-ConsoleAddWizard}})
    $c.WCustomButton.Add_Click({Invoke-ConsoleWizardAction {Edit-ConsoleWizardEntry -Custom}})
    foreach($name in @('WAdvancedButton','WSummaryAdvancedButton')){$c[$name].Add_Click({Invoke-ConsoleWizardAction {Edit-ConsoleWizardEntry}})}
    $c.WDeploymentSettingsButton.Add_Click({Invoke-ConsoleWizardAction {Edit-ConsoleWizardEntry -Tab 1}})
    $c.WManageButton.Add_Click({Invoke-ConsoleWizardAction {
        $dialog=New-ConsoleCatalogueWindow;$dialog.ShowDialog()|Out-Null
        if($script:Wizard.operation){$script:Wizard.operation.pipeline.Stop();$script:Wizard.operation.pipeline.Dispose();$script:Wizard.operation.runspace.Dispose();$script:Wizard.operation=$null;$script:Wizard.workTimer.Stop()}
        Start-ConsoleWizardCatalogue
    }})
    $c.WVerifyButton.Add_Click({Invoke-ConsoleWizardAction {Sync-ConsoleWizardConnection;Start-ConsoleAuthenticatedOperation Groups;$script:Wizard.controls.WSecretBox.Clear()}})
    $c.WReadGroupsButton.Add_Click({Invoke-ConsoleWizardAction {Start-ConsoleAuthenticatedOperation Groups}})
    $c.WIntentBox.ItemsSource=Get-ConsoleIntentChoices;$c.WIntentBox.SelectedIndex=0;$c.WGroupsGrid.Columns[2].ItemsSource=Get-ConsoleIntentChoices
    Update-ConsoleWizardGroupList
    $c.WGroupsGrid.ItemsSource=$w.groups
    $c.WGroupsGrid.Add_SelectionChanged({Update-ConsoleWizardState})
    $c.WAddGroupButton.Add_Click({Invoke-ConsoleWizardAction {Add-ConsoleWizardGroup}})
    $c.WRemoveGroupButton.Add_Click({Invoke-ConsoleWizardAction {if($script:Wizard.controls.WGroupsGrid.SelectedItem){$script:Wizard.groups.Remove($script:Wizard.controls.WGroupsGrid.SelectedItem)|Out-Null;Update-ConsoleWizardState}}})
    $c.WManagementBox.Add_SelectionChanged({if($script:Wizard.step -eq 4){Update-ConsoleWizardSummary}})
    Update-ConsoleConnectionBadge;Update-ConsoleWizardState
    try{Start-ConsoleWizardCatalogue}catch{$c.WErrorText.Text='Catalogue could not be loaded: '+$_.Exception.Message}
}
