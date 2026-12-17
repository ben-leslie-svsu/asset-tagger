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

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not (Get-DeviceCart $_) } | Select-Object -First 5)
XCheck 'five free tagged devices' ($free.Count -eq 5) "$($free.Count)"
$a1, $a2, $a3, $a4, $a5 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
[void](Set-DevicesType -AssetIds @($a1, $a2, $a3) -Type 'iPad')
[void](Set-DevicesType -AssetIds @($a4, $a5) -Type 'Mac')
XCheck 'three iPads and two Macs now' (@($a1, $a2, $a3 | Where-Object { (Get-DeviceType $_) -eq 'iPad' }).Count -eq 3 -and (Get-DeviceType $a4) -eq 'Mac' -and (Test-JamfType 'iPad') -and (Test-JamfType 'Mac') -and -not (Test-JamfType 'Chromebook'))
XCheck '  kinds: iPad mobile, Mac computer, Chromebook none' ((Get-JamfKind 'iPad') -eq 'mobile' -and (Get-JamfKind 'Mac') -eq 'computer' -and (Get-JamfKind 'Chromebook') -eq '')
Remove-JamfSignIn

function New-ClassicIpad($serial, $asset, [bool]$managed, [bool]$sup, [bool]$lost, $epoch) {
    [pscustomobject]@{
        general = [pscustomobject]@{ id = 7; display_name = "iPad $serial"; serial_number = $serial; model_display = 'iPad (9th generation)'; os_version = '17.5'; os_build = '21F79'
            managed = $managed; supervised = $sup; asset_tag = $asset; last_inventory_update_epoch = $epoch; battery_level = 81 }
        security = [pscustomobject]@{ lost_mode_enabled = $lost; activation_lock_enabled = $false }
        location = [pscustomobject]@{ username = 'made-up-user-1'; real_name = 'Made Up Person'; email_address = 'made-up-1@example.org'; building = 'Main'; room = '114' }
        purchasing = [pscustomobject]@{ po_number = '' }
    }
}
function New-ClassicMac($serial, $asset, [bool]$managed, [bool]$ade, [string]$fv, $epoch) {
    [pscustomobject]@{
        general = [pscustomobject]@{ id = 31; name = "Mac $serial"; serial_number = $serial; asset_tag = $asset; remote_management = [pscustomobject]@{ managed = $managed }
            supervised = $true; last_contact_time_epoch = $epoch; report_date_epoch = $epoch; management_status = [pscustomobject]@{ enrolled_via_dep = $ade } }
        hardware = [pscustomobject]@{ model = 'MacBook Air (M2, 2022)'; os_version = '15.2'; os_build = '24C101'
            storage = @([pscustomobject]@{ disk = 'disk0'; partitions = @([pscustomobject]@{ name = 'Macintosh HD (Boot Partition)'; type = 'boot'; filevault2_status = $fv }) }) }
        location = [pscustomobject]@{ username = 'made-up-user-2'; real_name = 'Made Up Person'; building = ''; room = 'Lab 2 #4' }
        purchasing = [pscustomobject]@{ po_number = 'PO-OLD-1' }
    }
}
$recent = [long]([DateTime]::UtcNow.AddHours(-3) - [DateTime]'1970-01-01').TotalMilliseconds
$stale = [long]([DateTime]::UtcNow.AddDays(-60) - [DateTime]'1970-01-01').TotalMilliseconds
$script:JamfDevs = @{
    $sn[$a1] = New-ClassicIpad $sn[$a1] $a1 $true $true $false $recent
    $sn[$a2] = New-ClassicIpad $sn[$a2] 'OTHER-9' $true $false $true $stale
    'JAMFONLY01' = New-ClassicIpad 'JAMFONLY01' '' $true $true $false $recent
}
$script:JamfMacs = @{
    $sn[$a4] = New-ClassicMac $sn[$a4] '' $true $true 'Encrypted' $recent
    $sn[$a5] = New-ClassicMac $sn[$a5] $a5 $true $false 'Not Encrypted' $stale
}
$script:JPut = New-Object System.Collections.ArrayList
$script:JPutFail = ''
$script:JCalls = New-Object System.Collections.ArrayList
function Invoke-JamfRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Xml)
    [void]$script:JCalls.Add(@{ Method = $Method; Uri = $Uri; Body = "$Body"; Token = $Token; Xml = [bool]$Xml })
    if ($Uri -like '*/api/oauth/token') {
        if ("$Body" -notmatch 'grant_type=client_credentials') { throw 'bad grant' }
        if ("$Body" -match 'client_id=client-abc&client_secret=good-secret') { return [pscustomobject]@{ access_token = 'JT-1'; expires_in = 1199 } }
        if ("$Body" -match 'client_id=client-rw&client_secret=write-secret') { return [pscustomobject]@{ access_token = 'JW-1'; expires_in = 1199 } }
        throw (New-Object System.Exception('Jamf did not accept the client ID or secret (or the API client is turned off).'))
    }
    if ($Method -eq 'Put') {
        if ($Token -ne 'JW-1') { throw "a change without the update client: $Uri" }
        if (-not $Xml) { throw 'not XML' }
        if ($script:JPutFail) { throw (New-Object System.Exception($script:JPutFail)) }
        [void]$script:JPut.Add(@{ Uri = $Uri; Body = [xml]"$Body" })
        return ''
    }
    if ($Method -ne 'Get') { throw "unexpected $Method $Uri" }
    if ($Token -ne 'JT-1' -and $Token -ne 'JW-1') { throw "no token on $Uri" }
    if ($Uri -like '*/api/v1/jamf-pro-version') { return [pscustomobject]@{ version = '11.9.0' } }
    if ($Uri -like '*/JSSResource/buildings') { return [pscustomobject]@{ buildings = @([pscustomobject]@{ id = 1; name = 'Main' }, [pscustomobject]@{ id = 2; name = 'North School' }) } }
    if ($Uri -match '/JSSResource/mobiledevices/serialnumber/(.+)$') {
        $s = [Uri]::UnescapeDataString($Matches[1])
        if ($script:JamfDevs.ContainsKey($s)) { return [pscustomobject]@{ mobile_device = $script:JamfDevs[$s] } }
        return $null
    }
    if ($Uri -match '/JSSResource/computers/serialnumber/(.+)$') {
        $s = [Uri]::UnescapeDataString($Matches[1])
        if ($script:JamfMacs.ContainsKey($s)) { return [pscustomobject]@{ computer = $script:JamfMacs[$s] } }
        return $null
    }
    if ($Uri -match '/api/v2/mobile-devices/7/detail$') {
        return [pscustomobject]@{ ios = [pscustomobject]@{
            configurationProfiles = @([pscustomobject]@{ displayName = 'Wi-Fi Students'; version = '3'; uuid = 'U1'; identifier = 'org.example.wifi' }, [pscustomobject]@{ displayName = 'Restrictions'; version = '1'; uuid = 'U2'; identifier = 'org.example.r' })
            applications = @([pscustomobject]@{ name = 'Zeta Notes'; identifier = 'z'; version = '200'; shortVersion = '2.0' }, [pscustomobject]@{ name = 'Alpha Reader'; identifier = 'a'; version = '9'; shortVersion = '' }) } }
    }
    if ($Uri -match '/JSSResource/mobiledevices/id/7/subset/MobileDeviceGroups$') { return [pscustomobject]@{ mobile_device = [pscustomobject]@{ mobile_device_groups = @([pscustomobject]@{ id = 4; name = 'Grade 3 iPads' }) } } }
    if ($Uri -match '/api/v1/computers-inventory/31\?section=CONFIGURATION_PROFILES&section=APPLICATIONS$') {
        return [pscustomobject]@{ id = '31'
            configurationProfiles = @([pscustomobject]@{ id = 1; username = 'made-up-user-2'; lastInstalled = '2026-12-01T15:00:00Z'; removable = $false; displayName = 'FileVault Escrow'; profileIdentifier = 'p'; uuid = 'u' })
            applications = @([pscustomobject]@{ name = 'Safari.app'; version = '18.2'; macAppStore = $false; updateAvailable = $false }, [pscustomobject]@{ name = 'Keynote.app'; version = '14.3'; macAppStore = $true; updateAvailable = $true }) }
    }
    if ($Uri -match '/JSSResource/computermanagement/id/31$') {
        if ($script:JMgmtFail) { throw (New-Object System.Exception('This API client may not read that.')) }
        return [pscustomobject]@{ computer_management = [pscustomobject]@{ policies = @([pscustomobject]@{ id = 9; name = 'Install Printers'; triggers = 'CHECKIN' }); static_groups = @([pscustomobject]@{ id = 2; name = 'Lab Macs' }); smart_groups = @([pscustomobject]@{ id = 3; name = 'macOS 15' }) } }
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
    XCheck '  wrong secret: not saved, says why' (-not $ok -and -not (Test-JamfReady) -and $u.State.Text -like 'NOT SAVED: look-up client: Jamf did not accept*') $u.State.Text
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
XCheck 'Manage text: in Jamf, Lost Mode' ($tx -like 'IN JAMF*' -and $tx -match 'LOST MODE IS ON' -and $tx -match 'Status:\s+Managed, not supervised') $tx
XCheck '  not in Jamf' ((Format-JamfLookup 'X1' $null) -like 'NOT IN JAMF*')

# ---- Macs
$script:JCalls.Clear()
$m4 = Find-JamfDevice -Serial $sn[$a4] -Kind 'computer'
XCheck 'Mac look-up: computer, managed, OS with build, FileVault on, ADE, PO' ($m4.Kind -eq 'computer' -and $m4.Managed -and $m4.OsVersion -eq '15.2 (24C101)' -and $m4.FileVault -eq $true -and $m4.Ade -eq $true -and $m4.PoNumber -eq 'PO-OLD-1' -and $m4.Model -like 'MacBook Air*' -and $m4.LastContact) "$($m4.OsVersion) | $($m4.FileVault) | $($m4.Ade)"
XCheck '  asked the computers endpoint only' (@($script:JCalls | Where-Object { $_.Uri -match 'JSSResource' }).Count -eq 1 -and $script:JCalls[-1].Uri -match '/JSSResource/computers/serialnumber/')
XCheck '  the user fields are not read' (-not ($m4.PSObject.Properties.Name -match 'user|real|email'))
$r5 = Get-AuditRow $a5
$f5 = @($r5.Flags)
XCheck 'audit, Mac with problems: FileVault off, not ADE, stale check-in; no supervised flag' ($r5.Device.Kind -eq 'computer' -and ($f5 -contains 'FileVault off') -and ($f5 -contains 'Not enrolled through Automated Device Enrollment') -and @($f5 | Where-Object { $_ -match '^No Jamf check-in for \d+ days$' }).Count -eq 1 -and -not ($f5 -contains 'Not supervised')) ($f5 -join '; ')
$r4m = Get-AuditRow $a4
XCheck 'audit, Mac with no asset tag in Jamf: flagged' (@($r4m.Flags) -contains 'No asset tag in Jamf') (@($r4m.Flags) -join '; ')
$mt = Format-JamfLookup $sn[$a5] $r5.Device
XCheck 'Manage text for a Mac: check-in, FileVault OFF, not ADE' ($mt -match 'Check-in:' -and $mt -match 'FileVault:\s+OFF' -and $mt -match 'NOT through Automated') $mt
$ru = Get-AuditRow 'JAMFONLY01'
XCheck 'an unknown serial is tried as an iPad, then as a Mac' ($ru.Device.Kind -eq 'mobile')

# ---- Profiles, apps (Manage > Device): read only, never saved
$script:JCalls.Clear(); $script:JMgmtFail = $false
$su = Get-JamfDeviceSetup (Find-JamfDevice -Serial $sn[$a1] -Kind 'mobile')
$names = @($su.Rows | ForEach-Object { "$($_.What):$($_.Name):$($_.Detail)" })
XCheck 'iPad: profiles, then apps, then groups, each by name' (($names -join '|') -eq 'Profile:Restrictions:version 1|Profile:Wi-Fi Students:version 3|App:Alpha Reader:9|App:Zeta Notes:2.0|Group:Grade 3 iPads:' -and -not @($su.Missed).Count) ($names -join '|')
XCheck '  the result box count' ((Format-JamfSetupCount $su) -eq 'Jamf: 2 profiles, 2 apps, 1 group.') (Format-JamfSetupCount $su)
XCheck '  read only, with the look-up client' (-not @($script:JCalls | Where-Object { $_.Method -ne 'Get' -and $_.Uri -notlike '*/api/oauth/token' }).Count -and -not @($script:JCalls | Where-Object { $_.Method -eq 'Get' -and $_.Token -ne 'JT-1' }).Count)
$sm = Get-JamfDeviceSetup $m4
$mn = @($sm.Rows | ForEach-Object { "$($_.What):$($_.Name)" })
XCheck 'Mac: profile, policy, apps, static and smart groups' (($mn -join '|') -eq 'Profile:FileVault Escrow|Policy:Install Printers|App:Keynote.app|App:Safari.app|Group:Lab Macs|Group:macOS 15') ($mn -join '|')
XCheck '  App Store and update shown; policy trigger; install date' ((@($sm.Rows | Where-Object { $_.Name -eq 'Keynote.app' })[0].Detail -eq '14.3 (App Store), update available') -and (@($sm.Rows | Where-Object { $_.What -eq 'Policy' })[0].Detail -eq 'CHECKIN') -and (@($sm.Rows | Where-Object { $_.What -eq 'Profile' })[0].Detail -like 'installed *')) (($sm.Rows | ForEach-Object { $_.Detail }) -join '|')
XCheck '  the profile''s user field is not read' (-not @($sm.Rows | Where-Object { "$($_.Name) $($_.Detail)" -match 'made-up-user' }).Count)
XCheck '  count with a policy' ((Format-JamfSetupCount $sm) -eq 'Jamf: 1 profile, 1 policy, 2 apps, 2 groups.') (Format-JamfSetupCount $sm)
$script:JMgmtFail = $true
$sf = Get-JamfDeviceSetup $m4
XCheck 'Mac, policies not allowed: profiles and apps still shown, says what was not read' (@($sf.Rows).Count -eq 3 -and (Format-JamfSetupCount $sf) -like '*Not read: policies and groups (This API client may not read that.)*') (Format-JamfSetupCount $sf)
$script:JMgmtFail = $false
Show-JamfSetupWindow -Device $m4 -Setup $sm -Title 'TEST-MAC' -Test {
    param($u)
    XCheck 'window: every row, title, What picker has only what is there' ($u.List.Items.Count -eq 6 -and $u.Dialog.Text -eq 'Profiles and apps: TEST-MAC' -and (@($u.What.Items) -join ',') -eq 'Everything,Profiles,Policies,Apps,Groups' -and $u.Say.Text -eq 'Showing 6 of 6.') "$($u.List.Items.Count) | $(@($u.What.Items) -join ',') | $($u.Say.Text)"
    $u.Find.Text = 'key'
    XCheck '  Find narrows it' ($u.List.Items.Count -eq 1 -and $u.List.Items[0].SubItems[1].Text -eq 'Keynote.app' -and $u.Say.Text -eq 'Showing 1 of 6.')
    $u.Find.Text = ''; $u.What.SelectedIndex = 3
    XCheck '  Apps only' ($u.List.Items.Count -eq 2 -and @($u.List.Items | Where-Object { $_.Text -ne 'App' }).Count -eq 0)
    XCheck '  it resizes with the window' ($u.Dialog.FormBorderStyle -eq 'Sizable' -and "$($u.List.Anchor)" -eq 'Top, Bottom, Left, Right')
}
XCheck 'nothing about profiles or apps was saved' (-not @(Get-ChildItem -LiteralPath (Split-Path -Parent $script:AssignPath) -File | Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-1) -and (Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue) -match 'Keynote|Grade 3 iPads' }).Count)

