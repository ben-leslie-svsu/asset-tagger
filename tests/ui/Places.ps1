# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Places and schools: a check-in files a spare under its school (Google OU and
# location, Jamf building); changes made while Update Google is off are kept
# and sent (or dropped) when it is turned back on; a hand-out where the
# device's school isn't the student's asks; lost as well as stolen; a student
# CSV keeps each student's Google OU and its grades win; the readable record
# panels in Manage > Device. Made-up schools and students only; no names or
# IDs printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XPart($d, [string]$n) { return $d.Controls.Find($n, $true)[0] }
Write-Host "`n=== Places and schools ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 3)
XCheck 'three free devices' ($free.Count -eq 3)
$a1, $a2, $a3 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '4' * $base.Length } else { "$($base)ZZ4" }
$script:Roster[$sid] = 'Odo Pemberly'
$script:Schools['Testfield Elementary'] = @{ Name = 'Testfield Elementary'; Top = '/Test/Testfield Elementary'; Grades = @{ '5' = '/Test/Testfield Elementary/5th' } }
$script:Schools['Otherby Middle'] = @{ Name = 'Otherby Middle'; Top = '/Test/Otherby Middle'; Grades = @{ '6' = '/Test/Otherby Middle/6th' } }
$script:RosterInfo[$sid] = @{ Grade = '6'; Homeroom = ''; Email = "$sid@example.test"; Ou = '/Test/Otherby Middle/6th'; GradeFrom = '' }

Write-Host "`n--- 1. a check-in files the spare under its school"
Add-PlaceRow -AssetId $a1 -Serial $sn[$a1] -StudentId '' -Action 'Returned' -Place @{ School = 'Testfield Elementary'; Location = 'Testfield Elementary'; OU = '/Test/Testfield Elementary' }
$script:ReturnedAssets[$a1] = $true
$dev = @{ AssetId = $a1; Serial = $sn[$a1]; Location = 'Somewhere else'; User = 'made-up-1'; OU = '/Test/Elsewhere' }
XCheck 'on to start with' ([bool]$cfg.CheckInMovesToSchool)
$rows = Get-GoogleSyncRows -AssetId $a1 -Device $dev -Kind 'CheckIn'
$ou = @($rows | Where-Object { $_.Field -eq 'OU' })[0]; $loc = @($rows | Where-Object { $_.Field -eq 'Location' })[0]; $usr = @($rows | Where-Object { $_.Field -eq 'User' })[0]
XCheck 'Google: the user cleared, the school''s top OU and location sent' ($usr.Send -and $usr.New -eq '' -and $ou.Send -and $ou.New -eq '/Test/Testfield Elementary' -and $loc.Send -and $loc.New -eq 'Testfield Elementary') "$($ou.New) $($loc.New)"
$jr = Get-JamfUpdatePlan -AssetId $a1 -Device @{ AssetId = $a1; Building = 'Old'; Room = '' } -Kind 'CheckIn' -Buildings @('Testfield Elementary')
$jb = @($jr | Where-Object { $_.Field -eq 'Building' })
XCheck 'Jamf: the building too' ($jb.Count -eq 1 -and $jb[0].Send -and $jb[0].New -eq 'Testfield Elementary')
$cfg['CheckInMovesToSchool'] = $false
$rows = Get-GoogleSyncRows -AssetId $a1 -Device $dev -Kind 'CheckIn'
$ou = @($rows | Where-Object { $_.Field -eq 'OU' })[0]; $loc = @($rows | Where-Object { $_.Field -eq 'Location' })[0]
$jr = Get-JamfUpdatePlan -AssetId $a1 -Device @{ AssetId = $a1; Building = 'Old'; Room = '' } -Kind 'CheckIn' -Buildings @('Testfield Elementary')
XCheck 'off: the user only, as before' (-not $ou.Send -and -not $loc.Send -and -not @($jr | Where-Object { $_.Field -eq 'Building' }).Count)
$cfg['CheckInMovesToSchool'] = $true

