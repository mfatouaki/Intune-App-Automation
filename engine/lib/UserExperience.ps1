# Declarative packaging metadata only. Endpoint actions live in our optional
# component; importing this module never closes processes or restarts Windows.
function Get-AFUserExperienceTexts($Value) {
    if($null -ne $Value -and $Value -isnot [pscustomobject] -and $Value -isnot [Collections.IDictionary]){throw 'userExperience.texts must be a JSON object.'}
    $texts=[ordered]@{
        closeTitle='An update is ready'
        closeMessage='Save your work before updating {appName}. Close All and Install closes the listed apps; unsaved changes may be lost.'
        closePrimaryButton='Close All and Install'
        closeLaterButton='Snooze Install'
        deferralMessage='You can postpone this installation. Intune controls the next attempt.'
        enforcedMessage='This installation can no longer be postponed. Save your work. The listed apps will close when the countdown ends.'
        countdownMessage='Time remaining: {minutes} minute(s).'
    }
    $names=if($Value -is [Collections.IDictionary]){@($Value.Keys)}elseif($null -ne $Value){@($Value.PSObject.Properties.Name)}else{@()}
    # Earlier JSON may contain restart text. Accept known legacy fields, but
    # omit them on save: Intune now owns the restart experience.
    $legacy=@('restartTitle','restartMessage','restartNowButton','restartLaterButton','reminderMessage','forceTitle','forceMessage','forcePrimaryButton')
    $oldDefaults=@{closeTitle='Close apps to update';closeMessage='Save your work. Unsaved changes may be lost. Close the apps below to update {appName}, or choose Update later.';closePrimaryButton='Close apps and update';closeLaterButton='Update later'}
    if(@($names|Where-Object {$_ -cnotin (@($texts.Keys)+$legacy)}).Count){throw 'Unknown userExperience.texts field.'}
    foreach($name in $names){
        $text=Get-AppForgeProperty $Value $name ''
        if($text -isnot [string]){throw ('Dialog text must be a string: '+$name)}
        $limit=if($name -like '*Button'){120}elseif($name -like '*Title'){200}else{2000}
        if($text.Length -gt $limit -or $text -match '[\x00-\x08\x0B\x0C\x0E-\x1F]' -or ($name -like '*Button' -and $text -match '[\r\n\t]')){throw ('Invalid or oversized dialog text: '+$name)}
        if(@([regex]::Matches($text,'\{[^{}]+\}')|Where-Object {$_.Value -cnotin @('{appName}','{version}','{minutes}','{organizationName}','{remainingDeferrals}','{deferUntil}')}).Count){throw ('Unknown dialog text variable: '+$name)}
        if($name -cnotin $legacy -and -not [string]::IsNullOrWhiteSpace($text) -and -not ($oldDefaults.ContainsKey($name) -and $text -ceq $oldDefaults[$name])){$texts[$name]=$text}
    }
    return [pscustomobject]$texts
}

function Convert-AFConflictPolicy($Value) {
    if($null -ne $Value -and $Value -isnot [pscustomobject] -and $Value -isnot [Collections.IDictionary]){throw 'userExperience.policy must be a JSON object.'}
    $names=if($Value -is [Collections.IDictionary]){@($Value.Keys)}elseif($null -ne $Value){@($Value.PSObject.Properties.Name)}else{@()}
    if(@($names|Where-Object {$_ -cnotin @('mode','allowDeferral','deferType','deferLimit','timeoutAction','focusAssist')}).Count){throw 'Unknown conflicting-process policy setting.'}
    $mode=Get-AppForgeProperty $Value 'mode' 'notify'
    $allow=Get-AppForgeProperty $Value 'allowDeferral' $true
    $type=Get-AppForgeProperty $Value 'deferType' 'unlimited'
    $limit=Get-AppForgeProperty $Value 'deferLimit' 5
    $timeout=Get-AppForgeProperty $Value 'timeoutAction' 'defer'
    $focus=Get-AppForgeProperty $Value 'focusAssist' 'defer'
    if($mode -cnotin @('notify','perform','skip','close') -or $allow -isnot [bool] -or $type -cnotin @('unlimited','count','days') -or $timeout -cnotin @('defer','close') -or $focus -cnotin @('defer','always','afterLimit')){throw 'Invalid conflicting-process policy. Select the documented mode, deferral, timeout and Focus Assist options.'}
    $maximum=if($type -ceq 'days'){15}else{999}
    if(($limit -isnot [int] -and $limit -isnot [long]) -or $limit -lt 1 -or $limit -gt $maximum){throw ('Deferral limit must be an integer from 1 to '+$maximum+'.')}
    return [pscustomobject]@{mode=$mode;allowDeferral=$allow;deferType=$type;deferLimit=[int]$limit;timeoutAction=$timeout;focusAssist=$focus}
}

