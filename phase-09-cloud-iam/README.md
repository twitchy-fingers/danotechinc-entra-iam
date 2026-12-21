# Phase 09: Cloud IAM (Azure)

> **Built in two parts.** **Part A** (PIM for Azure resources) needs Entra ID P2, so it runs on **21 December 2026**, before the licence ends. **Part B** (custom role and group-based RBAC) is plain Azure RBAC, needs no Entra licence, and can run the same day or later.

## Scenario

DanotechInc's Azure subscription was created in Phase 01 to hold the identity logs, and Phase 05 added the Danotech Expenses web app. Access was set up the quick way: `adm.daniel.opara` became **Owner** of the whole subscription when he signed up, and nobody else has anything.

That creates three problems:

- **SOD-04 is broken.** Daniel is also Global Administrator. One account can change the tenant *and* delete the logs that record it, so an attacker who compromises it can act and erase the evidence.
- **The people who should run Azure can't.** Babatunde Bakare's cloud team, Carlos Gutiérrez's platform engineers and Priya Sharma's SOC all ask Daniel for anything they need.
- **The only way to "give someone access" is Owner.** There is no smaller role for "deploy the app" or "read the logs".

The Phase 03 role model already defines what each job needs in Azure (`AZ-DEV-CONTRIB`, `AZ-PROD-READER`, `AZ-PROD-DEPLOY`, `AZ-LOG-READER`, `AZ-LOG-CONTRIB`, `AZ-OWNER`). This phase builds it.

## What DanotechInc wants

1. **No standing Owner.** Owner is eligible for one person (Babatunde), activated through PIM for 2 hours with a passkey step-up, a ticket and the CISO's or CIO's approval.
2. **SOD-04 restored:** the people who can be tenant administrators can't own the subscription or change the audit logs.
3. **Least privilege by job:** engineers build freely in a non-production resource group, read production, and only the platform team deploys to it.
4. **Deployers can't see secrets.** Deploying code mustn't mean reading the app settings, where the Expenses client secret lives.
5. **Groups only:** Azure access follows HR through the Phase 05 dynamic groups and the Phase 12 access packages, so joiners, movers and leavers need no Azure change.
6. **Changing the audit logs is just-in-time and approved:** Log Analytics Contributor (retention, tables, deleting the workspace) is eligible for the SOC manager, with approval.

## Architecture

### Who gets what, where

```mermaid
flowchart LR
    subgraph G["Groups (Phases 05, 09, 12)"]
        DEV["GRP-DYN-JOB-ENG-DEV<br/>ENG-DATA · IT-CLOUD"]
        PLAT["GRP-DYN-JOB-ENG-PLATFORM"]
        LEAD["GRP-DYN-JOB-IT-LEADER"]
        APR["GRP-AP-AZ-PROD-READER<br/>(access package, 1 day)"]
        SEC["IT-IAM · SEC-SOC ·<br/>SEC-SOC-LIMITED · SEC-GRC"]
        PO["GRP-ROLE-PIM-AZ-OWNER<br/>adm.babatunde.bakare"]
        PL["GRP-ROLE-PIM-LOG-ADMIN<br/>adm.priya.sharma"]
    end
    subgraph S["Subscription"]
        subgraph DEVRG["rg-danotech-apps-dev-eus"]
        end
        subgraph PRD["rg-danotech-apps-prd-eus<br/>Danotech Expenses"]
        end
        subgraph ID["rg-danotech-identity-prd-eus<br/>identity log workspace"]
        end
    end
    DEV -- Contributor --> DEVRG
    PLAT -- Contributor --> DEVRG
    PLAT -- Reader --> PRD
    PLAT -- "DanotechInc App Deployer (custom)" --> PRD
    LEAD -- Reader --> PRD
    APR -- Reader --> PRD
    SEC -- "Log Analytics Reader" --> ID
    PO -. "Owner: eligible, PIM, approval, 2 h" .-> S
    PL -. "Log Analytics Contributor:<br/>eligible, PIM, approval, 4 h" .-> ID
```

Solid lines are standing (and harmless enough to be standing). Dotted lines are **eligible only**: nobody holds them until they activate, and an approver says yes.

| Entitlement (Phase 03) | Groups | Role | Scope | How |
|---|---|---|---|---|
| AZ-DEV-CONTRIB | ENG-DEV, ENG-PLATFORM, ENG-DATA, IT-CLOUD | Contributor | dev resource group | Standing |
| AZ-PROD-READER | ENG-PLATFORM, IT-LEADER, IT-CLOUD, GRP-AP-AZ-PROD-READER | Reader | prod apps resource group | Standing (package: 1 day) |
| AZ-PROD-DEPLOY | ENG-PLATFORM | **DanotechInc App Deployer** (custom) | prod apps resource group | Standing |
| AZ-LOG-READER | IT-IAM, SEC-SOC, SEC-SOC-LIMITED, SEC-GRC | Log Analytics Reader | identity resource group | Standing |
| AZ-LOG-CONTRIB | GRP-ROLE-PIM-LOG-ADMIN | Log Analytics Contributor | identity resource group | **PIM**, approval by Oliver Hughes, 4 h |
| AZ-OWNER | GRP-ROLE-PIM-AZ-OWNER | Owner | subscription | **PIM**, approval by Oliver Hughes or Chukwuemeka Eze, 2 h, passkey step-up (`c1`), ticket |

