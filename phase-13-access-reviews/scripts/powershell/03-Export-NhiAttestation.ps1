#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    AR-06: exports every application and managed identity in the tenant, with owners,
    credentials, permissions and last sign-in, as an attestation sheet for their owners.

.DESCRIPTION
    Access reviews for service principals need Workload ID Premium, which DanotechInc doesn't
    have. Owners attest instead. This script builds the sheet; owners fill in Decision,
    ReduceTo, Justification and AttestedBy; 04-Complete-NhiAttestation.ps1 checks and applies it.

    Flags (the reason an owner should look hard at a row):
      NotInRegister      not in the design's app register: nobody has claimed it
      NoOwner            no owner in Entra ID: nobody gets the expiry emails
      ExpiredCredential  a secret or certificate has expired (it's dead weight, or something is failing)
      ExpiringSoon       a credential expires within credentialWarningDays
      UsesSecret         has a client secret (prefer certificates or federation: Phase 10)
      HighPrivilege      an application permission that can change the directory or read all mail/files
      DirectoryRole      the identity holds an Entra ID role
      Unused90d          no sign-in for 90 days (or never)

    Microsoft's first-party apps aren't exported: their owner is Microsoft.
.EXAMPLE
    ./03-Export-NhiAttestation.ps1
#>
param()
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo   = Resolve-Path (Join-Path $phase '..')
$design = (Get-Content (Join-Path $phase 'config\access-review-design.json') -Raw -Encoding utf8 | ConvertFrom-Json).nhi
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'Application.Read.All', 'AuditLog.Read.All', 'RoleManagement.Read.Directory', 'DelegatedPermissionGrant.Read.All'

function Get-All($uri) { $all = @(); while ($uri) { $p = Invoke-MgGraphRequest -Method GET -Uri $uri; $all += $p.value; $uri = $p.'@odata.nextLink' }; $all }
$now = (Get-Date).ToUniversalTime()
$highPriv = '^(Directory\..*Write|RoleManagement\.|AppRoleAssignment\.ReadWrite|Application\.ReadWrite\.All|User\.ReadWrite\.All|Group\.ReadWrite\.All|Mail\.|Files\.ReadWrite\.All|Sites\.FullControl|.*\.ReadWrite\.All$)'

$resourceRoles = @{}   # resource SP id -> @{ appRoleId = value }
function Get-RoleValue($resourceId, $roleId) {
    if (-not $resourceRoles[$resourceId]) {
        $sp = Invoke-MgGraphRequest -Method GET -Uri "v1.0/servicePrincipals/$($resourceId)?`$select=appRoles"
        $resourceRoles[$resourceId] = @{}; foreach ($r in $sp.appRoles) { $resourceRoles[$resourceId][$r.id] = $r.value }
    }
    $resourceRoles[$resourceId][$roleId]
}
$signIns = @{}
try {
    foreach ($s in Get-All 'beta/reports/servicePrincipalSignInActivities?$top=999') { $signIns[$s.appId] = $s.lastSignInActivity.lastSignInDateTime }
} catch { Write-Host "Sign-in activity unavailable ($($_.Exception.Message.Split([Environment]::NewLine)[0])); LastSignIn left blank." -ForegroundColor Yellow }

# App registrations (with their service principals), then managed identities
$targets = @()
foreach ($a in Get-All 'v1.0/applications?$select=id,appId,displayName,passwordCredentials,keyCredentials&$top=999') {
    $sp = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/servicePrincipals?`$filter=appId eq '$($a.appId)'&`$select=id,servicePrincipalType,passwordCredentials,keyCredentials,accountEnabled").value | Select-Object -First 1
    $targets += [pscustomobject]@{ Type = 'Application'; App = $a; Sp = $sp }
}
foreach ($sp in Get-All "v1.0/servicePrincipals?`$filter=servicePrincipalType eq 'ManagedIdentity'&`$select=id,appId,displayName,alternativeNames,accountEnabled") {
    $targets += [pscustomobject]@{ Type = 'ManagedIdentity'; App = $null; Sp = $sp }
}

$rows = foreach ($t in $targets) {
    $name  = if ($t.App) { $t.App.displayName } else { $t.Sp.displayName }
    $appId = if ($t.App) { $t.App.appId } else { $t.Sp.appId }
    $reg   = $design.apps | Where-Object displayName -eq $name
    $flags = [System.Collections.Generic.List[string]]::new()
    if (-not $reg) { $flags.Add('NotInRegister') }

    # Owners
    $owners = @()
    if ($t.App) { $owners += (Get-All "v1.0/applications/$($t.App.id)/owners?`$select=userPrincipalName").userPrincipalName }
    if ($t.Sp)  { $owners += (Get-All "v1.0/servicePrincipals/$($t.Sp.id)/owners?`$select=userPrincipalName").userPrincipalName }
    $owners = @($owners | Where-Object { $_ } | Sort-Object -Unique)
    if (-not $owners -and $t.Type -eq 'Application') { $flags.Add('NoOwner') }

    # Credentials: app secrets/certs, SP certs (SAML signing), federated credentials
    $creds = @()
    foreach ($c in @($t.App.passwordCredentials) + @($t.Sp.passwordCredentials)) { if ($c) { $creds += [pscustomobject]@{ Kind = 'secret'; Name = $c.displayName; End = [datetime]$c.endDateTime } } }
    # App certificates authenticate the app; on the SP only 'Sign' entries count (SAML signing; each also has a 'Verify' twin)
    $certs = @($t.App.keyCredentials) + @($t.Sp.keyCredentials | Where-Object usage -eq 'Sign')
    foreach ($c in $certs) { if ($c) { $creds += [pscustomobject]@{ Kind = 'certificate'; Name = $c.displayName; End = [datetime]$c.endDateTime } } }
    if ($t.App) { foreach ($f in Get-All "v1.0/applications/$($t.App.id)/federatedIdentityCredentials") { $creds += [pscustomobject]@{ Kind = 'federated'; Name = $f.subject; End = $null } } }
    if ($creds | Where-Object Kind -eq 'secret') { $flags.Add('UsesSecret') }
    if ($creds | Where-Object { $_.End -and $_.End -lt $now }) { $flags.Add('ExpiredCredential') }
    elseif ($creds | Where-Object { $_.End -and $_.End -lt $now.AddDays($design.credentialWarningDays) }) { $flags.Add('ExpiringSoon') }
    $next = $creds | Where-Object { $_.End -and $_.End -ge $now } | Sort-Object End | Select-Object -First 1

    # Permissions it holds: application permissions and tenant-wide delegated grants
    $perms = @(); $roles = @(); $assignedTo = 0
    if ($t.Sp) {
        foreach ($p in Get-All "v1.0/servicePrincipals/$($t.Sp.id)/appRoleAssignments") {
            $v = Get-RoleValue $p.resourceId $p.appRoleId; $perms += "$($p.resourceDisplayName):$v (app)"
            if ($v -match $highPriv) { $flags.Add('HighPrivilege') }
        }
        foreach ($g in Get-All "v1.0/oauth2PermissionGrants?`$filter=clientId eq '$($t.Sp.id)'") {
            if ($g.consentType -eq 'AllPrincipals') { $perms += ($g.scope.Trim() -split '\s+' | ForEach-Object { "$_ (delegated, all users)" }) }
        }
        $roles = (Get-All "v1.0/roleManagement/directory/roleAssignments?`$filter=principalId eq '$($t.Sp.id)'&`$expand=roleDefinition").roleDefinition.displayName
        if ($roles) { $flags.Add('DirectoryRole') }
        $assignedTo = @(Get-All "v1.0/servicePrincipals/$($t.Sp.id)/appRoleAssignedTo?`$select=principalDisplayName&`$top=999").Count
    }
    $last = $signIns[$appId]
    if ($signIns.Count -and (-not $last -or [datetime]$last -lt $now.AddDays(-90))) { $flags.Add('Unused90d') }

    [pscustomobject]@{
        App = $name; AppId = $appId; Type = $t.Type; Phase = $reg.phase
        BusinessOwner = $reg.businessOwner; TechnicalOwner = $reg.technicalOwner; OwnersInEntra = $owners -join '; '
        Credentials = ($creds | ForEach-Object { if ($_.End) { "$($_.Kind) '$($_.Name)' to $($_.End.ToString('yyyy-MM-dd'))" } else { "$($_.Kind) $($_.Name)" } }) -join '; '
        NextExpiry = if ($next) { $next.End.ToString('yyyy-MM-dd') } else { '' }
        Permissions = $perms -join '; '; DirectoryRoles = $roles -join '; '; AssignedPrincipals = $assignedTo
        LastSignIn = $last; Flags = ($flags | Sort-Object -Unique) -join ' '
        Decision = ''; ReduceTo = ''; Justification = ''; AttestedBy = ''; AttestedOn = ''
    }
}

$file = Join-Path $phase ("attestations\{0}-nhi-attestation.csv" -f (Get-Date -Format 'yyyyMMdd'))
$rows | Sort-Object BusinessOwner, App | Export-Csv $file -NoTypeInformation -Encoding utf8
$rows | Format-Table App, Type, BusinessOwner, NextExpiry, Flags -AutoSize -Wrap
Write-Host "$($rows.Count) identities; $(@($rows | Where-Object Flags).Count) flagged. Sheet: $file" -ForegroundColor Cyan
Write-Host 'Owners fill in Decision (Keep, Reduce or Remove), ReduceTo (permissions to REMOVE, e.g. "Microsoft Graph:User.Read.All"), Justification, AttestedBy, AttestedOn.'
