# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Repairs and loaners: send for repair (checked in first if a student has it),
# In repair, a loaner, back from repair (give it back, keep it for the
# student, a spare, or decommission), Swap back from the check-in banner, and
# Manage > Repairs. Sandbox data and made-up students only; no names or IDs
# are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XClick($b) { $m = [System.Windows.Forms.Button].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance'); [void]$m.Invoke($b, @([EventArgs]::Empty)) }
Write-Host "`n=== Repairs and loaners ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 6)
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '6' * $base.Length } else { "$($base)ZZ6" }
$sid2 = if ($base -match '^\d+$') { '5' * $base.Length } else { "$($base)ZZ5" }
$script:Roster[$sid] = 'Quillon Marbleworth'; $script:Roster[$sid2] = 'Tess Marblo'
XCheck 'six free devices and two made-up students' ($free.Count -eq 6 -and -not @(Get-StudentDevices $sid).Count -and -not @(Get-StudentDevices $sid2).Count)
$a1, $a2, $a3, $a4, $a5, $a6 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
if (Test-Path -LiteralPath $script:RepairsPath) { Remove-Item -LiteralPath $script:RepairsPath }
$script:RepairCache = $null
$script:ReasonAnswers = New-Object System.Collections.Queue
XCheck 'repairs.csv sits with the other data and is backed up' ((Split-Path -Parent $script:RepairsPath) -eq (Split-Path -Parent $script:IssuePath) -and @(Get-BackupFiles) -contains $script:RepairsPath)

Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a1]
XCheck 'handed out' ((Get-StudentDevices $sid) -eq $a1)
Set-ScanMode 'Tag' -Quiet

# ---- send for repair
Write-Host "`n--- send for repair"
$x = Start-Repair -AssetId $sn[$a1] -Problem 'Cracked screen' -Ticket '#4321'
$r = Get-OpenRepair $a1
XCheck 'a device a student has: checked in, In repair, they stay on the repair' (-not $script:IssuedByAsset.ContainsKey($a1) -and (Get-DeviceCondition $a1).Status -eq 'InRepair' -and $r.StudentId -eq $sid -and $r.Problem -eq 'Cracked screen' -and $r.Ticket -eq '4321' -and $x.CheckedIn -contains $a1) $x.Text
XCheck '  says so' ($x.Text -like "Checked in from *$a1 (serial $($sn[$a1])) is in repair: Cracked screen. Ticket #4321.*") $x.Text
XCheck '  a touch (Sent for repair) and the reason on the check-in' (@(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.AssetID -eq $a1 -and $_.Type -eq 'Sent for repair' }).Count -eq 1 -and @(Import-Csv -LiteralPath $script:ReturnReasonsPath | Where-Object { $_.AssetID -eq $a1 -and $_.Reason -eq 'Sent for repair: Cracked screen' }).Count -eq 1)
XCheck '  the list says In repair' ((Get-ConditionLabel 'InRepair') -eq 'In repair' -and @(Get-RowItems $a1)[0].SubItems[3].Text -eq 'In repair')
$p = Get-IssuePlan -StudentId $sid2 -Device $a1
XCheck '  can''t be handed out' ($p.Action -eq 'out-of-service' -and $p.Message -like "$a1 is in repair (Cracked screen)*") $p.Message
$e = ''; try { $null = Start-Repair -AssetId $a1 -Problem 'x' } catch { $e = "$($_.Exception.Message)" }
XCheck '  not twice' ($e -like '*already in repair*') $e
$e = ''; try { $null = Start-Repair -AssetId $a5 -Problem '  ' } catch { $e = "$($_.Exception.Message)" }
XCheck '  a problem is required' ($e -like 'Say what*') $e
XCheck '  out of service (no carts)' ($script:OutOfService -contains 'InRepair')

