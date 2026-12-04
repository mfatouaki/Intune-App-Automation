Set-StrictMode -Version 3
. (Join-Path $PSScriptRoot 'JsonWorkflow.ps1')

function Get-JsonValue($Object,[string]$Name,$Default=$null){
    $property=$Object.PSObject.Properties[$Name]
    if($null -ne $property){return ,$property.Value}
    return ,$Default
}
function Assert-JsonFields($Object,[string[]]$Allowed,[string]$Section){
    if($null -eq $Object -or $Object -isnot [pscustomobject]){throw "$Section must be a JSON object."}
    foreach($property in $Object.PSObject.Properties){if($property.Name -notin $Allowed){throw "Unknown field $Section.$($property.Name)."}}
}
function Read-JsonDeployment([string]$Path){
    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){throw 'app.json was not found.'}
    if((Get-Item -LiteralPath $Path).Length -gt 65536){throw 'app.json exceeds 64 KB.'}
    $config=[IO.File]::ReadAllText($Path)|ConvertFrom-Json -ErrorAction Stop
    if((Get-JsonValue $config 'schemaVersion') -eq 2){return Assert-JsonWorkflow $config}
    Assert-JsonFields $config @('schemaVersion','app','install','uninstall','repair','closeProcesses','successExitCodes','rebootExitCodes','deployMode') 'root'
    if((Get-JsonValue $config 'schemaVersion') -ne 1){throw 'Unsupported JSON schemaVersion.'}
    if((Get-JsonValue $config 'deployMode' 'Silent') -notin @('Auto','Interactive','NonInteractive','Silent')){throw 'Invalid deployMode.'}
    $app=Get-JsonValue $config 'app'
    Assert-JsonFields $app @('name','publisher','version','architecture','context') 'app'
    foreach($field in @('name','publisher','version')){
        $value=Get-JsonValue $app $field
        if($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value) -or $value.Length -gt 150 -or $value -match '[\x00-\x1f]'){throw "Invalid app.$field."}
    }
    if($app.version -notmatch '^\d+(?:\.\d+){0,3}$'){throw 'app.version must be numeric, for example 25.01.'}
    if((Get-JsonValue $app 'architecture' 'x64') -notin @('x64','x86','arm64')){throw 'Invalid app.architecture.'}
    if((Get-JsonValue $app 'context' 'system') -notin @('system','user')){throw 'app.context must be system or user.'}
    foreach($name in @('install','uninstall','repair')){
        $action=Get-JsonValue $config $name
        if($null -eq $action){if($name -ne 'repair'){throw "$name is required."};continue}
        Assert-JsonFields $action @('type','file','productCode','arguments','sha256') $name
        if((Get-JsonValue $action 'type') -notin @('msi','exe')){throw "$name.type must be msi or exe."}
        $file=Get-JsonValue $action 'file' '';$product=Get-JsonValue $action 'productCode' ''
        if($file -isnot [string] -or $product -isnot [string]){throw "Invalid $name file or productCode."}
        if($product){
            if($name -eq 'install' -or $action.type -ne 'msi' -or $file -or $product -notmatch '^\{[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}\}$'){throw "$name needs either an MSI file or a valid Product Code."}
        }elseif(-not $file){throw "$name.file is required."}
        if($file){
            if($file -match '[\x00-\x1f"*?]' -or $file.Length -gt 500 -or $file -match '(^|[\\/])\.\.([\\/]|$)' -or $file.StartsWith('\\') -or $file -match '^[a-z]+://'){throw "Invalid $name.file."}
            if([IO.Path]::GetExtension($file) -ine ('.'+$action.type)){throw "$name.file extension must match type."}
            if([IO.Path]::GetFileName($file) -match '^(?i:cmd|powershell|pwsh|wscript|cscript|rundll32|msiexec)\.exe$'){throw 'Use a vendor installer, not a shell or generic launcher.'}
            if($name -eq 'install' -and ($file -match ':' -or $file.Contains('%') -or [IO.Path]::IsPathRooted($file))){throw 'install.file must be relative to the Files folder.'}
        }
        $arguments=Get-JsonValue $action 'arguments' ''
        if($arguments -isnot [string] -or $arguments.Length -gt 4096 -or $arguments -match '[\x00-\x1f]'){throw "Invalid $name.arguments."}
        $hash=Get-JsonValue $action 'sha256' ''
        if($hash -isnot [string] -or ($hash -and $hash -notmatch '^[A-Fa-f0-9]{64}$')){throw "Invalid $name.sha256."}
    }
    $processes=Get-JsonValue $config 'closeProcesses' @()
    if($processes -isnot [array] -or $processes.Count -gt 30){throw 'closeProcesses must be an array of process names.'}
    foreach($process in $processes){if($process -isnot [string] -or $process -notmatch '^[A-Za-z0-9_+ .-]{1,100}$' -or $process.EndsWith('.exe')){throw 'Use process names without .exe in closeProcesses.'}}
    foreach($field in @('successExitCodes','rebootExitCodes')){
        $codes=Get-JsonValue $config $field $(if($field -eq 'successExitCodes'){@(0)}else{@(1641,3010)})
        if($codes -isnot [array] -or $codes.Count -lt 1 -or $codes.Count -gt 20){throw "$field must be a nonempty array of exit codes."}
        foreach($code in $codes){if($code -isnot [int] -or $code -lt 0 -or $code -gt 65535){throw "Invalid $field."}}
    }
    return $config
}
function Resolve-JsonAction($Config,[string]$DeploymentType,[string]$Root){
    $action=Get-JsonValue $Config $DeploymentType.ToLowerInvariant()
    if($null -eq $action){throw "$DeploymentType is not configured in app.json."}
    $parameters=@{ArgumentList=[string](Get-JsonValue $action 'arguments' '');PassThru=$true;SuccessExitCodes=(Get-JsonValue $Config 'successExitCodes' @(0));RebootExitCodes=(Get-JsonValue $Config 'rebootExitCodes' @(1641,3010))}
    if(-not $parameters.ArgumentList){$parameters.Remove('ArgumentList')}
    $product=Get-JsonValue $action 'productCode' ''
    if($product){$parameters.ProductCode=[Guid]$product}else{
        $file=[Environment]::ExpandEnvironmentVariables($action.file)
        if($file.Contains('%')){throw 'Unresolved environment variable in action file.'}
        if([IO.Path]::IsPathRooted($file)){
            if($file -notmatch '^[A-Za-z]:\\'){throw 'Use a local Windows file path.'}
            $path=[IO.Path]::GetFullPath($file)
        }else{
            $files=[IO.Path]::GetFullPath((Join-Path $Root 'Files')).TrimEnd('\')+'\'
            $path=[IO.Path]::GetFullPath((Join-Path $files $file))
            if(-not $path.StartsWith($files,[StringComparison]::OrdinalIgnoreCase)){throw 'File escapes the Files folder.'}
        }
        if(-not (Test-Path -LiteralPath $path -PathType Leaf)){throw "Required file not found: $path"}
        $hash=Get-JsonValue $action 'sha256' ''
        if($hash -and (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $hash){throw 'Installer SHA-256 does not match app.json.'}
        $parameters.FilePath=$path
    }
    $command=if($action.type -eq 'msi'){'Start-ADTMsiProcess'}else{'Start-ADTProcess'}
    if($action.type -eq 'msi'){$parameters.Action=$DeploymentType}
    return @{Command=$command;Parameters=$parameters}
}
function Invoke-JsonAction($Plan){
    # Execute an allowlisted PSADT command with data parameters. No evaluated
    # JSON expressions, script blocks, shell command strings or web requests.
    if($Plan.Command -notin @('Start-ADTMsiProcess','Start-ADTProcess')){throw 'Unsupported deployment command.'}
    $parameters=$Plan.Parameters
    & $Plan.Command @parameters
}
