# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Changing iPads and Macs in Jamf (29-JamfEdit.ps1): Edit checked, Fix asset
# tags (both ways), Mark retired, Manage > Update Jamf... and the Manage batch
# Update Jamf. Jamf is faked; made-up serials, tags and buildings; no student
# names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== JamfEdit ==="
function Invoke-GoogleRequest { param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json) throw 'Google is not part of this test.' }
function Confirm-ManageAction([string]$Title, [string]$Text) { $script:Asked = "$Title|$Text"; return $script:Answer }
$script:Answer = $true

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not (Get-DeviceCart $_) } | Select-Object -First 6)
XCheck 'six free tagged devices' ($free.Count -eq 6)
$script:Je_d1, $script:Je_d2, $script:Je_d3, $script:Je_d4, $script:Je_d5, $script:Je_h = $free
# Handed out, in memory only (a made-up student ID); Initialize-Data drops it.
$heldAs = @{ StudentId = '900099'; Name = 'Made Up' }
$script:IssuedByAsset[$script:Je_h] = $heldAs
$script:JeSn = @{}; foreach ($a in $free) { $script:JeSn[$a] = [string]$script:AssignedById[$a] }
[void](Set-DevicesType -AssetIds @($script:Je_d1, $script:Je_d2, $script:Je_d4, $script:Je_d5, $script:Je_h) -Type 'iPad')
[void](Set-DevicesType -AssetIds @($script:Je_d3) -Type 'Mac')

# Jamf's saved copy, written as a refresh would.
$copyRows = @(
    @{ Kind = 'mobile'; JamfId = '11'; Serial = $script:JeSn[$script:Je_d1]; AssetTag = $script:Je_d1; Building = 'Main'; Room = '114' }
    @{ Kind = 'mobile'; JamfId = '12'; Serial = $script:JeSn[$script:Je_d2]; AssetTag = 'JE-OLD-2'; Building = 'Main'; Room = '' }
    @{ Kind = 'computer'; JamfId = '13'; Serial = $script:JeSn[$script:Je_d3]; AssetTag = ''; Building = ''; Room = 'Lab 2'; PoNumber = 'PO-1' }
    @{ Kind = 'mobile'; JamfId = '15'; Serial = $script:JeSn[$script:Je_d5]; AssetTag = 'JE-NEW-5'; Building = 'Main'; Room = '' }
    @{ Kind = 'mobile'; JamfId = '16'; Serial = $script:JeSn[$script:Je_h]; AssetTag = 'JE-OLD-H'; Building = 'Main'; Room = '' }
    @{ Kind = 'mobile'; JamfId = '17'; Serial = 'JENEW0001'; AssetTag = 'JE-9001'; Building = 'Main'; Room = '' }
)
$lines = @(($script:JamfDeviceColumns -join ','))
foreach ($r in $copyRows) { $lines += (($script:JamfDeviceColumns | ForEach-Object { ConvertTo-CsvField ([string]$r[$_]) }) -join ',') }
Write-TextFileAtomic -Path $script:JamfDevicesPath -Lines $lines
$copyAt = [IO.File]::GetLastWriteTimeUtc($script:JamfDevicesPath)

