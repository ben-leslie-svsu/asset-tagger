# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# SolarWinds asset status from the station (45-SolarWindsSync.ps1): the
# status rules, hand-out / check-in / status changes, repairs (quiet unless a
# warranty shipment), loaners, the waiting list, records left alone, and the
# check-and-update window. SolarWinds is replaced by a made-up list here:
# nothing is sent anywhere. Sandbox data, made-up students; DryRun is on.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== SolarWinds asset status ==="

# ---- a made-up SolarWinds
$script:SwStore = @{}; $script:SwPuts = 0; $script:SwFailPut = $false; $script:SwNextId = 1000
function XSwAdd([string]$AssetId, [string]$Serial, [string]$Status) {
    $script:SwNextId++
    $script:SwStore["$script:SwNextId"] = [pscustomobject]@{ id = $script:SwNextId; name = $AssetId; asset_id = $AssetId; serial_number = $Serial; status = [pscustomobject]@{ name = $Status }; asset_type = [pscustomobject]@{ name = 'Chromebook' }; model = 'Test model' }
    return "$script:SwNextId"
}
function XSw([string]$AssetId) { foreach ($r in $script:SwStore.Values) { if ($r.asset_id -eq $AssetId) { return $r.status.name } }; return $null }
function Invoke-SolarWindsRequest {
    param([string]$Method = 'Get', [string]$Path, $Body = $null, [string]$Token = '', [string]$Api = '')
    if ($Method -eq 'Get' -and $Path -match '^/other_assets\.json\?serial_number=(.+)$') { $v = [Uri]::UnescapeDataString($Matches[1]); return ,@($script:SwStore.Values | Where-Object { $_.serial_number -eq $v }) }
    if ($Method -eq 'Get' -and $Path -match '^/other_assets\.json\?asset_id=(.+)$') { $v = [Uri]::UnescapeDataString($Matches[1]); return ,@($script:SwStore.Values | Where-Object { $_.asset_id -eq $v }) }
    if ($Method -eq 'Get') { return ,@($script:SwStore.Values | Select-Object -First 1) }
    if ($Method -eq 'Put' -and $Path -match '^/other_assets/(\d+)\.json$') {
        if ($script:SwFailPut) { throw 'Could not reach SolarWinds: test outage.' }
        $script:SwPuts++
        $r = $script:SwStore[$Matches[1]]
        $r.status = [pscustomobject]@{ name = [string]$Body.other_asset.status.name }
        return $r
    }
    throw "unexpected $Method $Path"
}

$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '8' * $base.Length } else { "$($base)ZZ8" }
$sid2 = if ($base -match '^\d+$') { '9' * $base.Length } else { "$($base)ZZ9" }
$script:Roster[$sid] = 'Odo Pemberly'; $script:Roster[$sid2] = 'Quillon Marbleworth'
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) -and -not (Test-LoanerDevice $_) } | Select-Object -First 7)
XCheck 'seven free devices' ($free.Count -eq 7)
$d1, $d2, $d3, $d4, $d5, $d6, $d7 = $free
foreach ($a in $free) { $null = XSwAdd $a $script:AssignedById[$a] 'Spare' }
$holdId = $script:SwStore.Keys | Where-Object { $script:SwStore[$_].asset_id -eq $d4 }
$script:SwStore[$holdId].status = [pscustomobject]@{ name = 'Hold' }
# d5 is in SolarWinds under another serial: found by Asset ID.
$k5 = $script:SwStore.Keys | Where-Object { $script:SwStore[$_].asset_id -eq $d5 }; $script:SwStore[$k5].serial_number = 'OTHERSERIAL5'
# d6 isn't in SolarWinds at all.
$k6 = $script:SwStore.Keys | Where-Object { $script:SwStore[$_].asset_id -eq $d6 }; $script:SwStore.Remove($k6)
Save-SolarWindsSignIn -Api 'https://api.samanage.com' -Token 'made.up.token'
$cfg['UpdateSolarWinds'] = $true

Write-Host "`n--- the rules"
XCheck 'a spare: Spare' ((Get-SolarWindsStatus $d1).Status -eq 'Spare')
XCheck 'not tagged here: nothing' ((Get-SolarWindsStatus 'NOTAGZZ1').Status -eq '')

