function Get-AFBundledProfiles {
    $path=Join-Path $script:AFRoot 'catalogue\apps.json'
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)){return ,@()}
    $configuredPath=Join-Path $script:AFRoot 'catalogue\configured-apps.json'
    $stamp=[string](Get-Item -LiteralPath $path).LastWriteTimeUtc.Ticks
    if(Test-Path -LiteralPath $configuredPath -PathType Leaf){$stamp+='|'+(Get-Item -LiteralPath $configuredPath).LastWriteTimeUtc.Ticks}
    $cached=Get-Variable AFProfileCache -Scope Script -ErrorAction SilentlyContinue
    if (-not $cached -or -not $cached.Value -or $cached.Value.Path -cne $path -or $cached.Value.Stamp -ne $stamp) {
        $document=[IO.File]::ReadAllText($path)|ConvertFrom-Json
        $profiles=@($document.apps)
        if(Test-Path -LiteralPath $configuredPath -PathType Leaf){
            $configuredDocument=[IO.File]::ReadAllText($configuredPath)|ConvertFrom-Json
            $configuredIds=@{};foreach($profile in $configuredDocument.apps){$configuredIds[$profile.id]=$true}
            $profiles=@($configuredDocument.apps)+@($profiles|Where-Object {-not $configuredIds.ContainsKey($_.id)})
        }
        $script:AFProfileCache=@{Path=$path;Stamp=$stamp;Apps=$profiles}
    }
    return ,(Select-AFApprovedBundledProfiles $script:AFProfileCache.Apps)
}
