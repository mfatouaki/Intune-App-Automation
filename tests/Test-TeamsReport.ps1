# Offline contract for the Teams run report: only Microsoft webhook hosts, quiet runs send nothing.
[CmdletBinding()]
param([string]$Root='')
$ErrorActionPreference='Stop'
if(-not $Root){$Root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))}
. (Join-Path $Root 'engine\lib\Core.ps1'); . (Join-Path $Root 'lib\Runner.ps1')
$script:checks=0;$script:posts=[Collections.Generic.List[object]]::new()
function Check($Condition,[string]$Message){if(-not $Condition){throw ('FAIL: '+$Message)};$script:checks++}
function Invoke-RestMethod{param($Method,$Uri,$Body,$ContentType,$MaximumRedirection,$TimeoutSec,[switch]$UseBasicParsing)$script:posts.Add(@{uri=[string]$Uri;body=[Text.Encoding]::UTF8.GetString($Body)})}
function New-Doc([string]$Url){[pscustomobject]@{reporting=[pscustomobject]@{teamsWebhookUrl=$Url}}}
$hook='https://prod-01.westeurope.logic.azure.com/workflows/abc/triggers/manual/paths/invoke?sig=x'
$quiet=@{mode='Check';results=@([pscustomobject]@{app='7-Zip';status='Up to date';sourceVersion='26.06';detail=''})}
$busy=@{mode='Publish';results=@([pscustomobject]@{app='7-Zip';status='Published';sourceVersion='26.07';detail=''},[pscustomobject]@{app='VS Code';status='Error';sourceVersion='';detail='Hash mismatch'},[pscustomobject]@{app='PuTTY';status='Up to date';sourceVersion='0.85';detail=''})}

Send-UpdateTeamsReport ([pscustomobject]@{}) $busy ''
Check ($script:posts.Count -eq 0) 'No webhook configured: nothing sent'
Send-UpdateTeamsReport (New-Doc $hook) $quiet ''
Check ($script:posts.Count -eq 0) 'Quiet run (all up to date): nothing sent'
Send-UpdateTeamsReport (New-Doc $hook) $busy ''
Check ($script:posts.Count -eq 1 -and $script:posts[0].uri -eq $hook) 'Run with changes posts once to the configured webhook'
$card=($script:posts[0].body|ConvertFrom-Json).attachments[0]
Check ($card.contentType -eq 'application/vnd.microsoft.card.adaptive') 'Payload is an Adaptive Card message'
$text=($card.content.body|ForEach-Object {$_.text}) -join "`n"
Check ($text -match '7-Zip\*\* - Published 26\.07' -and $text -match 'VS Code\*\* - Error: Hash mismatch' -and $text -notmatch 'PuTTY\*\*') 'Card lists changes and errors, not up-to-date apps'
Check ($text -match 'attention needed' -and $text -match 'Up to date: 1') 'Card flags errors and shows counts'
Send-UpdateTeamsReport (New-Doc $hook) @{mode='Publish';results=@()} 'Connection refused'
Check ($script:posts.Count -eq 2 -and $script:posts[1].body -match 'Run failed: Connection refused') 'A failed run is always reported'
foreach($bad in @('http://prod.logic.azure.com/x','https://evil.example.com/hook','https://user:pw@prod.logic.azure.com/x','https://logic.azure.com.evil.net/x')){
    $rejected=$false;try{Send-UpdateTeamsReport (New-Doc $bad) $busy ''}catch{$rejected=$true}
    Check $rejected ('Webhook rejected: '+$bad)
}
Check ($script:posts.Count -eq 2) 'Rejected webhooks receive nothing'
Write-Output ("{0} checks passed." -f $script:checks)