# ---- a loaner
Write-Host "`n--- a loaner"
$e = ''; try { $null = Start-RepairLoaner -RepairId $r.Id -Loaner $a1 } catch { $e = "$($_.Exception.Message)" }
XCheck 'not the device in repair' ($e -like "*is the device in repair*") $e
$l = Start-RepairLoaner -RepairId $r.Id -Loaner $sn[$a2]
$r = Get-OpenRepair $a1
XCheck 'the loaner: handed out to the student, on the repair' ($l.AssetId -eq $a2 -and [string]$script:IssuedByAsset[$a2].StudentId -eq $sid -and $r.Loaner -eq $a2 -and (Test-LoanerOut $r)) $l.Text
XCheck '  noted in issues.csv' (@(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $a2 -and $_.Action -eq 'Issued' -and $_.Notes -eq "loaner while $a1 is in repair" }).Count -eq 1)
XCheck '  found as the loaner' ((Get-RepairForLoaner $a2).Id -eq $r.Id -and -not (Get-RepairForLoaner $a3))
$e = ''; try { $null = Start-RepairLoaner -RepairId $r.Id -Loaner $a3 } catch { $e = "$($_.Exception.Message)" }
XCheck '  one loaner at a time' ($e -like "*already has $a2 as a loaner*") $e
XCheck 'ticket changed' ((Set-RepairTicket $r.Id '777') -eq '777' -and (Get-OpenRepair $a1).Ticket -eq '777')
$c = @(Get-RepairCells (Get-OpenRepair $a1))
XCheck 'the row: asset, serial, student, problem, ticket, days, loaner, state' ($c[0] -eq $a1 -and $c[1] -eq $sn[$a1] -and $c[2] -eq "Quillon Marbleworth ($sid)" -and $c[3] -eq 'Cracked screen' -and $c[4] -eq '#777' -and $c[6] -eq '0' -and $c[7] -eq $a2 -and $c[8] -eq 'In repair') ($c -join ' | ')

# ---- back from repair, kept for the student; the loaner comes back: Swap back
Write-Host "`n--- kept for the student, then Swap back on the banner"
$k = Complete-Repair -RepairId $r.Id -Outcome 'Repaired' -Then 'Hold' -Note 'New screen'
$r = Get-OpenRepair $a1
XCheck 'kept for them: Ready, still not handed out to anyone else' ($r.State -eq 'Ready' -and (Get-IssuePlan -StudentId $sid2 -Device $a1).Message -like "*back from repair and kept for Quillon Marbleworth ($sid)*" -and $k.Text -like '*Swap back is on the banner*') $k.Text
XCheck '  a touch (Back from repair)' (@(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.AssetID -eq $a1 -and $_.Type -eq 'Back from repair' -and $_.Notes -eq 'New screen' }).Count -eq 1)
Set-ScanMode 'CheckIn' -Quiet
$script:ReasonAnswers.Enqueue($null)
Invoke-Scan $sn[$a2]; Invoke-Scan $sid
$acts = @($script:BannerActions)
XCheck 'the loaner checked in: Swap back on the banner' (-not $script:IssuedByAsset.ContainsKey($a2) -and (($acts | ForEach-Object { $_.Text }) -join ',') -eq 'Undo,Swap back' -and $lblStatusSub.Text -like "*loaner for $a1, which is repaired*") ((($acts | ForEach-Object { $_.Text }) -join ',') + ' | ' + $lblStatusSub.Text)
XCheck '  the repair knows it is back' ((Get-OpenRepair $a1).LoanerBack)
Invoke-BannerAction 1
XCheck 'Swap back: their own device handed out again, the repair finished' ([string]$script:IssuedByAsset[$a1].StudentId -eq $sid -and -not (Get-DeviceCondition $a1) -and -not (Get-OpenRepair $a1) -and @(Get-Repairs -All | Where-Object { $_.AssetId -eq $a1 })[0].State -eq 'Back to student' -and $lblStatus.Text -like "BACK TO STUDENT $a1*") $lblStatus.Text
XCheck '  noted in issues.csv' (@(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $a1 -and $_.Action -eq 'Issued' -and $_.Notes -eq 'back from repair' }).Count -eq 1)

