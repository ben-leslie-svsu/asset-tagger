# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Repeat repairs: devices sent for repair or checked in damaged again and
# again this school year, and students who keep bringing devices back
# damaged. Flagged on the HANDED OUT banner (and when a device is sent for
# repair) once a device or a student reaches RepeatRepairCount (3), and listed
# in Manage > Reports > Repeat repairs. Not run on its own.
#
# Counted from the station's own records, nothing new is written:
#   - repairs.csv: each repair opened counts for the device (and its student);
#   - return-reasons.csv: a check-in whose reason sounds like damage
#     (MaintenanceReasonWords, or 'Sent for repair: ...') counts for the
#     device and the student it came back from.
# A damage check-in and a repair of the same device on the same day are one
# event, so checking a device in as "Cracked screen" and sending it for repair
# isn't counted twice. The school year starts on the 1st of
# SchoolYearStartMonth (7: July).

$script:RepeatCache = $null

function Get-SchoolYearStart([datetime]$Now = [DateTime]::Now) {
    # The local date the current school year started.
    $m = [int]$cfg.SchoolYearStartMonth
    if ($m -lt 1 -or $m -gt 12) { $m = 7 }
    $y = if ($Now.Month -ge $m) { $Now.Year } else { $Now.Year - 1 }
    return [datetime]::new($y, $m, 1)
}

function Get-RepeatStamp {
    # Changes when either file does, so the counts are worked out again.
    $p = foreach ($f in @($script:RepairsPath, $script:ReturnReasonsPath)) {
        if ($f -and [IO.File]::Exists($f)) { $i = [IO.FileInfo]::new($f); "$($i.Length)/$($i.LastWriteTimeUtc.Ticks)" } else { '-' }
    }
    return ($p -join '|')
}

function Get-RepeatRepairs {
    <#
        This school year's repairs and damage check-ins:
        @{ Since; Devices = asset -> list; Students = ID -> list }, each list
        of @{ Day ('yyyy-MM-dd', local); AssetId; StudentId; What }, one per
        device and day. -Now: for tests.
    #>
    param([datetime]$Now = [DateTime]::Now)
    $since = Get-SchoolYearStart $Now
    $stamp = "$(Get-RepeatStamp)|$($since.ToString('yyyy-MM-dd'))|$(@($cfg.MaintenanceReasonWords) -join ',')"
    if ($script:RepeatCache -and $script:RepeatCache.Stamp -eq $stamp) { return $script:RepeatCache }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $local = {
        param([string]$s)
        $x = [datetime]::MinValue
        if ([datetime]::TryParse($s, $inv, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$x)) { return $x.ToLocalTime() }
        return $null
    }
    # One event per device and day: asset|day -> event.
    $ev = [ordered]@{}
    $add = {
        param([string]$a, [string]$sid, $when, [string]$what)
        if (-not $a -or -not $when -or $when -lt $since) { return }
        $day = $when.ToString('yyyy-MM-dd')
        $k = "$a|$day"
        if ($ev.Contains($k)) {
            $e = $ev[$k]
            if (-not $e.StudentId -and $sid) { $e.StudentId = $sid }
            if ($what -and $e.What -notlike "*$what*") { $e.What = "$($e.What); $what" }
            return
        }
        $ev[$k] = @{ Day = $day; AssetId = $a; StudentId = $sid; What = $what }
    }
    if ($script:ReturnReasonsPath -and [IO.File]::Exists($script:ReturnReasonsPath)) {
        # The last line for each check-in wins, as in Get-ReturnReasons.
        $last = [ordered]@{}
        foreach ($r in @(Import-CsvFile $script:ReturnReasonsPath)) { $last["$($r.AssetID)|$($r.EntryUtc)"] = $r }
        foreach ($r in @($last.Values)) {
            $why = "$($r.Reason)".Trim()
            if (-not $why) { continue }
            if (-not ($why -like 'Sent for repair*' -or (Test-MaintenanceReason $why))) { continue }
            & $add "$($r.AssetID)".Trim() "$($r.StudentID)".Trim() (& $local "$($r.EntryUtc)") "checked in: $why"
        }
    }
    if (${function:Get-Repairs}) {
        foreach ($p in @(Get-Repairs -All)) { & $add "$($p.AssetId)" "$($p.StudentId)" (& $local "$($p.Opened)") "repair: $($p.Problem)" }
    }
    $dev = @{}; $stu = @{}
    foreach ($e in @($ev.Values | Sort-Object { $_.Day })) {
        if (-not $dev.ContainsKey($e.AssetId)) { $dev[$e.AssetId] = New-Object System.Collections.ArrayList }
        [void]$dev[$e.AssetId].Add($e)
        if ($e.StudentId) {
            if (-not $stu.ContainsKey($e.StudentId)) { $stu[$e.StudentId] = New-Object System.Collections.ArrayList }
            [void]$stu[$e.StudentId].Add($e)
        }
    }
    $script:RepeatCache = @{ Stamp = $stamp; Since = $since; Devices = $dev; Students = $stu }
    return $script:RepeatCache
}

