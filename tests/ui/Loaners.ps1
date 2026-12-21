# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Loaners (43-Loaners.ps1): the pool, lending by scanning, taking back,
# overdue, counts per school, the window, the Google plan (no user, the
# loaner OU) and the rules that keep a loaner from being handed out.
# Sandbox data, made-up students; DryRun is on.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XThrows([scriptblock]$Do, [string]$Like) { try { & $Do; return $false } catch { return ("$($_.Exception.Message)" -like $Like) } }
Write-Host "`n=== Loaners ==="

$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sidA = if ($base -match '^\d+$') { '6' * $base.Length } else { "$($base)ZZ6" }
$sidB = if ($base -match '^\d+$') { '7' * $base.Length } else { "$($base)ZZ7" }
$script:Roster[$sidA] = 'Tess Marblo'; $script:Roster[$sidB] = 'Pell Archwright'
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) -and -not (Test-LoanerDevice $_) } | Select-Object -First 4)
XCheck 'four free devices' ($free.Count -eq 4)
$l1, $l2, $own, $other = $free
function XRowStatus([string]$a) { foreach ($i in $lvPool.Items) { if ($i.SubItems[1].Text -eq $a) { return $i.SubItems[3].Text } }; return '' }

Write-Host "`n--- the pool"
$r = Add-LoanerToPool -AssetId $l1 -NoGoogle
XCheck 'Make a loaner: in the pool' ((Test-LoanerDevice $l1) -and $r.Main -eq "LOANER $l1") $r.Sub
XCheck '  not counted as a spare' (-not (Test-SpareDevice $l1))
XCheck '  written to loaner-pool.csv' (@(Import-Csv -LiteralPath $script:LoanerPoolPath | Where-Object { $_.AssetID -eq $l1 -and $_.Action -eq 'Added' }).Count -eq 1)
$null = Add-LoanerToPool -AssetId $l2 -NoGoogle
XCheck 'twice: refused' (XThrows { Add-LoanerToPool -AssetId $l1 -NoGoogle } '*already a loaner*')
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId $sidA -Device $own)
XCheck 'a handed-out device: refused' (XThrows { Add-LoanerToPool -AssetId $own -NoGoogle } '*Check it in first*')
XCheck 'a loaner is never handed out' (XThrows { Invoke-Issue -Plan @{ Action = 'issue'; Student = @{ Id = $sidB; Name = 'Pell Archwright' }; AssetId = $l2; Serial = $script:AssignedById[$l2] } } '*is a loaner*')
XCheck '  and stays free' (-not $script:IssuedByAsset.ContainsKey($l2))
$c = @(Get-DeviceStatusChoices $l1 | Where-Object { $_.Key -eq 'NotLoaner' })
$c2 = @(Get-DeviceStatusChoices $other | Where-Object { $_.Key -eq 'Loaner' })
XCheck 'Status...: Take out of the loaner pool / Make it a loaner' ($c.Count -eq 1 -and $c[0].Enabled -and $c2.Count -eq 1 -and $c2[0].Enabled)

