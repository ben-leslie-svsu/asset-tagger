# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Stolen (mark, scan it, recover), Students without a device (and Doesn't
# need one), Devices of students who left, Not used, the reports picker and
# the tabbed Station settings. Sandbox data and made-up students only; no
# names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XPart($d, [string]$n) { return $d.Controls.Find($n, $true)[0] }
$script:XGetState = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance')
function XIsOn($c) { [bool]$script:XGetState.Invoke($c, @([int]2)) }
Write-Host "`n=== Stolen and student reports ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 4)
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '6' * $base.Length } else { "$($base)ZZ6" }
$sid2 = if ($base -match '^\d+$') { '5' * $base.Length } else { "$($base)ZZ5" }
$gone = if ($base -match '^\d+$') { '4' * $base.Length } else { "$($base)ZZ4" }
$script:Roster[$sid] = 'Quillon Marbleworth'; $script:Roster[$sid2] = 'Tess Marblo'; $script:Roster.Remove($gone)
XCheck 'four free devices and made-up students' ($free.Count -eq 4)
$a1, $a2, $a3, $a4 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
function Out-To($a, $id, $at, $name = '') {
    if (-not $name) { $name = $script:Roster[$id] }
    Add-IssueRow $a $sn[$a] $id $name 'Issued' 'test'
    $script:IssuedByAsset[$a] = @{ StudentId = $id; Name = $name; At = $at }
}

Write-Host "`n--- stolen"
XCheck 'Stolen is a condition, out of service' ($script:ConditionStatuses -contains 'Stolen' -and $script:OutOfService -contains 'Stolen')
Out-To $a1 $sid '2026-01-05T10:00:00Z'
$r = Invoke-StolenReport -AssetId $sn[$a1] -Note 'Taken from a locker' -Police '26-0042'
$c = Get-DeviceCondition $a1
XCheck 'marked: checked in first, Stolen, the police report in the note' (-not $script:IssuedByAsset.ContainsKey($a1) -and $c.Status -eq 'Stolen' -and $c.Note -like '*police report 26-0042*' -and $r.StudentId -eq $sid -and $r.Main -eq "STOLEN $a1") $r.Sub
XCheck '  the reason on the check-in, and a touch' (@(Import-Csv -LiteralPath $script:ReturnReasonsPath | Where-Object { $_.AssetID -eq $a1 -and $_.Reason -eq 'Stolen: Taken from a locker' }).Count -eq 1 -and @(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.AssetID -eq $a1 -and $_.Type -eq 'Reported stolen' }).Count -eq 1)
$x = ''; try { $null = Invoke-StolenReport -AssetId $a1 -Note 'again' } catch { $x = "$($_.Exception.Message)" }
XCheck '  not twice' ($x -like '*already marked stolen*') $x
$x = ''; try { $null = Invoke-StolenReport -AssetId $a2 -Note ' ' } catch { $x = "$($_.Exception.Message)" }
XCheck '  a note is required' ($x -like 'Say what happened*') $x
$p = Get-IssuePlan -StudentId $sid2 -Device $a1
XCheck '  can''t be handed out' ($p.Action -eq 'out-of-service') $p.Message
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sn[$a1]
XCheck 'scanned in any mode: the stolen banner' ($lblStatus.Text -eq "REPORTED STOLEN $a1") $lblStatus.Text
Set-ScanMode 'Tag' -Quiet
$cm = @($cmPool.Items | ForEach-Object { $_.Text })
XCheck 'right-click a device: Mark lost or stolen...' (@($cm | Where-Object { $_ -like 'Mark lost or stolen*' -or $_ -like 'Recovered*' }).Count -eq 1) ($cm -join '|')
$r = Invoke-StolenRecovered -AssetId $a1 -Note 'Found by the police' -Reenable $false
XCheck 'recovered: a spare again, a touch' (-not (Get-DeviceCondition $a1) -and (Test-SpareDevice $a1) -and @(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.AssetID -eq $a1 -and $_.Type -eq 'Recovered' }).Count -eq 1) $r.Sub
XCheck '  no longer stops a scan' (-not (Test-StolenScan $sn[$a1]))

Write-Host "`n--- students without a device"
$rows = @(Get-NoDeviceRows)
$me = @($rows | Where-Object { $_.User -eq $sid })
XCheck 'a student with nothing: listed, needs a device' ($me.Count -eq 1 -and $me[0].Status -eq 'Needs a device' -and $me[0].Issue -like "*Had $a1*") "$($me.Count)"
XCheck '  one with a device: not listed' (-not @($rows | Where-Object { $script:IssuedByAsset.Values.StudentId -contains $_.User }).Count)
XCheck 'no-device.csv is backed up' (@(Get-BackupFiles) -contains $script:NoDevicePath)
XCheck 'Doesn''t need one: marked' ((Set-NoDeviceMark -StudentId @($sid) -Reason 'Uses their own device') -eq 1 -and (Get-NoDeviceMarks).ContainsKey($sid))
XCheck '  off the list' (-not @(Get-NoDeviceRows | Where-Object { $_.User -eq $sid }).Count)
$m = @(Get-NoDeviceRows -Marked | Where-Object { $_.User -eq $sid })
XCheck '  Show skipped lists it again' ($m.Count -eq 1 -and $m[0].Status -eq "Doesn't need one" -and $m[0].Issue -like '*Uses their own device*')
XCheck '  same again: nothing written' ((Set-NoDeviceMark -StudentId @($sid) -Reason 'Uses their own device') -eq 0)
XCheck '  needs one again' ((Set-NoDeviceMark -StudentId @($sid) -Clear) -eq 1 -and @(Get-NoDeviceRows | Where-Object { $_.User -eq $sid }).Count -eq 1)
$x = ''; try { $null = Set-NoDeviceMark -StudentId @($sid) } catch { $x = "$($_.Exception.Message)" }
XCheck '  a reason is required' ($x -like 'Say why*') $x

