# Narrow Microsoft 365 reporting connector. No Intune routes or automatic retries.
function Assert-UpdateMailContext($Document) {
    $connection=Get-UpdateReportProperty $Document 'connection' $null
    $tenant=[string](Get-UpdateReportProperty $connection 'tenantId' '')
    $client=[string](Get-UpdateReportProperty $connection 'clientId' '')
    $guid=[guid]::Empty
    if(-not [guid]::TryParseExact($tenant,'D',[ref]$guid) -or $guid -eq [guid]::Empty -or -not [guid]::TryParseExact($client,'D',[ref]$guid) -or $guid -eq [guid]::Empty){throw 'Email reporting requires the configured tenant and application GUIDs.'}
    $context=Get-MgContext
    if(-not $context -or $context.Environment -ne 'Global' -or $context.ContextScope -ne 'Process' -or $context.AuthType -ne 'AppOnly' -or $context.TenantId -ine $tenant -or $context.ClientId -ine $client){throw 'Email reporting requires the matching Microsoft 365 application identity.'}
    return $context
}
function Connect-UpdateMailContext($Document) {
    if(-not (Get-Command Get-MgContext -ErrorAction SilentlyContinue)){Import-AFGraphModule}
    $context=Get-MgContext
    if($context){$null=Assert-UpdateMailContext $Document;return}
    # Authentication only. This path never reads or changes an Intune application.
    $connection=Get-UpdateReportProperty $Document 'connection' $null
    $tenant=[string](Get-UpdateReportProperty $connection 'tenantId' '')
    $client=[string](Get-UpdateReportProperty $connection 'clientId' '')
    $guid=[guid]::Empty
    if(-not [guid]::TryParseExact($tenant,'D',[ref]$guid) -or $guid -eq [guid]::Empty -or -not [guid]::TryParseExact($client,'D',[ref]$guid) -or $guid -eq [guid]::Empty){throw 'Email reporting requires valid tenant and application GUIDs.'}
    if((Get-AFAuthenticationMethod $connection) -eq 'secret'){
        $credential=Get-AFClientSecretCredential $connection
        try{
            Connect-MgGraph -TenantId $tenant -ClientSecretCredential $credential -ContextScope Process -Environment Global -NoWelcome -ErrorAction Stop|Out-Null
            # The SDK refreshes lazily; existing disconnect owns SecureString disposal.
            $script:AFGraphSecretCredential=$credential;$credential=$null
        }finally{if($credential){$credential.Password.Dispose()}}
    }else{
        $certificate=Get-AFCertificate $connection
        Connect-MgGraph -TenantId $tenant -ClientId $client -Certificate $certificate -ContextScope Process -Environment Global -NoWelcome -ErrorAction Stop|Out-Null
    }
    $null=Assert-UpdateMailContext $Document
}
function Invoke-UpdateMailRequest([string]$Sender,$Payload,$Document) {
    if(-not (Test-UpdateReportAddress $Sender)){throw 'Email sender is invalid.'}
    $null=Assert-UpdateMailContext $Document
    Set-MgRequestContext -MaxRetry 0 -ClientTimeout 30|Out-Null
    $uri='https://graph.microsoft.com/v1.0/users/'+[uri]::EscapeDataString($Sender)+'/sendMail'
    return Invoke-MgGraphRequest -Method POST -Uri $uri -Body ($Payload|ConvertTo-Json -Depth 15 -Compress) -ContentType 'application/json' -OutputType HttpResponseMessage -SkipHttpErrorCheck -ErrorAction Stop
}
function Get-UpdateMailErrorStatus($Exception) {
    foreach($name in @('ResponseStatusCode','StatusCode')){
        $value=Get-UpdateReportProperty $Exception $name $null
        $number=0;if($null -ne $value -and [int]::TryParse([string]$value,[ref]$number)){return $number}
    }
    $response=Get-UpdateReportProperty $Exception 'Response' $null
    if($response){try{return [int]$response.StatusCode}catch{}}
    return 0
}
function Get-UpdateEmailHistory([string]$StateDirectory) {
    $folder=Join-Path $StateDirectory 'reporting\email'
    if(-not [IO.Directory]::Exists($folder)){return ,@()}
    return ,@(foreach($file in @(Get-ChildItem -LiteralPath $folder -File -Filter '*.json'|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 50)){
        try{
            if($file.Length -gt 65536){continue}
            $record=[IO.File]::ReadAllText($file.FullName)|ConvertFrom-Json
            if($record.state -eq 'Sending'){$record|Add-Member message 'Sending was not confirmed. Check the sender mailbox before retrying.' -Force}
            $record
        }catch{[pscustomobject]@{at=$file.LastWriteTimeUtc.ToString('o');runId='';state='Unreadable';message='Cannot read the local email journal.'}}
    })
}
function Send-UpdateEmailReport($Document,$Report,[string]$StateDirectory,[string]$Root) {
    $settings=Get-UpdateEmailSettings $Document -Validate
    $runId=Get-UpdateReportRunId $Report
    if(-not $settings.enabled){return [pscustomobject]@{runId=$runId;state='Disabled';message='Email reporting is disabled.'}}
    $run=ConvertTo-UpdateReportingRun $Report $Document
    $changes=@($run.rows|Where-Object {$_.needsAttention -or $_.status -notin @('Up to date','Source checked')})
    if(-not $changes.Count){return [pscustomobject]@{runId=$runId;state='Quiet';message='No changes or errors: no email sent.'}}
    $folder=Join-Path ([IO.Path]::GetFullPath($StateDirectory)) 'reporting\email'
    $null=New-Item -ItemType Directory -Path $folder -Force
    $path=Join-Path $folder ($runId+'.json');$lock=$null
    try{$lock=[IO.File]::Open($path+'.lock',[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}catch{return [pscustomobject]@{runId=$runId;state='In progress';message='Another worker owns this email report.'}}
    try{
        if([IO.File]::Exists($path)){
            try{return [IO.File]::ReadAllText($path)|ConvertFrom-Json}catch{return [pscustomobject]@{runId=$runId;state='Unknown';message='Existing email state cannot be read. Check the sender mailbox; no automatic resend.'}}
        }
        $record=[ordered]@{runId=$runId;at=[DateTime]::UtcNow.ToString('o');state='Sending';recipientCount=$settings.to.Count;message='Email request prepared; confirmation pending.'}
        Write-UpdateReportingJson $path $record
        $attempted=$false
        try{
            $history=Read-UpdateReportingHistory $StateDirectory $Document
            $history=@($history|Where-Object runId -NE $runId)+@($run)
            $summary=New-UpdateReportingSummary $history $Document $settings.summaryDays -CurrentRunId $runId
            $html=New-UpdateReportHtml $summary $Root -CurrentRun -ForEmail
            $published=@($run.rows|Where-Object status -EQ 'Published').Count
            $attention=@($run.rows|Where-Object needsAttention).Count
            $subject='Intune updates: '+$published+' published, '+$attention+' need attention'
            $recipients=@(foreach($address in $settings.to){@{emailAddress=@{address=$address}}})
            $message=@{subject=$subject;body=@{contentType='HTML';content=$html};toRecipients=$recipients}
            $logo=Get-UpdateReportLogo $Root -ForEmail
            if($logo){$message.attachments=@(@{'@odata.type'='#microsoft.graph.fileAttachment';name='IntuneAppAutomation.png';contentType='image/png';isInline=$true;contentId='iaa-logo';contentBytes=$logo.bytes})}
            $payload=@{message=$message;saveToSentItems=$true}
            Connect-UpdateMailContext $Document
            $attempted=$true
            $response=Invoke-UpdateMailRequest $settings.sender $payload $Document
            $status=0;try{$status=[int]$response.StatusCode}catch{}
            if($status -eq 202){$record.state='Accepted';$record.message='Microsoft 365 accepted the email request. Delivery is not independently confirmed.'}
            elseif($status -ge 400 -and $status -lt 500){$record.state='Rejected';$record.message='Microsoft 365 rejected the email request (HTTP '+$status+'). Check mailbox-scoped permissions and sender settings.'}
            else{$record.state='Unknown';$record.message='Email acceptance is uncertain'+$(if($status){' (HTTP '+$status+')'}else{''})+'. Check sent items before retrying; no automatic resend.'}
            if($response -is [IDisposable]){$response.Dispose()}
        }catch{
            $status=Get-UpdateMailErrorStatus $_.Exception
            $record.state=if($attempted -and ($status -lt 400 -or $status -ge 500)){'Unknown'}else{'Failed'}
            $record.message=if($record.state -eq 'Unknown'){'Email acceptance is uncertain. Check sent items before retrying; no automatic resend.'}elseif($attempted){'Microsoft 365 rejected the request. Check sender settings and mailbox-scoped permissions.'}else{'Email could not be prepared or authenticated. Check reporting settings, saved identity and network access.'}
        }
        $record.at=[DateTime]::UtcNow.ToString('o')
        Write-UpdateReportingJson $path $record
        return [pscustomobject]$record
    }finally{if($lock){$lock.Dispose()}}
}
function Get-UpdateEmailReportResult($Document,$Report,[string]$StateDirectory,[string]$Root) {
    # Notification failures are data. Never change the caller's update exit code.
    try{return Send-UpdateEmailReport $Document $Report $StateDirectory $Root}catch{
        return [pscustomobject]@{runId=(Get-UpdateReportRunId $Report);state='Failed';message=(ConvertTo-UpdateReportSafeText $_.Exception.Message $Document 220)}
    }
}
