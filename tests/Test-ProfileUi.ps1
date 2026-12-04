[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-ProfileUi-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$script:checks=0
function Check($Condition,$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++;Write-Output ('PASS: '+$Name)}
function Invoke-ConsoleSafe([scriptblock]$Action){& $Action}
$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json;$document.apps=@()
$config=Join-Path $data 'apps.json';$null=Save-ConsoleConfiguration $document $config ''
$window=Initialize-ConsoleUi $root $config $data;$window.ShowActivated=$false;$window.Left=-10000;$window.Top=-10000;$window.Show()
try{
    $script:profileFile=Join-Path $root 'profiles\notepad.json'
    function Select-ConsoleProfileFile {return $script:profileFile}
    $script:Console.controls.ImportProfileButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    $read=Read-UpdateConfiguration $config
    Check ($read.apps.Count -eq 1 -and $script:Console.controls.ApplicationsGrid.Items.Count -eq 1) 'Actual Import JSON button persists a complete profile and refreshes the grid'
    Check (-not $read.apps[0].autoPublish -and -not $read.apps[0].groups.Count) 'Import button does not authorize deployment'
    $script:Console.controls.ImportProfileButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Check ((Read-UpdateConfiguration $config).apps.Count -eq 1) 'Repeat click does not duplicate the application'
    $script:profileFile='';$script:Console.controls.ImportProfileButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Check ((Read-UpdateConfiguration $config).apps.Count -eq 1) 'Cancelling file selection leaves configuration unchanged'
    Set-ConsoleBusy $true;Check (-not $script:Console.controls.ImportProfileButton.IsEnabled) 'Import is disabled during active processing';Set-ConsoleBusy $false
    $entry=Get-Content (Join-Path $root 'profiles\notepad.json') -Raw|ConvertFrom-Json
    $entry.source=[pscustomobject]@{type='evergreen';url='https://vendor.example.com/feed.json';versionField='Version';urlField='URI';hashField='SHA256';itemsPath='installers';select=[pscustomobject]@{Architecture='x64';Type='exe'}}
    $entry|Add-Member fallbackSources @([pscustomobject]@{type='github';url='https://github.com/notepad-plus-plus/notepad-plus-plus';assetPattern='npp.*.Installer.x64.exe'}) -Force
    $editWindow=New-ConsoleAppEditor $entry
    try{
        $roundtrip=Read-ConsoleEditorEntry;$normalized=Convert-UpdateApplication $roundtrip
        Check ($roundtrip.source.type -eq 'evergreen' -and $normalized.sourceSelection.Architecture -eq 'x64' -and $normalized.itemsPath -eq 'installers') 'Actual editor preserves array selection and Evergreen source settings'
        Check ($roundtrip.fallbackSources.Count -eq 1 -and $normalized.fallbackSources[0].sourceType -eq 'github') 'Editor preserves alternate provider configuration'
    }finally{$editWindow.Close()}
}finally{$window.Close()}
Write-Output ('Checks: '+$script:checks+'. Actual WPF events; file chooser replaced by a local fixture. No Graph request or installer execution.')
