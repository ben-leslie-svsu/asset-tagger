# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Office mode's loaner desk (47-SheetSync.ps1): Hand out, Check in and Manage
# give way to Loaner desk / Repairs / Loaners; one scan box lends, takes back
# and sends for repair. Sandbox copy of the records; no names printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== OfficeDesk ==="
$live = Join-Path $script:AppRoot 'data-full'
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv') { if (Test-Path -LiteralPath "$live\$n") { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force } }
if (Test-Path -LiteralPath $script:ConditionPath) { Remove-Item -LiteralPath $script:ConditionPath }
Initialize-Data; Initialize-Students; Build-PoolView
$script:RepairCalls = New-Object System.Collections.ArrayList
# The desk marks In repair with one scan (no repair window): Start-Repair is
# recorded and then run; the window (Start-RepairFlow) must never open.
$script:DialogCalls = 0
function Start-RepairFlow { $script:DialogCalls++; return @{ Ok = $false; Text = 'test'; Kind = 'info' } }
$script:RealStartRepair = ${function:Start-Repair}
function Start-Repair { param([string]$AssetId, [string]$Problem, [string]$Ticket = '', [string]$StudentId = '', [switch]$Warranty); [void]$script:RepairCalls.Add("$AssetId|$StudentId"); & $script:RealStartRepair -AssetId $AssetId -Problem $Problem -Ticket $Ticket -StudentId $StudentId }
function Main { "$($lblStatus.Text)" }
# Visible as set (the form isn't shown, so .Visible reads false): Control's STATE_VISIBLE.
$script:GetState = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance')
function Shown($c) { [bool]$script:GetState.Invoke($c, @([int]2)) }

$gt = @(Get-DeviceTypes | Where-Object { -not (Test-GoogleType $_) } | Select-Object -First 1)
if ($gt.Count) { Set-WorkType $gt[0] -Quiet }
$cfg['StationMode'] = 'Office'; Update-OfficeView; Set-ScanMode 'HandOut'
XCheck 'Office: Chromebooks only' (Test-GoogleType $script:WorkType) $script:WorkType
$hb = @($script:ModeButtons | Where-Object { [string]$_.Tag -in 'HandOut', 'CheckIn' })
XCheck 'Hand out and Check in hidden' (@($hb | Where-Object { Shown $_ }).Count -eq 0)
XCheck 'Manage hidden' (-not (Shown $btnManage))
XCheck 'Loaners, Repairs and Missing shown' (@($script:OfficeButtons | Where-Object { Shown $_ }).Count -eq 3 -and (@($script:OfficeButtons | ForEach-Object { $_.Text }) -join ',') -eq 'Loaners,Repairs,Missing') "n=$(@($script:OfficeButtons).Count) vis=$(@($script:OfficeButtons | ForEach-Object { "$($_.Visible)/$(Shown $_)" }) -join ',') made=$($script:OfficeButtonsMade) form=$([bool]$form)"
$deskIds = @(foreach ($it in $lvPool.Items) { $it.SubItems[1].Text })
XCheck 'the list: loaners only' (@($deskIds | Where-Object { -not (Test-DeskRow $_) }).Count -eq 0 -and $deskIds.Count -lt $script:ListCount) "$($deskIds.Count) of $($script:ListCount)"
$rep = @($script:ConditionByAsset.Keys | Where-Object { "$($script:ConditionByAsset[$_].Status)" -eq 'InRepair' -and -not $script:LoanerPool.ContainsKey($_) })
XCheck '  no device in repair on it (those are on Repairs)' (-not @($deskIds | Where-Object { $_ -in $rep }).Count) "$(@($deskIds | Where-Object { $_ -in $rep }) -join ',')"
XCheck 'the banner explains the desk' ((Main) -eq 'LOANER DESK' -and $lblStatusSub.Text -like '*then a loaner*') (Main)

