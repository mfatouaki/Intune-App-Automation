$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$state=Join-Path $env:TEMP ('IAA-Launch-'+[guid]::NewGuid().ToString('N').Substring(0,6))
$launcher=Join-Path $root 'Start-IntuneAutomation.ps1'
$arguments='-NoProfile -STA -File "'+$launcher+'" -StateDirectory "'+$state+'"'
$stdoutPath=$state+'-stdout.log'; $stderrPath=$state+'-stderr.log'; $process=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
try {
 $deadline=[DateTime]::UtcNow.AddSeconds(25)
 $windowElement=$null
 while([DateTime]::UtcNow -lt $deadline) {
  $process.Refresh()
  if($process.HasExited){throw ('Launcher exit '+$process.ExitCode+' / '+[IO.File]::ReadAllText($stdoutPath)+' / '+[IO.File]::ReadAllText($stderrPath))}
  if($process.MainWindowHandle -ne [IntPtr]::Zero) {
   $candidate=[Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
   $condition=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'Applications')
   if($candidate.FindFirst([Windows.Automation.TreeScope]::Descendants,$condition)){$windowElement=$candidate;break}
  }
  Start-Sleep -Milliseconds 200
 }
 if(-not $windowElement){throw 'Delivered main window did not initialize'}
 $pattern=$windowElement.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern)
 $pattern.Close()
 if(-not $process.WaitForExit(10000) -or [IO.File]::ReadAllText($stderrPath).Trim()){throw 'Delivered launcher did not close cleanly'}
 Write-Output 'PASS: exact delivered Start-IntuneAutomation.ps1 opens the actual WPF application with its sample configuration and closes cleanly. No Graph or source operation performed.'
} finally {if(-not $process.HasExited){$process.Kill()};$process.Dispose()}
