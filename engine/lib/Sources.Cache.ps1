# Short-lived public metadata cache. Operational cache/throttle state lives in SQLite.
# No Graph tokens, credentials or installer bytes are cached here.
function Test-AFSourceCacheAvailable {
    $variable=Get-Variable -Name AFDatabase -Scope Script -ErrorAction SilentlyContinue
    return ($null -ne $variable -and $variable.Value -and [IO.File]::Exists([string]$variable.Value))
}
function Get-AFMetadataCacheKey([string]$Url,[string[]]$AllowedHosts) {
    $uri=Assert-AppForgeDownloadUri $Url $AllowedHosts
    # Only public GitHub metadata. Internal/custom feeds are never cached implicitly.
    if ($uri.DnsSafeHost -notin @('api.github.com','raw.githubusercontent.com')) { return '' }
    return Get-AFHash ($uri.AbsoluteUri+'|'+((@($AllowedHosts|ForEach-Object {$_.ToLowerInvariant()}|Sort-Object -Unique)) -join ','))
}
function Get-AFCachedMetadata([string]$Key) {
    if (-not $Key -or -not (Test-AFSourceCacheAvailable)) { return $null }
    $rows=Get-AFRows 'SELECT payload,payload_sha256,expires_at FROM public_metadata_cache WHERE cache_key=@key' @{key=$Key}
    if (-not $rows.Count) { return $null }
    $row=$rows[0];$valid=$false
    try {
        $expires=[DateTimeOffset]::Parse([string]$row['expires_at'])
        $payload=[string]$row['payload']
        $valid=$expires -gt [DateTimeOffset]::UtcNow -and $expires -le [DateTimeOffset]::UtcNow.AddMinutes(6) -and [Text.Encoding]::UTF8.GetByteCount($payload) -le 2097152 -and (Get-AFHash $payload) -ceq [string]$row['payload_sha256']
    } catch { $valid=$false }
    if ($valid) { return $payload }
    $null=Invoke-AFDb 'DELETE FROM public_metadata_cache WHERE cache_key=@key' @{key=$Key}
    return $null
}
function Set-AFCachedMetadata([string]$Key,[string]$Text) {
    if (-not $Key -or -not (Test-AFSourceCacheAvailable)) { return }
    if ([Text.Encoding]::UTF8.GetByteCount($Text) -gt 2097152) { throw 'Metadata exceeds the cache size limit.' }
    $now=[DateTimeOffset]::UtcNow
    [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
        (New-AFDbOperation 'DELETE FROM public_metadata_cache WHERE expires_at<=@now' @{now=$now.ToString('o')}),
        (New-AFDbOperation 'INSERT OR REPLACE INTO public_metadata_cache(cache_key,payload,payload_sha256,fetched_at,expires_at) VALUES(@key,@text,@hash,@now,@expiry)' @{key=$Key;text=$Text;hash=Get-AFHash $Text;now=$now.ToString('o');expiry=$now.AddMinutes(5).ToString('o')}),
        (New-AFDbOperation 'DELETE FROM public_metadata_cache WHERE cache_key NOT IN (SELECT cache_key FROM public_metadata_cache ORDER BY fetched_at DESC,cache_key LIMIT 64)' @{})))
}
function Set-AFGitHubCooldown([string]$Headers) {
    $now=[DateTimeOffset]::UtcNow;$until=$now.AddHours(1)
    $match=[regex]::Match($Headers,'(?im)^x-ratelimit-reset:\s*(\d{1,12})\s*$')
    if ($match.Success) {
        try { $candidate=[DateTimeOffset]::FromUnixTimeSeconds([long]$match.Groups[1].Value);if($candidate -gt $now -and $candidate -le $now.AddHours(24)){$until=$candidate.AddSeconds(2)} } catch { }
    }
    if (Test-AFSourceCacheAvailable) { $null=Invoke-AFDb "INSERT OR REPLACE INTO source_throttles(host,retry_after) VALUES('api.github.com',@until)" @{until=$until.ToString('o')} }
    return $until
}
function Assert-AFSourceNotThrottled([string]$HostName) {
    if ($HostName -ne 'api.github.com' -or -not (Test-AFSourceCacheAvailable)) { return }
    $rows=Get-AFRows 'SELECT retry_after FROM source_throttles WHERE host=@host' @{host=$HostName}
    if (-not $rows.Count) { return }
    $until=[DateTimeOffset]::Parse([string]$rows[0]['retry_after'])
    if ($until -gt [DateTimeOffset]::UtcNow) { throw ('GitHub API rate limit exhausted. Retry after '+$until.ToString('u')+'. Requests are paused across jobs; no stale metadata or automatic retry is used.') }
    $null=Invoke-AFDb 'DELETE FROM source_throttles WHERE host=@host' @{host=$HostName}
}
