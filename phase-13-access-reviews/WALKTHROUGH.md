# Phase 13 Walkthrough: Access Reviews and Audit Readiness

**Goal:** Review privileged, requested, partner and hand-assigned access with the people accountable for it, have the results applied automatically, attest every non-human identity, and build an evidence index an auditor can work from.

**When:** Build on 11 December 2026; reviews run **14–16 December** (AR-01 until 17 December). Everything completes before the licences end on 22 December.
**Time:** About 2 hours to build, plus 15 minutes a day while the reviews run, plus the reviewers' time.
**Performed by:** Kofi Owusu (IAM) builds; Nana Agyeman (GRC) runs the campaign; reviewers decide.

## Prerequisites

- Phase 12 complete: access packages with live assignments (Ananya Khan, Marcus Washington, Akua Frimpong).
- Phase 06 PIM eligibility and PIM groups in place.
- Reviewer emails go to the lab mailbox you set in Phase 04 (`05-Set-LabManagerNotificationMail.ps1`). Reviewers can always go straight to <https://myaccess.microsoft.com> → **Access reviews** instead.

Scripts run from `phase-13-access-reviews\scripts\powershell\` as `adm.kofi.owusu` with **Identity Governance Administrator** activated. Portal menu names shift between releases; use the search box if a path doesn't match.

| Part | Steps | When | What |
|---|---|---|---|
| A | 1–2 | 11 Dec | Prepare: the mover case, reviewer sign-ins |
| B | 3–6 | 11 Dec | Build: three reviews by hand, six by script |
| C | 7–12 | 14–16 Dec | Run the campaign: reviewers decide |
| D | 13–15 | 14–16 Dec | Non-human identity attestation |
| E | 16–18 | 17 Dec | Results, control test, evidence index |

---

# Part A: Prepare (11 December)

## Step 1: Create the mover case: Miguel Hernández

**Why:** Miguel moved from Sales Operations to Finance on 10 November (Phase 04). HR-driven groups moved with him automatically. But people often ask to keep *something* from their old job "just for the hand-over", and that request is exactly what lingers. This step creates it so the review can catch it.

1. Issue a TAP and register Authenticator for Miguel if he hasn't signed in yet (Step 2's command includes him).
2. **Miguel Hernández** → <https://myaccess.microsoft.com> → *Salesforce read-only reporting* → **Request**, justification *Hand-over of the Sales Ops pipeline reports to Marcus* → **Submit**.
3. **Fernanda Castillo** (the package's approver) approves: *Hand-over only*.

Miguel now holds a 14-day assignment. On 14 December the review asks his **current** manager, Kwame Asante (CFO), about it, not Fernanda.

## Step 2: Reviewer sign-ins

Reviewers who haven't signed in yet need a TAP and Authenticator:

```powershell
$people = 'miguel.hernandez', 'oliver.hughes', 'yaw.darko', 'ngozi.balogun', 'marcus.thompson', 'oluwaseun.ogunleye', 'arjun.iyer', 'brandon.collins', 'lucia.herrera', 'fernanda.castillo' |
    ForEach-Object { "$_@danotechinc.onmicrosoft.com" }
