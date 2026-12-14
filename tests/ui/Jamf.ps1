# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Jamf (26-Jamf.ps1): the sign-in window, the token, iPads in audits and in
# Manage > Device. Jamf is faked: Invoke-JamfRequest is replaced below and
# records every call. Made-up serials and a made-up client; no student names
# or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Jamf ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) } | Select-Object -First 3)
XCheck 'three free tagged devices' ($free.Count -eq 3) "$($free.Count)"
$a1, $a2, $a3 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
[void](Set-DevicesType -AssetIds $free -Type 'iPad')
XCheck 'they are iPads now' (@($free | Where-Object { (Get-DeviceType $_) -eq 'iPad' }).Count -eq 3 -and (Test-JamfType 'iPad') -and -not (Test-JamfType 'Chromebook'))
Remove-JamfSignIn

function New-ClassicIpad($serial, $asset, [bool]$managed, [bool]$sup, [bool]$lost, $epoch) {
    [pscustomobject]@{
        general = [pscustomobject]@{ id = 7; display_name = "iPad $serial"; serial_number = $serial; model_display = 'iPad (9th generation)'; os_version = '17.5'; os_build = '21F79'
            managed = $managed; supervised = $sup; asset_tag = $asset; last_inventory_update_epoch = $epoch; battery_level = 81 }
        security = [pscustomobject]@{ lost_mode_enabled = $lost; activation_lock_enabled = $false }
        location = [pscustomobject]@{ username = 'made-up-user-1'; real_name = 'Made Up Person'; email_address = 'made-up-1@example.org'; building = 'Main'; room = '114' }
    }
}
$recent = [long]([DateTime]::UtcNow.AddHours(-3) - [DateTime]'1970-01-01').TotalMilliseconds
$stale = [long]([DateTime]::UtcNow.AddDays(-60) - [DateTime]'1970-01-01').TotalMilliseconds
$script:JamfDevs = @{
    $sn[$a1] = New-ClassicIpad $sn[$a1] $a1 $true $true $false $recent
    $sn[$a2] = New-ClassicIpad $sn[$a2] 'OTHER-9' $true $false $true $stale
    'JAMFONLY01' = New-ClassicIpad 'JAMFONLY01' '' $true $true $false $recent
}
$script:JCalls = New-Object System.Collections.ArrayList
function Invoke-JamfRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '')
    [void]$script:JCalls.Add(@{ Method = $Method; Uri = $Uri; Body = "$Body"; Token = $Token })
    if ($Uri -like '*/api/oauth/token') {
        if ("$Body" -match 'client_secret=good-secret' -and "$Body" -match 'grant_type=client_credentials') { return [pscustomobject]@{ access_token = 'JT-1'; expires_in = 1199 } }
        throw (New-Object System.Exception('Jamf did not accept the client ID or secret (or the API client is turned off).'))
    }
    if ($Method -ne 'Get') { throw "The station only reads Jamf: $Method $Uri" }
    if ($Token -ne 'JT-1') { throw "no token on $Uri" }
    if ($Uri -like '*/api/v1/jamf-pro-version') { return [pscustomobject]@{ version = '11.9.0' } }
    if ($Uri -match '/JSSResource/mobiledevices/serialnumber/(.+)$') {
        $s = [Uri]::UnescapeDataString($Matches[1])
        if ($script:JamfDevs.ContainsKey($s)) { return [pscustomobject]@{ mobile_device = $script:JamfDevs[$s] } }
        return $null
    }
    throw "unexpected call $Method $Uri"
}
function Invoke-GoogleRequest { param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json) throw 'Google is not part of this test.' }

# ---- not signed in
XCheck 'not signed in to begin with' (-not (Test-JamfReady))
$row = Get-AuditRow $a1
XCheck 'not signed in: a tagged iPad stays station only, no Jamf call' ($row.StationOnly -and -not $row.Device -and $script:JCalls.Count -eq 0 -and (@(Get-AuditCells $row))[3] -eq 'iPad: station only') "$((@(Get-AuditCells $row))[3])"

