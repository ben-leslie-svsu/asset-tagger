# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Help, backup status, print status, start-up and the menu bar.
# Not run on its own. (Lines 8542-9018 of the single-file version.)

function Get-SelectedTaggedId {
    # The asset ID of the selected list row, if that row is tagged; else ''.
    if ($lvPool.SelectedItems.Count -lt 1) { return '' }
    return (Find-TaggedAssetId ([string]$lvPool.SelectedItems[0].SubItems[1].Text))
}

function Get-SelectedTaggedIds {
    # The asset IDs of every selected list row that is tagged.
    return @(@($lvPool.SelectedItems | ForEach-Object { Find-TaggedAssetId ([string]$_.SubItems[1].Text) }) | Where-Object { $_ } | Select-Object -Unique)
}

function Show-StagePicker {
    # Pick the school to stage devices for: the school's name, '' to unstage,
    # or $null (cancelled). -Test (self-test) gets the built window, never
    # shown, and its result is used.
    param([int]$Count, [string]$Current = '', [scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Stage for school'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(420, 170)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = New-Object System.Drawing.Point(14, 12); $lbl.Size = New-Object System.Drawing.Size(392, 56)
    $what = if ($Count -eq 1) { 'this device' } else { "these $Count devices" }
    $lbl.Text = "The school $what are going to. Until they are next handed out or checked in, Hand out and Check in list them when its top-level OU is ticked, and a hand-out records it as the location. Empty unstages them."
    $dlg.Controls.Add($lbl)
    $cbo = New-Object System.Windows.Forms.ComboBox
    $cbo.Name = 'cboStage'
    $cbo.DropDownStyle = 'DropDown'; $cbo.MaxLength = 80
    $cbo.Location = New-Object System.Drawing.Point(14, 78); $cbo.Size = New-Object System.Drawing.Size(392, 24)
    foreach ($n in @(Get-SchoolNames)) { [void]$cbo.Items.Add($n) }
    $cbo.Text = $Current
    $dlg.Controls.Add($cbo)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Name = 'btnOk'; $ok.Text = 'Stage'; $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.Location = New-Object System.Drawing.Point(198, 124); $ok.Size = New-Object System.Drawing.Size(100, 32)
    $dlg.Controls.Add($ok)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Name = 'btnCancel'; $cancel.Text = 'Cancel'; $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $cancel.Location = New-Object System.Drawing.Point(306, 124); $cancel.Size = New-Object System.Drawing.Size(100, 32)
    $dlg.Controls.Add($cancel)
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($form) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        return "$($cbo.Text)".Trim()
    } finally { $dlg.Dispose() }
}

function Invoke-StageDevices {
    # Stages the given devices for a school (Show-StagePicker asks which).
    # -School skips the question (self-test). Says what was done in the banner.
    param([string[]]$Ids, [object]$School = $null)
    $ids = @(@($Ids) | Where-Object { $_ })
    if (-not $ids.Count) { Set-Status 'NOTHING TO STAGE' 'Select one or more tagged devices in the list first.' 'warn'; return }
    $cur = @($ids | ForEach-Object { Get-StagedSchool $_ } | Select-Object -Unique)
    $pick = if ($null -ne $School) { [string]$School } else { Show-StagePicker -Count $ids.Count -Current $(if ($cur.Count -eq 1) { $cur[0] } else { '' }) }
    if ($null -eq $pick) { return }
    try { $n = Set-DeviceStaging -AssetIds $ids -School $pick }
    catch { Set-Status 'NOT STAGED' "$($_.Exception.Message)" 'error'; return }
    $what = if ($n -eq 1) { $ids[0] } else { "$n devices" }
    $s = Find-School $pick
    $name = if ($s) { [string]$s.Name } else { $pick }
    if (${function:Update-WorkspaceList}) { Update-WorkspaceList }
    if ($script:ScanMode -eq 'Tag' -and $lvPool) { Build-PoolView; Update-MatchLabel }
    if (-not $name) { Set-Status 'UNSTAGED' "$what no longer staged for a school." 'info'; return }
    $tail = if ($s -and "$($s.Top)".Trim()) { " Hand out and Check in list $(if ($n -eq 1) { 'it' } else { 'them' }) when $(Format-OuName $s.Top) is ticked in OUs...." }
            elseif ($s) { " $name has no top-level OU in schools.csv, so the list can't place $(if ($n -eq 1) { 'it' } else { 'them' }) by OU." }
            else { " '$name' is not in schools.csv: it is recorded as the location only." }
    Set-Status 'STAGED' "$what staged for $name.$tail" $(if ($s -and "$($s.Top)".Trim()) { 'ok' } else { 'warn' })
}

function Open-HelpGuide {
    $path = Join-Path $script:AppRoot 'Help.html'
    if (-not (Test-Path -LiteralPath $path)) {
        Set-Status 'HELP NOT FOUND' "Help.html is not in $script:AppRoot." 'error'
    } else {
        try { Start-Process -FilePath $path }
        catch { Set-Status 'COULD NOT OPEN HELP' "$($_.Exception.Message)" 'error' }
    }
    Reset-Input
}
$btnHelp.Add_Click({ Open-HelpGuide })
# Starts on the selected row when it is tagged - after a scan that is the
# device just done, which is when a wrong pairing is usually noticed.
$btnReassign.Add_Click({
    Show-ReassignDialog -Owner $form -AssetId (Get-SelectedTaggedId)
    Reset-Input
})
$btnStudents.Add_Click({
    Show-StudentsDialog -Owner $form -Device (Get-SelectedTaggedId)
    Reset-Input
})
# Right-click a row: the way to fix one particular pairing without typing it.
$cmPool = New-Object System.Windows.Forms.ContextMenuStrip
$miDevice = New-Object System.Windows.Forms.ToolStripMenuItem 'Device and its students...'
$miDevice.Font = New-Object System.Drawing.Font($miDevice.Font, [System.Drawing.FontStyle]::Bold)
[void]$cmPool.Items.Add($miDevice)
$miReprint = New-Object System.Windows.Forms.ToolStripMenuItem 'Reprint asset tag'
[void]$cmPool.Items.Add($miReprint)
$miReprint.Add_Click({
    # Only a row with a serial paired to it; the same ID and serial print again.
    $id = Get-SelectedTaggedId
    if ($id) { Invoke-TagReprint $id }
    Reset-Input
})
$miReassign = New-Object System.Windows.Forms.ToolStripMenuItem 'Reassign or untag this asset ID...'
[void]$cmPool.Items.Add($miReassign)
# The school the selected devices are going to (04-Devices, "staging").
$miStage = New-Object System.Windows.Forms.ToolStripMenuItem 'Stage for school...'
[void]$cmPool.Items.Add($miStage)
$miStage.Add_Click({
    Invoke-StageDevices -Ids @(Get-SelectedTaggedIds)
    Reset-Input
})
$miDevice.Add_Click({
    Show-DeviceDialog -Owner $form -AssetId (Get-SelectedTaggedId)
    Reset-Input
})
# Double-click a tagged row: the same window.
$lvPool.Add_DoubleClick({
    $id = Get-SelectedTaggedId
    if ($id) { Show-DeviceDialog -Owner $form -AssetId $id }
    Reset-Input
})
$miIssue  = New-Object System.Windows.Forms.ToolStripMenuItem 'Hand out to a student...'
$miReturn = New-Object System.Windows.Forms.ToolStripMenuItem 'Check in'
$miLabel  = New-Object System.Windows.Forms.ToolStripMenuItem 'Print student label'
[void]$cmPool.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$cmPool.Items.Add($miIssue)
[void]$cmPool.Items.Add($miReturn)
[void]$cmPool.Items.Add($miLabel)
$miBroken  = New-Object System.Windows.Forms.ToolStripMenuItem 'Mark broken...'
$miRetire  = New-Object System.Windows.Forms.ToolStripMenuItem 'Decommission...'
$miService = New-Object System.Windows.Forms.ToolStripMenuItem 'Back in service as a spare...'
[void]$cmPool.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$cmPool.Items.Add($miBroken)
# Send for repair (31-Repairs.ps1, loaded later: looked up when clicked).
$miRepair = New-Object System.Windows.Forms.ToolStripMenuItem 'Send for repair...'
$miRepair.Add_Click({
    $id = Get-SelectedTaggedId
    if (-not $id) { Set-Status 'SEND FOR REPAIR' 'Select a tagged device in the list first.' 'info'; return }
    $null = Start-RepairFlow -AssetId $id -Owner $form
    Reset-Input
})
[void]$cmPool.Items.Add($miRepair)
# Mark stolen / Recovered (33-Stolen.ps1, loaded later: looked up when clicked).
$miStolen = New-Object System.Windows.Forms.ToolStripMenuItem 'Mark lost or stolen...'
$miStolen.Add_Click({
    $id = Get-SelectedTaggedId
    if (-not $id) { Set-Status 'MARK STOLEN' 'Select a tagged device in the list first.' 'info'; return }
    $c = Get-DeviceCondition $id
    if ($c -and $c.Status -eq 'Stolen') { $null = Start-RecoveredFlow -AssetId $id -Owner $form } else { $null = Start-StolenFlow -AssetId $id -Owner $form }
    Reset-Input
})
[void]$cmPool.Items.Add($miStolen)
# Missing (50-Missing.ps1): stays with its student and on in Google; a scan finds it.
$miMissing = New-Object System.Windows.Forms.ToolStripMenuItem 'Mark missing (misplaced)'
$miMissing.Add_Click({
    $id = Get-SelectedTaggedId
    if (-not $id) { Set-Status 'MARK MISSING' 'Select a tagged device in the list first.' 'info'; return }
    try { $r = if (Get-DeviceMissing $id) { Clear-DeviceMissing -AssetId $id -Note 'marked found' } else { Set-DeviceMissing -AssetId $id }; Set-Status $r.Main $r.Sub $r.Kind }
    catch { Set-Status 'NOT CHANGED' "$($_.Exception.Message)" 'error' }
    Reset-Input
})
[void]$cmPool.Items.Add($miMissing)
$cmPool.Add_Opening({ $id = Get-SelectedTaggedId; $miMissing.Text = if ($id -and ${function:Get-DeviceMissing} -and (Get-DeviceMissing $id)) { 'Mark found (was missing)' } else { 'Mark missing (misplaced)' } })
[void]$cmPool.Items.Add($miRetire)
[void]$cmPool.Items.Add($miService)
$miVoidReturn = New-Object System.Windows.Forms.ToolStripMenuItem 'Void its last check-in...'
[void]$cmPool.Items.Add($miVoidReturn)
$miVoidReturn.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { Request-VoidReturn $id }
    Reset-Input
})
$miBroken.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { $null = Request-DeviceCondition -Owner $form -AssetId $id -Status 'Broken' }
    Reset-Input
})
$miRetire.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { $null = Request-DeviceCondition -Owner $form -AssetId $id -Status 'Decommissioned' }
    Reset-Input
})
$miService.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { $null = Request-DeviceCondition -Owner $form -AssetId $id -Status 'Spare' }
    Reset-Input
})
$miLabel.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { Invoke-StudentLabelReprint $id }
    Reset-Input
})
$miIssue.Add_Click({
    Show-StudentsDialog -Owner $form -Device (Get-SelectedTaggedId)
    Reset-Input
})
$miReturn.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id -and $script:IssuedByAsset.ContainsKey($id)) { Start-VerifiedCheckIn $id }
    Reset-Input
})
$cmPool.Add_Opening({
    $tid = Get-SelectedTaggedId
    $held = if ($tid -and $script:IssuedByAsset.ContainsKey($tid)) { $script:IssuedByAsset[$tid] } else { $null }
    $cond = if ($tid) { Get-DeviceCondition $tid } else { $null }
    $miIssue.Enabled = [bool]$tid -and -not $held -and -not $cond
    $miIssue.Text = if (-not $tid) { 'Hand out to a student... (this row is not tagged)' } elseif ($held) { 'Hand out to a student... (check it in first)' }
                    elseif ($cond) { "Hand out to a student... ($((Get-ConditionLabel $cond.Status).ToLowerInvariant()))" } else { 'Hand out to a student...' }
    $free = [bool]$tid -and -not $held
    $miBroken.Enabled = $free -and -not $cond
    $miRetire.Enabled = $free -and -not ($cond -and $cond.Status -eq 'Decommissioned')
    $miService.Enabled = $free -and [bool]$cond -and $cond.Status -ne 'Stolen'
    $miStolen.Enabled = [bool]$tid
    $miStolen.Text = if ($cond -and $cond.Status -eq 'Stolen') { 'Recovered (was lost or stolen)...' } elseif ($held) { 'Mark lost or stolen... (checks it in first)' } else { 'Mark lost or stolen...' }
    $miBroken.Text = if ($held) { 'Mark broken... (check it in first)' } else { 'Mark broken...' }
    $miRetire.Text = if ($held) { 'Decommission... (check it in first)' } else { 'Decommission...' }
    $vu = if ($tid -and -not $held) { Get-ReturnUndo $tid } else { $null }
    $miVoidReturn.Enabled = [bool]($vu -and -not $vu.Why)
    $miVoidReturn.Text = if ($vu -and $vu.Why) { "Void its last check-in... (can't: $($vu.Why.TrimEnd('.')))" } else { 'Void its last check-in...' }
    $miReturn.Enabled = [bool]$held
    $miReturn.Text = if ($held) { 'Check in (verify the student)...' } else { 'Check in (not handed out)' }
    $miLabel.Enabled = [bool]$held
    $miReassign.Enabled = [bool](Get-SelectedTaggedId)
    $sel = @(Get-SelectedTaggedIds)
    $miStage.Enabled = [bool]$sel.Count
    $miStage.Text = if ($sel.Count -gt 1) { "Stage $($sel.Count) devices for school..." }
                    elseif ($sel.Count -eq 1 -and (Get-StagedSchool $sel[0])) { "Stage for school... (now $(Get-StagedSchool $sel[0]))" }
                    else { 'Stage for school...' }
    $miDevice.Enabled = $miReassign.Enabled
    $miReprint.Enabled = $miReassign.Enabled
    $miReprint.Text = if ($miReprint.Enabled) { "Reprint asset tag ($tid / $($script:AssignedById[$tid]))" } else { 'Reprint asset tag (no serial assigned)' }
    $miReassign.Text = if ($miReassign.Enabled) { 'Reassign or untag this asset ID...' } else { 'Reassign... (this row is not tagged)' }
})
$miReassign.Add_Click({
    Show-ReassignDialog -Owner $form -AssetId (Get-SelectedTaggedId)
    Reset-Input
})
# A row an import left waiting for a scan that isn't a real device (a typo on
# the sheet): take it off the imported list (03-OldList.ps1).
$miOldRemove = New-Object System.Windows.Forms.ToolStripMenuItem 'Remove from the imported list...'
[void]$cmPool.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$cmPool.Items.Add($miOldRemove)
$miOldRemove.Add_Click({
    if ($lvPool.SelectedItems.Count -lt 1) { return }
    $raw = [string]$lvPool.SelectedItems[0].SubItems[1].Text
    $old = Get-OldAssetWaiting $raw
    if (-not $old) { Reset-Input; return }
    $a = [System.Windows.Forms.MessageBox]::Show("Take $raw off the imported list? Use this when it isn't a real device, such as a typo on the import sheet.`r`n`r`nIt stops waiting for a scan, its import follow-up goes away, and it isn't handed out to anyone. Nothing else changes, and the import's other rows stay as they are.", 'Remove from the imported list', 'OKCancel', 'Question')
    if ($a -eq [System.Windows.Forms.DialogResult]::OK) {
        try {
            $null = Remove-OldListEntry -AssetId $raw
            if (${function:Initialize-ImportFollowUps}) { Initialize-ImportFollowUps }
            Set-Status 'REMOVED' "$raw is off the imported list." 'ok'
            Build-PoolView; Update-MatchLabel; Update-NextPointer; Update-FreePointer; Update-Counters
        } catch { Set-Status 'NOT REMOVED' "$($_.Exception.Message)" 'error' }
    }
    Reset-Input
})
$cmPool.Add_Opening({
    $raw = if ($lvPool.SelectedItems.Count -ge 1) { [string]$lvPool.SelectedItems[0].SubItems[1].Text } else { '' }
    $miOldRemove.Visible = [bool]($raw -and (Get-OldAssetWaiting $raw))
    if ($miOldRemove.Visible) { $miOldRemove.Text = "Remove $raw from the imported list (not a real device)..." }
})
$lvPool.ContextMenuStrip = $cmPool
# F1 raises HelpRequested on the focused control, and it bubbles up to the form
# when nothing below handles it - so this covers the scan box, the list, all of it.
$form.Add_HelpRequested({ param($s, $e) $e.Handled = $true; Open-HelpGuide })

