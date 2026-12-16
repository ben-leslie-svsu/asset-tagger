# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Sign-in history (who signed in since the last read of each device's recent
# users), the "Using other devices" report and its options, and the daily
# refresh of the Chromebook list. Sandbox data, made-up students and
# example.test accounts only; no names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XClick($b) { $m = [System.Windows.Forms.Button].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance'); [void]$m.Invoke($b, @([EventArgs]::Empty)) }
Write-Host "`n=== Sign-ins and Using other devices ==="

# ---- where it is kept
$dir = Split-Path -Parent $script:GoogleDevicesPath
XCheck 'history files sit with the copy of the Chromebook list' ((Split-Path -Parent $script:SignInHistoryPath) -eq $dir -and (Split-Path -Parent $script:RecentUsersPath) -eq $dir -and $dir -like '*asset-tagger-uitest-*')
XCheck '  not backed up' (@(Get-BackupFiles) -notcontains $script:SignInHistoryPath -and @(Get-BackupFiles) -notcontains $script:RecentUsersPath)
XCheck 'report listed in Manage > Reports' ($script:FleetReports.Contains('OtherDevices'))
XCheck 'settings: daily refresh after 20 hours, 90 days kept' ([int]$cfg.AutoRefreshHours -eq 20 -and [int]$cfg.SignInHistoryDays -eq 90)

# ---- who signed in since the last read
Write-Host "`n--- who signed in since the last read"
$j = { param($x) (@($x) -join ',') }
XCheck 'first read: everyone listed' ((& $j (Get-SignInsSince -Before $null -Now @('a', 'b', 'c'))) -eq 'a,b,c')
XCheck 'one moved to the front' ((& $j (Get-SignInsSince -Before @('a', 'b', 'c') -Now @('b', 'a', 'c'))) -eq 'b')
XCheck 'the last one to the front' ((& $j (Get-SignInsSince -Before @('a', 'b', 'c') -Now @('c', 'a', 'b'))) -eq 'c')
XCheck 'a new account' ((& $j (Get-SignInsSince -Before @('a', 'b') -Now @('d', 'a', 'b'))) -eq 'd')
XCheck 'two since' ((& $j (Get-SignInsSince -Before @('a', 'b', 'c') -Now @('c', 'b', 'a'))) -eq 'c,b')
XCheck 'nothing changed, not synced: nobody' ((& $j (Get-SignInsSince -Before @('a', 'b') -Now @('a', 'b'))) -eq '')
XCheck 'nothing changed, synced: the last user' ((& $j (Get-SignInsSince -Before @('a', 'b') -Now @('a', 'b') -Synced $true)) -eq 'a')
XCheck 'one dropped off the end: nobody' ((& $j (Get-SignInsSince -Before @('a', 'b', 'c') -Now @('a', 'b'))) -eq '')

# ---- the history, read by read
Write-Host "`n--- the history over four reads"
foreach ($p in @($script:SignInHistoryPath, $script:RecentUsersPath)) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p } }
$d0 = (Get-Date).Date.AddDays(-3)
$read = {
    param([int]$Day, $Devs)
    $null = Update-SignInHistory -Devices @($Devs | ForEach-Object { @{ Serial = $_[0]; LastSync = $_[1]; Users = @($_[2]) } }) -Date $d0.AddDays($Day)
}
$m1 = 'qm1@example.test'; $mx = 'other1@example.test'
& $read 0 @(, @('SNA', 's0', @($m1)))
& $read 0 @(@('SNA', 's0', @($m1)), @('SNB', 's0', @($m1, $mx)), @('SNC', 's0', @($m1)))
& $read 1 @(@('SNA', 's1', @($m1)), @('SNB', 's0', @($m1, $mx)), @('SNC', 's1', @($mx, $m1)))
& $read 2 @(@('SNA', 's1', @($m1)), @('SNB', 's2', @($m1, $mx)), @('SNC', 's2', @($m1, $mx)))
$h = Read-SignInHistory
$days = { param($sn, $m) $e = $h["$sn|$m"]; if ($e) { (@($e.Days | ForEach-Object { $_ - (ConvertTo-SignInDay $d0) }) -join ',') } else { '' } }
XCheck 'synced each read: the last user every day' ((& $days 'SNA' $m1) -eq '0,1') (& $days 'SNA' $m1)
XCheck 'not synced, nothing moved: no day' ((& $days 'SNB' $m1) -eq '0,2') (& $days 'SNB' $m1)
XCheck 'moved up: that day' ((& $days 'SNC' $mx) -eq '1' -and (& $days 'SNC' $m1) -eq '0,2') "$(& $days 'SNC' $mx) / $(& $days 'SNC' $m1)"
XCheck 'the same day twice counts once' (@($h["SNA|$m1"].Days).Count -eq 2)
$ru = Read-RecentUsers
XCheck 'each device''s list kept for next time' ((@($ru['SNC'].Users) -join ',') -eq "$m1,$mx" -and $ru['SNC'].LastSync -eq 's2')
$cfg['SignInHistoryDays'] = 2
& $read 3 @(, @('SNA', 's3', @($m1)))
$h = Read-SignInHistory
XCheck 'days older than SignInHistoryDays dropped' ((& $days 'SNA' $m1) -eq '3' -and (& $days 'SNB' $m1) -eq '2' -and -not $h.ContainsKey("SNB|$mx")) "$(& $days 'SNA' $m1) / $(& $days 'SNB' $m1)"
$cfg['SignInHistoryDays'] = 90

