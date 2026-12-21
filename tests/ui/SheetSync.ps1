# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# 47-SheetSync.ps1: sign-in before changes, Office mode, and the shared Google
# Sheet, against a fake Sheet held in memory. Made-up people (example.test).
# No student names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== SheetSync ==="

# ---- Google, faked: a sign-in that can be switched on and off, and a Sheet.
$script:FakeSignIn = $null
function Read-GoogleSignIn { return $script:FakeSignIn }
function Get-GoogleAccessToken { if (-not $script:FakeSignIn) { throw 'Not signed in to Google.' }; return 'GT-sheet' }
function Invoke-GoogleSignOut { $script:FakeSignIn = $null; Update-Operator }
$script:Tabs = @{}            # tab -> ArrayList of string[]
$script:SheetDown = $false
$script:SheetCalls = New-Object System.Collections.ArrayList
function Get-FakeRange([string]$Uri) {
    $m = [regex]::Match($Uri, '/values/([^?:]+)')
    $r = [Uri]::UnescapeDataString($m.Groups[1].Value)
    $t = [regex]::Match($r, "^'(.+)'!([A-Z]+)(\d+)(?::([A-Z]+)(\d*))?$")
    return @{ Tab = $t.Groups[1].Value; Row = [int]$t.Groups[3].Value; To = $(if ($t.Groups[5].Value) { [int]$t.Groups[5].Value } else { 0 }) }
}
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:SheetCalls.Add("$Method $Uri")
    if ($script:SheetDown) { $e = New-Object System.Exception('Google said (0): no answer'); $e.Data['Status'] = 0; throw $e }
    if ($Uri -notlike 'https://sheets.googleapis.com/v4/spreadsheets/SHEET-TEST-0123456789abcdef*') { throw "unexpected call $Method $Uri" }
    if ($Method -eq 'Get' -and $Uri -like '*fields=sheets.properties.title') {
        return [pscustomobject]@{ sheets = @($script:Tabs.Keys | ForEach-Object { [pscustomobject]@{ properties = [pscustomobject]@{ title = $_ } } }) }
    }
    if ($Method -eq 'Post' -and $Uri -like '*:batchUpdate') {
        foreach ($q in $Body.requests) { $script:Tabs[[string]$q.addSheet.properties.title] = New-Object System.Collections.ArrayList }
        return [pscustomobject]@{}
    }
    if ($Method -eq 'Get' -and $Uri -like '*/values:batchGet?*') {
        $vrs = @(foreach ($m in [regex]::Matches($Uri, 'ranges=([^&]+)')) {
            $one = Invoke-GoogleRequest -Method Get -Uri ("https://sheets.googleapis.com/v4/spreadsheets/SHEET-TEST-0123456789abcdef/values/" + $m.Groups[1].Value)
            [pscustomobject]@{ values = $one.values }
        })
        return [pscustomobject]@{ valueRanges = $vrs }
    }
    $g = Get-FakeRange $Uri
    $rows = $script:Tabs[$g.Tab]
    if ($null -eq $rows) { throw "no tab $($g.Tab)" }
    if ($Method -eq 'Get') {
        $to = if ($g.To) { [Math]::Min($g.To, $rows.Count) } else { $rows.Count }
        if ($g.Row -gt $to) { return [pscustomobject]@{ range = 'x' } }
        $v = @(); for ($i = $g.Row - 1; $i -lt $to; $i++) { $v += , @($rows[$i]) }
        return [pscustomobject]@{ values = $v }
    }
    if ($Method -eq 'Put') {
        $i = $g.Row - 1
        foreach ($r in $Body.values) { while ($rows.Count -le $i) { [void]$rows.Add([string[]]@()) }; $rows[$i] = [string[]]@($r); $i++ }
        return [pscustomobject]@{}
    }
    if ($Method -eq 'Post' -and $Uri -like '*:append*') { foreach ($r in $Body.values) { [void]$rows.Add([string[]]@($r)) }; return [pscustomobject]@{} }
    if ($Method -eq 'Post' -and $Uri -like '*:clear') { $rows.Clear(); return [pscustomobject]@{} }
    throw "unexpected call $Method $Uri"
}
function Set-FakeSignIn([string]$Email, [switch]$NoSheets) {
    $sc = 'openid email https://www.googleapis.com/auth/admin.directory.device.chromeos'
    if (-not $NoSheets) { $sc += ' https://www.googleapis.com/auth/spreadsheets' }
    $script:FakeSignIn = @{ Email = $Email; Scope = $sc; RefreshToken = 'RT' }
    Update-Operator
}
function Get-LastLine([string]$Path) { return (@([IO.File]::ReadAllLines($Path))[-1] -replace '"', '') }

