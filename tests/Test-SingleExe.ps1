[CmdletBinding()]
param([Parameter(Mandatory)][string]$ExecutablePath)
$ErrorActionPreference='Stop'
$exe=(Resolve-Path -LiteralPath $ExecutablePath).Path
$root=Join-Path $env:TEMP ('IAA-Single-'+[guid]::NewGuid().ToString('N').Substring(0,8))
function Run-Bundle([string]$Mode){
    $process=Start-Process -FilePath $exe -ArgumentList @($Mode,('"'+$root+'"')) -WindowStyle Hidden -Wait -PassThru
    if($process.ExitCode -ne 0){throw ('Bundle failed: '+$Mode+'; inspect '+$root)}
}
Run-Bundle '--verify'
if(-not (Test-Path -LiteralPath (Join-Path $root 'lib\Runner.ps1'))){throw 'Runtime files were not extracted.'}
Write-Output 'PASS: real embedded payload extraction and runtime inventory verification.'
$config=Join-Path $root 'apps.json'
[IO.File]::AppendAllText($config,"`r`n ")
$configHash=(Get-FileHash -LiteralPath $config).Hash
$state=Join-Path $root 'state';$null=New-Item -ItemType Directory -Path $state -Force
$sentinel=Join-Path $state 'preserve-test.txt';[IO.File]::WriteAllText($sentinel,'user state')
$runtime=Join-Path $root 'lib\Runner.ps1'
$runtimeHash=(Get-FileHash -LiteralPath $runtime).Hash
Remove-Item -LiteralPath $runtime
Run-Bundle '--verify'
if((Get-FileHash -LiteralPath $runtime).Hash -ne $runtimeHash){throw 'Missing runtime file was not restored.'}
if((Get-FileHash -LiteralPath $config).Hash -ne $configHash){throw 'Configuration was overwritten.'}
Write-Output 'PASS: relaunch repairs a missing runtime file and preserves edited apps.json.'
[IO.File]::WriteAllText((Join-Path $root '.bundle-version'),'older release')
Run-Bundle '--verify'
if((Get-FileHash -LiteralPath $config).Hash -ne $configHash -or [IO.File]::ReadAllText($sentinel) -ne 'user state'){throw 'Update extraction lost user data.'}
Write-Output 'PASS: release refresh preserves configuration and user state.'
Run-Bundle '--smoke'
$image=Join-Path $root 'diagnostics\smoke-state\portable-ui.png'
if(-not (Test-Path -LiteralPath $image)){throw 'WPF smoke rendering image is missing.'}
Write-Output 'PASS: single EXE launches the actual WPF console in diagnostic mode.'
Write-Output ('Diagnostic folder: '+$root)
