# Reports > Today's check-ins (live): the check-in partner of Today's
# hand-outs. A window beside the main one that fills in as devices come back
# - checked in with the student, in Bulk return, or collected after being
# Not collected - newest at the top, so a pile can be matched against it. It
# opens by itself when Bulk return is turned on, and never takes the scan
# box's focus.

function Get-TodayCheckIns {
    <#
        Today's check-ins, oldest first: @{ N; At (local); AssetId; Serial;
        StudentId; Name; Grade; Homeroom; How; Reason; State }. How: 'with
        student', 'bulk return', 'swap', 'collected' (a Not collected device
        scanned in). State: 'UNDONE' when the check-in was undone, else ''.
        Also @{ Waiting } on the list: devices still Not collected.
    #>
    $list = New-Object System.Collections.ArrayList
    $today = (Get-Date).Date
    $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $loc = { param($u) $t = [DateTime]::MinValue; if ([DateTime]::TryParse("$u", $inv, $styles, [ref]$t)) { $t.ToLocalTime() } else { $null } }
    $last = @{}
    # Seq: the order rows were read, for events logged in the same second.
    $seq = 0
    if ($script:IssuePath -and (Test-Path -LiteralPath $script:IssuePath)) {
        foreach ($r in @(Import-CsvFile $script:IssuePath)) {
            $a = "$($r.AssetID)"; $note = "$($r.Notes)"
            $l = & $loc $r.TimestampUtc
            if ("$($r.Action)" -eq 'Returned') {
                if ($note -like 'hand-out undone*') { continue }
                if (-not $l -or $l.Date -ne $today) { continue }
                $how = if ($note -like 'bulk return*') { 'bulk return' } elseif ($note -match 'swapped for|replaced by') { 'swap' } else { 'with student' }
                $e = @{ At = $l; Utc = "$($r.TimestampUtc)"; AssetId = $a; Serial = "$($r.Serial)"; StudentId = "$($r.StudentID)"; Name = "$($r.StudentName)"
                        How = $how; Reason = (Get-ReturnReasonText $a "$($r.TimestampUtc)" $note); State = ''; Seq = ++$seq }
                [void]$list.Add($e); $last[$a] = $e
            } elseif ("$($r.Action)" -eq 'Issued' -and $note -like 'check-in undone*' -and $last.ContainsKey($a)) {
                $last[$a].State = 'UNDONE'; $last.Remove($a) | Out-Null
            }
        }
    }
    # Not collected devices scanned in (Check in or Bulk return): a status row.
    if ($script:ConditionPath -and (Test-Path -LiteralPath $script:ConditionPath)) {
        $got = @{}
        foreach ($r in @(Import-CsvFile $script:ConditionPath)) {
            $a = "$($r.AssetID)"
            # Undo last check-in puts a collected device back to Not collected.
            if ("$($r.Status)" -eq 'NotCollected' -and $got.ContainsKey($a)) { $got[$a].State = 'UNDONE'; $got.Remove($a) | Out-Null; continue }
            if ("$($r.Status)" -ne 'Spare' -or "$($r.Notes)" -notlike 'collected*') { continue }
            $l = & $loc $r.TimestampUtc
            if (-not $l -or $l.Date -ne $today) { continue }
            $e = @{ At = $l; Utc = "$($r.TimestampUtc)"; AssetId = $a; Serial = "$($r.Serial)"; StudentId = ''; Name = ''
                    How = 'collected'; Reason = 'was Not collected'; State = ''; Seq = ++$seq }
            [void]$list.Add($e); $got[$a] = $e
        }
    }
    $rows = @($list | Sort-Object @{ Expression = { $_.At } }, @{ Expression = { $_.Seq } })
    $n = 0
    foreach ($e in $rows) {
        $n++; $e.N = $n
        $i = if ($e.StudentId) { Get-StudentInfo $e.StudentId } else { $null }
        $e.Grade = if ($i) { Format-GradeText $i.Grade } else { '' }
        $e.Homeroom = if ($i) { "$($i.Homeroom)" } else { '' }
        if (-not $e.Name -and $e.StudentId -and $script:Roster.ContainsKey($e.StudentId)) { $e.Name = "$($script:Roster[$e.StudentId])" }
    }
    return $rows
}

function Get-NotCollectedCount {
    if (-not $script:ConditionByAsset) { return 0 }
    return @($script:ConditionByAsset.Values | Where-Object { "$($_.Status)" -eq 'NotCollected' }).Count
}

