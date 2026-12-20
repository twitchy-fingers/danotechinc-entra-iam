#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Builds the remaining catalogs and access packages from config\entitlement-design.json, and
    checks the catalog and package you built in the portal.

.DESCRIPTION
    Built by hand first (walkthrough Steps 3-5): CAT-Finance, AP-EXP-AUDIT and the Kestrel
    connected organization. For everything else this script, per item:
      catalogs        create; assign catalog owner and access package managers (delegation)
      resources       add each package's GRP-AP-* group to its catalog
      packages        create; add the group's Member role; add incompatible groups (SoD)
      policies        create one assignment policy: who can request, approval stages,
                      justification, expiry, optional question
    For the portal-built package it COMPARES the live policy with the design and reports
    differences (requestor scope, stage count and approvers, expiry, justification).

    Catalog roles and role IDs are looked up by NAME at run time: no hard-coded GUIDs.
    Run as adm.kofi.owusu with Identity Governance Administrator activated (Phase 06).
#>
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$design = Get-Content (Join-Path $phase 'config\entitlement-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $phase '..\scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'EntitlementManagement.ReadWrite.All', 'Group.Read.All', 'User.Read.All'
$em = 'v1.0/identityGovernance/entitlementManagement'

function Get-One([string] $uri) { (Invoke-MgGraphRequest -Method GET -Uri $uri).value | Select-Object -First 1 }
$userCache = @{}
function Get-UserId([string] $upn) { if (-not $userCache[$upn]) { $userCache[$upn] = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($upn)?`$select=id").id }; $userCache[$upn] }
function Get-GroupId([string] $name) { (Get-One "v1.0/groups?`$filter=displayName eq '$name'&`$select=id").id }
function Get-ApproverSet([string] $who) {
    if ($who -eq 'manager') { return @{ '@odata.type' = '#microsoft.graph.requestorManager'; managerLevel = 1 } }
    @{ '@odata.type' = '#microsoft.graph.singleUser'; userId = (Get-UserId $who) }
}

# Catalog role definitions, by name
$catRoles = @{}
(Invoke-MgGraphRequest -Method GET -Uri 'v1.0/roleManagement/entitlementManagement/roleDefinitions').value | ForEach-Object { $catRoles[$_.displayName] = $_.id }

# --- Catalogs ------------------------------------------------------------------------
$catalogIds = @{}
foreach ($c in $design.catalogs) {
    $cat = Get-One "$em/catalogs?`$filter=displayName eq '$($c.name)'"
    if (-not $cat) {
        if ($c.builtIn -eq 'portal') { throw "$($c.name) not found. Build it in the portal first (walkthrough Step 4)." }
        $cat = Invoke-MgGraphRequest -Method POST -Uri "$em/catalogs" -Body @{
            displayName = $c.name; description = $c.description; isExternallyVisible = [bool]$c.externallyVisible; state = 'published' }
        Write-Host "created  catalog $($c.name)" -ForegroundColor Green
    } else {
        $note = if ([bool]$cat.isExternallyVisible -ne [bool]$c.externallyVisible) { " (DIFFERS: externally visible is $($cat.isExternallyVisible))" } else { '' }
        Write-Host "exists   catalog $($c.name)$note" -ForegroundColor ($note ? 'Red' : 'Gray')
    }
    $catalogIds[$c.name] = $cat.id
    $existingRoles = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/roleManagement/entitlementManagement/roleAssignments?`$filter=appScopeId eq '/AccessPackageCatalog/$($cat.id)'").value
    $wanted = @(@{ upn = $c.owner; role = 'Catalog owner' }) + @($c.packageManagers | ForEach-Object { @{ upn = $_; role = 'AccessPackages manager' } })
    foreach ($w in $wanted) {
        $uid = Get-UserId $w.upn; $rid = $catRoles[$w.role]
        if (-not $rid) { throw "Catalog role '$($w.role)' not found. Available: $($catRoles.Keys -join ', ')" }
        if ($existingRoles | Where-Object { $_.principalId -eq $uid -and $_.roleDefinitionId -eq $rid }) { continue }
        Invoke-MgGraphRequest -Method POST -Uri 'v1.0/roleManagement/entitlementManagement/roleAssignments' -Body @{
            principalId = $uid; roleDefinitionId = $rid; appScopeId = "/AccessPackageCatalog/$($cat.id)"; directoryScopeId = '/' } | Out-Null
        Write-Host "         $($w.role): $($w.upn)" -ForegroundColor Green
    }
}

# --- Packages ------------------------------------------------------------------------------
foreach ($p in $design.packages) {
    Write-Host "`n$($p.key)  $($p.displayName)" -ForegroundColor Cyan
    $catId = $catalogIds[$p.catalog]
    $groupId = Get-GroupId $p.group
    if (-not $groupId) { throw "$($p.group) not found. Run 01-New-AccessPackageGroups.ps1 first." }

    # Requestor scope
    if ($p.requestors.type -eq 'groups') {
        $scope = 'specificDirectoryUsers'
        $targets = @($p.requestors.groups | ForEach-Object { @{ '@odata.type' = '#microsoft.graph.groupMembers'; groupId = (Get-GroupId $_) } })
    } else {
        $co = Get-One "$em/connectedOrganizations?`$filter=displayName eq '$($p.requestors.connectedOrganization)'"
        if (-not $co) { throw "Connected organization '$($p.requestors.connectedOrganization)' not found (walkthrough Step 9)." }
        $scope = 'specificConnectedOrganizationUsers'
        $targets = @(@{ '@odata.type' = '#microsoft.graph.connectedOrganizationMembers'; connectedOrganizationId = $co.id })
    }
    $stages = @(foreach ($s in $p.approvalStages) {
        @{ durationBeforeAutomaticDenial = 'P2D'; isApproverJustificationRequired = $true; isEscalationEnabled = $false
           primaryApprovers = @(Get-ApproverSet $s.approver); fallbackPrimaryApprovers = @(Get-ApproverSet $s.fallback) }
    })

    $pkg = Get-One "$em/accessPackages?`$filter=displayName eq '$($p.displayName)'&`$expand=catalog"
    if ($pkg -and $p.builtIn -eq 'portal') {
        # ---- Verify the hand-built package against the design ----
        $pol = (Invoke-MgGraphRequest -Method GET -Uri "$em/accessPackages/$($pkg.id)?`$expand=assignmentPolicies").assignmentPolicies | Select-Object -First 1
        $diffs = @()
        if (-not $pol) { $diffs += 'no assignment policy' } else {
            if ($pol.allowedTargetScope -ne $scope) { $diffs += "requestors are '$($pol.allowedTargetScope)', expected $scope" }
            $tg = @($pol.specificAllowedTargets.groupId)
            foreach ($t in $targets) { if ($t.groupId -and $tg -notcontains $t.groupId) { $diffs += 'requestor group missing' } }
            if ($pol.expiration.type -ne 'afterDuration' -or $pol.expiration.duration -ne $p.expiry) { $diffs += "expiry is $($pol.expiration.type) $($pol.expiration.duration), expected $($p.expiry)" }
            $ls = @($pol.requestApprovalSettings.stages)
            if (-not $pol.requestApprovalSettings.isApprovalRequiredForAdd) { $diffs += 'approval not required' }
            if ($ls.Count -ne $stages.Count) { $diffs += "$($ls.Count) approval stage(s), expected $($stages.Count)" }
            for ($i = 0; $i -lt [math]::Min($ls.Count, $stages.Count); $i++) {
                $want = $stages[$i].primaryApprovers[0]; $have = $ls[$i].primaryApprovers[0]
                $ok = if ($want.'@odata.type' -eq '#microsoft.graph.requestorManager') { $have.'@odata.type' -eq '#microsoft.graph.requestorManager' } else { $have.userId -eq $want.userId }
                if (-not $ok) { $diffs += "stage $($i + 1) approver differs" }
                if (-not $ls[$i].isApproverJustificationRequired) { $diffs += "stage $($i + 1) doesn't require approver justification" }
            }
            if (-not $pol.requestApprovalSettings.isRequestorJustificationRequired) { $diffs += 'requestor justification not required' }
        }
        if ($diffs) { Write-Host '  built in the portal: DIFFERS' -ForegroundColor Red; $diffs | ForEach-Object { Write-Host "    - $_" -ForegroundColor Red } }
        else { Write-Host '  built in the portal: matches design' -ForegroundColor Green }
        continue
    }

    # ---- Resource in catalog ----
    $res = Get-One "$em/catalogs/$catId/resources?`$filter=originId eq '$groupId'"
    if (-not $res) {
        Invoke-MgGraphRequest -Method POST -Uri "$em/resourceRequests" -Body @{
            requestType = 'adminAdd'; resource = @{ originId = $groupId; originSystem = 'AadGroup' }; catalog = @{ id = $catId } } | Out-Null
        Start-Sleep -Seconds 5
        $res = Get-One "$em/catalogs/$catId/resources?`$filter=originId eq '$groupId'"
        Write-Host "  added $($p.group) to $($p.catalog)" -ForegroundColor Green
    }

    # ---- Package ----
    if (-not $pkg) {
        $pkg = Invoke-MgGraphRequest -Method POST -Uri "$em/accessPackages" -Body @{
            displayName = $p.displayName; description = $p.description; isHidden = $false; catalog = @{ id = $catId } }
        Write-Host '  created package' -ForegroundColor Green
        Invoke-MgGraphRequest -Method POST -Uri "$em/accessPackages/$($pkg.id)/resourceRoleScopes" -Body @{
            role  = @{ originId = "Member_$groupId"; displayName = 'Member'; originSystem = 'AadGroup'
                       resource = @{ id = $res.id; originId = $groupId; originSystem = 'AadGroup' } }
            scope = @{ originId = $groupId; originSystem = 'AadGroup'; isRootScope = $true } } | Out-Null
        Write-Host "  resource role: Member of $($p.group)" -ForegroundColor Green
    } else { Write-Host '  package exists' }

    # ---- Separation of duties ----
    $inc = @((Invoke-MgGraphRequest -Method GET -Uri "$em/accessPackages/$($pkg.id)/incompatibleGroups?`$select=id").value.id)
    foreach ($ig in $p.incompatibleGroups) {
        $igId = Get-GroupId $ig
        if ($inc -contains $igId) { continue }
        Invoke-MgGraphRequest -Method POST -Uri "$em/accessPackages/$($pkg.id)/incompatibleGroups/`$ref" -Body @{ '@odata.id' = "https://graph.microsoft.com/v1.0/groups/$igId" }
        Write-Host "  incompatible with members of $ig (SoD)" -ForegroundColor Green
    }

    # ---- Policy ----
    $existingPol = (Invoke-MgGraphRequest -Method GET -Uri "$em/accessPackages/$($pkg.id)?`$expand=assignmentPolicies").assignmentPolicies | Select-Object -First 1
    if ($existingPol) { Write-Host '  policy exists'; continue }
    $body = @{
        displayName = "$($p.key) requests"; description = "Requested by $($p.requestors.type); $($p.approvalStages.Count)-stage approval; expires after $($p.expiry) (production $($p.productionExpiry))."
        allowedTargetScope = $scope; specificAllowedTargets = $targets
        expiration = @{ type = 'afterDuration'; duration = $p.expiry }
        requestorSettings = @{ enableTargetsToSelfAddAccess = $true; enableTargetsToSelfUpdateAccess = $false; enableTargetsToSelfRemoveAccess = $true
                               allowCustomAssignmentSchedule = $false; enableOnBehalfRequestorsToAddAccess = $false
                               enableOnBehalfRequestorsToUpdateAccess = $false; enableOnBehalfRequestorsToRemoveAccess = $false; onBehalfRequestors = @() }
        requestApprovalSettings = @{ isApprovalRequiredForAdd = $true; isApprovalRequiredForUpdate = $false; isRequestorJustificationRequired = $true; stages = $stages }
        accessPackage = @{ id = $pkg.id }
    }
    if ($p.question) {
        $body.questions = @(@{ '@odata.type' = '#microsoft.graph.accessPackageTextInputQuestion'; sequence = 1; isRequired = $true
                               isAnswerEditable = $false; isSingleLineQuestion = $true; text = $p.question })
    }
    Invoke-MgGraphRequest -Method POST -Uri "$em/assignmentPolicies" -Body ($body | ConvertTo-Json -Depth 20) -ContentType 'application/json' | Out-Null
    Write-Host "  policy: $($p.approvalStages.Count) stage(s), expires $($p.expiry)" -ForegroundColor Green
}
Write-Host "`nMy Access link to share with requestors: https://myaccess.microsoft.com/@danotechinc.onmicrosoft.com" -ForegroundColor Cyan
