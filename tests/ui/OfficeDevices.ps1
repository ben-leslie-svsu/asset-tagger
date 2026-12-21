# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# 47-SheetSync.ps1: IT's station shares the office school's Chromebooks (device
# fields only) through the Sheet; an Office station uses them. Made-up devices.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== OfficeDevices ==="
$wasG = $script:GoogleDevicesPath; $wasO = $script:OfficeDevicesPath; $wasMode = $cfg['StationMode']; $wasOu = $cfg['OfficeSchoolOus']
$t = Join-Path ([IO.Path]::GetTempPath()) ("ats-od-" + [guid]::NewGuid().ToString('N').Substring(0, 8)); $null = [IO.Directory]::CreateDirectory($t)
try {
    $script:GoogleDevicesPath = Join-Path $t 'google-devices.csv'; $script:OfficeDevicesPath = Join-Path $t 'office-devices.csv'
    $h = 'DeviceId,Serial,AssetId,Location,User,OU,Status,Model,OsVersion,AutoUpdateThrough,LastSync,Enrolled,LastUser,BootMode,UpdateState'
    $full = @($h,
        'd1,SER1,1001,,9001,/Students/HS,ACTIVE,M,1,,,,someone@example.test,,',
        'd2,SER2,1002,,9002,/Students/HS/Grade 9,ACTIVE,M,1,,,,other@example.test,,',
        'd3,SER3,1003,,9003,/Students/HSX,ACTIVE,M,1,,,,x@example.test,,',
        'd4,SER4,1004,,9004,/Students/MS,ACTIVE,M,1,,,,y@example.test,,')
    [IO.File]::WriteAllLines($script:GoogleDevicesPath, $full)
    $cfg['StationMode'] = 'Full'; $cfg['OfficeSchoolOus'] = @()
    XCheck 'no office school: nothing written' ((Update-OfficeDevices) -eq 0 -and -not [IO.File]::Exists($script:OfficeDevicesPath))
    $cfg['OfficeSchoolOus'] = @('/Students/HS')
    $n = Update-OfficeDevices
    $rows = @(Import-Csv -LiteralPath $script:OfficeDevicesPath)
    XCheck 'the school OU and its sub-OUs only' ($n -eq 2 -and (@($rows.Serial) -join ',') -eq 'SER1,SER2') "$n $(@($rows.Serial) -join ',')"
    XCheck 'no recent user in the shared list' (-not ([IO.File]::ReadAllText($script:OfficeDevicesPath) -match 'example\.test|LastUser'))
    $at = (Get-Item -LiteralPath $script:OfficeDevicesPath).LastWriteTimeUtc
    Start-Sleep -Milliseconds 1100
    $null = Update-OfficeDevices
    XCheck 'unchanged: not rewritten (no needless upload)' ((Get-Item -LiteralPath $script:OfficeDevicesPath).LastWriteTimeUtc -eq $at)
    XCheck 'the shared list is synced as office-chromebooks' ((Get-SheetListFiles)['office-chromebooks'] -eq $script:OfficeDevicesPath)
    Use-OfficeDevices
    XCheck 'IT''s station keeps its own Google list' (([IO.File]::ReadAllText($script:GoogleDevicesPath)) -match 'SER4')
    $cfg['StationMode'] = 'Office'
    XCheck 'an Office station never writes the list' ((Update-OfficeDevices) -eq 0)
    Use-OfficeDevices
    $g = @(Import-Csv -LiteralPath $script:GoogleDevicesPath)
    XCheck 'an Office station uses it as its Google list' ((@($g.Serial) -join ',') -eq 'SER1,SER2') (@($g.Serial) -join ',')
    # Back on IT's station, with its full Google list.
    [IO.File]::WriteAllLines($script:GoogleDevicesPath, $full)
    $cfg['StationMode'] = 'Full'; $cfg['OfficeSchoolOus'] = @('/Students/HS', '/Students/MS')
    XCheck 'two OUs ticked: both shared' ((Update-OfficeDevices) -eq 3)
    $tc = New-Object System.Windows.Forms.TabControl; $u = Add-OfficeSettingsTab $tc
    XCheck 'settings: a tick list of the Chromebook OUs, picked ones ticked' ($u.OfficeOu -is [System.Windows.Forms.CheckedListBox] -and $u.OfficeOu.Items.Count -eq 4 -and $u.OfficeOu.CheckedItems.Count -eq 2) "$($u.OfficeOu.Items.Count) $($u.OfficeOu.CheckedItems.Count)"
    $u.OfficeOu.SetItemChecked($u.OfficeOu.Items.IndexOf('/Students/MS'), $false)
    $why = Save-OfficeSettings $u
    XCheck 'saved: only the ticked OU' (-not $why -and (@($cfg['OfficeSchoolOus']) -join ';') -eq '/Students/HS') "$why $(@($cfg['OfficeSchoolOus']) -join ';')"
    XCheck 'the label is not cut off (two lines)' (@($u.Page.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] -and $_.Text -like 'Office school OUs*' })[0].Height -ge 30)
    $tc.Dispose()
    # Loaner OUs in Google join the loaner pool (IT's station).
    $fr = @($script:AssignedById.Keys | Where-Object { -not $script:IssuedByAsset.ContainsKey($_) -and -not (Get-DeviceCondition $_) -and -not (Test-LoanerDevice $_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Sort-Object | Select-Object -First 2)
    $snA = [string]$script:AssignedById[$fr[0]]; $snB = [string]$script:AssignedById[$fr[1]]
    $null = Add-LoanerToPool -AssetId $fr[1] -NoGoogle; $null = Remove-LoanerFromPool -AssetId $fr[1] -NoGoogle
    [IO.File]::WriteAllLines($script:GoogleDevicesPath, @($h,
        "l1,$snA,$($fr[0]),,,/Students/AMHS/Loaner Devices,ACTIVE,M,1,,,,,,",
        'l2,ZZLOAN2,ZZL-2,,,/Students/AMHS/Loaner Devices,ACTIVE,M,1,,,,,,',
        "l3,$snB,$($fr[1]),,,/Students/AMHS/Loaner Devices,ACTIVE,M,1,,,,,,",
        'l4,ZZLOAN4,ZZL-4,,,/Students/AMHS,ACTIVE,M,1,,,,,,',
        'l5,ZZLOAN5,ZZL-5,,,/Students/FES/Loaner Devices,ACTIVE,M,1,,,,,,'))
    $wasLou = $cfg['LoanerOu']
    $cfg['LoanerOu'] = ''
    XCheck 'no loaner OU picked: nothing pooled from Google' (@(Sync-LoanerOuPool).Count -eq 0)
    $cfg['LoanerOu'] = '/Students/AMHS/Loaner Devices'
    $cfg['StationMode'] = 'Office'
    XCheck 'Office station: loaner OUs not pooled there' (@(Sync-LoanerOuPool).Count -eq 0)
    $cfg['StationMode'] = 'Full'
    $got = @(Sync-LoanerOuPool)
    XCheck 'loaner OU: tagged one pooled, untagged one added and pooled' ((Test-LoanerDevice $fr[0]) -and (Test-LoanerDevice 'ZZL-2') -and $got.Count -eq 2) ($got -join ',')
    XCheck 'one taken out of the pool here, and one outside a loaner OU: left out' (-not (Test-LoanerDevice $fr[1]) -and -not $script:AssignedBySerial.ContainsKey('ZZLOAN4'))
    XCheck 'run again: nothing more' (@(Sync-LoanerOuPool).Count -eq 0)
    XCheck 'another school''s "Loaner" OU: not a loaner' (-not $script:AssignedBySerial.ContainsKey('ZZLOAN5') -and -not (Test-LoanerOuPath '/Students/FES/Loaner Devices') -and (Test-LoanerOuPath '/Students/AMHS/Loaner Devices/Carts'))
    $cfg['LoanerOu'] = $wasLou
} finally {
    $script:GoogleDevicesPath = $wasG; $script:OfficeDevicesPath = $wasO; $cfg['StationMode'] = $wasMode; $cfg['OfficeSchoolOus'] = $wasOu
    try { [IO.Directory]::Delete($t, $true) } catch { }
}
Write-Host "OfficeDevices: $script:XPass passed, $script:XFail failed"
