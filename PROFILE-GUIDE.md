# Add an application once, automate future updates

The console and scheduled worker use the same `apps.json`. Application profiles are data, not separate PowerShell scripts. The delivery's `profiles` folder contains 34 self-contained configured profiles exported from the enterprise catalogue. Configuration completeness does not certify every vendor's current installer.

## Add a known app

Choose **Add from catalogue**. Add, edit, delete or import application metadata there. Imports stay in the catalogue, including incomplete entries; they do not activate tracking or publication. Select complete entries and click **Add selected** to create deployment configurations. Existing applications, credentials and groups are preserved. Catalogue changes do not silently rewrite previously configured deployment snapshots.

Choose **Configure**, set your Intune groups and deployment intents, and enable automatic publication when appropriate. **Check versions** reads the source. **Package** downloads and verifies the installer. **Publish** creates a newer Intune Win32 version with supersedence and your assignments. Scheduled Publish runs reuse that configuration. Intune performs installation on devices.

Command-line import is also available:

```powershell
.\Import-AppProfile.ps1 -ProfilePath .\profiles\notepad.json
```

## Add your own app

Copy an existing profile, or start with [vendor-catalogue.json](examples/vendor-catalogue.json) for an MSI and [apps-notepad-ready.json](examples/apps-notepad-ready.json) for a GitHub-hosted EXE. A file can contain one application object or an `apps` array. Replace the identity, source, commands, detection and approved domains/publishers. Import it through the same button. No script edits are required for supported settings.

MSI profiles can use Product Code detection with `productCode: "auto"`; the engine reads the actual Product Code from each downloaded MSI. EXEs need vendor-specific silent install and uninstall commands plus file or registry version detection. A source URL and an installation command alone cannot describe an EXE's uninstall and detection behaviour.

## Select an installer from a vendor catalogue

Supported sources are WinGet IDs, official GitHub repositories, HTTPS JSON feeds, compatible Evergreen JSON endpoints and local feeds. A version feed must expose a numeric version and a download URL. Every package also needs a trusted upstream SHA-256 and an approved Authenticode publisher.

For a JSON array, specify exact installer filters. If the array is nested, set `itemsPath`; leave it blank for a root array. Field names and filter values match the feed's actual data. The following is an illustrative source configuration, not a live vendor endpoint:

```json
{
  "type": "json",
  "url": "https://vendor.example.com/releases.json",
  "itemsPath": "installers",
  "select": { "Architecture": "x64", "Scope": "machine", "Channel": "stable" },
  "versionField": "Version",
  "urlField": "URI",
  "hashField": "SHA256"
}
```

The resolver requires exactly one match. It does not guess between machine/user, stable/beta or MSI/EXE variants. Use the editor's JSON filter field to adjust the selector if a source changes.

`type: "evergreen"` uses this same JSON resolver; set the URL, fields and filters to match the chosen endpoint. It does not install or execute the Evergreen PowerShell module. Some Evergreen entries lack a trusted checksum: those entries can expose versions but cannot be packaged through this path until a suitable trusted hash source is supplied. There is no promise that every Evergreen entry is immediately usable.

## Explicit alternate sources

An application may contain up to three `fallbackSources` with the same shape as `source`, e.g. a WinGet ID backed up by the publisher's official GitHub release:

```json
"fallbackSources": [
  {
    "type": "github",
    "url": "https://github.com/notepad-plus-plus/notepad-plus-plus",
    "assetPattern": "npp.*.Installer.x64.exe"
  }
]
```

Configure only sources for the same product, installer type and installation context. Alternatives reuse the application's approved publishers, download domains, install commands and detection. Temporary metadata failures and eligible missing-source errors permit fallback; hash, signature, identity or installer ambiguity errors do not. HTTP 403 policy blocks are not bypassed. The editor preserves alternate-source settings; edit their list in JSON when necessary.

## What was taken from the evaluated tools

- WinGet: catalogue-backed version, installer selection and manifest checksums.
- Evergreen: publisher-oriented metadata discovery, adapted through declarative JSON field selection.
- RuckZuck: reusable packaging-profile concept. Its downloaded scripts are not imported or executed; automatic RuckZuck API ingestion is not implemented here.
- IntuneGet: separation of discovery, packaging and publication, per-app update settings, group assignments and supersedence. Its expired catalogue and private QA infrastructure are not dependencies of this tool.

This revision uses the existing PowerShell/Graph engine and original adapter code; it does not embed the evaluated applications' source code. PSADT remains disabled in this simple update worker; the separate PSADT-JSON package remains independently usable.

## Generated detection

The JSON `detection` object describes real vendor installation identity, so already-installed software is recognised without an automation marker. Choose:

- `msi`: a real Product Code plus version; `auto` reads that identity during later packaging.
- `registry`: the vendor's version key and value; an anchored installed-product name pattern can search standard uninstall registrations.
- `file`: the actual installed binary and its version resource.

`detectionOutput: "script"` is the default. The generated PowerShell script outputs detection only when the installed version is at least the packaged version. `detectionOutput: "native"` generates an Intune MSI, registry or file rule. Native file rules compare FileVersion; script detection also supports ProductVersion/numeric resource fallbacks. An anchored registry search uses script detection even with native selected. User context uses user installation identity; do not use machine-only paths for it.

The tool generates detection from this metadata, not from foreign scripts. A missing identity cannot be reliably invented from an installer URL. The catalogue lists it as missing until you supply it.
