. (Join-Path $PSScriptRoot 'Console.UserExperience.ps1')
. (Join-Path $PSScriptRoot 'Console.Theme.ps1')
. (Join-Path $PSScriptRoot 'Console.Catalogue.ps1')
. (Join-Path $PSScriptRoot 'Console.CatalogueWorker.ps1')
. (Join-Path $PSScriptRoot 'Catalogue.Api.ps1')
. (Join-Path $PSScriptRoot 'Console.Workflow.ps1')
. (Join-Path $PSScriptRoot 'Console.TrustUi.ps1')
. (Join-Path $PSScriptRoot 'Console.ComplexUi.ps1')
. (Join-Path $PSScriptRoot 'Console.SafetyUi.ps1')
. (Join-Path $PSScriptRoot 'Console.Shell.ps1')
. (Join-Path $PSScriptRoot 'Console.Applications.ps1')
. (Join-Path $PSScriptRoot 'Console.ConnectionUi.ps1')
. (Join-Path $PSScriptRoot 'Console.Editor.ps1')
. (Join-Path $PSScriptRoot 'Console.Dependencies.ps1')
. (Join-Path $PSScriptRoot 'Console.Wizard.ps1')
. (Join-Path $PSScriptRoot 'Console.Operations.ps1')
. (Join-Path $PSScriptRoot 'Console.Reporting.ps1')
. (Join-Path $PSScriptRoot 'Console.About.ps1')
function Initialize-ConsoleUi([string]$Root,[string]$Config,[string]$State){
    # Give the WPF process its own taskbar identity rather than PowerShell's group.
    if(-not ('IntuneAppAutomation.TaskbarIdentity' -as [type])){Add-Type -Path (Join-Path $Root 'lib\TaskbarIdentity.cs')}
    [IntuneAppAutomation.TaskbarIdentity]::Apply()
    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml
    $shell=New-ConsoleShell $Root;$window=$shell.view;$controls=$shell.controls
    $document=Read-UpdateConfiguration $Config
    $bundled=Get-AFBundledProfiles
    $readyProfiles=@(foreach($raw in $bundled){try{$profile=Convert-AFApp $raw;if((Get-AFAppSetupState $profile).readyToPrepare){$profile}}catch{}})
    $script:Wizard=$null
    $script:Console=@{window=$window;controls=$controls;root=$Root;config=$Config;state=$State;document=$document;stamp=(Get-ConsoleConfigurationStamp $Config);profiles=$readyProfiles;busy=$false;operation=$null;actionNames=@('CatalogueButton','ImportProfileButton','AddAppButton','EditAppButton','RemoveAppButton','SourceCheckButton','CheckButton','PrepareButton','PublishButton','ReconcileButton','SaveConnectionButton','ConnectionButton','GroupsButton','IntuneAppsButton','ExportTaskButton','SaveTrustPolicyButton','SaveReportingButton')}
    Initialize-ConsoleNavigation
    Initialize-ConsoleTheme
    $script:Console.catalogueStamp=Get-ConsoleConfigurationStamp (Get-CatalogueStorePath $State)
    $document.apps=@(foreach($entry in @($document.apps)){Convert-LegacyDeploymentEntry $entry})
    # Load the large catalogue on its own worker when it is opened.
    # Starting the console and connecting to Intune do not wait for it.
    $script:Console.groupDirectory=Get-ConsoleSavedGroups $State $document.connection.tenantId
    $icon=Join-Path $Root 'assets\app.ico';if([IO.File]::Exists($icon)){$window.Icon=[Windows.Media.Imaging.BitmapFrame]::Create([uri]$icon)}
    $timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[TimeSpan]::FromMilliseconds(300);$timer.Add_Tick({Invoke-ConsoleSafe {Complete-ConsoleOperation}});$script:Console.timer=$timer
    $controls.ConfigurationLabel.Text=[IO.Path]::GetFileName($Config)
    $controls.TenantBox.Text=$document.connection.tenantId;$controls.ClientBox.Text=$document.connection.clientId
    $method=Get-AFAuthenticationMethod $document.connection;$controls.AuthenticationBox.SelectedIndex=$(if($method -eq 'secret'){1}else{0})
    $controls.ThumbprintBox.Text=[string](Get-AppForgeProperty $document.connection 'certificateThumbprint' '')
    Initialize-ConsoleTrustUi
    $expiry=[DateTimeOffset]::MinValue;$expiryText=[string](Get-AppForgeProperty $document.connection 'clientSecretExpiresAt' '')
    $controls.ExpiryBox.Text=$(if([DateTimeOffset]::TryParse($expiryText,[ref]$expiry)){$expiry.ToString('yyyy-MM-dd')}else{$expiryText})
    $controls.TaskAccountBox.Text=[Security.Principal.WindowsIdentity]::GetCurrent().Name
    $controls.TaskCommandBox.Text=(Get-ConsoleWindowsArgument (Join-Path $PSHOME 'powershell.exe'))+' '+(Get-ConsoleRunArguments $Root $Config $State Publish '')
    $controls.AuthenticationBox.Add_SelectionChanged({$secret=$script:Console.controls.AuthenticationBox.SelectedIndex -eq 1;$script:Console.controls.SecretPanel.Visibility=$(if($secret){'Visible'}else{'Collapsed'});$script:Console.controls.CertificatePanel.Visibility=$(if($secret){'Collapsed'}else{'Visible'})})
    $controls.SecretPanel.Visibility=$(if($method -eq 'secret'){'Visible'}else{'Collapsed'});$controls.CertificatePanel.Visibility=$(if($method -eq 'secret'){'Collapsed'}else{'Visible'})
    Initialize-ConsoleApplicationControls
    Initialize-ConsoleConnectionBadge
    Initialize-ConsoleWindowControls
    Initialize-ConsoleCommands
    Initialize-ConsoleReporting
    Initialize-ConsoleAbout
    $script:Console.uiReady=$true
    Update-ConsoleApplications;Update-ConsoleResults
    return $window
}
