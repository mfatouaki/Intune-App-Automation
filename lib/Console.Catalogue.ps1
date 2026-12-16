# Catalogue entries are JSON configuration, not bundled executable installers.
function Initialize-ConsoleCatalogueRows($PreparedRows=$null) {
    $script:Catalogue.completeCount=@($script:Catalogue.entries|Where-Object {$_.catalogue.status -eq 'configured'}).Count
    $script:Catalogue.rows=if($null -ne $PreparedRows){@($PreparedRows)}else{Get-CatalogueViewRows $script:Catalogue.entries}
}
function Update-ConsoleCatalogueView {
    $ui=$script:Catalogue.controls
    $completeCount=$script:Catalogue.completeCount
    $ui.SummaryText.Text=('{0:N0} complete profiles. Select apps, then choose your Intune groups. {1:N0} entries are kept in the preparation area.' -f $completeCount,($script:Catalogue.entries.Count-$completeCount))
    $query=$ui.SearchBox.Text.Trim()
    $category=[string]$ui.CategoryBox.SelectedItem;if(-not $category){$category='All categories'}
    $context=[string]$ui.ContextBox.SelectedItem.Content
    $rows=@(foreach($row in $script:Catalogue.rows){
        if(-not $ui.ShowReferencesBox.IsChecked -and $row.entry.catalogue.status -ne 'configured'){continue}
        if($category -ne 'All categories' -and $row.category -ne $category){continue}
        if($context -ne 'All contexts' -and $row.context -ne $context){continue}
        if($query -and $row.search.IndexOf($query,[StringComparison]::OrdinalIgnoreCase) -lt 0){continue}
        $row
    })
    $ui.CatalogueGrid.ItemsSource=$rows
    $ui.CatalogueGrid.Columns[$ui.CatalogueGrid.Columns.Count-1].Visibility=$(if($ui.ShowReferencesBox.IsChecked){'Visible'}else{'Collapsed'})
    $ui.CountText.Text=('{0:N0} applications shown' -f $rows.Count)
    Update-ConsoleCatalogueSelection
}
function Update-ConsoleCatalogueSelection {
    $ui=$script:Catalogue.controls
    if($script:Catalogue.loading){foreach($name in @('AddSelectedButton','EditCatalogueButton','DeleteCatalogueButton')){$ui[$name].IsEnabled=$false};return}
    $selected=@($ui.CatalogueGrid.SelectedItems)
    $ui.AddSelectedButton.IsEnabled=($selected.Count -gt 0 -and @($selected|Where-Object {$_.entry.catalogue.status -ne 'configured'}).Count -eq 0)
    $ui.EditCatalogueButton.IsEnabled=$selected.Count -eq 1
    $ui.DeleteCatalogueButton.IsEnabled=$selected.Count -gt 0
    if($selected.Count -eq 1){
        $entry=$selected[0].entry
        $trust=if((Get-AppForgeProperty $entry 'signaturePolicy' '') -eq 'wingetSigned' -and -not $entry.trustedPublishers.Count){'Official WinGet SHA-256; unsigned allowed, invalid signatures rejected (local policy required)'}else{'Exact approved signer names'}
        $ui.DetailText.Text=$selected[0].name+' | '+$selected[0].strategy+' | '+$trust+'. '+$entry.catalogue.reason
    }
    elseif($selected.Count){$ui.DetailText.Text=([string]$selected.Count+' selected. Added applications are enabled for source checks; automatic publication remains off. Configure your Intune groups after adding.')}
    else{$ui.DetailText.Text=Get-AppForgeProperty $script:Catalogue 'importSummary' 'Select applications. Use Ctrl or Shift to select several.'}
}
function New-ConsoleCatalogueWindow([string]$StartMode='load',$InputValue=$null) {
    $script:Console.catalogueStamp=Get-ConsoleConfigurationStamp (Get-CatalogueStorePath $script:Console.state)
    $entries=@()
    # Read-ConsoleView sets the base URI so the relative Theme.xaml reference resolves.
    $xml=[IO.File]::ReadAllText((Join-Path $script:Console.root 'console\Catalogue.xaml'))
    $window=(Read-ConsoleView (Join-Path $script:Console.root 'console\Catalogue.xaml')).view
    $window.Owner=$script:Console.window;$window.Icon=$script:Console.window.Icon;$window.ShowInTaskbar=$false
    $window.Resources.MergedDictionaries.Add($script:Console.window.Resources)
    foreach($column in $window.FindName('CatalogueGrid').Columns){$column.ElementStyle=$script:Console.window.FindResource('CellText')}
    $window.Width=[Math]::Min(1150,[Windows.SystemParameters]::WorkArea.Width-32);$window.Height=[Math]::Min(790,[Windows.SystemParameters]::WorkArea.Height-32)
    $controls=@{}
    foreach($match in [regex]::Matches($xml,'x:Name="([^"]+)"')){$name=$match.Groups[1].Value;$controls[$name]=$window.FindName($name);if(-not $controls[$name]){throw ('Missing catalogue control: '+$name)}}
    $script:Catalogue=@{window=$window;controls=$controls;entries=$entries;loading=$false;operation=$null}
    Initialize-ConsoleCatalogueRows
    $configured=@($entries|Where-Object {$_.catalogue.status -eq 'configured'}).Count
    $controls.SummaryText.Text='Loading complete profiles and your local catalogue changes...'
    $controls.CategoryBox.ItemsSource=@('All categories')+@($entries|ForEach-Object {$_.catalogue.category}|Sort-Object -Unique)
    $controls.CategoryBox.SelectedIndex=0
    $searchTimer=[Windows.Threading.DispatcherTimer]::new();$searchTimer.Interval=[TimeSpan]::FromMilliseconds(180);$searchTimer.Add_Tick({$script:Catalogue.searchTimer.Stop();Update-ConsoleCatalogueView});$script:Catalogue.searchTimer=$searchTimer
    $controls.SearchBox.Add_TextChanged({$script:Catalogue.searchTimer.Stop();$script:Catalogue.searchTimer.Start()})
    $workTimer=[Windows.Threading.DispatcherTimer]::new();$workTimer.Interval=[TimeSpan]::FromMilliseconds(120);$workTimer.Add_Tick({Complete-ConsoleCatalogueOperation});$script:Catalogue.workTimer=$workTimer
    $window.Add_Closed({$script:Catalogue.searchTimer.Stop();Stop-ConsoleCatalogueOperation})
    $controls.CategoryBox.Add_SelectionChanged({Update-ConsoleCatalogueView})
    $controls.ContextBox.Add_SelectionChanged({Update-ConsoleCatalogueView})
    $controls.ShowReferencesBox.Add_Checked({Update-ConsoleCatalogueView});$controls.ShowReferencesBox.Add_Unchecked({Update-ConsoleCatalogueView})
    $controls.CatalogueGrid.Add_SelectionChanged({Update-ConsoleCatalogueSelection})
    $controls.CloseButton.Add_Click({$script:Catalogue.window.Close()})
    $controls.CancelButton.Add_Click({$script:Catalogue.window.Close()})
    $controls.NewCatalogueButton.Add_Click({Invoke-ConsoleSafe {$dialog=New-ConsoleAppEditor $null -CatalogueMode;$dialog.Owner=$script:Catalogue.window;$dialog.ShowDialog()|Out-Null;Refresh-ConsoleCatalogue}})
    $controls.EditCatalogueButton.Add_Click({Invoke-ConsoleSafe {$entry=$script:Catalogue.controls.CatalogueGrid.SelectedItem.entry;$dialog=New-ConsoleAppEditor $entry -CatalogueMode;$dialog.Owner=$script:Catalogue.window;$dialog.ShowDialog()|Out-Null;Refresh-ConsoleCatalogue}})
    $controls.DeleteCatalogueButton.Add_Click({Invoke-ConsoleSafe {
        $entries=@($script:Catalogue.controls.CatalogueGrid.SelectedItems|ForEach-Object {$_.entry})
        if(Confirm-ConsoleCatalogueDeletion $entries){Remove-ConsoleCatalogueEntries $entries;Refresh-ConsoleCatalogue}
    }})
    $controls.ImportCatalogueButton.Add_Click({Invoke-ConsoleSafe {$files=Select-ConsoleProfileFile;if($files){Start-ConsoleCatalogueOperation 'importJson' $files}}})
    $controls.ExportCatalogueButton.Add_Click({Invoke-ConsoleSafe {
        $dialog=[Microsoft.Win32.SaveFileDialog]::new();$dialog.Filter='Ready catalogue JSON|*.json';$dialog.FileName='ready-catalogue.json'
        if($dialog.ShowDialog($script:Catalogue.window)){Start-ConsoleCatalogueOperation 'export' $dialog.FileName}
    }})
    $controls.ImportApiButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleCatalogueOperation 'importApi' $script:Catalogue.controls.ApiUrlBox.Text.Trim()}})
    $controls.RefreshWingetButton.Add_Click({Invoke-ConsoleSafe {Start-ConsoleCatalogueOperation 'refreshWinget'}})
    $controls.AddSelectedButton.Add_Click({Invoke-ConsoleSafe {
        $entries=@($script:Catalogue.controls.CatalogueGrid.SelectedItems|ForEach-Object {$_.entry})
        if(-not $entries.Count){throw 'Select at least one configured application.'}
        $previous=$script:Console.document
        $updated=Add-ConsoleCatalogueEntries $previous $entries
        $added=$updated.apps.Count-$previous.apps.Count
        $script:Console.document=$updated
        try{Save-ConsoleDocument}catch{$script:Console.document=$previous;throw}
        $script:Console.controls.StatusText.Text=([string]$added+' applications added. Edit each application to choose Intune groups and automatic publication.')
        $script:Catalogue.window.Close()
    }})
    Start-ConsoleCatalogueOperation $StartMode $InputValue
    return $window
}
function Refresh-ConsoleCatalogue {
    $script:Catalogue.entries=Get-ConsoleCatalogue $script:Console.root
    Initialize-ConsoleCatalogueRows
    $script:Catalogue.controls.CategoryBox.ItemsSource=@('All categories')+@($script:Catalogue.entries|ForEach-Object {$_.catalogue.category}|Sort-Object -Unique)
    $script:Catalogue.controls.CategoryBox.SelectedIndex=0
    Update-ConsoleCatalogueView
}
function Save-ConsoleCatalogueImport($Entries){
    $store=Read-CatalogueStore $script:Console.root $script:Console.state
    $result=Merge-CatalogueProfiles $store $Entries -EnrichExisting
    $script:Console.catalogueStamp=Save-CatalogueStore $result.document $script:Console.state $script:Console.catalogueStamp
    $message=('{0} added; {1} enriched; {2} existing entries kept. Catalogue only; no deployments changed.' -f $result.added,$result.updated,$result.skipped)
    $script:Console.controls.StatusText.Text=$message
    if($script:Catalogue){$script:Catalogue.importSummary=$message;$script:Catalogue.controls.DetailText.Text=$message}
}
function Save-ConsoleCatalogueEntry($Entry){
    $store=Read-CatalogueStore $script:Console.root $script:Console.state
    $exists=@($store.apps|Where-Object id -CEQ $Entry.id).Count -gt 0
    if($exists -and -not $script:Editor.original){throw 'That catalogue ID already exists. Edit the existing application or choose a new ID.'}
    $result=Merge-CatalogueProfiles $store @($Entry) -ReplaceExisting
    $script:Console.catalogueStamp=Save-CatalogueStore $result.document $script:Console.state $script:Console.catalogueStamp
    $script:Console.controls.StatusText.Text='Catalogue saved. Existing deployment settings remain unchanged.'
}
function Confirm-ConsoleCatalogueDeletion($Entries){
    return [Windows.MessageBox]::Show($script:Catalogue.window,('Delete '+$Entries.Count+' catalogue entries? Configured applications and Intune deployments remain unchanged.'),'Delete catalogue entries','YesNo','Question') -eq 'Yes'
}
function Remove-ConsoleCatalogueEntries($Entries){
    $store=Read-CatalogueStore $script:Console.root $script:Console.state
    $ids=@($Entries|ForEach-Object {$_.id})
    $deleted=Get-AppForgeProperty $store 'deletedIds' @();$deletedSources=Get-AppForgeProperty $store 'deletedSources' @()
    $store|Add-Member deletedIds @((@($deleted)+$ids)|Select-Object -Unique) -Force
    $store|Add-Member deletedSources @((@($deletedSources)+@($Entries|ForEach-Object {Get-CatalogueIdentityKey $_}|Where-Object {$_}))|Select-Object -Unique) -Force
    $store.apps=@($store.apps|Where-Object {$_.id -notin $ids})
    $script:Console.catalogueStamp=Save-CatalogueStore $store $script:Console.state $script:Console.catalogueStamp
}
