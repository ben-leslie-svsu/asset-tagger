# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Reports > iPads and Macs in Jamf... (28-JamfDevices.ps1): Refresh from Jamf
# (paged, faked), the saved copy, matching to the station, the filters, Add
# checked to ATS and Set type from Jamf. Made-up serials, tags and buildings;
# no student names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== JamfDevices ==="
function Invoke-GoogleRequest { param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json) throw 'Google is not part of this test.' }

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not (Get-DeviceCart $_) } | Select-Object -First 4)
XCheck 'four free tagged devices' ($free.Count -eq 4)
$d1, $d2, $d3, $d4 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }
[void](Set-DevicesType -AssetIds @($d2, $d4) -Type 'iPad')
[void](Set-DevicesType -AssetIds @($d3) -Type 'Mac')

function New-FakeMobile($serial, $tag, $bld, $room, $po = '') {
    [pscustomobject]@{ mobileDeviceId = "m-$serial"; deviceType = 'iOS'
        general = [pscustomobject]@{ displayName = "iPad $serial"; assetTag = $tag; osVersion = '17.5'; osBuild = '21F79'; managed = $true; supervised = $true; lastInventoryUpdateDate = '2026-12-13T10:00:00.000Z' }
        hardware = [pscustomobject]@{ serialNumber = $serial; model = 'iPad 9th Generation (Wi-Fi)' }
        userAndLocation = [pscustomobject]@{ username = 'made-up-user'; realName = 'Made Up Person'; emailAddress = 'made-up@example.org'; building = $bld; buildingId = '1'; room = $room }
        purchasing = [pscustomobject]@{ poNumber = $po } }
}
function New-FakeComputer($serial, $tag, $bid, $room) {
    [pscustomobject]@{ id = "c-$serial"
        general = [pscustomobject]@{ name = "Mac $serial"; assetTag = $tag; remoteManagement = [pscustomobject]@{ managed = $true }; lastContactTime = '2026-12-12T09:00:00Z' }
        hardware = [pscustomobject]@{ serialNumber = $serial; model = 'MacBook Air (M2, 2022)' }
        operatingSystem = [pscustomobject]@{ version = '15.2'; build = '24C101' }
        userAndLocation = [pscustomobject]@{ username = 'made-up-user'; realname = 'Made Up Person'; email = 'made-up@example.org'; buildingId = $bid; room = $room }
        purchasing = [pscustomobject]@{ poNumber = 'PO-77' } }
}
$script:FakeMob = @(
    (New-FakeMobile $sn[$d1] 'JD-OLD-1' 'Main' 'Library')
    (New-FakeMobile $sn[$d2] $d2 'Main' '114' 'PO-55')
    (New-FakeMobile 'JDNEW0001' 'JD-9001' 'North School' 'Lab 1')
    (New-FakeMobile 'JDNEW0002' '' 'North School' 'Lab 1')
    (New-FakeMobile 'JDNEW0003' $d2 'Main' '114')
    (New-FakeMobile 'JDNEW0004' '' '' '')
)
$script:FakeComp = @(
    (New-FakeComputer $sn[$d3] 'JD-MAC-OLD' '2' 'Lab 2')
    (New-FakeComputer 'JDMAC0001' 'JD-9002' '2' 'Lab 2')
)
$script:JCalls = New-Object System.Collections.ArrayList
function Invoke-JamfRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Xml)
    [void]$script:JCalls.Add(@{ Method = $Method; Uri = $Uri })
    if ($Uri -like '*/api/oauth/token') { return [pscustomobject]@{ access_token = 'JT-1'; expires_in = 1199 } }
    if ($Method -ne 'Get') { throw "only reads here: $Method $Uri" }
    $page = 0; $size = 100
    if ($Uri -match '[?&]page=(\d+)') { $page = [int]$Matches[1] }
    if ($Uri -match '[?&]page-size=(\d+)') { $size = [int]$Matches[1] }
    $src = if ($Uri -like '*/api/v2/mobile-devices/detail*') { $script:FakeMob }
           elseif ($Uri -like '*/api/v1/computers-inventory*') { $script:FakeComp }
           elseif ($Uri -like '*/api/v1/buildings*') { @([pscustomobject]@{ id = '1'; name = 'Main' }, [pscustomobject]@{ id = '2'; name = 'North School' }) }
           else { throw "unexpected $Uri" }
    $res = @($src | Select-Object -Skip ($page * $size) -First $size)
    return [pscustomobject]@{ totalCount = @($src).Count; results = $res }
}

Save-JamfSignIn -Url 'https://example-district.jamfcloud.com' -ClientId 'client-abc' -Secret 'good-secret'
$script:JamfAccess = @{}
$oldSize = $script:JamfPageSize; $script:JamfPageSize = 2

