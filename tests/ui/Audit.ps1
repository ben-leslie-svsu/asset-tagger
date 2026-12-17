# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Audit devices, Log maintenance, the touch history and the Maintenance and
# touches report. Sandbox data only; nothing reaches Google: Invoke-GoogleRequest
# is replaced below. No student names or IDs are printed; "last users" are made up.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XClick($b) { $m = [System.Windows.Forms.Button].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance'); [void]$m.Invoke($b, @([EventArgs]::Empty)) }
Write-Host "`n=== Audit, maintenance, touches ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) } | Select-Object -First 4)
$st = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object | Select-Object -First 1)
XCheck 'four free tagged devices and a student' ($free.Count -eq 4 -and $st.Count -eq 1) "$($free.Count)"
$a1, $a2, $a3, $a4 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
$cfg['StudentEmailDomain'] = 'example.org'

$dir = Split-Path -Parent $script:AssignPath
$cf = Join-Path $dir 'client_secret_test.json'
Set-Content -LiteralPath $cf -Value '{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test-secret","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","redirect_uris":["http://localhost"]}}' -Encoding UTF8
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@example.org' -Scope 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/admin.directory.device.chromeos'
$script:GoogleAccess = @{ Token = 'AT'; Expires = [DateTime]::UtcNow.AddHours(1) }

$now = [DateTime]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
$old = [DateTime]::UtcNow.AddDays(-60).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
function New-FakeDev($id, $serial, $status, $asset, $sync, $aue, $users, $ranges) {
    [pscustomobject]@{ deviceId = $id; serialNumber = $serial; status = $status; model = 'Test Chromebook'; orgUnitPath = '/Test/Students/Grade 3'
        annotatedAssetId = $asset; annotatedLocation = ''; annotatedUser = ''; lastSync = $sync; lastEnrollmentTime = $sync; osVersion = '131.0.1'; autoUpdateThrough = $aue
        notes = ''; recentUsers = $users; activeTimeRanges = $ranges }
}
$script:FakeDevs = [ordered]@{
    d1 = New-FakeDev 'd1' $sn[$a1] 'ACTIVE' $a1 $now '2030-06-01' @() @([pscustomobject]@{ date = '2026-12-01'; activeTime = 9000 })
    d2 = New-FakeDev 'd2' $sn[$a2] 'DISABLED' 'X-1' $now '2030-06-01' @() @()
    d3 = New-FakeDev 'd3' $sn[$a3] 'ACTIVE' $a3 $old '2024-06-01' @() @()
    d4 = New-FakeDev 'd4' $sn[$a4] 'DISABLED' $a4 $now '2030-06-01' @([pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = 'made-up-9@example.org' }) @()
}
$script:Calls = New-Object System.Collections.ArrayList
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:Calls.Add(@{ Method = $Method; Uri = $Uri; Body = $Body })
    if ($Uri -like '*/token') { return [pscustomobject]@{ access_token = 'AT'; expires_in = 3599 } }
    if ($Method -ne 'Get') { throw "An audit only reads: $Method $Uri" }
    if ($Uri -match '/devices/chromeos/([^/?:]+)\?') { return $script:FakeDevs[$Matches[1]] }
    if ($Uri -like '*/devices/chromeos?*') {
        $q = [Uri]::UnescapeDataString(([regex]::Match($Uri, '[?&]query=([^&]*)')).Groups[1].Value)
        if ($q -like 'asset_id:*') { $x = $q.Substring(9); return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.annotatedAssetId -eq $x }) } }
        $s = $q -replace '^id:', ''
        return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.serialNumber -eq $s }) }
    }
    throw "unexpected call $Method $Uri"
}

Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $st[0]; Invoke-Scan $sn[$a4]
XCheck 'one device handed out to work with' ($script:IssuedByAsset.ContainsKey($a4))
Set-ScanMode 'Tag' -Quiet
if (Test-Path -LiteralPath $script:MaintenancePath) { Remove-Item -LiteralPath $script:MaintenancePath }
if (Test-Path -LiteralPath $script:AuditsDir) { Remove-Item -LiteralPath $script:AuditsDir -Recurse }
function Get-CoreHash { (@($script:AssignPath, $script:IssuePath, $script:ConditionPath, $script:CartsPath, $script:GoogleChangesPath) | ForEach-Object { if (Test-Path -LiteralPath $_) { (Get-FileHash -LiteralPath $_).Hash } else { '-' } }) -join '+' }
$recordsBefore = Get-CoreHash

