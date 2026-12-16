# Manual build only. Maintaining or opening the app never calls this script.
# Uses the existing Windows .NET Framework compiler and local WPF assemblies.
[CmdletBinding(SupportsShouldProcess=$true)]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$output=Join-Path $root 'engine/tools/UserPrompt'
$binary=Join-Path $output 'IntuneAppAutomation.UserPrompt.exe'
$relative='engine/tools/UserPrompt/IntuneAppAutomation.UserPrompt.exe'
$compiler=@(
    (Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET/Framework/v4.0.30319/csc.exe')
)|Where-Object {[IO.File]::Exists($_)}|Select-Object -First 1
if(-not $compiler){throw 'The Windows .NET Framework compiler is missing. Build on a Windows machine with .NET Framework 4.8; this script does not install dependencies.'}
$framework=Split-Path -Parent $compiler
$references=@(
    'System.dll','System.Core.dll','System.Xml.dll','System.Xaml.dll','System.Web.Extensions.dll',
    'WPF/WindowsBase.dll','WPF/PresentationCore.dll','WPF/PresentationFramework.dll'
)|ForEach-Object {Join-Path $framework $_}
$sources=@('AssemblyInfo.cs','Configuration.cs','ConflictPolicy.cs','DeferralStore.cs','Native.cs','Program.cs','PromptWindow.cs','PromptTexts.cs','PromptSession.cs')|ForEach-Object {Join-Path $PSScriptRoot $_}
foreach($path in @($references)+@($sources)+@((Join-Path $PSScriptRoot 'PromptWindow.xaml'),(Join-Path $PSScriptRoot 'UserPrompt.manifest'),(Join-Path $root 'branding/app.ico'))){
    if(-not [IO.File]::Exists($path)){throw ('Required local build file is missing: '+$path)}
}
if(-not $PSCmdlet.ShouldProcess($binary,'Compile the optional WPF component and refresh the local runtime inventory')){return}
$null=New-Item -ItemType Directory -Path $output -Force
$response=Join-Path $output 'build.rsp'
$stdout=Join-Path $output 'build.out.log';$stderr=Join-Path $output 'build.err.log'
$arguments=@('/nologo','/target:winexe','/platform:anycpu','/optimize+',
    ('/out:"'+$binary+'"'),
    ('/win32manifest:"'+(Join-Path $PSScriptRoot 'UserPrompt.manifest')+'"'),
    ('/win32icon:"'+(Join-Path $root 'branding/app.ico')+'"'),
    ('/resource:"'+(Join-Path $PSScriptRoot 'PromptWindow.xaml')+'",PromptWindow.xaml'))
$arguments+=@($references|ForEach-Object {'/reference:"'+$_+'"'})
$arguments+=@($sources|ForEach-Object {'"'+$_+'"'})
[IO.File]::WriteAllLines($response,[string[]]$arguments,[Text.UTF8Encoding]::new($true))
try{
    $process=Start-Process -FilePath $compiler -ArgumentList @('/noconfig',('@"'+$response+'"')) -WorkingDirectory $root -WindowStyle Hidden -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    if($process.ExitCode -ne 0 -or -not [IO.File]::Exists($binary)){
        throw ('WPF build failed. Read '+$stdout+' and '+$stderr+'.')
    }
}finally{if([IO.File]::Exists($response)){Remove-Item -LiteralPath $response}}
# The existing signing script regenerates these hashes again after signing.
$inventoryPath=Join-Path $root 'runtime-files.json'
$inventory=Get-Content -LiteralPath $inventoryPath -Raw|ConvertFrom-Json
$inventory.files=@(@($inventory.files|ForEach-Object {([string]$_).Replace('\','/')})+@($relative)|Sort-Object -Unique)
$hashes=[ordered]@{}
foreach($name in $inventory.files){
    $path=[IO.Path]::GetFullPath((Join-Path $root $name))
    if(-not $path.StartsWith($root+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -or -not [IO.File]::Exists($path)){throw ('Invalid runtime inventory path: '+$name)}
    $hashes[$name]=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}
$inventory.hashes=[pscustomobject]$hashes
[IO.File]::WriteAllText($inventoryPath,($inventory|ConvertTo-Json -Depth 8 -Compress),[Text.UTF8Encoding]::new($false))
Write-Output ('Built '+$binary+'. Sign the release before distribution. No dialog or installer was executed.')
