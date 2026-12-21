#requires -Version 5.1
# Sign-in for changes, Office mode, and the shared Google Sheet.
#
# Sign-in: with RequireSignIn on (the default), nothing is changed or recorded
# until someone signs in with Google (Setup > Google sign-in..., or the
# "Not signed in" item at the right of the menu bar). Their Google account goes
# in every record's Operator column ($script:OperatorName, 17-Google.ps1).
# Looking things up never needs a sign-in. Add-LogLines (02-Records.ps1) refuses
# to write without one; the scan box says so before it does anything.
#
# Office mode (StationMode = 'Office', Setup > Station settings > Office and
# sharing): the front office's view. Tagging, imports, restores, the Fix menu
# and the Google / Jamf / SolarWinds set-up are hidden; the Google sign-in asks
# only who it is and for the shared Sheet (a standard account, no Admin
# access). Leaving Office mode can need a PIN (only its SHA-256 is saved).
#
# The shared Sheet (SharedSheetId, SharedSheetSync): one Google Sheet both
# stations share, so they keep one set of records without a network share.
#   - Shared records (Get-SheetLogFiles) are append-only logs. Each new row is
#     queued (data\sheet-outbox.csv) and sent to the tab of the same name; rows
#     the other station sent are added to the local file. A row is never edited
#     or deleted in the Sheet, so two stations can't overwrite each other.
#     Each row carries a Key (a hash of the row) so it is only ever added once.
#   - Whole lists (Get-SheetListFiles: students, staff, carts) go as a whole:
#     the tab is replaced by the newer copy; tab _files says which is newest.
#   - Every SheetSyncSeconds, when the station is idle, it sends what's queued
#     and reads what's new. Offline: rows wait in the outbox.
#   - Nothing from Google, Jamf or SolarWinds is shared (each station's own),
#     and sign-ins never leave the PC.

$script:SheetApiRoot = 'https://sheets.googleapis.com/v4/spreadsheets'
$script:SheetStatePath = Join-Path (Split-Path -Parent $script:AssignPath) 'sheet-sync.json'
$script:SheetOutboxPath = Join-Path (Split-Path -Parent $script:AssignPath) 'sheet-outbox.csv'
$script:SheetKeysPath = Join-Path (Split-Path -Parent $script:AssignPath) 'sheet-keys.txt'
$script:SheetApplying = $false
$script:SheetKeys = $null       # HashSet of row keys this station has (sent or added)
$script:SheetReadMe = @(
    'ATS shared log'
    'This Google Sheet is the shared database for ATS (Asset Tagging Station), used by IT and the main office to track Chromebooks, loaners and repairs.'
    'ATS writes to it automatically. Everything except this tab is encrypted and can only be read inside ATS.'
    'Please don''t edit, sort, delete or move anything here: changed rows are rejected, and deleting them can lose records.'
    'Questions or access requests: contact IT.'
)
$script:SheetStatus = @{ LastUtc = $null; Error = ''; In = 0; Out = 0; Busy = $false; Bad = 0; HoldUntil = $null; HoldMinutes = 0 }
$script:RequireSignIn = [bool]$cfg.RequireSignIn

# ---------------------------------------------------------------- sign-in gate
function Test-CanChange {
    # Whether this station may change or record anything now.
    return ((-not $script:RequireSignIn) -or [bool]$script:OperatorEmail)
}

function Assert-CanChange {
    if (-not (Test-CanChange)) { throw 'Sign in first: this station records who makes each change. Click "Not signed in" at the top right (or Setup > Google sign-in...) and sign in with your Google account. Nothing was changed.' }
}

function Test-ScanAllowed {
    # The scan box: every scan mode changes something.
    if (Test-CanChange) { return $true }
    Set-Status 'SIGN IN FIRST' 'This station records who makes each change. Click "Not signed in" at the top right and sign in with your Google account. Nothing was done.' 'warn'
    return $false
}

# ---------------------------------------------------------------- Office mode
# Office mode keeps only what the loaner desk needs; every other item on these
# menus is hidden and disabled (so its shortcut key does nothing either).
$script:OfficeAllowed = @{
    File    = @('Back up now', 'Open the station folder', 'Exit')
    Setup   = @('Google sign-in...', 'Station settings...')
    Reports = @('Loaners...', 'Daily activity...')
}
$script:OfficeMenuHid = New-Object System.Collections.ArrayList

function Get-PinHash([string]$Pin) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("ATS-office|$Pin")))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Update-OfficeView {
    # Shows or hides the admin features for the station mode.
    $office = Test-OfficeMode
    $menus = @{ File = $mnuFile; Setup = $mnuSetup; Reports = $mnuReports }
    if ($office) {
        foreach ($k in $menus.Keys) {
            $m = $menus[$k]; if (-not $m) { continue }
            foreach ($it in @($m.DropDownItems)) {
                if ($it -is [System.Windows.Forms.ToolStripSeparator] -or $script:OfficeAllowed[$k] -notcontains [string]$it.Text) {
                    if ($it.Visible -or $it.Available) { [void]$script:OfficeMenuHid.Add(@{ Item = $it; Enabled = $it.Enabled }) }
                    $it.Visible = $false; $it.Enabled = $false
                }
            }
        }
    } else {
        # Back to Full: only what Office hid comes back, as it was.
        foreach ($h in @($script:OfficeMenuHid)) { $h.Item.Visible = $true; $h.Item.Enabled = [bool]$h.Enabled }
        $script:OfficeMenuHid.Clear()
    }
    if ($mnuFix) { $mnuFix.Visible = -not $office }
    if ($miRefreshGoogle) { $miRefreshGoogle.Visible = -not $office }
    if ($script:miRefreshGoogleSync) { $script:miRefreshGoogleSync.Visible = -not $office }
    foreach ($b in @($script:ModeButtons)) { if ([string]$b.Tag -eq 'Tag' -and $office) { $b.Visible = $false } }
    if ($office -and $script:ScanMode -eq 'Tag' -and ${function:Set-ScanMode}) { Set-ScanMode 'HandOut' -Quiet }
    if ($form) { $form.Text = if ($office) { 'Asset Tagging Station - Office' } else { 'Asset Tagging Station' } }
    # The loaner desk takes the place of Hand out, Check in and Manage.
    foreach ($b in @($script:ModeButtons)) { if ([string]$b.Tag -in 'HandOut', 'CheckIn') { $b.Visible = -not $office } }
    if ($btnManage) { $btnManage.Visible = -not $office }
    foreach ($b in @($script:OfficeButtons)) { $b.Visible = $office }
    # Tech-only controls and label printing: hidden in Office, back in Full.
    if ($office) {
        Hide-OfficeExtras
        # Chromebooks only: the work type is fixed to the Google (Chromebook) type.
        if (${function:Set-WorkType} -and ${function:Test-GoogleType} -and -not (Test-GoogleType $script:WorkType)) {
            $cb = @(Get-DeviceTypes | Where-Object { Test-GoogleType $_ } | Select-Object -First 1)
            if ($cb.Count) { Set-WorkType $cb[0] -Quiet }
        }
    }
    elseif ($script:OfficeExtrasHidden) {
        foreach ($c in @($lblWork, $cboWork, $lblCount, $lblProfile, $cmbProfile, $lblPrinter, $cmbPrinter, $lblPrintState) + @($script:ActionButtons)) { if ($c) { $c.Visible = $true } }
        foreach ($fn in 'Update-TopRowBoxes', 'Update-AveryUi', 'Sync-MainPreviewVisible') { if (Get-Command $fn -ErrorAction SilentlyContinue) { try { & $fn } catch { } } }
    }
    $script:OfficeExtrasHidden = $office
    # The list: loaners and repairs only in Office (Build-PoolView).
    if ($lvPool -and ${function:Build-PoolView} -and $script:DeskListWas -ne $office) { $script:DeskListWas = $office; try { Build-PoolView } catch { } }
}

function Get-OfficeExtras {
    # The main window's tech-only controls: tagging, hand-out options, and
    # everything to do with printing labels. Hidden in Office mode.
    return @(@($lblWork, $cboWork, $lblBatch, $txtBatch, $chkBulkSwap, $chkStudentLabel, $chkUpdateGoogle, $lblCount,
        $lblProfile, $cmbProfile, $lblPrinter, $cmbPrinter, $lblTemplate, $btnStart, $btnSheet, $pvMain, $lblPrintState) + @($script:ActionButtons)) | Where-Object { $_ }
}

function Hide-OfficeExtras {
    if (-not (Test-OfficeMode)) { return }
    foreach ($c in (Get-OfficeExtras)) { $c.Visible = $false }
}

function Set-OfficeManage($u) {
    # Office: Manage shows only Repairs (no device admin: reassign, disable,
    # deprovision, recycle, collection, audit, tag new). Full: everything back.
    if (-not $u -or -not $u.Tabs) { return }
    $office = Test-OfficeMode
    if ($null -eq $u.AllTabs) { $u.AllTabs = @($u.Tabs.TabPages) }
    $want = @($u.AllTabs | Where-Object { -not $office -or $_.Text -eq 'Repairs' })
    $have = @($u.Tabs.TabPages)
    if ((@($want) -join '|') -ne (@($have) -join '|') -or $want.Count -ne $have.Count) {
        $u.Tabs.TabPages.Clear()
        foreach ($p in $want) { [void]$u.Tabs.TabPages.Add($p) }
    }
    foreach ($b in @($u.TagNew, $u.Recycle, $u.AuditAll, $u.Collect)) { if ($b) { $b.Visible = -not $office } }
}

function Get-OverdueAlertLoans {
    # The overdue loaners this station is told about: at the front office, the
    # ones the signed-in user lent or handed back; at IT's station, all of them.
    $me = "$($script:OperatorName)"
    $all = @($script:LoanByAsset.Values | Where-Object { Test-LoanOverdue $_ })
    if (-not (Test-OfficeMode)) { return @($all) }
    return @($all | Where-Object { "$($_.By)" -eq $me -or "$($_.DueBy)" -eq $me })
}