# ---- sign-in before changes
$cfg['RequireSignIn'] = $true
$script:RequireSignIn = $true
Update-Operator
XCheck 'not signed in: the Windows user is the operator, and changes are refused' (-not $script:OperatorEmail -and $script:OperatorName -eq $env:USERNAME -and -not (Test-CanChange))
XCheck '  the menu bar says so at the right' ($script:miSignIn -and $script:miSignIn.Text -like 'Not signed in*sign in to make changes' -and "$($script:miSignIn.Alignment)" -eq 'Right') "$($script:miSignIn.Text)"
$err = ''; try { Add-LogLines $script:LoansPath @('should,not,be,written') } catch { $err = "$($_.Exception.Message)" }
XCheck '  a record write is refused, nothing written' ($err -like 'Sign in first*' -and -not ((Test-Path $script:LoansPath) -and ([IO.File]::ReadAllText($script:LoansPath) -like '*should,not,be,written*'))) $err
Set-ScanMode 'CheckIn' -Quiet
$before = @(Get-Content -LiteralPath $script:IssuePath).Count
Invoke-Scan 'CND0000000'
XCheck '  a scan says sign in first and does nothing' ($lblStatus.Text -eq 'SIGN IN FIRST' -and @(Get-Content -LiteralPath $script:IssuePath).Count -eq $before) "$($lblStatus.Text)"
Set-FakeSignIn 'tech.person@staff.example.test'
XCheck 'signed in: the Google account is the operator' ($script:OperatorEmail -eq 'tech.person@staff.example.test' -and $script:OperatorName -eq 'tech.person@staff.example.test' -and (Test-CanChange))
XCheck '  the menu bar shows who' ($script:miSignIn.Text -eq 'Signed in: tech.person@staff.example.test') "$($script:miSignIn.Text)"
if (-not (Test-Path $script:LoansPath)) { Set-Content -LiteralPath $script:LoansPath -Value 'LoanId,Event,AssetID,Serial,StudentID,StudentName,DueUtc,TimestampUtc,Operator,Notes' -Encoding UTF8 }
Add-LogLines $script:LoansPath @((@('L-T1', 'Out', 'ZZ-9001', 'SN-ZZ9001', 'S-ZED1', 'Zed Newperson', '2026-12-18T20:30:00Z', '2026-12-18T14:00:00Z', $script:OperatorName, '') | ForEach-Object { ConvertTo-CsvField $_ }) -join ',')
XCheck '  records now carry the Google account as Operator' ((Get-LastLine $script:LoansPath) -like '*,tech.person@staff.example.test,*')
Invoke-GoogleSignOut
XCheck 'sign out: back to refusing changes' (-not $script:OperatorEmail -and -not (Test-CanChange))
$script:RequireSignIn = $false
XCheck 'RequireSignIn off: changes allowed without a sign-in' (Test-CanChange)
$script:RequireSignIn = $true
Set-FakeSignIn 'tech.person@staff.example.test'

