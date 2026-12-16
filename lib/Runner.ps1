# Script-first orchestration. The existing engine performs verified downloads,
# immutable packaging, Graph content upload, supersedence and assignments.
function Read-UpdateConfiguration([string]$Path) {
    $path=Assert-AppForgePlainPath ([IO.Path]::GetFullPath($Path))
    if(-not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -gt 16777216){throw 'apps.json is missing or exceeds 16 MB.'}
    $config=[IO.File]::ReadAllText($path)|ConvertFrom-Json
    if($config.schemaVersion -ne 1 -or -not $config.connection -or $null -eq (Get-AppForgeProperty $config 'apps' $null)){throw 'Expected schemaVersion 1, connection and apps in apps.json.'}
    if(@($config.apps).Count -gt 2000){throw 'Maximum 2000 active app configurations. Keep unselected apps in the catalogue.'}
    $seen=@{}
    foreach($app in $config.apps){
        if($app.id -notmatch '^[A-Za-z0-9_-]{1,80}$' -or $seen.ContainsKey($app.id)){throw 'Each app needs a unique local ID.'}
        $seen[$app.id]=$true
        foreach($field in @('enabled','autoPublish')){
            $value=Get-AppForgeProperty $app $field $false
            if($value -isnot [bool]){throw ($app.id+': '+$field+' must be true or false.')}
        }
    }
    Test-AFLocalDependencyConfiguration $config.apps
    return $config
}
function Convert-UpdateApplication($Entry) {
    $profileId=[string](Get-AppForgeProperty $Entry 'profile' '')
    if($profileId){
        $profiles=@((Get-AFBundledProfiles)|Where-Object id -CEQ $profileId)
        if($profiles.Count -ne 1){throw ('Unknown bundled profile: '+$profileId)}
        $raw=$profiles[0]|ConvertTo-Json -Depth 25|ConvertFrom-Json
    }else{
        $installation=Get-AppForgeProperty $Entry 'installation' ([pscustomobject]@{})
        $detection=Get-AppForgeProperty $Entry 'detection' ([pscustomobject]@{})
        $type=[string](Get-AppForgeProperty $installation 'type' 'msi')
        $raw=[pscustomobject]@{
            id=$Entry.id;name=(Get-AppForgeProperty $Entry 'name' '');vendor=(Get-AppForgeProperty $Entry 'publisher' '')
            description=(Get-AppForgeProperty $Entry 'description' 'Managed by the scheduled Intune update script.')
            version='0.0.0';sourceType='json';installerType=$type;installerName=('Setup.'+$type)
            installArgs=(Get-AppForgeProperty $installation 'arguments' $(if($type -eq 'msi'){'/qn /norestart'}else{''}))
            uninstallPath=(Get-AppForgeProperty $installation 'uninstallPath' '');uninstallArgs=(Get-AppForgeProperty $installation 'uninstallArguments' '/qn /norestart')
            detectionType=(Get-AppForgeProperty $detection 'type' $(if($type -eq 'msi'){'msi'}else{'file'}))
            productCode=(Get-AppForgeProperty $detection 'productCode' $(if($type -eq 'msi'){'auto'}else{''}))
            detectionPath=(Get-AppForgeProperty $detection 'path' '');detectionValue=(Get-AppForgeProperty $detection 'valueName' '')
            trustedPublishers=(Get-AppForgeProperty $Entry 'trustedPublishers' @());downloadHosts=((Get-AppForgeProperty $Entry 'allowedDownloadHosts' @()) -join ',')
        }
        $method=[string](Get-AppForgeProperty $installation 'uninstallMethod' 'path')
        if($method -notin @('path','registry','registered')){throw 'Uninstall method must be path, registry or registered product.'}
        if((Get-AppForgeProperty $detection 'type' '') -eq 'registered'){
            if($method -ne 'registered'){throw 'Registered detection requires the registered product uninstall strategy.'}
            $raw.detectionType='registry'
            $raw.detectionPath=if((Get-AppForgeProperty $Entry 'context' 'system') -eq 'user'){'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'}else{'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'}
            $raw.detectionValue='DisplayVersion'
            $identityKeys=Get-AppForgeProperty $detection 'keyNames' @()
            $raw|Add-Member registeredIdentity ([pscustomobject]@{keyNames=@($identityKeys);displayName=[string](Get-AppForgeProperty $detection 'displayName' '');publisher=[string](Get-AppForgeProperty $detection 'publisher' '');versionValue=[string](Get-AppForgeProperty $detection 'valueName' 'DisplayVersion')}) -Force
            $raw|Add-Member registeredIdentitySource ([string](Get-AppForgeProperty $detection 'identitySource' 'fixed')) -Force
            $raw|Add-Member registeredUninstallMode ([string](Get-AppForgeProperty $installation 'uninstallArgumentsMode' 'family')) -Force
            $raw.uninstallPath=if((Get-AppForgeProperty $Entry 'context' 'system') -eq 'user'){'%LOCALAPPDATA%\Registry-resolved-uninstaller.exe'}else{'%ProgramFiles%\Registry-resolved-uninstaller.exe'}
        }elseif($method -eq 'registered'){throw 'Registered uninstall requires registered vendor detection.'}
        $raw|Add-Member installerFamily ([string](Get-AppForgeProperty $installation 'family' '')) -Force
        $raw|Add-Member installerSettingsMode ([string](Get-AppForgeProperty $installation 'argumentsMode' 'fixed')) -Force
        if($method -eq 'registry'){
            $raw|Add-Member registryDisplayName ([string](Get-AppForgeProperty $detection 'displayNamePattern' '')) -Force
            if(-not $raw.registryDisplayName){throw 'Registry uninstall requires an anchored installed-product name pattern.'}
            $raw|Add-Member registryUninstallArgs $raw.uninstallArgs -Force
            # The registry template resolves the actual vendor uninstaller.
            # This path satisfies legacy schema validation and is never executed.
            $raw.uninstallPath='%ProgramFiles%\Registry-resolved-uninstaller.exe'
            if((Get-AppForgeProperty $Entry 'context' 'system') -eq 'user'){$raw.uninstallPath='%LOCALAPPDATA%\Registry-resolved-uninstaller.exe'}
        }
    }
    $raw.id=$Entry.id
    foreach($pair in @(@('name','name'),@('vendor','publisher'),@('description','description'))){
        $value=[string](Get-AppForgeProperty $Entry $pair[1] '')
        if($value){$raw|Add-Member $pair[0] $value -Force}
    }
    $source=Get-AppForgeProperty $Entry 'source' $null
    if($source){
        # Source-only conversion is also used for explicit alternate providers.
        $raw=Set-UpdateSourceFields $raw $source
    }
    $fallbacks=Get-AppForgeProperty $Entry 'fallbackSources' @()
    $fallbacks=@($fallbacks)
    if($fallbacks.Count -gt 3){throw 'Maximum three alternate update sources.'}
    if($fallbacks.Count){
        $raw|Add-Member fallbackSources @(foreach($alternate in $fallbacks){Set-UpdateSourceFields ([pscustomobject]@{}) $alternate}) -Force
    }
    if(-not $profileId -and -not $source){throw ($Entry.id+': specify a profile or update source.')}
    foreach($field in @('packaging','cleanup','intuneRetention','assignmentSettings','updateOnly','deferIfRunning','userExperience','architecture','minimumOS','dependencies','iconPath','restartBehavior','signaturePolicy')){if($null -ne $Entry.PSObject.Properties[$field]){$raw|Add-Member $field $Entry.$field -Force}}
    Assert-AppForgeNativeDeployment $Entry
    $raw|Add-Member detectionOutput ([string](Get-AppForgeProperty $Entry 'detectionOutput' 'script')) -Force
    $raw|Add-Member selected $true -Force
    $raw|Add-Member suspended $false -Force
    $raw|Add-Member updatePolicy 'prepare' -Force
    $raw|Add-Member pilotGroupId '' -Force
    $raw|Add-Member supersededAppId ([string](Get-AppForgeProperty $Entry 'intuneAppId' '')) -Force
    $raw|Add-Member uninstallPrevious ((Get-AppForgeProperty $Entry 'uninstallPrevious' $false) -eq $true) -Force
    $raw|Add-Member runAsAccount ([string](Get-AppForgeProperty $Entry 'context' (Get-AFRunAsAccount $raw))) -Force
    $groups=Get-AppForgeProperty $Entry 'groups' @()
    $targets=@(foreach($group in $groups){[pscustomobject]@{groupId=[string]$group.id;intent=[string](Get-AppForgeProperty $group 'intent' 'required');exclude=((Get-AppForgeProperty $group 'exclude' $false) -eq $true)}})
    $raw|Add-Member assignments $targets -Force
    $normalized=Convert-AFApp $raw
    if(-not (Get-AFAppSetupState $normalized).readyToPrepare){throw ($Entry.id+': '+(Get-AFAppSetupState $normalized).summary)}
    return $normalized
}
function Set-UpdateSourceFields($raw,$source) {
        $raw|Add-Member itemsPath '' -Force
        $raw|Add-Member sourceSelection $null -Force
        if((Get-AppForgeProperty $source 'type' '') -eq 'evergreen'){
            $source=$source|ConvertTo-Json -Depth 20|ConvertFrom-Json
            $source.type='json'
        }
        $raw|Add-Member sourceType ([string](Get-AppForgeProperty $source 'type' 'json')) -Force
        switch($raw.sourceType){
            'winget' {
                $raw|Add-Member packageId ([string](Get-AppForgeProperty $source 'id' '')) -Force
                $raw|Add-Member versionDiscovery ([string](Get-AppForgeProperty $source 'versionDiscovery' 'microsoftIndex')) -Force
                $raw|Add-Member installerLocale ([string](Get-AppForgeProperty $source 'installerLocale' '')) -Force
            }
            'github' {
                $url=[uri](Get-AppForgeProperty $source 'url' '')
                if($url.Scheme -ne 'https' -or $url.Host -ne 'github.com' -or $url.UserInfo -or $url.Port -ne 443 -or $url.Query -or $url.Fragment -or $url.AbsolutePath.Trim('/').Split('/').Count -ne 2){throw 'GitHub source URL must be https://github.com/owner/repository.'}
                $raw|Add-Member repository $url.AbsolutePath.Trim('/') -Force
                $raw|Add-Member assetPattern ([string](Get-AppForgeProperty $source 'assetPattern' '*.msi')) -Force
                $raw|Add-Member versionPattern ([string](Get-AppForgeProperty $source 'versionPattern' '')) -Force
            }
            'json' {
                $raw|Add-Member sourceURL ([string](Get-AppForgeProperty $source 'url' '')) -Force
                foreach($pair in @(@('versionPath','versionField','version'),@('urlPath','urlField','url'),@('hashPath','hashField','sha256'))){$raw|Add-Member $pair[0] ([string](Get-AppForgeProperty $source $pair[1] $pair[2])) -Force}
                # A template replaces the matching JSON field (URL or hash).
                foreach($pair in @(@('downloadTemplate','urlPath'),@('checksumTemplate','hashPath'))){$value=[string](Get-AppForgeProperty $source $pair[0] '');if($value){$raw|Add-Member $pair[0] $value -Force;$raw|Add-Member $pair[1] '' -Force}}
                $raw|Add-Member itemsPath ([string](Get-AppForgeProperty $source 'itemsPath' '')) -Force
                $raw|Add-Member sourceSelection (Get-AppForgeProperty $source 'select' $null) -Force
            }
            'local' {$raw|Add-Member localSourceFolder ([string](Get-AppForgeProperty $source 'folder' '')) -Force;$raw|Add-Member localSourceManifest ([string](Get-AppForgeProperty $source 'manifest' 'latest.json')) -Force}
            default {throw 'Update sources supported here: winget, github, json, evergreen, local. A fixed download URL without version metadata cannot discover updates.'}
        }
        return $raw
}
function Set-UpdateEngineConfiguration($Document,[switch]$SkipConnectionValidation) {
    $current=Get-AFConfig
    $connection=$Document.connection
    if(-not $SkipConnectionValidation){
    foreach($field in @('tenantId','clientId')){
        if($connection.$field -notmatch '^[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}$'){throw ('Set connection.'+$field+' to your Entra GUID.')}
    }
    if($current.connection.tenantId -and $current.connection.tenantId -ine $connection.tenantId){throw 'Tenant changed. Use a separate StateDirectory for each tenant.'}
    $method=Get-AFAuthenticationMethod $connection
    if($method -eq 'certificate' -and $connection.certificateThumbprint -notmatch '^[a-fA-F0-9]{40}$'){throw 'Set connection.certificateThumbprint, or select secret authentication.'}
    $current.connection=$connection
    }
    $apps=@(foreach($entry in $Document.apps){if((Get-AppForgeProperty $entry 'enabled' $false) -eq $true){Convert-UpdateApplication $entry}})
    $current.apps=$apps
    # Keep baseline identities of paused dependencies without enabling packaging.
    $current|Add-Member dependencyApplications @(foreach($entry in $Document.apps){
        [pscustomobject]@{id=$entry.id;name=(Get-AppForgeProperty $entry 'name' '');publisher=(Get-AppForgeProperty $entry 'publisher' '');context=(Get-AppForgeProperty $entry 'context' 'system');intuneAppId=(Get-AppForgeProperty $entry 'intuneAppId' '');enabled=[bool](Get-AppForgeProperty $entry 'enabled' $false);autoPublish=[bool](Get-AppForgeProperty $entry 'autoPublish' $false)}
    }) -Force
    $null=Save-AFConfig $current $current.revision
    return ,$apps
}
function Get-UpdateIntuneBaseline($App) {
    Assert-AFNoUnresolvedDependencyUpdates $App.id
    $tenant=(Get-AFConfig).connection.tenantId
    $attempts=Get-AFRows 'SELECT p.*,r.version FROM publications p JOIN releases r ON r.id=p.release_id WHERE r.app_id=@app AND p.tenant_id=@tenant ORDER BY p.started_at DESC' @{app=$App.id;tenant=$tenant}
    Assert-AFNoUnresolvedRollback $App.id
    # After rollback, the active version can be older than the most recent attempt.
    $active=@($attempts|Where-Object {$_['phase'] -eq 'published-pilot'})
    $unresolved=@($attempts|Where-Object {$_['phase'] -notin @('published-pilot','pilot-removed','deleted-in-intune')})
    if(($attempts.Count -and -not $active.Count -and -not @($attempts|Where-Object {$_['phase'] -eq 'deleted-in-intune'}).Count) -or $unresolved.Count){throw 'An earlier publication is unresolved or its assignments were removed. Reconcile it before another update.'}
    # Older versions whose groups moved never block; the latest one blocks unless a completed rollback removed them.
    if($attempts.Count -and $attempts[0]['phase'] -eq 'pilot-removed' -and -not (Get-AFRows "SELECT id FROM rollback_plans WHERE app_id=@app AND tenant_id=@tenant AND current_release=@release AND state='completed'" @{app=$App.id;tenant=$tenant;release=[string]$attempts[0]['release_id']}).Count){throw 'An earlier publication is unresolved or its assignments were removed. Reconcile it before another update.'}
    # A tracked app deleted in Intune (confirmed 404) is closed locally; the next publication creates a new app.
    $remote=$null;$deleted=@{}
    while($active.Count){
        $remote=Get-AFIntuneAppOrNull ([string]$active[0]['app_id'])
        if($remote){break}
        $gone=[string]$active[0]['app_id'];$deleted[$gone]=$true
        foreach($row in @($attempts|Where-Object {[string]$_['app_id'] -ieq $gone -and $_['phase'] -eq 'published-pilot'})){Set-AFPublication ([string]$row['id']) 'deleted-in-intune' 'Intune application deleted outside Intune App Automation (Graph 404). No remote change.';$row['phase']='deleted-in-intune'}
        Write-AFAudit 'intune-app-deleted' $App.id ('Tracked Intune application '+$gone+' was deleted in Intune. The next publication creates a new application.')
        $active=@($attempts|Where-Object {$_['phase'] -eq 'published-pilot'})
    }
    $id=if($active.Count){[string]$active[0]['app_id']}elseif(-not $deleted.ContainsKey([string]$App.supersededAppId)){[string]$App.supersededAppId}else{''}
    if(-not $id){
        # Never guess which existing application should be superseded.
        $duplicates=@((Get-AFIntuneApps)|Where-Object { $_.displayName -ieq $App.name -or ([string]$_.displayName).StartsWith($App.name+' ',[StringComparison]::OrdinalIgnoreCase) })
        if($duplicates.Count){throw 'An application with this name already exists. Set intuneAppId to its exact Win32 app ID.'}
        return @{version='0.0.0';appId='';newApplication=$true}
    }
    if(-not $remote -or $remote.id -ine $id){$remote=Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/'+$id)}
    if((Get-AppForgeProperty $remote '@odata.type' '') -cne '#microsoft.graph.win32LobApp' -or $remote.id -ine $id){throw 'Configured Intune app is not a confirmed Win32 application.'}
    if([string]$remote.publisher -ine [string]$App.vendor){throw 'Intune publisher does not match this profile. Check intuneAppId and publisher.'}
    if([string]$remote.displayName -ine [string]$App.name -and [string]$remote.displayName -ine ($App.name+' '+$remote.displayVersion)){throw 'Intune application name does not match this profile. Check intuneAppId or set name to the existing Intune name.'}
    if((Get-AppForgeProperty $remote.installExperience 'runAsAccount' '') -cne (Get-AFRunAsAccount $App)){throw 'Intune installation context differs from this profile.'}
    if($active.Count -and [string](Get-AppForgeProperty $remote 'notes' '') -cne [string]$active[0]['marker']){throw 'Tracked Intune application ownership changed. Review before updating.'}
    $version=[string]$remote.displayVersion
    $null=Convert-AppForgeVersion $version
    return @{version=$version;appId=$id;newApplication=$false}
}
function Invoke-UpdateReadOperation([ValidateSet('Connection','Groups','Apps')][string]$Mode){
    $connection=Connect-AFIntune
    $data=@()
    if($Mode -eq 'Groups'){$data=Get-AFIntuneGroups}
    elseif($Mode -eq 'Apps'){$data=Get-AFIntuneApps}
    else{$null=Invoke-AppForgeGraph GET '/beta/deviceAppManagement/mobileApps?$top=1'}
    return @{at=[DateTime]::UtcNow.ToString('o');mode=$Mode;results=@();data=$data;connection=$connection}
}
function Invoke-SimpleUpdateCycle($Document,[ValidateSet('Check','Prepare','Publish','Reconcile')][string]$Mode='Check',[switch]$SourceOnly) {
    if($SourceOnly -and $Mode -ne 'Check'){throw 'SourceOnly is supported only with Check mode.'}
    $results=[Collections.Generic.List[object]]::new()
    foreach($app in (Get-AFTrackedUpdateOrder (Get-AFConfig).apps)){
        $entry=@($Document.apps|Where-Object id -CEQ $app.id)[0]
        $baseline=$null;$version='';$release=$null;$published=$null;$dependenciesUpdated=0;$resultCount=$results.Count
        $reportWarnings=[Collections.Generic.List[object]]::new()
        try{
            if($Mode -eq 'Reconcile'){
                $dependencyReconciled=Confirm-AFTrackedDependencyUpdates $app.id
                $tenant=(Get-AFConfig).connection.tenantId
                $rows=Get-AFRows "SELECT p.release_id FROM publications p JOIN releases r ON r.id=p.release_id WHERE r.app_id=@app AND p.tenant_id=@tenant AND p.phase NOT IN ('published-pilot','pilot-removed','deleted-in-intune')" @{app=$app.id;tenant=$tenant}
                foreach($row in $rows){$null=Confirm-AFPublication $row['release_id']}
                $results.Add([pscustomobject]@{app=$app.name;status='Reconciled';intuneVersion='';sourceVersion='';detail=('Confirmed publication through Graph reads; no remote write. Dependency changes confirmed: '+$dependencyReconciled)});continue
            }
            $baseline=if($SourceOnly){@{version='';appId=''}}else{Get-UpdateIntuneBaseline $app}
            if($Mode -in @('Prepare','Publish') -and $baseline.appId -and $app.supersededAppId -ine $baseline.appId){
                # Each update supersedes the latest confirmed object, not the
                # initial imported app forever. Store this before packaging.
                $config=Get-AFConfig
                foreach($configuredApp in $config.apps){if($configuredApp.id -ceq $app.id){$configuredApp.supersededAppId=$baseline.appId}}
                $null=Save-AFConfig $config $config.revision
                $app=Get-AFApp $app.id
            }
            if($Mode -in @('Prepare','Publish')){
                $deferred=Get-AFUpdateDeferral $app
                if($deferred){
                    $results.Add([pscustomobject]@{app=$app.name;status='Deferred';intuneVersion=$(if($baseline.newApplication){''}else{$baseline.version});sourceVersion='';detail=([string]$deferred['next_action']+' Retry after '+$deferred['next_attempt_at'])})
                    continue
                }
            }
            $observation=Invoke-AFPrepare $app.id -DiscoverOnly
            $version=[string]$observation.version
            if($SourceOnly){$status='Source checked';$detail='Intune comparison skipped.'}
            elseif((Convert-AppForgeVersion $version) -le (Convert-AppForgeVersion $baseline.version)){$status='Up to date';$detail='No download, package or publication needed.'}
            elseif($Mode -eq 'Check'){$status='Update available';$detail='Run Prepare or Publish to download and package.'}
            else{
                $release=Invoke-AFPrepare $app.id
                if((Convert-AppForgeVersion $release.version) -le (Convert-AppForgeVersion $baseline.version)){throw 'Source changed during preparation. No publication performed.'}
                if($Mode -eq 'Publish' -and (Get-AppForgeProperty $entry 'autoPublish' $false) -eq $true){
                    if(-not @((Get-AFAssignments $app)|Where-Object {-not $_.exclude}).Count){throw 'Choose at least one included group before publication.'}
                    foreach($dependency in (Convert-AFDependencyReferences (Get-AppForgeProperty $app 'dependencies' @()) $app.id)){
                        $child=[string](Get-AppForgeProperty $dependency 'appId' '')
                        if($child -and @($results|Where-Object {$_.appId -ieq $child -and $_.status -in @('Error','Deferred')}).Count){throw ('Dependency '+$child+' did not complete this update cycle.')}
                    }
                    $null=Approve-AFRelease $release.id 'Explicit Publish mode and autoPublish=true in operator-controlled apps.json.'
                    $published=Invoke-AFPublish $release.id
                    $status='Published';$detail='New Win32 version '+$published.appId+' assigned to configured groups.'
                    if($published.previousAssignmentsRemoved){$detail+=' Groups removed from the previous version.'}elseif($published.previousAssignmentsError){$detail+=' Previous version keeps its groups: '+$published.previousAssignmentsError}
                    if($published.previousAssignmentsError){$reportWarnings.Add(@{code='reconciliation';detail=('Previous version keeps its groups: '+$published.previousAssignmentsError)})}
                    if($published.dependenciesUpdated){$dependenciesUpdated=[int]$published.dependenciesUpdated;$detail+=' Updated '+$published.dependenciesUpdated+' dependent applications.'}
                    if($published.dependenciesUpdateError){$detail+=' Dependency follow-up required: '+$published.dependenciesUpdateError;$reportWarnings.Add(@{code='dependency';detail=('Dependency follow-up required: '+$published.dependenciesUpdateError)})}
                    try{$cleanup=Invoke-AFConfiguredCleanup $app;if($cleanup.removed){$detail+=' Cleaned '+$cleanup.removed+' old local caches.'}}catch{$detail+=' Local cleanup deferred: '+$_.Exception.Message;$reportWarnings.Add(@{code='operation';detail=('Local cleanup deferred: '+$_.Exception.Message)})}
                    try{$retention=Invoke-AFConfiguredIntuneRetention $app;if($retention.removed -or $retention.protected){$detail+=' Intune retention: '+$retention.removed+' removed, '+$retention.protected+' protected.'}}catch{$detail+=' Intune cleanup deferred: '+$_.Exception.Message;$reportWarnings.Add(@{code='reconciliation';detail=('Intune cleanup deferred: '+$_.Exception.Message)})}
                }else{$status='Prepared';$detail='Verified package '+$release.id+'. Publication requires Publish mode AND autoPublish=true.'}
            }
            if($Mode -eq 'Publish' -and $status -ne 'Published' -and (Get-AppForgeProperty $entry 'autoPublish' $false)){
                $followed=Sync-AFTrackedDependents $app.id
                if($followed.updated){$dependenciesUpdated+=[int]$followed.updated;$detail+=' Updated '+$followed.updated+' dependent applications.'}
            }
            if($Mode -in @('Prepare','Publish')){Clear-AFUpdateFailure $app.id}
            $results.Add([pscustomobject]@{app=$app.name;status=$status;intuneVersion=$(if($baseline.newApplication){''}else{$baseline.version});sourceVersion=$version;detail=$detail})
        }catch{
            $message=$_.Exception.Message
            $null=Set-AFUpdateFailure $app $message
            $results.Add([pscustomobject]@{app=$app.name;status='Error';intuneVersion=$(if($baseline -and -not $baseline.newApplication){$baseline.version}else{''});sourceVersion=$version;detail=$message})
        }finally{
            if($results.Count -gt $resultCount){
                $row=$results[$results.Count-1]
                $row|Add-Member appId $app.id -Force
                $groupSnapshot=@()
                try{$groupSnapshot=Get-UpdateReportGroups $entry (Get-UpdateReportProperty $app 'assignments' $null)}catch{$reportWarnings.Add(@{code='operation';detail='Group settings could not be captured for reporting. Review the application configuration in Activity.'})}
                $row|Add-Member groups $groupSnapshot -Force
                $row|Add-Member dependenciesUpdated $dependenciesUpdated -Force
                $row|Add-Member warnings @($reportWarnings.ToArray()) -Force
                $row|Add-Member publicationAppId ([string](Get-UpdateReportProperty $published 'appId' '')) -Force
                $row|Add-Member releaseId ([string](Get-UpdateReportProperty $release 'id' '')) -Force
            }
        }
    }
    return ,@($results.ToArray())
}

function Get-UpdateTeamsWebhook($Document) {
    $url=[string](Get-AppForgeProperty (Get-AppForgeProperty $Document 'reporting' $null) 'teamsWebhookUrl' '')
    if(-not $url){return $null}
    $uri=$null
    # The URL carries its own signature: accept only Microsoft webhook hosts so a typo never sends results elsewhere.
    if(-not [Uri]::TryCreate($url,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Host -notmatch '\.(logic\.azure\.com|powerplatform\.com|webhook\.office\.com)$'){throw 'reporting.teamsWebhookUrl must be an https Teams Workflows webhook (logic.azure.com, powerplatform.com or webhook.office.com).'}
    return $uri
}
function New-UpdateTeamsMessage($Report,[string]$Failure) {
    $results=@(Get-AppForgeProperty $Report 'results' @()|ForEach-Object {$_})
    $counts=@($results|Group-Object status|Sort-Object Name|ForEach-Object {$_.Name+': '+$_.Count}) -join ' | '
    $rows=@($results|Where-Object {$_.status -notin @('Up to date','Source checked')}|Select-Object -First 30|ForEach-Object {
        @{type='TextBlock';wrap=$true;spacing='Small';text=('**'+$_.app+'** - '+$_.status+$(if($_.sourceVersion){' '+$_.sourceVersion}else{''})+$(if($_.status -eq 'Error'){': '+$_.detail}else{''}))}
    })
    $title='Intune App Automation - '+[string](Get-AppForgeProperty $Report 'mode' '')+$(if($Failure -or @($results|Where-Object status -EQ 'Error').Count){' - attention needed'}else{''})
    $body=@(@{type='TextBlock';size='Medium';weight='Bolder';wrap=$true;text=$title},@{type='TextBlock';wrap=$true;isSubtle=$true;text=$(if($counts){$counts}else{'No application processed.'})})
    if($Failure){$body+=@{type='TextBlock';wrap=$true;color='Attention';text=('Run failed: '+$Failure)}}
    $body+=$rows
    return @{type='message';attachments=@(@{contentType='application/vnd.microsoft.card.adaptive';content=@{'$schema'='http://adaptivecards.io/schemas/adaptive-card.json';type='AdaptiveCard';version='1.4';body=$body}})}
}
function Send-UpdateTeamsReport($Document,$Report,[string]$Failure) {
    $uri=Get-UpdateTeamsWebhook $Document
    if(-not $uri){return}
    $results=@(Get-AppForgeProperty $Report 'results' @()|ForEach-Object {$_})
    # Quiet runs (everything up to date) send nothing, so the channel only shows changes and failures.
    if(-not $Failure -and -not @($results|Where-Object {$_.status -notin @('Up to date','Source checked')}).Count){return}
    $json=(New-UpdateTeamsMessage $Report $Failure)|ConvertTo-Json -Depth 12 -Compress
    $null=Invoke-RestMethod -Method Post -Uri $uri -Body ([Text.Encoding]::UTF8.GetBytes($json)) -ContentType 'application/json; charset=utf-8' -MaximumRedirection 0 -TimeoutSec 30 -UseBasicParsing
}
