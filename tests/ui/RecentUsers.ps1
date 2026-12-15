# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Manage > Device > Recent users: every account Google lists for a Chromebook,
# read live, shown in the result box, never saved. Nothing reaches Google:
# Invoke-GoogleRequest is replaced below. The accounts are made up; no student
# names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XClick($b) { $m = [System.Windows.Forms.Button].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance'); [void]$m.Invoke($b, @([EventArgs]::Empty)) }
Write-Host "`n=== Recent users ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 3)
$st = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object | Select-Object -First 1)
XCheck 'three free tagged devices and a student' ($free.Count -eq 3 -and $st.Count -eq 1) "$($free.Count)"
$a1, $a2, $a3 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
$cfg['StudentEmailDomain'] = 'example.org'

$dir = Split-Path -Parent $script:AssignPath
$cf = Join-Path $dir 'client_secret_test.json'
Set-Content -LiteralPath $cf -Value '{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test-secret","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","redirect_uris":["http://localhost"]}}' -Encoding UTF8
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@example.org' -Scope 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/admin.directory.device.chromeos'
$script:GoogleAccess = @{ Token = 'AT'; Expires = [DateTime]::UtcNow.AddHours(1) }

# Hand $a1 out, so the student's account can be marked in its list.
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $st[0]; Invoke-Scan $sn[$a1]
Set-ScanMode 'Tag' -Quiet
XCheck 'one device handed out to work with' ($script:IssuedByAsset.ContainsKey($a1))
$mail = Get-StudentMailGuess $st[0]
XCheck 'the student''s account is known (roster or ID@domain)' ($mail -like '*@*')

$now = [DateTime]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
function New-FakeDev($id, $serial, $asset, $users) {
    [pscustomobject]@{ deviceId = $id; serialNumber = $serial; status = 'ACTIVE'; model = 'Test Chromebook'; orgUnitPath = '/Test/Students'
        annotatedAssetId = $asset; annotatedLocation = ''; annotatedUser = ''; lastSync = $now; lastEnrollmentTime = $now; osVersion = '131.0.1'; autoUpdateThrough = '2030-06-01'
        recentUsers = $users }
}
$script:FakeDevs = [ordered]@{
    d1 = New-FakeDev 'd1' $sn[$a1] $a1 @(
        [pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = 'made-up-1@example.org' },
        [pscustomobject]@{ type = 'USER_TYPE_UNMANAGED' },
        [pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = $mail },
        [pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = 'made-up-2@example.org' })
    d2 = New-FakeDev 'd2' $sn[$a2] $a2 @()
    d3 = New-FakeDev 'd3' $sn[$a3] $a3 @([pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = 'made-up-3@example.org' })
}
$script:Calls = New-Object System.Collections.ArrayList
$script:FailDetail = $false
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:Calls.Add(@{ Method = $Method; Uri = $Uri; Body = $Body })
    if ($Uri -like '*/token') { return [pscustomobject]@{ access_token = 'AT'; expires_in = 3599 } }
    if ($Method -ne 'Get') { throw "Recent users only reads: $Method $Uri" }
    if ($Uri -match '/devices/chromeos/([^/?:]+)\?') {
        if ($script:FailDetail) { throw 'Google said no (test).' }
        return $script:FakeDevs[$Matches[1]]
    }
    if ($Uri -like '*/devices/chromeos?*') {
        $q = [Uri]::UnescapeDataString(([regex]::Match($Uri, '[?&]query=([^&]*)')).Groups[1].Value)
        $s = $q -replace '^id:', ''
        return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.serialNumber -eq $s } | ForEach-Object {
            $c = $_.PSObject.Copy(); $c.PSObject.Properties.Remove('recentUsers'); $c }) }
    }
    throw "unexpected call $Method $Uri"
}
function Get-CoreHash { (@($script:AssignPath, $script:IssuePath, $script:ConditionPath, $script:CartsPath, $script:GoogleChangesPath) | ForEach-Object { if (Test-Path -LiteralPath $_) { (Get-FileHash -LiteralPath $_).Hash } else { '-' } }) -join '+' }
$h0 = Get-CoreHash

