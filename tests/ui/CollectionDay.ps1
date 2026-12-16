# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Collection day: who is expected (grade, homeroom, old devices), scanning
# devices back (checked in with the reason, Not collected made spares, not on
# the list, already in, a student card, a stolen device), progress counted
# from the records, the still-out page, carrying on in the window, Undo, and
# where it opens. Sandbox data and made-up students only; no names or IDs
# are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Collection day ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 7)
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$ids = foreach ($d in '7', '8', '9') { if ($base -match '^\d+$') { $d * $base.Length } else { "$($base)ZZ$d" } }
$sid, $sid2, $sid3 = $ids
$script:Roster[$sid] = 'Quillon Marbleworth'; $script:Roster[$sid2] = 'Tess Marblo'; $script:Roster[$sid3] = 'Odo Pemberly'
if (-not $script:RosterInfo) { $script:RosterInfo = @{} }
$script:RosterInfo[$sid] = @{ Grade = 'QQ'; Homeroom = 'ZZ-Room1'; Email = ''; Ou = '' }
$script:RosterInfo[$sid2] = @{ Grade = 'QQ'; Homeroom = 'ZZ-Room2'; Email = ''; Ou = '' }
$script:RosterInfo[$sid3] = @{ Grade = 'QR'; Homeroom = 'ZZ-Room3'; Email = ''; Ou = '' }
XCheck 'seven free devices and three made-up students' ($free.Count -eq 7)
$a1, $a2, $a3, $a4, $a5, $a6, $a7 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
function Out-To($a, $id, $at) {
    Add-IssueRow $a $sn[$a] $id $script:Roster[$id] 'Issued' 'test'
    $script:IssuedByAsset[$a] = @{ StudentId = $id; Name = $script:Roster[$id]; At = $at }
}
Out-To $a1 $sid '2026-01-05T10:00:00Z'
Out-To $a4 $sid '2026-06-05T10:00:00Z'
Out-To $a2 $sid2 '2026-01-05T10:00:00Z'
Out-To $a3 $sid3 '2026-01-05T10:00:00Z'
# a5: sid2 had it; a bulk swap left it Not collected.
Add-IssueRow $a5 $sn[$a5] $sid2 $script:Roster[$sid2] 'Issued' 'test'
Add-IssueRow $a5 $sn[$a5] $sid2 $script:Roster[$sid2] 'Returned' 'test'
$null = Set-DeviceCondition -AssetId $a5 -Status 'NotCollected' -Note 'test swap'
XCheck 'set up: a5 is Not collected' (Test-NotCollected $a5)

Write-Host "`n--- who is expected"
$e = @(Get-CollectionExpected -Kind Grade -Values @('QQ'))
XCheck 'a grade: both students'' devices and the Not collected one they last had' ($e.Count -eq 4 -and (@($e.AssetId | Sort-Object) -join ',') -eq (@($a1, $a2, $a4, $a5 | Sort-Object) -join ',')) (@($e.AssetId) -join ',')
XCheck '  grouped by grade / homeroom' (@($e | Where-Object { $_.AssetId -eq $a1 })[0].Group -eq 'Grade QQ / ZZ-Room1' -and @($e | Where-Object { $_.AssetId -eq $a5 })[0].Out -eq 'Not collected')
$e = @(Get-CollectionExpected -Kind Homeroom -Values @('ZZ-Room1'))
XCheck 'a homeroom: only theirs' ($e.Count -eq 2 -and -not @($e | Where-Object { $_.StudentId -ne $sid }).Count)
$e = @(Get-CollectionExpected -Kind Old)
$ea = @($e.AssetId)
XCheck 'old devices: the older of two, and Not collected ones; not the newer or the only one' ($ea -contains $a1 -and $ea -contains $a5 -and $ea -notcontains $a4 -and $ea -notcontains $a2 -and $ea -notcontains $a3)
XCheck 'the homerooms to tick come from the roster' (@(Get-CollectionChoices 'Homeroom') -contains 'ZZ-Room2' -and -not @(Get-CollectionChoices 'Old').Count)
$x = ''; try { $null = New-Collection -Kind Grade -Values @() } catch { $x = "$($_.Exception.Message)" }
XCheck 'a grade must be ticked' ($x -like 'Tick the grades*') $x
$x = ''; try { $null = New-Collection -Kind Grade -Values @('ZZNONE') } catch { $x = "$($_.Exception.Message)" }
XCheck 'nobody with a device: not started' ($x -like 'Nobody in that group*') $x

