[CmdletBinding()]
param([Parameter(Mandatory)][string]$ArchivePath, [string]$OutputPath)
$ErrorActionPreference='Stop'
$archive=(Resolve-Path -LiteralPath $ArchivePath).Path
if(-not $OutputPath){$OutputPath=Join-Path (Split-Path $archive) 'IntuneAppAutomation-Single-2.0.exe'}
$compiler=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$icon=Join-Path $PSScriptRoot '..\branding\app.ico'
& $compiler /nologo /target:winexe /platform:x64 /reference:System.Windows.Forms.dll /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll ('/resource:'+ $archive + ',payload.zip') ('/win32icon:'+ $icon) ('/win32manifest:'+ (Join-Path $PSScriptRoot 'app.manifest')) ('/out:'+ $OutputPath) (Join-Path $PSScriptRoot 'Bundle.cs')
if($LASTEXITCODE -ne 0){throw 'Single EXE compilation failed.'}
$hash=(Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash
[IO.File]::WriteAllText($OutputPath+'.sha256',$hash+'  '+[IO.Path]::GetFileName($OutputPath))
Write-Output $OutputPath
