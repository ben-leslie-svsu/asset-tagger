# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Why a device came back: asked in a swap (required; Cancel swaps nothing)
# and after a verified check-in (can be skipped, can be turned off), never in
# bulk; saved in return-reasons.csv; shown in the Student tab's Reason column
# and on the history page; set or fixed later with Set reason... Sandbox data
# and a made-up student only; no names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Why a device came back ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 5)
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$made = if ($base -match '^\d+$') { '8' * $base.Length } else { "$($base)ZZ8" }
$script:Roster[$made] = 'Tess Marblo'
$sid = $made
XCheck 'five free devices and a made-up student' ($free.Count -eq 5 -and -not @(Get-StudentDevices $sid).Count)
$a1, $a2, $a3, $a4, $a5 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
if (Test-Path -LiteralPath $script:ReturnReasonsPath) { Remove-Item -LiteralPath $script:ReturnReasonsPath }
$script:ReturnReasonCache = $null
$script:ReasonAnswers = New-Object System.Collections.Queue
function Get-Reasons { @(if (Test-Path -LiteralPath $script:ReturnReasonsPath) { Import-Csv -LiteralPath $script:ReturnReasonsPath }) }

XCheck 'settings: asked on check-in by default, with reasons to pick from' ($cfg.AskCheckInReason -eq $true -and @($cfg.CheckInReasons).Count -ge 5)
XCheck 'return-reasons.csv sits with the other data and is backed up' ((Split-Path -Parent $script:ReturnReasonsPath) -eq (Split-Path -Parent $script:IssuePath) -and @(Get-BackupFiles) -contains $script:ReturnReasonsPath)

# ---- the question's window: Skip, not Cancel, on a check-in
$null = Read-Reason -Owner $form -Title 't' -Message 'm' -Button 'Save reason' -CancelText 'Skip' -Test { param($d) $script:RrBtns = @($d.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] } | ForEach-Object { $_.Text }) }
XCheck 'check-in question: Save reason and Skip buttons' (($script:RrBtns -join ',') -eq 'Save reason,Skip') ($script:RrBtns -join ',')

# ---- a verified check-in asks; the answer is saved and shown in the status
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a1]
XCheck 'handed out' ((Get-StudentDevices $sid) -eq $a1)
Set-ScanMode 'CheckIn' -Quiet
$script:ReasonAnswers.Enqueue('Damaged (screen, keyboard, case)')
Invoke-Scan $sn[$a1]; Invoke-Scan $sid
$rows = @(Get-Reasons)
XCheck 'check-in: the reason is saved for that check-in' ($rows.Count -eq 1 -and $rows[0].AssetID -eq $a1 -and $rows[0].StudentID -eq $sid -and $rows[0].Reason -eq 'Damaged (screen, keyboard, case)' -and $rows[0].EntryUtc -match '^\d{4}-\d\d-\d\dT') "rows $($rows.Count); asset $($rows[0].AssetID -eq $a1); student $($rows[0].StudentID -eq $sid); reason $($rows[0].Reason -eq 'Damaged (screen, keyboard, case)'); at $($rows[0].EntryUtc -match '^\d{4}-\d\d-\d\dT')"
XCheck '  keyed by the check-in row in issues.csv' (@(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $a1 -and $_.Action -eq 'Returned' -and $_.TimestampUtc -eq $rows[0].EntryUtc }).Count -eq 1)
XCheck '  and said in the status' ($lblStatusSub.Text -like '*Reason: Damaged (screen, keyboard, case).*') $lblStatusSub.Text

# ---- skipped: nothing saved
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a2]
Set-ScanMode 'CheckIn' -Quiet
$script:ReasonAnswers.Enqueue($null)
Invoke-Scan $sn[$a2]; Invoke-Scan $sid
XCheck 'skipped: checked in, no reason saved' (-not $script:IssuedByAsset.ContainsKey($a2) -and @(Get-Reasons).Count -eq 1 -and $lblStatusSub.Text -notlike '*Reason:*')

# ---- turned off: not asked (a queued answer stays queued)
$cfg['AskCheckInReason'] = $false
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a3]
Set-ScanMode 'CheckIn' -Quiet
$script:ReasonAnswers.Enqueue('should not be used')
Invoke-Scan $sn[$a3]; Invoke-Scan $sid
XCheck 'AskCheckInReason off: not asked' ($script:ReasonAnswers.Count -eq 1 -and @(Get-Reasons).Count -eq 1 -and -not $script:IssuedByAsset.ContainsKey($a3))
$script:ReasonAnswers.Clear()
$cfg['AskCheckInReason'] = $true

# ---- a swap: required; Cancel swaps nothing
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a4]
XCheck 'the student has a device to swap' ((Get-StudentDevices $sid) -eq $a4)
$h0 = (Get-FileHash -LiteralPath $script:IssuePath).Hash
$script:SwapAnswers = New-Object System.Collections.Queue; $script:SwapAnswers.Enqueue($true)
$script:ReasonAnswers.Enqueue($null)
Invoke-Scan $sid; Invoke-Scan $sn[$a5]
XCheck 'swap, reason cancelled: nothing swapped' ((Get-StudentDevices $sid) -eq $a4 -and (Get-FileHash -LiteralPath $script:IssuePath).Hash -eq $h0 -and $lblStatus.Text -eq 'NOT HANDED OUT')
Clear-PendingStudent
$script:SwapAnswers.Enqueue($true)
$script:ReasonAnswers.Enqueue('Battery or charging problem')
Invoke-Scan $sid; Invoke-Scan $sn[$a5]
$r = @(Get-Reasons | Where-Object { $_.AssetID -eq $a4 })
XCheck 'swap with a reason: swapped, the old device''s reason saved' ((Get-StudentDevices $sid) -eq $a5 -and $r.Count -eq 1 -and $r[0].Reason -eq 'Battery or charging problem')

