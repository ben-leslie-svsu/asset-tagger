# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Local and off-machine backups.
# Not run on its own. (Lines 2224-2599 of the single-file version.)

# ------------------------------------------------------------------ backups
#
# assignments.csv is the only link between asset IDs and serials once the boxes
# are gone, and issues.csv the only record of which student has which device.
# So the station copies every record it keeps - the logs, the pool, the
# roster and config - into a timestamped folder:
#
#   * always to backups\ beside the log (a bad edit, a corrupted file);
#   * and, when BackupFolder is set in config.json, to <BackupFolder>\<PC name>\
#     as well - a folder that Google Drive, OneDrive or a network share keeps
#     off this machine (the PC dying).
#
# At startup, every BackupEveryMinutes while the station is open, on close, and
# from File > Back up now; each time only if one of those files changed since
# the last copy (Back up now copies anyway). The off-machine copy runs in the
# background so a slow or missing share never freezes scanning.
#
# Kept in each place: the newest BackupKeep copies, plus the last copy of each
# day for BackupKeepDays days - so a mistake found a week later can still be
# undone from a copy made before it.

$script:Backup = @{
    LastHash = ''; LastLocal = $null; LastRemote = $null; RemoteError = ''
    Pending = $null; LastCheck = [DateTime]::MinValue; LastLocalDir = ''; LocalError = ''
    LastLabel = [DateTime]::MinValue
}

function Get-BackupLocalRoot { return (Join-Path (Split-Path -Parent $script:AssignPath) 'backups') }

function Get-BackupRemoteRoot {
    # The configured off-machine folder for THIS PC, or '' when none is set.
    $f = [string]$cfg.BackupFolder
    if ([string]::IsNullOrWhiteSpace($f)) { return '' }
    $f = [Environment]::ExpandEnvironmentVariables($f.Trim())
    # [IO.Path]::Combine, not Join-Path: Join-Path throws when the drive does
    # not exist - which is exactly the case when Google Drive is not running.
    return [IO.Path]::Combine($f, $env:COMPUTERNAME)
}

function Get-BackupFiles {
    # Everything a backup holds. The roster is included: it can be exported
    # again from the student system, but not quickly with a line of students
    # waiting. The copies stay on this PC and in the station's own backup folder.
    return @(@($script:AssignPath, $script:IssuePath, $script:AssetCsvPath, $script:StudentsPath,
               $script:OldListPath, $script:ConditionPath, $script:ImportLogPath, $script:ImportFollowUpPath,
               $script:PlacesPath, $script:StagingPath, $script:SchoolsPath, $script:GoogleChangesPath, $script:GooglePendingPath, $script:GoogleExceptionsPath, $script:CartsPath, $script:CartLogPath, $script:MaintenancePath, $script:MaintenanceTicketsPath, $script:ReturnReasonsPath, $script:RepairsPath, $script:NoDevicePath, $script:CartAuditsPath, $script:DeviceTypesPath, $script:JamfChangesPath, $script:LoanerPoolPath, $script:LoansPath, $script:SolarWindsChangesPath, $script:SolarWindsPendingPath, $script:SolarWindsSitesPath, $script:StaffPath, $script:SheetOutboxPath, $script:SheetKeysPath, $script:SheetStatePath, $ConfigPath) | Where-Object { $_ })
}

function Get-ExpiredBackups {
    # Which backup folder names to delete: everything except the newest $Keep
    # and the newest folder of each of the last $Days days. No outside state,
    # because the off-machine copy runs it in a runspace of its own too.
    param([string[]]$Names, [int]$Keep, [int]$Days, [datetime]$Now)
    if ($Keep -lt 1) { $Keep = 1 }
    $sorted = @($Names | Where-Object { $_ -match '^\d{8}-\d{6}$' } | Sort-Object -Descending)
    $cutoff = $Now.Date.AddDays(-[Math]::Max(0, $Days)).ToString('yyyyMMdd')
    $seen = @{}
    $out = @()
    for ($i = 0; $i -lt $sorted.Count; $i++) {
        $n = $sorted[$i]
        $day = $n.Substring(0, 8)
        $keepIt = $i -lt $Keep
        if ($Days -gt 0 -and $day -gt $cutoff -and -not $seen.ContainsKey($day)) { $keepIt = $true }
        $seen[$day] = $true
        if (-not $keepIt) { $out += $n }
    }
    return $out
}

