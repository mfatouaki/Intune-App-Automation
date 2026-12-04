#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Install','Uninstall','Repair')][string]$DeploymentType='Install',
    [ValidateSet('Auto','Interactive','NonInteractive','Silent')][string]$DeployMode,
    [switch]$SuppressRebootPassThru,
    [switch]$TerminalServerMode,
    [switch]$DisableLogging,
    [switch]$ValidateOnly,
    [switch]$Preview
)
$ErrorActionPreference='Stop'
$session=$null
try{
    . (Join-Path $PSScriptRoot 'JsonDeployment.ps1')
    $config=Read-JsonDeployment (Join-Path $PSScriptRoot 'app.json')
    # JSON takes precedence, including when the official EXE supplies a default
    # DeployMode argument. The parameter remains for launcher compatibility.
    if($config.PSObject.Properties['deployMode'] -or -not $PSBoundParameters.ContainsKey('DeployMode')){$DeployMode=Get-JsonValue $config 'deployMode' 'Silent'}
    if($ValidateOnly){Write-Output ('Valid JSON: '+$config.app.name+' '+$config.app.version);exit 0}
    $workflow=$config.schemaVersion -eq 2
    $plan=if($workflow){Get-JsonWorkflowPlan $config $DeploymentType $PSScriptRoot}else{Resolve-JsonAction $config $DeploymentType $PSScriptRoot}
    $plan['DeployMode']=$DeployMode
    if($Preview){$plan|ConvertTo-Json -Depth 8;exit 0}
    if($workflow){foreach($rule in $plan.requirements){if(-not (Test-JsonRule $rule $plan.Context)){throw 'A required precondition is not satisfied. Deployment has not started.'}}}
    $module=Join-Path $PSScriptRoot 'PSAppDeployToolkit\PSAppDeployToolkit.psd1'
    if(-not (Test-Path -LiteralPath $module -PathType Leaf)){throw 'PSADT module is missing. Build the standalone folder first.'}
    Import-Module -FullyQualifiedName @{ModuleName=[Management.Automation.WildcardPattern]::Escape($module);RequiredVersion='4.1.8'} -Force -ErrorAction Stop
    $sessionArguments=@{
        AppVendor=$config.app.publisher;AppName=$config.app.name;AppVersion=$config.app.version
        AppArch=(Get-JsonValue $config.app 'architecture' 'x64');AppLang='EN';AppRevision='01'
        AppSuccessExitCodes=(Get-JsonValue $config 'successExitCodes' @(0))
        AppRebootExitCodes=(Get-JsonValue $config 'rebootExitCodes' @(1641,3010))
        AppProcessesToClose=(Get-JsonValue $config 'closeProcesses' @())
        AppScriptVersion='2.0.0';AppScriptDate='2026-12-01';AppScriptAuthor='Mehdi FATOUAKI'
        RequireAdmin=((Get-JsonValue $config.app 'context' 'system') -eq 'system')
        DeployAppScriptFriendlyName=$MyInvocation.MyCommand.Name;DeployAppScriptVersion='4.1.8'
        DeployAppScriptParameters=$PSBoundParameters;DeploymentType=$DeploymentType;DeployMode=$DeployMode
        SuppressRebootPassThru=$SuppressRebootPassThru;TerminalServerMode=$TerminalServerMode;DisableLogging=$DisableLogging
    }
    $session=Open-ADTSession @sessionArguments -PassThru
    $session.InstallPhase='Pre-'+$DeploymentType
    $processes=Get-JsonValue $config 'closeProcesses' @()
    if($processes.Count){Show-ADTInstallationWelcome -CloseProcesses $processes}
    Show-ADTInstallationProgress
    $session.InstallPhase=$DeploymentType
    if($workflow){$exitCode=Invoke-JsonWorkflowPlan $plan}else{
        $result=Invoke-JsonAction $plan
        $exitCode=if($null -ne $result -and $null -ne $result.PSObject.Properties['ExitCode']){[int]$result.ExitCode}else{0}
    }
    if($exitCode -notin $sessionArguments.AppSuccessExitCodes -and $exitCode -notin $sessionArguments.AppRebootExitCodes){throw "Deployment returned an unsuccessful exit code: $exitCode"}
    Close-ADTSession -ExitCode $exitCode
}catch{
    Write-Error $_ -ErrorAction Continue
    if($session){Close-ADTSession -ExitCode 69001}else{exit 69001}
}
