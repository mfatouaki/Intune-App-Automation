# Sandbox credentials: DPAPI CurrentUser, never JSON, logs or worker arguments.
Add-Type -AssemblyName System.Security
function Get-AFAuthenticationMethod($Connection) {
    $method=[string](Get-AppForgeProperty $Connection 'authenticationMethod' 'certificate')
    if ($method -notin @('certificate','secret')) { throw 'Unknown authentication method.' }
    return $method
}
function Get-AFSecretLocation($Connection) {
    foreach ($field in @('tenantId','clientId')) {
        $value=[Guid]::Empty
        if (-not [Guid]::TryParseExact([string]$Connection.$field,'D',[ref]$value) -or $value -eq [Guid]::Empty) { throw 'Valid tenant ID and client ID required.' }
    }
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $identity=([string]$Connection.tenantId).ToLowerInvariant()+'|'+([string]$Connection.clientId).ToLowerInvariant()+'|'+$sid
    $directory=Join-Path $script:AppForgeRoot 'credentials'
    return @{directory=$directory;path=(Join-Path $directory ((Get-AFHash $identity)+'.dpapi'));entropy=[Text.Encoding]::UTF8.GetBytes('IntuneAppAutomation|'+$identity);sid=$sid}
}
function Get-AFSecretExpiry($Connection) {
    $date=[DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse([string](Get-AppForgeProperty $Connection 'clientSecretExpiresAt' ''),[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$date) -or $date -le [DateTimeOffset]::UtcNow) { throw 'Client secret expiration date is missing or expired. Renew the secret.' }
    return $date
}
function Assert-AFSecretFileAccess([string]$Path,[string]$UserSid) {
    $acl=[IO.File]::GetAccessControl($Path,[Security.AccessControl.AccessControlSections]::Access)
    if (-not $acl.AreAccessRulesProtected) { throw 'Secret file permissions are too broad. No replacement performed.' }
    $rules=$acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])
    $userAllowed=$false
    foreach ($rule in $rules) {
        if ($rule.IdentityReference.Value -notin @($UserSid,'S-1-5-18') -or $rule.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow) { throw 'Unexpected secret file permissions. No replacement performed.' }
        if ($rule.IdentityReference.Value -eq $UserSid -and ($rule.FileSystemRights -band [Security.AccessControl.FileSystemRights]::FullControl) -eq [Security.AccessControl.FileSystemRights]::FullControl) { $userAllowed=$true }
    }
    if (-not $userAllowed) { throw 'This Windows account cannot access the saved secret.' }
}
function Set-AFClientSecret($Connection,[Security.SecureString]$Secret) {
    $null=Get-AFSecretExpiry $Connection
    if (-not $Secret -or $Secret.Length -eq 0 -or $Secret.Length -gt 4096) { throw 'Enter the client secret Value, not its Secret ID.' }
    $location=Get-AFSecretLocation $Connection
    $null=New-Item -ItemType Directory -Path $location.directory -Force
    if ((Get-Item -LiteralPath $location.directory).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected secret folders are not allowed.' }
    $pointer=[IntPtr]::Zero;$bytes=$null;$temporary=Join-Path $location.directory ([Guid]::NewGuid().ToString('N')+'.tmp')
    try {
        $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secret)
        $length=[Runtime.InteropServices.Marshal]::ReadInt32($pointer,-4)
        $bytes=[byte[]]::new($length)
        [Runtime.InteropServices.Marshal]::Copy($pointer,$bytes,0,$length)
        $protected=[Security.Cryptography.ProtectedData]::Protect($bytes,$location.entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser)
        $acl=[Security.AccessControl.FileSecurity]::new();$acl.SetAccessRuleProtection($true,$false)
        $owner=[Security.Principal.SecurityIdentifier]::new($location.sid)
        foreach ($principal in @($owner,[Security.Principal.SecurityIdentifier]::new('S-1-5-18'))) {
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($principal,[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.AccessControlType]::Allow))
        }
        # Apply only the DACL at creation, not ownership after creation. Changing
        # the owner via File.SetAccessControl can require rights unavailable to
        # normal desktop accounts even when the file was just created by them.
        $stream=[IO.FileStream]::new($temporary,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::None,$acl)
        try { $stream.Write($protected,0,$protected.Length);$stream.Flush($true) } finally { $stream.Dispose() }
        Assert-AFSecretFileAccess $temporary $location.sid
        if ([IO.File]::Exists($location.path)) {
            if ((Get-Item -LiteralPath $location.path).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected secret files are not allowed.' }
            # ReplaceFile preserves the destination DACL. Fail closed if it was
            # widened, instead of attempting a privileged ACL/owner repair.
            Assert-AFSecretFileAccess $location.path $location.sid
            [IO.File]::Replace($temporary,$location.path,[Management.Automation.Language.NullString]::Value)
        } else { [IO.File]::Move($temporary,$location.path) }
    } finally {
        if ($bytes) { [Array]::Clear($bytes,0,$bytes.Length) }
        if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}
function Get-AFClientSecretCredential($Connection) {
    if (Get-Variable AFScheduledRun -Scope Script -ErrorAction SilentlyContinue) {
        if ($script:AFScheduledRun) { return Get-AFScheduledClientSecretCredential $Connection }
    }
    $null=Get-AFSecretExpiry $Connection
    $location=Get-AFSecretLocation $Connection
    if (-not [IO.File]::Exists($location.path)) { throw 'No client secret saved for this Windows account and App Registration. Enter it in Connection and tools.' }
    $file=Get-Item -LiteralPath $location.path
    if ($file.Length -gt 20000 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Invalid secret file.' }
    Assert-AFSecretFileAccess $location.path $location.sid
    $bytes=$null;$secure=[Security.SecureString]::new()
    try {
        try { $bytes=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($location.path),$location.entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser) }
        catch { throw 'This Windows account cannot decrypt the secret. Enter it again.' }
        if ($bytes.Length -eq 0 -or $bytes.Length % 2 -ne 0 -or $bytes.Length -gt 8192) { throw 'Invalid secret content.' }
        for ($i=0;$i -lt $bytes.Length;$i+=2) { $secure.AppendChar([char]([int]$bytes[$i]+256*[int]$bytes[$i+1])) }
        $secure.MakeReadOnly()
        return [Management.Automation.PSCredential]::new([string]$Connection.clientId,$secure.Copy())
    } finally { if ($bytes) { [Array]::Clear($bytes,0,$bytes.Length) };$secure.Dispose() }
}
. (Join-Path $PSScriptRoot 'Credentials.Service.ps1')
