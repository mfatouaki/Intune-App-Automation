[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'));$engine=Join-Path $root 'engine'
foreach($name in @('Core','Packaging','Intune','Catalogue')){. (Join-Path $engine ('lib\'+$name+'.ps1'))}
foreach($name in @('Runner','Console.Model','Console.Ui')){. (Join-Path $root ('lib\'+$name+'.ps1'))}
$data=Join-Path $env:TEMP ('IAA-Workflow-'+[guid]::NewGuid().ToString('N').Substring(0,6));Initialize-AF $engine $data
$checks=0
function Check($condition,$name){if(-not $condition){throw ('FAIL: '+$name)};$script:checks++;Write-Output ('PASS: '+$name)}
function Blocked($action,$name){$blocked=$false;try{& $action|Out-Null}catch{$blocked=$true};Check $blocked $name}
$document=Get-Content (Join-Path $root 'apps.json') -Raw|ConvertFrom-Json
$document.apps=@($document.apps[0]);$appEntry=$document.apps[0];$appEntry.enabled=$true;$appEntry.autoPublish=$false;$appEntry.groups=@()
$reports=@(
 [pscustomobject]@{appId=$appEntry.id;app='Notepad++';time='2026-12-03';status='Published';sourceVersion='2.0';intuneVersion='1.0';detail='Published'},
 [pscustomobject]@{appId=$appEntry.id;app='Notepad++';time='2026-12-04';status='Error';sourceVersion='';intuneVersion='';detail='Source unavailable'},
 [pscustomobject]@{appId='different-context';app='Notepad++';time='2026-12-05';status='Published';sourceVersion='9.0';intuneVersion='8.0';detail='Other app'}
)
$progress=Get-ConsoleAppProgress $appEntry $reports 'Notepad++'
Check ($progress.sourceVersion -eq '2.0' -and $progress.intuneVersion -eq '2.0' -and $progress.status -eq 'Error') 'Last confirmed versions survive a newer error and ignore another configuration ID'
$sourceReport=[pscustomobject]@{appId=$appEntry.id;app='Notepad++';time='2026-12-04';status='Source checked';sourceVersion='3.0';intuneVersion='';detail='Checked'}
$progress=Get-ConsoleAppProgress $appEntry @($sourceReport) 'Notepad++'
Check ($progress.sourceVersion -eq '3.0' -and $progress.intuneVersion -eq '-') 'Source-only discovery does not invent an Intune version'
$progress=Get-ConsoleAppProgress $appEntry @() 'Notepad++'
Check ($progress.sourceVersion -eq '-' -and $progress.intuneVersion -eq '-' -and $progress.mode -eq 'Manual') 'Empty history gives explicit unknown versions and manual mode'
$config=Join-Path $data 'apps.json';$null=Save-ConsoleConfiguration $document $config ''
$mainWindow=Initialize-ConsoleUi $root $config $data;$mainWindow.ShowActivated=$false;$mainWindow.Left=-10000;$mainWindow.Top=-10000;$mainWindow.Show();$mainWindow.UpdateLayout()
Check ($script:Console.controls.AppDetailVersion.Text -eq 'Source -   /   Intune -') 'Selected-app detail renders explicit unknown versions'
$detailColor=$script:Console.controls.AppDetailName.Foreground.Color;Check ($detailColor.R -gt 200 -and $detailColor.G -gt 200 -and $detailColor.B -gt 200) 'Dark content has a readable foreground independently of sidebar selection'
$group=[pscustomobject]@{id='11111111-2222-3333-4444-555555555555';displayName='Finance devices'}
$null=New-Item -ItemType Directory -Path (Join-Path $data 'logs') -Force
$groupReport=@{mode='Groups';exitCode=0;connection=@{tenantId='test-tenant'};data=@($group)}
[IO.File]::WriteAllText((Join-Path $data 'logs\console-group-fixture.json'),($groupReport|ConvertTo-Json -Depth 8))
Check ((Get-ConsoleSavedGroups $data 'test-tenant')[0].displayName -eq 'Finance devices') 'Successful group reads populate the picker on the next startup'
$otherGroups=Get-ConsoleSavedGroups $data 'other-tenant'
Check ($otherGroups.Count -eq 0) 'Cached groups cannot leak into another tenant configuration'
$script:Console.groupDirectory=@($group)
$editWindow=New-ConsoleAppEditor $appEntry
Check ($script:Editor.tabs.SelectedIndex -eq 1) 'Existing application opens directly on deployment settings'
$script:Editor.groupPicker.SelectedIndex=0;$script:Editor.intentPicker.SelectedValue='available'
$script:Editor.addNamedGroup.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
Check ($script:Editor.groups.Count -eq 1 -and $script:Editor.groups[0].displayName -eq 'Finance devices' -and $script:Editor.groups[0].intent -eq 'available') 'Actual named-group button assigns the selected group and intent'
Blocked {Add-ConsoleNamedGroup $group 'required'} 'Duplicate group assignments are rejected'
$script:Editor.auto.IsChecked=$true
$savedEntry=Read-ConsoleEditorEntry
Check ($savedEntry.autoPublish -and $savedEntry.groups[0].id -eq $group.id) 'Named group and automatic mode survive editor serialization'
$script:Editor.groups.Clear()
Blocked {Read-ConsoleEditorEntry} 'Automatic mode cannot save with no included deployment group'
$editWindow.Close()
$custom=Get-Content (Join-Path $root 'examples\custom-msi.json') -Raw|ConvertFrom-Json
$editWindow=New-ConsoleAppEditor $custom
Check ($script:Editor.fields.versionField.Visibility -eq 'Visible' -and $script:Editor.fields.assetPattern.Visibility -eq 'Collapsed') 'JSON source shows metadata fields and hides GitHub-only settings'
$script:Editor.fields.sourceType.SelectedItem=(Get-CatalogueSourceLabel 'github')
Check ($script:Editor.fields.assetPattern.Visibility -eq 'Visible' -and $script:Editor.fields.versionField.Visibility -eq 'Collapsed') 'Source selection updates relevant editor fields'
$editWindow.Close();$mainWindow.Close()
Write-Output ('Checks: '+$checks+'. Actual WPF events and offline reports. No network or installer execution.')
