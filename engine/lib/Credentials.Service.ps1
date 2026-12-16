# Unattended secrets are DPAPI LocalMachine + a protected DACL limited to the
# chosen gMSA, SYSTEM and local administrators (for controlled rotation).
# Never weaken the desktop CurrentUser credential ACL.
function Assert-AFServiceSecretAccess([string]$Path,[string]$UserSid) {
    $acl=[IO.File]::GetAccessControl($Path,[Security.AccessControl.AccessControlSections]::Access)
    if (-not $acl.AreAccessRulesProtected) { throw 'Service secret permissions must disable inheritance.' }
    $rules=$acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]);$serviceAllowed=$false
    foreach ($rule in $rules) {
        if ($rule.IdentityReference.Value -notin @($UserSid,'S-1-5-18','S-1-5-32-544') -or $rule.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow) { throw 'Unexpected service secret permissions.' }
        if ($rule.IdentityReference.Value -eq $UserSid -and ($rule.FileSystemRights -band [Security.AccessControl.FileSystemRights]::FullControl) -eq [Security.AccessControl.FileSystemRights]::FullControl) { $serviceAllowed=$true }
    }
    if (-not $serviceAllowed) { throw 'Service account cannot access the saved secret.' }
}
function Assert-AFProvisioningAdministrator {
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try { if (-not ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run the app as administrator to provision the service credential.' } } finally { $identity.Dispose() }
}
function Resolve-AFServiceSid([string]$Account) {
    if ($Account -notmatch '^[^\\\s]+\\[^\\\s]+\$$') { throw 'Use a dedicated gMSA: DOMAIN\svc-intuneapps$.' }
    return ([Security.Principal.NTAccount]::new($Account)).Translate([Security.Principal.SecurityIdentifier]).Value
}
function Get-AFServiceSecretLocation($Connection,[string]$Sid) {
    # Reuse validated tenant/client IDs, without altering legacy desktop entropy.
    $null=Get-AFSecretLocation $Connection
    $null=[Security.Principal.SecurityIdentifier]::new($Sid)
    $identity=([string]$Connection.tenantId).ToLowerInvariant()+'|'+([string]$Connection.clientId).ToLowerInvariant()+'|'+$Sid
    $directory=Join-Path $script:AppForgeRoot 'credentials\service'
    return @{directory=$directory;path=(Join-Path $directory ((Get-AFHash $identity)+'.dpapi'));sid=$Sid;entropy=[Text.Encoding]::UTF8.GetBytes('IntuneAppAutomation|Service|'+$identity)}
}
function Set-AFScheduledClientSecret($Connection,[string]$ServiceAccount,[Security.SecureString]$Secret) {
    Assert-AFProvisioningAdministrator
    $null=Get-AFSecretExpiry $Connection
    if (-not $Secret -or $Secret.Length -eq 0 -or $Secret.Length -gt 4096) { throw 'A valid saved client secret is required.' }
    $location=Get-AFServiceSecretLocation $Connection (Resolve-AFServiceSid $ServiceAccount)
    foreach ($directory in @((Join-Path $script:AppForgeRoot 'credentials'),$location.directory)) {
        $null=New-Item -ItemType Directory -Path $directory -Force
        if ((Get-Item -LiteralPath $directory).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected credential directories are not allowed.' }
    }
    $temporary=Join-Path $location.directory ([Guid]::NewGuid().ToString('N')+'.tmp')
    $pointer=[IntPtr]::Zero;$bytes=$null
    try {
        $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secret)
        $length=[Runtime.InteropServices.Marshal]::ReadInt32($pointer,-4);$bytes=[byte[]]::new($length)
        [Runtime.InteropServices.Marshal]::Copy($pointer,$bytes,0,$length)
        $protected=[Security.Cryptography.ProtectedData]::Protect($bytes,$location.entropy,[Security.Cryptography.DataProtectionScope]::LocalMachine)
        $acl=[Security.AccessControl.FileSecurity]::new();$acl.SetAccessRuleProtection($true,$false)
        foreach ($sid in @($location.sid,'S-1-5-18','S-1-5-32-544')) { $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.AccessControlType]::Allow)) }
        $stream=[IO.FileStream]::new($temporary,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::None,$acl)
        try { $stream.Write($protected,0,$protected.Length);$stream.Flush($true) } finally { $stream.Dispose() }
        Assert-AFServiceSecretAccess $temporary $location.sid
        if ([IO.File]::Exists($location.path)) {
            if ((Get-Item -LiteralPath $location.path).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected credential files are not allowed.' }
            Assert-AFServiceSecretAccess $location.path $location.sid
            [IO.File]::Replace($temporary,$location.path,[Management.Automation.Language.NullString]::Value)
        } else { [IO.File]::Move($temporary,$location.path) }
        Write-AFAudit 'service-credential-provisioned' $ServiceAccount 'Machine-encrypted client secret; access restricted to this gMSA, SYSTEM and local administrators. No secret in configuration.'
    } finally {
        if ($bytes) { [Array]::Clear($bytes,0,$bytes.Length) }
        if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}
function Get-AFScheduledClientSecretCredential($Connection) {
    $null=Get-AFSecretExpiry $Connection
    $scheduler=(Get-AFConfig).scheduler
    if ((Get-AFActor) -ine $scheduler.serviceAccount) { throw 'Only the configured service account may load the unattended credential.' }
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try { $sid=$identity.User.Value } finally { $identity.Dispose() }
    if ($sid -ne (Resolve-AFServiceSid $scheduler.serviceAccount)) { throw 'Service account SID mismatch.' }
    $location=Get-AFServiceSecretLocation $Connection $sid
    if (-not [IO.File]::Exists($location.path)) { throw 'Service credential missing. Use Provision service secret as administrator, then register the task.' }
    $file=Get-Item -LiteralPath $location.path
    if ($file.Length -gt 20000 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Invalid service credential file.' }
    Assert-AFServiceSecretAccess $location.path $sid
    $bytes=$null;$secure=[Security.SecureString]::new()
    try {
        try { $bytes=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($location.path),$location.entropy,[Security.Cryptography.DataProtectionScope]::LocalMachine) } catch { throw 'Service credential cannot be decrypted. Reprovision it on this server.' }
        if ($bytes.Length -eq 0 -or $bytes.Length % 2 -ne 0 -or $bytes.Length -gt 8192) { throw 'Invalid service credential content.' }
        for ($i=0;$i -lt $bytes.Length;$i+=2) { $secure.AppendChar([char]([int]$bytes[$i]+256*[int]$bytes[$i+1])) }
        $secure.MakeReadOnly();return [Management.Automation.PSCredential]::new([string]$Connection.clientId,$secure.Copy())
    } finally { if ($bytes) { [Array]::Clear($bytes,0,$bytes.Length) };$secure.Dispose() }
}
function Initialize-AFServiceSecret([string]$ServiceAccount) {
    $connection=(Get-AFConfig).connection
    if ((Get-AFAuthenticationMethod $connection) -ne 'secret') { throw 'Choose client-secret authentication first.' }
    $credential=Get-AFClientSecretCredential $connection
    try { Set-AFScheduledClientSecret $connection $ServiceAccount $credential.Password } finally { $credential.Password.Dispose() }
}
