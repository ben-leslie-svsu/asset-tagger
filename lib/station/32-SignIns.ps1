# Sign-in history, the "Using other devices" report and the daily refresh.
#
# Google lists, for each Chromebook, the accounts recently signed in to it,
# newest first, with no dates. Each Refresh from Google (the button, or the
# daily one below) compares a device's list with the one it read before and
# notes who signed in since: an account that is new on the list or moved up
# it, and the last user when the device has synced since. The first time a
# device is seen, everyone on its list counts. So the days are an estimate,
# good enough to see a pattern over weeks.
#
# data\recent-users.csv: each device's list as last read (to compare with).
# data\signin-history.csv: one row per device and account, with the days the
# account was seen signing in. Both stay on this PC: never sent anywhere,
# not backed up (Refresh builds them again over time), and never used to
# change who a device is issued to - that is the tech's job.

$script:RecentUsersPath = Join-Path (Split-Path -Parent $script:GoogleDevicesPath) 'recent-users.csv'
$script:SignInHistoryPath = Join-Path (Split-Path -Parent $script:GoogleDevicesPath) 'signin-history.csv'
# Days are stored as a number: days since this date.
$script:SignInEpoch = New-Object DateTime(2020, 1, 1)

function ConvertTo-SignInDay([datetime]$Date) { return [int]($Date.Date - $script:SignInEpoch).TotalDays }
function ConvertFrom-SignInDay([int]$Day) { return $script:SignInEpoch.AddDays($Day) }

function Get-SignInsSince {
    <#
        The accounts that signed in between two reads of a device's list
        (newest first). Google moves an account to the front when it signs
        in, so everyone else keeps their order: the accounts after the last
        one out of order (or new) didn't sign in. -Synced: the device synced
        in between, so its last user used it too. -Before $null: the first
        read, everyone counts.
    #>
    param([string[]]$Before, [string[]]$Now, [bool]$Synced = $false)
    $now = @($Now | Where-Object { $_ })
    if ($null -eq $Before) { return $now }
    $prev = [System.Collections.Generic.List[string]]::new()
    foreach ($b in @($Before)) { if ($b) { $prev.Add($b) } }
    $k = $now.Count; $at = [int]::MaxValue
    for ($i = $now.Count - 1; $i -ge 0; $i--) {
        $p = $prev.IndexOf($now[$i])
        if ($p -ge 0 -and $p -lt $at) { $at = $p; $k = $i } else { break }
    }
    $out = [System.Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt $k; $i++) { $out.Add($now[$i]) }
    if ($Synced -and $now.Count -and -not $out.Contains($now[0])) { $out.Insert(0, $now[0]) }
    return $out.ToArray()
}

function Read-RecentUsers {
    # Each device's list as last read: serial key -> @{ LastSync; Users }.
    $map = @{}
    if (-not [IO.File]::Exists($script:RecentUsersPath)) { return $map }
    foreach ($r in @(Import-CsvFile $script:RecentUsersPath)) {
        $k = ConvertTo-SerialKey "$($r.Serial)"
        if ($k) { $map[$k] = @{ LastSync = "$($r.LastSync)"; Users = @("$($r.Users)" -split ' ' | Where-Object { $_ }) } }
    }
    return $map
}

function Read-SignInHistory {
    # "SERIAL|email" -> @{ Serial; Email; Days (a list of day numbers) }.
    $map = @{}
    if (-not [IO.File]::Exists($script:SignInHistoryPath)) { return $map }
    foreach ($r in @(Import-CsvFile $script:SignInHistoryPath)) {
        $sn = "$($r.Serial)".Trim(); $m = "$($r.Email)".Trim().ToLowerInvariant()
        if (-not $sn -or -not $m) { continue }
        $days = [System.Collections.Generic.List[int]]::new()
        foreach ($d in ("$($r.Days)" -split ' ')) { $n = 0; if ([int]::TryParse($d, [ref]$n)) { $days.Add($n) } }
        $map["$(ConvertTo-SerialKey $sn)|$m"] = @{ Serial = $sn; Email = $m; Days = $days }
    }
    return $map
}