$btnFolder.Add_Click({
    Start-Process explorer.exe $script:AppRoot
    Reset-Input
})

function Update-BackupLabel {
    $s = Get-BackupStatusText
    $lblBackup.Text = $s.Text
    $lblBackup.ForeColor = if ($s.Warn) { [System.Drawing.Color]::FromArgb(176, 106, 0) } else { [System.Drawing.Color]::FromArgb(110, 114, 120) }
    $remote = Get-BackupRemoteRoot
    $tip = "Copies of every record: assignments, hand-outs, the asset ID list, the roster, device status and config.json.`r`nKept: the newest $([int]$cfg.BackupKeep), plus one a day for $([int]$cfg.BackupKeepDays) days. File > Back up now makes one straight away.`r`nOn this PC: $(Get-BackupLocalRoot)"
    $tip += if ($remote) { "`r`nOff this PC: $remote" } else { "`r`nOff this PC: not set up (Setup > Station settings...)" }
    $sync = Get-SyncClientProblem
    if ($sync -and -not $script:Backup.RemoteError) { $tip += "`r`n`r`n$sync, so the off-PC copies are sitting on this PC and not reaching the cloud. Start it from the Start menu and check it is signed in." }
    if ($script:Backup.RemoteError) { $tip += "`r`n`r`nLast off-PC copy failed: $($script:Backup.RemoteError)`r`nIs the Google Drive / OneDrive app running and signed in, or the share reachable? It is retried every few minutes." }
    if ($script:Backup.LocalError) { $tip += "`r`n`r`nLocal backup failed: $($script:Backup.LocalError)" }
    $ttBackup.SetToolTip($lblBackup, $tip)
}

function Invoke-BackupNow {
    param([switch]$Wait, [switch]$Force)
    try { $null = Invoke-Backup -Wait:$Wait -Force:$Force; $script:Backup.LocalError = '' }
    catch { $script:Backup.LocalError = $_.Exception.Message }
    Update-BackupLabel
}

function Invoke-BackupFromMenu {
    # File > Back up now: a fresh copy even if nothing changed, waiting for the
    # off-PC copy, and a banner that says where it went.
    if (-not (Test-Path -LiteralPath $script:AssignPath)) {
        Set-Status 'NOTHING TO BACK UP' 'Nothing has been tagged on this station yet.' 'warn'
        return
    }
    $script:Backup.LastCheck = Get-Date
    Invoke-BackupNow -Wait -Force
    $where = "On this PC: $($script:Backup.LastLocalDir)"
    if ($script:Backup.LocalError) {
        Set-Status 'BACKUP FAILED' "The copy on this PC failed: $($script:Backup.LocalError)" 'error'
        return
    }
    $remote = Get-BackupRemoteRoot
    if (-not $remote) {
        Set-Status 'BACKED UP (THIS PC ONLY)' "$where. No off-PC folder is set up (Setup > Station settings...), so a dead PC would take this with it." 'warn'
    } elseif ($script:Backup.RemoteError) {
        Set-Status 'OFF-PC COPY FAILED' "Saved on this PC, but not to $remote ($($script:Backup.RemoteError)). It is retried every few minutes; hover the backup line at the bottom right for details." 'warn'
    } elseif ($script:Backup.Pending) {
        Set-Status 'BACKED UP - OFF-PC COPY STILL GOING' "$where. The copy to $remote is taking a while; the line at the bottom right shows when it is done." 'warn'
    } elseif (($sync = Get-SyncClientProblem)) {
        Set-Status 'BACKED UP - NOT SYNCING' "Copied to $remote, but $sync, so it has not left this PC. Start it from the Start menu and check it is signed in." 'warn'
    } else {
        Set-Status 'BACKED UP' "$where. Off this PC: $remote" 'ok'
    }
}