Write-Host "`n--- the audit window"
Show-AuditWindow -Test {
    param($u)
    $null = $u.Dialog.Handle; $null = $u.List.Handle
    $top = @($u.Dialog.Controls)
    $hit = @(for ($i = 0; $i -lt $top.Count; $i++) { for ($k = $i + 1; $k -lt $top.Count; $k++) { if ($top[$i].Bounds.IntersectsWith($top[$k].Bounds)) { "$($top[$i].Name) x $($top[$k].Name)" } } })
    XCheck 'the window lays out (nothing overlaps)' (-not $hit.Count) ($hit -join '; ')
    $u.Scan.Text = $a1; & $u.DoAdd
    XCheck 'a scan: what it is, in the result line' ($u.Result.Text -like "$a1 $($sn[$a1]): Available, ACTIVE*") $u.Result.Text
    $u.Scan.Text = "$($sn[$a2])`r`n$a3 $a4 ZZNOTHERE1"; & $u.DoAdd
    $u.Scan.Text = $sn[$a1]; & $u.DoAdd
    XCheck 'a pasted list; a repeat left out' ($u.Rows.Count -eq 5 -and $u.Result.Text -like "*Already scanned: $($sn[$a1])*") "$($u.Rows.Count) $($u.Result.Text)"
    $c = @{}; foreach ($it in $u.List.Items) { $c[$it.Tag.Target.Input] = @($it.SubItems | ForEach-Object { $_.Text }) }
    $r1 = $c[$a1]
    XCheck 'columns: assigned, status, OS, last used, sync, OU; clean device not flagged' ($r1[2] -eq 'Available' -and $r1[3] -eq 'ACTIVE' -and $r1[4] -eq '131.0.1' -and $r1[5] -eq '2026-12-01' -and $r1[7] -and $r1[8] -eq 'Grade 3' -and $r1[9] -eq '') ($r1 -join ' | ')
    XCheck 'flag: another asset ID in Google' ($c[$sn[$a2]][9] -like "*Google has asset ID X-1*") ($c[$sn[$a2]] -join ' | ')
    XCheck 'flags: no sync for 60 days, updates ended' ($c[$a3][9] -like '*No sync for 60 days*' -and $c[$a3][9] -like '*Updates ended 2024-06*') $c[$a3][9]
    $f4 = $c[$a4][9]
    XCheck 'flags: handed out but disabled, last used by someone else' ($f4 -like '*Handed out here, but DISABLED in Google*' -and $f4 -like '*Last used by someone else*' -and $c[$a4][2] -like "*($($st[0]))" -and $c[$a4][6] -eq 'made-up-9@example.org') $f4
    XCheck 'flags: not tagged, not in Google' ($c['ZZNOTHERE1'][3] -eq 'NOT FOUND' -and $c['ZZNOTHERE1'][9] -like 'Not tagged here; Not in Google*')
    XCheck 'flagged rows amber; the count says so' (@($u.List.Items | Where-Object { $_.BackColor.ToArgb() -eq [System.Drawing.Color]::FromArgb(255, 243, 205).ToArgb() }).Count -eq 4 -and $u.Count.Text -like '5 scanned, 4 flagged.*') $u.Count.Text
    XClick $u.Flagged
    XCheck 'Show flagged only' ($u.List.Items.Count -eq 4 -and $u.Flagged.Text -eq 'Show all')
    XClick $u.Flagged
    $lines = @(Get-Content -LiteralPath $u.File)
    XCheck 'saved as it goes in data\audits\' ($u.File -like "$($script:AuditsDir)\audit-*.csv" -and $lines.Count -eq 6 -and $lines[0] -like 'ScannedUtc,Operator,AssetID,Serial,StudentID,*Flags,LabelCheck') "$($lines.Count)"
    $zzLine = @(Import-Csv -LiteralPath $u.File | Where-Object { $_.Serial -eq 'ZZNOTHERE1' })
    XCheck '  a device not in Google: every column in its place' ($zzLine.Count -eq 1 -and $zzLine[0].GoogleStatus -eq 'NOT FOUND' -and $zzLine[0].OU -eq '' -and $zzLine[0].Flags -eq 'Not tagged here; Not in Google') "$($zzLine[0].Flags)"
    $aud = @(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.Type -eq 'Audited' })
    XCheck '  each scan a touch (Audited)' ($aud.Count -eq 5) "$($aud.Count)"
    $pg = Export-AuditPage $u.Rows
    $html = Get-Content -LiteralPath $pg.Path -Raw
    XCheck 'Open as a page: every row, flagged ones marked' ($pg.Count -eq 5 -and $pg.Flagged -eq 4 -and ([regex]::Matches($html, '<tr class="flag">')).Count -eq 4 -and $html -match 'DISABLED 2') "$($pg.Count) $($pg.Flagged)"
    Remove-Item -LiteralPath $pg.Path
    foreach ($it in $u.List.Items) { $it.Selected = ($it.Tag.Target.Input -eq 'ZZNOTHERE1') }
    XClick $u.Remove
    XCheck 'Remove' ($u.Rows.Count -eq 4)

    # Expected devices: a Google OU (from a made-up saved copy), a homeroom, a grade.
    $wasCopy = $script:GoogleDevicesPath
    $script:GoogleDevicesPath = Join-Path $dir 'google-devices-audit-test.csv'
    $gl = New-Object System.Collections.ArrayList
    [void]$gl.Add(($script:GoogleCacheColumns -join ','))
    foreach ($g in @(@{ Serial = $sn[$a1]; OU = '/Test/Students/Grade 3'; Status = 'ACTIVE' }, @{ Serial = 'ZZMISS1'; AssetId = 'G-9001'; OU = '/Test/Students/Grade 3/Sub'; Status = 'ACTIVE' },
                     @{ Serial = 'ZZOTHER1'; OU = '/Test/Staff'; Status = 'ACTIVE' }, @{ Serial = 'ZZGONE1'; OU = '/Test/Old'; Status = 'DEPROVISIONED' })) {
        [void]$gl.Add((($script:GoogleCacheColumns | ForEach-Object { ConvertTo-CsvField ([string]$g[$_]) }) -join ','))
    }
    Set-Content -LiteralPath $script:GoogleDevicesPath -Value @($gl) -Encoding UTF8
    $script:WorkspaceIndex = $null
    $hadInfo = [bool]$script:RosterInfo
    if (-not $script:RosterInfo) { $script:RosterInfo = @{} }
    $oldInfo = $script:RosterInfo[$st[0]]
    $script:RosterInfo[$st[0]] = @{ Grade = '03'; Homeroom = 'ZZ-Test-HR'; Email = ''; Ou = '' }
    $ous = @(Get-AuditExpectedChoices 'OU')
    XCheck 'expected: OUs to pick, parents too, not deprovisioned-only ones' (($ous -contains '/Test') -and ($ous -contains '/Test/Students') -and ($ous -contains '/Test/Students/Grade 3/Sub') -and -not ($ous -contains '/Test/Old')) ($ous -join ', ')
    XCheck '  homerooms and grades from the roster' ((@(Get-AuditExpectedChoices 'Homeroom') -contains 'ZZ-Test-HR') -and (@(Get-AuditExpectedChoices 'Grade') -contains '3'))
    function Read-AuditExpected { param($Owner = $null, $Current = $null) $script:ExpectAsked = $true; return $script:ExpectAnswer }
    $script:ExpectAnswer = @{ Kind = 'OU'; Value = '/Test/Students' }
    XClick $u.Expect
    $its = @($u.List.Items); $m = $its[-1]
    XCheck 'an OU: sub-OUs in, the missing one a grey row at the end' (@($u.Expected.Items).Count -eq 2 -and $its.Count -eq 5 -and $m.SubItems[1].Text -eq 'ZZMISS1' -and $m.SubItems[3].Text -eq 'MISSING' -and $m.SubItems[9].Text -eq 'Missing: not scanned' -and $m.SubItems[2].Text -eq 'Not tagged here' -and $m.ForeColor.R -eq 110) (@($m.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    XCheck '  the count: expected, scanned, missing' ($u.Count.Text -eq 'Expected 2: 1 scanned, 1 missing; 3 flagged.') $u.Count.Text
    XCheck '  said in the result line' ($u.Result.Text -like 'Expecting 2 devices (OU /Test/Students): 1 not scanned yet*') $u.Result.Text
    XClick $u.Flagged
    XCheck '  shown with flagged only' (@($u.List.Items | Where-Object { $_.Tag.Missing }).Count -eq 1)
    XClick $u.Flagged
    XCheck '  a scan of it (asset ID or serial) takes it off' (-not @(Get-AuditMissing $u.Expected @(@{ Target = @{ Input = 'g-9001'; AssetId = ''; Serial = '' } }) | Where-Object { $_.Serial -eq 'ZZMISS1' }).Count -and @(Get-AuditMissing $u.Expected @()).Count -eq 2)
    $pg = Export-AuditPage $u.Rows -Missing $u.MissingRows -Expected $u.Expected.Label
    $html = Get-Content -LiteralPath $pg.Path -Raw
    XCheck '  the page has a Missing section' ($pg.Missing -eq 1 -and $html -match 'Missing: expected \(OU /Test/Students\), not scanned - 1' -and $html -match 'ZZMISS1') "$($pg.Missing)"
    Remove-Item -LiteralPath $pg.Path
    $script:ExpectAnswer = @{ Kind = 'Homeroom'; Value = 'ZZ-Test-HR' }
    XClick $u.Expect
    XCheck 'a homeroom: the devices handed out to it' (@($u.Expected.Items).Count -eq 1 -and $u.Expected.Items[0].AssetId -eq $a4 -and $u.Count.Text -eq 'Expected 1: 1 scanned, 0 missing; 3 flagged.') $u.Count.Text
    $script:ExpectAnswer = @{ Kind = 'Grade'; Value = '03' }
    XClick $u.Expect
    XCheck 'a grade (03 is 3)' ($u.Expected.Label -eq 'grade 3' -and @($u.Expected.Items | Where-Object { $_.AssetId -eq $a4 }).Count -eq 1) $u.Expected.Label
    $script:ExpectAnswer = $null
    XClick $u.Expect
    XCheck '  Cancel: unchanged' ($u.Expected.Label -eq 'grade 3')
    $script:ExpectAnswer = @{ Clear = $true }
    XClick $u.Expect
    XCheck '  Clear: no expected, no missing rows' (-not $u.Expected -and $u.List.Items.Count -eq 4 -and $u.Count.Text -like '4 scanned*') $u.Count.Text
    if ($hadInfo) { if ($oldInfo) { $script:RosterInfo[$st[0]] = $oldInfo } else { $script:RosterInfo.Remove($st[0]) } } else { $script:RosterInfo = $null }
    Remove-Item -LiteralPath $script:GoogleDevicesPath -ErrorAction SilentlyContinue
    $script:GoogleDevicesPath = $wasCopy; $script:WorkspaceIndex = $null
    $f0 = $u.File
    Start-Sleep -Milliseconds 1100
    XClick $u.New
    XCheck 'New audit: empty, a new file' ($u.Rows.Count -eq 0 -and $u.File -ne $f0 -and $u.List.Items.Count -eq 0)

    # Open saved...: the list of audits, then one as it was.
    $saved = @(Get-SavedAudits)
    XCheck 'saved audits listed: devices, flagged, who' ($saved.Count -eq 1 -and $saved[0].Path -eq $f0 -and $saved[0].Devices -eq 5 -and $saved[0].Flagged -eq 4 -and $saved[0].By -eq $env:USERNAME) "$($saved.Count) $($saved[0].Devices) $($saved[0].Flagged)"
    $pick = Show-SavedAuditPicker -Owner $u.Dialog -Test {
        param($d)
        $lv = $d.Controls['lvSavedAudits']
        XCheck '  picker: one line per audit, newest picked' ($lv.Items.Count -eq 1 -and $lv.Items[0].Selected -and $lv.Items[0].SubItems[1].Text -eq '5' -and $lv.Items[0].SubItems[2].Text -eq '4')
        [System.Windows.Forms.DialogResult]::OK
    }
    XCheck '  Open gives that audit' ($pick -eq $f0) $pick
    XCheck '  Cancel gives nothing' ((Show-SavedAuditPicker -Owner $u.Dialog -Test { [System.Windows.Forms.DialogResult]::Cancel }) -eq '')
    $touches0 = @(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.Type -eq 'Audited' }).Count
    & $u.DoLoad $pick
    $c = @{}; foreach ($it in $u.List.Items) { $c[$it.Tag.Target.Input] = @($it.SubItems | ForEach-Object { $_.Text }) }
    XCheck 'opened: every device in it, as it was' ($u.Rows.Count -eq 5 -and $u.File -eq $f0 -and $c[$a3][9] -like '*No sync for 60 days*' -and $c[$a1][3] -eq 'ACTIVE' -and $c[$a1][4] -eq '131.0.1' -and $c[$a4][2] -like "*($($st[0]))" -and $c[$a4][6] -eq 'made-up-9@example.org' -and $u.Result.Text -like 'Opened the audit from *5 devices*') "$($u.Rows.Count) | $($u.Result.Text)"
    XCheck '  not found stays not found; flagged count the same' ($c['ZZNOTHERE1'][3] -eq 'NOT FOUND' -and $u.Count.Text -like '5 scanned, 4 flagged*') $u.Count.Text
    XCheck '  opening is not a touch' (@(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.Type -eq 'Audited' }).Count -eq $touches0)
    $script:FakeDevs['d3'].lastSync = $now
    & $u.DoAgain
    $c3 = @($u.List.Items | Where-Object { $_.Tag.Target.Input -eq $a3 })[0]
    XCheck 'Look up again: fresh from Google, not a touch, file unchanged' ($c3.SubItems[9].Text -notlike '*No sync*' -and @(Get-Content -LiteralPath $f0).Count -eq 6 -and @(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.Type -eq 'Audited' }).Count -eq $touches0 -and $u.Result.Text -like 'Looked up 5 again*') $u.Result.Text
    $script:FakeDevs['d5'] = New-FakeDev 'd5' 'ZZLATE1' 'ACTIVE' '' $now '2030-06-01' @() @()
    $u.Scan.Text = 'ZZLATE1'; & $u.DoAdd
    XCheck 'a scan after opening goes in that audit' ($u.Rows.Count -eq 6 -and @(Get-Content -LiteralPath $f0).Count -eq 7) "$(@(Get-Content -LiteralPath $f0).Count)"
}
XCheck 'an audit changes no record (only adds Audited touches) and sends nothing' ((Get-CoreHash) -eq $recordsBefore -and -not @($script:Calls | Where-Object { $_.Method -ne 'Get' -and $_.Uri -notlike '*/token' }).Count)

