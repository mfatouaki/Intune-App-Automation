function Get-AFUpdateProblem([string]$Message) {
    $category='Review';$action='Review the job details and application settings before continuing.';$transient=$false
    if($Message -match '(?i)reconcil|uncertain|attempt already exists|publication needs'){$category='Reconcile';$action='Reconcile the existing Intune publication. Do not retry the upload blindly.'}
    elseif($Message -match '(?i)rate limit|quota'){$category='Source quota';$action='Wait for the source quota reset; the next eligible update cycle will check again.';$transient=$true}
    elseif($Message -match '(?i)curl (6|7|28)\)|HTTP (429|502|503|504)|download timed out'){$category='Network';$action='Check DNS, proxy and source availability. Discovery/packaging will retry on a later cycle.';$transient=$true}
    elseif($Message -match '(?i)sha-?256|signature|unapproved.*(host|publisher)|authenticode|certificate.*reject|curl 60\)'){$category='Trust';$action='Review the vendor source, hash, approved domains and signature. Do not disable verification.'}
    elseif($Message -match '(?i)expired|expires|secret|private.key|credential|authentication'){$category='Credentials';$action='Check App Registration credentials and expiry; reprovision service credentials after rotation.'}
    elseif($Message -match '(?i)ambiguous|incompatible|installer type|stable numeric|no installers|source version|source downgrade'){$category='Source profile';$action='Review installer type, context, language and version selection for this vendor.'}
    elseif($Message -match '(?i)tools not configured|packaging tool|curl.exe is missing|curl 8.4|PSADT template'){$category='Tools';$action='Open Connection and tools and verify the local tool configuration.'}
    elseif($Message -match '(?i)configuration changed|not covered|reauthor|authorization|publish.*manually'){$category='Authorization';$action='Review the changed settings/groups, publish the intended baseline and reauthorize automation.'}
    return @{category=$category;action=$action;transient=$transient}
}
function Get-AFUpdateOrder($Apps) {
    # Oldest attempted app first: a shared public API quota must not permanently
    # favor the first catalog entries. Both successes and failures advance order.
    $attempted=@{}
    foreach($row in (Get-AFRows 'SELECT app_id,checked_at AS attempted_at FROM source_observations UNION ALL SELECT app_id,updated_at AS attempted_at FROM update_failures')) {
        $at=[DateTimeOffset]::MinValue
        if([DateTimeOffset]::TryParse([string]$row['attempted_at'],[ref]$at)){
            $id=[string]$row['app_id'];$ticks=$at.UtcDateTime.Ticks
            if(-not $attempted.ContainsKey($id) -or $ticks -gt $attempted[$id]){$attempted[$id]=$ticks}
        }
    }
    $index=0
    $ranked=@(foreach($app in $Apps){[PSCustomObject]@{app=$app;index=$index;attempted=$(if($attempted.ContainsKey($app.id)){$attempted[$app.id]}else{[long]0})};$index++})
    return ,@($ranked|Sort-Object attempted,index|ForEach-Object {$_.app})
}
function Get-AFUpdateDeferral($App) {
    $rows=Get-AFRows 'SELECT * FROM update_failures WHERE app_id=@app' @{app=$App.id}
    if(-not $rows.Count){return $null}
    $row=$rows[0]
    if([string]$row['configuration_sha256'] -ine (Get-AFAppHash (Convert-AFApp $App))){return $null}
    if(-not [string]$row['next_attempt_at']){return $null}
    if([DateTimeOffset]::Parse([string]$row['next_attempt_at']) -le [DateTimeOffset]::UtcNow){return $null}
    return $row
}
function Set-AFUpdateFailure($App,[string]$Message) {
    $problem=Get-AFUpdateProblem $Message
    # A Graph write may have succeeded despite transport failure. Never back off
    # and replay it as a generic network retry: retain the reconciliation gate.
    $uncertain=Get-AFRows "SELECT p.id FROM publications p JOIN releases r ON r.id=p.release_id WHERE r.app_id=@app AND p.phase<>'published-pilot' LIMIT 1" @{app=$App.id}
    if($uncertain.Count){$problem=Get-AFUpdateProblem 'Publication needs reconciliation'}
    $hash=Get-AFAppHash (Convert-AFApp $App);$prior=Get-AFRows 'SELECT failure_count,configuration_sha256 FROM update_failures WHERE app_id=@app' @{app=$App.id}
    $count=1;if($prior.Count -and [string]$prior[0]['configuration_sha256'] -ieq $hash){$count=[Math]::Min(20,1+[int]$prior[0]['failure_count'])}
    $retry=''
    if($problem.transient){
        $minutes=[Math]::Min(360,15*[Math]::Pow(2,[Math]::Min(5,$count-1)))
        $deadline=[DateTimeOffset]::UtcNow.AddMinutes($minutes)
        if($problem.category -eq 'Source quota'){
            $quota=Get-AFRows "SELECT retry_after FROM source_throttles WHERE host='api.github.com'" @{}
            if($quota.Count){$until=[DateTimeOffset]::Parse([string]$quota[0]['retry_after']);if($until -gt $deadline){$deadline=$until}}
        }
        $retry=$deadline.ToString('o')
    }
    $detail=if($Message.Length -gt 2000){$Message.Substring(0,2000)}else{$Message}
    $null=Invoke-AFDb 'INSERT OR REPLACE INTO update_failures(app_id,configuration_sha256,failure_count,category,next_action,next_attempt_at,detail,updated_at) VALUES(@app,@hash,@count,@category,@action,@retry,@detail,@at)' @{app=$App.id;hash=$hash;count=$count;category=$problem.category;action=$problem.action;retry=$retry;detail=$detail;at=[DateTimeOffset]::UtcNow.ToString('o')}
    return @{category=$problem.category;action=$problem.action;nextAttempt=$retry}
}
function Clear-AFUpdateFailure([string]$AppId) { $null=Invoke-AFDb 'DELETE FROM update_failures WHERE app_id=@app' @{app=$AppId} }
