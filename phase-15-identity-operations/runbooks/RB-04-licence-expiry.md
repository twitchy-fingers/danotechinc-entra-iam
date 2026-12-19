# RB-04: Licence expiry (22 December 2026)

**When:** evidence on **19–21 December**; changes on the morning of **22 December 2026**, before the trials end.
**Who:** Adaeze Nwosu, with Oliver Hughes. **Approval:** this runbook is ADR-0007's expiry runbook, moved to 22 December by ADR-0011. No licences will be bought.
**Why:** when Entra ID P2 and Entra Suite end, the tenant drops to Entra ID Free. Features that need a licence stop. The tenant must never be left without MFA or without a working administrator.

## What stops, and what that means

| Feature | Phase | After 22 Dec |
|---|---|---|
| Conditional Access (all policies) | 01, 07 | Stops applying. **MFA must come from security defaults instead.** |
| PIM (roles and groups), approvals, authentication context | 06, 07 | Eligible assignments can't be activated. **Admins need another way in.** |
| ID Protection risk policies and risky user reports | 07, 15 | No risk-based challenges; limited reporting |
| Lifecycle Workflows | 04 | Joiner/leaver tasks stop. Leavers must be disabled by hand |
| API-driven inbound provisioning | 04 | HR feed stops. Joiners must be created by hand |
| Dynamic groups | 05 | Memberships freeze at their last state |
| Group-based licensing | 05 | Irrelevant (licences gone) |
| Entitlement management, access reviews | 12, 13 | No new requests or reviews; history remains |
| Administrative units (scoped roles) | 06 | Scoped Helpdesk Administrator stops working as designed |

Configuration and history stay in the tenant and in this repository.

## Steps

### 19–21 December: evidence

1. Run every phase's evidence and test scripts one last time (list in [`phase-13-access-reviews`](../../phase-13-access-reviews/) evidence index), then:
   ```powershell
   python phase-13-access-reviews/scripts/python/build_evidence_index.py --as-of 2026-12-21
   ```
   No control should be `Missing`.
2. Export the configuration that will stop working: CA policies (`phase-07…/05-Test-ConditionalAccess.ps1` writes them), PIM settings (`phase-06…/06-Get-PimEvidence.ps1`), lifecycle workflows (`phase-04…/07-Get-JmlEvidence.ps1`), access packages (`phase-12…/04-Get-EntitlementEvidence.ps1`), reviews (`phase-13…/05-Get-AccessReviewEvidence.ps1`), KPIs (`phase-15…/03-Get-IdentityKpis.ps1`).
3. **RB-01 break-glass test** for both accounts. They're the one admin path that doesn't depend on any licence.

### 22 December, morning: keep MFA and admin access

4. **Give `adm.daniel.opara` an active Global Administrator assignment, time-bound to 30 days** (PIM → Microsoft Entra roles → Global Administrator → Add assignment → **Active**, end 21 Jan 2027, justification *RB-04 licence expiry*). Approved by Oliver Hughes. Activation won't work after today; this keeps one named, MFA-protected admin who isn't break-glass.
5. **Turn every Conditional Access policy off** (portal → Conditional Access → each policy → **Off**), then **enable security defaults** (Entra ID → Overview → Properties → **Manage security defaults** → Enabled). The two can't be on together; security defaults restore MFA for everyone and block legacy authentication.
   - Order matters: CA off, then security defaults on, in the same 10 minutes.
6. **Re-test break-glass** (RB-01, one account): security defaults can't exclude it, so it now gets an MFA prompt: its FIDO2 key satisfies it. If it can't sign in, **turn security defaults off and CA back on** until fixed.

### 22 December, afternoon: record

7. Note what stopped working, with screenshots, in `phase-15-identity-operations/evidence/20261222-licence-expiry.md`: CA policies show a licence warning; PIM shows eligibility without activation; Lifecycle Workflows show a licence message. This feeds Phase 18 (lessons learned).
8. Update [`docs/licensing.md`](../../docs/licensing.md): status *Expired 22 Dec 2026; security defaults on*.
9. Tell HR: from now on, joiners and leavers go to IAM by ticket with the HR change row attached. Kofi Owusu creates joiners and disables leavers by hand in the Entra admin center on the effective date, and records each against `hr-changes.csv`.

## Rollback

If a step breaks access: break-glass signs in (it's permanent Global Administrator), turns security defaults off and CA policies back on (they still work until the licences actually lapse), and the step is retried.
