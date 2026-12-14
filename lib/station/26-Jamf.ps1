# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Jamf Pro, read only: iPads looked up by serial for audits and Manage.
# Not run on its own.
#
# Apple School Manager and Jamf enrol the iPads; the station only READS Jamf.
# Nothing is ever written to Jamf, and nothing about students is sent to it or
# read from it: a device's user fields (username, name, email) are not read.
#
#   Setup > Jamf sign-in...   the Jamf Pro address and a read-only API client
#                             (an API role with Read Mobile Devices). The
#                             secret is kept in data\jamf-signin.dat, encrypted
#                             for this Windows user on this PC (DPAPI). It is
#                             not in the backups and never goes to GitHub.
#   Audit devices             an iPad's row: managed, supervised, OS, last
#                             inventory update, asset tag, building and room,
#                             with flags (not in Jamf, not managed, not
#                             supervised, Lost Mode, no update for 30 days,
#                             a different or missing asset tag).
#   Manage > Device           the same look-up, shown on the Google side.
#
# Which types are in Jamf: JamfDeviceTypes in config.json, else iPad.

$script:JamfSignInPath = Join-Path (Split-Path -Parent $script:AssignPath) 'jamf-signin.dat'
$script:JamfAccess = $null     # @{ Token; Expires; Url } - in memory only

function Get-JamfDeviceTypes {
    $t = @($cfg.JamfDeviceTypes | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() })
    if ($t.Count) { return $t }
    return @('iPad')
}

function Test-JamfType([string]$Type) {
    return [bool](@(Get-JamfDeviceTypes) -contains "$Type".Trim())
}

function ConvertTo-JamfUrl([string]$Url) {
    # 'yourdistrict.jamfcloud.com/' -> 'https://yourdistrict.jamfcloud.com'.
    $u = "$Url".Trim().TrimEnd('/')
    if (-not $u) { return '' }
    if ($u -notmatch '^[a-z]+://') { $u = "https://$u" }
    if ($u -notmatch '^https://') { throw 'The Jamf address must start with https://.' }
    return $u
}

# ---------------------------------------------------------------- sign-in (saved)

function Save-JamfSignIn([string]$Url, [string]$ClientId, [string]$Secret) {
    $sec = ConvertTo-SecureString -String $Secret -AsPlainText -Force
    $o = [ordered]@{
        Url         = $Url
        ClientId    = $ClientId
        SavedUtc    = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
        WindowsUser = "$env:USERDOMAIN\$env:USERNAME"
        Secret      = (ConvertFrom-SecureString -SecureString $sec)   # DPAPI, this user on this PC
    }
    Write-TextFileAtomic -Path $script:JamfSignInPath -Lines @(($o | ConvertTo-Json))
    $script:JamfAccess = $null
}

