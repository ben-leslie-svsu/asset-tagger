# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Reports > Today's check-ins (live): fills in as devices come back - with the
# student, by bulk return, or collected after Not collected - newest first,
# and greys out an undone one. Sandbox data, made-up students; DryRun is on.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Today's check-ins (live) ==="

$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sidA = if ($base -match '^\d+$') { '5' * $base.Length } else { "$($base)ZZ5" }
$sidB = if ($base -match '^\d+$') { '3' * $base.Length } else { "$($base)ZZ3" }
$script:Roster[$sidA] = 'Quillon Marbleworth'; $script:Roster[$sidB] = 'Odo Pemberly'
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 3)
XCheck 'three free devices' ($free.Count -eq 3)
$a1, $a2, $a3 = $free
function XRow([string]$a) { foreach ($i in $script:LiveInForm.Controls['lvLiveIn'].Items) { if ($i.Tag.AssetId -eq $a) { return $i } }; return $null }
function XHead { return $script:LiveInForm.Controls.Find('lblLiveInCount', $true)[0].Text }

$w = Show-LiveCheckIns -NoShow
XCheck 'the window: its list and heading' ($w -and $script:LiveInForm.Controls['lvLiveIn'] -and (XHead) -like 'Checked in today: *') (XHead)

Write-Host "`n--- bulk return"
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId $sidA -Device $a1)
# Handed out before today: bulk return refuses one handed out today.
$script:IssuedByAsset[$a1].At = [DateTime]::UtcNow.AddDays(-3).ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
$miBulkReturn.Checked = $true
Invoke-Scan $a1
$r1 = XRow $a1
XCheck 'filled in by itself, at the top, bold' ($r1 -and $r1.Index -eq 0 -and $r1.Font.Bold -and $r1.SubItems[7].Text -eq 'bulk return') "$($lblStatus.Text) $(if ($r1) { $r1.SubItems[7].Text })"
XCheck '  who it came back from' ($r1.SubItems[4].Text -eq "Quillon Marbleworth ($sidA)")

Write-Host "`n--- a Not collected device"
$null = Set-DeviceCondition -AssetId $a2 -Status 'NotCollected' -Note 'test'
XCheck 'the heading counts the ones still not collected' ((XHead) -like '*Still not collected: *') (XHead)
$nc = Get-NotCollectedCount
# A second apart: the list is in time order.
Start-Sleep -Milliseconds 1100
Invoke-Scan $a2
$r2 = XRow $a2
XCheck 'scanned in: collected, now at the top' ($r2 -and $r2.Index -eq 0 -and $r2.SubItems[7].Text -eq 'collected' -and $r2.SubItems[8].Text -eq 'was Not collected' -and (Get-NotCollectedCount) -eq $nc - 1) "$($lblStatus.Text)"
XCheck '  the heading counts bulk return and collected' ((XHead) -like '*(bulk return or collected: *') (XHead)
$null = Invoke-UndoReturn -AssetId $a2
$r2 = XRow $a2
XCheck '  undone: greyed and marked' ($r2 -and $r2.SubItems[7].Text -eq 'collected - UNDONE' -and $r2.ForeColor.R -eq 150) "$(if ($r2) { $r2.SubItems[7].Text })"
$miBulkReturn.Checked = $false

Write-Host "`n--- with the student"
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId $sidB -Device $a3)
Set-ScanMode 'CheckIn' -Quiet
Start-Sleep -Milliseconds 1100
Invoke-Scan $a3
Invoke-Scan $sidB
$r3 = XRow $a3
XCheck 'checked in with the student' ($r3 -and $r3.Index -eq 0 -and $r3.SubItems[7].Text -eq 'with student') "$($lblStatus.Text)"
$null = Invoke-UndoReturn -AssetId $a3
$r3 = XRow $a3
XCheck '  undone: greyed, and the next one is shaded instead' ($r3 -and $r3.SubItems[7].Text -eq 'with student - UNDONE' -and -not $r3.Font.Bold) "$(if ($r3) { $r3.SubItems[7].Text })"
$rows = @(Get-TodayCheckIns | Where-Object { $_.AssetId -in @($a1, $a2, $a3) })
XCheck 'oldest first, numbered' ($rows.Count -eq 3 -and $rows[0].AssetId -eq $a1 -and $rows[0].N -lt $rows[2].N)

Write-Host "`n--- where it is"
XCheck 'Reports menu: Today''s check-ins (live)' (@($mnuReports.DropDownItems | Where-Object { $_.Text -eq "Today's check-ins (live)" }).Count -eq 1)
XCheck 'Manage > Reports lists it' ((Get-ReportIndex 'LiveCheckIns') -ge 0)
$script:LiveInForm.Dispose(); $script:LiveInForm = $null
Set-ScanMode 'Tag' -Quiet
Write-Host "$script:XPass passed, $script:XFail failed"
