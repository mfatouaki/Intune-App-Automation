# Advanced application settings

Open **Configure → Advanced**, or **Catalogue → Edit → Advanced**. Catalogue entries and selected deployment configurations are independent snapshots; edit the selected application to change an existing automation configuration.

| Setting | Behaviour |
|---|---|
| Architecture | x64, x86 or ARM64. WinGet discovery selects that installer architecture. For GitHub/custom feeds, select the matching asset or JSON filters yourself. Detection paths must identify that variant. |
| Minimum Windows | Windows 10 release or Windows 11 release. Windows 11 uses an additional minimum build requirement; it does not send invented Windows 11 fields to Graph. |
| Restart behaviour | Installer return codes, allow, force or suppress. |
| Uninstall superseded version | False: Intune updates over the previous installation. True: Intune uninstalls the superseded version first. This is supersedence, not deletion of the old Intune object. |
| Application icon | Choose a local PNG/JPEG, up to 1 MB and 2048 pixels. It is copied into the immutable release and published as Intune app metadata. Changing the image requires preparing a new package. |
| Dependencies | Select another configured application by name to follow its newest confirmed Intune ID, or keep an external Intune Win32 ID fixed. Auto install installs missing dependencies; otherwise Intune checks detection only. Targets must be published in the same installation context. Cycles, duplicates and incompatible targets block publication. Automatic managed parents with unchanged dependency settings follow confirmed prerequisite updates; Paused/Check only parents are unchanged. |
| Local cleanup | Optional after successful publication, disabled by default. Keep at least 2 versions (default 3); minimum age defaults to 30 days. Only old published local payload/package directories are removed. Unpublished and uncertain releases, manifests, detection, icons and audit records are retained. |

Local cleanup settings are also in **Configure → Cleanup**. Manual local cleanup is available in **Activity → Clean old local packages**, with a confirmation preview. It keeps 3 versions and a minimum age of 30 days. Local archived packages cannot be republished from cache; existing Intune content is unchanged.

Intune retention is configured separately in **Configure → Cleanup** (or **Catalogue → Edit → Cleanup**). It is disabled by default. Choose 1–100 versions to keep (default 3). After a successful publication, the engine removes eligible older versions belonging to this tool in the connected tenant. It preserves the newest versions, the restored active version, pending rollback targets, changed assignments, dependencies, foreign supersedence and unresolved operations. A confirmed historical group move allows cleanup when that old version has no remaining assignments. Protected versions may exceed your count. It removes only journalled supersedence links to eligible older versions, preserving other relationships. Deletion is recorded and checked by readback; an uncertain result stops automatic retries. Keeping only one version can remove the older rollback versions. Local release and publication history are retained. Intune still controls installation, uninstall, dependency execution and device notifications.

Optional custom dialogs are configured in **Configure → User experience**. They use our own default-off WPF component, with Windows/light/dark theme and an optional logo. **Close All and Install / Snooze Install** and timeout/deferral policy control configured process closure. Snooze returns 1618. Intune controls restarts. The component is included in the release. Sign it with your own certificate if your policy requires signed binaries. See [User dialogs](USER-EXPERIENCE.md).

## JSON example

These are optional fields on an application entry, alongside its source, installation, detection and assignments:

```json
{
  "architecture": "x64",
  "minimumOS": "v11_23H2",
  "restartBehavior": "basedOnReturnCode",
  "uninstallPrevious": false,
  "iconPath": "C:\\Icons\\application.png",
  "dependencies": [
    { "appId": "my-runtime", "autoInstall": true },
    { "id": "11111111-2222-3333-4444-555555555555", "autoInstall": false }
  ],
  "intuneRetention": {
    "enabled": false,
    "keepVersions": 3
  },
  "cleanup": {
    "enabled": false,
    "keepVersions": 3,
    "minimumAgeDays": 30
  }
}
```

`my-runtime` must be the local ID of another configured application. The GUID is a fixed external dependency; it will not be changed automatically. Both identifiers and the image path above are examples. Select dependencies under **Configure application → Advanced**. Changing an existing fixed reference to a tracked application requires one parent publication to establish its snapshot. Follow-up maintenance changes relationships only, preserves assignments/supersedence, and stops for ownership changes or uncertain results. See [Interface guide](INTERFACE.md).

## Appearance

Use **Appearance → Windows / Dark / Light**. Windows follows the signed-in account's application theme and updates when it changes. Windows 11-style blue accents are used in both themes. Dark uses charcoal surfaces; Light uses soft grey and white surfaces. Your choice is saved in `state/appearance.json`, independently of deployment settings.

## Catalogue imports

The provider dropdown has been removed. **Import JSON** selects local files; **Import API** reads an HTTPS JSON metadata URL. The format is detected automatically. Internal adapters support our schema, WinGet JSON and compatible external declarative metadata; external scripts are not reused. Importing never enables publication or downloads installers.

## Retention preview and recovery

`Get-AFIntuneRetentionPlan $app` is a read-only preview once the engine is initialized and connected. `intune_retention_actions` in the local state database records the planned removals and relationship changes. `Confirm-AFIntuneRetentionAction <action-id>` performs read-only remote reconciliation: it clears uncertainty only when all planned versions are absent and retained relationships match. If some versions remain, review Intune and the recorded plan manually; the tool does not retry deletion.

**Advanced actions** expands below **Check for updates** and **Publish to Intune**. **Version safety** in that area opens version blocks, profile reviews and assisted assignment rollback. The Applications page scrolls when the expanded controls need more height. See [Packaging and version safety](PACKAGING-SAFETY.md).