# ---- Office mode
XCheck 'Full mode: Fix menu and imports show; all Google scopes, Sheets included' ($mnuFix.Available -and (@(Get-GoogleScopes) -join ' ') -like '*chromeos*spreadsheets*')
XCheck 'Full mode: Refresh from Google is on the menu bar, after Help' ($miRefreshGoogle.Available -and $mnuMain.Items.IndexOf($miRefreshGoogle) -eq $mnuMain.Items.IndexOf($mnuHelpTop) + 1)
XCheck '  and in the sign-in menu, right after Sync with the shared Sheet now' ($script:miRefreshGoogleSync.Available -and $script:miSignIn.DropDownItems.IndexOf($script:miRefreshGoogleSync) -eq $script:miSignIn.DropDownItems.IndexOf($script:miSyncNow) + 1)
$fakeSi = $script:FakeSignIn; $script:FakeSignIn = @{ Email = 'tech.person@staff.example.test' }
$rr = & {
    function Update-GoogleDeviceCache { param($Progress) & $Progress 'Read 5 Chromebooks...'; return @{ Count = 5; Ous = @('/Made/Up'); Path = '' } }
    function Sync-LoanerOuPool { return @('ZZ-LOAN1') }
    Invoke-GoogleRefreshNow
}
XCheck '  clicking it reads Google, then picks up new loaners from the loaner OU' ($rr.Count -eq 5 -and $lblStatus.Text -eq 'REFRESHED FROM GOOGLE' -and $lblStatusSub.Text -like 'Read 5 Chromebooks from 1 OU(s). 1 new loaner(s)*ZZ-LOAN1*' -and $miRefreshGoogle.Enabled) "$($lblStatus.Text) $($lblStatusSub.Text)"
$script:FakeSignIn = $null
$null = Invoke-GoogleRefreshNow
XCheck '  not signed in: says to sign in, reads nothing' ($lblStatus.Text -eq 'NOT REFRESHED' -and $lblStatusSub.Text -like 'Sign in to Google first*') $lblStatusSub.Text
$script:FakeSignIn = $fakeSi
$cfg['StationMode'] = 'Office'; Update-OfficeView
XCheck 'Office mode: Refresh from Google hidden, on the menu bar and beside Sync now' (-not $miRefreshGoogle.Available -and -not $script:miRefreshGoogleSync.Available)
$hid = @($mnuFile.DropDownItems | Where-Object { $_.Text -eq 'Import student roster...' })[0]
XCheck 'Office mode: Fix menu and Import student roster... hidden, Back up now kept' ((Test-OfficeMode) -and -not $mnuFix.Available -and -not $hid.Available -and @($mnuFile.DropDownItems | Where-Object { $_.Text -eq 'Back up now' })[0].Available)
XCheck '  Jamf and SolarWinds sign-ins hidden; Station settings kept' (-not @($mnuSetup.DropDownItems | Where-Object { $_.Text -eq 'Jamf sign-in...' })[0].Available -and @($mnuSetup.DropDownItems | Where-Object { $_.Text -eq 'Station settings...' })[0].Available)
Set-ScanMode 'Tag' -Quiet
XCheck '  never tags: Tag mode becomes Hand out' ($script:ScanMode -eq 'HandOut') $script:ScanMode
XCheck '  Google sign-in asks only who it is, Sheets and reading Drive (no Admin access)' ((@(Get-GoogleScopes) -join ' ') -eq 'openid email https://www.googleapis.com/auth/spreadsheets https://www.googleapis.com/auth/drive.readonly')
XCheck '  window title says Office' ($form.Text -eq 'Asset Tagging Station - Office') $form.Text
function MenuShown($m) { @($m.DropDownItems | Where-Object { $_.Available } | ForEach-Object { if ($_ -is [System.Windows.Forms.ToolStripSeparator]) { '-' } else { $_.Text } }) -join '|' }
XCheck '  File: only Back up now, Open the station folder, Exit' ((MenuShown $mnuFile) -eq 'Back up now|Open the station folder|Exit') (MenuShown $mnuFile)
XCheck '  Setup: only Station settings and Google sign-in' (@((MenuShown $mnuSetup) -split '\|' | Sort-Object) -join '|' -eq 'Google sign-in...|Station settings...') (MenuShown $mnuSetup)
XCheck '  Reports: only Daily activity and Loaners' (@((MenuShown $mnuReports) -split '\|' | Sort-Object) -join '|' -eq 'Daily activity...|Loaners...') (MenuShown $mnuReports)
$imp = @($mnuFile.DropDownItems | Where-Object { $_.Text -eq 'Import asset IDs...' })[0]
XCheck '  hidden items are disabled too (no shortcut keys)' (-not $imp.Enabled)
$script:FullMenusWere = $null

