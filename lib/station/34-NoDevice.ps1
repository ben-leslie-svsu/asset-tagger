# Students without a device, students who left with one, and devices nobody
# uses (Manage > Reports).
#
# Students without a device: everyone on the student list (a roster import,
# or Sync students from Google, which reads the accounts under each school's
# top-level OU) with nothing handed out - less the ones marked as not
# needing one (data\no-device.csv: uses their own, family opted out...).
# The mark is the station's own, kept with the other records and backed up.

$script:NoDevicePath = Join-Path (Split-Path -Parent $script:IssuePath) 'no-device.csv'
$script:NoDeviceHeader = 'StudentID,Action,Reason,TimestampUtc,Operator'
$script:NoDeviceSuggestions = @('Uses their own device', 'Family opted out', 'Online or home school', 'Not attending yet', 'Shares a sibling''s device')

function Get-NoDeviceMarks {
    # Student ID -> @{ Reason; At; By }: the ones marked as not needing a
    # device. Add-only file; the last line for a student wins.
    $map = @{}
    if (-not [IO.File]::Exists($script:NoDevicePath)) { return $map }
    foreach ($r in @(Import-CsvFile $script:NoDevicePath)) {
        $id = "$($r.StudentID)".Trim()
        if (-not $id) { continue }
        if ("$($r.Action)" -eq 'Skip') { $map[$id] = @{ Reason = "$($r.Reason)"; At = "$($r.TimestampUtc)"; By = "$($r.Operator)" } }
        else { $map.Remove($id) }
    }
    return $map
}

function Set-NoDeviceMark {
    # -Reason: marks the students as not needing a device; -Clear: needs one
    # again. Returns how many changed.
    param([string[]]$StudentId, [string]$Reason = '', [switch]$Clear)
    if (-not $Clear -and -not "$Reason".Trim()) { throw 'Say why they don''t need a device.' }
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $marks = Get-NoDeviceMarks
    $lines = foreach ($id in @($StudentId | ForEach-Object { "$_".Trim() } | Where-Object { $_ } | Select-Object -Unique)) {
        if ($Clear -and -not $marks.ContainsKey($id)) { continue }
        if (-not $Clear -and $marks.ContainsKey($id) -and $marks[$id].Reason -eq "$Reason".Trim()) { continue }
        $act = if ($Clear) { 'Needs' } else { 'Skip' }
        (@($id, $act, "$Reason".Trim(), $now, $script:OperatorName) | ForEach-Object { ConvertTo-CsvField $_ }) -join ','
    }
    $lines = @($lines)
    if (-not $lines.Count) { return 0 }
    if (-not [IO.File]::Exists($script:NoDevicePath)) { Set-Content -LiteralPath $script:NoDevicePath -Value $script:NoDeviceHeader -Encoding UTF8 }
    Add-LogLines $script:NoDevicePath $lines
    return $lines.Count
}

function Read-NoDeviceReason {
    # Why the picked students don't need a device, or $null. (Tests replace this.)
    param([int]$Count = 1, $Owner = $null)
    $who = if ($Count -eq 1) { 'this student doesn''t' } else { "these $Count students don't" }
    return (Read-Reason -Owner $(if ($Owner) { $Owner } else { $form }) -Title "Doesn't need a device" -Button 'Save' `
        -Message "Why $who need a device? They come off Students without a device (Show skipped lists them again). Handing one out later still works." `
        -Suggestions $script:NoDeviceSuggestions -Prompt 'Reason (required) - pick one or type your own')
}

function Get-LastReturn([string]$StudentId) {
    # The student's last device back: @{ AssetId; At; Reason } or $null.
    if (-not ${function:Get-StudentDeviceHistory}) { return $null }
    $h = @(Get-StudentDeviceHistory $StudentId | Where-Object { $_.In })
    if (-not $h.Count) { return $null }
    $e = @($h | Sort-Object { $_.In } -Descending)[0]
    return @{ AssetId = $e.AssetId; At = $e.In; Reason = $e.Reason }
}