# ---- the list, on its own
$l = ConvertTo-RecentUserList $script:FakeDevs.d1.recentUsers
XCheck 'four recent users, newest first, a personal account has no email' (@($l).Count -eq 4 -and $l[0].Email -eq 'made-up-1@example.org' -and -not $l[1].Email -and -not $l[1].Managed -and $l[3].Email -eq 'made-up-2@example.org') "$(@($l).Count)"
XCheck 'none from Google: an empty list' (@(ConvertTo-RecentUserList $null).Count -eq 0 -and @(ConvertTo-RecentUserList @()).Count -eq 0)
XCheck 'an entry with neither email nor personal type is left out' (@(ConvertTo-RecentUserList @([pscustomobject]@{ type = 'USER_TYPE_MANAGED' }, $null)).Count -eq 0)
$tx = (Format-RecentUsers -Users $l -Name 'X1 (S1)' -StudentMail 'nobody@example.org') -replace [regex]::Escape($mail), '<student>'
XCheck 'text: one numbered line each, the personal account named' ($tx -match '(?m)^\s+1\. made-up-1@example\.org\r?$' -and $tx -match '(?m)^\s+2\. \(personal account\)\r?$' -and $tx -match '(?m)^\s+4\. made-up-2@example\.org\r?$') $tx
XCheck '  says the student it is handed out to is not among them' ($tx -match "isn't among them" -and $tx -notmatch '<-') $tx
XCheck '  says it is shown only, not saved' ($tx -match 'shown only, not saved') $tx
XCheck 'no users (an empty list or nothing): says so, and that Google can lag' ((Format-RecentUsers -Users @() -Name 'X1') -match '^No recent users in Google for X1\.' -and (Format-RecentUsers -Users $null -Name 'X1') -match '^No recent users in Google for X1\.')

# ---- Manage > Device
$u = New-ManageWindow -Device $a1
& $u.DoFind
XCheck 'Manage > Device: a Recent users button by Touch history' ($u.DevRecent.Text -eq 'Recent users' -and $u.DevRecent.Top -eq $u.DevTouches.Top -and $u.DevRecent.Left -gt $u.DevTouches.Right -and $u.DevRecent.Right -le $u.Station.Right) "$($u.DevRecent.Bounds)"
XCheck '  on for a Chromebook found in Google' ($u.DevRecent.Enabled -and $u.Live.Device.DeviceId -eq 'd1') "$($u.Live.Device.DeviceId)"
$n0 = $script:Calls.Count
XClick $u.DevRecent
$r = $u.DevResult.Text
XCheck '  pressed: every account, newest first' ($r -match '(?m)^\s+1\. made-up-1@example\.org\r?$' -and $r -match '(?m)^\s+2\. \(personal account\)\r?$' -and $r -match '(?m)^\s+4\. made-up-2@example\.org\r?$') $r
XCheck '  the student it is handed out to is marked' ($r -match '(?m)^\s+3\. .+<- handed out to this student\r?$' -and $r -notmatch "isn't among them") ($r -replace [regex]::Escape($mail), '<student>')
XCheck '  named by asset ID and serial' ($r -like "Recent users of $a1 ($($sn[$a1]))*")
$new = @($script:Calls | Select-Object -Skip $n0)
XCheck '  one read of that device from Google, asking only for recentUsers' ($new.Count -ge 1 -and @($new | Where-Object { $_.Method -ne 'Get' }).Count -eq 0 -and @($new | Where-Object { $_.Uri -like '*/devices/chromeos/d1?*' -and [Uri]::UnescapeDataString($_.Uri) -like '*fields=deviceId,recentUsers' }).Count -eq 1) (@($new | ForEach-Object { $_.Uri }) -join ' ; ')

$u.Dev.Text = $a2; & $u.DoFind
XClick $u.DevRecent
XCheck 'a device with no recent users: says so' ($u.DevResult.Text -like "No recent users in Google for $a2*") $u.DevResult.Text
$u.Dev.Text = $a3; & $u.DoFind
XClick $u.DevRecent
XCheck 'a device not handed out: listed, nothing marked' ($u.DevResult.Text -match '1\. made-up-3@example\.org' -and $u.DevResult.Text -notmatch '<-' -and $u.DevResult.Text -notmatch "isn't among") $u.DevResult.Text
$script:FailDetail = $true
XClick $u.DevRecent
XCheck 'Google says no: said, nothing else' ($u.DevResult.Text -like 'RECENT USERS NOT READ: *Google said no (test).*') $u.DevResult.Text
$script:FailDetail = $false

$u.Dev.Text = 'ZZNOTHERE7'; & $u.DoFind
XCheck 'nothing found in Google: off' (-not $u.DevRecent.Enabled)
$u.Form.Dispose()

# ---- nothing kept
XCheck 'no station file changed by the look-ups' ((Get-CoreHash) -eq $h0)
$hits = @(Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -lt 20MB } | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue) -match 'made-up-[123]@example\.org' })
XCheck 'the accounts are written nowhere in data' ($hits.Count -eq 0) (@($hits | ForEach-Object { $_.Name }) -join ', ')

Write-Host "$script:XPass passed, $script:XFail failed"