# ---- Station settings > Office and sharing
$cfg['StationMode'] = 'Full'; $cfg['OfficePinHash'] = ''; Update-OfficeView
XCheck 'back to Full: the menus come back' ($imp.Enabled -and $imp.Available -and (MenuShown $mnuFile) -like 'Import asset IDs...|*' -and (MenuShown $mnuReports) -like '*Manage Chromebooks*') (MenuShown $mnuFile)
$saved = Show-StationSettings -Test {
    param($d)
    $d.Controls.Find('rbModeOffice', $true)[0].Checked = $true
    $d.Controls.Find('txtOfficePin', $true)[0].Text = '4321'
    $d.Controls.Find('chkNoPin', $true)[0].Checked = $false
    $d.Controls.Find('txtSharedSheet', $true)[0].Text = 'https://docs.google.com/spreadsheets/d/SHEET-TEST-0123456789abcdef/edit?usp=sharing'
    $d.Controls.Find('chkSheetSync', $true)[0].Checked = $true
    $d.Controls.Find('txtSheetPass', $true)[0].Text = 'made-up passphrase 01'
    return [System.Windows.Forms.DialogResult]::OK
}
XCheck '  the passphrase is not saved anywhere, only a key encrypted for this Windows user' ((Test-Path $script:SheetKeyPath) -and ([IO.File]::ReadAllText($script:SheetKeyPath) -notlike '*made-up passphrase*') -and ([IO.File]::ReadAllText($ConfigPath) -notlike '*made-up passphrase*') -and (Get-SheetCipherKey).Length -eq 64)
XCheck 'settings: Office mode, a PIN (hash only) and the Sheet from its link' ($saved -and (Test-OfficeMode) -and $cfg.OfficePinHash -eq (Get-PinHash '4321') -and $cfg.OfficePinHash -notlike '*4321*' -and $cfg.SharedSheetId -eq 'SHEET-TEST-0123456789abcdef' -and $cfg.SharedSheetSync) "$saved $($cfg.StationMode) $($cfg.SharedSheetId)"
$tabsSeen = @()
$null = Show-StationSettings -Test { param($d) $script:tabsSeen = @($d.Controls.Find('tabSettings', $true)[0].TabPages | ForEach-Object { $_.Text }); return [System.Windows.Forms.DialogResult]::Cancel }
XCheck '  in Office mode only Loaners, Office and sharing, and Email show' (($script:tabsSeen -join '|') -eq 'Loaners|Office and sharing|Email') ($script:tabsSeen -join '|')
$saved = Show-StationSettings -Test { param($d) $d.Controls.Find('rbModeFull', $true)[0].Checked = $true; $d.Controls.Find('txtLeavePin', $true)[0].Text = '0000'; return [System.Windows.Forms.DialogResult]::OK }
XCheck '  leaving Office mode with the wrong PIN is refused' (-not $saved -and (Test-OfficeMode) -and $lblStatus.Text -eq 'SETTINGS NOT SAVED')
$saved = Show-StationSettings -Test { param($d) $d.Controls.Find('rbModeFull', $true)[0].Checked = $true; $d.Controls.Find('txtLeavePin', $true)[0].Text = '4321'; return [System.Windows.Forms.DialogResult]::OK }
XCheck '  with the right PIN it goes back to Full' ($saved -and -not (Test-OfficeMode) -and $mnuFix.Available)
$saved = Show-StationSettings -Test { param($d) $d.Controls.Find('txtSheetPass', $true)[0].Text = 'too short'; return [System.Windows.Forms.DialogResult]::OK }
XCheck '  a passphrase under 12 characters is refused' (-not $saved -and $lblStatus.Text -eq 'SETTINGS NOT SAVED')
$saved = Show-StationSettings -Test { param($d) $d.Controls.Find('txtSharedSheet', $true)[0].Text = 'https://example.test/not-a-sheet'; return [System.Windows.Forms.DialogResult]::OK }
XCheck '  a link that is not a Sheet is refused' (-not $saved -and $cfg.SharedSheetId -eq 'SHEET-TEST-0123456789abcdef')
Invoke-GoogleSignOut
$saved = Show-StationSettings -Test { param($d) return [System.Windows.Forms.DialogResult]::OK }
XCheck '  not signed in: settings are not saved' (-not $saved -and $lblStatus.Text -eq 'SETTINGS NOT SAVED')
Set-FakeSignIn 'tech.person@staff.example.test'
XCheck 'ConvertTo-SheetId: link, bare ID, junk' ((ConvertTo-SheetId 'https://docs.google.com/spreadsheets/d/1LtOXRAwNW2rlQzDzv3pToGp/edit') -eq '1LtOXRAwNW2rlQzDzv3pToGp' -and (ConvertTo-SheetId 'abcdefghijklmnopqrstuvwxyz') -eq 'abcdefghijklmnopqrstuvwxyz' -and (ConvertTo-SheetId 'nope') -eq '')

# ---- the first sync: every shared record goes up, once
Remove-Item -LiteralPath $script:SheetStatePath, $script:SheetOutboxPath, $script:SheetKeysPath -ErrorAction SilentlyContinue
$script:SheetKeys = $null
$localLoans = @(Get-FileDataLines $script:LoansPath).Count
$localIssues = @(Get-FileDataLines $script:IssuePath).Count
$r = Invoke-SheetSync -Quiet
XCheck 'first sync: the tabs are made, _files too' ($r -and $script:Tabs.ContainsKey('issues') -and $script:Tabs.ContainsKey('loans') -and $script:Tabs.ContainsKey('students') -and $script:Tabs.ContainsKey('_files')) "$($script:SheetStatus.Error) $($script:SheetStatus.Where)"
$top = @($script:Tabs['loans'][0])
XCheck '  each tab: Key, Station, Data, then its columns encrypted' ($top.Count -eq 4 -and ($top[0..2] -join ',') -eq 'Key,Station,Data' -and $top[3] -like 'v1:*' -and ((Get-SheetTabColumns $top) -join ',') -eq 'LoanId,Event,AssetID,Serial,StudentID,StudentName,DueUtc,TimestampUtc,Operator,Notes') ($top[0..2] -join ',')
$plain = @($script:Tabs.Values | ForEach-Object { $_ } | ForEach-Object { $_ } | Where-Object { $_ -like '*Zed Newperson*' -or $_ -like '*@staff.example.test*' -or $_ -like '*LoanId*' })
XCheck '  nothing in the Sheet is readable: no names, emails or column names' (-not $plain.Count) ("$($plain.Count) readable cell(s)")
XCheck '  a plain Read me tab explains the Sheet' ($script:Tabs.ContainsKey('Read me') -and (@($script:Tabs['Read me'] | ForEach-Object { $_[0] }) -join ' ') -like '*shared database for ATS*encrypted and can only be read inside ATS*')
$script:Tabs['Read me'][4] = [string[]]@('Questions: ask the IT office.')
$null = Invoke-SheetCall 'Get' '?fields=sheets.properties.title'
$null = Invoke-SheetSync -Quiet
XCheck '  and is never overwritten (it can be reworded)' ($script:Tabs['Read me'][4][0] -eq 'Questions: ask the IT office.')
XCheck '  the passphrase check is in _ats' (@($script:Tabs['_ats'][0])[1] -eq (Get-SheetCheckValue))
XCheck '  every local row is sent once' (($script:Tabs['loans'].Count - 1) -eq $localLoans -and ($script:Tabs['issues'].Count - 1) -eq $localIssues) "loans $($script:Tabs['loans'].Count - 1)/$localLoans issues $($script:Tabs['issues'].Count - 1)/$localIssues"
XCheck '  the student list goes up whole, and is listed in _files' (($script:Tabs['students'].Count - 2) -eq @(Get-FileDataLines $script:StudentsPath).Count -and @($script:Tabs['_files'] | Where-Object { $_[0] -eq 'students' }).Count -eq 1)
$n0 = $script:Tabs['loans'].Count
$r = Invoke-SheetSync -Quiet
XCheck '  a second sync sends and adds nothing' ($r -and $r.In -eq 0 -and $r.Out -eq 0 -and $script:Tabs['loans'].Count -eq $n0) "in $($r.In) out $($r.Out)"
XCheck '  the menu says it is up to date' ((Get-SheetStatusText) -like 'Shared Sheet: up to date at*') (Get-SheetStatusText)

