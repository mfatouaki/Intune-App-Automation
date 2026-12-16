# Regression: type credentials, then click Verify without clicking Save.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
if([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA'){throw 'Run with -STA'}
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Reporting','Reporting.Mail','Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Form-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$config=Join-Path $data 'apps.json';Copy-Item -LiteralPath (Join-Path $root 'apps.json') -Destination $config
$window=Initialize-ConsoleUi $root $config $data
$checks=0
function Check($condition,$name){if(-not $condition){throw ('FAIL: '+$name)};$script:checks++;Write-Output ('PASS: '+$name)}
function Invoke-ConsoleSafe([scriptblock]$Action){& $Action}
$script:launches=[Collections.Generic.List[object]]::new()
function Start-ConsoleOperation($Mode,[switch]$SourceOnly){
    $saved=Read-UpdateConfiguration $script:Console.config
    $secretAvailable=$false
    if(-not $SourceOnly -and (Get-AFAuthenticationMethod $saved.connection) -eq 'secret'){
        $credential=Get-AFClientSecretCredential $saved.connection
        try{$secretAvailable=$credential.Password.Length -gt 0}finally{$credential.Password.Dispose()}
    }
    $script:launches.Add(@{mode=$Mode;sourceOnly=[bool]$SourceOnly;connection=$saved.connection;secretAvailable=$secretAvailable})
}
$c=$script:Console.controls
$tenant='11111111-2222-3333-4444-555555555555';$client='22222222-3333-4444-5555-666666666666'
$c.TenantBox.Text=$tenant;$c.ClientBox.Text=$client;$c.AuthenticationBox.SelectedIndex=1
$c.ExpiryBox.Text='2027-02-06';$c.SecretBox.Password='INERT-FORM-TEST-SECRET'
Check ((Read-UpdateConfiguration $config).connection.tenantId -cne $tenant) 'Reproduced: disk configuration still differs from the visible form'
$c.ConnectionButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check ($script:launches.Count -eq 1 -and $script:launches[0].mode -ceq 'Connection') 'Verify button starts the connection operation without a separate Save click'
Check ($script:launches[0].connection.tenantId -ceq $tenant -and $script:launches[0].connection.clientId -ceq $client) 'Worker receives the entered tenant and client IDs'
Check ($script:launches[0].connection.authenticationMethod -ceq 'secret' -and $script:launches[0].secretAvailable) 'Selected secret authentication and protected credential are saved before launching'
Check ($c.SecretBox.SecurePassword.Length -eq 0 -and (Get-Content $config -Raw) -notmatch 'INERT-FORM-TEST-SECRET') 'Secret is cleared from the form and absent from JSON'
Check ($script:launches[0].connection.clientSecretExpiresAt -match '^2027-02-06T') 'Date-only expiration is accepted and normalized'
$c.GroupsButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check ($script:launches.Count -eq 2 -and $script:launches[1].secretAvailable) 'Read groups reuses the saved secret when the password field is blank'
$c.AuthenticationBox.SelectedIndex=0;$c.ThumbprintBox.Text=('b'*40)
$c.ClientBox.Text='33333333-4444-5555-6666-777777777777'
$c.IntuneAppsButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check ($script:launches[2].connection.authenticationMethod -ceq 'certificate' -and $script:launches[2].connection.clientId -ceq $c.ClientBox.Text) 'Read apps saves an authentication change before launch'
$before=$script:launches.Count;$c.TenantBox.Text='invalid';$blocked=$false
try{$c.ConnectionButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))}catch{$blocked=$true}
Check ($blocked -and $script:launches.Count -eq $before) 'Invalid form prevents launching a connection operation'
Check ((Read-UpdateConfiguration $config).connection.tenantId -ceq $tenant) 'Invalid edit does not overwrite previously saved settings'
$c.SourceCheckButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
Check ($script:launches.Count -eq ($before+1) -and $script:launches[$before].sourceOnly) 'Source-only check remains independent of connection form validation'
$c.TenantBox.Text=$tenant;$c.AuthenticationBox.SelectedIndex=1;$c.ClientBox.Text='44444444-5555-6666-7777-888888888888'
$before=$script:launches.Count;$blocked=$false
try{$c.ConnectionButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))}catch{$blocked=$true}
Check ($blocked -and $script:launches.Count -eq $before) 'Missing secret for a new registration blocks launch with a local credential error'
$window.Close();$script:Console.timer.Stop()
Write-Output ('Checks: '+$checks+'. Actual WPF clicks and DPAPI storage, fixture transport only; no Graph call.')