..\..\..\phase-04-jml-lifecycle\scripts\powershell\06-New-TemporaryAccessPass.ps1 -UserPrincipalName $people
```

Skip anyone who already signed in during Phase 12. Send each reviewer [`reviewer-guide.md`](reviewer-guide.md) (in the lab, read it once yourself: it's what each decision below follows).

---

# Part B: Build the reviews (11 December)

Every review in this phase uses these **common settings**. Where a step says *common settings*, use these:

| Setting | Value | Why |
|---|---|---|
| Recurrence | **One time** | Lab campaigns run once; the production cadence is in the design file |
| Start date | **14 December 2026** | |
| Enable reviewer decision helpers | **No sign-in within 30 days** | Shows *Recommended: Deny* next to inactive people |
| Auto apply results to resource | **On** | Decisions are carried out, not listed |
| Justification required | **On** | Auditors read the reasons |
| Email notifications, Reminders | **On** | |
| Additional content for reviewer email | *Guide: phase-13-access-reviews/reviewer-guide.md in the IAM repository* | |

## Step 3: AR-01, privileged directory roles (by hand)

**Why by hand:** it's the first privileged review, and the CISO will ask exactly what it covers. Building it shows every option.

**ID Governance → Access reviews → New access review** (or **Privileged Identity Management → Microsoft Entra roles → Access reviews → New**):

| Tab | Setting | Value |
|---|---|---|
| Review type | Select what to review | **Microsoft Entra roles** |
| | Review scope | **Users and groups** (service principals need Workload ID Premium; Part D covers them) |
| | Roles | Global Administrator, Privileged Role Administrator, User Administrator, Conditional Access Administrator, Application Administrator, Identity Governance Administrator, Security Operator, Helpdesk Administrator |
| | Assignment type | **All active and eligible assignments** |
| Reviews | Reviewers | **Selected user(s) or group(s)** → Oliver Hughes |
| | Duration | **3** days |
| | (rest) | Common settings |
| Settings | If reviewers don't respond | **No change** |
| Review + create | Name | `AR-01 Privileged directory roles (PIM)` (exact) |
| | Description | *Quarterly privileged access review (AC-15). Reviewed by the CISO.* |

**Why "No change" here, when every other review removes or follows the recommendation:** if Oliver is ill for three days, a "Deny" default would remove Daniel's Global Administrator eligibility and Adaeze's Privileged Role Administrator eligibility, leaving only break-glass. Silence on privileged access must be *noticed*, not acted on: the control test (RV-04) and Nana's progress report flag it.

## Step 4: AR-02, just-in-time app admin groups (by hand)

**ID Governance → Access reviews → New access review:**

| Tab | Setting | Value |
|---|---|---|
| Review type | Select what to review | **Teams + Groups** → **Select Teams + groups** |
| | Groups | `GRP-ROLE-PIM-SF-ADMIN`, `GRP-ROLE-PIM-GH-OWNER`, `GRP-ROLE-PIM-WP-ADMIN`, `GRP-ROLE-PIM-ATL-ADMIN`, `GRP-ROLE-PIM-KC-ADMIN` |
| | Scope | **All users** |
| | PIM assignment type (shown for PIM-enabled groups) | **All active and eligible assignments** |
| Reviews | Reviewers | **Group owner(s)**; fallback **Adaeze Nwosu** |
| | Duration | **2** days; common settings |
| Settings | If reviewers don't respond | **Take recommendations** |
| | Action to apply on denied users | **Remove user's membership from the resource** |
| Review + create | Name | `AR-02 Just-in-time app admin groups (PIM for Groups)` |

The admins in these groups are only **eligible** (Phase 06), so a review of active members alone would show almost nobody. If your portal doesn't offer the eligible option, create the review anyway and note it in your PR; the control test still checks Diego's eligibility directly.

## Step 5: AR-05, SaaS pilot groups, manager review (by hand)

| Tab | Setting | Value |
|---|---|---|
| Review type | Teams + Groups | `GRP-ASG-APP-Salesforce-Pilot`, `GRP-ASG-APP-GitHub-Pilot`, `GRP-ASG-APP-Okta-Kestrel-Pilot`; scope **All users** |
| Reviews | Reviewers | **Managers of users**; fallback **Adaeze Nwosu** |
| | Duration | **2** days; common settings |
| Settings | If reviewers don't respond | **Take recommendations** |
| | Action on denied users | **Remove user's membership from the resource** |
| Review + create | Name | `AR-05 SaaS pilot access (manager review)` |

Selecting three groups creates **one review with three instances**, one per group. Each member is reviewed by *their* manager: Brandon Collins reviews Niamh Jones, Marcus Thompson reviews Brandon, Lucía Herrera reviews Femi Okonkwo, and so on. Nobody reviews themselves.

## Step 6: Create the package reviews by script, and check yours

```powershell
./01-New-AccessReviews.ps1
```

**Expected:**
```
portal   AR-01 built in the portal: matches design (NotStarted)
portal   AR-02 built in the portal: matches design (NotStarted)
portal   AR-05 built in the portal: matches design (NotStarted)
created  AR-03 Requested access: Expense audit access (reviewers: manager; fallback rachel.okafor@…; 2 days from 2026-12-14)
… four more AR-03 reviews …
created  AR-04 Partner guests: Kestrel Logistics (reviewers: users; …)
```

`DIFFERS` lines name the setting (for example `if reviewers don't respond: 'Deny', expected 'None'`). Fix it in the portal (**review → Settings**) and rerun.

