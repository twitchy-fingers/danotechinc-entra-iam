#Requires -Version 7.2
#Requires -Modules Az.Accounts, Az.Resources, Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Phase 09 control test and evidence. Read-only. Exit code 1 on any finding.

.DESCRIPTION
      AZ-01  No standing privileged role (Owner, User Access Administrator, RBAC Administrator,
             Contributor, Log Analytics Contributor) outside the design: only PIM activations,
             which end by themselves
      AZ-02  No direct user assignments: access comes from groups
      AZ-03  Every designed group assignment exists
      AZ-04  Privileged roles are eligible (not active) for their PIM group, with approval
      AZ-05  SOD-04: nobody who can be Global Administrator or Privileged Role Administrator
             can also be Owner of the subscription or Log Analytics Contributor
      AZ-06  The custom deployer role can't read or change app settings, delete, or grant access
      AZ-07  The Phase 01 standing Owner is gone

    Evidence: role assignments, eligibility, activation requests, the custom role (JSON).
.EXAMPLE
    ./04-Test-AzureAccess.ps1 -SubscriptionId <id>
#>
param([Parameter(Mandatory)] [string] $SubscriptionId)
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo   = Resolve-Path (Join-Path $phase '..')
$design = Get-Content (Join-Path $phase 'config\azure-rbac-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $PSScriptRoot '_Azure.ps1')
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-DanotechAzure -SubscriptionId $SubscriptionId
Connect-Danotech -Scopes 'RoleManagement.Read.Directory', 'GroupMember.Read.All', 'User.Read.All'

$sub = "/subscriptions/$SubscriptionId"
$f = [System.Collections.Generic.List[object]]::new()
function Add($id, $msg) { $f.Add([pscustomobject]@{ Check = $id; Finding = $msg }) }
$stamp = Get-Date -Format 'yyyyMMdd'
$scopes = @($sub) + ($design.resourceGroups | ForEach-Object { "$sub/resourceGroups/$($_.name)" })

# Design lookups
$designPairs = @{}
foreach ($a in $design.assignments) { foreach ($g in $a.groups) { $designPairs["$(Get-DanotechGroupId $g)|$($a.role)|$(Resolve-DanotechScope $a.scope $SubscriptionId)"] = $a.entitlement } }

# Assignments and schedules at each scope
$rows = foreach ($s in $scopes) {
    $sched = @(Invoke-Arm -Path "$s/providers/Microsoft.Authorization/roleAssignmentSchedules?api-version=$script:PimApi&`$filter=atScope()").value
    foreach ($ra in Get-AzRoleAssignment -Scope $s -ErrorAction SilentlyContinue | Where-Object Scope -eq $s) {
        $sc = $sched | Where-Object { $_.properties.principalId -eq $ra.ObjectId -and $_.properties.roleDefinitionId -like "*$($ra.RoleDefinitionId)" -and $_.properties.scope -eq $s } | Select-Object -First 1
        [pscustomobject]@{
            Scope = ($s -split '/')[-1]; ScopeFull = $s; Principal = ($ra.SignInName ?? $ra.DisplayName); PrincipalId = $ra.ObjectId; Type = $ra.ObjectType
            Role = $ra.RoleDefinitionName; How = ($sc.properties.assignmentType ?? 'Assigned'); Ends = $sc.properties.endDateTime
            InDesign = $designPairs.ContainsKey("$($ra.ObjectId)|$($ra.RoleDefinitionName)|$s")
        }
    }
}
$rows | Export-Csv (Join-Path $phase "evidence\$stamp-azure-role-assignments.csv") -NoTypeInformation -Encoding utf8

$exceptionIds = @{}
foreach ($x in $design.timeBoundExceptions) {
    if ((Get-Date) -le [datetime]$x.until) { $exceptionIds["$(Get-DanotechGroupId $x.group)|$($x.role)|$(Resolve-DanotechScope $x.scope $SubscriptionId)"] = [datetime]$x.until }
}
foreach ($r in $rows) {
    $activated = $r.How -eq 'Activated'
    $key = "$($r.PrincipalId)|$($r.Role)|$($r.ScopeFull)"
    if ($exceptionIds.ContainsKey($key)) {
        if (-not $r.Ends -or [datetime]$r.Ends -gt $exceptionIds[$key]) { Add 'AZ-01' "$($r.Principal) $($r.Role): RB-04 exception must end by $($exceptionIds[$key].ToString('yyyy-MM-dd')) (ends: $($r.Ends ?? 'never'))" }
        continue
    }
    if ($r.Role -in $design.privilegedRoles -and -not $r.InDesign -and -not $activated) {
        Add 'AZ-01' "$($r.Principal) holds $($r.Role) at $($r.Scope) permanently ($($r.Type))" }
    if ($r.Type -eq 'User' -and -not $activated) { Add 'AZ-02' "$($r.Principal) is assigned $($r.Role) at $($r.Scope) directly" }
}
foreach ($k in $designPairs.Keys) {
    $gid, $role, $scope = $k -split '\|'
    if (-not ($rows | Where-Object { $_.PrincipalId -eq $gid -and $_.Role -eq $role -and $_.ScopeFull -eq $scope })) {
        Add 'AZ-03' "$($designPairs[$k]): group $gid isn't assigned $role at $(($scope -split '/')[-1])" }
}

# AZ-04 eligibility
$eligRows = foreach ($e in $design.eligible) {
    $scope = Resolve-DanotechScope $e.scope $SubscriptionId
    $roleId = Get-RoleDefinitionId $e.role $scope
    $gid = Get-DanotechGroupId $e.group
    $flt = [uri]::EscapeDataString("principalId eq '$gid'")
    $el = @(Invoke-Arm -Path "$scope/providers/Microsoft.Authorization/roleEligibilitySchedules?api-version=$script:PimApi&`$filter=$flt").value | Where-Object { $_.properties.roleDefinitionId -eq $roleId }
    if (-not $el) { Add 'AZ-04' "$($e.group) isn't eligible for $($e.role)" }
    $rules = Get-PimPolicy $scope $roleId
    $appr = ($rules | Where-Object id -eq 'Approval_EndUser_Assignment').setting.isApprovalRequired
    if ($e.settings.approval -and -not $appr) { Add 'AZ-04' "$($e.role) activation doesn't require approval" }
    [pscustomobject]@{ Role = $e.role; Group = $e.group; Scope = ($scope -split '/')[-1]; Eligible = [bool]$el
        Until = $el[0].properties.endDateTime; MaxActivation = ($rules | Where-Object id -eq 'Expiration_EndUser_Assignment').maximumDuration; Approval = $appr }
}
$eligRows | Export-Csv (Join-Path $phase "evidence\$stamp-azure-pim-eligibility.csv") -NoTypeInformation -Encoding utf8

# Activation history (the proof that just-in-time is used)
$req = foreach ($s in $scopes) {
    foreach ($q in @(Invoke-Arm -Path "$s/providers/Microsoft.Authorization/roleAssignmentScheduleRequests?api-version=$script:PimApi&`$filter=atScope()").value | Where-Object { $_.properties.requestType -eq 'SelfActivate' }) {
        [pscustomobject]@{ Created = $q.properties.createdOn; Principal = $q.properties.expandedProperties.principal.email ?? $q.properties.principalId
            Role = $q.properties.expandedProperties.roleDefinition.displayName; Scope = ($q.properties.scope -split '/')[-1]
            Status = $q.properties.status; Duration = $q.properties.scheduleInfo.expiration.duration; Justification = $q.properties.justification
            Ticket = $q.properties.ticketInfo.ticketNumber; ApprovalId = $q.properties.approvalId }
    }
}
$req | Sort-Object Created -Unique | Export-Csv (Join-Path $phase "evidence\$stamp-azure-pim-activations.csv") -NoTypeInformation -Encoding utf8

# AZ-05 SOD-04
$t0Ids = @{}
foreach ($roleName in $design.sod04TenantRoles) {
    $rid = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/roleManagement/directory/roleDefinitions?`$filter=displayName eq '$roleName'&`$select=id").value[0].id
    foreach ($kind in 'roleEligibilitySchedules', 'roleAssignments') {
        foreach ($x in (Invoke-MgGraphRequest -Method GET -Uri "v1.0/roleManagement/directory/$($kind)?`$filter=roleDefinitionId eq '$rid'").value) { $t0Ids[$x.principalId] = $roleName }
    }
}
$azPriv = @{}
foreach ($e in $design.eligible) {
    $gid = Get-DanotechGroupId $e.group
    foreach ($m in (Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups/$gid/transitiveMembers?`$select=id,userPrincipalName").value) { $azPriv[$m.id] = "$($e.role) (eligible, $($e.group))" }
}
foreach ($r in $rows | Where-Object { $_.Role -in 'Owner', 'Log Analytics Contributor' -and $_.Type -eq 'User' }) { $azPriv[$r.PrincipalId] = "$($r.Role) ($($r.How))" }
foreach ($id in $azPriv.Keys) {
    if ($t0Ids.ContainsKey($id)) {
        $upn = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($id)?`$select=userPrincipalName").userPrincipalName
        Add 'AZ-05' "SOD-04: $upn can be $($t0Ids[$id]) and $($azPriv[$id])" }
}

# AZ-06 custom role
foreach ($cr in $design.customRoles) {
    $name = ((Get-Content (Join-Path $phase $cr.file) -Raw) | ConvertFrom-Json).Name
    $d = Get-AzRoleDefinition -Name $name -Scope $sub -ErrorAction SilentlyContinue
    if (-not $d) { Add 'AZ-06' "Custom role '$name' doesn't exist"; continue }
    $d | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $phase "evidence\$stamp-azure-custom-role.json") -Encoding utf8
    foreach ($act in $d.Actions) {
        if (($act -eq '*') -or (($act -match '(?i)/config/(list|write)|/delete$|^Microsoft\.Authorization/|/\*$') -and ($act -notmatch '(?i)sites/deployments/\*'))) {
            Add 'AZ-06' "'$name' allows $act" }
    }
}

# AZ-07 standing Owner from Phase 01
foreach ($s in $design.standingToRemove) {
    if ($rows | Where-Object { $_.Principal -eq $s.principal -and $_.Role -eq $s.role -and $_.How -ne 'Activated' -and $_.ScopeFull -eq (Resolve-DanotechScope $s.scope $SubscriptionId) }) {
        Add 'AZ-07' "$($s.principal) still holds standing $($s.role)" }
}

$f | Export-Csv (Join-Path $phase "evidence\$stamp-azure-access-test.csv") -NoTypeInformation -Encoding utf8
Write-Host "$(@($rows).Count) assignments, $(@($eligRows).Count) eligibilities, $(@($req).Count) activations exported to evidence\" -ForegroundColor Cyan
if ($f.Count) { $f | Format-Table -AutoSize -Wrap; exit 1 }
Write-Host 'PASS: Azure access is group-based, privileged roles are just-in-time with approval, SOD-04 holds.' -ForegroundColor Green
