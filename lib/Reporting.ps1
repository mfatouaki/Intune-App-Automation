# Reporting projections only: no engine initialization, credentials or network.
function Get-UpdateReportProperty($Value,[string]$Name,$Default=$null) {
    if($null -eq $Value){return ,$Default}
    # Interface call: generic dictionaries (Invoke-AFPrepare results) expose Contains only through IDictionary.
    if($Value -is [Collections.IDictionary]){if([Collections.IDictionary].GetMethod('Contains').Invoke($Value,@($Name))){return ,$Value[$Name]};return ,$Default}
    $property=$Value.PSObject.Properties[$Name];if($property){return ,$property.Value};return ,$Default
}
function Get-UpdateReportUtc($Value) {
    $parsed=[DateTimeOffset]::MinValue
    if([DateTimeOffset]::TryParse([string]$Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$parsed)){return $parsed.ToUniversalTime()}
    return $null
}
function Get-UpdateReportHash([string]$Value) {
    $algorithm=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($algorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value)))).Replace('-','').ToLowerInvariant()}finally{$algorithm.Dispose()}
}
function Get-UpdateReportRunId($Report) {
    $id=[string](Get-UpdateReportProperty $Report 'runId' '')
    if($id -match '^[a-fA-F0-9]{32,64}$'){return $id.ToLowerInvariant()}
    # Legacy run/console copies share their time and result payload, not filenames.
    $rows=@(foreach($row in @(Get-UpdateReportProperty $Report 'results' @()|ForEach-Object {$_})){
        [ordered]@{appId=(Get-UpdateReportProperty $row 'appId' '');app=(Get-UpdateReportProperty $row 'app' '');status=(Get-UpdateReportProperty $row 'status' '');intuneVersion=(Get-UpdateReportProperty $row 'intuneVersion' '');sourceVersion=(Get-UpdateReportProperty $row 'sourceVersion' '');detail=(Get-UpdateReportProperty $row 'detail' '')}
    })
    return Get-UpdateReportHash (([ordered]@{at=(Get-UpdateReportProperty $Report 'at' '');mode=(Get-UpdateReportProperty $Report 'mode' '');sourceOnly=[bool](Get-UpdateReportProperty $Report 'sourceOnly' $false);results=$rows})|ConvertTo-Json -Depth 12 -Compress)
}
function ConvertTo-UpdateReportSafeText($Value,$Document=$null,[int]$Maximum=700) {
    $text=[string]$Value
    $connection=Get-UpdateReportProperty $Document 'connection' $null
    foreach($key in @('clientSecret','secret','password','accessToken','refreshToken','authorization')){
        $secret=[string](Get-UpdateReportProperty $connection $key '')
        if($secret.Length -ge 4){$text=$text.Replace($secret,'[redacted]')}
    }
    $hook=[string](Get-UpdateReportProperty (Get-UpdateReportProperty $Document 'reporting' $null) 'teamsWebhookUrl' '')
    if($hook){$text=$text.Replace($hook,'[redacted webhook]')}
    $text=$text -replace '(?i)Bearer\s+[^\s"<>]+','Bearer [redacted]'
    $text=$text -replace '(?i)\b(client[_ -]?secret|password|access[_ -]?token|refresh[_ -]?token|authorization|sig)\s*[:=]\s*[^\s,;<>]+','$1=[redacted]'
    $text=[regex]::Replace($text,'https?://[^\s<>"'']+',{
        param($match)
        try{$uri=[UriBuilder]::new([uri]$match.Value);$uri.UserName='';$uri.Password='';$uri.Query='';$uri.Fragment='';return $uri.Uri.GetLeftPart([UriPartial]::Path)}catch{return '[redacted URL]'}
    })
    $text=$text -replace '(?i)\b[A-Z]:\\[^\r\n"<>]+','[local path]'
    $text=$text -replace '\\{2}[^\s"<>]+','[local path]'
    $text=($text -replace '[\x00-\x1F\x7F]+',' ').Trim()
    if($text.Length -gt $Maximum){$text=$text.Substring(0,$Maximum)+'...'}
    return $text
}
function Test-UpdateReportAddress([string]$Value) {
    if(-not $Value -or $Value.Length -gt 254 -or $Value -match '[\s\x00-\x1F\x7F,;<>]' -or $Value -notmatch '^[^@]+@[^@]+\.[^@]+$'){return $false}
    try{$address=[Net.Mail.MailAddress]::new($Value);return $address.Address -ceq $Value -and -not $address.DisplayName}catch{return $false}
}
function Get-UpdateEmailSettings($Document,[switch]$Validate) {
    $raw=Get-UpdateReportProperty (Get-UpdateReportProperty $Document 'reporting' $null) 'email' $null
    $enabled=Get-UpdateReportProperty $raw 'enabled' $false
    $sender=([string](Get-UpdateReportProperty $raw 'sender' '')).Trim()
    $period=Get-UpdateReportProperty $raw 'summaryDays' 7
    $addresses=@(Get-UpdateReportProperty $raw 'to' @()|ForEach-Object {$_})
    if($Validate){
        if($enabled -isnot [bool]){throw 'Email reporting: enabled must be true or false.'}
        if(($period -isnot [int] -and $period -isnot [long]) -or $period -notin @(7,30)){throw 'Email reporting: choose a 7-day or 30-day summary.'}
        if($addresses.Count -gt 50){throw 'Email reporting supports up to 50 recipients.'}
        if($sender -and -not (Test-UpdateReportAddress $sender)){throw 'Enter a plain sender email address, without a display name.'}
        foreach($address in $addresses){if($address -isnot [string] -or -not (Test-UpdateReportAddress $address.Trim())){throw 'Enter valid recipient email addresses.'}}
        if($enabled -and (-not $sender -or -not $addresses.Count)){throw 'Configure a sender mailbox and at least one recipient before enabling email reporting.'}
    }
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $recipients=@(foreach($address in $addresses){$value=([string]$address).Trim();if($value -and $seen.Add($value)){$value}})
    return [pscustomobject]@{enabled=($enabled -eq $true);sender=$sender;to=$recipients;summaryDays=$(if($period -in @(7,30)){[int]$period}else{7})}
}
function Get-UpdateReportIssue([string]$Status,[string]$Detail,[string]$Code='') {
    if(-not $Code){
        switch -Regex ($Detail){
            '(?i)hash mismatch|sha-?256.*mismatch|checksum|signature.*invalid|trust policy|signer|unsigned' {$Code='artifact-trust';break}
            '(?i)profile.*(changed|review)|contract.*changed|installer.*changed|blocked version|version.*blocked' {$Code='profile-review';break}
            '(?i)unresolved|reconcil|uncertain|ownership.*changed|assignments.*changed|previous version keeps' {$Code='reconciliation';break}
            '(?i)dependency|prerequisite|dependent application' {$Code='dependency';break}
            '(?i)authentication|AADSTS|client.secret|credential|certificate|HTTP.*40[13]|permission|consent' {$Code='connection';break}
            '(?i)source|download|HTTP|network|proxy|timeout|timed out|unreachable|manifest' {$Code='source';break}
            '(?i)missing|configure|configuration|choose|specify|invalid.*setting' {$Code='configuration';break}
        }
    }
    if($Status -eq 'Deferred' -and -not $Code){$Code='deferred'}
    if($Status -eq 'Unreadable'){$Code='history'}
    if(-not $Code){$Code='operation'}
    $action=switch($Code){
        'artifact-trust' {'Review the source hash, installer signature and configured trust policy before retrying.'}
        'profile-review' {'Review the changed packaging profile and approve it explicitly before retrying.'}
        'reconciliation' {'Run Reconcile publication and review the result before another update.'}
        'dependency' {'Resolve the prerequisite or dependent publication, then reconcile its links.'}
        'connection' {'Check saved credentials, expiration, tenant permissions and network access.'}
        'source' {'Check the vendor source URL, manifest and network/proxy access.'}
        'configuration' {'Complete the application settings and included deployment groups.'}
        'deferred' {'Wait for the scheduled retry shown in Activity; review repeated deferrals.'}
        'history' {'Check the report file in Activity. The incomplete history is excluded from success counts.'}
        default {'Review the details in Activity before retrying this operation.'}
    }
    return [pscustomobject]@{code=$Code;action=$action}
}
function Get-UpdateReportGroups($Entry,$Targets=$null) {
    $configured=@(Get-UpdateReportProperty $Entry 'groups' @()|ForEach-Object {$_})
    $targets=@($Targets|Where-Object {$null -ne $_}|ForEach-Object {$_})
    if(-not $targets.Count){$targets=$configured}
    return ,@(foreach($target in $targets){
        $id=[string](Get-UpdateReportProperty $target 'groupId' (Get-UpdateReportProperty $target 'id' ''))
        if(-not $id){continue}
        $original=@($configured|Where-Object {(Get-UpdateReportProperty $_ 'id' '') -ieq $id}|Select-Object -First 1)
        $name=if($original.Count){[string](Get-UpdateReportProperty $original[0] 'displayName' (Get-UpdateReportProperty $original[0] 'name' $id))}else{$id}
        if(-not $name){$name=$id}
        $settings=Get-UpdateReportProperty $target 'settings' (Get-UpdateReportProperty $Entry 'assignmentSettings' $null)
        $start=[string](Get-UpdateReportProperty $target 'startDateTime' '')
        $deadline=[string](Get-UpdateReportProperty $target 'deadlineDateTime' '')
        $time=Get-UpdateReportProperty $settings 'installTimeSettings' $null
        if($time){$start=[string](Get-UpdateReportProperty $time 'startDateTime' $start);$deadline=[string](Get-UpdateReportProperty $time 'deadlineDateTime' $deadline)}
        [pscustomobject]@{id=$id;name=$name;intent=[string](Get-UpdateReportProperty $target 'intent' 'required');exclude=[bool](Get-UpdateReportProperty $target 'exclude' $false);startAt=$start;deadlineAt=$deadline;deadlineDays=(Get-UpdateReportProperty $settings 'deadlineDays' $null);basis='Configured settings, not device installation status'}
    })
}
function Get-UpdateReportSchedule($Groups) {
    $parts=@(foreach($group in @($Groups)){
        if(Get-UpdateReportProperty $group 'exclude' $false){continue}
        $start=Get-UpdateReportUtc (Get-UpdateReportProperty $group 'startAt' '')
        $deadline=Get-UpdateReportUtc (Get-UpdateReportProperty $group 'deadlineAt' '')
        if($start){'Configured start: '+$start.ToString('yyyy-MM-dd HH:mm')+' UTC'}
        if($deadline){'Configured deadline: '+$deadline.ToString('yyyy-MM-dd HH:mm')+' UTC'}
        $days=Get-UpdateReportProperty $group 'deadlineDays' $null
        if($null -ne $days){'Deadline: '+$days+' days after publication'}
    })
    $parts=@($parts|Select-Object -Unique)
    if(-not $parts.Count){return 'Not scheduled'}
    return $parts -join '; '
}
function ConvertTo-UpdateReportingRun($Report,$Document=$null,[string]$FallbackAt='') {
    $at=Get-UpdateReportUtc (Get-UpdateReportProperty $Report 'completedAt' (Get-UpdateReportProperty $Report 'at' $FallbackAt))
    if(-not $at){throw 'The report has no valid UTC timestamp.'}
    $id=Get-UpdateReportRunId $Report
    $mode=[string](Get-UpdateReportProperty $Report 'mode' 'Report')
    $rows=[Collections.Generic.List[object]]::new()
    foreach($row in @(Get-UpdateReportProperty $Report 'results' @()|ForEach-Object {$_})){
        if($null -eq $row){continue}
        $appId=[string](Get-UpdateReportProperty $row 'appId' '')
        $name=ConvertTo-UpdateReportSafeText (Get-UpdateReportProperty $row 'app' 'Application') $Document 180
        $entry=@(Get-UpdateReportProperty $Document 'apps' @()|ForEach-Object {$_}|Where-Object {(Get-UpdateReportProperty $_ 'id' '') -ceq $appId}|Select-Object -First 1)
        $groups=Get-UpdateReportProperty $row 'groups' $null
        if($null -eq $groups){$groups=if($entry.Count){Get-UpdateReportGroups $entry[0]}else{@()}}
        $groups=@($groups|ForEach-Object {$_})
        $groupText=@(foreach($g in $groups){(ConvertTo-UpdateReportSafeText (Get-UpdateReportGroupName $g $Document) $Document 150)+$(if(Get-UpdateReportProperty $g 'exclude' $false){' (excluded)'}else{' ['+(Get-UpdateReportProperty $g 'intent' 'required')+']'})}) -join '; '
        if(-not $groupText){$groupText='No groups'}
        $status=ConvertTo-UpdateReportSafeText (Get-UpdateReportProperty $row 'status' 'Unknown') $Document 80
        $detail=ConvertTo-UpdateReportSafeText (Get-UpdateReportProperty $row 'detail' '') $Document
        $warnings=@(Get-UpdateReportProperty $row 'warnings' @()|ForEach-Object {$_})
        $needs=$status -in @('Error','Deferred','Unreadable','Unknown') -or $warnings.Count -gt 0
        $issue=Get-UpdateReportIssue $status $detail ([string](Get-UpdateReportProperty $row 'issueCode' ''))
        if($warnings.Count){
            $items=@(foreach($warning in @($warnings|Select-Object -First 5)){
                $text=ConvertTo-UpdateReportSafeText (Get-UpdateReportProperty $warning 'detail' $warning) $Document
                [pscustomobject]@{detail=$text;issue=(Get-UpdateReportIssue $status $text ([string](Get-UpdateReportProperty $warning 'code' '')))}
            })
            $issue=$items[0].issue
            $issue.action=(@($items|ForEach-Object {$_.issue.action}|Select-Object -Unique) -join ' ')
            $detail=(@($items.detail|Where-Object {$_}) -join '; ')+$(if($warnings.Count -gt 5){'; Additional follow-up details are available in Activity.'}else{''})
        }
        # Legacy publications also describe follow-up failures in their detail.
        if(-not $warnings.Count -and $status -eq 'Published' -and $detail -match '(?i)follow.up required|keeps its groups|cleanup deferred'){$needs=$true;$issue=Get-UpdateReportIssue $status $detail}
        $updated=[int](Get-UpdateReportProperty $row 'dependenciesUpdated' 0)
        if(-not $updated -and $detail -match 'Updated (\d+) dependent applications'){$updated=[int]$Matches[1]}
        $rows.Add([pscustomobject]@{runId=$id;time=$at.ToString('o');mode=$mode;sourceOnly=[bool](Get-UpdateReportProperty $Report 'sourceOnly' $false);appId=$appId;app=$name;status=$status;intuneVersion=(ConvertTo-UpdateReportSafeText (Get-UpdateReportProperty $row 'intuneVersion' '') $Document 80);sourceVersion=(ConvertTo-UpdateReportSafeText (Get-UpdateReportProperty $row 'sourceVersion' '') $Document 80);groups=$groups;groupLabel=(ConvertTo-UpdateReportSafeText $groupText $Document);schedule=(ConvertTo-UpdateReportSafeText (Get-UpdateReportSchedule $groups) $Document);detail=$detail;needsAttention=$needs;issueCode=$(if($needs){$issue.code}else{''});action=$(if($needs){$issue.action}else{''});dependenciesUpdated=$updated;publicationAppId=[string](Get-UpdateReportProperty $row 'publicationAppId' '');releaseId=[string](Get-UpdateReportProperty $row 'releaseId' '')})
    }
    $failure=ConvertTo-UpdateReportSafeText (Get-UpdateReportProperty $Report 'error' '') $Document
    if($failure){
        $issue=Get-UpdateReportIssue Error $failure
        $rows.Add([pscustomobject]@{runId=$id;time=$at.ToString('o');mode=$mode;sourceOnly=[bool](Get-UpdateReportProperty $Report 'sourceOnly' $false);appId='';app='Update run';status='Error';intuneVersion='';sourceVersion='';groups=@();groupLabel='-';schedule='Not scheduled';detail=$failure;needsAttention=$true;issueCode=$issue.code;action=$issue.action;dependenciesUpdated=0;publicationAppId='';releaseId=''})
    }
    $exitCode=[int](Get-UpdateReportProperty $Report 'exitCode' $(if(@($rows|Where-Object status -EQ 'Error').Count){2}else{0}))
    return [pscustomobject]@{runId=$id;at=$at.ToString('o');startedAt=[string](Get-UpdateReportProperty $Report 'startedAt' '');mode=$mode;sourceOnly=[bool](Get-UpdateReportProperty $Report 'sourceOnly' $false);exitCode=$exitCode;rows=@($rows.ToArray());succeeded=($exitCode -eq 0 -and -not @($rows|Where-Object {$_.status -in @('Error','Unreadable','Unknown')}).Count);email=(Get-UpdateReportProperty $Report 'email' $null)}
}
function Read-UpdateReportingHistory([string]$StateDirectory,$Document=$null,[DateTimeOffset]$Now=[DateTimeOffset]::UtcNow) {
    $folder=Join-Path $StateDirectory 'logs'
    if(-not [IO.Directory]::Exists($folder)){return ,@()}
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $result=[Collections.Generic.List[object]]::new()
    $cutoff=$Now.AddDays(-30)
    $files=@(Get-ChildItem -LiteralPath $folder -File -Filter '*.json'|Where-Object {$_.Name -like 'run-*' -or $_.Name -like 'console-*'}|Sort-Object LastWriteTimeUtc -Descending)
    foreach($file in $files){
        if($file.LastWriteTimeUtc -lt $cutoff.UtcDateTime){continue}
        try{
            if($file.Length -gt 16777216){throw 'Report exceeds 16 MB.'}
            $raw=[IO.File]::ReadAllText($file.FullName)|ConvertFrom-Json
            if(@(Get-UpdateReportProperty $raw 'results' @()|ForEach-Object {$_}).Count -gt 2500){throw 'Too many result rows.'}
            $run=ConvertTo-UpdateReportingRun $raw $Document $file.LastWriteTimeUtc.ToString('o')
            $at=Get-UpdateReportUtc $run.at
            if($at -lt $cutoff -or $at -gt $Now.AddMinutes(5) -or -not $seen.Add($run.runId)){continue}
            $result.Add($run)
        }catch{
            $id=Get-UpdateReportHash ($file.Name+'|'+$file.LastWriteTimeUtc.Ticks)
            $raw=@{runId=$id;at=$file.LastWriteTimeUtc.ToString('o');mode='Report';exitCode=1;results=@(@{app='Report history';status='Unreadable';detail='A local run report cannot be read. Check Activity and the logs folder.'})}
            $result.Add((ConvertTo-UpdateReportingRun $raw $Document))
        }
    }
    return ,@($result.ToArray()|Sort-Object at -Descending)
}
function Get-UpdateReportCoverage($Row) {
    # A later source check cannot prove that packaging or publication recovered.
    if($Row.needsAttention){
        if($Row.issueCode -eq 'source'){return 0}
        if($Row.issueCode -eq 'connection'){return 1}
        if($Row.issueCode -in @('artifact-trust','profile-review')){return 2}
        if($Row.issueCode -in @('dependency','reconciliation')){return 3}
    }
    if(Get-UpdateReportProperty $Row 'sourceOnly' $false){return 0}
    if($Row.mode -eq 'Check'){return 1}
    if($Row.mode -eq 'Prepare'){return 2}
    if($Row.mode -in @('Publish','Reconcile')){return 3}
    return 4
}
function New-UpdateReportingSummary($Runs,$Document=$null,[ValidateSet(7,30)][int]$Days=7,[DateTimeOffset]$Now=[DateTimeOffset]::UtcNow,[string]$AppFilter='',[string]$StatusFilter='All results',[string]$CurrentRunId='') {
    $cutoff=$Now.AddDays(-$Days)
    $runs=@($Runs|Where-Object {$_.mode -in @('Check','Prepare','Publish','Reconcile','Report') -and (Get-UpdateReportUtc $_.at) -ge $cutoff -and (Get-UpdateReportUtc $_.at) -le $Now.AddMinutes(5)}|Sort-Object at -Descending)
    $allRows=@($runs|ForEach-Object {$_.rows}|Where-Object {-not $AppFilter -or $_.app.IndexOf($AppFilter,[StringComparison]::OrdinalIgnoreCase) -ge 0})
    # Result filters limit the table, not the health/period counters. Otherwise
    # filtering out a successful result would resurrect an older resolved error.
    $rows=@($allRows|Where-Object {$StatusFilter -eq 'All results' -or ($StatusFilter -eq 'Changes and errors' -and $_.status -notin @('Up to date','Source checked')) -or ($StatusFilter -eq 'Needs attention' -and $_.needsAttention)})
    $latest=@{};$covered=@{}
    foreach($row in $allRows){
        $key=if($row.appId){$row.appId}else{$row.app};$rank=Get-UpdateReportCoverage $row
        if($row.needsAttention){
            if($row.app -eq 'Update run' -and @($runs|Where-Object {$_.succeeded -and $_.mode -ne 'Report' -and (Get-UpdateReportUtc $_.at) -gt (Get-UpdateReportUtc $row.time) -and (Get-UpdateReportCoverage ([pscustomobject]@{mode=$_.mode;sourceOnly=$_.sourceOnly;needsAttention=$false})) -ge $rank}).Count){continue}
            if(-not $latest.ContainsKey($key) -and (-not $covered.ContainsKey($key) -or $covered[$key] -lt $rank)){$latest[$key]=$row}
        }elseif($row.status -in @('Up to date','Source checked','Prepared','Published','Reconciled')){
            if(-not $covered.ContainsKey($key) -or $covered[$key] -lt $rank){$covered[$key]=$rank}
        }
    }
    $publications=@($allRows|Where-Object status -EQ 'Published'|Group-Object {if($_.publicationAppId){$_.publicationAppId}else{$_.appId+'|'+$_.app+'|'+$_.sourceVersion}})
    $recurring=@($allRows|Where-Object needsAttention|Group-Object {$_.appId+'|'+$_.app+'|'+$_.issueCode}|Where-Object {@($_.Group.runId|Select-Object -Unique).Count -ge 2}|ForEach-Object {[pscustomobject]@{app=$_.Group[0].app;issueCode=$_.Group[0].issueCode;occurrences=@($_.Group.runId|Select-Object -Unique).Count;action=$_.Group[0].action}})
    $successful=@($runs|Where-Object {$_.mode -ne 'Report' -and $_.succeeded}|Select-Object -First 1)
    $current=@($runs|Where-Object {-not $CurrentRunId -or $_.runId -eq $CurrentRunId}|Select-Object -First 1)
    $currentRows=@($rows|Where-Object {$current.Count -and $_.runId -eq $current[0].runId})
    $issues=@($latest.Values|Where-Object needsAttention|Sort-Object app)
    $sources=@($issues|Where-Object issueCode -EQ 'source')
    $profiles=@($issues|Where-Object issueCode -EQ 'profile-review')
    $email=Get-UpdateEmailSettings $Document
    return [pscustomobject]@{days=$Days;from=$cutoff.ToString('o');to=$Now.ToString('o');runs=$runs;rows=$rows;currentRows=$currentRows;currentRun=$(if($current.Count){$current[0]}else{$null});checkedApps=@($allRows|Where-Object {$_.appId -or $_.app -notin @('Update run','Report history')}|Group-Object {if($_.appId){$_.appId}else{$_.app}}).Count;published=$publications.Count;needsAttention=$issues.Count;issues=$issues;sourceIssues=$sources.Count;profileIssues=$profiles.Count;recurring=$recurring;dependenciesUpdated=[int]((@($allRows|ForEach-Object {[int](Get-UpdateReportProperty $_ 'dependenciesUpdated' 0)})+0|Measure-Object -Sum).Sum);lastSuccessfulRun=$(if($successful.Count){$successful[0].at}else{''});lastRun=$(if($runs.Count){$runs[0].at}else{''});emailEnabled=$email.enabled;historyNote=$(if($runs.Count){'Based on available local run history. Counters cover the period and application search; result filters limit the table. Times are in your local time; exports keep UTC.'}else{'No recorded update runs in this period. Run a version check to populate Reporting.'})}
}
function ConvertTo-UpdateReportHtmlText($Value){return [Net.WebUtility]::HtmlEncode([string]$Value)}
function Get-UpdateReportLogo([string]$Root,[switch]$ForEmail) {
    $path=Join-Path $Root 'assets\app.png'
    if(-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -gt 524288){return $null}
    $bytes=[IO.File]::ReadAllBytes($path)
    return [pscustomobject]@{source=$(if($ForEmail){'cid:iaa-logo'}else{'data:image/png;base64,'+[Convert]::ToBase64String($bytes)});bytes=[Convert]::ToBase64String($bytes)}
}
function New-UpdateReportHtml($Summary,[string]$Root='', [switch]$CurrentRun,[switch]$ForEmail) {
    $rows=@($Summary.rows);if($CurrentRun){$rows=@($Summary.currentRows)}
    $rows=@($rows|Where-Object {$null -ne $_})
    $published=@($rows|Where-Object status -EQ 'Published').Count
    $attention=@($rows|Where-Object needsAttention).Count
    $checked=@($rows|Where-Object {$_.appId -or $_.app -notin @('Update run','Report history')}|Group-Object {if($_.appId){$_.appId}else{$_.app}}).Count
    if(-not $CurrentRun){$published=$Summary.published;$attention=$Summary.needsAttention;$checked=$Summary.checkedApps}
    $stamp=if($CurrentRun){if($Summary.currentRun){$Summary.currentRun.at}else{''}}else{$Summary.to}
    $date=Get-UpdateReportUtc $stamp
    $dateText=if($date){$date.ToString('dd MMM yyyy | HH:mm',[Globalization.CultureInfo]::InvariantCulture)+' UTC'}else{'No run recorded'}
    $logo=if($Root){Get-UpdateReportLogo $Root -ForEmail:$ForEmail}else{$null}
    $brand=if($logo){'<img width="48" height="48" src="'+$logo.source+'" alt="Intune App Automation" style="display:block;border:0;">'}else{'<span style="font-size:26px;color:#287be9;">IA</span>'}
    $changes=@($rows|Where-Object {$_.status -notin @('Up to date','Source checked')}|Select-Object -First 30)
    $body=[Text.StringBuilder]::new()
    $null=$body.Append('<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Intune App Automation - update report</title></head><body style="margin:0;background:#f1f5fa;color:#19324c;font-family:Segoe UI,Arial,sans-serif;"><table role="presentation" width="100%" cellspacing="0" cellpadding="0"><tr><td align="center" style="padding:24px 12px;"><table role="presentation" width="760" cellspacing="0" cellpadding="0" style="width:100%;max-width:760px;background:#fff;border-top:5px solid #3585f9;border-radius:12px;"><tr><td style="padding:28px;"><table role="presentation" width="100%"><tr><td width="64">'+$brand+'</td><td><strong style="font-size:22px;">Intune</strong><br><span style="color:#61758b;">App Automation</span></td><td align="right" style="color:#61758b;font-size:13px;">UPDATE REPORT<br>'+(ConvertTo-UpdateReportHtmlText $dateText)+'</td></tr></table><h1 style="font-size:28px;line-height:1.25;margin:30px 0 10px;">Your application updates, at a glance.</h1><p style="color:#61758b;margin:0 0 24px;">'+$(if($CurrentRun){'Changes and actions from this update run.'}else{'Your '+$Summary.days+'-day automation summary.'})+'</p><table role="presentation" width="100%" cellspacing="0" cellpadding="0"><tr>')
    foreach($card in @(@($checked,'Applications checked','#f3f7fb','#263f5f'),@($published,'Updates published','#edf5ff','#1968d1'),@($attention,'Needs attention','#fff6e7','#a56506'))){
        $null=$body.Append('<td width="33%" style="padding:16px;background:'+$card[2]+';border:4px solid #fff;border-radius:10px;"><strong style="font-size:34px;color:'+$card[3]+';">'+$card[0]+'</strong><br><span style="font-size:13px;color:#526981;">'+$card[1]+'</span></td>')
    }
    $null=$body.Append('</tr></table><h2 style="font-size:20px;margin-top:30px;">Changes and actions</h2><table width="100%" cellspacing="0" cellpadding="9" style="border-collapse:collapse;font-size:13px;"><thead><tr style="background:#f5f7fa;color:#64798e;"><th align="left">Application</th><th align="left">Previous / new version</th><th align="left">Configured groups</th><th align="left">Result</th></tr></thead><tbody>')
    foreach($row in $changes){
        $color=if($row.needsAttention){'#966006'}else{'#1d68c5'}
        $old=if($row.intuneVersion){$row.intuneVersion}elseif($row.status -eq 'Published'){'New'}else{'Unknown'};$new=if($row.sourceVersion){$row.sourceVersion}else{'Unknown'}
        $null=$body.Append('<tr><td style="border-bottom:1px solid #e6ecf3;"><strong>'+(ConvertTo-UpdateReportHtmlText $row.app)+'</strong></td><td style="border-bottom:1px solid #e6ecf3;"><span style="color:#71869c;">'+(ConvertTo-UpdateReportHtmlText $old)+'</span><br>&rarr; '+(ConvertTo-UpdateReportHtmlText $new)+'</td><td style="border-bottom:1px solid #e6ecf3;">'+(ConvertTo-UpdateReportHtmlText $row.groupLabel)+'<br><small style="color:#71869c;">'+(ConvertTo-UpdateReportHtmlText $row.schedule)+'</small></td><td style="border-bottom:1px solid #e6ecf3;color:'+$color+';font-weight:600;">'+(ConvertTo-UpdateReportHtmlText $row.status)+'</td></tr>')
        if($row.needsAttention){$null=$body.Append('<tr><td colspan="4" style="background:#fff7eb;border-bottom:1px solid #e6ecf3;"><strong>Action required:</strong> '+(ConvertTo-UpdateReportHtmlText $row.detail)+'<br><span style="color:#79511c;">'+(ConvertTo-UpdateReportHtmlText $row.action)+'</span></td></tr>')}
    }
    if(-not $changes.Count){$null=$body.Append('<tr><td colspan="4" style="color:#61758b;">No changes or errors recorded in this selection.</td></tr>')}
    $null=$body.Append('</tbody></table>')
    if(@($rows|Where-Object {$_.status -notin @('Up to date','Source checked')}).Count -gt 30){$null=$body.Append('<p style="color:#61758b;">Showing the first 30 changes. The full report is available in Reporting and CSV export.</p>')}
    $null=$body.Append('<h2 style="font-size:20px;margin-top:28px;">Automation health and '+$Summary.days+'-day recap</h2><p style="font-size:14px;line-height:1.7;color:#526981;">Confirmed publications: <strong>'+$Summary.published+'</strong> &nbsp;|&nbsp; Dependency links updated: <strong>'+$Summary.dependenciesUpdated+'</strong><br>Source issues: <strong>'+$Summary.sourceIssues+'</strong> &nbsp;|&nbsp; Profiles to review: <strong>'+$Summary.profileIssues+'</strong><br>Last successful update run: '+(ConvertTo-UpdateReportHtmlText $(if($Summary.lastSuccessfulRun){$Summary.lastSuccessfulRun}else{'Not recorded'}))+'</p>')
    foreach($item in @($Summary.recurring|Select-Object -First 5)){$null=$body.Append('<p style="font-size:13px;color:#79511c;">Recurring issue: <strong>'+(ConvertTo-UpdateReportHtmlText $item.app)+'</strong> ('+$item.occurrences+' runs). '+(ConvertTo-UpdateReportHtmlText $item.action)+'</p>')}
    $null=$body.Append('<p style="font-size:12px;color:#71869c;margin-top:28px;border-top:1px solid #e6ecf3;padding-top:16px;">'+(ConvertTo-UpdateReportHtmlText $Summary.historyNote)+'<br>Publication results do not certify installation on devices. Device installation status is available in <a href="https://intune.microsoft.com/" style="color:#2168c7;">Microsoft Intune</a>.</p></td></tr></table><p style="font-size:12px;color:#6a8097;">Intune App Automation | Automated update report</p></td></tr></table></body></html>')
    return $body.ToString()
}
function ConvertTo-UpdateReportCsvValue($Value) {
    $text=[string]$Value
    # Treat all exported fields as text; protect spreadsheet formula entry points.
    if($text -match '^\s*[=+@-]' -or $text -match '^[\t\r\n]'){return "'"+$text}
    return $text
}
function New-UpdateReportCsv($Summary) {
    $rows=@(foreach($row in @($Summary.rows)){
        $item=[ordered]@{TimeUTC=$row.time;Application=$row.app;Mode=$row.mode;Result=$row.status;PreviousVersion=$row.intuneVersion;AvailableVersion=$row.sourceVersion;ConfiguredGroups=$row.groupLabel;Schedule=$row.schedule;Issue=$row.detail;RecommendedAction=$row.action;DependenciesUpdated=$row.dependenciesUpdated;RunId=$row.runId}
        foreach($key in @($item.Keys)){$item[$key]=ConvertTo-UpdateReportCsvValue $item[$key]}
        [pscustomobject]$item
    })
    if(-not $rows.Count){return '"TimeUTC","Application","Mode","Result","PreviousVersion","AvailableVersion","ConfiguredGroups","Schedule","Issue","RecommendedAction","DependenciesUpdated","RunId"'}
    return ($rows|ConvertTo-Csv -NoTypeInformation) -join "`r`n"
}
function Write-UpdateReportingJson([string]$Path,$Value) {
    $temp=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($temp,($Value|ConvertTo-Json -Depth 25),[Text.UTF8Encoding]::new($false))
        if([IO.File]::Exists($Path)){[IO.File]::Replace($temp,$Path,[Management.Automation.Language.NullString]::Value)}else{[IO.File]::Move($temp,$Path)}
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}
function Get-UpdateReportGroupName($Group,$Document=$null){
    # Prefer the stored name; fall back to the last name read from Intune, then the ID.
    $name=[string](Get-UpdateReportProperty $Group 'name' (Get-UpdateReportProperty $Group 'displayName' ''));$id=[string](Get-UpdateReportProperty $Group 'id' '')
    if($name -and $name -ne 'Manual group' -and $name -ine $id){return $name}
    # Older run reports kept only the ID: reuse the name saved with the same group in apps.json.
    foreach($app in @(Get-UpdateReportProperty $Document 'apps' @()|ForEach-Object {$_})){foreach($g in @(Get-UpdateReportProperty $app 'groups' @()|ForEach-Object {$_})){$n=[string](Get-UpdateReportProperty $g 'name' (Get-UpdateReportProperty $g 'displayName' ''));if($id -and [string](Get-UpdateReportProperty $g 'id' '') -ieq $id -and $n -and $n -ne 'Manual group'){return $n}}}
    if($id -and (Get-Command Get-AFRows -ErrorAction SilentlyContinue)){try{$row=@(Get-AFRows 'SELECT display_name FROM group_labels WHERE id=@id ORDER BY checked_at DESC LIMIT 1' @{id=$id});if($row.Count -and $row[0]['display_name']){return [string]$row[0]['display_name']}}catch{}}
    return $id
}
