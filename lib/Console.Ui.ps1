. (Join-Path $PSScriptRoot 'Console.Catalogue.ps1')
. (Join-Path $PSScriptRoot 'Console.Workflow.ps1')
function Invoke-ConsoleSafe([scriptblock]$Action){
    try{& $Action}catch{
        $script:Console.controls.StatusText.Text=$_.Exception.Message
        [Windows.MessageBox]::Show($script:Console.window,$_.Exception.Message,'Intune App Automation','OK','Error')|Out-Null
    }
}
function Get-ConsoleSelectedEntry {
    $selected=$script:Console.controls.ApplicationsGrid.SelectedItem
    if(-not $selected){throw 'Select an application first.'}
    return @($script:Console.document.apps|Where-Object id -CEQ $selected.id)[0]
}
function Select-ConsoleProfileFile {
    $dialog=[Microsoft.Win32.OpenFileDialog]::new();$dialog.Title='Import application profiles';$dialog.Filter='JSON profiles (*.json)|*.json';$dialog.CheckFileExists=$true
    if($dialog.ShowDialog($script:Console.window)){return $dialog.FileName}
    return ''
}
function Select-ConsoleTaskPath {
    $dialog=[Microsoft.Win32.SaveFileDialog]::new();$dialog.Filter='Scheduled task (*.xml)|*.xml';$dialog.FileName='Intune-App-Automation.xml'
    if($dialog.ShowDialog($script:Console.window)){return $dialog.FileName}
    return ''
}
function Confirm-ConsoleRemoval($Entry){
    return [Windows.MessageBox]::Show($script:Console.window,'Remove '+$Entry.id+' from the configuration? Existing Intune applications and deployments will remain.','Remove configuration','YesNo','Question') -eq 'Yes'
}
function Open-ConsoleLogs([string]$Folder){Start-Process explorer.exe -ArgumentList (Get-ConsoleWindowsArgument $Folder)|Out-Null}
function Import-ConsoleProfileFile([string]$Path){
    if(-not $Path){return}
    if($script:Console.busy){throw 'Wait for the current operation.'}
    $entries=Read-ConsoleAppProfiles $Path
    $previous=$script:Console.document
    $updated=Add-ConsoleCatalogueEntries $previous $entries
    $script:Console.document=$updated
    try{Save-ConsoleDocument}catch{$script:Console.document=$previous;throw}
    $script:Console.controls.StatusText.Text=([string]($updated.apps.Count-$previous.apps.Count)+' applications imported. Configure groups before automatic publication.')
}
function Save-ConsoleDocument {
    $script:Console.stamp=Save-ConsoleConfiguration $script:Console.document $script:Console.config $script:Console.stamp
    Update-ConsoleApplications
    $script:Console.controls.StatusText.Text='Configuration saved.'
}
function Update-ConsoleApplications {
    $selectedId=if($script:Console.controls.ApplicationsGrid.SelectedItem){$script:Console.controls.ApplicationsGrid.SelectedItem.id}else{''}
    $reports=Get-ConsoleReports $script:Console.state
    $rows=@(foreach($entry in $script:Console.document.apps){
        $profileId=[string](Get-AppForgeProperty $entry 'profile' '')
        $profile=@($script:Console.profiles|Where-Object id -CEQ $profileId)|Select-Object -First 1
        $source=Get-AppForgeProperty $entry 'source' $null
        $name=Get-AppForgeProperty $entry 'name' $(if($profile){$profile.name}else{$entry.id})
        $progress=Get-ConsoleAppProgress $entry $reports $name
        [pscustomobject]@{
            id=$entry.id;name=$name;progress=$progress
            source=$(if($source){$source.type}elseif($profile){$profile.sourceType}else{'Not configured'})
            context=(Get-AppForgeProperty $entry 'context' $(if($profile){Get-AFRunAsAccount $profile}else{'system'}))
            enabled=[bool](Get-AppForgeProperty $entry 'enabled' $false);autoPublish=[bool](Get-AppForgeProperty $entry 'autoPublish' $false)
            groups=$progress.groupCount
        }
    })
    $query=$script:Console.controls.AppSearchBox.Text.Trim()
    $filtered=@($rows|Where-Object {-not $query -or $_.name.IndexOf($query,[StringComparison]::OrdinalIgnoreCase) -ge 0})
    $script:Console.controls.ApplicationsGrid.ItemsSource=$filtered
    if($selectedId){$script:Console.controls.ApplicationsGrid.SelectedItem=@($filtered|Where-Object id -CEQ $selectedId)|Select-Object -First 1}
    if(-not $script:Console.controls.ApplicationsGrid.SelectedItem -and $filtered.Count){$script:Console.controls.ApplicationsGrid.SelectedItem=$filtered[0]}
    $active=@($rows|Where-Object enabled).Count
    $script:Console.controls.AppSummaryText.Text=('Apps: '+$rows.Count+' | Tracked: '+$active+'. Actions apply to tracked applications.')
    if($script:Console.controls.ContainsKey('EmptyApplicationsText')){$script:Console.controls.EmptyApplicationsText.Visibility=$(if($filtered.Count){'Collapsed'}else{'Visible'})}
    Update-ConsoleActionState
}
function Update-ConsoleActionState {
    $ready=-not $script:Console.busy
    $selected=$null -ne $script:Console.controls.ApplicationsGrid.SelectedItem
    foreach($name in @('EditAppButton','RemoveAppButton')){$script:Console.controls[$name].IsEnabled=$ready -and $selected}
    $enabled=@($script:Console.document.apps|Where-Object enabled).Count -gt 0
    foreach($name in @('SourceCheckButton','CheckButton','PrepareButton','PublishButton','ReconcileButton')){$script:Console.controls[$name].IsEnabled=$ready -and $enabled}
    $publishable=@($script:Console.document.apps|Where-Object {$_.enabled -and $_.autoPublish -and @((Get-AppForgeProperty $_ 'groups' @())|Where-Object {-not (Get-AppForgeProperty $_ 'exclude' $false)}).Count}).Count -gt 0
    $script:Console.controls.PublishButton.IsEnabled=$ready -and $publishable
    $script:Console.controls.PublishButton.ToolTip=$(if($publishable){'Discover, verify, package and publish automatic applications.'}else{'Configure a group and enable Auto update on a tracked application first.'})
    $script:Console.controls.CopyDirectoryIdButton.IsEnabled=$ready -and $null -ne $script:Console.controls.DirectoryGrid.SelectedItem
    $script:Console.controls.ApplicationsGrid.IsEnabled=$ready
    Update-ConsoleAppDetails
}
function Set-ConsoleApplicationFlag($Control){
    $row=$Control.DataContext;$field=[string]$Control.Tag
    if($field -notin @('enabled','autoPublish') -or -not $row){return}
    $entry=@($script:Console.document.apps|Where-Object id -CEQ $row.id)[0]
    $previous=[bool](Get-AppForgeProperty $entry $field $false)
    $previousEnabled=[bool](Get-AppForgeProperty $entry 'enabled' $false)
    $value=[bool]$Control.IsChecked
    if($previous -eq $value){return}
    try{
        if($script:Console.busy){throw 'Wait for the current operation.'}
        if($field -eq 'autoPublish' -and $value -and -not @((Get-AppForgeProperty $entry 'groups' @())|Where-Object {-not (Get-AppForgeProperty $_ 'exclude' $false)}).Count){
            $Control.IsChecked=$false
            $script:Console.controls.StatusText.Text='Choose an Intune group to enable automatic updates.'
            Show-ConsoleDeploymentSetup $entry
            return
        }
        if($field -eq 'autoPublish' -and $value){$entry|Add-Member enabled $true -Force}
        $entry|Add-Member $field $value -Force
        Save-ConsoleDocument
    }catch{
        $entry|Add-Member $field $previous -Force
        $entry|Add-Member enabled $previousEnabled -Force
        $Control.IsChecked=$previous
        $script:Console.controls.StatusText.Text=$_.Exception.Message
    }
}
function Show-ConsoleDeploymentSetup($Entry){
    $dialog=New-ConsoleAppEditor $Entry
    $script:Editor.auto.IsChecked=$true;$script:Editor.enabled.IsChecked=$true;$script:Editor.tabs.SelectedIndex=1
    $dialog.ShowDialog()|Out-Null
}
function Receive-ConsoleToggle($Control){
    if($Control -isnot [Windows.Controls.CheckBox] -or $Control.Tag -notin @('enabled','autoPublish')){return}
    $row=$Control.DataContext
    if(-not $row){return}
    $entries=@($script:Console.document.apps|Where-Object id -CEQ $row.id)
    if($entries.Count -and [bool](Get-AppForgeProperty $entries[0] ([string]$Control.Tag) $false) -ne [bool]$Control.IsChecked){Set-ConsoleApplicationFlag $Control}
}
function Update-ConsoleResults {
    $script:Console.controls.ResultsGrid.ItemsSource=Get-ConsoleReports $script:Console.state
}
function Set-ConsoleBusy([bool]$Busy){
    foreach($name in $script:Console.actionNames){$script:Console.controls[$name].IsEnabled=-not $Busy}
    $script:Console.busy=$Busy
    Update-ConsoleActionState
}
function Start-ConsoleOperation([string]$Mode,[switch]$SourceOnly){
    if($script:Console.busy){throw 'An operation is already running.'}
    if((Get-ConsoleConfigurationStamp $script:Console.config) -cne $script:Console.stamp){throw 'Configuration changed outside this console. Restart to reload it before running.'}
    $result=Join-Path $script:Console.state ('logs\console-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,6)+'.json')
    $null=New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($result)) -Force
    $script:Console.operation=Start-ConsoleProcess $script:Console.root $script:Console.config $script:Console.state $Mode $result -SourceOnly:$SourceOnly
    Set-ConsoleBusy $true
    $script:Console.controls.StatusText.Text=$Mode+' in progress...'
    $script:Console.controls.OperationOutput.Text=$Mode+' in progress...'
    $script:Console.controls.Tabs.SelectedIndex=2
    $script:Console.timer.Start()
}
function Start-ConsoleAuthenticatedOperation([string]$Mode){
    if($script:Console.busy){throw 'An operation is already running.'}
    # The visible form is the source of truth, even if Save was not clicked.
    # Validation or credential storage failure must prevent process launch.
    Save-ConsoleConnection
    if((Get-AFAuthenticationMethod $script:Console.document.connection) -eq 'secret'){
        $credential=Get-AFClientSecretCredential $script:Console.document.connection
        try{$null=$credential.Password.Length}finally{$credential.Password.Dispose()}
    }
    Start-ConsoleOperation $Mode
}
function Complete-ConsoleOperation {
    $operation=$script:Console.operation
    if(-not $operation -or -not $operation.process.HasExited){return}
    if(-not $operation.stdout.IsCompleted -or -not $operation.stderr.IsCompleted){return}
    $script:Console.timer.Stop()
    try{
        $output=$operation.stdout.Result+"`r`n"+$operation.stderr.Result
        $script:Console.controls.OperationOutput.Text=$output.Trim()
        $code=$operation.process.ExitCode
        $report=$null
        if(Test-Path -LiteralPath $operation.result){$report=Get-Content -LiteralPath $operation.result -Raw|ConvertFrom-Json}
        if($code -ne 0){
            $message=[string](Get-AppForgeProperty $report 'error' '')
            if(-not $message){$failed=@($report.results|Where-Object status -EQ 'Error'|Select-Object -First 1);if($failed.Count){$message=[string]$failed[0].detail}}
            if($message){$message=($message -split '[\r\n]')[0];if($message.Length -gt 220){$message=$message.Substring(0,220)+'...'}}
            $script:Console.controls.StatusText.Text=$(if($message){'Operation failed: '+$message}else{'Operation failed. See Results for details.'})
        }
        elseif(-not $report){$script:Console.controls.StatusText.Text='Operation finished without a readable report.'}
        else{
            $script:Console.controls.StatusText.Text=$operation.mode+' completed.'
            if($operation.mode -in @('Connection','Groups','Apps')){
                $script:Console.controls.ReadStatus.Text='Last Intune read: '+[DateTime]::Now.ToString('HH:mm')
                if($operation.mode -ne 'Connection'){$script:Console.controls.DirectoryGrid.ItemsSource=@($report.data)}
                if($operation.mode -eq 'Groups'){
                    $script:Console.groupDirectory=@($report.data)
                }
                $script:Console.controls.Tabs.SelectedIndex=1
            }
        }
        Update-ConsoleResults
        Update-ConsoleApplications
    }finally{$operation.process.Dispose();$script:Console.operation=$null;Set-ConsoleBusy $false}
}
function Save-ConsoleConnection {
    $c=$script:Console.controls
    $method=[string]$c.AuthenticationBox.SelectedItem.Tag
    $connection=[pscustomobject]@{tenantId=$c.TenantBox.Text.Trim();clientId=$c.ClientBox.Text.Trim();authenticationMethod=$method}
    foreach($field in @('tenantId','clientId')){
        $guid=[guid]::Empty
        if(-not [guid]::TryParseExact($connection.$field,'D',[ref]$guid) -or $guid -eq [guid]::Empty){throw ('Enter a valid '+$field+'.')}
    }
    $existing=(Get-AFConfig).connection.tenantId
    if($existing -and $existing -ine $connection.tenantId){throw 'This state folder belongs to another tenant. Start the console with a separate StateDirectory.'}
    if($method -eq 'certificate'){
        $thumb=$c.ThumbprintBox.Text.Replace(' ','').Trim()
        if($thumb -notmatch '^[A-Fa-f0-9]{40}$'){throw 'Enter the 40-character certificate thumbprint.'}
        $connection|Add-Member certificateThumbprint $thumb
    }else{
        $expirationText=$c.ExpiryBox.Text.Trim()
        if($expirationText -match '^\d{4}-\d{2}-\d{2}$'){$expirationText+='T00:00:00Z'}
        $connection|Add-Member clientSecretExpiresAt $expirationText
        $expiration=Get-AFSecretExpiry $connection
        $connection.clientSecretExpiresAt=$expiration.ToUniversalTime().ToString('o')
    }
    $previous=$script:Console.document.connection
    $script:Console.document.connection=$connection
    try{Save-ConsoleDocument}catch{$script:Console.document.connection=$previous;throw}
    if($method -eq 'secret' -and $c.SecretBox.SecurePassword.Length){
        $secret=$c.SecretBox.SecurePassword
        try{Set-AFClientSecret $connection $secret;$c.SecretBox.Clear()}finally{$secret.Dispose()}
        $c.StatusText.Text='Connection and encrypted secret saved for this Windows account.'
    }
}
function Add-ConsoleEditorField([string]$Name,[string]$Label,[string]$Value='', [string[]]$Options=@()){
    $labelControl=[Windows.Controls.TextBlock]::new();$labelControl.Text=$Label;$labelControl.Margin='0,8,0,4'
    $script:Editor.panel.Children.Add($labelControl)|Out-Null
    if($Options.Count){
        $control=[Windows.Controls.ComboBox]::new();$control.ItemsSource=$Options;$control.SelectedItem=$Value
        if($control.SelectedIndex -lt 0){$control.SelectedIndex=0}
    }else{$control=[Windows.Controls.TextBox]::new();$control.Text=$Value}
    $control.Padding='12,8';$control.MinHeight=40
    $script:Editor.panel.Children.Add($control)|Out-Null;$script:Editor.fields[$Name]=$control
    $script:Editor.labels[$Name]=$labelControl
}
function Get-ConsoleEditorValue([string]$Name){
    $control=$script:Editor.fields[$Name]
    if($control -is [Windows.Controls.ComboBox]){return [string]$control.SelectedItem}
    return $control.Text.Trim()
}
function Update-ConsoleEditorProfile {
    $profileId=Get-ConsoleEditorValue 'profile'
    $custom=$profileId -eq '(Custom application)'
    foreach($name in @('installerType','installArgs','uninstallMethod','uninstallPath','uninstallArgs','displayNamePattern','detectionType','detectionPath','detectionValue','productCode','downloadHosts','publishers')){$script:Editor.fields[$name].IsEnabled=$custom}
    $script:Editor.fields['id'].IsReadOnly=($null -ne $script:Editor.original)
    if(-not $custom){
        if(-not (Get-ConsoleEditorValue 'sourceUrl')){$script:Editor.fields.sourceType.SelectedItem='profile'}
        $originalProfile=Get-AppForgeProperty $script:Editor.original 'profile' ''
        if(-not $script:Editor.original -or $originalProfile -cne $profileId){
            $selectedProfile=@($script:Console.profiles|Where-Object id -CEQ $profileId)[0]
            $script:Editor.fields.context.SelectedItem=Get-AFRunAsAccount $selectedProfile
        }
    }elseif((Get-ConsoleEditorValue 'sourceType') -eq 'profile'){$script:Editor.fields.sourceType.SelectedItem='json'}
}
function Read-ConsoleEditorEntry {
    $entry=[pscustomobject]@{
        id=(Get-ConsoleEditorValue 'id');enabled=[bool]$script:Editor.enabled.IsChecked;autoPublish=[bool]$script:Editor.auto.IsChecked
        intuneAppId=(Get-ConsoleEditorValue 'intuneAppId');context=(Get-ConsoleEditorValue 'context')
        groups=@(foreach($group in $script:Editor.groups){
            $id=$group.id.Trim()
            if($id -notmatch '^[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}$'){throw 'Each group needs a valid GUID.'}
            [pscustomobject]@{id=$id;intent=$group.intent;exclude=[bool]$group.exclude}
        })
    }
    if($entry.autoPublish -and -not @($entry.groups|Where-Object {-not $_.exclude}).Count){throw 'Choose at least one included Intune group before enabling automatic updates.'}
    $profile=Get-ConsoleEditorValue 'profile'
    foreach($name in @('name','publisher')){$value=Get-ConsoleEditorValue $name;if($value){$entry|Add-Member $name $value}}
    if($profile -ne '(Custom application)'){$entry|Add-Member profile $profile}
    else{
        $entry|Add-Member installation @{type=(Get-ConsoleEditorValue 'installerType');arguments=(Get-ConsoleEditorValue 'installArgs');uninstallMethod=(Get-ConsoleEditorValue 'uninstallMethod');uninstallPath=(Get-ConsoleEditorValue 'uninstallPath');uninstallArguments=(Get-ConsoleEditorValue 'uninstallArgs')}
        $entry|Add-Member detection @{type=(Get-ConsoleEditorValue 'detectionType');path=(Get-ConsoleEditorValue 'detectionPath');valueName=(Get-ConsoleEditorValue 'detectionValue');productCode=(Get-ConsoleEditorValue 'productCode');displayNamePattern=(Get-ConsoleEditorValue 'displayNamePattern')}
        $entry|Add-Member allowedDownloadHosts @((Get-ConsoleEditorValue 'downloadHosts').Split(',')|ForEach-Object {$_.Trim()}|Where-Object {$_})
        $entry|Add-Member trustedPublishers @((Get-ConsoleEditorValue 'publishers').Split(';')|ForEach-Object {$_.Trim()}|Where-Object {$_})
    }
    $type=Get-ConsoleEditorValue 'sourceType'
    $source=@{type=$type}
    switch($type){
        'profile' {if($profile -eq '(Custom application)'){throw 'Choose an update source for a custom application.'}}
        'winget' {$source['id']=Get-ConsoleEditorValue 'sourceUrl';$source['versionDiscovery']=Get-ConsoleEditorValue 'versionDiscovery';$source['installerLocale']=Get-ConsoleEditorValue 'installerLocale'}
        'github' {$source['url']=Get-ConsoleEditorValue 'sourceUrl';$source['assetPattern']=Get-ConsoleEditorValue 'assetPattern';$source['versionPattern']=Get-ConsoleEditorValue 'versionPattern'}
        {$_ -in @('json','evergreen')} {
            $source['url']=Get-ConsoleEditorValue 'sourceUrl';$source['versionField']=Get-ConsoleEditorValue 'versionField';$source['urlField']=Get-ConsoleEditorValue 'urlField';$source['hashField']=Get-ConsoleEditorValue 'hashField'
            $source['itemsPath']=Get-ConsoleEditorValue 'itemsPath'
            $selection=Get-ConsoleEditorValue 'sourceSelection'
            if($selection){$source['select']=$selection|ConvertFrom-Json}
        }
        'local' {$source['folder']=Get-ConsoleEditorValue 'sourceUrl'}
    }
    if($type -ne 'profile'){$entry|Add-Member source $source}
    foreach($field in @('catalogue','description','uninstallPrevious','fallbackSources')){
        if($script:Editor.original -and $null -ne $script:Editor.original.PSObject.Properties[$field]){$entry|Add-Member $field $script:Editor.original.$field}
    }
    if($entry.enabled){$null=Convert-UpdateApplication $entry}
    return $entry
}
function New-ConsoleAppEditor($Entry){
    $window=[Windows.Window]::new();$window.Title='Application configuration';$window.Owner=$script:Console.window
    $window.Width=[Math]::Min(740,[Windows.SystemParameters]::WorkArea.Width-32);$window.Height=[Math]::Min(820,[Windows.SystemParameters]::WorkArea.Height-32)
    $window.WindowStartupLocation='CenterOwner';$window.FontFamily='Segoe UI';$window.FontSize=13;$window.Background='#0F1722';$window.Foreground='#E6EDF5'
    $window.Resources.MergedDictionaries.Add($script:Console.window.Resources)
    $window.WindowStyle='None';$window.ResizeMode='CanResize'
    $chrome=[Windows.Shell.WindowChrome]::new();$chrome.CaptionHeight=36;$chrome.ResizeBorderThickness=6;$chrome.GlassFrameThickness=0;$chrome.UseAeroCaptionButtons=$false
    [Windows.Shell.WindowChrome]::SetWindowChrome($window,$chrome)
    $grid=[Windows.Controls.Grid]::new();$row=[Windows.Controls.RowDefinition]::new();$row.Height=36;$grid.RowDefinitions.Add($row);$row=[Windows.Controls.RowDefinition]::new();$row.Height='*';$grid.RowDefinitions.Add($row);$row=[Windows.Controls.RowDefinition]::new();$row.Height='Auto';$grid.RowDefinitions.Add($row)
    $title=[Windows.Controls.TextBlock]::new();$title.Text='Application configuration';$title.Margin='20,0';$title.VerticalAlignment='Center';$title.FontWeight='SemiBold';$grid.Children.Add($title)|Out-Null
    $editorTabs=[Windows.Controls.TabControl]::new();$editorTabs.Style=$window.FindResource('EditorTabs');$editorTabs.Margin='16,12,16,0'
    $panels=@{}
    foreach($section in @('Application','Deployment','Packaging')){
        $tab=[Windows.Controls.TabItem]::new();$tab.Style=$window.FindResource('EditorTab');$tab.Header=$section
        $scroll=[Windows.Controls.ScrollViewer]::new();$scroll.VerticalScrollBarVisibility='Auto'
        $sectionPanel=[Windows.Controls.StackPanel]::new();$sectionPanel.Margin='8,10,8,14';$scroll.Content=$sectionPanel;$tab.Content=$scroll;$panels[$section]=$sectionPanel;$editorTabs.Items.Add($tab)|Out-Null
    }
    [Windows.Controls.Grid]::SetRow($editorTabs,1);$grid.Children.Add($editorTabs)|Out-Null
    $panel=$panels.Application
    $buttons=[Windows.Controls.StackPanel]::new();$buttons.Orientation='Horizontal';$buttons.HorizontalAlignment='Right';$buttons.Margin=16;[Windows.Controls.Grid]::SetRow($buttons,2);$grid.Children.Add($buttons)|Out-Null
    $save=[Windows.Controls.Button]::new();$save.Content='Save application';$save.Padding='14,8';$buttons.Children.Add($save)|Out-Null
    $cancel=[Windows.Controls.Button]::new();$cancel.Content='Cancel';$cancel.Margin='8,0,0,0';$cancel.Padding='14,8';$cancel.IsCancel=$true;$buttons.Children.Add($cancel)|Out-Null
    $window.Content=$grid
    $script:Editor=@{window=$window;panel=$panel;fields=@{};labels=@{};tabs=$editorTabs;original=$Entry;save=$save;cancel=$cancel;groups=[Collections.ObjectModel.ObservableCollection[object]]::new()}
    $profile=Get-AppForgeProperty $Entry 'profile' '(Custom application)'
    Add-ConsoleEditorField profile 'Bundled profile or custom application' $profile (@('(Custom application)')+@($script:Console.profiles.id))
    Add-ConsoleEditorField id 'Local ID (letters, numbers, hyphens; permanent after creation)' (Get-AppForgeProperty $Entry 'id' '')
    Add-ConsoleEditorField name 'Application name (optional override for a bundled profile)' (Get-AppForgeProperty $Entry 'name' '')
    Add-ConsoleEditorField publisher 'Publisher shown in Intune (optional override for a profile)' (Get-AppForgeProperty $Entry 'publisher' '')
    Add-ConsoleEditorField context 'Installation context' (Get-AppForgeProperty $Entry 'context' 'system') @('system','user')
    Add-ConsoleEditorField intuneAppId 'Existing Intune Win32 app ID (blank for first publication)' (Get-AppForgeProperty $Entry 'intuneAppId' '')
    foreach($pair in @(@('enabled','Track this application'),@('auto','Automatically publish updates to the configured groups'))){
        $control=[Windows.Controls.CheckBox]::new();$control.Content=$pair[1];$control.Margin='0,12,0,0'
        $control.IsChecked=[bool](Get-AppForgeProperty $Entry $(if($pair[0] -eq 'auto'){'autoPublish'}else{'enabled'}) $false)
        $panel.Children.Add($control)|Out-Null;$script:Editor[$pair[0]]=$control
    }
    $source=Get-AppForgeProperty $Entry 'source' ([pscustomobject]@{})
    Add-ConsoleEditorField sourceType 'Update source (profile uses its configured source)' (Get-AppForgeProperty $source 'type' $(if($profile -ne '(Custom application)'){'profile'}else{'json'})) @('profile','winget','github','json','evergreen','local')
    $sourceUrl=Get-AppForgeProperty $source 'url' (Get-AppForgeProperty $source 'id' (Get-AppForgeProperty $source 'folder' ''))
    Add-ConsoleEditorField sourceUrl 'Source URL / WinGet ID / local folder' $sourceUrl
    Add-ConsoleEditorField assetPattern 'GitHub installer asset pattern' (Get-AppForgeProperty $source 'assetPattern' '*.msi')
    Add-ConsoleEditorField versionPattern 'GitHub version pattern (optional named version group)' (Get-AppForgeProperty $source 'versionPattern' '')
    Add-ConsoleEditorField versionDiscovery 'WinGet version discovery' (Get-AppForgeProperty $source 'versionDiscovery' 'microsoftIndex') @('microsoftIndex','')
    Add-ConsoleEditorField installerLocale 'WinGet installer language (blank for language-neutral)' (Get-AppForgeProperty $source 'installerLocale' '')
    Add-ConsoleEditorField versionField 'JSON version field' (Get-AppForgeProperty $source 'versionField' 'version')
    Add-ConsoleEditorField urlField 'JSON download URL field' (Get-AppForgeProperty $source 'urlField' 'url')
    Add-ConsoleEditorField hashField 'JSON SHA-256 field' (Get-AppForgeProperty $source 'hashField' 'sha256')
    Add-ConsoleEditorField itemsPath 'JSON installer array path (blank for root array or a single object)' (Get-AppForgeProperty $source 'itemsPath' '')
    $selection=Get-AppForgeProperty $source 'select' $null
    Add-ConsoleEditorField sourceSelection 'Exact JSON installer filters, e.g. {"Architecture":"x64","Type":"msi"}' $(if($selection){$selection|ConvertTo-Json -Compress}else{''})
    $panel=$panels.Packaging;$script:Editor.panel=$panel
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Catalogue profiles include these settings. Custom apps need silent commands, uninstall, detection and approved download/publisher rules.';$hint.TextWrapping='Wrap';$hint.Margin='0,0,0,8';$panel.Children.Add($hint)|Out-Null
    $install=Get-AppForgeProperty $Entry 'installation' ([pscustomobject]@{});$detect=Get-AppForgeProperty $Entry 'detection' ([pscustomobject]@{})
    Add-ConsoleEditorField installerType 'Installer type' (Get-AppForgeProperty $install 'type' 'msi') @('msi','exe')
    Add-ConsoleEditorField installArgs 'Silent install arguments' (Get-AppForgeProperty $install 'arguments' '/qn /norestart')
    Add-ConsoleEditorField uninstallMethod 'EXE uninstall method (registry resolves the vendor uninstaller)' (Get-AppForgeProperty $install 'uninstallMethod' 'path') @('path','registry')
    Add-ConsoleEditorField uninstallPath 'EXE uninstall path' (Get-AppForgeProperty $install 'uninstallPath' '')
    Add-ConsoleEditorField uninstallArgs 'Uninstall arguments' (Get-AppForgeProperty $install 'uninstallArguments' '/qn /norestart')
    Add-ConsoleEditorField detectionType 'Version detection' (Get-AppForgeProperty $detect 'type' 'msi') @('msi','file','registry')
    Add-ConsoleEditorField productCode 'MSI Product Code (auto to read it from the MSI)' (Get-AppForgeProperty $detect 'productCode' 'auto')
    Add-ConsoleEditorField detectionPath 'File / registry detection path' (Get-AppForgeProperty $detect 'path' '')
    Add-ConsoleEditorField detectionValue 'Registry version value name' (Get-AppForgeProperty $detect 'valueName' '')
    Add-ConsoleEditorField displayNamePattern 'Registry installed-product name pattern (anchored regex)' (Get-AppForgeProperty $detect 'displayNamePattern' '')
    Add-ConsoleEditorField downloadHosts 'Approved installer domains (comma separated)' ((Get-AppForgeProperty $Entry 'allowedDownloadHosts' @()) -join ', ')
    Add-ConsoleEditorField publishers 'Exact Authenticode publishers (semicolon separated)' ((Get-AppForgeProperty $Entry 'trustedPublishers' @()) -join '; ')
    $panel=$panels.Deployment;$script:Editor.panel=$panel
    foreach($group in (Get-AppForgeProperty $Entry 'groups' @())){
        $known=@($script:Console.groupDirectory|Where-Object id -EQ $group.id)
        $script:Editor.groups.Add([pscustomobject]@{id=$group.id;displayName=$(if($known.Count){$known[0].displayName}else{''});intent=(Get-AppForgeProperty $group 'intent' 'required');exclude=[bool](Get-AppForgeProperty $group 'exclude' $false)})
    }
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Choose groups read from Intune. Refresh the list on Connection. Required, available and uninstall are supported; there is no fixed pilot group.';$hint.TextWrapping='Wrap';$hint.Margin='0,0,0,14';$panel.Children.Add($hint)|Out-Null
    $picker=[Windows.Controls.ComboBox]::new();$picker.DisplayMemberPath='displayName';$picker.ItemsSource=@($script:Console.groupDirectory);$picker.MinHeight=40;$picker.IsEnabled=$script:Console.groupDirectory.Count -gt 0;$picker.ToolTip='Select an Intune group by name';$panel.Children.Add($picker)|Out-Null;$script:Editor.groupPicker=$picker
    if(-not $script:Console.groupDirectory.Count){$emptyHint=[Windows.Controls.TextBlock]::new();$emptyHint.Text='No groups loaded. Use Read groups in Connection, or add a group ID below.';$emptyHint.TextWrapping='Wrap';$emptyHint.Margin='0,8,0,4';$emptyHint.Foreground='#9AAEC6';$panel.Children.Add($emptyHint)|Out-Null}
    $intentPicker=[Windows.Controls.ComboBox]::new();$intentPicker.ItemsSource=@('required','available','uninstall');$intentPicker.SelectedIndex=0;$intentPicker.Margin='0,8,0,8';$panel.Children.Add($intentPicker)|Out-Null;$script:Editor.intentPicker=$intentPicker
    $addNamed=[Windows.Controls.Button]::new();$addNamed.Content='Assign selected group';$addNamed.HorizontalAlignment='Left';$panel.Children.Add($addNamed)|Out-Null;$script:Editor.addNamedGroup=$addNamed
    $addNamed.IsEnabled=$false
    $picker.Add_SelectionChanged({$script:Editor.addNamedGroup.IsEnabled=$null -ne $script:Editor.groupPicker.SelectedItem})
    $addNamed.Add_Click({Invoke-ConsoleSafe {Add-ConsoleNamedGroup $script:Editor.groupPicker.SelectedItem ([string]$script:Editor.intentPicker.SelectedItem)}})
    $label=[Windows.Controls.TextBlock]::new();$label.Text='Intune groups';$label.Margin='0,18,0,8';$label.FontWeight='SemiBold';$panel.Children.Add($label)|Out-Null
    $groupsGrid=[Windows.Controls.DataGrid]::new();$groupsGrid.AutoGenerateColumns=$false;$groupsGrid.CanUserAddRows=$false;$groupsGrid.IsReadOnly=$false;$groupsGrid.Height=190;$groupsGrid.ItemsSource=$script:Editor.groups
    $nameColumn=[Windows.Controls.DataGridTextColumn]::new();$nameColumn.Header='Group';$nameColumn.Binding=[Windows.Data.Binding]::new('displayName');$nameColumn.IsReadOnly=$true;$nameColumn.Width=150;$groupsGrid.Columns.Add($nameColumn)
    $col=[Windows.Controls.DataGridTextColumn]::new();$col.Header='Group ID';$col.Binding=[Windows.Data.Binding]::new('id');$col.Width='*';$groupsGrid.Columns.Add($col)
    $col=[Windows.Controls.DataGridComboBoxColumn]::new();$col.Header='Intent';$col.SelectedItemBinding=[Windows.Data.Binding]::new('intent');$col.ItemsSource=@('required','available','uninstall');$col.Width=110;$groupsGrid.Columns.Add($col)
    $col=[Windows.Controls.DataGridCheckBoxColumn]::new();$col.Header='Exclude';$col.Binding=[Windows.Data.Binding]::new('exclude');$col.Width=70;$groupsGrid.Columns.Add($col)
    $panel.Children.Add($groupsGrid)|Out-Null;$script:Editor.groupsGrid=$groupsGrid
    $groupButtons=[Windows.Controls.StackPanel]::new();$groupButtons.Orientation='Horizontal';$groupButtons.Margin='0,8,0,0';$panel.Children.Add($groupButtons)|Out-Null
    $add=[Windows.Controls.Button]::new();$add.Content='Add group';$add.Padding='10,6';$groupButtons.Children.Add($add)|Out-Null
    $remove=[Windows.Controls.Button]::new();$remove.Content='Remove selected group';$remove.Margin='8,0,0,0';$remove.Padding='10,6';$groupButtons.Children.Add($remove)|Out-Null
    $add.Add_Click({$script:Editor.groups.Add([pscustomobject]@{id='';displayName='';intent='required';exclude=$false})})
    $remove.IsEnabled=$false
    $groupsGrid.Add_SelectionChanged({$script:Editor.removeGroup.IsEnabled=$null -ne $script:Editor.groupsGrid.SelectedItem})
    $remove.Add_Click({if($script:Editor.groupsGrid.SelectedItem){$script:Editor.groups.Remove($script:Editor.groupsGrid.SelectedItem)|Out-Null}})
    $script:Editor.addGroup=$add;$script:Editor.removeGroup=$remove
    $script:Editor.fields.profile.Add_SelectionChanged({Update-ConsoleEditorProfile})
    $script:Editor.fields.sourceType.Add_SelectionChanged({Update-ConsoleSourceVisibility})
    $save.Add_Click({Invoke-ConsoleSafe {
        $script:Editor.groupsGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Cell,$true)|Out-Null
        $script:Editor.groupsGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Row,$true)|Out-Null
        $entry=Read-ConsoleEditorEntry
        $originalApps=$script:Console.document.apps
        if(-not $script:Editor.original -and @($originalApps|Where-Object id -EQ $entry.id).Count){throw 'This application ID already exists.'}
        $apps=@(foreach($existing in $originalApps){if($existing.id -cne $entry.id){$existing}})+@($entry)
        $script:Console.document.apps=$apps
        try{Save-ConsoleDocument}catch{$script:Console.document.apps=$originalApps;throw}
        $script:Editor.window.DialogResult=$true
    }})
    Update-ConsoleEditorProfile
    Update-ConsoleSourceVisibility
    $editorTabs.SelectedIndex=$(if($Entry){1}else{0})
    return $window
}
function Initialize-ConsoleUi([string]$Root,[string]$Config,[string]$State){
    # Give the WPF process its own taskbar identity rather than PowerShell's group.
    if(-not ('IntuneAppAutomation.TaskbarIdentity' -as [type])){Add-Type -Path (Join-Path $Root 'lib\TaskbarIdentity.cs')}
    [IntuneAppAutomation.TaskbarIdentity]::Apply()
    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml
    $xml=[IO.File]::ReadAllText((Join-Path $Root 'console\Portable.xaml'))
    $reader=[Xml.XmlReader]::Create([IO.StringReader]::new($xml))
    $parserContext=[Windows.Markup.ParserContext]::new();$parserContext.BaseUri=[uri]((Join-Path $Root 'console')+[IO.Path]::DirectorySeparatorChar)
    try{$window=[Windows.Markup.XamlReader]::Parse($xml,$parserContext)}finally{$reader.Dispose()}
    $controls=@{}
    $layout=[xml]$xml;$namespaces=[Xml.XmlNamespaceManager]::new($layout.NameTable)
    $namespaces.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml');$namespaces.AddNamespace('p','http://schemas.microsoft.com/winfx/2006/xaml/presentation')
    foreach($node in $layout.SelectNodes('//*[@x:Name and not(ancestor::p:ControlTemplate) and not(ancestor::p:DataTemplate)]',$namespaces)){
        $name=$node.GetAttribute('Name','http://schemas.microsoft.com/winfx/2006/xaml');$controls[$name]=$window.FindName($name);if(-not $controls[$name]){throw ('Missing UI control: '+$name)}
    }
    $window.Width=[Math]::Min(1120,[Windows.SystemParameters]::WorkArea.Width-32);$window.Height=[Math]::Min(760,[Windows.SystemParameters]::WorkArea.Height-32)
    $window.MinWidth=[Math]::Min(780,$window.Width);$window.MinHeight=[Math]::Min(500,$window.Height)
    $document=Read-UpdateConfiguration $Config
    $bundled=Get-AFBundledProfiles
    $readyProfiles=@(foreach($raw in $bundled){try{$profile=Convert-AFApp $raw;if((Get-AFAppSetupState $profile).readyToPrepare){$profile}}catch{}})
    $script:Console=@{window=$window;controls=$controls;root=$Root;config=$Config;state=$State;document=$document;stamp=(Get-ConsoleConfigurationStamp $Config);profiles=$readyProfiles;busy=$false;operation=$null;actionNames=@('CatalogueButton','ImportProfileButton','AddAppButton','EditAppButton','RemoveAppButton','SourceCheckButton','CheckButton','PrepareButton','PublishButton','ReconcileButton','SaveConnectionButton','ConnectionButton','GroupsButton','IntuneAppsButton','ExportTaskButton')}
    $script:Console.groupDirectory=Get-ConsoleSavedGroups $State $document.connection.tenantId
    $icon=Join-Path $Root 'assets\app.ico';if([IO.File]::Exists($icon)){$window.Icon=[Windows.Media.Imaging.BitmapFrame]::Create([uri]$icon)}
    $timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[TimeSpan]::FromMilliseconds(300);$timer.Add_Tick({Invoke-ConsoleSafe {Complete-ConsoleOperation}});$script:Console.timer=$timer
    $controls.ConfigurationLabel.Text=[IO.Path]::GetFileName($Config)
    $controls.TenantBox.Text=$document.connection.tenantId;$controls.ClientBox.Text=$document.connection.clientId
    $method=Get-AFAuthenticationMethod $document.connection;$controls.AuthenticationBox.SelectedIndex=$(if($method -eq 'secret'){1}else{0})
    $controls.ThumbprintBox.Text=[string](Get-AppForgeProperty $document.connection 'certificateThumbprint' '')
    $expiry=[DateTimeOffset]::MinValue;$expiryText=[string](Get-AppForgeProperty $document.connection 'clientSecretExpiresAt' '')
    $controls.ExpiryBox.Text=$(if([DateTimeOffset]::TryParse($expiryText,[ref]$expiry)){$expiry.ToString('yyyy-MM-dd')}else{$expiryText})
    $controls.TaskAccountBox.Text=[Security.Principal.WindowsIdentity]::GetCurrent().Name
    $controls.TaskCommandBox.Text=(Get-ConsoleWindowsArgument (Join-Path $PSHOME 'powershell.exe'))+' '+(Get-ConsoleRunArguments $Root $Config $State Publish '')
    $controls.AuthenticationBox.Add_SelectionChanged({$secret=$script:Console.controls.AuthenticationBox.SelectedIndex -eq 1;$script:Console.controls.SecretPanel.Visibility=$(if($secret){'Visible'}else{'Collapsed'});$script:Console.controls.CertificatePanel.Visibility=$(if($secret){'Collapsed'}else{'Visible'})})
    $controls.SecretPanel.Visibility=$(if($method -eq 'secret'){'Visible'}else{'Collapsed'});$controls.CertificatePanel.Visibility=$(if($method -eq 'secret'){'Collapsed'}else{'Visible'})
    $controls.TitleBar.Add_MouseLeftButtonDown({
        $node=$_.OriginalSource
        while($node -is [Windows.Media.Visual]){if($node -is [Windows.Controls.Primitives.ButtonBase]){return};$node=[Windows.Media.VisualTreeHelper]::GetParent($node)}
        if($_.ClickCount -eq 2){Switch-ConsoleWindowState}else{$script:Console.window.DragMove()}
    })
    $controls.AppSearchBox.Add_TextChanged({Update-ConsoleApplications})
    $controls.ApplicationsGrid.Add_SelectionChanged({Update-ConsoleActionState})
    $controls.ApplicationsGrid.AddHandler([Windows.Controls.Primitives.ToggleButton]::CheckedEvent,[Windows.RoutedEventHandler]{Receive-ConsoleToggle $_.OriginalSource},$true)
    $controls.ApplicationsGrid.AddHandler([Windows.Controls.Primitives.ToggleButton]::UncheckedEvent,[Windows.RoutedEventHandler]{Receive-ConsoleToggle $_.OriginalSource},$true)
    $controls.ApplicationsGrid.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent,[Windows.RoutedEventHandler]{Receive-ConsoleToggle $_.Source},$true)
    $controls.MinimizeButton.Add_Click({$script:Console.window.WindowState='Minimized'})
    $controls.MaximizeButton.Add_Click({Switch-ConsoleWindowState})
    $controls.CloseButton.Add_Click({$script:Console.window.Close()})
    $window.Add_Closing({if($script:Console.busy){$_.Cancel=$true;$script:Console.controls.StatusText.Text='Wait for the current operation before closing.'}})
    $controls.AddAppButton.Add_Click({Invoke-ConsoleSafe {$dialog=New-ConsoleAppEditor $null;$dialog.ShowDialog()|Out-Null}})
    $controls.CatalogueButton.Add_Click({Invoke-ConsoleSafe {$dialog=New-ConsoleCatalogueWindow;$dialog.ShowDialog()|Out-Null}})
    $controls.ImportProfileButton.Add_Click({Invoke-ConsoleSafe {Import-ConsoleProfileFile (Select-ConsoleProfileFile)}})
    $controls.EditAppButton.Add_Click({Invoke-ConsoleSafe {$dialog=New-ConsoleAppEditor (Get-ConsoleSelectedEntry);$dialog.ShowDialog()|Out-Null}})
    $controls.RemoveAppButton.Add_Click({Invoke-ConsoleSafe {
        $entry=Get-ConsoleSelectedEntry
        if(Confirm-ConsoleRemoval $entry){$previous=$script:Console.document.apps;$script:Console.document.apps=@($previous|Where-Object id -CNE $entry.id);try{Save-ConsoleDocument}catch{$script:Console.document.apps=$previous;throw}}
    }})
    $controls.SourceCheckButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleOperation Check -SourceOnly}})
    $controls.CheckButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Check}})
    $controls.PrepareButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Prepare}})
    $controls.PublishButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Publish}})
    $controls.ReconcileButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Reconcile}})
    $controls.SaveConnectionButton.Add_Click({Invoke-ConsoleSafe {Save-ConsoleConnection}})
    $controls.ConnectionButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Connection}})
    $controls.GroupsButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Groups}})
    $controls.IntuneAppsButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Apps}})
    $controls.CopyDirectoryIdButton.Add_Click({Invoke-ConsoleSafe {if(-not $script:Console.controls.DirectoryGrid.SelectedItem){throw 'Select a group or application first.'};[Windows.Clipboard]::SetText([string]$script:Console.controls.DirectoryGrid.SelectedItem.id);$script:Console.controls.StatusText.Text='Selected ID copied.'}})
    $controls.DirectoryGrid.Add_SelectionChanged({Update-ConsoleActionState})
    $controls.RefreshResultsButton.Add_Click({Invoke-ConsoleSafe {Update-ConsoleResults;Update-ConsoleApplications;$script:Console.controls.StatusText.Text='Activity and application versions refreshed.'}})
    $controls.ResultsGrid.Add_SelectionChanged({if($script:Console.controls.ResultsGrid.SelectedItem){$script:Console.controls.OperationOutput.Text=$script:Console.controls.ResultsGrid.SelectedItem.detail}})
    $controls.OpenLogsButton.Add_Click({Invoke-ConsoleSafe {$folder=Join-Path $script:Console.state 'logs';$null=New-Item -ItemType Directory -Path $folder -Force;Open-ConsoleLogs $folder}})
    $controls.CopyCommandButton.Add_Click({Invoke-ConsoleSafe {[Windows.Clipboard]::SetText($script:Console.controls.TaskCommandBox.Text);$script:Console.controls.StatusText.Text='Run command copied.'}})
    $controls.ExportTaskButton.Add_Click({Invoke-ConsoleSafe {
        $hours=0;if(-not [int]::TryParse($script:Console.controls.TaskIntervalBox.Text,[ref]$hours)){throw 'Enter a whole number of hours.'}
        $xml=Get-ConsoleTaskXml $script:Console.root $script:Console.config $script:Console.state $script:Console.controls.TaskAccountBox.Text $hours
        $path=Select-ConsoleTaskPath
        if($path){[IO.File]::WriteAllText($path,$xml,[Text.Encoding]::Unicode);$script:Console.controls.StatusText.Text='Task exported. Import it in Task Scheduler and enter the task account password.'}
    }})
    Update-ConsoleApplications;Update-ConsoleResults
    return $window
}
function Switch-ConsoleWindowState {
    $window=$script:Console.window
    if($window.WindowState -eq 'Maximized'){$window.WindowState='Normal'}else{$window.MaxHeight=[Windows.SystemParameters]::WorkArea.Height;$window.WindowState='Maximized'}
}
