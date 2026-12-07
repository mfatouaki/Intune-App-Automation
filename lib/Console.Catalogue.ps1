# Catalogue entries are JSON configuration, not bundled executable installers.
function Update-ConsoleCatalogueView {
    $ui=$script:Catalogue.controls
    $completeCount=@($script:Catalogue.entries|Where-Object {$_.catalogue.status -eq 'configured'}).Count
    $ui.SummaryText.Text=('{0} applications | {1} complete | {2} need settings. Select an entry to see its missing fields.' -f $script:Catalogue.entries.Count,$completeCount,($script:Catalogue.entries.Count-$completeCount))
    $query=$ui.SearchBox.Text.Trim()
    $category=[string]$ui.CategoryBox.SelectedItem
    $context=[string]$ui.ContextBox.SelectedItem.Content
    $rows=@(foreach($entry in $script:Catalogue.entries){
        if(-not $ui.ShowReferencesBox.IsChecked -and $entry.catalogue.status -ne 'configured'){continue}
        if($category -ne 'All categories' -and $entry.catalogue.category -ne $category){continue}
        $scope=[string](Get-AppForgeProperty $entry 'context' '')
        if($context -ne 'All contexts' -and $scope -ne $context){continue}
        $haystack=$entry.name+' '+(Get-AppForgeProperty $entry 'publisher' '')+' '+$entry.catalogue.packageId
        if($query -and $haystack.IndexOf($query,[StringComparison]::OrdinalIgnoreCase) -lt 0){continue}
        [pscustomobject]@{entry=$entry;name=$entry.name;source=(Get-AppForgeProperty (Get-AppForgeProperty $entry 'source' $null) 'type' 'Vendor');context=$scope;category=$entry.catalogue.category;status=$(if($entry.catalogue.status -eq 'configured'){'Complete'}else{'Missing settings'});missing=($entry.catalogue.missing -join '; ')}
    })
    $ui.CatalogueGrid.ItemsSource=$rows
    $ui.CountText.Text=([string]$rows.Count+' applications shown')
    Update-ConsoleCatalogueSelection
}
function Update-ConsoleCatalogueSelection {
    $ui=$script:Catalogue.controls
    $selected=@($ui.CatalogueGrid.SelectedItems)
    $ui.AddSelectedButton.IsEnabled=($selected.Count -gt 0 -and @($selected|Where-Object {$_.entry.catalogue.status -ne 'configured'}).Count -eq 0)
    $ui.EditCatalogueButton.IsEnabled=$selected.Count -eq 1
    $ui.DeleteCatalogueButton.IsEnabled=$selected.Count -gt 0
    if($selected.Count -eq 1){$ui.DetailText.Text=$selected[0].name+' | '+$selected[0].entry.catalogue.reason}
    elseif($selected.Count){$ui.DetailText.Text=([string]$selected.Count+' selected. Added applications are enabled for source checks; automatic publication remains off. Configure your Intune groups after adding.')}
    else{$ui.DetailText.Text='Select applications. Use Ctrl or Shift to select several.'}
}
function New-ConsoleCatalogueWindow {
    $script:Console.catalogueStamp=Get-ConsoleConfigurationStamp (Get-CatalogueStorePath $script:Console.state)
    $entries=Get-ConsoleCatalogue $script:Console.root
    $xml=[IO.File]::ReadAllText((Join-Path $script:Console.root 'console\Catalogue.xaml'))
    $reader=[Xml.XmlReader]::Create([IO.StringReader]::new($xml))
    try{$window=[Windows.Markup.XamlReader]::Load($reader)}finally{$reader.Dispose()}
    $window.Owner=$script:Console.window;$window.Icon=$script:Console.window.Icon;$window.ShowInTaskbar=$false
    $window.Resources.MergedDictionaries.Add($script:Console.window.Resources)
    foreach($column in $window.FindName('CatalogueGrid').Columns){$column.ElementStyle=$script:Console.window.FindResource('CellText')}
    $window.Width=[Math]::Min(1020,[Windows.SystemParameters]::WorkArea.Width-32);$window.Height=[Math]::Min(720,[Windows.SystemParameters]::WorkArea.Height-32)
    $controls=@{}
    foreach($match in [regex]::Matches($xml,'x:Name="([^"]+)"')){$name=$match.Groups[1].Value;$controls[$name]=$window.FindName($name);if(-not $controls[$name]){throw ('Missing catalogue control: '+$name)}}
    $script:Catalogue=@{window=$window;controls=$controls;entries=$entries}
    $configured=@($entries|Where-Object {$_.catalogue.status -eq 'configured'}).Count
    $controls.SummaryText.Text=([string]$entries.Count+' enterprise applications | '+$configured+' configured profiles. Source, silent commands, detection and uninstall are included in each configured profile.')
    $controls.CategoryBox.ItemsSource=@('All categories')+@($entries.catalogue.category|Sort-Object -Unique)
    $controls.CategoryBox.SelectedIndex=0
    $controls.SearchBox.Add_TextChanged({Update-ConsoleCatalogueView})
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
    $controls.ImportCatalogueButton.Add_Click({Invoke-ConsoleSafe {Import-ConsoleProfileFile (Select-ConsoleProfileFile);Refresh-ConsoleCatalogue}})
    $controls.ImportApiButton.Add_Click({Invoke-ConsoleSafe {$entries=Read-ConsoleApiProfiles $script:Catalogue.controls.ApiUrlBox.Text.Trim() $script:Console.root 'auto';Save-ConsoleCatalogueImport $entries;Refresh-ConsoleCatalogue}})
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
    Update-ConsoleCatalogueView
    return $window
}
function Refresh-ConsoleCatalogue {
    $script:Catalogue.entries=Get-ConsoleCatalogue $script:Console.root
    $script:Catalogue.controls.CategoryBox.ItemsSource=@('All categories')+@($script:Catalogue.entries.catalogue.category|Sort-Object -Unique)
    $script:Catalogue.controls.CategoryBox.SelectedIndex=0
    Update-ConsoleCatalogueView
}
function Save-ConsoleCatalogueImport($Entries){
    $store=Read-CatalogueStore $script:Console.root $script:Console.state
    $result=Merge-CatalogueProfiles $store $Entries
    $script:Console.catalogueStamp=Save-CatalogueStore $result.document $script:Console.state $script:Console.catalogueStamp
    $script:Console.controls.StatusText.Text=('{0} added; {1} existing IDs kept. Catalogue only; no deployments changed.' -f $result.added,$result.skipped)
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
    $store.apps=@($store.apps|Where-Object {$_.id -notin $ids})
    $script:Console.catalogueStamp=Save-CatalogueStore $store $script:Console.state $script:Console.catalogueStamp
}
