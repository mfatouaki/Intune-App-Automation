# Intune App Automation (Preview)

> **Status: under active development.** This project is not yet stable. Behavior and configuration may change between commits. Validate it in a test environment before any production use.

PowerShell and WPF tool that keeps third-party Win32 apps up to date in Microsoft Intune. It checks vendor sources for new versions, downloads and verifies the installer, packages it as a Win32 app and publishes it through Microsoft Graph with supersedence and your group assignments. Intune installs it on devices; there is no device agent.

The catalogue is not fixed. The 34 included profiles are working examples. You add your own apps with **Import JSON** (one profile) or in bulk from an HTTPS API with `Import-CatalogueApi.ps1`. See [API-IMPORT.md](API-IMPORT.md) and [PROFILE-GUIDE.md](PROFILE-GUIDE.md).

<img width="1120" height="760" alt="image" src="https://github.com/user-attachments/assets/52ee42bb-f1b5-40c1-b8bb-ccff0d6da451" />
<br><sub>Console: apps, versions and one-click updates</sub>

<img width="846" height="563" alt="image" src="https://github.com/user-attachments/assets/3504b210-b53a-46d1-9ead-7a524cb1137b" />
<br><sub>Windows Task Scheduler: runs the same updates without the console</sub>

<img width="1007" height="710" alt="image" src="https://github.com/user-attachments/assets/ee9ffdf9-537a-4251-8779-443dda1f5369" />
<br><sub>Intune: the app published and assigned by the tool</sub>

## About this repository

This repository holds everything needed to run the tool: the update engine (`engine/`, `lib/`), the WPF console (`console/`), the launcher (`launcher/`), 34 example application profiles (`profiles/`), the catalogue, examples and tests. 

**Third-party tools are included** in `engine/tools` so the tool works after a clone, with no extra download:

| Tool | Version | Folder |
| --- | --- | --- |
| PSAppDeployToolkit | 4.1.8 | `engine/tools/PSADT` |
| Microsoft.Graph.Authentication module | 2.25.0 | `engine/tools/PowerShellModules` |
| Microsoft Win32 Content Prep Tool | 1.8.7 | `engine/tools/IntuneWinAppUtil.exe` |

They belong to their authors and keep their own licenses. See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

The code written for this project is under the [MIT License](LICENSE). The MIT License does not cover the third-party tools above. Expected versions and SHA-256 hashes are in `engine/tools/dependencies.json`.

`IntuneAppAutomation.exe` (the launcher, built from `launcher/Program.cs`) is included.

Connection values in `apps.json` are placeholders. The rest of this page is the application's own documentation.

**Portable Windows application, version 1.7.** Clone this repository (or download it as a ZIP) into a short local folder, such as `C:\IntuneUpdates`, and launch **IntuneAppAutomation.exe**. No installation, npm or web server. One configuration file: **apps.json**; no device agent.

The EXE is a native launcher for the English WPF interface and PowerShell update engine. Keep the whole folder together: the EXE alone is not the application. Windows PowerShell 5.1 and .NET Framework 4.8 with Windows desktop components are required. The launcher runs as your current account and respects PowerShell execution policy.

Quick workflow:

1. **Connection:** enter tenant/client IDs and a certificate or secret, then **Verify connection** and **Read groups**.
2. **Applications:** add a configured catalogue application or **Import JSON**.
3. **Configure → Deployment:** choose groups by name and their required/available/uninstall intent. Use Packaging for custom commands and detection.
4. **Check versions** discovers releases; **Package** downloads and packages. Turn on **Auto update** and use **Run updates** to publish to your selected groups.
5. **Automation:** export a scheduled task to run that same workflow when the console is closed.

The application list shows the latest known source version, confirmed Intune version and last result. Errors preserve the last known versions. **Activity** provides operation details. A source-only check does not confirm an Intune version.

Drag the blue divider between the application list and details to resize them. The list reserves enough space for two application rows. At small window sizes, the page scrolls to keep actions accessible. Columns can also be resized. Appearance uses Windows 11-style blue accents with charcoal dark surfaces or grey/white light surfaces.

New: **Import JSON** imports editable catalogue metadata, and the delivery includes one JSON file per configured app in `profiles`. JSON catalogue feeds support exact installer selection and explicit alternate sources. See [the application profile guide](PROFILE-GUIDE.md).

**Unified catalogue:** add, edit, delete and import apps in **Add from catalogue**. JSON and HTTPS JSON adapters support our profiles, WinGet installer metadata and IntuneGet definitions. Incomplete entries show their missing settings. Only complete entries can be selected for automation. See [API and adapter instructions](API-IMPORT.md). Imports never download or run installers.

**Customisation:** architecture, minimum Windows version, icon, dependencies, restart behaviour are available in Configure → Advanced. Separate local and Intune retention policies are in Configure → Cleanup; both are disabled by default. See [advanced settings](ADVANCED-SETTINGS.md). Appearance offers Windows / Dark / Light.

**Detection:** generated native Intune rules or PowerShell scripts use real MSI, registry or file identities, including pre-existing installations. No foreign scripts or wrapper markers are required. See [profile settings](PROFILE-GUIDE.md).

