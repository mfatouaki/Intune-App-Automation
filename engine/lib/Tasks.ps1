function New-AFTaskPlan([string]$ServiceAccount,[int]$IntervalMinutes) {
    if ($ServiceAccount -notmatch '^[^\\\s]+\\[^\\\s]+\$$') { throw 'Use a dedicated gMSA in the form DOMAIN\svc-intuneapps$. This tool does not store a service-account password.' }
    if ($IntervalMinutes -lt 15 -or $IntervalMinutes -gt 1440) { throw 'Interval must be between 15 and 1440 minutes.' }
    $config = Get-AFConfig
    return @{ name = 'IntuneAppAutomation-' + $config.instanceId.Substring(0,12); account = $ServiceAccount; interval = $IntervalMinutes; data = $script:AppForgeRoot; executable = Join-Path ([Environment]::GetFolderPath('System')) 'WindowsPowerShell\v1.0\powershell.exe'; arguments = '-NoProfile -NonInteractive -WindowStyle Hidden -File "' + (Join-Path $script:AFRoot 'scripts\Run-Scheduled.ps1') + '" -DataDirectory "' + $script:AppForgeRoot + '"'; description = 'Intune App Automation authorized updates; root=' + $script:AFRoot }
}
function Install-AFTask([string]$ServiceAccount,[int]$IntervalMinutes) {
    $current = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $current.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run this tool as administrator to register the gMSA scheduled task.' }
    $plan = New-AFTaskPlan $ServiceAccount $IntervalMinutes
    $config = Get-AFConfig
    # Manual applications only prepare. Enabled policies require the Graph
    # certificate's private-key ACL for this gMSA, never personal credentials.
    $sid = ([Security.Principal.NTAccount]::new($ServiceAccount)).Translate([Security.Principal.SecurityIdentifier])
    if ((Get-AFAuthenticationMethod $config.connection) -eq 'secret') {
        $null=Get-AFSecretExpiry $config.connection
        $location=Get-AFServiceSecretLocation $config.connection $sid.Value
        if (-not [IO.File]::Exists($location.path)) { throw 'Provision the client secret for this service account before registering the task.' }
        Assert-AFServiceSecretAccess $location.path $sid.Value
    }
    $legacyName='AppForgeGUI-'+$config.instanceId.Substring(0,12)
    if (@(Get-ScheduledTask -TaskName $legacyName -TaskPath '\' -ErrorAction SilentlyContinue).Count) { throw 'A legacy scheduled task exists. Remove it using this instance before registering the renamed task.' }
    if (-not @(Get-ScheduledTask -TaskName $plan.name -TaskPath '\' -ErrorAction SilentlyContinue).Count) {
        $action = New-ScheduledTaskAction -Execute $plan.executable -Argument $plan.arguments -WorkingDirectory $script:AFRoot
        $trigger = New-ScheduledTaskTrigger -Once -At ([DateTime]::Now.AddMinutes(1)) -RepetitionInterval ([TimeSpan]::FromMinutes($IntervalMinutes))
        # Password logon is the documented gMSA Task Scheduler mode: LSA supplies the managed password.
        $principal = New-ScheduledTaskPrincipal -UserId $ServiceAccount -LogonType Password -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit ([TimeSpan]::FromHours(3))
        $null = Register-ScheduledTask -TaskName $plan.name -TaskPath '\' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description $plan.description
    } else { throw 'This scheduled task already exists. Remove it explicitly before changing its schedule.' }
    $config.scheduler = [PSCustomObject]@{ enabled = $true; intervalMinutes = $IntervalMinutes; serviceAccount = $ServiceAccount; taskName = $plan.name }
    $null = Save-AFConfig $config $config.revision
    Write-AFAudit 'scheduled-task-installed' $plan.name 'gMSA, no interactive session required. Verify file/private-key access and AD permissions on the target server.'
    return $plan
}
function Remove-AFTask {
    $config = Get-AFConfig; $name = [string]$config.scheduler.taskName
    if (-not $name) { throw 'No scheduled task registered.' }
    $task = Get-ScheduledTask -TaskName $name -TaskPath '\' -ErrorAction Stop
    $plan = New-AFTaskPlan $config.scheduler.serviceAccount $config.scheduler.intervalMinutes
    $descriptions = @($plan.description,('AppForgeGUI preparation only; root=' + $script:AFRoot),('AppForgeGUI authorized updates; root=' + $script:AFRoot))
    $names=@($plan.name,('AppForgeGUI-'+$config.instanceId.Substring(0,12)))
    if ($name -cnotin $names -or $task.Description -cnotin $descriptions -or @($task.Actions).Count -ne 1 -or $task.Actions[0].Arguments -cne $plan.arguments -or $task.Actions[0].Execute -ine $plan.executable -or $task.Principal.UserId -ine $config.scheduler.serviceAccount) { throw 'Scheduled task is not recognized; nothing removed.' }
    $config.scheduler.enabled = $false
    $null = Save-AFConfig $config $config.revision
    Unregister-ScheduledTask -TaskName $name -TaskPath '\' -Confirm:$false
    Write-AFAudit 'scheduled-task-removed' $name 'Intune assignments unchanged.'
}