### Activating Owner

```mermaid
sequenceDiagram
    autonumber
    participant B as adm.babatunde.bakare
    participant P as PIM (Azure resources)
    participant CA as Conditional Access
    participant O as Oliver Hughes (approver)
    participant A as Azure Resource Manager
    B->>P: Activate Owner, 2 h, justification, ticket CHG-…
    P->>CA: Authentication context c1 required
    CA->>B: Passkey now (CA102, Phase 07)
    B->>P: Passkey done
    P->>O: Approval request (email + PIM)
    O->>P: Approve: "CHG-… approved"
    P->>A: Owner assigned to Babatunde, ends in 2 h
    Note over P,A: 2 h later the assignment is removed automatically
```

### The custom deployer role

Built-in **Website Contributor** would let a deployer read the app settings, where `CLIENT_SECRET` lives (the `config/list` action), change them, and delete the app. **DanotechInc App Deployer** allows only reading the app, publishing code, viewing deployments, and starting, stopping or restarting it ([`roles/DanotechInc-App-Deployer.json`](roles/DanotechInc-App-Deployer.json)). Its assignable scopes are the two app resource groups, so it can't be assigned anywhere else.

### Removing the Phase 01 Owner

The last step of Part A is done **by Babatunde, with his activated Owner role**: he removes `adm.daniel.opara`'s standing Owner. That proves the replacement works before the bootstrap access is gone, and it restores SOD-04.

The tenant still has a way back if PIM breaks: a Global Administrator can **elevate access** (Entra ID → Properties → *Access management for Azure resources*) to get User Access Administrator on every subscription. It's logged, needs no licence, and is covered by break-glass monitoring.

### After 22 December

PIM eligibility can't be activated without P2. Runbook [RB-04](../phase-15-identity-operations/runbooks/RB-04-licence-expiry.md) gives `GRP-ROLE-PIM-AZ-OWNER` an **active Owner assignment ending 21 January 2027**, created in PIM before the licence lapses, so Azure keeps a named, approved owner who isn't a Global Administrator. The control test accepts it only with that end date.

## Portal vs script ([ADR-0010](../docs/adr/0010-portal-and-script-balance.md))

| By hand (Entra admin center, Azure portal) | Scripted |
|---|---|
| PIM settings for Owner and Log Analytics Contributor | Role-assignable PIM groups and members (`01`) |
| Owner eligibility for the group (first Azure PIM assignment) | Log Analytics Contributor eligibility, and checks every privileged eligibility and setting (`02`) |
| Activations and approvals | Dev resource group, custom role, 13 group assignments (`03`) |
| Removing Daniel's standing Owner (as Babatunde) | Control test AZ-01 to AZ-07 and evidence (`04`) |
| Checking a deployer's access with *Check access* | |

## Folder contents

| Path | Purpose |
|---|---|
| [`config/azure-rbac-design.json`](config/azure-rbac-design.json) | Resource groups, PIM groups, eligibility and settings, group assignments, standing access to remove, RB-04 exception |
| [`roles/DanotechInc-App-Deployer.json`](roles/DanotechInc-App-Deployer.json) | Custom role definition |
| [`scripts/powershell/_Azure.ps1`](scripts/powershell/_Azure.ps1) | Shared Azure helpers (also used by Phase 10) |
| [`scripts/powershell/01-New-AzurePimGroups.ps1`](scripts/powershell/01-New-AzurePimGroups.ps1) | Role-assignable groups for Owner and log admin |
| [`scripts/powershell/02-Set-AzurePimEligibility.ps1`](scripts/powershell/02-Set-AzurePimEligibility.ps1) | Eligibility and PIM settings check |
| [`scripts/powershell/03-Set-AzureRbac.ps1`](scripts/powershell/03-Set-AzureRbac.ps1) | Part B: resource group, custom role, group assignments |
| [`scripts/powershell/04-Test-AzureAccess.ps1`](scripts/powershell/04-Test-AzureAccess.ps1) | Control test and evidence |

## Controls delivered

| Control | Evidence |
|---|---|
| No standing privileged Azure access (AC-09) | AZ-01; eligibility export; activation history with approvals |
| Azure access by role, through groups (AC-01, AC-02) | AZ-02, AZ-03; role assignment export |
| SoD between tenant admin and audit trail (SOD-04, AC-11) | AZ-05, AZ-07 |
| Deployers can't read secrets or delete production | AZ-06; custom role JSON; *Check access* screenshot |
| Changes to audit logs are just-in-time and approved | Log Analytics Contributor eligibility and activation |

**Walkthrough:** [WALKTHROUGH.md](WALKTHROUGH.md) · **Decision record:** [ADR-0018](../docs/adr/0018-azure-access-design.md)
**Previous:** [Phase 08](../phase-08-sso-federation/) · **Next:** [Phase 10: Non-human identities](../phase-10-non-human-identities/)
