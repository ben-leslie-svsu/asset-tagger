# Device audits, maintenance and the touch history.
#   Audit devices...     scan a pile; each is looked up at the station and in
#                        Google (status, OS, last used, last user, last sync)
#                        and anything that doesn't add up is flagged. Every
#                        audit is saved in data\audits\ as it goes.
#   Log maintenance...   a repair, a clean, an inspection: maintenance.csv.
#   Touch history        everything done to a device and by whom, put together
#                        from the station's own logs (tag log, hand-outs,
#                        status, Google changes, carts, maintenance, audits).
#   Reports > Maintenance and touches...: per tech and per device, for dates.
# Google is only read here: nothing about who has a device changes from it.

$script:MaintenancePath = Join-Path (Split-Path -Parent $script:AssignPath) 'maintenance.csv'
$script:AuditsDir = Join-Path (Split-Path -Parent $script:AssignPath) 'audits'
$script:MaintenanceHeader = 'AssetID,Serial,Type,TimestampUtc,Operator,Notes'
# Helpdesk ticket numbers for maintenance entries. A line per change, never
# rewritten: the last line for an entry (EntryUtc, AssetID, Serial, Type) wins;
# an empty Ticket clears it. maintenance.csv itself keeps its columns.
$script:MaintenanceTicketsPath = Join-Path (Split-Path -Parent $script:AssignPath) 'maintenance-tickets.csv'
$script:MaintenanceTicketsHeader = 'EntryUtc,AssetID,Serial,Type,Ticket,TimestampUtc,Operator'
# What a maintenance entry can be. MaintenanceTypes in config.json replaces it.
$script:DefaultMaintenanceTypes = @('Cleaned', 'Inspected / tested', 'Screen replaced', 'Keyboard replaced', 'Battery replaced',
    'Charging port repaired', 'Hinge or case repaired', 'Powerwashed / re-enrolled', 'Sent for repair', 'Back from repair', 'Other')
$script:AuditStaleDays = 30

# ---------------------------------------------------------------- maintenance

function Get-MaintenanceTypes {
    $t = @($cfg.MaintenanceTypes | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() })
    if ($t.Count) { return $t }
    return $script:DefaultMaintenanceTypes
}

function ConvertTo-TicketNumber([string]$Text) {
    # A helpdesk ticket number: digits only (spaces and a leading # are
    # dropped); '' for none. Anything else throws.
    $t = ("$Text".Trim() -replace '^#', '') -replace '\s', ''
    if (-not $t) { return '' }
    if ($t -notmatch '^\d{1,12}$') { throw "A ticket number is digits only (up to 12): '$("$Text".Trim())'." }
    return $t
}

function Add-MaintenanceRow {
    # One maintenance (or audit) entry. -Type 'Audited' is what an audit scan
    # writes. -Ticket: its helpdesk ticket number (maintenance-tickets.csv).
    # Returns the entry: @{ When; AssetId; Serial; Type }.
    param([string]$AssetId, [string]$Serial, [string]$Type, [string]$Notes = '', [string]$Ticket = '')
    if (-not "$AssetId$Serial".Trim()) { throw 'No device to log.' }
    if (-not "$Type".Trim()) { throw 'Pick what was done.' }
    $tk = ConvertTo-TicketNumber $Ticket
    if (-not (Test-Path -LiteralPath $script:MaintenancePath)) { Set-Content -LiteralPath $script:MaintenancePath -Value $script:MaintenanceHeader -Encoding UTF8 }
    $n = ("$Notes".Trim() -replace '\s*\r?\n\s*', ' ')
    $when = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $f = @($AssetId, $Serial, "$Type".Trim(), $when, $script:OperatorName, $n)
    Add-LogLines $script:MaintenancePath @((($f | ForEach-Object { ConvertTo-CsvField $_ }) -join ','))
    $e = @{ When = $when; AssetId = "$AssetId"; Serial = "$Serial"; Type = "$Type".Trim() }
    if ($tk) { $null = Set-MaintenanceTicket -Entry $e -Ticket $tk }
    return $e
}

function Get-MaintenanceTicketKey([string]$When, [string]$AssetId, [string]$Serial, [string]$Type) {
    return "$When|$AssetId|$("$Serial".Trim().ToUpperInvariant())|$Type"
}

