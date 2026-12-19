#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Phase 12 control test. Read-only. Exit code 1 on any finding.

.DESCRIPTION
      EM-01  Every policy expires assignments, and never later than the design allows
      EM-02  Every policy requires approval to add access, and requestor justification
      EM-03  No policy lets "all users" or "all external users" request
      EM-04  Separation of duties: each package's incompatible groups are in place (SOD-02)
      EM-05  GRP-AP-* groups have no members except through a delivered package assignment
             (someone added directly has bypassed approval and expiry)
      EM-06  No contractor or intern holds an employee-only package (checked against the HR
             snapshot, the source of truth: policy AC-06)
      EM-07  Every guest either has an active package assignment or is blocked from signing in
      EM-08  External user lifecycle: block, then delete, when the last assignment ends
#>
param([datetime] $AsOf = (Get-Date).Date)
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo   = Resolve-Path (Join-Path $phase '..')
$design = Get-Content (Join-Path $phase 'config\entitlement-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'EntitlementManagement.Read.All', 'Group.Read.All', 'User.Read.All'
$em = 'v1.0/identityGovernance/entitlementManagement'

$f = [System.Collections.Generic.List[object]]::new()
function Add($id, $msg) { $f.Add([pscustomobject]@{ Check = $id; Finding = $msg }) }
function Get-All($uri) { $all = @(); while ($uri) { $p = Invoke-MgGraphRequest -Method GET -Uri $uri; $all += $p.value; $uri = $p.'@odata.nextLink' }; $all }
function Get-Seconds([string] $iso) { [System.Xml.XmlConvert]::ToTimeSpan($iso).TotalSeconds }

$assignments = Get-All "$em/assignments?`$expand=target,accessPackage&`$filter=state eq 'delivered'"
$hr = @{}
$snapshot = Join-Path $repo ("phase-04-jml-lifecycle\output\hr-snapshot-{0}.csv" -f $AsOf.ToString('yyyyMMdd'))
if (Test-Path $snapshot) { Import-Csv $snapshot -Encoding utf8 | ForEach-Object { $hr[$_.EmployeeId] = $_ } }
else { Write-Host "No HR snapshot for $($AsOf.ToString('yyyy-MM-dd')); EM-06 skipped." -ForegroundColor Yellow }

foreach ($p in $design.packages) {
    $pkg = (Invoke-MgGraphRequest -Method GET -Uri "$em/accessPackages?`$filter=displayName eq '$($p.displayName)'").value | Select-Object -First 1
    if (-not $pkg) { Add 'EM-01' "$($p.key) doesn't exist"; continue }
    $pols = (Invoke-MgGraphRequest -Method GET -Uri "$em/accessPackages/$($pkg.id)?`$expand=assignmentPolicies").assignmentPolicies
    foreach ($pol in $pols) {
        $e = $pol.expiration
        if ($e.type -eq 'noExpiration') { Add 'EM-01' "$($p.key) '$($pol.displayName)': assignments never expire" }
        elseif ($e.type -eq 'afterDuration' -and (Get-Seconds $e.duration) -gt (Get-Seconds $p.productionExpiry)) { Add 'EM-01' "$($p.key): expiry $($e.duration) exceeds the design maximum $($p.productionExpiry)" }
        if (-not $pol.requestApprovalSettings.isApprovalRequiredForAdd) { Add 'EM-02' "$($p.key) '$($pol.displayName)': no approval" }
        if (-not $pol.requestApprovalSettings.isRequestorJustificationRequired) { Add 'EM-02' "$($p.key) '$($pol.displayName)': no requestor justification" }
        if ($pol.allowedTargetScope -in 'allMemberUsers', 'allDirectoryUsers', 'allDirectoryServicePrincipals', 'allExternalUsers', 'allConfiguredConnectedOrganizationUsers') {
            Add 'EM-03' "$($p.key) '$($pol.displayName)': open to $($pol.allowedTargetScope)" }
    }
    $inc = @((Invoke-MgGraphRequest -Method GET -Uri "$em/accessPackages/$($pkg.id)/incompatibleGroups?`$select=displayName").value.displayName)
    foreach ($ig in $p.incompatibleGroups) { if ($inc -notcontains $ig) { Add 'EM-04' "$($p.key) isn't incompatible with $ig" } }

    # EM-05: group members vs delivered assignments
    $grp = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups?`$filter=displayName eq '$($p.group)'&`$select=id").value | Select-Object -First 1
    if ($grp) {
        $assigned = @($assignments | Where-Object { $_.accessPackage.id -eq $pkg.id } | ForEach-Object { $_.target.objectId })
        $members = Get-All "v1.0/groups/$($grp.id)/members?`$select=id,userPrincipalName&`$top=999"
        foreach ($m in $members) { if ($assigned -notcontains $m.id) { Add 'EM-05' "$($m.userPrincipalName) is in $($p.group) without a package assignment" } }
    }
    # EM-06: employee-only packages
    if ($p.requestors.type -eq 'groups' -and $hr.Count) {
        foreach ($a in $assignments | Where-Object { $_.accessPackage.id -eq $pkg.id }) {
            $u = Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($a.target.objectId)?`$select=employeeId,userPrincipalName"
            $h = $hr[$u.employeeId]
            if ($h -and $h.EmployeeType -ne 'Employee') { Add 'EM-06' "$($u.userPrincipalName) ($($h.EmployeeType)) holds employee-only $($p.key)" }
        }
    }
}

# EM-07 guests
$guests = Get-All "v1.0/users?`$filter=userType eq 'Guest'&`$select=id,userPrincipalName,accountEnabled&`$top=999"
$withAccess = @($assignments | ForEach-Object { $_.target.objectId })
foreach ($g in $guests) { if ($g.accountEnabled -and $withAccess -notcontains $g.id) { Add 'EM-07' "Guest $($g.userPrincipalName) is enabled with no access package assignment" } }

# EM-08 external user lifecycle
$s = Invoke-MgGraphRequest -Method GET -Uri "$em/settings"
if ($s.externalUserLifecycleAction -ne $design.externalUsers.lifecycleAction) { Add 'EM-08' "external user lifecycle is '$($s.externalUserLifecycleAction)', expected $($design.externalUsers.lifecycleAction)" }

$f | Export-Csv (Join-Path $phase ("evidence\{0}-entitlement-test.csv" -f (Get-Date -Format 'yyyyMMdd'))) -NoTypeInformation -Encoding utf8
Write-Host "$($assignments.Count) delivered assignment(s), $($guests.Count) guest(s)" -ForegroundColor Cyan
if ($f.Count) { $f | Format-Table -AutoSize -Wrap; exit 1 }
Write-Host 'PASS: every package expires and needs approval; SoD in place; no direct members; no orphan guests.' -ForegroundColor Green
