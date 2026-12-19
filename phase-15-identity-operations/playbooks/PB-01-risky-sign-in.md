# PB-01: Risky sign-in

**Signals:** `anonymizedIPAddress`, `unfamiliarFeatures`, `atypicalTravel` / `impossibleTravel`, `maliciousIPAddress`, `suspiciousBrowser`. Usually **P3–P4**; P1 if the user is an admin or VIP.
**Who:** triage analyst (Damilola Okafor, Jessica Johnson or Musa Afolabi, read-only); responder with Security Operator (Priya Sharma or Ashley Johnson).

## What Conditional Access already did

CA200 asked for MFA again on the medium or high-risk sign-in. Three outcomes:

| CA200 result | Meaning | Next |
|---|---|---|
| `success` and risk state `remediated` | The user passed MFA: probably them | Step 2, quick check, then close |
| `failure` | A sign-in with the right password failed MFA | Treat as **PB-03**: someone else has the password |
| Not applied | The user isn't in the policy, or the app is excluded | Find out why: a coverage gap is its own finding |

## Steps

1. **Triage** (analyst). From the queue row: who, which detections, countries, CA results. Run [`kql/risk-user-timeline.kql`](../kql/risk-user-timeline.kql) for the user over 7 days.
2. **Ask the user** (out of band): *Were you on a VPN, Tor, travelling, or a new device at [time]?* Compare with their home country and usual apps.
3. **Decide:**
   - Activity confirmed and fits (VPN on a work trip): `02-Invoke-RiskResponse.ps1 -Action ConfirmSafe`. Confirming safe also teaches ID Protection's model.
   - User doesn't recognise it, or can't be reached for a P1/P2: **PB-03** (contain).
   - Remediated by MFA and nothing else unusual (P4): close without action; the queue records it as self-remediated.
4. **Check for persistence** if anything is doubtful: the timeline's *Change made by user* rows: new MFA methods, inbox rules, app consents.

## Record

Incident with: queue row, timeline output, the user's answer, the action (from `risk-actions-log.csv`).
