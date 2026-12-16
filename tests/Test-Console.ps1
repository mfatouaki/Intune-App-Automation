# Offline console tests. Run with Windows PowerShell -STA.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
if([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA'){throw 'Run this test with -STA'}
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Reporting','Reporting.Mail','Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Console-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$checks=0
function Check($condition,$name){if(-not $condition){throw ('FAIL: '+$name)};$script:checks++;Write-Output ('PASS: '+$name)}
function Blocked($action,$name){$blocked=$false;try{& $action|Out-Null}catch{$blocked=$true};Check $blocked $name}
$config=Join-Path $data 'apps.json'
$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json
$document.connection=[pscustomobject]@{tenantId='11111111-2222-3333-4444-555555555555';clientId='22222222-3333-4444-5555-666666666666';authenticationMethod='certificate';certificateThumbprint=('a'*40)}
$document.apps=@()
$stamp=Save-ConsoleConfiguration $document $config ''
Check ((Read-UpdateConfiguration $config).apps.Count -eq 0) 'Empty configuration is valid, including removal of the last app'
Blocked {Save-ConsoleConfiguration $document $config 'wrong-stamp'} 'Concurrent configuration change is not overwritten'
Check ((Get-Content $config -Raw|ConvertFrom-Json).connection.tenantId -ceq $document.connection.tenantId) 'Failed save preserves the previous configuration'
$window=Initialize-ConsoleUi $root $config $data
Check ($window.Width -le [Windows.SystemParameters]::WorkArea.Width -and $window.Height -le [Windows.SystemParameters]::WorkArea.Height) 'Window fits the available screen in WPF units'
Check ($window.WindowStyle -eq 'None') 'Custom compact title bar replaces the default border'
Check ($script:Console.controls.ApplicationsGrid -is [Windows.Controls.DataGrid]) 'Applications grid resolves as a real DataGrid'
Check ($script:Console.profiles.Count -ge 15 -and $script:Console.profiles[0] -isnot [array]) 'Configured profiles are a flat collection, including user and system variants'
# Route click events through the actual WPF buttons, substituting only engine launch.
$script:modes=[Collections.Generic.List[string]]::new()
function Start-ConsoleOperation($Mode,[switch]$SourceOnly){$script:modes.Add($Mode+$(if($SourceOnly){'/SourceOnly'}else{''}))}
function Invoke-ConsoleSafe([scriptblock]$Action){& $Action}
foreach($name in @('SourceCheckButton','CheckButton','PrepareButton','PublishButton','ReconcileButton','ConnectionButton','GroupsButton','IntuneAppsButton')){
    $script:Console.controls[$name].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}
Check (($script:modes -join ',') -ceq 'Check/SourceOnly,Check,Prepare,Publish,Reconcile,Connection,Groups,Apps') 'All eight operation buttons route to their intended engine mode'
Set-ConsoleBusy $true
Check (-not $script:Console.controls.PublishButton.IsEnabled -and -not $script:Console.controls.EditAppButton.IsEnabled) 'Mutation and run controls are disabled during an operation'
Set-ConsoleBusy $false
$script:Console.controls.AuthenticationBox.SelectedIndex=1
Check ($script:Console.controls.SecretPanel.Visibility -eq 'Visible' -and $script:Console.controls.CertificatePanel.Visibility -eq 'Collapsed') 'Client-secret fields appear when selected'
$script:Console.controls.AuthenticationBox.SelectedIndex=0
Check ($script:Console.controls.CertificatePanel.Visibility -eq 'Visible') 'Certificate fields appear when selected'
$window.ShowActivated=$false;$window.Left=-10000;$window.Top=-10000;$window.Show()
$allEntries=Get-ConsoleCatalogue $root
$chosen=@($allEntries|Where-Object id -eq 'notepad')[0]
$editorWindow=New-ConsoleAppEditor $chosen
Check (-not $script:Editor.fields.ContainsKey('profile')) 'Editor uses editable JSON settings without a profile dropdown'
$script:Editor.fields.id.Text='notepad-plus-plus'
$script:Editor.enabled.IsChecked=$true
$script:Editor.addGroup.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
$script:Editor.groups[0].id='33333333-4444-5555-6666-777777777777'
$script:Editor.groups[0].intent='available'
Check ($script:Editor.fields.installArgs.IsEnabled) 'Catalogue packaging settings remain editable'
$entry=Read-ConsoleEditorEntry
Check ($entry.id -ceq 'notepad-plus-plus' -and $entry.source.type -eq 'github' -and $entry.groups[0].intent -ceq 'available') 'Editor produces a valid profile plus group assignment'
# Exercise the actual Save button inside a modal WPF dialog.
$script:dialogError=$null
$timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[TimeSpan]::FromMilliseconds(100)
$timer.Add_Tick({
    $timer.Stop()
    try{$script:Editor.save.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))}
    catch{$script:dialogError=$_.Exception.Message;$script:Editor.window.Close()}
})
$editorWindow.Left=-10000;$editorWindow.Top=-10000;$editorWindow.WindowStartupLocation='Manual';$timer.Start();$null=$editorWindow.ShowDialog()
if($script:dialogError){throw $script:dialogError}
Check ((Read-UpdateConfiguration $config).apps[0].id -ceq 'notepad-plus-plus') 'Actual editor Save click persists configuration'
Check ($script:Console.controls.ApplicationsGrid.Items.Count -eq 1) 'Main grid refreshes after saving an app'
$custom=Get-Content (Join-Path $root 'examples\custom-msi.json') -Raw|ConvertFrom-Json
$editorWindow=New-ConsoleAppEditor $custom
$script:Editor.enabled.IsChecked=$true
$entry=Read-ConsoleEditorEntry
Check ($entry.source.type -ceq 'json' -and $entry.detection.productCode -ceq 'auto') 'Custom source, MSI silent command and auto detection round-trip through the editor'
Check ($script:Editor.fields.installArgs.IsEnabled) 'Custom app exposes its packaging settings'
$script:Editor.groups.Add([pscustomobject]@{id='invalid';intent='required';exclude=$false})
Blocked {Read-ConsoleEditorEntry} 'Invalid group is rejected before saving'
$script:Editor.groupsGrid.SelectedItem=$script:Editor.groups[0]
$script:Editor.removeGroup.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check ($script:Editor.groups.Count -eq 0) 'Remove selected group button updates the actual assignment collection'
# The app always shows the editor as a dialog; Cancel must close it without saving.
$editorWindow.Left=-10000;$editorWindow.Top=-10000;$editorWindow.WindowStartupLocation='Manual';$editorWindow.ShowActivated=$false
$editorWindow.Add_ContentRendered({$script:Editor.cancel.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))})
Check ($editorWindow.ShowDialog() -eq $false) 'Cancel closes the shown editor without saving'
$task=[xml](Get-ConsoleTaskXml $root $config $data 'TEST\service-account' 6)
$ns=[Xml.XmlNamespaceManager]::new($task.NameTable);$ns.AddNamespace('t','http://schemas.microsoft.com/windows/2004/02/mit/task')
Check ($task.SelectSingleNode('//t:LogonType',$ns).InnerText -ceq 'Password' -and $task.SelectSingleNode('//t:MultipleInstancesPolicy',$ns).InnerText -ceq 'IgnoreNew') 'Exported task runs without a session and prevents overlapping instances'
Check ($task.SelectSingleNode('//t:Arguments',$ns).InnerText -match '-Mode Publish' -and $task.SelectSingleNode('//t:Interval',$ns).InnerText -ceq 'PT6H') 'Task invokes the real script with configured cadence and Publish mode'
$scheduler=New-Object -ComObject 'Schedule.Service';$scheduler.Connect();$taskDefinition=$scheduler.NewTask(0);$taskDefinition.XmlText=$task.OuterXml
Check ($taskDefinition.Actions.Count -eq 1) 'Windows Task Scheduler validates exported XML without registering a task'
Blocked {Get-ConsoleTaskXml $root $config $data '' 6} 'Task requires an explicit account'
Blocked {Get-ConsoleTaskXml $root $config $data 'TEST\account' 0} 'Invalid schedule interval rejected'
$args=Get-ConsoleRunArguments 'C:\Folder with spaces' 'C:\Folder with spaces\apps.json' 'C:\Folder with spaces\state' Check 'C:\Folder with spaces\state\logs\result.json' -SourceOnly
Check ($args -match '-File "C:\\Folder with spaces\\Update-IntuneApps.ps1"' -and $args -notmatch 'EncodedCommand|ExecutionPolicy') 'Process launch uses a quoted script file without encoded commands or policy bypass'
Blocked {Get-ConsoleRunArguments $root $config $data Publish '' -SourceOnly} 'UI process helper rejects SourceOnly publication'
$folder=Join-Path $data 'logs';$null=New-Item -ItemType Directory -Path $folder -Force
[IO.File]::WriteAllText((Join-Path $folder 'run-fixture.json'),(@{at='2026-12-04T00:00:00Z';mode='Check';results=@(@{app='Fixture';status='Update available';intuneVersion='1.0';sourceVersion='2.0';detail='Offline fixture'})}|ConvertTo-Json -Depth 5))
[IO.File]::WriteAllText((Join-Path $folder 'run-fixture-two.json'),(@{at='2026-12-04T00:01:00Z';mode='Check';results=@(@{app='Fixture two';status='Up to date';intuneVersion='2.0';sourceVersion='2.0';detail='Offline fixture'})}|ConvertTo-Json -Depth 5))
Copy-Item -LiteralPath (Join-Path $folder 'run-fixture.json') -Destination (Join-Path $folder 'console-duplicate.json')
Update-ConsoleResults
Check ($script:Console.controls.ResultsGrid.Items[0].sourceVersion -ceq '2.0') 'History grid renders source and Intune versions from reports'
Check ($script:Console.controls.ResultsGrid.Items.Count -eq 2) 'Multiple results render separately and duplicate run/console reports are suppressed'
# A real noninteractive child process runs disabled apps without Graph access.
$document.apps=@();$stamp=Save-ConsoleConfiguration $document $config (Get-ConsoleConfigurationStamp $config)
$script:Console.document=$document;$script:Console.stamp=$stamp
$resultPath=Join-Path $data 'logs\console-disabled.json'
$op=Start-ConsoleProcess $root $config $data Publish $resultPath
if(-not $op.process.WaitForExit(60000)){throw 'Child process timed out'}
$out=$op.stdout.Result;$err=$op.stderr.Result
Check ($op.process.ExitCode -eq 0 -and (Test-Path $resultPath)) 'Real background process produces its machine-readable result without Graph access'
$result=Get-Content $resultPath -Raw|ConvertFrom-Json
Check ($result.exitCode -eq 0 -and $result.mode -ceq 'Publish') 'Machine-readable outcome includes mode and exit code'
$script:Console.operation=$op;Set-ConsoleBusy $true;Complete-ConsoleOperation
Check (-not $script:Console.busy -and $script:Console.controls.CatalogueButton.IsEnabled -and $script:Console.controls.PublishButton.IsEnabled -eq (@($script:Console.document.apps|Where-Object enabled).Count -gt 0)) 'Real process completion restores eligible controls and displays results'
$badDocument=$document|ConvertTo-Json -Depth 20|ConvertFrom-Json;$badDocument.connection.tenantId='invalid'
$badConfig=Join-Path $data 'invalid-apps.json';[IO.File]::WriteAllText($badConfig,($badDocument|ConvertTo-Json -Depth 20))
$failedPath=Join-Path $data 'logs\console-failed.json'
$failed=Start-ConsoleProcess $root $badConfig $data Connection $failedPath
if(-not $failed.process.WaitForExit(60000)){throw 'Failure process timed out'}
$failedOutput=$failed.stdout.Result+$failed.stderr.Result
Check ($failed.process.ExitCode -eq 1 -and (Get-Content $failedPath -Raw|ConvertFrom-Json).error) 'Fatal configuration failure produces exit code 1 and a readable error result'
$script:Console.operation=$failed;Set-ConsoleBusy $true;Complete-ConsoleOperation
Check (-not $script:Console.busy -and $script:Console.controls.StatusText.Text -match 'failed') 'Console displays a real failed child operation and restores controls'
# SaveConnection button validation runs against real storage.
$script:Console.controls.TenantBox.Text=$document.connection.tenantId;$script:Console.controls.ClientBox.Text=$document.connection.clientId;$script:Console.controls.ThumbprintBox.Text=('b'*40)
$script:Console.controls.SaveConnectionButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check ((Read-UpdateConfiguration $config).connection.certificateThumbprint -ceq ('b'*40)) 'Save connection button persists the certificate settings'
$script:Console.controls.TenantBox.Text='invalid'
Blocked {Save-ConsoleConnection} 'Invalid connection cannot be saved'
$script:Console.controls.TenantBox.Text=$document.connection.tenantId
$script:Console.controls.AuthenticationBox.SelectedIndex=1
$script:Console.controls.ExpiryBox.Text='2027-12-31T00:00:00Z'
$script:Console.controls.SecretBox.Password='INERT-LOCAL-TEST-VALUE'
$script:Console.controls.SaveConnectionButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
$saved=Read-UpdateConfiguration $config
$credential=Get-AFClientSecretCredential $saved.connection
try{Check ($credential.Password.Length -gt 0 -and $script:Console.controls.SecretBox.SecurePassword.Length -eq 0) 'Secret is stored using current-account DPAPI and cleared from the password field'}finally{$credential.Password.Dispose()}
Check ((Get-Content $config -Raw) -notmatch 'INERT-LOCAL-TEST-VALUE') 'Secret value is never written into apps.json'
# Verify read-only mode dispatch through real helpers with fixture transports.
$script:readRequests=0
function Connect-AFIntune {return @{tenantId='11111111-2222-3333-4444-555555555555';mode='AppOnly';connected=$true}}
function Invoke-AppForgeGraph($Method,$Path){if($Method -cne 'GET'){throw 'Unexpected mutation'};$script:readRequests++;return @{value=@()}}
function Get-AFIntuneGroups {return ,@([pscustomobject]@{id='33333333-4444-5555-6666-777777777777';displayName='Fixture group'},[pscustomobject]@{id='44444444-5555-6666-7777-888888888888';displayName='Another group'})}
function Get-AFIntuneApps {return ,@([pscustomobject]@{id='44444444-5555-6666-7777-888888888888';displayName='Fixture app';displayVersion='1.0'})}
$read=Invoke-UpdateReadOperation Connection
Check ($script:readRequests -eq 1 -and $read.connection.connected) 'Connection check requires a successful GET before reporting access (fixture transport)'
Check ((Invoke-UpdateReadOperation Groups).data[0].displayName -ceq 'Fixture group') 'Read groups preserves names and IDs for the connection grid'
Check ((Invoke-UpdateReadOperation Groups).data.Count -eq 2) 'Multiple Graph groups remain a flat collection'
Check ((Invoke-UpdateReadOperation Apps).data[0].displayVersion -ceq '1.0') 'Read Intune apps preserves version metadata'
function Invoke-AppForgeGraph {throw 'HTTP 403 fixture'}
Blocked {Invoke-UpdateReadOperation Connection} 'An authenticated session with a failed Intune GET is not reported as a successful read'
# Capture the actual WPF surface without bringing it to the foreground.
$script:Console.controls.Tabs.SelectedIndex=0;$window.UpdateLayout()
$bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$window.ActualWidth,[int]$window.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32)
$bitmap.Render($window);$encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new();$encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
$imagePath=Join-Path $data 'console.png';$stream=[IO.File]::Create($imagePath);try{$encoder.Save($stream)}finally{$stream.Dispose()}
$window.Close();$script:Console.timer.Stop()
$timed=Add-ConsoleLocalTime @([pscustomobject]@{time='2026-12-16T15:57:07Z'},[pscustomobject]@{time='not a date'})
Check ($timed[0].timeLocal -ceq ([DateTimeOffset]'2026-12-16T15:57:07Z').ToLocalTime().ToString('yyyy-MM-dd HH:mm') -and $timed[0].time -ceq '2026-12-16T15:57:07Z' -and $timed[1].timeLocal -ceq 'not a date') 'Activity times show local time and keep the UTC value'
$entry=[pscustomobject]@{groups=@([pscustomobject]@{id='33333333-4444-5555-6666-777777777777';displayName='Manual group';intent='required';exclude=$false})}
Check ((Get-ConsoleGroupLabel $entry @([pscustomobject]@{id='33333333-4444-5555-6666-777777777777';displayName='Pilot devices'})) -ceq 'Pilot devices' -and (Get-ConsoleGroupLabel $entry @()) -ceq '1 group') 'Manual groups show their directory name, never the placeholder'
Write-Output ('Checks: '+$checks+'. No internet request, real Graph authentication or installer execution.')
Write-Output ('Screenshot: '+$imagePath)
Write-Output ('Fixture state: '+$data)
