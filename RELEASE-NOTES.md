# Intune App Automation 2.2

Installer policy correction:
- Restored the maintainer's unsigned WinGet installer support at the operator's request. With the local policy enabled and no exact signer pins, the verified official manifest SHA-256 is accepted for unsigned installers.
- Present but invalid signatures, mismatched checksums, unapproved sources and configured signer mismatches remain rejected. Existing settings remain compatible.
- The connection and catalogue labels now describe this behaviour explicitly.
- Thirty focused offline trust and catalogue-label checks passed. Signature results were simulated; no installer, network, Intune, compiler or external process was used.

UI correction:
- **Custom app → Cancel** and closing the editor return home without opening the catalogue. The catalogue opens only after a successful save.
- Catalogue loading/import/export messages use ASCII punctuation, so Windows PowerShell cannot display a misdecoded UTF-8 ellipsis.
- Twelve focused local WPF/navigation checks passed. No installer or live Intune operation was part of this correction.

- Guided ZIP, local/SMB additional files, MST transforms and MSP patch configuration in **Configure → Packaging → Multi-file packaging**.
- GitHub release and local/SMB feed selectors recognise the outer ZIP/MSP artifact while keeping the inner setup type explicit.
- ZIP extraction checks relative paths, collisions, links, entry counts and expansion limits. Additional files require an approved checksum and cannot overwrite archive contents.
- MSI identity is inspected after transforms, using a temporary copy without installing or modifying the original MSI. MSP detection reads the real Windows Installer product and patch state.
- **More actions → Version safety** blocks bad versions and presents critical profile changes for exact review before packaging or publication.
- Assisted rollback previews tracked assignments and restores their recorded notification/deadline settings. Ownership, tenant, payload integrity and assignment drift are rechecked. Uncertain replies stop automatic processing; reconciliation never repeats remote changes.
- Active releases and pending rollback payloads are protected from optional cleanup. Unassigned historical Intune versions can be retained or cleaned according to the opt-in policy.
- Fixed Firefox URL/checksum template preservation and App Registration permission routing.
- The catalogue increased from **5,139 to 5,410 configuration-complete profiles**, adding **271 declared nested ZIP installers** from the existing WinGet metadata snapshot. Every addition passed actual source/command/detection resolution against the original cached YAML. Existing profiles were preserved verbatim.
- Fixed YAML inline-comment handling while retaining alias, tag, flow-scalar, duplicate-key and critical multiline-command rejection. Comments no longer prevent otherwise supported manifests from being read.
- Included an additions-only JSON for existing catalogues. New profiles have tracking, automatic publication and deployment assignments disabled.
- Fixed no-change editor saves adding empty/default optional settings and triggering a false profile-change review. Genuine option changes and resets still require the normal review.
- Removed redundant first-use catalogue migration when there are no custom profiles. Read-only row projection avoids repeated helper pipelines; cached reopening preserves all profiles and creates no local override until an actual edit or import.

Validation for this delivery is local only. No external installer or packager was executed, no installer was downloaded, and live Intune testing was excluded at the user's request. The existing thin EXE launcher is reused (Windows file version 2.0.0.0).

## Intune App Automation 2.1 (previous maintainer release)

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
- Portable and ambiguous/plain EXE installers still require a supported, reviewed packaging configuration.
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
