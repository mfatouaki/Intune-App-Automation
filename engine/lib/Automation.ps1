# Automation is explicit per application, bound to the exact configuration and
# application identity. First deployment is always manually authorized.
function Get-AFAutomationPolicy([string]$AppId,[switch]$RequireEnabled) {
    $rows = Get-AFRows "SELECT p.*,COALESCE(a.authentication_method,'certificate') AS authentication_method FROM automation_policies p LEFT JOIN automation_authentication a ON a.app_id=p.app_id WHERE p.app_id=@app" @{ app = $AppId }
    if (-not $rows.Count) { if ($RequireEnabled) { throw 'Automatic publication is not authorized for this application.' }; return $null }
    $policy = [PSCustomObject]$rows[0]
    if ($RequireEnabled) {
        $app = Get-AFApp $AppId; $connection = (Get-AFConfig).connection
        if ($policy.enabled -ne 1 -or $app.suspended -or -not $app.selected) { throw 'Automation disabled, app paused or app not selected.' }
        if ($policy.configuration_sha256 -ine (Get-AFAppHash $app)) { throw 'Configuration changed: explicitly reauthorize automation.' }
        if ($policy.authentication_method -ne (Get-AFAuthenticationMethod $connection) -or $policy.tenant_id -ine $connection.tenantId -or $policy.client_id -ine $connection.clientId -or ($policy.authentication_method -eq 'certificate' -and $policy.certificate_thumbprint -ine ([string]$connection.certificateThumbprint).Replace(' ',''))) { throw 'Service identity changed: reauthorize automation.' }
        if ($policy.authentication_method -eq 'secret') { $credential=Get-AFClientSecretCredential $connection; try { $null=Get-AFSecretExpiry $connection } finally { $credential.Password.Dispose() } }
        $baseline = Get-AFRows "SELECT id FROM publications WHERE release_id=@release AND tenant_id=@tenant AND phase='published-pilot'" @{ release = $policy.baseline_release_id; tenant = $policy.tenant_id }
        if ($baseline.Count -ne 1) { throw 'Initial Intune publication not confirmed.' }
        $uncertain = Get-AFRows "SELECT p.id FROM publications p JOIN releases r ON r.id=p.release_id WHERE r.app_id=@app AND p.tenant_id=@tenant AND p.phase<>'published-pilot'" @{ app=$AppId; tenant=$policy.tenant_id }
        if ($uncertain.Count) { throw 'Previous publication needs reconciliation: automation blocked.' }
    }
    return $policy
}
function Enable-AFAutomation([string]$AppId) {
    $lock = Enter-AFEngine
    try {
        $app = Get-AFApp $AppId
        if (-not $app.selected -or $app.suspended -or -not @((Get-AFAssignments $app)|Where-Object {-not $_.exclude}).Count) { throw 'Select the application and choose at least one included group before enabling automation.' }
        $context = Assert-AFGraphContext
        if ($context.AuthType -ne 'AppOnly') { throw 'Automation requires an App Registration, not a personal account.' }
        $connection = (Get-AFConfig).connection
        $method=Get-AFAuthenticationMethod $connection
        if ($method -eq 'certificate') { $null=Get-AFCertificate $connection }
        else { $credential=Get-AFClientSecretCredential $connection; try { $null=Get-AFSecretExpiry $connection } finally { $credential.Password.Dispose() } }
        $hash = Get-AFAppHash $app
        $prior = Get-AFRows "SELECT r.id,p.id AS publication_id FROM releases r JOIN publications p ON p.release_id=r.id WHERE r.app_id=@app AND p.tenant_id=@tenant AND p.phase='published-pilot' ORDER BY p.completed_at DESC LIMIT 1" @{ app = $AppId; tenant = $context.TenantId }
        if (-not $prior.Count) { throw 'Publish this configuration manually to Intune before automating future versions.' }
        $published=Get-AFRows 'SELECT * FROM publications WHERE id=@id' @{id=$prior[0]['publication_id']}
        $baseline=Get-AFRelease $prior[0]['id'] -Verify
        $publishedApp=@{runAsAccount=(Get-AFRunAsAccount $baseline.manifest.app);assignments=(Get-AFPublicationTargets ([PSCustomObject]$published[0]))}
        if((Get-AFDeploymentHash $publishedApp) -ine (Get-AFDeploymentHash $app)){throw 'Publish new assignments manually before authorizing their automation.'}
        $null = Get-AFRelease $prior[0]['id'] -Verify
        $id = [Guid]::NewGuid().ToString('N'); $at = [DateTime]::UtcNow.ToString('o')
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
            (New-AFDbOperation 'INSERT INTO automation_policies(id,app_id,enabled,configuration_sha256,tenant_id,client_id,certificate_thumbprint,baseline_release_id,authorized_by,authorized_at,changed_at) VALUES(@id,@app,1,@hash,@tenant,@client,@thumb,@baseline,@actor,@at,@at) ON CONFLICT(app_id) DO UPDATE SET id=excluded.id,enabled=1,configuration_sha256=excluded.configuration_sha256,tenant_id=excluded.tenant_id,client_id=excluded.client_id,certificate_thumbprint=excluded.certificate_thumbprint,baseline_release_id=excluded.baseline_release_id,authorized_by=excluded.authorized_by,authorized_at=excluded.authorized_at,changed_at=excluded.changed_at' @{ id = $id; app = $AppId; hash = $hash; tenant = $connection.tenantId; client = $connection.clientId; thumb = ([string]$connection.certificateThumbprint).Replace(' ',''); baseline = $prior[0]['id']; actor = Get-AFActor; at = $at }),
            (New-AFDbOperation 'INSERT INTO automation_authentication(app_id,authentication_method) VALUES(@app,@method) ON CONFLICT(app_id) DO UPDATE SET authentication_method=excluded.authentication_method' @{app=$AppId;method=$method}),
            (New-AFAuditOperation 'automation-enabled' $AppId ('Future versions authorized for the selected groups and exact configuration; authentication='+$method+'. No installation testing is certified.'))))
        return Get-AFAutomationPolicy $AppId
    } finally { $lock.Dispose() }
}
function Disable-AFAutomation([string]$AppId) {
    $lock = Enter-AFEngine
    try {
        $null = Invoke-AFDb 'UPDATE automation_policies SET enabled=0,changed_at=@at WHERE app_id=@app' @{ app = $AppId; at = [DateTime]::UtcNow.ToString('o') }
        Write-AFAudit 'automation-disabled' $AppId 'Existing Intune assignments are unchanged.'
    } finally { $lock.Dispose() }
}
function Authorize-AFAutomaticRelease([string]$ReleaseId) {
    $lock = Enter-AFEngine
    try {
        $release = Get-AFRelease $ReleaseId -Verify
        $policy = Get-AFAutomationPolicy $release.app_id -RequireEnabled
        $context = Assert-AFGraphContext
        if ($context.AuthType -ne 'AppOnly') { throw 'Automatic publication is not allowed under an interactive user account.' }
        if ((Get-AFAppHash (Get-AFApp $release.app_id)) -ine $policy.configuration_sha256) { throw 'Package or assignments are not covered by the authorized policy.' }
        if ((Get-AFRows 'SELECT id FROM publications WHERE release_id=@release' @{ release = $ReleaseId }).Count) { throw 'An attempt already exists: reconcile before retrying. No automatic retry.' }
        if ((Get-AFRows 'SELECT id FROM approvals WHERE release_id=@release AND revoked_at IS NOT NULL' @{ release = $ReleaseId }).Count) { throw 'Authorization revoked: manual action required.' }
        $prior = Get-AFRows "SELECT r.version FROM releases r JOIN publications p ON p.release_id=r.id WHERE r.app_id=@app AND p.tenant_id=@tenant AND p.phase='published-pilot'" @{ app = $release.app_id; tenant = $policy.tenant_id }
        foreach ($version in $prior) { if ((Convert-AppForgeVersion $release.version) -le (Convert-AppForgeVersion $version['version'])) { throw 'Automatic publication requires a strictly newer version.' } }
        $existing = Get-AFRows 'SELECT id FROM approvals WHERE release_id=@release AND revoked_at IS NULL AND metadata_sha256=@hash' @{ release = $ReleaseId; hash = $release.metadata_sha256 }
        if ($existing.Count) { return $policy.id }
        [AppForgeGui.Sqlite]::Batch($script:AFDatabase,@(
            (New-AFDbOperation 'INSERT INTO approvals(id,release_id,test_id,metadata_sha256,approved_by,approved_at,reason) VALUES(@id,@release,NULL,@hash,@actor,@at,@reason)' @{ id = [Guid]::NewGuid().ToString('N'); release = $ReleaseId; hash = $release.metadata_sha256; actor = Get-AFActor; at = [DateTime]::UtcNow.ToString('o'); reason = 'Authorized by explicit policy ' + $policy.id + ', definie par ' + $policy.authorized_by + '. No installation test is certified by this action.' }),
            (New-AFAuditOperation 'release-policy-authorized' $ReleaseId ('Policy ' + $policy.id))))
        return $policy.id
    } finally { $lock.Dispose() }
}
function Invoke-AFUpdateCycle {
    $config = Get-AFConfig; $apps = @($config.apps | Where-Object { $_.selected -eq $true })
    if ((Get-AFAuthenticationMethod $config.connection) -eq 'secret' -and @((Get-AFRows 'SELECT app_id FROM automation_policies WHERE enabled=1')).Count) {
        try {
            $expiry=Get-AFSecretExpiry $config.connection
            if ($expiry -le [DateTimeOffset]::UtcNow.AddDays(30)) { Write-AFAudit 'credential-expiring' '' ('Client secret expires on '+$expiry.UtcDateTime.ToString('yyyy-MM-dd')+'. Renew and reprovision the service credential before expiry.') }
        } catch { Write-AFAudit 'credential-invalid' '' $_.Exception.Message }
    }
    if ($apps.Count -gt 500) { throw 'Maximum 500 apps per update cycle.' }
    $apps=Get-AFUpdateOrder $apps
    $results = [Collections.Generic.List[object]]::new(); $connected = $false
    foreach ($app in $apps) {
        Assert-AppForgeNotCancelled
        if ((Get-AFConfig).revision -ne $config.revision) { throw 'Configuration changed during the cycle: stopped.' }
        if ($app.suspended) { $results.Add([PSCustomObject]@{ application=$app.name; appId=$app.id; status='Skipped'; version=''; category='Paused'; action='Resume when needed'; nextAttempt=''; detail='Application paused' }); continue }
        try {
            $policy = Get-AFAutomationPolicy $app.id
            if ($policy -and $policy.enabled -eq 1) { $null = Get-AFAutomationPolicy $app.id -RequireEnabled }
            $deferred=Get-AFUpdateDeferral $app
            if($deferred){$results.Add([PSCustomObject]@{application=$app.name;appId=$app.id;status='Deferred';version='';category=[string]$deferred['category'];action=[string]$deferred['next_action'];nextAttempt=[string]$deferred['next_attempt_at'];detail=[string]$deferred['detail']});continue}
            $release = Invoke-AFPrepare $app.id -ExpectedRevision $config.revision
            $detail = 'Package prepared; manual publication'; $status = 'Prepared'
            if ($policy -and $policy.enabled -eq 1) {
                $attempts = Get-AFRows 'SELECT phase FROM publications WHERE release_id=@release' @{ release=$release.id }
                if ($attempts.Count) {
                    if ($attempts[0]['phase'] -ne 'published-pilot') { throw 'Publication needs reconciliation: no automatic retry.' }
                    $detail = 'This version is already published to Intune'; $status='Up to date'
                } else {
                    if (-not $connected) { $null = Connect-AFIntune; $connected=$true }
                    $policyId = Authorize-AFAutomaticRelease $release.id
                    $null = Invoke-AFPublish $release.id -AutomaticPolicyId $policyId
                    $detail='New version published to selected groups'; $status='Published'
                }
            }
            Clear-AFUpdateFailure $app.id
            $results.Add([PSCustomObject]@{ application=$app.name; appId=$app.id; status=$status; version=$release.version; category=''; action=''; nextAttempt=''; detail=$detail })
        } catch {
            Assert-AppForgeNotCancelled
            if ((Get-AFConfig).revision -ne $config.revision) { throw 'Configuration changed during the cycle: stopped.' }
            Write-AFAudit 'update-cycle-blocked' $app.id $_.Exception.Message
            $problem=Set-AFUpdateFailure $app $_.Exception.Message
            $results.Add([PSCustomObject]@{ application=$app.name; appId=$app.id; status='Error'; version=''; category=$problem.category; action=$problem.action; nextAttempt=$problem.nextAttempt; detail=$_.Exception.Message })
        }
    }
    Write-AFAudit 'update-cycle-completed' '' ('Cycle completed: ' + $results.Count + ' applications. Publication only under an authorized policy.')
    return ,@($results.ToArray())
}
