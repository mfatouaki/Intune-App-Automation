[CmdletBinding()]
param(
    # Code-signing certificate in Cert:\CurrentUser\My (or LocalMachine\My).
    [Parameter(Mandatory)][string]$Thumbprint,
    [string]$TimestampServer = 'http://timestamp.digicert.com',
    [string]$Root = ''
)
# Signs our EXE/scripts listed in runtime-files.json, then refreshes their SHA-256 there.
# Files already carrying a valid signature (Microsoft, PSADT) are left untouched.
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = $PSScriptRoot }
$root = [IO.Path]::GetFullPath($Root).TrimEnd('\')
$cert = Get-ChildItem -Path Cert:\CurrentUser\My, Cert:\LocalMachine\My -CodeSigningCert |
    Where-Object { $_.Thumbprint -ieq $Thumbprint -and $_.HasPrivateKey } | Select-Object -First 1
if (-not $cert) { throw "No code-signing certificate with a private key for thumbprint $Thumbprint." }

$inventoryPath = Join-Path $root 'runtime-files.json'
$inventory = [IO.File]::ReadAllText($inventoryPath) | ConvertFrom-Json
$signed = 0
foreach ($relative in $inventory.files) {
    if ($relative -notmatch '\.(ps1|psm1|psd1|exe)$') { continue }
    $path = Join-Path $root $relative
    if ((Get-AuthenticodeSignature -LiteralPath $path).Status -eq 'Valid') { continue }
    $options = @{ LiteralPath = $path; Certificate = $cert; HashAlgorithm = 'SHA256' }
    if ($TimestampServer) { $options.TimestampServer = $TimestampServer } # without it, signatures die with the certificate
    $result = Set-AuthenticodeSignature @options
    if (-not $result.SignerCertificate) { throw "Signing failed: $relative ($($result.StatusMessage))" }
    $inventory.hashes.$relative = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    $signed++
}
[IO.File]::WriteAllText($inventoryPath, ($inventory | ConvertTo-Json -Depth 5 -Compress), [Text.UTF8Encoding]::new($false))

# Self-check: the launcher refuses to start if an inventory hash no longer matches.
. (Join-Path $root 'lib\Delivery.ps1')
Assert-UpdateDelivery $root
Write-Output "$signed file(s) signed; runtime inventory updated and verified."
