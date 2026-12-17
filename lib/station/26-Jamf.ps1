# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Jamf Pro: iPads (mobile devices) and Macs (computers). Looked up by serial
# for audits and Manage, and - with an update client - told about hand-outs,
# check-ins and carts, the way Update Google tells Google about Chromebooks.
# Not run on its own.
#
# Apple School Manager and Jamf enrol the devices. What the station sends
# (Update Jamf, ticked with Update Google): the asset tag (only when Jamf has
# none), the student ID as the username on a hand-out (cleared on check-in),
# the school as the building (only a building Jamf already has), the cart slot
# as the room, and the Batch / PO text from tagging as the PO number (only
# when Jamf has none). Nothing else about students: real name and email are
# never sent, and the station never reads the user fields back. Who has a
# device is only ever set at the station, by a tech.
#
#   Setup > Jamf sign-in...   the Jamf Pro address, a read-only API client
#                             (Read Mobile Devices, Read Computers) for
#                             look-ups, and optionally an update client
#                             (adds Update Mobile Devices, Update Computers,
#                             Read Buildings) for Update Jamf. The secrets are
#                             kept in data\jamf-signin.dat, encrypted for this
#                             Windows user on this PC (DPAPI); not backed up,
#                             never in git.
#   data\jamf-changes.csv     every field sent, like google-changes.csv.
#   Retry list                a device Jamf could not be told about goes on
#                             the same retry list as Google's.
#
# Which types are in Jamf: JamfMobileTypes (else iPad) and JamfComputerTypes
# (else Mac) in config.json.

$script:JamfSignInPath = Join-Path (Split-Path -Parent $script:AssignPath) 'jamf-signin.dat'
$script:JamfChangesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'jamf-changes.csv'
$script:JamfAccess = @{}        # client ID -> @{ Token; Expires; Url } - in memory only
$script:JamfBuildings = $null   # @{ At; Names } - read once in a while

