#requires -Version 5.1
[CmdletBinding()]
param([string]$ConfigPath='',[string]$StateDirectory='',[switch]$SmokeTest)
$ErrorActionPreference='Stop'
try{
    . (Join-Path $PSScriptRoot 'lib\Delivery.ps1')
    Assert-UpdateDelivery $PSScriptRoot
    if(-not $ConfigPath){$ConfigPath=Join-Path $PSScriptRoot 'apps.json'}
    if(-not $StateDirectory){$StateDirectory=Join-Path $PSScriptRoot 'state'}
    if([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA'){throw 'Start with Start-IntuneAutomation.cmd or powershell.exe -STA -File Start-IntuneAutomation.ps1.'}
    $engine=Join-Path $PSScriptRoot 'engine'
    foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
    . (Join-Path $PSScriptRoot 'lib\Reporting.ps1')
    . (Join-Path $PSScriptRoot 'lib\Reporting.Mail.ps1')
    . (Join-Path $PSScriptRoot 'lib\Runner.ps1')
    . (Join-Path $PSScriptRoot 'lib\Console.Model.ps1')
    . (Join-Path $PSScriptRoot 'lib\Console.Ui.ps1')
    Initialize-AF $engine ([IO.Path]::GetFullPath($StateDirectory))
    $window=Initialize-ConsoleUi $PSScriptRoot ([IO.Path]::GetFullPath($ConfigPath)) $script:AppForgeRoot
    if($SmokeTest){
        $window.ShowActivated=$false;$window.Left=-10000;$window.Top=-10000;$window.Show();$window.UpdateLayout()
        $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$window.ActualWidth,[int]$window.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32);$bitmap.Render($window)
        $encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new();$encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
        $stream=[IO.File]::Create((Join-Path $StateDirectory 'portable-ui.png'));try{$encoder.Save($stream)}finally{$stream.Dispose();$window.Close()}
        Write-Output 'Portable WPF startup and rendering succeeded. No authentication, download or publication performed.'
    }else{$window.ShowDialog()|Out-Null}
}catch{
    if($SmokeTest){Write-Error $_.Exception.Message -ErrorAction Continue;exit 1}
    Add-Type -AssemblyName PresentationFramework
    [Windows.MessageBox]::Show($_.Exception.Message,'Intune App Automation','OK','Error')|Out-Null
    exit 1
}
