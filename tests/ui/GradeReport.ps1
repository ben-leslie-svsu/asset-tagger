# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Reports > Grade report... and Reports > Student device history...
# Sandbox data only: a made-up roster, hand-outs and Google copy. No browser opens.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
Write-Host "`n=== grade report and student history ==="
Set-Content -LiteralPath $script:StudentsPath -Value @(
    'StudentID,Name,Grade,Homeroom,Email',
    '9100001,Ann Lee,05,Smith,',
    '9100002,Ben Ode,05,Smith,',
    '9100003,Cy Day,05,Jones,',
    '9100004,Di Fox,06,Lee,',
    '9100005,Ed Moe,K,Hall,') -Encoding UTF8
Initialize-Students
$hdr = 'AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes'
Set-Content -LiteralPath $script:IssuePath -Value @(
    $hdr,
    'GR9001,GRSN001,9100001,Ann Lee,Issued,2026-09-01T13:00:00Z,tech,',
    'GR9001,GRSN001,9100001,Ann Lee,Returned,2026-10-01T13:00:00Z,tech,cracked screen',
    'GR9002,GRSN002,9100001,Ann Lee,Issued,2026-10-01T13:05:00Z,tech,swap',
    'GR9003,GRSN003,9100002,Ben Ode,Issued,2026-09-01T13:10:00Z,tech,',
    'GR9004,GRSN004,9100004,Di Fox,Issued,2026-09-02T13:00:00Z,tech,',
    'GR9005,GRSN005,9100004,Di Fox,Issued,2026-09-03T13:00:00Z,tech,') -Encoding UTF8
Initialize-Data
# Not in the tag log, so loading skips their hand-outs: set them up as loading would.
foreach ($p in @(@('GR9001', 'GRSN001'), @('GR9002', 'GRSN002'), @('GR9003', 'GRSN003'), @('GR9004', 'GRSN004'), @('GR9005', 'GRSN005'))) { $script:AssignedById[$p[0]] = $p[1] }
foreach ($p in @(@('GR9002', '9100001', 'Ann Lee', '2026-10-01T13:05:00Z'), @('GR9003', '9100002', 'Ben Ode', '2026-09-01T13:10:00Z'), @('GR9004', '9100004', 'Di Fox', '2026-09-02T13:00:00Z'), @('GR9005', '9100004', 'Di Fox', '2026-09-03T13:00:00Z'))) {
    $script:IssuedByAsset[$p[0]] = @{ StudentId = $p[1]; Name = $p[2]; At = $p[3] }
}
$cfgDom = $cfg['StudentEmailDomain']; $cfg['StudentEmailDomain'] = 'example.org'
if (Test-Path -LiteralPath $script:GoogleDevicesPath) { Remove-Item -LiteralPath $script:GoogleDevicesPath }

$r = Get-GradeReport
$g5 = @($r.Grades | Where-Object { $_.Grade -eq '05' })[0]
XCheck 'grades youngest first' ((@($r.Grades | ForEach-Object { $_.Grade }) -join ',') -eq 'K,05,06') (@($r.Grades | ForEach-Object { $_.Grade }) -join ',')
XCheck 'grade 5: 3 students, 2 with a device, 2 devices out' ($g5.Students.Count -eq 3 -and $g5.With -eq 2 -and $g5.Devices -eq 2) "$($g5.Students.Count) $($g5.With) $($g5.Devices)"
$ann = @($g5.Students | Where-Object { $_.Id -eq '9100001' })[0]
XCheck '  a checked-in device is not counted, the swap is' ($ann.Devices.Count -eq 1 -and $ann.Devices[0].AssetId -eq 'GR9002' -and $ann.Devices[0].Serial -eq 'GRSN002')
XCheck 'one grade only' (@((Get-GradeReport -Grades @('06')).Grades).Count -eq 1)

$out = Export-GradeReport -Grades @('05', '06')
$html = Get-Content -LiteralPath $out.Path -Raw
XCheck 'page saved in data\reports' ($out.Path -like "*\reports\grade-report-*.html" -and $out.Students -eq 4 -and $out.With -eq 3 -and $out.Grades -eq 2) "$($out.Path) $($out.Students) $($out.With)"
XCheck '  lists who has no device' ($html -match 'Without a device \(1\)' -and $html -match 'Cy Day')
XCheck '  flags a student with two devices' ($html -match 'Di Fox <span class="warn">\(has 2\)')
XCheck '  no Google columns without a saved copy' ($html -notmatch 'Last signed in' -and $html -match 'no saved copy')
XCheck '  grade K not included' ($html -notmatch 'Ed Moe')
Remove-Item -LiteralPath $out.Path