function Read-JamfSignIn {
    # @{ Url; ClientId; Secret; SavedUtc } or $null. A file this Windows user
    # can't decrypt (another user, another PC) counts as no sign-in.
    if (-not $script:JamfSignInPath -or -not (Test-Path -LiteralPath $script:JamfSignInPath)) { return $null }
    try {
        $j = Get-Content -LiteralPath $script:JamfSignInPath -Raw | ConvertFrom-Json
        $sec = ConvertTo-SecureString -String ([string]$j.Secret)
        $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try { $s = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
        if (-not $s -or -not "$($j.Url)" -or -not "$($j.ClientId)") { return $null }
        return @{ Url = [string]$j.Url; ClientId = [string]$j.ClientId; Secret = $s; SavedUtc = [string]$j.SavedUtc }
    } catch { return $null }
}

function Remove-JamfSignIn {
    if (Test-Path -LiteralPath $script:JamfSignInPath) { Remove-Item -LiteralPath $script:JamfSignInPath -Force }
    $script:JamfAccess = $null
}

function Test-JamfReady { return [bool](Read-JamfSignIn) }

# ---------------------------------------------------------------- calls

function Invoke-JamfRequest {
    <#
        Every call to Jamf goes through here (the tests replace it). GET only,
        except the token request. Returns the parsed JSON, or $null for a 404
        (no such device). Throws a plain-English error otherwise.
    #>
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '')
    if (${function:Enable-Tls12}) { Enable-Tls12 }
    $h = @{ Accept = 'application/json' }
    if ($Token) { $h['Authorization'] = "Bearer $Token" }
    try {
        if ($null -ne $Body) { return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $h -Body $Body -ContentType 'application/x-www-form-urlencoded' -TimeoutSec 30 -UseBasicParsing }
        return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $h -TimeoutSec 30 -UseBasicParsing
    } catch {
        $code = 0
        try { $code = [int]$_.Exception.Response.StatusCode } catch { }
        if ($code -eq 404 -and $Method -eq 'Get') { return $null }
        $msg = switch ($code) {
            401 { 'Jamf did not accept the client ID or secret (or the API client is turned off).' }
            403 { 'This API client may not read mobile devices: give its API role Read Mobile Devices.' }
            0   { "Could not reach Jamf: $($_.Exception.Message)" }
            default { "Jamf said ($code): $($_.Exception.Message)" }
        }
        $err = New-Object System.Exception($msg)
        $err.Data['Status'] = $code
        throw $err
    }
}

function Get-JamfToken {
    # An access token for the saved sign-in (or -SignIn), reused until a minute
    # before it runs out.
    param($SignIn = $null)
    $s = if ($SignIn) { $SignIn } else { Read-JamfSignIn }
    if (-not $s) { throw 'Not signed in to Jamf (Setup > Jamf sign-in...).' }
    $a = $script:JamfAccess
    if (-not $SignIn -and $a -and $a.Url -eq $s.Url -and $a.Expires -gt [DateTime]::UtcNow.AddMinutes(1)) { return $a.Token }
    $body = "grant_type=client_credentials&client_id=$([Uri]::EscapeDataString($s.ClientId))&client_secret=$([Uri]::EscapeDataString($s.Secret))"
    $r = Invoke-JamfRequest -Method 'Post' -Uri "$($s.Url)/api/oauth/token" -Body $body
    if (-not $r -or -not "$($r.access_token)") { throw 'Jamf sent no access token.' }
    $life = 0; [void][int]::TryParse("$($r.expires_in)", [ref]$life); if ($life -le 0) { $life = 300 }
    $script:JamfAccess = @{ Token = [string]$r.access_token; Expires = [DateTime]::UtcNow.AddSeconds($life); Url = $s.Url }
    return $script:JamfAccess.Token
}

function Test-JamfSignIn([string]$Url, [string]$ClientId, [string]$Secret) {
    # Signs in with what was typed and reads Jamf's version: @{ Ok; Text }.
    try {
        $s = @{ Url = (ConvertTo-JamfUrl $Url); ClientId = "$ClientId".Trim(); Secret = "$Secret" }
        if (-not $s.Url -or -not $s.ClientId -or -not $s.Secret) { return @{ Ok = $false; Text = 'Fill in the address, the client ID and the secret.' } }
        $tok = Get-JamfToken -SignIn $s
        $v = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)/api/v1/jamf-pro-version" -Token $tok
        $ver = if ($v -and "$($v.version)") { " (Jamf Pro $($v.version))" } else { '' }
        $script:JamfAccess = @{ Token = $tok; Expires = [DateTime]::UtcNow.AddMinutes(4); Url = $s.Url }
        return @{ Ok = $true; Text = "Signed in to $($s.Url)$ver." ; Url = $s.Url }
    } catch { return @{ Ok = $false; Text = "$($_.Exception.Message)" } }
}

function Get-JamfValue($Obj, [string[]]$Names) {
    # The first of these properties the object has (Jamf's JSON names vary a little).
    if ($null -eq $Obj) { return $null }
    foreach ($n in $Names) { $p = $Obj.PSObject.Properties[$n]; if ($p -and $null -ne $p.Value -and "$($p.Value)" -ne '') { return $p.Value } }
    return $null
}

