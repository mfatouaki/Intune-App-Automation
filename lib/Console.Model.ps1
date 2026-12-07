# Configuration and process helpers used by the console and its offline tests.
. (Join-Path $PSScriptRoot 'Catalogue.Adapters.ps1')
function Read-ConsoleAppProfiles([string]$Path){
    $path=Assert-AppForgePlainPath ([IO.Path]::GetFullPath($Path))
    if([IO.Path]::GetExtension($path) -ine '.json' -or -not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -gt 1048576){throw 'Choose a JSON application profile smaller than 1 MB.'}
    $document=[IO.File]::ReadAllText($path)|ConvertFrom-Json
    $entries=if($null -ne $document.PSObject.Properties['apps']){@($document.apps)}else{@($document)}
    $entries=@($entries)
    if(-not $entries.Count -or $entries.Count -gt 500){throw 'A profile file must contain between one and 500 applications.'}
    $seen=@{}
    return ,@(foreach($entry in $entries){
        if($entry.id -notmatch '^[A-Za-z0-9_-]{1,80}$' -or $seen.ContainsKey($entry.id)){throw 'Imported profiles require unique application IDs.'}
        $seen[$entry.id]=$true
        $null=Convert-UpdateApplication $entry
        $entry|Add-Member enabled $true -Force
        $entry|Add-Member autoPublish $false -Force
        $entry|Add-Member groups @() -Force
        $entry|Add-Member intuneAppId '' -Force
        $entry|Add-Member catalogue ([pscustomobject]@{status='configured';category='Custom';packageId=$entry.id;reason='Imported JSON profile. Configure your Intune groups before automatic publication.'}) -Force
        $entry
    })
}
function Get-ConsoleCatalogue([string]$Root){
    $path=Join-Path $Root 'catalogue\apps.json'
    if(-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -gt 1048576){throw 'The application catalogue is missing or exceeds 1 MB.'}
    $document=[IO.File]::ReadAllText($path)|ConvertFrom-Json
    if($document.schemaVersion -ne 1 -or @($document.apps).Count -gt 500){throw 'Unsupported application catalogue.'}
    $seen=@{}
    foreach($entry in $document.apps){
        if($entry.id -notmatch '^[a-zA-Z0-9_-]{1,80}$' -or $seen.ContainsKey($entry.id)){throw 'Catalogue application IDs must be unique.'}
        $seen[$entry.id]=$true
        if($entry.catalogue.status -notin @('configured','vendor-input','source-review')){throw 'Invalid catalogue profile status.'}
        # Validate executable settings when importing, not every profile on every
        # search-window opening. The catalogue itself performs no engine action.
        if($entry.catalogue.status -eq 'configured' -and (-not $entry.source -or -not $entry.installation -or -not $entry.detection -or -not $entry.trustedPublishers.Count)){throw 'Configured catalogue entry is incomplete.'}
    }
    return ,@($document.apps)
}
function Add-ConsoleCatalogueEntries($Document,$Entries){
    # Return a new document; never modify credentials, targets or the input object.
    $copy=$Document|ConvertTo-Json -Depth 30|ConvertFrom-Json
    $apps=[Collections.Generic.List[object]]::new()
    $ids=@{}
    foreach($entry in $copy.apps){$apps.Add($entry);$ids[$entry.id]=$true}
    foreach($entry in $Entries){
        $missing=Get-CatalogueMissingSettings $entry
        if($missing.Count){throw ($entry.name+': '+($missing -join '; '))}
        if($ids.ContainsKey($entry.id)){continue}
        $alreadyConfigured=@($apps|Where-Object {
            $existingName=[string](Get-AppForgeProperty $_ 'name' '')
            if(-not $existingName -and (Get-AppForgeProperty $_ 'profile' '')){
                try{$existingName=(Convert-UpdateApplication $_).name}catch{}
            }
            $existingName -ieq $entry.name -and (Get-AppForgeProperty $_ 'context' 'system') -eq (Get-AppForgeProperty $entry 'context' 'system')
        })
        if($alreadyConfigured.Count){continue}
        $new=$entry|ConvertTo-Json -Depth 30|ConvertFrom-Json
        $new.enabled=$true;$new.autoPublish=$false;$new.groups=@();$new.intuneAppId=''
        $null=Convert-UpdateApplication $new
        $apps.Add($new);$ids[$new.id]=$true
    }
    if($apps.Count -gt 500){throw 'Maximum 500 app configurations.'}
    $copy.apps=@($apps.ToArray())
    return $copy
}
function Get-ConsoleConfigurationStamp([string]$Path){
    if(-not [IO.File]::Exists($Path)){return ''}
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}
function Save-ConsoleConfiguration($Document,[string]$Path,[string]$ExpectedStamp){
    $path=Assert-AppForgePlainPath ([IO.Path]::GetFullPath($Path))
    $lock=[IO.File]::Open($path+'.lock',[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    $temp=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        if((Get-ConsoleConfigurationStamp $path) -cne $ExpectedStamp){throw 'Configuration changed outside this console. Reopen it before saving.'}
        $json=$Document|ConvertTo-Json -Depth 30
        [IO.File]::WriteAllText($temp,$json,[Text.UTF8Encoding]::new($false))
        $checked=Read-UpdateConfiguration $temp
        foreach($entry in $checked.apps){if($entry.enabled){$null=Convert-UpdateApplication $entry}}
        if([IO.File]::Exists($path)){[IO.File]::Replace($temp,$path,[Management.Automation.Language.NullString]::Value)}else{[IO.File]::Move($temp,$path)}
        return Get-ConsoleConfigurationStamp $path
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)};$lock.Dispose()}
}
function Get-ConsoleWindowsArgument([string]$Value){
    # Windows CommandLineToArgvW quoting, without a shell or encoded commands.
    if($Value -match '[\x00\r\n]'){throw 'Invalid command argument'}
    return '"'+[regex]::Replace([regex]::Replace($Value,'(\\*)"','$1$1\"'),'(\\+)$','$1$1')+'"'
}
function Get-ConsoleRunArguments([string]$Root,[string]$Config,[string]$State,[string]$Mode,[string]$Result,[switch]$SourceOnly){
    if($Mode -notin @('Check','Prepare','Publish','Reconcile','Connection','Groups','Apps')){throw 'Unsupported operation'}
    $args=@('-NoProfile','-NonInteractive','-File',(Get-ConsoleWindowsArgument (Join-Path $Root 'Update-IntuneApps.ps1')),'-ConfigPath',(Get-ConsoleWindowsArgument $Config),'-StateDirectory',(Get-ConsoleWindowsArgument $State),'-Mode',$Mode)
    if($Result){$args+=@('-ResultPath',(Get-ConsoleWindowsArgument $Result))}
    if($SourceOnly){if($Mode -ne 'Check'){throw 'SourceOnly requires Check'};$args+='-SourceOnly'}
    return $args -join ' '
}
function Start-ConsoleProcess([string]$Root,[string]$Config,[string]$State,[string]$Mode,[string]$Result,[switch]$SourceOnly){
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=Join-Path $PSHOME 'powershell.exe'
    $info.Arguments=Get-ConsoleRunArguments $Root $Config $State $Mode $Result -SourceOnly:$SourceOnly
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $process=[Diagnostics.Process]::new();$process.StartInfo=$info
    if(-not $process.Start()){throw 'PowerShell could not start'}
    return @{process=$process;stdout=$process.StandardOutput.ReadToEndAsync();stderr=$process.StandardError.ReadToEndAsync();result=$Result;mode=$Mode}
}
function Get-ConsoleTaskXml([string]$Root,[string]$Config,[string]$State,[string]$Account,[int]$IntervalHours=6){
    if(-not $Account.Trim() -or $Account -match '[\x00\r\n]' -or $IntervalHours -lt 1 -or $IntervalHours -gt 168){throw 'Enter the task account and an interval between 1 and 168 hours.'}
    foreach($path in @($Root,$Config,$State)){$null=Assert-AppForgePlainPath $path}
    $arguments=Get-ConsoleRunArguments $Root $Config $State Publish ''
    $escape={param($value)[Security.SecurityElement]::Escape([string]$value)}
    $start=[DateTime]::Now.AddMinutes(5).ToString('yyyy-MM-ddTHH:mm:ss')
    return @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
 <RegistrationInfo><Description>Intune App Automation: run configured automatic updates without an open console.</Description></RegistrationInfo>
 <Triggers><TimeTrigger><Repetition><Interval>PT${IntervalHours}H</Interval><StopAtDurationEnd>false</StopAtDurationEnd></Repetition><StartBoundary>$start</StartBoundary><Enabled>true</Enabled></TimeTrigger></Triggers>
 <Principals><Principal id="Author"><UserId>$(& $escape $Account)</UserId><LogonType>Password</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
 <Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><StartWhenAvailable>true</StartWhenAvailable><Enabled>true</Enabled><ExecutionTimeLimit>PT8H</ExecutionTimeLimit></Settings>
 <Actions Context="Author"><Exec><Command>$(& $escape (Join-Path $PSHOME 'powershell.exe'))</Command><Arguments>$(& $escape $arguments)</Arguments><WorkingDirectory>$(& $escape $Root)</WorkingDirectory></Exec></Actions>
</Task>
"@
}
function Get-ConsoleReports([string]$State){
    $folder=Join-Path $State 'logs'
    if(-not (Test-Path -LiteralPath $folder)){return ,@()}
    $files=@(Get-ChildItem -LiteralPath $folder -File -Filter '*.json'|Where-Object {$_.Name -like 'run-*' -or $_.Name -like 'console-*'}|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 100)
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    return ,@(foreach($file in $files){
        try{
            $report=Get-Content -LiteralPath $file.FullName -Raw|ConvertFrom-Json
            foreach($row in @($report.results)){
                $appId=[string](Get-AppForgeProperty $row 'appId' '')
                $key=@($report.at,$report.mode,$appId,$row.app,$row.status,$row.intuneVersion,$row.sourceVersion,$row.detail)|ConvertTo-Json -Compress
                if(-not $seen.Add($key)){continue}
                [pscustomobject]@{time=$report.at;mode=$report.mode;appId=$appId;app=$row.app;status=$row.status;intuneVersion=$row.intuneVersion;sourceVersion=$row.sourceVersion;detail=$row.detail}
            }
            if($report.error){[pscustomobject]@{time=$report.at;mode=$report.mode;app='Operation';status='Error';intuneVersion='';sourceVersion='';detail=$report.error}}
        }catch{
            [pscustomobject]@{time=$file.LastWriteTimeUtc.ToString('o');mode='Report';app=$file.Name;status='Unreadable';intuneVersion='';sourceVersion='';detail='Cannot read this report.'}
        }
    })
}

. (Join-Path $PSScriptRoot 'Catalogue.Store.ps1')
