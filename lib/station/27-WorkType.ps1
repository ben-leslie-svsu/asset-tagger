# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Working on: one device type at a time. Not run on its own.
#
# The Working on box at the right of the menu bar picks the type the station
# works on: Hand out, Check in and Manage list and act on that type only, so
# Chromebooks and iPads (say) are never mixed there. A scan of a device of
# another type does nothing and says so. Audits always take every type, and so
# does Tag devices (its own Type box says what is being tagged; it follows
# Working on). Saved in config.json (WorkingType), so it stays after a restart.

function Get-WorkType {
    $t = Resolve-DeviceTypeName "$($cfg.WorkingType)"
    if ($t -and @(Get-DeviceTypes) -contains $t) { return $t }
    return (Get-DefaultDeviceType)
}
$script:WorkType = Get-WorkType

function Test-WorkTypeGoogle { return (Test-GoogleType $script:WorkType) }

function Get-IdWorkType([string]$Id) {
    # The type of a list ID: '' for an asset ID on no device yet. Inline (no
    # Get-DeviceType): the list asks for every row.
    if (-not $script:AssignedById.ContainsKey($Id)) { return '' }
    $s = "$($script:AssignedById[$Id])".Trim().ToUpperInvariant()
    if ($s -and $script:TypeBySerial.ContainsKey($s)) { return [string]$script:TypeBySerial[$s] }
    return $script:DefaultTypeCache
}

function Select-WorkTypeIds([object[]]$Ids) {
    # The IDs of the type being worked on. Asset IDs on no device yet go with
    # the default type (they are new labels, most often for Chromebooks).
    $script:DefaultTypeCache = Get-DefaultDeviceType
    $w = $script:WorkType
    $blankOk = ($w -eq $script:DefaultTypeCache)
    $out = New-Object System.Collections.ArrayList
    $byId = $script:AssignedById; $bySn = $script:TypeBySerial; $def = $script:DefaultTypeCache
    foreach ($x in $Ids) {
        # Get-IdWorkType, inline: thousands of rows.
        $k = "$x"
        $t = ''
        if ($byId.ContainsKey($k)) {
            $s = "$($byId[$k])".Trim().ToUpperInvariant()
            $t = if ($s -and $bySn.ContainsKey($s)) { [string]$bySn[$s] } else { $def }
        }
        if (($t -eq $w) -or (-not $t -and $blankOk)) { [void]$out.Add($x) }
    }
    # Unrolled: callers write @(Select-WorkTypeIds ...).
    return $out.ToArray()
}

function Get-WrongWorkTypeText([string]$AssetId) {
    # '' when this tagged device is of the type being worked on; otherwise why
    # nothing was done.
    if (-not $AssetId -or -not $script:AssignedById.ContainsKey($AssetId)) { return '' }
    $t = Get-DeviceType $AssetId
    if (-not $t -or $t -eq $script:WorkType) { return '' }
    return "$AssetId is a$(if ($t -match '^[AEIOU]') { 'n' }) $t; the station is working on $($script:WorkType). Nothing was done. To work on it, pick $t in Working on (top row, right of Manage)."
}

function Test-WrongWorkType([string]$AssetId) {
    # Hand out and Check in: a device of another type stops here, with the banner saying why.
    $m = Get-WrongWorkTypeText $AssetId
    if (-not $m) { return $false }
    Set-Status 'WRONG DEVICE TYPE' $m 'error'
    return $true
}

