# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Nothing here reaches Google: every call goes through Invoke-GoogleRequest,
# replaced below. The client file is a made-up one in the sandbox.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Google Admin (offline) ==="

XCheck 'sign-in file is in the sandbox' ($script:GoogleSignInPath -like "$($script:UiTestSandbox)*") $script:GoogleSignInPath
XCheck 'Chrome device scope only' ((($script:GoogleScopes -join ' ') -like '*/auth/admin.directory.device.chromeos') -and $script:GoogleScopes.Count -eq 3 -and -not (@($script:GoogleScopes | Where-Object { $_ -match 'orgunit|directory\.user|directory\.group|readonly' }).Count))
XCheck 'change log is in the sandbox and the backups' ($script:GoogleChangesPath -like "$($script:UiTestSandbox)*" -and (@(Get-BackupFiles) -contains $script:GoogleChangesPath)) $script:GoogleChangesPath
XCheck 'not in the backups' (-not (@(Get-BackupFiles) -contains $script:GoogleSignInPath))

# PKCE: RFC 7636's own example.
XCheck 'PKCE challenge (RFC 7636 example)' ((Get-PkceChallenge 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk') -eq 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM')
$r1 = New-RandomUrlText 48; $r2 = New-RandomUrlText 48
XCheck 'random text is url-safe and new each time' ($r1 -match '^[A-Za-z0-9_-]{60,}$' -and $r1 -ne $r2) $r1

# No client file yet.
XCheck 'no client file: says so' ((Get-GoogleSignInText) -like 'Not set up*') (Get-GoogleSignInText)
$dir = Split-Path -Parent $script:AssignPath
$web = Join-Path $dir 'client_secret_web.json'
Set-Content -LiteralPath $web -Value '{"web":{"client_id":"x.apps.googleusercontent.com","client_secret":"s"}}' -Encoding UTF8
$err = ''; try { $null = Read-GoogleClient $web } catch { $err = $_.Exception.Message }
XCheck 'a web client file is refused' ($err -like '*Desktop app*') $err
Remove-Item -LiteralPath $web
$cf = Join-Path $dir 'client_secret_test.json'
Set-Content -LiteralPath $cf -Value '{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test-secret","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","redirect_uris":["http://localhost"]}}' -Encoding UTF8
XCheck 'finds the client file in the data folder' ((Find-GoogleClientFile) -eq $cf) (Find-GoogleClientFile)
$c = Read-GoogleClient $cf
XCheck 'reads it' ($c.Id -eq '123-test.apps.googleusercontent.com' -and $c.TokenUri -eq 'https://oauth2.googleapis.com/token')
XCheck 'client file found: not signed in' ((Get-GoogleSignInText) -eq 'Not signed in.') (Get-GoogleSignInText)

$u = Get-GoogleAuthUrl -Client $c -RedirectUri 'http://127.0.0.1:5555' -Challenge 'CH' -State 'ST'
XCheck 'auth URL' ($u -like 'https://accounts.google.com/o/oauth2/auth?client_id=123-test*' -and $u -like '*redirect_uri=http%3A%2F%2F127.0.0.1%3A5555*' -and $u -like '*code_challenge_method=S256*' -and $u -like '*access_type=offline*' -and $u -like '*admin.directory.device.chromeos&*' -and $u -notlike '*test-secret*') $u

$q = ConvertFrom-QueryString '?code=4%2F0Ab_c&state=xyz&scope=email+openid'
XCheck 'query string' ($q.code -eq '4/0Ab_c' -and $q.state -eq 'xyz' -and $q.scope -eq 'email openid')
$jwt = 'h.' + (ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes('{"email":"tech@svsu.org","sub":"1"}'))) + '.sig'
XCheck 'email from the ID token' ((Get-JwtEmail $jwt) -eq 'tech@svsu.org')

