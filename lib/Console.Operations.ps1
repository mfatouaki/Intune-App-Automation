# Command handlers; all external work stays behind the existing process/engine boundary.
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
function Update-ConsoleActionState {
    $ready=-not $script:Console.busy
    $selected=$null -ne $script:Console.controls.ApplicationsGrid.SelectedItem
    foreach($name in @('EditAppButton','RemoveAppButton','VersionSafetyButton')){if($script:Console.controls.ContainsKey($name)){$script:Console.controls[$name].IsEnabled=$ready -and $selected}}
    $enabled=@($script:Console.document.apps|Where-Object enabled).Count -gt 0
    foreach($name in @('SourceCheckButton','CheckButton','PrepareButton','PublishButton','ReconcileButton')){$script:Console.controls[$name].IsEnabled=$ready -and $enabled}
    $count=@($script:Console.document.apps|Where-Object {$_.enabled -and $_.autoPublish -and @(Get-ConsoleIncludedGroups $_).Count}).Count
    $publishable=$count -gt 0
    $script:Console.controls.PublishButton.Content=('Publish to Intune ('+$count+$(if($count -eq 1){' app)'}else{' apps)'}))
    $script:Console.controls.PublishButton.IsEnabled=$ready -and $publishable
    $script:Console.controls.PublishHintText.Visibility=$(if($publishable){'Collapsed'}else{'Visible'})
    $script:Console.controls.PublishButton.ToolTip=$(if($publishable){'Discover, verify, package and publish automatic applications.'}else{'Choose Automatic management and an included group for at least one application.'})
    $script:Console.controls.CopyDirectoryIdButton.IsEnabled=$ready -and $null -ne $script:Console.controls.DirectoryGrid.SelectedItem
    $script:Console.controls.ApplicationsGrid.IsEnabled=$ready
    Update-ConsoleAppDetails
}
function Update-ConsoleResults {
    $script:Console.controls.ResultsGrid.ItemsSource=Get-ConsoleReports $script:Console.state
    if($script:Console.reportingReady){Update-ConsoleReporting}
}
function Set-ConsoleBusy([bool]$Busy){
    foreach($name in $script:Console.actionNames){if($script:Console.controls.ContainsKey($name)){$script:Console.controls[$name].IsEnabled=-not $Busy}}
    $script:Console.busy=$Busy
    Update-ConsoleActionState
    Update-ConsoleWizardState
}
function Start-ConsoleOperation([string]$Mode,[switch]$SourceOnly){
    if($script:Console.busy){throw 'An operation is already running.'}
    if((Get-ConsoleConfigurationStamp $script:Console.config) -cne $script:Console.stamp){throw 'Configuration changed outside this console. Restart to reload it before running.'}
    $result=Join-Path $script:Console.state ('logs\console-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,6)+'.json')
    $null=New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($result)) -Force
    $script:Console.operation=Start-ConsoleProcess $script:Console.root $script:Console.config $script:Console.state $Mode $result -SourceOnly:$SourceOnly
    Start-ConsoleConnectionRead $Mode
    Set-ConsoleBusy $true
    $script:Console.controls.StatusText.Text=$Mode+' in progress...'
    $script:Console.controls.OperationOutput.Text=$Mode+' in progress...'
    if(-not $script:Wizard){$script:Console.controls.Tabs.SelectedIndex=2}
    $script:Console.timer.Start()
}
function Start-ConsoleAuthenticatedOperation([string]$Mode){
    if($script:Console.busy){throw 'An operation is already running.'}
    # The visible form is the source of truth, even if Save was not clicked.
    # Validation or credential storage failure must prevent process launch.
    try{
        Save-ConsoleConnection
        if((Get-AFAuthenticationMethod $script:Console.document.connection) -eq 'secret'){
            $credential=Get-AFClientSecretCredential $script:Console.document.connection
            try{$null=$credential.Password.Length}finally{$credential.Password.Dispose()}
        }
        Start-ConsoleOperation $Mode
    }catch{
        if($Mode -in @('Connection','Groups','Apps')){$script:Console.connectionState='Failed';Update-ConsoleConnectionBadge}
        throw
    }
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
        Complete-ConsoleConnectionRead $operation.mode $code $report
        if($code -ne 0){
            $message=[string](Get-AppForgeProperty $report 'error' '')
            if(-not $message){$failed=@($report.results|Where-Object status -EQ 'Error'|Select-Object -First 1);if($failed.Count){$message=[string]$failed[0].detail}}
            if($message){$message=($message -split '[\r\n]')[0];if($message.Length -gt 220){$message=$message.Substring(0,220)+'...'}}
            $script:Console.controls.StatusText.Text=$(if($message){'Operation failed: '+$message}else{'Operation failed. See Results for details.'})
        }
        elseif(-not $report){$script:Console.controls.StatusText.Text='Operation finished without a readable report.'}
        else{
            $script:Console.controls.StatusText.Text=$operation.mode+' completed.'
            if($operation.mode -in @('Connection','Groups','Apps') -and $script:Console.connectionState -eq 'Verified'){
                if($operation.mode -ne 'Connection'){$script:Console.controls.DirectoryGrid.ItemsSource=@($report.data)}
                if($operation.mode -eq 'Groups'){
                    $script:Console.groupDirectory=@($report.data)
                    if($script:Wizard){$script:Wizard.controls.WGroupPicker.ItemsSource=$script:Console.groupDirectory}
                }
                if(-not $script:Wizard){$script:Console.controls.Tabs.SelectedIndex=1}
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

function Initialize-ConsoleCommands {
    $controls=$script:Console.controls;$window=$script:Console.window
    $controls.AddAppButton.Add_Click({Invoke-ConsoleSafe {Open-ConsoleAddWizard}})
    $controls.CatalogueButton.Add_Click({Invoke-ConsoleSafe {$dialog=New-ConsoleCatalogueWindow;$dialog.ShowDialog()|Out-Null}})
    $controls.ImportProfileButton.Add_Click({Invoke-ConsoleSafe {$files=Select-ConsoleProfileFile;if($files){$dialog=New-ConsoleCatalogueWindow 'importJson' $files;$dialog.ShowDialog()|Out-Null}}})
    $controls.EditAppButton.Add_Click({Invoke-ConsoleSafe {$dialog=New-ConsoleAppEditor (Get-ConsoleSelectedEntry);$dialog.ShowDialog()|Out-Null}})
    $controls.RemoveAppButton.Add_Click({Invoke-ConsoleSafe {
        $entry=Get-ConsoleSelectedEntry
        if(Confirm-ConsoleRemoval $entry){$previous=$script:Console.document.apps;$script:Console.document.apps=@($previous|Where-Object id -CNE $entry.id);try{Save-ConsoleDocument}catch{$script:Console.document.apps=$previous;throw}}
    }})
    $controls.SourceCheckButton.ToolTip='Check source versions; compare with Intune when connection is verified. No installer is downloaded.'
    $controls.SourceCheckButton.Add_Click({Invoke-ConsoleSafe {if(Test-ConsoleVerifiedConnection){Start-ConsoleAuthenticatedOperation Check}else{Start-ConsoleOperation Check -SourceOnly}}})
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
}
