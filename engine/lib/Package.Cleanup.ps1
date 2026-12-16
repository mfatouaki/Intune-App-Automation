# Local cache only. Never deletes an Intune application, assignments or audit history.
function Get-AFPackageCleanupPlan([int]$KeepVersions=3,[int]$MinimumAgeDays=30){
    if($KeepVersions -lt 2 -or $KeepVersions -gt 100 -or $MinimumAgeDays -lt 1 -or $MinimumAgeDays -gt 3650){throw 'Keep 2-100 versions and use a minimum age of 1-3650 days.'}
    $rows=Get-AFRows 'SELECT r.id,r.app_id,r.version,r.directory,r.created_at FROM releases r ORDER BY r.created_at DESC' @{}
    $rollbackReleases=Get-AFPendingRollbackReleases
    $activeReleases=Get-AFActiveReleaseIds
    $counts=@{};$plan=@()
    foreach($row in $rows){
        $id=[string]$row['id'];$app=[string]$row['app_id']
        if(-not $counts.ContainsKey($app)){$counts[$app]=0};$counts[$app]++
        if($counts[$app] -le $KeepVersions -or [DateTime]::Parse($row['created_at']).ToUniversalTime() -gt [DateTime]::UtcNow.AddDays(-$MinimumAgeDays)){continue}
        if($id -in $rollbackReleases -or $id -in $activeReleases){continue}
        $attempts=Get-AFRows 'SELECT phase FROM publications WHERE release_id=@id' @{id=$id}
        if(-not $attempts.Count -or @($attempts|Where-Object {$_['phase'] -notin @('published-pilot','pilot-removed','deleted-in-intune')}).Count){continue}
        $folder=Assert-AppForgePath ([string]$row['directory'])
        $expected=Join-Path $script:AppForgeRoot ('releases\'+$id)
        if($folder.TrimEnd('\') -ine $expected.TrimEnd('\')){throw 'Cleanup directory is not the tracked release directory.'}
        $paths=@(foreach($name in @('payload','package')){$path=Join-Path $folder $name;if(Test-Path -LiteralPath $path){
            if(@(Get-ChildItem -LiteralPath $path -Recurse -Force|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint}).Count -or (Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Cleanup refuses linked directories.'}
            $path
        }})
        if($paths.Count){$bytes=0L;foreach($path in $paths){foreach($file in (Get-ChildItem -LiteralPath $path -Recurse -File)){$bytes+=$file.Length}};$plan+=[pscustomobject]@{id=$id;app=$app;version=$row['version'];paths=$paths;bytes=$bytes}}
    }
    return ,$plan
}
function Remove-AFOldPackageCache([string[]]$ReleaseIds,[int]$KeepVersions=3,[int]$MinimumAgeDays=30){
    $lock=Enter-AFEngine
    try{
        $plan=Get-AFPackageCleanupPlan $KeepVersions $MinimumAgeDays
        $chosen=@($plan|Where-Object {$ReleaseIds -contains $_.id})
        if(@($ReleaseIds|Where-Object {$_ -notin @($chosen.id)}).Count){throw 'Cleanup preview is outdated. Preview again.'}
        foreach($entry in $chosen){
            # Mark the archive before removal, so interruption cannot be mistaken for tampering.
            $null=Invoke-AFDb 'INSERT OR REPLACE INTO package_archives(release_id,archived_at) VALUES(@id,@at)' @{id=$entry.id;at=[DateTime]::UtcNow.ToString('o')}
            foreach($path in $entry.paths){$checked=Assert-AppForgePath $path;Remove-Item -LiteralPath $checked -Recurse -Force -ErrorAction Stop}
            Write-AFAudit 'local-package-cache-cleaned' $entry.id 'Published old package cache removed; manifests, detection, icons, SQLite history and Intune objects retained.'
        }
        return @{removed=$chosen.Count;bytes=($chosen|Measure-Object bytes -Sum).Sum}
    }finally{$lock.Dispose()}
}
function Invoke-AFConfiguredCleanup($App){
    $settings=Get-AppForgeProperty $App 'cleanup' $null
    if(-not $settings -or -not (Get-AppForgeProperty $settings 'enabled' $false)){return @{removed=0;bytes=0}}
    $null=Get-AFAppOptions $App
    $plan=Get-AFPackageCleanupPlan $settings.keepVersions $settings.minimumAgeDays
    $selected=@($plan|Where-Object app -CEQ $App.id)
    if(-not $selected.Count){return @{removed=0;bytes=0}}
    return Remove-AFOldPackageCache @($selected.id) $settings.keepVersions $settings.minimumAgeDays
}
