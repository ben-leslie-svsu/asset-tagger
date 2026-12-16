# Fix > Match imports to Google...: devices from an old-list import that came
# with an asset ID but no serial wait until someone scans their label and
# serial. Google often already has that asset ID on a Chromebook, so the saved
# copy of Google's list (Manage > Reports > Refresh from Google) can supply the
# serial instead. Reads only the saved copy: nothing is sent to Google here
# (linking hands the device out as a scan would, and that hand-out goes to
# Google as usual when Update Google is on).

function Get-ImportGoogleMatches {
    <#
        Every import waiting for a serial, with what the saved copy has for its
        asset ID. Returns @{ NoCopy; Waiting; NotFound; Rows }. Each row is
        @{ AssetId; GoogleAssetId; Serial; Status; Model; LastSync; How;
        Student; Linkable; Note; Old }. Linkable rows have exactly one
        Chromebook in Google (not deprovisioned) whose serial isn't tagged here
        and isn't also the match for another import. Changes nothing.
    #>
    $ids = @(Get-OldListAssetIds | Sort-Object)
    $out = @{ NoCopy = $false; Waiting = $ids.Count; NotFound = 0; Rows = @() }
    $ix = Get-WorkspaceIndex
    if (-not $ix) { $out.NoCopy = $true; return $out }
    $rows = New-Object System.Collections.ArrayList
    $byDigits = $null
    foreach ($a in $ids) {
        $old = Get-OldAssetWaiting $a
        if (-not $old) { continue }
        $k = ConvertTo-SerialKey $a
        $how = 'asset ID'
        $cands = @()
        if ($ix.ByAsset.ContainsKey($k)) { $cands = @($ix.ByAsset[$k]) }
        if (-not $cands.Count) {
            # Older devices: the asset ID in Google has another prefix (ms-26293
            # for 26293). Built once, only when needed.
            $dg = Get-AssetIdDigits $a
            if ($dg) {
                if ($null -eq $byDigits) {
                    $byDigits = @{}
                    foreach ($d in $ix.Devices) {
                        if ("$($d.Status)" -eq 'DEPROVISIONED') { continue }
                        $g = Get-AssetIdDigits "$($d.AssetId)"
                        if (-not $g) { continue }
                        if (-not $byDigits.ContainsKey($g)) { $byDigits[$g] = [System.Collections.ArrayList]::new() }
                        [void]$byDigits[$g].Add($d)
                    }
                }
                if ($byDigits.ContainsKey($dg)) { $cands = @($byDigits[$dg]); $how = 'last 5 digits' }
            }
        }
        if (-not $cands.Count) { $out.NotFound++; continue }
        $r = @{ AssetId = $a; GoogleAssetId = ''; Serial = ''; Status = ''; Model = ''; LastSync = ''; How = $how
                Student = ''; Linkable = $false; Note = ''; Old = $old }
        if ($cands.Count -gt 1) {
            $r.Serial = "$($cands.Count) devices"
            $r.Note = "$($cands.Count) Chromebooks have this asset ID: scan it by hand."
            [void]$rows.Add($r); continue
        }
        $d = $cands[0]
        $r.GoogleAssetId = Get-CleanText "$($d.AssetId)"
        $r.Serial = Get-CleanText "$($d.Serial)"
        $r.Status = "$($d.Status)"
        $r.Model = "$($d.Model)"
        $r.LastSync = if ("$($d.LastSync)".Length -ge 10) { "$($d.LastSync)".Substring(0, 10) } else { "$($d.LastSync)" }
        # Whether Google's user for it is the import's student - by ID only.
        $sid = "$($old.StudentId)"
        if (-not $sid) { $st = Get-OldStudent $old; if ($st) { $sid = "$($st.Id)" } }
        if ($sid) {
            $u = "$($d.User)".Trim(); $lu = "$($d.LastUser)".Trim()
            $r.Student = if ($u -eq $sid -or $u -like "$sid@*") { 'Yes (assigned user)' }
                         elseif ($lu -eq $sid -or $lu -like "$sid@*") { 'Yes (last signed in)' }
                         elseif ($u -or $lu) { 'No' } else { 'No user in Google' }
        }
        if (-not $r.Serial) { $r.Note = 'Google has no serial for it.' }
        elseif ($script:AssignedBySerial.ContainsKey($r.Serial)) { $r.Note = "Serial already tagged here as $($script:AssignedBySerial[$r.Serial]): check its label." }
        else { $r.Linkable = $true }
        [void]$rows.Add($r)
    }
    # One Chromebook offered for two imports (by the last 5 digits): neither.
    $seen = @{}
    foreach ($r in $rows) { if ($r.Linkable) { $s = ConvertTo-SerialKey $r.Serial; if ($seen.ContainsKey($s)) { $seen[$s]++ } else { $seen[$s] = 1 } } }
    foreach ($r in $rows) {
        if ($r.Linkable -and $seen[(ConvertTo-SerialKey $r.Serial)] -gt 1) {
            $r.Linkable = $false
            $r.Note = 'Also matches another import: scan it by hand.'
        }
    }
    $out.Rows = $rows.ToArray()
    return $out
}