# ---- Update Jamf: no update client yetXCheck 'no update client: Update Jamf is off' (-not (Test-JamfWriteReady))
$script:JCalls.Clear()
$nr = Invoke-StationGoogleSync -AssetId $a1 -Kind 'HandOut'
XCheck '  a hand-out of an iPad sends nothing, no retry' ($nr.Ok -and $nr.Text -eq '' -and -not @($script:JCalls | Where-Object { $_.Method -eq 'Put' }).Count -and -not (Get-GooglePending).ContainsKey($a1)) $nr.Text

# ---- the update client
Show-JamfDialog -Test {
    param($u)
    $u.WriteId.Text = 'client-rw'
    $ok = & $u.DoSave
    XCheck 'update client with no secret: not saved' (-not $ok -and $u.State.Text -like "NOT SAVED: type the update client*" -and -not (Test-JamfWriteReady)) $u.State.Text
    $u.WriteSecret.Text = 'wrong'
    $ok = & $u.DoSave
    XCheck '  wrong secret: not saved, says which client' (-not $ok -and $u.State.Text -like 'NOT SAVED: update client: Jamf did not accept*') $u.State.Text
    $u.WriteSecret.Text = 'write-secret'
    $ok = & $u.DoSave
    XCheck '  right secret: saved, both clients, look-up secret kept' ($ok -and (Test-JamfWriteReady) -and (Read-JamfSignIn).Secret -eq 'good-secret' -and $u.State.Text -match 'update client signed in too' -and $u.WriteSecret.Text -eq '') $u.State.Text
}
$raw = Get-Content -LiteralPath $script:JamfSignInPath -Raw
XCheck '  neither secret is in the file as text' ($raw -notmatch 'write-secret' -and $raw -notmatch 'good-secret' -and (Read-JamfSignIn).WriteSecret -eq 'write-secret')