# Google's saved copy: last user another account on one device.
$cols = $script:GoogleCacheColumns -join ','
Set-Content -LiteralPath $script:GoogleDevicesPath -Value @(
    $cols,
    ('d1,GRSN002,GR9002,,,/x,ACTIVE,m,,,2026-12-01T10:00:00Z,,9100001@example.org,,'),
    ('d2,GRSN003,GR9003,,,/x,ACTIVE,m,,,2026-12-02T10:00:00Z,,9100099@example.org,,')) -Encoding UTF8
$r = Get-GradeReport -Grades @('05')
$d2 = @($r.Students | Where-Object { $_.Id -eq '9100002' })[0].Devices[0]
$d1 = @($r.Students | Where-Object { $_.Id -eq '9100001' })[0].Devices[0]
XCheck 'Google copy: own account is fine' (-not $d1.OtherUser -and $d1.LastUser -eq '9100001@example.org')
XCheck '  another account is flagged' ($d2.OtherUser -and $d2.LastSync -like '2026-12-02*')
$out = Export-GradeReport -Grades @('05') -WithoutDevices $false
$html = Get-Content -LiteralPath $out.Path -Raw
XCheck '  page shows the Google columns and the flag' ($html -match 'Last signed in' -and $html -match 'not this student' -and $html -notmatch 'Without a device')
Remove-Item -LiteralPath $out.Path
$before = (Get-Content -LiteralPath $script:IssuePath -Raw)
XCheck '  nothing changed from Google: issued-to as before' ($script:IssuedByAsset['GR9003'].StudentId -eq '9100002')

# The window.
$res = Show-GradeReportDialog -Owner $form -Test {
    param($d)
    $c = $d.Controls['clbGrades']
    XCheck 'window: a line per grade with counts' ($c.Items.Count -eq 3 -and "$($c.Items[1])" -like 'Grade 5*3 students, 1 without a device') "$($c.Items[1])"
    $c.SetItemChecked(2, $true)
    [System.Windows.Forms.DialogResult]::OK
}
XCheck '  makes the page for the ticked grade' ($res -and $res.Students -eq 1 -and $res.Grades -eq 1 -and $lblStatus.Text -eq 'GRADE REPORT') "$($lblStatus.Text)"
if ($res) { Remove-Item -LiteralPath $res.Path }
$res = Show-GradeReportDialog -Owner $form -Test { [System.Windows.Forms.DialogResult]::OK }
XCheck '  nothing ticked: says so' ($null -eq $res -and $lblStatus.Text -eq 'NO GRADE TICKED')

# Student device history.
$h = @(Get-StudentDeviceHistory '9100001')
XCheck 'history: newest first, with the check-in' ($h.Count -eq 2 -and $h[0].AssetId -eq 'GR9002' -and $h[0].Now -and $h[1].AssetId -eq 'GR9001' -and $h[1].In -like '2026-10-01*' -and $h[1].Note -match 'cracked' -and -not $h[1].Now) (($h | ForEach-Object { "$($_.AssetId)/$($_.Now)" }) -join ',')
XCheck '  a student with none' (@(Get-StudentDeviceHistory '9100005').Count -eq 0)
$res = Show-StudentHistoryDialog -Owner $form -Test {
    param($d)
    $d.Controls['txtStudentId'].Text = '9100001'
    XCheck '  window names the student as typed' ($d.Controls['lblWho'].Text -eq 'Ann Lee')
    [System.Windows.Forms.DialogResult]::OK
}
$html = if ($res) { Get-Content -LiteralPath $res.Path -Raw } else { '' }
XCheck '  page: both devices, the current one marked' ($res.Count -eq 2 -and $res.Now -eq 1 -and $html -match 'Has it now' -and $html -match 'GR9001' -and $lblStatus.Text -eq 'STUDENT HISTORY') "$($lblStatus.Text)"
if ($res) { Remove-Item -LiteralPath $res.Path }
XCheck 'reports never write the records' ((Get-Content -LiteralPath $script:IssuePath -Raw) -eq $before)

$items = @($mnuReports.DropDownItems | ForEach-Object { $_.Text })
$i = [array]::IndexOf($items, 'Grade report...')
XCheck 'Reports menu: Grade report..., then Student device history..., after Today''s hand-outs' ($i -gt 0 -and $items[$i - 1] -like "Today's hand-outs*" -and $items[$i + 1] -eq 'Student device history...') ($items -join '|')

$cfg['StudentEmailDomain'] = $cfgDom
Remove-Item -LiteralPath $script:GoogleDevicesPath
Write-Host "$script:XPass passed, $script:XFail failed"
