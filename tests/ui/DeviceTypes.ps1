# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Device types (25-DeviceTypes.ps1): the Type box in Tag devices, the Type
# column, right-click > Device type, and that only Chromebooks reach Google.
# Sandbox data only; Invoke-GoogleRequest is replaced below and counts calls.
# Made-up serials; no student names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
$script:XGetState = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance')
function XIsOn($c) { [bool]$script:XGetState.Invoke($c, @([int]2)) }
Write-Host "`n=== Device types ==="

if (Test-Path -LiteralPath $script:DeviceTypesPath) { Remove-Item -LiteralPath $script:DeviceTypesPath }
Initialize-DeviceTypes
$script:Calls = New-Object System.Collections.ArrayList
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:Calls.Add(@{ Method = $Method; Uri = $Uri })
    if ($Uri -like '*/token') { return [pscustomobject]@{ access_token = 'AT'; expires_in = 3599 } }
    return [pscustomobject]@{ chromeosdevices = @() }
}

# ---- the list of types and the default
XCheck 'five types, Chromebook first and the default' ((@(Get-DeviceTypes) -join ',') -eq 'Chromebook,iPad,Mac,Windows,Other' -and (Get-DefaultDeviceType) -eq 'Chromebook') (@(Get-DeviceTypes) -join ',')
$old = @($script:AssignedById.Keys | Sort-Object)[0]
XCheck 'a device tagged before types existed is a Chromebook' ((Get-DeviceType $old) -eq 'Chromebook' -and (Test-DeviceUsesGoogle $old)) (Get-DeviceType $old)
XCheck 'an asset ID on no device has no type' ((Get-DeviceType 'NO-SUCH-ID') -eq '')
XCheck 'only Chromebook is a Google type' ((Test-GoogleType 'Chromebook') -and -not (Test-GoogleType 'iPad') -and -not (Test-GoogleType 'Mac') -and -not (Test-GoogleType 'Windows') -and -not (Test-GoogleType 'Other'))
XCheck 'typed type spelt as the list spells it' ((Resolve-DeviceTypeName ' ipad ') -eq 'iPad' -and (Resolve-DeviceTypeName 'Hotspot') -eq 'Hotspot')

# ---- the Type box
Set-ScanMode 'Tag' -Quiet
XCheck 'Type box shown in Tag devices, starts on Chromebook' ((XIsOn $cboType) -and [string]$cboType.SelectedItem -eq 'Chromebook' -and $script:TagType -eq 'Chromebook') "$([string]$cboType.SelectedItem)"
XCheck '  it holds the five types' ((@($cboType.Items | ForEach-Object { [string]$_ }) -join ',') -eq 'Chromebook,iPad,Mac,Windows,Other')
XCheck '  it takes the slot of OUs..., which Tag devices hides' (-not (XIsOn $btnOus) -and $cboType.Left -eq $btnOus.Left)
Set-ScanMode 'HandOut' -Quiet
XCheck '  hidden in Hand out' (-not (XIsOn $cboType))
Set-ScanMode 'CheckIn' -Quiet
XCheck '  hidden in Check in' (-not (XIsOn $cboType))
Set-ScanMode 'Tag' -Quiet

# ---- tagging an iPad and a Chromebook
Confirm-TagType 'iPad'
XCheck 'picking iPad: says station only' ($script:TagType -eq 'iPad' -and $lblStatus.Text -eq 'DEVICE TYPE' -and $lblStatusSub.Text -match 'recorded as iPad' -and $lblStatusSub.Text -match 'station only') $lblStatusSub.Text
$q0 = @($script:Queue)[0]
Invoke-Scan 'DTIPAD0001'
$ipad = $script:AssignedBySerial['DTIPAD0001']
XCheck 'iPad tagged with the next ID' ($ipad -and $ipad -eq $q0) "$ipad / $q0"
XCheck '  banner says Recorded as iPad' ($lblStatusSub.Text -match 'Recorded as iPad\.') $lblStatusSub.Text
$rows = @(Import-Csv -LiteralPath $script:DeviceTypesPath)
XCheck '  one row in device-types.csv' ($rows.Count -eq 1 -and $rows[0].Serial -eq 'DTIPAD0001' -and $rows[0].Type -eq 'iPad' -and $rows[0].AssetID -eq $ipad) "$($rows.Count)"
XCheck '  its type is iPad, not a Google device' ((Get-DeviceType $ipad) -eq 'iPad' -and -not (Test-DeviceUsesGoogle $ipad))
XCheck '  Type column shows iPad, after Serial' ($script:ItemById[$ipad].SubItems[8].Text -eq 'iPad' -and $lvPool.Columns[8].Text -eq 'Type' -and $lvPool.Columns[8].DisplayIndex -eq 3) $script:ItemById[$ipad].SubItems[8].Text
XCheck '  Find matches the type' ((Get-RowHay $ipad) -match 'iPad')
Confirm-TagType 'Chromebook'
Invoke-Scan 'DTCHROME01'
$cb = $script:AssignedBySerial['DTCHROME01']
XCheck 'Chromebook tagged: no row written, banner says nothing of a type' ($cb -and @(Import-Csv -LiteralPath $script:DeviceTypesPath).Count -eq 1 -and $lblStatusSub.Text -notmatch 'Recorded as') $lblStatusSub.Text
XCheck '  its type is Chromebook' ((Get-DeviceType $cb) -eq 'Chromebook' -and $script:ItemById[$cb].SubItems[8].Text -eq 'Chromebook')

