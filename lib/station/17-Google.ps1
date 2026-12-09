# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Google Admin: sign-in, and a READ-ONLY look-up of a Chromebook by serial.
# Not run on its own.

# ---------------------------------------------------------------- Google Admin
#
# The station signs in to Google as whoever runs it, the way desktop apps do:
# the browser opens on Google's own sign-in page, they sign in there (2-step
# verification included), and Google hands a one-time code back to a listener
# on 127.0.0.1 that lives only for that sign-in. PKCE ties the code to this
# station. The station never sees the password.
#
# It asks for these, and nothing else:
#   openid email                                  who signed in
#   .../admin.directory.device.chromeos.readonly  look up Chromebooks
# Read-only: nothing here can change anything in Google. Writing (asset ID,
# location, OU, user) comes later, with its own scope and confirmation.
#
# The client file is the one downloaded from the Cloud project: the first
# data\client_secret*.json, or GoogleClientFile in config.json. It is read
# when needed and never copied, shown or logged.
#
# The saved sign-in (Google's refresh token) is data\google-signin.dat,
# encrypted with Windows DPAPI for this Windows user on this PC - another
# Windows user or another PC can't read it. It is not backed up. Sign out
# deletes it and tells Google to cancel it.

$script:GoogleScopes = @('openid', 'email', 'https://www.googleapis.com/auth/admin.directory.device.chromeos.readonly')
$script:GoogleApiRoot = 'https://admin.googleapis.com/admin/directory/v1'
$script:GoogleSignInPath = Join-Path (Split-Path -Parent $script:AssignPath) 'google-signin.dat'
$script:GoogleAccess = $null      # @{ Token; Expires } - in memory only
$script:GoogleCancel = $false

function Enable-Tls12 {
    # Windows PowerShell 5.1 may default to TLS 1.0, which Google refuses.
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
}

function ConvertTo-Base64Url([byte[]]$Bytes) {
    return ([Convert]::ToBase64String($Bytes).TrimEnd('=') -replace '\+', '-') -replace '/', '_'
}

function ConvertFrom-Base64Url([string]$Text) {
    $t = ($Text -replace '-', '+') -replace '_', '/'
    switch ($t.Length % 4) { 2 { $t += '==' } 3 { $t += '=' } }
    return [Convert]::FromBase64String($t)
}

function Get-PkceChallenge([string]$Verifier) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ConvertTo-Base64Url ($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($Verifier))) } finally { $sha.Dispose() }
}

function New-RandomUrlText([int]$Bytes = 32) {
    $b = New-Object byte[] $Bytes
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    try { $rng.GetBytes($b) } finally { $rng.Dispose() }
    return ConvertTo-Base64Url $b
}

function Find-GoogleClientFile {
    # The Cloud project's client file, or '' when there is none.
    $p = "$($cfg.GoogleClientFile)".Trim()
    if ($p) { $p = Resolve-AppPath $p; if (Test-Path -LiteralPath $p) { return $p } else { return '' } }
    $dir = Split-Path -Parent $script:AssignPath
    $f = @(Get-ChildItem -LiteralPath $dir -Filter 'client_secret*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($f.Count) { return $f[0].FullName }
    return ''
}

function Read-GoogleClient([string]$Path) {
    # @{ Id; Secret; AuthUri; TokenUri } from a Desktop app client file.
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
        throw "No Google client file. Put the client_secret...json from the Cloud project (a Desktop app client) in the station's data folder."
    }
    try { $j = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json } catch { throw "The Google client file can't be read as JSON: $([IO.Path]::GetFileName($Path))." }
    if ($j.PSObject.Properties['web'] -and -not $j.PSObject.Properties['installed']) {
        throw 'That Google client file is for a web application. In the Cloud project, create an OAuth client of type Desktop app and download its file instead.'
    }
    $c = $j.installed
    if (-not $c -or -not "$($c.client_id)") { throw 'That Google client file has no Desktop app client in it.' }
    return @{
        Id       = [string]$c.client_id
        Secret   = [string]$c.client_secret
        AuthUri  = $(if ("$($c.auth_uri)") { [string]$c.auth_uri } else { 'https://accounts.google.com/o/oauth2/auth' })
        TokenUri = $(if ("$($c.token_uri)") { [string]$c.token_uri } else { 'https://oauth2.googleapis.com/token' })
    }
}

