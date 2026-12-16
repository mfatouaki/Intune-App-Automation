# Metadata work runs separately from WPF. It never invokes packaging or Graph.
function Set-ConsoleCatalogueBusy([bool]$Busy,[string]$Message='') {
    $script:Catalogue.loading=$Busy
    foreach($name in @('SearchBox','CategoryBox','ContextBox','ShowReferencesBox','NewCatalogueButton','ImportCatalogueButton','ExportCatalogueButton','ApiUrlBox','ImportApiButton','RefreshWingetButton','CatalogueGrid')){
        $script:Catalogue.controls[$name].IsEnabled=-not $Busy
    }
    if($Message){$script:Catalogue.controls.SummaryText.Text=$Message}
    if($Busy){
        foreach($name in @('EditCatalogueButton','DeleteCatalogueButton','AddSelectedButton')){$script:Catalogue.controls[$name].IsEnabled=$false}
        $script:Catalogue.controls.DetailText.Text='Metadata only. No installer download, installation or Intune publication.'
    }
}
function Start-ConsoleCatalogueOperation([string]$Mode='load',$Value=$null) {
    if($script:Catalogue.loading){throw 'Wait for the current catalogue operation to finish.'}
    if($Mode -notin @('load','importApi','importJson','export','refreshWinget')){throw 'Unsupported catalogue operation.'}
    # ASCII punctuation is readable even when Windows PowerShell loads a UTF-8
    # script without a BOM using the system ANSI code page.
    Set-ConsoleCatalogueBusy $true $(switch($Mode){'importApi'{'Reading and adapting API metadata...'};'refreshWinget'{'Reading the Microsoft WinGet index and new manifests (a few minutes)...'};'importJson'{'Validating and importing JSON profiles...'};'export'{'Exporting complete profiles...'};default{'Loading catalogue profiles...'}})
    try{$script:Catalogue.operation=New-ConsoleCatalogueJob $Mode $Value;$script:Catalogue.workTimer.Start()}catch{Set-ConsoleCatalogueBusy $false;throw}
}
function New-ConsoleCatalogueJob([string]$Mode='load',$Value=$null,[switch]$ReadOnly) {
    if($Mode -notin @('load','importApi','importJson','export','refreshWinget') -or ($ReadOnly -and $Mode -ne 'load')){throw 'Read-only browsing supports local catalogue loading only.'}
    $worker={
        param($Root,$State,$Mode,$Value,$CustomEntries,$ExpectedStamp,$LayerCache,$ValidationCache,$ReadOnly)
        $ErrorActionPreference='Stop'
        $engine=Join-Path $Root 'engine'
        . (Join-Path $engine 'lib\Core.ps1')
        . (Join-Path $Root 'lib\Runner.ps1')
        . (Join-Path $Root 'lib\Console.Model.ps1')
        . (Join-Path $Root 'lib\Catalogue.Api.ps1')
        $script:AFRoot=$engine;$script:AppForgeWorkspace=$engine;$script:AppForgeRoot=$State
        if($LayerCache){$script:CatalogueLayerCache=$LayerCache}
        if($ValidationCache){$script:CatalogueValidationCache=$ValidationCache}
        $watch=[Diagnostics.Stopwatch]::StartNew()
        $store=Read-CatalogueStore $Root $State
        $loadMilliseconds=$watch.ElapsedMilliseconds
        $stamp=Get-ConsoleConfigurationStamp (Get-CatalogueStorePath $State)
        $message=''
        if(-not $ReadOnly -and -not $stamp){
            $knownIds=@{};$knownNames=@{}
            foreach($entry in $store.apps){$knownIds[$entry.id]=$true;$knownNames[$entry.name+'|'+$entry.context]=$true}
            $custom=@(foreach($entry in @($CustomEntries)){if(-not $knownIds.ContainsKey($entry.id) -and -not $knownNames.ContainsKey($entry.name+'|'+$entry.context)){$entry}})
            # A fresh console with no custom profiles can browse the verified seed
            # directly. Do not copy/save/reload thousands of unchanged profiles.
            # The local store is created by the first actual edit or import.
            if($custom.Count){
                $merged=Merge-CatalogueProfiles $store $custom
                $stamp=Save-CatalogueStore $merged.document $State ''
                $store=Read-CatalogueStore $Root $State
            }
        }
        if($Mode -in @('importApi','importJson')){
            if($ExpectedStamp -and $stamp -cne $ExpectedStamp){throw 'Catalogue changed in another process. Reopen it before importing.'}
            $entries=if($Mode -eq 'importApi'){Read-ConsoleApiProfiles ([string]$Value) $Root 'auto'}else{Read-CatalogueImport @($Value) $Root 'auto'}
            $merged=Merge-CatalogueProfiles $store $entries -EnrichExisting
            $stamp=Save-CatalogueStore $merged.document $State $stamp
            $store=Read-CatalogueStore $Root $State
            $message=('{0} added; {1} enriched; {2} existing entries kept. Catalogue only; no deployments changed.' -f $merged.added,$merged.updated,$merged.skipped)
        }elseif($Mode -eq 'refreshWinget'){
            if($ExpectedStamp -and $stamp -cne $ExpectedStamp){throw 'Catalogue changed in another process. Reopen it before refreshing.'}
            $refresh=Update-AFWingetCatalogue $store $Root $State
            # No -EnrichExisting/-ReplaceExisting: entries already present are left untouched.
            $merged=Merge-CatalogueProfiles $store $refresh.entries
            $stamp=Save-CatalogueStore $merged.document $State $stamp
            $store=Read-CatalogueStore $Root $State
            $message=$refresh.message+' Catalogue only; no deployments changed.'
        }elseif($Mode -eq 'export'){
            $result=Export-ReadyCatalogue $store ([string]$Value)
            $message=([string]$result.count+' complete profiles exported. Incomplete entries were excluded.')
        }
        $rows=Get-CatalogueViewRows $store.apps
        return [pscustomobject]@{document=$store;rows=$rows;stamp=$stamp;message=$message;loadMilliseconds=$loadMilliseconds;totalMilliseconds=$watch.ElapsedMilliseconds;layerCache=$script:CatalogueLayerCache;validationCache=$script:CatalogueValidationCache}
    }
    $runspace=[RunspaceFactory]::CreateRunspace();$runspace.ApartmentState='MTA';$runspace.ThreadOptions='ReuseThread';$runspace.Open()
    $pipeline=[PowerShell]::Create();$pipeline.Runspace=$runspace
    $layer=Get-Variable CatalogueLayerCache -Scope Script -ErrorAction SilentlyContinue
    $validation=Get-Variable CatalogueValidationCache -Scope Script -ErrorAction SilentlyContinue
    $layerValue=if($layer){$layer.Value}else{$null}
    $validationValue=if($validation -and $validation.Value){$validation.Value.Clone()}else{$null}
    $null=$pipeline.AddScript($worker.ToString()).AddArgument($script:Console.root).AddArgument($script:Console.state).AddArgument($Mode).AddArgument($Value).AddArgument(@($script:Console.document.apps)).AddArgument($script:Console.catalogueStamp).AddArgument($layerValue).AddArgument($validationValue).AddArgument([bool]$ReadOnly)
    try{
        $async=$pipeline.BeginInvoke()
        return @{pipeline=$pipeline;runspace=$runspace;async=$async}
    }catch{$pipeline.Dispose();$runspace.Dispose();throw}
}
function Complete-ConsoleCatalogueOperation {
    $job=$script:Catalogue.operation
    if(-not $job -or -not $job.async.IsCompleted){return}
    $script:Catalogue.workTimer.Stop()
    try{
        $output=@($job.pipeline.EndInvoke($job.async))
        if($job.pipeline.Streams.Error.Count){throw $job.pipeline.Streams.Error[-1]}
        if(-not $output.Count){throw 'Catalogue operation returned no result.'}
        $result=$output[-1]
        $script:CatalogueLayerCache=$result.layerCache
        $script:CatalogueValidationCache=$result.validationCache
        $script:Console.catalogueStamp=$result.stamp
        $script:Catalogue.entries=@($result.document.apps)
        $script:Catalogue.importSummary=$result.message
        Set-ConsoleCatalogueBusy $false
        $script:Catalogue.lastOperationMilliseconds=$result.totalMilliseconds
        Initialize-ConsoleCatalogueRows $result.rows
        $script:Catalogue.controls.CategoryBox.ItemsSource=@('All categories')+@($script:Catalogue.entries|ForEach-Object {$_.catalogue.category}|Sort-Object -Unique)
        $script:Catalogue.controls.CategoryBox.SelectedIndex=0
        Update-ConsoleCatalogueView
        if($result.message){$script:Console.controls.StatusText.Text=$result.message}
    }catch{
        Set-ConsoleCatalogueBusy $false
        $script:Catalogue.controls.SummaryText.Text='Catalogue operation failed.'
        $script:Catalogue.controls.DetailText.Text=$_.Exception.Message
        $script:Console.controls.StatusText.Text=$_.Exception.Message
    }finally{$job.pipeline.Dispose();$job.runspace.Dispose();$script:Catalogue.operation=$null}
}
function Stop-ConsoleCatalogueOperation {
    $script:Catalogue.workTimer.Stop()
    $job=$script:Catalogue.operation
    if($job){try{$job.pipeline.Stop()}finally{$job.pipeline.Dispose();$job.runspace.Dispose();$script:Catalogue.operation=$null}}
}