function New-SmallDialog([string]$Title, [int]$W, [int]$H) {
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = $Title
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size($W, $H)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    return $dlg
}

function Add-DialogControl($Dlg, [string]$Type, [string]$Name, [string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $c = New-Object "System.Windows.Forms.$Type"
    if ($Name) { $c.Name = $Name }
    if ($Text) { $c.Text = $Text }
    $c.Location = New-Object System.Drawing.Point($X, $Y)
    $c.Size = New-Object System.Drawing.Size($W, $H)
    $Dlg.Controls.Add($c)
    return $c
}

function Show-RestoreDialog {
    # File > Restore from a backup...: pick one of the copies on this PC and
    # put the records back as they were then (Invoke-RestoreBackup). The
    # station closes afterwards, because what it has in memory is from before.
    # -Test (self-test) gets the built window, never shown; its result is used.
    param($Owner = $form, [scriptblock]$Test = $null)
    $list = @(Get-BackupList)
    if (-not $list.Count) {
        Set-Status 'NO BACKUPS' "There are no backups on this PC yet ($(Get-BackupLocalRoot)). File > Back up now makes one." 'warn'
        return $null
    }
    $dlg = New-SmallDialog 'Restore from a backup' 520 420
    $lbl = Add-DialogControl $dlg 'Label' '' '' 14 12 492 52
    $lbl.Text = "Puts every record back as it was at the time picked: assignments, hand-outs, the asset ID list, the roster, carts and device status. A copy of how things are now is made first, so this can be undone by restoring that copy. The station closes afterwards; start it again."
    $lv = Add-DialogControl $dlg 'ListView' 'lvBackups' '' 14 70 492 250
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.MultiSelect = $false; $lv.HideSelection = $false
    [void]$lv.Columns.Add('Backed up', 300)
    [void]$lv.Columns.Add('Files', 80)
    foreach ($b in $list) {
        $it = New-Object System.Windows.Forms.ListViewItem ($b.When.ToString('dddd d MMM yyyy, h:mm:ss tt'))
        [void]$it.SubItems.Add([string]$b.Files)
        $it.Tag = $b
        [void]$lv.Items.Add($it)
    }
    $lv.Items[0].Selected = $true
    $chk = Add-DialogControl $dlg 'CheckBox' 'chkConfig' 'Also restore the settings (config.json): labels, printers, Google, schools' 14 328 492 24
    $ok = Add-DialogControl $dlg 'Button' 'btnRestore' 'Restore' 298 374 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 406 374 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $lv.Add_SelectedIndexChanged({ $ok.Enabled = $lv.SelectedItems.Count -gt 0 })
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($Owner) }
        # The items' own flag: SelectedItems needs the window to have been shown.
        $sel = @($lv.Items | Where-Object { $_.Selected })
        if ($res -ne [System.Windows.Forms.DialogResult]::OK -or -not $sel.Count) { return $null }
        $pick = $sel[0].Tag
        $withCfg = [bool]$chk.Checked
    } finally { $dlg.Dispose() }
    if (-not $Test) {
        $what = if ($withCfg) { 'the records and the settings' } else { 'the records (not the settings)' }
        $ans = [System.Windows.Forms.MessageBox]::Show($Owner,
            "Put $what back as they were on $($pick.When.ToString('dddd d MMM yyyy, h:mm tt'))?`r`n`r`nAnything done since then is replaced. A copy of how things are now is made first. The station closes afterwards.",
            'Restore from a backup', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
        if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return $null }
    }
    # No timer may write what it has in memory over the restored files.
    if (-not $Test) { foreach ($t in @($script:BackupTimer, $script:PrintTimer, $script:GoogleRetryTimer, $script:AutoRefreshTimer)) { if ($t) { $t.Stop() } } }
    try { $safety = Invoke-RestoreBackup -Folder $pick.Path -IncludeConfig:$withCfg }
    catch { Set-Status 'NOT RESTORED' "$($_.Exception.Message)" 'error'; return $null }
    $from = if ($safety) { " How things were just before is in $safety." } else { '' }
    Set-Status 'RESTORED' "Records put back as they were on $($pick.When.ToString('d MMM yyyy, h:mm tt')).$from Start the station again." 'ok'
    if (-not $Test -and -not $UiTest) {
        [void][System.Windows.Forms.MessageBox]::Show($Owner,
            "Restored.$from`r`n`r`nThe station closes now. Start it again to carry on.",
            'Restore from a backup', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        $form.Close()
    }
    return $safety
}

function Get-SettingsLines($Value) {
    # A list setting as the lines of a box (one per line).
    return (@($Value | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) -join "`r`n")
}

