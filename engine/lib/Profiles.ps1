# Portable application profiles contain configuration only, never tenant credentials
# or automatic-publication authorization. Import opens a draft for review.
function Read-AFPortableProfile([string]$Path) {
    $path=Assert-AppForgePlainPath $Path
    if(-not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -gt 262144){throw 'Choose an application profile JSON smaller than 256 KB.'}
    $document=[IO.File]::ReadAllText($path)|ConvertFrom-Json
    if($document.schemaVersion -ne 1 -or $document.kind -cne 'IntuneAppAutomation.Profile' -or -not $document.app){throw 'Not an Intune App Automation application profile.'}
    $app=Convert-AFApp $document.app
    $app.selected=$false
    $app|Add-Member -NotePropertyName suspended -NotePropertyValue $false -Force
    $app|Add-Member -NotePropertyName assignments -NotePropertyValue @() -Force
    $app.pilotGroupId='';$app.supersededAppId='';$app.updatePolicy='notify'
    return $app
}
function Write-AFPortableProfile($App,[string]$Path) {
    $app=Convert-AFApp $App
    foreach($field in @('selected','suspended','monitored','reviewed','reviewedAt','updatePolicy','assignments','pilotGroupId','supersededAppId')){$app.PSObject.Properties.Remove($field)}
    $path=Assert-AppForgePlainPath $Path
    if(Test-Path -LiteralPath $path){throw 'Profile already exists. Choose a new filename.'}
    $document=[ordered]@{schemaVersion=1;kind='IntuneAppAutomation.Profile';app=$app}
    [IO.File]::WriteAllText($path,($document|ConvertTo-Json -Depth 30),[Text.UTF8Encoding]::new($false))
    return $path
}
function Set-AFEditorProfile($Editor,$Profile) {
    if($Editor.Id){throw 'Import profiles from New application to avoid replacing an existing configuration.'}
    $Editor.App=$Profile
    foreach($field in $Editor.Fields.Keys){
        $control=$Editor.Fields[$field];$value=Get-AppForgeProperty $Profile $field ''
        if($control -is [Windows.Controls.CheckBox]){$control.IsChecked=$value -eq $true}
        elseif($control -is [Windows.Controls.ComboBox]){$control.SelectedItem=if($field -eq 'psadtDeployMode' -and -not $value){'Silent'}else{[string]$value}}
        else{$control.Text=if($field -eq 'trustedPublishers'){@($value)-join ';'}else{[string]$value}}
    }
    # Imports deliberately have no assignment or publication authorization.
    $Editor.AssignmentTable.Rows.Clear()
    Update-AFEditorFields $Editor;Update-AFEditorOverview $Editor
}
function Set-AFEditorMsiDefaults($Editor) {
    if($Editor.Fields.installerType.SelectedItem -ne 'msi'){throw 'Select MSI installer type first.'}
    $Editor.Fields.installArgs.Text='/qn /norestart'
    $Editor.Fields.uninstallArgs.Text='/qn /norestart'
    $Editor.Fields.detectionType.SelectedItem='msi'
    $Editor.Fields.productCode.Text='auto'
    $Editor.Fields.uninstallPath.Text=''
    if($Editor.Fields.installerName.Text -notlike '*.msi'){$Editor.Fields.installerName.Text='Setup.msi'}
    Update-AFEditorFields $Editor;Update-AFEditorOverview $Editor
}
function Get-AFEditorWingetEntry($Editor) {
    if($Editor.Id){throw 'Use source lookup when adding a new application.'}
    $id=$Editor.Fields.packageId.Text.Trim()
    if($id -notmatch '^[a-zA-Z0-9][a-zA-Z0-9+_-]*(?:\.[a-zA-Z0-9][a-zA-Z0-9+_-]*)+$' -or $id.Length -gt 120){throw 'Enter the exact WinGet package ID on the Source tab.'}
    $name=$Editor.Fields.name.Text.Trim();$vendor=$Editor.Fields.vendor.Text.Trim()
    if(-not $name){$name=$id};if(-not $vendor){$vendor=$id.Split('.')[0]}
    return [pscustomobject]@{id=($id -replace '[^A-Za-z0-9_-]','-');name=$name;vendor=$vendor;sourceType='winget';sourceId=$id}
}