function Update-SignInHistory {
    <#
        After a read of the Chromebook list: notes today's sign-ins and saves
        each device's list for next time. -Devices: @{ Serial; LastSync;
        Users (emails, newest first) } (Step-FleetRefresh). Days older than
        SignInHistoryDays are dropped. Returns how many sign-ins it noted.
    #>
    param($Devices, [datetime]$Date = (Get-Date))
    $today = ConvertTo-SignInDay $Date
    $keep = [int]$cfg.SignInHistoryDays; if ($keep -le 0) { $keep = 90 }
    $prev = Read-RecentUsers
    $hist = Read-SignInHistory
    $noted = 0
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('Serial,LastSync,Users')
    foreach ($d in @($Devices)) {
        if (-not $d -or -not "$($d.Serial)") { continue }
        $key = ConvertTo-SerialKey "$($d.Serial)"
        $users = @($d.Users | Where-Object { $_ } | ForEach-Object { "$_".ToLowerInvariant() })
        $p = $prev[$key]
        $before = if ($p) { [string[]]@($p.Users) } else { $null }
        $synced = [bool]($p -and "$($d.LastSync)" -and "$($d.LastSync)" -ne "$($p.LastSync)")
        foreach ($m in @(Get-SignInsSince -Before $before -Now $users -Synced $synced)) {
            $hk = "$key|$m"
            if (-not $hist.ContainsKey($hk)) { $hist[$hk] = @{ Serial = "$($d.Serial)"; Email = $m; Days = [System.Collections.Generic.List[int]]::new() } }
            if (-not $hist[$hk].Days.Contains($today)) { $hist[$hk].Days.Add($today); $noted++ }
        }
        [void]$lines.Add((@((ConvertTo-CsvField "$($d.Serial)"), (ConvertTo-CsvField "$($d.LastSync)"), (ConvertTo-CsvField ($users -join ' '))) -join ','))
    }
    Write-TextFileAtomic -Path $script:RecentUsersPath -Lines $lines
    $from = $today - $keep
    $out = New-Object System.Collections.ArrayList
    [void]$out.Add('Serial,Email,Days')
    foreach ($e in @($hist.Values | Sort-Object { $_.Serial }, { $_.Email })) {
        $days = @($e.Days | Where-Object { $_ -gt $from } | Sort-Object -Unique)
        if (-not $days.Count) { continue }
        [void]$out.Add((@((ConvertTo-CsvField $e.Serial), (ConvertTo-CsvField $e.Email), ($days -join ' ')) -join ','))
    }
    Write-TextFileAtomic -Path $script:SignInHistoryPath -Lines $out
    return $noted
}

function Get-SignInHistoryStart {
    # The first day the history holds, or $null when there is none yet.
    $first = [int]::MaxValue
    foreach ($e in @((Read-SignInHistory).Values)) { foreach ($d in $e.Days) { if ($d -lt $first) { $first = $d } } }
    if ($first -eq [int]::MaxValue) { return $null }
    return (ConvertFrom-SignInDay $first)
}

# ---------------------------------------------------------------- the report

$script:OtherDevicesOptions = @{ Days = 30; MinDays = 3; MinDevices = 2; Carts = $false; NoDevice = $true }

