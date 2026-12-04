# HTTPS catalogue import accepts declarative application profiles, never remote scripts.
function Assert-ConsoleCatalogueUri([string]$ApiUrl){
    $uri=$null
    if(-not [uri]::TryCreate($ApiUrl,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Fragment){throw 'Use an HTTPS catalogue URL without embedded credentials or a fragment.'}
    return $uri
}
function Read-ConsoleCatalogueStream([IO.Stream]$Stream){
    $buffer=New-Object byte[] 8192;$memory=[IO.MemoryStream]::new()
    try{
        while(($count=$Stream.Read($buffer,0,$buffer.Length)) -gt 0){
            if($memory.Length+$count -gt 1048576){throw 'Catalogue API response exceeds 1 MB.'}
            $memory.Write($buffer,0,$count)
        }
        if(-not $memory.Length){throw 'Catalogue API returned an empty response.'}
        return [Text.UTF8Encoding]::new($false,$true).GetString($memory.ToArray())
    }finally{$memory.Dispose()}
}
function Get-ConsoleCatalogueJson([uri]$Uri){
    $request=[Net.HttpWebRequest]::Create($Uri)
    $request.Method='GET';$request.Accept='application/json';$request.AllowAutoRedirect=$false
    $request.Timeout=15000;$request.ReadWriteTimeout=15000
    $request.AutomaticDecompression=[Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
    $response=$null;$stream=$null
    try{
        $response=$request.GetResponse()
        if([int]$response.StatusCode -ne 200){throw 'Catalogue API must return HTTP 200 directly; use its final HTTPS URL.'}
        if($response.ContentLength -gt 1048576){throw 'Catalogue API response exceeds 1 MB.'}
        $stream=$response.GetResponseStream()
        return Read-ConsoleCatalogueStream $stream
    }finally{if($stream){$stream.Dispose()};if($response){$response.Dispose()}}
}
function Read-ConsoleApiProfiles([string]$ApiUrl){
    $uri=Assert-ConsoleCatalogueUri $ApiUrl
    $json=Get-ConsoleCatalogueJson $uri
    $tempFile=Join-Path $env:TEMP ('IAA-Catalogue-'+[guid]::NewGuid().ToString('N')+'.json')
    try{
        [IO.File]::WriteAllText($tempFile,$json,[Text.UTF8Encoding]::new($false))
        return Read-ConsoleAppProfiles $tempFile
    }finally{if([IO.File]::Exists($tempFile)){[IO.File]::Delete($tempFile)}}
}
