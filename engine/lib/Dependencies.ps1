# Local references, publication snapshots and guarded dependency maintenance.
# Definitions only: importing this module performs no Graph or database operation.
function Get-AFDependencyContext($App){
    return [string](Get-AppForgeProperty $App 'context' (Get-AppForgeProperty $App 'runAsAccount' 'system'))
}
function Test-AFLocalDependencyConfiguration($Apps){
    $byId=@{};$edges=@{}
    foreach($app in @($Apps)){$byId[[string]$app.id]=$app}
    foreach($app in @($Apps)){
        $children=[Collections.Generic.List[string]]::new()
        foreach($dependency in (Convert-AFDependencyReferences (Get-AppForgeProperty $app 'dependencies' @()) $app.id)){
            $localId=[string](Get-AppForgeProperty $dependency 'appId' '')
            if(-not $localId){continue}
            if(-not $byId.ContainsKey($localId)){throw ($app.id+': dependency '+$localId+' is not in your configured applications.')}
            if((Get-AFDependencyContext $app) -ne (Get-AFDependencyContext $byId[$localId])){throw ($app.id+': dependency '+$localId+' uses a different installation context.')}
            $children.Add($localId)
        }
        $edges[[string]$app.id]=@($children.ToArray())
    }
    function Visit-AFLocalDependency([string]$Id,$Edges,$Visiting,$Done,[int]$Depth){
        if($Visiting.ContainsKey($Id)){throw ('Circular application dependency: '+$Id)}
        if($Depth -gt 100){throw 'A tracked dependency chain exceeds 100 applications.'}
        if($Done.ContainsKey($Id)){return}
        $Visiting[$Id]=$true
        foreach($child in @($Edges[$Id])){Visit-AFLocalDependency $child $Edges $Visiting $Done ($Depth+1)}
        $null=$Visiting.Remove($Id);$Done[$Id]=$true
    }
    $visiting=@{};$done=@{}
    foreach($app in @($Apps)){Visit-AFLocalDependency $app.id $edges $visiting $done 1}
}
function Get-AFTrackedUpdateOrder($Apps){
    # An untracked/paused dependency may already exist in Intune; do not enable it.
    $byId=@{};foreach($app in @($Apps)){$byId[[string]$app.id]=$app}
    $visiting=@{};$done=@{};$ordered=[Collections.Generic.List[object]]::new()
    function Add-AFOrderedDependency([string]$Id,$ById,$Visiting,$Done,$Ordered){
        if($Visiting.ContainsKey($Id)){throw ('Circular application dependency: '+$Id)}
        if($Done.ContainsKey($Id)){return}
        $Visiting[$Id]=$true
        foreach($reference in (Convert-AFDependencyReferences (Get-AppForgeProperty $ById[$Id] 'dependencies' @()) $Id)){
            $child=[string](Get-AppForgeProperty $reference 'appId' '')
            if($child -and $ById.ContainsKey($child)){Add-AFOrderedDependency $child $ById $Visiting $Done $Ordered}
        }
        $null=$Visiting.Remove($Id);$Done[$Id]=$true;$Ordered.Add($ById[$Id])
    }
    foreach($app in @($Apps)){Add-AFOrderedDependency $app.id $byId $visiting $done $ordered}
    return ,@($ordered.ToArray())
}
function Assert-AFNoUnresolvedDependencyUpdates([string]$LocalId){
    $tenant=(Get-AFConfig).connection.tenantId
    $pending=Get-AFRows "SELECT id FROM tracked_dependency_updates WHERE tenant_id=@tenant AND (dependency_app_id=@app OR parent_app_id=@app) AND state IN ('requested','uncertain')" @{tenant=$tenant;app=$LocalId}
    if($pending.Count){throw 'A dependency change is unresolved. Run Reconcile publication before another update.'}
}
function Get-AFTrackedDependencyTarget([string]$LocalId,$Parent){
    $config=Get-AFConfig;$tenant=$config.connection.tenantId
    $known=@($config.apps|Where-Object id -IEQ $LocalId)
    if(-not $known.Count){$known=@((Get-AppForgeProperty $config 'dependencyApplications' @())|Where-Object id -IEQ $LocalId)}
    if($known.Count -ne 1){throw ('Unknown tracked dependency: '+$LocalId)}
    $descriptor=$known[0];Assert-AFNoUnresolvedDependencyUpdates $LocalId
    Assert-AFNoUnresolvedRollback $LocalId
    $attempts=Get-AFRows 'SELECT p.*,r.version FROM publications p JOIN releases r ON r.id=p.release_id WHERE r.app_id=@app AND p.tenant_id=@tenant ORDER BY p.started_at DESC' @{app=$LocalId;tenant=$tenant}
    if(@($attempts|Where-Object {$_['phase'] -notin @('published-pilot','pilot-removed','deleted-in-intune')}).Count){throw ('Dependency '+$LocalId+' has an unresolved publication.')}
    $active=@($attempts|Where-Object {$_['phase'] -eq 'published-pilot'})
    $id=if($active.Count){[string]$active[0]['app_id']}else{[string](Get-AppForgeProperty $descriptor 'intuneAppId' (Get-AppForgeProperty $descriptor 'supersededAppId' ''))}
    if($attempts.Count -and -not $active.Count){throw ('Dependency '+$LocalId+' has no active confirmed publication.')}
    if($id -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw ('Publish dependency '+$LocalId+' first, or associate its existing Intune app.')}
    $remote=Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/'+$id)
    if($remote.id -ine $id -or (Get-AppForgeProperty $remote '@odata.type' '') -ne '#microsoft.graph.win32LobApp' -or $remote.publishingState -ne 'published'){throw ('Dependency '+$LocalId+' is not a published Intune Win32 application.')}
    $publisher=[string](Get-AppForgeProperty $descriptor 'vendor' (Get-AppForgeProperty $descriptor 'publisher' ''))
    if($remote.publisher -ine $publisher -or ($remote.displayName -ine $descriptor.name -and $remote.displayName -ine ($descriptor.name+' '+$remote.displayVersion))){throw ('Dependency '+$LocalId+' no longer matches its application identity.')}
    if((Get-AppForgeProperty $remote.installExperience 'runAsAccount' '') -ne (Get-AFDependencyContext $Parent)){throw ('Dependency '+$LocalId+' uses a different installation context.')}
    if($active.Count -and $remote.notes -cne $active[0]['marker']){throw ('Dependency '+$LocalId+' ownership changed in Intune.')}
    if($active.Count -and $remote.displayVersion -cne $active[0]['version']){throw ('Dependency '+$LocalId+' version changed outside its confirmed publication.')}
    Assert-AFVersionAllowed $LocalId ([string]$remote.displayVersion)
    return $id.ToLowerInvariant()
}
function Resolve-AFIntuneDependencies($App){
    $seen=@{};$resolved=[Collections.Generic.List[object]]::new()
    foreach($reference in (Convert-AFDependencyReferences (Get-AppForgeProperty $App 'dependencies' @()) $App.id)){
        $localId=[string](Get-AppForgeProperty $reference 'appId' '')
        $id=if($localId){Get-AFTrackedDependencyTarget $localId $App}else{[string]$reference.id}
        if($id -ieq (Get-AppForgeProperty $App 'supersededAppId' '') -or $seen.ContainsKey($id)){throw 'Resolved dependencies contain a duplicate or the application itself.'}
        $seen[$id]=$true;$item=[pscustomobject]@{id=$id;autoInstall=[bool]$reference.autoInstall}
        if($localId){$item|Add-Member appId $localId}
        $resolved.Add($item)
    }
    return ,@($resolved.ToArray())
}
function Get-AFPublicationDependencyPlan($Publication,$LegacyApp){
    $rows=Get-AFRows 'SELECT plan FROM publication_dependency_plans WHERE publication_id=@publication' @{publication=$Publication['id']}
    if($rows.Count){
        $saved=$rows[0]['plan']|ConvertFrom-Json;$items=@($saved);$seen=@{}
        if($items.Count -gt 20){throw 'Saved dependency plan exceeds twenty targets.'}
        foreach($item in $items){
            $localId=[string](Get-AppForgeProperty $item 'appId' '')
            if($item.id -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$' -or $item.autoInstall -isnot [bool] -or ($localId -and $localId -notmatch '^[A-Za-z0-9_-]{1,80}$') -or $seen.ContainsKey([string]$item.id)){throw 'Saved dependency targets are invalid or duplicated.'}
            $seen[[string]$item.id]=$true
        }
        return ,$items
    }
    $references=Convert-AFDependencyReferences (Get-AppForgeProperty $LegacyApp 'dependencies' @()) ([string](Get-AppForgeProperty $LegacyApp 'id' ''))
    if(@($references|Where-Object {Get-AppForgeProperty $_ 'appId' ''}).Count){throw 'The publication has no saved dependency targets. Manual review is required.'}
    return ,@($references)
}
function Save-AFPublicationDependencyPlan([string]$PublicationId,$Dependencies){
    $null=Invoke-AFDb 'INSERT OR REPLACE INTO publication_dependency_plans(publication_id,plan,updated_at) VALUES(@publication,@plan,@at)' @{publication=$PublicationId;plan=(ConvertTo-Json -InputObject @($Dependencies) -Depth 8 -Compress);at=[DateTime]::UtcNow.ToString('o')}
}
function Convert-AFTrackedRelationships($Relationships){
    $result=[Collections.Generic.List[object]]::new()
    foreach($relation in @($Relationships)){
        $type=[string](Get-AppForgeProperty $relation '@odata.type' '')
        if($type -notin @('#microsoft.graph.mobileAppDependency','#microsoft.graph.mobileAppSupersedence') -or $relation.targetType -ne 'child' -or $relation.targetId -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw 'Unexpected Intune relationship. Dependency maintenance stopped.'}
        $item=[ordered]@{'@odata.type'=$type;targetId=$relation.targetId.ToLowerInvariant();targetType='child'}
        if($type -eq '#microsoft.graph.mobileAppDependency'){
            if($relation.dependencyType -notin @('autoInstall','detect')){throw 'Unknown dependency installation policy.'}
            $item.dependencyType=$relation.dependencyType
        }else{
            if($relation.supersedenceType -notin @('update','replace')){throw 'Unknown supersedence policy.'}
            $item.supersedenceType=$relation.supersedenceType
        }
        $result.Add([pscustomobject]$item)
    }
    return ,@($result.ToArray())
}
function Get-AFTrackedRelationshipSignature($Relationships){
    return (@((Convert-AFTrackedRelationships $Relationships)|ForEach-Object {
        $_.'@odata.type'+'|'+$_.targetId+'|'+$_.targetType+'|'+(Get-AppForgeProperty $_ 'dependencyType' '')+'|'+(Get-AppForgeProperty $_ 'supersedenceType' '')
    }|Sort-Object) -join ';')
}
function Complete-AFTrackedDependencyUpdate($Action){
    $dependencies=$Action['dependencies']|ConvertFrom-Json
    # If the process stops between these writes, the pending action still provides
    # both snapshots; read-only reconciliation can safely finish the local journal.
    Save-AFPublicationDependencyPlan $Action['publication_id'] $dependencies
    $null=Invoke-AFDb "UPDATE tracked_dependency_updates SET state='completed',completed_at=@at,message='Dependency relationship readback confirmed' WHERE id=@id" @{id=$Action['id'];at=[DateTime]::UtcNow.ToString('o')}
}
function Confirm-AFTrackedDependencyUpdates([string]$LocalId){
    $tenant=(Get-AFConfig).connection.tenantId;$confirmed=0
    $actions=Get-AFRows "SELECT * FROM tracked_dependency_updates WHERE tenant_id=@tenant AND (dependency_app_id=@app OR parent_app_id=@app) AND state IN ('requested','uncertain')" @{tenant=$tenant;app=$LocalId}
    foreach($action in $actions){
        $matching=Get-AFRows 'SELECT * FROM publications WHERE id=@publication AND tenant_id=@tenant' @{publication=$action['publication_id'];tenant=$tenant}
        if($matching.Count -ne 1){throw 'Tracked dependency publication is missing.'}
        $publication=$matching[0]
        $remote=Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/'+$publication['app_id'])
        if($remote.id -ine $publication['app_id'] -or $remote.notes -cne $action['marker']){throw 'Dependency parent ownership changed. Nothing modified.'}
        $actual=Get-AFTrackedRelationshipSignature (Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/'+$remote.id+'/relationships'))
        $after=$action['after_relationships']|ConvertFrom-Json;$before=$action['before_relationships']|ConvertFrom-Json
        if($actual -ceq (Get-AFTrackedRelationshipSignature $after)){
            Complete-AFTrackedDependencyUpdate $action;$confirmed++
        }elseif($actual -ceq (Get-AFTrackedRelationshipSignature $before)){
            $null=Invoke-AFDb "UPDATE tracked_dependency_updates SET state='not-applied',completed_at=@at,message='Original relationships confirmed; a future explicit Publish may retry' WHERE id=@id" @{id=$action['id'];at=[DateTime]::UtcNow.ToString('o')}
        }else{throw 'Dependency relationships differ from both saved plans. Review in Intune is required.'}
    }
    return $confirmed
}
function Get-AFDependencyReferenceSignature($Dependencies){
    return (@((Convert-AFDependencyReferences $Dependencies)|ForEach-Object {
        $(if(Get-AppForgeProperty $_ 'appId' ''){'app:'+ $_.appId.ToLowerInvariant()}else{'intune:'+ $_.id.ToLowerInvariant()})+'|'+[string]$_.autoInstall
    }|Sort-Object) -join ';')
}
function Sync-AFTrackedDependents([string]$LocalId){
    $lock=Enter-AFEngine
    try{
        Assert-AFNoUnresolvedDependencyUpdates $LocalId
        $config=Get-AFConfig;$tenant=$config.connection.tenantId;$seen=@{};$updated=0;$skipped=0
        $parents=Get-AFRows "SELECT p.*,r.app_id AS local_app_id FROM publications p JOIN releases r ON r.id=p.release_id WHERE p.tenant_id=@tenant AND p.phase='published-pilot' ORDER BY p.started_at DESC" @{tenant=$tenant}
        foreach($publication in $parents){
            $parentId=[string]$publication['local_app_id']
            if($seen.ContainsKey($parentId)){continue};$seen[$parentId]=$true
            $configured=@($config.apps|Where-Object id -IEQ $parentId)
            if($configured.Count -ne 1 -or $parentId -ieq $LocalId -or -not (Get-AppForgeProperty $configured[0] 'selected' $false) -or (Get-AppForgeProperty $configured[0] 'suspended' $false)){continue}
            $modes=@((Get-AppForgeProperty $config 'dependencyApplications' @())|Where-Object id -IEQ $parentId)
            if($modes.Count -and (-not $modes[0].enabled -or -not $modes[0].autoPublish)){continue}
            # Old fixed-ID publications have no tracked plan and are left alone.
            $planRows=Get-AFRows 'SELECT plan FROM publication_dependency_plans WHERE publication_id=@publication' @{publication=$publication['id']}
            if(-not $planRows.Count){continue}
            $plan=Get-AFPublicationDependencyPlan $publication $configured[0]
            if(-not @($plan|Where-Object {(Get-AppForgeProperty $_ 'appId' '') -ieq $LocalId}).Count){continue}
            $references=@(foreach($item in $plan){
                if(Get-AppForgeProperty $item 'appId' ''){[pscustomobject]@{appId=$item.appId;autoInstall=[bool]$item.autoInstall}}
                else{[pscustomobject]@{id=$item.id;autoInstall=[bool]$item.autoInstall}}
            })
            if((Get-AFDependencyReferenceSignature $references) -cne (Get-AFDependencyReferenceSignature (Get-AppForgeProperty $configured[0] 'dependencies' @()))){$skipped++;continue}
            Assert-AFNoUnresolvedDependencyUpdates $parentId
            $parent=Copy-AFDependencyApplication $configured[0]
            $parent|Add-Member supersededAppId ([string]$publication['app_id']) -Force
            $wanted=Resolve-AFIntuneDependencies $parent
            $remote=Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/'+$publication['app_id'])
            if($remote.id -ine $publication['app_id'] -or $remote.notes -cne $publication['marker'] -or $remote.publishingState -ne 'published' -or (Get-AppForgeProperty $remote '@odata.type' '') -ne '#microsoft.graph.win32LobApp' -or (Get-AppForgeProperty $remote.installExperience 'runAsAccount' '') -ne (Get-AFDependencyContext $parent)){throw 'Dependency parent ownership, context or publication changed. Nothing modified.'}
            $base='/beta/deviceAppManagement/mobileApps/'+$remote.id
            $before=Convert-AFTrackedRelationships (Get-AFGraphCollection ($base+'/relationships'))
            if(-not (Test-AFDependencyRelationships $before $plan)){throw 'Dependency links changed in Intune. Nothing overwritten.'}
            $after=@($before|Where-Object {$_.'@odata.type' -ne '#microsoft.graph.mobileAppDependency'})+@(foreach($item in $wanted){
                [pscustomobject]@{'@odata.type'='#microsoft.graph.mobileAppDependency';targetId=$item.id;targetType='child';dependencyType=$(if($item.autoInstall){'autoInstall'}else{'detect'})}
            })
            if((Get-AFTrackedRelationshipSignature $before) -ceq (Get-AFTrackedRelationshipSignature $after)){continue}
            Test-AFDependencyGraph $parent $wanted
            # Refresh ownership and the whole relationship set immediately before
            # journaling the replacement. Preserve every known supersedence link.
            $fresh=Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/'+$publication['app_id'])
            if($fresh.id -ine $remote.id -or $fresh.notes -cne $publication['marker'] -or $fresh.publishingState -ne 'published' -or (Get-AppForgeProperty $fresh.installExperience 'runAsAccount' '') -ne (Get-AFDependencyContext $parent)){throw 'Dependency parent changed before replacement.'}
            if((Get-AFTrackedRelationshipSignature (Get-AFGraphCollection ($base+'/relationships'))) -cne (Get-AFTrackedRelationshipSignature $before)){throw 'Dependency links changed before replacement. Nothing overwritten.'}
            $actionId=[guid]::NewGuid().ToString('N')
            $action=@{id=$actionId;publication_id=$publication['id'];dependencies=(ConvertTo-Json -InputObject @($wanted) -Depth 8 -Compress)}
            $null=Invoke-AFDb "INSERT INTO tracked_dependency_updates(id,tenant_id,dependency_app_id,publication_id,parent_app_id,marker,before_relationships,after_relationships,dependencies,state,requested_at,message) VALUES(@id,@tenant,@child,@publication,@parent,@marker,@before,@after,@dependencies,'requested',@at,'Follow confirmed dependency publication')" @{id=$actionId;tenant=$tenant;child=$LocalId;publication=$publication['id'];parent=$parentId;marker=$publication['marker'];before=(ConvertTo-Json -InputObject @($before) -Depth 8 -Compress);after=(ConvertTo-Json -InputObject @($after) -Depth 8 -Compress);dependencies=$action.dependencies;at=[DateTime]::UtcNow.ToString('o')}
            try{
                $null=Invoke-AppForgeGraph POST ($base+'/updateRelationships') @{relationships=@($after)}
                if((Get-AFTrackedRelationshipSignature (Get-AFGraphCollection ($base+'/relationships'))) -cne (Get-AFTrackedRelationshipSignature $after)){throw 'Dependency update was not confirmed.'}
                Complete-AFTrackedDependencyUpdate $action;$updated++
                Write-AFAudit 'tracked-dependency-updated' $parentId ('Followed '+$LocalId+'; other relationships and assignments preserved.')
            }catch{
                $null=Invoke-AFDb "UPDATE tracked_dependency_updates SET state='uncertain',message=@message WHERE id=@id" @{id=$actionId;message=$_.Exception.Message}
                throw
            }
        }
        return @{updated=$updated;skipped=$skipped}
    }finally{$lock.Dispose()}
}
function Copy-AFDependencyApplication($App){
    return (ConvertTo-Json -InputObject $App -Depth 40 -Compress|ConvertFrom-Json)
}