# The whole sign-in, with a pretend browser and a pretend Google.
$script:Calls = New-Object System.Collections.ArrayList
$script:GrantScope = 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/admin.directory.device.chromeos'
$script:FakeD9 = $null
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:Calls.Add(@{ Method = $Method; Uri = $Uri; Body = $Body; Token = $Token; Json = [bool]$Json })
    if ($Uri -like '*/token') {
        if ($Body.grant_type -eq 'authorization_code') {
            return [pscustomobject]@{ access_token = 'AT-1'; expires_in = 3599; refresh_token = 'RT-secret-123'; scope = $script:GrantScope; id_token = $jwt }
        }
        if ($script:RefreshFails) { $e = New-Object System.Exception('Google said (400): invalid_grant: Token has been expired or revoked.'); $e.Data['Status'] = 400; $e.Data['GoogleMessage'] = 'invalid_grant: Token has been expired or revoked.'; throw $e }
        return [pscustomobject]@{ access_token = 'AT-2'; expires_in = 3599; scope = 'x' }
    }
    if ($Uri -like '*/revoke') { return $null }
    if ($Uri -like '*/devices/chromeos/moveDevicesToOu?*') {
        if ($Method -ne 'Post' -or -not $Json) { throw 'move: wrong method' }
        if ($script:MoveFails) { $e = New-Object System.Exception('Google said (400): Invalid Input: orgUnitPath'); $e.Data['Status'] = 400; throw $e }
        $ou = [Uri]::UnescapeDataString(([regex]::Match($Uri, 'orgUnitPath=([^&]*)')).Groups[1].Value)
        if (@($Body.deviceIds) -contains 'd9') { $script:FakeD9.orgUnitPath = $ou }
        return $null
    }
    if ($Method -eq 'Patch') {
        if (-not $Json -or $Uri -notlike '*/devices/chromeos/d9?projection=BASIC') { throw "patch: wrong call $Uri" }
        if ($script:PatchFails403) { $e = New-Object System.Exception('Google said (403): Not Authorized to access this resource/api'); $e.Data['Status'] = 403; throw $e }
        if (-not $script:IgnorePatch) { foreach ($k in @($Body.Keys)) { $script:FakeD9.$k = $Body[$k] } }
        return $script:FakeD9
    }
    if ($Uri -like '*/devices/chromeos*') {
        if ($script:Refuse403) { $e = New-Object System.Exception('Google said (403): Not Authorized to access this resource/api'); $e.Data['Status'] = 403; throw $e }
        $query = [Uri]::UnescapeDataString(([regex]::Match($Uri, 'query=([^&]*)')).Groups[1].Value)
        $all = @(
            [pscustomobject]@{ deviceId = 'd1'; serialNumber = 'DMX24101B'; status = 'ACTIVE'; model = 'HP Chromebook 11 G9 EE'; orgUnitPath = '/Users and Groups/Students/Fisher Elementary'; annotatedAssetId = ''; annotatedLocation = ''; annotatedUser = ''; lastSync = '2026-12-09T14:00:00.000Z'; lastEnrollmentTime = '2026-12-09T13:50:00.000Z' },
            [pscustomobject]@{ deviceId = 'd2'; serialNumber = 'DMX24101BX'; status = 'ACTIVE'; model = 'x'; orgUnitPath = '/'; annotatedAssetId = '99999' }
        ) + @($script:FakeD9 | Where-Object { $_ })
        if ($script:OnlyPlain -and $query -like 'id:*') { return [pscustomobject]@{} }
        $s = $query -replace '^id:', ''
        return [pscustomobject]@{ chromeosdevices = @($all | Where-Object { $_.serialNumber -like "$s*" }) }
    }
    throw "unexpected call $Method $Uri"
}

# The pretend browser: fetches the redirect the way Google would send it back,
# on a thread of its own (never this window's thread, or the wait deadlocks).
function Start-FakeBrowser([string]$Url) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($u)
        try { (New-Object System.Net.WebClient).DownloadString($u) } catch { "ERR $($_.Exception.Message)" }
    }).AddArgument($Url)
    $script:BrowserRun = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}