Write-Host "`n--- scanning"
$c = New-Collection -Name 'Test QQ day' -Kind Grade -Values @('QQ') -Reason 'End of the school year'
XCheck 'started: saved with the list fixed' ([IO.File]::Exists($c.Path) -and $c.Expected.Count -eq 4 -and $c.Reason -eq 'End of the school year' -and (Split-Path -Parent $c.Path) -eq $script:CollectionsDir)
$p = Get-CollectionProgress $c
XCheck '  nothing back yet' ($p.Total -eq 4 -and $p.In -eq 0 -and $p.Left -eq 4 -and $p.Groups.Count -eq 2) (Format-CollectionProgress $p)
$r = Invoke-CollectionScan -Collection $c -Value $sn[$a1]
XCheck 'a device handed out: checked in' ($r.Main -eq "BACK $a1" -and $r.Done -and -not $script:IssuedByAsset.ContainsKey($a1)) "$($r.Main) $($r.Sub)"
XCheck '  with the collection''s reason' (@(Import-Csv -LiteralPath $script:ReturnReasonsPath | Where-Object { $_.AssetID -eq $a1 -and $_.Reason -eq 'End of the school year' }).Count -eq 1)
XCheck '  and the collection named on the check-in' (@(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $a1 -and $_.Action -eq 'Returned' -and $_.Notes -like '*collection: Test QQ day*' }).Count -eq 1)
$r = Invoke-CollectionScan -Collection $c -Value $sn[$a5]
XCheck 'a Not collected device: a spare' ($r.Main -eq "BACK $a5" -and -not (Test-NotCollected $a5) -and (Test-SpareDevice $a5)) "$($r.Main) $($r.Sub)"
$p = Get-CollectionProgress $c
XCheck 'progress: 2 of 4' ($p.In -eq 2 -and $p.Left -eq 2 -and (Format-CollectionProgress $p) -eq '2 of 4 back (50%), 2 still out.') (Format-CollectionProgress $p)
$g1 = @($p.Groups | Where-Object { $_.Group -eq 'Grade QQ / ZZ-Room1' })[0]
XCheck '  by group' ($g1.Expected -eq 2 -and $g1.In -eq 1 -and $g1.Left -eq 1)
$r = Invoke-CollectionScan -Collection $c -Value $sn[$a3]
XCheck 'not on the list: still checked in, and says so' ($r.Done -and -not $script:IssuedByAsset.ContainsKey($a3) -and $r.Sub -like '*not on this collection''s list*' -and (Get-CollectionProgress $c).In -eq 2) $r.Sub
$r = Invoke-CollectionScan -Collection $c -Value $sn[$a1]
XCheck 'scanned again: already in, nothing changed' ($r.Main -eq "ALREADY IN $a1" -and -not $r.Done) $r.Main
$r = Invoke-CollectionScan -Collection $c -Value $sid
XCheck 'a student card: not a device' ($r.Main -eq 'NOT A DEVICE' -and $r.Sub -like '*student card*') $r.Sub
$null = Invoke-StolenReport -AssetId $a6 -Note 'test'
$r = Invoke-CollectionScan -Collection $c -Value $sn[$a6]
XCheck 'a stolen device: says so, nothing changed' ($r.Main -eq "REPORTED STOLEN $a6" -and $r.Kind -eq 'error' -and (Get-DeviceCondition $a6).Status -eq 'Stolen') $r.Main
$scans = @(Import-Csv -LiteralPath $c.ScansPath)
XCheck 'each device scan logged' ($scans.Count -eq 4 -and @($scans | Where-Object { $_.Result -eq 'Checked in' }).Count -eq 2 -and @($scans | Where-Object { $_.Result -eq 'Collected' }).Count -eq 1) "$($scans.Count)"
$null = Invoke-Return -AssetId $a4 -Note 'test'
XCheck 'checked in some other way: counts too' ((Get-CollectionProgress $c).In -eq 3)