Write-Host "`n--- students who left, not used"
Out-To $a2 $gone '2026-01-05T10:00:00Z' 'Pell Archwright'
$l = @(Get-LeaverRows | Where-Object { $_.AssetId -eq $a2 })
XCheck 'a device with a student no longer on the list' ($l.Count -eq 1 -and $l[0].User -eq $gone -and $l[0].Issue -like '*not on the student list*')
XCheck '  a student on the list: not' (-not @(Get-LeaverRows | Where-Object { $_.User -eq $sid }).Count)
$null = Invoke-Return -AssetId $a2 -Note 'test'
$now = [DateTime]::UtcNow
Out-To $a3 $sid2 $now.AddDays(-60).ToString('yyyy-MM-ddTHH:mm:ssZ')
Out-To $a4 $sid $now.AddDays(-3).ToString('yyyy-MM-ddTHH:mm:ssZ')
$cache = @{ Devices = @(
    @{ Serial = $sn[$a3]; Status = 'ACTIVE'; LastSync = $now.AddDays(-30).ToString('yyyy-MM-ddTHH:mm:ssZ'); Model = 'Test book'; OU = '/Test'; Location = ''; AutoUpdateThrough = '' }
    @{ Serial = $sn[$a4]; Status = 'ACTIVE'; LastSync = $now.AddDays(-30).ToString('yyyy-MM-ddTHH:mm:ssZ'); Model = 'Test book'; OU = '/Test'; Location = ''; AutoUpdateThrough = '' }
) }
$n = @(Get-NotUsedRows -Cache $cache -Days 14 -Now $now | Where-Object { $_.AssetId -in $a3, $a4 })
XCheck 'not used for 30 days: listed' ($n.Count -eq 1 -and $n[0].AssetId -eq $a3 -and $n[0].Issue -like 'Not used for 30 days*') (@($n.AssetId) -join ',')
XCheck '  handed out 3 days ago: too soon to say' (-not @($n | Where-Object { $_.AssetId -eq $a4 }).Count)
XCheck '  45 days: not' (-not @(Get-NotUsedRows -Cache $cache -Days 45 -Now $now | Where-Object { $_.AssetId -eq $a3 }).Count)
$cache.Devices[0].Status = 'DISABLED'
XCheck '  disabled in Google: not' (-not @(Get-NotUsedRows -Cache $cache -Days 14 -Now $now | Where-Object { $_.AssetId -eq $a3 }).Count)
XCheck 'the days come from settings (14)' ([int]$cfg.NotUsedDays -ge 1)
foreach ($a in $a3, $a4) { $null = Invoke-Return -AssetId $a -Note 'test' }

Write-Host "`n--- reports in one place"
$cat = @(Get-ReportCatalog)
XCheck 'the picker: every report, grouped' ($cat.Count -ge 25 -and (@($cat.Group | Select-Object -Unique) -join '|') -eq 'Students|Devices|Chromebooks in Google|Work log|Exports') (@($cat.Group | Select-Object -Unique) -join '|')
XCheck '  the new ones there' ((Get-ReportIndex 'NoDevice') -ge 0 -and (Get-ReportIndex 'Leavers') -ge 0 -and (Get-ReportIndex 'NotUsed') -ge 0 -and (Get-ReportIndex 'Nope') -eq -1)
$mh = Initialize-ManageHost
XCheck 'Manage > Reports lists them' ($mh.Report.Items.Count -eq $cat.Count -and $mh.Report.Items[0] -eq (Format-ReportChoice $cat[0]))
$mh.Report.SelectedIndex = Get-ReportIndex 'NoDevice'
XCheck '  Students without a device: Show skipped and Doesn''t need one...' ((XIsOn $mh.ReportMarked) -and (XIsOn $mh.ReportSkip))
$mh.Report.SelectedIndex = Get-ReportIndex 'NotUsed'
XCheck '  Not used: the days box' ((XIsOn $mh.Number) -and -not (XIsOn $mh.ReportSkip))

Write-Host "`n--- station settings"
$null = Show-StationSettings -Test {
    param($d)
    $tabs = XPart $d 'tabSettings'
    XCheck 'seven tabs' ((@($tabs.TabPages | ForEach-Object { $_.Text }) -join '|') -eq 'General|Hand out and check in|Google|Reports|Loaners|Office and sharing|Email') (@($tabs.TabPages | ForEach-Object { $_.Text }) -join '|')
    XCheck '  Not used days shown' ([int](XPart $d 'numNotUsedDays').Value -eq [int]$cfg.NotUsedDays)
    XCheck '  check-in reasons, one a line' ((XPart $d 'txtCheckInReasons').Lines.Count -eq @($cfg.CheckInReasons).Count)
    [System.Windows.Forms.DialogResult]::Cancel
}
Write-Host "$script:XPass passed, $script:XFail failed"
