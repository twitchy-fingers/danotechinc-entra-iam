#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    The SOC's daily risk triage queue: every risky user, prioritised, with the context an
    analyst needs to decide what to do. Read-only.

.DESCRIPTION
    For each user ID Protection marks atRisk or confirmedCompromised, adds:
      - who they are: department, job, employee type, guest or member, admin account, VIP
      - what was detected: detection types, sources, IPs and countries (last 7 days)
      - what Conditional Access did: whether CA200/CA201 challenged their recent sign-ins,
        and whether they passed (self-remediation in progress)
      - priority (P1-P4) and SLA deadline from config/triage-design.json, and the playbook

    Also lists risk the user cleared themselves in the window (MFA under CA200, secure
    password change under CA201): those close without an analyst, but they're counted.

    Run it at the start of each SOC day (runbook RB-03). The CSV is the triage record.
.EXAMPLE
    ./01-Get-RiskTriageQueue.ps1
    ./01-Get-RiskTriageQueue.ps1 -Days 30
#>
param([int] $Days = 7)
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo   = Resolve-Path (Join-Path $phase '..')
$design = Get-Content (Join-Path $phase 'config\triage-design.json') -Raw -Encoding utf8 | ConvertFrom-Json
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
Connect-Danotech -Scopes 'IdentityRiskyUser.Read.All', 'IdentityRiskEvent.Read.All', 'AuditLog.Read.All', 'User.Read.All', 'GroupMember.Read.All'

function Get-All($uri) { $all = @(); while ($uri) { $p = Invoke-MgGraphRequest -Method GET -Uri $uri; $all += $p.value; $uri = $p.'@odata.nextLink' }; $all }
$since = (Get-Date).ToUniversalTime().AddDays(-$Days).ToString('yyyy-MM-ddTHH:mm:ssZ')
$bgGroup = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/groups?`$filter=displayName eq '$($design.breakGlassGroup)'&`$select=id").value[0].id
$breakGlass = @((Get-All "v1.0/groups/$bgGroup/members?`$select=id").id)

$risky = Get-All "v1.0/identityProtection/riskyUsers?`$filter=riskState eq 'atRisk' or riskState eq 'confirmedCompromised'"
$detections = Get-All "v1.0/identityProtection/riskDetections?`$filter=detectedDateTime ge $since&`$top=500"

function Get-Priority($ctx) {
    foreach ($r in $design.priorityRules) {
        $hit = switch -Regex ($r.when) {
            '^adminAccount$'          { $ctx.IsAdmin }
            '^confirmedCompromised$'  { $ctx.RiskState -eq 'confirmedCompromised' }
            '^vip\+high$'             { $ctx.IsVip -and $ctx.RiskLevel -eq 'high' }
            '^guest\+medium$'         { $ctx.IsGuest -and $ctx.RiskLevel -in 'medium', 'high' }
            '^detection:(.+)$'        { $types = $Matches[1] -split '\|'; [bool]($ctx.DetectionTypes | Where-Object { $_ -in $types }) }
            '^(high|medium|low)$'     { $ctx.RiskLevel -eq $r.when }
        }
        if ($hit) { return $r }
    }
    $design.priorityRules[-1]
}

$queue = foreach ($u in $risky) {
    $user = try { Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($u.id)?`$select=userPrincipalName,department,jobTitle,employeeType,userType,accountEnabled,country" } catch { $null }
    $mine = @($detections | Where-Object userId -eq $u.id)
    $signIns = try { Get-All "v1.0/auditLogs/signIns?`$filter=userId eq '$($u.id)' and createdDateTime ge $since&`$top=50" } catch { @() }
    $caRisk = @($signIns | ForEach-Object { $_.appliedConditionalAccessPolicies } | Where-Object { $_.displayName -like 'CA20*' -and $_.result -ne 'notApplied' })
    $ctx = [pscustomobject]@{
        IsAdmin   = ($u.userPrincipalName -like 'adm.*') -or ($breakGlass -contains $u.id)
        IsVip     = $design.vipUsers -contains $u.userPrincipalName
        IsGuest   = $user.userType -eq 'Guest'
        RiskLevel = $u.riskLevel; RiskState = $u.riskState
        DetectionTypes = @($mine.riskEventType | Sort-Object -Unique)
    }
    $rule = Get-Priority $ctx
    $updated = [datetime]$u.riskLastUpdatedDateTime
    [pscustomobject]@{
        Priority      = $rule.priority
        User          = $u.userPrincipalName
        Who           = (@($user.jobTitle, $user.department, $user.employeeType, $(if ($ctx.IsGuest) { 'Guest' }), $(if ($ctx.IsAdmin) { 'ADMIN' }), $(if ($ctx.IsVip) { 'VIP' })) | Where-Object { $_ }) -join ', '
        RiskLevel     = $u.riskLevel
        RiskState     = $u.riskState
        Detail        = $u.riskDetail
        Detections    = ($mine | Group-Object riskEventType -NoElement | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join '; '
        IPs           = (@($mine.ipAddress) | Sort-Object -Unique) -join ' '
        Countries     = (@($mine | ForEach-Object { $_.location.countryOrRegion }) | Where-Object { $_ } | Sort-Object -Unique) -join ' '
        HomeCountry   = $user.country
        CAChallenges  = ($caRisk | Group-Object { "$($_.displayName.Split('-')[0]):$($_.result)" } -NoElement | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join '; '
        FailedSignIns = @($signIns | Where-Object { $_.status.errorCode -ne 0 }).Count
        Enabled       = $user.accountEnabled
        RiskUpdated   = $updated.ToString('yyyy-MM-dd HH:mm')
        SlaDue        = $updated.Add([System.Xml.XmlConvert]::ToTimeSpan($rule.sla)).ToString('yyyy-MM-dd HH:mm')
        Rule          = $rule.description
        Playbook      = $rule.playbook
    }
}
$queue = $queue | Sort-Object Priority, SlaDue

# Cleared by the user in the window
$selfFixed = @($detections | Where-Object { $_.riskState -eq 'remediated' } | Group-Object userPrincipalName |
    ForEach-Object { [pscustomobject]@{ User = $_.Name; Detections = ($_.Group.riskEventType | Sort-Object -Unique) -join ', '; Count = $_.Count } })

$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$queue | Export-Csv (Join-Path $phase "evidence\$stamp-risk-triage-queue.csv") -NoTypeInformation -Encoding utf8
if ($queue) { $queue | Format-Table Priority, User, Who, RiskLevel, Detections, Countries, CAChallenges, SlaDue, Playbook -AutoSize -Wrap }
else { Write-Host 'Queue empty: no users at risk.' -ForegroundColor Green }
Write-Host "$(@($queue).Count) user(s) to triage; $($detections.Count) detection(s) in $Days days." -ForegroundColor Cyan
if ($selfFixed) { Write-Host "Self-remediated (closed without an analyst):" -ForegroundColor DarkGray; $selfFixed | Format-Table -AutoSize }
Write-Host "Saved evidence\$stamp-risk-triage-queue.csv"
