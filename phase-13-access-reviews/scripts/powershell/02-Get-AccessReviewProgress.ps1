#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Shows every AR-* review: status, decisions so far, who hasn't responded. Optionally sends
    reminders, stops a review early, or applies results.

.DESCRIPTION
    Run it once a day during the campaign. Nana Agyeman (GRC) uses it to chase reviewers;
    the CSV it writes is the progress record auditors ask for ("how did you make sure
    reviewers responded?").

      -Remind   send a reminder to reviewers who haven't finished (instances in progress)
      -Stop     end in-progress instances now (the lab shortcut: a 2-day review you've
                finished in an hour). Defaults and auto-apply then run as if it had ended.
      -Apply    apply decisions on completed instances where auto-apply hasn't run

    -Only limits the actions to reviews whose name starts with the given key, e.g. AR-04.
.EXAMPLE
    ./02-Get-AccessReviewProgress.ps1
    ./02-Get-AccessReviewProgress.ps1 -Only AR-04 -Stop
#>
param([string] $Only, [switch] $Remind, [switch] $Stop, [switch] $Apply)
$ErrorActionPreference = 'Stop'
$phase = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo  = Resolve-Path (Join-Path $phase '..')
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
$scopes = if ($Remind -or $Stop -or $Apply) { 'AccessReview.ReadWrite.All' } else { 'AccessReview.Read.All' }
Connect-Danotech -Scopes $scopes

$ar = 'v1.0/identityGovernance/accessReviews/definitions'
function Get-All($uri) { $all = @(); while ($uri) { $p = Invoke-MgGraphRequest -Method GET -Uri $uri; $all += $p.value; $uri = $p.'@odata.nextLink' }; $all }

$defs = Get-All "$ar`?`$top=100" | Where-Object { $_.displayName -like 'AR-*' -and (-not $Only -or $_.displayName -like "$Only*") } | Sort-Object displayName
if (-not $defs) { Write-Host 'No AR-* reviews found. Run 01-New-AccessReviews.ps1 and build the portal reviews first.' -ForegroundColor Yellow; return }

$rows = foreach ($d in $defs) {
    foreach ($i in Get-All "$ar/$($d.id)/instances") {
        $dec = Get-All "$ar/$($d.id)/instances/$($i.id)/decisions?`$top=100"
        $pendingReviewers = @()
        if ($i.status -eq 'InProgress') {
            $contacted = Get-All "$ar/$($d.id)/instances/$($i.id)/contactedReviewers"
            $done = @($dec | Where-Object decision -ne 'NotReviewed' | ForEach-Object { $_.reviewedBy.userPrincipalName })
            $pendingReviewers = @($contacted | Where-Object { $done -notcontains $_.userPrincipalName } | ForEach-Object userPrincipalName)
        }
        $byDecision = $dec | Group-Object decision -NoElement | ForEach-Object { "$($_.Name)=$($_.Count)" }
        [pscustomobject]@{
            Review = $d.displayName; Instance = $i.id; Status = $i.status
            Start = $i.startDateTime; End = $i.endDateTime
            Decisions = $byDecision -join ' '; Total = $dec.Count
            DenyRecommended = @($dec | Where-Object recommendation -eq 'Deny').Count
            Applied = @($dec | Where-Object { $_.applyResult -like 'Applied*' }).Count
            WaitingOn = $pendingReviewers -join '; '
        }

        if ($Remind -and $i.status -eq 'InProgress') {
            Invoke-MgGraphRequest -Method POST -Uri "$ar/$($d.id)/instances/$($i.id)/sendReminder"
            Write-Host "reminded $($d.displayName)" -ForegroundColor Cyan }
        if ($Stop -and $i.status -eq 'InProgress') {
            Invoke-MgGraphRequest -Method POST -Uri "$ar/$($d.id)/instances/$($i.id)/stop"
            Write-Host "stopped  $($d.displayName): defaults and auto-apply run next (allow a few minutes)" -ForegroundColor Cyan }
        if ($Apply -and $i.status -eq 'Completed') {
            Invoke-MgGraphRequest -Method POST -Uri "$ar/$($d.id)/instances/$($i.id)/applyDecisions"
            Write-Host "applying $($d.displayName)" -ForegroundColor Cyan }
    }
}

$rows | Format-Table Review, Status, Decisions, DenyRecommended, Applied, WaitingOn -AutoSize -Wrap
$out = Join-Path $phase ("evidence\{0}-access-review-progress.csv" -f (Get-Date -Format 'yyyyMMdd-HHmm'))
$rows | Export-Csv $out -NoTypeInformation -Encoding utf8
Write-Host "Saved $out"