function Remove-OldBackups([string]$Root, [int]$Keep, [int]$Days = [int]$cfg.BackupKeepDays) {
    if (-not (Test-Path -LiteralPath $Root)) { return }
    $names = @(Get-ChildItem -LiteralPath $Root -Directory | ForEach-Object { $_.Name })
    foreach ($n in @(Get-ExpiredBackups -Names $names -Keep $Keep -Days $Days -Now (Get-Date))) {
        Remove-Item -LiteralPath (Join-Path $Root $n) -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-RecordHash([string]$Folder = '') {
    # Every record file except config.json (the station rewrites that for small
    # things like the printer picked): a change to any of them is worth a copy.
    # -Folder: the same files inside a backup folder.
    $parts = foreach ($f in @(Get-BackupFiles | Where-Object { $_ -ne $ConfigPath })) {
        $path = if ($Folder) { Join-Path $Folder ([IO.Path]::GetFileName($f)) } else { $f }
        if (Test-Path -LiteralPath $path) { (Get-FileHash -LiteralPath $path -Algorithm SHA1).Hash } else { '-' }
    }
    return ($parts -join '+')
}

function Invoke-Backup {
    <#
        Copies the records if any of them changed since the last copy.
        Returns the new local backup folder, or '' if nothing needed doing.
        -Wait: finish the off-machine copy before returning (used on close).
        -Force: copy even if nothing changed (File > Back up now).
    #>
    param([switch]$Wait, [switch]$Force)
    if (-not (Test-Path -LiteralPath $script:AssignPath)) { return '' }
    $hash = Get-RecordHash
    $root = Get-BackupLocalRoot
    if (-not $script:Backup.LastHash) {
        # First run since starting: compare with the newest copy already on
        # disk, so restarting the station does not pile up identical copies.
        $newest = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -match '^\d{8}-\d{6}$' } | Sort-Object Name -Descending | Select-Object -First 1)
        if ($newest.Count -gt 0) {
            if ((Get-RecordHash $newest[0].FullName) -eq $hash) {
                $script:Backup.LastHash = $hash
                $script:Backup.LastLocal = $newest[0].LastWriteTime
                $script:Backup.LastLocalDir = $newest[0].FullName
            }
        }
    }
    if ($hash -eq $script:Backup.LastHash -and -not $Force) {
        # Nothing new here - but an off-machine copy may still be owed: one
        # that failed, or none yet since starting (a folder just set up in
        # config.json would otherwise wait for the next scan). Copying the same
        # timestamped folder again is harmless.
        $owed = $script:Backup.RemoteError -or -not $script:Backup.LastRemote
        if ($owed -and $script:Backup.LastLocalDir -and (Get-BackupRemoteRoot)) { Start-RemoteBackup $script:Backup.LastLocalDir -Wait:$Wait }
        return ''
    }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dir = Join-Path $root $stamp
    # Two copies in the same second just refresh the one folder.
    $null = New-Item -ItemType Directory -Path $dir -Force
    foreach ($f in @(Get-BackupFiles)) {
        if (Test-Path -LiteralPath $f) { Copy-Item -LiteralPath $f -Destination $dir -Force }
    }
    Remove-OldBackups $root ([int]$cfg.BackupKeep)
    $script:Backup.LastHash = $hash
    $script:Backup.LastLocal = Get-Date
    $script:Backup.LastLocalDir = $dir
    Start-RemoteBackup $dir -Wait:$Wait
    return $dir
}

function Get-BackupList {
    # The copies on this PC, newest first: Name (yyyyMMdd-HHmmss), Path, When
    # and Files (how many record files it holds). For File > Restore from a backup.
    $root = Get-BackupLocalRoot
    $dirs = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
              Where-Object { $_.Name -match '^\d{8}-\d{6}$' } | Sort-Object Name -Descending)
    foreach ($d in $dirs) {
        [pscustomobject]@{
            Name  = $d.Name
            Path  = $d.FullName
            When  = [datetime]::ParseExact($d.Name, 'yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture)
            Files = @(Get-ChildItem -LiteralPath $d.FullName -File -ErrorAction SilentlyContinue).Count
        }
    }
}

