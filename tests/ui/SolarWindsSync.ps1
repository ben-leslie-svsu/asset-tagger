# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# SolarWinds asset status from the station (45-SolarWindsSync.ps1): the
# status rules, hand-out / check-in / status changes, repairs (quiet unless a
# warranty shipment), loaners, the waiting list, records left alone, site and
# service date, the sites window, and the check-and-update window. SolarWinds is replaced by a made-up list here:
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
    $script:SwStore["$script:SwNextId"] = [pscustomobject]@{ id = $script:SwNextId; name = $AssetId; asset_id = $AssetId; serial_number = $Serial; status = [pscustomobject]@{ name = $Status }; asset_type = [pscustomobject]@{ name = 'Chromebook' }; model = 'Test model'; site = [pscustomobject]@{ name = 'Old Site' }; custom_fields_values = @([pscustomobject]@{ name = 'Service Date'; value = 'Jan 05, 2024' }); tags = @() }
    return "$script:SwNextId"
}
function XSwRec([string]$AssetId) { foreach ($r in $script:SwStore.Values) { if ($r.asset_id -eq $AssetId) { return $r } }; return $null }
function XSwDate([string]$AssetId) { $r = XSwRec $AssetId; if ($r) { return [string]@($r.custom_fields_values)[0].value }; return '' }
$script:XToday = [DateTime]::Today.ToString('MMM dd, yyyy', [System.Globalization.CultureInfo]::InvariantCulture)
function XSwTags([string]$AssetId) { $r = XSwRec $AssetId; if ($r) { return (@(@($r.tags) | ForEach-Object { $_.name }) -join ', ') }; return '' }
$script:XLostTag = [DateTime]::Today.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
function XSw([string]$AssetId) { foreach ($r in $script:SwStore.Values) { if ($r.asset_id -eq $AssetId) { return $r.status.name } }; return $null }
function Invoke-SolarWindsRequest {
    param([string]$Method = 'Get', [string]$Path, $Body = $null, [string]$Token = '', [string]$Api = '')
    if ($Method -eq 'Get' -and $Path -match '^/other_assets\.json\?serial_number=(.+)$') { $v = [Uri]::UnescapeDataString($Matches[1]); return ,@($script:SwStore.Values | Where-Object { $_.serial_number -eq $v }) }
    if ($Method -eq 'Get' -and $Path -match '^/other_assets\.json\?asset_id=(.+)$') { $v = [Uri]::UnescapeDataString($Matches[1]); return ,@($script:SwStore.Values | Where-Object { $_.asset_id -eq $v }) }
    if ($Method -eq 'Get' -and $Path -like '/sites.json*') { return ,@([pscustomobject]@{ name = 'AMHS' }, [pscustomobject]@{ name = 'Fisher Elementary' }) }
    if ($Method -eq 'Get') { return ,@($script:SwStore.Values | Select-Object -First 1) }
    if ($Method -eq 'Put' -and $Path -match '^/other_assets/(\d+)\.json$') {
        if ($script:SwFailPut) { throw 'Could not reach SolarWinds: test outage.' }
        $script:SwPuts++
        $r = $script:SwStore[$Matches[1]]
        $script:SwLastBody = $Body.other_asset
        if ($Body.other_asset.status) { $r.status = [pscustomobject]@{ name = [string]$Body.other_asset.status.name } }
        if ($Body.other_asset.site) { $r.site = [pscustomobject]@{ name = [string]$Body.other_asset.site.name } }
        if ($Body.other_asset.custom_fields_values) { foreach ($c in @($Body.other_asset.custom_fields_values.custom_fields_value)) { if ($c.name -eq 'Service Date') { $r.custom_fields_values = @([pscustomobject]@{ name = 'Service Date'; value = [string]$c.value }) } } }
        if ($null -ne $Body.other_asset.tag_list) { throw 'tag_list would replace every tag: never sent' }
        $tl = @(@($r.tags) | ForEach-Object { $_.name })
        if ($Body.other_asset.add_to_tag_list) { foreach ($g in ("$($Body.other_asset.add_to_tag_list)" -split ',')) { if ($g.Trim() -and $tl -notcontains $g.Trim()) { $tl += $g.Trim() } } }
        if ($Body.other_asset.remove_from_tag_list) { $rm = @("$($Body.other_asset.remove_from_tag_list)" -split ',' | ForEach-Object { $_.Trim() }); $tl = @($tl | Where-Object { $rm -notcontains $_ }) }
        $r.tags = @($tl | ForEach-Object { [pscustomobject]@{ name = $_ } })
        return $r
    }
    throw "unexpected $Method $Path"
}

