# Metadata providers. No installer or downloaded script is executed here.
. (Join-Path $PSScriptRoot 'Sources.Cache.ps1')
. (Join-Path $PSScriptRoot 'Sources.Index.ps1')
function Get-AppForgeToolkitInventory([string]$Folder) {
    $root = Assert-AppForgePlainPath $Folder -Directory
    $queue = [Collections.Generic.Queue[string]]::new(); $queue.Enqueue($root)
    $files = [Collections.Generic.List[object]]::new(); $total = [long]0
    while ($queue.Count) {
        $directory = $queue.Dequeue()
        foreach ($item in @(Get-ChildItem -LiteralPath $directory -Force)) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'PSADT template contains a link or junction.' }
            if ($item.PSIsContainer) { $queue.Enqueue($item.FullName) }
            else {
                $total += $item.Length
                if ($files.Count -ge 10000 -or $total -gt 536870912) { throw 'PSADT template exceeds the size limit.' }
                $relative = $item.FullName.Substring($root.Length+1)
                $files.Add(@{ relative = $relative; path = $item.FullName; sha256 = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant() })
            }
        }
    }
    foreach ($required in @('PSAppDeployToolkit\PSAppDeployToolkit.psd1','Invoke-AppDeployToolkit.exe')) {
        if (-not @($files | Where-Object { $_.relative -ceq $required }).Count) { throw 'Official PSADT template is incomplete.' }
    }
    if (@($files | Where-Object { $_.relative.StartsWith('Files\',[StringComparison]::OrdinalIgnoreCase) }).Count) { throw 'The PSADT template Files directory must be empty.' }
    $manifest = Import-PowerShellDataFile -Path ([Management.Automation.WildcardPattern]::Escape((Join-Path $root 'PSAppDeployToolkit\PSAppDeployToolkit.psd1')))
    if ([Version]$manifest.ModuleVersion -lt [Version]'4.1.0' -or [Version]$manifest.ModuleVersion -ge [Version]'5.0.0') { throw 'PSADT 4.x (4.1.0 or later) required.' }
    $canonical = (@($files | Sort-Object relative | ForEach-Object { $_.relative + ':' + $_.sha256 }) -join [string][char]10)
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { $hash = [BitConverter]::ToString($algorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($canonical))).Replace('-','').ToLowerInvariant() }
    finally { $algorithm.Dispose() }
    return @{ root = $root; files = @($files.ToArray()); hash = $hash; version = [string]$manifest.ModuleVersion }
}
function Assert-AppForgePlainPath([string]$Path, [switch]$Directory) {
    if ($Path -notmatch '^[a-zA-Z]:\\' -or $Path -match '[\x00-\x1f"<>|?*]') { throw 'An explicit local Windows path is required.' }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full -eq [IO.Path]::GetPathRoot($full).TrimEnd('\')) { throw 'A drive root cannot be selected.' }
    $ancestor = $full
    while ($ancestor) {
        if (Test-Path -LiteralPath $ancestor) {
            if ((Get-Item -LiteralPath $ancestor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Links and junctions are not allowed.' }
        }
        $ancestor = [IO.Path]::GetDirectoryName($ancestor)
    }
    if ($Directory -and -not (Test-Path -LiteralPath $full -PathType Container)) { throw 'Selected folder not found.' }
    return $full
}
function Assert-AppForgePublicAddress([Net.IPAddress]$Address) {
    if ($Address.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) { return $false }
    $b = $Address.GetAddressBytes()
    if ($b[0] -in @(0,10,127) -or $b[0] -ge 224 -or ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127) -or ($b[0] -eq 169 -and $b[1] -eq 254) -or ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or ($b[0] -eq 192 -and $b[1] -eq 168)) { return $false }
    if (($b[0] -eq 192 -and $b[1] -eq 0 -and $b[2] -in @(0,2)) -or ($b[0] -eq 198 -and $b[1] -in @(18,19)) -or ($b[0] -eq 198 -and $b[1] -eq 51 -and $b[2] -eq 100) -or ($b[0] -eq 203 -and $b[1] -eq 0 -and $b[2] -eq 113)) { return $false }
    return $true
}
function Get-AppForgeAllowedHosts($Recipe) {
    $hosts = @(([string](Get-AppForgeProperty $Recipe 'downloadHosts' '')).Split(',') | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
    if ($Recipe.sourceType -eq 'github') { $hosts += @('github.com','release-assets.githubusercontent.com','objects.githubusercontent.com') }
    if ($Recipe.sourceType -eq 'manual' -and $Recipe.downloadURL) { $hosts += ([Uri]$Recipe.downloadURL).DnsSafeHost.ToLowerInvariant() }
    return @($hosts | Select-Object -Unique)
}
function Assert-AppForgeDownloadUri([string]$Url, [string[]]$AllowedHosts) {
    $uri = [Uri]$Url
    if (-not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or $uri.Port -ne 443 -or $uri.UserInfo -or $uri.Fragment -or $uri.HostNameType -ne [UriHostNameType]::Dns -or $Url.Length -gt 2000) { throw 'Public HTTPS URL without embedded credentials required.' }
    if ($AllowedHosts -notcontains $uri.DnsSafeHost.ToLowerInvariant()) { throw ('Unapproved download host: ' + $uri.DnsSafeHost + '. Review and update the configuration.') }
    return $uri
}
function Assert-AppForgeNotCancelled {
    if ($script:AppForgeCancellationPath -and (Test-Path -LiteralPath $script:AppForgeCancellationPath -PathType Leaf)) { throw 'Cycle cancelled at the next safe operation boundary.' }
}
function Get-AppForgeProxyUri([Uri]$Target) {
    $configured = ''
    foreach ($name in @('HTTPS_PROXY','ALL_PROXY','HTTP_PROXY')) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ($value) { $configured = $value; break }
    }
    if (-not $configured) {
        $systemProxy = [Net.WebRequest]::GetSystemWebProxy()
        if ($systemProxy) {
            $route = $systemProxy.GetProxy($Target)
            if ($route -and $route.AbsoluteUri -cne $Target.AbsoluteUri) { $configured = $route.AbsoluteUri }
        }
    }
    if (-not $configured) { return $null }
    $proxyUri = $null
    if (-not [Uri]::TryCreate($configured,[UriKind]::Absolute,[ref]$proxyUri) -or $proxyUri.Scheme -notin @('http','https') -or $proxyUri.UserInfo -or $proxyUri.Query -or $proxyUri.Fragment -or $proxyUri.AbsolutePath -ne '/') {
        throw 'Proxy: configure an HTTP/HTTPS URL without embedded credentials in Windows or HTTPS_PROXY.'
    }
    # curl can otherwise silently bypass an explicitly selected proxy.
    if ([Environment]::GetEnvironmentVariable('NO_PROXY')) { throw 'Proxy: NO_PROXY is set. Review the network route before use; automatic proxy bypass is disabled.' }
    return $proxyUri
}
function Invoke-AppForgePublicDownload([string]$Url, [string[]]$AllowedHosts, [string]$Destination, [long]$MaximumBytes = 2097152, [int]$TimeoutSeconds = 90) {
    $destinationPath = Assert-AppForgePath $Destination
    if (($destinationPath + '.headers').Length -ge 260) { throw 'Download path is too long for Windows PowerShell 5.1. Use a shorter data directory.' }
    $curl = Get-Command curl.exe -CommandType Application -ErrorAction SilentlyContinue
    if (-not $curl) { throw 'Windows curl.exe is missing. No tools will be installed automatically.' }
    $banner = [string](& $curl.Source --disable --version | Select-Object -First 1)
    if ($banner -match '^curl (\d+\.\d+\.\d+)') { $curlVersion = [Version]$Matches[1] } else { throw 'Unrecognized curl version.' }
    if ($curlVersion -lt [Version]'8.4.0') { throw 'curl 8.4+ required for download size limits. Use an approved Windows installation.' }
    $uri = Assert-AppForgeDownloadUri $Url $AllowedHosts
    Assert-AFSourceNotThrottled $uri.DnsSafeHost
    $timer = [Diagnostics.Stopwatch]::StartNew()
    for ($redirect = 0; $redirect -le 5; $redirect++) {
        Assert-AppForgeNotCancelled
        $proxyUri = Get-AppForgeProxyUri $uri
        $addresses = @([Net.Dns]::GetHostAddresses($uri.DnsSafeHost) | Where-Object { $_.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork })
        if (-not $addresses.Count -or @($addresses | Where-Object { -not (Assert-AppForgePublicAddress $_) }).Count) { throw 'Source does not resolve exclusively to approved public IPv4 addresses.' }
        $headerPath = Assert-AppForgePath ($destinationPath + '.headers')
        $remaining = $TimeoutSeconds - [int]$timer.Elapsed.TotalSeconds
        if ($remaining -lt 1) { throw 'Download timed out.' }
        $arguments = @('--disable','--globoff','--silent','--show-error','--proto','=https','--proto-redir','=https','--connect-timeout','20','--max-time',([string]$remaining),'--max-filesize',([string]$MaximumBytes),'--max-redirs','0','--resolve',($uri.DnsSafeHost + ':443:' + $addresses[0].ToString()),'--user-agent','IntuneAppAutomation/1.1','--header','Accept: application/json, text/plain, application/octet-stream','--dump-header',$headerPath,'--output',$destinationPath,'--url',$uri.AbsoluteUri)
        if ($proxyUri) {
            # CONNECT goes through the configured enterprise proxy to the validated
            # public IPv4. Original hostname remains the HTTP Host and TLS SNI.
            $arguments += @('--proxy',$proxyUri.AbsoluteUri,'--connect-to',($uri.DnsSafeHost + ':443:' + $addresses[0].ToString() + ':443'))
        }
        # No -k, bypass, credentials, shell, or automatic redirects. No direct fallback.
        $null = & $curl.Source @arguments 2>$null
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) { throw ('Download failed (curl ' + $exitCode + '). Check network, proxy CONNECT to public IPv4, certificates and limits. No fallback direct connection.') }
        if (-not (Test-Path -LiteralPath $destinationPath -PathType Leaf) -or (Get-Item -LiteralPath $destinationPath).Length -gt $MaximumBytes) { throw 'Response is missing or exceeds the size limit.' }
        if ((Get-Item -LiteralPath $headerPath).Length -gt 65536) { throw 'Response headers exceed the size limit.' }
        $headers = [IO.File]::ReadAllText($headerPath)
        $statuses = [regex]::Matches($headers, '(?m)^HTTP/[0-9.]+\s+(\d{3})')
        if (-not $statuses.Count) { throw 'Missing HTTP status.' }
        $status = [int]$statuses[$statuses.Count-1].Groups[1].Value
        if ($status -eq 407) { throw 'Proxy authentication required. Configure approved proxy access for the engine account; this app does not collect proxy passwords.' }
        if ($status -eq 200) { Remove-Item -LiteralPath $headerPath; Assert-AppForgeNotCancelled; return $destinationPath }
        if ($status -eq 403 -and $uri.DnsSafeHost -eq 'api.github.com' -and $headers -match '(?im)^x-ratelimit-remaining:\s*0\s*$') {
            $when=(Set-AFGitHubCooldown $headers).ToString('u')
            throw ('GitHub API rate limit exhausted. Retry after '+$when+'. No automatic retry or publication was performed.')
        }
        if ($status -notin @(301,302,303,307,308) -or $redirect -eq 5) { throw ('Source unavailable (HTTP ' + $status + ').') }
        $locations = [regex]::Matches($headers, '(?im)^Location:\s*([^\r\n]+)')
        if ($locations.Count -ne 1) { throw 'Ambiguous redirect.' }
        $next = [Uri]::new($uri, $locations[0].Groups[1].Value.Trim())
        $uri = Assert-AppForgeDownloadUri $next.AbsoluteUri $AllowedHosts
    }
    throw 'Too many redirects.'
}
function Read-AppForgePublicText([string]$Url, [string[]]$AllowedHosts, [string]$WorkDirectory, [switch]$ForceRefresh) {
    Assert-AppForgeNotCancelled
    $key=if(Test-AFSourceCacheAvailable){Get-AFMetadataCacheKey $Url $AllowedHosts}else{''}
    if (-not $ForceRefresh) { $cached=Get-AFCachedMetadata $key;if($null -ne $cached){return $cached} }
    $target = Assert-AppForgePath (Join-Path $WorkDirectory ([Guid]::NewGuid().ToString('N').Substring(0,16) + '.meta'))
    try {
        $null = Invoke-AppForgePublicDownload $Url $AllowedHosts $target
        $text=[Text.UTF8Encoding]::new($false,$true).GetString([IO.File]::ReadAllBytes($target))
        Set-AFCachedMetadata $key $text
        return $text
    } finally {
        foreach ($file in @($target,($target + '.headers'))) { if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath (Assert-AppForgePath $file) } }
    }
}
function Get-AppForgeJsonValue($Document, [string]$Path) {
    $current = $Document
    foreach ($part in $Path.Split('.')) {
        if ($current -is [Array]) {
            if ($part -notmatch '^\d{1,4}$' -or [int]$part -ge $current.Count) { throw 'JSON array index not found.' }
            $current = $current[[int]$part]
        } else { $current = Get-AppForgeProperty $current $part }
        if ($null -eq $current) { throw ('JSON path not found: ' + $Path) }
    }
    if ($current -is [Array] -or $current -is [Collections.IDictionary] -or $current -is [PSCustomObject]) { throw 'A simple JSON value is required.' }
    return [string]$current
}
function Expand-AppForgeDownloadTemplate([string]$Template, [string]$Version) {
    $numeric = Convert-AppForgeVersion $Version
    $values = @{ '{version}' = $Version; '{major}' = [string]$numeric.Major; '{minor}' = [string]$numeric.Minor; '{build}' = [string]$numeric.Build; '{revision}' = [string]$numeric.Revision }
    foreach ($key in $values.Keys) { $Template = $Template.Replace($key, $values[$key]) }
    if ($Template -match '[{}]') { throw 'Unknown template parameter.' }
    return $Template
}
function Convert-AppForgeYamlScalar([string]$Value) {
    $value = $Value.Trim()
    if ($value.StartsWith('"')) {
        if ($value -notmatch '^"(?:[^"\\]|\\["\\/bfnrt]|\\u[a-fA-F0-9]{4})*"$') { throw 'Unsupported double-quoted YAML scalar.' }
        return [string]($value | ConvertFrom-Json)
    }
    if ($value.StartsWith("'")) {
        if ($value -notmatch "^'(?:[^']|'')*'$") { throw 'Invalid single-quoted YAML scalar.' }
        return $value.Substring(1,$value.Length-2).Replace("''","'")
    }
    if ($value -match '^[!&*|>{\[]' -or $value -match '\s+#' -or $value -match '[\x00-\x1f]') { throw 'Complex YAML scalar is unsupported. Use another source.' }
    return $value
}
function Read-AppForgeWingetInstallers([string]$Yaml) {
    # Strict subset, not a general YAML interpreter.
    $root = @{}; $items = [Collections.Generic.List[object]]::new()
    $installer = $null; $inInstallers = $false; $entryIndent = -1; $propertyIndent = -1
    $keys = @('Architecture','InstallerType','Scope','InstallerLocale','InstallerUrl','InstallerSha256')
    foreach ($line in ($Yaml -split '\r?\n')) {
        if ($line.Contains([string][char]9)) { throw 'Unsupported YAML indentation.' }
        if (-not $line.Trim() -or $line.TrimStart().StartsWith('#')) { continue }
        if ($line -match '^Installers:\s*$') { $inInstallers = $true; continue }
        if ($line -match '^([a-zA-Z][a-zA-Z0-9]*):\s*(.*)$') {
            $inInstallers = $false; $key = $Matches[1]; $value = $Matches[2]
            if ($key -in $keys -or $key -in @('PackageIdentifier','PackageVersion')) {
                if ($root.ContainsKey($key)) { throw 'Duplicate root YAML key.' }
                $root[$key] = Convert-AppForgeYamlScalar $value
            }
            continue
        }
        if (-not $inInstallers) { continue }
        if ($line -match '^(\s*)-\s+([a-zA-Z][a-zA-Z0-9]*):\s*(.*)$') {
            $indent = $Matches[1].Length; $key = $Matches[2]; $value = $Matches[3]
            if ($entryIndent -eq -1) { $entryIndent = $indent; $propertyIndent = $indent + 2 }
            if ($indent -ne $entryIndent) { continue }
            $installer = @{}; $items.Add($installer)
            if ($key -in $keys) { $installer[$key] = Convert-AppForgeYamlScalar $value }
            continue
        }
        if ($installer -and $line -match '^(\s+)([a-zA-Z][a-zA-Z0-9]*):\s*(.*)$') {
            $indent = $Matches[1].Length; $key = $Matches[2]; $value = $Matches[3]
            if ($indent -ne $propertyIndent -or $key -notin $keys) { continue }
            if ($installer.ContainsKey($key)) { throw 'Duplicate installer YAML key.' }
            $installer[$key] = Convert-AppForgeYamlScalar $value
        }
    }
    if (-not $items.Count) { throw 'No installers found in the WinGet manifest.' }
    foreach ($item in $items) { foreach ($key in $keys) { if (-not $item.ContainsKey($key) -and $root.ContainsKey($key)) { $item[$key] = $root[$key] } } }
    return @{ packageId = $root.PackageIdentifier; version = $root.PackageVersion; installers = @($items.ToArray()) }
}
. (Join-Path $PSScriptRoot 'Scoop.ps1')
. (Join-Path $PSScriptRoot 'Sources.Feed.ps1')
function Resolve-AFPrimarySource($Recipe, [string]$WorkDirectory) {
    $sourceHash = ''; $url = ''; $localFile = ''; $provenance = ''
    $version = [string]$Recipe.version; $allowed = Get-AppForgeAllowedHosts $Recipe
    switch ($Recipe.sourceType) {
        'scoop' {
            $manifestUrl = Assert-AppForgeScoopSource $Recipe.sourceURL
            $document = (Read-AppForgePublicText $manifestUrl @('raw.githubusercontent.com') $WorkDirectory) | ConvertFrom-Json
            $scoop = Read-AppForgeScoopManifest $document
            if ($scoop.installerType -cne $Recipe.installerType) { throw 'Scoop: installer type changed. Review configuration.' }
            $version = $scoop.version; $url = $scoop.url; $sourceHash = $scoop.sha256
            $provenance = 'Scoop community manifest / ' + $manifestUrl
        }
        'manual' {
            if (-not $Recipe.downloadURL) { throw 'Configure a fixed download URL or a version feed to discover updates.' }
            $url = [string]$Recipe.downloadURL; $provenance = 'Configured fixed version and URL'
        }
        'json' {
            $sourceHost = ([Uri]$Recipe.sourceURL).DnsSafeHost.ToLowerInvariant()
            $document = (Read-AppForgePublicText $Recipe.sourceURL @($sourceHost) $WorkDirectory) | ConvertFrom-Json
            $document = Select-AFJsonInstaller $document $Recipe
            $version = (Get-AppForgeJsonValue $document $Recipe.versionPath).Trim() -replace '^v',''
            $null = Convert-AppForgeVersion $version
            if ($Recipe.downloadTemplate) { $url = Expand-AppForgeDownloadTemplate $Recipe.downloadTemplate $version }
            else { $url = Get-AppForgeJsonValue $document $Recipe.urlPath }
            if ($Recipe.hashPath) { $sourceHash = Get-AppForgeJsonValue $document $Recipe.hashPath }
            $provenance = 'Explicitly configured JSON feed'
        }
        'github' {
            $versionPattern = [string](Get-AppForgeProperty $Recipe 'versionPattern' '')
            if ($versionPattern) {
                $release = $null
                # Bounded pages avoid exceeding the metadata size limit for
                # repositories with large release bodies or many assets.
                for($page=1;$page -le 10 -and -not $release;$page++){
                    $releases = (Read-AppForgePublicText ('https://api.github.com/repos/' + $Recipe.repository + '/releases?per_page=10&page='+$page) @('api.github.com') $WorkDirectory) | ConvertFrom-Json
                    foreach ($item in $releases) {
                        if ($item.draft -or $item.prerelease) { continue }
                        $match = [regex]::Match([string]$item.tag_name, $versionPattern, [Text.RegularExpressions.RegexOptions]::None, [TimeSpan]::FromSeconds(1))
                        if ($match.Success -and @($item.assets | Where-Object { $_.name -like $Recipe.assetPattern -and [IO.Path]::GetExtension([string]$_.name) -ieq ('.'+$Recipe.installerType) }).Count) { $release = $item; break }
                    }
                    if(@($releases).Count -lt 10){break}
                }
                if (-not $release) { throw 'No stable release with a matching tag and installer in the latest 100 GitHub releases.' }
            } else {
                $release = (Read-AppForgePublicText ('https://api.github.com/repos/' + $Recipe.repository + '/releases/latest') @('api.github.com') $WorkDirectory) | ConvertFrom-Json
            }
            if ($release.draft -eq $true -or $release.prerelease -eq $true) { throw 'A stable release is required.' }
            $version = ([string]$release.tag_name).Trim() -replace '^v',''
            $versionPattern = [string](Get-AppForgeProperty $Recipe 'versionPattern' '')
            if ($versionPattern) {
                $versionMatch = [regex]::Match([string]$release.tag_name, $versionPattern, [Text.RegularExpressions.RegexOptions]::None, [TimeSpan]::FromSeconds(1))
                if (-not $versionMatch.Success -or -not $versionMatch.Groups['version'].Success) { throw 'GitHub tag does not match the configured version pattern.' }
                $version = $versionMatch.Groups['version'].Value
            }
            $null = Convert-AppForgeVersion $version
            $assets = @($release.assets | Where-Object { $_.name -like $Recipe.assetPattern -and [IO.Path]::GetExtension([string]$_.name) -ieq ('.' + $Recipe.installerType) })
            if ($assets.Count -ne 1) { throw 'GitHub asset selector must identify exactly one installer.' }
            $url = [string]$assets[0].browser_download_url
            $digest = [string](Get-AppForgeProperty $assets[0] 'digest' '')
            if ($digest -match '^sha256:([a-fA-F0-9]{64})$') { $sourceHash = $Matches[1] }
            $provenance = 'Stable GitHub release / ' + $Recipe.repository
        }
        'winget' {
            $id = [string]$Recipe.packageId
            $path = 'manifests/' + $id.Substring(0,1).ToLowerInvariant() + '/' + ($id.Split('.') -join '/')
            $api = 'https://api.github.com/repos/microsoft/winget-pkgs/contents/' + $path + '?ref=master'
            if((Get-AppForgeProperty $Recipe 'versionDiscovery' '') -eq 'microsoftIndex'){$version=Get-AFIndexedWingetVersion $id $WorkDirectory}else{
            $entries = (Read-AppForgePublicText $api @('api.github.com') $WorkDirectory) | ConvertFrom-Json
            $candidates = @($entries | Where-Object { $_.type -eq 'dir' -and $_.name -match '^\d+(?:\.\d+){0,3}$' })
            if (-not $candidates.Count) { throw 'No stable numeric version found in the public WinGet catalog.' }
            $chosen = $candidates | Sort-Object { Convert-AppForgeVersion ([string]$_.name) } -Descending | Select-Object -First 1
            $version = [string]$chosen.name
            }
            $manifestUrl = 'https://raw.githubusercontent.com/microsoft/winget-pkgs/master/' + $path + '/' + $version + '/' + $id + '.installer.yaml'
            $manifest = Read-AppForgeWingetInstallers (Read-AppForgePublicText $manifestUrl @('raw.githubusercontent.com') $WorkDirectory)
            if ($manifest.packageId -cne $id -or $manifest.version -cne $version) { throw 'WinGet manifest identity or version differs from the request.' }
            $types = if ($Recipe.installerType -eq 'msi') { @('msi','wix') } else { @('exe','inno','nullsoft','burn') }
            $scope=if((Get-AFRunAsAccount $Recipe) -eq 'user'){'user'}else{'machine'}
            $installerCandidates = @($manifest.installers | Where-Object { $_.Architecture -eq (Get-AppForgeProperty $Recipe 'architecture' 'x64') -and $_.InstallerType -in $types -and ($_.Scope -eq $scope -or ($scope -eq 'machine' -and -not $_.Scope)) -and (-not $Recipe.installerLocale -or $_.InstallerLocale -eq $Recipe.installerLocale) })
            $unique = @($installerCandidates | Group-Object { ([string]$_.InstallerUrl) + '|' + ([string]$_.InstallerSha256).ToLowerInvariant() } | ForEach-Object { $_.Group[0] })
            if ($unique.Count -ne 1) { throw ('WinGet '+(Get-AppForgeProperty $Recipe 'architecture' 'x64')+' installer '+$scope+' is ambiguous or incompatible. Choose the context, language, installer type or another source.') }
            $url = [string]$unique[0].InstallerUrl; $sourceHash = [string]$unique[0].InstallerSha256
            if ($sourceHash -notmatch '^[a-fA-F0-9]{64}$') { throw 'WinGet SHA-256 is missing.' }
            $provenance = 'Microsoft WinGet community catalog / ' + $id + ' (community source)'
        }
        'local' {
            $folder = Assert-AppForgePlainPath ([string]$Recipe.localSourceFolder) -Directory
            $feedPath = Assert-AppForgePlainPath (Join-Path $folder 'appforge-update.json')
            if (-not (Test-Path -LiteralPath $feedPath -PathType Leaf) -or (Get-Item -LiteralPath $feedPath).Length -gt 1048576) { throw 'Local appforge-update.json is missing or exceeds the size limit.' }
            $feed = [IO.File]::ReadAllText($feedPath) | ConvertFrom-Json
            $version = ([string]$feed.version).Trim()
            if ([string]$feed.installer -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,119}\.(exe|msi)$' -or [IO.Path]::GetExtension([string]$feed.installer) -ine ('.' + $Recipe.installerType)) { throw 'The local feed must name a single EXE/MSI file in the selected folder.' }
            $localFile = Assert-AppForgePlainPath (Join-Path $folder ([string]$feed.installer))
            if (-not $localFile.StartsWith($folder + '\',[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $localFile -PathType Leaf)) { throw 'Installer missing or outside the approved local feed directory.' }
            $sourceHash = [string](Get-AppForgeProperty $feed 'sha256' '')
            $provenance = 'Approved local update feed'
        }
        default { throw 'Unsupported update source.' }
    }
    $null = Convert-AppForgeVersion $version
    if ($sourceHash -and $sourceHash -notmatch '^[a-fA-F0-9]{64}$') { throw 'Invalid source SHA-256.' }
    if ($url) { $null = Assert-AppForgeDownloadUri $url $allowed }
    $pinned = [string](Get-AppForgeProperty $Recipe 'expectedInstallerSha256' '')
    if ($pinned -and $sourceHash -and $pinned -ine $sourceHash) { throw 'The new version does not match the pinned SHA-256. Review the configuration.' }
    return @{ version = $version; url = $url; localFile = $localFile; sha256 = $(if ($pinned) { $pinned.ToLowerInvariant() } else { $sourceHash.ToLowerInvariant() }); provenance = $provenance; allowedHosts = $allowed }
}
. (Join-Path $PSScriptRoot 'Sources.Fallback.ps1')
function Confirm-AppForgeInstaller([string]$Path, $Recipe, $Source) {
    $length = (Get-Item -LiteralPath $Path).Length
    if ($length -lt 8 -or $length -gt 536870912) { throw 'Installer is empty, incomplete or exceeds 512 MiB.' }
    $file = [IO.File]::OpenRead($Path)
    try { $magic = [byte[]]::new(8); $null = $file.Read($magic,0,8) } finally { $file.Dispose() }
    if ($Recipe.installerType -eq 'exe' -and ($magic[0] -ne 77 -or $magic[1] -ne 90)) { throw 'Source is not a Windows executable.' }
    if ($Recipe.installerType -eq 'msi' -and [BitConverter]::ToString($magic) -ne 'D0-CF-11-E0-A1-B1-1A-E1') { throw 'Source is not an MSI file.' }
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($Source.sha256 -and $hash -ine $Source.sha256) { throw 'Installer SHA-256 differs from the trusted hash.' }
    $publisher = [string](Get-AppForgeProperty $Recipe 'publisher' '')
    if ($Source.sha256 -notmatch '^[a-fA-F0-9]{64}$') { throw 'A trusted source SHA-256 is required before packaging. Calculating a hash after download does not establish trust.' }
    if ($publisher) {
        $signature = Get-AuthenticodeSignature -LiteralPath $Path
        if ($signature.Status -ne 'Valid' -or -not $signature.SignerCertificate -or $signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false) -cne $publisher) { throw 'Authenticode signature or exact publisher name differs from the approved configuration.' }
    }
    return $hash
}

function Browse-AppForgeWinget($Payload) {
    $path = [string](Get-AppForgeProperty $Payload 'path' '')
    if ($path -notmatch '^manifests/[a-z0-9](?:/[a-zA-Z0-9][a-zA-Z0-9+_.-]{0,119}){0,8}$' -or $path.Length -gt 300) { throw 'Invalid WinGet catalog path.' }
    $work = Assert-AppForgePath (Join-Path $script:AppForgeRoot ('work\w-' + [Guid]::NewGuid().ToString('N').Substring(0,8)))
    $null = New-Item -ItemType Directory -Path $work -Force
    $entries = (Read-AppForgePublicText ('https://api.github.com/repos/microsoft/winget-pkgs/contents/' + $path + '?ref=master') @('api.github.com') $work) | ConvertFrom-Json
    $versions = @($entries | Where-Object { $_.type -eq 'dir' -and $_.name -match '^\d+(?:\.\d+){0,3}$' })
    $parts = $path.Split('/')
    $package = $parts.Count -ge 4 -and $versions.Count -gt 0
    return @{ path = $path; packageId = $(if ($package) { $parts[2..($parts.Count-1)] -join '.' } else { '' }); isPackage = $package; limited = @($entries).Count -ge 1000; nodes = @($entries | Where-Object { $_.type -eq 'dir' -and $_.name -match '^[a-zA-Z0-9][a-zA-Z0-9+_.-]{0,119}$' } | ForEach-Object { @{ name = [string]$_.name; path = $path + '/' + $_.name } }) }
}

function Inspect-AppForgeWinget($Payload) {
    $id = [string]$Payload.packageId
    if ($id -notmatch '^[a-zA-Z0-9][a-zA-Z0-9+_-]*(?:\.[a-zA-Z0-9][a-zA-Z0-9+_-]*)+$' -or $id.Length -gt 120) { throw 'Invalid WinGet package ID.' }
    $work = Assert-AppForgePath (Join-Path $script:AppForgeRoot ('work\w-' + [Guid]::NewGuid().ToString('N').Substring(0,8)))
    $null = New-Item -ItemType Directory -Path $work -Force
    $path = 'manifests/' + $id.Substring(0,1).ToLowerInvariant() + '/' + ($id.Split('.') -join '/')
    $browse = Browse-AppForgeWinget @{ path = $path }
    if (-not $browse.isPackage -or $browse.packageId -cne $id) { throw 'WinGet package not found.' }
    $version = ($browse.nodes | Where-Object { $_.name -match '^\d+(?:\.\d+){0,3}$' } | Sort-Object { Convert-AppForgeVersion $_.name } -Descending | Select-Object -First 1).name
    $yaml = Read-AppForgePublicText ('https://raw.githubusercontent.com/microsoft/winget-pkgs/master/' + $path + '/' + $version + '/' + $id + '.installer.yaml') @('raw.githubusercontent.com') $work
    $manifest = Read-AppForgeWingetInstallers $yaml
    if ($manifest.packageId -cne $id -or $manifest.version -cne $version) { throw 'Manifest identity differs from the requested app.' }
    $context=Get-AFRunAsAccount $Payload
    $scope=if($context -eq 'user'){'user'}else{'machine'}
    $candidates = @($manifest.installers | Where-Object { $_.Architecture -eq 'x64' -and $_.InstallerType -in @('msi','wix','exe','inno','nullsoft','burn') -and ($_.Scope -eq $scope -or ($scope -eq 'machine' -and -not $_.Scope)) } | Group-Object { $_.InstallerUrl + '|' + $_.InstallerSha256 } | ForEach-Object { $_.Group[0] })
    # Import chooses the MSI family when an app exposes both MSI and EXE.
    # The choice is visible in the editor and source resolution stays in that
    # family afterwards. Never choose an arbitrary URL from multiple variants.
    $msiCandidates = @($candidates | Where-Object { $_.InstallerType -in @('msi','wix') })
    if ($msiCandidates.Count) { $candidates = $msiCandidates }
    if ($candidates.Count -ne 1) {
        $userOnly=@($manifest.installers | Where-Object { $_.Architecture -eq 'x64' -and $_.Scope -eq 'user' })
        $code='unsupported'; $reason='No compatible x64 EXE/MSI installer for context '+$context+' in this manifest.'
        if ($candidates.Count -gt 1) { $code='ambiguous'; $reason='Multiple x64 installers are available for context '+$context+'. Use a source matching the required installer variant.' }
        elseif ($userOnly.Count -and $context -eq 'system') { $code='user-only'; $reason='User-only installer: select User context in the catalog and try again.' }
        if (Get-AppForgeProperty $Payload 'reportCompatibility' $false) { return @{ supported=$false; code=$code; reason=$reason; availableVersion=$version; packageId=$id } }
        throw $reason
    }
    $candidate = $candidates[0]
    if ($candidate.InstallerSha256 -notmatch '^[a-fA-F0-9]{64}$') { throw 'Manifest SHA-256 is missing.' }
    $uri = [Uri]$candidate.InstallerUrl
    $null = Assert-AppForgeDownloadUri $candidate.InstallerUrl @($uri.DnsSafeHost)
    $type = if ($candidate.InstallerType -in @('msi','wix')) { 'msi' } else { 'exe' }
    $args = if($type -eq 'msi'){'/qn /norestart'}else{switch ($candidate.InstallerType) { 'inno' { '/VERYSILENT /NORESTART' }; 'nullsoft' { '/S' }; default { '' } }}
    return @{ supported=$true; profile = @{ id = ($id -replace '[^a-zA-Z0-9_-]','-').ToLowerInvariant(); name = $id; vendor = $id.Split('.')[0]; version = '0.0.0'; description = 'Imported WinGet manifest. Review publisher and vendor prerequisites before enabling preparation.'; sourceType = 'winget'; packageId = $id; installerLocale = $candidate.InstallerLocale; installerType = $type; installerName = 'setup.' + $type; installArgs = $args; downloadHosts = (@($uri.DnsSafeHost,'github.com','release-assets.githubusercontent.com','objects.githubusercontent.com') | Select-Object -Unique) -join ', '; usePsadt = $false; updatePolicy = 'prepare'; detectionType = $(if($type -eq 'msi'){'msi'}else{'file'}); productCode = $(if($type -eq 'msi'){'auto'}else{''}); detectionPath = ''; uninstallPath = ''; uninstallArgs = '' }; availableVersion = $version; installerSha256 = $candidate.InstallerSha256; note = 'MSI imports include silent commands and automatic Product Code detection. EXE imports need vendor-specific detection/uninstall settings. Approve the publisher in either case. No installer has been downloaded.' }
}
