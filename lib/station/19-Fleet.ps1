# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Managing Chromebooks in Google Admin in bulk: disable, re-enable,
# deprovision, wipe users, reboot, move to an OU, Update Google for a list, and the reports made
# from a copy of the Chromebook list. Not run on its own.
#
# Every change reads the device from Google first, so it acts on what Google
# has now - never on the copy. Each change is a row in google-changes.csv.

$script:GoogleStatusActions = [ordered]@{
    Disable     = @{ Api = 'CHANGE_CHROME_OS_DEVICE_STATUS_ACTION_DISABLE'; From = @('ACTIVE'); To = 'DISABLED'; Done = 'DISABLED' }
    Reenable    = @{ Api = 'CHANGE_CHROME_OS_DEVICE_STATUS_ACTION_REENABLE'; From = @('DISABLED'); To = 'ACTIVE'; Done = 'RE-ENABLED' }
    Deprovision = @{ Api = 'CHANGE_CHROME_OS_DEVICE_STATUS_ACTION_DEPROVISION'; From = @('ACTIVE', 'DISABLED', 'INACTIVE', 'DELINQUENT'); To = 'DEPROVISIONED'; Done = 'DEPROVISIONED' }
}
# Google asks why a device is deprovisioned.
$script:DeprovisionReasons = [ordered]@{
    'Retiring the device'                 = 'DEPROVISION_REASON_RETIRING_DEVICE'
    'Replaced by the same model'          = 'DEPROVISION_REASON_SAME_MODEL_REPLACEMENT'
    'Replaced by a different model'       = 'DEPROVISION_REASON_DIFFERENT_MODEL_REPLACEMENT'
    'Sent to a repair center'             = 'DEPROVISION_REASON_REPAIR_CENTER'
    'Upgrade transfer'                    = 'DEPROVISION_REASON_UPGRADE_TRANSFER'
    'No longer needed (not required)'     = 'DEPROVISION_REASON_NOT_REQUIRED'
}
$script:GoogleBatchSize = 50

# ---------------------------------------------------------------- the list

function Resolve-ManageTarget([string]$Value) {
    # One scanned line: @{ Input; AssetId; Serial; Tagged; Note }. A device the
    # station didn't tag can still be acted on in Google by its serial.
    $v = Get-CleanText $Value
    $d = Resolve-Device $v
    if ($d.State -eq 'tagged') { return @{ Input = $v; AssetId = $d.AssetId; Serial = $d.Serial; Tagged = $true; Note = '' } }
    if ($d.State -eq 'not-tagged') { return @{ Input = $v; AssetId = ''; Serial = ''; Tagged = $false; Note = "$v is an asset ID that is on no device yet." } }
    $sn = Get-CleanSerial $v
    return @{ Input = $v; AssetId = ''; Serial = $sn; Tagged = $false; Note = 'Not tagged at this station: by serial only.' }
}

function Get-ManageTargets([string[]]$Lines) {
    # The scanned list, one device per line, repeats left out.
    $seen = @{}
    $out = @(foreach ($l in @($Lines)) {
        $t = "$l".Trim()
        if (-not $t) { continue }
        $r = Resolve-ManageTarget $t
        $k = if ($r.Serial) { "s:$($r.Serial.ToUpperInvariant())" } else { "i:$t" }
        if ($seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        $r
    })
    # Not wrapped: callers write @(Get-ManageTargets ...).
    return $out
}

function Format-TargetName($Target) {
    if ($Target.AssetId) { return "$($Target.AssetId) ($($Target.Serial))" }
    if ($Target.Serial) { return "serial $($Target.Serial)" }
    return "$($Target.Input)"
}

function New-BatchResult($Target, [string]$Result, [string]$Text, $Device = $null) {
    # Result: done, failed, skipped.
    return @{ Target = $Target; Result = $Result; Text = $Text; Device = $Device }
}

function Format-BatchResults([string]$Title, $Results) {
    $r = @($Results)
    $done = @($r | Where-Object { $_.Result -eq 'done' }).Count
    $fail = @($r | Where-Object { $_.Result -eq 'failed' }).Count
    $skip = @($r | Where-Object { $_.Result -eq 'skipped' }).Count
    $l = New-Object System.Collections.ArrayList
    [void]$l.Add("$Title`: $done done, $fail failed, $skip skipped.")
    [void]$l.Add('')
    foreach ($x in $r) {
        $tag = switch ($x.Result) { 'done' { 'DONE    ' } 'failed' { 'FAILED  ' } default { 'SKIPPED ' } }
        [void]$l.Add("$tag$(Format-TargetName $x.Target): $($x.Text)")
    }
    return ($l -join "`r`n")
}

function Get-LiveGoogleDevice($Target) {
    # The device as Google has it now: @{ Device; Problem }. A value the
    # station didn't tag is tried as a serial, then as Google's asset ID; found
    # by its asset ID, the target takes the device's serial and asset ID, so
    # what comes next (a status change, a look-up again) finds it by serial.
    # A tagged iPad, Windows device or other hardware is not in Google.
    if ($Target.Tagged -and $Target.AssetId -and ${function:Test-DeviceUsesGoogle} -and -not (Test-DeviceUsesGoogle $Target.AssetId)) {
        return @{ Device = $null; Problem = (Get-NotInGoogleText $Target.AssetId); StationOnly = $true }
    }
    # A look-up that fails (Google not reached) doesn't stop the next one;
    # with nothing found, the first failure is what is reported.
    $hits = @(); $err = $null
    if ($Target.Serial) { try { $found = Find-GoogleDevice $Target.Serial; $hits = @($found) } catch { $err = $_.Exception } }
    $typed = Get-CleanText $Target.Input
    if (-not $hits.Count -and -not $Target.Tagged -and $typed -and ${function:Find-GoogleDeviceByAsset}) {
        $byAsset = @()
        try { $byAsset = Find-GoogleDeviceByAsset $typed } catch { if (-not $err) { $err = $_.Exception } }
        $byAsset = @($byAsset)
        if ($byAsset.Count -gt 1) { return @{ Device = $null; Problem = "$($byAsset.Count) devices in Google have asset ID $typed`: change it in the Admin console." } }
        if ($byAsset.Count -eq 1) {
            $Target.Serial = [string]$byAsset[0].Serial
            $Target.AssetId = [string]$byAsset[0].AssetId
            $Target.Note = "Not tagged at this station: found in Google by its asset ID $typed."
            $hits = $byAsset
        }
    }
    if (-not $hits.Count -and $err) { throw $err }
    if (-not $hits.Count) {
        if (-not $Target.Serial -and $Target.Note) { return @{ Device = $null; Problem = $Target.Note } }
        if (-not $Target.Serial -and -not $typed) { return @{ Device = $null; Problem = 'No serial.' } }
        $why = if ($Target.Tagged) { 'Not in Google Admin.' } else { 'Not in Google Admin (as a serial or an asset ID).' }
        return @{ Device = $null; Problem = $why }
    }
    if ($hits.Count -gt 1) { return @{ Device = $null; Problem = "$($hits.Count) devices in Google have this serial: change it in the Admin console." } }
    return @{ Device = $hits[0]; Problem = '' }
}

function Split-IntoChunks($Items, [int]$Size) {
    $a = @($Items)
    $out = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $a.Count; $i += $Size) { [void]$out.Add(@($a[$i..([Math]::Min($i + $Size, $a.Count) - 1)])) }
    return ,$out
}

