# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Helpdesk ticket numbers on maintenance: the Ticket # box in Log maintenance,
# maintenance-tickets.csv (a line per change, the last one wins), setting or
# changing a ticket later, and the ticket shown (as a link when
# HelpdeskTicketUrl is set) in the touch history, the report and Manage.
# Sandbox data only; ticket numbers are made up.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XClick($b) { $m = [System.Windows.Forms.Button].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance'); [void]$m.Invoke($b, @([EventArgs]::Empty)) }
Write-Host "`n=== Helpdesk tickets on maintenance ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) } | Select-Object -First 3)
XCheck 'three tagged devices to work with' ($free.Count -eq 3)
$a1, $a2, $a3 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
foreach ($p in @($script:MaintenancePath, $script:MaintenanceTicketsPath)) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p } }
$cfg['HelpdeskTicketUrl'] = ''   # links off; the default is checked below

# ---- the number
XCheck 'ticket: digits kept, # and spaces dropped' ((ConvertTo-TicketNumber '48213') -eq '48213' -and (ConvertTo-TicketNumber '#48213') -eq '48213' -and (ConvertTo-TicketNumber ' 48 213 ') -eq '48213' -and (ConvertTo-TicketNumber '') -eq '')
$bad = @(foreach ($x in 'INC48213', '48-213', '1234567890123') { try { $null = ConvertTo-TicketNumber $x; $x } catch { } })
XCheck '  letters, dashes or over 12 digits: refused' ($bad.Count -eq 0) ($bad -join ', ')

# ---- logging with a ticket
$n = Show-MaintenanceDialog -Targets @(@{ AssetId = $a1; Serial = $sn[$a1] }) -Owner $form -Test {
    param($d)
    $tb = $d.Controls['txtMaintTicket']
    XCheck 'window: a Ticket # box beside What was done, digits only' ($tb -and $tb.Top -eq $d.Controls['cboMaintType'].Top -and $tb.Left -gt $d.Controls['cboMaintType'].Right)
    $tb.Text = 'ab#12 3x'
    XCheck '  letters and signs typed or pasted are dropped' ($tb.Text -eq '123') $tb.Text
    XCheck '  one device: its earlier maintenance listed (none yet), Close not Cancel' ($d.Controls['lvMaintPast'] -and $d.Controls['lvMaintPast'].Items.Count -eq 0 -and $d.Controls['btnCancel'].Text -eq 'Close' -and -not $d.Controls['btnSetTicket'].Enabled)
    $d.Controls['cboMaintType'].SelectedItem = 'Screen replaced'
    $tb.Text = '48213'
    $d.Controls['txtMaintNotes'].Text = 'new panel'
    [System.Windows.Forms.DialogResult]::OK
}
$m = @(Import-Csv -LiteralPath $script:MaintenancePath)
XCheck 'logged; maintenance.csv keeps its columns' ($n -eq 1 -and $m.Count -eq 1 -and (Get-Content -LiteralPath $script:MaintenancePath -TotalCount 1) -eq $script:MaintenanceHeader -and $m[0].Type -eq 'Screen replaced' -and $m[0].Notes -eq 'new panel')
$k = @(Import-Csv -LiteralPath $script:MaintenanceTicketsPath)
XCheck '  the ticket in maintenance-tickets.csv, tied to that entry' ($k.Count -eq 1 -and $k[0].Ticket -eq '48213' -and $k[0].EntryUtc -eq $m[0].TimestampUtc -and $k[0].AssetID -eq $a1 -and $k[0].Type -eq 'Screen replaced' -and $k[0].Operator -eq $env:USERNAME) "$($k.Count)"
XCheck '  the status line names it' ($lblStatus.Text -eq 'MAINTENANCE LOGGED' -and $lblStatusSub.Text -like '*(ticket #48213).') $lblStatusSub.Text
$r1 = @(Get-TouchRows -AssetId $a1 -Serial $sn[$a1] | Where-Object { $_.Kind -eq 'Maintenance' })
XCheck '  the touch carries it' ($r1.Count -eq 1 -and $r1[0].Ticket -eq '48213' -and $r1[0].Entry.When -eq $m[0].TimestampUtc)