function Show-LiveCheckIns {
    param([switch]$NoShow)
    if ($script:LiveInForm -and -not $script:LiveInForm.IsDisposed) {
        Update-LiveCheckIns
        if (-not $NoShow) { if (-not $script:LiveInForm.Visible) { $script:LiveInForm.Show($form) }; $script:LiveInForm.BringToFront(); $form.Activate() }
        return $script:LiveInForm
    }
    $f = New-Object System.Windows.Forms.Form
    Register-StationForm $f
    $f.Text = "Today's check-ins (live)"
    $f.StartPosition = 'Manual'
    $wa = [System.Windows.Forms.Screen]::FromControl($form).WorkingArea
    $f.Size = New-Object System.Drawing.Size(900, 520)
    # Below the hand-outs window's spot (top right), so both can be open.
    $f.Location = New-Object System.Drawing.Point([Math]::Max($wa.Left, $wa.Right - 900), [Math]::Max($wa.Top, $wa.Bottom - 520))
    $f.MinimumSize = New-Object System.Drawing.Size(600, 300)
    $f.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $f.BackColor = [System.Drawing.Color]::White
    $f.ShowInTaskbar = $false
    $f.TopMost = $true
    $f.Icon = $form.Icon

    $top = New-Object System.Windows.Forms.Panel
    $top.Dock = 'Top'; $top.Height = 40
    $f.Controls.Add($top)
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Name = 'lblLiveInCount'
    $lbl.Location = New-Object System.Drawing.Point(10, 10); $lbl.Size = New-Object System.Drawing.Size(740, 22)
    $lbl.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
    $lbl.Anchor = 'Top,Left,Right'
    $top.Controls.Add($lbl)
    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Name = 'chkLiveInTop'
    $chk.Text = 'Keep on top'; $chk.Checked = $true
    $chk.Location = New-Object System.Drawing.Point(($top.Width - 120), 10); $chk.Size = New-Object System.Drawing.Size(110, 22)
    $chk.Anchor = 'Top,Right'
    $chk.Add_CheckedChanged({ $script:LiveInForm.TopMost = $this.Checked })
    $top.Controls.Add($chk)

    $lv = New-Object System.Windows.Forms.ListView
    $lv.Name = 'lvLiveIn'
    $lv.Dock = 'Fill'
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.MultiSelect = $false; $lv.HideSelection = $false
    $lv.Font = New-Object System.Drawing.Font('Segoe UI', 11)
    foreach ($c in @(@('#', 44), @('Time', 78), @('Asset ID', 90), @('Serial', 120), @('From', 190), @('Grade', 56), @('Homeroom', 130), @('How', 110), @('Reason', 200))) {
        [void]$lv.Columns.Add($c[0], $c[1])
    }
    $f.Controls.Add($lv)
    $lv.BringToFront()
    # Clicking a row finds the device in the main list; scanning goes on there.
    $lv.Add_MouseUp({
        $sel = @($this.SelectedItems)
        if ($_.Button -eq 'Left' -and $sel.Count -and ${function:Select-DeviceRow}) { try { Select-DeviceRow $sel[0].Tag.AssetId } catch { } }
        $form.Activate(); Reset-Input
    })
    $chk.Add_Click({ $form.Activate(); Reset-Input })
    $f.Add_FormClosed({ $script:LiveInForm = $null })
    $script:LiveInForm = $f
    Update-LiveCheckIns
    if (-not $NoShow) { $f.Show($form); $form.Activate() }
    return $f
}

function Update-LiveCheckIns {
    $f = $script:LiveInForm
    if (-not $f -or $f.IsDisposed) { return }
    $lv = $f.Controls['lvLiveIn']
    $rows = @(Get-TodayCheckIns)
    $lv.BeginUpdate()
    $lv.Items.Clear()
    $bold = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
    $first = $true
    for ($i = $rows.Count - 1; $i -ge 0; $i--) {
        $e = $rows[$i]
        $it = New-Object System.Windows.Forms.ListViewItem([string]$e.N)
        $from = if ($e.StudentId) { if ($e.Name) { "$($e.Name) ($($e.StudentId))" } else { $e.StudentId } } else { '' }
        $how = if ($e.State) { "$($e.How) - UNDONE" } else { $e.How }
        foreach ($v in @($e.At.ToString('h:mm tt'), $e.AssetId, $e.Serial, $from, $e.Grade, $e.Homeroom, $how, $e.Reason)) { [void]$it.SubItems.Add([string]$v) }
        $it.Tag = $e
        if ($e.State) { $it.ForeColor = [System.Drawing.Color]::FromArgb(150, 150, 150); $it.BackColor = [System.Drawing.Color]::FromArgb(240, 240, 240) }
        elseif ($first) { $it.Font = $bold; $it.BackColor = [System.Drawing.Color]::FromArgb(209, 231, 255); $first = $false }
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
    $active = @($rows | Where-Object { -not $_.State })
    $bulk = @($active | Where-Object { $_.How -eq 'bulk return' -or $_.How -eq 'collected' }).Count
    $t = "Checked in today: $($active.Count)"
    if ($bulk) { $t += "  (bulk return or collected: $bulk)" }
    $nc = Get-NotCollectedCount
    if ($nc) { $t += "     Still not collected: $nc" }
    $f.Controls.Find('lblLiveInCount', $true)[0].Text = $t
}