$script:FakeBld = @('Main', 'North School')
$script:JPut = New-Object System.Collections.ArrayList
$script:JPutFail = ''
$script:JCalls = New-Object System.Collections.ArrayList
function Invoke-JamfRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Xml)
    [void]$script:JCalls.Add(@{ Method = $Method; Uri = $Uri; Token = $Token })
    if ($Uri -like '*/api/oauth/token') {
        if ("$Body" -match 'client_id=client-abc&client_secret=good-secret') { return [pscustomobject]@{ access_token = 'JT-1'; expires_in = 1199 } }
        if ("$Body" -match 'client_id=client-rw&client_secret=write-secret') { return [pscustomobject]@{ access_token = 'JW-1'; expires_in = 1199 } }
        throw 'bad client'
    }
    if ($Method -eq 'Put') {
        if ($Token -ne 'JW-1') { throw "a change without the update client: $Uri" }
        if (-not $Xml) { throw 'not XML' }
        if ($script:JPutFail) { throw (New-Object System.Exception($script:JPutFail)) }
        [void]$script:JPut.Add(@{ Uri = $Uri; Body = [xml]"$Body" })
        return ''
    }
    if ($Method -ne 'Get') { throw "unexpected $Method $Uri" }
    if ($Uri -like '*/JSSResource/buildings') { return [pscustomobject]@{ buildings = @($script:FakeBld | ForEach-Object { [pscustomobject]@{ id = 1; name = $_ } }) } }
    if ($Uri -match '/JSSResource/computers/serialnumber/(.+)$' -and [Uri]::UnescapeDataString($Matches[1]) -eq $script:JeSn[$script:Je_d3]) {
        return [pscustomobject]@{ computer = [pscustomobject]@{
            general = [pscustomobject]@{ id = 13; name = 'Mac test'; serial_number = $script:JeSn[$script:Je_d3]; asset_tag = $script:Je_d3; remote_management = [pscustomobject]@{ managed = $true }; last_contact_time_epoch = 0; report_date_epoch = 0 }
            hardware = [pscustomobject]@{ model = 'MacBook Air'; os_version = '15.2'; os_build = '24C101' }
            location = [pscustomobject]@{ username = 'made-up-user'; building = 'North School'; room = 'Lab 2' }
            purchasing = [pscustomobject]@{ po_number = 'PO-1' } } }
    }
    if ($Uri -match '/JSSResource/(mobiledevices|computers)/serialnumber/') { return $null }
    throw "unexpected call $Method $Uri"
}
function XPutFor([string]$Serial) { return @($script:JPut | Where-Object { $_.Uri -like "*/serialnumber/$([Uri]::EscapeDataString($Serial))" }) }
function XCheckRows($u, [string[]]$Serials) { foreach ($it in $u.List.Items) { $it.Checked = ($Serials -contains $it.Tag.Serial) } }

# ---- read-only sign-in: nothing can be changed
Save-JamfSignIn -Url 'https://example-district.jamfcloud.com' -ClientId 'client-abc' -Secret 'good-secret'
Show-JamfDevicesWindow -Test {
    param($u)
    XCheck 'window: Edit checked, Fix asset tags, Mark retired buttons' ($u.Edit.Text -eq 'Edit checked...' -and $u.FixTags.Text -eq 'Fix asset tags...' -and $u.Retire.Text -eq 'Mark retired...')
    $bs = @($u.Edit, $u.FixTags, $u.Retire, $u.Refresh, $u.Age)
    $ov = @(); for ($i = 0; $i -lt $bs.Count; $i++) { for ($j = $i + 1; $j -lt $bs.Count; $j++) { if ($bs[$i].Bounds.IntersectsWith($bs[$j].Bounds)) { $ov += "$($bs[$i].Text) x $($bs[$j].Text)" } } }
    XCheck '  they don''t overlap, captions fit' (-not $ov.Count -and -not @(@($u.Edit, $u.FixTags, $u.Retire) | Where-Object { [System.Windows.Forms.TextRenderer]::MeasureText($_.Text, $_.Font).Width -gt ($_.Width - 8) }).Count) ($ov -join '; ')
    & $u.DoEdit -Set @{ Room = 'X' } -Yes
    XCheck 'nothing checked: says so' ($u.Result -eq 'Check the devices first.') $u.Result
    XCheckRows $u @($script:JeSn[$script:Je_d1])
    & $u.DoEdit -Set @{ Room = 'X' } -Yes
    XCheck 'no update client: says so, nothing sent' ($u.Result -like 'No Jamf update client saved*' -and -not $script:JPut.Count) $u.Result
}