Write-Host "`n--- lending by scanning"
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sidA
Invoke-Scan $l1
$loan = Get-DeviceLoan $l1
XCheck 'Hand out: student, then loaner = lent' ($loan -and $loan.StudentId -eq $sidA -and $lblStatus.Text -eq "LOANED $l1") "$($lblStatus.Text) $($lblStatusSub.Text)"
XCheck '  they keep their own device' ($script:IssuedByAsset.ContainsKey($own) -and $script:IssuedByAsset[$own].StudentId -eq $sidA -and $lblStatusSub.Text -like "*keep their own $own*") $lblStatusSub.Text
XCheck '  no hand-out row for the loaner' (-not $script:IssuedByAsset.ContainsKey($l1))
XCheck '  no due date (open-ended), never overdue' (-not "$($loan.DueUtc)" -and -not (Test-LoanOverdue $loan ((Get-Date).AddDays(30))) -and (Format-LoanDue $loan) -eq 'no due date') $loan.DueUtc
XCheck '  the list says On loan' ((XRowStatus $l1) -in 'On loan', '') (XRowStatus $l1)
# A fresh list (rows built again, the compiled filler on): a loaner is never 'Available'.
$script:RowCache = @{}; Build-PoolView
XCheck '  rebuilt list: On loan, not Available (the compiled filler leaves loaners alone)' ((XRowStatus $l1) -eq 'On loan') "$(XRowStatus $l1) native=$($script:NativeReady)"
Invoke-Scan $sidA
XCheck 'scanning the student again: says they have the loaner' ($lblStatusSub.Text -like "*They have loaner $l1*") $lblStatusSub.Text
Invoke-Scan $l2
XCheck 'one loaner per student' (-not (Get-DeviceLoan $l2) -and $lblStatus.Text -eq 'LOANER NOT CHANGED' -and $lblStatusSub.Text -like "*already has loaner $l1*") "$($lblStatus.Text) $($lblStatusSub.Text)"
Reset-Input
XCheck 'a lent loaner: no status change' (XThrows { Set-DeviceCondition -AssetId $l1 -Status 'Broken' -Note 'x' } '*on loan*')
XCheck '  and not taken out of the pool' (XThrows { Remove-LoanerFromPool -AssetId $l1 -NoGoogle } '*on loan*')
Set-ScanMode 'Tag' -Quiet
Invoke-Scan $l1
XCheck 'scanned in another mode: says who has it' ($lblStatus.Text -eq "LOANER $l1" -and $lblStatusSub.Text -like "*on loan to Tess Marblo*") "$($lblStatus.Text) $($lblStatusSub.Text)"

Write-Host "`n--- overdue"
$script:LoanByAsset[$l1].DueUtc = [DateTime]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
$rows = @(Get-LoanerRows)
XCheck 'overdue: first in the list' ($rows[0].AssetId -eq $l1 -and $rows[0].State -eq 'Overdue' -and $rows[0].Due -like 'OVERDUE since *') "$($rows[0].AssetId) $($rows[0].State) $($rows[0].Due)"
$cnt = Get-LoanerCounts $rows
XCheck 'counts: 1 out, 1 overdue, 1 in' ($cnt['All schools'].Out -eq 1 -and $cnt['All schools'].Overdue -eq 1 -and $cnt['All schools'].In -ge 1) (Format-LoanerCounts $cnt['All schools'])
Invoke-Scan $l1
XCheck '  a scan says OVERDUE, red' ($lblStatus.Text -eq "OVERDUE LOANER $l1") $lblStatus.Text
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $l1
XCheck 'Check in: the loaner is back, amber because late' (-not (Get-DeviceLoan $l1) -and $lblStatus.Text -eq "LOANER BACK $l1" -and $lblStatusSub.Text -like '*overdue since*') "$($lblStatus.Text) $($lblStatusSub.Text)"
XCheck '  loans.csv: Out and Back (late)' (@(Import-Csv -LiteralPath $script:LoansPath | Where-Object { $_.AssetID -eq $l1 -and $_.Event -eq 'Back' -and $_.Notes -eq 'late' }).Count -eq 1 -and @(Import-Csv -LiteralPath $script:LoansPath | Where-Object { $_.AssetID -eq $l1 -and $_.Event -eq 'Out' }).Count -eq 1)
XCheck '  their own device is untouched' ($script:IssuedByAsset.ContainsKey($own))
Set-ScanMode 'Tag' -Quiet

Write-Host "`n--- due times"
$fri = [DateTime]::new(2026, 12, 18, 16, 0, 0)
$hm = Get-LoanerDueTime
XCheck 'after the due time on a Friday: Monday' ((Get-LoanerDefaultDue -Now $fri) -eq [DateTime]::new(2026, 12, 21, $hm[0], $hm[1], 0)) "$(Get-LoanerDefaultDue -Now $fri)"
XCheck 'in the morning: today' ((Get-LoanerDefaultDue -Now ([DateTime]::new(2026, 12, 16, 8, 0, 0))) -eq [DateTime]::new(2026, 12, 16, $hm[0], $hm[1], 0))
XCheck 'a due time already past: refused' (XThrows { Invoke-Lend -AssetId $l2 -StudentId $sidB -Due (Get-Date).AddMinutes(-5) } '*already passed*')