function Assert-GoogleCanWrite {
    if (-not (Test-GoogleCanWrite)) { throw 'This Google sign-in only allows look-ups. Setup > Google sign-in..., Sign in again, and allow changes to Chrome devices.' }
}

# ---------------------------------------------------------------- status

function Invoke-GoogleStatusChange {
    <#
        Disable, Reenable or Deprovision each device, through Google's
        batchChangeStatus (50 at a time). Deprovision needs one of
        $script:DeprovisionReasons. Devices already in that state, or not in
        Google, are skipped. Returns @{ Results; Text }.
    #>
    param($Targets, [string]$Action, [string]$Reason = '', [scriptblock]$Progress = $null)
    $a = $script:GoogleStatusActions[$Action]
    if (-not $a) { throw "Unknown action '$Action'." }
    $reasonApi = ''
    if ($Action -eq 'Deprovision') {
        $reasonApi = if ($script:DeprovisionReasons.Contains($Reason)) { $script:DeprovisionReasons[$Reason] } elseif (@($script:DeprovisionReasons.Values) -contains $Reason) { $Reason } else { '' }
        if (-not $reasonApi) { throw 'Pick why the devices are being deprovisioned.' }
    }
    Assert-GoogleCanWrite
    $results = New-Object System.Collections.ArrayList
    $go = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($t in @($Targets)) {
        $n++
        if ($Progress) { & $Progress "Reading $n of $(@($Targets).Count) from Google..." }
        try { $g = Get-LiveGoogleDevice $t } catch { [void]$results.Add((New-BatchResult $t 'failed' $_.Exception.Message)); continue }
        if (-not $g.Device) { [void]$results.Add((New-BatchResult $t 'skipped' $g.Problem)); continue }
        $st = "$($g.Device.Status)"
        if ($st -eq $a.To) { [void]$results.Add((New-BatchResult $t 'skipped' "Already $st in Google." $g.Device)); continue }
        if ($a.From -notcontains $st) { [void]$results.Add((New-BatchResult $t 'skipped' "Google has it as $st; $($Action.ToLowerInvariant()) works on $($a.From -join ' or ') devices." $g.Device)); continue }
        [void]$go.Add(@{ Target = $t; Device = $g.Device })
    }
    $uri = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos:batchChangeStatus"
    foreach ($chunk in (Split-IntoChunks $go $script:GoogleBatchSize)) {
        if ($Progress) { & $Progress "Sending $(@($chunk).Count) to Google..." }
        $body = [ordered]@{ deviceIds = @($chunk | ForEach-Object { [string]$_.Device.DeviceId }); changeChromeOsDeviceStatusAction = $a.Api }
        if ($reasonApi) { $body['deprovisionReason'] = $reasonApi }
        $byId = @{}
        $whole = ''
        try {
            $token = Get-GoogleAccessToken
            $resp = Invoke-GoogleRequest -Method Post -Uri $uri -Body $body -Json -Token $token
            foreach ($x in @($resp.changeChromeOsDeviceStatusResults)) { if ($x) { $byId["$($x.deviceId)"] = $x } }
        } catch { $whole = "$($_.Exception.Message)$(Get-GoogleWriteHint $_.Exception)" }
        foreach ($c in @($chunk)) {
            $row = @{ Field = 'Status'; Now = "$($c.Device.Status)"; New = $a.To }
            $x = $byId["$($c.Device.DeviceId)"]
            if ($whole) { $res = 'failed'; $txt = $whole }
            elseif (-not $x) { $res = 'failed'; $txt = 'Google did not say whether it worked. Look it up to check.' }
            elseif ($x.error -and ($x.error.code -or $x.error.message)) { $res = 'failed'; $txt = "Google said: $($x.error.message)" }
            else { $res = 'done'; $txt = "$($a.Done) (was $($c.Device.Status))." }
            $logRes = if ($res -eq 'done') { 'sent' } else { "failed: $txt" }
            if ($reasonApi -and $res -eq 'done') { $logRes = "sent ($reasonApi)" }
            try { Write-GoogleChange -AssetId $c.Target.AssetId -Device $c.Device -Row $row -Result $logRes } catch { }
            [void]$results.Add((New-BatchResult $c.Target $res $txt $c.Device))
        }
    }
    # In the order scanned.
    $order = @{}; $i = 0; foreach ($t in @($Targets)) { $order[[string]$t.Input] = $i++ }
    $sorted = @($results | Sort-Object { $order[[string]$_.Target.Input] })
    return @{ Results = $sorted; Text = (Format-BatchResults "$Action in Google" $sorted) }
}

# ---------------------------------------------------------------- commands: wipe users, reboot

# Commands Google queues for a Chromebook (issueCommand). The Chromebook runs
# one the next time it is online and checks in; only active ones take them.
$script:GoogleDeviceCommands = [ordered]@{
    WipeUsers = @{ Api = 'WIPE_USERS'; Title = 'Wipe users'; Done = 'Wipe users queued' }
    Reboot    = @{ Api = 'REBOOT'; Title = 'Reboot'; Done = 'Reboot queued' }
}
# What Google says of a command it queued.
$script:GoogleCommandStates = @{
    PENDING            = 'waiting for the Chromebook to come online'
    SENT_TO_CLIENT     = 'sent to the Chromebook'
    ACKED_BY_CLIENT    = 'the Chromebook has it'
    EXECUTED_BY_CLIENT = 'done'
    EXPIRED            = 'expired: the Chromebook did not come online in time'
    CANCELLED          = 'cancelled'
}