function Get-OtherDevicesRows {
    <#
        Manage > Reports > Using other devices: students the sign-in history
        shows signing in to devices that aren't theirs, in the last -Options
        .Days days. A student is listed when, on at least .MinDays days, they
        used other devices:
          - more days than their own device: "Not using their own device";
          - or on at least .MinDevices other devices: "Uses several devices";
          - or they have no device handed out (.NoDevice): "No device handed out".
        Their own: every device the station has handed out to them (a loaner
        included). Cart devices only count with .Carts. One row per student,
        in the report's columns: AssetId and Serial are their own device (the
        first), User is their ID. Reads only local files; changes nothing.
    #>
    param($Cache, $Options = $null, [datetime]$Date = (Get-Date))
    $o = @{}; foreach ($k in $script:OtherDevicesOptions.Keys) { $o[$k] = $script:OtherDevicesOptions[$k] }
    if ($Options) { foreach ($k in @($Options.Keys)) { $o[$k] = $Options[$k] } }
    $from = (ConvertTo-SignInDay $Date) - [Math]::Max(1, [int]$o.Days) + 1
    # Accounts -> student IDs, from the roster (its email, else ID@domain).
    $byMail = @{}
    foreach ($id in @($script:Roster.Keys)) { $m = Get-StudentMailGuess ([string]$id); if ($m) { $byMail[$m.ToLowerInvariant()] = [string]$id } }
    $ownBySerial = @{}; $assetBySerial = @{}
    foreach ($a in @($script:AssignedById.Keys)) { $assetBySerial[(ConvertTo-SerialKey $script:AssignedById[$a])] = [string]$a }
    foreach ($a in @($script:IssuedByAsset.Keys)) {
        $sn = [string]$script:AssignedById[$a]
        if ($sn) { $ownBySerial[(ConvertTo-SerialKey $sn)] = [string]$script:IssuedByAsset[$a].StudentId }
    }
    $cart = @{}
    if ($script:CartByAsset) { foreach ($a in @($script:CartByAsset.Keys)) { $sn = [string]$script:AssignedById[$a]; if ($sn) { $cart[(ConvertTo-SerialKey $sn)] = $true } } }
    $google = @{}
    if ($Cache) { foreach ($d in @($Cache.Devices)) { if ($d.Serial) { $google[(ConvertTo-SerialKey $d.Serial)] = $d } } }
    # Student -> @{ Own = serial -> days; Other = serial -> days }.
    $seen = @{}
    foreach ($e in @((Read-SignInHistory).Values)) {
        $id = $byMail[$e.Email]
        if (-not $id) { continue }
        $days = @($e.Days | Where-Object { $_ -ge $from })
        if (-not $days.Count) { continue }
        $key = ConvertTo-SerialKey $e.Serial
        $mine = $ownBySerial[$key] -eq $id
        if (-not $mine -and $cart.ContainsKey($key) -and -not $o.Carts) { continue }
        if (-not $seen.ContainsKey($id)) { $seen[$id] = @{ Own = @{}; Other = @{} } }
        $side = if ($mine) { $seen[$id].Own } else { $seen[$id].Other }
        $side[$e.Serial] = $days
    }
    $out = New-Object System.Collections.ArrayList
    foreach ($id in @($seen.Keys)) {
        $s = $seen[$id]
        if (-not $s.Other.Count) { continue }
        $otherDays = @($s.Other.Values | ForEach-Object { $_ } | Sort-Object -Unique).Count
        $ownAll = @($s.Own.Values | ForEach-Object { $_ } | Sort-Object -Unique)
        if ($otherDays -lt [int]$o.MinDays) { continue }
        $mine = @(Get-StudentDevices $id)
        $why = ''
        if ($mine.Count) {
            if ($otherDays -gt $ownAll.Count) { $why = 'Not using their own device' }
            elseif ($s.Other.Count -ge [int]$o.MinDevices) { $why = 'Uses several devices' }
        } elseif ($o.NoDevice) { $why = 'No device handed out' }
        if (-not $why) { continue }
        $parts = foreach ($sn in @($s.Other.Keys | Sort-Object { -$s.Other[$_].Count }, { $_ })) {
            $k = ConvertTo-SerialKey $sn
            $name = if ($assetBySerial[$k]) { $assetBySerial[$k] } else { $sn }
            $whose = if ($ownBySerial[$k]) { ", another student's" } elseif ($cart.ContainsKey($k)) { ', cart' } else { '' }
            $n = $s.Other[$sn].Count
            "$name$whose $n day$(if ($n -ne 1) { 's' })"
        }
        $text = "${why}: other devices on $otherDays day$(if ($otherDays -ne 1) { 's' }) ($($parts -join '; '))."
        if ($mine.Count) {
            $text += if ($ownAll.Count) { " Own device on $($ownAll.Count) day$(if ($ownAll.Count -ne 1) { 's' }), last $((ConvertFrom-SignInDay $ownAll[-1]).ToString('yyyy-MM-dd'))." } else { " Own device not seen in $([int]$o.Days) days." }
        }
        $a = if ($mine.Count) { [string]$mine[0] } else { '' }
        $sn = if ($a) { [string]$script:AssignedById[$a] } else { '' }
        $g = if ($sn) { $google[(ConvertTo-SerialKey $sn)] } else { $null }
        if (-not $g) { $g = @{} }
        [void]$out.Add(@{ AssetId = $a; Serial = $sn; Status = [string]$g.Status; Model = [string]$g.Model; OU = [string]$g.OU; Location = [string]$g.Location
                          User = $id; LastSync = [string]$g.LastSync; UpdatesTo = [string]$g.AutoUpdateThrough; Issue = $text
                          Why = $why; OtherDays = $otherDays })
    }
    return @($out | Sort-Object { $_.Why }, { -$_.OtherDays }, { $_.User })
}

