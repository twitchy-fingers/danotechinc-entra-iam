#Requires -Version 7.2
#Requires -Modules Az.Accounts, Az.Resources
<#
.SYNOPSIS
    Part A (before 22 Dec): makes GRP-ROLE-PIM-LOG-ADMIN eligible for Log Analytics Contributor
    on the identity log workspace, and checks every privileged Azure eligibility and its PIM
    settings against config/azure-rbac-design.json, including the Owner one you built by hand.

.DESCRIPTION
    PIM for Azure resources needs Entra ID P2. Built while the licence lasts; after 22 Dec the
    eligibility can't be activated (runbook RB-04 covers what happens then).

    Checked for each eligible role (design "eligible"):
      - the group holds an eligible assignment at the right scope (not an active one)
      - activation is limited to maxActivation
      - approval is required, by the designed approvers
      - justification (and ticket, where required) is required at activation
      - authentication context (c1 for Owner) is required at activation, where designed
      - eligibility itself expires (no permanent eligibility)

    Role settings are configured in the portal (walkthrough Steps 3 and 5). This script
    reports differences; it doesn't change settings.

    Run as adm.daniel.opara (still Owner on the subscription at this point).
.EXAMPLE
    ./02-Set-AzurePimEligibility.ps1 -SubscriptionId 00000000-0000-0000-0000-000000000000
#>
param([Parameter(Mandatory)] [string] $SubscriptionId)
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$design = Get-Content (Join-Path $phase 'config\azure-rbac-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $PSScriptRoot '_Azure.ps1')
Connect-DanotechAzure -SubscriptionId $SubscriptionId

$problems = 0
foreach ($e in $design.eligible) {
    $scope   = Resolve-DanotechScope $e.scope $SubscriptionId
    $roleId  = Get-RoleDefinitionId $e.role $scope
    $groupId = Get-DanotechGroupId $e.group
    Write-Host "`n$($e.key): $($e.role) for $($e.group) at $scope" -ForegroundColor Cyan

    # Eligibility
    $f = [uri]::EscapeDataString("principalId eq '$groupId'")
    $elig = @(Invoke-Arm -Path "$scope/providers/Microsoft.Authorization/roleEligibilitySchedules?api-version=$script:PimApi&`$filter=$f").value |
        Where-Object { $_.properties.roleDefinitionId -eq $roleId -and $_.properties.scope -eq $scope }
    if ($elig) {
        $end = $elig[0].properties.endDateTime
        Write-Host "  eligible     yes, until $(if ($end) { ([datetime]$end).ToString('yyyy-MM-dd') } else { 'NEVER (permanent eligibility)' })"
        if (-not $end) { $problems++ }
    } elseif ($e.builtIn -eq 'portal') {
        Write-Host '  eligible     MISSING: build it in the portal (walkthrough Step 4)' -ForegroundColor Red; $problems++
    } else {
        $body = @{ properties = @{
            principalId = $groupId; roleDefinitionId = $roleId; requestType = 'AdminAssign'
            justification = "Phase 09 design: $($e.key) for $($e.group)"
            scheduleInfo = @{ startDateTime = (Get-Date).ToUniversalTime().ToString('o')
                              expiration = @{ type = 'AfterDuration'; duration = $e.settings.eligibilityMax } } } }
        Invoke-Arm -Method PUT -Path "$scope/providers/Microsoft.Authorization/roleEligibilityScheduleRequests/$([guid]::NewGuid())?api-version=$script:PimApi" -Body $body | Out-Null
        Write-Host "  eligible     CREATED for $($e.settings.eligibilityMax)" -ForegroundColor Green
    }

    # Active (standing) assignments of the same role to the same group would defeat PIM
    $active = @(Invoke-Arm -Path "$scope/providers/Microsoft.Authorization/roleAssignmentSchedules?api-version=$script:PimApi&`$filter=$f").value |
        Where-Object { $_.properties.roleDefinitionId -eq $roleId -and $_.properties.assignmentType -eq 'Assigned' }
    if ($active) { Write-Host '  standing     ACTIVE assignment to the group exists: remove it, eligibility only' -ForegroundColor Red; $problems++ }

    # Settings
    $rules = Get-PimPolicy $scope $roleId
    if (-not $rules) { Write-Host '  settings     not readable' -ForegroundColor Yellow; $problems++; continue }
    $byId = @{}; foreach ($r in $rules) { $byId[$r.id] = $r }
    $diff = @()
    $max = $byId['Expiration_EndUser_Assignment'].maximumDuration
    if ([System.Xml.XmlConvert]::ToTimeSpan($max) -gt [System.Xml.XmlConvert]::ToTimeSpan($e.settings.maxActivation)) { $diff += "activation up to $max, design $($e.settings.maxActivation)" }
    $appr = $byId['Approval_EndUser_Assignment'].setting
    if ([bool]$appr.isApprovalRequired -ne [bool]$e.settings.approval) { $diff += "approval required: $($appr.isApprovalRequired)" }
    if ($e.settings.approval) {
        $approvers = @($appr.approvalStages | ForEach-Object { $_.primaryApprovers })
        foreach ($a in $e.settings.approvers) {
            $uid = (Get-AzADUser -UserPrincipalName $a).Id
            if ($approvers.id -notcontains $uid) { $diff += "approver $a missing (has: $(($approvers.description) -join ', '))" }
        }
    }
    $en = @($byId['Enablement_EndUser_Assignment'].enabledRules)
    if ($e.settings.requireJustification -and $en -notcontains 'Justification') { $diff += 'justification not required' }
    if ($e.settings.requireTicket -and $en -notcontains 'Ticketing') { $diff += 'ticket information not required' }
    if ($e.settings.authenticationContext) {
        $ac = $byId['AuthenticationContext_EndUser_Assignment']
        if (-not $ac.isEnabled -or $ac.claimValue -ne $e.settings.authenticationContext) { $diff += "authentication context $($e.settings.authenticationContext) not required" }
    } elseif ($en -notcontains 'MultiFactorAuthentication') { $diff += 'MFA not required on activation' }
    if (-not $byId['Expiration_Admin_Eligibility'].isExpirationRequired) { $diff += 'permanent eligibility allowed' }

    if ($diff) { $diff | ForEach-Object { Write-Host "  settings     DIFFERS: $_" -ForegroundColor Yellow }; $problems += $diff.Count }
    else { Write-Host "  settings     match design (max $max, approval by $($e.settings.approvers -join ', '))" -ForegroundColor Green }
}
if ($problems) { Write-Host "`n$problems difference(s). Fix in PIM → Azure resources → (scope) → Settings, then rerun." -ForegroundColor Yellow; exit 1 }
Write-Host "`nPrivileged Azure access is eligible-only and matches the design." -ForegroundColor Green