# ---- the report
Write-Host "`n--- Using other devices"
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 5)
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$ids = foreach ($c in '7', '8', '9') { if ($base -match '^\d+$') { $c * $base.Length } else { "$($base)ZZ$c" } }
$s1, $s2, $s3 = $ids
$script:Roster[$s1] = 'Quillon Marbleworth'; $script:Roster[$s2] = 'Tess Marblo'; $script:Roster[$s3] = 'Ody Pennant'
XCheck 'five free devices and three made-up students' ($free.Count -eq 5 -and -not @(Get-StudentDevices $s1).Count -and -not @(Get-StudentDevices $s2).Count -and -not @(Get-StudentDevices $s3).Count)
$a1, $a2, $a3, $a4, $a5 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $s1; Invoke-Scan $sn[$a1]
Invoke-Scan $s2; Invoke-Scan $sn[$a4]
Set-ScanMode 'Tag' -Quiet
XCheck 'two of them have a device' ((Get-StudentDevices $s1) -eq $a1 -and (Get-StudentDevices $s2) -eq $a4)
$realMail = ${function:Get-StudentMailGuess}
$mails = @{ $s1 = 'qm@example.test'; $s2 = 'tm@example.test'; $s3 = 'op@example.test' }
function Get-StudentMailGuess([string]$StudentId) { if ($mails.ContainsKey($StudentId)) { return $mails[$StudentId] }; return '' }
$t = ConvertTo-SignInDay (Get-Date)
$hrows = @(
    @($sn[$a1], 'qm@example.test', @(($t - 5), ($t - 4))),
    @($sn[$a2], 'qm@example.test', @(($t - 40), ($t - 3), ($t - 2), ($t - 1))),
    @($sn[$a3], 'qm@example.test', @(($t - 1), $t)),
    @($sn[$a4], 'tm@example.test', @(($t - 6), ($t - 5), ($t - 4), ($t - 3), ($t - 2), ($t - 1), $t)),
    @($sn[$a2], 'tm@example.test', @(, ($t - 2))),
    @($sn[$a3], 'tm@example.test', @(($t - 1), $t)),
    @($sn[$a3], 'op@example.test', @(($t - 4), ($t - 3), ($t - 2))),
    @($sn[$a5], 'op@example.test', @(($t - 10), ($t - 9))),
    @($sn[$a2], 'stranger@example.test', @(($t - 3), ($t - 2), ($t - 1)))
)
Set-Content -LiteralPath $script:SignInHistoryPath -Encoding UTF8 -Value (@('Serial,Email,Days') + @($hrows | ForEach-Object { '{0},{1},{2}' -f $_[0], $_[1], (@($_[2]) -join ' ') }))
$cartKeep = $script:CartByAsset
if (-not $script:CartByAsset) { $script:CartByAsset = @{} }
$script:CartByAsset[$a5] = @{ CartId = 'zz-test'; Slot = 1 }

