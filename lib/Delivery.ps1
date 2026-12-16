$script:IntuneAppAutomationVersion='1.0.0-beta.1'
function Assert-UpdateDelivery([string]$Root){
    $root=[IO.Path]::GetFullPath($Root).TrimEnd('\')
    $manifest=Join-Path $root 'runtime-files.json'
    if(-not [IO.File]::Exists($manifest)){throw 'Incomplete delivery. Extract the entire Intune App Automation ZIP to a short directory, such as C:\IntuneUpdates.'}
    $document=[IO.File]::ReadAllText($manifest)|ConvertFrom-Json
    if($document.schemaVersion -ne 1 -or -not @($document.files).Count -or @($document.files).Count -gt 10000){throw 'Invalid runtime file inventory. Extract a fresh complete delivery.'}
    foreach($relative in $document.files){
        if($relative -isnot [string] -or $relative -match '(?:^|[\\/])\.\.(?:[\\/]|$)' -or [IO.Path]::IsPathRooted($relative)){throw 'Invalid runtime file path.'}
        $path=[IO.Path]::GetFullPath((Join-Path $root $relative))
        if(-not $path.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Runtime file outside delivery.'}
        if($path.Length -ge 250){throw 'Application directory is too long for reliable Windows PowerShell 5.1 extraction. Extract the entire ZIP to a short path such as C:\IntuneUpdates.'}
        if(-not [IO.File]::Exists($path)){throw ('Incomplete extraction: '+$relative+'. Extract the entire ZIP again to a short directory; preserve your apps.json and state separately.')}
        if($document.PSObject.Properties['hashes']){
            $expected=$document.hashes.PSObject.Properties[$relative]
            if($expected -and ($expected.Value -notmatch '^[a-fA-F0-9]{64}$' -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $expected.Value)){throw ('Application file changed: '+$relative+'. Extract a fresh portable delivery; keep your configuration and state separately.')}
        }
    }
}