# ---- Update Jamf: a hand-out (made-up student, in memory only)
$script:IssuedByAsset[$a1] = @{ StudentId = 'TEST-STU-1'; Name = 'x'; At = '2026-12-14T10:00:00Z' }
$oldPlace = $script:PlaceByAsset[$a1]
$script:PlaceByAsset[$a1] = @{ StudentId = 'TEST-STU-1'; Action = 'Issued'; School = 'North School'; Location = 'North School'; OU = ''; At = '2026-12-14T10:00:00Z' }
$plan = Get-JamfUpdatePlan -AssetId $a1 -Device (Find-JamfDevice -Serial $sn[$a1] -Kind 'mobile') -Kind 'HandOut' -Buildings @('Main', 'North School')
$pf = @{}; foreach ($p in $plan) { $pf[$p.Field] = $p }
XCheck 'plan: asset tag already right (not sent), username = student ID, building North School' (-not $pf.AssetTag.Send -and $pf.Username.Send -and $pf.Username.New -eq 'TEST-STU-1' -and $pf.Building.Send -and $pf.Building.New -eq 'North School') (($plan | ForEach-Object { "$($_.Field)=$($_.New)/$($_.Send)" }) -join ' ')
$script:JCalls.Clear(); $script:JPut.Clear()
$hr = Invoke-StationGoogleSync -AssetId $a1 -Kind 'HandOut'
XCheck 'hand-out of an iPad: Jamf updated, said so' ($hr.Ok -and $hr.Text -like 'Jamf updated:*user*building*' -and $script:JPut.Count -eq 1) $hr.Text
$x = $script:JPut[0].Body
XCheck '  one PUT to the mobile device by serial, XML: username and building only' ($script:JPut[0].Uri -match "/JSSResource/mobiledevices/serialnumber/$([regex]::Escape($sn[$a1]))$" -and $x.mobile_device.location.username -eq 'TEST-STU-1' -and $x.mobile_device.location.building -eq 'North School' -and -not $x.mobile_device.general -and -not $x.mobile_device.location.real_name -and -not $x.mobile_device.location.email_address) $x.OuterXml
XCheck '  no Google call, Google untouched' (-not @($script:JCalls | Where-Object { $_.Uri -match 'google' }).Count)
$log = @(Import-Csv -LiteralPath $script:JamfChangesPath)
XCheck '  logged in jamf-changes.csv, google-changes columns' (@($log | Where-Object { $_.AssetID -eq $a1 -and $_.Field -eq 'Username' -and $_.Result -eq 'sent' }).Count -eq 1 -and ((Get-Content -LiteralPath $script:JamfChangesPath -TotalCount 1) -eq 'TimestampUtc,AssetID,Serial,DeviceID,Field,Before,After,Result,Operator'))
XCheck '  in the backups and the touch history' ((@(Get-BackupFiles) -contains $script:JamfChangesPath) -and @(Get-TouchRows -AssetId $a1 | Where-Object { $_.Kind -eq 'Jamf' -and $_.What -like 'Jamf: username*' }).Count -eq 1)