$rows = @(Get-FleetReport -Kind 'OtherDevices' -Cache $null -Options @{ Days = 30; MinDays = 3; MinDevices = 2; Carts = $false; NoDevice = $true })
$by = @{}; foreach ($r in $rows) { $by[$r.User] = $r }
XCheck 'three students, no one else (an account not on the roster is left out)' ($rows.Count -eq 3 -and $by.ContainsKey($s1) -and $by.ContainsKey($s2) -and $by.ContainsKey($s3)) "$($rows.Count)"
$i1 = "$($by[$s1].Issue)"
XCheck 'not using their own device: the other devices and their days, the old day left out' ($i1 -like 'Not using their own device: other devices on 4 days (*' -and $i1 -like "*$a2 3 days*" -and $i1 -like "*$a3 2 days*") $i1
XCheck '  their own device, how often and when last' ($i1 -like "*Own device on 2 days, last $((Get-Date).Date.AddDays(-4).ToString('yyyy-MM-dd')).") $i1
XCheck '  the row is their own device, and them' ($by[$s1].AssetId -eq $a1 -and $by[$s1].Serial -eq $sn[$a1] -and $by[$s1].User -eq $s1)
$i2 = "$($by[$s2].Issue)"
XCheck 'uses several devices (their own the most)' ($i2 -like 'Uses several devices: other devices on 3 days*' -and $i2 -like '*Own device on 7 days*') $i2
$i3 = "$($by[$s3].Issue)"
XCheck 'no device handed out; the cart device not counted' ($i3 -like 'No device handed out: other devices on 3 days*' -and $i3 -notlike "*$a5*" -and -not $by[$s3].AssetId) $i3
XCheck 'listed by why' ((@($rows | ForEach-Object { $_.Why }) -join ',') -eq 'No device handed out,Not using their own device,Uses several devices')

$rows = @(Get-OtherDevicesRows -Options @{ Days = 30; MinDays = 3; MinDevices = 2; Carts = $true; NoDevice = $true })
$i3 = "$(@($rows | Where-Object { $_.User -eq $s3 })[0].Issue)"
XCheck 'cart devices counted when asked' ($i3 -like '*other devices on 5 days*' -and $i3 -like "*$a5, cart 2 days*") $i3
$rows = @(Get-OtherDevicesRows -Options @{ Days = 30; MinDays = 3; MinDevices = 2; Carts = $false; NoDevice = $false })
XCheck 'students with no device left out when asked' (-not @($rows | Where-Object { $_.User -eq $s3 }).Count -and $rows.Count -eq 2)
$rows = @(Get-OtherDevicesRows -Options @{ Days = 30; MinDays = 4; MinDevices = 2; Carts = $false; NoDevice = $true })
XCheck 'at least 4 days: only the one with 4' ($rows.Count -eq 1 -and $rows[0].User -eq $s1) "$($rows.Count)"
$rows = @(Get-OtherDevicesRows -Options @{ Days = 30; MinDays = 3; MinDevices = 3; Carts = $false; NoDevice = $true })
XCheck 'at least 3 other devices: several-devices one drops' (-not @($rows | Where-Object { $_.User -eq $s2 }).Count -and @($rows | Where-Object { $_.User -eq $s1 }).Count)
$rows = @(Get-OtherDevicesRows -Options @{ Days = 2; MinDays = 2; MinDevices = 2; Carts = $false; NoDevice = $true })
XCheck 'look back 2 days: only what happened in them' ($rows.Count -eq 1 -and $rows[0].User -eq $s1 -and $rows[0].Issue -like 'Not using their own device: other devices on 2 days*Own device not seen in 2 days.') (@($rows | ForEach-Object { $_.Issue }) -join ' / ')
XCheck 'how far back the history goes' ((Get-SignInHistoryNote) -eq "History from $((Get-Date).Date.AddDays(-40).ToString('yyyy-MM-dd')).") (Get-SignInHistoryNote)

# ---- in Manage > Reports: asked first
Write-Host "`n--- Manage > Reports"
$mh = Initialize-ManageHost
$keep = $script:ManUi; $script:ManUi = $mh
$realOpt = ${function:Read-OtherDevicesOptions}
$script:OptAnswer = $null
function Read-OtherDevicesOptions { param($Owner = $null) $script:OptAsked = $true; return $script:OptAnswer }
$mh.Report.SelectedIndex = [array]::IndexOf(@($script:FleetReports.Keys), 'OtherDevices')
XCheck 'no days box (the options are asked instead)' (-not $mh.Number.Visible)
$before = $mh.ReportList.Items.Count
$script:OptAsked = $false
XClick $mh.Show
XCheck 'Show asks first; Cancel shows nothing' ($script:OptAsked -and $mh.ReportList.Items.Count -eq $before)
$script:OptAnswer = @{ Days = 30; MinDays = 3; MinDevices = 2; Carts = $false; NoDevice = $true }
XClick $mh.Show
$null = $mh.ReportList.Handle
XCheck 'the students listed' ($mh.ReportList.Items.Count -eq 3 -and $mh.ReportCount.Text -like '3 students. History from *') "$($mh.ReportList.Items.Count) | $($mh.ReportCount.Text)"
$row1 = @($mh.ReportList.Items | Where-Object { $_.SubItems[5].Text -eq $s1 })[0]
XCheck '  their ID links to the Student tab, their device to the Device tab' ($row1 -and (Get-ListLinkTarget $mh.ReportList $row1 5).Kind -eq 'Student' -and (Get-ListLinkTarget $mh.ReportList $row1 0).Value -eq $a1)
XCheck '  the options kept for next time' ($script:OtherDevicesOptions.MinDays -eq 3)
$mh.ReportFind.Text = 'several'
& $mh.FillReport
XCheck '  Find narrows it' ($mh.ReportList.Items.Count -eq 1 -and $mh.ReportCount.Text -like 'Showing 1 of 3 students.*') $mh.ReportCount.Text
$mh.ReportFind.Text = ''
Set-Item -Path Function:Read-OtherDevicesOptions -Value $realOpt
$script:ManUi = $keep

