#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Carries out a triage decision on a user, with an incident number and reason, and logs it.

.DESCRIPTION
    Actions (the playbooks say which to use):
      ConfirmSafe        "This was me": dismiss the user's risk (false positive)
      ConfirmCompromised raise the user to high risk. CA201 then forces MFA plus a secure
                         password change at their next sign-in; risk-based CA blocks nothing else
      RevokeSessions     invalidate refresh tokens and session cookies everywhere. Apps that
                         support Continuous Access Evaluation cut off within minutes; others at
                         the next token refresh (up to an hour)
      DisableAccount     block sign-in completely
      Contain            ConfirmCompromised + RevokeSessions (the standard response to a real
                         compromise of a workforce account). For an admin account or a guest,
                         Contain also disables the account.

    Roles (activate in PIM with the incident number as justification):
      ConfirmSafe, ConfirmCompromised   Security Operator (adm.priya.sharma, adm.ashley.johnson)
      RevokeSessions                    Helpdesk Administrator (workforce) or User Administrator
      DisableAccount                    User Administrator (adm.kofi.owusu); for an admin
                                        account, Privileged Authentication Administrator or GA

    Every action is appended to evidence\risk-actions-log.csv: when, who, incident, user,
    action, result, reason. That log is the response record the auditors sample.
.EXAMPLE
    ./02-Invoke-RiskResponse.ps1 -UserPrincipalName poppy.jones@danotechinc.onmicrosoft.com -Action ConfirmSafe -Incident INC-2026-1217-01 -Reason 'User confirmed: Tor test approved by SOC'
.EXAMPLE
    ./02-Invoke-RiskResponse.ps1 -UserPrincipalName kwame.asante@danotechinc.onmicrosoft.com -Action Contain -Incident INC-2026-1217-02 -Reason 'MFA fatigue: password known to attacker'
#>
param(
    [Parameter(Mandatory)] [string] $UserPrincipalName,
    [Parameter(Mandatory)] [ValidateSet('ConfirmSafe', 'ConfirmCompromised', 'RevokeSessions', 'DisableAccount', 'Contain')] [string] $Action,
    [Parameter(Mandatory)] [ValidatePattern('^INC-\d{4}-\d{4}-\d{2}$')] [string] $Incident,
    [Parameter(Mandatory)] [ValidateLength(10, 500)] [string] $Reason
)
$ErrorActionPreference = 'Stop'
$phase = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo  = Resolve-Path (Join-Path $phase '..')
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
$scopes = switch ($Action) {
    { $_ -in 'ConfirmSafe', 'ConfirmCompromised' } { 'IdentityRiskyUser.ReadWrite.All', 'User.Read.All' }
    'RevokeSessions'                               { 'User.RevokeSessions.All', 'User.Read.All' }
    'DisableAccount'                               { 'User.EnableDisableAccount.All', 'User.Read.All' }
    'Contain'                                      { 'IdentityRiskyUser.ReadWrite.All', 'User.RevokeSessions.All', 'User.EnableDisableAccount.All', 'User.Read.All' }
}
Connect-Danotech -Scopes $scopes
$operator = (Get-MgContext).Account

$user = if ($UserPrincipalName -match '#EXT#|@danotechinc\.onmicrosoft\.com$') {
    Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($UserPrincipalName)?`$select=id,userPrincipalName,userType,accountEnabled"
} else {   # a guest given by their own email address
    (Invoke-MgGraphRequest -Method GET -Uri "v1.0/users?`$filter=mail eq '$UserPrincipalName'&`$select=id,userPrincipalName,userType,accountEnabled").value | Select-Object -First 1
}
if (-not $user) { throw "User $UserPrincipalName not found" }
$isAdmin = $user.userPrincipalName -like 'adm.*'
$isGuest = $user.userType -eq 'Guest'

$log = Join-Path $phase 'evidence\risk-actions-log.csv'
function Step($name, [scriptblock] $do) {
    $result = try { & $do; 'done' } catch { "FAILED: $($_.Exception.Message.Split([Environment]::NewLine)[0])" }
    [pscustomobject]@{ Time = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss') + 'Z'; Operator = $operator; Incident = $Incident
        User = $user.userPrincipalName; Action = $name; Result = $result; Reason = $Reason } |
        Export-Csv $log -Append -NoTypeInformation -Encoding utf8
    $colour = if ($result -eq 'done') { 'Green' } else { 'Red' }
    Write-Host ("{0,-20} {1}" -f $name, $result) -ForegroundColor $colour
    if ($result -ne 'done' -and $result -match '403|Authorization|Forbidden') { Write-Host '   Activate the role for this action in PIM (see the script help), Disconnect-MgGraph, rerun.' -ForegroundColor Yellow }
}

$steps = switch ($Action) {
    'ConfirmSafe'        { 'Dismiss' }
    'ConfirmCompromised' { 'ConfirmCompromised' }
    'RevokeSessions'     { 'RevokeSessions' }
    'DisableAccount'     { 'DisableAccount' }
    'Contain'            { 'ConfirmCompromised', 'RevokeSessions'; if ($isAdmin -or $isGuest) { 'DisableAccount' } }
}
Write-Host "$Incident  $($user.userPrincipalName)$(if ($isAdmin) { ' [ADMIN]' })$(if ($isGuest) { ' [GUEST]' })" -ForegroundColor Cyan
foreach ($s in $steps) {
    switch ($s) {
        'Dismiss'            { Step 'Dismiss risk'        { Invoke-MgGraphRequest -Method POST -Uri 'v1.0/identityProtection/riskyUsers/dismiss' -Body @{ userIds = @($user.id) } } }
        'ConfirmCompromised' { Step 'Confirm compromised' { Invoke-MgGraphRequest -Method POST -Uri 'v1.0/identityProtection/riskyUsers/confirmCompromised' -Body @{ userIds = @($user.id) } } }
        'RevokeSessions'     { Step 'Revoke sessions'     { Invoke-MgGraphRequest -Method POST -Uri "v1.0/users/$($user.id)/revokeSignInSessions" | Out-Null } }
        'DisableAccount'     { Step 'Disable account'     { Invoke-MgGraphRequest -Method PATCH -Uri "v1.0/users/$($user.id)" -Body @{ accountEnabled = $false } } }
    }
}
if ($Action -eq 'Contain' -and -not ($isAdmin -or $isGuest)) {
    Write-Host 'Next: the user signs in → CA201 → MFA + secure password change. Confirm with them by phone (not email or Teams) that they are the one signing in.' -ForegroundColor Yellow
}
Write-Host "Logged to evidence\risk-actions-log.csv"
