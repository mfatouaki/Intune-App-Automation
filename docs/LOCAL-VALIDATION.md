# Local validation — version 2.2

Date: 10 December 2026.

The base version 2.2 passed **207 assertions across eight local suites**, plus the existing portable EXE's inventory verification and the real WPF entry point's startup/rendering check. The catalogue expansion adds **81 assertions across four local suites**, for **288 assertions in total**, plus actual source/command/detection resolution for **all 271 new profiles** against original cached YAML. These checks used no live source API.

## Scope

- Application source, JSON conversion, SQLite journals and WPF controls were executed locally.
- Source API responses and Graph responses were in-memory fixtures. No live Intune authentication, read or write was part of this validation.
- ZIPs and MSI/MST/MSP metadata fixtures were created by the tests and contained no vendor installer code. MSI metadata inspection never installed a product or applied a patch to Windows.
- No executable/installer was downloaded. No vendor setup, Microsoft packaging utility, compiler or self-extracting launcher was executed.
- The existing thin EXE was reused without compilation. Its Windows file version is 2.0.0.0; the delivered application scripts are version 2.2.

## Results

The subsequent navigation correction passed **12 additional focused checks** with the real home/editor buttons and the actual catalogue loading label under Windows PowerShell. Cancel and window close preserve the configuration and return home; a successful save still opens the catalogue. The loading label was rendered without misdecoded punctuation.

The installer-policy restoration passed **30 focused offline checks**. The real trust validator accepts unsigned primary WinGet installers only with the local policy enabled, an official matching manifest authority and no exact signer pins. Invalid signatures, mismatched hashes, alternate sources and signer mismatches remain rejected. Signature results and local activation were simulated; no installer was downloaded or inspected. The actual catalogue selection handler was checked with inert controls. The earlier source-profile and catalogue-delivery assertions were updated for this policy; their full suites were not rerun for this isolated correction.

| Local suite | Passed | What it checks |
|---|---:|---|
| `Test-NoExternal.ps1` | 37 | PowerShell parsing; block/unblock; exact profile approval; added/removed identities; safe ZIP extraction; checksum/path/collision/expansion guards; additional files; generated MST/MSP commands; Firefox source preservation. |
| `Test-ComplexMetadata.ps1` | 11 | Read-only MSI/MST identity, unchanged original database, MSP metadata and generated real-product detection, eligible/ambiguous WinGet ZIP metadata. |
| `Test-ComplexSources.ps1` | 22 | Catalogue-to-runner integration; local MSI/ZIP/MSP feeds; mixed GitHub release assets and stable tags; real discovery journals; profile-change suspension. Network and external-tool calls are forbidden. |
| `Test-RollbackOffline.ps1` | 27 | Simulated assignment rollback, ownership/drift/tenant guards, historical deadlines, exclusions before included groups, foreign assignment preservation, lost replies, read-only reconciliation and restored-version baseline. |
| `Test-IntuneRetention.ps1` | 28 | In-memory retention logic only: default-off policy, protected active/history/dependencies, unassigned moved versions, rollback protection, idempotence and uncertain replies. No actual Intune operation. |
| `Test-SourceProfiles.ps1` | 22 | Original JSON selectors/import/save, approved alternate sources, failed-trust behaviour and update baseline selection checks. The current signature policy is covered by the focused installer-trust suite below. |
| `Test-AdvancedOptions.ps1` | 43 | Local WPF/configuration checks for themes, architecture, minimum OS, icons, dependencies, retention and local package cleanup. |
| `Test-Ui22.ps1` | 17 | Actual editor controls, multi-file settings at the top of Packaging, supplementary-file removal, JSON round trips, Firefox URLs, safety controls, exact approval and shared window icons. |
| `Test-CatalogueYaml.ps1` | 24 | Original-manifest inline comments, quoted and plain scalars, and continued rejection of unsafe/unsupported YAML constructs. |
| `Test-CatalogueEditorProfiles.ps1` | 20 | Real editor round trips for all 14 new family/context/architecture combinations; unchanged optional settings retain the profile contract, while actual changes and resets remain reviewable. |
| `Test-CatalogueRows.ps1` | 17 | Read-only view projection, original editable identities, missing-setting labels and all 5,410 complete catalogue rows. |
| `Test-CatalogueDelivery.ps1` | 20 | Real WPF load/reopen/search/add/configure, all new ZIP entries, complete-only JSON import/export, duplicate skipping and disabled publication defaults. |
| `Test-UiNavigation.ps1` | 12 | Real cancel/save/window-close routing, unchanged configuration on cancellation, safe catalogue-profile defaults, real loading text/rendering and stopping the local loader on close. Save persistence is recorded locally by a test fixture; no live API operation is run. |
| `Test-InstallerTrust.ps1` | 30 | Current WinGet unsigned/signed acceptance, local activation, official hash/manifest/package/version/family guards, alternate-source rejection, invalid signatures, exact signer pins, changed-file parsing and actual catalogue detail labels with inert controls. No compiler or external operation is attempted. |

`IntuneAppAutomation.exe --verify` exited successfully after checking the runtime inventory. `Start-IntuneAutomation.ps1 -SmokeTest` opened and rendered the real console successfully without authentication, download or publication.

The full-catalogue view projection measured approximately **5 seconds**, compared with **40 seconds** before the correction on this workstation. A fresh real catalogue window completed its background operation in **38 seconds**, and reopening the cached catalogue took **8 seconds**. Browsing without changes no longer writes an empty override or reloads every bundled profile a second time.

## Delivered behaviour

- **Configure → Packaging → Multi-file packaging** configures ZIP entry points, additional files, MST and MSP. The source selector uses the outer artifact extension while retaining the inner setup type.
- **More actions → Version safety** blocks versions, displays critical changes and previews/restores previous tracked assignments. A lost response stops automatic processing and requires reconciliation.
- **Configure → Cleanup** keeps local and Intune cleanup disabled by default. Active releases and pending rollback versions remain protected even if this exceeds the retention count.
- The delivered catalogue contains **5,410 configuration-complete entries**, up from **5,139**. The **271 additions** use declared nested ZIP installers and were checked against original cached WinGet YAML, not downloaded setup files. Existing profiles were preserved verbatim.
- `catalogue/zip-added-catalogue.json` contains only the new complete profiles, with tracking, automatic publication and assignments disabled.
- Unsigned WinGet installers can use the verified official manifest SHA-256 with the local policy enabled and no configured signer pins. Present but invalid signatures are rejected; other providers and local/SMB feeds keep their approved-signer requirements.

## Validation remaining in your controlled environment

Actual vendor downloads/signatures, creation of `.intunewin` by the Microsoft packaging utility, Intune publication, and real assignment rollback were intentionally excluded. Validate representative normal, ZIP/MST and MSP packages and their recovery behaviour before broad use. Assisted rollback restores assignments; it does not force a device downgrade.

See [Packaging and version safety](PACKAGING-SAFETY.md) for configuration and [Test checklist](TEST-CHECKLIST.md) for live validation.