function Get-JamfTypeList([string]$Key, [string[]]$Default) {
    $t = @($cfg[$Key] | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() })
    if ($t.Count) { return $t }
    return $Default
}
function Get-JamfDeviceTypes { return @(@(Get-JamfTypeList 'JamfMobileTypes' @('iPad')) + @(Get-JamfTypeList 'JamfComputerTypes' @('Mac'))) }
function Test-JamfType([string]$Type) { return [bool](@(Get-JamfDeviceTypes) -contains "$Type".Trim()) }
function Get-JamfKind([string]$Type) {
    # 'computer' for a Mac, 'mobile' for an iPad, '' for anything else.
    $t = "$Type".Trim()
    if (@(Get-JamfTypeList 'JamfComputerTypes' @('Mac')) -contains $t) { return 'computer' }
    if (@(Get-JamfTypeList 'JamfMobileTypes' @('iPad')) -contains $t) { return 'mobile' }
    return ''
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

function Protect-JamfText([string]$Text) {
    if (-not $Text) { return '' }
    return (ConvertFrom-SecureString -SecureString (ConvertTo-SecureString -String $Text -AsPlainText -Force))   # DPAPI, this user on this PC
}
function Unprotect-JamfText([string]$Text) {
    if (-not $Text) { return '' }
    $sec = ConvertTo-SecureString -String $Text
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

function Save-JamfSignIn {
    param([string]$Url, [string]$ClientId, [string]$Secret, [string]$WriteClientId = '', [string]$WriteSecret = '')
    $o = [ordered]@{
        Url           = $Url
        ClientId      = $ClientId
        WriteClientId = $(if ($WriteClientId -and $WriteSecret) { $WriteClientId } else { '' })
        SavedUtc      = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
        WindowsUser   = "$env:USERDOMAIN\$env:USERNAME"
        Secret        = (Protect-JamfText $Secret)
        WriteSecret   = $(if ($WriteClientId -and $WriteSecret) { Protect-JamfText $WriteSecret } else { '' })
    }
    Write-TextFileAtomic -Path $script:JamfSignInPath -Lines @(($o | ConvertTo-Json))
    $script:JamfAccess = @{}
    $script:JamfBuildings = $null
}

function Read-JamfSignIn {
    # @{ Url; ClientId; Secret; WriteClientId; WriteSecret; SavedUtc } or $null.
    # A file this Windows user can't decrypt (another user, another PC) counts
    # as no sign-in.
    if (-not $script:JamfSignInPath -or -not (Test-Path -LiteralPath $script:JamfSignInPath)) { return $null }
    try {
        $j = Get-Content -LiteralPath $script:JamfSignInPath -Raw | ConvertFrom-Json
        $s = Unprotect-JamfText ([string]$j.Secret)
        if (-not $s -or -not "$($j.Url)" -or -not "$($j.ClientId)") { return $null }
        $ws = ''; try { $ws = Unprotect-JamfText ([string]$j.WriteSecret) } catch { $ws = '' }
        $wid = if ($ws) { [string]$j.WriteClientId } else { '' }
        return @{ Url = [string]$j.Url; ClientId = [string]$j.ClientId; Secret = $s; WriteClientId = $wid; WriteSecret = $ws; SavedUtc = [string]$j.SavedUtc }
    } catch { return $null }
}

function Remove-JamfSignIn {
    if (Test-Path -LiteralPath $script:JamfSignInPath) { Remove-Item -LiteralPath $script:JamfSignInPath -Force }
    $script:JamfAccess = @{}
    $script:JamfBuildings = $null
}

function Test-JamfReady { return [bool](Read-JamfSignIn) }
function Test-JamfWriteReady { $s = Read-JamfSignIn; return [bool]($s -and $s.WriteClientId) }

# ---------------------------------------------------------------- calls

function Invoke-JamfRequest {
    <#
        Every call to Jamf goes through here (the tests replace it). Returns the
        parsed reply, or $null for a 404 on a GET (no such device). Throws a
        plain-English error otherwise. -Xml sends $Body as XML (a PUT);
        otherwise a body is a form (the token request).
    #>
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Xml)
    if (${function:Enable-Tls12}) { Enable-Tls12 }
    $h = @{ Accept = 'application/json' }
    if ($Token) { $h['Authorization'] = "Bearer $Token" }
    # Off the window's thread (Invoke-WebCall, 02b-Native.ps1): it keeps painting.
    $w = if ($Xml) { Invoke-WebCall -Method $Method -Uri $Uri -Headers $h -Body ([Text.Encoding]::UTF8.GetBytes([string]$Body)) -ContentType 'application/xml; charset=utf-8' }
         elseif ($null -ne $Body) { Invoke-WebCall -Method $Method -Uri $Uri -Headers $h -Body $Body -ContentType 'application/x-www-form-urlencoded' }
         else { Invoke-WebCall -Method $Method -Uri $Uri -Headers $h }
    # A JSON list comes back as one list, as Invoke-RestMethod gave it.
    if ($w.Ok) { if ($w.Result -is [array]) { return ,$w.Result }; return $w.Result }
    & {
        $code = [int]$w.Code
        if ($code -eq 404 -and $Method -eq 'Get') { return }
        $said = ("$($w.Details)" -replace '<[^>]+>', ' ' -replace '\s+', ' ').Trim()
        if ($said.Length -gt 200) { $said = $said.Substring(0, 200) }
        $msg = switch ($code) {
            401 { 'Jamf did not accept the client ID or secret (or the API client is turned off).' }
            403 { if ($Method -eq 'Get') { 'This API client may not read that: its API role needs Read Mobile Devices and Read Computers.' } else { 'This API client may not change devices: its API role needs Update Mobile Devices and Update Computers.' } }
            409 { "Jamf refused the change$(if ($said) { ": $said" } else { '.' })" }
            0   { "Could not reach Jamf: $($w.Message)" }
            default { "Jamf said ($code)$(if ($said) { ": $said" } else { ": $($w.Message)" })" }
        }
        $err = New-Object System.Exception($msg)
        $err.Data['Status'] = $code
        throw $err
    }
}

function Get-JamfToken {
    # An access token for the saved read client (or -Write: the update client,
    # or -SignIn: one being tested), reused until a minute before it runs out.
    param($SignIn = $null, [switch]$Write)
    $s = if ($SignIn) { $SignIn } else { Read-JamfSignIn }
    if (-not $s) { throw 'Not signed in to Jamf (Setup > Jamf sign-in...).' }
    $id = $s.ClientId; $secret = $s.Secret
    if ($Write) {
        if (-not $s.WriteClientId) { throw 'No Jamf update client saved (Setup > Jamf sign-in...).' }
        $id = $s.WriteClientId; $secret = $s.WriteSecret
    }
    if ($script:JamfAccess -isnot [hashtable]) { $script:JamfAccess = @{} }
    $a = $script:JamfAccess[$id]
    if (-not $SignIn -and $a -and $a.Url -eq $s.Url -and $a.Expires -gt [DateTime]::UtcNow.AddMinutes(1)) { return $a.Token }
    $body = "grant_type=client_credentials&client_id=$([Uri]::EscapeDataString($id))&client_secret=$([Uri]::EscapeDataString($secret))"
    $r = Invoke-JamfRequest -Method 'Post' -Uri "$($s.Url)/api/oauth/token" -Body $body
    if (-not $r -or -not "$($r.access_token)") { throw 'Jamf sent no access token.' }
    $life = 0; [void][int]::TryParse("$($r.expires_in)", [ref]$life); if ($life -le 0) { $life = 300 }
    $script:JamfAccess[$id] = @{ Token = [string]$r.access_token; Expires = [DateTime]::UtcNow.AddSeconds($life); Url = $s.Url }
    return $script:JamfAccess[$id].Token
}

function Test-JamfSignIn([string]$Url, [string]$ClientId, [string]$Secret) {
    # Signs in with one client as typed and reads Jamf's version: @{ Ok; Text; Url }.
    try {
        $s = @{ Url = (ConvertTo-JamfUrl $Url); ClientId = "$ClientId".Trim(); Secret = "$Secret" }
        if (-not $s.Url -or -not $s.ClientId -or -not $s.Secret) { return @{ Ok = $false; Text = 'Fill in the address, the client ID and the secret.' } }
        $tok = Get-JamfToken -SignIn $s
        $v = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)/api/v1/jamf-pro-version" -Token $tok
        $ver = if ($v -and "$($v.version)") { " (Jamf Pro $($v.version))" } else { '' }
        return @{ Ok = $true; Text = "Signed in to $($s.Url)$ver."; Url = $s.Url }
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

function Get-JamfFileVault($Storage) {
    # $true / $false from the boot volume's FileVault status, $null if Jamf
    # didn't say. The storage section's shape varies, so it is searched.
    $found = $null
    $walk = $null
    $walk = {
        param($o)
        if ($null -eq $o) { return }
        if ($o -is [System.Array] -or $o -is [System.Collections.IList]) { foreach ($x in $o) { & $walk $x }; return }
        if ($o -isnot [pscustomobject]) { return }
        $st = "$(Get-JamfValue $o @('filevault2_status', 'filevault_status'))"
        $boot = ("$(Get-JamfValue $o @('type'))" -eq 'boot') -or ("$(Get-JamfValue $o @('name'))" -match 'boot')
        if ($st -and $boot) { $script:JamfFvFound = ($st -match '^Encrypted') }
        foreach ($p in $o.PSObject.Properties) { if ($p.Value -is [pscustomobject] -or $p.Value -is [System.Array]) { & $walk $p.Value } }
    }
    $script:JamfFvFound = $null
    & $walk $Storage
    $found = $script:JamfFvFound
    return $found
}

function ConvertTo-JamfDevice($Rec, [string]$Kind = 'mobile') {
    # Jamf's mobile device or computer record -> the shape the audit, Manage
    # and Update Jamf use. The location section's user fields are not read.
    $g = $Rec.general; $loc = $Rec.location; $pur = $Rec.purchasing
    $hw = if ($Kind -eq 'computer') { $Rec.hardware } else { $g }
    $managed = if ($Kind -eq 'computer') { [bool](Get-JamfValue $g.remote_management @('managed')) } else { [bool](Get-JamfValue $g @('managed')) }
    $sup = [bool](Get-JamfValue $g @('supervised'))
    $status = if (-not $managed) { 'Jamf: Not managed' } elseif ($sup) { 'Jamf: Managed, supervised' } else { 'Jamf: Managed, not supervised' }
    $os = "$(Get-JamfValue $hw @('os_version', 'osVersion'))"
    $build = "$(Get-JamfValue $hw @('os_build', 'osBuild'))"
    $bld = "$(Get-JamfValue $loc @('building'))".Trim(); $room = "$(Get-JamfValue $loc @('room'))".Trim()
    $place = @(@($bld, $room) | Where-Object { $_ }) -join ' / '
    $inv = ConvertFrom-JamfEpoch (Get-JamfValue $g @('last_inventory_update_epoch', 'report_date_epoch'))
    $contact = if ($Kind -eq 'computer') { ConvertFrom-JamfEpoch (Get-JamfValue $g @('last_contact_time_epoch')) } else { '' }
    $ade = $null
    if ($Kind -eq 'computer' -and $g.management_status) { $v = Get-JamfValue $g.management_status @('enrolled_via_dep'); if ($null -ne $v) { $ade = [bool]$v } }
    $sec = $Rec.security
    return [pscustomobject]@{
        Source = 'Jamf'; Kind = $Kind; Id = "$(Get-JamfValue $g @('id'))"; Name = "$(Get-JamfValue $g @('display_name', 'name', 'device_name'))"
        Serial = "$(Get-JamfValue $g @('serial_number', 'serialNumber'))"
        Model = "$(Get-JamfValue $hw @('model_display', 'modelDisplay', 'model'))"
        OsVersion = $(if ($build) { "$os ($build)" } else { $os }); Status = $status; Managed = $managed; Supervised = $sup
        # Last sync: a Mac's last check-in (it reports one), else the last inventory update.
        LastSync = $(if ($contact) { $contact } else { $inv }); LastInventory = $inv; LastContact = $contact
        AssetId = "$(Get-JamfValue $g @('asset_tag', 'assetTag'))".Trim(); Building = $bld; Room = $room; OU = $place; Location = $place
        PoNumber = "$(Get-JamfValue $pur @('po_number'))".Trim()
        LostMode = [bool](Get-JamfValue $sec @('lost_mode_enabled')); ActivationLock = [bool](Get-JamfValue $sec @('activation_lock_enabled', 'activation_lock'))
        Battery = "$(Get-JamfValue $g @('battery_level'))"
        FileVault = $(if ($Kind -eq 'computer') { Get-JamfFileVault $Rec.hardware.storage } else { $null }); Ade = $ade
    }
}

function Find-JamfDevice {
    # The device with this serial in Jamf, or $null. -Kind mobile | computer;
    # empty tries both. -Write uses the update client (it can read too).
    param([string]$Serial, [string]$Kind = '', [switch]$Write)
    $s = Read-JamfSignIn
    if (-not $s) { throw 'Not signed in to Jamf (Setup > Jamf sign-in...).' }
    $sn = "$Serial".Trim()
    if (-not $sn) { return $null }
    $tok = if ($Write) { Get-JamfToken -Write } else { Get-JamfToken }
    $kinds = if ($Kind) { @($Kind) } else { @('mobile', 'computer') }
    foreach ($k in $kinds) {
        $path = if ($k -eq 'computer') { 'computers' } else { 'mobiledevices' }
        $r = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)/JSSResource/$path/serialnumber/$([Uri]::EscapeDataString($sn))" -Token $tok
        $rec = if ($r) { if ($k -eq 'computer') { $r.computer } else { $r.mobile_device } } else { $null }
        if ($rec) { return (ConvertTo-JamfDevice $rec $k) }
    }
    return $null
}
function Find-JamfMobileDevice([string]$Serial) { return (Find-JamfDevice -Serial $Serial -Kind 'mobile') }

function Format-JamfLookup([string]$Serial, $Device) {
    # Manage > Device: Jamf's side of one iPad or Mac.
    if (-not $Device) { return "NOT IN JAMF`r`n`r`nJamf has no device with serial $Serial." }
    $l = New-Object System.Collections.ArrayList
    [void]$l.Add("IN JAMF - $($Device.Name)")
    [void]$l.Add('')
    [void]$l.Add("Status:     $(([string]$Device.Status) -replace '^Jamf: ', '')")
    [void]$l.Add("Model:      $($Device.Model)")
    [void]$l.Add("OS:         $($Device.OsVersion)")
    if ($Device.LastContact) { [void]$l.Add("Check-in:   $(Format-LocalTime $Device.LastContact)") }
    [void]$l.Add("Updated:    $(if ($Device.LastInventory) { Format-LocalTime $Device.LastInventory } else { 'never' }) (last inventory)")
    [void]$l.Add("Asset tag:  $(if ($Device.AssetId) { $Device.AssetId } else { '(none)' })")
    if ($Device.Location) { [void]$l.Add("Location:   $($Device.Location)") }
    if ($Device.PoNumber) { [void]$l.Add("PO number:  $($Device.PoNumber)") }
    if ($Device.Battery) { [void]$l.Add("Battery:    $($Device.Battery)%") }
    if ($null -ne $Device.FileVault) { [void]$l.Add("FileVault:  $(if ($Device.FileVault) { 'on' } else { 'OFF' })") }
    if ($null -ne $Device.Ade) { [void]$l.Add("Enrolled:   $(if ($Device.Ade) { 'Automated Device Enrollment' } else { 'NOT through Automated Device Enrollment' })") }
    if ($Device.LostMode) { [void]$l.Add('LOST MODE IS ON') }
    if ($Device.ActivationLock) { [void]$l.Add('Activation Lock is on') }
    return ($l -join "`r`n")
}

# ---------------------------------------------------------------- profiles and apps (read only)

function Get-JamfNameList($Value, [string]$Inner) {
    # Jamf's classic lists come as a list, or as @{ size; <inner> = list }.
    if ($null -eq $Value) { return @() }
    if ($Inner -and $Value.PSObject.Properties[$Inner]) { $Value = $Value.$Inner }
    return @(@($Value) | Where-Object { $null -ne $_ })
}

function Get-JamfDeviceSetup {
    <#
        Manage > Device > Profiles, apps: what Jamf has on one iPad or Mac, read
        each time with the look-up client and never saved. Returns
        @{ Rows = @(@{ What; Name; Detail }); Missed = @(parts not read) }.
        What: Profile, Policy (Macs), App, Group. Only names, versions and dates
        are read: the user fields Jamf keeps with a Mac's profiles are not.
    #>
    param($Device)
    $s = Read-JamfSignIn
    if (-not $s) { throw 'Not signed in to Jamf (Setup > Jamf sign-in...).' }
    if (-not $Device -or -not "$($Device.Id)") { throw 'Jamf gave no ID for this device.' }
    $tok = Get-JamfToken
    $id = [Uri]::EscapeDataString("$($Device.Id)")
    $rows = New-Object System.Collections.ArrayList
    $missed = New-Object System.Collections.ArrayList
    $add = { param($what, $name, $detail) $n = "$name".Trim(); if ($n) { [void]$rows.Add([pscustomobject]@{ What = $what; Name = $n; Detail = "$detail".Trim() }) } }
    if ($Device.Kind -eq 'computer') {
        $c = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)/api/v1/computers-inventory/$($id)?section=CONFIGURATION_PROFILES&section=APPLICATIONS" -Token $tok
        if (-not $c) { throw 'Jamf has no computer with that ID now.' }
        foreach ($x in @($c.configurationProfiles)) {
            if ($null -eq $x) { continue }
            $when = "$(Get-JamfValue $x @('lastInstalled'))"
            $d = ''; $dt = [DateTime]::MinValue
            if ($when -and [DateTime]::TryParse($when, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal, [ref]$dt)) { $d = "installed $(Format-LocalTime ($dt.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)))" }
            & $add 'Profile' (Get-JamfValue $x @('displayName', 'name')) $d
        }
        foreach ($x in @($c.applications)) {
            if ($null -eq $x) { continue }
            $d = "$(Get-JamfValue $x @('version'))"
            if ([bool](Get-JamfValue $x @('macAppStore'))) { $d = "$d (App Store)".Trim() }
            if ([bool](Get-JamfValue $x @('updateAvailable'))) { $d = "$d, update available".Trim(', ') }
            & $add 'App' (Get-JamfValue $x @('name')) $d
        }
        try {
            $m = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)/JSSResource/computermanagement/id/$id" -Token $tok
            $cm = if ($m) { $m.computer_management } else { $null }
            if ($cm) {
                foreach ($x in (Get-JamfNameList $cm.policies 'policy')) { & $add 'Policy' (Get-JamfValue $x @('name')) "$(Get-JamfValue $x @('triggers', 'trigger'))" }
                foreach ($x in (Get-JamfNameList $cm.static_groups 'group')) { & $add 'Group' $(if ($x -is [string]) { $x } else { Get-JamfValue $x @('name') }) 'static' }
                foreach ($x in (Get-JamfNameList $cm.smart_groups 'group')) { & $add 'Group' $(if ($x -is [string]) { $x } else { Get-JamfValue $x @('name') }) 'smart' }
            } else { [void]$missed.Add('policies and groups') }
        } catch { [void]$missed.Add("policies and groups ($($_.Exception.Message))") }
    } else {
        $d = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)/api/v2/mobile-devices/$id/detail" -Token $tok
        if (-not $d) { throw 'Jamf has no mobile device with that ID now.' }
        $ios = $d.ios
        foreach ($x in @($ios.configurationProfiles)) { if ($null -ne $x) { $v = "$(Get-JamfValue $x @('version'))"; & $add 'Profile' (Get-JamfValue $x @('displayName', 'name')) $(if ($v) { "version $v" } else { '' }) } }
        foreach ($x in @($ios.applications)) { if ($null -ne $x) { & $add 'App' (Get-JamfValue $x @('name')) (Get-JamfValue $x @('shortVersion', 'version')) } }
        try {
            $g = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)/JSSResource/mobiledevices/id/$id/subset/MobileDeviceGroups" -Token $tok
            $md = if ($g) { $g.mobile_device } else { $null }
            if ($md) { foreach ($x in (Get-JamfNameList $md.mobile_device_groups 'mobile_device_group')) { & $add 'Group' (Get-JamfValue $x @('name')) '' } }
            else { [void]$missed.Add('groups') }
        } catch { [void]$missed.Add("groups ($($_.Exception.Message))") }
    }
    $order = @{ Profile = 1; Policy = 2; App = 3; Group = 4 }
    $sorted = @($rows | Sort-Object @{ Expression = { $order[$_.What] } }, Name)
    return @{ Rows = $sorted; Missed = @($missed) }
}