# ---- what the history says
$hist = @(Get-StudentDeviceHistory $sid)
$by = @{}; foreach ($e in $hist) { $by[$e.AssetId] = $e }
XCheck 'history: the saved reasons' ($by[$a1].Reason -eq 'Damaged (screen, keyboard, case)' -and $by[$a4].Reason -eq 'Battery or charging problem')
XCheck '  none for a skipped one or the device they have now' ($by[$a2].Reason -eq '' -and $by[$a5].Reason -eq '' -and $by[$a5].Now)
XCheck 'from the note when none was saved: swaps, bulk swaps, exceptions, hand-overs; a bulk return says nothing' (
    (Get-ReturnReasonText 'X1' 'T' 'returned: swapped for Q123') -eq 'Swapped for Q123' -and
    (Get-ReturnReasonText 'X1' 'T' 'returned on the record: replaced by Q124 in a bulk hand-out (old device not collected yet)') -eq 'Swapped for Q124 (bulk)' -and
    (Get-ReturnReasonText 'X1' 'T' 'EXCEPTION: returned by someone; checked out to someone; reason: Found in the library; B7') -eq 'Found in the library' -and
    (Get-ReturnReasonText 'X1' 'T' 'handed to someone (1)') -eq 'Handed to another student' -and
    (Get-ReturnReasonText 'X1' 'T' 'bulk return: student not scanned') -eq '')

# ---- the Student tab
try {
    $u = New-ManageWindow
    $null = $u.StuDevices.Handle
    & $u.DoStuShow $sid
    $cols = @($u.StuDevices.Columns | ForEach-Object { $_.Text })
    XCheck 'Student tab: a Reason column, last' ($cols[-1] -eq 'Reason' -and $cols.Count -eq 7) ($cols -join ',')
    $row = @($u.StuDevices.Items | Where-Object { $_.Text -eq $a4 })[0]
    XCheck '  showing why the swapped device came back' ($row -and $row.SubItems[6].Text -eq 'Battery or charging problem')
    XCheck '  a Set reason... button by the others' ($u.StuReason.Text -eq 'Set reason...' -and $u.StuReason.Top -eq $u.StuHistory.Top -and $u.StuReason.Left -gt $u.StuHistory.Right -and $u.StuSay.Left -gt $u.StuReason.Right)

    # Set reason...: nothing picked; the device they have now; then a skipped one.
    $null = & $u.DoStuReason
    XCheck 'Set reason with nothing picked: says to pick one' ($u.StuSay.Text -like 'Pick a device*')
    $now = @($u.StuDevices.Items | Where-Object { $_.Text -eq $a5 })[0]
    $now.Selected = $true
    $null = & $u.DoStuReason
    XCheck '  the device they have now: nothing to give' ($u.StuSay.Text -like "*hasn't been checked in*") $u.StuSay.Text
    $now.Selected = $false
    $sk = @($u.StuDevices.Items | Where-Object { $_.Text -eq $a2 })[0]
    $sk.Selected = $true
    $script:ReasonAnswers.Enqueue($null)
    $n0 = @(Get-Reasons).Count
    $null = & $u.DoStuReason
    XCheck '  cancelled: nothing changed' (@(Get-Reasons).Count -eq $n0 -and $sk.SubItems[6].Text -eq '')
    $script:ReasonAnswers.Enqueue('Leaving the school or district')
    $got = & $u.DoStuReason
    XCheck '  saved: shown in the row and the file' ($got -eq 'Leaving the school or district' -and $sk.SubItems[6].Text -eq $got -and @(Get-Reasons | Where-Object { $_.AssetID -eq $a2 -and $_.Reason -eq $got }).Count -eq 1)
    # Fixing one: the last line wins.
    $sk.Selected = $false
    $d1 = @($u.StuDevices.Items | Where-Object { $_.Text -eq $a1 })[0]; $d1.Selected = $true
    $script:ReasonAnswers.Enqueue('Not working (won''t turn on, software)')
    $null = & $u.DoStuReason
    $script:ReturnReasonCache = $null
    XCheck '  changed later: the newest reason wins' ((@(Get-StudentDeviceHistory $sid) | Where-Object { $_.AssetId -eq $a1 }).Reason -eq 'Not working (won''t turn on, software)' -and @(Get-Reasons | Where-Object { $_.AssetID -eq $a1 }).Count -eq 2)

    # ---- the history page
    $out = Export-StudentHistory $sid
    $html = Get-Content -LiteralPath $out.Path -Raw
    XCheck 'history page: a Reason column with the reasons' ($html -like '*<th>Reason</th>*' -and $html -like '*Battery or charging problem*' -and $html -like '*Leaving the school or district*')
    Remove-Item -LiteralPath $out.Path
    $u.Form.Dispose()
} catch { XCheck "Student tab: $($_.Exception.Message)" $false }
finally { $script:SwapAnswers = $null; $script:ReasonAnswers = $null; Set-ScanMode 'Tag' -Quiet }

Write-Host "$script:XPass passed, $script:XFail failed"
