# Our declarative registry strategy: real vendor entries, no wrapper marker.
function Convert-AFRegisteredIdentity($Identity) {
    if(-not $Identity){throw 'Registered detection requires a vendor product identity.'}
    $keys=Get-AppForgeProperty $Identity 'keyNames' @()
    $keys=@($keys|ForEach-Object {([string]$_).Trim()}|Where-Object {$_}|Select-Object -Unique)
    $name=[string](Get-AppForgeProperty $Identity 'displayName' '')
    $publisher=[string](Get-AppForgeProperty $Identity 'publisher' '')
    $value=[string](Get-AppForgeProperty $Identity 'versionValue' (Get-AppForgeProperty $Identity 'valueName' 'DisplayVersion'))
    $targetVersion=[string](Get-AppForgeProperty $Identity 'targetVersion' '')
    if($targetVersion){$targetVersion=(Convert-AppForgeVersion $targetVersion).ToString()}
    if($keys.Count -gt 8 -or @($keys|Where-Object {$_.Length -gt 240 -or $_ -match '[\\/\x00-\x1f*?]'}).Count){throw 'Registered product keys must be exact simple registry key names.'}
    if(-not $keys.Count -and -not $name){throw 'Registered detection needs a product key or an exact display name.'}
    if($name.Length -gt 240 -or $publisher.Length -gt 240 -or ($name+$publisher) -match '[\x00-\x1f]' -or $value -notmatch '^[A-Za-z][A-Za-z0-9]{0,63}$'){throw 'Invalid registered product name, publisher or version value.'}
    return [pscustomobject]@{keyNames=$keys;displayName=$name;publisher=$publisher;versionValue=$value;targetVersion=$targetVersion}
}
function New-AFRegisteredTemplates($App) {
    $identity=Convert-AFRegisteredIdentity $App.registeredIdentity
    $json=Convert-AppForgeLiteral ($identity|ConvertTo-Json -Depth 6 -Compress)
    $hive=if((Get-AFRunAsAccount $App) -eq 'user'){'CurrentUser'}else{'LocalMachine'}
    $common=@'
$ErrorActionPreference = 'Stop'
$identity = __IDENTITY__ | ConvertFrom-Json
function Get-IAARegistryRecords {
    $records = [Collections.Generic.List[object]]::new()
    foreach ($view in @([Microsoft.Win32.RegistryView]::Registry64,[Microsoft.Win32.RegistryView]::Registry32)) {
        $base = $null; $root = $null
        try {
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::__HIVE__, $view)
            $root = $base.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', $false)
            if (-not $root) { continue }
            foreach ($keyName in $root.GetSubKeyNames()) {
                $key = $null
                try {
                    $key = $root.OpenSubKey($keyName, $false)
                    if (-not $key) { continue }
                    $name = [string]$key.GetValue('DisplayName')
                    $publisher = [string]$key.GetValue('Publisher')
                    $keyMatch = @($identity.keyNames) -contains $keyName
                    $nameMatch = $identity.displayName -and $name -ieq $identity.displayName
                    if (-not ($keyMatch -or $nameMatch)) { continue }
                    if ($identity.publisher -and $publisher -ine $identity.publisher) { continue }
                    $records.Add([pscustomobject]@{
                        KeyName=$keyName; DisplayName=$name; Publisher=$publisher
                        DisplayVersion=[string]$key.GetValue($identity.versionValue)
                        QuietUninstallString=[string]$key.GetValue('QuietUninstallString')
                        UninstallString=[string]$key.GetValue('UninstallString')
                        WindowsInstaller=($key.GetValue('WindowsInstaller',0) -eq 1)
                    })
                } finally { if ($key) { $key.Dispose() } }
            }
        } finally { if ($root) { $root.Dispose() }; if ($base) { $base.Dispose() } }
    }
    return ,@($records.ToArray() | Group-Object { $_.KeyName+'|'+$_.DisplayVersion+'|'+$_.UninstallString+'|'+$_.QuietUninstallString } | ForEach-Object { $_.Group[0] })
}
function Get-IAARegisteredVersion($Entry) {
    $text = ([string]$Entry.DisplayVersion).Trim() -replace '^v',''
    if ($text -notmatch '^\d+(?:\.\d+){0,3}$') { return $null }
    $parts = $text.Split('.'); while ($parts.Count -lt 4) { $parts += '0' }
    try { return [Version]($parts -join '.') } catch { return $null }
}
'@
    $common=$common.Replace('__IDENTITY__',$json).Replace('__HIVE__',$hive)
    $detection=$common+@'

try {
    $entries = Get-IAARegistryRecords
    if ($entries.Count -ne 1) { exit 1 }
    $version = Get-IAARegisteredVersion $entries[0]
    if ($null -ne $version -and $version -ge [Version]'__APPFORGE_VERSION__') {
        Write-Output ('Detected vendor installation: '+$entries[0].DisplayName+' '+$version); exit 0
    }
    exit 1
} catch { exit 1 }
'@
    $requirement=$common+@'

