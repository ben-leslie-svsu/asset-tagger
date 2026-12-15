# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# The look (08b-Theme.ps1): the Windows 11 frame, Manage's flat tab bar,
# status pills, icons and notices. Nothing is written or sent.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== The look ==="
XCheck 'the theme compiled' ($script:ThemeReady)

# ---- pills
$c = [System.Drawing.Color]::Empty
XCheck 'a known status has a colour' ([AssetTagger.Skin]::StatusColour('Has it now', [ref]$c) -and $c -eq $script:Theme.Green)
XCheck '  "Recent user (2 of 4)" takes the colour of "Recent user"' ([AssetTagger.Skin]::StatusColour('Recent user (2 of 4)', [ref]$c) -and $c -eq $script:Theme.Slate)
XCheck '  anything else has none' (-not [AssetTagger.Skin]::StatusColour('DEMO1001', [ref]$c) -and -not [AssetTagger.Skin]::StatusColour('Dec 15 5:07 PM', [ref]$c))

# ---- icons
XCheck 'buttons by name have icons' ([AssetTagger.Skin]::Icons.ContainsKey('btnFind') -and [AssetTagger.Skin]::Icons['btnStudentCheckGoogle'].Length -eq 1)
XCheck 'each Manage tab has an icon' (@('Device', 'Student', 'Carts', 'Batch', 'Reports' | Where-Object { -not [AssetTagger.Skin]::TabIcons.ContainsKey($_) }).Count -eq 0)

# ---- the frame
$f = New-Object System.Windows.Forms.Form
$ok = $true; try { [AssetTagger.Skin]::Frame($f); $null = $f.Handle } catch { $ok = $false }
XCheck 'the Windows 11 frame: no error (Windows 10 ignores it)' $ok
$f.Dispose()

# ---- flat tabs, on their own
$f = New-Object System.Windows.Forms.Form
$f.ClientSize = New-Object System.Drawing.Size(900, 700)
$tc = New-Object System.Windows.Forms.TabControl
$tc.SetBounds(12, 54, 876, 620); $tc.MinimumSize = New-Object System.Drawing.Size(876, 550); $tc.Anchor = 'Top,Bottom,Left,Right'
foreach ($n in 'Device', 'Student', 'Carts') { $tc.TabPages.Add((New-Object System.Windows.Forms.TabPage $n)) }
$f.Controls.Add($tc)
$null = $tc.Handle
$page0 = 550 - ($tc.Height - $tc.DisplayRectangle.Height)   # the page at the smallest size
$bottom = $tc.Bottom
$s = [AssetTagger.Skin]::FlatTabs($tc)
XCheck 'flat tabs: a bar where the tabs were, the TabControl below it' ($s -and $s.Parent -eq $f -and $s.Top -eq 54 -and $tc.Top -gt 54 -and $tc.Top -le $s.Bottom) "$($s.Bounds) $($tc.Bounds)"
XCheck '  the bottom edge stays' ($tc.Bottom -eq $bottom) "$($tc.Bottom) vs $bottom"
XCheck '  Windows'' own tab headers hidden' ($tc.Appearance -eq 'FlatButtons' -and $tc.ItemSize.Height -le 1)
# At its new smallest, the page must be at least as big as it was at 550.
$pageAtMin = $tc.MinimumSize.Height - ($tc.Height - $tc.DisplayRectangle.Height)
XCheck '  at its smallest, the pages keep their room' ($pageAtMin -ge $page0 - 1) "page at min $pageAtMin, was $page0"
XCheck '  one tab drawn per page, left to right' (@($s.TabRects()).Count -eq 3 -and $s.TabRects()[1].Left -gt $s.TabRects()[0].Right)
$tc.SelectedIndex = 2
XCheck '  picking a tab in code still works' ($tc.SelectedTab.Text -eq 'Carts')
$f.Dispose()

# ---- notices
$l = New-Object System.Windows.Forms.Label
[AssetTagger.Skin]::Notice($l, 10)
$l.Text = 'Saved.'
XCheck 'a notice keeps its text until it clears itself' ($l.Text -eq 'Saved.' -and -not $l.AutoSize)
$l.Dispose()

# ---- Manage, in the main window
$u = Initialize-ManageHost
XCheck 'Manage: the flat tab bar above its tabs' ($u.TabStrip -and $u.TabStrip.Parent -eq $u.Tabs.Parent -and $u.TabStrip.Bottom -ge $u.Tabs.Top -and $u.Tabs.Appearance -eq 'FlatButtons')
XCheck '  the student message is a notice' ($u.StuSay.AutoSize -eq $false)

Write-Host "$script:XPass passed, $script:XFail failed"
