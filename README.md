![Intune App Automation](docs/banner.svg)

# Intune App Automation

![Version](https://img.shields.io/badge/version-1.0.0--beta.1-orange) ![Platform](https://img.shields.io/badge/platform-Windows-0078D4) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![License](https://img.shields.io/badge/license-PolyForm%20Noncommercial-lightgrey)

**Keep third-party apps up to date in Microsoft Intune — without paying for a patching service or writing a script per application.**

Intune does not update Chrome, 7-Zip, Notepad++ or Zoom on its own. Every new version means downloading the installer, wrapping it as `.intunewin`, writing detection rules and re-assigning groups. Intune App Automation does all of that for you: configure an application once, and every later version is discovered, verified, packaged and published with the same settings.

![Intune App Automation main window](docs/interface-dark.png)

## How it works

```mermaid
flowchart LR
    A[Vendor / WinGet / GitHub<br/>new version] --> B[Download &<br/>verify SHA-256 + signature]
    B --> C[Package<br/>.intunewin + detection]
    C --> D[Publish to Intune<br/>same groups & settings]
    D --> E[Devices update]
```

No device agent, no server, no installation: one folder on an admin workstation.

## Why use it

| | Intune App Automation | Patch My PC | IntuneGet | Intune App Factory |
|---|---|---|---|---|
| **Cost** | Free (non-commercial) | Paid subscription | Free, open source | Free, open source |
| **What you run** | Portable Windows app | Cloud service + console | Web app | Azure DevOps pipeline |
| **Ready catalogue** | 5,410 profiles | Curated catalogue | WinGet | Your own manifests |
| **Setup** | Extract a ZIP | Account and onboarding | Sign in | Pipelines, storage, agents |

## Features

| | |
|---|---|
| **Guided interface** | Add an application in four steps. One management choice per app: Paused, Check only or Automatic. Windows, light and dark appearance. |
| **5,410 ready profiles** | Searchable catalogue of complete configurations (silent switches, detection, signer policy), including 271 ZIP profiles. |
| **Vendor-direct sources** | WinGet, GitHub releases, vendor JSON feeds with published checksums, local/SMB folders. |
| **Verified installers** | Mandatory SHA-256 from a trusted source, Authenticode signature check, approved download hosts. |
| **Real detection** | MSI product/upgrade codes, file versions or vendor registry entries — installations made before this tool are detected too. |
| **Complex packaging** | ZIP with a declared setup, local/SMB additional files, MSI transforms (MST) and patches (MSP). |
| **Version safety** | Stop on critical profile changes, block bad versions, preview and restore previous assignments. |
| **Update only** | Patch devices that already have the app, without pushing it to everyone. |
| **Postpone while running** | Installation is retried later (exit 1618) when the app is open. |
| **Assignments** | Groups, intents, notifications, deadlines, restart grace periods, dependencies, minimum OS, architecture (x64, x86, ARM64). |
| **Tracked dependencies** | Pick a configured application as a dependency; Automatic apps follow its newest published version. |
| **Retention** | Optional cleanup of old local packages and old Intune versions. |
| **Reporting** | 7/30-day history, confirmed publications, issues and actions, HTML/CSV export. Microsoft 365 email is optional and off by default. |
| **Unattended runs** | Task Scheduler export, certificate or secret authentication, optional Teams report. |
| **Optional user notifications** | Close All and Install / Snooze prompt with deferral limits. Off by default. The prompt component is included; sign it with your own certificate if your policy requires signed binaries. |

## Download

Two downloads are available on [Releases](../../releases), each with a `.sha256` file:

- **`IntuneAppAutomation-<version>.exe`**: one file. Double-click it; it unpacks itself to `%LOCALAPPDATA%\IntuneAppAutomation\app` and keeps your `apps.json` and `state` there across updates.
- **`Intune-App-Automation-<version>.zip`**: extract it to a short folder such as `C:\IntuneUpdates` and run `IntuneAppAutomation.exe`. Use this if SmartScreen blocks the single file or if you want to see every file.

```powershell
Get-FileHash .\IntuneAppAutomation-1.0.0-beta.1.exe -Algorithm SHA256
```

Requirements: Windows 10/11, Windows PowerShell 5.1, .NET Framework 4.8.

## Quick start

1. **Create the App Registration** — from an elevated PowerShell, in the extracted folder:
   ```powershell
   .\New-AppRegistration.ps1
   ```
   It creates a non-exportable certificate and an app with only **DeviceManagementApps.ReadWrite.All** and **Group.Read.All**, grants administrator consent and fills in the connection settings. Run it with an account allowed to consent to application permissions.
2. **Connect** — open **Connection** and verify the connection. To use an existing App Registration instead, enter its tenant ID, client ID and certificate thumbprint (or a client secret).
3. **Add an application** — search the catalogue or create a custom app. New apps start in **Check only**; nothing is downloaded or published when you save.
4. **Choose groups** — **Automatic** needs at least one included group.
5. **Check for updates** — reads source versions and compares them with Intune. No installer is downloaded.
6. **Publish to Intune** — downloads, verifies, packages and publishes the apps set to **Automatic**.

Test in a pilot group first: see the [test checklist](docs/TEST-CHECKLIST.md).

## Security

- Every installer must match a SHA-256 from a trusted source; a present but invalid Windows signature is always rejected.
- Vendors that ship unsigned installers (such as 7-Zip) can be accepted on the official WinGet hash — an option that is **off** by default and can only be enabled locally.
- Configured exact signer names are always enforced.
- Automatic publication, cleanup and email are **off** by default.
- Credentials, tenant IDs and packages stay on your machine, in the local `state` folder. Never share or commit it.

## Documentation

- [User guide with screenshots](https://mehdifatouaki.com/posts/intune-app-automation-guide/) — the full workflow, step by step
- [Interface guide](docs/INTERFACE.md) — adding apps, management modes, connection status and appearance
- [Profile guide](docs/PROFILE-GUIDE.md) — add or customise applications, internal and licensed software
- [Advanced settings](docs/ADVANCED-SETTINGS.md) — architecture, detection, commands, retention
- [Packaging and version safety](docs/PACKAGING-SAFETY.md) — ZIP/MST/MSP, profile reviews and rollback
- [Reporting and email](docs/REPORTING.md) — HTML/CSV, health and Microsoft 365 email
- [User notifications](docs/USER-EXPERIENCE.md) — build, policy and deferrals
- [Catalogue workflow](docs/CATALOGUE-WORKFLOW.md) and [JSON/API imports](docs/API-IMPORT.md)
- [Test checklist](docs/TEST-CHECKLIST.md) — validate in a test tenant before production
- [Changelog](CHANGELOG.md)

## Upgrading

Back up `apps.json` and the `state` folder, extract the new version to a new folder, then copy both back under the same Windows account.

## Support

Report a problem or suggest an improvement in [Issues](../../issues). In the app, **About → Copy details** copies your version and environment (no tenant or credential data) to paste into the issue.

## License

[PolyForm Noncommercial 1.0.0](LICENSE) — free for non-commercial use. Commercial use or resale requires written permission from the author. Bundled third-party components keep their own licences ([notices](THIRD-PARTY-NOTICES.md)).

© 2026 Mehdi Fatouaki