function Show-OverdueAlert {
    # The banner says so once a day, and again when the count changes; not
    # while a student or a loaner is held.
    param([switch]$Force)
    if ($script:PendingStudent -or $script:OfficeLoanHold -or $script:ManageOn) { return }
    $o = @(Get-OverdueAlertLoans)
    $key = "$((Get-Date).ToString('yyyy-MM-dd'))|$($o.Count)|$($script:OperatorName)"
    if (-not $o.Count -or (-not $Force -and $script:OverdueShown -eq $key)) { return }
    $script:OverdueShown = $key
    $ids = @($o | ForEach-Object { $_.AssetId } | Sort-Object)
    $who = if (Test-OfficeMode) { 'you lent' } else { 'in the building' }
    Set-Status "$($o.Count) OVERDUE LOANER$(if ($o.Count -ne 1) { 'S' })" "Loaners $who that are overdue: $($ids -join ', '). Open Loaners to see who has them." 'error'
    Set-BannerActions @(@{ Text = 'Loaners...'; Kind = 'loaners'; AssetId = $ids[0] })
}

function Get-OfficeDeskText {
    return 'Lend: scan the student''s card, then a loaner. Return: scan the loaner on its own. Broken device: scan it to mark it In repair.'
}

# A loaner scanned for a student at the desk is held until their device that
# needs repair is scanned (it goes In repair) or Skip says they have none.
$script:OfficeLoanHold = $null
$script:OfficeLoanerFirst = $null
$script:DeskView = 'loaners'

function Show-OfficeLoaners {
    # Office: the Loaners button and banner action. The main list shows the
    # loaners (who has each, and the due date) and repairs; lend and return
    # with the scan box.
    if ($script:ManageOn -and ${function:Exit-ManageMode}) { Exit-ManageMode }
    $script:DeskView = 'loaners'
    Set-ScanMode 'HandOut' -Quiet
    if (${function:Build-PoolView}) { Build-PoolView }
    $rows = if (${function:Get-LoanerRows}) { @(Get-LoanerRows) } else { @() }
    $c = if ($rows.Count -and ${function:Get-LoanerCounts}) { (Format-LoanerCounts (Get-LoanerCounts $rows)['All schools']) + '.' } else { 'No loaners yet.' }
    Set-Status 'LOANERS' "$c To lend: scan the loaner, then the student (or the student, then the loaner). To take one back: scan it." 'info'
}

function Show-OfficeMissing {
    # Office: the Missing button. The main list shows the devices marked
    # missing/misplaced (50-Missing.ps1; still assigned and on in Google), not
    # lost or stolen ones. Loaners goes back to the loaners.
    if ($script:ManageOn -and ${function:Exit-ManageMode}) { Exit-ManageMode }
    $script:DeskView = 'missing'
    Set-ScanMode 'HandOut' -Quiet
    if (${function:Build-PoolView}) { Build-PoolView }
    $n = if ($script:MissingByAsset) { $script:MissingByAsset.Count } else { 0 }
    Set-Status 'MISSING DEVICES' "$(if ($n) { "$n device$(if ($n -ne 1) { 's' }) marked missing (misplaced), shown below." } else { 'No device is marked missing.' }) Scan one that turns up to mark it found. Click Loaners to go back to the loaners." 'info'
}

function Start-OfficeLoanHold([string]$AssetId, [string]$StudentId, $Due = $null, [switch]$OneTime, [string]$OnceWhy = '') {
    $s = Find-Student $StudentId
    $why = ''
    if (-not $s) { $why = "'$StudentId' is not a student in the roster." }
    elseif (@(Get-StudentLoans $s.Id).Count) { $why = "$(Format-Student $s) already has a loaner. Check it in first." }
    elseif (Get-DeviceCondition $AssetId) { $why = "$AssetId is $(Format-DeviceCondition (Get-DeviceCondition $AssetId)): it can't be lent." }
    Clear-PendingStudent
    if ($why) { Set-Status 'LOANER NOT LENT' $why 'error'; return }
    $script:OfficeLoanHold = @{ Loaner = $AssetId; StudentId = $s.Id; Name = $s.Name; At = Get-Date; Due = $Due; OneTime = [bool]$OneTime; Why = "$OnceWhy".Trim() }
    $own = @(Get-StudentDevices $s.Id)
    $hint = if ($own.Count) { " (theirs: $($own -join ', '))" } else { '' }
    Set-Status "LOANER $AssetId FOR $($s.Name)" "Now scan $($s.Name)'s device that needs repair$hint - it is marked In repair. No device with them (lost, at home)? Click Skip (no device). Esc cancels." 'info'
    Set-BannerActions @(@{ Text = 'Skip (no device)'; Kind = 'officeskip'; AssetId = $AssetId })
}

function Complete-OfficeLoan {
    # Lends the held loaner: -RepairId the device just sent for repair, or -NoDevice.
    param([string]$RepairId = '', [switch]$NoDevice)
    $h = $script:OfficeLoanHold
    if (-not $h) { return }
    $script:OfficeLoanHold = $null
    $note = if ($RepairId) { "for $RepairId in repair" } else { 'no device turned in (missing)' }
    # No device turned in: theirs is missing (50-Missing.ps1), still with them and on in Google.
    if (-not $RepairId -and ${function:Set-DeviceMissing}) { foreach ($own in @(Get-StudentDevices $h.StudentId)) { if (-not (Get-DeviceMissing $own)) { try { $null = Set-DeviceMissing -AssetId $own -Note "not turned in at the loaner desk; loaner $($h.Loaner) lent" } catch { } } } }
    try {
        # For a repair: open-ended (due once the repaired device is back with
        # the student). No device turned in: due in 3 days. A due date picked
        # in the Loaners window wins.
        $due = if ($null -ne $h.Due) { $h.Due } elseif ($RepairId) { $null } else { (Get-Date).AddDays(3) }
        $r = Invoke-Lend -AssetId $h.Loaner -StudentId $h.StudentId -Note $note -Due $due -OneTime:([bool]$h.OneTime) -Why "$($h.Why)"
        $pre = if ($RepairId) { "$RepairId is In repair. " } else { 'No device turned in (noted on the loan). ' }
        Set-Status $r.Main "$pre$($r.Sub)" $r.Kind
    } catch { Set-Status 'LOANER NOT LENT' "$($_.Exception.Message)" 'error' }
    if ($RepairId -and $lvPool) { try { Build-PoolView } catch { } }
}

function Invoke-OfficeDeviceScan([string]$Value) {
    # Office mode: a device that isn't a loaner is sent for repair (the repair
    # window asks first, and can lend a loaner). $true when it handled the scan.
    if (-not (Test-OfficeMode)) { return $false }
    $d = Resolve-Device $Value
    if ($d.State -ne 'tagged') { return $false }
    $a = $d.AssetId
    if (${function:Select-DeviceRow}) { try { Select-DeviceRow $a } catch { } }
    $sid = ''
    if ($script:PendingStudent) { $sid = [string]$script:PendingStudent.Id }
    $held = if ($script:IssuedByAsset.ContainsKey($a)) { [string]$script:IssuedByAsset[$a].StudentId } else { '' }
    # A loaner is held: this is the device it replaces - In repair, then lent.
    $h = $script:OfficeLoanHold
    if ($h) {
        if ($held -and $held -ne $h.StudentId) { Set-Status 'NOT THEIR DEVICE' "$a is handed out to someone else, not $($h.Name). Scan their own device, or click Skip (no device)." 'warn'; Set-BannerActions @(@{ Text = 'Skip (no device)'; Kind = 'officeskip'; AssetId = $h.Loaner }); return $true }
        if (-not (Get-OpenRepair $a)) {
            try { $null = Start-Repair -AssetId $a -Problem "Brought to the office; loaner $($h.Loaner) lent" -StudentId $h.StudentId }
            catch { Set-Status 'NOT SENT FOR REPAIR' "$($_.Exception.Message) The loaner is still held: scan another device, or click Skip (no device)." 'error'; Set-BannerActions @(@{ Text = 'Skip (no device)'; Kind = 'officeskip'; AssetId = $h.Loaner }); return $true }
        }
        Complete-OfficeLoan -RepairId $a
        return $true
    }
    if ($sid -and $held -and $held -ne $sid) {
        Set-Status 'NOT THEIR DEVICE' "$a is handed out to someone else, not the student you scanned. Nothing was done. Scan the student's own device, or a loaner." 'warn'
        if (${function:Clear-PendingStudent}) { Clear-PendingStudent }
        return $true
    }
    # A student held and a spare scanned (not a loaner, nobody's device): it
    # can be lent this once, with a reason. The student stays held.
    if ($sid -and -not $held -and -not (Get-OpenRepair $a) -and ${function:Test-OneTimeLoaner} -and -not (Test-LoanerDevice $a) -and -not (Test-OneTimeLoaner $a)) {
        Set-Status "$a IS NOT A LOANER" "$a is a spare, not in the loaner pool. To lend it to this student once anyway, click Lend once... and type why (IT sees it marked one-time). Or scan a loaner. Esc cancels." 'warn'
        Set-BannerActions @(@{ Text = 'Lend once...'; Kind = 'officeonce'; AssetId = $a })
        return $true
    }
    # Repaired and kept for its student (IT's Back from repair > Hold): handed
    # back now. Their loaner is due from this moment: collect it.
    $op = if (${function:Get-OpenRepair}) { Get-OpenRepair $a } else { $null }
    if ($op -and $op.State -eq 'Ready' -and $op.StudentId) {
        if (${function:Clear-PendingStudent}) { Clear-PendingStudent }
        try { $x = Invoke-RepairSwapBack -RepairId $op.Id -Note 'handed back at the front office' }
        catch { Set-Status 'NOT HANDED BACK' "$($_.Exception.Message)" 'error'; return $true }
        $due = @(foreach ($l in @(Get-StudentLoans $op.StudentId)) { $null = Set-LoanDue -AssetId $l.AssetId -Note "$a handed back"; $l.AssetId })
        if ($due.Count) {
            Set-Status "COLLECT LOANER $($due -join ', ')" "$a is back with its student. Their loaner $($due -join ', ') is due now: scan it to check it in. Not scanned in, it shows as overdue." 'warn'
            Set-BannerActions @(@{ Text = 'Loaners...'; Kind = 'loaners'; AssetId = $due[0] })
        } else { Set-Status "BACK TO STUDENT $a" "$a is handed back to its student. They have no loaner to return." 'ok' }
        if ($lvPool) { try { Build-PoolView } catch { } }
        return $true
    }
    if ($op) {
        Set-Status "IN REPAIR $a" "$a is already in repair. IT marks it repaired and brings it back to the office." 'info'
        if (${function:Clear-PendingStudent}) { Clear-PendingStudent }
        return $true
    }
    # One scan: In repair. The problem itself goes in the teacher's ticket.
    if (${function:Clear-PendingStudent}) { Clear-PendingStudent }
    $who = if ($sid) { $sid } else { $held }
    try {
        $null = Start-Repair -AssetId $a -Problem 'Brought to the office (see the ticket)' -StudentId $who
        Set-Status "IN REPAIR $a" "$a is marked In repair$(if ($who) { ', checked in from its student' }). The problem is reported through the ticket. To lend a loaner for it, scan the student's card, then a loaner, then this device." 'ok'
        if ($lvPool) { try { Build-PoolView } catch { } }
    } catch { Set-Status 'NOT SENT FOR REPAIR' "$($_.Exception.Message)" 'error' }
    return $true
}

