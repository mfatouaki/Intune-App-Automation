# Offline contract for per-app assignment settings: notifications, installation deadline, restart grace period.
[CmdletBinding()]
param([string]$Root='')
$ErrorActionPreference='Stop'
if(-not $Root){$Root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))}
. (Join-Path $Root 'engine\lib\Core.ps1')
$script:checks=0
function Check($Condition,[string]$Message){if(-not $Condition){throw ('FAIL: '+$Message)};$script:checks++}
$g='11111111-2222-3333-4444-555555555555';$g2='aaaaaaaa-2222-3333-4444-555555555555'

$plain=(Get-AFAssignments ([pscustomobject]@{assignments=@([pscustomobject]@{groupId=$g;intent='required';exclude=$false})}))[0]
Check ($null -eq $plain.PSObject.Properties['settings']) 'Default settings add nothing, so existing deployment hashes do not change'
$body=New-AFAssignmentBody $plain
Check ($body.settings.notifications -eq 'showAll' -and -not $body.settings.Contains('installTimeSettings')) 'Default assignment body is unchanged'

$app=[pscustomobject]@{assignmentSettings=[pscustomobject]@{notifications='hideAll';deadlineDays=3;restartGraceMinutes=60};assignments=@([pscustomobject]@{groupId=$g;intent='required';exclude=$false},[pscustomobject]@{groupId=$g2;intent='available';exclude=$false})}
$targets=Get-AFAssignments $app
$required=New-AFAssignmentBody ($targets|Where-Object groupId -EQ $g)
Check ($required.settings.notifications -eq 'hideAll') 'Notifications reach the assignment'
Check ($required.settings.installTimeSettings.deadlineDateTime -eq [DateTime]::UtcNow.Date.AddDays(3).ToString('yyyy-MM-ddTHH:mm:ssZ')) 'Required install gets the deadline'
Check ($required.settings.restartSettings.gracePeriodInMinutes -eq 60) 'Required install gets the restart grace period'
$available=New-AFAssignmentBody ($targets|Where-Object groupId -EQ $g2)
Check ($available.settings.notifications -eq 'hideAll' -and -not $available.settings.Contains('installTimeSettings') -and -not $available.settings.Contains('restartSettings')) 'Available install gets notifications only'
Check (((Get-AFAssignments ([pscustomobject]@{assignments=$targets}))|Where-Object groupId -EQ $g).settings.deadlineDays -eq 3) 'Normalized targets keep their settings'
$excluded=Get-AFAssignments ([pscustomobject]@{assignmentSettings=[pscustomobject]@{notifications='hideAll'};assignments=@([pscustomobject]@{groupId=$g;intent='required';exclude=$true})})
Check ($null -eq $excluded[0].PSObject.Properties['settings']) 'Exclusions carry no settings'
foreach($bad in @(@{notifications='loud'},@{deadlineDays=91},@{deadlineDays='3'},@{restartGraceMinutes=2})){
    $rejected=$false;try{$null=Get-AFAssignmentSettings ([pscustomobject]$bad)}catch{$rejected=$true}
    Check $rejected ('Invalid setting rejected: '+(($bad.GetEnumerator()|ForEach-Object {$_.Key+'='+$_.Value}) -join ','))
}
Write-Output ("{0} checks passed." -f $script:checks)
