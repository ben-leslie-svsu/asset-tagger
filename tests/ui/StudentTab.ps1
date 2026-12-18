# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Manage > Student: find a student by name or ID, their devices now and
# before, and Chromebooks Google's saved list has them as last user of. The
# saved Google list is made up in memory. No names or IDs are printed: the
# searches are built from a roster name, and only counts are reported.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Manage > Student ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 4)
# A made-up student, added to the roster in memory, shaped like the others' IDs.
$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$made = if ($base -match '^\d+$') { '9' * $base.Length } else { "$($base)ZZ9" }
$script:Roster[$made] = 'Quillon Marbleworth'
$st = @($made)
XCheck 'four free devices and a made-up student' ($free.Count -eq 4 -and -not @(Get-StudentDevices $made).Count)
$a1, $a2, $a3, $a4 = $free
$sid = [string]$st[0]
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
$cfg['StudentEmailDomain'] = 'example.org'
$mail = Get-StudentMailGuess $sid

# $a1 out and back, then $a2 out: one before, one now.
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a1]
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $sn[$a1]; Invoke-Scan $sid
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $sid; Invoke-Scan $sn[$a2]
Set-ScanMode 'Tag' -Quiet
XCheck 'the student has one device now' (@(Get-StudentDevices $sid).Count -eq 1 -and (Get-StudentDevices $sid) -eq $a2)