function Format-JamfSetupCount($Setup) {
    # 'Jamf: 9 profiles, 47 apps, 3 groups.' (the Manage result box).
    $c = [ordered]@{ Profile = 'profile'; Policy = 'polic'; App = 'app'; Group = 'group' }
    $parts = @()
    foreach ($k in $c.Keys) {
        $n = @($Setup.Rows | Where-Object { $_.What -eq $k }).Count
        if ($k -eq 'Policy') { if ($n) { $parts += "$n $(if ($n -eq 1) { 'policy' } else { 'policies' })" } }
        elseif ($n -or $k -ne 'Group') { $parts += "$n $($c[$k])$(if ($n -ne 1) { 's' })" }
    }
    $txt = "Jamf: $($parts -join ', ')."
    if (@($Setup.Missed).Count) { $txt += " Not read: $(@($Setup.Missed) -join '; ')." }
    return $txt
}

function Show-JamfSetupWindow {
    <#
        The Profiles, apps window: one list (What, Name, Version / details) with
        a filter box and a What picker. Read only. -Test: built, handed to the
        script block, closed (never shown).
    #>
    param($Device, $Setup, [string]$Title = '', $Owner = $null, [scriptblock]$Test = $null)
    $kind = if ($Device.Kind -eq 'computer') { 'Mac' } else { 'iPad' }
    $dlg = New-SmallDialog "Profiles and apps: $(if ($Title) { $Title } else { $Device.Name })" 760 560
    $dlg.FormBorderStyle = 'Sizable'; $dlg.MaximizeBox = $true; $dlg.MinimumSize = New-Object System.Drawing.Size(560, 360)
    $head = Add-DialogControl $dlg 'Label' 'lblJamfSetupHead' "What Jamf has on this $kind now (read from Jamf, not saved). $(Format-JamfSetupCount $Setup)" 12 10 736 34
    $null = Add-DialogControl $dlg 'Label' 'lblJamfSetupFind' 'Find' 12 50 34 20
    $find = Add-DialogControl $dlg 'TextBox' 'txtJamfSetupFind' '' 48 47 300 24
    $pick = Add-DialogControl $dlg 'ComboBox' 'cmbJamfSetupWhat' '' 360 47 150 24
    $pick.DropDownStyle = 'DropDownList'
    $whats = @('Everything') + @(@('Profile', 'Policy', 'App', 'Group') | Where-Object { $w = $_; @($Setup.Rows | Where-Object { $_.What -eq $w }).Count })
    foreach ($x in $whats) { [void]$pick.Items.Add($(switch ($x) { 'Profile' { 'Profiles' } 'Policy' { 'Policies' } 'App' { 'Apps' } 'Group' { 'Groups' } default { $x } })) }
    $pick.SelectedIndex = 0
    $lv = Add-DialogControl $dlg 'ListView' 'lvJamfSetup' '' 12 80 736 432
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.HideSelection = $false
    [void]$lv.Columns.Add('What', 80); [void]$lv.Columns.Add('Name', 400); [void]$lv.Columns.Add('Version / details', 230)
    $say = Add-DialogControl $dlg 'Label' 'lblJamfSetupSay' '' 12 524 600 24
    $close = Add-DialogControl $dlg 'Button' 'btnJamfSetupClose' 'Close' 660 520 88 30
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel; $dlg.CancelButton = $close
    $head.Anchor = 'Top,Left,Right'; $lv.Anchor = 'Top,Bottom,Left,Right'; $say.Anchor = 'Bottom,Left,Right'; $close.Anchor = 'Bottom,Right'
    $u = @{ Dialog = $dlg; List = $lv; Find = $find; What = $pick; Say = $say; Setup = $Setup; Whats = $whats }
    $u.Fill = {
        param($x)
        $q = $x.Find.Text.Trim()
        $wv = $x.Whats[[Math]::Max(0, $x.What.SelectedIndex)]
        $x.List.BeginUpdate(); $x.List.Items.Clear()
        $n = 0
        foreach ($r in @($x.Setup.Rows)) {
            if ($wv -ne 'Everything' -and $r.What -ne $wv) { continue }
            if ($q -and "$($r.Name) $($r.Detail)" -notlike "*$q*") { continue }
            $it = New-Object System.Windows.Forms.ListViewItem([string]$r.What)
            [void]$it.SubItems.Add([string]$r.Name); [void]$it.SubItems.Add([string]$r.Detail)
            [void]$x.List.Items.Add($it); $n++
        }
        $x.List.EndUpdate()
        $x.Say.Text = "Showing $n of $(@($x.Setup.Rows).Count)."
    }
    $dlg.Tag = $u
    $find.Add_TextChanged({ $x = $this.FindForm().Tag; & $x.Fill $x })
    $pick.Add_SelectedIndexChanged({ $x = $this.FindForm().Tag; & $x.Fill $x })
    & $u.Fill $u
    if ($Test) { try { & $Test $u } finally { $dlg.Dispose() }; return }
    if ($Owner) { [void]$dlg.ShowDialog($Owner) } else { [void]$dlg.ShowDialog() }
    $dlg.Dispose()
}
function Get-JamfAuditFlags($Row) {
    # What doesn't add up for one audited iPad or Mac.
    $t = $Row.Target; $d = $Row.Device
    $mac = ("$($d.Kind)" -eq 'computer')
    $f = New-Object System.Collections.ArrayList
    if (-not $t.Tagged) { [void]$f.Add('Not tagged here') }
    if (-not $d.Managed) { [void]$f.Add('Not managed in Jamf') }
    elseif (-not $mac -and -not $d.Supervised) { [void]$f.Add('Not supervised') }
    if ($mac -and $d.Ade -eq $false) { [void]$f.Add('Not enrolled through Automated Device Enrollment') }
    if ($mac -and $d.FileVault -eq $false) { [void]$f.Add('FileVault off') }
    if ($d.LostMode) { [void]$f.Add('Lost Mode on') }
    $cond = if ($t.Tagged) { Get-DeviceCondition $t.AssetId } else { $null }
    if ($cond -and $cond.Status -eq 'Decommissioned' -and $d.Managed) { [void]$f.Add('Decommissioned here, still managed in Jamf') }
    if ($t.Tagged -and $d.AssetId -and $d.AssetId -ne $t.AssetId) { [void]$f.Add("Jamf has asset tag $($d.AssetId)") }
    if ($t.Tagged -and -not $d.AssetId) { [void]$f.Add('No asset tag in Jamf') }
    $when = [DateTime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ("$($d.LastSync)" -and [DateTime]::TryParse("$($d.LastSync)", [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$when)) {
        $days = [int]([DateTime]::UtcNow - $when).TotalDays
        if ($days -ge $script:AuditStaleDays) { [void]$f.Add("No Jamf $(if ($d.LastContact) { 'check-in' } else { 'update' }) for $days days") }
    }
    return @($f)
}

function Add-JamfToAuditRow($Row) {
    <#
        An audit row from Get-RecycleRow, with Jamf's side added: a tagged
        iPad or Mac, or a serial neither the station nor Google knows. Without
        a Jamf sign-in a tagged iPad or Mac stays "station only".
    #>
    $t = $Row.Target
    $kind = if ($t.Tagged -and $Row.Type) { Get-JamfKind $Row.Type } else { '' }
    $unknown = [bool](-not $t.Tagged -and -not $Row.Device -and $t.Serial)
    if (-not ($kind -or $unknown)) { return }
    if (-not (Test-JamfReady)) { return }
    try {
        $jd = Find-JamfDevice -Serial ([string]$t.Serial) -Kind $kind
        if ($jd) { $Row.Device = $jd; $Row.StationOnly = $false; $Row.Problem = ''; return }
        if ($kind) { $Row.StationOnly = $false; $Row.NotInJamf = $true; $Row.Problem = '' }
    } catch {
        if ($kind) { $Row.Problem = "Jamf: $($_.Exception.Message)" }
    }
}

# ---------------------------------------------------------------- Update Jamf

function Get-JamfBuildings {
    # The building names Jamf has (needs Read Buildings), read every 10
    # minutes at most. $null when they can't be read.
    $b = $script:JamfBuildings
    if ($b -and $b.At -gt (Get-Date).AddMinutes(-10)) { return $b.Names }
    $s = Read-JamfSignIn
    try {
        $r = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)/JSSResource/buildings" -Token (Get-JamfToken -Write)
        $names = @(@($r.buildings) | ForEach-Object { "$(Get-JamfValue $_ @('name'))".Trim() } | Where-Object { $_ })
        $script:JamfBuildings = @{ At = Get-Date; Names = $names }
        return $names
    } catch { return $null }
}

function Get-TagBatchText([string]$AssetId) {
    # The Batch / PO box's text when the device was tagged ('' if none, or an import note).
    if (-not $AssetId -or -not (Test-Path -LiteralPath $script:AssignPath)) { return '' }
    $n = ''
    foreach ($r in @(Find-CsvRows $script:AssignPath $AssetId)) { if ("$($r.AssetID)" -eq $AssetId -and $r.Status -eq 'Assigned') { $n = "$($r.Notes)".Trim() } }
    if ($n -like 'imported*' -or $n -match '\[import') { return '' }
    return $n
}

function New-JamfPlanRow([string]$Field, [string]$Label, [string]$Now, [string]$New, [bool]$Send, [string]$Note = '') {
    return @{ Field = $Field; Label = $Label; Now = "$Now".Trim(); New = "$New".Trim(); Send = $Send; Note = $Note }
}

function Get-JamfUpdatePlan {
    <#
        What Update Jamf sends for one device, from the station's records only:
          Asset tag  the station's, when Jamf has none (a different one is
                     flagged by audits, not replaced).
          Username   the student ID when handed out; cleared otherwise.
          Building   the school (cart, hand-out or staging), only one Jamf has.
          Room       the cart slot label; a slot label left from a cart is
                     cleared when the device is no longer in one.
          PO number  the Batch / PO text from tagging, when Jamf has none.
        -Kind CheckIn sends the username and a missing asset tag, and - with
        CheckInMovesToSchool - the school's building too.
    #>
    param([string]$AssetId, $Device, [string]$Kind = 'HandOut', $Buildings = $null)
    $rows = New-Object System.Collections.ArrayList
    $holder = if ($script:IssuedByAsset.ContainsKey($AssetId)) { $script:IssuedByAsset[$AssetId] } else { $null }
    $dc = if (${function:Get-DeviceCart}) { Get-DeviceCart $AssetId } else { $null }

    $aSend = [bool]($AssetId -and -not $Device.AssetId)
    $aNote = if ($Device.AssetId -and $Device.AssetId -ne $AssetId) { "Jamf has a different asset tag ($($Device.AssetId)); left as it is." } elseif (-not $aSend) { 'Already the same in Jamf.' } else { '' }
    [void]$rows.Add((New-JamfPlanRow 'AssetTag' 'Asset tag' $Device.AssetId $AssetId $aSend $aNote))

    $user = if ($holder) { [string]$holder.StudentId } else { '' }
    [void]$rows.Add((New-JamfPlanRow 'Username' 'Username' '' $user $true $(if ($holder) { 'The student ID of who has it at the station.' } else { 'Not handed out at the station: cleared.' })))
    if ($Kind -eq 'CheckIn' -and -not $cfg.CheckInMovesToSchool) { return ,$rows }

    # The school: the cart's, else the last hand-out's or check-in's, else the staged one.
    $school = ''
    if ($dc) { $school = "$($dc.Cart.School)" }
    else {
        $p = if ($script:PlaceByAsset) { $script:PlaceByAsset[$AssetId] } else { $null }
        if ($p -and (("$($p.Action)" -eq 'Issued') -ne [bool]$holder)) { $p = $null }
        $st = Get-StagedSchool $AssetId
        if ($st -and -not $holder -and (Test-StagingCurrent $AssetId)) { $p = $null }
        $school = if ($p -and "$($p.School)".Trim()) { "$($p.School)" } elseif ($p -and "$($p.Location)".Trim()) { "$($p.Location)" } else { "$st" }
    }
    $school = $school.Trim()
    if ($school) {
        $names = $null; if ($null -ne $Buildings) { $names = @($Buildings) }
        $match = @(); if ($names) { $match = @($names | Where-Object { $_ -eq $school }) }
        if ($null -eq $names) { [void]$rows.Add((New-JamfPlanRow 'Building' 'Building' $Device.Building $school $false "Jamf's buildings could not be read (the update client needs Read Buildings): not sent.")) }
        elseif (-not $match.Count) { [void]$rows.Add((New-JamfPlanRow 'Building' 'Building' $Device.Building $school $false "Jamf has no building named $school (Settings > Buildings): not sent.")) }
        else { [void]$rows.Add((New-JamfPlanRow 'Building' 'Building' $Device.Building $match[0] ($Device.Building -ne $match[0]) '')) }
    }

    if ($dc) {
        $slot = Format-SlotLabel $dc.Cart $dc.Slot
        [void]$rows.Add((New-JamfPlanRow 'Room' 'Room' $Device.Room $slot ($Device.Room -ne $slot) "In $slot."))
    } elseif ($Device.Room -match ' #\d+$') {
        [void]$rows.Add((New-JamfPlanRow 'Room' 'Room' $Device.Room '' $true 'No longer in a cart: the slot label is cleared.'))
    }

    $po = Get-TagBatchText $AssetId
    if ($po -and -not $Device.PoNumber) { [void]$rows.Add((New-JamfPlanRow 'PoNumber' 'PO number' '' $po $true 'The Batch / PO text from tagging.')) }
    return ,$rows
}

