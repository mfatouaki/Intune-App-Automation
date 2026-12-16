[CmdletBinding()]
param([string]$Root = '')
# Recomputes the SHA-256 of every file listed in runtime-files.json after an intentional edit.
# The launcher refuses to start while an inventory hash no longer matches.
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = $PSScriptRoot }
$root = [IO.Path]::GetFullPath($Root).TrimEnd('\')
$inventoryPath = Join-Path $root 'runtime-files.json'
$inventory = [IO.File]::ReadAllText($inventoryPath) | ConvertFrom-Json
foreach ($relative in $inventory.files) { $inventory.hashes.$relative = (Get-FileHash -LiteralPath (Join-Path $root $relative) -Algorithm SHA256).Hash }
[IO.File]::WriteAllText($inventoryPath, ($inventory | ConvertTo-Json -Depth 5 -Compress), [Text.UTF8Encoding]::new($false))
. (Join-Path $root 'lib\Delivery.ps1')
Assert-UpdateDelivery $root
Write-Output "$(@($inventory.files).Count) inventory hashes refreshed and verified."
