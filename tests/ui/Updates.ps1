# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# 48-Updates.ps1: publishing a signed update to a (fake) Google Drive folder,
# and an office station checking, installing and undoing it. Two made-up
# station folders in a temp folder; the real station folder isn't touched.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XThrows([scriptblock]$b) { try { & $b; return '' } catch { return "$($_.Exception.Message)" } }
Write-Host "`n=== Updates ==="

# ---- two station folders: IT's (newer files) and the office's (older ones)
$ut = Join-Path ([IO.Path]::GetTempPath()) ("ats-upd-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$it = Join-Path $ut 'it'; $of = Join-Path $ut 'office'
function Write-UFile([string]$Root, [string]$Rel, [string]$Text) {
    $p = Join-Path $Root $Rel; $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $p)); [IO.File]::WriteAllText($p, $Text)
}
foreach ($r in $it, $of) {
    Write-UFile $r 'data\assignments.csv' 'AssetID,Name'
    Write-UFile $r 'config.json' '{"Station":"x"}'
    Write-UFile $r 'tests\t.ps1' 'test'
    Write-UFile $r 'tools\x.ps1' 'tool'
}
Write-UFile $it 'Scan-And-Print.ps1' '# ATS new'
Write-UFile $it 'lib\station\01-A.ps1' 'new A'
Write-UFile $it 'lib\station\99-New.ps1' 'brand new part'
Write-UFile $it 'templates\label.txt' 'new label'
Write-UFile $it 'Help.html' '<p>new help</p>'
Write-UFile $of 'Scan-And-Print.ps1' '# ATS old'
Write-UFile $of 'lib\station\01-A.ps1' 'old A'
Write-UFile $of 'templates\label.txt' 'old label'
Write-UFile $of 'Help.html' '<p>old help</p>'
Write-UFile $of 'data\assignments.csv' 'office records'
$script:UpdateSigningPath = Join-Path $it 'data\update-signing.dat'

# ---- Google, faked: a sign-in and a Drive folder
$script:FakeSignIn = $null
function Read-GoogleSignIn { return $script:FakeSignIn }
function Get-GoogleAccessToken { if (-not $script:FakeSignIn) { throw 'Not signed in to Google.' }; return 'GT-drive' }
function Set-UFakeSignIn([string]$Scopes) { $script:FakeSignIn = @{ Email = 'tech@example.test'; Scope = "openid email $Scopes"; RefreshToken = 'RT' } }
$script:Drive = @{}     # id -> @{ Name; Parent; Text; Modified }
$script:DriveCalls = New-Object System.Collections.ArrayList
function Invoke-DriveRequest([string]$Method, [string]$Uri, $Body = $null, [string]$ContentType = '') {
    [void]$script:DriveCalls.Add("$Method $Uri")
    if ($Method -eq 'Get' -and $Uri -like '*/drive/v3/files?q=*') {
        $q = [Uri]::UnescapeDataString(([regex]::Match($Uri, 'q=([^&]+)')).Groups[1].Value)
        $fid = ([regex]::Match($q, "^'([^']+)' in parents")).Groups[1].Value
        $hits = @($script:Drive.Keys | Where-Object { $script:Drive[$_].Parent -eq $fid -and $script:Drive[$_].Name -eq 'ats-update.json' } | ForEach-Object { [pscustomobject]@{ id = $_; name = 'ats-update.json'; modifiedTime = $script:Drive[$_].Modified } })
        return [pscustomobject]@{ files = $hits }
    }
    if ($Method -eq 'Post' -and $Uri -like '*/drive/v3/files?*') {
        $m = $Body | ConvertFrom-Json; $id = "F$($script:Drive.Count + 1)"
        $script:Drive[$id] = @{ Name = [string]$m.name; Parent = [string]@($m.parents)[0]; Text = ''; Modified = '' }
        return [pscustomobject]@{ id = $id }
    }
    if ($Method -eq 'Patch' -and $Uri -like '*/upload/drive/v3/files/*uploadType=media*') {
        $id = ([regex]::Match($Uri, '/files/([^?]+)')).Groups[1].Value
        $script:Drive[$id].Text = [Text.Encoding]::UTF8.GetString([byte[]]$Body)
        $script:Drive[$id].Modified = [DateTime]::UtcNow.Ticks.ToString() + $script:DriveCalls.Count
        return [pscustomobject]@{ id = $id }
    }
    if ($Method -eq 'Get' -and $Uri -like '*alt=media*') {
        $id = ([regex]::Match($Uri, '/files/([^?]+)')).Groups[1].Value
        # Invoke-RestMethod hands back a JSON file already parsed.
        return ($script:Drive[$id].Text | ConvertFrom-Json)
    }
    throw "unexpected call $Method $Uri"
}