function ConvertFrom-JamfEpoch($Ms) {
    # Jamf's epoch milliseconds -> 'yyyy-MM-ddTHH:mm:ssZ', or ''.
    $n = [long]0
    if (-not [long]::TryParse("$Ms", [ref]$n) -or $n -le 0) { return '' }
    return ([DateTime]'1970-01-01Z').ToUniversalTime().AddMilliseconds($n).ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
}

function ConvertTo-JamfDevice($Md) {
    # Jamf's mobile device record -> the shape the audit and Manage use. The
    # location section's user fields are deliberately not read.
    $g = $Md.general; $sec = $Md.security; $loc = $Md.location
    $managed = [bool](Get-JamfValue $g @('managed'))
    $sup = [bool](Get-JamfValue $g @('supervised'))
    $status = if (-not $managed) { 'Jamf: Not managed' } elseif ($sup) { 'Jamf: Managed, supervised' } else { 'Jamf: Managed, not supervised' }
    $os = "$(Get-JamfValue $g @('os_version', 'osVersion'))"
    $build = "$(Get-JamfValue $g @('os_build', 'osBuild'))"
    $place = @(@("$(Get-JamfValue $loc @('building'))", "$(Get-JamfValue $loc @('room'))") | Where-Object { $_.Trim() }) -join ' / '
    return [pscustomobject]@{
        Source = 'Jamf'; Id = "$(Get-JamfValue $g @('id'))"; Name = "$(Get-JamfValue $g @('display_name', 'name', 'device_name'))"
        Serial = "$(Get-JamfValue $g @('serial_number', 'serialNumber'))"; Model = "$(Get-JamfValue $g @('model_display', 'modelDisplay', 'model'))"
        OsVersion = $(if ($build) { "$os ($build)" } else { $os }); Status = $status; Managed = $managed; Supervised = $sup
        LastSync = (ConvertFrom-JamfEpoch (Get-JamfValue $g @('last_inventory_update_epoch')))
        AssetId = "$(Get-JamfValue $g @('asset_tag', 'assetTag'))".Trim(); OU = $place; Location = $place
        LostMode = [bool](Get-JamfValue $sec @('lost_mode_enabled')); ActivationLock = [bool](Get-JamfValue $sec @('activation_lock_enabled'))
        Battery = "$(Get-JamfValue $g @('battery_level'))"
    }
}

function Find-JamfMobileDevice([string]$Serial) {
    # The iPad with this serial in Jamf, or $null.
    $s = Read-JamfSignIn
    if (-not $s) { throw 'Not signed in to Jamf (Setup > Jamf sign-in...).' }
    $sn = "$Serial".Trim()
    if (-not $sn) { return $null }
    $tok = Get-JamfToken
    $r = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)/JSSResource/mobiledevices/serialnumber/$([Uri]::EscapeDataString($sn))" -Token $tok
    if (-not $r -or -not $r.mobile_device) { return $null }
    return (ConvertTo-JamfDevice $r.mobile_device)
}

function Format-JamfLookup([string]$Serial, $Device) {
    # Manage > Device: Jamf's side of one iPad.
    if (-not $Device) { return "NOT IN JAMF`r`n`r`nJamf has no mobile device with serial $Serial." }
    $l = New-Object System.Collections.ArrayList
    [void]$l.Add("IN JAMF - $($Device.Name)")
    [void]$l.Add('')
    [void]$l.Add("Status:     $(([string]$Device.Status) -replace '^Jamf: ', '')")
    [void]$l.Add("Model:      $($Device.Model)")
    [void]$l.Add("OS:         $($Device.OsVersion)")
    [void]$l.Add("Updated:    $(if ($Device.LastSync) { Format-LocalTime $Device.LastSync } else { 'never' }) (last inventory)")
    [void]$l.Add("Asset tag:  $(if ($Device.AssetId) { $Device.AssetId } else { '(none)' })")
    if ($Device.Location) { [void]$l.Add("Location:   $($Device.Location)") }
    if ($Device.Battery) { [void]$l.Add("Battery:    $($Device.Battery)%") }
    if ($Device.LostMode) { [void]$l.Add('LOST MODE IS ON') }
    if ($Device.ActivationLock) { [void]$l.Add('Activation Lock is on') }
    [void]$l.Add('')
    [void]$l.Add('Read only: change it in Jamf Pro.')
    return ($l -join "`r`n")
}

