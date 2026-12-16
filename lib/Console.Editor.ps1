# Advanced settings editor. DraftMode returns a value without saving any file.
function Add-ConsoleEditorField([string]$Name,[string]$Label,[string]$Value='', [string[]]$Options=@()){
    $labelControl=[Windows.Controls.TextBlock]::new();$labelControl.Text=$Label;$labelControl.Margin='0,8,0,4'
    if($Name -in @('cleanupEnabled','intuneCleanupEnabled','uxEnabled')){
        $control=[Windows.Controls.CheckBox]::new();$control.Content=$Label;$control.IsChecked=($Value -eq 'true');$control.Margin='0,16,0,8'
        $script:Editor.panel.Children.Add($control)|Out-Null;$script:Editor.fields[$Name]=$control;$script:Editor.labels[$Name]=$labelControl
        return
    }
    $script:Editor.panel.Children.Add($labelControl)|Out-Null
    if($Options.Count){
        $control=[Windows.Controls.ComboBox]::new();$control.ItemsSource=$Options;$control.SelectedItem=$Value
        if($Name -eq 'sourceType'){
            $control.ItemsSource=@($Options|Where-Object {$_ -ne 'evergreen'}|ForEach-Object {Get-CatalogueSourceLabel $_})
            $control.SelectedItem=Get-CatalogueSourceLabel $Value
        }
        if($control.SelectedIndex -lt 0){$control.SelectedIndex=0}
        $choiceLabels=(Get-ConsoleEditorChoiceLabels)[$Name]
        if($choiceLabels){$control.ItemTemplate=New-ConsoleChoiceTemplate $choiceLabels}
    }else{$control=[Windows.Controls.TextBox]::new();$control.Text=$Value}
    $control.Padding='12,8';$control.MinHeight=40
    $script:Editor.panel.Children.Add($control)|Out-Null;$script:Editor.fields[$Name]=$control
    $script:Editor.labels[$Name]=$labelControl
}
# Display labels for stored Graph values; the stored values never change.
function Get-ConsoleIntentChoices {@([pscustomobject]@{value='required';label='Required (installs automatically)'},[pscustomobject]@{value='available';label='Available (Company Portal)'},[pscustomobject]@{value='uninstall';label='Uninstall'})}
function Get-ConsoleNotificationChoices {[ordered]@{showAll='Show all notifications';showReboot='Show only restart notifications';hideAll='Hide all notifications'}}
# Plain labels for stored option values. Items stay raw strings, so stored values,
# SelectedItem comparisons and saved files do not change; only the displayed text does.
function Get-ConsoleEditorChoiceLabels {@{
    context=@{system='All users (SYSTEM)';user='Signed-in user'}
    versionDiscovery=@{microsoftIndex='Microsoft WinGet index (recommended)';''='Read the manifest folder on GitHub'}
    installerType=@{''='Automatic (from the source)';msi='MSI installer';exe='EXE installer'}
    installerFamily=@{''='Not set';msi='MSI';wix='WiX (MSI)';inno='Inno Setup';nullsoft='Nullsoft (NSIS)';burn='WiX Burn bundle';exe='Other EXE'}
    installArgsMode=@{fixed='My own arguments';manifest='Use the WinGet manifest arguments'}
    uninstallMethod=@{path='Run an uninstaller file';registry='Find by name in installed programs';registered='Use the app''s Windows uninstall entry'}
    uninstallArgsMode=@{family='Default for the installer type';fixed='My own arguments'}
    detectionType=@{''='Not set';msi='MSI product code';file='File version';registry='Registry value';registered='Windows uninstall entry'}
    identitySource=@{fixed='My own values';manifest='From the WinGet manifest'}
    signaturePolicy=@{exactPublishers='Signed by the listed publishers';wingetSigned='WinGet verification rules'}
    detectionOutput=@{script='Detection script (recommended)';native='Intune file rule'}
    restartBehavior=@{basedOnReturnCode='Based on the installer result';allow='Allow a restart';force='Force a restart';suppress='No restart'}
    uninstallPrevious=@{false='No';true='Yes'}
    updateOnly=@{false='No';true='Yes'}
}}
function New-ConsoleChoiceTemplate([hashtable]$Labels){
    $triggers=foreach($key in $Labels.Keys){'<DataTrigger Binding="{Binding}" Value="'+[Security.SecurityElement]::Escape([string]$key)+'"><Setter Property="Text" Value="'+[Security.SecurityElement]::Escape([string]$Labels[$key])+'"/></DataTrigger>'}
    $xaml='<DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><TextBlock><TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Text" Value="{Binding}"/><Style.Triggers>'+($triggers -join '')+'</Style.Triggers></Style></TextBlock.Style></TextBlock></DataTemplate>'
    return [Windows.Markup.XamlReader]::Parse($xaml)
}
function Get-ConsoleEditorValue([string]$Name){
    $control=$script:Editor.fields[$Name]
    if($control -is [Windows.Controls.CheckBox]){return ([string][bool]$control.IsChecked).ToLowerInvariant()}
    if($control -is [Windows.Controls.ComboBox]){
        if($Name -eq 'sourceType'){switch([string]$control.SelectedItem){'WinGet'{return 'winget'};'GitHub'{return 'github'};'Vendor source'{return 'json'};'Local folder'{return 'local'}}}
        return [string]$control.SelectedItem
    }
    return $control.Text.Trim()
}
function Sync-ConsoleEditorManagement {
    if(-not $script:Editor.management -or $script:Editor.syncingManagement){return}
    $mode=if(-not [bool]$script:Editor.enabled.IsChecked){'Paused'}elseif([bool]$script:Editor.auto.IsChecked){'Automatic'}else{'Check only'}
    $script:Editor.syncingManagement=$true
    try{$script:Editor.management.SelectedItem=$mode}finally{$script:Editor.syncingManagement=$false}
}
function Update-ConsoleEditorProfile {
    $script:Editor.fields['id'].IsReadOnly=($null -ne $script:Editor.original)
}
function Update-ConsoleEditorCompleteness {
    try{
        $script:Editor.dependenciesGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Cell,$true)|Out-Null
        $script:Editor.dependenciesGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Row,$true)|Out-Null
        $entry=Read-ConsoleEditorEntry
        $missing=Get-CatalogueMissingSettings $entry
        $script:Editor.validation.Text=$(if($missing.Count){$missing -join ' | '}else{'Complete settings. Detection uses the real installed application, not an automation marker.'})
        $script:Editor.save.IsEnabled=$true
    }catch{$script:Editor.validation.Text=$_.Exception.Message;$script:Editor.save.IsEnabled=$script:Editor.catalogueMode -and (Get-ConsoleEditorValue 'id') -match '^[A-Za-z0-9_-]{1,80}$'}
}
function Set-ConsoleOptionalEditorSetting($Entry,[string]$Name,$Value,[bool]$IsDefault){
    # Preserve omitted/default settings on an unchanged profile. Saving the editor
    # must not create a different safety contract just by adding false or [].
    $original=$null
    if($script:Editor.original){$original=$script:Editor.original.PSObject.Properties[$Name]}
    if(-not $IsDefault -or $original){
        if($IsDefault -and $original -and $null -eq $original.Value){$Value=$null}
        $Entry|Add-Member $Name $Value -Force
    }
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
    if(-not $script:Editor.draftMode -and $entry.autoPublish -and -not @($entry.groups|Where-Object {-not $_.exclude}).Count){throw 'Choose at least one included Intune group before enabling automatic updates.'}
    $profile='(Custom application)'
    foreach($name in @('name','publisher')){$value=Get-ConsoleEditorValue $name;if($value){$entry|Add-Member $name $value}}
    if($profile -ne '(Custom application)'){$entry|Add-Member profile $profile}
    else{
        $entry|Add-Member installation @{type=(Get-ConsoleEditorValue 'installerType');family=(Get-ConsoleEditorValue 'installerFamily');argumentsMode=(Get-ConsoleEditorValue 'installArgsMode');arguments=(Get-ConsoleEditorValue 'installArgs');uninstallMethod=(Get-ConsoleEditorValue 'uninstallMethod');uninstallPath=(Get-ConsoleEditorValue 'uninstallPath');uninstallArguments=(Get-ConsoleEditorValue 'uninstallArgs');uninstallArgumentsMode=(Get-ConsoleEditorValue 'uninstallArgsMode')}
        $entry|Add-Member detection @{type=(Get-ConsoleEditorValue 'detectionType');path=(Get-ConsoleEditorValue 'detectionPath');valueName=(Get-ConsoleEditorValue 'detectionValue');productCode=(Get-ConsoleEditorValue 'productCode');displayNamePattern=(Get-ConsoleEditorValue 'displayNamePattern')}
        if($entry.detection.type -eq 'registered'){
            $entry.detection['keyNames']=@((Get-ConsoleEditorValue 'registeredKeys').Split(';')|ForEach-Object {$_.Trim()}|Where-Object {$_})
            $entry.detection['displayName']=Get-ConsoleEditorValue 'registeredName'
            $entry.detection['publisher']=Get-ConsoleEditorValue 'registeredPublisher'
            $entry.detection['identitySource']=Get-ConsoleEditorValue 'identitySource'
            if(-not $entry.detection.valueName){$entry.detection.valueName='DisplayVersion'}
        }
        $entry|Add-Member signaturePolicy (Get-ConsoleEditorValue 'signaturePolicy')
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
            foreach($pair in @(@('downloadTemplate','urlField'),@('checksumTemplate','hashField'))){
                $template=Get-ConsoleEditorValue $pair[0]
                if($template){$source[$pair[0]]=$template;$source[$pair[1]]=''}
            }
            $source['itemsPath']=Get-ConsoleEditorValue 'itemsPath'
            $selection=Get-ConsoleEditorValue 'sourceSelection'
            if($selection){$source['select']=$selection|ConvertFrom-Json}
        }
        'local' {$source['folder']=Get-ConsoleEditorValue 'sourceUrl';$source['manifest']=Get-ConsoleEditorValue 'localManifest'}
    }
    if($type -ne 'profile'){$entry|Add-Member source $source}
    foreach($field in @('catalogue','description','fallbackSources')){
            if($script:Editor.original -and $null -ne $script:Editor.original.PSObject.Properties[$field]){$entry|Add-Member $field (Copy-CatalogueObject $script:Editor.original.$field)}
    }
    foreach($field in @('architecture','iconPath','restartBehavior')){$entry|Add-Member $field (Get-ConsoleEditorValue $field) -Force}
    $entry|Add-Member minimumOS ((Get-ConsoleEditorValue 'minimumOS') -replace '^Windows (10|11) (.+)$','v$1_$2') -Force
    $entry|Add-Member uninstallPrevious ((Get-ConsoleEditorValue 'uninstallPrevious') -eq 'true') -Force
    $updateOnly=(Get-ConsoleEditorValue 'updateOnly') -eq 'true'
    Set-ConsoleOptionalEditorSetting $entry 'updateOnly' $updateOnly (-not $updateOnly)
    $deferred=@(([string](Get-ConsoleEditorValue 'deferIfRunning')).Split(',')|ForEach-Object {$_.Trim()}|Where-Object {$_})
    Set-ConsoleOptionalEditorSetting $entry 'deferIfRunning' $deferred ($deferred.Count -eq 0)
    $ux=Read-ConsoleUserExperienceSettings
    if($ux.enabled -and $ux.policy.mode -cne 'perform' -and -not $deferred.Count){throw 'User dialogs only appear when a listed program is running. Add at least one program to close, such as notepad++.exe, or choose perform.'}
    Set-ConsoleUserExperienceSettings $entry $ux
    $dependencies=Read-ConsoleDependencies
    Set-ConsoleOptionalEditorSetting $entry 'dependencies' $dependencies ($dependencies.Count -eq 0)
    $keep=0;$age=0
    if(-not [int]::TryParse((Get-ConsoleEditorValue 'keepVersions'),[ref]$keep) -or -not [int]::TryParse((Get-ConsoleEditorValue 'minimumAgeDays'),[ref]$age)){throw 'Cleanup retention and age must be whole numbers.'}
    $entry|Add-Member cleanup @{enabled=((Get-ConsoleEditorValue 'cleanupEnabled') -eq 'true');keepVersions=$keep;minimumAgeDays=$age} -Force
    $intuneKeep=0
    if(-not [int]::TryParse((Get-ConsoleEditorValue 'intuneKeepVersions'),[ref]$intuneKeep)){throw 'Intune retention must be a whole number.'}
    $entry|Add-Member intuneRetention @{enabled=((Get-ConsoleEditorValue 'intuneCleanupEnabled') -eq 'true');keepVersions=$intuneKeep} -Force
    $label=Get-ConsoleEditorValue 'assignmentNotifications';$notice=Get-ConsoleNotificationChoices
    $assignmentOptions=[ordered]@{notifications=[string](@($notice.Keys|Where-Object {$notice[$_] -eq $label})|Select-Object -First 1)}
    foreach($pair in @(@('assignmentDeadlineDays','deadlineDays'),@('assignmentRestartGrace','restartGraceMinutes'))){
        $text=([string](Get-ConsoleEditorValue $pair[0])).Trim();$number=0
        if($text){if(-not [int]::TryParse($text,[ref]$number)){throw 'Deadline and restart grace period must be whole numbers.'};$assignmentOptions[$pair[1]]=$number}
    }
    $assignmentOptions=[pscustomobject]$assignmentOptions
    $null=Get-AFAssignmentSettings $assignmentOptions
    $entry|Add-Member assignmentSettings $assignmentOptions -Force
    $null=Get-AFAppOptions $entry
    $entry|Add-Member detectionOutput (Get-ConsoleEditorValue 'detectionOutput') -Force
    Read-ConsoleComplexPackaging $entry
    $entry=Merge-ConsoleEditorDraft $script:Editor.original $entry
    if($script:Editor.draftMode){
        $metadata=Get-AppForgeProperty $entry 'catalogue' ([pscustomobject]@{})
        $metadata|Add-Member trustReviewRequired (-not [bool]$script:Editor.trustApproved.IsChecked) -Force
        $entry|Add-Member catalogue $metadata -Force
        return $entry
    }
    if($script:Editor.catalogueMode){
        $metadata=Get-AppForgeProperty $entry 'catalogue' ([pscustomobject]@{})
        $metadata|Add-Member trustReviewRequired (-not [bool]$script:Editor.trustApproved.IsChecked) -Force
        $metadata|Add-Member userModified $true -Force
        $entry|Add-Member catalogue $metadata -Force
        return Convert-CatalogueProfile $entry
    }
    $missing=Get-CatalogueMissingSettings $entry
    if($entry.enabled -and $missing.Count){throw ($missing -join '; ')}
    if($entry.enabled){$null=Convert-UpdateApplication $entry}
    return $entry
}
function New-ConsoleAppEditor($Entry,[switch]$CatalogueMode,[switch]$DraftMode){
    if($Entry){$Entry=Convert-LegacyDeploymentEntry $Entry}
    $window=[Windows.Window]::new();$window.Title='Application configuration';$window.Owner=$script:Console.window;$window.Icon=$script:Console.window.Icon;$window.ShowInTaskbar=$false
    $window.Width=[Math]::Min(740,[Windows.SystemParameters]::WorkArea.Width-32);$window.Height=[Math]::Min(820,[Windows.SystemParameters]::WorkArea.Height-32)
    $window.WindowStartupLocation='CenterOwner';$window.FontFamily='Segoe UI';$window.FontSize=13;$window.SetResourceReference([Windows.Controls.Control]::BackgroundProperty,'UiCanvas');$window.SetResourceReference([Windows.Controls.Control]::ForegroundProperty,'UiText')
    $window.Resources.MergedDictionaries.Add($script:Console.window.Resources)
    $window.WindowStyle='None';$window.ResizeMode='CanResize'
    $chrome=[Windows.Shell.WindowChrome]::new();$chrome.CaptionHeight=36;$chrome.ResizeBorderThickness=6;$chrome.GlassFrameThickness=0;$chrome.UseAeroCaptionButtons=$false
    [Windows.Shell.WindowChrome]::SetWindowChrome($window,$chrome)
    $grid=[Windows.Controls.Grid]::new();$row=[Windows.Controls.RowDefinition]::new();$row.Height=36;$grid.RowDefinitions.Add($row);$row=[Windows.Controls.RowDefinition]::new();$row.Height='*';$grid.RowDefinitions.Add($row);$row=[Windows.Controls.RowDefinition]::new();$row.Height='Auto';$grid.RowDefinitions.Add($row)
    $title=[Windows.Controls.TextBlock]::new();$title.Text='Application configuration';$title.Margin='20,0';$title.VerticalAlignment='Center';$title.FontWeight='SemiBold';$grid.Children.Add($title)|Out-Null
    $editorTabs=[Windows.Controls.TabControl]::new();$editorTabs.Style=$window.FindResource('EditorTabs');$editorTabs.Margin='16,12,16,0'
    $panels=@{}
    foreach($section in @('Application','Deployment','Packaging','Advanced','UserExperience','Cleanup')){
        $tab=[Windows.Controls.TabItem]::new();$tab.Style=$window.FindResource('EditorTab');$tab.Header=if($section -eq 'UserExperience'){'User experience'}else{$section}
        $scroll=[Windows.Controls.ScrollViewer]::new();$scroll.VerticalScrollBarVisibility='Auto'
        $sectionPanel=[Windows.Controls.StackPanel]::new();$sectionPanel.Margin='8,10,8,14';$scroll.Content=$sectionPanel;$tab.Content=$scroll;$panels[$section]=$sectionPanel;$editorTabs.Items.Add($tab)|Out-Null
    }
    [Windows.Controls.Grid]::SetRow($editorTabs,1);$grid.Children.Add($editorTabs)|Out-Null
    $panel=$panels.Application
    $buttons=[Windows.Controls.StackPanel]::new();$buttons.Orientation='Horizontal';$buttons.HorizontalAlignment='Right';$buttons.Margin=16;[Windows.Controls.Grid]::SetRow($buttons,2);$grid.Children.Add($buttons)|Out-Null
    $save=[Windows.Controls.Button]::new();$save.Content='Save application';$save.Padding='14,8';$buttons.Children.Add($save)|Out-Null
    $cancel=[Windows.Controls.Button]::new();$cancel.Content='Cancel';$cancel.Margin='8,0,0,0';$cancel.Padding='14,8';$cancel.IsCancel=$true;$buttons.Children.Add($cancel)|Out-Null
    $cancel.Add_Click({$script:Editor.window.DialogResult=$false})
    $window.Content=$grid
    $script:Editor=@{window=$window;panel=$panel;fields=@{};labels=@{};tabs=$editorTabs;original=$Entry;save=$save;cancel=$cancel;catalogueMode=[bool]$CatalogueMode;draftMode=[bool]$DraftMode;result=$null;management=$null;syncingManagement=$false;groups=[Collections.ObjectModel.ObservableCollection[object]]::new()}
    $close=[Windows.Controls.Button]::new();$close.Style=$window.FindResource('IconButton');$close.Content=[char]0x2715;$close.Width=40;$close.HorizontalAlignment='Right';$close.IsCancel=$true
    [Windows.Shell.WindowChrome]::SetIsHitTestVisibleInChrome($close,$true);$grid.Children.Add($close)|Out-Null
    $close.Add_Click({$script:Editor.window.DialogResult=$false})
    $profile='(Custom application)'
    $validation=[Windows.Controls.TextBlock]::new();$validation.TextWrapping='Wrap';$validation.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiText');$validation.Margin='0,0,0,12';$panel.Children.Add($validation)|Out-Null;$script:Editor.validation=$validation
    # A new custom app needs its ID up front; otherwise identifiers are rarely touched and sit in an expander.
    if(-not $Entry){Add-ConsoleEditorField id 'Local ID (letters, numbers, hyphens; permanent after creation)' ''}
    Add-ConsoleEditorField name 'Application name' (Get-AppForgeProperty $Entry 'name' '')
    Add-ConsoleEditorField publisher 'Publisher shown in Intune' (Get-AppForgeProperty $Entry 'publisher' '')
    Add-ConsoleEditorField context 'Install for' (Get-AppForgeProperty $Entry 'context' 'system') @('system','user')
    # One Management choice, same words as the home grid. The hidden checkboxes keep
    # the stored enabled/autoPublish fields exactly as before.
    foreach($pair in @(@('enabled','Track this application'),@('auto','Automatically publish updates to the configured groups'))){
        $control=[Windows.Controls.CheckBox]::new();$control.Content=$pair[1]
        $control.IsChecked=[bool](Get-AppForgeProperty $Entry $(if($pair[0] -eq 'auto'){'autoPublish'}else{'enabled'}) $false)
        $script:Editor[$pair[0]]=$control
    }
    $managementLabel=[Windows.Controls.TextBlock]::new();$managementLabel.Text='Management';$managementLabel.Margin='0,8,0,4';$panel.Children.Add($managementLabel)|Out-Null
    $management=[Windows.Controls.ComboBox]::new();$management.ItemsSource=@('Automatic','Check only','Paused');$management.Padding='12,8';$management.MinHeight=40;$panel.Children.Add($management)|Out-Null
    $managementHint=[Windows.Controls.TextBlock]::new();$managementHint.Text='Automatic publishes new versions to the groups in Deployment. Check only finds new versions; you publish them. Paused ignores this app.';$managementHint.TextWrapping='Wrap';$managementHint.Margin='0,6,0,4';$managementHint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$panel.Children.Add($managementHint)|Out-Null
    $script:Editor.management=$management;$script:Editor.managementLabel=$managementLabel;$script:Editor.managementHint=$managementHint
    Sync-ConsoleEditorManagement
    $management.Add_SelectionChanged({
        if($script:Editor.syncingManagement){return}
        $mode=[string]$script:Editor.management.SelectedItem
        $script:Editor.syncingManagement=$true
        try{
            $script:Editor.enabled.IsChecked=($mode -ne 'Paused')
            if($mode -ne 'Paused'){$script:Editor.auto.IsChecked=($mode -eq 'Automatic')}
        }finally{$script:Editor.syncingManagement=$false}
    })
    foreach($toggle in @($script:Editor.enabled,$script:Editor.auto)){$toggle.Add_Checked({Sync-ConsoleEditorManagement});$toggle.Add_Unchecked({Sync-ConsoleEditorManagement})}
    $source=Get-AppForgeProperty $Entry 'source' ([pscustomobject]@{})
    Add-ConsoleEditorField sourceType 'Update source' (Get-AppForgeProperty $source 'type' 'json') @('winget','github','json','evergreen','local')
    $sourceUrl=Get-AppForgeProperty $source 'url' (Get-AppForgeProperty $source 'id' (Get-AppForgeProperty $source 'folder' ''))
    Add-ConsoleEditorField sourceUrl 'Source URL / WinGet ID / local folder' $sourceUrl
    Add-ConsoleEditorField assetPattern 'GitHub installer asset pattern' (Get-AppForgeProperty $source 'assetPattern' '*.msi')
    Add-ConsoleEditorField versionPattern 'GitHub version pattern (optional named version group)' (Get-AppForgeProperty $source 'versionPattern' '')
    Add-ConsoleEditorField versionDiscovery 'WinGet version discovery' (Get-AppForgeProperty $source 'versionDiscovery' 'microsoftIndex') @('microsoftIndex','')
    Add-ConsoleEditorField installerLocale 'WinGet installer language (blank for language-neutral)' (Get-AppForgeProperty $source 'installerLocale' '')
    Add-ConsoleEditorField localManifest 'Local / SMB update manifest filename' (Get-AppForgeProperty $source 'manifest' 'latest.json')
    Add-ConsoleEditorField versionField 'JSON version field' (Get-AppForgeProperty $source 'versionField' 'version')
    Add-ConsoleEditorField urlField 'JSON download URL field (blank when using a template)' (Get-AppForgeProperty $source 'urlField' $(if(Get-AppForgeProperty $source 'downloadTemplate' ''){''}else{'url'}))
    Add-ConsoleEditorField downloadTemplate 'Download URL template (optional; use {version})' (Get-AppForgeProperty $source 'downloadTemplate' '')
    Add-ConsoleEditorField hashField 'JSON SHA-256 field (blank when using a checksum template)' (Get-AppForgeProperty $source 'hashField' $(if(Get-AppForgeProperty $source 'checksumTemplate' ''){''}else{'sha256'}))
    Add-ConsoleEditorField checksumTemplate 'Checksum-file URL template (optional; use {version})' (Get-AppForgeProperty $source 'checksumTemplate' '')
    Add-ConsoleEditorField itemsPath 'JSON installer array path (blank for root array or a single object)' (Get-AppForgeProperty $source 'itemsPath' '')
    $selection=Get-AppForgeProperty $source 'select' $null
    Add-ConsoleEditorField sourceSelection 'Exact JSON installer filters, e.g. {"Architecture":"x64","Type":"msi"}' $(if($selection){$selection|ConvertTo-Json -Compress}else{''})
    $identifiers=[Windows.Controls.Expander]::new();$identifiers.Header='Advanced identifiers';$identifiers.Margin='0,16,0,0';$identifiers.IsExpanded=$false
    $identifierPanel=[Windows.Controls.StackPanel]::new();$identifierPanel.Margin='0,4,0,0';$identifiers.Content=$identifierPanel;$panels.Application.Children.Add($identifiers)|Out-Null
    $script:Editor.panel=$identifierPanel;$script:Editor.identifiers=$identifiers
    if($Entry){Add-ConsoleEditorField id 'Local ID (letters, numbers, hyphens; permanent after creation)' (Get-AppForgeProperty $Entry 'id' '')}
    Add-ConsoleEditorField intuneAppId 'Existing Intune Win32 app ID (blank for first publication)' (Get-AppForgeProperty $Entry 'intuneAppId' '')
    $panel=$panels.Packaging;$script:Editor.panel=$panel
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Apps from the catalogue are already set up here. Only custom apps need you to fill these in.';$hint.TextWrapping='Wrap';$hint.Margin='0,0,0,8';$panel.Children.Add($hint)|Out-Null
    Add-ConsoleComplexEditorFields $Entry
    $install=Get-AppForgeProperty $Entry 'installation' ([pscustomobject]@{});$detect=Get-AppForgeProperty $Entry 'detection' ([pscustomobject]@{})
    Add-ConsoleEditorField installerType 'Installer type' (Get-AppForgeProperty $install 'type' $(if($Entry){''}else{'msi'})) @('','msi','exe')
    Add-ConsoleEditorField installerFamily 'Installer technology (used to spot format changes)' (Get-AppForgeProperty $install 'family' '') @('','msi','wix','inno','nullsoft','burn','exe')
    Add-ConsoleEditorField installArgsMode 'Where install arguments come from' (Get-AppForgeProperty $install 'argumentsMode' 'fixed') @('fixed','manifest')
    Add-ConsoleEditorField installArgs 'Silent install arguments' (Get-AppForgeProperty $install 'arguments' $(if($Entry){''}else{'/qn /norestart'}))
    Add-ConsoleEditorField uninstallMethod 'How to uninstall' (Get-AppForgeProperty $install 'uninstallMethod' 'path') @('path','registry','registered')
    Add-ConsoleEditorField uninstallArgsMode 'Where uninstall arguments come from' (Get-AppForgeProperty $install 'uninstallArgumentsMode' 'family') @('family','fixed')
    Add-ConsoleEditorField uninstallPath 'EXE uninstall path' (Get-AppForgeProperty $install 'uninstallPath' '')
    Add-ConsoleEditorField uninstallArgs 'Uninstall arguments' (Get-AppForgeProperty $install 'uninstallArguments' $(if($Entry){''}else{'/qn /norestart'}))
    Add-ConsoleEditorField detectionType 'How Intune detects the installed version' (Get-AppForgeProperty $detect 'type' $(if($Entry){''}else{'msi'})) @('','msi','file','registry','registered')
    Add-ConsoleEditorField registeredKeys 'Exact vendor Uninstall registry key names (semicolon separated)' ((Get-AppForgeProperty $detect 'keyNames' @()) -join '; ')
    Add-ConsoleEditorField registeredName 'Exact registered application name (optional when keys are present)' (Get-AppForgeProperty $detect 'displayName' '')
    Add-ConsoleEditorField registeredPublisher 'Registered publisher filter (optional)' (Get-AppForgeProperty $detect 'publisher' '')
    Add-ConsoleEditorField identitySource 'Where the uninstall entry details come from' (Get-AppForgeProperty $detect 'identitySource' 'fixed') @('fixed','manifest')
    Add-ConsoleEditorField productCode 'MSI Product Code (auto to read it from the MSI)' (Get-AppForgeProperty $detect 'productCode' $(if($Entry){''}else{'auto'}))
    Add-ConsoleEditorField detectionPath 'File / registry detection path' (Get-AppForgeProperty $detect 'path' '')
    Add-ConsoleEditorField detectionValue 'Registry version value name' (Get-AppForgeProperty $detect 'valueName' '')
    Add-ConsoleEditorField displayNamePattern 'Registry installed-product name pattern (anchored regex)' (Get-AppForgeProperty $detect 'displayNamePattern' '')
    Add-ConsoleEditorField downloadHosts 'Approved installer domains (comma separated)' ((Get-AppForgeProperty $Entry 'allowedDownloadHosts' @()) -join ', ')
    Add-ConsoleEditorField publishers 'Exact Authenticode publishers (semicolon separated)' ((Get-AppForgeProperty $Entry 'trustedPublishers' @()) -join '; ')
    Add-ConsoleEditorField signaturePolicy 'Installer verification (listed signers are always required)' (Get-AppForgeProperty $Entry 'signaturePolicy' 'exactPublishers') @('exactPublishers','wingetSigned')
    Add-ConsoleEditorField detectionOutput 'Intune detection rule' (Get-AppForgeProperty $Entry 'detectionOutput' 'script') @('script','native')
    $trust=[Windows.Controls.CheckBox]::new();$trust.Content='I approve the listed download domains and publisher names';$trust.Margin='0,12,0,0';$trust.IsChecked=-not [bool](Get-AppForgeProperty (Get-AppForgeProperty $Entry 'catalogue' $null) 'trustReviewRequired' $false);$panel.Children.Add($trust)|Out-Null;$script:Editor.trustApproved=$trust
    if(-not $Entry){$trust.IsChecked=$false}
    if(-not $CatalogueMode -and -not $DraftMode){$trust.Visibility='Collapsed'}
    $panel=$panels.Deployment;$script:Editor.panel=$panel
    $script:Editor.panel=$panels.Advanced
    Add-ConsoleEditorField architecture 'Installer architecture (must match your source and detection paths)' (Get-AppForgeProperty $Entry 'architecture' 'x64') @('x64','x86','arm64')
    $osLabel=([string](Get-AppForgeProperty $Entry 'minimumOS' 'v10_21H1')) -replace '^v(10|11)_(.+)$','Windows $1 $2'
    Add-ConsoleEditorField minimumOS 'Minimum Windows version' $osLabel @('Windows 10 1809','Windows 10 1903','Windows 10 1909','Windows 10 2004','Windows 10 20H2','Windows 10 21H1','Windows 10 21H2','Windows 10 22H2','Windows 11 21H2','Windows 11 22H2','Windows 11 23H2','Windows 11 24H2')
    Add-ConsoleEditorField restartBehavior 'Restart behaviour' (Get-AppForgeProperty $Entry 'restartBehavior' 'basedOnReturnCode') @('basedOnReturnCode','allow','force','suppress')
    Add-ConsoleEditorField uninstallPrevious 'Uninstall the superseded version before installing the update' ([string][bool](Get-AppForgeProperty $Entry 'uninstallPrevious' $false)).ToLowerInvariant() @('false','true')
    Add-ConsoleEditorField updateOnly 'Update only: install only on devices that already have this application' ([string][bool](Get-AppForgeProperty $Entry 'updateOnly' $false)).ToLowerInvariant() @('false','true')
    Add-ConsoleEditorField iconPath 'Application icon: local PNG/JPEG path (optional)' (Get-AppForgeProperty $Entry 'iconPath' '')
    $browse=[Windows.Controls.Button]::new();$browse.Content='Choose icon';$browse.HorizontalAlignment='Left';$script:Editor.panel.Children.Add($browse)|Out-Null;$script:Editor.iconBrowse=$browse
    $browse.Add_Click({$dialog=[Microsoft.Win32.OpenFileDialog]::new();$dialog.Filter='PNG / JPEG images|*.png;*.jpg;*.jpeg';if($dialog.ShowDialog($script:Editor.window)){$script:Editor.fields.iconPath.Text=$dialog.FileName}})
    Add-ConsoleDependencyFields $Entry
    $script:Editor.panel=$panels.UserExperience
    Add-ConsoleUserExperienceFields $Entry
    $script:Editor.panel=$panels.Cleanup
    $cleanup=Get-AppForgeProperty $Entry 'cleanup' $null
    Add-ConsoleEditorField cleanupEnabled 'Clean old local package cache after a successful publication' ([string][bool](Get-AppForgeProperty $cleanup 'enabled' $false)).ToLowerInvariant() @('false','true')
    Add-ConsoleEditorField keepVersions 'Minimum number of local versions to retain (2-100)' ([string](Get-AppForgeProperty $cleanup 'keepVersions' 3))
    Add-ConsoleEditorField minimumAgeDays 'Minimum cache age before cleanup, in days (1-3650)' ([string](Get-AppForgeProperty $cleanup 'minimumAgeDays' 30))
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Local cache only: unpublished or uncertain releases are preserved. Intune objects, detection, icons and audit history are retained.';$hint.TextWrapping='Wrap';$hint.Margin='0,8,0,12';$hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$script:Editor.panel.Children.Add($hint)|Out-Null
    $retention=Get-AppForgeProperty $Entry 'intuneRetention' $null
    Add-ConsoleEditorField intuneCleanupEnabled 'Clean older Intune app versions after a successful publication' ([string][bool](Get-AppForgeProperty $retention 'enabled' $false)).ToLowerInvariant() @('false','true')
    Add-ConsoleEditorField intuneKeepVersions 'Number of Intune versions to keep (1-100)' ([string](Get-AppForgeProperty $retention 'keepVersions' 3))
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Disabled by default. Applies only to versions published by this tool in the connected tenant. Keeps the newest versions and protects dependencies, external supersedence, changed assignments and unresolved publications. Protected versions can exceed the retention count. Removes owned supersedence links to eligible old versions before deletion; local history is preserved.';$hint.TextWrapping='Wrap';$hint.Margin='0,8,0,12';$hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$script:Editor.panel.Children.Add($hint)|Out-Null
    $script:Editor.panel=$panels.Deployment
    foreach($group in (Get-AppForgeProperty $Entry 'groups' @())){
        $known=@($script:Console.groupDirectory|Where-Object id -EQ $group.id)
        $script:Editor.groups.Add([pscustomobject]@{id=$group.id;displayName=$(if($known.Count){$known[0].displayName}else{[string](Get-AppForgeProperty $group 'displayName' '')});intent=(Get-AppForgeProperty $group 'intent' 'required');exclude=[bool](Get-AppForgeProperty $group 'exclude' $false)})
    }
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Pick the Intune groups that get this app, and how: Required installs it, Available shows it in Company Portal.';$hint.TextWrapping='Wrap';$hint.Margin='0,0,0,14';$panel.Children.Add($hint)|Out-Null
    $picker=[Windows.Controls.ComboBox]::new();$picker.DisplayMemberPath='displayName';$picker.IsEditable=$true;$picker.StaysOpenOnEdit=$true;[Windows.Controls.TextSearch]::SetTextPath($picker,'displayName');$picker.ItemsSource=@($script:Console.groupDirectory|Sort-Object displayName);$picker.MinHeight=40;$picker.IsEnabled=$script:Console.groupDirectory.Count -gt 0;$picker.ToolTip='Select an Intune group by name';$panel.Children.Add($picker)|Out-Null;$script:Editor.groupPicker=$picker
    if(-not $script:Console.groupDirectory.Count){$emptyHint=[Windows.Controls.TextBlock]::new();$emptyHint.Text='No groups loaded. Open Connection and click Connect to load them, or add a group by ID below.';$emptyHint.TextWrapping='Wrap';$emptyHint.Margin='0,8,0,4';$emptyHint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$panel.Children.Add($emptyHint)|Out-Null}
    $intentPicker=[Windows.Controls.ComboBox]::new();$intentPicker.ItemsSource=(Get-ConsoleIntentChoices);$intentPicker.DisplayMemberPath='label';$intentPicker.SelectedValuePath='value';$intentPicker.SelectedIndex=0;$intentPicker.Margin='0,8,0,8';$panel.Children.Add($intentPicker)|Out-Null;$script:Editor.intentPicker=$intentPicker
    $addNamed=[Windows.Controls.Button]::new();$addNamed.Content='Assign selected group';$addNamed.HorizontalAlignment='Left';$panel.Children.Add($addNamed)|Out-Null;$script:Editor.addNamedGroup=$addNamed
    $addNamed.IsEnabled=$false
    $picker.Add_SelectionChanged({$script:Editor.addNamedGroup.IsEnabled=$null -ne $script:Editor.groupPicker.SelectedItem})
    $addNamed.Add_Click({Invoke-ConsoleSafe {Add-ConsoleNamedGroup $script:Editor.groupPicker.SelectedItem ([string]$script:Editor.intentPicker.SelectedValue)}})
    $label=[Windows.Controls.TextBlock]::new();$label.Text='Intune groups';$label.Margin='0,18,0,8';$label.FontWeight='SemiBold';$panel.Children.Add($label)|Out-Null
    $groupsGrid=[Windows.Controls.DataGrid]::new();$groupsGrid.AutoGenerateColumns=$false;$groupsGrid.CanUserAddRows=$false;$groupsGrid.IsReadOnly=$false;$groupsGrid.Height=190;$groupsGrid.ItemsSource=$script:Editor.groups
    $nameColumn=[Windows.Controls.DataGridTextColumn]::new();$nameColumn.Header='Group';$nameColumn.Binding=[Windows.Data.Binding]::new('displayName');$nameColumn.IsReadOnly=$true;$nameColumn.Width=150;$groupsGrid.Columns.Add($nameColumn)
    $col=[Windows.Controls.DataGridTextColumn]::new();$col.Header='Group ID';$col.Binding=[Windows.Data.Binding]::new('id');$col.Width='*';$groupsGrid.Columns.Add($col)
    $col=[Windows.Controls.DataGridComboBoxColumn]::new();$col.Header='Intent';$col.SelectedValueBinding=[Windows.Data.Binding]::new('intent');$col.ItemsSource=(Get-ConsoleIntentChoices);$col.DisplayMemberPath='label';$col.SelectedValuePath='value';$col.Width=170;$groupsGrid.Columns.Add($col)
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
    $assignmentOptions=Get-AppForgeProperty $Entry 'assignmentSettings' $null
    $notice=Get-ConsoleNotificationChoices
    Add-ConsoleEditorField assignmentNotifications 'End-user notifications' $notice[[string](Get-AppForgeProperty $assignmentOptions 'notifications' 'showAll')] @($notice.Values)
    Add-ConsoleEditorField assignmentDeadlineDays 'Required installs: deadline in days after publication (empty = as soon as possible, 0-90)' ([string](Get-AppForgeProperty $assignmentOptions 'deadlineDays' ''))
    Add-ConsoleEditorField assignmentRestartGrace 'Required installs: restart grace period in minutes (empty = none, 5-20160)' ([string](Get-AppForgeProperty $assignmentOptions 'restartGraceMinutes' ''))
    $script:Editor.fields.sourceType.Add_SelectionChanged({Update-ConsoleSourceVisibility})
    $save.Add_Click({Invoke-ConsoleSafe {
        $script:Editor.groupsGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Cell,$true)|Out-Null
        $script:Editor.groupsGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Row,$true)|Out-Null
        $script:Editor.dependenciesGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Cell,$true)|Out-Null
        $script:Editor.dependenciesGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Row,$true)|Out-Null
        $entry=Read-ConsoleEditorEntry
        if($script:Editor.draftMode){$script:Editor.result=$entry;$script:Editor.window.DialogResult=$true;return}
        if($script:Editor.catalogueMode){
            Save-ConsoleCatalogueEntry $entry
            $script:Editor.window.DialogResult=$true
            return
        }
        $originalApps=$script:Console.document.apps
        if(-not $script:Editor.original -and @($originalApps|Where-Object id -EQ $entry.id).Count){throw 'This application ID already exists.'}
        $apps=@(foreach($existing in $originalApps){if($existing.id -cne $entry.id){$existing}})+@($entry)
        $script:Console.document.apps=$apps
        try{Save-ConsoleDocument}catch{$script:Console.document.apps=$originalApps;throw}
        $script:Editor.window.DialogResult=$true
    }})
    Update-ConsoleEditorProfile
    Update-ConsoleSourceVisibility
    foreach($name in @('installerType','installerFamily','installArgsMode','uninstallMethod','uninstallArgsMode','detectionType','identitySource','signaturePolicy')){$script:Editor.fields[$name].Add_SelectionChanged({Update-ConsolePackagingVisibility;Update-ConsoleEditorCompleteness})}
    if($CatalogueMode){
        $editorTabs.Items[1].Visibility='Collapsed';foreach($part in @($script:Editor.management,$script:Editor.managementLabel,$script:Editor.managementHint)){$part.Visibility='Collapsed'}
        $script:Editor.fields.intuneAppId.Visibility='Collapsed';$script:Editor.labels.intuneAppId.Visibility='Collapsed'
        $save.Content='Save catalogue profile';$title.Text='Catalogue profile'
    }
    if($DraftMode){foreach($part in @($script:Editor.management,$script:Editor.managementLabel,$script:Editor.managementHint)){$part.Visibility='Collapsed'};$save.Content='Apply to draft';$title.Text='Advanced application settings'}
    foreach($control in $script:Editor.fields.Values){if($control -is [Windows.Controls.TextBox]){$control.Add_TextChanged({Update-ConsoleEditorCompleteness})}elseif($control -is [Windows.Controls.CheckBox]){$control.Add_Checked({Update-ConsoleEditorCompleteness});$control.Add_Unchecked({Update-ConsoleEditorCompleteness})}else{$control.Add_SelectionChanged({Update-ConsoleEditorCompleteness})}}
    $trust.Add_Checked({Update-ConsoleEditorCompleteness});$trust.Add_Unchecked({Update-ConsoleEditorCompleteness})
    Update-ConsoleEditorCompleteness
    $editorTabs.SelectedIndex=$(if($Entry -and -not $CatalogueMode){1}else{0})
    return $window
}