Write-Host "`n--- hand-out and check-in"
$r = Invoke-Issue -Plan (Get-IssuePlan -StudentId $sid -Device $d1)
XCheck 'hand-out: Operational, and the banner says so' ((XSw $d1) -eq 'Operational' -and $r.Sub -like '*SolarWinds: Operational.*') $r.Sub
XCheck '  logged in solarwinds-changes.csv' (@(Import-Csv -LiteralPath $script:SolarWindsChangesPath | Where-Object { $_.AssetID -eq $d1 -and $_.To -eq 'Operational' -and $_.From -eq 'Spare' -and $_.Result -eq 'sent' }).Count -eq 1)
$r = Invoke-Return -AssetId $d1 -Note 'test'
XCheck 'check-in: Spare' ((XSw $d1) -eq 'Spare' -and $r.Sub -like '*SolarWinds: Spare.*') $r.Sub
$p0 = $script:SwPuts
$null = Request-SolarWindsSync @($d1)
XCheck 'already the same: nothing sent' ($script:SwPuts -eq $p0)

Write-Host "`n--- status changes"
$r = Set-DeviceCondition -AssetId $d2 -Status 'Stolen' -Note 'Lost: left on the bus'
XCheck 'marked lost: Lost' ((XSw $d2) -eq 'Lost' -and $r.Sub -like '*SolarWinds: Lost.*') $r.Sub
$null = Set-DeviceCondition -AssetId $d2 -Status 'Spare' -Note 'found'
$null = Set-DeviceCondition -AssetId $d2 -Status 'Stolen' -Note 'taken from a locker'
XCheck 'marked stolen: Stolen' ((XSw $d2) -eq 'Stolen')
$null = Set-DeviceCondition -AssetId $d3 -Status 'Decommissioned' -Note 'Beyond repair'
XCheck 'decommissioned: Disposed' ((XSw $d3) -eq 'Disposed')
$p0 = $script:SwPuts
$null = Set-DeviceCondition -AssetId $d7 -Status 'Broken' -Note 'Cracked screen'
XCheck 'broken: SolarWinds not told' ($script:SwPuts -eq $p0 -and (XSw $d7) -eq 'Spare')
$null = Set-DeviceCondition -AssetId $d7 -Status 'Spare' -Note 'fixed'
$r = Set-DeviceCondition -AssetId $d4 -Status 'Decommissioned' -Note 'End of life'
XCheck 'a Hold record is left alone, and the banner says why' ((XSw $d4) -eq 'Hold' -and $r.Sub -like '*SolarWinds has it as Hold*') $r.Sub
$null = Set-DeviceCondition -AssetId $d5 -Status 'Decommissioned' -Note 'End of life'
XCheck 'found by Asset ID when the serial differs' ((XSw $d5) -eq 'Disposed')
$r = Set-DeviceCondition -AssetId $d6 -Status 'Decommissioned' -Note 'End of life'
XCheck 'not in SolarWinds: said, and not retried' ($r.Sub -like '*Not in SolarWinds*' -and -not (Get-SolarWindsPending).ContainsKey($d6)) $r.Sub

Write-Host "`n--- repairs"
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId $sid -Device $d7)
XCheck 'handed out first: Operational' ((XSw $d7) -eq 'Operational')
$p0 = $script:SwPuts
$rep = Start-Repair -AssetId $d7 -Problem 'Cracked screen'
XCheck 'sent for repair (checked in from the student): SolarWinds not told' ($script:SwPuts -eq $p0 -and (XSw $d7) -eq 'Operational')
$null = Start-RepairLoaner -RepairId $rep.Repair.Id -Loaner $d1
XCheck 'the repair loaner hand-out: not told either' ($script:SwPuts -eq $p0 -and (XSw $d1) -eq 'Spare')
$null = Invoke-RepairSwapBack -RepairId $rep.Repair.Id
XCheck 'swap back: not told' ($script:SwPuts -eq $p0)
XCheck '  and nothing quiet is left over' ($script:SolarWindsQuiet -eq 0) "$script:SolarWindsQuiet"
$null = Invoke-Return -AssetId $d7 -Note 'test'
# A repair's ID has the time to the second: not two in one second.
Start-Sleep -Milliseconds 1100
$rep2 = Start-Repair -AssetId $d7 -Problem 'Will not power on' -Warranty
XCheck 'a warranty repair: recorded as one' ([bool](Get-OpenRepair $d7) -and (Get-OpenRepair $d7).Warranty -eq $true)
$t = Request-SolarWindsSync @($d7)
XCheck '  shipped out: In Repair' ((XSw $d7) -eq 'In Repair' -and $t -like '*In Repair*') $t
$null = Complete-Repair -RepairId $rep2.Repair.Id -Outcome 'Repaired' -Then 'Spare'
XCheck '  back from repair, quietly' ((XSw $d7) -eq 'In Repair')
$null = Request-SolarWindsSync @($d7)
XCheck '  then told where it is (the flow does this for a warranty repair): Spare' ((XSw $d7) -eq 'Spare')

