# PB-07: Compromised partner guest

**Signals:** medium or high risk on a Kestrel Logistics guest; Kestrel's security team reports a compromised account; unusual activity in the partner portal. **P2.**
**Why it's different:** DanotechInc doesn't own the identity. Kestrel's Okta authenticates the guest (Phase 12 SAML federation), so a password change has to happen **at Kestrel**. DanotechInc controls only what the guest can reach here.

## Steps

1. **Contain here** (User Administrator through PIM). For a guest, Contain disables the account and revokes sessions:
   ```powershell
   ./02-Invoke-RiskResponse.ps1 -UserPrincipalName <their email> -Action Contain -Incident INC-… -Reason '<signal>'
   ```
2. **Remove their access package assignment** (Lucía Herrera or IAM): **AP-KESTREL-PORTAL → Assignments → Remove**. When the last assignment goes, the external user lifecycle (Phase 12) keeps them blocked and deletes them after the configured days.
3. **Tell Kestrel** through the contact in the connected organization: their user, the time and IPs. Ask them to reset the account in Okta and confirm when done.
4. **Check the portal side:** Keycloak's events for the user (Phase 08 broker) for what they did in the partner portal.
5. **Restore** only after Kestrel confirms, through a new access request approved by Lucía. Never re-enable the old guest by hand.

## Lab exercise

Tabletop: Akua Frimpong was deleted after Phase 13's review. Walk the steps as if she still existed, and confirm from Phase 12 evidence which settings make step 2 automatic.
