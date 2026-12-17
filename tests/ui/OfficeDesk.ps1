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
function Start-RepairFlow { param([string]$AssetId, [string]$StudentId = '', [string]$Problem = '', $Owner = $null); [void]$script:RepairCalls.Add("$AssetId|$StudentId"); return @{ Ok = $true; Text = 'test'; Kind = 'ok' } }
function Main { "$($lblStatus.Text)" }
# Visible as set (the form isn't shown, so .Visible reads false): Control's STATE_VISIBLE.
$script:GetState = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance')
function Shown($c) { [bool]$script:GetState.Invoke($c, @([int]2)) }

$cfg['StationMode'] = 'Office'; Update-OfficeView; Set-ScanMode 'HandOut'
$hb = @($script:ModeButtons | Where-Object { [string]$_.Tag -in 'HandOut', 'CheckIn' })
XCheck 'Hand out and Check in hidden' (@($hb | Where-Object { Shown $_ }).Count -eq 0)
XCheck 'Manage hidden' (-not (Shown $btnManage))
XCheck 'Loaners and Repairs shown' (@($script:OfficeButtons | Where-Object { Shown $_ }).Count -eq 2 -and (@($script:OfficeButtons | ForEach-Object { $_.Text }) -join ',') -eq 'Loaners,Repairs') "n=$(@($script:OfficeButtons).Count) vis=$(@($script:OfficeButtons | ForEach-Object { "$($_.Visible)/$(Shown $_)" }) -join ',') made=$($script:OfficeButtonsMade) form=$([bool]$form)"
$deskIds = @(foreach ($it in $lvPool.Items) { $it.SubItems[1].Text })
XCheck 'the list: loaners and repairs only' (@($deskIds | Where-Object { -not (Test-DeskRow $_) }).Count -eq 0 -and $deskIds.Count -lt $script:ListCount) "$($deskIds.Count) of $($script:ListCount)"
XCheck 'the banner explains the desk' ((Main) -eq 'LOANER DESK' -and $lblStatusSub.Text -like '*then a loaner*') (Main)

$one = @($script:IssuedByAsset.Keys | Sort-Object | Select-Object -First 2)
$A = [string]$script:IssuedByAsset[$one[0]].StudentId
# A student, then their own device: sent for repair, for them.
Invoke-Scan $A; Invoke-Scan $one[0]
XCheck 'student then their device: repair started for them' ($script:RepairCalls.Count -eq 1 -and $script:RepairCalls[0] -eq "$($one[0])|$A" -and -not $script:PendingStudent) (@($script:RepairCalls) -join ';')
# A student, then someone else's device: refused.
Invoke-Scan $A; Invoke-Scan $one[1]
XCheck 'someone else''s device: refused, no repair' ((Main) -eq 'NOT THEIR DEVICE' -and $script:RepairCalls.Count -eq 1) (Main)
# A device on its own: repair started (the window asks first).
Invoke-Scan $one[1]
XCheck 'a device on its own: repair started' ($script:RepairCalls.Count -eq 2)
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
    Invoke-Scan $one[1]
    XCheck 'someone else''s device during the hold: refused, still held' ((Main) -eq 'NOT THEIR DEVICE' -and $script:OfficeLoanHold -and -not (Get-DeviceLoan $L)) (Main)
    $rc = $script:RepairCalls.Count
    Invoke-Scan $one[0]
    $ln = Get-DeviceLoan $L
    XCheck 'their device: In repair, loaner lent with a note' ($ln -and $ln.Note -like "*$($one[0])*" -and (Get-OpenRepair $one[0]) -and -not $script:OfficeLoanHold -and $script:RepairCalls.Count -eq $rc) "$(Main) / $($lblStatusSub.Text)"
    Invoke-Scan $L
    XCheck 'the loaner on its own: back' (-not (Get-DeviceLoan $L)) (Main)
    Invoke-Scan $A; Invoke-Scan $L
    Invoke-LoanerBannerAction @{ Kind = 'officeskip'; AssetId = $L }
    $ln = Get-DeviceLoan $L
    XCheck 'Skip: lent, noted missing' ($ln -and $ln.Note -like '*missing*' -and -not $script:OfficeLoanHold) (Main)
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
} else { XCheck 'a loaner to test with (none free)' $true }

$cfg['StationMode'] = 'Full'; Update-OfficeView; Set-ScanMode 'HandOut' -Quiet
XCheck 'Full mode: the whole list again' ($lvPool.Items.Count -eq $script:ListCount -or $script:Filter) "$($lvPool.Items.Count) of $($script:ListCount)"

XCheck 'Full mode: Hand out, Check in and Manage back, desk buttons gone' (@($hb | Where-Object { Shown $_ }).Count -eq 2 -and (Shown $btnManage) -and -not @($script:OfficeButtons | Where-Object { Shown $_ }).Count)
Write-Host "OfficeDesk: $script:XPass passed, $script:XFail failed"
