# Compatibility entry point: the unified suite replaces the former split-profile UI tests.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
& (Join-Path $PSScriptRoot 'Test-UnifiedCatalogue.ps1')
