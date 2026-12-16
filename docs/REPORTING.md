# Reporting and Microsoft 365 email

Reporting shows the update engine's recorded work: versions checked, confirmed
publications, configured groups and deadlines, dependency links updated, failures
and recommended actions. It does not measure installation success on devices;
that remains in Microsoft Intune.

## Use the tab

1. Open **Reporting**, after Activity.
2. Choose **7 days** or **30 days** and optionally search for an application.
3. Filter the table by **All results**, **Changes and errors** or **Needs attention**.
4. Select a row for its full versions, groups, schedule, details and recommended action.
5. Use **Export HTML** or **Export CSV** to export the selected period and filters.
6. **Preview email** opens a locally generated document. It shows the latest recorded
   update run and the configured email recap period, independently of table filters.

![Reporting tab with demonstration data](reporting-dark.png)

See the [light appearance](reporting-light.png) and a [generated example email](report-example.html). Both use fictional offline results.

Counters cover the period and application search; the result filter limits the table.
Repeated confirmations of the same Intune application and duplicate run/console
logs are counted once. Recurring issues count distinct executions. Attention uses
the newest relevant evidence: a successful source-only check cannot clear an
unresolved packaging or publication failure. Recurrence remains historical even
after an issue recovers.

Group names and dates come from the run's saved settings snapshot. Older reports
without a snapshot fall back to the current application configuration. Missing
dates show **Not scheduled**; no rollout wave or device progress is invented.
Unreadable report files appear as history issues. Only available local history is
reported; copying the portable app without its state does not recover prior runs.

## Enable email

Sending is **disabled by default**. Preview, export and Save never send or authenticate.

In **Reporting → Microsoft 365 email reports**, enter a sender mailbox, recipients
separated by semicolons, and a 7-day or 30-day recap. Complete the mailbox permission
setup below, then enable **Send reports after changes or errors** and save.

```json
"reporting": {
  "email": {
    "enabled": false,
    "sender": "updates@contoso.com",
    "to": ["admin@contoso.com"],
    "summaryDays": 7
  }
}
```

This is an optional section of `apps.json`, not a separate application catalogue.
Existing reporting/Teams settings and unknown metadata are preserved on save.
Up to 50 plain recipient addresses are supported. No mailbox password is stored.

The same CLI used by the GUI and scheduled task sends one report after a **Check**,
**Prepare**, **Publish** or **Reconcile** run containing a change, error, deferral or
follow-up warning. Quiet up-to-date runs send nothing. Read-only Connection/Groups/Apps
operations, configuration saves and previews send nothing.

The email contains the current run's changes, previous/new versions, configured
groups/deadlines, exact sanitized issues and recommended actions, plus automation
health and the selected period recap. The first 30 changed results are included;
the full result list remains in Reporting/CSV. The bundled logo is an inline
attachment; the message needs no remote image request or script.

## Microsoft 365 permissions

Email uses the **existing tenant and App Registration identity**. Its narrow mail
connector can authenticate with the existing saved secret or certificate, and
only submits to `https://graph.microsoft.com/v1.0/users/<sender>/sendMail`. It does
not call Intune routes. Normal update permissions remain unchanged.

An Exchange Online administrator must grant **Application Mail.Send** through
**Exchange Application RBAC**, scoped to the designated sender mailbox. Do not add
a tenant-wide Entra `Mail.Send` application permission: Entra and Exchange grants
are additive, so a broad grant would defeat the mailbox restriction.

The following is a setup example for that administrator, not an action performed
by the application. Replace every placeholder. The Enterprise application object
ID is the **service principal object ID**, not the App Registration object ID.

```powershell
# Use your organization's existing Exchange Online administration tooling.
Connect-ExchangeOnline

New-ServicePrincipal -AppId '<application-client-id>' `
    -ObjectId '<enterprise-application-object-id>' `
    -DisplayName 'Intune App Automation reporting'

New-ManagementScope -Name 'IAA-Reporting-Mailbox' `
    -RecipientRestrictionFilter "PrimarySmtpAddress -eq 'updates@contoso.com'"

New-ManagementRoleAssignment -Name 'IAA-Reporting-Send' `
    -App '<enterprise-application-object-id>' `
    -Role 'Application Mail.Send' -CustomResourceScope 'IAA-Reporting-Mailbox'

Test-ServicePrincipalAuthorization -Identity '<enterprise-application-object-id>' `
    -Resource 'updates@contoso.com'
```

If the Exchange service principal already exists, reuse it. Verify that the
designated mailbox is in scope and a different mailbox is out of scope. Review
existing Entra/Exchange mail grants and allow permission changes to propagate.
Do not enable production sending before this scope is verified.

Reference: [Microsoft Exchange Application RBAC](https://learn.microsoft.com/en-us/exchange/permissions-exo/application-rbac).

For scheduled execution, the task account needs the same saved credential or
certificate private-key access, write access to state and Microsoft 365 network
access. The app does not configure Exchange permissions or install an extra module.
Its Microsoft Graph authentication module is already bundled.

## Send states and failures

| State | Meaning |
|---|---|
| Disabled | Sending is off. |
| Quiet | No changes or errors; nothing sent. |
| Accepted | Microsoft 365 returned HTTP 202. Delivery is not independently confirmed. |
| Rejected / Failed | The request was rejected, or settings/preparation/authentication failed. |
| Sending / Unknown | Acceptance is unconfirmed. Check the sender's Sent Items or message trace. |
| In progress | Another worker holds this execution's send lock. |

A stable execution ID and local journal prevent automatic resending of the same
run. SDK submission retries are disabled. A timeout, interrupted worker, unreadable
journal or ambiguous response does not authorize another send. A later new engine
run may generate its own report. Do not delete a send journal to force a retry
without checking Sent Items/message trace first.

Mail failures do not change the update run's exit code or undo a publication. The
Reporting tab shows the latest send state. Known credentials, bearer tokens,
signed URL parameters and local paths are masked; raw logs and connection objects
are not copied into the email. CSV text is protected against spreadsheet formulas.

Files are stored under:

- `state/logs/run-<execution-id>.json`: update results and send state.
- `state/reporting/email/<execution-id>.json`: bounded send journal, without message
  payload, recipient addresses or secrets. Adjacent lock files protect concurrency.
- `state/reporting/preview/email-preview.html`: local preview, overwritten on demand.

The engine must be running to send. A stopped scheduler, unavailable network or
broken authentication cannot reliably email its own failure; independent monitoring
is outside this feature.

## Before production

Check mailbox scope, sending and delivery in a test tenant before enabling email
in production. See the [test checklist](TEST-CHECKLIST.md).
