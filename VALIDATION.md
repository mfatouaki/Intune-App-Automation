# Validation — Intune App Automation

Date: 4 December 2026.

## Readability, identity and catalogue import revision 1.3

Both toggle labels now receive an explicit light foreground in the CheckBox style and content presenter. The 25 control-journey checks verify the actual rendered TextBlocks, not only their control properties, and continue to cover native toggle actions, deployment setup, editing, save/remove, clipboard and task export. Layout (19) and source/profile (16) regression checks passed. The logo is shared by the sidebar and executable and has transparent PNG, editable SVG and multi-resolution ICO exports.

The HTTPS catalogue importer accepts complete profiles in the tool's schema. Eleven checks passed for all 34 configured profiles, publication/target clearing on new imports, preserving settings, duplicates, invalid payloads, HTTPS constraints and bounded response reading. The HTTP transport in those tests is a fixture; no live third-party bulk profile API was certified. A real command-line import of `profiles/ready-catalogue.json` added 32 apps and preserved two existing ones, resulting in 34 configured apps.

The real local packaging test passed again. The official GitHub Notepad++ workflow also passed all nine source/packaging checks again for `8.9.9.1`: real GUI source-check worker, official download, checksum/publisher verification, Microsoft `.intunewin` generation, content parsing and reuse. No installer was executed and no Graph publication occurred. This does not certify each configured catalogue installer or claim that arbitrary provider APIs are directly importable.

## Dark portable revision 1.2

This revision fixes a concrete UI defect: the deployment assignment grid inherited `IsReadOnly=true` from the shared style. Earlier tests edited backing objects directly and did not catch it. The grid is now explicitly editable. Tests enter the rendered GUID and intent cells, commit their bindings, click Save and verify the JSON on disk.

Auto update now persists the native toggle state through Checked/Unchecked events, including automation/keyboard interaction without a synthetic Click event. Without an included group it opens the actual deployment configuration dialog instead of silently switching off. Finishing that dialog activates automatic updates. Run updates is disabled until an automatic tracked app has an included group. Refresh activity also refreshes application version summaries; copy and group-selection controls have explicit availability/feedback.

The 23 control-journey checks exercise actual cell editing, a native checkbox automation provider, assignment setup, save/remove, clipboard with restoration, activity selection, action heights and task XML output. File/confirmation dialog choices and the Explorer launch are substituted; no deployment is performed. Console (43), connection (12), catalogue (51), profile UI (7), workflow (14) and layout (19) regression checks also passed. The real local packaging test passed source/hash/signature validation, Microsoft `.intunewin` generation, encrypted-content parsing, package reuse, the actual noninteractive entry point and error exit codes. Its payload is a signed inert fixture, not an installed application.

Live Intune publication has not been repeated for this revision. Previously recorded tenant results apply only to the specific earlier workflow tested. The release does not certify every catalogue installer or full Patch My PC equivalence.

The official GitHub Notepad++ JSON workflow also passed nine live source/packaging checks in this revision: the actual source-check button launched its worker; version `8.9.9.1` was discovered; the official installer was downloaded, hash/publisher checks passed, and the real `.intunewin` content was parsed and reused. No Graph authentication, publication or installer execution occurred. Results are recorded in `json-profile-validation.json` in the development workspace.

## Portable application 1.1

The portable release adds a compiled native EXE launcher and matching icon, a new English WPF shell, named Intune group assignment, three configuration tabs, and per-app source/Intune version and result tracking. The launcher runs the same PowerShell worker; it does not install a service or alter execution policy. Runtime inventory validation runs before engine initialization.

Regression checks passed: console (43), catalogue (51), source/profile (16), profile UI (7), connection form (12), layout/toggles (19), and runner (22). These 170 checks use real WPF events, local JSON/SQLite/DPAPI and inert network/package fixtures. Additional workflow checks cover version retention after errors, per-app IDs, unknown Intune versions, named group selection, duplicate protection, automatic-mode requirements and source-field visibility. The EXE also passed dependency verification and actual WPF startup/rendering. None of these checks contacts Graph or executes an installer.

Earlier live sandbox results below describe their tested revision only. This portable UI revision has not repeated a live tenant publication. The catalogue remains 100 references with 34 structurally complete configurations; this release does not certify 100 working installers or full Patch My PC parity.

Extract the entire archive to a short folder and retain all dependencies. Moving only the EXE cannot work. Existing users should back up and preserve their `apps.json` and `state` directory when replacing program files; protected client secrets remain tied to the Windows account that saved them.

