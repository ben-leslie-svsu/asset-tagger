# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Changing iPads and Macs in Jamf Pro from the station. Not run on its own.
#
# Only inventory fields are ever sent (asset tag, username, building, room,
# PO number), with the update client: never an MDM command, never a delete.
# Every field sent (or refused) is a row in jamf-changes.csv.
#
#   Edit checked...      (iPads and Macs in Jamf) building, room or PO number
#                        for every checked device at once.
#   Fix asset tags...    (same window) the station's asset ID sent to Jamf,
#                        or Jamf's asset tag taken into the station.
#   Mark retired...      (same window) building set to the retired building
#                        (JamfRetiredBuilding, default Recycled), room and
#                        username cleared; Decommissioned at the station.
#   Update Jamf...       (Manage > Device, for an iPad or Mac) each field as
#                        Jamf has it beside what the station would set.
#   Update Jamf          (Manage > Batch) the same for every device listed.

function Get-JamfRetiredBuilding {
    $b = "$($cfg.JamfRetiredBuilding)".Trim()
    if ($b) { return $b }
    return 'Recycled'
}

function Send-JamfFields {
    <#
        Sends the rows marked Send for one device (by serial) in one PUT, and
        writes each to jamf-changes.csv. Returns @{ Ok; Sent; Text }; never
        throws for Jamf's answer (Text says why it failed).
    #>
    param([string]$Serial, [string]$Kind, $Rows, [string]$AssetId = '', [string]$JamfId = '')
    $send = @(@($Rows) | Where-Object { $_.Send })
    if (-not $send.Count) { return @{ Ok = $true; Sent = 0; Text = 'Nothing to send.' } }
    $dev = [pscustomobject]@{ Serial = $Serial; Kind = $Kind; Id = $JamfId }
    $path = if ($Kind -eq 'computer') { 'computers' } else { 'mobiledevices' }
    try {
        $s = Read-JamfSignIn
        if (-not $s) { throw 'Not signed in to Jamf (Setup > Jamf sign-in...).' }
        $null = Invoke-JamfRequest -Method 'Put' -Uri "$($s.Url)/JSSResource/$path/serialnumber/$([Uri]::EscapeDataString($Serial))" -Body (ConvertTo-JamfXml $send $Kind) -Token (Get-JamfToken -Write) -Xml
    } catch {
        $m = "$($_.Exception.Message)"
        foreach ($r in $send) { try { Write-JamfChange -AssetId $AssetId -Device $dev -Row $r -Result "failed: $m" } catch { } }
        return @{ Ok = $false; Sent = 0; Text = $m }
    }
    foreach ($r in $send) { try { Write-JamfChange -AssetId $AssetId -Device $dev -Row $r -Result 'sent' } catch { } }
    return @{ Ok = $true; Sent = $send.Count; Text = '' }
}

function Set-JamfCopyFields([string]$Serial, $Rows) {
    # The saved copy (jamf-devices.csv) is told what was just sent, so the
    # window shows it without reading Jamf again. The file keeps its date:
    # that is when the whole list was last read.
    $c = Read-JamfDeviceCopy
    if (-not $c) { return }
    $k = "$Serial".Trim().ToUpperInvariant()
    $hit = $false
    foreach ($d in @($c.Devices)) {
        if ("$($d.Serial)".Trim().ToUpperInvariant() -ne $k) { continue }
        foreach ($r in @(@($Rows) | Where-Object { $_.Send })) {
            if ($r.Field -in 'AssetTag', 'Building', 'Room', 'PoNumber') { $d.($r.Field) = [string]$r.New; $hit = $true }
        }
    }
    if (-not $hit) { return }
    $was = [IO.File]::GetLastWriteTimeUtc($script:JamfDevicesPath)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(($script:JamfDeviceColumns -join ','))
    foreach ($d in @($c.Devices)) { $lines.Add((($script:JamfDeviceColumns | ForEach-Object { ConvertTo-CsvField ([string]$d.$_) }) -join ',')) }
    Write-TextFileAtomic -Path $script:JamfDevicesPath -Lines @($lines)
    try { [IO.File]::SetLastWriteTimeUtc($script:JamfDevicesPath, $was) } catch { }
}