Write-Host "`n--- maintenance and touches"
$n = Show-MaintenanceDialog -Targets @(@{ AssetId = $a1; Serial = $sn[$a1] }) -Owner $form -Test {
    param($d)
    $cbo = $d.Controls['cboMaintType']
    XCheck 'maintenance window: the types' ($cbo.Items.Count -eq $script:DefaultMaintenanceTypes.Count -and "$($cbo.Items[0])" -eq 'Cleaned')
    $cbo.SelectedItem = 'Screen replaced'
    $d.Controls['txtMaintNotes'].Text = "Ticket 55`r`nnew panel"
    [System.Windows.Forms.DialogResult]::OK
}
$m = @(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.Type -ne 'Audited' })
XCheck 'logged: type, notes on one line, who, the device' ($n -eq 1 -and $m.Count -eq 1 -and $m[0].AssetID -eq $a1 -and $m[0].Serial -eq $sn[$a1] -and $m[0].Type -eq 'Screen replaced' -and $m[0].Notes -eq 'Ticket 55 new panel' -and $m[0].Operator -eq $env:USERNAME -and $lblStatus.Text -eq 'MAINTENANCE LOGGED')
$n = Show-MaintenanceDialog -Targets @(@{ AssetId = $a2; Serial = $sn[$a2] }, @{ AssetId = $a3; Serial = $sn[$a3] }) -Owner $form -Test { [System.Windows.Forms.DialogResult]::OK }
XCheck 'several at once: one line each' ($n -eq 2 -and @(Import-Csv -LiteralPath $script:MaintenancePath | Where-Object { $_.Type -eq 'Cleaned' }).Count -eq 2)
$n = Show-MaintenanceDialog -Targets @(@{ AssetId = $a1; Serial = $sn[$a1] }) -Owner $form -Test { [System.Windows.Forms.DialogResult]::Cancel }
XCheck 'cancel: nothing logged' ($n -eq 0)
$cfg['MaintenanceTypes'] = @('Wiped', 'Stickered')
XCheck 'MaintenanceTypes in config.json replaces the list' ((@(Get-MaintenanceTypes) -join ',') -eq 'Wiped,Stickered')
$cfg.Remove('MaintenanceTypes')

