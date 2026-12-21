# Every report in one place: Manage > Reports. Loaded last, so the other
# parts have made their menu items and functions.
#
# Each entry: Key, Group (Students, Devices, Chromebooks in Google, Work log,
# Exports), Title, and Type: List (rows in the Reports tab, from
# Get-FleetReport) or Open (a page, window or export; Run opens it). The
# Reports menu on the main window keeps only "All reports" and the reports
# with keyboard shortcuts.

$script:ReportCatalog = @(
    @{ Key = 'NoDevice';       Group = 'Students'; Type = 'List'; Title = 'Students without a device' }
    @{ Key = 'Leavers';        Group = 'Students'; Type = 'List'; Title = 'Devices with students no longer on the list' }
    @{ Key = 'OtherDevices';   Group = 'Students'; Type = 'List'; Title = 'Using other devices (signing in to devices that aren''t theirs)' }
    @{ Key = 'GradeReport';    Group = 'Students'; Type = 'Open'; Title = 'Grade report: who in a grade has a device (page)'; Run = { $null = Show-GradeReportDialog -Owner $form } }
    @{ Key = 'StudentHistory'; Group = 'Students'; Type = 'Open'; Title = 'Student device history (page)'; Run = { $null = Show-StudentHistoryDialog -Owner $form } }
    @{ Key = 'LiveHandOuts';   Group = 'Students'; Type = 'Open'; Title = 'Today''s hand-outs, live (Ctrl+H)'; Run = { $null = Show-LiveHandOuts } }
    @{ Key = 'LiveCheckIns';   Group = 'Students'; Type = 'Open'; Title = 'Today''s check-ins, live (Ctrl+Shift+H)'; Run = { $null = Show-LiveCheckIns } }
    @{ Key = 'Loaners';        Group = 'Students'; Type = 'Open'; Title = 'Loaners: lend, take back, overdue, counts per school (Ctrl+Shift+L, window)'; Run = { $null = Show-LoanerWindow -Owner $form } }
    @{ Key = 'Assignment';     Group = 'Devices'; Type = 'Open'; Title = 'Assignment report (Ctrl+P, page)'; Run = { $miRptAssign.PerformClick() } }
    @{ Key = 'Checkup';        Group = 'Devices'; Type = 'Open'; Title = 'Check-up report (Ctrl+K, page)'; Run = { $miRptCheckup.PerformClick() } }
    @{ Key = 'Records';        Group = 'Devices'; Type = 'Open'; Title = 'Check the records'; Run = { $miRptRecords.PerformClick() } }
    @{ Key = 'NotUsed';        Group = 'Devices'; Type = 'List'; Title = 'Not used: handed out, not used in N days' }
    @{ Key = 'RepeatRepairs';  Group = 'Devices'; Type = 'List'; Title = 'Repeat repairs: devices and students with N or more this school year' }
    @{ Key = 'SuspectedMissing'; Group = 'Devices'; Type = 'List'; Title = 'Suspected missing: no touch, audit or sign of life in N days' }
    @{ Key = 'Inventory';      Group = 'Devices'; Type = 'Open'; Title = 'Inventory summary: counts by school and status (page)'; Run = { $null = Invoke-InventoryPage } }
    @{ Key = 'Status';         Group = 'Devices'; Type = 'List'; Title = 'Disabled or deprovisioned, or decommissioned here but active in Google' }
    @{ Key = 'Carts';          Group = 'Devices'; Type = 'List'; Title = 'Every device in a cart, by cart and slot' }
    @{ Key = 'Jamf';           Group = 'Devices'; Type = 'Open'; Title = 'iPads and Macs in Jamf (window)'; Run = { Show-JamfDevicesWindow -Owner $form } }
    @{ Key = 'Reconcile';      Group = 'Chromebooks in Google'; Type = 'List'; Title = 'Needs reconciling: no asset ID in Google, disagreements, Google not updated' }
    @{ Key = 'NeedsAttention'; Group = 'Chromebooks in Google'; Type = 'List'; Title = 'Needs attention: developer mode, update waiting, no more updates, not synced' }
    @{ Key = 'NotSynced';      Group = 'Chromebooks in Google'; Type = 'List'; Title = 'Haven''t synced in N days' }
    @{ Key = 'EndOfUpdates';   Group = 'Chromebooks in Google'; Type = 'List'; Title = 'No more ChromeOS updates within N months' }
    @{ Key = 'NeedsUpdate';    Group = 'Chromebooks in Google'; Type = 'List'; Title = 'Google doesn''t match the station' }
    @{ Key = 'InUseNotOut';    Group = 'Chromebooks in Google'; Type = 'List'; Title = 'In use, not handed out: used in the last N days with no student at the station' }
    @{ Key = 'NotTagged';      Group = 'Chromebooks in Google'; Type = 'List'; Title = 'In Google, not tagged at this station' }
    @{ Key = 'NotInGoogle';    Group = 'Chromebooks in Google'; Type = 'List'; Title = 'Tagged at this station, not in Google' }
    @{ Key = 'DailyActivity';  Group = 'Work log'; Type = 'Open'; Title = 'Daily activity: hand-outs, check-ins, status changes, maintenance (Ctrl+D, page)'; Run = { $null = Show-DailyActivityDialog -Owner $form } }
    @{ Key = 'Touches';        Group = 'Work log'; Type = 'Open'; Title = 'Maintenance and touches (page)'; Run = { $null = Show-TouchReportDialog -Owner $form } }
    @{ Key = 'Audits';         Group = 'Work log'; Type = 'Open'; Title = 'Audit devices: scan a pile, or open a saved audit (window)'; Run = { Show-AuditWindow -Owner $form } }
    @{ Key = 'AuditSchedule';  Group = 'Work log'; Type = 'List'; Title = 'Audit schedule: carts and schools due for an audit' }
    @{ Key = 'AuditCompare';   Group = 'Work log'; Type = 'Open'; Title = 'Compare two audits: what disappeared, appeared or changed (page)'; Run = { $null = Show-AuditCompare -Owner $form } }
    @{ Key = 'Collection';     Group = 'Work log'; Type = 'Open'; Title = 'Collection day: get devices back, or carry on with one (window)'; Run = { $null = Show-CollectionWindow -Owner $form } }
    @{ Key = 'ExportAssets';   Group = 'Exports'; Type = 'Open'; Title = 'Export for the asset system: serial, asset ID (Ctrl+E)'; Run = { Invoke-MenuButton $btnExport } }
    @{ Key = 'ExportList';     Group = 'Exports'; Type = 'Open'; Title = 'Export the main list as shown'; Run = { Invoke-PoolListExport } }
    @{ Key = 'CommandSheet';   Group = 'Exports'; Type = 'Open'; Title = 'Command barcode sheet (page to print)'; Run = { Invoke-CommandSheetMenu } }
)