function Invoke-GoogleDeviceCommand {
    <#
        Sends Wipe users or Reboot ($script:GoogleDeviceCommands) to each
        device, one at a time. Devices not in Google, or not active, are
        skipped. Each is a row in google-changes.csv (Field Command, After the
        command, Result 'sent (command <id>)'). Returns @{ Results; Text }.
    #>
    param($Targets, [string]$Command, [scriptblock]$Progress = $null)
    $c = $script:GoogleDeviceCommands[$Command]
    if (-not $c) { throw "Unknown command '$Command'." }
    Assert-GoogleCanWrite
    $results = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($t in @($Targets)) {
        $n++
        if ($Progress) { & $Progress "Sending $n of $(@($Targets).Count) to Google..." }
        try { $g = Get-LiveGoogleDevice $t } catch { [void]$results.Add((New-BatchResult $t 'failed' $_.Exception.Message)); continue }
        if (-not $g.Device) { [void]$results.Add((New-BatchResult $t 'skipped' $g.Problem)); continue }
        $d = $g.Device
        if ("$($d.Status)" -ne 'ACTIVE') { [void]$results.Add((New-BatchResult $t 'skipped' "Google has it as $($d.Status); only active Chromebooks take commands." $d)); continue }
        $row = @{ Field = 'Command'; Now = ''; New = $c.Api }
        try {
            $token = Get-GoogleAccessToken
            $uri = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos/$([Uri]::EscapeDataString([string]$d.DeviceId)):issueCommand"
            $r = Invoke-GoogleRequest -Method Post -Uri $uri -Body @{ commandType = $c.Api } -Json -Token $token
            try { Write-GoogleChange -AssetId $t.AssetId -Device $d -Row $row -Result "sent (command $($r.commandId))" } catch { }
            [void]$results.Add((New-BatchResult $t 'done' "$($c.Done): it runs the next time the Chromebook is online." $d))
        } catch {
            $m = "$($_.Exception.Message)$(Get-GoogleWriteHint $_.Exception)"
            try { Write-GoogleChange -AssetId $t.AssetId -Device $d -Row $row -Result "failed: $m" } catch { }
            [void]$results.Add((New-BatchResult $t 'failed' $m $d))
        }
    }
    return @{ Results = @($results); Text = (Format-BatchResults "$($c.Title) in Google" $results) }
}

function Get-GoogleLastCommand($Device) {
    # The last command this station sent to the Chromebook (from
    # google-changes.csv) and what Google says of it now, as one line; '' when
    # there is none or Google can't be asked. Never throws.
    try {
        if (-not "$($Device.DeviceId)" -or -not (Test-Path -LiteralPath $script:GoogleChangesPath)) { return '' }
        $last = @(Import-CsvFile $script:GoogleChangesPath | Where-Object { $_.Field -eq 'Command' -and $_.DeviceID -eq "$($Device.DeviceId)" -and $_.Result -like 'sent (command *)' }) | Select-Object -Last 1
        if (-not $last) { return '' }
        $id = ([regex]::Match("$($last.Result)", '\(command (\d+)\)')).Groups[1].Value
        if (-not $id) { return '' }
        $name = "$($last.After)"
        foreach ($v in @($script:GoogleDeviceCommands.Values)) { if ($v.Api -eq $last.After) { $name = $v.Title } }
        $when = "$($last.TimestampUtc)"
        try { $when = ([DateTime]::Parse($when, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)).ToLocalTime().ToString('yyyy-MM-dd h:mm tt') } catch { }
        $token = Get-GoogleAccessToken
        $r = Invoke-GoogleRequest -Method Get -Uri "$script:GoogleApiRoot/customer/my_customer/devices/chromeos/$([Uri]::EscapeDataString([string]$Device.DeviceId))/commands/$id" -Token $token
        $state = "$($r.state)"
        $txt = if ($script:GoogleCommandStates.ContainsKey($state)) { $script:GoogleCommandStates[$state] } else { $state.ToLowerInvariant() }
        $res = "$($r.commandResult.result)"
        if ($res) {
            $txt += " ($($res.ToLowerInvariant())"
            if ("$($r.commandResult.errorMessage)") { $txt += ": $($r.commandResult.errorMessage)" }
            $txt += ')'
        }
        return "Last command from this station: $name, sent $when - $txt."
    } catch { return '' }
}

# ---------------------------------------------------------------- move

function Invoke-GoogleBulkMove {
    # Moves each device to one OU, 50 at a time. Returns @{ Results; Text }.
    param($Targets, [string]$Ou, [scriptblock]$Progress = $null)
    $o = "$Ou".Trim()
    if ($o -notmatch '^/') { throw "An OU starts with /, for example /Users and Groups/Students/Fisher Elementary. '$o' doesn't." }
    Assert-GoogleCanWrite
    $results = New-Object System.Collections.ArrayList
    $go = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($t in @($Targets)) {
        $n++
        if ($Progress) { & $Progress "Reading $n of $(@($Targets).Count) from Google..." }
        try { $g = Get-LiveGoogleDevice $t } catch { [void]$results.Add((New-BatchResult $t 'failed' $_.Exception.Message)); continue }
        if (-not $g.Device) { [void]$results.Add((New-BatchResult $t 'skipped' $g.Problem)); continue }
        if ("$($g.Device.OU)".TrimEnd('/') -eq $o.TrimEnd('/')) { [void]$results.Add((New-BatchResult $t 'skipped' 'Already in that OU.' $g.Device)); continue }
        [void]$go.Add(@{ Target = $t; Device = $g.Device })
    }
    $uri = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos/moveDevicesToOu?orgUnitPath=$([Uri]::EscapeDataString($o))"
    foreach ($chunk in (Split-IntoChunks $go $script:GoogleBatchSize)) {
        if ($Progress) { & $Progress "Moving $(@($chunk).Count)..." }
        $err = ''
        try {
            $token = Get-GoogleAccessToken
            $null = Invoke-GoogleRequest -Method Post -Uri $uri -Body @{ deviceIds = @($chunk | ForEach-Object { [string]$_.Device.DeviceId }) } -Json -Token $token
        } catch { $err = "$($_.Exception.Message)$(Get-GoogleWriteHint $_.Exception)" }
        foreach ($c in @($chunk)) {
            $row = @{ Field = 'OU'; Now = "$($c.Device.OU)"; New = $o }
            try { Write-GoogleChange -AssetId $c.Target.AssetId -Device $c.Device -Row $row -Result $(if ($err) { "failed: $err" } else { 'sent' }) } catch { }
            if ($err) { [void]$results.Add((New-BatchResult $c.Target 'failed' $err $c.Device)) }
            else { [void]$results.Add((New-BatchResult $c.Target 'done' "Moved from $($c.Device.OU)." $c.Device)) }
        }
    }
    $order = @{}; $i = 0; foreach ($t in @($Targets)) { $order[[string]$t.Input] = $i++ }
    $sorted = @($results | Sort-Object { $order[[string]$_.Target.Input] })
    return @{ Results = $sorted; Text = (Format-BatchResults "Move to $o" $sorted) }
}