function Get-FakeBrowserPage {
    if (-not $script:BrowserRun) { return '' }
    $r = $script:BrowserRun.PS.EndInvoke($script:BrowserRun.Handle)
    $script:BrowserRun.PS.Dispose(); $script:BrowserRun = $null
    return (@($r) -join '')
}
function Get-UrlPart([string]$Url, [string]$Name) { [Uri]::UnescapeDataString(([regex]::Match($Url, "[?&]$Name=([^&]*)")).Groups[1].Value) }
$open = {
    param($url)
    $script:OpenedUrl = $url
    Start-FakeBrowser "$(Get-UrlPart $url 'redirect_uri')/?state=$(Get-UrlPart $url 'state')&code=4%2Fcode-abc&scope=email"
}
$email = Invoke-GoogleSignIn -OpenUrl $open -TimeoutSeconds 20
XCheck 'signed in' ($email -eq 'tech@svsu.org') $email
XCheck 'redirect is the loopback listener' ($script:OpenedUrl -like '*redirect_uri=http%3A%2F%2F127.0.0.1%3A*')
$page = Get-FakeBrowserPage
XCheck 'browser told to go back to the station' ($page -like '*Signed in.*Asset Tagging Station*') $page
$tok = @($script:Calls | Where-Object { $_.Uri -like '*/token' })[0]
XCheck 'code exchanged with the PKCE verifier' ($tok.Body.code -eq '4/code-abc' -and $tok.Body.code_verifier.Length -ge 43 -and $tok.Body.grant_type -eq 'authorization_code' -and $tok.Body.redirect_uri -like 'http://127.0.0.1:*') (($tok.Body | Out-String).Trim())
$raw = Get-Content -LiteralPath $script:GoogleSignInPath -Raw
XCheck 'sign-in saved, token encrypted' ((Test-Path -LiteralPath $script:GoogleSignInPath) -and $raw -notlike '*RT-secret-123*' -and $raw -like '*tech@svsu.org*')
$s = Read-GoogleSignIn
XCheck 'read back with DPAPI' ($s.RefreshToken -eq 'RT-secret-123' -and $s.Email -eq 'tech@svsu.org')
XCheck 'window line says who' ((Get-GoogleSignInText) -eq 'Signed in as tech@svsu.org - can look up and update.') (Get-GoogleSignInText)
XCheck 'can update' (Test-GoogleCanWrite)

# A state that doesn't match is ignored.
$bad = { param($url); Start-FakeBrowser "$(Get-UrlPart $url 'redirect_uri')/?state=forged&code=x" }
$err = ''; try { $null = Invoke-GoogleSignIn -OpenUrl $bad -TimeoutSeconds 20 } catch { $err = $_.Exception.Message }
$null = Get-FakeBrowserPage
XCheck 'forged state refused' ($err -like '*did not match*') $err
$declineUrl = { param($url); Start-FakeBrowser "$(Get-UrlPart $url 'redirect_uri')/?error=access_denied" }
$err = ''; try { $null = Invoke-GoogleSignIn -OpenUrl $declineUrl -TimeoutSeconds 20 } catch { $err = $_.Exception.Message }
$null = Get-FakeBrowserPage
XCheck 'declined in the browser' ($err -like '*declined*') $err
XCheck 'the earlier sign-in is still saved' ((Read-GoogleSignIn).Email -eq 'tech@svsu.org')