$n = Show-MaintenanceDialog -Targets @(@{ AssetId = $a2; Serial = $sn[$a2] }, @{ AssetId = $a3; Serial = $sn[$a3] }) -Owner $form -Test {
    param($d)
    XCheck 'several devices: no earlier list, Cancel' (-not $d.Controls['lvMaintPast'] -and $d.Controls['btnCancel'].Text -eq 'Cancel')
    $d.Controls['txtMaintTicket'].Text = '5150'
    [System.Windows.Forms.DialogResult]::OK
}
XCheck '  each device gets the ticket' ($n -eq 2 -and @(Import-Csv -LiteralPath $script:MaintenanceTicketsPath | Where-Object { $_.Ticket -eq '5150' }).Count -eq 2 -and (@(Get-TouchRows -AssetId $a3 | Where-Object { $_.Kind -eq 'Maintenance' })[0].Ticket -eq '5150'))
$null = Show-MaintenanceDialog -Targets @(@{ AssetId = $a2; Serial = $sn[$a2] }) -Owner $form -Test { [System.Windows.Forms.DialogResult]::OK }
XCheck 'no ticket typed: no ticket line' (@(Import-Csv -LiteralPath $script:MaintenanceTicketsPath).Count -eq 3)

# ---- set or change one later
$n = Show-MaintenanceDialog -Targets @(@{ AssetId = $a1; Serial = $sn[$a1] }) -Owner $form -Test {
    param($d)
    $lv = $d.Controls['lvMaintPast']
    $null = $lv.Handle   # selection events need the list's window
    XCheck 'later: the earlier entry listed with its ticket' ($lv.Items.Count -eq 1 -and $lv.Items[0].SubItems[1].Text -eq 'Screen replaced' -and $lv.Items[0].SubItems[2].Text -eq '#48213') "$($lv.Items.Count)"
    $lv.Items[0].Selected = $true
    XCheck '  picked: its ticket in the box, Save ticket on' ($d.Controls['txtPastTicket'].Text -eq '48213' -and $d.Controls['btnSetTicket'].Enabled)
    $d.Controls['txtPastTicket'].Text = '48777'
    XClick $d.Controls['btnSetTicket']
    XCheck '  saved: the list shows the new one, still picked' ($lv.Items[0].SubItems[2].Text -eq '#48777' -and $lv.Items[0].Selected -and $d.Controls['lblTicketSaved'].Text -eq 'Saved #48777.') $d.Controls['lblTicketSaved'].Text
    [System.Windows.Forms.DialogResult]::Cancel
}
$k = @(Import-Csv -LiteralPath $script:MaintenanceTicketsPath | Where-Object { $_.AssetID -eq $a1 })
XCheck '  closed without logging: nothing logged, the change kept as a new line' ($n -eq 0 -and $k.Count -eq 2 -and $k[0].Ticket -eq '48213' -and $k[1].Ticket -eq '48777' -and @(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.AssetID -eq $a1 }).Count -eq 1)
XCheck '  the touch has the new one' (@(Get-TouchRows -AssetId $a1 | Where-Object { $_.Kind -eq 'Maintenance' })[0].Ticket -eq '48777')
$null = Show-MaintenanceDialog -Targets @(@{ AssetId = $a1; Serial = $sn[$a1] }) -Owner $form -Test {
    param($d)
    $null = $d.Controls['lvMaintPast'].Handle
    $d.Controls['lvMaintPast'].Items[0].Selected = $true
    $d.Controls['txtPastTicket'].Text = ''
    XClick $d.Controls['btnSetTicket']
    XCheck 'cleared: says so' ($d.Controls['lblTicketSaved'].Text -eq 'Ticket cleared.' -and $d.Controls['lvMaintPast'].Items[0].SubItems[2].Text -eq '')
    $d.Controls['txtPastTicket'].Text = '48777'
    XClick $d.Controls['btnSetTicket']
    [System.Windows.Forms.DialogResult]::Cancel
}
XCheck '  and set again' (@(Get-TouchRows -AssetId $a1 | Where-Object { $_.Kind -eq 'Maintenance' })[0].Ticket -eq '48777' -and @(Import-Csv -LiteralPath $script:MaintenanceTicketsPath | Where-Object { $_.AssetID -eq $a1 }).Count -eq 4)
XCheck 'whole-log read agrees with the one-device read' (@(Get-TouchRows | Where-Object { $_.Kind -eq 'Maintenance' -and $_.AssetId -eq $a1 })[0].Ticket -eq '48777')