$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '8' * $base.Length } else { "$($base)ZZ8" }
$sid2 = if ($base -match '^\d+$') { '9' * $base.Length } else { "$($base)ZZ9" }
$script:Roster[$sid] = 'Odo Pemberly'; $script:Roster[$sid2] = 'Quillon Marbleworth'
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) -and -not (Test-LoanerDevice $_) } | Select-Object -First 8)
XCheck 'eight free devices' ($free.Count -eq 8)
$d1, $d2, $d3, $d4, $d5, $d6, $d7, $d8 = $free
foreach ($a in $free) { $null = XSwAdd $a $script:AssignedById[$a] 'Spare' }
$holdId = $script:SwStore.Keys | Where-Object { $script:SwStore[$_].asset_id -eq $d4 }
$script:SwStore[$holdId].status = [pscustomobject]@{ name = 'Hold' }
# d5 is in SolarWinds under another serial: found by Asset ID.
$k5 = $script:SwStore.Keys | Where-Object { $script:SwStore[$_].asset_id -eq $d5 }; $script:SwStore[$k5].serial_number = 'OTHERSERIAL5'
# d6 isn't in SolarWinds at all.
$k6 = $script:SwStore.Keys | Where-Object { $script:SwStore[$_].asset_id -eq $d6 }; $script:SwStore.Remove($k6)
Save-SolarWindsSignIn -Api 'https://api.samanage.com' -Token 'made.up.token'
$cfg['UpdateSolarWinds'] = $true
# A changes file from before Site and ServiceDate.
Set-Content -LiteralPath $script:SolarWindsChangesPath -Value @('TimestampUtc,AssetID,Serial,SolarWindsId,From,To,Result,Why,Operator', '2026-12-01T10:00:00Z,OLD1,SN1,1,Spare,Operational,sent,Handed out.,tech') -Encoding UTF8
$null = Set-DeviceStaging -AssetIds @($d1) -School 'AMHS'

Write-Host "`n--- the rules"
XCheck 'a spare: Spare' ((Get-SolarWindsStatus $d1).Status -eq 'Spare')
XCheck 'not tagged here: nothing' ((Get-SolarWindsStatus 'NOTAGZZ1').Status -eq '')

Write-Host "`n--- hand-out and check-in"
$r = Invoke-Issue -Plan (Get-IssuePlan -StudentId $sid -Device $d1)
XCheck 'hand-out: Operational, and the banner says so' ((XSw $d1) -eq 'Operational' -and $r.Sub -like '*SolarWinds: Operational*') $r.Sub
XCheck '  with the site of its school and today''s service date, in one change' ((XSwRec $d1).site.name -eq 'AMHS' -and (XSwDate $d1) -eq $script:XToday -and $r.Sub -like '*site AMHS*service date*') "$((XSwRec $d1).site.name) $(XSwDate $d1) $($r.Sub)"
XCheck '  logged in solarwinds-changes.csv' (@(Import-Csv -LiteralPath $script:SolarWindsChangesPath | Where-Object { $_.AssetID -eq $d1 -and $_.To -eq 'Operational' -and $_.From -eq 'Spare' -and $_.Result -eq 'sent' -and $_.Site -eq 'AMHS' -and $_.ServiceDate -eq $script:XToday }).Count -eq 1)
XCheck '  the old changes file got the two new columns, its line kept' (@(Import-Csv -LiteralPath $script:SolarWindsChangesPath | Where-Object { $_.AssetID -eq 'OLD1' -and $_.To -eq 'Operational' -and $_.Site -eq '' }).Count -eq 1 -and (Get-Content -LiteralPath $script:SolarWindsChangesPath -TotalCount 1) -like '*,Site,ServiceDate')
$r = Invoke-Return -AssetId $d1 -Note 'test'
XCheck 'check-in: Spare (site and date already right: status only)' ((XSw $d1) -eq 'Spare' -and $r.Sub -like '*SolarWinds: Spare.*' -and -not $script:SwLastBody.site -and -not $script:SwLastBody.custom_fields_values) $r.Sub
$p0 = $script:SwPuts
$null = Request-SolarWindsSync @($d1)
XCheck 'already the same: nothing sent' ($script:SwPuts -eq $p0)

