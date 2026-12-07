[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Home-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$script:checks=0
function Check($Condition,$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++;Write-Output ('PASS: '+$Name)}
function Find-Visual($parent,[type]$type){if($parent -is $type){return $parent};for($i=0;$i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($parent);$i++){$found=Find-Visual ([Windows.Media.VisualTreeHelper]::GetChild($parent,$i)) $type;if($found){return $found}}}
function Find-Text($parent,$text){if($parent -is [Windows.Controls.TextBlock] -and $parent.Text -eq $text -and $parent.IsVisible){return $parent};for($i=0;$i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($parent);$i++){$found=Find-Text ([Windows.Media.VisualTreeHelper]::GetChild($parent,$i)) $text;if($found){return $found}}}
function Render($window,$name){$window.UpdateLayout();$image=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$window.ActualWidth,[int]$window.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32);$image.Render($window);$encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new();$encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($image));$stream=[IO.File]::Create((Join-Path $data ($name+'.png')));try{$encoder.Save($stream)}finally{$stream.Dispose()}}
$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json
$document.apps=@($document.apps|Select-Object -First 2);foreach($entry in $document.apps){$entry.enabled=$false;$entry.autoPublish=$false;$entry.groups=@()}
$config=Join-Path $data 'apps.json';$null=Save-ConsoleConfiguration $document $config ''
$window=Initialize-ConsoleUi $root $config $data;$window.WindowStartupLocation='Manual';$window.ShowActivated=$false;$window.Left=-10000;$window.Top=-10000;$window.Show();$window.UpdateLayout();$c=$script:Console.controls
Check ($c.ApplicationsGrid.Items.Count -eq 2) 'Fixture reproduces Notepad++ and Firefox together'
foreach($size in @(@(1120,760),@(900,620),@(800,540),@(780,500))){
 $window.Width=$size[0];$window.Height=$size[1]
 foreach($expanded in @($false,$true)){
  $c.MoreActionsExpander.IsExpanded=$expanded;$window.UpdateLayout();$null=$window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle);$window.UpdateLayout()
  $grid=$c.ApplicationsGrid;$viewer=Find-Visual $grid ([Windows.Controls.ScrollViewer]);$second=$grid.ItemContainerGenerator.ContainerFromIndex(1)
  Check ($null -ne $second -and $viewer.ComputedVerticalScrollBarVisibility -ne 'Visible' -and $second.TranslatePoint([Windows.Point]::new(0,$second.ActualHeight),$grid).Y -le $grid.ActualHeight-10) ('Both apps fit without list scrolling at '+$size[0]+'x'+$size[1]+' / More '+$expanded)
  $secondBottom=$second.TranslatePoint([Windows.Point]::new(0,$second.ActualHeight),$window)
  Check ($secondBottom.Y -lt $window.ActualHeight-34) ('Firefox is fully visible on the home page at '+$size[0]+'x'+$size[1]+' / More '+$expanded)
  $c.ApplicationsViewport.ScrollToBottom();$null=$window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle);$window.UpdateLayout()
  $lastButton=if($expanded){$c.ReconcileButton}else{$c.PublishButton}
  $bottom=$lastButton.TranslatePoint([Windows.Point]::new(0,$lastButton.ActualHeight),$window)
  Check ($bottom.Y -lt $window.ActualHeight-34 -and $bottom.Y -gt 40) ('Bottom actions remain accessible after page scrolling at '+$size[0]+'x'+$size[1]+' / More '+$expanded)
  $c.ApplicationsViewport.ScrollToTop();$null=$window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle)
 }
}
$window.Width=1120;$window.Height=800;$c.MoreActionsExpander.IsExpanded=$false;$window.UpdateLayout()
$before=$c.AppListDetailsLayout.RowDefinitions[0].ActualHeight
function Resize-ByKey($key){$args=[Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice,[Windows.PresentationSource]::FromVisual($window),[Environment]::TickCount,$key);$args.RoutedEvent=[Windows.Input.Keyboard]::KeyDownEvent;$c.AppListSplitter.RaiseEvent($args);$window.UpdateLayout()}
Resize-ByKey ([Windows.Input.Key]::Down)
Check ($c.AppListDetailsLayout.RowDefinitions[0].ActualHeight -gt $before) 'Divider keyboard action expands the application list'
Resize-ByKey ([Windows.Input.Key]::Up)
Check ([Math]::Abs($c.AppListDetailsLayout.RowDefinitions[0].ActualHeight-$before) -lt 1) 'Divider shrinks the application list back'
Check ($c.ApplicationsGrid.CanUserResizeColumns) 'Table columns remain user-resizable'
Check ($c.AppDetailsViewport.ComputedVerticalScrollBarVisibility -ne 'Visible') 'Default details panel fits its text without an unnecessary scrollbar'
$c.ThemeBox.SelectedItem='Windows';$window.UpdateLayout();$label=Find-Text $c.ThemeBox 'Windows';$origin=$label.TranslatePoint([Windows.Point]::new(0,0),$c.ThemeBox)
Check ($label.ActualHeight -gt 0 -and $origin.Y -ge 0 -and $origin.Y+$label.ActualHeight -le $c.ThemeBox.ActualHeight -and $origin.X+$label.ActualWidth -lt $c.ThemeBox.ActualWidth-20) 'Appearance selector renders Windows fully without clipping or arrow overlap'
foreach($mode in @('Dark','Light')){
 Set-ConsoleTheme $mode;$c.MoreActionsExpander.IsExpanded=$true;$window.UpdateLayout()
 $accent=$window.Resources['UiAccent'].Color
 Check ($accent.B -gt $accent.R -and $accent.B -gt $accent.G) ('Windows 11 blue accent applied in '+$mode)
 Render $window ('home-'+$mode.ToLowerInvariant())
}
$window.Close();Write-Output ('Checks: '+$script:checks+'. Real WPF layout and splitter actions; no network, installer or Intune mutation. Screenshots: '+$data)
