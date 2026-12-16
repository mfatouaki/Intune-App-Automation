# Deployment safeguards. This module never downloads or executes installers.
function Initialize-AFSafety {
    $null=Invoke-AFDb 'CREATE TABLE IF NOT EXISTS blocked_versions(app_id TEXT NOT NULL,version TEXT NOT NULL,reason TEXT NOT NULL,blocked_at TEXT NOT NULL,PRIMARY KEY(app_id,version))'
    $null=Invoke-AFDb 'CREATE TABLE IF NOT EXISTS profile_baselines(app_id TEXT PRIMARY KEY,contract_hash TEXT NOT NULL,snapshot TEXT NOT NULL,reviewed_at TEXT NOT NULL)'
    $null=Invoke-AFDb 'CREATE TABLE IF NOT EXISTS profile_reviews(app_id TEXT PRIMARY KEY,version TEXT NOT NULL,contract_hash TEXT NOT NULL,snapshot TEXT NOT NULL,observed_at TEXT NOT NULL)'
    $null=Invoke-AFDb 'CREATE TABLE IF NOT EXISTS rollback_plans(id TEXT PRIMARY KEY,app_id TEXT NOT NULL,tenant_id TEXT NOT NULL,current_release TEXT NOT NULL,previous_release TEXT NOT NULL,state TEXT NOT NULL,plan TEXT NOT NULL,plan_hash TEXT NOT NULL,created_at TEXT NOT NULL)'
    $null=Invoke-AFDb 'CREATE TABLE IF NOT EXISTS assignment_snapshots(publication_id TEXT NOT NULL,group_id TEXT NOT NULL,body TEXT NOT NULL,captured_at TEXT NOT NULL,PRIMARY KEY(publication_id,group_id))'
}
function Get-AFBlockedVersions([string]$AppId){return Get-AFRows 'SELECT * FROM blocked_versions WHERE app_id=@app ORDER BY blocked_at DESC' @{app=$AppId}}
function Set-AFBlockedVersion([string]$AppId,[string]$Version,[string]$Reason){
    $null=Get-AFApp $AppId
    $version=(Convert-AppForgeVersion $Version).ToString()
    if(-not $Reason.Trim() -or $Reason.Length -gt 1000){throw 'A reason is required to block a version.'}
    $null=Invoke-AFDb 'INSERT OR REPLACE INTO blocked_versions(app_id,version,reason,blocked_at) VALUES(@app,@version,@reason,@at)' @{app=$AppId;version=$version;reason=$Reason;at=[DateTime]::UtcNow.ToString('o')}
    Write-AFAudit 'version-blocked' $AppId ($version+': '+$Reason)
}
function Remove-AFBlockedVersion([string]$AppId,[string]$Version,[string]$Reason){
    if(-not $Reason.Trim()){throw 'A reason is required to unblock a version.'}
    $version=(Convert-AppForgeVersion $Version).ToString()
    $null=Invoke-AFDb 'DELETE FROM blocked_versions WHERE app_id=@app AND version=@version' @{app=$AppId;version=$version}
    Write-AFAudit 'version-unblocked' $AppId ($version+': '+$Reason)
}
function Assert-AFVersionAllowed([string]$AppId,[string]$Version){
    $version=(Convert-AppForgeVersion $Version).ToString()
    $rows=Get-AFRows 'SELECT reason FROM blocked_versions WHERE app_id=@app AND version=@version' @{app=$AppId;version=$version}
    if($rows.Count){throw ('Version '+$version+' is blocked: '+$rows[0]['reason'])}
}
function Get-AFProfileContract($App){
    $contract=[ordered]@{}
    foreach($field in @('installerType','installerName','installerFamily','installerSettingsMode','installArgs','uninstallPath','uninstallArgs','registeredUninstallMode','registeredIdentitySource','detectionType','detectionPath','detectionValue','productCode','runAsAccount','architecture','minimumOS','signaturePolicy','trustedPublishers','downloadHosts','dependencies','packaging','updateOnly','deferIfRunning')){
        $contract[$field]=Get-AppForgeProperty $App $field $null
    }
    # Default-off dialogs must not invalidate previously reviewed native profiles.
    $experience=Get-AFUserExperience $App
    if($experience.enabled){$contract['userExperience']=$experience}
    $identity=Get-AppForgeProperty $App 'registeredIdentity' $null
    if($identity){$contract['registeredIdentity']=@{keyNames=@($identity.keyNames);displayName=$identity.displayName;publisher=$identity.publisher;versionValue=$identity.versionValue}}
    # DisplayVersion normally changes every release; it is deliberately excluded.
    $snapshot=(Convert-AppForgeCanonicalValue $contract)|ConvertTo-Json -Depth 25 -Compress
    return @{snapshot=$snapshot;hash=Get-AFHash $snapshot}
}
function Assert-AFProfileContract($App,[string]$Version){
    Assert-AFNoUnresolvedRollback $App.id
    Assert-AFVersionAllowed $App.id $Version
    $contract=Get-AFProfileContract $App
    $rows=Get-AFRows 'SELECT contract_hash FROM profile_baselines WHERE app_id=@app' @{app=$App.id}
    if(-not $rows.Count){
        $null=Invoke-AFDb 'INSERT INTO profile_baselines(app_id,contract_hash,snapshot,reviewed_at) VALUES(@app,@hash,@snapshot,@at)' @{app=$App.id;hash=$contract.hash;snapshot=$contract.snapshot;at=[DateTime]::UtcNow.ToString('o')}
        Write-AFAudit 'profile-baseline-created' $App.id 'First observed packaging contract from the configured profile.'
        return
    }
    if($rows[0]['contract_hash'] -ceq $contract.hash){
        $null=Invoke-AFDb 'DELETE FROM profile_reviews WHERE app_id=@app' @{app=$App.id}
        return
    }
    $null=Invoke-AFDb 'INSERT OR REPLACE INTO profile_reviews(app_id,version,contract_hash,snapshot,observed_at) VALUES(@app,@version,@hash,@snapshot,@at)' @{app=$App.id;version=$Version;hash=$contract.hash;snapshot=$contract.snapshot;at=[DateTime]::UtcNow.ToString('o')}
    Write-AFAudit 'profile-review-required' $App.id ('Packaging contract changed for '+$Version)
    throw 'Profile settings changed. Open Version safety, inspect the differences and approve this exact contract before packaging or publication.'
}
function Get-AFProfileReview([string]$AppId){
    $rows=Get-AFRows 'SELECT * FROM profile_reviews WHERE app_id=@app' @{app=$AppId}
    if(-not $rows.Count){return $null}
    $pending=$rows[0];$baseline=(Get-AFRows 'SELECT snapshot FROM profile_baselines WHERE app_id=@app' @{app=$AppId})[0]
    $before=$baseline['snapshot']|ConvertFrom-Json;$after=$pending['snapshot']|ConvertFrom-Json
    $fields=@(@($before.PSObject.Properties.Name)+@($after.PSObject.Properties.Name)|Sort-Object -Unique)
    $changes=@(foreach($field in $fields){
        $old=Get-AppForgeProperty $before $field $null;$new=Get-AppForgeProperty $after $field $null
        $oldJson=if($null -eq $old){'null'}else{ConvertTo-Json -InputObject $old -Depth 20 -Compress}
        $newJson=if($null -eq $new){'null'}else{ConvertTo-Json -InputObject $new -Depth 20 -Compress}
        if($oldJson -cne $newJson){
            [pscustomobject]@{field=$field;previous=$oldJson;proposed=$newJson}
        }
    })
    return @{appId=$AppId;version=$pending['version'];hash=$pending['contract_hash'];changes=$changes}
}
function Approve-AFProfileReview([string]$AppId,[string]$ExpectedHash,[string]$Reason){
    if(-not $Reason.Trim()){throw 'A review reason is required.'}
    $lock=Enter-AFEngine
    try{
        $rows=Get-AFRows 'SELECT * FROM profile_reviews WHERE app_id=@app AND contract_hash=@hash' @{app=$AppId;hash=$ExpectedHash}
        if($rows.Count -ne 1){throw 'Pending profile changed or no longer exists. Inspect it again.'}
        $pending=$rows[0]
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
            (New-AFDbOperation 'UPDATE profile_baselines SET contract_hash=@hash,snapshot=@snapshot,reviewed_at=@at WHERE app_id=@app' @{app=$AppId;hash=$ExpectedHash;snapshot=$pending['snapshot'];at=[DateTime]::UtcNow.ToString('o')} 1),
            (New-AFDbOperation 'DELETE FROM profile_reviews WHERE app_id=@app' @{app=$AppId}),
            (New-AFAuditOperation 'profile-review-approved' $AppId ($ExpectedHash+': '+$Reason))))
    }finally{$lock.Dispose()}
}
function Get-AFAssignmentStateHash($Assignments){
    $snapshot=@($Assignments|Sort-Object id|ForEach-Object {@{id=$_.id;intent=$_.intent;target=$_.target;settings=$_.settings}})
    return Get-AFHash ((Convert-AppForgeCanonicalValue $snapshot)|ConvertTo-Json -Depth 25 -Compress)
}
function Get-AFPendingRollbackReleases([string]$AppId=''){
    $query="SELECT current_release,previous_release FROM rollback_plans WHERE state IN ('preview','running','uncertain')"
    $parameters=@{}
    if($AppId){$query+=' AND app_id=@app';$parameters.app=$AppId}
    $rows=Get-AFRows $query $parameters
    return ,@($rows|ForEach-Object {$_['current_release'];$_['previous_release']}|Select-Object -Unique)
}
function Get-AFActiveReleaseIds{
    $rows=Get-AFRows "SELECT r.app_id,p.tenant_id,p.release_id FROM publications p JOIN releases r ON r.id=p.release_id WHERE p.phase='published-pilot' ORDER BY p.started_at DESC,p.id DESC" @{}
    $seen=@{};$ids=@()
    foreach($row in $rows){$key=$row['tenant_id']+'|'+$row['app_id'];if(-not $seen.ContainsKey($key)){$seen[$key]=$true;$ids+=@($row['release_id'])}}
    return ,$ids
}
function Assert-AFNoUnresolvedRollback([string]$AppId){
    if((Get-AFRows "SELECT id FROM rollback_plans WHERE app_id=@app AND state IN ('running','uncertain')" @{app=$AppId}).Count){throw 'An assignment rollback is unresolved. Review Version safety and Intune before another update or cleanup.'}
}
function Cancel-AFRollbackPreview([string]$PlanId){
    $null=Invoke-AFDb "UPDATE rollback_plans SET state='cancelled' WHERE id=@id AND state='preview'" @{id=$PlanId}
}
function Assert-AFRollbackRemote($Remote,$Publication,$App){
    if($Remote.id -ine $Publication.app_id -or (Get-AppForgeProperty $Remote '@odata.type' '') -cne '#microsoft.graph.win32LobApp' -or $Remote.notes -cne $Publication.marker -or $Remote.displayVersion -cne $Publication.version -or (Get-AppForgeProperty $Remote.installExperience 'runAsAccount' '') -cne (Get-AFRunAsAccount $App)){
        throw 'Intune ownership, version, type or installation context changed. No rollback permitted.'
    }
}
function Test-AFRollbackSettingValue($Expected,$Actual,[string]$Field=''){
    if($null -eq $Expected){return $null -eq $Actual}
    if($null -eq $Actual){return $false}
    if($Expected -is [Collections.IDictionary] -or $Expected -is [pscustomobject]){
        if($Actual -isnot [Collections.IDictionary] -and $Actual -isnot [pscustomobject]){return $false}
        $fields=if($Expected -is [Collections.IDictionary]){@($Expected.Keys)}else{@($Expected.PSObject.Properties.Name)}
        foreach($name in $fields){
            if(-not (Test-AFRollbackSettingValue (Get-AppForgeProperty $Expected $name $null) (Get-AppForgeProperty $Actual $name $null) $name)){return $false}
        }
        $actualFields=if($Actual -is [Collections.IDictionary]){@($Actual.Keys)}else{@($Actual.PSObject.Properties.Name)}
        foreach($name in $actualFields){
            if($name -in $fields){continue}
            $extra=Get-AppForgeProperty $Actual $name $null
            if($null -eq $extra){continue}
            if($name -eq '@odata.type' -and $extra -match '^#microsoft\.graph\.[a-zA-Z0-9]+$'){continue}
            # Unexpected non-default settings remain a manual review condition.
            if($name -eq 'deliveryOptimizationPriority' -and $extra -ceq 'notConfigured'){continue}
            return $false
        }
        return $true
    }
    if($Field -in @('startDateTime','deadlineDateTime') -and $Expected -is [string] -and $Actual -is [string]){
        $left=[DateTimeOffset]::MinValue;$right=[DateTimeOffset]::MinValue
        if([DateTimeOffset]::TryParse($Expected,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$left) -and [DateTimeOffset]::TryParse($Actual,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$right)){
            return $left.UtcTicks -eq $right.UtcTicks
        }
    }
    $left=(Convert-AppForgeCanonicalValue $Expected)|ConvertTo-Json -Depth 15 -Compress
    $right=(Convert-AppForgeCanonicalValue $Actual)|ConvertTo-Json -Depth 15 -Compress
    return $left -ceq $right
}
function Test-AFRollbackAssignmentSettings($Remote,$Body){
    return Test-AFRollbackSettingValue (Get-AppForgeProperty $Body 'settings' $null) (Get-AppForgeProperty $Remote 'settings' $null)
}
function New-AFRollbackPlan([string]$AppId,[string]$PreviousReleaseId){
    $lock=Enter-AFEngine
    try{
    Assert-AFNoUnresolvedRollback $AppId
    $app=Get-AFApp $AppId
    $context=Assert-AFGraphContext
    $publications=Get-AFRows 'SELECT p.*,r.version FROM publications p JOIN releases r ON r.id=p.release_id WHERE r.app_id=@app AND p.tenant_id=@tenant ORDER BY p.started_at DESC' @{app=$AppId;tenant=$context.TenantId}
    $active=@($publications|Where-Object {$_['phase'] -eq 'published-pilot'})
    $previous=@($publications|Where-Object {$_['release_id'] -ceq $PreviousReleaseId -and $_['phase'] -eq 'pilot-removed'})
    if($active.Count -ne 1 -or $previous.Count -ne 1){throw 'Choose one previously published version with removed assignments; exactly one current publication is required.'}
    $current=[pscustomobject]$active[0];$old=[pscustomobject]$previous[0]
    if((Convert-AppForgeVersion $old.version) -ge (Convert-AppForgeVersion $current.version)){throw 'Rollback must target an earlier version.'}
    Assert-AFVersionAllowed $AppId $old.version
    if(@($publications|Where-Object {$_['phase'] -notin @('published-pilot','pilot-removed','deleted-in-intune')}).Count){throw 'Resolve incomplete publications before a rollback.'}
    $targets=Get-AFPublicationTargets $current
    $previousTargets=Get-AFPublicationTargets $old
    $currentBase='/beta/deviceAppManagement/mobileApps/'+$current.app_id;$previousBase='/beta/deviceAppManagement/mobileApps/'+$old.app_id
    $currentRemote=Invoke-AppForgeGraph GET $currentBase;$oldRemote=Invoke-AppForgeGraph GET $previousBase
    Assert-AFRollbackRemote $currentRemote $current $app
    Assert-AFRollbackRemote $oldRemote $old $app
    $currentAssignments=Get-AFGraphCollection ($currentBase+'/assignments');$oldAssignments=Get-AFGraphCollection ($previousBase+'/assignments')
    foreach($target in $targets){
        $match=@($currentAssignments|Where-Object {$_.id -ceq $target.id -and (Test-AFAssignmentMatch $_ $target)})
        if($match.Count -ne 1 -or (Get-AppForgeProperty $match[0].target 'deviceAndAppManagementAssignmentFilterId' '')){throw 'Current assignments changed. Review them in Intune.'}
    }
    foreach($target in $previousTargets){if(@($oldAssignments|Where-Object {$_.target.groupId -ieq $target.groupId}).Count){throw 'A previous target is already assigned. Reconcile instead of adding another assignment.'}}
    $release=Get-AFRelease $PreviousReleaseId -Verify -HistoricalConfiguration
    $null=Get-AFRelease $current.release_id -Verify -HistoricalConfiguration
    $settingsTargets=Get-AFAssignments $release.manifest.app
    $legacySettings=$false
    $restore=@(foreach($target in $previousTargets){
        $copy=[pscustomobject]@{groupId=$target.groupId;intent=$target.intent;exclude=$target.exclude}
        $match=@($settingsTargets|Where-Object groupId -IEQ $target.groupId)
        if($match.Count -eq 1 -and (Get-AppForgeProperty $match[0] 'settings' $null)){$copy|Add-Member settings $match[0].settings}
        $snapshots=Get-AFRows 'SELECT body FROM assignment_snapshots WHERE publication_id=@publication AND group_id=@group' @{publication=$old.id;group=$target.groupId}
        if($snapshots.Count -eq 1){
            $body=$snapshots[0]['body']|ConvertFrom-Json
            if(-not (Test-AFAssignmentMatch $body $copy)){throw 'Historical assignment snapshot does not match the tracked target.'}
        }else{$body=New-AFAssignmentBody $copy;$legacySettings=$true}
        @{target=$copy;body=$body}
    })
    $id=[Guid]::NewGuid().ToString('N')
    $plan=@{id=$id;appId=$AppId;tenantId=$context.TenantId;currentPublication=$current;previousPublication=$old;remove=@($targets);restore=$restore;currentAssignmentsHash=Get-AFAssignmentStateHash $currentAssignments;previousAssignmentsHash=Get-AFAssignmentStateHash $oldAssignments;badVersion=$current.version;previousVersion=$old.version;createdAt=[DateTime]::UtcNow.ToString('o');warning='Restores assignments only. It does not uninstall applications or force a device downgrade.'}
    if($legacySettings){$plan.warning+=' Older history has no exact assignment snapshot; deadlines are recalculated from the saved profile.'}
    $json=(Convert-AppForgeCanonicalValue $plan)|ConvertTo-Json -Depth 30 -Compress
    [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
        (New-AFDbOperation "UPDATE rollback_plans SET state='cancelled' WHERE app_id=@app AND tenant_id=@tenant AND state='preview'" @{app=$AppId;tenant=$context.TenantId}),
        (New-AFDbOperation 'INSERT INTO rollback_plans(id,app_id,tenant_id,current_release,previous_release,state,plan,plan_hash,created_at) VALUES(@id,@app,@tenant,@current,@previous,@state,@plan,@hash,@at)' @{id=$id;app=$AppId;tenant=$context.TenantId;current=$current.release_id;previous=$old.release_id;state='preview';plan=$json;hash=Get-AFHash $json;at=$plan.createdAt})))
    return $plan
    }finally{$lock.Dispose()}
}
function Invoke-AFRollbackPlan([string]$PlanId,[string]$Reason){
    if(-not $Reason.Trim()){throw 'A rollback reason is required.'}
    $lock=Enter-AFEngine
    try{
        $rows=Get-AFRows 'SELECT * FROM rollback_plans WHERE id=@id' @{id=$PlanId}
        if($rows.Count -ne 1 -or $rows[0]['state'] -ne 'preview'){throw 'Only a fresh preview can run. An uncertain operation must be reconciled manually.'}
        $row=$rows[0];$json=[string]$row['plan']
        if((Get-AFHash $json) -cne $row['plan_hash']){throw 'Rollback plan integrity check failed.'}
        $plan=$json|ConvertFrom-Json;$context=Assert-AFGraphContext
        if($plan.tenantId -ine $context.TenantId){throw 'Rollback tenant changed.'}
        $currentBase='/beta/deviceAppManagement/mobileApps/'+$plan.currentPublication.app_id;$previousBase='/beta/deviceAppManagement/mobileApps/'+$plan.previousPublication.app_id
        $app=Get-AFApp $plan.appId
        Assert-AFRollbackRemote (Invoke-AppForgeGraph GET $currentBase) $plan.currentPublication $app
        Assert-AFRollbackRemote (Invoke-AppForgeGraph GET $previousBase) $plan.previousPublication $app
        $null=Get-AFRelease $plan.previousPublication.release_id -Verify -HistoricalConfiguration
        $null=Get-AFRelease $plan.currentPublication.release_id -Verify -HistoricalConfiguration
        Assert-AFVersionAllowed $plan.appId $plan.previousVersion
        if((Get-AFAssignmentStateHash (Get-AFGraphCollection ($currentBase+'/assignments'))) -cne $plan.currentAssignmentsHash -or (Get-AFAssignmentStateHash (Get-AFGraphCollection ($previousBase+'/assignments'))) -cne $plan.previousAssignmentsHash){throw 'Assignments changed after preview. Create a new preview.'}
        Set-AFBlockedVersion $plan.appId $plan.badVersion $Reason
        $null=Invoke-AFDb "UPDATE rollback_plans SET state='running' WHERE id=@id AND state='preview'" @{id=$PlanId}
        foreach($target in @($plan.remove|Sort-Object exclude)){$null=Invoke-AppForgeGraph DELETE ($currentBase+'/assignments/'+[Uri]::EscapeDataString($target.id))}
        $remaining=Get-AFGraphCollection ($currentBase+'/assignments')
        if(@($remaining|Where-Object {$_.id -in @($plan.remove.id)}).Count){throw 'Current assignment removal not confirmed.'}
        foreach($item in @($plan.restore|Sort-Object {$_.target.exclude} -Descending)){
            $remote=Invoke-AppForgeGraph POST ($previousBase+'/assignments') $item.body
            if(-not $remote.id -or -not (Test-AFAssignmentMatch $remote $item.target)){throw 'Restored assignment not confirmed. Do not retry automatically.'}
            $null=Invoke-AFDb 'UPDATE publication_targets SET assignment_id=@assignment WHERE publication_id=@publication AND group_id=@group' @{assignment=$remote.id;publication=$plan.previousPublication.id;group=$item.target.groupId}
        }
        $after=Get-AFGraphCollection ($previousBase+'/assignments')
        foreach($item in $plan.restore){
            $matches=@($after|Where-Object {Test-AFAssignmentMatch $_ $item.target})
            if($matches.Count -ne 1 -or -not (Test-AFRollbackAssignmentSettings $matches[0] $item.body)){throw 'Restoration settings are incomplete or ambiguous.'}
        }
        Set-AFPublication $plan.currentPublication.id 'pilot-removed' 'Bad-version assignments removed by approved rollback.'
        Set-AFPublication $plan.previousPublication.id 'published-pilot' 'Previous assignments restored by approved rollback.'
        $null=Invoke-AFDb "UPDATE rollback_plans SET state='completed' WHERE id=@id" @{id=$PlanId}
        Write-AFAudit 'rollback-completed' $plan.appId ($plan.badVersion+' -> '+$plan.previousVersion+': '+$Reason)
        return @{restored=$true;blockedVersion=$plan.badVersion;previousVersion=$plan.previousVersion}
    }catch{
        if($rows.Count -eq 1 -and $rows[0]['state'] -eq 'preview'){$null=Invoke-AFDb "UPDATE rollback_plans SET state='uncertain' WHERE id=@id AND state='running'" @{id=$PlanId}}
        throw
    }finally{$lock.Dispose()}
}
function Confirm-AFRollbackPlan([string]$PlanId){
    # Remote reads only. Never repeats a POST or DELETE after an uncertain reply.
    $lock=Enter-AFEngine
    try{
        $rows=Get-AFRows "SELECT * FROM rollback_plans WHERE id=@id AND state IN ('running','uncertain')" @{id=$PlanId}
        if($rows.Count -ne 1){throw 'No unresolved rollback plan.'}
        $row=$rows[0]
        if((Get-AFHash $row['plan']) -cne $row['plan_hash']){throw 'Rollback plan integrity check failed.'}
        $plan=$row['plan']|ConvertFrom-Json;$context=Assert-AFGraphContext
        if($plan.tenantId -ine $context.TenantId){throw 'Rollback tenant changed.'}
        $app=Get-AFApp $plan.appId
        $currentBase='/beta/deviceAppManagement/mobileApps/'+$plan.currentPublication.app_id;$previousBase='/beta/deviceAppManagement/mobileApps/'+$plan.previousPublication.app_id
        Assert-AFRollbackRemote (Invoke-AppForgeGraph GET $currentBase) $plan.currentPublication $app
        Assert-AFRollbackRemote (Invoke-AppForgeGraph GET $previousBase) $plan.previousPublication $app
        $null=Get-AFRelease $plan.previousPublication.release_id -Verify -HistoricalConfiguration
        $null=Get-AFRelease $plan.currentPublication.release_id -Verify -HistoricalConfiguration
        Assert-AFVersionAllowed $plan.appId $plan.previousVersion
        $current=Get-AFGraphCollection ($currentBase+'/assignments');$previous=Get-AFGraphCollection ($previousBase+'/assignments')
        if(@($current|Where-Object {$_.id -in @($plan.remove.id)}).Count){throw 'Tracked current assignments remain. Review Intune manually; no automatic retry.'}
        foreach($item in $plan.restore){
            $matches=@($previous|Where-Object {Test-AFAssignmentMatch $_ $item.target})
            if($matches.Count -ne 1 -or -not (Test-AFRollbackAssignmentSettings $matches[0] $item.body)){throw 'Previous assignments are not fully restored. Review Intune manually; no automatic retry.'}
        }
        $operations=@(New-AFDbOperation 'INSERT OR IGNORE INTO blocked_versions(app_id,version,reason,blocked_at) VALUES(@app,@version,@reason,@at)' @{app=$plan.appId;version=(Convert-AppForgeVersion $plan.badVersion).ToString();reason='Version blocked by confirmed rollback.';at=[DateTime]::UtcNow.ToString('o')})
        foreach($item in $plan.restore){$match=@($previous|Where-Object {Test-AFAssignmentMatch $_ $item.target})[0];$operations+=New-AFDbOperation 'UPDATE publication_targets SET assignment_id=@assignment WHERE publication_id=@publication AND group_id=@group' @{assignment=$match.id;publication=$plan.previousPublication.id;group=$item.target.groupId}}
        $operations+=New-AFDbOperation "UPDATE publications SET phase='pilot-removed',message='Rollback removal confirmed by remote reads' WHERE id=@id" @{id=$plan.currentPublication.id}
        $operations+=New-AFDbOperation "UPDATE publications SET phase='published-pilot',message='Rollback restoration confirmed by remote reads' WHERE id=@id" @{id=$plan.previousPublication.id}
        $operations+=New-AFDbOperation "UPDATE rollback_plans SET state='completed' WHERE id=@id" @{id=$PlanId}
        $operations+=New-AFAuditOperation 'rollback-reconciled' $plan.appId 'Remote reads confirmed the completed rollback; no assignment mutation repeated.'
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,$operations)
        return @{confirmed=$true;previousVersion=$plan.previousVersion}
    }finally{$lock.Dispose()}
}
