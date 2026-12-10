![Intune App Automation](docs/banner.svg)

# Intune App Automation

![Version](https://img.shields.io/badge/version-2.2-0078D4) ![Platform](https://img.shields.io/badge/platform-Windows-0078D4) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![License](https://img.shields.io/badge/license-PolyForm%20Noncommercial-lightgrey)

**Keep third-party apps up to date in Microsoft Intune — without paying for a patching service or writing a script per application.**

Intune does not update Chrome, 7-Zip, Notepad++ or Zoom on its own. Every new version means downloading the installer, wrapping it as `.intunewin`, writing detection rules and re-assigning groups. Intune App Automation does all of that for you: configure an application once, and every later version is discovered, verified, packaged and published with the same settings.

![Intune App Automation main window](docs/screenshot.png)

## How it works

```mermaid
flowchart LR
    A[Vendor / WinGet / GitHub<br/>new version] --> B[Download &<br/>verify SHA-256 + signature]
    B --> C[Package<br/>.intunewin + detection]
    C --> D[Publish to Intune<br/>same groups & settings]
    D --> E[Devices update]
```

## Why use it

| | Intune App Automation | Patch My PC | IntuneGet | Intune App Factory |
|---|---|---|---|---|
| **Cost** | Free (non-commercial) | Paid subscription | Free, open source | Free, open source |
| **What you run** | Portable Windows app | Cloud service + console | Web app | Azure DevOps pipeline |
| **Ready catalogue** | 5,410 profiles | Curated catalogue | WinGet | Your own manifests |
| **Setup** | Extract a ZIP | Account and onboarding | Sign in | Pipelines, storage, agents |

What you get:
- **5,410 ready-to-deploy profiles** — silent switches, detection rules and signer policy already filled in.
- **Verified installers** — SHA-256 from a trusted source and Windows signature check before anything reaches Intune.
- **Real detection** — MSI codes, file versions or registry entries; installations made before the tool are detected too.
- **Safe rollouts** — update only devices that already have the app, postpone while the app is open, block a bad version and roll assignments back.
- **Complex packages** — ZIP archives, MSI transforms (MST), patches (MSP) and additional files.
- **Hands-off** — scheduled runs with certificate authentication and an optional Teams report.

No device agent, no server, no installation: one folder on an admin workstation.

## Download

Download the latest ZIP from [Releases](../../releases), extract it to a short folder such as `C:\IntuneUpdates` and run `IntuneAppAutomation.exe`.

Requirements: Windows 10/11, Windows PowerShell 5.1, .NET Framework 4.8.

## Quick start

1. **Connect** — open **Connection** and enter your tenant ID, client ID and a certificate or client secret.
   To create the App Registration in one step, run from an elevated PowerShell:
   ```powershell
   .\New-AppRegistration.ps1
   ```
   It creates a non-exportable certificate and an app with only **DeviceManagementApps.ReadWrite.All** and **Group.Read.All**.
2. **Add from catalogue** — search and select applications.
3. **Configure** — choose groups, intent and notifications.
4. **Check versions** — reads sources only; nothing is downloaded.
5. **Package** — downloads, verifies and builds the `.intunewin`; nothing is published.
6. **Run updates** — publishes to Intune. Enable **Auto update** per application for scheduled runs.

Test in a pilot group first: see the [test checklist](docs/TEST-CHECKLIST.md).

## Security

- Every installer must match a SHA-256 from a trusted source; a present but invalid Windows signature is always rejected.
- Vendors that ship unsigned installers (such as 7-Zip) can be accepted on the official WinGet hash — an option that is **off** by default.
- Automatic publication and cleanup are **off** by default.
- Credentials and tenant data stay on your machine, in the local `state` folder.

## Documentation

- [Profile guide](docs/PROFILE-GUIDE.md) — add or customise applications, internal and licensed software
- [Advanced settings](docs/ADVANCED-SETTINGS.md) — architecture, detection, commands, retention
- [Packaging and version safety](docs/PACKAGING-SAFETY.md) — ZIP/MST/MSP, profile reviews and rollback
- [Catalogue workflow](docs/CATALOGUE-WORKFLOW.md) and [JSON/API imports](docs/API-IMPORT.md)
- [Test checklist](docs/TEST-CHECKLIST.md) and [validation scope](docs/LOCAL-VALIDATION.md)
- [Changelog](CHANGELOG.md)

## Upgrading

Back up `apps.json` and the `state` folder, extract the new version to a new folder, then copy both back under the same Windows account.

## License

[PolyForm Noncommercial 1.0.0](LICENSE) — free for non-commercial use. Commercial use or resale requires written permission from the author. Bundled third-party components keep their own licences ([notices](THIRD-PARTY-NOTICES.md)).

© 2026 Mehdi Fatouaki
