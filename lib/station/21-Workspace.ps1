<#
    21-Workspace.ps1 - Chromebooks from Google Workspace in Hand out and Check in,
    and telling Google about each hand-out and check-in.

    The list. The OUs... button picks OUs (saved in config.json). Hand out and
    Check in then list, beside the station's own devices, the Chromebooks the
    saved copy of Google's list (google-devices.csv, Manage > Reports) has in
    those OUs. The copy is read, never Google, so a Google outage does not stop
    a hand-out. Typing four or more characters of a serial or asset ID in Find
    shows a Chromebook from the copy whatever its OU.

    A scan. A device the station doesn't know is looked for in the copy, then
    (signed in) in Google itself, whatever its OU. Handing one out adds it to
    the station first - an Assigned row noted 'from Google Workspace' - then it
    is handed out as usual. The safeguards, for every hand-out:
      - who it is issued to is never taken from Google: only the student scanned;
      - only an ACTIVE Chromebook is handed out;
      - Google and the station must agree on the asset ID (a device the station
        doesn't know must have one in Google) - otherwise nothing is done and
        the device goes on the reconciliation report;
      - a Chromebook outside the picked OUs is handed out only after a Yes.

    Google. With Update Google ticked (saved; on to start with), a hand-out
    moves the Chromebook to the student's OU and sets its location, asset ID
    and user (the student ID); a check-in clears the user and leaves the OU.
    Only a device scanned back in is cleared: a swap leaves the old device's
    user in Google until that device is scanned in (Check in, or Bulk return
    for one a bulk swap left Not collected).
    When Google can't be told - offline, not signed in, not enrolled yet - the
    hand-out or check-in still counts, and the device goes on the retry list
    (google-pending.csv), shown in Manage > Reports and retried from there.
#>

$script:GoogleCacheVersion = 0
$script:WorkspaceIndex = $null
$script:WorkspaceRows = @{}
$script:WorkspaceIds = @()
$script:WorkspaceMemo = ''

# ---------------------------------------------------------------- Google unreachable
#
# When Google gave no answer at all (no network), the station doesn't ask again
# for two minutes: each try could hang for half a minute, at every scan. A
# hand-out in that time goes straight on the retry list. Retry Google updates
# always tries.

$script:GoogleDownUntil = $null

function Test-GoogleUnreachable {
    return [bool]($script:GoogleDownUntil -and (Get-Date) -lt $script:GoogleDownUntil)
}

function Register-GoogleFailure($Err) {
    if ($Err -and $Err.Data -and $Err.Data.Contains('Status') -and "$($Err.Data['Status'])" -eq '0') { $script:GoogleDownUntil = (Get-Date).AddMinutes(2) }
}

function Get-GoogleUnreachableText {
    return "Google could not be reached a moment ago (the station tries again after $($script:GoogleDownUntil.ToString('HH:mm')))."
}

# ---------------------------------------------------------------- the saved copy

function Get-WorkspaceIndex {
    # The saved copy, indexed by serial and by asset ID (both upper case), read
    # again only when it changes. $null when there is no copy.
    $p = $script:GoogleDevicesPath
    # .NET, not Test-Path / Get-Item: the list asks for every row.
    if (-not $p -or -not [IO.File]::Exists($p)) { $script:WorkspaceIndex = $null; return $null }
    $key = "$([IO.File]::GetLastWriteTimeUtc($p).Ticks)|$script:GoogleCacheVersion"
    if ($script:WorkspaceIndex -and $script:WorkspaceIndex.Key -eq $key) { return $script:WorkspaceIndex }
    $c = Read-GoogleDeviceCache
    if ($script:NativeReady) {
        # Compiled (02b-Native.ps1): the same two indexes.
        $two = [AssetTagger.Native.Index]::BuildGoogle([hashtable[]]@($c.Devices))
        $script:WorkspaceIndex = @{ Key = $key; Devices = @($c.Devices); BySerial = $two[0]; ByAsset = $two[1]; At = $c.At }
        return $script:WorkspaceIndex
    }
    $bySerial = @{}; $byAsset = @{}
    foreach ($d in @($c.Devices)) {
        # Inline, not ConvertTo-SerialKey: thousands of rows.
        $s = "$($d.Serial)".Trim().ToUpperInvariant()
        if ($s) { $bySerial[$s] = $d }
        $a = "$($d.AssetId)".Trim().ToUpperInvariant()
        if ($a -and "$($d.Status)" -ne 'DEPROVISIONED') {
            # ::new, not New-Object: thousands of rows.
            if (-not $byAsset.ContainsKey($a)) { $byAsset[$a] = [System.Collections.ArrayList]::new() }
            [void]$byAsset[$a].Add($d)
        }
    }
    $script:WorkspaceIndex = @{ Key = $key; Devices = @($c.Devices); BySerial = $bySerial; ByAsset = $byAsset; At = $c.At }
    return $script:WorkspaceIndex
}

function Set-GoogleCacheDevice($Device) {
    # Puts what Google just said about one Chromebook into the saved copy. The
    # file keeps its date: that is when the whole list was last read. Nothing
    # happens when there is no copy yet.
    if (-not $Device -or -not "$($Device.Serial)".Trim()) { return }
    $p = $script:GoogleDevicesPath
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { return }
    $was = [IO.File]::GetLastWriteTimeUtc($p)
    # The indexes, if they are up to date with the file, are patched below
    # rather than read again: the copy holds thousands of Chromebooks, and
    # reading it again after each device froze the station for many seconds.
    $ixKey = "$($was.Ticks)|$script:GoogleCacheVersion"
    $ix = if ($script:WorkspaceIndex -and $script:WorkspaceIndex.Key -eq $ixKey) { $script:WorkspaceIndex } else { $null }
    $en = if ($script:EnrolledCache -and $script:EnrolledCache.At -eq $ixKey) { $script:EnrolledCache } else { $null }
    $sk = ConvertTo-SerialKey $Device.Serial
    $did = "$($Device.DeviceId)".Trim()
    $cols = $script:GoogleCacheColumns
    $head = $cols -join ','
    # A single look-up doesn't ask for the last user: the copy's is kept.
    $dv = $Device.Clone()
    $all = [IO.File]::ReadAllLines($p, [Text.Encoding]::UTF8)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($head)
    $sTrim = "$($Device.Serial)".Trim()
    $first = if ($all.Count) { $all[0].TrimStart([char]0xFEFF) } else { '' }
    if ($first -eq $head) {
        # Only lines that mention the serial or device ID are parsed; the rest
        # are copied as they are.
        for ($i = 1; $i -lt $all.Count; $i++) {
            $ln = $all[$i]
            if (-not $ln) { continue }
            $maybe = ($ln.IndexOf($sTrim, [StringComparison]::OrdinalIgnoreCase) -ge 0) -or ($did -and $ln.IndexOf($did, [StringComparison]::Ordinal) -ge 0)
            if ($maybe) {
                $r = @(ConvertFrom-Csv -InputObject $ln -Header $cols)[0]
                if (($did -and "$($r.DeviceId)" -eq $did) -or (ConvertTo-SerialKey $r.Serial) -eq $sk) {
                    if (-not "$($dv['LastUser'])") { $dv['LastUser'] = "$($r.LastUser)" }
                    continue
                }
            }
            $lines.Add($ln)
        }
    } else {
        # An older copy with other columns: rewritten in full, the slow way.
        foreach ($r in @(Import-CsvFile $p)) {
            if (($did -and "$($r.DeviceId)" -eq $did) -or (ConvertTo-SerialKey $r.Serial) -eq $sk) {
                if (-not "$($dv['LastUser'])") { $dv['LastUser'] = "$($r.LastUser)" }
                continue
            }
            $lines.Add((($cols | ForEach-Object { ConvertTo-CsvField ([string]$r.$_) }) -join ','))
        }
        $ix = $null; $en = $null
    }
    $lines.Add((($cols | ForEach-Object { ConvertTo-CsvField ([string]$dv[$_]) }) -join ','))
    Write-TextFileAtomic -Path $p -Lines @($lines)
    $kept = $false
    try { [IO.File]::SetLastWriteTimeUtc($p, $was); $kept = ([IO.File]::GetLastWriteTimeUtc($p) -eq $was) } catch { }
    if (-not $kept -or -not ($ix -or $en)) { $script:GoogleCacheVersion++; return }
    # The new entry, shaped as Read-GoogleDeviceCache makes them.
    $nd = @{}; foreach ($c in $cols) { $nd[$c] = "$($dv[$c])" }
    if ($ix) {
        # foreach, not Where-Object: thousands of entries.
        $old = New-Object System.Collections.ArrayList
        $keep = New-Object System.Collections.ArrayList
        foreach ($d in $ix.Devices) {
            if (($did -and "$($d.DeviceId)" -eq $did) -or "$($d.Serial)".Trim().ToUpperInvariant() -eq $sk) { [void]$old.Add($d) } else { [void]$keep.Add($d) }
        }
        foreach ($o in $old) {
            $os = "$($o.Serial)".Trim().ToUpperInvariant()
            if ($os -and $ix.BySerial[$os] -eq $o) { $ix.BySerial.Remove($os) }
            $oa = "$($o.AssetId)".Trim().ToUpperInvariant()
            if ($oa -and $ix.ByAsset.ContainsKey($oa)) { $ix.ByAsset[$oa].Remove($o); if (-not $ix.ByAsset[$oa].Count) { $ix.ByAsset.Remove($oa) } }
        }
        [void]$keep.Add($nd)
        $ix.Devices = $keep.ToArray()
        if ($sk) { $ix.BySerial[$sk] = $nd }
        $na = "$($nd.AssetId)".Trim().ToUpperInvariant()
        if ($na -and "$($nd.Status)" -ne 'DEPROVISIONED') {
            if (-not $ix.ByAsset.ContainsKey($na)) { $ix.ByAsset[$na] = [System.Collections.ArrayList]::new() }
            [void]$ix.ByAsset[$na].Add($nd)
        }
    }
    if ($en -and $sTrim) { $en.Set[$sTrim] = $true }
}

function Find-GoogleDeviceByAsset {
    # The Chromebooks in Google Admin with exactly this asset ID. Read-only.
    param([string]$AssetId, [switch]$NoVariants)
    $a = Get-CleanText $AssetId
    if (-not $a) { return ,@() }
    $token = Get-GoogleAccessToken
    $fields = 'chromeosdevices(deviceId,serialNumber,status,model,orgUnitPath,annotatedAssetId,annotatedLocation,annotatedUser,lastSync,lastEnrollmentTime,osVersion,autoUpdateThrough),nextPageToken'
    $uri = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos?projection=BASIC&maxResults=20&query=$([Uri]::EscapeDataString("asset_id:$a"))&fields=$([Uri]::EscapeDataString($fields))"
    $r = Invoke-GoogleRequest -Method Get -Uri $uri -Token $token
    $out = @(@($r.chromeosdevices) | Where-Object { $_ -and (Get-CleanText $_.annotatedAssetId) -eq $a } | ForEach-Object { ConvertTo-GoogleDevice $_ })
    if ($out.Count -or $NoVariants) { return ,$out }
    # Not found as typed: an older device whose asset ID has another prefix
    # (ms-26293 for 26293). Google splits an asset ID into words at the dash,
    # so the 5 digits are searched for on their own and only asset IDs ending
    # in them are kept. Then the saved copy, each read from Google by its
    # serial to be sure it still has that asset ID.
    $dg = Get-AssetIdDigits $a
    if (-not $dg) { return ,@() }
    $more = New-Object System.Collections.ArrayList
    $ids = @{}
    foreach ($q in @("asset_id:$dg", $dg)) {
        $uri = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos?projection=BASIC&maxResults=50&query=$([Uri]::EscapeDataString($q))&fields=$([Uri]::EscapeDataString($fields))"
        $r = Invoke-GoogleRequest -Method Get -Uri $uri -Token $token
        foreach ($x in @($r.chromeosdevices)) {
            if (-not $x -or $ids.ContainsKey("$($x.deviceId)")) { continue }
            if ((Get-AssetIdDigits $x.annotatedAssetId) -ne $dg) { continue }
            $ids["$($x.deviceId)"] = $true
            [void]$more.Add((ConvertTo-GoogleDevice $x))
        }
        if ($more.Count) { break }
    }
    if ($more.Count) {
        # More than one: the ones still in use, as the saved copy does.
        $live = @($more | Where-Object { $_.Status -ne 'DEPROVISIONED' })
        if ($live.Count -and $live.Count -lt $more.Count) { return ,$live }
        return ,@($more)
    }
    foreach ($c in @(Find-CopyByAssetDigits $a)) {
        foreach ($d in @(Find-GoogleDevice ([string]$c.Serial))) { if ($d -and (Get-AssetIdDigits ([string]$d.AssetId)) -eq $dg) { [void]$more.Add($d) } }
    }
    return ,@($more)
}

function Find-CopyByAssetDigits([string]$Value) {
    # From the saved copy: the Chromebooks whose asset ID ends in the same 5
    # digits as Value, both shaped like asset IDs (Get-AssetIdDigits,
    # 19-Fleet.ps1), other than Value itself. Deprovisioned ones too (old
    # devices often are), but only when no other matches. Never calls Google.
    $dg = Get-AssetIdDigits $Value
    if (-not $dg) { return @() }
    $ix = Get-WorkspaceIndex
    if (-not $ix) { return @() }
    $k = ConvertTo-SerialKey $Value
    $live = New-Object System.Collections.ArrayList
    $gone = New-Object System.Collections.ArrayList
    # foreach and EndsWith first: thousands of rows.
    foreach ($d in $ix.Devices) {
        $a = "$($d.AssetId)".Trim()
        if (-not $a -or -not $a.EndsWith($dg) -or $a.ToUpperInvariant() -eq $k -or (Get-AssetIdDigits $a) -ne $dg) { continue }
        if ("$($d.Status)" -eq 'DEPROVISIONED') { [void]$gone.Add($d) } else { [void]$live.Add($d) }
    }
    if ($live.Count) { return $live.ToArray() }
    return $gone.ToArray()
}

function Find-WorkspaceDevice {
    <#
        A Chromebook in Google by its serial or asset ID: from the saved copy,
        then - with -Live and a sign-in - from Google itself, whatever its OU
        (what Google says is put into the copy). Returns @{ Device; From; Many;
        Error } or $null when Google has no such Chromebook. Many: every
        Chromebook with that asset ID (more than one is a mix-up).
    #>
    param([string]$Value, [switch]$Live)
    $v = "$Value".Trim()
    if (-not $v) { return $null }
    $k = ConvertTo-SerialKey $v
    $ix = Get-WorkspaceIndex
    if ($ix) {
        if ($ix.BySerial.ContainsKey($k)) { return @{ Device = $ix.BySerial[$k]; From = 'copy'; Many = @($ix.BySerial[$k]); Error = '' } }
        if ($ix.ByAsset.ContainsKey($k)) { $l = @($ix.ByAsset[$k]); return @{ Device = $l[0]; From = 'copy'; Many = $l; Error = '' } }
    }
    if (-not $Live -or -not (Read-GoogleSignIn)) {
        # Not asking Google: an older asset ID with another prefix, by its last
        # 5 digits. (Asking Google, its serial is tried first, then this.)
        $l = @(Find-CopyByAssetDigits $v)
        if ($l.Count) { return @{ Device = $l[0]; From = 'copy'; Many = $l; Error = '' } }
        return $null
    }
    if (Test-GoogleUnreachable) { return @{ Device = $null; From = 'live'; Many = @(); Error = (Get-GoogleUnreachableText) } }
    try {
        # Assigned, not @(...): these return their list as one object.
        $hits = Find-GoogleDevice $v
        if (-not @($hits).Count) { $hits = Find-GoogleDeviceByAsset $v }
        $hits = @($hits)
    } catch { Register-GoogleFailure $_.Exception; return @{ Device = $null; From = 'live'; Many = @(); Error = $_.Exception.Message } }
    if (-not $hits.Count) { return $null }
    foreach ($h in $hits) { try { Set-GoogleCacheDevice $h } catch { } }
    return @{ Device = $hits[0]; From = 'live'; Many = $hits; Error = '' }
}

# ---------------------------------------------------------------- the picked OUs

function Get-DistributionOus {
    return @(@($cfg.DistributionOus) | ForEach-Object { "$_".Trim().TrimEnd('/') } | Where-Object { $_ } | Sort-Object -Unique)
}

function Get-ListOus {
    # The OUs whose devices Hand out and Check in list: those picked with the
    # OUs button.
    return @(Get-DistributionOus)
}

function Test-InDistributionOus([string]$Ou, $Ous = $null) {
    # -Ous: the list OUs, worked out once by a caller asking for many devices.
    $list = if ($null -ne $Ous) { $Ous } else { @(Get-ListOus) }
    foreach ($o in @($list)) { if (Test-OuUnder $Ou $o) { return $true } }
    return $false
}

function Format-DistributionOus {
    # The OUs button: the one OU picked, or how many.
    $more = @(Get-DistributionOus)
    if (-not $more.Count) { return 'OUs: none' }
    if ($more.Count -eq 1) { return "OUs: $(Format-OuName $more[0])" }
    return "OUs: $($more.Count) picked"
}

function Update-WorkspaceList {
    # The picked OUs changed: list their devices.
    $script:WorkspaceMemo = ''
    if ($btnOus) { $btnOus.Text = Format-DistributionOus }
    if ($lvPool -and $script:ScanMode -in 'HandOut', 'CheckIn') {
        Build-PoolView; Update-MatchLabel; Update-FreePointer; Update-Counters
    }
}

function Get-OuChoices {
    # Every OU the copy has Chromebooks in, every OU in schools.csv (top-level
    # and grades), the carts' OUs, and those already picked. -Under: only that
    # OU and the ones inside it.
    param([string]$Under = '')
    $all = @{}
    $ix = Get-WorkspaceIndex
    if ($ix) { foreach ($d in $ix.Devices) { $o = "$($d.OU)".Trim().TrimEnd('/'); if ($o) { $all[$o] = $true } } }
    $more = @(Get-FleetOus) + @(Get-DistributionOus)
    foreach ($sc in @($script:Schools.Values)) { $more += @($sc.Top) + @($sc.Grades.Values) }
    if ($script:Carts) { foreach ($c in @($script:Carts.Values)) { $more += "$($c.Ou)" } }
    $more += @($script:CreatedOus)
    foreach ($o in $more) { if ("$o".Trim()) { $all["$o".Trim().TrimEnd('/')] = $true } }
    $list = @($all.Keys | Sort-Object)
    if ("$Under".Trim()) { $list = @($list | Where-Object { Test-OuUnder $_ $Under }) }
    return $list
}

function Set-OuComboItems($Combo, [string]$School = '') {
    # An OU box's drop-down: the school's OUs when one is picked, else every
    # OU the station knows. Typing any OU still works.
    $sc = if ("$School".Trim()) { Find-School $School } else { $null }
    $list = if ($sc -and $sc.Top) { @(Get-OuChoices -Under $sc.Top) } else { @(Get-OuChoices) }
    $keep = $Combo.Text
    $Combo.BeginUpdate()
    try {
        $Combo.Items.Clear()
        foreach ($o in $list) { [void]$Combo.Items.Add($o) }
    } finally { $Combo.EndUpdate() }
    $Combo.Text = $keep
}

function New-OuCombo($Parent, [string]$Name, [int]$X, [int]$Y, [int]$W) {
    # A drop-down of OUs that can also be typed in (Set-OuComboItems fills it).
    $c = New-Object System.Windows.Forms.ComboBox
    $c.Name = $Name
    $c.DropDownStyle = 'DropDown'
    $c.AutoCompleteMode = 'SuggestAppend'; $c.AutoCompleteSource = 'ListItems'
    $c.MaxDropDownItems = 20
    $c.Location = New-Object System.Drawing.Point($X, $Y); $c.Size = New-Object System.Drawing.Size($W, 24)
    $Parent.Controls.Add($c)
    return $c
}

function Set-DistributionOus([string[]]$Ous) {
    # Saves the picked OUs and shows their Chromebooks.
    $cfg['DistributionOus'] = @(@($Ous) | ForEach-Object { "$_".Trim().TrimEnd('/') } | Where-Object { $_ } | Sort-Object -Unique)
    try { Save-Config } catch { }
    Update-WorkspaceList
}

function Show-OuPicker {
    # Tick the OUs whose Chromebooks Hand out and Check in list. -Test (self-test)
    # gets the built window, never shown, and its result is used.
    param([scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'OUs for Hand out and Check in'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(560, 500)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = New-Object System.Drawing.Point(14, 12); $lbl.Size = New-Object System.Drawing.Size(532, 54)
    $ix = Get-WorkspaceIndex
    $age = if ($ix) { Format-CacheAge @{ Devices = $ix.Devices; At = $ix.At } } else { 'There is no copy of Google''s Chromebook list yet: Manage > Reports > Refresh from Google.' }
    $lbl.Text = "Tick the OUs whose devices the list shows (an OU includes the OUs inside it). A device staged for a school is listed when that school's top-level OU is ticked. A device outside them can still be scanned: you're asked before it is handed out.`r`n$age"
    $dlg.Controls.Add($lbl)
    $clb = New-Object System.Windows.Forms.CheckedListBox
    $clb.Name = 'clbOus'
    $clb.CheckOnClick = $true; $clb.IntegralHeight = $false
    $clb.Location = New-Object System.Drawing.Point(14, 72); $clb.Size = New-Object System.Drawing.Size(532, 370)
    $picked = @(Get-DistributionOus)
    foreach ($o in @(Get-OuChoices)) { $i = $clb.Items.Add($o); if ($picked -contains $o) { $clb.SetItemChecked($i, $true) } }
    $dlg.Controls.Add($clb)
    $none = New-Object System.Windows.Forms.Button
    $none.Name = 'btnNone'; $none.Text = 'Untick all'
    $none.Location = New-Object System.Drawing.Point(14, 454); $none.Size = New-Object System.Drawing.Size(100, 32)
    $none.Add_Click({ for ($i = 0; $i -lt $clb.Items.Count; $i++) { $clb.SetItemChecked($i, $false) } })
    $dlg.Controls.Add($none)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Name = 'btnOk'; $ok.Text = 'OK'; $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.Location = New-Object System.Drawing.Point(338, 454); $ok.Size = New-Object System.Drawing.Size(100, 32)
    $dlg.Controls.Add($ok)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Name = 'btnCancel'; $cancel.Text = 'Cancel'; $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $cancel.Location = New-Object System.Drawing.Point(446, 454); $cancel.Size = New-Object System.Drawing.Size(100, 32)
    $dlg.Controls.Add($cancel)
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    # Resizable: the OU list takes the extra room.
    Set-DialogSizable $dlg $clb
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($form) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        return ,@($clb.CheckedItems | ForEach-Object { [string]$_ })
    } finally { $dlg.Dispose() }
}

# ---------------------------------------------------------------- the station's own rows, by school

function Get-SchoolListFilter {
    # Hand out and Check in list only the devices of the OUs picked:
    # @{ Ous; Ix }, or $null when the list isn't filtered (another mode, no
    # OU picked, or Find has text - Find and scanning reach every device).
    if ($script:ScanMode -notin 'HandOut', 'CheckIn') { return $null }
    if ("$($script:Filter)".Trim()) { return $null }
    $ous = @(Get-ListOus)
    if (-not $ous.Count) { return $null }
    return @{ Ous = $ous; Ix = (Get-WorkspaceIndex) }
}

function Test-OuInList([string]$Ou, $Ous) {
    foreach ($o in @($Ous)) { if (Test-OuUnder $Ou $o) { return $true } }
    return $false
}

function Test-StationRowListed([string]$Id, $Filter) {
    # Whether a station row belongs to the listed OUs. A device staged for a
    # school, not handed out now and not handed out or checked in since: by
    # that school's top-level OU, whatever Google says. Otherwise by its OU in
    # the saved copy of Google's list; else by where the station last recorded
    # it (its OU, or its school's OU); else by its staged school's top-level
    # OU. A device none of these knows is listed (so a newly tagged one
    # doesn't vanish); an asset ID with no device isn't.
    # Get-ListIds uses the compiled copy of these rules for the whole list
    # (AssetTagger.Native.Listing, 02b-Native.ps1): change both.
    $sn = if ($script:AssignedById.ContainsKey($Id)) { [string]$script:AssignedById[$Id] } else { '' }
    $staging = [bool]${function:Get-StagedSchool}
    $st = if ($sn -and $staging) { Find-School (Get-StagedSchool $Id) } else { $null }
    $stTop = if ($st) { "$($st.Top)".Trim() } else { '' }
    $out = $script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($Id)
    if ($stTop -and -not $out -and (Test-StagingCurrent $Id)) { return (Test-OuInList $stTop $Filter.Ous) }
    if ($sn -and $Filter.Ix) {
        $g = $Filter.Ix.BySerial[(ConvertTo-SerialKey $sn)]
        if ($g -and "$($g.OU)".Trim()) { return (Test-OuInList "$($g.OU)" $Filter.Ous) }
    }
    $p = if ($script:PlaceByAsset) { $script:PlaceByAsset[$Id] } else { $null }
    if ($p) {
        if ("$($p.OU)".Trim()) { return (Test-OuInList "$($p.OU)" $Filter.Ous) }
        $s = Find-School "$($p.School)"
        if ($s -and "$($s.Top)".Trim()) { return (Test-OuInList "$($s.Top)" $Filter.Ous) }
    }
    if ($stTop) { return (Test-OuInList $stTop $Filter.Ous) }
    return [bool]$sn
}

# ---------------------------------------------------------------- the list

function Get-WorkspaceListIds {
    # Hand out and Check in: the Chromebooks of the picked OUs (and any the
    # Find box names) that the station does not have. Each row's ID is
    # Google's asset ID, or the serial when Google has none (or that ID is
    # taken). $script:WorkspaceRows maps it to Google's record.
    if ($script:ScanMode -notin 'HandOut', 'CheckIn') { return @() }
    $ix = Get-WorkspaceIndex
    $ous = @(Get-ListOus)
    $f = "$($script:Filter)".Trim()
    if (-not $ix -or (-not $ous.Count -and $f.Length -lt 4)) { $script:WorkspaceRows = @{}; $script:WorkspaceIds = @(); $script:WorkspaceMemo = ''; return @() }
    $memo = "$($ix.Key)|$($ous -join ';')|$($script:AssignedById.Count)|$(if ($f.Length -ge 4) { $f })"
    if ($script:WorkspaceMemo -eq $memo) { return $script:WorkspaceIds }
    $have = @{}
    foreach ($s in @($script:AssignedBySerial.Keys)) { $have["$s".Trim().ToUpperInvariant()] = $true }
    # Thousands of Chromebooks share a few dozen OUs: each OU is checked once.
    $inOu = @{}
    $taken = @{}
    foreach ($x in @($script:Pool) + @($script:AssignedById.Keys)) { $taken["$x"] = $true }
    if ($script:OldByAsset) { foreach ($x in @($script:OldByAsset.Keys)) { $taken["$x"] = $true } }
    $rows = @{}
    foreach ($d in $ix.Devices) {
        if ("$($d.Status)" -eq 'DEPROVISIONED') { continue }
        $sk = "$($d.Serial)".Trim().ToUpperInvariant()
        if (-not $sk -or $have.ContainsKey($sk)) { continue }
        $show = $false
        if ($ous.Count) {
            $ou = "$($d.OU)"
            if (-not $inOu.ContainsKey($ou)) { $inOu[$ou] = (Test-InDistributionOus $ou $ous) }
            $show = $inOu[$ou]
        }
        if (-not $show -and $f.Length -ge 4) {
            $show = ("$($d.Serial)".IndexOf($f, [StringComparison]::OrdinalIgnoreCase) -ge 0) -or ("$($d.AssetId)".IndexOf($f, [StringComparison]::OrdinalIgnoreCase) -ge 0)
        }
        if (-not $show) { continue }
        $ga = "$($d.AssetId)".Trim()
        $key = if ($ga -and -not $taken.ContainsKey($ga) -and -not $rows.ContainsKey($ga)) { $ga } else { "$($d.Serial)".Trim() }
        if ($rows.ContainsKey($key)) { continue }
        $rows[$key] = $d
    }
    $script:WorkspaceRows = $rows
    $script:WorkspaceIds = @($rows.Keys | Sort-Object)
    $script:WorkspaceMemo = $memo
    return $script:WorkspaceIds
}

function Test-WorkspaceRow([string]$Id) {
    return ($script:WorkspaceRows.ContainsKey($Id) -and -not $script:AssignedById.ContainsKey($Id))
}

function Get-WorkspaceRowState($Device) {
    # What a Workspace row says in the Status column.
    if ("$($Device.Status)" -ne 'ACTIVE') { return "$("$($Device.Status)".Substring(0, 1))$("$($Device.Status)".Substring(1).ToLowerInvariant()) in Google" }
    if (-not "$($Device.AssetId)".Trim()) { return 'No asset ID' }
    $ix = if ($script:GoogleRowCtx) { $script:GoogleRowCtx.Ix } else { Get-WorkspaceIndex }
    $k = ConvertTo-SerialKey $Device.AssetId
    if ((Find-TaggedAssetId $Device.AssetId) -or (Get-AssetIdMatch $Device.AssetId) -or ($ix -and $ix.ByAsset.ContainsKey($k) -and @($ix.ByAsset[$k]).Count -gt 1)) { return 'Asset ID clash' }
    return 'In Google'
}

function Update-WorkspaceRow($Item, [string]$Id) {
    # A Chromebook the station does not have yet. Google's user (the asset's
    # "issued to" there) is never shown as Issued to: who has a device is what
    # the station records, not what Google says. Last sign-in is a separate
    # column, plainly Google's.
    $d = $script:WorkspaceRows[$Id]
    $state = Get-WorkspaceRowState $d
    $Item.SubItems[1].Text = if ("$($d.AssetId)".Trim()) { "$($d.AssetId)".Trim() } else { '' }
    $Item.SubItems[2].Text = "$($d.Serial)"
    $Item.SubItems[3].Text = $state
    $Item.SubItems[4].Text = ''
    if ($Item.SubItems.Count -gt 5) { $Item.SubItems[5].Text = "Google: $("$($d.OU)".Trim())" }
    if ($Item.SubItems.Count -gt 7) { $g = @(Get-GoogleCopyCells $d); $Item.SubItems[6].Text = $g[0]; $Item.SubItems[7].Text = $g[1] }
    if ($Item.SubItems.Count -gt 8) { $Item.SubItems[8].Text = 'Chromebook' }
    $Item.Font = $fontRow
    if ($state -eq 'In Google') { $Item.BackColor = [System.Drawing.Color]::White; $Item.ForeColor = [System.Drawing.Color]::FromArgb(90, 96, 106) }
    else { $Item.BackColor = $clrRowBroken; $Item.ForeColor = [System.Drawing.SystemColors]::WindowText }
}

function Get-WorkspaceRowText([string]$Id) {
    # What Find searches in a Workspace row.
    $d = $script:WorkspaceRows[$Id]
    return "$Id $($d.Serial) $($d.AssetId) $($d.OU) $($d.Status) $(Get-WorkspaceRowState $d)"
}

# ---------------------------------------------------------------- safeguards

function Add-GoogleException {
    # A Workspace device refused at a scan, for the reconciliation report.
    param($Device, [string]$StationAsset, [string]$Issue)
    if (-not $script:GoogleExceptionsPath -or -not $Device) { return }
    if (-not (Test-Path -LiteralPath $script:GoogleExceptionsPath)) {
        Set-Content -LiteralPath $script:GoogleExceptionsPath -Value 'TimestampUtc,Serial,GoogleAssetId,StationAssetId,OU,Status,Issue,Operator' -Encoding UTF8
    }
    $f = @([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $Device.Serial, $Device.AssetId, $StationAsset, $Device.OU, $Device.Status, $Issue, $script:OperatorName)
    try { Add-LogLines $script:GoogleExceptionsPath @((($f | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ',')) } catch { }
}

function Get-WorkspaceCheck {
    <#
        Whether a Chromebook may be handed out (-For HandOut) or added at a
        check-in (-For CheckIn), going by Google's record. -AssetId: the
        station's asset ID for it ('' when the station doesn't have it).
        Returns @{ Title; Text; Log; Question }: Title set = refused (Log set =
        it goes on the reconciliation report); Question set = ask first (the
        device is outside the picked OUs).
    #>
    param([string]$AssetId, $Device, $Many = @(), [string]$For = 'HandOut')
    $r = @{ Title = ''; Text = ''; Log = ''; Question = '' }
    $g = $Device
    if (-not $g) { return $r }
    $ga = "$($g.AssetId)".Trim()
    $sn = "$($g.Serial)".Trim()
    $ou = "$($g.OU)".Trim()
    $name = if ($AssetId) { "$AssetId (serial $sn)" } elseif ($ga) { "$ga (serial $sn)" } else { "Serial $sn" }
    $fix = 'Nothing was done. It is on the Needs reconciling report (Manage > Reports, under Chromebooks in Google).'
    $ix = Get-WorkspaceIndex
    $same = @()
    if ($ga) {
        $k = ConvertTo-SerialKey $ga
        $same = @(@($Many) + @($(if ($ix -and $ix.ByAsset.ContainsKey($k)) { @($ix.ByAsset[$k]) })) | Where-Object { $_ -and "$($_.Status)" -ne 'DEPROVISIONED' })
        $serials = @{}; foreach ($x in $same) { $serials[(ConvertTo-SerialKey $x.Serial)] = $true }
        if ($serials.Count -gt 1) {
            $r.Title = 'ASSET ID ON 2 DEVICES'
            $r.Log = "Google has asset ID $ga on $($serials.Count) Chromebooks."
            $r.Text = "Google has asset ID $ga on $($serials.Count) Chromebooks ($(@($serials.Keys | Sort-Object) -join ', ')). $fix Correct the asset IDs in Google first."
            return $r
        }
    }
    if ($AssetId) {
        if ($ga -and $ga -ne $AssetId) {
            $r.Title = 'ASSET ID MISMATCH'
            $r.Log = "Google has asset ID $ga; the station has $AssetId on this serial."
            $r.Text = "$AssetId (serial $sn): Google has asset ID $ga for this Chromebook. $fix Fix it first: Manage > Find device, then Update Google with the Asset ID ticked - or Fix > Reassign if Google is right."
            return $r
        }
        $k = ConvertTo-SerialKey $AssetId
        $other = @($(if ($ix -and $ix.ByAsset.ContainsKey($k)) { @($ix.ByAsset[$k]) }) | Where-Object { $_ -and (ConvertTo-SerialKey $_.Serial) -ne (ConvertTo-SerialKey $sn) })
        if ($other.Count) {
            $r.Title = 'ASSET ID MISMATCH'
            $r.Log = "Google has the station's asset ID $AssetId on serial $($other[0].Serial) too."
            $r.Text = "$AssetId (serial $sn): Google has asset ID $AssetId on another Chromebook too (serial $($other[0].Serial)). $fix Check both labels, then correct the asset ID in Google."
            return $r
        }
    } else {
        if (-not $ga) {
            $r.Title = 'NO ASSET ID IN GOOGLE'
            $r.Log = 'No asset ID in Google, and not at this station.'
            $r.Text = "Serial $sn is in Google Workspace ($ou) but has no asset ID there, so it can't be used here yet. $fix Give it its asset ID in Google Admin, or add it with File > Add an existing device."
            return $r
        }
        $t = Find-TaggedAssetId $ga
        if ($t) {
            $r.Title = 'ASSET ID MISMATCH'
            $r.Log = "Google has asset ID $ga on this serial; the station has $t on serial $($script:AssignedById[$t])."
            $r.Text = "Google has asset ID $ga on serial $sn, but the station has $t on serial $($script:AssignedById[$t]). $fix Check the label on the device, then correct Google or the station."
            return $r
        }
        if ($script:OldByAsset -and @($script:OldByAsset.Keys | Where-Object { $_ -eq $ga }).Count) {
            $r.Title = 'WAITING ON THE OLD LIST'
            $r.Text = "$ga is on the old list, waiting for its serial. Nothing was done. In Tag new devices, scan its label, then serial $sn, to link them."
            return $r
        }
        if (Get-AssetIdMatch $ga) {
            $r.Title = 'ASSET ID MISMATCH'
            $r.Log = "Google has asset ID $ga, one of this station's unused asset IDs."
            $r.Text = "Google has asset ID $ga on serial $sn, but $ga is one of this station's own unused asset IDs. $fix Check the label on the device: if it is right, use Fix > Reprint a label... with this serial to record it."
            return $r
        }
    }
    if ($For -ne 'HandOut') { return $r }
    if ("$($g.Status)" -ne 'ACTIVE') {
        $r.Title = 'NOT ACTIVE IN GOOGLE'
        $r.Text = "$name is $("$($g.Status)".ToLowerInvariant()) in Google. Only active Chromebooks are handed out. Nothing was done. Re-enable it in Manage first (Find device, Re-enable)."
        return $r
    }
    $ous = @(Get-ListOus)
    if (-not $ous.Count) { return $r }
    $picked = if ($ous.Count -eq 1) { $ous[0] } else { "the $($ous.Count) OUs listed ($(@($ous | ForEach-Object { Format-OuName $_ }) -join ', '))" }
    # A staged device goes by its school, not where Google has it yet.
    if ($AssetId -and ${function:Test-StagingCurrent} -and (Test-StagingCurrent $AssetId)) {
        $sc = Find-School (Get-StagedSchool $AssetId)
        if ($sc -and "$($sc.Top)".Trim()) {
            if (-not (Test-InDistributionOus $sc.Top)) { $r.Question = "$name is staged for $($sc.Name), whose OU`r`n$($sc.Top)`r`nis not in $picked.`r`n`r`nHand it out anyway?" }
            return $r
        }
    }
    if ($ou -and -not (Test-InDistributionOus $ou)) {
        $r.Question = "$name is in`r`n$ou`r`nin Google, not in $picked.`r`n`r`nHand it out anyway?"
    }
    return $r
}

function Update-GoogleCopyForCheck($Device) {
    <#
        Before a scan is allowed or refused on the saved copy's word: when
        signed in and Google is reachable, the scanned Chromebook is read again
        from Google, and so is every other Chromebook with its asset ID (in
        Google now, and in the copy), and each goes into the copy. An asset ID
        changed in the Admin console since the copy was read - one of two
        Chromebooks that had the same one, say - then counts at once, without
        a full Refresh from Google. Returns @{ Device (as Google has it now,
        else as given); Many (the Chromebooks Google has with its asset ID, or
        $null when not asked); Live (whether Google answered) }.
    #>
    $out = @{ Device = $Device; Many = $null; Live = $false }
    if (-not $Device -or -not (Read-GoogleSignIn) -or (Test-GoogleUnreachable)) { return $out }
    try {
        # Assigned, not @(...): these return their list as one object.
        $hits = Find-GoogleDevice ([string]$Device.Serial)
        $hits = @($hits)
        if ($hits.Count -eq 1) { Set-GoogleCacheDevice $hits[0]; $out.Device = $hits[0] }
        $ga = "$($out.Device.AssetId)".Trim()
        if ($ga) {
            $same = Find-GoogleDeviceByAsset $ga -NoVariants
            $same = @($same)
            foreach ($h in $same) { Set-GoogleCacheDevice $h }
            $seen = @{}; foreach ($h in $same) { $seen[(ConvertTo-SerialKey $h.Serial)] = $true }
            # The copy's others with this asset ID that Google no longer lists
            # under it: read again by serial (a few at most).
            $ix = Get-WorkspaceIndex
            $k = ConvertTo-SerialKey $ga
            $copySame = if ($ix -and $ix.ByAsset.ContainsKey($k)) { @($ix.ByAsset[$k]) } else { @() }
            $stale = @($copySame | Where-Object { $_ -and -not $seen.ContainsKey((ConvertTo-SerialKey $_.Serial)) } | Select-Object -First 10)
            foreach ($o in $stale) {
                $r = Find-GoogleDevice ([string]$o.Serial)
                $r = @($r)
                if ($r.Count -eq 1) { Set-GoogleCacheDevice $r[0] }
            }
            $out.Many = $same
        }
        $out.Live = $true
    } catch { Register-GoogleFailure $_.Exception }
    return $out
}

function Get-StationDeviceCheck {
    # The same checks for a device the station has: Google's record from the
    # copy. A refusal from the copy is checked again in Google itself when
    # signed in, in case it was fixed since the copy was read.
    param([string]$AssetId, [string]$For = 'HandOut')
    $sn = if ($script:AssignedById.ContainsKey($AssetId)) { [string]$script:AssignedById[$AssetId] } else { '' }
    if (-not $sn) { return @{ Title = ''; Text = ''; Log = ''; Question = '' } }
    $ix = Get-WorkspaceIndex
    $k = ConvertTo-SerialKey $sn
    if (-not $ix -or -not $ix.BySerial.ContainsKey($k)) { return @{ Title = ''; Text = ''; Log = ''; Question = '' } }
    $dev = $ix.BySerial[$k]
    $c = Get-WorkspaceCheck -AssetId $AssetId -Device $dev -For $For
    if ($c.Title) {
        # Read again from Google: the device and any other with its asset ID.
        $u = Update-GoogleCopyForCheck $dev
        if ($u.Live) {
            $dev = $u.Device
            $c = Get-WorkspaceCheck -AssetId $AssetId -Device $dev -Many @($u.Many) -For $For
        }
    }
    if ($c.Log) { Add-GoogleException -Device $dev -StationAsset $AssetId -Issue $c.Log }
    return $c
}

function Add-WorkspaceDevice {
    # Adds a Chromebook from Google to the station: an Assigned row for its
    # asset ID and serial, noted where it came from. Nothing else is taken from
    # Google - in particular not who has it. Returns the asset ID.
    param($Device, [string]$Why = 'handed out')
    $a = "$($Device.AssetId)".Trim()
    $sn = Get-CleanSerial "$($Device.Serial)"
    if (-not $a -or -not $sn) { throw 'Google has no asset ID or serial for this Chromebook.' }
    if ($script:AssignedBySerial.ContainsKey($sn)) { return [string]$script:AssignedBySerial[$sn] }
    Add-LogLines $script:AssignPath @((Format-AssignmentRow $a $sn 'Assigned' "from Google Workspace ($("$($Device.OU)".Trim())), $Why"))
    Initialize-Data
    if ($lvPool) { $script:WorkspaceMemo = ''; Build-PoolView; Update-MatchLabel; Update-FreePointer; Update-Counters }
    return $a
}

# ---------------------------------------------------------------- scans

function Invoke-WorkspaceScan {
    <#
        Hand out or Check in, a value that is not a device of the station's.
        Returns $true when it was a Chromebook in Google (the banner says what
        happened), $false when Google doesn't know it either.
    #>
    param([string]$Value, [string]$For = 'HandOut')
    # Working on a type that isn't in Google (27-WorkType.ps1): a Chromebook
    # Google knows is the wrong type; anything else is not a device at all.
    if (${function:Test-WorkTypeGoogle} -and -not (Test-WorkTypeGoogle)) {
        $w = Find-WorkspaceDevice $Value
        if ($w -and -not $w.Error) {
            Set-Status 'WRONG DEVICE TYPE' "'$Value' is a Chromebook in Google Workspace; the station is working on $($script:WorkType). Nothing was done. To work on it, pick Chromebook in Working on (top row, right of Manage)." 'error'
            return $true
        }
        return $false
    }
    $w = Find-WorkspaceDevice $Value
    if (-not $w) {
        if (Test-UnknownStudent $Value) { return $true }
        $w = Find-WorkspaceDevice $Value -Live
    }
    if (-not $w) { return $false }
    if ($w.Error) {
        Set-Status 'NOT FOUND' "'$Value' is not a device of this station's, and Google could not be asked: $($w.Error) Nothing was done." 'error'
        return $true
    }
    if ($w.From -eq 'copy') {
        # The copy may be older than a change in the Admin console: read it
        # (and any other with its asset ID) again before adding it. Not
        # signed in, or Google not reachable: the copy, as before.
        $u = Update-GoogleCopyForCheck $w.Device
        if ($u.Live) { $w.Device = $u.Device; if ($null -ne $u.Many) { $w.Many = @($u.Many) } else { $w.Many = @($u.Device) } }
    }
    $g = $w.Device
    # Bulk return is checked as a check-in is.
    $c = Get-WorkspaceCheck -Device $g -Many $w.Many -For $(if ($For -eq 'BulkReturn') { 'CheckIn' } else { $For })
    if ($c.Title) {
        if ($c.Log) { Add-GoogleException -Device $g -Issue $c.Log }
        Set-Status $c.Title $c.Text 'error'
        return $true
    }
    $a = "$($g.AssetId)".Trim()
    $where = "in Google Workspace ($("$($g.OU)".Trim()))"
    if ($For -eq 'BulkReturn') {
        # A device from before the station, coming in: added, and a spare.
        try {
            $a = Add-WorkspaceDevice $g 'bulk return'
            $null = Set-DeviceCondition -AssetId $a -Status 'Spare' -Note 'added from Google Workspace in bulk return' -Added
        } catch { Set-Status 'NOT ADDED' "$($_.Exception.Message) Nothing was done." 'error'; return $true }
        if ($null -eq $script:BulkReturnCount) { $script:BulkReturnCount = 0 }
        $script:BulkReturnCount++
        Select-DeviceRow $a
        Set-Status 'ADDED AS A SPARE' "$a (serial $($g.Serial)) was $where, not at this station: it is added now, as a spare. Google is left as it is. Checked in this session: $($script:BulkReturnCount)." 'ok'
        return $true
    }
    if ($For -eq 'CheckIn') {
        if ($script:PendingDevice) { return $false }
        try { $a = Add-WorkspaceDevice $g 'checked in' }
        catch { Set-Status 'NOT ADDED' "$($_.Exception.Message) Nothing was done." 'error'; return $true }
        Select-DeviceRow $a
        Set-Status 'ADDED FROM GOOGLE' "$a (serial $($g.Serial)) was $where, not at this station: it is added now. It was not handed out here, so there is nothing to check in - it is available. Google is left as it is." 'warn'
        return $true
    }
    if (-not $script:PendingStudent) {
        Set-Status 'SCAN THE STUDENT FIRST' "$a (serial $($g.Serial)) is $where, not at this station yet. Scan the student's card first, then the device: it is added to the station as it is handed out." 'warn'
        return $true
    }
    if ($c.Question -and -not (Read-SwapAnswer $c.Question 'Device is in another OU')) {
        Set-Status 'NOT HANDED OUT' "$a stays where it is. Still holding $(Format-Student $script:PendingStudent) for their device." 'warn'
        return $true
    }
    try { $a = Add-WorkspaceDevice $g }
    catch { Set-Status 'NOT HANDED OUT' "$($_.Exception.Message) Nothing was done." 'error'; return $true }
    Select-DeviceRow $a
    Invoke-HandOutDevice $a -Prefix "Added $a from Google. "
    return $true
}

# ---------------------------------------------------------------- telling Google

$script:GooglePendingCache = $null

function Get-GooglePending {
    # The devices Google has not been told about yet: asset ID -> @{ AssetId;
    # Serial; Action; At; Error }. The last row for a device wins. Read again
    # only when the file changes (the list asks for every row). Not to be
    # changed by the caller.
    $p = $script:GooglePendingPath
    if (-not $p -or -not [IO.File]::Exists($p)) { return @{} }
    # The station's own writes clear the cache (Add-GooglePendingRow).
    $key = [IO.File]::GetLastWriteTimeUtc($p).Ticks
    if ($script:GooglePendingCache -and $script:GooglePendingCache.Key -eq $key) { return $script:GooglePendingCache.Items }
    $out = @{}
    foreach ($r in @(Import-CsvFile $p)) {
        $a = "$($r.AssetID)"
        if ("$($r.Result)" -eq 'pending') { $out[$a] = @{ AssetId = $a; Serial = "$($r.Serial)"; Action = "$($r.Action)"; At = "$($r.TimestampUtc)"; Error = "$($r.Error)" } }
        else { $out.Remove($a) }
    }
    $script:GooglePendingCache = @{ Key = $key; Items = $out }
    return $out
}

function Add-GooglePendingRow([string]$AssetId, [string]$Serial, [string]$Action, [string]$Result, [string]$Err = '') {
    if (-not $script:GooglePendingPath) { return }
    if (-not (Test-Path -LiteralPath $script:GooglePendingPath)) {
        Set-Content -LiteralPath $script:GooglePendingPath -Value 'TimestampUtc,AssetID,Serial,Action,Result,Error,Operator' -Encoding UTF8
    }
    $f = @([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $AssetId, $Serial, $Action, $Result, $Err, $script:OperatorName)
    Add-LogLines $script:GooglePendingPath @((($f | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ','))
    $script:GooglePendingCache = $null
}

# ---- the list's Google columns (Hand out and Check in)
#
# Google updated: when the station last sent a change to Google for the device
# (or found Google already matched), from google-changes.csv - or Waiting, on
# the retry list. Last sign-in and Last sync: from the saved copy of Google's
# list (Manage > Reports > Refresh from Google), so as old as that copy, and
# Google itself can lag a day or so behind the Chromebook.

$script:GoogleSentIndex = $null

function Get-GoogleSentIndex {
    # Asset ID -> @{ At; Kind = Sent | Matched }: the last one per device.
    # Read again only when google-changes.csv changes behind the station's back.
    $p = $script:GoogleChangesPath
    if (-not $p -or -not [IO.File]::Exists($p)) { return @{} }
    $key = [IO.File]::GetLastWriteTimeUtc($p).Ticks
    if ($script:GoogleSentIndex -and $script:GoogleSentIndex.Key -eq $key) { return $script:GoogleSentIndex.ByAsset }
    $by = @{}
    foreach ($r in @(Import-CsvFile $p)) {
        $a = "$($r.AssetID)"
        if (-not $a) { continue }
        $res = "$($r.Result)"
        if ($res -like 'sent*') { $by[$a] = @{ At = "$($r.TimestampUtc)"; Kind = 'Sent' } }
        elseif ($res -eq 'matched') { $by[$a] = @{ At = "$($r.TimestampUtc)"; Kind = 'Matched' } }
    }
    $script:GoogleSentIndex = @{ Key = $key; ByAsset = $by }
    return $by
}

function Format-ShortTime([string]$Utc) {
    # '2026-12-11T14:42:05Z' -> 'Dec 11 9:42 AM' on this PC's clock; '' if unreadable.
    $d = [DateTime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if (-not [DateTime]::TryParse("$Utc", [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$d)) { return '' }
    $l = $d.ToLocalTime()
    $fmt = if ($l.Year -eq [DateTime]::Now.Year) { 'MMM d h:mm tt' } else { 'yyyy-MM-dd h:mm tt' }
    return $l.ToString($fmt, [System.Globalization.CultureInfo]::InvariantCulture)
}

# While Build-PoolView fills the list: the retry list, the sent index and the
# saved copy, looked up once for all its rows ($null otherwise).
$script:GoogleRowCtx = $null

function Get-GoogleUpdatedText([string]$AssetId) {
    # The Google updated column for a station device.
    if (-not $AssetId) { return '' }
    $c = $script:GoogleRowCtx
    $p = if ($c) { $c.Pending } else { Get-GooglePending }
    if ($p.ContainsKey($AssetId)) { return "Waiting since $(Format-ShortTime $p[$AssetId].At)" }
    $s = if ($c) { $c.Sent } else { Get-GoogleSentIndex }
    if ($s.ContainsKey($AssetId)) { return "$($s[$AssetId].Kind) $(Format-ShortTime $s[$AssetId].At)" }
    return ''
}

function Get-GoogleCopyCells($Device) {
    # Last sign-in and Last sync for a device in the saved copy (or $null).
    if (-not $Device) { return @('', '') }
    return @([string]$Device.LastUser, $(if ("$($Device.LastSync)") { Format-ShortTime "$($Device.LastSync)" } else { '' }))
}

function Get-GoogleCopyBySerial([string]$Serial) {
    if (-not "$Serial".Trim()) { return $null }
    $ix = if ($script:GoogleRowCtx) { $script:GoogleRowCtx.Ix } else { Get-WorkspaceIndex }
    if (-not $ix) { return $null }
    $k = ConvertTo-SerialKey $Serial
    if ($ix.BySerial.ContainsKey($k)) { return $ix.BySerial[$k] }
    return $null
}

function Update-GoogleRows([string[]]$AssetIds) {
    # The list rows of devices Google was just told about.
    if (-not ${function:Update-RowContent}) { return }
    foreach ($a in @($AssetIds | Where-Object { $_ })) { try { Update-RowContent $a } catch { } }
}

function Get-GoogleSyncRows {
    # What a hand-out or check-in tells Google, from Update Google's own plan
    # (the station's records, never Google's): a hand-out sends what the plan
    # ticks (asset ID, location, user = student ID, OU); a check-in clears the
    # user and fills in an asset ID Google lacks, and - with
    # CheckInMovesToSchool - files the spare under its school (the school's
    # top-level OU and location, from device-places.csv).
    param([string]$AssetId, $Device, [string]$Kind)
    $plan = Get-GoogleUpdatePlan -AssetId $AssetId -Device $Device
    if ($Kind -eq 'CheckIn') {
        foreach ($r in $plan) {
            $keep = ($r.Field -eq 'User') -or ($r.Field -eq 'AssetId' -and -not "$($Device.AssetId)".Trim())
            if ($cfg.CheckInMovesToSchool -and ($r.Field -eq 'OU' -or $r.Field -eq 'Location')) { $keep = $true }
            # A loaner goes to the loaner OU (43-Loaners.ps1).
            if ($r.Field -eq 'OU' -and "$($cfg.LoanerOu)".Trim() -and ${function:Test-LoanerDevice} -and (Test-LoanerDevice $AssetId)) { $keep = $true }
            if (-not $keep) { $r.Send = $false }
        }
    }
    return ,$plan
}

function Invoke-StationGoogleSync {
    <#
        Tells Google about one hand-out (-Kind HandOut) or check-in (CheckIn).
        Never throws: when Google can't be told, the device goes on the retry
        list. Returns @{ Ok; Text } - Text for the banner.
    #>
    param([string]$AssetId, [string]$Kind, $Found = $null)
    if (${function:Test-OfficeMode} -and (Test-OfficeMode)) { return @{ Ok = $true; Text = '' } }
    # -Found: Google's devices with this serial, already looked up (the
    # background retry), so the serial is not searched twice.
    $sn = if ($script:AssignedById.ContainsKey($AssetId)) { [string]$script:AssignedById[$AssetId] } else { '' }
    $was = (Get-GooglePending).ContainsKey($AssetId)
    # An iPad, a Windows device or other hardware (25-DeviceTypes.ps1): Google
    # is not told, and nothing goes on the retry list. One left there from
    # before its type was set comes off it.
    if (${function:Test-DeviceUsesGoogle} -and -not (Test-DeviceUsesGoogle $AssetId)) {
        # An iPad or Mac: Jamf is told instead, with an update client (26-Jamf.ps1).
        if (${function:Invoke-StationJamfSync} -and (Get-JamfKind (Get-DeviceType $AssetId))) {
            if ($null -ne $Found -and "$($Found.Source)" -ne 'Jamf') { $Found = $null }
            return (Invoke-StationJamfSync -AssetId $AssetId -Kind $Kind -Found $Found)
        }
        if ($was) { try { Add-GooglePendingRow $AssetId $sn $Kind 'done' } catch { } }
        return @{ Ok = $true; Text = '' }
    }
    try {
        if (-not $sn) { throw "$AssetId has no serial at the station." }
        if (-not (Read-GoogleSignIn)) { throw 'Not signed in to Google (Manage > Google sign-in).' }
        if (-not (Test-GoogleCanWrite)) { throw 'The Google sign-in only allows look-ups: sign in again and allow changes to Chrome devices.' }
        if (Test-GoogleUnreachable) { throw (Get-GoogleUnreachableText) }
        $hits = if ($null -ne $Found) { @($Found) } else { Find-GoogleDevice $sn }
        $hits = @($hits)
        if (-not $hits.Count) { throw "Google has no Chromebook with serial $sn (not enrolled yet?)." }
        if ($hits.Count -gt 1) { throw "Google has $($hits.Count) Chromebooks with serial $sn." }
        $dev = $hits[0]
        try { Set-GoogleCacheDevice $dev } catch { }
        $rows = Get-GoogleSyncRows -AssetId $AssetId -Device $dev -Kind $Kind
        $send = @($rows | Where-Object { $_.Send -and $_.Known -and $_.Change })
        if ($send.Count) {
            $r = Invoke-GoogleUpdate -AssetId $AssetId -Device $dev -Rows $rows
            if ($r.Device) { try { Set-GoogleCacheDevice $r.Device } catch { } }
            if (-not $r.Ok) {
                $bad = @("$($r.Text)" -split "`r`n" | Where-Object { $_ -match '^(NOT |CHECK:)' }) -join ' '
                throw $(if ($bad) { $bad } else { 'Google did not take every change.' })
            }
        }
        if ($was) { Add-GooglePendingRow $AssetId $sn $Kind 'done' }
        if (-not $send.Count) {
            # Nothing to send: noted all the same, for the list's Google updated column.
            try { Write-GoogleChange -AssetId $AssetId -Device $dev -Row @{ Field = 'Match'; Now = ''; New = '' } -Result 'matched' } catch { }
            return @{ Ok = $true; Text = 'Google already matched.' }
        }
        $what = @(foreach ($x in $send) {
            switch ($x.Field) { 'OU' { "OU $(Format-OuName $x.New)" } 'User' { if ($x.New) { 'user' } else { 'user cleared' } } 'AssetId' { 'asset ID' } 'Location' { 'location' } }
        }) -join ', '
        return @{ Ok = $true; Text = "Google updated: $what." }
    } catch {
        Register-GoogleFailure $_.Exception
        $m = "$($_.Exception.Message)"
        try { Add-GooglePendingRow $AssetId $sn $Kind 'pending' $m } catch { $m += " (and the retry list could not be saved: $($_.Exception.Message))" }
        return @{ Ok = $false; Text = "GOOGLE NOT UPDATED: $m It is on the retry list (Manage > Reports)." }
    }
}

function Get-GoogleRetryKind([string]$AssetId) {
    # What a retry sends: a handed-out device its hand-out; one in a cart the
    # cart's place (location, slot label, OU); anything else a check-in.
    if ($script:IssuedByAsset.ContainsKey($AssetId)) { return 'HandOut' }
    if (${function:Get-DeviceCart} -and (Get-DeviceCart $AssetId)) { return 'Cart' }
    return 'CheckIn'
}

function Invoke-CartGoogleSync([string]$AssetId) {
    # A device just put in a cart: Google gets the cart's location, the slot
    # label as user (the student ID if handed out) and the cart's OU, when
    # Update Google is ticked. On failure it goes on the retry list. Returns
    # the text to show, '' when Update Google is off.
    if (-not $cfg.UpdateGoogleOnHandOut) {
        if ((Add-GoogleOffQueue @($AssetId) 'Cart') -gt 0) { return 'Update Google is off: noted, and sent once it is turned back on.' }
        return ''
    }
    $r = Invoke-StationGoogleSync -AssetId $AssetId -Kind 'Cart'
    if (${function:Update-GoogleRows}) { try { Update-GoogleRows @($AssetId) } catch { } }
    return $r.Text
}

function Invoke-GoogleAfterScan {
    # After a hand-out or check-in on the main screen: Google is told when
    # Update Google is ticked. Returns @{ Text; Warn } for the banner.
    param([string[]]$CheckedIn = @(), [string]$HandedOut = '')
    # Office mode can't change Google (no Admin access): nothing is sent or queued.
    if (${function:Test-OfficeMode} -and (Test-OfficeMode)) { return @{ Text = ''; Warn = $false } }
    if (-not $cfg.UpdateGoogleOnHandOut) {
        $n = (Add-GoogleOffQueue @($CheckedIn) 'CheckIn') + (Add-GoogleOffQueue @($HandedOut) 'HandOut')
        if ($n -gt 0) {
            if (${function:Update-Counters}) { Update-Counters }
            return @{ Text = ' Update Google is off: noted, and sent once it is turned back on.'; Warn = $false }
        }
        return @{ Text = ''; Warn = $false }
    }
    $lblStatus.Text = 'UPDATING GOOGLE...'
    try { $form.Refresh() } catch { }
    $parts = New-Object System.Collections.ArrayList
    $warn = $false
    foreach ($a in @($CheckedIn | Where-Object { $_ })) {
        $r = Invoke-StationGoogleSync -AssetId $a -Kind 'CheckIn'
        if (-not $r.Ok) { $warn = $true }
        [void]$parts.Add($(if ($HandedOut) { "$($a): $($r.Text)" } else { $r.Text }))
    }
    if ($HandedOut) {
        $r = Invoke-StationGoogleSync -AssetId $HandedOut -Kind 'HandOut'
        if (-not $r.Ok) { $warn = $true }
        [void]$parts.Add($r.Text)
    }
    # The footer counts the devices waiting for Google; the rows show when.
    if (${function:Update-Counters}) { Update-Counters }
    Update-GoogleRows (@($CheckedIn) + @($HandedOut))
    return @{ Text = (' ' + (@($parts) -join ' ')).TrimEnd(); Warn = $warn }
}

function Invoke-GooglePendingRetry {
    # Tries every device on the retry list again, with what the station says
    # now: handed out, or checked in. Returns one line per device.
    $lines = New-Object System.Collections.ArrayList
    $script:GoogleDownUntil = $null
    foreach ($p in @((Get-GooglePending).Values | Sort-Object { $_.AssetId })) {
        $a = $p.AssetId
        if (-not $script:AssignedById.ContainsKey($a)) {
            Add-GooglePendingRow $a $p.Serial $p.Action 'done' 'no longer at the station'
            [void]$lines.Add("$($a): no longer at the station - taken off the list.")
            continue
        }
        $kind = Get-GoogleRetryKind $a
        $r = Invoke-StationGoogleSync -AssetId $a -Kind $kind
        [void]$lines.Add("$($a): $($r.Text)")
        Update-GoogleRows @($a)
    }
    return @($lines)
}

# ---- the retry list, worked through by itself
#
# Most devices land on the retry list because they were handed out before
# they were enrolled: Google has no Chromebook with that serial yet. A timer
# (16-Menus.ps1) looks once a minute; every GoogleRetryMinutes, when the
# station is idle, a few waiting devices are looked up in Google (read-only).
# Only once Google has the device is the update sent - the same one a
# hand-out or check-in sends, from the station's records. A device still not
# in Google writes nothing, so the retry list does not grow.

$script:GoogleRetryRunAt = Get-Date
$script:GoogleRetryStartupDue = $false
$script:GoogleRetryStartupMax = 20
$script:GoogleRetryNext = @{}   # asset ID -> not looked up again before this
$script:LastScanAt = [DateTime]::MinValue

function Get-InputIdleSeconds {
    # Seconds since the mouse or keyboard was last used (anywhere on this PC).
    # -UiTest: $script:FakeInputIdle, or a long time (tests send no real input).
    if ($null -ne $script:FakeInputIdle) { return [double]$script:FakeInputIdle }
    if ($UiTest -or -not $script:NativeReady) { return 1e6 }
    try { return [AssetTagger.Native.Idle]::Seconds() } catch { return 1e6 }
}

function Test-StationIdle([switch]$IgnoreInput) {
    # Nothing half-done: no student or device waiting for its other half, no
    # scan in the last minute, nothing typed in the box, no other window open,
    # and (unless -IgnoreInput) no mouse or keyboard use in the last minute,
    # so background work never holds the window while someone is using it.
    $hold = [Math]::Max(1, [int]$cfg.StudentHoldSeconds)
    foreach ($p in @($script:PendingStudent, $script:PendingDevice)) {
        if ($p -and $p.At -and ((Get-Date) - $p.At).TotalSeconds -le $hold) { return $false }
    }
    if (((Get-Date) - $script:LastScanAt).TotalSeconds -lt 60) { return $false }
    if ($txtScan -and $txtScan.TextLength -gt 0) { return $false }
    foreach ($f in @([System.Windows.Forms.Application]::OpenForms)) { if ($f -ne $form -and $f.Visible) { return $false } }
    if (-not $IgnoreInput -and (Get-InputIdleSeconds) -lt 60) { return $false }
    return $true
}

function Invoke-GooglePendingAutoRetry {
    <#
        One background go at the retry list: at most -Max devices, those looked
        at longest ago first. Each is looked up by serial; one Google has gets
        its update (Invoke-StationGoogleSync). Needs Update Google ticked and a
        sign-in that allows changes. Unlike Retry Google updates it does not
        clear "Google could not be reached". Returns the devices Google was
        told about, or tried to be: @{ AssetId; Ok; Text }.
    #>
    param([int]$Max = 3, [int]$Seconds = 8)
    # -Seconds: no new device is started after that long, so the window (this
    # runs on its timer) is never held for long; the rest wait for the next go.
    $out = New-Object System.Collections.ArrayList
    if (-not $cfg.UpdateGoogleOnHandOut) { return @() }
    $stopAt = (Get-Date).AddSeconds([Math]::Max(1, $Seconds))
    $pend = Get-GooglePending
    if (-not $pend.Count) { return @() }
    $now = Get-Date
    # iPads and Macs waiting for Jamf first (26-Jamf.ps1): looked up in Jamf,
    # updated once Jamf has them. They don't need a Google sign-in.
    $jamfOk = [bool](${function:Test-JamfWriteReady} -and (Test-JamfWriteReady))
    $isJamf = { param($a) [bool](${function:Get-JamfKind} -and (Get-JamfKind (Get-DeviceType $a))) }
    $jdue = @($pend.Values | Where-Object { $jamfOk -and (& $isJamf $_.AssetId) -and (-not $script:GoogleRetryNext.ContainsKey($_.AssetId) -or $script:GoogleRetryNext[$_.AssetId] -le $now) } | Sort-Object { $_.AssetId })
    foreach ($p in @($jdue | Select-Object -First $Max)) {
        if ((Get-Date) -gt $stopAt) { break }
        $a = $p.AssetId
        $script:GoogleRetryNext[$a] = $now
        if (-not $script:AssignedById.ContainsKey($a)) { Add-GooglePendingRow $a $p.Serial $p.Action 'done' 'no longer at the station'; continue }
        $sn = [string]$script:AssignedById[$a]
        if (-not $sn) { continue }
        try { $jd = Find-JamfDevice -Serial $sn -Kind (Get-JamfKind (Get-DeviceType $a)) -Write } catch { break }
        if (-not $jd) { continue }
        $r = Invoke-StationJamfSync -AssetId $a -Kind (Get-GoogleRetryKind $a) -Found $jd
        if (-not $r.Ok) { $script:GoogleRetryNext[$a] = $now.AddHours(1) }
        [void]$out.Add(@{ AssetId = $a; Ok = [bool]$r.Ok; Text = [string]$r.Text })
        Update-GoogleRows @($a)
    }
    if (-not (Read-GoogleSignIn) -or -not (Test-GoogleCanWrite) -or (Test-GoogleUnreachable)) { return @($out) }
    $due = @($pend.Values | Where-Object { -not (& $isJamf $_.AssetId) -and -not $script:GoogleRetryNext.ContainsKey($_.AssetId) -or $script:GoogleRetryNext[$_.AssetId] -le $now } |
        Sort-Object { if ($script:GoogleRetryNext.ContainsKey($_.AssetId)) { $script:GoogleRetryNext[$_.AssetId].Ticks } else { 0 } }, { $_.AssetId })
    foreach ($p in @($due | Select-Object -First ([Math]::Max(0, $Max - $out.Count)))) {
        if ((Get-Date) -gt $stopAt) { break }
        $a = $p.AssetId
        $script:GoogleRetryNext[$a] = $now
        if (-not $script:AssignedById.ContainsKey($a)) {
            Add-GooglePendingRow $a $p.Serial $p.Action 'done' 'no longer at the station'
            continue
        }
        $sn = [string]$script:AssignedById[$a]
        if (-not $sn) { continue }
        # Assigned first: Find-GoogleDevice returns ,@() when there is none.
        try { $hits = Find-GoogleDevice $sn; $hits = @($hits) } catch { Register-GoogleFailure $_.Exception; break }
        # Not enrolled yet; or two with this serial, which Retry Google updates
        # (Manage > Reports) explains.
        if ($hits.Count -ne 1) { continue }
        $kind = Get-GoogleRetryKind $a
        $r = Invoke-StationGoogleSync -AssetId $a -Kind $kind -Found $hits
        # Google refused it: once an hour, not every few minutes, so the retry
        # list does not fill with the same error.
        if (-not $r.Ok) { $script:GoogleRetryNext[$a] = $now.AddHours(1) }
        [void]$out.Add(@{ AssetId = $a; Ok = [bool]$r.Ok; Text = [string]$r.Text })
        Update-GoogleRows @($a)
    }
    return @($out)
}

function Invoke-GoogleRetryTick {
    # The timer's minute: a go every GoogleRetryMinutes (0: off) when idle.
    # The banner says so only when it shows nothing else. Just after the
    # station opens ($script:GoogleRetryStartupDue, 16-Menus.ps1) the first
    # idle go doesn't wait for the interval and takes up to
    # $script:GoogleRetryStartupMax devices instead of 3.
    if ([int]$cfg.GoogleRetryMinutes -le 0) { return }
    $startup = [bool]$script:GoogleRetryStartupDue
    if (-not $startup -and ((Get-Date) - $script:GoogleRetryRunAt).TotalMinutes -lt [int]$cfg.GoogleRetryMinutes) { return }
    if (-not (Test-StationIdle)) { return }
    $script:GoogleRetryRunAt = Get-Date
    $script:GoogleRetryStartupDue = $false
    $done = @(Invoke-GooglePendingAutoRetry -Max $(if ($startup) { $script:GoogleRetryStartupMax } else { 3 }))
    if (-not $done.Count) { return }
    if (${function:Update-Counters}) { Update-Counters }
    $ok = @($done | Where-Object { $_.Ok })
    if ($ok.Count -and -not $script:ManageOn -and $pnlStatus.BackColor -eq $clrIdle) {
        $what = @($ok | ForEach-Object { "$($_.AssetId): $($_.Text)" }) -join ' '
        Set-Status 'CAUGHT UP' "$what It was on the retry list; the station sent it once the device showed up in Google or Jamf." 'idle'
    }
}

# ---- changes made while Update Google is off
#
# With QueueWhenGoogleOff, a hand-out, check-in or cart move made while Update
# Google is off goes on the retry list all the same, marked 'Update Google was
# off', so nothing is lost. Turning Update Google back on asks: send them (the
# next idle retry takes up to 20 at once, the rest a few at a time), or take
# them off the list (Manage > Update Google can still send them later).

$script:GoogleOffNote = 'Update Google was off'

function Add-GoogleOffQueue([string[]]$AssetIds, [string]$Kind) {
    # Returns how many went on the list. Devices neither Google nor Jamf hold
    # (Windows, other hardware) don't.
    if (-not $cfg.QueueWhenGoogleOff) { return 0 }
    $n = 0
    foreach ($a in @($AssetIds | Where-Object { $_ })) {
        if (-not $script:AssignedById.ContainsKey($a)) { continue }
        $g = (-not ${function:Test-DeviceUsesGoogle}) -or (Test-DeviceUsesGoogle $a)
        $j = [bool](${function:Get-JamfKind} -and (Get-JamfKind (Get-DeviceType $a)))
        if (-not $g -and -not $j) { continue }
        try { Add-GooglePendingRow $a ([string]$script:AssignedById[$a]) $Kind 'pending' $script:GoogleOffNote; $n++ } catch { }
    }
    return $n
}

function Get-GoogleOffQueue {
    return @((Get-GooglePending).Values | Where-Object { "$($_.Error)" -eq $script:GoogleOffNote })
}

function Read-GoogleOffChoice([int]$Count, $Owner = $form) {
    # Yes: send them. (Tests replace this.)
    $t = "$Count devices were handed out, checked in or moved while Update Google was off.`r`n`r`nSend them to Google (and Jamf) now?`r`n`r`nYes: they are sent in the background over the next few minutes.`r`nNo: they come off the retry list (Manage > Update Google can still send them)."
    $r = [System.Windows.Forms.MessageBox]::Show($Owner, $t, 'Update Google', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    return ($r -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Resolve-GoogleOffQueue($Owner = $form) {
    # Update Google was just turned on. Returns a sentence for the banner, or ''.
    $q = @(Get-GoogleOffQueue)
    if (-not $q.Count) { return '' }
    if (Read-GoogleOffChoice -Count $q.Count -Owner $Owner) {
        $script:GoogleRetryStartupDue = $true
        return "$($q.Count) devices changed while it was off are sent in the background over the next few minutes."
    }
    foreach ($p in $q) { try { Add-GooglePendingRow $p.AssetId $p.Serial $p.Action 'done' 'dropped: changed while Update Google was off' } catch { } }
    if (${function:Update-Counters}) { Update-Counters }
    return "The $($q.Count) devices changed while it was off came off the retry list."
}

function Set-GoogleUpdating([bool]$On) {
    # The Update Google box and its Setup menu item: saved in config.json.
    if ([bool]$cfg.UpdateGoogleOnHandOut -eq $On) { return }
    $cfg['UpdateGoogleOnHandOut'] = $On
    try { Save-Config } catch { }
}

# ---------------------------------------------------------------- reconciliation

function Get-ReconcileRows {
    <#
        The reconciliation report: Chromebooks with no asset ID in Google, those
        where Google and the station disagree on it, Workspace devices refused
        at a scan, and devices Google has not been told about yet.
    #>
    param($Cache)
    $out = New-Object System.Collections.ArrayList
    $row = {
        param($d, [string]$asset, [string]$issue)
        @{ AssetId = $asset; Serial = [string]$d.Serial; Status = [string]$d.Status; Model = [string]$d.Model; OU = [string]$d.OU
           Location = [string]$d.Location; User = [string]$d.User; LastSync = [string]$d.LastSync; UpdatesTo = [string]$d.AutoUpdateThrough; Issue = $issue }
    }
    $stationBySerial = @{}
    foreach ($a in @($script:AssignedById.Keys)) { $stationBySerial[(ConvertTo-SerialKey $script:AssignedById[$a])] = [string]$a }
    $devs = if ($Cache) { @($Cache.Devices | Where-Object { "$($_.Status)" -ne 'DEPROVISIONED' }) } else { @() }
    $inCopy = @{}
    $byAsset = @{}
    foreach ($d in $devs) {
        $inCopy[(ConvertTo-SerialKey $d.Serial)] = $true
        $k = ConvertTo-SerialKey $d.AssetId
        if ($k) { if (-not $byAsset.ContainsKey($k)) { $byAsset[$k] = 0 }; $byAsset[$k]++ }
    }
    foreach ($d in $devs) {
        $sk = ConvertTo-SerialKey $d.Serial
        $sa = $stationBySerial[$sk]
        $ga = "$($d.AssetId)".Trim()
        $iss = ''
        if (-not $ga) {
            $iss = if ($sa) { "No asset ID in Google; the station has $sa (Update Google sets it)." } else { 'No asset ID in Google, and not at this station.' }
        } elseif ($sa -and $ga -ne $sa) {
            $iss = "Google has asset ID $ga; the station has $sa on this serial."
        } elseif (-not $sa -and (Find-TaggedAssetId $ga)) {
            $t = Find-TaggedAssetId $ga
            $iss = "Google has asset ID $ga on this serial; the station has $t on serial $($script:AssignedById[$t])."
        } elseif ($byAsset[(ConvertTo-SerialKey $ga)] -gt 1) {
            $iss = "Google has asset ID $ga on $($byAsset[(ConvertTo-SerialKey $ga)]) Chromebooks."
        }
        if ($iss) { [void]$out.Add((& $row $d $(if ($sa) { $sa } else { $ga }) $iss)) }
    }
    # Refused at a scan, and not in the copy (the copy speaks for those in it).
    if ($script:GoogleExceptionsPath -and (Test-Path -LiteralPath $script:GoogleExceptionsPath)) {
        $last = @{}
        foreach ($e in @(Import-CsvFile $script:GoogleExceptionsPath)) { $last[(ConvertTo-SerialKey $e.Serial)] = $e }
        foreach ($k in @($last.Keys | Sort-Object)) {
            if ($inCopy.ContainsKey($k)) { continue }
            $e = $last[$k]
            $sa = $stationBySerial[$k]
            if ($sa -and "$($e.GoogleAssetId)".Trim() -eq $sa) { continue }
            $d = @{ Serial = $e.Serial; Status = $e.Status; OU = $e.OU }
            [void]$out.Add((& $row $d $(if ($sa) { $sa } else { "$($e.GoogleAssetId)" }) "$($e.Issue) (refused at a scan on $(Format-LocalTime $e.TimestampUtc))"))
        }
    }
    foreach ($p in @((Get-GooglePending).Values | Sort-Object { $_.AssetId })) {
        $what = if ($p.Action -eq 'CheckIn') { 'check-in' } else { 'hand-out' }
        $d = @{ Serial = $p.Serial }
        if ($Cache) { $hit = @($Cache.Devices | Where-Object { (ConvertTo-SerialKey $_.Serial) -eq (ConvertTo-SerialKey $p.Serial) } | Select-Object -First 1); if ($hit.Count) { $d = $hit[0] } }
        [void]$out.Add((& $row $d $p.AssetId "Google not updated after the $what on $(Format-LocalTime $p.At): $($p.Error)"))
    }
    return @($out)
}

if ($btnOus) { $btnOus.Text = Format-DistributionOus }
