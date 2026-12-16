function Select-AFApprovedBundledProfiles($Profiles) {
    $path=Join-Path $script:AFRoot 'catalogue\approved-sources.json'
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)){return ,@($Profiles)}
    $approved=[IO.File]::ReadAllText($path)|ConvertFrom-Json
    return ,@($Profiles|Where-Object {
        ($_.sourceType -eq 'winget' -and $_.packageId -in $approved.winget) -or
        ($_.sourceType -eq 'github' -and $_.repository -in $approved.github)
    }|Sort-Object @{Expression={if($_.id -eq 'notepad-plus-plus'){0}else{1}}},name)
}
