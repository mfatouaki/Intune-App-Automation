function Add-ConsoleComplexEditorFields($Entry){
    $options=Get-AppForgeProperty $Entry 'packaging' $null
    $outer=$script:Editor.panel
    $expander=[Windows.Controls.Expander]::new();$expander.Header='Multi-file packaging';$expander.Margin='0,12,0,12';$expander.IsExpanded=$null -ne $options
    $panel=[Windows.Controls.StackPanel]::new();$panel.Margin='0,12,0,0';$expander.Content=$panel;$outer.Children.Add($expander)|Out-Null
    $script:Editor.panel=$panel
    Add-ConsoleEditorField packageMode 'Package format' (Get-AppForgeProperty $options 'mode' 'installer') @('installer','zip','patch')
    Add-ConsoleEditorField packageSetup 'Setup path inside the package (ZIP: relative entry point; MSP: patch filename)' (Get-AppForgeProperty $options 'setupPath' '')
    Add-ConsoleEditorField packageTransforms 'MST paths (semicolon separated, relative to package contents)' ((Get-AppForgeProperty $options 'transforms' @()) -join '; ')
    Add-ConsoleEditorField packagePatches 'MSP paths applied with a base MSI (semicolon separated)' ((Get-AppForgeProperty $options 'patches' @()) -join '; ')
    Add-ConsoleEditorField packageTargetCode 'Standalone MSP: target MSI Product Code' (Get-AppForgeProperty $options 'targetProductCode' '')
    Add-ConsoleEditorField packagePatchCode 'Standalone MSP: Patch Code' (Get-AppForgeProperty $options 'patchCode' '')
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='For ZIP, Installer type below refers to the inner MSI/EXE setup. Additional files stay local or on an SMB share; choose their package destination below. Folder structure is preserved under Contents. The packaging engine never runs these files.';$hint.TextWrapping='Wrap';$hint.Margin='0,8,0,8';$hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$panel.Children.Add($hint)|Out-Null
    $script:Editor.packageFiles=[Collections.ObjectModel.ObservableCollection[object]]::new()
    foreach($file in (Get-AppForgeProperty $options 'files' @())){$script:Editor.packageFiles.Add([pscustomobject]@{path=$file.path;destination=$file.destination;sha256=$file.sha256})}
    $grid=[Windows.Controls.DataGrid]::new();$grid.AutoGenerateColumns=$false;$grid.CanUserAddRows=$false;$grid.Height=150;$grid.ItemsSource=$script:Editor.packageFiles
    foreach($pair in @(@('destination','Package destination',180),@('path','Local / SMB source',240),@('sha256','Approved SHA-256',140))){
        $column=[Windows.Controls.DataGridTextColumn]::new();$column.Header=$pair[1];$column.Binding=[Windows.Data.Binding]::new($pair[0]);$column.Width=$pair[2];$column.IsReadOnly=$pair[0] -ne 'destination';$grid.Columns.Add($column)
    }
    $panel.Children.Add($grid)|Out-Null;$script:Editor.packageFilesGrid=$grid
    $buttons=[Windows.Controls.WrapPanel]::new();$buttons.Margin='0,8,0,0';$panel.Children.Add($buttons)|Out-Null
    $add=[Windows.Controls.Button]::new();$add.Content='Add local files';$buttons.Children.Add($add)|Out-Null
    $remove=[Windows.Controls.Button]::new();$remove.Content='Remove selected file';$buttons.Children.Add($remove)|Out-Null
    $add.Add_Click({
        try{
            $picker=[Microsoft.Win32.OpenFileDialog]::new();$picker.Title='Choose approved package files';$picker.Multiselect=$true;$picker.CheckFileExists=$true
            if($picker.ShowDialog($script:Editor.window)){
                foreach($path in $picker.FileNames){$path=Assert-AFSourcePath $path;$script:Editor.packageFiles.Add([pscustomobject]@{path=$path;destination=[IO.Path]::GetFileName($path);sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()})}
                Update-ConsoleEditorCompleteness
            }
        }catch{$script:Editor.validation.Text=$_.Exception.Message}
    })
    $remove.Add_Click({if($script:Editor.packageFilesGrid.SelectedItem){$script:Editor.packageFiles.Remove($script:Editor.packageFilesGrid.SelectedItem)|Out-Null;Update-ConsoleEditorCompleteness}})
    $script:Editor.packageExpander=$expander;$script:Editor.addPackageFile=$add;$script:Editor.removePackageFile=$remove
    $script:Editor.panel=$outer
}
function Read-ConsoleComplexPackaging($Entry){
    if(-not $script:Editor.packageFilesGrid){return}
    $script:Editor.packageFilesGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Cell,$true)|Out-Null
    $script:Editor.packageFilesGrid.CommitEdit([Windows.Controls.DataGridEditingUnit]::Row,$true)|Out-Null
    $mode=Get-ConsoleEditorValue 'packageMode'
    $transforms=@((Get-ConsoleEditorValue 'packageTransforms').Split(';')|ForEach-Object {$_.Trim()}|Where-Object {$_})
    $patches=@((Get-ConsoleEditorValue 'packagePatches').Split(';')|ForEach-Object {$_.Trim()}|Where-Object {$_})
    $files=@($script:Editor.packageFiles|ForEach-Object {@{path=$_.path;destination=$_.destination;sha256=$_.sha256}})
    if($mode -eq 'installer' -and -not $files.Count -and -not $transforms.Count -and -not $patches.Count){return}
    $setup=Get-ConsoleEditorValue 'packageSetup'
    if(-not $setup -and $mode -eq 'installer'){$setup='Setup.'+$Entry.installation.type}
    $Entry|Add-Member packaging @{mode=$mode;setupPath=$setup;transforms=$transforms;patches=$patches;files=$files;targetProductCode=(Get-ConsoleEditorValue 'packageTargetCode');patchCode=(Get-ConsoleEditorValue 'packagePatchCode')} -Force
}