# a building Jamf doesn't have: not sent, said so
$script:PlaceByAsset[$a1].School = 'Nowhere Elementary'
$plan = Get-JamfUpdatePlan -AssetId $a1 -Device (Find-JamfDevice -Serial $sn[$a1] -Kind 'mobile') -Kind 'HandOut' -Buildings @('Main')
$b = @($plan | Where-Object { $_.Field -eq 'Building' })[0]
XCheck 'a school Jamf has no building for: not sent, says so' (-not $b.Send -and $b.Note -like 'Jamf has no building named Nowhere Elementary*') $b.Note

# ---- a check-in of a Mac: username cleared, missing asset tag filled
$script:JCalls.Clear(); $script:JPut.Clear()
$cr = Invoke-StationGoogleSync -AssetId $a4 -Kind 'CheckIn'
$x = if ($script:JPut.Count) { $script:JPut[0].Body } else { $null }
XCheck 'check-in of a Mac: PUT to the computer, username cleared, asset tag filled, nothing else' ($cr.Ok -and $script:JPut.Count -eq 1 -and $script:JPut[0].Uri -match '/JSSResource/computers/serialnumber/' -and $x.computer.general.asset_tag -eq $a4 -and $x.computer.location.username -eq '' -and -not $x.computer.location.building -and -not $x.computer.purchasing) "$($cr.Text) | $(if ($x) { $x.OuterXml })"