# ---------------------------------------------------------------- Update Google for a list

function Invoke-GoogleBulkUpdate {
    <#
        Update Google for each device, sending what the station is sure of:
        the rows Update Google would tick on its own (never a row it offers unticked).
        Only devices tagged at this station. Returns @{ Results; Text }.
    #>
    param($Targets, [scriptblock]$Progress = $null)
    Assert-GoogleCanWrite
    $results = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($t in @($Targets)) {
        $n++
        if ($Progress) { & $Progress "Updating $n of $(@($Targets).Count)..." }
        if (-not $t.Tagged) { [void]$results.Add((New-BatchResult $t 'skipped' 'Not tagged at this station: nothing to send.')); continue }
        try {
            $g = Get-LiveGoogleDevice $t
            if (-not $g.Device) { [void]$results.Add((New-BatchResult $t 'skipped' $g.Problem)); continue }
            $rows = Get-GoogleUpdatePlan -AssetId $t.AssetId -Device $g.Device
            $send = @($rows | Where-Object { $_.Send })
            if (-not $send.Count) {
                $why = if (@($rows | Where-Object { $_.Change }).Count) { 'Only rows the station is not sure of differ: use Update Google... on this device to send them.' } else { 'Already matches the station.' }
                [void]$results.Add((New-BatchResult $t 'skipped' $why $g.Device)); continue
            }
            $u = Invoke-GoogleUpdate -AssetId $t.AssetId -Device $g.Device -Rows $rows
            $what = ($send | ForEach-Object { $_.Label }) -join ', '
            if ($u.Ok) { [void]$results.Add((New-BatchResult $t 'done' "Sent $what." $u.Device)) }
            else { [void]$results.Add((New-BatchResult $t 'failed' (("$($u.Text)" -split "`r?`n" | Where-Object { $_ -match '^(NOT|CHECK)' }) -join ' ') $g.Device)) }
        } catch { [void]$results.Add((New-BatchResult $t 'failed' $_.Exception.Message)) }
    }
    return @{ Results = @($results); Text = (Format-BatchResults 'Update Google' $results) }
}

# ---------------------------------------------------------------- carts, for a list

function Invoke-CartBatch {
    # Puts each device in a cart (next empty slot, in the order scanned), or
    # takes each out of its cart (-Out). Putting in also tells Google (the
    # cart's location, slot label and OU) when Update Google is ticked.
    # Returns @{ Results; Text }.
    param($Targets, [string]$CartId = '', [switch]$Out)
    $results = New-Object System.Collections.ArrayList
    foreach ($t in @($Targets)) {
        if (-not $t.Tagged) { [void]$results.Add((New-BatchResult $t 'skipped' 'Not tagged at this station.')); continue }
        try {
            if ($Out) {
                if (-not (Get-DeviceCart $t.AssetId)) { [void]$results.Add((New-BatchResult $t 'skipped' 'Not in a cart.')); continue }
                [void]$results.Add((New-BatchResult $t 'done' (Remove-DeviceFromCart $t.AssetId)))
            } else {
                $r = Add-DeviceToCart -Device $t.AssetId -CartId $CartId
                $g = if (${function:Invoke-CartGoogleSync}) { Invoke-CartGoogleSync $r.AssetId } else { '' }
                [void]$results.Add((New-BatchResult $t 'done' ("$($r.Text) $g".Trim())))
            }
        } catch { [void]$results.Add((New-BatchResult $t 'failed' $_.Exception.Message)) }
    }
    $title = if ($Out) { 'Take out of carts' } else { "Put in cart $CartId" }
    return @{ Results = @($results); Text = (Format-BatchResults $title $results) }
}

# ---------------------------------------------------------------- the copy of the Chromebook list
#
# data\google-devices.csv: the Chromebooks in this station's schools' OUs (and
# its carts' OUs), with only the fields the reports need. No recent users (but
# the last), IP addresses, notes or usage. The recent users go to the sign-in
# history instead (32-SignIns.ps1), also kept on this PC only. It is a copy for reports only: every change reads
# Google again first. Not backed up - Refresh makes it again.

# LastUser: the most recent account signed in (Google's recentUsers), for the
# list in Hand out and Check in. Local only: the copy is not backed up.
$script:GoogleCacheColumns = @('DeviceId', 'Serial', 'AssetId', 'Location', 'User', 'OU', 'Status', 'Model', 'OsVersion', 'AutoUpdateThrough', 'LastSync', 'Enrolled', 'LastUser', 'BootMode', 'UpdateState')

function Get-FleetOus {
    # The OUs to read: each school's top-level OU and each cart's OU, without
    # any that sit inside another on the list.
    $all = New-Object System.Collections.ArrayList
    foreach ($s in @($script:Schools.Values)) { if ("$($s.Top)".Trim()) { [void]$all.Add("$($s.Top)".Trim().TrimEnd('/')) } }
    if ($script:Carts) { foreach ($c in @($script:Carts.Values)) { if ("$($c.Ou)".Trim()) { [void]$all.Add("$($c.Ou)".Trim().TrimEnd('/')) } } }
    $u = @($all | Sort-Object { $_.Length } -Unique)
    $keep = New-Object System.Collections.ArrayList
    foreach ($o in $u) {
        if (-not $o) { continue }
        if (@($keep | Where-Object { Test-OuUnder $o $_ }).Count) { continue }
        [void]$keep.Add($o)
    }
    return @($keep)
}