function Resolve-JamfBuildingName([string]$Name, $Buildings) {
    # The building as Jamf spells it. Throws when Jamf's buildings can't be
    # read or Jamf has no such building.
    $n = "$Name".Trim()
    if ($null -eq $Buildings) { throw "Jamf's buildings could not be read: the update client's API role needs Read Buildings." }
    $m = @(@($Buildings) | Where-Object { $_ -eq $n })
    if (-not $m.Count) { throw "Jamf has no building named '$n'. Add it in Jamf (Settings > Buildings), or pick one Jamf has." }
    return [string]$m[0]
}

function Format-JamfRowName($Row) {
    # One window row, for result lines: its asset ID (station's, else Jamf's) and serial.
    $a = if ($Row.AtsId) { $Row.AtsId } elseif ($Row.JamfTag) { $Row.JamfTag } else { '' }
    if ($a) { return "$a ($($Row.Serial))" }
    return "serial $($Row.Serial)"
}

function Invoke-JamfPlanItems {
    # Sends each plan item (@{ Row; Rows; AssetId }) and puts what was sent
    # into the saved copy. Returns @{ Done; Same; Failed (lines); Lines }.
    param($Items, [scriptblock]$Progress = $null)
    $done = New-Object System.Collections.ArrayList; $same = 0; $bad = New-Object System.Collections.ArrayList
    $i = 0; $n = @($Items).Count
    foreach ($it in @($Items)) {
        $i++
        $send = @(@($it.Rows) | Where-Object { $_.Send })
        if (-not $send.Count) { $same++; continue }
        if ($Progress) { & $Progress "Sending to Jamf: $i of $n..." }
        $r = Send-JamfFields -Serial $it.Row.Serial -Kind $it.Row.Kind -Rows $it.Rows -AssetId ([string]$it.AssetId) -JamfId ([string]$it.Row.JamfId)
        if ($r.Ok) { Set-JamfCopyFields $it.Row.Serial $it.Rows; [void]$done.Add($it) }
        else { [void]$bad.Add("FAILED  $(Format-JamfRowName $it.Row): $($r.Text)") }
    }
    return @{ Done = $done.ToArray(); Same = $same; Failed = $bad.ToArray() }
}

function Format-JamfEditResult([string]$Title, $Result, $Left) {
    $d = @($Result.Done).Count; $f = @($Result.Failed).Count
    $t = "$Title`: $d changed in Jamf"
    if ($Result.Same) { $t += ", $($Result.Same) already so" }
    if ($f) { $t += ", $f failed" }
    $t += '.'
    $more = @(@($Result.Failed) + @($Left))
    if ($more.Count) { $t += "`r`n" + ($more -join "`r`n") }
    return $t
}

# ---------------------------------------------------------------- Edit checked

function Get-JamfBulkPlan {
    <#
        Edit checked: for each checked device in Jamf, the fields to set.
        -Set: Field (Building, Room, PoNumber) -> value; '' clears it; a field
        not in -Set is left alone. Returns @{ Items; Left; Set }.
    #>
    param([object[]]$Rows, [hashtable]$Set, $Buildings = $null)
    $want = @{}
    foreach ($k in @($Set.Keys)) { if ($k -in 'Building', 'Room', 'PoNumber') { $want[$k] = "$($Set[$k])".Trim() } }
    if (-not $want.Count) { throw 'Tick at least one field to set.' }
    if ($want.ContainsKey('Building') -and $want.Building) { $want.Building = Resolve-JamfBuildingName $want.Building $Buildings }
    $labels = @{ Building = 'Building'; Room = 'Room'; PoNumber = 'PO number' }
    $items = New-Object System.Collections.ArrayList; $left = New-Object System.Collections.ArrayList
    foreach ($r in @($Rows)) {
        if ($r.StatusKey -eq 'NotInJamf') { [void]$left.Add("SKIPPED $(Format-JamfRowName $r): not in Jamf."); continue }
        $pr = New-Object System.Collections.ArrayList
        foreach ($f in 'Building', 'Room', 'PoNumber') {
            if (-not $want.ContainsKey($f)) { continue }
            $now = "$($r.$f)".Trim(); $new = $want[$f]
            # -cne: a change of case is a change.
            [void]$pr.Add((New-JamfPlanRow $f $labels[$f] $now $new ($now -cne $new) $(if ($now -ceq $new) { 'Already so.' } else { '' })))
        }
        [void]$items.Add(@{ Row = $r; Rows = $pr.ToArray(); AssetId = $r.AtsId })
    }
    return @{ Items = $items.ToArray(); Left = $left.ToArray(); Set = $want }
}

