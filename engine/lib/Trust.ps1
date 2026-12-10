# Local policy, separate from imported application/catalogue data.
# The operator explicitly authorizes trust in official WinGet manifest hashes.
# The legacy wingetSigned/wingetSignedInstallers setting names are retained for compatibility.
function Get-AFTrustPolicy {
    $result=@{schemaVersion=1;wingetSignedInstallers=$false}
    if(-not (Get-Variable AppForgeRoot -Scope Script -ErrorAction SilentlyContinue)){return $result}
    $path=Assert-AppForgePath (Join-Path $script:AppForgeRoot 'trust-policy.json')
    if(-not [IO.File]::Exists($path)){return $result}
    if((Get-Item -LiteralPath $path).Length -gt 16384){throw 'Local trust policy exceeds 16 KB.'}
    $policy=[IO.File]::ReadAllText($path)|ConvertFrom-Json
    if($policy.schemaVersion -ne 1 -or $policy.wingetSignedInstallers -isnot [bool]){throw 'Invalid local trust policy.'}
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    if($policy.accountSid -cne $sid){throw 'Configure the trust policy under the Windows account running this engine.'}
    $result.wingetSignedInstallers=$policy.wingetSignedInstallers
    return $result
}
function Set-AFTrustPolicy([bool]$EnableWinGetSignedInstallers) {
    $path=Assert-AppForgePath (Join-Path $script:AppForgeRoot 'trust-policy.json')
    $policy=@{schemaVersion=1;wingetSignedInstallers=$EnableWinGetSignedInstallers;accountSid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;updatedAt=[DateTime]::UtcNow.ToString('o')}
    Write-AppForgeJSON $path $policy
    if(Get-Command Write-AFAudit -ErrorAction SilentlyContinue){Write-AFAudit 'local-trust-policy' 'winget' ('WinGet manifest hash policy enabled: '+$EnableWinGetSignedInstallers)}
    return Get-AFTrustPolicy
}
function Test-AFAppTrustConfigured($App) {
    $pins=Get-AppForgeProperty $App 'trustedPublishers' @()
    if(@($pins|Where-Object {$_}).Count){return $true}
    return ((Get-AppForgeProperty $App 'signaturePolicy' 'exactPublishers') -eq 'wingetSigned' -and $App.sourceType -eq 'winget' -and (Get-AppForgeProperty $App 'installerFamily' '') -in @('msi','wix','inno','nullsoft','burn','exe'))
}
function Assert-AFInstallerTrustPolicy($App,$Source) {
    # Exact signer pins always win, including for a WinGet profile.
    $pins=Get-AppForgeProperty $App 'trustedPublishers' @()
    if(@($pins|Where-Object {$_}).Count){return}
    if(-not (Test-AFAppTrustConfigured $App)){throw 'Configure exact approved signer names or a supported WinGet signature policy.'}
    if(-not (Get-AFTrustPolicy).wingetSignedInstallers){throw 'Enable the local WinGet manifest hash policy in Connection, or configure exact approved signers.'}
    if(Get-AppForgeProperty $Source 'isFallback' $false){throw 'An alternate source cannot inherit the WinGet signature policy. Configure exact signers.'}
    $authority=Get-AppForgeProperty $Source 'authority' $null
    $id=[string]$App.packageId
    $path='manifests/'+$id.Substring(0,1).ToLowerInvariant()+'/'+($id.Split('.') -join '/')
    $expected='https://raw.githubusercontent.com/microsoft/winget-pkgs/master/'+$path+'/'+$Source.version+'/'+$id+'.installer.yaml'
    if(-not $authority -or $authority.provider -cne 'winget' -or $authority.manifestUrl -cne $expected -or $authority.packageId -cne $id -or $authority.version -cne [string]$Source.version -or $authority.sha256 -ine [string]$Source.sha256 -or $authority.sha256 -notmatch '^[a-fA-F0-9]{64}$'){
        throw 'WinGet signature policy requires the independently resolved official manifest and its SHA-256.'
    }
    if($authority.family -cne [string]$App.installerFamily){throw 'Installer family changed. Review the profile before packaging.'}
}
function Confirm-AFPackageSignature([string]$Path,$App,$Source) {
    Assert-AFInstallerTrustPolicy $App $Source
    $pins=Get-AppForgeProperty $App 'trustedPublishers' @();$pins=@($pins|Where-Object {$_})
    if($pins.Count){return Confirm-AFSignature $Path $pins}
    # Hash and source-domain checks have already passed before this call.
    $signature=Get-AuthenticodeSignature -LiteralPath $Path
    # Restore the maintainer's WinGet behaviour: an unsigned installer may use
    # the verified official manifest SHA-256. A present but invalid signature
    # is still rejected, and exact signer pins were enforced above.
    if($signature.Status -eq 'NotSigned'){return @{status='NotSigned';publisher='';subject='';thumbprint='';policy='wingetHash';manifestUrl=$Source.authority.manifestUrl}}
    if($signature.Status -ne 'Valid' -or -not $signature.SignerCertificate){throw ('Authenticode signature rejected: '+$signature.Status)}
    $signer=$signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false)
    return @{status='Valid';publisher=$signer;subject=$signature.SignerCertificate.Subject;thumbprint=$signature.SignerCertificate.Thumbprint;policy='wingetSigned';manifestUrl=$Source.authority.manifestUrl}
}