function Get-NoDeviceRows {
    <#
        Students without a device, one row each in the report's columns:
        Status 'Needs a device' (or 'Doesn't need one' with -Marked), OU their
        account's, Location their homeroom, User their ID, UpdatesTo their
        grade, Issue their name and the last device they had. Changes nothing.
    #>
    param([switch]$Marked)
    $marks = Get-NoDeviceMarks
    $have = @{}; foreach ($a in @($script:IssuedByAsset.Keys)) { $have[[string]$script:IssuedByAsset[$a].StudentId] = $true }
    $out = New-Object System.Collections.ArrayList
    foreach ($id in @($script:Roster.Keys)) {
        $id = [string]$id
        if ($have.ContainsKey($id)) { continue }
        $m = $marks[$id]
        if ($m -and -not $Marked) { continue }
        $i = Get-StudentInfo $id
        $last = Get-LastReturn $id
        $text = "$($script:Roster[$id])."
        $text += if ($last) { " Had $($last.AssetId) until $(Format-ReportDate $last.At)$(if ($last.Reason) { " ($($last.Reason))" })." } else { ' Never had a device here.' }
        if ($m) { $text += " Doesn't need one: $($m.Reason) ($(Format-ReportDate $m.At))." }
        [void]$out.Add(@{ AssetId = ''; Serial = ''; Status = $(if ($m) { "Doesn't need one" } else { 'Needs a device' }); Model = ''
                          OU = $(if ($i) { [string]$i.Ou } else { '' }); Location = $(if ($i) { [string]$i.Homeroom } else { '' })
                          User = $id; LastSync = ''; UpdatesTo = $(if ($i) { Format-GradeText $i.Grade } else { '' }); Issue = $text
                          Sort = ('{0}|{1}|{2}' -f $(if ($i) { Get-GradeSortKey $i.Grade } else { 'zz' }), $(if ($i) { $i.Homeroom } else { '' }), $script:Roster[$id]) })
    }
    return @($out | Sort-Object { $_.Sort })
}

function Get-LeaverRows {
    # Devices handed out to students no longer on the student list (left the
    # district, or a roster that's out of date). Changes nothing.
    param($Cache = $null)
    $google = @{}
    if ($Cache) { foreach ($d in @($Cache.Devices)) { if ($d.Serial) { $google[(ConvertTo-SerialKey $d.Serial)] = $d } } }
    $out = New-Object System.Collections.ArrayList
    foreach ($a in @($script:IssuedByAsset.Keys)) {
        $h = $script:IssuedByAsset[$a]
        $id = [string]$h.StudentId
        if ($script:Roster.ContainsKey($id)) { continue }
        $sn = [string]$script:AssignedById[$a]
        $g = $google[(ConvertTo-SerialKey $sn)]; if (-not $g) { $g = @{} }
        [void]$out.Add(@{ AssetId = [string]$a; Serial = $sn; Status = [string]$g.Status; Model = [string]$g.Model; OU = [string]$g.OU; Location = [string]$g.Location
                          User = $id; LastSync = [string]$g.LastSync; UpdatesTo = [string]$g.AutoUpdateThrough
                          Issue = "$(if ("$($h.Name)") { "$($h.Name) is" } else { 'The student is' }) not on the student list any more. Had it since $(Format-ReportDate $h.At). Collect it, or check the roster." })
    }
    return @($out | Sort-Object { $_.AssetId })
}

function Get-NotUsedRows {
    <#
        Devices handed out that haven't been used in -Days days: a Chromebook
        that hasn't synced with Google (the saved copy), an iPad or Mac Jamf
        hasn't heard from (its saved copy). With the sign-in history, says
        where the student signs in instead. Changes nothing.
    #>
    param($Cache = $null, [int]$Days = 14, [datetime]$Now = [DateTime]::UtcNow)
    if ($Days -le 0) { $Days = 14 }
    $cut = $Now.AddDays(-$Days)
    $google = @{}
    if ($Cache) { foreach ($d in @($Cache.Devices)) { if ($d.Serial) { $google[(ConvertTo-SerialKey $d.Serial)] = $d } } }
    $jamf = @{}
    $jc = if (${function:Read-JamfDeviceCopy}) { Read-JamfDeviceCopy } else { $null }
    if ($jc) { foreach ($d in @($jc.Devices)) { if ("$($d.Serial)") { $jamf[(ConvertTo-SerialKey "$($d.Serial)")] = $d } } }
    # Where each student signed in lately (32-SignIns.ps1), for the note.
    $elsewhere = @{}
    if (${function:Read-SignInHistory} -and ${function:Get-StudentMailGuess}) {
        $byMail = @{}
        foreach ($a in @($script:IssuedByAsset.Keys)) { $id = [string]$script:IssuedByAsset[$a].StudentId; $m = Get-StudentMailGuess $id; if ($m) { $byMail[$m.ToLowerInvariant()] = $id } }
        $from = ConvertTo-SignInDay $Now.ToLocalTime().AddDays(-$Days)
        foreach ($e in @((Read-SignInHistory).Values)) {
            $id = $byMail[$e.Email]; if (-not $id) { continue }
            if (@($e.Days | Where-Object { $_ -gt $from }).Count) { if (-not $elsewhere.ContainsKey($id)) { $elsewhere[$id] = @{} }; $elsewhere[$id][(ConvertTo-SerialKey $e.Serial)] = $e.Serial }
        }
    }
    $parse = {
        param([string]$s)
        $x = [datetime]::MinValue
        if ([datetime]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$x)) { return $x }
        return $null
    }
    $assetBySerial = @{}; foreach ($a in @($script:AssignedById.Keys)) { $assetBySerial[(ConvertTo-SerialKey $script:AssignedById[$a])] = [string]$a }
    $out = New-Object System.Collections.ArrayList
    foreach ($a in @($script:IssuedByAsset.Keys)) {
        $h = $script:IssuedByAsset[$a]
        $sn = [string]$script:AssignedById[$a]; $k = ConvertTo-SerialKey $sn
        $g = $google[$k]; $j = $jamf[$k]
        if ($g) { $seen = & $parse "$($g.LastSync)"; $src = 'Google'; $st = [string]$g.Status }
        elseif ($j) { $seen = & $parse "$($j.LastSeen)"; $src = 'Jamf'; $st = if ("$($j.Kind)" -eq 'Computer') { 'Mac' } else { 'iPad' } }
        else { continue }
        if ($g -and $st -ne 'ACTIVE') { continue }
        if ($seen -and $seen -ge $cut) { continue }
        # Handed out within the window: not long enough to say.
        $out0 = & $parse "$($h.At)"
        if ($out0 -and $out0 -ge $cut) { continue }
        $id = [string]$h.StudentId
        $text = if ($seen) { "Not used for $([int]($Now - $seen).TotalDays) days ($src last heard from it $($seen.ToLocalTime().ToString('yyyy-MM-dd')))." } else { "$src has never heard from it." }
        $other = @(); if ($elsewhere.ContainsKey($id)) { $other = @($elsewhere[$id].Keys | Where-Object { $_ -ne $k } | ForEach-Object { if ($assetBySerial[$_]) { $assetBySerial[$_] } else { $elsewhere[$id][$_] } }) }
        if ($other.Count) { $text += " The student signs in on $($other -join ', ') instead." }
        [void]$out.Add(@{ AssetId = [string]$a; Serial = $sn; Status = $st; Model = $(if ($g) { [string]$g.Model } elseif ($j) { [string]$j.Model } else { '' })
                          OU = $(if ($g) { [string]$g.OU } else { '' }); Location = $(if ($g) { [string]$g.Location } elseif ($j) { [string]$j.Building } else { '' })
                          User = $id; LastSync = $(if ($g) { [string]$g.LastSync } elseif ($j) { [string]$j.LastSeen } else { '' }); UpdatesTo = $(if ($g) { [string]$g.AutoUpdateThrough } else { '' })
                          Issue = $text; Seen = $(if ($seen) { $seen.ToString('o') } else { '' }) })
    }
    return @($out | Sort-Object { $_.Seen }, { $_.AssetId })
}