# ---- with the update client
Save-JamfSignIn -Url 'https://example-district.jamfcloud.com' -ClientId 'client-abc' -Secret 'good-secret' -WriteClientId 'client-rw' -WriteSecret 'write-secret'
Show-JamfDevicesWindow -Test {
    param($u)
    XCheckRows $u @($script:JeSn[$script:Je_d1], $script:JeSn[$script:Je_d2], $script:JeSn[$script:Je_d3], $script:JeSn[$script:Je_d4])
    & $u.DoEdit -Set @{ Building = 'North School'; Room = 'Lab 9' } -Yes
    XCheck 'Edit checked: 3 sent, the one not in Jamf left' ($script:JPut.Count -eq 3 -and $u.Result -like 'Edit in Jamf: 3 changed in Jamf.*' -and $u.Result -match "SKIPPED $([regex]::Escape($script:Je_d4)).*not in Jamf") $u.Result
    $x1 = @(XPutFor $script:JeSn[$script:Je_d1])[0]; $x3 = @(XPutFor $script:JeSn[$script:Je_d3])[0]
    XCheck '  an iPad: building and room only' ($x1.Uri -like '*/JSSResource/mobiledevices/serialnumber/*' -and $x1.Body.mobile_device.location.building -eq 'North School' -and $x1.Body.mobile_device.location.room -eq 'Lab 9' -and -not $x1.Body.mobile_device.general -and -not $x1.Body.mobile_device.location.username) "$($script:JPut.Count) | $(@($script:JPut | ForEach-Object { $_.Uri }) -join ' ; ') | $($x1.Body.OuterXml)"
    XCheck '  a Mac: the computers record' ($x3.Uri -like '*/JSSResource/computers/serialnumber/*' -and $x3.Body.computer.location.building -eq 'North School')
    $c1 = @((Read-JamfDeviceCopy).Devices | Where-Object { $_.Serial -eq $script:JeSn[$script:Je_d1] })[0]
    XCheck '  the saved copy shows it, keeps its date' ($c1.Building -eq 'North School' -and $c1.Room -eq 'Lab 9' -and [IO.File]::GetLastWriteTimeUtc($script:JamfDevicesPath) -eq $copyAt)
    XCheck '  the window shows it' (@($u.Rows | Where-Object { $_.Serial -eq $script:JeSn[$script:Je_d2] -and $_.Building -eq 'North School' }).Count -eq 1)
    $ch = @(Import-Csv -LiteralPath $script:JamfChangesPath | Where-Object { $_.Serial -eq $script:JeSn[$script:Je_d1] })
    XCheck '  each field in jamf-changes.csv' (@($ch | Where-Object { $_.Field -eq 'Building' -and $_.Before -eq 'Main' -and $_.After -eq 'North School' -and $_.Result -eq 'sent' }).Count -eq 1 -and @($ch | Where-Object { $_.Field -eq 'Room' }).Count -eq 1)

    $script:JPut.Clear()
    XCheckRows $u @($script:JeSn[$script:Je_d1], $script:JeSn[$script:Je_d2], $script:JeSn[$script:Je_d3])
    & $u.DoEdit -Set @{ Building = 'North School'; Room = 'Lab 9' } -Yes
    XCheck '  again: already so, nothing sent' (-not $script:JPut.Count -and $u.Result -like 'Edit in Jamf: 0 changed in Jamf, 3 already so.*') $u.Result
    $script:Answer = $false
    XCheckRows $u @($script:JeSn[$script:Je_d1])
    & $u.DoEdit -Set @{ PoNumber = 'PO-9' }
    XCheck '  asked first; no sends nothing' (-not $script:JPut.Count -and $script:Asked -like 'Edit in Jamf|Set PO number to PO-9 in Jamf for 1 of the 1 checked device?*') $script:Asked
    $script:Answer = $true
    & $u.DoEdit -Set @{ Building = 'Nowhere' } -Yes
    XCheck '  a building Jamf hasn''t: refused' (-not $script:JPut.Count -and $u.Result -like "NOTHING CHANGED: Jamf has no building named 'Nowhere'*") $u.Result
    & $u.DoEdit -Set @{ PoNumber = 'PO-<9>&' } -Yes
    XCheck '  special characters are escaped' (@(XPutFor $script:JeSn[$script:Je_d1])[0].Body.mobile_device.purchasing.po_number -eq 'PO-<9>&')

    $script:JPut.Clear(); $script:JPutFail = 'Jamf refused it (409).'
    XCheckRows $u @($script:JeSn[$script:Je_d1], $script:JeSn[$script:Je_d2])
    & $u.DoEdit -Set @{ Room = 'Lab 10' } -Yes
    $script:JPutFail = ''
    XCheck 'Jamf refuses: said so, logged failed, copy unchanged' ($u.Result -like 'Edit in Jamf: 0 changed in Jamf, 2 failed.*' -and $u.Result -match 'FAILED .*409' -and @(Import-Csv -LiteralPath $script:JamfChangesPath | Where-Object { $_.After -eq 'Lab 10' -and $_.Result -like 'failed:*409*' }).Count -eq 2 -and @((Read-JamfDeviceCopy).Devices | Where-Object { $_.Room -eq 'Lab 10' }).Count -eq 0) $u.Result

    # ---- Fix asset tags
    $script:JPut.Clear()
    XCheckRows $u @($script:JeSn[$script:Je_d1], $script:JeSn[$script:Je_d2], $script:JeSn[$script:Je_d3], $script:JeSn[$script:Je_d4])
    & $u.DoFix -Way 'ToJamf' -Yes
    $x2 = @(XPutFor $script:JeSn[$script:Je_d2])[0]; $x3 = @(XPutFor $script:JeSn[$script:Je_d3])[0]
    XCheck 'Fix asset tags, to Jamf: the two that differ' ($script:JPut.Count -eq 2 -and $x2.Body.mobile_device.general.asset_tag -eq $script:Je_d2 -and $x3.Body.computer.general.asset_tag -eq $script:Je_d3 -and $u.Result -like 'Asset tags sent to Jamf: 2 changed in Jamf.*' -and $u.Result -match 'already the same' -and $u.Result -match 'not in Jamf') $u.Result
    XCheck '  now In ATS' (@($u.Rows | Where-Object { $_.Serial -in $script:JeSn[$script:Je_d2], $script:JeSn[$script:Je_d3] -and $_.StatusKey -eq 'InAts' }).Count -eq 2)

    $script:JPut.Clear()
    XCheckRows $u @($script:JeSn[$script:Je_d5], $script:JeSn[$script:Je_h], $script:JeSn[$script:Je_d1])
    & $u.DoFix -Way 'ToAts' -Yes
    XCheck 'Fix asset tags, to the station: Jamf''s tag on the serial now' ($script:AssignedBySerial[$script:JeSn[$script:Je_d5]] -eq 'JE-NEW-5' -and -not $script:AssignedById.ContainsKey($script:Je_d5) -and $u.Result -like "Jamf's asset tags taken into the station: 1 changed.*" -and $u.Result -match 'Print new labels') $u.Result
    XCheck '  the type stays with the device; nothing sent to Jamf' ((Get-DeviceType 'JE-NEW-5') -eq 'iPad' -and -not $script:JPut.Count)
    XCheck '  a handed-out device is refused' ($script:AssignedById.ContainsKey($script:Je_h) -and $u.Result -match 'handed out at the station: check it in first')
    $vr = @(Import-Csv -LiteralPath $script:AssignPath | Where-Object { $_.AssetID -eq $script:Je_d5 -and $_.Status -eq 'Void' })
    XCheck '  the old ID voided with why' (@($vr | Where-Object { $_.Notes -like 'asset tag changed to JE-NEW-5 to match Jamf Pro' }).Count -eq 1) "$($vr.Count)"

    # ---- Mark retired
    $script:IssuedByAsset[$script:Je_h] = $heldAs
    $script:JPut.Clear()
    XCheckRows $u @($script:JeSn[$script:Je_d1], $script:JeSn[$script:Je_h])
    & $u.DoRetire -Comment 'Cracked screens' -Yes
    XCheck 'Mark retired: no Recycled building in Jamf: refused' (-not $script:JPut.Count -and $u.Result -like "NOTHING CHANGED: Jamf has no building named 'Recycled'*") $u.Result
    $script:FakeBld = @('Main', 'North School', 'Recycled'); $script:JamfBuildings = $null
    & $u.DoRetire -Comment '  ' -Yes
    XCheck '  no reason: refused' (-not $script:JPut.Count -and $u.Result -like 'NOTHING CHANGED: Type why*') $u.Result
    & $u.DoRetire -Comment 'Cracked screens' -Yes
    $r1 = @(XPutFor $script:JeSn[$script:Je_d1])[0].Body.mobile_device.location
    XCheck '  building Recycled, room and username cleared' ($script:JPut.Count -eq 2 -and $r1.building -eq 'Recycled' -and $r1.room -eq '' -and $null -ne $r1.username -and $r1.username -eq '') $r1.OuterXml
    $cd = Get-DeviceCondition $script:Je_d1
    XCheck '  Decommissioned at the station, with the reason' ($cd -and $cd.Status -eq 'Decommissioned' -and $cd.Note -eq 'Retired (Jamf building Recycled): Cracked screens') "$($cd.Status) | $($cd.Note)"
    XCheck '  the handed-out one: Jamf told, not marked here' (-not (Get-DeviceCondition $script:Je_h) -and $u.Result -match "$([regex]::Escape($script:Je_h)) is handed out") $u.Result
}