Write-Host "`n--- status changes"
$k2 = $script:SwStore.Keys | Where-Object { $script:SwStore[$_].asset_id -eq $d2 }; $script:SwStore[$k2].tags = @([pscustomobject]@{ name = 'Erate test' })
$r = Set-DeviceCondition -AssetId $d2 -Status 'Stolen' -Note 'Lost: left on the bus'
XCheck 'marked lost: Lost' ((XSw $d2) -eq 'Lost' -and $r.Sub -like '*SolarWinds: Lost*') $r.Sub
XCheck '  status only: the service date stays (Jan 05, 2024) and the site too' ((XSwDate $d2) -eq 'Jan 05, 2024' -and (XSwRec $d2).site.name -eq 'Old Site' -and -not $script:SwLastBody.site -and -not $script:SwLastBody.custom_fields_values) (XSwDate $d2)
XCheck '  only its own tag sent (add_to_tag_list), never the whole list' ($script:SwLastBody.add_to_tag_list -eq "Lost $script:XLostTag" -and -not $script:SwLastBody.tag_list)
XCheck '  tagged Lost <today>, the other tag kept' ((XSwTags $d2) -eq "Erate test, Lost $script:XLostTag" -and $r.Sub -like "*tag Lost $script:XLostTag*") "$(XSwTags $d2) | $($r.Sub)"
$p0 = $script:SwPuts
$null = Request-SolarWindsSync @($d2)
XCheck '  synced again: the tag is already there, nothing sent' ($script:SwPuts -eq $p0 -and (XSwTags $d2) -eq "Erate test, Lost $script:XLostTag")
$r = Set-DeviceCondition -AssetId $d2 -Status 'Spare' -Note 'found in the library'
XCheck 'found (recovered): Spare, and today''s service date' ((XSw $d2) -eq 'Spare' -and (XSwDate $d2) -eq $script:XToday) "$(XSw $d2) $(XSwDate $d2)"
XCheck '  the Lost tag removed, the other tag kept' ((XSwTags $d2) -eq 'Erate test' -and $r.Sub -like '*tag Lost*removed*') "$(XSwTags $d2) | $($r.Sub)"
XCheck '  logged with the tag' (@(Import-Csv -LiteralPath $script:SolarWindsChangesPath | Where-Object { $_.AssetID -eq $d2 -and $_.Why -like '*removed*' }).Count -ge 1)
$null = Set-DeviceCondition -AssetId $d2 -Status 'Stolen' -Note 'taken from a locker'
XCheck 'marked stolen: Stolen, the service date left as it was' ((XSw $d2) -eq 'Stolen' -and -not $script:SwLastBody.custom_fields_values)
XCheck '  tagged Stolen <today>' ((XSwTags $d2) -eq "Erate test, Stolen $script:XLostTag") (XSwTags $d2)
$null = Set-DeviceCondition -AssetId $d3 -Status 'Decommissioned' -Note 'Beyond repair'
XCheck 'decommissioned: Disposed' ((XSw $d3) -eq 'Disposed')
$p0 = $script:SwPuts
$null = Set-DeviceCondition -AssetId $d7 -Status 'Broken' -Note 'Cracked screen'
XCheck 'broken: the status stays, only the service date' ($script:SwPuts -eq $p0 + 1 -and (XSw $d7) -eq 'Spare' -and (XSwDate $d7) -eq $script:XToday -and -not $script:SwLastBody.status)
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

