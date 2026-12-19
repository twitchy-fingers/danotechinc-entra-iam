#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Exports every decision in every AR-* review: who was reviewed, for what, by whom, the
    decision, the reviewer's reason, Microsoft's recommendation, and whether it was applied.

.DESCRIPTION
    This is the file an auditor samples from. For each row they can ask: was the reviewer
    the right person (manager, owner, sponsor)? Was there a reason? Was a denial actually
    carried out? 06-Test-AccessReviews.ps1 answers the last question against the live tenant.

    Also saves each review's settings (JSON), so the evidence shows how the review was
    configured when it ran, not how it's configured on the day of the audit.
.EXAMPLE
    ./05-Get-AccessReviewEvidence.ps1
#>
param()
$ErrorActionPreference = 'Stop'
$phase = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo  = Resolve-Path (Join-Path $phase '..')
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'AccessReview.Read.All'

$ar = 'v1.0/identityGovernance/accessReviews/definitions'
function Get-All($uri) { $all = @(); while ($uri) { $p = Invoke-MgGraphRequest -Method GET -Uri $uri; $all += $p.value; $uri = $p.'@odata.nextLink' }; $all }
$stamp = Get-Date -Format 'yyyyMMdd'
$defs = Get-All "$ar`?`$top=100" | Where-Object displayName -like 'AR-*' | Sort-Object displayName

$rows = foreach ($d in $defs) {
    foreach ($i in Get-All "$ar/$($d.id)/instances") {
        foreach ($x in Get-All "$ar/$($d.id)/instances/$($i.id)/decisions?`$top=100") {
            [pscustomobject]@{
                Review          = $d.displayName
                InstanceStatus  = $i.status
                InstanceEnd     = $i.endDateTime
                Principal       = $x.principal.userPrincipalName ?? $x.principal.displayName
                PrincipalType   = ($x.principal.'@odata.type' -replace '#microsoft.graph.', '')
                Resource        = $x.resource.displayName
                AccessVia       = $x.principalResourceMembership.membershipType
                Recommendation  = $x.recommendation
                Decision        = $x.decision
                Justification   = $x.justification
                ReviewedBy      = $x.reviewedBy.userPrincipalName ?? $x.reviewedBy.displayName
                ReviewedOn      = $x.reviewedDateTime
                ApplyResult     = $x.applyResult
                AppliedBy       = $x.appliedBy.displayName
                AppliedOn       = $x.appliedDateTime
            }
        }
    }
}
$rows | Export-Csv (Join-Path $phase "evidence\$stamp-access-review-decisions.csv") -NoTypeInformation -Encoding utf8
$defs | ForEach-Object { [ordered]@{ displayName = $_.displayName; status = $_.status; createdBy = $_.createdBy.userPrincipalName; createdDateTime = $_.createdDateTime
        scope = $_.scope; instanceEnumerationScope = $_.instanceEnumerationScope; reviewers = $_.reviewers; fallbackReviewers = $_.fallbackReviewers; settings = $_.settings } } |
    ConvertTo-Json -Depth 12 | Set-Content (Join-Path $phase "evidence\$stamp-access-review-definitions.json") -Encoding utf8

$rows | Group-Object Review | ForEach-Object {
    $g = $_.Group
    [pscustomobject]@{ Review = $_.Name; Decisions = $g.Count
        Approved = @($g | Where-Object Decision -eq 'Approve').Count; Denied = @($g | Where-Object Decision -eq 'Deny').Count
        NotReviewed = @($g | Where-Object Decision -eq 'NotReviewed').Count
        ByDefault = @($g | Where-Object { $_.ReviewedBy -match 'AAD Access Review|Access Reviews' }).Count
        Applied = @($g | Where-Object ApplyResult -like 'Applied*').Count }
} | Format-Table -AutoSize
Write-Host "Saved evidence\$stamp-access-review-decisions.csv and -definitions.json"