function New-FleetRefresh {
    # A read of the Chromebook list, done a page at a time with
    # Step-FleetRefresh (the daily refresh does one page per idle moment) and
    # saved with Save-FleetRefresh. Signs in to Google; throws if it can't.
    $ous = @(Get-FleetOus)
    if (-not $ous.Count) { throw 'schools.csv has no top-level OUs (and no cart has an OU), so the station does not know which Chromebooks are yours. Add the schools first.' }
    return @{ Ous = $ous; OuIndex = 0; Page = ''; Token = (Get-GoogleAccessToken); Seen = @{}
              Rows = (New-Object System.Collections.ArrayList); Users = (New-Object System.Collections.ArrayList); Done = $false; Started = Get-Date }
}

function Step-FleetRefresh($Job) {
    # Reads the next page. Returns $true once every OU has been read.
    if ($Job.Done) { return $true }
    $fields = 'chromeosdevices(deviceId,serialNumber,status,model,orgUnitPath,annotatedAssetId,annotatedLocation,annotatedUser,lastSync,lastEnrollmentTime,osVersion,autoUpdateThrough,recentUsers(type,email),bootMode,osUpdateStatus(state)),nextPageToken'
    $o = [string]$Job.Ous[$Job.OuIndex]
    $uri = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos?projection=FULL&maxResults=300&includeChildOrgunits=true" +
           "&orgUnitPath=$([Uri]::EscapeDataString($o.TrimStart('/')))&fields=$([Uri]::EscapeDataString($fields))"
    if ($Job.Page) { $uri += "&pageToken=$([Uri]::EscapeDataString($Job.Page))" }
    $r = Invoke-GoogleRequest -Method Get -Uri $uri -Token $Job.Token
    foreach ($d in @($r.chromeosdevices)) {
        if (-not $d -or $Job.Seen.ContainsKey("$($d.deviceId)")) { continue }
        $Job.Seen["$($d.deviceId)"] = $true
        $g = ConvertTo-GoogleDevice $d
        [void]$Job.Rows.Add($g)
        # Every signed-in account Google lists, newest first, for the sign-in
        # history (32-SignIns.ps1). Kept on this PC only.
        $mails = @(ConvertTo-RecentUserList $d.recentUsers | Where-Object { $_.Email } | ForEach-Object { $_.Email.ToLowerInvariant() })
        if ($g.Serial -and $mails.Count) { [void]$Job.Users.Add(@{ Serial = $g.Serial; LastSync = $g.LastSync; Status = $g.Status; Users = $mails }) }
    }
    $Job.Page = "$($r.nextPageToken)"
    if (-not $Job.Page) { $Job.OuIndex++ }
    $Job.Done = $Job.OuIndex -ge $Job.Ous.Count
    return $Job.Done
}

function Save-FleetRefresh($Job) {
    # Writes the copy (and the day's sign-ins). Returns @{ Count; Ous; Path }.
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($script:GoogleCacheColumns -join ',')
    foreach ($d in $Job.Rows) { [void]$lines.Add((($script:GoogleCacheColumns | ForEach-Object { ConvertTo-CsvField ([string]$d[$_]) }) -join ',')) }
    Write-TextFileAtomic -Path $script:GoogleDevicesPath -Lines $lines
    if (${function:Update-SignInHistory}) {
        try { $null = Update-SignInHistory -Devices @($Job.Users) } catch { if (${function:Write-ErrorLog}) { $null = Write-ErrorLog $_ 'Sign-in history not saved' } }
    }
    return @{ Count = $Job.Rows.Count; Ous = $Job.Ous; Path = $script:GoogleDevicesPath }
}

function Update-GoogleDeviceCache {
    # Reads every Chromebook in the station's OUs from Google and saves the copy.
    # Returns @{ Count; Ous; Path }.
    param([scriptblock]$Progress = $null)
    $job = New-FleetRefresh
    while (-not (Step-FleetRefresh $job)) { if ($Progress) { & $Progress "Read $($job.Rows.Count) Chromebooks..." } }
    if ($Progress) { & $Progress "Read $($job.Rows.Count) Chromebooks..." }
    return (Save-FleetRefresh $job)
}

function Read-GoogleDeviceCache {
    # The saved copy: @{ Devices; At (local time) }, or $null when there is none.
    if (-not $script:GoogleDevicesPath -or -not (Test-Path -LiteralPath $script:GoogleDevicesPath)) { return $null }
    # Compiled (02b-Native.ps1): Import-Csv took over a second for 7,000 rows.
    if ($script:NativeReady) {
        $rows = [AssetTagger.Native.Csv]::ReadTable($script:GoogleDevicesPath, [string[]]$script:GoogleCacheColumns)
        return @{ Devices = $rows; At = (Get-Item -LiteralPath $script:GoogleDevicesPath).LastWriteTime }
    }
    # Written out, not a loop over the columns: thousands of rows. Keep in step
    # with $script:GoogleCacheColumns.
    $list = foreach ($r in @(Import-CsvFile $script:GoogleDevicesPath)) {
        @{ DeviceId = "$($r.DeviceId)"; Serial = "$($r.Serial)"; AssetId = "$($r.AssetId)"; Location = "$($r.Location)"; User = "$($r.User)"
           OU = "$($r.OU)"; Status = "$($r.Status)"; Model = "$($r.Model)"; OsVersion = "$($r.OsVersion)"; AutoUpdateThrough = "$($r.AutoUpdateThrough)"
           LastSync = "$($r.LastSync)"; Enrolled = "$($r.Enrolled)"; LastUser = "$($r.LastUser)"
           BootMode = "$($r.BootMode)"; UpdateState = "$($r.UpdateState)" }
    }
    return @{ Devices = @($list); At = (Get-Item -LiteralPath $script:GoogleDevicesPath).LastWriteTime }
}

