# ITDR playbooks

Identity threat detection and response playbooks for DanotechInc's SOC. Each starts from a signal, says who acts and with which role, and ends with what must be recorded. The triage queue (`01-Get-RiskTriageQueue.ps1`) names the playbook for every risky user.

| Playbook | Signal | Usual priority | Lab exercise |
|---|---|---|---|
| [PB-01](PB-01-risky-sign-in.md) | Risky sign-in: anonymous IP, unfamiliar properties, atypical travel | P3–P4 | Poppy Jones via Tor (walkthrough Step 4) |
| [PB-02](PB-02-mfa-fatigue.md) | MFA prompts the user didn't start; user reports suspicious activity | P1–P2 | Kwame Asante (Step 5) |
| [PB-03](PB-03-leaked-or-compromised-credentials.md) | Leaked credentials; high user risk; confirmed compromised | P2 | Follows PB-02 (Step 6) |
| [PB-04](PB-04-token-theft.md) | Anomalous token, token issuer anomaly, session replay | P2 | Tabletop |
| [PB-05](PB-05-consent-phishing.md) | Unexpected consent grant or app with broad permissions | P2 | Tabletop + KQL |
| [PB-06](PB-06-compromised-admin.md) | Any risk on an `adm.` or break-glass account | P1 | Tabletop |
| [PB-07](PB-07-compromised-partner-guest.md) | Risk on a Kestrel guest, or Kestrel reports a compromise | P2 | Tabletop |

## Rules for every playbook

1. **Open an incident first** (`INC-YYYY-MMDD-NN`). Every PIM activation and every `02-Invoke-RiskResponse.ps1` action carries it.
2. **Contact the user out of band**: phone, or in person. Never by email or Teams to the account that may be compromised.
3. **Contain before you investigate** when the account is admin, VIP, or the user doesn't recognise the activity.
4. **Never dismiss risk to make a ticket go away.** Dismiss only when the user confirms the activity and the context fits.
5. **Record** in the incident: what you saw (triage CSV row, KQL output), what you did (risk actions log), and why.