# ---- a new record here goes up
Add-LogLines $script:LoansPath @((@('L-T2', 'Back', 'ZZ-9001', 'SN-ZZ9001', 'S-ZED1', 'Zed Newperson', '', '2026-12-18T19:00:00Z', $script:OperatorName, 'back') | ForEach-Object { ConvertTo-CsvField $_ }) -join ',')
XCheck 'a new record is queued for the Sheet' (@(Get-SheetOutbox).Count -eq 1 -and @(Get-SheetOutbox)[0].Tab -eq 'loans')
$r = Invoke-SheetSync -Quiet
$last = @($script:Tabs['loans'][$script:Tabs['loans'].Count - 1])
$open = (Unprotect-SheetText $last[2]) -replace '"', ''
XCheck '  sent: outbox empty, the row is in the tab, encrypted, with this station' ($r.Out -eq 1 -and @(Get-SheetOutbox).Count -eq 0 -and $last[2] -like 'v1:*' -and $open -like 'L-T2,Back,*,tech.person@staff.example.test,back' -and $last[1] -like "$env:COMPUTERNAME-*") $open

# ---- a record from the other station comes down
$hdr = @($script:Tabs['loans'][0])
[void]$script:Tabs['loans'].Add([string[]]@('k-other-0001', 'OFFICE-PC-ab12', (Protect-SheetText 'L-O1,Out,ZZ-9002,SN-ZZ9002,S-ZED1,Zed Newperson,2026-12-19T20:30:00Z,2026-12-19T14:05:00Z,principal@staff.example.test,office loan')))
$q0 = @(Get-SheetOutbox).Count
$r = Invoke-SheetSync -Quiet
XCheck 'the other station''s record is added here' ($r.In -eq 1 -and (Get-LastLine $script:LoansPath) -like 'L-O1,Out,ZZ-9002,*principal@staff.example.test,office loan') (Get-LastLine $script:LoansPath)
XCheck '  only the loans are read again, not everything' ((@($r.Tabs) -join ',') -eq 'loans' -and (@($script:SheetReloaded) -join ',') -eq 'Initialize-Loaners') "$(@($r.Tabs) -join ',') / $(@($script:SheetReloaded) -join ',')"
XCheck '  and read in: the loan shows' ($script:LoanByAsset.ContainsKey('ZZ-9002') -and $script:LoanByAsset['ZZ-9002'].LoanId -eq 'L-O1')
XCheck '  not sent back (not queued)' (@(Get-SheetOutbox).Count -eq $q0)
$r = Invoke-SheetSync -Quiet
XCheck '  never added twice' ($r.In -eq 0 -and @(Get-FileDataLines $script:LoansPath | Where-Object { ($_ -replace '"', '') -like 'L-O1,*' }).Count -eq 1)
# A row changed by hand in the Sheet is skipped and counted.
$bad0 = $script:SheetStatus.Bad
[void]$script:Tabs['loans'].Add([string[]]@('k-other-bad1', 'OFFICE-PC-ab12', 'L-X1,Out,ZZ-9009,typed by hand'))
$r = Invoke-SheetSync -Quiet
XCheck '  a row typed in by hand is skipped, counted, and does not stop the sync' ($r -and $r.In -eq 0 -and $script:SheetStatus.Bad -eq $bad0 + 1 -and -not $script:LoanByAsset.ContainsKey('ZZ-9009') -and (Get-SheetStatusText) -like '*failed their check*') (Get-SheetStatusText)
$script:SheetStatus.Bad = 0
[void]$script:Tabs['loans'].Add([string[]]@('k-other-0002', 'OFFICE-PC-ab12', (Protect-SheetText 'L-O2,Back,ZZ-9002,SN-ZZ9002,S-ZED1,Zed Newperson,,2026-12-19T19:00:00Z,principal@staff.example.test,')))
$r = Invoke-SheetSync -Quiet
XCheck '  a return from there closes the loan here' ($r.In -eq 1 -and -not $script:LoanByAsset.ContainsKey('ZZ-9002'))
# A header line that lost its column names (a line of just "") and an empty
# saved header: the header is read from the Sheet again and every row kept.
$n0 = @(Get-FileDataLines $script:LoansPath).Count
$all = [IO.File]::ReadAllLines($script:LoansPath); $all[0] = '""'; [IO.File]::WriteAllLines($script:LoansPath, $all)
$j = Get-Content -LiteralPath $script:SheetStatePath -Raw | ConvertFrom-Json; $j.Tabs.loans.Header = @()
[IO.File]::WriteAllText($script:SheetStatePath, ($j | ConvertTo-Json -Depth 6))
XCheck 'an empty saved header reads back as none, not one blank column' (-not @((Read-SheetState).Tabs['loans'].Header).Count) "$(@((Read-SheetState).Tabs['loans'].Header).Count)"
XCheck '  a header line of just "" counts as no header' (-not @(Get-FileHeader $script:LoansPath).Count)
[void]$script:Tabs['loans'].Add([string[]]@('k-other-0003', 'OFFICE-PC-ab12', (Protect-SheetText 'L-O3,Out,ZZ-9003,SN-ZZ9003,S-ZED1,Zed Newperson,,2026-12-19T15:00:00Z,principal@staff.example.test,')))
$r = Invoke-SheetSync -Quiet
XCheck '  the sync writes the header again and keeps every row' ((@(Get-FileHeader $script:LoansPath) -join ',') -eq 'LoanId,Event,AssetID,Serial,StudentID,StudentName,DueUtc,TimestampUtc,Operator,Notes' -and @(Get-FileDataLines $script:LoansPath).Count -eq $n0 + 1) "$(@(Get-FileHeader $script:LoansPath) -join ',') $(@(Get-FileDataLines $script:LoansPath).Count)/$($n0 + 1)"
XCheck '  and the new row is read in whole' ($r.In -eq 1 -and $script:LoanByAsset.ContainsKey('ZZ-9003') -and (Get-LastLine $script:LoansPath) -like 'L-O3,Out,ZZ-9003,*') (Get-LastLine $script:LoansPath)
$all = [IO.File]::ReadAllLines($script:LoansPath); $all[0] = '""'; [IO.File]::WriteAllLines($script:LoansPath, $all)
$r = Invoke-SheetSync -Quiet
XCheck '  with nothing new coming in, the header is still mended' ((@(Get-FileHeader $script:LoansPath) -join ',') -like 'LoanId,Event,*' -and @(Get-FileDataLines $script:LoansPath).Count -eq $n0 + 1)

