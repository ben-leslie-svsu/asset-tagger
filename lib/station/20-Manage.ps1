# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Manage (the Manage button, top row): day-to-day Chromebook work, apart from
# tagging and labels, shown in the main window in place of the list. Four tabs:
#   Device   one device: the station's record beside Google's; Update Google,
#            carts, disable, re-enable, deprovision.
#   Carts    carts and their slots; put devices in, take them out, audit, labels.
#   Batch    a scanned list and one action for all of it.
#   Reports  a copy of the Chromebook list from Google, and reports from it.
# Not run on its own.

# ---------------------------------------------------------------- small builders

function New-ManLabel($Parent, [string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H = 18, [switch]$Bold) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.Location = New-Object System.Drawing.Point($X, $Y); $l.Size = New-Object System.Drawing.Size($W, $H)
    if ($Bold) { $l.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold) }
    $Parent.Controls.Add($l)
    return $l
}

function New-ManButton($Parent, [string]$Name, [string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H = 30) {
    $b = New-Object System.Windows.Forms.Button
    $b.Name = $Name; $b.Text = $Text
    $b.Location = New-Object System.Drawing.Point($X, $Y); $b.Size = New-Object System.Drawing.Size($W, $H)
    $Parent.Controls.Add($b)
    return $b
}

function New-ManText($Parent, [string]$Name, [int]$X, [int]$Y, [int]$W, [int]$H, [switch]$Multi, [switch]$ReadOnly, [single]$MonoSize = 0) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Name = $Name
    $t.Location = New-Object System.Drawing.Point($X, $Y); $t.Size = New-Object System.Drawing.Size($W, $H)
    if ($Multi) { $t.Multiline = $true; $t.ScrollBars = 'Vertical'; $t.WordWrap = $true; $t.AcceptsReturn = $true }
    if ($ReadOnly) { $t.ReadOnly = $true; $t.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249) }
    if ($MonoSize -gt 0) { $t.Font = New-Object System.Drawing.Font('Consolas', $MonoSize) }
    $Parent.Controls.Add($t)
    return $t
}

# A read-only record panel (Manage > Device): a RichTextBox in Consolas 10
# with an inner margin; the first line (the heading) bold, and the
# 'Label:' part of each line grey, so the values stand out.
$script:ManPanelBusy = $false

function New-ManPanel($Parent, [string]$Name, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $t = New-Object System.Windows.Forms.RichTextBox
    $t.Name = $Name
    $t.Location = New-Object System.Drawing.Point($X, $Y); $t.Size = New-Object System.Drawing.Size($W, $H)
    $t.ReadOnly = $true; $t.WordWrap = $true; $t.ScrollBars = 'Vertical'; $t.DetectUrls = $false
    $t.BorderStyle = 'FixedSingle'
    $t.BackColor = [System.Drawing.Color]::FromArgb(250, 251, 252)
    $t.Font = New-Object System.Drawing.Font('Consolas', 10)
    $t.Add_TextChanged({ Set-ManPanelStyle $this })
    # Text set before the window is first shown is styled once it has a handle.
    $t.Add_HandleCreated({ Set-ManPanelStyle $this })
    $Parent.Controls.Add($t)
    return $t
}

function Set-ManPanelStyle($Box) {
    if ($script:ManPanelBusy -or -not $Box.TextLength -or -not $Box.IsHandleCreated) { return }
    $script:ManPanelBusy = $true
    try {
        $bold = New-Object System.Drawing.Font($Box.Font, [System.Drawing.FontStyle]::Bold)
        $ink = [System.Drawing.Color]::FromArgb(28, 32, 38); $soft = [System.Drawing.Color]::FromArgb(110, 117, 128)
        $Box.SelectAll(); $Box.SelectionColor = $ink; $Box.SelectionFont = $Box.Font
        $Box.SelectionIndent = 8; $Box.SelectionRightIndent = 8
        $pos = 0; $i = 0
        foreach ($ln in @($Box.Lines)) {
            $s = [string]$ln
            if ($i -eq 0 -and $s) { $Box.Select($pos, $s.Length); $Box.SelectionFont = $bold }
            elseif ($s -match '^(\s*[A-Za-z][A-Za-z .()/''-]{0,24}:)\s') { $Box.Select($pos, $Matches[1].Length); $Box.SelectionColor = $soft }
            $pos += $s.Length + 1; $i++
        }
        $Box.Select(0, 0)
    } catch { } finally { $script:ManPanelBusy = $false }
}

function New-ManList($Parent, [string]$Name, [int]$X, [int]$Y, [int]$W, [int]$H, [object[]]$Columns) {
    $lv = New-Object System.Windows.Forms.ListView
    $lv.Name = $Name
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.HideSelection = $false
    $lv.Location = New-Object System.Drawing.Point($X, $Y); $lv.Size = New-Object System.Drawing.Size($W, $H)
    for ($i = 0; $i -lt $Columns.Count; $i += 2) { [void]$lv.Columns.Add([string]$Columns[$i], [int]$Columns[$i + 1]) }
    $Parent.Controls.Add($lv)
    return $lv
}

function Set-CartsLayout {
    # Lays out the Carts tab for its size: carts on the left, slots on the
    # right, each half the width; the lists take about half the height, the
    # audit box and the result box the rest. Never smaller than the old fixed
    # layout (860 x 520).
    param($Size = $null)   # -Size: lay out for that size (the tests)
    $c = $script:CartsLayout
    if (-not $c) { return }
    $sz = if ($Size) { $Size } else { $c.Page.ClientSize }
    $W = [Math]::Max(866, $sz.Width); $H = [Math]::Max(520, $sz.Height)
    $col = [int](($W - 28) / 2); $xR = 18 + $col
    $listH = [Math]::Max(220, [int](($H - 20) * 0.55) - 42)
    $yB = 16 + $listH
    $y1 = $yB + 42
    $c.Carts.SetBounds(10, 10, $col, $listH)
    $c.New.Top = $yB; $c.Edit.Top = $yB; $c.Del.Top = $yB; $c.Labels.Top = $yB
    $c.Slots.SetBounds($xR, 10, $col, $listH)
    $c.SlotOut.SetBounds($xR, $yB, $c.SlotOut.Width, $c.SlotOut.Height)
    $c.ScanLabel.SetBounds(10, $y1, $col, $c.ScanLabel.Height)
    $c.Put.SetBounds(10 + $col - 66, $y1 + 19, 66, $c.Put.Height)
    $c.Slot.SetBounds(10 + $col - 128, $y1 + 22, 56, $c.Slot.Height)
    $c.SlotLabel.SetBounds(10 + $col - 162, $y1 + 26, 32, $c.SlotLabel.Height)
    $c.Scan.SetBounds(10, $y1 + 20, $col - 170, $c.Scan.Height)
    $c.Slot0.SetBounds(10, $y1 + 52, $col, $c.Slot0.Height)
    $c.AuditLabel.SetBounds(10, $y1 + 78, $col, $c.AuditLabel.Height)
    $auH = [Math]::Max(80, $H - 10 - ($y1 + 98))
    $c.Audit.SetBounds(10, $y1 + 98, $col - 120, $auH)
    $c.AuditRun.SetBounds(10 + $col - 112, $y1 + 98, 112, $c.AuditRun.Height)
    $c.AuditClear.SetBounds(10 + $col - 112, $y1 + 134, 112, $c.AuditClear.Height)
    $c.Result.SetBounds($xR, $y1, $col, $H - 10 - $y1)
    # The widest column takes the spare width.
    $c.Carts.Columns[1].Width = [Math]::Max(150, $col - 250 - 24)
    $c.Slots.Columns[3].Width = [Math]::Max(150, $col - 242 - 24)
}

# The other three tabs grow the same way (the page's Resize). Each is never
# smaller than the old fixed layout (866 x 520); -Size lays out for that size
# (the tests).
function Get-ManPageSize($Page, $Size) {
    $sz = if ($Size) { $Size } else { $Page.ClientSize }
    return @([Math]::Max(866, $sz.Width), [Math]::Max(520, $sz.Height))
}

function Set-DeviceLayout {
    # The station's record and Google's (or Jamf's) side by side, each half
    # the width; the two records take most of the extra height, the result
    # box the rest.
    param($Size = $null)
    $u = $script:ManUi
    if (-not $u -or -not $u.DevPage) { return }
    $W, $H = Get-ManPageSize $u.DevPage $Size
    $col = [int](($W - 28) / 2); $xR = 18 + $col
    $u.Dev.Width = [Math]::Min(900, $W - 266)
    $u.Find.Left = $u.Dev.Right + 8
    $tH = 290 + [int](($H - 520) * 0.7)
    $u.Station.SetBounds(10, 92, $col, $tH - 36)
    if ($u.DevStudent) { $u.DevStudent.Width = [Math]::Max(120, $col - 114) }
    $u.DevMaint.Top = 92 + $tH - 30; $u.DevTouches.Top = $u.DevMaint.Top; $u.DevRecent.Top = $u.DevMaint.Top
    $u.GoogleHead.Left = $xR
    $u.GoogleDev.SetBounds($xR, 92, $W - 10 - $xR, $tH)
    $yB = 92 + $tH + 8
    foreach ($b in @($u.DevUpdate, $u.DevCartIn, $u.DevCartOut, $u.DevDisable, $u.DevReenable, $u.DevDeprovision, $u.DevWipeUsers, $u.DevReboot)) { $b.Top = $yB }
    $u.DevResult.SetBounds(10, $yB + 38, $W - 20, $H - 12 - ($yB + 38))
}

function Set-BatchLayout {
    # The scanned list on the left (a little wider in a big window), the
    # action and its results taking the rest.
    param($Size = $null)
    $u = $script:ManUi
    if (-not $u -or -not $u.BatchPage) { return }
    $W, $H = Get-ManPageSize $u.BatchPage $Size
    $lw = 300 + [int](($W - 866) * 0.3)
    $x = 10 + $lw + 16; $rw = $W - 10 - $x
    $u.List.SetBounds(10, 30, $lw, $H - 76)
    $u.ListCount.Top = $H - 36
    $u.ListClear.SetBounds(10 + $lw - 100, $H - 42, 100, $u.ListClear.Height)
    $u.DoLabel.Left = $x
    $u.Action.SetBounds($x, 30, $rw - 170, $u.Action.Height)
    $u.Run.Left = $x + $rw - 160
    $u.ParamLabel.SetBounds($x, 64, $rw, $u.ParamLabel.Height)
    $u.Ou.SetBounds($x, 84, $rw, $u.Ou.Height)
    $u.Cart.Left = $x
    $u.BatchResult.SetBounds($x, 118, $rw, $H - 12 - 118)
}

function Set-ReportsLayout {
    # The report list takes the whole page; its Issue column takes the spare
    # width (Enable-ListFill).
    param($Size = $null)
    $u = $script:ManUi
    if (-not $u -or -not $u.ReportPage) { return }
    $W, $H = Get-ManPageSize $u.ReportPage $Size
    $u.CacheLabel.Width = $W - 186
    $u.CacheRefresh.Left = $W - 166
    $u.ReportList.SetBounds(10, 120, $W - 20, $H - 168)
    $u.ReportCount.Top = $H - 38
    foreach ($b in @($u.ReportOpen, $u.ReportCopy, $u.Export, $u.ToBatch, $u.ReportSkip)) { if ($b) { $b.Top = $H - 42 } }
}

function New-ManItem([string[]]$Cells, $Tag) {
    $it = New-Object System.Windows.Forms.ListViewItem([string]$Cells[0])
    for ($i = 1; $i -lt $Cells.Count; $i++) { [void]$it.SubItems.Add([string]$Cells[$i]) }
    $it.Tag = $Tag
    return $it
}

# ---------------------------------------------------------------- questions (the tests replace these)

