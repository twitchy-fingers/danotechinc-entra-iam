# PB-04: Token theft and session replay

**Signals:** `anomalousToken`, `tokenIssuerAnomaly`, `attemptedPrtAccess`, sign-ins with an existing session from a new country or ASN without a fresh authentication. **P2**.
**Why it's different:** the attacker has a **session**, not a password. A password change alone doesn't end it, and MFA was already satisfied when the token was stolen (an adversary-in-the-middle phishing page, or malware on the device).

## Steps

1. **Revoke sessions first**, then confirm compromised:
   ```powershell
   ./02-Invoke-RiskResponse.ps1 -UserPrincipalName <user> -Action Contain -Incident INC-… -Reason 'Token replay from <IP>'
   ```
   Apps that support Continuous Access Evaluation (Microsoft 365, Graph) reject the stolen token within minutes; others at the next refresh (up to 1 hour).
2. **Find the source:** the device the token came from. If it's the user's device, it's suspected malware: isolate it (Intune/Defender in production) before the user signs in again, or the new token will be stolen too.
3. **Investigate** with the timeline: successful sign-ins whose IP or country doesn't match the device's.
4. **Prevent:** passkeys stop the AiTM phishing that steals most tokens. In production, token protection (session binding) for supported apps, and CA requiring compliant devices, reduce what a stolen token can do. (Both are design-only in the lab: no device management.)

## Lab note

Token theft can't be safely simulated in the lab. Run it as a tabletop: walk the steps with Priya Sharma using the PB-02 incident's data, and record the decisions.