# Look-ups. The access token from the sign-in is used until it runs out.
$script:Calls.Clear()
$tagged = @($script:AssignedById.Keys | Where-Object { $script:AssignedById[$_] -eq 'DMX24101B' })
$aid = if ($tagged.Count) { [string]$tagged[0] } else { '' }
$txt = Invoke-GoogleLookup 'DMX24101B'
XCheck 'found, exact serial only' ($txt -like 'IN GOOGLE ADMIN*' -and $txt -notlike '*99999*' -and $txt -like '*Status:     ACTIVE*' -and $txt -like '*OU:         /Users and Groups/Students/Fisher Elementary*') $txt
$call = $script:Calls[0]
XCheck 'searched id:<serial> with the access token' ($call.Uri -like '*/customer/my_customer/devices/chromeos?*query=id%3ADMX24101B*' -and $call.Token -eq 'AT-1' -and $call.Method -eq 'Get') "$($call.Uri) $($call.Token)"
XCheck 'look-ups: only GETs to the directory' (-not @($script:Calls | Where-Object { $_.Uri -like '*admin.googleapis.com*' -and $_.Method -ne 'Get' }).Count)
if ($aid) {
    $txt = Invoke-GoogleLookup $aid
    XCheck 'by asset tag: compares the asset ID' ($txt -like "*station: asset $aid*" -and $txt -like "*the station has $aid; not in Google yet*") $txt
}
$script:OnlyPlain = $true
$txt = Invoke-GoogleLookup 'DMX24101B'
XCheck 'falls back to a plain-text search' ($txt -like 'IN GOOGLE ADMIN*' -and @($script:Calls | Where-Object { $_.Uri -like '*query=DMX24101B&*' }).Count) $txt
$script:OnlyPlain = $false
$txt = Invoke-GoogleLookup 'NOPE12345'
XCheck 'not enrolled' ($txt -like 'NOT IN GOOGLE ADMIN*' -and $txt -like '*Ctrl+Alt+E*') $txt

# Expired access token: refreshed from the saved sign-in.
$script:GoogleAccess.Expires = [DateTime]::UtcNow.AddMinutes(-1)
$script:Calls.Clear()
$null = Invoke-GoogleLookup 'DMX24101B'
$ref = @($script:Calls | Where-Object { $_.Uri -like '*/token' })[0]
XCheck 'refreshed' ($ref.Body.grant_type -eq 'refresh_token' -and $ref.Body.refresh_token -eq 'RT-secret-123' -and @($script:Calls | Where-Object { $_.Token -eq 'AT-2' }).Count)

# The window, built but not shown.
$ui = New-GoogleDialog -Device 'DMX24101B'
XCheck 'window: signed in, lookup on' ($ui.Who.Text -like 'Signed in as tech@svsu.org*' -and $ui.Lookup.Enabled -and $ui.SignOut.Enabled -and $ui.SignIn.Text -eq 'Sign in again...')
& $ui.DoLookup
XCheck 'window: lookup shows the result' ($ui.Result.Text -like 'IN GOOGLE ADMIN*') $ui.Result.Text
$script:Refuse403 = $true
& $ui.DoLookup
XCheck 'window: 403 explained' ($ui.Result.Text -like 'COULD NOT LOOK IT UP*403*admin role*') $ui.Result.Text
$script:Refuse403 = $false
if ($env:ASSET_TAGGER_UITEST_SHOTS) {
    & $ui.DoLookup
    $ui.Dialog.StartPosition = 'Manual'; $ui.Dialog.Location = New-Object System.Drawing.Point(-4000, -4000); $ui.Dialog.Opacity = 0
    $ui.Dialog.Show(); [System.Windows.Forms.Application]::DoEvents()
    $bmp = New-Object System.Drawing.Bitmap $ui.Dialog.Width, $ui.Dialog.Height
    $ui.Dialog.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $ui.Dialog.Width, $ui.Dialog.Height))
    $bmp.Save((Join-Path $env:ASSET_TAGGER_UITEST_SHOTS 'google-window.png'), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    $ui.Dialog.Hide()
}
$ui.Dialog.Dispose()