Write-Host "`n--- Google and Jamf"
$keepOu = $cfg['LoanerOu']; $cfg['LoanerOu'] = '/Devices/Loaners'
$dev = @{ AssetId = $l2; User = 'someone@example.test'; OU = '/Students/Fisher'; Location = ''; DeviceId = 'x' }
$plan = Get-GoogleUpdatePlan -AssetId $l2 -Device $dev
$u = @($plan | Where-Object { $_.Field -eq 'User' })[0]; $o = @($plan | Where-Object { $_.Field -eq 'OU' })[0]
XCheck 'Update Google: the user cleared' ($u.New -eq '' -and $u.Send -and $u.Note -like 'A loaner*') "$($u.New) $($u.Note)"
XCheck '  the loaner OU' ($o.New -eq '/Devices/Loaners' -and $o.Send) "$($o.New)"
$sync = Get-GoogleSyncRows -AssetId $l2 -Device $dev -Kind 'CheckIn'
XCheck '  sent with a check-in too' (@($sync | Where-Object { $_.Field -eq 'OU' -and $_.Send }).Count -eq 1)
$null = Invoke-Lend -AssetId $l2 -StudentId $sidB
$plan = Get-GoogleUpdatePlan -AssetId $l2 -Device $dev
XCheck '  still no user while lent' (@($plan | Where-Object { $_.Field -eq 'User' })[0].New -eq '')
$jp = Get-JamfUpdatePlan -AssetId $l2 -Device @{ AssetId = $l2; Building = ''; Room = ''; PoNumber = '' } -Kind 'CheckIn'
XCheck 'Update Jamf: no username for a lent loaner' (@($jp | Where-Object { $_.Field -eq 'Username' })[0].New -eq '')
$null = Invoke-LoanReturn -AssetId $l2
$cfg['LoanerOu'] = $keepOu

Write-Host "`n--- the window"
$w = Show-LoanerWindow -Test {
    param($u)
    XCheck 'counts at the top' ($u.Counts.Text -like 'All schools - * loaners: *') $u.Counts.Text
    XCheck 'names suggested as you type' ($u.Scan.AutoCompleteMode -eq 'Suggest' -and $u.Scan.AutoCompleteCustomSource.Count -gt 0)
    $u.Student = $null
    & $u.DoScan $u "$((Find-Student $sidB).Name) ($sidB)"
    XCheck 'a picked suggestion (name and ID) holds the student' ($u.Student -and $u.Student.Id -eq $sidB)
    & $u.DoScan $u $sidB
    & $u.DoScan $u $l2
    XCheck 'scan student, then loaner: lent' ((Get-DeviceLoan $l2).StudentId -eq $sidB -and $u.Say.Text -like "LOANED $l2*") $u.Say.Text
    $u.Overdue.Checked = $true
    XCheck 'Only overdue: none' ($u.List.Items.Count -eq 0)
    $u.Overdue.Checked = $false
    $null = $u.List.Handle
    foreach ($i in $u.List.Items) { if ($i.Text -eq $l2) { $i.Selected = $true } }
    & $u.DoBack $u
    XCheck 'Check in selected: back' (-not (Get-DeviceLoan $l2) -and $u.Say.Text -like "LOANER BACK $l2*") $u.Say.Text
    $u.Pool.Text = $other
    & $u.DoPool $u $true
    XCheck 'Make a loaner from the window' (Test-LoanerDevice $other) $u.Say.Text
    $u.Pool.Text = $other
    & $u.DoPool $u $false
    XCheck 'Take out of pool: a spare again' (-not (Test-LoanerDevice $other) -and (Test-SpareDevice $other)) $u.Say.Text
    & $u.DoScan $u $own
    XCheck 'a device that is not a loaner: says so' ($u.Say.Text -like "*$own is not a loaner*") $u.Say.Text
    & $u.DoExport $u
    XCheck 'Export: a CSV with the loaners' ((Test-Path -LiteralPath $u.LastExport) -and (Get-Content -LiteralPath $u.LastExport -Raw) -like "*$l1*")
    if ($u.LastExport) { Remove-Item -LiteralPath $u.LastExport -Force }
}