function Invoke-GoogleRefreshNow {
    # The menu bar's Refresh from Google: the same read as Manage > Reports'
    # button, then the loaner OUs are checked for new loaners.
    if (${function:Test-OfficeMode} -and (Test-OfficeMode)) { return }
    if (-not (Read-GoogleSignIn)) { Set-Status 'NOT REFRESHED' 'Sign in to Google first (Setup > Google sign-in...).' 'error'; return }
    if ($miRefreshGoogle) { $miRefreshGoogle.Enabled = $false }
    try {
        $r = Update-GoogleDeviceCache -Progress { param($m) Set-Status 'REFRESHING FROM GOOGLE' $m 'info'; if (-not $script:UiTest) { [System.Windows.Forms.Application]::DoEvents() } }
        $new = if (${function:Sync-LoanerOuPool}) { @(Sync-LoanerOuPool) } else { @() }
        $loan = if ($new.Count) { " $($new.Count) new loaner(s) from the loaner OU: $($new -join ', ')." } else { '' }
        Set-Status 'REFRESHED FROM GOOGLE' "Read $($r.Count) Chromebooks from $(@($r.Ous).Count) OU(s).$loan" 'ok'
        if ($script:ManUi -and $script:ManUi.Refresh) { try { & $script:ManUi.Refresh } catch { } }
        return $r
    } catch { Set-Status 'NOT REFRESHED' "$($_.Exception.Message)" 'error' }
    finally { if ($miRefreshGoogle) { $miRefreshGoogle.Enabled = $true } }
}

function Format-CacheAge($Cache) {
    if (-not $Cache) { return 'No copy of the Chromebook list yet: press Refresh from Google.' }
    $age = (Get-Date) - $Cache.At
    $ago = if ($age.TotalMinutes -lt 2) { 'just now' } elseif ($age.TotalHours -lt 2) { "$([int]$age.TotalMinutes) minutes ago" } elseif ($age.TotalDays -lt 2) { "$([int]$age.TotalHours) hours ago" } else { "$([int]$age.TotalDays) days ago" }
    $t = "$(@($Cache.Devices).Count) Chromebooks, read from Google $ago ($($Cache.At.ToString('yyyy-MM-dd HH:mm')))."
    if ($age.TotalDays -ge 7) { $t += ' That is old: press Refresh from Google.' }
    return $t
}

# ---------------------------------------------------------------- reports

$script:FleetReports = [ordered]@{
    Reconcile    = 'Needs reconciling: no asset ID in Google, Google and the station disagree, or Google not updated'
    NotSynced    = "Haven't synced in N days (lost, broken or in a drawer)"
    EndOfUpdates = 'No more ChromeOS updates within N months'
    NeedsUpdate  = "Google doesn't match the station (Update Google would change it)"
    NotTagged    = 'In Google, not tagged at this station'
    NotInGoogle  = 'Tagged at this station, not in Google'
    NeedsAttention = 'Needs attention: developer mode, update waiting for a reboot, no more updates, not synced in N days'
    Status       = 'Disabled or deprovisioned, or decommissioned here but active in Google'
    Carts        = 'Every device in a cart, by cart and slot'
    OtherDevices = 'Using other devices: students signing in to devices that aren''t theirs'
    NoDevice     = 'Students without a device'
    Leavers      = 'Devices with students no longer on the student list'
    NotUsed      = 'Handed out, not used in N days (Google or Jamf has not heard from it)'
    InUseNotOut  = 'In use, not handed out: used in the last N days, no student at the station'
    RepeatRepairs = 'Repeat repairs: devices and students with N or more repairs this school year'
    AuditSchedule = 'Audit schedule: carts and schools due for an audit'
    SuspectedMissing = 'Suspected missing: no touch, audit or sign of life in N days'
}

function ConvertTo-SerialKey([string]$s) { return "$s".Trim().ToUpperInvariant() }

# Older Chromebooks have their asset ID in Google with a prefix the techs
# typed, not always the same (ms-26293, BE-26293, MS26293...), while the tag
# on the device may have only the number, or another prefix. Looked up by
# asset ID and not found as typed, the last 5 digits are matched instead.
$script:AssetIdDigits = 5

function Get-CleanText([string]$Value) {
    # A scanned or typed value, or one from Google, without spaces at either
    # end - including the no-break and zero-width ones a copy and paste (or a
    # field typed in the Admin console) can leave, which Trim() alone misses.
    return ("$Value" -replace '[\u200B-\u200D\u2060\uFEFF]', '').Trim()
}

function Get-AssetIdDigits([string]$Value) {
    # The 5 digits of something shaped like an asset ID - a short prefix with
    # no digits in it (up to 6 characters), then exactly 5 digits - or ''.
    # Never a serial with letters after its first digit, and never a student
    # ID or other longer number.
    $n = if ($script:AssetIdDigits) { $script:AssetIdDigits } else { 5 }
    $m = [regex]::Match((Get-CleanText $Value), "^[^\d]{0,6}(\d{$n})$")
    if ($m.Success) { return $m.Groups[1].Value }
    return ''
}