function Format-JamfBulkQuestion($Plan) {
    $n = @($Plan.Items).Count
    $ch = @(@($Plan.Items) | Where-Object { @(@($_.Rows) | Where-Object { $_.Send }).Count }).Count
    $what = foreach ($k in 'Building', 'Room', 'PoNumber') {
        if (-not $Plan.Set.ContainsKey($k)) { continue }
        $l = @{ Building = 'building'; Room = 'room'; PoNumber = 'PO number' }[$k]
        if ($Plan.Set[$k]) { "$l to $($Plan.Set[$k])" } else { "$l cleared" }
    }
    $q = "Set $(@($what) -join ', ') in Jamf for $ch of the $n checked device$(if ($n -ne 1) { 's' })?"
    if ($ch -lt $n) { $q += " ($($n - $ch) already so.)" }
    if (@($Plan.Left).Count) { $q += "`r`n`r`n$(@($Plan.Left).Count) not in Jamf: left alone." }
    return "$q`r`n`r`nEach change is written to jamf-changes.csv."
}

function New-JamfEditDialog([int]$Count, $Buildings) {
    # Edit checked: which fields to set and to what. Built, not shown.
    $dlg = New-SmallDialog 'Edit in Jamf' 460 250
    $lbl = Add-DialogControl $dlg 'Label' '' "Set for the $Count checked device$(if ($Count -ne 1) { 's' }). Tick each field to set; an empty box clears it." 14 12 432 36
    $cB = Add-DialogControl $dlg 'CheckBox' 'chkJeBuilding' 'Building' 14 58 100 22
    $vB = Add-DialogControl $dlg 'ComboBox' 'cboJeBuilding' '' 120 56 326 24
    $vB.DropDownStyle = 'DropDownList'
    [void]$vB.Items.Add('(clear it)')
    foreach ($b in @($Buildings)) { if ($b) { [void]$vB.Items.Add([string]$b) } }
    $cR = Add-DialogControl $dlg 'CheckBox' 'chkJeRoom' 'Room' 14 94 100 22
    $vR = Add-DialogControl $dlg 'TextBox' 'txtJeRoom' '' 120 92 326 24
    $cP = Add-DialogControl $dlg 'CheckBox' 'chkJePo' 'PO number' 14 130 100 22
    $vP = Add-DialogControl $dlg 'TextBox' 'txtJePo' '' 120 128 326 24
    if ($null -eq $Buildings) { $cB.Enabled = $false; $vB.Enabled = $false; $cB.Text = 'Building (needs Read Buildings)'; $cB.Width = 100 }
    $vB.Add_SelectedIndexChanged({ $script:JeUi.CheckB.Checked = $true })
    $vR.Add_TextChanged({ $script:JeUi.CheckR.Checked = $true })
    $vP.Add_TextChanged({ $script:JeUi.CheckP.Checked = $true })
    $ok = Add-DialogControl $dlg 'Button' 'btnJeOk' 'Next...' 236 200 100 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = Add-DialogControl $dlg 'Button' '' 'Cancel' 346 200 100 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $script:JeUi = @{ Dialog = $dlg; CheckB = $cB; Building = $vB; CheckR = $cR; Room = $vR; CheckP = $cP; Po = $vP; Ok = $ok }
    $script:JeUi.Values = {
        $u = $script:JeUi; $set = @{}
        if ($u.CheckB.Checked -and $u.Building.SelectedIndex -ge 0) { $set.Building = if ($u.Building.SelectedIndex -eq 0) { '' } else { [string]$u.Building.SelectedItem } }
        if ($u.CheckR.Checked) { $set.Room = $u.Room.Text }
        if ($u.CheckP.Checked) { $set.PoNumber = $u.Po.Text }
        return $set
    }
    return $script:JeUi
}

function Read-JamfEditValues([int]$Count, $Buildings, $Owner) {
    $u = New-JamfEditDialog $Count $Buildings
    $r = $u.Dialog.ShowDialog($Owner)
    $out = if ($r -eq [System.Windows.Forms.DialogResult]::OK) { & $u.Values } else { $null }
    $u.Dialog.Dispose(); $script:JeUi = $null
    return $out
}

# ---------------------------------------------------------------- Fix asset tags