Write-Host "`n--- after a restart"
$null = Invoke-Lend -AssetId $l2 -StudentId $sidB
Initialize-Loaners
XCheck 'the pool and the open loan come back from the files' ((Test-LoanerDevice $l1) -and (Test-LoanerDevice $l2) -and -not (Test-LoanerDevice $other) -and (Get-DeviceLoan $l2).StudentId -eq $sidB -and -not (Get-DeviceLoan $l1))
$null = Invoke-LoanReturn -AssetId $l2
XCheck 'the catalog has Loaners, after Today''s check-ins' ((Get-ReportIndex 'Loaners') -eq (Get-ReportIndex 'LiveCheckIns') + 1)
XCheck 'Reports > Loaners... (Ctrl+Shift+L)' (@($mnuReports.DropDownItems | Where-Object { "$($_.Text)" -eq 'Loaners...' }).Count -eq 1)
# Reports > Show only loaners in the list (tech station).
$mi = @($mnuReports.DropDownItems | Where-Object { "$($_.Text)" -eq 'Show only loaners in the list' })[0]
$mi.PerformClick()
$ids = @($lvPool.Items | ForEach-Object { $_.SubItems[1].Text })
XCheck 'Show only loaners: the list is the loaners, ticked' ($mi.Checked -and $script:TechLoanerView -and $ids.Count -and $l1 -in $ids -and $other -notin $ids -and -not @($ids | Where-Object { -not (Test-DeskRow $_) }).Count) "n=$($ids.Count) chk=$($mi.Checked) l1in=$($l1 -in $ids) otherin=$($other -in $ids)"
$mi.PerformClick()
XCheck '  clicked again: every device' (-not $mi.Checked -and -not $script:TechLoanerView -and @($lvPool.Items | Where-Object { $_.SubItems[1].Text -eq $other }).Count)
# Station settings > Loaners: the loaner OU is picked from a drop-down.
$keepOu2 = $cfg['LoanerOu']; $cfg['LoanerOu'] = '/Devices/Loaners'
# The sandbox has no saved copy of Google's list: a known set of OUs.
$realOuChoices = ${function:Get-OuChoices}
function Get-OuChoices { return @('/Students/AMHS', '/Students/AMHS/Loaner Devices') }
$script:LouSeen = ''
$null = Show-StationSettings -Test { param($d)
    $c = $d.Controls.Find('cboLoanerOu', $true)[0]
    $script:LouSeen = "$($c.DropDownStyle)|$($c.Items[0])|$($c.SelectedItem)|$($c.Items.Count -gt 2)"
    $c.SelectedIndex = 0
    [System.Windows.Forms.DialogResult]::OK }
XCheck 'Loaner OU: a drop-down of OUs, the saved one picked, (none) first' ($script:LouSeen -eq 'DropDownList|(none: no loaner OU)|/Devices/Loaners|True') $script:LouSeen
XCheck '  (none) saves an empty loaner OU' ("$($cfg['LoanerOu'])" -eq '')
$script:PickOu = @(Get-OuChoices)[0]
$null = Show-StationSettings -Test { param($d) $c = $d.Controls.Find('cboLoanerOu', $true)[0]; $c.SelectedIndex = $c.Items.IndexOf($script:PickOu); [System.Windows.Forms.DialogResult]::OK }
XCheck '  an OU picked is saved' ("$($cfg['LoanerOu'])" -eq $script:PickOu) "$($cfg['LoanerOu'])"
$cfg['LoanerOu'] = $keepOu2
${function:Get-OuChoices} = $realOuChoices
Write-Host "$script:XPass passed, $script:XFail failed"
