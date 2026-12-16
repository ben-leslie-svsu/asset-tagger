# Stolen devices.
#
# Mark stolen... (the main list's right-click menu): a device a student
# has is checked in first (the reason: Stolen), then it is marked Stolen
# (device-status.csv: out of service, never handed out), a touch is logged,
# and a Chromebook can be disabled in Google there and then. An iPad or Mac
# is only marked here: the station sends Jamf no commands, so Lost Mode is
# done in Jamf.
#
# Scanned again anywhere (any mode), the banner says REPORTED STOLEN, with
# when, who had it and the note, and nothing else happens. Recovered...
# puts it back in service as a spare and re-enables it in Google.

$script:StolenSuggestions = @('Stolen from the student', 'Stolen at school', 'Stolen from a car', 'Taken in a break-in', 'Missing, believed stolen')
$script:RecoveredSuggestions = @('Returned by police', 'Found at school', 'Returned by the family', 'Turned in by someone')

function Get-StolenText([string]$AssetId) {
    # The banner text for a device marked Stolen, or '' if it isn't.
    $c = Get-DeviceCondition $AssetId
    if (-not $c -or $c.Status -ne 'Stolen') { return '' }
    $sn = [string]$script:AssignedById[$AssetId]
    $when = if ("$($c.At)".Length -ge 10) { " on $(Format-LocalTime $c.At)" } else { '' }
    $by = if ("$($c.By)") { " by $($c.By)" } else { '' }
    $note = if ("$($c.Note)".Trim()) { " $("$($c.Note)".Trim().TrimEnd('.'))." } else { '' }
    return "$AssetId (serial $sn) was reported stolen$when$by.$note Keep it aside. Recovered... puts it back in service as a spare (and turns it back on in Google)."
}

function Invoke-StolenReport {
    <#
        Marks a device Stolen. -Police: a police report number, kept in the
        note. -DisableGoogle: a Chromebook is disabled in Google too (a
        device not in Google is skipped). Returns @{ Main; Sub; Kind;
        StudentId; Google (the batch result or $null) }.
    #>
    param([string]$AssetId, [string]$Note, [string]$Police = '', [bool]$DisableGoogle = $false)
    $d = Resolve-Device "$AssetId".Trim()
    if ($d.State -ne 'tagged') { throw "'$AssetId' is not a device this station has tagged." }
    $a = $d.AssetId
    $why = "$Note".Trim()
    if (-not $why) { throw 'Say what happened (where, when).' }
    $cur = Get-DeviceCondition $a
    if ($cur -and $cur.Status -eq 'Stolen') { throw "$a is already marked stolen." }
    $parts = @($why)
    if ("$Police".Trim()) { $parts += "police report $("$Police".Trim())" }
    $sid = ''; $was = ''
    if ($script:IssuedByAsset.ContainsKey($a)) {
        $h = $script:IssuedByAsset[$a]
        $sid = [string]$h.StudentId
        $was = "$($h.Name) ($sid)"
        $r = Invoke-Return -AssetId $a -Note 'reported stolen'
        if (${function:Set-ReturnReason}) { try { Set-ReturnReason -AssetId $a -StudentId $sid -At $r.At -Reason "Stolen: $why" } catch { } }
        $parts += "was with $was"
    }
    $note = $parts -join '; '
    # A repair or a Not collected mark gives way: it is stolen now.
    $null = Set-DeviceCondition -AssetId $a -Status 'Stolen' -Note $note
    if (${function:Add-MaintenanceRow}) { try { Add-MaintenanceRow -AssetId $a -Serial $d.Serial -Type 'Reported stolen' -Notes $note } catch { } }
    $g = $null; $gText = ''
    if ($DisableGoogle) {
        try {
            $g = Invoke-GoogleStatusChange -Targets @(Get-ManageTargets @($a)) -Action 'Disable'
            $res = @($g.Results)[0]
            $gText = switch ("$($res.Result)") { 'done' { ' Disabled in Google.' } 'skipped' { " Not disabled in Google: $($res.Text)" } default { " NOT disabled in Google: $($res.Text)" } }
        } catch { $gText = " NOT disabled in Google: $($_.Exception.Message)" }
    }
    $from = if ($was) { " Checked in from $was first." } else { '' }
    return @{ Main = "STOLEN $a"; Sub = "$a (serial $($d.Serial)) is marked stolen: $note.$from$gText If it is ever scanned, the station says so."; Kind = 'warn'; StudentId = $sid; Google = $g }
}