Write-Host "`n--- site, service date and the sites window"
$p0 = $script:SwPuts
$null = Set-DeviceCondition -AssetId $d8 -Status 'NotCollected' -Note 'from a test student, replaced in a bulk swap'
XCheck 'not collected (not in hand): nothing sent' ($script:SwPuts -eq $p0)
$null = Set-DeviceCondition -AssetId $d8 -Status 'Spare' -Note 'collected'
$cid = 'SWZ9'
$null = Set-Cart -Id $cid -School 'AMHS' -Name 'Test Cart SW' -Slots 4
$k8 = $script:SwStore.Keys | Where-Object { $script:SwStore[$_].asset_id -eq $d8 }
$script:SwStore[$k8].custom_fields_values = @([pscustomobject]@{ name = 'Service Date'; value = 'Jan 05, 2024' })
$c = Add-DeviceToCart -Device $d8 -CartId $cid
XCheck 'put in a cart: Operational and today''s service date' ((XSw $d8) -eq 'Operational' -and (XSwDate $d8) -eq $script:XToday -and $c.Text -like '*SolarWinds: Operational*') $c.Text
# An audit: queued, not sent while scanning; sent while idle with the audit's day.
$script:SwStore[$k8].custom_fields_values = @([pscustomobject]@{ name = 'Service Date'; value = 'Jan 05, 2024' })
# SolarWinds has another status and site: an audit leaves both.
$script:SwStore[$k8].status = [pscustomobject]@{ name = 'Broken' }; $script:SwStore[$k8].site = [pscustomobject]@{ name = 'Old Site' }
$null = Set-DeviceStaging -AssetIds @($d8) -School 'AMHS'
$p0 = $script:SwPuts
Save-CartAudit (Get-CartAudit -CartId $cid -Scanned @($d8))
$pend = Get-SolarWindsPending
XCheck 'cart audit: on the SolarWinds queue, nothing sent yet' ($pend.ContainsKey($d8) -and $pend[$d8].Message -eq 'audited' -and $script:SwPuts -eq $p0)
XCheck '  not sent during a test run without -Force' (@(Invoke-SolarWindsQueueTick).Count -eq 0 -and $script:SwPuts -eq $p0)
# Queued yesterday (the audit's day): that is the service date sent.
$yest = [DateTime]::Today.AddDays(-1)
Add-LogLines $script:SolarWindsPendingPath @("$d8,$($script:AssignedById[$d8]),pending,$($yest.AddHours(12).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)),audited")
$lines = @(Invoke-SolarWindsQueueTick -Force)
XCheck 'idle: sent, with the audit''s day as the service date, off the queue' ((XSwDate $d8) -eq $yest.ToString('MMM dd, yyyy', [System.Globalization.CultureInfo]::InvariantCulture) -and -not (Get-SolarWindsPending).ContainsKey($d8) -and $lines.Count -eq 1) "$(XSwDate $d8) | $($lines -join ' ')"
XCheck '  only the service date: status and site left as SolarWinds had them' ((XSw $d8) -eq 'Broken' -and (XSwRec $d8).site.name -eq 'Old Site' -and -not $script:SwLastBody.status -and -not $script:SwLastBody.site) "$(XSw $d8) $((XSwRec $d8).site.name)"
$null = Set-DeviceStaging -AssetIds @($d8) -School ''
$script:SwStore[$k8].status = [pscustomobject]@{ name = 'Operational' }
$cfg['UpdateSolarWinds'] = $false
XCheck 'Update SolarWinds off: audits not queued' ((Add-SolarWindsAuditQueue @($d8)) -eq 0)
$cfg['UpdateSolarWinds'] = $true
$t2 = Remove-DeviceFromCart $d8
XCheck 'taken out of the cart: Spare' ((XSw $d8) -eq 'Spare' -and $t2 -like '*SolarWinds: Spare*') $t2
XCheck 'the cart''s school is in the sites list' ((Get-SolarWindsSchoolList) -contains 'AMHS')
XCheck 'no sites saved yet: the built-in matches (Woodford)' ((Get-SolarWindsSiteMap)['Woodford Elementary'] -eq 'Woodford Hollow')
Show-SolarWindsSitesDialog -SiteNames @('AMHS', 'Fisher Elementary', 'Woodford Hollow') -Test {
    param($u)
    XCheck 'Sites: a box per school, AMHS picked' ($u.Boxes.ContainsKey('AMHS') -and [string]$u.Boxes['AMHS'].SelectedItem -eq 'AMHS' -and $u.Boxes.ContainsKey('Fisher Elementary'))
    $u.Boxes['Fisher Elementary'].SelectedIndex = 0
    XCheck '  saved' ((& $u.DoSave $u) -and (Test-Path -LiteralPath $script:SolarWindsSitesPath)) $u.Say.Text
}
$m = Get-SolarWindsSiteMap
XCheck '  AMHS kept, Fisher left alone' ($m['AMHS'] -eq 'AMHS' -and -not $m.ContainsKey('Fisher Elementary'))
$null = Set-DeviceStaging -AssetIds @($d8) -School 'Fisher Elementary'
$row = Get-SolarWindsPlanRow -Value $d8 -Touch
XCheck 'a school with no site: site left alone, and why' (-not $row.SetSite -and $row.Why -like '*no SolarWinds site for Fisher Elementary*') $row.Why
XCheck 'the site names come from SolarWinds' ((@(Get-SolarWindsSiteNames) -join ',') -eq 'AMHS,Fisher Elementary')
XCheck 'SolarWinds'' date read back' ((ConvertFrom-SolarWindsDate 'Dec 03, 2026') -eq [DateTime]'2026-12-03' -and $null -eq (ConvertFrom-SolarWindsDate ''))
Write-Host "`n--- the window (recycled, old domain)"
$null = XSwAdd 'OLD777' 'OLDDOMAINSN1' 'Operational'
$null = XSwAdd '99887' 'OLDDOMAINSN2' 'Spare'
$w = Show-SolarWindsWindow -Lines @($d2, 'OLDDOMAINSN1', '99887', 'NOSUCHSERIAL9') -Disposed -Test {
    param($u)
    XCheck 'four rows, not checked yet' ($u.Rows.Count -eq 4 -and $u.List.Items.Count -eq 4)
    & $u.DoCheck $u
    $by = @{}; foreach ($r in $u.Rows) { $by[$r.Input] = $r }
    XCheck 'Check: an old-domain serial found, to Disposed and today''s date, ticked' ($by['OLDDOMAINSN1'].Asset -and $by['OLDDOMAINSN1'].New -eq 'Disposed' -and $by['OLDDOMAINSN1'].Send -and $by['OLDDOMAINSN1'].Will -like 'Disposed, service date *' -and $u.Date.Checked) $by['OLDDOMAINSN1'].Will
    XCheck '  an asset ID SolarWinds knows: found' ($by['99887'].Asset -and $by['99887'].Send) $by['99887'].Note
    XCheck '  one SolarWinds doesn''t have: not ticked, says so' (-not $by['NOSUCHSERIAL9'].Send -and $by['NOSUCHSERIAL9'].Note -like 'Not in SolarWinds*') $by['NOSUCHSERIAL9'].Note
    XCheck '  Check changed nothing' ((XSw 'OLD777') -eq 'Operational')
    & $u.DoSend $u -Yes
    XCheck 'Update ticked: Disposed in SolarWinds' ((XSw 'OLD777') -eq 'Disposed' -and (XSw '99887') -eq 'Disposed' -and (XSw $d2) -eq 'Disposed') $u.Say.Text
    $u.Date.Checked = $false
    $u.Mode.SelectedIndex = 0
    & $u.DoCheck $u
    $r2 = @($u.Rows | Where-Object { $_.Input -eq $d2 })[0]
    XCheck 'What the station says, no date: back to Operational for the handed-out one' ($r2.New -eq 'Operational' -and $r2.Send -and $r2.Will -eq 'Operational') "$($r2.Will) $($r2.Note)"
}
Show-SolarWindsDialog -Test { param($ui) XCheck 'the sign-in window has Sites...' ($ui.Sites -and $ui.Sites.Text -eq 'Sites...') }
XCheck 'in the Fix menu' (@($mnuFix.DropDownItems | Where-Object { "$($_.Text)" -eq 'SolarWinds: check and update...' }).Count -eq 1)
Remove-SolarWindsSignIn
Write-Host "$script:XPass passed, $script:XFail failed"