function Convert-AFUserExperience($Value) {
    if($null -ne $Value -and $Value -isnot [pscustomobject] -and $Value -isnot [Collections.IDictionary]){throw 'userExperience must be a JSON object.'}
    $allowed=@('enabled','theme','logoPath','organizationName','policy','restartNotice','timeoutMinutes','restartReminderMinutes','texts')
    $names=if($Value -is [Collections.IDictionary]){@($Value.Keys)}elseif($null -ne $Value){@($Value.PSObject.Properties.Name)}else{@()}
    if(@($names|Where-Object {$_ -notin $allowed}).Count){throw 'Unknown userExperience setting. Use enabled, theme, logoPath, organizationName, policy, timeoutMinutes or texts. Intune handles restarts.'}
    $enabled=Get-AppForgeProperty $Value 'enabled' $false
    $restart=Get-AppForgeProperty $Value 'restartNotice' $false
    $timeout=Get-AppForgeProperty $Value 'timeoutMinutes' 105
    $reminder=Get-AppForgeProperty $Value 'restartReminderMinutes' 30
    $theme=[string](Get-AppForgeProperty $Value 'theme' 'Windows')
    $logo=[string](Get-AppForgeProperty $Value 'logoPath' '')
    $organization=Get-AppForgeProperty $Value 'organizationName' ''
    if($organization -isnot [string] -or $organization.Length -gt 200 -or $organization -match '[\x00-\x1F]'){throw 'Organization name must be a single line of up to 200 characters.'}
    $policy=Convert-AFConflictPolicy (Get-AppForgeProperty $Value 'policy' $null)
    if($enabled -isnot [bool] -or $restart -isnot [bool]){throw 'User experience enabled and restartNotice must be booleans.'}
    if(($timeout -isnot [int] -and $timeout -isnot [long]) -or $timeout -lt 1 -or $timeout -gt 1425){throw 'User experience timeoutMinutes must be an integer from 1 to 1425 (15 minutes are reserved for installation).'}
    if(($reminder -isnot [int] -and $reminder -isnot [long]) -or $reminder -lt 1 -or $reminder -gt 1440){throw 'restartReminderMinutes must be an integer from 1 to 1440.'}
    $texts=Get-AFUserExperienceTexts (Get-AppForgeProperty $Value 'texts' $null)
    if($theme -notin @('Windows','Light','Dark')){throw 'User experience theme must be Windows, Light or Dark.'}
    $theme=@('Windows','Light','Dark')|Where-Object {$_ -ieq $theme}|Select-Object -First 1
    if($logo){
        $logo=Assert-AppForgePlainPath $logo
        if(-not [IO.File]::Exists($logo) -or [IO.Path]::GetExtension($logo).ToLowerInvariant() -notin @('.png','.jpg','.jpeg') -or (Get-Item -LiteralPath $logo).Length -gt 1048576){throw 'The prompt logo must be an existing PNG/JPEG smaller than 1 MB.'}
        Add-Type -AssemblyName System.Drawing
        $image=[Drawing.Image]::FromFile($logo)
        try{if($image.Width -gt 2048 -or $image.Height -gt 2048){throw 'The prompt logo exceeds 2048 pixels.'}}finally{$image.Dispose()}
    }
    return [pscustomobject]@{enabled=$enabled;theme=$theme;logoPath=$logo;organizationName=$organization;policy=$policy;timeoutMinutes=[int]$timeout;texts=$texts}
}

