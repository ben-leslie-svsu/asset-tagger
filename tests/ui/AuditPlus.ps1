# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Command barcodes (switch modes, undo, cancel, damaged, the sheet), the audit
# schedule (saved cart checks), suspected missing, comparing two audits and the
# inventory summary. Sandbox data and made-up students only; nothing printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Command barcodes and audits ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 4)
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '1' * $base.Length } else { "$($base)ZZ1" }
$script:Roster[$sid] = 'Quillon Marbleworth'
XCheck 'four free devices and a made-up student' ($free.Count -eq 4)
$a1, $a2, $a3, $a4 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }

Write-Host "`n--- command barcodes"
XCheck 'only the exact values are commands' ((Get-CommandName 'CMD-UNDO') -eq 'UNDO' -and (Get-CommandName ' cmd-handout ') -eq 'HANDOUT' -and -not (Get-CommandName 'CMD-NOPE') -and -not (Get-CommandName $sn[$a1]))
Set-ScanMode 'Tag' -Quiet
Invoke-Scan 'CMD-HANDOUT'
XCheck 'CMD-HANDOUT: Hand out' ($script:ScanMode -eq 'HandOut')
Invoke-Scan $sid
XCheck '  a student held' ($script:PendingStudent -and $script:PendingStudent.Id -eq $sid)
Invoke-Scan 'CMD-CANCEL'
XCheck 'CMD-CANCEL: dropped, like Esc' (-not $script:PendingStudent -and $lblStatus.Text -eq 'HAND OUT') $lblStatus.Text
Invoke-Scan $sid; Invoke-Scan $sn[$a1]
XCheck '  handed out' ([string]$script:IssuedByAsset[$a1].StudentId -eq $sid)
Invoke-Scan 'CMD-UNDO'
XCheck 'CMD-UNDO in Hand out: the hand-out undone' (-not $script:IssuedByAsset.ContainsKey($a1)) $lblStatus.Text
Invoke-Scan $sid; Invoke-Scan $sn[$a1]
Invoke-Scan 'CMD-CHECKIN'
XCheck 'CMD-CHECKIN: Check in' ($script:ScanMode -eq 'CheckIn')
$null = Invoke-Return -AssetId $a1 -Note 'test'
$script:LastHandledId = $a1
$keep = ${function:Request-DeviceCondition}
$script:AskedBroken = ''
function Request-DeviceCondition { param($Owner, [string]$AssetId, [string]$Status) $script:AskedBroken = "$AssetId|$Status"; return $true }
Invoke-Scan 'CMD-DAMAGED'
XCheck 'CMD-DAMAGED: asks to mark the last device broken' ($script:AskedBroken -eq "$a1|Broken") $script:AskedBroken
Set-Item -Path Function:Request-DeviceCondition -Value $keep
XCheck '  never scanned as a serial' (-not (@($script:AssignedById.Values) -contains 'CMD-DAMAGED'))
Set-ScanMode 'Tag' -Quiet
$page = Export-CommandSheet
$html = [IO.File]::ReadAllText($page)
XCheck 'the sheet: every command with a barcode' ((@($script:Commands.Keys | Where-Object { $html -like "*CMD-$_*" }).Count -eq $script:Commands.Count) -and $html -like '*<svg*' -and (Split-Path -Parent $page) -eq (Get-ReportsFolder))
Remove-Item -LiteralPath $page
XCheck '  File menu and the report list' (@($mnuFile.DropDownItems | Where-Object { $_.Text -eq 'Command barcode sheet' }).Count -eq 1 -and (Get-ReportIndex 'CommandSheet') -ge 0)

Write-Host "`n--- audit schedule"
$cid = 'ZT-' + (Get-Random -Minimum 100 -Maximum 999)
$null = Set-Cart -Id $cid -School 'Test School' -Name 'Test Cart Z' -Slots 4
$null = Add-DeviceToCart -Device $a2 -CartId $cid
$null = Add-DeviceToCart -Device $a3 -CartId $cid
$row = @(Get-AuditScheduleRows | Where-Object { $_.Location -like "*($cid)" })
XCheck 'a cart never checked: due' ($row.Count -eq 1 -and $row[0].Status -eq 'Cart: due' -and $row[0].Issue -like 'Never checked*' -and $row[0].User -eq '2 devices') "$($row.Count)"
$au = Get-CartAudit -CartId $cid -Scanned @($sn[$a2])
Save-CartAudit $au
$row = @(Get-AuditScheduleRows | Where-Object { $_.Location -like "*($cid)" })
XCheck 'checked: OK, with what was found' ($row[0].Status -eq 'Cart: OK' -and $row[0].Issue -like '*1 in place, 1 missing.*') $row[0].Issue
XCheck '  the device found gets an Audited touch' (@(Get-TouchRows -AssetId $a2 | Where-Object { $_.Kind -eq 'Audit' -and $_.Note -eq "cart $cid" }).Count -eq 1)
XCheck '  cart-audits.csv is backed up' (@(Get-BackupFiles) -contains $script:CartAuditsPath)
$row = @(Get-AuditScheduleRows -Now ([DateTime]::UtcNow.AddDays(120)) | Where-Object { $_.Location -like "*($cid)" })
XCheck '  120 days later: due again' ($row[0].Status -eq 'Cart: due')
XCheck 'schools listed with how much was audited' (@(Get-AuditScheduleRows | Where-Object { $_.Status -like 'School:*' -and $_.UpdatesTo -like '*% audited' }).Count -ge 1)