# ---- whole lists
$stuCols = @(ConvertFrom-HeaderLine (Unprotect-SheetText $script:Tabs['students'][1][0]))
[void]$script:Tabs['students'].Add([string[]]@(Protect-SheetText ((@('S-ZED1', 'Zed Newperson', '9', 'Room 1', 'zed.newperson@students.example.test')[0..($stuCols.Count - 1)]) -join ',')))
$fr = @($script:Tabs['_files'] | Where-Object { $_[0] -eq 'students' })[0]
$i = $script:Tabs['_files'].IndexOf($fr)
$script:Tabs['_files'][$i] = [string[]]@('students', 'otherhash0000000000000000', '2099-01-01T00:00:00Z', 'principal@staff.example.test', 'OFFICE-PC-ab12')
$r = Invoke-SheetSync -Quiet
XCheck 'a newer student list there replaces the one here' ($r -and ($r.Lists -contains 'students read') -and ([IO.File]::ReadAllText($script:StudentsPath) -like '*S-ZED1*') -and $script:Roster.ContainsKey('S-ZED1')) "$($r.Lists -join ', ')"
$r = Invoke-SheetSync -Quiet
XCheck '  and only once' ($r -and -not @($r.Lists).Count) "$($r.Lists -join ', ')"
Add-StaffMember -Email 'odo.pemberly@staff.example.test' -Name 'Odo Pemberly' -School 'AMHS' -Role 'Para' | Out-Null
$r = Invoke-SheetSync -Quiet
XCheck 'a staff list changed here goes up whole' ($r -and ($r.Lists -contains 'staff sent') -and @($script:Tabs['staff'] | Select-Object -Skip 1 | Where-Object { (Unprotect-SheetText $_[0]) -like '*odo.pemberly@staff.example.test*' }).Count -eq 1) "$($r.Lists -join ', ')"