try { if ((Get-IAARegistryRecords).Count -eq 1) { Write-Output 1 } else { Write-Output 0 }; exit 0 }
catch { Write-Output 0; exit 0 }
'@
    $uninstall=$common+@'

function Convert-IAARegisteredUninstall($Entry) {
    $quiet = [string]$Entry.QuietUninstallString
    $command = if ($quiet) { $quiet } else { [string]$Entry.UninstallString }
    if ($command.Length -gt 2048 -or $command -match '[\x00-\x1f&|<>^]') { throw 'Invalid registered uninstall command.' }
    $guid = '^\{[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\}$'
    if ($Entry.WindowsInstaller -and $Entry.KeyName -match $guid) {
        return @{file=(Join-Path $env:SystemRoot 'System32\msiexec.exe');arguments=('/x '+$Entry.KeyName+' /qn /norestart')}
    }
    if ($command -notmatch '^\s*(?:"(?<exe>[^"]+\.exe)"|(?<exe>[^"]+?\.exe))(?:\s+(?<args>.*))?\s*$') { throw 'A registered EXE or MSI uninstall command is required.' }
    $file = [Environment]::ExpandEnvironmentVariables($Matches['exe'])
    $arguments = [string]$Matches['args']
    if ([IO.Path]::GetFileName($file) -ieq 'msiexec.exe') {
        $match = [regex]::Match($arguments, '(?i)/(?:i|x)\s*(\{[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\})')
        if (-not $match.Success -or $Entry.KeyName -ine $match.Groups[1].Value) { throw 'MSI uninstall identity differs from the registered product.' }
        return @{file=(Join-Path $env:SystemRoot 'System32\msiexec.exe');arguments=('/x '+$match.Groups[1].Value+' /qn /norestart')}
    }
    if ($file -notmatch '^[A-Za-z]:\\' -or $file -match '[%&|<>^]') { throw 'Vendor uninstaller must have a local absolute path.' }
    if ([IO.Path]::GetFileName($file) -match '^(?i:cmd|powershell|pwsh|wscript|cscript|rundll32|mshta|regsvr32|installutil|schtasks|curl|wsl|bash|wmic|reg)\.exe$') { throw 'A shell or generic launcher cannot be a vendor uninstaller.' }
    $full = [IO.Path]::GetFullPath($file)
    $allowed = @(__ALLOWED__ | Where-Object { $_ } | ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd('\')+'\' })
    if (-not @($allowed | Where-Object { $full.StartsWith($_,[StringComparison]::OrdinalIgnoreCase) }).Count) { throw 'Vendor uninstaller is outside the configured installation context.' }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw 'Registered vendor uninstaller does not exist.' }
    $mode = __MODE__
    $family = __FAMILY__
    if ($mode -eq 'fixed') { $arguments = __ARGS__ }
    elseif (-not $quiet) {
        switch ($family) {
            'inno' { $arguments = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' }
            'nullsoft' { $arguments = ($arguments+' /S').Trim() }
            'burn' { $arguments = '/uninstall /quiet /norestart' }
            default { throw 'QuietUninstallString is absent; configure exact silent uninstall arguments.' }
        }
    }
    if (-not $arguments -or $arguments.Length -gt 1000 -or $arguments -match '[\x00-\x1f&|<>^%]') { throw 'Silent uninstall arguments are absent or unsafe.' }
    return @{file=$full;arguments=$arguments}
}
try {
    $entries = Get-IAARegistryRecords
    if ($entries.Count -eq 0) { exit 0 }
    if ($entries.Count -ne 1) { throw 'Multiple registered products match; uninstall blocked.' }
    $command = Convert-IAARegisteredUninstall $entries[0]
    $process = Start-Process -FilePath $command.file -ArgumentList $command.arguments -WindowStyle Hidden -Wait -PassThru
    exit $process.ExitCode
} catch { Write-Error $_ -ErrorAction Continue; exit 1 }
'@
    $allowed='$env:ProgramFiles,([Environment]::GetEnvironmentVariable(''ProgramFiles(x86)'')),(Join-Path $env:ProgramData ''Package Cache'')'
    if($hive -eq 'CurrentUser'){$allowed='$env:LOCALAPPDATA,$env:APPDATA,$env:ProgramFiles,([Environment]::GetEnvironmentVariable(''ProgramFiles(x86)''))'}
    $uninstall=$uninstall.Replace('__ALLOWED__',$allowed).Replace('__MODE__',(Convert-AppForgeLiteral ([string](Get-AppForgeProperty $App 'registeredUninstallMode' 'family')))).Replace('__FAMILY__',(Convert-AppForgeLiteral $App.installerFamily)).Replace('__ARGS__',(Convert-AppForgeLiteral $App.uninstallArgs))
    return @{'Detect-App.ps1'=$detection;'Require-Installed.ps1'=$requirement;'Uninstall-Vendor.ps1'=$uninstall}
}
