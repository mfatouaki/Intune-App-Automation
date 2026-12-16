function Get-ConsoleWindowsTheme {
    try{if((Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0){return 'Dark'}}catch{}
    return 'Light'
}
function Set-ConsoleTheme([string]$Choice,[switch]$Save){
    if($Choice -notin @('Windows','Dark','Light')){throw 'Theme must be Windows, Dark or Light.'}
    $effective=if($Choice -eq 'Windows'){Get-ConsoleWindowsTheme}else{$Choice}
    $palette=if($effective -eq 'Dark'){
        @{Canvas='#141516';Sidebar='#1A1C1E';Surface='#1D1F21';Field='#24272A';Hover='#2D3135';Selected='#23313F';Border='#373C41';Text='#F4F6F8';Muted='#B5C0CC';Accent='#60A5FA';AccentText='#071A31';Positive='#60A5FA';Warning='#F4C47A';Danger='#FF91A1';Toggle='#788390'}
    }else{
        @{Canvas='#F7F7F7';Sidebar='#EEEEEE';Surface='#FFFFFF';Field='#FFFFFF';Hover='#EAEAEA';Selected='#E5F0FB';Border='#CCCCCC';Text='#161616';Muted='#595959';Accent='#0067C0';AccentText='#FFFFFF';Positive='#0067C0';Warning='#945C07';Danger='#B82744';Toggle='#858585'}
    }
    foreach($key in $palette.Keys){$brush=[Windows.Media.SolidColorBrush]::new([Windows.Media.ColorConverter]::ConvertFromString($palette[$key]));$script:Console.window.Resources['Ui'+$key]=$brush}
    $script:Console.theme=$Choice;$script:Console.effectiveTheme=$effective
    if($script:Console['connectionState']){Update-ConsoleConnectionBadge}
    if($script:Console['uiReady']){Update-ConsoleApplications}
    if($Save){[IO.File]::WriteAllText((Join-Path $script:Console.state 'appearance.json'),(@{theme=$Choice}|ConvertTo-Json))}
}
function Initialize-ConsoleTheme {
    $choice='Windows';$file=Join-Path $script:Console.state 'appearance.json'
    try{if([IO.File]::Exists($file)){$saved=[IO.File]::ReadAllText($file)|ConvertFrom-Json;if($saved.theme -in @('Windows','Dark','Light')){$choice=$saved.theme}}}catch{}
    Set-ConsoleTheme $choice
    $script:Console.controls.ThemeBox.SelectedItem=$choice
    $script:Console.controls.ThemeBox.Add_SelectionChanged({if($script:Console.controls.ThemeBox.SelectedItem){Set-ConsoleTheme ([string]$script:Console.controls.ThemeBox.SelectedItem) -Save}})
    $timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[TimeSpan]::FromSeconds(2)
    $timer.Add_Tick({if($script:Console.theme -eq 'Windows' -and (Get-ConsoleWindowsTheme) -ne $script:Console.effectiveTheme){Set-ConsoleTheme Windows}})
    $script:Console.themeTimer=$timer;$timer.Start()
    $script:Console.window.Add_Closed({$script:Console.themeTimer.Stop()})
}
