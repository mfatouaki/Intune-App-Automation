# Opt-in remote retention. Publication records and local releases are never deleted.
function Convert-AFRetentionRelations($Relations){
    return ,@(foreach($r in $Relations){
        $type=[string](Get-AppForgeProperty $r '@odata.type' '')
        if($r.targetType -eq 'parent'){continue} # Read-only inverse edge; its parent is inspected separately.
        if($r.targetType -ne 'child' -or $type -notin @('#microsoft.graph.mobileAppDependency','#microsoft.graph.mobileAppSupersedence')){throw 'Unknown relationship shape; Intune cleanup stopped.'}
        $entry=@{'@odata.type'=$type;targetId=[string]$r.targetId;targetType='child'}
        if($type -eq '#microsoft.graph.mobileAppDependency'){$entry.dependencyType=[string]$r.dependencyType}else{$entry.supersedenceType=[string]$r.supersedenceType}
        [pscustomobject]$entry
    })
}
function Get-AFRetentionSignature($Relations){
    $clean=Convert-AFRetentionRelations $Relations
    return (@($clean|ForEach-Object {($_.'@odata.type'+'|'+$_.targetId+'|'+$_.targetType+'|'+(Get-AppForgeProperty $_ 'dependencyType' '')+'|'+(Get-AppForgeProperty $_ 'supersedenceType' ''))}|Sort-Object) -join "`n")
}
function Test-AFRetentionAssignments($Actual,$Publication){
    # The immutable target journal remains after a confirmed group move. An
    # unassigned historical version is eligible; any new assignment protects it.
    if((Get-AppForgeProperty $Publication 'phase' '') -eq 'pilot-removed'){
        return @($Actual).Count -eq 0
    }
    $expected=Get-AFPublicationTargets ([pscustomobject]$Publication)
    if(@($Actual).Count -ne @($expected).Count){return $false}
    foreach($item in $expected){
        $matches=@($Actual|Where-Object { $_.id -ceq $item.id -and $_.intent -ceq $item.intent -and $_.target.groupId -ieq $item.groupId -and $_.target.'@odata.type' -ceq $(if($item.exclude){'#microsoft.graph.exclusionGroupAssignmentTarget'}else{'#microsoft.graph.groupAssignmentTarget'}) })
        if(-not $item.id -or $matches.Count -ne 1 -or (Get-AppForgeProperty $matches[0].target 'deviceAndAppManagementAssignmentFilterId' '')){return $false}
        $settings=Get-AppForgeProperty $matches[0] 'settings' $null
        if($settings){
            if((Get-AppForgeProperty $settings 'notifications' 'showAll') -ne 'showAll' -or (Get-AppForgeProperty $settings 'deliveryOptimizationPriority' 'notConfigured') -ne 'notConfigured'){return $false}
            foreach($field in @('restartGracePeriod','autoUpdateSettings')){if($null -ne (Get-AppForgeProperty $settings $field $null)){return $false}}
            $time=Get-AppForgeProperty $settings 'installTimeSettings' $null
            if($time -and ((Get-AppForgeProperty $time 'useLocalTime' $false) -or (Get-AppForgeProperty $time 'startDateTime' '') -or (Get-AppForgeProperty $time 'deadlineDateTime' ''))){return $false}
        }
    }
    return $true
}
function Get-AFIntuneRetentionPlan($App){
    $null=Get-AFAppOptions $App
    $settings=Get-AppForgeProperty $App 'intuneRetention' $null
    if(-not $settings -or -not (Get-AppForgeProperty $settings 'enabled' $false)){return @{enabled=$false;candidates=@();protected=@();updates=@();snapshot='';tenant='';app=$App.id}}
    $context=Assert-AFGraphContext;$tenant=[string]$context.TenantId
    Assert-AFNoUnresolvedRollback $App.id
    $rollbackReleases=Get-AFPendingRollbackReleases $App.id
    $pending=Get-AFRows "SELECT id FROM intune_retention_actions WHERE tenant_id=@tenant AND local_app_id=@app AND state<>'completed'" @{tenant=$tenant;app=$App.id}
    if($pending.Count){throw 'Earlier Intune cleanup is unresolved. Review its journal before enabling another cleanup; no automatic retry.'}
    $rows=Get-AFRows 'SELECT p.*,r.version,r.app_id AS local_app_id FROM publications p JOIN releases r ON r.id=p.release_id WHERE r.app_id=@app AND p.tenant_id=@tenant ORDER BY p.started_at DESC,p.id DESC' @{app=$App.id;tenant=$tenant}
    if(@($rows|Where-Object {$_['phase'] -notin @('published-pilot','pilot-removed','deleted-in-intune')}).Count){throw 'Publication is unresolved. Intune retention stopped.'}
    $active=@($rows|Where-Object {$_['phase'] -eq 'published-pilot'}|Select-Object -First 1)
    $all=Get-AFGraphCollection '/beta/deviceAppManagement/mobileApps?$top=100'
    if($all.Count -gt 2000){throw 'Intune retention scan exceeds 2000 apps.'}
    $remote=@{};foreach($item in $all){if($remote.ContainsKey([string]$item.id)){throw 'Duplicate remote app identity.'};$remote[[string]$item.id]=$item}
    $owned=@{};$protected=@();$live=@();$instance=(Get-AFConfig).instanceId
    foreach($row in $rows){
        $id=[string]$row['app_id'];if(-not $id -or -not $remote.ContainsKey($id)){continue}
        if($owned.ContainsKey($id)){throw 'Duplicate publication identity.'}
        $item=$remote[$id];$marker='IntuneAppAutomation/'+$instance+'/'+$row['release_id']
        if($row['marker'] -cne $marker -or (Get-AppForgeProperty $item 'notes' '') -cne $marker -or (Get-AppForgeProperty $item '@odata.type' '') -cne '#microsoft.graph.win32LobApp' -or $item.displayVersion -cne $row['version'] -or $item.publishingState -cne 'published' -or (Get-AppForgeProperty $item.installExperience 'runAsAccount' '') -cne (Get-AFRunAsAccount $App)){
            $protected+=[pscustomobject]@{id=$id;reason='Ownership, version or installation context changed'};continue
        }
        $owned[$id]=$row;$live+=$id
    }
    $wanted=@($live|Select-Object -Skip $settings.keepVersions)
    if(-not $wanted.Count){return @{enabled=$true;candidates=@();protected=$protected;updates=@();snapshot='';tenant=$tenant;app=$App.id}}
    # Every incoming edge is read, including edges from applications outside this tool.
    $relations=@{}
    foreach($item in $all){
        if((Get-AppForgeProperty $item '@odata.type' '') -ne '#microsoft.graph.win32LobApp'){continue}
        $relations[[string]$item.id]=Convert-AFRetentionRelations (Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/'+$item.id+'/relationships'))
    }
    $candidates=@();$assignments=@{}
    foreach($id in $wanted){
        $reason=''
        if($owned[$id]['release_id'] -in $rollbackReleases -or ($active.Count -and $active[0]['app_id'] -ceq $id)){$protected+=[pscustomobject]@{id=$id;reason='Active publication or pending rollback'};continue}
        foreach($parent in $relations.Keys){foreach($relation in $relations[$parent]){
            if($relation.targetId -ine $id){continue}
            if($relation.'@odata.type' -eq '#microsoft.graph.mobileAppDependency' -or -not $owned.ContainsKey($parent)){$reason='Referenced by a dependency or external supersedence';break}
            # Only journalled chain links may be detached automatically.
            if($owned[$parent]['superseded_app_id'] -ine $id){$reason='Supersedence changed outside publication';break}
        };if($reason){break}}
        $assignments[$id]=Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/'+$id+'/assignments')
        if(-not (Test-AFRetentionAssignments $assignments[$id] $owned[$id])){$reason='Assignments changed or cannot be verified'}
        if($reason){$protected+=[pscustomobject]@{id=$id;reason=$reason}}else{$candidates+=[pscustomobject]@{id=$id;releaseId=$owned[$id]['release_id'];version=$owned[$id]['version'];marker=$owned[$id]['marker']}}
    }
    $ids=@($candidates|ForEach-Object {$_.id});$updates=@()
    foreach($parent in $relations.Keys){
        $before=$relations[$parent];$after=@($before|Where-Object { $_.'@odata.type' -ne '#microsoft.graph.mobileAppSupersedence' -or $_.targetId -notin $ids })
        if($after.Count -ne $before.Count){
            if(-not $owned.ContainsKey($parent)){throw 'Foreign supersedence cannot be modified.'}
            $updates+=[pscustomobject]@{id=$parent;marker=$owned[$parent]['marker'];before=$before;after=$after}
        }
    }
    # Canonical snapshot detects drift between preview and the mutation pass.
    $snapshot=@($candidates|ForEach-Object {'C|'+$_.id+'|'+$_.marker})+@($protected|ForEach-Object {'P|'+$_.id+'|'+$_.reason})
    foreach($id in ($relations.Keys|Sort-Object)){$snapshot+=('R|'+$id+'|'+(Get-AFRetentionSignature $relations[$id]))}
    foreach($id in ($assignments.Keys|Sort-Object)){$snapshot+=('A|'+$id+'|'+($assignments[$id]|ConvertTo-Json -Depth 20 -Compress))}
    return @{enabled=$true;candidates=$candidates;protected=$protected;updates=$updates;snapshot=($snapshot -join "`n");tenant=$tenant;app=$App.id}
}
function Invoke-AFConfiguredIntuneRetention($App){
    $settings=Get-AppForgeProperty $App 'intuneRetention' $null
    if(-not $settings -or -not (Get-AppForgeProperty $settings 'enabled' $false)){return @{removed=0;protected=0}}
    $lock=Enter-AFEngine;$action=''
    try{
        $plan=Get-AFIntuneRetentionPlan $App
        if(-not $plan.candidates.Count){return @{removed=0;protected=$plan.protected.Count}}
        $confirmed=Get-AFIntuneRetentionPlan $App
        if($confirmed.snapshot -cne $plan.snapshot){throw 'Intune cleanup preview changed. Nothing deleted.'}
        $action=[guid]::NewGuid().ToString('N')
        $null=Invoke-AFDb "INSERT INTO intune_retention_actions(id,tenant_id,local_app_id,state,plan,requested_at,message) VALUES(@id,@tenant,@app,'requested',@plan,@at,'Owned version retention requested')" @{id=$action;tenant=$plan.tenant;app=$App.id;plan=($plan|ConvertTo-Json -Depth 25 -Compress);at=[DateTime]::UtcNow.ToString('o')}
        foreach($update in $plan.updates){
            $path='/beta/deviceAppManagement/mobileApps/'+$update.id
            $parent=Invoke-AppForgeGraph GET $path
            if($parent.notes -cne $update.marker -or (Get-AFRetentionSignature (Get-AFGraphCollection ($path+'/relationships'))) -cne (Get-AFRetentionSignature $update.before)){throw 'Supersedence changed before cleanup. Review required.'}
            $null=Invoke-AppForgeGraph POST ($path+'/updateRelationships') @{relationships=@($update.after)}
            if((Get-AFRetentionSignature (Get-AFGraphCollection ($path+'/relationships'))) -cne (Get-AFRetentionSignature $update.after)){throw 'Supersedence cleanup not confirmed. No deletion.'}
        }
        foreach($candidate in $plan.candidates){
            $path='/beta/deviceAppManagement/mobileApps/'+$candidate.id
            $current=Invoke-AppForgeGraph GET $path
            if($current.notes -cne $candidate.marker -or $current.displayVersion -cne $candidate.version -or (Get-AppForgeProperty $current '@odata.type' '') -cne '#microsoft.graph.win32LobApp' -or $current.publishingState -cne 'published' -or (Get-AppForgeProperty $current.installExperience 'runAsAccount' '') -cne (Get-AFRunAsAccount $App)){throw 'Candidate changed before deletion.'}
            $pub=Get-AFRows 'SELECT * FROM publications WHERE app_id=@id AND tenant_id=@tenant' @{id=$candidate.id;tenant=$plan.tenant}
            if($candidate.releaseId -in (Get-AFPendingRollbackReleases $App.id)){throw 'A rollback preview now protects this version.'}
            if($pub.Count -ne 1 -or -not (Test-AFRetentionAssignments (Get-AFGraphCollection ($path+'/assignments')) $pub[0])){throw 'Assignments changed before deletion.'}
            # Fresh global reference check after unlinking. A new dependency stops deletion.
            $all=Get-AFGraphCollection '/beta/deviceAppManagement/mobileApps?$top=100'
            if($all.Count -gt 2000){throw 'Reference scan exceeds retention limit.'}
            foreach($item in $all){
                if((Get-AppForgeProperty $item '@odata.type' '') -ne '#microsoft.graph.win32LobApp'){continue}
                $relations=Convert-AFRetentionRelations (Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/'+$item.id+'/relationships'))
                if(@($relations|Where-Object targetId -IEQ $candidate.id).Count){throw 'Candidate acquired an incoming relationship. Nothing further deleted.'}
            }
            $null=Invoke-AppForgeGraph DELETE $path
            $after=Get-AFGraphCollection '/beta/deviceAppManagement/mobileApps?$top=100'
            if(@($after|Where-Object id -IEQ $candidate.id).Count){throw 'Intune deletion not confirmed. No automatic retry.'}
            $null=Invoke-AFDb 'INSERT INTO intune_archives(tenant_id,app_id,release_id,action_id,deleted_at) VALUES(@tenant,@id,@release,@action,@at)' @{tenant=$plan.tenant;id=$candidate.id;release=$candidate.releaseId;action=$action;at=[DateTime]::UtcNow.ToString('o')}
            Write-AFAudit 'intune-old-version-deleted' $candidate.id ('Owned old version '+$candidate.version+'; publication history preserved.')
        }
        $null=Invoke-AFDb "UPDATE intune_retention_actions SET state='completed',completed_at=@at,message='Deletion and supersedence readback confirmed' WHERE id=@id" @{id=$action;at=[DateTime]::UtcNow.ToString('o')}
        return @{removed=$plan.candidates.Count;protected=$plan.protected.Count}
    }catch{
        if($action){$null=Invoke-AFDb "UPDATE intune_retention_actions SET state='uncertain',message=@message WHERE id=@id" @{id=$action;message=$_.Exception.Message}}
        throw
    }finally{$lock.Dispose()}
}
function Confirm-AFIntuneRetentionAction([string]$ActionId){
    # Read-only remote reconciliation; never repeats an unlink or DELETE.
    $lock=Enter-AFEngine
    try{
        $context=Assert-AFGraphContext
        $rows=Get-AFRows "SELECT * FROM intune_retention_actions WHERE id=@id AND tenant_id=@tenant AND state<>'completed'" @{id=$ActionId;tenant=$context.TenantId}
        if($rows.Count -ne 1){throw 'No unresolved cleanup action for the configured tenant.'}
        $plan=$rows[0]['plan']|ConvertFrom-Json
        $all=Get-AFGraphCollection '/beta/deviceAppManagement/mobileApps?$top=100'
        if(@($all|Where-Object {$_.id -in @($plan.candidates.id)}).Count){throw 'Some planned versions still exist. Review Intune and the journal manually; no automatic retry.'}
        foreach($update in $plan.updates){
            if(-not @($all|Where-Object id -IEQ $update.id).Count){continue}
            $remote=Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/'+$update.id)
            $actual=Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/'+$update.id+'/relationships')
            if($remote.notes -cne $update.marker -or (Get-AFRetentionSignature $actual) -cne (Get-AFRetentionSignature $update.after)){throw 'Retained parent relationships differ; manual review required.'}
        }
        foreach($candidate in $plan.candidates){$null=Invoke-AFDb 'INSERT OR IGNORE INTO intune_archives(tenant_id,app_id,release_id,action_id,deleted_at) VALUES(@tenant,@id,@release,@action,@at)' @{tenant=$context.TenantId;id=$candidate.id;release=$candidate.releaseId;action=$ActionId;at=[DateTime]::UtcNow.ToString('o')}}
        $null=Invoke-AFDb "UPDATE intune_retention_actions SET state='completed',completed_at=@at,message='Read-only reconciliation confirmed removed versions and retained relationships' WHERE id=@id" @{id=$ActionId;at=[DateTime]::UtcNow.ToString('o')}
        Write-AFAudit 'intune-retention-reconciled' $ActionId 'Read-only remote verification completed; no Graph mutation.'
    }finally{$lock.Dispose()}
}
