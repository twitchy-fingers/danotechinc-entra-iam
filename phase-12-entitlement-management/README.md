# Phase 12: Entitlement Management

## Scenario

Birthright access is now automatic: Phases 04 and 05 give everyone exactly what their job needs, from HR data. But work doesn't stop at birthright. Every week someone needs something extra:

- Ananya Khan in Operations is investigating vendor spend and needs to read every expense claim for two weeks.
- Valeria Morales needs admin on a GitHub repository for one afternoon to change branch protection.
- Marcus Washington in Sales Operations needs the Finance Confluence space to plan commissions.
- Kestrel Logistics, a key partner (Phase 08), needs its own staff in DanotechInc's partner portal.

Today those requests arrive by chat, get granted by whoever has the rights, and never expire. That's how access creeps back after the role model removed it. The Phase 03 model already named five **requestable** roles for exactly this; now they become self-service **access packages**: requested, approved by the people who own the resource, time-limited, and blocked when they'd break separation of duties.

## What DanotechInc wants

1. **Self-service requests** in one place (My Access), instead of chat messages to admins.
2. **Approval by the right people:** the requester's manager knows the business need; the resource owner knows the risk. Sensitive access needs both.
3. **Everything expires.** No "temporary" access that lasts forever.
4. **Separation of duties enforced at request time:** someone who can deploy to production can't even request repository admin (SOD-02).
5. **Employees only** for requestable access (policy AC-06): contractors and interns never see these packages.
6. **Governed partner access:** Kestrel staff sign in as guests with an **email one-time passcode** (no DanotechInc password), get access only through an approved package, and are blocked and deleted when it ends.
7. **Delegation:** business owners run their own catalogs; IAM doesn't approve everything.

## Architecture

### Catalogs, packages and resources

```mermaid
flowchart TB
    subgraph FIN["CAT-Finance · owner Kwame Asante · manager Rachel Okafor"]
        P1["AP-EXP-AUDIT<br/>Expense audit access<br/>manager → Rachel · 14 days"]
        P2["AP-FIN-SPACE<br/>Finance Confluence space<br/>Kwame · 14 days"]
    end
    subgraph ENG["CAT-Engineering · owner Valeria Mendoza · manager Carlos Gutiérrez"]
        P3["AP-GH-REPO-ADMIN<br/>Repository admin<br/>Carlos · 8 hours<br/>⛔ incompatible: ENG-PLATFORM"]
        P4["AP-AZ-PROD-READER<br/>Production read<br/>Babatunde · 1 day"]
    end
    subgraph SAL["CAT-Sales · owner Marcus Thompson · manager Fernanda Castillo"]
        P5["AP-SF-READONLY<br/>Salesforce reporting<br/>Fernanda · 14 days"]
    end
    subgraph PAR["CAT-Partners (externally visible) · owner Lucía Herrera"]
        P6["AP-KESTREL-PORTAL<br/>Kestrel partner portal<br/>Lucía · 14 days"]
    end
    P1 --> G1["GRP-AP-EXP-AUDITOR"] --> A1["Danotech Expenses<br/>Expenses.Audit"]
    P2 --> G2["GRP-AP-CONF-SPACE-FIN"]
    P3 --> G3["GRP-AP-GH-REPO-ADMIN"]
    P4 --> G4["GRP-AP-AZ-PROD-READER"] -.-> A4["Azure Reader<br/>(Phase 09)"]
    P5 --> G5["GRP-AP-SF-READONLY"]
    P6 --> G6["GRP-AP-KESTREL-PARTNERS"] --> A6["Keycloak partner portal<br/>Portal.Partner"]
```

Each package grants membership of **one assigned group**, and applications are connected to the group. The same pattern as every other phase: applications never know about packages, people or approvals, only groups.

