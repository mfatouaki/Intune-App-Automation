![Intune App Automation](docs/banner.svg)

# Intune App Automation

**Package and publish third-party application updates to Microsoft Intune — automatically, from a portable Windows app.**

Configure an application once. Every later version is discovered, downloaded, verified, packaged as `.intunewin` and published to your Intune groups with the same settings.

![Intune App Automation main window](docs/screenshot.png)

![Version](https://img.shields.io/badge/version-2.2-0078D4) ![Platform](https://img.shields.io/badge/platform-Windows-0078D4) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![License](https://img.shields.io/badge/license-PolyForm%20Noncommercial-lightgrey)

## Features

| | |
|---|---|
| **5,410 ready profiles** | Searchable catalogue of complete configurations (silent switches, detection, signer policy), including 271 additional ZIP profiles. |
| **Vendor-direct sources** | WinGet, GitHub releases, vendor JSON feeds with published checksums, local/SMB folders. Firefox and Azure Storage Explorer update straight from the vendor. |
| **Verified installers** | Mandatory SHA-256 from a trusted source, Authenticode signature check, approved download hosts. |
| **Real detection** | MSI product/upgrade codes, file versions or vendor registry entries — also detects installations made before this tool. |
| **Complex packaging** | ZIP with a declared setup, local/SMB additional files, MSI transforms and MSP patches. |
| **Version safety** | Stop on critical profile changes, block bad versions, preview and restore previous tracked assignments. |
| **Update only** | Patch devices that already have the app, without pushing it to everyone. |
| **Postpone while running** | Installation is retried later (exit 1618) when the app is open. |
| **Assignments** | Groups, intents, notifications, deadlines, restart grace periods, dependencies, minimum OS, architecture (x64, x86, ARM64). |
| **Retention** | Optional cleanup of old local packages and old Intune versions. |
| **Unattended runs** | Task Scheduler export, certificate or secret authentication, optional Teams report. |

No device agent, no server, no installation: one folder on an admin workstation.

## Download

Extract **`Intune-App-Automation-Portable-2.2-UI-Trust-Fix.zip`** to a short folder such as `C:\IntuneUpdates` and run `IntuneAppAutomation.exe`. Close the previous console before replacing its files. The complete catalogue is included.

This portable delivery reuses the existing thin EXE launcher with the updated 2.2 scripts. Its Windows file version remains 2.0.0.0; no new EXE was compiled. `Start-IntuneAutomation.cmd` is the script entry point.

Requirements: Windows 10/11, Windows PowerShell 5.1, .NET Framework 4.8.

## Quick start

1. **Connect** — open **Connection** and enter your tenant ID, client ID and a certificate or client secret.
   To create the App Registration in one step, run from an elevated PowerShell:
   ```powershell
   .\New-AppRegistration.ps1
   ```
   It creates a non-exportable certificate and an app with only **DeviceManagementApps.ReadWrite.All** and **Group.Read.All** (admin consent).
2. **Add from catalogue** — search and select applications.
3. **Configure** — choose groups, intent and notifications.
4. **Check versions** — reads sources only; nothing is downloaded.
5. **Package** — downloads, verifies and builds the `.intunewin`; nothing is published.
6. **Run updates** — publishes to Intune. Enable **Auto update** per application for scheduled runs.

## Security

- Installers require a SHA-256 from an approved source. Under the optional WinGet manifest hash policy, unsigned installers are accepted when the downloaded artifact matches the independently resolved official manifest. Present but invalid Windows signatures are rejected.
- Configured exact signer names remain mandatory, including for WinGet. Other providers and local/SMB feeds still require valid signatures from their approved signers.
- The optional WinGet manifest hash policy is **off** by default and can only be enabled locally (**Connection → Installer verification**). Existing settings are preserved; the legacy JSON names `wingetSigned` and `wingetSignedInstallers` remain compatible.
- Automatic publication and both cleanup policies are **off** by default.
- Credentials, tenant IDs and packages stay in the local `state` folder — never commit it.

## Documentation

- [Profile guide](PROFILE-GUIDE.md) — add or customise applications, internal and licensed software
- [Advanced settings](ADVANCED-SETTINGS.md) — architecture, detection, commands, retention
- [Packaging and version safety](PACKAGING-SAFETY.md) — ZIP/MST/MSP, profile reviews and assignment rollback
- [Local validation](LOCAL-VALIDATION.md) — tested scope and remaining live checks for version 2.2
- [Catalogue workflow](CATALOGUE-WORKFLOW.md) and [JSON/API imports](API-IMPORT.md)
- [Test checklist](TEST-CHECKLIST.md) — validate in a test tenant before production
- [Release notes](RELEASE-NOTES.md)

## Upgrading

Back up `apps.json` and the `state` folder, extract the new version to a new folder, then copy both back under the same Windows account.

Version 2.2 was checked locally using our WPF application, inert metadata files and simulated Graph responses. All 271 additional profiles passed the actual source resolver against original cached WinGet YAML. Live Intune tests, third-party installer execution and downloads were excluded from this validation. Validate actual packaging, publication and deployment in your own test environment before production.

## License

[PolyForm Noncommercial 1.0.0](LICENSE) — free for non-commercial use. Commercial use or resale requires written permission from the author. Bundled third-party components keep their own licences ([notices](THIRD-PARTY-NOTICES.md)).

© 2026 Mehdi Fatouaki
