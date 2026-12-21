#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Creates the two role-assignable groups that hold privileged Azure eligibility:
    GRP-ROLE-PIM-AZ-OWNER and GRP-ROLE-PIM-LOG-ADMIN.

.DESCRIPTION
    Why groups: the Phase 03 role model gives every privileged role a group (PR-AZ-OWNER,
    PR-LOG-ADMIN), so the Azure eligibility in PIM is granted to the group, and access
    reviews (Phase 13) can review the group's members.

    Why role-assignable: a normal security group can be changed by Groups Administrators,
    User Administrators and the group's owners. A role-assignable group can only be changed
    by Privileged Role Administrators (or Global Administrators). Whoever controls membership
    of the Owner group controls the subscription, so it gets the same protection as Global
    Administrator.

    The CISO (Oliver Hughes) is recorded as the business owner in the description only, not
    as a group owner: group owners could add members.

    Run as adm.adaeze.nwosu with Privileged Role Administrator activated.
.EXAMPLE
    ./01-New-AzurePimGroups.ps1
#>
param()
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo   = Resolve-Path (Join-Path $phase '..')
$design = Get-Content (Join-Path $phase 'config\azure-rbac-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'Group.ReadWrite.All', 'RoleManagement.ReadWrite.Directory', 'User.Read.All'

foreach ($g in $design.pimGroups) {
    $existing = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups?`$filter=displayName eq '$($g.name)'&`$select=id,isAssignableToRole").value | Select-Object -First 1
    if ($existing) {
        $id = $existing.id
        $note = if ($existing.isAssignableToRole) { '' } else { ' (NOT role-assignable: delete and rerun to recreate it protected)' }
        Write-Host "exists   $($g.name)$note" -ForegroundColor ($note ? 'Yellow' : 'Gray')
    } else {
        $new = Invoke-MgGraphRequest -Method POST -Uri 'v1.0/groups' -Body @{
            displayName = $g.name; mailEnabled = $false; securityEnabled = $true; mailNickname = $g.name.ToLower()
            isAssignableToRole = $true
            description = "$($g.description) Business owner: $($g.owner). Model role $($g.modelRole)." }
        $id = $new.id
        Write-Host "created  $($g.name) (role-assignable)" -ForegroundColor Green
        Start-Sleep -Seconds 5
    }
    $current = @((Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups/$id/members?`$select=userPrincipalName").value.userPrincipalName)
    foreach ($m in $g.members) {
        if ($current -contains $m) { Write-Host "           member $m" ; continue }
        $uid = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($m)?`$select=id").id
        Invoke-MgGraphRequest -Method POST -Uri "v1.0/groups/$id/members/`$ref" -Body @{ '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$uid" }
        Write-Host "           added $m" -ForegroundColor Green
    }
    foreach ($extra in $current | Where-Object { $_ -and $g.members -notcontains $_ }) {
        Write-Host "           UNEXPECTED member ${extra}: not in the design" -ForegroundColor Red
    }
}
Write-Host "`nObject IDs (for the portal's eligibility step):" -ForegroundColor Cyan
foreach ($g in $design.pimGroups) {
    $o = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups?`$filter=displayName eq '$($g.name)'&`$select=id").value[0]
    Write-Host "  $($g.name)  $($o.id)"
}
