# Declarative Intune customisation. No installer is executed by this module.
function Convert-AFDependencyReferences($Dependencies,[string]$OwnerId=''){
    $items=@($Dependencies);if($items.Count -gt 20){throw 'Maximum twenty direct dependencies.'}
    $seen=@{};$result=[Collections.Generic.List[object]]::new()
    foreach($dependency in $items){
        $id=[string](Get-AppForgeProperty $dependency 'id' '')
        $localId=[string](Get-AppForgeProperty $dependency 'appId' '')
        $auto=Get-AppForgeProperty $dependency 'autoInstall' $true
        if($auto -isnot [bool] -or [bool]$id -eq [bool]$localId){throw 'Each dependency needs either a configured application appId or a fixed Intune id, and a boolean autoInstall.'}
        if($localId){
            if($localId -notmatch '^[A-Za-z0-9_-]{1,80}$' -or $localId -ieq $OwnerId){throw 'A tracked dependency needs another valid local application ID.'}
            $key='app:'+ $localId.ToLowerInvariant();$item=[pscustomobject]@{appId=$localId;autoInstall=$auto}
        }else{
            if($id -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw 'A fixed dependency needs a valid Intune Win32 app GUID.'}
            $key='intune:'+ $id.ToLowerInvariant();$item=[pscustomobject]@{id=$id.ToLowerInvariant();autoInstall=$auto}
        }
        if($seen.ContainsKey($key)){throw 'Select each dependency only once.'}
        $seen[$key]=$true;$result.Add($item)
    }
    return ,@($result.ToArray())
}
function Get-AFAppOptions($App){
    $architecture=[string](Get-AppForgeProperty $App 'architecture' 'x64')
    if($architecture -notin @('x86','x64','arm64')){throw 'Architecture must be x86, x64 or arm64.'}
    $os=[string](Get-AppForgeProperty $App 'minimumOS' 'v10_21H1')
    if($os -notin @('v10_1809','v10_1903','v10_1909','v10_2004','v10_20H2','v10_21H1','v10_21H2','v10_22H2','v11_21H2','v11_22H2','v11_23H2','v11_24H2')){throw 'Select a supported minimum Windows release.'}
    $result=Convert-AFDependencyReferences (Get-AppForgeProperty $App 'dependencies' @()) ([string](Get-AppForgeProperty $App 'id' ''))
    foreach($dependency in $result){if((Get-AppForgeProperty $dependency 'id' '') -and $dependency.id -ieq (Get-AppForgeProperty $App 'supersededAppId' '')){throw 'A superseded app cannot also be a dependency.'}}
    $icon=[string](Get-AppForgeProperty $App 'iconPath' '')
    $image=$null
    if($icon){
        $icon=Assert-AppForgePlainPath $icon
        if(-not [IO.File]::Exists($icon) -or [IO.Path]::GetExtension($icon) -notin @('.png','.jpg','.jpeg') -or (Get-Item -LiteralPath $icon).Length -gt 1048576){throw 'App icon must be an existing PNG/JPEG smaller than 1 MB.'}
        Add-Type -AssemblyName System.Drawing
        $bitmap=[Drawing.Image]::FromFile($icon)
        try{if($bitmap.Width -gt 2048 -or $bitmap.Height -gt 2048){throw 'App icon exceeds 2048 pixels.'}}finally{$bitmap.Dispose()}
        $image=@{'@odata.type'='#microsoft.graph.mimeContent';type=$(if([IO.Path]::GetExtension($icon) -eq '.png'){'image/png'}else{'image/jpeg'});value=[Convert]::ToBase64String([IO.File]::ReadAllBytes($icon))}
    }
    $cleanup=Get-AppForgeProperty $App 'cleanup' $null
    if($cleanup){
        $enabled=Get-AppForgeProperty $cleanup 'enabled' $false
        $keep=Get-AppForgeProperty $cleanup 'keepVersions' 3;$age=Get-AppForgeProperty $cleanup 'minimumAgeDays' 30
        if($enabled -isnot [bool] -or $keep -isnot [int] -or $age -isnot [int] -or $keep -lt 2 -or $keep -gt 100 -or $age -lt 1 -or $age -gt 3650){throw 'Cleanup needs a boolean enabled, 2-100 retained versions and 1-3650 minimum age days.'}
    }
    $retention=Get-AppForgeProperty $App 'intuneRetention' $null
    if($retention){
        $enabled=Get-AppForgeProperty $retention 'enabled' $false
        $keep=Get-AppForgeProperty $retention 'keepVersions' 3
        if($enabled -isnot [bool] -or $keep -isnot [int] -or $keep -lt 1 -or $keep -gt 100){throw 'Intune retention needs a boolean enabled and 1-100 retained versions.'}
    }
    $updateOnly=Get-AppForgeProperty $App 'updateOnly' $false
    if($updateOnly -isnot [bool]){throw 'updateOnly must be true or false.'}
    $running=@(Get-AppForgeProperty $App 'deferIfRunning' @()|ForEach-Object {$_}|Where-Object {$_})
    if($running.Count -gt 10 -or @($running|Where-Object {[string]$_ -notmatch '^[A-Za-z0-9][A-Za-z0-9 ._+-]{0,63}\.exe$'}).Count){throw 'Processes to wait for must be up to ten executable names such as chrome.exe.'}
    return @{architecture=$architecture;minimumOS=$os;dependencies=$result;icon=$image;updateOnly=$updateOnly;userExperience=(Get-AFUserExperience $App);deferIfRunning=@($running|ForEach-Object {([string]$_).ToLowerInvariant()}|Sort-Object -Unique)}
}
function Test-AFDependencyGraph($App,$Dependencies=$null){
    if($null -eq $Dependencies){$Dependencies=Resolve-AFIntuneDependencies $App}
    $queue=[Collections.Generic.Queue[string]]::new();foreach($item in $Dependencies){$queue.Enqueue($item.id)}
    $seen=@{};$edges=@{}
    while($queue.Count){
        $id=$queue.Dequeue();if($seen.ContainsKey($id)){continue};$seen[$id]=$true
        if($seen.Count -gt 100){throw 'Dependency graph exceeds 100 apps.'}
        $remote=Invoke-AppForgeGraph GET ('/beta/deviceAppManagement/mobileApps/'+$id)
        if($remote.id -ine $id -or (Get-AppForgeProperty $remote '@odata.type' '') -ne '#microsoft.graph.win32LobApp' -or (Get-AppForgeProperty $remote 'publishingState' '') -ne 'published'){throw 'Dependency is not a published Intune Win32 app.'}
        if((Get-AppForgeProperty $remote.installExperience 'runAsAccount' 'system') -ne (Get-AFRunAsAccount $App)){throw 'Dependency installation context differs from the application.'}
        $relations=Get-AFGraphCollection ('/beta/deviceAppManagement/mobileApps/'+$id+'/relationships')
        $children=@($relations|Where-Object {(Get-AppForgeProperty $_ '@odata.type' '') -eq '#microsoft.graph.mobileAppDependency' -and $_.targetType -eq 'child'})
        $edges[$id]=@($children|ForEach-Object {$_.targetId.ToLowerInvariant()})
        foreach($child in $edges[$id]){
            if($child -notmatch '^[a-fA-F0-9-]{36}$' -or $child -ieq (Get-AppForgeProperty $App 'supersededAppId' '')){throw 'Invalid or circular dependency target.'}
            $queue.Enqueue($child)
        }
    }
    function Visit-AFDependency([string]$Id,$Edges,$Visiting,$Done){
        if($Visiting.ContainsKey($Id)){throw 'Circular Intune dependency graph.'};if($Done.ContainsKey($Id)){return}
        $Visiting[$Id]=$true;foreach($child in @($Edges[$Id])){Visit-AFDependency $child $Edges $Visiting $Done};$null=$Visiting.Remove($Id);$Done[$Id]=$true
    }
    $visiting=@{};$done=@{};foreach($id in $edges.Keys){Visit-AFDependency $id $edges $visiting $done}
}
function Set-AFIntuneDependencies([string]$AppId,$Dependencies){
    if(-not @($Dependencies).Count){return}
    $base='/beta/deviceAppManagement/mobileApps/'+$AppId
    $existing=Get-AFGraphCollection ($base+'/relationships')
    $other=@($existing|Where-Object {(Get-AppForgeProperty $_ '@odata.type' '') -ne '#microsoft.graph.mobileAppDependency'})
    $wanted=@(foreach($item in $Dependencies){@{'@odata.type'='#microsoft.graph.mobileAppDependency';targetId=$item.id;targetType='child';dependencyType=$(if($item.autoInstall){'autoInstall'}else{'detect'})}})
    $actual=@($existing|Where-Object {(Get-AppForgeProperty $_ '@odata.type' '') -eq '#microsoft.graph.mobileAppDependency'})
    if($actual.Count){if(Test-AFDependencyRelationships $actual $Dependencies){return};throw 'Unexpected dependencies exist. Nothing overwritten.'}
    $null=Invoke-AppForgeGraph POST ($base+'/updateRelationships') @{relationships=@($other)+$wanted}
    if(-not (Test-AFDependencyRelationships (Get-AFGraphCollection ($base+'/relationships')) $Dependencies)){throw 'Dependencies not confirmed; no assignments requested.'}
}
function Test-AFDependencyRelationships($Relationships,$Dependencies){
    $actual=@($Relationships|Where-Object {(Get-AppForgeProperty $_ '@odata.type' '') -eq '#microsoft.graph.mobileAppDependency'})
    if($actual.Count -ne @($Dependencies).Count){return $false}
    foreach($item in $Dependencies){$type=if($item.autoInstall){'autoInstall'}else{'detect'};if(@($actual|Where-Object {$_.targetId -ieq $item.id -and $_.targetType -eq 'child' -and $_.dependencyType -eq $type}).Count -ne 1){return $false}}
    return $true
}
