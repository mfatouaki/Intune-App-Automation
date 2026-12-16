# Offline metadata and UI contracts. Never downloads or runs an installer.
[CmdletBinding()]
param([string]$Root='')
$ErrorActionPreference='Stop'
if(-not $Root){$Root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))}
Set-StrictMode -Version 2
if([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA'){throw 'Run with powershell.exe -NoProfile -STA -File.'}
$engine=Join-Path $Root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Reporting','Reporting.Mail','Runner','Console.Model','Catalogue.Api','Console.Ui')){. (Join-Path $Root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Catalogue-Test-'+[guid]::NewGuid().ToString('N').Substring(0,8))
Initialize-AF $engine $data
$script:checks=0
function Check($Condition,[string]$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++;Write-Output ('PASS: '+$Name)}
function Blocked([scriptblock]$Action,[string]$Name){$blocked=$false;try{& $Action|Out-Null}catch{$blocked=$true};Check $blocked $Name}
function Write-Fixture($Value,[string]$Name){$path=Join-Path $data $Name;[IO.File]::WriteAllText($path,($Value|ConvertTo-Json -Depth 40));return $path}
# Global network/installer sentinels: accidental engine downloads make this suite fail.
function Initialize-AFLocalTools {throw 'An offline catalogue test attempted to acquire packaging tools.'}
function Get-AppForgeInstaller {throw 'An offline catalogue test attempted an installer download.'}
function Invoke-WebRequest {throw 'An offline catalogue test attempted a web request.'}
$templates=Get-CatalogueTemplates $Root
$complete=Convert-CatalogueProfile (@($templates|Where-Object id -CEQ 'notepad')[0])
Check ($complete.catalogue.status -eq 'configured') 'Existing reviewed profile passes the same readiness validation as imports'
$partial=New-CatalogueReference 'example-app' 'Example application' 'Example vendor'
$partial=Convert-CatalogueProfile $partial
Check ($partial.catalogue.missing -contains 'Detection method missing' -and $partial.catalogue.missing -contains 'Approved download domains missing') 'Incomplete profiles expose individual missing fields'
$store=Read-CatalogueStore $Root $data
$result=Merge-CatalogueProfiles $store @($partial)
$stamp=Save-CatalogueStore $result.document $data ''
Check (@((Read-CatalogueStore $Root $data).apps|Where-Object id -eq 'example-app').Count -eq 1) 'Incomplete import survives a restart'
Blocked {Save-CatalogueStore $store $data 'outdated'} 'Concurrent edits cannot overwrite the catalogue'
$edited=Copy-CatalogueObject $partial;$edited.name='Edited example'
$result=Merge-CatalogueProfiles (Read-CatalogueStore $Root $data) @($edited) -ReplaceExisting
$stamp=Save-CatalogueStore $result.document $data $stamp
Check (@((Read-CatalogueStore $Root $data).apps|Where-Object id -eq 'example-app')[0].name -eq 'Edited example') 'Editing persists'
$result=Merge-CatalogueProfiles (Read-CatalogueStore $Root $data) @($partial)
Check ($result.skipped -eq 1 -and @($result.document.apps|Where-Object id -eq 'example-app')[0].name -eq 'Edited example') 'Default import preserves edited IDs'
$doc=Read-CatalogueStore $Root $data;$doc.apps=@($doc.apps|Where-Object id -ne 'example-app')
$stamp=Save-CatalogueStore $doc $data $stamp
Check (@((Read-CatalogueStore $Root $data).apps|Where-Object id -eq 'example-app').Count -eq 0) 'Deleted entries are not re-seeded'
$bad=Copy-CatalogueObject $complete;$bad|Add-Member detectionScript 'malicious script'
Blocked {Convert-CatalogueProfile $bad} 'Executable detection content is rejected'
$first=Write-Fixture $complete 'complete.json';$second=Write-Fixture $partial 'partial.json'
$entries=Read-CatalogueImport @($first,$second) $Root
Check ($entries.Count -eq 2 -and -not @($entries|Where-Object {$_.enabled -or $_.autoPublish -or $_.groups.Count}).Count) 'Multi-file import has no deployment side effects'
Blocked {Read-CatalogueImport @($first,$first) $Root} 'Duplicate IDs across files reject the complete import'
$manifest=@{PackageIdentifier='Unknown.Example';PackageName='Example';Publisher='Example';InstallerType='msi';Installers=@(@{Architecture='x64';Scope='machine';ProductCode='{12345678-1234-1234-1234-123456789ABC}';InstallerUrl='https://vendor.example/setup.msi';InstallerSha256=('a'*64)})}
$converted=Convert-CatalogueMetadata $manifest 'winget' $templates
Check ($converted.Count -eq 1 -and $converted[0].installation.arguments -eq '/qn /norestart' -and $converted[0].detection.type -eq 'msi') 'WinGet metadata produces silent MSI commands and real product-code detection'
Check ($converted[0].catalogue.missing -contains 'Approved download domains missing') 'An observed download URL is not implicitly trusted'
$manifest.PackageIdentifier='Google.Chrome'
$known=Convert-CatalogueMetadata $manifest 'winget' $templates
Check ($known[0].id -eq 'google-chrome-enterprise' -and $known[0].catalogue.status -eq 'configured') 'An exact reviewed WinGet identity reuses its reviewed settings'
$definition=@{id='example';wingetId='Unknown.Example';name='Example';publisher='Vendor';scope='machine';architecture='x64';installerType='exe';silentArgs='/S';installedIdentity=@{executablePaths=@('Example/app.exe')};allowedInstallerSources=@(@{origin='https://vendor.example'});signaturePublishers=@('Vendor Ltd')}
$ig=Convert-CatalogueMetadata @($definition) 'intuneget' $templates
Check ($ig[0].detection.path -eq '%ProgramFiles%\Example\app.exe' -and $ig[0].catalogue.missing -contains 'Uninstall command missing') 'IntuneGet data maps real installed-file identity without copying scripts or markers'
Check ($ig[0].catalogue.missing -contains 'Review imported domain/publisher trust settings') 'External trust candidates require explicit review'
$snapshot=Convert-CatalogueMetadata @{id='snapshot';name='Snapshot';publisher='Vendor';version='1.0';url='https://vendor.example/setup.exe'}
Check ($snapshot[0].catalogue.missing -contains 'Update source missing') 'A fixed installer URL cannot pretend to be an automatic update feed'
Blocked {Assert-ConsoleCatalogueUri 'https://vendor.example/setup.exe'} 'Executable URLs reject before HTTP requests'
Blocked {Assert-ConsoleCatalogueUri 'http://vendor.example/catalogue.json'} 'Insecure catalogue endpoints reject'
$config=Join-Path $data 'apps.json'
$deployment=Get-Content (Join-Path $Root 'apps.json') -Raw|ConvertFrom-Json
$deployment.apps=@();$null=Save-ConsoleConfiguration $deployment $config ''
$deployment=Add-ConsoleCatalogueEntries $deployment @($complete)
Check ($deployment.apps.Count -eq 1 -and $deployment.apps[0].enabled -and -not $deployment.apps[0].autoPublish) 'Selecting a complete profile feeds the existing automation configuration'
Blocked {Add-ConsoleCatalogueEntries $deployment @($partial)} 'Incomplete settings cannot be enabled in automation'
$deployment.apps[0].groups=@([pscustomobject]@{id='11111111-2222-3333-4444-555555555555';intent='available';exclude=$false})
$deployment.apps[0].intuneAppId='22222222-3333-4444-5555-666666666666'
$again=Add-ConsoleCatalogueEntries $deployment @($complete)
Check ($again.apps[0].groups[0].intent -eq 'available' -and $again.apps[0].intuneAppId -eq $deployment.apps[0].intuneAppId) 'Re-selection preserves existing groups and Intune IDs'
$raw=Convert-UpdateApplication $again.apps[0]
Check ((Get-AFAssignments $raw)[0].intent -eq 'available') 'Deployment targets reach the unchanged engine adapter'
$legacy=[pscustomobject]@{id='old';profile='notepad-plus-plus';enabled=$false;autoPublish=$false;groups=@();intuneAppId='';context='system'}
$materialized=Convert-LegacyDeploymentEntry $legacy
Check (-not (Get-AppForgeProperty $materialized 'profile' '') -and $materialized.source.id -eq 'Notepad++.Notepad++') 'Legacy profile references materialize into editable JSON settings'
$minimal=Convert-LegacyDeploymentEntry ([pscustomobject]@{id='minimal-legacy';profile='notepad-plus-plus'})
Check ($minimal.enabled -eq $false -and $minimal.autoPublish -is [bool] -and $minimal.groups.Count -eq 0) 'Legacy entries retain safe defaults when optional deployment flags are absent'
# Exercise generated templates and Graph request bodies, without content upload or installers.
$raw|Add-Member detectionOutput 'native' -Force
$raw.detectionType='file';$raw.detectionPath='%ProgramFiles%\Notepad++\notepad++.exe'
$native=New-AFNativeDetectionRule $raw '9.0.0'
Check ($native.operationType -eq 'version' -and $native.fileOrFolderName -eq 'notepad++.exe') 'Native file detection uses the actual vendor binary and version'
$msi=Copy-CatalogueObject $raw;$msi.detectionType='msi';$msi.productCode='auto'
$rule=New-AFNativeDetectionRule $msi '2.0.0' '{12345678-1234-1234-1234-123456789ABC}'
Check ($rule.productVersionOperator -eq 'greaterThanOrEqual') 'Native MSI rule uses the correct Graph product version operator'
$registry=Copy-CatalogueObject $raw;$registry.detectionType='registry';$registry.detectionPath='HKLM:\SOFTWARE\Vendor';$registry.detectionValue='Version'
Check ((New-AFNativeDetectionRule $registry '2.0').keyPath -eq 'HKEY_LOCAL_MACHINE\SOFTWARE\Vendor') 'Native registry rule translates the actual vendor key'
$files=New-AFTemplates $raw '9.0.0'
Check ($files.ContainsKey('detection-rule.json') -and $files.ContainsKey('Detect-App.ps1')) 'Template generation retains script detection and supplies a native rule'
$detectPath=Join-Path $data 'Detect-App.ps1';[IO.File]::WriteAllText($detectPath,$files['Detect-App.ps1'])
[IO.File]::WriteAllText((Join-Path $data 'detection-rule.json'),$files['detection-rule.json'])
$release=@{manifest=@{app=$raw;version='9.0.0';detectionPath=$detectPath}}
$body=New-AFIntuneBody $release 'IntuneAppAutomation/test' @{setupFile='Install-Application.cmd';name='test.intunewin'}
Check ($body.rules[0].'@odata.type' -eq '#microsoft.graph.win32LobAppFileSystemRule' -and $body.installExperience.runAsAccount -eq 'system') 'Publication request integrates native detection without changing installation context'
$raw.detectionOutput='script';$body=New-AFIntuneBody $release 'test' @{setupFile='Install-Application.cmd';name='test.intunewin'}
Check ($body.rules[0].scriptContent -eq [Convert]::ToBase64String([IO.File]::ReadAllBytes($detectPath))) 'Default publication keeps the generated detection script'
# Run only generated read-only detection against an existing Windows binary.
$readOnly=Copy-CatalogueObject $raw;$readOnly.detectionPath='%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe'
$detectionOnly=New-AFTemplates $readOnly '0.0.1'
$readPath=Join-Path $data 'Read-Existing-Version.ps1';[IO.File]::WriteAllText($readPath,$detectionOnly['Detect-App.ps1'])
$detected=& (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -File $readPath
Check ($LASTEXITCODE -eq 0 -and @($detected).Count -gt 0) 'Generated script recognises a pre-existing binary without any wrapper marker'
$detectionOnly=New-AFTemplates $readOnly '999.0.0';[IO.File]::WriteAllText($readPath,$detectionOnly['Detect-App.ps1'])
$null=& (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -File $readPath
Check ($LASTEXITCODE -eq 1) 'Generated script rejects an installed version older than the required update'
$readOnly.detectionPath='%SystemRoot%\IAA-Nonexistent-Application.exe'
$detectionOnly=New-AFTemplates $readOnly '0.0.1';[IO.File]::WriteAllText($readPath,$detectionOnly['Detect-App.ps1'])
$null=& (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -File $readPath
Check ($LASTEXITCODE -eq 1) 'Generated script rejects a missing application'
# WPF controls use the same store and never retain a hidden profile dropdown.
$window=Initialize-ConsoleUi $Root $config $data
function Invoke-ConsoleSafe([scriptblock]$Action){& $Action}
$window.ShowActivated=$false;$window.Left=-10000;$window.Top=-10000;$window.Show()
$catalogueWindow=New-ConsoleCatalogueWindow
# Catalogue operations run in a background runspace; pump the dispatcher until the worker timer completes them.
function Wait-CatalogueOperation{$wait=[Diagnostics.Stopwatch]::StartNew();while($script:Catalogue.loading -and $wait.Elapsed.TotalSeconds -lt 120){$frame=[Windows.Threading.DispatcherFrame]::new();$null=[Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke('Background',[Action]{$frame.Continue=$false});[Windows.Threading.Dispatcher]::PushFrame($frame);Start-Sleep -Milliseconds 50}}
Wait-CatalogueOperation
$configuredOnly=$script:Catalogue.controls.CatalogueGrid.Items.Count
Check (-not $script:Catalogue.loading -and -not $script:Catalogue.controls.ShowReferencesBox.IsChecked -and $configuredOnly -gt 50 -and -not @($script:Catalogue.controls.CatalogueGrid.Items|Where-Object {$_.entry.catalogue.status -ne 'configured'}).Count) 'Catalogue shows only deployable applications by default'
$script:Catalogue.controls.ShowReferencesBox.IsChecked=$true
Check ($script:Catalogue.controls.CatalogueGrid.Items.Count -ge $configuredOnly) 'Preparation area adds incomplete applications to the same list'
Check ($script:Catalogue.controls.ContainsKey('ImportApiButton') -and $script:Catalogue.controls.ContainsKey('EditCatalogueButton') -and $script:Catalogue.controls.ContainsKey('DeleteCatalogueButton')) 'Catalogue exposes add, edit, delete and API/JSON import controls'
$editorWindow=New-ConsoleAppEditor $partial -CatalogueMode
Check (-not $script:Editor.fields.ContainsKey('profile')) 'Separate profile dropdown is removed'
Check ($script:Editor.validation.Text -match 'Detection' -and $script:Editor.tabs.Items[1].Visibility -eq 'Collapsed') 'Incomplete catalogue settings display without deployment controls'
$entry=Read-ConsoleEditorEntry
Check ($entry.catalogue.missing.Count -gt 0 -and -not $entry.enabled) 'Partial catalogue edits are saveable without enabling automation'
$editorWindow.Close()
# Save via the actual modal button, not only the backing function.
$editorWindow=New-ConsoleAppEditor $partial -CatalogueMode
$script:testTimer=[Windows.Threading.DispatcherTimer]::new();$script:testTimer.Interval=[TimeSpan]::FromMilliseconds(80)
$script:testTimer.Add_Tick({$script:testTimer.Stop();$script:Editor.fields.name.Text='Saved through editor';$script:Editor.save.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))})
$script:testTimer.Start();$saved=$editorWindow.ShowDialog()
Check ($saved -and @((Read-CatalogueStore $Root $data).apps|Where-Object id -eq 'example-app')[0].name -eq 'Saved through editor') 'Catalogue editor Save button persists incomplete metadata'
Refresh-ConsoleCatalogue
$script:Catalogue.controls.CatalogueGrid.SelectedItem=@($script:Catalogue.controls.CatalogueGrid.Items|Where-Object {$_.entry.id -eq 'example-app'})[0]
Check (-not $script:Catalogue.controls.AddSelectedButton.IsEnabled -and $script:Catalogue.controls.EditCatalogueButton.IsEnabled) 'Incomplete selection allows editing and prevents activation'
function Confirm-ConsoleCatalogueDeletion($Entries){return $true}
$script:Catalogue.controls.DeleteCatalogueButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check (@((Read-CatalogueStore $Root $data).apps|Where-Object id -eq 'example-app').Count -eq 0) 'Delete button removes catalogue entries persistently'
function Select-ConsoleProfileFile {return ,@($second)}
$script:Catalogue.controls.ImportCatalogueButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent));Wait-CatalogueOperation
Check (@((Read-CatalogueStore $Root $data).apps|Where-Object id -eq 'example-app').Count -eq 1) 'Import JSON button uses the adapter and persists metadata'
function Get-ConsoleCatalogueJson([uri]$Uri){return '{"id":"api-example","name":"API example","publisher":"Vendor"}'}
$script:Catalogue.controls.ApiUrlBox.Text='https://vendor.example/catalogue.json'
# The worker runspace cannot see test mocks: check the button wiring, then the adapter with the offline transport.
$realStart=${function:Start-ConsoleCatalogueOperation};$script:started=[Collections.Generic.List[string]]::new()
function Start-ConsoleCatalogueOperation([string]$Mode,$Value){$script:started.Add($Mode+'|'+$Value)}
$script:Catalogue.controls.ImportApiButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
$script:Catalogue.controls.RefreshWingetButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Set-Item function:Start-ConsoleCatalogueOperation $realStart
Check ($script:started[0] -eq 'importApi|https://vendor.example/catalogue.json' -and $script:started[1] -eq 'refreshWinget|') 'Import API and Refresh from WinGet buttons start their background operations'
$apiEntries=Read-ConsoleApiProfiles 'https://vendor.example/catalogue.json' $Root 'auto'
Check (@($apiEntries|Where-Object id -eq 'api-example').Count -eq 1) 'Import API adapter reads a bounded JSON transport (offline transport fixture)'
Check ((Read-UpdateConfiguration $config).apps.Count -eq 0) 'Catalogue edits, deletion and imports leave deployment configuration untouched'
$catalogueWindow.ShowActivated=$false;$catalogueWindow.Left=-10000;$catalogueWindow.Top=-10000;$catalogueWindow.Show()
$catalogueWindow.UpdateLayout()
Check (@($script:Catalogue.controls.CatalogueGrid.Columns|Where-Object {$_.ActualWidth -lt $_.MinWidth}).Count -eq 0) 'Catalogue columns retain readable minimum widths on first render'
$bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$catalogueWindow.ActualWidth,[int]$catalogueWindow.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32);$bitmap.Render($catalogueWindow)
$encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new();$encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
$screenPath=Join-Path $data 'unified-catalogue.png';$screenStream=[IO.File]::Create($screenPath)
try{$encoder.Save($screenStream)}finally{$screenStream.Dispose()}
$script:modalAction={
    $script:Editor.fields.id.Text='ui-created'
    $script:Editor.fields.name.Text='UI created application'
    $script:Editor.fields.publisher.Text='Vendor'
    $script:Editor.save.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}