function Get-FleetReport {
    <#
        Rows for one report, from the saved copy and the station's records:
        each @{ AssetId; Serial; Status; Model; OU; Location; User; LastSync;
        UpdatesTo; Issue }. -Number is the days (NotSynced) or months
        (EndOfUpdates). Changes nothing and calls nothing.
    #>
    param([string]$Kind, $Cache, [int]$Number = 0, $Options = $null)
    if (-not $script:FleetReports.Contains($Kind)) { throw "Unknown report '$Kind'." }
    $devs = if ($Cache) { @($Cache.Devices) } else { @() }
    if ($Kind -eq 'Reconcile') { return @(Get-ReconcileRows -Cache $Cache) }
    # From the sign-in history (32-SignIns.ps1); the copy only fills in the columns.
    if ($Kind -eq 'OtherDevices') { return @(Get-OtherDevicesRows -Cache $Cache -Options $Options) }
    # From the station's own records (34-NoDevice.ps1); the copies only fill in columns.
    if ($Kind -eq 'NoDevice') { return @(Get-NoDeviceRows -Marked:([bool]($Options -and $Options.Marked))) }
    if ($Kind -eq 'Leavers') { return @(Get-LeaverRows -Cache $Cache) }
    if ($Kind -eq 'AuditSchedule') { return @(Get-AuditScheduleRows -Days $Number) }
    if ($Kind -eq 'SuspectedMissing') { return @(Get-SuspectedMissingRows -Cache $Cache -Days $Number) }
    if ($Kind -eq 'RepeatRepairs') { return @(Get-RepeatRepairRows -Cache $Cache -Count $Number) }
    if ($Kind -eq 'InUseNotOut') { return @(Get-InUseNotOutRows -Cache $Cache -Days $(if ($Number -gt 0) { $Number } else { 7 })) }
    if ($Kind -eq 'NotUsed') { return @(Get-NotUsedRows -Cache $Cache -Days $(if ($Number -gt 0) { $Number } else { [int]$cfg.NotUsedDays })) }
    if ($Kind -ne 'Carts' -and -not $Cache) { throw 'No copy of the Chromebook list yet: press Refresh from Google.' }
    $stationBySerial = @{}
    foreach ($a in @($script:AssignedById.Keys)) { $stationBySerial[(ConvertTo-SerialKey $script:AssignedById[$a])] = [string]$a }
    $googleBySerial = @{}
    foreach ($d in $devs) { $googleBySerial[(ConvertTo-SerialKey $d.Serial)] = $d }
    $row = {
        param($d, [string]$asset, [string]$issue)
        @{ AssetId = $asset; Serial = [string]$d.Serial; Status = [string]$d.Status; Model = [string]$d.Model; OU = [string]$d.OU
           Location = [string]$d.Location; User = [string]$d.User; LastSync = [string]$d.LastSync; UpdatesTo = [string]$d.AutoUpdateThrough; Issue = $issue }
    }
    $parse = {
        param([string]$s)
        $x = [datetime]::MinValue
        if ([datetime]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal, [ref]$x)) { return $x }
        return $null
    }
    $out = New-Object System.Collections.ArrayList
    switch ($Kind) {
        'NotSynced' {
            $days = if ($Number -gt 0) { $Number } else { 30 }
            $cut = [DateTime]::UtcNow.AddDays(-$days)
            foreach ($d in $devs) {
                if ($d.Status -ne 'ACTIVE') { continue }
                $at = & $parse $d.LastSync
                if ($at -and $at -ge $cut) { continue }
                $iss = if ($at) { "Last synced $([int]([DateTime]::UtcNow - $at).TotalDays) days ago." } else { 'Never synced.' }
                [void]$out.Add((& $row $d $stationBySerial[(ConvertTo-SerialKey $d.Serial)] $iss))
            }
            return @($out | Sort-Object { "$($_.LastSync)" })
        }
        'EndOfUpdates' {
            $months = if ($Number -gt 0) { $Number } else { 6 }
            $cut = (Get-Date).Date.AddMonths($months)
            foreach ($d in $devs) {
                if ($d.Status -eq 'DEPROVISIONED') { continue }
                $at = & $parse $d.AutoUpdateThrough
                if (-not $at -or $at -gt $cut) { continue }
                $iss = if ($at.Date -lt (Get-Date).Date) { "No more updates since $($at.ToString('yyyy-MM-dd'))." } else { "Last update by $($at.ToString('yyyy-MM-dd'))." }
                [void]$out.Add((& $row $d $stationBySerial[(ConvertTo-SerialKey $d.Serial)] $iss))
            }
            return @($out | Sort-Object { "$($_.UpdatesTo)" })
        }
        'NeedsAttention' {
            # Only Directory API fields that Google already reports: no OU setting changes needed.
            $days = if ($Number -gt 0) { $Number } else { 30 }
            $cut = [DateTime]::UtcNow.AddDays(-$days)
            $today = (Get-Date).Date
            foreach ($d in $devs) {
                if ($d.Status -ne 'ACTIVE') { continue }
                $why = [System.Collections.Generic.List[string]]::new()
                if ("$($d.BootMode)" -eq 'Dev') { $why.Add('Developer mode is on.') }
                if ("$($d.UpdateState)" -eq 'updateStateNeedReboot') { $why.Add('Update downloaded: needs a restart.') }
                $aue = & $parse $d.AutoUpdateThrough
                if ($aue -and $aue.Date -lt $today) { $why.Add("No more updates since $($aue.ToString('yyyy-MM-dd')).") }
                $at = & $parse $d.LastSync
                if (-not $at) { $why.Add('Never synced.') }
                elseif ($at -lt $cut) { $why.Add("Last synced $([int]([DateTime]::UtcNow - $at).TotalDays) days ago.") }
                if ($why.Count -eq 0) { continue }
                [void]$out.Add((& $row $d $stationBySerial[(ConvertTo-SerialKey $d.Serial)] ($why -join ' ')))
            }
            return @($out)
        }
        'NeedsUpdate' {
            $script:GoogleStudentsFromList = $true
            try {
                foreach ($d in $devs) {
                    $a = $stationBySerial[(ConvertTo-SerialKey $d.Serial)]
                    if (-not $a -or $d.Status -eq 'DEPROVISIONED') { continue }
                    $plan = Get-GoogleUpdatePlan -AssetId $a -Device $d
                    $diff = @($plan | Where-Object { $_.Send })
                    if (-not $diff.Count) { continue }
                    $iss = ($diff | ForEach-Object { "$($_.Label): $(if ($_.Now) { $_.Now } else { '(none)' }) -> $(if ($_.New) { $_.New } else { '(clear)' })" }) -join '; '
                    [void]$out.Add((& $row $d $a $iss))
                }
            } finally { $script:GoogleStudentsFromList = $false }
            return @($out | Sort-Object { $_.AssetId })
        }
        'NotTagged' {
            foreach ($d in $devs) {
                if ($stationBySerial.ContainsKey((ConvertTo-SerialKey $d.Serial)) -or $d.Status -eq 'DEPROVISIONED') { continue }
                $iss = if ($d.AssetId) { "Google has asset ID $($d.AssetId); the station has no device with this serial." } else { 'Not tagged here.' }
                [void]$out.Add((& $row $d '' $iss))
            }
            return @($out | Sort-Object { $_.OU }, { $_.Serial })
        }
        'NotInGoogle' {
            foreach ($a in @($script:AssignedById.Keys)) {
                $sn = [string]$script:AssignedById[$a]
                if ($googleBySerial.ContainsKey((ConvertTo-SerialKey $sn))) { continue }
                $cond = Get-DeviceCondition $a
                if ($cond -and $cond.Status -eq 'Decommissioned') { continue }
                $iss = 'Not in the copy: not enrolled, or in an OU outside your schools.'
                [void]$out.Add(@{ AssetId = [string]$a; Serial = $sn; Status = ''; Model = ''; OU = ''; Location = ''; User = ''; LastSync = ''; UpdatesTo = ''; Issue = $iss })
            }
            return @($out | Sort-Object { $_.AssetId })
        }
        'Status' {
            foreach ($d in $devs) {
                $a = $stationBySerial[(ConvertTo-SerialKey $d.Serial)]
                $cond = if ($a) { Get-DeviceCondition $a } else { $null }
                $iss = ''
                if ($d.Status -in @('DISABLED', 'DEPROVISIONED')) {
                    $iss = "$($d.Status) in Google."
                    if ($a -and $script:IssuedByAsset.ContainsKey($a)) { $iss += " The station has it handed out." }
                } elseif ($cond -and $cond.Status -eq 'Decommissioned') {
                    $iss = 'Decommissioned at the station, but still enrolled in Google: deprovision it.'
                } elseif ($cond -and $cond.Status -eq 'Broken' -and $d.Status -eq 'ACTIVE') {
                    $iss = 'Broken at the station, still active in Google.'
                }
                if ($iss) { [void]$out.Add((& $row $d $a $iss)) }
            }
            return @($out | Sort-Object { $_.Status }, { $_.AssetId })
        }
        'Carts' {
            foreach ($c in @($script:Carts.Values)) {
                foreach ($x in @(Get-CartDevices $c.Id)) {
                    $d = $googleBySerial[(ConvertTo-SerialKey $x.Serial)]
                    if (-not $d) { $d = @{ Serial = $x.Serial } }
                    $iss = "$(Format-SlotLabel $c $x.Slot)$(if ($x.Holder) { ', handed out' })"
                    [void]$out.Add((& $row $d $x.AssetId $iss))
                }
            }
            return @($out)
        }
    }
}