| Package | Requestors | Approval | Lab expiry | Production expiry | Model role |
|---|---|---|---|---|---|
| AP-EXP-AUDIT | Employees | Manager, then Rachel Okafor | 14 days | 30 days | RQ-EXP-AUDITOR |
| AP-FIN-SPACE | Employees | Kwame Asante | 14 days | 180 days | RQ-CONF-SPACE-FIN |
| AP-GH-REPO-ADMIN | Employees, **except** ENG-PLATFORM | Carlos Gutiérrez | 8 hours | 8 hours | RQ-GH-REPO-ADMIN |
| AP-AZ-PROD-READER | Employees | Babatunde Bakare | 1 day | 1 day | RQ-AZ-PROD-READER |
| AP-SF-READONLY | Employees | Fernanda Castillo | 14 days | 90 days | RQ-SF-READONLY |
| AP-KESTREL-PORTAL | Kestrel Logistics (connected organization) | Lucía Herrera | 14 days | 90 days | New |

Lab expiries are long enough that assignments still exist for the Phase 13 reviews (14–16 December). Every approval stage has a **fallback approver** and auto-denies after **2 days**, so a request never waits forever. Approvers must give a reason; requesters must give a justification.

### A two-stage request

```mermaid
sequenceDiagram
    autonumber
    participant R as Ananya Khan (requester)
    participant MA as My Access
    participant M as Jamal Washington (her manager)
    participant O as Rachel Okafor (resource owner)
    participant E as Entra ID
    R->>MA: Request "Expense audit access" + justification
    MA->>MA: In GRP-DYN-ALL-Employees? Incompatible groups?
    MA->>M: Stage 1: approve? (email + My Access)
    M->>MA: Approve: "Vendor spend review, Q4"
    MA->>O: Stage 2: approve?
    O->>MA: Approve: "Read-only, 14 days"
    MA->>E: Add Ananya to GRP-AP-EXP-AUDITOR
    E-->>R: Expenses.Audit in her next token
    Note over MA,E: Day 14: assignment expires → removed from the group automatically
```

Why two stages: the manager knows *whether the work is real*; the resource owner knows *whether the access fits the work*. Neither alone is enough for audit data.

### Separation of duties at request time

Phase 03's simulation found seven DevOps and SRE engineers who hold production deploy rights and could request repository admin, which would let them bypass code review and ship their own change (SOD-02). AP-GH-REPO-ADMIN is **incompatible** with `GRP-DYN-JOB-ENG-PLATFORM`: a member of that group who tries to request it is refused immediately, before any approver sees it.

### Partner access: one-time passcode, governed by a package

```mermaid
sequenceDiagram
    autonumber
    participant A as Akua Frimpong (Kestrel)
    participant MB as Akua's mailbox
    participant MA as DanotechInc My Access
    participant E as Entra ID (DanotechInc)
    participant L as Lucía Herrera (sponsor)
    participant KC as Keycloak partner portal
    A->>MA: Opens the package link, enters her Kestrel email
    MA->>E: Sign-in: domain is a connected organization, not an Entra tenant
    E->>MB: One-time passcode
    A->>E: Enters the code
    E->>MA: Signed in (not yet a guest)
    A->>MA: Request "Kestrel partner portal" + justification
    MA->>L: Approve?
    L->>MA: Approve
    MA->>E: Create guest account, add to GRP-AP-KESTREL-PARTNERS
    A->>KC: Partner portal → "Sign in with DanotechInc (Entra ID)"
    KC->>E: OIDC (Phase 08 broker)
    E->>MB: New one-time passcode
    E->>A: MFA (CA300): Authenticator registered in DanotechInc
    E->>KC: ID token, roles = [Portal.Partner]
    Note over MA,E: Assignment ends (expiry or Phase 13 review) → guest blocked → deleted 1 day later
```