# ---- Google is never told about an iPad
$cfg['UpdateGoogleOnHandOut'] = $true
$script:Calls.Clear()
$r = Invoke-StationGoogleSync -AssetId $ipad -Kind 'HandOut'
XCheck 'hand-out sync of an iPad: nothing sent, nothing to retry' ($r.Ok -and $r.Text -eq '' -and $script:Calls.Count -eq 0 -and -not (Get-GooglePending).ContainsKey($ipad)) "$($script:Calls.Count) $($r.Text)"
$r = Invoke-CartGoogleSync $ipad
XCheck 'cart sync of an iPad: nothing sent' ($r -eq '' -and $script:Calls.Count -eq 0) "$r"
Add-GooglePendingRow $ipad 'DTIPAD0001' 'HandOut' 'pending' 'test'
XCheck '  (put on the retry list by hand)' ((Get-GooglePending).ContainsKey($ipad))
$r = Invoke-StationGoogleSync -AssetId $ipad -Kind 'HandOut'
XCheck '  the next sync takes it off the list, still sends nothing' (-not (Get-GooglePending).ContainsKey($ipad) -and $script:Calls.Count -eq 0)
$g = Get-LiveGoogleDevice (Resolve-ManageTarget $ipad)
XCheck 'Manage look-up of an iPad: station only, no call' (-not $g.Device -and $g.StationOnly -and $g.Problem -match 'iPad is tracked at the station only' -and $script:Calls.Count -eq 0) $g.Problem
$tx = Get-ManageStationText (Resolve-ManageTarget $ipad)
XCheck '  Manage > Device station side says the type' ($tx -match 'Type:\s+iPad \(station only, not in Google\)') $tx
$tx = Get-ManageStationText (Resolve-ManageTarget $cb)
XCheck '  and a Chromebook''s says Chromebook' ($tx -match 'Type:\s+Chromebook' -and $tx -notmatch 'station only') $tx

# ---- audits
$row = Get-AuditRow $ipad
XCheck 'audit row of an iPad: station only, no Not in Google flag' ($row.StationOnly -and $row.Type -eq 'iPad' -and -not @($row.Flags).Count -and $script:Calls.Count -eq 0) (@($row.Flags) -join ';')
$cells = @(Get-AuditCells $row)
XCheck '  its status cell says iPad: station only' ($cells.Count -eq 10 -and $cells[3] -eq 'iPad: station only') ($cells -join '|')
$ap = Join-Path $script:AuditsDir 'audit-devicetypes-test.csv'
if (Test-Path -LiteralPath $ap) { Remove-Item -LiteralPath $ap }
Add-AuditFileRow $ap $row
$back = @(Read-AuditFile $ap)
XCheck '  saved and read back as station only' ($back.Count -eq 1 -and $back[0].StationOnly -and $back[0].Type -eq 'iPad' -and -not $back[0].Device -and -not @($back[0].Flags).Count) "$($back.Count)"
$page = Export-AuditPage $back
XCheck '  the page counts it as station only, not NOT FOUND' ((Get-Content -LiteralPath $page.Path -Raw) -match 'iPad: station only 1' -and (Get-Content -LiteralPath $page.Path -Raw) -notmatch 'NOT FOUND') $page.Path
Remove-Item -LiteralPath $page.Path -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $ap -ErrorAction SilentlyContinue

# ---- changing a tagged device's type
$r = Set-DevicesType -AssetIds @($cb, $ipad, 'NO-SUCH-ID') -Type 'Windows'
XCheck 'set two devices to Windows (one unknown skipped)' ($r.Changed -eq 2 -and $r.Skipped -eq 1 -and (Get-DeviceType $cb) -eq 'Windows' -and (Get-DeviceType $ipad) -eq 'Windows') "$($r.Changed) $($r.Same) $($r.Skipped)"
XCheck '  the rows show Windows' ($script:ItemById[$cb].SubItems[8].Text -eq 'Windows')
$r = Set-DevicesType -AssetIds @($cb) -Type 'Windows'
XCheck '  setting it again changes nothing' ($r.Changed -eq 0 -and $r.Same -eq 1 -and @(Import-Csv -LiteralPath $script:DeviceTypesPath).Count -eq 3)
$r = Set-DevicesType -AssetIds @($cb) -Type 'chromebook'
XCheck '  back to Chromebook: a Google device again' ((Get-DeviceType $cb) -eq 'Chromebook' -and (Test-DeviceUsesGoogle $cb))
Initialize-DeviceTypes
XCheck 'types read back from the file (the last row wins)' ((Get-DeviceType $cb) -eq 'Chromebook' -and (Get-DeviceType $ipad) -eq 'Windows')
try { [void](Set-DeviceType -AssetId 'NO-SUCH-ID' -Type 'iPad'); XCheck 'a device with no serial is refused' $false } catch { XCheck 'a device with no serial is refused' ($_.Exception.Message -match 'on no device') $_.Exception.Message }

# ---- right-click menu and backups
$mi = @($cmPool.Items | Where-Object { $_.Text -eq 'Device type' })
XCheck 'right-click > Device type lists the five types' ($mi.Count -eq 1 -and (@($mi[0].DropDownItems | ForEach-Object { $_.Text }) -join ',') -eq 'Chromebook,iPad,Mac,Windows,Other')
XCheck 'backups include device-types.csv' (@(Get-BackupFiles) -contains $script:DeviceTypesPath)
XCheck 'list cache notices device-types.csv' ((Get-Content -LiteralPath (Join-Path $script:AppRoot 'lib\station\10-MainWindow.ps1') -Raw) -match "'device-types.csv'")

$cfg['UpdateGoogleOnHandOut'] = $false
Write-Host "$script:XPass passed, $script:XFail failed"
