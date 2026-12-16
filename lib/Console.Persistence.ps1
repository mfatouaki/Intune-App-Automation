# Atomic JSON persistence only. Validators are supplied by the existing engine.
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
        Test-AFLocalDependencyConfiguration $checked.apps
        foreach($entry in $checked.apps){if($entry.enabled){$null=Convert-UpdateApplication $entry}}
        if([IO.File]::Exists($path)){[IO.File]::Replace($temp,$path,[Management.Automation.Language.NullString]::Value)}else{[IO.File]::Move($temp,$path)}
        return Get-ConsoleConfigurationStamp $path
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)};$lock.Dispose()}
}
