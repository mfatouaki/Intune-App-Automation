function Read-AppForgeScoopManifest($Document) {
    # Manifests are DATA. Never evaluate Scoop hooks, installer scripts or expressions.
    $version = [string](Get-AppForgeProperty $Document 'version' '')
    $null = Convert-AppForgeVersion $version
    $architecture = Get-AppForgeProperty $Document 'architecture' $null
    $variant = if ($architecture) { Get-AppForgeProperty $architecture '64bit' $null } else { $Document }
    if (-not $variant) { throw 'Scoop: no x64 or architecture-neutral variant.' }
    $rawUrl = Get-AppForgeProperty $variant 'url' $null
    $rawHash = Get-AppForgeProperty $variant 'hash' $null
    if ($rawUrl -isnot [string] -or $rawHash -isnot [string]) { throw 'Scoop: one installer file and an explicit SHA-256 are required.' }
    $uri = $null
    if (-not [Uri]::TryCreate($rawUrl,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.UserInfo) { throw 'Scoop: public HTTPS URL required.' }
    # Scoop may append #/dl.7z or #/setup.exe; that rename is not the file type.
    $extension = [IO.Path]::GetExtension($uri.AbsolutePath).ToLowerInvariant()
    if ($extension -notin @('.exe','.msi')) { throw 'Scoop: archives and portable apps are not supported by EXE/MSI packaging.' }
    if ($rawHash -notmatch '^[a-fA-F0-9]{64}$') { throw 'Scoop: explicit SHA-256 is missing or invalid.' }
    $builder = [UriBuilder]::new($uri); $builder.Fragment = ''
    return @{ version = $version; url = $builder.Uri.AbsoluteUri; sha256 = $rawHash.ToLowerInvariant(); installerType = $extension.Substring(1); hostName = $uri.DnsSafeHost }
}
function Assert-AppForgeScoopSource([string]$Url) {
    if ($Url -cnotmatch '^https://raw\.githubusercontent\.com/ScoopInstaller/(Main|Extras)/master/bucket/[a-zA-Z0-9_.-]+\.json$') { throw 'Scoop: choose an official Main or Extras manifest.' }
    return $Url
}
