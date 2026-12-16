# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Links: asset IDs, serials and students in Manage's lists open the Device or
# Student tab (in a Manage window of its own over Audit and Recycle). And a
# check-in whose reason sounds like a repair offers Log maintenance... on the
# banner, with the reason in the notes. Sandbox data and a made-up student
# only; no names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XIsOn($c) { $m = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance'); [bool]$m.Invoke($c, @(2)) }
Write-Host "`n=== Links and check-in to maintenance ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 3)
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$made = if ($base -match '^\d+$') { '7' * $base.Length } else { "$($base)ZZ7" }
$script:Roster[$made] = 'Quillon Marbleworth'
$sid = $made
XCheck 'three free devices and a made-up student' ($free.Count -eq 3 -and -not @(Get-StudentDevices $sid).Count)
$a1, $a2, $a3 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
$script:ReasonAnswers = New-Object System.Collections.Queue

Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a1]
XCheck 'handed out' ((Get-StudentDevices $sid) -eq $a1)
Set-ScanMode 'Tag' -Quiet

# ---- which cells are links
Write-Host "`n--- which cells are links"
$lv = New-Object System.Windows.Forms.ListView
$null = $lv.Columns.Add('Asset'); $null = $lv.Columns.Add('Serial'); $null = $lv.Columns.Add('Who')
Set-ListLinks $lv @{ 0 = 'Device'; 1 = 'Device'; 2 = 'Student' }
function New-Row([string[]]$c, [string]$name = '') { $it = New-Object System.Windows.Forms.ListViewItem($c[0]); for ($i = 1; $i -lt $c.Count; $i++) { [void]$it.SubItems.Add($c[$i]) }; $it.Name = $name; [void]$lv.Items.Add($it); $it }
$r1 = New-Row @($a1, $sn[$a1], "Quillon Marbleworth ($sid)")
$r2 = New-Row @('(none)', '', 'Handed out to another student') $sid
$r3 = New-Row @($a2, $sn[$a2], $sid)
$t0 = Get-ListLinkTarget $lv $r1 0; $t1 = Get-ListLinkTarget $lv $r1 1; $t2 = Get-ListLinkTarget $lv $r1 2
XCheck 'an asset ID and a serial open the Device tab' ($t0.Kind -eq 'Device' -and $t0.Value -eq $a1 -and $t1.Kind -eq 'Device' -and $t1.Value -eq $sn[$a1])
XCheck '  "Name (ID)" opens the student by ID' ($t2.Kind -eq 'Student' -and $t2.Value -eq $sid)
XCheck '  a bare roster ID too' ((Get-ListLinkTarget $lv $r3 2).Value -eq $sid)
XCheck '  "(none)" and empty cells are not links' (-not (Get-ListLinkTarget $lv $r2 0) -and -not (Get-ListLinkTarget $lv $r2 1))
XCheck '  plain words are not' (-not (Get-ListLinkTarget $lv (New-Row @('x', 'y', 'Someone else')) 2) -and -not (Get-ListLinkTarget $lv $r2 2))
$lv2 = New-Object System.Windows.Forms.ListView; $null = $lv2.Columns.Add('a'); $null = $lv2.Columns.Add('b')
Set-ListLinks $lv2 @{ 1 = @('Student', '^Handed out to another student$') }
$x = New-Object System.Windows.Forms.ListViewItem('a'); [void]$x.SubItems.Add('Handed out to another student'); $x.Name = $sid; [void]$lv2.Items.Add($x)
$y = New-Object System.Windows.Forms.ListViewItem('a'); [void]$y.SubItems.Add("Quillon Marbleworth ($sid)"); [void]$lv2.Items.Add($y)
XCheck '  a column''s own pattern (the row knows the student)' ((Get-ListLinkTarget $lv2 $x 1).Value -eq $sid -and -not (Get-ListLinkTarget $lv2 $y 1) -and -not (Get-ListLinkTarget $lv2 $x 0))
XCheck '  forgotten when the list goes' ($script:ListLinks.ContainsKey($lv))
$lv.Dispose(); $lv2.Dispose()
XCheck '  (disposed)' (-not $script:ListLinks.ContainsKey($lv))

# ---- the lists that have links
$mh = Initialize-ManageHost
$reg = @($script:ListLinks.Keys | ForEach-Object { $_.Name })
XCheck 'linked: Student tab devices and recent, Carts slots, Reports' (($reg -contains 'lvStudentDevices') -and ($reg -contains 'lvStudentRecent') -and $script:ListLinks.ContainsKey($mh.StuDevices) -and $script:ListLinks.ContainsKey($mh.StuRecent)) ($reg -join ', ')
XCheck '  the Student tab''s "Handed out to another student" links to them' (($script:ListLinks[$mh.StuRecent].Columns[4].Kind -eq 'Student') -and ($script:ListLinks[$mh.StuDevices].Columns[0].Kind -eq 'Device'))