function ConvertFrom-SettingsLines([string]$Text) {
    return @("$Text" -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Show-StationSettings {
    # Setup > Station settings...: every station-wide setting, in tabs, so
    # config.json needn't be edited by hand. Label and printer settings are
    # in Labels.... -Test (self-test) gets the built window, never shown; its
    # result is used. Find a control with $dlg.Controls.Find(name, $true).
    param($Owner = $form, [scriptblock]$Test = $null)
    $dlg = New-SmallDialog 'Station settings' 580 500
    $tabs = Add-DialogControl $dlg 'TabControl' 'tabSettings' '' 10 10 560 430
    $pGen = New-Object System.Windows.Forms.TabPage 'General'; $pHand = New-Object System.Windows.Forms.TabPage 'Hand out and check in'
    $pGoo = New-Object System.Windows.Forms.TabPage 'Google'; $pRep = New-Object System.Windows.Forms.TabPage 'Reports'
    $pLoan = New-Object System.Windows.Forms.TabPage 'Loaners'
    foreach ($p in @($pGen, $pHand, $pGoo, $pRep, $pLoan)) { $p.UseVisualStyleBackColor = $true; [void]$tabs.TabPages.Add($p) }
    # Office mode and the shared Sheet (47-SheetSync.ps1). In Office mode only
    # it and Loaners show.
    $office = if (${function:Add-OfficeSettingsTab}) { Add-OfficeSettingsTab $tabs } else { $null }
    $emailTab = if (${function:Add-EmailSettingsTab}) { Add-EmailSettingsTab $tabs } else { $null }
    if ($office -and (Test-OfficeMode)) { foreach ($p in @($pGen, $pHand, $pGoo, $pRep)) { [void]$tabs.TabPages.Remove($p) }; $tabs.SelectedTab = $office.Page }
    $num = {
        param($Page, [string]$Name, [string]$Text, [int]$Y, [int]$Min, [int]$Max, $Value)
        $null = Add-DialogControl $Page 'Label' '' $Text 12 ($Y + 3) 410 22
        $n = Add-DialogControl $Page 'NumericUpDown' $Name '' 430 $Y 96 24
        $n.Minimum = $Min; $n.Maximum = $Max
        $v = 0; [void][int]::TryParse("$Value", [ref]$v)
        $n.Value = [Math]::Max($Min, [Math]::Min($Max, $v))
        return $n
    }
    $chk = {
        param($Page, [string]$Name, [string]$Text, [int]$Y, $Value)
        $c = Add-DialogControl $Page 'CheckBox' $Name $Text 12 $Y 516 24
        $c.Checked = [bool]$Value
        return $c
    }

    # ---- General
    $chkDry = & $chk $pGen 'chkDryRun' 'Practice mode (dry run): nothing prints and nothing is recorded' 12 $cfg.DryRun
    $null = Add-DialogControl $pGen 'Label' '' 'Off-PC backup folder: a Google Drive or OneDrive folder, or a share. Empty: copies stay on this PC only.' 12 46 516 34
    $txtBk = Add-DialogControl $pGen 'TextBox' 'txtBackupFolder' '' 12 82 420 24
    $txtBk.Text = [string]$cfg.BackupFolder
    $btnBrowse = Add-DialogControl $pGen 'Button' 'btnBrowse' 'Browse...' 440 80 86 28
    $btnBrowse.Tag = $txtBk
    $btnBrowse.Add_Click({
        $box = $this.Tag
        $fb = New-Object System.Windows.Forms.FolderBrowserDialog
        $fb.Description = 'Folder for the off-PC backups (a folder for this PC is made inside it)'
        if ($box.Text -and (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($box.Text)))) { $fb.SelectedPath = [Environment]::ExpandEnvironmentVariables($box.Text) }
        if ($fb.ShowDialog($this.FindForm()) -eq [System.Windows.Forms.DialogResult]::OK) { $box.Text = $fb.SelectedPath }
        $fb.Dispose()
    })
    $numEvery = & $num $pGen 'numBackupEvery' 'Back up every (minutes, when something changed):' 124 1 1440 $cfg.BackupEveryMinutes
    $numKeep = & $num $pGen 'numBackupKeep' 'Copies kept on this PC:' 158 1 1000 $cfg.BackupKeep
    $numKeepDays = & $num $pGen 'numBackupKeepDays' 'Also keep the last copy of each day for (days, 0 = off):' 192 0 3650 $cfg.BackupKeepDays
    $numLow = & $num $pGen 'numLowStock' 'Warn when this many asset IDs or fewer are left:' 226 0 100000 $cfg.LowStockWarning

    # ---- Hand out and check in
    $numHold = & $num $pHand 'numStudentHold' 'A scanned student waits for their device (seconds):' 12 10 3600 $cfg.StudentHoldSeconds
    $chkLabel = & $chk $pHand 'chkPrintStudentLabel' 'Print a student label with every hand-out' 46 $cfg.PrintStudentLabel
    $chkAsk = & $chk $pHand 'chkAskReason' 'Check in: ask why each device came back' 74 $cfg.AskCheckInReason
    $null = Add-DialogControl $pHand 'Label' '' 'Reasons offered at check-in (one per line; any other can be typed):' 12 106 516 20
    $txtReasons = Add-DialogControl $pHand 'TextBox' 'txtCheckInReasons' '' 12 128 516 56
    $txtReasons.Multiline = $true; $txtReasons.ScrollBars = 'Vertical'; $txtReasons.Text = Get-SettingsLines $cfg.CheckInReasons
    $null = Add-DialogControl $pHand 'Label' '' 'A reason with one of these words offers Send for repair (one per line):' 12 190 516 20
    $txtWords = Add-DialogControl $pHand 'TextBox' 'txtRepairWords' '' 12 212 516 44
    $txtWords.Multiline = $true; $txtWords.ScrollBars = 'Vertical'; $txtWords.Text = Get-SettingsLines $cfg.MaintenanceReasonWords
    $null = Add-DialogControl $pHand 'Label' '' 'Helpdesk ticket link, with {ticket} for the number (empty: no link):' 12 262 516 20
    $txtUrl = Add-DialogControl $pHand 'TextBox' 'txtTicketUrl' '' 12 284 516 24
    # Duplicate assignment guard (12b-DupGuard.ps1).
    $numDupWin = & $num $pHand 'numDupWindow' 'Same student again within (minutes, 0 = off): lock and alarm' 316 0 480 $cfg.DupWindowMinutes
    $numDupLock = & $num $pHand 'numDupLock' 'Duplicate assignment: buttons wait (seconds)' 346 0 120 $cfg.DupLockSeconds
    $numDupVol = & $num $pHand 'numDupVolume' 'Duplicate assignment alarm volume (0-100, 0 = no alarm)' 376 0 100 $cfg.DupAlarmVolume
    $txtUrl.Text = if ($cfg.Contains('HelpdeskTicketUrl')) { [string]$cfg.HelpdeskTicketUrl } else { [string]$script:DefaultTicketUrl }

    # ---- Google
    $chkUpd = & $chk $pGoo 'chkUpdateGoogle' 'Update Google with each hand-out and check-in' 12 $cfg.UpdateGoogleOnHandOut
    $numRetry = & $num $pGoo 'numGoogleRetry' 'Retry devices Google could not update every (minutes, 0 = off):' 44 0 1440 $cfg.GoogleRetryMinutes
    $numAuto = & $num $pGoo 'numAutoRefresh' 'Read the Chromebook list again once it is this old (hours, 0 = off):' 78 0 168 $cfg.AutoRefreshHours
    $numRecycle = & $num $pGoo 'numRecycleDays' 'Recycle: hold Chromebooks used in the last (days, 0 = off):' 112 0 365 $cfg.RecycleRecentDays
    $null = Add-DialogControl $pGoo 'Label' '' 'Students'' Google accounts are <student ID>@ this domain (empty: the domain of the Google Admin sign-in):' 12 148 516 34
    $txtDom = Add-DialogControl $pGoo 'TextBox' 'txtStudentDomain' '' 12 184 300 24
    $txtDom.Text = [string]$cfg.StudentEmailDomain
    $chkMove = & $chk $pGoo 'chkCheckInMoves' 'Check-in files a spare under its school (top-level OU, location, Jamf building)' 220 $cfg.CheckInMovesToSchool
    $chkQueue = & $chk $pGoo 'chkQueueWhenOff' 'While Update Google is off, keep each change on the retry list to send later' 248 $cfg.QueueWhenGoogleOff
    $chkAskSchool = & $chk $pGoo 'chkAskSchool' 'Hand-out: ask when the device''s school isn''t the student''s school' 276 $cfg.AskSchoolMismatch

    # ---- Reports
    $numHist = & $num $pRep 'numHistoryDays' 'Keep sign-in history for (days):' 12 7 365 $cfg.SignInHistoryDays
    $numUnused = & $num $pRep 'numNotUsedDays' 'Not used: handed-out devices not used in (days, to start):' 46 1 365 $cfg.NotUsedDays
    $null = Add-DialogControl $pRep 'Label' '' 'Sign-in history is kept on this PC only. Shorter keeps less; days already older are dropped at the next refresh.' 12 84 516 40
    $numRepeat = & $num $pRep 'numRepeatRepairs' 'Repeat repairs: flag a device or student at (repairs this school year):' 130 2 50 $cfg.RepeatRepairCount
    $numYear = & $num $pRep 'numSchoolYearMonth' 'The school year starts in month (1-12, 7 = July):' 164 1 12 $cfg.SchoolYearStartMonth
    $numAudit = & $num $pRep 'numAuditEveryDays' 'Audit schedule: a cart or school is due after (days):' 198 7 730 $cfg.AuditEveryDays
    $numMissing = & $num $pRep 'numMissingDays' 'Suspected missing: no touch, audit or sign of life in (days):' 232 7 730 $cfg.MissingDays

    # ---- Loaners (43-Loaners.ps1)
    $null = Add-DialogControl $pLoan 'Label' '' 'A day loan is due back at (24-hour time, like 15:30):' 12 15 410 22
    $txtDue = Add-DialogControl $pLoan 'TextBox' 'txtLoanerDue' '' 430 12 96 24
    $txtDue.Text = if ($cfg.Contains('LoanerDueTime')) { [string]$cfg.LoanerDueTime } else { '15:30' }
    $null = Add-DialogControl $pLoan 'Label' '' 'Loaner OU in Google: every Chromebook in it is a loaner, and the front office gets them through the shared Sheet. A loaner never gets a user in Google or Jamf.' 12 50 516 34
    # Picked from the OUs in the saved copy of Google's list (Get-OuChoices).
    $txtLou = Add-DialogControl $pLoan 'ComboBox' 'cboLoanerOu' '' 12 86 516 24
    $txtLou.DropDownStyle = 'DropDownList'
    $script:LoanerOuNone = '(none: no loaner OU)'
    [void]$txtLou.Items.Add($script:LoanerOuNone)
    $louNow = "$($cfg.LoanerOu)".Trim().TrimEnd('/')
    $louList = @(Get-OuChoices)
    if ($louNow -and $louList -notcontains $louNow) { $louList = @($louNow) + $louList }
    foreach ($o in $louList) { [void]$txtLou.Items.Add([string]$o) }
    $txtLou.SelectedIndex = if ($louNow) { [Math]::Max(0, $txtLou.Items.IndexOf($louNow)) } else { 0 }
    $null = Add-DialogControl $pLoan 'Label' '' 'The list is the OUs in the saved copy of Google''s list. An OU missing? Click Refresh from Google first.' 12 116 516 34

    $null = Add-DialogControl $dlg 'Label' '' 'Saved in config.json and used straight away.' 12 452 300 22
    $ok = Add-DialogControl $dlg 'Button' 'btnSave' 'Save' 362 452 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 470 452 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $null; $dlg.CancelButton = $cancel
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($Owner) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $false }
        if (${function:Test-CanChange} -and -not (Test-CanChange)) { Set-Status 'SETTINGS NOT SAVED' 'Sign in first: this station records who changes its settings. Nothing was changed.' 'warn'; return $false }
        $dom = "$($txtDom.Text)".Trim().TrimStart('@')
        if ($dom -and $dom -notmatch '^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$') { Set-Status 'SETTINGS NOT SAVED' "'$dom' isn't a domain (like school.org). Nothing was changed." 'error'; return $false }
        $url = "$($txtUrl.Text)".Trim()
        if ($url -and ($url -notmatch '^https?://' -or $url -notlike '*{ticket}*')) { Set-Status 'SETTINGS NOT SAVED' 'The helpdesk ticket link must start with http:// or https:// and have {ticket} in it. Nothing was changed.' 'error'; return $false }
        $due = "$($txtDue.Text)".Trim()
        if ($due -notmatch '^([01]?\d|2[0-3]):[0-5]\d$') { Set-Status 'SETTINGS NOT SAVED' "'$due' isn't a time like 15:30. Nothing was changed." 'error'; return $false }
        $lou = if ($txtLou.SelectedIndex -le 0) { '' } else { "$($txtLou.SelectedItem)".Trim() }
        if ($lou -and $lou -notmatch '^/') { Set-Status 'SETTINGS NOT SAVED' "The loaner OU starts with /, like /Devices/Loaners. Nothing was changed." 'error'; return $false }
        if ($office) { $why = Save-OfficeSettings $office; if ($why) { Set-Status 'SETTINGS NOT SAVED' "$why Nothing was changed." 'error'; return $false } }
        if ($emailTab) { $why = Save-EmailSettingsTab $emailTab; if ($why) { Set-Status 'SETTINGS NOT SAVED' "$why" 'error'; return $false } }
        $reasons = ConvertFrom-SettingsLines $txtReasons.Text
        $wasDry = [bool]$cfg.DryRun
        $cfg['DryRun'] = [bool]$chkDry.Checked
        $cfg['BackupFolder'] = "$($txtBk.Text)".Trim()
        $cfg['BackupEveryMinutes'] = [int]$numEvery.Value
        $cfg['BackupKeep'] = [int]$numKeep.Value
        $cfg['BackupKeepDays'] = [int]$numKeepDays.Value
        $cfg['LowStockWarning'] = [int]$numLow.Value
        $cfg['StudentHoldSeconds'] = [int]$numHold.Value
        $cfg['DupWindowMinutes'] = [int]$numDupWin.Value
        $cfg['DupLockSeconds'] = [int]$numDupLock.Value
        $cfg['DupAlarmVolume'] = [int]$numDupVol.Value
        $cfg['AskCheckInReason'] = [bool]$chkAsk.Checked
        if ($reasons.Count) { $cfg['CheckInReasons'] = $reasons }
        $cfg['MaintenanceReasonWords'] = @(ConvertFrom-SettingsLines $txtWords.Text)
        $cfg['HelpdeskTicketUrl'] = $url
        $cfg['GoogleRetryMinutes'] = [int]$numRetry.Value
        $cfg['AutoRefreshHours'] = [int]$numAuto.Value
        $cfg['RecycleRecentDays'] = [int]$numRecycle.Value
        $cfg['StudentEmailDomain'] = $dom
        $cfg['CheckInMovesToSchool'] = [bool]$chkMove.Checked
        $cfg['QueueWhenGoogleOff'] = [bool]$chkQueue.Checked
        $cfg['AskSchoolMismatch'] = [bool]$chkAskSchool.Checked
        $cfg['SignInHistoryDays'] = [int]$numHist.Value
        $cfg['NotUsedDays'] = [int]$numUnused.Value
    $cfg['RepeatRepairCount'] = [int]$numRepeat.Value
    $cfg['SchoolYearStartMonth'] = [int]$numYear.Value
    $cfg['AuditEveryDays'] = [int]$numAudit.Value
    $cfg['MissingDays'] = [int]$numMissing.Value
        $cfg['LoanerDueTime'] = $due
        $cfg['LoanerOu'] = $lou
        $label = [bool]$chkLabel.Checked; $upd = [bool]$chkUpd.Checked
    } finally { $dlg.Dispose() }
    try { Save-Config }
    catch { Set-Status 'SETTINGS NOT SAVED' "$($_.Exception.Message)" 'error'; return $false }
    # The two with their own boxes on the main window go through their setters.
    if (${function:Set-StudentLabelPrinting}) { Set-StudentLabelPrinting $label }
    if ($miUpdateGoogle -and [bool]$miUpdateGoogle.Checked -ne $upd) { $miUpdateGoogle.Checked = $upd }
    elseif (-not $miUpdateGoogle -and ${function:Set-GoogleUpdating}) { Set-GoogleUpdating $upd }
    # Off-PC copy owed to a newly set folder: the next timed check sends it.
    $script:Backup.LastRemote = $null; $script:Backup.RemoteError = ''
    if (${function:Update-BackupLabel}) { Update-BackupLabel }
    if (${function:Update-Counters}) { Update-Counters }
    if (${function:Update-AfterOfficeSettings}) { Update-AfterOfficeSettings }
    if ($cfg.DryRun -and -not $wasDry) { Set-Status 'PRACTICE MODE ON' 'Dry run: no labels print and nothing is recorded. Turn it off in Setup > Station settings... to tag for real.' 'warn' }
    elseif (-not $cfg.DryRun -and $wasDry) { Set-Status 'PRACTICE MODE OFF' 'Labels print and every tag is recorded.' 'ok' }
    else { Set-Status 'SETTINGS SAVED' 'Station settings saved.' 'ok' }
    return $true
}
function Show-KeyboardShortcuts {
    $text = @(
        'Ctrl+I    Import asset IDs'
        'Ctrl+P    Assignment report'
        'Ctrl+K    Check-up report'
        "Ctrl+H    Today's hand-outs (live)"
        'Ctrl+E    Export for the asset system'
        'Ctrl+R    Reprint a label'
        'Ctrl+L    Labels'
        'Ctrl+M    Manage (again: back to scanning)'
        'F2        Hand out (from Manage too)'
        'F3        Check in (from Manage too)'
        'Ctrl+Z    Void last'
        'Ctrl+J    Jump to next'
        'Ctrl+1-5  Manage: Device, Student, Carts, Batch, Reports'
        'Ctrl+G    Manage > Student: Check Google now'
        'Enter     Manage > Device: Look up'
        'F1        Help guide'
        'Esc       Drop the student being held'
    ) -join "`r`n"
    [void][System.Windows.Forms.MessageBox]::Show($form, $text, 'Keyboard shortcuts',
        [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
}

function Open-ErrorLog {
    $path = Join-Path (Split-Path -Parent $script:AssignPath) 'errors.log'
    if (-not (Test-Path -LiteralPath $path)) { Set-Status 'NO ERRORS LOGGED' "Nothing has gone wrong badly enough to log ($path is not there)." 'ok'; return }
    try { Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$path`"" }
    catch { Set-Status 'COULD NOT OPEN THE LOG' "$($_.Exception.Message)" 'error' }
}

$script:BackupTimer = New-Object System.Windows.Forms.Timer
$script:BackupTimer.Interval = 2000
$script:BackupTimer.Add_Tick({
    if ($script:Backup.Pending) { if (Complete-RemoteBackup) { Update-BackupLabel } }
    # The sync app can be closed at any time; look once a minute.
    if (((Get-Date) - $script:Backup.LastLabel).TotalSeconds -ge 60) { $script:Backup.LastLabel = Get-Date; Update-BackupLabel }
    $every = [Math]::Max(1, [int]$cfg.BackupEveryMinutes)
    if (((Get-Date) - $script:Backup.LastCheck).TotalMinutes -ge $every) {
        $script:Backup.LastCheck = Get-Date
        Invoke-BackupNow
    }
})

# Devices on the Google retry list, tried again by themselves once they show
# up in Google (Invoke-GoogleRetryTick, 21-Workspace.ps1).
$script:GoogleRetryTimer = New-Object System.Windows.Forms.Timer
$script:GoogleRetryTimer.Interval = 60000
$script:GoogleRetryTimer.Add_Tick({
    $script:GoogleRetryTimer.Stop()
    $script:GoogleRetryTimer.Interval = 60000
    try { Invoke-GoogleRetryTick } catch { }
    # Audited devices for SolarWinds (45-SolarWindsSync.ps1).
    try { if (${function:Invoke-SolarWindsQueueTick}) { $null = Invoke-SolarWindsQueueTick } } catch { } finally { $script:GoogleRetryTimer.Start() }
})

# ---------------------------------------------------------------- print status
$script:PrintingLoaded = $null
$script:PrintServer = $null
$script:PrintQueue = $null
$script:PrintQueueName = ''
$script:PrintWatch = @{ Name = ''; Count = -1; Since = Get-Date }
$script:PrintStateText = ''
$script:PrintStateName = ''
$script:PrintStuckSeconds = 90

function Get-WatchedPrinterName {
    $n = "$($cfg.PrinterName)".Trim()
    if ($n) { return @{ Name = $n; Guessed = $false } }
    # Blank means "the printer saved in the template", which only b-PAC can
    # read. Watch the installed P-touch instead, and say it is a guess.
    $all = @()
    try { $all = @([System.Drawing.Printing.PrinterSettings]::InstalledPrinters) } catch { }
    foreach ($pat in '*PT-E550W*', '*Brother PT*', '*P-touch*') {
        $hit = @($all | Where-Object { $_ -like $pat } | Sort-Object)
        if ($hit.Count -gt 0) { return @{ Name = [string]$hit[0]; Guessed = $true } }
    }
    return @{ Name = ''; Guessed = $true }
}

function Get-PrinterState([string]$Name) {
    # Problem is a short word for the operator, or '' when nothing is wrong.
    $st = [PSCustomObject]@{ Name = $Name; Available = $true; Found = $false; Jobs = 0; Problem = ''; Busy = $false }
    if (-not $Name) { return $st }
    if ($null -eq $script:PrintingLoaded) {
        try { Add-Type -AssemblyName System.Printing -ErrorAction Stop; $script:PrintingLoaded = $true }
        catch { $script:PrintingLoaded = $false }
    }
    if (-not $script:PrintingLoaded) { $st.Available = $false; return $st }

    if (-not $script:PrintServer) { $script:PrintServer = New-Object System.Printing.LocalPrintServer }
    if ($script:PrintQueue -and $script:PrintQueueName -eq $Name) {
        $script:PrintQueue.Refresh()
    } else {
        $script:PrintQueue = $null
        $script:PrintQueueName = $Name
        $types = [System.Printing.EnumeratedPrintQueueTypes[]]@('Local', 'Connections')
        foreach ($cand in $script:PrintServer.GetPrintQueues($types)) {
            if ($cand.FullName -eq $Name -or $cand.Name -eq $Name) { $script:PrintQueue = $cand; break }
        }
    }
    $q = $script:PrintQueue
    if (-not $q) { return $st }
    $st.Found = $true
    $st.Jobs = [int]$q.NumberOfJobs

    $flags = @("$($q.QueueStatus)" -split ',\s*')
    $map = [ordered]@{
        'Offline' = 'OFFLINE'; 'NotAvailable' = 'OFFLINE'; 'ServerUnknown' = 'OFFLINE'
        'PaperOut' = 'Out of tape'; 'PaperJam' = 'Tape jam'; 'PaperProblem' = 'Tape problem'
        'DoorOpen' = 'Cover open'; 'UserIntervention' = 'Needs attention'
        'OutOfMemory' = 'Out of memory'; 'Error' = 'Error'; 'Paused' = 'Paused'
        'PendingDeletion' = 'Clearing the queue'
    }
    foreach ($k in $map.Keys) { if ($flags -contains $k) { $st.Problem = $map[$k]; break } }
    if (-not $st.Problem -and $q.IsOffline) { $st.Problem = 'OFFLINE' }
    foreach ($b in 'Printing', 'Processing', 'Busy', 'IOActive', 'WarmingUp', 'Initializing') {
        if ($flags -contains $b) { $st.Busy = $true }
    }

    # A USB printer that is switched off or out of tape often leaves the queue
    # looking fine and marks only the job, so look at the jobs too.
    if ($st.Jobs -gt 0 -and -not $st.Problem) {
        $jobs = $q.GetPrintJobInfoCollection()
        try {
            $seen = 0
            foreach ($j in $jobs) {
                if (++$seen -gt 20) { break }
                if ($j.IsPaperOut) { $st.Problem = 'Out of tape' }
                elseif ($j.IsOffline) { $st.Problem = 'OFFLINE' }
                elseif ($j.IsUserInterventionRequired) { $st.Problem = 'Needs attention' }
                elseif ($j.IsInError) { $st.Problem = 'Error' }
                elseif ($j.IsBlocked) { $st.Problem = 'Blocked' }
                elseif ($j.IsPaused) { $st.Problem = 'Job paused' }
                if ($j.IsPrinting -or $j.IsSpooling) { $st.Busy = $true }
                if ($st.Problem) { break }
            }
        } finally { $jobs.Dispose() }
    }
    return $st
}

function Format-PrintState {
    param($State, [bool]$Guessed = $false, [int]$StuckSeconds = 0)
    $n = [int]$State.Jobs
    $waiting = if ($n -eq 1) { '1 label waiting' } else { "$n labels waiting" }
    $name = "$($State.Name)"
    $tip = if ($name) { "$name" + $(if ($Guessed) { ' (a guess: the Printer list says to use the printer saved in the template)' } else { '' }) } else { '' }
    $tip = ($tip + "`nClick to open the Windows print queue. The count is print jobs in that queue.").Trim()
    if (-not $State.Available) {
        return @{ Text = "Printer status: not available`non this PC"; Tone = 'idle'; Tip = 'Windows could not be asked about the printer.' }
    }
    if (-not $name) {
        return @{ Text = "Printer: set in the template`nPick one in the Printer list to watch it"; Tone = 'idle'; Tip = 'No printer to watch: the template chooses it, and no Brother P-touch is installed.' }
    }
    if (-not $State.Found) {
        return @{ Text = "Printer: NOT INSTALLED`n$name"; Tone = 'error'; Tip = "$name is not installed on this PC." }
    }
    if ($State.Problem) {
        $second = if ($n -gt 0) { "$waiting - click to see the queue" } else { 'Nothing waiting' }
        return @{ Text = "Printer: $($State.Problem)`n$second"; Tone = 'error'; Tip = $tip }
    }
    if ($n -gt 0 -and $StuckSeconds -ge $script:PrintStuckSeconds) {
        $mins = [Math]::Max(1, [int][Math]::Floor($StuckSeconds / 60))
        return @{ Text = "Printer: not printing?`n$waiting, none done for $mins min"; Tone = 'warn'; Tip = $tip }
    }
    if ($n -gt 0) {
        return @{ Text = "Printer: Printing`n$waiting"; Tone = 'busy'; Tip = $tip }
    }
    $first = if ($Guessed) { 'Printer: Ready (template printer)' } else { 'Printer: Ready' }
    return @{ Text = "$first`nNo labels waiting"; Tone = 'ok'; Tip = $tip }
}

function Update-PrintState {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $jobs = 0; $problem = $false
    try {
        $who = Get-WatchedPrinterName
        $st = Get-PrinterState $who.Name
        $jobs = [int]$st.Jobs; $problem = [bool]$st.Problem
        # "Stuck" is measured here, not from the job's own time stamp: the
        # count has not changed for a while although labels are waiting.
        $w = $script:PrintWatch
        if ($w.Name -ne $st.Name -or $w.Count -ne $jobs) { $w.Name = $st.Name; $w.Count = $jobs; $w.Since = Get-Date }
        $stuck = if ($jobs -gt 0) { [int]((Get-Date) - $w.Since).TotalSeconds } else { 0 }
        $f = Format-PrintState -State $st -Guessed $who.Guessed -StuckSeconds $stuck
        $script:PrintStateName = if ($st.Found) { $who.Name } else { '' }
    } catch {
        # Forget the cached queue so the next tick starts over.
        $script:PrintQueue = $null; $script:PrintServer = $null
        $f = @{ Text = "Printer status: could not read`n(trying again)"; Tone = 'idle'; Tip = "$($_.Exception.Message)" }
        $script:PrintStateName = ''
    }
    $color = switch ($f.Tone) {
        'ok'    { [System.Drawing.Color]::FromArgb(30, 120, 60) }
        'busy'  { [System.Drawing.Color]::FromArgb(20, 90, 170) }
        'warn'  { [System.Drawing.Color]::FromArgb(170, 100, 0) }
        'error' { [System.Drawing.Color]::FromArgb(190, 30, 30) }
        default { [System.Drawing.Color]::FromArgb(110, 114, 120) }
    }
    $lblPrintState.Text = $f.Text
    $lblPrintState.ForeColor = $color
    $lblPrintState.Font = New-Object System.Drawing.Font('Segoe UI', 9, $(if ($f.Tone -in 'error', 'warn') { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }))
    $ttPrintState.SetToolTip($lblPrintState, $f.Tip)
    $script:PrintStateText = ($f.Text -replace "`n", ' | ')
    $script:PrintStateTone = $f.Tone
    $sw.Stop()
    # Quicker while something is waiting; back off if Windows is slow to answer.
    $iv = if ($sw.ElapsedMilliseconds -gt 1000) { 15000 } elseif ($jobs -gt 0 -or $problem) { 2000 } else { 4000 }
    if ($script:PrintTimer.Interval -ne $iv) { $script:PrintTimer.Interval = $iv }
}

$script:PrintTimer = New-Object System.Windows.Forms.Timer
$script:PrintTimer.Interval = 4000
$script:PrintTimer.Add_Tick({
    $script:PrintTimer.Stop()
    try { Update-PrintState } finally { $script:PrintTimer.Start() }
})

$lblPrintState.Add_Click({
    $n = $script:PrintStateName
    if ($n) {
        try {
            Start-Process -FilePath 'rundll32.exe' -ArgumentList ('printui.dll,PrintUIEntry /o /n "' + $n + '"')
        } catch {
            Set-Status 'COULD NOT OPEN THE QUEUE' "$($_.Exception.Message)" 'error'
        }
    }
    Reset-Input
})

function Initialize-Ui {
    Update-QualifierLook
    # Set-ScanMode builds the list when it changes it; not twice.
    $built = $script:PoolBuilds
    Set-ScanMode $script:StartMode -Quiet
    if ($script:PoolBuilds -eq $built) { Build-PoolView }
    Update-Counters
    Update-TemplateLabel
    Update-ProfileList
    Update-PrinterList
    Update-AveryUi
    Show-NextRow
    if ($script:Pool.Count -eq 0 -and -not (${function:Test-OfficeMode} -and (Test-OfficeMode))) {
        Set-Status 'NO ASSET IDS LOADED' 'Click "Import asset IDs..." to load your list from a CSV or Excel file.' 'warn'
    } elseif ($cfg.DryRun) {
        Set-Status 'DRY RUN MODE' 'No labels print and nothing is recorded, so scanning boxes to try the flow uses no IDs. To tag for real, untick Practice mode in Setup > Station settings....' 'warn'
    } elseif (-not (Test-SelectedPrinter)) {
        Set-Status 'PRINTER NOT FOUND' "'$($cfg.PrinterName)' is not installed on this PC. Pick one from the Printer list at the bottom." 'error'
    } else {
        $where = if ([string]::IsNullOrWhiteSpace($cfg.PrinterName)) { "the template's own printer" } else { $cfg.PrinterName }
        # Tag devices: a plain Ready. Any other mode shows its own banner.
        if ($script:ScanMode -eq 'Tag') { Set-Status 'Ready' "Labels print to $where." 'idle' } else { Set-ScanMode $script:ScanMode }
    }
    # A copy at every start, so even a station that is only ever switched on
    # and off again gets backed up.
    Invoke-BackupNow
    $script:Backup.LastCheck = Get-Date
    # Read-only check of the logs; a banner only if something needs a look.
    if ($pnlStatus.BackColor -ne $clrErr) { $null = Update-RecordCheck }
    if (-not $UiTest) { $script:BackupTimer.Start() }
    Update-PrintState
    if (-not $UiTest) { $script:PrintTimer.Start() }
    # Everything waiting for Google gets a go a few seconds after opening.
    $script:GoogleRetryStartupDue = $true
    if (-not $UiTest) { $script:GoogleRetryTimer.Interval = 5000; $script:GoogleRetryTimer.Start() }
    # The daily Chromebook list refresh (32-SignIns.ps1).
    if (-not $UiTest -and $script:AutoRefreshTimer) { $script:AutoRefreshTimer.Start() }
    Reset-Input
}

# ---------------------------------------------------------------- menu bar
#
# A traditional menu bar along the top. The window is no taller than before
# (it nearly fills this station's 816px screen), so everything under the menu
# moves down by its height, the list keeps its height, and the label preview
# gives up the difference - the bottom row of buttons it shared with is gone.

function Invoke-MenuButton($Button) {
    # Raises a menu-only button's Click (PerformClick won't: it is not on the form).
    $m = [System.Windows.Forms.Button].GetMethod('OnClick', [System.Reflection.BindingFlags]'NonPublic,Instance')
    [void]$m.Invoke($Button, @([EventArgs]::Empty))
}

function New-MenuItem([string]$Text, [scriptblock]$OnClick, [System.Windows.Forms.Keys]$Keys = [System.Windows.Forms.Keys]::None, [string]$KeyText = '') {
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem $Text
    if ($Keys -ne [System.Windows.Forms.Keys]::None) { $mi.ShortcutKeys = $Keys }
    if ($KeyText) { $mi.ShortcutKeyDisplayString = $KeyText }
    if ($OnClick) { $mi.Add_Click($OnClick) }
    return $mi
}

$script:AppVersion = [regex]::Match(((Get-Content -LiteralPath $script:AppScript -TotalCount 5) -join ' '), '\(v[\d.]+\)').Value.Trim('()')
$mnuMain = New-Object System.Windows.Forms.MenuStrip
$mnuMain.Name = 'mnuMain'
$mnuMain.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$mnuMain.BackColor = [System.Drawing.Color]::White
$ctrl = [System.Windows.Forms.Keys]::Control

$mnuFile = New-Object System.Windows.Forms.ToolStripMenuItem '&File'
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Import asset IDs...' { Invoke-MenuButton $btnImport } ($ctrl -bor [System.Windows.Forms.Keys]::I)))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Generate asset IDs...' { Invoke-MenuButton $btnGenerate }))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Import student roster...' {
    Invoke-ImportRoster $form
    Set-ScanSuggestions ($script:ScanMode -in 'HandOut', 'CheckIn')
    Reset-Input
}))
# (Sync students from Google... goes in here, 17-Google.ps1.) Printed from the
# roster, so it sits with the student items.
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Student barcode sheets...' { Show-StudentSheetsDialog -Owner $form; Reset-Input }))
[void]$mnuFile.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Import existing devices...' {
    $null = Invoke-ImportOldList $form
    Reset-Input
}))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Add an existing device...' {
    $null = Show-AddExistingDeviceDialog $form
    Reset-Input
}))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Add existing devices by scanning...' {
    $null = Show-AddExistingDeviceDialog $form -Batch
    Reset-Input
}))
# Recycle Chromebooks... is in Manage (20-Manage.ps1); Undo last import... in Fix.
[void]$mnuFile.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Back up now' { Invoke-BackupFromMenu; Reset-Input }))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Restore from a backup...' { Show-RestoreDialog -Owner $form; Reset-Input }))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Open the station folder' { Invoke-MenuButton $btnFolder }))
[void]$mnuFile.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Exit' { $form.Close() }))