function ConvertTo-JamfXml($Rows, [string]$Kind) {
    # The PUT body: only the fields being sent.
    $x = { param($s) [System.Security.SecurityElement]::Escape([string]$s) }
    $send = @($Rows | Where-Object { $_.Send })
    $gen = @(); $loc = @(); $pur = @()
    foreach ($r in $send) {
        switch ($r.Field) {
            'AssetTag' { $gen += "<asset_tag>$(& $x $r.New)</asset_tag>" }
            'Username' { $loc += "<username>$(& $x $r.New)</username>" }
            'Building' { $loc += "<building>$(& $x $r.New)</building>" }
            'Room'     { $loc += "<room>$(& $x $r.New)</room>" }
            'PoNumber' { $pur += "<po_number>$(& $x $r.New)</po_number>" }
        }
    }
    $root = if ($Kind -eq 'computer') { 'computer' } else { 'mobile_device' }
    $sb = "<?xml version=`"1.0`" encoding=`"UTF-8`"?><$root>"
    if ($gen.Count) { $sb += "<general>$($gen -join '')</general>" }
    if ($loc.Count) { $sb += "<location>$($loc -join '')</location>" }
    if ($pur.Count) { $sb += "<purchasing>$($pur -join '')</purchasing>" }
    return "$sb</$root>"
}

