# Conflicting-process notifications

Intune App Automation includes its own optional WPF notification, **off by default**. Its actions and policy follow the documented Patch My PC Publisher conflicting-process notification: **Close All and Install / Snooze Install**. Intune owns installation retries and restart notifications.

## Configure

Open **Configure → User experience**, or **Catalogue → Edit → User experience**. Add this fragment to an existing application entry; it is not a complete catalogue profile:

```json
{
  "deferIfRunning": ["notepad++.exe"],
  "userExperience": {
    "enabled": false,
    "theme": "Windows",
    "logoPath": "",
    "organizationName": "IT",
    "timeoutMinutes": 105,
    "policy": {
      "mode": "notify",
      "allowDeferral": true,
      "deferType": "count",
      "deferLimit": 5,
      "timeoutAction": "defer",
      "focusAssist": "defer"
    },
    "texts": {
      "closeTitle": "An update is ready",
      "closeMessage": "Save your work before updating {appName}. Close All and Install closes the listed apps; unsaved changes may be lost.",
      "closePrimaryButton": "Close All and Install",
      "closeLaterButton": "Snooze Install",
      "deferralMessage": "You can postpone this installation. Intune controls the next attempt.",
      "enforcedMessage": "This installation can no longer be postponed. Save your work. The listed apps will close when the countdown ends.",
      "countdownMessage": "Time remaining: {minutes} minute(s)."
    }
  }
}
```

Omitted or blank text uses the default. Customize seven texts, organization name and a packaged local PNG/JPEG logo (up to 1 MB, 2048 × 2048 pixels). A 370 × 100 banner works well. The compact notification appears at the bottom right; Windows/light/dark appearance and Windows accent are supported.

Text variables: `{appName}`, `{version}`, `{organizationName}`, `{minutes}` (remaining countdown), `{remainingDeferrals}` and `{deferUntil}`. Buttons are bounded to 120 characters, titles to 200 and messages to 2,000; expanded values are also bounded. Standard labels adapt for uninstall. Administrator overrides remain as written.

## Process policy

| Mode | Result when a listed process is running |
|---|---|
| `notify` | Display the notification and apply the configured deferral/timeout policy. |
| `perform` | Let the installer run without closing programs or showing a notification. |
| `skip` | Return retry code 1618 without installation or notification. |
| `close` | Close the listed programs and proceed, without a notification. |

No running listed process means the gate proceeds immediately. **Close All and Install** directly closes the listed processes and continues only after a fresh check confirms they are gone. There is no second force-confirmation step. Unsaved work may be lost, including on configured automatic closure.

Only configured executable names are eligible. Every termination checks the actual process handle, PID, creation time, executable name, owner and session. Another user's, unidentified or unavailable session returns retry. The component never closes a process tree or prevents processes from reopening.

## Deferral and timeout

| Setting | Behavior |
|---|---|
| `allowDeferral: false` | No Snooze; close apps at timeout. |
| `deferType: unlimited` | Unlimited snoozes. This is the omitted-policy default. |
| `deferType: count` | Allow 1–999 snoozes, using `deferLimit`. |
| `deferType: days` | Allow 1–15 days from the first notification, using `deferLimit`. |
| `timeoutAction: defer` | Timeout records an automatic snooze. If this consumes the limit, close apps and proceed; otherwise return 1618. Default. |
| `timeoutAction: close` | Close apps and proceed when the notification timer expires. |

Using the last available **Snooze Install** returns 1618. On the next attempt, Snooze and the dismiss button disappear; the countdown still lets the user save work. X and Escape count as a snooze only while deferral is allowed. Once the limit is exhausted, closing the notification cannot postpone the installation.

The timer is monotonic and owned by the gate; the UI cannot move it forward. Default timeout is 105 minutes, giving a 120-minute Intune execution window with a 15-minute installation buffer. Accepted timeouts are 1–1425 minutes; notification publication sets `maxRunTimeInMinutes` to at least 120 and at most 1440. Increase the timeout/budget if your installer needs more time.

Intune controls retries. A snooze does not promise installation exactly N hours later, and no separate retry task, service or background agent is created.

## Windows notification availability

`focusAssist` supports `defer` (default), `always` and `afterLimit`. The user-session helper reads Windows notification availability through `SHQueryUserNotificationState`. Suppressed notifications return retry; `afterLimit` displays the notification once deferrals are exhausted.

A notification that would have appeared starts the day-limit clock. It does not consume a count-based snooze when no notification was displayed. This is an explicit implementation choice: the publisher documentation does not specify that counter detail. Windows 11 Do Not Disturb/Focus availability must be validated on the target Windows versions. Locked or foreign sessions always retry; there is no unattended force-close path.

## State, completion and Intune

Deferral state is keyed by **stable application ID + install/uninstall intent**, across vendor versions. An application rename retains its state if its ID stays the same. Changing the ID starts separate state.

SYSTEM packages store it in HKLM; user-context packages use HKCU. The key is `Software\IntuneAppAutomation\PromptDeferrals\<SHA-256 of app ID and intent>`. SYSTEM state grants write access only to SYSTEM and administrators; existing permissions and typed values are checked. A bounded mutex serializes changes. Corrupt or inaccessible state returns retry instead of attempting automatic closure.

The native wrapper calls `--complete` only after vendor results 0, 1707, 3010 or 1641. Completion removes that app/intent's state. A reset failure is logged and cannot replace the original vendor result; failed installation retains its deferrals. Reset-on-success across versions is our documented lifecycle choice, not a claim about private publisher internals.

Intune receives the original installer return code and the administrator-selected restart behavior. Configure restart grace and notifications in **Deployment**. This component creates no restart popup, reboot command or reminder task. Older recognized restart and force-confirmation fields migrate out on save; existing published packages retain their content.

## Build and validate

The notification component (version 1.2.0) is included in the release as `engine\tools\UserPrompt\IntuneAppAutomation.UserPrompt.exe`, with its source in `client\UserPrompt`. To rebuild it, or to sign it with your own code-signing certificate:

```powershell
.\client\UserPrompt\Build-UserPrompt.ps1
.\Sign-Release.ps1 -Thumbprint 'YOUR-CODE-SIGNING-CERTIFICATE-THUMBPRINT'
```

The manual build uses local .NET Framework/WPF assemblies and downloads nothing. Building/signing updates the helper's runtime-inventory SHA-256. Package preparation refuses to enable the feature until a matching helper exists.

**Preview notification** uses mock process names; both buttons close the preview without touching processes, saved counters or installers. To preview the enforced state, set Allow Snooze to false in the editor without saving.

Validate the signed component's user/SYSTEM paths, state ACLs, process closure, display scaling, Windows notification availability and Intune retries in a test environment.

Microsoft documents interactive Win32 installations and forced UI-session techniques as unsupported. This optional component is our separate endpoint interaction layer; it is not a native Intune interactive-install feature.

## References

- [Microsoft Win32 deployment](https://learn.microsoft.com/en-us/intune/app-management/deployment/win32)
- [Test checklist](TEST-CHECKLIST.md)