# ---- offline: rows wait
$script:SheetDown = $true
Add-LogLines $script:LoansPath @((@('L-T3', 'Out', 'ZZ-9003', 'SN-ZZ9003', 'S-ZED1', 'Zed Newperson', '', '2026-12-20T14:00:00Z', $script:OperatorName, '') | ForEach-Object { ConvertTo-CsvField $_ }) -join ',')
$r = Invoke-SheetSync -Quiet
XCheck 'offline: the sync fails, the row waits' ($null -eq $r -and @(Get-SheetOutbox).Count -eq 1 -and (Get-SheetStatusText) -like '*last try failed*1 waiting to send*') (Get-SheetStatusText)
$script:SheetDown = $false
$r = Invoke-SheetSync -Quiet
XCheck '  back online: it is sent' ($r -and $r.Out -eq 1 -and @(Get-SheetOutbox).Count -eq 0 -and @($script:Tabs['loans'] | Select-Object -Skip 1 | Where-Object { $_[2] -like 'v1:*' -and (Unprotect-SheetText $_[2]) -like '*L-T3*' }).Count -eq 1)

# ---- another passphrase: refused
$keep = $script:SheetCipher
Save-SheetCipherKey (New-SheetCipherKey 'a different passphrase' 'SHEET-TEST-0123456789abcdef') 'SHEET-TEST-0123456789abcdef'
$r = Invoke-SheetSync -Quiet
XCheck 'a station with another passphrase is refused, nothing sent or read' ($null -eq $r -and $script:SheetStatus.Error -like '*passphrase isn''t the one*') $script:SheetStatus.Error
Save-SheetCipherKey $keep.Key $keep.SheetId
$r = Invoke-SheetSync -Quiet
XCheck '  the right one works again' ($r -ne $null)

# ---- no Sheets permission, or sharing off
Set-FakeSignIn 'tech.person@staff.example.test' -NoSheets
XCheck 'a sign-in without Sheets: not ready, says sign in again' (-not (Test-SheetReady) -and (Get-SheetStatusText) -like '*sign in again and allow Google Sheets*')
Set-FakeSignIn 'tech.person@staff.example.test'
$cfg['SharedSheetSync'] = $false
Add-LogLines $script:LoansPath @('L-T4,Out,ZZ-9004,SN-ZZ9004,S-ZED1,Zed Newperson,,2026-12-20T15:00:00Z,x,')
XCheck 'sharing off: nothing is queued' (@(Get-SheetOutbox).Count -eq 0 -and (Get-SheetStatusText) -like '*sharing is off*')

# Reads are batched: one read for every tab's new rows.
$cfg['SharedSheetSync'] = $true; $cfg['SharedSheetId'] = 'SHEET-TEST-0123456789abcdef'
$script:SheetCalls.Clear(); $script:SheetStatus.HoldUntil = $null; $script:SheetStatus.HoldMinutes = 0
$r9 = Invoke-SheetSync -Quiet
$gets = @($script:SheetCalls | Where-Object { $_ -like 'Get *' })
# The fake answers a batched read range by range; those inner calls aren't requests.
$inner = 0; foreach ($c in $gets) { if ($c -like '*values:batchGet*') { $inner += ([regex]::Matches($c, 'ranges=')).Count } }
XCheck 'a quiet sync reads in a few calls, not one per tab' ($r9 -and ($gets.Count - $inner) -le 4) "$($gets.Count - $inner) $($script:SheetStatus.Error)"
# Google says too many requests: wait, longer each time.
$script:RealGoogle = ${function:Invoke-GoogleRequest}
$script:Throw429 = $true
function Invoke-GoogleRequest { param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json); throw 'Google said (429): The remote server returned an error: (429) Too Many Requests.' }
$null = Invoke-SheetSync -Quiet
XCheck 'too many requests: waits 2 minutes, says so' ($script:SheetStatus.HoldMinutes -eq 2 -and $script:SheetStatus.HoldUntil -gt [DateTime]::UtcNow.AddMinutes(1) -and $script:SheetStatus.Error -like '*slow down*') $script:SheetStatus.Error
$null = Invoke-SheetSync -Quiet
XCheck '  then 4 minutes' ($script:SheetStatus.HoldMinutes -eq 4)
$script:SheetStatus.HoldUntil = $null; $script:SheetStatus.HoldMinutes = 0