$wasCfg = @{ StationMode = $cfg['StationMode']; UpdateFolderId = $cfg['UpdateFolderId']; GetUpdates = $cfg['GetUpdates'] }
$wasRoot = $script:AppRoot
try {
    # ---- what goes in an update
    $files = @(Get-UpdateFiles $it)
    XCheck 'update has the program files' (($files -contains 'Scan-And-Print.ps1') -and ($files -contains 'lib\station\99-New.ps1') -and ($files -contains 'templates\label.txt') -and ($files -contains 'Help.html')) ($files -join ', ')
    XCheck 'update never has data, config.json, tests or tools' (-not @($files | Where-Object { $_ -like 'data\*' -or $_ -eq 'config.json' -or $_ -like 'tests\*' -or $_ -like 'tools\*' }).Count) ($files -join ', ')
    XCheck 'folder link parsed' ((ConvertTo-DriveFolderId 'https://drive.google.com/drive/folders/1AbCdEfGhIjKlMnOp?usp=sharing') -eq '1AbCdEfGhIjKlMnOp')
    XCheck 'not a folder link refused' ((ConvertTo-DriveFolderId 'hello there') -eq '')

    # ---- publishing (IT's station)
    $cfg['StationMode'] = 'Full'; $cfg['UpdateFolderId'] = ''
    $e = XThrows { Publish-Update -Root $it }
    XCheck 'publish needs the folder set' ($e -like '*updates folder*') $e
    $cfg['UpdateFolderId'] = 'FOLDER-0123456789'
    $e = XThrows { Publish-Update -Root $it }
    XCheck 'publish needs a sign-in' ($e -like '*Sign in*') $e
    Set-UFakeSignIn 'https://www.googleapis.com/auth/spreadsheets'
    $e = XThrows { Publish-Update -Root $it }
    XCheck 'publish needs Drive access' ($e -like '*can''t write to Google Drive*') $e
    XCheck 'nothing sent to Drive before that' ($script:DriveCalls.Count -eq 0) "$($script:DriveCalls.Count)"
    Set-UFakeSignIn 'https://www.googleapis.com/auth/spreadsheets https://www.googleapis.com/auth/drive.file'
    $script:OperatorName = 'Odo Pemberly' + [char]0xE9
    $r = $null; $e = XThrows { $script:R1 = Publish-Update -Root $it }; $r = $script:R1
    XCheck 'publish works' (-not $e -and $r.Version) $e
    XCheck 'the first publish makes the signing key' ($r.New -and [IO.File]::Exists($script:UpdateSigningPath) -and [IO.File]::Exists((Join-Path $it 'update-key.xml')))
    XCheck 'the private key is not in the public key file' (-not ([IO.File]::ReadAllText((Join-Path $it 'update-key.xml')) -match '<D>'))
    XCheck 'the private key file is encrypted' (-not ([IO.File]::ReadAllText($script:UpdateSigningPath) -match '<RSAKeyValue>|<D>'))
    XCheck 'one update file in the folder' ($script:Drive.Count -eq 1 -and $script:Drive['F1'].Parent -eq 'FOLDER-0123456789')
    XCheck 'the update file is plain ASCII' (-not ($script:Drive['F1'].Text -match '[^\x00-\x7F]'))
    XCheck 'the public key goes out with the update' ((@((ConvertFrom-Json ($script:Drive['F1'].Text | ConvertFrom-Json).Manifest).Files | ForEach-Object { $_.Path }) -contains 'update-key.xml'))
    Start-Sleep -Milliseconds 20
    $e = XThrows { $script:R2 = Publish-Update -Root $it }
    XCheck 'publishing again replaces the same file' (-not $e -and $script:Drive.Count -eq 1 -and -not $script:R2.New) $e
    $cfg['StationMode'] = 'Office'
    $e = XThrows { Publish-Update -Root $it }
    XCheck 'an Office station can''t publish' ($e -like '*IT''s station*') $e

    # ---- checking (the office)
    Set-UFakeSignIn 'https://www.googleapis.com/auth/spreadsheets'
    $e = XThrows { Get-UpdateCheck -Force -Root $of }
    XCheck 'checking needs Drive read access' ($e -like '*can''t read Google Drive*') $e
    Set-UFakeSignIn 'https://www.googleapis.com/auth/spreadsheets https://www.googleapis.com/auth/drive.readonly'
    $e = XThrows { Get-UpdateCheck -Force -Root $of }
    XCheck 'no update-key.xml: nothing installed' ($e -like '*update-key.xml*') $e
    # A different key on the office station: the update isn't trusted.
    $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider 2048; $rsa.PersistKeyInCsp = $false
    [IO.File]::WriteAllText((Join-Path $of 'update-key.xml'), $rsa.ToXmlString($false)); $otherPriv = $rsa.ToXmlString($true); $rsa.Dispose()
    $e = XThrows { Get-UpdateCheck -Force -Root $of }
    XCheck 'signed by another key: refused' ($e -like '*NOT signed*') $e
    [IO.File]::Copy((Join-Path $it 'update-key.xml'), (Join-Path $of 'update-key.xml'), $true)
    $c = $null; $e = XThrows { $script:C1 = Get-UpdateCheck -Force -Root $of }; $c = $script:C1
    XCheck 'the update checks out' (-not $e -and $c.Ready -and $c.Ready.Version -eq $script:R2.Version) $e
    XCheck 'the publisher''s name came through' ([string]$c.Ready.Manifest.By -eq ('Odo Pemberly' + [char]0xE9)) "$($c.Ready.Manifest.By)"

    # ---- tampering
    $good = $script:Drive['F1'].Text
    $o = $good | ConvertFrom-Json
    $zb = [Convert]::FromBase64String($o.Zip); $zb[$zb.Length - 30] = $zb[$zb.Length - 30] -bxor 0xFF
    $bad = [ordered]@{ Manifest = $o.Manifest; Signature = $o.Signature; Zip = [Convert]::ToBase64String($zb) } | ConvertTo-Json -Compress
    $e = XThrows { Read-UpdatePackage $bad $of }
    XCheck 'changed files: refused' ($e -like '*don''t match*') $e
    $bad = [ordered]@{ Manifest = ($o.Manifest -replace '"Version":"', '"Version":"9'); Signature = $o.Signature; Zip = $o.Zip } | ConvertTo-Json -Compress
    $e = XThrows { Read-UpdatePackage $bad $of }
    XCheck 'changed list: refused' ($e -like '*NOT signed*') $e
    $resigned = [ordered]@{ Manifest = $o.Manifest; Signature = (New-UpdateSignature $o.Manifest $otherPriv); Zip = $o.Zip } | ConvertTo-Json -Compress
    $e = XThrows { Read-UpdatePackage $resigned $of }
    XCheck 're-signed by someone else: refused' ($e -like '*NOT signed*') $e
    $e = XThrows { Read-UpdatePackage 'not json at all' $of }
    XCheck 'a damaged file: refused' ($e -like '*damaged*') $e

    # A signed package that reaches outside the folder, or into data\, is refused.
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    function New-UEvilPackage([string]$Name) {
        $ms = New-Object IO.MemoryStream; $z = New-Object IO.Compression.ZipArchive($ms, [IO.Compression.ZipArchiveMode]::Create, $true)
        $b = [Text.Encoding]::UTF8.GetBytes('evil'); $en = $z.CreateEntry($Name); $s = $en.Open(); $s.Write($b, 0, $b.Length); $s.Dispose(); $z.Dispose()
        return @{ Version = '2099.01.01.0000'; Zip = $ms.ToArray(); Manifest = [pscustomobject]@{ Files = @([pscustomobject]@{ Path = $Name; Sha256 = (Get-BytesSha256 $b) }) } }
    }
    foreach ($n in '../outside.txt', 'data/assignments.csv', 'config.json') {
        $e = XThrows { Install-UpdatePackage (New-UEvilPackage $n) $of }
        XCheck "a file at $n is refused" ($e -like '*Refused*') $e
    }
    XCheck 'nothing written by a refused package' (-not [IO.File]::Exists((Join-Path $ut 'outside.txt')) -and ([IO.File]::ReadAllText((Join-Path $of 'data\assignments.csv')) -eq 'office records') -and -not [IO.File]::Exists((Join-Path $of 'version.json')))

    # ---- installing
    $n = 0; $e = XThrows { $script:N1 = Install-UpdatePackage $c.Ready $of }; $n = $script:N1
    XCheck 'install works' (-not $e -and $n -ge 5) "$e $n"
    XCheck 'new files are in' (([IO.File]::ReadAllText((Join-Path $of 'lib\station\01-A.ps1')) -eq 'new A') -and ([IO.File]::ReadAllText((Join-Path $of 'lib\station\99-New.ps1')) -eq 'brand new part') -and ([IO.File]::ReadAllText((Join-Path $of 'Scan-And-Print.ps1')) -eq '# ATS new'))
    XCheck 'records and settings not touched' (([IO.File]::ReadAllText((Join-Path $of 'data\assignments.csv')) -eq 'office records') -and ([IO.File]::ReadAllText((Join-Path $of 'config.json')) -eq '{"Station":"x"}'))
    XCheck 'the replaced files are kept in previous' ([IO.File]::ReadAllText((Join-Path $of 'previous\lib\station\01-A.ps1')) -eq 'old A')
    XCheck 'version recorded' ((Get-InstalledVersion $of) -eq $c.Ready.Version) (Get-InstalledVersion $of)
    $e = XThrows { $script:C2 = Get-UpdateCheck -Force -Root $of }
    XCheck 'then it is up to date' (-not $e -and -not $script:C2.Ready -and $script:C2.Text -like 'Up to date*') "$e $($script:C2.Text)"
    XCheck 'an older version is not newer' ((Compare-UpdateVersion '2026.12.01.0900 abc' '2026.12.17.1000 def') -lt 0)

    # ---- undo
    $e = XThrows { $script:U1 = Undo-LastUpdate $of }
    XCheck 'undo works' (-not $e -and $script:U1 -ge 3) $e
    XCheck 'old files are back' (([IO.File]::ReadAllText((Join-Path $of 'lib\station\01-A.ps1')) -eq 'old A') -and ([IO.File]::ReadAllText((Join-Path $of 'Help.html')) -eq '<p>old help</p>'))
    XCheck 'no version after undoing the first update' (-not [IO.File]::Exists((Join-Path $of 'version.json')) -and -not [IO.Directory]::Exists((Join-Path $of 'previous')))
    $e = XThrows { Undo-LastUpdate $of }
    XCheck 'nothing to undo twice' ($e -like '*no earlier version*') $e

    # ---- the menu bar and Help menu
    $cfg['GetUpdates'] = $true; $cfg['StationMode'] = 'Office'
    $script:AppRoot = $of; $script:UpdateState.Ready = $null; $script:UpdateState.SeenModified = ''
    Invoke-UpdateCheck -Quiet
    XCheck 'Update ready shows at the top right' ($script:miUpdate -and $script:miUpdate.Available -and $script:miUpdate.Text -like 'Update ready*') "$($script:miUpdate.Text) / $($script:UpdateState.Error)"
    XCheck 'Help menu has the update items' ($script:miCheckUpdate -and $script:miUndoUpdate -and $script:miPublish)
    XCheck 'Get updates needs a folder' (-not (& { $cfg['UpdateFolderId'] = ''; Test-GetsUpdates }))
    $cfg['UpdateFolderId'] = 'FOLDER-0123456789'
    $script:UpdateState.Ready = $null; Update-UpdateMenu
    XCheck 'Update ready hidden when none' (-not $script:miUpdate.Available)

    # ---- Station settings > Office and sharing
    $tc = New-Object System.Windows.Forms.TabControl
    $cfg['StationMode'] = 'Full'
    $u = Add-OfficeSettingsTab $tc
    XCheck 'settings have the updates folder' ($u.UpdFolder -and $u.GetUpd -and $u.UpdFolder.Text -like '*folders/FOLDER-0123456789')
    $u.UpdFolder.Text = 'not a link'
    $why = Save-OfficeSettings $u
    XCheck 'a bad folder link is refused' ($why -like '*Drive folder link*') $why
    $u.UpdFolder.Text = ''; $u.GetUpd.Checked = $true
    $why = Save-OfficeSettings $u
    XCheck 'Get updates without a folder is refused' ($why -like '*updates folder*') $why
    $u.UpdFolder.Text = 'https://drive.google.com/drive/folders/1ZyXwVuTsRqPoNm'; $u.GetUpd.Checked = $true
    $why = Save-OfficeSettings $u
    XCheck 'folder and Get updates saved' (-not $why -and $cfg['UpdateFolderId'] -eq '1ZyXwVuTsRqPoNm' -and $cfg['GetUpdates']) $why
    $tc.Dispose()
} finally {
    foreach ($k in $wasCfg.Keys) { $cfg[$k] = $wasCfg[$k] }
    $script:AppRoot = $wasRoot
    $script:UpdateState.Ready = $null; Update-UpdateMenu
    try { [IO.Directory]::Delete($ut, $true) } catch { }
}

Write-Host "Updates: $script:XPass passed, $script:XFail failed"