# Google's saved list, made up: $a3 and an untagged serial last used by the
# student, $a4 by someone else.
$now = [DateTime]::UtcNow
$script:FakeCache = @{ At = (Get-Date).AddHours(-3); Devices = @(
    [pscustomobject]@{ Serial = $sn[$a3]; AssetId = $a3; LastUser = $mail; LastSync = $now.AddHours(-5).ToString('yyyy-MM-ddTHH:mm:ss.000Z'); OU = '/Test' },
    [pscustomobject]@{ Serial = 'ZZFAKE00123'; AssetId = 'G-1'; LastUser = $mail; LastSync = $now.AddDays(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z'); OU = '/Test' },
    [pscustomobject]@{ Serial = $sn[$a4]; AssetId = $a4; LastUser = 'made-up-other@example.org'; LastSync = $now.ToString('yyyy-MM-ddTHH:mm:ss.000Z'); OU = '/Test' }) }
$keepCache = ${function:Read-GoogleDeviceCache}
function script:Read-GoogleDeviceCache { $script:FakeCache }
function Get-CoreHash { (@($script:AssignPath, $script:IssuePath, $script:ConditionPath, $script:CartsPath, $script:GoogleChangesPath, $script:GoogleDevicesPath) | ForEach-Object { if (Test-Path -LiteralPath $_) { (Get-FileHash -LiteralPath $_).Hash } else { '-' } }) -join '+' }
$h0 = Get-CoreHash

try {
    $u = New-ManageWindow
    XCheck 'a Student tab, second, after Device' ($u.Tabs.TabPages[1].Text -eq 'Student' -and $u.Tabs.TabPages[0].Text -eq 'Device' -and $u.StuPage -eq $u.Tabs.TabPages[1])
    XCheck '  a search box, the student list, their devices and the recent ones' ($u.StuFind -and $u.StuList -and $u.StuDevices -and $u.StuRecent -and $u.StuOpen.Text -eq 'Open in Device tab')

    # ---- searching
    $w = @("$($script:Roster[$sid])".Trim() -split '\s+')
    $first = $w[0]; $last = $w[-1]
    $u.StuFind.Text = $last.Substring(0, [Math]::Min(4, $last.Length)).ToUpperInvariant() + ' ' + $first.Substring(0, [Math]::Min(2, $first.Length)).ToLowerInvariant()
    $r = & $u.DoStuSearch
    $ids = @($u.StuList.Items | ForEach-Object { [string]$_.Tag })
    XCheck 'part of the last name and of the first, any case, either order: found' ($ids -contains $sid) "$($ids.Count) rows"
    $u.StuFind.Text = "$last, $first"
    $null = & $u.DoStuSearch
    XCheck '  "Last, First": found' (@($u.StuList.Items | ForEach-Object { [string]$_.Tag }) -contains $sid)
    $u.StuFind.Text = $sid.Substring(0, [Math]::Min(4, $sid.Length))
    $null = & $u.DoStuSearch
    XCheck '  the start of the ID: found' (@($u.StuList.Items | ForEach-Object { [string]$_.Tag }) -contains $sid)
    $u.StuFind.Text = $sid
    $null = & $u.DoStuSearch
    $row = $u.StuList.Items[0]
    XCheck '  the whole ID (a scanned card): that student first, with how many devices they have' ([string]$row.Tag -eq $sid -and $row.SubItems[3].Text -eq '1' -and $u.StuCount.Text -like '*match*')
    $u.StuFind.Text = 'zzqqxxvv'
    $null = & $u.DoStuSearch
    XCheck '  nothing matches: says so' ($u.StuList.Items.Count -eq 0 -and $u.StuCount.Text -eq 'No student matches.') $u.StuCount.Text
    $u.StuFind.Text = ''
    $null = & $u.DoStuSearch
    XCheck '  empty box: empty list' ($u.StuList.Items.Count -eq 0 -and $u.StuCount.Text -eq '')
    # A large building's roster (ATS syncs only the school's OUs): 3,000 made-up names, in memory only.
    $fake = @(); for ($i = 0; $i -lt 3000; $i++) { $fid = "ZZT$i"; $script:Roster[$fid] = "Testname$($i % 97) Madeup$i"; $fake += $fid }
    $u.StuFind.Text = 'madeup'
    $sw = [Diagnostics.Stopwatch]::StartNew(); $big = & $u.DoStuSearch; $sw.Stop()
    XCheck '  many matches: the first 200 shown, says so' ($big.Total -eq 3000 -and $u.StuList.Items.Count -eq 200 -and $u.StuCount.Text -like '3000 match; the first 200 shown*') "$($big.Total) $($u.StuList.Items.Count)"
    Write-Host "  (3,000 names: first search $($sw.ElapsedMilliseconds) ms)"
    XCheck "  3,000 names: the first search (index built) is quick" ($sw.ElapsedMilliseconds -lt 3000) "$($sw.ElapsedMilliseconds) ms"
    $u.StuFind.Text = 'testname5 madeup'
    $sw = [Diagnostics.Stopwatch]::StartNew(); $r2 = & $u.DoStuSearch; $sw.Stop()
    XCheck "  the next one quicker still" ($sw.ElapsedMilliseconds -lt 1000 -and $r2.Total -eq @(0..2999 | Where-Object { "testname$($_ % 97)".Contains('testname5') }).Count) "$($sw.ElapsedMilliseconds) ms, $($r2.Total)"
    foreach ($fid in $fake) { $script:Roster.Remove($fid) }

    # ---- one student
    & $u.DoStuShow $sid
    XCheck 'picked: the name in the heading, the ID under it' ($u.StuHead.Text -eq 'Quillon Marbleworth' -and $u.StuSub.Text -like "$sid*")
    $d = @($u.StuDevices.Items)
    XCheck '  their devices, newest first: the one they have now, then the one before' ($d.Count -eq 2 -and [string]$d[0].Tag -eq $a2 -and $d[0].SubItems[4].Text -eq 'Has it now' -and $d[0].Font.Bold -and [string]$d[1].Tag -eq $a1 -and $d[1].SubItems[4].Text -and $d[1].SubItems[4].Text -ne 'Has it now') "$($d.Count)"
    XCheck '  counted: has 1 now, 1 before' ($u.StuDevLabel.Text -like '*has 1 now, 1 before') $u.StuDevLabel.Text
    $g = @($u.StuRecent.Items)
    XCheck '  recently signed in to: the two Google has them as last user of, latest first' ($g.Count -eq 2 -and [string]$g[0].Tag -eq $a3 -and $g[0].SubItems[3].Text -eq 'Last user' -and $g[0].SubItems[4].Text -eq 'Not handed out' -and [string]$g[1].Tag -eq 'ZZFAKE00123' -and $g[1].SubItems[4].Text -eq 'Not tagged here') (@($g | ForEach-Object { "$($_.Tag)=$($_.SubItems[4].Text)" }) -join ', ')
    XCheck '  says where that comes from' ($u.StuRecentLabel.Text -like "*from Google's list*")
    $script:FakeCache.Devices[0].LastUser = 'made-up-other@example.org'; $script:FakeCache.Devices[1].LastUser = 'made-up-other@example.org'
    & $u.DoStuShow $sid
    XCheck '  none: says so' ($u.StuRecent.Items.Count -eq 0 -and $u.StuRecentLabel.Text -like '*no Chromebook*') $u.StuRecentLabel.Text
    $script:FakeCache.Devices[0].LastUser = $mail
    $keep = $script:FakeCache; $script:FakeCache = $null
    & $u.DoStuShow $sid
    XCheck '  no saved Google list: says how to get one' ($u.StuRecentLabel.Text -like '*Refresh from Google*')
    $script:FakeCache = $keep
    & $u.DoStuShow $sid

    # ---- to the Device tab, the history page
    $u.Tabs.SelectedTab = $u.StuPage
    & $u.DoStuOpen
    XCheck 'Open with nothing picked: asks for a device' ($u.StuSay.Text -eq 'Pick a device first.' -and $u.Tabs.SelectedTab -ne $u.DevPage)
    $null = $u.StuRecent.Handle
    $u.StuRecent.Items[0].Selected = $true
    XCheck '  a recent one picked' ($u.StuPick -eq $a3) "$($u.StuPick)"
    & $u.DoStuOpen
    XCheck '  opened on the Device tab, looked up' ($u.Tabs.SelectedTab -eq $u.DevPage -and $u.Dev.Text -eq $a3 -and $u.Station.Text -like "ASSET $a3*")
    $u.Tabs.SelectedTab = $u.StuPage
    $hp = & $u.DoStuHistory
    XCheck 'Device history page: made for that student' ($hp -and (Test-Path -LiteralPath $hp.Path) -and $hp.Count -eq 2 -and $hp.Now -eq 1)
    if ($hp) { Remove-Item -LiteralPath $hp.Path }

    # ---- Check Google now (a made-up Google: nothing reaches it)
    & $u.DoStuShow ''
    XCheck 'Check Google now: off with no student picked' (-not $u.StuGoogle.Enabled -and $u.StuGoogle.Text -eq 'Check Google now')
    & $u.DoStuShow $sid
    XCheck '  on for a student whose account is known' ($u.StuGoogle.Enabled)
    $script:GCalls = New-Object System.Collections.ArrayList
    $script:GFail = $false
    function New-FakeG($id, $serial, $asset, $sync, $users) {
        [pscustomobject]@{ deviceId = $id; serialNumber = $serial; annotatedAssetId = $asset; status = 'ACTIVE'; lastSync = $sync
            recentUsers = @($users | ForEach-Object { if ($_ -eq '-') { [pscustomobject]@{ type = 'USER_TYPE_UNMANAGED' } } else { [pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = $_ } } }) }
    }
    $t1 = $now.AddHours(-1).ToString('yyyy-MM-ddTHH:mm:ss.000Z'); $t2 = $now.AddHours(-30).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
    $script:GPages = @(
        [pscustomobject]@{ nextPageToken = 'P2'; chromeosdevices = @(
            (New-FakeG 'g1' $sn[$a3] $a3 $t1 @('made-up-other@example.org', '-', $mail)),
            (New-FakeG 'g2' $sn[$a2] $a2 $t2 @($mail, 'made-up-other@example.org')),
            (New-FakeG 'g4' $sn[$a4] $a4 $t1 @('made-up-other@example.org'))) },
        [pscustomobject]@{ chromeosdevices = @((New-FakeG 'g3' 'ZZFAKE00456' 'G-2' $t1 @($mail))) })
    function Invoke-GoogleRequest {
        param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
        [void]$script:GCalls.Add(@{ Method = $Method; Uri = $Uri })
        if ($Uri -like '*/token') { return [pscustomobject]@{ access_token = 'AT'; expires_in = 3599 } }
        if ($Method -ne 'Get') { throw "Check Google now only reads: $Method $Uri" }
        if ($script:GFail) { throw 'Google said no (test).' }
        if ($Uri -like '*/devices/chromeos?*') { if ($Uri -like '*pageToken=P2*') { return $script:GPages[1] } else { return $script:GPages[0] } }
        throw "unexpected call $Method $Uri"
    }
    $null = & $u.DoStuGoogle
    XCheck '  not signed in to Google: says so, asks nothing' ($u.StuSay.Text -like 'Sign in to Google first*' -and $script:GCalls.Count -eq 0) $u.StuSay.Text
    $dir = Split-Path -Parent $script:AssignPath
    $cf = Join-Path $dir 'client_secret_test.json'
    Set-Content -LiteralPath $cf -Value '{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test-secret","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","redirect_uris":["http://localhost"]}}' -Encoding UTF8
    Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@example.org' -Scope 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/admin.directory.device.chromeos'
    $script:GoogleAccess = @{ Token = 'AT'; Expires = [DateTime]::UtcNow.AddHours(1) }
    $h1 = Get-CoreHash
    $rows = & $u.DoStuGoogle
    $g = @($u.StuRecent.Items)
    $q = @($script:GCalls | Where-Object { $_.Uri -like '*/devices/chromeos?*' })
    XCheck '  signed in: asks Google by the student''s account, every page, reading only' ($q.Count -eq 2 -and @($script:GCalls | Where-Object { $_.Method -ne 'Get' }).Count -eq 0 -and $q[0].Uri -like ('*query=' + [Uri]::EscapeDataString("recent_user:$mail") + '*') -and $q[1].Uri -like '*pageToken=P2*') "$($q.Count)"
    XCheck '  every Chromebook that lists them; one that doesn''t is left out' ($g.Count -eq 3 -and -not @($g | Where-Object { [string]$_.Tag -eq $a4 }).Count) "$($g.Count)"
    XCheck '  the ones they were last on first, latest sync first, then the others' ([string]$g[0].Tag -eq 'ZZFAKE00456' -and $g[0].SubItems[3].Text -eq 'Last user' -and [string]$g[1].Tag -eq $a2 -and $g[1].SubItems[3].Text -eq 'Last user' -and [string]$g[2].Tag -eq $a3 -and $g[2].SubItems[3].Text -eq 'Recent user (3 of 3)') (@($g | ForEach-Object { "$($_.Tag)=$($_.SubItems[3].Text)" }) -join ', ')
    XCheck '  with what the station says of each' ($g[0].SubItems[4].Text -eq 'Not tagged here' -and $g[1].SubItems[4].Text -eq 'Handed out to this student' -and $g[2].SubItems[4].Text -eq 'Not handed out')
    XCheck '  says it was checked now and not saved' ($u.StuRecentLabel.Text -like 'Recently signed in to: 3 Chromebooks Google lists them on, checked *; not saved' -and $u.StuSay.Text -eq '') $u.StuRecentLabel.Text
    XCheck '  nothing saved: no record or saved Google list changed' ((Get-CoreHash) -eq $h1)
    $null = $u.StuRecent.Handle
    $u.StuRecent.Items[2].Selected = $true
    XCheck '  a row can be opened on the Device tab' ($u.StuPick -eq $a3)
    $before = $u.StuRecent.Items.Count
    $script:GFail = $true
    $null = & $u.DoStuGoogle
    XCheck '  Google fails: says what it said, the list stays' ($u.StuSay.Text -eq 'Google: Google said no (test).' -and $u.StuRecent.Items.Count -eq $before) $u.StuSay.Text
    $script:GFail = $false
    $script:GPages = @([pscustomobject]@{ chromeosdevices = @() }, $null)
    $null = & $u.DoStuGoogle
    XCheck '  Google lists them on none: says so' ($u.StuRecent.Items.Count -eq 0 -and $u.StuRecentLabel.Text -like '*Google lists them on no Chromebook*') $u.StuRecentLabel.Text
    Remove-Item -LiteralPath $cf -ErrorAction SilentlyContinue

    # ---- size
    Set-StudentLayout -Size (New-Object System.Drawing.Size(1400, 820))
    XCheck 'a bigger window: the lists grow, nothing overlaps' ($u.StuList.Height -gt 600 -and $u.StuDevices.Width -gt 900 -and $u.StuDevices.Bottom -lt $u.StuGoogle.Top -and $u.StuGoogle.Right -le ($u.StuRecent.Right) -and $u.StuRecentLabel.Right -lt $u.StuGoogle.Left -and $u.StuGoogle.Bottom -lt $u.StuRecent.Top -and $u.StuRecent.Bottom -lt $u.StuOpen.Top -and $u.StuHistory.Left -gt $u.StuOpen.Right) "$($u.StuList.Bounds) $($u.StuDevices.Bounds) $($u.StuRecent.Bounds)"
    Set-StudentLayout -Size (New-Object System.Drawing.Size(866, 520))
    XCheck '  the smallest: still in the page' ($u.StuRecent.Bottom -lt $u.StuOpen.Top -and $u.StuSay.Right -le 856 -and $u.StuList.Bottom -le 510) "$($u.StuRecent.Bounds) $($u.StuSay.Bounds)"
    $u.Form.Dispose()
}
finally {
    Set-Item function:script:Read-GoogleDeviceCache $keepCache
}
XCheck 'nothing written to the station''s records' ((Get-CoreHash) -eq $h0)

Write-Host "$script:XPass passed, $script:XFail failed"
