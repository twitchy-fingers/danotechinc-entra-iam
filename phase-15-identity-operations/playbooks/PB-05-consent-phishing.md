# PB-05: Consent phishing (illicit consent grant)

**Signals:** an app consent or permission grant in the audit log that didn't come through the admin consent workflow; an app with broad delegated permissions (`Mail.Read`, `Files.Read.All`, `offline_access`); an unknown app in the AR-06 attestation flagged `NotInRegister`. **P2**.
**Why DanotechInc is mostly protected:** Phase 01 disabled user consent. An attacker's app can only get access if an **admin** grants it, so this playbook is mostly about admins being tricked, and about catching it if the setting ever changes.

## Steps

1. **Find it:** [`kql/consent-grants.kql`](../kql/consent-grants.kql) (last 30 days). Rows with `AdminConsent = false` shouldn't exist; `Broad = true` needs a reason.
2. **Contain** (Application Administrator, through PIM): in **Enterprise applications → the app → Properties**, set **Enabled for users to sign in** to **No**. Then **Permissions → Review permissions** and revoke the grants. Disabling first stops use immediately; it's reversible if the app turns out to be legitimate.
3. **Who consented, and why?** If an admin consented after a phishing email: treat that admin as **PB-06**.
4. **What did the app access?** Service principal sign-ins (Enterprise app → Sign-in logs → Service principal sign-ins) and, in production, mailbox and file audit logs.
5. **Check the setting is still off:** `phase-01-tenant-foundation/scripts/powershell/04-Set-TenantHardening.ps1` compares and reports.
6. **Register or remove:** a legitimate app goes into the AR-06 app register with owners; anything else is deleted 30 days after being disabled.

## Lab exercise

Run the KQL. The expected result: only admin consents from Phases 05–08 (Expenses, finance export, WordPress, Keycloak, Okta). Note each against its phase.
