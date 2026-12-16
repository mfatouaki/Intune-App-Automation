function Get-AFDeviceInstallStatuses([string]$AppId,[int]$MaximumPages=100) {
    $null=Assert-AFGraphContext
    if($AppId -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw 'Valid Intune application GUID required.'}
    if($MaximumPages -lt 1 -or $MaximumPages -gt 100){throw 'Invalid report pagination limit.'}
    Add-Type -AssemblyName System.Net.Http
    $items=[Collections.Generic.List[object]]::new()
    for($page=0;$page -lt $MaximumPages;$page++) {
        # This POST retrieves a report; it does not change apps or assignments.
        $body=@{filter="(ApplicationId eq '$AppId')";select=@();skip=$items.Count;top=500;orderBy=@()}|ConvertTo-Json -Compress
        $response=$null;$stream=$null;$memory=[IO.MemoryStream]::new()
        try {
            $response=Invoke-MgGraphRequest -Method POST -Uri 'https://graph.microsoft.com/beta/deviceManagement/reports/retrieveDeviceAppInstallationStatusReport' -Body $body -ContentType 'application/json' -Headers @{'Accept-Language'='en-US'} -OutputType HttpResponseMessage -ErrorAction Stop
            if(-not $response.IsSuccessStatusCode){throw ('Intune report HTTP '+[int]$response.StatusCode)}
            # The action returns Edm.Stream / application/octet-stream. The SDK
            # cannot use OutputType PSObject for this otherwise-valid response.
            $stream=$response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
            $buffer=[byte[]]::new(65536)
            while(($read=$stream.Read($buffer,0,$buffer.Length)) -gt 0){
                if($memory.Length+$read -gt 8388608){throw 'Intune report page exceeds 8 MiB.'}
                $memory.Write($buffer,0,$read)
            }
            $data=[Text.Encoding]::UTF8.GetString($memory.ToArray()).TrimStart([char]0xfeff)|ConvertFrom-Json
        } catch {
            # Never include raw SDK exceptions, HTTP headers or access tokens.
            throw 'Installation report could not be read. Check Graph permissions, Intune reporting access and network connectivity. No deployment changed.'
        } finally {if($stream){$stream.Dispose()};if($response){$response.Dispose()};$memory.Dispose()}
        if(-not $data.PSObject.Properties['Schema'] -or -not $data.PSObject.Properties['Values'] -or -not $data.PSObject.Properties['TotalRowCount'] -or $data.Values -isnot [Array]){throw 'Invalid Intune report response; do not interpret it as zero installations.'}
        $columns=@($data.Schema|ForEach-Object {[string]$_.Column})
        if($columns -notcontains 'DeviceId' -or $columns -notcontains 'DeviceName' -or $columns -notcontains 'ApplicationId'){throw 'Required Intune report columns missing.'}
        $total=[long]$data.TotalRowCount
        if($total -lt 0){throw 'Invalid report row count.'}
        foreach($row in $data.Values){
            if(@($row).Count -ne $columns.Count){throw 'Intune report row/schema mismatch.'}
            $record=@{}
            for($i=0;$i -lt $columns.Count;$i++){$record[$columns[$i]]=$row[$i]}
            if([string]$record.ApplicationId -ine $AppId){throw 'Intune report returned a different application. Stopped.'}
            $state=[string]$record.AppInstallState
            if(-not $state -or $state -match '^\d+$'){$state=[string]$record.AppInstallState_loc}
            if(-not $state){$state='State code '+[string]$record.InstallState}
            $items.Add([PSCustomObject]@{deviceId=$record.DeviceId;deviceName=$record.DeviceName;userName=$record.UserPrincipalName;installState=$state;errorCode=$(if($record.HexErrorCode){$record.HexErrorCode}else{$record.ErrorCode});lastSyncDateTime=$record.LastModifiedDateTime})
        }
        if($items.Count -ge $total){return ,@($items.ToArray())}
        if(-not $data.Values.Count){throw 'Intune report incomplete: empty page before total row count.'}
    }
    throw 'Intune report incomplete: pagination limit reached.'
}