Write-Host "`n--- suspected missing"
$now = [DateTime]::UtcNow
$sm = @(Get-SuspectedMissingRows -Days 60 -Now $now | Where-Object { $_.AssetId -in $a2, $a4 })
XCheck 'touched today: not suspected' (-not $sm.Count) (@($sm.AssetId) -join ',')
$sm = @(Get-SuspectedMissingRows -Days 60 -Now $now.AddDays(200) | Where-Object { $_.AssetId -eq $a2 })
XCheck '200 days on, nothing since: suspected, with where it should be' ($sm.Count -eq 1 -and $sm[0].Status -like 'In *Test Cart Z*' -and $sm[0].Issue -like 'Last at the station*' -and $sm[0].Issue -like '*Last audited*') "$($sm.Count) $($sm[0].Status)"
$cache = @{ Devices = @(@{ Serial = $sn[$a2]; Status = 'ACTIVE'; LastSync = $now.AddDays(195).ToString('yyyy-MM-ddTHH:mm:ssZ'); Model = 'Test book'; OU = '/Test' }) }
XCheck '  but Google heard from it lately: not suspected' (-not @(Get-SuspectedMissingRows -Cache $cache -Days 60 -Now $now.AddDays(200) | Where-Object { $_.AssetId -eq $a2 }).Count)
$null = Invoke-StolenReport -AssetId $a4 -Note 'test'
XCheck '  stolen ones left out' (-not @(Get-SuspectedMissingRows -Days 60 -Now $now.AddDays(200) | Where-Object { $_.AssetId -eq $a4 }).Count)

Write-Host "`n--- compare two audits"
if (-not (Test-Path -LiteralPath $script:AuditsDir)) { $null = New-Item -ItemType Directory -Path $script:AuditsDir }
$hdr = 'ScannedUtc,Operator,AssetID,Serial,StudentID,AtStation,GoogleStatus,Model,OsVersion,LastUsed,LastUser,LastSync,OU,Flags,LabelCheck'
$p1 = Join-Path $script:AuditsDir 'audit-20990101-090000.csv'; $p2 = Join-Path $script:AuditsDir 'audit-20990201-090000.csv'
Set-Content -LiteralPath $p1 -Encoding UTF8 -Value @($hdr, "x,t,$a1,$($sn[$a1]),,Spare,ACTIVE,m,1,,,,/A,,", "x,t,$a2,$($sn[$a2]),,Spare,ACTIVE,m,1,,,,/A,,", "x,t,$a3,$($sn[$a3]),,Spare,ACTIVE,m,1,,,,/A,,")
Set-Content -LiteralPath $p2 -Encoding UTF8 -Value @($hdr, "x,t,$a1,$($sn[$a1]),,Spare,ACTIVE,m,1,,,,/A,,", "x,t,$a2,$($sn[$a2]),,Spare,DISABLED,m,1,,,,/A,Disabled in Google,", "x,t,$a4,$($sn[$a4]),,Spare,ACTIVE,m,1,,,,/A,,")
$c = Compare-Audits $p1 $p2
XCheck 'gone, new, changed and the same' (@($c.Gone).Count -eq 1 -and $c.Gone[0].AssetId -eq $a3 -and @($c.New).Count -eq 1 -and $c.New[0].AssetId -eq $a4 -and @($c.Changed).Count -eq 1 -and $c.Changed[0].Text -like "*GoogleStatus 'ACTIVE' -> 'DISABLED'*" -and $c.Same -eq 1)
$cp = Show-AuditCompare -Test { param($d) $d.Controls.Find('cboAuditA', $true)[0].SelectedIndex = 1; $d.Controls.Find('cboAuditB', $true)[0].SelectedIndex = 0; [System.Windows.Forms.DialogResult]::OK }
$ch = if ($cp) { [IO.File]::ReadAllText($cp) } else { '' }
XCheck 'the window: the page for the two picked' ($cp -and $ch -like '*1 not found the second time, 1 new, 1 changed, 1 the same*') "$cp"
if ($cp) { Remove-Item -LiteralPath $cp }
Remove-Item -LiteralPath $p1, $p2

Write-Host "`n--- inventory summary"
$sum = Get-InventorySummary
$n = 0; foreach ($ty in $sum.Keys) { foreach ($s in $sum[$ty].Keys) { foreach ($v in $sum[$ty][$s].Values) { $n += $v } } }
XCheck 'every tagged device counted once' ($n -eq $script:AssignedById.Count) "$n of $($script:AssignedById.Count)"
XCheck '  states: in a cart, stolen' ((Get-DeviceStateName $a2) -eq 'InCart' -and (Get-DeviceStateName $a4) -eq 'Stolen' -and (Get-DeviceStateName $a1) -eq 'Spare')
$ip = Export-InventoryPage
$ih = [IO.File]::ReadAllText($ip)
XCheck 'the page: a table per type, totals' ($ih -like '*<h1>Inventory summary</h1>*' -and $ih -like '*All schools*' -and $ih -like '*In a cart*')
Remove-Item -LiteralPath $ip
foreach ($k in 'AuditSchedule', 'SuspectedMissing', 'AuditCompare', 'Inventory') { if ((Get-ReportIndex $k) -lt 0) { XCheck "report list has $k" $false } }
XCheck 'all four in the report list' ((Get-ReportIndex 'AuditSchedule') -ge 0 -and (Get-ReportIndex 'SuspectedMissing') -ge 0 -and (Get-ReportIndex 'AuditCompare') -ge 0 -and (Get-ReportIndex 'Inventory') -ge 0)
foreach ($a in $a2, $a3) { try { $null = Remove-DeviceFromCart -Device $a } catch { } }
Write-Host "$script:XPass passed, $script:XFail failed"
