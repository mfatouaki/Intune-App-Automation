$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $root 'lib\Delivery.ps1')
Assert-UpdateDelivery $root
Write-Output 'PASS: complete delivery contains every inventoried runtime dependency'
$fixture=Join-Path $env:TEMP ('IAA-Delivery-'+[guid]::NewGuid().ToString('N').Substring(0,6));$null=New-Item -ItemType Directory -Path $fixture
function Rejected($Action,$Name){$blocked=$false;try{& $Action}catch{$blocked=$true};if(-not $blocked){throw ('FAIL: '+$Name)};Write-Output ('PASS: '+$Name)}
Rejected {Assert-UpdateDelivery $fixture} 'Missing inventory is rejected before loading engine code'
[IO.File]::WriteAllText((Join-Path $fixture 'runtime-files.json'),' {"schemaVersion":1,"files":["missing-runtime.ps1"]}')
Rejected {Assert-UpdateDelivery $fixture} 'Missing runtime dependency produces a clear incomplete-extraction error'
[IO.File]::WriteAllText((Join-Path $fixture 'runtime-files.json'),(@{schemaVersion=1;files=@(('x'*220)+'.ps1')}|ConvertTo-Json))
Rejected {Assert-UpdateDelivery $fixture} 'Overlong runtime path is rejected before initialization'
Write-Output 'Checks: 4. No engine execution, network requests or tenant changes.'
