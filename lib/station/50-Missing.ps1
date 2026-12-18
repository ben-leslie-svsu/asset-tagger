# Missing (misplaced) devices: not lost, not stolen. The device stays with
# its student and stays enabled in Google, so its last user can be emailed
# (49-Email.ps1). Scanned anywhere, it is found. After MissingToLost days IT's
# station asks whether it is lost (33-Stolen.ps1: lost is disabled in Google).
#
#   missing.csv  AssetID,Serial,Event (Missing / Found),StudentID,TimestampUtc,Operator,Notes
#                (a log, shared through the Sheet)
#
# Marked missing: Mark missing... (the main list's right-click menu), or at the
# loaner desk when a loaner is lent with Skip (no device turned in).

$script:MissingPath = Join-Path (Split-Path -Parent $script:AssignPath) 'missing.csv'
$script:MissingByAsset = @{}

function Initialize-Missing {
    $script:MissingByAsset = @{}
    if (-not [IO.File]::Exists($script:MissingPath)) { return }
    foreach ($r in @(Import-CsvFile $script:MissingPath)) {
        $a = "$($r.AssetID)".Trim()
        if (-not $a) { continue }
        if ("$($r.Event)" -eq 'Missing') { $script:MissingByAsset[$a] = @{ AssetId = $a; Serial = "$($r.Serial)"; StudentId = "$($r.StudentID)"; At = "$($r.TimestampUtc)"; By = "$($r.Operator)"; Note = "$($r.Notes)" } }
        elseif ("$($r.Event)" -eq 'Found') { $script:MissingByAsset.Remove($a) | Out-Null }
    }
}

function Get-DeviceMissing([string]$AssetId) {
    if ($script:MissingByAsset.ContainsKey("$AssetId")) { return $script:MissingByAsset["$AssetId"] }
    return $null
}

