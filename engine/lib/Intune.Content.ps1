function Read-AppForgeIntunePackage($Build, [string]$UploadDirectory) {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $packageStream = [IO.File]::Open($Build.packagePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    $archive = $null
    try {
        $algorithm = [Security.Cryptography.SHA256]::Create()
        try { $digest = ([BitConverter]::ToString($algorithm.ComputeHash($packageStream))).Replace('-', '') } finally { $algorithm.Dispose() }
        if ($digest -ne $Build.manifest.packageSha256) { throw 'Package changed before opening.' }
        $packageStream.Position = 0
        $archive = [IO.Compression.ZipArchive]::new($packageStream, [IO.Compression.ZipArchiveMode]::Read, $true)
        if ($archive.Entries.Count -gt 20) { throw 'Unexpected intunewin structure.' }
        $xmlEntries = @($archive.Entries | Where-Object { $_.FullName -ieq 'IntuneWinPackage/Metadata/Detection.xml' })
        if ($xmlEntries.Count -ne 1 -or $xmlEntries[0].Length -gt 1048576) { throw 'Detection.xml metadata is missing or exceeds the size limit.' }
        $settings = [Xml.XmlReaderSettings]::new()
        $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
        $settings.XmlResolver = $null
        $settings.MaxCharactersInDocument = 1048576
        $xmlStream = $xmlEntries[0].Open()
        $reader = [Xml.XmlReader]::Create($xmlStream, $settings)
        try { $document = [Xml.XmlDocument]::new(); $document.XmlResolver = $null; $document.Load($reader) } finally { $reader.Dispose(); $xmlStream.Dispose() }
        $metadata = $document.ApplicationInfo
        $approvedLaunchers=if ($Build.recipe.usePsadt -eq $true) { @('Invoke-AppDeployToolkit.exe') } else { @('Install-Application.cmd','Install-AppForge.cmd') }
        if (-not $metadata -or [string]$metadata.SetupFile -cnotin $approvedLaunchers) { throw 'Package does not contain an approved deployment launcher.' }
        $fileName = [string]$metadata.FileName
        if ($fileName -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,119}\.intunewin$') { throw 'Invalid encrypted content filename.' }
        $entries = @($archive.Entries | Where-Object { $_.FullName -ieq ('IntuneWinPackage/Contents/' + $fileName) })
        if ($entries.Count -ne 1 -or $entries[0].Length -le 0 -or $entries[0].Length -gt 1073741824) { throw 'Encrypted content is missing or exceeds 1 GiB.' }
        $size = [long]$metadata.UnencryptedContentSize
        if ($size -le 0 -or $size -gt 1073741824) { throw 'Source size exceeds the allowed limit.' }
        $encryption = @{ profileIdentifier = 'ProfileVersion1'; fileDigestAlgorithm = [string]$metadata.EncryptionInfo.FileDigestAlgorithm }
        if ($encryption.fileDigestAlgorithm -ine 'SHA256') { throw 'Unsupported intunewin algorithm.' }
        foreach ($field in @('encryptionKey','macKey','initializationVector','mac','fileDigest')) {
            $value = [string]$metadata.EncryptionInfo.$field
            $expected = if ($field -eq 'initializationVector') { 16 } else { 32 }
            if ([Convert]::FromBase64String($value).Length -ne $expected) { throw 'Invalid encryption information.' }
            $encryption[$field] = $value
        }
        $destination = Assert-AppForgePath (Join-Path $UploadDirectory 'upload.bin')
        $encryptedStream = $entries[0].Open()
        $destinationStream = [IO.File]::Open($destination, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try {
            $buffer = [byte[]]::new(1048576)
            $written = [long]0
            while (($read = $encryptedStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $written += $read
                if ($written -gt $entries[0].Length -or $written -gt 1073741824) { throw 'Encrypted content exceeds the declared size.' }
                $destinationStream.Write($buffer, 0, $read)
            }
            if ($written -ne $entries[0].Length) { throw 'Encrypted content is incomplete.' }
        } finally { $destinationStream.Dispose(); $encryptedStream.Dispose() }
        return @{ path = $destination; name = $fileName; size = $size; sizeEncrypted = $entries[0].Length; encryption = $encryption; setupFile = [string]$metadata.SetupFile }
    } finally { if ($archive) { $archive.Dispose() }; $packageStream.Dispose() }
}
function Wait-AppForgeIntuneFile([string]$Path, [string]$SuccessState) {
    for ($attempt = 0; $attempt -lt 120; $attempt++) {
        if ($script:AppForgeShared.shutdown) { throw 'Stop requested; no content will be activated.' }
        $file = Invoke-AppForgeGraph GET $Path
        if ($file.uploadState -ieq $SuccessState) { return $file }
        if ([string]$file.uploadState -match 'Failed|TimedOut') { throw ('Intune rejected content processing: ' + $file.uploadState) }
        Start-Sleep -Seconds 2
    }
    throw 'Intune content processing timed out. Previous content remains active.'
}
function Send-AppForgeBlobRequest($Client, [Uri]$Uri, [byte[]]$Bytes, [string]$ContentType) {
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        if ($script:AppForgeShared.shutdown) { throw 'Stop requested before Intune activation.' }
        $request = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Put, $Uri)
        $request.Content = [Net.Http.ByteArrayContent]::new($Bytes)
        $request.Content.Headers.ContentType = [Net.Http.Headers.MediaTypeHeaderValue]::new($ContentType)
        $null = $request.Headers.TryAddWithoutValidation('x-ms-version', '2021-12-02')
        $response = $null
        try {
            $response = $Client.SendAsync($request).GetAwaiter().GetResult()
            if ($response.IsSuccessStatusCode) { return }
            $code = [int]$response.StatusCode
            if ($code -notin @(408,429,500,502,503,504) -or $attempt -eq 2) { throw ('Azure upload not confirmed (HTTP ' + $code + '). SAS tokens are not logged.') }
        } catch {
            if ($attempt -eq 2 -or ($response -and [int]$response.StatusCode -notin @(408,429,500,502,503,504))) { throw 'Azure upload not confirmed. Check network/proxy and upload validity; no Intune content activation.' }
        } finally { if ($response) { $response.Dispose() }; $request.Dispose() }
        Start-Sleep -Seconds (2 * ($attempt + 1))
    }
}
function Send-AppForgeEncryptedContent([string]$SasUri, [string]$Path) {
    $uri = [Uri]$SasUri
    if (-not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or $uri.Port -ne 443 -or $uri.UserInfo -or $uri.Fragment -or $uri.DnsSafeHost -notmatch '^[a-z0-9]{3,24}\.blob\.core\.windows\.net$' -or $uri.Query -notmatch '(?:^\?|&)sig=' -or $uri.Query -match '(?:^\?|&)comp=') { throw 'Azure upload destination is outside approved Intune Global hosts.' }
    Add-Type -AssemblyName System.Net.Http
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.UseCookies = $false
    $client = [Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(90)
    $stream = [IO.File]::OpenRead((Assert-AppForgePath $Path))
    $blockIds = [Collections.Generic.List[string]]::new()
    try {
        $chunkNumber = 0
        while ($stream.Position -lt $stream.Length) {
            $size = [int][Math]::Min(4194304, $stream.Length - $stream.Position)
            $buffer = [byte[]]::new($size)
            $offset = 0
            while ($offset -lt $size) {
                $count = $stream.Read($buffer, $offset, $size - $offset)
                if ($count -eq 0) { throw 'Content reading interrupted.' }
                $offset += $count
            }
            $blockId = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($chunkNumber.ToString('D6')))
            $blockIds.Add($blockId)
            $target = [Uri]($uri.AbsoluteUri + '&comp=block&blockid=' + [Uri]::EscapeDataString($blockId))
            Send-AppForgeBlobRequest $client $target $buffer 'application/octet-stream'
            $chunkNumber++
            $percent = [int](15 + 65 * $stream.Position / $stream.Length)
            Set-AppForgeGraphProgress 'upload' ('Encrypted content upload: ' + [int](100 * $stream.Position / $stream.Length) + ' %.') $percent
        }
        $xml = '<?xml version="1.0" encoding="utf-8"?><BlockList>' + (@($blockIds | ForEach-Object { '<Latest>' + $_ + '</Latest>' }) -join '') + '</BlockList>'
        Send-AppForgeBlobRequest $client ([Uri]($uri.AbsoluteUri + '&comp=blocklist')) ([Text.Encoding]::UTF8.GetBytes($xml)) 'application/xml'
    } finally { $stream.Dispose(); $client.Dispose(); $handler.Dispose() }
}
