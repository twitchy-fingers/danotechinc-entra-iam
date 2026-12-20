# Phase 12 Walkthrough: Entitlement Management

**Goal:** Turn the five requestable roles from Phase 03 into self-service access packages with approval, expiry and separation of duties; federate a partner's Okta so its staff can request access as governed guests; and connect it all to the joiner-mover-leaver lifecycle.

**When:** 9–12 December 2026. Assignments made here are reviewed in Phase 13 (14–16 December).
**Time:** About 6 hours.
**Performed by:** Kofi Owusu (IAM), with Rachel Okafor, Kwame Asante, Carlos Gutiérrez, Lucía Herrera and the requesters for the demo.

## Prerequisites

- Phases 04–08 complete. The Phase 08 Okta org and Keycloak broker are reused.
- The HR feed is current (Step 1).
- **The Danotech Expenses client secret is still valid.** It was created for 30 days in Phase 05 (around 10–11 November), so it expires around now. If the app's sign-in fails with an invalid client secret error, rotate it first with runbook [RB-02](../phase-15-identity-operations/runbooks/RB-02-credential-rotation.md).

Scripts run from `phase-12-entitlement-management\scripts\powershell\` as `adm.kofi.owusu` with **Identity Governance Administrator** activated. Step 7 needs Global Administrator (see the note there). Portal menu names shift between releases; use the search box if a path doesn't match.

| Part | Steps | What |
|---|---|---|
| A | 1–5 | Catch up HR; employees group; resource groups; first catalog and package by hand |
| B | 6–9 | Partner federation: Okta SAML app, Entra IdP federation, guest settings, connected organization |
| C | 10–11 | Build the rest by script; connect packages to apps and the lifecycle |
| D | 12–17 | Live requests: two-stage approval, short expiry, SoD block, contractor, partner guest |
| E | 18 | Control test and evidence |

---

# Part A: Internal access packages

## Step 1: Catch up the HR feed

**Why:** Edem Tetteh's last day was 27 November, but HR never recorded her termination. From 28 November the quality gate (Phase 02, rule DQ-15) blocked every daily upload: *Active but EndDate has passed*. That's the gate doing exactly what it's for. HR has now added the missing change (CHG-012), plus confirmed starts for Daniela García (30 Nov) and Nkechi Ogunleye (7 Dec), and the three interns' end dates (19 Dec).

Run the feed for each missed day, oldest first, then today:

```powershell
cd ..\..\..\phase-04-jml-lifecycle\scripts\powershell
foreach ($d in '2026-11-28', '2026-11-30', '2026-12-07', '2026-12-09') { ./03-Invoke-HrFeedUpload.ps1 -AsOf $d }
```

Each run should pass the gate. WF-04 disables Edem at its next run (it already did if the workflow ran; the feed just catches up). Daniela and Nkechi are enabled; WF-02 sends their TAPs if their start dates fell after the workflow existed.

## Step 2: Build the employees group by hand

**Why:** Policy AC-06 says requestable access is for employees only. Contractors and interns should never even *see* these packages. Every internal package's requestor scope is this group.

1. Open `GRP-DYN-ALL-Workforce` → **Dynamic membership rules** and copy its rule.
2. **Groups → New group**: Security, `GRP-DYN-ALL-Employees`, membership **Dynamic User**, owner Adaeze Nwosu, description *Employees only (no contractors or interns). Requestor scope for access packages, policy AC-06.*
3. Paste the copied rule and change the employee-type condition so it matches **Employee only**, using the **same attribute you used in Phase 05** (if you mapped employee type into a custom attribute there, use that one here). Keep the `accountEnabled` and `companyName` conditions.
4. **Validate Rules:** Niamh Jones (employee) passes; **Musa Afolabi** (contractor) and **Nii Amoah** (intern) fail.

## Step 3: Create the resource groups

```powershell
cd ..\..\..\phase-12-entitlement-management\scripts\powershell
./01-New-AccessPackageGroups.ps1 -AsOf 2026-12-09
```

**Expected:** `GRP-DYN-ALL-Employees: 179 members; HR says 179 active employees` (allow processing time), then six groups **created**, each with its resource owner as owner.

These groups must only ever get members through an approved package. Owners *can* add members directly; the control test (EM-05) catches it if they do.

## Step 4: Build the Finance catalog by hand

**Why:** A catalog is a container of resources plus a delegation boundary: the people you name can manage packages in *this* catalog only. Finance runs Finance's access without IAM approving every request, and without any tenant-wide admin role.

1. **ID Governance → Entitlement management → Catalogs → New catalog**: `CAT-Finance`, description *Finance-owned access: expense audit, Finance Confluence space.*, **Enabled: Yes**, **Enabled for external users: No** → **Create**.
2. Open it → **Resources → Add resources → Groups and Teams** → `GRP-AP-EXP-AUDITOR` → **Add**.
3. **Roles and administrators → Add catalog owner** → Kwame Asante. **Add access package manager** → Rachel Okafor.

## Step 5: Build "Expense audit access" by hand

**Why:** This package uses the richest policy in the design (two approval stages with fallbacks), so building it by hand covers every option on the page.

**CAT-Finance → Access packages → New access package:**

| Tab | Setting | Value |
|---|---|---|
| Basics | Name | `Expense audit access` (exact) |
| | Description | *Read-only access to every claim and the activity log in Danotech Expenses, for an audit or investigation.* |
| Resource roles | Groups and Teams | `GRP-AP-EXP-AUDITOR`, role **Member** |
| Requests | Users who can request | **For users in your directory → Specific users and groups** → `GRP-DYN-ALL-Employees` |
| | Require approval | **Yes** |
| | Require requestor justification | **Yes** |
| | How many stages | **2** |
| | Stage 1 approver | **Manager as approver**; fallback **Rachel Okafor**; decide within **2** days; require approver justification **Yes** |
| | Stage 2 approver | **Rachel Okafor**; fallback **Kwame Asante**; **2** days; justification **Yes** |
| | Enable new requests | **Yes** |
| Requestor information | Questions | none |
| Lifecycle | Expiration | **Number of days: 14** (production: 30) |
| | Users can request specific timeline | **No** |
| | Require access reviews | **No** (Phase 13 runs them separately) |

**Create.**

---

# Part B: Partner federation (Kestrel Logistics)

## Step 6: Kestrel's side: a SAML app in Okta and a partner user

**Why:** Your Okta org from Phase 08 now also plays **Kestrel's** identity provider. Kestrel staff authenticate there; DanotechInc only trusts the result.

1. Okta Admin Console → **Directory → People → Add person**: Akua Frimpong, username and primary email `akua.frimpong@kestrel-logistics.com`, **Password: Set by admin**, untick *User must change password on first login* → **Save**.
2. **Applications → Create App Integration → SAML 2.0** → name `DanotechInc (Microsoft Entra B2B)`:

   | Setting | Value |
   |---|---|
   | Single sign-on URL | `https://login.microsoftonline.com/login.srf` (tick *Use this for Recipient URL and Destination URL*) |
   | Audience URI (SP Entity ID) | `urn:federation:MicrosoftOnline` |
   | Name ID format | EmailAddress |
   | Application username | Email |
   | Attribute statement | Name `http://schemas.xmlsoap.org/ws/2005/05/identity/claims/emailaddress`, format URI Reference, value `user.profile.email` |

