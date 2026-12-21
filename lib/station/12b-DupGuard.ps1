# Duplicate assignment guard. A student who was given a device a few minutes
# ago (DupWindowMinutes) is scanned again with another device - usually the
# same card scanned twice in a bulk hand-out. Nothing is handed out: an alarm
# sounds and repeats, the banner flashes, every scan is refused, and the
# banner's two buttons (clickable after DupLockSeconds) decide.

$script:DupLock = $null
$script:DupAllow = ''
$script:DupAlarm = @{ Volume = -1; Bytes = $null; Player = $null; Plays = 0 }

function Get-RecentHandOut([string]$StudentId, [string[]]$Owned) {
    # The student's device handed out within DupWindowMinutes, or $null.
    $mins = [int]$cfg.DupWindowMinutes
    if ($mins -le 0) { return $null }
    $now = [DateTime]::UtcNow
    foreach ($a in @($Owned)) {
        $h = $script:IssuedByAsset[$a]
        if (-not $h -or "$($h.StudentId)" -ne $StudentId) { continue }
        $t = [DateTime]::MinValue
        $style = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
        if (-not [DateTime]::TryParse("$($h.At)", [System.Globalization.CultureInfo]::InvariantCulture, $style, [ref]$t)) { continue }
        $ago = $now - $t
        if ($ago.TotalSeconds -ge -60 -and $ago.TotalMinutes -le $mins) { return @{ AssetId = $a; Ago = $ago } }
    }
    return $null
}

function Format-DupAgo($Ago) {
    $m = [int][Math]::Floor([Math]::Max(0, $Ago.TotalMinutes))
    if ($m -lt 1) { return 'less than a minute ago' }
    return "$m min ago"
}

function Get-DupAlarmWav([int]$Volume) {
    # A two-tone siren (880 / 660 Hz, 0.15 s each, 1.2 s), made here so it
    # sounds the same on every PC whatever the Windows sounds are.
    $rate = 22050; $n = [int]($rate * 1.2); $half = [int]($rate * 0.15)
    $amp = [Math]::Max(0, [Math]::Min(100, $Volume)) / 100.0 * 30000
    $ms = New-Object System.IO.MemoryStream
    $w = New-Object System.IO.BinaryWriter($ms)
    $ascii = [System.Text.Encoding]::ASCII
    $w.Write($ascii.GetBytes('RIFF')); $w.Write([int](36 + $n * 2)); $w.Write($ascii.GetBytes('WAVEfmt '))
    $w.Write([int]16); $w.Write([int16]1); $w.Write([int16]1); $w.Write([int]$rate); $w.Write([int]($rate * 2)); $w.Write([int16]2); $w.Write([int16]16)
    $w.Write($ascii.GetBytes('data')); $w.Write([int]($n * 2))
    $samples = New-Object 'int16[]' $n
    $phase = 0.0
    for ($i = 0; $i -lt $n; $i++) {
        $f = if ([int][Math]::Floor($i / $half) % 2 -eq 0) { 880.0 } else { 660.0 }
        $phase += 2 * [Math]::PI * $f / $rate
        $samples[$i] = [int16]($amp * [Math]::Sin($phase))
    }
    foreach ($v in $samples) { $w.Write($v) }
    $w.Flush()
    return $ms.ToArray()
}

function Invoke-DupAlarm {
    # Plays the siren once (DupAlarmVolume 0 = off). Not played in the self-test.
    $vol = [int]$cfg.DupAlarmVolume
    $script:DupAlarm.Plays++
    if ($vol -le 0 -or $UiTest) { return }
    try {
        if ($script:DupAlarm.Volume -ne $vol -or -not $script:DupAlarm.Bytes) {
            $script:DupAlarm.Bytes = Get-DupAlarmWav $vol
            $script:DupAlarm.Volume = $vol
        }
        if ($script:DupAlarm.Player) { try { $script:DupAlarm.Player.Stop() } catch { } }
        $p = New-Object System.Media.SoundPlayer
        $p.Stream = New-Object System.IO.MemoryStream(, $script:DupAlarm.Bytes)
        $p.Play()
        $script:DupAlarm.Player = $p
    } catch { [System.Media.SystemSounds]::Hand.Play() }
}

function Get-DupWaitLeft {
    if (-not $script:DupLock) { return 0 }
    return [int][Math]::Ceiling([Math]::Max(0, ($script:DupLock.Until - (Get-Date)).TotalSeconds))
}

