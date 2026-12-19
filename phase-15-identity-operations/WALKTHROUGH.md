# Phase 15 Walkthrough, Part A: Risk Triage and Identity Operations

**Goal:** Stand up the SOC's identity triage (queue, playbooks, least-privilege response, action log), prove it with two live exercises against licensed users, run the operational runbooks, and start measuring.

**When:** 17–18 December 2026, inside the licence window. RB-04 runs on 22 December. Part B follows Phase 14.
**Time:** About 4 hours, plus 1 hour of tabletops.
**Performed by:** Priya Sharma's SOC team, with Kofi Owusu (IAM) and Grace Robinson (service desk). In the lab, you play each of them.

## Prerequisites

- Phase 07 complete: CA200 and CA201 enforced at least to **Ring 2** (which includes the licensed cohort, so Poppy Jones and Kwame Asante). Check:
  ```powershell
  ..\..\..\phase-07-zero-trust-conditional-access\scripts\powershell\05-Test-ConditionalAccess.ps1
  ```
- Phase 01's diagnostic setting streams `SigninLogs`, `AuditLogs`, `RiskyUsers` and `UserRiskEvents` to `log-danotech-identity-prd-eus` (for the KQL).
- Tor Browser installed on your PC, for Step 4.
- Microsoft Authenticator on your phone for Kwame (registered in Phase 12).

