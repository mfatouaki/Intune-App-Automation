# Validation scope — Intune App Automation 2.0

Date: 8 December 2026. Status: **prepared for your manual validation; not certified production-ready**.

## Final assembly

After the endpoint-protection alert, application/PowerShell/installer execution and live Intune requests were stopped. Final work uses a readable Python file with standard-library JSON, XML, file, hash and ZIP operations. It does not launch subprocesses, import application code, evaluate script strings, change endpoint protection or use the network.

The operational catalogue contains **5,139 configuration-complete profiles**. Static checks compare declared commands, identities, installer selection, context/architecture, version compatibility, domains and SHA-256 metadata against the existing official WinGet snapshot. They check local ID uniqueness and inactive deployment/retention defaults. Fifty-one profiles with incompatible installed-product version metadata were removed from the operational catalogue and recorded separately.

The final checks also cover required runtime files, well-formed XAML, named action wiring, existing EXE/icon resources, clean configuration, absence of credential/state files, runtime SHA-256 inventory and ZIP contents. Their machine-readable results are in [validation/static-catalogue.json](validation/static-catalogue.json) and [validation/static-delivery.json](validation/static-delivery.json).

The existing portable launcher is reused without executing it. No EXE/MSI was downloaded or installed for this catalogue or final assembly. No Graph request or unattended task was run for the final delivery.

## Earlier tests in this development session

Before execution was stopped, these suites passed on the intermediate 2.0 staging:

| Suite | Checks | Scope |
|---|---:|---|
| Large catalogue UI | 20 | Actual WPF/background load, JSON import/export, search, edit/delete and Add selected; 5,190 profiles before final filtering. |
| Control journeys | 25 | Actual editing, toggles, saves, removal, activity and task export. |
| Connection form | 12 | WPF/DPAPI persistence with fixture Graph transport. |
| Home layout | 32 | Two-row visibility, resizing, More actions and appearance. |
| Modern UI | 43 | Layout and control behaviour. |
| Advanced options | 43 | Settings, UI and in-memory Graph request/dependency checks. |
| Intune retention | 24 | In-memory Graph and local history; no live deletion. |
| Catalogue API | 13 | Bounded metadata transport fixtures; no installer download. |
| Manifest catalogue | 39 | Source, trust and template fixtures. |
| Public manifest metadata | 28 | Six official text manifests and read-only detection of an existing registry installation. |
| Local packaging | 4 | Existing Microsoft packager and inert payload; no application installation. |
| Runner/source/workflow | 24 / 16 / 14 | Local orchestration and fixture integration. |

Those results do not certify every installer or the final ZIP. The last all-profile script-generation suite found an apostrophe-escaping defect. The shared literal helper was corrected to preserve PowerShell-recognised typographic quotes. Generated PowerShell files now use a UTF-8 BOM so Windows PowerShell 5.1 preserves Unicode vendor identities. These fixes and the later detection-version mapping/installer-selection changes received static review, **not a fresh PowerShell execution**.

An endpoint-protection alert reported `script_obfuscation_heuristic.3` against BREDGPT during this work. A dynamically evaluated string test is a possible trigger; the exact blocked command was not independently confirmed. That test was not repeated. No endpoint-protection exception or bypass was configured.

## What remains for you

Use [TEST-CHECKLIST.md](TEST-CHECKLIST.md) to check the final launch, catalogue actions, connection, approved installer packaging, sandbox publication/update and any optional retention/scheduling. Actual Authenticode status and vendor setup behaviour cannot be established from metadata alone.

Earlier sandbox results from 4 December belong to their tested earlier release and applications. They are not a live-tenant certification of this enlarged catalogue or final 2.0 delivery.
