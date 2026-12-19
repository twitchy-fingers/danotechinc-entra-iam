#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Exports Phase 12 evidence: every request (who, what, when, justification, outcome), every
    approval decision (stage, approver, decision, justification), and current assignments.
#>
param([int] $Days = 30)
$ErrorActionPreference = 'Stop'
$phase = Resolve-Path (Join-Path $PSScriptRoot '..\..')
. (Join-Path $phase '..\scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'EntitlementManagement.Read.All', 'User.Read.All'
$em = 'v1.0/identityGovernance/entitlementManagement'
function Get-All($uri) { $all = @(); while ($uri) { $p = Invoke-MgGraphRequest -Method GET -Uri $uri; $all += $p.value; $uri = $p.'@odata.nextLink' }; $all }
$stamp = Get-Date -Format 'yyyyMMdd'; $ev = Join-Path $phase 'evidence'
$since = (Get-Date).AddDays(-$Days)

$requests = Get-All "$em/assignmentRequests?`$expand=requestor,accessPackage" | Where-Object { [datetime]$_.createdDateTime -ge $since }
$reqRows = @(); $apprRows = @()
foreach ($r in $requests) {
    $reqRows += [pscustomobject]@{ Created = $r.createdDateTime; Requestor = $r.requestor.email ?? $r.requestor.displayName; Package = $r.accessPackage.displayName
        Type = $r.requestType; State = $r.state; Status = $r.status; Justification = $r.justification; Answers = (($r.answers | ForEach-Object { $_.value }) -join ' | ') }
    try {
        foreach ($st in (Invoke-MgGraphRequest -Method GET -Uri "$em/assignmentApprovals/$($r.id)/stages").value) {
            $apprRows += [pscustomobject]@{ Package = $r.accessPackage.displayName; Requestor = $r.requestor.email ?? $r.requestor.displayName
                Approver = $st.reviewedBy.displayName; Decision = $st.reviewResult; Justification = $st.justification; Reviewed = $st.reviewedDateTime; Status = $st.status }
        }
    } catch { }   # requests that never needed approval (e.g. blocked by SoD) have no approval stages
}
$asg = Get-All "$em/assignments?`$expand=target,accessPackage" | ForEach-Object {
    [pscustomobject]@{ Package = $_.accessPackage.displayName; Target = $_.target.email ?? $_.target.displayName; Type = $_.target.subjectType
        State = $_.state; Status = $_.status; Ends = $_.schedule.expiration.endDateTime } }

$reqRows  | Sort-Object Created | Export-Csv (Join-Path $ev "$stamp-access-requests.csv") -NoTypeInformation -Encoding utf8
$apprRows | Sort-Object Reviewed | Export-Csv (Join-Path $ev "$stamp-access-approvals.csv") -NoTypeInformation -Encoding utf8
$asg      | Sort-Object Package | Export-Csv (Join-Path $ev "$stamp-access-assignments.csv") -NoTypeInformation -Encoding utf8
$reqRows | Format-Table Created, Requestor, Package, State, Status -AutoSize
Write-Host "Evidence: $($reqRows.Count) requests, $($apprRows.Count) approval decisions, $(@($asg).Count) assignments -> $ev" -ForegroundColor Green
