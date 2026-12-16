# Test checklist

Run these steps in a test tenant before production. Keep automatic publication and both cleanup policies off until you choose to test them. Do not disable endpoint protection to run the application.

## 1. Launch and catalogue

1. Extract the complete ZIP to a short local folder; open `IntuneAppAutomation.exe`.
2. Verify Applications, Connection, Activity and Automation open correctly, the logo/signature are present and Dark/Light/Windows appearance is readable.
3. Open **Add from catalogue**. Expect **5,410 complete profiles** in a fresh installation. Old local overrides may change that count.
4. Search for Mozilla Firefox or another approved app. Add it; tracking should be on and automatic publication off.
5. Open Configure. Change a harmless display setting, save and reopen. Resize the application list and expand More; controls should remain accessible.

## 2. Import and customization

1. Export complete profiles to a JSON file. Reimport it; matching profiles should not duplicate or overwrite your approved settings.
2. Create a draft custom profile with one missing setting. It should appear only in the preparation view and identify the missing field.
3. Check architecture, minimum Windows, icon, dependencies, groups and Cleanup controls. Both cleanup switches must start off.
4. For a manifest profile, switch arguments to fixed, edit them, save and reopen. Restore the original settings before packaging.

## 3. Connection and source metadata

1. Enter your sandbox tenant/client IDs and certificate or secret. Save and verify read access.
2. Read groups and Intune apps; check Activity shows successful reads. Select the intended sandbox group by name.
3. Track only the approved test app, then **Check versions**. It should report a source version without downloading a setup or publishing.
4. If the source is blocked by your proxy, stop that test and resolve access through your normal process; do not bypass the block.

## 4. Packaging

1. Review the selected app's context, commands, detection and download trust.
2. If testing an unpinned WinGet profile, explicitly enable **Connection → Installer verification**. Existing pinned publishers must still be enforced.
3. Choose **Package**. This step intentionally downloads the vendor setup and runs the Microsoft packaging utility; it should not install the app on the packaging device or publish to Intune.
4. Verify a `.intunewin` file, source metadata, hash/signature evidence, detection and the immutable release manifest are present. For MSI/declared DisplayVersion mappings, check the recorded detection version separately from the source release version.
5. Repeat without changing source/configuration. A compatible existing package should be reused; a changed command must prevent incompatible reuse.

## 5. Intune publication and updates

1. Set a short test display name and select only the sandbox group/intent you want. Enable Auto update for that app.
2. Publish to Intune. Confirm content upload, app properties, detection, requirements, icon and assignments in Intune.
3. Run again with the same version. Expect no duplicate application or new upload.
4. Validate a later version or controlled internal feed: expect a new Win32 version, preserved assignments and the configured supersedence behaviour.
5. Inspect Reconcile publication after any uncertain operation. It should confirm remote state without blindly repeating writes.

Device installation, upgrade and uninstall remain your Intune validation. Do not use a deliberately downgraded or altered public hash as an update test.

## 6. Complex packages and version safety

1. Configure an approved ZIP with its exact inner MSI/EXE path in **Configure → Packaging → Multi-file packaging**. Include a representative supplementary file and, for MSI, a valid MST. Verify the assembled `Contents` structure, command and transformed detection identity.
2. For a standalone MSP, enter the actual target Product Code and Patch Code. Verify update-only requirements, applied-patch detection and the vendor's patch-removal support.
3. Change a critical argument or package path. **Check versions** must stop for review. Inspect the exact difference in **More actions → Version safety**, approve with a reason and check again. Block a test version and confirm it cannot proceed.
4. With two disposable versions previously published by this tool, preview rollback. Confirm the previous groups and original notification/deadline settings before restoring. Inspect the bad-version block and both apps' assignments. Rollback restores assignments, not installed device versions.

## 7. Optional retention and scheduling

Test Intune retention only with disposable versions created by this tool. Choose the keep count explicitly; current, referenced and unresolved versions must be protected. Local cleanup is a separate option.

For unattended updates, save credentials and local trust activation under the task account. Import the exported task, give it batch-logon/filesystem/network/private-key access, and verify a run with the console closed. Do not assume a different account can decrypt a secret saved under your interactive account.

Record the app/version, operation, result and relevant Activity message for each failure. Avoid sharing secret values or access tokens.

## 8. Optional user dialogs — after manual build and signing

The notification component is supplied as source. Build and sign it as described in [User dialogs](USER-EXPERIENCE.md), and test it on a test machine before enabling it.

1. Preview the two-button notification and the exhausted/disabled-deferral state in Windows, Light and Dark, with/without a banner. Check editable/long text, equal button sizing, fixed footer, bottom-right placement, narrow displays and DPI. Preview buttons must affect no program, installer or counter.
2. On an approved disposable test device, **Close All and Install** must directly close only verified listed programs and wait for a fresh blocker-free check. Use disposable data: unsaved work can be lost. Closing apps manually must also let installation proceed without another confirmation.
3. Check unlimited deferrals and count boundaries 1/5/999. Each Snooze/X/Escape consumes one count and returns 1618 while allowed. The last explicit Snooze returns retry; the next notification has no Snooze/X. Confirm a failed installer retains state and successful install/uninstall clears only the matching app/intent state. New vendor versions must not reset an uncompleted deferral cycle.
4. Test day deadlines, disabled deferral and both timeout actions. An automatic timeout deferral that exhausts the limit closes apps; otherwise it returns retry. Exhausted policies must reject X/Escape postponement. A failed closure cannot launch the installer. Verify the Intune runtime budget and actual retry cadence. Test concurrent attempts, corrupt/inaccessible state and protected HKLM mutex/key permissions.
5. Check locked/no-user/multiple-session/foreign-owner/uncertain-PID cases and PID reuse. Blocking programs must cause retry; another user's app must remain open and no dialog may appear on the SYSTEM desktop.
6. Check user and SYSTEM native/multi-file install and uninstall paths. Standard uninstall labels must adapt; custom labels must remain as configured. Original installer codes must survive unchanged.
7. On 3010/1641, verify Intune applies the configured notifications/restart policy. Our helper must show no restart popup, reboot the device or create a reminder task. Test explicit Intune allow/force/suppress policies only as your deployment policy permits.
8. Test Windows notification quiet mode with defer/always/afterLimit settings. A suppressed notification starts the day clock but does not consume a counted Snooze. Check target Windows 10/11 Focus/Do Not Disturb behavior; a locked session must retry.
9. Test perform/skip/close modes separately. Close is an explicitly configured automatic process-closure policy. Leave the feature off until signed-component checks pass. Missing/mismatched helpers produce a packaging prerequisite; a crashed gate must return retry. Default-off native packages remain unchanged.
