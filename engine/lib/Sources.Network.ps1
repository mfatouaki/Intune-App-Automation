# Network paths are permitted only for an explicitly configured installer feed.
# Application state, credentials, output and imported configuration remain local.
function Get-AFSourceArtifactExtension($Recipe) {
    # A ZIP/MSP is the source artifact; installerType describes the setup inside
    # the ZIP or the Windows Installer operation, not the container extension.
    $packaging=Get-AppForgeProperty $Recipe 'packaging' $null
    $mode=[string](Get-AppForgeProperty $packaging 'mode' 'installer')
    switch($mode){
        'zip' {return '.zip'}
        'patch' {return '.msp'}
        'installer' {
            if($Recipe.installerType -notin @('exe','msi')){throw 'Source requires a supported EXE/MSI installer type.'}
            return '.'+$Recipe.installerType
        }
        default {throw 'Source packaging mode must be installer, zip or patch.'}
    }
}
function Assert-AFSourcePath([string]$Path,[switch]$Directory,[switch]$SyntaxOnly) {
    if (-not $Path -or $Path.Length -gt 240 -or $Path -match '[\x00-\x1f"<>|?*]' -or $Path.StartsWith('\\?\') -or $Path.StartsWith('\\.\')) { throw 'Choose an explicit local or SMB source path.' }
    if ($Path -match '^\\\\') {
        if ($Path -notmatch '^\\\\[A-Za-z0-9][A-Za-z0-9_.-]*\\[^\\:]+\\[^:]+$') { throw 'Use a dedicated SMB folder: \\server\share\folder.' }
        $parts=$Path.TrimEnd('\').Substring(2).Split('\')
        if (@($parts|Where-Object {$_ -in @('','.', '..')}).Count) { throw 'Source paths cannot contain traversal or empty components.' }
        $full=[IO.Path]::GetFullPath($Path).TrimEnd('\')
    } else {
        if ($Path -notmatch '^[A-Za-z]:\\[^:]+$') { throw 'Use an absolute Windows source path.' }
        $full=[IO.Path]::GetFullPath($Path).TrimEnd('\')
        if ($full -eq [IO.Path]::GetPathRoot($full).TrimEnd('\')) { throw 'Select a dedicated source folder, not a drive root.' }
    }
    if (-not $SyntaxOnly) {
        $ancestor=$full
        while ($ancestor -and $ancestor -ne [IO.Path]::GetPathRoot($full).TrimEnd('\')) {
            if ((Test-Path -LiteralPath $ancestor) -and ((Get-Item -LiteralPath $ancestor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Links and junctions are not allowed in source folders.' }
            $ancestor=[IO.Path]::GetDirectoryName($ancestor)
        }
        if ($Directory -and -not (Test-Path -LiteralPath $full -PathType Container)) { throw 'Source folder is not accessible to the running account.' }
    }
    return $full
}
function Get-AFLocalFeed($Recipe) {
    $folder=Assert-AFSourcePath ([string]$Recipe.localSourceFolder) -Directory
    $name=[string](Get-AppForgeProperty $Recipe 'localSourceManifest' 'latest.json')
    if ($name -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,119}\.json$') { throw 'Source manifest must be a simple JSON filename.' }
    $path=Join-Path $folder $name
    # Compatibility with already configured feeds; new feeds use latest.json.
    if ($name -eq 'latest.json' -and -not (Test-Path -LiteralPath $path -PathType Leaf)) {
        $legacy=Join-Path $folder 'appforge-update.json'
        if (Test-Path -LiteralPath $legacy -PathType Leaf) {$path=$legacy}
    }
    $path=Assert-AFSourcePath $path
    if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -gt 1048576) { throw 'The source JSON manifest is missing or exceeds 1 MB.' }
    $feed=[IO.File]::ReadAllText($path)|ConvertFrom-Json
    $null=Convert-AppForgeVersion ([string]$feed.version)
    $file=[string](Get-AppForgeProperty $feed 'installer' '')
    $extension=Get-AFSourceArtifactExtension $Recipe
    if ($file -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,119}\.(exe|msi|zip|msp)$' -or [IO.Path]::GetExtension($file) -ine $extension) { throw ('The source manifest must identify one matching '+$extension+' filename for the configured packaging mode.') }
    $installer=Assert-AFSourcePath (Join-Path $folder $file)
    if (-not $installer.StartsWith($folder+'\',[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $installer -PathType Leaf)) { throw 'The installer is missing or outside its configured source folder.' }
    $hash=[string](Get-AppForgeProperty $feed 'sha256' '')
    if ($hash -notmatch '^[A-Fa-f0-9]{64}$') { throw 'The source manifest requires the installer SHA-256.' }
    return @{folder=$folder;manifest=$path;version=[string]$feed.version;installer=$installer;sha256=$hash.ToLowerInvariant()}
}
