# Phase 15: Identity Operations and Risk Analytics

> **Built in two parts.** **Part A** (ID Protection triage, playbooks, runbooks, KPIs) is built now, inside the licence window (17–18 December 2026). **Part B** (KQL-driven detections, Sentinel rules and a KPI workbook) follows Phase 14, after the window ([ADR-0006](../docs/adr/0006-trial-window-build-order-and-licensed-cohort.md), [ADR-0011](../docs/adr/0011-licence-deadline-corrected.md)).

## Scenario

Phase 07 put risk-based Conditional Access in place: a risky sign-in gets an extra MFA challenge (CA200), and a high-risk user has to change their password (CA201). That handles the easy cases on its own. It doesn't answer the questions the CISO asked after the August incident:

> *When ID Protection flags Poppy Jones, a London account executive, signing in from an anonymiser at 02:00, who looks at it? What do they check? When do they call her? And if it had been Kwame again, with his password already in an attacker's hands, how fast would we have contained it?*

Today the answer is "whoever happens to open the Risky users page". There's no queue, no priority, no agreed response, no record of what was done, and nobody measuring whether it's getting better. Meanwhile there are predictable operational failures waiting: the Danotech Expenses client secret expired around 10 December, three more 30-day secrets expire in early January, and the licences end on 22 December.

Priya Sharma (Security Operations Manager) owns identity threat response. Her team: Damilola Okafor (Lagos) and Jessica Johnson (Atlanta), SOC analysts; Musa Afolabi, a SOC contractor; Ashley Johnson, detection engineer (London).

## What DanotechInc wants

1. **One triage queue**, prioritised by who the user is and what was detected, with an SLA and a playbook for every row.
2. **Playbooks** for the identity attacks that actually happen: risky sign-ins, MFA fatigue, leaked credentials, token theft, consent phishing, compromised admins, compromised partner guests.
3. **Least-privilege response:** analysts read; changing risk needs Security Operator; revoking sessions or disabling accounts needs a user admin role; all through PIM with an incident number. The contractor triages but never acts (AC-07).
4. **Every action logged** with who, when, incident and reason.
5. **Runbooks** for the predictable: break-glass testing, credential rotation, daily triage, and the licence expiry on 22 December.
6. **KPIs** with targets, tracked weekly.
7. **Real exercises**, not just documents: a risky sign-in and an MFA fatigue attack, run end to end against licensed users.

## Architecture

### From detection to closure

```mermaid
flowchart LR
    subgraph DET["Detection (Entra ID Protection)"]
        RT["Real-time: anonymous IP,<br/>unfamiliar sign-in, user report"]
        OFF["Offline: leaked credentials,<br/>atypical travel, token anomalies"]
    end
    subgraph AUTO["Automatic response (Phase 07)"]
        CA200["CA200: risky sign-in → MFA"]
        CA201["CA201: high user risk →<br/>MFA + secure password change"]
    end
    subgraph SOC["SOC (this phase)"]
        Q["01-Get-RiskTriageQueue<br/>priority · SLA · playbook"]
        PB["Playbooks PB-01…07"]
        ACT["02-Invoke-RiskResponse<br/>confirm safe · compromised ·<br/>revoke · disable"]
        LOG["risk-actions-log.csv"]
    end
    KPI["03-Get-IdentityKpis<br/>weekly, against targets"]
    RT --> CA200
    RT & OFF --> CA201
    CA200 -->|"passed: self-remediated"| KPI
    CA200 & CA201 --> Q
    RT & OFF --> Q
    Q --> PB --> ACT --> LOG --> KPI
```

Most risk is **self-remediated**: the user passes the MFA challenge or changes their password, and the risk closes. The queue still counts it (KPI *self-remediated %*), but nobody has to act. Analysts spend their time on what CA can't settle: VIPs, admins, users who *failed* the challenge, user reports and offline detections.

### Priority

Rules are evaluated top to bottom ([`config/triage-design.json`](config/triage-design.json)); the first match wins.

