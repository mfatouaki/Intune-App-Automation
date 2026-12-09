# Offline contract for "Refresh from WinGet": adds only complete new packages, never touches known entries.
[CmdletBinding()]
param([string]$Root='')
$ErrorActionPreference='Stop'
if(-not $Root){$Root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))}
$engine=Join-Path $Root 'engine'
. (Join-Path $engine 'lib\Core.ps1'); . (Join-Path $Root 'lib\Runner.ps1'); . (Join-Path $Root 'lib\Console.Model.ps1')
$data=Join-Path $env:TEMP ('IAA-Refresh-Test-'+[guid]::NewGuid().ToString('N').Substring(0,8))
Initialize-AF $engine $data
$script:checks=0
function Check($Condition,[string]$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++;Write-Output ('PASS: '+$Name)}
try{
    # Index fixture: 1000 filler packages (index sanity floor), plus the cases under test.
    $index=Join-Path $data 'fixture-index.sqlite'
    [AppForgeGui.Sqlite]::Initialize($index,@'
CREATE TABLE ids(id TEXT); CREATE TABLE versions(version TEXT); CREATE TABLE manifest(id INTEGER, version INTEGER);
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<1000) INSERT INTO ids(id) SELECT 'Zz.Filler'||i FROM n;
INSERT INTO ids(id) VALUES('Aa.Complete'),('Aa.Incomplete'),('Aa.Edited'),('Aa.Beta');
INSERT INTO versions(version) VALUES('1.0'),('2.0'),('3.0-beta');
INSERT INTO manifest(id,version) SELECT rowid,1 FROM ids WHERE id<>'Aa.Beta';
INSERT INTO manifest(id,version) SELECT rowid,2 FROM ids WHERE id='Aa.Complete';
INSERT INTO manifest(id,version) SELECT rowid,3 FROM ids WHERE id='Aa.Beta';
'@)
    function Get-AFCurrentWingetIndex([string]$WorkDirectory){return $index}
    $script:fetched=[Collections.Generic.List[string]]::new()
    function Read-AppForgePublicText([string]$Url,[string[]]$AllowedHosts,[string]$WorkDirectory){
        $script:fetched.Add($Url)
        if($Url -notmatch '/([\d.]+)/(Aa\.\w+)\.(installer|locale\.en-US)\.yaml$'){throw 'not in fixture'}
        if($Matches[3] -eq 'installer'){return "PackageIdentifier: $($Matches[2])`nPackageVersion: $($Matches[1])`nInstallers:`n- Architecture: x64`n  InstallerType: inno`n  InstallerUrl: https://vendor.example/setup.exe`n  InstallerSha256: $('A'*64)`nManifestType: installer`n"}
        return "PackageIdentifier: $($Matches[2])`nPackageName: Fixture $($Matches[2])`nPublisher: Fixture Vendor`nShortDescription: Fixture app`nTags:`n- tools`n- fixture`n"
    }
    $template=@((Read-CatalogueStore $Root $data).apps|Where-Object id -CEQ 'notepad')[0]|ConvertTo-Json -Depth 30
    function New-CataloguePreparedProfile($Record){
        if($Record.packageId -ne 'Aa.Complete'){throw 'Silent install arguments missing.'}
        if($Record.manifest.PackageName -cne 'Fixture Aa.Complete' -or @($Record.manifest.Tags).Count -ne 2 -or $Record.manifest.PackageVersion -ne '2.0'){throw 'Locale or version not merged.'}
        $entry=$template|ConvertFrom-Json;$entry.id='wg-aa-complete';$entry.name='Fixture Complete';$entry.source=[pscustomobject]@{type='winget';id='Aa.Complete'}
        return $entry
    }
    $store=Read-CatalogueStore $Root $data
    $edited=$template|ConvertFrom-Json;$edited.id='my-edited';$edited.name='My edited app';$edited.source=[pscustomobject]@{type='winget';id='Aa.Edited'}
    $store.apps=@($store.apps)+@($edited)
    $result=Update-AFWingetCatalogue $store $Root $data 3
    Check (@($result.entries).Count -eq 1 -and $result.entries[0].id -eq 'wg-aa-complete') 'Only the complete new package is added'
    Check ($result.message -match '1 not deployable' -and $result.message -match 'Silent install arguments missing') 'Incomplete package is counted with its reason, not added'
    Check (-not @($script:fetched|Where-Object {$_ -match 'Aa\.Edited|Aa\.Beta'}).Count) 'Known (edited) and non-numeric versions are never fetched'
    Check ($script:fetched -match '/Aa/Complete/2\.0/' -and -not ($script:fetched -match '/Aa/Complete/1\.0/')) 'Highest numeric version is used'
    $gone=@($store.apps|Where-Object {$_.source.type -eq 'winget' -and $_.source.id -notlike 'Aa.*'})[0].name
    Check (@($result.removed) -contains $gone -and -not (@($result.removed) -contains 'Notepad++')) 'WinGet entries missing from the index are reported and kept; vendor sources are not'
    Check ($result.pending -gt 3 -and $result.message -match 'run Refresh again') 'Cap reports remaining packages'
    $merged=Merge-CatalogueProfiles $store $result.entries
    Check (@($merged.document.apps|Where-Object id -eq 'my-edited')[0].name -ceq 'My edited app') 'User-edited entry is unchanged after merge'
    $script:fetched.Clear()
    $again=Update-AFWingetCatalogue $store $Root $data 3
    Check (-not @($script:fetched|Where-Object {$_ -match 'Aa\.Incomplete'}).Count) 'Rejected package is not fetched again at the same version'
    Write-Output ("{0} checks passed." -f $script:checks)
}finally{Remove-Item -LiteralPath $data -Recurse -Force -ErrorAction SilentlyContinue}
