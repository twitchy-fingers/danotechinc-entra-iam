#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    AR-06: checks the completed attestation sheet and (with -Apply) carries out the decisions.

.DESCRIPTION
    Checks, for every row:
      - Decision is Keep, Reduce or Remove, with a Justification and AttestedOn date
      - AttestedBy is the business or technical owner in the app register (nobody attests
        their own unclaimed app; an unclaimed app can only be Removed, by IAM)
      - Keep with an ExpiredCredential or ExpiringSoon flag: a rotation is listed (RB-02)
      - Keep or Reduce with NoOwner: the technical owner is added as owner
      - Reduce: every ReduceTo entry matches a permission the identity actually holds

    With -Apply:
      - Remove  → the service principal is DISABLED (accountEnabled = false), not deleted.
                  Deletion is a separate change after 30 days with nothing broken.
      - Reduce  → the listed application permissions are removed
      - NoOwner → the technical owner is added as owner of the app registration

    Without -Apply nothing changes: the output says what would.
.EXAMPLE
    ./04-Complete-NhiAttestation.ps1 -Path ..\..\attestations\20261214-nhi-attestation.csv
    ./04-Complete-NhiAttestation.ps1 -Path ..\..\attestations\20261214-nhi-attestation.csv -Apply
#>
param([Parameter(Mandatory)] [string] $Path, [switch] $Apply)
$ErrorActionPreference = 'Stop'
$phase  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$repo   = Resolve-Path (Join-Path $phase '..')
$design = (Get-Content (Join-Path $phase 'config\access-review-design.json') -Raw -Encoding utf8 | ConvertFrom-Json).nhi
. (Join-Path $repo 'scripts\common\Connect-Danotech.ps1')
$scopes = if ($Apply) { 'Application.ReadWrite.All', 'AppRoleAssignment.ReadWrite.All', 'User.Read.All' } else { 'Application.Read.All', 'User.Read.All' }
Connect-Danotech -Scopes $scopes

$rows = Import-Csv $Path -Encoding utf8
$problems = [System.Collections.Generic.List[object]]::new()
$actions  = [System.Collections.Generic.List[object]]::new()
function Problem($app, $msg) { $problems.Add([pscustomobject]@{ App = $app; Problem = $msg }) }
function Action($app, $what, $result) { $actions.Add([pscustomobject]@{ App = $app; Action = $what; Result = $result }) }

foreach ($r in $rows) {
    $reg = $design.apps | Where-Object displayName -eq $r.App
    if ($r.Decision -notin 'Keep', 'Reduce', 'Remove') { Problem $r.App "Decision '$($r.Decision)' must be Keep, Reduce or Remove"; continue }
    if (-not $r.Justification) { Problem $r.App 'no justification' }
    if (-not $r.AttestedOn)    { Problem $r.App 'no AttestedOn date' }
    if ($reg) {
        if ($r.AttestedBy -notin $reg.businessOwner, $reg.technicalOwner) { Problem $r.App "attested by '$($r.AttestedBy)', who isn't its business or technical owner" }
    } elseif ($r.Decision -ne 'Remove') {
        Problem $r.App "not in the app register: add it to config/access-review-design.json with owners (a reviewed change) or Remove it"
    }
    if ($r.Decision -eq 'Keep' -and $r.Flags -match 'ExpiredCredential|ExpiringSoon') {
        Action $r.App "rotate credential before $($r.NextExpiry) (runbook RB-02)" 'to do: owner'
    }

    $sp = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/servicePrincipals?`$filter=appId eq '$($r.AppId)'&`$select=id,accountEnabled").value | Select-Object -First 1
    switch ($r.Decision) {
        'Remove' {
            if (-not $sp) { Action $r.App 'disable service principal' 'not found'; break }
            if ($Apply) { Invoke-MgGraphRequest -Method PATCH -Uri "v1.0/servicePrincipals/$($sp.id)" -Body @{ accountEnabled = $false }; Action $r.App 'disabled service principal' 'done' }
            else { Action $r.App 'disable service principal' 'would do' }
        }
        'Reduce' {
            if (-not $r.ReduceTo) { Problem $r.App 'Reduce with nothing in ReduceTo'; break }
            $held = Invoke-MgGraphRequest -Method GET -Uri "v1.0/servicePrincipals/$($sp.id)/appRoleAssignments"
            foreach ($want in $r.ReduceTo -split ';\s*') {
                $res, $val = $want -split ':', 2
                $match = $held.value | Where-Object resourceDisplayName -eq $res.Trim() | Where-Object {
                    $roles = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/servicePrincipals/$($_.resourceId)?`$select=appRoles").appRoles
                    ($roles | Where-Object id -eq $_.appRoleId).value -eq $val.Trim() }
                if (-not $match) { Problem $r.App "ReduceTo '$want' isn't a permission it holds"; continue }
                if ($Apply) { Invoke-MgGraphRequest -Method DELETE -Uri "v1.0/servicePrincipals/$($sp.id)/appRoleAssignments/$($match.id)"; Action $r.App "removed $want" 'done' }
                else { Action $r.App "remove $want" 'would do' }
            }
        }
    }
    if ($r.Decision -ne 'Remove' -and $r.Flags -match 'NoOwner' -and $reg) {
        $app = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/applications?`$filter=appId eq '$($r.AppId)'&`$select=id").value | Select-Object -First 1
        if ($Apply -and $app) {
            $uid = (Invoke-MgGraphRequest -Method GET -Uri "v1.0/users/$($reg.technicalOwner)?`$select=id").id
            Invoke-MgGraphRequest -Method POST -Uri "v1.0/applications/$($app.id)/owners/`$ref" -Body @{ '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$uid" }
            Action $r.App "added owner $($reg.technicalOwner)" 'done'
        } else { Action $r.App "add owner $($reg.technicalOwner)" 'would do' }
    }
}

$stamp = Get-Date -Format 'yyyyMMdd'
$actions  | Export-Csv (Join-Path $phase "evidence\$stamp-nhi-attestation-actions.csv") -NoTypeInformation -Encoding utf8
$problems | Export-Csv (Join-Path $phase "evidence\$stamp-nhi-attestation-problems.csv") -NoTypeInformation -Encoding utf8
Copy-Item $Path (Join-Path $phase "evidence\$stamp-nhi-attestation-completed.csv") -Force
if ($actions.Count) { $actions | Format-Table -AutoSize -Wrap }
if ($problems.Count) { Write-Host "$($problems.Count) problem(s): send the rows back to their owners." -ForegroundColor Red; $problems | Format-Table -AutoSize -Wrap; exit 1 }
Write-Host "Attestation complete: $($rows.Count) identities attested by their owners.$(if (-not $Apply) { ' Run again with -Apply to carry out the decisions.' })" -ForegroundColor Green
