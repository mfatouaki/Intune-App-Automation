[CmdletBinding()]
param([string]$DeliveryRoot='')
$ErrorActionPreference='Stop'
if(-not $DeliveryRoot){$DeliveryRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))}
$engine=Join-Path $DeliveryRoot 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model')){. (Join-Path $DeliveryRoot ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Profiles-'+[guid]::NewGuid().ToString('N').Substring(0,8));Initialize-AF $engine $data
$script:checks=0
function Check($Condition,$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++;Write-Output ('PASS: '+$Name)}
function Blocked([scriptblock]$Action,$Name){$failed=$false;try{& $Action|Out-Null}catch{$failed=$true};Check $failed $Name}
function Copy-Object($Object){return $Object|ConvertTo-Json -Depth 30|ConvertFrom-Json}
$entry=[pscustomobject]@{
    id='official-vendor-app';name='Official Vendor App';publisher='Vendor';enabled=$false;autoPublish=$false;context='system'
    source=@{type='json';url='https://vendor.example.com/releases.json';itemsPath='installers';select=@{Architecture='x64';Scope='machine';Channel='stable'};versionField='Version';urlField='URI';hashField='SHA256'}
    allowedDownloadHosts=@('vendor.example.com');trustedPublishers=@('Vendor Corporation')
    installation=@{type='msi';arguments='/qn /norestart';uninstallArguments='/qn /norestart'}
    detection=@{type='msi';productCode='auto'};groups=@();intuneAppId=''
}
$entry=Copy-Object $entry
$recipe=Convert-UpdateApplication $entry
Check ($recipe.itemsPath -eq 'installers' -and $recipe.sourceSelection.Architecture -ceq 'x64') 'Exact installer filters survive engine normalization'
$script:fixture=@{installers=@(
    @{Version='1.10.0';Architecture='x64';Scope='machine';Channel='stable';URI='https://vendor.example.com/app.msi';SHA256=('a'*64)},
    @{Version='1.10.0';Architecture='x86';Scope='machine';Channel='stable';URI='https://vendor.example.com/app-x86.msi';SHA256=('b'*64)},
    @{Version='2.0.0';Architecture='x64';Scope='user';Channel='beta';URI='https://vendor.example.com/beta.msi';SHA256=('c'*64)}
)}
$script:requests=0;$script:primaryFails=$false
function Read-AppForgePublicText($URL,$Hosts,$WorkDirectory){$script:requests++;if($script:primaryFails -and $URL -like '*releases.json'){throw 'HTTP 503'};return $script:fixture|ConvertTo-Json -Depth 20}
$source=Resolve-AppForgeSource $recipe $data
Check ($source.version -ceq '1.10.0' -and $source.sha256 -eq ('a'*64) -and $source.url -eq 'https://vendor.example.com/app.msi') 'JSON catalogue resolves the exact x64 machine stable installer with trusted hash'
$original=Copy-Object $script:fixture
$script:fixture.installers+=@($script:fixture.installers[0])
Blocked {Resolve-AppForgeSource $recipe $data} 'Ambiguous installers fail rather than selecting the first row'
$script:fixture=$original
$wrong=Copy-Object $recipe;$wrong.sourceSelection.Architecture='arm64'
Blocked {Resolve-AppForgeSource $wrong $data} 'Unavailable architecture fails explicitly'
$script:fixture.installers[0].SHA256='bad-hash'
Blocked {Resolve-AppForgeSource $recipe $data} 'Invalid upstream SHA256 blocks resolution'
$script:fixture=$original|ConvertTo-Json -Depth 20|ConvertFrom-Json
# Recreate after mutation: the original variable referenced the selected object.
$script:fixture.installers[0].SHA256=('a'*64)
$script:fixture.installers[0].URI='https://unapproved.example.com/app.msi'
Blocked {Resolve-AppForgeSource $recipe $data} 'Selected installer remains restricted to approved vendor hosts'
$script:fixture.installers[0].URI='https://vendor.example.com/app.msi'
$evergreen=Copy-Object $entry;$evergreen.source.type='evergreen';$evergreen.source.itemsPath=''
$evergreenRecipe=Convert-UpdateApplication $evergreen
$script:fixture=$script:fixture.installers
$source=Resolve-AppForgeSource $evergreenRecipe $data
Check ($source.version -eq '1.10.0') 'Evergreen-compatible root-array metadata uses the same verified resolver'
$alternate=Copy-Object $entry.source;$alternate.url='https://vendor.example.com/backup.json'
$entry|Add-Member fallbackSources @($alternate)
$recipe=Convert-UpdateApplication $entry
$script:fixture=@{installers=$script:fixture};$script:primaryFails=$true
$source=Resolve-AppForgeSource $recipe $data
Check ($source.provenance -like 'Approved alternate source*' -and $source.sha256 -eq ('a'*64)) 'HTTP 503 uses only an explicitly configured source with the same trust settings'
$script:primaryFails=$false;$script:fixture.installers[0].SHA256='invalid'
$before=$script:requests
Blocked {Resolve-AppForgeSource $recipe $data} 'Trust failures do not trigger fallback'
Check (($script:requests-$before) -eq 1) 'No alternate request after invalid upstream checksum'
$script:fixture.installers[0].SHA256=('a'*64)
$invalid=Copy-Object $entry;$invalid.source.select.Architecture=@('x64','x86')
Blocked {Convert-UpdateApplication $invalid} 'Installer selection cannot contain arbitrary expressions or arrays'
$document=Get-Content (Join-Path $DeliveryRoot 'apps.json') -Raw|ConvertFrom-Json;$document.apps=@()
$profile=Join-Path $data 'profile.json';[IO.File]::WriteAllText($profile,($entry|ConvertTo-Json -Depth 30))
$profiles=Read-ConsoleAppProfiles $profile
$updated=Add-ConsoleCatalogueEntries $document $profiles
Check ($updated.apps.Count -eq 1 -and $updated.apps[0].enabled -and -not $updated.apps[0].autoPublish -and -not $updated.apps[0].groups.Count) 'Standalone profile import creates a managed app with no automatic deployment'
Check (($updated.connection|ConvertTo-Json -Compress) -ceq ($document.connection|ConvertTo-Json -Compress)) 'Profile import preserves tenant authentication settings'
$again=Add-ConsoleCatalogueEntries $updated $profiles
Check ($again.apps.Count -eq 1) 'Repeated import preserves the existing application'
$config=Join-Path $data 'apps.json';$null=Save-ConsoleConfiguration $updated $config ''
$read=Read-UpdateConfiguration $config
Check ($read.apps[0].fallbackSources.Count -eq 1 -and $read.apps[0].source.select.Scope -eq 'machine') 'Atomic JSON save retains selectors and alternate providers'
$broken=Copy-Object $entry;$broken.installation.arguments='';$broken.installation.type='exe'
[IO.File]::WriteAllText($profile,($broken|ConvertTo-Json -Depth 30))
Blocked {Read-ConsoleAppProfiles $profile} 'Incomplete executable installation profiles are rejected on import'
# Installer signature under the WinGet policy (manifest/hash checks mocked as already passed).
$realTrust=${function:Assert-AFInstallerTrustPolicy}
function Assert-AFInstallerTrustPolicy($App,$Source){}
function Get-AuthenticodeSignature([string]$LiteralPath){[pscustomobject]@{Status=$script:fakeSignature;SignerCertificate=$null}}
$wingetSource=@{authority=@{manifestUrl='https://raw.githubusercontent.com/microsoft/winget-pkgs/master/x'}}
$script:fakeSignature='NotSigned'
$unsigned=Confirm-AFPackageSignature 'x.msi' ([pscustomobject]@{trustedPublishers=@()}) $wingetSource
Check ($unsigned.status -eq 'NotSigned' -and $unsigned.policy -eq 'wingetHash') 'Unsigned vendor installer is accepted on the official WinGet SHA-256'
$script:fakeSignature='HashMismatch'
Blocked {Confirm-AFPackageSignature 'x.msi' ([pscustomobject]@{trustedPublishers=@()}) $wingetSource} 'Tampered signature is rejected even under the WinGet policy'
$script:fakeSignature='NotSigned'
Blocked {Confirm-AFPackageSignature 'x.msi' ([pscustomobject]@{trustedPublishers=@('Vendor')}) $wingetSource} 'Exact signer pins still require a valid signature'
Remove-Item function:Get-AuthenticodeSignature;Set-Item function:Assert-AFInstallerTrustPolicy $realTrust
# Update baseline: groups moved off an older version must not block the next update.
$realRows=${function:Get-AFRows};$realGraph=${function:Invoke-AppForgeGraph}
function Invoke-AppForgeGraph{throw 'baseline-reached-intune'}
function Test-Baseline($Phases){$script:fakeRows=@($Phases|ForEach-Object {@{phase=$_;app_id='00000000-0000-0000-0000-000000000001';version='1.0'}});try{$null=Get-UpdateIntuneBaseline ([pscustomobject]@{id='x';name='X';supersededAppId=''});'passed'}catch{$_.Exception.Message}}
$script:fakeRollback=@()
function Get-AFRows([string]$Sql){if($Sql -match 'FROM publications p JOIN releases'){return ,$script:fakeRows};if($Sql -match 'FROM rollback_plans' -and $Sql -match "state='completed'"){return ,$script:fakeRollback};return ,@()}
Check ((Test-Baseline @('published-pilot','pilot-removed')) -eq 'baseline-reached-intune') 'Older version whose groups moved does not block the next update'
Check ((Test-Baseline @('pilot-removed','published-pilot')) -match 'Reconcile') 'Latest version with removed groups still blocks updates'
$script:fakeRollback=@(@{id='completed-rollback'})
Check ((Test-Baseline @('pilot-removed','published-pilot')) -eq 'baseline-reached-intune') 'A completed rollback lets the restored version become the update baseline'
$script:fakeRollback=@()
Check ((Test-Baseline @('published-pilot','assign-requested')) -match 'Reconcile') 'Unresolved older publication still blocks updates'
# A tracked app deleted in Intune (confirmed 404) is closed locally and the next publication creates a new app.
$realSetPublication=${function:Set-AFPublication};$realAudit=${function:Write-AFAudit};$realIntuneApps=${function:Get-AFIntuneApps}
$script:closed=@();function Set-AFPublication([string]$Id,[string]$Phase,[string]$Message){$script:closed+=$Id+'='+$Phase};function Write-AFAudit{};function Get-AFIntuneApps{return @()}
function Invoke-AppForgeGraph{throw ("Microsoft Graph GET / HTTP NotFound
{}")}
$script:fakeRows=@(@{id='pub-1';phase='published-pilot';app_id='00000000-0000-0000-0000-000000000001';version='1.0'})
$baseline=Get-UpdateIntuneBaseline ([pscustomobject]@{id='x';name='X';supersededAppId='00000000-0000-0000-0000-000000000001'})
Check ($baseline.newApplication -and $baseline.version -eq '0.0.0' -and ($script:closed -join ',') -eq 'pub-1=deleted-in-intune') 'App deleted in Intune is closed locally and republished as a new app'
$script:fakeRows=@(@{id='pub-1';phase='deleted-in-intune';app_id='00000000-0000-0000-0000-000000000001';version='1.0'})
Check ((Get-UpdateIntuneBaseline ([pscustomobject]@{id='x';name='X';supersededAppId=''})).newApplication) 'A previously deleted app does not block the next publication'
function Invoke-AppForgeGraph{throw 'Microsoft Graph GET / HTTP Forbidden'}
$script:fakeRows=@(@{id='pub-2';phase='published-pilot';app_id='00000000-0000-0000-0000-000000000002';version='1.0'})
Check ((Test-Baseline @('published-pilot')) -match 'Forbidden') 'Other Graph errors are never treated as a deletion'
Set-Item function:Set-AFPublication $realSetPublication;Set-Item function:Write-AFAudit $realAudit;Set-Item function:Get-AFIntuneApps $realIntuneApps
Set-Item function:Get-AFRows $realRows;Set-Item function:Invoke-AppForgeGraph $realGraph
Write-Output ('Checks: '+$script:checks+'. Offline metadata fixtures; no installer or Graph mutation.')
