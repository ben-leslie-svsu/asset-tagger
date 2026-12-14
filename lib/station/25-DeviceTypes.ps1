# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Device types: Chromebooks, iPads, Windows devices and any other hardware.
# Not run on its own.
#
#   data\device-types.csv  Serial,Type,TimestampUtc,Operator,AssetID - add-only;
#                          the last row for a serial says what it is. Kept by
#                          serial, so a replacement label or a new asset ID
#                          keeps the type.
#
# A device with no row is the default type (DefaultDeviceType in config.json,
# else Chromebook): every device tagged before types existed is a Chromebook.
# The list of types is DeviceTypes in config.json (else the four below).
#
# Only the Google types (GoogleDeviceTypes in config.json, else Chromebook) are
# looked up in Google or updated in it. Every other type is tracked at the
# station only: tagging, hand-outs, check-ins, carts, audits, maintenance and
# reports all work the same, and nothing about it is sent anywhere.

$script:DeviceTypesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'device-types.csv'
$script:DeviceTypesHeader = 'Serial,Type,TimestampUtc,Operator,AssetID'
$script:DefaultDeviceTypes = @('Chromebook', 'iPad', 'Mac', 'Windows', 'Other')
$script:TypeBySerial = @{}

function Get-DefaultDeviceType {
    $d = "$($cfg.DefaultDeviceType)".Trim()
    if ($d) { return $d }
    return 'Chromebook'
}

function Get-DeviceTypes {
    # The types to pick from, the default first if the list lacks it.
    $t = @($cfg.DeviceTypes | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() })
    if (-not $t.Count) { $t = $script:DefaultDeviceTypes }
    $def = Get-DefaultDeviceType
    if ($t -notcontains $def) { $t = @($def) + $t }
    return @($t | Select-Object -Unique)
}

function Get-GoogleDeviceTypes {
    $t = @($cfg.GoogleDeviceTypes | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() })
    if ($t.Count) { return $t }
    return @('Chromebook')
}

function Resolve-DeviceTypeName([string]$Text) {
    # A typed or picked type, spelt as the list spells it.
    $v = "$Text".Trim()
    if (-not $v) { return '' }
    foreach ($t in @(Get-DeviceTypes)) { if ($t -eq $v) { return $t } }
    return $v
}

function Initialize-DeviceTypes {
    $script:TypeBySerial = @{}
    if (-not $script:DeviceTypesPath -or -not (Test-Path -LiteralPath $script:DeviceTypesPath)) { return }
    foreach ($r in @(Import-Csv -LiteralPath $script:DeviceTypesPath)) {
        $s = "$($r.Serial)".Trim().ToUpperInvariant()
        $t = "$($r.Type)".Trim()
        if ($s -and $t) { $script:TypeBySerial[$s] = $t }
    }
}

function Get-SerialType([string]$Serial) {
    $s = "$Serial".Trim().ToUpperInvariant()
    if ($s -and $script:TypeBySerial.ContainsKey($s)) { return [string]$script:TypeBySerial[$s] }
    return (Get-DefaultDeviceType)
}

function Get-DeviceType([string]$AssetId) {
    # '' for an asset ID that is on no device yet.
    if (-not $AssetId -or -not $script:AssignedById.ContainsKey($AssetId)) { return '' }
    return (Get-SerialType ([string]$script:AssignedById[$AssetId]))
}

function Test-GoogleType([string]$Type) {
    return [bool](@(Get-GoogleDeviceTypes) -contains "$Type".Trim())
}

function Test-DeviceUsesGoogle([string]$AssetId) {
    # A device of a Google type, or one the station doesn't know (looked up by
    # serial in Google as before).
    $t = Get-DeviceType $AssetId
    if (-not $t) { return $true }
    return (Test-GoogleType $t)
}

function Get-NotInGoogleText([string]$AssetId) {
    $t = Get-DeviceType $AssetId
    return "$(if ($t) { $t } else { 'This device' }) is tracked at the station only, not in Google."
}