# ---- Update Google, one Chromebook. A pretend Google that applies what it gets.
$aid2 = [string]@($script:AssignedById.Keys | Sort-Object)[0]
$sn2 = if ($aid2) { [string]$script:AssignedById[$aid2] } else { '' }
XCheck 'test data has a tagged device' ([bool]($aid2 -and $sn2)) "$aid2 $sn2"
$script:FakeD9 = [pscustomobject]@{ deviceId = 'd9'; serialNumber = $sn2; status = 'ACTIVE'; model = 'Dell Chromebook 3110'; orgUnitPath = '/Enrollment'; annotatedAssetId = ''; annotatedLocation = ''; annotatedUser = 'old.student@svsu.org'; lastSync = ''; lastEnrollmentTime = '' }
$fisherTop = '/Users and Groups/Students/Fisher Elementary'
$fisher2 = "$fisherTop/2nd. Grade"
$keepPlaces = $script:PlaceByAsset; $keepSchools = $script:Schools; $keepSchool = $script:HandOutSchool
$script:PlaceByAsset = @{}
$script:PlaceByAsset[$aid2] = @{ StudentId = '900123'; Action = 'Issued'; School = 'Fisher Elementary'; Location = 'Fisher Elementary'; OU = $fisher2; At = '2026-12-09T15:00:00Z' }
function Get-Row($rows, $f) { @($rows | Where-Object { $_.Field -eq $f })[0] }
$dev = (Get-GoogleLookup $aid2).Devices[0]
XCheck 'look-up by asset tag finds the pretend device' ($dev.DeviceId -eq 'd9') "$($dev.DeviceId)"

$plan = Get-GoogleUpdatePlan -AssetId $aid2 -Device $dev
$a = Get-Row $plan 'AssetId'; $l = Get-Row $plan 'Location'; $us = Get-Row $plan 'User'; $o = Get-Row $plan 'OU'
XCheck 'plan: asset ID ticked (none in Google)' ($a.Change -and $a.Send -and $a.New -eq $aid2)
XCheck 'plan: location from the hand-out' ($l.Send -and $l.New -eq 'Fisher Elementary' -and $l.Note -like 'From the hand-out*')
XCheck "plan: user is the student ID, replacing Google's" ($us.Send -and $us.New -eq '900123' -and $us.Now -eq 'old.student@svsu.org' -and $us.Note -like "*Replaces Google's user*")
XCheck 'plan: grade OU, with the policy note' ($o.Send -and $o.New -eq $fisher2 -and $o.Note -like "*policies*")

$dev.AssetId = '11111'
$a = Get-Row (Get-GoogleUpdatePlan -AssetId $aid2 -Device $dev) 'AssetId'
XCheck 'plan: a different asset ID in Google is not ticked' ($a.Change -and -not $a.Send -and $a.Note -like '*different asset ID (11111)*') $a.Note
$dev.AssetId = ''

$script:PlaceByAsset[$aid2] = @{ StudentId = '900123'; Action = 'Returned'; School = 'Fisher Elementary'; Location = 'Fisher Elementary'; OU = $fisherTop; At = '2026-12-10T15:00:00Z' }
$plan = Get-GoogleUpdatePlan -AssetId $aid2 -Device $dev
$us = Get-Row $plan 'User'; $o = Get-Row $plan 'OU'
XCheck 'plan: a check-in clears the user' ($us.Send -and $us.New -eq '' -and $us.Note -like 'Checked in*') $us.Note
XCheck 'plan: a check-in moves to the top-level OU' ($o.Send -and $o.New -eq $fisherTop)

$script:PlaceByAsset.Remove($aid2)
$script:Schools = [ordered]@{ 'Fisher Elementary' = @{ Name = 'Fisher Elementary'; Top = $fisherTop; Grades = @{} } }
$script:HandOutSchool = 'Fisher Elementary'
$plan = Get-GoogleUpdatePlan -AssetId $aid2 -Device $dev
$l = Get-Row $plan 'Location'; $us = Get-Row $plan 'User'; $o = Get-Row $plan 'OU'
XCheck 'plan: never handed out - School box offered, unticked' ($l.Change -and -not $l.Send -and $l.New -eq 'Fisher Elementary' -and $o.Change -and -not $o.Send -and $o.New -eq $fisherTop)
XCheck 'plan: never handed out - user left alone' (-not $us.Known -and -not $us.Send)
$script:HandOutSchool = ''
$plan = Get-GoogleUpdatePlan -AssetId $aid2 -Device $dev
XCheck 'plan: no school at all - only the asset ID' (@($plan | Where-Object { $_.Send }).Count -eq 1 -and (Get-Row $plan 'AssetId').Send)
$script:PlaceByAsset[$aid2] = @{ StudentId = '900123'; Action = 'Issued'; School = 'Fisher Elementary'; Location = 'Fisher Elementary'; OU = $fisher2; At = '2026-12-09T15:00:00Z' }