function Get-GoogleAuthUrl {
    param($Client, [string]$RedirectUri, [string]$Challenge, [string]$State, [string]$LoginHint = '')
    $q = [ordered]@{
        client_id             = $Client.Id
        redirect_uri          = $RedirectUri
        response_type         = 'code'
        scope                 = ($script:GoogleScopes -join ' ')
        code_challenge        = $Challenge
        code_challenge_method = 'S256'
        state                 = $State
        access_type           = 'offline'
        prompt                = 'consent'
    }
    if ($LoginHint) { $q['login_hint'] = $LoginHint }
    $parts = foreach ($k in $q.Keys) { "$k=$([Uri]::EscapeDataString([string]$q[$k]))" }
    return "$($Client.AuthUri)?$($parts -join '&')"
}

function ConvertFrom-QueryString([string]$Query) {
    $r = @{}
    foreach ($p in ("$Query".TrimStart('?') -split '&')) {
        if (-not $p) { continue }
        $kv = $p -split '=', 2
        $v = if ($kv.Count -gt 1) { $kv[1] } else { '' }
        $r[[Uri]::UnescapeDataString($kv[0])] = [Uri]::UnescapeDataString(($v -replace '\+', ' '))
    }
    return $r
}

function Wait-GoogleRedirect {
    <#
        Waits for the browser to come back to the listener with ?code= (or
        ?error=). Keeps the window responsive; $script:GoogleCancel or the
        timeout stops it. Returns @{ Code; State; Error }.
    #>
    param($Listener, [int]$TimeoutSeconds = 300)
    $until = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ($true) {
        if ($script:GoogleCancel) { return @{ Error = 'cancelled' } }
        if ([DateTime]::UtcNow -gt $until) { return @{ Error = 'timeout' } }
        if (-not $Listener.Pending()) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 100
            continue
        }
        $client = $Listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 5000
            $stream = $client.GetStream()
            $reader = New-Object System.IO.StreamReader($stream, [Text.Encoding]::ASCII, $false, 4096, $true)
            $first = $reader.ReadLine()
            while ($true) { $l = $reader.ReadLine(); if ($null -eq $l -or $l -eq '') { break } }
            $target = if ($first -match '^GET\s+(\S+)\s+HTTP') { $Matches[1] } else { '' }
            $q = if ($target -match '\?(.*)$') { ConvertFrom-QueryString $Matches[1] } else { @{} }
            $done = $q.ContainsKey('code') -or $q.ContainsKey('error')
            $body = if ($done -and $q.ContainsKey('code')) { '<h2>Signed in.</h2><p>Close this tab and go back to the Asset Tagging Station.</p>' }
                    elseif ($done) { '<h2>Not signed in.</h2><p>Close this tab and go back to the Asset Tagging Station.</p>' }
                    else { '<p>Not found.</p>' }
            $status = if ($done) { '200 OK' } else { '404 Not Found' }
            $html = "<!DOCTYPE html><html><head><meta charset=`"utf-8`"><title>Asset Tagging Station</title></head><body style=`"font-family:Segoe UI,sans-serif;margin:40px`">$body</body></html>"
            $bytes = [Text.Encoding]::UTF8.GetBytes($html)
            $head = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $status`r`nContent-Type: text/html; charset=utf-8`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n")
            $stream.Write($head, 0, $head.Length); $stream.Write($bytes, 0, $bytes.Length); $stream.Flush()
            if ($done) { return @{ Code = [string]$q['code']; State = [string]$q['state']; Error = [string]$q['error'] } }
        } catch {
            # A half-open connection (a browser pre-connect): ignore it and keep waiting.
        } finally { $client.Close() }
    }
}

function Invoke-GoogleRequest {
    <#
        Every call to Google goes through here (the tests replace it). Returns
        the parsed JSON. Throws a plain-English error with Google's own message.
    #>
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '')
    Enable-Tls12
    $h = @{}
    if ($Token) { $h['Authorization'] = "Bearer $Token" }
    try {
        if ($null -ne $Body) {
            return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $h -Body $Body -ContentType 'application/x-www-form-urlencoded' -TimeoutSec 30 -UseBasicParsing
        }
        return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $h -TimeoutSec 30 -UseBasicParsing
    } catch {
        $code = 0
        try { $code = [int]$_.Exception.Response.StatusCode } catch { }
        $msg = ''
        $raw = "$($_.ErrorDetails.Message)"
        if ($raw) {
            try {
                $e = $raw | ConvertFrom-Json
                if ($e.error -is [string]) { $msg = "$($e.error)$(if ($e.error_description) { ": $($e.error_description)" })" }
                elseif ($e.error.message) { $msg = [string]$e.error.message }
            } catch { $msg = '' }
        }
        if (-not $msg) { $msg = $_.Exception.Message }
        $err = New-Object System.Exception("Google said ($code): $msg")
        $err.Data['Status'] = $code
        $err.Data['GoogleMessage'] = $msg
        throw $err
    }
}

function Get-JwtEmail([string]$IdToken) {
    # The email in a Google ID token (its middle part). Not a signature check:
    # it came straight from Google over HTTPS, and is only used for display.
    try {
        $p = "$IdToken".Split('.')
        if ($p.Count -lt 2) { return '' }
        return [string](([Text.Encoding]::UTF8.GetString((ConvertFrom-Base64Url $p[1]))) | ConvertFrom-Json).email
    } catch { return '' }
}

function Save-GoogleSignIn([string]$RefreshToken, [string]$Email, [string]$Scope) {
    $sec = ConvertTo-SecureString -String $RefreshToken -AsPlainText -Force
    $o = [ordered]@{
        Email     = $Email
        Scope     = $Scope
        SavedUtc  = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        WindowsUser = "$env:USERDOMAIN\$env:USERNAME"
        Token     = (ConvertFrom-SecureString -SecureString $sec)   # DPAPI, this user on this PC
    }
    ($o | ConvertTo-Json) | Set-Content -LiteralPath $script:GoogleSignInPath -Encoding UTF8
}

function Read-GoogleSignIn {
    # @{ Email; Scope; RefreshToken } or $null. A file this Windows user can't
    # decrypt (another user, another PC) counts as no sign-in.
    if (-not $script:GoogleSignInPath -or -not (Test-Path -LiteralPath $script:GoogleSignInPath)) { return $null }
    try {
        $j = Get-Content -LiteralPath $script:GoogleSignInPath -Raw | ConvertFrom-Json
        $sec = ConvertTo-SecureString -String ([string]$j.Token)
        $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try { $tok = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
        if (-not $tok) { return $null }
        return @{ Email = [string]$j.Email; Scope = [string]$j.Scope; RefreshToken = $tok }
    } catch { return $null }
}

function Get-GoogleSignInText {
    # One line for the window: who is signed in, or what is missing.
    if (-not (Find-GoogleClientFile)) { return 'Not set up: no client_secret...json from the Cloud project in the data folder.' }
    $s = Read-GoogleSignIn
    if ($s) { return "Signed in as $(if ($s.Email) { $s.Email } else { '(unknown account)' }) - read-only." }
    if (Test-Path -LiteralPath $script:GoogleSignInPath) { return 'Signed in by another Windows user or on another PC. Sign in again here.' }
    return 'Not signed in.'
}

function Invoke-GoogleSignIn {
    <#
        Opens Google's sign-in in the browser and waits for it to come back.
        -OpenUrl is how the browser is opened (the tests pass their own).
        Returns the email signed in. Throws when it doesn't work.
    #>
    param([scriptblock]$OpenUrl = { param($u) Start-Process $u }, [int]$TimeoutSeconds = 300)
    $client = Read-GoogleClient (Find-GoogleClientFile)
    $verifier = New-RandomUrlText 48
    $state = New-RandomUrlText 16
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    try {
        $redirect = "http://127.0.0.1:$($listener.LocalEndpoint.Port)"
        $url = Get-GoogleAuthUrl -Client $client -RedirectUri $redirect -Challenge (Get-PkceChallenge $verifier) -State $state
        $script:GoogleCancel = $false
        & $OpenUrl $url
        $back = Wait-GoogleRedirect -Listener $listener -TimeoutSeconds $TimeoutSeconds
    } finally { $listener.Stop() }
    if ($back.Error -eq 'cancelled') { throw 'Sign-in cancelled.' }
    if ($back.Error -eq 'timeout') { throw 'Sign-in timed out: nothing came back from the browser within 5 minutes.' }
    if ($back.Error -eq 'access_denied') { throw 'Sign-in was declined in the browser.' }
    if ($back.Error) { throw "Google sign-in failed: $($back.Error)" }
    if ($back.State -ne $state) { throw 'Sign-in answer did not match this request, so it was ignored. Try again.' }
    $t = Invoke-GoogleRequest -Method Post -Uri $client.TokenUri -Body @{
        code = $back.Code; client_id = $client.Id; client_secret = $client.Secret
        redirect_uri = $redirect; grant_type = 'authorization_code'; code_verifier = $verifier
    }
    $granted = " $($t.scope) "
    if ($granted -notlike '*admin.directory.device.chromeos.readonly*') {
        throw 'Google did not grant access to Chrome devices. Sign in again and leave the Chrome device box ticked.'
    }
    if (-not "$($t.refresh_token)") { throw 'Google sent no saved sign-in (refresh token). Sign out, then sign in again.' }
    $email = Get-JwtEmail ([string]$t.id_token)
    Save-GoogleSignIn -RefreshToken ([string]$t.refresh_token) -Email $email -Scope ([string]$t.scope)
    $script:GoogleAccess = @{ Token = [string]$t.access_token; Expires = [DateTime]::UtcNow.AddSeconds([int]$t.expires_in - 60) }
    return $email
}

function Get-GoogleAccessToken {
    # A current access token, refreshed from the saved sign-in when needed.
    if ($script:GoogleAccess -and $script:GoogleAccess.Expires -gt [DateTime]::UtcNow) { return $script:GoogleAccess.Token }
    $s = Read-GoogleSignIn
    if (-not $s) { throw 'Not signed in to Google. Setup > Google Admin..., then Sign in.' }
    $client = Read-GoogleClient (Find-GoogleClientFile)
    try {
        $t = Invoke-GoogleRequest -Method Post -Uri $client.TokenUri -Body @{
            client_id = $client.Id; client_secret = $client.Secret; refresh_token = $s.RefreshToken; grant_type = 'refresh_token'
        }
    } catch {
        if ("$($_.Exception.Data['GoogleMessage'])" -like 'invalid_grant*') {
            Remove-Item -LiteralPath $script:GoogleSignInPath -ErrorAction SilentlyContinue
            throw 'The saved Google sign-in has expired or was cancelled. Sign in again.'
        }
        throw
    }
    $script:GoogleAccess = @{ Token = [string]$t.access_token; Expires = [DateTime]::UtcNow.AddSeconds([int]$t.expires_in - 60) }
    return $script:GoogleAccess.Token
}

function Invoke-GoogleSignOut {
    # Deletes the saved sign-in, and asks Google to cancel it (best effort).
    $s = Read-GoogleSignIn
    $script:GoogleAccess = $null
    if ($s) {
        try { $null = Invoke-GoogleRequest -Method Post -Uri 'https://oauth2.googleapis.com/revoke' -Body @{ token = $s.RefreshToken } } catch { }
    }
    Remove-Item -LiteralPath $script:GoogleSignInPath -ErrorAction SilentlyContinue
}

function ConvertTo-GoogleDevice($d) {
    return @{
        DeviceId = [string]$d.deviceId; Serial = [string]$d.serialNumber; Status = [string]$d.status; Model = [string]$d.model
        OU = [string]$d.orgUnitPath; AssetId = [string]$d.annotatedAssetId; Location = [string]$d.annotatedLocation
        User = [string]$d.annotatedUser; LastSync = [string]$d.lastSync; Enrolled = [string]$d.lastEnrollmentTime
    }
}

function Find-GoogleDevice {
    <#
        The Chromebooks in Google Admin with exactly this serial (normally one).
        Searches id:<serial> (Admin console search: serial number), then the
        serial as plain text. Read-only.
    #>
    param([string]$Serial)
    $sn = "$Serial".Trim()
    if (-not $sn) { throw 'No serial to look up.' }
    $token = Get-GoogleAccessToken
    $fields = 'chromeosdevices(deviceId,serialNumber,status,model,orgUnitPath,annotatedAssetId,annotatedLocation,annotatedUser,lastSync,lastEnrollmentTime),nextPageToken'
    foreach ($query in @("id:$sn", $sn)) {
        $uri = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos?projection=BASIC&maxResults=20&query=$([Uri]::EscapeDataString($query))&fields=$([Uri]::EscapeDataString($fields))"
        $r = Invoke-GoogleRequest -Method Get -Uri $uri -Token $token
        $hits = @(@($r.chromeosdevices) | Where-Object { $_ -and "$($_.serialNumber)".Trim() -eq $sn } | ForEach-Object { ConvertTo-GoogleDevice $_ })
        if ($hits.Count) { return ,$hits }
    }
    return ,@()
}

function Format-GoogleLookup {
    # What the window shows for one look-up: Google's record beside the station's.
    param([string]$Serial, [string]$AssetId, $Devices)
    $lines = New-Object System.Collections.ArrayList
    $mine = if ($AssetId) { "station: asset $AssetId, serial $Serial" } else { "serial $Serial (not tagged at this station)" }
    if (-not @($Devices).Count) {
        [void]$lines.Add("NOT IN GOOGLE ADMIN - $mine.")
        [void]$lines.Add('')
        [void]$lines.Add('No Chromebook with this serial is enrolled. Enroll it (Ctrl+Alt+E at the sign-in screen), then look again.')
        return ($lines -join "`r`n")
    }
    if (@($Devices).Count -gt 1) { [void]$lines.Add("$(@($Devices).Count) devices in Google Admin have this serial.") }
    foreach ($d in @($Devices)) {
        [void]$lines.Add("IN GOOGLE ADMIN - $mine.")
        [void]$lines.Add('')
        [void]$lines.Add("Status:     $($d.Status)")
        [void]$lines.Add("Model:      $($d.Model)")
        [void]$lines.Add("OU:         $($d.OU)")
        $aid = if ($d.AssetId) { $d.AssetId } else { '(none)' }
        $cmp = if (-not $AssetId) { '' } elseif (-not $d.AssetId) { "  <- the station has $AssetId; not in Google yet" }
               elseif ($d.AssetId -eq $AssetId) { '  (matches the station)' } else { "  <- DIFFERENT: the station has $AssetId" }
        [void]$lines.Add("Asset ID:   $aid$cmp")
        [void]$lines.Add("Location:   $(if ($d.Location) { $d.Location } else { '(none)' })")
        [void]$lines.Add("User:       $(if ($d.User) { $d.User } else { '(none)' })")
        [void]$lines.Add("Enrolled:   $(if ($d.Enrolled) { Format-LocalTime $d.Enrolled } else { '-' })")
        [void]$lines.Add("Last sync:  $(if ($d.LastSync) { Format-LocalTime $d.LastSync } else { '-' })")
        [void]$lines.Add('')
    }
    $p = if ($AssetId -and $script:PlaceByAsset) { $script:PlaceByAsset[$AssetId] } else { $null }
    if ($p) {
        $ou = if ($p.OU) { $p.OU } else { '(none)' }
        [void]$lines.Add("The station's last hand-out or check-in says: location $(if ($p.Location) { $p.Location } else { '(none)' }), OU $ou$(if ($p.StudentId) { ", user $($p.StudentId)" }).")
        [void]$lines.Add('Nothing is sent to Google yet; this window only reads.')
    }
    return ($lines -join "`r`n")
}

function Invoke-GoogleLookup([string]$Text) {
    # A serial or an asset tag, as typed or scanned. Returns the text to show.
    $t = "$Text".Trim()
    if (-not $t) { return 'Scan or type a serial or asset tag first.' }
    $d = Resolve-Device $t
    $serial = if ($d.State -eq 'tagged') { $d.Serial } else { Get-CleanSerial $t }
    if (-not $serial) { $serial = $t }
    $asset = if ($d.State -eq 'tagged') { $d.AssetId } else { '' }
    $found = Find-GoogleDevice $serial
    return (Format-GoogleLookup -Serial $serial -AssetId $asset -Devices $found)
}

function New-GoogleDialog {
    # The Google Admin window, built but not shown (the tests use it as is).
    param([string]$Device = '')
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = 'Google Admin (read-only)'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(620, 470)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 12); $intro.Size = New-Object System.Drawing.Size(588, 36)
    $intro.Text = "Look up a Chromebook in Google Admin by its serial or asset tag. This window only reads: it can't change anything in Google."
    $dlg.Controls.Add($intro)

    $who = New-Object System.Windows.Forms.Label
    $who.Name = 'lblWho'
    $who.Location = New-Object System.Drawing.Point(16, 56); $who.Size = New-Object System.Drawing.Size(380, 40)
    $who.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($who)

    $btnIn = New-Object System.Windows.Forms.Button
    $btnIn.Name = 'btnSignIn'; $btnIn.Text = 'Sign in...'
    $btnIn.Location = New-Object System.Drawing.Point(404, 58); $btnIn.Size = New-Object System.Drawing.Size(96, 30)
    $dlg.Controls.Add($btnIn)
    $btnOut = New-Object System.Windows.Forms.Button
    $btnOut.Name = 'btnSignOut'; $btnOut.Text = 'Sign out'
    $btnOut.Location = New-Object System.Drawing.Point(508, 58); $btnOut.Size = New-Object System.Drawing.Size(96, 30)
    $dlg.Controls.Add($btnOut)

    $lblQ = New-Object System.Windows.Forms.Label
    $lblQ.Location = New-Object System.Drawing.Point(16, 108); $lblQ.Size = New-Object System.Drawing.Size(300, 18)
    $lblQ.Text = 'Serial or asset tag'
    $dlg.Controls.Add($lblQ)
    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Name = 'txtLookup'
    $txt.Location = New-Object System.Drawing.Point(16, 128); $txt.Size = New-Object System.Drawing.Size(476, 30)
    $txt.Font = New-Object System.Drawing.Font('Consolas', 14)
    $txt.Text = $Device
    $dlg.Controls.Add($txt)
    $btnGo = New-Object System.Windows.Forms.Button
    $btnGo.Name = 'btnLookup'; $btnGo.Text = 'Look up'
    $btnGo.Location = New-Object System.Drawing.Point(500, 127); $btnGo.Size = New-Object System.Drawing.Size(104, 32)
    $dlg.Controls.Add($btnGo)

    $out = New-Object System.Windows.Forms.TextBox
    $out.Name = 'txtResult'
    $out.Multiline = $true; $out.ReadOnly = $true; $out.ScrollBars = 'Vertical'; $out.WordWrap = $true
    $out.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249)
    $out.Font = New-Object System.Drawing.Font('Consolas', 10)
    $out.Location = New-Object System.Drawing.Point(16, 172); $out.Size = New-Object System.Drawing.Size(588, 236)
    $dlg.Controls.Add($out)

    $close = New-Object System.Windows.Forms.Button
    $close.Text = 'Close'; $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $close.Location = New-Object System.Drawing.Point(508, 422); $close.Size = New-Object System.Drawing.Size(96, 32)
    $dlg.Controls.Add($close)
    $dlg.CancelButton = $close
    $dlg.AcceptButton = $btnGo

    # Kept in $script:GoogleUi: the click handlers run after this function returns.
    $script:GoogleUi = @{ Dialog = $dlg; Who = $who; SignIn = $btnIn; SignOut = $btnOut; Text = $txt; Lookup = $btnGo; Result = $out; Close = $close }
    $script:GoogleUi.Refresh = {
        $script:GoogleUi.Who.Text = Get-GoogleSignInText
        $signed = [bool](Read-GoogleSignIn)
        $script:GoogleUi.SignIn.Enabled = [bool](Find-GoogleClientFile)
        $script:GoogleUi.SignIn.Text = if ($signed) { 'Sign in again...' } else { 'Sign in...' }
        $script:GoogleUi.SignOut.Enabled = $signed
        $script:GoogleUi.Lookup.Enabled = $signed
    }
    $script:GoogleUi.DoLookup = {
        $script:GoogleUi.Result.Text = 'Looking up...'
        [System.Windows.Forms.Application]::DoEvents()
        try { $script:GoogleUi.Result.Text = Invoke-GoogleLookup $script:GoogleUi.Text.Text }
        catch {
            $script:GoogleUi.Result.Text = "COULD NOT LOOK IT UP`r`n`r`n$($_.Exception.Message)"
            if ("$($_.Exception.Data['Status'])" -eq '403') {
                $script:GoogleUi.Result.Text += "`r`n`r`nYour Google account may not have the Chrome device admin role, or the app isn't trusted for it (Security > API controls)."
            }
        }
        & $script:GoogleUi.Refresh
        $script:GoogleUi.Text.SelectAll(); $script:GoogleUi.Text.Focus() | Out-Null
    }
    $script:GoogleUi.DoSignIn = {
        param([scriptblock]$OpenUrl = $null)
        $script:GoogleUi.SignIn.Enabled = $false; $script:GoogleUi.Lookup.Enabled = $false
        $script:GoogleUi.Close.Text = 'Cancel'
        $script:GoogleUi.Result.Text = "Your browser is opening Google's sign-in page. Sign in there with your SVSU admin account; this window waits up to 5 minutes. Cancel stops waiting."
        try {
            $email = if ($OpenUrl) { Invoke-GoogleSignIn -OpenUrl $OpenUrl } else { Invoke-GoogleSignIn }
            $script:GoogleUi.Result.Text = "Signed in as $email. The sign-in is saved for this Windows user on this PC.`r`n`r`nScan or type a serial or asset tag, then Look up."
        } catch {
            $script:GoogleUi.Result.Text = "NOT SIGNED IN`r`n`r`n$($_.Exception.Message)"
            Write-ErrorLog $_ 'Google sign-in' | Out-Null
        }
        $script:GoogleUi.Close.Text = 'Close'
        & $script:GoogleUi.Refresh
    }
    $btnIn.Add_Click({ & $script:GoogleUi.DoSignIn })
    $btnOut.Add_Click({ Invoke-GoogleSignOut; $script:GoogleUi.Result.Text = 'Signed out. The saved sign-in is deleted from this PC.'; & $script:GoogleUi.Refresh })
    $btnGo.Add_Click({ & $script:GoogleUi.DoLookup })
    # Cancel while waiting for the browser stops the wait, not the window.
    $dlg.Add_FormClosing({
        param($s, $e)
        if ($script:GoogleUi.Close.Text -eq 'Cancel') { $script:GoogleCancel = $true; $e.Cancel = $true }
    })
    & $script:GoogleUi.Refresh
    return $script:GoogleUi
}

function Show-GoogleDialog {
    param($Owner, [string]$AssetId = '')
    $ui = New-GoogleDialog -Device $AssetId
    $ui.Dialog.Add_Shown({
        $script:GoogleUi.Text.Focus() | Out-Null
        if ($script:GoogleUi.Text.Text -and $script:GoogleUi.Lookup.Enabled) { & $script:GoogleUi.DoLookup }
    })
    [void]$ui.Dialog.ShowDialog($Owner)
    $ui.Dialog.Dispose()
}

# Setup > Google Admin..., and right-click a device > Look up in Google...
[void]$mnuSetup.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuSetup.DropDownItems.Add((New-MenuItem 'Google Admin (look up a Chromebook)...' { Show-GoogleDialog -Owner $form -AssetId (Get-SelectedTaggedId); Reset-Input }))
$miGoogle = New-Object System.Windows.Forms.ToolStripMenuItem 'Look up in Google Admin...'
$miGoogle.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { Show-GoogleDialog -Owner $form -AssetId $id }
    Reset-Input
})
[void]$cmPool.Items.Insert(1, $miGoogle)
