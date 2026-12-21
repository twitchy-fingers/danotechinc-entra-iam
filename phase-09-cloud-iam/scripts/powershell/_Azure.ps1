<#
.SYNOPSIS
    Shared helpers for the Phase 09 and 10 Azure scripts. Dot-source it; don't run it.

.DESCRIPTION
    Uses Az.Accounts and Az.Resources (installed in Phase 01 by 00-Install-Tooling.ps1).
    PIM for Azure resources is called through the Azure Resource Manager REST API with
    Invoke-AzRestMethod, because its REST shapes are documented and stable, and the
    equivalent cmdlets differ between Az versions.

    Sign-in is interactive in a browser (Connect-AzAccount). Don't use -UseDeviceAuthentication:
    CA004 (Phase 07) blocks the device code flow, on purpose.
#>

$script:DanotechTenant = 'danotechinc.onmicrosoft.com'
$script:PimApi = '2020-10-01'

function Connect-DanotechAzure {
    param([Parameter(Mandatory)] [string] $SubscriptionId)
    $ctx = Get-AzContext
    if (-not $ctx -or $ctx.Subscription.Id -ne $SubscriptionId) {
        Connect-AzAccount -Tenant $script:DanotechTenant -Subscription $SubscriptionId | Out-Null
        $ctx = Get-AzContext
    }
    Write-Host ("Azure: {0} on subscription {1} ({2})" -f $ctx.Account.Id, $ctx.Subscription.Name, $ctx.Subscription.Id) -ForegroundColor Green
}

function Resolve-DanotechScope([string] $Scope, [string] $SubscriptionId) { $Scope -replace '\{sub\}', $SubscriptionId }

function Invoke-Arm {
    param([string] $Method = 'GET', [Parameter(Mandatory)] [string] $Path, $Body)
    $req = @{ Method = $Method; Path = $Path }
    if ($Body) { $req.Payload = ($Body | ConvertTo-Json -Depth 20) }
    $r = Invoke-AzRestMethod @req
    if ($r.StatusCode -ge 400) {
        $msg = try { ($r.Content | ConvertFrom-Json).error.message } catch { $r.Content }
        throw "ARM $Method $Path -> $($r.StatusCode): $msg"
    }
    if ($r.Content) { $r.Content | ConvertFrom-Json -Depth 30 }
}

function Get-ArmAll([string] $Path) {
    $all = @(); $next = $Path
    while ($next) {
        $page = Invoke-Arm -Path $next
        $all += $page.value
        $next = if ($page.nextLink) { ([uri]$page.nextLink).PathAndQuery } else { $null }
    }
    $all
}

function Get-RoleDefinitionId([string] $RoleName, [string] $Scope) {
    $d = Get-AzRoleDefinition -Name $RoleName -Scope $Scope -ErrorAction SilentlyContinue
    if (-not $d) { throw "Role '$RoleName' not found at $Scope" }
    $sub = ($Scope -split '/')[2]
    "/subscriptions/$sub/providers/Microsoft.Authorization/roleDefinitions/$($d.Id)"
}

function Get-DanotechGroupId([string] $Name) {
    $g = Get-AzADGroup -DisplayName $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $g) { throw "Group '$Name' not found in Entra ID" }
    $g.Id
}

# The effective PIM settings (role management policy) for a role at a scope.
function Get-PimPolicy([string] $Scope, [string] $RoleDefinitionId) {
    $f = [uri]::EscapeDataString("roleDefinitionId eq '$RoleDefinitionId'")
    $a = (Invoke-Arm -Path "$Scope/providers/Microsoft.Authorization/roleManagementPolicyAssignments?api-version=$script:PimApi&`$filter=$f").value | Select-Object -First 1
    if (-not $a) { return $null }
    $a.properties.effectiveRules
}
