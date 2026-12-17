# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# More auditing and reporting, built on the touches (24-Audit.ps1):
#   - Audit schedule: when each cart and school was last checked, and what's
#     due (every AuditEveryDays, 90). Check cart on Manage > Carts is saved
#     now (data\cart-audits.csv) and each device found gets an Audited touch.
#   - Suspected missing: devices nobody has touched, scanned or seen online
#     (Google or Jamf) in MissingDays (60).
#   - Compare two audits: what disappeared, what appeared, what changed.
#   - Inventory summary: counts by school and status, per device type.
# Nothing here changes Google or Jamf. Not run on its own.

$script:CartAuditsPath = Join-Path (Split-Path -Parent $script:AssignPath) 'cart-audits.csv'
$script:CartAuditsHeader = 'TimestampUtc,CartID,Present,Missing,Wrong,Loose,Unknown,Operator'

# ---------------------------------------------------------------- cart audits

function Save-CartAudit($Audit) {
    # Check cart's result, saved: a line in cart-audits.csv and an Audited
    # touch for each device found in its cart.
    $c = $Audit.Cart
    if (-not [IO.File]::Exists($script:CartAuditsPath)) { Set-Content -LiteralPath $script:CartAuditsPath -Value $script:CartAuditsHeader -Encoding UTF8 }
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
    $f = @($now, $c.Id, @($Audit.Present).Count, @($Audit.Missing).Count, @($Audit.Wrong).Count, @($Audit.Loose).Count, @($Audit.Unknown).Count, $script:OperatorName)
    Add-LogLines $script:CartAuditsPath @((($f | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    foreach ($p in @($Audit.Present) + @($Audit.Wrong) + @($Audit.Loose)) {
        try { $null = Add-MaintenanceRow -AssetId $p.AssetId -Serial ([string]$script:AssignedById[$p.AssetId]) -Type 'Audited' -Notes "cart $($c.Id)" } catch { }
    }
    # SolarWinds' service date: queued, sent while idle (45-SolarWindsSync.ps1).
    if (${function:Add-SolarWindsAuditQueue}) { try { $null = Add-SolarWindsAuditQueue @(@($Audit.Present) + @($Audit.Wrong) + @($Audit.Loose) | ForEach-Object { [string]$_.AssetId }) } catch { } }
}

function Get-CartAuditLog {
    # Cart ID -> its last check: @{ At; Present; Missing; By }.
    $map = @{}
    if (-not [IO.File]::Exists($script:CartAuditsPath)) { return $map }
    foreach ($r in @(Import-CsvFile $script:CartAuditsPath)) {
        $map["$($r.CartID)"] = @{ At = "$($r.TimestampUtc)"; Present = [int]"0$($r.Present)"; Missing = [int]"0$($r.Missing)"; By = "$($r.Operator)" }
    }
    return $map
}

# ---------------------------------------------------------------- last touches

function Get-LastTouches {
    # Asset ID -> @{ Touch (UTC text); What; Audit (UTC text) }: the last time
    # the station recorded anything for it, and the last audit scan.
    $map = @{}
    foreach ($t in @(Get-TouchRows)) {
        $a = "$($t.AssetId)"; if (-not $a) { continue }
        if (-not $map.ContainsKey($a)) { $map[$a] = @{ Touch = ''; What = ''; Audit = '' } }
        $m = $map[$a]
        if ("$($t.When)" -gt $m.Touch) { $m.Touch = "$($t.When)"; $m.What = "$($t.What)" }
        if ($t.Kind -eq 'Audit' -and "$($t.When)" -gt $m.Audit) { $m.Audit = "$($t.When)" }
    }
    return $map
}

function ConvertFrom-UtcText([string]$s) {
    $x = [datetime]::MinValue
    if ([datetime]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$x)) { return $x }
    return $null
}

function Get-DeviceStateName([string]$AssetId) {
    # One word for the inventory: the condition, else Handed out, In a cart, Spare.
    $c = Get-DeviceCondition $AssetId
    if ($c -and $c.Status) { return [string]$c.Status }
    if ($script:IssuedByAsset.ContainsKey($AssetId)) { return 'HandedOut' }
    if (Get-DeviceCart $AssetId) { return 'InCart' }
    return 'Spare'
}

# ---------------------------------------------------------------- audit schedule

function Get-AuditScheduleRows {
    <#
        Manage > Reports > Audit schedule: a row per cart (its last Check
        cart), then a row per school (how many of its devices were audited
        in the last -Days). Status Due or OK. Changes nothing.
    #>
    param([int]$Days = 0, [datetime]$Now = [DateTime]::UtcNow)
    if ($Days -le 0) { $Days = [int]$cfg.AuditEveryDays }
    if ($Days -le 0) { $Days = 90 }
    $cut = $Now.AddDays(-$Days)
    $out = New-Object System.Collections.ArrayList
    $log = Get-CartAuditLog
    foreach ($c in @($script:Carts.Values)) {
        $n = @(Get-CartDevices $c.Id).Count
        $l = $log[[string]$c.Id]
        $at = if ($l) { ConvertFrom-UtcText $l.At } else { $null }
        $due = (-not $at) -or ($at -lt $cut)
        $issue = if ($l) { "Last checked $(Format-ReportDate $l.At) by $($l.By): $($l.Present) in place, $($l.Missing) missing." } else { 'Never checked (Manage > Carts > Check cart).' }
        [void]$out.Add(@{ AssetId = ''; Serial = ''; Status = $(if ($due) { 'Cart: due' } else { 'Cart: OK' }); Model = ''; OU = [string]$c.School; Location = "$($c.Name) ($($c.Id))"
                          User = "$n devices"; LastSync = $(if ($at) { $at.ToString('yyyy-MM-dd') } else { '' }); UpdatesTo = $(if ($at) { "$([int]($Now - $at).TotalDays) days ago" } else { 'never' })
                          Issue = $issue; Sort = "0|$(if ($due) { 0 } else { 1 })|$($c.Id)" })
    }
    $touch = Get-LastTouches
    $bySchool = @{}
    foreach ($a in @($script:AssignedById.Keys)) {
        $st = Get-DeviceStateName ([string]$a)
        if ($st -in 'Decommissioned', 'Stolen') { continue }
        $sch = Get-DeviceSchool ([string]$a); if (-not "$sch".Trim()) { $sch = '(No school)' }
        if (-not $bySchool.ContainsKey($sch)) { $bySchool[$sch] = @{ Total = 0; Audited = 0; Last = '' } }
        $b = $bySchool[$sch]; $b.Total++
        $t = $touch[[string]$a]
        if ($t -and $t.Audit) {
            if ($t.Audit -gt $b.Last) { $b.Last = $t.Audit }
            $w = ConvertFrom-UtcText $t.Audit
            if ($w -and $w -ge $cut) { $b.Audited++ }
        }
    }
    foreach ($sch in @($bySchool.Keys | Sort-Object)) {
        $b = $bySchool[$sch]
        $pc = if ($b.Total) { [int][Math]::Floor(100 * $b.Audited / $b.Total) } else { 0 }
        $due = $pc -lt 90
        [void]$out.Add(@{ AssetId = ''; Serial = ''; Status = $(if ($due) { 'School: due' } else { 'School: OK' }); Model = ''; OU = $sch; Location = $sch
                          User = "$($b.Total) devices"; LastSync = $(if ($b.Last) { (ConvertFrom-UtcText $b.Last).ToString('yyyy-MM-dd') } else { '' }); UpdatesTo = "$pc% audited"
                          Issue = "$($b.Audited) of $($b.Total) devices audited in the last $Days days (due below 90%)."; Sort = "1|$(if ($due) { 0 } else { 1 })|$sch" })
    }
    return @($out | Sort-Object { $_.Sort })
}

# ---------------------------------------------------------------- suspected missing

function Get-SuspectedMissingRows {
    <#
        Manage > Reports > Suspected missing: devices (not decommissioned or
        stolen) with no station touch, no audit scan and nothing from Google
        or Jamf in -Days (MissingDays, 60). Google: the saved copy's last
        sync; Jamf: its saved copy's last check-in. Changes nothing.
    #>
    param($Cache = $null, [int]$Days = 0, [datetime]$Now = [DateTime]::UtcNow)
    if ($Days -le 0) { $Days = [int]$cfg.MissingDays }
    if ($Days -le 0) { $Days = 60 }
    $cut = $Now.AddDays(-$Days)
    $google = @{}
    if ($Cache) { foreach ($d in @($Cache.Devices)) { if ($d.Serial) { $google[(ConvertTo-SerialKey $d.Serial)] = $d } } }
    $jamf = @{}
    $jc = if (${function:Read-JamfDeviceCopy}) { Read-JamfDeviceCopy } else { $null }
    if ($jc) { foreach ($d in @($jc.Devices)) { if ("$($d.Serial)") { $jamf[(ConvertTo-SerialKey "$($d.Serial)")] = $d } } }
    $touch = Get-LastTouches
    $out = New-Object System.Collections.ArrayList
    foreach ($a in @($script:AssignedById.Keys)) {
        $a = [string]$a
        $st = Get-DeviceStateName $a
        if ($st -in 'Decommissioned', 'Stolen') { continue }
        $t = $touch[$a]
        $tw = if ($t) { ConvertFrom-UtcText $t.Touch } else { $null }
        if ($tw -and $tw -ge $cut) { continue }
        $sn = [string]$script:AssignedById[$a]; $k = ConvertTo-SerialKey $sn
        $g = $google[$k]; $j = $jamf[$k]
        $seen = $null; $src = ''
        if ($g) { $seen = ConvertFrom-UtcText "$($g.LastSync)"; $src = 'Google' } elseif ($j) { $seen = ConvertFrom-UtcText "$($j.LastSeen)"; $src = 'Jamf' }
        if ($seen -and $seen -ge $cut) { continue }
        $parts = @()
        $parts += if ($tw) { "Last at the station $($tw.ToString('yyyy-MM-dd')) ($($t.What))." } else { 'Nothing at the station.' }
        $parts += if ($t -and $t.Audit) { "Last audited $((ConvertFrom-UtcText $t.Audit).ToString('yyyy-MM-dd'))." } else { 'Never audited.' }
        $parts += if ($seen) { "$src last heard from it $($seen.ToString('yyyy-MM-dd'))." } elseif ($src) { "$src has never heard from it." } else { 'Not in the Google or Jamf copy.' }
        $where = switch ($st) {
            'HandedOut' { "Handed out to $($script:IssuedByAsset[$a].Name) ($($script:IssuedByAsset[$a].StudentId))" }
            'InCart' { "In $(Format-DeviceCart $a)" }
            default { Get-ConditionLabel $st }
        }
        $last = @(@($tw, $seen) | Where-Object { $_ } | Sort-Object -Descending)
        [void]$out.Add(@{ AssetId = $a; Serial = $sn; Status = $where; Model = $(if ($g) { [string]$g.Model } elseif ($j) { [string]$j.Model } else { '' })
                          OU = $(if ($g) { [string]$g.OU } else { '' }); Location = [string](Get-DeviceSchool $a)
                          User = $(if ($st -eq 'HandedOut') { [string]$script:IssuedByAsset[$a].StudentId } else { '' })
                          LastSync = $(if ($last.Count) { $last[0].ToString('yyyy-MM-dd') } else { 'never' }); UpdatesTo = $(if ($g) { [string]$g.AutoUpdateThrough } else { '' })
                          Issue = ($parts -join ' '); Sort = $(if ($last.Count) { $last[0].ToString('o') } else { '0' }) })
    }
    return @($out | Sort-Object { $_.Sort }, { $_.AssetId })
}

# ---------------------------------------------------------------- compare two audits

function Compare-Audits([string]$Before, [string]$After) {
    # Two saved audits: @{ Gone (in the first, not the second); New; Changed
    # (status, OU or flags differ); Same }. Each row @{ Key; AssetId; Serial; A; B; Text }.
    $read = {
        param($p)
        $m = [ordered]@{}
        foreach ($r in @(Import-CsvFile $p)) {
            $a = "$($r.AssetID)".Trim(); $s = "$($r.Serial)".Trim()
            $k = if ($a) { "A|$a" } else { "S|$($s.ToUpperInvariant())" }
            $m[$k] = $r
        }
        $m
    }
    $x = & $read $Before; $y = & $read $After
    $show = { param($r) "$(if ("$($r.AssetID)") { $r.AssetID } else { $r.Serial })" }
    $gone = @(); $new = @(); $chg = @(); $same = 0
    foreach ($k in $x.Keys) {
        $a = $x[$k]
        if (-not $y.Contains($k)) { $gone += @{ Key = $k; AssetId = "$($a.AssetID)"; Serial = "$($a.Serial)"; A = $a; B = $null; Text = "$(& $show $a): $($a.AtStation)$(if ("$($a.Flags)") { "; $($a.Flags)" })" }; continue }
        $b = $y[$k]
        $d = @()
        foreach ($f in 'AtStation', 'GoogleStatus', 'OU', 'Flags') { if ("$($a.$f)".Trim() -ne "$($b.$f)".Trim()) { $d += "$f '$("$($a.$f)".Trim())' -> '$("$($b.$f)".Trim())'" } }
        if ($d.Count) { $chg += @{ Key = $k; AssetId = "$($b.AssetID)"; Serial = "$($b.Serial)"; A = $a; B = $b; Text = "$(& $show $b): $($d -join '; ')" } } else { $same++ }
    }
    foreach ($k in $y.Keys) { if (-not $x.Contains($k)) { $b = $y[$k]; $new += @{ Key = $k; AssetId = "$($b.AssetID)"; Serial = "$($b.Serial)"; A = $null; B = $b; Text = "$(& $show $b): $($b.AtStation)$(if ("$($b.Flags)") { "; $($b.Flags)" })" } } }
    return @{ Gone = $gone; New = $new; Changed = $chg; Same = $same }
}

function Export-AuditComparePage([string]$Before, [string]$After) {
    $c = Compare-Audits $Before $After
    $h = { param($s) [System.Net.WebUtility]::HtmlEncode("$s") }
    $nm = { param($p) [IO.Path]::GetFileNameWithoutExtension($p) -replace '^audit-', '' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("<!DOCTYPE html><html lang=`"en`"><head><meta charset=`"utf-8`"><title>Audits compared</title><style>")
    [void]$sb.AppendLine((Get-ReportCss)); [void]$sb.AppendLine('h2 { font-size: 16px; margin: 22px 0 6px; }</style></head><body>')
    [void]$sb.AppendLine("<h1>Audits compared</h1><div class=`"sub`">$(& $h (& $nm $Before)) then $(& $h (& $nm $After)): $(@($c.Gone).Count) not found the second time, $(@($c.New).Count) new, $(@($c.Changed).Count) changed, $($c.Same) the same.</div>")
    foreach ($sec in @(@('Not found the second time', $c.Gone), @('New the second time', $c.New), @('Changed', $c.Changed))) {
        [void]$sb.AppendLine("<h2>$(& $h $sec[0]) ($(@($sec[1]).Count))</h2>")
        if (-not @($sec[1]).Count) { [void]$sb.AppendLine('<p>None.</p>'); continue }
        [void]$sb.AppendLine('<table><tr><th>Asset</th><th>Serial</th><th>Details</th></tr>')
        foreach ($e in @($sec[1])) { [void]$sb.AppendLine("<tr><td class=`"mono`">$(& $h $e.AssetId)</td><td class=`"mono`">$(& $h $e.Serial)</td><td>$(& $h $e.Text)</td></tr>") }
        [void]$sb.AppendLine('</table>')
    }
    [void]$sb.AppendLine('</body></html>')
    $path = Join-Path (Get-ReportsFolder) ("audits-compared-{0}.html" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    [IO.File]::WriteAllText($path, $sb.ToString(), (New-Object Text.UTF8Encoding($true)))
    return $path
}

function Show-AuditCompare {
    # Pick two saved audits (older first), then open the comparison page.
    # -Test gets the built window, never shown.
    param($Owner = $null, [scriptblock]$Test = $null)
    $list = @(Get-SavedAudits)
    if ($list.Count -lt 2) { Set-Status 'COMPARE AUDITS' 'There need to be two saved audits to compare (Audit devices saves each one).' 'info'; return $null }
    $dlg = New-SmallDialog 'Compare two audits' 560 220
    $null = Add-DialogControl $dlg 'Label' '' 'Pick two saved audits of the same place. The page lists what wasn''t found the second time, what''s new, and what changed.' 14 12 532 36
    $null = Add-DialogControl $dlg 'Label' '' 'First' 14 59 60 20
    $cA = Add-DialogControl $dlg 'ComboBox' 'cboAuditA' '' 80 56 466 24
    $null = Add-DialogControl $dlg 'Label' '' 'Then' 14 93 60 20
    $cB = Add-DialogControl $dlg 'ComboBox' 'cboAuditB' '' 80 90 466 24
    foreach ($cb in @($cA, $cB)) { $cb.DropDownStyle = 'DropDownList'; foreach ($a in $list) { [void]$cb.Items.Add("$($a.When.ToString('ddd d MMM yyyy, h:mm tt')) - $($a.Devices) devices, $($a.Flagged) flagged") } }
    $cA.SelectedIndex = 1; $cB.SelectedIndex = 0
    $ok = Add-DialogControl $dlg 'Button' 'btnCompare' 'Compare' 338 140 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 446 140 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    try {
        $res = if ($Test) { $null = $dlg.Handle; & $Test $dlg } else { $dlg.ShowDialog($(if ($Owner) { $Owner } else { $form })) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        if ($cA.SelectedIndex -eq $cB.SelectedIndex) { Set-Status 'COMPARE AUDITS' 'Pick two different audits.' 'info'; return $null }
        $p1 = $list[$cA.SelectedIndex].Path; $p2 = $list[$cB.SelectedIndex].Path
        $path = Export-AuditComparePage $p1 $p2
        if (-not $script:UiTest) { Start-Process $path }
        return $path
    } finally { $dlg.Dispose() }
}

# ---------------------------------------------------------------- inventory summary

$script:InventoryColumns = [ordered]@{ HandedOut = 'Handed out'; InCart = 'In a cart'; Spare = 'Spare'; NotCollected = 'Not collected'; InRepair = 'In repair'; Broken = 'Broken'; Stolen = 'Stolen'; Decommissioned = 'Decommissioned' }

function Get-InventorySummary {
    # Type -> school -> state -> count, for every tagged device.
    $sum = [ordered]@{}
    foreach ($a in @($script:AssignedById.Keys)) {
        $a = [string]$a
        $ty = [string](Get-DeviceType $a); if (-not $ty) { $ty = 'Other' }
        $sch = [string](Get-DeviceSchool $a); if (-not $sch.Trim()) { $sch = '(No school)' }
        $st = Get-DeviceStateName $a
        if (-not $script:InventoryColumns.Contains($st)) { $st = 'Spare' }
        if (-not $sum.Contains($ty)) { $sum[$ty] = @{} }
        if (-not $sum[$ty].ContainsKey($sch)) { $sum[$ty][$sch] = @{} }
        $sum[$ty][$sch][$st] = 1 + [int]$sum[$ty][$sch][$st]
    }
    return $sum
}

function Export-InventoryPage {
    # A page: per device type, a row per school, a column per status, totals.
    $sum = Get-InventorySummary
    $h = { param($s) [System.Net.WebUtility]::HtmlEncode("$s") }
    $cols = @($script:InventoryColumns.Keys)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Inventory summary</title><style>')
    [void]$sb.AppendLine((Get-ReportCss)); [void]$sb.AppendLine('h2 { font-size: 16px; margin: 22px 0 6px; } td.n, th.n { text-align: right; } tr.total td { font-weight: 600; border-top: 2px solid #999; } td.zero { color: #b00; }</style></head><body>')
    [void]$sb.AppendLine("<h1>Inventory summary</h1><div class=`"sub`">Every tagged device, by school and status, as of $((Get-Date).ToString('yyyy-MM-dd HH:mm')). A school with no spares is shown in red.</div>")
    foreach ($ty in @($sum.Keys | Sort-Object)) {
        $heads = (@($cols | ForEach-Object { '<th class="n">{0}</th>' -f (& $h $script:InventoryColumns[$_]) }) -join '')
        [void]$sb.AppendLine(('<h2>{0}</h2><table><tr><th>School</th>{1}<th class="n">Total</th></tr>' -f (& $h $ty), $heads))
        $tot = @{}; $all = 0
        foreach ($sch in @($sum[$ty].Keys | Sort-Object)) {
            $r = $sum[$ty][$sch]; $n = 0
            $cells = foreach ($c in $cols) { $v = [int]$r[$c]; $n += $v; $tot[$c] = $v + [int]$tot[$c]; $z = if ($c -eq 'Spare' -and $v -eq 0) { ' zero' } else { '' }; '<td class="n{0}">{1}</td>' -f $z, $v }
            $all += $n
            [void]$sb.AppendLine("<tr><td>$(& $h $sch)</td>$($cells -join '')<td class=`"n`">$n</td></tr>")
        }
        $foot = (@($cols | ForEach-Object { '<td class="n">{0}</td>' -f [int]$tot[$_] }) -join '')
        [void]$sb.AppendLine(('<tr class="total"><td>All schools</td>{0}<td class="n">{1}</td></tr></table>' -f $foot, $all))
    }
    [void]$sb.AppendLine('</body></html>')
    $path = Join-Path (Get-ReportsFolder) ("inventory-summary-{0}.html" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    [IO.File]::WriteAllText($path, $sb.ToString(), (New-Object Text.UTF8Encoding($true)))
    return $path
}

function Invoke-InventoryPage {
    try { $p = Export-InventoryPage; if (-not $script:UiTest) { Start-Process $p }; Set-Status 'INVENTORY SUMMARY' "Opened in your browser ($([IO.Path]::GetFileName($p)))." 'ok'; return $p }
    catch { Set-Status 'NOT MADE' "$($_.Exception.Message)" 'error' }
}
