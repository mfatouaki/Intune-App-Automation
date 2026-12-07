[CmdletBinding()]
param()
$ErrorActionPreference='Stop';Set-StrictMode -Version 2
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
. (Join-Path $root 'lib\Runner.ps1')
$data=Join-Path $env:TEMP ('IAA-Retention-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$script:checks=0
function Check($Condition,$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++;Write-Output ('PASS: '+$Name)}
function Blocked([scriptblock]$Action,$Name){$failed=$false;try{& $Action|Out-Null}catch{$failed=$true};Check $failed $Name}
function Invoke-WebRequest {throw 'No network allowed'}
function Invoke-AppForgePublicDownload {throw 'No download allowed'}
$tenant='11111111-2222-3333-4444-555555555555';$group='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
function Assert-AFGraphContext {return @{TenantId=$tenant}}
$script:objects=@{};$script:edges=@{};$script:assign=@{};$script:writes=0;$script:reads=0;$script:failReadback=$false;$script:failedDelete=$false
function Get-AFGraphCollection($Path){
 $script:reads++
 if($Path -match '^/beta/deviceAppManagement/mobileApps\?'){return ,@($script:objects.Values|Sort-Object id)}
 if($Path -match '/mobileApps/([^/]+)/(relationships|assignments)$'){
  $key=$matches[1];if($matches[2] -eq 'relationships'){return ,@($script:edges[$key])};return ,@($script:assign[$key])
 }
 throw ('Unexpected fixture path '+$Path)
}
function Invoke-AppForgeGraph($Method,$Path,$Body=$null){
 if($Path -notmatch '/mobileApps/([^/]+)(?:/updateRelationships)?$'){throw 'Unexpected fixture mutation'};$key=$matches[1]
 if($Method -eq 'GET'){return $script:objects[$key]}
 $script:writes++
 if($Method -eq 'POST'){if(-not $script:failReadback){$script:edges[$key]=@($Body.relationships)};return @{}}
 if($Method -eq 'DELETE'){if($script:failedDelete){throw 'Fixture lost delete response'};$script:objects.Remove($key);$script:edges.Remove($key);$script:assign.Remove($key);return @{}}
 throw 'Unexpected Graph method'
}
$app=@{id='retention-fixture';runAsAccount='system';intuneRetention=@{enabled=$false;keepVersions=2}}
Check ((Invoke-AFConfiguredIntuneRetention $app).removed -eq 0 -and $script:reads -eq 0 -and $script:writes -eq 0) 'Disabled retention performs zero Graph reads or writes'
Blocked {Get-AFAppOptions @{intuneRetention=@{enabled='true';keepVersions=3}}} 'String flags rejected'
Blocked {Get-AFAppOptions @{intuneRetention=@{enabled=$true;keepVersions=0}}} 'Zero retained versions rejected'
$null=Get-AFAppOptions @{intuneRetention=@{enabled=$true;keepVersions=1}};Check $true 'One retained version is supported when explicitly chosen'
$instance=(Get-AFConfig).instanceId;$ids=@()
foreach($n in 1..5){
 $id=('00000000-0000-0000-0000-'+$n.ToString('000000000000'));$ids+=$id;$release=('r'+$n);$pub=('p'+$n);$approval=('a'+$n);$at=[DateTime]::UtcNow.AddDays($n-10).ToString('o');$hash='a'*64;$marker='IntuneAppAutomation/'+$instance+'/'+$release
 $null=Invoke-AFDb 'INSERT INTO releases(id,app_id,version,package_sha256,installer_sha256,detection_sha256,configuration_sha256,metadata_sha256,directory,metadata,created_at) VALUES(@id,@app,@version,@hash,@hash,@hash,@hash,@hash,@dir,''{}'',@at)' @{id=$release;app=$app.id;version=('1.0.'+$n);hash=$hash;dir=(Join-Path $data $release);at=$at}
 $null=Invoke-AFDb "INSERT INTO approvals(id,release_id,metadata_sha256,approved_by,approved_at,reason) VALUES(@id,@release,@hash,'test',@at,'fixture')" @{id=$approval;release=$release;hash=$hash;at=$at}
 $null=Invoke-AFDb "INSERT INTO publications(id,release_id,approval_id,tenant_id,marker,phase,app_id,pilot_group_id,intent,started_at,completed_at,message,superseded_app_id) VALUES(@id,@release,@approval,@tenant,@marker,'published-pilot',@remote,@group,'required',@at,@at,'fixture',@previous)" @{id=$pub;release=$release;approval=$approval;tenant=$tenant;marker=$marker;remote=$id;group=$group;at=$at;previous=$(if($n -gt 1){$ids[$n-2]}else{''})}
 $null=Invoke-AFDb "INSERT INTO publication_targets(publication_id,group_id,intent,exclude,assignment_id) VALUES(@pub,@group,'required',0,@assignment)" @{pub=$pub;group=$group;assignment=('assignment'+$n)}
 $script:objects[$id]=@{id=$id;notes=$marker;displayVersion=('1.0.'+$n);publishingState='published';'@odata.type'='#microsoft.graph.win32LobApp';installExperience=@{runAsAccount='system'}}
 $script:assign[$id]=@(@{id=('assignment'+$n);intent='required';target=@{'@odata.type'='#microsoft.graph.groupAssignmentTarget';groupId=$group}})
 $script:edges[$id]=@();if($n -gt 1){$script:edges[$id]=@(@{'@odata.type'='#microsoft.graph.mobileAppSupersedence';targetType='child';targetId=$ids[$n-2];supersedenceType='update'})}
}
$foreign='99999999-0000-0000-0000-000000000000'
$script:objects[$foreign]=@{id=$foreign;'@odata.type'='#microsoft.graph.win32LobApp'};$script:edges[$foreign]=@();$script:assign[$foreign]=@()
$app.intuneRetention.enabled=$true
$plan=Get-AFIntuneRetentionPlan $app
Check ($plan.candidates.Count -eq 3 -and $plan.updates.Count -eq 3 -and $script:writes -eq 0) 'Preview retains newest two and plans owned chain pruning without mutations'
$script:failReadback=$true
Blocked {Invoke-AFConfiguredIntuneRetention $app} 'Unconfirmed relationship update stops before any deletion'
Check ($script:objects.Count -eq 6) 'Failed supersedence readback preserves every Intune app'
$pending=(Get-AFRows "SELECT id FROM intune_retention_actions WHERE state='uncertain'" @{})[0]['id']
Blocked {Confirm-AFIntuneRetentionAction $pending} 'Reconciliation cannot clear an incomplete relationship change'
# Reset only the inert test journal to exercise independent scenarios.
$null=Invoke-AFDb 'DELETE FROM intune_retention_actions WHERE id=@id' @{id=$pending};$script:failReadback=$false
$script:edges[$foreign]=@(@{'@odata.type'='#microsoft.graph.mobileAppDependency';targetType='child';targetId=$ids[1];dependencyType='autoInstall'})
$plan=Get-AFIntuneRetentionPlan $app
Check ($plan.candidates.Count -eq 2 -and $plan.protected[0].id -eq $ids[1]) 'Dependency from another app protects referenced version'
$script:edges[$foreign][0]['@odata.type']='#microsoft.graph.mobileAppSupersedence';$script:edges[$foreign][0].Remove('dependencyType');$script:edges[$foreign][0].supersedenceType='update'
$plan=Get-AFIntuneRetentionPlan $app;Check ($plan.candidates.Count -eq 2) 'Foreign supersedence protects version and is never detached'
$script:edges[$foreign]=@();$script:objects[$ids[0]].notes='Other product'
$plan=Get-AFIntuneRetentionPlan $app;Check ($plan.candidates.Count -eq 2 -and @($plan.protected|Where-Object id -eq $ids[0]).Count -eq 1) 'Changed ownership marker protected'
$script:objects[$ids[0]].notes='IntuneAppAutomation/'+$instance+'/r1'
$script:assign[$ids[0]][0].intent='available';$plan=Get-AFIntuneRetentionPlan $app
Check (@($plan.protected|Where-Object id -eq $ids[0]).Count -eq 1) 'Manually changed assignment is protected'
$script:assign[$ids[0]][0].intent='required'
$script:assign[$ids[0]][0].target.deviceAndAppManagementAssignmentFilterId='custom-filter'
$plan=Get-AFIntuneRetentionPlan $app;Check (@($plan.protected|Where-Object id -eq $ids[0]).Count -eq 1) 'Assignment filter added outside the tool protects version'
$script:assign[$ids[0]][0].target.Remove('deviceAndAppManagementAssignmentFilterId')
$script:assign[$ids[0]][0].settings=@{notifications='showAll';installTimeSettings=@{deadlineDateTime='2027-01-01T00:00:00Z'}}
$plan=Get-AFIntuneRetentionPlan $app;Check (@($plan.protected|Where-Object id -eq $ids[0]).Count -eq 1) 'Custom installation deadline protects changed assignment'
$script:assign[$ids[0]][0].Remove('settings')
$null=Invoke-AFDb "UPDATE publications SET phase='assign-requested' WHERE id='p1'" @{}
Blocked {Get-AFIntuneRetentionPlan $app} 'Unresolved publication blocks cleanup without mutations'
$null=Invoke-AFDb "UPDATE publications SET phase='published-pilot' WHERE id='p1'" @{}
# Preserve an unrelated dependency while removing only the journalled supersedence edge.
$script:edges[$ids[3]]+=@{'@odata.type'='#microsoft.graph.mobileAppDependency';targetType='child';targetId=$foreign;dependencyType='detect'}
$result=Invoke-AFConfiguredIntuneRetention $app
Check ($result.removed -eq 3 -and $script:objects.ContainsKey($ids[4]) -and $script:objects.ContainsKey($ids[3]) -and $script:objects.ContainsKey($foreign)) 'Only eligible old owned versions removed; latest two and foreign app retained'
Check ($script:edges[$ids[3]].Count -eq 1 -and $script:edges[$ids[3]][0].targetId -eq $foreign -and $script:edges[$ids[4]].Count -eq 1) 'Dependency and retained supersedence survive chain pruning'
Check ((Get-AFRows 'SELECT * FROM intune_archives' @{}).Count -eq 3 -and (Get-AFRows 'SELECT * FROM publications' @{}).Count -eq 5 -and (Get-AFRows 'SELECT * FROM releases' @{}).Count -eq 5) 'Remote deletions journalled; immutable publication and release history retained'
$writes=$script:writes;Check ((Invoke-AFConfiguredIntuneRetention $app).removed -eq 0 -and $writes -eq $script:writes) 'Repeated retention is idempotent'
# Lost response leaves an uncertain journal and prevents automatic repeated deletion.
$app.intuneRetention.keepVersions=1;$script:failedDelete=$true
Blocked {Invoke-AFConfiguredIntuneRetention $app} 'Lost deletion response stops cleanup'
$writes=$script:writes
Blocked {Invoke-AFConfiguredIntuneRetention $app} 'Uncertain action blocks next automatic pass'
Check ($writes -eq $script:writes -and (Get-AFRows "SELECT * FROM intune_retention_actions WHERE state='uncertain'" @{}).Count -eq 1) 'No mutation repeated after uncertainty'
$pending=(Get-AFRows "SELECT * FROM intune_retention_actions WHERE state='uncertain'" @{})[0]['id']
Blocked {Confirm-AFIntuneRetentionAction $pending} 'Read-only reconciliation refuses remaining candidate'
$script:objects.Remove($ids[3]);$script:edges.Remove($ids[3]);$script:assign.Remove($ids[3]);$writes=$script:writes
Confirm-AFIntuneRetentionAction $pending
Check ($script:writes -eq $writes -and (Get-AFRows "SELECT * FROM intune_retention_actions WHERE state<>'completed'" @{}).Count -eq 0) 'Read-only reconciliation confirms externally completed deletion without retry'
Write-Output ('Passed '+$script:checks+' Intune retention checks. Graph is an in-memory fixture; zero network requests or live deletions.')
