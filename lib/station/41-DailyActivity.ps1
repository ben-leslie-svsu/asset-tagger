# Reports > Daily activity: everything that came in and went out on a day (or
# a few days) - hand-outs, check-ins (with swaps and their reasons), status
# changes (not collected, lost, stolen, in repair...) and maintenance - with
# counts by school. A page for the browser and a CSV beside it, both in
# data\reports. Read from the station's own logs; nothing is sent anywhere.

$script:DailyKinds = [ordered]@{ HandOut = 'Hand-outs'; CheckIn = 'Check-ins'; Swap = 'of them swaps'; Status = 'Status changes'; Maintenance = 'Maintenance' }

function ConvertTo-DailyLocal([string]$Utc) {
    # A log's UTC time as local time, or $null.
    $t = [DateTime]::MinValue
    if (-not [DateTime]::TryParse("$Utc", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$t)) { return $null }
    return [DateTime]::SpecifyKind($t, [DateTimeKind]::Utc).ToLocalTime()
}

function Get-DailyActivityRows {
    <#
        Each event From..To (local dates, both included), oldest first:
        @{ When (local DateTime); Utc; Kind (HandOut, CheckIn, Status,
        Maintenance); What; AssetId; Serial; StudentId; Student; School;
        Detail; By; Swap }. Changes nothing.
    #>
    param([datetime]$From, [datetime]$To)
    $lo = $From.Date; $hi = $To.Date.AddDays(1)
    $in = { param($u) $l = ConvertTo-DailyLocal $u; if ($l -and $l -ge $lo -and $l -lt $hi) { $l } else { $null } }
    $read = { param($p) if ($p -and (Test-Path -LiteralPath $p)) { @(Import-CsvFile $p) } else { @() } }
    # Where each device was, from device-places.csv: the row written with the
    # hand-out or check-in (same asset, same action, within a minute).
    $places = @{}
    foreach ($r in (& $read $script:PlacesPath)) {
        $k = "$($r.AssetID)|$($r.Action)"
        if (-not $places.ContainsKey($k)) { $places[$k] = New-Object System.Collections.ArrayList }
        [void]$places[$k].Add($r)
    }
    $schoolAt = {
        param($a, $act, $l)
        $k = "$a|$act"
        if (-not $places.ContainsKey($k)) { return '' }
        $best = ''; $gap = 61
        foreach ($p in $places[$k]) { $pl = ConvertTo-DailyLocal $p.TimestampUtc; if (-not $pl) { continue }; $s = [Math]::Abs(($pl - $l).TotalSeconds); if ($s -lt $gap) { $gap = $s; $best = "$($p.School)" } }
        return $best
    }
    $who = { param($id, $name) if (-not "$id") { '' } elseif ($script:Roster -and $script:Roster.ContainsKey("$id")) { "$($script:Roster["$id"])" } else { "$name" } }
    $out = New-Object System.Collections.ArrayList
    foreach ($r in (& $read $script:IssuePath)) {
        $act = "$($r.Action)"
        if ($act -ne 'Issued' -and $act -ne 'Returned') { continue }
        $l = & $in $r.TimestampUtc
        if (-not $l) { continue }
        $e = @{ When = $l; Utc = "$($r.TimestampUtc)"; AssetId = "$($r.AssetID)"; Serial = "$($r.Serial)"; StudentId = "$($r.StudentID)"; Student = (& $who $r.StudentID $r.StudentName)
                School = (& $schoolAt $r.AssetID $act $l); By = "$($r.Operator)"; Swap = $false }
        if ($act -eq 'Issued') {
            $e.Kind = 'HandOut'; $e.What = 'Handed out'
            $n = "$($r.Notes)"
            $e.Detail = $n
        } else {
            $e.Kind = 'CheckIn'; $e.What = 'Checked in'
            $e.Detail = Get-ReturnReasonText "$($r.AssetID)" "$($r.TimestampUtc)" "$($r.Notes)"
            $e.Swap = [bool]($e.Detail -like 'Swapped for*')
        }
        [void]$out.Add($e)
    }
    foreach ($r in (& $read $script:ConditionPath)) {
        $l = & $in $r.TimestampUtc
        if (-not $l) { continue }
        $st = "$($r.Status)"
        $what = if ($st) { "Marked $(Get-ConditionLabel $st)" } else { 'Back in service' }
        $sch = Get-DeviceSchool "$($r.AssetID)"
        [void]$out.Add(@{ When = $l; Utc = "$($r.TimestampUtc)"; Kind = 'Status'; What = $what; AssetId = "$($r.AssetID)"; Serial = "$($r.Serial)"; StudentId = ''; Student = ''
                          School = "$sch"; Detail = "$($r.Notes)"; By = "$($r.Operator)"; Swap = $false })
    }
    $tix = if (${function:Get-MaintenanceTickets}) { Get-MaintenanceTickets } else { @{} }
    foreach ($r in (& $read $script:MaintenancePath)) {
        if ("$($r.Type)" -eq 'Audited') { continue }
        $l = & $in $r.TimestampUtc
        if (-not $l) { continue }
        [void]$out.Add(@{ When = $l; Utc = "$($r.TimestampUtc)"; Kind = 'Maintenance'; What = "$($r.Type)"; AssetId = "$($r.AssetID)"; Serial = "$($r.Serial)"; StudentId = ''; Student = ''
                          School = "$(Get-DeviceSchool "$($r.AssetID)")"; Detail = "$($r.Notes)"; By = "$($r.Operator)"; Swap = $false; Ticket = "$($tix[(Get-MaintenanceTicketKey "$($r.TimestampUtc)" "$($r.AssetID)" "$($r.Serial)" "$($r.Type)")])" })
    }
    return @($out | Sort-Object @{ Expression = { $_.When } })
}