function Write-JamfChange {
    # One field sent (or refused), in jamf-changes.csv - the same columns as google-changes.csv.
    param([string]$AssetId, $Device, $Row, [string]$Result)
    if (-not (Test-Path -LiteralPath $script:JamfChangesPath)) {
        Set-Content -LiteralPath $script:JamfChangesPath -Value 'TimestampUtc,AssetID,Serial,DeviceID,Field,Before,After,Result,Operator' -Encoding UTF8
    }
    $f = @([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $AssetId, $Device.Serial, "$($Device.Kind)/$($Device.Id)", $Row.Field, $Row.Now, $Row.New, $Result, $script:OperatorName)
    Add-LogLines $script:JamfChangesPath @((($f | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ','))
}

function Invoke-StationJamfSync {
    <#
        Tells Jamf about one hand-out (-Kind HandOut), check-in (CheckIn) or
        cart move (Cart) of an iPad or Mac. Never throws: when Jamf can't be
        told, the device goes on the retry list. Returns @{ Ok; Text }; Text ''
        when there is no update client (Jamf is then not told at all).
    #>
    param([string]$AssetId, [string]$Kind, $Found = $null)
    $sn = if ($script:AssignedById.ContainsKey($AssetId)) { [string]$script:AssignedById[$AssetId] } else { '' }
    $was = (Get-GooglePending).ContainsKey($AssetId)
    if (-not (Test-JamfWriteReady)) {
        # Not told at all; one left on the retry list comes off it.
        if ($was) { try { Add-GooglePendingRow $AssetId $sn $Kind 'done' } catch { } }
        return @{ Ok = $true; Text = '' }
    }
    $jk = Get-JamfKind (Get-DeviceType $AssetId)
    try {
        if (-not $sn) { throw "$AssetId has no serial at the station." }
        $dev = if ($Found) { $Found } else { Find-JamfDevice -Serial $sn -Kind $jk -Write }
        if (-not $dev) { throw "Jamf has no $(if ($jk -eq 'computer') { 'computer' } else { 'mobile device' }) with serial $sn (not enrolled yet?)." }
        $rows = Get-JamfUpdatePlan -AssetId $AssetId -Device $dev -Kind $Kind -Buildings (Get-JamfBuildings)
        $send = @($rows | Where-Object { $_.Send })
        $s = Read-JamfSignIn
        $path = if ($dev.Kind -eq 'computer') { 'computers' } else { 'mobiledevices' }
        try {
            $null = Invoke-JamfRequest -Method 'Put' -Uri "$($s.Url)/JSSResource/$path/serialnumber/$([Uri]::EscapeDataString($sn))" -Body (ConvertTo-JamfXml $rows $dev.Kind) -Token (Get-JamfToken -Write) -Xml
        } catch {
            foreach ($r in $send) { try { Write-JamfChange -AssetId $AssetId -Device $dev -Row $r -Result "failed: $($_.Exception.Message)" } catch { } }
            throw
        }
        foreach ($r in $send) { try { Write-JamfChange -AssetId $AssetId -Device $dev -Row $r -Result 'sent' } catch { } }
        if ($was) { Add-GooglePendingRow $AssetId $sn $Kind 'done' }
        $what = @(foreach ($x in $send) { switch ($x.Field) { 'Username' { if ($x.New) { 'user' } else { 'user cleared' } } 'AssetTag' { 'asset tag' } 'Building' { 'building' } 'Room' { if ($x.New) { 'room' } else { 'room cleared' } } 'PoNumber' { 'PO number' } } }) -join ', '
        $skipped = @($rows | Where-Object { -not $_.Send -and $_.Field -eq 'Building' } | ForEach-Object { " $($_.Note)" }) -join ''
        return @{ Ok = $true; Text = "Jamf updated: $what.$skipped" }
    } catch {
        $m = "$($_.Exception.Message)"
        try { Add-GooglePendingRow $AssetId $sn $Kind 'pending' "Jamf: $m" } catch { $m += " (and the retry list could not be saved: $($_.Exception.Message))" }
        return @{ Ok = $false; Text = "JAMF NOT UPDATED: $m It is on the retry list (Manage > Reports)." }
    }
}

# ---------------------------------------------------------------- Setup > Jamf sign-in...

function Show-JamfDialog {
    # -Test (self-test) gets the built window, never shown, with its parts.
    param($Owner = $form, [scriptblock]$Test = $null)
    $dlg = New-SmallDialog 'Jamf sign-in' 580 468
    $null = Add-DialogControl $dlg 'Label' '' 'Jamf Pro API clients: in Jamf Pro, Settings > API Roles and Clients. The look-up client''s role needs Read Mobile Devices and Read Computers. The update client (optional) also needs Update Mobile Devices, Update Computers and Read Buildings. The station sends Jamf only the asset tag, the student ID as the username, building, room and PO number.' 14 12 552 66
    $null = Add-DialogControl $dlg 'Label' '' 'Jamf Pro address' 14 88 160 20
    $txtUrl = Add-DialogControl $dlg 'TextBox' 'txtJamfUrl' '' 180 86 386 24
    $null = Add-DialogControl $dlg 'Label' '' 'Look-ups (read only)' 14 122 300 20
    $null = Add-DialogControl $dlg 'Label' '' 'Client ID' 30 148 144 20
    $txtId = Add-DialogControl $dlg 'TextBox' 'txtJamfClientId' '' 180 146 386 24
    $null = Add-DialogControl $dlg 'Label' '' 'Client secret' 30 180 144 20
    $txtSecret = Add-DialogControl $dlg 'TextBox' 'txtJamfSecret' '' 180 178 386 24
    $txtSecret.UseSystemPasswordChar = $true
    $null = Add-DialogControl $dlg 'Label' '' 'Update Jamf (optional)' 14 214 300 20
    $null = Add-DialogControl $dlg 'Label' '' 'Client ID' 30 240 144 20
    $txtWId = Add-DialogControl $dlg 'TextBox' 'txtJamfWriteId' '' 180 238 386 24
    $null = Add-DialogControl $dlg 'Label' '' 'Client secret' 30 272 144 20
    $txtWSecret = Add-DialogControl $dlg 'TextBox' 'txtJamfWriteSecret' '' 180 270 386 24
    $txtWSecret.UseSystemPasswordChar = $true
    $lblState = Add-DialogControl $dlg 'Label' 'lblJamfState' '' 14 306 552 100
    $btnSave = Add-DialogControl $dlg 'Button' 'btnJamfSave' 'Test and save' 234 422 116 32
    $btnOut = Add-DialogControl $dlg 'Button' 'btnJamfSignOut' 'Sign out' 356 422 100 32
    $btnClose = Add-DialogControl $dlg 'Button' 'btnJamfClose' 'Close' 466 422 100 32
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $btnClose; $dlg.AcceptButton = $btnSave
    $script:JamfUi = @{ Dialog = $dlg; Url = $txtUrl; ClientId = $txtId; Secret = $txtSecret; WriteId = $txtWId; WriteSecret = $txtWSecret; State = $lblState; Save = $btnSave; SignOut = $btnOut; Close = $btnClose }
    $script:JamfUi.Show = {
        $ui = $script:JamfUi
        $s = Read-JamfSignIn
        if ($s) {
            $ui.Url.Text = $s.Url; $ui.ClientId.Text = $s.ClientId; $ui.WriteId.Text = $s.WriteClientId
            $w = if ($s.WriteClientId) { " Update Jamf uses client $($s.WriteClientId): ticking Update Google also tells Jamf about iPad and Mac hand-outs, check-ins and carts." } else { ' No update client: Jamf is only read.' }
            $ui.State.Text = "Signed in as API client $($s.ClientId) on $($s.Url).$w The secrets are saved, encrypted for $env:USERNAME on this PC. Leave a secret box empty to keep it."
            $ui.SignOut.Enabled = $true
        } else {
            $ui.State.Text = 'Not signed in. iPads and Macs are tracked at the station only until you are.'
            $ui.SignOut.Enabled = $false
        }
    }
    $script:JamfUi.DoSave = {
        $ui = $script:JamfUi
        $old = Read-JamfSignIn
        $id = "$($ui.ClientId.Text)".Trim(); $wid = "$($ui.WriteId.Text)".Trim()
        $secret = "$($ui.Secret.Text)"
        if (-not $secret -and $old -and $id -eq $old.ClientId) { $secret = $old.Secret }
        $wsecret = "$($ui.WriteSecret.Text)"
        if ($wid -and -not $wsecret -and $old -and $wid -eq $old.WriteClientId) { $wsecret = $old.WriteSecret }
        if ($wid -and -not $wsecret) { $ui.State.Text = 'NOT SAVED: type the update client''s secret too (or clear its client ID).'; return $false }
        $ui.State.Text = 'Signing in to Jamf...'; try { $ui.State.Refresh() } catch { }
        $r = Test-JamfSignIn $ui.Url.Text $id $secret
        if (-not $r.Ok) { $ui.State.Text = "NOT SAVED: look-up client: $($r.Text)"; return $false }
        $wt = ''
        if ($wid) {
            $w = Test-JamfSignIn $ui.Url.Text $wid $wsecret
            if (-not $w.Ok) { $ui.State.Text = "NOT SAVED: update client: $($w.Text)"; return $false }
            $wt = ' The update client signed in too.'
        }
        try { Save-JamfSignIn -Url $r.Url -ClientId $id -Secret $secret -WriteClientId $wid -WriteSecret $wsecret } catch { $ui.State.Text = "NOT SAVED: $($_.Exception.Message)"; return $false }
        $ui.Secret.Text = ''; $ui.WriteSecret.Text = ''
        & $ui.Show
        $ui.State.Text = "$($r.Text)$wt Saved. $($ui.State.Text)"
        return $true
    }
    $script:JamfUi.DoSignOut = {
        $ui = $script:JamfUi
        Remove-JamfSignIn; $ui.Secret.Text = ''; $ui.WriteSecret.Text = ''; & $ui.Show
        $ui.State.Text = "Signed out: the saved secrets are deleted. $($ui.State.Text)"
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