## Declarative source and profile revision

This revision adds per-app JSON exports, validated profile import from the console or CLI, exact installer selection in JSON catalogue arrays, an Evergreen-compatible JSON source alias, and configuration of alternate source providers through the simple worker. No upstream application source code was embedded.

170 assertions passed locally: source/profile tests (16), actual profile UI events (7), runner regression (21), catalogue regression (51), console regression (43), connection-form regression (12), layout regression (19), and a real CLI profile-import assertion (1). The profile UI test replaces only the file-selection prompt with a local path; actual button events, JSON persistence and editor controls execute. Transport fixtures cover JSON metadata and source fallback. The CLI test imported Chrome configuration without downloading or deploying it.

This revision did not repeat live tenant authentication, Graph publication or installer download tests. Earlier sandbox results below apply to their previously tested revision and applications. Evergreen metadata without a trusted upstream checksum remains discoverable but cannot produce a verified package; automatic RuckZuck profile ingestion is not implemented.

## Interface revision

The separate product-name banner is removed. Sidebar navigation, compact actions, aligned connection fields and a date-only expiration display replace the previous layout. Enabled/Auto publish checkboxes now save their changes directly. Automatic publication without an included group is rejected locally; configuration controls require a selected app, and worker actions require an enabled app.

Modern interface checks cover actual rendered checkboxes, persistence, target validation, search, busy state, readable application columns and four tabs at 800x560 and 1120x760. Console, connection-form and catalogue regression tests are also run. These are local UI tests and do not perform a tenant deployment.

## Enterprise catalogue addition

- 100 approved application references; 34 complete configurations validate through the real engine. The other 66 remain source/vendor setup entries and cannot be imported for automation.
- 51 catalogue checks passed, including actual WPF Browse/Add clicks, search, filters, reference blocking, duplicate protection, connection preservation and registry uninstall/editor round-trip.
- Runner regression: 21 checks passed. Console regression: 43 checks passed. Connection-form regression: 12 checks passed. Registry templates: 28 checks passed.
- The self-contained GitHub Notepad++ workflow was repeated successfully: 9 real GUI/download/hash/signature/package/reuse assertions, no Graph publication and no installer execution.
- Public WinGet metadata requests encountered the environment's proxy HTTP 403 block. That prevents certifying all 100 profiles or all sources. No bypass was attempted.

Configuration validation is distinct from downloading or installing each catalogue application. The recorded catalogue version is informational; runtime discovery retrieves the current version.

## Result

The installed application passed the tested update workflow against the real Microsoft Intune sandbox. This validates the tested workflow, not every application or every production environment.

## Live checks

- Actual WPF Connection, Read groups and Read Intune apps buttons launched real workers and displayed successful Graph responses.
- Notepad++ version discovery using WinGet and the official GitHub releases API.
- Official installer downloads with SHA-256 and Authenticode publisher verification.
- Microsoft .intunewin packaging, immutable package reuse and no publication during Prepare.
- Real Graph upload, encrypted content commit, content activation and selected-group assignment.
- Notepad++ 8.9.9 upgraded to 8.9.9.1 with verified Intune supersedence.
- Unchanged versions skip downloads and new publications.
- Reconciliation succeeds without duplicate publication.

Live assertions passed: 32.

## Local checks

81 local checks passed across engine orchestration, actual WPF forms, DPAPI credential storage, worker completion/error handling, local packaging, task XML validation and installed launcher startup. Some engine error/retry tests use explicit fixtures; those do not count as live Graph validation.

## Installation repaired

Restored 56 missing Graph module files and 222 missing PSADT dependency files from the SHA-256-verified delivery. Existing configuration and encrypted credentials were preserved. All installed engine files now match that delivery.

## Sandbox artifacts

Three uniquely named [IAA validation ...] Notepad++ Win32 applications remain in the sandbox. They target only the security group Intune App Automation with Available intent. Existing applications were not changed.

## Scope not exercised

Device-side installation, detection, uninstall and upgrade were not executed. Unattended execution under a separate service account was not exercised; exported Task Scheduler XML and the noninteractive worker were checked. These checks also do not certify every catalogue profile.

## Evidence

- [Live publication results](sandbox-live-validation.json)
- [Live update and supersedence results](sandbox-upgrade-validation.json)
- [Actual GUI button results](sandbox-gui-validation.json)
