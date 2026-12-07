# Validation ? Intune App Automation


## Home layout and Windows 11-style colours, revision 1.7 — 7 December 2026

250 local checks passed: home layout (32), responsive layout (43), advanced settings and appearance (43), control journeys (25), console (43), unified catalogue (48), connection forms (12), and portable delivery (4). The update and retention engine is unchanged from revision 1.6.

The home fixture contains both Notepad++ and Mozilla Firefox. At 1120×760, 900×620, 800×540 and 780×500, with More actions expanded and collapsed, both application rows fit fully without vertical scrolling inside the list. The outer page scrolls on small windows. Real splitter keyboard actions verify expansion and reduction of the list; a scrollable details panel prevents overflow after resizing. Column resizing remains available.

The rendered Appearance selector is checked for full Windows-label visibility and no arrow overlap. Blue accents are checked in Dark and Light. Both rendered themes were visually inspected. No executable or installer was downloaded, no software was installed and no live Intune operation was performed. The final ZIP launcher is checked with --verify and --smoke.

## Interface and retention revision 1.6 — 7 December 2026

295 local checks passed: Intune retention (24), advanced settings and themes (43), responsive layout (43), automation (24), console (43), control journeys (25), unified catalogue (48), metadata API (13), source profiles (16), connection forms (12), and delivery (4).

The real WPF interface was rendered and inspected in Dark and Light. Checks cover the second row of More actions, narrow-window horizontal scrolling, column minimum widths, shared window icons, hidden secondary taskbar entries, labelled catalogue inputs, actual cleanup switches and independently saved policies.

Retention uses an in-memory Graph fixture, with real SQLite history. Checks cover ownership, latest-version retention, dependency and external supersedence protection, changed assignments/filters/deadlines, unresolved publications, owned-chain pruning, preservation of unrelated relationships, deletion readback, journalled uncertainty, prevention of automatic repeated mutations, and read-only reconciliation. Automation fixtures verify that retention runs after a confirmed publication and that a cleanup error does not change its successful publication status.

No executable or installer was downloaded, no software was installed, and no live Intune mutation or deletion was performed. New retention Graph operations are locally verified; they have not been executed against a live tenant. Both cleanup policies are disabled by default. PSADT remains disabled.

The final portable ZIP is also extracted and its EXE runtime verification and off-screen WPF smoke startup are checked. Preserve your own apps.json and state folder when upgrading; the release ships clean defaults, without credentials or tenant-specific state.

## Customisation and appearance revision 1.5 — 7 December 2026

243 local checks passed across the advanced options (39), unified catalogue (48), console (43), control journeys (25), layout (21), automation (22), source profiles (16), connection (12), API metadata (13) and delivery (4) suites.

New checks cover JSON-to-engine settings, architecture and Windows-build requirements, PNG metadata, dependency preflight/cycles/context/readback, actual Advanced-tab controls and dependency buttons, live Windows/Dark/Light resources, persistent appearance preference, readable dependency IDs, safe local archive retention and automatic cleanup opt-in. File-removal tests used only inert temporary fixture files. Graph and source/package transports were fixtures.

No executable or installer was downloaded, no software was installed on the device and no live Intune changes were made in this revision. Advanced Graph requests were checked locally; their execution in your tenant still needs your validation. PSADT remains disabled. Old Intune app objects are retained; cleanup affects local package cache only.

## Unified catalogue revision 1.4 ? 7 December 2026

This revision was validated using metadata files, existing Windows binaries, temporary local state and fixture transports. No executable or installer was downloaded; no software was installed; no live Intune publication was performed. PSADT behaviour was not changed.

- Unified catalogue: 48 checks, including incomplete-field reporting, JSON/WinGet/IntuneGet adaptation, trust review, concurrent saves, persistence, legacy migration, real WPF New/Edit/Delete/Import JSON/Import API/Add selected clicks and generated detection integration.
- Automation: 22 checks for source comparison, no downgrade, explicit publication authorization, version reuse, retry backoff, unresolved publication handling and tenant separation; source/package/Graph transports were inert fixtures.
- Source profiles: 16 checks for exact JSON selection, approved hosts, SHA-256, ambiguity, explicit fallback and persistence.
- Connection: 12 actual WPF/DPAPI checks using fixture Graph transport.
- Console: 43 checks for actions, editing, groups, task export, actual background worker/report paths, auth and failures.
- Control journeys: 25 checks for rendered assignment editing, toggles, save/remove, activity, clipboard and task export.
- Layout: 21 checks including responsive rendering and product taskbar identity.
- API metadata transport: 13 checks for HTTPS/executable URL rejection, bounded reading, UTF-8, inactive references and malformed schemas.
- Delivery: 4 runtime inventory checks. Native portable EXE verification and WPF rendering smoke launch also passed.

These 204 checks validate application logic and integration. Native Graph request bodies were inspected locally; this revision has not uploaded them to a live tenant. Catalogue completeness describes settings, not a claim that every vendor installer is tested. Generated detection reads vendor MSI/registry/file identities and can recognise pre-existing applications; no imported catalogue scripts or private wrapper markers are required.

Historical validation below belongs to earlier revisions; installer downloads mentioned there were not repeated in this work.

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
