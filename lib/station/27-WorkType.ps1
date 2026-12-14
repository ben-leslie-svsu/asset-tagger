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
    return "$AssetId is a$(if ($t -match '^[AEIOU]') { 'n' }) $t; the station is working on $($script:WorkType). Nothing was done. To work on it, pick $t in Working on (top right of the menu bar)."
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

# ---------------------------------------------------------------- the box, right of the menu bar

$cboWork = New-Object System.Windows.Forms.ToolStripComboBox
$cboWork.Name = 'cboWork'
$cboWork.DropDownStyle = 'DropDownList'
$cboWork.Alignment = 'Right'
$cboWork.AutoSize = $false
$cboWork.Width = 120
$cboWork.ToolTipText = 'The device type Hand out, Check in and Manage work on. Other types are hidden there, and scanning one does nothing. Audits take every type.'
foreach ($t in @(Get-DeviceTypes)) { [void]$cboWork.Items.Add($t) }
$cboWork.SelectedItem = $script:WorkType
$lblWork = New-Object System.Windows.Forms.ToolStripLabel 'Working on:'
$lblWork.Name = 'lblWork'
$lblWork.Alignment = 'Right'
# Right-aligned items line up from the right edge: the box first, then its label.
[void]$mnuMain.Items.Add($cboWork)
[void]$mnuMain.Items.Add($lblWork)
$cboWork.Add_SelectedIndexChanged({ if ($null -ne $cboWork.SelectedItem) { Set-WorkType ([string]$cboWork.SelectedItem) } })

# Tag devices starts on the type being worked on.
if ($script:WorkType -ne $script:TagType) { $script:TagType = $script:WorkType; $cboType.SelectedItem = $script:WorkType }
