# Offline contract: update-only requirement rule and "postpone while running" install wrapper.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop';Set-StrictMode -Version 2
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-UpdateOnly-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$script:checks=0
function Check($Condition,$Name){if(-not $Condition){throw ('FAIL: '+$Name)};$script:checks++}
function Blocked([scriptblock]$Action,$Name){$failed=$false;try{& $Action|Out-Null}catch{$failed=$true};Check $failed $Name}
try{
    $entry=Copy-CatalogueObject (@((Get-CatalogueTemplates $root)|Where-Object id -eq 'notepad')[0])
    $entry|Add-Member updateOnly $true -Force;$entry|Add-Member deferIfRunning @('Notepad++.exe','notepad++.exe') -Force
    $app=Convert-UpdateApplication $entry
    Check ($app.updateOnly -eq $true) 'updateOnly survives JSON -> engine normalisation'
    Check (@((Get-AFAppOptions $app).deferIfRunning) -join ',' -ceq 'notepad++.exe') 'Process names are normalised and de-duplicated'
    Blocked {Get-AFAppOptions @{updateOnly='yes'}} 'updateOnly must be boolean'
    Blocked {Get-AFAppOptions @{deferIfRunning=@('a&calc.exe')}} 'Shell metacharacters in process names rejected'
    Blocked {Get-AFAppOptions @{deferIfRunning=@('chrome')}} 'Process names must be .exe names'

    # Wrapper: postpone with Intune retry code while the program runs.
    $templates=New-AFTemplates $app '8.9.9'
    $install=$templates['Install-Application.cmd']
    Check ($install -match 'tasklist /NH /FI "IMAGENAME eq notepad\+\+\.exe" \| find /I "notepad\+\+\.exe" >nul && exit /b 1618') 'Install wrapper exits 1618 while the program runs'
    Check ($install.IndexOf('exit /b 1618') -gt 0 -and $install.IndexOf('exit /b 1618') -lt $install.IndexOf('Setup.exe')) 'Running-process check precedes the installer'
    Blocked {$bad=$app|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.deferIfRunning=@('x" & del c:\*.exe');New-AFTemplates $bad '8.9.9'} 'Template builder re-validates process names'

    # MSI: "already installed" uses the stable UpgradeCode, never the new ProductCode.
    $msi=$app|ConvertTo-Json -Depth 20|ConvertFrom-Json
    $msi|Add-Member detectionType 'msi' -Force;$msi|Add-Member productCode 'auto' -Force;$msi|Add-Member installerType 'msi' -Force;$msi.PSObject.Properties.Remove('registeredIdentity')
    $product='{AAAAAAAA-1111-2222-3333-444444444444}';$upgrade='{bbbbbbbb-1111-2222-3333-444444444444}'
    $withUpgrade=New-AFTemplates $msi '1.0.0' $product '1.0.0' $upgrade
    Check ($withUpgrade['Require-Installed.ps1'] -match "RelatedProducts\('\{BBBBBBBB-1111-2222-3333-444444444444\}'\)" -and $withUpgrade['Require-Installed.ps1'] -notmatch 'AAAAAAAA') 'MSI requirement checks the UpgradeCode, not the new ProductCode'
    Check (-not (New-AFTemplates $msi '1.0.0' $product '1.0.0' '').ContainsKey('Require-Installed.ps1')) 'MSI without UpgradeCode gets no installed-product check'

    # Graph: requirement rule only with a release-verified script.
    $dir=Join-Path $data 'release';$null=New-Item -ItemType Directory $dir
    $detect=Join-Path $dir 'Detect-App.ps1';[IO.File]::WriteAllText($detect,'exit 0')
    $require=Join-Path $dir 'Require-Installed.ps1';[IO.File]::WriteAllText($require,'Write-Output 1')
    $files=@(@{relative='Require-Installed.ps1';sha256=(Get-FileHash $require -Algorithm SHA256).Hash.ToLowerInvariant()})
    $release=@{manifest=@{app=$app;version='8.9.9';detectionPath=$detect;files=$files}}
    $rule=@((New-AFIntuneBody $release 'test' @{name='p.intunewin';setupFile='Install-Application.cmd'}).rules|Where-Object {$_.ContainsKey('displayName') -and $_['displayName'] -eq 'Already installed (update only)'})
    Check ($rule.Count -eq 1 -and $rule[0].ruleType -eq 'requirement' -and $rule[0].operationType -eq 'integer' -and $rule[0].operator -eq 'equal' -and $rule[0].comparisonValue -eq '1') 'Update-only adds an integer requirement rule'
    Check ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($rule[0].scriptContent)) -eq 'Write-Output 1') 'Requirement rule carries the release script'
    [IO.File]::WriteAllText($require,'Write-Output 1 # changed')
    Blocked {New-AFIntuneBody $release 'test' @{name='p.intunewin';setupFile='Install-Application.cmd'}} 'Changed requirement script blocks publication'
    $app.updateOnly=$false
    Check (-not @((New-AFIntuneBody $release 'test' @{name='p.intunewin';setupFile='Install-Application.cmd'}).rules|Where-Object {$_.ContainsKey('displayName') -and $_['displayName'] -eq 'Already installed (update only)'}).Count) 'No requirement rule without update-only'
    Write-Output ("{0} checks passed." -f $script:checks)
}finally{Remove-Item -LiteralPath $data -Recurse -Force -ErrorAction SilentlyContinue}