$one = @($script:IssuedByAsset.Keys | Sort-Object | Select-Object -First 2)
$A = [string]$script:IssuedByAsset[$one[0]].StudentId
# The Missing button: devices marked missing (misplaced), not loaners.
$mx = [string]@($script:IssuedByAsset.Keys | Sort-Object | Select-Object -Last 1)[0]
$null = Set-DeviceMissing -AssetId $mx -Note 'test'
Show-OfficeMissing
$ids = @($lvPool.Items | ForEach-Object { $_.SubItems[1].Text })
$mr = @($lvPool.Items | Where-Object { $_.SubItems[1].Text -eq $mx })[0]
XCheck 'Missing: lists the devices marked missing, nothing else' ($ids.Count -eq $script:MissingByAsset.Count -and $mr -and $mr.SubItems[3].Text -eq 'Missing' -and $mr.SubItems[5].Text -like '*missing since*' -and (Main) -eq 'MISSING DEVICES') "$($ids.Count)/$($script:MissingByAsset.Count) $($mr.SubItems[3].Text) | $($mr.SubItems[5].Text) | $(Main)"
$null = Clear-DeviceMissing -AssetId $mx
Show-OfficeLoaners
XCheck '  Loaners: back to the loaners' ($script:DeskView -eq 'loaners' -and -not @($lvPool.Items | Where-Object { -not (Test-DeskRow $_.SubItems[1].Text) }).Count -and (Main) -eq 'LOANERS')
# A student, then their own device: sent for repair, for them.
Invoke-Scan $A; Invoke-Scan $one[0]
XCheck 'student then their device: repair started for them' ($script:RepairCalls.Count -eq 1 -and $script:RepairCalls[0] -eq "$($one[0])|$A" -and -not $script:PendingStudent) (@($script:RepairCalls) -join ';')
# A student, then someone else's device: refused.
Invoke-Scan $A; Invoke-Scan $one[1]
XCheck 'someone else''s device: refused, no repair' ((Main) -eq 'NOT THEIR DEVICE' -and $script:RepairCalls.Count -eq 1) (Main)
# A device on its own: repair started (the window asks first).
Invoke-Scan $one[1]
XCheck 'a device on its own: In repair, one scan, no repair window' ($script:RepairCalls.Count -eq 2 -and (Get-OpenRepair $one[1]) -and $script:DialogCalls -eq 0 -and (Main) -eq "IN REPAIR $($one[1])") (Main)
$hidden = @(Get-OfficeExtras | Where-Object { Shown $_ })
XCheck 'tech-only controls and label printing hidden' (@(Get-OfficeExtras).Count -ge 15 -and $hidden.Count -eq 0) (@($hidden | ForEach-Object { $_.Name + ':' + $_.Text }) -join ', ')
$rows0 = @(Get-Content -LiteralPath $script:IssuePath).Count
XCheck 'no hand-out or check-in written' (@(Get-Content -LiteralPath $script:IssuePath).Count -eq $rows0)