function Get-JamfTagFixPlan {
    <#
        Fix asset tags, one way for every checked row:
          ToJamf  the station's asset ID sent to Jamf (rows tagged here whose
                  Jamf tag differs or is empty).
          ToAts   Jamf's asset tag taken into the station: the station's ID
                  on that serial is voided and Jamf's assigned instead. Not
                  for a device handed out or in a cart, or when Jamf's tag
                  is on another device here.
        Returns @{ Way; Items; Left }.
    #>
    param([object[]]$Rows, [string]$Way)
    $items = New-Object System.Collections.ArrayList; $left = New-Object System.Collections.ArrayList
    foreach ($r in @($Rows)) {
        $name = Format-JamfRowName $r
        if ($r.StatusKey -eq 'NotInJamf') { [void]$left.Add("SKIPPED $name`: not in Jamf."); continue }
        if (-not $r.AtsId) { [void]$left.Add("SKIPPED $name`: not tagged here$(if ($r.StatusKey -eq 'TagUsed') { " (Jamf's asset tag $($r.JamfTag) is on another device here: check its label)" })."); continue }
        if ($r.JamfTag -ceq $r.AtsId) { [void]$left.Add("SKIPPED $name`: already the same."); continue }
        if ($Way -eq 'ToJamf') {
            [void]$items.Add(@{ Row = $r; AssetId = $r.AtsId; Rows = @((New-JamfPlanRow 'AssetTag' 'Asset tag' $r.JamfTag $r.AtsId $true '')) })
            continue
        }
        # ToAts
        if (-not $r.JamfTag) { [void]$left.Add("SKIPPED $name`: Jamf has no asset tag to take."); continue }
        $why = ''
        if ($script:IssuedByAsset.ContainsKey($r.AtsId)) { $why = 'handed out at the station: check it in first' }
        elseif ((${function:Get-DeviceCart}) -and (Get-DeviceCart $r.AtsId)) { $why = 'in a cart: take it out first' }
        else {
            $other = Find-TaggedAssetId $r.JamfTag
            if ($other -and $other -ne $r.AtsId) { $why = "$($r.JamfTag) is on another device here (serial $($script:AssignedById[$other]))" }
        }
        if ($why) { [void]$left.Add("SKIPPED $name`: $why."); continue }
        [void]$items.Add(@{ Row = $r; AssetId = $r.AtsId; New = $r.JamfTag })
    }
    return @{ Way = $Way; Items = $items.ToArray(); Left = $left.ToArray() }
}

function Invoke-JamfTagFix {
    # Carries out a Get-JamfTagFixPlan. Returns the result text.
    param($Plan, [scriptblock]$Progress = $null)
    if ($Plan.Way -eq 'ToJamf') {
        $r = Invoke-JamfPlanItems -Items $Plan.Items -Progress $Progress
        return (Format-JamfEditResult 'Asset tags sent to Jamf' $r $Plan.Left)
    }
    $done = New-Object System.Collections.ArrayList; $bad = New-Object System.Collections.ArrayList
    foreach ($it in @($Plan.Items)) {
        $old = [string]$it.AssetId; $new = [string]$it.New; $sn = [string]$it.Row.Serial
        try {
            # The type goes with the serial (25-DeviceTypes.ps1), so it stays.
            Add-LogLines $script:AssignPath @(
                (Format-AssignmentRow $old $sn 'Void' "asset tag changed to $new to match Jamf Pro"),
                (Format-AssignmentRow $new $sn 'Assigned' "from Jamf Pro: was $old"))
            [void]$done.Add("$new ($sn): was $old")
        } catch { [void]$bad.Add("FAILED  $old ($sn): $($_.Exception.Message)") }
    }
    if ($done.Count) { Initialize-Data; try { Build-PoolView; Update-Counters } catch { } }
    $t = "Jamf's asset tags taken into the station: $($done.Count) changed$(if ($bad.Count) { ", $($bad.Count) failed" })."
    if ($done.Count) { $t += "`r`n" + (@($done) -join "`r`n") + "`r`nPrint new labels for them (Fix > Reprint a label...)." }
    $more = @(@($bad) + @($Plan.Left))
    if ($more.Count) { $t += "`r`n" + ($more -join "`r`n") }
    return $t
}

function Read-JamfTagFixWay($Owner) {
    # 'ToJamf', 'ToAts' or '' (cancelled).
    $dlg = New-SmallDialog 'Fix asset tags' 520 200
    $null = Add-DialogControl $dlg 'Label' '' "Which is right for the checked devices: the station's asset ID, or the asset tag Jamf has? Check the labels on the devices first." 14 12 492 52
    $a = Add-DialogControl $dlg 'Button' 'btnFixToJamf' "Station's ID to Jamf" 14 80 240 40
    $b = Add-DialogControl $dlg 'Button' 'btnFixToAts' "Jamf's tag to the station" 266 80 240 40
    $c = Add-DialogControl $dlg 'Button' '' 'Cancel' 406 150 100 32
    $a.DialogResult = [System.Windows.Forms.DialogResult]::Yes
    $b.DialogResult = [System.Windows.Forms.DialogResult]::No
    $c.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $c
    $r = $dlg.ShowDialog($Owner)
    $dlg.Dispose()
    if ($r -eq [System.Windows.Forms.DialogResult]::Yes) { return 'ToJamf' }
    if ($r -eq [System.Windows.Forms.DialogResult]::No) { return 'ToAts' }
    return ''
}

# ---------------------------------------------------------------- Mark retired

function Get-JamfRetirePlan {
    <#
        Mark retired: building set to the retired building, room and username
        cleared, for each checked device in Jamf. Returns @{ Items; Left;
        Building; HandedOut (asset IDs) }.
    #>
    param([object[]]$Rows, $Buildings = $null)
    $b = Resolve-JamfBuildingName (Get-JamfRetiredBuilding) $Buildings
    $items = New-Object System.Collections.ArrayList; $left = New-Object System.Collections.ArrayList; $out = New-Object System.Collections.ArrayList
    foreach ($r in @($Rows)) {
        if ($r.StatusKey -eq 'NotInJamf') { [void]$left.Add("SKIPPED $(Format-JamfRowName $r): not in Jamf."); continue }
        $pr = @(
            (New-JamfPlanRow 'Building' 'Building' $r.Building $b ($r.Building -cne $b) ''),
            (New-JamfPlanRow 'Room' 'Room' $r.Room '' ([bool]$r.Room) ''),
            # Jamf's username is never read: always cleared.
            (New-JamfPlanRow 'Username' 'Username' '' '' $true 'Cleared.'))
        if ($r.AtsId -and $script:IssuedByAsset.ContainsKey($r.AtsId)) { [void]$out.Add($r.AtsId) }
        [void]$items.Add(@{ Row = $r; AssetId = $r.AtsId; Rows = $pr })
    }
    return @{ Items = $items.ToArray(); Left = $left.ToArray(); Building = $b; HandedOut = $out.ToArray() }
}

function Invoke-JamfRetire {
    # Carries out a Get-JamfRetirePlan; -Decommission marks the station's
    # devices Decommissioned (not one still handed out). Returns the text.
    param($Plan, [string]$Comment, [bool]$Decommission = $true, [scriptblock]$Progress = $null)
    $c = ("$Comment".Trim() -replace '\s*\r?\n\s*', ' ')
    if (-not $c) { throw 'Type why they are being retired: it goes in each device''s record at the station.' }
    $r = Invoke-JamfPlanItems -Items $Plan.Items -Progress $Progress
    $t = Format-JamfEditResult "Marked retired in Jamf (building $($Plan.Building))" $r $Plan.Left
    if ($Decommission) {
        $res = @(@($r.Done) | Where-Object { $_.AssetId } | ForEach-Object { @{ Result = 'done'; Target = @{ Tagged = $true; AssetId = [string]$_.AssetId } } })
        if ($res.Count) {
            $d = Set-DecommissionedAfterDeprovision $res -Note "Retired (Jamf building $($Plan.Building)): $c"
            if ($d) { $t += "`r`n`r`n$d" }
        }
    }
    return $t
}

function Read-JamfRetireChoice([int]$Count, [string]$Building, [int]$HandedOut, $Owner) {
    # @{ Comment; Decommission }, or $null when cancelled.
    $dlg = New-SmallDialog 'Mark retired' 520 300
    $what = if ($Count -eq 1) { 'this device' } else { "these $Count devices" }
    $null = Add-DialogControl $dlg 'Label' '' "Mark $what retired? In Jamf the building becomes $Building and the room and username are cleared. Nothing is wiped or removed from Jamf, and no command is sent." 14 12 492 52
    $null = Add-DialogControl $dlg 'Label' '' 'Why (kept in the station''s records)' 14 70 492 20
    $tx = Add-DialogControl $dlg 'TextBox' 'txtRetireWhy' '' 14 92 492 60
    $tx.Multiline = $true
    $ck = Add-DialogControl $dlg 'CheckBox' 'chkRetireDecom' 'Mark them Decommissioned at the station' 14 162 492 22
    $ck.Checked = $true
    if ($HandedOut) { $null = Add-DialogControl $dlg 'Label' '' "$HandedOut of them $(if ($HandedOut -eq 1) { 'is' } else { 'are' }) handed out at the station: not marked there until checked in." 14 188 492 36 }
    $ok = Add-DialogControl $dlg 'Button' '' 'Mark retired' 296 250 110 32
    $cancel = Add-DialogControl $dlg 'Button' '' 'Cancel' 416 250 90 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK; $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $cancel
    $out = $null
    while ($dlg.ShowDialog($Owner) -eq [System.Windows.Forms.DialogResult]::OK) {
        if ("$($tx.Text)".Trim()) { $out = @{ Comment = "$($tx.Text)".Trim(); Decommission = $ck.Checked }; break }
        [void][System.Windows.Forms.MessageBox]::Show($dlg, 'Type why they are being retired.', 'Mark retired')
    }
    $dlg.Dispose()
    return $out
}

# ---------------------------------------------------------------- Manage > Update Jamf

function New-JamfUpdateDialog {
    <#
        The Update Jamf window for one iPad or Mac, built but not shown: each
        field as Jamf has it now beside what the station would set, ticked
        when it would be sent. A different asset tag in Jamf can be ticked to
        replace it. Nothing is sent until Send to Jamf.
    #>
    param([string]$AssetId, $Device)
    # Assigned, not @(...): it returns its list as one object.
    $bnames = Get-JamfBuildings
    $plan = Get-JamfUpdatePlan -AssetId $AssetId -Device $Device -Buildings $bnames
    $rows = @($plan)
    foreach ($r in $rows) {
        # Change: may be ticked. The username is never read from Jamf, so it can always be sent.
        $r.Change = [bool]($r.Send -or ($r.Field -eq 'AssetTag' -and $r.Now -and $r.Now -cne $r.New))
        if ($r.Field -eq 'AssetTag' -and $r.Change -and -not $r.Send) { $r.Note = "Jamf has $($r.Now). Tick it to replace it with the station's $($r.New) (check the label first)." }
    }
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Update Jamf'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(820, 440)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $head = Add-DialogControl $dlg 'Label' '' "Asset $AssetId - serial $($Device.Serial)$(if ($Device.Model) { " - $($Device.Model)" })`r`nTick what to change. Nothing is sent until you press Send to Jamf." 16 12 788 40
    $head.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $lv = Add-DialogControl $dlg 'ListView' 'lvJamfFields' '' 16 58 788 120
    $lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true; $lv.GridLines = $true
    $lv.HeaderStyle = 'Nonclickable'; $lv.MultiSelect = $false
    [void]$lv.Columns.Add('Field', 90); [void]$lv.Columns.Add('In Jamf now', 330); [void]$lv.Columns.Add('Station will set', 344)
    foreach ($r in $rows) {
        $now = if ($r.Field -eq 'Username') { '(not read)' } elseif ($r.Now) { $r.Now } else { '(none)' }
        $new = if ($r.New) { $r.New } else { '(clear it)' }
        $it = New-Object System.Windows.Forms.ListViewItem -ArgumentList (, [string[]]@($r.Label, $now, $new))
        $it.Checked = [bool]$r.Send
        $it.Tag = $r
        if (-not $r.Change) { $it.ForeColor = [System.Drawing.Color]::Gray }
        [void]$lv.Items.Add($it)
    }
    # Building and room by hand: for a device the station can't place (not in
    # a cart, never handed out or staged), or to correct what it would send.
    $null = Add-DialogControl $dlg 'Label' '' 'Building' 16 189 60 20
    $cboB = Add-DialogControl $dlg 'ComboBox' 'cboJamfBuilding' '' 78 186 270 24
    $cboB.DropDownStyle = 'DropDownList'
    [void]$cboB.Items.Add('(as above)'); [void]$cboB.Items.Add('(clear it)')
    foreach ($b in @($bnames)) { if ($b) { [void]$cboB.Items.Add([string]$b) } }
    $cboB.SelectedIndex = 0
    if ($null -eq $bnames) { $cboB.Enabled = $false; $cboB.Items[0] = '(needs Read Buildings in Jamf)'; $cboB.SelectedIndex = 0 }
    $null = Add-DialogControl $dlg 'Label' '' 'Room' 370 189 44 20
    $txtR = Add-DialogControl $dlg 'TextBox' 'txtJamfRoom' '' 416 186 200 24
    $info = Add-DialogControl $dlg 'TextBox' 'txtJamfInfo' '' 16 218 788 162
    $info.Multiline = $true; $info.ReadOnly = $true; $info.ScrollBars = 'Vertical'
    $info.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249)
    $info.Font = New-Object System.Drawing.Font('Consolas', 9)
    $notes = @($rows | Where-Object { $_.Note } | ForEach-Object { "$($_.Label): $($_.Note)" })
    $info.Text = ($notes + @('', 'Only the student ID goes to Jamf (as the username), never a name. Each change is written to jamf-changes.csv.')) -join "`r`n"
    $send = Add-DialogControl $dlg 'Button' 'btnJamfSend' 'Send to Jamf' 568 394 128 32
    $close = Add-DialogControl $dlg 'Button' '' 'Cancel' 708 394 96 32
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $close
    # Resizable: the notes take the extra height, the list the extra width.
    Set-DialogSizable $dlg $info -Split 0.7
    Enable-ListFill $lv -Fill 2
    $script:JamfUpd = @{ Dialog = $dlg; List = $lv; Info = $info; Send = $send; Close = $close; Rows = $rows; AssetId = $AssetId; Device = $Device; Result = $null
                         Building = $cboB; Room = $txtR; Orig = @{} }
    $script:JamfUpd.SetByHand = {
        # Building or Room typed or picked here: its row says so and is
        # ticked; put back as it was ('(as above)', or an empty room box).
        param([string]$Field, [string]$Label, [bool]$On, [string]$Value)
        $u = $script:JamfUpd
        $it = @($u.List.Items | Where-Object { $_.Tag.Field -eq $Field })[0]
        if (-not $u.Orig.ContainsKey($Field)) {
            $u.Orig[$Field] = if ($it) { @{ New = $it.Tag.New; Send = $it.Tag.Send; Change = $it.Tag.Change; Note = $it.Tag.Note } } else { $null }
        }
        if (-not $it) {
            if (-not $On) { return }
            $r = New-JamfPlanRow $Field $Label "$($u.Device.$Field)" '' $false ''
            $r.Change = $false
            $u.Rows = @($u.Rows) + @($r)
            $now = if ($r.Now) { $r.Now } else { '(none)' }
            $it = New-Object System.Windows.Forms.ListViewItem -ArgumentList (, [string[]]@($Label, $now, ''))
            $it.Tag = $r
            [void]$u.List.Items.Add($it)
        }
        $r = $it.Tag; $o = $u.Orig[$Field]
        if ($On) {
            $r.New = $Value.Trim(); $r.Change = $true; $r.Note = 'Set here.'
            $it.ForeColor = [System.Drawing.SystemColors]::WindowText
            $it.SubItems[2].Text = if ($r.New) { $r.New } else { '(clear it)' }
            $it.Checked = ($r.New -cne $r.Now)
        } elseif ($o) {
            $r.New = $o.New; $r.Change = $o.Change; $r.Note = $o.Note
            $it.SubItems[2].Text = if ($r.New) { $r.New } else { '(clear it)' }
            $it.ForeColor = if ($r.Change) { [System.Drawing.SystemColors]::WindowText } else { [System.Drawing.Color]::Gray }
            $it.Checked = [bool]$o.Send
        } else {
            # Added here and now not wanted: taken off the list.
            $it.Checked = $false
            $u.List.Items.Remove($it)
            $u.Rows = @($u.Rows | Where-Object { -not [object]::ReferenceEquals($_, $r) })
        }
        & $u.Sync
    }
    $script:JamfUpd.Sync = {
        $u = $script:JamfUpd
        foreach ($it in $u.List.Items) { $it.Tag.Send = [bool]($it.Checked -and $it.Tag.Change) }
        $u.Send.Enabled = (-not $u.Result) -and [bool](@($u.Rows | Where-Object { $_.Send }).Count)
    }
    $script:JamfUpd.DoSend = {
        $u = $script:JamfUpd
        & $u.Sync
        if (-not $u.Send.Enabled) { return }
        $u.Send.Enabled = $false; $u.List.Enabled = $false; $u.Building.Enabled = $false; $u.Room.Enabled = $false
        $u.Info.Text = 'Sending to Jamf...'
        [System.Windows.Forms.Application]::DoEvents()
        $r = Send-JamfFields -Serial $u.Device.Serial -Kind $u.Device.Kind -Rows $u.Rows -AssetId $u.AssetId -JamfId ([string]$u.Device.Id)
        if ($r.Ok) { Set-JamfCopyFields $u.Device.Serial $u.Rows }
        $what = @($u.Rows | Where-Object { $_.Send } | ForEach-Object { $_.Label }) -join ', '
        $u.Result = @{ Ok = $r.Ok; Text = $(if ($r.Ok) { "SENT TO JAMF: $what." } else { "NOTHING CHANGED IN JAMF`r`n`r`n$($r.Text)" }) }
        $u.Info.Text = $u.Result.Text
        $u.Close.Text = 'Close'
    }
    $lv.Add_ItemCheck({ param($s, $e) if (-not $s.Items[$e.Index].Tag.Change) { $e.NewValue = $e.CurrentValue } })
    $lv.Add_ItemChecked({ & $script:JamfUpd.Sync })
    $send.Add_Click({ & $script:JamfUpd.DoSend })
    $cboB.Add_SelectedIndexChanged({
        $c = $script:JamfUpd.Building
        if (-not $c.Enabled) { return }
        $v = if ($c.SelectedIndex -le 1) { '' } else { [string]$c.SelectedItem }
        & $script:JamfUpd.SetByHand 'Building' 'Building' ($c.SelectedIndex -ge 1) $v
    })
    $txtR.Add_TextChanged({
        $t = "$($script:JamfUpd.Room.Text)".Trim()
        & $script:JamfUpd.SetByHand 'Room' 'Room' ([bool]$t) $t
    })
    & $script:JamfUpd.Sync
    return $script:JamfUpd
}

function Invoke-JamfBulkStationUpdate {
    # Manage > Batch, Update Jamf: what the station is sure of (as at a
    # hand-out) for each iPad or Mac on the list. Returns @{ Results; Text }.
    param($Targets, [scriptblock]$Progress = $null)
    $res = New-Object System.Collections.ArrayList
    if (-not (Test-JamfWriteReady)) { throw 'No Jamf update client saved (Setup > Jamf sign-in...).' }
    $bld = Get-JamfBuildings
    $i = 0; $n = @($Targets).Count
    foreach ($t in @($Targets)) {
        $i++
        if ($Progress) { & $Progress "Updating Jamf: $i of $n..." }
        if (-not $t.Tagged) { [void]$res.Add((New-BatchResult $t 'skipped' 'Not tagged here.')); continue }
        $jk = Get-JamfKind (Get-DeviceType $t.AssetId)
        if (-not $jk) { [void]$res.Add((New-BatchResult $t 'skipped' "A $(Get-DeviceType $t.AssetId), not an iPad or Mac.")); continue }
        try {
            $dev = Find-JamfDevice -Serial $t.Serial -Kind $jk -Write
            if (-not $dev) { [void]$res.Add((New-BatchResult $t 'failed' 'Not in Jamf (not enrolled yet?).')); continue }
            $plan = Get-JamfUpdatePlan -AssetId $t.AssetId -Device $dev -Buildings $bld
            $rows = @($plan)
            $r = Send-JamfFields -Serial $t.Serial -Kind $dev.Kind -Rows $rows -AssetId $t.AssetId -JamfId ([string]$dev.Id)
            if (-not $r.Ok) { [void]$res.Add((New-BatchResult $t 'failed' $r.Text $dev)); continue }
            Set-JamfCopyFields $t.Serial $rows
            $what = @($rows | Where-Object { $_.Send } | ForEach-Object { $_.Label }) -join ', '
            $note = @($rows | Where-Object { -not $_.Send -and $_.Note -and $_.Note -notlike 'Already*' } | ForEach-Object { " $($_.Note)" }) -join ''
            [void]$res.Add((New-BatchResult $t 'done' "$what.$note" $dev))
        } catch { [void]$res.Add((New-BatchResult $t 'failed' "$($_.Exception.Message)")) }
    }
    return @{ Results = $res.ToArray(); Text = (Format-BatchResults 'Update Jamf' $res) }
}
