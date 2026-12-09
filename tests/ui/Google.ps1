# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Nothing here reaches Google: every call goes through Invoke-GoogleRequest,
# replaced below. The client file is a made-up one in the sandbox.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
Write-Host "`n=== Google Admin (offline) ==="

XCheck 'sign-in file is in the sandbox' ($script:GoogleSignInPath -like "$($script:UiTestSandbox)*") $script:GoogleSignInPath
XCheck 'read-only scope only' ((($script:GoogleScopes -join ' ') -like '*chromeos.readonly*') -and -not (@($script:GoogleScopes | Where-Object { $_ -match 'chromeos$|orgunit$|directory\.user' }).Count))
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
XCheck 'auth URL' ($u -like 'https://accounts.google.com/o/oauth2/auth?client_id=123-test*' -and $u -like '*redirect_uri=http%3A%2F%2F127.0.0.1%3A5555*' -and $u -like '*code_challenge_method=S256*' -and $u -like '*access_type=offline*' -and $u -like '*chromeos.readonly*' -and $u -notlike '*test-secret*') $u

$q = ConvertFrom-QueryString '?code=4%2F0Ab_c&state=xyz&scope=email+openid'
XCheck 'query string' ($q.code -eq '4/0Ab_c' -and $q.state -eq 'xyz' -and $q.scope -eq 'email openid')
$jwt = 'h.' + (ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes('{"email":"tech@svsu.org","sub":"1"}'))) + '.sig'
XCheck 'email from the ID token' ((Get-JwtEmail $jwt) -eq 'tech@svsu.org')

# The whole sign-in, with a pretend browser and a pretend Google.
$script:Calls = New-Object System.Collections.ArrayList
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '')
    [void]$script:Calls.Add(@{ Method = $Method; Uri = $Uri; Body = $Body; Token = $Token })
    if ($Uri -like '*/token') {
        if ($Body.grant_type -eq 'authorization_code') {
            return [pscustomobject]@{ access_token = 'AT-1'; expires_in = 3599; refresh_token = 'RT-secret-123'; scope = 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/admin.directory.device.chromeos.readonly'; id_token = $jwt }
        }
        if ($script:RefreshFails) { $e = New-Object System.Exception('Google said (400): invalid_grant: Token has been expired or revoked.'); $e.Data['Status'] = 400; $e.Data['GoogleMessage'] = 'invalid_grant: Token has been expired or revoked.'; throw $e }
        return [pscustomobject]@{ access_token = 'AT-2'; expires_in = 3599; scope = 'x' }
    }
    if ($Uri -like '*/revoke') { return $null }
    if ($Uri -like '*/devices/chromeos*') {
        if ($script:Refuse403) { $e = New-Object System.Exception('Google said (403): Not Authorized to access this resource/api'); $e.Data['Status'] = 403; throw $e }
        $query = [Uri]::UnescapeDataString(([regex]::Match($Uri, 'query=([^&]*)')).Groups[1].Value)
        $all = @(
            [pscustomobject]@{ deviceId = 'd1'; serialNumber = 'DMX24101B'; status = 'ACTIVE'; model = 'HP Chromebook 11 G9 EE'; orgUnitPath = '/Users and Groups/Students/Fisher Elementary'; annotatedAssetId = ''; annotatedLocation = ''; annotatedUser = ''; lastSync = '2026-12-09T14:00:00.000Z'; lastEnrollmentTime = '2026-12-09T13:50:00.000Z' },
            [pscustomobject]@{ deviceId = 'd2'; serialNumber = 'DMX24101BX'; status = 'ACTIVE'; model = 'x'; orgUnitPath = '/'; annotatedAssetId = '99999' }
        )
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
XCheck 'window line says who' ((Get-GoogleSignInText) -eq 'Signed in as tech@svsu.org - read-only.') (Get-GoogleSignInText)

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
XCheck 'read-only: only GETs to the directory' (-not @($script:Calls | Where-Object { $_.Uri -like '*admin.googleapis.com*' -and $_.Method -ne 'Get' }).Count)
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