3. **Assignments** → assign Akua.
4. **Sign On** tab → download the **IdP metadata** XML.

`.example` is a domain reserved for documentation: nobody can ever own or verify it, so it can't clash with a real organisation.

## Step 7: Trust Kestrel's Okta in Entra ID

**Why:** SAML/WS-Fed identity provider federation tells Entra ID: *anyone whose email is at `kestrel-logistics.example` authenticates at Kestrel's Okta*. When Kestrel disables Akua in Okta, she can't sign in to DanotechInc either.

This needs the **External Identity Provider Administrator** role, which isn't in the Phase 06 design. For this one-off, activate **Global Administrator** as `adm.daniel.opara`: approval by Oliver Hughes, plus the passkey step-up (`c1`) from Phase 07. Note the gap in your PR; the least-privileged role belongs in the role model.

**Entra ID → External Identities → All identity providers → Custom → Add new → SAML/WS-Fed**:
- **Display name:** `Kestrel Logistics (Okta)`
- **Identity provider protocol:** SAML
- **Domain name of federating IdP:** `Domainless` The lab uses domain less federation because .example domains can't have DNS and the lab makes use of an Okta trial account.
- **Select a method for populating metadata:** *Parse metadata file* → upload Step 6's XML → **Parse** (fills issuer, passive authentication endpoint and certificate)
- **Save**