# ---- the sign-in window
$mi = @($mnuSetup.DropDownItems | ForEach-Object { $_.Text })
$gi = [Array]::IndexOf($mi, 'Google sign-in...')
XCheck 'Setup > Jamf sign-in... right after Google sign-in...' ($gi -ge 0 -and $mi[$gi + 1] -eq 'Jamf sign-in...') ($mi -join ' | ')
Show-JamfDialog -Test {
    param($u)
    XCheck 'window: not signed in, Sign out off, secret hidden' ($u.State.Text -like 'Not signed in*' -and -not $u.SignOut.Enabled -and $u.Secret.UseSystemPasswordChar)
    $u.Url.Text = 'example-district.jamfcloud.com/'; $u.ClientId.Text = 'client-abc'; $u.Secret.Text = 'wrong-secret'
    $ok = & $u.DoSave
    XCheck '  wrong secret: not saved, says why' (-not $ok -and -not (Test-JamfReady) -and $u.State.Text -like 'NOT SAVED: Jamf did not accept*') $u.State.Text
    $u.Secret.Text = 'good-secret'
    $ok = & $u.DoSave
    XCheck '  right secret: saved, version shown, https added' ($ok -and (Test-JamfReady) -and $u.State.Text -match 'Signed in to https://example-district\.jamfcloud\.com \(Jamf Pro 11\.9\.0\)\. Saved\.' -and $u.SignOut.Enabled -and $u.Secret.Text -eq '') $u.State.Text
}
$raw = Get-Content -LiteralPath $script:JamfSignInPath -Raw
$s = Read-JamfSignIn
XCheck 'the saved file holds no plain secret, and reads back' ($raw -notmatch 'good-secret' -and $s.Secret -eq 'good-secret' -and $s.ClientId -eq 'client-abc' -and $s.Url -eq 'https://example-district.jamfcloud.com')
XCheck 'it is in data\ (git-ignored), not in the backups' ((Split-Path -Parent $script:JamfSignInPath) -eq (Split-Path -Parent $script:AssignPath) -and @(Get-BackupFiles) -notcontains $script:JamfSignInPath)
Show-JamfDialog -Test {
    param($u)
    XCheck 'reopened: address and client ID filled, secret box empty' ($u.Url.Text -eq 'https://example-district.jamfcloud.com' -and $u.ClientId.Text -eq 'client-abc' -and $u.Secret.Text -eq '' -and $u.State.Text -like 'Signed in as API client client-abc*')
    $ok = & $u.DoSave
    XCheck '  Test and save with the box empty keeps the saved secret' ($ok -and (Read-JamfSignIn).Secret -eq 'good-secret') $u.State.Text
}

# ---- look-ups
$script:JCalls.Clear(); $script:JamfAccess = $null
$d = Find-JamfMobileDevice $sn[$a1]
XCheck 'look-up by serial: managed, supervised, OS with build, building / room' ($d.Source -eq 'Jamf' -and $d.Status -eq 'Jamf: Managed, supervised' -and $d.OsVersion -eq '17.5 (21F79)' -and $d.Location -eq 'Main / 114' -and $d.AssetId -eq $a1 -and $d.Model -eq 'iPad (9th generation)') "$($d.Status) | $($d.OsVersion) | $($d.Location)"
XCheck '  the user fields are not read' (-not ($d.PSObject.Properties.Name -match 'user|real|email'))
$null = Find-JamfMobileDevice $sn[$a2]
XCheck '  one token for both look-ups' (@($script:JCalls | Where-Object { $_.Uri -like '*/api/oauth/token' }).Count -eq 1)
XCheck '  not in Jamf: $null' ($null -eq (Find-JamfMobileDevice $sn[$a3]))

