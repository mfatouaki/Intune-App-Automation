[CmdletBinding()]
param([string]$DataDirectory = '')
$ErrorActionPreference = 'Stop'
$appRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $appRoot 'lib\Core.ps1')
. (Join-Path $appRoot 'lib\Intune.ps1')
Initialize-AF $appRoot $DataDirectory
$tool = Join-Path $appRoot 'tools\IntuneWinAppUtil.exe'
$expected = 'c1ba45b5cb939e84af064bb7ff4b38fb3dfe33c8dc1078fd9b157672eae671f6'
if ((Get-FileHash -LiteralPath $tool -Algorithm SHA256).Hash -ine $expected) { throw 'Microsoft packaging tool hash changed.' }
$signature = Get-AuthenticodeSignature -LiteralPath $tool
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation(?:,|$)') { throw 'Invalid Microsoft packaging tool signature.' }
$toolkit = Join-Path $appRoot 'tools\PSADT'
$inventory = Get-AppForgeToolkitInventory $toolkit
if ($inventory.hash -ine 'ff4a7cb889a116fceded2d29a253df15d5143aa4eb285c62a2df5da00629410b') { throw 'PSADT template changed.' }
Import-AFGraphModule
$config = Get-AFConfig
$config.tools = [PSCustomObject]@{ intuneWinAppUtil = $tool; expectedIntuneToolSha256 = $expected; toolkitTemplate = $toolkit; expectedToolkitHash = $inventory.hash }
$null = Save-AFConfig $config $config.revision
Write-Output 'Local tools verified and configured. No authentication or publication performed.'
