# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Backups: every record file triggers and is in a copy (roster included), daily
# history is kept, File > Back up now, and the "sync app not running" warning.
# Everything stays in the sandbox: UiTest points BackupFolder at sandbox\offpc.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
function XPart($d, [string]$n) { return $d.Controls.Find($n, $true)[0] }
function Get-Dirs([string]$Root) { @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{8}-\d{6}$' } | Sort-Object Name) }

$live = Join-Path $script:AppRoot 'data-full'   # Run-Tests.ps1's copy of every record, never the station's own
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv','old-list.csv','imports.csv','import-followups.csv') { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force }
Initialize-Data; Initialize-Students

$localRoot = Get-BackupLocalRoot
$remoteRoot = Get-BackupRemoteRoot
Write-Host "`n=== 0. Sandbox only ==="
XCheck 'local backups inside the sandbox' ($localRoot.StartsWith($script:UiTestSandbox, [StringComparison]::OrdinalIgnoreCase)) $localRoot
XCheck 'off-PC backups inside the sandbox' ($remoteRoot.StartsWith($script:UiTestSandbox, [StringComparison]::OrdinalIgnoreCase)) $remoteRoot
XCheck 'BackupKeepDays defaults to 90' ([int]$cfg.BackupKeepDays -eq 90) "$($cfg.BackupKeepDays)"
foreach ($r in @($localRoot, $remoteRoot)) { if (Test-Path -LiteralPath $r) { Remove-Item -LiteralPath $r -Recurse -Force } }
$script:Backup.LastHash = ''; $script:Backup.LastLocal = $null; $script:Backup.LastRemote = $null; $script:Backup.RemoteError = ''; $script:Backup.LocalError = ''

Write-Host "`n=== 1. What a backup holds ==="
$d1 = Invoke-Backup -Wait
XCheck 'a first backup is made' ([bool]$d1 -and (Test-Path -LiteralPath $d1))
$names = @(Get-ChildItem -LiteralPath $d1 -File | ForEach-Object { $_.Name })
foreach ($n in 'assignments.csv','issues.csv','asset_ids.csv','students.csv','old-list.csv','imports.csv','import-followups.csv') {
    XCheck "holds $n" ($names -contains $n) ($names -join ', ')
}
XCheck 'holds config' ($names -contains [IO.Path]::GetFileName($ConfigPath)) ($names -join ', ')
$rd = Join-Path $remoteRoot (Split-Path -Leaf $d1)
XCheck 'off-PC copy made, roster included' ((Test-Path -LiteralPath (Join-Path $rd 'students.csv')) -and -not $script:Backup.RemoteError) "$($script:Backup.RemoteError)"
XCheck 'nothing changed: no second copy' (-not (Invoke-Backup))

Write-Host "`n=== 2. Any record change triggers a copy ==="
foreach ($p in @($script:StudentsPath, $script:ConditionPath, $script:OldListPath, $script:ImportLogPath)) {
    Start-Sleep -Milliseconds 1100   # one folder per second
    Add-Content -LiteralPath $p -Value '' -Encoding UTF8
    $d = Invoke-Backup -Wait
    XCheck "a change to $([IO.Path]::GetFileName($p)) is backed up" ([bool]$d -and (Get-FileHash -LiteralPath (Join-Path $d ([IO.Path]::GetFileName($p)))).Hash -eq (Get-FileHash -LiteralPath $p).Hash)
}
Start-Sleep -Milliseconds 1100
$cfgBefore = Get-Content -LiteralPath $ConfigPath -Raw
Add-Content -LiteralPath $ConfigPath -Value ' ' -Encoding UTF8
XCheck 'config.json alone does not trigger a copy' (-not (Invoke-Backup))
[IO.File]::WriteAllText($ConfigPath, $cfgBefore)
# -LiteralPath $ConfigPath -Value $cfgBefore -NoNewline -Encoding UTF8
# Restarting: the first check compares with the newest copy on disk.
$script:Backup.LastHash = ''
XCheck 'after a restart, unchanged records are not copied again' (-not (Invoke-Backup))

Write-Host "`n=== 3. Back up now ==="
$n0 = (Get-Dirs $localRoot).Count
Start-Sleep -Milliseconds 1100
Invoke-BackupFromMenu
XCheck 'Back up now copies even with no change' ((Get-Dirs $localRoot).Count -eq $n0 + 1) "$n0 -> $((Get-Dirs $localRoot).Count)"
XCheck 'banner says BACKED UP with both places' ($lblStatus.Text -eq 'BACKED UP' -and $lblStatusSub.Text -match 'On this PC' -and $lblStatusSub.Text -match 'Off this PC') "$($lblStatus.Text) / $($lblStatusSub.Text)"
XCheck 'off-PC copy of it is there' (Test-Path -LiteralPath (Join-Path $remoteRoot (Split-Path -Leaf $script:Backup.LastLocalDir)))
$mi = @($mnuFile.DropDownItems | Where-Object { $_.Text -eq 'Back up now' })
XCheck 'File menu has Back up now' ($mi.Count -eq 1)
$saved = $cfg.BackupFolder; $cfg.BackupFolder = ''
Start-Sleep -Milliseconds 1100
Invoke-BackupFromMenu
XCheck 'no off-PC folder: warns THIS PC ONLY' ($lblStatus.Text -eq 'BACKED UP (THIS PC ONLY)') $lblStatus.Text
$cfg.BackupFolder = $saved

Write-Host "`n=== 4. History: newest N plus one a day ==="
$now = [datetime]'2026-12-08 15:00'
$names = @('20261208-140000','20261208-120000','20261208-090000','20261207-170000','20261207-080000',
           '20261201-100000','20261115-100000','20260915-100000','20260801-100000','not-a-backup')
$gone = @(Get-ExpiredBackups -Names $names -Keep 2 -Days 90 -Now $now)
XCheck 'newest 2 kept' ($gone -notcontains '20261208-140000' -and $gone -notcontains '20261208-120000')
XCheck 'older ones of today go' ($gone -contains '20261208-090000') ($gone -join ',')
XCheck 'last of each earlier day kept' (($gone -notcontains '20261207-170000') -and ($gone -notcontains '20261201-100000') -and ($gone -notcontains '20261115-100000') -and ($gone -notcontains '20260915-100000')) ($gone -join ',')
XCheck 'earlier copy of the same day goes' ($gone -contains '20261207-080000')
XCheck 'older than 90 days goes' ($gone -contains '20260801-100000')
XCheck 'other folders are never touched' ($gone -notcontains 'not-a-backup')
$gone0 = @(Get-ExpiredBackups -Names $names -Keep 2 -Days 0 -Now $now)
XCheck 'BackupKeepDays 0: only the newest N' ($gone0.Count -eq 7) ($gone0 -join ',')
# On disk, both places: old dated folders survive a prune, same-day extras do not.
foreach ($r in @($localRoot, $remoteRoot)) {
    foreach ($n in '20261101-100000','20261101-090000','20200101-100000') { $null = New-Item -ItemType Directory -Path (Join-Path $r $n) -Force }
}
$keep0 = $cfg.BackupKeep; $cfg.BackupKeep = 2
Start-Sleep -Milliseconds 1100
Add-Content -LiteralPath $script:AssignPath -Value '' -Encoding UTF8
$null = Invoke-Backup -Wait
$cfg.BackupKeep = $keep0
foreach ($r in @($localRoot, $remoteRoot)) {
    $left = @((Get-Dirs $r) | ForEach-Object { $_.Name })
    $where = if ($r -eq $localRoot) { 'this PC' } else { 'off-PC' }
    $ok = ($left -contains '20261101-100000') -eq ('20261101' -gt (Get-Date).AddDays(-90).ToString('yyyyMMdd'))
    XCheck "$where pruned: 2020 copy gone, extra copy of a day gone" ($left -notcontains '20200101-100000' -and $left -notcontains '20261101-090000' -and $ok) ($left -join ',')
    XCheck "$where pruned: today's newest kept" ($left -contains (Split-Path -Leaf $script:Backup.LastLocalDir)) ($left -join ',')
}

Write-Host "`n=== 5. Sync app not running ==="
XCheck 'Google Drive path, Drive running: fine' ((Get-SyncClientProblem -Path 'C:\Users\x\My Drive\asset-tagger-backups\PC' -Running @('GoogleDriveFS')) -eq '')
XCheck 'Google Drive path, Drive closed: warns' ((Get-SyncClientProblem -Path 'C:\Users\x\My Drive\asset-tagger-backups\PC' -Running @()) -eq 'Google Drive is not running')
XCheck 'G: streaming path recognised' ((Get-SyncClientProblem -Path 'G:\My Drive\b\PC' -Running @()) -match 'Google Drive')
XCheck 'OneDrive path, closed: warns' ((Get-SyncClientProblem -Path 'C:\Users\x\OneDrive - SVSU\b\PC' -Running @()) -eq 'OneDrive is not running')
XCheck 'a share is not checked' ((Get-SyncClientProblem -Path '\\server\share\b\PC' -Running @()) -eq '')
XCheck 'sandbox folder is not checked' ((Get-SyncClientProblem) -eq '')
$origSync = ${function:Get-SyncClientProblem}
function Get-SyncClientProblem { param([string]$Path, [string[]]$Running) 'Google Drive is not running' }
$st = Get-BackupStatusText
XCheck 'status line turns amber: NOT SYNCING' ($st.Warn -and $st.Text -match 'NOT SYNCING: Google Drive is not running') $st.Text
Update-BackupLabel
XCheck 'tooltip explains it' ($ttBackup.GetToolTip($lblBackup) -match 'not reaching the cloud') ''
Start-Sleep -Milliseconds 1100
Invoke-BackupFromMenu
XCheck 'Back up now says NOT SYNCING' ($lblStatus.Text -eq 'BACKED UP - NOT SYNCING') $lblStatus.Text
Set-Item function:Get-SyncClientProblem $origSync
XCheck 'real check restored' ((Get-SyncClientProblem -Path 'G:\My Drive\b\PC' -Running @()) -match 'Google Drive')
Update-BackupLabel
XCheck 'tooltip mentions the roster and daily copies' ($ttBackup.GetToolTip($lblBackup) -match 'roster' -and $ttBackup.GetToolTip($lblBackup) -match 'one a day') $ttBackup.GetToolTip($lblBackup)

Write-Host "`n=== 6. Restore from a backup ==="
$Bdir = Invoke-Backup -Wait -Force
$Bhash = (Get-FileHash -LiteralPath (Join-Path $Bdir 'assignments.csv')).Hash
$cartName = [IO.Path]::GetFileName($script:CartsPath)
$cartInB = Test-Path -LiteralPath (Join-Path $Bdir $cartName)
Start-Sleep -Milliseconds 1100
Add-Content -LiteralPath $script:AssignPath -Value 'AFTER-THE-BACKUP' -Encoding UTF8
if (-not $cartInB) { Set-Content -LiteralPath $script:CartsPath -Value 'made after the backup' -Encoding UTF8 }
$cfgMark = (Get-Content -LiteralPath $ConfigPath -Raw)
$list = @(Get-BackupList)
XCheck 'backups listed newest first' ($list.Count -ge 2 -and $list[0].When -ge $list[1].When -and $list[0].Files -gt 0) "$($list.Count)"
$safety = Show-RestoreDialog -Test {
    param($d)
    $lv = (XPart $d 'lvBackups')
    XCheck '  window lists every backup, newest picked' ($lv.Items.Count -eq $list.Count -and $lv.Items[0].Selected -and $lv.Items[0].Tag.Path -eq $list[0].Path)
    XCheck '  settings not restored unless ticked' (-not (XPart $d 'chkConfig').Checked)
    foreach ($it in $lv.Items) { $it.Selected = ($it.Tag.Path -eq $Bdir) }
    [System.Windows.Forms.DialogResult]::OK
}
XCheck 'records put back as they were' ((Get-FileHash -LiteralPath $script:AssignPath).Hash -eq $Bhash)
XCheck 'a file the backup did not have is removed' ($cartInB -or -not (Test-Path -LiteralPath $script:CartsPath))
XCheck 'safety copy made first, holding the newer records' ([bool]$safety -and (Get-Content -LiteralPath (Join-Path $safety 'assignments.csv') -Raw) -match 'AFTER-THE-BACKUP') "$safety"
XCheck 'config.json left alone' ((Get-Content -LiteralPath $ConfigPath -Raw) -eq $cfgMark)
XCheck 'banner says RESTORED' ($lblStatus.Text -eq 'RESTORED' -and $lblStatusSub.Text -match 'Start the station again') "$($lblStatus.Text) / $($lblStatusSub.Text)"
$none = Show-RestoreDialog -Test { [System.Windows.Forms.DialogResult]::Cancel }
XCheck 'cancel: nothing restored' ($null -eq $none -and (Get-FileHash -LiteralPath $script:AssignPath).Hash -eq $Bhash)
$threw = $false; try { $null = Invoke-RestoreBackup -Folder (Join-Path $localRoot 'not-there') } catch { $threw = $true }
XCheck 'a missing folder is refused' $threw
Initialize-Data

Write-Host "`n=== 7. Station settings ==="
$low0 = [int]$cfg.LowStockWarning; $retry0 = [int]$cfg.GoogleRetryMinutes; $bk0 = [string]$cfg.BackupFolder
$saved = Show-StationSettings -Test {
    param($d)
    XCheck '  shows the current values' ([int](XPart $d 'numLowStock').Value -eq $low0 -and (XPart $d 'txtBackupFolder').Text -eq $bk0 -and (XPart $d 'chkDryRun').Checked -eq [bool]$cfg.DryRun)
    (XPart $d 'numLowStock').Value = 7
    (XPart $d 'numGoogleRetry').Value = 12
    [System.Windows.Forms.DialogResult]::OK
}
$j = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
XCheck 'saved: used straight away' ($saved -and [int]$cfg.LowStockWarning -eq 7 -and [int]$cfg.GoogleRetryMinutes -eq 12) "$($cfg.LowStockWarning) $($cfg.GoogleRetryMinutes)"
XCheck 'saved: written to config.json' ([int]$j.LowStockWarning -eq 7 -and [int]$j.GoogleRetryMinutes -eq 12 -and [string]$j.BackupFolder -eq $bk0)
XCheck 'saved: banner' ($lblStatus.Text -eq 'SETTINGS SAVED') $lblStatus.Text
$c = Show-StationSettings -Test { param($d) (XPart $d 'numLowStock').Value = 99; [System.Windows.Forms.DialogResult]::Cancel }
XCheck 'cancel: nothing changed' (-not $c -and [int]$cfg.LowStockWarning -eq 7)
$null = Show-StationSettings -Test { param($d) (XPart $d 'numLowStock').Value = $low0; (XPart $d 'numGoogleRetry').Value = $retry0; [System.Windows.Forms.DialogResult]::OK }

Write-Host "`n=== 8. Menus ==="
function Get-MenuTexts($m) { @($m.DropDownItems | ForEach-Object { $_.Text }) }
$f = Get-MenuTexts $mnuFile; $r = Get-MenuTexts $mnuReports; $x = Get-MenuTexts $mnuFix; $s = Get-MenuTexts $mnuSetup; $h = Get-MenuTexts $mnuHelpTop
XCheck 'File: Restore from a backup..., right after Back up now' ($f.IndexOf('Restore from a backup...') -eq $f.IndexOf('Back up now') + 1) ($f -join '|')
XCheck 'File: no Recycle or Undo last import' ($f -notcontains 'Recycle Chromebooks...' -and $f -notcontains 'Undo last import...')
XCheck 'File: Student barcode sheets...' ($f -contains 'Student barcode sheets...')
XCheck 'Fix: Undo last import...' ($x -contains 'Undo last import...')
XCheck 'Reports: All reports first, the shortcut ones, then Manage' ($r[0] -eq 'All reports (Manage > Reports)...' -and $r -contains 'Export for the asset system (serial, asset ID)' -and $r -contains "Today's hand-outs (live)" -and $r[-1] -eq 'Manage Chromebooks' -and $r -notcontains 'Export the list as shown' -and $r -notcontains 'Student barcode sheets...') ($r -join '|')
$mm = @($mnuReports.DropDownItems | Where-Object { $_.Text -eq 'Manage Chromebooks' })
XCheck 'Ctrl+M: Manage' ($mm.Count -eq 1 -and $mm[0].ShortcutKeys -eq ([System.Windows.Forms.Keys]::Control -bor [System.Windows.Forms.Keys]::M))
XCheck 'Setup: Station settings... and Google sign-in...' ($s -contains 'Station settings...' -and $s -contains 'Google sign-in...' -and $s -notcontains 'Google Admin...') ($s -join '|')
$ti = $s.IndexOf("Today's mode (off each time the station starts)")
XCheck "Setup: Today's mode heads Bulk swap and Bulk return" ($ti -ge 0 -and $s[$ti + 1] -like 'Bulk swap*' -and $s[$ti + 2] -like 'Bulk return*') ($s -join '|')
XCheck 'Help: Keyboard shortcuts, Open the error log' ($h -contains 'Keyboard shortcuts' -and $h -contains 'Open the error log')

Write-Host "`nBACKUP RESULT: $script:XPass passed, $script:XFail failed"