# ---- a Manage window of its own (from Audit or Recycle)
Write-Host "`n--- a Manage window over Audit and Recycle"
$keep = $script:ManUi
$u = Show-ManagePopup -Kind 'Device' -Value $a1 -Owner $form -Test
try {
    XCheck 'a device: the Device tab, looked up' ($u.Popup -and $u.Tabs.SelectedTab -eq $u.DevPage -and $u.Dev.Text -eq $a1 -and $u.Station.Text -like "*$a1*") $u.Dev.Text
    XCheck '  Recycle and Audit are not in it' (-not (XIsOn $u.Recycle) -and -not (XIsOn $u.AuditAll))
    XCheck '  "Handed out to" links to the student' ((XIsOn $u.DevStudent) -and $u.DevStudent.Tag -eq $sid -and $u.DevStudent.Text -like "Handed out to *($sid)" -and $u.DevStudent.LinkArea.Start -gt 0) $u.DevStudent.Text
    Show-ManageTarget $u 'Student' $sid
    XCheck 'a student: the Student tab, shown' ($u.Tabs.SelectedTab -eq $u.StuPage -and $u.StuId -eq $sid -and @($u.StuDevices.Items | Where-Object { $_.Text -eq $a1 }).Count -eq 1) "$($u.StuId -eq $sid)"
    Show-ManageTarget $u 'Device' $a2
    XCheck '  a device not handed out: no student link' ($u.Dev.Text -eq $a2 -and -not (XIsOn $u.DevStudent))
} finally { $u.Form.Dispose(); $script:ManUi = $keep }

# ---- from the main window: Manage opens on it
Open-ManageLink 'Device' $a1
XCheck 'in the main window: Manage opens on the device' ($script:ManageOn -and $mh.Tabs.SelectedTab -eq $mh.DevPage -and $mh.Dev.Text -eq $a1)
Open-ManageLink 'Student' $sid
XCheck '  and on the student' ($mh.Tabs.SelectedTab -eq $mh.StuPage -and $mh.StuId -eq $sid)
Exit-ManageMode

# ---- a check-in that sounds like a repair: Log maintenance... on the banner
Write-Host "`n--- check-in to maintenance"
XCheck 'repair words: damaged, not working, battery... (MaintenanceReasonWords)' ((Test-MaintenanceReason 'Damaged (screen, keyboard, case)') -and (Test-MaintenanceReason 'battery or charging problem') -and -not (Test-MaintenanceReason 'Leaving the school') -and -not (Test-MaintenanceReason ''))
Set-ScanMode 'CheckIn' -Quiet
$script:ReasonAnswers.Enqueue('Not working (won''t turn on, software)')
Invoke-Scan $sn[$a1]; Invoke-Scan $sid
$acts = @($script:BannerActions)
XCheck 'the banner: Undo, Send for repair..., Log maintenance...' (($acts | ForEach-Object { $_.Text }) -join ',' -eq 'Undo,Send for repair...,Log maintenance...') (($acts | ForEach-Object { $_.Text }) -join ',')
$script:MaintCall = $null; $realMaint = ${function:Show-MaintenanceDialog}
function Show-MaintenanceDialog { param($Targets, $Owner = $null, [scriptblock]$Test = $null, [string]$Notes = '') $script:MaintCall = @{ Targets = @($Targets); Notes = $Notes }; return 1 }
Invoke-BannerAction 2
XCheck '  Log maintenance... opens it for that device, the reason in the notes' ($script:MaintCall -and $script:MaintCall.Targets[0].AssetId -eq $a1 -and $script:MaintCall.Targets[0].Serial -eq $sn[$a1] -and $script:MaintCall.Notes -eq 'Came back: Not working (won''t turn on, software)') "$($script:MaintCall.Notes)"
${function:Show-MaintenanceDialog} = $realMaint
$n = Show-MaintenanceDialog -Targets @(@{ AssetId = $a1; Serial = $sn[$a1] }) -Owner $form -Notes 'Came back: x' -Test { param($d) $script:MaintNotes = $d.Controls['txtMaintNotes'].Text; [System.Windows.Forms.DialogResult]::Cancel }
XCheck '  the dialog starts with those notes' ($script:MaintNotes -eq 'Came back: x' -and $n -eq 0) $script:MaintNotes

# Another reason, or none: Decommission... as before.
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a3]
Set-ScanMode 'CheckIn' -Quiet
$script:ReasonAnswers.Enqueue('Leaving the school')
Invoke-Scan $sn[$a3]; Invoke-Scan $sid
XCheck 'another reason: Undo, Broken..., Decommission...' ((@($script:BannerActions) | ForEach-Object { $_.Text }) -join ',' -eq 'Undo,Broken...,Decommission...') ((@($script:BannerActions) | ForEach-Object { $_.Text }) -join ',')
Set-ScanMode 'Tag' -Quiet

$script:Roster.Remove($made)
Write-Host "$script:XPass passed, $script:XFail failed"
