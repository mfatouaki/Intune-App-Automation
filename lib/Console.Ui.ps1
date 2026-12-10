. (Join-Path $PSScriptRoot 'Console.Theme.ps1')
. (Join-Path $PSScriptRoot 'Console.Catalogue.ps1')
. (Join-Path $PSScriptRoot 'Console.CatalogueWorker.ps1')
. (Join-Path $PSScriptRoot 'Catalogue.Api.ps1')
. (Join-Path $PSScriptRoot 'Console.Workflow.ps1')
. (Join-Path $PSScriptRoot 'Console.TrustUi.ps1')
. (Join-Path $PSScriptRoot 'Console.ComplexUi.ps1')
. (Join-Path $PSScriptRoot 'Console.SafetyUi.ps1')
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
    $dialog=[Microsoft.Win32.OpenFileDialog]::new();$dialog.Title='Import catalogue JSON metadata';$dialog.Filter='JSON metadata (*.json)|*.json';$dialog.CheckFileExists=$true;$dialog.Multiselect=$true
    if($dialog.ShowDialog($script:Console.window)){return ,$dialog.FileNames}
    return ,@()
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
function Import-ConsoleProfileFile([string[]]$Path){
    if(-not $Path.Count){return}
    if($script:Console.busy){throw 'Wait for the current operation.'}
    $entries=Read-CatalogueImport $Path $script:Console.root
    Save-ConsoleCatalogueImport $entries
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
            source=(Get-CatalogueSourceLabel $(if($source){$source.type}elseif($profile){$profile.sourceType}else{''}))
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
    $tracked=@($rows|Where-Object enabled)
    $upToDate=@($tracked|Where-Object {$_.progress.sourceVersion -ne '-' -and $_.progress.sourceVersion -eq $_.progress.intuneVersion}).Count
    $waiting=@($tracked|Where-Object {$_.progress.sourceVersion -ne '-' -and $_.progress.sourceVersion -ne $_.progress.intuneVersion}).Count
    $attention=@($tracked|Where-Object {$_.progress.status -match 'fail|error|required|blocked'}).Count
    $script:Console.controls.AppSummaryText.Text=('{0} apps, {1} tracked  |  {2} up to date  |  {3} update waiting  |  {4} need attention. Actions apply to tracked applications.' -f $rows.Count,$active,$upToDate,$waiting,$attention)
    if($script:Console.controls.ContainsKey('EmptyApplicationsText')){$script:Console.controls.EmptyApplicationsText.Visibility=$(if($filtered.Count){'Collapsed'}else{'Visible'})}
    Update-ConsoleActionState
}
function Update-ConsoleActionState {
    $ready=-not $script:Console.busy
    $selected=$null -ne $script:Console.controls.ApplicationsGrid.SelectedItem
    foreach($name in @('EditAppButton','RemoveAppButton','VersionSafetyButton')){if($script:Console.controls.ContainsKey($name)){$script:Console.controls[$name].IsEnabled=$ready -and $selected}}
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
    if($Name -in @('cleanupEnabled','intuneCleanupEnabled')){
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
    }else{$control=[Windows.Controls.TextBox]::new();$control.Text=$Value}
    $control.Padding='12,8';$control.MinHeight=40
    $script:Editor.panel.Children.Add($control)|Out-Null;$script:Editor.fields[$Name]=$control
    $script:Editor.labels[$Name]=$labelControl
}
# Display labels for stored Graph values; the stored values never change.
function Get-ConsoleIntentChoices {@([pscustomobject]@{value='required';label='Required (installs automatically)'},[pscustomobject]@{value='available';label='Available (Company Portal)'},[pscustomobject]@{value='uninstall';label='Uninstall'})}
function Get-ConsoleNotificationChoices {[ordered]@{showAll='Show all notifications';showReboot='Show only restart notifications';hideAll='Hide all notifications'}}
function Get-ConsoleEditorValue([string]$Name){
    $control=$script:Editor.fields[$Name]
    if($control -is [Windows.Controls.CheckBox]){return ([string][bool]$control.IsChecked).ToLowerInvariant()}
    if($control -is [Windows.Controls.ComboBox]){
        if($Name -eq 'sourceType'){switch([string]$control.SelectedItem){'WinGet'{return 'winget'};'GitHub'{return 'github'};'Vendor source'{return 'json'};'Local folder'{return 'local'}}}
        return [string]$control.SelectedItem
    }
    return $control.Text.Trim()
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
    if($entry.autoPublish -and -not @($entry.groups|Where-Object {-not $_.exclude}).Count){throw 'Choose at least one included Intune group before enabling automatic updates.'}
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
    $dependencies=@($script:Editor.dependencies|ForEach-Object {[pscustomobject]@{id=$_.id.Trim();autoInstall=[bool]$_.autoInstall}})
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
function New-ConsoleAppEditor($Entry,[switch]$CatalogueMode){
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
    foreach($section in @('Application','Deployment','Packaging','Advanced','Cleanup')){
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
    $script:Editor=@{window=$window;panel=$panel;fields=@{};labels=@{};tabs=$editorTabs;original=$Entry;save=$save;cancel=$cancel;catalogueMode=[bool]$CatalogueMode;groups=[Collections.ObjectModel.ObservableCollection[object]]::new()}
    $profile='(Custom application)'
    $validation=[Windows.Controls.TextBlock]::new();$validation.TextWrapping='Wrap';$validation.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiText');$validation.Margin='0,0,0,12';$panel.Children.Add($validation)|Out-Null;$script:Editor.validation=$validation
    Add-ConsoleEditorField id 'Local ID (letters, numbers, hyphens; permanent after creation)' (Get-AppForgeProperty $Entry 'id' '')
    Add-ConsoleEditorField name 'Application name' (Get-AppForgeProperty $Entry 'name' '')
    Add-ConsoleEditorField publisher 'Publisher shown in Intune' (Get-AppForgeProperty $Entry 'publisher' '')
    Add-ConsoleEditorField context 'Installation context' (Get-AppForgeProperty $Entry 'context' 'system') @('system','user')
    Add-ConsoleEditorField intuneAppId 'Existing Intune Win32 app ID (blank for first publication)' (Get-AppForgeProperty $Entry 'intuneAppId' '')
    foreach($pair in @(@('enabled','Track this application'),@('auto','Automatically publish updates to the configured groups'))){
        $control=[Windows.Controls.CheckBox]::new();$control.Content=$pair[1];$control.Margin='0,12,0,0'
        $control.IsChecked=[bool](Get-AppForgeProperty $Entry $(if($pair[0] -eq 'auto'){'autoPublish'}else{'enabled'}) $false)
        $panel.Children.Add($control)|Out-Null;$script:Editor[$pair[0]]=$control
    }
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
    $panel=$panels.Packaging;$script:Editor.panel=$panel
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Catalogue profiles include these settings. Custom apps need silent commands, uninstall, detection and approved download/publisher rules.';$hint.TextWrapping='Wrap';$hint.Margin='0,0,0,8';$panel.Children.Add($hint)|Out-Null
    Add-ConsoleComplexEditorFields $Entry
    $install=Get-AppForgeProperty $Entry 'installation' ([pscustomobject]@{});$detect=Get-AppForgeProperty $Entry 'detection' ([pscustomobject]@{})
    Add-ConsoleEditorField installerType 'Installer type' (Get-AppForgeProperty $install 'type' $(if($Entry){''}else{'msi'})) @('','msi','exe')
    Add-ConsoleEditorField installerFamily 'Installer family (used to detect source format changes)' (Get-AppForgeProperty $install 'family' '') @('','msi','wix','inno','nullsoft','burn','exe')
    Add-ConsoleEditorField installArgsMode 'Install arguments: fixed custom values or current WinGet manifest' (Get-AppForgeProperty $install 'argumentsMode' 'fixed') @('fixed','manifest')
    Add-ConsoleEditorField installArgs 'Silent install arguments' (Get-AppForgeProperty $install 'arguments' $(if($Entry){''}else{'/qn /norestart'}))
    Add-ConsoleEditorField uninstallMethod 'Uninstall strategy: fixed path, name pattern, or registered product' (Get-AppForgeProperty $install 'uninstallMethod' 'path') @('path','registry','registered')
    Add-ConsoleEditorField uninstallArgsMode 'Registered uninstall: installer family defaults or fixed arguments' (Get-AppForgeProperty $install 'uninstallArgumentsMode' 'family') @('family','fixed')
    Add-ConsoleEditorField uninstallPath 'EXE uninstall path' (Get-AppForgeProperty $install 'uninstallPath' '')
    Add-ConsoleEditorField uninstallArgs 'Uninstall arguments' (Get-AppForgeProperty $install 'uninstallArguments' $(if($Entry){''}else{'/qn /norestart'}))
    Add-ConsoleEditorField detectionType 'Version detection' (Get-AppForgeProperty $detect 'type' $(if($Entry){''}else{'msi'})) @('','msi','file','registry','registered')
    Add-ConsoleEditorField registeredKeys 'Exact vendor Uninstall registry key names (semicolon separated)' ((Get-AppForgeProperty $detect 'keyNames' @()) -join '; ')
    Add-ConsoleEditorField registeredName 'Exact registered application name (optional when keys are present)' (Get-AppForgeProperty $detect 'displayName' '')
    Add-ConsoleEditorField registeredPublisher 'Registered publisher filter (optional)' (Get-AppForgeProperty $detect 'publisher' '')
    Add-ConsoleEditorField identitySource 'Registered identity: fixed custom values or current WinGet manifest' (Get-AppForgeProperty $detect 'identitySource' 'fixed') @('fixed','manifest')
    Add-ConsoleEditorField productCode 'MSI Product Code (auto to read it from the MSI)' (Get-AppForgeProperty $detect 'productCode' $(if($Entry){''}else{'auto'}))
    Add-ConsoleEditorField detectionPath 'File / registry detection path' (Get-AppForgeProperty $detect 'path' '')
    Add-ConsoleEditorField detectionValue 'Registry version value name' (Get-AppForgeProperty $detect 'valueName' '')
    Add-ConsoleEditorField displayNamePattern 'Registry installed-product name pattern (anchored regex)' (Get-AppForgeProperty $detect 'displayNamePattern' '')
    Add-ConsoleEditorField downloadHosts 'Approved installer domains (comma separated)' ((Get-AppForgeProperty $Entry 'allowedDownloadHosts' @()) -join ', ')
    Add-ConsoleEditorField publishers 'Exact Authenticode publishers (semicolon separated)' ((Get-AppForgeProperty $Entry 'trustedPublishers' @()) -join '; ')
    Add-ConsoleEditorField signaturePolicy 'Installer verification (exact signers always remain mandatory when listed)' (Get-AppForgeProperty $Entry 'signaturePolicy' 'exactPublishers') @('exactPublishers','wingetSigned')
    Add-ConsoleEditorField detectionOutput 'Intune detection output (script supports numeric version fallbacks; native file rules use FileVersion)' (Get-AppForgeProperty $Entry 'detectionOutput' 'script') @('script','native')
    $trust=[Windows.Controls.CheckBox]::new();$trust.Content='I approve the listed download domains and publisher names';$trust.Margin='0,12,0,0';$trust.IsChecked=-not [bool](Get-AppForgeProperty (Get-AppForgeProperty $Entry 'catalogue' $null) 'trustReviewRequired' $false);$panel.Children.Add($trust)|Out-Null;$script:Editor.trustApproved=$trust
    if(-not $Entry){$trust.IsChecked=$false}
    if(-not $CatalogueMode){$trust.Visibility='Collapsed'}
    $panel=$panels.Deployment;$script:Editor.panel=$panel
    $script:Editor.panel=$panels.Advanced
    Add-ConsoleEditorField architecture 'Installer architecture (must match your source and detection paths)' (Get-AppForgeProperty $Entry 'architecture' 'x64') @('x64','x86','arm64')
    $osLabel=([string](Get-AppForgeProperty $Entry 'minimumOS' 'v10_21H1')) -replace '^v(10|11)_(.+)$','Windows $1 $2'
    Add-ConsoleEditorField minimumOS 'Minimum Windows version' $osLabel @('Windows 10 1809','Windows 10 1903','Windows 10 1909','Windows 10 2004','Windows 10 20H2','Windows 10 21H1','Windows 10 21H2','Windows 10 22H2','Windows 11 21H2','Windows 11 22H2','Windows 11 23H2','Windows 11 24H2')
    Add-ConsoleEditorField restartBehavior 'Restart behaviour' (Get-AppForgeProperty $Entry 'restartBehavior' 'basedOnReturnCode') @('basedOnReturnCode','allow','force','suppress')
    Add-ConsoleEditorField uninstallPrevious 'Uninstall the superseded version before installing the update' ([string][bool](Get-AppForgeProperty $Entry 'uninstallPrevious' $false)).ToLowerInvariant() @('false','true')
    Add-ConsoleEditorField updateOnly 'Update only: install only on devices that already have this application' ([string][bool](Get-AppForgeProperty $Entry 'updateOnly' $false)).ToLowerInvariant() @('false','true')
    Add-ConsoleEditorField deferIfRunning 'Postpone the installation while these programs run (comma-separated, e.g. chrome.exe; Intune retries later)' (@(Get-AppForgeProperty $Entry 'deferIfRunning' @()|ForEach-Object {$_}) -join ', ')
    Add-ConsoleEditorField iconPath 'Application icon: local PNG/JPEG path (optional)' (Get-AppForgeProperty $Entry 'iconPath' '')
    $browse=[Windows.Controls.Button]::new();$browse.Content='Choose icon';$browse.HorizontalAlignment='Left';$script:Editor.panel.Children.Add($browse)|Out-Null;$script:Editor.iconBrowse=$browse
    $browse.Add_Click({$dialog=[Microsoft.Win32.OpenFileDialog]::new();$dialog.Filter='PNG / JPEG images|*.png;*.jpg;*.jpeg';if($dialog.ShowDialog($script:Editor.window)){$script:Editor.fields.iconPath.Text=$dialog.FileName}})
    $label=[Windows.Controls.TextBlock]::new();$label.Text='Intune application dependencies';$label.Margin='0,18,0,8';$label.FontWeight='SemiBold';$script:Editor.panel.Children.Add($label)|Out-Null
    $script:Editor.dependencies=[Collections.ObjectModel.ObservableCollection[object]]::new()
    foreach($dependency in (Get-AppForgeProperty $Entry 'dependencies' @())){$script:Editor.dependencies.Add([pscustomobject]@{id=$dependency.id;autoInstall=[bool](Get-AppForgeProperty $dependency 'autoInstall' $true)})}
    $dependencyGrid=[Windows.Controls.DataGrid]::new();$dependencyGrid.IsReadOnly=$false;$dependencyGrid.Height=150;$dependencyGrid.ItemsSource=$script:Editor.dependencies
    $column=[Windows.Controls.DataGridTextColumn]::new();$column.Header='Existing Intune Win32 app ID';$column.Binding=[Windows.Data.Binding]::new('id');$column.Width='*';$column.MinWidth=350;$column.ElementStyle=$window.FindResource('CellText');$dependencyGrid.Columns.Add($column)
    $column=[Windows.Controls.DataGridCheckBoxColumn]::new();$column.Header='Auto install';$column.Binding=[Windows.Data.Binding]::new('autoInstall');$column.Width=100;$dependencyGrid.Columns.Add($column)
    $script:Editor.panel.Children.Add($dependencyGrid)|Out-Null;$script:Editor.dependenciesGrid=$dependencyGrid
    $buttons=[Windows.Controls.WrapPanel]::new();$buttons.Margin='0,8,0,0';$script:Editor.panel.Children.Add($buttons)|Out-Null
    $addDependency=[Windows.Controls.Button]::new();$addDependency.Content='Add dependency';$buttons.Children.Add($addDependency)|Out-Null;$script:Editor.addDependency=$addDependency
    $removeDependency=[Windows.Controls.Button]::new();$removeDependency.Content='Remove dependency';$removeDependency.IsEnabled=$false;$buttons.Children.Add($removeDependency)|Out-Null;$script:Editor.removeDependency=$removeDependency
    $addDependency.Add_Click({$script:Editor.dependencies.Add([pscustomobject]@{id='';autoInstall=$true})})
    $dependencyGrid.Add_SelectionChanged({$script:Editor.removeDependency.IsEnabled=$null -ne $script:Editor.dependenciesGrid.SelectedItem})
    $removeDependency.Add_Click({if($script:Editor.dependenciesGrid.SelectedItem){$script:Editor.dependencies.Remove($script:Editor.dependenciesGrid.SelectedItem)|Out-Null}})
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Dependencies must already be published in Intune and use the same installation context. Uncheck Auto install to require detection only. Their IDs remain fixed until you edit them.';$hint.TextWrapping='Wrap';$hint.Margin='0,8,0,12';$hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$script:Editor.panel.Children.Add($hint)|Out-Null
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
        $script:Editor.groups.Add([pscustomobject]@{id=$group.id;displayName=$(if($known.Count){$known[0].displayName}else{''});intent=(Get-AppForgeProperty $group 'intent' 'required');exclude=[bool](Get-AppForgeProperty $group 'exclude' $false)})
    }
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Choose groups read from Intune. Refresh the list on Connection. Required, available and uninstall are supported; there is no fixed pilot group.';$hint.TextWrapping='Wrap';$hint.Margin='0,0,0,14';$panel.Children.Add($hint)|Out-Null
    $picker=[Windows.Controls.ComboBox]::new();$picker.DisplayMemberPath='displayName';$picker.ItemsSource=@($script:Console.groupDirectory);$picker.MinHeight=40;$picker.IsEnabled=$script:Console.groupDirectory.Count -gt 0;$picker.ToolTip='Select an Intune group by name';$panel.Children.Add($picker)|Out-Null;$script:Editor.groupPicker=$picker
    if(-not $script:Console.groupDirectory.Count){$emptyHint=[Windows.Controls.TextBlock]::new();$emptyHint.Text='No groups loaded. Use Read groups in Connection, or add a group ID below.';$emptyHint.TextWrapping='Wrap';$emptyHint.Margin='0,8,0,4';$emptyHint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$panel.Children.Add($emptyHint)|Out-Null}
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
        $editorTabs.Items[1].Visibility='Collapsed';$script:Editor.enabled.Visibility='Collapsed';$script:Editor.auto.Visibility='Collapsed'
        $script:Editor.fields.intuneAppId.Visibility='Collapsed';$script:Editor.labels.intuneAppId.Visibility='Collapsed'
        $save.Content='Save catalogue profile';$title.Text='Catalogue profile'
    }
    foreach($control in $script:Editor.fields.Values){if($control -is [Windows.Controls.TextBox]){$control.Add_TextChanged({Update-ConsoleEditorCompleteness})}elseif($control -is [Windows.Controls.CheckBox]){$control.Add_Checked({Update-ConsoleEditorCompleteness});$control.Add_Unchecked({Update-ConsoleEditorCompleteness})}else{$control.Add_SelectionChanged({Update-ConsoleEditorCompleteness})}}
    $trust.Add_Checked({Update-ConsoleEditorCompleteness});$trust.Add_Unchecked({Update-ConsoleEditorCompleteness})
    Update-ConsoleEditorCompleteness
    $editorTabs.SelectedIndex=$(if($Entry -and -not $CatalogueMode){1}else{0})
    return $window
}
function Update-ConsoleHomeMinimum {
    $homeLayout=$script:Console.controls.ApplicationsLayout
    if(-not $homeLayout.IsVisible -or $homeLayout.RowDefinitions[0].ActualHeight -le 0){return}
    $details=$script:Console.controls.AppListDetailsLayout.RowDefinitions[2].ActualHeight
    # Reserve two full rows plus headers/scrollbar. Auto rows include wrapped
    # buttons and expanded actions, so the page extent never clips the footer.
    $minimum=[Math]::Ceiling($homeLayout.RowDefinitions[0].ActualHeight+$homeLayout.RowDefinitions[1].ActualHeight+$homeLayout.RowDefinitions[3].ActualHeight+148+12+[Math]::Max(120,$details)+8)
    if([Math]::Abs($homeLayout.MinHeight-$minimum) -gt 1){$homeLayout.MinHeight=$minimum}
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
    $script:Console=@{window=$window;controls=$controls;root=$Root;config=$Config;state=$State;document=$document;stamp=(Get-ConsoleConfigurationStamp $Config);profiles=$readyProfiles;busy=$false;operation=$null;actionNames=@('CatalogueButton','ImportProfileButton','AddAppButton','EditAppButton','RemoveAppButton','SourceCheckButton','CheckButton','PrepareButton','PublishButton','ReconcileButton','SaveConnectionButton','ConnectionButton','GroupsButton','IntuneAppsButton','ExportTaskButton','SaveTrustPolicyButton')}
    $controls.ApplicationsLayout.Add_LayoutUpdated({Update-ConsoleHomeMinimum})
    Initialize-ConsoleTheme
    $script:Console.catalogueStamp=Get-ConsoleConfigurationStamp (Get-CatalogueStorePath $State)
    $document.apps=@(foreach($entry in @($document.apps)){Convert-LegacyDeploymentEntry $entry})
    # Load the large catalogue on its own worker when it is opened.
    # Starting the console and connecting to Intune do not wait for it.
    $script:Console.groupDirectory=Get-ConsoleSavedGroups $State $document.connection.tenantId
    $icon=Join-Path $Root 'assets\app.ico';if([IO.File]::Exists($icon)){$window.Icon=[Windows.Media.Imaging.BitmapFrame]::Create([uri]$icon)}
    $timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[TimeSpan]::FromMilliseconds(300);$timer.Add_Tick({Invoke-ConsoleSafe {Complete-ConsoleOperation}});$script:Console.timer=$timer
    $controls.ConfigurationLabel.Text=[IO.Path]::GetFileName($Config)
    $controls.TenantBox.Text=$document.connection.tenantId;$controls.ClientBox.Text=$document.connection.clientId
    $method=Get-AFAuthenticationMethod $document.connection;$controls.AuthenticationBox.SelectedIndex=$(if($method -eq 'secret'){1}else{0})
    $controls.ThumbprintBox.Text=[string](Get-AppForgeProperty $document.connection 'certificateThumbprint' '')
    Initialize-ConsoleTrustUi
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
    $controls.AddAppButton.Add_Click({Invoke-ConsoleSafe {
        $dialog=New-ConsoleAppEditor $null -CatalogueMode
        if($dialog.ShowDialog() -eq $true){$dialog=New-ConsoleCatalogueWindow;$dialog.ShowDialog()|Out-Null}
    }})
    $controls.CatalogueButton.Add_Click({Invoke-ConsoleSafe {$dialog=New-ConsoleCatalogueWindow;$dialog.ShowDialog()|Out-Null}})
    $controls.ImportProfileButton.Add_Click({Invoke-ConsoleSafe {$files=Select-ConsoleProfileFile;if($files){$dialog=New-ConsoleCatalogueWindow 'importJson' $files;$dialog.ShowDialog()|Out-Null}}})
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
    Add-ConsoleSafetyAction
    $controls.SaveConnectionButton.Add_Click({Invoke-ConsoleSafe {Save-ConsoleConnection}})
    $controls.ConnectionButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Connection}})
    $controls.GroupsButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Groups}})
    $controls.IntuneAppsButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleAuthenticatedOperation Apps}})
    $controls.CopyDirectoryIdButton.Add_Click({Invoke-ConsoleSafe {if(-not $script:Console.controls.DirectoryGrid.SelectedItem){throw 'Select a group or application first.'};[Windows.Clipboard]::SetText([string]$script:Console.controls.DirectoryGrid.SelectedItem.id);$script:Console.controls.StatusText.Text='Selected ID copied.'}})
    $controls.DirectoryGrid.Add_SelectionChanged({Update-ConsoleActionState})
    $controls.RefreshResultsButton.Add_Click({Invoke-ConsoleSafe {Update-ConsoleResults;Update-ConsoleApplications;$script:Console.controls.StatusText.Text='Activity and application versions refreshed.'}})
    $controls.ResultsGrid.Add_SelectionChanged({if($script:Console.controls.ResultsGrid.SelectedItem){$script:Console.controls.OperationOutput.Text=$script:Console.controls.ResultsGrid.SelectedItem.detail}})
    $controls.CleanupButton.Add_Click({Invoke-ConsoleSafe {
        if($script:Console.busy){throw 'Wait for the running operation.'}
        $plan=Get-AFPackageCleanupPlan
        if(-not $plan.Count){$script:Console.controls.StatusText.Text='No eligible old cache: keep 3 versions, minimum age 30 days, published releases only.';return}
        $bytes=($plan|Measure-Object bytes -Sum).Sum
        $message='Remove local package cache for '+$plan.Count+' old published releases ('+[Math]::Round($bytes/1MB,1)+' MB)? Keep the 3 newest versions and releases younger than 30 days. Intune apps and audit history remain.'
        if([Windows.MessageBox]::Show($script:Console.window,$message,'Clean local package cache','YesNo','Question') -eq 'Yes'){$result=Remove-AFOldPackageCache @($plan.id);$script:Console.controls.StatusText.Text=([string]$result.removed+' old local caches removed.')}
    }})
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
