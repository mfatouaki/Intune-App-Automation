[CmdletBinding()]
param([Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+(-[0-9A-Za-z.]+)?$')][string]$Version,[string]$OutputDirectory)
# Builds the release ZIP and the single EXE from a clean checkout of this repository.
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if(-not $OutputDirectory){$OutputDirectory=Join-Path $root 'dist'}
$out=[IO.Path]::GetFullPath($OutputDirectory);New-Item -ItemType Directory -Force $out|Out-Null
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$skip='^(\.git|\.github|tests|dist|state|output|validation|diagnostics)([\\/]|$)|^\.git(ignore|attributes)$'
$files=@(Get-ChildItem -LiteralPath $root -Recurse -File -Force|Where-Object {$_.FullName.Substring($root.Length+1) -notmatch $skip -and -not $_.FullName.StartsWith($out)})
function New-ReleaseZip([string]$Path,[string]$RootName){
    # Forward-slash entry names: Windows PowerShell 5.1 CreateFromDirectory writes backslashes.
    if(Test-Path -LiteralPath $Path){Remove-Item -LiteralPath $Path -Confirm:$false}
    $stream=[IO.File]::Open($Path,'CreateNew');$archive=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create)
    try{foreach($file in $files){$name=$RootName+'/'+$file.FullName.Substring($root.Length+1).Replace('\','/');$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$file.FullName,$name,[IO.Compression.CompressionLevel]::Optimal)}}
    finally{$archive.Dispose();$stream.Dispose()}
}
function Write-Sha256([string]$Path){
    $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText($Path+'.sha256',$hash+'  '+[IO.Path]::GetFileName($Path)+"`n",[Text.UTF8Encoding]::new($false))
    return $hash
}
$zip=Join-Path $out ('Intune-App-Automation-'+$Version+'.zip');New-ReleaseZip $zip ('Intune-App-Automation-'+$Version)
$payload=Join-Path $env:TEMP ('iaa-payload-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.zip');New-ReleaseZip $payload 'Intune-App-Automation'
$exe=Join-Path $out ('IntuneAppAutomation-'+$Version+'.exe')
try{& (Join-Path $PSScriptRoot 'Build-SingleExe.ps1') -ArchivePath $payload -OutputPath $exe|Out-Null}finally{Remove-Item -LiteralPath $payload -Confirm:$false}
Write-Output ('ZIP '+(Write-Sha256 $zip)+' '+$zip)
Write-Output ('EXE '+(Write-Sha256 $exe)+' '+$exe)