# The loaner desk's buttons (Office mode), where Hand out and Check in were.
$script:OfficeButtons = @()
if ($form -and -not $script:OfficeButtonsMade) {
    $script:OfficeButtonsMade = $true
    foreach ($m in @(@('Loaners', 'loaners', 20, 112), @('Repairs', 'repairs', 138, 92), @('Missing', 'missing', 236, 92))) {
        $b = New-Object System.Windows.Forms.Button
        $b.Name = "btnOffice$($m[1])"; $b.Text = $m[0]; $b.Tag = $m[1]
        # Level with Hand out (moved down under the menu bar by then).
        $top = if (@($script:ModeButtons).Count) { @($script:ModeButtons | Where-Object { [string]$_.Tag -eq 'HandOut' })[0].Top } else { 10 }
        $b.Location = New-Object System.Drawing.Point($m[2], $top); $b.Size = New-Object System.Drawing.Size($m[3], 30)
        $b.FlatStyle = 'Flat'; $b.TabStop = $false; $b.Visible = $false
        if ($script:FontSemibold) { $b.Font = $script:FontSemibold }
        $b.Add_Click({
            switch ([string]$this.Tag) {
                'repairs' { Enter-ManageMode -Tab 'Repairs' }
                # One loaner window: the pool, who has each and since when; lend and return there.
                # Loaners: the main list (only loaners and repairs) and the scan box; no window.
                'loaners' { Show-OfficeLoaners }
                'missing' { Show-OfficeMissing }
            }
            Reset-Input
        })
        $form.Controls.Add($b); $b.BringToFront()
        $script:OfficeButtons += $b
    }
}

# ---------------------------------------------------------------- sign-in item
function Update-SignInState {
    # The item at the right of the menu bar: who is signed in, and the Sheet.
    if (-not $script:miSignIn) { return }
    if ($script:OperatorEmail) {
        $script:miSignIn.Text = "Signed in: $script:OperatorEmail"
        $script:miSignIn.ForeColor = [System.Drawing.Color]::Black
    } else {
        $script:miSignIn.Text = if ($script:RequireSignIn) { 'Not signed in - sign in to make changes' } else { 'Not signed in' }
        $script:miSignIn.ForeColor = [System.Drawing.Color]::FromArgb(180, 60, 0)
    }
    if ($script:miSheetState) { $script:miSheetState.Text = Get-SheetStatusText }
    if ($script:miSignOut) { $script:miSignOut.Enabled = [bool]$script:OperatorEmail }
    if ($script:miSyncNow) { $script:miSyncNow.Enabled = (Test-SheetReady) }
}

# ---------------------------------------------------------------- shared Sheet
function Get-SheetLogFiles {
    # Tab name -> local file, for the shared append-only records.
    $o = [ordered]@{}
    $all = [ordered]@{
        'assignments' = $script:AssignPath; 'issues' = $script:IssuePath; 'device-status' = $script:ConditionPath
        'device-places' = $script:PlacesPath; 'device-staging' = $script:StagingPath; 'device-types' = $script:DeviceTypesPath
        'repairs' = $script:RepairsPath; 'loans' = $script:LoansPath; 'loaner-pool' = $script:LoanerPoolPath; 'missing' = $script:MissingPath
        'no-device' = $script:NoDevicePath; 'maintenance' = $script:MaintenancePath; 'maintenance-tickets' = $script:MaintenanceTicketsPath
        'return-reasons' = $script:ReturnReasonsPath; 'imports' = $script:ImportLogPath; 'cart-log' = $script:CartLogPath
        'cart-audits' = $script:CartAuditsPath; 'old-list' = $script:OldListPath
    }
    foreach ($k in $all.Keys) { if ("$($all[$k])") { $o[$k] = [string]$all[$k] } }
    return $o
}

function Get-SheetListFiles {
    # Tab name -> local file, for lists shared whole (the newer copy wins).
    $o = [ordered]@{}
    $all = [ordered]@{ 'students' = $script:StudentsPath; 'staff' = $script:StaffPath; 'carts' = $script:CartsPath; 'office-chromebooks' = $script:OfficeDevicesPath; 'email-settings' = $script:EmailSettingsPath }
    foreach ($k in $all.Keys) { if ("$($all[$k])") { $o[$k] = [string]$all[$k] } }
    return $o
}

# The office school's Chromebooks (OfficeSchoolOus and the OUs under them), from
# IT's saved copy of Google's list, device fields only (no recent user). IT's
# station writes data\office-devices.csv before each sync; the Sheet shares it
# whole; an Office station uses it as its saved copy of Google's list.
$script:OfficeDevicesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'office-devices.csv'
$script:OfficeDeviceColumns = @('DeviceId', 'Serial', 'AssetId', 'Location', 'User', 'OU', 'Status', 'Model', 'OsVersion', 'AutoUpdateThrough', 'LastSync', 'Enrolled', 'BootMode', 'UpdateState')

function Get-OfficeOus { return @(@($cfg.OfficeSchoolOus) | ForEach-Object { "$_".Trim().TrimEnd('/') } | Where-Object { $_ }) }