$t4 = @(Get-TouchRows -AssetId $a4 -Serial $sn[$a4])
XCheck 'touches: tagging, the hand-out and the audit, newest first' ((@($t4 | ForEach-Object { $_.Kind }) -contains 'Tagging') -and (@($t4 | ForEach-Object { $_.Kind }) -contains 'Hand-out') -and (@($t4 | Where-Object { $_.When -eq $t4[0].When } | ForEach-Object { $_.Kind }) -contains 'Audit') -and [string]::CompareOrdinal($t4[0].When, $t4[-1].When) -ge 0) (@($t4 | ForEach-Object { "$($_.Kind)@$($_.When)" }) -join ',')
XCheck '  no student names, the ID only' (@($t4 | Where-Object { $_.What -like 'Handed out to *' -and $_.What -ne "Handed out to $($st[0])" }).Count -eq 0)
$s1 = Get-TouchSummary $a1 $sn[$a1]
XCheck 'touch summary: count and last maintenance' ($s1.Maintenance -eq 1 -and $s1.LastMaintenance.What -eq 'Screen replaced' -and $s1.Count -ge 3) "$($s1.Count) $($s1.Maintenance)"
$hp = Export-DeviceTouchHistory -AssetId $a1 -Serial $sn[$a1]
$html = Get-Content -LiteralPath $hp.Path -Raw
XCheck 'touch history page' ($hp.Path -like '*\reports\touches-*.html' -and $html -match 'Screen replaced' -and $html -match 'Ticket 55' -and $html -match '1 of them maintenance') $hp.Path
Remove-Item -LiteralPath $hp.Path
# A Google change with two rows (status, then notes) is one touch.
$gl = 'TimestampUtc,AssetID,Serial,DeviceID,Field,Before,After,Result,Operator'
if (-not (Test-Path -LiteralPath $script:GoogleChangesPath)) { Set-Content -LiteralPath $script:GoogleChangesPath -Value $gl -Encoding UTF8 }
Add-Content -LiteralPath $script:GoogleChangesPath -Value @("2026-12-10T10:00:00Z,$a2,$($sn[$a2]),d2,Status,ACTIVE,DISABLED,sent,tech2", "2026-12-10T10:00:00Z,$a2,$($sn[$a2]),d2,Notes,,x,sent,tech2") -Encoding UTF8
$g2 = @(Get-TouchRows -AssetId $a2 | Where-Object { $_.Kind -eq 'Google' })
XCheck 'a Google action with two rows: one touch' ($g2.Count -eq 1 -and $g2[0].What -eq 'Google: status DISABLED, notes' -and $g2[0].By -eq 'tech2') (@($g2 | ForEach-Object { $_.What }) -join ' / ')

