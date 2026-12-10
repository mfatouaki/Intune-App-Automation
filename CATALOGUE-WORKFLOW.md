# Catalogue workflow

## Use the application

1. Extract the entire ZIP to a short folder and open `IntuneAppAutomation.exe`.
2. Save your Entra identity in **Connection** and verify Intune read access.
3. If needed, enable the local WinGet manifest hash policy in **Connection**. It accepts unsigned installers with the verified official SHA-256; present but invalid signatures and configured signer mismatches are rejected.
4. Choose complete profiles in **Add from catalogue**.
5. **Configure** your groups, context, architecture, minimum OS, dependencies,
   icon, commands and retention.
6. **Check versions**, then **Package**. Publish separately.
7. Enable automatic publication only for chosen apps/groups. Export a scheduled
   task from **Automation** for unattended updates.

Profiles contain configuration, not installers. WinGet resolves the latest
version, URL, hash and selected manifest settings at runtime. The JSON's observed
version does not freeze future updates.

## Expanded catalogue in portable 2.2

The default catalogue now contains **5,410 complete configurations**, including
**271 new ZIP profiles** with a declared MSI/EXE entry point. Examples include
Bluebeam Revu, Autodesk Single Sign On, DisplayLink Graphics, MobaXterm and
TeamViewer Host. All additions passed source resolution against the original
cached WinGet manifests without downloading installers.

For an existing installation, use **Add from catalogue → Import JSON** and select
`catalogue/zip-added-catalogue.json`. This file contains only the 271 new complete
profiles. Reimporting skips existing IDs. Select applications and configure groups
after importing; import itself enables no tracking or deployment.

ZIP support adds eligible catalogue profiles. Corporate MST transforms, MSP
patches, licensed setup files and additional configuration files still require
their actual source metadata and administrator settings; they are not invented
to inflate the catalogue. Installer verification remains mandatory at packaging.

## Manage the catalogue

Use **New application**, **Edit**, **Delete**, **Import JSON** or **Import API**.
Local changes survive later bundled-catalogue upgrades. Deployment groups are
stored separately. There is no second profile dropdown.

The API URL must return HTTPS JSON metadata directly. Adapters convert supported
WinGet manifests and external declarative formats. Remote recipe scripts are
never imported or executed.

Incomplete metadata stays in the optional preparation area with missing fields
listed. **Export complete profiles** excludes these entries. Importing catalogue
metadata performs no installer download or Intune publication.

Build a complete-only catalogue from an existing WinGet JSONL metadata export:

```powershell
.\Build-ReadyCatalogue.ps1 -MetadataPath .\winget-manifests.jsonl
```

Results: `catalogue\ready-catalogue.json` and a separate
`catalogue\preparation-report.json`.

Convert another supported JSON format:

```powershell
.\Convert-Catalogue.ps1 -InputPath .\metadata.json -OutputPath .\ready.json
```

The default export is complete-only. `-IncludeIncomplete` explicitly exports drafts.

## Detection and custom settings

- MSI: packaging reads the verified setup's real ProductCode/ProductVersion.
- Registered EXE: generated scripts read the vendor's actual HKLM/HKCU uninstall
  entry and compare DisplayVersion.
- File/registry: use the real vendor path or version value.

Matching pre-existing installations are recognized without a wrapper marker.
Ambiguous identities or unsupported version formats fail safely. Registered
uninstall uses the vendor's quiet command or a supported family command.

Choose **fixed** commands/identity to customize a profile. WinGet **manifest**
mode refreshes applicable arguments and registered identity. Domain, family,
prerequisite and minimum-OS changes stop for review.

## Internal or licensed apps

Use GitHub releases, an HTTPS vendor JSON feed or **Local folder**. An explicit
SMB source such as `\\server\software\AccountingApp` is supported.

Place `latest.json` beside the setup:

```json
{
  "version": "2.4.0",
  "installer": "AccountingApp-2.4.0.msi",
  "sha256": "REPLACE_WITH_THE_SETUP_SHA256"
}
```

Use a relative EXE/MSI file name, exact approved signer, silent commands and real
detection. State/credentials remain local, separate from SMB installer sources.

## Retention and scheduled accounts

Local cache cleanup and Intune version retention are separate, disabled by
default, under **Configure → Cleanup**. Current, assigned and referenced Intune
apps are protected.

Save credentials and trust activation under the scheduled account. It needs
batch logon, script read/state write access, network/share/proxy access and
certificate private-key access when applicable. Import the task with **Run
whether user is logged on or not**. The GUI need not stay open.