function Invoke-RestoreBackup {
    <#
        Puts the records back as they were in a backup folder. First a fresh
        copy of how things are now (so the restore can itself be undone with
        another restore), then each record file: copied back when the backup
        has it, removed when it doesn't (the backup is from before that file
        existed). config.json only with -IncludeConfig.
        Returns the safety copy's folder. The station must restart afterwards:
        what it holds in memory is from before.
    #>
    param([Parameter(Mandatory)][string]$Folder, [switch]$IncludeConfig)
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { throw "The backup folder $Folder is not there." }
    # Read the backup first: the safety copy prunes old folders, and this one
    # may be the oldest.
    $files = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $Folder -File)) { $files[$f.Name.ToLowerInvariant()] = [IO.File]::ReadAllBytes($f.FullName) }
    if (-not $files.Count) { throw "The backup folder $Folder is empty." }
    $safety = ''
    if (Test-Path -LiteralPath $script:AssignPath) { $safety = Invoke-Backup -Wait -Force }
    foreach ($target in @(Get-BackupFiles)) {
        if ($target -eq $ConfigPath -and -not $IncludeConfig) { continue }
        $key = [IO.Path]::GetFileName($target).ToLowerInvariant()
        if ($files.ContainsKey($key)) {
            $dir = Split-Path -Parent $target
            if ($dir -and -not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
            [IO.File]::WriteAllBytes($target, $files[$key])
        } elseif (Test-Path -LiteralPath $target) {
            Remove-Item -LiteralPath $target -Force
        }
    }
    # The next timed copy compares with the restored files, not the old hash.
    $script:Backup.LastHash = ''
    return $safety
}

function Start-RemoteBackup {
    param([string]$Dir, [switch]$Wait)
    $target = Get-BackupRemoteRoot
    if (-not $target) { $script:Backup.RemoteError = ''; return }
    if ($script:Backup.Pending) {
        if (-not $Wait) { return }          # the next check copies the latest
        $null = Complete-RemoteBackup -WaitMs 15000
    }
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($Dir, $Target, $Keep, $Days, $ExpiredSrc)
        $ErrorActionPreference = 'Stop'
        # $Target is <BackupFolder>\<PC>. BackupFolder itself may be created,
        # but whatever holds it (G:\My Drive, the share) has to be there: if it
        # is not, Google Drive is not running or the share is down - creating
        # folders on the local disk in its place would only hide that.
        $folder = Split-Path -Parent $Target
        $holder = Split-Path -Parent $folder
        if (-not (Test-Path -LiteralPath $folder) -and -not ($holder -and (Test-Path -LiteralPath $holder))) {
            throw "The backup folder $folder cannot be reached."
        }
        $dest = [IO.Path]::Combine($Target, (Split-Path -Leaf $Dir))
        $null = New-Item -ItemType Directory -Path $dest -Force
        Get-ChildItem -LiteralPath $Dir -File | Copy-Item -Destination $dest -Force
        # The same keep rule as on this PC (Get-ExpiredBackups, passed in as text).
        $expired = [scriptblock]::Create($ExpiredSrc)
        $names = @(Get-ChildItem -LiteralPath $Target -Directory | ForEach-Object { $_.Name })
        foreach ($n in @(& $expired -Names $names -Keep $Keep -Days $Days -Now (Get-Date))) {
            Remove-Item -LiteralPath ([IO.Path]::Combine($Target, $n)) -Recurse -Force -ErrorAction SilentlyContinue
        }
        'ok'
    }).AddArgument($Dir).AddArgument($target).AddArgument([int]$cfg.BackupKeep).AddArgument([int]$cfg.BackupKeepDays).AddArgument(${function:Get-ExpiredBackups}.ToString())
    $script:Backup.Pending = @{ PS = $ps; Handle = $ps.BeginInvoke(); Target = $target; Dir = $Dir }
    if ($Wait) { $null = Complete-RemoteBackup -WaitMs 15000 }
}

