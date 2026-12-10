# Manual validation of the portable delivery

Version 2.2 passed the local application and fixture checks in [LOCAL-VALIDATION.md](LOCAL-VALIDATION.md). The steps below are for you to perform in your approved test environment; live Intune and real packaging were excluded from this delivery's validation. Keep automatic publication and both cleanup policies off until you choose to test them. Do not disable endpoint protection to run the application.

## 1. Launch and catalogue

1. Extract the complete ZIP to a short local folder; open `IntuneAppAutomation.exe`.
2. Verify Applications, Connection, Activity and Automation open correctly, the logo/signature are present and Dark/Light/Windows appearance is readable.
3. Open **Add from catalogue**. Expect **5,139 complete profiles** in a fresh installation. Old local overrides may change that count.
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
2. Run updates. Confirm content upload, app properties, detection, requirements, icon and assignments in Intune.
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
