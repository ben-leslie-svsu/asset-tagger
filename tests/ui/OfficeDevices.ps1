# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# 47-SheetSync.ps1: IT's station shares the office school's Chromebooks (device
# fields only) through the Sheet; an Office station uses them. Made-up devices.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== OfficeDevices ==="
$wasG = $script:GoogleDevicesPath; $wasO = $script:OfficeDevicesPath; $wasMode = $cfg['StationMode']; $wasOu = $cfg['OfficeSchoolOu']
$t = Join-Path ([IO.Path]::GetTempPath()) ("ats-od-" + [guid]::NewGuid().ToString('N').Substring(0, 8)); $null = [IO.Directory]::CreateDirectory($t)
try {
    $script:GoogleDevicesPath = Join-Path $t 'google-devices.csv'; $script:OfficeDevicesPath = Join-Path $t 'office-devices.csv'
    $h = 'DeviceId,Serial,AssetId,Location,User,OU,Status,Model,OsVersion,AutoUpdateThrough,LastSync,Enrolled,LastUser,BootMode,UpdateState'
    [IO.File]::WriteAllLines($script:GoogleDevicesPath, @($h,
        'd1,SER1,1001,,9001,/Students/HS,ACTIVE,M,1,,,,someone@example.test,,',
        'd2,SER2,1002,,9002,/Students/HS/Grade 9,ACTIVE,M,1,,,,other@example.test,,',
        'd3,SER3,1003,,9003,/Students/HSX,ACTIVE,M,1,,,,x@example.test,,',
        'd4,SER4,1004,,9004,/Students/MS,ACTIVE,M,1,,,,y@example.test,,'))
    $cfg['StationMode'] = 'Full'; $cfg['OfficeSchoolOu'] = ''
    XCheck 'no office school: nothing written' ((Update-OfficeDevices) -eq 0 -and -not [IO.File]::Exists($script:OfficeDevicesPath))
    $cfg['OfficeSchoolOu'] = '/Students/HS'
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
    XCheck 'settings: the office school OU box' (& { $tc = New-Object System.Windows.Forms.TabControl; $u = Add-OfficeSettingsTab $tc; $ok = $u.OfficeOu -and $u.OfficeOu.Text -eq '/Students/HS'; $tc.Dispose(); $ok })
} finally {
    $script:GoogleDevicesPath = $wasG; $script:OfficeDevicesPath = $wasO; $cfg['StationMode'] = $wasMode; $cfg['OfficeSchoolOu'] = $wasOu
    try { [IO.Directory]::Delete($t, $true) } catch { }
}
Write-Host "OfficeDevices: $script:XPass passed, $script:XFail failed"