function Get-DailyActivityCounts($Rows) {
    # School -> kind -> count (Swap counted with the check-ins it is one of).
    $c = [ordered]@{}
    foreach ($r in @($Rows)) {
        $s = if ("$($r.School)".Trim()) { "$($r.School)" } else { '(No school)' }
        if (-not $c.Contains($s)) { $c[$s] = @{} }
        $c[$s][$r.Kind] = 1 + [int]$c[$s][$r.Kind]
        if ($r.Swap) { $c[$s]['Swap'] = 1 + [int]$c[$s]['Swap'] }
    }
    return $c
}

function Export-DailyActivity {
    <#
        The page and the CSV for From..To. Returns @{ Path; Csv; Rows; HandOut;
        CheckIn; Swap; Status; Maintenance }.
    #>
    param([datetime]$From, [datetime]$To)
    $rows = @(Get-DailyActivityRows -From $From -To $To)
    $cnt = Get-DailyActivityCounts $rows
    $tot = @{}; foreach ($k in @($script:DailyKinds.Keys)) { $tot[$k] = 0 }
    foreach ($s in $cnt.Keys) { foreach ($k in @($script:DailyKinds.Keys)) { $tot[$k] += [int]$cnt[$s][$k] } }
    $h = { param($s) ConvertTo-HtmlText ([string]$s) }
    $one = ($From.Date -eq $To.Date)
    $span = if ($one) { $From.ToString('dddd yyyy-MM-dd') } else { "$($From.ToString('yyyy-MM-dd')) to $($To.ToString('yyyy-MM-dd'))" }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $name = if ($one) { "daily-activity-$($From.ToString('yyyy-MM-dd'))-$stamp" } else { "daily-activity-$($From.ToString('yyyy-MM-dd'))-to-$($To.ToString('yyyy-MM-dd'))-$stamp" }
    $dir = Get-ReportsFolder
    $csv = Join-Path $dir "$name.csv"
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('Date,Time,Kind,What,AssetID,Serial,StudentID,Student,School,Detail,Ticket,TicketLink,By')
    foreach ($r in $rows) {
        [void]$lines.Add((@($r.When.ToString('yyyy-MM-dd'), $r.When.ToString('HH:mm'), $script:DailyKinds[$r.Kind], $r.What, $r.AssetId, $r.Serial, $r.StudentId, $r.Student, $r.School, $r.Detail, $r.Ticket, $(if ($r.Ticket) { Get-TicketUrl $r.Ticket } else { '' }), $r.By) | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ',')
    }
    [IO.File]::WriteAllLines($csv, [string[]]$lines.ToArray(), (New-Object Text.UTF8Encoding($true)))

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Daily activity</title><style>')
    [void]$sb.AppendLine((Get-ReportCss))
    [void]$sb.AppendLine('.tiles { display: flex; gap: 12px; flex-wrap: wrap; margin: 0 0 20px; } .tile { border: 1px solid #d0d7de; border-radius: 6px; padding: 8px 14px; min-width: 110px; } .tile b { display: block; font-size: 22px; } tr.total td { font-weight: 600; border-top: 2px solid #999; } tr.day td { background: #f6f8fa; font-weight: 600; }</style></head><body>')
    [void]$sb.AppendLine(('<h1>Daily activity: {0}</h1>' -f (& $h $span)))
    [void]$sb.AppendLine(('<div class="sub">Made {0} by {1}. The same rows as a spreadsheet: <a href="{2}">{2}</a>.</div>' -f (& $h (Get-Date -Format 'yyyy-MM-dd h:mm tt')), (& $h $script:OperatorName), (& $h ([IO.Path]::GetFileName($csv)))))
    [void]$sb.AppendLine('<div class="tiles">')
    foreach ($k in @('HandOut', 'CheckIn', 'Status', 'Maintenance')) {
        $sub = if ($k -eq 'CheckIn' -and $tot.Swap) { " <span class=`"note`">($($tot.Swap) swap$(if ($tot.Swap -ne 1) { 's' }))</span>" } else { '' }
        [void]$sb.AppendLine(('<div class="tile"><b>{0}</b>{1}{2}</div>' -f $tot[$k], (& $h $script:DailyKinds[$k]), $sub))
    }
    [void]$sb.AppendLine('</div>')
    [void]$sb.AppendLine('<h2 class="first">By school</h2>')
    if (-not $rows.Count) { [void]$sb.AppendLine('<p class="empty">Nothing recorded in these dates.</p>') }
    else {
        [void]$sb.AppendLine('<table><thead><tr><th>School</th><th class="n">Hand-outs</th><th class="n">Check-ins</th><th class="n">Swaps</th><th class="n">Status changes</th><th class="n">Maintenance</th></tr></thead><tbody>')
        foreach ($s in @($cnt.Keys | Sort-Object)) {
            $c = $cnt[$s]
            [void]$sb.AppendLine(('<tr><td>{0}</td><td class="n">{1}</td><td class="n">{2}</td><td class="n">{3}</td><td class="n">{4}</td><td class="n">{5}</td></tr>' -f (& $h $s), [int]$c.HandOut, [int]$c.CheckIn, [int]$c.Swap, [int]$c.Status, [int]$c.Maintenance))
        }
        [void]$sb.AppendLine(('<tr class="total"><td>All</td><td class="n">{0}</td><td class="n">{1}</td><td class="n">{2}</td><td class="n">{3}</td><td class="n">{4}</td></tr></tbody></table>' -f $tot.HandOut, $tot.CheckIn, $tot.Swap, $tot.Status, $tot.Maintenance))
        [void]$sb.AppendLine('<h2>Every event</h2>')
        [void]$sb.AppendLine('<table><thead><tr><th>Time</th><th>What</th><th>Asset ID</th><th>Serial</th><th>Student</th><th>School</th><th>Detail</th><th>Ticket</th><th>By</th></tr></thead><tbody>')
        $day = ''
        foreach ($r in $rows) {
            $d = $r.When.ToString('dddd yyyy-MM-dd')
            if (-not $one -and $d -ne $day) { $day = $d; [void]$sb.AppendLine(('<tr class="day"><td colspan="9">{0}</td></tr>' -f (& $h $d))) }
            $stu = if ($r.StudentId) { if ($r.Student) { "$($r.Student) ($($r.StudentId))" } else { $r.StudentId } } else { '' }
            [void]$sb.AppendLine(('<tr><td>{0}</td><td>{1}</td><td class="mono">{2}</td><td class="mono">{3}</td><td>{4}</td><td>{5}</td><td>{6}</td><td>{7}</td><td>{8}</td></tr>' -f $r.When.ToString('h:mm tt'), (& $h $r.What), (& $h $r.AssetId), (& $h $r.Serial), (& $h $stu), (& $h $r.School), (& $h $r.Detail), (Format-TicketHtml $r.Ticket), (& $h $r.By)))
        }
        [void]$sb.AppendLine('</tbody></table>')
    }
    [void]$sb.AppendLine('<p class="note">From the station''s own logs: hand-outs and check-ins (with their reasons), device status changes and maintenance. A hand-out or check-in shows the school it was recorded at; the others show the device''s school now.</p>')
    [void]$sb.AppendLine('</body></html>')
    $path = Join-Path $dir "$name.html"
    [IO.File]::WriteAllText($path, $sb.ToString(), (New-Object Text.UTF8Encoding($true)))
    return @{ Path = $path; Csv = $csv; Rows = $rows.Count; HandOut = $tot.HandOut; CheckIn = $tot.CheckIn; Swap = $tot.Swap; Status = $tot.Status; Maintenance = $tot.Maintenance }
}

function Set-DailyDates($Button, [datetime]$From, [datetime]$To) {
    # The quick buttons: Today, Yesterday, This week (from Monday).
    $p = $Button.FindForm()
    $p.Controls.Find('dtFrom', $true)[0].Value = $From
    $p.Controls.Find('dtTo', $true)[0].Value = $To
}

function Show-DailyActivityDialog {
    # Pick the day or days (today to start). -Test gets the built window.
    param($Owner = $form, [scriptblock]$Test = $null)
    $dlg = New-SmallDialog 'Daily activity' 440 196
    $null = Add-DialogControl $dlg 'Label' '' 'Hand-outs, check-ins (and swaps), status changes and maintenance, with counts by school. Opens in the browser, with a CSV beside it.' 14 12 412 36
    $null = Add-DialogControl $dlg 'Label' '' 'From' 14 62 50 20
    $dFrom = Add-DialogControl $dlg 'DateTimePicker' 'dtFrom' '' 64 58 140 24
    $dFrom.Format = 'Short'; $dFrom.Value = (Get-Date).Date
    $null = Add-DialogControl $dlg 'Label' '' 'To' 222 62 30 20
    $dTo = Add-DialogControl $dlg 'DateTimePicker' 'dtTo' '' 254 58 140 24
    $dTo.Format = 'Short'; $dTo.Value = (Get-Date).Date
    $bT = Add-DialogControl $dlg 'Button' 'btnToday' 'Today' 64 96 90 28
    $bT.Add_Click({ Set-DailyDates $this (Get-Date).Date (Get-Date).Date })
    $bY = Add-DialogControl $dlg 'Button' 'btnYesterday' 'Yesterday' 160 96 90 28
    $bY.Add_Click({ $y = (Get-Date).Date.AddDays(-1); Set-DailyDates $this $y $y })
    $bW = Add-DialogControl $dlg 'Button' 'btnWeek' 'This week' 256 96 90 28
    $bW.Add_Click({ $d = (Get-Date).Date; Set-DailyDates $this $d.AddDays(-(([int]$d.DayOfWeek + 6) % 7)) $d })
    $ok = Add-DialogControl $dlg 'Button' 'btnMake' 'Make report' 218 150 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 326 150 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($Owner) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        $f = $dFrom.Value.Date; $t = $dTo.Value.Date
    } finally { $dlg.Dispose() }
    if ($t -lt $f) { $x = $f; $f = $t; $t = $x }
    try { $out = Export-DailyActivity -From $f -To $t }
    catch { Set-Status 'NOT MADE' "$($_.Exception.Message)" 'error'; return $null }
    $sw = if ($out.Swap) { " ($($out.Swap) swap$(if ($out.Swap -ne 1) { 's' }))" } else { '' }
    Set-Status 'DAILY ACTIVITY' "$($out.HandOut) hand-outs, $($out.CheckIn) check-ins$sw, $($out.Status) status changes, $($out.Maintenance) maintenance. Opening $([IO.Path]::GetFileName($out.Path))." 'ok'
    if (-not $Test -and -not $script:UiTest) { Start-Process $out.Path }
    return $out
}
