# Phase 13: Access Reviews and Audit Readiness

## Scenario

DanotechInc's first SOC 2 Type II audit starts in the new year. Nana Agyeman (GRC Manager) has read the auditor's request list, and one line worries her more than the others:

> *Provide evidence that user access, including privileged, third-party and application access, is reviewed periodically by appropriate personnel, and that the results are acted upon.*

Until now, "access review" at DanotechInc meant a spreadsheet emailed to managers once a year, half of them never returned and none of the changes checked. The access is now in better shape (roles from HR, just-in-time admin, requested access that expires), but three gaps remain that no automation closes on its own:

- **Hand-assigned access doesn't follow people.** Femi Okonkwo was added to the Okta partner pilot in Phase 08 and hasn't used it since. Nothing will ever remove him.
- **Movers keep what they asked for.** Miguel Hernández moved from Sales Operations to Finance on 10 November. His dynamic groups moved with him, but the Salesforce reporting access he requested for the hand-over is still his.
- **Eligible isn't the same as needed.** PIM removed standing admin rights, but an eligibility nobody uses is still an attack path. Emily Carter is eligible for Conditional Access Administrator and has never activated it.

Policy AC-15 says privileged roles, guests and High-sensitivity access are reviewed **quarterly** and everything else **annually**. This phase makes that real, and leaves Nana with evidence she can hand over without asking anyone for screenshots.

## What DanotechInc wants

1. **The right reviewer for each kind of access:** the CISO for directory roles, the application owner for app admin rights, the person's **current** manager for requested access, the sponsor for partners.
2. **Decisions that are carried out automatically**, not a list of removals someone has to remember to do.
3. **A clear rule for silence:** if nobody vouches for requested or guest access, it goes. Privileged roles are the exception, because removing a T0 eligibility by timeout could lock the tenant.
4. **Every decision has a reason**, recorded with who made it and when.
5. **Non-human identities reviewed too:** apps and managed identities, their owners, credentials and permissions.
6. **An evidence index** that maps each access control to the files that prove it, and fails if one is missing.
7. **Short campaigns** (2–3 days) so everything completes inside the licence window (ADR-0011).

## Architecture

### Five reviews, one attestation

```mermaid
flowchart LR
    subgraph PRIV["Quarterly · privileged"]
        AR1["AR-01 Directory roles (PIM)<br/>8 roles · eligible + active<br/>Reviewer: Oliver Hughes (CISO)<br/>No response → no change, finding"]
        AR2["AR-02 JIT app admin groups<br/>5 GRP-ROLE-PIM-*<br/>Reviewer: group owners<br/>No response → recommendation"]
    end
    subgraph REQ["Quarterly · requested and guest"]
        AR3["AR-03 Requested access<br/>5 internal packages<br/>Reviewer: current manager<br/>No response → deny"]
        AR4["AR-04 Kestrel partner guests<br/>Reviewer: Lucía Herrera (sponsor)<br/>No response → deny"]
    end
    subgraph APP["Annually · hand-assigned"]
        AR5["AR-05 SaaS pilot groups<br/>3 GRP-ASG-APP-*<br/>Reviewer: manager<br/>No response → recommendation"]
    end
    subgraph NHI["Quarterly · non-human"]
        AR6["AR-06 Apps and managed identities<br/>Owner attestation (scripted)<br/>Keep · Reduce · Remove"]
    end
    AR1 & AR2 & AR3 & AR4 & AR5 --> APPLY["Auto-apply at the end<br/>remove eligibility · membership · assignment"]
    AR6 --> APPLY2["04-Complete-NhiAttestation<br/>disable SP · remove permission · add owner"]
    APPLY & APPLY2 --> EV["Evidence: decisions, reasons,<br/>apply results, settings"]
    EV --> IDX["Evidence index (Python)<br/>control → proof files"]
```

