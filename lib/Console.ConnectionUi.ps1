# A successful read is evidence of access, not a permanent Graph session.
function Get-ConsoleConnectionFingerprint {
    $c=$script:Console.controls
    return (@($c.TenantBox.Text.Trim().ToLowerInvariant(),$c.ClientBox.Text.Trim().ToLowerInvariant(),[string]$c.AuthenticationBox.SelectedIndex,$c.ThumbprintBox.Text.Trim().ToUpperInvariant(),$c.ExpiryBox.Text.Trim()) -join '|')
}
function Get-ConsoleConnectionPresentation([string]$State) {
    switch($State){
        'Verified' {return @{text='Connected to Intune';brush='UiAccent';path='M8,13 L13,8 M6,11 L3,14 A4,4 0 0 0 9,20 L12,17 M11,6 L14,3 A4,4 0 0 1 20,9 L17,12';tip='Intune read access verified in this session.'}}
        'Checking' {return @{text='Checking Intune...';brush='UiAccent';path='M10,1 A9,9 0 1 1 1,10 M1,10 L1,3 M1,10 L8,10';tip='Waiting for the Intune read result.'}}
        'Failed' {return @{text='Intune access failed';brush='UiWarning';path='M11,1 L21,20 L1,20 Z M11,7 V13 M11,16 V17';tip='The last connection read failed. See Activity for details.'}}
        default {return @{text='Intune not verified';brush='UiMuted';path='M5,11 L2,14 A4,4 0 0 0 8,20 L11,17 M11,5 L14,2 A4,4 0 0 1 20,8 L17,11 M2,2 L21,21';tip='Verify connection before relying on Intune access.'}}
    }
}
function Update-ConsoleConnectionBadge {
    $presentation=Get-ConsoleConnectionPresentation $script:Console.connectionState
    $brush=$script:Console.window.FindResource($presentation.brush)
    $tip=$presentation.tip
    if($script:Console.connectionState -eq 'Verified' -and $script:Console.connectionVerifiedAt){$tip+=' Last successful read: '+$script:Console.connectionVerifiedAt.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss')}
    foreach($name in @('ConnectionStatusIcon','ConnectionNavIcon')){
        $script:Console.controls[$name].Data=[Windows.Media.Geometry]::Parse($presentation.path)
        $script:Console.controls[$name].Stroke=$brush;$script:Console.controls[$name].ToolTip=$tip
    }
    $script:Console.controls.ReadStatus.Text=$presentation.text;$script:Console.controls.ReadStatus.Foreground=$brush;$script:Console.controls.ReadStatus.ToolTip=$tip
    if($script:Wizard -and $script:Wizard.controls){
        $script:Wizard.controls.WConnectionStatus.Text=$presentation.text;$script:Wizard.controls.WConnectionStatus.Foreground=$brush
        $script:Wizard.controls.WConnectionStatus.ToolTip=$tip
    }
}
function Reset-ConsoleConnectionBadge {
    if($script:Console.settingConnectionFields){return}
    $script:Console.connectionState='Unverified';$script:Console.connectionVerifiedAt=$null
    $script:Console.connectionVerifiedFingerprint=''
    if($script:Console.document.connection.tenantId -ine $script:Console.controls.TenantBox.Text.Trim()){
        $script:Console.groupDirectory=@()
        if($script:Wizard){$script:Wizard.controls.WGroupPicker.ItemsSource=@()}
    }
    Update-ConsoleConnectionBadge
}
function Start-ConsoleConnectionRead([string]$Mode) {
    if($Mode -notin @('Connection','Groups','Apps')){return}
    $script:Console.connectionReadingFingerprint=Get-ConsoleConnectionFingerprint
    $script:Console.connectionState='Checking';Update-ConsoleConnectionBadge
}
function Complete-ConsoleConnectionRead([string]$Mode,[int]$ExitCode,$Report) {
    if($Mode -notin @('Connection','Groups','Apps')){return}
    $current=Get-ConsoleConnectionFingerprint
    if($current -cne $script:Console.connectionReadingFingerprint){Reset-ConsoleConnectionBadge;return}
    $tenant=[string](Get-AppForgeProperty (Get-AppForgeProperty $Report 'connection' $null) 'tenantId' '')
    $valid=$ExitCode -eq 0 -and $Report -and [string]$Report.mode -ceq $Mode -and $tenant -ieq $script:Console.controls.TenantBox.Text.Trim()
    $script:Console.connectionState=$(if($valid){'Verified'}else{'Failed'})
    if($valid){$script:Console.connectionVerifiedAt=[DateTimeOffset]::Now;$script:Console.connectionVerifiedFingerprint=$current}else{$script:Console.connectionVerifiedAt=$null;$script:Console.connectionVerifiedFingerprint=''}
    Update-ConsoleConnectionBadge
}
function Test-ConsoleVerifiedConnection {
    return $script:Console.connectionState -eq 'Verified' -and $script:Console.connectionVerifiedFingerprint -ceq (Get-ConsoleConnectionFingerprint)
}
function Initialize-ConsoleConnectionBadge {
    $script:Console.connectionState='Unverified';$script:Console.connectionVerifiedFingerprint=''
    foreach($name in @('TenantBox','ClientBox','ThumbprintBox','ExpiryBox')){$script:Console.controls[$name].Add_TextChanged({Reset-ConsoleConnectionBadge})}
    $script:Console.controls.AuthenticationBox.Add_SelectionChanged({Reset-ConsoleConnectionBadge})
    $script:Console.controls.SecretBox.Add_PasswordChanged({Reset-ConsoleConnectionBadge})
    Update-ConsoleConnectionBadge
}