# ---------------------------------------------------------------- report filters
# Manage > Reports: the rows a report found, narrowed by Find text, a school
# or OU, a status and a model. @{ Text; Place; Status; Model } - Place is
# 'School: <name>' (every OU under its top-level OU) or an OU (it and the
# OUs inside it). Blank parts match everything.
$script:ReportColumns = @('AssetId', 'Serial', 'Status', 'Model', 'OU', 'Location', 'User', 'LastSync', 'UpdatesTo', 'Issue')

function Get-ReportRowText($Row) {
    return (@(foreach ($c in $script:ReportColumns) { "$($Row[$c])" }) -join ' ')
}

function Test-ReportRowMatch($Row, $Filter, [string]$Text = '') {
    # -Text: the row's search text, worked out once (Get-ReportRowText).
    if (-not $Filter) { return $true }
    if ("$($Filter.Text)".Trim()) {
        $t = if ($Text) { $Text } else { Get-ReportRowText $Row }
        foreach ($w in ("$($Filter.Text)".Trim() -split '\s+')) { if ($t.IndexOf($w, [StringComparison]::OrdinalIgnoreCase) -lt 0) { return $false } }
    }
    if ($Filter.Status -and "$($Row.Status)" -ne $Filter.Status) { return $false }
    if ($Filter.Model -and "$($Row.Model)" -ne $Filter.Model) { return $false }
    if ($Filter.Place) {
        if ("$($Filter.Place)".StartsWith('School: ')) {
            $s = Find-School ("$($Filter.Place)".Substring(8))
            if (-not ($s -and $s.Top -and (Test-OuUnder "$($Row.OU)" $s.Top))) { return $false }
        } elseif (-not (Test-OuUnder "$($Row.OU)" $Filter.Place)) { return $false }
    }
    return $true
}

function Get-ReportChoices($Rows) {
    # The drop-downs' items, from the rows a report found: @{ Places; Statuses; Models }.
    $ous = @{}; $st = @{}; $md = @{}
    foreach ($r in @($Rows)) {
        $o = "$($r.OU)".Trim().TrimEnd('/'); if ($o) { $ous[$o] = $true }
        if ("$($r.Status)") { $st["$($r.Status)"] = $true }
        if ("$($r.Model)") { $md["$($r.Model)"] = $true }
    }
    $schools = @($(foreach ($s in @($script:Schools.Values)) {
        if ($s.Top -and @($ous.Keys | Where-Object { Test-OuUnder $_ $s.Top }).Count) { "School: $($s.Name)" }
    }) | Sort-Object)
    return @{ Places = @($schools + @($ous.Keys | Sort-Object)); Statuses = @($st.Keys | Sort-Object); Models = @($md.Keys | Sort-Object) }
}

function ConvertTo-ReportTsv($Rows) {
    # The rows as tab-separated text with a header, to paste into a sheet or an email.
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add($script:ReportColumns -join "`t")
    foreach ($r in @($Rows)) { $lines.Add((@(foreach ($c in $script:ReportColumns) { ("$($r[$c])" -replace '[\t\r\n]+', ' ') }) -join "`t")) }
    return ($lines -join "`r`n")
}

function ConvertTo-FileLabel([string]$Text) {
    # A filter as part of a file name: letters, digits and dashes, at most 40.
    $t = ("$Text" -replace '^School: ', '' -replace '[^A-Za-z0-9]+', '-').Trim('-').ToLowerInvariant()
    if ($t.Length -gt 40) { $t = $t.Substring(0, 40).Trim('-') }
    return $t
}

function Export-FleetReport {
    # Saves report rows as a CSV in data\exports. Returns the path. -Label
    # (the filter) goes in the file name.
    param([string]$Kind, $Rows, [string]$Label = '')
    $dir = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'exports'
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir) }
    $lab = ConvertTo-FileLabel $Label
    $path = Join-Path $dir ('chromebooks-{0}{1}-{2}.csv' -f $Kind.ToLowerInvariant(), $(if ($lab) { "-$lab" } else { '' }), (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $cols = $script:ReportColumns
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($cols -join ',')
    foreach ($r in @($Rows)) { [void]$lines.Add((($cols | ForEach-Object { ConvertTo-CsvField ([string]$r[$_]) }) -join ',')) }
    Set-Content -LiteralPath $path -Value $lines -Encoding UTF8
    return $path
}
