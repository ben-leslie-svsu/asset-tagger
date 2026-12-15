# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Shortcut keys and where they show: F2 Hand out and F3 Check in (from
# Manage too), Ctrl+1..5 for Manage's tabs, Ctrl+G Check Google now on the
# Student tab, Ctrl+Z Void last and Ctrl+J Jump to next; each key drawn in a
# small box on its button. Manage's tab bar holds Audit..., Recycle... and
# Tag new devices. Nothing is tagged, handed out or sent anywhere.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
$script:XGetState = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance')
function XIsOn($c) { [bool]$script:XGetState.Invoke($c, @([int]2)) }
$K = [System.Windows.Forms.Keys]
Write-Host "`n=== Shortcut keys ==="

XCheck 'the main window sees keys first (KeyPreview)' ($form.KeyPreview)

# ---- F2 / F3
Set-ScanMode 'Tag' -Quiet
XCheck 'F2: Hand out' ((Invoke-StationKey $K::F2) -and $script:ScanMode -eq 'HandOut' -and $lblStatus.Text -eq 'HAND OUT')
XCheck 'F3: Check in' ((Invoke-StationKey $K::F3) -and $script:ScanMode -eq 'CheckIn')
XCheck '  F3 again: still Check in' ((Invoke-StationKey $K::F3) -and $script:ScanMode -eq 'CheckIn')
XCheck 'Shift+F2, Ctrl+Q, a plain letter: not used' (-not (Invoke-StationKey ($K::F2 -bor $K::Shift)) -and -not (Invoke-StationKey ($K::Q -bor $K::Control)) -and -not (Invoke-StationKey $K::A))

# ---- Ctrl+Z / Ctrl+J outside Manage
$script:LastTaggedId = $null
XCheck 'Ctrl+Z: Void last (nothing tagged: says so)' ((Invoke-StationKey ($K::Z -bor $K::Control)) -and $lblStatus.Text -eq 'NOTHING TO VOID')
$script:JumpHit = 0
$btnJump.Add_Click({ $script:JumpHit++ })
XCheck 'Ctrl+J: Jump to next' ((Invoke-StationKey ($K::J -bor $K::Control)) -and $script:JumpHit -eq 1)
$miVoid = @($mnuFix.DropDownItems | Where-Object { $_.Text -eq 'Void last' })[0]
XCheck '  the Fix menu shows Ctrl+Z by Void last' ($miVoid.ShortcutKeyDisplayString -eq 'Ctrl+Z')

# ---- Manage
Set-ScanMode 'HandOut' -Quiet
Enter-ManageMode
$h = $script:ManageHost
XCheck 'Ctrl+2: Student tab' ((Invoke-StationKey ($K::D2 -bor $K::Control)) -and $h.Tabs.SelectedTab -eq $h.StuPage)
XCheck 'Ctrl+5 (number pad): Reports' ((Invoke-StationKey ($K::NumPad5 -bor $K::Control)) -and $h.Tabs.SelectedTab.Text -eq 'Reports')
XCheck 'Ctrl+9 (no such tab): nothing changes' ((Invoke-StationKey ($K::D9 -bor $K::Control)) -and $h.Tabs.SelectedTab.Text -eq 'Reports')
XCheck 'Ctrl+1: Device' ((Invoke-StationKey ($K::D1 -bor $K::Control)) -and $h.Tabs.SelectedIndex -eq 0)
XCheck 'Ctrl+Z in Manage: left to the box (undo), not Void last' (-not (Invoke-StationKey ($K::Z -bor $K::Control)) -and $script:ManageOn)

$keepG = $h.DoStuGoogle
$script:GHit = 0
$h.DoStuGoogle = { $script:GHit++ }
$h.StuGoogle.Enabled = $true
XCheck 'Ctrl+G off the Student tab: not used' (-not (Invoke-StationKey ($K::G -bor $K::Control)) -and $script:GHit -eq 0)
$h.Tabs.SelectedTab = $h.StuPage
XCheck 'Ctrl+G on the Student tab: Check Google now' ((Invoke-StationKey ($K::G -bor $K::Control)) -and $script:GHit -eq 1)
$h.StuGoogle.Enabled = $false
XCheck '  with no student picked (button off): nothing' ((Invoke-StationKey ($K::G -bor $K::Control)) -and $script:GHit -eq 1)
$h.DoStuGoogle = $keepG
$h.Tabs.SelectedIndex = 0
XCheck 'F3 from Manage: out of Manage, Check in' ((Invoke-StationKey $K::F3) -and -not $script:ManageOn -and $script:ScanMode -eq 'CheckIn')

# ---- the tab bar
XCheck 'tab bar: Audit..., Recycle..., Tag new devices at its right, in that order' (
    $h.AuditAll.Parent -eq $h.TabStrip -and $h.Recycle.Parent -eq $h.TabStrip -and $h.TagNew.Parent -eq $h.TabStrip -and
    $h.AuditAll.Right -lt $h.Recycle.Left -and $h.Recycle.Right -lt $h.TagNew.Left -and $h.TagNew.Right -le $h.TabStrip.ClientSize.Width -and
    $h.TagNew.Top -ge 0 -and $h.TagNew.Bottom -le $h.TabStrip.Height)
