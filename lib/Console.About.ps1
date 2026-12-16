# About page: local read-only facts. Links open only when the user clicks them; nothing is checked online.
$script:AboutProjectUrl='https://github.com/mfatouaki/Intune-App-Automation'
$script:AboutDocsUrl='https://mehdifatouaki.com/projects/intune-app-automation/'
function Get-ConsoleAboutVersion {
    if(-not (Get-Variable IntuneAppAutomationVersion -Scope Script -ValueOnly -ErrorAction SilentlyContinue)){. (Join-Path $script:Console.root 'lib\Delivery.ps1')}
    return [string]$script:IntuneAppAutomationVersion
}
function Get-ConsoleAboutWindows {
    try{
        $key=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        $build=[int]$key.CurrentBuildNumber
        # ProductName still says "Windows 10" on Windows 11; the build number is authoritative.
        $name=$(if($build -ge 22000){'Windows 11'}else{'Windows 10'})
        return ($name+' '+[string]$key.DisplayVersion+' (build '+$build+'.'+[string]$key.UBR+')').Replace('  ',' ')
    }catch{return [Environment]::OSVersion.VersionString}
}
function Get-ConsoleAboutFacts {
    $root=$script:Console.root
    $graph=Join-Path $root 'engine\tools\PowerShellModules\Microsoft.Graph.Authentication'
    $graphVersion=@(if([IO.Directory]::Exists($graph)){[IO.Directory]::GetDirectories($graph)|ForEach-Object{[IO.Path]::GetFileName($_)}}) -join ', '
    $packager=''
    try{$packager=[string](Get-AppForgeProperty (Get-AFConfig).tools 'intuneWinAppUtil' '')}catch{}
    $notifications=@(foreach($entry in @($script:Console.document.apps)){if(Get-AppForgeProperty (Get-AppForgeProperty $entry 'userExperience' $null) 'enabled' $false){$entry}}).Count
    return [ordered]@{
        Version=Get-ConsoleAboutVersion
        PowerShell=[string]$PSVersionTable.PSVersion+' ('+$(if([Environment]::Is64BitProcess){'64-bit'}else{'32-bit'})+')'
        Windows=Get-ConsoleAboutWindows
        Graph=$(if($graphVersion){$graphVersion+' (bundled)'}else{'Not found'})
        Packager=$(if($packager -and [IO.File]::Exists($packager)){'Configured'}else{'Not configured'})
        Notifications=$(if($notifications){'Enabled for '+$notifications+' application(s)'}else{'Off'})
    }
}
function Update-ConsoleAbout {
    $controls=$script:Console.controls;$facts=Get-ConsoleAboutFacts
    $controls.AboutVersionText.Text='Version '+$facts.Version
    $controls.AboutPowerShellText.Text=$facts.PowerShell
    $controls.AboutWindowsText.Text=$facts.Windows
    $controls.AboutRootText.Text=$script:Console.root
    $controls.AboutStateText.Text=$script:Console.state
    $controls.AboutGraphText.Text=$facts.Graph
    $controls.AboutPackagerText.Text=$facts.Packager
    $controls.AboutNotificationText.Text=$facts.Notifications
    $controls.AboutCopyButton.Content='Copy details'
}
function Get-ConsoleAboutReport {
    # Support text for public issues: no folders (they contain the user name), tenant or credential data.
    $facts=Get-ConsoleAboutFacts
    return (@('Intune App Automation '+$facts.Version,'PowerShell: '+$facts.PowerShell,'Windows: '+$facts.Windows,'Microsoft Graph module: '+$facts.Graph,'Microsoft packaging tool: '+$facts.Packager,'User notifications: '+$facts.Notifications) -join "`r`n")
}
function Open-ConsoleAboutLink([string]$Path) {
    Open-ConsoleAboutUrl ($script:AboutProjectUrl+$Path)
}
function Get-ConsoleInstalledBrowser {
    # Browsers registered with Windows, current user first. Internet Explorer is skipped.
    foreach($hive in 'HKCU:','HKLM:'){
        foreach($key in @(Get-ChildItem -LiteralPath ($hive+'\SOFTWARE\Clients\StartMenuInternet') -ErrorAction SilentlyContinue)){
            if($key.PSChildName -eq 'IEXPLORE.EXE'){continue}
            $command=[string](Get-ItemProperty -LiteralPath (Join-Path $key.PSPath 'shell\open\command') -ErrorAction SilentlyContinue).'(default)'
            $exe=$(if($command -match '^"([^"]+)"'){$Matches[1]}else{($command -split ' ')[0]})
            if($exe -and $exe.EndsWith('.exe',[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists($exe)){return $exe}
        }
    }
}
function Open-ConsoleAboutUrl([string]$Url) {
    # Fixed HTTPS URLs only. When Windows has no working browser for web links, copy the link instead of failing silently.
    try{$info=[Diagnostics.ProcessStartInfo]::new($Url);$info.UseShellExecute=$true;[Diagnostics.Process]::Start($info)|Out-Null}
    catch [ComponentModel.Win32Exception]{
        # The default browser setting can point to a browser that was removed; try another installed browser first.
        $browser=Get-ConsoleInstalledBrowser
        if($browser){Start-Process -FilePath $browser -ArgumentList (Get-ConsoleWindowsArgument $Url)|Out-Null;return}
        [Windows.Clipboard]::SetText($Url)
        throw ('Windows could not open your browser, so the link was copied to the clipboard:'+[Environment]::NewLine+$Url+[Environment]::NewLine+[Environment]::NewLine+'To fix it, choose your browser for HTTPS in Settings > Apps > Default apps.')
    }
}
function Open-ConsoleAboutDocument([string]$Name,[string]$Fallback) {
    $path=Join-Path $script:Console.root $Name
    if([IO.File]::Exists($path)){Start-Process notepad.exe -ArgumentList (Get-ConsoleWindowsArgument $path)|Out-Null}else{Open-ConsoleAboutLink $Fallback}
}
function Initialize-ConsoleAbout {
    $controls=$script:Console.controls
    $logo=Join-Path $script:Console.root 'assets\app.png'
    if([IO.File]::Exists($logo)){$bitmap=[Windows.Media.Imaging.BitmapImage]::new();$bitmap.BeginInit();$bitmap.CacheOption='OnLoad';$bitmap.UriSource=[uri]$logo;$bitmap.EndInit();$bitmap.Freeze();$controls.AboutLogo.Source=$bitmap}
    $controls.VersionButton.Content='Intune App Automation '+(Get-ConsoleAboutVersion)
    $controls.VersionButton.Add_Click({$script:Console.controls.Tabs.SelectedIndex=5})
    $controls.Tabs.Add_SelectionChanged({if($_.OriginalSource -eq $script:Console.controls.Tabs -and $script:Console.controls.Tabs.SelectedIndex -eq 5){Invoke-ConsoleSafe {Update-ConsoleAbout}}})
    $controls.AboutProjectButton.Add_Click({Invoke-ConsoleSafe {Open-ConsoleAboutLink ''}})
    $controls.AboutDocsButton.Add_Click({Invoke-ConsoleSafe {Open-ConsoleAboutUrl $script:AboutDocsUrl}})
    $controls.AboutIssueButton.Add_Click({Invoke-ConsoleSafe {Open-ConsoleAboutLink '/issues'}})
    $controls.AboutReleasesButton.Add_Click({Invoke-ConsoleSafe {Open-ConsoleAboutLink '/releases'}})
    $controls.AboutLicenseButton.Add_Click({Invoke-ConsoleSafe {Open-ConsoleAboutDocument 'LICENSE' '/blob/main/LICENSE'}})
    $controls.AboutNoticesButton.Add_Click({Invoke-ConsoleSafe {Open-ConsoleAboutDocument 'THIRD-PARTY-NOTICES.md' '/blob/main/THIRD-PARTY-NOTICES.md'}})
    $controls.AboutStateFolderButton.Add_Click({Invoke-ConsoleSafe {Open-ConsoleLogs $script:Console.state}})
    $controls.AboutCopyButton.Add_Click({Invoke-ConsoleSafe {[Windows.Clipboard]::SetText((Get-ConsoleAboutReport));$script:Console.controls.AboutCopyButton.Content='Copied';$script:Console.controls.StatusText.Text='Application details copied.'}})
    Update-ConsoleAbout
}
