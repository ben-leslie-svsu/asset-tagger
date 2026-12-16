# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# SolarWinds Service Desk asset status, from the station's records. Not run
# on its own.
#
# What SolarWinds is told (Get-SolarWindsStatus):
#   handed out, in a cart, or a loaner out on loan   Operational
#   a spare, available, or a loaner in the pool      Spare
#   decommissioned (deprovisioned, recycled)         Disposed
#   lost (Mark lost or stolen..., Lost)              Lost
#   stolen                                           Stolen
#   in repair                                        nothing - unless it is a
#                                                    warranty repair shipped
#                                                    to a facility: In Repair
#   broken, not collected                            nothing
# Check-ins and hand-outs that are part of a repair (sent for repair, its
# loaner, swap back, back from repair) tell SolarWinds nothing, except for a
# warranty repair, and a device that can't be repaired (Disposed).
#
# The asset is found by serial number, else by Asset ID; one with more than
# one record, or none, is left alone. A record SolarWinds has as Duplicate,
# Hold or Replacement is never changed by the station. Only the status is
# sent - never a student's name, ID or email.
#
#   solarwinds-changes.csv  every status sent: TimestampUtc,AssetID,Serial,SolarWindsId,From,To,Result,Why,Operator
#   solarwinds-pending.csv  devices SolarWinds could not be told yet: AssetID,Serial,State (pending / done),TimestampUtc,Message

$script:SolarWindsChangesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'solarwinds-changes.csv'
$script:SolarWindsPendingPath = Join-Path (Split-Path -Parent $script:AssignPath) 'solarwinds-pending.csv'
$script:SolarWindsProtected = @('Duplicate', 'Hold', 'Replacement')
$script:SolarWindsQuiet = 0

function Get-SolarWindsStatus([string]$AssetId) {
    # @{ Status; Why } for a device tagged here. Status '' = SolarWinds is not
    # told anything for it as it is now.
    $a = "$AssetId".Trim()
    if (-not $a -or -not $script:AssignedById.ContainsKey($a)) { return @{ Status = ''; Why = 'Not tagged at this station.' } }
    $c = Get-DeviceCondition $a
    if ($c) {
        switch ($c.Status) {
            'Decommissioned' { return @{ Status = 'Disposed'; Why = 'Decommissioned at the station.' } }
            'Stolen' {
                if ("$($c.Note)" -like 'Lost:*') { return @{ Status = 'Lost'; Why = 'Marked lost at the station.' } }
                return @{ Status = 'Stolen'; Why = 'Marked stolen at the station.' }
            }
            'InRepair' {
                $r = if (${function:Get-OpenRepair}) { Get-OpenRepair $a } else { $null }
                if ($r -and $r.Warranty) { return @{ Status = 'In Repair'; Why = 'Warranty repair, shipped to a repair facility.' } }
                return @{ Status = ''; Why = 'In repair here: SolarWinds is only told about warranty repairs shipped out.' }
            }
            'Broken' { return @{ Status = ''; Why = 'Broken: SolarWinds is not told.' } }
            'NotCollected' { return @{ Status = ''; Why = 'Not collected yet: SolarWinds is not told.' } }
        }
    }
    if ($script:IssuedByAsset.ContainsKey($a)) { return @{ Status = 'Operational'; Why = 'Handed out.' } }
    if (${function:Test-LoanerDevice} -and (Test-LoanerDevice $a)) {
        if (Get-DeviceLoan $a) { return @{ Status = 'Operational'; Why = 'A loaner, out on loan.' } }
        return @{ Status = 'Spare'; Why = 'A loaner, in the pool.' }
    }
    if ($script:CartByAsset -and $script:CartByAsset.ContainsKey($a)) { return @{ Status = 'Operational'; Why = 'In a cart.' } }
    return @{ Status = 'Spare'; Why = 'Available at the station (a spare).' }
}

function ConvertTo-SolarWindsAsset($Rec) {
    if (-not $Rec) { return $null }
    return @{ Id = [string]$Rec.id; Name = [string]$Rec.name; AssetId = [string]$Rec.asset_id; Serial = [string]$Rec.serial_number
              Status = [string]$Rec.status.name; Type = [string]$Rec.asset_type.name; Model = [string]$Rec.model }
}

