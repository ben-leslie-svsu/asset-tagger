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
function Get-CoreHash { (@($script:AssignPath, $script:IssuePath, $script:ConditionPath, $script:CartsPath, $script:GoogleChangesPath) | ForEach-Object { if (Test-Path -LiteralPath $_) { (Get-FileHash -LiteralPath $_).Hash } else { '-' } }) -join '+' }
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
    # A district-sized roster: 8,000 made-up names, in memory only.
    $fake = @(); for ($i = 0; $i -lt 8000; $i++) { $fid = "ZZT$i"; $script:Roster[$fid] = "Testname$($i % 97) Madeup$i"; $fake += $fid }
    $u.StuFind.Text = 'madeup'
    $sw = [Diagnostics.Stopwatch]::StartNew(); $big = & $u.DoStuSearch; $sw.Stop()
    XCheck '  many matches: the first 200 shown, says so' ($big.Total -eq 8000 -and $u.StuList.Items.Count -eq 200 -and $u.StuCount.Text -like '8000 match; the first 200 shown*') "$($big.Total) $($u.StuList.Items.Count)"
    Write-Host "  (8,000 names: first search $($sw.ElapsedMilliseconds) ms)"
    XCheck "  8,000 names: the first search (index built) is quick" ($sw.ElapsedMilliseconds -lt 3000) "$($sw.ElapsedMilliseconds) ms"
    $u.StuFind.Text = 'testname5 madeup'
    $sw = [Diagnostics.Stopwatch]::StartNew(); $r2 = & $u.DoStuSearch; $sw.Stop()
    XCheck "  the next one quicker still" ($sw.ElapsedMilliseconds -lt 1000 -and $r2.Total -eq @(0..7999 | Where-Object { "testname$($_ % 97)".Contains('testname5') }).Count) "$($sw.ElapsedMilliseconds) ms, $($r2.Total)"
    foreach ($fid in $fake) { $script:Roster.Remove($fid) }

    # ---- one student
    & $u.DoStuShow $sid
    XCheck 'picked: name and ID in the heading' ($u.StuHead.Text -like "*($sid)*")
    $d = @($u.StuDevices.Items)
    XCheck '  their devices, newest first: the one they have now, then the one before' ($d.Count -eq 2 -and [string]$d[0].Tag -eq $a2 -and $d[0].SubItems[4].Text -eq 'Has it now' -and $d[0].Font.Bold -and [string]$d[1].Tag -eq $a1 -and $d[1].SubItems[4].Text -and $d[1].SubItems[4].Text -ne 'Has it now') "$($d.Count)"
    XCheck '  counted: has 1 now, 1 before' ($u.StuDevLabel.Text -like '*has 1 now, 1 before') $u.StuDevLabel.Text
    $g = @($u.StuRecent.Items)
    XCheck '  recently signed in to: the two Google has them as last user of, latest first' ($g.Count -eq 2 -and [string]$g[0].Tag -eq $a3 -and $g[0].SubItems[3].Text -eq 'Not handed out' -and [string]$g[1].Tag -eq 'ZZFAKE00123' -and $g[1].SubItems[3].Text -eq 'Not tagged here') (@($g | ForEach-Object { "$($_.Tag)=$($_.SubItems[3].Text)" }) -join ', ')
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

    # ---- size
    Set-StudentLayout -Size (New-Object System.Drawing.Size(1400, 820))
    XCheck 'a bigger window: the lists grow, nothing overlaps' ($u.StuList.Height -gt 600 -and $u.StuDevices.Width -gt 900 -and $u.StuDevices.Bottom -lt $u.StuRecentLabel.Top -and $u.StuRecent.Bottom -lt $u.StuOpen.Top -and $u.StuHistory.Left -gt $u.StuOpen.Right) "$($u.StuList.Bounds) $($u.StuDevices.Bounds) $($u.StuRecent.Bounds)"
    Set-StudentLayout -Size (New-Object System.Drawing.Size(866, 520))
    XCheck '  the smallest: still in the page' ($u.StuRecent.Bottom -lt $u.StuOpen.Top -and $u.StuSay.Right -le 856 -and $u.StuList.Bottom -le 510) "$($u.StuRecent.Bounds) $($u.StuSay.Bounds)"
    $u.Form.Dispose()
}
finally {
    Set-Item function:script:Read-GoogleDeviceCache $keepCache
}
XCheck 'nothing written to the station''s records' ((Get-CoreHash) -eq $h0)

Write-Host "$script:XPass passed, $script:XFail failed"
