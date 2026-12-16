function Add-ConsoleSafetyAction {
    $button=[Windows.Controls.Button]::new();$button.Content='Version safety';$button.ToolTip='Review profile changes, block versions and preview assignment recovery.'
    $script:Console.controls.SecondaryActionsPanel.Children.Add($button)|Out-Null
    $script:Console.controls['VersionSafetyButton']=$button
    $script:Console.actionNames+=@('VersionSafetyButton')
    $button.Add_Click({Invoke-ConsoleSafe {Show-ConsoleVersionSafety (Get-ConsoleSelectedEntry)}})
}
function Update-ConsoleSafetySummary {
    $ui=$script:SafetyUi
    $blocked=Get-AFBlockedVersions $ui.appId
    $ui.blocked.ItemsSource=@($blocked|ForEach-Object {[pscustomobject]@{version=$_['version'];label=($_['version']+' - '+$_['reason'])}})
    $ui.blocked.DisplayMemberPath='label';$ui.blocked.SelectedIndex=$(if($blocked.Count){0}else{-1})
    $review=Get-AFProfileReview $ui.appId;$ui.review=$review
    $ui.approve.IsEnabled=$null -ne $review
    $ui.details.Text=$(if($review){'Profile review for '+$review.version+"`n"+(@($review.changes|ForEach-Object {$_.field+': '+$_.previous+' -> '+$_.proposed}) -join "`n")}else{'No pending profile change. Future checks stop when the approved packaging contract changes.'})
    $pending=Get-AFRows "SELECT id FROM rollback_plans WHERE app_id=@app AND state IN ('running','uncertain') ORDER BY created_at DESC" @{app=$ui.appId}
    $ui.uncertainId=if($pending.Count){$pending[0]['id']}else{''};$ui.verify.IsEnabled=$pending.Count -eq 1
}
function Show-ConsoleVersionSafety($Entry,[switch]$PassThru){
    $app=Convert-UpdateApplication $Entry
    $config=Get-AFConfig
    $config.apps=@($config.apps|Where-Object id -CNE $app.id)+@($app)
    if($script:Console.document.connection.tenantId -match '^[a-fA-F0-9-]{36}$'){
        if($config.connection.tenantId -and $config.connection.tenantId -ine $script:Console.document.connection.tenantId){throw 'Safety state belongs to another tenant.'}
        $config.connection=$script:Console.document.connection
    }
    $null=Save-AFConfig $config $config.revision
    $window=[Windows.Window]::new();$window.Title='Version safety';$window.Owner=$script:Console.window;$window.Icon=$script:Console.window.Icon;$window.ShowInTaskbar=$false
    $window.Width=720;$window.Height=760;$window.MinWidth=540;$window.MinHeight=480;$window.WindowStyle='None';$window.ResizeMode='CanResizeWithGrip';$window.WindowStartupLocation='CenterOwner';$window.FontFamily='Segoe UI';$window.FontSize=13
    $window.Resources.MergedDictionaries.Add($script:Console.window.Resources)
    $window.SetResourceReference([Windows.Controls.Control]::BackgroundProperty,'UiCanvas');$window.SetResourceReference([Windows.Controls.Control]::ForegroundProperty,'UiText')
    $scroll=[Windows.Controls.ScrollViewer]::new();$scroll.VerticalScrollBarVisibility='Auto';$panel=[Windows.Controls.StackPanel]::new();$panel.Margin=24;$scroll.Content=$panel;$window.Content=$scroll
    $title=[Windows.Controls.TextBlock]::new();$title.Text='Version safety - '+$app.name;$title.TextWrapping='Wrap';$title.FontSize=22;$title.FontWeight='SemiBold';$title.Margin='0,0,0,16';$panel.Children.Add($title)|Out-Null
    $script:SafetyUi=@{window=$window;appId=$app.id;plan=$null}
    $title.Add_MouseLeftButtonDown({if($_.LeftButton -eq 'Pressed'){$script:SafetyUi.window.DragMove()}})
    foreach($pair in @(@('version','Version to block'),@('reason','Reason / review note'))){
        $label=[Windows.Controls.TextBlock]::new();$label.Text=$pair[1];$label.Margin='0,12,0,6';$panel.Children.Add($label)|Out-Null
        $box=[Windows.Controls.TextBox]::new();$panel.Children.Add($box)|Out-Null;$script:SafetyUi[$pair[0]]=$box
    }
    $block=[Windows.Controls.Button]::new();$block.Content='Block this version';$block.Margin='0,10,0,10';$block.HorizontalAlignment='Left';$panel.Children.Add($block)|Out-Null
    $blocked=[Windows.Controls.ComboBox]::new();$panel.Children.Add($blocked)|Out-Null;$script:SafetyUi.blocked=$blocked
    $unblock=[Windows.Controls.Button]::new();$unblock.Content='Unblock selected version';$unblock.Margin='0,10,0,12';$unblock.HorizontalAlignment='Left';$panel.Children.Add($unblock)|Out-Null
    $script:SafetyUi.block=$block;$script:SafetyUi.unblock=$unblock
    $details=[Windows.Controls.TextBox]::new();$details.IsReadOnly=$true;$details.TextWrapping='Wrap';$details.AcceptsReturn=$true;$details.MinHeight=100;$details.MaxHeight=210;$details.VerticalScrollBarVisibility='Auto';$panel.Children.Add($details)|Out-Null;$script:SafetyUi.details=$details
    $approve=[Windows.Controls.Button]::new();$approve.Content='Approve reviewed profile changes';$approve.HorizontalAlignment='Left';$approve.Margin='0,10,0,18';$panel.Children.Add($approve)|Out-Null;$script:SafetyUi.approve=$approve
    $releaseLabel=[Windows.Controls.TextBlock]::new();$releaseLabel.Text='Previously published version to restore';$releaseLabel.Margin='0,0,0,6';$panel.Children.Add($releaseLabel)|Out-Null
    $previous=[Windows.Controls.ComboBox]::new();$previous.DisplayMemberPath='label';$panel.Children.Add($previous)|Out-Null;$script:SafetyUi.previous=$previous
    $rows=Get-AFRows "SELECT p.release_id,r.version FROM publications p JOIN releases r ON r.id=p.release_id WHERE r.app_id=@app AND p.tenant_id=@tenant AND p.phase='pilot-removed' ORDER BY r.created_at DESC" @{app=$app.id;tenant=$config.connection.tenantId}
    $previous.ItemsSource=@($rows|ForEach-Object {[pscustomobject]@{releaseId=$_['release_id'];label=$_['version']}});$previous.SelectedIndex=$(if($rows.Count){0}else{-1})
    $actions=[Windows.Controls.WrapPanel]::new();$actions.Margin='0,12,0,12';$panel.Children.Add($actions)|Out-Null
    $preview=[Windows.Controls.Button]::new();$preview.Content='Preview rollback';$preview.IsEnabled=$rows.Count -gt 0;$actions.Children.Add($preview)|Out-Null
    $script:SafetyUi.preview=$preview
    $apply=[Windows.Controls.Button]::new();$apply.Content='Restore previous assignments';$apply.IsEnabled=$false;$actions.Children.Add($apply)|Out-Null;$script:SafetyUi.apply=$apply
    $verify=[Windows.Controls.Button]::new();$verify.Content='Verify unresolved rollback';$actions.Children.Add($verify)|Out-Null;$script:SafetyUi.verify=$verify
    $status=[Windows.Controls.TextBlock]::new();$status.TextWrapping='Wrap';$status.Text='Rollback restores assignments only. No application deletion, uninstallation or forced device downgrade.';$panel.Children.Add($status)|Out-Null;$script:SafetyUi.status=$status
    $close=[Windows.Controls.Button]::new();$close.Content='Close';$close.IsCancel=$true;$close.HorizontalAlignment='Right';$close.Margin='0,18,0,0';$panel.Children.Add($close)|Out-Null;$script:SafetyUi.close=$close
    $block.Add_Click({try{Set-AFBlockedVersion $script:SafetyUi.appId $script:SafetyUi.version.Text $script:SafetyUi.reason.Text;Update-ConsoleSafetySummary;$script:SafetyUi.status.Text='Version blocked for source checks, packaging and publication.'}catch{$script:SafetyUi.status.Text=$_.Exception.Message}})
    $unblock.Add_Click({try{if(-not $script:SafetyUi.blocked.SelectedItem){throw 'Choose a blocked version.'};Remove-AFBlockedVersion $script:SafetyUi.appId $script:SafetyUi.blocked.SelectedItem.version $script:SafetyUi.reason.Text;Update-ConsoleSafetySummary}catch{$script:SafetyUi.status.Text=$_.Exception.Message}})
    $approve.Add_Click({try{Approve-AFProfileReview $script:SafetyUi.appId $script:SafetyUi.review.hash $script:SafetyUi.reason.Text;Update-ConsoleSafetySummary;$script:SafetyUi.status.Text='Exact profile change approved. Run Check versions again.'}catch{$script:SafetyUi.status.Text=$_.Exception.Message}})
    $previous.Add_SelectionChanged({if($script:SafetyUi.plan){Cancel-AFRollbackPreview $script:SafetyUi.plan.id};$script:SafetyUi.plan=$null;$script:SafetyUi.apply.IsEnabled=$false})
    $preview.Add_Click({
        try{
            $null=Connect-AFIntune
            $plan=New-AFRollbackPlan $script:SafetyUi.appId $script:SafetyUi.previous.SelectedItem.releaseId
            $script:SafetyUi.plan=$plan;$script:SafetyUi.apply.IsEnabled=$true
            $script:SafetyUi.status.Text='Block '+$plan.badVersion+'; remove '+$plan.remove.Count+' tracked assignments; restore '+$plan.restore.Count+' previous assignments to version '+$plan.previousVersion+".`n"+$plan.warning
        }catch{$script:SafetyUi.status.Text=$_.Exception.Message;$script:SafetyUi.apply.IsEnabled=$false;Update-ConsoleSafetySummary}
    })
    $verify.Add_Click({try{$null=Connect-AFIntune;$result=Confirm-AFRollbackPlan $script:SafetyUi.uncertainId;Update-ConsoleSafetySummary;$script:SafetyUi.status.Text='Remote reads confirmed restoration to '+$result.previousVersion+'. No assignment changes repeated.'}catch{$script:SafetyUi.status.Text=$_.Exception.Message}})
    $apply.Add_Click({
        try{
            if([Windows.MessageBox]::Show($script:SafetyUi.window,$script:SafetyUi.status.Text,'Confirm assignment rollback','YesNo','Warning') -ne 'Yes'){return}
            $result=Invoke-AFRollbackPlan $script:SafetyUi.plan.id $script:SafetyUi.reason.Text
            $script:SafetyUi.apply.IsEnabled=$false;Update-ConsoleSafetySummary
            $script:SafetyUi.status.Text='Assignments restored to '+$result.previousVersion+'. Version '+$result.blockedVersion+' remains blocked.'
        }catch{$script:SafetyUi.status.Text=$_.Exception.Message;$script:SafetyUi.apply.IsEnabled=$false;Update-ConsoleSafetySummary}
    })
    $close.Add_Click({$script:SafetyUi.window.Close()})
    $window.Add_Closed({if($script:SafetyUi.plan){Cancel-AFRollbackPreview $script:SafetyUi.plan.id}})
    Update-ConsoleSafetySummary
    if($PassThru){return $window}
    $window.ShowDialog()|Out-Null
}
