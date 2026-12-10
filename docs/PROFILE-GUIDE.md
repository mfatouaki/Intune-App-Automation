# Configure once, automate later updates

Application profiles are JSON data. The console and scheduled engine use the same selected configurations in `apps.json`. The bundled [ready catalogue](../catalogue/ready-catalogue.json) contains 5,139 complete configurations, independently of your deployment settings.

## Add or change an application

Open **Add from catalogue**. Create, edit, delete or import profiles there; select complete entries and choose **Add selected**. Choose **Configure** on an existing selected application to change its automation settings. Imported catalogue changes do not silently rewrite existing deployments.

One file per app, an array, or `{ "schemaVersion": 1, "apps": [...] }` all work. No separate profile dropdown or per-app PowerShell script is needed.

The required information is:

- Stable local ID, name, publisher, installation context and architecture.
- A source that exposes a comparable version, a setup URL/file and SHA-256.
- Silent installation and uninstall strategy.
- Real installed-product detection.
- Approved download domains and exact signers, or the explicitly activated signed-WinGet policy for its eligible primary source.

Select groups and required/available/uninstall intents separately. Tracking, automatic publication and retention are independent switches.

## Dynamic WinGet profiles

A WinGet ID resolves the current Microsoft index version, then its official installer manifest. Architecture, context, installer family and locale select exactly one applicable installer. Conflicting variants stop for review.

In Packaging, **manifest** arguments refresh from the chosen official manifest. Supported family defaults apply when the manifest omits standard quiet switches. Switch to **fixed** to enter your custom arguments. Registered identity can likewise follow the manifest or use a fixed real vendor identity.

Changes to approved download domains, installer family, prerequisites or minimum Windows requirements require review. Resolved commands and identity are recorded in the release; changed settings prevent reuse of incompatible cached packages.

The JSON's recorded catalogue version is informational. It does not pin the next update to an old download URL.

## Detection of pre-existing installations

| Method | Identity and comparison |
|---|---|
| MSI | Packaging extracts the verified setup's actual ProductCode and ProductVersion. Native Intune detection can use that identity. |
| Registered EXE | Our generated script reads the vendor's standard HKLM/HKCU uninstall entries, matching an exact product key/name and optional publisher. It compares DisplayVersion. |
| File | Reads the actual installed binary's version resource. |
| Registry | Reads a real vendor version key/value, or a configured anchored product-name search. |

The source release version and the installed-product version may differ. Manifest-declared DisplayVersion or the actual MSI ProductVersion supplies the detection target when available. They are recorded separately from the source version. Numeric versions must be comparable; ambiguous product matches fail safely.

`detectionOutput: "native"` selects supported native Intune rules. Registered-product searches use generated PowerShell scripts. Detection does not depend on a private installation marker. User-context profiles must identify the user's installation, rather than a machine-only location.

Registered uninstall resolves the real vendor uninstall command. It uses QuietUninstallString, a real MSI GUID, or an explicitly supported silent family strategy. Generic shell launchers and paths outside the configured installation context are rejected. Other EXEs need their exact uninstall path and arguments.

## Vendor JSON and GitHub sources

For an HTTPS JSON feed, specify the actual fields and exact selectors:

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

The URL above is illustrative. An empty `itemsPath` selects a root array. Exactly one installer must match. A fixed download URL or arbitrary HTML page alone is insufficient.

GitHub sources use the configured official repository, release asset pattern and its trusted checksum/digest. Declare allowed installer hosts and exact approved publishers.

## Local or SMB source

Place the entitled/internal setup in a dedicated folder such as `\\server\software\AccountingApp`, with `latest.json`:

```json
{
  "version": "2.4.0",
  "installer": "AccountingApp-2.4.0.msi",
  "sha256": "REPLACE_WITH_THE_ACTUAL_64_CHARACTER_SHA256"
}
```

Use a relative filename of the configured type, exact approved signer, silent commands and real detection. ZIP and MSP sources use their matching package mode in [Packaging and version safety](PACKAGING-SAFETY.md). The task account must read the share. State and credentials stay in a separate local folder. The older `appforge-update.json` filename remains supported for existing configurations.

## Alternate sources

Up to three explicit `fallbackSources` may describe the same product and context. Temporary eligible metadata failures may use a fallback. Hash, signature, identity or installer ambiguity failures do not. Policy HTTP 403 blocks are not bypassed.

Fallbacks require exact signer pins. Manifest-driven settings require the primary official WinGet source; using a fallback with such settings stops for review. Use a reviewed fixed configuration when you need multiple providers.

## Additions without downloading installers

`Build-ReadyCatalogue.ps1` prepares complete-only profiles from an existing WinGet JSONL metadata export. `Convert-Catalogue.ps1` adapts supported JSON and exports complete profiles by default. Unresolved metadata is kept separately. These utilities are available for your own controlled validation environment; they were not executed during final assembly.

Configuration completeness does not prove vendor installer behaviour or an Authenticode signature. These are verified during real packaging and your deployment validation.
