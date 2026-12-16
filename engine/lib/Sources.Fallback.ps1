function Test-AFSourceFallbackEligible([string]$Message) {
    # Never escape a trust, identity, hash, selector ambiguity or downgrade error.
    if($Message -match '(?i)signature|sha-?256|unapproved|identity|differs from|ambiguous|downgrade|certificate|curl 60'){return $false}
    return $Message -match '(?i)HTTP (404|410|429|502|503|504)|curl (6|7|28)\)|rate limit|quota|download timed out|No stable numeric version'
}
function Resolve-AppForgeSource($Recipe,[string]$WorkDirectory) {
    try{return Resolve-AFPrimarySource $Recipe $WorkDirectory}catch{
        $primaryMessage=$_.Exception.Message
        if(-not (Test-AFSourceFallbackEligible $primaryMessage)){throw}
        $alternates=Get-AppForgeProperty $Recipe 'fallbackSources' @()
        $alternates=@($alternates)
        if(-not $alternates.Count){throw}
        $details=[Collections.Generic.List[string]]::new();$details.Add($primaryMessage)
        foreach($alternate in $alternates){
            Assert-AppForgeNotCancelled
            $candidate=$Recipe|ConvertTo-Json -Depth 25|ConvertFrom-Json;$candidate.PSObject.Properties.Remove('fallbackSources')
            foreach($property in $alternate.PSObject.Properties){$candidate|Add-Member -NotePropertyName $property.Name -NotePropertyValue $property.Value -Force}
            $candidate=Convert-AFApp $candidate
            try{
                $result=Resolve-AFPrimarySource $candidate $WorkDirectory
                if((Convert-AppForgeVersion $result.version) -lt (Convert-AppForgeVersion $Recipe.version)){throw 'Source downgrade from the approved alternate rejected.'}
                $result.provenance='Approved alternate source / '+$result.provenance
                $result.isFallback=$true
                return $result
            }catch{if(-not (Test-AFSourceFallbackEligible $_.Exception.Message)){throw};$details.Add($_.Exception.Message)}
        }
        throw ('Approved sources unavailable: '+($details -join ' | '))
    }
}