| Piece | Why |
|---|---|
| **Email one-time passcode** | Kestrel has no identity provider to federate with. Whoever can read the Kestrel mailbox can sign in; DanotechInc never stores a password for them, and when Kestrel closes the mailbox, sign-in stops |
| **Connected organization** "Kestrel Logistics" (Kestrel's email domain) | Only users from that domain can request the partner package; nobody else on the internet sees it |
| **Collaboration restrictions:** allow only that domain | No other domains can be brought in as guests, even by mistake |
| **External user lifecycle:** block, then delete 1 day later (production 30) | A partner whose last assignment ends can't sign in, and disappears from the directory: no orphan guests |
| **CA300** (Phase 07) | Guests must complete MFA in DanotechInc. A code sent to a mailbox is one factor, and the mailbox's own security isn't DanotechInc's to judge |

**Lab note:** in the lab Akua's address is a plus-address on a mailbox you own (for example `yourname+akua@gmail.com`). With `gmail.com` as the partner domain, any Gmail user could *request* the package, and only Lucía's approval stops them. If you have email on a domain you own, use it instead: then the domain limits really mean something, as they would with Kestrel's real domain. The earlier design federated Kestrel's Okta through SAML; it couldn't be completed with the lab's Okta org, so ADR-0015 records the change.

| **CA003** updated | Guests can't get a Temporary Access Pass, so CA003 now excludes them; they register MFA at first sign-in, under CA300 |

### Joining up with the lifecycle

Phase 04's leaver workflow **WF-04** gains two tasks: *Cancel all pending access package assignment requests* and *Remove all access package assignments*. A leaver loses every package on their last day, not when each one happens to expire. The three interns finishing on 18 December are the first live test.

## Portal vs script ([ADR-0010](../docs/adr/0010-portal-and-script-balance.md))

| Built by hand (Entra admin center, Keycloak) | Scripted |
|---|---|
| `GRP-DYN-ALL-Employees` (requestor scope) | 6 resource groups (`01`), checks the employees group |
| `CAT-Finance` and its role delegation | 3 catalogs and their delegation (`02`) |
| `AP-EXP-AUDIT` with two-stage approval | 5 packages, policies and SoD incompatibility (`02`); checks yours |
| One-time passcode check, collaboration restrictions, external user lifecycle, connected organization | Control test EM-01 to EM-08 (`03`) |
| Every request and approval (My Access) | Evidence (`04`) |
| WF-04 tasks, Keycloak role and mapper | Checked by the Phase 04 and Phase 08 scripts |

## Folder contents

| Path | Purpose |
|---|---|
| [`config/entitlement-design.json`](config/entitlement-design.json) | Catalogs, packages, requestors, approvers, expiries, SoD, guest lifecycle |
| [`scripts/powershell/01-New-AccessPackageGroups.ps1`](scripts/powershell/01-New-AccessPackageGroups.ps1) | Resource groups; checks `GRP-DYN-ALL-Employees` against HR |
| [`scripts/powershell/02-New-AccessPackages.ps1`](scripts/powershell/02-New-AccessPackages.ps1) | Catalogs, delegation, packages, policies, incompatibility; verifies the portal-built ones |
| [`scripts/powershell/03-Test-Entitlements.ps1`](scripts/powershell/03-Test-Entitlements.ps1) | Control test EM-01 to EM-08 |
| [`scripts/powershell/04-Get-EntitlementEvidence.ps1`](scripts/powershell/04-Get-EntitlementEvidence.ps1) | Requests, approval decisions, assignments |

## Controls delivered

| Control | Evidence |
|---|---|
| Additional access requested and approved (AC-04) | Requests and approval decisions export |
| All requestable access expires | EM-01; assignment end dates; expired repo admin assignment |
| SoD enforced at request time (AC-11, AC-13) | EM-04; Carlos Castillo's refused request |
| Contractors and interns can't request High access (AC-06) | EM-06; Musa Afolabi sees no packages |
| No access granted outside the process | EM-05 |
| Partner identities sponsored, MFA-protected, time-limited, removed | Guest lifecycle; EM-07, EM-08; Akua's one-time passcode sign-in and MFA |
| Leavers lose requested access on their last day | WF-04 task results |

**Walkthrough:** [WALKTHROUGH.md](WALKTHROUGH.md) · **Decision record:** [ADR-0015](../docs/adr/0015-entitlement-management-design.md)
**Previous:** [Phase 08](../phase-08-sso-federation/) · **Next:** [Phase 13: Access reviews](../phase-13-access-reviews/)
