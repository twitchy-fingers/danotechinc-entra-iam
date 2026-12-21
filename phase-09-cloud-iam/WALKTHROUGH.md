# Phase 09 Walkthrough: Cloud IAM (Azure)

**Goal:** Replace the Phase 01 standing Owner with just-in-time, approved Owner for one cloud admin; make audit-log changes just-in-time; give every job its Azure access through groups; and let platform engineers deploy without seeing secrets.

**When:** Part A on **21 December 2026** (PIM needs P2, which ends 22 December). Part B the same day if there's time, otherwise any time after.
**Time:** Part A about 1.5 hours; Part B about 45 minutes.
**Cost:** nothing. Resource groups, roles and assignments are free; no resources are created.

## Prerequisites

- Your **subscription ID** (Azure portal → **Subscriptions**). Check the free credit is still live: **Cost Management + Billing → Credits** (or the subscription shows *Disabled* if it ran out). PIM and RBAC still work on a disabled subscription for reading, but not for changes: if it's disabled, upgrade to pay-as-you-go first (Phase 01 Step 9).
- PowerShell modules from Phase 01 (`00-Install-Tooling.ps1`): `Az.Accounts`, `Az.Resources`, `Microsoft.Graph.Authentication`.
- `adm.babatunde.bakare` and `adm.priya.sharma` have signed in and registered a passkey (Phase 06; if not, TAP with `phase-04-…/06-New-TemporaryAccessPass.ps1`).
- Approvers `oliver.hughes` and `chukwuemeka.eze` can sign in with their daily accounts.

Scripts run from `phase-09-cloud-iam\scripts\powershell\`. `Connect-AzAccount` opens a browser: sign in there with the account the step names. (Device code sign-in is blocked by CA004 on purpose.)

| Part | Steps | Account | What |
|---|---|---|---|
| A | 1–9 | adm.adaeze, adm.daniel, adm.babatunde, adm.priya, approvers | PIM for Azure: groups, settings, eligibility, activation, remove standing Owner |
| B | 10–12 | adm.babatunde (Owner activated) | Dev resource group, custom role, group assignments, checks |
| C | 13 | | Control test and evidence |

---

# Part A: Just-in-time Azure (21 December)

## Step 1: Create the PIM groups

**Why role-assignable:** whoever can add a member to the Owner group owns the subscription. A role-assignable group can only be changed by Privileged Role Administrators, the same protection Global Administrator has.

As `adm.adaeze.nwosu` with **Privileged Role Administrator** activated:

```powershell
./01-New-AzurePimGroups.ps1
```

**Expected:** `created GRP-ROLE-PIM-AZ-OWNER (role-assignable)` with `added adm.babatunde.bakare…`, the same for `GRP-ROLE-PIM-LOG-ADMIN` with `adm.priya.sharma`, then both object IDs.

## Step 2: Bring the subscription into PIM

As `adm.daniel.opara` (still subscription Owner):

**Entra admin center → ID Governance → Privileged Identity Management → Azure resources.** If your subscription isn't listed, use **Discover resources** → tick it → **Manage resource**. Open it.

## Step 3: Owner settings

**Settings → Owner → Edit:**

| Tab | Setting | Value | Why |
|---|---|---|---|
| Activation | Activation maximum duration | **2** hours | T0 profile (Phase 06) |
| | On activation, require | **Microsoft Entra Conditional Access authentication context** → **c1** | The same passkey step-up as Tier 0 directory roles (CA102) |
| | Require justification | ✔ | |
| | Require ticket information | ✔ | Ties every Owner session to a change |
| | Require approval to activate | ✔ → **Select approver(s):** Oliver Hughes, Chukwuemeka Eze | CISO, or the CIO who manages Babatunde |
| Assignment | Allow permanent eligible assignment | ✘; **Expire eligible assignments after** 6 months | Eligibility is re-justified twice a year |
| | Allow permanent active assignment | ✘; **Expire active assignments after** 1 month | Only RB-04 uses an active one |
| | Require justification on active assignment | ✔ | |
| Notification | Role activation alert, additional recipient | `oliver.hughes@danotechinc.onmicrosoft.com` | |

**Update.**

## Step 4: Make the Owner group eligible

**Assignments → Add assignments:** role **Owner** → **Select member(s):** `GRP-ROLE-PIM-AZ-OWNER` → **Next** → **Eligible**, **Assignment ends** 6 months from today → justification *Phase 09: replaces Phase 01 standing Owner (SOD-04)* → **Assign**.

**Assignments → Eligible assignments** shows the group, not Babatunde: membership decides who's eligible, and Phase 13's reviews can review it.

## Step 5: Log Analytics Contributor settings

**Why approval for a "contributor" role:** Log Analytics Contributor can change retention, drop tables and delete the workspace: everything the audit trail depends on.

**PIM → Azure resources →** `rg-danotech-identity-prd-eus` (discover it as in Step 2 if needed) **→ Settings → Log Analytics Contributor → Edit:**

| Setting | Value |
|---|---|
| Activation maximum duration | **4** hours |
| On activation, require | **Azure MFA** |
| Require justification | ✔ |
| Require approval to activate | ✔ → **Oliver Hughes** |
| Allow permanent eligible assignment | ✘, expire after 6 months |
| Allow permanent active assignment | ✘, expire after 1 month |

**Update.** Settings are per role **per scope**: the subscription's Log Analytics Contributor settings don't apply to an assignment made at this resource group.

## Step 6: Script the second eligibility and check both

Still as `adm.daniel.opara`:

```powershell
./02-Set-AzurePimEligibility.ps1 -SubscriptionId <subscription-id>
```

**Expected:**
```
AZ-OWNER: Owner for GRP-ROLE-PIM-AZ-OWNER at /subscriptions/…
  eligible     yes, until 2027-06-…
  settings     match design (max PT2H, approval by oliver.hughes…, chukwuemeka.eze…)
