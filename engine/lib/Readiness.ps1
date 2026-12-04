function Get-AFAppSetupState($App) {
    $missing = [Collections.Generic.List[string]]::new()
    try { $null = Convert-AFApp $App } catch { $missing.Add($_.Exception.Message) }
    if (-not @((Get-AppForgeProperty $App 'trustedPublishers' @()) | Where-Object { $_ }).Count) { $missing.Add('Approved Authenticode publisher') }
    if (-not (Get-AppForgeProperty $App 'downloadHosts' '') -and $App.sourceType -ne 'local') { $missing.Add('Approved download domains') }
    if ($App.installerType -eq 'exe' -and -not (Get-AppForgeProperty $App 'installArgs' '')) { $missing.Add('EXE silent install arguments') }
    $ready = $missing.Count -eq 0
    $pilotMissing = -not @((Get-AFAssignments $App)|Where-Object {-not $_.exclude}).Count
    $label = if (Get-AppForgeProperty $App 'suspended' $false) { 'Paused' } elseif (-not $ready) { 'Needs configuration (' + $missing.Count + ')' } elseif ($pilotMissing) { 'Ready to prepare / choose groups to publish' } else { 'Ready to prepare' }
    return @{ readyToPrepare = $ready; pilotMissing = $pilotMissing; label = $label; missing = @($missing.ToArray()); summary = $(if ($missing.Count) { $missing -join "`n" } else { 'Configuration complete. Download integrity and packaging tools will be checked during preparation.' }) }
}
