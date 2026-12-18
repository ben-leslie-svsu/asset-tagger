# Manage > Student: find a student by name or ID and see their devices - the
# ones they have now, the ones they had before (issues.csv), and Chromebooks
# whose last user in the saved copy of Google's list is their account. Reads
# only what the station already has, and nothing is written. Check Google now
# is the one exception: it asks Google (read-only) for every Chromebook that
# lists the student's account among its recent users, so that email goes to
# Google as the search. Google's side is shown only: the issued-to student is
# the station's own.

$script:StudentKeyCache = $null

function Get-StudentSearchIndex {
    # Each roster student's name, normalised (Get-StudentNameKey), worked out
    # once per roster: typing searches thousands of names.
    # Staff too (46-Staff.ps1), keyed by email.
    $r = $script:Roster
    $st = $script:Staff
    $sc = if ($st) { $st.Count } else { 0 }
    $c = $script:StudentKeyCache
    if ($c -and [object]::ReferenceEquals($c.Roster, $r) -and $c.Count -eq $r.Count -and [object]::ReferenceEquals($c.Staff, $st) -and $c.StaffCount -eq $sc) { return $c.Keys }
    $keys = @{}
    # Get-StudentNameKey, inlined: 8,000 function calls cost seconds in PowerShell 5.1.
    $comma = [regex]'^([^,]+),\s*(.+)$'; $dots = [regex]'[._]'; $junk = [regex]"[^a-z0-9' -]"; $sp = [regex]'\s+'
    foreach ($id in @($r.Keys)) {
        $t = ([string]$r[$id]).Trim().ToLowerInvariant()
        $m = $comma.Match($t); if ($m.Success) { $t = $m.Groups[2].Value + ' ' + $m.Groups[1].Value }
        $t = $sp.Replace($junk.Replace($dots.Replace($t, ' '), ''), ' ').Trim()
        $keys[[string]$id] = " $t "
    }
    if ($st) { foreach ($id in @($st.Keys)) { if (-not $keys.ContainsKey($id)) { $keys[[string]$id] = " $(Get-StudentNameKey ([string]$st[$id].Name)) " } } }
    $script:StudentKeyCache = @{ Roster = $r; Count = $r.Count; Staff = $st; StaffCount = $sc; Keys = $keys }
    return $keys
}

function Find-RosterStudents {
    <#
        Roster students matching what was typed: every word of it is in the
        name (any order, any case; 'Doe, Jane' works), or the ID starts with
        it. Sorted by last name. Each: Id, Name, Grade, Has (devices now).
        At most -Max; Total says how many matched.
    #>
    param([string]$Text, [int]$Max = 200)
    # A pasted student email searches by its ID.
    $t = if (${function:ConvertFrom-StudentEmail}) { ConvertFrom-StudentEmail $Text } else { "$Text".Trim() }
    # A staff member's email searches by itself.
    if ("$Text".IndexOf('@') -ge 0 -and ${function:Find-StaffMember} -and (Find-StaffMember $Text)) { $t = (Find-StaffMember $Text).Id }
    $none = [pscustomobject]@{ Students = @(); Total = 0 }
    $staffN = if ($script:Staff) { $script:Staff.Count } else { 0 }
    if (-not $t -or ((-not $script:Roster -or -not $script:Roster.Count) -and -not $staffN)) { return $none }
    $keys = Get-StudentSearchIndex
    $words = @((Get-StudentNameKey $t) -split ' ' | Where-Object { $_ })
    $hits = New-Object System.Collections.ArrayList
    foreach ($id in @($keys.Keys)) {
        $ok = $id.StartsWith($t, [StringComparison]::OrdinalIgnoreCase)
        if (-not $ok -and $words.Count) {
            $nk = $keys[$id]; $ok = $true
            foreach ($w in $words) { if ($nk.IndexOf($w, [StringComparison]::Ordinal) -lt 0) { $ok = $false; break } }
        }
        if ($ok) { [void]$hits.Add($id) }
    }
    $has = @{}
    foreach ($a in @($script:IssuedByAsset.Keys)) { $s = [string]$script:IssuedByAsset[$a].StudentId; if ($s) { $has[$s] = 1 + [int]$has[$s] } }
    $rows = foreach ($id in $hits) {
        $name = if ($script:Roster.ContainsKey($id)) { [string]$script:Roster[$id] } else { [string]$script:Staff[$id].Name }
        $w = @("$name".Trim() -split '\s+')
        [pscustomobject]@{ Id = $id; Name = $name; Has = [int]$has[$id]; Sort = ('{0}|{1}|{2}' -f $w[-1].ToLowerInvariant(), $name.ToLowerInvariant(), $id) }
    }
    # An exact ID first (a scanned card), then by last name.
    $sorted = @($rows | Sort-Object @{ Expression = { if ($_.Id -eq $t) { 0 } else { 1 } } }, Sort | Select-Object -First $Max)
    foreach ($s in $sorted) {
        $i = Get-StudentInfo $s.Id
        $s | Add-Member -NotePropertyName Grade -NotePropertyValue $(if ($i) { [string]$i.Grade } else { '' })
    }
    return [pscustomobject]@{ Students = $sorted; Total = @($rows).Count }
}

