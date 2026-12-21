# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Duplicate assignment guard (12b-DupGuard.ps1): the same student scanned
# again soon after a hand-out locks the scan box with an alarm. Sandbox copy
# of the records; no names printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== DupGuard ==="
$live = Join-Path $script:AppRoot 'data-full'
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv') { if (Test-Path -LiteralPath "$live\$n") { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force } }
if (Test-Path -LiteralPath $script:ConditionPath) { Remove-Item -LiteralPath $script:ConditionPath }
Initialize-Data; Initialize-Students; Build-PoolView
function Main { "$($lblStatus.Text)" }
function Holder([string]$a) { if ($script:IssuedByAsset.ContainsKey($a)) { [string]$script:IssuedByAsset[$a].StudentId } else { '' } }

$wasDup = @($cfg['DupWindowMinutes'], $cfg['DupLockSeconds'], $cfg['DupAlarmVolume'])
$cfg['DupWindowMinutes'] = 30; $cfg['DupLockSeconds'] = 15; $cfg['DupAlarmVolume'] = 80
$script:BulkSwap = $false
$sid = [string]@($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object | Select-Object -First 1)[0]
$free = @($script:AssignedById.Keys | Sort-Object | Where-Object { (Get-IssuePlan -StudentId $sid -Device $_).Action -eq 'issue' } | Select-Object -First 4)
if (-not $sid -or $free.Count -lt 4) { XCheck 'a free student and two spares to test with' $false "$($free.Count)" }
else {
    $d1 = [string]$free[0]; $d2 = [string]$free[1]; $d3 = [string]$free[2]; $d4 = [string]$free[3]
    Set-ScanMode 'HandOut' -Quiet
    Invoke-Scan $sid; Invoke-Scan $d1
    XCheck 'first hand-out goes through' ((Holder $d1) -eq $sid) (Main)
    $plays = $script:DupAlarm.Plays
    Invoke-Scan $sid; Invoke-Scan $d2
    $acts = @($script:BannerActions | ForEach-Object { $_.Kind }) -join ','
    XCheck 'same student again: DUPLICATE ASSIGNMENT, locked, nothing changed' ($script:DupLock -and (Main) -eq 'DUPLICATE ASSIGNMENT' -and (Holder $d1) -eq $sid -and -not (Holder $d2) -and $acts -eq 'dupgive,dupkeep') "$(Main) $acts"
    XCheck '  the alarm sounds, the buttons wait with a countdown' ($script:DupAlarm.Plays -gt $plays -and -not $script:BannerButtons[0].Enabled -and -not $script:BannerButtons[1].Enabled -and $script:BannerButtons[0].Text -match '\(1[45]\)$') $script:BannerButtons[0].Text
    $plays = $script:DupAlarm.Plays
    Invoke-Scan $sid
    XCheck '  a scan while locked is refused, the alarm again' ($script:DupLock -and -not $script:PendingStudent -and $script:DupAlarm.Plays -gt $plays -and (Main) -eq 'DUPLICATE ASSIGNMENT') (Main)
    Invoke-BannerAction 1
    XCheck '  a click before the wait is ignored' ([bool]$script:DupLock)
    $lblStatus.Text = 'SOMETHING ELSE'
    $script:DupLock.Until = (Get-Date).AddSeconds(-1)
    Update-DupLock
    XCheck '  after the wait: buttons work, the banner is put back' ($script:BannerButtons[0].Enabled -and $script:BannerButtons[1].Enabled -and $script:BannerButtons[1].Text -eq "Cancel - keep $d1" -and (Main) -eq 'DUPLICATE ASSIGNMENT') "$($script:BannerButtons[1].Text) $(Main)"
    Invoke-BannerAction 1
    XCheck 'Cancel - keep: unlocked, they keep the first device' (-not $script:DupLock -and (Holder $d1) -eq $sid -and -not (Holder $d2) -and (Main) -eq 'NOT HANDED OUT') (Main)
    # Give instead (Bulk swap on, so no swap question).
    $script:BulkSwap = $true
    Invoke-Scan $sid; Invoke-Scan $d2
    XCheck 'Bulk swap on: still locked, nothing swapped' ($script:DupLock -and (Holder $d1) -eq $sid -and -not (Holder $d2)) (Main)
    $script:DupLock.Until = (Get-Date).AddSeconds(-1)
    Invoke-BannerAction 0
    XCheck '  Give instead: the new one is handed out, the old one off them' (-not $script:DupLock -and (Holder $d2) -eq $sid -and -not (Holder $d1)) (Main)
    # A hand-out older than the window is an ordinary swap.
    $script:IssuedByAsset[$d2].At = [DateTime]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    Invoke-Scan $sid; Invoke-Scan $d3
    XCheck 'an older hand-out: no lock, the usual (bulk) swap' (-not $script:DupLock -and (Holder $d3) -eq $sid -and -not (Holder $d2)) (Main)
    # Window 0 = off.
    $cfg['DupWindowMinutes'] = 0
    $script:BulkSwap = $true
    Invoke-Scan $sid; Invoke-Scan $d4
    XCheck 'DupWindowMinutes 0: no check' (-not $script:DupLock -and (Holder $d4) -eq $sid) (Main)
    $script:BulkSwap = $false
    Stop-DupLock
}
$cfg['DupWindowMinutes'] = 30
$w = Get-DupAlarmWav 50
XCheck 'the alarm is a valid WAV (RIFF, 1.2 s mono 16-bit)' ([System.Text.Encoding]::ASCII.GetString($w, 0, 4) -eq 'RIFF' -and $w.Length -eq (44 + [int](22050 * 1.2) * 2)) "$($w.Length)"
$null = Show-StationSettings -Test { param($d)
    $script:DupSet = @('numDupWindow', 'numDupLock', 'numDupVolume' | ForEach-Object { $c = $d.Controls.Find($_, $true); if ($c.Count) { [int]$c[0].Value } else { 'missing' } }) -join ','
}
XCheck 'Station settings: window, wait and volume' ($script:DupSet -eq '30,15,80') $script:DupSet
# Leave the guard as the other suites expect it (off in tests).
$cfg['DupWindowMinutes'] = $wasDup[0]; $cfg['DupLockSeconds'] = $wasDup[1]; $cfg['DupAlarmVolume'] = $wasDup[2]
Write-Host "DupGuard: $script:XPass passed, $script:XFail failed"