# ---- a Mac out of a cart: the old slot label in Room is cleared
$plan = Get-JamfUpdatePlan -AssetId $a4 -Device $m4 -Kind 'HandOut' -Buildings @('Main')
$rm = @($plan | Where-Object { $_.Field -eq 'Room' })[0]
XCheck 'a slot label left in Room is cleared when not in a cart' ($rm -and $rm.Send -and $rm.New -eq '') "$($rm.Now)"
XCheck '  Jamf''s PO number is kept' (-not @($plan | Where-Object { $_.Field -eq 'PoNumber' }).Count)

# ---- Jamf refuses: retry list, then the background retry sends it
$script:JPutFail = 'Jamf refused the change: Invalid building'
$fr = Invoke-StationGoogleSync -AssetId $a1 -Kind 'HandOut'
XCheck 'refused: JAMF NOT UPDATED, on the retry list, logged failed' (-not $fr.Ok -and $fr.Text -like 'JAMF NOT UPDATED: Jamf refused*retry list*' -and (Get-GooglePending).ContainsKey($a1) -and (Get-GooglePending)[$a1].Error -like 'Jamf:*' -and @(Import-Csv -LiteralPath $script:JamfChangesPath | Where-Object { $_.AssetID -eq $a1 -and $_.Result -like 'failed*' }).Count -ge 1) $fr.Text
$script:JPutFail = ''
$oldUg = $cfg.UpdateGoogleOnHandOut; $cfg['UpdateGoogleOnHandOut'] = $true
$script:GoogleRetryNext = @{}
$script:JPut.Clear()
$done = @(Invoke-GooglePendingAutoRetry -Max 3)
XCheck 'background retry: Jamf told, off the list, no Google sign-in needed' ($done.Count -eq 1 -and $done[0].AssetId -eq $a1 -and $done[0].Ok -and $script:JPut.Count -eq 1 -and -not (Get-GooglePending).ContainsKey($a1)) (($done | ForEach-Object { "$($_.AssetId): $($_.Text)" }) -join ' / ')
$cfg['UpdateGoogleOnHandOut'] = $oldUg
$script:IssuedByAsset.Remove($a1)
if ($oldPlace) { $script:PlaceByAsset[$a1] = $oldPlace } else { $script:PlaceByAsset.Remove($a1) }
XCheck 'no call ever sent a name or email' (-not @($script:JCalls | Where-Object { $_.Body -match 'real_name|email|Made Up' }).Count)

# ---- signing out
Show-JamfDialog -Test { param($u) & $u.DoSignOut; XCheck 'Sign out deletes the saved secret' (-not (Test-JamfReady) -and -not (Test-Path -LiteralPath $script:JamfSignInPath) -and $u.State.Text -like 'Signed out*') $u.State.Text }
$script:JCalls.Clear()
$row = Get-AuditRow $a1
XCheck 'signed out: station only again, no call' ($row.StationOnly -and $script:JCalls.Count -eq 0)

Write-Host "$script:XPass passed, $script:XFail failed"
