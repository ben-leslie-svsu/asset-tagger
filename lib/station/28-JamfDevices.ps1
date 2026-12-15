# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Jamf's iPads and Macs, side by side with the station. Not run on its own.
#
# Reports > iPads and Macs in Jamf... opens a window listing every mobile
# device and computer in Jamf Pro (from a saved copy, refreshed with Refresh
# from Jamf), each matched to the station by serial. It filters by kind,
# building, room, status and text, sorts by any column, and acts on the
# checked rows:
#
#   Add checked to ATS   devices Jamf has with an asset tag, unknown to the
#                        station, are added as existing devices with that
#                        asset ID (an import: Fix > Undo last import takes it
#                        back) and recorded as iPad or Mac.
#   Set type from Jamf   devices tagged here as another type become iPad/Mac.
#   Save as CSV...       the rows as shown.
#
# The saved copy, data\jamf-devices.csv, holds no student data: Jamf sends
# building and room in the same block as the user fields, and only building
# and room are kept. Who has a device is only ever set at the station.

$script:JamfDevicesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'jamf-devices.csv'
$script:JamfDeviceColumns = @('Kind', 'JamfId', 'Serial', 'Name', 'AssetTag', 'Model', 'OsVersion', 'Managed', 'Supervised', 'LastSeen', 'Building', 'Room', 'PoNumber')
$script:JamfPageSize = 200
$script:JamfNoBuilding = '(No building)'
$script:JamfNoRoom = '(No room)'

function Get-JamfKindLabel([string]$Kind) {
    # The station type a Jamf kind is recorded as: the first of JamfComputerTypes / JamfMobileTypes.
    if ($Kind -eq 'computer') { return @(Get-JamfTypeList 'JamfComputerTypes' @('Mac'))[0] }
    return @(Get-JamfTypeList 'JamfMobileTypes' @('iPad'))[0]
}