function Get-ReportCatalog {
    # The entries whose report or window this station has (all, normally).
    return @($script:ReportCatalog | Where-Object { $_.Type -eq 'Open' -or $script:FleetReports.Contains($_.Key) })
}

function Get-ReportIndex([string]$Key) {
    # Where a report sits in Manage > Reports' picker, or -1.
    $c = @(Get-ReportCatalog)
    for ($i = 0; $i -lt $c.Count; $i++) { if ($c[$i].Key -eq $Key) { return $i } }
    return -1
}

function Format-ReportChoice($Entry) { return "$($Entry.Group): $($Entry.Title)" }

# Column headings per report (default: the device ones).
$script:ReportHeadsDefault = @('Asset', 'Serial', 'Status', 'OU', 'Location', 'User', 'Last sync', 'Updates to', 'Issue', 'Model')
$script:ReportHeads = @{
    NoDevice     = @('Asset', 'Serial', 'Needs', 'OU', 'Homeroom', 'Student', 'Last sync', 'Grade', 'Notes', 'Model')
    OtherDevices = @('Asset', 'Serial', 'Status', 'OU', 'Location', 'Student', 'Last sync', 'Updates to', 'Issue', 'Model')
    Leavers      = @('Asset', 'Serial', 'Status', 'OU', 'Location', 'Student', 'Last sync', 'Updates to', 'Issue', 'Model')
    AuditSchedule = @('Asset', 'Serial', 'Due', 'School', 'Cart or school', 'Devices', 'Last audit', 'Since', 'Details', 'Model')
    SuspectedMissing = @('Asset', 'Serial', 'Where', 'OU', 'School', 'Student', 'Last sign', 'Updates to', 'Details', 'Model')
    RepeatRepairs = @('Asset', 'Serial', 'Repeat', 'OU', 'Location', 'Student', 'Last', 'Updates to', 'Events', 'Model')
    NotUsed      = @('Asset', 'Serial', 'Status', 'OU', 'Location', 'Student', 'Last seen', 'Updates to', 'Issue', 'Model')
    InUseNotOut  = @('Asset', 'Serial', 'Status', 'OU', 'Location', 'Last user', 'Last used', 'Updates to', 'At the station', 'Model')
}

