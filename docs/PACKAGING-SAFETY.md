# Complex packaging and version safety

## Configure a multi-file package

Open **Configure → Packaging → Multi-file packaging**. These settings also work in **Catalogue → Edit** and in imported JSON profiles.

| Package format | Setup and behaviour |
|---|---|
| `installer` | A normal MSI/EXE, plus optional additional files. |
| `zip` | An approved ZIP containing one declared MSI/EXE setup, such as `x64/setup.msi`. Folder structure is preserved under `Contents`; the setup runs from its own directory. |
| `patch` | A standalone MSP. Enter its exact target MSI Product Code and Patch Code. The base product must already be installed. |

For MSI packages, specify MST transforms and MSP patches as paths relative to `Contents`, separated by semicolons. The engine generates `TRANSFORMS` and `PATCH` properties; remove these properties from your custom installation arguments to avoid duplication.

**Add local files** selects supplementary files from local or SMB paths and records their SHA-256. Change their package destination in the list. The engine checks the hash before and after copying and rejects overwrites. Changing an approved file requires updating its recorded hash and reviewing the profile change. Additional MSP files also need the configured exact signer.

Example fields to add to an application profile:

```json
{
  "packaging": {
    "mode": "zip",
    "setupPath": "x64/setup.msi",
    "transforms": ["company.mst"],
    "patches": [],
    "files": [
      {
        "path": "\\\\server\\software\\ExampleApp\\company.mst",
        "destination": "company.mst",
        "sha256": "REPLACE_WITH_THE_ACTUAL_64_CHARACTER_SHA256"
      }
    ]
  }
}
```

The normal source still supplies the current version, artifact location and trusted SHA-256. In ZIP mode, that checksum covers the ZIP. The declared inner setup must also pass the installer type and Windows signature checks. Unknown or multiple nested entry points are not guessed.

For a **GitHub release**, set the asset pattern to match the outer artifact (`*.zip` or `*.msp`). The selector still requires exactly one matching asset and a stable version. Keep the approved download domains and signer rules configured. A ZIP/MSP is not selected as an MSI/EXE just because its inner setup uses that type.

For a **local/SMB source**, place the artifact and its version manifest in the configured feed folder. For example, ZIP mode reads this `latest.json` without downloading or running its contents:

```json
{
  "version": "2.5.0",
  "installer": "ExampleApp-2.5.0.zip",
  "sha256": "REPLACE_WITH_THE_ACTUAL_64_CHARACTER_SHA256"
}
```

Use an `.msp` filename in patch mode, or the configured `.msi`/`.exe` extension in normal installer mode. The feed filename must match the package format; changing formats requires updating and reviewing the profile.

Limits: 2,000 ZIP entries, 512 MiB per artifact/file, 2 GiB total extraction, expansion ratio up to 200 for files over 1 MiB, 100 additional files, and 20 MSTs/20 MSPs. Paths must be safe ASCII relative paths. Portable archives without a supported installer remain a custom packaging task. Complex packaging uses the native silent wrapper. The [optional user dialog](USER-EXPERIENCE.md) gates that same wrapper without changing the setup path, transforms, patches or installer exit code.

## Detect the actual installed product

For MSI + MST, the engine reads the Product Code, version and Upgrade Code after applying the transform to a temporary inspection copy. It does not run the MSI or commit a change to the original file.

For MSP packages, detection checks the real Windows Installer product and required patch registrations. A base MSI installed without the required patches does not satisfy detection. These rules recognise installations made before this tool. Standalone MSP mode automatically uses update-only requirements.

MSP uninstall removes the declared patch; it does not uninstall the base application. The vendor patch must support removal. Real installer/patch behaviour still needs validation in your controlled environment.

## Review profile changes and block versions

Select an application, then open **More actions → Version safety**.

- **Block this version** requires a version and reason. Checks, packaging and publication reject that version until you explicitly unblock it.
- Critical changes to installer family, commands, detection identity, context, trust, requirements, dependencies or multi-file configuration stop automatic processing. Inspect the changed fields and choose **Approve reviewed profile changes**, with a reason, then run **Check versions** again.
- Approval is tied to the exact pending configuration hash. A newer change requires a fresh review.
- Added and removed detection identities are both displayed in the review; a removed value appears as `null`.

The first observed configured profile establishes the baseline. This records a configuration; it does not certify an installer. Routine release version and checksum changes do not require the same manual review.

## Restore previous assignments

Choose a previously published version with removed tracked assignments and select **Preview rollback**. Review the versions, groups and effect before choosing **Restore previous assignments**.

Rollback blocks the bad version, removes only its tracked assignments and restores the previous tracked targets. Recorded notification settings and absolute deadlines are preserved. Existing assignments created outside the tool remain untouched. Both versions must still exist in Intune, with matching ownership/version/context, and their original local release payloads must pass integrity checks.

This restores assignments only. It does not force a device downgrade, uninstall installed software, or delete an Intune application. Device recovery depends on the vendor installer and the deployment behaviour you choose in Intune.

If a response is lost or incomplete, the journal remains uncertain and further updates/cleanup stop. Inspect the actual assignments in Intune. **Verify unresolved rollback** checks the resulting state using remote reads and never repeats changes. If incomplete, finish the correction in Intune and verify again.

If a tracked application is deleted directly in Intune, the next Check, Prepare or Publish confirms the deletion with a Graph read (HTTP 404 only), marks that publication `deleted-in-intune` locally and audits it. The next publication creates a new application with the configured assignments. Any other Graph error still stops the update.

## Retention and rollback availability

Both cleanup policies remain disabled by default in **Configure → Cleanup**. Choose the number of local/Intune versions to retain. Active publications and pending rollback releases are protected, so the protected count may exceed your limit.

Deleting an old Intune version or archiving its local payload removes its availability for assisted rollback. Keep enough history for your recovery policy. Test rollback in a test tenant before relying on it in production.
