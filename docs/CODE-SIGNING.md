# Code signing policy

Windows releases of Intune App Automation are being prepared for signing through the SignPath Foundation free program for open source projects: free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org). Until that program accepts the project, release files are unsigned and Windows SmartScreen may show a warning on first launch. Check the SHA-256 file published next to each download.

## What is signed

Only files built from this repository: the single `IntuneAppAutomation-<version>.exe` launcher. It is built by the public [GitHub Actions workflow](../.github/workflows/build.yml) from the tagged source, never on a personal computer. Bundled third-party components (Microsoft Graph PowerShell modules, Microsoft Win32 Content Prep Tool) are included unchanged and keep their own publisher signatures and licences ([notices](../THIRD-PARTY-NOTICES.md)).

## Team roles

| Role | Member |
|---|---|
| Committers and reviewers | [Mehdi Fatouaki](https://github.com/mfatouaki) |
| Approvers | [Mehdi Fatouaki](https://github.com/mfatouaki) |

Every signing request is approved by hand for each release. The GitHub account uses multi-factor authentication.

## Privacy policy

This program does not send telemetry or usage data to the author or any third party. It only connects to other systems when you ask it to, for the tasks you configure:

- **Microsoft Graph and Intune** (`graph.microsoft.com`), with the app registration and tenant you enter, to read and publish your apps.
- **Software sources**: the public WinGet repository (`cdn.winget.microsoft.com`, `github.com`, `api.github.com`, `raw.githubusercontent.com`) and the vendor download addresses listed in each app profile, to check versions and download installers.
- **Email or Teams reports**, only when you turn them on (off by default), to the mailbox or Teams webhook you configure.
- **Links in the About page** open this project's pages in your browser when you click them.

Your settings, credentials references and run history stay on your computer.
