function New-AFJsonPsadtTemplates($App,[string]$Version,$Templates) {
    # Existing custom scripts and registry-resolved vendor uninstallers retain
    # their explicit legacy contract. Standard MSI/EXE profiles use fixed scripts.
    if($App.customDeploymentScriptPath -or (Get-AppForgeProperty $App 'registryDisplayName' '') -or (Get-AppForgeProperty $App 'registeredIdentity' $null)){return $Templates}
    $root=Join-Path $script:AFRoot 'tools\JsonPSADT'
    . (Join-Path $root 'JsonDeployment.ps1')
    $type=$App.installerType;$context=Get-AFRunAsAccount $App
    $arguments=$App.installArgs
    if($type -eq 'msi' -and -not $arguments){$arguments='/qn /norestart'}
    if($type -eq 'msi' -and $context -eq 'user'){$arguments+=' ALLUSERS="" MSIINSTALLPERUSER=1'}
    $uninstall=if($type -eq 'msi'){@{type='msi';file=$App.installerName;arguments='/qn /norestart'}}else{@{type='exe';file=$App.uninstallPath;arguments=$App.uninstallArgs}}
    $processes=@($App.closeProcesses.Split(',')|ForEach-Object {$_.Trim() -replace '\.exe$',''}|Where-Object {$_})
    $config=[ordered]@{schemaVersion=2;deployMode=(Get-AppForgeProperty $App 'psadtDeployMode' 'Silent');app=@{name=$App.name;publisher=$App.vendor;version=$Version;architecture='x64';context=$context};install=@(@{type=$type;file=$App.installerName;arguments=$arguments});uninstall=@($uninstall);closeProcesses=$processes;successExitCodes=@(0);rebootExitCodes=@(1641,3010);detection=@()}
    # Intune uses the existing self-contained detector, including custom script
    # detection. It is kept outside the wrapper to preserve each profile's rules.
    $validated=Assert-JsonWorkflow ($config|ConvertTo-Json -Depth 20|ConvertFrom-Json)
    $Templates['app.json']=$validated|ConvertTo-Json -Depth 20
    foreach($name in @('Invoke-AppDeployToolkit.ps1','JsonDeployment.ps1','JsonWorkflow.ps1')){
        $Templates[$name]=[IO.File]::ReadAllText((Join-Path $root $name))
    }
    $settings=$Templates['intune-settings.json']|ConvertFrom-Json
    $settings.returnCodes|Add-Member -NotePropertyName '69001' -NotePropertyValue 'failed' -Force
    $Templates['intune-settings.json']=$settings|ConvertTo-Json -Depth 10
    return $Templates
}