function Invoke-StolenRecovered {
    # Back from stolen: a spare again, a touch, and re-enabled in Google when
    # it is disabled there (-Reenable). Returns @{ Main; Sub; Kind }.
    param([string]$AssetId, [string]$Note, [bool]$Reenable = $true)
    $a = "$AssetId".Trim()
    $c = Get-DeviceCondition $a
    if (-not $c -or $c.Status -ne 'Stolen') { throw "$a is not marked stolen." }
    $why = "$Note".Trim(); if (-not $why) { $why = 'Recovered' }
    $null = Set-DeviceCondition -AssetId $a -Status 'Spare' -Note "Recovered: $why"
    $sn = [string]$script:AssignedById[$a]
    if (${function:Add-MaintenanceRow}) { try { Add-MaintenanceRow -AssetId $a -Serial $sn -Type 'Recovered' -Notes $why } catch { } }
    $gText = ''
    if ($Reenable) {
        try {
            $g = Invoke-GoogleStatusChange -Targets @(Get-ManageTargets @($a)) -Action 'Reenable'
            $res = @($g.Results)[0]
            $gText = switch ("$($res.Result)") { 'done' { ' Turned back on in Google.' } 'skipped' { '' } default { " NOT turned back on in Google: $($res.Text)" } }
        } catch { $gText = " Not turned back on in Google: $($_.Exception.Message)" }
    }
    return @{ Main = "RECOVERED $a"; Sub = "$a (serial $sn) is back in service as a spare ($why).$gText Check it over before handing it out."; Kind = 'ok' }
}

function Test-StolenCanDisable([string]$AssetId) {
    # A Chromebook Google knows (the saved copy), and a sign-in that can
    # change devices: offer to disable it.
    if (-not (${function:Test-GoogleCanWrite}) -or -not (Test-GoogleCanWrite)) { return $false }
    $sn = [string]$script:AssignedById[$AssetId]
    $ix = if (${function:Get-WorkspaceIndex}) { Get-WorkspaceIndex } else { $null }
    if (-not $ix -or -not $sn) { return $false }
    return [bool](@($ix.Devices | Where-Object { "$($_.Serial)".Trim().ToUpperInvariant() -eq $sn.Trim().ToUpperInvariant() }).Count)
}

