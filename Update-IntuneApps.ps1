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
$reportRunId=[guid]::NewGuid().ToString('N');$reportStartedAt=[DateTime]::UtcNow.ToString('o');$reportLogPath=''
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
    . (Join-Path $PSScriptRoot 'lib\Reporting.ps1')
    . (Join-Path $PSScriptRoot 'lib\Reporting.Mail.ps1')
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
        if(@($results|Where-Object status -EQ 'Error').Count){$exitCode=2}
    }
}catch{$failure=$_.Exception.Message;Write-Error ('Intune update script: '+$failure) -ErrorAction Continue;Write-Warning ('Location: '+$_.ScriptStackTrace);$exitCode=1}
finally{
    if($loaded -and $runLock -and -not $SaveClientSecret){
        if(-not $report){$report=@{results=@();data=@()}}
        $report['runId']=$reportRunId;$report['startedAt']=$reportStartedAt
        $report['at']=[DateTime]::UtcNow.ToString('o');$report['completedAt']=$report['at']
        $report['mode']=$Mode;$report['sourceOnly']=[bool]$SourceOnly
        $report['exitCode']=$exitCode;$report['error']=$failure
        $reportLogPath=Join-Path $script:AppForgeRoot ('logs\run-'+$reportRunId+'.json')
        try{Write-AppForgeJSON $reportLogPath $report;Write-Output ('Report: '+$reportLogPath)}catch{Write-Warning 'The local run report could not be written.'}
    }
    if($document -and $report -and $Mode -in @('Check','Prepare','Publish','Reconcile') -and -not $SaveClientSecret){
        # Reporting is isolated from the update result and its exit code.
        try{$report['email']=Get-UpdateEmailReportResult $document $report $StateDirectory $PSScriptRoot}catch{
            $report['email']=@{state='Failed';message=(ConvertTo-UpdateReportSafeText $_.Exception.Message $document 220)}
            Write-Warning ('Email report not sent: '+$report['email'].message)
        }
        if($reportLogPath){try{Write-AppForgeJSON $reportLogPath $report}catch{Write-Warning 'The email status could not be added to the local run report.'}}
    }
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