Scripts run from `phase-15-identity-operations\scripts\powershell\`. Each step says which account and role.

| Part | Steps | What |
|---|---|---|
| A | 1–3 | Prepare: user reporting, people, roles |
| B | 4–7 | Exercises: risky sign-in, MFA fatigue, persistence check, tabletops |
| C | 8–11 | Operations: daily triage, credential rotation, KPIs, the 22 December runbook |
| D | 12 | Evidence |

---

# Part A: Prepare

## Step 1: Let users report MFA prompts they didn't start

**Why:** when someone gets a push they didn't trigger, the attacker already has their password. Without this setting, the user's only option is to deny it and hope; with it, denying offers **Report**, and the report raises their user risk to **high** at once. CA201 and the SOC queue pick it up from there. That's the signal Kwame didn't have in August.

With the same admin account and role you used for the authentication methods policy in Phase 07 Step 2. (Changing method settings needs **Authentication Policy Administrator**; Conditional Access Administrator can't. If that role isn't in your Phase 06 model, it's the same kind of gap as Phase 12's External Identity Provider Administrator: activate Global Administrator for this one change and note it in your PR.)

**Entra ID → Authentication methods → Settings → Report suspicious activity:** **State: Enabled**, **Target: All users**, reporting code `0` → **Save**.

## Step 2: Prepare the people

**Poppy Jones** (London AE) and **Kwame Asante** (CFO) are the exercise subjects; both are in the licensed cohort, so ID Protection evaluates them fully.

1. **Poppy:** TAP and Authenticator if she hasn't signed in yet:
   ```powershell
   ..\..\..\phase-04-jml-lifecycle\scripts\powershell\06-New-TemporaryAccessPass.ps1 -UserPrincipalName poppy.jones@danotechinc.onmicrosoft.com, damilola.okafor@danotechinc.onmicrosoft.com
   ```
   Register Authenticator for both at <https://aka.ms/mysecurityinfo>.
2. **Known passwords for Poppy and Kwame.** Provisioned accounts have random passwords nobody knows, and both exercises start with a password. As `adm.kofi.owusu` with User Administrator: **Users → Poppy Jones → Reset password** → copy the temporary password → sign in as Poppy in a private window, set a new one, and record it in `%USERPROFILE%\danotech-secrets\phase15.txt`. Repeat for Kwame.
3. **Kwame's Authenticator must be able to receive a push** (number matching). If his only method is a passkey, add **Microsoft Authenticator** (push) at <https://aka.ms/mysecurityinfo> as Kwame. Step 6 removes the need for it again.

## Step 3: Check the roles

| Account | Role | How |
|---|---|---|
| `damilola.okafor` (daily) | Security Reader, standing via `GRP-DYN-JOB-SEC-SOC` | Already there (Phase 06) |
| `adm.priya.sharma` | Security Operator | Eligible (Phase 06): activate when Step 5 needs it |
| `adm.grace.robinson` | Helpdesk Administrator, AU-Workforce | Eligible: activate in Step 5 |

Every activation in this phase uses the incident number as its justification. The response script needs consent for `IdentityRiskyUser.ReadWrite.All`, `User.RevokeSessions.All` and `User.EnableDisableAccount.All` in Microsoft Graph PowerShell: the first run as each admin asks for it.

---

# Part B: Exercises

## Step 4: A risky sign-in that remediates itself: Poppy Jones (PB-01)

**Why:** most risk should close without an analyst. This proves CA200 does that, and that the SOC still sees it.

1. **Make Tor exit in the US.** CA002 blocks countries DanotechInc doesn't operate in, and a random Tor exit would just be blocked by CA002, before CA200 ever applies. Close Tor Browser, open its `torrc` file (`Tor Browser\Browser\TorBrowser\Data\Tor\torrc`) and add:
   ```
   ExitNodes {us}
   StrictNodes 1
   ```
   Restart Tor Browser.
2. In Tor Browser go to <https://myapps.microsoft.com> and sign in as **Poppy** with her password.
3. **Expected:** an **extra MFA prompt** even if she has just done MFA elsewhere (CA200: sign-in frequency *every time* for risky sign-ins). Approve it on the phone. My Apps opens.
4. As **Damilola** (daily account), **ID Protection → Risky sign-ins**: Poppy, **Anonymous IP address**, risk state **Remediated**. Open it: the **Conditional Access** tab shows CA200 *Success*.

An *atypical travel* detection (London to the US) may appear hours later: it's calculated offline. That's expected, and it's the next exercise for the queue.

## Step 5: MFA fatigue: Kwame Asante (PB-02)

**Why:** this replays the August incident, with the controls built since then.

**Open an incident:** `INC-2026-1217-02`, *Suspected MFA fatigue, Kwame Asante (CFO)*.

1. **The attack.** Private window (not Tor) → <https://myapps.microsoft.com> → Kwame's email and **password**. Authenticator on your phone shows *Approve sign-in?* with a number. Close the browser tab without entering it, open another private window and repeat: 4 or 5 times within a few minutes.
2. **Kwame reports it.** On the last prompt, on the phone: **No, it's not me** → **Report**.
3. **The queue** (as Damilola, daily account):
   ```powershell
   ./01-Get-RiskTriageQueue.ps1
   ```
   **Expected:** Kwame at **P1**, *High risk on an executive or finance approver*, detections `userReportedSuspiciousActivity`, playbook **PB-02**, SLA one hour. Damilola pages Priya.
4. **Investigate** (as Damilola): run [`kql/mfa-fatigue.kql`](kql/mfa-fatigue.kql) in the identity workspace (allow 5–15 minutes for logs to arrive). **Expected:** Kwame, 5+ prompts in one 15-minute bin, `ReportedAt` filled. Then [`kql/risk-user-timeline.kql`](kql/risk-user-timeline.kql) with `who` set to Kwame: no successful sign-in from the attacker's session (you never entered the number). **Key question answered: no prompt was approved.**
5. **Contain, part 1: the SOC** (as `adm.priya.sharma`, Security Operator activated with justification `INC-2026-1217-02`):
   ```powershell
   ./02-Invoke-RiskResponse.ps1 -UserPrincipalName kwame.asante@danotechinc.onmicrosoft.com -Action ConfirmCompromised -Incident INC-2026-1217-02 -Reason 'MFA fatigue reported by user; password known to attacker'
   ```
6. **Contain, part 2: the service desk** (as `adm.grace.robinson`, Helpdesk Administrator activated, same incident):
   ```powershell
   ./02-Invoke-RiskResponse.ps1 -UserPrincipalName kwame.asante@danotechinc.onmicrosoft.com -Action RevokeSessions -Incident INC-2026-1217-02 -Reason 'Containment for MFA fatigue; sessions invalidated'
   ```
   **Why two people:** Priya judges the incident; Grace has the rights to lock someone out. Neither can do both. (Try `-Action Contain` as Priya first if you want to see it: the revoke step fails with a permissions error, which the log records.)
7. **Call Kwame** (out of band): it was the attack he reported; a password change is coming.
8. **Recovery** (as Kwame, new private window): sign in. **Expected:** MFA, then **Update your password** (CA201). Set a new one and record it.
9. **ID Protection → Risky users → Kwame:** risk state **Remediated**.

## Step 6: Close the gap: persistence check and a passkey for Kwame (PB-03)

1. **Persistence check** (as `adm.kofi.owusu`, User Administrator): **Users → Kwame Asante → Authentication methods.** Every method should be one Kwame registered (Phase 12 dates). An unknown phone or Authenticator would be the attacker's way back in after the password change: delete it. Also check **Audit logs** filtered by Kwame since the incident started: nothing he didn't do.
2. **Harden:** as Kwame, at <https://aka.ms/mysecurityinfo> → **Add sign-in method → Passkey in Microsoft Authenticator.** Then remove the push method you added in Step 2.3. With a passkey, a stolen password gets an attacker nothing to push.
3. **Close the incident** with: queue row, KQL output, two actions from `evidence\risk-actions-log.csv`, *no prompt approved*, *no persistence found*, *passkey registered [date]*.

## Step 7: Tabletops: PB-04 to PB-07

Some attacks can't be safely simulated. A tabletop walks the playbook with the people who would do it and records the decisions. One hour with Priya Sharma, Adaeze Nwosu and Lucía Herrera (for PB-07). For each, write the answers in `evidence\20261218-tabletop-notes.md`:

| Playbook | Scenario | Questions to answer |
|---|---|---|
| PB-04 | Poppy's atypical-travel detection from Step 4 turns out to be a replayed session token | Which step comes first and why? Which of DanotechInc's apps support CAE? What would a compliant-device policy have changed? |
| PB-05 | Run [`kql/consent-grants.kql`](kql/consent-grants.kql) for real | Is every grant an admin consent from Phases 05–08? Which phase is each one? Who could still consent? |
| PB-06 | `adm.diego.ramirez` gets `unfamiliarFeatures` at 03:00 from Brazil | Who disables it if Adaeze is on leave? Which scripts prove CA and PIM weren't changed? |
| PB-07 | Kestrel reports Akua Frimpong's Okta account was phished | Which Phase 12 setting makes removal automatic? What does DanotechInc ask Kestrel to do? |

---

# Part C: Operations

## Step 8: The daily triage routine (RB-03)

Run [RB-03](runbooks/RB-03-daily-risk-triage.md) once now as Damilola, and once on 18 December. Expected on the 18th: Kwame is no longer in the queue (remediated); Poppy may appear for the offline atypical-travel detection. Work her row with PB-01: she confirms the Tor test was hers, so:

```powershell
./02-Invoke-RiskResponse.ps1 -UserPrincipalName poppy.jones@danotechinc.onmicrosoft.com -Action ConfirmSafe -Incident INC-2026-1218-01 -Reason 'User confirmed: SOC exercise PB-01 via Tor (US exit), 17 Dec'
```

(As `adm.priya.sharma` with Security Operator.) Also run `kql/admin-risk.kql`: **expected: no rows**. Any row is a P1.

## Step 9: Credential rotation (RB-02)

If the Danotech Expenses secret wasn't rotated in Phase 12 or 13, do it now with [RB-02](runbooks/RB-02-credential-rotation.md). Then list what's next to expire, so the January rotations are planned:

```powershell
..\..\..\phase-13-access-reviews\scripts\powershell\03-Export-NhiAttestation.ps1
```

The WordPress, Keycloak and Okta secrets from Phase 08 should show **ExpiringSoon** with early-January dates. Put the rotations in the calendar for the first week of January, owner Kofi Owusu.

## Step 10: KPIs

```powershell
./03-Get-IdentityKpis.ps1
```

**Expected** (roughly; your numbers depend on how many people have signed in):

| KPI | Expect | Why |
|---|---|---|
| Risky users open | 0 (GREEN) | Kwame remediated, Poppy confirmed safe |
| Self-remediated % | High | Poppy's CA200, Kwame's CA201 |
| MFA capable % | **RED** | Most of the 200 provisioned users never signed in; only the cohort and personas registered |
| Admin passkey % | 100% (GREEN) | Phase 07 |
| Standing privileged | 0 (GREEN) | Phase 06; break-glass excluded |
| Credentials expiring | **RED** or AMBER | The Phase 08 secrets |
| Review decisions by a person % | GREEN | Phase 13; Femi was the only default |

A RED that's explained is still RED: write the explanation next to it in the weekly review (for MFA capable: *lab: 200 provisioned users, about 40 have ever signed in*). Hiding it by changing the target would make the KPI useless.

## Step 11: Prepare for 22 December (RB-04)

Read [RB-04](runbooks/RB-04-licence-expiry.md) with Adaeze and Oliver now, not on the day. Put three entries in the calendar:

- **19–21 Dec:** RB-04 evidence steps 1–3 (includes the **RB-01** break-glass test).
- **22 Dec, morning:** RB-04 steps 4–6 (active GA for `adm.daniel.opara`; CA off, security defaults on; break-glass re-test).
- **22 Dec, afternoon:** RB-04 steps 7–9 (record what stopped).

---

# Part D: Evidence

## Step 12: Collect and commit

`evidence\` should contain:
- `…-risk-triage-queue.csv`: 17 Dec (Kwame P1) and 18 Dec
- `risk-actions-log.csv`: ConfirmCompromised (Priya), RevokeSessions (Grace), ConfirmSafe for Poppy; any failed attempt (Priya trying RevokeSessions) is evidence too
- `…-identity-kpis.csv` and `kpi-history.csv`
- `20261218-tabletop-notes.md`
- Screenshots: the *Report suspicious activity* setting; Poppy's risky sign-in with CA200 *Success*; Kwame's Authenticator *Report* screen; the fatigue KQL result; Kwame's forced password change; Kwame's risk *Remediated*; Kwame's methods after the passkey

Rebuild the evidence index so Phase 15's files are picked up by Phase 17 later:

```powershell
cd ..\..\..
python phase-13-access-reviews/scripts/python/build_evidence_index.py
```

Remove the `ExitNodes` lines from Tor's `torrc`. Commit and open a PR to **Phase 15 Identity operations (Part A)**, label `risk:medium`.

## Validation checklist

- [ ] *Report suspicious activity* enabled for all users
- [ ] Poppy: anonymous IP detection, CA200 challenge passed, remediated
- [ ] Kwame: report → P1 in the queue → KQL shows burst, nothing approved → confirmed compromised (Priya) → sessions revoked (Grace) → password changed (CA201) → remediated
- [ ] Persistence check done; Kwame has a passkey
- [ ] Tabletops PB-04 to PB-07 recorded
- [ ] Daily triage run twice; admin-risk KQL empty
- [ ] Expenses secret rotated; January rotations scheduled
- [ ] KPIs recorded, REDs explained
- [ ] RB-04 rehearsed and scheduled for 22 December

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Tor sign-in blocked with *AADSTS53003* | CA002: the exit isn't in an operating country | `ExitNodes {us}` / `{gb}` with `StrictNodes 1`; restart Tor Browser |
| No anonymous IP detection | Tor exit not on Microsoft's list yet, or Poppy isn't licensed | Try a new circuit (**New Identity**); check `GRP-LIC-EntraSuite` membership |
| No extra MFA on the Tor sign-in | Poppy isn't in CA200's current ring | Phase 07 Ring 2 or 3 |
| No **Report** option on the denied push | Setting not saved, or an older Authenticator version | Step 1; update the app |
| Kwame not in the queue after reporting | Detection takes a few minutes | Wait 5 minutes and rerun |
| `02`: `403` on ConfirmCompromised | Security Operator not active, or `IdentityRiskyUser.ReadWrite.All` not consented | Activate in PIM, `Disconnect-MgGraph`, rerun and consent |
| `02`: `403` on RevokeSessions as Grace | Kwame isn't in AU-Workforce, or the scope isn't consented | Check AU membership (Phase 06); consent `User.RevokeSessions.All` |
| Kwame isn't asked to change his password | CA201 not enforced for him, or he signed in with a passkey only | Check the sign-in's CA tab; CA201 needs a password sign-in to force a change |
| KQL returns nothing | Logs not arrived yet (5–15 min), or diagnostic setting missing a category | Wait; check Phase 01's diagnostic setting |
| `03`: sign-in or registration report fails | `AuditLog.Read.All` / `UserAuthenticationMethod.Read.All` not consented | Consent when prompted (needs an admin) |

**Part B** (Sentinel rules, automation, workbook) is added after [Phase 14](../phase-14-logging-monitoring/).
**Next:** back to the post-window order: [Phase 09](../phase-09-cloud-iam/).