# ---- Manage > Device: Update Jamf...
$script:JPut.Clear()
Set-WorkType 'Mac' -Quiet
$mu = New-ManageWindow -Device $script:Je_d3
$null = $mu.Form.Handle
& $mu.DoFind
XCheck 'Manage, a Mac in Jamf: Update Jamf... on' ($mu.DevUpdate.Text -eq 'Update Jamf...' -and $mu.DevUpdate.Enabled -and $mu.GoogleDev.Text -like 'IN JAMF*') "$($mu.DevUpdate.Text) $($mu.DevUpdate.Enabled) | $($mu.GoogleDev.Text)"
XCheck '  the heading says In Jamf' ($mu.GoogleHead.Text -eq 'In Jamf') $mu.GoogleHead.Text
$w = & $mu.DoDevUpdate -NoShow
$ur = @($w.Rows | Where-Object { $_.Field -eq 'Username' })[0]
XCheck '  the window: username not read, cleared' ($w -and $w.List.Items.Count -ge 2 -and @($w.List.Items | Where-Object { $_.Tag.Field -eq 'Username' -and $_.SubItems[1].Text -eq '(not read)' -and $_.Checked }).Count -eq 1 -and $ur.Send)
# Building and room by hand.
$n0 = $w.List.Items.Count; $script:JeMacNow = $w.Device
XCheck '  building list from Jamf, starts as above' ($w.Building.Enabled -and $w.Building.Items.Contains('North School') -and $w.Building.SelectedIndex -eq 0) "$($w.Building.Items.Count)"
$script:JeB = if ("$($script:JeMacNow.Building)" -eq 'Main') { 'Recycled' } else { 'Main' }
$w.Building.SelectedItem = $script:JeB
$br = @($w.List.Items | Where-Object { $_.Tag.Field -eq 'Building' })[0]
XCheck '  picked building: a ticked row' ($br -and $br.Checked -and $br.SubItems[2].Text -eq $script:JeB -and $br.Tag.Send -and $w.Send.Enabled) "$($br.SubItems[2].Text) chk=$($br.Checked) send=$($br.Tag.Send) now=$($br.Tag.Now)"
$w.Room.Text = 'Lab 7'
$rr = @($w.List.Items | Where-Object { $_.Tag.Field -eq 'Room' })[0]
XCheck '  typed room: a ticked row' ($rr -and $rr.Checked -and $rr.SubItems[2].Text -eq 'Lab 7' -and $rr.Tag.Send) "$($w.List.Items.Count) $(if ($rr) { "$($rr.SubItems[2].Text) chk=$($rr.Checked) now=$($rr.Tag.Now)" })"
$w.Room.Text = ''
XCheck '  room box emptied: row gone again' (-not @($w.List.Items | Where-Object { $_.Tag.Field -eq 'Room' }).Count -and -not @($w.Rows | Where-Object { $_.Field -eq 'Room' }).Count)
$w.Building.SelectedIndex = 0
XCheck '  building back to as above: as it was' ($w.List.Items.Count -eq $n0 -or -not @($w.List.Items | Where-Object { $_.Tag.Field -eq 'Building' -and $_.Checked -and $_.Tag.New -eq $script:JeB }).Count) "$($w.List.Items.Count)"
$w.Building.SelectedItem = $script:JeB; $w.Room.Text = ' Lab 7 '
& $w.DoSend
$xu = @(XPutFor $script:JeSn[$script:Je_d3])[0]
XCheck '  Send to Jamf: sent, said so' ($w.Result.Ok -and $w.Result.Text -like 'SENT TO JAMF:*Username*' -and $xu.Body.computer.location.username -eq '' -and -not $xu.Body.computer.general) $w.Result.Text
XCheck '  building and room sent' ($xu.Body.computer.location.building -eq $script:JeB -and $xu.Body.computer.location.room -eq 'Lab 7' -and -not $w.Building.Enabled -and -not $w.Room.Enabled) "$($xu.Body.computer.location.building)|$($xu.Body.computer.location.room)"
$w.Dialog.Dispose()
Set-WorkType 'iPad' -Quiet
$mu.Dev.Text = $script:Je_d2; & $mu.DoFind
XCheck '  an iPad Jamf doesn''t have: Update Google... off' ($mu.DevUpdate.Text -eq 'Update Google...' -and -not $mu.DevUpdate.Enabled -and $mu.GoogleDev.Text -like 'NOT IN JAMF*') "$($mu.DevUpdate.Text) | $($mu.GoogleDev.Text)"
XCheck '  the heading still says In Jamf' ($mu.GoogleHead.Text -eq 'In Jamf') $mu.GoogleHead.Text
$mu.Dev.Text = ''; & $mu.DoFind
XCheck '  cleared: back to In Google Admin' ($mu.GoogleHead.Text -eq 'In Google Admin') $mu.GoogleHead.Text

