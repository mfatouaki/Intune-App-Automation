#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$ConfigPath='',
    [string]$StateDirectory='',
    [ValidateSet('Check','Prepare','Publish','Reconcile','Connection','Groups','Apps')][string]$Mode='Check',
    [switch]$SourceOnly,
    [switch]$SaveClientSecret,
    [string]$ResultPath=''
)
$ErrorActionPreference='Stop'
$exitCode=0;$runLock=$null;$loaded=$false;$report=$null;$failure='';$document=$null
try{
    . (Join-Path $PSScriptRoot 'lib\Delivery.ps1')
    Assert-UpdateDelivery $PSScriptRoot
    if(-not $ConfigPath){$ConfigPath=Join-Path $PSScriptRoot 'apps.json'}
    if(-not $StateDirectory){$StateDirectory=Join-Path $PSScriptRoot 'state'}
    $engine=Join-Path $PSScriptRoot 'engine'
    if(-not (Test-Path -LiteralPath (Join-Path $engine 'lib\Core.ps1'))){throw 'Engine files missing. Extract the entire script delivery folder.'}
    . (Join-Path $engine 'lib\Core.ps1')
    . (Join-Path $engine 'lib\Packaging.ps1')
    . (Join-Path $engine 'lib\Intune.ps1')
    . (Join-Path $engine 'lib\Catalogue.ps1')
    . (Join-Path $PSScriptRoot 'lib\Runner.ps1')
    $loaded=$true
    Initialize-AF $engine $StateDirectory
    $runLock=[IO.File]::Open((Join-Path $script:AppForgeRoot '.script-cycle.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    $document=Read-UpdateConfiguration $ConfigPath
    $apps=Set-UpdateEngineConfiguration $document -SkipConnectionValidation:$SourceOnly
    if($SourceOnly -and $Mode -ne 'Check'){throw 'SourceOnly is supported only with Check mode.'}
    if($SaveClientSecret){
        if((Get-AFAuthenticationMethod $document.connection) -ne 'secret'){throw 'Set authenticationMethod to secret first.'}
        $secret=Read-Host 'Client secret Value (stored encrypted for this Windows account)' -AsSecureString
        try{Set-AFClientSecret $document.connection $secret}finally{$secret.Dispose()}
        Write-Output 'Secret saved. No source or Intune operation performed.'
    }elseif($Mode -in @('Connection','Groups','Apps')){
        $report=Invoke-UpdateReadOperation $Mode
        Write-Output ('Read succeeded: '+$Mode+' / tenant '+$report.connection.tenantId)
    }elseif(-not $apps.Count){
        Write-Output 'No enabled applications. Edit apps.json and set enabled=true for the apps you want to manage.'
        $report=@{at=[DateTime]::UtcNow.ToString('o');mode=$Mode;results=@();data=@()}
    }
    else{
        Repair-AFInterruptedJobs
        if(-not $SourceOnly){$null=Connect-AFIntune}
        if($Mode -in @('Prepare','Publish')){$null=Initialize-AFLocalTools}
        $results=Invoke-SimpleUpdateCycle $document $Mode -SourceOnly:$SourceOnly
        $results|Format-Table app,status,intuneVersion,sourceVersion,detail -Wrap -AutoSize
        $report=[ordered]@{at=[DateTime]::UtcNow.ToString('o');mode=$Mode;sourceOnly=[bool]$SourceOnly;results=$results}
        $name='run-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,6)+'.json'
        Write-AppForgeJSON (Join-Path $script:AppForgeRoot ('logs\'+$name)) $report
        Write-Output ('Report: '+(Join-Path $script:AppForgeRoot ('logs\'+$name)))
        if(@($results|Where-Object status -EQ 'Error').Count){$exitCode=2}
    }
}catch{$failure=$_.Exception.Message;Write-Error ('Intune update script: '+$failure) -ErrorAction Continue;$exitCode=1}
finally{
    if($ResultPath -and $loaded){
        try{
            $resultTarget=Assert-AppForgePath ([IO.Path]::GetFullPath($ResultPath))
            if(-not $report){$report=@{at=[DateTime]::UtcNow.ToString('o');mode=$Mode;results=@();data=@()}}
            $report['exitCode']=$exitCode
            $report['error']=$failure
            Write-AppForgeJSON $resultTarget $report
        }catch{Write-Error ('Could not write operation result: '+$_.Exception.Message) -ErrorAction Continue;$exitCode=1}
    }
    if($document -and $Mode -in @('Check','Prepare','Publish','Reconcile') -and -not $SaveClientSecret){
        # A failed notification never changes the run result.
        try{Send-UpdateTeamsReport $document $report $failure}catch{Write-Warning ('Teams report not sent: '+$_.Exception.Message)}
    }
    if($loaded){Disconnect-AFIntune};if($runLock){$runLock.Dispose()}
}
exit $exitCode
