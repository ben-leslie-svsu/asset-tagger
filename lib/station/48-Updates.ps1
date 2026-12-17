#requires -Version 5.1
# Updates for other stations (the front office), from a Google Drive folder.
#
# IT's station: Help > Publish update... packs the program files (never data\,
# config.json, sign-ins, tests or tools), signs them with this station's own
# signing key, and puts one file, ats-update.json, in the updates folder
# (UpdateFolderId, Station settings > Office and sharing). The signing key is
# made the first time: the private half is data\update-signing.dat (DPAPI,
# this Windows user only, never published); the public half is
# update-key.xml in the station folder, and goes out with every update.
#
# A station with "Get updates" ticked looks in the folder at start-up and
# every few hours, when idle. A newer version that is signed by the key in its
# own update-key.xml shows as "Update ready" at the right of the menu bar; Install
# and restart checks every file's SHA-256 against the signed list, saves the
# files it replaces in previous\, copies the new ones in and restarts.
# Help > Undo the last update puts previous\ back. A file that isn't signed
# by that key, or doesn't match the list, is refused and nothing changes.
# The first copy of ATS on a station (with its update-key.xml) goes on by hand.

$script:UpdateFileName = 'ats-update.json'
$script:UpdateKeyName = 'update-key.xml'
$script:UpdateSigningPath = Join-Path (Split-Path -Parent $script:AssignPath) 'update-signing.dat'
$script:UpdateState = @{ Ready = $null; Error = ''; CheckedUtc = $null; SeenModified = ''; Busy = $false }
$script:DriveApiRoot = 'https://www.googleapis.com/drive/v3'
$script:DriveUploadRoot = 'https://www.googleapis.com/upload/drive/v3'

function Get-UpdateFiles([string]$Root = $script:AppRoot) {
    # The program files an update carries, relative to the station folder.
    $out = New-Object System.Collections.ArrayList
    foreach ($f in 'Scan-And-Print.ps1', 'Help.html', 'README.md', 'schools.csv', 'station.ico', 'Run.cmd', 'Run-32bit.cmd', $script:UpdateKeyName) {
        if ([IO.File]::Exists((Join-Path $Root $f))) { [void]$out.Add($f) }
    }
    foreach ($d in 'lib', 'templates') {
        $dir = Join-Path $Root $d
        if (-not [IO.Directory]::Exists($dir)) { continue }
        foreach ($f in [IO.Directory]::GetFiles($dir, '*', 'AllDirectories')) {
            [void]$out.Add($f.Substring($Root.TrimEnd('\').Length + 1))
        }
    }
    return @($out | Sort-Object)
}

function Get-BytesSha256([byte[]]$Bytes) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() } finally { $sha.Dispose() }
}

function Get-InstalledVersion([string]$Root = $script:AppRoot) {
    $p = Join-Path $Root 'version.json'
    if (-not [IO.File]::Exists($p)) { return '' }
    try { return [string]((Get-Content -LiteralPath $p -Raw | ConvertFrom-Json).Version) } catch { return '' }
}

function Compare-UpdateVersion([string]$A, [string]$B) {
    # Versions are yyyy.MM.dd.HHmm (UTC) then a commit: the date part decides.
    $x = ("$A" -split ' ')[0]; $y = ("$B" -split ' ')[0]
    return [string]::CompareOrdinal($x, $y)
}

# ---- the signing key (IT's station)
function Get-UpdateSigningKey([switch]$Create, [string]$Root = $script:AppRoot) {
    # The private key as XML, or '' (none yet). -Create makes one (and writes
    # the public half to update-key.xml).
    if ([IO.File]::Exists($script:UpdateSigningPath)) {
        try {
            $j = Get-Content -LiteralPath $script:UpdateSigningPath -Raw | ConvertFrom-Json
            $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((ConvertTo-SecureString -String ([string]$j.Key)))
            try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
        } catch { throw 'The update signing key on this PC can''t be read (saved by another Windows user?). Publishing needs the key that made update-key.xml.' }
    }
    if (-not $Create) { return '' }
    $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider 3072
    try {
        $rsa.PersistKeyInCsp = $false
        $priv = $rsa.ToXmlString($true); $pub = $rsa.ToXmlString($false)
    } finally { $rsa.Dispose() }
    $sec = ConvertTo-SecureString -String $priv -AsPlainText -Force
    $o = [ordered]@{ SavedUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture); WindowsUser = "$env:USERDOMAIN\$env:USERNAME"; Key = (ConvertFrom-SecureString -SecureString $sec) }
    Write-TextFileAtomic -Path $script:UpdateSigningPath -Lines @(($o | ConvertTo-Json))
    [IO.File]::WriteAllText((Join-Path $Root $script:UpdateKeyName), $pub, (New-Object Text.UTF8Encoding($false)))
    return $priv
}

