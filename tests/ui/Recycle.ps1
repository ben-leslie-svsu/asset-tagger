# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Manage > Recycle Chromebooks...: the look-up list, ticking, the note added in
# Google, disable / deprovision, and Decommissioned at the station. Sandbox
# data only; nothing reaches Google: Invoke-GoogleRequest is replaced below.
# No student names or IDs are printed; the "last users" are made up.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XClick($b) { $m = [System.Windows.Forms.Button].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance'); [void]$m.Invoke($b, @([EventArgs]::Empty)) }
Write-Host "`n=== Recycle Chromebooks ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) } | Select-Object -First 4)
$st = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object | Select-Object -First 1)
XCheck 'four free tagged devices and a student' ($free.Count -eq 4 -and $st.Count -eq 1) "$($free.Count)"
$a1, $a2, $a3, $a4 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }

$dir = Split-Path -Parent $script:AssignPath
$cf = Join-Path $dir 'client_secret_test.json'
Set-Content -LiteralPath $cf -Value '{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test-secret","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","redirect_uris":["http://localhost"]}}' -Encoding UTF8
$full = 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/admin.directory.device.chromeos https://www.googleapis.com/auth/admin.directory.user.readonly'
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@example.org' -Scope $full
$script:GoogleAccess = @{ Token = 'AT'; Expires = [DateTime]::UtcNow.AddHours(1) }

$now = [DateTime]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
function New-FakeDev($id, $serial, $status, $notes, $users, $ranges) {
    [pscustomobject]@{ deviceId = $id; serialNumber = $serial; status = $status; model = 'Test Chromebook'; orgUnitPath = '/Test/Students/Grade 3'
        annotatedAssetId = ''; annotatedLocation = ''; annotatedUser = ''; lastSync = $now; lastEnrollmentTime = $now; osVersion = '131'; autoUpdateThrough = '2030-06-01'
        notes = $notes; recentUsers = $users; activeTimeRanges = $ranges }
}
$script:FakeDevs = [ordered]@{
    d1 = New-FakeDev 'd1' $sn[$a1] 'ACTIVE' 'Bought 2021' @([pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = 'made-up-1@example.org' }, [pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = 'made-up-0@example.org' }) @([pscustomobject]@{ date = '2026-11-20'; activeTime = 6000 }, [pscustomobject]@{ date = '2026-12-01'; activeTime = 9000 })
    d2 = New-FakeDev 'd2' $sn[$a2] 'ACTIVE' '' @() @()
    d3 = New-FakeDev 'd3' $sn[$a3] 'DISABLED' '' @([pscustomobject]@{ type = 'USER_TYPE_UNMANAGED' }) @()
    d4 = New-FakeDev 'd4' $sn[$a4] 'ACTIVE' '' @() @()
    d5 = New-FakeDev 'd5' 'ZZGOOGLE5' 'ACTIVE' '' @() @()
}
# Tagged somewhere else: Google has an asset ID the station never used.
$script:FakeDevs['d5'].annotatedAssetId = 'G-4214'
# Older devices: a school prefix in Google that the tag doesn't have, and the other way round.
$script:FakeDevs['d6'] = New-FakeDev 'd6' 'ZZGOOGLE6' 'ACTIVE' '' @() @()
$script:FakeDevs['d6'].annotatedAssetId = 'ms-77293'
$script:FakeDevs['d7'] = New-FakeDev 'd7' 'ZZGOOGLE7' 'ACTIVE' '' @() @()
$script:FakeDevs['d7'].annotatedAssetId = '77455'
$script:Calls = New-Object System.Collections.ArrayList
$script:FailNotes = $false
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:Calls.Add(@{ Method = $Method; Uri = $Uri; Body = $Body })
    if ($Uri -like '*/token') { return [pscustomobject]@{ access_token = 'AT'; expires_in = 3599 } }
    if ($Uri -like '*/devices/chromeos:batchChangeStatus') {
        $to = switch -Wildcard ($Body.changeChromeOsDeviceStatusAction) { '*_DISABLE' { 'DISABLED' } '*_REENABLE' { 'ACTIVE' } '*_DEPROVISION' { 'DEPROVISIONED' } }
        $res = foreach ($id in @($Body.deviceIds)) { $script:FakeDevs[$id].status = $to; [pscustomobject]@{ deviceId = $id; response = [pscustomobject]@{} } }
        return [pscustomobject]@{ changeChromeOsDeviceStatusResults = @($res) }
    }
    if ($Uri -like '*:issueCommand') { throw 'Recycle must never send a command (wipe).' }
    if ($Method -eq 'Patch') {
        if ($script:FailNotes) { $e = New-Object System.Exception('Google said (400): Invalid notes'); $e.Data['Status'] = 400; throw $e }
        $id = ([regex]::Match($Uri, '/devices/chromeos/([^?]+)\?')).Groups[1].Value
        foreach ($k in @($Body.Keys)) { $script:FakeDevs[$id].$k = $Body[$k] }
        return $script:FakeDevs[$id]
    }
    if ($Method -eq 'Get' -and $Uri -match '/devices/chromeos/([^/?:]+)\?') { return $script:FakeDevs[$Matches[1]] }
    if ($Uri -like '*/devices/chromeos?*') {
        # Google not reached (no network): what Invoke-GoogleRequest throws.
        if ($script:GoogleDownTest) { $e = New-Object System.Exception("Google said (0): The remote name could not be resolved: 'admin.googleapis.com'"); $e.Data['Status'] = 0; throw $e }
        $q = [Uri]::UnescapeDataString(([regex]::Match($Uri, '[?&]query=([^&]*)')).Groups[1].Value)
        if ($q -like 'asset_id:*') { $x = $q.Substring(9); return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.annotatedAssetId -eq $x }) } }
        if ($q -like 'id:*') { $s = $q.Substring(3); return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.serialNumber -eq $s }) } }
        # Plain text, as Google does it: whole words of any field (an asset ID
        # is split at the dash).
        return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.serialNumber -eq $q -or (@("$($_.annotatedAssetId)" -split '[^A-Za-z0-9]+') -contains $q) }) }
    }
    throw "unexpected call $Method $Uri"
}
# The questions, answered by the test.
$script:Answer = $true; $script:Typed = $true; $script:Asked = ''
function Confirm-ManageAction([string]$Title, [string]$Text) { $script:Asked = "$Title|$Text"; return $script:Answer }
function Read-TypedConfirm([string]$Title, [string]$Text, [string]$Word) { $script:Asked = "$Title|$Word|$Text"; return $script:Typed }