# A tab an older build filled with no header row: rows from row 1, and this
# station never learned the columns. It is merged whole again, by the file's.
$cfg['SharedSheetSync'] = $true; $cfg['SharedSheetId'] = 'SHEET-TEST-0123456789abcdef'
function Invoke-GoogleRequest { param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json); & $script:RealGoogle @PSBoundParameters }
$lp1 = '"ZZ-7701","SN-ZZ7701","Added","","2026-12-18T12:00:00Z","tech@staff.example.test",""'
$lp2 = '"ZZ-7702","SN-ZZ7702","Added","","2026-12-18T12:00:01Z","tech@staff.example.test",""'
if (-not (Test-Path -LiteralPath $script:LoanerPoolPath)) { Set-Content -LiteralPath $script:LoanerPoolPath -Value 'AssetID,Serial,Action,School,TimestampUtc,Operator,Notes' -Encoding UTF8 }
$script:Tabs['loaner-pool'] = New-Object System.Collections.ArrayList
foreach ($l in $lp1, $lp2) { [void]$script:Tabs['loaner-pool'].Add([string[]]@((Get-SheetKey $l 1), 'OTHER-1', (Protect-SheetText $l))) }
$st = Read-SheetState; $st.Tabs['loaner-pool'] = @{ Cursor = 1; Header = @() }; Save-SheetState $st
$script:SheetStatus.HoldUntil = $null
$r10 = Invoke-SheetSync -Quiet
$pool = @(Get-FileDataLines $script:LoanerPoolPath)
XCheck 'headerless tab: rows from row 1 are read in' ($r10 -and @($pool | Where-Object { $_ -like '*ZZ-7701*' }).Count -eq 1 -and @($pool | Where-Object { $_ -like '*ZZ-7702*' }).Count -eq 1) "ok=$([bool]$r10) in=$($r10.In) tabs=$(@($r10.Tabs) -join ',') err=$($script:SheetStatus.Error) where=$($script:SheetStatus.Where -replace '\s+',' ') pool=$($pool.Count) sheet=$($script:Tabs['loaner-pool'].Count)"
XCheck '  and the loaner pool has them' ($script:LoanerPool.ContainsKey('ZZ-7701') -and $script:LoanerPool.ContainsKey('ZZ-7702'))
XCheck '  the columns are kept, so it happens once' (@((Read-SheetState).Tabs['loaner-pool'].Header).Count -gt 3)
$r11 = Invoke-SheetSync -Quiet
XCheck '  a second sync adds nothing' ($r11 -and @(@(Get-FileDataLines $script:LoanerPoolPath) | Where-Object { $_ -like '*ZZ-770*' }).Count -eq 2)

# Only what came in is read again.
Update-AfterSheetSync -Tabs @('issues', 'students')
XCheck 'reload: hand-outs and roster read once, alone' ((@($script:SheetReloaded) -join ',') -eq 'Initialize-Students -Only') (@($script:SheetReloaded) -join ',')
Update-AfterSheetSync -Tabs @('repairs', 'maintenance')
XCheck 'reload: records read when shown need nothing read' (@($script:SheetReloaded).Count -eq 0) (@($script:SheetReloaded) -join ',')
Update-AfterSheetSync -Tabs @('loans', 'something-new')
XCheck 'reload: an unknown tab reads everything' ((@($script:SheetReloaded) -join ',') -eq 'Use-OfficeDevices,Initialize-Data,Initialize-Students,Initialize-Missing') (@($script:SheetReloaded) -join ',')

# The timed sync waits for a minute with no mouse or keyboard use, at most 5.
$script:PendingStudent = $null; $script:PendingDevice = $null; $script:LastScanAt = (Get-Date).AddMinutes(-2); $txtScan.Text = ''
$script:SheetStatus.HoldUntil = $null
$script:FakeInputIdle = 5; $script:SheetStatus.LastUtc = [DateTime]::UtcNow.AddMinutes(-1)
XCheck 'idle: mouse used 5 s ago, station not idle' (-not (Test-StationIdle) -and (Test-StationIdle -IgnoreInput))
XCheck 'sheet sync: waits while the mouse or keyboard is in use' (-not (Test-SheetSyncDue))
$script:SheetStatus.LastUtc = [DateTime]::UtcNow.AddMinutes(-6)
XCheck '  but not more than 5 minutes' (Test-SheetSyncDue)
$script:FakeInputIdle = 90; $script:SheetStatus.LastUtc = [DateTime]::UtcNow.AddMinutes(-1)
XCheck '  goes after a quiet minute' ((Test-StationIdle) -and (Test-SheetSyncDue))
$script:LastScanAt = Get-Date; $script:SheetStatus.LastUtc = [DateTime]::UtcNow.AddMinutes(-6)
XCheck '  never straight after a scan' (-not (Test-SheetSyncDue))
$script:LastScanAt = (Get-Date).AddMinutes(-2); $script:FakeInputIdle = $null

$cfg['SharedSheetSync'] = $false; $cfg['SharedSheetId'] = ''; $cfg['StationMode'] = 'Full'; $cfg['OfficePinHash'] = ''
$script:RequireSignIn = $false
Write-Host "SheetSync: $script:XPass passed, $script:XFail failed"