AZ-LOG-CONTRIB: Log Analytics Contributor for GRP-ROLE-PIM-LOG-ADMIN at …/rg-danotech-identity-prd-eus
  eligible     CREATED for P180D
  settings     match design (max PT4H, approval by oliver.hughes…)
```

`DIFFERS` names the setting; fix it in the portal and rerun.

## Step 7: Babatunde activates Owner

1. Open a new private window as **`adm.babatunde.bakare`** → <https://entra.microsoft.com> → **ID Governance → Privileged Identity Management → My roles → Azure resources → Eligible assignments** → **Owner** → **Activate**.
2. You're asked for **additional verification** first (authentication context `c1`): sign in with the passkey.
3. Duration **2** hours; justification *Remove Phase 01 standing Owner; build Phase 09 RBAC*; ticket system `Changes`, number `CHG-1221-01` → **Activate**. Status: **Pending approval**.
4. Private window as **Oliver Hughes** (daily account) → **PIM → Approve requests → Azure resources** → Babatunde's request → justification *Approved for CHG-1221-01* → **Approve**.
5. Back as Babatunde: **My roles → Active assignments** shows Owner ending in 2 hours. Refresh the Azure portal (or sign out and in) to pick up the new role.

## Step 8: Babatunde removes the standing Owner

Still as `adm.babatunde.bakare`, with Owner active:

**Azure portal → Subscriptions → (subscription) → Access control (IAM) → Role assignments** → filter **Owner** → `ADM - Daniel Opara` → **Remove** → **Yes**.

**Expected:** Owner lists no user (the activated Babatunde shows with **Condition/State: Activated**, ending in 2 hours). `adm.daniel.opara` refreshing the portal sees no subscription. SOD-04 holds again.

**If you lock yourself out:** as `adm.daniel.opara` with Global Administrator activated, **Entra ID → Properties → Access management for Azure resources → Yes** gives you User Access Administrator on every subscription. Fix the assignment, then set it back to **No**. It's audited; that's what it's for.

## Step 9: Priya activates Log Analytics Contributor

1. As **`adm.priya.sharma`**: **PIM → My roles → Azure resources → Eligible** → Log Analytics Contributor (`rg-danotech-identity-prd-eus`) → **Activate**: 1 hour, justification *Review workspace retention for audit evidence (SOC-1221)*.
2. **Oliver Hughes** approves.
3. As Priya: Azure portal → **Log Analytics workspaces → log-danotech-identity-prd-eus → Usage and estimated costs → Data retention** opens for editing. **Don't change it.** Close it, then **PIM → My roles → Active assignments → Deactivate**.

Take screenshots of both approval pages and the active assignments: they're the clearest evidence in the phase.

---

# Part B: Group-based RBAC

## Step 10: Build the access model

As `adm.babatunde.bakare` with Owner active (Step 7; after 22 Dec, the RB-04 active Owner):

```powershell
./03-Set-AzureRbac.ps1 -SubscriptionId <subscription-id>
```

**Expected:**
- `created rg-danotech-apps-dev-eus`; the other two `exists`
- `created role 'DanotechInc App Deployer'`
- 13 lines `assigned GRP-… → role @ resource-group (entitlement)`
- **Assignments not in the design:** the Deployment Center managed identity from Phase 05 (`workload identity (Phase 10 reviews it)`), and Babatunde while his Owner is active. If `adm.daniel.opara … standing assignment to remove` still shows, Step 8 didn't save: rerun with `-RemoveStanding`.

## Step 11: Check what a deployer can and can't do

**Why "Check access" instead of signing in as everyone:** it shows effective permissions from every group and scope at once, without sign-ins or test resources.

Azure portal → **Resource groups → rg-danotech-apps-prd-eus → Access control (IAM) → Check access → Check access** → **Carlos Castillo** (DevOps engineer, in `GRP-DYN-JOB-ENG-PLATFORM`):

**Expected:** *Reader* and *DanotechInc App Deployer* (both via the group). Dynamic group membership can take a few minutes after Phase 05 changes; if empty, check his groups first.

Then sign in to the Azure portal as **Carlos Castillo** (daily account) → the Expenses web app:

| Try | Expected | Why |
|---|---|---|
| **Overview → Restart** | Works | `sites/restart` is allowed |
| **Settings → Environment variables** | Values hidden, or an error that you don't have permission to list them | No `config/list`: `CLIENT_SECRET` stays secret |
| **Delete** | Greyed out, or fails | No `delete` |
| **Access control (IAM) → Add** | Not allowed | No `Microsoft.Authorization/*` |

Repeat **Check access** for:
- **Valeria Morales** (software engineer) on `rg-danotech-apps-dev-eus`: **Contributor**; on prod: nothing.
- **Musa Afolabi** (SOC contractor) on `rg-danotech-identity-prd-eus`: **Log Analytics Reader** only. He can query logs (Phase 15) and change nothing.

## Step 12: Movers and leavers, for free

Nothing to do; just notice. When HR moves someone out of engineering, Phase 05 drops them from the job group and their Azure access goes with it. When the 1-day `AP-AZ-PROD-READER` package (Phase 12) expires, prod Reader goes too. No Azure step exists in the joiner/mover/leaver process, which is the point.

---

# Part C: Verify

## Step 13: Control test and evidence

As `adm.babatunde.bakare` (Owner active, or Reader is enough for the test) with a Graph sign-in for SOD-04:

```powershell
./04-Test-AzureAccess.ps1 -SubscriptionId <subscription-id>
"Exit code: $LASTEXITCODE"
```

**Expected:** `PASS`, exit code `0`. If you run it between Part A and Part B, expect `AZ-03` (assignments not built yet) and `AZ-06` (custom role missing): that's correct.

`evidence\` gets `…-azure-role-assignments.csv`, `…-azure-pim-eligibility.csv`, `…-azure-pim-activations.csv` (Babatunde and Priya, with justifications and approval IDs), `…-azure-custom-role.json` and `…-azure-access-test.csv`. Add the screenshots from Steps 7–9 and 11.

**Exercise: break SOD-04 on purpose.** Add `adm.daniel.opara` to `GRP-ROLE-PIM-LOG-ADMIN` (as adm.adaeze with PRA), rerun the test: **AZ-05** reports *SOD-04: adm.daniel.opara can be Global Administrator and Log Analytics Contributor (eligible…)*. Remove him again.

Commit and open a PR to **Phase 09 Cloud IAM**, label `risk:high`.

## Validation checklist

- [ ] Two role-assignable PIM groups with one member each
- [ ] Owner: eligible for the group, 2 h, c1, ticket, approval by Oliver or Chukwuemeka
- [ ] Log Analytics Contributor: eligible, 4 h, approval by Oliver
- [ ] Babatunde activated Owner with approval, then removed Daniel's standing Owner
- [ ] Priya activated Log Analytics Contributor with approval, changed nothing, deactivated
- [ ] Dev resource group, custom deployer role, 13 group assignments
- [ ] Check access: Carlos (Reader + Deployer), Valeria (dev Contributor), Musa (log reader)
- [ ] Deployer can restart, can't see app settings or delete
- [ ] Control test passes; SOD-04 exercise detected

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Subscription not in **PIM → Azure resources** | Not discovered yet | **Discover resources** → **Manage resource** (needs Owner or User Access Administrator) |
| No authentication context option in Owner settings | `c1` not published (Phase 07) | **Conditional Access → Authentication contexts**: `c1` with *Publish to apps* ticked |
| Activation stays *Pending approval* | Approver didn't get the email | Approver opens **PIM → Approve requests → Azure resources** directly |
| Activated, but the portal says no access | Old token | Sign out of the Azure portal and in again; in PowerShell `Disconnect-AzAccount`, then rerun |
| `02`: `403` creating eligibility | Not Owner / User Access Administrator any more | Run Part A in order: Step 6 before Step 8 |
| `02`: `settings not readable` | No PIM policy at that scope yet | Open the scope once in **PIM → Azure resources** (Step 5), then rerun |
| `03`: `New-AzRoleDefinition` fails on an action | Action name differs in your Az version | Remove that line from the role JSON and rerun; note it in your PR |
| `03`: custom role assignment says role not found | Role replication delay | Wait a minute, rerun (it skips what exists) |
| Check access shows nothing for Carlos | Dynamic group processing, or he isn't in ENG-PLATFORM | Check his **Groups** in Entra ID |
| `04`: Graph or Azure sign-in loops | Two different accounts | Sign in to both prompts with the same admin account |

**Next:** [Phase 10: Non-human identities](../phase-10-non-human-identities/)
