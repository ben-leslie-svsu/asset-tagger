# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Fix > Match imports to Google...: imports waiting for a serial get it from the
# saved copy of Google's list, by asset ID (or its last 5 digits), only when
# exactly one Chromebook fits and its serial is free. Made-up asset IDs,
# serials and students; a made-up saved copy. Nothing goes to Google.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Match imports to Google ==="

$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '7' * $base.Length } else { "$($base)ZZ7" }
$script:Roster[$sid] = 'Pell Archwright'
$tagged = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) } | Select-Object -First 1)[0]
$takenSerial = [string]$script:AssignedById[$tagged]

$keepOld = $script:OldByAsset
$keepIx = ${function:Get-WorkspaceIndex}
$script:OldByAsset = @{}
foreach ($n in 1..6) {
    $a = "ZT9000$n"
    $script:OldByAsset[$a] = @{ AssetId = $a; Serial = ''; StudentId = $(if ($n -eq 1) { $sid } else { '' }); StudentName = ''; StudentText = ''; Source = 'test'; Row = "$n" }
}
function New-XDev([string]$Asset, [string]$Serial, [string]$Status = 'ACTIVE', [string]$User = '') {
    return @{ AssetId = $Asset; Serial = $Serial; Status = $Status; User = $User; LastUser = ''; Model = 'Test Book 11'; OU = '/Test'; LastSync = '2026-12-01T08:00:00Z' }
}
$devs = @(
    (New-XDev 'ZT90001' 'ZTSER0001' 'ACTIVE' $sid),
    (New-XDev 'ms-90002' 'ZTSER0002'),
    (New-XDev 'ZT90003' 'ZTSER0003a'), (New-XDev 'ZT90003' 'ZTSER0003b'),
    (New-XDev 'ZT90004' $takenSerial),
    (New-XDev 'ZT90005' 'ZTSER0005' 'DISABLED'),
    (New-XDev 'ZT90099' 'ZTSER0099' 'DEPROVISIONED')
)
$fakeAsset = @{}
foreach ($d in $devs) {
    if ($d.Status -eq 'DEPROVISIONED') { continue }
    $k = $d.AssetId.ToUpperInvariant()
    if (-not $fakeAsset.ContainsKey($k)) { $fakeAsset[$k] = [System.Collections.ArrayList]::new() }
    [void]$fakeAsset[$k].Add($d)
}
$script:XFakeIx = @{ Key = 'test'; Devices = $devs; BySerial = @{}; ByAsset = $fakeAsset; At = (Get-Date) }

Write-Host "`n--- no saved copy"
function Get-WorkspaceIndex { return $null }
$m = Get-ImportGoogleMatches
XCheck 'says there is no copy, and offers nothing' ($m.NoCopy -and $m.Waiting -eq 6 -and -not @($m.Rows).Count)
XCheck 'the count is 0' ((Get-ImportGoogleMatchCount) -eq 0)
$r = Show-ImportGoogleMatch -Test { throw 'should not open' }
XCheck 'the window does not open' ($null -eq $r)

Write-Host "`n--- the matches"
function Get-WorkspaceIndex { return $script:XFakeIx }
$m = Get-ImportGoogleMatches
$by = @{}; foreach ($x in @($m.Rows)) { $by[$x.AssetId] = $x }
XCheck 'five found, one not in Google' (@($m.Rows).Count -eq 5 -and $m.NotFound -eq 1 -and -not $by.ContainsKey('ZT90006')) "$(@($m.Rows).Count) $($m.NotFound)"
XCheck 'exact asset ID: linkable, the student is Google''s user' ($by['ZT90001'].Linkable -and $by['ZT90001'].Serial -eq 'ZTSER0001' -and $by['ZT90001'].How -eq 'asset ID' -and $by['ZT90001'].Student -eq 'Yes (assigned user)')
XCheck 'another prefix: by the last 5 digits' ($by['ZT90002'].Linkable -and $by['ZT90002'].How -eq 'last 5 digits' -and $by['ZT90002'].GoogleAssetId -eq 'ms-90002' -and $by['ZT90002'].Student -eq '')
XCheck 'two Chromebooks with it: not linkable' (-not $by['ZT90003'].Linkable -and $by['ZT90003'].Note -like '*2 Chromebooks*')
XCheck 'serial already tagged here: not linkable' (-not $by['ZT90004'].Linkable -and $by['ZT90004'].Note -like "*already tagged here as $tagged*")
XCheck 'disabled: still linkable' ($by['ZT90005'].Linkable -and $by['ZT90005'].Status -eq 'DISABLED')
XCheck 'the count: three can be linked' ((Get-ImportGoogleMatchCount) -eq 3)