**Why AR-03's fallback is the resource owner:** a review of someone with no manager in HR (or a manager who has left) still needs a reviewer, and the person who approved the access is the next best judge.

In the portal, **ID Governance → Access reviews** now lists nine reviews, all *Not started*.

---

# Part C: Run the campaign (14–16 December)

On the morning of 14 December the reviews start and emails go out. Check they did:

```powershell
./02-Get-AccessReviewProgress.ps1
```

Each review shows **InProgress**, its decision count, and **WaitingOn** (reviewers who haven't finished). Use a separate private window per reviewer for the steps below.

## Step 7: Oliver Hughes reviews privileged roles (AR-01)

1. **Oliver** → My Access → **Access reviews** → *AR-01 Privileged directory roles (PIM)*.
2. The list shows each admin account and role, eligible or active, and Microsoft's recommendation. Note what's there:
   - **Break-glass accounts** with *active, permanent* Global Administrator. **Approve**: *Break-glass, permanent by design (Phase 01). Last tested: [date from Phase 01 evidence].*
   - **Emily Carter** (`adm.emily.carter`) eligible for *Conditional Access Administrator*. Check her history first: **PIM → Microsoft Entra roles → Resource audit**, filter on her account. She's never activated it: CA work is Adaeze's and Kofi's. **Deny**: *Never activated; CA changes are made by Adaeze and Kofi. Least privilege. Re-request through PIM if her role changes.*
   - Everyone else: **Approve**, each with a specific reason (*IAM engineer; activated User Administrator for Phase 04 joiners*), not "OK".
3. **Submit.** Decisions are recorded but nothing is applied until the review ends.

## Step 8: Application owners review admin groups (AR-02)

- **Yaw Darko** (owner of `GRP-ROLE-PIM-ATL-ADMIN`): **Deny** Diego Ramírez: *Atlassian is design-only in the lab: nothing to administer.*
- **Fernanda Castillo**, **Carlos Gutiérrez**, **Ngozi Balogun**, **Lucía Herrera**: approve their groups' eligible admins with reasons.

Diego has eligibility in three PIM groups plus four directory roles: this is where reviews find the "collector". One denial here, made by the person who owns the app, is worth more than an IAM-wide clean-up nobody owns.

## Step 9: Managers review requested access (AR-03)

| Reviewer | Person | Package | Decision and reason |
|---|---|---|---|
| **Kwame Asante** | Miguel Hernández | Salesforce read-only reporting | **Deny**: *Moved to FP&A on 10 Nov; Sales Ops hand-over finished.* |
| **Jamal Washington** | Ananya Khan | Expense audit access | **Approve**: *Vendor review still running.* |
| **Fernanda Castillo** | Marcus Washington | Finance Confluence space | **Approve**: *FY27 commission planning with Finance.* |

The *GitHub repository admin* and *Production read* reviews have **no one to review**: Valeria's 8-hour assignment expired days ago. That's the evidence for those packages: expiry already did the reviewer's job.

## Step 10: The sponsor reviews the partner (AR-04)

**Lucía Herrera** → *AR-04 Partner guests: Kestrel Logistics* → Akua Frimpong → **Deny**: *Q1 programme coordination complete.*

## Step 11: Managers review the SaaS pilots (AR-05), and one doesn't

- **Brandon Collins** approves Niamh Jones (Salesforce pilot). **Marcus Thompson** approves Brandon (Salesforce) and Lucía (Okta pilot). **Oluwaseun Ogunleye** approves Valeria Morales and **Arjun Iyer** approves Carlos Gutiérrez (GitHub pilot).
- **Lucía Herrera deliberately does nothing** about Femi Okonkwo in the Okta pilot.

Femi has never signed in, so his row shows **Recommended: Deny**. When the review ends, *Take recommendations* removes him without anyone deciding. That's the silent case the default exists for.

## Step 12: Chase, then close

On 15 December, Nana chases:
```powershell
./02-Get-AccessReviewProgress.ps1 -Remind
```

The reviews end on their own at the end of 16 December (AR-01 on 17 December) and apply their results within a few hours. **Lab shortcut** if you've finished early and want results now:
```powershell
./02-Get-AccessReviewProgress.ps1 -Only AR-04 -Stop
```
Stopping a review applies the defaults and the results exactly as if it had run out. Don't stop AR-05 before Step 11's *no response* case has had time to be a real no-response (stopping it is fine: Lucía still didn't respond).

---

# Part D: Non-human identities (14–16 December)

## Step 13: Export the attestation sheet

```powershell
./03-Export-NhiAttestation.ps1
```

**Expected:** a table of every app registration and managed identity in the tenant, with flags, and `attestations\20261214-nhi-attestation.csv`. Things you should see:

| App | Likely flags | What it means |
|---|---|---|
| `app-danotech-expenses` | `UsesSecret`, **`ExpiredCredential`** or `ExpiringSoon` | The 30-day secret from Phase 05 (about 10 December). If the app already broke, this is why. |
| `app-danotech-wordpress`, `-keycloak-broker`, `-okta-federation` | `UsesSecret`, `ExpiringSoon` | 30-day secrets from Phase 08 (early January) |
| `app-danotech-iam-automation` | `HighPrivilege`? | Read-only by design (Phase 01). If it shows a *ReadWrite* permission, find out why. |
| The Deployment Center managed identity (Phase 05) | `NotInRegister` | Real, needed, and nobody recorded it |
| Leftovers from experiments (for example a test app from the Phase 05 GitHub OIDC troubleshooting) | `NotInRegister`, `NoOwner`, `Unused90d` | The classic orphan |

## Step 14: Owners decide

Open the CSV in Excel. For each row, as its owner (play each in the lab), fill in **Decision** (`Keep`, `Reduce` or `Remove`), **ReduceTo** (only for Reduce: permissions to *remove*, like `Microsoft Graph:User.Read.All`), **Justification**, **AttestedBy** (the owner's UPN) and **AttestedOn**.

- **Keep** the apps in the register. For the Expenses secret, the justification records the rotation: *Rotating per RB-02 on 14 Dec*, and actually do it ([RB-02](../phase-15-identity-operations/runbooks/RB-02-credential-rotation.md)).
- **The managed identity:** add it to `config/access-review-design.json` → `nhi.apps` (business owner Rachel Okafor, technical owner Kofi Owusu, phase `05`) in your PR, then mark it **Keep**. An unregistered identity can only be removed: claiming it is a reviewed change.
- **Orphans:** **Remove**, attested by `adaeze.nwosu@…` (as IAM Manager) with *Test app from Phase 05 troubleshooting; no owner; never used.* An app nobody has claimed has no owner to attest, so Remove is the only decision the script accepts for it, from anyone.

Save it as UTF-8 CSV.

## Step 15: Check, then apply

```powershell
./04-Complete-NhiAttestation.ps1 -Path ..\..\attestations\20261214-nhi-attestation.csv
```

Fix every problem it lists (missing reasons, wrong attester, a `ReduceTo` that doesn't match a held permission), then:

```powershell
./04-Complete-NhiAttestation.ps1 -Path ..\..\attestations\20261214-nhi-attestation.csv -Apply
```

**Expected:** `disabled service principal` for orphans, `added owner …` where an app had none, `rotate credential …` to-dos, and `Attestation complete`. A disabled service principal can be re-enabled in **Enterprise applications → Properties → Enabled for users to sign in**; delete it in 30 days if nothing broke.

---

# Part E: Results and evidence (17 December)

## Step 16: Check the outcomes in the portal

| Where | What you should see |
|---|---|
| **PIM → Microsoft Entra roles → Assignments → Eligible** | Emily Carter no longer eligible for Conditional Access Administrator |
| **PIM → Groups → GRP-ROLE-PIM-ATL-ADMIN → Assignments** | Diego Ramírez gone |
| **AP-SF-READONLY → Assignments** | Miguel Hernández: *Expired / removed*; he's out of `GRP-AP-SF-READONLY` |
| **Users → Akua Frimpong** | **Sign-in blocked**; 1 day later she's in **Deleted users** |
| **GRP-ASG-APP-Okta-Kestrel-Pilot → Members** | Femi Okonkwo gone (no one decided; the recommendation did) |
| **Access reviews → each review → Results** | *Applied* for each decision, with reviewer and reason |

## Step 17: Control test and evidence

```powershell
./05-Get-AccessReviewEvidence.ps1
./06-Test-AccessReviews.ps1
"Exit code: $LASTEXITCODE"
```

**Expected:** six `as expected` lines (one per design outcome), then `PASS`, exit code `0`.

**Exercise: the role model grows, the reviews don't.** In a throwaway branch, add a sixth entry to `pimGroups` in `phase-06-privileged-access/config/privileged-access-design.json` (copy `GRP-ROLE-PIM-KC-ADMIN`'s entry and rename it to an existing group, for example `GRP-AP-EXP-AUDITOR`). Don't deploy anything; just rerun the test. **RV-03** reports *PIM group GRP-AP-EXP-AUDITOR isn't in AR-02*. That's how the test keeps reviews in step with the role model as it grows. Discard the branch.

## Step 18: Build the evidence index

From the repository root:

```powershell
python phase-13-access-reviews/scripts/python/build_evidence_index.py
```

**Expected:** one line per control. Any `Missing` means a phase's evidence script hasn't been run (or its output wasn't committed): run it, then rerun the index. It writes `evidence\audit\YYYYMMDD-evidence-index.md`, which renders on GitHub as a table with links. That page is what Nana gives the auditor first.

`evidence\` should contain `…-access-review-progress.csv` (one per day), `…-access-review-decisions.csv`, `…-access-review-definitions.json`, `…-access-review-test.csv`, the three `…-nhi-attestation-*.csv` files, `audit\…-evidence-index.md`, and screenshots of: AR-01's settings, Oliver's review with recommendations, Akua blocked, Femi's *Not reviewed → Denied (recommendation)* row.

Commit and open a PR to **Phase 13 Access reviews**. It changes the app register, so label it `risk:medium`.

## Validation checklist

- [ ] Mover case created (Miguel's hand-over request)
- [ ] AR-01, AR-02 and AR-05 built in the portal; script reports *matches design*
- [ ] Six package reviews created by script
- [ ] Every reviewer decided with a reason, except Lucía on Femi
- [ ] Outcomes applied: Emily, Diego, Miguel, Akua (blocked then deleted), Femi
- [ ] NHI attestation exported, completed, applied; Expenses secret rotated
- [ ] Control test passes; coverage exercise detected
- [ ] Evidence index built; no `Missing` controls

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `403` creating reviews | Identity Governance Administrator not activated | Activate it in PIM, `Disconnect-MgGraph`, rerun |
| Script 01: package review fails with `400` on `scope` | Graph rejects the access package query in your tenant | Create that review in the portal (**Access packages** review type) with the design values and the exact name; the script then skips it |
| Script 01: `400` on `recurrence` | One-time recurrence shape | Create one in the portal, read it with `Invoke-MgGraphRequest GET …/definitions/{id}` and copy its `recurrence` into the script |
| No *Microsoft Entra roles* review type | Portal location | Use **PIM → Microsoft Entra roles → Access reviews** |
| Reviewer sees nothing in My Access | The review hasn't started, or they have nothing to review | Check `02` output; a reviewer with no rows isn't shown the review |
| A manager review lists *fallback* reviewers for someone | That person has no manager in Entra ID | Fix the manager in HR (Phase 04) |
| Decisions not applied after the end | Applying takes a few hours | Wait, then `02 -Apply` |
| Akua still enabled after denial | External user lifecycle off, or she has another assignment | Phase 12 Step 8; check her other assignments |
| `03` warns sign-in activity unavailable | `AuditLog.Read.All` not consented, or the report isn't available | `LastSignIn` stays blank and `Unused90d` isn't flagged; the rest works |
| `04`: *attested by … who isn't its owner* | The attester isn't in the app register | Use the business or technical owner from the register |

**Next:** [Phase 15: Identity operations](../phase-15-identity-operations/) (built next, inside the licence window)
