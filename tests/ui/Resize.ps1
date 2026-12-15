# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Resizing: the main list's columns fill its width, every Manage tab grows
# with the window, and the larger windows can be resized with their list or
# text taking the extra room. Nothing is shown; layouts are run for a size.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function Get-XColSum($List) { $t = 0; foreach ($c in $List.Columns) { $t += $c.Width }; return $t }
function Get-XOverlaps([object[]]$Controls) {
    $c = @($Controls | Where-Object { $_ })
    return @(for ($i = 0; $i -lt $c.Count; $i++) { for ($k = $i + 1; $k -lt $c.Count; $k++) { if ($c[$i].Bounds.IntersectsWith($c[$k].Bounds)) { "$($c[$i].Name) x $($c[$k].Name)" } } })
}
$vsb = [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth
Write-Host "`n=== Resizing ==="

# ---- the main list
XCheck 'main list: set to fill' ([bool]$script:ListFill[$lvPool])
Update-ListFill $lvPool -Width 1900
$sum = Get-XColSum $lvPool
XCheck 'main list, wide: the columns reach across, no blank space' ($sum -eq 1900 - 4 - $vsb) "sum $sum"
XCheck '  Issued to takes the spare width, the others keep theirs' ($lvPool.Columns[5].Width -gt 900 -and $lvPool.Columns[1].Width -eq (Get-ListColumnBase $lvPool 1)) "issued $($lvPool.Columns[5].Width)"
Update-ListFill $lvPool -Width 900
$sum = Get-XColSum $lvPool
XCheck 'main list, a little narrow: they shrink to fit, no sideways scroll' ($sum -le 900 - 4 - $vsb -and $lvPool.Columns[5].Width -ge [int](184 * 0.8)) "sum $sum issued $($lvPool.Columns[5].Width)"
Update-ListFill $lvPool -Width 500
XCheck 'main list, very narrow: never below 80%, it scrolls instead' ($lvPool.Columns[1].Width -ge [int]((Get-ListColumnBase $lvPool 1) * 0.8) - 1) "asset $($lvPool.Columns[1].Width)"
$hidden = (Get-ListColumnBase $lvPool 6) -eq 0
XCheck 'main list: a hidden column stays hidden' (-not $hidden -or $lvPool.Columns[6].Width -eq 0) "$($lvPool.Columns[6].Width)"
$b2 = Get-ListColumnBase $lvPool 2
Set-ListColumnBase $lvPool @{ 2 = 250 }
Update-ListFill $lvPool -Width 1900
XCheck 'main list: a column set wider keeps its width, Issued to gives way' ($lvPool.Columns[2].Width -eq 250 -and (Get-XColSum $lvPool) -eq 1900 - 4 - $vsb)
Set-ListColumnBase $lvPool @{ 2 = $b2 }
if ($lvPool.IsHandleCreated) {
    $lvPool.Columns[2].Width = $b2 + 30
    XCheck 'main list: dragging a column edge sets its width' ((Get-ListColumnBase $lvPool 2) -eq $b2 + 30) "$(Get-ListColumnBase $lvPool 2)"
    Set-ListColumnBase $lvPool @{ 2 = $b2 }
}
Update-ListFill $lvPool

# ---- Manage tabs
$mh = Initialize-ManageHost
$u = $script:ManUi
$big = [System.Drawing.Size]::new(1400, 820); $small = [System.Drawing.Size]::new(700, 400)

Set-DeviceLayout -Size $big
$devC = @($u.Dev, $u.Find, $u.Station, $u.GoogleDev, $u.DevMaint, $u.DevTouches, $u.DevRecent, $u.DevUpdate, $u.DevCartIn, $u.DevCartOut, $u.DevDisable, $u.DevReenable, $u.DevDeprovision, $u.DevWipeUsers, $u.DevReboot, $u.DevResult)
$ov = Get-XOverlaps $devC
XCheck 'Device tab, big: the two records side by side, half each, taller' ($u.Station.Width -gt 600 -and $u.GoogleDev.Left -gt $u.Station.Right -and $u.GoogleDev.Right -le 1390 -and $u.GoogleDev.Height -gt 400 -and $u.GoogleHead.Left -eq $u.GoogleDev.Left) "station $($u.Station.Bounds) google $($u.GoogleDev.Bounds)"
XCheck '  buttons under the records, result box to the bottom, nothing overlaps' ($u.DevUpdate.Top -gt $u.GoogleDev.Bottom -and $u.DevMaint.Bottom -le $u.Station.Bottom + 40 -and $u.DevResult.Width -eq 1380 -and $u.DevResult.Bottom -eq 808 -and $ov.Count -eq 0) "result $($u.DevResult.Bounds) overlaps $($ov -join ', ')"
Set-DeviceLayout -Size $small
XCheck '  never smaller than before' ($u.Station.Width -ge 419 -and $u.Station.Height -eq 254 -and $u.GoogleDev.Height -eq 290 -and $u.DevUpdate.Top -eq 390 -and $u.DevResult.Top -eq 428 -and $u.DevResult.Height -eq 80 -and $u.Dev.Width -eq 600 -and $u.Find.Left -eq 618) "station $($u.Station.Bounds)"

Set-BatchLayout -Size $big
$batC = @($u.List, $u.ListClear, $u.Action, $u.Run, $u.Ou, $u.BatchResult)
$ov = Get-XOverlaps $batC
XCheck 'Batch tab, big: a wider list, the results fill the rest, nothing overlaps' ($u.List.Width -gt 300 -and $u.List.Height -gt 600 -and $u.BatchResult.Left -gt $u.List.Right -and $u.BatchResult.Right -eq 1390 -and $u.BatchResult.Bottom -eq 808 -and $u.Run.Right -eq 1390 -and $ov.Count -eq 0) "list $($u.List.Bounds) result $($u.BatchResult.Bounds) overlaps $($ov -join ', ')"
XCheck '  the action label moves with the action' ($u.DoLabel.Left -eq $u.Action.Left)
Set-BatchLayout -Size $small
XCheck '  never smaller than before' ($u.List.Width -eq 300 -and $u.List.Height -eq 444 -and $u.BatchResult.Left -eq 326 -and $u.BatchResult.Width -eq 530 -and $u.Run.Left -eq 696 -and $u.ListClear.Top -eq 478) "list $($u.List.Bounds)"

Set-ReportsLayout -Size $big
XCheck 'Reports tab, big: the list fills the page, buttons at the bottom' ($u.ReportList.Width -eq 1380 -and $u.ReportList.Height -eq 652 -and $u.Export.Top -gt $u.ReportList.Bottom -and $u.Export.Bottom -le 820 -and $u.CacheRefresh.Right -eq 1390) "list $($u.ReportList.Bounds)"
Update-ListFill $u.ReportList -Width 1380
XCheck '  the Issue column takes the spare width' ($u.ReportList.Columns[8].Width -gt 320 -and (Get-XColSum $u.ReportList) -eq 1380 - 4 - $vsb) "issue $($u.ReportList.Columns[8].Width)"
Set-ReportsLayout -Size $small
Update-ListFill $u.ReportList -Width 846
XCheck '  never smaller than before; narrow, its columns keep their widths' ($u.ReportList.Width -eq 846 -and $u.ReportList.Height -eq 352 -and $u.ReportList.Columns[8].Width -eq 320) "list $($u.ReportList.Bounds) issue $($u.ReportList.Columns[8].Width)"
Set-DeviceLayout; Set-BatchLayout; Set-ReportsLayout; Update-ListFill $u.ReportList

# ---- a resizable window, made up
$f = New-Object System.Windows.Forms.Form
$f.ClientSize = New-Object System.Drawing.Size(600, 400)
$mk = { param($t, $x, $y, $w, $h) $c = New-Object $t; $c.SetBounds($x, $y, $w, $h); $f.Controls.Add($c); $c }
$hd = & $mk System.Windows.Forms.Label 16 12 568 20
$lv = & $mk System.Windows.Forms.ListView 16 40 568 250
$side = & $mk System.Windows.Forms.Label 16 296 300 20
$lft = & $mk System.Windows.Forms.Button 16 350 100 30
$rgt = & $mk System.Windows.Forms.Button 484 350 100 30
Set-DialogSizable $f $lv
$null = $f.Handle
$min = $f.Size
$f.ClientSize = New-Object System.Drawing.Size(900, 600)
$f.PerformLayout()
XCheck 'a resizable window: it can be resized, not below its first size' ($f.FormBorderStyle -eq 'Sizable' -and $f.MinimumSize -eq $min)
XCheck '  the list takes the room; the heading widens' ($lv.Width -eq 868 -and $lv.Height -eq 450 -and $hd.Width -eq 868) "list $($lv.Bounds) head $($hd.Bounds)"
XCheck '  rows under it move down; right-hand buttons move right' ($side.Top -eq 496 -and $lft.Left -eq 16 -and $lft.Top -eq 550 -and $rgt.Left -eq 784 -and $rgt.Top -eq 550) "left $($lft.Bounds) right $($rgt.Bounds)"
$f.ClientSize = New-Object System.Drawing.Size(300, 200)
XCheck '  never smaller than it was made' ($f.Width -ge $min.Width -and $f.Height -ge $min.Height) "$($f.Size)"
$f.Dispose()

# ---- real windows
Show-RecycleWindow -Test {
    param($u)
    $null = $u.Dialog.Handle
    $d = $u.Dialog
    $w0 = $u.List.Width; $h0 = $u.List.Height
    $d.ClientSize = New-Object System.Drawing.Size(($d.ClientSize.Width + 300), ($d.ClientSize.Height + 200))
    $d.PerformLayout()
    $ov = Get-XOverlaps @($d.Controls)
    XCheck 'Recycle: resizable; the list takes the extra room' ($d.FormBorderStyle -eq 'Sizable' -and $u.List.Width -eq $w0 + 300 -and $u.List.Height -eq $h0 + 200) "list $($u.List.Bounds)"
    XCheck '  Close and the deprovision side move to the corner; nothing overlaps or runs off' ($u.Close.Right -eq $d.ClientSize.Width - 16 -and $u.Close.Bottom -le $d.ClientSize.Height -and $u.Deprovision.Right -eq $d.ClientSize.Width - 16 -and $u.Reason.Top -gt $u.List.Bottom -and $ov.Count -eq 0) "close $($u.Close.Bounds) overlaps $($ov -join ', ')"
    XCheck '  Last user takes the spare width' ((Get-XColSum $u.List) -eq $u.List.Width - 4 - $vsb) "sum $(Get-XColSum $u.List)"
    $null = $u.List.Handle
    $s1 = $u.List.Columns[1].Width
    $u.List.Columns[1].Width = $s1 + 40
    XCheck '  dragging a column edge keeps that width; Last user gives way' ((Get-ListColumnBase $u.List 1) -eq $s1 + 40 -and $u.List.Columns[1].Width -eq $s1 + 40 -and (Get-XColSum $u.List) -eq $u.List.Width - 4 - $vsb) "base $(Get-ListColumnBase $u.List 1) sum $(Get-XColSum $u.List)"
}

Write-Host "$script:XPass passed, $script:XFail failed"