function Confirm-ManageAction([string]$Title, [string]$Text) {
    $owner = if ($script:ManUi) { $script:ManUi.Form } else { $form }
    $r = [System.Windows.Forms.MessageBox]::Show($owner, $Text, $Title, [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning, [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
    return ($r -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Get-DeviceCommandQuestion([string]$Command, [string]$What) {
    # The Yes/No question before Wipe users or Reboot ($What: a device, or 'N devices').
    if ($Command -eq 'WipeUsers') {
        return "Wipe users on $($What)?`r`n`r`nEvery account is removed from the Chromebook, with its local files (Downloads) and settings. Google Drive and the accounts themselves aren't touched. It stays enrolled, with its policies.`r`n`r`nIt runs the next time the Chromebook is online, and the Chromebook restarts. It can't be undone."
    }
    return "Reboot $($What)?`r`n`r`nIt restarts the next time it is online (ChromeOS 113 or later); anyone using it loses unsaved work. An OS update it has downloaded is applied."
}

function New-DeprovisionDialog([int]$Count) {
    # Why, whether to mark the devices decommissioned here too, and the word
    # DEPROVISION typed out. Built, not shown.
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Deprovision in Google'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(520, 420)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $what = if ($Count -eq 1) { 'this Chromebook' } else { "these $Count Chromebooks" }
    $null = New-ManLabel $dlg "Deprovision $what in Google Admin?" 16 12 488 20 -Bold
    $null = New-ManLabel $dlg ("A deprovisioned Chromebook stops getting policies and apps, and frees its license. To use it again it must be wiped (powerwash) and enrolled again. This can't be undone from the station.") 16 36 488 52
    $null = New-ManLabel $dlg 'Why (Google asks)' 16 94 488
    $cbo = New-Object System.Windows.Forms.ComboBox
    $cbo.Name = 'cboReason'; $cbo.DropDownStyle = 'DropDownList'
    $cbo.Location = New-Object System.Drawing.Point(16, 114); $cbo.Size = New-Object System.Drawing.Size(488, 24)
    foreach ($k in @($script:DeprovisionReasons.Keys)) { [void]$cbo.Items.Add([string]$k) }
    $cbo.SelectedIndex = 0
    $dlg.Controls.Add($cbo)
    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Name = 'chkDecom'; $chk.Text = 'Also mark them Decommissioned at the station (not ones handed out)'
    $chk.Location = New-Object System.Drawing.Point(16, 150); $chk.Size = New-Object System.Drawing.Size(488, 22)
    $chk.Checked = $true
    $dlg.Controls.Add($chk)
    $null = New-ManLabel $dlg 'Notes (optional): added to each one''s notes in Google Admin, with the date' 16 182 488
    $note = New-ManText $dlg 'txtNotes' 16 202 488 60 -Multi
    $note.MaxLength = 300
    $null = New-ManLabel $dlg 'Type DEPROVISION to go ahead' 16 274 488
    $txt = New-ManText $dlg 'txtConfirm' 16 294 220 26 -MonoSize 11
    $ok = New-ManButton $dlg 'btnDeprovisionOk' 'Deprovision' 300 370 110 32
    $ok.Enabled = $false
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-ManButton $dlg 'btnCancel' 'Cancel' 418 370 86 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $cancel
    $script:DeprovUi = @{ Dialog = $dlg; Reason = $cbo; Decom = $chk; Notes = $note; Text = $txt; Ok = $ok }
    $txt.Add_TextChanged({ $script:DeprovUi.Ok.Enabled = ($script:DeprovUi.Text.Text.Trim() -ceq 'DEPROVISION') })
    return $script:DeprovUi
}

function Read-DeprovisionChoice([int]$Count) {
    # @{ Reason; Decommission; Comment }, or $null when cancelled.
    $u = New-DeprovisionDialog $Count
    $owner = if ($script:ManUi) { $script:ManUi.Form } else { $form }
    $r = $u.Dialog.ShowDialog($owner)
    $out = if ($r -eq [System.Windows.Forms.DialogResult]::OK -and $u.Ok.Enabled) { @{ Reason = [string]$u.Reason.SelectedItem; Decommission = [bool]$u.Decom.Checked; Comment = "$($u.Notes.Text)".Trim() } } else { $null }
    $u.Dialog.Dispose()
    return $out
}

function New-DisableDialog([int]$Count) {
    # The disable question with a notes box. Built, not shown.
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Disable in Google'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(520, 262)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $what = if ($Count -eq 1) { 'this Chromebook' } else { "these $Count Chromebooks" }
    $null = New-ManLabel $dlg "Disable $what in Google Admin?" 16 12 488 20 -Bold
    $null = New-ManLabel $dlg 'A disabled Chromebook shows a ''disabled'' screen and can''t be used until it is re-enabled. Use it for a lost or stolen device.' 16 36 488 36
    $null = New-ManLabel $dlg 'Notes (optional): why, for example "reported stolen, police report 1234". Added to each one''s notes in Google Admin, with the date' 16 80 488 36
    $note = New-ManText $dlg 'txtNotes' 16 118 488 80 -Multi
    $note.MaxLength = 300
    $ok = New-ManButton $dlg 'btnDisableOk' 'Disable' 300 214 110 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-ManButton $dlg 'btnCancel' 'Cancel' 418 214 86 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $cancel
    return @{ Dialog = $dlg; Notes = $note; Ok = $ok }
}

function Read-DisableChoice([int]$Count) {
    # @{ Comment }, or $null when cancelled.
    $u = New-DisableDialog $Count
    $owner = if ($script:ManUi) { $script:ManUi.Form } else { $form }
    $r = $u.Dialog.ShowDialog($owner)
    $out = if ($r -eq [System.Windows.Forms.DialogResult]::OK) { @{ Comment = "$($u.Notes.Text)".Trim() } } else { $null }
    $u.Dialog.Dispose()
    return $out
}

function Get-StatusNoteLine([string]$Action, [string]$Reason, [string]$Comment) {
    # The dated line added to a Chromebook's notes in Google after Manage
    # disables or deprovisions it.
    $what = if ($Action -eq 'Deprovision') { "Deprovisioned ($("$Reason".ToLowerInvariant()))" } else { 'Disabled' }
    $c = ("$Comment".Trim() -replace '\s*\r?\n\s*', ' ')
    return "$((Get-Date).ToString('yyyy-MM-dd')) $($what): $c"
}

function Add-StatusChangeNotes($Results, [string]$Action, [string]$Reason, [string]$Comment) {
    # Adds the notes line to each device the change went through for. Returns
    # what happened, or '' when there was no comment. Each note is also in
    # google-changes.csv on this PC.
    if (-not "$Comment".Trim()) { return '' }
    $line = Get-StatusNoteLine $Action $Reason $Comment
    $done = @($Results | Where-Object { $_.Result -eq 'done' -and $_.Device })
    if (-not $done.Count) { return '' }
    $bad = New-Object System.Collections.ArrayList
    foreach ($x in $done) {
        $p = Add-GoogleRecycleNote $x.Target $x.Device $line
        if ($p) { [void]$bad.Add("NOTE NOT ADDED  $(Format-TargetName $x.Target): $p") }
    }
    $t = "Note added in Google to $($done.Count - $bad.Count) of $($done.Count): $line"
    if ($bad.Count) { $t += "`r`n" + (@($bad) -join "`r`n") }
    return $t
}

function Read-ManageCart([string]$Title = 'Put in a cart') {
    # Which cart and slot: @{ CartId; Slot (0 = the next empty one) }, or $null.
    if (-not @($script:Carts.Keys).Count) { [void][System.Windows.Forms.MessageBox]::Show('There are no carts yet. Make one on the Carts tab.', $Title); return $null }
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = $Title
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(420, 160)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $null = New-ManLabel $dlg 'Cart' 16 14 60
    $cbo = New-Object System.Windows.Forms.ComboBox
    $cbo.DropDownStyle = 'DropDownList'
    $cbo.Location = New-Object System.Drawing.Point(80, 10); $cbo.Size = New-Object System.Drawing.Size(324, 24)
    foreach ($c in @($script:Carts.Values)) { [void]$cbo.Items.Add("$($c.Id) - $($c.Name) ($($c.School))") }
    $cbo.SelectedIndex = 0
    $dlg.Controls.Add($cbo)
    $null = New-ManLabel $dlg 'Slot' 16 52 60
    $num = New-Object System.Windows.Forms.NumericUpDown
    $num.Minimum = 0; $num.Maximum = 60; $num.Value = 0
    $num.Location = New-Object System.Drawing.Point(80, 48); $num.Size = New-Object System.Drawing.Size(70, 24)
    $dlg.Controls.Add($num)
    $null = New-ManLabel $dlg '0 = the next empty slot' 158 52 240
    $ok = New-ManButton $dlg 'btnOk' 'OK' 220 112 90 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-ManButton $dlg 'btnCancel' 'Cancel' 316 112 90 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $owner = if ($script:ManUi) { $script:ManUi.Form } else { $form }
    $out = $null
    if ($dlg.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) {
        $out = @{ CartId = [string]@($script:Carts.Keys)[$cbo.SelectedIndex]; Slot = [int]$num.Value }
    }
    $dlg.Dispose()
    return $out
}

# ---------------------------------------------------------------- the cart editor

function Read-NewOu {
    # Asks for a new OU's name and its parent. Returns @{ Name; Parent } or $null.
    param([string]$Parent, [string]$School = '', $Owner = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'New OU in Google'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(520, 230)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $null = New-ManLabel $dlg 'Name of the new OU (for example "Room 114 Cart A")' 16 12 488
    $nm = New-ManText $dlg 'txtNewOuName' 16 32 488 24
    $null = New-ManLabel $dlg 'Inside this OU' 16 66 488
    $par = New-OuCombo $dlg 'cboNewOuParent' 16 86 488
    Set-OuComboItems $par $School
    $par.Text = $Parent
    $null = New-ManLabel $dlg "The new OU starts empty and takes the settings of the OU it's inside. The station only adds it; it never changes an OU's settings." 16 120 488 36
    $ok = New-ManButton $dlg 'btnNewOuOk' 'Make OU' 316 182 90 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-ManButton $dlg 'btnNewOuCancel' 'Cancel' 414 182 90 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $dlg.Add_Shown({ $nm.Focus() | Out-Null })
    try {
        if ($dlg.ShowDialog($Owner) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        return @{ Name = $nm.Text.Trim(); Parent = $par.Text.Trim() }
    } finally { $dlg.Dispose() }
}

function New-CartDialog($Cart = $null) {
    # New cart, or edit one. Built, not shown. DoSave saves and closes.
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = if ($Cart) { "Cart $($Cart.Id)" } else { 'New cart' }
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(520, 300)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $null = New-ManLabel $dlg 'Cart ID (on its barcode: letters, digits, dashes)' 16 12 488
    $id = New-ManText $dlg 'txtCartId' 16 32 160 26 -MonoSize 11
    $null = New-ManLabel $dlg 'Name (the slot labels say "<name> #12")' 16 66 488
    $nm = New-ManText $dlg 'txtCartName' 16 86 488 24
    $null = New-ManLabel $dlg 'School' 16 120 240
    $sc = New-Object System.Windows.Forms.ComboBox
    $sc.Name = 'cboCartSchool'; $sc.DropDownStyle = 'DropDown'
    $sc.Location = New-Object System.Drawing.Point(16, 140); $sc.Size = New-Object System.Drawing.Size(300, 24)
    foreach ($n in @(Get-SchoolNames)) { [void]$sc.Items.Add($n) }
    $dlg.Controls.Add($sc)
    $null = New-ManLabel $dlg 'Slots' 330 120 80
    $num = New-Object System.Windows.Forms.NumericUpDown
    $num.Name = 'numSlots'; $num.Minimum = 1; $num.Maximum = 60; $num.Value = 30
    $num.Location = New-Object System.Drawing.Point(330, 140); $num.Size = New-Object System.Drawing.Size(70, 24)
    $dlg.Controls.Add($num)
    $null = New-ManLabel $dlg "OU in Google: pick one of the school's, or type one (blank: the school's top-level OU)" 16 174 488
    # The school's OUs, from schools.csv and the saved copy of Google's list.
    $ou = New-OuCombo $dlg 'cboCartOu' 16 194 386
    $newOu = New-ManButton $dlg 'btnNewOu' 'New OU...' 410 192 94 28
    $err = New-ManLabel $dlg '' 16 224 488 36
    $err.ForeColor = [System.Drawing.Color]::Firebrick
    $save = New-ManButton $dlg 'btnSave' 'Save' 316 260 90 32
    $cancel = New-ManButton $dlg 'btnCancel' 'Cancel' 414 260 90 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $cancel
    if ($Cart) {
        $id.Text = $Cart.Id; $id.ReadOnly = $true
        $nm.Text = $Cart.Name; $sc.Text = $Cart.School; $num.Value = [Math]::Max(1, [Math]::Min(60, [int]$Cart.Slots)); $ou.Text = $Cart.Ou
    } else { $sc.Text = "$($script:StageSchool)" }
    Set-OuComboItems $ou $sc.Text
    $sc.Add_TextChanged({ Set-OuComboItems $script:CartEd.Ou $script:CartEd.School.Text })
    $script:CartEd = @{ Dialog = $dlg; Id = $id; Name = $nm; School = $sc; Slots = $num; Ou = $ou; NewOu = $newOu; Error = $err; Saved = $null }
    $script:CartEd.DoNewOu = {
        # Make an OU in Google for this cart, under the school's top-level OU
        # unless another parent is picked, and put it in the OU box.
        $e = $script:CartEd
        $s = if ($e.School.Text.Trim()) { Find-School $e.School.Text } else { $null }
        $parent = if ("$($e.Ou.Text)".Trim().StartsWith('/')) { "$($e.Ou.Text)".Trim() } elseif ($s -and $s.Top) { [string]$s.Top } else { '/' }
        $pick = Read-NewOu -Parent $parent -School $e.School.Text -Owner $e.Dialog
        if (-not $pick) { return }
        try {
            $path = New-GoogleOrgUnit -Name $pick.Name -Parent $pick.Parent
            Set-OuComboItems $e.Ou $e.School.Text
            $e.Ou.Text = $path
            $e.Error.ForeColor = [System.Drawing.Color]::DarkGreen
            $e.Error.Text = "Made $path in Google. Save the cart to use it."
        } catch {
            $e.Error.ForeColor = [System.Drawing.Color]::Firebrick
            $e.Error.Text = "OU NOT MADE: $($_.Exception.Message)"
        }
    }
    $newOu.Add_Click({ & $script:CartEd.DoNewOu })
    $script:CartEd.DoSave = {
        try {
            $c = Set-Cart -Id $script:CartEd.Id.Text -Name $script:CartEd.Name.Text -School $script:CartEd.School.Text -Slots ([int]$script:CartEd.Slots.Value) -Ou $script:CartEd.Ou.Text
            $script:CartEd.Saved = $c
            $script:CartEd.Dialog.DialogResult = [System.Windows.Forms.DialogResult]::OK
        } catch { $script:CartEd.Error.Text = $_.Exception.Message }
    }
    $save.Add_Click({ & $script:CartEd.DoSave })
    return $script:CartEd
}

# ---------------------------------------------------------------- the station's side of one device

function Get-ManageStationText($Target) {
    if (-not $Target.Tagged) {
        $t = if ($Target.Note -and "$($Target.Note)" -notlike 'Not tagged at this station*') { "$($Target.Note)`r`n`r`n" } else { '' }
        return "NOT TAGGED AT THIS STATION`r`n`r`n${t}Found by its serial only. Disable, re-enable, deprovision, wipe users and reboot still work in Google by the serial."
    }
    $a = $Target.AssetId
    $l = New-Object System.Collections.ArrayList
    [void]$l.Add("ASSET $a - serial $($Target.Serial)")
    [void]$l.Add('')
    $cond = Get-DeviceCondition $a
    $iss = if ($script:IssuedByAsset.ContainsKey($a)) { $script:IssuedByAsset[$a] } else { $null }
    $state = if ($cond) { Format-DeviceCondition $cond } elseif ($iss) { 'Handed out' } elseif (Test-SpareDevice $a) { 'Spare' } elseif (Get-DeviceCart $a) { 'In a cart' } else { 'Tagged' }
    if (${function:Get-DeviceType}) { $ty = Get-DeviceType $a; if ($ty) { [void]$l.Add("Type:       $ty$(if (-not (Test-GoogleType $ty)) { ' (station only, not in Google)' })") } }
    [void]$l.Add("Status:     $state")
    if ($iss) { [void]$l.Add("Has it:     $($iss.Name) ($($iss.StudentId))$(if ("$($iss.At)".Length -ge 10) { ", since $(Format-LocalTime $iss.At)" })") }
    $dc = Get-DeviceCart $a
    if ($dc) { [void]$l.Add("Cart:       $(Format-SlotLabel $dc.Cart $dc.Slot) (cart $($dc.Cart.Id), $($dc.Cart.School))") }
    $p = if ($script:PlaceByAsset) { $script:PlaceByAsset[$a] } else { $null }
    if ($p) {
        [void]$l.Add("Last $(if ($p.Action -eq 'Issued') { 'hand-out' } else { 'check-in' }): $(Format-LocalTime $p.At)")
        if ($p.Location) { [void]$l.Add("  location  $($p.Location)") }
        if ($p.OU) { [void]$l.Add("  OU        $($p.OU)") }
    }
    if ($script:AssignedAt.ContainsKey($a)) { [void]$l.Add("Tagged:     $($script:AssignedAt[$a])") }
    if (${function:Get-TouchSummary}) {
        # Everything done to it here (24-Audit.ps1).
        $ts = Get-TouchSummary $a ([string]$Target.Serial)
        if ($ts.Last) { [void]$l.Add("Touches:    $($ts.Count), last $(Format-ReportDate $ts.Last.When) by $($ts.Last.By) ($($ts.Last.What))") }
        if ($ts.LastMaintenance) { [void]$l.Add("Maintenance: $($ts.Maintenance), last $($ts.LastMaintenance.What) $(Format-ReportDate $ts.LastMaintenance.When)$(if ($ts.LastMaintenance.Ticket) { ", ticket #$($ts.LastMaintenance.Ticket)" })") }
    }
    return ($l -join "`r`n")
}

# ---------------------------------------------------------------- the window

function New-ManageWindow {
    # Built but not shown (the tests use it as is). -Device: look this one up first.
    param([string]$Device = '')
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Manage Chromebooks'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(900, 652)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $who = New-ManLabel $dlg '' 12 12 700 36 -Bold
    $who.Name = 'lblWho'
    $btnG = New-ManButton $dlg 'btnGoogle' 'Google sign-in...' 740 12 148 30
    # Recycling a pile of Chromebooks (22-Recycle.ps1) is device work, so it
    # opens from here rather than the File menu.
    $btnRec = New-ManButton $dlg 'btnRecycle' 'Recycle Chromebooks...' 576 12 156 30
    # Audit a pile (24-Audit.ps1): look each one up, flag what doesn't add up.
    $btnAud = New-ManButton $dlg 'btnAudit' 'Audit devices...' 440 12 128 30
    # Collection day (35-Collection.ps1): get devices back from a group, with progress.
    $btnCol = New-ManButton $dlg 'btnCollection' 'Collection day...' 296 12 136 30

    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Name = 'tabsManage'
    $tabs.Location = New-Object System.Drawing.Point(12, 54); $tabs.Size = New-Object System.Drawing.Size(876, 550)
    $dlg.Controls.Add($tabs)
    $pDev = New-Object System.Windows.Forms.TabPage 'Device'; $pDev.BackColor = [System.Drawing.Color]::White
    # Find a student by name and see their devices (30-StudentLookup.ps1).
    $pStu = New-Object System.Windows.Forms.TabPage 'Student'; $pStu.BackColor = [System.Drawing.Color]::White
    $pCart = New-Object System.Windows.Forms.TabPage 'Carts'; $pCart.BackColor = [System.Drawing.Color]::White
    $pBat = New-Object System.Windows.Forms.TabPage 'Batch'; $pBat.BackColor = [System.Drawing.Color]::White
    $pRep = New-Object System.Windows.Forms.TabPage 'Reports'; $pRep.BackColor = [System.Drawing.Color]::White
    foreach ($p in @($pDev, $pStu, $pCart, $pBat, $pRep)) { $tabs.TabPages.Add($p) }

    $close = New-ManButton $dlg 'btnClose' 'Close' 792 612 96 32
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $close

    # ---- Device
    $null = New-ManLabel $pDev 'Scan or type an asset tag or serial' 10 10 400
    $txtDev = New-ManText $pDev 'txtDevice' 10 30 600 30 -MonoSize 14
    $txtDev.Text = $Device
    $btnFind = New-ManButton $pDev 'btnFind' 'Look up' 618 29 140 32
    $null = New-ManLabel $pDev 'At the station' 10 72 110 -Bold
    # Who has it, as a link to them on the Student tab (Refresh fills it).
    $lnkStu = New-Object System.Windows.Forms.LinkLabel
    $lnkStu.Name = 'lnkDevStudent'
    $lnkStu.Location = New-Object System.Drawing.Point(122, 72); $lnkStu.Size = New-Object System.Drawing.Size(308, 18)
    $lnkStu.AutoEllipsis = $true; $lnkStu.Visible = $false
    $lnkStu.LinkBehavior = 'HoverUnderline'
    if ($script:Theme) { $lnkStu.LinkColor = $script:Theme.Cobalt; $lnkStu.ActiveLinkColor = $script:Theme.Cobalt }
    $lnkStu.Add_LinkClicked({ if ("$($this.Tag)") { Open-ManageLink 'Student' ([string]$this.Tag) } })
    $pDev.Controls.Add($lnkStu)
    $txtSt = New-ManPanel $pDev 'txtStation' 10 92 420 254
    $bMaint = New-ManButton $pDev 'btnDevMaint' 'Log maintenance...' 10 352 120
    # The station's own status: broken, repair, lost or stolen... (Get-DeviceStatusChoices).
    $bStat = New-ManButton $pDev 'btnDevStatus' 'Status...' 136 352 72
    $bTouch = New-ManButton $pDev 'btnDevTouches' 'Touch history' 214 352 100
    # A Chromebook found in Google: every account recently signed in to it.
    # An iPad or Mac found in Jamf: Profiles, apps (wide enough for either).
    $bRecent = New-ManButton $pDev 'btnDevRecentUsers' 'Recent users' 320 352 104
    # Each from the one before (the look may widen a button for its icon).
    $bStat.Left = $bMaint.Right + 6; $bTouch.Left = $bStat.Right + 6; $bRecent.Left = $bTouch.Right + 6
    # Recent users keeps its width; the panel above may be narrowed later.
    # 'In Jamf' for an iPad or Mac (DoFind).
    $lblGd = New-ManLabel $pDev 'In Google Admin' 438 72 300 -Bold
    $txtGd = New-ManPanel $pDev 'txtGoogleDevice' 438 92 418 290
    $bUpd = New-ManButton $pDev 'btnDevUpdate' 'Update Google...' 10 390 128
    $bIn = New-ManButton $pDev 'btnDevCartIn' 'Put in cart...' 144 390 112
    $bOut = New-ManButton $pDev 'btnDevCartOut' 'Take out of cart' 262 390 124
    $bDis = New-ManButton $pDev 'btnDevDisable' 'Disable' 392 390 86
    $bRe = New-ManButton $pDev 'btnDevReenable' 'Re-enable' 484 390 92
    $bDep = New-ManButton $pDev 'btnDevDeprovision' 'Deprovision...' 582 390 112
    $bWipe = New-ManButton $pDev 'btnDevWipeUsers' 'Wipe users' 700 390 88
    $bBoot = New-ManButton $pDev 'btnDevReboot' 'Reboot' 794 390 62
    $txtDr = New-ManText $pDev 'txtDevResult' 10 428 846 80 -Multi -ReadOnly -MonoSize 9

    # ---- Carts
    $lvC = New-ManList $pCart 'lvCarts' 10 10 420 220 @('Cart', 70, 'Name', 150, 'School', 120, 'In it', 60)
    $lvC.MultiSelect = $false
    $bNew = New-ManButton $pCart 'btnCartNew' 'New cart...' 10 236 96
    $bEdit = New-ManButton $pCart 'btnCartEdit' 'Edit...' 112 236 76
    $bDel = New-ManButton $pCart 'btnCartDelete' 'Delete' 194 236 76
    $bLab = New-ManButton $pCart 'btnCartLabels' 'Print labels...' 276 236 110
    $lvS = New-ManList $pCart 'lvSlots' 438 10 418 220 @('Slot', 46, 'Asset', 76, 'Serial', 120, 'Handed out to', 150)
    $bSOut = New-ManButton $pCart 'btnSlotOut' 'Take out' 438 236 96
    $lCs = New-ManLabel $pCart 'Scan a device to put it in this cart' 10 278 420
    $txtCs = New-ManText $pCart 'txtCartScan' 10 298 250 28 -MonoSize 12
    $lSl = New-ManLabel $pCart 'Slot' 268 304 32
    $numS = New-Object System.Windows.Forms.NumericUpDown
    $numS.Name = 'numCartSlot'; $numS.Minimum = 0; $numS.Maximum = 60; $numS.Value = 0
    $numS.Location = New-Object System.Drawing.Point(302, 300); $numS.Size = New-Object System.Drawing.Size(56, 24)
    $pCart.Controls.Add($numS)
    $bPut = New-ManButton $pCart 'btnCartPut' 'Put in' 364 297 66
    $lS0 = New-ManLabel $pCart 'Slot 0 = the next empty one.' 10 330 420
    $lAu = New-ManLabel $pCart 'Audit: scan every device in the cart, then Check cart' 10 356 420
    $txtAu = New-ManText $pCart 'txtAudit' 10 376 300 132 -Multi -MonoSize 10
    $bAud = New-ManButton $pCart 'btnAudit' 'Check cart' 318 376 112
    $bAuC = New-ManButton $pCart 'btnAuditClear' 'Clear' 318 412 112
    $txtCr = New-ManText $pCart 'txtCartResult' 438 278 418 230 -Multi -ReadOnly -MonoSize 9
    # The tab grows with the window: two columns, the lists taller and wider.
    $script:CartsLayout = @{ Page = $pCart; Carts = $lvC; New = $bNew; Edit = $bEdit; Del = $bDel; Labels = $bLab; Slots = $lvS; SlotOut = $bSOut
        ScanLabel = $lCs; Scan = $txtCs; SlotLabel = $lSl; Slot = $numS; Put = $bPut; Slot0 = $lS0; AuditLabel = $lAu; Audit = $txtAu
        AuditRun = $bAud; AuditClear = $bAuC; Result = $txtCr }
    $pCart.Add_Resize({ Set-CartsLayout })
    Set-CartsLayout

    # ---- Batch
    $null = New-ManLabel $pBat 'Scan devices, one per line (asset tags or serials)' 10 10 310
    $txtL = New-ManText $pBat 'txtBatchList' 10 30 300 444 -Multi -MonoSize 11
    $lblN = New-ManLabel $pBat '0 devices' 10 484 190
    $bClr = New-ManButton $pBat 'btnBatchClear' 'Clear list' 210 478 100
    $lblDo = New-ManLabel $pBat 'Do this to every device on the list' 326 10 300
    $cboA = New-Object System.Windows.Forms.ComboBox
    $cboA.Name = 'cboBatchAction'; $cboA.DropDownStyle = 'DropDownList'
    $cboA.Location = New-Object System.Drawing.Point(326, 30); $cboA.Size = New-Object System.Drawing.Size(360, 24)
    $script:ManageBatchActions = [ordered]@{
        'Update Google (what the station is sure of)' = 'UpdateGoogle'
        'Update Jamf (iPads and Macs)'               = 'UpdateJamf'
        'Move to an OU in Google'                    = 'Move'
        'Disable in Google'                          = 'Disable'
        'Re-enable in Google'                        = 'Reenable'
        'Deprovision in Google...'                   = 'Deprovision'
        'Wipe users in Google'                       = 'WipeUsers'
        'Reboot in Google'                           = 'Reboot'
        'Put in a cart (next empty slots)'           = 'CartIn'
        'Take out of their carts'                    = 'CartOut'
    }
    foreach ($k in @($script:ManageBatchActions.Keys)) { [void]$cboA.Items.Add([string]$k) }
    $cboA.SelectedIndex = 0
    $pBat.Controls.Add($cboA)
    $bRun = New-ManButton $pBat 'btnBatchRun' 'Run on the list...' 696 28 160 30
    $lblP = New-ManLabel $pBat '' 326 64 530
    $txtOu = New-OuCombo $pBat 'cboBatchOu' 326 84 530
    $cboC = New-Object System.Windows.Forms.ComboBox
    $cboC.Name = 'cboBatchCart'; $cboC.DropDownStyle = 'DropDownList'
    $cboC.Location = New-Object System.Drawing.Point(326, 84); $cboC.Size = New-Object System.Drawing.Size(360, 24)
    $pBat.Controls.Add($cboC)
    $txtBr = New-ManText $pBat 'txtBatchResult' 326 118 530 390 -Multi -ReadOnly -MonoSize 9

    # ---- Reports
    $lblCache = New-ManLabel $pRep '' 10 10 680 34
    $lblCache.Name = 'lblCache'
    $bRef = New-ManButton $pRep 'btnRefresh' 'Refresh from Google' 700 10 156 32
    $cboR = New-Object System.Windows.Forms.ComboBox
    $cboR.Name = 'cboReport'; $cboR.DropDownStyle = 'DropDownList'
    $cboR.Location = New-Object System.Drawing.Point(10, 52); $cboR.Size = New-Object System.Drawing.Size(470, 24)
    $cboR.DropDownWidth = 640
    # Every report, by group (36-ReportsHub.ps1); the Chromebook ones alone before it loads.
    if (${function:Get-ReportCatalog}) { $cboR.MaxDropDownItems = 30; foreach ($e in @(Get-ReportCatalog)) { [void]$cboR.Items.Add((Format-ReportChoice $e)) } }
    else { foreach ($k in @($script:FleetReports.Keys)) { [void]$cboR.Items.Add([string]$script:FleetReports[$k]) } }
    $cboR.SelectedIndex = 0
    $pRep.Controls.Add($cboR)
    $lblNum = New-ManLabel $pRep 'Days' 490 56 56
    $numR = New-Object System.Windows.Forms.NumericUpDown
    $numR.Name = 'numReport'; $numR.Minimum = 1; $numR.Maximum = 999; $numR.Value = 30
    $numR.Location = New-Object System.Drawing.Point(548, 52); $numR.Size = New-Object System.Drawing.Size(64, 24)
    $pRep.Controls.Add($numR)
    # Students without a device: also list the ones marked as not needing one.
    $chkRm = New-Object System.Windows.Forms.CheckBox
    $chkRm.Name = 'chkReportMarked'; $chkRm.Text = 'Show skipped'; $chkRm.Visible = $false
    $chkRm.Location = New-Object System.Drawing.Point(490, 54); $chkRm.Size = New-Object System.Drawing.Size(124, 22)
    $pRep.Controls.Add($chkRm)
    $bShow = New-ManButton $pRep 'btnReportShow' 'Show' 620 50 80
    # Needs reconciling: the hand-outs and check-ins Google wasn't told about, again.
    $bRetry = New-ManButton $pRep 'btnRetryGoogle' 'Retry Google updates' 706 50 150
    # Filters: Find text, a school or OU, a status, a model.
    $null = New-ManLabel $pRep 'Filter' 10 92 40
    $txtRf = New-ManText $pRep 'txtReportFind' 50 88 156 24
    $cboRp = New-Object System.Windows.Forms.ComboBox
    $cboRp.Name = 'cboReportPlace'; $cboRp.DropDownStyle = 'DropDownList'; $cboRp.MaxDropDownItems = 20
    $cboRp.Location = New-Object System.Drawing.Point(212, 88); $cboRp.Size = New-Object System.Drawing.Size(250, 24)
    $cboRs = New-Object System.Windows.Forms.ComboBox
    $cboRs.Name = 'cboReportStatus'; $cboRs.DropDownStyle = 'DropDownList'
    $cboRs.Location = New-Object System.Drawing.Point(468, 88); $cboRs.Size = New-Object System.Drawing.Size(126, 24)
    $cboRm = New-Object System.Windows.Forms.ComboBox
    $cboRm.Name = 'cboReportModel'; $cboRm.DropDownStyle = 'DropDownList'; $cboRm.MaxDropDownItems = 20
    $cboRm.Location = New-Object System.Drawing.Point(600, 88); $cboRm.Size = New-Object System.Drawing.Size(180, 24)
    foreach ($c in @($cboRp, $cboRs, $cboRm)) { $pRep.Controls.Add($c) }
    $bRclr = New-ManButton $pRep 'btnReportClearFilter' 'Clear' 786 86 70 28
    $lvR = New-ManList $pRep 'lvReport' 10 120 846 352 @('Asset', 64, 'Serial', 110, 'Status', 96, 'OU', 170, 'Location', 130, 'User', 80, 'Last sync', 86, 'Updates to', 80, 'Issue', 320, 'Model', 150)
    $lblRc = New-ManLabel $pRep '' 10 482 300 24
    $bOpen = New-ManButton $pRep 'btnReportOpen' 'Open' 316 478 60
    $bCopy = New-ManButton $pRep 'btnReportCopy' 'Copy rows' 382 478 90
    $bExp = New-ManButton $pRep 'btnReportExport' 'Export CSV' 478 478 110
    $bTo = New-ManButton $pRep 'btnReportToBatch' 'Send to Batch list' 594 478 126
    $bExp.Width = 110; $bTo.Left = 594
    $bSkip = New-ManButton $pRep 'btnReportSkip' 'Doesn''t need one...' 726 478 130
    $bSkip.Visible = $false

    $script:ManUi = @{
        Form = $dlg; Who = $who; Google = $btnG; Recycle = $btnRec; AuditAll = $btnAud; Collect = $btnCol; Tabs = $tabs; Close = $close
        Dev = $txtDev; Find = $btnFind; Station = $txtSt; DevStudent = $lnkStu; GoogleDev = $txtGd; GoogleHead = $lblGd; DevResult = $txtDr
        DevUpdate = $bUpd; DevCartIn = $bIn; DevCartOut = $bOut; DevDisable = $bDis; DevReenable = $bRe; DevDeprovision = $bDep; DevWipeUsers = $bWipe; DevReboot = $bBoot; DevMaint = $bMaint; DevTouches = $bTouch; DevRecent = $bRecent
        Carts = $lvC; CartNew = $bNew; CartEdit = $bEdit; CartDelete = $bDel; CartLabels = $bLab; Slots = $lvS; SlotOut = $bSOut
        CartScan = $txtCs; CartSlot = $numS; CartPut = $bPut; Audit = $txtAu; AuditRun = $bAud; AuditClear = $bAuC; CartResult = $txtCr
        List = $txtL; ListCount = $lblN; ListClear = $bClr; Action = $cboA; Run = $bRun; ParamLabel = $lblP; Ou = $txtOu; Cart = $cboC; BatchResult = $txtBr
        CacheLabel = $lblCache; CacheRefresh = $bRef; Report = $cboR; NumLabel = $lblNum; Number = $numR; Show = $bShow; Retry = $bRetry; ReportList = $lvR; ReportCount = $lblRc; Export = $bExp; ToBatch = $bTo
        ReportMarked = $chkRm; ReportSkip = $bSkip; ReportFind = $txtRf; ReportPlace = $cboRp; ReportStatus = $cboRs; ReportModel = $cboRm; ReportClear = $bRclr; ReportCopy = $bCopy; ReportOpen = $bOpen
        Target = $null; Live = $null; ReportRows = @(); ReportKind = ''; LastExport = ''; ReportItems = @(); ReportSort = $null; ReportFilling = $false
        DevPage = $pDev; BatchPage = $pBat; ReportPage = $pRep; DoLabel = $lblDo; CartPage = $pCart; StuPage = $pStu
    }
    if (${function:Add-ManageStudentTab}) { Add-ManageStudentTab $pStu }
    if (${function:Add-ManageRepairsTab}) { Add-ManageRepairsTab $script:ManUi; Set-RepairsLayout $script:ManUi; & $script:ManUi.RepFill }
    # Asset IDs, serials and students in the lists open in Manage when clicked.
    Set-ListLinks $lvS @{ 1 = 'Device'; 2 = 'Device'; 3 = 'Student' }
    Set-ListLinks $lvR @{ 0 = 'Device'; 1 = 'Device'; 5 = 'Student' }
    # Every tab grows with the window (Set-CartsLayout and the three above).
    Enable-ListFill $lvR -Fill 8
    $pDev.Add_Resize({ Set-DeviceLayout })
    $pBat.Add_Resize({ Set-BatchLayout })
    $pRep.Add_Resize({ Set-ReportsLayout })
    Set-DeviceLayout; Set-BatchLayout; Set-ReportsLayout

    # ---------------- shared
    $script:ManUi.Say = {
        param($box, [string]$text)
        $box.Text = $text
        [System.Windows.Forms.Application]::DoEvents()
    }
    $script:ManUi.Refresh = {
        $u = $script:ManUi
        $u.Who.Text = Get-GoogleSignInText
        $signed = [bool](Read-GoogleSignIn)
        $t = $u.Target
        $tagged = [bool]($t -and $t.Tagged)
        $one = [bool]($u.Live -and $u.Live.Device)
        $st = if ($one) { "$($u.Live.Device.Status)" } else { '' }
        # An iPad or Mac found in Jamf: the button is Update Jamf... (29-JamfEdit.ps1).
        if ($u.JamfDev) { $u.DevUpdate.Text = 'Update Jamf...'; $u.DevUpdate.Enabled = $tagged -and (Test-JamfWriteReady) }
        else { $u.DevUpdate.Text = 'Update Google...'; $u.DevUpdate.Enabled = $signed -and $tagged -and $one }
        $u.DevCartIn.Enabled = $tagged -and @($script:Carts.Keys).Count -gt 0
        $u.DevCartOut.Enabled = $tagged -and [bool](Get-DeviceCart $t.AssetId)
        $u.DevDisable.Enabled = $signed -and $one -and $st -eq 'ACTIVE'
        $u.DevReenable.Enabled = $signed -and $one -and $st -eq 'DISABLED'
        $u.DevDeprovision.Enabled = $signed -and $one -and ($script:GoogleStatusActions.Deprovision.From -contains $st)
        $u.DevWipeUsers.Enabled = $signed -and $one -and $st -eq 'ACTIVE'
        $u.DevReboot.Enabled = $signed -and $one -and $st -eq 'ACTIVE'
        # An iPad or Mac found in Jamf: the button is Profiles, apps (26-Jamf.ps1).
        if ($u.JamfDev) { $u.DevRecent.Text = 'Profiles, apps'; $u.DevRecent.Enabled = $true }
        else { $u.DevRecent.Text = 'Recent users'; $u.DevRecent.Enabled = $signed -and $one }
        $u.CacheRefresh.Enabled = $signed
        $u.CacheLabel.Text = Format-CacheAge (Read-GoogleDeviceCache)
        # Handed out: who to, as a link to them on the Student tab.
        $a = if ($tagged) { [string]$t.AssetId } else { '' }
        if ($a -and $script:IssuedByAsset.ContainsKey($a)) {
            $h = $script:IssuedByAsset[$a]
            $pre = 'Handed out to '
            $u.DevStudent.Text = "$pre$($h.Name) ($($h.StudentId))"
            $u.DevStudent.LinkArea = New-Object System.Windows.Forms.LinkArea($pre.Length, ($u.DevStudent.Text.Length - $pre.Length))
            $u.DevStudent.Tag = [string]$h.StudentId
            $u.DevStudent.Visible = $true
        } else { $u.DevStudent.Visible = $false; $u.DevStudent.Tag = '' }
    }

    # ---------------- Device
    $script:ManUi.DoFind = {
        $u = $script:ManUi
        $u.Target = $null; $u.Live = $null; $u.JamfDev = $null; $u.DevResult.Text = ''
        $u.GoogleHead.Text = 'In Google Admin'
        $v = $u.Dev.Text.Trim()
        if (-not $v) { $u.Station.Text = ''; $u.GoogleDev.Text = ''; & $u.Refresh; return }
        $t = Resolve-ManageTarget $v
        # Another type than Working on (27-WorkType.ps1): not shown, nothing to act on.
        $wt = if ($t.Tagged -and ${function:Get-WrongWorkTypeText}) { Get-WrongWorkTypeText $t.AssetId } else { '' }
        if ($wt) { $u.Station.Text = "WRONG DEVICE TYPE`r`n`r`n$wt"; $u.GoogleDev.Text = ''; & $u.Refresh; return }
        $u.Target = $t
        $u.Station.Text = Get-ManageStationText $t
        if (-not $t.Serial) { $u.GoogleDev.Text = $t.Note }
        elseif ($t.Tagged -and ${function:Test-DeviceUsesGoogle} -and -not (Test-DeviceUsesGoogle $t.AssetId)) {
            # An iPad or Mac: Jamf's side instead, when signed in to Jamf (26-Jamf.ps1).
            $ty = Get-DeviceType $t.AssetId
            if (${function:Test-JamfType} -and (Test-JamfType $ty)) { $u.GoogleHead.Text = 'In Jamf' }
            if (${function:Test-JamfType} -and (Test-JamfType $ty) -and (Test-JamfReady)) {
                & $u.Say $u.GoogleDev 'Looking it up in Jamf...'
                try {
                    $jd = Find-JamfDevice -Serial $t.Serial -Kind (Get-JamfKind $ty)
                    $u.JamfDev = $jd
                    $u.GoogleDev.Text = Format-JamfLookup $t.Serial $jd
                }
                catch { $u.GoogleDev.Text = "COULD NOT LOOK IT UP IN JAMF`r`n`r`n$($_.Exception.Message)" }
            }
            elseif (${function:Test-JamfType} -and (Test-JamfType $ty)) { $u.GoogleDev.Text = "$(Get-NotInGoogleText $t.AssetId)`r`n`r`nSign in to Jamf (Setup > Jamf sign-in...) to see it in Jamf." }
            else { $u.GoogleDev.Text = Get-NotInGoogleText $t.AssetId }
        }
        elseif (-not (Read-GoogleSignIn)) { $u.GoogleDev.Text = 'Not signed in to Google. Press Google sign-in... (top right).' }
        else {
            & $u.Say $u.GoogleDev 'Looking it up in Google...'
            try {
                $found = Find-GoogleDevice $t.Serial
                $devs = @($found)
                $u.GoogleDev.Text = Format-GoogleLookup -Serial $t.Serial -AssetId $t.AssetId -Devices $devs
                if ($devs.Count -eq 1) {
                    $u.Live = @{ Device = $devs[0] }
                    $lc = Get-GoogleLastCommand $devs[0]
                    if ($lc) { $u.GoogleDev.Text += "`r`n`r`n$lc" }
                }
                elseif ($devs.Count -gt 1) { $u.GoogleDev.Text += "`r`n`r`nSeveral devices have this serial: change them in the Admin console." }
            } catch { $u.GoogleDev.Text = "COULD NOT LOOK IT UP`r`n`r`n$($_.Exception.Message)" }
        }
        & $u.Refresh
        $u.Dev.SelectAll(); $u.Dev.Focus() | Out-Null
    }
    $script:ManUi.DoDevUpdate = {
        param([switch]$NoShow)
        $u = $script:ManUi
        if (-not $u.DevUpdate.Enabled) { return $null }
        if ($u.JamfDev) {
            $w = New-JamfUpdateDialog -AssetId $u.Target.AssetId -Device $u.JamfDev
            if ($NoShow) { return $w }
            [void]$w.Dialog.ShowDialog($u.Form)
            $res = $w.Result
            $w.Dialog.Dispose(); $script:JamfUpd = $null
            if ($res) { & $u.DoFind; $u.DevResult.Text = $res.Text }
            return $null
        }
        $w = New-GoogleUpdateDialog -AssetId $u.Target.AssetId -Device $u.Live.Device
        if ($NoShow) { return $w }
        [void]$w.Dialog.ShowDialog($u.Form)
        $sent = [bool]$w.Result
        $w.Dialog.Dispose()
        if ($sent) { & $u.DoFind; $u.DevResult.Text = 'Sent to Google. What Google shows now is on the right.' }
        return $null
    }
    $script:ManUi.DoDevCartIn = {
        $u = $script:ManUi
        if (-not $u.DevCartIn.Enabled) { return }
        $pick = Read-ManageCart 'Put in a cart'
        if (-not $pick) { return }
        try {
            $r = Add-DeviceToCart -Device $u.Target.AssetId -CartId $pick.CartId -Slot $pick.Slot
            $u.Station.Text = Get-ManageStationText $u.Target
            $g = Invoke-CartGoogleSync $r.AssetId
            $u.DevResult.Text = if ($g) { "$($r.Text)`r`n$g" } else { "$($r.Text)`r`nUpdate Google is off: press Update Google... to send the cart's location, slot label and OU to Google." }
        } catch { $u.DevResult.Text = "NOT PUT IN A CART: $($_.Exception.Message)" }
        & $u.Refresh
    }
    $script:ManUi.DoDevCartOut = {
        $u = $script:ManUi
        if (-not $u.DevCartOut.Enabled) { return }
        if (-not (Confirm-ManageAction 'Take out of cart' "Take $($u.Target.AssetId) out of $(Format-DeviceCart $u.Target.AssetId)?")) { return }
        try {
            $u.DevResult.Text = Remove-DeviceFromCart $u.Target.AssetId
            $u.Station.Text = Get-ManageStationText $u.Target
        } catch { $u.DevResult.Text = "NOT TAKEN OUT: $($_.Exception.Message)" }
        & $u.Refresh
    }
    $script:ManUi.DoDevStatus = {
        param([string]$Action)
        $u = $script:ManUi
        $t = $u.Target
        $name = Format-TargetName $t
        $reason = ''; $decom = $false; $comment = ''
        if ($Action -eq 'Deprovision') {
            $c = Read-DeprovisionChoice 1
            if (-not $c) { return }
            $reason = $c.Reason; $decom = $c.Decommission; $comment = "$($c.Comment)"
        } elseif ($Action -eq 'Disable') {
            $c = Read-DisableChoice 1
            if (-not $c) { return }
            $comment = "$($c.Comment)"
        } else {
            if (-not (Confirm-ManageAction "$Action in Google" "Re-enable $name in Google?`r`n`r`nIt can be signed in to again.")) { return }
        }
        & $u.Say $u.DevResult "Sending to Google..."
        try {
            $r = Invoke-GoogleStatusChange -Targets @($t) -Action $Action -Reason $reason
            $txt = $r.Text
            $nt = Add-StatusChangeNotes $r.Results $Action $reason $comment
            if ($nt) { $txt += "`r`n" + $nt }
            if ($decom) { $txt += "`r`n" + (Set-DecommissionedAfterDeprovision $r.Results -Note (Get-DeprovisionStationNote $comment)) }
            & $u.DoFind
            $u.DevResult.Text = $txt
        } catch { $u.DevResult.Text = "NOTHING SENT: $($_.Exception.Message)"; & $u.Refresh }
    }
    $script:ManUi.DoDevCommand = {
        param([string]$Command)
        $u = $script:ManUi
        $name = Format-TargetName $u.Target
        if (-not (Confirm-ManageAction "$($script:GoogleDeviceCommands[$Command].Title) in Google" (Get-DeviceCommandQuestion $Command $name))) { return }
        & $u.Say $u.DevResult 'Sending to Google...'
        try {
            $r = Invoke-GoogleDeviceCommand -Targets @($u.Target) -Command $Command
            & $u.DoFind
            $u.DevResult.Text = $r.Text
        } catch { $u.DevResult.Text = "NOTHING SENT: $($_.Exception.Message)"; & $u.Refresh }
    }
    $script:ManUi.DoDevRecent = {
        # Read from Google each time; shown in the result box, never saved.
        # An iPad or Mac: its profiles, apps and groups from Jamf, in a window.
        param([scriptblock]$Test = $null)
        $u = $script:ManUi
        if (-not $u.DevRecent.Enabled) { return }
        $t = $u.Target
        if ($u.JamfDev) {
            & $u.Say $u.DevResult 'Asking Jamf for its profiles and apps...'
            try { $setup = Get-JamfDeviceSetup $u.JamfDev }
            catch { $u.DevResult.Text = "PROFILES AND APPS NOT READ: $($_.Exception.Message)"; return }
            $u.DevResult.Text = Format-JamfSetupCount $setup
            Show-JamfSetupWindow -Device $u.JamfDev -Setup $setup -Title (Format-TargetName $t) -Owner $u.Form -Test $Test
            return
        }
        & $u.Say $u.DevResult 'Asking Google for the recent users...'
        try {
            $users = Get-GoogleRecentUsers ([string]$u.Live.Device.DeviceId)
            $sid = if ($t.Tagged -and $script:IssuedByAsset.ContainsKey([string]$t.AssetId)) { [string]$script:IssuedByAsset[[string]$t.AssetId].StudentId } else { '' }
            $u.DevResult.Text = Format-RecentUsers -Users $users -Name (Format-TargetName $t) -StudentMail (Get-StudentMailGuess $sid)
        } catch { $u.DevResult.Text = "RECENT USERS NOT READ: $($_.Exception.Message)" }
    }
    $btnFind.Add_Click({ & $script:ManUi.DoFind })
    $bRecent.Add_Click({ & $script:ManUi.DoDevRecent })
    $txtDev.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Return') { $e.SuppressKeyPress = $true; & $script:ManUi.DoFind } })
    $bUpd.Add_Click({ $null = & $script:ManUi.DoDevUpdate })
    $bIn.Add_Click({ & $script:ManUi.DoDevCartIn })
    $bOut.Add_Click({ & $script:ManUi.DoDevCartOut })
    $bDis.Add_Click({ & $script:ManUi.DoDevStatus 'Disable' })
    $bRe.Add_Click({ & $script:ManUi.DoDevStatus 'Reenable' })
    $bDep.Add_Click({ & $script:ManUi.DoDevStatus 'Deprovision' })
    $bWipe.Add_Click({ & $script:ManUi.DoDevCommand 'WipeUsers' })
    $bBoot.Add_Click({ & $script:ManUi.DoDevCommand 'Reboot' })
    $bMaint.Add_Click({
        $u = $script:ManUi; $t = $u.Target
        if (-not $t -or -not "$($t.AssetId)$($t.Serial)") { $u.DevResult.Text = 'Look up a device first.'; return }
        $n = Show-MaintenanceDialog -Targets @(@{ AssetId = [string]$t.AssetId; Serial = [string]$t.Serial }) -Owner $u.Form
        if ($n) { $u.DevResult.Text = 'Maintenance logged.' }
        # A ticket may have been set on an earlier entry even when nothing was logged.
        $u.Station.Text = Get-ManageStationText $t
    })
    # Status...: the same choices as the main list's right-click menu, for the
    # device looked up. Built each time, so it matches the device as it is now.
    $script:ManUi.DoDevStatusMenu = {
        $u = $script:ManUi; $t = $u.Target
        if (-not $t -or -not "$($t.AssetId)$($t.Serial)") { $u.DevResult.Text = 'Look up a device first.'; return }
        $cm = New-Object System.Windows.Forms.ContextMenuStrip
        foreach ($c in @(Get-DeviceStatusChoices ([string]$t.AssetId))) {
            $mi = New-Object System.Windows.Forms.ToolStripMenuItem $c.Text
            $mi.Enabled = $c.Enabled; $mi.Tag = $c.Key
            $mi.Add_Click({
                $u = $script:ManUi; $t = $u.Target
                $done = Invoke-DeviceStatusChoice -AssetId ([string]$t.AssetId) -Key ([string]$this.Tag) -Owner $u.Form
                $u.DevResult.Text = if ($done) { "$($lblStatus.Text): $($lblStatusSub.Text)" } else { 'Nothing changed.' }
                $u.Station.Text = Get-ManageStationText $t
            })
            [void]$cm.Items.Add($mi)
        }
        $u.StatusMenu = $cm
        $b = $u.Form.Controls.Find('btnDevStatus', $true)[0]
        if (-not $script:UiTest) { $cm.Show($b, (New-Object System.Drawing.Point(0, $b.Height))) }
    }
    $bStat.Add_Click({ & $script:ManUi.DoDevStatusMenu })
    $bTouch.Add_Click({
        $u = $script:ManUi; $t = $u.Target
        if (-not $t -or -not "$($t.AssetId)$($t.Serial)") { $u.DevResult.Text = 'Look up a device first.'; return }
        $r = Export-DeviceTouchHistory -AssetId ([string]$t.AssetId) -Serial ([string]$t.Serial)
        $u.DevResult.Text = "$($r.Count) touches. Opening $([IO.Path]::GetFileName($r.Path))."
        Start-Process $r.Path
    })

    # ---------------- Carts
    $script:ManUi.SelectedCart = {
        if ($script:ManUi.Carts.SelectedItems.Count) { return (Find-Cart ([string]$script:ManUi.Carts.SelectedItems[0].Tag)) }
        return $null
    }
    $script:ManUi.FillCarts = {
        param([string]$Select = '')
        $u = $script:ManUi
        if (-not $Select) { $c0 = & $u.SelectedCart; if ($c0) { $Select = $c0.Id } }
        $u.Carts.BeginUpdate(); $u.Carts.Items.Clear()
        foreach ($c in @($script:Carts.Values)) {
            $n = @(Get-CartDevices $c.Id).Count
            $it = New-ManItem @($c.Id, $c.Name, $c.School, "$n/$($c.Slots)") $c.Id
            [void]$u.Carts.Items.Add($it)
            if ($c.Id -eq $Select) { $it.Selected = $true }
        }
        if (-not $u.Carts.SelectedItems.Count -and $u.Carts.Items.Count) { $u.Carts.Items[0].Selected = $true }
        $u.Carts.EndUpdate()
        $u.Cart.Items.Clear()
        foreach ($c in @($script:Carts.Values)) { [void]$u.Cart.Items.Add("$($c.Id) - $($c.Name)") }
        if ($u.Cart.Items.Count) { $u.Cart.SelectedIndex = 0 }
        & $u.FillSlots
    }
    $script:ManUi.FillSlots = {
        $u = $script:ManUi
        $c = & $u.SelectedCart
        $u.Slots.BeginUpdate(); $u.Slots.Items.Clear()
        if ($c) {
            $byslot = @{}
            foreach ($d in @(Get-CartDevices $c.Id)) { $byslot[[int]$d.Slot] = $d }
            for ($i = 1; $i -le $c.Slots; $i++) {
                $d = $byslot[$i]
                if ($d) {
                    $who = if ($d.Holder) { "$($d.Holder.Name) ($($d.Holder.StudentId))" } else { '' }
                    [void]$u.Slots.Items.Add((New-ManItem @("$i", $d.AssetId, $d.Serial, $who) $d.AssetId))
                } else {
                    $it = New-ManItem @("$i", '(empty)', '', '') ''
                    $it.ForeColor = [System.Drawing.Color]::Gray
                    [void]$u.Slots.Items.Add($it)
                }
            }
        }
        $u.Slots.EndUpdate()
        $has = [bool]$c
        $u.CartEdit.Enabled = $has; $u.CartDelete.Enabled = $has; $u.CartLabels.Enabled = $has
        $u.CartPut.Enabled = $has; $u.AuditRun.Enabled = $has; $u.SlotOut.Enabled = $has
    }
    $script:ManUi.DoCartEdit = {
        param([switch]$New, [switch]$NoShow)
        $u = $script:ManUi
        $c = if ($New) { $null } else { & $u.SelectedCart }
        if (-not $New -and -not $c) { return $null }
        $e = New-CartDialog $c
        if ($NoShow) { return $e }
        [void]$e.Dialog.ShowDialog($u.Form)
        $saved = $e.Saved
        $e.Dialog.Dispose()
        if ($saved) { & $u.FillCarts $saved.Id; $u.CartResult.Text = "Cart $($saved.Id) saved: $($saved.Name), $($saved.School), $($saved.Slots) slots." }
        & $u.Refresh
        return $null
    }
    $script:ManUi.DoCartDelete = {
        $u = $script:ManUi
        $c = & $u.SelectedCart
        if (-not $c) { return }
        if (-not (Confirm-ManageAction 'Delete cart' "Delete cart $($c.Id) ($($c.Name))? Its history stays in cart-log.csv.")) { return }
        try { Remove-Cart $c.Id; $u.CartResult.Text = "Cart $($c.Id) deleted." } catch { $u.CartResult.Text = "NOT DELETED: $($_.Exception.Message)" }
        & $u.FillCarts
        & $u.Refresh
    }
    $script:ManUi.DoCartLabels = {
        param([switch]$NoOpen)
        $u = $script:ManUi
        $c = & $u.SelectedCart
        if (-not $c) { return }
        try {
            $r = Export-CartLabels $c.Id
            $u.CartResult.Text = "Labels for cart $($c.Id) ($($r.Slots) slots) are in $($r.Path). Print them from the browser."
            if (-not $NoOpen) { Start-Process -FilePath $r.Path }
        } catch { $u.CartResult.Text = "NO LABELS: $($_.Exception.Message)" }
    }
    $script:ManUi.DoCartPut = {
        $u = $script:ManUi
        $c = & $u.SelectedCart
        $v = $u.CartScan.Text.Trim()
        if (-not $c -or -not $v) { return }
        # A cart's own barcode picks that cart.
        $other = Resolve-CartScan $v
        if ($other) { & $u.FillCarts $other.Id; $u.CartScan.Text = ''; $u.CartResult.Text = "Cart $($other.Id) picked. Scan its devices."; return }
        $vd = Resolve-Device $v
        $wt = if ($vd.State -eq 'tagged' -and ${function:Get-WrongWorkTypeText}) { Get-WrongWorkTypeText $vd.AssetId } else { '' }
        if ($wt) { $u.CartResult.Text = "NOT PUT IN: $wt"; return }
        try {
            $r = Add-DeviceToCart -Device $v -CartId $c.Id -Slot ([int]$u.CartSlot.Value)
            $u.CartResult.Text = $r.Text
            try { $u.CartResult.Refresh() } catch { }
            $g = Invoke-CartGoogleSync $r.AssetId
            if ($g) { $u.CartResult.Text = "$($r.Text)`r`n$g" }
            $u.CartSlot.Value = 0
        } catch { $u.CartResult.Text = "NOT PUT IN: $($_.Exception.Message)" }
        $u.CartScan.Text = ''
        & $u.FillCarts $c.Id
        & $u.Refresh
        $u.CartScan.Focus() | Out-Null
    }
    $script:ManUi.DoSlotOut = {
        $u = $script:ManUi
        $ids = @($u.Slots.SelectedItems | ForEach-Object { [string]$_.Tag } | Where-Object { $_ })
        if (-not $ids.Count) { $u.CartResult.Text = 'Select the slots to empty first.'; return }
        if (-not (Confirm-ManageAction 'Take out' "Take $($ids.Count) device(s) out of the cart: $($ids -join ', ')?")) { return }
        $l = foreach ($a in $ids) { try { Remove-DeviceFromCart $a } catch { "$a`: $($_.Exception.Message)" } }
        $u.CartResult.Text = @($l) -join "`r`n"
        & $u.FillCarts
        & $u.Refresh
    }
    $script:ManUi.DoAudit = {
        $u = $script:ManUi
        $c = & $u.SelectedCart
        if (-not $c) { return }
        $lines = @($u.Audit.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        try {
            $au = Get-CartAudit -CartId $c.Id -Scanned $lines
            $u.CartResult.Text = Format-CartAudit $au
            # Saved for the audit schedule (39-AuditPlus.ps1).
            if (${function:Save-CartAudit} -and @($lines).Count) { try { Save-CartAudit $au } catch { Write-ErrorLog $_ 'save cart audit' } }
        } catch { $u.CartResult.Text = $_.Exception.Message }
    }
    $lvC.Add_SelectedIndexChanged({ & $script:ManUi.FillSlots })
    $bNew.Add_Click({ $null = & $script:ManUi.DoCartEdit -New })
    $bEdit.Add_Click({ $null = & $script:ManUi.DoCartEdit })
    $lvC.Add_DoubleClick({ $null = & $script:ManUi.DoCartEdit })
    $bDel.Add_Click({ & $script:ManUi.DoCartDelete })
    $bLab.Add_Click({ & $script:ManUi.DoCartLabels })
    $bPut.Add_Click({ & $script:ManUi.DoCartPut })
    $txtCs.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Return') { $e.SuppressKeyPress = $true; & $script:ManUi.DoCartPut } })
    $bSOut.Add_Click({ & $script:ManUi.DoSlotOut })
    $bAud.Add_Click({ & $script:ManUi.DoAudit })
    $bAuC.Add_Click({ $script:ManUi.Audit.Text = ''; $script:ManUi.CartResult.Text = '' })

    # ---------------- Batch
    $script:ManUi.ListLines = { return @($script:ManUi.List.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $script:ManUi.ActionKey = { return [string]$script:ManageBatchActions[[string]$script:ManUi.Action.SelectedItem] }
    $script:ManUi.ShowParams = {
        $u = $script:ManUi
        $k = & $u.ActionKey
        $u.Ou.Visible = ($k -eq 'Move')
        if ($k -eq 'Move') { Set-OuComboItems $u.Ou }
        $u.Cart.Visible = ($k -eq 'CartIn')
        $u.ParamLabel.Text = switch ($k) {
            'Move' { 'The OU to move them to: pick one, or type it (for example /Users and Groups/Students/Fisher Elementary)' }
            'CartIn' { 'The cart (they go in the next empty slots, in the order scanned)' }
            'UpdateGoogle' { 'Sends asset ID, location, user and OU where the station is sure. Rows it is not sure of are left out.' }
            'UpdateJamf' { 'For iPads and Macs: sends a missing asset tag, the username (student ID, or cleared), building, cart room and PO, as at a hand-out.' }
            'Deprovision' { 'You will be asked why, and to type DEPROVISION.' }
            'WipeUsers' { 'Removes every account and its local files from each Chromebook; it stays enrolled. Each runs when it is next online.' }
            'Reboot' { 'Restarts each Chromebook when it is next online (ChromeOS 113 or later), applying a downloaded update.' }
            'CartOut' { 'Station records only: Google is not changed. Update Google afterwards.' }
            default { '' }
        }
    }
    $script:ManUi.Count = {
        $n = @(& $script:ManUi.ListLines).Count
        $script:ManUi.ListCount.Text = if ($n -eq 1) { '1 device' } else { "$n devices" }
    }
    $script:ManUi.DoBatch = {
        $u = $script:ManUi
        $k = & $u.ActionKey
        $targets = @(Get-ManageTargets (& $u.ListLines))
        if (-not $targets.Count) { $u.BatchResult.Text = 'The list is empty: scan devices into it first.'; return }
        # Every device must be of the type being worked on (27-WorkType.ps1).
        $wrong = if (${function:Get-WrongWorkTypeText}) { @($targets | Where-Object { $_.Tagged -and (Get-WrongWorkTypeText $_.AssetId) }) } else { @() }
        if ($wrong.Count) {
            $u.BatchResult.Text = "NOTHING DONE: the station is working on $($script:WorkType), and the list has other types: " + (@($wrong | ForEach-Object { "$($_.AssetId) ($(Get-DeviceType $_.AssetId))" }) -join ', ') + '. Take them off the list, or pick their type in Working on (top row, right of Manage).'
            return
        }
        $n = $targets.Count
        $what = "$n device$(if ($n -ne 1) { 's' })"
        $reason = ''; $decom = $false; $cartId = ''; $ou = ''; $comment = ''
        switch ($k) {
            'Move' {
                $ou = $u.Ou.Text.Trim()
                if ($ou -notmatch '^/') { $u.BatchResult.Text = 'Type the OU to move them to: it starts with /.'; return }
                if (-not (Confirm-ManageAction 'Move in Google' "Move $what to $ou in Google?`r`n`r`nThey get that OU's policies and apps.")) { return }
            }
            'Deprovision' {
                $c = Read-DeprovisionChoice $n
                if (-not $c) { return }
                $reason = $c.Reason; $decom = $c.Decommission; $comment = "$($c.Comment)"
            }
            'CartIn' {
                if ($u.Cart.SelectedIndex -lt 0) { $u.BatchResult.Text = 'Make a cart first (Carts tab).'; return }
                $cartId = [string]@($script:Carts.Keys)[$u.Cart.SelectedIndex]
                if (-not (Confirm-ManageAction 'Put in a cart' "Put $what in cart $cartId?")) { return }
            }
            'CartOut' { if (-not (Confirm-ManageAction 'Take out of carts' "Take $what out of their carts?")) { return } }
            'Disable' {
                $c = Read-DisableChoice $n
                if (-not $c) { return }
                $comment = "$($c.Comment)"
            }
            'Reenable' { if (-not (Confirm-ManageAction 'Re-enable in Google' "Re-enable $what in Google?")) { return } }
            'WipeUsers' { if (-not (Confirm-ManageAction 'Wipe users in Google' (Get-DeviceCommandQuestion 'WipeUsers' $what))) { return } }
            'Reboot' { if (-not (Confirm-ManageAction 'Reboot in Google' (Get-DeviceCommandQuestion 'Reboot' $what))) { return } }
            'UpdateGoogle' { if (-not (Confirm-ManageAction 'Update Google' "Update Google for $what, from the station's records?")) { return } }
            'UpdateJamf' { if (-not (Confirm-ManageAction 'Update Jamf' "Update Jamf for $what, from the station's records?")) { return } }
        }
        $u.Run.Enabled = $false
        $prog = { param($m) & $script:ManUi.Say $script:ManUi.BatchResult $m }
        try {
            $r = switch ($k) {
                'UpdateGoogle' { Invoke-GoogleBulkUpdate -Targets $targets -Progress $prog }
                'UpdateJamf' { Invoke-JamfBulkStationUpdate -Targets $targets -Progress $prog }
                'Move' { Invoke-GoogleBulkMove -Targets $targets -Ou $ou -Progress $prog }
                'CartIn' { Invoke-CartBatch -Targets $targets -CartId $cartId }
                'CartOut' { Invoke-CartBatch -Targets $targets -Out }
                'WipeUsers' { Invoke-GoogleDeviceCommand -Targets $targets -Command 'WipeUsers' -Progress $prog }
                'Reboot' { Invoke-GoogleDeviceCommand -Targets $targets -Command 'Reboot' -Progress $prog }
                default { Invoke-GoogleStatusChange -Targets $targets -Action $k -Reason $reason -Progress $prog }
            }
            $txt = $r.Text
            if ($k -in 'Disable', 'Deprovision') {
                $nt = Add-StatusChangeNotes $r.Results $k $reason $comment
                if ($nt) { $txt += "`r`n`r`n" + $nt }
            }
            if ($decom) { $txt += "`r`n`r`n" + (Set-DecommissionedAfterDeprovision $r.Results -Note (Get-DeprovisionStationNote $comment)) }
            $u.BatchResult.Text = $txt
        } catch { $u.BatchResult.Text = "NOTHING DONE: $($_.Exception.Message)" }
        $u.Run.Enabled = $true
        if ($k -in 'CartIn', 'CartOut') { & $u.FillCarts }
        & $u.Refresh
    }
    $cboA.Add_SelectedIndexChanged({ & $script:ManUi.ShowParams })
    $txtL.Add_TextChanged({ & $script:ManUi.Count })
    $bClr.Add_Click({ $script:ManUi.List.Text = ''; $script:ManUi.BatchResult.Text = '' })
    $bRun.Add_Click({ & $script:ManUi.DoBatch })

    # ---------------- Reports
    $script:ManUi.ReportEntry = {
        $i = $script:ManUi.Report.SelectedIndex
        if (${function:Get-ReportCatalog}) { return @(Get-ReportCatalog)[$i] }
        return @{ Key = [string]@($script:FleetReports.Keys)[$i]; Type = 'List' }
    }
    $script:ManUi.ReportKey = { return [string](& $script:ManUi.ReportEntry).Key }
    $script:ManUi.ShowNumber = {
        $u = $script:ManUi
        $k = & $u.ReportKey
        $e = & $u.ReportEntry
        $u.Number.Visible = $k -in 'NotSynced', 'EndOfUpdates', 'NeedsAttention', 'NotUsed', 'RepeatRepairs', 'AuditSchedule', 'SuspectedMissing', 'InUseNotOut'
        $u.NumLabel.Visible = $u.Number.Visible
        if ($k -in 'NotSynced', 'NeedsAttention') { $u.NumLabel.Text = 'Days'; $u.Number.Value = 30 }
        if ($k -eq 'EndOfUpdates') { $u.NumLabel.Text = 'Months'; $u.Number.Value = 6 }
        if ($k -eq 'AuditSchedule') { $u.NumLabel.Text = 'Days'; $u.Number.Value = [Math]::Max(1, [Math]::Min(999, [int]$cfg.AuditEveryDays)) }
        if ($k -eq 'SuspectedMissing') { $u.NumLabel.Text = 'Days'; $u.Number.Value = [Math]::Max(1, [Math]::Min(999, [int]$cfg.MissingDays)) }
        if ($k -eq 'RepeatRepairs') { $u.NumLabel.Text = 'Times'; $u.Number.Value = [Math]::Max(2, [Math]::Min(50, (Get-RepeatRepairLimit))) }
        if ($k -eq 'InUseNotOut') { $u.NumLabel.Text = 'Days'; $u.Number.Value = 7 }
        if ($k -eq 'NotUsed') { $u.NumLabel.Text = 'Days'; $u.Number.Value = [Math]::Max(1, [Math]::Min(999, [int]$cfg.NotUsedDays)) }
        $u.ReportMarked.Visible = ($k -eq 'NoDevice')
        $u.ReportSkip.Visible = ($k -eq 'NoDevice')
        # A page, window or export opens; a list shows below.
        $u.Show.Text = if ($e.Type -eq 'Open') { 'Open' } else { 'Show' }
        $u.Retry.Visible = ($k -eq 'Reconcile')
    }
    $script:ManUi.DoRetry = {
        $u = $script:ManUi
        $n = (Get-GooglePending).Count
        if (-not $n) { $u.ReportCount.Text = 'Nothing is waiting for Google.'; return }
        $u.Retry.Enabled = $false
        & $u.Say $u.ReportCount "Telling Google about $n device$(if ($n -ne 1) { 's' })..."
        try {
            $lines = @(Invoke-GooglePendingRetry)
            $left = (Get-GooglePending).Count
            & $u.DoReport
            $u.ReportCount.Text = "Retried $($lines.Count): $($lines.Count - $left) done, $left still waiting."
            if ($left) { $u.ReportCount.Text += " $(@($lines | Where-Object { $_ -like '*NOT UPDATED*' } | Select-Object -First 1))" }
        } catch { $u.ReportCount.Text = "NOT RETRIED: $($_.Exception.Message)" }
        $u.Retry.Enabled = $true
        if (${function:Update-Counters}) { Update-Counters }
    }
    $script:ManUi.DoRefreshCache = {
        $u = $script:ManUi
        $u.CacheRefresh.Enabled = $false
        try {
            $r = Update-GoogleDeviceCache -Progress { param($m) & $script:ManUi.Say $script:ManUi.CacheLabel $m }
            & $u.Refresh
            $u.ReportCount.Text = "Read $($r.Count) Chromebooks from $(@($r.Ous).Count) OU(s)."
            # Imports waiting for a serial that the new copy can fill in.
            $nm = if (${function:Get-ImportGoogleMatchCount}) { Get-ImportGoogleMatchCount } else { 0 }
            if ($nm) { $u.ReportCount.Text += " $nm imported device(s) can be matched from Google: Fix > Match imports to Google..." }
        } catch { & $u.Refresh; $u.CacheLabel.Text = "NOT REFRESHED: $($_.Exception.Message)" }
        $u.CacheRefresh.Enabled = [bool](Read-GoogleSignIn)
    }
    $script:ManUi.DoReport = {
        $u = $script:ManUi
        $k = & $u.ReportKey
        $items = [System.Collections.Generic.List[object]]::new()
        try {
            $e = & $u.ReportEntry
            if ($e.Type -eq 'Open') { & $e.Run; $u.ReportCount.Text = "Opened: $($e.Title)."; return }
            $opt = $null
            if ($k -eq 'NoDevice') { $opt = @{ Marked = [bool]$u.ReportMarked.Checked } }
            if ($k -eq 'OtherDevices') {
                # Asked first: how far back, and how much counts.
                $opt = Read-OtherDevicesOptions -Owner $u.Form
                if (-not $opt) { return }
                $script:OtherDevicesOptions = $opt
            }
            $rows = @(Get-FleetReport -Kind $k -Cache (Read-GoogleDeviceCache) -Number ([int]$u.Number.Value) -Options $opt)
            $u.ReportRows = $rows; $u.ReportKind = $k
            if (${function:Set-ReportHeads}) { Set-ReportHeads $u.ReportList $k }
            foreach ($r in $rows) {
                $sync = if ($r.LastSync -and "$($r.LastSync)".Length -ge 10) { "$($r.LastSync)".Substring(0, 10) } else { '' }
                $it = New-ManItem @($r.AssetId, $r.Serial, $r.Status, $r.OU, $r.Location, $r.User, $sync, $r.UpdatesTo, $r.Issue, $r.Model) $r
                $items.Add(@{ Item = $it; Row = $r; Text = (Get-ReportRowText $r) })
            }
        } catch { $u.ReportRows = @(); $u.ReportItems = @(); $u.ReportList.Items.Clear(); $u.ReportCount.Text = $_.Exception.Message; & $u.ReportButtons; return }
        $u.ReportItems = $items.ToArray()
        & $u.FillReportChoices
        & $u.FillReport
    }
    $script:ManUi.FillReportChoices = {
        # The drop-downs from this report's rows; a pick still there is kept.
        $u = $script:ManUi
        $ch = Get-ReportChoices $u.ReportRows
        $u.ReportFilling = $true
        try {
            foreach ($p in @(@($u.ReportPlace, 'Every school and OU', $ch.Places), @($u.ReportStatus, 'Any status', $ch.Statuses), @($u.ReportModel, 'Any model', $ch.Models))) {
                $c = $p[0]; $keep = [string]$c.SelectedItem
                $c.BeginUpdate(); $c.Items.Clear(); [void]$c.Items.Add($p[1]); foreach ($x in @($p[2])) { [void]$c.Items.Add([string]$x) }; $c.EndUpdate()
                $i = $c.Items.IndexOf($keep); $c.SelectedIndex = [Math]::Max(0, $i)
            }
        } finally { $u.ReportFilling = $false }
    }
    $script:ManUi.ReportFilter = {
        $u = $script:ManUi
        $pick = { param($c) if ($c.SelectedIndex -gt 0) { [string]$c.SelectedItem } else { '' } }
        return @{ Text = $u.ReportFind.Text.Trim(); Place = (& $pick $u.ReportPlace); Status = (& $pick $u.ReportStatus); Model = (& $pick $u.ReportModel) }
    }
    $script:ManUi.FillReport = {
        # The report's rows that pass the filters, in the sort picked.
        $u = $script:ManUi
        if ($u.ReportFilling) { return }
        $f = & $u.ReportFilter
        $show = [System.Collections.Generic.List[System.Windows.Forms.ListViewItem]]::new()
        foreach ($x in @($u.ReportItems)) { if (Test-ReportRowMatch $x.Row $f $x.Text) { $show.Add($x.Item) } }
        $u.ReportList.BeginUpdate()
        try {
            if ($u.ReportList.ListViewItemSorter) { $u.ReportList.ListViewItemSorter = $null }
            $u.ReportList.Items.Clear()
            $u.ReportList.Items.AddRange($show.ToArray())
            if ($u.ReportSort -and ('AssetTagger.ListSorter' -as [type])) { [void][AssetTagger.ListSorter]::Apply($u.ReportList, $u.ReportSort.Column, $u.ReportSort.Desc) }
        } finally { $u.ReportList.EndUpdate() }
        $all = @($u.ReportItems).Count
        $what = if ($u.ReportKind -in 'OtherDevices', 'NoDevice') { 'student' } else { 'device' }
        $u.ReportCount.Text = if ($show.Count -ne $all) { "Showing $($show.Count) of $all $what$(if ($all -ne 1) { 's' })." } else { "$all $what$(if ($all -ne 1) { 's' })." }
        # How far back the sign-in history goes (32-SignIns.ps1).
        if ($u.ReportKind -eq 'OtherDevices' -and ${function:Get-SignInHistoryNote}) { $u.ReportCount.Text += ' ' + (Get-SignInHistoryNote) }
        & $u.ReportButtons
    }
    $script:ManUi.ReportButtons = {
        $u = $script:ManUi
        $on = [bool]$u.ReportList.Items.Count
        $u.Export.Enabled = $on; $u.ToBatch.Enabled = $on; $u.ReportCopy.Enabled = $on
        $u.ReportOpen.Enabled = [bool]($u.LastExport -and [IO.File]::Exists($u.LastExport))
    }
    $script:ManUi.ShownReportRows = {
        # The rows on screen, in the order shown.
        return @($script:ManUi.ReportList.Items | ForEach-Object { $_.Tag })
    }
    $script:ManUi.DoReportSort = {
        param([int]$Column)
        $u = $script:ManUi
        if (-not ('AssetTagger.ListSorter' -as [type])) { return }
        $desc = [bool]($u.ReportSort -and $u.ReportSort.Column -eq $Column -and -not $u.ReportSort.Desc)
        $u.ReportSort = @{ Column = $Column; Desc = $desc }
        [void][AssetTagger.ListSorter]::Apply($u.ReportList, $Column, $desc)
    }
    $script:ManUi.DoReportClearFilter = {
        $u = $script:ManUi
        $u.ReportFilling = $true
        try { $u.ReportFind.Text = ''; foreach ($c in @($u.ReportPlace, $u.ReportStatus, $u.ReportModel)) { if ($c.Items.Count) { $c.SelectedIndex = 0 } } } finally { $u.ReportFilling = $false }
        & $u.FillReport
    }
    $script:ManUi.DoExport = {
        $u = $script:ManUi
        $rows = & $u.ShownReportRows
        if (-not $rows.Count) { return }
        $f = & $u.ReportFilter
        $label = (@($f.Place, $f.Status, $f.Model, $f.Text) | Where-Object { $_ }) -join ' '
        try { $u.LastExport = Export-FleetReport -Kind $u.ReportKind -Rows $rows -Label $label; $u.ReportCount.Text = "Saved $($rows.Count) row$(if ($rows.Count -ne 1) { 's' }) to $($u.LastExport)" }
        catch { $u.ReportCount.Text = "NOT SAVED: $($_.Exception.Message)" }
        & $u.ReportButtons
    }
    $script:ManUi.DoReportOpen = {
        $u = $script:ManUi
        if (-not ($u.LastExport -and [IO.File]::Exists($u.LastExport))) { return }
        if ($UiTest) { $u.ReportCount.Text = "Would open $($u.LastExport)"; return }
        try { Invoke-Item -LiteralPath $u.LastExport } catch { $u.ReportCount.Text = "COULD NOT OPEN: $($_.Exception.Message)" }
    }
    $script:ManUi.DoReportCopy = {
        $u = $script:ManUi
        $rows = & $u.ShownReportRows
        if (-not $rows.Count) { return }
        $u.LastCopy = ConvertTo-ReportTsv $rows
        try {
            if (-not $UiTest) { [System.Windows.Forms.Clipboard]::SetText($u.LastCopy) }
            $u.ReportCount.Text = "Copied $($rows.Count) row$(if ($rows.Count -ne 1) { 's' }): paste into a sheet or an email."
        } catch { $u.ReportCount.Text = "NOT COPIED: $($_.Exception.Message)" }
    }
    $script:ManUi.DoToBatch = {
        $u = $script:ManUi
        $lines = @((& $u.ShownReportRows) | ForEach-Object { if ($_.AssetId) { $_.AssetId } else { $_.Serial } } | Where-Object { $_ })
        if (-not $lines.Count) { return }
        $u.List.Text = ($lines -join "`r`n")
        $u.Tabs.SelectedTab = $u.BatchPage
        $u.BatchResult.Text = "$($lines.Count) devices from the report. Pick an action, then Run on the list."
    }
    # Students without a device: mark the picked ones as not needing one, or
    # (all picked already marked) as needing one again (34-NoDevice.ps1).
    $script:ManUi.DoReportSkip = {
        $u = $script:ManUi
        $sel = @($u.ReportList.SelectedItems | ForEach-Object { $_.Tag })
        if (-not $sel.Count) { $u.ReportCount.Text = 'Pick the students first (Ctrl+click or Shift+click for several).'; return }
        $ids = @($sel | ForEach-Object { [string]$_.User })
        if (@($sel | Where-Object { $_.Status -eq "Doesn't need one" }).Count -eq $sel.Count) {
            $n = Set-NoDeviceMark -StudentId $ids -Clear
            $msg = "$n marked as needing a device again."
        } else {
            $why = Read-NoDeviceReason -Count $ids.Count -Owner $u.Form
            if (-not $why) { return }
            $n = Set-NoDeviceMark -StudentId $ids -Reason $why
            $msg = "$n marked as not needing a device."
        }
        & $u.DoReport
        $u.ReportCount.Text += " $msg"
    }
    $script:ManUi.SkipText = {
        $u = $script:ManUi
        $sel = @($u.ReportList.SelectedItems | ForEach-Object { $_.Tag })
        $u.ReportSkip.Text = if ($sel.Count -and @($sel | Where-Object { $_.Status -eq "Doesn't need one" }).Count -eq $sel.Count) { 'Needs one again' } else { "Doesn't need one..." }
    }
    $bSkip.Add_Click({ & $script:ManUi.DoReportSkip })
    $lvR.Add_SelectedIndexChanged({ if ($script:ManUi.ReportKind -eq 'NoDevice') { & $script:ManUi.SkipText } })
    $chkRm.Add_CheckedChanged({ if ($script:ManUi.ReportKind -eq 'NoDevice' -and (& $script:ManUi.ReportKey) -eq 'NoDevice') { & $script:ManUi.DoReport } })
    $cboR.Add_SelectedIndexChanged({ & $script:ManUi.ShowNumber })
    $bRef.Add_Click({ & $script:ManUi.DoRefreshCache })
    $bShow.Add_Click({ & $script:ManUi.DoReport })
    $bRetry.Add_Click({ & $script:ManUi.DoRetry })
    $bExp.Add_Click({ & $script:ManUi.DoExport })
    $bTo.Add_Click({ & $script:ManUi.DoToBatch })
    $bCopy.Add_Click({ & $script:ManUi.DoReportCopy })
    $bOpen.Add_Click({ & $script:ManUi.DoReportOpen })
    $bRclr.Add_Click({ & $script:ManUi.DoReportClearFilter })
    $lvR.Add_ColumnClick({ param($s, $e) & $script:ManUi.DoReportSort $e.Column })
    foreach ($c in @($cboRp, $cboRs, $cboRm)) { $c.Add_SelectedIndexChanged({ & $script:ManUi.FillReport }) }
    # Find text: once typing stops for a moment.
    $script:ReportFindTimer = New-Object System.Windows.Forms.Timer
    $script:ReportFindTimer.Interval = 300
    $script:ReportFindTimer.Add_Tick({ $script:ReportFindTimer.Stop(); & $script:ManUi.FillReport })
    $txtRf.Add_TextChanged({ $script:ReportFindTimer.Stop(); $script:ReportFindTimer.Start() })

    $btnG.Add_Click({
        Show-GoogleDialog -Owner $script:ManUi.Form
        & $script:ManUi.Refresh
    })
    $btnRec.Add_Click({
        Show-RecycleWindow -Owner $script:ManUi.Form
        & $script:ManUi.Refresh
    })
    $btnAud.Add_Click({
        Show-AuditWindow -Owner $script:ManUi.Form
        & $script:ManUi.Refresh
    })
    $btnCol.Add_Click({
        $null = Show-CollectionWindow -Owner $script:ManUi.Form
        & $script:ManUi.Refresh
    })

    & $script:ManUi.FillCarts
    & $script:ManUi.ShowParams
    & $script:ManUi.ShowNumber
    & $script:ManUi.Count
    $bExp.Enabled = $false; $bTo.Enabled = $false
    & $script:ManUi.Refresh
    return $script:ManUi
}

function Get-DeprovisionStationNote([string]$Comment) {
    # The note on the station's Decommissioned mark after a deprovision.
    $c = ("$Comment".Trim() -replace '\s*\r?\n\s*', ' ')
    if ($c) { return "Deprovisioned in Google: $c" }
    return 'Deprovisioned in Google'
}

function Set-DecommissionedAfterDeprovision($Results, [string]$Note = 'Deprovisioned in Google') {
    # After a deprovision (or a recycle, 22-Recycle.ps1): mark each device that
    # went through as Decommissioned at the station, unless a student has it.
    # Returns what happened.
    $l = New-Object System.Collections.ArrayList
    foreach ($r in @($Results)) {
        if ($r.Result -ne 'done' -or -not $r.Target.Tagged) { continue }
        $a = $r.Target.AssetId
        if ($script:IssuedByAsset.ContainsKey($a)) { [void]$l.Add("$a is handed out at the station, so it was not marked decommissioned: check it in first."); continue }
        $cur = Get-DeviceCondition $a
        if ($cur -and $cur.Status -eq 'Decommissioned') { continue }
        try {
            if (Get-DeviceCart $a) { $null = Remove-DeviceFromCart $a 'deprovisioned' }
            $null = Set-DeviceCondition -AssetId $a -Status 'Decommissioned' -Note $Note
            [void]$l.Add("$a marked Decommissioned at the station.")
        } catch { [void]$l.Add("$a`: $($_.Exception.Message)") }
    }
    if (-not $l.Count) { return 'No devices to mark at the station.' }
    return ($l -join "`r`n")
}

# ---------------------------------------------------------------- Manage in the main window
# Manage is a fourth mode. The Manage button swaps the banner, scan box, list
# and print controls for the tabs, under the same top row; a mode button (or
# Manage again) goes back. The tabs are built the first time, then kept, so a
# list or report is still there on the way back. A scan lands in the open tab's
# box: the device box, the cart scan box or the Batch list.

$script:ManageOn = $false
$script:ManageHost = $null
$script:ManageColour = if ($script:Theme) { $script:Theme.Teal } else { [System.Drawing.Color]::FromArgb(14, 116, 128) }

$pnlManage = New-Object System.Windows.Forms.Panel
$pnlManage.Name = 'pnlManage'
$pnlManage.Visible = $false
$pnlManage.AutoScroll = $true
$pnlManage.BackColor = if ($script:Theme) { $script:Theme.Mist } else { [System.Drawing.Color]::FromArgb(233, 237, 241) }
$manTop = $script:ModeButtons[0].Bottom + 10
$pnlManage.Location = New-Object System.Drawing.Point(0, $manTop)
$pnlManage.Size = New-Object System.Drawing.Size($form.ClientSize.Width, ($form.ClientSize.Height - $manTop))
$pnlManage.Anchor = 'Top,Bottom,Left,Right'
$pnlManage.Add_Paint({
    param($s, $e)
    $pen = New-Object System.Drawing.Pen($(if ($script:Theme) { $script:Theme.Rule } else { [System.Drawing.Color]::Silver }))
    $e.Graphics.DrawLine($pen, 0, 0, $s.ClientSize.Width, 0)
    $pen.Dispose()
})
$form.Controls.Add($pnlManage)

function Initialize-ManageHost {
    # The tabs, built once and moved out of their (never shown) window into
    # the main window. Dialogs from them open over the main window.
    if ($script:ManageHost) { $script:ManUi = $script:ManageHost; return $script:ManageHost }
    $u = New-ManageWindow
    $old = $u.Form
    $pnlManage.SuspendLayout()
    # Tag new devices: new boxes, not yet in Google. Not daily work, so it
    # starts here rather than in the top row; Hand out or Check in leaves it.
    $u.TagNew = New-ManButton $pnlManage 'btnTagNew' 'Tag new devices' 0 12 144 30
    $u.TagNew.Add_Click({ Start-TagNewDevices })
    foreach ($c in @($u.Who, $u.Google, $u.Recycle, $u.AuditAll, $u.Collect, $u.Tabs)) { $pnlManage.Controls.Add($c) }
    $tip = New-Object System.Windows.Forms.ToolTip
    $tip.SetToolTip($u.Recycle, 'Recycle Chromebooks: disable or deprovision a scanned pile in Google.')
    $tip.SetToolTip($u.AuditAll, 'Audit devices: scan a pile, look each one up and flag what doesn''t add up.')
    $tip.SetToolTip($u.Collect, 'Collection day: get devices back from grades or homerooms, with live progress and a still-out list.')
    $tip.SetToolTip($u.TagNew, 'Tag new devices: print asset labels for new boxes. Hand out (F2) or Check in (F3) goes back.')
    $u.Recycle.Text = 'Recycle...'; $u.Recycle.Width = 108
    $u.AuditAll.Text = 'Audit...'; $u.AuditAll.Width = 96
    $u.Collect.Text = 'Collection...'; $u.Collect.Width = 112
    $w = $pnlManage.ClientSize.Width; $h = $pnlManage.ClientSize.Height
    $u.Google.Location = New-Object System.Drawing.Point(($w - 12 - $u.Google.Width), 12)
    $u.Google.Anchor = 'Top,Right'
    $u.Recycle.Location = New-Object System.Drawing.Point(($u.Google.Left - 8 - $u.Recycle.Width), 12)
    $u.Recycle.Anchor = 'Top,Right'
    $u.AuditAll.Location = New-Object System.Drawing.Point(($u.Recycle.Left - 8 - $u.AuditAll.Width), 12)
    $u.AuditAll.Anchor = 'Top,Right'
    $u.Collect.Location = New-Object System.Drawing.Point(($u.AuditAll.Left - 8 - $u.Collect.Width), 12)
    $u.Collect.Anchor = 'Top,Right'
    $u.TagNew.Location = New-Object System.Drawing.Point(($u.Collect.Left - 8 - $u.TagNew.Width), 12)
    $u.TagNew.Anchor = 'Top,Right'
    $u.Who.Location = New-Object System.Drawing.Point(12, 12)
    $u.Who.Width = $u.TagNew.Left - 24
    $u.Who.Anchor = 'Top,Left,Right'
    $u.Tabs.Location = New-Object System.Drawing.Point(12, 54)
    $u.Tabs.Size = New-Object System.Drawing.Size(($w - 24), ($h - 54 - 12))
    # Smaller than this (a small window), the panel scrolls rather than cut tabs off.
    $u.Tabs.MinimumSize = New-Object System.Drawing.Size(876, 550)
    $u.Tabs.Anchor = 'Top,Bottom,Left,Right'
    $pnlManage.ResumeLayout()
    $u.Close = $null
    $u.Form = $form
    $old.Dispose()
    $u.Tabs.Add_SelectedIndexChanged({ if ($script:ManageOn) { Set-ManageFocus -Tab } })
    if (${function:Set-StationTheme}) {
        Set-StationTheme $pnlManage
        if ($script:ThemeReady) {
            [AssetTagger.Skin]::List($u.ReportList, 28, 2, 0, $script:FontId)
            # A flat tab bar in place of Windows' raised tabs (08b-Theme.ps1).
            $u.TabStrip = [AssetTagger.Skin]::FlatTabs($u.Tabs)
            # Collection..., Audit..., Recycle... and Tag new devices sit at the right of the
            # tab bar, in line with the tabs; the sign-in line gets the top row.
            $x = $u.TabStrip.ClientSize.Width - 8
            foreach ($b in @($u.TagNew, $u.Recycle, $u.AuditAll, $u.Collect)) {
                $u.TabStrip.Controls.Add($b)
                $x -= $b.Width
                $b.SetBounds($x, 5, $b.Width, 30)
                $b.Anchor = 'Top,Right'
                $x -= 8
            }
            $u.Who.Width = $u.Google.Left - 24
        }
    }
    $script:ManageHost = $u
    return $u
}

# ---------------------------------------------------------------- links
# Asset IDs, serials and students in lists are links: a click opens the device
# on Manage's Device tab, or the student on its Student tab. In a window over
# the main one (Audit, Recycle), a Manage window opens over it instead, and
# closing that comes back to where you were.

$script:ListLinks = @{}
$script:LinkPatterns = @{
    # One word that isn't "(empty)" and the like; a student's "Name (ID)", or
    # an ID on the roster.
    Device  = '^[^()\s]\S*$'
    Student = '(\([^()]+\)\s*$)|^[^\s()]+$'
}

function Set-ListLinks {
    # -Columns: column index -> 'Device' or 'Student' (or @(kind, pattern)).
    # -Owner: the window the list is in, when it is over the main one.
    param($List, [hashtable]$Columns, $Owner = $null)
    $cols = @{}
    foreach ($k in $Columns.Keys) {
        $v = $Columns[$k]
        $kind = if ($v -is [array]) { [string]$v[0] } else { [string]$v }
        $pat = if ($v -is [array] -and $v.Count -gt 1) { [string]$v[1] } else { [string]$script:LinkPatterns[$kind] }
        $cols[[int]$k] = @{ Kind = $kind; Pattern = $pat }
    }
    $new = -not $script:ListLinks.ContainsKey($List)
    $script:ListLinks[$List] = @{ Columns = $cols; Owner = $Owner }
    if ($script:ThemeReady) {
        $keys = [int[]]@($cols.Keys)
        [AssetTagger.Skin]::Links($List, $keys, [string[]]@($keys | ForEach-Object { $cols[$_].Pattern }))
    }
    if (-not $new) { return }
    $List.Add_MouseClick({
        param($s, $e)
        if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Left -or [System.Windows.Forms.Control]::ModifierKeys -ne [System.Windows.Forms.Keys]::None) { return }
        $null = Invoke-ListLinkAt $s $e.Location
    })
    $List.Add_Disposed({ $script:ListLinks.Remove($this) })
}

function Get-ListLinkTarget($List, $Item, [int]$Column) {
    # @{ Kind; Value } for a link cell, or $null.
    $reg = $script:ListLinks[$List]
    if (-not $reg -or -not $Item -or -not $reg.Columns.ContainsKey($Column) -or $Column -ge $Item.SubItems.Count) { return $null }
    $c = $reg.Columns[$Column]
    $text = "$($Item.SubItems[$Column].Text)".Trim()
    if (-not $text -or ($c.Pattern -and $text -notmatch $c.Pattern)) { return $null }
    if ($c.Kind -eq 'Student') {
        $id = if ($text -match '\(([^()]+)\)\s*$') { $Matches[1].Trim() } elseif ($script:Roster.ContainsKey($text)) { $text } else { '' }
        # Not in the text (Handed out to another student): the row knows.
        if (-not $id -and "$($Item.Name)" -and $script:Roster.ContainsKey("$($Item.Name)")) { $id = "$($Item.Name)" }
        if (-not $id) { return $null }
        return @{ Kind = 'Student'; Value = $id }
    }
    return @{ Kind = 'Device'; Value = $text }
}

function Invoke-ListLinkAt($List, $Point) {
    # A click: the link cell under it, opened. Only over the text itself, so
    # a click beside it still just picks the row.
    $h = $List.HitTest($Point)
    if (-not $h.Item -or -not $h.SubItem) { return $false }
    $col = $h.Item.SubItems.IndexOf($h.SubItem)
    if ($col -lt 0) { return $false }
    $b = if ($col -eq 0) { $List.GetItemRect($h.Item.Index, [System.Windows.Forms.ItemBoundsPortion]::Label) } else { $h.SubItem.Bounds }
    $tw = [System.Windows.Forms.TextRenderer]::MeasureText("$($h.SubItem.Text)".Trim(), $List.Font).Width
    if ($Point.X -lt $b.X -or $Point.X -gt ($b.X + 8 + $tw)) { return $false }
    return (Invoke-ListLink $List $h.Item $col)
}

function Invoke-ListLink($List, $Item, [int]$Column) {
    $x = Get-ListLinkTarget $List $Item $Column
    if (-not $x) { return $false }
    Open-ManageLink $x.Kind $x.Value -Owner $script:ListLinks[$List].Owner
    return $true
}

function Show-ManageTarget($u, [string]$Kind, [string]$Value) {
    # A device on the Device tab (looked up), or a student on the Student tab.
    if ($Kind -eq 'Student' -and $u.StuPage) {
        $u.Tabs.SelectedTab = $u.StuPage
        $u.StuFind.Text = $Value
        $null = & $u.DoStuSearch
        foreach ($it in $u.StuList.Items) { if ([string]$it.Tag -eq $Value) { $it.Selected = $true; $it.EnsureVisible() } }
        if ($u.StuId -ne $Value) { & $u.DoStuShow $Value }
        return
    }
    $u.Tabs.SelectedTab = $u.DevPage
    $u.Dev.Text = $Value
    & $u.DoFind
}

function Open-ManageLink([string]$Kind, [string]$Value, $Owner = $null) {
    $v = "$Value".Trim()
    if (-not $v) { return }
    if ($Owner) { $null = Show-ManagePopup -Kind $Kind -Value $v -Owner $Owner; return }
    $u = $script:ManUi
    if (-not $u -or [object]::ReferenceEquals($u, $script:ManageHost)) {
        if (-not $script:ManageOn) { Enter-ManageMode }
        $u = $script:ManageHost
    }
    Show-ManageTarget $u $Kind $v
}

function Show-ManagePopup {
    # Manage in a window of its own, over a window that is over the main one
    # (Audit, Recycle), on that device or student. Closing it comes back.
    # -Test: built and filled, not shown; the caller disposes it and puts
    # $script:ManUi back.
    param([string]$Kind, [string]$Value, $Owner, [switch]$Test)
    $keep = $script:ManUi
    $u = New-ManageWindow
    $u.Popup = $true
    $u.Recycle.Visible = $false; $u.AuditAll.Visible = $false; $u.Collect.Visible = $false
    if ($script:ThemeReady) { try { $u.TabStrip = [AssetTagger.Skin]::FlatTabs($u.Tabs) } catch { } }
    & $u.Refresh
    Show-ManageTarget $u $Kind $Value
    if ($Test) { return $u }
    try { [void]$u.Form.ShowDialog($Owner) }
    finally { $u.Form.Dispose(); $script:ManUi = $keep }
    return $null
}

function Start-TagNewDevices {
    # Manage > Tag new devices: leave Manage and tag new boxes.
    Exit-ManageMode
    if ($script:ScanMode -ne 'Tag') { Set-ScanMode 'Tag' -Quiet }
    Set-Status 'TAG NEW DEVICES' 'Scan the serial barcode on each new box; its asset label prints. Hand out (F2) or Check in (F3) goes back.' 'info'
    Reset-Input
}

function Invoke-StationKey([System.Windows.Forms.Keys]$KeyData) {
    # The main window's shortcut keys (KeyPreview, so they work wherever the
    # cursor is). F2 Hand out and F3 Check in, from anywhere, Manage too. In
    # Manage: Ctrl+1 to Ctrl+5 pick a tab, Ctrl+G is Check Google now on the
    # Student tab. Otherwise: Ctrl+Z Void last, Ctrl+J Jump to next. Ctrl+M
    # (Manage) and Ctrl+R (Reprint) are menu shortcuts. Returns $true when
    # the key was used.
    $K = [System.Windows.Forms.Keys]
    $code = $KeyData -band $K::KeyCode
    $mods = $KeyData -band $K::Modifiers
    if ($mods -eq $K::None -and ($code -eq $K::F2 -or $code -eq $K::F3)) {
        $m = if ($code -eq $K::F2) { 'HandOut' } else { 'CheckIn' }
        if ($script:ManageOn) { Exit-ManageMode }
        if ($m -ne $script:ScanMode) { Set-ScanMode $m }
        Reset-Input
        return $true
    }
    if ($mods -ne $K::Control) { return $false }
    if ($script:ManageOn) {
        $u = $script:ManageHost
        if (-not $u) { return $false }
        $n = -1
        foreach ($i in 1..9) { if ($code -eq [System.Windows.Forms.Keys]"D$i" -or $code -eq [System.Windows.Forms.Keys]"NumPad$i") { $n = $i - 1 } }
        if ($n -ge 0) {
            if ($n -lt $u.Tabs.TabCount) { $u.Tabs.SelectedIndex = $n }
            return $true
        }
        if ($code -eq $K::G -and $u.StuPage -and $u.Tabs.SelectedTab -eq $u.StuPage) {
            if ($u.StuGoogle.Enabled) { $null = & $u.DoStuGoogle }
            return $true
        }
        return $false
    }
    if ($code -eq $K::Z -and $btnVoid.Enabled) { Invoke-MenuButton $btnVoid; return $true }
    if ($code -eq $K::J -and $btnJump.Enabled) { Invoke-MenuButton $btnJump; return $true }
    return $false
}
$form.KeyPreview = $true
$form.Add_KeyDown({
    param($s, $e)
    if (Invoke-StationKey $e.KeyData) { $e.Handled = $true; $e.SuppressKeyPress = $true }
})

function Set-ManageFocus {
    # The open tab's box gets the cursor, so a scan lands there. Left alone
    # when the cursor is already somewhere in Manage (-Tab: a new tab was picked).
    param([switch]$Tab)
    $u = $script:ManageHost
    if (-not $u -or -not $script:ManageOn) { return }
    if (-not $Tab -and $pnlManage.ContainsFocus) { return }
    $p = $u.Tabs.SelectedTab
    $t = if ($p -eq $u.DevPage) { $u.Dev } elseif ($u.StuPage -and $p -eq $u.StuPage) { $u.StuFind } elseif ($p -eq $u.CartPage) { $u.CartScan } elseif ($p -eq $u.BatchPage) { $u.List } elseif ($u.RepPage -and $p -eq $u.RepPage) { $u.RepScan } else { $u.Tabs }
    $t.Focus() | Out-Null
    if ($t -is [System.Windows.Forms.TextBox] -and -not $t.Multiline) { $t.SelectAll() }
}

function Enter-ManageMode {
    # -AssetId: show this device on the Device tab (looked up in Google too).
    # -Tab: open on that tab (Reports > Chromebook reports (Manage)...).
    param([string]$AssetId = '', [string]$Tab = '')
    $u = Initialize-ManageHost
    if (${function:Set-OfficeManage}) { Set-OfficeManage $u }
    $script:ManageOn = $true
    Update-ModeButtons
    $btnManage.BackColor = $script:ManageColour
    $btnManage.ForeColor = [System.Drawing.Color]::White
    # The tagging boxes in the top row don't apply to Manage.
    Update-TopRowBoxes
    $pnlManage.Visible = $true
    $pnlManage.BringToFront()
    & $u.FillCarts
    & $u.Refresh
    if ($AssetId) {
        $u.Tabs.SelectedIndex = 0
        $u.Dev.Text = $AssetId
        & $u.DoFind
    } elseif ($u.Target) {
        # The station's side may have moved on (a hand-out, say) since.
        $u.Station.Text = Get-ManageStationText $u.Target
    }
    if ($Tab) {
        foreach ($p in $u.Tabs.TabPages) { if ($p.Text -eq $Tab) { $u.Tabs.SelectedTab = $p } }
    }
    Set-ManageFocus -Tab
}

function Exit-ManageMode {
    if (-not $script:ManageOn) { return }
    $script:ManageOn = $false
    $pnlManage.Visible = $false
    $btnManage.BackColor = [System.Drawing.Color]::White
    $btnManage.ForeColor = $clrInk
    Update-TopRowBoxes
    Update-ModeButtons
    # Carts, decommissions and a fresh copy of the Google list (which takes
    # enrolled devices off Tag devices) show in the list and counters.
    if (${function:Update-Counters}) {
        Build-PoolView -Reuse; Update-MatchLabel; Update-FreePointer
        if ($script:ScanMode -eq 'HandOut') { Select-FreeDevice } else { Show-NextRow }
        Update-Counters
    }
}

# A scan must never go into the hidden scan box while Manage is on.
$txtScan.Add_GotFocus({ if ($script:ManageOn) { Set-ManageFocus } })

# The Manage button (again: back to the mode), and right-click a device >
# Manage this device... The Manage button opens on the device last handed
# out or checked in, if that happened since Manage was last open; otherwise
# on what Manage showed last, or the first time the device selected in the
# list.
$script:LastHandledId = ''
function Get-ManageStartId {
    $last = "$($script:LastHandledId)"
    if ($last -and $last -ne "$($script:ManageSeenHandledId)") { return $last }
    if (-not $script:ManageHost -or -not $script:ManageHost.Dev.Text) { return (Get-SelectedTaggedId) }
    return ''
}
$btnManage.Add_Click({
    if ($script:ManageOn) { Exit-ManageMode; Reset-Input; return }
    $id = Get-ManageStartId
    $script:ManageSeenHandledId = $script:LastHandledId
    Enter-ManageMode -AssetId $id
})
$miManage = New-Object System.Windows.Forms.ToolStripMenuItem 'Manage this device...'
$miManage.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { Enter-ManageMode -AssetId $id } else { Reset-Input }
})
[void]$cmPool.Items.Insert(2, $miManage)

# ---- the station's own status for one device (Manage > Device, Status...)

function Get-DeviceStatusChoices([string]$AssetId) {
    # The status choices for a device, as the main list's right-click menu
    # has them: @{ Key; Text; Enabled } each.
    $tagged = [bool]($AssetId -and $script:AssignedById.ContainsKey($AssetId))
    if (-not $tagged) {
        return @(@{ Key = ''; Text = 'Not tagged at this station: no status to change'; Enabled = $false })
    }
    $held = $script:IssuedByAsset.ContainsKey($AssetId)
    $cond = Get-DeviceCondition $AssetId
    $stolen = [bool]($cond -and $cond.Status -eq 'Stolen')
    $free = -not $held
    $first = if ($held) { ' (check it in first)' } else { '' }
    return @(
        @{ Key = 'Repair'; Text = 'Send for repair...'; Enabled = $true }
        @{ Key = 'Stolen'; Text = $(if ($stolen) { 'Recovered (was lost or stolen)...' } elseif ($held) { 'Mark lost or stolen... (checks it in first)' } else { 'Mark lost or stolen...' }); Enabled = $true }
        @{ Key = 'Broken'; Text = "Mark broken...$first"; Enabled = ($free -and -not $cond) }
        @{ Key = 'Decommissioned'; Text = "Decommission...$first"; Enabled = ($free -and -not ($cond -and $cond.Status -eq 'Decommissioned')) }
        @{ Key = 'Spare'; Text = 'Back in service as a spare...'; Enabled = ($free -and [bool]$cond -and -not $stolen) }
        $(Get-DeviceLoanerChoice $AssetId)
    )
}

function Get-DeviceLoanerChoice([string]$AssetId) {
    # The loaner line of Status... (43-Loaners.ps1).
    if (-not ${function:Test-LoanerDevice}) { return @() }
    # Only IT's station adds and removes loaners.
    if (${function:Test-OfficeMode} -and (Test-OfficeMode)) { return @() }
    if (Test-LoanerDevice $AssetId) {
        $l = Get-DeviceLoan $AssetId
        return @{ Key = 'NotLoaner'; Text = $(if ($l) { 'Take out of the loaner pool (check the loaner in first)' } else { 'Take out of the loaner pool' }); Enabled = (-not $l) }
    }
    $ok = -not $script:IssuedByAsset.ContainsKey($AssetId) -and -not (Get-DeviceCondition $AssetId) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($AssetId))
    return @{ Key = 'Loaner'; Text = $(if ($ok) { 'Make it a loaner' } else { 'Make it a loaner (only a spare, in service, not in a cart)' }); Enabled = $ok }
}

function Invoke-DeviceStatusChoice {
    # Runs one choice, through the same windows as the right-click menu.
    # Returns $true when something was changed (as far as can be told).
    param([string]$AssetId, [string]$Key, $Owner = $form)
    $before = Get-DeviceCondition $AssetId
    $beforeText = "$(if ($before) { "$($before.Status)|$($before.At)" })|$($script:IssuedByAsset.ContainsKey($AssetId))"
    switch ($Key) {
        'Repair' { $null = Start-RepairFlow -AssetId $AssetId -Owner $Owner }
        'Stolen' { if ($before -and $before.Status -eq 'Stolen') { $null = Start-RecoveredFlow -AssetId $AssetId -Owner $Owner } else { $null = Start-StolenFlow -AssetId $AssetId -Owner $Owner } }
        { $_ -in 'Broken', 'Decommissioned', 'Spare' } { $null = Request-DeviceCondition -Owner $Owner -AssetId $AssetId -Status $Key }
        { $_ -in 'Loaner', 'NotLoaner' } {
            # 43-Loaners.ps1: a loaner change counts as a change too.
            $was = Test-LoanerDevice $AssetId
            try { $r = if ($Key -eq 'Loaner') { Add-LoanerToPool -AssetId $AssetId } else { Remove-LoanerFromPool -AssetId $AssetId }; Set-Status $r.Main $r.Sub $r.Kind }
            catch { Set-Status 'NOT CHANGED' "$($_.Exception.Message)" 'error' }
            return ((Test-LoanerDevice $AssetId) -ne $was)
        }
        default { return $false }
    }
    $after = Get-DeviceCondition $AssetId
    $afterText = "$(if ($after) { "$($after.Status)|$($after.At)" })|$($script:IssuedByAsset.ContainsKey($AssetId))"
    return ($afterText -ne $beforeText)
}