# ---- refresh
$r = Update-JamfDeviceCopy
XCheck 'refresh: 6 mobile devices and 2 computers, paged' ($r.Mobile -eq 6 -and $r.Computers -eq 2 -and @($script:JCalls | Where-Object { $_.Uri -like '*mobile-devices/detail*' }).Count -eq 3) $r.Text
$mu = @($script:JCalls | Where-Object { $_.Uri -like '*mobile-devices/detail*' })[0].Uri
XCheck '  asks for the sections it needs' ($mu -match 'section=GENERAL' -and $mu -match 'section=HARDWARE' -and $mu -match 'section=USER_AND_LOCATION' -and $mu -match 'page-size=2')
$raw = Get-Content -LiteralPath $script:JamfDevicesPath -Raw
XCheck '  the saved copy holds no user fields' ($raw -notmatch 'made-up' -and $raw -notmatch 'Made Up' -and $raw -match 'North School')
$copy = Read-JamfDeviceCopy
$mac = @($copy.Devices | Where-Object { $_.Serial -eq 'JDMAC0001' })[0]
XCheck '  a Mac''s building ID becomes its name; OS with build' ($mac.Building -eq 'North School' -and $mac.Room -eq 'Lab 2' -and $mac.OsVersion -eq '15.2 (24C101)' -and $mac.Kind -eq 'computer' -and $mac.LastSeen -eq '2026-12-12T09:00:00Z') "$($mac.Building) | $($mac.OsVersion)"
XCheck '  not in the backups (it can be read again)' (@(Get-BackupFiles) -notcontains $script:JamfDevicesPath)

# ---- matching
$rows = @(Get-JamfInventoryRows $copy)
$by = @{}; foreach ($x in $rows) { $by[$x.Serial] = $x }
XCheck 'tagged here as Chromebook, an iPad in Jamf: In ATS as another type' ($by[$sn[$d1]].StatusKey -eq 'WrongType' -and $by[$sn[$d1]].AtsId -eq $d1) $by[$sn[$d1]].Status
XCheck 'tagged here as iPad, same tag: In ATS' ($by[$sn[$d2]].StatusKey -eq 'InAts')
XCheck 'a Mac with another tag in Jamf: asset tag differs' ($by[$sn[$d3]].StatusKey -eq 'TagDiffers')
XCheck 'tagged here as iPad, not in Jamf' ($by[$sn[$d4]].StatusKey -eq 'NotInJamf')
XCheck 'not here, tag in Jamf: can be added' ($by['JDNEW0001'].StatusKey -eq 'NotInAts' -and $by['JDMAC0001'].StatusKey -eq 'NotInAts' -and $by['JDMAC0001'].Type -eq 'Mac')
XCheck 'not here, no tag: no asset tag in Jamf' ($by['JDNEW0002'].StatusKey -eq 'NoTag')
XCheck 'not here, its tag is on another device here' ($by['JDNEW0003'].StatusKey -eq 'TagUsed')

# ---- filters
# North School: two new iPads, the new Mac and the tagged Mac (building ID 2).
XCheck 'filter by building' (@(Select-JamfInventoryRows -Rows $rows -Building 'North School').Count -eq 4)
XCheck '  and room' (@(Select-JamfInventoryRows -Rows $rows -Building 'North School' -Room 'Lab 2').Count -eq 2)
XCheck '  by kind' (@(Select-JamfInventoryRows -Rows $rows -Kind 'computer').Count -eq 2)
XCheck '  by status, and needs attention' (@(Select-JamfInventoryRows -Rows $rows -Status 'NotInAts').Count -eq 2 -and @(Select-JamfInventoryRows -Rows $rows -Status 'Attention').Count -eq ($rows.Count - 1))
XCheck '  by text' (@(Select-JamfInventoryRows -Rows $rows -Text 'jd-9001').Count -eq 1)
$nb = @(Select-JamfInventoryRows -Rows $rows -Building $script:JamfNoBuilding)
XCheck '  (No building): the Jamf device with none, not the one Jamf lacks' ($nb.Count -eq 1 -and $nb[0].Serial -eq 'JDNEW0004') (@($nb | ForEach-Object { $_.Serial }) -join ',')
XCheck '  (No room) too' (@(Select-JamfInventoryRows -Rows $rows -Room $script:JamfNoRoom).Count -eq 1)