function New-UpdateSignature([string]$Text, [string]$PrivateXml) {
    $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
    try {
        $rsa.PersistKeyInCsp = $false; $rsa.FromXmlString($PrivateXml)
        $sig = $rsa.SignData([Text.Encoding]::UTF8.GetBytes($Text), (New-Object System.Security.Cryptography.SHA256CryptoServiceProvider))
        return [Convert]::ToBase64String($sig)
    } finally { $rsa.Dispose() }
}

function Test-UpdateSignature([string]$Text, [string]$Signature, [string]$PublicXml) {
    try {
        $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
        try {
            $rsa.PersistKeyInCsp = $false; $rsa.FromXmlString($PublicXml)
            return $rsa.VerifyData([Text.Encoding]::UTF8.GetBytes($Text), (New-Object System.Security.Cryptography.SHA256CryptoServiceProvider), [Convert]::FromBase64String($Signature))
        } finally { $rsa.Dispose() }
    } catch { return $false }
}

# ---- making and reading a package
function New-UpdatePackage {
    <#
        The update file's text (JSON): the signed manifest (version, each
        file's SHA-256, the zip's SHA-256), its signature, and the zip (base64).
    #>
    param([string]$Root = $script:AppRoot, [string]$Version = '', [string]$PrivateXml)
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    if (-not $Version) {
        $Version = [DateTime]::UtcNow.ToString('yyyy.MM.dd.HHmm', [Globalization.CultureInfo]::InvariantCulture)
        try { $c = (& git -C $Root rev-parse --short HEAD 2>$null); if ($LASTEXITCODE -eq 0 -and "$c".Trim()) { $Version += " $("$c".Trim())" } } catch { }
    }
    $files = @(Get-UpdateFiles $Root)
    $list = New-Object System.Collections.ArrayList
    $ms = New-Object System.IO.MemoryStream
    $zip = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Create, $true)
    try {
        foreach ($f in $files) {
            $bytes = [IO.File]::ReadAllBytes((Join-Path $Root $f))
            [void]$list.Add([ordered]@{ Path = $f.Replace('\', '/'); Sha256 = (Get-BytesSha256 $bytes); Size = $bytes.Length })
            $e = $zip.CreateEntry($f.Replace('\', '/'), [System.IO.Compression.CompressionLevel]::Optimal)
            $s = $e.Open(); try { $s.Write($bytes, 0, $bytes.Length) } finally { $s.Dispose() }
        }
    } finally { $zip.Dispose() }
    $zb = $ms.ToArray(); $ms.Dispose()
    $man = [ordered]@{
        App = 'ATS'; Version = $Version
        PublishedUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
        By = [string]$script:OperatorName; ZipSha256 = (Get-BytesSha256 $zb); Files = $list
    }
    $mt = $man | ConvertTo-Json -Depth 5 -Compress
    $pkg = [ordered]@{ Manifest = $mt; Signature = (New-UpdateSignature $mt $PrivateXml); Zip = [Convert]::ToBase64String($zb) }
    # Plain ASCII, so the file reads back the same whatever text encoding Drive reports.
    $txt = [regex]::Replace(($pkg | ConvertTo-Json -Compress), '[^\x00-\x7F]', { param($c) '\u{0:x4}' -f [int][char]$c.Value })
    return @{ Text = $txt; Version = $Version; Files = $files.Count; Bytes = $zb.Length }
}

function Read-UpdatePackage([string]$Text, [string]$Root = $script:AppRoot) {
    <#
        Checks an update file against this station's update-key.xml. Returns
        @{ Version; Manifest; Zip (bytes) }. Throws a plain-English reason.
    #>
    $kp = Join-Path $Root $script:UpdateKeyName
    if (-not [IO.File]::Exists($kp)) { throw "This station has no $($script:UpdateKeyName), so it can't check updates. Copy it from IT's station into the ATS folder." }
    try { $p = $Text | ConvertFrom-Json } catch { throw 'The update file is damaged (not readable).' }
    if (-not $p.Manifest -or -not $p.Signature -or -not $p.Zip) { throw 'The update file is incomplete.' }
    if (-not (Test-UpdateSignature ([string]$p.Manifest) ([string]$p.Signature) ([IO.File]::ReadAllText($kp)))) {
        throw 'The update is NOT signed by IT''s station (or was changed after it was signed). It was refused and nothing changed.'
    }
    $m = [string]$p.Manifest | ConvertFrom-Json
    $zb = [Convert]::FromBase64String([string]$p.Zip)
    if ((Get-BytesSha256 $zb) -ne [string]$m.ZipSha256) { throw 'The update''s files don''t match its signed list. It was refused and nothing changed.' }
    return @{ Version = [string]$m.Version; Manifest = $m; Zip = $zb }
}

function Install-UpdatePackage {
    <#
        Installs a checked package (Read-UpdatePackage) over the program files:
        each file checked against the signed list first, the files it replaces
        saved in previous\. Never touches data\ or config.json. Returns the
        number of files written.
    #>
    param($Package, [string]$Root = $script:AppRoot)
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $want = @{}; foreach ($f in @($Package.Manifest.Files)) { $want[[string]$f.Path] = [string]$f.Sha256 }
    $got = @{}
    $ms = New-Object System.IO.MemoryStream (, $Package.Zip)
    $zip = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Read)
    try {
        foreach ($e in $zip.Entries) {
            $n = [string]$e.FullName
            if ($n -match '(^|/)\.\.(/|$)' -or $n -match '^[/\\]' -or $n -match ':') { throw "The update has a file outside the ATS folder ($n). Refused." }
            $top = ($n -split '/')[0]
            if ($top -in 'data', 'archive', 'backups', 'previous' -or $n -eq 'config.json') { throw "The update would change $n. Refused." }
            if (-not $want.ContainsKey($n)) { throw "The update has a file that isn't on its signed list ($n). Refused." }
            $s = $e.Open(); $buf = New-Object System.IO.MemoryStream
            try { $s.CopyTo($buf) } finally { $s.Dispose() }
            $b = $buf.ToArray(); $buf.Dispose()
            if ((Get-BytesSha256 $b) -ne $want[$n]) { throw "$n doesn't match the signed list. Refused, nothing changed." }
            $got[$n] = $b
        }
    } finally { $zip.Dispose(); $ms.Dispose() }
    foreach ($k in $want.Keys) { if (-not $got.ContainsKey($k)) { throw "The update is missing $k. Refused, nothing changed." } }
    # Keep what's replaced, so Undo the last update can put it back.
    $prev = Join-Path $Root 'previous'
    if ([IO.Directory]::Exists($prev)) { [IO.Directory]::Delete($prev, $true) }
    $null = [IO.Directory]::CreateDirectory($prev)
    foreach ($k in $got.Keys) {
        $dst = Join-Path $Root ($k.Replace('/', '\'))
        if ([IO.File]::Exists($dst)) {
            $bk = Join-Path $prev ($k.Replace('/', '\'))
            $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $bk))
            [IO.File]::Copy($dst, $bk, $true)
        }
    }
    $vp = Join-Path $Root 'version.json'
    if ([IO.File]::Exists($vp)) { [IO.File]::Copy($vp, (Join-Path $prev 'version.json'), $true) }
    foreach ($k in $got.Keys) {
        $dst = Join-Path $Root ($k.Replace('/', '\'))
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
        [IO.File]::WriteAllBytes("$dst.new", $got[$k])
        if ([IO.File]::Exists($dst)) { [IO.File]::Delete($dst) }
        [IO.File]::Move("$dst.new", $dst)
    }
    $v = [ordered]@{ Version = $Package.Version; InstalledUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture) }
    [IO.File]::WriteAllText($vp, ($v | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
    return $got.Count
}

function Undo-LastUpdate([string]$Root = $script:AppRoot) {
    # Puts previous\ back. Returns the number of files put back.
    $prev = Join-Path $Root 'previous'
    if (-not [IO.Directory]::Exists($prev)) { throw 'There is no earlier version to go back to on this station.' }
    $n = 0
    foreach ($f in [IO.Directory]::GetFiles($prev, '*', 'AllDirectories')) {
        $rel = $f.Substring($prev.TrimEnd('\').Length + 1)
        $dst = Join-Path $Root $rel
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
        [IO.File]::Copy($f, $dst, $true); $n++
    }
    if (-not [IO.File]::Exists((Join-Path $prev 'version.json'))) { Remove-Item -LiteralPath (Join-Path $Root 'version.json') -ErrorAction SilentlyContinue }
    [IO.Directory]::Delete($prev, $true)
    return $n
}

# ---- Google Drive (every call goes through Invoke-DriveRequest; tests replace it)
function ConvertTo-DriveFolderId([string]$Text) {
    $t = "$Text".Trim()
    if ($t -match '/folders/([A-Za-z0-9_-]{10,})') { return $Matches[1] }
    if ($t -match '[?&]id=([A-Za-z0-9_-]{10,})') { return $Matches[1] }
    if ($t -match '^[A-Za-z0-9_-]{10,}$') { return $t }
    return ''
}

function Invoke-DriveRequest([string]$Method, [string]$Uri, $Body = $null, [string]$ContentType = '') {
    $token = Get-GoogleAccessToken
    $w = Invoke-WebCall -Method $Method -Uri $Uri -Headers @{ Authorization = "Bearer $token" } -Body $Body -ContentType $ContentType -TimeoutSec 120
    if ($w.Ok) { return $w.Result }
    $msg = "$($w.Message)"
    try { $e = "$($w.Details)" | ConvertFrom-Json; if ($e.error.message) { $msg = [string]$e.error.message } } catch { }
    throw "Google Drive said ($($w.Code)): $msg"
}

function Find-UpdateDriveFile([string]$FolderId) {
    $q = [Uri]::EscapeDataString("'$FolderId' in parents and name = '$($script:UpdateFileName)' and trashed = false")
    $r = Invoke-DriveRequest 'Get' "$script:DriveApiRoot/files?q=$q&fields=files(id,name,modifiedTime,size)&supportsAllDrives=true&includeItemsFromAllDrives=true"
    return @($r.files)[0]
}

function Test-DriveScope([string]$Need) {
    $s = Read-GoogleSignIn
    return [bool]($s -and (" $($s.Scope) " -match "/auth/$([regex]::Escape($Need))\s"))
}

# ---- publishing (IT's station)
function Publish-Update {
    <#
        Packs, signs and puts ats-update.json in the updates folder. Returns
        @{ Version; Files; Bytes; New (the signing key was made now) }.
    #>
    param([string]$Root = $script:AppRoot)
    if (Test-OfficeMode) { throw 'Updates are published from IT''s station, not from an Office station.' }
    $fid = [string]$cfg.UpdateFolderId
    if (-not $fid) { throw 'Set the updates folder first (Setup > Station settings > Office and sharing).' }
    if (-not (Read-GoogleSignIn)) { throw 'Sign in to Google first.' }
    if (-not (Test-DriveScope 'drive.file') -and -not (Test-DriveScope 'drive')) { throw 'This Google sign-in can''t write to Google Drive. Sign out, then sign in again and allow it.' }
    $new = -not [IO.File]::Exists($script:UpdateSigningPath)
    $priv = Get-UpdateSigningKey -Create -Root $Root
    $pkg = New-UpdatePackage -Root $Root -PrivateXml $priv
    $f = Find-UpdateDriveFile $fid
    if (-not $f) {
        $meta = Invoke-DriveRequest 'Post' "$script:DriveApiRoot/files?supportsAllDrives=true&fields=id" (@{ name = $script:UpdateFileName; parents = @($fid); mimeType = 'application/json' } | ConvertTo-Json -Compress) 'application/json; charset=utf-8'
        $id = [string]$meta.id
    } else { $id = [string]$f.id }
    $null = Invoke-DriveRequest 'Patch' "$script:DriveUploadRoot/files/$($id)?uploadType=media&supportsAllDrives=true" ([Text.Encoding]::UTF8.GetBytes($pkg.Text)) 'application/json'
    return @{ Version = $pkg.Version; Files = $pkg.Files; Bytes = $pkg.Bytes; New = $new }
}

function Invoke-PublishUpdate {
    # Help > Publish update...: asks first, then publishes.
    if (-not (Test-CanChange)) { Set-Status 'SIGN IN FIRST' 'Publishing an update needs a signed-in person.' 'warn'; return }
    $n = @(Get-UpdateFiles).Count
    $first = if (-not [IO.File]::Exists($script:UpdateSigningPath)) { "`r`n`r`nThis is the first update from this PC: a signing key is made now. Its public half, $($script:UpdateKeyName), must be in the ATS folder on each station that gets updates (copy it once, with the first install)." } else { '' }
    $a = [System.Windows.Forms.MessageBox]::Show("Publish this station's program files ($n files) as an update for the stations that get updates from the updates folder?`r`n`r`nOnly program files go: never the data folder, config.json or sign-ins.$first", 'Publish update', 'OKCancel', 'Question')
    if ($a -ne [System.Windows.Forms.DialogResult]::OK) { return }
    try {
        $r = Publish-Update
        Set-Status 'UPDATE PUBLISHED' "Version $($r.Version): $($r.Files) files, signed by this station. Stations that get updates will offer it within a few hours (or at their next start).$(if ($r.New) { " The signing key was made now: copy $($script:UpdateKeyName) from this ATS folder to each office station once." })" 'ok'
    } catch { Set-Status 'UPDATE NOT PUBLISHED' "$($_.Exception.Message)" 'error' }
}

# ---- checking and installing (stations that get updates)
function Test-GetsUpdates { return ([bool]$cfg.GetUpdates -and [bool]"$($cfg.UpdateFolderId)") }

function Get-UpdateCheck([switch]$Force, [string]$Root = $script:AppRoot) {
    <#
        Looks in the folder. Returns @{ Ready (a checked package newer than
        this one, or $null); Text }. Throws a plain-English reason.
    #>
    $fid = [string]$cfg.UpdateFolderId
    if (-not $fid) { throw 'No updates folder is set.' }
    if (-not (Test-DriveScope 'drive.readonly') -and -not (Test-DriveScope 'drive')) { throw 'This Google sign-in can''t read Google Drive. Sign out, then sign in again and allow it.' }
    $f = Find-UpdateDriveFile $fid
    if (-not $f) { return @{ Ready = $null; Text = 'No update has been published yet.' } }
    if (-not $Force -and $script:UpdateState.SeenModified -eq [string]$f.modifiedTime -and -not $script:UpdateState.Ready) { return @{ Ready = $null; Text = 'Up to date.' } }
    $text = Invoke-DriveRequest 'Get' "$script:DriveApiRoot/files/$($f.id)?alt=media&supportsAllDrives=true"
    if ($text -isnot [string]) { $text = $text | ConvertTo-Json -Depth 3 -Compress }
    $p = Read-UpdatePackage $text $Root
    $script:UpdateState.SeenModified = [string]$f.modifiedTime
    $mine = Get-InstalledVersion $Root
    if ($mine -and (Compare-UpdateVersion $p.Version $mine) -le 0) { return @{ Ready = $null; Text = "Up to date ($mine)." } }
    return @{ Ready = $p; Text = "Version $($p.Version) is ready." }
}

function Invoke-UpdateCheck([switch]$Quiet, [switch]$Force) {
    if ($script:UpdateState.Busy) { return }
    $script:UpdateState.Busy = $true
    try {
        $r = Get-UpdateCheck -Force:$Force
        $script:UpdateState.Ready = $r.Ready; $script:UpdateState.Error = ''; $script:UpdateState.CheckedUtc = [DateTime]::UtcNow
        if ($r.Ready) { Set-Status 'UPDATE READY' "ATS $($r.Ready.Version) is ready. Click 'Update ready' at the top right to install it and restart." 'info' }
        elseif (-not $Quiet) { Set-Status 'UPDATES' $r.Text 'ok' }
    } catch {
        $script:UpdateState.Error = "$($_.Exception.Message)"
        if (-not $Quiet -or "$($_.Exception.Message)" -like '*NOT signed*' -or "$($_.Exception.Message)" -like '*Refused*') { Set-Status 'UPDATE NOT INSTALLED' "$($_.Exception.Message)" 'warn' }
    } finally { $script:UpdateState.Busy = $false; Update-UpdateMenu }
}

function Restart-Station {
    # Starts ATS again (a moment later, once this copy has let go) and closes this one.
    $ps = Join-Path $PSHOME 'powershell.exe'
    # Same PowerShell (32- or 64-bit) and the same switches as Run.cmd.
    $args2 = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$($script:AppScript)`""
    $cmd = "Start-Sleep -Seconds 3; Start-Process -FilePath '$($ps.Replace("'", "''"))' -ArgumentList '$($args2.Replace("'", "''"))'"
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', $cmd) | Out-Null
    $form.Close()
}

function Invoke-InstallUpdate {
    $p = $script:UpdateState.Ready
    if (-not $p) { return }
    $a = [System.Windows.Forms.MessageBox]::Show("Install ATS $($p.Version) and restart now? The station closes and opens again in a few seconds. Records and settings are not touched.", 'Install update', 'OKCancel', 'Question')
    if ($a -ne [System.Windows.Forms.DialogResult]::OK) { return }
    try {
        # Read again just before installing: the file must still check out.
        $r = Get-UpdateCheck -Force
        if (-not $r.Ready) { Set-Status 'UPDATES' $r.Text 'ok'; $script:UpdateState.Ready = $null; Update-UpdateMenu; return }
        $n = Install-UpdatePackage $r.Ready
        Set-Status 'UPDATED' "ATS $($r.Ready.Version) installed ($n files). Restarting..." 'ok'
        Restart-Station
    } catch { Set-Status 'UPDATE NOT INSTALLED' "$($_.Exception.Message)" 'error' }
}

function Invoke-UndoUpdate {
    $a = [System.Windows.Forms.MessageBox]::Show('Go back to the version this station had before its last update, and restart?', 'Undo the last update', 'OKCancel', 'Question')
    if ($a -ne [System.Windows.Forms.DialogResult]::OK) { return }
    try { $n = Undo-LastUpdate; Set-Status 'UPDATE UNDONE' "$n files put back. Restarting..." 'ok'; Restart-Station }
    catch { Set-Status 'NOT UNDONE' "$($_.Exception.Message)" 'warn' }
}

function Update-UpdateMenu {
    if (-not $script:miUpdate) { return }
    $p = $script:UpdateState.Ready
    $script:miUpdate.Visible = [bool]$p
    if ($p) { $script:miUpdate.Text = "Update ready: $(("$($p.Version)" -split ' ')[0]) - install and restart" }
    if ($script:miUndoUpdate) { $script:miUndoUpdate.Enabled = [IO.Directory]::Exists((Join-Path $script:AppRoot 'previous')) }
}

# ---------------------------------------------------------------- start-up
if ($mnuMain) {
    $script:miUpdate = New-Object System.Windows.Forms.ToolStripMenuItem 'Update ready'
    $script:miUpdate.Alignment = 'Right'
    $script:miUpdate.ForeColor = [System.Drawing.Color]::FromArgb(0, 102, 51)
    $script:miUpdate.Visible = $false
    $script:miUpdate.Add_Click({ Invoke-InstallUpdate; Reset-Input })
    [void]$mnuMain.Items.Add($script:miUpdate)
}
if ($mnuHelpTop) {
    [void]$mnuHelpTop.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $script:miCheckUpdate = New-MenuItem 'Check for updates' { Invoke-UpdateCheck -Force; Reset-Input }
    [void]$mnuHelpTop.DropDownItems.Add($script:miCheckUpdate)
    $script:miUndoUpdate = New-MenuItem 'Undo the last update...' { Invoke-UndoUpdate; Reset-Input }
    [void]$mnuHelpTop.DropDownItems.Add($script:miUndoUpdate)
    $script:miPublish = New-MenuItem 'Publish update...' { Invoke-PublishUpdate; Reset-Input }
    [void]$mnuHelpTop.DropDownItems.Add($script:miPublish)
    $mnuHelpTop.Add_DropDownOpening({
        $script:miCheckUpdate.Visible = (Test-GetsUpdates)
        $script:miPublish.Visible = -not (Test-OfficeMode)
        $script:miUndoUpdate.Visible = [IO.Directory]::Exists((Join-Path $script:AppRoot 'previous'))
    })
}

$script:UpdateTimer = New-Object System.Windows.Forms.Timer
$script:UpdateTimer.Interval = 60000   # the first look a minute after start, then every 4 hours
$script:UpdateTimer.Add_Tick({
    $script:UpdateTimer.Stop()
    try {
        if ((Test-GetsUpdates) -and $script:OperatorEmail -and -not $script:UpdateState.Ready -and (-not ${function:Test-StationIdle} -or (Test-StationIdle))) { Invoke-UpdateCheck -Quiet }
    } catch { } finally { $script:UpdateTimer.Interval = 4 * 3600 * 1000; $script:UpdateTimer.Start() }
})
if (-not $UiTest) { $script:UpdateTimer.Start() }
