function Get-AFRunAsAccount($App) {
    $context=[string](Get-AppForgeProperty $App 'runAsAccount' 'system')
    if (-not $context) {$context='system'}
    if ($context -notin @('system','user')) {throw 'Install context must be system or user.'}
    return $context
}
function Get-AFAssignments($App) {
    $targets=Get-AppForgeProperty $App 'assignments' $null
    # An explicit empty array means no deployment. Only old profiles fall back.
    if ($null -eq $targets) {
        $group=[string](Get-AppForgeProperty $App 'pilotGroupId' '')
        $targets=if($group){@(@{groupId=$group;intent=(Get-AppForgeProperty $App 'intent' 'required');exclude=$false})}else{@()}
    }
    if (@($targets).Count -gt 100) {throw 'Maximum 100 assignments per app.'}
    $appSettings=Get-AFAssignmentSettings (Get-AppForgeProperty $App 'assignmentSettings' $null)
    $seen=@{};$result=[Collections.Generic.List[object]]::new()
    foreach($target in @($targets)) {
        $group=[string](Get-AppForgeProperty $target 'groupId' '')
        $intent=[string](Get-AppForgeProperty $target 'intent' 'required')
        $exclude=Get-AppForgeProperty $target 'exclude' $false
        if($group -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw 'Invalid group GUID.'}
        if($intent -notin @('required','available','uninstall') -or $exclude -isnot [bool]){throw 'Assignment: invalid intent or exclusion.'}
        $group=$group.ToLowerInvariant()
        if($seen.ContainsKey($group)){throw 'A group cannot have conflicting assignments.'}
        $seen[$group]=$true
        $item=[PSCustomObject]@{groupId=$group;intent=$intent;exclude=$exclude}
        # Targets already normalized keep their settings; default settings are omitted so existing deployment hashes do not change.
        $settings=if($null -ne $target.PSObject.Properties['settings']){Get-AFAssignmentSettings $target.settings}else{$appSettings}
        if($settings -and -not $exclude){$item|Add-Member settings $settings}
        $result.Add($item)
    }
    return ,@($result.ToArray()|Sort-Object groupId)
}
function Get-AFDeploymentHash($App) {
    $value=@{runAsAccount=Get-AFRunAsAccount $App;assignments=Get-AFAssignments $App}
    foreach($field in @('architecture','minimumOS','dependencies','iconPath')){if($null -ne $App.PSObject.Properties[$field]){$value[$field]=Get-AppForgeProperty $App $field $null}}
    return Get-AFHash ((Convert-AppForgeCanonicalValue $value)|ConvertTo-Json -Depth 12 -Compress)
}
function Get-AFAssignmentSummary($App) {
    $targets=Get-AFAssignments $App
    if(-not $targets.Count){return 'No groups: packaging only'}
    return (@($targets|ForEach-Object {($_.groupId+' : '+$_.intent+$(if($_.exclude){' (excluded)'}else{''}))}) -join "`n")
}
function Get-AFPackageHash($App) {
    $copy=$App|ConvertTo-Json -Depth 25|ConvertFrom-Json
    $icon=[string](Get-AppForgeProperty $App 'iconPath' '')
    if($icon){$copy|Add-Member iconContentSha256 (Get-FileHash -LiteralPath $icon -Algorithm SHA256).Hash -Force}
    foreach($name in @('assignments','pilotGroupId','intent')){$copy.PSObject.Properties.Remove($name)}
    if($App.usePsadt -and -not $App.customDeploymentScriptPath -and -not (Get-AppForgeProperty $App 'registryDisplayName' '')){
        $wrapper=@{};foreach($name in @('Invoke-AppDeployToolkit.ps1','JsonDeployment.ps1','JsonWorkflow.ps1')){$wrapper[$name]=(Get-FileHash -LiteralPath (Join-Path $script:AFRoot ('tools\JsonPSADT\'+$name)) -Algorithm SHA256).Hash}
        $copy|Add-Member -NotePropertyName jsonWrapperHashes -NotePropertyValue $wrapper -Force
    }
    return Get-AFAppHash $copy
}
function Get-AFAssignmentSettings($Value) {
    # Returns $null for defaults (show all notifications, install as soon as possible, no restart grace period).
    if($null -eq $Value){return $null}
    $notifications=[string](Get-AppForgeProperty $Value 'notifications' 'showAll')
    $deadline=Get-AppForgeProperty $Value 'deadlineDays' $null
    $grace=Get-AppForgeProperty $Value 'restartGraceMinutes' $null
    if($notifications -notin @('showAll','showReboot','hideAll')){throw 'Assignment notifications must be showAll, showReboot or hideAll.'}
    if($null -ne $deadline -and ($deadline -isnot [int] -and $deadline -isnot [long] -or $deadline -lt 0 -or $deadline -gt 90)){throw 'Installation deadline must be 0 to 90 days.'}
    if($null -ne $grace -and ($grace -isnot [int] -and $grace -isnot [long] -or $grace -lt 5 -or $grace -gt 20160)){throw 'Restart grace period must be 5 to 20160 minutes.'}
    if($notifications -eq 'showAll' -and $null -eq $deadline -and $null -eq $grace){return $null}
    $result=[ordered]@{notifications=$notifications}
    if($null -ne $deadline){$result.deadlineDays=[int]$deadline}
    if($null -ne $grace){$result.restartGraceMinutes=[int]$grace}
    return [PSCustomObject]$result
}
function New-AFAssignmentBody($Target) {
    $settings=@{'@odata.type'='#microsoft.graph.win32LobAppAssignmentSettings';notifications='showAll'}
    $options=Get-AppForgeProperty $Target 'settings' $null
    if($options){
        $settings.notifications=$options.notifications
        # Deadline and restart countdown only make sense when Intune enforces the install.
        if($Target.intent -eq 'required'){
            $days=Get-AppForgeProperty $options 'deadlineDays' $null
            if($null -ne $days){$settings.installTimeSettings=@{useLocalTime=$true;startDateTime=$null;deadlineDateTime=[DateTime]::UtcNow.Date.AddDays($days).ToString('yyyy-MM-ddTHH:mm:ssZ')}}
            $grace=Get-AppForgeProperty $options 'restartGraceMinutes' $null
            if($null -ne $grace){$settings.restartSettings=@{gracePeriodInMinutes=$grace;countdownDisplayBeforeRestartInMinutes=[Math]::Min(15,$grace);restartNotificationSnoozeDurationInMinutes=$null}}
        }
    }
    return @{'@odata.type'='#microsoft.graph.mobileAppAssignment';intent=$Target.intent;target=@{'@odata.type'=$(if($Target.exclude){'#microsoft.graph.exclusionGroupAssignmentTarget'}else{'#microsoft.graph.groupAssignmentTarget'});groupId=$Target.groupId};settings=$settings}
}
function Test-AFAssignmentMatch($Remote,$Target) {
    $type=if($Target.exclude){'#microsoft.graph.exclusionGroupAssignmentTarget'}else{'#microsoft.graph.groupAssignmentTarget'}
    return ($Remote.target.groupId -ieq $Target.groupId -and $Remote.intent -ieq $Target.intent -and (Get-AppForgeProperty $Remote.target '@odata.type' '') -eq $type)
}
function Get-AFPublicationTargets($Publication) {
    $rows=Get-AFRows 'SELECT * FROM publication_targets WHERE publication_id=@id ORDER BY group_id' @{id=$Publication.id}
    if($rows.Count){return ,@($rows|ForEach-Object {[PSCustomObject]@{groupId=$_['group_id'];intent=$_['intent'];exclude=($_['exclude'] -eq 1);id=$_['assignment_id']}})}
    return ,@([PSCustomObject]@{groupId=$Publication.pilot_group_id;intent=$Publication.intent;exclude=$false;id=$Publication.assignment_id})
}
function Remove-AFSelectedAssignments([string]$ReleaseId,[switch]$KeepAutomation) {
    $lock=Enter-AFEngine;$actionId='';$publication=$null
    try{
        $context=Assert-AFGraphContext
        $rows=Get-AFRows 'SELECT * FROM publications WHERE release_id=@release AND tenant_id=@tenant' @{release=$ReleaseId;tenant=$context.TenantId}
        if($rows.Count -ne 1 -or -not $rows[0]['app_id']){throw 'A publication in this tenant is required.'}
        $publication=[PSCustomObject]$rows[0]
        if($publication.phase -ne 'published-pilot'){throw 'Publication not confirmed or removal already requested. Reconcile before deleting assignments.'}
        $base='/beta/deviceAppManagement/mobileApps/'+$publication.app_id
        $remoteApp=Invoke-AppForgeGraph GET $base
        if($remoteApp.notes -cne $publication.marker){throw 'Ownership marker not confirmed. Nothing removed.'}
        $targets=Get-AFPublicationTargets $publication
        $remote=Get-AFGraphCollection ($base+'/assignments')
        foreach($target in $targets){if(-not $target.id -or @($remote|Where-Object {$_.id -ceq $target.id -and (Test-AFAssignmentMatch $_ $target)}).Count -ne 1){throw 'Assignment missing or changed. Nothing was removed.'}}
        $actionId=[Guid]::NewGuid().ToString('N');$at=[DateTime]::UtcNow.ToString('o')
        # A manual removal stops automation; moving groups to a newer version keeps it running.
        $operations=@((New-AFDbOperation "INSERT INTO deployment_actions(id,publication_id,kind,state,requested_by,requested_at,message) VALUES(@id,@publication,'remove-pilot','requested',@actor,@at,'Removing tracked assignments only')" @{id=$actionId;publication=$publication.id;actor=Get-AFActor;at=$at}))
        # Preserve exact notification/deadline settings before removing old targets.
        foreach($target in $targets){
            $assignment=@($remote|Where-Object id -CEQ $target.id)[0]
            $body=@{'@odata.type'='#microsoft.graph.mobileAppAssignment';intent=$assignment.intent;target=$assignment.target;settings=$assignment.settings}
            $operations+=New-AFDbOperation 'INSERT OR REPLACE INTO assignment_snapshots(publication_id,group_id,body,captured_at) VALUES(@publication,@group,@body,@at)' @{publication=$publication.id;group=$target.groupId;body=($body|ConvertTo-Json -Depth 25 -Compress);at=$at}
        }
        if(-not $KeepAutomation){$operations+=New-AFDbOperation 'UPDATE automation_policies SET enabled=0,changed_at=@at WHERE app_id=@app' @{at=$at;app=(Get-AFRelease $ReleaseId).app_id}}
        $operations+=New-AFAuditOperation 'assignments-removal-requested' $ReleaseId ($targets.Count.ToString()+' assignments created by this tool; other assignments preserved.')
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,$operations)
        Set-AFPublication $publication.id 'pilot-removal-uncertain' 'Removing assignments; do not retry automatically.'
        foreach($target in @($targets|Sort-Object exclude)){$null=Invoke-AppForgeGraph DELETE ($base+'/assignments/'+[Uri]::EscapeDataString($target.id))}
        $remaining=Get-AFGraphCollection ($base+'/assignments')
        foreach($target in $targets){if(@($remaining|Where-Object {$_.id -ceq $target.id}).Count){throw 'Removal is partial or not confirmed.'}}
        Set-AFPublication $publication.id 'pilot-removed' 'Tracked assignments removed. Application and other assignments preserved.'
        $null=Invoke-AFDb "UPDATE deployment_actions SET state='completed',completed_at=@at,message='Assignment removal confirmed' WHERE id=@id" @{id=$actionId;at=[DateTime]::UtcNow.ToString('o')}
        return @{removed=$true;appId=$publication.app_id;assignments=$targets}
    }catch{
        if($actionId){$null=Invoke-AFDb "UPDATE deployment_actions SET state='uncertain',message='Removal not confirmed; no automatic retry' WHERE id=@id" @{id=$actionId}}
        throw
    }finally{$lock.Dispose()}
}
