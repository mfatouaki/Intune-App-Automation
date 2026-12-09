# Intune App Automation 2.1

Stable release. Packaging, Intune publication and updates were validated in the lab
tenant, and installation on a device was tested by the maintainer in Windows Sandbox.

New in 2.1:
- Update only: Intune installs the new version only on devices that already have the
  application (requirement script; MSI uses the UpgradeCode). Verified against Graph.
- Postpone while running: the installer exits with 1618 (Intune retries later) while
  listed programs are open. Nothing is closed for the user.
- Assignment options: notifications, installation deadline, restart grace period.
- Teams run report (Teams Workflows webhook) after Check, Prepare, Publish, Reconcile.
- New-AppRegistration.ps1: least-privilege App Registration with a certificate.
- Catalogue preparer accepts x86 installers when no x64 or neutral installer exists.

Known limits:
- Generated scripts are not code-signed (Intune runs them; AppLocker/WDAC "signed
  only" environments need signing).
- Uses the Microsoft Graph beta endpoint for Win32 apps.
- Runs on one Windows machine; no service or agent.
- ZIP-nested, portable and plain EXE installers are not in the catalogue yet.
- Catalogue entries are configuration-complete, not individually install-tested.
  Test each application before broad deployment (TEST-CHECKLIST.md).
## Intune App Automation 2.0

- 5,139 configuration-complete catalogue profiles compiled from WinGet metadata.
- One catalogue: persistent additions, edits, deletions, JSON/API import and export.
- Separate preparation report for unresolved metadata.
- Manifest-driven silent arguments and actual registered-product detection.
- Our generated uninstall scripts for supported families; no remote recipes.
- Optional local WinGet hash + valid Windows-signature policy. Exact pins win.
- Local/SMB update feeds for internal and licensed software.
- Resolved settings snapshots prevent reuse of an old package after source changes.
- Separate source and installed-product versions for detection.
- Typographic quote escaping and UTF-8 BOM for Windows PowerShell 5.1 templates.
- Cached browsing and compact local catalogue overrides.
- Existing Graph publication, update/recovery, groups, dependencies and optional
  retention remain integrated. PSADT remains disabled by default.

The catalogue is configuration-complete. Final assembly uses static JSON/XML,
file and archive checks, reusing the previously compiled EXE without launching it.
Earlier WPF, read-only detection and fixture tests are documented separately.
No installer was downloaded or installed for this catalogue or final assembly.
Actual installer signatures, vendor behaviour and final Intune integration remain
part of your manual validation in TEST-CHECKLIST.md.