# ---- from the banner: a damaged check-in, Send for repair... with a loaner; back with the student there
Write-Host "`n--- from the check-in banner, a loaner, and back with the student there"
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid2; Invoke-Scan $sn[$a3]
Set-ScanMode 'CheckIn' -Quiet
$script:ReasonAnswers.Enqueue('Not working (won''t turn on, software)')
Invoke-Scan $sn[$a3]; Invoke-Scan $sid2
$acts = @($script:BannerActions)
XCheck 'a repair-sounding reason: Undo, Send for repair..., Log maintenance...' ((($acts | ForEach-Object { $_.Text }) -join ',') -eq 'Undo,Send for repair...,Log maintenance...' -and $acts[1].StudentId -eq $sid2) (($acts | ForEach-Object { $_.Text }) -join ',')
$script:StartAsked = $null
function Read-RepairStart { param([string]$AssetId, [string]$StudentText = '', [string]$Problem = '', $Owner = $null) $script:StartAsked = @{ AssetId = $AssetId; StudentText = $StudentText; Problem = $Problem }; return $script:StartAnswer }
$script:StartAnswer = $null
Invoke-BannerAction 1
XCheck '  Cancel: nothing' ($script:StartAsked.AssetId -eq $a3 -and -not (Get-OpenRepair $a3) -and $script:StartAsked.Problem -like 'Not working*' -and $script:StartAsked.StudentText -eq "Tess Marblo ($sid2)")
$script:StartAnswer = @{ Problem = 'Will not power on'; Ticket = ''; Loaner = $sn[$a4] }
Invoke-BannerAction 1
$r3 = Get-OpenRepair $a3
XCheck '  sent for repair, for the student who brought it, with a loaner' ($r3 -and $r3.StudentId -eq $sid2 -and $r3.Problem -eq 'Will not power on' -and $r3.Loaner -eq $a4 -and [string]$script:IssuedByAsset[$a4].StudentId -eq $sid2 -and $lblStatus.Text -eq "IN REPAIR $a3") $lblStatusSub.Text
function Read-RepairDone { param($Repair, $Owner = $null) $script:DoneAsked = $Repair; return $script:DoneAnswer }
$script:DoneAnswer = @{ Outcome = 'Repaired'; Then = 'SwapBack'; Note = 'Board reseated' }
$z = Complete-RepairFlow $r3 $form
XCheck 'back with the student there: loaner checked in, their own handed out' ($z.Ok -and -not $script:IssuedByAsset.ContainsKey($a4) -and [string]$script:IssuedByAsset[$a3].StudentId -eq $sid2 -and @(Get-Repairs -All | Where-Object { $_.Id -eq $r3.Id })[0].State -eq 'Swapped back') $z.Text
XCheck '  the loaner''s check-in says why' (@(Import-Csv -LiteralPath $script:ReturnReasonsPath | Where-Object { $_.AssetID -eq $a4 -and $_.Reason -eq 'Loaner returned' }).Count -eq 1 -and $z.Text -like "Loaner $a4 checked in.*")

# ---- a spare, and one that can't be repaired
Write-Host "`n--- a spare, and one that can't be repaired"
$x5 = Start-Repair -AssetId $a5 -Problem 'Keyboard or trackpad'
XCheck 'a device nobody has: no student on it' (-not (Get-OpenRepair $a5).StudentId -and -not $x5.CheckedIn.Count)
$e = ''; try { $null = Start-RepairLoaner -RepairId (Get-OpenRepair $a5).Id -Loaner $a6 } catch { $e = "$($_.Exception.Message)" }
XCheck '  no one to lend to' ($e -like 'No student*') $e
$e = ''; try { $null = Complete-Repair -RepairId (Get-OpenRepair $a5).Id -Outcome 'Repaired' -Then 'SwapBack' } catch { $e = "$($_.Exception.Message)" }
XCheck '  nobody to give it back to' ($e -like 'No student*') $e
$y = Complete-Repair -RepairId (Get-OpenRepair $a5).Id -Outcome 'Repaired' -Then 'Spare'
XCheck '  repaired: a spare again' (-not (Get-DeviceCondition $a5) -and (Test-SpareDevice $a5) -and -not (Get-OpenRepair $a5) -and $y.Text -like '*a spare again*') $y.Text
$null = Start-Repair -AssetId $a6 -Problem 'Water damage'
$y = Complete-Repair -RepairId (Get-OpenRepair $a6).Id -Outcome 'Decommissioned' -Note 'Board dead'
XCheck 'can''t be repaired: decommissioned' ((Get-DeviceCondition $a6).Status -eq 'Decommissioned' -and (Get-DeviceCondition $a6).Note -eq 'Can''t be repaired: Board dead' -and @(Get-Repairs -All | Where-Object { $_.AssetId -eq $a6 })[0].State -eq 'Decommissioned') $y.Text

