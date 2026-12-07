[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Modern-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$checks=0
function Check($condition,$name){if(-not $condition){throw ('FAIL: '+$name)};$script:checks++;Write-Output ('PASS: '+$name)}
function Find-Visual($parent,[type]$type){
 if($parent -is $type){return $parent}
 for($i=0;$i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($parent);$i++){$found=Find-Visual ([Windows.Media.VisualTreeHelper]::GetChild($parent,$i)) $type;if($found){return $found}}
}
$config=Join-Path $data 'apps.json';$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json
$document.apps=@($document.apps[0]);$document.apps[0].enabled=$false;$document.apps[0].autoPublish=$false;$document.apps[0].groups=@()
$null=Save-ConsoleConfiguration $document $config ''
$window=Initialize-ConsoleUi $root $config $data;$window.ShowActivated=$false;$window.Left=-10000;$window.Top=-10000;$window.Show();$window.UpdateLayout()
Check ($script:Console.controls.TitleBar -is [Windows.Controls.Grid]) 'Separate product-name banner has been removed'
Check ($null -ne $window.Icon -and $window.Icon.PixelWidth -gt 0) 'Window has the bundled product icon'
Check ([IntuneAppAutomation.TaskbarIdentity]::Read() -eq 'IntuneAppAutomation.Desktop') 'Taskbar process uses the product identity instead of PowerShell'
Check ($script:Console.controls.Tabs.TabStripPlacement -eq 'Left') 'Compact sidebar replaces the old tab strip'
Check ($script:Console.controls.ApplicationsGrid.Columns[1].ActualWidth -ge 180) 'Application name column keeps a readable width'
Check ($script:Console.controls.EditAppButton.IsEnabled -and -not $script:Console.controls.SourceCheckButton.IsEnabled) 'First application is selected automatically; processing requires an enabled app'
$grid=$script:Console.controls.ApplicationsGrid;$grid.SelectedIndex=0;$window.UpdateLayout()
Check $script:Console.controls.EditAppButton.IsEnabled 'Selecting an application enables Configure'
function Click-Flag([int]$Column,[bool]$Value){
 $grid=$script:Console.controls.ApplicationsGrid;$grid.UpdateLayout()
 $content=$grid.Columns[$Column].GetCellContent($grid.Items[0]);$box=Find-Visual $content ([Windows.Controls.CheckBox])
 if(-not $box){throw 'Real checkbox was not rendered'}
 $box.IsChecked=$Value;$box.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
}
Click-Flag 0 $true
Check ((Read-UpdateConfiguration $config).apps[0].enabled -and $script:Console.controls.SourceCheckButton.IsEnabled) 'Actual Enabled checkbox click persists JSON and enables processing'
function Show-ConsoleDeploymentSetup($Entry){$script:deploymentSetupOpened=$true}
Click-Flag 4 $true
Check (-not (Read-UpdateConfiguration $config).apps[0].autoPublish -and $script:deploymentSetupOpened -and $script:Console.controls.StatusText.Text.Contains('group')) 'Auto update without a group opens deployment setup rather than silently reverting'
$script:Console.document.apps[0].groups=@([pscustomobject]@{id='11111111-2222-3333-4444-555555555555';intent='available'});Save-ConsoleDocument;$window.UpdateLayout()
Click-Flag 4 $true
Check ((Read-UpdateConfiguration $config).apps[0].autoPublish) 'Auto publish checkbox saves when a target is configured'
$script:Console.controls.AppSearchBox.Text='does-not-exist'
Check ($grid.Items.Count -eq 0 -and -not $script:Console.controls.EditAppButton.IsEnabled) 'Search filters rows and clears unavailable configuration actions'
$script:Console.controls.AppSearchBox.Text='';$window.UpdateLayout()
Set-ConsoleBusy $true;Check (-not $grid.IsEnabled) 'App toggles are disabled while a worker runs';Set-ConsoleBusy $false
Click-Flag 0 $false
Check (-not (Read-UpdateConfiguration $config).apps[0].enabled -and -not $script:Console.controls.PrepareButton.IsEnabled) 'Disabling the last app saves and prevents an empty packaging run'
# Check the real expanded geometry at wide and narrow window sizes.
$c=$script:Console.controls
foreach($size in @(@(800,660),@(1120,800))){
 $window.Width=$size[0];$window.Height=$size[1];$c.MoreActionsExpander.IsExpanded=$true;$window.UpdateLayout()
 $primaryBottom=$c.PrimaryActionsPanel.TranslatePoint([Windows.Point]::new(0,$c.PrimaryActionsPanel.ActualHeight),$window)
 $secondaryTop=$c.SecondaryActionsPanel.TranslatePoint([Windows.Point]::new(0,0),$window)
 Check ($secondaryTop.Y -ge $primaryBottom.Y -and [Math]::Abs($secondaryTop.X-$primaryBottom.X) -lt 2) ('More actions expand below and align with primary buttons at '+$size[0])
 foreach($column in $c.ApplicationsGrid.Columns){Check ($column.ActualWidth -ge $column.MinWidth) ('Table keeps readable '+$column.Header+' column at '+$size[0])}
 if($size[0] -eq 800){
  $viewer=Find-Visual $c.ApplicationsGrid ([Windows.Controls.ScrollViewer])
  $c.ApplicationsGrid.ScrollIntoView($c.ApplicationsGrid.Items[0],$c.ApplicationsGrid.Columns[8]);$viewer.ScrollToRightEnd()
  $null=$window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle);$window.UpdateLayout()
  Check ($viewer.HorizontalOffset -gt 0 -and $viewer.ComputedHorizontalScrollBarVisibility -eq 'Visible') 'Narrow table scrolls horizontally to its last result column'
 }
}
$c.MoreActionsExpander.IsExpanded=$false;$window.UpdateLayout();Check (-not $c.SecondaryActionsPanel.IsVisible) 'Collapsing More hides additional actions'
$window.Width=1120;$window.Height=800;$c.MoreActionsExpander.IsExpanded=$true
# Render the actual interface, not a mockup.
$window.UpdateLayout();$bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$window.ActualWidth,[int]$window.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32);$bitmap.Render($window)
$encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new();$encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap));$path=Join-Path $data 'modern-ui.png';$stream=[IO.File]::Create($path);try{$encoder.Save($stream)}finally{$stream.Dispose()}
foreach($size in @(@(800,560),@(1120,760))){$window.Width=$size[0];$window.Height=$size[1];$window.UpdateLayout();foreach($tab in 0..3){$script:Console.controls.Tabs.SelectedIndex=$tab;$window.UpdateLayout();Check ($script:Console.controls.Tabs.ActualHeight -gt 250) ('Layout remains usable at '+$size[0]+'x'+$size[1]+' / tab '+$tab)}}
$window.Close();Write-Output ('Checks: '+$checks+'. No Graph requests or deployment.');Write-Output ('Screenshot: '+$path)