Write-Host "`n--- 2. changes made while Update Google is off"
$wasUpd = [bool]$cfg.UpdateGoogleOnHandOut
$cfg['UpdateGoogleOnHandOut'] = $false
$r = Invoke-GoogleAfterScan -CheckedIn @($a1)
XCheck 'queue off (the test default): nothing kept' ($r.Text -eq '' -and -not (Get-GooglePending).ContainsKey($a1))
$cfg['QueueWhenGoogleOff'] = $true
$r = Invoke-GoogleAfterScan -CheckedIn @($a1)
$q = @(Get-GoogleOffQueue)
XCheck 'on: kept on the retry list, and the banner says so' ($r.Text -like '*Update Google is off: noted*' -and @($q | Where-Object { $_.AssetId -eq $a1 }).Count -eq 1 -and (Get-GooglePending)[$a1].Error -eq 'Update Google was off') $r.Text
$script:OffAsked = 0
function Read-GoogleOffChoice([int]$Count, $Owner) { $script:OffAsked = $Count; return $false }
$t = Resolve-GoogleOffQueue
XCheck 'turned back on, No: asked with the count, taken off the list' ($script:OffAsked -ge 1 -and -not (Get-GooglePending).ContainsKey($a1) -and $t -like '*came off the retry list*') $t
$null = Invoke-GoogleAfterScan -CheckedIn @($a1)
function Read-GoogleOffChoice([int]$Count, $Owner) { return $true }
$script:GoogleRetryStartupDue = $false
$t = Resolve-GoogleOffQueue
XCheck '  Yes: left for the background retry, which goes at once' ((Get-GooglePending).ContainsKey($a1) -and $script:GoogleRetryStartupDue -and $t -like '*sent in the background*') $t
$script:GoogleRetryStartupDue = $false
Add-GooglePendingRow $a1 $sn[$a1] 'CheckIn' 'done' 'test'
XCheck '  nothing asked when nothing is waiting' ((Resolve-GoogleOffQueue) -eq '')
$cfg['QueueWhenGoogleOff'] = $false
$cfg['UpdateGoogleOnHandOut'] = $wasUpd

Write-Host "`n--- 3. a hand-out at a different school"
Add-PlaceRow -AssetId $a2 -Serial $sn[$a2] -StudentId '' -Action 'Returned' -Place @{ School = 'Testfield Elementary'; Location = 'Testfield Elementary'; OU = '/Test/Testfield Elementary' }
XCheck 'the student''s school: from their Google account OU' ((Get-StudentSchoolName $sid) -eq 'Otherby Middle')
$script:SchoolAsk = ''
function Read-SchoolMismatch([string]$AssetId, [string]$DeviceSchool, [string]$StudentSchool) { $script:SchoolAsk = "$AssetId|$DeviceSchool|$StudentSchool"; return $script:SchoolAnswer }
XCheck 'ask off (the test default): the device''s school, not asked' ((Resolve-HandOutSchool -AssetId $a2 -StudentId $sid) -eq 'Testfield Elementary' -and -not $script:SchoolAsk)
$cfg['AskSchoolMismatch'] = $true
$script:SchoolAnswer = $false
XCheck 'on, No: asked, stays at the device''s school' ((Resolve-HandOutSchool -AssetId $a2 -StudentId $sid) -eq 'Testfield Elementary' -and $script:SchoolAsk -eq "$a2|Testfield Elementary|Otherby Middle") $script:SchoolAsk
$script:SchoolAnswer = $true
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a2]
$pl = $script:PlaceByAsset[$a2]
XCheck '  Yes: the hand-out records the student''s school and OU, the banner says it moved' ([string]$script:IssuedByAsset[$a2].StudentId -eq $sid -and $pl.School -eq 'Otherby Middle' -and $pl.OU -eq '/Test/Otherby Middle/6th' -and $lblStatusSub.Text -like '*Moved from Testfield Elementary to the student''s school.*') $lblStatusSub.Text
XCheck '  and the device keeps its new school' ((Get-DeviceSchool $a2) -eq 'Otherby Middle')
$null = Invoke-Return -AssetId $a2 -Note 'test'
XCheck '  checked in: filed under the new school' ($script:PlaceByAsset[$a2].OU -eq '/Test/Otherby Middle')
$script:SchoolAsk = ''
$null = Resolve-HandOutSchool -AssetId $a2 -StudentId $sid
XCheck 'the same school: not asked' (-not $script:SchoolAsk)
Set-ScanMode 'Tag' -Quiet
$cfg['AskSchoolMismatch'] = $false

Write-Host "`n--- 4. lost as well as stolen"
$r = Invoke-StolenReport -AssetId $a3 -Note 'Left on a bus' -Kind 'Lost'
$c = Get-DeviceCondition $a3
XCheck 'marked lost: out of service, the note says lost' ($r.Main -eq "LOST $a3" -and $c.Status -eq 'Stolen' -and $c.Note -like 'Lost: Left on a bus*' -and $r.Sub -like '*is marked lost*') $r.Sub
XCheck '  the banner text says lost' ((Get-StolenText $a3) -like '*was reported lost*')
$x = try { $null = Invoke-StolenReport -AssetId $a3 -Note 'again' -Kind 'Lost'; '' } catch { "$($_.Exception.Message)" }
XCheck '  not twice' ($x -like '*already marked lost*') $x
$null = Test-StolenScan $sn[$a3]
XCheck '  scanned: REPORTED LOST' ($lblStatus.Text -eq "REPORTED LOST $a3") $lblStatus.Text
$null = Invoke-StolenRecovered -AssetId $a3 -Note 'Found at school' -Reenable $false
XCheck '  found: a spare again' (-not (Get-DeviceCondition $a3) -or (Get-DeviceCondition $a3).Status -eq 'Spare')

