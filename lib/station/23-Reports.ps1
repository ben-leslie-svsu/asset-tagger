# Reports by student: Reports > Grade report... (who in a grade has a device
# and who doesn't) and Reports > Student device history... (every device a
# student has had). Both are pages in data\reports\ opened in the browser.
# They hold students' names, so they stay on this PC. Grades come from the
# roster (Sync students from Google fills them from each account's OU). The
# Google columns come from the saved copy (Manage > Reports > Refresh) and are
# only shown, never written back: the issued-to student is the station's own.

function Get-GradeReport {
    <#
        Every roster student in the grades given (as the roster spells them;
        empty: all), with the devices they have now: @{ Grades; Students;
        Cache }. Each student: Id, Name, Grade, Homeroom, Devices (AssetId,
        Serial, Since, LastUser, LastSync, OtherUser - the last account signed
        in to it is someone else's).
    #>
    param([string[]]$Grades = @())
    $want = @{}; foreach ($g in @($Grades)) { $want["$g"] = $true }
    $cache = Read-GoogleDeviceCache
    $bySerial = @{}
    if ($cache) { foreach ($d in @($cache.Devices)) { if ($d.Serial) { $bySerial[(ConvertTo-SerialKey $d.Serial)] = $d } } }
    $dom = ''
    if ($cache -and ${function:Get-StudentEmailDomain}) { try { $dom = Get-StudentEmailDomain } catch { } }
    $list = New-Object System.Collections.ArrayList
    foreach ($id in @($script:Roster.Keys)) {
        $i = Get-StudentInfo $id
        $g = if ($i) { [string]$i.Grade } else { '' }
        if ($want.Count -and -not $want.ContainsKey($g)) { continue }
        $mail = if ($i -and "$($i.Email)") { "$($i.Email)" } elseif ($dom) { "$id@$dom" } else { '' }
        $devs = foreach ($a in @(Get-StudentDevices $id)) {
            $sn = [string]$script:AssignedById[$a]
            $gd = if ($sn) { $bySerial[(ConvertTo-SerialKey $sn)] } else { $null }
            $last = if ($gd) { [string]$gd.LastUser } else { '' }
            $other = [bool]($last -and $mail -and $last -ne '(personal account)' -and $last -ne $mail) -or $last -eq '(personal account)'
            [pscustomobject]@{ AssetId = $a; Serial = $sn; Since = [string]$script:IssuedByAsset[$a].At
                               LastUser = $last; LastSync = $(if ($gd) { [string]$gd.LastSync } else { '' }); OtherUser = $other }
        }
        $name = [string]$script:Roster[$id]
        $w = @("$name".Trim() -split '\s+')
        [void]$list.Add([pscustomobject]@{ Id = [string]$id; Name = $name; Grade = $g; Homeroom = $(if ($i) { [string]$i.Homeroom } else { '' })
                                           Devices = @($devs); Sort = ('{0}|{1}' -f $w[-1].ToLowerInvariant(), $name.ToLowerInvariant()) })
    }
    $groups = @($list | Group-Object Grade | Sort-Object @{ Expression = { Get-GradeSortKey $_.Name } }, Name | ForEach-Object {
        $s = @($_.Group | Sort-Object Sort)
        [pscustomobject]@{ Grade = $_.Name; Students = $s
                           With = @($s | Where-Object { $_.Devices.Count }).Count
                           Devices = (@($s | ForEach-Object { $_.Devices.Count }) | Measure-Object -Sum).Sum }
    })
    return @{ Grades = $groups; Students = @($list); Cache = $cache }
}

function Get-ReportCss {
    return @'
:root { color-scheme: light; }
body { font: 14px/1.5 "Segoe UI", system-ui, sans-serif; color: #1f2328; margin: 32px; background: #fff; }
h1 { font-size: 22px; margin: 0 0 4px; }
.sub { color: #656d76; margin-bottom: 24px; }
table { border-collapse: collapse; width: 100%; margin-bottom: 24px; }
th, td { text-align: left; padding: 6px 10px; border-bottom: 1px solid #e4e8ec; vertical-align: top; }
th { background: #f6f8fa; font-size: 12px; color: #656d76; }
td.n, th.n { text-align: right; font-variant-numeric: tabular-nums; }
td.mono { font-family: Consolas, ui-monospace, monospace; }
h2 { font-size: 17px; margin: 32px 0 8px; padding-top: 12px; border-top: 2px solid #1f2328; }
h3 { font-size: 14px; margin: 16px 0 6px; }
.warn { color: #9a6700; }
.empty { color: #656d76; font-style: italic; }
.note { color: #656d76; font-size: 12px; }
@media print { body { margin: 12mm; } h2 { break-before: page; } h2.first { break-before: auto; } th { background: #eee !important; } }
'@
}

function Get-ReportsFolder {
    $dir = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'reports'
    if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir }
    return $dir
}

function Format-ReportDate([string]$Utc) {
    if (-not $Utc) { return '' }
    $t = if (${function:Format-ShortTime}) { Format-ShortTime $Utc } else { '' }
    if ($t) { return $t }
    return $Utc
}

function Export-GradeReport {
    # Writes the grade report page; returns @{ Path; Students; With; Grades }.
    # -WithDevices / -WithoutDevices: which lists each grade gets.
    param([string[]]$Grades = @(), [bool]$WithDevices = $true, [bool]$WithoutDevices = $true)
    $r = Get-GradeReport -Grades $Grades
    $h = { param($s) ConvertTo-HtmlText ([string]$s) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Devices by grade</title><style>')
    [void]$sb.AppendLine((Get-ReportCss))
    [void]$sb.AppendLine('</style></head><body><h1>Devices by grade</h1>')
    $src = if ($script:RosterFromGoogle) { 'grades from the student list synced from Google' } else { 'grades from the imported roster' }
    $gc = if ($r.Cache) { "Google details from the saved copy of $($r.Cache.At.ToString('yyyy-MM-dd h:mm tt'))" } else { 'no saved copy of Google''s Chromebook list, so no Google details (Manage &gt; Reports &gt; Refresh)' }
    [void]$sb.AppendLine(('<div class="sub">Made {0} by {1}; {2}; {3}.</div>' -f (& $h (Get-Date -Format 'yyyy-MM-dd h:mm tt')), (& $h $script:OperatorName), $src, $gc))

    [void]$sb.AppendLine('<table><thead><tr><th>Grade</th><th class="n">Students</th><th class="n">With a device</th><th class="n">Without</th><th class="n">Covered</th><th class="n">Devices out</th></tr></thead><tbody>')
    $tot = 0; $totW = 0; $totD = 0
    foreach ($g in $r.Grades) {
        $n = $g.Students.Count; $tot += $n; $totW += $g.With; $totD += $g.Devices
        $pct = if ($n) { [Math]::Round(100 * $g.With / $n) } else { 0 }
        $gt = if ($g.Grade) { Format-GradeText $g.Grade } else { 'No grade' }
        [void]$sb.AppendLine(('<tr><td>{0}</td><td class="n">{1}</td><td class="n">{2}</td><td class="n">{3}</td><td class="n">{4}%</td><td class="n">{5}</td></tr>' -f (& $h $gt), $n, $g.With, ($n - $g.With), $pct, $g.Devices))
    }
    $pctT = if ($tot) { [Math]::Round(100 * $totW / $tot) } else { 0 }
    [void]$sb.AppendLine(('<tr><th>All</th><th class="n">{0}</th><th class="n">{1}</th><th class="n">{2}</th><th class="n">{3}%</th><th class="n">{4}</th></tr>' -f $tot, $totW, ($tot - $totW), $pctT, $totD))
    [void]$sb.AppendLine('</tbody></table>')

    $first = $true
    foreach ($g in $r.Grades) {
        $gt = if ($g.Grade) { "Grade $(Format-GradeText $g.Grade)" } else { 'No grade' }
        [void]$sb.AppendLine(('<h2{0}>{1}</h2>' -f $(if ($first) { ' class="first"' } else { '' }), (& $h $gt)))
        $first = $false
        $without = @($g.Students | Where-Object { -not $_.Devices.Count })
        $with = @($g.Students | Where-Object { $_.Devices.Count })
        if ($WithoutDevices) {
            [void]$sb.AppendLine(('<h3>Without a device ({0})</h3>' -f $without.Count))
            if (-not $without.Count) { [void]$sb.AppendLine('<p class="empty">Every student in this grade has one.</p>') }
            else {
                [void]$sb.AppendLine('<table><thead><tr><th>Student</th><th>Student ID</th><th>Homeroom</th></tr></thead><tbody>')
                foreach ($s in $without) { [void]$sb.AppendLine(('<tr><td>{0}</td><td class="mono">{1}</td><td>{2}</td></tr>' -f (& $h $s.Name), (& $h $s.Id), (& $h $s.Homeroom))) }
                [void]$sb.AppendLine('</tbody></table>')
            }
        }
        if ($WithDevices) {
            [void]$sb.AppendLine(('<h3>With a device ({0})</h3>' -f $with.Count))
            if (-not $with.Count) { [void]$sb.AppendLine('<p class="empty">No one in this grade has a device.</p>') }
            else {
                $gcol = if ($r.Cache) { '<th>Last signed in (Google)</th><th>Last sync</th>' } else { '' }
                [void]$sb.AppendLine("<table><thead><tr><th>Student</th><th>Student ID</th><th>Homeroom</th><th>Asset ID</th><th>Serial</th><th>Handed out</th>$gcol</tr></thead><tbody>")
                foreach ($s in $with) {
                    foreach ($d in $s.Devices) {
                        $gcell = ''
                        if ($r.Cache) {
                            $lu = if ($d.OtherUser) { '<span class="warn">{0} (not this student)</span>' -f (& $h $d.LastUser) } else { & $h $d.LastUser }
                            $gcell = '<td>{0}</td><td>{1}</td>' -f $lu, (& $h (Format-ReportDate $d.LastSync))
                        }
                        $two = if ($s.Devices.Count -gt 1) { ' <span class="warn">(has ' + $s.Devices.Count + ')</span>' } else { '' }
                        [void]$sb.AppendLine(('<tr><td>{0}{1}</td><td class="mono">{2}</td><td>{3}</td><td class="mono">{4}</td><td class="mono">{5}</td><td>{6}</td>{7}</tr>' -f `
                            (& $h $s.Name), $two, (& $h $s.Id), (& $h $s.Homeroom), (& $h $d.AssetId), (& $h $d.Serial), (& $h (Format-ReportDate $d.Since)), $gcell))
                    }
                }
                [void]$sb.AppendLine('</tbody></table>')
            }
        }
    }
    [void]$sb.AppendLine('<p class="note">Who has which device is the station''s own record. The Google columns are only shown here; nothing in the station is changed from them.</p>')
    [void]$sb.AppendLine('</body></html>')
    $path = Join-Path (Get-ReportsFolder) ('grade-report-{0}.html' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Set-Content -LiteralPath $path -Value $sb.ToString() -Encoding UTF8
    return @{ Path = $path; Students = $tot; With = $totW; Grades = $r.Grades.Count }
}

function Show-GradeReportDialog {
    # Reports > Grade report...: tick the grades, make the page.
    # -Test (self-test) gets the built window, never shown; its result is used.
    param($Owner = $form, [scriptblock]$Test = $null)
    if (-not $script:Roster.Count) { Set-Status 'NO ROSTER' 'Import a roster or sync students from Google first (File menu).' 'warn'; return $null }
    $r = Get-GradeReport
    $dlg = New-SmallDialog 'Grade report' 460 470
    $lbl = Add-DialogControl $dlg 'Label' '' '' 14 12 432 52
    $lbl.Text = 'For each grade ticked: how many students have a device, who doesn''t, and who does with which device. Opens in the browser to print or save as a PDF. Nothing is changed.'
    $clb = Add-DialogControl $dlg 'CheckedListBox' 'clbGrades' '' 14 70 432 270
    $clb.CheckOnClick = $true; $clb.IntegralHeight = $false
    $keys = @()
    foreach ($g in $r.Grades) {
        $gt = if ($g.Grade) { "Grade $(Format-GradeText $g.Grade)" } else { 'No grade' }
        [void]$clb.Items.Add(('{0}  -  {1} students, {2} without a device' -f $gt, $g.Students.Count, ($g.Students.Count - $g.With)))
        $keys += , [string]$g.Grade
    }
    $btnAll = Add-DialogControl $dlg 'Button' 'btnAllGrades' 'All' 14 346 70 26
    $btnAll.Add_Click({ for ($i = 0; $i -lt $clb.Items.Count; $i++) { $clb.SetItemChecked($i, $true) } })
    $btnNone = Add-DialogControl $dlg 'Button' 'btnNoGrades' 'None' 90 346 70 26
    $btnNone.Add_Click({ for ($i = 0; $i -lt $clb.Items.Count; $i++) { $clb.SetItemChecked($i, $false) } })
    $chkWith = Add-DialogControl $dlg 'CheckBox' 'chkWith' 'List the students with a device, and which' 14 382 432 22
    $chkWith.Checked = $true
    $chkWithout = Add-DialogControl $dlg 'CheckBox' 'chkWithout' 'List the students without a device' 14 404 432 22
    $chkWithout.Checked = $true
    $ok = Add-DialogControl $dlg 'Button' 'btnMake' 'Make report' 238 430 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 346 430 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($Owner) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        $pick = @(for ($i = 0; $i -lt $clb.Items.Count; $i++) { if ($clb.GetItemChecked($i)) { $keys[$i] } })
        $with = [bool]$chkWith.Checked; $without = [bool]$chkWithout.Checked
    } finally { $dlg.Dispose() }
    if (-not $pick.Count) { Set-Status 'NO GRADE TICKED' 'Tick one or more grades, then Make report.' 'warn'; return $null }
    try { $out = Export-GradeReport -Grades $pick -WithDevices $with -WithoutDevices $without }
    catch { Set-Status 'REPORT FAILED' "$($_.Exception.Message)" 'error'; return $null }
    Set-Status 'GRADE REPORT' "$($out.With) of $($out.Students) students in $($out.Grades) grade(s) have a device. Opening $([IO.Path]::GetFileName($out.Path))." 'ok'
    if (-not $Test) { Start-Process $out.Path }
    return $out
}

function Get-StudentDeviceHistory([string]$StudentId) {
    # Every device the student has had, newest first: AssetId, Serial, Out,
    # OutBy, In, InBy, Note, Reason (why it came back), Now (still has it).
    # From issues.csv, plus return-reasons.csv for the reasons.
    $list = New-Object System.Collections.ArrayList
    if (-not $script:IssuePath -or -not (Test-Path -LiteralPath $script:IssuePath)) { return @() }
    $open = @{}
    foreach ($r in @(Import-CsvFile $script:IssuePath)) {
        if ("$($r.StudentID)".Trim() -ne $StudentId) { continue }
        $a = "$($r.AssetID)"
        switch ("$($r.Action)") {
            'Issued' {
                if ($open.ContainsKey($a)) { [void]$list.Add($open[$a]) }
                $open[$a] = [pscustomobject]@{ AssetId = $a; Serial = "$($r.Serial)"; Out = "$($r.TimestampUtc)"; OutBy = "$($r.Operator)"; In = ''; InBy = ''; Note = "$($r.Notes)"; InNote = ''; Reason = ''; Now = $false }
            }
            'Returned' {
                $e = if ($open.ContainsKey($a)) { $open[$a] } else { [pscustomobject]@{ AssetId = $a; Serial = "$($r.Serial)"; Out = ''; OutBy = ''; In = ''; InBy = ''; Note = ''; InNote = ''; Reason = ''; Now = $false } }
                $e.In = "$($r.TimestampUtc)"; $e.InBy = "$($r.Operator)"; $e.InNote = "$($r.Notes)"
                if ("$($r.Notes)") { $e.Note = (@($e.Note, "$($r.Notes)") | Where-Object { $_ }) -join '; ' }
                [void]$list.Add($e); $open.Remove($a)
            }
        }
    }
    foreach ($e in $open.Values) { [void]$list.Add($e) }
    # What the station says they have now (an undo can leave issues.csv
    # with an open hand-out that is no longer current).
    $now = @{}; foreach ($a in @(Get-StudentDevices $StudentId)) { $now[$a] = $true }
    foreach ($e in $list) {
        $e.Now = (-not $e.In) -and $now.ContainsKey($e.AssetId)
        if ($e.In) { $e.Reason = Get-ReturnReasonText $e.AssetId $e.In $e.InNote }
    }
    return @($list | Sort-Object @{ Expression = { if ($_.Out) { $_.Out } else { $_.In } }; Descending = $true })
}

function Export-StudentHistory([string]$StudentId) {
    # The history page for one student; returns @{ Path; Count; Now }.
    $id = "$StudentId".Trim()
    $rows = @(Get-StudentDeviceHistory $id)
    $name = if ($script:Roster.ContainsKey($id)) { [string]$script:Roster[$id] } else { '' }
    $i = Get-StudentInfo $id
    $h = { param($s) ConvertTo-HtmlText ([string]$s) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Student device history</title><style>')
    [void]$sb.AppendLine((Get-ReportCss))
    [void]$sb.AppendLine('</style></head><body>')
    $who = if ($name) { "$name ($id)" } else { "$id (not on the roster)" }
    [void]$sb.AppendLine(('<h1>Device history: {0}</h1>' -f (& $h $who)))
    $bits = @()
    if ($i -and $i.Grade) { $bits += "Grade $(Format-GradeText $i.Grade)" }
    if ($i -and $i.Homeroom) { $bits += "Homeroom $($i.Homeroom)" }
    $bits += "made $(Get-Date -Format 'yyyy-MM-dd h:mm tt') by $script:OperatorName"
    [void]$sb.AppendLine(('<div class="sub">{0}</div>' -f (& $h ($bits -join '; '))))
    if (-not $rows.Count) { [void]$sb.AppendLine('<p class="empty">No device has been handed out to this student at this station.</p>') }
    else {
        [void]$sb.AppendLine('<table><thead><tr><th>Asset ID</th><th>Serial</th><th>Handed out</th><th>By</th><th>Checked in</th><th>By</th><th>Reason</th><th>Note</th></tr></thead><tbody>')
        foreach ($e in $rows) {
            $in = if ($e.Now) { '<strong>Has it now</strong>' } elseif ($e.In) { & $h (Format-ReportDate $e.In) } else { '' }
            [void]$sb.AppendLine(('<tr><td class="mono">{0}</td><td class="mono">{1}</td><td>{2}</td><td>{3}</td><td>{4}</td><td>{5}</td><td>{6}</td><td>{7}</td></tr>' -f `
                (& $h $e.AssetId), (& $h $e.Serial), (& $h (Format-ReportDate $e.Out)), (& $h $e.OutBy), $in, (& $h $e.InBy), (& $h $e.Reason), (& $h $e.Note)))
        }
        [void]$sb.AppendLine('</tbody></table>')
    }
    [void]$sb.AppendLine('</body></html>')
    $safe = ($id -replace '[^\w-]', '_')
    $path = Join-Path (Get-ReportsFolder) ('student-history-{0}-{1}.html' -f $safe, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Set-Content -LiteralPath $path -Value $sb.ToString() -Encoding UTF8
    return @{ Path = $path; Count = $rows.Count; Now = @($rows | Where-Object { $_.Now }).Count }
}

function Show-StudentHistoryDialog {
    # Reports > Student device history...: scan or type the student's ID.
    # -Test (self-test) gets the built window, never shown; its result is used.
    param($Owner = $form, [scriptblock]$Test = $null)
    $dlg = New-SmallDialog 'Student device history' 420 170
    $null = Add-DialogControl $dlg 'Label' '' 'Scan the student''s card or type their ID. The page lists every device they have had here, with dates.' 14 12 392 36
    $txt = Add-DialogControl $dlg 'TextBox' 'txtStudentId' '' 14 54 392 26
    $who = Add-DialogControl $dlg 'Label' 'lblWho' '' 14 84 392 20
    $txt.Add_TextChanged({
        $t = $txt.Text.Trim()
        $who.Text = if (-not $t) { '' } elseif ($script:Roster.ContainsKey($t)) { [string]$script:Roster[$t] } else { 'Not on the roster (its history is shown if it has one)' }
    })
    $ok = Add-DialogControl $dlg 'Button' 'btnMake' 'Make report' 198 124 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 306 124 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($Owner) }
        $id = "$($txt.Text)".Trim()
    } finally { $dlg.Dispose() }
    if ($res -ne [System.Windows.Forms.DialogResult]::OK -or -not $id) { return $null }
    $out = Export-StudentHistory $id
    $what = if ($out.Count -eq 1) { '1 hand-out' } else { "$($out.Count) hand-outs" }
    Set-Status 'STUDENT HISTORY' "$what found. Opening $([IO.Path]::GetFileName($out.Path))." 'ok'
    if (-not $Test) { Start-Process $out.Path }
    return $out
}

# In the Reports menu, after Today's hand-outs.
$rptAt = 0
for ($i = 0; $i -lt $mnuReports.DropDownItems.Count; $i++) { if ($mnuReports.DropDownItems[$i].Text -like "Today's hand-outs*") { $rptAt = $i + 1 } }
$mnuReports.DropDownItems.Insert($rptAt, (New-MenuItem 'Student device history...' { $null = Show-StudentHistoryDialog -Owner $form; Reset-Input }))
$mnuReports.DropDownItems.Insert($rptAt, (New-MenuItem 'Grade report...' { $null = Show-GradeReportDialog -Owner $form; Reset-Input }))