# ---- the note
Write-Host "`n--- the note in Google"
$line = Get-RecycleNoteLine 'Deprovision' 'Replaced by the same model' "  Cracked`r`nscreen "
XCheck 'note line: date, what, reason, comment on one line' ($line -eq "$((Get-Date).ToString('yyyy-MM-dd')) Recycled (deprovisioned, replaced by the same model): Cracked screen") $line
XCheck '  disable says so' ((Get-RecycleNoteLine 'Disable' '' 'x') -like '* Recycled (disabled): x')
XCheck 'added on a new line after the old notes' ((Join-GoogleNotes 'Bought 2021' 'NEW') -eq "Bought 2021`nNEW")
XCheck '  no old notes: just the line' ((Join-GoogleNotes '' 'NEW') -eq 'NEW')
$long = (@(1..20 | ForEach-Object { "old line $_ " + ('x' * 30) }) -join "`n")
$j = Join-GoogleNotes $long 'NEW'
XCheck '  over 500: the oldest lines go, the new one stays' ($j.Length -le 500 -and $j.EndsWith("`nNEW") -and $j -notmatch 'old line 1 ' -and $j -match 'old line 20 ') "$($j.Length)"

# ---- the menu
$mh = Initialize-ManageHost
XCheck 'Manage > Recycle... button on the tab bar, left of Tag new devices' ($mh.Recycle.Text -eq 'Recycle...' -and $mh.Recycle.Parent -eq $mh.TabStrip -and $mh.Recycle.Right -lt $mh.TagNew.Left)
XCheck '  not in the File menu any more' (@($mnuFile.DropDownItems | Where-Object { $_.Text -eq 'Recycle Chromebooks...' }).Count -eq 0)

