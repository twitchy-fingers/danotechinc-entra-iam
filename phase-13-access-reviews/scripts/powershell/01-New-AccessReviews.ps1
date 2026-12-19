#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Creates the scripted access reviews (AR-03, AR-04) and checks the ones you built in the
    portal (AR-01, AR-02, AR-05) against config/access-review-design.json.

.DESCRIPTION
    AR-03 is one review per internal access package (five), reviewed by each person's CURRENT
    manager, with the package's resource owner as fallback. AR-04 is the Kestrel partner
    package, reviewed by the sponsor.

    Lab reviews run once, starting on lab.startDate, for durationDays. Production cadence
    (quarterly or annually, policy AC-15) is recorded in the design, not scheduled here.

    Portal-built reviews are never changed by this script: differences are reported, and you
    fix them in the portal (review → Settings) so the portal stays the source of that work.
.EXAMPLE
    ./01-New-AccessReviews.ps1
#>
param()
$ErrorActionPreference = 'Stop'
$phase   = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo    = Resolve-Path (Join-Path $phase '..')
$design  = Get-Content (Join-Path $phase 'config\access-review-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
$emDesign = Get-Content (Join-Path $repo 'phase-12-entitlement-management\config\entitlement-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'AccessReview.ReadWrite.All', 'EntitlementManagement.Read.All', 'Group.Read.All', 'User.Read.All', 'RoleManagement.Read.Directory'

$ar = 'v1.0/identityGovernance/accessReviews/definitions'
function Get-All($uri) { $all = @(); while ($uri) { $p = Invoke-MgGraphRequest -Method GET -Uri $uri; $all += $p.value; $uri = $p.'@odata.nextLink' }; $all }
function Get-UserId($upn) { (Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($upn)?`$select=id").id }
function Get-GroupId($name) {
    $g = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups?`$filter=displayName eq '$name'&`$select=id").value | Select-Object -First 1
    if (-not $g) { throw "Group $name not found" }; $g.id
}
function Get-RoleId($name) {
    (Invoke-MgGraphRequest -Method GET -Uri "v1.0/roleManagement/directory/roleDefinitions?`$filter=displayName eq '$name'&`$select=id").value[0].id
}
function New-UserReviewer($upn) { @{ query = "/users/$(Get-UserId $upn)"; queryType = 'MicrosoftGraph' } }

$existing = Get-All "$ar`?`$top=100"
$start = [datetime]::Parse($design.lab.startDate)

# --- Check a portal-built review against the design ----------------------------------
function Test-Definition($def, $r, $mustReference) {
    $s = $def.settings; $diff = @()
    if ($s.instanceDurationInDays -ne $r.durationDays) { $diff += "duration is $($s.instanceDurationInDays) days, expected $($r.durationDays)" }
    if (-not $s.autoApplyDecisionsEnabled) { $diff += 'auto apply is off' }
    if (-not $s.justificationRequiredOnApproval) { $diff += 'reviewer justification not required' }
    if ($r.recommendations -and -not $s.recommendationsEnabled) { $diff += 'recommendations are off' }
    $dd = if ($s.defaultDecisionEnabled) { $s.defaultDecision } else { 'None' }
    if ($dd -ne $r.defaultDecision) { $diff += "if reviewers don't respond: '$dd', expected '$($r.defaultDecision)'" }
    $rev = ($def.reviewers | ForEach-Object { $_.query }) -join ' '
    switch ($r.reviewers.type) {
        'manager'     { if ($rev -notmatch 'manager') { $diff += "reviewers are '$rev', expected managers" } }
        'groupOwners' { if ($rev -notmatch '/owners') { $diff += "reviewers are '$rev', expected group owners" } }
        'users'       { foreach ($u in $r.reviewers.users) { if ($rev -notmatch (Get-UserId $u)) { $diff += "reviewer $u missing" } } }
    }
    $scopeText = ($def.scope, $def.instanceEnumerationScope | ConvertTo-Json -Depth 10 -Compress)
    foreach ($id in $mustReference) { if ($scopeText -notmatch $id.Key) { $diff += "scope doesn't include $($id.Value)" } }
    $diff
}

foreach ($r in $design.reviews | Where-Object builtIn -eq 'portal') {
    $def = $existing | Where-Object displayName -eq $r.displayName | Select-Object -First 1
    if (-not $def) { Write-Host "MISSING  $($r.key) '$($r.displayName)': build it in the portal (walkthrough)" -ForegroundColor Red; continue }
    $refs = switch ($r.scopeType) {
        'groups'         { $r.groups | ForEach-Object { [pscustomobject]@{ Key = (Get-GroupId $_); Value = $_ } } }
        'directoryRoles' { $r.roles  | ForEach-Object { [pscustomobject]@{ Key = (Get-RoleId $_);  Value = $_ } } }
    }
    $d = Test-Definition $def $r $refs
    if ($d) { Write-Host "DIFFERS  $($r.key) built in the portal:" -ForegroundColor Yellow; $d | ForEach-Object { Write-Host "           $_" -ForegroundColor Yellow } }
    else    { Write-Host "portal   $($r.key) built in the portal: matches design ($($def.status))" -ForegroundColor Green }
}

# --- Create the access package reviews -------------------------------------------------
$em = 'v1.0/identityGovernance/entitlementManagement'
foreach ($r in $design.reviews | Where-Object builtIn -eq 'script') {
    foreach ($pkgName in $r.packages) {
        $name = $r.displayName -replace '\{package\}', $pkgName
        if ($existing | Where-Object displayName -eq $name) { Write-Host "exists   $name"; continue }
        $pkg = (Invoke-MgGraphRequest -Method GET -Uri "$em/accessPackages?`$filter=displayName eq '$pkgName'&`$select=id").value | Select-Object -First 1
        if (-not $pkg) { Write-Host "SKIPPED  $name : package not found (Phase 12)" -ForegroundColor Red; continue }

        $reviewers = switch ($r.reviewers.type) {
            'manager' { @(@{ query = './manager'; queryType = 'MicrosoftGraph'; queryRoot = 'decisions' }) }
            'users'   { @($r.reviewers.users | ForEach-Object { New-UserReviewer $_ }) }
        }
        $fallbackUpns = if ($r.fallbackReviewers -eq 'packageApprover') {
            ($emDesign.packages | Where-Object displayName -eq $pkgName).approvalStages[-1].approver
        } else { $r.fallbackReviewers }

        $body = @{
            displayName             = $name
            descriptionForAdmins    = "$($r.key). $($r.why)"
            descriptionForReviewers = "Does this person still need '$pkgName' for their current job? Deny if you're not sure: they can request it again. See the reviewer guide in the IAM repository, phase-13-access-reviews/reviewer-guide.md."
            scope                   = @{
                '@odata.type' = '#microsoft.graph.accessReviewQueryScope'
                query         = "/identityGovernance/entitlementManagement/accessPackageAssignments?`$filter=(accessPackageId eq '$($pkg.id)' and assignmentState eq 'Delivered')"
                queryType     = 'MicrosoftGraph'
            }
            reviewers               = $reviewers
            fallbackReviewers       = @($fallbackUpns | ForEach-Object { New-UserReviewer $_ })
            settings                = @{
                mailNotificationsEnabled        = $true
                reminderNotificationsEnabled    = $true
                justificationRequiredOnApproval = $r.justificationRequired
                defaultDecisionEnabled          = $r.defaultDecision -ne 'None'
                defaultDecision                 = $r.defaultDecision
                instanceDurationInDays          = $r.durationDays
                autoApplyDecisionsEnabled       = $r.autoApply
                recommendationsEnabled          = $r.recommendations
                recurrence                      = @{
                    pattern = $null
                    range   = @{ type = 'numbered'; numberOfOccurrences = 0
                                 startDate = $start.ToString('yyyy-MM-dd'); endDate = $start.AddDays($r.durationDays).ToString('yyyy-MM-dd') }
                }
            }
        }
        $new = Invoke-MgGraphRequest -Method POST -Uri $ar -Body ($body | ConvertTo-Json -Depth 10)
        Write-Host "created  $name (reviewers: $($r.reviewers.type); fallback $($fallbackUpns -join ', '); $($r.durationDays) days from $($design.lab.startDate))" -ForegroundColor Green
    }
}
Write-Host "`nNext: on $($design.lab.startDate) run 02-Get-AccessReviewProgress.ps1 to watch decisions come in." -ForegroundColor Cyan
