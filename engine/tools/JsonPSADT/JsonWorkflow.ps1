# Data-only workflow schema. No Invoke-Expression, custom scripts or downloads.
function Assert-JsonList($Value,[string]$Label,[int]$Limit=50){
    if($Value -isnot [array] -or $Value.Count -gt $Limit){throw "$Label must be an array with at most $Limit items."}
}
function Assert-JsonLocalPath([string]$Value,[string]$Label,[switch]$PackageRelative){
    if([string]::IsNullOrWhiteSpace($Value) -or $Value.Length -gt 500 -or $Value -match '[\x00-\x1f"*?]' -or $Value -match '(^|[\\/])\.\.([\\/]|$)' -or $Value.StartsWith('\\') -or $Value -match '^[a-z]+://'){throw "Invalid $Label path."}
    if($PackageRelative){if([IO.Path]::IsPathRooted($Value) -or $Value -match '[:%]'){throw "$Label must be relative to Files."}}
    elseif($Value -notmatch '^(?:[A-Za-z]:\\|%[A-Za-z0-9_()]+%\\)'){throw "$Label requires an absolute local path or an environment variable."}
}
function Assert-JsonRule($Rule,[string]$Label){
    Assert-JsonFields $Rule @('type','path','valueName','productCode','minVersion','equals','negate') $Label
    $type=Get-JsonValue $Rule 'type' ''
    if($type -notin @('file','registry','msi')){throw "$Label.type must be file, registry or msi."}
    $specific=switch($type){'file'{@('path')};'registry'{@('path','valueName','equals')};'msi'{@('productCode')}}
    Assert-JsonFields $Rule (@('type','minVersion','negate')+$specific) $Label
    if($type -eq 'msi'){
        if((Get-JsonValue $Rule 'productCode' '') -notmatch '^\{[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}\}$'){throw "$Label needs an MSI Product Code."}
    }elseif($type -eq 'file'){Assert-JsonLocalPath (Get-JsonValue $Rule 'path' '') $Label}
    else{
        if((Get-JsonValue $Rule 'path' '') -notmatch '^HK(?:LM|CU):\\[^\x00-\x1f*?]+$'){throw "$Label needs an HKLM/HKCU registry key."}
        if(((Get-JsonValue $Rule 'minVersion' '') -or $Rule.PSObject.Properties['equals']) -and -not (Get-JsonValue $Rule 'valueName' '')){throw "$Label needs valueName for comparison."}
    }
    $version=Get-JsonValue $Rule 'minVersion' ''
    if($version -and ($version -isnot [string] -or $version -notmatch '^\d+(?:\.\d+){0,3}$')){throw "$Label.minVersion must be numeric."}
    if((Get-JsonValue $Rule 'negate' $false) -isnot [bool]){throw "$Label.negate must be true or false."}
    if($null -ne $Rule.PSObject.Properties['equals'] -and $null -ne $Rule.PSObject.Properties['minVersion']){throw "$Label uses either equals or minVersion."}
    if($null -ne $Rule.PSObject.Properties['equals'] -and $type -ne 'registry'){throw "$Label.equals is only for registry values."}
}
function Assert-JsonStep($Step,[string]$Label,[string]$DeploymentType){
    Assert-JsonFields $Step @('type','file','productCode','arguments','sha256','transforms','when','detect','successExitCodes','rebootExitCodes') $Label
    $type=Get-JsonValue $Step 'type' ''
    if($type -notin @('msi','exe','msp') -or ($type -eq 'msp' -and $DeploymentType -ne 'Install')){throw "$Label supports MSI/EXE, and MSP for Install only."}
    $file=Get-JsonValue $Step 'file' '';$product=Get-JsonValue $Step 'productCode' ''
    if($file -isnot [string] -or $product -isnot [string]){throw "$Label.file and productCode must be strings."}
    if($product){
        if($type -ne 'msi' -or $DeploymentType -eq 'Install' -or $file -or $product -notmatch '^\{[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}\}$'){throw "$Label has an invalid Product Code or conflicting file."}
    }else{
        if($DeploymentType -eq 'Install'){Assert-JsonLocalPath $file $Label -PackageRelative}
        elseif($file -match '^(?:[A-Za-z]:|%)'){Assert-JsonLocalPath $file $Label}
        else{Assert-JsonLocalPath $file $Label -PackageRelative}
        if([IO.Path]::GetExtension($file) -ine ('.'+$type)){throw "$Label extension must match type."}
        if([IO.Path]::GetFileName($file) -match '^(?i:cmd|powershell|pwsh|wscript|cscript|rundll32|msiexec)\.exe$'){throw "$Label cannot launch a shell."}
    }
    $arguments=Get-JsonValue $Step 'arguments' ''
    if($arguments -isnot [string] -or $arguments.Length -gt 4096 -or $arguments -match '[\x00-\x1f]'){throw "$Label.arguments must be a single command-line argument string."}
    $hash=Get-JsonValue $Step 'sha256' ''
    if($hash -isnot [string] -or ($hash -and $hash -notmatch '^[A-Fa-f0-9]{64}$')){throw "$Label.sha256 is invalid."}
    $transforms=Get-JsonValue $Step 'transforms' @();Assert-JsonList $transforms "$Label.transforms" 10
    if($transforms.Count -and ($type -ne 'msi' -or $DeploymentType -ne 'Install')){throw 'MST transforms are supported for MSI installation only.'}
    foreach($transform in $transforms){Assert-JsonLocalPath $transform 'transform' -PackageRelative;if([IO.Path]::GetExtension($transform) -ine '.mst'){throw 'A transform must be an MST file.'}}
    foreach($ruleName in @('when','detect')){$rule=Get-JsonValue $Step $ruleName;if($null -ne $rule){Assert-JsonRule $rule "$Label.$ruleName"}}
    foreach($field in @('successExitCodes','rebootExitCodes')){if($null -ne $Step.PSObject.Properties[$field]){Assert-JsonExitCodes $Step $field}}
}
function Assert-JsonExitCodes($Object,[string]$Field){
    $default=@(0);if($Field -eq 'rebootExitCodes'){$default=@(1641,3010)}
    $codes=Get-JsonValue $Object $Field $default;Assert-JsonList $codes $Field 20
    if(-not $codes.Count){throw "$Field cannot be empty."}
    foreach($code in $codes){if($code -isnot [int] -or $code -lt 0 -or $code -gt 65535){throw "Invalid $Field."}}
}
function Assert-JsonMutation($Action,[string]$Label){
    $type=Get-JsonValue $Action 'type' ''
    $fields=switch($type){
        'copyFile' {@('source','destination','overwrite')}
        'writeFile' {@('path','content','encoding','overwrite')}
        'replaceText' {@('path','find','replace','encoding')}
        'removeFile' {@('path')}
        'createDirectory' {@('path')}
        'setRegistry' {@('path','name','value','valueType')}
        'removeRegistryValue' {@('path','name')}
        'service' {@('name','operation','startupType')}
        default {throw "Unsupported $Label action type: $type"}
    }
    Assert-JsonFields $Action (@('type','when')+$fields) $Label
    $when=Get-JsonValue $Action 'when';if($when){Assert-JsonRule $when "$Label.when"}
    switch($type){
        'copyFile' {Assert-JsonLocalPath (Get-JsonValue $Action 'source' '') 'copyFile.source' -PackageRelative;Assert-JsonLocalPath (Get-JsonValue $Action 'destination' '') 'copyFile.destination';if((Get-JsonValue $Action 'overwrite' $false) -isnot [bool]){throw 'overwrite must be true or false.'}}
        {$_ -in @('writeFile','replaceText')} {
            Assert-JsonLocalPath (Get-JsonValue $Action 'path' '') $type
            if((Get-JsonValue $Action 'encoding' 'UTF8') -notin @('UTF8','ASCII','Unicode')){throw 'encoding must be UTF8, ASCII or Unicode.'}
            $fields=if($type -eq 'writeFile'){@('content')}else{@('find','replace')}
            foreach($field in $fields){$value=Get-JsonValue $Action $field;if($value -isnot [string] -or $value.Length -gt 32768){throw "$type.$field must be a string of at most 32 KB."}}
            if($type -eq 'replaceText' -and -not $Action.find){throw 'replaceText.find cannot be empty.'}
            if($type -eq 'writeFile' -and (Get-JsonValue $Action 'overwrite' $false) -isnot [bool]){throw 'overwrite must be true or false.'}
        }
        {$_ -in @('removeFile','createDirectory')} {Assert-JsonLocalPath (Get-JsonValue $Action 'path' '') $type}
        {$_ -in @('setRegistry','removeRegistryValue')} {
            if((Get-JsonValue $Action 'path' '') -notmatch '^HK(?:LM|CU):\\[^\x00-\x1f*?]+$' -or (Get-JsonValue $Action 'name' '') -notmatch '^[^\x00-\x1f\\*?]{1,150}$'){throw 'Registry action needs a specific HKLM/HKCU key and named value.'}
            if($type -eq 'setRegistry'){
                $kind=Get-JsonValue $Action 'valueType' 'String';$value=Get-JsonValue $Action 'value'
                if($kind -notin @('String','ExpandString','DWord','QWord','MultiString')){throw 'Unsupported registry valueType.'}
                if(($kind -in @('String','ExpandString') -and $value -isnot [string]) -or ($kind -in @('DWord','QWord') -and $value -isnot [int] -and $value -isnot [long]) -or ($kind -eq 'MultiString' -and ($value -isnot [array] -or @($value|Where-Object {$_ -isnot [string]}).Count))){throw 'Registry value does not match valueType.'}
            }
        }
        'service' {
            if((Get-JsonValue $Action 'name' '') -notmatch '^[A-Za-z0-9_.$ -]{1,100}$' -or (Get-JsonValue $Action 'operation' '') -notin @('Start','Stop','Restart','Configure')){throw 'Service needs an exact name and operation.'}
            $startup=Get-JsonValue $Action 'startupType' '';if($startup -and $startup -notin @('Automatic','Manual','Disabled')){throw 'Invalid service startupType.'}
            if($Action.operation -eq 'Configure' -and -not $startup){throw 'Configure service requires startupType.'}
        }
    }
}
function Assert-JsonWorkflow($Config){
    $allowed=@('schemaVersion','app','deployMode','closeProcesses','successExitCodes','rebootExitCodes','prerequisites','requirements','install','uninstall','repair','detection','beforeInstall','afterInstall','beforeUninstall','afterUninstall','beforeRepair','afterRepair')
    Assert-JsonFields $Config $allowed 'root'
    # Reuse the version-1 metadata/process validation, without executing anything.
    $metadata=[pscustomobject]@{};foreach($name in @('app','closeProcesses','successExitCodes','rebootExitCodes','deployMode')){if($Config.PSObject.Properties[$name]){$metadata|Add-Member $name $Config.$name}}
    $metadata|Add-Member schemaVersion 1
    $metadata|Add-Member install ([pscustomobject]@{type='msi';file='validation.msi';arguments=''})
    $metadata|Add-Member uninstall ([pscustomobject]@{type='msi';file='validation.msi';arguments=''})
    # Validate metadata through a common in-memory validator below.
    Assert-JsonMetadata $metadata
    foreach($name in @('install','uninstall','repair')){
        $steps=Get-JsonValue $Config $name @();Assert-JsonList $steps $name
        if($name -ne 'repair' -and -not $steps.Count){throw "$name requires at least one step."}
        foreach($step in $steps){Assert-JsonStep $step $name ($name.Substring(0,1).ToUpper()+$name.Substring(1))}
    }
    $dependencies=Get-JsonValue $Config 'prerequisites' @();Assert-JsonList $dependencies 'prerequisites' 20
    foreach($step in $dependencies){Assert-JsonStep $step 'prerequisite' 'Install';if(-not (Get-JsonValue $step 'detect')){throw 'Every prerequisite needs a detect rule to skip installed dependencies and confirm success.'}}
    foreach($name in @('requirements','detection')){$rules=Get-JsonValue $Config $name @();Assert-JsonList $rules $name 20;foreach($rule in $rules){Assert-JsonRule $rule $name}}
    foreach($name in @('beforeInstall','afterInstall','beforeUninstall','afterUninstall','beforeRepair','afterRepair')){$actions=Get-JsonValue $Config $name @();Assert-JsonList $actions $name;foreach($action in $actions){Assert-JsonMutation $action $name}}
    return $Config
}
function Assert-JsonMetadata($Config){
    Assert-JsonFields $Config.app @('name','publisher','version','architecture','context') 'app'
    foreach($field in @('name','publisher','version')){$value=Get-JsonValue $Config.app $field '';if($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value) -or $value.Length -gt 150 -or $value -match '[\x00-\x1f]'){throw "Invalid app.$field."}}
    if($Config.app.version -notmatch '^\d+(?:\.\d+){0,3}$'){throw 'app.version must be numeric.'}
    if((Get-JsonValue $Config.app 'architecture' 'x64') -notin @('x64','x86','arm64') -or (Get-JsonValue $Config.app 'context' 'system') -notin @('system','user')){throw 'Invalid app architecture/context.'}
    if((Get-JsonValue $Config 'deployMode' 'Silent') -notin @('Auto','Interactive','NonInteractive','Silent')){throw 'Invalid deployMode.'}
    $processes=Get-JsonValue $Config 'closeProcesses' @();Assert-JsonList $processes 'closeProcesses' 30
    foreach($name in $processes){if($name -isnot [string] -or $name -notmatch '^[A-Za-z0-9_+ .-]{1,100}$' -or $name.EndsWith('.exe')){throw 'Use process names without .exe.'}}
    if(@($processes|Sort-Object -Unique).Count -ne $processes.Count){throw 'Duplicate process names.'}
    Assert-JsonExitCodes $Config 'successExitCodes';Assert-JsonExitCodes $Config 'rebootExitCodes'
}
function Expand-JsonLocalPath([string]$Value){
    Assert-JsonLocalPath $Value 'target'
    $path=[Environment]::ExpandEnvironmentVariables($Value)
    if($path.Contains('%') -or $path -notmatch '^[A-Za-z]:\\'){throw 'Unresolved environment variable or nonlocal path.'}
    $full=[IO.Path]::GetFullPath($path)
    if($full.IndexOf(':',2) -ge 0){throw 'Alternate data stream paths are not supported.'}
    return $full
}
function Resolve-JsonPackageFile([string]$Root,[string]$Relative){
    Assert-JsonLocalPath $Relative 'package file' -PackageRelative
    $base=[IO.Path]::GetFullPath((Join-Path $Root 'Files')).TrimEnd('\')+'\'
    $path=[IO.Path]::GetFullPath((Join-Path $base $Relative))
    if(-not $path.StartsWith($base,[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $path -PathType Leaf)){throw "Required package file missing: $Relative"}
    Assert-JsonNoReparse $path
    return $path
}
function Assert-JsonNoReparse([string]$Path){
    $current=$Path
    while($current){
        if(Test-Path -LiteralPath $current){if((Get-Item -LiteralPath $current -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reparse points are not allowed for workflow file operations.'}}
        $parent=[IO.Path]::GetDirectoryName($current.TrimEnd('\'));if($parent -eq $current){break};$current=$parent
    }
}
function Assert-JsonMutationTarget([string]$Path){
    $full=Expand-JsonLocalPath $Path
    $blocked=@([IO.Path]::GetPathRoot($full),$env:SystemRoot,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramData,$env:USERPROFILE)
    foreach($root in $blocked){if($root -and $full.TrimEnd('\') -ieq $root.TrimEnd('\')){throw 'Workflow file actions require a specific child target, not a system or profile root.'}}
    Assert-JsonNoReparse $full
    return $full
}
function Convert-JsonVersion([string]$Value){
    if($Value -notmatch '^\s*(\d+(?:\.\d+){0,3})(?:\s|$)'){return $null}
    $parts=$Matches[1].Split('.');while($parts.Count -lt 4){$parts+='0'}
    try{return [Version]($parts -join '.')}catch{return $null}
}
function Test-JsonRule($Rule,[string]$Context='system'){
    $found=$false;$value=$null
    switch($Rule.type){
        'file' {
            $path=Expand-JsonLocalPath $Rule.path;$found=Test-Path -LiteralPath $path -PathType Leaf
            if($found -and (Get-JsonValue $Rule 'minVersion' '')){
                $info=(Get-Item -LiteralPath $path).VersionInfo;$value=$info.ProductVersion
                if($null -eq (Convert-JsonVersion $value)){$value=$info.FileVersion}
                if($null -eq (Convert-JsonVersion $value)){$value=@($info.FileMajorPart,$info.FileMinorPart,$info.FileBuildPart,$info.FilePrivatePart) -join '.'}
            }
        }
        'registry' {
            $found=Test-Path -LiteralPath $Rule.path
            $name=Get-JsonValue $Rule 'valueName' ''
            if($found -and $name){$entry=Get-ItemProperty -LiteralPath $Rule.path -ErrorAction Stop;$property=$entry.PSObject.Properties[$name];$found=$null -ne $property;if($found){$value=$property.Value}}
        }
        'msi' {
            $roots=if($Context -eq 'user'){@('HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')}else{@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')}
            $entries=@(foreach($root in $roots){$path=Join-Path $root $Rule.productCode;if(Test-Path -LiteralPath $path){Get-ItemProperty -LiteralPath $path -ErrorAction Stop}})
            $found=$entries.Count -eq 1
            if($found){$value=Get-JsonValue $entries[0] 'DisplayVersion' ''}
        }
    }
    if($found -and (Get-JsonValue $Rule 'minVersion' '')){$installed=Convert-JsonVersion ([string]$value);$found=$null -ne $installed -and $installed -ge (Convert-JsonVersion $Rule.minVersion)}
    if($found -and $Rule.PSObject.Properties['equals']){$found=([string]$value -ceq [string]$Rule.equals)}
    if(Get-JsonValue $Rule 'negate' $false){return -not $found}
    return [bool]$found
}
function Resolve-JsonWorkflowStep($Config,$Step,[string]$DeploymentType,[string]$Root){
    $legacy=[pscustomobject]@{};$legacy|Add-Member ($DeploymentType.ToLowerInvariant()) $Step
    foreach($field in @('successExitCodes','rebootExitCodes')){
        $default=@(0);if($field -eq 'rebootExitCodes'){$default=@(1641,3010)}
        $legacy|Add-Member $field (Get-JsonValue $Step $field (Get-JsonValue $Config $field $default))
    }
    $plan=Resolve-JsonAction $legacy $DeploymentType $Root
    if($Step.type -eq 'msp'){$plan.Command='Start-ADTMsiProcess';$plan.Parameters.Action='Patch'}
    $transforms=Get-JsonValue $Step 'transforms' @()
    if($transforms.Count){$plan.Parameters.Transforms=@(foreach($file in $transforms){Resolve-JsonPackageFile $Root $file})}
    if($plan.Parameters.ContainsKey('FilePath')){Assert-JsonNoReparse $plan.Parameters.FilePath}
    $plan['when']=Get-JsonValue $Step 'when';$plan['detect']=Get-JsonValue $Step 'detect'
    $plan['sha256']=Get-JsonValue $Step 'sha256' ''
    return $plan
}
function Resolve-JsonMutation($Action,[string]$Root){
    $plan=@{type=$Action.type;when=(Get-JsonValue $Action 'when');data=$Action}
    switch($Action.type){
        'copyFile' {$plan.source=Resolve-JsonPackageFile $Root $Action.source;$plan.destination=Assert-JsonMutationTarget $Action.destination}
        {$_ -in @('removeFile','createDirectory','writeFile','replaceText')} {$plan.path=Assert-JsonMutationTarget $Action.path}
    }
    return $plan
}
function Get-JsonWorkflowPlan($Config,[string]$DeploymentType,[string]$Root){
    $context=Get-JsonValue $Config.app 'context' 'system'
    $steps=Get-JsonValue $Config ($DeploymentType.ToLowerInvariant()) @()
    if(-not $steps.Count){throw "$DeploymentType is not configured."}
    $dependencies=if($DeploymentType -eq 'Install'){Get-JsonValue $Config 'prerequisites' @()}else{@()}
    return @{
        DeploymentType=$DeploymentType;DeployMode=(Get-JsonValue $Config 'deployMode' 'Silent');Context=$context
        prerequisites=@(foreach($step in $dependencies){Resolve-JsonWorkflowStep $Config $step 'Install' $Root})
        before=@(foreach($action in (Get-JsonValue $Config ('before'+$DeploymentType) @())){Resolve-JsonMutation $action $Root})
        steps=@(foreach($step in $steps){Resolve-JsonWorkflowStep $Config $step $DeploymentType $Root})
        after=@(foreach($action in (Get-JsonValue $Config ('after'+$DeploymentType) @())){Resolve-JsonMutation $action $Root})
        requirements=(Get-JsonValue $Config 'requirements' @());detection=$(if($DeploymentType -eq 'Uninstall'){@()}else{Get-JsonValue $Config 'detection' @()})
    }
}
function Write-JsonWorkflowLog([string]$Message){Write-ADTLogEntry -Message $Message -Source 'JSON workflow' | Out-Null}
function Invoke-JsonMutation($Plan,[string]$Context){
    if($Plan.when -and -not (Test-JsonRule $Plan.when $Context)){Write-JsonWorkflowLog ('Skipped action: '+$Plan.type);return}
    $data=$Plan.data
    switch($Plan.type){
        'copyFile' {
            Assert-JsonNoReparse $Plan.source
            $destination=Assert-JsonMutationTarget $Plan.destination
            if(Test-Path -LiteralPath $destination -PathType Container){throw 'copyFile destination must name a file, not a directory.'}
            if((Test-Path -LiteralPath $destination) -and -not (Get-JsonValue $data 'overwrite' $false)){throw 'copyFile target exists; enable overwrite explicitly.'}
            Copy-Item -LiteralPath $Plan.source -Destination $destination -Force:(Get-JsonValue $data 'overwrite' $false) -ErrorAction Stop
        }
        'removeFile' {$path=Assert-JsonMutationTarget $Plan.path;if(Test-Path -LiteralPath $path){if(-not (Test-Path -LiteralPath $path -PathType Leaf)){throw 'removeFile only removes one file; recursive deletion is unsupported.'};Remove-Item -LiteralPath $path -Force -ErrorAction Stop}}
        {$_ -in @('writeFile','replaceText')} {
            $path=Assert-JsonMutationTarget $Plan.path
            if(Test-Path -LiteralPath $path -PathType Container){throw 'Text actions require a file target.'}
            $encoding=switch(Get-JsonValue $data 'encoding' 'UTF8'){'UTF8'{[Text.UTF8Encoding]::new($false)};'ASCII'{[Text.Encoding]::ASCII};'Unicode'{[Text.Encoding]::Unicode}}
            if($Plan.type -eq 'writeFile'){
                if((Test-Path -LiteralPath $path) -and -not (Get-JsonValue $data 'overwrite' $false)){throw 'writeFile target exists; enable overwrite explicitly.'}
                [IO.File]::WriteAllText($path,$data.content,$encoding)
            }else{
                if(-not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -gt 1048576){throw 'replaceText requires an existing text file of at most 1 MB.'}
                $content=[IO.File]::ReadAllText($path,$encoding)
                if(-not $content.Contains($data.find)){throw 'replaceText expected text was not found; file was not modified.'}
                [IO.File]::WriteAllText($path,$content.Replace($data.find,$data.replace),$encoding)
            }
        }
        'createDirectory' {$path=Assert-JsonMutationTarget $Plan.path;$null=New-Item -ItemType Directory -Path $path -Force -ErrorAction Stop}
        'setRegistry' {if(-not (Test-Path -LiteralPath $data.path)){$null=New-Item -Path $data.path -Force -ErrorAction Stop};$null=New-ItemProperty -LiteralPath $data.path -Name $data.name -Value $data.value -PropertyType (Get-JsonValue $data 'valueType' 'String') -Force -ErrorAction Stop}
        'removeRegistryValue' {if(Test-Path -LiteralPath $data.path){$entry=Get-ItemProperty -LiteralPath $data.path -ErrorAction Stop;if($entry.PSObject.Properties[$data.name]){Remove-ItemProperty -LiteralPath $data.path -Name $data.name -ErrorAction Stop}}}
        'service' {
            $null=Get-Service -Name $data.name -ErrorAction Stop
            $startup=Get-JsonValue $data 'startupType' '';if($startup){Set-Service -Name $data.name -StartupType $startup -ErrorAction Stop}
            switch($data.operation){'Start'{Start-Service -Name $data.name -ErrorAction Stop};'Stop'{Stop-Service -Name $data.name -ErrorAction Stop};'Restart'{Restart-Service -Name $data.name -ErrorAction Stop}}
        }
        default {throw 'Unsupported mutation action.'}
    }
    Write-JsonWorkflowLog ('Completed action: '+$Plan.type)
}
function Invoke-JsonWorkflowPlan($Plan){
    $context=$Plan.Context;$exitCode=0
    foreach($rule in $Plan.requirements){if(-not (Test-JsonRule $rule $context)){throw 'A required precondition is not satisfied. No workflow actions have run.'}}
    foreach($step in $Plan.prerequisites){
        if(Test-JsonRule $step.detect $context){Write-JsonWorkflowLog 'Prerequisite already detected; skipped.';continue}
        if($step.when -and -not (Test-JsonRule $step.when $context)){throw 'Missing prerequisite cannot run because its when condition is false.'}
        $code=Invoke-JsonCheckedStep $step $context
        if($code -eq 1641){return 1641};if($code -eq 3010){$exitCode=3010}
    }
    foreach($action in $Plan.before){Invoke-JsonMutation $action $context}
    foreach($step in $Plan.steps){
        if($step.when -and -not (Test-JsonRule $step.when $context)){Write-JsonWorkflowLog 'Component skipped because its condition is false.';continue}
        $code=Invoke-JsonCheckedStep $step $context
        if($code -eq 1641){return 1641};if($code -eq 3010){$exitCode=3010}
    }
    foreach($action in $Plan.after){Invoke-JsonMutation $action $context}
    foreach($rule in $Plan.detection){if(-not (Test-JsonRule $rule $context)){throw 'Post-deployment detection failed.'}}
    return $exitCode
}
function Invoke-JsonCheckedStep($Step,[string]$Context){
    # Recheck integrity immediately before execution, after any earlier actions.
    if($Step.Parameters.ContainsKey('FilePath')){
        $file=$Step.Parameters.FilePath
        if(-not (Test-Path -LiteralPath $file -PathType Leaf)){throw 'Component file is no longer available.'}
        Assert-JsonNoReparse $file
        if($Step.sha256 -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ine $Step.sha256){throw 'Component hash changed after preflight.'}
    }
    $result=Invoke-JsonAction $Step
    $code=if($null -ne $result -and $result.PSObject.Properties['ExitCode']){[int]$result.ExitCode}else{throw 'PSADT did not return a deployment result.'}
    if($code -notin $Step.Parameters.SuccessExitCodes -and $code -notin $Step.Parameters.RebootExitCodes){throw "Component failed with exit code $code. Remaining steps were stopped."}
    Write-JsonWorkflowLog ('Component finished with exit code '+$code)
    if($code -ne 1641 -and $Step.detect -and -not (Test-JsonRule $Step.detect $Context)){throw 'Component or prerequisite detection failed after installation.'}
    return $code
}
