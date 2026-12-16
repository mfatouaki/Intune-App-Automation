# Select configured applications by name; external dependencies keep fixed IDs.
function Update-ConsoleDependencyChoices{
    if(-not $script:Editor.dependencyPicker){return}
    $picker=$script:Editor.dependencyPicker;$selected=[string]$picker.SelectedValue
    $owner=Get-ConsoleEditorValue 'id';$context=Get-ConsoleEditorValue 'context'
    $picker.ItemsSource=@($script:Console.document.apps|Where-Object {$_.id -ine $owner -and (Get-AFDependencyContext $_) -eq $context}|Sort-Object name)
    if($selected -and @($picker.ItemsSource|Where-Object id -IEQ $selected).Count){$picker.SelectedValue=$selected}
}
function Add-ConsoleTrackedDependency($Application){
    if(-not $Application){throw 'Select a configured application.'}
    if($Application.id -ieq (Get-ConsoleEditorValue 'id')){throw 'An application cannot depend on itself.'}
    if((Get-AFDependencyContext $Application) -ne (Get-ConsoleEditorValue 'context')){throw 'Dependencies must use the same installation context.'}
    if(@($script:Editor.dependencies|Where-Object {(Get-AppForgeProperty $_ 'appId' '') -ieq $Application.id}).Count){throw 'This application is already a dependency.'}
    if($script:Editor.dependencies.Count -ge 20){throw 'Maximum twenty direct dependencies.'}
    $script:Editor.dependencies.Add([pscustomobject]@{appId=$Application.id;id='';name=$Application.name;isTracked=$true;autoInstall=$true})
    Update-ConsoleEditorCompleteness
}
function Read-ConsoleDependencies{
    $references=@(foreach($item in $script:Editor.dependencies){
        $localId=[string](Get-AppForgeProperty $item 'appId' '')
        if($localId){[pscustomobject]@{appId=$localId;autoInstall=[bool]$item.autoInstall}}
        else{[pscustomobject]@{id=([string]$item.id).Trim();autoInstall=[bool]$item.autoInstall}}
    })
    $normalized=Convert-AFDependencyReferences $references (Get-ConsoleEditorValue 'id')
    return ,$normalized
}
function Add-ConsoleDependencyFields($Entry){
    $panel=$script:Editor.panel;$window=$script:Editor.window
    $label=[Windows.Controls.TextBlock]::new();$label.Text='Application dependencies';$label.Margin='0,18,0,8';$label.FontWeight='SemiBold';$panel.Children.Add($label)|Out-Null
    $script:Editor.dependencies=[Collections.ObjectModel.ObservableCollection[object]]::new()
    foreach($dependency in (Get-AppForgeProperty $Entry 'dependencies' @())){
        $localId=[string](Get-AppForgeProperty $dependency 'appId' '')
        $known=@($script:Console.document.apps|Where-Object id -IEQ $localId)
        $name=if($localId){if($known.Count){$known[0].name}else{$localId+' (not configured)'}}else{'External Intune application'}
        $script:Editor.dependencies.Add([pscustomobject]@{appId=$localId;id=[string](Get-AppForgeProperty $dependency 'id' '');name=$name;isTracked=[bool]$localId;autoInstall=[bool](Get-AppForgeProperty $dependency 'autoInstall' $true)})
    }
    $picker=[Windows.Controls.ComboBox]::new();$picker.DisplayMemberPath='name';$picker.SelectedValuePath='id';$picker.MinHeight=40
    $picker.ToolTip='Choose an application. Its latest confirmed Intune version will be followed.';$panel.Children.Add($picker)|Out-Null;$script:Editor.dependencyPicker=$picker
    $buttons=[Windows.Controls.WrapPanel]::new();$buttons.Margin='0,8,0,12';$panel.Children.Add($buttons)|Out-Null
    $add=[Windows.Controls.Button]::new();$add.Content='Add selected application';$add.IsEnabled=$false;$buttons.Children.Add($add)|Out-Null;$script:Editor.addTrackedDependency=$add
    $fixed=[Windows.Controls.Button]::new();$fixed.Content='Add fixed Intune ID';$buttons.Children.Add($fixed)|Out-Null;$script:Editor.addDependency=$fixed
    $picker.Add_SelectionChanged({$script:Editor.addTrackedDependency.IsEnabled=$null -ne $script:Editor.dependencyPicker.SelectedItem})
    $script:Editor.fields['context'].Add_SelectionChanged({Update-ConsoleDependencyChoices})
    $script:Editor.fields['id'].Add_TextChanged({Update-ConsoleDependencyChoices})
    Update-ConsoleDependencyChoices
    $add.Add_Click({Invoke-ConsoleSafe {Add-ConsoleTrackedDependency $script:Editor.dependencyPicker.SelectedItem}})
    $fixed.Add_Click({
        if($script:Editor.dependencies.Count -ge 20){$script:Editor.validation.Text='Maximum twenty direct dependencies.';return}
        $script:Editor.dependencies.Add([pscustomobject]@{appId='';id='';name='External Intune application';isTracked=$false;autoInstall=$true})
    })
    $grid=[Windows.Controls.DataGrid]::new();$grid.IsReadOnly=$false;$grid.Height=160;$grid.ItemsSource=$script:Editor.dependencies
    $column=[Windows.Controls.DataGridTextColumn]::new();$column.Header='Application';$column.Binding=[Windows.Data.Binding]::new('name');$column.IsReadOnly=$true;$column.Width=200;$column.ElementStyle=$window.FindResource('CellText');$grid.Columns.Add($column)
    $column=[Windows.Controls.DataGridTextColumn]::new();$column.Header='Fixed Intune ID (external apps only)';$column.Binding=[Windows.Data.Binding]::new('id');$column.Width='*';$column.MinWidth=260;$column.ElementStyle=$window.FindResource('CellText')
    $editStyle=[Windows.Style]::new([Windows.Controls.TextBox]);$editStyle.Setters.Add([Windows.Setter]::new([Windows.Controls.TextBox]::IsReadOnlyProperty,[Windows.Data.Binding]::new('isTracked')));$column.EditingElementStyle=$editStyle;$grid.Columns.Add($column)
    $column=[Windows.Controls.DataGridCheckBoxColumn]::new();$column.Header='Auto install';$column.Binding=[Windows.Data.Binding]::new('autoInstall');$column.Width=100;$grid.Columns.Add($column)
    $panel.Children.Add($grid)|Out-Null;$script:Editor.dependenciesGrid=$grid
    $remove=[Windows.Controls.Button]::new();$remove.Content='Remove dependency';$remove.HorizontalAlignment='Left';$remove.Margin='0,8,0,0';$remove.IsEnabled=$false;$panel.Children.Add($remove)|Out-Null;$script:Editor.removeDependency=$remove
    $grid.Add_SelectionChanged({$script:Editor.removeDependency.IsEnabled=$null -ne $script:Editor.dependenciesGrid.SelectedItem})
    $remove.Add_Click({if($script:Editor.dependenciesGrid.SelectedItem){$script:Editor.dependencies.Remove($script:Editor.dependenciesGrid.SelectedItem)|Out-Null;Update-ConsoleEditorCompleteness}})
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='Selected applications follow their latest confirmed Intune publication. Automatic managed parents also receive updated links when a dependency is published. Paused and Check only parents are left unchanged. Fixed IDs never move automatically. Dependencies must be published and use the same installation context; Auto install off means detection only.';$hint.TextWrapping='Wrap';$hint.Margin='0,8,0,12';$hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$panel.Children.Add($hint)|Out-Null
}
