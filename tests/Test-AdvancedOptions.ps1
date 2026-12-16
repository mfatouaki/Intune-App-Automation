[CmdletBinding()]
param()
$ErrorActionPreference='Stop';Set-StrictMode -Version 2
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Reporting','Reporting.Mail','Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Advanced-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$script:checks=0
function Check($Condition,$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++;Write-Output ('PASS: '+$Name)}
function Blocked([scriptblock]$Action,$Name){$failed=$false;try{& $Action|Out-Null}catch{$failed=$true};Check $failed $Name}
function Invoke-WebRequest {throw 'Test attempted network access'}
function Invoke-AppForgePublicDownload {throw 'Test attempted download'}
$templates=Get-CatalogueTemplates $root
$entry=Copy-CatalogueObject (@($templates|Where-Object id -eq 'notepad')[0])
$id='11111111-2222-3333-4444-555555555555'
$entry|Add-Member architecture 'arm64' -Force;$entry|Add-Member minimumOS 'v11_24H2' -Force
$entry|Add-Member dependencies @([pscustomobject]@{id=$id;autoInstall=$true}) -Force
$entry|Add-Member restartBehavior 'suppress' -Force;$entry|Add-Member uninstallPrevious $true -Force
$entry|Add-Member iconPath (Join-Path $root 'assets\app.png') -Force
$app=Convert-UpdateApplication $entry
Check ($app.architecture -eq 'arm64' -and $app.minimumOS -eq 'v11_24H2' -and $app.dependencies.Count -eq 1 -and $app.uninstallPrevious -and $app.restartBehavior -eq 'suppress') 'Advanced fields survive JSON -> automation -> engine normalisation'
Check (-not $app.PSObject.Properties['usePsadt']) 'Direct silent packaging remains independent of PSADT'
Blocked {Get-AFAppOptions @{architecture='riscv'}} 'Unsupported architecture rejected'
Blocked {Get-AFAppOptions @{minimumOS='invented'}} 'Unsupported minimum OS rejected'
Blocked {Get-AFAppOptions @{dependencies=@(@{id=$id;autoInstall='true'})}} 'Dependency flags must be boolean'
Blocked {Get-AFAppOptions @{dependencies=@(@{id=$id},@{id=$id})}} 'Duplicate dependency IDs rejected'
Blocked {Get-AFAppOptions @{dependencies=@(@{id=$id});supersededAppId=$id}} 'Same dependency and supersedence target rejected'
Blocked {Get-AFAppOptions @{iconPath=(Join-Path $root 'README.md')}} 'Non-image icon rejected without execution'
$detect=Join-Path $data 'Detect-App.ps1';[IO.File]::WriteAllText($detect,'Write-Output 1')
$release=@{manifest=@{app=$app;version='1.0.0';detectionPath=$detect}}
$body=New-AFIntuneBody $release 'test' @{name='fixture.intunewin';setupFile='Install-Application.cmd'}
Check ($body.allowedArchitectures -eq 'arm64' -and $body.applicableArchitectures -eq 'none') 'Graph uses ARM64 architecture requirement'
Check ($body.rules[1].ruleType -eq 'requirement' -and $body.rules[1].comparisonValue -eq '26100' -and $body.minimumSupportedOperatingSystem.v10_1809) 'Windows 11 minimum uses build requirement without invalid Graph OS properties'
Check ($body.largeIcon.type -eq 'image/png' -and [Convert]::FromBase64String($body.largeIcon.value).Length -gt 0) 'Local image included in Graph app metadata'
Check ($body.installExperience.deviceRestartBehavior -eq 'suppress') 'Restart customisation reaches Graph'
$app.architecture='x86';$app.minimumOS='v10_22H2'
$body=New-AFIntuneBody $release 'test' @{name='fixture.intunewin';setupFile='Install-Application.cmd'}
Check ($body.applicableArchitectures -eq 'x86,x64' -and $body.allowedArchitectures -eq 'x86,x64' -and $body.rules[0].runAs32Bit -and $body.minimumSupportedOperatingSystem.v10_22H2) 'x86 and Win10 native requirements'
$native=New-AFNativeDetectionRule $app '1.0.0'
Check $native.check32BitOn64System 'Native detection uses the 32-bit view for x86'
# Graph fixtures test real relationship and preflight functions; no tenant or credentials.
$script:relations=@();$script:mutations=0;$script:context='system';$script:cycle=$false
function Invoke-AppForgeGraph($Method,$Path,$Body=$null){
 if($Method -eq 'GET'){return @{id=$id;'@odata.type'='#microsoft.graph.win32LobApp';publishingState='published';installExperience=@{runAsAccount=$script:context}}}
 if($Method -eq 'POST' -and $Path.EndsWith('/updateRelationships')){$script:mutations++;$script:relations=@($Body.relationships);return @{}}
 throw 'Unexpected Graph operation'
}
function Get-AFGraphCollection($Path){if($script:cycle){return ,@(@{'@odata.type'='#microsoft.graph.mobileAppDependency';targetId=$id;targetType='child';dependencyType='autoInstall'})};return ,$script:relations}
Test-AFDependencyGraph $app;Check ($script:mutations -eq 0) 'Dependency preflight is read-only'
$script:context='user';Blocked {Test-AFDependencyGraph $app} 'Mismatched dependency install context blocks publication';$script:context='system'
$script:cycle=$true;Blocked {Test-AFDependencyGraph $app} 'Circular dependency graph blocks publication';$script:cycle=$false
$script:relations=@(@{'@odata.type'='#microsoft.graph.mobileAppSupersedence';targetId='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';targetType='child';supersedenceType='update'})
Set-AFIntuneDependencies '99999999-2222-3333-4444-555555555555' $app.dependencies
Check ($script:mutations -eq 1 -and $script:relations.Count -eq 2 -and (Test-AFDependencyRelationships $script:relations $app.dependencies)) 'Dependency relationship preserves supersedence and is verified by readback'
Set-AFIntuneDependencies '99999999-2222-3333-4444-555555555555' $app.dependencies
Check ($script:mutations -eq 1) 'Already-confirmed dependencies are not republished'
$script:relations[1].dependencyType='detect';Blocked {Set-AFIntuneDependencies '99999999-2222-3333-4444-555555555555' $app.dependencies} 'Unexpected dependency state is not overwritten'
# Actual WPF controls and live resource changes.
$config=Join-Path $data 'apps.json';$doc=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json;$doc.apps=@();$null=Save-ConsoleConfiguration $doc $config ''
$window=Initialize-ConsoleUi $root $config $data;$window.ShowActivated=$false;$window.Left=-10000;$window.Top=-10000;$window.Show();$window.UpdateLayout()
foreach($mode in @('Dark','Light','Windows')){$script:Console.controls.ThemeBox.SelectedItem=$mode;$window.UpdateLayout();Check ($script:Console.theme -eq $mode) ('Appearance selector applies '+$mode)}
$saved=Get-Content (Join-Path $data 'appearance.json') -Raw|ConvertFrom-Json;Check ($saved.theme -eq 'Windows') 'Appearance preference is saved independently of app configuration'
function Render($Window,$Name){$Window.UpdateLayout();$image=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$Window.ActualWidth,[int]$Window.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32);$image.Render($Window);$encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new();$encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($image));$stream=[IO.File]::Create((Join-Path $data ($Name+'.png')));try{$encoder.Save($stream)}finally{$stream.Dispose()}}
Set-ConsoleTheme Dark;$window.UpdateLayout();$canvas=$window.Background.Color;Check ($canvas.R -lt 48 -and $canvas.G -lt 48 -and $canvas.B -lt 48 -and ($canvas.B-$canvas.R) -lt 12) 'Dark canvas is black, not blue';Render $window 'dark'
Set-ConsoleTheme Light;$window.UpdateLayout();Check ($window.Background.Color.ToString() -eq '#FFF7F7F7') 'Light theme updates existing window resources';Render $window 'light'
$editorWindow=New-ConsoleAppEditor $entry -CatalogueMode;$editorWindow.ShowActivated=$false;$editorWindow.Left=-10000;$editorWindow.Top=-10000;$editorWindow.Show();$editorWindow.UpdateLayout()
Check ($script:Editor.tabs.Items.Count -eq 6 -and $script:Editor.tabs.Items[3].Visibility -eq 'Visible') 'Advanced tab available for both catalogue profiles and deployments'
Check ($script:Editor.dependencies.Count -eq 1 -and $script:Editor.fields.architecture.SelectedItem -eq 'arm64') 'Existing advanced settings load into real controls'
$script:Editor.addDependency.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent));Check ($script:Editor.dependencies.Count -eq 2) 'Add dependency button creates an editable row'
$script:Editor.dependenciesGrid.SelectedIndex=1;$script:Editor.removeDependency.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent));Check ($script:Editor.dependencies.Count -eq 1) 'Remove dependency button removes selected row'
$roundtrip=Read-ConsoleEditorEntry;Check ($roundtrip.architecture -eq 'arm64' -and $roundtrip.dependencies.Count -eq 1 -and $roundtrip.iconPath -eq $entry.iconPath) 'Editor saves custom settings without losing dependencies or icon'
$script:Editor.tabs.SelectedIndex=3;Render $editorWindow 'advanced'
Check ($script:Editor.dependenciesGrid.Columns[1].ActualWidth -ge 250 -and $script:Editor.fields.minimumOS.SelectedItem -eq 'Windows 11 24H2') 'Advanced view keeps dependency IDs readable and uses human Windows release labels'
$script:Editor.tabs.SelectedIndex=5;$editorWindow.UpdateLayout();Render $editorWindow 'cleanup'
Set-ConsoleTheme Dark;Render $editorWindow 'cleanup-dark';Set-ConsoleTheme Light
Check ($script:Editor.tabs.Items[5].Header -eq 'Cleanup' -and -not $script:Editor.fields.cleanupEnabled.IsChecked -and -not $script:Editor.fields.intuneCleanupEnabled.IsChecked) 'Separate Cleanup tab defaults both local and Intune retention to disabled'
$script:Editor.fields.intuneCleanupEnabled.IsChecked=$true;$script:Editor.fields.intuneKeepVersions.Text='5'
$roundtrip=Read-ConsoleEditorEntry
Check ($roundtrip.intuneRetention.enabled -and $roundtrip.intuneRetention.keepVersions -eq 5 -and -not $roundtrip.cleanup.enabled) 'Intune retention saves independently of local cache policy'
Check (-not $editorWindow.ShowInTaskbar -and $editorWindow.Icon -eq $window.Icon) 'Editor shares main icon and has no separate taskbar entry'
$editorWindow.Close()
$catalogueWindow=New-ConsoleCatalogueWindow
$catalogueWindow.WindowStartupLocation='Manual';$catalogueWindow.ShowActivated=$false;$catalogueWindow.Left=-10000;$catalogueWindow.Top=-10000;$catalogueWindow.Show();$catalogueWindow.UpdateLayout()
Set-ConsoleTheme Dark;Render $catalogueWindow 'catalogue-dark';Set-ConsoleTheme Light;Render $catalogueWindow 'catalogue-light'
Check ($null -eq $catalogueWindow.FindName('AdapterBox') -and $script:Catalogue.controls.ContainsKey('ImportApiButton')) 'Provider dropdown removed; API import retains automatic format detection'
$script:Catalogue.controls.ApiImportExpander.IsExpanded=$true;$catalogueWindow.UpdateLayout()
Check (-not $catalogueWindow.ShowInTaskbar -and $catalogueWindow.Icon -eq $window.Icon -and $script:Catalogue.controls.SearchLabel.ActualHeight -gt 0 -and $script:Catalogue.controls.ApiUrlLabel.ActualHeight -gt 0) 'Catalogue shares main icon and visibly labels its search and API fields'
$catalogueWindow.Close();$window.Close()
# Local cleanup plan on inert fixture files, no installer or live Intune deletions.
foreach($index in 1..5){
 $releaseId=('c'*31)+$index;$dir=Join-Path $data ('releases\'+$releaseId);$null=New-Item -ItemType Directory -Path (Join-Path $dir 'package') -Force
 [IO.File]::WriteAllText((Join-Path $dir 'package\fixture.txt'),'inert test data');[IO.File]::WriteAllText((Join-Path $dir 'release.json'),'{}')
 $at=[DateTime]::UtcNow.AddDays(-60-$index).ToString('o');$hash='a'*64
 $null=Invoke-AFDb 'INSERT INTO releases(id,app_id,version,package_sha256,installer_sha256,detection_sha256,configuration_sha256,metadata_sha256,directory,metadata,created_at) VALUES(@id,@app,@version,@hash,@hash,@hash,@hash,@hash,@dir,@json,@at)' @{id=$releaseId;app='cleanup-fixture';version=('1.0.'+$index);hash=$hash;dir=$dir;json='{}';at=$at}
 if($index -lt 5){
 $null=Invoke-AFDb 'INSERT INTO approvals(id,release_id,metadata_sha256,approved_by,approved_at,reason) VALUES(@id,@release,@hash,''test'',@at,''fixture'')' @{id=('approval'+$index);release=$releaseId;hash=$hash;at=$at}
 $null=Invoke-AFDb "INSERT INTO publications(id,release_id,approval_id,tenant_id,marker,phase,app_id,pilot_group_id,intent,started_at,completed_at,message) VALUES(@id,@release,@approval,'test',@marker,'published-pilot','test','','required',@at,@at,'fixture')" @{id=('p'+$index);release=$releaseId;at=$at;approval=('approval'+$index);marker=('marker'+$index)}}
}
Blocked {Get-AFAppOptions @{cleanup=@{enabled=$true;keepVersions=1;minimumAgeDays=30}}} 'Cleanup cannot discard all rollback versions'
$plan=Get-AFPackageCleanupPlan
Check ($plan.Count -eq 1 -and $plan[0].version -eq '1.0.4') 'Cleanup preserves three newest versions and unpublished releases'
Blocked {Remove-AFOldPackageCache @('unknown')} 'Outdated cleanup preview cannot delete arbitrary paths'
$settings=@{id='cleanup-fixture';cleanup=@{enabled=$false;keepVersions=3;minimumAgeDays=30}}
Check ((Invoke-AFConfiguredCleanup $settings).removed -eq 0 -and [IO.Directory]::Exists($plan[0].paths[0])) 'Automatic cleanup is disabled unless explicitly selected'
$settings.cleanup.enabled=$true
$removed=Invoke-AFConfiguredCleanup $settings
Check ($removed.removed -eq 1 -and -not [IO.Directory]::Exists($plan[0].paths[0]) -and [IO.File]::Exists((Join-Path ([IO.Path]::GetDirectoryName($plan[0].paths[0])) 'release.json'))) 'Local cache cleanup deletes fixture payload only and preserves manifest'
Check ((Get-AFRows 'SELECT release_id FROM package_archives' @{}).Count -eq 1 -and (Get-AFRows 'SELECT id FROM publications' @{}).Count -eq 4) 'Cleanup archives are recorded while publication history is preserved'
Write-Output ('Passed '+$script:checks+' advanced checks. Offline fixtures only; no installer download, device installation or live Graph mutation. Screenshots: '+$data)
