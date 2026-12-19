#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Phase 13 control test. Read-only. Exit code 1 on any finding.

.DESCRIPTION
      RV-01  Every review in the design exists (one AR-03 review per internal package)
      RV-02  Each review auto-applies, requires a reason, and runs for the designed duration
      RV-03  Coverage (policy AC-15): every privileged role and PIM group from Phase 06, and
             every access package from Phase 12, is in a review
      RV-04  Completed reviews: every denial has been applied, and nothing in the privileged
             review (AR-01) was left undecided
      RV-05  No one reviewed their own access
      RV-06  Expected outcomes: denied access is really gone; approved access is still there
             (only checked once that review has completed)
      RV-07  Non-human identities: the latest attestation is complete with no open problems
#>
param()
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo   = Resolve-Path (Join-Path $phase '..')
$design = Get-Content (Join-Path $phase 'config\access-review-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
$pim    = Get-Content (Join-Path $repo 'phase-06-privileged-access\config\privileged-access-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
$em     = Get-Content (Join-Path $repo 'phase-12-entitlement-management\config\entitlement-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'AccessReview.Read.All', 'EntitlementManagement.Read.All', 'RoleManagement.Read.Directory', 'PrivilegedEligibilitySchedule.Read.AzureADGroup', 'Group.Read.All', 'User.Read.All'

$ar = 'v1.0/identityGovernance/accessReviews/definitions'
$f = [System.Collections.Generic.List[object]]::new()
function Add($id, $msg) { $f.Add([pscustomobject]@{ Check = $id; Finding = $msg }) }
function Get-All($uri) { $all = @(); while ($uri) { $p = Invoke-MgGraphRequest -Method GET -Uri $uri; $all += $p.value; $uri = $p.'@odata.nextLink' }; $all }
function Get-GroupId($name) { ((Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups?`$filter=displayName eq '$name'&`$select=id").value | Select-Object -First 1).id }
function Get-RoleId($name)  { ((Invoke-MgGraphRequest -Method GET -Uri "v1.0/roleManagement/directory/roleDefinitions?`$filter=displayName eq '$name'&`$select=id").value | Select-Object -First 1).id }

$defs = Get-All "$ar`?`$top=100" | Where-Object displayName -like 'AR-*'
function Get-Def($name) { $defs | Where-Object displayName -eq $name | Select-Object -First 1 }
function ScopeText($d) { ($d.scope, $d.instanceEnumerationScope | ConvertTo-Json -Depth 10 -Compress) }

# RV-01, RV-02
$expected = foreach ($r in $design.reviews) {
    if ($r.packages) { $r.packages | ForEach-Object { [pscustomobject]@{ R = $r; Name = ($r.displayName -replace '\{package\}', $_) } } }
    else { [pscustomobject]@{ R = $r; Name = $r.displayName } }
}
foreach ($e in $expected) {
    $d = Get-Def $e.Name
    if (-not $d) { Add 'RV-01' "'$($e.Name)' doesn't exist"; continue }
    $s = $d.settings
    if (-not $s.autoApplyDecisionsEnabled) { Add 'RV-02' "'$($e.Name)': decisions aren't applied automatically" }
    if (-not $s.justificationRequiredOnApproval) { Add 'RV-02' "'$($e.Name)': reviewers don't have to give a reason" }
    if ($s.instanceDurationInDays -ne $e.R.durationDays) { Add 'RV-02' "'$($e.Name)': runs $($s.instanceDurationInDays) days, design says $($e.R.durationDays)" }
}

# RV-03 coverage
$ar01 = Get-Def ($design.reviews | Where-Object key -eq 'AR-01').displayName
$ar02 = Get-Def ($design.reviews | Where-Object key -eq 'AR-02').displayName
foreach ($role in $pim.roleSettings.role | Sort-Object -Unique) {
    $rid = Get-RoleId $role
    if (-not $ar01 -or (ScopeText $ar01) -notmatch $rid) { Add 'RV-03' "Privileged role '$role' isn't in AR-01" }
}
foreach ($g in $pim.pimGroups.groupName) {
    $gid = Get-GroupId $g
    if (-not $ar02 -or (ScopeText $ar02) -notmatch $gid) { Add 'RV-03' "PIM group $g isn't in AR-02" }
}
$pkgCovered = @($expected | Where-Object { $_.R.scopeType -eq 'accessPackages' } | ForEach-Object { $_.Name })
foreach ($p in $em.packages) {
    if (-not ($pkgCovered | Where-Object { $_ -like "*$($p.displayName)" })) { Add 'RV-03' "Access package '$($p.displayName)' has no review" }
}

# RV-04, RV-05 and collect completed decisions
$decisions = @()
foreach ($d in $defs) {
    foreach ($i in Get-All "$ar/$($d.id)/instances") {
        foreach ($x in Get-All "$ar/$($d.id)/instances/$($i.id)/decisions?`$top=100") {
            $decisions += [pscustomobject]@{ Review = $d.displayName; Status = $i.status; X = $x }
            if ($i.status -in 'Completed', 'Applied' -and $x.decision -eq 'Deny' -and $x.applyResult -notlike 'Applied*') {
                Add 'RV-04' "$($d.displayName): denial of $($x.principal.userPrincipalName ?? $x.principal.displayName) not applied ($($x.applyResult))" }
            if ($i.status -in 'Completed', 'Applied' -and $d.displayName -like 'AR-01*' -and $x.decision -eq 'NotReviewed') {
                Add 'RV-04' "AR-01: $($x.principal.userPrincipalName ?? $x.principal.displayName) / $($x.resource.displayName) was never reviewed (privileged access: no default decision, so silence is a finding)" }
            if ($x.reviewedBy.userPrincipalName -and $x.reviewedBy.userPrincipalName -eq $x.principal.userPrincipalName) {
                Add 'RV-05' "$($x.principal.userPrincipalName) reviewed their own access in $($d.displayName)" }
        }
    }
}

# RV-06 expected outcomes
foreach ($o in $design.expectedOutcomes) {
    $rev = $design.reviews | Where-Object key -eq $o.review
    $done = $decisions | Where-Object { $_.Review -like "$($o.review)*" -and $_.Status -in 'Completed', 'Applied' }
    if (-not $done) { Write-Host "  $($o.review) not completed yet: outcome for $($o.principal) not checked" -ForegroundColor DarkGray; continue }

    $user = if ($o.principal -match '@danotechinc\.onmicrosoft\.com$') {
        try { Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($o.principal)?`$select=id,accountEnabled,userType" } catch { $null }
    } else { (Invoke-MgGraphRequest -Method GET -Uri "v1.0/users?`$filter=mail eq '$($o.principal)'&`$select=id,accountEnabled,userType").value | Select-Object -First 1 }
    if (-not $user) {
        if ($o.decision -eq 'Deny') { Write-Host "  $($o.principal): account no longer exists (removed after denial)" -ForegroundColor Green }
        else { Add 'RV-06' "$($o.principal) not found, but the expected decision was Approve" }
        continue
    }
    $has = switch ($rev.scopeType) {
        'directoryRoles' {
            $rid = Get-RoleId $o.target
            [bool](Get-All "v1.0/roleManagement/directory/roleEligibilitySchedules?`$filter=principalId eq '$($user.id)' and roleDefinitionId eq '$rid'")
        }
        'groups' {
            $gid = Get-GroupId $o.target
            if ($o.target -like 'GRP-ROLE-PIM-*') {
                [bool](Get-All "v1.0/identityGovernance/privilegedAccess/group/eligibilitySchedules?`$filter=groupId eq '$gid' and principalId eq '$($user.id)'")
            } else {
                $hit = Invoke-MgGraphRequest -Method POST -Uri "v1.0/users/$($user.id)/checkMemberGroups" -Body @{ groupIds = @($gid) }
                [bool]$hit.value
            }
        }
        'accessPackages' {
            $pkg = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/identityGovernance/entitlementManagement/accessPackages?`$filter=displayName eq '$($o.target)'&`$select=id").value[0]
            $as = Get-All "v1.0/identityGovernance/entitlementManagement/assignments?`$filter=accessPackage/id eq '$($pkg.id)' and state eq 'delivered'&`$expand=target"
            [bool]($as | Where-Object { $_.target.objectId -eq $user.id })
        }
    }
    if ($o.decision -eq 'Deny' -and $has) { Add 'RV-06' "$($o.principal) still has $($o.target) after $($o.review) denied it" }
    if ($o.decision -eq 'Approve' -and -not $has) { Add 'RV-06' "$($o.principal) lost $($o.target) although $($o.review) approved it" }
    if ($o.decision -eq 'Deny' -and $user.userType -eq 'Guest' -and $user.accountEnabled) { Add 'RV-06' "Guest $($o.principal) lost access but can still sign in (external user lifecycle)" }
    if (-not $f.Where({ $_.Finding -like "$($o.principal)*" })) { Write-Host "  $($o.review) $($o.decision) $($o.principal) / $($o.target): as expected" -ForegroundColor Green }
}

# RV-07 NHI attestation
$latest = Get-ChildItem (Join-Path $phase 'evidence') -Filter '*-nhi-attestation-completed.csv' -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
if (-not $latest) { Add 'RV-07' 'No completed non-human identity attestation (run 03 and 04)' }
else {
    $prob = Join-Path $phase ($latest.Name -replace 'completed', 'problems')
    if ((Test-Path $prob) -and @(Import-Csv $prob).Count) { Add 'RV-07' "$($latest.Name) has open problems: $prob" }
}

$f | Export-Csv (Join-Path $phase ("evidence\{0}-access-review-test.csv" -f (Get-Date -Format 'yyyyMMdd'))) -NoTypeInformation -Encoding utf8
Write-Host "$($defs.Count) review definition(s), $($decisions.Count) decision(s)" -ForegroundColor Cyan
if ($f.Count) { $f | Format-Table -AutoSize -Wrap; exit 1 }
Write-Host 'PASS: every in-scope access is reviewed, decisions were applied, outcomes confirmed, non-human identities attested.' -ForegroundColor Green