function Get-ImportGoogleMatchCount {
    # How many imports could be linked from the saved copy now.
    if (-not $script:OldByAsset -or -not $script:OldByAsset.Count) { return 0 }
    return @((Get-ImportGoogleMatches).Rows | Where-Object { $_.Linkable }).Count
}

function Invoke-ImportGoogleLink {
    <#
        Links the given rows (from Get-ImportGoogleMatches): each asset ID gets
        its serial from Google and is handed out to the import's student, as
        scanning its label and serial would. Each is checked again first.
        Returns @{ Linked; Skipped; Lines }.
    #>
    param([object[]]$Rows)
    $res = @{ Linked = 0; Skipped = 0; Lines = New-Object System.Collections.ArrayList }
    foreach ($r in @($Rows)) {
        $old = Get-OldAssetWaiting $r.AssetId
        if (-not $old) { $res.Skipped++; [void]$res.Lines.Add("$($r.AssetId): no longer waiting - skipped."); continue }
        if ($script:AssignedBySerial.ContainsKey($r.Serial)) { $res.Skipped++; [void]$res.Lines.Add("$($r.AssetId): $($r.Serial) is already tagged as $($script:AssignedBySerial[$r.Serial]) - skipped."); continue }
        try {
            $x = Invoke-OldLink -AssetId $r.AssetId -Serial $r.Serial -Old $old -How "serial from Google ($($r.How) match)"
            $res.Linked++
            [void]$res.Lines.Add("$($r.AssetId): $($x.Sub)")
        } catch { $res.Skipped++; [void]$res.Lines.Add("$($r.AssetId): not linked - $($_.Exception.Message)") }
    }
    return $res
}