$mnuReports = New-Object System.Windows.Forms.ToolStripMenuItem '&Reports'
$miRptAssign.ShortcutKeys = $ctrl -bor [System.Windows.Forms.Keys]::P
$miRptCheckup.ShortcutKeys = $ctrl -bor [System.Windows.Forms.Keys]::K
[void]$mnuReports.DropDownItems.Add($miRptAssign)
[void]$mnuReports.DropDownItems.Add($miRptCheckup)
[void]$mnuReports.DropDownItems.Add($miRptRecords)
[void]$mnuReports.DropDownItems.Add((New-MenuItem "Today's hand-outs (live)" { $null = Show-LiveHandOuts; Reset-Input } ($ctrl -bor [System.Windows.Forms.Keys]::H)))
[void]$mnuReports.DropDownItems.Add((New-MenuItem "Today's check-ins (live)" { $null = Show-LiveCheckIns; Reset-Input } ($ctrl -bor [System.Windows.Forms.Keys]::Shift -bor [System.Windows.Forms.Keys]::H)))
# The Chromebook reports from Google's copy live in Manage > Reports; this
# opens them from here so they aren't only behind the Manage button.
[void]$mnuReports.DropDownItems.Add((New-MenuItem 'Chromebook reports (Manage)...' { Enter-ManageMode -Tab 'Reports' }))
# Ctrl+M: the Manage button from the keyboard (again: back to scanning).
[void]$mnuReports.DropDownItems.Add((New-MenuItem 'Manage Chromebooks' { Invoke-MenuButton $btnManage } ($ctrl -bor [System.Windows.Forms.Keys]::M)))
[void]$mnuReports.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuReports.DropDownItems.Add((New-MenuItem 'Export for the asset system (serial, asset ID)' { Invoke-MenuButton $btnExport } ($ctrl -bor [System.Windows.Forms.Keys]::E)))
[void]$mnuReports.DropDownItems.Add((New-MenuItem 'Export the list as shown' { Invoke-PoolListExport }))

