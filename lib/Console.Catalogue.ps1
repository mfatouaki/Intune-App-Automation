# Catalogue entries are JSON configuration, not bundled executable installers.
function Update-ConsoleCatalogueView {
    $ui=$script:Catalogue.controls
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
        [pscustomobject]@{entry=$entry;name=$entry.name;source=(Get-AppForgeProperty (Get-AppForgeProperty $entry 'source' $null) 'type' 'Vendor');context=$scope;category=$entry.catalogue.category;status=$(switch($entry.catalogue.status){'configured' {'Configured'};'vendor-input' {'Vendor setup'};default {'Source setup'}})}
    })
    $ui.CatalogueGrid.ItemsSource=$rows
    $ui.CountText.Text=([string]$rows.Count+' applications shown')
    Update-ConsoleCatalogueSelection
}
function Update-ConsoleCatalogueSelection {
    $ui=$script:Catalogue.controls
    $selected=@($ui.CatalogueGrid.SelectedItems)
    $ui.AddSelectedButton.IsEnabled=($selected.Count -gt 0 -and @($selected|Where-Object {$_.entry.catalogue.status -ne 'configured'}).Count -eq 0)
    if($selected.Count -eq 1){$ui.DetailText.Text=$selected[0].name+' | '+$selected[0].entry.catalogue.reason}
    elseif($selected.Count){$ui.DetailText.Text=([string]$selected.Count+' selected. Added applications are enabled for source checks; automatic publication remains off. Configure your Intune groups after adding.')}
    else{$ui.DetailText.Text='Select applications. Use Ctrl or Shift to select several.'}
}
function New-ConsoleCatalogueWindow {
    $entries=Get-ConsoleCatalogue $script:Console.root
    $xml=[IO.File]::ReadAllText((Join-Path $script:Console.root 'console\Catalogue.xaml'))
    $reader=[Xml.XmlReader]::Create([IO.StringReader]::new($xml))
    try{$window=[Windows.Markup.XamlReader]::Load($reader)}finally{$reader.Dispose()}
    $window.Owner=$script:Console.window
    $window.Resources.MergedDictionaries.Add($script:Console.window.Resources)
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
