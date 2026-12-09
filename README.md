# Intune App Automation 2.1

<img width="1120" height="760" alt="image" src="https://github.com/user-attachments/assets/fcf8deb6-c149-4496-b46f-9579bf813bf5" />

Portable Windows application for discovering, packaging and publishing third-party application updates to your Intune groups. Configure an application once; later updates reuse its settings.

Extract the entire ZIP to a short local folder such as `C:\IntuneUpdates`, then open **IntuneAppAutomation.exe**. Keep the EXE and its files together. Windows PowerShell 5.1 and .NET Framework 4.8 desktop components are required. There is no device agent or installation service.

## Start

1. **Connection:** enter your tenant/client IDs and a certificate or client secret. Verify read access, then read your groups. The App Registration needs Graph Application permissions **DeviceManagementApps.ReadWrite.All** and **Group.Read.All**, with administrator consent. To create it in one step, run `.\New-AppRegistration.ps1` from an **elevated** PowerShell and sign in as an administrator who can create applications and grant consent: it creates a non-exportable certificate in `LocalMachine\My`, the App Registration with only those two permissions and admin consent, and fills Connection in `apps.json`. Use `-RunAsAccount DOMAIN\svc-account` when a different account runs the scheduled task.
2. **Add from catalogue:** search and select applications. The bundled catalogue contains **5,139 configuration-complete profiles**. Adding one enables tracking; automatic publication stays off.
3. **Configure:** choose your groups and deployment intents, plus end-user notifications and, for required installs, an installation deadline (days after publication) and a restart grace period. Adjust architecture, Windows requirements, icon, dependencies, commands or detection when needed. An existing Intune application can be linked by its exact Win32 app ID.
4. **Check versions:** reads source metadata without contacting Intune or downloading installers.
5. **Package:** compares against Intune, downloads a newer installer, verifies it and creates `.intunewin` content. It does not publish.
6. Enable **Auto update** for the chosen applications/groups, then **Run updates** to publish. Intune performs installation on devices.

**More** opens comparison and reconciliation below the main actions. Drag the divider between the application list and details to resize them. **Appearance** offers Windows, Dark and Light with Windows 11-style accents.

## Catalogue and verification

The operational catalogue is [catalogue/ready-catalogue.json](catalogue/ready-catalogue.json). It contains settings, not installers. A separate [preparation report](catalogue/preparation-report.json) records excluded or unresolved metadata. Complete means that the required configuration is present; it does not certify every vendor installer.

WinGet profiles discover the current version and retrieve its official installer manifest at runtime. The observed version in JSON does not freeze future updates. Supported installer families are MSI/WiX, Inno Setup, NSIS and WiX Burn, x64 first and x86 when a package ships no x64 installer (x86 apps are offered to x86 and x64 devices). **Refresh from WinGet** also prepares again the packages previously rejected only for lacking an x64 installer, 200 per click; other installers can use a manually completed custom profile.

**Connection → Installer verification** provides the optional WinGet signed-installer policy. It starts **off**. After local activation it accepts an unpinned signer only with the official WinGet SHA-256, approved download domains and a valid Windows Authenticode signature. An installer the vendor ships **unsigned** (for example 7-Zip) is accepted on the official WinGet SHA-256 alone, as the winget client does; a present but invalid signature is always rejected. Existing exact signer pins still apply. Local feeds and alternate sources still need exact approved signers. Imports cannot enable this policy. See [the policy](TRUST-POLICY-PROPOSAL.md).

The tool generates detection from real MSI, file or vendor registry identities, including installations that predate this tool. It does not rely on a private wrapper marker or imported recipe scripts. Unsupported identities, non-comparable versions and important source changes stop processing for review.

Use **New application**, **Edit**, **Delete**, **Import JSON**, **Import API** and **Export complete profiles** in the same catalogue. Incomplete imports stay in the optional preparation view. Your configured applications in `apps.json` are separate snapshots; catalogue edits do not silently alter existing deployments.

## Internal and licensed applications

Use an official GitHub release, a version-aware HTTPS JSON feed, or a dedicated local/SMB folder containing the setup and `latest.json`. Configure the actual silent commands, detection and signer. No per-application script edits are required for supported settings. See [the profile guide](PROFILE-GUIDE.md) and [imports](API-IMPORT.md).

## Automation and retention

**Automation** exports Windows Task Scheduler XML; you import it and supply the account password in Task Scheduler. Certificates and client secrets are supported. Save a secret and local trust activation under the Windows account that will run updates. It needs batch-logon rights, script read/state write permissions, network/share/proxy access and certificate private-key access when applicable.

**Teams report:** add `"reporting": {"teamsWebhookUrl": "<url>"}` at the top level of `apps.json`, using the URL of a Teams Workflows "Post to a channel when a webhook request is received" flow. After each Check, Prepare, Publish or Reconcile run, a card lists published, prepared, deferred and failed applications; runs where everything is up to date send nothing. Treat the URL like a password: anyone who has it can post to the channel. A failed notification never changes the run result.

**Vendor-direct sources:** a JSON source can take its trusted SHA-256 from the vendor's checksum file with `"checksumTemplate": "https://…/{version}/SHA256SUMS"` and build the installer URL with `"downloadTemplate"`. The checksum line must match the installer path exactly once. Firefox and Azure Storage Explorer now update straight from the vendor, with WinGet as the alternate source.

**Update only** (`"updateOnly": true` or the editor option): Intune installs the new version only on devices that already have the application. A requirement script checks the vendor registration, or the MSI UpgradeCode for MSI installers (MSI installers without an UpgradeCode are refused). Use it with a required assignment to patch existing installations without pushing the application to everyone.

**Postpone while running** (`"deferIfRunning": ["chrome.exe"]`, up to ten names): when one of these programs is open, the installer exits with code 1618 and Intune retries later instead of updating an application in use. Nothing is closed for the user.

Local package cleanup and Intune version retention are separate under **Configure → Cleanup**. Both start **off**. You choose how many versions to keep; protected or unresolved versions are retained. See [advanced settings](ADVANCED-SETTINGS.md).

PSADT remains disabled by default. The existing separate JSON wrapper can be used independently.

## Upgrade and results

Back up your existing `apps.json` and `state` folder. Extract the new application to a new short folder, then copy your configuration and state there under the same Windows account. The ZIP contains clean defaults and no saved credentials. Keep separate state directories for different tenants.

**Activity** shows source/Intune versions, package results and errors. Reports are in `state/logs`; immutable packages are in `state/releases`. Uncertain publication requires **Reconcile publication** before retrying. The tool does not automatically downgrade devices.

Before distributing a build, sign it with your code-signing certificate: `.\Sign-Release.ps1 -Thumbprint <thumbprint>` signs our EXE and scripts (vendor-signed files are kept) and refreshes `runtime-files.json`. Never commit the `state` folder: it holds credentials, tenant IDs and packages.

This delivery received final **static file checks**. Earlier UI and fixture tests are recorded separately; no application, PowerShell test, installer or live Intune request was executed for the final assembly. Finish the [manual validation checklist](TEST-CHECKLIST.md) before production use. See [validation scope](VALIDATION.md).

## Licence

[PolyForm Noncommercial 1.0.0](LICENSE): free to read, test and use for non-commercial purposes. Commercial use or resale requires written permission from the author. Bundled third-party components keep their own licences.

Mehdi FATOUAKI
