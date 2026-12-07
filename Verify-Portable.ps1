$ErrorActionPreference='Stop'
try{
    . (Join-Path $PSScriptRoot 'lib\Delivery.ps1')
    Assert-UpdateDelivery $PSScriptRoot
    Write-Output 'Intune App Automation 1.7: runtime inventory verified. No Intune or installer operation performed.'
    exit 0
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;exit 1}
