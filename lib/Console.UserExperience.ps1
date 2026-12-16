# Editor controls for the optional native WPF component. Importing this file
# defines functions only; it does not start a dialog or an executable.
function Add-ConsoleUserExperienceFields($Entry){
    $settings=Get-AFUserExperience $Entry
    $hint=[Windows.Controls.TextBlock]::new()
    $hint.Text='One notification on the managed device: Close All and Install / Snooze Install. The first button closes the listed programs, including unsaved work. Deferral limits and timeout enforcement are administrator settings.'
    $hint.TextWrapping='Wrap';$hint.Margin='0,0,0,14'
    $hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted')
    $script:Editor.panel.Children.Add($hint)|Out-Null
    Add-ConsoleEditorField uxEnabled 'Enable user dialogs (off by default)' ([string]$settings.enabled).ToLowerInvariant() @('false','true')
    Add-ConsoleEditorField deferIfRunning 'Programs to close before installation or uninstall (comma separated EXE names)' ((Get-AppForgeProperty $Entry 'deferIfRunning' @()) -join ', ')
    Add-ConsoleEditorField uxMode 'When a listed program is running' $settings.policy.mode @('notify','perform','skip','close')
    Add-ConsoleEditorField uxOrganization 'Organization name (optional)' $settings.organizationName
    Add-ConsoleEditorField uxTheme 'Dialog appearance' $settings.theme @('Windows','Light','Dark')
    Add-ConsoleEditorField uxLogoPath 'Optional local logo (PNG/JPEG, maximum 1 MB)' $settings.logoPath
    $browse=[Windows.Controls.Button]::new();$browse.Content='Choose dialog logo';$browse.HorizontalAlignment='Left';$browse.Margin='0,8,0,12'
    $script:Editor.panel.Children.Add($browse)|Out-Null;$script:Editor.uxLogoBrowse=$browse
    $browse.Add_Click({
        $picker=[Microsoft.Win32.OpenFileDialog]::new();$picker.Title='Choose dialog logo';$picker.Filter='PNG / JPEG images|*.png;*.jpg;*.jpeg';$picker.CheckFileExists=$true
        if($picker.ShowDialog($script:Editor.window)){$script:Editor.fields.uxLogoPath.Text=$picker.FileName}
    })
    Add-ConsoleEditorField uxTimeoutMinutes 'Notification timeout, minutes (1-1425; default 105)' ([string]$settings.timeoutMinutes)
    Add-ConsoleEditorField uxAllowDeferral 'Allow Snooze Install' ([string]$settings.policy.allowDeferral).ToLowerInvariant() @('true','false')
    Add-ConsoleEditorField uxDeferType 'Deferral limit: unlimited, number of attempts, or days' $settings.policy.deferType @('unlimited','count','days')
    Add-ConsoleEditorField uxDeferLimit 'Maximum deferrals (1-999), or days since first notification (1-15)' ([string]$settings.policy.deferLimit)
    Add-ConsoleEditorField uxTimeoutAction 'At timeout: defer on behalf of user, or close apps and install' $settings.policy.timeoutAction @('defer','close')
    Add-ConsoleEditorField uxFocusAssist 'Windows notification quiet mode: defer, always show, or show after deferral limit' $settings.policy.focusAssist @('defer','always','afterLimit')
    $hint=[Windows.Controls.TextBlock]::new()
    $hint.Text='Notify shows the two-button notification. Perform lets the installer run; skip returns retry; close ends the listed processes without a notification. With notify, an exhausted limit removes Snooze and closes apps at timeout. Automatic timeout deferrals count toward the limit. Intune handles retries and all restart notifications; no reminder task is created. A 15-minute installation buffer is added to the Intune execution window.'
    $hint.TextWrapping='Wrap';$hint.Margin='0,12,0,14';$hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted')
    $script:Editor.panel.Children.Add($hint)|Out-Null
    $buttons=[Windows.Controls.WrapPanel]::new();$script:Editor.panel.Children.Add($buttons)|Out-Null
    $button=[Windows.Controls.Button]::new();$button.Content='Preview notification';$button.Margin='0,0,8,8'
    $button.IsEnabled=[IO.File]::Exists((Join-Path $script:Console.root 'engine/tools/UserPrompt/IntuneAppAutomation.UserPrompt.exe'))
    $button.ToolTip='Preview only; no installation or process closure.'
    $button.Add_Click({try{Show-ConsoleUserExperiencePreview}catch{$script:Editor.validation.Text=$_.Exception.Message}})
    $buttons.Children.Add($button)|Out-Null;$script:Editor.uxPreview=$button
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='The prompt component is included. Sign it with your own certificate if your policy requires signed binaries. See docs\USER-EXPERIENCE.md.'
    $hint.TextWrapping='Wrap';$hint.Margin='0,4,0,0';$hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted')
    $script:Editor.panel.Children.Add($hint)|Out-Null
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Custom text: {appName}, {version}, {minutes} (remaining countdown), {organizationName}, {remainingDeferrals}, {deferUntil}. Blank uses the default. For uninstall, standard labels adapt automatically. Deferrals are retained across package versions and reset after a successful install or uninstall.'
    $hint.TextWrapping='Wrap';$hint.Margin='0,20,0,8';$hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted')
    $script:Editor.panel.Children.Add($hint)|Out-Null
    $labels=[ordered]@{
        closeTitle='Close-app dialog: title';closeMessage='Close-app dialog: message'
        closePrimaryButton='Close-app dialog: primary button';closeLaterButton='Close-app dialog: later button'
        deferralMessage='Notification: deferral information';enforcedMessage='Notification: exhausted-limit message'
        countdownMessage='Notification: countdown text'
    }
    foreach($name in $labels.Keys){
        $field='uxText_'+$name
        Add-ConsoleEditorField $field $labels[$name] ([string](Get-AppForgeProperty $settings.texts $name ''))
        $control=$script:Editor.fields[$field]
        $control.MaxLength=if($name -like '*Button'){120}elseif($name -like '*Title'){200}else{2000}
        if($name -like '*Message'){$control.AcceptsReturn=$true;$control.TextWrapping='Wrap';$control.VerticalScrollBarVisibility='Auto';$control.MinHeight=84;$control.MaxHeight=180}
        $control.ToolTip='Blank uses the default. Variables: {appName}, {version}, {minutes}, {organizationName}, {remainingDeferrals}, {deferUntil}.'
    }
}

