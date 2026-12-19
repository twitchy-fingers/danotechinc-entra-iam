# PB-06: Compromised administrator account

**Signals:** any risk detection on an `adm.` account; a break-glass sign-in (Phase 01 alert); an admin sign-in that isn't a passkey, isn't from an operating country, or isn't to an admin portal ([`kql/admin-risk.kql`](../kql/admin-risk.kql)); an unexpected PIM activation. **Always P1.**
**Why it's different:** admin accounts are already constrained: passkey only (CA100), 4-hour sessions (CA101), admin portals only (CA103), just-in-time roles with justification and, for T0, approval (Phase 06). An admin account at risk means one of those didn't hold, or the attacker is trying.

## Steps

1. **Disable the account** (Privileged Authentication Administrator or Global Administrator, through PIM; if the compromised account is the one that would approve, use the other T0 approver or break-glass):
   ```powershell
   ./02-Invoke-RiskResponse.ps1 -UserPrincipalName adm.<name>@… -Action Contain -Incident INC-… -Reason '<signal>'
   ```
   For an admin account, Contain **disables** it as well as revoking sessions.
2. **What did it do?** PIM activation history (**PIM → Microsoft Entra roles → Resource audit**) and the audit log filtered by the admin account since the first signal: role assignments, CA policy changes, new credentials on apps, new users, method changes. Every change gets reversed or confirmed with the person.
3. **Check the guardrails:** CA policies unchanged (`phase-07-…/scripts/powershell/05-Test-ConditionalAccess.ps1 -Final`), PIM settings unchanged (`phase-06-…/scripts/powershell/05-Test-PrivilegedAccess.ps1`), break-glass membership unchanged.
4. **Talk to the person** in person or by video. Their daily account is checked with PB-03 as well: attackers move between a person's accounts.
5. **Recover:** new passkey registered in person with a TAP issued by another admin; re-enable; eligibilities reviewed (AR-01 decisions still valid?).
6. **If break-glass was used:** follow [RB-01](../runbooks/RB-01-break-glass-test.md)'s *after use* section: rotate its password, re-register its key, review everything done with it.

## Lab exercise

Tabletop with Priya Sharma and Adaeze Nwosu: `adm.diego.ramirez` shows an `unfamiliarFeatures` detection at 03:00 from an IP in Brazil. Walk the steps, and answer: who disables it if Adaeze is on leave? (Answer: Daniel Opara activates Global Administrator, approved by Oliver Hughes.)