function ConvertTo-JamfStamp($Value) {
    # Jamf's ISO date-time -> 'yyyy-MM-ddTHH:mm:ssZ', or ''.
    $d = [DateTime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if (-not "$Value" -or -not [DateTime]::TryParse("$Value", [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$d)) { return '' }
    return $d.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-JamfPaged {
    # Every result of a paged Jamf Pro API list. -Query: the rest of the query string.
    # -OnPage, not -Progress: the caller's progress block reads its own
    # $Progress, which a parameter of the same name here would hide (and the
    # block would call itself for ever).
    param([string]$Path, [string]$Query, [string]$Token, [scriptblock]$OnPage = $null)
    $s = Read-JamfSignIn
    $all = New-Object System.Collections.ArrayList
    $total = -1
    for ($page = 0; $page -lt 1000; $page++) {
        $r = Invoke-JamfRequest -Method 'Get' -Uri "$($s.Url)$Path`?$Query&page=$page&page-size=$($script:JamfPageSize)" -Token $Token
        if (-not $r) { break }
        $res = @($r.results)
        foreach ($x in $res) { [void]$all.Add($x) }
        if ($total -lt 0) { $n = 0; if ([int]::TryParse("$($r.totalCount)", [ref]$n)) { $total = $n } }
        if ($OnPage) { & $OnPage "$($all.Count)$(if ($total -ge 0) { " of $total" })" }
        if (-not $res.Count -or $res.Count -lt $script:JamfPageSize -or ($total -ge 0 -and $all.Count -ge $total)) { break }
    }
    return $all.ToArray()   # unrolled: callers write @(...)
}

function Get-JamfBuildingNames {
    # Building ID -> name (Macs report only the ID). Read with the update
    # client when there is one (it has Read Buildings), else the look-up
    # client; empty when neither may read them.
    $map = @{}
    $s = Read-JamfSignIn
    foreach ($w in @($(if ($s.WriteClientId) { $true }), $false) | Where-Object { $null -ne $_ }) {
        try {
            $tok = if ($w) { Get-JamfToken -Write } else { Get-JamfToken }
            foreach ($b in @(Get-JamfPaged -Path '/api/v1/buildings' -Query 'sort=id:asc' -Token $tok)) { $map["$($b.id)"] = "$($b.name)".Trim() }
            return $map
        } catch { }
    }
    return $map
}

function ConvertFrom-JamfMobileDetail($x) {
    $g = $x.general; $h = $x.hardware; $l = $x.userAndLocation; $p = $x.purchasing
    $os = "$(Get-JamfValue $g @('osVersion'))"; $b = "$(Get-JamfValue $g @('osBuild'))"
    return [ordered]@{
        Kind = 'mobile'; JamfId = "$(Get-JamfValue $x @('mobileDeviceId', 'id'))"; Serial = "$(Get-JamfValue $h @('serialNumber'))".Trim()
        Name = "$(Get-JamfValue $g @('displayName', 'name'))"; AssetTag = "$(Get-JamfValue $g @('assetTag'))".Trim(); Model = "$(Get-JamfValue $h @('model', 'modelIdentifier'))"
        OsVersion = $(if ($b) { "$os ($b)" } else { $os }); Managed = $(if (Get-JamfValue $g @('managed')) { 'Yes' } else { 'No' }); Supervised = $(if (Get-JamfValue $g @('supervised')) { 'Yes' } else { 'No' })
        LastSeen = (ConvertTo-JamfStamp (Get-JamfValue $g @('lastInventoryUpdateDate'))); Building = "$(Get-JamfValue $l @('building'))".Trim(); Room = "$(Get-JamfValue $l @('room'))".Trim()
        PoNumber = "$(Get-JamfValue $p @('poNumber'))".Trim()
        # Only building and room are taken from userAndLocation: no user fields.
    }
}

function ConvertFrom-JamfComputerDetail($x, $Buildings) {
    $g = $x.general; $h = $x.hardware; $o = $x.operatingSystem; $l = $x.userAndLocation; $p = $x.purchasing
    $os = "$(Get-JamfValue $o @('version'))"; $b = "$(Get-JamfValue $o @('build'))"
    $bid = "$(Get-JamfValue $l @('buildingId'))"
    $bn = if ($bid -and $Buildings -and $Buildings.ContainsKey($bid)) { $Buildings[$bid] } elseif ($bid -and $bid -ne '-1') { "Building #$bid" } else { '' }
    $mg = $null; if ($g.remoteManagement) { $mg = Get-JamfValue $g.remoteManagement @('managed') }
    return [ordered]@{
        Kind = 'computer'; JamfId = "$(Get-JamfValue $x @('id'))"; Serial = "$(Get-JamfValue $h @('serialNumber'))".Trim()
        Name = "$(Get-JamfValue $g @('name'))"; AssetTag = "$(Get-JamfValue $g @('assetTag'))".Trim(); Model = "$(Get-JamfValue $h @('model', 'modelIdentifier'))"
        OsVersion = $(if ($b) { "$os ($b)" } else { $os }); Managed = $(if ($mg) { 'Yes' } else { 'No' }); Supervised = $(if (Get-JamfValue $g @('supervised')) { 'Yes' } else { 'No' })
        LastSeen = (ConvertTo-JamfStamp (Get-JamfValue $g @('lastContactTime', 'lastContact', 'lastCheckIn', 'reportDate'))); Building = $bn; Room = "$(Get-JamfValue $l @('room'))".Trim()
        PoNumber = "$(Get-JamfValue $p @('poNumber'))".Trim()
    }
}

function Update-JamfDeviceCopy {
    # Reads every iPad and Mac from Jamf and saves the copy. Returns
    # @{ Mobile; Computers; Text }. Throws when Jamf can't be read.
    param([scriptblock]$Progress = $null)
    if (-not (Test-JamfReady)) { throw 'Not signed in to Jamf (Setup > Jamf sign-in...).' }
    $tok = Get-JamfToken
    $say = { param($m) if ($Progress) { & $Progress $m } }
    & $say 'Reading iPads from Jamf...'
    $mob = @(Get-JamfPaged -Path '/api/v2/mobile-devices/detail' -Query 'section=GENERAL&section=HARDWARE&section=USER_AND_LOCATION&section=PURCHASING&sort=serialNumber:asc' -Token $tok -OnPage { param($n) & $say "Reading iPads from Jamf... $n" })
    & $say 'Reading Macs from Jamf...'
    $cq = 'section=GENERAL&section=HARDWARE&section=OPERATING_SYSTEM&section=USER_AND_LOCATION&section=PURCHASING&sort=id:asc'
    $comp = $null
    foreach ($v in @('v1', 'v4')) {
        try { $comp = @(Get-JamfPaged -Path "/api/$v/computers-inventory" -Query $cq -Token $tok -OnPage { param($n) & $say "Reading Macs from Jamf... $n" }); break }
        catch { if ($v -eq 'v4' -or "$($_.Exception.Data['Status'])" -notin '404', '410') { throw } }
    }
    $bld = if (@($comp).Count) { Get-JamfBuildingNames } else { @{} }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(($script:JamfDeviceColumns -join ','))
    $nm = 0; $nc = 0
    foreach ($x in $mob) { $d = ConvertFrom-JamfMobileDetail $x; if (-not $d.Serial) { continue }; $nm++; $lines.Add((($script:JamfDeviceColumns | ForEach-Object { ConvertTo-CsvField ([string]$d[$_]) }) -join ',')) }
    foreach ($x in @($comp)) { $d = ConvertFrom-JamfComputerDetail $x $bld; if (-not $d.Serial) { continue }; $nc++; $lines.Add((($script:JamfDeviceColumns | ForEach-Object { ConvertTo-CsvField ([string]$d[$_]) }) -join ',')) }
    Write-TextFileAtomic -Path $script:JamfDevicesPath -Lines @($lines)
    return @{ Mobile = $nm; Computers = $nc; Text = "Read $nm mobile devices and $nc computers from Jamf." }
}

function Read-JamfDeviceCopy {
    # @{ Devices; At (local time) }, or $null when there is no copy yet.
    if (-not (Test-Path -LiteralPath $script:JamfDevicesPath)) { return $null }
    return @{ Devices = @(Import-Csv -LiteralPath $script:JamfDevicesPath); At = (Get-Item -LiteralPath $script:JamfDevicesPath).LastWriteTime }
}

$script:JamfStatusText = [ordered]@{
    NotInAts   = 'Not in ATS: can be added'
    NoTag      = 'Not in ATS: no asset tag in Jamf'
    TagUsed    = 'Not in ATS: its asset tag is used here'
    WrongType  = 'In ATS as another type'
    TagDiffers = 'In ATS: asset tag differs'
    InAts      = 'In ATS'
    NotInJamf  = 'Tagged here, not in Jamf'
}

function Get-JamfInventoryRows {
    <#
        Jamf's copy matched to the station by serial, plus the station's iPads
        and Macs Jamf doesn't have. Each row: Kind, Type (iPad/Mac), Serial,
        Name, JamfTag, AtsId, AtsType, Model, OsVersion, Managed, LastSeen,
        Building, Room, PoNumber, StatusKey, Status.
    #>
    param($Copy = (Read-JamfDeviceCopy))
    $out = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($d in @($(if ($Copy) { $Copy.Devices }))) {
        $sn = "$($d.Serial)".Trim(); if (-not $sn) { continue }
        $k = $sn.ToUpperInvariant(); $seen[$k] = $true
        $type = Get-JamfKindLabel "$($d.Kind)"
        $ats = if ($script:AssignedBySerial.ContainsKey($sn)) { [string]$script:AssignedBySerial[$sn] } else { '' }
        $atsType = if ($ats) { Get-DeviceType $ats } else { '' }
        $tag = "$($d.AssetTag)".Trim()
        $key = if (-not $ats) {
                   if (-not $tag) { 'NoTag' } elseif (Find-TaggedAssetId $tag) { 'TagUsed' } else { 'NotInAts' }
               } elseif ($atsType -ne $type) { 'WrongType' }
               elseif ($tag -and $tag -ne $ats) { 'TagDiffers' } else { 'InAts' }
        [void]$out.Add([pscustomobject]@{
            Kind = "$($d.Kind)"; JamfId = "$($d.JamfId)"; Type = $type; Serial = $sn; Name = "$($d.Name)"; JamfTag = $tag; AtsId = $ats; AtsType = $atsType
            Model = "$($d.Model)"; OsVersion = "$($d.OsVersion)"; Managed = "$($d.Managed)"; LastSeen = "$($d.LastSeen)"
            Building = "$($d.Building)"; Room = "$($d.Room)"; PoNumber = "$($d.PoNumber)"; StatusKey = $key; Status = $script:JamfStatusText[$key]
        })
    }
    # Tagged here as an iPad or Mac, but not in Jamf's copy.
    if ($Copy) {
        foreach ($a in @($script:AssignedById.Keys)) {
            $t = Get-DeviceType $a
            $kind = Get-JamfKind $t
            if (-not $kind) { continue }
            $sn = "$($script:AssignedById[$a])".Trim()
            if (-not $sn -or $seen.ContainsKey($sn.ToUpperInvariant())) { continue }
            [void]$out.Add([pscustomobject]@{
                Kind = $kind; JamfId = ''; Type = $t; Serial = $sn; Name = ''; JamfTag = ''; AtsId = [string]$a; AtsType = $t
                Model = ''; OsVersion = ''; Managed = ''; LastSeen = ''; Building = ''; Room = ''; PoNumber = ''; StatusKey = 'NotInJamf'; Status = $script:JamfStatusText['NotInJamf']
            })
        }
    }
    return $out.ToArray()   # unrolled: callers write @(...)
}

function Select-JamfInventoryRows {
    # The rows that pass the filters. -Status: a StatusKey, 'Attention' (all
    # but In ATS) or ''. -Text: in serial, name, either asset tag, model or PO.
    param([object[]]$Rows, [string]$Kind = '', [string]$Building = '', [string]$Room = '', [string]$Status = '', [string]$Text = '')
    $t = "$Text".Trim()
    $out = New-Object System.Collections.ArrayList
    foreach ($r in @($Rows)) {
        if ($Kind -and $r.Kind -ne $Kind) { continue }
        # (No building) / (No room): Jamf devices with that field blank (not
        # the station's devices Jamf doesn't have, which have no Jamf fields).
        if ($Building -eq $script:JamfNoBuilding) { if ($r.Building -or $r.StatusKey -eq 'NotInJamf') { continue } }
        elseif ($Building -and $r.Building -ne $Building) { continue }
        if ($Room -eq $script:JamfNoRoom) { if ($r.Room -or $r.StatusKey -eq 'NotInJamf') { continue } }
        elseif ($Room -and $r.Room -ne $Room) { continue }
        if ($Status -eq 'Attention') { if ($r.StatusKey -eq 'InAts') { continue } }
        elseif ($Status -and $r.StatusKey -ne $Status) { continue }
        if ($t) {
            $hay = "$($r.Serial) $($r.Name) $($r.JamfTag) $($r.AtsId) $($r.Model) $($r.PoNumber) $($r.Building) $($r.Room)"
            if ($hay.IndexOf($t, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        }
        [void]$out.Add($r)
    }
    return $out.ToArray()   # unrolled: callers write @(...)
}

function Get-JamfAddPlan([object[]]$Rows) {
    # What Add checked to ATS would do: an import plan of the rows that can
    # be added (asset tag from Jamf, serial), and the rows left out.
    $can = @($Rows | Where-Object { $_.StatusKey -eq 'NotInAts' })
    $left = @($Rows | Where-Object { $_.StatusKey -ne 'NotInAts' })
    $plan = $null
    if ($can.Count) {
        $src = @($can | ForEach-Object { [pscustomobject]@{ Asset = $_.JamfTag; Serial = $_.Serial; Student = '' } })
        $plan = Get-OldListPlan -Rows $src -AssetColumn 'Asset' -SerialColumn 'Serial' -StudentColumn 'Student'
    }
    return @{ Plan = $plan; Can = $can; Left = $left }
}

function Add-JamfDevicesToAts([object[]]$Rows) {
    # Adds the rows that can be added, each recorded as its Jamf type.
    # Returns @{ Added; Skipped (lines); Text }.
    $x = Get-JamfAddPlan $Rows
    if (-not $x.Plan -or -not @($x.Plan.Tag).Count) {
        return @{ Added = 0; Skipped = @(if ($x.Plan) { @($x.Plan.Skipped) }); Text = 'Nothing to add: no checked device is both missing from the station and has an asset tag in Jamf.' }
    }
    $null = Invoke-OldListImport -Plan $x.Plan -Source 'Jamf Pro'
    $byS = @{}; foreach ($r in $x.Can) { $byS[$r.Serial.ToUpperInvariant()] = $r }
    $n = 0
    foreach ($e in @($x.Plan.Tag)) {
        $r = $byS["$($e.Serial)".ToUpperInvariant()]
        if ($r) { try { $null = Set-DeviceType -AssetId $e.AssetId -Serial $e.Serial -Type $r.Type } catch { } }
        $n++
    }
    $sk = @($x.Plan.Skipped)
    $t = "Added $n device$(if ($n -ne 1) { 's' }) from Jamf. Fix > Undo last import takes them back."
    if ($sk.Count) { $t += " $($sk.Count) skipped." }
    if ($x.Left.Count) { $t += " $($x.Left.Count) checked device$(if ($x.Left.Count -ne 1) { 's were' } else { ' was' }) not ones to add." }
    return @{ Added = $n; Skipped = $sk; Text = $t }
}

function Set-JamfTypesFromRows([object[]]$Rows) {
    # Devices tagged here as another type are recorded as their Jamf type.
    $n = 0
    foreach ($r in @($Rows | Where-Object { $_.StatusKey -eq 'WrongType' -and $_.AtsId })) {
        if (Set-DeviceType -AssetId $r.AtsId -Type $r.Type) { $n++ }
        try { Update-RowContent $r.AtsId } catch { }
    }
    return $n
}

function Export-JamfInventoryCsv([object[]]$Rows, [string]$Path) {
    $cols = @('Type', 'Serial', 'Name', 'JamfTag', 'AtsId', 'AtsType', 'Model', 'OsVersion', 'Managed', 'LastSeen', 'Building', 'Room', 'PoNumber', 'Status')
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('Type,Serial,Name,Jamf asset tag,ATS asset ID,ATS type,Model,OS,Managed,Last seen,Building,Room,PO number,Status')
    foreach ($r in @($Rows)) { $lines.Add((($cols | ForEach-Object { ConvertTo-CsvField ([string]$r.$_) }) -join ',')) }
    Write-TextFileAtomic -Path $Path -Lines @($lines)
}

# ---------------------------------------------------------------- the window

function Show-JamfDevicesWindow {
    # -Test (self-test) gets the built window, never shown, with its parts.
    param($Owner = $form, [scriptblock]$Test = $null)
    $f = New-Object System.Windows.Forms.Form
    Register-StationForm $f
    $f.Text = 'iPads and Macs in Jamf'
    $f.StartPosition = 'CenterParent'; $f.ShowInTaskbar = $false
    $f.ClientSize = New-Object System.Drawing.Size(1110, 640)
    $f.MinimumSize = New-Object System.Drawing.Size(1126, 400)
    $f.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $f.BackColor = [System.Drawing.Color]::White
    $add = { param($t, $n, $txt, $x, $y, $w, $h) Add-DialogControl $f $t $n $txt $x $y $w $h }
    $bRefresh = & $add 'Button' 'btnJdRefresh' 'Refresh from Jamf' 10 10 150 30
    $lAge = & $add 'Label' 'lblJdAge' '' 170 16 548 22
    $lAge.Anchor = 'Top,Left,Right'
    # Changes in Jamf (29-JamfEdit.ps1): the update client, inventory fields only.
    $bEdit = & $add 'Button' 'btnJdEdit' 'Edit checked...' 724 10 120 30
    $bFix = & $add 'Button' 'btnJdFixTags' 'Fix asset tags...' 850 10 124 30
    $bRet = & $add 'Button' 'btnJdRetire' 'Mark retired...' 980 10 120 30
    foreach ($c in @($bEdit, $bFix, $bRet)) { $c.Anchor = 'Top,Right' }
    $null = & $add 'Label' '' 'Show' 10 54 40 20
    $cKind = & $add 'ComboBox' 'cboJdKind' '' 52 50 110 24
    $null = & $add 'Label' '' 'Building' 172 54 58 20
    $cBld = & $add 'ComboBox' 'cboJdBuilding' '' 232 50 190 24
    $null = & $add 'Label' '' 'Room' 432 54 42 20
    $cRoom = & $add 'ComboBox' 'cboJdRoom' '' 476 50 130 24
    $null = & $add 'Label' '' 'Status' 616 54 46 20
    $cStat = & $add 'ComboBox' 'cboJdStatus' '' 664 50 240 24
    $null = & $add 'Label' '' 'Find' 914 54 34 20
    $tFind = & $add 'TextBox' 'txtJdFind' '' 950 50 150 24
    foreach ($c in @($cKind, $cBld, $cRoom, $cStat)) { $c.DropDownStyle = 'DropDownList' }
    foreach ($k in @('All iPads and Macs', 'iPads', 'Macs')) { [void]$cKind.Items.Add($k) }
    [void]$cStat.Items.Add('Any status'); [void]$cStat.Items.Add('Needs attention')
    foreach ($v in $script:JamfStatusText.Values) { [void]$cStat.Items.Add($v) }
    $lv = & $add 'ListView' 'lvJamfDevices' '' 10 84 1090 500
    $lv.Anchor = 'Top,Bottom,Left,Right'
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.CheckBoxes = $true; $lv.HideSelection = $false
    $cols = @(@('Type', 56, 'Type'), @('Serial', 120, 'Serial'), @('Name', 150, 'Name'), @('Jamf asset tag', 100, 'JamfTag'), @('ATS asset ID', 96, 'AtsId'), @('ATS type', 74, 'AtsType'),
              @('Model', 170, 'Model'), @('OS', 100, 'OsVersion'), @('Managed', 66, 'Managed'), @('Last seen', 120, 'LastSeen'), @('Building', 140, 'Building'), @('Room', 90, 'Room'), @('PO number', 90, 'PoNumber'), @('Status', 220, 'Status'))
    foreach ($c in $cols) { [void]$lv.Columns.Add($c[0], $c[1]) }
    $lCount = & $add 'Label' 'lblJdCount' '' 10 600 300 22
    $bAll = & $add 'Button' 'btnJdCheckAll' 'Check all shown' 316 594 124 32
    $bNone = & $add 'Button' 'btnJdClear' 'Clear checks' 446 594 104 32
    $bAdd = & $add 'Button' 'btnJdAdd' 'Add checked to ATS' 556 594 150 32
    $bType = & $add 'Button' 'btnJdType' 'Set type from Jamf' 712 594 146 32
    $bSave = & $add 'Button' 'btnJdSave' 'Save as CSV...' 864 594 120 32
    $bClose = & $add 'Button' 'btnJdClose' 'Close' 990 594 110 32
    foreach ($c in @($lCount)) { $c.Anchor = 'Bottom,Left' }
    foreach ($c in @($bAll, $bNone, $bAdd, $bType, $bSave, $bClose)) { $c.Anchor = 'Bottom,Right' }
    $bClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $f.CancelButton = $bClose
    $tt = New-Object System.Windows.Forms.ToolTip
    $tt.SetToolTip($bEdit, 'Sets the building, room or PO number in Jamf for every checked device.')
    $tt.SetToolTip($bFix, "Sends the station's asset ID to Jamf, or takes Jamf's asset tag into the station, for the checked devices.")
    $tt.SetToolTip($bRet, 'Sets the checked devices to the retired building in Jamf, clears room and username, and marks them Decommissioned here. Nothing is wiped.')
    (New-Object System.Windows.Forms.ToolTip).SetToolTip($bAdd, 'Adds the checked devices that the station does not have yet and that have an asset tag in Jamf, with that asset ID, recorded as iPad or Mac. Fix > Undo last import takes them back.')

    $script:JdUi = @{ Form = $f; Refresh = $bRefresh; Age = $lAge; Kind = $cKind; Building = $cBld; Room = $cRoom; Status = $cStat; Find = $tFind; List = $lv; Count = $lCount
                      CheckAll = $bAll; Clear = $bNone; Add = $bAdd; SetType = $bType; Edit = $bEdit; FixTags = $bFix; Retire = $bRet; Save = $bSave; Close = $bClose; Rows = @(); Shown = @(); SortCol = 1; SortDesc = $false; Cols = $cols; Busy = $false; Result = ''
                      # The self-test never gets a message box.
                      Quiet = [bool]$Test }
    $script:JdUi.Filters = {
        $u = $script:JdUi
        $k = switch ($u.Kind.SelectedIndex) { 1 { 'mobile' } 2 { 'computer' } default { '' } }
        $b = if ($u.Building.SelectedIndex -gt 0) { [string]$u.Building.SelectedItem } else { '' }
        $r = if ($u.Room.SelectedIndex -gt 0) { [string]$u.Room.SelectedItem } else { '' }
        $s = switch ($u.Status.SelectedIndex) { 0 { '' } 1 { 'Attention' } -1 { '' } default { [string]@($script:JamfStatusText.Keys)[$u.Status.SelectedIndex - 2] } }
        return @{ Kind = $k; Building = $b; Room = $r; Status = $s; Text = $u.Find.Text }
    }
    $script:JdUi.FillRooms = {
        # Rooms of the building picked (every room when none is).
        $u = $script:JdUi
        $was = [string]$u.Room.SelectedItem
        $b = if ($u.Building.SelectedIndex -gt 0) { [string]$u.Building.SelectedItem } else { '' }
        $u.Busy = $true
        $u.Room.Items.Clear(); [void]$u.Room.Items.Add('All rooms'); [void]$u.Room.Items.Add($script:JamfNoRoom)
        $inB = if ($b -eq $script:JamfNoBuilding) { { -not $_.Building } } elseif ($b) { { $_.Building -eq $b } } else { { $true } }
        foreach ($r in @($u.Rows | Where-Object { $_.Room } | Where-Object $inB | ForEach-Object { $_.Room } | Sort-Object -Unique)) { [void]$u.Room.Items.Add($r) }
        $i = $u.Room.Items.IndexOf($was); $u.Room.SelectedIndex = [Math]::Max(0, $i)
        $u.Busy = $false
    }
    $script:JdUi.Load = {
        # Reads the saved copy and the station's records again.
        $u = $script:JdUi
        $copy = Read-JamfDeviceCopy
        $u.Rows = @(Get-JamfInventoryRows $copy)
        $u.Age.Text = if ($copy) {
            $age = (Get-Date) - $copy.At
            $ago = if ($age.TotalMinutes -lt 2) { 'just now' } elseif ($age.TotalHours -lt 2) { "$([int]$age.TotalMinutes) minutes ago" } elseif ($age.TotalDays -lt 2) { "$([int]$age.TotalHours) hours ago" } else { "$([int]$age.TotalDays) days ago" }
            "$(@($copy.Devices).Count) devices, read from Jamf $ago ($($copy.At.ToString('yyyy-MM-dd HH:mm')))."
        } elseif (Test-JamfReady) { 'No copy of Jamf''s list yet: press Refresh from Jamf.' } else { 'Not signed in to Jamf: Setup > Jamf sign-in... first.' }
        $u.Busy = $true
        $wasB = [string]$u.Building.SelectedItem
        $u.Building.Items.Clear(); [void]$u.Building.Items.Add('All buildings'); [void]$u.Building.Items.Add($script:JamfNoBuilding)
        foreach ($b in @($u.Rows | Where-Object { $_.Building } | ForEach-Object { $_.Building } | Sort-Object -Unique)) { [void]$u.Building.Items.Add($b) }
        $u.Building.SelectedIndex = [Math]::Max(0, $u.Building.Items.IndexOf($wasB))
        # Starts on the kind being worked on (27-WorkType.ps1).
        if ($u.Kind.SelectedIndex -lt 0) { $u.Kind.SelectedIndex = switch (Get-JamfKind $script:WorkType) { 'mobile' { 1 } 'computer' { 2 } default { 0 } } }
        if ($u.Status.SelectedIndex -lt 0) { $u.Status.SelectedIndex = 0 }
        $u.Busy = $false
        & $u.FillRooms
        & $u.Show
    }
    $script:JdUi.Show = {
        # The rows that pass the filters, sorted, into the list.
        $u = $script:JdUi
        if ($u.Busy) { return }
        $fl = & $u.Filters
        $rows = @(Select-JamfInventoryRows -Rows $u.Rows -Kind $fl.Kind -Building $fl.Building -Room $fl.Room -Status $fl.Status -Text $fl.Text)
        $prop = $u.Cols[$u.SortCol][2]
        $rows = @($rows | Sort-Object -Property @{ Expression = { "$($_.$prop)" }; Descending = $u.SortDesc }, @{ Expression = { $_.Serial } })
        $u.Shown = $rows
        $items = foreach ($r in $rows) {
            $last = if ($r.LastSeen) { Format-ShortTime $r.LastSeen } else { '' }
            $it = New-Object System.Windows.Forms.ListViewItem -ArgumentList (, [string[]]@($r.Type, $r.Serial, $r.Name, $r.JamfTag, $r.AtsId, $r.AtsType, $r.Model, $r.OsVersion, $r.Managed, $last, $r.Building, $r.Room, $r.PoNumber, $r.Status))
            $it.Tag = $r
            if ($r.StatusKey -ne 'InAts') { $it.ForeColor = if ($r.StatusKey -eq 'NotInAts') { [System.Drawing.Color]::FromArgb(31, 90, 160) } else { [System.Drawing.Color]::FromArgb(160, 60, 30) } }
            $it
        }
        $u.List.BeginUpdate()
        $u.List.Items.Clear()
        if ($items) { $u.List.Items.AddRange([System.Windows.Forms.ListViewItem[]]@($items)) }
        $u.List.EndUpdate()
        & $u.Counted
    }
    $script:JdUi.Counted = {
        $u = $script:JdUi
        $c = $u.List.CheckedItems.Count
        $u.Count.Text = "$($u.Shown.Count) shown of $(@($u.Rows).Count)$(if ($c) { ", $c checked" })"
    }
    $script:JdUi.Checked = { return @($script:JdUi.List.CheckedItems | ForEach-Object { $_.Tag }) }
    $script:JdUi.DoRefresh = {
        $u = $script:JdUi
        $u.Refresh.Enabled = $false
        try {
            $r = Update-JamfDeviceCopy -Progress { param($m) $script:JdUi.Age.Text = $m; try { $script:JdUi.Age.Refresh() } catch { } }
            & $u.Load
            $u.Result = $r.Text
            $u.Age.Text = "$($r.Text) $($u.Age.Text)"
        } catch { $u.Result = "COULD NOT READ JAMF: $($_.Exception.Message)"; $u.Age.Text = $u.Result }
        $u.Refresh.Enabled = $true
    }
    $script:JdUi.DoAdd = {
        param([switch]$Yes)
        $u = $script:JdUi
        $rows = @(& $u.Checked)
        if (-not $rows.Count) { $u.Result = 'Check the devices to add first.'; $u.Count.Text = $u.Result; return }
        $x = Get-JamfAddPlan $rows
        $n = if ($x.Plan) { @($x.Plan.Tag).Count } else { 0 }
        if (-not $n) { $u.Result = 'Nothing to add: no checked device is both missing from the station and has an asset tag in Jamf.'; [void][System.Windows.Forms.MessageBox]::Show($u.Form, $u.Result, 'Add to ATS'); return }
        if (-not $Yes) {
            $q = "Add $n device$(if ($n -ne 1) { 's' }) to the station, each with its asset tag from Jamf, recorded as iPad or Mac?"
            if (@($x.Plan.Skipped).Count) { $q += "`r`n`r`n$(@($x.Plan.Skipped).Count) can't be added:`r`n" + ((@($x.Plan.Skipped) | Select-Object -First 8) -join "`r`n") }
            if ($x.Left.Count) { $q += "`r`n`r`n$($x.Left.Count) checked device$(if ($x.Left.Count -ne 1) { 's are' } else { ' is' }) already in the station or has no asset tag: left alone." }
            $q += "`r`n`r`nNothing prints. Fix > Undo last import takes them back."
            if ([System.Windows.Forms.MessageBox]::Show($u.Form, $q, 'Add to ATS', 'YesNo', 'Question') -ne 'Yes') { return }
        }
        try {
            $r = Add-JamfDevicesToAts $rows
            $u.Result = $r.Text
            try { Build-PoolView; Update-Counters } catch { }
        } catch { $u.Result = "NOT ADDED: $($_.Exception.Message)" }
        & $u.Load
        $u.Count.Text = "$($u.Count.Text). $($u.Result)"
    }
    $script:JdUi.DoType = {
        $u = $script:JdUi
        $rows = @(& $u.Checked)
        $n = Set-JamfTypesFromRows $rows
        $u.Result = if ($n) { "$n device$(if ($n -ne 1) { 's' }) recorded as iPad or Mac to match Jamf." } else { 'Nothing changed: no checked device is tagged here as another type.' }
        try { Build-PoolView } catch { }
        & $u.Load
        $u.Count.Text = "$($u.Count.Text). $($u.Result)"
    }
    $script:JdUi.Say = {
        param([string]$m)
        $u = $script:JdUi
        $u.Result = $m
        $u.Count.Text = ($m -split "`r?`n")[0]
        if (($m -split "`r?`n").Count -gt 1 -and -not $u.Quiet) { [void][System.Windows.Forms.MessageBox]::Show($u.Form, $m, 'Jamf') }
    }
    $script:JdUi.NeedWrite = {
        # $true when checked rows and the update client are there; says why not.
        param($rows)
        $u = $script:JdUi
        if (-not @($rows).Count) { & $u.Say 'Check the devices first.'; return $false }
        if (-not (Test-JamfWriteReady)) { & $u.Say 'No Jamf update client saved: Setup > Jamf sign-in... first.'; return $false }
        return $true
    }
    $script:JdUi.DoEdit = {
        # -Set skips the window (the self-test); -Yes skips the question.
        param([hashtable]$Set = $null, [switch]$Yes)
        $u = $script:JdUi
        $rows = @(& $u.Checked)
        if (-not (& $u.NeedWrite $rows)) { return }
        $bld = Get-JamfBuildings
        if ($null -eq $Set) { $Set = Read-JamfEditValues $rows.Count $bld $u.Form; if ($null -eq $Set) { return } }
        try { $plan = Get-JamfBulkPlan -Rows $rows -Set $Set -Buildings $bld } catch { & $u.Say "NOTHING CHANGED: $($_.Exception.Message)"; return }
        if (-not $Yes -and -not (Confirm-ManageAction 'Edit in Jamf' (Format-JamfBulkQuestion $plan))) { return }
        $r = Invoke-JamfPlanItems -Items $plan.Items -Progress { param($m) $script:JdUi.Count.Text = $m; try { $script:JdUi.Count.Refresh() } catch { } }
        & $u.Load
        & $u.Say (Format-JamfEditResult 'Edit in Jamf' $r $plan.Left)
    }
    $script:JdUi.DoFix = {
        param([string]$Way = '', [switch]$Yes)
        $u = $script:JdUi
        $rows = @(& $u.Checked)
        if (-not @($rows).Count) { & $u.Say 'Check the devices first.'; return }
        if (-not $Way) { $Way = Read-JamfTagFixWay $u.Form; if (-not $Way) { return } }
        if ($Way -eq 'ToJamf' -and -not (& $u.NeedWrite $rows)) { return }
        $plan = Get-JamfTagFixPlan -Rows $rows -Way $Way
        $n = @($plan.Items).Count
        if (-not $n) { & $u.Say ("Nothing to fix.`r`n" + (@($plan.Left) -join "`r`n")); return }
        $q = if ($Way -eq 'ToJamf') { "Send the station's asset ID to Jamf for $n device$(if ($n -ne 1) { 's' })? Jamf's asset tag is replaced." }
             else { "Take Jamf's asset tag into the station for $n device$(if ($n -ne 1) { 's' })? The station's asset ID on each is voided and Jamf's put on it instead; print new labels after." }
        if (@($plan.Left).Count) { $q += "`r`n`r`n$(@($plan.Left).Count) left alone." }
        if (-not $Yes -and -not (Confirm-ManageAction 'Fix asset tags' $q)) { return }
        $t = Invoke-JamfTagFix -Plan $plan -Progress { param($m) $script:JdUi.Count.Text = $m; try { $script:JdUi.Count.Refresh() } catch { } }
        & $u.Load
        & $u.Say $t
    }
    $script:JdUi.DoRetire = {
        param([string]$Comment = '', [bool]$Decommission = $true, [switch]$Yes)
        $u = $script:JdUi
        $rows = @(& $u.Checked)
        if (-not (& $u.NeedWrite $rows)) { return }
        try { $plan = Get-JamfRetirePlan -Rows $rows -Buildings (Get-JamfBuildings) } catch { & $u.Say "NOTHING CHANGED: $($_.Exception.Message)"; return }
        if (-not @($plan.Items).Count) { & $u.Say ("Nothing to retire.`r`n" + (@($plan.Left) -join "`r`n")); return }
        if (-not $Yes) {
            $c = Read-JamfRetireChoice @($plan.Items).Count $plan.Building @($plan.HandedOut).Count $u.Form
            if (-not $c) { return }
            $Comment = $c.Comment; $Decommission = $c.Decommission
        }
        try { $t = Invoke-JamfRetire -Plan $plan -Comment $Comment -Decommission $Decommission -Progress { param($m) $script:JdUi.Count.Text = $m; try { $script:JdUi.Count.Refresh() } catch { } } }
        catch { & $u.Say "NOTHING CHANGED: $($_.Exception.Message)"; return }
        try { Build-PoolView } catch { }
        & $u.Load
        & $u.Say $t
    }
    $script:JdUi.DoSave = {
        $u = $script:JdUi
        $sd = New-Object System.Windows.Forms.SaveFileDialog
        $sd.Filter = 'CSV files (*.csv)|*.csv'; $sd.FileName = "jamf-devices-$(Get-Date -Format 'yyyyMMdd').csv"
        if ($sd.ShowDialog($u.Form) -eq 'OK') {
            try { Export-JamfInventoryCsv $u.Shown $sd.FileName; $u.Result = "Saved $($u.Shown.Count) rows to $($sd.FileName)." } catch { $u.Result = "NOT SAVED: $($_.Exception.Message)" }
            $u.Count.Text = $u.Result
        }
        $sd.Dispose()
    }
    $bRefresh.Add_Click({ & $script:JdUi.DoRefresh })
    $cKind.Add_SelectedIndexChanged({ & $script:JdUi.Show })
    $cBld.Add_SelectedIndexChanged({ if (-not $script:JdUi.Busy) { & $script:JdUi.FillRooms; & $script:JdUi.Show } })
    $cRoom.Add_SelectedIndexChanged({ & $script:JdUi.Show })
    $cStat.Add_SelectedIndexChanged({ & $script:JdUi.Show })
    $tFind.Add_TextChanged({ & $script:JdUi.Show })
    $lv.Add_ColumnClick({ param($s, $e) $u = $script:JdUi; if ($u.SortCol -eq $e.Column) { $u.SortDesc = -not $u.SortDesc } else { $u.SortCol = $e.Column; $u.SortDesc = $false }; & $u.Show })
    $lv.Add_ItemChecked({ & $script:JdUi.Counted })
    $bAll.Add_Click({ $u = $script:JdUi; $u.List.BeginUpdate(); foreach ($it in $u.List.Items) { $it.Checked = $true }; $u.List.EndUpdate(); & $u.Counted })
    $bNone.Add_Click({ $u = $script:JdUi; foreach ($it in @($u.List.CheckedItems)) { $it.Checked = $false }; & $u.Counted })
    $bAdd.Add_Click({ & $script:JdUi.DoAdd })
    $bType.Add_Click({ & $script:JdUi.DoType })
    $bSave.Add_Click({ & $script:JdUi.DoSave })
    $bEdit.Add_Click({ & $script:JdUi.DoEdit })
    $bFix.Add_Click({ & $script:JdUi.DoFix })
    $bRet.Add_Click({ & $script:JdUi.DoRetire })
    & $script:JdUi.Load
    try {
        if ($Test) { $null = $f.Handle; & $Test $script:JdUi }
        else { [void]$f.ShowDialog($Owner) }
    } finally { $f.Dispose(); $script:JdUi = $null }
}

# Reports > iPads and Macs in Jamf..., after the Chromebook reports.
$jdAt = $mnuReports.DropDownItems.Count
for ($i = 0; $i -lt $mnuReports.DropDownItems.Count; $i++) { if ($mnuReports.DropDownItems[$i].Text -eq 'Chromebook reports (Manage)...') { $jdAt = $i + 1 } }
$mnuReports.DropDownItems.Insert($jdAt, (New-MenuItem 'iPads and Macs in Jamf...' { Show-JamfDevicesWindow -Owner $form; Reset-Input }))