Write-Host "`n--- 4b. a not-collected device scanned in Check in"
$null = Set-DeviceCondition -AssetId $a3 -Status 'NotCollected' -Note 'from a made-up student, replaced by a test device'
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $sn[$a3]
XCheck 'Check in takes it as it is: a spare, no student scan' (-not (Get-DeviceCondition $a3) -or (Get-DeviceCondition $a3).Status -eq 'Spare') "$($lblStatus.Text) | $($lblStatusSub.Text)"
XCheck '  nothing left waiting for a student' (-not $script:PendingDevice)
Set-ScanMode 'Tag' -Quiet

Write-Host "`n--- 5. a student CSV keeps the Google OU, and its grade wins"
$rows = @([pscustomobject]@{ ID = $sid; Name = 'Odo Pemberly'; Grade = '7'; Advisor = 'Rm 12' })
$plan = Get-RosterImportPlan -Rows $rows -IdColumn 'ID' -NameColumn 'Name' -GradeColumn 'Grade' -HomeroomColumn 'Advisor' -KeepFromList
$line = @($plan.Lines)[1]
XCheck 'the OU and email come over; the file''s grade and advisor, marked CSV' (@($plan.Lines)[0] -eq 'StudentID,Name,Grade,Homeroom,Email,OU,GradeFrom' -and ($line -replace '"', '') -like "$sid,*,7,Rm 12,$sid@example.test,/Test/Otherby Middle/6th,CSV" -and $plan.KeptOu -eq 1 -and $plan.CsvGrades -eq 1) $line
$rows = @([pscustomobject]@{ ID = $sid; Name = 'Odo Pemberly' })
$plan = Get-RosterImportPlan -Rows $rows -IdColumn 'ID' -NameColumn 'Name' -KeepFromList
XCheck '  a file with no grade column: the grade it had is kept' ((@($plan.Lines)[1] -replace '"', '') -like "$sid,*,6,,$sid@example.test,/Test/Otherby Middle/6th,") @($plan.Lines)[1]
$g = Get-HandOutPlace -StudentId $sid -School 'Otherby Middle'
XCheck '  the Chromebook still goes to the student''s Google account OU' ($g.OU -eq '/Test/Otherby Middle/6th')

Write-Host "`n--- 6. the record panels"
$mh = Initialize-ManageHost
XCheck 'Manage > Device: the two records are rich panels in Consolas 10' ($mh.Station -is [System.Windows.Forms.RichTextBox] -and $mh.GoogleDev -is [System.Windows.Forms.RichTextBox] -and $mh.Station.Font.Name -eq 'Consolas' -and $mh.Station.Font.Size -eq 10 -and $mh.Station.ReadOnly)
$null = $mh.Station.Handle
$mh.Station.Text = "ASSET X1 - serial S1`r`n`r`nStatus:     Spare`r`nTagged:     today"
$mh.Station.Select(0, 3); $hb = $mh.Station.SelectionFont.Bold
$i = $mh.Station.Text.IndexOf('Status:'); $mh.Station.Select($i, 3); $lc = $mh.Station.SelectionColor
$i = $mh.Station.Text.IndexOf('Spare'); $mh.Station.Select($i, 3); $vc = $mh.Station.SelectionColor; $vb = $mh.Station.SelectionFont.Bold
XCheck '  the heading bold, the labels grey, the values dark' ($hb -and -not $vb -and $lc.ToArgb() -ne $vc.ToArgb() -and $lc.R -gt $vc.R) "$lc $vc"
XCheck '  the text itself unchanged' ($mh.Station.Text -like 'ASSET X1 - serial S1*Status:     Spare*')

Write-Host "`n--- settings"
$null = Show-StationSettings -Test {
    param($dl)
    XCheck 'Station settings > Google: the three new boxes' ((XPart $dl 'chkCheckInMoves').Checked -and -not (XPart $dl 'chkQueueWhenOff').Checked -and -not (XPart $dl 'chkAskSchool').Checked)
    [System.Windows.Forms.DialogResult]::Cancel
}

$script:Schools.Remove('Testfield Elementary'); $script:Schools.Remove('Otherby Middle')
Write-Host "$script:XPass passed, $script:XFail failed"