function Find-SolarWindsAsset {
    # @{ Asset; Problem; By }: the one record with this serial, else with this
    # Asset ID. Asset $null and a Problem when there is none, or more than one.
    param([string]$Serial = '', [string]$AssetId = '')
    $sn = "$Serial".Trim(); $a = "$AssetId".Trim()
    if ($sn) {
        $hits = @(@(Invoke-SolarWindsRequest -Method 'Get' -Path "/other_assets.json?serial_number=$([Uri]::EscapeDataString($sn))") | ForEach-Object { $_ } |
                  Where-Object { $_ -and "$($_.serial_number)".Trim() -eq $sn })
        if ($hits.Count -eq 1) { return @{ Asset = (ConvertTo-SolarWindsAsset $hits[0]); Problem = ''; By = 'serial' } }
        if ($hits.Count -gt 1) { return @{ Asset = $null; Problem = "SolarWinds has $($hits.Count) assets with serial $sn."; By = '' } }
    }
    if ($a) {
        $hits = @(@(Invoke-SolarWindsRequest -Method 'Get' -Path "/other_assets.json?asset_id=$([Uri]::EscapeDataString($a))") | ForEach-Object { $_ } |
                  Where-Object { $_ -and "$($_.asset_id)".Trim() -eq $a })
        if ($hits.Count -eq 1) { return @{ Asset = (ConvertTo-SolarWindsAsset $hits[0]); Problem = ''; By = 'asset ID' } }
        if ($hits.Count -gt 1) { return @{ Asset = $null; Problem = "SolarWinds has $($hits.Count) assets with Asset ID $a."; By = '' } }
    }
    $what = @(); if ($sn) { $what += "serial $sn" }; if ($a) { $what += "Asset ID $a" }
    return @{ Asset = $null; Problem = "Not in SolarWinds ($($what -join ' or '))."; By = '' }
}