## Step 8: Guest settings: who can be invited, and what happens when access ends

1. **External Identities → External collaboration settings → Collaboration restrictions:** *Allow invitations only to the specified domains (most restrictive)* → add `kestrel-logistics.com` → **Save**.
2. **ID Governance → Entitlement management → Settings → Manage the lifecycle of external users:** *Block external user from signing in to this directory* **Yes**; *Remove external user* **Yes**; *Number of days before removing external user* **1** (production: 30) → **Save**.

## Step 9: Create the connected organization

**Why:** A connected organization is the set of external users allowed to request a package. Without one, the package would have to be open to *all* external users.

**Entitlement management → Connected organizations → Add connected organization**:
- **Name:** `Kestrel Logistics`; description *Logistics partner. Staff sign in with Kestrel's Okta.*
- **Directory + domain → Add directory + domain** → `kestrel-logistics.com` → **Add**. It's listed with the SAML/WS-Fed identity source you created.
- **Sponsors → Internal sponsors:** Lucía Herrera
- **Create.** State: *Configured*.

---

# Part C: Build the rest, and connect it

## Step 10: Build the remaining catalogs and packages

```powershell
./02-New-AccessPackages.ps1
```

**Expected:**
- `exists catalog CAT-Finance`; three catalogs **created** with their owners and package managers
- `AP-EXP-AUDIT … built in the portal: matches design`
- Five packages created with policies; `AP-GH-REPO-ADMIN … incompatible with members of GRP-DYN-JOB-ENG-PLATFORM (SoD)`

If your package shows **DIFFERS**, the lines name the setting (for example `stage 1 approver differs` or `expiry is afterDuration P30D, expected P14D`). Fix it in the portal (**package → Policies → Edit**) and rerun.

Open `AP-GH-REPO-ADMIN` in the portal → **Separation of duties**: the incompatible group is listed. **Policies** shows the question *Repository and change ticket*.

## Step 11: Connect the packages to apps and the lifecycle

**Why:** A package only changes something if its group is connected to an app, and only stays governed if leavers lose it. Each of these reuses an earlier phase's script, which checks your portal work.

1. **Danotech Expenses:** the Phase 05 script now finds `GRP-AP-EXP-AUDITOR` and assigns it `Expenses.Audit`:
   ```powershell
   ..\..\..\phase-05-groups-app-roles\scripts\powershell\03-Set-ExpensesAppRoleAssignments.ps1
   ```
   **Expected:** `added GRP-AP-EXP-AUDITOR -> Expenses.Audit`.
2. **Keycloak partner portal:**
   - Entra: **App registrations → app-danotech-keycloak-broker → App roles → Create:** *Partner portal user*, value `Portal.Partner`, members **Users/Groups**.
   - Keycloak (`danotech-partners`): **Realm roles → Create** `partner-user`; **Identity providers → entra-id → Mappers → Add mapper:** Claim to Role, claim `roles`, value `Portal.Partner`, role `partner-user`. Rename the provider's display name to `Sign in with DanotechInc (Entra ID)`.
   - Assign the group:
     ```powershell
     ..\..\..\phase-08-sso-federation\scripts\powershell\02-Set-AppRoleAssignments.ps1 -App keycloak
     ```
     **Expected:** `added GRP-AP-KESTREL-PARTNERS -> Portal.Partner`.
3. **Leaver workflow WF-04:** **Lifecycle workflows → WF-04 → Tasks → Add task**: *Cancel all pending access package assignment requests for user* and *Remove all access package assignments for user*. Reorder them to run **first**, then **Save** (this creates a new workflow version). Check against the definition:
   ```powershell
   ..\..\..\phase-04-jml-lifecycle\scripts\powershell\02-Deploy-LifecycleWorkflows.ps1
   ```
   **Expected:** `Exists, matches definition: WF-04 …`. The definition file also now uses Microsoft's exact task name, *Send email after user’s last day* (with the curly apostrophe you found in Phase 04).