# ---- audits
$script:JCalls.Clear()
$r1 = Get-AuditRow $a1
XCheck 'audit, iPad in order: no flags, Jamf status' ($r1.Device.Source -eq 'Jamf' -and -not @($r1.Flags).Count -and -not $r1.StationOnly) (@($r1.Flags) -join '; ')
$c1 = @(Get-AuditCells $r1)
XCheck '  cells: status, OS, last update, building / room' ($c1[3] -eq 'Jamf: Managed, supervised' -and $c1[4] -eq '17.5 (21F79)' -and $c1[7] -and $c1[8] -eq 'Main / 114') ($c1 -join '|')
$r2 = Get-AuditRow $a2
$f2 = @($r2.Flags)
XCheck 'audit, iPad with problems: not supervised, Lost Mode, other asset tag, stale' (($f2 -contains 'Not supervised') -and ($f2 -contains 'Lost Mode on') -and ($f2 -contains 'Jamf has asset tag OTHER-9') -and @($f2 | Where-Object { $_ -match '^No Jamf update for \d+ days$' }).Count -eq 1) ($f2 -join '; ')
$r3 = Get-AuditRow $a3
XCheck 'audit, iPad not in Jamf: flagged, NOT IN JAMF' ($r3.NotInJamf -and -not $r3.Device -and @($r3.Flags) -contains 'Not in Jamf' -and (@(Get-AuditCells $r3))[3] -eq 'NOT IN JAMF') (@($r3.Flags) -join '; ')
$r4 = Get-AuditRow 'JAMFONLY01'
XCheck 'audit, a serial only Jamf knows: found there, not tagged here, no asset tag' ($r4.Device.Source -eq 'Jamf' -and @($r4.Flags) -contains 'Not tagged here' -and -not $r4.Problem) (@($r4.Flags) -join '; ')
XCheck 'every Jamf call was a read (one token request apart)' (-not @($script:JCalls | Where-Object { $_.Method -ne 'Get' -and $_.Uri -notlike '*/api/oauth/token' }).Count)
XCheck '  and named only serials' (-not @($script:JCalls | Where-Object { $_.Uri -match 'JSSResource' -and $_.Uri -notmatch "serialnumber/($([regex]::Escape($sn[$a1]))|$([regex]::Escape($sn[$a2]))|$([regex]::Escape($sn[$a3]))|JAMFONLY01)$" }).Count)

$ap = Join-Path $script:AuditsDir 'audit-jamf-test.csv'
if (Test-Path -LiteralPath $ap) { Remove-Item -LiteralPath $ap }
foreach ($r in @($r1, $r2, $r3)) { Add-AuditFileRow $ap $r }
$back = @(Read-AuditFile $ap)
XCheck 'saved and read back: Jamf status, not in Jamf' ($back.Count -eq 3 -and $back[0].Device.Source -eq 'Jamf' -and (@(Get-AuditCells $back[0]))[8] -eq 'Main / 114' -and $back[2].NotInJamf -and (@(Get-AuditCells $back[2]))[3] -eq 'NOT IN JAMF') "$((@(Get-AuditCells $back[0])) -join '|')"
$pg = Export-AuditPage $back
$html = Get-Content -LiteralPath $pg.Path -Raw
XCheck '  the page counts Jamf statuses' ($html -match 'Jamf: Managed, supervised 1' -and $html -match 'NOT IN JAMF 1' -and $html -match '<th>Status</th>')
Remove-Item -LiteralPath $pg.Path, $ap -ErrorAction SilentlyContinue

# ---- Manage > Device
$tx = Format-JamfLookup $sn[$a2] (Find-JamfMobileDevice $sn[$a2])
XCheck 'Manage text: in Jamf, Lost Mode, read only' ($tx -like 'IN JAMF*' -and $tx -match 'LOST MODE IS ON' -and $tx -match 'Status:\s+Managed, not supervised' -and $tx -match 'Read only') $tx
XCheck '  not in Jamf' ((Format-JamfLookup 'X1' $null) -like 'NOT IN JAMF*')

# ---- signing out
Show-JamfDialog -Test { param($u) & $u.DoSignOut; XCheck 'Sign out deletes the saved secret' (-not (Test-JamfReady) -and -not (Test-Path -LiteralPath $script:JamfSignInPath) -and $u.State.Text -like 'Signed out*') $u.State.Text }
$script:JCalls.Clear()
$row = Get-AuditRow $a1
XCheck 'signed out: station only again, no call' ($row.StationOnly -and $script:JCalls.Count -eq 0)

Write-Host "$script:XPass passed, $script:XFail failed"
