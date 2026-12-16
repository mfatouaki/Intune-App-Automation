# Catalogue files and API imports

Open **Add from catalogue**. **Import JSON** selects one or several files. **Import API** accepts a final HTTPS URL returning JSON metadata directly. Format detection is automatic; there is no provider selector.

## Supported data

| Input | Adapted information |
|---|---|
| Our app object, array, or `schemaVersion/apps` document | Editable configuration profiles. |
| WinGet installer metadata in JSON | Package ID, installer family, quiet switches and real MSI/registered product identity when unambiguous. |
| External declarative definitions | Supported source, command, identity and trust candidate fields. |
| Vendor version/URL JSON | Observed version, URL and SHA-256 when supplied. A version-aware feed still needs configuring. |
| Static recipe metadata | Selected unambiguous literal values; remote scripts are discarded. |

Unsupported formats need another explicit field mapping. A search-only list is not a ready packaging catalogue. WinGet YAML must be converted to JSON for catalogue import; the update engine independently reads the official YAML manifest during version discovery.

The adapters do not execute downloaded recipes or reuse their detection/uninstall scripts. Extracted constant metadata is validated by our own profile and template logic.

## Persistence and review

Imports add new entries and enrich matching entries using exact package ID, context and architecture. Existing commands, names, detection and approved trust lists are preserved; conflicts are recorded rather than silently applied. New domain/publisher candidates require explicit review.

The default view and **Export complete profiles** contain only complete entries. **Include incomplete applications** opens preparation entries with the exact missing fields. Those entries cannot be activated until completed.

Local edits and deletions survive bundled-catalogue upgrades. `state/catalogue.json` stores local changes and tombstones, rather than copying the entire bundled catalogue. Selected deployments in `apps.json` are independent snapshots.

Importing metadata does not download an installer, execute external scripts, contact Intune, enable automatic publication or activate local trust policy.

## Limits

- Up to **20,000 catalogue profiles** and **64 MB** per JSON file/API response/store.
- UTF-8 JSON; HTTPS; direct HTTP 200; `application/json`, compatible JSON media types or `text/plain`.
- **30-second** network/read timeout.
- No redirects, embedded credentials, authenticated APIs or automatic pagination.
- Executable, script and archive endpoints are rejected; installer URLs are not followed during import.
- Selected automation configurations are separately limited to 2,000 apps and 16 MB.

Corporate proxy restrictions remain applicable. Use the final direct JSON URL. Serve your own ready JSON through an approved HTTPS endpoint if you need a maintained internal catalogue.

## CLI equivalents

Run these yourself only in your approved environment:

```powershell
.\Import-AppProfile.ps1 -ProfilePath .\ready.json -EnrichExisting
.\Import-CatalogueApi.ps1 -ApiUrl 'https://catalogue.example.com/apps.json' -EnrichExisting
.\Convert-Catalogue.ps1 -InputPath .\metadata.json -OutputPath .\ready.json
```

The API URL above is an example. CLI imports preserve existing entries unless enrichment or replacement is explicitly selected. Conversion exports complete profiles by default; `-IncludeIncomplete` explicitly exports drafts.

## Activation

Select complete entries and **Add selected**. Configure your groups and review commands/detection before enabling **Auto update**. Exact signer pins remain mandatory when configured; imported metadata cannot relax them. The optional signed-WinGet policy is enabled locally in Connection, independently of imports.
