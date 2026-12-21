# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Repairs and loaners: a device sent for repair is In repair (device-status.csv)
# and has a repair record (repairs.csv); its student can get a loaner, which is
# an ordinary hand-out with a note. When it comes back: give it back to the
# student (the loaner is checked in and their own device handed out again),
# keep it for them until they come in, make it a spare, or decommission it.
# Manage > Repairs lists the open ones. Not run on its own.
#
# repairs.csv is add-only, like the other logs: one row per event, all rows of
# a repair sharing its RepairID (asset ID and the time it was opened). Events:
# Opened (Problem, StudentID, Ticket), Loaner (LoanerAssetID), LoanerBack (the
# loaner checked in without a swap), Ticket, Ready (repaired, kept for the
# student), Closed (Outcome: Repaired, Swapped back, Back to student,
# Decommissioned). Only the student ID is written, as in issues.csv. Stays on
# this PC (backed up).

$script:RepairsPath = Join-Path (Split-Path -Parent $script:IssuePath) 'repairs.csv'
$script:RepairColumns = 'RepairID,Event,AssetID,Serial,StudentID,Problem,Ticket,LoanerAssetID,Outcome,TimestampUtc,Operator'
$script:RepairCache = $null
$script:RepairProblems = @('Cracked screen', 'Will not power on', 'Will not charge', 'Keyboard or trackpad', 'Hinge or case damage', 'Water damage')

# ---------------------------------------------------------------- records

