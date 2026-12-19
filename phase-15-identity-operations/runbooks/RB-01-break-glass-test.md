# RB-01: Break-glass test

**When:** quarterly (next: March 2027) and **before 22 December 2026** as part of RB-04; and after any real use.
**Who:** Adaeze Nwosu performs; Oliver Hughes witnesses. **Time:** 20 minutes per account.
**Why:** an emergency account that has never been tested is a hope, not a control. Phase 01 created two cloud-only break-glass accounts with permanent Global Administrator, a FIDO2 key each, excluded from every CA policy, with an alert on every sign-in.

## Before

1. Tell the SOC (Priya Sharma) the time window, so the alert is expected, not ignored: **an unannounced break-glass alert is always P1 (PB-06)**.
2. Retrieve the credentials from where Phase 01 stored them (two people, sealed envelope or password manager vault with dual control).

## Test (each account)

1. Private browser window → <https://entra.microsoft.com> → the break-glass UPN → password → FIDO2 key.
2. **Expected:** signed in, **no** Conditional Access prompt beyond the key, Global Administrator active (**Roles and administrators → Global Administrator** lists the account as *Active, Permanent*).
3. Do nothing else. Sign out.
4. Check **the alert fired** within 15 minutes (the action group email from Phase 01).
5. **Sign-in logs** → filter on the account → **Conditional Access** tab: *Not applied* for every policy. If any policy applied, the exclusion has been lost: fix it before anything else (`phase-07-…/scripts/powershell/05-Test-ConditionalAccess.ps1` shows which).

## After

- Screenshots: the sign-in, the CA tab, the alert email → `phase-01-tenant-foundation/evidence/YYYYMMDD-breakglass-test.png`.
- Credentials back under dual control. If the envelope was opened, reseal and record who and when.

## After real use

Everything above, plus: rotate the password; review the audit log for every action taken with the account and attach it to the incident; check the FIDO2 key is accounted for; confirm group `GRP-CA-Exclude-BreakGlass` has exactly the two accounts.
