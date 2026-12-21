#Requires -Version 7.2
#Requires -Modules Az.Accounts, Az.Resources
<#
.SYNOPSIS
    Part B: the non-privileged Azure access model. Creates the dev resource group, the
    DanotechInc App Deployer custom role, and the group → role assignments in the design.
    Plain Azure RBAC: needs no Entra licence, so it runs after 22 December too.

.DESCRIPTION
    - Every assignment is to an HR-driven group (Phase 05) or an access package group
      (Phase 12), so joiners, movers and leavers change Azure access with no Azure change.
    - Production is Reader for those who support it; only platform engineers deploy, and
      only through the custom role, which can't read app settings (where secrets live).
    - Reports assignments that aren't in the design: users assigned directly, and the
      Phase 01 standing Owner if it's still there. -RemoveStanding removes the latter.

    Run as an Owner of the subscription: adm.babatunde.bakare with Owner activated (before
    22 Dec) or with the time-bound active Owner from runbook RB-04 (after).
.EXAMPLE
    ./03-Set-AzureRbac.ps1 -SubscriptionId <id>
#>
param([Parameter(Mandatory)] [string] $SubscriptionId, [switch] $RemoveStanding)
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$design = Get-Content (Join-Path $phase 'config\azure-rbac-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $PSScriptRoot '_Azure.ps1')
Connect-DanotechAzure -SubscriptionId $SubscriptionId
$sub = "/subscriptions/$SubscriptionId"

# 1. Resource groups
foreach ($rg in $design.resourceGroups) {
    if (Get-AzResourceGroup -Name $rg.name -ErrorAction SilentlyContinue) { Write-Host "exists   $($rg.name)"; continue }
    if (-not $rg.create) { Write-Host "MISSING  $($rg.name) (expected from Phase $($rg.phase))" -ForegroundColor Red; continue }
    New-AzResourceGroup -Name $rg.name -Location $design.location -Tag @{ owner = 'Cloud'; phase = $rg.phase; costCenter = 'CC5000'; environment = $rg.environment } | Out-Null
    Write-Host "created  $($rg.name)" -ForegroundColor Green
}

# 2. Custom role
foreach ($cr in $design.customRoles) {
    $json = (Get-Content (Join-Path $phase $cr.file) -Raw -Encoding utf8) -replace '\{sub\}', $SubscriptionId
    $def = $json | ConvertFrom-Json
    $existing = Get-AzRoleDefinition -Name $def.Name -Scope $sub -ErrorAction SilentlyContinue
    $tmp = New-TemporaryFile
    if ($existing) { $def | Add-Member -NotePropertyName Id -NotePropertyValue $existing.Id -Force }
    $def | ConvertTo-Json -Depth 10 | Set-Content $tmp -Encoding utf8
    if ($existing) { Set-AzRoleDefinition -InputFile $tmp | Out-Null; Write-Host "updated  role '$($def.Name)'" }
    else { New-AzRoleDefinition -InputFile $tmp | Out-Null; Write-Host "created  role '$($def.Name)'" -ForegroundColor Green; Start-Sleep -Seconds 20 }
    Remove-Item $tmp
}

# 3. Group assignments
$wanted = @()
foreach ($a in $design.assignments) {
    $scope = Resolve-DanotechScope $a.scope $SubscriptionId
    foreach ($gName in $a.groups) {
        $gid = Get-DanotechGroupId $gName
        $wanted += "$gid|$($a.role)|$scope"
        if (Get-AzRoleAssignment -ObjectId $gid -RoleDefinitionName $a.role -Scope $scope -ErrorAction SilentlyContinue | Where-Object Scope -eq $scope) {
            Write-Host "exists   $gName → $($a.role) @ $(($scope -split '/')[-1])"; continue }
        New-AzRoleAssignment -ObjectId $gid -RoleDefinitionName $a.role -Scope $scope -ObjectType Group | Out-Null
        Write-Host "assigned $gName → $($a.role) @ $(($scope -split '/')[-1]) ($($a.entitlement))" -ForegroundColor Green
    }
}

# 4. What isn't in the design
Write-Host "`nAssignments not in the design:" -ForegroundColor Cyan
$scopes = @($sub) + ($design.resourceGroups | ForEach-Object { "$sub/resourceGroups/$($_.name)" })
$found = $false
foreach ($s in $scopes) {
    foreach ($ra in Get-AzRoleAssignment -Scope $s -ErrorAction SilentlyContinue | Where-Object { $_.Scope -eq $s }) {
        if ($wanted -contains "$($ra.ObjectId)|$($ra.RoleDefinitionName)|$s") { continue }
        $standing = $design.standingToRemove | Where-Object { $_.principal -eq $ra.SignInName -and $_.role -eq $ra.RoleDefinitionName -and (Resolve-DanotechScope $_.scope $SubscriptionId) -eq $s }
        $found = $true
        if ($standing -and $RemoveStanding) {
            Remove-AzRoleAssignment -ObjectId $ra.ObjectId -RoleDefinitionName $ra.RoleDefinitionName -Scope $s | Out-Null
            Write-Host "  REMOVED  $($ra.SignInName) $($ra.RoleDefinitionName) @ $s" -ForegroundColor Green
        } else {
            $why = if ($standing) { 'standing assignment to remove (-RemoveStanding)' }
                   elseif ($ra.ObjectType -eq 'User') { 'direct user assignment' }
                   elseif ($ra.ObjectType -eq 'ServicePrincipal') { 'workload identity (Phase 10 reviews it)' }
                   else { 'not in design' }
            Write-Host ("  {0,-45} {1,-28} {2,-12} {3}" -f ($ra.SignInName ?? $ra.DisplayName), $ra.RoleDefinitionName, ($s -split '/')[-1], $why) -ForegroundColor Yellow
        }
    }
}
if (-not $found) { Write-Host '  none' -ForegroundColor Green }
Write-Host "`nPIM eligibility (Owner, Log Analytics Contributor) isn't listed above: it's eligible, not assigned. Check it with 02." -ForegroundColor DarkGray