function Get-StudentRecentDevices([string]$StudentId) {
    <#
        Chromebooks whose last user in the saved copy of Google's list is this
        student's account, latest sync first: AssetId, Serial, LastSync,
        Station (what the station says of it). @{ Devices; Mail; Cache }.
        Shown only, never saved.
    #>
    $mail = if (${function:Get-StudentMailGuess}) { Get-StudentMailGuess $StudentId } else { '' }
    $cache = if (${function:Read-GoogleDeviceCache}) { Read-GoogleDeviceCache } else { $null }
    $out = New-Object System.Collections.ArrayList
    if ($mail -and $cache) {
        foreach ($d in @($cache.Devices)) {
            if (-not $d -or "$($d.LastUser)" -ne $mail) { continue }
            [void]$out.Add((New-StudentRecentRow $StudentId "$($d.Serial)" "$($d.AssetId)" "$($d.LastSync)" 'Last user'))
        }
    }
    return @{ Devices = @($out | Sort-Object LastSync -Descending); Mail = $mail; Cache = $cache }
}

function New-StudentRecentRow([string]$StudentId, [string]$Serial, [string]$GoogleAssetId, [string]$LastSync, [string]$SignIn) {
    # One Chromebook in "Recently signed in to", with what the station says of it.
    $sn = "$Serial".Trim()
    $a = if ($sn -and $script:AssignedBySerial.ContainsKey($sn)) { [string]$script:AssignedBySerial[$sn] } else { '' }
    $st = if (-not $a) { 'Not tagged here' }
          elseif ($script:IssuedByAsset.ContainsKey($a)) { if ([string]$script:IssuedByAsset[$a].StudentId -eq $StudentId) { 'Handed out to this student' } else { 'Handed out to another student' } }
          elseif (Get-DeviceCondition $a) { Get-ConditionLabel ([string](Get-DeviceCondition $a).Status) }
          else { 'Not handed out' }
    # Handed out to someone else: who (the Student tab links to them).
    $holder = if ($a -and $script:IssuedByAsset.ContainsKey($a) -and [string]$script:IssuedByAsset[$a].StudentId -ne $StudentId) { [string]$script:IssuedByAsset[$a].StudentId } else { '' }
    return [pscustomobject]@{ AssetId = $(if ($a) { $a } else { "$GoogleAssetId".Trim() }); Serial = $sn; LastSync = $LastSync; SignIn = $SignIn; Station = $st; Tagged = [bool]$a; HolderId = $holder }
}

function Get-StudentGoogleDevices([string]$StudentId, [string]$Mail) {
    # Check Google now: every Chromebook Google lists the student's account on
    # (Find-GoogleDevicesByRecentUser), the ones they were last on first.
    $rows = foreach ($d in @(Find-GoogleDevicesByRecentUser $Mail)) {
        if (-not $d) { continue }
        $how = if ($d.Position -eq 1) { 'Last user' } else { "Recent user ($($d.Position) of $($d.Users))" }
        $r = New-StudentRecentRow $StudentId $d.Serial $d.AssetId $d.LastSync $how
        $r | Add-Member -NotePropertyName Position -NotePropertyValue $d.Position
        $r
    }
    return @($rows | Sort-Object Position, @{ Expression = 'LastSync'; Descending = $true })
}