$last = @($h.TabStrip.TabRects())[-1]
XCheck '  clear of the tabs, at the narrowest' ($last.Right -lt $h.AuditAll.Left -and $h.Tabs.MinimumSize.Width -le $h.TabStrip.Width) "tabs end $($last.Right), Audit at $($h.AuditAll.Left)"
XCheck '  the sign-in line has the top row to itself' ($h.Who.Right -lt $h.Google.Left -and $h.Who.Width -gt 400)
XCheck '  full names in tooltips' ($h.Recycle.Text -eq 'Recycle...' -and $h.AuditAll.Text -eq 'Audit...')

# ---- Tagging new devices, in the top row only while tagging
$tagB = @($script:ModeButtons | Where-Object { $_.Tag -eq 'Tag' })[0]
XCheck 'Tagging new devices: hidden in Check in' (-not (XIsOn $tagB))
Start-TagNewDevices
XCheck 'Tag new devices: tagging, the button shows, filled' ($script:ScanMode -eq 'Tag' -and (XIsOn $tagB) -and $tagB.Checked -and $tagB.Text -eq 'Tagging new devices')
XCheck '  F2 leaves it' ((Invoke-StationKey $K::F2) -and $script:ScanMode -eq 'HandOut' -and -not (XIsOn $tagB))

# ---- the keys on the buttons
$need = @{ rbHandOut = 'F2'; rbCheckIn = 'F3'; btnManage = 'Ctrl+M'; btnFind = 'Enter'; btnStudentCheckGoogle = 'Ctrl+G'; btnReprint = 'Ctrl+R'; btnVoid = 'Ctrl+Z'; btnJump = 'Ctrl+J' }
$bad = @(foreach ($k in $need.Keys) { if ([AssetTagger.Skin]::KeyHints[$k] -ne $need[$k]) { $k } })
XCheck 'each button knows its key' ($bad.Count -eq 0) ($bad -join ', ')
$buttons = @(@($script:ModeButtons) + @($btnManage, $btnReprint, $btnVoid, $btnJump, $h.Find, $h.StuGoogle) | Where-Object { $need.ContainsKey($_.Name) })
$tight = @(foreach ($b in $buttons) {
    $one = [System.Windows.Forms.TextFormatFlags]'SingleLine, HidePrefix, NoPadding'
    $tw = [System.Windows.Forms.TextRenderer]::MeasureText($b.Text, $b.Font, [System.Drawing.Size]::new([int]::MaxValue, $b.Height), $one).Width
    $kw = [System.Windows.Forms.TextRenderer]::MeasureText($need[$b.Name], [AssetTagger.Skin]::KeyFont, [System.Drawing.Size]::new([int]::MaxValue, $b.Height), $one).Width + 8
    if ($tw + $kw + 20 -gt $b.Width) { "$($b.Name) ($($tw + $kw + 20) > $($b.Width))" }
})
XCheck '  every one wide enough for its text and key' ($buttons.Count -eq 8 -and $tight.Count -eq 0) "$($buttons.Count) buttons; $($tight -join ', ')"
# Drawn: the key's grey box at the button's right.
# (The theme is put on when the window loads, which a self-test skips.)
Set-ButtonLook $btnManage
$bmp = New-Object System.Drawing.Bitmap $btnManage.Width, $btnManage.Height
$btnManage.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $btnManage.Width, $btnManage.Height))
$grey = 0
foreach ($x in ($btnManage.Width - 40)..($btnManage.Width - 10)) { $c = $bmp.GetPixel($x, [int]($btnManage.Height / 2) - 6); if ($c.R -eq 236 -and $c.G -eq 239 -and $c.B -eq 243) { $grey++ } }
$bmp.Dispose()
XCheck '  drawn: a grey key box at the right of Manage' ($grey -ge 10) "$grey grey pixels"
$bmp = New-Object System.Drawing.Bitmap 60, 30
$plain = New-Object System.Windows.Forms.Button; $plain.Name = 'btnNoKeyHere'; $plain.Text = 'Plain'; $plain.Size = [System.Drawing.Size]::new(60, 30)
[AssetTagger.Skin]::Button($plain)
$plain.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, 60, 30))
$grey = 0
foreach ($x in 20..50) { $c = $bmp.GetPixel($x, 9); if ($c.R -eq 236 -and $c.G -eq 239 -and $c.B -eq 243) { $grey++ } }
$bmp.Dispose(); $plain.Dispose()
XCheck '  a button with no key: no box' ($grey -eq 0)

Set-ScanMode 'Tag' -Quiet
Write-Host "$script:XPass passed, $script:XFail failed"
