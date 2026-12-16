[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
$branding=Join-Path $PSScriptRoot '..\branding'
$null=New-Item -ItemType Directory -Path $OutputDirectory -Force
Copy-Item -LiteralPath (Join-Path $branding 'logo.png') -Destination (Join-Path $OutputDirectory 'app.png')
Copy-Item -LiteralPath (Join-Path $branding 'app.ico') -Destination (Join-Path $OutputDirectory 'app.ico')
Copy-Item -LiteralPath (Join-Path $branding 'logo.svg') -Destination (Join-Path $OutputDirectory 'logo.svg')