# A sign-in from before Update Google: look-ups only.
$full = (Read-GoogleSignIn).Scope
Save-GoogleSignIn -RefreshToken 'RT-secret-123' -Email 'tech@svsu.org' -Scope 'openid email https://www.googleapis.com/auth/admin.directory.device.chromeos.readonly'
XCheck 'read-only sign-in: says so' (-not (Test-GoogleCanWrite) -and (Get-GoogleSignInText) -like '*look up only (sign in again to update)*') (Get-GoogleSignInText)
$ui = New-GoogleDialog -Device $aid2
& $ui.DoLookup
XCheck 'window: Update Google on after a look-up' ($ui.Update.Enabled -and $ui.Result.Text -like '*Update Google...*') $ui.Result.Text
$script:Calls.Clear()
$u = & $ui.DoUpdate -NoShow
XCheck 'read-only sign-in: Update asks to sign in again' (-not $u -and $ui.Result.Text -like 'SIGN IN AGAIN TO UPDATE*' -and -not @($script:Calls | Where-Object { $_.Method -ne 'Get' }).Count) $ui.Result.Text
$err = ''; try { $null = Invoke-GoogleUpdate -AssetId $aid2 -Device $dev -Rows (Get-GoogleUpdatePlan -AssetId $aid2 -Device $dev) } catch { $err = $_.Exception.Message }
XCheck 'read-only sign-in: nothing sent' ($err -like '*only allows look-ups*' -and -not @($script:Calls | Where-Object { $_.Method -ne 'Get' }).Count) $err
Save-GoogleSignIn -RefreshToken 'RT-secret-123' -Email 'tech@svsu.org' -Scope $full
& $ui.Refresh

# The update window: four rows, all ticked. Untick the OU and send the rest.
$u = & $ui.DoUpdate -NoShow
XCheck 'update window: four fields, all ticked' ($u -and $u.List.Items.Count -eq 4 -and @($u.List.Items | Where-Object { $_.Checked }).Count -eq 4 -and $u.Send.Enabled)
XCheck 'update window: shows Google now and the station' ($u.List.Items[2].SubItems[1].Text -eq 'old.student@svsu.org' -and $u.List.Items[2].SubItems[2].Text -eq '900123' -and $u.Info.Text -like '*never a name*')
if ($env:ASSET_TAGGER_UITEST_SHOTS) {
    $u.Dialog.StartPosition = 'Manual'; $u.Dialog.Location = New-Object System.Drawing.Point(-4000, -4000); $u.Dialog.Opacity = 0
    $u.Dialog.Show(); [System.Windows.Forms.Application]::DoEvents()
    $bmp = New-Object System.Drawing.Bitmap $u.Dialog.Width, $u.Dialog.Height
    $u.Dialog.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $u.Dialog.Width, $u.Dialog.Height))
    $bmp.Save((Join-Path $env:ASSET_TAGGER_UITEST_SHOTS 'google-update.png'), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    $u.Dialog.Hide()
}
$u.List.Items[3].Checked = $false
$script:Calls.Clear()
& $u.DoSend
$p = @($script:Calls | Where-Object { $_.Method -eq 'Patch' })
XCheck 'sent: one update with asset ID, location, student ID' ($p.Count -eq 1 -and $p[0].Body['annotatedAssetId'] -eq $aid2 -and $p[0].Body['annotatedLocation'] -eq 'Fisher Elementary' -and $p[0].Body['annotatedUser'] -eq '900123' -and @($p[0].Body.Keys).Count -eq 3 -and $p[0].Token) (($p | ForEach-Object { $_.Body | Out-String }) -join ';')
XCheck 'sent: OU unticked, so not moved' (-not @($script:Calls | Where-Object { $_.Uri -like '*moveDevicesToOu*' }).Count -and $script:FakeD9.orgUnitPath -eq '/Enrollment')
XCheck 'sent: says so and checked it' ($u.Result.Ok -and $u.Info.Text -like 'UPDATED IN GOOGLE*' -and $u.Info.Text -like '*SENT     User: old.student@svsu.org -> 900123*' -and $u.Info.Text -like '*Checked: Google now shows every change*' -and $u.Close.Text -eq 'Close' -and -not $u.Send.Enabled) $u.Info.Text
$log = @(Import-Csv -LiteralPath $script:GoogleChangesPath)
XCheck 'google-changes.csv: one row per field, before and after' ($log.Count -eq 3 -and @($log | Where-Object { $_.Result -eq 'sent' }).Count -eq 3 -and @($log | Where-Object { $_.Field -eq 'User' -and $_.Before -eq 'old.student@svsu.org' -and $_.After -eq '900123' -and $_.DeviceID -eq 'd9' }).Count -eq 1) (($log | Out-String).Trim())
$u.Dialog.Dispose()