function Set-MaintenanceTicket {
    # Sets (or, with '', clears) the ticket of one maintenance entry
    # (@{ When; AssetId; Serial; Type }): a new line, nothing overwritten.
    # Returns the ticket number as saved.
    param($Entry, [string]$Ticket = '')
    if (-not $Entry -or -not "$($Entry.When)") { throw 'No maintenance entry picked.' }
    $tk = ConvertTo-TicketNumber $Ticket
    $p = $script:MaintenanceTicketsPath
    if (-not (Test-Path -LiteralPath $p)) { Set-Content -LiteralPath $p -Value $script:MaintenanceTicketsHeader -Encoding UTF8 }
    $f = @("$($Entry.When)", "$($Entry.AssetId)", "$($Entry.Serial)", "$($Entry.Type)", $tk,
           [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $script:OperatorName)
    Add-LogLines $p @((($f | ForEach-Object { ConvertTo-CsvField $_ }) -join ','))
    return $tk
}

function Get-MaintenanceTickets {
    # Entry key (Get-MaintenanceTicketKey) -> its ticket now ('' once cleared).
    # -AssetId / -Serial: only that device's lines are read.
    param([string]$AssetId = '', [string]$Serial = '')
    $map = @{}
    $p = $script:MaintenanceTicketsPath
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { return $map }
    $sk = "$Serial".Trim().ToUpperInvariant()
    $rows = if ($AssetId -or $sk) { @(Find-CsvRows $p $AssetId $sk) } else { @(Import-CsvFile $p) }
    foreach ($r in $rows) { $map[(Get-MaintenanceTicketKey "$($r.EntryUtc)" "$($r.AssetID)" "$($r.Serial)" "$($r.Type)")] = "$($r.Ticket)" }
    return $map
}

# The district helpdesk's ticket page, used when config.json has no
# HelpdeskTicketUrl ("" there turns the links off).
$script:DefaultTicketUrl = 'https://os.suzorit.com/apps/customer-support/tickets/{ticket}'

function Get-TicketUrl([string]$Ticket) {
    # HelpdeskTicketUrl (config.json, else $script:DefaultTicketUrl), with
    # {ticket} in it, filled in; '' when it is empty (or isn't an http(s)
    # address).
    $u = if ($cfg -and $cfg.Contains('HelpdeskTicketUrl')) { "$($cfg.HelpdeskTicketUrl)".Trim() } else { $script:DefaultTicketUrl }
    if (-not "$Ticket".Trim() -or -not $u -or $u -notmatch '^https?://' -or $u -notlike '*{ticket}*') { return '' }
    return $u.Replace('{ticket}', [Uri]::EscapeDataString("$Ticket".Trim()))
}

function Format-TicketHtml([string]$Ticket) {
    # '#1234' for a page: a link to the ticket when HelpdeskTicketUrl is set.
    if (-not "$Ticket".Trim()) { return '' }
    $text = ConvertTo-HtmlText "#$("$Ticket".Trim())"
    $url = Get-TicketUrl $Ticket
    if ($url) { return ('<a href="{0}">{1}</a>' -f ((ConvertTo-HtmlText $url) -replace '"', '&quot;'), $text) }
    return $text
}

function Set-TicketBoxDigits($Box) {
    # A ticket box takes digits only: anything else typed or pasted is dropped.
    $Box.MaxLength = 12
    $Box.Add_TextChanged({
        $c = $this.Text -replace '\D', ''
        if ($c -ne $this.Text) { $this.Text = $c; $this.SelectionStart = $c.Length }
    })
}

function Show-MaintenanceDialog {
    # Log maintenance for one or more devices (@{ AssetId; Serial } each).
    # Returns how many were logged, or 0. -Test gets the built window, never shown.
    param($Targets, $Owner = $null, [scriptblock]$Test = $null, [string]$Notes = '')
    $ts = @(@($Targets) | Where-Object { $_ -and "$($_.AssetId)$($_.Serial)" })
    if (-not $ts.Count) { return 0 }
    $what = if ($ts.Count -eq 1) { $(if ($ts[0].AssetId) { "$($ts[0].AssetId) (serial $($ts[0].Serial))" } else { "serial $($ts[0].Serial)" }) } else { "$($ts.Count) devices" }
    # One device: its earlier maintenance is listed under the new entry, and
    # the ticket of the one picked can be set or changed there.
    $single = ($ts.Count -eq 1)
    $H = if ($single) { 486 } else { 290 }
    $dlg = New-SmallDialog 'Log maintenance' 560 $H
    $null = Add-DialogControl $dlg 'Label' '' "What was done to $what. It goes in the device's touch history and the Maintenance and touches report." 14 12 532 36
    $null = Add-DialogControl $dlg 'Label' '' 'What was done' 14 56 340 20
    $cbo = Add-DialogControl $dlg 'ComboBox' 'cboMaintType' '' 14 78 340 24
    $cbo.DropDownStyle = 'DropDownList'
    foreach ($t in @(Get-MaintenanceTypes)) { [void]$cbo.Items.Add($t) }
    $cbo.SelectedIndex = 0
    $null = Add-DialogControl $dlg 'Label' '' 'Helpdesk ticket # (optional)' 368 56 178 20
    $tk = Add-DialogControl $dlg 'TextBox' 'txtMaintTicket' '' 368 78 178 24
    Set-TicketBoxDigits $tk
    $null = Add-DialogControl $dlg 'Label' '' 'Notes (optional): parts, what was wrong' 14 112 532 20
    $txt = Add-DialogControl $dlg 'TextBox' 'txtMaintNotes' '' 14 134 532 80
    $txt.Multiline = $true; $txt.MaxLength = 300; $txt.ScrollBars = 'Vertical'
    # From a check-in banner: what the student said came back wrong.
    if ($Notes) { $txt.Text = $Notes }
    $script:MaintDlg = @{ Dialog = $dlg; Target = $ts[0]; List = $null; Ticket = $null; Say = $null }
    if ($single) {
        $null = Add-DialogControl $dlg 'Label' '' 'Earlier maintenance on this device' 14 228 532 20
        $lv = New-ManList $dlg 'lvMaintPast' 14 250 532 130 @('When', 124, 'What', 170, 'Ticket', 80, 'By', 130)
        $lv.MultiSelect = $false
        $null = Add-DialogControl $dlg 'Label' '' 'Ticket # for the one picked' 14 394 170 20
        $pt = Add-DialogControl $dlg 'TextBox' 'txtPastTicket' '' 186 390 120 24
        Set-TicketBoxDigits $pt
        $bSet = Add-DialogControl $dlg 'Button' 'btnSetTicket' 'Save ticket' 314 388 100 28
        $say = Add-DialogControl $dlg 'Label' 'lblTicketSaved' '' 420 394 126 20
        $script:MaintDlg.List = $lv; $script:MaintDlg.Ticket = $pt; $script:MaintDlg.Say = $say; $script:MaintDlg.Set = $bSet
        $script:MaintDlg.Fill = {
            param([string]$Pick = '')
            $m = $script:MaintDlg; $t = $m.Target
            $m.List.BeginUpdate(); $m.List.Items.Clear()
            foreach ($r in @(Get-TouchRows -AssetId ([string]$t.AssetId) -Serial ([string]$t.Serial) | Where-Object { $_.Kind -eq 'Maintenance' })) {
                $it = New-Object System.Windows.Forms.ListViewItem((Format-ReportDate $r.When))
                foreach ($c in @($r.What, $(if ($r.Ticket) { "#$($r.Ticket)" } else { '' }), $r.By)) { [void]$it.SubItems.Add([string]$c) }
                $it.Tag = $r
                [void]$m.List.Items.Add($it)
                if ($Pick -and (Get-MaintenanceTicketKey $r.Entry.When $r.Entry.AssetId $r.Entry.Serial $r.Entry.Type) -eq $Pick) { $it.Selected = $true }
            }
            $m.List.EndUpdate()
            $m.Set.Enabled = ($m.List.SelectedItems.Count -eq 1)
        }
        $lv.Add_SelectedIndexChanged({
            $m = $script:MaintDlg
            $one = ($m.List.SelectedItems.Count -eq 1)
            $m.Set.Enabled = $one
            $m.Ticket.Text = if ($one) { [string]$m.List.SelectedItems[0].Tag.Ticket } else { '' }
            $m.Say.Text = ''
        })
        $script:MaintDlg.DoSet = {
            $m = $script:MaintDlg
            if ($m.List.SelectedItems.Count -ne 1) { return }
            $r = $m.List.SelectedItems[0].Tag
            try {
                $saved = Set-MaintenanceTicket -Entry $r.Entry -Ticket $m.Ticket.Text
                & $m.Fill (Get-MaintenanceTicketKey $r.Entry.When $r.Entry.AssetId $r.Entry.Serial $r.Entry.Type)
                $m.Say.Text = if ($saved) { "Saved #$saved." } else { 'Ticket cleared.' }
            } catch { $m.Say.Text = 'Not saved.'; [void][System.Windows.Forms.MessageBox]::Show($m.Dialog, "$($_.Exception.Message)", 'Ticket not saved', 'OK', 'Warning') }
        }
        $bSet.Add_Click({ & $script:MaintDlg.DoSet })
        & $script:MaintDlg.Fill
    }
    $yB = $H - 46
    $ok = Add-DialogControl $dlg 'Button' 'btnMaintSave' 'Log it' 338 $yB 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    # One device: tickets saved above stay saved whichever way it closes.
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' $(if ($single) { 'Close' } else { 'Cancel' }) 446 $yB 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $o = if ($Owner) { $Owner } else { $form }; $res = $dlg.ShowDialog($o) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return 0 }
        $type = [string]$cbo.SelectedItem; $notes = "$($txt.Text)"; $ticket = "$($tk.Text)"
    } finally { $dlg.Dispose(); $script:MaintDlg = $null }
    $n = 0
    foreach ($t in $ts) { $null = Add-MaintenanceRow -AssetId ([string]$t.AssetId) -Serial ([string]$t.Serial) -Type $type -Notes $notes -Ticket $ticket; $n++ }
    $tn = ConvertTo-TicketNumber $ticket
    $sw = if (${function:Request-SolarWindsSync}) { Request-SolarWindsSync @($ts | ForEach-Object { [string]$_.AssetId } | Where-Object { $_ }) } else { '' }
    Set-Status 'MAINTENANCE LOGGED' "$type logged for $what$(if ($tn) { " (ticket #$tn)" }).$sw" 'ok'
    return $n
}

# ---------------------------------------------------------------- touch history

function Get-TouchRows {
    <#
        Every recorded touch, from the station's logs: When (UTC text), Kind,
        What, By, Note, AssetId, Serial. -AssetId / -Serial: only that device.
        Kinds: Tagging, Hand-out, Check-in, Status, Google, Jamf, Cart, Maintenance,
        Audit. Student names are left out (the ID is enough to look them up).
    #>
    param([string]$AssetId = '', [string]$Serial = '')
    $sk = if ($Serial) { "$Serial".Trim().ToUpperInvariant() } else { '' }
    $one = [bool]($AssetId -or $sk)
    $hit = { param($a, $s) (-not $one) -or ($AssetId -and "$a" -eq $AssetId) -or ($sk -and "$s".Trim().ToUpperInvariant() -eq $sk) }
    $out = New-Object System.Collections.ArrayList
    # Ticket: a maintenance entry's helpdesk ticket; Entry: what Set-MaintenanceTicket needs for it.
    $add = { param($When, $Kind, $What, $By, $Note, $A, $S, $T = '', $E = $null) [void]$out.Add([pscustomobject]@{ When = "$When"; Kind = $Kind; What = $What; By = "$By"; Note = "$Note"; AssetId = "$A"; Serial = "$S"; Ticket = "$T"; Entry = $E }) }
    # One device: only its rows are read in (Find-CsvRows), so a look-up
    # doesn't slow down as the logs grow. $hit still checks each one.
    $read = { param($p) if ($p -and (Test-Path -LiteralPath $p)) { if ($one) { @(Find-CsvRows $p $AssetId $sk) } else { @(Import-CsvFile $p) } } else { @() } }
    foreach ($r in (& $read $script:AssignPath)) {
        if (-not (& $hit $r.AssetID $r.Serial)) { continue }
        $w = switch ("$($r.Status)") { 'Assigned' { 'Tagged' } 'Reprint' { 'Label reprinted' } 'Void' { 'Tag voided' } default { "$($r.Status)" } }
        & $add $r.TimestampUtc 'Tagging' $w $r.Operator $r.Notes $r.AssetID $r.Serial
    }
    foreach ($r in (& $read $script:IssuePath)) {
        if (-not (& $hit $r.AssetID $r.Serial)) { continue }
        if ("$($r.Action)" -eq 'Issued') { & $add $r.TimestampUtc 'Hand-out' "Handed out to $($r.StudentID)" $r.Operator $r.Notes $r.AssetID $r.Serial }
        elseif ("$($r.Action)" -eq 'Returned') { & $add $r.TimestampUtc 'Check-in' "Checked in from $($r.StudentID)" $r.Operator $r.Notes $r.AssetID $r.Serial }
    }
    foreach ($r in (& $read $script:ConditionPath)) {
        if (-not (& $hit $r.AssetID $r.Serial)) { continue }
        $w = if ("$($r.Status)") { "Marked $(Get-ConditionLabel "$($r.Status)")" } else { 'Back in service' }
        & $add $r.TimestampUtc 'Status' $w $r.Operator $r.Notes $r.AssetID $r.Serial
    }
    # One Google (or Jamf) action can write several rows (status, then notes): one touch.
    foreach ($src in @(@{ Kind = 'Google'; Path = $script:GoogleChangesPath }, @{ Kind = 'Jamf'; Path = $script:JamfChangesPath })) {
    $g = [ordered]@{}
    foreach ($r in (& $read $src.Path)) {
        if (-not (& $hit $r.AssetID $r.Serial)) { continue }
        $k = "$($r.TimestampUtc)|$($r.Operator)|$($r.AssetID)|$($r.Serial)"
        if (-not $g.Contains($k)) { $g[$k] = @{ R = $r; F = New-Object System.Collections.ArrayList; Bad = $false } }
        $f = if ("$($r.Field)" -eq 'Status') { "status $($r.After)" } else { "$($r.Field)".ToLowerInvariant() }
        if (-not $g[$k].F.Contains($f)) { [void]$g[$k].F.Add($f) }
        if ("$($r.Result)" -like 'failed*') { $g[$k].Bad = $true }
    }
    foreach ($e in $g.Values) {
        $r = $e.R
        & $add $r.TimestampUtc $src.Kind ("$($src.Kind): $(@($e.F) -join ', ')" + $(if ($e.Bad) { ' (failed)' } else { '' })) $r.Operator '' $r.AssetID $r.Serial
    }
    }
    foreach ($r in (& $read $script:CartLogPath)) {
        if (-not (& $hit $r.AssetID $r.Serial)) { continue }
        & $add $r.TimestampUtc 'Cart' "$($r.Action) cart $($r.CartID)$(if ("$($r.Slot)") { " slot $($r.Slot)" })" $r.Operator $r.Notes $r.AssetID $r.Serial
    }
    $tix = if ($one) { Get-MaintenanceTickets -AssetId $AssetId -Serial $sk } else { Get-MaintenanceTickets }
    foreach ($r in (& $read $script:MaintenancePath)) {
        if (-not (& $hit $r.AssetID $r.Serial)) { continue }
        $kind = if ("$($r.Type)" -eq 'Audited') { 'Audit' } else { 'Maintenance' }
        $tk = ''; $e = $null
        if ($kind -eq 'Maintenance') {
            $e = @{ When = "$($r.TimestampUtc)"; AssetId = "$($r.AssetID)"; Serial = "$($r.Serial)"; Type = "$($r.Type)" }
            $k = Get-MaintenanceTicketKey $e.When $e.AssetId $e.Serial $e.Type
            if ($tix.ContainsKey($k)) { $tk = $tix[$k] }
        }
        & $add $r.TimestampUtc $kind "$($r.Type)" $r.Operator $r.Notes $r.AssetID $r.Serial $tk $e
    }
    return @($out | Sort-Object When -Descending)
}

function Get-TouchSummary([string]$AssetId, [string]$Serial) {
    # @{ Count; Last (row or $null); Maintenance; LastMaintenance } for the Manage text.
    $rows = @(Get-TouchRows -AssetId $AssetId -Serial $Serial)
    $m = @($rows | Where-Object { $_.Kind -eq 'Maintenance' })
    return @{ Count = $rows.Count; Last = $(if ($rows.Count) { $rows[0] } else { $null }); Maintenance = $m.Count; LastMaintenance = $(if ($m.Count) { $m[0] } else { $null }) }
}

function Export-DeviceTouchHistory {
    # The touch history page for one device; returns @{ Path; Count }.
    param([string]$AssetId = '', [string]$Serial = '')
    $rows = @(Get-TouchRows -AssetId $AssetId -Serial $Serial)
    $h = { param($s) ConvertTo-HtmlText ([string]$s) }
    $name = if ($AssetId) { "$AssetId$(if ($Serial) { " (serial $Serial)" })" } else { "serial $Serial" }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Touch history</title><style>')
    [void]$sb.AppendLine((Get-ReportCss))
    [void]$sb.AppendLine('</style></head><body>')
    [void]$sb.AppendLine(('<h1>Touch history: {0}</h1>' -f (& $h $name)))
    $m = @($rows | Where-Object { $_.Kind -eq 'Maintenance' }).Count
    $techs = @($rows | ForEach-Object { $_.By } | Where-Object { $_ } | Select-Object -Unique).Count
    [void]$sb.AppendLine(('<div class="sub">{0} touches, {1} of them maintenance, by {2} people. Made {3} by {4}.</div>' -f $rows.Count, $m, $techs, (& $h (Get-Date -Format 'yyyy-MM-dd h:mm tt')), (& $h $script:OperatorName)))
    if (-not $rows.Count) { [void]$sb.AppendLine('<p class="empty">Nothing recorded for this device at this station.</p>') }
    else {
        [void]$sb.AppendLine('<table><thead><tr><th>When</th><th>Kind</th><th>What</th><th>Ticket</th><th>By</th><th>Note</th></tr></thead><tbody>')
        foreach ($r in $rows) {
            [void]$sb.AppendLine(('<tr><td>{0}</td><td>{1}</td><td>{2}</td><td>{3}</td><td>{4}</td><td>{5}</td></tr>' -f (& $h (Format-ReportDate $r.When)), (& $h $r.Kind), (& $h $r.What), (Format-TicketHtml $r.Ticket), (& $h $r.By), (& $h $r.Note)))
        }
        [void]$sb.AppendLine('</tbody></table>')
    }
    [void]$sb.AppendLine('</body></html>')
    $safe = ("$(if ($AssetId) { $AssetId } else { $Serial })" -replace '[^\w-]', '_')
    $path = Join-Path (Get-ReportsFolder) ('touches-{0}-{1}.html' -f $safe, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Set-Content -LiteralPath $path -Value $sb.ToString() -Encoding UTF8
    return @{ Path = $path; Count = $rows.Count }
}

function Export-TouchReport {
    # Reports > Maintenance and touches...: what each person did, which
    # devices get touched most, and every maintenance entry, From..To (local
    # dates, both included). Returns @{ Path; Touches; Maintenance; Devices }.
    param([datetime]$From, [datetime]$To)
    $fromU = $From.Date.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss')
    $toU = $To.Date.AddDays(1).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss')
    $rows = @(Get-TouchRows | Where-Object { $_.When.Length -ge 19 -and [string]::CompareOrdinal($_.When.Substring(0, 19), $fromU) -ge 0 -and [string]::CompareOrdinal($_.When.Substring(0, 19), $toU) -lt 0 })
    $kinds = @('Tagging', 'Hand-out', 'Check-in', 'Status', 'Google', 'Jamf', 'Cart', 'Maintenance', 'Audit')
    $h = { param($s) ConvertTo-HtmlText ([string]$s) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Maintenance and touches</title><style>')
    [void]$sb.AppendLine((Get-ReportCss))
    [void]$sb.AppendLine('</style></head><body><h1>Maintenance and touches</h1>')
    [void]$sb.AppendLine(('<div class="sub">{0} to {1}. {2} touches on {3} devices. Made {4} by {5}.</div>' -f $From.ToString('yyyy-MM-dd'), $To.ToString('yyyy-MM-dd'), $rows.Count,
        @($rows | ForEach-Object { if ($_.AssetId) { $_.AssetId } else { $_.Serial } } | Select-Object -Unique).Count, (& $h (Get-Date -Format 'yyyy-MM-dd h:mm tt')), (& $h $script:OperatorName)))

    [void]$sb.AppendLine('<h2 class="first">By person</h2>')
    if (-not $rows.Count) { [void]$sb.AppendLine('<p class="empty">Nothing recorded in these dates.</p>') }
    else {
        [void]$sb.AppendLine('<table><thead><tr><th>Who</th>' + (($kinds | ForEach-Object { "<th class=`"n`">$_</th>" }) -join '') + '<th class="n">All</th><th class="n">Devices</th></tr></thead><tbody>')
        foreach ($p in @($rows | Group-Object By | Sort-Object Count -Descending)) {
            $cells = foreach ($k in $kinds) { '<td class="n">{0}</td>' -f @($p.Group | Where-Object { $_.Kind -eq $k }).Count }
            $dev = @($p.Group | ForEach-Object { if ($_.AssetId) { $_.AssetId } else { $_.Serial } } | Select-Object -Unique).Count
            [void]$sb.AppendLine(('<tr><td>{0}</td>{1}<td class="n"><strong>{2}</strong></td><td class="n">{3}</td></tr>' -f (& $h $(if ($p.Name) { $p.Name } else { '(unknown)' })), ($cells -join ''), $p.Count, $dev))
        }
        [void]$sb.AppendLine('</tbody></table>')
    }

    $m = @($rows | Where-Object { $_.Kind -eq 'Maintenance' })
    [void]$sb.AppendLine(('<h2>Maintenance ({0})</h2>' -f $m.Count))
    if (-not $m.Count) { [void]$sb.AppendLine('<p class="empty">No maintenance logged in these dates.</p>') }
    else {
        [void]$sb.AppendLine('<table><thead><tr><th>What</th><th class="n">Times</th><th class="n">Devices</th></tr></thead><tbody>')
        foreach ($t in @($m | Group-Object What | Sort-Object Count -Descending)) {
            [void]$sb.AppendLine(('<tr><td>{0}</td><td class="n">{1}</td><td class="n">{2}</td></tr>' -f (& $h $t.Name), $t.Count, @($t.Group | ForEach-Object { "$($_.AssetId)|$($_.Serial)" } | Select-Object -Unique).Count))
        }
        [void]$sb.AppendLine('</tbody></table>')
        [void]$sb.AppendLine('<table><thead><tr><th>When</th><th>Asset ID</th><th>Serial</th><th>What</th><th>Ticket</th><th>By</th><th>Note</th></tr></thead><tbody>')
        foreach ($r in $m) { [void]$sb.AppendLine(('<tr><td>{0}</td><td class="mono">{1}</td><td class="mono">{2}</td><td>{3}</td><td>{4}</td><td>{5}</td><td>{6}</td></tr>' -f (& $h (Format-ReportDate $r.When)), (& $h $r.AssetId), (& $h $r.Serial), (& $h $r.What), (Format-TicketHtml $r.Ticket), (& $h $r.By), (& $h $r.Note))) }
        [void]$sb.AppendLine('</tbody></table>')
    }

    [void]$sb.AppendLine('<h2>Most touched devices</h2>')
    $byDev = @($rows | Group-Object { if ($_.AssetId) { $_.AssetId } else { "serial $($_.Serial)" } } | Sort-Object Count -Descending | Select-Object -First 25)
    if (-not $byDev.Count) { [void]$sb.AppendLine('<p class="empty">None.</p>') }
    else {
        [void]$sb.AppendLine('<table><thead><tr><th>Device</th><th class="n">Touches</th><th class="n">Maintenance</th><th>Last</th><th>By</th></tr></thead><tbody>')
        foreach ($d in $byDev) {
            $last = @($d.Group | Sort-Object When -Descending)[0]
            [void]$sb.AppendLine(('<tr><td class="mono">{0}</td><td class="n">{1}</td><td class="n">{2}</td><td>{3}: {4}</td><td>{5}</td></tr>' -f (& $h $d.Name), $d.Count, @($d.Group | Where-Object { $_.Kind -eq 'Maintenance' }).Count, (& $h (Format-ReportDate $last.When)), (& $h $last.What), (& $h $last.By)))
        }
        [void]$sb.AppendLine('</tbody></table>')
    }
    [void]$sb.AppendLine('<p class="note">Put together from the station''s own logs: the tag log, hand-outs and check-ins, device status, Google changes, carts, maintenance and audits.</p>')
    [void]$sb.AppendLine('</body></html>')
    $path = Join-Path (Get-ReportsFolder) ('touches-report-{0}.html' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Set-Content -LiteralPath $path -Value $sb.ToString() -Encoding UTF8
    return @{ Path = $path; Touches = $rows.Count; Maintenance = $m.Count; Devices = $byDev.Count }
}

function Show-TouchReportDialog {
    # Pick the dates (the last 30 days to start). -Test gets the built window.
    param($Owner = $form, [scriptblock]$Test = $null)
    $dlg = New-SmallDialog 'Maintenance and touches' 420 190
    $null = Add-DialogControl $dlg 'Label' '' 'What each person did to devices, which devices get touched most, and every maintenance entry logged. Opens in the browser.' 14 12 392 36
    $null = Add-DialogControl $dlg 'Label' '' 'From' 14 62 50 20
    $dFrom = Add-DialogControl $dlg 'DateTimePicker' 'dtFrom' '' 64 58 140 24
    $dFrom.Format = 'Short'; $dFrom.Value = (Get-Date).Date.AddDays(-30)
    $null = Add-DialogControl $dlg 'Label' '' 'To' 218 62 30 20
    $dTo = Add-DialogControl $dlg 'DateTimePicker' 'dtTo' '' 250 58 140 24
    $dTo.Format = 'Short'; $dTo.Value = (Get-Date).Date
    $ok = Add-DialogControl $dlg 'Button' 'btnMake' 'Make report' 198 144 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 306 144 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($Owner) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        $f = $dFrom.Value.Date; $t = $dTo.Value.Date
    } finally { $dlg.Dispose() }
    if ($t -lt $f) { $x = $f; $f = $t; $t = $x }
    $out = Export-TouchReport -From $f -To $t
    Set-Status 'MAINTENANCE AND TOUCHES' "$($out.Touches) touches, $($out.Maintenance) maintenance, $($f.ToString('yyyy-MM-dd')) to $($t.ToString('yyyy-MM-dd')). Opening $([IO.Path]::GetFileName($out.Path))." 'ok'
    if (-not $Test) { Start-Process $out.Path }
    return $out
}

# ---------------------------------------------------------------- audit

function Get-AuditRow([string]$Value, [switch]$AddFromGoogle) {
    # One scanned device, looked up at the station and in Google (the same
    # look-up as Recycle), with Assigned, StudentId and Flags added.
    # -AddFromGoogle: a Chromebook Google has (asset ID and serial) that the
    # station doesn't is added to the station (Available), as Check in does.
    $row = Get-RecycleRow $Value
    $row.NotInJamf = $false
    $row.AddedFromGoogle = $false
    $g = $row.Device
    if ($AddFromGoogle -and -not $row.Target.Tagged -and $g -and "$($g.Source)" -ne 'Jamf' -and ${function:Add-WorkspaceDevice} -and -not (${function:Test-OfficeMode} -and (Test-OfficeMode))) {
        $ga = "$($g.AssetId)".Trim(); $gs = Get-CleanSerial "$($g.Serial)"
        # An asset ID the station already uses for another serial is left as it is (flagged).
        if ($ga -and $gs -and -not $script:AssignedById.ContainsKey($ga)) {
            try {
                $null = Add-WorkspaceDevice $g 'found in an audit'
                $row.Target = Resolve-ManageTarget $ga
                $row.Station = Get-RecycleStationText $row.Target
                $row.AddedFromGoogle = $true
            } catch { $row.Problem = "Not added to the station: $($_.Exception.Message)" }
        }
    }
    # An iPad (or a serial Google doesn't know) looked up in Jamf (26-Jamf.ps1).
    if (${function:Add-JamfToAuditRow}) { Add-JamfToAuditRow $row }
    $t = $row.Target
    $row.StudentId = ''
    $row.Assigned = if (-not $t.Tagged) { 'Not tagged here' } else { Get-RecycleStationText $t }
    if ($t.Tagged -and $script:IssuedByAsset.ContainsKey($t.AssetId)) {
        $iss = $script:IssuedByAsset[$t.AssetId]
        $row.StudentId = [string]$iss.StudentId
        $row.Assigned = "$($iss.Name) ($($iss.StudentId))"
    }
    $row.Flags = @(Get-AuditFlags $row)
    return $row
}

function Get-AuditFlags($Row) {
    # What doesn't add up for one audited device, in a few words each.
    $t = $Row.Target; $d = $Row.Device
    if ($d -and "$($d.Source)" -eq 'Jamf') { return @(Get-JamfAuditFlags $Row) }
    $f = New-Object System.Collections.ArrayList
    if ($Row.AddedFromGoogle) { [void]$f.Add('Added to the station from Google') }
    if (-not $t.Tagged) { [void]$f.Add('Not tagged here') }
    if (-not $d -and $Row.NotInJamf) { [void]$f.Add('Not in Jamf'); return @($f) }
    # An iPad, Windows device or other hardware: the station is all there is.
    if (-not $d -and $Row.StationOnly) { return @($f) }
    if (-not $d) { [void]$f.Add('Not in Google'); return @($f) }
    $st = "$($d.Status)"
    $cond = if ($t.Tagged) { Get-DeviceCondition $t.AssetId } else { $null }
    if ($Row.StudentId -and $st -ne 'ACTIVE') { [void]$f.Add("Handed out here, but $st in Google") }
    if ($cond -and $cond.Status -eq 'Stolen') { [void]$f.Add('REPORTED STOLEN') }
    if ($cond -and $cond.Status -eq 'Decommissioned' -and $st -eq 'ACTIVE') { [void]$f.Add('Decommissioned here, still active in Google') }
    if ($t.Tagged -and "$($d.AssetId)" -and "$($d.AssetId)" -ne $t.AssetId) { [void]$f.Add("Google has asset ID $($d.AssetId)") }
    if ($t.Tagged -and -not "$($d.AssetId)") { [void]$f.Add('No asset ID in Google') }
    if ($Row.StudentId -and $Row.LastUser) {
        $i = Get-StudentInfo $Row.StudentId
        $dom = ''; try { $dom = Get-StudentEmailDomain } catch { }
        $mail = if ($i -and "$($i.Email)") { "$($i.Email)" } elseif ($dom) { "$($Row.StudentId)@$dom" } else { '' }
        if ($Row.LastUser -eq '(personal account)' -or ($mail -and $Row.LastUser -ne $mail)) { [void]$f.Add('Last used by someone else') }
    }
    $sync = [DateTime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ($st -eq 'ACTIVE' -and "$($d.LastSync)" -and [DateTime]::TryParse("$($d.LastSync)", [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$sync)) {
        $days = [int]([DateTime]::UtcNow - $sync).TotalDays
        if ($days -ge $script:AuditStaleDays) { [void]$f.Add("No sync for $days days") }
    }
    $aue = [DateTime]::MinValue
    if ("$($d.AutoUpdateThrough)" -and [DateTime]::TryParse("$($d.AutoUpdateThrough)", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$aue) -and $aue -lt (Get-Date).Date) {
        [void]$f.Add("Updates ended $($aue.ToString('yyyy-MM'))")
    }
    return @($f)
}

function Get-AuditCells($Row) {
    $t = $Row.Target; $d = $Row.Device
    $asset = if ($t.AssetId) { $t.AssetId } else { '' }
    $serial = if ($t.Serial) { $t.Serial } else { $t.Input }
    $flags = @($Row.Flags) -join '; '
    if ($Row.Missing) { return @($asset, $serial, $Row.Assigned, 'MISSING', '', '', '', '', '', $flags) }
    if (-not $d -and $Row.StationOnly) { return @($asset, $serial, $Row.Assigned, "$($Row.Type): station only", '', '', '', '', '', $(if ($Row.Problem -like 'Jamf:*') { "$flags; $($Row.Problem)".Trim('; ') } else { $flags })) }
    if (-not $d -and $Row.NotInJamf) { return @($asset, $serial, $Row.Assigned, 'NOT IN JAMF', '', '', '', '', '', $flags) }
    if (-not $d) { return @($asset, $serial, $Row.Assigned, 'NOT FOUND', '', '', '', '', '', $(if ($Row.Problem) { "$flags; $($Row.Problem)" } else { $flags })) }
    $sync = if ("$($d.LastSync)") { Format-LocalTime "$($d.LastSync)" } else { '' }
    $ou = if ("$($d.Source)" -eq 'Jamf') { [string]$d.Location } else { Format-OuName ([string]$d.OU) }
    return @($asset, $serial, $Row.Assigned, [string]$d.Status, [string]$d.OsVersion, $Row.LastUsed, $Row.LastUser, $sync, $ou, $flags)
}

function Add-AuditFileRow([string]$Path, $Row) {
    # The audit as it goes: one line per scan in data\audits\audit-<when>.csv,
    # and an 'Audited' touch for the device.
    if (-not (Test-Path -LiteralPath $script:AuditsDir)) { $null = New-Item -ItemType Directory -Path $script:AuditsDir }
    if (-not (Test-Path -LiteralPath $Path)) { Set-Content -LiteralPath $Path -Value 'ScannedUtc,Operator,AssetID,Serial,StudentID,AtStation,GoogleStatus,Model,OsVersion,LastUsed,LastUser,LastSync,OU,Flags,LabelCheck' -Encoding UTF8 }
    $t = $Row.Target; $d = $Row.Device
    $at = if ($Row.StudentId) { 'Handed out' } else { [string]$Row.Assigned }
    $f = @([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $script:OperatorName, $t.AssetId, $(if ($t.Serial) { $t.Serial } else { $t.Input }), $Row.StudentId, $at,
           $(if ($d) { $d.Status } elseif ($Row.NotInJamf) { 'NOT IN JAMF' } elseif ($Row.StationOnly) { "$($Row.Type): station only" } else { 'NOT FOUND' }), $(if ($d) { $d.Model } else { '' }), $(if ($d) { $d.OsVersion } else { '' }), $Row.LastUsed, $Row.LastUser, $(if ($d) { $d.LastSync } else { '' }), $(if ($d) { $d.OU } else { '' }), (@($Row.Flags) -join '; '), "$($Row.LabelCheck)")
    Add-LogLines $Path @((($f | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    try { $null = Add-MaintenanceRow -AssetId ([string]$t.AssetId) -Serial $(if ($t.Serial) { [string]$t.Serial } else { [string]$t.Input }) -Type 'Audited' -Notes ([IO.Path]::GetFileNameWithoutExtension($Path)) } catch { }
    # SolarWinds' service date: queued, sent while idle (45-SolarWindsSync.ps1).
    if ($t.AssetId -and ${function:Add-SolarWindsAuditQueue}) { try { $null = Add-SolarWindsAuditQueue @([string]$t.AssetId) } catch { } }
}

# ---------------------------------------------------------------- Check labels
#
# Is the label on the right device? The audit's first scan is the label (the
# asset tag, or the serial printed on it); the second is the serial barcode on
# the maker's sticker, which only the device itself carries. A device whose
# sticker serial isn't the serial its label was paired with is flagged, and
# the row is the device in hand: what that serial is tagged as here, and what
# Google says about it.

function Resolve-LabelScan([string]$Value) {
    # What a scanned label says: @{ Ok; Input; AssetId; Serial }. Ok only for a
    # device tagged at this station: an untagged one has no label to check.
    $v = "$Value".Trim()
    $d = Resolve-Device $v
    if ($d.State -eq 'tagged') { return @{ Ok = $true; Input = $v; AssetId = $d.AssetId; Serial = $d.Serial } }
    return @{ Ok = $false; Input = $v; AssetId = ''; Serial = '' }
}

function Test-AssetTagScan([string]$Value) {
    # A scan that is an asset ID (used or not), not a serial.
    $v = "$Value".Trim()
    if (-not $v) { return $false }
    if (Find-TaggedAssetId $v) { return $true }
    return [bool](Get-AssetIdMatch $v)
}

function Get-LabelCheckRow($Label, [string]$Sticker) {
    <#
        The audit row for a label check, or $null when the sticker serial is
        known to neither the station nor Google (most likely another barcode on
        the sticker: a part number or a MAC address).
    #>
    $sn = Get-CleanSerial $Sticker
    if (-not $sn) { return $null }
    if ($sn.ToUpperInvariant() -eq "$($Label.Serial)".ToUpperInvariant()) {
        $row = Get-AuditRow $Label.AssetId
        $row.LabelCheck = 'OK'; $row.LabelFlag = ''
        return $row
    }
    $row = Get-AuditRow $sn
    if (-not $row.Target.Tagged -and -not $row.Device) { return $null }
    $mine = if ($row.Target.Tagged) { "; this device is $($row.Target.AssetId)" } else { '' }
    $row.LabelFlag = "Wrong label: $($Label.AssetId) belongs to serial $($Label.Serial)$mine"
    $row.LabelCheck = "WRONG ($($Label.AssetId))"
    $row.Flags = @(@($row.LabelFlag) + @($row.Flags))
    return $row
}

function Export-AuditPage($Rows, [string]$Title = 'Device audit', $Missing = @(), [string]$Expected = '') {
    # A printable page of the audit list; returns @{ Path; Count; Flagged }.
    $rs = @($Rows)
    $h = { param($s) ConvertTo-HtmlText ([string]$s) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Device audit</title><style>')
    [void]$sb.AppendLine((Get-ReportCss))
    [void]$sb.AppendLine('tr.flag td { background: #fff8e1; }</style></head><body>')
    [void]$sb.AppendLine(('<h1>{0}</h1>' -f (& $h $Title)))
    $flagged = @($rs | Where-Object { @($_.Flags).Count }).Count
    $byStatus = @($rs | Group-Object { if ($_.Device) { [string]$_.Device.Status } elseif ($_.NotInJamf) { 'NOT IN JAMF' } elseif ($_.StationOnly) { "$($_.Type): station only" } else { 'NOT FOUND' } } | ForEach-Object { "$($_.Name) $($_.Count)" }) -join ', '
    $checked = @($rs | Where-Object { "$($_.LabelCheck)" }).Count
    $wrong = @($rs | Where-Object { "$($_.LabelCheck)" -like 'WRONG*' }).Count
    $labels = if ($checked) { " Labels checked: $checked, $wrong wrong." } else { '' }
    [void]$sb.AppendLine(('<div class="sub">{0} devices scanned ({1}); {2} flagged.{5} Made {3} by {4}.</div>' -f $rs.Count, (& $h $byStatus), $flagged, (& $h (Get-Date -Format 'yyyy-MM-dd h:mm tt')), (& $h $script:OperatorName), (& $h $labels)))
    [void]$sb.AppendLine('<table><thead><tr><th>Asset ID</th><th>Serial</th><th>Assigned to</th><th>Status</th><th>OS</th><th>Last used</th><th>Last user</th><th>Last sync</th><th>OU</th><th>Flags</th></tr></thead><tbody>')
    foreach ($r in $rs) {
        $c = @(Get-AuditCells $r)
        $cls = if (@($r.Flags).Count) { ' class="flag"' } else { '' }
        [void]$sb.AppendLine(("<tr$cls>" + (($c | ForEach-Object { '<td>{0}</td>' -f (& $h $_) }) -join '') + '</tr>'))
    }
    [void]$sb.AppendLine('</tbody></table>')
    $ms = @($Missing)
    if ($Expected) {
        [void]$sb.AppendLine(('<h2>Missing: expected ({0}), not scanned - {1}</h2>' -f (& $h $Expected), $ms.Count))
        if ($ms.Count) {
            [void]$sb.AppendLine('<table><thead><tr><th>Asset ID</th><th>Serial</th><th>Assigned to</th></tr></thead><tbody>')
            foreach ($m in $ms) { $c = @(Get-AuditCells $m); [void]$sb.AppendLine(('<tr class="flag"><td>{0}</td><td>{1}</td><td>{2}</td></tr>' -f (& $h $c[0]), (& $h $c[1]), (& $h $c[2]))) }
            [void]$sb.AppendLine('</tbody></table>')
        } else { [void]$sb.AppendLine('<p>Every expected device was scanned.</p>') }
    }
    [void]$sb.AppendLine('<p class="note">Google and Jamf are only read: nothing at the station was changed by this audit.</p></body></html>')
    $path = Join-Path (Get-ReportsFolder) ('audit-{0}.html' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Set-Content -LiteralPath $path -Value $sb.ToString() -Encoding UTF8
    return @{ Path = $path; Count = $rs.Count; Flagged = $flagged; Missing = $ms.Count }
}

function Get-SavedAudits {
    # The saved audits, newest first: Path, Name, When, Devices, Flagged, By.
    if (-not (Test-Path -LiteralPath $script:AuditsDir)) { return @() }
    $files = @(Get-ChildItem -LiteralPath $script:AuditsDir -Filter 'audit-*.csv' -File | Sort-Object Name -Descending)
    foreach ($f in $files) {
        $rows = @(Import-CsvFile $f.FullName)
        $when = [datetime]::MinValue
        $ok = [datetime]::TryParseExact(($f.BaseName -replace '^audit-', ''), 'yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$when)
        [pscustomobject]@{ Path = $f.FullName; Name = $f.Name; When = $(if ($ok) { $when } else { $f.LastWriteTime }); Devices = $rows.Count
                           Flagged = @($rows | Where-Object { "$($_.Flags)".Trim() }).Count
                           By = (@($rows | ForEach-Object { "$($_.Operator)" } | Where-Object { $_ } | Select-Object -Unique) -join ', ') }
    }
}

function Read-AuditFile([string]$Path) {
    # A saved audit as the window's rows, as they were when scanned (no
    # look-up). A device scanned twice in it shows once, as last scanned.
    $by = [ordered]@{}
    foreach ($r in @(Import-CsvFile $Path)) {
        $a = "$($r.AssetID)".Trim(); $s = "$($r.Serial)".Trim()
        $key = if ($a) { "A|$a" } else { "S|$($s.ToUpperInvariant())" }
        $t = @{ Input = $(if ($a) { $a } else { $s }); AssetId = $a; Serial = $s; Tagged = [bool]$a; Note = '' }
        $dev = $null
        $gs = "$($r.GoogleStatus)"
        $only = $gs -match '^(.+): station only$'
        $type = if ($only) { $Matches[1] } else { '' }
        if ($gs -and $gs -ne 'NOT FOUND' -and $gs -ne 'NOT IN JAMF' -and -not $only) {
            $dev = @{ Status = "$($r.GoogleStatus)"; Model = "$($r.Model)"; OsVersion = "$($r.OsVersion)"; LastSync = "$($r.LastSync)"; OU = "$($r.OU)" }
            if ($gs -like 'Jamf:*') { $dev.Source = 'Jamf'; $dev.Location = "$($r.OU)" }
        }
        $sid = "$($r.StudentID)".Trim()
        $assigned = if ($sid) { $(if ($script:Roster -and $script:Roster.ContainsKey($sid)) { "$($script:Roster[$sid]) ($sid)" } else { "Handed out ($sid)" }) } else { "$($r.AtStation)" }
        $by[$key] = @{ Target = $t; Device = $dev; Notes = ''; LastUser = "$($r.LastUser)"; LastUsed = "$($r.LastUsed)"; Problem = ''; Station = "$($r.AtStation)"
                       StudentId = $sid; Assigned = $assigned; Flags = @("$($r.Flags)" -split ';\s*' | Where-Object { $_.Trim() }); Scanned = "$($r.ScannedUtc)"
                       StationOnly = [bool]$only; Type = $type; NotInJamf = ($gs -eq 'NOT IN JAMF'); LabelCheck = "$($r.LabelCheck)"
                       LabelFlag = "$(@("$($r.Flags)" -split ';\s*' | Where-Object { $_ -like 'Wrong label:*' }) -join '')" }
    }
    return @($by.Values)
}

function Show-SavedAuditPicker {
    # Pick a saved audit: its path, or ''. -Test gets the built window.
    param($Owner = $null, [scriptblock]$Test = $null)
    $list = @(Get-SavedAudits)
    $dlg = New-SmallDialog 'Open a saved audit' 620 400
    $null = Add-DialogControl $dlg 'Label' '' 'Saved audits, newest first. Opening one shows it as it was when scanned; scans you add go in that audit. Look up again refreshes it.' 14 12 592 36
    $lv = New-ManList $dlg 'lvSavedAudits' 14 54 592 280 @('Started', 200, 'Devices', 70, 'Flagged', 70, 'By', 230)
    $lv.MultiSelect = $false
    foreach ($a in $list) {
        $it = New-Object System.Windows.Forms.ListViewItem ($a.When.ToString('ddd d MMM yyyy, h:mm tt'))
        foreach ($x in @([string]$a.Devices, [string]$a.Flagged, [string]$a.By)) { [void]$it.SubItems.Add($x) }
        $it.Tag = $a
        [void]$lv.Items.Add($it)
    }
    if ($lv.Items.Count) { $lv.Items[0].Selected = $true }
    $btnDir = Add-DialogControl $dlg 'Button' 'btnAuditsFolder' 'Open the folder' 14 350 120 32
    $btnDir.Add_Click({
        if (-not (Test-Path -LiteralPath $script:AuditsDir)) { $null = New-Item -ItemType Directory -Path $script:AuditsDir }
        Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$script:AuditsDir`""
    })
    $ok = Add-DialogControl $dlg 'Button' 'btnOpenAudit' 'Open' 398 350 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.Enabled = [bool]$lv.Items.Count
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 506 350 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $lv.Add_DoubleClick({ if ($lv.SelectedItems.Count) { $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK } })
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $o = if ($Owner) { $Owner } else { $form }; $res = $dlg.ShowDialog($o) }
        $sel = @($lv.Items | Where-Object { $_.Selected })
        if ($res -ne [System.Windows.Forms.DialogResult]::OK -or -not $sel.Count) { return '' }
        return [string]$sel[0].Tag.Path
    } finally { $dlg.Dispose() }
}

# ---------------------------------------------------------------- expected devices
#
# An audit can say what it expects to find: the Chromebooks in a Google OU
# (sub-OUs included, from the saved copy of Google's list), or the devices
# handed out to a homeroom or a grade. Expected devices not scanned yet show
# in the list as grey 'Missing' rows. Kept in memory only: nothing is saved.

function Get-AuditExpectedChoices([string]$Kind) {
    # What can be picked for OU, Homeroom or Grade, sorted.
    $set = @{}
    switch ($Kind) {
        'OU' {
            $ix = Get-WorkspaceIndex
            if ($ix) {
                foreach ($d in @($ix.Devices)) {
                    if ("$($d.Status)" -eq 'DEPROVISIONED') { continue }
                    $p = @("$($d.OU)".Trim('/') -split '/' | Where-Object { $_ })
                    for ($i = 1; $i -le $p.Count; $i++) { $set['/' + (@($p[0..($i - 1)]) -join '/')] = 1 }
                }
            }
            return @($set.Keys | Sort-Object)
        }
        'Homeroom' {
            foreach ($id in @($script:Roster.Keys)) { $i = Get-StudentInfo $id; if ($i -and "$($i.Homeroom)".Trim()) { $set["$($i.Homeroom)".Trim()] = 1 } }
            return @($set.Keys | Sort-Object)
        }
        'Grade' {
            foreach ($id in @($script:Roster.Keys)) { $i = Get-StudentInfo $id; if ($i -and "$($i.Grade)".Trim()) { $set[(Format-GradeText $i.Grade)] = 1 } }
            return @($set.Keys | Sort-Object { Get-GradeSortKey $_ }, { $_ })
        }
    }
    return @()
}

function Get-AuditExpected([string]$Kind, [string]$Value) {
    # @{ Kind; Value; Label; Items }: each item @{ AssetId; Serial; Tagged;
    # StudentId; Assigned }. OU: Chromebooks there in Google (not deprovisioned).
    # Homeroom / Grade: the devices handed out to those students.
    $v = "$Value".Trim()
    $items = New-Object System.Collections.ArrayList
    if ($Kind -eq 'OU') {
        $ix = Get-WorkspaceIndex
        foreach ($d in @($(if ($ix) { $ix.Devices }))) {
            if ("$($d.Status)" -eq 'DEPROVISIONED' -or -not (Test-OuUnder "$($d.OU)" $v)) { continue }
            $sn = "$($d.Serial)".Trim()
            $a = if ($sn) { [string]$script:AssignedBySerial[$sn] } else { '' }
            $tagged = [bool]$a
            if (-not $a) { $a = "$($d.AssetId)".Trim() }
            $sid = ''; $who = if ($tagged) { Get-RecycleStationText @{ Tagged = $true; AssetId = $a } } else { 'Not tagged here' }
            if ($tagged -and $script:IssuedByAsset.ContainsKey($a)) { $iss = $script:IssuedByAsset[$a]; $sid = [string]$iss.StudentId; $who = "$($iss.Name) ($sid)" }
            [void]$items.Add(@{ AssetId = $a; Serial = $sn; Tagged = $tagged; StudentId = $sid; Assigned = $who })
        }
        $label = "OU $v"
    } else {
        $want = if ($Kind -eq 'Grade') { Format-GradeText $v } else { $v }
        foreach ($sid in @($script:Roster.Keys | Sort-Object)) {
            $i = Get-StudentInfo $sid
            if (-not $i) { continue }
            $has = if ($Kind -eq 'Grade') { (Format-GradeText $i.Grade) -eq $want } else { "$($i.Homeroom)".Trim() -eq $want }
            if (-not $has) { continue }
            foreach ($a in @(Get-StudentDevices $sid)) {
                [void]$items.Add(@{ AssetId = [string]$a; Serial = [string]$script:AssignedById[$a]; Tagged = $true; StudentId = [string]$sid; Assigned = "$($script:IssuedByAsset[$a].Name) ($sid)" })
            }
        }
        $label = if ($Kind -eq 'Grade') { "grade $want" } else { "homeroom $want" }
    }
    return @{ Kind = $Kind; Value = $v; Label = $label; Items = @($items) }
}

function Get-AuditMissing($Expected, $Rows) {
    # The expected devices no scanned row is (by asset ID or serial).
    if (-not $Expected) { return @() }
    $seen = @{}
    foreach ($r in @($Rows)) {
        $t = $r.Target
        foreach ($k in @("$($t.AssetId)", "$($t.Serial)", "$($t.Input)")) { if ($k.Trim()) { $seen[$k.Trim().ToUpperInvariant()] = 1 } }
    }
    return @(@($Expected.Items) | Where-Object { -not (($_.AssetId -and $seen.ContainsKey($_.AssetId.ToUpperInvariant())) -or ($_.Serial -and $seen.ContainsKey($_.Serial.ToUpperInvariant()))) })
}

function New-AuditMissingRow($Item) {
    # A grey row for an expected device not scanned (not saved in the audit).
    $in = if ($Item.AssetId) { $Item.AssetId } else { $Item.Serial }
    return @{ Target = @{ Input = $in; AssetId = $Item.AssetId; Serial = $Item.Serial; Tagged = [bool]$Item.Tagged; Note = '' }; Device = $null; Missing = $true
              Notes = ''; LastUser = ''; LastUsed = ''; Problem = ''; Station = ''; StudentId = $Item.StudentId; Assigned = $Item.Assigned
              Flags = @('Missing: not scanned'); StationOnly = $false; Type = ''; NotInJamf = $false; LabelCheck = ''; LabelFlag = '' }
}

function Set-AuditExpectChoices($State, [string]$Kind) {
    # The Expected devices dialog's list, for OU, Homeroom or Grade.
    $State.Kind = $Kind
    $State.Cbo.Items.Clear()
    foreach ($x in @(Get-AuditExpectedChoices $Kind)) { [void]$State.Cbo.Items.Add($x) }
    $State.Lbl.Text = if ($State.Cbo.Items.Count) { "$($State.Cbo.Items.Count) to pick from." } elseif ($Kind -eq 'OU') { 'No saved copy of Google''s list: Manage > Google, Refresh from Google first.' } else { 'The roster has no ' + $Kind.ToLowerInvariant() + 's.' }
}

function Read-AuditExpected {
    # Expected devices...: @{ Kind; Value }, @{ Clear = $true }, or $null
    # (Cancel). The tests replace this.
    param($Owner = $null, $Current = $null)
    $dlg = New-SmallDialog 'Expected devices' 480 250
    $null = Add-DialogControl $dlg 'Label' '' 'Say what this audit should find. Expected devices not scanned show as grey Missing rows. Not saved: it lasts while the window is open.' 14 12 452 36
    $rbOu = Add-DialogControl $dlg 'RadioButton' 'rbExpectOu' 'Chromebooks in a Google OU (and its sub-OUs)' 14 54 452 22
    $rbHr = Add-DialogControl $dlg 'RadioButton' 'rbExpectHomeroom' 'Devices handed out to a homeroom' 14 78 452 22
    $rbGr = Add-DialogControl $dlg 'RadioButton' 'rbExpectGrade' 'Devices handed out to a grade' 14 102 452 22
    $cbo = Add-DialogControl $dlg 'ComboBox' 'cboExpect' '' 14 136 452 24
    $cbo.AutoCompleteMode = 'SuggestAppend'; $cbo.AutoCompleteSource = 'ListItems'
    $lbl = Add-DialogControl $dlg 'Label' 'lblExpectCount' '' 14 166 452 20
    $ok = Add-DialogControl $dlg 'Button' 'btnExpectOk' 'Use these' 160 200 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $clr = Add-DialogControl $dlg 'Button' 'btnExpectClear' 'Clear' 268 200 90 32
    $clr.DialogResult = [System.Windows.Forms.DialogResult]::Retry
    $cancel = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 366 200 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $state = @{ Kind = 'OU'; Cbo = $cbo; Lbl = $lbl }
    $dlg.Tag = $state
    $rbOu.Add_CheckedChanged({ if ($this.Checked) { Set-AuditExpectChoices $this.FindForm().Tag 'OU' } })
    $rbHr.Add_CheckedChanged({ if ($this.Checked) { Set-AuditExpectChoices $this.FindForm().Tag 'Homeroom' } })
    $rbGr.Add_CheckedChanged({ if ($this.Checked) { Set-AuditExpectChoices $this.FindForm().Tag 'Grade' } })
    $k0 = if ($Current) { $Current.Kind } else { 'OU' }
    switch ($k0) { 'Homeroom' { $rbHr.Checked = $true } 'Grade' { $rbGr.Checked = $true } default { $rbOu.Checked = $true } }
    if ($Current) { $cbo.Text = $Current.Value }
    try {
        $o = if ($Owner) { $Owner } else { $form }
        $r = $dlg.ShowDialog($o)
        if ($r -eq [System.Windows.Forms.DialogResult]::Retry) { return @{ Clear = $true } }
        if ($r -ne [System.Windows.Forms.DialogResult]::OK -or -not $cbo.Text.Trim()) { return $null }
        return @{ Kind = $state.Kind; Value = $cbo.Text.Trim() }
    } finally { $dlg.Dispose() }
}

function Show-AuditWindow {
    # -Test (self-test): gets the built window, never shown, with its parts
    # ($script:AuditUi); the window is disposed after.
    param($Owner = $null, [scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Audit devices'
    $dlg.FormBorderStyle = 'Sizable'; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(1180, 640)
    $dlg.MinimumSize = New-Object System.Drawing.Size(900, 480)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $null = New-ManLabel $dlg 'Scan each device in the pile. Each is looked up at the station and in Google; anything that doesn''t add up is flagged (amber). The audit is saved as you go. Nothing is changed.' 16 12 1148 36
    $null = New-ManLabel $dlg 'Scan or type an asset tag or serial (Enter)' 16 52 300
    $txtScan = New-ManText $dlg 'txtAuditScan' 16 72 300 28 -MonoSize 12
    $btnLook = New-ManButton $dlg 'btnAuditLookup' 'Look up' 324 71 90
    $chkLabels = New-Object System.Windows.Forms.CheckBox
    $chkLabels.Name = 'chkAuditLabels'
    $chkLabels.Text = 'Check labels (scan the tag, then the maker''s serial sticker)'
    $chkLabels.Location = New-Object System.Drawing.Point(428, 74)
    $chkLabels.Size = New-Object System.Drawing.Size(380, 24)
    $dlg.Controls.Add($chkLabels)
    (New-Object System.Windows.Forms.ToolTip).SetToolTip($chkLabels, 'Two scans per device: its asset tag, then the serial number barcode on the maker''s sticker (usually underneath). A sticker serial that isn''t the serial the tag was paired with is flagged as a wrong label.')
    $lblN = New-ManLabel $dlg 'No devices yet.' 816 78 348
    $lblN.Name = 'lblAuditCount'
    $lv = New-ManList $dlg 'lvAudit' 16 108 1148 420 @('Asset', 64, 'Serial', 100, 'Assigned to', 170, 'Status', 150, 'OS', 90, 'Last used', 78, 'Last user', 170, 'Last sync', 110, 'OU', 110, 'Flags', 300)
    $lv.Anchor = 'Top,Bottom,Left,Right'
    $lv.MultiSelect = $true
    # Asset IDs, serials and the student open in a Manage window over this one.
    Set-ListLinks $lv @{ 0 = 'Device'; 1 = 'Device'; 2 = @('Student', '\([^()]+\)\s*$') } -Owner $dlg
    $btnFlag = New-ManButton $dlg 'btnAuditFlagged' 'Show flagged only' 16 536 136
    $btnMaint = New-ManButton $dlg 'btnAuditMaint' 'Log maintenance...' 158 536 136
    $btnTouch = New-ManButton $dlg 'btnAuditTouches' 'Touch history' 300 536 110
    $btnRemove = New-ManButton $dlg 'btnAuditRemove' 'Remove' 416 536 80
    $btnPage = New-ManButton $dlg 'btnAuditPage' 'Open as a page' 502 536 120
    $btnFolder = New-ManButton $dlg 'btnAuditOpen' 'Open saved...' 628 536 110
    $btnNew = New-ManButton $dlg 'btnAuditNew' 'New audit' 744 536 96
    $btnAgain = New-ManButton $dlg 'btnAuditAgain' 'Look up again' 846 536 110
    $btnExpect = New-ManButton $dlg 'btnAuditExpected' 'Expected...' 962 536 100
    (New-Object System.Windows.Forms.ToolTip).SetToolTip($btnExpect, 'Say what this audit should find (a Google OU, a homeroom or a grade): expected devices not scanned show as grey Missing rows.')
    foreach ($b in @($btnFlag, $btnMaint, $btnTouch, $btnRemove, $btnPage, $btnFolder, $btnNew, $btnAgain, $btnExpect)) { $b.Anchor = 'Bottom,Left' }
    $txtRes = New-ManText $dlg 'txtAuditResult' 16 574 1036 54 -Multi -ReadOnly -MonoSize 9
    $txtRes.Anchor = 'Bottom,Left,Right'
    $close = New-ManButton $dlg 'btnAuditClose' 'Close' 1068 596 96 32
    $close.Anchor = 'Bottom,Right'
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $close

    $script:AuditUi = @{ Dialog = $dlg; Scan = $txtScan; Lookup = $btnLook; Count = $lblN; List = $lv; Flagged = $btnFlag; Maint = $btnMaint; Labels = $chkLabels; WaitLabel = $null
        Touches = $btnTouch; Remove = $btnRemove; Page = $btnPage; Folder = $btnFolder; Open = $btnFolder; New = $btnNew; Again = $btnAgain; Result = $txtRes; Close = $close
        Rows = (New-Object System.Collections.ArrayList); OnlyFlagged = $false; File = ''; Expect = $btnExpect; Expected = $null; MissingRows = @() }
    $script:AuditUi.Say = { param([string]$Text) $script:AuditUi.Result.Text = $Text; try { $script:AuditUi.Result.Refresh() } catch { } }
    $script:AuditUi.NewFile = { $script:AuditUi.File = Join-Path $script:AuditsDir ('audit-{0}.csv' -f (Get-Date -Format 'yyyyMMdd-HHmmss')) }
    & $script:AuditUi.NewFile
    $script:AuditUi.Fill = {
        # The list from Rows (all, or only the flagged ones).
        $u = $script:AuditUi
        $u.List.BeginUpdate()
        $u.List.Items.Clear()
        foreach ($r in $u.Rows) {
            if ($u.OnlyFlagged -and -not @($r.Flags).Count) { continue }
            $c = @(Get-AuditCells $r)
            $it = New-Object System.Windows.Forms.ListViewItem([string]$c[0])
            for ($i = 1; $i -lt $c.Count; $i++) { [void]$it.SubItems.Add([string]$c[$i]) }
            $it.Tag = $r
            if (-not $r.Device) { $it.ForeColor = [System.Drawing.Color]::FromArgb(178, 34, 34) }
            if (@($r.Flags).Count) { $it.BackColor = [System.Drawing.Color]::FromArgb(255, 243, 205) }
            [void]$u.List.Items.Add($it)
        }
        # Expected, not scanned: grey, after the scans (flagged, so shown with
        # flagged only too).
        $u.MissingRows = @(foreach ($m in @(Get-AuditMissing $u.Expected $u.Rows)) { New-AuditMissingRow $m })
        foreach ($r in $u.MissingRows) {
            $c = @(Get-AuditCells $r)
            $it = New-Object System.Windows.Forms.ListViewItem([string]$c[0])
            for ($i = 1; $i -lt $c.Count; $i++) { [void]$it.SubItems.Add([string]$c[$i]) }
            $it.Tag = $r
            $it.ForeColor = [System.Drawing.Color]::FromArgb(110, 110, 110)
            $it.BackColor = [System.Drawing.Color]::FromArgb(240, 240, 240)
            [void]$u.List.Items.Add($it)
        }
        $u.List.EndUpdate()
        $n = $u.Rows.Count
        $fl = @($u.Rows | Where-Object { @($_.Flags).Count }).Count
        $u.Count.Text = if (-not $n) { 'No devices yet.' } else { "$n scanned, $fl flagged$(if ($u.OnlyFlagged) { ' (showing flagged only)' }). Saved in $([IO.Path]::GetFileName($u.File))." }
        if ($u.Expected) {
            $ex = @($u.Expected.Items).Count; $mi = $u.MissingRows.Count
            # Short, to fit beside Check labels; what is expected is in the result line.
            $u.Count.Text = "Expected $ex`: $($ex - $mi) scanned, $mi missing; $fl flagged."
        }
        $u.Flagged.Text = if ($u.OnlyFlagged) { 'Show all' } else { 'Show flagged only' }
    }
    $script:AuditUi.DoAdd = {
        $u = $script:AuditUi
        $vals = @("$($u.Scan.Text)" -split '[\s,;]+' | Where-Object { $_ })
        $u.Scan.Clear()
        if (-not $vals.Count) { return }
        if ($u.Labels.Checked) { foreach ($v in $vals) { & $u.DoLabel $v }; $u.Scan.Focus() | Out-Null; return }
        $again = New-Object System.Collections.ArrayList; $added = 0
        foreach ($v in $vals) {
            $tg = Resolve-ManageTarget $v
            $dup = @($u.Rows | Where-Object { $_.Target.Input -eq $tg.Input -or ($tg.Serial -and $_.Target.Serial -and $_.Target.Serial.ToUpperInvariant() -eq $tg.Serial.ToUpperInvariant()) -or ($_.Target.AssetId -and $_.Target.AssetId -eq $tg.Input) })
            if ($dup.Count) { [void]$again.Add($v); continue }
            & $u.Say "Looking up $v..."
            $row = Get-AuditRow $v -AddFromGoogle
            [void]$u.Rows.Add($row)
            try { Add-AuditFileRow $u.File $row } catch { }
            $added++
        }
        & $u.Fill
        if ($u.List.Items.Count) { $u.List.Items[$u.List.Items.Count - 1].EnsureVisible() }
        $last = $u.Rows[$u.Rows.Count - 1]
        $msg = if ($added) { $c = @(Get-AuditCells $last); "$($c[0]) $($c[1]): $($c[2]), $($c[3])$(if (@($last.Flags).Count) { " - $(@($last.Flags) -join '; ')" })" } else { '' }
        if ($again.Count) { $msg += " Already scanned: $(@($again) -join ', ')." }
        & $u.Say $msg.Trim()
        $u.Scan.Focus() | Out-Null
    }
    $script:AuditUi.SetWait = {
        # While a label waits for its sticker, Esc drops the label instead of closing the window.
        param($Label)
        $script:AuditUi.WaitLabel = $Label
        $script:AuditUi.Dialog.CancelButton = if ($Label) { $null } else { $script:AuditUi.Close }
    }
    $script:AuditUi.DoLabel = {
        # Check labels: the first scan is the label, the next the sticker serial.
        param([string]$v)
        $u = $script:AuditUi
        if (-not $u.WaitLabel) {
            $l = Resolve-LabelScan $v
            if (-not $l.Ok) { & $u.Say "$v isn't tagged at this station, so there's no label to check. Scan the asset tag on the device."; return }
            & $u.SetWait $l
            & $u.Say "Label $($l.AssetId). Now scan the serial number barcode on the maker's sticker (Esc cancels)."
            return
        }
        $l = $u.WaitLabel
        if (Test-AssetTagScan $v) { & $u.Say "$v is an asset tag. Scan the serial number on the maker's sticker of the device labelled $($l.AssetId), or press Esc to start again."; return }
        & $u.Say "Looking up $v..."
        $row = Get-LabelCheckRow $l $v
        if (-not $row) { & $u.Say "$v isn't a serial the station or Google knows: it may be another barcode on the sticker (part number, MAC). Scan the S/N barcode, or press Esc to start again."; return }
        & $u.SetWait $null
        $sn = "$($row.Target.Serial)".ToUpperInvariant()
        $dup = @($u.Rows | Where-Object { $sn -and "$($_.Target.Serial)".ToUpperInvariant() -eq $sn })
        if ($dup.Count) { & $u.Say "That device ($($row.Target.Serial)) is already in this audit."; return }
        [void]$u.Rows.Add($row)
        try { Add-AuditFileRow $u.File $row } catch { }
        & $u.Fill
        if ($u.List.Items.Count) { $u.List.Items[$u.List.Items.Count - 1].EnsureVisible() }
        if ($row.LabelCheck -eq 'OK') { & $u.Say "$($l.AssetId): the label matches the device ($($l.Serial)).$(if (@($row.Flags).Count) { " Flagged: $(@($row.Flags) -join '; ')" }) Scan the next tag." }
        else { & $u.Say "WRONG LABEL. $(@($row.Flags) -join '; '). Scan the next tag." }
    }
    $script:AuditUi.Picked = {
        # The selected rows' devices as @{ AssetId; Serial }.
        foreach ($it in @($script:AuditUi.List.SelectedItems)) { $t = $it.Tag.Target; @{ AssetId = [string]$t.AssetId; Serial = $(if ($t.Serial) { [string]$t.Serial } else { [string]$t.Input }) } }
    }
    $txtScan.Add_KeyDown({
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) { $_.SuppressKeyPress = $true; & $script:AuditUi.DoAdd }
        elseif ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape -and $script:AuditUi.WaitLabel) {
            $_.SuppressKeyPress = $true; $script:AuditUi.Scan.Clear()
            $a = $script:AuditUi.WaitLabel.AssetId; & $script:AuditUi.SetWait $null
            & $script:AuditUi.Say "Label $a dropped. Scan an asset tag."
        }
    })
    $chkLabels.Add_CheckedChanged({
        & $script:AuditUi.SetWait $null
        & $script:AuditUi.Say $(if ($script:AuditUi.Labels.Checked) { 'Check labels: scan a device''s asset tag, then the serial number barcode on the maker''s sticker.' } else { 'One scan per device again.' })
        $script:AuditUi.Scan.Focus() | Out-Null
    })
    $btnLook.Add_Click({ & $script:AuditUi.DoAdd })
    $btnFlag.Add_Click({ $script:AuditUi.OnlyFlagged = -not $script:AuditUi.OnlyFlagged; & $script:AuditUi.Fill })
    $btnMaint.Add_Click({
        $p = @(& $script:AuditUi.Picked)
        if (-not $p.Count) { & $script:AuditUi.Say 'Select one or more devices in the list first.'; return }
        $n = Show-MaintenanceDialog -Targets $p -Owner $script:AuditUi.Dialog
        if ($n) { & $script:AuditUi.Say "Maintenance logged for $n device$(if ($n -ne 1) { 's' })." }
    })
    $btnTouch.Add_Click({
        $p = @(& $script:AuditUi.Picked)
        if ($p.Count -ne 1) { & $script:AuditUi.Say 'Select one device in the list first.'; return }
        $r = Export-DeviceTouchHistory -AssetId $p[0].AssetId -Serial $p[0].Serial
        Start-Process $r.Path
    })
    $btnRemove.Add_Click({
        $u = $script:AuditUi
        foreach ($it in @($u.List.SelectedItems)) { [void]$u.Rows.Remove($it.Tag) }
        & $u.Fill
    })
    $btnPage.Add_Click({
        $u = $script:AuditUi
        if (-not $u.Rows.Count) { & $u.Say 'Scan some devices first.'; return }
        $r = Export-AuditPage $u.Rows -Missing $u.MissingRows -Expected $(if ($u.Expected) { [string]$u.Expected.Label } else { '' })
        & $u.Say "Saved $([IO.Path]::GetFileName($r.Path)): $($r.Count) devices, $($r.Flagged) flagged$(if ($u.Expected) { ", $($r.Missing) missing" })."
        Start-Process $r.Path
    })
    $script:AuditUi.DoLoad = {
        # A saved audit, as it was; new scans go in that file.
        param([string]$Path)
        $u = $script:AuditUi
        $u.Rows.Clear()
        foreach ($r in @(Read-AuditFile $Path)) { [void]$u.Rows.Add($r) }
        $u.File = $Path; $u.OnlyFlagged = $false; & $u.SetWait $null
        & $u.Fill
        $when = @(Get-SavedAudits | Where-Object { $_.Path -eq $Path })
        $w = if ($when.Count) { $when[0].When.ToString('d MMM yyyy, h:mm tt') } else { [IO.Path]::GetFileName($Path) }
        & $u.Say "Opened the audit from $($w): $($u.Rows.Count) devices, as they were when scanned. Scans you add go in this audit; Look up again refreshes them from Google and the station."
        $u.Scan.Focus() | Out-Null
    }
    $script:AuditUi.DoAgain = {
        # Every row looked up again now. Not new scans: no touches, nothing written.
        $u = $script:AuditUi
        if (-not $u.Rows.Count) { & $u.Say 'Nothing to look up.'; return }
        $n = $u.Rows.Count
        for ($i = 0; $i -lt $n; $i++) {
            & $u.Say "Looking up $($i + 1) of $n again..."
            $old = $u.Rows[$i]
            $new = Get-AuditRow ([string]$old.Target.Input)
            # A label check was made with the device in hand: it stays.
            $new.LabelCheck = "$($old.LabelCheck)"; $new.LabelFlag = "$($old.LabelFlag)"
            if ($new.LabelFlag) { $new.Flags = @(@($new.LabelFlag) + @($new.Flags)) }
            $u.Rows[$i] = $new
        }
        & $u.Fill
        $fl = @($u.Rows | Where-Object { @($_.Flags).Count }).Count
        & $u.Say "Looked up $n again: $fl flagged now. Shown only; the saved audit keeps what was found when scanned."
    }
    $btnFolder.Add_Click({
        $p = Show-SavedAuditPicker -Owner $script:AuditUi.Dialog
        if ($p) { & $script:AuditUi.DoLoad $p }
    })
    $btnAgain.Add_Click({ & $script:AuditUi.DoAgain })
    $script:AuditUi.DoExpected = {
        $u = $script:AuditUi
        $c = Read-AuditExpected -Owner $u.Dialog -Current $u.Expected
        if (-not $c) { return }
        if ($c['Clear']) { $u.Expected = $null; & $u.Fill; & $u.Say 'No expected devices now.'; return }
        $u.Expected = Get-AuditExpected $c.Kind $c.Value
        & $u.Fill
        $ex = @($u.Expected.Items).Count
        & $u.Say $(if ($ex) { "Expecting $ex device$(if ($ex -ne 1) { 's' }) ($($u.Expected.Label)): $($u.MissingRows.Count) not scanned yet (grey). Each scan takes one off." } else { "Nothing expected for $($u.Expected.Label): check the name." })
        $u.Scan.Focus() | Out-Null
    }
    $btnExpect.Add_Click({ & $script:AuditUi.DoExpected })
    $btnNew.Add_Click({
        $u = $script:AuditUi
        $u.Rows.Clear(); & $u.NewFile; $u.OnlyFlagged = $false; & $u.SetWait $null; & $u.Fill
        & $u.Say 'New audit started.'
        $u.Scan.Focus() | Out-Null
    })
    $dlg.Add_Shown({ $script:AuditUi.Scan.Focus() | Out-Null })
    & $script:AuditUi.Fill
    if (-not (Read-GoogleSignIn)) { & $script:AuditUi.Say 'Not signed in to Google (Setup > Google sign-in...): devices are checked against the station only, and all show as not found in Google.' }

    try {
        if ($Test) { & $Test $script:AuditUi }
        else { $o = if ($Owner) { $Owner } else { $form }; [void]$dlg.ShowDialog($o) }
    } finally {
        $dlg.Dispose()
        $script:AuditUi = $null
    }
}

# ---------------------------------------------------------------- where it opens

$mnuReports.DropDownItems.Insert(0, (New-MenuItem 'Audit devices (scan a pile)...' { Show-AuditWindow -Owner $form; Reset-Input }))
$mnuReports.DropDownItems.Insert(1, (New-Object System.Windows.Forms.ToolStripSeparator))
$rptAt = $mnuReports.DropDownItems.Count
for ($i = 0; $i -lt $mnuReports.DropDownItems.Count; $i++) { if ($mnuReports.DropDownItems[$i].Text -eq 'Student device history...') { $rptAt = $i + 1 } }
$mnuReports.DropDownItems.Insert($rptAt, (New-MenuItem 'Maintenance and touches...' { $null = Show-TouchReportDialog -Owner $form; Reset-Input }))

# The main list's right-click menu: log maintenance, see the touch history.
$miMaint = New-Object System.Windows.Forms.ToolStripMenuItem 'Log maintenance...'
$miMaint.Add_Click({
    $ids = @(Get-SelectedTaggedIds)
    if (-not $ids.Count) { Set-Status 'LOG MAINTENANCE' 'Select one or more tagged devices in the list first.' 'info'; return }
    $null = Show-MaintenanceDialog -Targets @($ids | ForEach-Object { @{ AssetId = $_; Serial = [string]$script:AssignedById[$_] } }) -Owner $form
    Reset-Input
})
$miTouch = New-Object System.Windows.Forms.ToolStripMenuItem 'Touch history'
$miTouch.Add_Click({
    $id = Get-SelectedTaggedId
    if (-not $id) { Set-Status 'TOUCH HISTORY' 'Select a tagged device in the list first.' 'info'; return }
    $r = Export-DeviceTouchHistory -AssetId $id -Serial ([string]$script:AssignedById[$id])
    Start-Process $r.Path
    Reset-Input
})
[void]$cmPool.Items.Add($miMaint)
[void]$cmPool.Items.Add($miTouch)
