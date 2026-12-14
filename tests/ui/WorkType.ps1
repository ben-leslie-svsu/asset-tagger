# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Working on (27-WorkType.ps1): Hand out, Check in and Manage show and act on
# one device type; audits take every type. No student names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XBan { "$($lblStatus.Text) | $($lblStatusSub.Text)" -replace '\d{5,}', '#' }
Write-Host "`n=== WorkType ==="
function Invoke-GoogleRequest { param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json) throw 'Google is not part of this test.' }
$cfg['UpdateGoogleOnHandOut'] = $false

XCheck 'starts on Chromebook' ($script:WorkType -eq 'Chromebook' -and [string]$cboWork.SelectedItem -eq 'Chromebook')
XCheck 'the box is in the menu bar, right-aligned, with its label' ($mnuMain.Items.Contains($cboWork) -and $mnuMain.Items.Contains($lblWork) -and $cboWork.Alignment -eq 'Right' -and $lblWork.Text -eq 'Working on:')
XCheck '  it lists every type' ((@($cboWork.Items | ForEach-Object { [string]$_ }) -join ',') -eq (@(Get-DeviceTypes) -join ','))

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not (Get-DeviceCart $_) } | Select-Object -First 2)
XCheck 'two free tagged devices' ($free.Count -eq 2)
$cb, $ip = $free
[void](Set-DevicesType -AssetIds @($ip) -Type 'iPad')
$stu = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Select-Object -First 1)[0]
XCheck 'a student with no device' ([bool]$stu)

# ---- Hand out on Chromebooks
Set-ScanMode 'HandOut' -Quiet
Build-PoolView
$ids = @(Get-ListIds)
# (Get-ListIds also keeps only the picked OUs, so the filter is checked on its own too.)
XCheck 'Hand out on Chromebook: keeps the Chromebook, not the iPad' (((@(Select-WorkTypeIds @($cb, $ip)) -join ',') -eq $cb) -and ($ids -notcontains $ip)) "sel=$((@(Select-WorkTypeIds @($cb, $ip)) | ForEach-Object { if ($_ -eq $cb) { 'cb' } elseif ($_ -eq $ip) { 'ip' } else { '?' } }) -join ',') inlist=$($ids -contains $ip)" 
Invoke-Scan $stu
Invoke-Scan ([string]$script:AssignedById[$ip])
XCheck 'scanning the iPad: WRONG DEVICE TYPE, not handed out' ($lblStatus.Text -eq 'WRONG DEVICE TYPE' -and $lblStatusSub.Text -match 'is an iPad; the station is working on Chromebook' -and -not $script:IssuedByAsset.ContainsKey($ip)) (XBan)
Clear-PendingStudent

# ---- switch to iPad
Set-WorkType 'iPad'
XCheck 'pick iPad: saved, banner says so, Tag devices follows' ($script:WorkType -eq 'iPad' -and $cfg.WorkingType -eq 'iPad' -and $lblStatus.Text -eq 'WORKING ON: IPAD' -and $script:TagType -eq 'iPad' -and [string]$cboType.SelectedItem -eq 'iPad') (XBan)
$ids = @(Get-ListIds)
XCheck '  the list now keeps the iPad, not the Chromebook' (((@(Select-WorkTypeIds @($cb, $ip)) -join ',') -eq $ip) -and ($ids -notcontains $cb))
XCheck '  and nothing of another type' (-not @($ids | Where-Object { $t = Get-DeviceType "$_"; $t -and $t -ne 'iPad' }).Count)
XCheck '  shown rows match' (-not @($script:ItemById.Keys | Where-Object { $lvPool.Items.Contains($script:ItemById[$_]) -and (Get-DeviceType $_) -and (Get-DeviceType $_) -ne 'iPad' }).Count)
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan ([string]$script:AssignedById[$cb])
XCheck 'Check in on iPad, scanning a Chromebook: WRONG DEVICE TYPE' ($lblStatus.Text -eq 'WRONG DEVICE TYPE' -and $lblStatusSub.Text -match 'is a Chromebook; the station is working on iPad' -and -not $script:PendingDevice) (XBan)

# ---- Manage
$u = New-ManageWindow
$u.Dev.Text = $cb
& $u.DoFind
XCheck 'Manage > Device on iPad, a Chromebook: says so, nothing to act on' ($u.Station.Text -like 'WRONG DEVICE TYPE*' -and -not $u.Target) $u.Station.Text
$u.Dev.Text = $ip
& $u.DoFind
XCheck '  an iPad shows as usual' ($u.Target -and $u.Target.AssetId -eq $ip -and $u.Station.Text -notlike 'WRONG*')
$u.List.Text = "$ip`r`n$cb"
& $u.DoBatch
XCheck 'a batch with a Chromebook in it: nothing done, says which' ($u.BatchResult.Text -like "NOTHING DONE: the station is working on iPad*$cb (Chromebook)*") $u.BatchResult.Text

# ---- audits still take every type
$r = Get-AuditRow $cb
XCheck 'an audit still takes the Chromebook' ($r.Target.Tagged -and $r.Target.AssetId -eq $cb)

# ---- back
Set-WorkType 'Chromebook' -Quiet
XCheck 'back to Chromebook' ($script:WorkType -eq 'Chromebook' -and $cfg.WorkingType -eq 'Chromebook' -and ((@(Select-WorkTypeIds @($cb, $ip)) -join ',') -eq $cb))
Set-ScanMode 'Tag' -Quiet

Write-Host "$script:XPass passed, $script:XFail failed"
