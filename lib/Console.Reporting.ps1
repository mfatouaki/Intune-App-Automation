# Local Reporting UI. Saving and previewing never authenticate or send email.
function Get-ConsoleReportingSummary {
    $controls=$script:Console.controls
    $days=if($controls.ReportPeriodBox.SelectedIndex -eq 1){30}else{7}
    $filter=[string]$controls.ReportFilterBox.SelectedItem
    return New-UpdateReportingSummary (Read-UpdateReportingHistory $script:Console.state $script:Console.document) $script:Console.document $days -AppFilter $controls.ReportSearchBox.Text.Trim() -StatusFilter $filter
}
function Update-ConsoleReporting {
    if(-not $script:Console.reportingReady){return}
    $summary=Get-ConsoleReportingSummary
    $script:Console.reportingSummary=$summary
    $c=$script:Console.controls
    $c.ReportCheckedText.Text=[string]$summary.checkedApps
    $c.ReportPublishedText.Text=[string]$summary.published
    $c.ReportAttentionText.Text=[string]$summary.needsAttention
    $c.ReportHistoryText.Text=$summary.historyNote
    $last=if($summary.lastSuccessfulRun){(Get-UpdateReportUtc $summary.lastSuccessfulRun).ToString('yyyy-MM-dd HH:mm')+' UTC'}else{'Not recorded'}
    $c.ReportHealthText.Text='Last successful update run: '+$last+' | Source issues: '+$summary.sourceIssues+' | Profiles to review: '+$summary.profileIssues+' | Dependency links updated: '+$summary.dependenciesUpdated
    $c.ReportRecurringText.Text=if($summary.recurring.Count){(@($summary.recurring|Select-Object -First 5|ForEach-Object {$_.app+': '+$_.occurrences+' runs - '+$_.action}) -join "`r`n")}else{'No recurring issues in the selected period.'}
    $c.ReportingGrid.ItemsSource=Add-ConsoleLocalTime $summary.rows
    $c.ReportEmptyText.Visibility=if($summary.rows.Count){'Collapsed'}else{'Visible'}
    $email=@(Get-UpdateEmailHistory $script:Console.state|Select-Object -First 1)
    $enabled=(Get-UpdateEmailSettings $script:Console.document).enabled
    $c.ReportEmailStatusText.Text=if(-not $enabled){'Email reporting is disabled. Preview and exports are available.'}elseif($email.Count){'Latest email: '+$email[0].state+' - '+$email[0].message}else{'Email reporting is enabled. The next run with changes or errors will produce a report.'}
    if(-not $c.ReportingGrid.SelectedItem){$c.ReportActionText.Text='Select a result to see its details and recommended action.'}
}
function Read-ConsoleEmailSettings {
    $c=$script:Console.controls
    $recipients=@($c.ReportRecipientsBox.Text -split '[;,\r\n]+'|ForEach-Object {$_.Trim()}|Where-Object {$_})
    $email=[pscustomobject]@{enabled=($c.ReportEmailEnabled.IsChecked -eq $true);sender=$c.ReportSenderBox.Text.Trim();to=$recipients;summaryDays=$(if($c.ReportEmailPeriodBox.SelectedIndex -eq 1){30}else{7})}
    return Get-UpdateEmailSettings ([pscustomobject]@{reporting=[pscustomobject]@{email=$email}}) -Validate
}
function Save-ConsoleEmailSettings {
    if($script:Console.busy){throw 'Wait for the current operation before changing reporting settings.'}
    $settings=Read-ConsoleEmailSettings
    $previous=$script:Console.document
    $copy=$previous|ConvertTo-Json -Depth 30|ConvertFrom-Json
    $reporting=Get-UpdateReportProperty $copy 'reporting' $null
    if($null -eq $reporting){$reporting=[pscustomobject]@{};$copy|Add-Member reporting $reporting -Force}
    $email=Get-UpdateReportProperty $reporting 'email' $null
    if($null -eq $email){$email=[pscustomobject]@{};$reporting|Add-Member email $email -Force}
    foreach($property in $settings.PSObject.Properties){$email|Add-Member $property.Name $property.Value -Force}
    $script:Console.document=$copy
    try{Save-ConsoleDocument}catch{$script:Console.document=$previous;throw}
    Update-ConsoleReporting
    $script:Console.controls.StatusText.Text='Reporting settings saved. No email was sent.'
}
function Select-ConsoleReportExport([ValidateSet('HTML','CSV')][string]$Format) {
    $dialog=[Microsoft.Win32.SaveFileDialog]::new()
    $dialog.Title='Export '+$Format+' report'
    $dialog.Filter=if($Format -eq 'HTML'){'HTML report (*.html)|*.html'}else{'CSV report (*.csv)|*.csv'}
    $dialog.FileName='Intune-Update-Report-'+[DateTime]::UtcNow.ToString('yyyyMMdd')+'.'+$Format.ToLowerInvariant()
    if($dialog.ShowDialog($script:Console.window)){return $dialog.FileName}
    return ''
}
function Open-ConsoleReportPreview([string]$Path) {
    # A local generated document, opened only by the user's Preview button.
    $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Path;$info.UseShellExecute=$true
    $null=[Diagnostics.Process]::Start($info)
}
function Show-ConsoleReportPreview {
    # Match the actual email period and latest run, independent of table filters.
    $settings=Get-UpdateEmailSettings $script:Console.document
    $summary=New-UpdateReportingSummary (Read-UpdateReportingHistory $script:Console.state $script:Console.document) $script:Console.document $settings.summaryDays
    $html=New-UpdateReportHtml $summary $script:Console.root -CurrentRun
    $folder=Join-Path $script:Console.state 'reporting\preview'
    $null=New-Item -ItemType Directory -Path $folder -Force
    $path=Join-Path $folder 'email-preview.html'
    [IO.File]::WriteAllText($path,$html,[Text.UTF8Encoding]::new($false))
    Open-ConsoleReportPreview $path
    $script:Console.controls.StatusText.Text='Local email preview opened. No email was sent.'
}
function Export-ConsoleReporting([ValidateSet('HTML','CSV')][string]$Format) {
    $path=Select-ConsoleReportExport $Format
    if(-not $path){return}
    $summary=Get-ConsoleReportingSummary
    $text=if($Format -eq 'HTML'){New-UpdateReportHtml $summary $script:Console.root}else{New-UpdateReportCsv $summary}
    [IO.File]::WriteAllText($path,$text,[Text.UTF8Encoding]::new($Format -eq 'CSV'))
    $script:Console.controls.StatusText.Text=$Format+' report exported for the current period and filters.'
}
function Initialize-ConsoleReporting {
    $script:Console.reportingReady=$false
    $c=$script:Console.controls;$settings=Get-UpdateEmailSettings $script:Console.document
    $c.ReportEmailEnabled.IsChecked=$settings.enabled
    $c.ReportSenderBox.Text=$settings.sender
    $c.ReportRecipientsBox.Text=$settings.to -join '; '
    $c.ReportEmailPeriodBox.SelectedIndex=if($settings.summaryDays -eq 30){1}else{0}
    $c.RefreshReportingButton.Add_Click({Invoke-ConsoleSafe {Update-ConsoleReporting;$script:Console.controls.StatusText.Text='Reporting refreshed from local history.'}})
    $c.ReportPeriodBox.Add_SelectionChanged({if($script:Console.reportingReady){Invoke-ConsoleSafe {Update-ConsoleReporting}}})
    $c.ReportFilterBox.Add_SelectionChanged({if($script:Console.reportingReady){Invoke-ConsoleSafe {Update-ConsoleReporting}}})
    $c.ReportSearchBox.Add_TextChanged({if($script:Console.reportingReady){Invoke-ConsoleSafe {Update-ConsoleReporting}}})
    $c.ReportingGrid.Add_SelectionChanged({
        $row=$script:Console.controls.ReportingGrid.SelectedItem
        if($row){$script:Console.controls.ReportActionText.Text=$row.app+' - '+$row.status+"`r`nVersions: "+$(if($row.intuneVersion){$row.intuneVersion}else{'Unknown'})+' -> '+$(if($row.sourceVersion){$row.sourceVersion}else{'Unknown'})+"`r`nConfigured groups: "+$row.groupLabel+"`r`n"+$row.schedule+"`r`n"+$row.detail+$(if($row.action){"`r`nRecommended action: "+$row.action}else{''})}
    })
    $c.PreviewEmailButton.Add_Click({Invoke-ConsoleSafe {Show-ConsoleReportPreview}})
    $c.ExportReportHtmlButton.Add_Click({Invoke-ConsoleSafe {Export-ConsoleReporting HTML}})
    $c.ExportReportCsvButton.Add_Click({Invoke-ConsoleSafe {Export-ConsoleReporting CSV}})
    $c.SaveReportingButton.Add_Click({Invoke-ConsoleSafe {Save-ConsoleEmailSettings}})
    $script:Console.reportingReady=$true
    Update-ConsoleReporting
}
