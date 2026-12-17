# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# SolarWinds Service Desk (formerly Samanage): the sign-in, and the calls.
# Not run on its own.
#
#   Setup > SolarWinds sign-in...   the API token (a JSON Web Token made in
#                                   Service Desk: Setup > Users & Groups >
#                                   Users > a user > Actions > Generate JSON
#                                   Web Token) and the region's API address.
#                                   Kept in data\solarwinds-signin.dat,
#                                   encrypted for this Windows user on this
#                                   PC (DPAPI), never in config.json.
#
# Only device fields ever go to SolarWinds (status, site, service date):
# never a student's name, ID or email.

$script:SolarWindsSignInPath = Join-Path (Split-Path -Parent $script:AssignPath) 'solarwinds-signin.dat'
# The API address per region (SolarWinds' token guide).
$script:SolarWindsRegions = [ordered]@{
    'United States'        = 'https://api.samanage.com'
    'Europe'               = 'https://apieu.samanage.com'
    'Asia Pacific (APJ)'   = 'https://apiau.samanage.com'
}

function Save-SolarWindsSignIn {
    param([string]$Api, [string]$Token)
    $o = [ordered]@{
        Api         = $Api
        SavedUtc    = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
        WindowsUser = "$env:USERDOMAIN\$env:USERNAME"
        Token       = (Protect-JamfText $Token)   # DPAPI, this user on this PC (26-Jamf.ps1)
    }
    Write-TextFileAtomic -Path $script:SolarWindsSignInPath -Lines @(($o | ConvertTo-Json))
}

function Read-SolarWindsSignIn {
    # @{ Api; Token; SavedUtc } or $null. A file this Windows user can't
    # decrypt (another user, another PC) counts as no sign-in.
    if (-not $script:SolarWindsSignInPath -or -not (Test-Path -LiteralPath $script:SolarWindsSignInPath)) { return $null }
    try {
        $j = Get-Content -LiteralPath $script:SolarWindsSignInPath -Raw | ConvertFrom-Json
        $t = Unprotect-JamfText ([string]$j.Token)
        if (-not $t -or -not "$($j.Api)") { return $null }
        return @{ Api = [string]$j.Api; Token = $t; SavedUtc = [string]$j.SavedUtc }
    } catch { return $null }
}

function Remove-SolarWindsSignIn {
    if (Test-Path -LiteralPath $script:SolarWindsSignInPath) { Remove-Item -LiteralPath $script:SolarWindsSignInPath -Force }
}

function Test-SolarWindsReady { return [bool](Read-SolarWindsSignIn) }

function Test-SolarWindsCallAllowed([string]$Method, [string]$Path) {
    # The station only reads, updates one asset, or (later) creates one. It
    # never deletes anything in SolarWinds. Throws for anything else, before
    # anything is sent.
    $m = "$Method".Trim().ToUpperInvariant(); $q = "$Path".Trim()
    if ($m -eq 'GET') { return }
    if ($m -eq 'PUT' -and $q -match '^/other_assets/\d+\.json$') { return }
    if ($m -eq 'POST' -and $q -match '^/other_assets\.json$') { return }
    if ($m -eq 'DELETE') { throw "Refused: the station never deletes anything in SolarWinds ($m $q)." }
    throw "Refused: the station doesn't make this call to SolarWinds ($m $q)."
}

function Invoke-SolarWindsRequest {
    <#
        Every call to SolarWinds goes through here (the tests replace it).
        -Path is after the API address, like /other_assets.json?per_page=1.
        Returns the parsed reply; throws a plain-English error otherwise.
        -Token / -Api: try these instead of the saved sign-in (Test and save).
    #>
    param([string]$Method = 'Get', [string]$Path, $Body = $null, [string]$Token = '', [string]$Api = '')
    Test-SolarWindsCallAllowed $Method $Path
    if (-not $Token) {
        $s = Read-SolarWindsSignIn
        if (-not $s) { throw 'Not signed in to SolarWinds (Setup > SolarWinds sign-in...).' }
        $Token = $s.Token; if (-not $Api) { $Api = $s.Api }
    }
    if (${function:Enable-Tls12}) { Enable-Tls12 }
    $h = @{ 'X-Samanage-Authorization' = "Bearer $Token"; Accept = 'application/vnd.samanage.v2.1+json' }
    $uri = "$($Api.TrimEnd('/'))$Path"
    $w = if ($null -ne $Body) { Invoke-WebCall -Method $Method -Uri $uri -Headers $h -Body ([Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 6))) -ContentType 'application/json; charset=utf-8' }
         else { Invoke-WebCall -Method $Method -Uri $uri -Headers $h }
    if ($w.Ok) { if ($w.Result -is [array]) { return ,$w.Result }; return $w.Result }
    $code = [int]$w.Code
    $said = ("$($w.Details)" -replace '<[^>]+>', ' ' -replace '\s+', ' ').Trim()
    if ($said.Length -gt 200) { $said = $said.Substring(0, 200) }
    $msg = switch ($code) {
        401 { 'SolarWinds did not accept the token (reset, deleted, or its user is disabled?), or this is the wrong region.' }
        403 { 'The token''s user may not do that: its role needs to view and edit assets.' }
        404 { 'SolarWinds has no such record.' }
        0   { "Could not reach SolarWinds: $($w.Message)" }
        default { "SolarWinds said ($code)$(if ($said) { ": $said" } else { ": $($w.Message)" })" }
    }
    $err = New-Object System.Exception($msg)
    $err.Data['Status'] = $code
    throw $err
}

