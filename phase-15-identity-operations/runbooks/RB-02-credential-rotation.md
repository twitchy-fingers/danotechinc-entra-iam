# RB-02: Credential rotation

**When:** a credential is flagged `ExpiringSoon` or `ExpiredCredential` by the AR-06 attestation (Phase 13) or the KPI *App credentials expiring within 30 days* (Phase 15); or a secret may have leaked.
**Who:** the app's technical owner (from the AR-06 register), with **Application Administrator** (or as app owner).
**Why a runbook:** every 30-day secret created in Phases 05 and 08 expires on a predictable date, and the failure mode is an outage: sign-in to the app stops with *AADSTS7000222: the provided client secret keys are expired*.

## The current schedule

| App | Credential | Created | Expires about | Stored in | Long-term fix |
|---|---|---|---|---|---|
| `app-danotech-expenses` | Client secret, 30 days | ~10 Nov (Phase 05) | **~10 Dec** | App Service app setting `CLIENT_SECRET`; `%USERPROFILE%\danotech-secrets\expenses.env` | Managed identity (Phase 10) |
| `app-danotech-wordpress` | Client secret, 30 days | early Dec (Phase 08) | early Jan | WordPress → Settings → OpenID Connect Client; `wordpress.env` | Phase 10 review |
| `app-danotech-keycloak-broker` | Client secret, 30 days | early Dec | early Jan | Keycloak → `danotech-partners` → Identity providers → `entra-id` | Certificate (private key JWT) |
| `app-danotech-okta-federation` | Client secret, 30 days | early Dec | early Jan | Okta → Security → Identity Providers → DanotechInc Entra ID | Phase 10 review |
| `app-danotech-finance-export` | Certificate | early Dec | per certificate (Phase 08) | Your PC's certificate store | Already a certificate |
| SAML signing certificates (Salesforce, GitHub) | Certificate | Phase 08 | 3 years | Entra ID | Rotate 60 days before expiry |

Use the actual dates from the attestation sheet's `Credentials` column.

## Rotate a client secret (no downtime)

**Overlap, then remove.** Two valid secrets can exist at once, so the app never has a moment without one.

1. **Entra admin center → App registrations → the app → Certificates & secrets → New client secret.** Description: `rotated-YYYYMMDD-INC/CHG`, **Expires: Custom, 30 days** (lab) → **Add**. Copy the **Value** now: it's shown once.
2. **Put it where the app reads it** (table above). For Expenses: **App Service → Settings → Environment variables → `CLIENT_SECRET` → Edit → Apply** (the app restarts); then update `expenses.env` for local runs.
3. **Test** a fresh sign-in to the app in a private window. For Expenses: <https://…azurewebsites.net> → sign in → Home shows your roles.
4. **Delete the old secret** in **Certificates & secrets**. Only now: if step 3 failed, the old one is your rollback (unless it has already expired).
5. **Record:** the attestation sheet row (Phase 13) or a change record: app, old expiry, new expiry, who, tested how.

## Rotate a certificate (finance export)

Create the new certificate exactly as in Phase 08 Step 21, **upload** it alongside the old one, switch the job's thumbprint, run the job once, then remove the old certificate from the app registration.

## If a secret leaked

Same steps, but **delete the leaked secret first** (accept the outage), then check the app's service principal sign-ins (**Enterprise applications → the app → Sign-in logs → Service principal sign-ins**) for use from unknown IPs since the leak. Open an incident (PB-05 covers investigation of what the app accessed).
