# PB-02: MFA fatigue (push bombing)

**Signals:** user reports an MFA prompt they didn't start (`userReportedSuspiciousActivity`, raised to **high** user risk); or a burst of MFA prompts ([`kql/mfa-fatigue.kql`](../kql/mfa-fatigue.kql)); or a call to the service desk. **P1** for a VIP, otherwise **P2**.
**Why it matters here:** this is how the August incident against Kwame Asante started. A user only gets an MFA prompt after the **correct password** has been entered. The prompt is the attacker knocking with the right key.

## Steps

1. **Contain immediately** (Security Operator, plus Helpdesk or User Administrator for the session revocation):
   ```powershell
   ./02-Invoke-RiskResponse.ps1 -UserPrincipalName <user> -Action Contain -Incident INC-… -Reason 'MFA fatigue: password known to attacker'
   ```
   This confirms the compromise (high user risk) and revokes sessions. At the next sign-in CA201 requires MFA **and** a secure password change, so the attacker's copy of the password stops working.
2. **Call the user.** Confirm they didn't sign in; tell them a password change is coming and to deny any prompt they didn't start.
3. **Investigate** with the timeline and fatigue queries:
   - Where did the attempts come from? (IP, country, app)
   - **Did any prompt get approved?** A successful sign-in from the attacker's IP means it's a real compromise: run **PB-03** fully, including the persistence check.
   - Other users from the same IPs? A password-spray campaign hits many accounts at once.
4. **Harden the person:** move them to a passkey (Phase 07's phishing-resistant pilot). Number matching stops blind approval; a passkey stops relay, and makes their password useless to an attacker.
5. **Block the source** if it's a single IP or range: add it to a named location used by a block policy (Phase 07 change, through a PR).

## Record

Fatigue KQL output, the user's report, risk actions, whether any prompt was approved, and the follow-up (passkey registered: date).
