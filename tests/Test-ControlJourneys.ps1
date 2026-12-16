[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Reporting','Reporting.Mail','Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Journeys-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$checks=0
function Check($condition,$name){if(-not $condition){throw ('FAIL: '+$name)};$script:checks++;Write-Output ('PASS: '+$name)}
function Click($control){$control.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))}
function Find-RenderedLabel($parent,[string]$text){if($parent -is [Windows.Controls.TextBlock] -and $parent.Text -eq $text){return $parent};for($i=0;$i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($parent);$i++){$found=Find-RenderedLabel ([Windows.Media.VisualTreeHelper]::GetChild($parent,$i)) $text;if($found){return $found}}}
function Render($window,$name){$window.UpdateLayout();$bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$window.ActualWidth,[int]$window.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32);$bitmap.Render($window);$encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new();$encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap));$stream=[IO.File]::Create((Join-Path $data ($name+'.png')));try{$encoder.Save($stream)}finally{$stream.Dispose()}}
$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json;$document.apps=@($document.apps[0]);$document.apps[0].enabled=$true;$document.apps[0].autoPublish=$false;$document.apps[0].groups=@()
$config=Join-Path $data 'apps.json';$null=Save-ConsoleConfiguration $document $config ''
$mainWindow=Initialize-ConsoleUi $root $config $data;$mainWindow.ShowActivated=$false;$mainWindow.Left=-10000;$mainWindow.Top=-10000;$mainWindow.Show();$mainWindow.UpdateLayout()
Check (-not $script:Console.controls.PublishButton.IsEnabled -and $script:Console.controls.PublishHintText.IsVisible -and [Windows.Controls.ToolTipService]::GetShowOnDisabled($script:Console.controls.PublishButton) -and $script:Console.controls.PrepareButton.IsEnabled) 'Publish to Intune requires an automatic app with a group; manual packaging remains available'
Check (-not $script:Console.controls.CopyDirectoryIdButton.IsEnabled) 'Copy ID is disabled until a directory item is selected'
$script:Console.controls.Tabs.SelectedIndex=1;$mainWindow.UpdateLayout();Render $mainWindow 'connection'
$script:Console.controls.Tabs.SelectedIndex=0
$editWindow=New-ConsoleAppEditor $document.apps[0];$editWindow.ShowActivated=$false;$editWindow.Left=-10000;$editWindow.Top=-10000;$editWindow.WindowStartupLocation='Manual'
$script:journeyError=$null
$timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[TimeSpan]::FromMilliseconds(150)
$timer.Add_Tick({
 $timer.Stop()
 try{
  $script:Editor.tabs.SelectedIndex=0;$script:Editor.window.UpdateLayout()
  foreach($toggle in @($script:Editor.enabled,$script:Editor.auto)){
   $label=Find-RenderedLabel $toggle ([string]$toggle.Content)
   Check ($label -and $label.Foreground.ToString() -eq $script:Console.window.FindResource('UiText').ToString()) ('Actual rendered toggle label uses readable theme text: '+$toggle.Content)
  }
  Render $script:Editor.window 'application-labels'
  $script:Editor.tabs.SelectedIndex=1;$script:Editor.window.UpdateLayout()
  $grid=$script:Editor.groupsGrid
  Check (-not $grid.IsReadOnly) 'Deployment grid is editable after theme inheritance'
  Click $script:Editor.addGroup;$grid.UpdateLayout();$row=$grid.Items[0];$grid.SelectedItem=$row
  $grid.CurrentCell=[Windows.Controls.DataGridCellInfo]::new($row,$grid.Columns[1]);$grid.Focus()|Out-Null
  Check ($grid.BeginEdit()) 'Actual GUID cell enters edit mode'
  $grid.UpdateLayout();$input=$grid.Columns[1].GetCellContent($row)
  Check ($input -is [Windows.Controls.TextBox]) 'GUID editor is a real rendered TextBox'
  $input.Text='11111111-2222-3333-4444-555555555555';$input.GetBindingExpression([Windows.Controls.TextBox]::TextProperty).UpdateSource()
  $grid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Cell,$true)|Out-Null
  $grid.CurrentCell=[Windows.Controls.DataGridCellInfo]::new($row,$grid.Columns[2]);Check ($grid.BeginEdit()) 'Intent cell enters edit mode'
  $grid.UpdateLayout();$intent=$grid.Columns[2].GetCellContent($row);$intent.SelectedValue='available'
  $intent.GetBindingExpression([Windows.Controls.Primitives.Selector]::SelectedValueProperty).UpdateSource();$grid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Cell,$true)|Out-Null;$grid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Row,$true)|Out-Null
  Check ($row.id -eq '11111111-2222-3333-4444-555555555555' -and $row.intent -eq 'available') 'User edits commit GUID and intent into the assignment model'
  $script:Editor.auto.IsChecked=$true
  Render $script:Editor.window 'deployment'
  Click $script:Editor.save
 }catch{$script:journeyError=$_.Exception.Message+' (test line '+$_.InvocationInfo.ScriptLineNumber+')';$script:Editor.window.Close()}
})
$timer.Start();$null=$editWindow.ShowDialog();if($script:journeyError){throw $script:journeyError}
$saved=Read-UpdateConfiguration $config
Check ($saved.apps[0].groups[0].intent -eq 'available' -and $saved.apps[0].autoPublish) 'Save button persists the group edited through actual UI controls'
Check ($script:Console.controls.PublishButton.IsEnabled -and $script:Console.controls.PublishHintText.Visibility -eq 'Collapsed' -and [string]$script:Console.controls.PublishButton.Content -eq 'Publish to Intune (1 app)') 'Saved automatic application enables Publish to Intune and hides the hint'
function Find-Combo($parent){if($parent -is [Windows.Controls.ComboBox]){return $parent};for($i=0;$i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($parent);$i++){$found=Find-Combo ([Windows.Media.VisualTreeHelper]::GetChild($parent,$i));if($found){return $found}}}
function Set-RowManagement([string]$Mode){
 $grid=$script:Console.controls.ApplicationsGrid;$grid.UpdateLayout();$box=Find-Combo ($grid.Columns[4].GetCellContent($grid.Items[0]))
 if(-not $box){throw 'Real management list was not rendered'}
 $box.SelectedItem=$Mode;$mainWindow.UpdateLayout()
}
Set-RowManagement 'Check only'
Check (-not (Read-UpdateConfiguration $config).apps[0].autoPublish -and -not $script:Console.controls.PublishButton.IsEnabled) 'Management list persists Check only and disables Publish to Intune'
Set-RowManagement 'Automatic'
Check ((Read-UpdateConfiguration $config).apps[0].autoPublish -and $script:Console.controls.PublishButton.IsEnabled) 'Management list persists Automatic with a configured group'
$script:Console.document.apps[0].autoPublish=$false;$script:Console.document.apps[0].groups=@();Save-ConsoleDocument;Update-ConsoleApplications
Set-RowManagement 'Automatic'
Check (-not (Read-UpdateConfiguration $config).apps[0].autoPublish -and $script:Console.controls.StatusText.Text.Contains('group')) 'Automatic without a group is refused with a clear group message'
$script:Console.document.apps[0].groups=@([pscustomobject]@{id='11111111-2222-3333-4444-555555555555';intent='required';exclude=$false});Save-ConsoleDocument;Update-ConsoleApplications
Set-RowManagement 'Automatic'
Check ((Read-UpdateConfiguration $config).apps[0].autoPublish -and (Read-UpdateConfiguration $config).apps[0].groups.Count -eq 1) 'Adding a group then choosing Automatic persists both'
$ids=@([pscustomobject]@{id='11111111-2222-3333-4444-555555555555';displayName='Accounting'});$script:Console.controls.DirectoryGrid.ItemsSource=$ids;$script:Console.controls.DirectoryGrid.SelectedIndex=0
$priorClipboard=[Windows.Clipboard]::GetDataObject()
try{
 Click $script:Console.controls.CopyDirectoryIdButton
 Check ([Windows.Clipboard]::GetText() -eq $ids[0].id) 'Copy ID button copies the selected real directory row'
 Click $script:Console.controls.CopyCommandButton
 Check ([Windows.Clipboard]::GetText() -eq $script:Console.controls.TaskCommandBox.Text) 'Copy run command button copies the generated worker command'
}finally{if($priorClipboard){[Windows.Clipboard]::SetDataObject($priorClipboard,$true)}else{[Windows.Clipboard]::Clear()}}
function Select-ConsoleTaskPath {return (Join-Path $data 'task.xml')}
Click $script:Console.controls.ExportTaskButton
$task=[xml][IO.File]::ReadAllText((Join-Path $data 'task.xml'))
Check ($task.Task.Actions.Exec.Arguments.Contains('-Mode Publish')) 'Export button writes a real task XML with the current worker command'
function Open-ConsoleLogs($Folder){$script:openedLogFolder=$Folder}
Click $script:Console.controls.OpenLogsButton
Check ([IO.Directory]::Exists($script:openedLogFolder) -and $script:openedLogFolder -eq (Join-Path $data 'logs')) 'Open logs button creates and targets the correct folder'
$appId=$saved.apps[0].id
$report=@{at='2026-12-04T14:00:00Z';mode='Check';results=@(@{appId=$appId;app='Notepad++';status='Update available';sourceVersion='9.0';intuneVersion='8.0';detail='Fixture metadata'})}
[IO.File]::WriteAllText((Join-Path $data 'logs\run-journey.json'),($report|ConvertTo-Json -Depth 8))
Click $script:Console.controls.RefreshResultsButton
Check ($script:Console.controls.ApplicationsGrid.Items[0].progress.sourceVersion -eq '9.0') 'Refresh activity also refreshes source/Intune versions on the application list'
$script:Console.controls.ResultsGrid.SelectedIndex=0
Check ($script:Console.controls.OperationOutput.Text -eq 'Fixture metadata') 'Selecting an activity row displays its actual detail'
$script:Console.controls.MoreActionsExpander.IsExpanded=$true;$mainWindow.UpdateLayout();$height=$script:Console.controls.PublishButton.ActualHeight
foreach($name in @('SourceCheckButton','PrepareButton','PublishButton')){Check ($height -ge 36 -and $script:Console.controls[$name].ActualHeight -eq $height) ($name+' uses the same action height')}
function Confirm-ConsoleRemoval($Entry){return $true}
Click $script:Console.controls.RemoveAppButton
Check ((Read-UpdateConfiguration $config).apps.Count -eq 0 -and -not $script:Console.controls.PrepareButton.IsEnabled) 'Remove button persists removal and disables an empty run'
$mainWindow.Close();Write-Output ('Checks: '+$checks+'. Actual editing, persistence, clipboard and task export. Dialog choices and Explorer launch use fixtures; no network or deployment.');Write-Output ('Screenshots: '+$data)
