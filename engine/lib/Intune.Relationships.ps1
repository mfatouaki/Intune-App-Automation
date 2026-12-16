function Set-AFIntuneSupersedence([string]$NewId,[string]$PreviousId,[bool]$UninstallPrevious) {
    foreach($id in @($NewId,$PreviousId)){if($id -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw 'Valid relationship app IDs required.'}}
    if($NewId -ieq $PreviousId){throw 'An app cannot supersede itself.'}
    $base='/beta/deviceAppManagement/mobileApps/'+$NewId
    $expected=if($UninstallPrevious){'replace'}else{'update'}
    $existing=Get-AFGraphCollection ($base+'/relationships')
    $match=@($existing|Where-Object {$_.'@odata.type' -eq '#microsoft.graph.mobileAppSupersedence' -and $_.targetId -ieq $PreviousId -and $_.targetType -eq 'child' -and $_.supersedenceType -eq $expected})
    if($existing.Count){if($existing.Count -eq 1 -and $match.Count -eq 1){return @{confirmed=$true;changed=$false}};throw 'Unexpected relationships exist. Nothing overwritten.'}
    # The new version is the parent; the superseded old version is its child.
    # Collection POST is rejected by Intune; use its updateRelationships action.
    $relationship=@{'@odata.type'='#microsoft.graph.mobileAppSupersedence';targetId=$PreviousId;targetType='child';supersedenceType=$expected}
    $null=Invoke-AppForgeGraph POST ($base+'/updateRelationships') @{relationships=@($relationship)}
    $after=Get-AFGraphCollection ($base+'/relationships')
    $match=@($after|Where-Object {$_.'@odata.type' -eq '#microsoft.graph.mobileAppSupersedence' -and $_.targetId -ieq $PreviousId -and $_.targetType -eq 'child' -and $_.supersedenceType -eq $expected})
    if($after.Count -ne 1 -or $match.Count -ne 1){throw 'Supersedence direction/type could not be confirmed. No assignment requested.'}
    return @{confirmed=$true;changed=$true}
}
function Resume-AFPublicationAfterSupersedence([string]$ReleaseId) {
    $lock=Enter-AFEngine;$actionId=''
    try {
        $context=Assert-AFGraphContext
        $release=Get-AFRelease $ReleaseId -Verify
        $null=Get-AFApproval $ReleaseId
        $app=Get-AFApp $release.app_id
        if($app.suspended){throw 'Application is paused.'}
        $rows=Get-AFRows 'SELECT * FROM publications WHERE release_id=@release AND tenant_id=@tenant' @{release=$ReleaseId;tenant=$context.TenantId}
        if($rows.Count -ne 1 -or $rows[0]['phase'] -ne 'supersedence-requested' -or -not $rows[0]['superseded_app_id']){throw 'Recovery only supports a tracked publication stopped before supersedence.'}
        $p=[PSCustomObject]$rows[0]
        $remote=Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/'+$p.app_id)
        if($remote.notes -cne $p.marker -or $remote.displayVersion -cne $release.version -or $remote.committedContentVersion -cne $p.content_version){throw 'Owned app and activated content not confirmed. Nothing changed.'}
        $file=Invoke-AppForgeGraph GET ('/v1.0/deviceAppManagement/mobileApps/'+$p.app_id+'/microsoft.graph.win32LobApp/contentVersions/'+$p.content_version+'/files/'+$p.content_file_id)
        if($file.uploadState -ne 'commitFileSuccess'){throw 'Committed content not confirmed.'}
        $targets=Get-AFPublicationTargets $p
        $expectedApp=$release.manifest.app|ConvertTo-Json -Depth 30|ConvertFrom-Json
        $expectedApp|Add-Member assignments $targets -Force
        if((Get-AFDeploymentHash $expectedApp) -ine (Get-AFDeploymentHash $app)){throw 'Deployment settings changed since publication. Recovery stopped.'}
        $assignmentPath='/beta/deviceAppManagement/mobileApps/'+$p.app_id+'/assignments'
        $existing=Get-AFGraphCollection $assignmentPath
        if($existing.Count){throw 'Assignments already exist. Reconcile instead of resuming.'}
        foreach($target in $targets){$group=Invoke-AppForgeGraph GET ('/v1.0/groups/'+$target.groupId+'?$select=id,securityEnabled');if($group.id -ine $target.groupId -or $group.securityEnabled -ne $true){throw 'Included group could not be verified.'}}
        # Validate the publication's original dependency targets before changing
        # supersedence or assignments; never resolve a newer target during recovery.
        Assert-AFNoUnresolvedDependencyUpdates $release.app_id
        $dependencies=Get-AFPublicationDependencyPlan $rows[0] $release.manifest.app
        Test-AFDependencyGraph $app $dependencies
        $actionId=[Guid]::NewGuid().ToString('N')
        $null=Invoke-AFDb "INSERT INTO deployment_actions(id,publication_id,kind,state,requested_by,requested_at,message) VALUES(@id,@publication,'resume-publication','requested',@actor,@at,'Resume owned committed app after verified supersedence failure')" @{id=$actionId;publication=$p.id;actor=Get-AFActor;at=[DateTime]::UtcNow.ToString('o')}
        Write-AFAudit 'publication-recovery-requested' $ReleaseId 'Existing owned content verified; no app recreation or content reupload.'
        $null=Set-AFIntuneSupersedence $p.app_id $p.superseded_app_id $app.uninstallPrevious
        Set-AFIntuneDependencies $p.app_id $dependencies
        Set-AFPublication $p.id 'assign-requested' 'Supersedence verified; resume selected assignments.'
        foreach($target in @($targets|Sort-Object exclude -Descending)){
            $null=Get-AFApproval $ReleaseId
            if((Get-AFDeploymentHash (Get-AFApp $release.app_id)) -ine (Get-AFDeploymentHash $app)){throw 'Configuration changed during recovery.'}
            # The publication row stores group and intent only; settings come from the unchanged app configuration (hash checked above).
            $configured=@((Get-AFAssignments $app)|Where-Object {$_.groupId -ieq $target.groupId})
            $assignment=Invoke-AppForgeGraph POST $assignmentPath (New-AFAssignmentBody $(if($configured.Count){$configured[0]}else{$target}))
            if(-not $assignment.id){throw 'Assignment not confirmed. No automatic retry.'}
            $null=Invoke-AFDb 'UPDATE publication_targets SET assignment_id=@assignment WHERE publication_id=@publication AND group_id=@group' @{assignment=$assignment.id;publication=$p.id;group=$target.groupId}
        }
        # Reconciliation owns its own engine lock. Release this one after the
        # remote mutations are fully journaled to avoid nested exclusive locks.
        $lock.Dispose();$lock=$null
        $confirmed=Confirm-AFPublication $ReleaseId
        $null=Invoke-AFDb "UPDATE deployment_actions SET state='completed',completed_at=@at,message='Existing publication resumed and verified' WHERE id=@id" @{at=[DateTime]::UtcNow.ToString('o');id=$actionId}
        return $confirmed
    } catch {
        if($actionId){$null=Invoke-AFDb "UPDATE deployment_actions SET state='uncertain',message='Recovery not confirmed; reconcile without automatic retry' WHERE id=@id" @{id=$actionId}}
        throw
    } finally {if($lock){$lock.Dispose()}}
}
