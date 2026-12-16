# View construction only: no engine initialization, compiler, credentials or network.
function Read-ConsoleView([string]$Path) {
    $xml=[IO.File]::ReadAllText($Path)
    $context=[Windows.Markup.ParserContext]::new()
    $context.BaseUri=[uri]([IO.Path]::GetDirectoryName($Path)+[IO.Path]::DirectorySeparatorChar)
    $view=[Windows.Markup.XamlReader]::Parse($xml,$context)
    $layout=[xml]$xml;$manager=[Xml.XmlNamespaceManager]::new($layout.NameTable)
    $manager.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml')
    $manager.AddNamespace('p','http://schemas.microsoft.com/winfx/2006/xaml/presentation')
    $controls=@{}
    foreach($node in $layout.SelectNodes('//*[@x:Name and not(ancestor::p:ControlTemplate) and not(ancestor::p:DataTemplate)]',$manager)){
        $name=$node.GetAttribute('Name','http://schemas.microsoft.com/winfx/2006/xaml')
        $controls[$name]=$view.FindName($name)
        if(-not $controls[$name]){throw ('Missing UI control: '+$name)}
    }
    return @{view=$view;controls=$controls}
}
function New-ConsoleShell([string]$Root) {
    $result=Read-ConsoleView (Join-Path $Root 'console\Portable.xaml')
    $window=$result.view
    $window.Width=[Math]::Min(1440,[Windows.SystemParameters]::WorkArea.Width-24)
    $window.Height=[Math]::Min(900,[Windows.SystemParameters]::WorkArea.Height-24)
    $window.MinWidth=[Math]::Min(920,$window.Width);$window.MinHeight=[Math]::Min(620,$window.Height)
    foreach($pair in @(@('assets\app.png','BrandMark'),@('assets\app.ico','Icon'))){
        $path=Join-Path $Root $pair[0]
        if([IO.File]::Exists($path)){
            $bitmap=[Windows.Media.Imaging.BitmapImage]::new();$bitmap.BeginInit();$bitmap.CacheOption='OnLoad';$bitmap.UriSource=[uri]$path;$bitmap.EndInit();$bitmap.Freeze()
            if($pair[1] -eq 'Icon'){$window.Icon=$bitmap}else{$result.controls[$pair[1]].Source=$bitmap}
        }
    }
    return $result
}
function Initialize-ConsoleNavigation {
    foreach($name in @('ApplicationsNav','ConnectionNav','ActivityNav','ReportingNav','AutomationNav','AboutNav')){
        $script:Console.controls[$name].Add_Checked({$script:Console.controls.Tabs.SelectedIndex=[int]$this.Tag})
    }
    $script:Console.controls.Tabs.Add_SelectionChanged({
        if($_.OriginalSource -ne $script:Console.controls.Tabs){return}
        $names=@('ApplicationsNav','ConnectionNav','ActivityNav','ReportingNav','AutomationNav','AboutNav')
        $script:Console.controls[$names[$script:Console.controls.Tabs.SelectedIndex]].IsChecked=$true
        if($script:Console.controls.Tabs.SelectedIndex -eq 3 -and $script:Console.reportingReady){Update-ConsoleReporting}
    })
}

function Initialize-ConsoleWindowControls {
    $controls=$script:Console.controls;$window=$script:Console.window
    $window.Add_LayoutUpdated({Update-ConsoleHomeLayout})
    $controls.MoreActionsExpander.Add_Expanded({
        $null=$script:Console.window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded,[Action]{
            if($script:Console.controls.MoreActionsExpander.IsExpanded -and $script:Console.controls.HomeSurface.IsVisible){
                Update-ConsoleHomeLayout
                $script:Console.controls.MoreActionsExpander.BringIntoView()
            }
        })
    })
    $controls.TitleBar.Add_MouseLeftButtonDown({
        $node=$_.OriginalSource
        while($node -is [Windows.Media.Visual]){if($node -is [Windows.Controls.Primitives.ButtonBase]){return};$node=[Windows.Media.VisualTreeHelper]::GetParent($node)}
        if($_.ClickCount -eq 2){Switch-ConsoleWindowState}else{$script:Console.window.DragMove()}
    })
    $controls.MinimizeButton.Add_Click({$script:Console.window.WindowState='Minimized'})
    $controls.MaximizeButton.Add_Click({Switch-ConsoleWindowState})
    $controls.CloseButton.Add_Click({$script:Console.window.Close()})
    $window.Add_Closing({if($script:Console.busy){$_.Cancel=$true;$script:Console.controls.StatusText.Text='Wait for the current operation before closing.'}})
    $window.Add_PreviewKeyDown({if($script:Wizard -and $_.Key -eq 'Escape' -and -not $script:Console.busy){Close-ConsoleAddWizard;$_.Handled=$true}})
    $window.Add_Closed({if($script:Wizard -and -not $script:Console.busy){Close-ConsoleAddWizard}})
}
function Update-ConsoleHomeLayout {
    $surface=$script:Console.controls.HomeSurface
    if(-not $surface.IsVisible){return}
    # Keep the table bounded; scroll the page when wrapped actions no longer fit.
    $minimum=$surface.RowDefinitions[2].MinHeight
    foreach($index in @(0,1,3)){$minimum+=$surface.RowDefinitions[$index].ActualHeight}
    $minimum=[Math]::Ceiling($minimum)
    if([Math]::Abs($surface.MinHeight-$minimum) -ge 1){$surface.MinHeight=$minimum}
}
function Switch-ConsoleWindowState {
    $window=$script:Console.window
    if($window.WindowState -eq 'Maximized'){$window.WindowState='Normal'}else{$window.MaxHeight=[Windows.SystemParameters]::WorkArea.Height;$window.WindowState='Maximized'}
}
