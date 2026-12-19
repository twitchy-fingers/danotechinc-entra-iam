#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Creates the access package resource groups (GRP-AP-*), and checks the employees group you
    built in the portal.

.DESCRIPTION
    Each access package grants membership of one ASSIGNED group, owned by the resource owner.
    Applications are connected to the group, never to the package directly, so the same group
    works with SSO apps (Phase 08), Azure roles (Phase 09) and reviews (Phase 13).

    Nobody should add members to a GRP-AP-* group by hand: membership only comes from approved,
    expiring package assignments. 03-Test-Entitlements.ps1 checks that (EM-05).

    Also verifies GRP-DYN-ALL-Employees (built by hand, walkthrough Step 2):
      - its rule contains the account-enabled and company guards
      - its member count matches the active employees in today's HR snapshot (Phase 04)
.EXAMPLE
    ./01-New-AccessPackageGroups.ps1 -AsOf 2026-12-09
#>
param([datetime] $AsOf = (Get-Date).Date)
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo   = Resolve-Path (Join-Path $phase '..')
$design = Get-Content (Join-Path $phase 'config\entitlement-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'Group.ReadWrite.All', 'User.Read.All'

# --- Check the portal-built employees group ------------------------------------
$eg = $design.employeesGroup
$g = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups?`$filter=displayName eq '$($eg.name)'&`$select=id,membershipRule,groupTypes").value | Select-Object -First 1
if (-not $g) { throw "$($eg.name) not found. Build it in the portal first (walkthrough Step 2)." }
if ($g.groupTypes -notcontains 'DynamicMembership') { Write-Host "  $($eg.name) isn't dynamic" -ForegroundColor Red }
foreach ($must in $eg.ruleMustContain) {
    if (($g.membershipRule -replace '\s+', ' ') -notmatch [regex]::Escape($must)) { Write-Host "  $($eg.name) rule is missing: $must" -ForegroundColor Red }
}
$count = Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups/$($g.id)/members/`$count" -Headers @{ ConsistencyLevel = 'eventual' } -OutputType PSObject
$snapshot = Join-Path $repo ("phase-04-jml-lifecycle\output\hr-snapshot-{0}.csv" -f $AsOf.ToString('yyyyMMdd'))
if (Test-Path $snapshot) {
    $expected = @(Import-Csv $snapshot -Encoding utf8 | Where-Object {
        $_.EmployeeType -eq 'Employee' -and $_.EmploymentStatus -eq 'Active' -and (-not $_.EndDate -or [datetime]$_.EndDate -ge $AsOf.Date) }).Count
    $colour = if ($count -eq $expected) { 'Green' } else { 'Yellow' }
    Write-Host "$($eg.name): $count members; HR says $expected active employees" -ForegroundColor $colour
    if ($count -ne $expected) { Write-Host '  Different: dynamic processing may still be running, or the rule picks the wrong people. Validate it against a contractor (must fail).' -ForegroundColor Yellow }
} else { Write-Host "$($eg.name): $count members (no HR snapshot for $($AsOf.ToString('yyyy-MM-dd')) to compare)" }

# --- Resource groups ----------------------------------------------------------------
foreach ($p in $design.packages) {
    $existing = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups?`$filter=displayName eq '$($p.group)'&`$select=id").value | Select-Object -First 1
    if ($existing) { Write-Host "exists   $($p.group)"; continue }
    $new = Invoke-MgGraphRequest -Method POST -Uri 'v1.0/groups' -Body @{
        displayName = $p.group; mailEnabled = $false; securityEnabled = $true; mailNickname = $p.group.ToLower()
        description = "Resource group for access package '$($p.displayName)' ($($p.key)). Members only through approved, expiring package assignments. Do not add members directly." }
    Start-Sleep -Seconds 5
    $owner = Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($p.groupOwner)?`$select=id"
    Invoke-MgGraphRequest -Method POST -Uri "v1.0/groups/$($new.id)/owners/`$ref" -Body @{ '@odata.id' = "https://graph.microsoft.com/v1.0/users/$($owner.id)" }
    Write-Host "created  $($p.group) (owner $($p.groupOwner))" -ForegroundColor Green
}
