# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Repeat repairs: counted from repairs and damage check-ins this school year
# (a check-in and a repair the same day are one), flagged on the HANDED OUT
# banner and when sent for repair, listed in Manage > Reports, set in Station
# settings. Sandbox data and made-up students only; no names or IDs printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XPart($d, [string]$n) { return $d.Controls.Find($n, $true)[0] }
Write-Host "`n=== Repeat repairs ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 3)
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '3' * $base.Length } else { "$($base)ZZ3" }
$sid2 = if ($base -match '^\d+$') { '2' * $base.Length } else { "$($base)ZZ2" }
$script:Roster[$sid] = 'Quillon Marbleworth'; $script:Roster[$sid2] = 'Tess Marblo'
XCheck 'three free devices and two made-up students' ($free.Count -eq 3)
$a1, $a2, $a3 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
foreach ($f in @($script:RepairsPath, $script:ReturnReasonsPath)) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f } }
$script:RepairCache = $null; $script:ReturnReasonCache = $null; $script:RepeatCache = $null

XCheck 'settings: 3 times, the year from July' ((Get-RepeatRepairLimit) -eq 3 -and (Get-SchoolYearStart ([datetime]'2026-12-16')) -eq [datetime]'2026-07-01' -and (Get-SchoolYearStart ([datetime]'2027-03-02')) -eq [datetime]'2026-07-01' -and (Get-SchoolYearStart ([datetime]'2026-06-30')) -eq [datetime]'2025-07-01')

# Old damage (last school year), two damage check-ins this year, one not damage.
$now = [DateTime]::UtcNow
$iso = { param($d) $d.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture) }
$start = (Get-SchoolYearStart).ToUniversalTime()
$null = Set-ReturnReason -AssetId $a1 -StudentId $sid -At (& $iso $start.AddDays(-20)) -Reason 'Cracked screen'
$null = Set-ReturnReason -AssetId $a1 -StudentId $sid -At (& $iso $start.AddDays(2)) -Reason 'Cracked screen'
$null = Set-ReturnReason -AssetId $a1 -StudentId $sid -At (& $iso $start.AddDays(9)) -Reason 'Keyboard not working'
$null = Set-ReturnReason -AssetId $a2 -StudentId $sid -At (& $iso $start.AddDays(10)) -Reason 'Moved to another school'
$rr = Get-RepeatRepairs
XCheck 'counted: damage check-ins this school year only' ($rr.Devices[$a1].Count -eq 2 -and $rr.Students[$sid].Count -eq 2 -and -not $rr.Devices.ContainsKey($a2)) "$($rr.Devices[$a1].Count) $($rr.Students[$sid].Count)"
XCheck '  under 3: no flag' (-not (Get-RepeatRepairText -AssetId $a1 -StudentId $sid))

# Third: checked in damaged and sent for repair today = one event.
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a1]
XCheck 'set up: handed out' ([string]$script:IssuedByAsset[$a1].StudentId -eq $sid)
$x = Start-Repair -AssetId $a1 -Problem 'Cracked screen'
$rr = Get-RepeatRepairs
XCheck 'a check-in and a repair the same day: one more, not two' ($rr.Devices[$a1].Count -eq 3 -and $rr.Students[$sid].Count -eq 3) "$($rr.Devices[$a1].Count)"
XCheck '  sending it for repair says so' ($x.Text -like "*REPEAT REPAIRS: $a1 has been in for repair or damage 3 times this school year.*" -and $x.Text -like '*This student has brought devices back damaged or for repair 3 times*') $x.Text
$null = Complete-Repair -RepairId $x.Repair.Id -Outcome 'Repaired' -Then 'Spare'
XCheck '  back from repair' (-not (Get-OpenRepair $a1))

Write-Host "`n--- the hand-out banner"
Invoke-Scan $sid2; Invoke-Scan $sn[$a1]
XCheck 'a device with 3: flagged amber, to any student' ([string]$script:IssuedByAsset[$a1].StudentId -eq $sid2 -and $pnlStatus.BackColor.ToArgb() -eq $clrWarn.ToArgb() -and $lblStatusSub.Text -like "*REPEAT REPAIRS: $a1*" -and $lblStatusSub.Text -notlike '*This student*') $lblStatusSub.Text
$null = Invoke-Return -AssetId $a1 -Note 'test'
Invoke-Scan $sid; Invoke-Scan $sn[$a3]
XCheck 'a student with 3: flagged with any device' ([string]$script:IssuedByAsset[$a3].StudentId -eq $sid -and $lblStatusSub.Text -like '*This student has brought devices back damaged or for repair 3 times*' -and $lblStatusSub.Text -notlike '*REPEAT REPAIRS*') $lblStatusSub.Text
$null = Invoke-Return -AssetId $a3 -Note 'test'
Invoke-Scan $sid2; Invoke-Scan $sn[$a2]
XCheck 'neither: no flag' ($lblStatusSub.Text -notlike '*REPEAT*' -and $lblStatusSub.Text -notlike '*damaged or for repair*') $lblStatusSub.Text
$null = Invoke-Return -AssetId $a2 -Note 'test'
Set-ScanMode 'Tag' -Quiet

Write-Host "`n--- the report"
$rows = @(Get-FleetReport -Kind 'RepeatRepairs' -Cache $null -Number 3)
$d = @($rows | Where-Object { $_.AssetId -eq $a1 })
$s = @($rows | Where-Object { -not $_.AssetId -and $_.User -eq $sid })
XCheck 'a row for the device and one for the student, devices first' ($d.Count -eq 1 -and $s.Count -eq 1 -and $d[0].Status -eq 'Device: 3 times' -and $s[0].Status -eq 'Student: 3 times' -and [array]::IndexOf($rows, $d[0]) -lt [array]::IndexOf($rows, $s[0])) "$($rows.Count)"
XCheck '  each event listed' ($d[0].Issue -like '*checked in: Cracked screen*' -and $d[0].Issue -like '*repair: Cracked screen*' -and $s[0].Issue -like "*Devices: $a1*") $d[0].Issue
XCheck '  4 times: none' (-not @(Get-FleetReport -Kind 'RepeatRepairs' -Cache $null -Number 4).Count)
$i = Get-ReportIndex 'RepeatRepairs'
XCheck 'in the report list under Devices' ($i -ge 0 -and (Get-ReportCatalog)[$i].Group -eq 'Devices')
$mh = Initialize-ManageHost
$mh.Report.SelectedIndex = $i
XCheck '  the Times box, starting at the setting' ($mh.NumLabel.Text -eq 'Times' -and [int]$mh.Number.Value -eq 3)

Write-Host "`n--- settings"
$null = Show-StationSettings -Test {
    param($dl)
    XCheck 'Station settings > Reports: repeat repairs and the school year' ([int](XPart $dl 'numRepeatRepairs').Value -eq 3 -and [int](XPart $dl 'numSchoolYearMonth').Value -eq 7)
    [System.Windows.Forms.DialogResult]::Cancel
}
Write-Host "$script:XPass passed, $script:XFail failed"