# A loaner: lent after a student, back when scanned on its own.
$free = @($script:AssignedById.Keys | Where-Object { -not $script:IssuedByAsset.ContainsKey($_) -and -not (Get-DeviceCondition $_) } | Sort-Object | Select-Object -First 1)
if ($free.Count) {
    $L = [string]$free[0]
    $threw = $false; try { $null = Add-LoanerToPool -AssetId $L } catch { $threw = $_.Exception.Message -like "*Only IT*" }
    XCheck 'Office: making a loaner is refused (IT''s station does it)' $threw
    $cfg['StationMode'] = 'Full'; $null = Add-LoanerToPool -AssetId $L; $cfg['StationMode'] = 'Office'
    # Student, loaner: held until their broken device is scanned (In repair) or Skip.
    Invoke-Scan $A; Invoke-Scan $L
    XCheck 'student then loaner: held, asks for their device' (-not (Get-DeviceLoan $L) -and $script:OfficeLoanHold -and $script:OfficeLoanHold.Loaner -eq $L -and (@($script:BannerButtons | Where-Object { $_.Text -eq 'Skip (no device)' }).Count -eq 1)) (Main)
    $theirs = @($script:IssuedByAsset.Keys | Where-Object { $script:IssuedByAsset[$_].StudentId -ne $A } | Sort-Object | Select-Object -First 1)
    Invoke-Scan $theirs[0]
    XCheck 'someone else''s device during the hold: refused, still held' ((Main) -eq 'NOT THEIR DEVICE' -and $script:OfficeLoanHold -and -not (Get-DeviceLoan $L)) (Main)
    $rc = $script:RepairCalls.Count
    Invoke-Scan $one[0]
    $ln = Get-DeviceLoan $L
    XCheck 'their device: In repair, loaner lent with a note, no due date' ($ln -and -not "$($ln.DueUtc)" -and $ln.Note -like "*$($one[0])*" -and (Get-OpenRepair $one[0]) -and -not $script:OfficeLoanHold -and $script:RepairCalls.Count -eq $rc) "$(Main) / $($lblStatusSub.Text)"
    # IT: repaired, kept for the student. The office hands it back: the loaner is due now.
    $rep = Get-OpenRepair $one[0]
    $null = Complete-Repair -RepairId $rep.Id -Outcome 'Repaired' -Then 'Hold'
    Invoke-Scan $one[0]
    $ln = Get-DeviceLoan $L
    XCheck 'repaired device scanned: back with the student, loaner due now' ($script:IssuedByAsset.ContainsKey($one[0]) -and $script:IssuedByAsset[$one[0]].StudentId -eq $A -and -not (Get-OpenRepair $one[0]) -and $ln -and (Test-LoanOverdue $ln ((Get-Date).AddMinutes(1))) -and (Main) -eq "COLLECT LOANER $L") "$(Main) / $($lblStatusSub.Text)"
    Initialize-Loaners
    XCheck '  the due time is kept after a reload' ([bool]"$((Get-DeviceLoan $L).DueUtc)")
    $wasOp = $script:OperatorName
    $script:OverdueShown = $null; Start-Sleep -Milliseconds 1100; Show-OverdueAlert
    XCheck 'overdue alert: the user who handed it back is told' ((Main) -eq '1 OVERDUE LOANER' -and $lblStatusSub.Text -like "*$L*") "$(Main) / $($lblStatusSub.Text)"
    $script:OperatorName = 'someone-else@example.test'; $script:OverdueShown = $null; Set-Status 'X' 'y' 'info'; Show-OverdueAlert
    XCheck '  another office user is not told' ((Main) -eq 'X')
    $cfg['StationMode'] = 'Full'; $script:OverdueShown = $null; Show-OverdueAlert
    XCheck '  IT''s station is told about every overdue loaner' ((Main) -eq '1 OVERDUE LOANER')
    $cfg['StationMode'] = 'Office'; $script:OperatorName = $wasOp
    $script:OverdueShown = 'x'; Set-Status 'X' 'y' 'info'; Show-OverdueAlert; Show-OverdueAlert
    $k = $script:OverdueShown; Set-Status 'X' 'y' 'info'; Show-OverdueAlert
    XCheck '  once a day, not on every tick' ((Main) -eq 'X' -and $script:OverdueShown -eq $k)
    Invoke-Scan $L
    XCheck 'the loaner on its own: back' (-not (Get-DeviceLoan $L)) (Main)
    Invoke-Scan $A; Invoke-Scan $L
    Invoke-LoanerBannerAction @{ Kind = 'officeskip'; AssetId = $L }
    $ln = Get-DeviceLoan $L
    $dd = ConvertFrom-LoanerUtc $ln.DueUtc
    XCheck 'Skip: lent, noted missing, due in 3 days' ($ln -and $ln.Note -like '*missing*' -and -not $script:OfficeLoanHold -and $dd -and [Math]::Abs(($dd - (Get-Date).AddDays(3)).TotalMinutes) -lt 5) "$(Main) $($ln.DueUtc)"
    Invoke-Scan $L
    Invoke-Scan $A; Invoke-Scan $L; Clear-PendingStudent
    XCheck 'Esc cancels the hold' (-not $script:OfficeLoanHold -and -not (Get-DeviceLoan $L))
    # The Loaners window asks the same way.
    $null = Show-LoanerWindow -Test {
        param($u)
        XCheck 'window: Pool controls hidden in Office' (-not (Shown $u.Pool) -and -not (Shown $u.Add) -and -not (Shown $u.Remove))
        & $u.DoScan $u $A; & $u.DoScan $u $L
        XCheck 'window: student then loaner held, Skip shown' ($script:OfficeLoanHold -and -not (Get-DeviceLoan $L) -and (Shown $u.Skip)) $u.Say.Text
        & $u.DoSkip $u
        $ln = Get-DeviceLoan $L
        XCheck 'window: Skip lends, noted missing' ($ln -and $ln.Note -like '*missing*' -and -not (Shown $u.Skip)) $u.Say.Text
        & $u.DoScan $u $L
        XCheck 'window: the loaner scanned again: back' (-not (Get-DeviceLoan $L)) $u.Say.Text
        & $u.DoScan $u $A; & $u.DoScan $u $L
        $own2 = @($script:IssuedByAsset.Keys | Where-Object { $script:IssuedByAsset[$_].StudentId -eq $A -and -not (Get-OpenRepair $_) } | Select-Object -First 1)
        if ($own2.Count) {
            & $u.DoScan $u $own2[0]
            $ln = Get-DeviceLoan $L
            XCheck 'window: their device scanned: In repair, lent' ($ln -and $ln.Note -like "*$($own2[0])*" -and (Get-OpenRepair $own2[0])) $u.Say.Text
        } else { Complete-OfficeLoan -NoDevice; XCheck 'window: a device of theirs to test with (none left)' $true }
        & $u.DoScan $u $L
    }
    # Loaner first, then the student (all from the main window).
    if (Get-DeviceLoan $L) { $null = Invoke-LoanReturn -AssetId $L }
    Clear-PendingStudent
    Invoke-Scan $L
    XCheck 'loaner then student: the loaner waits for the student' ($script:OfficeLoanerFirst -and $script:OfficeLoanerFirst.AssetId -eq $L -and -not (Get-DeviceLoan $L)) (Main)
    Invoke-Scan $A
    XCheck '  the student is scanned: held, asks for their device' (-not $script:OfficeLoanerFirst -and $script:OfficeLoanHold -and $script:OfficeLoanHold.Loaner -eq $L) (Main)
    Invoke-LoanerBannerAction @{ Kind = 'officeskip'; AssetId = $L }
    XCheck '  Skip lends it' ([bool](Get-DeviceLoan $L)) (Main)
    $script:RowCache = @{}; Build-PoolView
    $row = @($lvPool.Items | Where-Object { $_.SubItems[1].Text -eq $L })[0]
    XCheck '  the main list says who has it and when it is due' ($row -and $row.SubItems[3].Text -eq 'On loan' -and $row.SubItems[5].Text -like "On loan: *($A)*") "$($row.SubItems[3].Text) | $($row.SubItems[5].Text)"
    XCheck '  no Google change queued, no Google updated column (Office mode)' (-not @(Get-GooglePending | Where-Object { "$($_.AssetID)" -eq $L }).Count -and (Get-ListColumnBase $lvPool 4) -eq 0)
    XCheck '  Invoke-GoogleAfterScan sends and queues nothing in Office mode' (-not (Invoke-GoogleAfterScan -CheckedIn @($L)).Text)
    Invoke-Scan $L
    Invoke-Scan $L; Clear-PendingStudent
    XCheck '  Esc cancels a loaner scanned first' (-not $script:OfficeLoanerFirst -and -not (Get-DeviceLoan $L))
    # A spare (not a loaner) lent once from the main window, with a reason.
    $gc = ${function:Get-GoogleCopyBySerial}
    ${function:Get-GoogleCopyBySerial} = { param($s) $true }
    $sp = @($script:AssignedById.Keys | Where-Object { -not (Test-LoanerDevice $_) -and -not (Test-OneTimeLoaner $_) } | Sort-Object | Select-Object -First 1)
    if ($sp.Count) {
        $sp = [string]$sp[0]
        Invoke-Scan $A; Invoke-Scan $sp
        $act = @($script:BannerActions | Where-Object { $_.Kind -eq 'officeonce' })
        XCheck 'one-time: student then a spare offers Lend once, nothing lent yet' ($act.Count -and -not (Get-DeviceLoan $sp) -and -not (Get-OpenRepair $sp)) (Main)
        $script:DialogAnswers.Enqueue('test lend once')
        Invoke-LoanerBannerAction @{ Kind = 'officeonce'; AssetId = $sp }
        XCheck '  Lend once holds it and asks for their device' ($script:OfficeLoanHold -and $script:OfficeLoanHold.OneTime -and $script:OfficeLoanHold.Loaner -eq $sp) (Main)
        Invoke-LoanerBannerAction @{ Kind = 'officeskip'; AssetId = $sp }
        $l = Get-DeviceLoan $sp
        XCheck '  Skip lends it, marked one-time, the pool unchanged' ($l -and (Test-OneTimeLoan $l) -and -not (Test-LoanerDevice $sp) -and @(Get-LoanerRows | Where-Object { $_.AssetId -eq $sp -and $_.OneTime }).Count) "$(Main) $($lblStatusSub.Text)"
        Invoke-Scan $sp
        XCheck '  scanned alone it comes back, not sent for repair' (-not (Get-DeviceLoan $sp) -and -not (Get-OpenRepair $sp) -and (Main) -like 'LOANER BACK*') (Main)
        $script:DialogAnswers.Clear()
    } else { XCheck 'one-time: a spare to test with (none)' $true }
    ${function:Get-GoogleCopyBySerial} = $gc
    Clear-PendingStudent
    # The Loaners button and the banner's Loaners...: the main list, no window.
    $script:LoanerWindowOpened = $false
    function Show-LoanerWindow { $script:LoanerWindowOpened = $true }
    $lb = @($script:OfficeButtons | Where-Object { $_.Text -eq 'Loaners' })[0]
    $lb.PerformClick()
    Invoke-LoanerBannerAction @{ Kind = 'loaners'; AssetId = $L }
    XCheck 'Loaners button and banner: no window, the main list and how to lend' (-not $script:LoanerWindowOpened -and (Main) -eq 'LOANERS' -and $script:ScanMode -eq 'HandOut') "$(Main) $script:LoanerWindowOpened"
} else { XCheck 'a loaner to test with (none free)' $true }