| Review | Scope | Reviewer (fallback) | If nobody decides | Lab | Production | Built |
|---|---|---|---|---|---|---|
| AR-01 | 8 PIM directory roles, eligible and active | Oliver Hughes | No change; reported as a finding | 3 days | Quarterly | Portal |
| AR-02 | 5 PIM for Groups app admin groups, eligible and active | Each group's owner (Adaeze Nwosu) | Take recommendation | 2 days | Quarterly | Portal |
| AR-03 | 5 internal access packages (one review each) | Person's manager (package's resource owner) | Deny | 2 days | Quarterly | Script |
| AR-04 | Kestrel partner portal package | Lucía Herrera | Deny | 2 days | Quarterly | Script |
| AR-05 | 3 SaaS pilot groups | Person's manager (Adaeze Nwosu) | Take recommendation | 2 days | Annually | Portal |
| AR-06 | Every app registration and managed identity | Business and technical owner | Flagged until attested | 2 days | Quarterly | Script |

All reviews start on **14 December 2026**, require a reason for every decision, show Microsoft's inactivity recommendations (no sign-in in 30 days), and apply results automatically when they end.

### Why these reviewers

| Access | Who knows if it's still needed | So the reviewer is |
|---|---|---|
| A directory role | The person accountable for tenant security | The CISO |
| Admin of a specific app | The person who owns that app | The group's owner (Fernanda for Salesforce, Carlos for GitHub, …) |
| Something a person requested | The person who knows their **current** job | Their manager *today*, from HR via Phase 04. For a mover, that's the new manager. |
| A partner's access | The person who sponsors the relationship | The sponsor |
| An app's permissions | The people who built it and pay for it | Its technical and business owners |

Managers aren't asked to review the access their team gets from HR-driven roles: that access follows HR automatically (Phases 04–05), and reviewing it would teach managers to click Approve without reading. Reviews go where automation can't decide.

### A denial, end to end: Akua Frimpong

```mermaid
sequenceDiagram
    autonumber
    participant L as Lucía Herrera (sponsor)
    participant AR as AR-04 review
    participant EM as Entitlement management
    participant E as Entra ID
    participant KC as Keycloak partner portal
    AR->>L: 14 Dec: review Kestrel partner access
    L->>AR: Deny Akua: "Q1 programme coordination complete"
    Note over AR: 16 Dec: review ends → auto-apply
    AR->>EM: Remove Akua's assignment
    EM->>E: Remove from GRP-AP-KESTREL-PARTNERS
    EM->>E: Last assignment gone → block sign-in (Phase 12 lifecycle)
    KC-->>E: Next sign-in: blocked
    Note over EM,E: 1 day later: guest account deleted
```

One reviewer decision removes the access, blocks the account and deletes it, with no ticket and nobody remembering to do it.

### Non-human identities: attestation instead of a review

Microsoft's access reviews for service principals need **Workload ID Premium**, which DanotechInc doesn't have. So AR-06 is a scripted attestation with the same shape as a review:

```mermaid
flowchart LR
    S3["03-Export-NhiAttestation<br/>owners · credentials · permissions<br/>roles · last sign-in · flags"] --> CSV["attestations/<br/>YYYYMMDD-nhi-attestation.csv"]
    CSV --> O["Owners decide<br/>Keep · Reduce · Remove<br/>+ reason"]
    O --> S4["04-Complete-NhiAttestation<br/>checks attester is the owner<br/>-Apply: disable · reduce · add owner"]
    S4 --> EV["evidence/…-nhi-attestation-*.csv"]
```

It finds what a person would miss: apps nobody has claimed, apps with no owner in Entra ID, secrets that have expired or expire within 30 days (the **Danotech Expenses** secret from Phase 05 is the first live example), high-privilege application permissions, and identities that haven't signed in for 90 days. "Remove" **disables** a service principal rather than deleting it, so a mistake is a one-click undo.

### Audit readiness

`build_evidence_index.py` reads [`config/audit-evidence-map.json`](config/audit-evidence-map.json), which says which evidence files prove each policy statement (AC-01 to AC-16, plus authentication and SSO), and writes an index with links to the newest file for each. It marks a control **Missing** if a required file doesn't exist and **Stale** if the newest is over 45 days old, and checks the SoD exception register against AC-12. Phase 17 maps the same index to SOC 2, ISO 27001 and NIST CSF.

