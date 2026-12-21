# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Loaners: a pool of devices lent for the day (or a few days) to a student
# who keeps their own assigned device. Not run on its own.
#
#   loaner-pool.csv  AssetID,Serial,Action (Added / Removed),School,TimestampUtc,Operator,Notes
#   loans.csv        LoanId,Event (Out / Back),AssetID,Serial,StudentID,StudentName,DueUtc,TimestampUtc,Operator,Notes
#
# A loan is not a hand-out: no Issued row, so the student keeps their own
# device and the one-device rule doesn't stop it. A loaner never gets a user
# in Google or Jamf, even while lent (the update plans clear it), and with
# LoanerOu set Google files it in that OU. Repair swaps are not loans: they
# stay hand-outs (31-Repairs.ps1).

$script:LoanerPoolPath = Join-Path (Split-Path -Parent $script:AssignPath) 'loaner-pool.csv'
$script:LoansPath = Join-Path (Split-Path -Parent $script:AssignPath) 'loans.csv'
$script:LoanerPool = @{}
$script:LoanByAsset = @{}

function Initialize-Loaners {
    $script:LoanerPool = @{}
    $script:LoanByAsset = @{}
    if ($script:LoanerPoolPath -and (Test-Path -LiteralPath $script:LoanerPoolPath)) {
        foreach ($r in @(Import-CsvFile $script:LoanerPoolPath)) {
            $a = "$($r.AssetID)".Trim()
            if (-not $a) { continue }
            if ("$($r.Action)" -eq 'Added') { $script:LoanerPool[$a] = @{ Serial = "$($r.Serial)"; School = "$($r.School)"; At = "$($r.TimestampUtc)"; Note = "$($r.Notes)" } }
            elseif ("$($r.Action)" -eq 'Removed') { $script:LoanerPool.Remove($a) | Out-Null }
        }
    }
    if ($script:LoansPath -and (Test-Path -LiteralPath $script:LoansPath)) {
        foreach ($r in @(Import-CsvFile $script:LoansPath)) {
            $a = "$($r.AssetID)".Trim()
            if (-not $a) { continue }
            if ("$($r.Event)" -eq 'Out') {
                $script:LoanByAsset[$a] = @{ LoanId = "$($r.LoanId)"; AssetId = $a; Serial = "$($r.Serial)"; StudentId = "$($r.StudentID)"; Name = "$($r.StudentName)"; DueUtc = "$($r.DueUtc)"; At = "$($r.TimestampUtc)"; Note = "$($r.Notes)"; By = "$($r.Operator)"; DueBy = '' }
            } elseif ("$($r.Event)" -eq 'Back') { $script:LoanByAsset.Remove($a) | Out-Null }
            elseif ("$($r.Event)" -eq 'Due' -and $script:LoanByAsset.ContainsKey($a) -and $script:LoanByAsset[$a].LoanId -eq "$($r.LoanId)") { $script:LoanByAsset[$a].DueUtc = "$($r.DueUtc)"; $script:LoanByAsset[$a].DueBy = "$($r.Operator)" }
        }
    }
}

function Get-LoanerNowText { return [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture) }