function Get-RepeatRepairLimit {
    $n = [int]$cfg.RepeatRepairCount
    if ($n -lt 2) { $n = 3 }
    return $n
}

function Get-RepeatRepairText {
    # The banner note for a device and/or a student at the limit, or ''.
    param([string]$AssetId = '', [string]$StudentId = '')
    $rr = Get-RepeatRepairs
    $n = Get-RepeatRepairLimit
    $out = @()
    if ($AssetId -and $rr.Devices.ContainsKey($AssetId) -and $rr.Devices[$AssetId].Count -ge $n) {
        $out += "REPEAT REPAIRS: $AssetId has been in for repair or damage $($rr.Devices[$AssetId].Count) times this school year."
    }
    if ($StudentId -and $rr.Students.ContainsKey($StudentId) -and $rr.Students[$StudentId].Count -ge $n) {
        $out += "This student has brought devices back damaged or for repair $($rr.Students[$StudentId].Count) times this school year."
    }
    return ($out -join ' ')
}

function Get-RepeatRepairRows {
    <#
        Manage > Reports > Repeat repairs: a row per device, then a row per
        student, at -Count or more this school year. Device rows: User is who
        has it now. Student rows: no asset; User is the student. Issue lists
        each event. Changes nothing.
    #>
    param($Cache = $null, [int]$Count = 0, [datetime]$Now = [DateTime]::Now)
    if ($Count -lt 2) { $Count = Get-RepeatRepairLimit }
    $rr = Get-RepeatRepairs -Now $Now
    $google = @{}
    if ($Cache) { foreach ($d in @($Cache.Devices)) { if ($d.Serial) { $google[(ConvertTo-SerialKey $d.Serial)] = $d } } }
    $list = { param($items, [bool]$withAsset) (@($items | ForEach-Object { "$($_.Day) $(if ($withAsset) { "$($_.AssetId) " })$($_.What)" }) -join ' | ') }
    $out = New-Object System.Collections.ArrayList
    foreach ($a in @($rr.Devices.Keys | Sort-Object)) {
        $items = @($rr.Devices[$a]); if ($items.Count -lt $Count) { continue }
        $sn = [string]$script:AssignedById[$a]
        $g = $google[(ConvertTo-SerialKey $sn)]; if (-not $g) { $g = @{} }
        $who = if ($script:IssuedByAsset.ContainsKey($a)) { [string]$script:IssuedByAsset[$a].StudentId } else { '' }
        [void]$out.Add(@{ AssetId = [string]$a; Serial = $sn; Status = "Device: $($items.Count) times"; Model = [string]$g.Model; OU = [string]$g.OU; Location = [string]$g.Location
                          User = $who; LastSync = $items[-1].Day; UpdatesTo = [string]$g.AutoUpdateThrough; Issue = (& $list $items $false); Sort = ('0|{0:D4}|{1}' -f (9999 - $items.Count), $a) })
    }
    foreach ($id in @($rr.Students.Keys | Sort-Object)) {
        $items = @($rr.Students[$id]); if ($items.Count -lt $Count) { continue }
        $i = Get-StudentInfo $id
        $name = if ($script:Roster.ContainsKey($id)) { "$($script:Roster[$id])" } else { 'Not on the student list' }
        $devs = @($items | ForEach-Object { $_.AssetId } | Select-Object -Unique)
        [void]$out.Add(@{ AssetId = ''; Serial = ''; Status = "Student: $($items.Count) times"; Model = ''; OU = $(if ($i) { [string]$i.Ou } else { '' }); Location = $(if ($i) { [string]$i.Homeroom } else { '' })
                          User = $id; LastSync = $items[-1].Day; UpdatesTo = $(if ($i) { Format-GradeText $i.Grade } else { '' })
                          Issue = "$name. Devices: $($devs -join ', '). $(& $list $items $true)"; Sort = ('1|{0:D4}|{1}' -f (9999 - $items.Count), $id) })
    }
    return @($out | Sort-Object { $_.Sort })
}
