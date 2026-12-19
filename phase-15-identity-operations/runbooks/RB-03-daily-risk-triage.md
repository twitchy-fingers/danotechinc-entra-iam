# RB-03: Daily risk triage

**When:** start of every SOC working day (Lagos 09:00 covers Africa and Europe; Atlanta 09:00 covers the Americas).
**Who:** the on-shift analyst (Damilola Okafor in Lagos, Jessica Johnson in Atlanta; Musa Afolabi assists). Responders with Security Operator: Priya Sharma, Ashley Johnson.
**Time:** 15 minutes on a quiet day.

## Steps

1. **Queue** (read-only, as your daily account with Security Reader):
   ```powershell
   cd phase-15-identity-operations\scripts\powershell
   ./01-Get-RiskTriageQueue.ps1
   ```
2. **Work it in priority order.** Each row names a playbook and an SLA. P1: page the responder now. P2: today. P3: within a day. P4: confirm it was self-remediated and close.
3. **Admin activity check** (always, even with an empty queue): run [`kql/admin-risk.kql`](../kql/admin-risk.kql) in the identity workspace. Any row is P1 (PB-06).
4. **Fatigue check:** [`kql/mfa-fatigue.kql`](../kql/mfa-fatigue.kql). Any user with 5+ prompts in 15 minutes: PB-02, even if they haven't reported it.
5. **Hand over** at the end of the shift: open incidents, what's waiting on a user's callback.
6. **Weekly (Mondays):** `./03-Get-IdentityKpis.ps1`; Priya brings any RED KPI to the security review.

## What "done" looks like

The queue CSV for the day is in `evidence\`; every P1–P3 row has an incident; every action is in `evidence\risk-actions-log.csv`. Musa can do steps 1, 3 and 4 alone; actions are taken by an employee with the role (AC-07).