# Fixing a label or a pairing. Reassign lives only here: asset IDs are not
# meant to be reused, so it is a deliberate trip to the menu.
$mnuFix = New-Object System.Windows.Forms.ToolStripMenuItem 'F&ix'
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Reprint a label...' { $btnReprint.PerformClick() } ($ctrl -bor [System.Windows.Forms.Keys]::R)))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Print name label...' { Show-NameLabelDialog -Owner $form; Reset-Input }))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Void last' { $btnVoid.PerformClick() } -KeyText 'Ctrl+Z'))
[void]$mnuFix.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Undo last hand-out' { Invoke-UndoLastHandOut; Reset-Input }))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Undo last check-in' { Invoke-UndoLastReturn; Reset-Input }))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Void a check-in...' {
    $id = Get-SelectedTaggedId
    if ($id) { Request-VoidReturn $id }
    else { Set-Status 'VOID A CHECK-IN' 'Select the device in the list first (type its asset ID in Find), then choose Fix > Void a check-in... again. In Check in you can also scan it: the banner offers Void check-in....' 'info' }
    Reset-Input
}))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Undo last import...' {
    $null = Invoke-UndoLastImport $form
    Reset-Input
}))
# Imports waiting for a serial: take it from the saved copy of Google's list (40-ImportMatch.ps1).
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Match imports to Google...' { $null = Show-ImportGoogleMatch -Owner $form; Reset-Input }))
[void]$mnuFix.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Reassign or untag an asset ID...' { Invoke-MenuButton $btnReassign }))

