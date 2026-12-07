function Get-ConsoleWindowsTheme {
    try{if((Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0){return 'Dark'}}catch{}
    return 'Light'
}
function Set-ConsoleTheme([string]$Choice,[switch]$Save){
    if($Choice -notin @('Windows','Dark','Light')){throw 'Theme must be Windows, Dark or Light.'}
    $effective=if($Choice -eq 'Windows'){Get-ConsoleWindowsTheme}else{$Choice}
    $palette=if($effective -eq 'Dark'){
        @{Canvas='#171717';Sidebar='#1C1C1C';Surface='#202020';Field='#292929';Hover='#333333';Selected='#173653';Border='#404040';Text='#F4F4F4';Muted='#BBBBBB';Accent='#60A5FA';AccentText='#071A31';Positive='#79DDD2';Warning='#F4C47A';Danger='#FF91A1';Toggle='#777777'}
    }else{
        @{Canvas='#F7F7F7';Sidebar='#EEEEEE';Surface='#FFFFFF';Field='#FFFFFF';Hover='#EAEAEA';Selected='#E5F0FB';Border='#CCCCCC';Text='#161616';Muted='#595959';Accent='#0067C0';AccentText='#FFFFFF';Positive='#08776E';Warning='#945C07';Danger='#B82744';Toggle='#858585'}
    }
    foreach($key in $palette.Keys){$brush=[Windows.Media.SolidColorBrush]::new([Windows.Media.ColorConverter]::ConvertFromString($palette[$key]));$script:Console.window.Resources['Ui'+$key]=$brush}
    $script:Console.theme=$Choice;$script:Console.effectiveTheme=$effective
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