function ConvertFrom-LoanerUtc([string]$Utc) {
    # '2026-12-16T20:30:00Z' -> a local DateTime, or $null.
    $d = [DateTime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ([DateTime]::TryParse("$Utc", [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$d)) { return $d.ToLocalTime() }
    return $null
}

# A one-time loan's note starts with this (Invoke-Lend -OneTime).
$script:OneTimeLoanTag = 'One-time loaner:'

function Test-OneTimeLoan($Loan) { return [bool]($Loan -and "$($Loan.Note)".StartsWith($script:OneTimeLoanTag)) }

function Test-OneTimeLoaner([string]$AssetId) {
    # Why this device can't be lent once ('' when it can): a spare nobody has,
    # in service, not in a cart, not on loan - and in the office, one of the
    # office school's Chromebooks.
    $a = "$AssetId".Trim()
    if (-not $script:AssignedById.ContainsKey($a)) { return "$a is not on a tagged device." }
    if ($script:IssuedByAsset.ContainsKey($a)) { $h = $script:IssuedByAsset[$a]; return "$a is $($h.Name)'s device ($($h.StudentId)). Only a spare can be lent." }
    if ($script:CartByAsset -and $script:CartByAsset.ContainsKey($a)) { return "$a is in a cart. Only a spare can be lent." }
    $l = Get-DeviceLoan $a
    if ($l) { return "$a is already on loan to $($l.Name) ($($l.StudentId))." }
    $c = Get-DeviceCondition $a
    if ($c) { return "$a is $((Format-DeviceCondition $c)): it can't be lent." }
    if (${function:Test-OfficeMode} -and (Test-OfficeMode) -and ${function:Get-GoogleCopyBySerial} -and -not (Get-GoogleCopyBySerial ([string]$script:AssignedById[$a]))) { return "$a is not one of this school's Chromebooks." }
    return ''
}

function Test-LoanerDevice([string]$AssetId) {
    # In the loaner pool - tied to the serial, so a reused asset ID doesn't carry it.
    $a = "$AssetId".Trim()
    if (-not $a -or -not $script:LoanerPool -or -not $script:LoanerPool.ContainsKey($a)) { return $false }
    $sn = if ($script:AssignedById.ContainsKey($a)) { [string]$script:AssignedById[$a] } else { '' }
    $p = $script:LoanerPool[$a]
    return (-not ($p.Serial -and $sn -and $p.Serial -ne $sn))
}

function Get-DeviceLoan([string]$AssetId) {
    # The open loan on this loaner, or $null.
    $a = "$AssetId".Trim()
    if (-not $a -or -not $script:LoanByAsset -or -not $script:LoanByAsset.ContainsKey($a)) { return $null }
    return $script:LoanByAsset[$a]
}

function Get-StudentLoans([string]$StudentId) {
    return @($script:LoanByAsset.Values | Where-Object { $_.StudentId -eq "$StudentId" } | Sort-Object { $_.At })
}

function Get-LoanerDueTime {
    # LoanerDueTime as @(hour, minute); 15:30 when it isn't a time.
    $t = if ($cfg.Contains('LoanerDueTime')) { "$($cfg.LoanerDueTime)".Trim() } else { '15:30' }
    if ($t -match '^(\d{1,2}):(\d{2})$' -and [int]$Matches[1] -lt 24 -and [int]$Matches[2] -lt 60) { return @([int]$Matches[1], [int]$Matches[2]) }
    return @(15, 30)
}

function Get-LoanerDefaultDue {
    # When a day loan made now is due: today at LoanerDueTime, or - once that
    # has passed - the next weekday at that time. Local time.
    param([DateTime]$Now = (Get-Date))
    $hm = Get-LoanerDueTime
    $d = $Now.Date.AddHours($hm[0]).AddMinutes($hm[1])
    if ($d -le $Now) {
        $d = $d.AddDays(1)
        while ($d.DayOfWeek -in 'Saturday', 'Sunday') { $d = $d.AddDays(1) }
    }
    return $d
}

function Test-LoanOverdue($Loan, [DateTime]$Now = (Get-Date)) {
    if (-not $Loan) { return $false }
    $due = ConvertFrom-LoanerUtc $Loan.DueUtc
    return ($null -ne $due -and $due -lt $Now)
}

function Format-LoanDue($Loan, [DateTime]$Now = (Get-Date)) {
    # 'due today 3:30 PM', 'due Thu 12/17 3:30 PM', 'OVERDUE since today 3:30 PM'.
    $due = ConvertFrom-LoanerUtc $Loan.DueUtc
    if ($null -eq $due) { return 'no due date' }
    $day = if ($due.Date -eq $Now.Date) { 'today' } elseif ($due.Date -eq $Now.Date.AddDays(1)) { 'tomorrow' } elseif ($due.Date -eq $Now.Date.AddDays(-1)) { 'yesterday' } else { $due.ToString('ddd M/d') }
    $t = "$day $($due.ToString('h:mm tt'))"
    if ($due -lt $Now) { return "OVERDUE since $t" }
    return "due $t"
}

function Get-LoanerSchool([string]$AssetId) {
    $s = if (${function:Get-DeviceSchool}) { Get-DeviceSchool $AssetId } else { '' }
    if (-not $s -and $script:LoanerPool.ContainsKey("$AssetId")) { $s = "$($script:LoanerPool["$AssetId"].School)" }
    return "$s".Trim()
}

function Update-LoanerViews([string]$AssetId) {
    if ($AssetId -and ${function:Update-RowContent}) { try { Update-RowContent $AssetId } catch { } }
    if (${function:Update-FreePointer}) { try { Update-FreePointer } catch { } }
    if (${function:Update-Counters}) { try { Update-Counters } catch { } }
}

function Send-LoanerGoogle([string]$AssetId) {
    # Google (or Jamf) is told the way a check-in tells it: the user cleared
    # and, with LoanerOu set, the loaner OU. Returns text for the banner.
    if ($script:UiTest -and -not $script:LoanerGoogleInTest) { return '' }
    if (-not ${function:Invoke-GoogleAfterScan}) { return '' }
    try { return "$((Invoke-GoogleAfterScan -CheckedIn @($AssetId)).Text)" } catch { return " Google not told: $($_.Exception.Message)" }
}

function Add-LoanerToPool {
    # Makes a device a loaner. Only a device nobody has, in service, not in a cart.
    param([string]$AssetId, [string]$Note = '', [switch]$NoGoogle)
    $a = "$AssetId".Trim()
    if (${function:Test-OfficeMode} -and (Test-OfficeMode)) { throw "Only IT's station adds loaners to the pool; the front office gets them through the shared Sheet." }
    if (-not $script:AssignedById.ContainsKey($a)) { throw "$a is not on a tagged device." }
    if (Test-LoanerDevice $a) { throw "$a is already a loaner." }
    if ($script:IssuedByAsset.ContainsKey($a)) { $h = $script:IssuedByAsset[$a]; throw "$a is with $($h.Name) ($($h.StudentId)). Check it in first." }
    if ($script:CartByAsset -and $script:CartByAsset.ContainsKey($a)) { throw "$a is in a cart. Take it out of the cart first." }
    $c = Get-DeviceCondition $a
    if ($c) { throw "$a is $((Format-DeviceCondition $c)). Put it back in service first." }
    $sn = [string]$script:AssignedById[$a]
    $school = Get-LoanerSchool $a
    if (-not (Test-Path -LiteralPath $script:LoanerPoolPath)) { Set-Content -LiteralPath $script:LoanerPoolPath -Value 'AssetID,Serial,Action,School,TimestampUtc,Operator,Notes' -Encoding UTF8 }
    $now = Get-LoanerNowText
    Add-LogLines $script:LoanerPoolPath @(((@($a, $sn, 'Added', $school, $now, $script:OperatorName, "$Note".Trim()) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    $script:LoanerPool[$a] = @{ Serial = $sn; School = $school; At = $now; Note = "$Note".Trim() }
    Update-LoanerViews $a
    $g = if ($NoGoogle) { '' } else { Send-LoanerGoogle $a }
    if (${function:Request-SolarWindsSync}) { $g += (Request-SolarWindsSync @($a)) }
    $ou = if ("$($cfg.LoanerOu)".Trim()) { " Google files it in $("$($cfg.LoanerOu)".Trim()) with no user." } else { ' It never gets a user in Google or Jamf.' }
    return @{ Main = "LOANER $a"; Sub = "$a (serial $sn) is in the loaner pool$(if ($school) { " for $school" }).$ou$g"; Kind = 'ok' }
}

function Remove-LoanerFromPool {
    # Takes a device out of the pool: it becomes a spare.
    param([string]$AssetId, [string]$Note = '', [switch]$NoGoogle)
    $a = "$AssetId".Trim()
    if (${function:Test-OfficeMode} -and (Test-OfficeMode)) { throw "Only IT's station takes loaners out of the pool." }
    if (-not (Test-LoanerDevice $a)) { throw "$a is not a loaner." }
    $l = Get-DeviceLoan $a
    if ($l) { throw "$a is on loan to $($l.Name) ($($l.StudentId)). Check the loaner in first." }
    $sn = [string]$script:AssignedById[$a]
    $now = Get-LoanerNowText
    Add-LogLines $script:LoanerPoolPath @(((@($a, $sn, 'Removed', (Get-LoanerSchool $a), $now, $script:OperatorName, "$Note".Trim()) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    $script:LoanerPool.Remove($a) | Out-Null
    if ($null -ne $script:ReturnedAssets) { $script:ReturnedAssets[$a] = $true }
    Update-LoanerViews $a
    $g = if ($NoGoogle) { '' } else { Send-LoanerGoogle $a }
    if (${function:Request-SolarWindsSync}) { $g += (Request-SolarWindsSync @($a)) }
    return @{ Main = "NOT A LOANER $a"; Sub = "$a (serial $sn) is out of the loaner pool and is a spare now.$g"; Kind = 'ok' }
}

function Invoke-Lend {
    # Lends a loaner to a student until -Due (local). No -Due: open-ended (no due date).
    # -OneTime (front office): lend a device that isn't in the pool, this once,
    # with a reason (-Why). The pool doesn't change; the loan is marked one-time.
    param([string]$AssetId, [string]$StudentId, $Due = $null, [string]$Note = '', [switch]$OneTime, [string]$Why = '')
    $a = "$AssetId".Trim()
    if ($OneTime -and -not (Test-LoanerDevice $a)) {
        $why = "$Why".Trim()
        if (-not $why) { throw 'Type why this device is lent once (it is not in the loaner pool).' }
        $ok = Test-OneTimeLoaner $a
        if ($ok) { throw $ok }
        $Note = (@("$($script:OneTimeLoanTag) $why", "$Note".Trim()) | Where-Object { $_ }) -join '; '
    }
    elseif (-not (Test-LoanerDevice $a)) { throw "$a is not a loaner. Make it one first (Manage > Device > Status..., or the Loaners window)." }
    $l = Get-DeviceLoan $a
    if ($l) { throw "$a is already on loan to $($l.Name) ($($l.StudentId)), $(Format-LoanDue $l). Check it in first." }
    $c = Get-DeviceCondition $a
    if ($c) { throw "$a is $((Format-DeviceCondition $c)): it can't be lent." }
    $s = Find-Student $StudentId
    if (-not $s) { throw "'$StudentId' is not a student in the roster." }
    $has = @(Get-StudentLoans $s.Id)
    if ($has.Count) { throw "$(Format-Student $s) already has loaner $($has[0].AssetId), $(Format-LoanDue $has[0]). Check it in first." }
    $dueUtc = ''
    if ($null -ne $Due) {
        $d = [DateTime]$Due
        if ($d -le (Get-Date)) { throw "The due time ($($d.ToString('yyyy-MM-dd h:mm tt'))) has already passed." }
        $dueUtc = $d.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    $sn = [string]$script:AssignedById[$a]
    $now = Get-LoanerNowText
    $id = "$([DateTime]::UtcNow.ToString('yyyyMMddHHmmss'))-$a"
    if (-not (Test-Path -LiteralPath $script:LoansPath)) { Set-Content -LiteralPath $script:LoansPath -Value 'LoanId,Event,AssetID,Serial,StudentID,StudentName,DueUtc,TimestampUtc,Operator,Notes' -Encoding UTF8 }
    Add-LogLines $script:LoansPath @(((@($id, 'Out', $a, $sn, $s.Id, $s.Name, $dueUtc, $now, $script:OperatorName, "$Note".Trim()) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    $loan = @{ LoanId = $id; AssetId = $a; Serial = $sn; StudentId = $s.Id; Name = $s.Name; DueUtc = $dueUtc; At = $now; Note = "$Note".Trim(); By = $script:OperatorName; DueBy = '' }
    $once = if (Test-OneTimeLoan $loan) { ' One-time loaner (not in the pool).' } else { '' }
    $script:LoanByAsset[$a] = $loan
    Update-LoanerViews $a
    $own = @(Get-StudentDevices $s.Id)
    $keeps = if ($own.Count) { " They keep their own $($own -join ', ')." } else { '' }
    if (${function:Request-SolarWindsSync}) { $keeps += (Request-SolarWindsSync @($a)) }
    return @{ Main = "LOANED $a"; Sub = "$a (serial $sn) is lent to $(Format-Student $s), $(Format-LoanDue $loan).$once$keeps"; Kind = 'ok'; Loan = $loan }
}

function Set-LoanDue {
    # A loan becomes due at -Due (local; default now): a 'Due' row in loans.csv.
    param([string]$AssetId, $Due = $null, [string]$Note = '')
    $a = "$AssetId".Trim()
    $l = Get-DeviceLoan $a
    if (-not $l) { throw "$a is not on loan." }
    $d = if ($null -ne $Due) { [DateTime]$Due } else { Get-Date }
    $dueUtc = $d.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    Add-LogLines $script:LoansPath @(((@($l.LoanId, 'Due', $a, $l.Serial, $l.StudentId, $l.Name, $dueUtc, (Get-LoanerNowText), $script:OperatorName, "$Note".Trim()) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    $l.DueUtc = $dueUtc; $l.DueBy = $script:OperatorName
    Update-LoanerViews $a
    return $l
}

function Invoke-LoanReturn {
    # A loaner comes back: the loan is closed and it is in the pool again.
    param([string]$AssetId, [string]$Note = '')
    $a = "$AssetId".Trim()
    $l = Get-DeviceLoan $a
    if (-not $l) { throw "$a is not on loan." }
    $late = Test-LoanOverdue $l
    $lateText = if ($late) { " It was $((Format-LoanDue $l) -replace '^OVERDUE', 'overdue')." } else { '' }
    $sn = [string]$script:AssignedById[$a]
    $n = "$Note".Trim()
    if ($late -and -not $n) { $n = 'late' }
    Add-LogLines $script:LoansPath @(((@($l.LoanId, 'Back', $a, $sn, $l.StudentId, $l.Name, $l.DueUtc, (Get-LoanerNowText), $script:OperatorName, $n) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    $script:LoanByAsset.Remove($a) | Out-Null
    Update-LoanerViews $a
    if (${function:Request-SolarWindsSync}) { $lateText += (Request-SolarWindsSync @($a)) }
    $where = if (Test-LoanerDevice $a) { 'and in the loaner pool again' } else { '(it was a one-time loaner, not in the pool)' }
    return @{ Main = "LOANER BACK $a"; Sub = "$a (serial $sn) is back from $($l.Name) ($($l.StudentId)) $where.$lateText"; Kind = $(if ($late) { 'warn' } else { 'ok' }); Late = $late }
}

function Get-LoanerRows {
    # One row per loaner: @{ AssetId; Serial; School; State; StudentId; Name; Out; Due; Overdue; Loan }.
    $now = Get-Date
    $once = @(@($script:LoanByAsset.Keys) | Where-Object { -not (Test-LoanerDevice $_) })
    $out = @(foreach ($a in (@($script:LoanerPool.Keys) + $once)) {
        if (-not (Test-LoanerDevice $a) -and $a -notin $once) { continue }
        $l = Get-DeviceLoan $a
        $c = Get-DeviceCondition $a
        $over = Test-LoanOverdue $l $now
        $state = if ($l -and $over) { 'Overdue' } elseif ($l) { 'On loan' } elseif ($c) { Get-ConditionLabel $c.Status } else { 'In' }
        @{ AssetId = $a; Serial = [string]$script:AssignedById[$a]; School = (Get-LoanerSchool $a); State = $state
           StudentId = $(if ($l) { $l.StudentId } else { '' }); Name = $(if ($l) { $l.Name } else { '' })
           Out = $(if ($l) { Format-LocalTime $l.At } else { '' }); Due = $(if ($l) { Format-LoanDue $l $now } else { '' }); Overdue = $over; Loan = $l
           OneTime = [bool]($l -and (Test-OneTimeLoan $l)) }
    })
    $rank = @{ Overdue = 0; 'On loan' = 1; In = 2 }
    return @($out | Sort-Object @{ Expression = { if ($rank.ContainsKey($_.State)) { $rank[$_.State] } else { 3 } } }, @{ Expression = { $_.School } }, @{ Expression = { $_.AssetId } })
}

function Get-LoanerCounts {
    # Per school (and 'All schools'): Pool, In, Out, Overdue, Down (out of service).
    param($Rows = $null)
    $rows = if ($null -ne $Rows) { @($Rows) } else { @(Get-LoanerRows) }
    $by = [ordered]@{}
    $by['All schools'] = @{ School = 'All schools'; Pool = 0; In = 0; Out = 0; Overdue = 0; Down = 0 }
    foreach ($r in $rows) {
        $k = if ($r.School) { $r.School } else { '(no school)' }
        if (-not $by.Contains($k)) { $by[$k] = @{ School = $k; Pool = 0; In = 0; Out = 0; Overdue = 0; Down = 0 } }
        foreach ($x in @($by['All schools'], $by[$k])) {
            $x.Pool++
            switch ($r.State) { 'In' { $x.In++ } 'On loan' { $x.Out++ } 'Overdue' { $x.Out++; $x.Overdue++ } default { $x.Down++ } }
        }
    }
    return $by
}

function Format-LoanerCounts($C) {
    $t = "$($C.Pool) loaners: $($C.In) in, $($C.Out) out"
    if ($C.Overdue) { $t += " ($($C.Overdue) overdue)" }
    if ($C.Down) { $t += ", $($C.Down) out of service" }
    return $t
}

function Get-LoanerStudentText([string]$StudentId) {
    # For a scanned student: the loaner they have, or ''.
    $l = @(Get-StudentLoans $StudentId)
    if (-not $l.Count) { return '' }
    return "They have loaner $($l[0].AssetId), $(Format-LoanDue $l[0])."
}

function Test-LoanerScan([string]$Value) {
    # Any scan on the main screen: a loaner is handled here, whatever the
    # mode. Hand out with a student held lends it; Check in takes it back;
    # otherwise the banner says where it is. $true when it was a loaner.
    $d = Resolve-Device $Value
    # A one-time loan (not in the pool) is handled here too, so it comes back.
    if ($d.State -ne 'tagged' -or -not ((Test-LoanerDevice $d.AssetId) -or (Get-DeviceLoan $d.AssetId))) { return $false }
    $a = $d.AssetId
    if (${function:Select-DeviceRow}) { try { Select-DeviceRow $a } catch { } }
    $l = Get-DeviceLoan $a
    try {
        # Office mode's loaner desk: a loaner scanned on its own comes back.
        $desk = (${function:Test-OfficeMode} -and (Test-OfficeMode) -and -not $script:PendingStudent)
        if ($l -and ($script:ScanMode -eq 'CheckIn' -or $desk)) {
            $r = Invoke-LoanReturn -AssetId $a
            Set-Status $r.Main $r.Sub $r.Kind
            return $true
        }
        # Office mode: hold the loaner and ask for the device it replaces first.
        if (-not $l -and ${function:Start-OfficeLoanHold} -and (Test-OfficeMode) -and $script:PendingStudent -and (Get-PendingStudent)) {
            Start-OfficeLoanHold -AssetId $a -StudentId ([string]$script:PendingStudent.Id)
            return $true
        }
        # Office mode: a loaner scanned first waits for the student (12-Scanning.ps1).
        if (-not $l -and (Test-OfficeMode) -and -not $script:PendingStudent -and -not $script:OfficeLoanHold -and -not (Get-DeviceCondition $a)) {
            $script:OfficeLoanerFirst = @{ AssetId = $a; At = Get-Date }
            Set-Status "LOANER $a" "Now scan the student's card (or type their ID) to lend $a to them. Esc cancels." 'info'
            return $true
        }
        if ($script:OfficeLoanHold -and -not $l) {
            Set-Status "HOLDING LOANER $($script:OfficeLoanHold.Loaner)" 'Scan the student''s device that needs repair first, or click Skip (no device). Esc cancels.' 'warn'
            return $true
        }
        if (-not $l -and $script:ScanMode -eq 'HandOut' -and $script:PendingStudent -and (Get-PendingStudent)) {
            $sid = $script:PendingStudent.Id
            $r = Invoke-Lend -AssetId $a -StudentId $sid
            if (${function:Clear-PendingStudent}) { Clear-PendingStudent }
            Set-Status $r.Main $r.Sub $r.Kind
            return $true
        }
    } catch {
        Set-Status 'LOANER NOT CHANGED' "$($_.Exception.Message)" 'error'
        return $true
    }
    if ($l) {
        $over = Test-LoanOverdue $l
        Set-Status "$(if ($over) { 'OVERDUE LOANER' } else { 'LOANER' }) $a" "$a (serial $($d.Serial)) is on loan to $($l.Name) ($($l.StudentId)), $(Format-LoanDue $l). Check in takes it back." $(if ($over) { 'error' } else { 'warn' })
        Set-BannerActions @(@{ Text = 'Check loaner in'; Kind = 'loanback'; AssetId = $a }, @{ Text = 'Loaners...'; Kind = 'loaners'; AssetId = $a })
        return $true
    }
    $c = Get-DeviceCondition $a
    $how = if ($c) { "It is $(Format-DeviceCondition $c), so it can't be lent." } else { 'To lend it, go to Hand out, scan the student, then this loaner. The student keeps their own device.' }
    if ((Test-OfficeMode)) { Set-Status "LOANER $a" "$a (serial $($d.Serial)) is a loaner. $how" 'info'; return $true }
    Set-Status "LOANER $a" "$a (serial $($d.Serial)) is a loaner, in the pool$(if (Get-LoanerSchool $a) { " for $(Get-LoanerSchool $a)" }). $how" 'info'
    Set-BannerActions @(@{ Text = 'Loaners...'; Kind = 'loaners'; AssetId = $a })
    return $true
}

# Tech station: Reports > Show only loaners in the list. The main list shows
# the loaners (Test-DeskRow, as at the front office desk) until it is clicked again.
$script:TechLoanerView = $false

function Set-TechLoanerView([bool]$On) {
    $script:TechLoanerView = $On
    $script:DeskView = 'loaners'
    # The Reports menu is rebuilt with the report catalog: tick the item by its text.
    if ($mnuReports) { foreach ($i in @($mnuReports.DropDownItems)) { if ("$($i.Text)" -eq 'Show only loaners in the list') { $i.Checked = $On } } }
    if (${function:Build-PoolView}) { Build-PoolView }
    if (-not $On) { Set-Status 'ALL DEVICES' 'The list shows every device again.' 'idle'; return }
    $rows = @(Get-LoanerRows)
    $c = if ($rows.Count) { (Format-LoanerCounts (Get-LoanerCounts $rows)['All schools']) + '.' } else { 'No loaners yet.' }
    Set-Status 'LOANERS' "$c The list shows only loaners: who has each and when it is due. Reports > Show only loaners in the list again shows every device." 'info'
}

function Invoke-LoanerBannerAction($Action) {
    switch ($Action.Kind) {
        'loanback' {
            try { $r = Invoke-LoanReturn -AssetId $Action.AssetId; Set-Status $r.Main $r.Sub $r.Kind }
            catch { Set-Status 'LOANER NOT CHANGED' "$($_.Exception.Message)" 'error' }
        }
        'loaners' { if ((Test-OfficeMode)) { Show-OfficeLoaners } else { $null = Show-LoanerWindow -Owner $form } }
        'officeskip' { if (${function:Complete-OfficeLoan}) { Complete-OfficeLoan -NoDevice } }
        'officeonce' {
            # Front office: lend a spare once (Invoke-OfficeDeviceScan offers it).
            $a = [string]$Action.AssetId
            $s = if ($script:PendingStudent) { Get-PendingStudent } else { $null }
            if (-not $s) { Set-Status 'LOANER NOT LENT' 'Scan the student first, then the device.' 'warn'; return }
            $no = Test-OneTimeLoaner $a
            if ($no) { Set-Status 'LOANER NOT LENT' $no 'error'; return }
            $why = Read-Reason -Owner $form -Title 'Lend once' -Message "$a is not in the loaner pool. Lend it to $(Format-Student $s) this once? IT sees the loan marked one-time." -Button 'Lend once' -Prompt 'Why lend it once (required)'
            if (-not $why) { Set-Status 'NOT LENT' "$a was not lent. Scan a loaner, or Esc to cancel." 'info'; return }
            Start-OfficeLoanHold -AssetId $a -StudentId ([string]$s.Id) -OneTime -OnceWhy $why
        }
    }
}

function Export-LoanerList {
    # The loaners as a CSV in data\reports. Returns the path.
    param($Rows = $null)
    $rows = if ($null -ne $Rows) { @($Rows) } else { @(Get-LoanerRows) }
    $dir = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'reports'
    if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
    $path = Join-Path $dir "loaners-$(Get-Date -Format 'yyyy-MM-dd-HHmmss').csv"
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('AssetID,Serial,School,State,StudentID,Student,Out,Due')
    foreach ($r in $rows) { $lines.Add(((@($r.AssetId, $r.Serial, $r.School, $r.State, $r.StudentId, $r.Name, $r.Out, $r.Due) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ',')) }
    [IO.File]::WriteAllLines($path, [string[]]$lines.ToArray(), (New-Object Text.UTF8Encoding($true)))
    return $path
}

# ---------------------------------------------------------------- the window

function Show-LoanerWindow {
    # Loaners: lend and take back by scanning, add to or take out of the
    # pool, counts per school, overdue first. -Test: built, never shown.
    param($Owner = $null, [scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Loaners'; $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(980, 620); $dlg.MinimumSize = New-Object System.Drawing.Size(820, 480)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $u = @{ Form = $dlg; Student = $null }
    $u.Counts = Add-DialogControl $dlg 'Label' 'lblLoanerCounts' '' 12 10 956 26
    $u.Counts.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 12)
    $null = Add-DialogControl $dlg 'Label' '' 'Scan a student, then a loaner, to lend it. Scan a loaner that is out to take it back.' 12 42 600 20
    $u.Scan = Add-DialogControl $dlg 'TextBox' 'txtLoanScan' '' 12 66 300 28
    $u.Scan.Font = New-Object System.Drawing.Font('Segoe UI', 12)
    # Names (and IDs) drop down as you type, as in Hand out. Suggest, never Append.
    if ($script:Roster.Count -gt 0 -and ${function:Get-StudentSuggestions}) {
        $src = New-Object System.Windows.Forms.AutoCompleteStringCollection
        $names = Get-StudentSuggestions
        if ($names) { $src.AddRange([string[]]$names) }
        $u.Scan.AutoCompleteCustomSource = $src
        $u.Scan.AutoCompleteSource = [System.Windows.Forms.AutoCompleteSource]::CustomSource
        $u.Scan.AutoCompleteMode = [System.Windows.Forms.AutoCompleteMode]::Suggest
    }
    $null = Add-DialogControl $dlg 'Label' '' 'Due back' 324 72 60 20
    $u.Due = Add-DialogControl $dlg 'DateTimePicker' 'dtLoanDue' '' 388 68 210 26
    $u.Due.Format = 'Custom'; $u.Due.CustomFormat = 'ddd yyyy-MM-dd h:mm tt'
    $u.Due.Value = Get-LoanerDefaultDue
    # Ticked: due then. Unticked (the default): no due date.
    $u.Due.ShowCheckBox = $true; $u.Due.Checked = $false
    $u.Today = Add-DialogControl $dlg 'Button' 'btnLoanDueDefault' 'End of day' 604 66 90 30
    $u.Days = Add-DialogControl $dlg 'Button' 'btnLoanDueWeek' '+1 day' 700 66 70 30
    $u.Say = Add-DialogControl $dlg 'Label' 'lblLoanSay' '' 12 102 956 40
    $null = Add-DialogControl $dlg 'Label' '' 'Pool:' 12 152 40 20
    $u.Pool = Add-DialogControl $dlg 'TextBox' 'txtLoanerPool' '' 52 148 180 24
    $u.Add = Add-DialogControl $dlg 'Button' 'btnLoanerAdd' 'Make a loaner' 238 146 110 28
    $u.Remove = Add-DialogControl $dlg 'Button' 'btnLoanerRemove' 'Take out of pool' 354 146 120 28
    $null = Add-DialogControl $dlg 'Label' '' 'Show' 500 152 40 20
    $u.School = Add-DialogControl $dlg 'ComboBox' 'cboLoanerSchool' '' 540 148 220 24
    $u.School.DropDownStyle = 'DropDownList'
    $u.Overdue = Add-DialogControl $dlg 'CheckBox' 'chkLoanerOverdue' 'Only overdue' 772 150 120 22
    $u.List = Add-DialogControl $dlg 'ListView' 'lvLoaners' '' 12 182 956 390
    $u.List.View = 'Details'; $u.List.FullRowSelect = $true; $u.List.HideSelection = $false; $u.List.MultiSelect = $false
    foreach ($c in @(@('Asset ID', 90), @('Serial', 120), @('School', 160), @('State', 90), @('Student', 200), @('Out', 130), @('Due', 160))) { [void]$u.List.Columns.Add($c[0], $c[1]) }
    $u.Back = Add-DialogControl $dlg 'Button' 'btnLoanBack' 'Check in selected' 12 580 130 30
    $u.Export = Add-DialogControl $dlg 'Button' 'btnLoanExport' 'Export (CSV)' 148 580 110 30
    $u.Skip = Add-DialogControl $dlg 'Button' 'btnLoanSkip' 'Skip (no device)' 264 580 130 30
    $u.Skip.Visible = $false
    # Office: the pool is IT's (its station adds and removes loaners); a lend
    # waits for the student's broken device (In repair) or Skip.
    $u.Office = [bool](${function:Test-OfficeMode} -and (Test-OfficeMode))
    if ($u.Office) { foreach ($c in @($dlg.Controls)) { if ($c -in $u.Pool, $u.Add, $u.Remove -or ($c -is [System.Windows.Forms.Label] -and $c.Text -eq 'Pool:')) { $c.Visible = $false } } }
    # Office: a device that isn't a loaner can be lent once, with a reason.
    $u.OnceLabel = Add-DialogControl $dlg 'Label' 'lblLoanOnce' 'Why lend it once:' 12 152 110 20
    $u.OnceWhy = Add-DialogControl $dlg 'TextBox' 'txtLoanOnceWhy' '' 124 148 240 24
    $u.Once = Add-DialogControl $dlg 'Button' 'btnLoanOnce' 'Lend once' 370 146 90 28
    foreach ($c in @($u.OnceLabel, $u.OnceWhy, $u.Once)) { $c.Visible = $false }
    $u.OnceAsset = ''
    $u.ShowOnce = { param($u, [string]$AssetId) $u.OnceAsset = $AssetId; foreach ($c in @($u.OnceLabel, $u.OnceWhy, $u.Once)) { $c.Visible = [bool]$AssetId }; if (-not $AssetId) { $u.OnceWhy.Clear() } }
    $u.Close = Add-DialogControl $dlg 'Button' 'btnLoanClose' 'Close' 868 580 100 30
    $u.Close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $u.Close
    $u.Counts.Anchor = 'Top,Left,Right'; $u.Say.Anchor = 'Top,Left,Right'
    $u.List.Anchor = 'Top,Bottom,Left,Right'
    $u.Back.Anchor = 'Bottom,Left'; $u.Export.Anchor = 'Bottom,Left'; $u.Close.Anchor = 'Bottom,Right'
    $dlg.Tag = $u

    $u.Tell = {
        param($u, [string]$Text, [string]$Kind = 'ok')
        $u.Say.Text = $Text
        $u.Say.ForeColor = if ($Kind -eq 'error') { [System.Drawing.Color]::Firebrick } elseif ($Kind -eq 'warn') { [System.Drawing.Color]::DarkGoldenrod } else { [System.Drawing.SystemColors]::ControlText }
    }
    $u.Refresh = {
        param($u)
        $rows = @(Get-LoanerRows)
        $counts = Get-LoanerCounts $rows
        $pick = if ($u.School.SelectedItem) { "$($u.School.SelectedItem)" } else { 'All schools' }
        $u.School.Tag = 'busy'
        $u.School.Items.Clear()
        foreach ($k in $counts.Keys) { [void]$u.School.Items.Add($k) }
        $u.School.SelectedItem = if ($counts.Contains($pick)) { $pick } else { 'All schools' }
        $u.School.Tag = $null
        $sel = "$($u.School.SelectedItem)"
        $u.Counts.Text = "$sel - $(Format-LoanerCounts $counts[$sel])"
        $u.Rows = @($rows | Where-Object { ($sel -eq 'All schools' -or $(if ($_.School) { $_.School } else { '(no school)' }) -eq $sel) -and (-not $u.Overdue.Checked -or $_.Overdue) })
        $u.List.BeginUpdate(); $u.List.Items.Clear()
        foreach ($r in $u.Rows) {
            $it = New-Object System.Windows.Forms.ListViewItem([string]$r.AssetId)
            $who = if ($r.StudentId) { "$($r.Name) ($($r.StudentId))" } else { '' }
            $st = if ($r.OneTime) { "$($r.State), one-time" } else { $r.State }
            foreach ($v in @($r.Serial, $r.School, $st, $who, $r.Out, $r.Due)) { [void]$it.SubItems.Add([string]$v) }
            $it.Tag = $r
            if ($r.Overdue) { $it.ForeColor = [System.Drawing.Color]::Firebrick }
            elseif ($r.State -notin 'In', 'On loan') { $it.ForeColor = [System.Drawing.Color]::Gray }
            [void]$u.List.Items.Add($it)
        }
        $u.List.EndUpdate()
    }
    $u.DoScan = {
        param($u, [string]$Value)
        $v = "$Value".Trim()
        if (-not $v) { return }
        $s = Find-Student $v
        # A picked suggestion ("Name (ID)") or the start of one student's name.
        if (-not $s -and ${function:Resolve-StudentText}) {
            $rs = Resolve-StudentText $v
            $s = $rs.Student
            if (-not $s -and @($rs.Matches).Count) { & $u.Tell $u "$(@($rs.Matches).Count) students match '$v'. Pick one from the list as you type, or scan their card." 'warn'; return }
        }
        if ($s) {
            $u.Student = $s
            $has = Get-LoanerStudentText $s.Id
            if ($has) { & $u.Tell $u "$(Format-Student $s): $has Scan it to take it back." 'warn' }
            else { & $u.Tell $u "$(Format-Student $s): now scan the loaner to lend it$(if ($u.Due.Checked) { ", due $($u.Due.Value.ToString('ddd h:mm tt'))" } else { ' (no due date)' })." 'ok' }
            return
        }
        $d = Resolve-Device $v
        if ($d.State -ne 'tagged') { & $u.Tell $u "'$v' is not a student in the roster or a device tagged here." 'error'; return }
        # A loaner is held: this is the student's device that needs repair.
        if ($u.Office -and $script:OfficeLoanHold -and -not (Test-LoanerDevice $d.AssetId)) {
            $null = Invoke-OfficeDeviceScan $d.AssetId
            & $u.Tell $u "$($lblStatus.Text): $($lblStatusSub.Text)" $(if ($script:OfficeLoanHold) { 'warn' } else { 'ok' })
            $u.Skip.Visible = [bool]$script:OfficeLoanHold
            & $u.Refresh $u; return
        }
        if (-not (Test-LoanerDevice $d.AssetId) -and -not (Get-DeviceLoan $d.AssetId)) {
            if ($u.Office -and $u.Student) {
                $no = Test-OneTimeLoaner $d.AssetId
                if ($no) { & $u.Tell $u "$($d.AssetId) is not a loaner, and can't be lent once: $no" 'error'; return }
                & $u.ShowOnce $u $d.AssetId
                & $u.Tell $u "$($d.AssetId) is not a loaner. To lend it to $(Format-Student $u.Student) this once anyway, type why and click Lend once. IT sees it marked one-time." 'warn'
                $u.OnceWhy.Focus() | Out-Null
                return
            }
            & $u.Tell $u $(if ($u.Office) { "$($d.AssetId) is not a loaner. IT's station adds loaners to the pool. (Scan the student first to lend it once.)" } else { "$($d.AssetId) is not a loaner. Type or scan it in Pool and click Make a loaner to add it." }) 'error'; return
        }
        try {
            if (Get-DeviceLoan $d.AssetId) { $r = Invoke-LoanReturn -AssetId $d.AssetId }
            elseif ($u.Student -and $u.Office) {
                Start-OfficeLoanHold -AssetId $d.AssetId -StudentId $u.Student.Id -Due $(if ($u.Due.Checked) { $u.Due.Value } else { $null }); $u.Student = $null
                $u.Skip.Visible = [bool]$script:OfficeLoanHold
                & $u.Tell $u $(if ($script:OfficeLoanHold) { "$($d.AssetId) is held for $($script:OfficeLoanHold.Name). Now scan their device that needs repair (it goes In repair), or click Skip (no device) if they don't have it." } else { "$($lblStatus.Text): $($lblStatusSub.Text)" }) $(if ($script:OfficeLoanHold) { 'ok' } else { 'error' })
                return
            }
            elseif ($u.Student) { $r = Invoke-Lend -AssetId $d.AssetId -StudentId $u.Student.Id -Due $(if ($u.Due.Checked) { $u.Due.Value } else { $null }); $u.Student = $null }
            else { & $u.Tell $u "$($d.AssetId) is in the pool. Scan the student first, then the loaner." 'warn'; return }
            & $u.Tell $u "$($r.Main): $($r.Sub)" $r.Kind
        } catch { & $u.Tell $u "NOT DONE: $($_.Exception.Message)" 'error' }
        & $u.Refresh $u
    }
    $u.DoOnce = {
        param($u)
        $a = $u.OnceAsset
        if (-not $a -or -not $u.Student) { & $u.ShowOnce $u ''; & $u.Tell $u 'Scan the student, then the device.' 'warn'; return }
        $why = "$($u.OnceWhy.Text)".Trim()
        if (-not $why) { & $u.Tell $u 'Type why this device is lent once.' 'warn'; $u.OnceWhy.Focus() | Out-Null; return }
        $no = Test-OneTimeLoaner $a
        if ($no) { & $u.ShowOnce $u ''; & $u.Tell $u "NOT DONE: $no" 'error'; return }
        Start-OfficeLoanHold -AssetId $a -StudentId $u.Student.Id -Due $(if ($u.Due.Checked) { $u.Due.Value } else { $null }) -OneTime -OnceWhy $why
        $u.Student = $null
        & $u.ShowOnce $u ''
        $u.Skip.Visible = [bool]$script:OfficeLoanHold
        & $u.Tell $u $(if ($script:OfficeLoanHold) { "$a is held for $($script:OfficeLoanHold.Name) (one-time). Now scan their device that needs repair (it goes In repair), or click Skip (no device) if they don't have it." } else { "$($lblStatus.Text): $($lblStatusSub.Text)" }) $(if ($script:OfficeLoanHold) { 'ok' } else { 'error' })
        & $u.Refresh $u
    }
    $u.DoPool = {
        param($u, [bool]$Add)
        $v = "$($u.Pool.Text)".Trim()
        if (-not $v) { & $u.Tell $u 'Type or scan the device in Pool first.' 'warn'; return }
        $d = Resolve-Device $v
        if ($d.State -ne 'tagged') { & $u.Tell $u "'$v' is not a device tagged here." 'error'; return }
        try {
            $r = if ($Add) { Add-LoanerToPool -AssetId $d.AssetId } else { Remove-LoanerFromPool -AssetId $d.AssetId }
            & $u.Tell $u "$($r.Main): $($r.Sub)" $r.Kind
            $u.Pool.Clear()
        } catch { & $u.Tell $u "NOT DONE: $($_.Exception.Message)" 'error' }
        & $u.Refresh $u
    }
    $u.DoBack = {
        param($u)
        $sel = @($u.List.SelectedItems)
        if (-not $sel.Count) { & $u.Tell $u 'Pick a loaner that is out.' 'warn'; return }
        try { $r = Invoke-LoanReturn -AssetId $sel[0].Tag.AssetId; & $u.Tell $u "$($r.Main): $($r.Sub)" $r.Kind }
        catch { & $u.Tell $u "NOT DONE: $($_.Exception.Message)" 'error' }
        & $u.Refresh $u
    }
    $u.DoExport = {
        param($u)
        $u.LastExport = Export-LoanerList -Rows $u.Rows
        & $u.Tell $u "Saved $([IO.Path]::GetFileName($u.LastExport)) in data\reports." 'ok'
        if (-not $script:UiTest) { Start-Process $u.LastExport }
    }
    $u.DoSkip = {
        param($u)
        Complete-OfficeLoan -NoDevice
        $u.Skip.Visible = $false
        & $u.Tell $u "$($lblStatus.Text): $($lblStatusSub.Text)" 'ok'
        & $u.Refresh $u
    }
    $u.Skip.Add_Click({ $x = $this.FindForm().Tag; & $x.DoSkip $x; $x.Scan.Focus() | Out-Null })
    $u.Scan.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; $x = $s.FindForm().Tag; $v = $s.Text; $s.Clear(); & $x.DoScan $x $v } })
    $u.Pool.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; $x = $s.FindForm().Tag; & $x.DoPool $x $true } })
    $u.Add.Add_Click({ $x = $this.FindForm().Tag; & $x.DoPool $x $true })
    $u.Remove.Add_Click({ $x = $this.FindForm().Tag; & $x.DoPool $x $false })
    $u.Back.Add_Click({ $x = $this.FindForm().Tag; & $x.DoBack $x })
    $u.Once.Add_Click({ $x = $this.FindForm().Tag; & $x.DoOnce $x; $x.Scan.Focus() | Out-Null })
    $u.OnceWhy.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; $x = $s.FindForm().Tag; & $x.DoOnce $x; $x.Scan.Focus() | Out-Null } })
    $u.Export.Add_Click({ $x = $this.FindForm().Tag; & $x.DoExport $x })
    $u.Today.Add_Click({ $x = $this.FindForm().Tag; $x.Due.Value = Get-LoanerDefaultDue; $x.Due.Checked = $true; $x.Scan.Focus() | Out-Null })
    $u.Days.Add_Click({ $x = $this.FindForm().Tag; $n = $x.Due.Value.AddDays(1); while ($n.DayOfWeek -in 'Saturday', 'Sunday') { $n = $n.AddDays(1) }; $x.Due.Value = $n; $x.Due.Checked = $true; $x.Scan.Focus() | Out-Null })
    $u.School.Add_SelectedIndexChanged({ $x = $this.FindForm().Tag; if (-not $x.School.Tag) { & $x.Refresh $x } })
    $u.Overdue.Add_CheckedChanged({ $x = $this.FindForm().Tag; & $x.Refresh $x })
    & $u.Refresh $u
    try {
        if ($Test) { $null = $dlg.Handle; & $Test $u; return $u }
        $o = if ($Owner) { $Owner } else { $form }
        $dlg.Add_Shown({ $this.Tag.Scan.Focus() | Out-Null })
        [void]$dlg.ShowDialog($o)
    } finally { $dlg.Dispose() }
}

# The Reports menu item (Ctrl+Shift+L) and the Manage > Reports entry are in
# 36-ReportsHub.ps1, which is loaded last and rebuilds that menu.

Initialize-Loaners
