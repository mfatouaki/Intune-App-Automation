# Metadata providers. No installer or downloaded script is executed here.
. (Join-Path $PSScriptRoot 'Sources.Cache.ps1')
. (Join-Path $PSScriptRoot 'Sources.Index.ps1')
. (Join-Path $PSScriptRoot 'Sources.Network.ps1')
. (Join-Path $PSScriptRoot 'Sources.Manifest.ps1')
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
function Get-AFChecksumFileHash([string]$ChecksumUrl, [string]$InstallerUrl, [string[]]$AllowedHosts, [string]$WorkDirectory) {
    # Vendor SHA256SUMS file ("<hash>  <relative path>"): the line must match the end of the installer URL path, exactly once.
    $sumUri = Assert-AppForgeDownloadUri $ChecksumUrl $AllowedHosts
    $installerPath = [Uri]::UnescapeDataString(([Uri]$InstallerUrl).AbsolutePath)
    $text = Read-AppForgePublicText $ChecksumUrl @($sumUri.DnsSafeHost.ToLowerInvariant()) $WorkDirectory
    $found = @(foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^([a-fA-F0-9]{64}) [ *]?(.+?)\s*$' -and $Matches[2] -notmatch '\.\.' -and $installerPath.EndsWith('/' + $Matches[2].TrimStart('./'), [StringComparison]::Ordinal)) { $Matches[1].ToLowerInvariant() }
    })
    if ($found.Count -ne 1) { throw ('Checksum file must list the installer exactly once; found ' + $found.Count + '.') }
    return $found[0]
}
function Remove-AFYamlComment([string]$Value) {
    # A YAML comment starts at # after whitespace, outside a quoted scalar.
    # Quotes inside a plain scalar are literal characters, not quoting delimiters.
    $value=$Value.Trim()
    $quote=[char]0;$start=0;$escaped=$false
    if($value.StartsWith('"')){$quote=[char]34;$start=1}
    elseif($value.StartsWith("'")){$quote=[char]39;$start=1}
    for($index=$start;$index -lt $value.Length;$index++){
        $character=$value[$index]
        if($quote -eq [char]34){
            if($escaped){$escaped=$false;continue}
            if($character -eq [char]92){$escaped=$true;continue}
            if($character -eq [char]34){$quote=[char]0}
            continue
        }
        if($quote -eq [char]39){
            if($character -eq [char]39){
                if($index+1 -lt $value.Length -and $value[$index+1] -eq [char]39){$index++;continue}
                $quote=[char]0
            }
            continue
        }
        if($character -eq [char]35 -and ($index -eq 0 -or [char]::IsWhiteSpace($value[$index-1]))){
            return $value.Substring(0,$index).TrimEnd()
        }
    }
    return $value
}
function Convert-AppForgeYamlScalar([string]$Value) {
    $value = Remove-AFYamlComment $Value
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
function Get-AFWingetManifestPath([string]$Id) {
    return 'manifests/' + $Id.Substring(0,1).ToLowerInvariant() + '/' + ($Id.Split('.') -join '/')
}
function Read-AppForgeWingetInstallers([string]$Yaml) {
    return Read-AFWinGetManifest $Yaml
}
. (Join-Path $PSScriptRoot 'Scoop.ps1')
. (Join-Path $PSScriptRoot 'Sources.Feed.ps1')
function Resolve-AFPrimarySource($Recipe, [string]$WorkDirectory) {
    $sourceHash = ''; $url = ''; $localFile = ''; $provenance = ''; $authority=$null; $installerMetadata=$null
    $version = [string]$Recipe.version; $allowed = Get-AppForgeAllowedHosts $Recipe
    $artifactExtension=Get-AFSourceArtifactExtension $Recipe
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
            elseif ($Recipe.checksumTemplate) { $sourceHash = Get-AFChecksumFileHash (Expand-AppForgeDownloadTemplate $Recipe.checksumTemplate $version) $url $allowed $WorkDirectory }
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
                        if ($match.Success -and @($item.assets | Where-Object { $_.name -like $Recipe.assetPattern -and [IO.Path]::GetExtension([string]$_.name) -ieq $artifactExtension }).Count) { $release = $item; break }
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
            $assets = @($release.assets | Where-Object { $_.name -like $Recipe.assetPattern -and [IO.Path]::GetExtension([string]$_.name) -ieq $artifactExtension })
            if ($assets.Count -ne 1) { throw 'GitHub asset selector must identify exactly one installer.' }
            $url = [string]$assets[0].browser_download_url
            $digest = [string](Get-AppForgeProperty $assets[0] 'digest' '')
            if ($digest -match '^sha256:([a-fA-F0-9]{64})$') { $sourceHash = $Matches[1] }
            $provenance = 'Stable GitHub release / ' + $Recipe.repository
        }
        'winget' {
            $id = [string]$Recipe.packageId
            $path = Get-AFWingetManifestPath $id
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
            $installerMetadata=Select-AFWinGetInstaller $manifest.installers $Recipe
            $url = [string]$installerMetadata.InstallerUrl; $sourceHash = [string]$installerMetadata.InstallerSha256
            if ($sourceHash -notmatch '^[a-fA-F0-9]{64}$') { throw 'WinGet SHA-256 is missing.' }
            $authority=@{provider='winget';manifestUrl=$manifestUrl;packageId=$id;version=$version;sha256=$sourceHash.ToLowerInvariant();family=[string]$installerMetadata.InstallerType}
            $provenance = 'WinGet / ' + $id
        }
        'local' {
            $feed=Get-AFLocalFeed $Recipe
            $version=$feed.version;$localFile=$feed.installer;$sourceHash=$feed.sha256
            $provenance='Configured local/SMB update feed'
        }
        default { throw 'Unsupported update source.' }
    }
    $null = Convert-AppForgeVersion $version
    if ($sourceHash -and $sourceHash -notmatch '^[a-fA-F0-9]{64}$') { throw 'Invalid source SHA-256.' }
    if ($url) { $null = Assert-AppForgeDownloadUri $url $allowed }
    $pinned = [string](Get-AppForgeProperty $Recipe 'expectedInstallerSha256' '')
    if ($pinned -and $sourceHash -and $pinned -ine $sourceHash) { throw 'The new version does not match the pinned SHA-256. Review the configuration.' }
    return @{ version = $version; url = $url; localFile = $localFile; sha256 = $(if ($pinned) { $pinned.ToLowerInvariant() } else { $sourceHash.ToLowerInvariant() }); provenance = $provenance; allowedHosts = $allowed;authority=$authority;installerMetadata=$installerMetadata }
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