function Set-StudentLayout {
    # The student list on the left; their devices and Google's recent ones on
    # the right, sharing the extra height.
    param($Size = $null)
    $u = $script:ManUi
    if (-not $u -or -not $u.StuPage) { return }
    $W, $H = Get-ManPageSize $u.StuPage $Size
    $lw = 300 + [int](($W - 866) * 0.25)
    $u.StuFind.Width = $lw
    $u.StuCount.Width = $lw
    $u.StuList.SetBounds(10, 88, $lw, $H - 98)
    $x = 10 + $lw + 10; $rw = $W - 10 - $x
    $u.StuHead.SetBounds($x, 6, $rw, 26)
    $u.StuSub.SetBounds($x, 32, $rw, 20)
    $extra = $H - 520
    $dh = 200 + [int]($extra * 0.55)
    $u.StuDevLabel.SetBounds($x, 56, $rw, 20)
    $u.StuDevices.SetBounds($x, 78, $rw, $dh)
    $y = 78 + $dh + 10
    $u.StuRecentLabel.SetBounds($x, ($y + 4), ($rw - 190), 20)
    $u.StuGoogle.SetBounds(($x + $rw - 180), $y, 180, 26)
    $u.StuRecent.SetBounds($x, $y + 30, $rw, $H - 50 - ($y + 30) - 8)
    $u.StuOpen.Location = New-Object System.Drawing.Point($x, ($H - 46))
    $u.StuHistory.Location = New-Object System.Drawing.Point(($u.StuOpen.Right + 8), ($H - 46))
    $u.StuReason.Location = New-Object System.Drawing.Point(($u.StuHistory.Right + 8), ($H - 46))
    $u.StuSay.SetBounds(($u.StuReason.Right + 10), ($H - 40), [Math]::Max(60, $W - 10 - ($u.StuReason.Right + 10)), 24)
}

