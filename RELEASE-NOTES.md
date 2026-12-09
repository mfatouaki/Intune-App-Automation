# Intune App Automation 2.0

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