# A device handed out at the station.
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $st[0]; Invoke-Scan $sn[$a4]
XCheck 'one device handed out to work with' ($script:IssuedByAsset.ContainsKey($a4))
Set-ScanMode 'Tag' -Quiet

# ---- the window
# Used-lately holds are checked on their own below.
$cfg['RecycleRecentDays'] = 0
Write-Host "`n--- the window"
Show-RecycleWindow -Test {
    param($u)
    $null = $u.Dialog.Handle; $null = $u.List.Handle
    $top = @($u.Dialog.Controls | Where-Object { $_.Visible -or $true })
    $hit = @(for ($i = 0; $i -lt $top.Count; $i++) { for ($k = $i + 1; $k -lt $top.Count; $k++) { if ($top[$i].Bounds.IntersectsWith($top[$k].Bounds)) { "$($top[$i].Name)/$($top[$i].Text) x $($top[$k].Name)/$($top[$k].Text)" } } })
    XCheck 'the window lays out (nothing overlaps)' (-not $hit.Count) ($hit -join '; ')
    XCheck 'defaults: same model, mark Decommissioned, nothing ticked' ([string]$u.Reason.SelectedItem -eq 'Replaced by the same model' -and $u.Decom.Checked -and -not $u.Disable.Enabled -and -not $u.Deprovision.Enabled -and $u.Count.Text -eq 'No devices yet.')
    XCheck '  Deprovision is the red button' ($script:ThemeDanger -contains $u.Deprovision.Name)

    $u.Scan.Text = $a1; & $u.DoAdd
    $u.Scan.Text = $sn[$a2]; & $u.DoAdd
    $u.Scan.Text = "$a3`r`nZZNOTHERE1"; & $u.DoAdd
    $u.Scan.Text = $sn[$a1]; & $u.DoAdd
    $dupText = $u.Result.Text
    $u.Scan.Text = $a4; & $u.DoAdd
    $its = @($u.List.Items)
    XCheck 'scans and a pasted list looked up; a repeat left out' ($its.Count -eq 5 -and $dupText -like "*Already on the list: $($sn[$a1])*") "$($its.Count) | $dupText"
    $r1 = $its[0]
    XCheck 'columns: asset, serial, status, last user, last used, OU' ($r1.Text -eq $a1 -and $r1.SubItems[1].Text -eq $sn[$a1] -and $r1.SubItems[2].Text -eq 'ACTIVE' -and $r1.SubItems[4].Text -eq 'made-up-1@example.org' -and $r1.SubItems[5].Text -eq '2026-12-01' -and $r1.SubItems[6].Text -and $r1.SubItems[7].Text -eq 'Grade 3' -and $r1.SubItems[8].Text -eq 'Available') (@($r1.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    XCheck '  no recent user / a personal account' ($its[1].SubItems[4].Text -eq '(none)' -and $its[2].SubItems[4].Text -eq '(personal account)' -and $its[2].SubItems[2].Text -eq 'DISABLED')
    $zz = $its[3]
    XCheck '  not in Google: red, NOT FOUND' ($zz.SubItems[2].Text -eq 'NOT FOUND' -and $zz.ForeColor.R -gt 150 -and $u.Result.Text -like '*1 not found in Google*')
    XCheck '  handed out at the station shows' ($its[4].SubItems[8].Text -like 'Handed out*')
    $zz.Checked = $true
    XCheck '  one not in Google can''t be ticked' (-not $zz.Checked)
    XCheck '  handed out: orange (held back)' ($its[4].ForeColor.R -eq 176 -and $its[4].ForeColor.G -eq 92 -and $its[0].ForeColor.R -lt 100) "$($its[4].ForeColor)"
    XClick $u.All
    XCheck 'Select all ticks those in Google, not the handed-out one' ((@($its | Where-Object { $_.Checked }).Count -eq 3) -and -not $zz.Checked -and -not $its[4].Checked -and $u.Count.Text -eq '5 devices on the list, 3 ticked.' -and $u.Disable.Enabled) $u.Count.Text
    XCheck '  and says what it held back' ($u.Result.Text -like 'Held back 1 (orange): 1 handed out.*') $u.Result.Text
    XClick $u.None
    XCheck 'Unselect all' (-not @($its | Where-Object { $_.Checked }).Count -and -not $u.Disable.Enabled)
    # Used lately: held back too (last used, or last synced when that isn't known).
    $cfg['RecycleRecentDays'] = 36500
    foreach ($it in $its) { & $u.SetItem $it $it.Tag }
    XCheck 'used lately: held, said in At the station' ((Get-RecycleRecent $its[0].Tag).What -eq 'used' -and (Get-RecycleRecent $its[0].Tag).Day -eq '2026-12-01' -and $its[0].SubItems[8].Text -eq 'Available; used lately' -and $its[0].ForeColor.R -eq 176) $its[0].SubItems[8].Text
    XCheck '  no last-used day: last sync counts' ((Get-RecycleRecent $its[1].Tag).What -eq 'synced' -and @(Get-RecycleHolds $its[4].Tag).Count -eq 2) (@(Get-RecycleHolds $its[4].Tag) -join ', ')
    XClick $u.All
    XCheck '  Select all leaves them all' (-not @($its | Where-Object { $_.Checked }).Count -and $u.Result.Text -like 'Held back 4 (orange): 1 handed out, 4 used in the last 36500 days.*') $u.Result.Text
    $its[0].Checked = $true
    XCheck '  one can still be ticked by hand' ($its[0].Checked)
    $its[0].Checked = $false
    $cfg['RecycleRecentDays'] = 0
    foreach ($it in $its) { & $u.SetItem $it $it.Tag }
    XCheck '  0 days: off' (-not (Get-RecycleRecent $its[0].Tag) -and $its[0].SubItems[8].Text -eq 'Available')
    $zz.Selected = $true
    XClick $u.Remove
    XCheck 'Remove from list (the selected one)' ($u.List.Items.Count -eq 4 -and -not $u.List.Items.Contains($zz))

    # Disable a1 and a2.
    $script:Calls.Clear()
    $its[0].Checked = $true; $its[1].Checked = $true
    XClick $u.Disable
    XCheck 'no comment: asks for one, nothing sent' ($u.Result.Text -like 'Type why*' -and -not @($script:Calls | Where-Object { $_.Method -ne 'Get' -and $_.Uri -notlike '*/token' }).Count) $u.Result.Text
    $u.Comment.Text = 'Cracked screen'
    $script:Answer = $false
    XClick $u.Disable
    XCheck 'No to the question: nothing sent' ($script:Asked -like 'Disable in Google|Disable these 2 Chromebooks*Note added: Cracked screen*' -and $script:FakeDevs['d1'].status -eq 'ACTIVE') $script:Asked
    $script:Answer = $true
    XClick $u.Disable
    $today = (Get-Date).ToString('yyyy-MM-dd')
    XCheck 'disabled in Google' ($script:FakeDevs['d1'].status -eq 'DISABLED' -and $script:FakeDevs['d2'].status -eq 'DISABLED')
    XCheck '  note added after the old notes' ($script:FakeDevs['d1'].notes -eq "Bought 2021`n$today Recycled (disabled): Cracked screen" -and $script:FakeDevs['d2'].notes -eq "$today Recycled (disabled): Cracked screen") $script:FakeDevs['d1'].notes
    $c1 = Get-DeviceCondition $a1
    XCheck '  Decommissioned at the station, with the reason' ($c1.Status -eq 'Decommissioned' -and $c1.Note -eq 'Recycled (disabled in Google): Cracked screen' -and (Get-DeviceCondition $a2).Status -eq 'Decommissioned') "$($c1.Status) | $($c1.Note)"
    XCheck '  the rows looked up again' ($its[0].SubItems[2].Text -eq 'DISABLED' -and $its[0].SubItems[8].Text -eq 'Decommissioned')
    XCheck '  the result says so' ($u.Result.Text -like 'Disable in Google: 2 done*Note added in Google to 2 of 2*marked Decommissioned*') $u.Result.Text
    XCheck '  nothing wiped' (-not @($script:Calls | Where-Object { $_.Uri -like '*issueCommand*' }).Count)

    # Deprovision a2 (already disabled) and a3, and the handed-out a4.
    foreach ($it in $its) { $it.Checked = $false }
    $its[1].Checked = $true; $its[2].Checked = $true; $its[4].Checked = $true
    $u.Comment.Text = 'Battery swollen'
    $script:Typed = $false
    XClick $u.Deprovision
    XCheck 'deprovision asks for DEPROVISION typed; not typed: nothing' ($script:Asked -like 'Deprovision|DEPROVISION|*replaced by the same model*not wiped*1 of them is handed out*' -and $script:FakeDevs['d3'].status -eq 'DISABLED') $script:Asked
    $script:Typed = $true
    $script:Calls.Clear()
    XClick $u.Deprovision
    $b = @($script:Calls | Where-Object { $_.Uri -like '*batchChangeStatus' })[0].Body
    XCheck 'deprovisioned, replaced by the same model' ($b.deprovisionReason -eq 'DEPROVISION_REASON_SAME_MODEL_REPLACEMENT' -and $script:FakeDevs['d2'].status -eq 'DEPROVISIONED' -and $script:FakeDevs['d3'].status -eq 'DEPROVISIONED' -and $script:FakeDevs['d4'].status -eq 'DEPROVISIONED')
    XCheck '  each gets the note (a2 its second)' ($script:FakeDevs['d2'].notes -eq "$today Recycled (disabled): Cracked screen`n$today Recycled (deprovisioned, replaced by the same model): Battery swollen" -and $script:FakeDevs['d3'].notes -like '*Battery swollen')
    XCheck '  a3 Decommissioned; a4, still handed out, is not' ((Get-DeviceCondition $a3).Status -eq 'Decommissioned' -and -not (Get-DeviceCondition $a4) -and $script:IssuedByAsset.ContainsKey($a4) -and $u.Result.Text -like "*$a4 is handed out at the station*") $u.Result.Text
    XCheck '  nothing wiped' (-not @($script:Calls | Where-Object { $_.Uri -like '*issueCommand*' }).Count)

    # Already deprovisioned: still noted; a note Google refuses is reported.
    foreach ($it in $its) { $it.Checked = $false }
    $its[2].Checked = $true
    $u.Reason.SelectedItem = 'Retiring the device'
    $u.Decom.Checked = $false
    $script:FailNotes = $true
    XClick $u.Deprovision
    XCheck 'already deprovisioned: skipped, the note tried; refused, it says so' ($u.Result.Text -like '*SKIPPED*Already DEPROVISIONED*NOTE NOT ADDED*Invalid notes*' -and $u.Result.Text -notlike '*Decommissioned*') $u.Result.Text
    $script:FailNotes = $false
    $log = Get-Content -LiteralPath $script:GoogleChangesPath -Raw
    XCheck 'google-changes.csv has the notes, never the last user' ($log -match ',"?Notes"?,' -and $log -notmatch 'made-up-')
    # The list, saved as it goes in data\recycle\.
    $rf = @(Import-Csv -LiteralPath $u.File)
    XCheck 'the list saved as it goes: recycle-<when>.csv in data\recycle' ((Split-Path -Parent $u.File) -eq $script:RecycleDir -and [IO.Path]::GetFileName($u.File) -match '^recycle-\d{8}-\d{6}(-\d+)?\.csv$' -and $u.FileLabel.Text -like 'Saved as it goes: data\recycle\recycle-*') $u.FileLabel.Text
    XCheck '  a Scanned row per device looked up, not the repeat' (@($rf | Where-Object { $_.Event -eq 'Scanned' }).Count -eq 5 -and @($rf | Where-Object { $_.Event -eq 'Scanned' -and $_.AssetID -eq $a1 -and $_.GoogleStatus -eq 'ACTIVE' -and $_.AtStation -eq 'Available' -and $_.LastUsed -eq '2026-12-01' }).Count -eq 1 -and @($rf | Where-Object { $_.Serial -eq 'ZZNOTHERE1' -and $_.GoogleStatus -eq 'NOT FOUND' }).Count -eq 1) "$($rf.Count)"
    XCheck '  a row for each change, with the result and why' (@($rf | Where-Object { $_.Event -eq 'Disable' -and $_.Result -eq 'done' -and $_.Notes -eq 'Cracked screen (DISABLED (was ACTIVE).)' -and $_.GoogleStatus -eq 'DISABLED' }).Count -eq 2 -and @($rf | Where-Object { $_.Event -eq 'Deprovision' -and $_.AssetID -eq $a3 -and $_.Result -eq 'done' -and $_.Notes -like 'Replaced by the same model: Battery swollen (DEPROVISIONED*' }).Count -eq 1 -and @($rf | Where-Object { $_.Event -eq 'Deprovision' -and $_.AssetID -eq $a3 -and $_.Result -eq 'skipped' -and $_.Notes -like 'Retiring the device: Battery swollen (*' }).Count -eq 1) (@($rf | Where-Object { $_.Event -ne 'Scanned' } | ForEach-Object { "$($_.Event) $($_.AssetID) $($_.Result) $($_.Notes)" }) -join ' ; ')
    XCheck '  never the last user' ((Get-Content -LiteralPath $u.File -Raw) -notmatch 'made-up-' -and -not ($rf[0].PSObject.Properties.Name -match 'User'))
    $was = $u.File
    XClick $u.Clear
    $u.Scan.Text = $a1; & $u.DoAdd
    XCheck '  Clear list starts another file' ($u.File -and $u.File -ne $was -and @(Import-Csv -LiteralPath $u.File).Count -eq 1) "$was | $($u.File)"
}
XCheck 'the window is gone after' ($null -eq $script:RecycleUi)

# Not tagged here, scanned by the asset ID Google has.
Show-RecycleWindow -Test {
    param($u)
    $null = $u.Dialog.Handle; $null = $u.List.Handle
    $u.Scan.Text = 'G-4214'; & $u.DoAdd
    $it = @($u.List.Items)[0]
    XCheck 'an asset ID only Google has: found by it' ($u.List.Items.Count -eq 1 -and $it.Text -eq 'G-4214' -and $it.SubItems[1].Text -eq 'ZZGOOGLE5' -and $it.SubItems[2].Text -eq 'ACTIVE' -and $it.SubItems[8].Text -eq 'Not tagged here') (@($it.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    $u.Scan.Text = 'ZZGOOGLE5'; & $u.DoAdd
    $u.Scan.Text = 'g-4214'; & $u.DoAdd
    XCheck '  its serial, or the ID again: already on the list' ($u.List.Items.Count -eq 1) "$($u.List.Items.Count)"
    $u.List.Items.Clear()
    $u.Scan.Text = 'zzgoogle5'; & $u.DoAdd
    $it = @($u.List.Items)[0]
    XCheck '  scanned by its serial first: Google''s asset ID shows' ($u.List.Items.Count -eq 1 -and $it.Text -eq 'G-4214' -and $it.SubItems[2].Text -eq 'ACTIVE') (@($it.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    $u.Scan.Text = 'G-4214'; & $u.DoAdd
    XCheck '    then its asset ID: already on the list' ($u.List.Items.Count -eq 1 -and $u.Result.Text -like '*Already on the list: G-4214*') "$($u.List.Items.Count) | $($u.Result.Text)"
    # A saved copy of Google's list holding only the made-up devices.
    $wasCopy = $script:GoogleDevicesPath
    $script:GoogleDevicesPath = Join-Path $dir 'google-devices-recycletest.csv'
    Set-Content -LiteralPath $script:GoogleDevicesPath -Value ($script:GoogleCacheColumns -join ',') -Encoding UTF8
    $script:WorkspaceIndex = $null
    foreach ($id in 'd5', 'd6', 'd7') { Set-GoogleCacheDevice (ConvertTo-GoogleDevice $script:FakeDevs[$id]) }
    $u.Scan.Text = '77293'; & $u.DoAdd
    $p = @($u.List.Items)[1]
    XCheck 'an older asset ID: the last 5 digits find ms-77293 in Google' ($u.List.Items.Count -eq 2 -and $p.Text -eq 'ms-77293' -and $p.SubItems[1].Text -eq 'ZZGOOGLE6') (@($p.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    $u.Scan.Text = 'MS-77293'; & $u.DoAdd
    XCheck '  and with the prefix: already on the list' ($u.List.Items.Count -eq 2) "$($u.List.Items.Count)"
    $u.Scan.Text = 'BEX77455'; & $u.DoAdd
    $p = @($u.List.Items)[2]
    XCheck '  any prefix: BEX77455 finds 77455' ($u.List.Items.Count -eq 3 -and $p.SubItems[1].Text -eq 'ZZGOOGLE7') (@($p.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    # Only in Google, not in the saved copy, its asset ID typed with spaces
    # after it (a no-break and a zero-width one): Google is searched by the
    # 5 digits, and the asset ID shown without the spaces.
    $script:FakeDevs['d8'] = New-FakeDev 'd8' 'ZZGOOGLE8' 'DEPROVISIONED' '' @() @()
    $script:FakeDevs['d8'].annotatedAssetId = "ms-66306 $([char]0x00A0)$([char]0x200B)"
    $u.Scan.Text = '66306'; & $u.DoAdd
    $p8 = @($u.List.Items)[3]
    XCheck 'not in the saved copy: Google searched by the 5 digits, spaces trimmed' ($u.List.Items.Count -eq 4 -and $p8.Text -eq 'ms-66306' -and $p8.SubItems[1].Text -eq 'ZZGOOGLE8' -and $p8.SubItems[2].Text -eq 'DEPROVISIONED') (@($p8.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    $u.Scan.Text = "ms-66306$([char]0x00A0)"; & $u.DoAdd
    XCheck '  then ms-66306 (and a space): already on the list' ($u.List.Items.Count -eq 4) "$($u.List.Items.Count)"
    XCheck '  Get-CleanText' ((Get-CleanText " ab$([char]0x200B) $([char]0x00A0)") -eq 'ab' -and (Get-AssetIdDigits "ms-26306$([char]0x00A0)") -eq '26306')
    # Google not reached: the saved copy, said so.
    $script:FakeDevs['d9'] = New-FakeDev 'd9' 'ZZGOOGLE9' 'ACTIVE' '' @() @()
    $script:FakeDevs['d9'].annotatedAssetId = 'BE-55123'
    Set-GoogleCacheDevice (ConvertTo-GoogleDevice $script:FakeDevs['d9'])
    $script:GoogleDownTest = $true
    $u.Scan.Text = '55123'; & $u.DoAdd
    $script:GoogleDownTest = $false; $script:GoogleDownUntil = $null
    $p9 = @($u.List.Items)[4]
    XCheck 'Google not reached: from the saved copy, said so' ($u.List.Items.Count -eq 5 -and $p9.Text -eq 'BE-55123' -and $p9.SubItems[1].Text -eq 'ZZGOOGLE9' -and $p9.SubItems[2].Text -eq 'ACTIVE' -and $p9.SubItems[4].Text -like 'Google not reached (*could not be resolved*): from the saved copy of *') (@($p9.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    $u.Scan.Text = 'ZZGOOGLE9'; & $u.DoAdd
    XCheck '  then by its serial: already on the list' ($u.List.Items.Count -eq 5)
    $p9.Remove(); $p8.Remove(); $script:FakeDevs.Remove('d8'); $script:FakeDevs.Remove('d9')
    XCheck '  last 5 digits only of asset-ID-shaped values, not serials' ((Get-AssetIdDigits 'ms-26293') -eq '26293' -and (Get-AssetIdDigits 'SCH 26293') -eq '26293' -and -not (Get-AssetIdDigits '0026293') -and -not (Get-AssetIdDigits '123456') -and (Get-AssetIdDigits '26293') -eq '26293' -and -not (Get-AssetIdDigits 'MP1VE26293') -and -not (Get-AssetIdDigits '6293') -and -not (Get-AssetIdDigits 'ABCDEFG26293'))
    # Hand out, Check in and the rest find the station's own devices the same
    # way (Resolve-Device). Made-up IDs on 5 digits no station ID ends in.
    $used = @{}; foreach ($k in $script:AssignedById.Keys) { $s = "$k"; if ($s.Length -ge 5) { $used[$s.Substring($s.Length - 5)] = 1 } }
    $dg = @(91000..91999 | ForEach-Object { "$_" } | Where-Object { -not $used.ContainsKey($_) } | Select-Object -First 2)
    $fake = @{ "TST-$($dg[0])" = 'ZZFAKE1'; "OLD$($dg[1])" = 'ZZFAKE2'; "NEW-$($dg[1])" = 'ZZFAKE3' }
    foreach ($k in $fake.Keys) { $script:AssignedById[$k] = $fake[$k] }
    $r1 = Resolve-Device "MS-$($dg[0])"; $r2 = Resolve-Device $dg[0]; $r3 = Resolve-Device "BE-$($dg[1])"; $r4 = Resolve-Device "4$($dg[0])"; $r5 = Resolve-Device "TST-$($dg[0])"
    XCheck 'station devices: another prefix, or none, finds TST-#####' ($r1.State -eq 'tagged' -and $r1.AssetId -eq "TST-$($dg[0])" -and $r1.Serial -eq 'ZZFAKE1' -and $r2.AssetId -eq "TST-$($dg[0])" -and $r5.AssetId -eq "TST-$($dg[0])") "$($r1.State) $($r1.AssetId) | $($r2.AssetId)"
    XCheck '  two with the same 5 digits: neither (unknown)' ($r3.State -eq 'unknown' -and -not $r3.AssetId) "$($r3.State) $($r3.AssetId)"
    XCheck '  a 6-digit number (a student ID) never matches' ($r4.State -eq 'unknown') "$($r4.State) $($r4.AssetId)"
    foreach ($k in $fake.Keys) { $script:AssignedById.Remove($k) }
    $p.Remove(); @($u.List.Items)[1].Remove()
    Remove-Item -LiteralPath $script:GoogleDevicesPath -ErrorAction SilentlyContinue
    $script:GoogleDevicesPath = $wasCopy; $script:WorkspaceIndex = $null
    $u.Scan.Text = 'NOWHERE-77'; & $u.DoAdd
    XCheck '  neither a serial nor an asset ID in Google: says so' (@($u.List.Items)[1].SubItems[3].Text -eq 'Not in Google Admin (as a serial or an asset ID).') @($u.List.Items)[1].SubItems[3].Text
    $it.Checked = $true
    $u.Comment.Text = 'Test'; $script:Answer = $true
    XClick $u.Disable
    XCheck '  disabled and noted by its serial' ($script:FakeDevs['d5'].status -eq 'DISABLED' -and $script:FakeDevs['d5'].notes -like '*Recycled (disabled): Test' -and $it.SubItems[2].Text -eq 'DISABLED') $u.Result.Text
}

Remove-Item -LiteralPath $script:GoogleSignInPath -ErrorAction SilentlyContinue
$script:GoogleAccess = $null
Show-RecycleWindow -Test { param($u) XCheck 'not signed in: it says so' ($u.Result.Text -like 'Not signed in to Google*') $u.Result.Text }
Remove-Item -LiteralPath $cf -ErrorAction SilentlyContinue
$cfg['RecycleRecentDays'] = 30
Write-Host "$script:XPass passed, $script:XFail failed"