The script reads an update source, compares its version with the actual version published in Intune, downloads and verifies a newer installer, packages it, and publishes a new Win32 app with supersedence and your group assignments. Intune handles installation on devices.

## Configure once

1. Put the whole folder in a short local path, such as `C:\IntuneUpdates`.
2. In `apps.json`, enter your App Registration tenant/client IDs and certificate thumbprint. Give the App Registration Microsoft Graph **Application** permissions `DeviceManagementApps.ReadWrite.All` and `Group.Read.All`, with admin consent.
3. Set an app's `enabled` to `true`. Select a complete catalogue application, or create/edit/import your own JSON metadata. For an app already in Intune, set `intuneAppId` to its exact Win32 application ID. The name, publisher and System/User context must match; `name` and `publisher` can override profile display metadata.
4. Enter your group IDs and intents (`required`, `available`, `uninstall`; optional `exclude: true`).

## Open the application

Double-click **IntuneAppAutomation.exe** in the application folder. **Start-IntuneAutomation.cmd** remains an alternative launcher. Use a short path such as `C:\IntuneUpdates`; startup checks the complete runtime inventory and rejects paths that are too long. Follow your organization's script signing policy.

Use the sidebar to switch between Applications, Connection, Activity and Automation. **Track** and **Auto update** toggles save immediately. Choose groups with **Configure** before enabling automatic publication. Main actions are **Check versions**, **Package** and **Run updates**; comparison and reconciliation are under **More**. Controls are disabled when an operation is running or their selection requirements are unmet.

The dark console uses a blue accent, consistent action heights and matching catalogue/configuration windows. Turning on Auto update without an assigned group opens Deployment setup. Select a group and save to finish activation. Enabling automatic updates also turns tracking on. Without an automatic application and an included group, Run updates is disabled; Package remains available for manual preparation. Assignment IDs, intents and exclusions can be edited in the deployment grid.

- **Applications:** choose **Add from catalogue**, search, then select one or several configured applications with Ctrl/Shift and click **Add selected**. They are enabled for source checks and packaging, with automatic publication off. Use **Configure** to set your groups, an existing Intune app ID and automatic publication. **Custom app** creates a catalogue entry using the same editor. IDs remain stable after creation.
- **Connection:** enter App Registration settings and, if needed, a client secret. Verify/read buttons validate and save the visible form and secret before starting; a separate Save click is optional. Read groups to populate the named group picker in Configure. Each operation opens its own authenticated process; the status shows the last successful read, not a permanent connection.
- **Activity:** view update versions, package results and errors; selecting a result displays its details. Operations run separately from the interface. The console waits for a current operation to finish before closing.
- **Automation:** export a scheduled task XML and import it through Windows Task Scheduler. Enter the dedicated account's password in Task Scheduler, and save any client secret under that same account. The console itself does not register or enable a scheduled task.

The console edits the same JSON used by the scheduled script. **Check sources** does not contact Intune. **Compare with Intune** is read-only. **Download and package** does not publish. **Publish updates** only publishes enabled apps with `autoPublish=true`. **Reconcile publication** verifies an uncertain earlier operation through Graph reads. Removing an app from the configuration stops future processing; it does not remove deployed Intune applications.

`state/catalogue.json` is the editable catalogue. `apps.json` contains selected deployment snapshots. Catalogue edits/imports/deletions preserve deployed application settings. Use Configure to change an existing deployment. Legacy profile references are materialised when opening the console and saved as editable settings on the next configuration save.

## Catalogue

[catalogue/apps.json](catalogue/apps.json) contains the 100 approved application entries. **34 include packaging configurations**, including Chrome, Edge, Firefox, Adobe Reader, Notepad++, 7-Zip, Webex, Zoom, PuTTY, PowerShell, Git, VS Code and others. A configuration includes its source, install/uninstall commands, version detection and download trust rules. The other 66 entries require source or vendor setup and cannot be activated from the catalogue. The default view shows every entry with its missing settings. Uncheck **Include incomplete applications** to show only complete entries.

Some public sources can be blocked by a proxy. Some commercial/VPN applications also require entitled installers. The 34 configurations passed engine validation; this is not a claim that all 34 installers have been downloaded or installed. Only specific workflows documented in validation reports were exercised end to end. Runtime signature/hash checks remain mandatory, and source changes can require updating a profile.

WinGet profiles use the current Microsoft index for version discovery, then retrieve the matching public manifest and its checksum. The catalogue's recorded version is informational; it does not pin future updates. GitHub profiles use the selected official repository and release asset. Allow the required source hosts through your organization's approved proxy policy. No blocked source is bypassed.

Catalogue additions preserve your saved connection and existing app settings. A repeated import retains the existing application. To extend the catalogue, add a JSON entry following a configured example; the same engine validates it when it is imported. No per-application script changes are required.

## Run

Open Windows PowerShell 5.1 in the application folder:

```powershell
# Read sources and compare against Intune; no installer download or deployment.
.\Update-IntuneApps.ps1 -Mode Check

# Download, verify and package newer versions; no Intune writes.
.\Update-IntuneApps.ps1 -Mode Prepare

# Publish newer versions for apps with autoPublish=true.
.\Update-IntuneApps.ps1 -Mode Publish
```

After reviewing the first package/configuration, set `autoPublish` to `true` for that application and run Publish. This flag authorizes future releases using the file's commands and assignments. Protect the configuration file from unauthorized edits. You do not need to approve every later release or open a GUI.

If `intuneAppId` is blank and no app with that name exists, Publish creates its first version. If a matching name already exists, the script asks for the exact ID instead of guessing. Later updates follow the newest confirmed publication. Versions must be numeric (for example `8.8.9`); Intune's displayVersion must be maintained correctly.

## Schedule

Create a Windows Task Scheduler task under your dedicated service account:

- Program: `C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`
- Arguments: `-NoProfile -NonInteractive -File "C:\IntuneUpdates\Update-IntuneApps.ps1" -ConfigPath "C:\IntuneUpdates\apps.json" -StateDirectory "C:\IntuneUpdates\state" -Mode Publish`
- Trigger: daily or your preferred interval.
- Select **Run whether user is logged on or not** and **Do not start a new instance**.
- Grant the account batch-logon rights, access to the certificate private key, read access to the scripts/configuration, write access to `state`, and network/proxy access to sources and Microsoft Graph.

No gMSA requirement is imposed by this launcher. A normal dedicated service account or gMSA can run it with the required permissions. The script does not register the task for you.

## Certificate or client secret

Certificate authentication expects a valid private-key certificate in `LocalMachine\My`, accessible to the task account.

For a client secret, change `connection` to:

```json
{
  "tenantId": "your-tenant-guid",
  "clientId": "your-client-guid",
  "authenticationMethod": "secret",
  "clientSecretExpiresAt": "2027-05-25T00:00:00Z"
}
```

Then run `Update-IntuneApps.ps1 -SaveClientSecret` **under the Windows account that will run the task**. The prompt hides the value and saves it encrypted using that account's Windows DPAPI identity. Never put the secret in JSON or task arguments. Another Windows account cannot read this stored credential.

## Add your own source

[examples/apps-notepad-ready.json](examples/apps-notepad-ready.json) is a self-contained Notepad++ configuration: official GitHub source, silent installation/uninstallation, approved publishers/domains and registry-version detection. It does not rely on a bundled profile. Its GUI source check, official installer download, signature/hash verification and real packaging were validated on 4 December 2026. No installation or Intune publication was performed in this JSON-specific test.

Copy the application object from its `apps` array into your existing `apps.json`, keeping your connection settings. Choose your groups and enable the app; enable `autoPublish` only when you want automatic publication. The example starts with both flags disabled and no groups. No script changes are needed.

[examples/custom-msi.json](examples/custom-msi.json) and [examples/custom-exe.json](examples/custom-exe.json) show custom configurations. Copy an app object into `apps.json` and replace the example fields, including the vendor's real silent arguments for EXEs. A feed can be as simple as:

```json
{
  "version": "1.2.3",
  "url": "https://vendor.example.com/app-1.2.3.msi",
  "sha256": "the-vendor-published-64-character-sha256"
}
```

The source needs usable version metadata and a trusted SHA-256: an arbitrary HTML page or fixed installer URL is insufficient here. Supported sources are WinGet, GitHub releases, HTTPS JSON feeds, compatible Evergreen JSON metadata, and a local folder containing `appforge-update.json`. JSON arrays use `itemsPath` and exact `select` filters. Evergreen entries without a trusted checksum are not automatically packageable. GitHub uses an explicitly selected asset and requires its checksum/digest. Source URLs and installer URLs may use different domains; approve the installer domains explicitly. Downloads require an exact approved Authenticode publisher, with hash and signature verification on every new package.

Custom EXEs additionally need `installation.arguments`, `installation.uninstallPath`, `installation.uninstallArguments`, and file/registry version detection. For supported Inno/NSIS installers, `installation.uninstallMethod: "registry"` resolves the vendor uninstaller through an anchored `detection.displayNamePattern`; no fixed uninstaller path is required. Ambiguous products and generic shell launchers are rejected. Silent commands cannot be guessed for every vendor. EXE/MSI installers support a configured x64, x86 or ARM64 variant; PSADT is disabled in this simple launcher.

## Results and failures

Each run prints a table and writes a JSON report under `state\logs`. Verified packages are under `state\releases\<release-id>\package`. Exit codes: **0** success, **1** setup/fatal failure, **2** one or more app failures. SQLite retains package and publication history; keep the state directory between runs and use a separate directory per tenant.

Transient download/packaging failures receive bounded backoff. Failed or uncertain Graph publication is never blindly repeated. Inspect Intune, then use `-Mode Reconcile` to verify content and assignments through Graph reads before resuming. The script does not remove old app versions or automatically downgrade devices.

For a source-only check without Graph authentication, use `-Mode Check -SourceOnly`. This does not compare against Intune or publish anything.