4. **Conditional Access:** guests can't use a TAP, so CA003 now excludes guests. As `adm.adaeze.nwosu` with Conditional Access Administrator:
   ```powershell
   ..\..\..\phase-07-zero-trust-conditional-access\scripts\powershell\01-Deploy-ConditionalAccess.ps1 -UpdateExisting -Only CA003
   ```
   **Expected:** `UPDATED [enabled]: exGuests is '', expected 'internalGuest,…'`.

---

# Part D: Live requests

Prepare the requesters and approvers who haven't signed in yet (one-time TAP, then register Microsoft Authenticator at <https://aka.ms/mysecurityinfo>):

```powershell
$people = 'ananya.khan', 'jamal.washington', 'marcus.washington', 'kwame.asante', 'carlos.castillo', 'musa.afolabi' |
    ForEach-Object { "$_@danotechinc.onmicrosoft.com" }
..\..\..\phase-04-jml-lifecycle\scripts\powershell\06-New-TemporaryAccessPass.ps1 -UserPrincipalName $people
```

Use a separate private window (or browser profile) per person. My Access is at <https://myaccess.microsoft.com>.

## Step 12: Two-stage approval: Ananya Khan

1. **Ananya Khan** → My Access → **Access packages** → *Expense audit access* → **Request**, justification *Vendor spend review for Q4 cost-reduction project* → **Submit**.
2. **Jamal Washington** (her manager) → My Access → **Approvals** → approve with *Confirmed: Q4 vendor review*. (The email to his plus-address links straight there.)
3. **Rachel Okafor** → **Approvals** → approve with *Read-only, 14 days, fine*.
4. **Ananya** → **Request history:** *Delivered*. Sign in to Danotech Expenses: **Home** shows *Expenses.Audit: Yes*, and **Audit** opens.

## Step 13: Short-lived admin: Valeria Morales

1. **Valeria Morales** → *GitHub repository admin (8 hours)* → justification *Update branch protection for payments-api*; answer the question `payments-api, CHG-1207` → **Submit**.
2. **Carlos Gutiérrez** approves.
3. Portal: **AP-GH-REPO-ADMIN → Assignments:** Valeria, ending 8 hours after delivery. Check again the next day: the assignment is **Expired** and she's no longer in `GRP-AP-GH-REPO-ADMIN`.

## Step 14: Separation of duties blocks the request: Carlos Castillo

**Carlos Castillo** (DevOps engineer, member of `GRP-DYN-JOB-ENG-PLATFORM`) → My Access → *GitHub repository admin* → **Request**.

**Expected:** My Access refuses: he already has access that's incompatible with this package. No approver is ever asked. In the portal, **AP-GH-REPO-ADMIN → Requests** shows nothing pending for him; the refusal is in the audit log (**Entitlement management → Reports** or **Audit logs**, category *EntitlementManagement*).

## Step 15: Contractors see nothing: Musa Afolabi

**Musa Afolabi** (SOC contractor) → My Access → **Access packages**. **Expected:** none of the internal packages is listed. He isn't in `GRP-DYN-ALL-Employees`, so the packages don't exist for him. That's AC-06 enforced by the requestor scope, not by an approver remembering the policy.

## Step 16: A single-stage request: Marcus Washington

**Marcus Washington** (Sales Operations) → *Finance Confluence space* → justification *Commission planning for FY27 with Finance* → **Kwame Asante** approves. (Atlassian is design-only, so this grants group membership without a Confluence effect in the lab.)

## Step 17: A partner guest, end to end: Akua Frimpong

1. In the portal, open **AP-KESTREL-PORTAL → Overview** and copy the **My Access portal link**.
2. New private window → open the link → enter `akua.frimpong@kestrel-logistics.example`. **Expected:** you're redirected to **Okta**. Sign in with Akua's Okta password.
3. Back in DanotechInc's My Access → **Request**, justification *Q1 shipment programme coordination*, answer the question → **Submit**.
4. **Lucía Herrera** approves.
5. **Users** in the Entra admin center now lists Akua as a **Guest**, **Identities:** `kestrel-logistics.example` (federated).
6. **Partner portal:** <http://localhost:8080/realms/danotech-partners/account> → *Sign in with DanotechInc (Entra ID)* → enter Akua's email → Okta → back to Entra ID, which asks her to **register MFA** (CA300). Register Microsoft Authenticator. Keycloak opens; in the admin console her user has role `partner-user`.