# ---- the window
$mi = @($mnuReports.DropDownItems | ForEach-Object { $_.Text })
XCheck 'Reports > iPads and Macs in Jamf... after the Chromebook reports' ($mi[[Array]::IndexOf($mi, 'Chromebook reports (Manage)...') + 1] -eq 'iPads and Macs in Jamf...') ($mi -join ' | ')
Show-JamfDevicesWindow -Test {
    param($u)
    XCheck 'window: every row listed, the age shown' ($u.List.Items.Count -eq $rows.Count -and $u.Age.Text -match '^8 devices, read from Jamf') "$($u.List.Items.Count) | $($u.Age.Text)"
    XCheck '  buildings to pick from, (No building) second' ((@($u.Building.Items) -join ',') -eq 'All buildings,(No building),Main,North School')
    $u.Building.SelectedItem = '(No building)'
    XCheck '  (No building) in the window' ($u.List.Items.Count -eq 1 -and $u.List.Items[0].SubItems[1].Text -eq 'JDNEW0004' -and (@($u.Room.Items) -join ',') -eq 'All rooms,(No room)') "$($u.List.Items.Count) | $(@($u.Room.Items) -join ',')"
    $u.Building.SelectedItem = 'North School'
    XCheck '  picking a building: its rooms, its rows' ((@($u.Room.Items) -join ',') -eq 'All rooms,(No room),Lab 1,Lab 2' -and $u.List.Items.Count -eq 4) "$(@($u.Room.Items) -join ',') | $($u.List.Items.Count)"
    $u.Room.SelectedItem = 'Lab 1'
    XCheck '  and a room' ($u.List.Items.Count -eq 2)
    $u.Status.SelectedIndex = 2   # Not in ATS: can be added
    XCheck '  and a status' ($u.List.Items.Count -eq 1 -and $u.List.Items[0].SubItems[1].Text -eq 'JDNEW0001')
    $u.Status.SelectedIndex = 0; $u.Room.SelectedIndex = 0; $u.Building.SelectedIndex = 0
    $u.Find.Text = 'JDNEW'
    XCheck '  Find' ($u.List.Items.Count -eq 4)
    $u.Find.Text = ''
    $u.SortCol = 3; $u.SortDesc = $true; & $u.Show
    XCheck '  sorted by a column' ($u.List.Items[0].SubItems[3].Text -eq 'JD-OLD-1') $u.List.Items[0].SubItems[3].Text
    XCheck '  button captions fit' (-not @(@($u.CheckAll, $u.Clear, $u.Add, $u.SetType, $u.Save, $u.Close, $u.Refresh) | Where-Object { [System.Windows.Forms.TextRenderer]::MeasureText($_.Text, $_.Font).Width -gt ($_.Width - 8) }).Count)
    # Add: check everything shown; only the two that can be added are.
    foreach ($it in $u.List.Items) { $it.Checked = $true }
    & $u.DoAdd -Yes
    XCheck 'Add checked to ATS: the two that can be, as iPad and Mac' ($script:AssignedBySerial['JDNEW0001'] -eq 'JD-9001' -and $script:AssignedBySerial['JDMAC0001'] -eq 'JD-9002' -and (Get-DeviceType 'JD-9001') -eq 'iPad' -and (Get-DeviceType 'JD-9002') -eq 'Mac') $u.Result
    XCheck '  nothing else added or changed' (-not $script:AssignedBySerial.ContainsKey('JDNEW0002') -and -not $script:AssignedBySerial.ContainsKey('JDNEW0003') -and (Get-DeviceType $d1) -eq 'Chromebook' -and $u.Result -like 'Added 2 devices from Jamf*') $u.Result
    XCheck '  the window reloads: they are In ATS now' (@($u.Rows | Where-Object { $_.Serial -in 'JDNEW0001', 'JDMAC0001' -and $_.StatusKey -eq 'InAts' }).Count -eq 2)
    $imp = @(Import-Csv -LiteralPath $script:AssignPath | Where-Object { $_.AssetID -eq 'JD-9001' })
    XCheck '  recorded as an import (Undo last import can take it back)' ($imp.Count -eq 1 -and $imp[0].Notes -match 'imported from Jamf Pro' -and $imp[0].Notes -match '\[import ')
    foreach ($it in $u.List.Items) { $it.Checked = ($it.Tag.Serial -eq $sn[$d1]) }
    & $u.DoType
    XCheck 'Set type from Jamf: the Chromebook-typed iPad becomes iPad' ((Get-DeviceType $d1) -eq 'iPad' -and $u.Result -like '1 device recorded*') $u.Result
}
$script:JamfPageSize = $oldSize

# ---- the CSV
$tmp = Join-Path (Split-Path -Parent $script:AssignPath) 'jamf-devices-test.csv'
Export-JamfInventoryCsv @(Get-JamfInventoryRows) $tmp
$csv = @(Import-Csv -LiteralPath $tmp)
XCheck 'Save as CSV: every row, with its columns' ($csv.Count -eq @(Get-JamfInventoryRows).Count -and ($csv[0].PSObject.Properties.Name -contains 'Building') -and ($csv[0].PSObject.Properties.Name -contains 'Jamf asset tag'))
Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
XCheck 'every Jamf call was a read' (-not @($script:JCalls | Where-Object { $_.Method -ne 'Get' -and $_.Uri -notlike '*/api/oauth/token' }).Count)
Remove-JamfSignIn

Write-Host "$script:XPass passed, $script:XFail failed"
