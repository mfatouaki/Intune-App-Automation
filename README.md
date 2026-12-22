<p align="center"><img src="docs/banner.svg" alt="Intune App Automation: Discover. Package. Publish." width="100%"></p>

<h1 align="center">Intune App Automation</h1>

<p align="center">
<a href="../../releases"><img src="https://img.shields.io/github/v/release/mfatouaki/Intune-App-Automation?include_prereleases&label=release&color=orange" alt="Latest release"></a>
<img src="https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D4" alt="Windows 10 and 11">
<img src="https://img.shields.io/badge/Microsoft%20Intune-Win32%20apps-0078D4" alt="Microsoft Intune Win32 apps">
<img src="https://img.shields.io/badge/profiles-6%2C653-2ea44f" alt="6,653 ready profiles">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-PolyForm%20Noncommercial-blue" alt="License"></a>
</p>

<p align="center"><b>Pick an app once. Every new version lands in Intune by itself: downloaded, verified, packaged and assigned to the same groups.</b></p>

<p align="center">
<a href="../../releases"><b>Download the preview</b></a> ·
<a href="https://mehdifatouaki.com/apps/intune-app-automation/"><b>User guide</b></a> ·
<a href="../../issues">Report an issue</a>
</p>

<p align="center"><img src="docs/images/applications.png" alt="Intune App Automation: applications with their source version, Intune version and status" width="900"></p>

> **Public preview (1.0.0-beta.1).** Tested end to end on a test tenant, still evolving. Start with a pilot group.

## The problem

Intune does not update third-party apps. A new 7-Zip, Notepad++ or Chrome means: find the installer, check it is genuine, build the `.intunewin`, write the detection rule, recreate the app, reassign the groups, link it to the old version. Then do it again next month, for every app.

Patching services solve this for a subscription. Scripts solve it one app at a time and break when a vendor changes something. I built this tool because I wanted that work done properly, from my own workstation, without paying per device.

## What it does

**1. Add an app in four steps.** Search 6,653 ready profiles, pick your groups, choose how much the tool may do. Nothing is downloaded or published when you save.

<p align="center"><img src="docs/images/add-groups.png" alt="Add application wizard, groups step, with a pilot group assigned as required" width="760"></p>

**2. Click Publish to Intune**, or let the scheduled task do it. For each new version the tool:

- downloads the installer from the vendor, WinGet or GitHub,
- refuses it unless its SHA-256 matches a trusted source and its signature is valid,
- builds the `.intunewin` with a real detection rule (MSI codes, file version or registry),
- publishes it as a new Win32 app that **supersedes** the old one, with the same groups, deadlines and dependencies.

**3. Users are not interrupted by surprise.** If the app is open during installation, they get one clear prompt: close and install now, or snooze within the limits you set.

<p align="center"><img src="docs/images/close-apps-prompt.png" alt="End-user prompt asking to close 7-Zip before the update, with Snooze Install and Close All and Install" width="380"></p>

**4. You see what happened.** Reporting shows what was checked, published or needs attention over 7 or 30 days, with the action to take. Optional email report after each run with changes.

<p align="center"><img src="docs/images/reporting.png" alt="Reporting page with apps checked, updates published and items needing attention" width="900"></p>

## Built for the real tenant, not the demo

- **The app was deleted by hand in Intune?** The next run notices it and publishes it again.
- **A run was cut off mid-publication?** *Repair an interrupted publish* reads Intune to confirm what really exists before writing anything again.
- **A vendor changed its installer or silent switches?** Version safety stops publication until you approve the change, and lets you block a bad version and restore earlier assignments.
- **7-Zip ships unsigned installers?** You can accept them on the official WinGet hash, an option that is off by default. A present but broken signature is always rejected.
- **App needs a runtime first?** Dependencies follow the newest published version of the prerequisite automatically.
- **Only want to patch existing installs?** *Update only* mode updates devices that already have the app, without pushing it to everyone.
- **Complex setups?** ZIP packages with a declared setup, MSI transforms (MST) and patches (MSP), local or SMB sources, x64, x86 and ARM64.

## No server, no agent, no subscription

One portable Windows app on an admin workstation. It talks to Intune through Microsoft Graph with your own App Registration (certificate or secret) and two permissions: `DeviceManagementApps.ReadWrite.All` and `Group.Read.All`. Credentials, tenant details and packages stay in a local `state` folder on your machine.

## Get started

1. Download from [Releases](../../releases):
   - **`IntuneAppAutomation-<version>.exe`**: one file, double-click it. It unpacks to `%LOCALAPPDATA%\IntuneAppAutomation\app` and keeps your settings across updates.
   - **`Intune-App-Automation-<version>.zip`**: the same app as a folder, if SmartScreen blocks the single file.
2. Check the hash against the `.sha256` file:
   ```powershell
   Get-FileHash .\IntuneAppAutomation-1.0.0-beta.1.exe -Algorithm SHA256
   ```
   The preview is not code-signed yet. If Windows shows *Windows protected your PC*, check the hash, then choose **More info → Run anyway**.
3. Create the App Registration from an elevated PowerShell in the app folder, or enter an existing one in **Connection**:
   ```powershell
   .\New-AppRegistration.ps1
   ```
4. Add an app, assign a pilot group, then **Publish to Intune**.

Requirements: Windows 10 or 11, Windows PowerShell 5.1, .NET Framework 4.8.

The [user guide](https://mehdifatouaki.com/apps/intune-app-automation/) walks through every screen, with screenshots.

## Safe by default

Automatic publication, cleanup of old versions, user prompts and email are all **off** until you turn them on. New apps start in *Check only*. Saving, previewing or exporting never publishes or sends anything.

## Documentation

- [User guide with screenshots](https://mehdifatouaki.com/apps/intune-app-automation/)
- [Interface](docs/INTERFACE.md) · [Profiles](docs/PROFILE-GUIDE.md) · [Advanced settings](docs/ADVANCED-SETTINGS.md) · [Packaging and version safety](docs/PACKAGING-SAFETY.md)
- [Reporting and email](docs/REPORTING.md) · [User prompt](docs/USER-EXPERIENCE.md) · [Catalogue](docs/CATALOGUE-WORKFLOW.md) · [JSON/API imports](docs/API-IMPORT.md)
- [Test checklist](docs/TEST-CHECKLIST.md) · [Changelog](CHANGELOG.md) · [Code signing and privacy policy](docs/CODE-SIGNING.md)

## Feedback

This is a preview and your feedback shapes 1.0. Open an [issue](../../issues) with what you tried and what happened. In the app, **About → Copy details** copies your version and environment, without tenant or credential data.

## License

[PolyForm Noncommercial 1.0.0](LICENSE): free for personal, study, hobby, charity, educational and other noncommercial use. Commercial use needs a separate licence from the author. Bundled third-party components keep their own licences ([notices](THIRD-PARTY-NOTICES.md)).

Built by [Mehdi Fatouaki](https://mehdifatouaki.com), Modern Workplace and Intune engineer.