| Priority | When | SLA | Playbook |
|---|---|---|---|
| **P1** | Any risk on an `adm.` or break-glass account | 30 min | PB-06 |
| **P1** | Confirmed compromised | 30 min | PB-03 |
| **P1** | High risk on an executive or finance approver (Daniel, Kwame, Oliver, Chukwuemeka, Sophie, Rachel) | 1 hour | PB-02 |
| **P2** | User reported suspicious activity (MFA prompt they didn't start) | 4 hours | PB-02 |
| **P2** | Leaked credentials | 4 hours | PB-03 |
| **P2** | Anomalous token, token issuer anomaly, PRT access | 4 hours | PB-04 |
| **P2** | Partner guest at medium or high risk | 4 hours | PB-07 |
| **P2** | High user risk | 4 hours | PB-03 |
| **P3** | Medium user risk | 1 day | PB-01 |
| **P4** | Low risk | 7 days | PB-01 |

### Who can do what

| Person | Account and role | Can |
|---|---|---|
| Damilola Okafor, Jessica Johnson | Daily account, **Security Reader** (standing, Phase 06) | Run the queue and KQL; open incidents |
| Musa Afolabi (contractor) | Daily account, Security Reader | Same. No admin role, ever (AC-07): he escalates |
| Priya Sharma, Ashley Johnson | `adm.` account, **Security Operator** (PIM) | Confirm safe, confirm compromised |
| Grace Robinson | `adm.` account, **Helpdesk Administrator** scoped to AU-Workforce (PIM) | Revoke sessions for workforce users |
| Kofi Owusu | `adm.` account, **User Administrator** (PIM) | Revoke sessions, disable accounts (including guests) |

Containing a real compromise usually takes two people: the SOC confirms it, the service desk or IAM revokes the sessions. That's deliberate: no single SOC role can both judge an incident and lock someone out of the company.

### The MFA fatigue exercise (walkthrough Step 5)

```mermaid
sequenceDiagram
    autonumber
    participant A as "Attacker" (lab: private window)
    participant E as Entra ID
    participant K as Kwame Asante (Authenticator)
    participant IP as ID Protection
    participant S as SOC: Damilola → Priya
    participant G as Grace Robinson (service desk)
    A->>E: Kwame's correct password, 5 times
    E->>K: Push: "enter the number"
    K->>E: "No, it's not me" → Report
    E->>IP: userReportedSuspiciousActivity → user risk HIGH
    S->>S: Queue: P1 (VIP + high), PB-02
    S->>IP: Priya: Confirm compromised (INC-…)
    G->>E: Revoke Kwame's sessions (INC-…)
    K->>E: Next sign-in
    E->>K: CA201: MFA + secure password change
    Note over A,E: The attacker's password is now worthless
```

## Playbooks and runbooks

| Playbooks ([`playbooks/`](playbooks/)) | Runbooks ([`runbooks/`](runbooks/)) |
|---|---|
| [PB-01 Risky sign-in](playbooks/PB-01-risky-sign-in.md) | [RB-01 Break-glass test](runbooks/RB-01-break-glass-test.md) |
| [PB-02 MFA fatigue](playbooks/PB-02-mfa-fatigue.md) | [RB-02 Credential rotation](runbooks/RB-02-credential-rotation.md) |
| [PB-03 Leaked or compromised credentials](playbooks/PB-03-leaked-or-compromised-credentials.md) | [RB-03 Daily risk triage](runbooks/RB-03-daily-risk-triage.md) |
| [PB-04 Token theft](playbooks/PB-04-token-theft.md) | [RB-04 Licence expiry (22 Dec)](runbooks/RB-04-licence-expiry.md) |
| [PB-05 Consent phishing](playbooks/PB-05-consent-phishing.md) | |
| [PB-06 Compromised admin](playbooks/PB-06-compromised-admin.md) | |
| [PB-07 Compromised partner guest](playbooks/PB-07-compromised-partner-guest.md) | |

## KPIs

| KPI | Target |
|---|---|
| Risky users open; open P1/P2 | 0 |
| Risk remediated by the user (CA200/CA201) | ≥ 70% |
| Enabled members MFA capable | ≥ 95% |
| Enabled members with a passkey or Windows Hello | ≥ 50% |
| Admin accounts with a passkey | 100% |
| Permanent active privileged role assignments (excluding break-glass) | 0 |
| App credentials expiring within 30 days | 0 |
| Access review items decided by a person | ≥ 90% |
| Detections, PIM activations, enabled guests | Tracked |

`03-Get-IdentityKpis.ps1` scores them GREEN/AMBER/RED and appends to `evidence/kpi-history.csv`, so the trend builds up week by week.

## Part B (after Phase 14): planned

- The four KQL queries become **Sentinel analytics rules** (admin anomalies and MFA fatigue at near-real-time), creating incidents instead of relying on the morning queue.
- An **automation rule** posts P1 incidents to the SOC channel and assigns the on-shift analyst.
- A **workbook** replaces the KPI CSV, with mean time to triage and to contain from incident timestamps.
- Workload identity risk (CA400) stays design-only without Workload ID Premium.

## Portal vs script ([ADR-0010](../docs/adr/0010-portal-and-script-balance.md))

| By hand | Scripted |
|---|---|
| *Report suspicious activity* setting | Triage queue (`01`) |
| The two exercises: Tor sign-in, MFA fatigue (as the users) | Risk actions with logging (`02`) |
| Reviewing a risky user and detection in ID Protection | KPIs (`03`) |
| Persistence check (authentication methods) | KQL investigations |
| Tabletops for PB-04 to PB-07 | |

## Folder contents

| Path | Purpose |
|---|---|
| [`config/triage-design.json`](config/triage-design.json) | Team and roles, VIPs, priority rules, SLAs, KPI targets |
| [`scripts/powershell/01-Get-RiskTriageQueue.ps1`](scripts/powershell/01-Get-RiskTriageQueue.ps1) | Prioritised queue with context |
| [`scripts/powershell/02-Invoke-RiskResponse.ps1`](scripts/powershell/02-Invoke-RiskResponse.ps1) | Confirm safe/compromised, revoke, disable, contain; logged |
| [`scripts/powershell/03-Get-IdentityKpis.ps1`](scripts/powershell/03-Get-IdentityKpis.ps1) | KPIs against targets, history |
| [`kql/`](kql/) | Risk timeline, MFA fatigue, consent grants, admin anomalies |
| [`playbooks/`](playbooks/) | PB-01 to PB-07 |
| [`runbooks/`](runbooks/) | RB-01 to RB-04 |

## Controls delivered

| Control | Evidence |
|---|---|
| Identity threats are triaged by priority within an SLA | Daily queue CSVs; incidents |
| Responses are least-privilege, attributed and recorded | `risk-actions-log.csv`; PIM activations with incident numbers |
| MFA fatigue is detected and contained | Kwame exercise: report → P1 → contained → password changed |
| Risk-based policies remediate automatically | Poppy exercise; self-remediation KPI |
| Emergency access is tested | RB-01 evidence |
| Credentials are rotated before expiry | RB-02 records; KPI |
| The tenant stays protected when the licences end | RB-04 record, 22 December |
| Identity posture is measured | KPI history |

**Walkthrough:** [WALKTHROUGH.md](WALKTHROUGH.md) · **Decision record:** [ADR-0017](../docs/adr/0017-identity-operations-design.md)
**Previous:** [Phase 14](../phase-14-logging-monitoring/) · **Next:** [Phase 16](../phase-16-identity-vulnerability-mgmt/)