$rep = Show-TouchReportDialog -Owner $form -Test { [System.Windows.Forms.DialogResult]::OK }
$html = if ($rep) { Get-Content -LiteralPath $rep.Path -Raw } else { '' }
XCheck 'Maintenance and touches report: last 30 days by default' ($rep -and $rep.Maintenance -eq 3 -and $html -match [regex]::Escape($env:USERNAME) -and $html -match 'Screen replaced' -and $html -match 'Most touched devices' -and $lblStatus.Text -eq 'MAINTENANCE AND TOUCHES') "$($rep.Maintenance)"
if ($rep) { Remove-Item -LiteralPath $rep.Path }
$old = Export-TouchReport -From (Get-Date '2020-01-01') -To (Get-Date '2020-01-31')
XCheck '  dates with nothing: says so' ($old.Touches -eq 0 -and (Get-Content -LiteralPath $old.Path -Raw) -match 'Nothing recorded in these dates')
Remove-Item -LiteralPath $old.Path

Write-Host "`n--- where they open"
$items = @(Get-ReportCatalog | ForEach-Object { $_.Key })
XCheck 'Manage > Reports: Audit devices and Maintenance and touches under Work log' ((Get-ReportCatalog)[(Get-ReportIndex 'Audits')].Group -eq 'Work log' -and (Get-ReportCatalog)[(Get-ReportIndex 'Touches')].Group -eq 'Work log') ($items -join '|')
$cm = @($cmPool.Items | ForEach-Object { $_.Text })
XCheck 'right-click a device: Log maintenance..., Touch history' ($cm -contains 'Log maintenance...' -and $cm -contains 'Touch history')
XCheck 'maintenance.csv is backed up' (@(Get-BackupFiles) -contains $script:MaintenancePath)
$mh = Initialize-ManageHost
XCheck 'Manage: Audit... button on the tab bar, left of Recycle' ($mh.AuditAll.Text -eq 'Audit...' -and $mh.AuditAll.Parent -eq $mh.TabStrip -and $mh.AuditAll.Right -lt $mh.Recycle.Left)
$u = New-ManageWindow -Device $a1
XCheck 'Manage > Device: Log maintenance... and Touch history buttons' ($u.DevMaint.Text -eq 'Log maintenance...' -and $u.DevTouches.Text -eq 'Touch history')
$tx = Get-ManageStationText (Resolve-ManageTarget $a1)
XCheck 'Manage > Device: touches and the last maintenance in the station side' ($tx -match 'Touches:\s+\d+' -and $tx -match 'Maintenance: 1, last Screen replaced') $tx
$u.Form.Dispose()