# ---- the daily refresh
Write-Host "`n--- the daily refresh"
$real = @{}; foreach ($f in 'Test-StationIdle', 'Test-AutoRefreshDue', 'New-FleetRefresh', 'Step-FleetRefresh', 'Save-FleetRefresh') { $real[$f] = (Get-Item "Function:$f").ScriptBlock }
$cfg['AutoRefreshHours'] = 0
XCheck 'off at 0 hours' (-not (Test-AutoRefreshDue))
$cfg['AutoRefreshHours'] = 20
Set-Content -LiteralPath $script:GoogleDevicesPath -Value ($script:GoogleCacheColumns -join ',') -Encoding UTF8
XCheck 'not due while the copy is fresh' (-not (Test-AutoRefreshDue))
$script:Pages = 0; $script:Saved = $false
function Test-StationIdle { return $script:FakeIdle }
function Test-AutoRefreshDue { return $true }
function New-FleetRefresh { return @{ Started = Get-Date; Rows = @() } }
function Step-FleetRefresh($Job) { $script:Pages++; return ($script:Pages -ge 2) }
function Save-FleetRefresh($Job) { $script:Saved = $true; return @{ Count = 5 } }
$script:FakeIdle = $true; $script:AutoRefreshJob = $null; $script:AutoRefreshNextCheck = (Get-Date).AddMinutes(-1)
$script:ManageOn = $true
XCheck 'waits while Manage is open' ((Invoke-AutoRefreshTick) -eq 'waiting')
$script:ManageOn = $false
$script:FakeIdle = $false
XCheck 'waits while the station is busy' ((Invoke-AutoRefreshTick) -eq 'waiting')
$script:FakeIdle = $true
$r1 = Invoke-AutoRefreshTick; $r2 = Invoke-AutoRefreshTick
$script:FakeIdle = $false; $r3 = Invoke-AutoRefreshTick; $script:FakeIdle = $true
$r4 = Invoke-AutoRefreshTick
XCheck 'started, a page, paused for a scan, then saved' ("$r1,$r2,$r3,$r4" -eq 'started,page,waiting,saved' -and $script:Pages -eq 2 -and $script:Saved -and -not $script:AutoRefreshJob) "$r1,$r2,$r3,$r4"
XCheck '  not checked again for a while' ((Invoke-AutoRefreshTick) -eq 'idle')
$script:AutoRefreshJob = @{ Started = (Get-Date).AddMinutes(-61) }
XCheck 'a refresh over an hour old is dropped' ((Invoke-AutoRefreshTick) -eq 'idle' -and -not $script:AutoRefreshJob)
foreach ($f in $real.Keys) { Set-Item -Path "Function:$f" -Value $real[$f] }
XCheck 'the timer is there and not running in tests' ($script:AutoRefreshTimer -and -not $script:AutoRefreshTimer.Enabled)

# ---- tidy up
Set-Item -Path Function:Get-StudentMailGuess -Value $realMail
$script:CartByAsset.Remove($a5); if (-not $cartKeep) { $script:CartByAsset = $cartKeep }
Set-ScanMode 'CheckIn' -Quiet
foreach ($x in @(@($a1, $s1), @($a4, $s2))) { if ($script:IssuedByAsset.ContainsKey($x[0])) { $null = Invoke-Return -AssetId $x[0] -Note 'test' } }
Set-ScanMode 'Tag' -Quiet
foreach ($id in $ids) { $script:Roster.Remove($id) }
Write-Host "$script:XPass passed, $script:XFail failed"