# Again: only the OU is left, and the rest is greyed out and can't be sent.
& $ui.DoLookup
$u = & $ui.DoUpdate -NoShow
XCheck 'second time: only the OU to change' (@($u.Rows | Where-Object { $_.Send }).Count -eq 1 -and (Get-Row $u.Rows 'OU').Send -and (Get-Row $u.Rows 'AssetId').Note -like 'Already the same*')
$u.List.Items[0].Checked = $true
$script:Calls.Clear()
& $u.DoSend
$m = @($script:Calls | Where-Object { $_.Uri -like '*moveDevicesToOu*' })
XCheck 'moved to the grade OU' ($m.Count -eq 1 -and $m[0].Uri -like "*orgUnitPath=$([Uri]::EscapeDataString($fisher2))" -and @($m[0].Body.deviceIds) -contains 'd9' -and -not @($script:Calls | Where-Object { $_.Method -eq 'Patch' }).Count -and $script:FakeD9.orgUnitPath -eq $fisher2) (($m | ForEach-Object { $_.Uri }) -join ';')
XCheck 'moved: says so' ($u.Info.Text -like "*MOVED    OU: /Enrollment -> $fisher2*" -and $u.Result.Ok) $u.Info.Text
$u.Dialog.Dispose()

# Checked in, and Google refuses the update: the move isn't tried either.
$script:PlaceByAsset[$aid2] = @{ StudentId = '900123'; Action = 'Returned'; School = 'Fisher Elementary'; Location = 'Fisher Elementary'; OU = $fisherTop; At = '2026-12-10T15:00:00Z' }
& $ui.DoLookup
$u = & $ui.DoUpdate -NoShow
$script:PatchFails403 = $true
$script:Calls.Clear()
& $u.DoSend
$script:PatchFails403 = $false
XCheck 'refused: nothing moved' (-not @($script:Calls | Where-Object { $_.Uri -like '*moveDevicesToOu*' }).Count -and $script:FakeD9.orgUnitPath -eq $fisher2 -and $script:FakeD9.annotatedUser -eq '900123')
XCheck 'refused: explained' (-not $u.Result.Ok -and $u.Info.Text -like 'NOT EVERYTHING WAS UPDATED*' -and $u.Info.Text -like '*NOT SENT User*403*admin role*' -and $u.Info.Text -like '*NOT MOVED OU: the update above failed*') $u.Info.Text
XCheck 'refused: logged as failed' (@(Import-Csv -LiteralPath $script:GoogleChangesPath | Where-Object { $_.Result -like 'failed*' -or $_.Result -like 'not tried*' }).Count -eq 2)
$u.Dialog.Dispose()