function Show-ImportGoogleMatch {
    # The window. -Test (self-test) gets the built window, never shown; its
    # result is used. Returns the Invoke-ImportGoogleLink result, or $null.
    param($Owner = $form, [scriptblock]$Test = $null)
    $m = Get-ImportGoogleMatches
    if ($m.NoCopy) {
        Set-Status 'NO COPY OF GOOGLE''S LIST' 'Match imports to Google needs the saved copy of Google''s Chromebook list: Manage > Reports > Refresh from Google first.' 'info'
        return $null
    }
    if (-not $m.Waiting) {
        Set-Status 'NOTHING TO MATCH' 'No imported device is waiting for its serial.' 'info'
        return $null
    }
    $dlg = New-SmallDialog 'Match imports to Google' 1120 540
    $ix = Get-WorkspaceIndex
    $age = Format-CacheAge @{ Devices = $ix.Devices; At = $ix.At }
    $nLink = @($m.Rows | Where-Object { $_.Linkable }).Count
    $lbl = Add-DialogControl $dlg 'Label' 'lblIntro' '' 14 10 1092 66
    $lbl.Text = "Waiting for a serial: $($m.Waiting) imported device(s). Google's list has the asset ID of $(@($m.Rows).Count); $nLink can be linked (at the top). Greyed ones can't: see Note. Not in Google's list: $($m.NotFound).`r`n" +
                "Link ticked gives each asset ID the serial Google has and hands the device out to the import's student, as scanning its label and serial would. No labels print.`r`nGoogle's list: $age"
    $lv = Add-DialogControl $dlg 'ListView' 'lvMatches' '' 14 82 1092 400
    $lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.HideSelection = $false
    foreach ($h in @(@('Asset ID', 80), @('Serial (Google)', 110), @('Status', 80), @('Note', 310), @('Matched by', 90), @('In Google as', 85), @('Student is Google''s user', 140), @('Model', 100), @('Last sync', 80))) {
        [void]$lv.Columns.Add($h[0], $h[1])
    }
    $grey = [System.Drawing.Color]::FromArgb(130, 136, 145)
    foreach ($r in @($m.Rows | Sort-Object @{ Expression = { -not $_.Linkable } }, @{ Expression = { $_.AssetId } })) {
        $gid = if ($r.GoogleAssetId -and (ConvertTo-SerialKey $r.GoogleAssetId) -ne (ConvertTo-SerialKey $r.AssetId)) { $r.GoogleAssetId } else { '' }
        $note = $r.Note
        if ($r.Linkable -and $r.Status -eq 'DISABLED') { $note = 'Disabled in Google: tick it if it''s the right device.' }
        $it = New-Object System.Windows.Forms.ListViewItem([string]$r.AssetId)
        foreach ($v in @($r.Serial, $r.Status, $note, $r.How, $gid, $r.Student, $r.Model, $r.LastSync)) { [void]$it.SubItems.Add([string]$v) }
        $it.Tag = $r
        if ($r.Linkable) { $it.Checked = ($r.Status -ne 'DISABLED') } else { $it.ForeColor = $grey }
        [void]$lv.Items.Add($it)
    }
    # Greyed rows can't be ticked.
    $lv.Add_ItemCheck({ param($s, $e) if (-not $s.Items[$e.Index].Tag.Linkable) { $e.NewValue = [System.Windows.Forms.CheckState]::Unchecked } })
    $all = Add-DialogControl $dlg 'Button' 'btnTickAll' 'Tick all' 14 494 90 32
    $all.Add_Click({ $l = $this.FindForm().Controls.Find('lvMatches', $true)[0]; foreach ($i in $l.Items) { if ($i.Tag.Linkable) { $i.Checked = $true } } })
    $none = Add-DialogControl $dlg 'Button' 'btnTickNone' 'Untick all' 112 494 90 32
    $none.Add_Click({ $l = $this.FindForm().Controls.Find('lvMatches', $true)[0]; foreach ($i in $l.Items) { $i.Checked = $false } })
    $ok = Add-DialogControl $dlg 'Button' 'btnLink' 'Link ticked' 900 494 110 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Close' 1016 494 90 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $cancel
    Set-DialogSizable $dlg $lv
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($Owner) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        $pick = @($lv.Items | Where-Object { $_.Checked -and $_.Tag.Linkable } | ForEach-Object { $_.Tag })
    } finally { $dlg.Dispose() }
    if (-not $pick.Count) { Set-Status 'NOTHING LINKED' 'No device was ticked.' 'info'; return $null }
    $old = [System.Windows.Forms.Cursor]::Current
    [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    try { $done = Invoke-ImportGoogleLink -Rows $pick } finally { [System.Windows.Forms.Cursor]::Current = $old }
    $sub = "Linked $($done.Linked) imported device(s) to the serial Google has$(if ($done.Skipped) { "; $($done.Skipped) skipped" }). No labels printed."
    if ($done.Lines.Count -le 3) { $sub += ' ' + (@($done.Lines) -join ' ') }
    else { $sub += ' Each is in the list and its history; the first: ' + $done.Lines[0] }
    Set-Status "LINKED $($done.Linked) FROM GOOGLE" $sub $(if ($done.Skipped) { 'warn' } else { 'ok' })
    return $done
}