$script:testTimer=[Windows.Threading.DispatcherTimer]::new();$script:testTimer.Interval=[TimeSpan]::FromMilliseconds(80)
$script:testTimer.Add_Tick({$script:testTimer.Stop();& $script:modalAction})
$script:testTimer.Start();$script:Catalogue.controls.NewCatalogueButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check (@((Read-CatalogueStore $Root $data).apps|Where-Object id -eq 'ui-created').Count -eq 1) 'New application button opens the editor and saves a partial catalogue entry'
$script:Catalogue.controls.CatalogueGrid.SelectedItem=@($script:Catalogue.controls.CatalogueGrid.Items|Where-Object {$_.entry.id -eq 'ui-created'})[0]
$script:modalAction={$script:Editor.fields.name.Text='UI edited application';$script:Editor.save.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))}
$script:testTimer.Start();$script:Catalogue.controls.EditCatalogueButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check (@((Read-CatalogueStore $Root $data).apps|Where-Object id -eq 'ui-created')[0].name -eq 'UI edited application') 'Edit button opens existing metadata and saves the change'
$script:Catalogue.controls.CatalogueGrid.SelectedItem=@($script:Catalogue.controls.CatalogueGrid.Items|Where-Object {$_.entry.id -eq 'notepad'})[0]
$script:Catalogue.controls.AddSelectedButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check ((Read-UpdateConfiguration $config).apps.Count -eq 1 -and -not (Read-UpdateConfiguration $config).apps[0].autoPublish) 'Add selected button creates an automation entry with publication off'
$catalogueWindow.Close();$window.Close()
Write-Output ('Passed '+$script:checks+' offline checks. No installer downloaded, installed or uploaded. State: '+$data)
