# Generate native Intune rules from the real installation identity, never a wrapper marker.
function New-AFNativeDetectionRule($App,[string]$Version,[string]$ResolvedMsiProductCode=''){
    $null=Convert-AppForgeVersion $Version
    if((Get-AppForgeProperty $App 'registryDisplayName' '') -or (Get-AppForgeProperty $App 'registeredIdentity' $null)){return $null}
    switch($App.detectionType){
        'file' {
            $path=[string]$App.detectionPath;$separator=$path.LastIndexOf('\')
            if($separator -lt 1){throw 'Detection requires a complete file path.'}
            return @{'@odata.type'='#microsoft.graph.win32LobAppFileSystemRule';ruleType='detection';path=$path.Substring(0,$separator);fileOrFolderName=$path.Substring($separator+1);check32BitOn64System=((Get-AppForgeProperty $App 'architecture' 'x64') -eq 'x86');operationType='version';operator='greaterThanOrEqual';comparisonValue=$Version}
        }
        'registry' {
            $path=$App.detectionPath.Replace('HKLM:\','HKEY_LOCAL_MACHINE\').Replace('HKCU:\','HKEY_CURRENT_USER\')
            return @{'@odata.type'='#microsoft.graph.win32LobAppRegistryRule';ruleType='detection';keyPath=$path;valueName=$App.detectionValue;check32BitOn64System=((Get-AppForgeProperty $App 'architecture' 'x64') -eq 'x86');operationType='version';operator='greaterThanOrEqual';comparisonValue=$Version}
        }
        'msi' {
            $code=if($App.productCode -ceq 'auto'){$ResolvedMsiProductCode}else{$App.productCode}
            if($code -notmatch '^\{[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\}$'){throw 'Native MSI detection needs the resolved installer Product Code.'}
            return @{'@odata.type'='#microsoft.graph.win32LobAppProductCodeRule';ruleType='detection';productCode=$code;productVersion=$Version;productVersionOperator='greaterThanOrEqual'}
        }
        default {return $null}
    }
}