function Add-RepairRow([string]$Id, [string]$Event, [hashtable]$F = @{}) {
    if (-not (Test-Path -LiteralPath $script:RepairsPath)) { Set-Content -LiteralPath $script:RepairsPath -Value $script:RepairColumns -Encoding UTF8 }
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $v = @($Id, $Event, $F.AssetId, $F.Serial, $F.StudentId, (("$($F.Problem)" -replace '[\r\n]+', ' ').Trim()), $F.Ticket, $F.Loaner, $F.Outcome, $now, $script:OperatorName)
    Add-LogLines $script:RepairsPath @((($v | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    $script:RepairCache = $null
}

function Get-Repairs {
    # The repairs, oldest first: open ones only, or -All. Each: Id, AssetId,
    # Serial, StudentId, Problem, Ticket, Loaner, LoanerBack, State (In repair,
    # Ready, or how it ended), Outcome, Opened, OpenedBy, Closed, Open.
    param([switch]$All)
    if (-not $script:RepairCache) {
        $by = [ordered]@{}
        if (Test-Path -LiteralPath $script:RepairsPath) {
            foreach ($r in @(Import-CsvFile $script:RepairsPath)) {
                $id = "$($r.RepairID)".Trim()
                if (-not $id) { continue }
                if (-not $by.Contains($id)) {
                    $by[$id] = [pscustomobject]@{ Id = $id; AssetId = ''; Serial = ''; StudentId = ''; Problem = ''; Ticket = ''; Loaner = ''; LoanerBack = $false
                                                  State = 'In repair'; ReadyAt = ''; Outcome = ''; Opened = ''; OpenedBy = ''; Closed = ''; Open = $true; Warranty = $false }
                }
                $x = $by[$id]
                switch ("$($r.Event)") {
                    'Opened' {
                        $x.AssetId = "$($r.AssetID)"; $x.Serial = "$($r.Serial)"; $x.StudentId = "$($r.StudentID)"; $x.Problem = "$($r.Problem)"
                        $x.Ticket = "$($r.Ticket)"; $x.Opened = "$($r.TimestampUtc)"; $x.OpenedBy = "$($r.Operator)"
                    }
                    'Loaner' { $x.Loaner = "$($r.LoanerAssetID)"; $x.LoanerBack = $false }
                    'LoanerBack' { $x.LoanerBack = $true }
                    'Ticket' { $x.Ticket = "$($r.Ticket)" }
                    'Ready' { $x.State = 'Ready'; $x.ReadyAt = "$($r.TimestampUtc)" }
                    'Warranty' { $x.Warranty = $true }
                    'Closed' { $x.Open = $false; $x.Outcome = "$($r.Outcome)"; $x.State = "$($r.Outcome)"; $x.Closed = "$($r.TimestampUtc)" }
                }
            }
        }
        $script:RepairCache = @($by.Values | Where-Object { $_.AssetId })
    }
    if ($All) { return @($script:RepairCache) }
    return @($script:RepairCache | Where-Object { $_.Open })
}

function Get-OpenRepair([string]$AssetId) {
    $a = "$AssetId".Trim()
    if (-not $a) { return $null }
    $m = @(Get-Repairs | Where-Object { $_.AssetId -eq $a })
    if ($m.Count) { return $m[-1] }
    return $null
}

function Get-RepairById([string]$Id) {
    $m = @(Get-Repairs -All | Where-Object { $_.Id -eq $Id })
    if ($m.Count) { return $m[0] }
    return $null
}

function Get-RepairForLoaner([string]$AssetId) {
    # The open repair this device is the loaner for (still out), or $null.
    $a = "$AssetId".Trim()
    if (-not $a) { return $null }
    $m = @(Get-Repairs | Where-Object { $_.Loaner -eq $a -and -not $_.LoanerBack })
    if ($m.Count) { return $m[-1] }
    return $null
}

function Test-LoanerOut($Repair) {
    # The repair's loaner is still with its student.
    if (-not $Repair -or -not $Repair.Loaner -or $Repair.LoanerBack) { return $false }
    return ($script:IssuedByAsset.ContainsKey($Repair.Loaner) -and [string]$script:IssuedByAsset[$Repair.Loaner].StudentId -eq $Repair.StudentId)
}

function Get-RepairStudentText($Repair) {
    if (-not $Repair -or -not $Repair.StudentId) { return '' }
    $n = if ($script:Roster -and $script:Roster.ContainsKey($Repair.StudentId)) { [string]$script:Roster[$Repair.StudentId] } else { '' }
    if ($n) { return "$n ($($Repair.StudentId))" }
    return "($($Repair.StudentId))"
}

function Get-RepairDays($Repair) {
    # Whole days since it was sent (to when it ended, for a finished one).
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $st = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    $a = [DateTime]::MinValue; $b = [DateTime]::UtcNow
    if (-not [DateTime]::TryParse("$($Repair.Opened)", $inv, $st, [ref]$a)) { return 0 }
    if ($Repair.Closed) { $null = [DateTime]::TryParse("$($Repair.Closed)", $inv, $st, [ref]$b) }
    return [int][Math]::Floor(($b - $a).TotalDays)
}

function Get-RepairCells($Repair) {
    # Manage > Repairs: Asset, Serial, Student, Problem, Ticket, Sent, Days, Loaner, State.
    $loan = if (-not $Repair.Loaner) { '' } elseif ($Repair.LoanerBack -or -not (Test-LoanerOut $Repair)) { "$($Repair.Loaner) (back)" } else { $Repair.Loaner }
    $sent = if ($Repair.Opened -and ${function:Format-LocalTime}) { Format-LocalTime $Repair.Opened } else { [string]$Repair.Opened }
    return @($Repair.AssetId, $Repair.Serial, (Get-RepairStudentText $Repair), $Repair.Problem, $(if ($Repair.Ticket) { "#$($Repair.Ticket)" } else { '' }),
             $sent, [string](Get-RepairDays $Repair), $loan, $Repair.State)
}

function Get-StatusOnlyRepairs {
    # Devices marked In repair (Status...) with no open repair record. Each:
    # @{ AssetId; Serial; Note; At }. Listed on Manage > Repairs so every
    # device in repair shows; Send for repair adds the record.
    $out = @()
    if (-not $script:ConditionByAsset) { return $out }
    foreach ($a in @($script:ConditionByAsset.Keys | Sort-Object)) {
        $c = Get-DeviceCondition $a
        if (-not $c -or $c.Status -ne 'InRepair' -or (Get-OpenRepair $a)) { continue }
        $out += @{ AssetId = [string]$a; Serial = [string]$script:AssignedById[$a]; Note = [string]$c.Note; At = [string]$c.At }
    }
    return $out
}

function Get-RepairPlanText([string]$AssetId) {
    # Why a device in repair can't be handed out (Get-IssuePlan).
    $r = Get-OpenRepair $AssetId
    if (-not $r) { return "$AssetId is in repair. It can't be handed out until it comes back (Manage > Repairs)." }
    if ($r.State -eq 'Ready') { return "$AssetId is back from repair and kept for $(Get-RepairStudentText $r). Swap back on Manage > Repairs gives it to them." }
    return "$AssetId is in repair ($($r.Problem)). It can't be handed out until it comes back (Manage > Repairs)."
}

# ---------------------------------------------------------------- changes

function Start-Repair {
    <#
        Sends a device for repair: checked in first if a student has it (they
        stay its student on the repair), marked In repair, a repair record and
        a 'Sent for repair' touch. -StudentId: whose it is, when it was checked
        in just before. Returns @{ Repair; Text; CheckedIn }.
    #>
    param([string]$AssetId, [string]$Problem, [string]$Ticket = '', [string]$StudentId = '', [switch]$Warranty)
    $d = Resolve-Device $AssetId
    if ($d.State -ne 'tagged') { throw "'$AssetId' is not a device this station tagged." }
    $a = $d.AssetId
    $p = ("$Problem" -replace '[\r\n]+', ' ').Trim()
    if (-not $p) { throw 'Say what is wrong with it.' }
    $tk = ConvertTo-TicketNumber $Ticket
    if (Get-OpenRepair $a) { throw "$a is already in repair (Manage > Repairs)." }
    $cond = Get-DeviceCondition $a
    if ($cond -and $cond.Status -eq 'Decommissioned') { throw "$a is decommissioned." }
    if (Get-RepairForLoaner $a) { throw "$a is out as a loaner. Check it in first." }
    $text = ''; $in = @()
    $sid = "$StudentId".Trim()
    if ($script:IssuedByAsset.ContainsKey($a)) {
        $h = $script:IssuedByAsset[$a]
        $sid = [string]$h.StudentId
        # Check-ins for a repair tell SolarWinds nothing (45-SolarWindsSync.ps1).
        $script:SolarWindsQuiet++; try { $ret = Invoke-Return -AssetId $a -Note "sent for repair: $p" } finally { $script:SolarWindsQuiet-- }
        if ($ret.At) { try { $null = Set-ReturnReason -AssetId $a -StudentId $sid -At $ret.At -Reason "Sent for repair: $p" } catch { } }
        $text = "Checked in from $(Format-Student @{ Id = $h.StudentId; Name = $h.Name }). "
        $in = @($a)
    }
    # Already marked In repair (Status..., with no repair record): the record is added, the status kept.
    if (-not ($cond -and $cond.Status -eq 'InRepair')) { $script:SolarWindsQuiet++; try { $null = Set-DeviceCondition -AssetId $a -Status 'InRepair' -Note $p } finally { $script:SolarWindsQuiet-- } }
    $id = "$a-$([DateTime]::UtcNow.ToString('yyyyMMddHHmmss', [System.Globalization.CultureInfo]::InvariantCulture))"
    Add-RepairRow $id 'Opened' @{ AssetId = $a; Serial = $d.Serial; StudentId = $sid; Problem = $p; Ticket = $tk }
    # Shipped to a repair facility under warranty: SolarWinds hears In Repair (Start-RepairFlow).
    if ($Warranty) { Add-RepairRow $id 'Warranty' @{ AssetId = $a } }
    try { $null = Add-MaintenanceRow -AssetId $a -Serial $d.Serial -Type 'Sent for repair' -Notes $p -Ticket $tk } catch { }
    $r = Get-OpenRepair $a
    $for = if ($sid) { " It is $(Get-RepairStudentText $r)'s." } else { '' }
    if (${function:Get-RepeatRepairText}) { try { $rt = Get-RepeatRepairText -AssetId $a -StudentId $sid; if ($rt) { $for += " $rt" } } catch { } }
    return @{ Repair = $r; Text = "$text$a (serial $($d.Serial)) is in repair: $p.$(if ($tk) { " Ticket #$tk." })$for"; CheckedIn = $in }
}

function Start-RepairLoaner {
    # Hands the repair's student a loaner: an ordinary hand-out, noted as the
    # loaner. Returns @{ Text; AssetId }.
    param([string]$RepairId, [string]$Loaner)
    $r = Get-RepairById $RepairId
    if (-not $r -or -not $r.Open) { throw 'That repair is finished.' }
    if (-not $r.StudentId) { throw "No student is on the repair of $($r.AssetId), so there's no one to lend to." }
    if (Test-LoanerOut $r) { throw "$(Get-RepairStudentText $r) already has $($r.Loaner) as a loaner." }
    $plan = Get-IssuePlan -StudentId $r.StudentId -Device $Loaner
    if ($plan.AssetId -and $plan.AssetId -eq $r.AssetId) { throw "$($r.AssetId) is the device in repair. Scan another one as the loaner." }
    if ($plan.Action -eq 'has-device') { throw "$(Get-RepairStudentText $r) already has $(@(Get-StudentDevices $r.StudentId) -join ', '). Check it in first." }
    if ($plan.Action -ne 'issue') { throw $plan.Message }
    $script:SolarWindsQuiet++; try { $res = Invoke-Issue -Plan $plan -Batch "loaner while $($r.AssetId) is in repair" } finally { $script:SolarWindsQuiet-- }
    Add-RepairRow $r.Id 'Loaner' @{ AssetId = $r.AssetId; Loaner = $plan.AssetId }
    return @{ Text = "$($res.Sub) It is a loaner while $($r.AssetId) is in repair."; AssetId = $plan.AssetId }
}

function Set-RepairTicket([string]$RepairId, [string]$Ticket) {
    $r = Get-RepairById $RepairId
    if (-not $r) { throw 'No such repair.' }
    $tk = ConvertTo-TicketNumber $Ticket
    Add-RepairRow $r.Id 'Ticket' @{ AssetId = $r.AssetId; Ticket = $tk }
    return $tk
}

function Set-RepairLoanerBack([string]$LoanerAssetId) {
    # The loaner was checked in (without a swap): noted on its repair, which
    # is returned (or $null when it was no loaner).
    $r = Get-RepairForLoaner $LoanerAssetId
    if (-not $r) { return $null }
    Add-RepairRow $r.Id 'LoanerBack' @{ AssetId = $r.AssetId; Loaner = $LoanerAssetId }
    return (Get-RepairById $r.Id)
}

function Invoke-RepairSwapBack {
    <#
        The repaired device goes back to its student: their loaner (if they
        still have it) is checked in, and their own device handed out again.
        Returns @{ Text; CheckedIn; HandedOut }.
    #>
    param([string]$RepairId, [string]$Note = '')
    $r = Get-RepairById $RepairId
    if (-not $r -or -not $r.Open) { throw 'That repair is finished.' }
    if (-not $r.StudentId) { throw "No student is on the repair of $($r.AssetId). Make it a spare instead." }
    if (-not $script:Roster.ContainsKey($r.StudentId)) { throw "$($r.StudentId) is no longer in the roster." }
    $loan = Test-LoanerOut $r
    # Checked before anything changes: the student has nothing else.
    $others = @(Get-StudentDevices $r.StudentId | Where-Object { -not ($loan -and $_ -eq $r.Loaner) })
    if ($others.Count) { throw "$(Get-RepairStudentText $r) has $($others -join ', '). Check it in first." }
    $in = @(); $text = ''
    $script:SolarWindsQuiet++
    try {
    if ($loan) {
        $ret = Invoke-Return -AssetId $r.Loaner -Note "loaner returned: $($r.AssetId) back from repair"
        if ($ret.At) { try { $null = Set-ReturnReason -AssetId $r.Loaner -StudentId $r.StudentId -At $ret.At -Reason 'Loaner returned' } catch { } }
        $in = @($r.Loaner)
        $text = "Loaner $($r.Loaner) checked in. "
    }
    $null = Set-DeviceCondition -AssetId $r.AssetId -Status 'Spare' -Note $(if ("$Note".Trim()) { "Back from repair: $("$Note".Trim())" } else { 'Back from repair' })
    $plan = Get-IssuePlan -StudentId $r.StudentId -Device $r.AssetId
    if ($plan.Action -ne 'issue') { throw "$($plan.Message) $text$($r.AssetId) is a spare now." }
    $res = Invoke-Issue -Plan $plan -Batch 'back from repair'
    } finally { $script:SolarWindsQuiet-- }
    Add-RepairRow $r.Id 'Closed' @{ AssetId = $r.AssetId; Outcome = $(if ($loan) { 'Swapped back' } else { 'Back to student' }) }
    return @{ Text = "$text$($res.Sub)"; CheckedIn = $in; HandedOut = $r.AssetId }
}

function Complete-Repair {
    <#
        It came back. -Outcome Repaired, then -Then SwapBack (to its student
        now), Hold (kept for them: Swap back later), or Spare; or -Outcome
        Decommissioned (can't be repaired; a loaner stays with the student).
        Returns @{ Text; CheckedIn; HandedOut }.
    #>
    param([string]$RepairId, [string]$Outcome, [string]$Then = 'Spare', [string]$Note = '')
    $r = Get-RepairById $RepairId
    if (-not $r -or -not $r.Open) { throw 'That repair is finished.' }
    $n = ("$Note" -replace '[\r\n]+', ' ').Trim()
    $none = @{ CheckedIn = @(); HandedOut = '' }
    if ($Outcome -eq 'Decommissioned') {
        $null = Set-DeviceCondition -AssetId $r.AssetId -Status 'Decommissioned' -Note $(if ($n) { "Can't be repaired: $n" } else { "Can't be repaired" })
        try { $null = Add-MaintenanceRow -AssetId $r.AssetId -Serial $r.Serial -Type 'Back from repair' -Notes "Can't be repaired$(if ($n) { ": $n" })" } catch { }
        Add-RepairRow $r.Id 'Closed' @{ AssetId = $r.AssetId; Outcome = 'Decommissioned' }
        $keep = if (Test-LoanerOut $r) { " $(Get-RepairStudentText $r) keeps $($r.Loaner) as their device." } else { '' }
        return $none + @{ Text = "$($r.AssetId) can't be repaired and is decommissioned.$keep" }
    }
    if ($Outcome -ne 'Repaired') { throw "Repaired or Decommissioned, not '$Outcome'." }
    if ($Then -in 'SwapBack', 'Hold' -and -not $r.StudentId) { throw "No student is on the repair of $($r.AssetId). Make it a spare instead." }
    # The touch first: a swap that fails still leaves the repair on record.
    if ($r.State -ne 'Ready') { try { $null = Add-MaintenanceRow -AssetId $r.AssetId -Serial $r.Serial -Type 'Back from repair' -Notes $n } catch { } }
    switch ($Then) {
        'SwapBack' { return (Invoke-RepairSwapBack -RepairId $r.Id -Note $n) }
        'Hold' {
            if ($r.State -ne 'Ready') { Add-RepairRow $r.Id 'Ready' @{ AssetId = $r.AssetId; Problem = $n } }
            $how = if (Test-LoanerOut $r) { " When they bring $($r.Loaner) back, check it in: Swap back is on the banner." } else { ' Swap back on Manage > Repairs gives it to them.' }
            return $none + @{ Text = "$($r.AssetId) is repaired and kept for $(Get-RepairStudentText $r).$how" }
        }
        default {
            $script:SolarWindsQuiet++; try { $null = Set-DeviceCondition -AssetId $r.AssetId -Status 'Spare' -Note $(if ($n) { "Back from repair: $n" } else { 'Back from repair' }) } finally { $script:SolarWindsQuiet-- }
            Add-RepairRow $r.Id 'Closed' @{ AssetId = $r.AssetId; Outcome = 'Repaired' }
            $keep = if (Test-LoanerOut $r) { " $(Get-RepairStudentText $r) still has loaner $($r.Loaner)." } else { '' }
            return $none + @{ Text = "$($r.AssetId) is repaired and a spare again, ready to hand out.$keep" }
        }
    }
}

# ---------------------------------------------------------------- questions (the tests replace these)

function Get-SpareSuggestions([int]$Max = 8) {
    if (-not $script:ReturnedAssets) { return @() }
    return @($script:ReturnedAssets.Keys | Where-Object { Test-SpareDevice $_ } | Sort-Object | Select-Object -First $Max)
}

function Read-RepairStart {
    # Send for repair: @{ Problem; Ticket; Loaner } or $null (Cancel).
    param([string]$AssetId, [string]$StudentText = '', [string]$Problem = '', $Owner = $null)
    $H = if ($StudentText) { 360 } else { 260 }
    $dlg = New-SmallDialog 'Send for repair' 520 $H
    $sn = [string]$script:AssignedById[$AssetId]
    $who = if ($StudentText) { " It is $StudentText's: they stay on the repair, and can have a loaner meanwhile." } else { '' }
    $null = Add-DialogControl $dlg 'Label' '' "Send $AssetId (serial $sn) for repair? It can't be handed out until it comes back.$who" 14 12 492 36
    $null = Add-DialogControl $dlg 'Label' '' 'What is wrong (required)' 14 54 320 20
    $cbo = Add-DialogControl $dlg 'ComboBox' 'cboRepairProblem' '' 14 76 320 24
    foreach ($x in $script:RepairProblems) { [void]$cbo.Items.Add($x) }
    $cbo.Text = $Problem
    $null = Add-DialogControl $dlg 'Label' '' 'Helpdesk ticket # (optional)' 348 54 158 20
    $tk = Add-DialogControl $dlg 'TextBox' 'txtRepairTicket' '' 348 76 158 24
    Set-TicketBoxDigits $tk
    $chkW = Add-DialogControl $dlg 'CheckBox' 'chkRepairWarranty' 'Warranty repair, shipped to a repair facility (SolarWinds: In Repair)' 14 112 492 22
    $chk = $null; $ln = $null
    if ($StudentText) {
        $chk = Add-DialogControl $dlg 'CheckBox' 'chkRepairLoaner' "Hand out a loaner to $StudentText now" 14 146 492 22
        $null = Add-DialogControl $dlg 'Label' '' 'Scan or type the loaner''s asset tag' 34 172 300 20
        $ln = Add-DialogControl $dlg 'TextBox' 'txtRepairLoaner' '' 34 194 220 24
        $ln.Enabled = $false
        $sp = @(Get-SpareSuggestions 5)
        $null = Add-DialogControl $dlg 'Label' 'lblRepairSpares' $(if ($sp.Count) { "Spares: $($sp -join ', ')" } else { 'No spares at the station.' }) 264 198 242 20
        $chk.Tag = $ln
        $chk.Add_CheckedChanged({ $this.Tag.Enabled = $this.Checked; if ($this.Checked) { $this.Tag.Focus() | Out-Null } })
    }
    $ok = Add-DialogControl $dlg 'Button' 'btnRepairOk' 'Send for repair' 286 ($H - 46) 120 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.Enabled = [bool]"$Problem".Trim()
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 414 ($H - 46) 92 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $cbo.Tag = $ok
    $cbo.Add_TextChanged({ $this.Tag.Enabled = [bool]$this.Text.Trim() })
    try {
        $o = if ($Owner) { $Owner } else { $form }
        if ($dlg.ShowDialog($o) -ne [System.Windows.Forms.DialogResult]::OK -or -not $cbo.Text.Trim()) { return $null }
        return @{ Problem = $cbo.Text.Trim(); Ticket = $tk.Text.Trim(); Loaner = $(if ($chk -and $chk.Checked) { $ln.Text.Trim() } else { '' }); Warranty = [bool]$chkW.Checked }
    } finally { $dlg.Dispose() }
}

function Read-RepairDone {
    # Back from repair: @{ Outcome; Then; Note } or $null (Cancel).
    param($Repair, $Owner = $null)
    $st = Get-RepairStudentText $Repair
    $loan = Test-LoanerOut $Repair
    $dlg = New-SmallDialog 'Back from repair' 520 340
    $null = Add-DialogControl $dlg 'Label' '' "$($Repair.AssetId) (serial $($Repair.Serial)) is back: $($Repair.Problem).$(if ($st) { " It is $st's$(if ($loan) { "; they have loaner $($Repair.Loaner)" })." })" 14 12 492 36
    $rbFix = Add-DialogControl $dlg 'RadioButton' 'rbRepairFixed' 'Repaired' 14 54 492 22
    $rbBack = Add-DialogControl $dlg 'RadioButton' 'rbRepairBack' $(if ($loan) { "Give it back to $st now (they are here with loaner $($Repair.Loaner))" } else { "Give it back to $st now" }) 34 80 472 22
    $rbHold = Add-DialogControl $dlg 'RadioButton' 'rbRepairHold' "Keep it for $st until they come in" 34 104 472 22
    $rbSpare = Add-DialogControl $dlg 'RadioButton' 'rbRepairSpare' 'Make it a spare' 34 128 472 22
    $rbDead = Add-DialogControl $dlg 'RadioButton' 'rbRepairDead' 'Can''t be repaired: decommission it' 14 158 492 22
    # The sub-choices sit in a panel of their own, so they are one group.
    $grp = New-Object System.Windows.Forms.Panel
    $grp.Location = New-Object System.Drawing.Point(0, 78); $grp.Size = New-Object System.Drawing.Size(520, 76)
    foreach ($c in @($rbBack, $rbHold, $rbSpare)) { $dlg.Controls.Remove($c); $c.Top -= 78; $grp.Controls.Add($c) }
    $dlg.Controls.Add($grp)
    if (-not $Repair.StudentId) { $rbBack.Enabled = $false; $rbHold.Enabled = $false; $rbSpare.Checked = $true }
    elseif ($Repair.State -eq 'Ready' -or $loan) { $rbBack.Checked = $true } else { $rbHold.Checked = $true }
    $rbFix.Checked = $true
    $rbFix.Tag = $grp; $rbDead.Tag = $grp
    $rbFix.Add_CheckedChanged({ $this.Tag.Enabled = $this.Checked })
    $null = Add-DialogControl $dlg 'Label' '' 'Note (optional): what was done, parts' 14 192 492 20
    $txt = Add-DialogControl $dlg 'TextBox' 'txtRepairNote' '' 14 214 492 60
    $txt.Multiline = $true; $txt.MaxLength = 200
    $ok = Add-DialogControl $dlg 'Button' 'btnRepairDone' 'Done' 306 294 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 414 294 92 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    try {
        $o = if ($Owner) { $Owner } else { $form }
        if ($dlg.ShowDialog($o) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        if ($rbDead.Checked) { return @{ Outcome = 'Decommissioned'; Then = ''; Note = $txt.Text.Trim() } }
        $then = if ($rbBack.Checked) { 'SwapBack' } elseif ($rbHold.Checked) { 'Hold' } else { 'Spare' }
        return @{ Outcome = 'Repaired'; Then = $then; Note = $txt.Text.Trim() }
    } finally { $dlg.Dispose() }
}

function Read-RepairLoaner($Repair, $Owner = $null) {
    # The loaner's asset tag, or $null.
    $sp = @(Get-SpareSuggestions)
    return (Read-Reason -Owner $(if ($Owner) { $Owner } else { $form }) -Title 'Hand out a loaner' -Button 'Hand out' `
        -Message "Lend $(Get-RepairStudentText $Repair) a device while $($Repair.AssetId) is in repair. Scan or type its asset tag.$(if ($sp.Count) { "`r`n`r`nSpares at the station are listed below." })" `
        -Suggestions $sp -Prompt 'Loaner asset tag')
}

function Read-RepairTicket($Repair, $Owner = $null) {
    return (Read-Reason -Owner $(if ($Owner) { $Owner } else { $form }) -Title 'Helpdesk ticket' -Button 'Save' `
        -Message "The helpdesk ticket number for the repair of $($Repair.AssetId). Digits only; empty clears it." `
        -Suggestions @($(if ($Repair.Ticket) { $Repair.Ticket })) -Prompt 'Ticket #')
}

# ---------------------------------------------------------------- what the buttons do

function Start-RepairFlow {
    # Asks, sends the device for repair, hands out a loaner if asked, tells
    # Google, and says so on the banner. Returns @{ Ok; Text; Kind }.
    param([string]$AssetId, [string]$StudentId = '', [string]$Problem = '', $Owner = $null)
    $d = Resolve-Device $AssetId
    if ($d.State -ne 'tagged') { return @{ Ok = $false; Text = "'$AssetId' is not a device this station tagged."; Kind = 'error' } }
    $a = $d.AssetId
    if (Get-OpenRepair $a) { return @{ Ok = $false; Text = "$a is already in repair."; Kind = 'warn' } }
    $sid = if ($script:IssuedByAsset.ContainsKey($a)) { [string]$script:IssuedByAsset[$a].StudentId } else { "$StudentId".Trim() }
    $st = if ($sid -and $script:Roster.ContainsKey($sid)) { "$($script:Roster[$sid]) ($sid)" } else { '' }
    $ans = Read-RepairStart -AssetId $a -StudentText $st -Problem $Problem -Owner $Owner
    if (-not $ans) { return @{ Ok = $false; Text = "$a was not sent for repair."; Kind = 'info' } }
    try { $r = Start-Repair -AssetId $a -Problem $ans.Problem -Ticket $ans.Ticket -StudentId $sid -Warranty:([bool]$ans.Warranty) }
    catch {
        Set-Status 'NOT SENT FOR REPAIR' "$($_.Exception.Message)" 'error'
        return @{ Ok = $false; Text = "$($_.Exception.Message)"; Kind = 'error' }
    }
    $text = $r.Text; $kind = 'ok'; $out = ''
    if ($ans.Warranty) { $text += ' Warranty repair, shipped out.'; if (${function:Request-SolarWindsSync}) { $text += (Request-SolarWindsSync @($a)) } }
    if ($ans.Loaner) {
        try { $l = Start-RepairLoaner -RepairId $r.Repair.Id -Loaner $ans.Loaner; $text += " Loaner: $($l.Text)"; $out = $l.AssetId }
        catch { $text += " NO LOANER handed out: $($_.Exception.Message)"; $kind = 'warn' }
    }
    $g = Invoke-GoogleAfterScan -CheckedIn @($r.CheckedIn) -HandedOut $out
    if ($g.Warn) { $kind = 'warn' }
    $text += $g.Text
    Set-Status "IN REPAIR $a" $text $kind
    Update-RepairsTab
    return @{ Ok = $true; Text = $text; Kind = $kind }
}

function Start-RepairLoanerFlow($Repair, $Owner = $null) {
    $v = Read-RepairLoaner $Repair $Owner
    if (-not "$v".Trim()) { return @{ Ok = $false; Text = 'No loaner was handed out.'; Kind = 'info' } }
    try { $l = Start-RepairLoaner -RepairId $Repair.Id -Loaner $v }
    catch { return @{ Ok = $false; Text = "NO LOANER handed out: $($_.Exception.Message)"; Kind = 'error' } }
    $g = Invoke-GoogleAfterScan -HandedOut $l.AssetId
    Set-Status "LOANER $($l.AssetId)" "$($l.Text)$($g.Text)" $(if ($g.Warn) { 'warn' } else { 'ok' })
    Update-RepairsTab
    return @{ Ok = $true; Text = "$($l.Text)$($g.Text)"; Kind = $(if ($g.Warn) { 'warn' } else { 'ok' }) }
}

function Complete-RepairFlow($Repair, $Owner = $null) {
    $ans = Read-RepairDone -Repair $Repair -Owner $Owner
    if (-not $ans) { return @{ Ok = $false; Text = 'Nothing changed.'; Kind = 'info' } }
    try { $x = Complete-Repair -RepairId $Repair.Id -Outcome $ans.Outcome -Then $ans.Then -Note $ans.Note }
    catch { Update-RepairsTab; return @{ Ok = $false; Text = "NOT DONE: $($_.Exception.Message)"; Kind = 'error' } }
    # Back from repair: SolarWinds hears its status, site and service date.
    if (${function:Request-SolarWindsSync}) { $x.Text += (Request-SolarWindsSync @($Repair.AssetId)) }
    return (Show-RepairResult $Repair.AssetId $x)
}

function Invoke-RepairSwapBackFlow([string]$RepairId) {
    $r = Get-RepairById $RepairId
    try { $x = Invoke-RepairSwapBack -RepairId $RepairId }
    catch { Set-Status 'NOT SWAPPED BACK' "$($_.Exception.Message)" 'error'; return @{ Ok = $false; Text = "NOT SWAPPED BACK: $($_.Exception.Message)"; Kind = 'error' } }
    # The repaired device back to its student, and the loaner back: both handled.
    if ($r -and ${function:Request-SolarWindsSync}) { $x.Text += (Request-SolarWindsSync @($r.AssetId, $r.Loaner)) }
    return (Show-RepairResult $(if ($r) { $r.AssetId } else { '' }) $x)
}

function Show-RepairResult([string]$AssetId, $X) {
    $g = Invoke-GoogleAfterScan -CheckedIn @($X.CheckedIn) -HandedOut ([string]$X.HandedOut)
    $kind = if ($g.Warn) { 'warn' } else { 'ok' }
    $main = if ($X.HandedOut) { "BACK TO STUDENT $AssetId" } else { "REPAIR $AssetId" }
    Set-Status $main "$($X.Text)$($g.Text)" $kind
    if ($X.HandedOut -and ${function:Show-HandOutActions}) { Set-BannerActions @(@{ Text = 'Student label'; Kind = 'label-again'; AssetId = $X.HandedOut }) }
    Update-RepairsTab
    return @{ Ok = $true; Text = "$($X.Text)$($g.Text)"; Kind = $kind }
}

# ---------------------------------------------------------------- Manage > Repairs

function Add-ManageRepairsTab($u) {
    # The Repairs tab, last; its parts go into $u (New-ManageWindow).
    $p = New-Object System.Windows.Forms.TabPage 'Repairs'
    $p.BackColor = [System.Drawing.Color]::White
    $u.Tabs.TabPages.Add($p)
    $null = New-ManLabel $p 'Scan a device to send for repair (Enter)' 10 10 300
    $scan = New-ManText $p 'txtRepairScan' 10 30 300 28 -MonoSize 12
    $go = New-ManButton $p 'btnRepairStart' 'Send for repair...' 318 29 150
    $all = New-Object System.Windows.Forms.CheckBox
    $all.Name = 'chkRepairsAll'; $all.Text = 'Show finished ones too'
    $all.Location = New-Object System.Drawing.Point(482, 34); $all.Size = New-Object System.Drawing.Size(180, 22)
    $p.Controls.Add($all)
    $cnt = New-ManLabel $p '' 670 36 190
    $cnt.Name = 'lblRepairsCount'
    $lv = New-ManList $p 'lvRepairs' 10 68 850 380 @('Asset', 80, 'Serial', 110, 'Student', 180, 'Problem', 160, 'Ticket', 70, 'Sent', 116, 'Days', 46, 'Loaner', 96, 'State', 110)
    $lv.MultiSelect = $false
    $bLoan = New-ManButton $p 'btnRepairLoaner' 'Hand out loaner...' 10 456 140
    $bDone = New-ManButton $p 'btnRepairDone' 'Back from repair...' 156 456 146
    $bSwap = New-ManButton $p 'btnRepairSwap' 'Swap back' 308 456 100
    $bTick = New-ManButton $p 'btnRepairTicket' 'Ticket #...' 414 456 96
    $bOpen = New-ManButton $p 'btnRepairOpen' 'Open in Device tab' 516 456 140
    $say = New-ManLabel $p '' 664 462 196
    $say.Name = 'lblRepairSay'
    $tip = New-Object System.Windows.Forms.ToolTip
    $tip.SetToolTip($bSwap, 'The repaired device back to its student: their loaner (if they have it) is checked in and their own device handed out.')
    $tip.SetToolTip($bDone, 'It came back: repaired (back to the student, kept for them, or a spare), or can''t be repaired.')
    if ($script:ThemeReady) {
        [AssetTagger.Skin]::List($lv, 28, 8, 0, $script:FontId)
        [AssetTagger.Skin]::Notice($say, 10)
    }
    if (${function:Enable-ListFill}) { Enable-ListFill $lv 3 0.7 }
    if (${function:Set-ListLinks}) { Set-ListLinks $lv @{ 0 = 'Device'; 1 = 'Device'; 2 = 'Student'; 7 = @('Device', '^[^()\s]+$') } }
    foreach ($k in @{ RepPage = $p; RepScan = $scan; RepStart = $go; RepAll = $all; RepCount = $cnt; RepList = $lv; RepLoaner = $bLoan; RepDone = $bDone
                      RepSwap = $bSwap; RepTicket = $bTick; RepOpen = $bOpen; RepSay = $say }.GetEnumerator()) { $u[$k.Key] = $k.Value }

    $u.RepNote = {
        param([string]$Text, [string]$Kind = '')
        $u = $script:ManUi; $t = $script:Theme
        $u.RepSay.ForeColor = if (-not $t) { [System.Drawing.SystemColors]::ControlText } else { switch ($Kind) { 'ok' { $t.Green } 'warn' { $t.Amber } 'error' { $t.Red } default { $t.Ink } } }
        $u.RepSay.Text = $Text
    }
    $u.RepFill = {
        $u = $script:ManUi
        $pick = if ($u.RepList.SelectedItems.Count) { [string]$u.RepList.SelectedItems[0].Tag } else { '' }
        $rows = @(if ($u.RepAll.Checked) { Get-Repairs -All | Where-Object { $_.Open -or (Get-RepairDays $_) -le 365 } } else { Get-Repairs })
        $u.RepList.BeginUpdate(); $u.RepList.Items.Clear()
        foreach ($r in $rows) {
            $c = @(Get-RepairCells $r)
            $it = New-Object System.Windows.Forms.ListViewItem([string]$c[0])
            for ($i = 1; $i -lt $c.Count; $i++) { [void]$it.SubItems.Add([string]$c[$i]) }
            $it.Tag = $r.Id; $it.Name = $r.StudentId
            if (-not $r.Open) { $it.ForeColor = [System.Drawing.Color]::FromArgb(120, 124, 130) }
            [void]$u.RepList.Items.Add($it)
            if ($r.Id -eq $pick) { $it.Selected = $true }
        }
        # Marked In repair with no repair record: listed too, in amber.
        $only = @(Get-StatusOnlyRepairs)
        foreach ($s in $only) {
            $sent = if ($s.At -and ${function:Format-LocalTime}) { Format-LocalTime $s.At } else { $s.At }
            $it = New-Object System.Windows.Forms.ListViewItem($s.AssetId)
            foreach ($v in @($s.Serial, '', "Marked In repair$(if ($s.Note) { ": $($s.Note)" }) (no repair record: scan it above to add one)", '', $sent, '', '', 'Status only')) { [void]$it.SubItems.Add([string]$v) }
            $it.Tag = "status:$($s.AssetId)"
            $it.ForeColor = [System.Drawing.Color]::FromArgb(150, 100, 0)
            [void]$u.RepList.Items.Add($it)
        }
        $u.RepList.EndUpdate()
        $open = @(Get-Repairs)
        $ready = @($open | Where-Object { $_.State -eq 'Ready' }).Count
        $loans = @($open | Where-Object { Test-LoanerOut $_ }).Count
        $u.RepCount.Text = if (-not $open.Count -and -not $only.Count) { 'No devices in repair.' } else { "$($open.Count + $only.Count) in repair$(if ($ready) { ", $ready ready" }); $loans loaner$(if ($loans -ne 1) { 's' }) out.$(if ($only.Count) { " $($only.Count) marked In repair with no repair record." })" }
        & $u.RepButtons
    }
    $u.RepPicked = {
        $u = $script:ManUi
        if (-not $u.RepList.SelectedItems.Count) { return $null }
        return (Get-RepairById ([string]$u.RepList.SelectedItems[0].Tag))
    }
    $u.RepButtons = {
        $u = $script:ManUi
        $r = & $u.RepPicked
        $open = [bool]($r -and $r.Open)
        $u.RepLoaner.Enabled = $open -and $r.StudentId -and -not (Test-LoanerOut $r)
        $u.RepDone.Enabled = $open
        $u.RepSwap.Enabled = $open -and $r.StudentId -and $r.State -eq 'Ready'
        $u.RepTicket.Enabled = $open
        $u.RepOpen.Enabled = [bool]$r
        # Office: IT finishes repairs and lends loaners from the loaner desk; this list is to look at.
        if (${function:Test-OfficeMode} -and (Test-OfficeMode)) { $u.RepDone.Enabled = $false; $u.RepSwap.Enabled = $false; $u.RepLoaner.Enabled = $false }
    }
    $u.RepRun = {
        # A button's flow, then the list again and its message.
        param([scriptblock]$Do)
        $u = $script:ManUi
        $x = & $Do
        & $u.RepFill
        if ($x) { & $u.RepNote ([string]$x.Text) ([string]$x.Kind) }
    }
    $u.DoRepStart = {
        $u = $script:ManUi
        $v = $u.RepScan.Text.Trim()
        if (-not $v) { & $u.RepNote 'Scan the device first.' 'warn'; $u.RepScan.Focus() | Out-Null; return }
        & $u.RepRun { Start-RepairFlow -AssetId $script:ManUi.RepScan.Text.Trim() -Owner $script:ManUi.Form }
        $u.RepScan.Clear(); $u.RepScan.Focus() | Out-Null
    }
    $scan.Add_KeyDown({ if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) { $_.SuppressKeyPress = $true; & $script:ManUi.DoRepStart } })
    $go.Add_Click({ & $script:ManUi.DoRepStart })
    $all.Add_CheckedChanged({ & $script:ManUi.RepFill })
    $lv.Add_SelectedIndexChanged({ & $script:ManUi.RepButtons })
    # The picked repair is kept in $script:RepCurrent for the flow.
    $bLoan.Add_Click({ $script:RepCurrent = & $script:ManUi.RepPicked; if ($script:RepCurrent) { & $script:ManUi.RepRun { Start-RepairLoanerFlow $script:RepCurrent $script:ManUi.Form } } })
    $bDone.Add_Click({ $script:RepCurrent = & $script:ManUi.RepPicked; if ($script:RepCurrent) { & $script:ManUi.RepRun { Complete-RepairFlow $script:RepCurrent $script:ManUi.Form } } })
    $bSwap.Add_Click({ $script:RepCurrent = & $script:ManUi.RepPicked; if ($script:RepCurrent) { & $script:ManUi.RepRun { Invoke-RepairSwapBackFlow $script:RepCurrent.Id } } })
    $bTick.Add_Click({
        $u = $script:ManUi; $r = & $u.RepPicked
        if (-not $r) { return }
        $t = Read-RepairTicket $r $u.Form
        if ($null -eq $t) { return }
        try { $tk = Set-RepairTicket $r.Id $t; & $u.RepFill; & $u.RepNote $(if ($tk) { "Ticket #$tk saved." } else { 'Ticket cleared.' }) 'ok' }
        catch { & $u.RepNote "$($_.Exception.Message)" 'error' }
    })
    $bOpen.Add_Click({ $r = & $script:ManUi.RepPicked; if ($r) { Show-ManageTarget $script:ManUi 'Device' $r.AssetId } })
    $lv.Add_DoubleClick({ $r = & $script:ManUi.RepPicked; if ($r) { Show-ManageTarget $script:ManUi 'Device' $r.AssetId } })
    $p.Tag = $u
    $p.Add_Resize({ Set-RepairsLayout $this.Tag })
    $u.Tabs.Add_SelectedIndexChanged({ $u = $script:ManUi; if ($u -and $u.RepPage -and $u.Tabs.SelectedTab -eq $u.RepPage) { & $u.RepFill } })
}

function Set-RepairsLayout($u = $script:ManUi) {
    if (-not $u -or -not $u.RepPage) { return }
    $sz = $u.RepPage.ClientSize
    $W = [Math]::Max(866, $sz.Width); $H = [Math]::Max(520, $sz.Height)
    $u.RepList.SetBounds(10, 68, $W - 20, $H - 68 - 52)
    $y = $H - 44
    foreach ($b in @($u.RepLoaner, $u.RepDone, $u.RepSwap, $u.RepTicket, $u.RepOpen)) { $b.Top = $y }
    $u.RepSay.SetBounds(664, $y + 6, [Math]::Max(196, $W - 674), $u.RepSay.Height)
    $u.RepCount.Width = [Math]::Max(190, $W - 680)
}

function Update-RepairsTab {
    # After a change made elsewhere (the banner, the list's menu).
    foreach ($u in @($script:ManageHost, $script:ManUi)) {
        if ($u -and $u.RepFill) { $keep = $script:ManUi; $script:ManUi = $u; try { & $u.RepFill } catch { } finally { $script:ManUi = $keep } }
    }
}