Write-Host "`n--- loaners"
$null = Add-LoanerToPool -AssetId $d1 -NoGoogle
XCheck 'a loaner in the pool: Spare' ((XSw $d1) -eq 'Spare')
$null = Invoke-Lend -AssetId $d1 -StudentId $sid2
XCheck 'lent: Operational' ((XSw $d1) -eq 'Operational')
$null = Invoke-LoanReturn -AssetId $d1
XCheck 'back: Spare' ((XSw $d1) -eq 'Spare')

Write-Host "`n--- when SolarWinds can't be reached"
$null = Set-DeviceCondition -AssetId $d2 -Status 'Spare' -Note 'recovered'
$script:SwFailPut = $true
$r = Set-DeviceCondition -AssetId $d7 -Status 'Decommissioned' -Note 'End of life'
XCheck 'not reached: on the waiting list, and the banner says so' ((Get-SolarWindsPending).ContainsKey($d7) -and $r.Sub -like '*SOLARWINDS NOT UPDATED*waiting list*') $r.Sub
$script:SwFailPut = $false
$lines = @(Invoke-SolarWindsPendingRetry)
XCheck 'Send waiting: sent, and off the list' ((XSw $d7) -eq 'Disposed' -and -not (Get-SolarWindsPending).ContainsKey($d7)) ($lines -join ' | ')

Write-Host "`n--- turned off"
$cfg['UpdateSolarWinds'] = $false
$p0 = $script:SwPuts
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId $sid2 -Device $d2)
XCheck 'Update SolarWinds off: nothing sent' ($script:SwPuts -eq $p0)
$cfg['UpdateSolarWinds'] = $true

Write-Host "`n--- the window (recycled, old domain)"
$null = XSwAdd 'OLD777' 'OLDDOMAINSN1' 'Operational'
$null = XSwAdd '99887' 'OLDDOMAINSN2' 'Spare'
$w = Show-SolarWindsWindow -Lines @($d2, 'OLDDOMAINSN1', '99887', 'NOSUCHSERIAL9') -Disposed -Test {
    param($u)
    XCheck 'four rows, not checked yet' ($u.Rows.Count -eq 4 -and $u.List.Items.Count -eq 4)
    & $u.DoCheck $u
    $by = @{}; foreach ($r in $u.Rows) { $by[$r.Input] = $r }
    XCheck 'Check: an old-domain serial found, to Disposed, ticked' ($by['OLDDOMAINSN1'].Asset -and $by['OLDDOMAINSN1'].New -eq 'Disposed' -and $by['OLDDOMAINSN1'].Send) $by['OLDDOMAINSN1'].Note
    XCheck '  an asset ID SolarWinds knows: found' ($by['99887'].Asset -and $by['99887'].Send) $by['99887'].Note
    XCheck '  one SolarWinds doesn''t have: not ticked, says so' (-not $by['NOSUCHSERIAL9'].Send -and $by['NOSUCHSERIAL9'].Note -like 'Not in SolarWinds*') $by['NOSUCHSERIAL9'].Note
    XCheck '  Check changed nothing' ((XSw 'OLD777') -eq 'Operational')
    & $u.DoSend $u -Yes
    XCheck 'Update ticked: Disposed in SolarWinds' ((XSw 'OLD777') -eq 'Disposed' -and (XSw '99887') -eq 'Disposed' -and (XSw $d2) -eq 'Disposed') $u.Say.Text
    $u.Mode.SelectedIndex = 0
    & $u.DoCheck $u
    $r2 = @($u.Rows | Where-Object { $_.Input -eq $d2 })[0]
    XCheck 'What the station says: back to Operational for the handed-out one' ($r2.New -eq 'Operational' -and $r2.Send) "$($r2.New) $($r2.Note)"
}
XCheck 'in the Fix menu' (@($mnuFix.DropDownItems | Where-Object { "$($_.Text)" -eq 'SolarWinds: check and update...' }).Count -eq 1)
Remove-SolarWindsSignIn
Write-Host "$script:XPass passed, $script:XFail failed"