### Leavers are already gone

Danielle Brown (intern, ended 17 November) and Edem Tetteh (left 27 November) don't appear in any review. Phase 04 disabled them on their last day and deleted them 7 days later. That absence is evidence too: the review campaign doesn't have to catch leavers, because the lifecycle already did.

## Portal vs script ([ADR-0010](../docs/adr/0010-portal-and-script-balance.md))

| Built by hand (Entra admin center, My Access) | Scripted |
|---|---|
| AR-01 directory role review (first privileged review) | AR-03 and AR-04: six access package reviews (`01`), and checks AR-01, AR-02 and AR-05 |
| AR-02 PIM for Groups review | Progress, reminders, early stop (`02`) |
| AR-05 multi-group manager review | Non-human identity export and completion (`03`, `04`) |
| Every reviewer decision (My Access) | Evidence (`05`), control test RV-01 to RV-07 (`06`) |
| Mover request (Miguel Hernández), as a requester | Evidence index (Python) |

## Folder contents

| Path | Purpose |
|---|---|
| [`config/access-review-design.json`](config/access-review-design.json) | Reviews, reviewers, defaults, durations, production cadence, app register, expected outcomes |
| [`config/audit-evidence-map.json`](config/audit-evidence-map.json) | Control → evidence file patterns |
| [`reviewer-guide.md`](reviewer-guide.md) | One-page guide sent to reviewers |
| [`scripts/powershell/01-New-AccessReviews.ps1`](scripts/powershell/01-New-AccessReviews.ps1) | Creates the package reviews; checks the portal-built ones |
| [`scripts/powershell/02-Get-AccessReviewProgress.ps1`](scripts/powershell/02-Get-AccessReviewProgress.ps1) | Status, pending reviewers; `-Remind`, `-Stop`, `-Apply` |
| [`scripts/powershell/03-Export-NhiAttestation.ps1`](scripts/powershell/03-Export-NhiAttestation.ps1) | Non-human identity attestation sheet |
| [`scripts/powershell/04-Complete-NhiAttestation.ps1`](scripts/powershell/04-Complete-NhiAttestation.ps1) | Checks the sheet; `-Apply` carries out decisions |
| [`scripts/powershell/05-Get-AccessReviewEvidence.ps1`](scripts/powershell/05-Get-AccessReviewEvidence.ps1) | Every decision and each review's settings |
| [`scripts/powershell/06-Test-AccessReviews.ps1`](scripts/powershell/06-Test-AccessReviews.ps1) | Control test RV-01 to RV-07 |
| [`scripts/python/build_evidence_index.py`](scripts/python/build_evidence_index.py) | Audit evidence index; SoD exception check |
| `attestations/` | Non-human identity sheets for owners |

## Controls delivered

| Control | Evidence |
|---|---|
| Access is reviewed (AC-15): privileged, guest and requested access quarterly | Review definitions and decisions; RV-01, RV-03 |
| Reviewers are the accountable people, never the person reviewed | Definitions (reviewers); RV-05 |
| Results are acted on | Apply results; RV-04; RV-06 checks the access is really gone |
| Movers lose access from their old job | Miguel Hernández's denied Salesforce reporting access |
| Partners are reviewed by their sponsor and removed completely | Akua Frimpong: assignment removed, guest blocked, then deleted |
| Every app and identity has an owner (AC-14) | NHI attestation; RV-07 |
| Credentials are tracked before they expire | NHI flags; rotation actions (runbook RB-02, Phase 15) |
| SoD exceptions are valid and time-limited (AC-12) | Evidence index exception check |
| Audit evidence is complete and current | Evidence index |

**Walkthrough:** [WALKTHROUGH.md](WALKTHROUGH.md) · **Decision record:** [ADR-0016](../docs/adr/0016-access-review-design.md)
**Previous:** [Phase 12](../phase-12-entitlement-management/) · **Next:** [Phase 14](../phase-14-logging-monitoring/) (built after the licence window; [Phase 15](../phase-15-identity-operations/) comes first)
