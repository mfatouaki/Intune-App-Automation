# Changelog

## Unreleased

- License changed to MIT: free to use, change and share, including at work.
- Release ZIP and EXE are now built by a public GitHub Actions workflow, ready for SignPath code signing ([policy](docs/CODE-SIGNING.md)).
- Activity and Reporting show times in your local time.
- A first publication no longer shows `0.0.0` as the previous version; email reports show `New`.
- Groups added by ID show their real name once the group list is loaded, instead of `Manual group`.
- Removed an unused old copy of the catalogue from `profiles`.
- Catalogue grows from 5,410 to 6,653 profiles: WinGet IDs with "+" (such as Microsoft.VCRedist.2015+.x64) and apps that only ship a 32-bit installer are now included.
- Simpler interface:
  - One **Connect** button saves the connection, checks Intune access and loads your groups.
  - Groups are picked by name from a searchable list that loads by itself; adding by ID is still possible.
  - Add application lists popular apps first, uses plain labels and starts at the app list when a connection is saved.
  - The header badge links to Connection, **More actions** uses plain names with tooltips, and Activity shows a plain sentence per result.
  - Reporting shows group names instead of IDs; Automation explains the schedule in three plain steps.
  - The app editor hides rarely used identifiers and explains packaging choices in plain words.

## 1.0.0-beta.1 (public preview)

Preview build for testing. Behaviour and settings may still change before 1.0.0.

- Portable Windows application: extract and run, no installation, no server, no device agent.
- Catalogue of 5,410 ready-to-deploy profiles, including 271 ZIP profiles.
- Sources: WinGet, GitHub releases, vendor JSON feeds with published checksums, local and SMB folders.
- Installer verification: SHA-256 from a trusted source, Authenticode signature, approved download hosts; optional official WinGet hash policy for unsigned installers (off by default).
- Packaging as `.intunewin` with generated detection (MSI codes, file version, registry), ZIP setups, MST transforms, MSP patches and additional files.
- Publication to Intune with groups, intents, notifications, deadlines, dependencies, minimum OS and architecture.
- Version safety: profile-change review, blocked versions and assignment rollback.
- Update only and postpone-while-running deployment options.
- Tracked dependencies that follow the newest published version.
- Optional retention of local packages and Intune versions (off by default).
- Reporting with 7/30-day history, HTML/CSV export and optional Microsoft 365 email (off by default).
- Unattended runs through Task Scheduler, with certificate or secret authentication and an optional Teams report.
- Optional user notification component (Close All and Install / Snooze), included and off by default.
- Windows, light and dark appearance, and an About page with environment details for support.