function Add-ManageStudentTab($Page) {
    # Builds the Student tab into $Page and adds its parts to $script:ManUi.
    $u = $script:ManUi
    $null = New-ManLabel $Page 'Type part of a name, or an ID (or scan a card)' 10 10 300
    $find = New-ManText $Page 'txtStudentFind' 10 30 300 28 -MonoSize 12
    $cnt = New-ManLabel $Page '' 10 64 300
    $cnt.Name = 'lblStudentCount'
    $lv = New-ManList $Page 'lvStudents' 10 88 300 422 @('Name', 150, 'ID', 90, 'Grade', 56, 'Has', 40)
    $lv.MultiSelect = $false
    $head = New-ManLabel $Page 'Pick a student to see their devices.' 320 6 536 26 -Bold
    $head.Name = 'lblStudentHead'
    if (${function:New-ThemeFont}) { $head.Font = New-ThemeFont 'Segoe UI Semibold' 12 }
    # Under the name: the ID (in the label face), grade and homeroom.
    $sub = New-ManLabel $Page '' 320 32 536 20
    $sub.Name = 'lblStudentSub'
    if ($script:Theme) { $sub.ForeColor = $script:Theme.Slate }
    $dl = New-ManLabel $Page 'Devices handed out here (newest first)' 320 56 536
    $dev = New-ManList $Page 'lvStudentDevices' 320 78 536 200 @('Asset', 96, 'Serial', 104, 'Type', 80, 'Handed out', 112, 'Checked in', 112, 'By', 80, 'Reason', 170)
    $dev.MultiSelect = $false
    $rl = New-ManLabel $Page 'Recently signed in to' 320 288 536
    $rec = New-ManList $Page 'lvStudentRecent' 320 310 536 160 @('Asset', 96, 'Serial', 110, 'Last sync', 120, 'Sign-in', 160, 'At the station', 200)
    $rec.MultiSelect = $false
    $goo = New-ManButton $Page 'btnStudentCheckGoogle' 'Check Google now' 676 284 180 26
    $goo.Enabled = $false
    $open = New-ManButton $Page 'btnStudentOpenDevice' 'Open in Device tab' 320 474 140
    $hist = New-ManButton $Page 'btnStudentHistory' 'Device history page' 468 474 150
    $why = New-ManButton $Page 'btnStudentReason' 'Set reason...' 626 474 110
    $say = New-ManLabel $Page '' 628 480 228
    $say.Name = 'lblStudentSay'
    if ($script:ThemeReady) {
        # Status words as coloured pills, asset IDs in the label face, and the
        # message beside the buttons as a notice that clears itself.
        [AssetTagger.Skin]::List($lv, 28, -1, 1, $script:FontId)
        [AssetTagger.Skin]::List($dev, 28, 4, 0, $script:FontId)
        [AssetTagger.Skin]::List($rec, 28, -2, 0, $script:FontId)
        [AssetTagger.Skin]::Notice($say, 10)
    }
    # Columns fill the lists' width as the window grows (08b-Theme.ps1).
    if (${function:Enable-ListFill}) { Enable-ListFill $lv 0 0.7; Enable-ListFill $dev 6 0.7; Enable-ListFill $rec 4 0.7 }
    # Asset IDs and serials open on the Device tab; a Chromebook handed out to
    # another student links to them.
    if (${function:Set-ListLinks}) {
        Set-ListLinks $dev @{ 0 = 'Device'; 1 = 'Device' }
        Set-ListLinks $rec @{ 0 = 'Device'; 1 = 'Device'; 4 = @('Student', '^Handed out to another student$') }
    }
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 250
    foreach ($k in @{ StuPage = $Page; StuFind = $find; StuCount = $cnt; StuList = $lv; StuHead = $head; StuSub = $sub; StuDevLabel = $dl; StuDevices = $dev
                      StuRecentLabel = $rl; StuRecent = $rec; StuGoogle = $goo; StuOpen = $open; StuHistory = $hist; StuReason = $why; StuSay = $say; StuTimer = $timer; StuId = ''; StuPick = $null }.GetEnumerator()) {
        $u[$k.Key] = $k.Value
    }

    $u.StuNote = {
        # The message beside the buttons: ok (green), warn (amber), error (red)
        # or plain.
        param([string]$Text, [string]$Kind = '')
        $u = $script:ManUi
        $t = $script:Theme
        $u.StuSay.ForeColor = if (-not $t) { [System.Drawing.SystemColors]::ControlText } else { switch ($Kind) { 'ok' { $t.Green } 'warn' { $t.Amber } 'error' { $t.Red } default { $t.Ink } } }
        $u.StuSay.Text = $Text
    }
    $u.DoStuSearch = {
        $u = $script:ManUi
        $u.StuTimer.Stop()
        $t = $u.StuFind.Text.Trim()
        $r = Find-RosterStudents $t
        $u.StuList.BeginUpdate(); $u.StuList.Items.Clear()
        foreach ($s in $r.Students) {
            $it = New-Object System.Windows.Forms.ListViewItem([string]$s.Name)
            foreach ($c in @($s.Id, (Format-GradeText $s.Grade), $(if ($s.Has) { [string]$s.Has } else { '' }))) { [void]$it.SubItems.Add([string]$c) }
            $it.Tag = $s.Id
            [void]$u.StuList.Items.Add($it)
        }
        $u.StuList.EndUpdate()
        $u.StuCount.Text = if (-not $t) { '' }
            elseif (-not $script:Roster -or -not $script:Roster.Count) { 'No roster yet: import one from your student system.' }
            elseif (-not $r.Total) { 'No student matches.' }
            elseif ($r.Total -gt $r.Students.Count) { "$($r.Total) match; the first $($r.Students.Count) shown. Type more of the name." }
            else { "$($r.Total) match$(if ($r.Total -ne 1) { 'es' })." }
        return $r
    }
    $u.DoStuShow = {
        param([string]$Id)
        $u = $script:ManUi
        $u.StuId = $Id; $u.StuPick = $null; $u.StuSay.Text = ''
        $u.StuDevices.Items.Clear(); $u.StuRecent.Items.Clear()
        $u.StuGoogle.Enabled = $false
        if (-not $Id) { $u.StuHead.Text = 'Pick a student to see their devices.'; $u.StuSub.Text = ''; $u.StuRecentLabel.Text = 'Recently signed in to'; return }
        $name = if ($script:Roster.ContainsKey($Id)) { [string]$script:Roster[$Id] } else { '' }
        $i = Get-StudentInfo $Id
        $bits = @()
        if ($i -and $i.Grade) { $bits += "Grade $(Format-GradeText $i.Grade)" }
        if ($i -and $i.Homeroom) { $bits += "Homeroom $($i.Homeroom)" }
        $u.StuHead.Text = if ($name) { $name } else { "$Id (not on the roster)" }
        $u.StuSub.Text = (@($Id) + $bits) -join "   $([char]0x00B7)   "
        $hist = @(Get-StudentDeviceHistory $Id)
        $u.StuDevices.BeginUpdate()
        foreach ($e in $hist) {
            $it = New-Object System.Windows.Forms.ListViewItem([string]$e.AssetId)
            $ty = if ($e.AssetId -and ${function:Get-DeviceType}) { [string](Get-DeviceType $e.AssetId) } else { '' }
            $in = if ($e.Now) { 'Has it now' } elseif ($e.In) { Format-ReportDate $e.In } else { '' }
            foreach ($c in @($e.Serial, $ty, (Format-ReportDate $e.Out), $in, $e.OutBy, $e.Reason)) { [void]$it.SubItems.Add([string]$c) }
            # The check-in's time: Set reason... keys the reason by it.
            $it.Name = [string]$e.In
            if ($e.Now) { $it.Font = New-Object System.Drawing.Font($u.StuDevices.Font, [System.Drawing.FontStyle]::Bold) }
            $it.Tag = [string]$(if ($e.AssetId) { $e.AssetId } else { $e.Serial })
            [void]$u.StuDevices.Items.Add($it)
        }
        $u.StuDevices.EndUpdate()
        $now = @($hist | Where-Object { $_.Now }).Count
        $u.StuDevLabel.Text = if (-not $hist.Count) { 'No device has been handed out to this student here.' } else { "Devices handed out here (newest first): has $now now, $($hist.Count - $now) before" }
        $r = Get-StudentRecentDevices $Id
        & $u.FillStuRecent $r.Devices
        $u.StuGoogle.Enabled = [bool]$r.Mail
        $age = if ($r.Cache -and $r.Cache.At -is [datetime]) { ", saved $($r.Cache.At.ToString('yyyy-MM-dd HH:mm'))" } else { '' }
        $u.StuRecentLabel.Text = if (-not $r.Cache) { 'Recently signed in to: no saved copy of Google''s list (Manage > Reports > Refresh from Google).' }
            elseif (-not $r.Mail) { 'Recently signed in to: the student''s Google account isn''t known (no email in the roster, no StudentEmailDomain).' }
            elseif (-not $r.Devices.Count) { "Recently signed in to: no Chromebook in Google's list has them as its last user$age." }
            else { "Recently signed in to: Chromebooks whose last user is them, from Google's list$age" }
    }
    $u.FillStuRecent = {
        param($Rows)
        $u = $script:ManUi
        $u.StuPick = $null
        $u.StuRecent.BeginUpdate(); $u.StuRecent.Items.Clear()
        foreach ($d in @($Rows)) {
            if (-not $d) { continue }
            $it = New-Object System.Windows.Forms.ListViewItem([string]$d.AssetId)
            foreach ($c in @($d.Serial, $(if ($d.LastSync) { Format-ShortTime $d.LastSync } else { '' }), $d.SignIn, $d.Station)) { [void]$it.SubItems.Add([string]$c) }
            $it.Tag = [string]$(if ($d.Tagged) { $d.AssetId } else { $d.Serial })
            $it.Name = [string]$d.HolderId
            [void]$u.StuRecent.Items.Add($it)
        }
        $u.StuRecent.EndUpdate()
    }
    $u.DoStuGoogle = {
        # Check Google now: every Chromebook Google lists the student on, read
        # live (the student's account email goes to Google as the search).
        # Shown only; nothing is saved and the issued-to student never changes.
        $u = $script:ManUi
        if (-not $u.StuId) { & $u.StuNote 'Pick a student first.' 'warn'; return $null }
        $mail = Get-StudentMailGuess $u.StuId
        if (-not $mail) { & $u.StuNote 'The student''s Google account isn''t known.' 'warn'; return $null }
        if (-not (Read-GoogleSignIn)) { & $u.StuNote 'Sign in to Google first (Google sign-in... at the top right).' 'warn'; return $null }
        & $u.StuNote 'Asking Google...'
        [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
        try { $rows = @(Get-StudentGoogleDevices $u.StuId $mail) }
        catch { & $u.StuNote "Google: $($_.Exception.Message)" 'error'; return $null }
        finally { [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::Default }
        & $u.FillStuRecent $rows
        $n = $rows.Count
        $u.StuRecentLabel.Text = if (-not $n) { "Recently signed in to: Google lists them on no Chromebook (checked $(Get-Date -Format 'h:mm tt'))." }
            else { "Recently signed in to: $n Chromebook$(if ($n -ne 1) { 's' }) Google lists them on, checked $(Get-Date -Format 'h:mm tt'); not saved" }
        $u.StuSay.Text = ''
        return $rows
    }
    $u.DoStuOpen = {
        # The device picked in either list, on the Device tab (looked up there).
        $u = $script:ManUi
        $v = if ($u.StuPick) { [string]$u.StuPick } else { '' }
        if (-not $v) { & $u.StuNote 'Pick a device first.' 'warn'; return }
        $u.Tabs.SelectedTab = $u.DevPage
        $u.Dev.Text = $v
        & $u.DoFind
    }
    $u.DoStuReason = {
        # Set reason...: why the picked device came back (add one, or fix it).
        $u = $script:ManUi
        if (-not $u.StuId) { & $u.StuNote 'Pick a student first.' 'warn'; return $null }
        if ($u.StuDevices.SelectedItems.Count -ne 1) { & $u.StuNote 'Pick a device in the list above first.' 'warn'; return $null }
        $it = $u.StuDevices.SelectedItems[0]
        $a = [string]$it.Text; $at = [string]$it.Name
        if (-not $a -or -not $at) { & $u.StuNote "$(if ($a) { $a } else { 'That device' }) hasn't been checked in, so there's no reason to give." 'warn'; return $null }
        $was = [string]$it.SubItems[6].Text
        $msg = "$a was checked in from $(Format-Student ([pscustomobject]@{ Id = $u.StuId; Name = [string]$script:Roster[$u.StuId] })) on $(Format-ReportDate $at).$(if ($was) { "`r`n`r`nNow: $was" })`r`n`r`nWhy did it come back?"
        $why = Read-ReturnReason -AssetId $a -Message $msg
        if (-not $why) { & $u.StuNote 'Nothing changed.'; return $null }
        try { $why = Set-ReturnReason -AssetId $a -StudentId $u.StuId -At $at -Reason $why }
        catch { & $u.StuNote "Not saved: $($_.Exception.Message)" 'error'; return $null }
        $it.SubItems[6].Text = $why
        & $u.StuNote "Reason saved for $a." 'ok'
        return $why
    }
    $u.DoStuHistory = {
        $u = $script:ManUi
        if (-not $u.StuId) { & $u.StuNote 'Pick a student first.' 'warn'; return $null }
        $out = Export-StudentHistory $u.StuId
        & $u.StuNote "Opening $([IO.Path]::GetFileName($out.Path))." 'ok'
        if (-not $UiTest) { Start-Process $out.Path }
        return $out
    }

    $find.Add_TextChanged({ $script:ManUi.StuTimer.Stop(); $script:ManUi.StuTimer.Start() })
    $timer.Add_Tick({ $null = & $script:ManUi.DoStuSearch })
    $find.Add_KeyDown({
        param($s, $e)
        if ($e.KeyCode -ne 'Return') { return }
        $e.SuppressKeyPress = $true
        $u = $script:ManUi
        $r = & $u.DoStuSearch
        # One match (or a scanned ID): show it straight away.
        if ($u.StuList.Items.Count -and ($r.Total -eq 1 -or [string]$u.StuList.Items[0].Tag -eq $(if (${function:ConvertFrom-StudentEmail}) { ConvertFrom-StudentEmail $u.StuFind.Text } else { $u.StuFind.Text.Trim() }))) {
            $u.StuList.Items[0].Selected = $true
            & $u.DoStuShow ([string]$u.StuList.Items[0].Tag)
        }
    })
    $lv.Add_SelectedIndexChanged({
        $u = $script:ManUi
        if ($u.StuList.SelectedItems.Count -eq 1) { $id = [string]$u.StuList.SelectedItems[0].Tag; if ($id -ne $u.StuId) { & $u.DoStuShow $id } }
    })
    foreach ($l in @($dev, $rec)) {
        $l.Add_SelectedIndexChanged({ param($s, $e) if ($s.SelectedItems.Count -eq 1) { $script:ManUi.StuPick = [string]$s.SelectedItems[0].Tag } })
        $l.Add_ItemActivate({ param($s, $e) if ($s.SelectedItems.Count -eq 1) { $script:ManUi.StuPick = [string]$s.SelectedItems[0].Tag; & $script:ManUi.DoStuOpen } })
    }
    $goo.Add_Click({ $null = & $script:ManUi.DoStuGoogle })
    $open.Add_Click({ & $script:ManUi.DoStuOpen })
    $hist.Add_Click({ $null = & $script:ManUi.DoStuHistory })
    $why.Add_Click({ $null = & $script:ManUi.DoStuReason })
    $Page.Add_Resize({ Set-StudentLayout })
    Set-StudentLayout
}
