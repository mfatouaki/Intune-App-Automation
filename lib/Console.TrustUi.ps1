function Initialize-ConsoleTrustUi {
    $controls=$script:Console.controls
    $parent=$controls.DirectoryGrid.Parent
    $box=[Windows.Controls.Border]::new();$box.CornerRadius=8;$box.Padding=16;$box.Margin='0,6,0,18';$box.BorderThickness=1
    $box.SetResourceReference([Windows.Controls.Border]::BackgroundProperty,'UiSurface')
    $box.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty,'UiBorder')
    $panel=[Windows.Controls.StackPanel]::new();$box.Child=$panel
    $title=[Windows.Controls.TextBlock]::new();$title.Text='Installer verification';$title.FontWeight='SemiBold';$title.FontSize=16;$panel.Children.Add($title)|Out-Null
    $hint=[Windows.Controls.TextBlock]::new();$hint.Text='WinGet profiles can accept unsigned installers when their SHA-256 matches the official manifest. Present but invalid signatures are rejected. Exact signer names remain mandatory wherever configured.';$hint.TextWrapping='Wrap';$hint.Margin='0,6,0,12';$hint.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$panel.Children.Add($hint)|Out-Null
    $toggle=[Windows.Controls.CheckBox]::new();$toggle.Content='Trust official WinGet SHA-256 for this Windows account (unsigned installers allowed)';$toggle.IsChecked=(Get-AFTrustPolicy).wingetSignedInstallers;$panel.Children.Add($toggle)|Out-Null
    $row=[Windows.Controls.StackPanel]::new();$row.Orientation='Horizontal';$row.Margin='0,12,0,0';$panel.Children.Add($row)|Out-Null
    $save=[Windows.Controls.Button]::new();$save.Content='Save verification policy';$row.Children.Add($save)|Out-Null
    $status=[Windows.Controls.TextBlock]::new();$status.VerticalAlignment='Center';$status.Margin='12,0,0,0';$status.Text=$(if($toggle.IsChecked){'WinGet policy enabled'}else{'Exact signers required'});$status.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty,'UiMuted');$row.Children.Add($status)|Out-Null
    $controls.WinGetTrustBox=$toggle;$controls.SaveTrustPolicyButton=$save;$controls.TrustPolicyStatus=$status
    $save.Add_Click({Invoke-ConsoleSafe {
        if($script:Console.busy){throw 'Wait for the current operation before changing installer verification.'}
        $policy=Set-AFTrustPolicy ([bool]$script:Console.controls.WinGetTrustBox.IsChecked)
        $script:Console.controls.TrustPolicyStatus.Text=$(if($policy.wingetSignedInstallers){'WinGet policy enabled'}else{'Exact signers required'})
        $script:Console.controls.StatusText.Text='Local verification policy saved. Catalogue imports cannot change it.'
    }})
    $parent.Children.Insert($parent.Children.IndexOf($controls.DirectoryGrid),$box)
}