function Read-StolenReport {
    # Asks what happened: @{ Note; Police; Disable } or $null. (Tests replace this.)
    param([string]$AssetId, $Owner = $null, [bool]$CanDisable = $false)
    $sn = [string]$script:AssignedById[$AssetId]
    $h = if ($script:IssuedByAsset.ContainsKey($AssetId)) { $script:IssuedByAsset[$AssetId] } else { $null }
    $dlg = New-SmallDialog 'Mark stolen' 460 300
    $msg = "Mark $AssetId (serial $sn) as stolen? It can't be handed out, and if it is ever scanned the station says so."
    if ($h) { $msg += " It is checked in from $($h.Name) ($($h.StudentId)) first." }
    $null = Add-DialogControl $dlg 'Label' '' $msg 14 12 432 54
    $null = Add-DialogControl $dlg 'Label' '' 'What happened (required) - pick one or type your own' 14 72 432 20
    $cbo = Add-DialogControl $dlg 'ComboBox' 'cboStolenNote' '' 14 94 432 24
    foreach ($s in $script:StolenSuggestions) { [void]$cbo.Items.Add($s) }
    $null = Add-DialogControl $dlg 'Label' '' 'Police report number (if there is one)' 14 128 432 20
    $txtP = Add-DialogControl $dlg 'TextBox' 'txtPolice' '' 14 150 200 24
    $chk = Add-DialogControl $dlg 'CheckBox' 'chkDisable' 'Disable it in Google now' 14 186 432 24
    $chk.Checked = $CanDisable; $chk.Enabled = $CanDisable
    if (-not $CanDisable) { $chk.Text = 'Disable it in Google now (not a Chromebook in Google, or not signed in)' }
    $ok = Add-DialogControl $dlg 'Button' 'btnStolen' 'Mark stolen' 238 254 104 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $no = Add-DialogControl $dlg 'Button' 'btnCancel' 'Cancel' 350 254 96 32
    $no.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $no
    try {
        while ($true) {
            $r = if ($Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
            if ($r -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
            if ("$($cbo.Text)".Trim()) { break }
            [void][System.Windows.Forms.MessageBox]::Show($dlg, 'Say what happened first.', 'Mark stolen')
        }
        return @{ Note = "$($cbo.Text)".Trim(); Police = "$($txtP.Text)".Trim(); Disable = ($chk.Enabled -and $chk.Checked) }
    } finally { $dlg.Dispose() }
}

function Start-StolenFlow {
    # Mark stolen...: asks, marks, says so on the banner. $true when marked.
    param([string]$AssetId, $Owner = $null)
    if (-not $Owner) { $Owner = $form }
    $a = "$AssetId".Trim()
    if (-not $script:AssignedById.ContainsKey($a)) { Set-Status 'MARK STOLEN' 'Select a tagged device first.' 'info'; return $false }
    $c = Get-DeviceCondition $a
    if ($c -and $c.Status -eq 'Stolen') { Set-Status 'ALREADY STOLEN' (Get-StolenText $a) 'warn'; return $false }
    $ans = Read-StolenReport -AssetId $a -Owner $Owner -CanDisable (Test-StolenCanDisable $a)
    if (-not $ans) { return $false }
    try { $r = Invoke-StolenReport -AssetId $a -Note $ans.Note -Police $ans.Police -DisableGoogle ([bool]$ans.Disable) }
    catch { Set-Status 'NOT MARKED' "$($_.Exception.Message)" 'error'; return $false }
    Set-Status $r.Main $r.Sub $r.Kind
    return $true
}

function Start-RecoveredFlow {
    # Recovered...: asks for a note, puts it back in service.
    param([string]$AssetId, $Owner = $null)
    if (-not $Owner) { $Owner = $form }
    $why = Read-Reason -Owner $Owner -Title 'Recovered' -Button 'Recovered' `
        -Message "$AssetId is marked stolen. Put it back in service as a spare? If it's a Chromebook disabled in Google, it is turned back on." `
        -Suggestions $script:RecoveredSuggestions -Prompt 'How it came back (required) - pick one or type your own'
    if (-not $why) { return $false }
    try { $r = Invoke-StolenRecovered -AssetId $AssetId -Note $why }
    catch { Set-Status 'NOT CHANGED' "$($_.Exception.Message)" 'error'; return $false }
    Set-Status $r.Main $r.Sub $r.Kind
    return $true
}

function Test-StolenScan([string]$Value) {
    # Any scan: a device marked stolen stops here, whatever the mode, with
    # the banner and Recovered.... $true when it was one.
    $d = Resolve-Device $Value
    if ($d.State -ne 'tagged') { return $false }
    $t = Get-StolenText $d.AssetId
    if (-not $t) { return $false }
    if (${function:Select-DeviceRow}) { Select-DeviceRow $d.AssetId }
    Set-Status "REPORTED STOLEN $($d.AssetId)" $t 'error'
    Set-BannerActions @(@{ Text = 'Recovered...'; Kind = 'recovered'; AssetId = $d.AssetId })
    return $true
}