# ---- Manage > Batch: Update Jamf
$script:JPut.Clear()
Set-WorkType 'Mac' -Quiet
[void](Set-DevicesType -AssetIds @($script:Je_d4) -Type 'Mac')
$mu.List.Text = "$script:Je_d3`r`n$script:Je_d4"
$mu.Action.SelectedItem = 'Update Jamf (iPads and Macs)'
XCheck 'batch: Update Jamf is an action' ($mu.Action.SelectedItem -eq 'Update Jamf (iPads and Macs)')
& $mu.DoBatch
XCheck '  one sent, one not in Jamf' ($mu.BatchResult.Text -like 'Update Jamf: 1 done, 1 failed*' -and $mu.BatchResult.Text -match 'Not in Jamf' -and @(XPutFor $script:JeSn[$script:Je_d3]).Count -eq 1 -and $script:Asked -like 'Update Jamf|*') $mu.BatchResult.Text
$mu.Form.Dispose()

XCheck 'every change used the update client; never a delete or a command' (-not @($script:JCalls | Where-Object { $_.Method -notin 'Get', 'Put', 'Post' -or ($_.Method -eq 'Post' -and $_.Uri -notlike '*/api/oauth/token') -or $_.Uri -match 'command' }).Count)
Remove-JamfSignIn
Write-Host "$script:XPass passed, $script:XFail failed"
