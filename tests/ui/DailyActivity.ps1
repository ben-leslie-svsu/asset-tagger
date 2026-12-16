# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Reports > Daily activity: hand-outs, check-ins (swaps and reasons), status
# changes and maintenance for a day or a few, with counts by school; a page
# and a CSV. Made-up devices, students and schools; nothing printed about
# real ones (rows already in the copied logs are left out of the checks).
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Daily activity ==="

$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '6' * $base.Length } else { "$($base)ZZ6" }
$script:Roster[$sid] = 'Tess Marblo'
function XUtc([datetime]$Local) { return $Local.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture) }
function XLog([string]$Path, [string]$Header, [object[]]$Fields) {
    if (-not (Test-Path -LiteralPath $Path)) { Set-Content -LiteralPath $Path -Value $Header -Encoding UTF8 }
    Add-LogLines $Path @((($Fields | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ','))
}
$ih = 'AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes'
$ph = 'AssetID,Serial,StudentID,Action,School,Location,OU,TimestampUtc,Operator'
$today = (Get-Date).Date; $yday = $today.AddDays(-1)
XLog $script:IssuePath $ih @('ZD80001', 'ZDSER1', $sid, 'Tess Marblo', 'Issued', (XUtc $today.AddHours(9)), 'tech1', 'swap')
XLog $script:PlacesPath $ph @('ZD80001', 'ZDSER1', $sid, 'Issued', 'Testfield Elementary', 'Testfield Elementary', '/Test/Testfield Elementary', (XUtc $today.AddHours(9).AddSeconds(1)), 'tech1')
XLog $script:IssuePath $ih @('ZD80002', 'ZDSER2', $sid, 'Tess Marblo', 'Returned', (XUtc $today.AddHours(9).AddMinutes(5)), 'tech1', 'returned: swapped for ZD80001')
XLog $script:PlacesPath $ph @('ZD80002', 'ZDSER2', '', 'Returned', 'Otherby Middle', 'Otherby Middle', '/Test/Otherby Middle', (XUtc $today.AddHours(9).AddMinutes(5)), 'tech1')
XLog $script:ConditionPath 'AssetID,Serial,Status,TimestampUtc,Operator,Notes' @('ZD80003', 'ZDSER3', 'NotCollected', (XUtc $today.AddHours(10)), 'tech2', 'collection day')
XLog $script:MaintenancePath 'AssetID,Serial,Type,TimestampUtc,Operator,Notes' @('ZD80004', 'ZDSER4', 'Screen replaced', (XUtc $today.AddHours(11)), 'tech2', 'cracked')
XLog $script:MaintenancePath 'AssetID,Serial,Type,TimestampUtc,Operator,Notes' @('ZD80004', 'ZDSER4', 'Audited', (XUtc $today.AddHours(11).AddMinutes(1)), 'tech2', '')
XLog $script:IssuePath $ih @('ZD80005', 'ZDSER5', $sid, 'Tess Marblo', 'Issued', (XUtc $yday.AddHours(14)), 'tech1', '')

Write-Host "`n--- the rows"
$rows = @(Get-DailyActivityRows -From $today -To $today | Where-Object { $_.AssetId -like 'ZD8*' })
$by = @{}; foreach ($r in $rows) { $by[$r.AssetId] = $r }
XCheck 'today: four events, oldest first; the audit and yesterday left out' ($rows.Count -eq 4 -and $rows[0].AssetId -eq 'ZD80001' -and $rows[3].AssetId -eq 'ZD80004' -and -not $by.ContainsKey('ZD80005')) "$($rows.Count)"
XCheck 'hand-out: the student and the school it was recorded at' ($by['ZD80001'].Kind -eq 'HandOut' -and $by['ZD80001'].StudentId -eq $sid -and $by['ZD80001'].Student -eq 'Tess Marblo' -and $by['ZD80001'].School -eq 'Testfield Elementary')
XCheck 'check-in: a swap, with its reason and school' ($by['ZD80002'].Kind -eq 'CheckIn' -and $by['ZD80002'].Swap -and $by['ZD80002'].Detail -eq 'Swapped for ZD80001' -and $by['ZD80002'].School -eq 'Otherby Middle') "$($by['ZD80002'].Detail)"
XCheck 'status change: marked not collected' ($by['ZD80003'].Kind -eq 'Status' -and $by['ZD80003'].What -like 'Marked *' -and $by['ZD80003'].Detail -eq 'collection day') "$($by['ZD80003'].What)"
XCheck 'maintenance: what was done' ($by['ZD80004'].Kind -eq 'Maintenance' -and $by['ZD80004'].What -eq 'Screen replaced')
$two = @(Get-DailyActivityRows -From $yday -To $today | Where-Object { $_.AssetId -like 'ZD8*' })
XCheck 'yesterday to today: five' ($two.Count -eq 5 -and $two[0].AssetId -eq 'ZD80005')
$c = Get-DailyActivityCounts $rows
XCheck 'counts by school, swaps with the check-ins' ($c['Testfield Elementary'].HandOut -eq 1 -and $c['Otherby Middle'].CheckIn -eq 1 -and $c['Otherby Middle'].Swap -eq 1 -and $c['(No school)'].Status -eq 1 -and $c['(No school)'].Maintenance -eq 1)

Write-Host "`n--- a maintenance ticket links to the helpdesk"
$null = Add-MaintenanceRow -AssetId 'ZK70006' -Serial 'ZKSER6' -Type 'Keyboard replaced' -Notes '' -Ticket '4321'
$tk = @(Get-DailyActivityRows -From $today -To $today | Where-Object { $_.AssetId -eq 'ZK70006' })
XCheck 'the row has its ticket' ($tk.Count -eq 1 -and $tk[0].Ticket -eq '4321') "$($tk.Count)"
$tout = Export-DailyActivity -From $today -To $today
$turl = Get-TicketUrl '4321'
$tcsv = @(Import-Csv -LiteralPath $tout.Csv | Where-Object { $_.AssetID -eq 'ZK70006' })
XCheck '  the page links it, the CSV has the number and the link' ($turl -and ([IO.File]::ReadAllText($tout.Path)) -like "*href=*$turl*" -and $tcsv[0].Ticket -eq '4321' -and $tcsv[0].TicketLink -eq $turl) $turl

Write-Host "`n--- the page and the CSV"
$out = Export-DailyActivity -From $today -To $today
$html = [IO.File]::ReadAllText($out.Path)
XCheck 'a page and a CSV in data\reports' ((Test-Path -LiteralPath $out.Path) -and (Test-Path -LiteralPath $out.Csv) -and $out.Path -like '*\reports\daily-activity-*.html')
XCheck '  the page: the counts, the schools, every event, the CSV linked' ($html -like '*Daily activity:*By school*Testfield Elementary*Every event*Screen replaced*ZD80004*' -and $html -like "*$([IO.Path]::GetFileName($out.Csv))*" -and $out.HandOut -ge 1 -and $out.Swap -ge 1)
$csv = @(Import-Csv -LiteralPath $out.Csv | Where-Object { $_.AssetID -like 'ZD8*' })
XCheck '  the CSV: the same four, with kind, school and detail' ($csv.Count -eq 4 -and $csv[1].Kind -eq 'Check-ins' -and $csv[1].Detail -eq 'Swapped for ZD80001' -and $csv[0].School -eq 'Testfield Elementary') "$($csv.Count)"
$pd = [IO.File]::ReadAllText((Export-DailyActivity -From $yday -To $today).Path)
XCheck '  more than one day: a heading per day' ($pd -like "*$($yday.ToString('dddd yyyy-MM-dd'))*$($today.ToString('dddd yyyy-MM-dd'))*")

Write-Host "`n--- the window"
$r = Show-DailyActivityDialog -Test {
    param($dl)
    $f = $dl.Controls.Find('dtFrom', $true)[0]; $t = $dl.Controls.Find('dtTo', $true)[0]
    XCheck 'today to start with' ($f.Value.Date -eq $today -and $t.Value.Date -eq $today)
    Set-DailyDates ($dl.Controls.Find('btnWeek', $true)[0]) $today.AddDays(-(([int]$today.DayOfWeek + 6) % 7)) $today
    XCheck 'This week: from Monday' ($f.Value.DayOfWeek -eq 'Monday' -and $t.Value.Date -eq $today)
    Set-DailyDates ($dl.Controls.Find('btnYesterday', $true)[0]) $yday $yday
    [System.Windows.Forms.DialogResult]::OK
}
$yc = @(Import-Csv -LiteralPath $r.Csv | Where-Object { $_.AssetID -like 'ZD8*' })
XCheck 'Make report: yesterday only' ($r -and $yc.Count -eq 1 -and $yc[0].AssetID -eq 'ZD80005') "$($yc.Count)"
XCheck 'Cancel: nothing made' ($null -eq (Show-DailyActivityDialog -Test { [System.Windows.Forms.DialogResult]::Cancel }))

Write-Host "`n--- where it is"
XCheck 'Manage > Reports lists it' ((Get-ReportIndex 'DailyActivity') -ge 0)
$mi = @($mnuReports.DropDownItems | Where-Object { $_.Text -like 'Daily activity*' })
XCheck 'Reports menu: Daily activity... (Ctrl+D)' ($mi.Count -eq 1)
Write-Host "$script:XPass passed, $script:XFail failed"