$mnuSetup = New-Object System.Windows.Forms.ToolStripMenuItem '&Setup'
[void]$mnuSetup.DropDownItems.Add((New-MenuItem 'Labels...' { Invoke-MenuButton $btnLabels } ($ctrl -bor [System.Windows.Forms.Keys]::L)))
# Setup > Students... is gone: hand out and check in at the scan box, File >
# Import student roster..., and student labels in a row's Device and its students....
[void]$mnuSetup.DropDownItems.Add((New-MenuItem 'Station settings...' { $null = Show-StationSettings -Owner $form; Reset-Input }))
# Bulk swap: for handing out a batch of new devices to students who have one.
# Hand out then checks their old device in without asking. Never saved: it is
# off every time the station starts, so one-off swaps always ask.
$script:BulkSwap = $false
$miBulkSwap = New-Object System.Windows.Forms.ToolStripMenuItem 'Bulk swap: check old devices in without asking'
$miBulkSwap.CheckOnClick = $true
$miBulkSwap.Add_CheckedChanged({
    $script:BulkSwap = [bool]$miBulkSwap.Checked
    if ($script:BulkSwap -and -not $cfg.PrintStudentLabel) {
        # Each student in a bulk hand-out usually needs a label for the new device.
        if (Read-SwapAnswer "Print a student label for every device handed out?`r`n`r`nYes turns on Setup > Print a student label with every hand-out (it stays on until you turn it off). No hands out without labels." 'Student labels') {
            Set-StudentLabelPrinting $true
        }
    }
    if ($script:BulkSwap) {
        $lbl = if ($cfg.PrintStudentLabel) { ' A student label prints for each one.' } else { ' No student labels print (Setup > Print a student label with every hand-out).' }
        # The live list, to match each printed label to its device.
        if (-not $UiTest) { $null = Show-LiveHandOuts }
        Set-Status 'BULK SWAP ON' "In Hand out, a student who already has a device gets the new one without the question: their old device is marked Not collected (not a spare) until it's scanned in Bulk return.$lbl Untick Bulk swap when done." 'warn'
    } else {
        Set-Status 'BULK SWAP OFF' 'Hand out asks again before checking in a student''s old device.' 'ok'
    }
    Update-StudentPrompt
    Reset-Input
})
[void]$mnuSetup.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
# Print a student label with every hand-out: saved, the same setting as the box
# in Students....
$script:LabelMenuSync = $false
$miStudentLabels = New-Object System.Windows.Forms.ToolStripMenuItem 'Print a student label with every hand-out'
$miStudentLabels.CheckOnClick = $true
$miStudentLabels.Checked = [bool]$cfg.PrintStudentLabel
$miStudentLabels.Add_CheckedChanged({
    if ($script:LabelMenuSync) { return }
    Set-StudentLabelPrinting ([bool]$miStudentLabels.Checked)
    if ($miStudentLabels.Checked) { Set-Status 'STUDENT LABELS ON' 'Every hand-out prints a student label on the Brother printer: Hand out, bulk swap, the Students and device windows, and Hand back. It stays on until you turn it off here.' 'ok' }
    else { Set-Status 'STUDENT LABELS OFF' 'Hand-outs no longer print a student label. Print one when needed with Student label on the banner or in the device window.' 'ok' }
    Reset-Input
})
$mnuSetup.Add_DropDownOpening({ $script:LabelMenuSync = $true; $miStudentLabels.Checked = [bool]$cfg.PrintStudentLabel; $miUpdateGoogle.Checked = [bool]$cfg.UpdateGoogleOnHandOut; $script:LabelMenuSync = $false })
# Student label size: which student label design name labels and hand-out
# labels print on (saved; the same setting as Size in Print name label). The
# list is read again each time Setup opens, so a new design shows up.
$miStudentLabelSize = New-Object System.Windows.Forms.ToolStripMenuItem 'Student label size'
function Update-StudentLabelSizeMenu {
    $miStudentLabelSize.DropDownItems.Clear()
    $designs = @(Get-StudentLabelDesigns)
    foreach ($d in $designs) {
        $mi = New-Object System.Windows.Forms.ToolStripMenuItem $d.Text
        $mi.Checked = [bool]$d.Current
        $mi.Tag = $d
        $mi.Add_Click({
            param($sender)
            $d = $sender.Tag
            Set-StudentLabelDesign $d.Path
            Set-Status 'STUDENT LABEL SIZE' "Name labels and hand-out labels now print on $($d.Text). Load that tape in the Brother. It stays until you change it here or in Fix > Print name label." 'ok'
            Reset-Input
        })
        [void]$miStudentLabelSize.DropDownItems.Add($mi)
    }
    if (-not $designs.Count) {
        $none = New-Object System.Windows.Forms.ToolStripMenuItem 'No student label designs in templates\Brother'
        $none.Enabled = $false
        [void]$miStudentLabelSize.DropDownItems.Add($none)
    }
}
Update-StudentLabelSizeMenu
$mnuSetup.Add_DropDownOpening({ Update-StudentLabelSizeMenu })
# Update Google with each hand-out and check-in: saved, on to start with.
$miUpdateGoogle = New-Object System.Windows.Forms.ToolStripMenuItem 'Update Google with each hand-out and check-in'
$miUpdateGoogle.CheckOnClick = $true
$miUpdateGoogle.Checked = [bool]$cfg.UpdateGoogleOnHandOut
$miUpdateGoogle.Add_CheckedChanged({
    if ($script:LabelMenuSync) { return }
    Set-GoogleUpdating ([bool]$miUpdateGoogle.Checked)
    if ($chkUpdateGoogle) { $chkUpdateGoogle.Checked = [bool]$miUpdateGoogle.Checked }
    if ($miUpdateGoogle.Checked) {
        $queued = if (${function:Resolve-GoogleOffQueue}) { Resolve-GoogleOffQueue } else { '' }
        $ci = if ($cfg.CheckInMovesToSchool) { 'each check-in clears the user and files it under its school''s top-level OU and location' } else { 'each check-in clears the user' }
        Set-Status 'GOOGLE UPDATES ON' ("Each hand-out moves the Chromebook to the student's OU and sets its location, asset ID and user (the student ID); $ci. When Google can't be reached, the device goes on the retry list (Manage > Reports). $queued".TrimEnd()) 'ok'
    }
    elseif ($cfg.QueueWhenGoogleOff) { Set-Status 'GOOGLE UPDATES OFF' 'Hand-outs, check-ins and cart moves are recorded here and kept on the retry list; turning Update Google back on offers to send them.' 'warn' }
    else { Set-Status 'GOOGLE UPDATES OFF' 'Hand-outs and check-ins are recorded here only. Send them later with Manage > Update Google.' 'warn' }
    Reset-Input
})
# Bulk return: for the pile of old devices after a bulk swap. Check in then takes
# the device alone. Never saved, like bulk swap.
$script:BulkReturn = $false
$script:BulkReturnCount = 0
$miBulkReturn = New-Object System.Windows.Forms.ToolStripMenuItem 'Bulk return: check devices in without the student'
$miBulkReturn.CheckOnClick = $true
$miBulkReturn.Add_CheckedChanged({
    $script:BulkReturn = [bool]$miBulkReturn.Checked
    if ($script:BulkReturn) {
        $script:BulkReturnCount = 0
        Set-ScanMode 'CheckIn' -Quiet
        # The live list, to match the pile against what has been checked in.
        if (-not $UiTest) { $null = Show-LiveCheckIns }
        Set-Status 'BULK RETURN ON' (Get-BulkReturnText) 'warn'
    } else {
        $n = if ($script:BulkReturnCount) { " $($script:BulkReturnCount) checked in." } else { '' }
        Set-ScanMode $script:ScanMode -Quiet
        Set-Status 'BULK RETURN OFF' "Check in needs the student again.$n" 'ok'
    }
    Update-StudentPrompt
    Reset-Input
})
# Saved settings first, then the two switches that are only for today.
[void]$mnuSetup.DropDownItems.Add($miStudentLabels)
[void]$mnuSetup.DropDownItems.Add($miStudentLabelSize)
[void]$mnuSetup.DropDownItems.Add($miUpdateGoogle)
[void]$mnuSetup.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$lblTodayMode = New-Object System.Windows.Forms.ToolStripLabel "Today's mode (off each time the station starts)"
$lblTodayMode.Name = 'lblTodayMode'
$lblTodayMode.ForeColor = [System.Drawing.Color]::FromArgb(110, 114, 120)
[void]$mnuSetup.DropDownItems.Add($lblTodayMode)
[void]$mnuSetup.DropDownItems.Add($miBulkSwap)
[void]$mnuSetup.DropDownItems.Add($miBulkReturn)