function Set-WorkType([string]$Type, [switch]$Quiet) {
    $t = Resolve-DeviceTypeName $Type
    if (-not $t -or @(Get-DeviceTypes) -notcontains $t) { return }
    $changed = ($t -ne $script:WorkType)
    $script:WorkType = $t
    if ("$($cfg.WorkingType)" -ne $t) { $cfg['WorkingType'] = $t; try { Save-Config } catch { } }
    if ([string]$cboWork.SelectedItem -ne $t) { $cboWork.SelectedItem = $t }
    # Tag devices' Type box follows, so new devices are tagged as that type.
    if (${function:Confirm-TagType} -and $script:TagType -ne $t) { $script:TagType = $t; if ([string]$cboType.SelectedItem -ne $t) { $cboType.SelectedItem = $t } }
    if (-not $changed) { return }
    $script:PendingStudent = $null; $script:PendingDevice = $null
    if (${function:Update-StudentPrompt}) { try { Update-StudentPrompt } catch { } }
    try { Build-PoolView } catch { }
    if ($script:ManUi -and $script:ManUi.DoFind -and $script:ManUi.Dev) { try { $script:ManUi.Dev.Text = ''; & $script:ManUi.DoFind } catch { } }
    if (-not $Quiet) {
        $g = if (Test-GoogleType $t) { 'Google is looked up and updated for them.' } elseif (${function:Get-JamfKind} -and (Get-JamfKind $t)) { 'They are looked up (and, with an update client, updated) in Jamf.' } else { 'They are tracked at the station only.' }
        Set-Status "WORKING ON: $($t.ToUpperInvariant())" "Hand out, Check in and Manage now list and act on $t devices only; a scan of another type does nothing. Audits still take every type. $g" 'info'
    }
    try { Reset-Input } catch { }
}

# ---------------------------------------------------------------- the box, in the top row
#
# Right of Manage, in every mode (Manage too). It runs up to Batch / PO, or in
# Tag devices up to "Serial must contain" (Update-WorkBoxSize, from
# Update-TopRowBoxes). Placed from where those ended up after the menu bar
# moved the top row down. The window is widened below so it fits beside the
# serial box down to the window's narrowest.

$script:WorkBoxMinTag = 140

function Update-WorkBoxSize([switch]$Tag) {
    # Stretch the box to the next thing on its right in this mode; anchored
    # left and right, it then keeps that gap as the window is resized.
    $edge = if ($Tag) { $lblQual.Left } else { $lblBatch.Left }
    $cboWork.Width = [Math]::Max(100, $edge - 8 - $cboWork.Left)
}

$lblWork = New-Object System.Windows.Forms.Label
$lblWork.Name = 'lblWork'
$lblWork.Text = 'Working on'
$lblWork.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$lblWork.TextAlign = 'MiddleRight'
$lblWork.Location = New-Object System.Drawing.Point(($btnManage.Right + 8), ($btnManage.Top + 3))
$lblWork.Size = New-Object System.Drawing.Size(80, 24)
$lblWork.Anchor = 'Top,Left'
$form.Controls.Add($lblWork)

$cboWork = New-Object System.Windows.Forms.ComboBox
$cboWork.Name = 'cboWork'
$cboWork.DropDownStyle = 'DropDownList'
$cboWork.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
$cboWork.Location = New-Object System.Drawing.Point(($lblWork.Right + 4), ($btnManage.Top + 1))
$cboWork.Width = 120
$cboWork.TabStop = $false
$cboWork.Anchor = 'Top,Left,Right'
foreach ($t in @(Get-DeviceTypes)) { [void]$cboWork.Items.Add($t) }
$cboWork.SelectedItem = $script:WorkType
$form.Controls.Add($cboWork)
(New-Object System.Windows.Forms.ToolTip).SetToolTip($cboWork, 'The device type Hand out, Check in and Manage work on. Other types are hidden there, and scanning one does nothing. Audits take every type.')
$cboWork.Add_SelectionChangeCommitted({ if ($null -ne $cboWork.SelectedItem) { Set-WorkType ([string]$cboWork.SelectedItem) } })

# Widen the window (built 900 wide; the right-hand boxes move with its right
# edge) so that in Tag devices the box is still WorkBoxMinTag wide left of
# "Serial must contain", and make that the narrowest it goes.
$wNeed = $form.ClientSize.Width + [Math]::Max(0, ($cboWork.Left + $script:WorkBoxMinTag + 8) - $lblQual.Left)
$form.ClientSize = New-Object System.Drawing.Size($wNeed, $form.ClientSize.Height)
$form.MinimumSize = New-Object System.Drawing.Size($form.Width, $form.MinimumSize.Height)
Update-WorkBoxSize -Tag:($script:ScanMode -eq 'Tag' -and -not $script:ManageOn)

# Tag devices starts on the type being worked on.
if ($script:WorkType -ne $script:TagType) { $script:TagType = $script:WorkType; $cboType.SelectedItem = $script:WorkType }
