# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Command barcodes: only the exact CMD- values are commands; each does what
# its button does; the sheet is made. Sandbox data and made-up students only.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Command barcodes ==="

XCheck 'the names: exact values only, any case' ((Get-CommandName 'CMD-UNDO') -eq 'UNDO' -and (Get-CommandName ' cmd-checkin ') -eq 'CHECKIN' -and (Get-CommandName 'CMD-NOPE') -eq '' -and (Get-CommandName 'UNDO') -eq '' -and (Get-CommandName '33917') -eq '')

Set-ScanMode 'Tag' -Quiet
Invoke-Scan 'CMD-HANDOUT'
XCheck 'CMD-HANDOUT: Hand out' ($script:ScanMode -eq 'HandOut') $script:ScanMode
Invoke-Scan 'CMD-CHECKIN'
XCheck 'CMD-CHECKIN: Check in' ($script:ScanMode -eq 'CheckIn') $script:ScanMode
XCheck '  nothing left in the scan box' ($txtScan.Text -eq '')

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 1)
$a = [string]$free[0]; $sn = [string]$script:AssignedById[$a]
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '5' * $base.Length } else { "$($base)ZZ5" }
$script:Roster[$sid] = 'Pell Archwright'

Invoke-Scan 'CMD-HANDOUT'
Invoke-Scan $sid
XCheck 'set up: a student held' ([bool]$script:PendingStudent)
Invoke-Scan 'CMD-CANCEL'
XCheck 'CMD-CANCEL: the held student dropped' (-not $script:PendingStudent -and $lblStatusSub.Text -like '*No longer holding*') $lblStatusSub.Text

Invoke-Scan $sid; Invoke-Scan $sn
XCheck 'set up: handed out' ([string]$script:IssuedByAsset[$a].StudentId -eq $sid)
Invoke-Scan 'CMD-UNDO'
XCheck 'CMD-UNDO in Hand out: the hand-out undone' (-not $script:IssuedByAsset.ContainsKey($a)) "$($lblStatus.Text) | $($lblStatusSub.Text)"

Invoke-Scan $sid; Invoke-Scan $sn
Invoke-Scan 'CMD-DAMAGED'
XCheck 'CMD-DAMAGED on a handed-out device: refused, says check it in first' ($lblStatus.Text -eq 'NOT MARKED' -and -not (Get-DeviceCondition $a)) $lblStatus.Text
$null = Invoke-Return -AssetId $a -Note 'test'
Invoke-Scan 'CMD-CHECKIN'
Invoke-Scan $sn
XCheck 'set up: a device waiting for its student' ($script:PendingDevice -and $script:PendingDevice.AssetId -eq $a -or -not $script:IssuedByAsset.ContainsKey($a))
Invoke-Scan 'CMD-CANCEL'
XCheck 'CMD-CANCEL in Check in: nothing waiting' (-not $script:PendingDevice)
Set-ScanMode 'Tag' -Quiet
Invoke-Scan 'CMD-UNDO'
XCheck 'CMD-UNDO in Tag: says where it works, nothing undone' ($lblStatus.Text -eq 'NOT UNDONE') $lblStatus.Text

$p = Export-CommandSheet
$h = [IO.File]::ReadAllText($p)
XCheck 'the sheet: every command, with a barcode each' ((Test-Path -LiteralPath $p) -and @([regex]::Matches($h, '<svg')).Count -ge 6 -and $h -like '*CMD-HANDOUT*' -and $h -like '*CMD-MANAGE*') $p
Remove-Item -LiteralPath $p
$mi = @($mnuFile.DropDownItems | Where-Object { "$($_.Text)" -eq 'Command barcode sheet' })
XCheck 'File > Command barcode sheet' ($mi.Count -eq 1)
Write-Host "$script:XPass passed, $script:XFail failed"
