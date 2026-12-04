# Import a catalogue and automate its updates

## Start with the included profiles

In the console, click **Import JSON** and choose `profiles/ready-catalogue.json`. This imports all 34 configured profiles at once, preserving existing applications and connection settings. They are tracked with automatic publication off. They contain packaging configuration; this does not mean every current vendor installer has been tested.

Choose **Configure → Deployment** for each app, assign your Intune groups and their required/available/uninstall intent. **Check versions** discovers the current release. **Package** downloads, verifies and packages it. Enable **Auto update** and use **Run updates** to publish it. Export a task under Automation for unattended runs.

## Import from an HTTPS API

Close the console while importing. Open PowerShell in the extracted app folder:

```powershell
# Replace this illustrative URL with your actual compatible catalogue endpoint.
.\Import-CatalogueApi.ps1 -ApiUrl 'https://catalogue.example.com/ready-profiles.json'
```

Open `IntuneAppAutomation.exe` afterwards. The imported profiles appear in Applications. The API must return a complete application object, or an object containing an `apps` array, in this tool's profile format. The included `profiles/ready-catalogue.json` shows the exact format and can be hosted on your own HTTPS endpoint. That endpoint is not bundled or hosted by this application.

The importer downloads JSON only. It validates all entries before saving, rejects duplicate IDs within the feed, retains existing settings on repeated imports, and clears automatic-publication settings and targets for new apps. No installer is downloaded or executed during import. Limits: 500 profiles, 1 MB, UTF-8 JSON; use a final HTTPS URL returning HTTP 200 directly. Authenticated catalogue APIs, redirects, pagination and provider-specific schema conversion are not supported by this importer.

## Which APIs work?

| API response | How it is used |
|---|---|
| Complete profiles matching `ready-catalogue.json` | Import directly with `Import-CatalogueApi.ps1`. |
| Vendor release JSON with version, download URL and SHA-256 | Use as an individual application's `source`, with field names and optional installer filters. Add install/uninstall, detection and trust settings to the profile. |
| WinGet manifests | Use a WinGet ID in a configured profile. A raw manifest catalogue is not a direct bulk profile import. |
| GitHub releases | Use the official repository and installer asset pattern in a configured profile. |
| Evergreen or RuckZuck product APIs | A provider adapter or conversion is required; their product schemas are not this tool's profile schema. Remote PowerShell recipes are not executed during catalogue import. |

A version/download API alone cannot describe every application's silent commands, installation context, uninstall, detection and approved publisher. Therefore there is no supported operation that converts any arbitrary public API into hundreds of automatically deployable apps.

## What updates after import?

Import copies profiles into `apps.json` once. Subsequent update runs consult **each application's source**, compare its version with Intune, download/verify/package newer releases and publish according to your groups and automatic setting. Importing a catalogue is not a live catalogue subscription: new catalogue entries or changed commands require another import or a deliberate profile edit. Reimport does not overwrite existing managed app settings.

See [PROFILE-GUIDE.md](PROFILE-GUIDE.md) for the supported JSON fields and installer selection examples.