function Write-SolarWindsChange {
    param([string]$AssetId, [string]$Serial, $Asset, [string]$To, [string]$Result, [string]$Why)
    if (-not (Test-Path -LiteralPath $script:SolarWindsChangesPath)) { Set-Content -LiteralPath $script:SolarWindsChangesPath -Value 'TimestampUtc,AssetID,Serial,SolarWindsId,From,To,Result,Why,Operator' -Encoding UTF8 }
    $f = @([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $AssetId, $Serial,
           $(if ($Asset) { $Asset.Id } else { '' }), $(if ($Asset) { $Asset.Status } else { '' }), $To, $Result, $Why, $env:USERNAME)
    Add-LogLines $script:SolarWindsChangesPath @((($f | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
}

function Set-SolarWindsAssetStatus {
    # Sends one status. Returns the asset as SolarWinds has it afterwards;
    # throws when SolarWinds refuses or doesn't take it.
    param($Asset, [string]$Status)
    $body = @{ other_asset = @{ status = @{ name = $Status } } }
    $r = Invoke-SolarWindsRequest -Method 'Put' -Path "/other_assets/$($Asset.Id).json" -Body $body
    $after = ConvertTo-SolarWindsAsset $r
    if (-not $after -or $after.Status -ne $Status) { throw "SolarWinds answered, but its status is $(if ($after -and $after.Status) { "'$($after.Status)'" } else { 'not shown' }), not '$Status'." }
    return $after
}

function Get-SolarWindsPlanRow {
    # What would happen to one device: @{ Input; AssetId; Serial; Tagged;
    # Asset; Now; New; Why; Send; Note }. -Status: send this one instead of
    # the station's (Disposed, for recycled devices). Reads SolarWinds only.
    param([string]$Value, [string]$Status = '')
    $v = "$Value".Trim()
    $t = Resolve-ManageTarget $v
    $row = @{ Input = $v; AssetId = [string]$t.AssetId; Serial = [string]$t.Serial; Tagged = [bool]$t.Tagged; Asset = $null; Now = ''; New = ''; Why = ''; Send = $false; Note = '' }
    if ($Status) { $row.New = $Status; $row.Why = $(if ($Status -eq 'Disposed') { 'Recycled.' } else { "Set to $Status." }) }
    elseif ($t.Tagged) { $s = Get-SolarWindsStatus $t.AssetId; $row.New = $s.Status; $row.Why = $s.Why }
    else { $row.Why = 'Not tagged at this station: pick Disposed (recycled) to change it.' }
    # Not tagged here: the scan is a serial, or an asset ID SolarWinds may know.
    $sn = $row.Serial; $aid = $row.AssetId
    if (-not $t.Tagged) { if ($v -match '^\d{1,8}$') { $aid = $v; $sn = '' } else { $sn = Get-CleanSerial $v } }
    try { $f = Find-SolarWindsAsset -Serial $sn -AssetId $aid } catch { $row.Note = "$($_.Exception.Message)"; return $row }
    if (-not $f.Asset) { $row.Note = $f.Problem; return $row }
    $row.Asset = $f.Asset; $row.Now = $f.Asset.Status
    if (-not $row.AssetId) { $row.AssetId = $f.Asset.AssetId }
    if (-not $row.Serial) { $row.Serial = $f.Asset.Serial }
    if (-not $row.New) { $row.Note = $row.Why }
    elseif ($row.Now -eq $row.New) { $row.Note = 'Already the same in SolarWinds.' }
    elseif ($row.Now -in $script:SolarWindsProtected) { $row.Note = "SolarWinds has it as $($row.Now): the station doesn't change that." }
    else { $row.Send = $true; $row.Note = "Found by $($f.By)." }
    return $row
}

function Invoke-SolarWindsPlanRow($Row) {
    # Sends a row Get-SolarWindsPlanRow marked Send. Returns @{ Ok; Text }.
    try {
        $after = Set-SolarWindsAssetStatus -Asset $Row.Asset -Status $Row.New
        Write-SolarWindsChange -AssetId $Row.AssetId -Serial $Row.Serial -Asset $Row.Asset -To $Row.New -Result 'sent' -Why $Row.Why
        $Row.Now = $after.Status; $Row.Send = $false; $Row.Note = "Updated: $($Row.Asset.Status) -> $($after.Status)."
        return @{ Ok = $true; Text = $Row.Note }
    } catch {
        $m = "$($_.Exception.Message)"
        try { Write-SolarWindsChange -AssetId $Row.AssetId -Serial $Row.Serial -Asset $Row.Asset -To $Row.New -Result "failed: $m" -Why $Row.Why } catch { }
        $Row.Note = "NOT UPDATED: $m"
        return @{ Ok = $false; Text = $m }
    }
}

# ---------------------------------------------------------------- with each change at the station

function Test-SolarWindsUpdating {
    return ([bool]$cfg.UpdateSolarWinds -and $script:SolarWindsQuiet -le 0 -and (Test-SolarWindsReady))
}

function Get-SolarWindsPending {
    # AssetID -> @{ Serial; At; Message } for devices still waiting.
    $p = @{}
    if (-not (Test-Path -LiteralPath $script:SolarWindsPendingPath)) { return $p }
    foreach ($r in @(Import-CsvFile $script:SolarWindsPendingPath)) {
        $a = "$($r.AssetID)".Trim()
        if (-not $a) { continue }
        if ("$($r.State)" -eq 'pending') { $p[$a] = @{ Serial = "$($r.Serial)"; At = "$($r.TimestampUtc)"; Message = "$($r.Message)" } } else { $p.Remove($a) | Out-Null }
    }
    return $p
}

function Add-SolarWindsPendingRow([string]$AssetId, [string]$Serial, [string]$State, [string]$Message = '') {
    if (-not (Test-Path -LiteralPath $script:SolarWindsPendingPath)) { Set-Content -LiteralPath $script:SolarWindsPendingPath -Value 'AssetID,Serial,State,TimestampUtc,Message' -Encoding UTF8 }
    $f = @($AssetId, $Serial, $State, [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $Message)
    Add-LogLines $script:SolarWindsPendingPath @((($f | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
}

function Sync-SolarWindsDevice([string]$AssetId) {
    # Tells SolarWinds the device's status now. Never throws. Returns text for
    # the banner ('' when nothing was needed). On failure it goes on the
    # waiting list (SolarWinds sign-in > Send waiting).
    $a = "$AssetId".Trim()
    $sn = if ($script:AssignedById.ContainsKey($a)) { [string]$script:AssignedById[$a] } else { '' }
    $was = (Get-SolarWindsPending).ContainsKey($a)
    try {
        $s = Get-SolarWindsStatus $a
        if (-not $s.Status) { if ($was) { Add-SolarWindsPendingRow $a $sn 'done' 'nothing to send now' }; return '' }
        $row = Get-SolarWindsPlanRow -Value $a
        if (-not $row.Asset) {
            if ($was) { Add-SolarWindsPendingRow $a $sn 'done' $row.Note }
            # Not in SolarWinds, or a look-up that failed: only the second is retried.
            if ($row.Note -like 'Not in SolarWinds*' -or $row.Note -like 'SolarWinds has * assets*') { return " SolarWinds: $($row.Note)" }
            throw $row.Note
        }
        if (-not $row.Send) { if ($was) { Add-SolarWindsPendingRow $a $sn 'done' $row.Note }; return $(if ($row.Note -like 'Already*') { '' } else { " SolarWinds: $($row.Note)" }) }
        $r = Invoke-SolarWindsPlanRow $row
        if (-not $r.Ok) { throw $r.Text }
        if ($was) { Add-SolarWindsPendingRow $a $sn 'done' }
        return " SolarWinds: $($row.New)."
    } catch {
        $m = "$($_.Exception.Message)"
        try { Add-SolarWindsPendingRow $a $sn 'pending' $m } catch { }
        return " SOLARWINDS NOT UPDATED: $m (it is on the waiting list: Setup > SolarWinds sign-in)."
    }
}

function Request-SolarWindsSync([string[]]$AssetIds) {
    # After a change at the station: SolarWinds is told, when Update
    # SolarWinds is on, the station is signed in, and it isn't part of a
    # repair. Returns banner text ('' when nothing was said).
    if (-not (Test-SolarWindsUpdating)) { return '' }
    $out = @(foreach ($a in @($AssetIds | Where-Object { "$_".Trim() } | Select-Object -Unique)) { Sync-SolarWindsDevice $a })
    return (($out | Where-Object { $_ }) -join '')
}

function Add-SolarWindsBannerText([string]$Text) {
    # Adds what SolarWinds said to the banner's second line.
    if (-not $Text -or -not $lblStatusSub) { return }
    try { $lblStatusSub.Text = "$($lblStatusSub.Text)$Text" } catch { }
}

function Invoke-SolarWindsPendingRetry {
    # Every device on the waiting list, again. Returns one line per device.
    $lines = New-Object System.Collections.ArrayList
    foreach ($a in @((Get-SolarWindsPending).Keys | Sort-Object)) {
        $t = Sync-SolarWindsDevice $a
        [void]$lines.Add("$($a):$(if ($t) { $t } else { ' nothing to send.' })")
    }
    return @($lines)
}

function Invoke-SolarWindsQuietly([scriptblock]$Do) {
    # Runs a repair step without telling SolarWinds.
    $script:SolarWindsQuiet++
    try { return (& $Do) } finally { $script:SolarWindsQuiet-- }
}

# ---------------------------------------------------------------- the window

function Show-SolarWindsWindow {
    # Check a list of devices against SolarWinds and update the ticked ones.
    # -Lines: devices to start with. -Disposed: recycled (Disposed) instead of
    # the station's status. -Test: built, never shown.
    param($Owner = $null, [string[]]$Lines = @(), [switch]$Disposed, [scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'SolarWinds: check and update asset status'; $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(1000, 640); $dlg.MinimumSize = New-Object System.Drawing.Size(820, 480)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $u = @{ Form = $dlg; Rows = (New-Object System.Collections.ArrayList) }
    $null = Add-DialogControl $dlg 'Label' '' 'Scan or paste asset tags or serials (any mix, one a line, Enter adds them). Check SolarWinds only reads; Update ticked changes the status of the ticked ones.' 12 10 976 34
    $u.Scan = Add-DialogControl $dlg 'TextBox' 'txtSwScan' '' 12 48 300 70
    $u.Scan.Multiline = $true; $u.Scan.AcceptsReturn = $false; $u.Scan.ScrollBars = 'Vertical'
    $u.AddBtn = Add-DialogControl $dlg 'Button' 'btnSwAdd' 'Add' 320 48 80 28
    $u.Every = Add-DialogControl $dlg 'Button' 'btnSwEvery' 'Every station device' 320 82 160 28
    $null = Add-DialogControl $dlg 'Label' '' 'Set them to' 500 52 80 20
    $u.Mode = Add-DialogControl $dlg 'ComboBox' 'cboSwMode' '' 580 48 300 24
    $u.Mode.DropDownStyle = 'DropDownList'
    [void]$u.Mode.Items.Add('What the station says (Operational, Spare, ...)')
    [void]$u.Mode.Items.Add('Disposed (recycled)')
    $u.Mode.SelectedIndex = $(if ($Disposed) { 1 } else { 0 })
    $u.Check = Add-DialogControl $dlg 'Button' 'btnSwCheck' 'Check SolarWinds' 580 82 140 28
    $u.Clear = Add-DialogControl $dlg 'Button' 'btnSwClear' 'Clear list' 726 82 90 28
    $u.List = Add-DialogControl $dlg 'ListView' 'lvSolarWinds' '' 12 126 976 420
    $u.List.View = 'Details'; $u.List.FullRowSelect = $true; $u.List.CheckBoxes = $true; $u.List.HideSelection = $false
    foreach ($c in @(@('Scanned', 140), @('Asset ID', 80), @('Serial', 150), @('SolarWinds now', 110), @('Will be', 100), @('Why', 220), @('Note', 260))) { [void]$u.List.Columns.Add($c[0], $c[1]) }
    $u.Say = Add-DialogControl $dlg 'Label' 'lblSwSay' '' 12 552 976 40
    $u.Send = Add-DialogControl $dlg 'Button' 'btnSwSend' 'Update ticked' 12 598 130 30
    $u.Close = Add-DialogControl $dlg 'Button' 'btnSwClose' 'Close' 888 598 100 30
    $u.Close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $u.Close
    $u.List.Anchor = 'Top,Bottom,Left,Right'; $u.Say.Anchor = 'Bottom,Left,Right'; $u.Send.Anchor = 'Bottom,Left'; $u.Close.Anchor = 'Bottom,Right'
    $dlg.Tag = $u

    $u.Tell = { param($u, [string]$Text) $u.Say.Text = $Text; try { $u.Say.Refresh() } catch { } }
    $u.Fill = {
        param($u)
        $u.List.BeginUpdate(); $u.List.Items.Clear()
        foreach ($r in $u.Rows) {
            $it = New-Object System.Windows.Forms.ListViewItem([string]$r.Input)
            foreach ($v in @($r.AssetId, $r.Serial, $r.Now, $r.New, $r.Why, $r.Note)) { [void]$it.SubItems.Add([string]$v) }
            $it.Tag = $r
            $it.Checked = [bool]$r.Send
            if ($r.Note -like 'NOT UPDATED*') { $it.ForeColor = [System.Drawing.Color]::Firebrick }
            elseif (-not $r.Send -and $r.Checked) { $it.ForeColor = [System.Drawing.Color]::Gray }
            [void]$u.List.Items.Add($it)
        }
        $u.List.EndUpdate()
    }
    $u.DoAdd = {
        param($u, [string[]]$Values)
        $seen = @{}; foreach ($r in $u.Rows) { $seen[$r.Input.ToUpperInvariant()] = $true }
        $n = 0
        foreach ($v in @($Values | ForEach-Object { "$_" -split "`r?`n" } | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
            if ($seen.ContainsKey($v.ToUpperInvariant())) { continue }
            $seen[$v.ToUpperInvariant()] = $true
            $t = Resolve-ManageTarget $v
            [void]$u.Rows.Add(@{ Input = $v; AssetId = [string]$t.AssetId; Serial = [string]$t.Serial; Asset = $null; Now = ''; New = ''; Why = ''; Send = $false; Note = 'Not checked yet.'; Checked = $false })
            $n++
        }
        & $u.Fill $u
        & $u.Tell $u "$n added; $($u.Rows.Count) in the list. Click Check SolarWinds."
    }
    $u.DoCheck = {
        param($u)
        if (-not (Test-SolarWindsReady)) { & $u.Tell $u 'Not signed in to SolarWinds: Setup > SolarWinds sign-in...'; return }
        $status = if ($u.Mode.SelectedIndex -eq 1) { 'Disposed' } else { '' }
        $i = 0
        for ($k = 0; $k -lt $u.Rows.Count; $k++) {
            $i++
            & $u.Tell $u "Reading $i of $($u.Rows.Count) from SolarWinds..."
            $r = Get-SolarWindsPlanRow -Value $u.Rows[$k].Input -Status $status
            $r.Checked = $true
            $u.Rows[$k] = $r
        }
        & $u.Fill $u
        $go = @($u.Rows | Where-Object { $_.Send }).Count
        $miss = @($u.Rows | Where-Object { -not $_.Asset }).Count
        & $u.Tell $u "Checked $($u.Rows.Count): $go to update (ticked), $miss not found in SolarWinds or not readable, the rest already right or left alone. Nothing was changed."
    }
    $u.DoSend = {
        param($u, [switch]$Yes)
        $todo = @(foreach ($it in $u.List.Items) { if ($it.Checked -and $it.Tag.Asset -and $it.Tag.New -and $it.Tag.Now -ne $it.Tag.New -and $it.Tag.Now -notin $script:SolarWindsProtected) { $it.Tag } })
        if (-not $todo.Count) { & $u.Tell $u 'Nothing ticked to update. Check SolarWinds first.'; return }
        if (-not $Yes -and -not $script:UiTest) {
            $by = ($todo | Group-Object { $_.New } | ForEach-Object { "$($_.Count) to $($_.Name)" }) -join ', '
            $ans = [System.Windows.Forms.MessageBox]::Show($u.Form, "Change the status of $($todo.Count) assets in SolarWinds: $by?", 'Update SolarWinds', 'YesNo', 'Question')
            if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        }
        $ok = 0; $bad = 0; $i = 0
        foreach ($r in $todo) {
            $i++
            & $u.Tell $u "Updating $i of $($todo.Count)..."
            if ((Invoke-SolarWindsPlanRow $r).Ok) { $ok++ } else { $bad++ }
        }
        & $u.Fill $u
        & $u.Tell $u "Updated $ok in SolarWinds$(if ($bad) { "; $bad NOT updated (red: see Note)" }). Every change is in data\solarwinds-changes.csv."
    }
    $u.AddBtn.Add_Click({ $x = $this.FindForm().Tag; & $x.DoAdd $x @($x.Scan.Text); $x.Scan.Clear() })
    $u.Scan.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; $x = $s.FindForm().Tag; & $x.DoAdd $x @($s.Text); $s.Clear() } })
    $u.Every.Add_Click({ $x = $this.FindForm().Tag; & $x.DoAdd $x @($script:AssignedById.Keys | Sort-Object) })
    $u.Check.Add_Click({ $x = $this.FindForm().Tag; & $x.DoCheck $x })
    $u.Clear.Add_Click({ $x = $this.FindForm().Tag; $x.Rows.Clear(); & $x.Fill $x; & $x.Tell $x '' })
    $u.Send.Add_Click({ $x = $this.FindForm().Tag; & $x.DoSend $x })
    $u.Mode.Add_SelectedIndexChanged({ $x = $this.FindForm().Tag; foreach ($r in $x.Rows) { $r.Send = $false; $r.Note = 'Not checked yet.'; $r.Checked = $false }; & $x.Fill $x; & $x.Tell $x 'Changed: click Check SolarWinds again.' })
    if (@($Lines).Count) { & $u.DoAdd $u $Lines }
    try {
        if ($Test) { $null = $dlg.Handle; & $Test $u; return $u }
        $o = if ($Owner) { $Owner } else { $form }
        [void]$dlg.ShowDialog($o)
    } finally { $dlg.Dispose() }
}

# Fix > SolarWinds: check and update...
if ($mnuFix) { [void]$mnuFix.DropDownItems.Add((New-MenuItem 'SolarWinds: check and update...' { $null = Show-SolarWindsWindow -Owner $form; Reset-Input })) }