Write-Host "`n--- the window"
$r = Show-ImportGoogleMatch -Test {
    param($dl)
    $lv = $dl.Controls.Find('lvMatches', $true)[0]
    $null = $lv.Handle
    $it = @{}; foreach ($i in $lv.Items) { $it[$i.Text] = $i }
    XCheck 'five rows, the linkable ones first, by asset ID' ($lv.Items.Count -eq 5 -and $lv.Items[0].Text -eq 'ZT90001' -and $lv.Items[1].Text -eq 'ZT90002' -and -not $lv.Items[4].Tag.Linkable)
    XCheck 'ticked: the two active ones; the disabled one not' ($it['ZT90001'].Checked -and $it['ZT90002'].Checked -and -not $it['ZT90005'].Checked)
    $it['ZT90003'].Checked = $true
    XCheck 'a greyed row can''t be ticked' (-not $it['ZT90003'].Checked)
    XCheck 'the intro gives the counts' (($dl.Controls.Find('lblIntro', $true)[0]).Text -like 'Waiting for a serial: 6 imported*asset ID of 5; 3 can be linked*Not in Google''s list: 1.*')
    [System.Windows.Forms.DialogResult]::Cancel
}
XCheck 'Close: nothing linked' ($null -eq $r -and -not $script:AssignedById.ContainsKey('ZT90001'))

$r = Show-ImportGoogleMatch -Test { param($dl) $null = ($dl.Controls.Find('lvMatches', $true)[0]).Handle; [System.Windows.Forms.DialogResult]::OK }
XCheck 'Link ticked: two linked' ($r -and $r.Linked -eq 2 -and $r.Skipped -eq 0) "$($r.Linked) $($r.Skipped) $(@($r.Lines) -join ' | ')"
XCheck '  each asset ID has the serial Google has' ($script:AssignedById['ZT90001'] -eq 'ZTSER0001' -and $script:AssignedById['ZT90002'] -eq 'ZTSER0002' -and $script:AssignedBySerial['ZTSER0001'] -eq 'ZT90001')
XCheck '  handed out to the import''s student' ($script:IssuedByAsset.ContainsKey('ZT90001') -and $script:IssuedByAsset['ZT90001'].StudentId -eq $sid) "$(@($r.Lines) -join ' | ')"
$hist = @(Import-CsvFile $script:AssignPath | Where-Object { $_.AssetID -eq 'ZT90002' })
XCheck '  the history says how' ($hist.Count -ge 1 -and "$($hist[-1].PSObject.Properties.Value -join ' ')" -like '*serial from Google (last 5 digits match)*') "$($hist.Count)"
XCheck '  no longer waiting; the disabled one still can be' ($null -eq (Get-OldAssetWaiting 'ZT90001') -and (Get-ImportGoogleMatchCount) -eq 1)

Write-Host "`n--- checked again when linking"
$row = @($m.Rows | Where-Object { $_.AssetId -eq 'ZT90001' })[0]
$r = Invoke-ImportGoogleLink -Rows @($row)
XCheck 'an asset ID linked meanwhile is skipped' ($r.Linked -eq 0 -and $r.Skipped -eq 1)

Write-Host "`n--- the menu"
$mi = @($mnuFix.DropDownItems | Where-Object { $_.Text -eq 'Match imports to Google...' })
XCheck 'Fix > Match imports to Google...' ($mi.Count -eq 1)

$script:OldByAsset = $keepOld
Set-Item -Path function:Get-WorkspaceIndex -Value $keepIx
Write-Host "$script:XPass passed, $script:XFail failed"