Akua is now a three-system chain: Okta proves who she is, Entra ID decides what she may access (and for how long), and Keycloak runs the portal. Phase 13 ends her access through a review.

---

# Part E: Verify

## Step 18: Control test and evidence

```powershell
./03-Test-Entitlements.ps1 -AsOf 2026-12-09
"Exit code: $LASTEXITCODE"
./04-Get-EntitlementEvidence.ps1
```

**Expected:** `PASS`, exit code `0`.

**Exercise: bypass the process.** Add Niamh Jones to `GRP-AP-EXP-AUDITOR` directly in the portal and rerun the test: **EM-05** reports she's in the group without a package assignment. Remove her again.

`evidence\` should contain `…-access-requests.csv`, `…-access-approvals.csv` (Jamal and Rachel's stage decisions with justifications), `…-access-assignments.csv` and `…-entitlement-test.csv`, plus screenshots: the two-stage policy, the SoD refusal, Musa's empty My Access, Akua's Okta redirect and guest identity, and WF-04's new tasks.

**After 19 December:** run `../../../phase-04-jml-lifecycle/scripts/powershell/07-Get-JmlEvidence.ps1`. WF-04's results for the three interns show the two new access package tasks running (with nothing to remove, as interns can't request packages).

Commit and open a PR to **Phase 12 Entitlement management**. It changes Phase 04, 07 and 08 files, so label it `risk:high`.

## Validation checklist

- [ ] HR feed caught up; Edem Tetteh disabled
- [ ] `GRP-DYN-ALL-Employees` built in the portal; count matches HR (179 on 9 Dec)
- [ ] CAT-Finance and AP-EXP-AUDIT built in the portal; script reports *matches design*
- [ ] Okta SAML app, Entra IdP federation, collaboration allowlist, external user lifecycle, connected organization
- [ ] 4 catalogs, 6 packages, SoD incompatibility on repo admin
- [ ] Expenses, Keycloak, WF-04 and CA003 connected and verified by their scripts
- [ ] Two-stage approval delivered; repo admin expired after 8 hours; SoD refusal; contractor sees nothing
- [ ] Akua signed in through Okta, approved by Lucía, reached the partner portal
- [ ] Control test passes; bypass exercise detected; evidence exported

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Script 02: `403` on catalogs or role assignments | Identity Governance Administrator not activated | Activate it in PIM, `Disconnect-MgGraph`, rerun |
| Script 02: `Catalog role 'Catalog owner' not found` | Role display names differ | The error lists the available names; adjust the design |
| Script 02 fails on the policy body (`isRequestorJustificationRequired`, `questions`) | API shape differs from the script | Create that package's policy in the portal using the design values, then rerun: the script skips packages that already have a policy |
| `GRP-DYN-ALL-Employees` count wrong | Wrong employee-type attribute | Use the same attribute and value as your working Phase 05 rules |
| A requester doesn't see a package | Not in the requestor group, or **Enable new requests** is off | Check the policy's requestors; group processing time |
| Request stuck *Pending approval* | Approver's email went nowhere | Approver opens My Access → **Approvals** directly |
| IdP federation: *domain is verified* / not accepted | The domain is verified somewhere, or the portal rejects the name | `.example` can't be verified by anyone; if your tenant rejects it, use another domain you control that isn't verified in any tenant |
| Akua isn't redirected to Okta | Federation not saved, or she used the generic sign-in | Use the package's My Access link; check **All identity providers → Custom** |
| Okta sign-in succeeds, Entra says *AADSTS50107* or similar | Issuer, audience or certificate mismatch | Re-upload the metadata; audience must be `urn:federation:MicrosoftOnline` with the `login.srf` URL |
| Akua can't register MFA | CA003 still includes guests | Step 11.4 |
| Keycloak shows no `partner-user` role | Mapper value case, or old session | Values are case-sensitive; sign out of Keycloak and back in |
| WF-04 task name not found | Microsoft's task names differ | The Phase 04 script prints the available names; adjust the JSON |

**Next:** [Phase 13: Access reviews and audit readiness](../phase-13-access-reviews/)