Write-Host "`n--- still out"
$page = Export-CollectionPage $c
$html = [IO.File]::ReadAllText($page)
XCheck 'the page: who still has one, by group' ($html -like "*$a2*" -and $html -notlike "*$a1*" -and $html -like '*Grade QQ / ZZ-Room2*' -and $html -like '*3 of 4 back*' -and (Split-Path -Parent $page) -eq (Get-ReportsFolder))
Remove-Item -LiteralPath $page

Write-Host "`n--- the window"
XCheck 'saved collections listed' (@(Get-Collections | Where-Object { $_.Path -eq $c.Path }).Count -eq 1)
$script:ColPath = $c.Path
$null = Show-CollectionWindow -Test {
    param($u)
    XCheck 'window: New collection, then the saved ones; four kinds' ($u.Pick.Items[0] -eq 'New collection' -and $u.Pick.Items.Count -ge 2 -and $u.Kind.Items.Count -eq 4 -and $u.Values.Items.Count -ge 1)
    $u.Kind.SelectedIndex = 2
    XCheck '  Old: nothing to tick' (-not $u.Values.Enabled -and $u.Values.Items.Count -eq 0)
    $i = [array]::IndexOf(@($u.Saved | ForEach-Object { $_.Path }), $script:ColPath)
    $u.Pick.SelectedIndex = $i + 1
    XCheck '  carry on: the choices locked' ($u.Start.Text -eq 'Carry on' -and -not $u.Kind.Enabled)
    & $u.DoStart $u
    XCheck '  carried on: progress shown' ($u.Scan.Enabled -and $u.Progress.Text -like '*3 of 4 back*' -and $u.Groups.Items.Count -eq 2) $u.Progress.Text
    $u.Scan.Text = $sn[$a2]; & $u.DoScan $u
    XCheck '  a scan: all back' ($u.Progress.Text -like '*4 of 4 back (100%), 0 still out.' -and $u.Say.Text -like "BACK $a2*" -and $u.Undo.Enabled) $u.Progress.Text
    & $u.DoUndo $u
    XCheck '  Undo last: handed out again' ([string]$script:IssuedByAsset[$a2].StudentId -eq $sid2 -and $u.Progress.Text -like '*3 of 4 back*') $u.Say.Text
    & $u.DoOut $u
    XCheck '  Still out page' ([IO.File]::Exists($u.LastPage)) $u.Say.Text
    Remove-Item -LiteralPath $u.LastPage
}

Write-Host "`n--- where it opens"
XCheck 'Manage > Reports: Collection day under Work log' ((Get-ReportIndex 'Collection') -ge 0 -and (Get-ReportCatalog)[(Get-ReportIndex 'Collection')].Group -eq 'Work log')
$mh = Initialize-ManageHost
XCheck 'Manage: Collection... button left of Audit...' ($mh.Collect.Text -eq 'Collection...' -and $mh.Collect.Parent -eq $mh.AuditAll.Parent -and $mh.Collect.Right -lt $mh.AuditAll.Left) "$($mh.Collect.Bounds) $($mh.AuditAll.Bounds)"

# Tidy: the collection files.
foreach ($f in @($c.Path, $c.ScansPath)) { if ([IO.File]::Exists($f)) { Remove-Item -LiteralPath $f } }
Write-Host "$script:XPass passed, $script:XFail failed"