# ---- where it shows
$hp = Export-DeviceTouchHistory -AssetId $a1 -Serial $sn[$a1]
$html = Get-Content -LiteralPath $hp.Path -Raw
XCheck 'touch history page: a Ticket column, plain #number with no address set' ($html -match '<th>Ticket</th>' -and $html -match '<td>#48777</td>' -and $html -notmatch '<a href')
Remove-Item -LiteralPath $hp.Path
$cfg['HelpdeskTicketUrl'] = 'https://helpdesk.example.org/ticket/{ticket}?view=1&x="y"'
$hp = Export-DeviceTouchHistory -AssetId $a1 -Serial $sn[$a1]
$html = Get-Content -LiteralPath $hp.Path -Raw
XCheck '  HelpdeskTicketUrl set: a link to the ticket, the address escaped' ($html -match [regex]::Escape('<a href="https://helpdesk.example.org/ticket/48777?view=1&amp;x=&quot;y&quot;">#48777</a>')) (([regex]::Match($html, '<a [^>]*>[^<]*</a>')).Value)
Remove-Item -LiteralPath $hp.Path
foreach ($u in 'javascript:alert(1)/{ticket}', 'file://x/{ticket}', 'https://helpdesk.example.org/no-placeholder') {
    $cfg['HelpdeskTicketUrl'] = $u
    XCheck "  not a link for '$u'" ((Format-TicketHtml '48777') -eq '#48777') (Format-TicketHtml '48777')
}
$cfg.Remove('HelpdeskTicketUrl')
XCheck '  not in config.json: the district helpdesk''s ticket page' ((Format-TicketHtml '168165') -eq '<a href="https://os.suzorit.com/apps/customer-support/tickets/168165">#168165</a>') (Format-TicketHtml '168165')
$cfg['HelpdeskTicketUrl'] = 'https://helpdesk.example.org/ticket/{ticket}'
$rep = Export-TouchReport -From (Get-Date).AddDays(-1) -To (Get-Date)
$html = Get-Content -LiteralPath $rep.Path -Raw
XCheck 'report: the maintenance list has the ticket, linked' ($html -match '<th>Ticket</th>' -and $html -match [regex]::Escape('<a href="https://helpdesk.example.org/ticket/48777">#48777</a>') -and $html -match [regex]::Escape('#5150'))
XCheck '  and a Jamf column by person' ($html -match '<th class="n">Jamf</th>')
Remove-Item -LiteralPath $rep.Path
$cfg.Remove('HelpdeskTicketUrl')
$tx = Get-ManageStationText (Resolve-ManageTarget $a1)
XCheck 'Manage > Device: the last maintenance names its ticket' ($tx -match 'Maintenance: 1, last Screen replaced .+, ticket #48777') $tx
XCheck 'maintenance-tickets.csv is backed up' (@(Get-BackupFiles) -contains $script:MaintenanceTicketsPath)

Write-Host "$script:XPass passed, $script:XFail failed"