function Add-MissingRow([string]$AssetId, [string]$Event, [string]$StudentId, [string]$Note) {
    if (-not [IO.File]::Exists($script:MissingPath)) { Set-Content -LiteralPath $script:MissingPath -Value 'AssetID,Serial,Event,StudentID,TimestampUtc,Operator,Notes' -Encoding UTF8 }
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    Add-LogLines $script:MissingPath @(((@($AssetId, [string]$script:AssignedById[$AssetId], $Event, $StudentId, $now, $script:OperatorName, "$Note".Trim()) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
    return $now
}

function Set-DeviceMissing {
    # Marks a device missing. It stays with its student, enabled in Google.
    param([string]$AssetId, [string]$Note = '')
    $a = "$AssetId".Trim()
    if (-not $script:AssignedById.ContainsKey($a)) { throw "$a is not on a tagged device." }
    if (Get-DeviceMissing $a) { throw "$a is already marked missing." }
    $c = Get-DeviceCondition $a
    if ($c -and $c.Status -eq 'Stolen') { throw "$a is already marked lost or stolen." }
    $sid = if ($script:IssuedByAsset.ContainsKey($a)) { [string]$script:IssuedByAsset[$a].StudentId } else { '' }
    $at = Add-MissingRow $a 'Missing' $sid $Note
    $script:MissingByAsset[$a] = @{ AssetId = $a; Serial = [string]$script:AssignedById[$a]; StudentId = $sid; At = $at; By = $script:OperatorName; Note = "$Note".Trim() }
    if (${function:Update-RowContent}) { try { Update-RowContent $a } catch { } }
    return @{ Main = "MISSING $a"; Sub = "$a is marked missing$(if ($Note) { " ($Note)" }). It stays with its student and stays on in Google. Scanned anywhere, it is found."; Kind = 'warn' }
}

function Clear-DeviceMissing {
    param([string]$AssetId, [string]$Note = 'found')
    $a = "$AssetId".Trim()
    $m = Get-DeviceMissing $a
    if (-not $m) { throw "$a is not marked missing." }
    $null = Add-MissingRow $a 'Found' $m.StudentId $Note
    $script:MissingByAsset.Remove($a) | Out-Null
    if (${function:Update-RowContent}) { try { Update-RowContent $a } catch { } }
    return @{ Main = "FOUND $a"; Sub = "$a was missing and is found ($Note)."; Kind = 'ok' }
}

function Test-MissingScan([string]$Value) {
    # Any scan of a missing device: found. Not handled beyond that ($false),
    # so the scan carries on as usual.
    $d = Resolve-Device $Value
    if ($d.State -ne 'tagged' -or -not (Get-DeviceMissing $d.AssetId)) { return $false }
    try { $r = Clear-DeviceMissing -AssetId $d.AssetId -Note 'scanned'; Set-Status $r.Main $r.Sub $r.Kind } catch { }
    return $true
}

function Get-MissingLastUser([string]$AssetId) {
    # The last user Google saw on it (saved copy), or ''.
    $sn = [string]$script:AssignedById[$AssetId]
    if (-not $sn -or -not ${function:Get-GoogleCopyBySerial}) { return '' }
    $g = Get-GoogleCopyBySerial $sn
    $u = if ($g) { "$($g.LastUser)".Trim() } else { '' }
    if ($u -match '^[^@\s]+@[^@\s]+$') { return $u }
    return ''
}

function Invoke-MissingEmails($Set) {
    # Every 2 days from MissingDevice.Days: the last user (never the assigned
    # student, never naming them), with a copy to the office.
    if (-not $Set.MissingDevice.On) { return 0 }
    $sent = 0
    foreach ($m in @($script:MissingByAsset.Values)) {
        $age = Get-EmailAge $m.At
        if ($age -lt $Set.MissingDevice.Days) { continue }
        $round = [int][Math]::Floor(($age - $Set.MissingDevice.Days) / 2)
        $last = Get-MissingLastUser $m.AssetId
        $own = if ($m.StudentId) { Get-StudentEmail $m.StudentId } else { '' }
        if ($last -and $last -ne $own) {
            if (Send-EmailOnce 'MissingDevice' "$($m.AssetId)|user|$round" @($last) "Chromebook $($m.AssetId) is missing" "The school Chromebook $($m.AssetId) is reported missing, and you were the last person to sign in to it. If you have it or know where it is, please bring it to the front office.") { $sent++ }
        }
        $office = "$($Set.OfficeEmail)".Trim()
        if ($office) {
            $who = if ($m.StudentId -and $script:Roster.ContainsKey($m.StudentId)) { "$($script:Roster[$m.StudentId]) ($($m.StudentId))" } elseif ($m.StudentId) { $m.StudentId } else { 'nobody' }
            $lu = if ($last -and $last -ne $own) { "Its last user ($last) was emailed." } elseif ($last) { 'Its last user is its own student, so nobody else was emailed.' } else { 'Google has no last user for it.' }
            if (Send-EmailOnce 'MissingDevice' "$($m.AssetId)|office|$round" @($office) "Missing Chromebook $($m.AssetId)" "Chromebook $($m.AssetId) (assigned to $who) has been missing for $age day$(if ($age -ne 1) { 's' }). $lu") { $sent++ }
        }
    }
    return $sent
}

function Show-MissingLostPrompt {
    # IT's station: a device missing MissingToLost days or more - is it lost?
    if ((Test-OfficeMode) -or $script:PendingStudent -or $script:ManageOn -or -not ${function:Get-EmailSettings}) { return }
    $set = Get-EmailSettings
    if (-not $set.MissingToLost.On) { return }
    $old = @($script:MissingByAsset.Values | Where-Object { (Get-EmailAge $_.At) -ge $set.MissingToLost.Days } | Sort-Object AssetId)
    $key = "$((Get-Date).ToString('yyyy-MM-dd'))|$(@($old | ForEach-Object { $_.AssetId }) -join ',')"
    if (-not $old.Count -or $script:MissingPromptShown -eq $key) { return }
    $script:MissingPromptShown = $key
    $a = $old[0].AssetId
    Set-Status "MISSING $($set.MissingToLost.Days)+ DAYS" "Missing for $($set.MissingToLost.Days) days or more: $(@($old | ForEach-Object { $_.AssetId }) -join ', '). If $a is lost, mark it lost: it is disabled in Google." 'warn'
    Set-BannerActions @(@{ Text = "Mark $a lost..."; Kind = 'marklost'; AssetId = $a })
}

Initialize-Missing