Enter-ManageMode -Tab 'Repairs'
$mu = $script:ManageHost
XCheck 'Office Manage: only Repairs, no admin buttons' ((@($mu.Tabs.TabPages | ForEach-Object { $_.Text }) -join ',') -eq 'Repairs' -and -not (Shown $mu.Recycle) -and -not (Shown $mu.TagNew)) (@($mu.Tabs.TabPages | ForEach-Object { $_.Text }) -join ',')
Exit-ManageMode
$cfg['StationMode'] = 'Full'; Update-OfficeView; Set-ScanMode 'HandOut' -Quiet
Enter-ManageMode
XCheck 'Full Manage: every tab and button back' (@($mu.Tabs.TabPages).Count -ge 5 -and (Shown $mu.Recycle)) "$(@($mu.Tabs.TabPages).Count)"
Exit-ManageMode
XCheck 'Full mode: label printer and counts back' ((Shown $cmbPrinter) -and (Shown $lblCount) -and (Shown $btnReprint))
XCheck 'Full mode: the whole list again' ($lvPool.Items.Count -eq $script:ListCount -or $script:Filter) "$($lvPool.Items.Count) of $($script:ListCount)"

XCheck 'Full mode: Hand out, Check in and Manage back, desk buttons gone' (@($hb | Where-Object { Shown $_ }).Count -eq 2 -and (Shown $btnManage) -and -not @($script:OfficeButtons | Where-Object { Shown $_ }).Count)
Write-Host "OfficeDesk: $script:XPass passed, $script:XFail failed"
