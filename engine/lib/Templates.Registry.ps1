function New-AFRegistryTemplates($App) {
    $pattern=Convert-AppForgeLiteral $App.registryDisplayName
    $roots=if((Get-AFRunAsAccount $App) -eq 'user'){"@('HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')"}else{"@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')"}
    $common=@'
$ErrorActionPreference = 'Stop'
function Get-VendorEntries {
    $found = @(foreach ($root in __ROOTS__) {
        if (Test-Path -LiteralPath $root) {
            foreach ($key in (Get-ChildItem -LiteralPath $root)) {
                $entry = Get-ItemProperty -LiteralPath $key.PSPath
                if ([regex]::IsMatch([string]$entry.DisplayName, __PATTERN__, [Text.RegularExpressions.RegexOptions]::IgnoreCase, [TimeSpan]::FromSeconds(1))) { $entry }
            }
        }
    })
    return ,$found
}
'@
    $common=$common.Replace('__ROOTS__',$roots).Replace('__PATTERN__',$pattern)
    $detection=$common+@'

try {
    $entries = Get-VendorEntries
    if ($entries.Count -ne 1) { exit 1 }
    if ([string]$entries[0].DisplayVersion -notmatch '^\s*(\d+(?:\.\d+){0,3})(?:\s|$)') { exit 1 }
    $parts = $Matches[1].Split('.'); while ($parts.Count -lt 4) { $parts += '0' }
    if ([Version]($parts -join '.') -ge [Version]'__APPFORGE_VERSION__') { Write-Output 'Detected: minimum version satisfied'; exit 0 }
    exit 1
} catch { exit 1 }
'@
    $requirement=$common+"`ntry { if ((Get-VendorEntries).Count -eq 1) { Write-Output 1 } else { Write-Output 0 }; exit 0 } catch { Write-Output 0; exit 0 }"
    $uninstall=$common+@'

try {
    $entries = Get-VendorEntries
    if ($entries.Count -eq 0) { exit 0 }
    if ($entries.Count -ne 1) { throw 'Multiple matching products; uninstall blocked.' }
    $command = [string]$entries[0].UninstallString
    if ($command -notmatch '^\s*(?:"(?<exe>[^"\r\n]+\.exe)"|(?<exe>[^"\r\n]+?\.exe))(?:\s+.*)?$') { throw 'Unsupported vendor uninstaller command.' }
    $file = [Environment]::ExpandEnvironmentVariables($Matches['exe'])
    if ($file -notmatch '^[A-Za-z]:\\' -or -not (Test-Path -LiteralPath $file -PathType Leaf)) { throw 'Local vendor uninstaller not found.' }
    $full = [IO.Path]::GetFullPath($file)
    $allowed = @(__ALLOWED__ | Where-Object { $_ } | ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd('\') + '\' })
    if (-not @($allowed | Where-Object { $full.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count) { throw 'Uninstaller is outside the authorized install context.' }
    if ([IO.Path]::GetFileName($full) -match '^(?:cmd|powershell|pwsh|wscript|cscript|rundll32|msiexec)\.exe$') { throw 'Shell or generic launcher cannot be a vendor uninstaller.' }
    $process = Start-Process -FilePath $full -ArgumentList __ARGS__ -Wait -PassThru
    exit $process.ExitCode
} catch { Write-Error $_ -ErrorAction Continue; exit 1 }
'@
    $allowed=if((Get-AFRunAsAccount $App) -eq 'user'){"`$env:LOCALAPPDATA,`$env:APPDATA,`$env:ProgramFiles,`${env:ProgramFiles(x86)}"}else{"`$env:ProgramFiles,`${env:ProgramFiles(x86)}"}
    $uninstall=$uninstall.Replace('__ALLOWED__',$allowed).Replace('__ARGS__',(Convert-AppForgeLiteral $App.registryUninstallArgs))
    return @{'Detect-App.ps1'=$detection;'Require-Installed.ps1'=$requirement;'Uninstall-Vendor.ps1'=$uninstall}
}
