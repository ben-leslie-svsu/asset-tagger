# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Hand out: scanning a student, then their own old device that a bulk swap left
# Not collected, gives it back to them (12-Scanning.ps1, Invoke-HandOutDevice).
# Works on a sandbox copy of the records; prints no names or student IDs.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function Invoke-PrintStudentLabel { param($Student, [string]$AssetId) }
Write-Host "`n=== HandBackScan ==="

$live = Join-Path $script:AppRoot 'data-full'   # Run-Tests.ps1's copy of every record, never the station's own
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv','old-list.csv','imports.csv','import-followups.csv') {
    if (Test-Path -LiteralPath "$live\$n") { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force }
}
if (Test-Path -LiteralPath $script:ConditionPath) { Remove-Item -LiteralPath $script:ConditionPath }
$script:Pool = @(Import-Csv -LiteralPath $script:AssetCsvPath | ForEach-Object { "$($_.AssetID)".Trim() })
Initialize-Data; Initialize-Students; Build-PoolView
Set-StudentLabelPrinting $false
$script:BulkSwap = $false; $script:SwapAnswerOverride = $null; $script:SwapAnswers.Clear()
Set-ScanMode 'HandOut' -Quiet
function Get-Main { "$($lblStatus.Text)" }

$one = @($script:IssuedByAsset.Keys | Where-Object { @(Get-StudentDevices $script:IssuedByAsset[$_].StudentId).Count -eq 1 -and -not (Get-DeviceCondition $_) } | Sort-Object)
$free = @($script:AssignedById.Keys | Where-Object { -not $script:IssuedByAsset.ContainsKey($_) -and -not (Get-DeviceCondition $_) } | Sort-Object)
XCheck 'records to work with' ($one.Count -ge 3 -and $free.Count -ge 3) "$($one.Count) $($free.Count)"

# ---- A: bulk-swapped to a new device, then the new one came back (declined)
$X = $one[0]; $A = [string]$script:IssuedByAsset[$X].StudentId; $N = $free[0]
$script:BulkSwap = $true
$script:SwapAnswerOverride = $true
Invoke-Scan $A; Invoke-Scan $N
$script:SwapAnswerOverride = $null
$script:BulkSwap = $false
XCheck 'bulk swap: the old device is Not collected' ((Test-NotCollected $X) -and $script:IssuedByAsset[$N].StudentId -eq $A) (Get-Main)
$null = Invoke-Return -AssetId $N -Note 'test: declined the new device'
Clear-PendingStudent
XCheck '  the new device came back' (-not $script:IssuedByAsset.ContainsKey($N))

# Another student scanning A's old device: still refused.
$B = [string]$script:IssuedByAsset[$one[1]].StudentId
$rows0 = @(Get-Content -LiteralPath $script:IssuePath).Count
Invoke-Scan $B; Invoke-Scan $X
XCheck 'someone else: still refused, nothing written' ((Get-Main) -eq 'NOT HANDED OUT' -and (Test-NotCollected $X) -and @(Get-Content -LiteralPath $script:IssuePath).Count -eq $rows0) (Get-Main)
Clear-PendingStudent

# A scans their own old device: handed back, no question.
$script:SwapAnswers.Clear()
Invoke-Scan $A; Invoke-Scan $X
XCheck 'their own old device: handed back' ($script:IssuedByAsset[$X].StudentId -eq $A -and -not (Test-NotCollected $X) -and (Get-Main) -like 'HANDED BACK*') (Get-Main)
XCheck '  no question asked, nothing pending' ($script:SwapAnswers.Count -eq 0 -and -not $script:PendingStudent)
XCheck '  banner says it is no longer Not collected' ($lblStatusSub.Text -like '*it no longer is*')
$last = @(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $X })[-1]
XCheck '  an Issued row noted handed back' ($last.Action -eq 'Issued' -and "$($last.Notes)" -like '*handed back*') "$($last.Action)"

# ---- C: still has the new device: asked first
$Y = $one[2]; $C = [string]$script:IssuedByAsset[$Y].StudentId; $M = $free[1]
$script:BulkSwap = $true; $script:SwapAnswerOverride = $true
Invoke-Scan $C; Invoke-Scan $M
$script:SwapAnswerOverride = $null; $script:BulkSwap = $false
Clear-PendingStudent
XCheck 'C swapped: old Not collected, new with them' ((Test-NotCollected $Y) -and $script:IssuedByAsset[$M].StudentId -eq $C) (Get-Main)
$script:SwapAnswers.Enqueue($false)
Invoke-Scan $C; Invoke-Scan $Y
XCheck 'No to checking the new one in: nothing changes' ((Get-Main) -eq 'NOT HANDED BACK' -and (Test-NotCollected $Y) -and $script:IssuedByAsset[$M].StudentId -eq $C -and $script:SwapAnswers.Count -eq 0) (Get-Main)
$script:SwapAnswers.Enqueue($true)
Invoke-Scan $C; Invoke-Scan $Y
XCheck 'Yes: the new one is checked in, the old one is back' ($script:IssuedByAsset[$Y].StudentId -eq $C -and -not $script:IssuedByAsset.ContainsKey($M) -and -not (Test-NotCollected $Y)) (Get-Main)

# ---- no student first: the hint
Clear-PendingStudent
$script:BulkSwap = $true; $script:SwapAnswerOverride = $true
$Z = $free[2]
Invoke-Scan $C; Invoke-Scan $Z
$script:SwapAnswerOverride = $null; $script:BulkSwap = $false
Clear-PendingStudent
Invoke-Scan $Y
XCheck 'a Not collected device scanned first: says to scan its student' ((Get-Main) -eq 'SCAN THE STUDENT FIRST' -and $lblStatusSub.Text -like '*scan their card, then this device*') (Get-Main)
Clear-PendingStudent

Write-Host "HandBackScan: $script:XPass passed, $script:XFail failed"