Write-Host "`n--- Check labels ---"
$lc = Get-LabelCheckRow (Resolve-LabelScan $a1) $sn[$a1]
XCheck 'label and sticker agree: OK, no wrong-label flag' ($lc -and $lc.LabelCheck -eq 'OK' -and -not @($lc.Flags | Where-Object { $_ -like 'Wrong label*' }).Count -and $lc.Target.AssetId -eq $a1) "$($lc.LabelCheck)"
$lc = Get-LabelCheckRow (Resolve-LabelScan $a2) $sn[$a3]
XCheck 'label on the wrong device: flagged, the row is the device in hand' ($lc -and $lc.LabelCheck -eq "WRONG ($a2)" -and $lc.Target.AssetId -eq $a3 -and @($lc.Flags)[0] -eq "Wrong label: $a2 belongs to serial $($sn[$a2]); this device is $a3") (@($lc.Flags) -join ' | ')
XCheck '  the device in hand''s Google record is shown' ($lc.Device -and [string]$lc.Device.Serial -eq $sn[$a3])
$lc = Get-LabelCheckRow (Resolve-LabelScan $a1) 'PARTNO9988'
XCheck 'a sticker barcode nobody knows (part number): no row' ($null -eq $lc)
XCheck 'an untagged first scan has no label to check' (-not (Resolve-LabelScan 'ZZNOTHERE7').Ok)
XCheck 'an asset ID is told apart from a serial' ((Test-AssetTagScan $a1) -and -not (Test-AssetTagScan $sn[$a1]))