# ---- Manage > Repairs
Write-Host "`n--- Manage > Repairs"
$null = Start-Repair -AssetId $a4 -Problem 'Hinge or case damage' -StudentId $sid
$mh = Initialize-ManageHost
XCheck 'a Repairs tab, last' ($mh.RepPage -and $mh.Tabs.TabPages[$mh.Tabs.TabPages.Count - 1] -eq $mh.RepPage -and $mh.RepPage.Text -eq 'Repairs')
$keep = $script:ManUi; $script:ManUi = $mh
$null = $mh.RepList.Handle   # a list with no window keeps no selection
& $mh.RepFill
XCheck '  the open ones' ($mh.RepList.Items.Count -eq 1 -and $mh.RepList.Items[0].Text -eq $a4 -and $mh.RepCount.Text -eq '1 in repair; 0 loaners out.') $mh.RepCount.Text
$mh.RepAll.Checked = $true
XCheck '  and the finished ones, greyed' ($mh.RepList.Items.Count -eq 5 -and @($mh.RepList.Items | Where-Object { $_.ForeColor.R -eq 120 }).Count -eq 4) "$($mh.RepList.Items.Count)"
$mh.RepAll.Checked = $false
$mh.RepList.Items[0].Selected = $true
& $mh.RepButtons
XCheck '  buttons for the picked one' ($mh.RepLoaner.Enabled -and $mh.RepDone.Enabled -and -not $mh.RepSwap.Enabled -and $mh.RepTicket.Enabled)
XCheck '  asset, serial, student and loaner are links' ($script:ListLinks.ContainsKey($mh.RepList) -and $script:ListLinks[$mh.RepList].Columns[2].Kind -eq 'Student' -and (Get-ListLinkTarget $mh.RepList $mh.RepList.Items[0] 2).Value -eq $sid)
function Read-RepairLoaner($Repair, $Owner = $null) { return $script:LoanAnswer }
$script:LoanAnswer = $a5
XClick $mh.RepLoaner
XCheck 'Hand out loaner...: not while they have another device' (-not $script:IssuedByAsset.ContainsKey($a5) -and $mh.RepSay.Text -like "NO LOANER*already has $a1*") $mh.RepSay.Text
$null = Invoke-Return -AssetId $a1 -Note 'test'
$mh.RepList.Items[0].Selected = $true
XClick $mh.RepLoaner
XCheck '  handed out, on the list' ([string]$script:IssuedByAsset[$a5].StudentId -eq $sid -and $mh.RepList.Items[0].SubItems[7].Text -eq $a5 -and $mh.RepSay.Text -like "*loaner while $a4 is in repair*") $mh.RepSay.Text
function Read-RepairTicket($Repair, $Owner = $null) { return '9001' }
$mh.RepList.Items[0].Selected = $true
XClick $mh.RepTicket
XCheck 'Ticket #...' ($mh.RepList.Items[0].SubItems[4].Text -eq '#9001')
# Marked In repair through Status... (no repair record): listed anyway.
$null = Set-DeviceCondition -AssetId $a6 -Status 'InRepair' -Note 'cracked screen (test)'
& $mh.RepFill
$so = @($mh.RepList.Items | Where-Object { [string]$_.Tag -eq "status:$a6" })
XCheck 'a device marked In repair with no repair record is listed too' ($so.Count -eq 1 -and $so[0].SubItems[8].Text -eq 'Status only' -and $so[0].SubItems[3].Text -like 'Marked In repair: cracked screen (test)*' -and $mh.RepCount.Text -like '*1 marked In repair with no repair record*') $mh.RepCount.Text
$sr = Start-Repair -AssetId $a6 -Problem 'Cracked screen'
& $mh.RepFill
XCheck '  Send for repair adds the record instead of saying it is already in repair' ($sr.Repair -and (Get-OpenRepair $a6) -and (Get-DeviceCondition $a6).Status -eq 'InRepair' -and -not @($mh.RepList.Items | Where-Object { [string]$_.Tag -eq "status:$a6" }).Count -and @($mh.RepList.Items | Where-Object { $_.Text -eq $a6 }).Count -eq 1)
$script:ManUi = $keep

$script:Roster.Remove($sid); $script:Roster.Remove($sid2)
Set-ScanMode 'Tag' -Quiet
Write-Host "$script:XPass passed, $script:XFail failed"