function Show-DupLockBanner([string]$Extra = '') {
    $l = $script:DupLock
    if (-not $l) { return }
    $who = "$($l.Name) ($($l.StudentId))"
    Set-Status 'DUPLICATE ASSIGNMENT' "$who was just given $($l.OldAsset), $(Format-DupAgo $l.Ago). Scanned twice?$Extra Scans are locked: choose Give $($l.NewAsset) instead or Cancel - keep $($l.OldAsset)." 'error'
    Set-BannerActions @(@{ Text = "Give $($l.NewAsset) instead"; Kind = 'dupgive' }, @{ Text = "Cancel - keep $($l.OldAsset)"; Kind = 'dupkeep' })
    Update-DupButtons
}

function Update-DupButtons {
    $l = $script:DupLock
    if (-not $l -or -not $script:BannerButtons) { return }
    $left = Get-DupWaitLeft
    $texts = @("Give $($l.NewAsset) instead", "Cancel - keep $($l.OldAsset)")
    for ($i = 0; $i -lt 2 -and $i -lt $script:BannerButtons.Count; $i++) {
        $b = $script:BannerButtons[$i]
        $b.Enabled = ($left -le 0)
        $b.Text = if ($left -gt 0) { "$($texts[$i]) ($left)" } else { $texts[$i] }
    }
}

function Update-DupLock {
    # The timer (every half second): flash, alarm every 3 seconds, countdown.
    $l = $script:DupLock
    if (-not $l) { return }
    $l.Tick++
    # Something else wrote the banner (a sync, a reminder): put it back.
    if ($lblStatus.Text -ne 'DUPLICATE ASSIGNMENT') { Show-DupLockBanner }
    $pnlStatus.BackColor = if ($l.Tick % 2) { [System.Drawing.Color]::FromArgb(120, 0, 0) } else { $clrErr }
    if ($l.Tick % 6 -eq 0) { Invoke-DupAlarm }
    Update-DupButtons
}

function Start-DupLock($Student, [string]$NewAsset, $Recent) {
    $script:DupLock = @{
        StudentId = [string]$Student.Id; Name = [string]$Student.Name; NewAsset = $NewAsset
        OldAsset = [string]$Recent.AssetId; Ago = $Recent.Ago
        Until = (Get-Date).AddSeconds([Math]::Max(0, [int]$cfg.DupLockSeconds)); Tick = 0
    }
    Clear-PendingStudent
    Show-DupLockBanner
    Invoke-DupAlarm
    if (-not $script:DupTimer) {
        $script:DupTimer = New-Object System.Windows.Forms.Timer
        $script:DupTimer.Interval = 500
        $script:DupTimer.Add_Tick({ try { Update-DupLock } catch { } })
    }
    $script:DupTimer.Start()
    if (-not $UiTest -and $form) { try { $form.Activate() } catch { } }
}

function Stop-DupLock {
    $script:DupLock = $null
    if ($script:DupTimer) { $script:DupTimer.Stop() }
    if ($script:DupAlarm.Player) { try { $script:DupAlarm.Player.Stop() } catch { } }
    foreach ($b in @($script:BannerButtons)) { $b.Enabled = $true }
}

function Test-DupLockedScan {
    # Invoke-Scan: $true (and the scan refused) while the lock is on.
    if (-not $script:DupLock) { return $false }
    Show-DupLockBanner ' A scan was refused.'
    Invoke-DupAlarm
    return $true
}

function Invoke-DupAction($Action) {
    $l = $script:DupLock
    if (-not $l) { return }
    if ((Get-DupWaitLeft) -gt 0) { Update-DupButtons; return }
    Stop-DupLock
    if ($Action.Kind -eq 'dupkeep') {
        Set-Status 'NOT HANDED OUT' "$($l.Name) ($($l.StudentId)) keeps $($l.OldAsset). $($l.NewAsset) was not handed out. Scan the next student." 'warn'
        return
    }
    # Give the new one instead: the usual hand-out, past this check only.
    $script:PendingStudent = @{ Id = $l.StudentId; Name = $l.Name; At = (Get-Date) }
    $script:DupAllow = $l.StudentId
    try { Invoke-HandOutDevice $l.NewAsset } finally { $script:DupAllow = '' }
}