function Set-DeviceType {
    <#
        Records a device's type. Returns $true when it changed. A device with
        no row and the default type gets no row: nothing to say.
    #>
    param([string]$AssetId, [string]$Serial, [string]$Type)
    $t = Resolve-DeviceTypeName $Type
    if (-not $t) { throw 'Pick a device type.' }
    if (-not "$Serial".Trim() -and $AssetId -and $script:AssignedById.ContainsKey($AssetId)) { $Serial = [string]$script:AssignedById[$AssetId] }
    $s = "$Serial".Trim()
    if (-not $s) { throw "$AssetId is on no device yet." }
    $k = $s.ToUpperInvariant()
    if ((Get-SerialType $s) -eq $t) { return $false }
    if (-not (Test-Path -LiteralPath $script:DeviceTypesPath)) { Set-Content -LiteralPath $script:DeviceTypesPath -Value $script:DeviceTypesHeader -Encoding UTF8 }
    $f = @($s, $t, [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $env:USERNAME, $AssetId)
    Add-LogLines $script:DeviceTypesPath @((($f | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    $script:TypeBySerial[$k] = $t
    return $true
}

function Set-DevicesType([string[]]$AssetIds, [string]$Type) {
    # Several tagged devices at once: @{ Changed; Same; Skipped }.
    $r = @{ Changed = 0; Same = 0; Skipped = 0 }
    foreach ($a in @($AssetIds | Where-Object { $_ } | Select-Object -Unique)) {
        if (-not $script:AssignedById.ContainsKey($a)) { $r.Skipped++; continue }
        if (Set-DeviceType -AssetId $a -Type $Type) { $r.Changed++ } else { $r.Same++ }
    }
    foreach ($a in @($AssetIds)) { try { Update-RowContent $a } catch { } }
    return $r
}

Initialize-DeviceTypes

# ---------------------------------------------------------------- Tag devices: the Type box
#
# What the devices tagged now are. It starts on the default type every time the
# station opens, so a day of iPads doesn't carry over into the next box of
# Chromebooks.

$script:TagType = Get-DefaultDeviceType

$cboType = New-Object System.Windows.Forms.ComboBox
$cboType.Name = 'cboType'
$cboType.DropDownStyle = 'DropDownList'
$cboType.Font = New-Object System.Drawing.Font('Segoe UI', 9)
# In OUs...'s place (it is hidden in Tag devices), read from where it ended up
# after the menu bar moved the top row down.
$cboType.Location = New-Object System.Drawing.Point($btnOus.Left, ($btnOus.Top + 1))
$cboType.Size = New-Object System.Drawing.Size(120, 24)
$cboType.TabStop = $false
$cboType.Anchor = 'Top,Left'
$cboType.Visible = $false
foreach ($t in @(Get-DeviceTypes)) { [void]$cboType.Items.Add($t) }
$cboType.SelectedItem = $script:TagType
$form.Controls.Add($cboType)
(New-Object System.Windows.Forms.ToolTip).SetToolTip($cboType, 'What the devices you tag now are. Chromebooks are looked up and updated in Google; every other type is tracked at the station only. It starts on Chromebook each time the station opens. Change a tagged device''s type: right-click it > Device type.')

function Confirm-TagType([string]$Type) {
    $t = Resolve-DeviceTypeName $Type
    if (-not $t) { return }
    $script:TagType = $t
    if ([string]$cboType.SelectedItem -ne $t) { $cboType.SelectedItem = $t }
    $g = if (Test-GoogleType $t) { 'They are looked up and updated in Google as usual.' } else { 'They are tracked at the station only: Google is not looked up or updated for them.' }
    Set-Status 'DEVICE TYPE' "Devices you tag now are recorded as $t. $g" 'info'
    try { $txtScan.Focus() | Out-Null } catch { }
}

$cboType.Add_SelectionChangeCommitted({ if ($null -ne $cboType.SelectedItem) { Confirm-TagType ([string]$cboType.SelectedItem) } })

# ---------------------------------------------------------------- right-click > Device type

$miDeviceType = New-Object System.Windows.Forms.ToolStripMenuItem 'Device type'
foreach ($t in @(Get-DeviceTypes)) {
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem $t
    $mi.Tag = $t
    $mi.Add_Click({
        param($s, $e)
        $ids = @(Get-SelectedTaggedIds)
        if (-not $ids.Count) { Set-Status 'NOTHING PICKED' 'Pick one or more tagged devices in the list first.' 'warn'; return }
        try {
            $r = Set-DevicesType -AssetIds $ids -Type ([string]$s.Tag)
            $msg = "$($r.Changed) set to $([string]$s.Tag)"
            if ($r.Same) { $msg += ", $($r.Same) already were" }
            if ($r.Skipped) { $msg += ", $($r.Skipped) not tagged yet (skipped)" }
            Set-Status 'DEVICE TYPE' "$msg." 'ok'
        } catch { Set-Status 'NOT SAVED' "$($_.Exception.Message)" 'error' }
    })
    [void]$miDeviceType.DropDownItems.Add($mi)
}
$miDeviceType.Add_DropDownOpening({
    # Ticks the type every picked device shares.
    $ids = @(Get-SelectedTaggedIds | Where-Object { $script:AssignedById.ContainsKey($_) })
    $types = @($ids | ForEach-Object { Get-DeviceType $_ } | Select-Object -Unique)
    foreach ($mi in $miDeviceType.DropDownItems) { $mi.Checked = ($types.Count -eq 1 -and $types[0] -eq [string]$mi.Tag) }
})
[void]$cmPool.Items.Add($miDeviceType)
