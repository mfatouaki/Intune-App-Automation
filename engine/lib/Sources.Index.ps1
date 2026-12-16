# Fresh Microsoft WinGet index: data only, never installed or executed.
function Get-AFCurrentWingetIndex([string]$WorkDirectory) {
    if(-not ('AppForgeGui.Sqlite' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot 'Sqlite.cs')}
    $directory=Join-Path $script:AppForgeRoot 'sources';$null=New-Item -ItemType Directory -Path $directory -Force
    $target=Join-Path $directory 'winget-current.sqlite';$metadata=Join-Path $directory 'winget-current.json'
    if((Test-Path -LiteralPath $target) -and (Test-Path -LiteralPath $metadata)){
        try{
            $stamp=[IO.File]::ReadAllText($metadata)|ConvertFrom-Json
            $age=([DateTimeOffset]::UtcNow-[DateTimeOffset]::Parse($stamp.at)).TotalMinutes
            if($age -ge 0 -and $age -lt 15 -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ieq $stamp.sha256){return $target}
        }catch{ }
    }
    $work=Join-Path $WorkDirectory ('index-'+[Guid]::NewGuid().ToString('N').Substring(0,8));$null=New-Item -ItemType Directory -Path $work
    $archivePath=Join-Path $work 'source.msix';$indexPath=Join-Path $work 'index.sqlite'
    $next=''
    try{
    $null=Invoke-AppForgePublicDownload 'https://cdn.winget.microsoft.com/cache/source.msix' @('cdn.winget.microsoft.com') $archivePath 67108864 180
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive=[IO.Compression.ZipFile]::OpenRead($archivePath)
    try{
        $entries=@($archive.Entries|Where-Object {$_.FullName -match '(^|/)index\.db$'})
        if($entries.Count -ne 1 -or $entries[0].Length -gt 134217728){throw 'Microsoft WinGet index is ambiguous or exceeds the limit.'}
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0],$indexPath)
    }finally{$archive.Dispose()}
    $null=[AppForgeGui.Sqlite]::Run($indexPath,'SELECT i.id,v.version FROM manifest m JOIN ids i ON m.id=i.rowid JOIN versions v ON m.version=v.rowid LIMIT 1',@{})
    $integrity=[AppForgeGui.Sqlite]::Run($indexPath,'PRAGMA quick_check',@{})
    if($integrity.Rows.Count -ne 1 -or [string]$integrity.Rows[0]['quick_check'] -ne 'ok'){throw 'Microsoft WinGet index integrity check failed.'}
    Assert-AppForgeNotCancelled
    # Same-volume atomic replacement. Never reuse an expired index after failure.
    $next=Join-Path $directory ('index-'+[Guid]::NewGuid().ToString('N')+'.sqlite');[IO.File]::Copy($indexPath,$next)
    if(Test-Path -LiteralPath $target){
        $backup=Join-Path $directory ('previous-'+[Guid]::NewGuid().ToString('N')+'.sqlite')
        try{[IO.File]::Replace($next,$target,$backup)}finally{if(Test-Path -LiteralPath $backup){Remove-Item -LiteralPath $backup -Force}}
    }else{[IO.File]::Move($next,$target)}
    Write-AppForgeJSON $metadata @{at=[DateTimeOffset]::UtcNow.ToString('o');sha256=(Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash}
    return $target
    }finally{
        # Only exact generated files are removed, including on failed downloads.
        foreach($file in @($archivePath,$indexPath,$next)){if($file -and (Test-Path -LiteralPath $file -PathType Leaf)){Remove-Item -LiteralPath $file -Force}}
        if(Test-Path -LiteralPath $work -PathType Container){Remove-Item -LiteralPath $work -Force}
    }
}
function Get-AFIndexedWingetVersion([string]$PackageId,[string]$WorkDirectory) {
    if($PackageId -notmatch '^[a-zA-Z0-9][a-zA-Z0-9+_-]*(?:\.[a-zA-Z0-9][a-zA-Z0-9+_-]*)+$' -or $PackageId.Length -gt 120){throw 'Invalid WinGet package identifier.'}
    $path=Get-AFCurrentWingetIndex $WorkDirectory
    $rows=[AppForgeGui.Sqlite]::Run($path,'SELECT v.version FROM manifest m JOIN ids i ON m.id=i.rowid JOIN versions v ON m.version=v.rowid WHERE i.id=@id',@{id=$PackageId})
    $versions=@($rows.Rows|ForEach-Object {[string]$_['version']}|Where-Object {$_ -match '^\d+(?:\.\d+){0,3}$'})
    if(-not $versions.Count){throw 'No stable numeric version found in the Microsoft WinGet index.'}
    return [string]($versions|Sort-Object {Convert-AppForgeVersion $_} -Descending|Select-Object -First 1)
}