function Get-JamfAuditFlags($Row) {
    # What doesn't add up for one audited iPad.
    $t = $Row.Target; $d = $Row.Device
    $f = New-Object System.Collections.ArrayList
    if (-not $t.Tagged) { [void]$f.Add('Not tagged here') }
    if (-not $d.Managed) { [void]$f.Add('Not managed in Jamf') }
    elseif (-not $d.Supervised) { [void]$f.Add('Not supervised') }
    if ($d.LostMode) { [void]$f.Add('Lost Mode on') }
    $cond = if ($t.Tagged) { Get-DeviceCondition $t.AssetId } else { $null }
    if ($cond -and $cond.Status -eq 'Decommissioned' -and $d.Managed) { [void]$f.Add('Decommissioned here, still managed in Jamf') }
    if ($t.Tagged -and $d.AssetId -and $d.AssetId -ne $t.AssetId) { [void]$f.Add("Jamf has asset tag $($d.AssetId)") }
    if ($t.Tagged -and -not $d.AssetId) { [void]$f.Add('No asset tag in Jamf') }
    $when = [DateTime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ("$($d.LastSync)" -and [DateTime]::TryParse("$($d.LastSync)", [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$when)) {
        $days = [int]([DateTime]::UtcNow - $when).TotalDays
        if ($days -ge $script:AuditStaleDays) { [void]$f.Add("No Jamf update for $days days") }
    }
    return @($f)
}

function Add-JamfToAuditRow($Row) {
    <#
        An audit row from Get-RecycleRow, with Jamf's side added: a tagged
        iPad (Jamf type), or a serial neither the station nor Google knows.
        Without a Jamf sign-in a tagged iPad stays "station only".
    #>
    $t = $Row.Target
    $jamfType = [bool]($t.Tagged -and $Row.Type -and (Test-JamfType $Row.Type))
    $unknown = [bool](-not $t.Tagged -and -not $Row.Device -and $t.Serial)
    if (-not ($jamfType -or $unknown)) { return }
    if (-not (Test-JamfReady)) { return }
    try {
        $jd = Find-JamfMobileDevice ([string]$t.Serial)
        if ($jd) { $Row.Device = $jd; $Row.StationOnly = $false; $Row.Problem = ''; return }
        if ($jamfType) { $Row.StationOnly = $false; $Row.NotInJamf = $true; $Row.Problem = '' }
    } catch {
        if ($jamfType) { $Row.Problem = "Jamf: $($_.Exception.Message)" }
    }
}

# ---------------------------------------------------------------- Setup > Jamf sign-in...

function Show-JamfDialog {
    # -Test (self-test) gets the built window, never shown, with its parts.
    param($Owner = $form, [scriptblock]$Test = $null)
    $dlg = New-SmallDialog 'Jamf sign-in' 560 336
    $null = Add-DialogControl $dlg 'Label' '' 'A read-only Jamf Pro API client: in Jamf Pro, Settings > API Roles and Clients. Its role needs Read Mobile Devices and nothing that changes anything. The station only reads Jamf, and sends it nothing about students.' 14 12 532 50
    $null = Add-DialogControl $dlg 'Label' '' 'Jamf Pro address' 14 72 150 20
    $txtUrl = Add-DialogControl $dlg 'TextBox' 'txtJamfUrl' '' 170 70 376 24
    $null = Add-DialogControl $dlg 'Label' '' 'Client ID' 14 106 150 20
    $txtId = Add-DialogControl $dlg 'TextBox' 'txtJamfClientId' '' 170 104 376 24
    $null = Add-DialogControl $dlg 'Label' '' 'Client secret' 14 140 150 20
    $txtSecret = Add-DialogControl $dlg 'TextBox' 'txtJamfSecret' '' 170 138 376 24
    $txtSecret.UseSystemPasswordChar = $true
    $lblState = Add-DialogControl $dlg 'Label' 'lblJamfState' '' 14 176 532 70
    $btnSave = Add-DialogControl $dlg 'Button' 'btnJamfSave' 'Test and save' 214 290 116 32
    $btnOut = Add-DialogControl $dlg 'Button' 'btnJamfSignOut' 'Sign out' 336 290 100 32
    $btnClose = Add-DialogControl $dlg 'Button' 'btnJamfClose' 'Close' 446 290 100 32
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $btnClose; $dlg.AcceptButton = $btnSave
    $script:JamfUi = @{ Dialog = $dlg; Url = $txtUrl; ClientId = $txtId; Secret = $txtSecret; State = $lblState; Save = $btnSave; SignOut = $btnOut; Close = $btnClose }
    $script:JamfUi.Show = {
        $ui = $script:JamfUi
        $s = Read-JamfSignIn
        if ($s) {
            $ui.Url.Text = $s.Url; $ui.ClientId.Text = $s.ClientId
            $ui.State.Text = "Signed in as API client $($s.ClientId) on $($s.Url). The secret is saved, encrypted for $env:USERNAME on this PC. Leave the secret box empty to keep it."
            $ui.SignOut.Enabled = $true
        } else {
            $ui.State.Text = 'Not signed in. iPads are tracked at the station only until you are.'
            $ui.SignOut.Enabled = $false
        }
    }
    $script:JamfUi.DoSave = {
        $ui = $script:JamfUi
        $secret = "$($ui.Secret.Text)"
        if (-not $secret) { $old = Read-JamfSignIn; if ($old -and "$($ui.ClientId.Text)".Trim() -eq $old.ClientId) { $secret = $old.Secret } }
        $ui.State.Text = 'Signing in to Jamf...'; try { $ui.State.Refresh() } catch { }
        $r = Test-JamfSignIn $ui.Url.Text $ui.ClientId.Text $secret
        if (-not $r.Ok) { $ui.State.Text = "NOT SAVED: $($r.Text)"; return $false }
        try { Save-JamfSignIn -Url $r.Url -ClientId ("$($ui.ClientId.Text)".Trim()) -Secret $secret } catch { $ui.State.Text = "NOT SAVED: $($_.Exception.Message)"; return $false }
        $ui.Secret.Text = ''
        & $ui.Show
        $ui.State.Text = "$($r.Text) Saved. $($ui.State.Text)"
        return $true
    }
    $script:JamfUi.DoSignOut = {
        $ui = $script:JamfUi
        Remove-JamfSignIn; $ui.Secret.Text = ''; & $ui.Show
        $ui.State.Text = "Signed out: the saved secret is deleted. $($ui.State.Text)"
    }
    $btnSave.Add_Click({ $null = & $script:JamfUi.DoSave })
    $btnOut.Add_Click({ & $script:JamfUi.DoSignOut })
    & $script:JamfUi.Show
    try {
        if ($Test) { $null = $dlg.Handle; & $Test $script:JamfUi }
        else { [void]$dlg.ShowDialog($Owner) }
    } finally { $dlg.Dispose(); $script:JamfUi = $null }
}

# After Google sign-in... in Setup.
$jamfAt = $mnuSetup.DropDownItems.Count
for ($i = 0; $i -lt $mnuSetup.DropDownItems.Count; $i++) { if ($mnuSetup.DropDownItems[$i].Text -eq 'Google sign-in...') { $jamfAt = $i + 1 } }
$mnuSetup.DropDownItems.Insert($jamfAt, (New-MenuItem 'Jamf sign-in...' { Show-JamfDialog -Owner $form; Reset-Input }))