function Get-AFUserExperience($App) {
    return Convert-AFUserExperience (Get-AppForgeProperty $App 'userExperience' $null)
}

function Assert-AFUserExperienceTextSize($Texts,[string]$ApplicationName,[string]$Version,[int]$Minutes,[string]$OrganizationName='') {
    $variables=@{appName=$ApplicationName;version=$Version;minutes=$Minutes.ToString([Globalization.CultureInfo]::InvariantCulture);organizationName=$OrganizationName;remainingDeferrals='Not count-based';deferUntil='9999-12-31 23:59 UTC'}
    foreach($property in $Texts.PSObject.Properties){
        $text=[regex]::Replace([string]$property.Value,'\{(appName|version|minutes|organizationName|remainingDeferrals|deferUntil)\}',[Text.RegularExpressions.MatchEvaluator]{param($match)$variables[$match.Groups[1].Value]})
        $limit=if($property.Name -like '*Button'){240}elseif($property.Name -like '*Title'){500}else{4000}
        if($text.Length -gt $limit){throw ('Expanded dialog text is too long: '+$property.Name)}
    }
}

function Get-AFUserExperienceAssets($App) {
    $settings=Get-AFUserExperience $App
    if(-not $settings.enabled){return $null}
    $relative='engine/tools/UserPrompt/IntuneAppAutomation.UserPrompt.exe'
    $root=[IO.Path]::GetFullPath((Join-Path $script:AFRoot '..'))
    $binary=Assert-AppForgePlainPath (Join-Path $root $relative)
    if(-not [IO.File]::Exists($binary)){throw 'The WPF prompt component has not been built. Build client/UserPrompt/Build-UserPrompt.ps1 and sign it before enabling user experience.'}
    # Delivery metadata lives beside the app, outside its mutable state directory.
    $inventoryPath=Assert-AppForgePlainPath (Join-Path $root 'runtime-files.json')
    if(-not [IO.File]::Exists($inventoryPath) -or (Get-Item -LiteralPath $inventoryPath).Length -gt 1048576){throw 'The delivery runtime inventory is missing or exceeds 1 MB.'}
    $inventory=[IO.File]::ReadAllText($inventoryPath)|ConvertFrom-Json
    $key=@($inventory.files|Where-Object {([string]$_).Replace('\','/') -ceq $relative})
    if($key.Count -ne 1){throw 'The WPF component is missing from the delivery inventory. Run its build script and refresh the signed delivery.'}
    $expected=Get-AppForgeProperty $inventory.hashes ([string]$key[0]) ''
    $hash=(Get-FileHash -LiteralPath $binary -Algorithm SHA256).Hash.ToLowerInvariant()
    if($expected -notmatch '^[a-fA-F0-9]{64}$' -or $hash -ine $expected){throw 'The WPF component does not match the delivery inventory.'}
    $logoHash=if($settings.logoPath){(Get-FileHash -LiteralPath $settings.logoPath -Algorithm SHA256).Hash.ToLowerInvariant()}else{''}
    return [pscustomobject]@{binary=$binary;sha256=$hash;logo=$settings.logoPath;logoSha256=$logoHash}
}

function New-AFUserExperienceConfiguration($App,[string]$Version) {
    $settings=Get-AFUserExperience $App
    $options=Get-AFAppOptions $App
    Assert-AFUserExperienceTextSize $settings.texts ([string]$App.name) $Version $settings.timeoutMinutes $settings.organizationName
    $logo=if($settings.logoPath){'Logo'+[IO.Path]::GetExtension($settings.logoPath).ToLowerInvariant()}else{''}
    $config=[ordered]@{
        schemaVersion=3
        applicationId=[string]$App.id
        applicationName=[string]$App.name
        version=$Version
        theme=$settings.theme
        logoFile=$logo
        processes=@($options.deferIfRunning)
        timeoutSeconds=$settings.timeoutMinutes*60
        texts=$settings.texts
        organizationName=$settings.organizationName
        policy=$settings.policy
    }
    if([Text.Encoding]::UTF8.GetByteCount(($config|ConvertTo-Json -Depth 8)) -gt 32768){throw 'Prompt configuration exceeds 32 KB.'}
    return $config
}

function Add-AFUserExperiencePayload($App,[string]$Version,[string]$Payload) {
    $assets=Get-AFUserExperienceAssets $App
    if($null -eq $assets){return}
    $folder=Join-Path $Payload 'UserExperience'
    $null=New-Item -ItemType Directory -Path $folder -Force
    $target=Join-Path $folder 'IntuneAppAutomation.UserPrompt.exe'
    Copy-Item -LiteralPath $assets.binary -Destination $target
    if((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ine $assets.sha256){throw 'The WPF component changed while copying.'}
    if((Get-AFUserExperience $App).policy.mode -cne 'perform' -and -not @((Get-AFAppOptions $App).deferIfRunning).Count){throw 'User dialogs only appear when a listed program is running. Add at least one program to close, such as notepad++.exe, or choose perform.'}
    $config=New-AFUserExperienceConfiguration $App $Version
    if($assets.logo){
        $logoTarget=Join-Path $folder $config.logoFile
        Copy-Item -LiteralPath $assets.logo -Destination $logoTarget
        if((Get-FileHash -LiteralPath $logoTarget -Algorithm SHA256).Hash -ine $assets.logoSha256){throw 'The prompt logo changed while copying.'}
    }
    [IO.File]::WriteAllText((Join-Path $folder 'prompt.json'),($config|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
}

function Add-AFUserExperienceTemplates($App,$Templates) {
    $settings=Get-AFUserExperience $App
    if(-not $settings.enabled){return $Templates}
    $marker='rem Intune App Automation user experience'
    $launcher='"%~dp0UserExperience\IntuneAppAutomation.UserPrompt.exe"'
    $config='"%~dp0UserExperience\prompt.json"'
    foreach($name in @('Install-Application.cmd','Uninstall-Application.cmd')){
        if(-not $Templates.ContainsKey($name)){continue}
        $text=[string]$Templates[$name]
        if($text.Contains($marker)){continue}
        $ending='(?im)^exit /b %errorlevel%\s*$'
        if([regex]::Matches($text,$ending).Count -ne 1){throw 'The native wrapper must preserve one installer exit code before adding user experience.'}
        $intent=if($name -eq 'Uninstall-Application.cmd'){' --uninstall'}else{''}
        # Reset deferrals only after vendor success. A reset failure cannot replace
        # the original installation result or suppress Intune's reboot handling.
        $tail='set "IAA_INSTALL_EXIT=%ERRORLEVEL%"'+"`r`n"
        foreach($success in @(0,1707,3010,1641)){$tail+='if "%IAA_INSTALL_EXIT%"=="'+$success+'" '+$launcher+' --complete'+$intent+' --config '+$config+"`r`n"}
        $tail+='exit /b %IAA_INSTALL_EXIT%'
        $text=[regex]::Replace($text,$ending,[Text.RegularExpressions.MatchEvaluator]{param($match)$tail})
        $gate=$marker+"`r`n"+$launcher+' --gate'+$intent+' --config '+$config+"`r`n"+'if not "%ERRORLEVEL%"=="0" exit /b 1618'+"`r`n"
        if($text.Contains('setlocal DisableDelayedExpansion')){
            $text=$text.Replace('setlocal DisableDelayedExpansion','setlocal DisableDelayedExpansion'+"`r`n"+$gate)
        }else{$text=$text.Replace('@echo off','@echo off'+"`r`n"+'setlocal DisableDelayedExpansion'+"`r`n"+$gate)}
        $Templates[$name]=$text
    }
    return $Templates
}