Show-AuditWindow -Test {
    param($u)
    XClick $u.New
    $u.Labels.Checked = $true
    XCheck 'window: Check labels box, Close is the Esc button' ($u.Labels.Text -like 'Check labels*' -and $u.Dialog.CancelButton -eq $u.Close)
    $u.Scan.Text = 'ZZNOTHERE7'; & $u.DoAdd
    XCheck '  untagged first scan: nothing waits, nothing added' (-not $u.WaitLabel -and $u.Rows.Count -eq 0 -and $u.Result.Text -match 'no label to check') $u.Result.Text
    $u.Scan.Text = $a2; & $u.DoAdd
    XCheck '  tag scanned: waits for the sticker, Esc no longer closes' ($u.WaitLabel.AssetId -eq $a2 -and $null -eq $u.Dialog.CancelButton -and $u.Result.Text -match 'sticker') $u.Result.Text
    $u.Scan.Text = $a3; & $u.DoAdd
    XCheck '  another asset tag as the sticker: refused, still waiting' ($u.WaitLabel.AssetId -eq $a2 -and $u.Rows.Count -eq 0 -and $u.Result.Text -match 'is an asset tag') $u.Result.Text
    $u.Scan.Text = 'PARTNO9988'; & $u.DoAdd
    XCheck '  unknown sticker barcode: refused, still waiting' ($u.WaitLabel.AssetId -eq $a2 -and $u.Rows.Count -eq 0 -and $u.Result.Text -match 'S/N barcode') $u.Result.Text
    $u.Scan.Text = $sn[$a3]; & $u.DoAdd
    XCheck '  wrong sticker: WRONG LABEL row added, Esc closes again' ($u.Rows.Count -eq 1 -and -not $u.WaitLabel -and $u.Dialog.CancelButton -eq $u.Close -and $u.Result.Text -like 'WRONG LABEL*' -and $u.List.Items[0].BackColor.ToArgb() -ne [System.Drawing.Color]::White.ToArgb()) $u.Result.Text
    $u.Scan.Text = "$a1 $($sn[$a1])"; & $u.DoAdd
    XCheck '  tag and sticker in one go: matches' ($u.Rows.Count -eq 2 -and $u.Rows[1].LabelCheck -eq 'OK' -and $u.Result.Text -match 'label matches') $u.Result.Text
    $u.Scan.Text = $a4; & $u.DoAdd
    & $u.SetWait $null
    XCheck '  a dropped label: nothing waits, Esc closes again' (-not $u.WaitLabel -and $u.Dialog.CancelButton -eq $u.Close -and $u.Rows.Count -eq 2)
    $saved = @(Import-Csv -LiteralPath $u.File)
    XCheck '  saved with a LabelCheck column' ($saved.Count -eq 2 -and $saved[0].LabelCheck -eq "WRONG ($a2)" -and $saved[1].LabelCheck -eq 'OK' -and $saved[0].Flags -like 'Wrong label*') "$($saved[0].LabelCheck)"
    $back = @(Read-AuditFile $u.File)
    XCheck '  read back with the label check' ($back[0].LabelCheck -eq "WRONG ($a2)" -and $back[0].LabelFlag -like "Wrong label: $a2*" -and $back[1].LabelCheck -eq 'OK') "$($back[0].LabelFlag)"
    & $u.DoAgain
    XCheck '  Look up again keeps the wrong-label flag' (@($u.Rows[0].Flags)[0] -like "Wrong label: $a2*" -and $u.Rows[0].LabelCheck -eq "WRONG ($a2)" -and $u.Rows[1].LabelCheck -eq 'OK') (@($u.Rows[0].Flags) -join ' | ')
    $pg = Export-AuditPage $u.Rows
    XCheck '  the page counts the labels checked' ((Get-Content -LiteralPath $pg.Path -Raw) -match 'Labels checked: 2, 1 wrong\.')
    Remove-Item -LiteralPath $pg.Path -ErrorAction SilentlyContinue
    $u.Labels.Checked = $false
    $u.Scan.Text = $sn[$a4]; & $u.DoAdd
    XCheck '  box off: one scan per device again' ($u.Rows.Count -eq 3 -and -not "$($u.Rows[2].LabelCheck)")
}

