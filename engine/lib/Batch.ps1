function Invoke-AFPrepareSelection([switch]$DiscoverOnly) {
    $config = Get-AFConfig
    $apps = @($config.apps | Where-Object { $_.selected -eq $true })
    if (-not $apps.Count) { throw 'Select and save at least one application.' }
    if ($apps.Count -gt 500) { throw 'Maximum 500 apps per batch.' }
    $rows = [Collections.Generic.List[object]]::new()
    foreach ($app in $apps) {
        Assert-AppForgeNotCancelled
        if ((Get-AFConfig).revision -ne $config.revision) { throw 'Configuration changed during the batch. Completed operations are preserved in History.' }
        if (Get-AppForgeProperty $app 'suspended' $false) {
            $rows.Add([PSCustomObject]@{ application = $app.name; appId = $app.id; status = 'Skipped'; version = ''; category='Paused'; action='Resume when needed'; detail = 'Application paused' }); continue
        }
        try {
            $result = Invoke-AFPrepare -AppId $app.id -DiscoverOnly:$DiscoverOnly -ExpectedRevision $config.revision
            $rows.Add([PSCustomObject]@{ application = $app.name; appId = $app.id; status = 'Completed'; version = [string]$result.version; category=''; action=''; detail = $(if ($DiscoverOnly) { 'Source verified' } else { 'Preparation completed; nothing published' }) })
        } catch {
            Assert-AppForgeNotCancelled
            if ((Get-AFConfig).revision -ne $config.revision) { throw 'Configuration changed during the batch. Completed operations are preserved in History.' }
            $problem=Get-AFUpdateProblem $_.Exception.Message
            $rows.Add([PSCustomObject]@{ application = $app.name; appId = $app.id; status = 'Error'; version = ''; category=$problem.category; action=$problem.action; detail = $_.Exception.Message })
        }
    }
    Write-AFAudit 'selection-processed' '' ('Batch of ' + $apps.Count + ' applications; no Intune publication.')
    return ,@($rows.ToArray())
}
