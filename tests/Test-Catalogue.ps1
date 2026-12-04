# Actual WPF catalogue, import and editor tests; no tenant writes or installer execution.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Catalogue-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$script:checks=0
function Check($condition,$name){if(-not $condition){throw ('FAIL: '+$name)};$script:checks++;Write-Output ('PASS: '+$name)}
function Invoke-ConsoleSafe([scriptblock]$Action){& $Action}
$entries=Get-ConsoleCatalogue $root
Check ($entries.Count -eq 100 -and @($entries|Group-Object id|Where-Object Count -gt 1).Count -eq 0) 'One hundred unique approved application entries'
Check (@($entries|Where-Object {$_.name -match 'Tor Browser|WinSCP|VLC|WorkSpaces|Horizon|Commercial Vantage'}).Count -eq 0) 'Explicitly excluded applications are absent'
$ready=@($entries|Where-Object {$_.catalogue.status -eq 'configured'})
foreach($entry in $ready){$recipe=Convert-UpdateApplication $entry;Check ((Get-AFAppSetupState $recipe).readyToPrepare -and -not $recipe.usePsadt) ($entry.name+' configuration validates; PSADT remains off')}
$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json
$document.apps=@();$original=$document|ConvertTo-Json -Depth 30
$updated=Add-ConsoleCatalogueEntries $document @($ready[0],$ready[1])
Check ($updated.apps.Count -eq 2 -and ($document|ConvertTo-Json -Depth 30) -ceq $original) 'Bulk import returns a new configuration without changing the original'
Check (($updated.connection|ConvertTo-Json -Compress) -ceq ($document.connection|ConvertTo-Json -Compress)) 'Catalogue import preserves the connection'
Check (@($updated.apps|Where-Object {$_.autoPublish -or $_.groups.Count -or $_.intuneAppId -or -not $_.enabled}).Count -eq 0) 'Import enables preparation with publication off and no remote targets'
$again=Add-ConsoleCatalogueEntries $updated @($ready[0],$ready[1]);Check ($again.apps.Count -eq 2) 'Repeated import does not create duplicates'
$alias=$updated|ConvertTo-Json -Depth 30|ConvertFrom-Json;$alias.apps[0].id='existing-local-id'
$again=Add-ConsoleCatalogueEntries $alias @($ready[0]);Check ($again.apps.Count -eq 2 -and $again.apps[0].id -eq 'existing-local-id') 'Existing application under another local ID is retained without a duplicate'
$blocked=$false;try{$null=Add-ConsoleCatalogueEntries $document @($entries|Where-Object {$_.catalogue.status -ne 'configured'}|Select-Object -First 1)}catch{$blocked=$true}
Check $blocked 'Incomplete vendor profile cannot be imported for automation'
$config=Join-Path $data 'apps.json';$null=Save-ConsoleConfiguration $document $config ''
$window=Initialize-ConsoleUi $root $config $data
$window.ShowActivated=$false;$window.Left=-10000;$window.Top=-10000;$window.Show()
# The real catalogue button opens its modal window. Close it from its dispatcher.
$timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[TimeSpan]::FromMilliseconds(150)
$timer.Add_Tick({$script:Catalogue.window.Close();$script:catalogueTimer.Stop()});$script:catalogueTimer=$timer;$timer.Start()
$script:Console.controls.CatalogueButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check ($null -ne $script:Catalogue.window) 'Actual Browse catalogue button opens the WPF catalogue'
$dialog=New-ConsoleCatalogueWindow;$ui=$script:Catalogue.controls
Check ($ui.CatalogueGrid -is [Windows.Controls.DataGrid] -and $ui.CatalogueGrid.Items.Count -eq $ready.Count) 'Default catalogue contains only structurally complete profiles'
$ui.SearchBox.Text='Notepad';Check ($ui.CatalogueGrid.Items.Count -eq 1 -and $ui.CatalogueGrid.Items[0].name -eq 'Notepad++') 'Search filters the actual catalogue grid'
$ui.SearchBox.Text='';$ui.ShowReferencesBox.IsChecked=$true
Check ($ui.CatalogueGrid.Items.Count -eq 100) 'Vendor setup view shows all approved application references'
$reference=@($ui.CatalogueGrid.Items|Where-Object {$_.entry.catalogue.status -ne 'configured'})[0]
$ui.CatalogueGrid.SelectedItem=$reference
Check (-not $ui.AddSelectedButton.IsEnabled -and $ui.DetailText.Text.Contains($reference.name)) 'Incomplete reference explains its requirements and cannot be added'
$ui.ShowReferencesBox.IsChecked=$false;$ui.SearchBox.Text='Notepad'
$ui.CatalogueGrid.SelectedItem=$ui.CatalogueGrid.Items[0]
Check $ui.AddSelectedButton.IsEnabled 'Configured selection enables the import action'
$ui.AddSelectedButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
$saved=Read-UpdateConfiguration $config
Check ($saved.apps.Count -eq 1 -and $saved.apps[0].name -eq 'Notepad++' -and $script:Console.controls.ApplicationsGrid.Items.Count -eq 1) 'Actual Add selected click saves JSON and refreshes the main grid'
# Generic registry uninstall profiles must survive the real editor without loss.
$registry=@($ready|Where-Object {(Get-AppForgeProperty $_.installation 'uninstallMethod' '') -eq 'registry'})
if($registry.Count){
 $entry=$registry[0];$editorWindow=New-ConsoleAppEditor $entry;$script:Editor.enabled.IsChecked=$true
 $roundtrip=Read-ConsoleEditorEntry;$normalized=Convert-UpdateApplication $roundtrip
 Check ($normalized.registryDisplayName -ceq $entry.detection.displayNamePattern -and $normalized.registryUninstallArgs -ceq $entry.installation.uninstallArguments) 'Registry detection and vendor uninstall survive the WPF editor'
 Check ($roundtrip.source.versionDiscovery -ceq $entry.source.versionDiscovery -and $roundtrip.source.installerLocale -ceq (Get-AppForgeProperty $entry.source 'installerLocale' '')) 'Discovery method and installer language survive editing'
 $editorWindow.Close()
}
$window.Close()
Write-Output ('Checks: '+$checks+'. Configured profiles: '+$ready.Count+'. No Graph requests or installer execution.')
