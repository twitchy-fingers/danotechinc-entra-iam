# PB-03: Leaked or compromised credentials

**Signals:** `leakedCredentials`; high user risk; a failed CA200 challenge (right password, wrong MFA); confirmed compromised by another playbook. **P2**, **P1** for admin or VIP.

## Steps

1. **Contain** (if PB-02 didn't already): `02-Invoke-RiskResponse.ps1 -Action Contain`. The user changes their password through CA201 at the next sign-in. If they can't (lost phone, no MFA method): the service desk issues a TAP after verifying identity by video call with the manager present (Phase 04's TAP process).
2. **Persistence check** (the step most often skipped). In the timeline and the user's **Authentication methods** blade:
   - MFA methods added in the window: **delete any the user doesn't recognise** (an attacker's Authenticator survives a password change)
   - App consents or new app registrations by the user (PB-05)
   - Access package requests in My Access, or PIM activations
   - Mail forwarding or inbox rules (Exchange isn't in the lab; listed for production)
3. **Scope:** what did the account access? Sign-ins per app since the first detection. For Danotech Expenses, check the app's activity log for claims viewed or approved.
4. **Recover:** once the password is changed and methods are clean, the risk state moves to *remediated*. If the user had a passkey only and no password was ever used, dismiss the risk with a reason.
5. **Notify** the data owner (Rachel Okafor for Expenses) if data was accessed. GRC (Nana Agyeman) decides on any external notification.

## Record

Timeline, methods before and after, apps accessed, actions log, the data owner's notification.