function Read-OtherDevicesOptions {
    # The report's settings, asked before it runs: @{ Days; MinDays;
    # MinDevices; Carts; NoDevice }, or $null for Cancel. Starts from the
    # last ones used. (Tests replace this.)
    param($Owner = $null)
    $c = $script:OtherDevicesOptions
    $max = [int]$cfg.SignInHistoryDays; if ($max -le 0) { $max = 90 }
    $dlg = New-SmallDialog 'Using other devices' 420 258
    $y = 14
    $mk = {
        param([string]$Text, [int]$Min, [int]$Max, [int]$Value)
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $Text; $l.Location = New-Object System.Drawing.Point(16, ($script:OdY + 3)); $l.Size = New-Object System.Drawing.Size(290, 22)
        $n = New-Object System.Windows.Forms.NumericUpDown
        $n.Minimum = $Min; $n.Maximum = $Max; $n.Value = [Math]::Min($Max, [Math]::Max($Min, $Value))
        $n.Location = New-Object System.Drawing.Point(318, $script:OdY); $n.Size = New-Object System.Drawing.Size(80, 24)
        $dlg.Controls.Add($l); $dlg.Controls.Add($n)
        $script:OdY += 34
        return $n
    }
    $script:OdY = $y
    $nDays = & $mk 'Look back this many days' 1 $max ([int]$c.Days)
    $nMin = & $mk 'Using other devices on at least (days)' 1 $max ([int]$c.MinDays)
    $nDev = & $mk 'Or on at least this many other devices' 1 50 ([int]$c.MinDevices)
    $chkCart = New-Object System.Windows.Forms.CheckBox
    $chkCart.Text = 'Count cart devices (sharing those is expected)'; $chkCart.Checked = [bool]$c.Carts
    $chkCart.Location = New-Object System.Drawing.Point(16, $script:OdY); $chkCart.Size = New-Object System.Drawing.Size(390, 24)
    $chkNo = New-Object System.Windows.Forms.CheckBox
    $chkNo.Text = 'List students with no device handed out'; $chkNo.Checked = [bool]$c.NoDevice
    $chkNo.Location = New-Object System.Drawing.Point(16, ($script:OdY + 28)); $chkNo.Size = New-Object System.Drawing.Size(390, 24)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'Show'; $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.Location = New-Object System.Drawing.Point(222, 214); $ok.Size = New-Object System.Drawing.Size(86, 30)
    $no = New-Object System.Windows.Forms.Button
    $no.Text = 'Cancel'; $no.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $no.Location = New-Object System.Drawing.Point(314, 214); $no.Size = New-Object System.Drawing.Size(86, 30)
    $dlg.Controls.AddRange(@($chkCart, $chkNo, $ok, $no))
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $no
    $r = if ($Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
    $res = $null
    if ($r -eq [System.Windows.Forms.DialogResult]::OK) {
        $res = @{ Days = [int]$nDays.Value; MinDays = [int]$nMin.Value; MinDevices = [int]$nDev.Value; Carts = $chkCart.Checked; NoDevice = $chkNo.Checked }
    }
    $dlg.Dispose()
    return $res
}

function Get-SignInHistoryNote {
    # For the report's count line (short: it sits beside the buttons): how
    # far back the history goes.
    $start = Get-SignInHistoryStart
    if (-not $start) { return 'No sign-in history yet.' }
    return "History from $($start.ToString('yyyy-MM-dd'))."
}

# ---------------------------------------------------------------- the daily refresh
#
# Once the copy is AutoRefreshHours old (0: off), the station reads the
# Chromebook list again by itself: only while it is idle (Test-StationIdle)
# and Manage is closed, one page per tick, so a scan never waits more than a
# page. A refresh that can't finish within an hour starts again later.

$script:AutoRefreshJob = $null
$script:AutoRefreshNextCheck = (Get-Date).AddMinutes(2)
$script:AutoRefreshPause = 2000

function Test-AutoRefreshDue {
    $h = [double]$cfg.AutoRefreshHours
    if ($h -le 0) { return $false }
    if ([IO.File]::Exists($script:GoogleDevicesPath) -and ((Get-Date) - [IO.File]::GetLastWriteTime($script:GoogleDevicesPath)).TotalHours -lt $h) { return $false }
    if (-not (Read-GoogleSignIn)) { return $false }
    return [bool]@(Get-FleetOus).Count
}

function Invoke-AutoRefreshTick {
    # One step: start a refresh when due, or read its next page. Returns
    # 'idle', 'waiting', 'started', 'page', 'saved' or 'failed'.
    if ($script:ManageOn) { return 'waiting' }
    if (${function:Test-StationIdle} -and -not (Test-StationIdle)) { return 'waiting' }
    $j = $script:AutoRefreshJob
    if ($j -and ((Get-Date) - $j.Started).TotalMinutes -ge 60) { $script:AutoRefreshJob = $null; $j = $null }
    if (-not $j) {
        if ((Get-Date) -lt $script:AutoRefreshNextCheck) { return 'idle' }
        $script:AutoRefreshNextCheck = (Get-Date).AddMinutes(15)
        try { if (-not (Test-AutoRefreshDue)) { return 'idle' } ; $script:AutoRefreshJob = New-FleetRefresh }
        catch { $null = Write-ErrorLog $_ 'Daily Chromebook list refresh'; return 'failed' }
        return 'started'
    }
    try {
        if (-not (Step-FleetRefresh $j)) { return 'page' }
        $script:AutoRefreshJob = $null
        $r = Save-FleetRefresh $j
        if ($pnlStatus -and $pnlStatus.BackColor -eq $clrIdle -and ${function:Set-Status}) {
            Set-Status 'CHROMEBOOK LIST UPDATED' "Read $($r.Count) Chromebooks from Google for the reports (the daily refresh)." 'idle'
        }
        return 'saved'
    } catch {
        $script:AutoRefreshJob = $null
        $null = Write-ErrorLog $_ 'Daily Chromebook list refresh'
        return 'failed'
    }
}

$script:AutoRefreshTimer = New-Object System.Windows.Forms.Timer
$script:AutoRefreshTimer.Interval = $script:AutoRefreshPause
$script:AutoRefreshTimer.Add_Tick({
    $script:AutoRefreshTimer.Stop()
    try { $null = Invoke-AutoRefreshTick } catch { } finally { $script:AutoRefreshTimer.Start() }
})