function Test-SolarWindsSignIn([string]$Api, [string]$Token) {
    # Reads one "other asset" - a look-up only, nothing is changed.
    # @{ Ok; Text }.
    $t = "$Token".Trim()
    if (-not $t) { return @{ Ok = $false; Text = 'Paste the token first.' } }
    if ($t -match '\s') { return @{ Ok = $false; Text = 'The token has a space or line break in it: copy it again from Service Desk.' } }
    try {
        $r = Invoke-SolarWindsRequest -Method 'Get' -Path '/other_assets.json?per_page=1' -Token $t -Api $Api
        $n = @($r).Count
        return @{ Ok = $true; Text = "Signed in: SolarWinds answered$(if ($n) { ' and the token can read assets' })." }
    } catch { return @{ Ok = $false; Text = "$($_.Exception.Message)" } }
}

# ---------------------------------------------------------------- Setup > SolarWinds sign-in...

function Show-SolarWindsDialog {
    # -Test (self-test) gets the built window, never shown, with its parts.
    param($Owner = $form, [scriptblock]$Test = $null)
    $dlg = New-SmallDialog 'SolarWinds sign-in' 580 420
    $null = Add-DialogControl $dlg 'Label' '' 'SolarWinds Service Desk API token: in Service Desk, Setup > Users & Groups > Users, open a user (not the profile card), then Actions > Generate JSON Web Token. The token can do what that user''s role can, so a user that may only view and edit assets is best. The station sends SolarWinds only device fields (status, site, service date), never student data.' 14 12 552 82
    $null = Add-DialogControl $dlg 'Label' '' 'Region' 14 106 160 20
    $cbo = Add-DialogControl $dlg 'ComboBox' 'cboSolarWindsRegion' '' 180 104 386 24
    $cbo.DropDownStyle = 'DropDownList'
    foreach ($k in $script:SolarWindsRegions.Keys) { [void]$cbo.Items.Add($k) }
    $cbo.SelectedIndex = 0
    $null = Add-DialogControl $dlg 'Label' '' 'API token' 14 140 160 20
    $txt = Add-DialogControl $dlg 'TextBox' 'txtSolarWindsToken' '' 180 138 386 24
    $txt.UseSystemPasswordChar = $true
    $lblState = Add-DialogControl $dlg 'Label' 'lblSolarWindsState' '' 14 174 552 104
    # 45-SolarWindsSync.ps1: tell SolarWinds each device's status after a change here.
    $chkUpd = Add-DialogControl $dlg 'CheckBox' 'chkUpdateSolarWinds' 'Update SolarWinds (status, site, service date) whenever a device is handled' 14 284 552 22
    $chkUpd.Checked = [bool]$cfg.UpdateSolarWinds
    $btnWait = Add-DialogControl $dlg 'Button' 'btnSolarWindsWaiting' 'Send waiting' 14 312 150 28
    $btnSites = Add-DialogControl $dlg 'Button' 'btnSolarWindsSites' 'Sites...' 172 312 110 28
    $btnSave = Add-DialogControl $dlg 'Button' 'btnSolarWindsSave' 'Test and save' 234 374 116 32
    $btnOut = Add-DialogControl $dlg 'Button' 'btnSolarWindsSignOut' 'Sign out' 356 374 100 32
    $btnClose = Add-DialogControl $dlg 'Button' 'btnSolarWindsClose' 'Close' 466 374 100 32
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $btnClose; $dlg.AcceptButton = $btnSave
    $script:SolarWindsUi = @{ Dialog = $dlg; Region = $cbo; Token = $txt; State = $lblState; Save = $btnSave; SignOut = $btnOut; Close = $btnClose; Update = $chkUpd; Waiting = $btnWait; Sites = $btnSites }
    $script:SolarWindsUi.Show = {
        $ui = $script:SolarWindsUi
        $s = Read-SolarWindsSignIn
        if ($s) {
            $name = @($script:SolarWindsRegions.Keys | Where-Object { $script:SolarWindsRegions[$_] -eq $s.Api })
            if ($name.Count) { $ui.Region.SelectedItem = $name[0] }
            $ui.State.Text = "Signed in to SolarWinds ($($s.Api)) since $(Format-LocalTime $s.SavedUtc). The token is saved, encrypted for $env:USERNAME on this PC. Paste a new one to replace it."
            $ui.SignOut.Enabled = $true
        } else {
            $ui.State.Text = 'Not signed in to SolarWinds.'
            $ui.SignOut.Enabled = $false
        }
        $n = if (${function:Get-SolarWindsPending}) { (Get-SolarWindsPending).Count } else { 0 }
        $ui.Waiting.Text = "Send waiting ($n)"; $ui.Waiting.Enabled = ($n -gt 0 -and [bool]$s)
    }
    $script:SolarWindsUi.DoUpdate = {
        $ui = $script:SolarWindsUi
        $cfg['UpdateSolarWinds'] = [bool]$ui.Update.Checked
        try { Save-Config } catch { $ui.State.Text = "NOT SAVED: $($_.Exception.Message)" }
    }
    $script:SolarWindsUi.DoWaiting = {
        $ui = $script:SolarWindsUi
        $lines = @(Invoke-SolarWindsPendingRetry)
        & $ui.Show
        $ui.State.Text = (@($lines) -join "
")
    }
    $script:SolarWindsUi.DoSave = {
        $ui = $script:SolarWindsUi
        $api = $script:SolarWindsRegions["$($ui.Region.SelectedItem)"]
        $tok = "$($ui.Token.Text)".Trim()
        $old = Read-SolarWindsSignIn
        if (-not $tok -and $old) { $tok = $old.Token }
        $ui.State.Text = 'Signing in to SolarWinds...'; try { $ui.State.Refresh() } catch { }
        $r = Test-SolarWindsSignIn $api $tok
        if (-not $r.Ok) { $ui.State.Text = "NOT SAVED: $($r.Text)"; return $false }
        try { Save-SolarWindsSignIn -Api $api -Token $tok } catch { $ui.State.Text = "NOT SAVED: $($_.Exception.Message)"; return $false }
        $ui.Token.Text = ''
        & $ui.Show
        $ui.State.Text = "$($r.Text) Saved. $($ui.State.Text)"
        return $true
    }
    $script:SolarWindsUi.DoSignOut = {
        $ui = $script:SolarWindsUi
        Remove-SolarWindsSignIn; $ui.Token.Text = ''; & $ui.Show
        $ui.State.Text = "Signed out: the saved token is deleted from this PC (it still works in SolarWinds until you reset it there). $($ui.State.Text)"
    }
    $btnSave.Add_Click({ $null = & $script:SolarWindsUi.DoSave })
    $btnOut.Add_Click({ & $script:SolarWindsUi.DoSignOut })
    $chkUpd.Add_CheckedChanged({ & $script:SolarWindsUi.DoUpdate })
    $btnWait.Add_Click({ & $script:SolarWindsUi.DoWaiting })
    $btnSites.Add_Click({ if (${function:Show-SolarWindsSitesDialog}) { Show-SolarWindsSitesDialog -Owner $script:SolarWindsUi.Dialog } })
    & $script:SolarWindsUi.Show
    try {
        if ($Test) { $null = $dlg.Handle; & $Test $script:SolarWindsUi }
        else { [void]$dlg.ShowDialog($Owner) }
    } finally { $dlg.Dispose(); $script:SolarWindsUi = $null }
}

# After Jamf sign-in... in Setup.
$swAt = $mnuSetup.DropDownItems.Count
for ($i = 0; $i -lt $mnuSetup.DropDownItems.Count; $i++) { if ($mnuSetup.DropDownItems[$i].Text -eq 'Jamf sign-in...') { $swAt = $i + 1 } }
$mnuSetup.DropDownItems.Insert($swAt, (New-MenuItem 'SolarWinds sign-in...' { Show-SolarWindsDialog -Owner $form; Reset-Input }))