function Read-ConsoleUserExperienceSettings {
    $timeout=0
    if(-not [int]::TryParse((Get-ConsoleEditorValue 'uxTimeoutMinutes'),[ref]$timeout)){throw 'Notification timeout must be a whole number from 1 to 1425.'}
    $limit=0
    if(-not [int]::TryParse((Get-ConsoleEditorValue 'uxDeferLimit'),[ref]$limit)){throw 'Deferral limit must be a whole number.'}
    $texts=[ordered]@{}
    foreach($name in (Get-AFUserExperienceTexts $null).PSObject.Properties.Name){$texts[$name]=[string](Get-ConsoleEditorValue ('uxText_'+$name))}
    return Convert-AFUserExperience ([pscustomobject]@{
        enabled=((Get-ConsoleEditorValue 'uxEnabled') -eq 'true')
        theme=(Get-ConsoleEditorValue 'uxTheme')
        logoPath=(Get-ConsoleEditorValue 'uxLogoPath')
        organizationName=(Get-ConsoleEditorValue 'uxOrganization')
        policy=[pscustomobject]@{
            mode=(Get-ConsoleEditorValue 'uxMode');allowDeferral=((Get-ConsoleEditorValue 'uxAllowDeferral') -eq 'true')
            deferType=(Get-ConsoleEditorValue 'uxDeferType');deferLimit=$limit
            timeoutAction=(Get-ConsoleEditorValue 'uxTimeoutAction');focusAssist=(Get-ConsoleEditorValue 'uxFocusAssist')
        }
        timeoutMinutes=$timeout
        texts=[pscustomobject]$texts
    })
}

function Set-ConsoleUserExperienceSettings($Entry,$Settings){
    # Omit untouched defaults, but retain text customizations even while dialogs
    # are disabled so enabling them later does not discard the administrator's work.
    $defaults=Get-AFUserExperience ([pscustomobject]@{})
    $isDefault=(-not $Settings.enabled -and $Settings.theme -eq 'Windows' -and -not $Settings.logoPath -and -not $Settings.organizationName -and $Settings.timeoutMinutes -eq 105)
    foreach($name in $defaults.policy.PSObject.Properties.Name){if($Settings.policy.$name -cne $defaults.policy.$name){$isDefault=$false;break}}
    foreach($name in $defaults.texts.PSObject.Properties.Name){
        if((Get-AppForgeProperty $Settings.texts $name '') -cne $defaults.texts.$name){$isDefault=$false;break}
    }
    Set-ConsoleOptionalEditorSetting $Entry 'userExperience' $Settings $isDefault
}

function Show-ConsoleUserExperiencePreview {
    $settings=Read-ConsoleUserExperienceSettings
    $settings.enabled=$true
    $name=Get-ConsoleEditorValue 'name';if(-not $name){$name='Application preview'}
    $running=@(([string](Get-ConsoleEditorValue 'deferIfRunning')).Split(',')|ForEach-Object {$_.Trim()}|Where-Object {$_})
    $app=[pscustomobject]@{id='prompt-preview';name=$name;architecture='x64';deferIfRunning=$running;userExperience=$settings;restartBehavior='basedOnReturnCode'}
    $assets=Get-AFUserExperienceAssets $app
    $folder=Assert-AppForgePlainPath (Join-Path $script:Console.state ('prompt-preview/'+[guid]::NewGuid().ToString('N')))
    $null=New-Item -ItemType Directory -Path $folder -Force
    $config=New-AFUserExperienceConfiguration $app '1.0.0'
    if($assets.logo){Copy-Item -LiteralPath $assets.logo -Destination (Join-Path $folder $config.logoFile)}
    $path=Join-Path $folder 'preview.json'
    [IO.File]::WriteAllText($path,($config|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
    $arguments=@('--preview')
    $arguments+=@('--config',('"'+$path+'"'))
    # A clicked preview is an explicitly requested visible window, never a gate.
    Start-Process -FilePath $assets.binary -ArgumentList $arguments -WindowStyle Normal|Out-Null
}
