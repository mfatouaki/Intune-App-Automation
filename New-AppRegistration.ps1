#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$DisplayName = 'Intune App Automation',
    # Windows account that runs the app or its scheduled task: it gets read access to the certificate private key.
    [string]$RunAsAccount = "$env:USERDOMAIN\$env:USERNAME",
    [ValidateRange(1,5)][int]$CertificateYears = 2,
    [string]$ConfigPath = ''
)
# One-time setup: you sign in as an administrator who can create applications and grant consent.
# Creates a certificate (private key never leaves this machine), the App Registration with only the
# two Graph application permissions the app uses, grants admin consent, and fills Connection in apps.json.
$ErrorActionPreference = 'Stop'
if (-not $ConfigPath) { $ConfigPath = Join-Path $PSScriptRoot 'apps.json' }
$graphAppId = '00000003-0000-0000-c000-000000000000'
$permissions = @('DeviceManagementApps.ReadWrite.All', 'Group.Read.All')
$env:PSModulePath = (Join-Path $PSScriptRoot 'engine\tools\PowerShellModules') + ';' + $env:PSModulePath
Import-Module Microsoft.Graph.Authentication -MinimumVersion 2.0 -ErrorAction Stop
function Invoke-SetupGraph([string]$Method, [string]$Uri, $Body = $null) {
    if ($null -eq $Body) { return Invoke-MgGraphRequest -Method $Method -Uri $Uri -OutputType PSObject }
    return Invoke-MgGraphRequest -Method $Method -Uri $Uri -Body ($Body | ConvertTo-Json -Depth 10) -ContentType 'application/json' -OutputType PSObject
}

$document = [IO.File]::ReadAllText($ConfigPath) | ConvertFrom-Json
Connect-MgGraph -Scopes 'Application.ReadWrite.All', 'AppRoleAssignment.ReadWrite.All' -ContextScope Process -NoWelcome -ErrorAction Stop
$tenantId = (Get-MgContext).TenantId
$certificate = $null; $application = $null
try {
    $graph = @((Invoke-SetupGraph GET ("/v1.0/servicePrincipals?`$filter=appId eq '" + $graphAppId + "'&`$select=id,appRoles")).value)[0]
    $roleIds = foreach ($name in $permissions) {
        $role = @($graph.appRoles | Where-Object { $_.value -ceq $name -and $_.allowedMemberTypes -contains 'Application' })
        if ($role.Count -ne 1) { throw "Graph application permission not found: $name" }
        $role[0].id
    }

    $certificate = New-SelfSignedCertificate -Subject ('CN=' + $DisplayName) -CertStoreLocation 'Cert:\LocalMachine\My' `
        -Provider 'Microsoft Software Key Storage Provider' -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 `
        -KeyExportPolicy NonExportable -KeyUsage DigitalSignature -NotAfter (Get-Date).AddYears($CertificateYears)
    # The app reads LocalMachine\My without elevation: give the run-as account read access to the key file only.
    $key = [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($certificate)
    $keyPath = Join-Path $env:ProgramData ('Microsoft\Crypto\Keys\' + $key.Key.UniqueName)
    $acl = Get-Acl -LiteralPath $keyPath
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($RunAsAccount, 'Read', 'Allow'))
    Set-Acl -LiteralPath $keyPath -AclObject $acl

    $application = Invoke-SetupGraph POST '/v1.0/applications' @{
        displayName            = $DisplayName
        signInAudience         = 'AzureADMyOrg'
        notes                  = 'Created by New-AppRegistration.ps1 for Intune App Automation (certificate, app-only).'
        keyCredentials         = @(@{ type = 'AsymmetricX509Cert'; usage = 'Verify'; displayName = $certificate.Subject; key = [Convert]::ToBase64String($certificate.RawData) })
        requiredResourceAccess = @(@{ resourceAppId = $graphAppId; resourceAccess = @($roleIds | ForEach-Object { @{ id = $_; type = 'Role' } }) })
    }
    $principal = Invoke-SetupGraph POST '/v1.0/servicePrincipals' @{ appId = $application.appId }
    foreach ($roleId in $roleIds) {
        $null = Invoke-SetupGraph POST ('/v1.0/servicePrincipals/' + $principal.id + '/appRoleAssignedTo') @{ principalId = $principal.id; resourceId = $graph.id; appRoleId = $roleId }
    }
} catch {
    # Leave nothing half-configured behind.
    if ($application) { try { $null = Invoke-SetupGraph DELETE ('/v1.0/applications/' + $application.id) } catch {} }
    if ($certificate) { Remove-Item -LiteralPath ('Cert:\LocalMachine\My\' + $certificate.Thumbprint) -DeleteKey -ErrorAction SilentlyContinue }
    throw
} finally { Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null }

foreach ($field in @{ tenantId = $tenantId; clientId = $application.appId; authenticationMethod = 'certificate'; certificateThumbprint = $certificate.Thumbprint }.GetEnumerator()) {
    $document.connection | Add-Member -NotePropertyName $field.Key -NotePropertyValue $field.Value -Force
}
$temp = $ConfigPath + '.tmp'
[IO.File]::WriteAllText($temp, ($document | ConvertTo-Json -Depth 40), [Text.UTF8Encoding]::new($false))
Move-Item -LiteralPath $temp -Destination $ConfigPath -Force
Write-Output ("App Registration '{0}' created (client ID {1}) with {2} and admin consent." -f $DisplayName, $application.appId, ($permissions -join ', '))
Write-Output ("Certificate {0} in LocalMachine\My, valid until {1:yyyy-MM-dd}; readable by {2}." -f $certificate.Thumbprint, $certificate.NotAfter, $RunAsAccount)
Write-Output 'apps.json Connection updated. Consent can take a few minutes to apply: then open the app and check Connection.'
