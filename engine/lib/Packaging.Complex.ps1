# Safe assembly of multi-file packages. Installer files are never executed here.
function Assert-AFPackageRelativePath([string]$Path){
    $path=$Path.Replace('/','\')
    if(-not $path -or $path.Length -gt 180 -or [IO.Path]::IsPathRooted($path) -or $path -match '[^\x20-\x7e]|[:;&|<>^%"?*]'){throw 'Package paths must be plain ASCII relative file paths.'}
    foreach($part in $path.Split('\')){
        if(-not $part -or $part -in @('.','..') -or $part -match '[. ]$' -or $part -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)'){throw 'Unsafe or reserved package path.'}
    }
    return $path
}
function Convert-AFComplexPackaging($Options,$App){
    if(-not $Options){return $null}
    $mode=[string](Get-AppForgeProperty $Options 'mode' 'installer')
    if($mode -notin @('installer','zip','patch')){throw 'Package mode must be installer, zip or patch.'}
    if($App.usePsadt){throw 'Complex packaging uses the native wrapper. Disable PSADT for this profile.'}
    $setup=[string](Get-AppForgeProperty $Options 'setupPath' $App.installerName)
    $setup=Assert-AFPackageRelativePath $setup
    $extension=[IO.Path]::GetExtension($setup).ToLowerInvariant()
    if($mode -eq 'patch'){
        if($App.installerType -ne 'msi'){throw 'Standalone MSP packaging requires installer type MSI.'}
        if($extension -ne '.msp'){throw 'Patch mode requires an MSP setup path.'}
    }elseif($extension -ne ('.'+$App.installerType)){throw 'The setup path must match the configured MSI or EXE installer type.'}
    $files=Get-AppForgeProperty $Options 'files' @()
    if($files.Count -gt 100){throw 'Maximum 100 additional package files.'}
    $seen=@{};$normalizedFiles=@(foreach($file in $files){
        $destination=Assert-AFPackageRelativePath ([string](Get-AppForgeProperty $file 'destination' ''))
        if($seen.ContainsKey($destination)){throw 'Duplicate additional file destination.'};$seen[$destination]=$true
        $path=[string](Get-AppForgeProperty $file 'path' '')
        if(-not $path -or -not [IO.Path]::IsPathRooted($path)){throw 'Additional files need absolute local or SMB paths.'}
        $hash=[string](Get-AppForgeProperty $file 'sha256' '')
        if($hash -notmatch '^[a-fA-F0-9]{64}$'){throw 'Each additional file needs an approved SHA-256.'}
        @{path=$path;destination=$destination;sha256=$hash.ToLowerInvariant()}
    })
    $transforms=Get-AppForgeProperty $Options 'transforms' @();$patches=Get-AppForgeProperty $Options 'patches' @()
    if($transforms.Count -gt 20 -or $patches.Count -gt 20){throw 'Maximum 20 MST transforms and 20 MSP patches.'}
    foreach($path in $transforms){$null=Assert-AFPackageRelativePath ([string]$path);if([IO.Path]::GetExtension($path) -ine '.mst'){throw 'Transforms must be MST files.'}}
    foreach($path in $patches){$null=Assert-AFPackageRelativePath ([string]$path);if([IO.Path]::GetExtension($path) -ine '.msp'){throw 'Patches must be MSP files.'}}
    if(@(@($transforms)+@($patches)|Select-Object -Unique).Count -ne $transforms.Count+$patches.Count){throw 'A transform or patch is configured twice.'}
    if(($transforms.Count -or $patches.Count) -and ($App.installerType -ne 'msi' -or $mode -eq 'patch')){throw 'MST/PATCH properties apply to a base MSI installer.'}
    if($transforms.Count -and $App.installArgs -match '(?i)\bTRANSFORMS\s*='){throw 'Configure transforms in one place; remove TRANSFORMS from the install arguments.'}
    if($patches.Count -and $App.installArgs -match '(?i)\bPATCH\s*='){throw 'Configure patches in one place; remove PATCH from the install arguments.'}
    $target=[string](Get-AppForgeProperty $Options 'targetProductCode' '');$patchCode=[string](Get-AppForgeProperty $Options 'patchCode' '')
    if($mode -eq 'patch'){
        foreach($code in @($target,$patchCode)){if($code -notmatch '^\{[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\}$'){throw 'MSP mode requires exact target Product Code and Patch Code GUIDs.'}}
        if($transforms.Count -or $patches.Count){throw 'Standalone MSP mode cannot also apply MSI transforms or patches.'}
        if($App.detectionType -eq 'msi' -and $App.productCode -ine $target){throw 'Standalone MSP detection requires the exact target MSI Product Code.'}
    }
    return [pscustomobject]@{mode=$mode;setupPath=$setup;files=$normalizedFiles;transforms=@($transforms);patches=@($patches);targetProductCode=$target;patchCode=$patchCode}
}
function Expand-AFPackageZip([string]$Archive,[string]$Destination){
    Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
    $destination=Assert-AppForgePath $Destination
    $null=New-Item -ItemType Directory -Path $destination -Force
    $zip=[IO.Compression.ZipFile]::OpenRead($Archive);$seen=@{};$total=0L
    try{
        if($zip.Entries.Count -gt 2000){throw 'ZIP exceeds the 2000-entry limit.'}
        foreach($entry in $zip.Entries){
            $relative=$entry.FullName.TrimEnd('/','\')
            if(-not $relative){continue}
            $relative=Assert-AFPackageRelativePath $relative
            if($seen.ContainsKey($relative)){throw 'ZIP contains duplicate or case-colliding paths.'};$seen[$relative]=$true
            if(($entry.ExternalAttributes -band 1024) -or (($entry.ExternalAttributes -shr 16) -band 61440) -eq 40960){throw 'ZIP links and reparse points are rejected.'}
            $target=Assert-AppForgePath (Join-Path $destination $relative)
            if(-not $target.StartsWith($destination+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'ZIP path escaped the extraction directory.'}
            if($entry.FullName.EndsWith('/') -or $entry.FullName.EndsWith('\')){$null=New-Item -ItemType Directory -Path $target -Force;continue}
            $total+=$entry.Length
            if($entry.Length -gt 536870912 -or $total -gt 2147483648 -or ($entry.Length -gt 1048576 -and ($entry.CompressedLength -eq 0 -or $entry.Length / $entry.CompressedLength -gt 200))){throw 'ZIP expansion size or ratio exceeds the limit.'}
            $null=New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($target)) -Force
            $input=$entry.Open();$output=[IO.File]::Open($target,[IO.FileMode]::CreateNew);$written=0L
            try{
                $buffer=[byte[]]::new(65536)
                while(($count=$input.Read($buffer,0,$buffer.Length)) -gt 0){$written+=$count;if($written -gt $entry.Length){throw 'ZIP expanded beyond its declared size.'};$output.Write($buffer,0,$count)}
                if($written -ne $entry.Length){throw 'ZIP entry is truncated.'}
            }finally{$output.Dispose();$input.Dispose()}
        }
    }finally{$zip.Dispose()}
}
function Confirm-AFPackageArtifactHash([string]$Path,$Source,[string]$Mode){
    $file=Get-Item -LiteralPath $Path
    if($file.Length -lt 8 -or $file.Length -gt 536870912 -or $Source.sha256 -notmatch '^[a-fA-F0-9]{64}$'){throw 'Package artifact requires a trusted SHA-256 and a size below 512 MiB.'}
    $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    if($hash -ine $Source.sha256){throw 'Package artifact SHA-256 does not match its approved source.'}
    $stream=[IO.File]::OpenRead($Path);$magic=[byte[]]::new(8)
    try{$null=$stream.Read($magic,0,8)}finally{$stream.Dispose()}
    if($Mode -eq 'zip' -and ($magic[0] -ne 80 -or $magic[1] -ne 75)){throw 'Package artifact is not a ZIP archive.'}
    if($Mode -eq 'patch' -and [BitConverter]::ToString($magic) -ne 'D0-CF-11-E0-A1-B1-1A-E1'){throw 'Patch artifact is not an MSI-family compound file.'}
    return $hash
}
function Add-AFPackageFiles($App,[string]$Contents){
    $options=$App.packaging
    foreach($file in $options.files){
        $source=Assert-AFSourcePath $file.path
        if((Get-Item -LiteralPath $source).Length -gt 536870912 -or (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ine $file.sha256){throw 'Additional file size/hash rejected.'}
        $target=Assert-AppForgePath (Join-Path $Contents $file.destination)
        if(Test-Path -LiteralPath $target){throw 'An additional file would overwrite archive content.'}
        $null=New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($target)) -Force
        Copy-Item -LiteralPath $source -Destination $target
        if((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ine $file.sha256){throw 'Additional file changed while copying.'}
    }
    foreach($name in @($options.transforms)+@($options.patches)){
        $path=Assert-AppForgePath (Join-Path $Contents (Assert-AFPackageRelativePath $name))
        if(-not (Test-Path -LiteralPath $path -PathType Leaf)){throw ('Configured transform/patch is missing: '+$name)}
        if([IO.Path]::GetExtension($path) -ieq '.msp'){
            if(-not @($App.trustedPublishers).Count){throw 'Additional MSP patches require exact approved signer names.'}
            $null=Confirm-AFSignature $path $App.trustedPublishers
        }
    }
}
function New-AFComplexInstallCommand($App){
    $options=$App.packaging;$relative=Assert-AFPackageRelativePath $options.setupPath
    $command='"%~dp0Contents\'+$relative+'" '+$App.installArgs
    if($options.mode -eq 'patch'){$command='msiexec.exe /p "%~dp0Contents\'+$relative+'" '+$App.installArgs}
    elseif($App.installerType -eq 'msi'){
        $command='msiexec.exe /i "%~dp0Contents\'+$relative+'" '+$App.installArgs
        foreach($pair in @(@('transforms','TRANSFORMS'),@('patches','PATCH'))){
            $paths=Get-AppForgeProperty $options $pair[0] @()
            if($paths.Count){$command+=' '+$pair[1]+'="'+(@($paths|ForEach-Object {'%~dp0Contents\'+(Assert-AFPackageRelativePath $_)}) -join ';')+'"'}
        }
    }
    $running=Get-AppForgeProperty $App 'deferIfRunning' @()
    $checks=@($running|ForEach-Object {'tasklist /NH /FI "IMAGENAME eq '+$_+'" | find /I "'+$_+'" >nul && exit /b 1618'})
    $working=[IO.Path]::GetDirectoryName($relative)
    $changeDirectory='cd /d "%~dp0Contents\'+$working+'"'
    return (@('@echo off','setlocal DisableDelayedExpansion')+$checks+@($changeDirectory,$command,'exit /b %ERRORLEVEL%')) -join "`r`n"
}
function Get-AFMspIdentity([string]$Path){
    # Summary-information metadata only. No patch installation or custom action.
    $path=Assert-AppForgePlainPath $Path
    $installer=$null;$summary=$null
    try{
        $installer=New-Object -ComObject WindowsInstaller.Installer
        $summary=$installer.SummaryInformation([string]$path,0)
        $revision=[string]$summary.Property(9)
        $guid='\{[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\}'
        $code=[regex]::Match($revision,'^'+$guid).Value
        $targets=@([regex]::Matches([string]$summary.Property(7),$guid)|ForEach-Object {$_.Value})
        if(-not $code -or -not $targets.Count){throw 'MSP summary must identify its Patch Code and target Product Codes.'}
        return @{patchCode=$code;targetProductCodes=$targets}
    }finally{foreach($com in @($summary,$installer)){if($com -and [Runtime.InteropServices.Marshal]::IsComObject($com)){$null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($com)}}}
}
function New-AFMspDetectionScript([string]$ProductCode,[string[]]$PatchCodes,[string]$Context,[string]$MinimumProductVersion=''){
    $guid='^\{[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\}$'
    if($ProductCode -notmatch $guid -or -not $PatchCodes.Count -or @($PatchCodes|Where-Object {$_ -notmatch $guid}).Count -or $Context -notin @('system','user')){throw 'Patch detection requires exact MSI identities and installation context.'}
    if($MinimumProductVersion){$null=Convert-AppForgeVersion $MinimumProductVersion}
    $codes=(@($PatchCodes|ForEach-Object {Convert-AppForgeLiteral $_}) -join ',')
    $body=@'
# Detect the real Windows Installer product and patch state, including installations
# made before this tool was introduced. This script never installs a product.
$ErrorActionPreference='Stop'
$installer=$null
try {
    $installer=New-Object -ComObject WindowsInstaller.Installer
    $productCode=__PRODUCT__
    $minimumVersion=__VERSION__
    if($installer.ProductState($productCode) -ne 5){exit 1}
    if($minimumVersion -and [Version]$installer.ProductInfo($productCode,'VersionString') -lt [Version]$minimumVersion){exit 1}
    $contexts=__CONTEXTS__
    $sid=__SID__
    foreach($patch in @(__PATCHES__)) {
        $present=$false
        foreach($context in $contexts) {
            try {
                $state=[int]$installer.PatchInfoEx($patch,$productCode,$sid,$context,'State')
                if(($state -band 7) -ne 0){$present=$true;break}
            } catch { }
        }
        if(-not $present){exit 1}
    }
    Write-Output 'Installed product and required patches detected'
    exit 0
} catch {exit 1} finally {
    if($installer -and [Runtime.InteropServices.Marshal]::IsComObject($installer)){
        $null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($installer)
    }
}
'@
    return $body.Replace('__PRODUCT__',(Convert-AppForgeLiteral $ProductCode)).Replace('__VERSION__',(Convert-AppForgeLiteral $MinimumProductVersion)).Replace('__PATCHES__',$codes).Replace('__CONTEXTS__',$(if($Context -eq 'system'){'@(4)'}else{'@(1,2)'})).Replace('__SID__',$(if($Context -eq 'system'){'[Management.Automation.Language.NullString]::Value'}else{'[Security.Principal.WindowsIdentity]::GetCurrent().User.Value'}))
}