# Google says yes but doesn't change it: the read-back catches it.
$u = & $ui.DoUpdate -NoShow
$script:IgnorePatch = $true
& $u.DoSend
$script:IgnorePatch = $false
XCheck 'read-back catches a change that did not stick' (-not $u.Result.Ok -and $u.Info.Text -like '*CHECK: Google now shows User 900123, not (none)*' -and $script:FakeD9.orgUnitPath -eq $fisherTop) $u.Info.Text
$u.Dialog.Dispose()

# The move fails after the update worked.
$script:PlaceByAsset[$aid2] = @{ StudentId = '900124'; Action = 'Issued'; School = 'Fisher Elementary'; Location = 'Fisher Elementary'; OU = $fisher2; At = '2026-12-11T15:00:00Z' }
& $ui.DoLookup
$u = & $ui.DoUpdate -NoShow
$script:MoveFails = $true
& $u.DoSend
$script:MoveFails = $false
XCheck 'move fails: the update still went' (-not $u.Result.Ok -and $script:FakeD9.annotatedUser -eq '900124' -and $u.Info.Text -like '*SENT     User*' -and $u.Info.Text -like '*NOT MOVED OU: Google said (400)*') $u.Info.Text
$u.Dialog.Dispose()

# Nothing ticked: Send is off and nothing goes.
& $ui.DoLookup
$u = & $ui.DoUpdate -NoShow
foreach ($it in $u.List.Items) { $it.Checked = $false }
& $u.Sync
$script:Calls.Clear()
& $u.DoSend
XCheck 'nothing ticked: nothing sent' (-not $u.Send.Enabled -and -not @($script:Calls).Count -and -not $u.Result)
$u.Dialog.Dispose()

# Not tagged here, or not in Google: no Update.
$script:GoogleUi.Text.Text = 'NOPE12345'; & $ui.DoLookup
XCheck 'not in Google: Update off' (-not $ui.Update.Enabled)
$ui.Dialog.Dispose()
$script:FakeD9 = $null
$script:PlaceByAsset = $keepPlaces; $script:Schools = $keepSchools; $script:HandOutSchool = $keepSchool

# Revoked at Google: the saved sign-in goes, with a plain message.
$script:GoogleAccess = $null
$script:RefreshFails = $true
$err = ''; try { $null = Invoke-GoogleLookup 'DMX24101B' } catch { $err = $_.Exception.Message }
XCheck 'revoked: sign in again' ($err -like '*expired or was cancelled*' -and -not (Test-Path -LiteralPath $script:GoogleSignInPath)) $err
$script:RefreshFails = $false

# Sign out: deleted here and cancelled at Google.
$null = Invoke-GoogleSignIn -OpenUrl $open -TimeoutSeconds 20
$null = Get-FakeBrowserPage
$script:Calls.Clear()
Invoke-GoogleSignOut
XCheck 'sign out: revoked and deleted' (@($script:Calls | Where-Object { $_.Uri -like '*/revoke' -and $_.Body.token -eq 'RT-secret-123' }).Count -eq 1 -and -not (Test-Path -LiteralPath $script:GoogleSignInPath) -and -not $script:GoogleAccess)
$err = ''; try { $null = Invoke-GoogleLookup 'DMX24101B' } catch { $err = $_.Exception.Message }
XCheck 'signed out: look-up says sign in' ($err -like 'Not signed in to Google*') $err

# Menu and right-click entries are there.
XCheck 'Setup menu entry' (@($mnuSetup.DropDownItems | Where-Object { $_.Text -like 'Google Admin*' }).Count -eq 1)
XCheck 'right-click entry' (@($cmPool.Items | Where-Object { $_.Text -like 'Look up in Google Admin*' }).Count -eq 1)

Remove-Item -LiteralPath $cf -ErrorAction SilentlyContinue
Write-Host "$script:XPass passed, $script:XFail failed"