function Test-OfficeOu([string]$Ou, $Roots = (Get-OfficeOus)) {
    # $Ou is one of the office's OUs or under one (none picked: nothing is).
    $o = "$Ou".Trim()
    foreach ($r in @($Roots)) {
        $r = "$r".Trim().TrimEnd('/'); if (-not $r) { continue }
        if ($o -ieq $r -or $o.StartsWith("$r/", [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Get-DeviceOuChoices {
    # Every Chromebook OU in the saved copy of Google's list, plus the ones picked.
    $set = New-Object 'System.Collections.Generic.SortedSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    if ([IO.File]::Exists($script:GoogleDevicesPath)) { foreach ($r in @(Import-Csv -LiteralPath $script:GoogleDevicesPath)) { if ("$($r.OU)".Trim()) { [void]$set.Add("$($r.OU)".Trim()) } } }
    foreach ($o in (Get-OfficeOus)) { [void]$set.Add($o) }
    return @($set)
}

function Update-OfficeDevices {
    # IT's station: writes office-devices.csv when it would change. Returns the count.
    if ((Test-OfficeMode) -or -not @(Get-OfficeOus).Count -or -not [IO.File]::Exists($script:GoogleDevicesPath)) { return 0 }
    $rows = @(Import-Csv -LiteralPath $script:GoogleDevicesPath | Where-Object { Test-OfficeOu $_.OU })
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add(($script:OfficeDeviceColumns -join ','))
    foreach ($r in ($rows | Sort-Object Serial)) { [void]$lines.Add((@(foreach ($c in $script:OfficeDeviceColumns) { ConvertTo-CsvField "$($r.$c)" }) -join ',')) }
    $new = ($lines -join "`r`n")
    $old = if ([IO.File]::Exists($script:OfficeDevicesPath)) { ([IO.File]::ReadAllText($script:OfficeDevicesPath)).TrimEnd("`r", "`n").TrimStart([char]0xFEFF) } else { '' }
    if ($new -ne $old) { Write-TextFileAtomic -Path $script:OfficeDevicesPath -Lines @($lines) }
    return $rows.Count
}

function Test-LoanerOuPath([string]$Ou) {
    # A Google OU that holds loaners: the Loaner OU picked in Station settings
    # > Loaners, or one inside it. Nothing else (no loaner OU: none).
    $o = "$Ou".Trim().TrimEnd('/')
    $l = "$($cfg.LoanerOu)".Trim().TrimEnd('/')
    if (-not $o -or -not $l) { return $false }
    return ($o -ieq $l -or $o.StartsWith("$l/", [StringComparison]::OrdinalIgnoreCase))
}

function Sync-LoanerOuPool {
    # IT's station: Chromebooks in a loaner OU in Google join the loaner pool
    # (added to the station first if need be). Only free, in-service devices;
    # one taken out of the pool here is left out. Returns the asset IDs added.
    $added = New-Object System.Collections.ArrayList
    if ((Test-OfficeMode) -or -not [IO.File]::Exists($script:GoogleDevicesPath) -or -not ${function:Add-LoanerToPool}) { return @() }
    $removed = @{}
    if ([IO.File]::Exists($script:LoanerPoolPath)) { foreach ($r in @(Import-CsvFile $script:LoanerPoolPath)) { if ("$($r.Action)" -eq 'Removed') { $removed["$($r.AssetID)"] = $true } } }
    foreach ($g in @(Import-Csv -LiteralPath $script:GoogleDevicesPath | Where-Object { Test-LoanerOuPath $_.OU })) {
        $sn = Get-CleanSerial "$($g.Serial)"
        if (-not $sn) { continue }
        $a = if ($script:AssignedBySerial.ContainsKey($sn)) { [string]$script:AssignedBySerial[$sn] } else { '' }
        if (-not $a) {
            $ga = "$($g.AssetId)".Trim()
            if (-not $ga -or $script:AssignedById.ContainsKey($ga)) { continue }
            try { $a = Add-WorkspaceDevice $g 'in a loaner OU' } catch { continue }
        }
        if ($removed.ContainsKey($a) -or (Test-LoanerDevice $a) -or $script:IssuedByAsset.ContainsKey($a) -or (Get-DeviceCondition $a)) { continue }
        if ($script:CartByAsset -and $script:CartByAsset.ContainsKey($a)) { continue }
        try { $null = Add-LoanerToPool -AssetId $a -Note "in $("$($g.OU)".Trim()) in Google" -NoGoogle; [void]$added.Add($a) } catch { }
    }
    return @($added)
}

function Use-OfficeDevices {
    # Office station: the shared list becomes its saved copy of Google's list.
    if (-not (Test-OfficeMode) -or -not [IO.File]::Exists($script:OfficeDevicesPath)) { return }
    $a = [IO.File]::ReadAllBytes($script:OfficeDevicesPath)
    $b = if ([IO.File]::Exists($script:GoogleDevicesPath)) { [IO.File]::ReadAllBytes($script:GoogleDevicesPath) } else { $null }
    if ($b -and [Convert]::ToBase64String($a) -eq [Convert]::ToBase64String($b)) { return }
    [IO.File]::Copy($script:OfficeDevicesPath, $script:GoogleDevicesPath, $true)
}

function Get-SheetTabForPath([string]$Path) {
    if (-not $Path) { return '' }
    try { $full = [IO.Path]::GetFullPath($Path) } catch { return '' }
    $logs = Get-SheetLogFiles
    foreach ($k in $logs.Keys) { try { if ([IO.Path]::GetFullPath($logs[$k]) -ieq $full) { return $k } } catch { } }
    return ''
}

function ConvertTo-SheetId([string]$Text) {
    # A Sheet's link or ID -> its ID ('' if neither).
    $t = "$Text".Trim()
    if ($t -match '/spreadsheets/d/([A-Za-z0-9_-]{20,})') { return $Matches[1] }
    if ($t -match '^[A-Za-z0-9_-]{20,}$') { return $t }
    return ''
}

function Test-SheetOn { return ([bool]$cfg.SharedSheetSync -and [bool]"$($cfg.SharedSheetId)") }

function Test-SheetScope {
    $s = Read-GoogleSignIn
    return [bool]($s -and (" $($s.Scope) " -match '/auth/spreadsheets\s'))
}

function Test-SheetReady { return ((Test-SheetOn) -and [bool]$script:OperatorEmail -and (Test-SheetScope) -and [bool](Get-SheetCipherKey)) }

function Get-SheetKey([string]$Line, [int]$N = 1) {
    # -N: the Nth identical row in the same file (each still goes once).
    # A keyed hash (HMAC) of the row, so the Key says nothing about the row
    # to someone without the passphrase.
    $k = Get-SheetCipherKey
    if (-not $k) { return '' }
    $h = New-Object System.Security.Cryptography.HMACSHA256 (, [byte[]]$k[32..63])
    try { return ([BitConverter]::ToString($h.ComputeHash([Text.Encoding]::UTF8.GetBytes($(if ($N -gt 1) { "key|$Line|#$N" } else { "key|$Line" }))))).Replace('-', '').Substring(0, 24).ToLowerInvariant() }
    finally { $h.Dispose() }
}

# ---- encryption: every row and list goes into the Sheet as AES-256 text with
# an HMAC-SHA256 tamper check. The 64-byte key (32 to encrypt, 32 to check)
# comes from the passphrase, salted with the Sheet's ID, and is saved in
# data\sheet-key.dat encrypted for this Windows user (DPAPI). The passphrase
# itself is never saved, and nothing that could open the rows is in the Sheet.
$script:SheetKeyPath = Join-Path (Split-Path -Parent $script:AssignPath) 'sheet-key.dat'
$script:SheetCipher = $null    # @{ SheetId; Key } in memory

function New-SheetCipherKey([string]$Passphrase, [string]$SheetId) {
    $salt = [Text.Encoding]::UTF8.GetBytes("ATS shared sheet|$SheetId")
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Passphrase, $salt, 150000)
    try { return , [byte[]]$kdf.GetBytes(64) } finally { $kdf.Dispose() }
}

function Save-SheetCipherKey([byte[]]$Key, [string]$SheetId) {
    $sec = ConvertTo-SecureString -String ([Convert]::ToBase64String($Key)) -AsPlainText -Force
    $o = [ordered]@{ SheetId = $SheetId; SavedUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture); WindowsUser = "$env:USERDOMAIN\$env:USERNAME"; Key = (ConvertFrom-SecureString -SecureString $sec) }
    Write-TextFileAtomic -Path $script:SheetKeyPath -Lines @(($o | ConvertTo-Json))
    $script:SheetCipher = @{ SheetId = $SheetId; Key = $Key }
}

function Get-SheetCipherKey {
    # The key for the Sheet now set, or $null (no passphrase here yet, or one
    # for another Sheet, or saved by another Windows user).
    $sid = [string]$cfg.SharedSheetId
    if ($script:SheetCipher -and $script:SheetCipher.SheetId -eq $sid) { return , $script:SheetCipher.Key }
    if (-not $sid -or -not [IO.File]::Exists($script:SheetKeyPath)) { return $null }
    try {
        $j = Get-Content -LiteralPath $script:SheetKeyPath -Raw | ConvertFrom-Json
        if ([string]$j.SheetId -ne $sid) { return $null }
        $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((ConvertTo-SecureString -String ([string]$j.Key)))
        try { $t = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
        $k = [Convert]::FromBase64String($t)
        if ($k.Length -ne 64) { return $null }
        $script:SheetCipher = @{ SheetId = $sid; Key = $k }
        return , $k
    } catch { return $null }
}

function Protect-SheetText([string]$Text) {
    $k = Get-SheetCipherKey
    if (-not $k) { throw 'No passphrase for the shared Sheet on this station (Station settings > Office and sharing).' }
    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.KeySize = 256; $aes.Mode = 'CBC'; $aes.Padding = 'PKCS7'
        $aes.Key = [byte[]]$k[0..31]; $aes.GenerateIV()
        $enc = $aes.CreateEncryptor()
        $plain = [Text.Encoding]::UTF8.GetBytes($Text)
        $ct = $enc.TransformFinalBlock($plain, 0, $plain.Length)
        $body = [byte[]]($aes.IV + $ct)
    } finally { $aes.Dispose() }
    $h = New-Object System.Security.Cryptography.HMACSHA256 (, [byte[]]$k[32..63])
    try { $mac = $h.ComputeHash($body) } finally { $h.Dispose() }
    return 'v1:' + [Convert]::ToBase64String([byte[]]($body + $mac))
}

function Unprotect-SheetText([string]$Text) {
    # Throws when the text was changed, or made with another passphrase.
    $k = Get-SheetCipherKey
    if (-not $k) { throw 'No passphrase for the shared Sheet on this station.' }
    if ("$Text" -notlike 'v1:*') { throw 'A row in the shared Sheet is not ATS-encrypted (edited by hand?).' }
    $all = [Convert]::FromBase64String($Text.Substring(3))
    if ($all.Length -lt 64) { throw 'A row in the shared Sheet is damaged.' }
    $body = [byte[]]$all[0..($all.Length - 33)]; $mac = [byte[]]$all[($all.Length - 32)..($all.Length - 1)]
    $h = New-Object System.Security.Cryptography.HMACSHA256 (, [byte[]]$k[32..63])
    try { $want = $h.ComputeHash($body) } finally { $h.Dispose() }
    $diff = 0; for ($i = 0; $i -lt 32; $i++) { $diff = $diff -bor ($want[$i] -bxor $mac[$i]) }
    if ($diff) { throw 'A row in the shared Sheet failed its check: it was changed by hand, or made with another passphrase.' }
    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.KeySize = 256; $aes.Mode = 'CBC'; $aes.Padding = 'PKCS7'
        $aes.Key = [byte[]]$k[0..31]; $aes.IV = [byte[]]$body[0..15]
        $dec = $aes.CreateDecryptor()
        $plain = $dec.TransformFinalBlock($body, 16, $body.Length - 16)
        return [Text.Encoding]::UTF8.GetString($plain)
    } finally { $aes.Dispose() }
}

function Get-SheetCheckValue {
    # In tab _ats: proves a station's passphrase is the one the Sheet was made with.
    $k = Get-SheetCipherKey
    $h = New-Object System.Security.Cryptography.HMACSHA256 (, [byte[]]$k[32..63])
    try { return ([BitConverter]::ToString($h.ComputeHash([Text.Encoding]::UTF8.GetBytes('ATS shared sheet check')))).Replace('-', '').ToLowerInvariant() }
    finally { $h.Dispose() }
}

function ConvertFrom-HeaderLine([string]$Line) {
    return @(("$Line".TrimStart([char]0xFEFF)) -split ',' | ForEach-Object { $_.Trim().Trim('"') })
}

function Get-SheetTextHash([string]$Path) {
    if (-not $Path -or -not [IO.File]::Exists($Path)) { return '' }
    return (Get-SheetKey ([IO.File]::ReadAllText($Path)))
}

function Read-SheetState {
    $s = $null
    if ([IO.File]::Exists($script:SheetStatePath)) { try { $s = Get-Content -LiteralPath $script:SheetStatePath -Raw | ConvertFrom-Json } catch { $s = $null } }
    $o = @{ Station = ''; SheetId = ''; Tabs = @{}; Lists = @{} }
    if ($s) {
        $o.Station = [string]$s.Station; $o.SheetId = [string]$s.SheetId
        if ($s.Tabs) { foreach ($p in $s.Tabs.PSObject.Properties) { $o.Tabs[$p.Name] = @{ Cursor = [int]$p.Value.Cursor; Header = @(@($p.Value.Header) | Where-Object { "$_".Trim() } | ForEach-Object { [string]$_ }) } } }
        if ($s.Lists) { foreach ($p in $s.Lists.PSObject.Properties) { $o.Lists[$p.Name] = @{ Local = [string]$p.Value.Local; Remote = [string]$p.Value.Remote } } }
    }
    if (-not $o.Station) { $o.Station = "$env:COMPUTERNAME-$([guid]::NewGuid().ToString('N').Substring(0, 4))" }
    # Another Sheet: start again (the keys stay: a row this station has is kept).
    if ($o.SheetId -ne [string]$cfg.SharedSheetId) { $o.SheetId = [string]$cfg.SharedSheetId; $o.Tabs = @{}; $o.Lists = @{} }
    return $o
}

function Save-SheetState($State) {
    Write-TextFileAtomic -Path $script:SheetStatePath -Lines @(($State | ConvertTo-Json -Depth 6))
}

function Get-SheetKeys {
    # The set itself (a comma, or PowerShell would hand back its items).
    if ($null -ne $script:SheetKeys) { return ,$script:SheetKeys }
    $script:SheetKeys = New-Object 'System.Collections.Generic.HashSet[string]'
    if ([IO.File]::Exists($script:SheetKeysPath)) { foreach ($k in [IO.File]::ReadAllLines($script:SheetKeysPath)) { if ($k) { [void]$script:SheetKeys.Add($k.Trim()) } } }
    return ,$script:SheetKeys
}

function Add-SheetKeys([string[]]$Keys) {
    $set = Get-SheetKeys; $new = @()
    foreach ($k in $Keys) { if ($k -and $set.Add($k)) { $new += $k } }
    if ($new.Count) { [IO.File]::AppendAllText($script:SheetKeysPath, (($new -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false))) }
}

function Add-SheetOutbox([string]$Path, [string[]]$Lines) {
    # A shared record just written: queued for the Sheet (Add-LogLines).
    if (-not (Test-SheetOn) -or $script:SheetApplying) { return }
    $tab = Get-SheetTabForPath $Path
    if (-not $tab) { return }
    $out = @(); $keys = @()
    foreach ($l in $Lines) {
        if (-not "$l".Trim()) { continue }
        # No passphrase here yet: queued without its key, worked out when sent.
        $k = Get-SheetKey $l
        # The same row written again (a repeat): the next key, so it still goes.
        $n = 1; while ($k -and ((Get-SheetKeys).Contains($k) -or $keys -contains $k)) { $n++; $k = Get-SheetKey $l $n }
        if ($k) { $keys += $k }
        $out += (@($tab, $k, $l) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','
    }
    if (-not $out.Count) { return }
    if (-not [IO.File]::Exists($script:SheetOutboxPath)) { [IO.File]::WriteAllText($script:SheetOutboxPath, "Tab,Key,Line`r`n", (New-Object Text.UTF8Encoding($false))) }
    [IO.File]::AppendAllText($script:SheetOutboxPath, (($out -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false)))
    Add-SheetKeys $keys
}

function Get-SheetOutbox {
    if (-not [IO.File]::Exists($script:SheetOutboxPath)) { return @() }
    return @(Import-CsvFile $script:SheetOutboxPath)
}

function Get-SheetStatusText {
    if (-not "$($cfg.SharedSheetId)") { return 'Shared Sheet: not set up (Setup > Station settings > Office and sharing)' }
    if (-not $cfg.SharedSheetSync) { return 'Shared Sheet: sharing is off (Station settings > Office and sharing)' }
    if (-not $script:OperatorEmail) { return 'Shared Sheet: sign in to share records' }
    if (-not (Test-SheetScope)) { return 'Shared Sheet: sign in again and allow Google Sheets' }
    if (-not (Get-SheetCipherKey)) { return 'Shared Sheet: type the shared passphrase (Station settings > Office and sharing)' }
    $q = @(Get-SheetOutbox).Count
    $wait = if ($q) { "; $q waiting to send" } else { '' }
    if ($script:SheetStatus.Bad) { $wait += "; $($script:SheetStatus.Bad) row(s) in the Sheet failed their check and were skipped (edited by hand?)" }
    if ($script:SheetStatus.Error) { return "Shared Sheet: last try failed ($($script:SheetStatus.Error))$wait" }
    if ($script:SheetStatus.LastUtc) { return "Shared Sheet: up to date at $($script:SheetStatus.LastUtc.ToLocalTime().ToString('h:mm tt'))$wait" }
    return "Shared Sheet: not synced yet$wait"
}

# ---- talking to the Sheet (everything goes through Invoke-GoogleRequest)
function Get-SheetRangeText([string]$Tab, [string]$Cells) { return [Uri]::EscapeDataString("'$Tab'!$Cells") }

function Invoke-SheetCall([string]$Method, [string]$Path, $Body = $null) {
    $token = Get-GoogleAccessToken
    $uri = "$script:SheetApiRoot/$($cfg.SharedSheetId)$Path"
    if ($null -ne $Body) { return (Invoke-GoogleRequest -Method $Method -Uri $uri -Body $Body -Json -Token $token) }
    return (Invoke-GoogleRequest -Method $Method -Uri $uri -Token $token)
}

function ConvertTo-SheetRows($Rows) {
    # A list of rows (each a string array) as JSON wants it: [[..],[..]].
    $l = New-Object System.Collections.ArrayList
    foreach ($r in $Rows) { [void]$l.Add([string[]]@($r | ForEach-Object { "$_" })) }
    return ,$l
}

function Get-SheetTabNames {
    $r = Invoke-SheetCall 'Get' '?fields=sheets.properties.title'
    return @($r.sheets | ForEach-Object { [string]$_.properties.title })
}

function Add-SheetTabs([string[]]$Names) {
    if (-not $Names.Count) { return }
    $req = New-Object System.Collections.ArrayList
    foreach ($n in $Names) { [void]$req.Add(@{ addSheet = @{ properties = @{ title = $n } } }) }
    $null = Invoke-SheetCall 'Post' ':batchUpdate' @{ requests = $req }
}

function Get-SheetValues([string]$Tab, [string]$Cells) {
    $r = Invoke-SheetCall 'Get' "/values/$(Get-SheetRangeText $Tab $Cells)"
    if (-not $r -or -not $r.values) { return @() }
    return @($r.values | ForEach-Object { , @($_ | ForEach-Object { [string]$_ }) })
}

function Get-SheetValuesBatch([string[]]$Ranges) {
    # Several ranges ('Tab'!Cells, unescaped) in one read: an array of row
    # lists, in the same order. Google allows 60 reads a minute per person.
    $out = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $Ranges.Count; $i += 40) {
        $part = @($Ranges[$i..([Math]::Min($i + 39, $Ranges.Count - 1))])
        $q = ($part | ForEach-Object { 'ranges=' + [Uri]::EscapeDataString($_) }) -join '&'
        $r = Invoke-SheetCall 'Get' "/values:batchGet?$q"
        $vr = @($r.valueRanges)
        for ($j = 0; $j -lt $part.Count; $j++) {
            # Not an if-expression: that would unroll the rows (and make none $null).
            $v = New-Object System.Collections.ArrayList
            if ($j -lt $vr.Count -and $vr[$j] -and $vr[$j].values) { foreach ($row in @($vr[$j].values)) { [void]$v.Add([string[]]@($row | ForEach-Object { [string]$_ })) } }
            [void]$out.Add($v.ToArray())
        }
    }
    return ,$out
}

function Set-SheetValues([string]$Tab, [string]$Cells, $Rows) {
    $null = Invoke-SheetCall 'Put' "/values/$(Get-SheetRangeText $Tab $Cells)?valueInputOption=RAW" @{ values = (ConvertTo-SheetRows $Rows) }
}

function Add-SheetValues([string]$Tab, $Rows) {
    $null = Invoke-SheetCall 'Post' "/values/$(Get-SheetRangeText $Tab 'A1'):append?valueInputOption=RAW&insertDataOption=INSERT_ROWS" @{ values = (ConvertTo-SheetRows $Rows) }
}

function Clear-SheetValues([string]$Tab) {
    $null = Invoke-SheetCall 'Post' "/values/$(Get-SheetRangeText $Tab 'A1:ZZ'):clear" @{}
}

# ---- rows and lines
function Get-FileHeader([string]$Path) {
    if (-not [IO.File]::Exists($Path)) { return @() }
    $first = @(Get-Content -LiteralPath $Path -TotalCount 1)
    if (-not $first.Count -or -not "$($first[0])".Trim()) { return @() }
    $h = @(("$($first[0])".TrimStart([char]0xFEFF)) -split ',' | ForEach-Object { $_.Trim('"') })
    # A header with no column names (a line of just "") counts as none.
    if (-not @($h | Where-Object { "$_".Trim() }).Count) { return @() }
    return $h
}

function Get-FileDataLines([string]$Path) {
    if (-not [IO.File]::Exists($Path)) { return @() }
    $all = @([IO.File]::ReadAllLines($Path, [Text.Encoding]::UTF8))
    if ($all.Count -le 1) { return @() }
    return @($all[1..($all.Count - 1)] | Where-Object { "$_".Trim() })
}

function ConvertFrom-LogLine([string[]]$Header, [string]$Line) {
    $o = @($Line | ConvertFrom-Csv -Header $Header)
    if (-not $o.Count) { return @('') * $Header.Count }
    return @($Header | ForEach-Object { [string]$o[0].$_ })
}

function Get-SheetTabColumns($Top) {
    # A log tab's first row is Key, Station, Data, then its columns (encrypted).
    $t = @($Top)
    if ($t.Count -lt 4 -or -not "$($t[3])") { return @() }
    return @(ConvertFrom-HeaderLine (Unprotect-SheetText ([string]$t[3])))
}

function ConvertTo-LogLine([string[]]$Fields) { return ((@($Fields) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ',') }

# ---- one sync
function Sync-SharedSheet {
    <#
        Sends what's queued and adds what's new from the other station.
        Returns @{ In; Out; Lists; Tabs }: Tabs, the tabs and lists whose
        local file changed (Update-AfterSheetSync reloads only those).
        Throws a plain-English error.
    #>
    if (-not (Test-SheetOn)) { throw 'The shared Sheet is not set up (Setup > Station settings > Office and sharing).' }
    if (-not (Read-GoogleSignIn)) { throw 'Not signed in to Google.' }
    if (-not (Test-SheetScope)) { throw 'This Google sign-in has no access to Google Sheets. Sign out, then sign in again and allow it.' }
    if (-not (Get-SheetCipherKey)) { throw 'Type the shared passphrase first (Setup > Station settings > Office and sharing).' }
    $state = Read-SheetState
    try { $null = Update-OfficeDevices } catch { }
    try { $null = Sync-LoanerOuPool } catch { }
    $logs = Get-SheetLogFiles; $lists = Get-SheetListFiles
    # A tab whose column names were never read (an older build sent rows into
    # it before its header row) is merged whole again, by this file's columns:
    # until then its rows were never read in. Done once: its Header is kept.
    foreach ($tab in @($logs.Keys)) {
        $t = $state.Tabs[$tab]
        if ($t -and -not @($t.Header).Count -and @(Get-FileHeader $logs[$tab]).Count) { [void]$state.Tabs.Remove($tab) }
    }
    $have = @(Get-SheetTabNames)
    $want = @(@($logs.Keys) + @($lists.Keys) + '_files', '_ats')
    $missing = @($want | Where-Object { $have -notcontains $_ })
    Add-SheetTabs $missing
    # A plain-text Read me tab, first, for anyone who opens the Sheet. Written
    # once when it's made, never read or overwritten (so it can be reworded).
    if ($have -notcontains 'Read me') {
        $null = Invoke-SheetCall 'Post' ':batchUpdate' @{ requests = @(@{ addSheet = @{ properties = @{ title = 'Read me'; index = 0 } } }) }
        Set-SheetValues 'Read me' 'A1' @($script:SheetReadMe | ForEach-Object { , @($_) })
    }
    # The passphrase must be the one the Sheet was started with.
    $chk = @(Get-SheetValues '_ats' 'A1:B1')
    $mine = Get-SheetCheckValue
    if (-not $chk.Count -or @($chk[0]).Count -lt 2 -or -not "$($chk[0][1])") { Set-SheetValues '_ats' 'A1' @(, @('Check', $mine)) }
    elseif ([string]$chk[0][1] -ne $mine) { throw "This station's passphrase isn't the one the shared Sheet was started with. Type the same passphrase as on the other station (Station settings > Office and sharing)." }
    $res = @{ In = 0; Out = 0; Lists = @(); Tabs = (New-Object System.Collections.ArrayList) }
    $changed = $false
    $sent = @{}

    # 1. Records new to the Sheet: a tab seen for the first time is merged
    #    whole (each side gets the rows it lacks).
    $newTabs = @($logs.Keys | Where-Object { -not $state.Tabs.ContainsKey($_) })
    $newRows = @(); if ($newTabs.Count) { $newRows = Get-SheetValuesBatch @($newTabs | ForEach-Object { "'$_'!A1:ZZ" }) }
    foreach ($tab in $logs.Keys) {
        $path = $logs[$tab]
        $hdr = @(Get-FileHeader $path)
        if (-not $state.Tabs.ContainsKey($tab)) {
            $rows = @($newRows[[array]::IndexOf($newTabs, $tab)])
            if (-not $rows.Count -and $hdr.Count) { $top = @('Key', 'Station', 'Data', (Protect-SheetText (ConvertTo-LogLine $hdr))); Set-SheetValues $tab 'A1' @(, $top); $rows = @(, $top) }
            # Row 1 is the header (Key, Station, Data, columns), unless rows were
            # sent before it was written: then every row is a record.
            $first = if ($rows.Count -and "$(@($rows[0])[0])" -ne 'Key') { 0 } else { 1 }
            $sheetKeys = @{}
            for ($i = $first; $i -lt $rows.Count; $i++) { if ($rows[$i].Count) { $sheetKeys[[string]$rows[$i][0]] = $true } }
            $localKeys = @{}; $send = @()
            $seen = @{}
            foreach ($l in @(Get-FileDataLines $path)) {
                $seen[$l] = 1 + [int]$seen[$l]
                $k = Get-SheetKey $l $seen[$l]; $localKeys[$k] = $true
                if (-not $sheetKeys.ContainsKey($k) -and -not $sent.ContainsKey($k)) { $send += , @($k, $state.Station, (Protect-SheetText $l)); $sent[$k] = $true }
            }
            for ($i = 0; $i -lt $send.Count; $i += 500) { Add-SheetValues $tab @($send[$i..([Math]::Min($i + 499, $send.Count - 1))]); $res.Out += [Math]::Min(500, $send.Count - $i) }
            Add-SheetKeys @($localKeys.Keys)
            $th = if ($rows.Count -and $first) { @(Get-SheetTabColumns $rows[0]) } else { @() }
            if (-not @($th | Where-Object { "$_".Trim() }).Count) { $th = @(Get-FileHeader $path) }
            $got = Add-SheetRowsToFile $path $th @(if ($rows.Count -gt $first) { $rows[$first..($rows.Count - 1)] })
            if ($got) { $res.In += $got; [void]$res.Tabs.Add($tab) }
            # Rows sent just now are read back below and skipped (their keys are
            # known): rows the other station adds meanwhile are never missed.
            $state.Tabs[$tab] = @{ Cursor = [Math]::Max(1, $rows.Count); Header = $th }
            $changed = $true
        }
    }

    # 2. Send what's queued (rows made since), tab by tab.
    $q = @(Get-SheetOutbox)
    if ($q.Count) {
        $left = @()
        foreach ($g in @($q | Group-Object Tab)) {
            $tab = [string]$g.Name
            if (-not $logs.Contains($tab)) { continue }
            $hdr = @(Get-FileHeader $logs[$tab])
            $rows = @($g.Group | ForEach-Object { $k = if ("$($_.Key)") { [string]$_.Key } else { Get-SheetKey ([string]$_.Line) }; if (-not $sent.ContainsKey($k)) { $sent[$k] = $true; , @($k, $state.Station, (Protect-SheetText ([string]$_.Line))) } })
            Add-SheetKeys @($rows | ForEach-Object { $_[0] })
            if (-not $rows.Count) { continue }
            try {
                # A tab that was empty when first seen gets its column names first.
                $ts = $state.Tabs[$tab]
                if ($ts -and -not @($ts.Header).Count -and $hdr.Count) {
                    $top = @(Get-SheetValues $tab 'A1:D1' | Select-Object -First 1 | ForEach-Object { $_ })
                    if (-not $top.Count) { $top = @('Key', 'Station', 'Data', (Protect-SheetText (ConvertTo-LogLine $hdr))); Set-SheetValues $tab 'A1' @(, $top) }
                    $ts.Header = @(Get-SheetTabColumns $top)
                }
                Add-SheetValues $tab $rows; $res.Out += $rows.Count
            }
            catch { $left += @($g.Group); $script:SheetStatus.Error = "$($_.Exception.Message)" }
        }
        $lines = @('Tab,Key,Line') + @($left | ForEach-Object { (@($_.Tab, $_.Key, $_.Line) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ',' })
        Write-TextFileAtomic -Path $script:SheetOutboxPath -Lines $lines
    }

    # Local files whose header line lost its column names get the tab's header back.
    foreach ($tab in @($logs.Keys)) {
        $p = [string]$logs[$tab]
        if (-not [IO.File]::Exists($p) -or @(Get-FileHeader $p).Count -or -not @(Get-FileDataLines $p).Count) { continue }
        $t = $state.Tabs[$tab]
        if (-not $t) { continue }
        if (-not @($t.Header).Count) { $t.Header = @(Get-SheetTabColumns @(Get-SheetValues $tab 'A1:D1' | Select-Object -First 1 | ForEach-Object { $_ })) }
        $t.Header = @(@($t.Header) | Where-Object { "$_".Trim() })
        if (-not $t.Header.Count) { continue }
        Repair-LogHeader $p @($t.Header)
        [void]$res.Tabs.Add($tab)
        $changed = $true
    }

    # 3. Read what's new in every tab since last time.
    $tabs3 = @($logs.Keys)
    $all3 = Get-SheetValuesBatch @($tabs3 | ForEach-Object { "'$_'!A$([int]$state.Tabs[$_].Cursor + 1):ZZ" })
    for ($x = 0; $x -lt $tabs3.Count; $x++) {
        $tab = $tabs3[$x]
        $t = $state.Tabs[$tab]
        $rows = @($all3[$x])
        if (-not $rows.Count) { continue }
        if (-not @($t.Header).Count) { $t.Header = @(Get-SheetTabColumns @(Get-SheetValues $tab 'A1:D1' | Select-Object -First 1 | ForEach-Object { $_ })) }
        $t.Header = @(@($t.Header) | Where-Object { "$_".Trim() })
        # No column names in the Sheet: this station's own (the same build).
        if (-not $t.Header.Count) { $t.Header = @(@(Get-FileHeader $logs[$tab]) | Where-Object { "$_".Trim() }) }
        # The tab's columns can't be read yet: leave its rows for the next sync.
        if (-not $t.Header.Count) { continue }
        $got = Add-SheetRowsToFile $logs[$tab] @($t.Header) $rows
        if ($got) { $res.In += $got; [void]$res.Tabs.Add($tab) }
        $t.Cursor = [int]$t.Cursor + $rows.Count
        $changed = $true
    }

    # 4. Whole lists: the newer copy wins.
    $files = @(Get-SheetValues '_files' 'A1:E')
    $index = @{}
    for ($i = 1; $i -lt $files.Count; $i++) { if ($files[$i].Count) { $index[[string]$files[$i][0]] = @{ Row = $i + 1; Hash = [string]$files[$i][1]; Utc = [string]$(if ($files[$i].Count -gt 2) { $files[$i][2] }) } } }
    if (-not $files.Count) { Set-SheetValues '_files' 'A1' @(, @('Name', 'Hash', 'UpdatedUtc', 'By', 'Station')) }
    $nextRow = [Math]::Max(2, $files.Count + 1)
    foreach ($name in $lists.Keys) {
        $path = $lists[$name]
        $local = Get-SheetTextHash $path
        $st = $state.Lists[$name]
        $r = $index[$name]
        $up = $false; $down = $false
        if (-not $r) { $up = [bool]$local }
        elseif (-not $st) {
            if (-not $local) { $down = $true }
            elseif ($local -ne $r.Hash) {
                $lt = [IO.File]::GetLastWriteTimeUtc($path); $rt = [DateTime]::MinValue
                [void][DateTime]::TryParse($r.Utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]'AdjustToUniversal,AssumeUniversal', [ref]$rt)
                if ($lt -gt $rt) { $up = $true } else { $down = $true }
            } else { $state.Lists[$name] = @{ Local = $local; Remote = $r.Hash } }
        } else {
            $lc = ($local -ne $st.Local); $rc = ($r.Hash -ne $st.Remote)
            if ($lc -and $rc) {
                $lt = [IO.File]::GetLastWriteTimeUtc($path); $rt = [DateTime]::MinValue
                [void][DateTime]::TryParse($r.Utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]'AdjustToUniversal,AssumeUniversal', [ref]$rt)
                if ($lt -gt $rt) { $up = $true } else { $down = $true }
            } elseif ($lc) { $up = [bool]$local } elseif ($rc) { $down = $true }
        }
        if ($up) {
            $rows = @(, @('Data')) + @(@([IO.File]::ReadAllLines($path, [Text.Encoding]::UTF8)) | Where-Object { "$_".Trim() } | ForEach-Object { , @(Protect-SheetText ([string]$_).TrimStart([char]0xFEFF)) })
            Clear-SheetValues $name
            Set-SheetValues $name 'A1' $rows
            $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
            if ($r) { $row = $r.Row } else { $row = $nextRow; $nextRow++ }
            Set-SheetValues '_files' "A$($row)" @(, @($name, $local, $now, (Protect-SheetText $script:OperatorName), $state.Station))
            $state.Lists[$name] = @{ Local = $local; Remote = $local }
            $res.Lists += "$name sent"; $changed = $true
        } elseif ($down) {
            $rows = @(Get-SheetValues $name 'A1:ZZ')
            if ($rows.Count) {
                $lines = @(if ($rows.Count -gt 1) { $rows[1..($rows.Count - 1)] | Where-Object { @($_).Count -and "$(@($_)[0])" } | ForEach-Object { Unprotect-SheetText ([string]@($_)[0]) } })
                Write-TextFileAtomic -Path $path -Lines $lines
                $state.Lists[$name] = @{ Local = (Get-SheetTextHash $path); Remote = $r.Hash }
                $res.Lists += "$name read"; $res.In++; [void]$res.Tabs.Add($name); $changed = $true
            }
        }
    }
    Save-SheetState $state
    return $res
}

function Repair-LogHeader([string]$Path, [string[]]$Header) {
    # Writes the header line again, keeping every row in the file.
    $keep = @(Get-FileDataLines $Path)
    [IO.File]::WriteAllText($Path, ((@(ConvertTo-LogLine $Header) + $keep) -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding($false)))
}

function Add-SheetRowsToFile([string]$Path, [string[]]$TabHeader, $Rows) {
    # Rows from the Sheet ([Key, Station, encrypted row]) not already here:
    # opened and added to the local file, matched by column name (-TabHeader:
    # the tab's columns, Get-SheetTabColumns). Returns how many were added.
    $TabHeader = @(@($TabHeader) | Where-Object { "$_".Trim() })
    if (-not @($Rows).Count -or -not $TabHeader.Count) { return 0 }
    $set = Get-SheetKeys
    $hdr = @(Get-FileHeader $Path)
    if (-not $hdr.Count) {
        # No file, or a header with no column names: write the tab's header,
        # keeping any rows already in the file.
        $hdr = @($TabHeader)
        Repair-LogHeader $Path $hdr
    }
    $same = (($hdr -join ',') -eq (@($TabHeader) -join ','))
    $add = @(); $keys = @()
    foreach ($r in @($Rows)) {
        $r = @($r)
        if ($r.Count -lt 3 -or -not "$($r[0])" -or "$($r[0])" -eq 'Key') { continue }
        if ($set.Contains([string]$r[0])) { continue }
        # A row changed by hand (or damaged) is skipped and counted, not fatal.
        try { $line = Unprotect-SheetText ([string]$r[2]) } catch { $script:SheetStatus.Bad++; continue }
        if (-not $same) {
            $v = @(ConvertFrom-LogLine @($TabHeader) $line); $pos = @{}; for ($i = 0; $i -lt $TabHeader.Count; $i++) { $pos[[string]$TabHeader[$i]] = $i }
            $line = ConvertTo-LogLine @($hdr | ForEach-Object { if ($pos.ContainsKey($_)) { [string]$v[$pos[$_]] } else { '' } })
        }
        $add += $line; $keys += [string]$r[0]
    }
    if (-not $add.Count) { return 0 }
    $script:SheetApplying = $true
    try {
        $was = $script:RequireSignIn; $script:RequireSignIn = $false   # the other station's own records
        try { Add-LogLines $Path $add } finally { $script:RequireSignIn = $was }
    } finally { $script:SheetApplying = $false }
    Add-SheetKeys $keys
    return $add.Count
}

# Which records to read again when a tab or list brings rows in. '' : read
# when shown (nothing kept in memory). A tab not here reads everything again.
$script:SheetReload = @{
    'assignments' = 'Initialize-Data'; 'old-list' = 'Initialize-OldList'
    'issues' = 'Initialize-Students -Only'; 'students' = 'Initialize-Students -Only'
    'device-status' = 'Initialize-Conditions'; 'device-places' = 'Initialize-Places'; 'device-staging' = 'Initialize-Staging'
    'device-types' = 'Initialize-DeviceTypes'; 'carts' = 'Initialize-Carts'; 'cart-log' = 'Initialize-Carts'
    'loans' = 'Initialize-Loaners'; 'loaner-pool' = 'Initialize-Loaners'; 'missing' = 'Initialize-Missing'
    'staff' = 'Initialize-Staff'; 'imports' = 'Initialize-ImportFollowUps'; 'office-chromebooks' = 'Use-OfficeDevices'
    'repairs' = ''; 'no-device' = ''; 'maintenance' = ''; 'maintenance-tickets' = ''; 'return-reasons' = ''
    'cart-audits' = ''; 'email-settings' = ''
}

function Update-AfterSheetSync([string[]]$Tabs) {
    # Records came in: read again those from the tabs named (-Tabs: what
    # Sync-SharedSheet returned), or all of them, as at start-up.
    $script:SheetReloaded = @()
    $todo = New-Object System.Collections.ArrayList
    $all = (-not @($Tabs).Count) -or @(@($Tabs) | Where-Object { -not $script:SheetReload.ContainsKey("$_") }).Count
    if ($all) { $todo.AddRange(@('Use-OfficeDevices', 'Initialize-Data', 'Initialize-Students', 'Initialize-Missing')) }
    else { foreach ($t in @($Tabs)) { $c = [string]$script:SheetReload["$t"]; if ($c -and -not $todo.Contains($c)) { [void]$todo.Add($c) } } }
    foreach ($c in $todo) {
        $fn, $arg = $c -split ' ', 2
        if (-not (Get-Command $fn -CommandType Function -ErrorAction SilentlyContinue)) { continue }
        try { if ($arg -eq '-Only') { & $fn -Only } else { & $fn } } catch { }
        $script:SheetReloaded += $c
    }
    foreach ($fn in 'Build-PoolView', 'Update-MatchLabel', 'Update-Counters') {
        if (Get-Command $fn -CommandType Function -ErrorAction SilentlyContinue) { try { & $fn } catch { } }
    }
}

function Invoke-SheetSync([switch]$Quiet) {
    # One sync with its result on the window. Returns the result or $null.
    if ($script:SheetStatus.Busy) { return $null }
    $script:SheetStatus.Busy = $true
    try {
        $script:SheetStatus.Error = ''
        $r = Sync-SharedSheet
        $script:SheetStatus.HoldUntil = $null; $script:SheetStatus.HoldMinutes = 0
        $script:SheetStatus.LastUtc = [DateTime]::UtcNow; $script:SheetStatus.In = $r.In; $script:SheetStatus.Out = $r.Out
        if ($r.In) { Update-AfterSheetSync -Tabs @($r.Tabs) }
        if (-not $Quiet) { Set-Status 'SHARED SHEET' "Up to date: $($r.In) record(s) in, $($r.Out) sent$(if ($r.Lists.Count) { "; $($r.Lists -join ', ')" })." 'ok' }
        return $r
    } catch {
        $was = $script:SheetStatus.Error
        $script:SheetStatus.Error = "$($_.Exception.Message)"
        $script:SheetStatus.Where = "$($_.ScriptStackTrace)"
        $more = ''
        if ("$($_.Exception.Message)" -match '\(429\)|Too Many Requests|RATE_LIMIT|Quota exceeded') {
            # Google asked to slow down: wait 2 minutes, then 4, 8, up to 15.
            $m = [Math]::Min(15, [Math]::Max(2, 2 * [int]$script:SheetStatus.HoldMinutes))
            $script:SheetStatus.HoldMinutes = $m; $script:SheetStatus.HoldUntil = [DateTime]::UtcNow.AddMinutes($m)
            $script:SheetStatus.Error = "Google asked ATS to slow down (too many requests). It tries again in $m minutes."
            $more = " Google asked ATS to slow down; it tries again by itself in $m minutes."
        }
        if (-not $Quiet -or -not $was) { Set-Status 'SHARED SHEET NOT SYNCED' "$($script:SheetStatus.Error) Changes made here wait and go next time." 'warn' }
        return $null
    } finally {
        $script:SheetStatus.Busy = $false
        Update-SignInState
    }
}

# The timed sync waits until the mouse and keyboard have been left alone for
# a minute (Test-StationIdle), so it never holds the window while someone is
# using it; after SheetSyncMaxWaitMinutes it goes at the next quiet moment
# between scans anyway. Sync now never waits.
$script:SheetSyncMaxWaitMinutes = 5

function Test-SheetSyncDue {
    # $true when the timed sync may go now.
    if ($script:SheetStatus.HoldUntil -and [DateTime]::UtcNow -lt $script:SheetStatus.HoldUntil) { return $false }
    if (-not ${function:Test-StationIdle}) { return $true }
    if (Test-StationIdle) { return $true }
    $last = $script:SheetStatus.LastUtc
    $late = (-not $last) -or (([DateTime]::UtcNow - [DateTime]$last).TotalMinutes -ge $script:SheetSyncMaxWaitMinutes)
    return ($late -and (Test-StationIdle -IgnoreInput))
}

function Invoke-SheetSyncTick {
    if ($UiTest -or -not (Test-SheetReady)) { return }
    if (-not (Test-SheetSyncDue)) { return }
    $null = Invoke-SheetSync -Quiet
}

# ---------------------------------------------------------------- settings tab
function Add-OfficeSettingsTab($Tabs) {
    # Station settings > Office and sharing. Returns the controls by name.
    $p = New-Object System.Windows.Forms.TabPage 'Office and sharing'
    $p.UseVisualStyleBackColor = $true
    [void]$Tabs.TabPages.Add($p)
    $u = @{ Page = $p }
    $null = Add-DialogControl $p 'Label' '' 'Station mode:' 12 14 100 22
    $u.Full = Add-DialogControl $p 'RadioButton' 'rbModeFull' 'Full (IT)' 120 12 120 24
    $u.Office = Add-DialogControl $p 'RadioButton' 'rbModeOffice' 'Office (admin features hidden)' 250 12 270 24
    $u.Full.Checked = -not (Test-OfficeMode); $u.Office.Checked = (Test-OfficeMode)
    $null = Add-DialogControl $p 'Label' '' 'New PIN to leave Office mode (empty: keep the current one):' 12 46 400 22
    $u.Pin = Add-DialogControl $p 'TextBox' 'txtOfficePin' '' 420 43 106 24
    $u.Pin.UseSystemPasswordChar = $true
    $u.NoPin = Add-DialogControl $p 'CheckBox' 'chkNoPin' 'No PIN needed to leave Office mode' 12 72 516 24
    $u.NoPin.Checked = -not "$($cfg.OfficePinHash)"
    $null = Add-DialogControl $p 'Label' '' 'PIN (only to leave Office mode):' 12 104 400 22
    $u.LeavePin = Add-DialogControl $p 'TextBox' 'txtLeavePin' '' 420 101 106 24
    $u.LeavePin.UseSystemPasswordChar = $true
    $u.Require = Add-DialogControl $p 'CheckBox' 'chkRequireSignIn' 'Require a Google sign-in before anything is changed or recorded' 12 140 516 24
    $u.Require.Checked = [bool]$cfg.RequireSignIn
    $null = Add-DialogControl $p 'Label' '' 'Shared Google Sheet (its link): both stations keep one set of records in it.' 12 176 516 22
    $u.Sheet = Add-DialogControl $p 'TextBox' 'txtSharedSheet' '' 12 200 516 24
    $u.Sheet.Text = if ("$($cfg.SharedSheetId)") { "https://docs.google.com/spreadsheets/d/$($cfg.SharedSheetId)" } else { '' }
    $u.Sync = Add-DialogControl $p 'CheckBox' 'chkSheetSync' 'Share records with the other station through this Sheet' 12 230 516 24
    $u.Sync.Checked = [bool]$cfg.SharedSheetSync
    $null = Add-DialogControl $p 'Label' '' 'Shared passphrase (the same on every station; at least 12 characters). Everything in the Sheet is encrypted with it; it is never saved. Empty: keep the one set.' 12 262 516 34
    $u.Pass = Add-DialogControl $p 'TextBox' 'txtSheetPass' '' 12 298 516 24
    $u.Pass.UseSystemPasswordChar = $true
    $null = Add-DialogControl $p 'Label' 'lblSheetState' (Get-SheetStatusText) 12 332 516 40
    # Updates (48-Updates.ps1)
    $p.AutoScroll = $true
    $null = Add-DialogControl $p 'Label' '' 'ATS updates folder (a Google Drive folder link). IT publishes updates there (Help > Publish update...).' 12 378 516 22
    $u.UpdFolder = Add-DialogControl $p 'TextBox' 'txtUpdateFolder' '' 12 402 516 24
    $u.UpdFolder.Text = if ("$($cfg.UpdateFolderId)") { "https://drive.google.com/drive/folders/$($cfg.UpdateFolderId)" } else { '' }
    $u.GetUpd = Add-DialogControl $p 'CheckBox' 'chkGetUpdates' 'Get updates from this folder (only ones signed by IT''s station are installed)' 12 432 516 24
    $u.GetUpd.Checked = [bool]$cfg.GetUpdates
    $null = Add-DialogControl $p 'Label' '' 'Office school OUs: the Chromebooks in the OUs ticked (and the OUs under them) are shared with the Office station. From the saved copy of Google''s list.' 12 466 516 34
    $u.OfficeOu = Add-DialogControl $p 'CheckedListBox' 'clbOfficeOus' '' 12 502 516 130
    $u.OfficeOu.CheckOnClick = $true; $u.OfficeOu.IntegralHeight = $false
    $picked = @(Get-OfficeOus)
    foreach ($o in (Get-DeviceOuChoices)) { $i = $u.OfficeOu.Items.Add($o); if ($picked -contains $o) { $u.OfficeOu.SetItemChecked($i, $true) } }
    $null = Add-DialogControl $p 'Label' '' '' 12 636 10 10
    return $u
}

function Save-OfficeSettings($u) {
    # Checks and applies the tab. Returns '' or why nothing was saved.
    $toOffice = [bool]$u.Office.Checked
    if ((Test-OfficeMode) -and -not $toOffice -and "$($cfg.OfficePinHash)" -and (Get-PinHash "$($u.LeavePin.Text)") -ne "$($cfg.OfficePinHash)") {
        return 'Leaving Office mode needs its PIN: type it in "PIN (only to leave Office mode)".'
    }
    $sid = ''
    if ("$($u.Sheet.Text)".Trim()) { $sid = ConvertTo-SheetId $u.Sheet.Text; if (-not $sid) { return "That isn't a Google Sheet link (it has /spreadsheets/d/ in it)." } }
    if ($u.Sync.Checked -and -not $sid) { return 'Paste the shared Sheet''s link to share records through it.' }
    $pin = "$($u.Pin.Text)"
    if ($pin -and $pin.Length -lt 4) { return 'A PIN needs at least 4 characters.' }
    $pass = "$($u.Pass.Text)"
    if ($pass -and $pass.Length -lt 12) { return 'The shared passphrase needs at least 12 characters.' }
    if ($pass -and -not $sid) { return 'Paste the shared Sheet''s link with the passphrase.' }
    $ufid = ''
    if ($u.UpdFolder -and "$($u.UpdFolder.Text)".Trim()) { $ufid = ConvertTo-DriveFolderId $u.UpdFolder.Text; if (-not $ufid) { return "That isn't a Google Drive folder link (it has /folders/ in it)." } }
    if ($u.GetUpd -and $u.GetUpd.Checked -and -not $ufid) { return 'Paste the ATS updates folder''s link to get updates from it.' }
    $hadKey = $false
    if ($sid -and -not $pass) { $was = $cfg['SharedSheetId']; $cfg['SharedSheetId'] = $sid; $hadKey = [bool](Get-SheetCipherKey); $cfg['SharedSheetId'] = $was }
    if ($u.Sync.Checked -and -not $pass -and -not $hadKey) { return 'Type the shared passphrase to share records (the same one on every station).' }
    if ($pass) { Save-SheetCipherKey (New-SheetCipherKey $pass $sid) $sid }
    $cfg['StationMode'] = if ($toOffice) { 'Office' } else { 'Full' }
    if ($u.NoPin.Checked -and -not $pin) { $cfg['OfficePinHash'] = '' } elseif ($pin) { $cfg['OfficePinHash'] = Get-PinHash $pin }
    $cfg['RequireSignIn'] = [bool]$u.Require.Checked
    $cfg['SharedSheetId'] = $sid
    $cfg['SharedSheetSync'] = [bool]$u.Sync.Checked
    if ($u.UpdFolder) { $cfg['UpdateFolderId'] = $ufid; $cfg['GetUpdates'] = [bool]$u.GetUpd.Checked }
    if ($u.OfficeOu) { $cfg['OfficeSchoolOus'] = @(@($u.OfficeOu.CheckedItems) | ForEach-Object { [string]$_ }) }
    return ''
}

function Update-AfterOfficeSettings {
    $script:RequireSignIn = [bool]$cfg.RequireSignIn
    Update-OfficeView
    Update-SignInState
    if ($script:SheetTimer) { $script:SheetTimer.Interval = [Math]::Max(15, [int]$cfg.SheetSyncSeconds) * 1000 }
}

# ---------------------------------------------------------------- start-up
if ($mnuMain) {
    $script:miSignIn = New-Object System.Windows.Forms.ToolStripMenuItem 'Not signed in'
    $script:miSignIn.Alignment = 'Right'
    $script:miSignIn.Add_Click({ if (-not $script:OperatorEmail) { Show-GoogleDialog -Owner $form; Update-Operator; Reset-Input } })
    $script:miSheetState = New-Object System.Windows.Forms.ToolStripMenuItem 'Shared Sheet'
    $script:miSheetState.Enabled = $false
    [void]$script:miSignIn.DropDownItems.Add($script:miSheetState)
    $script:miSyncNow = New-MenuItem 'Sync with the shared Sheet now' { $null = Invoke-SheetSync; Reset-Input }
    [void]$script:miSignIn.DropDownItems.Add($script:miSyncNow)
    # Beside it, the menu bar's Refresh from Google (19-Fleet.ps1); IT only.
    $script:miRefreshGoogleSync = New-MenuItem 'Refresh the Chromebook list from Google' { $null = Invoke-GoogleRefreshNow; Reset-Input }
    $script:miRefreshGoogleSync.Visible = -not (Test-OfficeMode)
    [void]$script:miSignIn.DropDownItems.Add($script:miRefreshGoogleSync)
    [void]$script:miSignIn.DropDownItems.Add((New-MenuItem 'Google sign-in...' { Show-GoogleDialog -Owner $form; Update-Operator; Reset-Input }))
    $script:miSignOut = New-MenuItem 'Sign out' {
        Invoke-GoogleSignOut
        Set-Status 'SIGNED OUT' "Signed out. $(if ($script:RequireSignIn) { 'Sign in again to make changes.' } else { '' })" 'ok'
        Reset-Input
    }
    [void]$script:miSignIn.DropDownItems.Add($script:miSignOut)
    $script:miSignIn.Add_DropDownOpening({ Update-SignInState })
    [void]$mnuMain.Items.Add($script:miSignIn)
}

$script:SheetTimer = New-Object System.Windows.Forms.Timer
$script:SheetTimer.Interval = [Math]::Max(15, [int]$cfg.SheetSyncSeconds) * 1000
$script:SheetTimer.Add_Tick({
    $script:SheetTimer.Stop()
    try { Invoke-SheetSyncTick } catch { }
    try { Show-OverdueAlert } catch { }
    try { if (${function:Show-MissingLostPrompt}) { Show-MissingLostPrompt } } catch { }
    # Emails (49-Email.ps1): IT's station, at most every 10 minutes.
    try { if (${function:Invoke-EmailRound} -and (-not $script:EmailRoundAt -or ((Get-Date) - $script:EmailRoundAt).TotalMinutes -ge 10)) { $script:EmailRoundAt = Get-Date; $null = Invoke-EmailRound } } catch { } finally { $script:SheetTimer.Start() }
})
if (-not $UiTest) { $script:SheetTimer.Start() }

Update-Operator
Update-OfficeView
