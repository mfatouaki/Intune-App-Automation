function Get-AFCataloguePath {
    return Join-Path $script:AFRoot 'catalogue\winget-index.sqlite'
}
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
function Get-AFReadyCatalogue([string]$Search='', [string]$Source='', [string]$Context='system') {
    $profiles=Get-AFBundledProfiles
    $configured=@((Get-AFConfig).apps)
    $cacheKey=Get-AFHash ((@{root=$script:AFRoot;configured=$configured;profiles=$profiles;search=$Search;source=$Source;context=$Context})|ConvertTo-Json -Depth 25 -Compress)
    if(-not $script:AFReadyCatalogueCache){$script:AFReadyCatalogueCache=@{}}
    if($script:AFReadyCatalogueCache.ContainsKey($cacheKey)){return ,$script:AFReadyCatalogueCache[$cacheKey]}
    $seen=@{};$entries=[Collections.Generic.List[object]]::new()
    foreach($raw in @($configured)+@($profiles)) {
        try {$profile=Convert-AFApp $raw;if(-not (Get-AFAppSetupState $profile).readyToPrepare){continue}}catch{continue}
        $profileContext=Get-AFRunAsAccount $profile
        if(($Context -and $profileContext -ne $Context) -or ($Source -and $profile.sourceType -ne $Source)){continue}
        $sourceId=switch($profile.sourceType){'winget'{$profile.packageId};'github'{$profile.repository};default{$profile.id}}
        $key=$profile.sourceType+'|'+$sourceId+'|'+$profileContext
        if($seen.ContainsKey($key)){continue};$seen[$key]=$true
        if(($profile.name+' '+$profile.vendor+' '+$sourceId).IndexOf($Search,[StringComparison]::OrdinalIgnoreCase) -lt 0){continue}
        $link=switch($profile.sourceType){'manual'{$profile.downloadURL};'local'{$profile.localSourceFolder};default{$profile.sourceURL}}
        $entries.Add([PSCustomObject]@{id=$profile.id;name=$profile.name;vendor=$profile.vendor;sourceType=$profile.sourceType;sourceId=$sourceId;sourceURL=$profile.sourceURL;assetPattern=$profile.assetPattern;versionPattern=$profile.versionPattern;availableVersion='';status='Configured profile';importable=$true;description='Install commands, detection, download domains and publisher rules included. Integrity is checked for every package.';homepage=$link;readyProfile=$profile})
    }
    $result=@($entries.ToArray()|Sort-Object name)
    if($script:AFReadyCatalogueCache.Count -gt 50){$script:AFReadyCatalogueCache.Clear()}
    $script:AFReadyCatalogueCache[$cacheKey]=$result
    return ,$result
}
function Get-AFScoopCatalogue {
    $path = Join-Path $script:AFRoot 'catalogue\scoop-index.json'
    if (-not (Test-Path -LiteralPath $path)) { return ,@() }
    $stamp = (Get-Item -LiteralPath $path).LastWriteTimeUtc.Ticks
    if (-not $script:AFScoopCache -or $script:AFScoopCache.Path -cne $path -or $script:AFScoopCache.Stamp -ne $stamp) {
        $document = [IO.File]::ReadAllText($path) | ConvertFrom-Json
        # Old bundled indexes may contain French parser messages. Present a stable
        # English status; compatibility is rechecked from the live manifest on import.
        foreach($entry in $document.entries){
            $entry.status=if($entry.importable){$(if([string]$entry.status -match '^MSI'){'MSI'}else{'EXE'})+': needs configuration'}else{'Unsupported installer or version'}
        }
        $script:AFScoopCache = @{ Path = $path; Stamp = $stamp; Entries = @($document.entries) }
    }
    return ,$script:AFScoopCache.Entries
}
function Update-AFPublicCatalogues {
    $null = & (Join-Path $script:AFRoot 'scripts\Update-Catalogue.ps1')
    $null = & (Join-Path $script:AFRoot 'scripts\Update-ScoopCatalogue.ps1')
    return Get-AFCatalogueCount
}
function Get-AFCatalogueCount {
    $path = Get-AFCataloguePath
    $count = 0
    if (Test-Path -LiteralPath $path) {
        if (-not ('AppForgeGui.Sqlite' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'Sqlite.cs') }
        $count = [int]([AppForgeGui.Sqlite]::Run($path, 'SELECT COUNT(*) AS n FROM ids', @{})).Rows[0]['n']
    }
    $githubCount = 0
    $githubPath = Join-Path $script:AFRoot 'catalogue\github.json'
    if (Test-Path -LiteralPath $githubPath) { $githubCount = ([IO.File]::ReadAllText($githubPath) | ConvertFrom-Json).entries.Count }
    $scoop = Get-AFScoopCatalogue
    return @{ winget = $count; github = $githubCount; scoop = $scoop.Count; scoopCandidates = @($scoop | Where-Object { $_.importable }).Count; total = $count + $githubCount + $scoop.Count }
}
function Search-AFCatalogue([string]$Search = '', [string]$Source = '', [int]$Limit = 500) {
    if ($Search.Length -gt 200 -or $Source -notin @('','winget','github','scoop') -or $Limit -lt 1 -or $Limit -gt 1000) { throw 'Invalid catalog filter.' }
    $results = [Collections.Generic.List[object]]::new()
    $bundled=@{}
    foreach ($profile in (Get-AFBundledProfiles)) {
        if ($profile.sourceType -eq 'winget' -and $profile.trustedPublishers.Count -and (Get-AFRunAsAccount $profile) -eq 'system') {
            $bundled[$profile.packageId]=$profile
            if ($Source -in @('','winget') -and ($profile.name+' '+$profile.packageId).IndexOf($Search,[StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $results.Add([PSCustomObject]@{id=$profile.id;name=$profile.name;vendor=$profile.vendor;sourceType='winget';sourceId=$profile.packageId;assetPattern='';versionPattern='';sourceURL='';availableVersion='';status='Configured profile';importable=$true;description='Silent commands, detection and publisher rules included. Choose your deployment groups.';homepage=''})
            }
        }
    }
    if ($Source -in @('','github')) {
        $github = [IO.File]::ReadAllText((Join-Path $script:AFRoot 'catalogue\github.json')) | ConvertFrom-Json
        foreach ($entry in $github.entries) {
            if (($entry.name + ' ' + $entry.repository).IndexOf($Search, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $results.Add([PSCustomObject]@{ id = $entry.id; name = $entry.name; vendor = $entry.vendor; sourceType = 'github'; sourceId = $entry.repository; assetPattern = $entry.assetPattern; versionPattern = [string]$entry.versionPattern; sourceURL = ''; availableVersion = ''; status = 'Needs configuration'; importable = $true; description = ''; homepage = 'https://github.com/' + $entry.repository })
            }
        }
    }
    $path = Get-AFCataloguePath
    if ($Source -in @('','winget') -and (Test-Path -LiteralPath $path)) {
        if (-not ('AppForgeGui.Sqlite' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'Sqlite.cs') }
        $query = '%' + $Search.Replace('\','\\').Replace('%','\%').Replace('_','\_') + '%'
        $sql = "SELECT i.id,MAX(n.name) AS name FROM manifest m JOIN ids i ON m.id=i.rowid JOIN names n ON m.name=n.rowid WHERE i.id LIKE @q ESCAPE '\' OR n.name LIKE @q ESCAPE '\' GROUP BY i.id ORDER BY name LIMIT @limit"
        $rows = [AppForgeGui.Sqlite]::Run($path, $sql, @{ q = $query; limit = $Limit })
        foreach ($row in $rows.Rows) { if ($bundled.ContainsKey([string]$row['id'])) {continue}; $results.Add([PSCustomObject]@{ id = [string]$row['id']; name = [string]$row['name']; vendor = ([string]$row['id']).Split('.')[0]; sourceType = 'winget'; sourceId = [string]$row['id']; assetPattern = ''; versionPattern = ''; sourceURL = ''; availableVersion = ''; status = 'Check manifest'; importable = $true; description = ''; homepage = '' }) }
    }
    if ($Source -in @('','scoop')) {
        foreach ($entry in (Get-AFScoopCatalogue)) {
            if (($entry.name + ' ' + $entry.sourceId + ' ' + $entry.description).IndexOf($Search,[StringComparison]::OrdinalIgnoreCase) -ge 0) { $results.Add($entry) }
        }
    }
    return ,@($results.ToArray() | Sort-Object @{Expression={if($_.status -eq 'Configured profile'){0}else{1}}},name | Select-Object -First $Limit)
}
function New-AFWingetCatalogueDraft($Entry,$Result) {
    $profile=[PSCustomObject]$Result.profile
    $profile.name=[string]$Entry.name; $profile.vendor=[string]$Entry.vendor; $profile.usePsadt=$false
    $profile | Add-Member -NotePropertyName trustedPublishers -NotePropertyValue @() -Force
    return $profile
}
function Prepare-AFCatalogueImport($Entry,[string]$RunAsAccount='system') {
    if ($Entry.sourceType -eq 'winget') {
        $known=@((Get-AFBundledProfiles)|Where-Object {$_.sourceType -eq 'winget' -and $_.packageId -ceq $Entry.sourceId -and $_.trustedPublishers.Count -and (Get-AFRunAsAccount $_) -eq $RunAsAccount})
        if (-not $known.Count) {
            $inspection=Inspect-AppForgeWinget @{packageId=$Entry.sourceId;reportCompatibility=$true;runAsAccount=$RunAsAccount}
            if (-not $inspection.supported) { return @{status='unsupported';reason=$inspection.reason;code=$inspection.code;availableVersion=$inspection.availableVersion} }
            $profile=New-AFWingetCatalogueDraft $Entry $inspection
            $profile|Add-Member -NotePropertyName runAsAccount -NotePropertyValue $RunAsAccount -Force
            return @{status='ready';profile=$profile;availableVersion=$inspection.availableVersion}
        }
    }
    $profile=Import-AFCatalogueProfile $Entry -RunAsAccount $RunAsAccount
    $profile|Add-Member -NotePropertyName runAsAccount -NotePropertyValue $RunAsAccount -Force
    return @{status='ready';profile=$profile;availableVersion=''}
}
function Import-AFCatalogueProfile($Entry,[ValidateSet('system','user')][string]$RunAsAccount='system') {
    if ($Entry.sourceType -eq 'winget') {
        $known=@((Get-AFBundledProfiles)|Where-Object {$_.sourceType -eq 'winget' -and $_.packageId -ceq $Entry.sourceId -and $_.trustedPublishers.Count -and (Get-AFRunAsAccount $_) -eq $RunAsAccount})
        if ($known.Count -eq 1) {
            $profile=$known[0]|ConvertTo-Json -Depth 25|ConvertFrom-Json
            $profile.selected=$false; $profile.pilotGroupId=''
            return Convert-AFApp $profile
        }
    }
    if ($Entry.sourceType -eq 'scoop') {
        $url = Assert-AppForgeScoopSource $Entry.sourceURL
        $work = Join-Path $script:AppForgeRoot ('work\c-' + [Guid]::NewGuid().ToString('N').Substring(0,12))
        $null = New-Item -ItemType Directory -Path $work -Force
        $document = (Read-AppForgePublicText $url @('raw.githubusercontent.com') $work) | ConvertFrom-Json
        $scoop = Read-AppForgeScoopManifest $document
        $hosts = @($scoop.hostName)
        if ($scoop.hostName -eq 'github.com') { $hosts += @('release-assets.githubusercontent.com','objects.githubusercontent.com') }
        return [PSCustomObject]@{ id = $Entry.id; name = $Entry.name; vendor = ''; description = [string](Get-AppForgeProperty $document 'description' $Entry.name); version = '0.0.0'; sourceType = 'scoop'; sourceURL = $url; installerType = $scoop.installerType; installerName = 'setup.' + $scoop.installerType; installArgs = ''; uninstallPath = ''; uninstallArgs = ''; detectionType = 'file'; detectionPath = ''; downloadHosts = ($hosts -join ','); trustedPublishers = @(); usePsadt = $false; selected = $false; intent = 'required' }
    }
    if ($Entry.sourceType -eq 'winget') {
        $result = Inspect-AppForgeWinget @{ packageId = $Entry.sourceId }
        return New-AFWingetCatalogueDraft $Entry $result
    }
    if ($Entry.sourceType -ne 'github' -or $Entry.sourceId -notmatch '^[\w.-]+/[\w.-]+$') { throw 'Invalid catalog entry.' }
    $type = if ($Entry.assetPattern -like '*.msi') { 'msi' } else { 'exe' }
    $pattern = [string](Get-AppForgeProperty $Entry 'versionPattern' '')
    return [PSCustomObject]@{ id = $Entry.id; name = $Entry.name; vendor = $Entry.vendor; description = $Entry.name; version = '0.0.0'; sourceType = 'github'; repository = $Entry.sourceId; assetPattern = $Entry.assetPattern; versionPattern = $pattern; installerType = $type; installerName = 'setup.' + $type; installArgs = ''; uninstallPath = ''; uninstallArgs = ''; detectionType = 'file'; detectionPath = ''; downloadHosts = 'github.com,release-assets.githubusercontent.com,objects.githubusercontent.com'; trustedPublishers = @(); usePsadt = $false; selected = $false; intent = 'required' }
}