function Complete-RemoteBackup {
    # Collects a finished background copy. Returns $false if it is still going.
    param([int]$WaitMs = 0)
    $p = $script:Backup.Pending
    if (-not $p) { return $true }
    if (-not $p.Handle.IsCompleted) {
        if ($WaitMs -le 0 -or -not $p.Handle.AsyncWaitHandle.WaitOne($WaitMs)) { return $false }
    }
    try {
        $r = $p.PS.EndInvoke($p.Handle)
        if ($p.PS.HadErrors -or @($r) -notcontains 'ok') {
            $e = @($p.PS.Streams.Error | Select-Object -First 1)
            throw $(if ($e.Count) { $e[0].Exception.Message } else { 'the copy did not finish' })
        }
        $script:Backup.LastRemote = Get-Date
        $script:Backup.RemoteError = ''
    } catch {
        $msg = $_.Exception.Message
        if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
        $script:Backup.RemoteError = $msg
    } finally {
        $p.PS.Dispose()
        $script:Backup.Pending = $null
    }
    return $true
}

function Get-SyncClientProblem {
    <#
        A copy into a synced folder only leaves this PC if the sync app is
        running. With Google Drive in mirror mode My Drive is an ordinary local
        folder, so the copy succeeds either way - this is the only sign that it
        is not going anywhere. Returns '' when all is well, or when the folder
        is not one of the synced folders recognised here.
        -Running: process names to check against (tests); default: this PC's.
    #>
    param([string]$Path = (Get-BackupRemoteRoot), [string[]]$Running = $null)
    if (-not $Path) { return '' }
    $client = $null
    if ($Path -match '(?i)\\My Drive(\\|$)|\\Google Drive(\\|$)|\\GoogleDrive') { $client = @{ Name = 'Google Drive'; Process = 'GoogleDriveFS' } }
    elseif ($Path -match '(?i)\\OneDrive( - [^\\]+)?(\\|$)') { $client = @{ Name = 'OneDrive'; Process = 'OneDrive' } }
    if (-not $client) { return '' }
    if ($null -eq $Running) {
        $Running = @(Get-Process -Name $client.Process -ErrorAction SilentlyContinue | ForEach-Object { $_.ProcessName })
    }
    if (@($Running) -contains $client.Process) { return '' }
    return "$($client.Name) is not running"
}

function Get-BackupStatusText {
    # One line for the main window, and whether it needs attention.
    $parts = @()
    $local = if ($script:Backup.LastLocal) { 'Backed up ' + $script:Backup.LastLocal.ToString('HH:mm') } else { 'Not backed up yet' }
    $parts += $local
    $warn = $false
    if ($script:Backup.LocalError) { return @{ Text = 'Backup FAILED - hover for details'; Warn = $true } }
    if (Get-BackupRemoteRoot) {
        $sync = Get-SyncClientProblem
        if ($script:Backup.RemoteError) { $parts += 'off-PC copy FAILED'; $warn = $true }
        elseif ($sync) { $parts += "NOT SYNCING: $sync"; $warn = $true }
        elseif ($script:Backup.Pending) { $parts += 'copying off-PC...' }
        elseif ($script:Backup.LastRemote) { $parts += 'off-PC ' + $script:Backup.LastRemote.ToString('HH:mm') }
    } else {
        $parts += 'this PC only'
    }
    return @{ Text = ($parts -join ' - '); Warn = $warn }
}

function Get-AssignmentHistory {
    # Replays the append-only log once and returns both the live pairings (in
    # scan order) and everything that was voided.
    $live = [ordered]@{}
    $voided = New-Object System.Collections.ArrayList
    $reprints = New-Object System.Collections.ArrayList
    foreach ($r in @(Import-CsvFile $script:AssignPath)) {
        $id = "$($r.AssetID)"
        $rec = [PSCustomObject]@{
            AssetID      = $id
            Serial       = "$($r.Serial)"
            TimestampUtc = "$($r.TimestampUtc)"
            Operator     = "$($r.Operator)"
            Notes        = "$($r.Notes)"
        }
        switch ("$($r.Status)") {
            'Assigned' { $live[$id] = $rec }
            'Void'     { [void]$voided.Add($rec); if ($live.Contains($id)) { $live.Remove($id) } }
            'Reprint'  { [void]$reprints.Add($rec) }
        }
    }
    return @{
        Live     = @($live.Values | Sort-Object TimestampUtc)
        Voided   = @($voided)
        Reprints = @($reprints)
    }
}

