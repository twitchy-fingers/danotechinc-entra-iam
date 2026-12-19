#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Identity KPIs for the weekly security review: risk, authentication strength, privilege,
    guests, credentials and access reviews, against the targets in config/triage-design.json.

.DESCRIPTION
    Writes evidence\YYYYMMDD-identity-kpis.csv and appends to evidence\kpi-history.csv, so the
    trend builds up week by week. After Phase 14 the same KPIs move to a Log Analytics
    workbook (Part B); this script stays as the Graph-only fallback.

    Each KPI is GREEN (meets target), AMBER (within 10% / 1 item), RED, or INFO (no target).
    Self-remediation is approximate: it counts detections in the window whose state is
    "remediated" (the user passed MFA or changed the password under CA200/CA201).
.EXAMPLE
    ./03-Get-IdentityKpis.ps1
#>
param([int] $Days = 30)
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo   = Resolve-Path (Join-Path $phase '..')
$design = Get-Content (Join-Path $phase 'config\triage-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'IdentityRiskyUser.Read.All', 'IdentityRiskEvent.Read.All', 'AuditLog.Read.All', 'UserAuthenticationMethod.Read.All',
    'RoleManagement.Read.Directory', 'User.Read.All', 'Application.Read.All', 'AccessReview.Read.All', 'GroupMember.Read.All'

function Get-All($uri) { $all = @(); while ($uri) { $p = Invoke-MgGraphRequest -Method GET -Uri $uri; $all += $p.value; $uri = $p.'@odata.nextLink' }; $all }
function Pct($a, $b) { if ($b) { [math]::Round(100 * $a / $b, 1) } else { $null } }
$now = (Get-Date).ToUniversalTime()
$since = $now.AddDays(-$Days).ToString('yyyy-MM-ddTHH:mm:ssZ')
$v = [ordered]@{}

# Risk
$risky = Get-All "v1.0/identityProtection/riskyUsers?`$filter=riskState eq 'atRisk' or riskState eq 'confirmedCompromised'"
$v['risky-users-open'] = $risky.Count
$queueFile = Get-ChildItem (Join-Path $phase 'evidence') -Filter '*-risk-triage-queue.csv' -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
$v['risky-users-open-p1p2'] = if ($queueFile) { @(Import-Csv $queueFile | Where-Object { $_.Priority -in 'P1', 'P2' -and $risky.userPrincipalName -contains $_.User }).Count } else { $null }
$det = Get-All "v1.0/identityProtection/riskDetections?`$filter=detectedDateTime ge $since&`$top=500"
$v['detections-30d'] = $det.Count
$v['self-remediated-pct'] = Pct @($det | Where-Object riskState -eq 'remediated').Count $det.Count

# Authentication methods (members only, enabled)
$reg = Get-All 'beta/reports/authenticationMethods/userRegistrationDetails?$top=999'
$enabled = @{}; Get-All "v1.0/users?`$filter=accountEnabled eq true and userType eq 'Member'&`$select=id&`$top=999" | ForEach-Object { $enabled[$_.id] = $true }
$members = @($reg | Where-Object { $enabled[$_.id] })
$strong = 'passKeyDeviceBound', 'passKeyDeviceBoundAuthenticator', 'fido2SecurityKey', 'windowsHelloForBusiness'
$v['mfa-capable-pct'] = Pct @($members | Where-Object isMfaCapable).Count $members.Count
$v['phishing-resistant-pct'] = Pct @($members | Where-Object { $_.methodsRegistered | Where-Object { $_ -in $strong } }).Count $members.Count
$admins = @($members | Where-Object { $_.userPrincipalName -like 'adm.*' })
$v['admins-phishing-resistant-pct'] = Pct @($admins | Where-Object { $_.methodsRegistered | Where-Object { $_ -in $strong } }).Count $admins.Count

# Privilege: permanent active assignments of privileged roles, excluding break-glass
$bgId = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups?`$filter=displayName eq '$($design.breakGlassGroup)'&`$select=id").value[0].id
$bg = @((Get-All "v1.0/groups/$bgId/members?`$select=id").id) + $bgId
$privRoles = @((Get-All 'v1.0/roleManagement/directory/roleDefinitions?$filter=isPrivileged eq true&$select=id') | ForEach-Object id)
$active = Get-All 'v1.0/roleManagement/directory/roleAssignmentSchedules?$top=999'
$v['standing-privileged'] = @($active | Where-Object { $_.roleDefinitionId -in $privRoles -and $_.assignmentType -eq 'Assigned' -and
    $_.scheduleInfo.expiration.type -eq 'noExpiration' -and $bg -notcontains $_.principalId -and $_.memberType -eq 'Direct' }).Count
$v['pim-activations-30d'] = @(Get-All "v1.0/roleManagement/directory/roleAssignmentScheduleRequests?`$filter=action eq 'selfActivate' and createdDateTime ge $since").Count

# Guests
$v['guests-enabled'] = @(Get-All "v1.0/users?`$filter=userType eq 'Guest' and accountEnabled eq true&`$select=id&`$count=true&`$top=999").Count

# App credentials
$limit = $now.AddDays(30)
$v['credentials-expiring-30d'] = @(Get-All 'v1.0/applications?$select=passwordCredentials,keyCredentials&$top=999' | ForEach-Object {
    @($_.passwordCredentials) + @($_.keyCredentials) } | Where-Object { $_ -and [datetime]$_.endDateTime -lt $limit }).Count

# Access reviews: share of decisions made by a person (not by default)
$decided = 0; $total = 0
foreach ($d in Get-All 'v1.0/identityGovernance/accessReviews/definitions?$top=100' | Where-Object displayName -like 'AR-*') {
    foreach ($i in Get-All "v1.0/identityGovernance/accessReviews/definitions/$($d.id)/instances") {
        foreach ($x in Get-All "v1.0/identityGovernance/accessReviews/definitions/$($d.id)/instances/$($i.id)/decisions?`$top=100") {
            $total++; if ($x.reviewedBy.userPrincipalName -and $x.decision -ne 'NotReviewed') { $decided++ } }
    }
}
$v['review-decisions-pct'] = Pct $decided $total

# Score against targets
$stamp = Get-Date -Format 'yyyy-MM-dd'
$rows = foreach ($k in $design.kpis) {
    $val = $v[$k.key]
    $status = if ($null -eq $val) { 'N/A' } elseif ($null -eq $k.target -or $k.direction -eq 'info') { 'INFO' }
        elseif ($k.direction -eq 'up')   { if ($val -ge $k.target) { 'GREEN' } elseif ($val -ge $k.target * 0.9) { 'AMBER' } else { 'RED' } }
        else                              { if ($val -le $k.target) { 'GREEN' } elseif ($val -le $k.target + 1) { 'AMBER' } else { 'RED' } }
    [pscustomobject]@{ Date = $stamp; Kpi = $k.key; Label = $k.label; Value = $val; Target = $k.target; Status = $status }
}
$rows | Export-Csv (Join-Path $phase ("evidence\{0}-identity-kpis.csv" -f (Get-Date -Format 'yyyyMMdd'))) -NoTypeInformation -Encoding utf8
$rows | Export-Csv (Join-Path $phase 'evidence\kpi-history.csv') -Append -NoTypeInformation -Encoding utf8
foreach ($r in $rows) {
    $c = @{ GREEN = 'Green'; AMBER = 'Yellow'; RED = 'Red' }[$r.Status] ?? 'Gray'
    Write-Host ("{0,-6} {1,-70} {2,8} (target {3})" -f $r.Status, $r.Label, $r.Value, ($r.Target ?? '-')) -ForegroundColor $c
}
