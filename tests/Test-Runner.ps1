# Offline orchestration tests with real JSON/configuration/SQLite state.
# Only source/package/Graph transports are replaced by inert fixtures.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$engine=Join-Path $root 'engine'
. (Join-Path $engine 'lib\Core.ps1')
. (Join-Path $engine 'lib\Packaging.ps1')
. (Join-Path $engine 'lib\Intune.ps1')
. (Join-Path $engine 'lib\Catalogue.ps1')
. (Join-Path $root 'lib\Reporting.ps1')
. (Join-Path $root 'lib\Reporting.Mail.ps1')
. (Join-Path $root 'lib\Runner.ps1')
$data=Join-Path $env:TEMP ('IAA-ScriptTest-'+[guid]::NewGuid().ToString('N').Substring(0,8))
Initialize-AF $engine $data
$checks=0
function Check($condition,$name){if(-not $condition){throw ('FAIL: '+$name)};$script:checks++;Write-Output ('PASS: '+$name)}
function Blocked($action,$name){$blocked=$false;try{& $action|Out-Null}catch{$blocked=$true};Check $blocked $name}
$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json
$document.connection=[pscustomobject]@{tenantId='11111111-2222-3333-4444-555555555555';clientId='22222222-3333-4444-5555-666666666666';authenticationMethod='certificate';certificateThumbprint=('a'*40)}
$document.apps=@($document.apps[0]);$document.apps[0].enabled=$true
$document.apps[0].groups=@([pscustomobject]@{id='33333333-4444-5555-6666-777777777777';intent='required'})
$document.apps[0].intuneAppId='44444444-5555-6666-7777-888888888888'
$null=Set-UpdateEngineConfiguration $document
Check ((Get-AFConfig).apps.Count -eq 1 -and -not (Get-AFApp 'notepad-plus-plus').PSObject.Properties['usePsadt']) 'Only the explicitly enabled app is configured; no PSADT'
Check ((Get-AFAssignments (Get-AFApp 'notepad-plus-plus'))[0].intent -ceq 'required') 'Groups and deployment intent come from JSON'
$custom=Get-Content (Join-Path $root 'examples\custom-msi.json') -Raw|ConvertFrom-Json
$custom.groups=@()
$recipe=Convert-UpdateApplication $custom
Check ($recipe.sourceURL -ceq $custom.source.url -and $recipe.productCode -ceq 'auto' -and $recipe.installArgs -ceq '/qn /norestart') 'Custom URL feed creates a valid MSI configuration without script edits'
$github=Get-Content (Join-Path $root 'examples\github-notepad.json') -Raw|ConvertFrom-Json
Check ((Convert-UpdateApplication $github).repository -ceq 'notepad-plus-plus/notepad-plus-plus') 'Official GitHub repository URL maps to release discovery'
$invalid=$github|ConvertTo-Json -Depth 20|ConvertFrom-Json;$invalid.source.url='https://user:password@github.com/vendor/app'
Blocked {Convert-UpdateApplication $invalid} 'Embedded credentials in source URL rejected'
$script:remoteVersion='1.0.0';$script:sourceVersion='2.0.0';$script:prepared=0;$script:published=0;$script:approved=0;$script:requests=0;$script:sourceFails=$false
$script:remoteId=$document.apps[0].intuneAppId;$script:marker=''
function Get-AFIntuneApps {return ,@()}
function Invoke-AppForgeGraph($Method,$Path,$Body){
 if($Method -ne 'GET'){throw 'Unexpected real mutation in orchestration test'}
 $script:requests++
 return [pscustomobject]@{'@odata.type'='#microsoft.graph.win32LobApp';id=$script:remoteId;displayName='Notepad++';displayVersion=$script:remoteVersion;publisher='Notepad++';installExperience=@{runAsAccount='system'};notes=$script:marker}
}
function Invoke-AFPrepare($AppId,[switch]$DiscoverOnly){
 if($script:sourceFails){throw 'Download failed (curl 28)'}
 if($DiscoverOnly){return @{version=$script:sourceVersion}}
 $script:prepared++;return @{id='fixture-release';version=$script:sourceVersion}
}
function Approve-AFRelease($ReleaseId,$Reason){$script:approved++;return 'fixture-approval'}
function Invoke-AFPublish($ReleaseId){$script:published++;return @{appId='55555555-6666-7777-8888-999999999999'}}
$result=Invoke-SimpleUpdateCycle $document Check
Check ($result[0].appId -ceq $document.apps[0].id) 'Result carries the stable configuration ID for per-app history'
Check ($result[0].status -ceq 'Update available' -and $script:prepared -eq 0 -and $script:published -eq 0) 'Check reads actual Intune version and source without downloading or publishing'
$script:remoteVersion='2.0.0';$result=Invoke-SimpleUpdateCycle $document Publish
Check ($result[0].status -ceq 'Up to date' -and $script:prepared -eq 0) 'Same version does not package or publish'
$script:remoteVersion='3.0.0';$result=Invoke-SimpleUpdateCycle $document Publish
Check ($result[0].status -ceq 'Up to date' -and $script:published -eq 0) 'Older source never downgrades Intune'
$script:remoteVersion='1.0.0';$result=Invoke-SimpleUpdateCycle $document Prepare
Check ($result[0].status -ceq 'Prepared' -and $script:prepared -eq 1 -and $script:published -eq 0 -and $script:approved -eq 0) 'Prepare packages a newer version without authorizing or writing to Intune'
$result=Invoke-SimpleUpdateCycle $document Publish
Check ($result[0].status -ceq 'Prepared' -and $script:published -eq 0) 'Publish mode alone cannot override autoPublish=false'
$script:retentionCalls=0;$script:retentionFail=$false
function Invoke-AFConfiguredIntuneRetention($App){
 if(-not (Get-AppForgeProperty (Get-AppForgeProperty $App 'intuneRetention' $null) 'enabled' $false)){return @{removed=0;protected=0}}
 $script:retentionCalls++;if($script:retentionFail){throw 'Fixture retention uncertainty'};return @{removed=1;protected=2}
}
$document.apps[0]|Add-Member intuneRetention @{enabled=$true;keepVersions=4} -Force
$null=Set-UpdateEngineConfiguration $document
$document.apps[0].autoPublish=$true;$result=Invoke-SimpleUpdateCycle $document Publish
Check ($script:retentionCalls -eq 1 -and $result[0].detail.Contains('Intune retention: 1 removed, 2 protected') -and (Get-AFApp 'notepad-plus-plus').intuneRetention.keepVersions -eq 4) 'Successful publication runs opt-in retention with saved policy and reports protected versions'
Check ($result[0].status -ceq 'Published' -and $script:published -eq 1 -and $script:approved -eq 1) 'Publish requires both explicit mode and per-app authorization'
$before=$script:requests;$result=Invoke-SimpleUpdateCycle $document Check -SourceOnly
Check ($result[0].status -ceq 'Source checked' -and $script:requests -eq $before) 'SourceOnly check never queries Intune'
Blocked {Invoke-SimpleUpdateCycle $document Publish -SourceOnly} 'SourceOnly cannot be combined with a write mode'
$script:sourceFails=$true;$result=Invoke-SimpleUpdateCycle $document Publish
Check ($result[0].status -ceq 'Error') 'Source errors are returned per application'
$failure=Get-AFRows 'SELECT * FROM update_failures WHERE app_id=@app' @{app='notepad-plus-plus'}
Check ($failure.Count -eq 1 -and $failure[0]['next_attempt_at']) 'Transient failure stores a future retry time'
$script:sourceFails=$false;$result=Invoke-SimpleUpdateCycle $document Publish
Check ($result[0].status -ceq 'Deferred' -and $script:published -eq 1) 'Backoff defers the next cycle without rewriting or publishing'
$null=Invoke-AFDb 'DELETE FROM update_failures' @{}
$at=[DateTime]::UtcNow.ToString('o');$release='baseline-fixture';$newId='55555555-6666-7777-8888-999999999999';$script:marker='owned-fixture'
$null=Invoke-AFDb 'INSERT INTO releases(id,app_id,version,package_sha256,installer_sha256,detection_sha256,configuration_sha256,metadata_sha256,directory,metadata,created_at) VALUES(@id,@app,@version,@hash,@hash,@hash,@hash,@hash,@dir,@json,@at)' @{id=$release;app='notepad-plus-plus';version='1.0.0';hash=('a'*64);dir=$data;json='{}';at=$at}
$null=Invoke-AFDb 'INSERT INTO approvals(id,release_id,metadata_sha256,approved_by,approved_at,reason) VALUES(@id,@release,@hash,@actor,@at,@reason)' @{id='fixture-approval';release=$release;hash=('a'*64);actor='offline-test';at=$at;reason='Inert test fixture'}
$null=Invoke-AFDb "INSERT INTO publications(id,release_id,approval_id,tenant_id,marker,phase,app_id,pilot_group_id,intent,started_at,completed_at,message) VALUES(@id,@release,@approval,@tenant,@marker,'published-pilot',@app,'','required',@at,@at,'fixture')" @{id='publication-fixture';release=$release;approval='fixture-approval';tenant=$document.connection.tenantId;marker=$script:marker;app=$newId;at=$at}
$script:retentionFail=$true;$script:remoteId=$newId;$result=Invoke-SimpleUpdateCycle $document Publish
Check ($result[0].status -eq 'Published' -and $result[0].detail.Contains('Intune cleanup deferred')) 'Cleanup uncertainty does not misreport a confirmed publication as failed'
Check ((Get-AFApp 'notepad-plus-plus').supersededAppId -ceq $newId -and $result[0].status -ceq 'Published') 'Next update targets newest tracked Intune app instead of the initial imported ID'
$null=Invoke-AFDb "UPDATE publications SET phase='create-requested' WHERE id='publication-fixture'" @{}
$before=$script:published;$result=Invoke-SimpleUpdateCycle $document Publish
Check ($result[0].status -ceq 'Error' -and $script:published -eq $before) 'Uncertain publication blocks repeat mutation'
$changed=$document|ConvertTo-Json -Depth 20|ConvertFrom-Json;$changed.connection.tenantId='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
Blocked {Set-UpdateEngineConfiguration $changed} 'Tenant switch cannot reuse another tenant state directory'
$labelDoc=[pscustomobject]@{apps=@([pscustomobject]@{id='a';groups=@([pscustomobject]@{id='g-1';displayName='Pilot devices'})})}
Check ((Get-UpdateReportGroupName ([pscustomobject]@{id='g-1';name='g-1'}) $labelDoc) -ceq 'Pilot devices') 'Reporting shows the saved group name when an older report kept only the ID'
foreach($path in @((Join-Path $root 'Update-IntuneApps.ps1'),(Join-Path $root 'lib\Runner.ps1'))){
 $tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
 Check ($errors.Count -eq 0) ('PowerShell syntax: '+[IO.Path]::GetFileName($path))
}
Write-Output ('Checks: '+$checks+'. Offline fixtures only; no real Graph call or installer execution.')