# The same two switches as boxes on the main window (right of Find), so it is
# obvious when one is on: amber while on. A click flips the menu item, which
# does the work; the menu item keeps the box in step.
$script:BulkBoxTips = New-Object System.Windows.Forms.ToolTip
function New-BulkBox([string]$Name, [string]$Text, [int]$Right, $Item, [string]$Tip) {
    # A box on the Find row ending at $Right, as wide as its text needs (a
    # fixed width wrapped the text when the font came out wider).
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Name = $Name
    $c.Text = $Text
    $c.Font = $script:FontSemibold
    $c.Padding = New-Object System.Windows.Forms.Padding(6, 0, 0, 0)
    $w = $c.PreferredSize.Width + 4
    $c.Location = New-Object System.Drawing.Point(($Right - $w), 52)
    $c.Size = New-Object System.Drawing.Size($w, 24)
    $c.Anchor = 'Top,Right'
    $c.AutoCheck = $false
    $c.TabStop = $false
    $c.Tag = $Item
    $c.Add_Click({ $this.Tag.Checked = -not $this.Tag.Checked })
    $script:BulkBoxTips.SetToolTip($c, $Tip)
    $form.Controls.Add($c)
    $c.BringToFront()
    # Amber and rounded while on; plain on the white header while off.
    if ($script:ThemeReady) { [AssetTagger.Skin]::RoundCorners($c, 7, [System.Drawing.Color]::White) }
    return $c
}
function Sync-BulkBox($Box, [bool]$On) {
    $Box.Checked = $On
    if ($On) { $Box.BackColor = $clrWarn; $Box.ForeColor = [System.Drawing.Color]::White }
    else { $Box.BackColor = [System.Drawing.Color]::Transparent; $Box.ForeColor = $clrInk }
}
# Laid out right to left, each as wide as its text needs.
# Update Google (Hand out and Check in): saved, like Student label.
$chkUpdateGoogle = New-BulkBox 'chkUpdateGoogle' 'Update Google' 880 $miUpdateGoogle 'Setup > Update Google with each hand-out and check-in: a hand-out moves the Chromebook to the student''s OU and sets its location, asset ID and user (the student ID); a check-in clears the user. Saved: it stays as it is after a restart.'
$chkUpdateGoogle.Checked = [bool]$cfg.UpdateGoogleOnHandOut
$chkBulkReturn = New-BulkBox 'chkBulkReturn' 'Bulk return' ($chkUpdateGoogle.Left - 4) $miBulkReturn 'Setup > Bulk return: Check in takes the device alone, no student scan. Off every time the station starts.'
# Student label (Hand out): the saved Setup setting, not a session one, so it
# is never amber. It shares the spot of Bulk return, which shows in Check in.
$chkStudentLabel = New-BulkBox 'chkStudentLabel' 'Student label' ($chkUpdateGoogle.Left - 4) $miStudentLabels 'Setup > Print a student label with every hand-out: a student label prints on the Brother printer with each hand-out. Saved: it stays as it is after a restart.'
$chkStudentLabel.Checked = [bool]$cfg.PrintStudentLabel
$chkBulkSwap = New-BulkBox 'chkBulkSwap' 'Bulk swap' ($chkStudentLabel.Left - 4) $miBulkSwap 'Setup > Bulk swap: in Hand out, a student who already has a device gets the new one without the question; the old one is marked Not collected. Off every time the station starts.'
$miBulkSwap.Add_CheckedChanged({ Sync-BulkBox $chkBulkSwap ([bool]$miBulkSwap.Checked) })
$miBulkReturn.Add_CheckedChanged({ Sync-BulkBox $chkBulkReturn ([bool]$miBulkReturn.Checked) })
Sync-BulkBox $chkBulkSwap $false; Sync-BulkBox $chkBulkReturn $false

$mnuHelpTop = New-Object System.Windows.Forms.ToolStripMenuItem '&Help'
# F1 is already handled by the form (HelpRequested); the menu only shows it.
[void]$mnuHelpTop.DropDownItems.Add((New-MenuItem 'Help guide' { Open-HelpGuide; Reset-Input } -KeyText 'F1'))
[void]$mnuHelpTop.DropDownItems.Add((New-MenuItem 'Keyboard shortcuts' { Show-KeyboardShortcuts; Reset-Input }))
[void]$mnuHelpTop.DropDownItems.Add((New-MenuItem 'Open the error log' { Open-ErrorLog; Reset-Input }))
[void]$mnuHelpTop.DropDownItems.Add((New-MenuItem 'About...' {
    $ver = $script:AppVersion
    [void][System.Windows.Forms.MessageBox]::Show($form,
        "Asset Tagging Station $ver`r`n`r`nStation folder: $script:AppRoot`r`nLogs: $(Split-Path -Parent $script:AssignPath)`r`nThis PC: $env:COMPUTERNAME ($env:USERNAME)",
        'About', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
    Reset-Input
}))

# Refresh from Google on the menu bar, where it's easy to find (also a button
# on Manage > Reports). IT only: hidden in Office mode (Update-OfficeView).
$miRefreshGoogle = New-Object System.Windows.Forms.ToolStripMenuItem 'Refresh from &Google'
$miRefreshGoogle.Name = 'miRefreshGoogle'
$miRefreshGoogle.ToolTipText = 'Read the Chromebook list from Google again (also Manage > Reports).'
$miRefreshGoogle.Add_Click({ Invoke-GoogleRefreshNow })
$miRefreshGoogle.Add_MouseEnter({ try { $this.ToolTipText = "Read the Chromebook list from Google again. Saved copy: $(Format-CacheAge (Read-GoogleDeviceCache))" } catch { } })
[void]$mnuMain.Items.AddRange([System.Windows.Forms.ToolStripItem[]]@($mnuFile, $mnuReports, $mnuFix, $mnuSetup, $mnuHelpTop, $miRefreshGoogle))
# Every way out of the menu puts the cursor back in the scan box.
$mnuMain.Add_MenuDeactivate({ $txtScan.Focus() | Out-Null })

# Room for it: everything moves down by the menu's height except the row of
# buttons; the label preview keeps its bottom edge and gets that much shorter.
$menuH = $mnuMain.GetPreferredSize([System.Drawing.Size]::Empty).Height
foreach ($c in @($form.Controls)) {
    if ($script:ActionButtons -contains $c) { continue }
    if ($c -eq $lblPrintState) { continue }
    $c.Top += $menuH
}
$pvMain.Height -= $menuH
$form.Controls.Add($mnuMain)
$form.MainMenuStrip = $mnuMain

$form.Add_Activated({ Reset-Input })
$form.Add_Shown({ if (-not $UiTest) { Initialize-Ui } })
$form.Add_Resize({ Sync-MainPreviewVisible })
$form.Add_FormClosed({ if ($pvMainPic.Image) { $i = $pvMainPic.Image; $pvMainPic.Image = $null; $i.Dispose() } })
# A last copy on the way out, off-machine one included (up to 15 seconds).
$form.Add_FormClosing({
    $script:BackupTimer.Stop()
    $script:PrintTimer.Stop()
    $script:GoogleRetryTimer.Stop()
    if ($script:AutoRefreshTimer) { $script:AutoRefreshTimer.Stop() }
    Invoke-BackupNow -Wait
    $null = Complete-RemoteBackup -WaitMs 15000
})
