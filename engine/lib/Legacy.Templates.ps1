$ErrorActionPreference = 'Stop'

function Get-AppForgeProperty($Object, [string]$Name, $Default = $null) {
    if ($null -eq $Object) { return ,$Default }
    if ($Object -is [Collections.IDictionary]) {
        if ($Object.Keys -contains $Name) { return ,($Object[$Name]) }
        return ,$Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($property) { return ,($property.Value) }
    return ,$Default
}

function Convert-AppForgeVersion([string]$Value) {
    $normalized = $Value.Trim() -replace '^v', ''
    if ($normalized -notmatch '^\d+(?:\.\d+){0,3}$') { throw 'A stable numeric version is required.' }
    $parts = $normalized.Split('.')
    while ($parts.Count -lt 4) { $parts += '0' }
    return [Version]($parts -join '.')
}

function Convert-AppForgeLiteral([string]$Value) {
    # PowerShell also recognises typographic apostrophes as quote delimiters.
    # Escape every recognised single quote while preserving the vendor's text.
    $literal = $Value.Replace("'", "''")
    foreach ($code in @(0x2018, 0x2019, 0x201A, 0x201B)) {
        $quote = [string][char]$code
        $literal = $literal.Replace($quote, $quote + $quote)
    }
    return "'" + $literal + "'"
}

function Assert-AppForgePath([string]$Path) {
    $resolved = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetFullPath($script:AppForgeRoot).TrimEnd('\')
    if (-not $resolved.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Path is outside the application''s private data directory.' }
    $ancestor = $resolved
    while ($ancestor.Length -ge $root.Length) {
        if (Test-Path -LiteralPath $ancestor) {
            if ((Get-Item -LiteralPath $ancestor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Links and junctions are not allowed in the application data directory.' }
        }
        $ancestor = [IO.Path]::GetDirectoryName($ancestor)
        if (-not $ancestor) { break }
    }
    return $resolved
}

function Write-AppForgeJSON([string]$Path, $Value) {
    $target = Assert-AppForgePath $Path
    $directory = [IO.Path]::GetDirectoryName($target)
    if (-not (Test-Path -LiteralPath $directory)) { $null = New-Item -ItemType Directory -Path $directory -Force }
    $temporary = Assert-AppForgePath (Join-Path $directory ([Guid]::NewGuid().ToString('N').Substring(0,12) + '.tmp'))
    [IO.File]::WriteAllText($temporary, (ConvertTo-Json -InputObject $Value -Depth 40), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $target -Force
}

function Read-AppForgeJSON([string]$Path) {
    $target = Assert-AppForgePath $Path
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { return $null }
    if ((Get-Item -LiteralPath $target).Length -gt 4194304) { throw 'Configuration file exceeds the size limit.' }
    return ([IO.File]::ReadAllText($target) | ConvertFrom-Json)
}

function Get-AppForgeConfig {
    return Read-AppForgeJSON (Join-Path $script:AppForgeRoot 'settings.json')
}

function Get-AppForgeRecipeFields {
    return @('id','name','vendor','description','version','sourceType','repository','assetPattern','sourceURL','versionPath','urlPath','hashPath','downloadTemplate','checksumTemplate','packageId','installerLocale','localSourceFolder','downloadHosts','downloadURL','expectedInstallerSha256','installerType','installerName','installArgs','uninstallPath','uninstallArgs','productCode','closeProcesses','publisher','detectionType','detectionPath','detectionValue','updatePolicy','usePsadt','customDeploymentScriptPath','customDeploymentScriptSha256')
}

function Get-AppForgeRecipeHash($Recipe) {
    $properties = [ordered]@{}
    foreach ($field in (Get-AppForgeRecipeFields)) {
        if ($field -ne 'updatePolicy') { $properties[$field] = [string](Get-AppForgeProperty $Recipe $field $(if ($field -eq 'usePsadt') { $true } else { '' })) }
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes(($properties | ConvertTo-Json -Compress))
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($algorithm.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant() }
    finally { $algorithm.Dispose() }
}

function Convert-AppForgeCanonicalValue($Value) {
    if ($null -eq $Value) { return $null }
    # PowerShell can wrap pipeline strings as PSCustomObject. A scalar must
    # never become {Length: ...} in an immutable package manifest.
    if ($Value -is [string] -or $Value -is [ValueType]) { return $Value }
    if ($Value -is [Array]) {
        $items = @($Value | ForEach-Object { Convert-AppForgeCanonicalValue $_ })
        return ,$items
    }
    if ($Value -is [Collections.IDictionary] -or $Value -is [PSCustomObject]) {
        $ordered = [ordered]@{}
        $names = if ($Value -is [Collections.IDictionary]) { @($Value.Keys) } else { @($Value.PSObject.Properties.Name) }
        foreach ($name in @($names | Sort-Object -CaseSensitive)) { $ordered[[string]$name] = Convert-AppForgeCanonicalValue (Get-AppForgeProperty $Value ([string]$name)) }
        return [PSCustomObject]$ordered
    }
    return $Value
}

function Convert-AppForgeRecipe($Raw, $Previous) {
    $result = [ordered]@{}
    foreach ($field in (Get-AppForgeRecipeFields)) {
        $value = if ($field -eq 'usePsadt') { (Get-AppForgeProperty $Raw $field $true) -eq $true } else { ([string](Get-AppForgeProperty $Raw $field '')).Trim() }
        $maximum = if ($field -eq 'description') { 1000 } else { 500 }
        if (([string]$value).Length -gt $maximum -or $value -match '[\x00-\x1f]') { throw ('Invalid field: ' + $field) }
        $result[$field] = $value
    }
    if ($result.id -notmatch '^[a-zA-Z0-9_-]{1,80}$' -or -not $result.name -or -not $result.vendor) { throw 'Invalid application identity.' }
    $null = Convert-AppForgeVersion $result.version
    if ($result.installerType -notin @('exe','msi') -or $result.sourceType -notin @('github','json','manual','winget','local','scoop') -or $result.detectionType -notin @('file','registry','msi')) { throw 'Invalid configuration type.' }
    if ($result.updatePolicy -notin @('prepare','notify')) { $result.updatePolicy = 'notify' }
    $result.usePsadt = $result.usePsadt -eq $true
    $context=Get-AFRunAsAccount $Raw
    if($context -eq 'user'){$result.runAsAccount='user'}
    if ($result.customDeploymentScriptPath -and (-not $result.usePsadt -or $result.customDeploymentScriptPath -notmatch '^[a-zA-Z]:\\[^<>"|?*]+\.ps1$' -or $result.customDeploymentScriptSha256 -notmatch '^[a-fA-F0-9]{64}$')) { throw 'Custom PSADT requires an absolute .ps1 path, a trusted SHA-256 and PSADT enabled.' }
    if (-not $result.usePsadt -and ($result.installArgs -match '[&|<>^%]' -or $result.uninstallArgs -match '[&|<>^%]' -or $result.uninstallPath -replace '%(?:ProgramFiles(?:\(x86\))?|SystemRoot|LOCALAPPDATA|APPDATA|USERPROFILE)%', '' -match '[&|<>^%]')) { throw 'Direct packaging does not allow shell metacharacters. Use PSADT for complex commands.' }
    if ($result.installerName -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,119}\.(exe|msi)$' -or [IO.Path]::GetExtension($result.installerName) -ne ('.' + $result.installerType)) { throw 'A simple EXE/MSI filename is required.' }
    if ($result.closeProcesses -and @($result.closeProcesses.Split(',') | Where-Object { $_.Trim() -notmatch '^[a-zA-Z0-9_+.-]+$' }).Count) { throw 'Invalid process names.' }
    if ($result.expectedInstallerSha256 -and $result.expectedInstallerSha256 -notmatch '^[a-fA-F0-9]{64}$') { throw 'Invalid installer SHA-256.' }
    if ($result.detectionType -eq 'msi' -and $result.productCode -notmatch '^\{[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\}$' -and -not ($result.installerType -eq 'msi' -and $result.productCode -ceq 'auto')) { throw 'Use an MSI product code {GUID}, or auto to read it from an MSI installer during packaging.' }
    if ($result.installerType -eq 'exe' -and (-not $result.installArgs -or -not $result.uninstallPath)) { throw 'Silent install and EXE uninstall commands are required.' }
    $filePattern=if($context -eq 'user'){'^(?:[a-zA-Z]:\\|%(?:ProgramFiles(?:\(x86\))?|LOCALAPPDATA|APPDATA|USERPROFILE)%\\)'}else{'^(?:[a-zA-Z]:\\|%ProgramFiles%\\|%ProgramFiles\(x86\)%\\)'}
    if ($result.detectionType -eq 'file' -and $result.detectionPath -notmatch $filePattern) { throw 'An absolute detection path matching the install context is required.' }
    $registryPattern=if($context -eq 'user'){'^HK(?:LM|CU):\\'}else{'^HKLM:\\'}
    if ($result.detectionType -eq 'registry' -and ($result.detectionPath -notmatch $registryPattern -or -not $result.detectionValue)) { throw 'Registry detection requires an HKLM key (or HKCU in User context) and a value name.' }
    if($context -eq 'system' -and $result.uninstallPath -match '%(?:LOCALAPPDATA|APPDATA|USERPROFILE)%'){throw 'A user-profile uninstaller path cannot run in SYSTEM context.'}
    foreach ($field in @('downloadURL','sourceURL')) {
        if ($result[$field]) {
            $uri = [Uri]$result[$field]
            if (-not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or $uri.Port -ne 443 -or $uri.UserInfo -or $uri.Fragment -or $uri.HostNameType -ne [UriHostNameType]::Dns) { throw 'Public HTTPS source without embedded credentials is required.' }
        }
    }
    if ($result.sourceType -eq 'github' -and ($result.repository -notmatch '^[a-zA-Z0-9_][\w.-]*/[a-zA-Z0-9_][\w.-]*$' -or $result.assetPattern -notmatch '^[\w.*? -]+$')) { throw 'Invalid GitHub repository or asset selector.' }
    if ($result.downloadHosts -and @($result.downloadHosts.Split(',') | Where-Object { $_.Trim() -notmatch '^[a-zA-Z0-9][a-zA-Z0-9.-]*\.[a-zA-Z]{2,}$' }).Count) { throw 'Invalid download domain list.' }
    if ($result.sourceType -eq 'scoop') { $null = Assert-AppForgeScoopSource $result.sourceURL }
    if ($result.sourceType -eq 'json') {
        if (-not $result.sourceURL -or -not $result.downloadHosts -or $result.versionPath -notmatch '^\w+(?:\.\w+)*$' -or ($result.urlPath -and $result.urlPath -notmatch '^\w+(?:\.\w+)*$') -or ($result.hashPath -and $result.hashPath -notmatch '^\w+(?:\.\w+)*$') -or (([bool]$result.urlPath) -eq ([bool]$result.downloadTemplate))) { throw 'JSON source requires version path, approved hosts and either a URL path or URL template.' }
        if ($result.hashPath -and $result.checksumTemplate) { throw 'Use either a JSON hash field or a checksum file, not both.' }
        foreach ($template in @($result.downloadTemplate, $result.checksumTemplate) | Where-Object { $_ }) {
            if ([regex]::Matches($template, '\{[^}]*\}') | Where-Object { $_.Value -notin @('{version}','{major}','{minor}','{build}','{revision}') }) { throw 'Unsupported URL template parameter.' }
            $sample = [regex]::Replace($template, '\{(?:version|major|minor|build|revision)\}', '1')
            $uri = [Uri]$sample
            if ($sample -match '[{}]' -or -not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or $uri.Port -ne 443 -or $uri.UserInfo -or $uri.Fragment -or $uri.HostNameType -ne [UriHostNameType]::Dns -or $template.Split('/')[2] -match '[{}]') { throw 'HTTPS template with a fixed host is required.' }
        }
    }
    if ($result.sourceType -eq 'winget') {
        if ($result.packageId -notmatch '^[a-zA-Z0-9][a-zA-Z0-9+_-]*(?:\.[a-zA-Z0-9][a-zA-Z0-9+_-]*)+$' -or $result.packageId.Length -gt 120 -or -not $result.downloadHosts -or ($result.installerLocale -and $result.installerLocale -notmatch '^[a-zA-Z]{2,3}(?:-[a-zA-Z0-9]{2,8})*$')) { throw 'A valid WinGet ID, approved hosts and optional installer language are required.' }
    }
    if ($result.sourceType -eq 'local') {
        $result.localSourceFolder=Assert-AFSourcePath $result.localSourceFolder -SyntaxOnly
    }
    $result.suspended = (Get-AppForgeProperty $Raw 'suspended' $false) -eq $true
    $result.monitored = (Get-AppForgeProperty $Raw 'monitored' $false) -eq $true
    $result.reviewed = $false
    $result.reviewedAt = $null
    $normalized = [PSCustomObject]$result
    if ($Previous -and (Get-AppForgeRecipeHash $normalized) -eq (Get-AppForgeRecipeHash $Previous)) {
        $normalized.reviewed = (Get-AppForgeProperty $Previous 'reviewed' $false) -eq $true
        $normalized.reviewedAt = Get-AppForgeProperty $Previous 'reviewedAt'
    }
    return $normalized
}

function Get-AppForgeRecipe($Config, [string]$Id, [switch]$RequireReview) {
    if ($Id -notmatch '^[a-zA-Z0-9_-]{1,80}$') { throw 'Invalid local application ID.' }
    $matches = @($Config.recipes | Where-Object { $_.id -ceq $Id })
    if ($matches.Count -ne 1) { throw 'Application is outside the authorized catalog.' }
    if ($RequireReview -and $matches[0].reviewed -ne $true) { throw 'Complete this application''s configuration before continuing.' }
    return $matches[0]
}

function New-AppForgeTemplates($Recipe) {
    $context=Get-AFRunAsAccount $Recipe
    if ((Get-AppForgeProperty $Recipe 'usePsadt' $true) -ne $true) {
        $installCmd = '@echo off' + "`r`n" + '"%~dp0' + $Recipe.installerName + '" ' + $Recipe.installArgs + "`r`n" + 'exit /b %ERRORLEVEL%' + "`r`n"
        if ($Recipe.installerType -eq 'msi') { $installCmd = '@echo off' + "`r`n" + 'msiexec.exe /i "%~dp0' + $Recipe.installerName + '" /qn /norestart ' + $Recipe.installArgs + "`r`n" + 'exit /b %ERRORLEVEL%' + "`r`n" }
        $uninstallCmd = if ($Recipe.installerType -eq 'msi') { '@echo off' + "`r`n" + 'msiexec.exe /x "%~dp0' + $Recipe.installerName + '" /qn /norestart' + "`r`n" + 'exit /b %ERRORLEVEL%' + "`r`n" } else { '@echo off' + "`r`n" + '"' + $Recipe.uninstallPath + '" ' + $Recipe.uninstallArgs + "`r`n" + 'exit /b %ERRORLEVEL%' + "`r`n" }
        if ($Recipe.detectionType -eq 'file') {
            $read = '$path = [Environment]::ExpandEnvironmentVariables(' + (Convert-AppForgeLiteral $Recipe.detectionPath) + ")`n" + 'if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { exit 1 }' + "`n" + '$installed = (Get-Item -LiteralPath $path).VersionInfo.ProductVersion' + "`n" + 'if (-not $installed) { $installed = (Get-Item -LiteralPath $path).VersionInfo.FileVersion }'
            $presence = '$exists = Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables(' + (Convert-AppForgeLiteral $Recipe.detectionPath) + ')) -PathType Leaf'
        } else {
            $registryPath = if ($Recipe.detectionType -eq 'msi') { $(if($context -eq 'user'){'HKCU:'}else{'HKLM:'})+'\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\' + $Recipe.productCode } else { $Recipe.detectionPath }
            $registryValue = if ($Recipe.detectionType -eq 'msi') { 'DisplayVersion' } else { $Recipe.detectionValue }
            $read = '$installed = (Get-ItemProperty -LiteralPath ' + (Convert-AppForgeLiteral $registryPath) + ' -Name ' + (Convert-AppForgeLiteral $registryValue) + ').' + (Convert-AppForgeLiteral $registryValue)
            $presence = '$exists = Test-Path -LiteralPath ' + (Convert-AppForgeLiteral $registryPath)
        }
        $detection = "`$ErrorActionPreference = 'Stop'`nfunction Convert-AppVersion([string]`$value) { if (`$value -notmatch '^\s*(\d+(?:\.\d+){0,3})(?:\s|`$)') { throw 'Unsupported version' }; `$parts = `$Matches[1].Split('.'); while (`$parts.Count -lt 4) { `$parts += '0' }; return [Version](`$parts -join '.') }`ntry {`n" + $read + "`n    if ((Convert-AppVersion `$installed) -ge (Convert-AppVersion '__APPFORGE_VERSION__')) { Write-Output 'Detected: minimum version satisfied'; exit 0 }; exit 1`n} catch { exit 1 }`n"
        $requirement = '$ErrorActionPreference = ''Stop''' + "`ntry {`n" + $presence + "`nif (`$exists) { Write-Output 1 } else { Write-Output 0 }`nexit 0`n} catch { Write-Output 0; exit 0 }`n"
        $settings = [ordered]@{ displayName = $Recipe.name; publisher = $Recipe.vendor; version = '__APPFORGE_VERSION__'; installCommandLine = 'cmd.exe /d /c Install-AppForge.cmd'; uninstallCommandLine = 'cmd.exe /d /c Uninstall-AppForge.cmd'; setupFile = 'Install-AppForge.cmd'; architecture = 'x64'; runAsAccount = 'system' }
        $settings.runAsAccount=$context
        if($context -eq 'user' -and $Recipe.installerType -eq 'msi'){$installCmd=$installCmd.Replace('/qn /norestart ', '/qn /norestart ALLUSERS="" MSIINSTALLPERUSER=1 ')}
        return @{ 'Install-AppForge.cmd' = $installCmd; 'Uninstall-AppForge.cmd' = $uninstallCmd; 'Detect-App.ps1' = $detection; 'Require-Installed.ps1' = $requirement; 'intune-settings.json' = ($settings | ConvertTo-Json -Depth 8) }
    }
    $install = 'Start-ADTProcess -FilePath (Join-Path $adtSession.DirFiles ' + (Convert-AppForgeLiteral $Recipe.installerName) + ') -ArgumentList ' + (Convert-AppForgeLiteral $Recipe.installArgs)
    $uninstall = 'Start-ADTProcess -FilePath ([Environment]::ExpandEnvironmentVariables(' + (Convert-AppForgeLiteral $Recipe.uninstallPath) + '))'
    if ($Recipe.uninstallArgs) { $uninstall += ' -ArgumentList ' + (Convert-AppForgeLiteral $Recipe.uninstallArgs) }
    if ($Recipe.installerType -eq 'msi') {
        $install = 'Start-ADTMsiProcess -Action Install -FilePath (Join-Path $adtSession.DirFiles ' + (Convert-AppForgeLiteral $Recipe.installerName) + ')'
        if ($Recipe.installArgs) { $install += ' -ArgumentList ' + (Convert-AppForgeLiteral $Recipe.installArgs) }
        $uninstall = 'Start-ADTMsiProcess -Action Uninstall -FilePath (Join-Path $adtSession.DirFiles ' + (Convert-AppForgeLiteral $Recipe.installerName) + ')'
    }
    $processes = @($Recipe.closeProcesses.Split(',') | ForEach-Object { if ($_.Trim()) { Convert-AppForgeLiteral $_.Trim() } }) -join ', '
    $deployment = @'
[CmdletBinding()]
param(
    [ValidateSet('Install','Uninstall')][string]$DeploymentType = 'Install',
    [ValidateSet('Auto','Interactive','NonInteractive','Silent')][string]$DeployMode = 'Silent',
    [switch]$SuppressRebootPassThru
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$adtSession = @{
    AppVendor = {{vendor}}
    AppName = {{name}}
    AppVersion = '__APPFORGE_VERSION__'
    AppArch = 'x64'
    AppLang = 'EN'
    AppRevision = '01'
    AppSuccessExitCodes = @(0)
    AppRebootExitCodes = @(1641,3010)
    AppProcessesToClose = @({{processes}})
    AppScriptVersion = '1.0.0'
    AppScriptDate = '2026-11-17'
    AppScriptAuthor = 'AppForge'
    DeployAppScriptFriendlyName = $MyInvocation.MyCommand.Name
    DeployAppScriptParameters = $PSBoundParameters
    DeployAppScriptVersion = '4.1.0'
}
try {
    $module = Join-Path $PSScriptRoot 'PSAppDeployToolkit\PSAppDeployToolkit.psd1'
    if (-not (Test-Path -LiteralPath $module -PathType Leaf)) { throw 'Official PSADT template missing.' }
    Import-Module -FullyQualifiedName @{ ModuleName = [Management.Automation.WildcardPattern]::Escape($module); ModuleVersion = '4.1.0' } -Force
    $parameters = Get-ADTBoundParametersAndDefaultValues -Invocation $MyInvocation
    $adtSession = Open-ADTSession @adtSession @parameters -PassThru
} catch { Write-Error $_ -ErrorAction Continue; exit 60008 }
try {
    $adtSession.InstallPhase = 'Pre-' + $adtSession.DeploymentType
    if ($adtSession.AppProcessesToClose.Count -gt 0) {
        Show-ADTInstallationWelcome -CloseProcesses $adtSession.AppProcessesToClose -AllowDefer -DeferTimes 3 -CheckDiskSpace
    }
    Show-ADTInstallationProgress
    $adtSession.InstallPhase = $adtSession.DeploymentType
    if ($adtSession.DeploymentType -eq 'Install') {
        {{install}}
    } else {
        {{uninstall}}
    }
    Close-ADTSession
} catch { Write-Error $_ -ErrorAction Continue; Close-ADTSession -ExitCode 60001 }
'@
    $replacements = @{ '{{vendor}}' = (Convert-AppForgeLiteral $Recipe.vendor); '{{name}}' = (Convert-AppForgeLiteral $Recipe.name); '{{processes}}' = $processes; '{{install}}' = $install; '{{uninstall}}' = $uninstall }
    $deployment = [regex]::Replace($deployment, '\{\{(?:vendor|name|processes|install|uninstall)\}\}', [Text.RegularExpressions.MatchEvaluator]{ param($match) return $replacements[$match.Value] })
    if($context -eq 'user'){
        $deployment=$deployment.Replace('    $adtSession = Open-ADTSession', "    `$adtSession.RequireAdmin = `$false`r`n    `$adtSession = Open-ADTSession")
        if($Recipe.installerType -eq 'msi'){$deployment=$deployment.Replace($install, ($install+' -AdditionalArgumentList ''ALLUSERS="" MSIINSTALLPERUSER=1'''))}
    }
    $custom = [string](Get-AppForgeProperty $Recipe 'customDeploymentScriptPath' '')
    if ($custom) {
        $custom = Assert-AppForgePlainPath $custom
        if ((Get-Item -LiteralPath $custom).Length -gt 1048576 -or (Get-FileHash -LiteralPath $custom -Algorithm SHA256).Hash -ine $Recipe.customDeploymentScriptSha256) { throw 'Custom PSADT script changed or exceeds the size limit.' }
        $deployment = [IO.File]::ReadAllText($custom)
        if (-not $deployment.Contains('__APPFORGE_VERSION__')) { throw 'Custom script must include __APPFORGE_VERSION__ for future versions.' }
    }
    if ($Recipe.detectionType -eq 'file') {
        $read = '$path = [Environment]::ExpandEnvironmentVariables(' + (Convert-AppForgeLiteral $Recipe.detectionPath) + ")`n" + 'if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { exit 1 }' + "`n" + '$installed = (Get-Item -LiteralPath $path).VersionInfo.ProductVersion' + "`n" + 'if (-not $installed) { $installed = (Get-Item -LiteralPath $path).VersionInfo.FileVersion }'
        $presence = '$exists = Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables(' + (Convert-AppForgeLiteral $Recipe.detectionPath) + ')) -PathType Leaf'
    } else {
        $registryPath = if ($Recipe.detectionType -eq 'msi') { $(if($context -eq 'user'){'HKCU:'}else{'HKLM:'})+'\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\' + $Recipe.productCode } else { $Recipe.detectionPath }
        $registryValue = if ($Recipe.detectionType -eq 'msi') { 'DisplayVersion' } else { $Recipe.detectionValue }
        $read = '$installed = (Get-ItemProperty -LiteralPath ' + (Convert-AppForgeLiteral $registryPath) + ' -Name ' + (Convert-AppForgeLiteral $registryValue) + ').' + (Convert-AppForgeLiteral $registryValue)
        $presence = '$exists = Test-Path -LiteralPath ' + (Convert-AppForgeLiteral $registryPath)
    }
    $detection = @'
$ErrorActionPreference = 'Stop'
function Convert-AppVersion([string]$value) {
    if ($value -notmatch '^\s*(\d+(?:\.\d+){0,3})(?:\s|$)') { throw 'Unsupported version' }
    $parts = $Matches[1].Split('.')
    while ($parts.Count -lt 4) { $parts += '0' }
    return [Version]($parts -join '.')
}
try {
{{read}}
    if ((Convert-AppVersion $installed) -ge (Convert-AppVersion '__APPFORGE_VERSION__')) {
        Write-Output 'Detected: minimum version satisfied'
        exit 0
    }
    exit 1
} catch { exit 1 }
'@
    $detection = $detection.Replace('{{read}}', $read)
    $requirement = '$ErrorActionPreference = ''Stop''' + "`ntry {`n" + $presence + "`n" + 'if ($exists) { Write-Output 1 } else { Write-Output 0 }' + "`nexit 0`n} catch { Write-Output 0; exit 0 }`n"
    $settings = [ordered]@{ displayName = $Recipe.name; publisher = $Recipe.vendor; version = '__APPFORGE_VERSION__'; installCommandLine = 'Invoke-AppDeployToolkit.exe -DeploymentType Install -DeployMode Silent'; uninstallCommandLine = 'Invoke-AppDeployToolkit.exe -DeploymentType Uninstall -DeployMode Silent'; architecture = 'x64'; runAsAccount = 'system'; runAs32Bit = $false; returnCodes = @{ '0' = 'success'; '1618' = 'retry'; '1641' = 'hardReboot'; '3010' = 'softReboot'; '60001' = 'failed'; '60008' = 'failed' } }
    $settings.runAsAccount=$context
    return @{ 'Invoke-AppDeployToolkit.ps1' = $deployment; 'Detect-App.ps1' = $detection; 'Require-Installed.ps1' = $requirement; 'intune-settings.json' = ($settings | ConvertTo-Json -Depth 8) }
}

function Write-AppForgeEvent([string]$Action, [string]$RecipeId, [string]$Message) {
    $path = Join-Path $script:AppForgeRoot 'events.json'
    $previous = @(Read-AppForgeJSON $path | Where-Object { $null -ne $_ })
    $event = @{ at = [DateTime]::UtcNow.ToString('o'); action = $Action; recipeId = $RecipeId; message = $Message }
    Write-AppForgeJSON $path @(@($event) + @($previous | Select-Object -First 199))
}

function Get-AppForgeBuild($Config, [string]$RecipeId) {
    $recipe = Get-AppForgeRecipe $Config $RecipeId
    $state = Read-AppForgeJSON (Join-Path $script:AppForgeRoot 'output\worker-state.json')
    $build = Get-AppForgeProperty (Get-AppForgeProperty $state 'lastBuilt') $RecipeId
    if (-not $build) { throw 'No prepared package for this application.' }
    $null = Convert-AppForgeVersion ([string]$build.version)
    $package = Assert-AppForgePath ([string]$build.packagePath)
    $prefix = (Join-Path $script:AppForgeRoot ('output\builds\' + $RecipeId)) + '\'
    if (-not $package.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetExtension($package) -ne '.intunewin' -or -not (Test-Path -LiteralPath $package -PathType Leaf)) { throw 'Package does not belong to this application.' }
    $directory = [IO.Path]::GetDirectoryName($package)
    $manifest = Read-AppForgeJSON (Join-Path $directory 'build-manifest.json')
    if ($manifest.applicationId -cne $RecipeId -or $manifest.configurationHash -ne (Get-AppForgeRecipeHash $recipe) -or $manifest.version -ne $build.version) { throw 'Package was prepared with another configuration. Prepare a new package after reviewing settings.' }
    if ($manifest.packageSha256 -notmatch '^[a-fA-F0-9]{64}$' -or (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash -ne $manifest.packageSha256) { throw 'Package hash changed or missing.' }
    $detectionPath = Assert-AppForgePath (Join-Path $directory 'Detect-App.ps1')
    if ((Get-FileHash -LiteralPath $detectionPath -Algorithm SHA256).Hash -ne $manifest.detectionScriptSha256) { throw 'Detection script changed since packaging.' }
    $templates = New-AppForgeTemplates $recipe
    $expectedDetection = $templates['Detect-App.ps1'].Replace("Convert-AppVersion '__APPFORGE_VERSION__'", ("Convert-AppVersion '" + $build.version + "'"))
    if ([IO.File]::ReadAllText($detectionPath) -cne $expectedDetection) { throw 'Detection differs from the authorized configuration.' }
    return @{ recipe = $recipe; manifest = $manifest; packagePath = $package; detectionPath = $detectionPath; requirementScript = $templates['Require-Installed.ps1']; version = [string]$build.version }
}