# ---- Manage > Reports > In use, not handed out

function Get-InUseNotOutRows {
    <#
        Active Chromebooks used in the last -Days days - synced with Google,
        or signed in to (the sign-in history) - that have no student at the
        station: spares, devices never handed out, ones marked broken or in
        repair, and ones not tagged here at all. Devices in a cart are left
        out (a cart is where the station has them). The saved copy only;
        changes nothing. Filter by school or OU on the Reports tab.
    #>
    param($Cache = $null, [int]$Days = 7, [datetime]$Now = [DateTime]::UtcNow)
    if (-not $Cache) { throw 'No copy of the Chromebook list yet: press Refresh from Google.' }
    if ($Days -le 0) { $Days = 7 }
    $cut = $Now.AddDays(-$Days)
    $parse = {
        param([string]$s)
        $x = [datetime]::MinValue
        if ([datetime]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$x)) { return $x }
        return $null
    }
    # The newest sign-in on each serial (32-SignIns.ps1), and who it was.
    $signed = @{}
    if (${function:Read-SignInHistory} -and ${function:ConvertFrom-SignInDay}) {
        foreach ($e in @((Read-SignInHistory).Values)) {
            if (-not @($e.Days).Count) { continue }
            $dmax = [int](@($e.Days) | Measure-Object -Maximum).Maximum
            $k = ConvertTo-SerialKey $e.Serial
            if (-not $signed.ContainsKey($k) -or $signed[$k].Day -lt $dmax) { $signed[$k] = @{ Day = $dmax; Email = [string]$e.Email } }
        }
    }
    $assetBySerial = @{}; foreach ($a in @($script:AssignedById.Keys)) { $assetBySerial[(ConvertTo-SerialKey $script:AssignedById[$a])] = [string]$a }
    $out = New-Object System.Collections.ArrayList
    foreach ($d in @($Cache.Devices)) {
        if ("$($d.Status)" -ne 'ACTIVE' -or -not "$($d.Serial)") { continue }
        $k = ConvertTo-SerialKey $d.Serial
        $a = $assetBySerial[$k]
        if ($a -and $script:IssuedByAsset.ContainsKey($a)) { continue }
        if ($a -and $script:CartByAsset -and $script:CartByAsset.ContainsKey($a)) { continue }
        $sync = & $parse "$($d.LastSync)"
        $sig = if ($signed.ContainsKey($k)) { (ConvertFrom-SignInDay $signed[$k].Day).ToUniversalTime() } else { $null }
        $used = $sync; $how = 'synced'
        if ($sig -and (-not $used -or $sig -gt $used)) { $used = $sig; $how = 'signed in to' }
        if (-not $used -or $used -lt $cut) { continue }
        $here = if (-not $a) { 'Not tagged at this station.' }
                else {
                    $c = Get-DeviceCondition $a
                    if ($c) { "$a is $((Get-ConditionLabel $c.Status).ToLowerInvariant()) at the station." }
                    elseif (Test-SpareDevice $a) { "$a is a spare at the station." }
                    else { "$a is tagged but has never been handed out." }
                }
        $who = if ("$($d.LastUser)") { [string]$d.LastUser } elseif ($signed.ContainsKey($k)) { $signed[$k].Email } else { '' }
        $ago = [int][Math]::Floor(($Now - $used).TotalDays)
        $text = "$here Last $how $(if ($ago -le 0) { 'today' } elseif ($ago -eq 1) { 'yesterday' } else { "$ago days ago" })."
        [void]$out.Add(@{ AssetId = [string]$a; Serial = [string]$d.Serial; Status = [string]$d.Status; Model = [string]$d.Model; OU = [string]$d.OU
                          Location = [string]$d.Location; User = $who; LastSync = $used.ToString('yyyy-MM-ddTHH:mm:ssZ'); UpdatesTo = [string]$d.AutoUpdateThrough
                          Issue = $text; Seen = $used.ToString('o') })
    }
    return @($out | Sort-Object { $_.Seen } -Descending)
}