Write-Host "`n--- a Chromebook Google has, not at this station: added by the audit"
$script:FakeDevs['d5'] = New-FakeDev 'd5' 'ZZGOOGLE5' 'ACTIVE' 'ZZG-5' $now '2030-06-01' @() @()
$rq = Get-AuditRow 'ZZGOOGLE5'
XCheck 'without -AddFromGoogle: only looked up' (-not $script:AssignedBySerial.ContainsKey('ZZGOOGLE5') -and -not $rq.AddedFromGoogle)
$r5 = Get-AuditRow 'ZZGOOGLE5' -AddFromGoogle
XCheck 'scanned by serial: added, Available, flagged' ($script:AssignedBySerial['ZZGOOGLE5'] -eq 'ZZG-5' -and $r5.Target.Tagged -and $r5.AddedFromGoogle -and @($r5.Flags) -contains 'Added to the station from Google' -and -not (@($r5.Flags) -contains 'Not tagged here') -and -not $script:IssuedByAsset.ContainsKey('ZZG-5')) "$(@($r5.Flags) -join '; ')"
$r5b = Get-AuditRow 'ZZG-5' -AddFromGoogle
XCheck 'scanned again: already here, not added twice' (-not $r5b.AddedFromGoogle -and @(Get-Content -LiteralPath $script:AssignPath | Where-Object { $_ -like '*ZZGOOGLE5*' }).Count -eq 1)
$script:FakeDevs['d6'] = New-FakeDev 'd6' 'ZZGOOGLE6' 'ACTIVE' $a1 $now '2030-06-01' @() @()
$r6 = Get-AuditRow 'ZZGOOGLE6' -AddFromGoogle
XCheck 'an asset ID the station uses for another serial: not added' (-not $r6.AddedFromGoogle -and -not $script:AssignedBySerial.ContainsKey('ZZGOOGLE6'))

Remove-Item -LiteralPath $cf -ErrorAction SilentlyContinue
Write-Host "$script:XPass passed, $script:XFail failed"
