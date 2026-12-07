# Catalogue imports and adapters

Open **Add from catalogue**. This is the single catalogue editor: **New application**, **Edit**, **Delete**, **Import JSON**, and **Import API**. All entries appear, including incomplete ones. Select an entry to see precisely what is missing. Only complete entries can be added to Applications.

Imports update `state/catalogue.json`, not `apps.json`. They never download installers, install software, connect to Intune or enable publication. Existing IDs are kept by default. Edit them in the catalogue, or use `-ReplaceExisting` explicitly in the CLI. Catalogue deletion does not delete configured applications or Intune deployments. Existing configured applications are independent snapshots: use Configure to change their settings.

## Supported formats

| Adapter | Input | Result |
|---|---|---|
| profiles | Our app JSON, array, or `{ "schemaVersion": 1, "apps": [...] }` | Editable complete or incomplete profiles |
| winget | WinGet installer manifests converted to JSON, or `package` plus `installers` metadata | Source ID, installer type, explicit silent switches and MSI Product Code when present |
| intuneget | Public definitions JSON; optional local releases JSON for informational version/hash | WinGet source, silent arguments, real installed-file identity; imported trust candidates require review |
| auto | Detects the above | Same adapters |

WinGet YAML and search-only results require conversion or richer metadata first. Unknown formats with `id`, `name`, `publisher`, `version`, `url`, `sha256` become incomplete references; a fixed installer URL is not a version-aware update feed. Additional providers need an explicit field mapping; there is no universal API schema.

Exact matches to an included reviewed WinGet profile reuse its local reviewed configuration. External scripts and IntuneGet marker detection are never reused. An observed installer URL or publisher display name does not prove domain or Authenticode trust. IntuneGet signatures and release approvals are informational here, not our approval.

## Use JSON files

Select multiple files with **Import JSON**. One file per application or one file with all applications both work.

```powershell
.\Import-AppProfile.ps1 -ProfilePath .\my-app.json
.\Import-AppProfile.ps1 -ProfilePath .\winget-manifests.json -Format winget
# Explicitly replace existing catalogue IDs; deployment snapshots remain unchanged.
.\Import-AppProfile.ps1 -ProfilePath .\revised-apps.json -ReplaceExisting
```

## Convert without importing

```powershell
.\Convert-Catalogue.ps1 -InputPath .\definitions.json -Format intuneget -OutputPath .\adapted.json
# Optional informational release metadata:
.\Convert-Catalogue.ps1 -InputPath .\definitions.json -Format intuneget -ReleasesPath .\releases.json -OutputPath .\adapted-with-versions.json
```

Then import the adapted JSON in the catalogue. Existing output files are not overwritten.

## HTTPS API

Enter a final HTTPS JSON URL in the catalogue and format detection is automatic, or run:

```powershell
.\Import-CatalogueApi.ps1 -ApiUrl 'https://catalogue.example.com/apps.json' -Format auto
.\Convert-Catalogue.ps1 -ApiUrl 'https://catalogue.example.com/apps.json' -OutputPath .\adapted.json
```

The example domain is illustrative. Public IntuneGet definitions:
https://raw.githubusercontent.com/ugurkocde/IntuneGet/main/lib/curated-catalog/definitions.json

Limits: 500 apps, 1 MB per file/response/store, UTF-8 JSON, HTTP 200, 15-second timeout. Only JSON/text responses; no redirects, embedded credentials, authenticated APIs, pagination or executable/archive endpoints. Obey corporate proxy policy. The adapters do not follow installer URLs.

## Finish and activate

Edit missing silent arguments, uninstall identity/arguments, file/registry/MSI detection, approved download domains and exact Authenticode publishers. Review the imported trust checkbox. Select complete applications, then **Add selected**. Tracking is on and automatic publication is off. Configure your groups and enable Auto update when ready. The existing Check ? Package ? Run updates workflow then uses the same engine.
