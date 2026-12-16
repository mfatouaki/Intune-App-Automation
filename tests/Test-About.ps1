[CmdletBinding()]
param()
# Real WPF About page and footer. Links and clipboard are replaced: no browser, network or Intune call.
$ErrorActionPreference='Stop'
if([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA'){throw 'Run with powershell.exe -NoProfile -STA -File.'}
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Reporting','Reporting.Mail','Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-About-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$script:checks=0
function Check($Condition,$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++;Write-Output ('PASS: '+$Name)}
function Open-ConsoleAboutLink([string]$Path){$script:opened+=@($script:AboutProjectUrl+$Path)}; function Open-ConsoleAboutUrl([string]$Url){$script:opened+=@($Url)}
function Start-Process{param($FilePath,$ArgumentList)$script:started+=@([string]$FilePath+' '+[string]$ArgumentList)}
$script:opened=@();$script:started=@()
$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json
foreach($entry in $document.apps){$entry.enabled=$false;$entry.autoPublish=$false;$entry.groups=@()}
$document.connection.tenantId='11111111-2222-3333-4444-555555555555'
$config=Join-Path $data 'apps.json';$null=Save-ConsoleConfiguration $document $config ''
$window=Initialize-ConsoleUi $root $config $data;$window.ShowActivated=$false;$window.Left=-10000;$window.Top=-10000;$window.Show();$window.UpdateLayout();$c=$script:Console.controls
. (Join-Path $root 'lib\Delivery.ps1')
$version=$script:IntuneAppAutomationVersion
Check ($version -match '^\d+\.\d+\.\d+(-[0-9A-Za-z.]+)?$') 'Version is a single semantic version'
Check ([string]$c.VersionButton.Content -ceq ('Intune App Automation '+$version)) 'Footer shows the product name and version instead of a personal name'
$c.VersionButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent));$window.UpdateLayout()
Check ($c.Tabs.SelectedIndex -eq 5 -and $c.AboutNav.IsChecked) 'Footer version opens About and selects its navigation item'
$c.ApplicationsNav.IsChecked=$true;Check ($c.Tabs.SelectedIndex -eq 0) 'Navigation still returns to Applications'
$c.AboutNav.IsChecked=$true;Check ($c.Tabs.SelectedIndex -eq 5) 'About navigation item selects the About page'
Check ($c.AboutVersionText.Text -ceq ('Version '+$version)) 'About header shows the version'
Check ($c.AboutPowerShellText.Text -match '^5\.1|^7' -and $c.AboutWindowsText.Text -match '^Windows') 'Environment facts are populated'
Check ($c.AboutGraphText.Text -match '2\.25\.0') 'Bundled Graph module version is detected locally'
Check ($c.AboutPackagerText.Text -in @('Configured','Not configured') -and $c.AboutNotificationText.Text -ceq 'Off') 'Component states reflect local configuration'
Check ($c.AboutStateText.Text -ceq $data -and $null -ne $c.AboutLogo.Source) 'State folder and logo are shown'
foreach($pair in @(@('AboutProjectButton',''),@('AboutIssueButton','/issues'),@('AboutReleasesButton','/releases'))){
 $c[$pair[0]].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
 Check ($script:opened[-1] -ceq ($script:AboutProjectUrl+$pair[1])) ($pair[0]+' opens only the fixed project URL')
}
Check ($script:AboutProjectUrl -match '^https://github\.com/') 'Project URL is HTTPS GitHub'
$c.AboutDocsButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
Check ($script:opened[-1] -ceq $script:AboutDocsUrl -and $script:AboutDocsUrl -match '^https://') 'Documentation opens only the fixed HTTPS guide URL'
$c.AboutLicenseButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
Check ($script:started[-1] -match '^notepad\.exe .*LICENSE') 'Licence opens the local file in Notepad'
$report=Get-ConsoleAboutReport
Check ($report -match ('^Intune App Automation '+[regex]::Escape($version)) -and $report -match 'PowerShell: ') 'Copied details include version and environment'
Check ($report -notmatch '11111111-2222' -and $report -notmatch [regex]::Escape($data) -and $report -notmatch [regex]::Escape($root) -and $report -notmatch [regex]::Escape($env:USERNAME)) 'Copied details exclude tenant ID, folders and user name'
foreach($mode in @('Dark','Light')){Set-ConsoleTheme $mode;$window.UpdateLayout();$image=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$window.ActualWidth,[int]$window.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32);$image.Render($window);$encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new();$encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($image));$stream=[IO.File]::Create((Join-Path $data ('about-'+$mode.ToLowerInvariant()+'.png')));try{$encoder.Save($stream)}finally{$stream.Dispose()}}
$window.Close();Write-Output ('Checks: '+$script:checks+'. Real WPF About page; links and clipboard not used. Screenshots: '+$data)