function Set-ReportHeads($List, [string]$Key) {
    $h = if ($script:ReportHeads.ContainsKey($Key)) { $script:ReportHeads[$Key] } else { $script:ReportHeadsDefault }
    for ($i = 0; $i -lt [Math]::Min($h.Count, $List.Columns.Count); $i++) { if ($List.Columns[$i].Text -ne $h[$i]) { $List.Columns[$i].Text = $h[$i] } }
}

# ---- the Reports menu: All reports, and the ones with keyboard shortcuts.
if ($mnuReports) {
    $keep = @($miRptAssign.Text, $miRptCheckup.Text, "Today's hand-outs (live)", "Today's check-ins (live)", 'Export for the asset system (serial, asset ID)', 'Manage Chromebooks')
    $items = @($mnuReports.DropDownItems | ForEach-Object { $_ })
    $mnuReports.DropDownItems.Clear()
    [void]$mnuReports.DropDownItems.Add((New-MenuItem 'All reports (Manage > Reports)...' { Enter-ManageMode -Tab 'Reports' } ([System.Windows.Forms.Keys]::Control -bor [System.Windows.Forms.Keys]::Shift -bor [System.Windows.Forms.Keys]::R)))
    [void]$mnuReports.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    foreach ($t in $keep) {
        $it = @($items | Where-Object { $_ -is [System.Windows.Forms.ToolStripMenuItem] -and $_.Text -eq $t })
        if ($it.Count) {
            if ($t -eq 'Manage Chromebooks') { [void]$mnuReports.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator)) }
            [void]$mnuReports.DropDownItems.Add($it[0])
        }
        # Daily activity (41-DailyActivity.ps1) goes after the two live lists.
        if ($t -eq "Today's check-ins (live)") { [void]$mnuReports.DropDownItems.Add((New-MenuItem 'Daily activity...' { $null = Show-DailyActivityDialog -Owner $form; Reset-Input } ([System.Windows.Forms.Keys]::Control -bor [System.Windows.Forms.Keys]::D)))
            # Loaners (43-Loaners.ps1).
            [void]$mnuReports.DropDownItems.Add((New-MenuItem 'Loaners...' { if ((Test-OfficeMode)) { Show-OfficeLoaners } else { $null = Show-LoanerWindow -Owner $form }; Reset-Input } ([System.Windows.Forms.Keys]::Control -bor [System.Windows.Forms.Keys]::Shift -bor [System.Windows.Forms.Keys]::L))) }
            # The main list, loaners only (Set-TechLoanerView, 43-Loaners.ps1).
        if ($t -eq "Today's check-ins (live)") {
            $mi = New-MenuItem 'Show only loaners in the list' { Set-TechLoanerView (-not $script:TechLoanerView); Reset-Input }
            $mi.Checked = [bool]$script:TechLoanerView
            [void]$mnuReports.DropDownItems.Add($mi)
        }
    }
}
