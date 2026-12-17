# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Setup > SolarWinds sign-in...: test and save the token (encrypted), sign
# out. SolarWinds itself is replaced here: nothing is sent anywhere. The
# token is made up.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== SolarWinds sign-in ==="
$script:SwCalls = New-Object System.Collections.ArrayList
# The real request function, before it is replaced: the guard comes first.
$script:XRealSw = ${function:Invoke-SolarWindsRequest}
$script:XWebCalls = 0
$script:XRealWeb = ${function:Invoke-WebCall}
function Invoke-WebCall { $script:XWebCalls++; return @{ Ok = $false; Code = 0; Details = 'test: no network' } }
function XRefused([string]$M, [string]$P) { try { & $script:XRealSw -Method $M -Path $P -Token 'x' -Api 'https://api.samanage.com'; return '' } catch { return "$($_.Exception.Message)" } }
XCheck 'never deletes: DELETE of an asset refused, nothing sent' ((XRefused 'Delete' '/other_assets/123.json') -like 'Refused: the station never deletes*' -and $script:XWebCalls -eq 0)
XCheck '  any DELETE refused' ((XRefused 'DELETE' '/sites/1.json') -like 'Refused: the station never deletes*' -and $script:XWebCalls -eq 0)
XCheck '  a PUT to anything but one asset refused' ((XRefused 'Put' '/users/5.json') -like 'Refused:*' -and (XRefused 'Put' '/other_assets.json') -like 'Refused:*' -and $script:XWebCalls -eq 0)
XCheck '  a POST to anything but a new asset refused' ((XRefused 'Post' '/incidents.json') -like 'Refused:*' -and $script:XWebCalls -eq 0)
XCheck '  reads, one-asset updates and new assets allowed through' ((XRefused 'Get' '/other_assets.json') -notlike 'Refused*' -and (XRefused 'Put' '/other_assets/9.json') -notlike 'Refused*' -and (XRefused 'Post' '/other_assets.json') -notlike 'Refused*' -and $script:XWebCalls -eq 3) "$script:XWebCalls"
Set-Item -Path function:Invoke-WebCall -Value $script:XRealWeb
function Invoke-SolarWindsRequest {
    param([string]$Method = 'Get', [string]$Path, $Body = $null, [string]$Token = '', [string]$Api = '')
    if (-not $Token) { $s = Read-SolarWindsSignIn; $Token = $s.Token; $Api = $s.Api }
    [void]$script:SwCalls.Add(@{ Method = $Method; Path = $Path; Token = $Token; Api = $Api })
    if ($Token -ne 'good.test.token') { throw 'SolarWinds did not accept the token (reset, deleted, or its user is disabled?), or this is the wrong region.' }
    return ,@(@{ id = 1; name = 'asset' })
}
XCheck 'in the Setup menu, after Jamf sign-in' (@($mnuSetup.DropDownItems | Where-Object { "$($_.Text)" -eq 'SolarWinds sign-in...' }).Count -eq 1)
XCheck 'the sign-in file is in the sandbox' ($script:SolarWindsSignInPath -like '*asset-tagger-uitest-*')
Remove-SolarWindsSignIn
Show-SolarWindsDialog -Test {
    param($ui)
    XCheck 'not signed in to start' ($ui.State.Text -like 'Not signed in*' -and -not $ui.SignOut.Enabled)
    $ui.Token.Text = 'bad.test.token'
    XCheck 'a token SolarWinds refuses: not saved' (-not (& $ui.DoSave) -and $ui.State.Text -like 'NOT SAVED:*did not accept*' -and -not (Test-SolarWindsReady)) $ui.State.Text
    $ui.Token.Text = 'has space'
    XCheck 'a token with a space: not saved, not sent' (-not (& $ui.DoSave) -and $ui.State.Text -like '*space or line break*') $ui.State.Text
    $ui.Token.Text = 'good.test.token'
    $n0 = $script:SwCalls.Count
    XCheck 'a good token: tested and saved' ((& $ui.DoSave) -and (Test-SolarWindsReady) -and $ui.State.Text -like 'Signed in*Saved.*') $ui.State.Text
    $c = $script:SwCalls[$script:SwCalls.Count - 1]
    XCheck '  the test only reads one asset, US address' ($c.Method -eq 'Get' -and $c.Path -eq '/other_assets.json?per_page=1' -and $c.Api -eq 'https://api.samanage.com') "$($c.Method) $($c.Path) $($c.Api)"
    XCheck '  the box is cleared' ($ui.Token.Text -eq '')
    $raw = Get-Content -LiteralPath $script:SolarWindsSignInPath -Raw
    XCheck '  the file holds no plain token' ($raw -notlike '*good.test.token*' -and (Read-SolarWindsSignIn).Token -eq 'good.test.token')
    $ui.Region.SelectedItem = 'Europe'
    XCheck 'an empty box keeps the saved token (region changed)' ((& $ui.DoSave) -and (Read-SolarWindsSignIn).Api -eq 'https://apieu.samanage.com') $ui.State.Text
    & $ui.DoSignOut
    XCheck 'Sign out: deleted' (-not (Test-SolarWindsReady) -and -not (Test-Path -LiteralPath $script:SolarWindsSignInPath) -and $ui.State.Text -like 'Signed out*')
}
Write-Host "$script:XPass passed, $script:XFail failed"
