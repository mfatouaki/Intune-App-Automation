# Using Intune App Automation

The portable app manages your application configuration and uses the existing update engine. Its catalogue contains 6,653 configuration-complete profiles. That label does not certify a vendor installer or a device deployment.

## Add an application

Select **Add application** on the Applications page.

1. **Connection:** enter your App Registration details and select **Connect** (it saves, checks access and loads your groups), or **Continue offline** to configure an app without contacting Intune. A saved connection skips this step (Back returns to it).
2. **Application:** search the catalogue and select a profile. Popular apps are listed first; **Show apps that need extra settings** exposes entries needing settings. **Custom app** opens the existing source/installation/detection editor. **Manage catalogue** supports additions, edits, deletion, JSON import and HTTPS JSON API import.
3. **Groups:** pick groups by name (the list loads by itself when connected; type to search). A group ID can still be added under **Group not in the list? Add it by ID**. Choose Required, Available or Uninstall. Advanced deployment settings retain group schedules and notification settings.
4. **Summary:** review the app and choose its management mode. **Save application** saves configuration only. It does not launch a download, packaging or publication.

**Cancel** discards the assistant's draft and returns to Applications. Canceling the nested custom/advanced editor leaves the assistant's current draft unchanged. Neither action opens the catalogue or saves an application.

## Management modes

| Mode | Behaviour |
|---|---|
| Paused | Configuration is retained. Update checks and publication are disabled. |
| Check only | Versions can be discovered and compared. Automatic publication is disabled. |
| Automatic | Running updates or the scheduled task can discover, verify, package and publish newer versions to the included groups. |

Change the mode directly in an application row. Automatic requires complete settings and at least one included group. An incomplete app can be saved inactive as Paused. These modes use the existing `enabled` and `autoPublish` JSON fields.

## Main actions

**Check for updates** reads source versions. If read access was verified in the current session, it also compares with Intune. It does not download an installer.

**Publish to Intune (N apps)** downloads, verifies, packages and publishes eligible Automatic apps. While no app is Automatic with an included group, the button stays disabled and a hint below it explains what to set. A version already in Intune is reported as Up to date: changed settings such as programs to close apply to the next version. The count covers the configuration, including apps hidden by a search/filter. A filter only changes the visible list.

Open **More actions** below those buttons for separate comparison, download/packaging, reconciliation, catalogue management and JSON import. The row menu opens **Configure application**, **Version safety and rollback**, or **Remove from configuration**. Removal does not delete an Intune app.

## Advanced settings

The existing editor retains Application, Deployment, Packaging, Advanced, User experience and Cleanup sections. It supports custom commands and sources, detection, architecture, minimum OS, local app icons, dependencies, ZIP/MST/MSP settings and optional end-user notifications.

**Cleanup** contains separate local-package and Intune-version retention controls. Both remain off by default; each has its own version count. Active releases and rollback protection can prevent a version from being removed.

Advanced settings opened from the assistant apply to its draft. The application is saved only at the final Summary step. Existing unknown JSON fields, group dates and assignment settings are preserved when editing known fields.

### Follow a dependency

In **Configure application → Advanced → Dependencies**, select another configured application by name and choose **Add selected application**. The tool keeps its local identifier and follows its latest confirmed Intune version. **Auto install** controls whether Intune installs it if missing or only checks its detection. Fixed external Intune IDs remain available and never move automatically.

The prerequisite must already be published or associated with an existing published Win32 app before the dependent app is published. Both must use the same installation context. Circular and duplicate dependencies are rejected; removing a referenced configured app is blocked until the reference is removed.

After a prerequisite update is confirmed, the latest managed **Automatic** parents follow its new ID without repackaging an unchanged parent. Paused/Check only parents are left unchanged. Previously fixed references need to be changed to application references and published once to establish tracked history. Unpublished changes to the parent's dependency settings are not applied to its older publication. Uncertain changes require **Repair an interrupted publish**; it reads evidence without repeating remote writes.

### Review before publication

**Configure application** shows saved commands, detection, groups and customization. The assistant's Summary reviews the draft. Neither is a live publication preview: a dedicated preview would also resolve the current source version and compare the planned changes with current Intune state. That preview is not added in this release.

## Connection status

The chain icon and status show **Intune not verified**, **Checking Intune**, **Connected to Intune**, or **Intune access failed**. Saving credentials alone does not verify access. Connected requires a successful read report matching the visible tenant and connection details; its tooltip shows the last successful read time. Editing connection fields resets verification.

Every worker authenticates independently. A previous successful read is evidence of access, not a permanent Graph session.

## Appearance and activity

Choose **Windows**, **Light** or **Dark** at the bottom of the sidebar. Windows follows the current Windows application theme; the choice is saved locally. The initial window is bounded by your work area. Resize or maximize it to change the table space. Narrow windows allow horizontal scrolling; longer lists scroll vertically. The Applications page also scrolls when expanded **More actions** need more space, so every button remains reachable without maximizing.

Notepad++ and Firefox use bundled official identification images. A valid local icon selected in the editor takes priority. Applications without an available image keep their initials. Display images do not alter the icon selected for publication in Intune.

**Activity** displays results, errors, logs and the existing local-cleanup preview. **Automation** exports a task XML and provides the existing service-account prerequisites. Exporting a task does not register or run it.

## Reporting

Open **Reporting**, after Activity, for 7/30-day history, confirmed publication
counts, source/profile issues, recurring failures and dependency links updated.
Search by application and filter results; select a row for full versions, groups,
configured dates, details and the recommended action. No device installation
status or missing rollout date is invented.

**Export HTML/CSV** follows the current period and table filters. **Preview email**
opens a local latest-run preview using the email recap period; it never sends.
Expand **Microsoft 365 email reports** to save a sender, recipients and optional
enablement. Sending is off by default and needs mailbox-scoped Exchange permissions.
Saving does not authenticate or send. The page scrolls, including in compact
windows. See [Reporting and email](REPORTING.md).

## About

**About**, the last page, shows the version, PowerShell and Windows versions, the application and state folders, and the bundled Graph module, packaging tool and notification status. **Copy details** copies the version and environment for a support request, without folders, tenant or credential data. Links open GitHub only when clicked; nothing is checked online. The version at the bottom right of every page also opens About.

## Before production

Validate packaging, publication and deployment in a test tenant before using the application in production. See the [test checklist](TEST-CHECKLIST.md).