function Export-AssignmentsCsv {
    # Exactly two columns, as asked for: serial number and asset number.
    $h = Get-AssignmentHistory
    # Output lands beside the assignments log, not beside the script, so a run
    # pointed at a different data set writes its output there too.
    $dir = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'exports'
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir) }
    $path = Join-Path $dir ("assignments-{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('SerialNumber,AssetNumber')
    # Devices imported from the old list as they were are left out: that list
    # came from the asset system, which has them already.
    $rows = @($h.Live | Where-Object { "$($_.Notes)" -notlike 'imported from*' })
    foreach ($r in $rows) {
        [void]$lines.Add((ConvertTo-CsvField $r.Serial) + ',' + (ConvertTo-CsvField $r.AssetID))
    }
    Set-Content -LiteralPath $path -Value $lines -Encoding UTF8
    return @{ Path = $path; Count = $rows.Count; Imported = $h.Live.Count - $rows.Count }
}

function ConvertTo-HtmlText([string]$s) {
    if ($null -eq $s) { return '' }
    return (($s -replace '&', '&amp;') -replace '<', '&lt;') -replace '>', '&gt;'
}

function Export-AssignmentReport {
    $h = Get-AssignmentHistory
    $dir = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'reports'
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir) }
    $path = Join-Path $dir ("asset-report-{0}.html" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">')
    [void]$sb.AppendLine('<title>Asset Tagging Report</title><style>')
    [void]$sb.AppendLine(@'
:root { color-scheme: light; }
body { font: 14px/1.5 "Segoe UI", system-ui, sans-serif; color: #1f2328; margin: 32px; background: #fff; }
h1 { font-size: 22px; margin: 0 0 4px; }
.sub { color: #656d76; margin-bottom: 24px; }
.cards { display: flex; gap: 12px; flex-wrap: wrap; margin-bottom: 28px; }
.card { border: 1px solid #d8dee4; border-radius: 8px; padding: 12px 18px; min-width: 110px; }
.card .n { font-size: 26px; font-weight: 600; }
.card .l { color: #656d76; font-size: 12px; text-transform: uppercase; letter-spacing: .04em; }
table { border-collapse: collapse; width: 100%; margin-bottom: 32px; }
th, td { text-align: left; padding: 7px 10px; border-bottom: 1px solid #e4e8ec; }
th { background: #f6f8fa; font-size: 12px; text-transform: uppercase; letter-spacing: .04em; color: #656d76; }
td.mono, th.mono { font-family: Consolas, ui-monospace, monospace; }
tr:nth-child(even) td { background: #fbfcfd; }
h2 { font-size: 15px; margin: 28px 0 10px; }
.void td { color: #8b949e; text-decoration: line-through; }
.empty { color: #656d76; font-style: italic; }
@media print { body { margin: 12mm; } .card { break-inside: avoid; } th { background: #eee !important; } }
'@)
    [void]$sb.AppendLine('</style></head><body>')
    [void]$sb.AppendLine('<h1>Asset Tagging Report</h1>')
    [void]$sb.AppendLine(('<div class="sub">Generated {0} by {1}</div>' -f `
        (ConvertTo-HtmlText (Get-Date -Format 'yyyy-MM-dd HH:mm')), (ConvertTo-HtmlText $script:OperatorName)))

    [void]$sb.AppendLine('<div class="cards">')
    foreach ($c in @(
        @{ n = $h.Live.Count;                       l = 'Tagged' },
        @{ n = $script:Pool.Count;                  l = 'Pool size' },
        @{ n = $script:Queue.Count;                 l = 'Remaining' },
        @{ n = $h.Voided.Count;                     l = 'Voided' },
        @{ n = $script:IssuedByAsset.Count;         l = 'With students' },
        @{ n = @($script:AssignedById.Keys | Where-Object { Test-SpareDevice $_ }).Count; l = 'Spares' },
        @{ n = @($script:AssignedById.Keys | Where-Object { Test-NotCollected $_ }).Count; l = 'Not collected' },
        @{ n = @($script:AssignedById.Keys | Where-Object { (Get-DeviceCondition $_) -and -not (Test-NotCollected $_) }).Count; l = 'Out of service' })) {
        [void]$sb.AppendLine(('<div class="card"><div class="n">{0}</div><div class="l">{1}</div></div>' -f $c.n, $c.l))
    }
    [void]$sb.AppendLine('</div>')

    [void]$sb.AppendLine('<h2>Current assignments</h2>')
    if ($h.Live.Count -eq 0) {
        [void]$sb.AppendLine('<p class="empty">Nothing tagged yet.</p>')
    } else {
        [void]$sb.AppendLine('<table><thead><tr><th>#</th><th class="mono">Asset ID</th><th class="mono">Serial number</th><th>Tagged (UTC)</th><th>Operator</th><th>Batch / PO</th><th>Issued to</th></tr></thead><tbody>')
        $i = 0
        foreach ($r in $h.Live) {
            $i++
            $iss = if ($script:IssuedByAsset.ContainsKey($r.AssetID)) { $script:IssuedByAsset[$r.AssetID] } else { $null }
            $with = if ($iss) { "$($iss.Name) ($($iss.StudentId))" }
                    elseif (Get-DeviceCondition $r.AssetID) { Format-DeviceCondition (Get-DeviceCondition $r.AssetID) }
                    elseif (Test-SpareDevice $r.AssetID) { 'Spare' } else { '' }
            [void]$sb.AppendLine(('<tr><td>{0}</td><td class="mono">{1}</td><td class="mono">{2}</td><td>{3}</td><td>{4}</td><td>{5}</td><td>{6}</td></tr>' -f `
                $i, (ConvertTo-HtmlText $r.AssetID), (ConvertTo-HtmlText $r.Serial),
                (ConvertTo-HtmlText $r.TimestampUtc), (ConvertTo-HtmlText $r.Operator), (ConvertTo-HtmlText $r.Notes), (ConvertTo-HtmlText $with)))
        }
        [void]$sb.AppendLine('</tbody></table>')
    }

    if ($h.Voided.Count -gt 0) {
        [void]$sb.AppendLine('<h2>Voided</h2>')
        [void]$sb.AppendLine('<table><thead><tr><th class="mono">Asset ID</th><th class="mono">Serial number</th><th>Voided (UTC)</th><th>Operator</th><th>Note</th></tr></thead><tbody>')
        foreach ($r in $h.Voided) {
            [void]$sb.AppendLine(('<tr class="void"><td class="mono">{0}</td><td class="mono">{1}</td><td>{2}</td><td>{3}</td><td>{4}</td></tr>' -f `
                (ConvertTo-HtmlText $r.AssetID), (ConvertTo-HtmlText $r.Serial),
                (ConvertTo-HtmlText $r.TimestampUtc), (ConvertTo-HtmlText $r.Operator), (ConvertTo-HtmlText $r.Notes)))
        }
        [void]$sb.AppendLine('</tbody></table>')
    }

    if ($h.Reprints.Count -gt 0) {
        # Replacement labels are not assignments, but who made a second label
        # for which device is exactly what an audit asks.
        [void]$sb.AppendLine('<h2>Replacement labels</h2>')
        [void]$sb.AppendLine('<table><thead><tr><th class="mono">Asset ID</th><th class="mono">Serial number</th><th>Printed (UTC)</th><th>Operator</th><th>Note</th></tr></thead><tbody>')
        foreach ($r in $h.Reprints) {
            [void]$sb.AppendLine(('<tr><td class="mono">{0}</td><td class="mono">{1}</td><td>{2}</td><td>{3}</td><td>{4}</td></tr>' -f `
                (ConvertTo-HtmlText $r.AssetID), (ConvertTo-HtmlText $r.Serial),
                (ConvertTo-HtmlText $r.TimestampUtc), (ConvertTo-HtmlText $r.Operator), (ConvertTo-HtmlText $r.Notes)))
        }
        [void]$sb.AppendLine('</tbody></table>')
    }

    if ($script:IssuePath -and (Test-Path -LiteralPath $script:IssuePath)) {
        # Every hand-out and return, newest first: who had a device, and when.
        $rows = @(Import-CsvFile $script:IssuePath)
        [array]::Reverse($rows)
        if ($rows.Count -gt 0) {
            [void]$sb.AppendLine('<h2>Handed out and checked in</h2>')
            [void]$sb.AppendLine('<table><thead><tr><th>When (UTC)</th><th></th><th class="mono">Asset ID</th><th class="mono">Serial number</th><th>Student</th><th class="mono">Student ID</th><th>Operator</th><th>Note</th></tr></thead><tbody>')
            foreach ($r in $rows) {
                [void]$sb.AppendLine(('<tr><td>{0}</td><td>{1}</td><td class="mono">{2}</td><td class="mono">{3}</td><td>{4}</td><td class="mono">{5}</td><td>{6}</td><td>{7}</td></tr>' -f `
                    (ConvertTo-HtmlText $r.TimestampUtc), (ConvertTo-HtmlText $(switch ("$($r.Action)") { 'Issued' { 'Handed out' } 'Returned' { 'Checked in' } default { "$($r.Action)" } })), (ConvertTo-HtmlText $r.AssetID), (ConvertTo-HtmlText $r.Serial),
                    (ConvertTo-HtmlText $r.StudentName), (ConvertTo-HtmlText $r.StudentID), (ConvertTo-HtmlText $r.Operator), (ConvertTo-HtmlText $r.Notes)))
            }
            [void]$sb.AppendLine('</tbody></table>')
        }
    }

    [void]$sb.AppendLine('</body></html>')
    Set-Content -LiteralPath $path -Value $sb.ToString() -Encoding UTF8
    return @{ Path = $path; Count = $h.Live.Count; Voided = $h.Voided.Count }
}

function New-SequenceIds {
    param([string]$Prefix, [long]$Start, [int]$Digits, [int]$Count)
    $out = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $Count; $i++) {
        $n = ($Start + $i).ToString()
        if ($Digits -gt 0) { $n = $n.PadLeft($Digits, '0') }
        [void]$out.Add("$Prefix$n")
    }
    return @($out)
}

function Get-CleanSerial([string]$Raw) {
    $s = "$Raw".Trim()
    # At most ONE prefix comes off: the longest that matches. A prefix followed
    # by a separator ("SN: X", "SN X", "S/N:X") always comes off. One run
    # straight into the serial ("SN5CG...") comes off only when the whole value
    # fails SerialPattern and what is left passes it - so a real serial that
    # starts with SN is never cut short.
    $best = ''
    foreach ($p in @($cfg.StripPrefixes)) {
        if ([string]::IsNullOrEmpty($p)) { continue }
        if ($p.Length -gt $best.Length -and $s.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)) { $best = $p }
    }
    if ($best) {
        $rest = $s.Substring($best.Length)
        $sep = (-not [char]::IsLetterOrDigit($best[-1])) -or ($rest.Length -gt 0 -and -not [char]::IsLetterOrDigit($rest[0]))
        $rest = $rest.TrimStart(" `t:#".ToCharArray()).Trim()
        if ($sep) { $s = $rest }
        elseif ($cfg.SerialPattern -and $s -notmatch $cfg.SerialPattern -and $rest -match $cfg.SerialPattern) { $s = $rest }
    }
    # The QR code on HP (and many other) boxes is a GS1 Digital Link:
    #   https://hpsmart.com/QRC/I0B/01/<GTIN>/21/<serial>?240=<part>&422=<country>
    # AI 21 is the serial. Without a 21 it is only the product, and the whole
    # link is left as it is - the serial check then refuses it.
    if ($s -match '^[A-Za-z][A-Za-z0-9+.-]*://') {
        $m = [regex]::Match($s, '/21/([^/?#\s]+)')
        if ($m.Success) { $s = [System.Uri]::UnescapeDataString($m.Groups[1].Value).Trim() }
    } elseif ($s -match '^\(01\)\d{14}\(21\)([^(]+)') {
        # The same data printed as a GS1 element string: (01)GTIN(21)serial...
        $s = $Matches[1].Trim()
    }
    return $s
}
