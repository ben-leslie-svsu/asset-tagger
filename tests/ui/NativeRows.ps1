# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# The compiled row filler (AssetTagger.Native.Rows, 02b-Native.ps1): every
# mode's list built with it and without it must match cell for cell, colour
# for colour, font for font. A few unusual rows are made in memory only.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Compiled list rows ==="

function XRowSnap {
    @(foreach ($it in $lvPool.Items) {
        $t = @(for ($i = 0; $i -lt $it.SubItems.Count; $i++) { $it.SubItems[$i].Text }) -join '|'
        "$t|$($it.BackColor.ToArgb())|$($it.ForeColor.ToArgb())|$($it.Font.Bold)|$($it.Font.Size)"
    }) -join "`n"
}
function XRowMap {
    $m = @{}
    foreach ($it in $lvPool.Items) { $m[$it.SubItems[1].Text] = $it }
    return $m
}

XCheck 'the row filler is compiled' ([bool]('AssetTagger.Native.Rows' -as [type]))
$keepMode = $script:ScanMode
$tagged = @($script:AssignedById.Keys | Where-Object { -not $script:IssuedByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) -and -not $script:ConditionByAsset.ContainsKey($_) } | Sort-Object | Select-Object -First 4)
$keepFlag = $script:FlaggedAssets.Clone(); $keepRet = $script:ReturnedAssets.Clone()
$keepGp = ${function:Get-GooglePending}; $keepGs = ${function:Get-GoogleSentIndex}
$script:XPend = @{}; $script:XSent = @{}
function script:Get-GooglePending { $script:XPend }
function script:Get-GoogleSentIndex { $script:XSent }
try {
    if ($tagged.Count -ge 4) {
        $script:FlaggedAssets[$tagged[0]] = 'EXCEPTION: returned by someone else (test)'
        $script:ReturnedAssets[$tagged[1]] = $true
        $script:XPend[$tagged[2]] = @{ AssetId = $tagged[2]; At = '2026-12-01T10:00:00Z' }
        $script:XSent[$tagged[3]] = @{ At = '2025-06-01T10:00:00Z'; Kind = 'Sent' }
    }
    foreach ($m in 'Tag', 'HandOut', 'CheckIn') {
        Set-ScanMode $m -Quiet
        $script:NoNativeRows = $false; Build-PoolView
        $nat = XRowSnap; $cnt = $script:NativeRowCount
        $script:NoNativeRows = $true; Build-PoolView
        $ps = XRowSnap
        $script:NoNativeRows = $false; Build-PoolView
        $a1 = @($nat -split "`n"); $a2 = @($ps -split "`n")
        $diff = @(for ($i = 0; $i -lt [Math]::Max($a1.Count, $a2.Count); $i++) { if ($a1[$i] -ne $a2[$i]) { "compiled: $($a1[$i]) | PowerShell: $($a2[$i])" } }) | Select-Object -First 2
        XCheck "list rows, $($m): the compiled filler fills them as PowerShell does" ($nat -eq $ps -and $lvPool.Items.Count -gt 0) "rows $($lvPool.Items.Count) $($diff -join ' // ')"
        XCheck "  it fills the ordinary ones" ($cnt -gt 0) "$cnt of $($lvPool.Items.Count)"
        if ($tagged.Count -ge 4) {
            $rows = XRowMap
            $f = $rows[$tagged[0]]
            if ($null -ne $f) { XCheck "  a flagged row: bold, the note shown" ($f.Font.Bold -and $f.SubItems[5].Text -like 'EXCEPTION:*') "$($f.SubItems[5].Text)" }
            if ($m -ne 'Tag') {
                $w = $rows[$tagged[2]]; $x = $rows[$tagged[3]]
                if ($null -ne $w) { XCheck "  waiting for Google: says since when" ($w.SubItems[4].Text -like 'Waiting since *') "$($w.SubItems[4].Text)" }
                if ($null -ne $x) { XCheck "  sent to Google: says when" ($x.SubItems[4].Text -like 'Sent 2025-06-01 *') "$($x.SubItems[4].Text)" }
            } else {
                $sp = $rows[$tagged[1]]
                if ($null -ne $sp) { XCheck "  a spare says Spare" ($sp.SubItems[3].Text -eq 'Spare') "$($sp.SubItems[3].Text)" }
            }
        }
    }
}
finally {
    $script:NoNativeRows = $false
    $script:FlaggedAssets = $keepFlag; $script:ReturnedAssets = $keepRet
    Set-Item function:script:Get-GooglePending $keepGp; Set-Item function:script:Get-GoogleSentIndex $keepGs
    Set-ScanMode $keepMode -Quiet; Build-PoolView
}

# The counters line: the compiled tally and PowerShell's say the same,
# with spares, devices out of service, not collected, and a condition left
# behind by another device on the same asset ID (made in memory only).
$keepCond = $script:ConditionByAsset.Clone(); $keepRet = $script:ReturnedAssets.Clone(); $keepIss = $script:IssuedByAsset.Clone()
try {
    $plain = @($script:AssignedById.Keys | Where-Object { -not $script:IssuedByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) -and -not $script:ConditionByAsset.ContainsKey($_) } | Sort-Object | Select-Object -First 6)
    if ($plain.Count -ge 6) {
        $script:ReturnedAssets[$plain[0]] = $true; $script:ReturnedAssets[$plain[1]] = $true
        $script:ConditionByAsset[$plain[2]] = [pscustomobject]@{ Status = 'Broken'; Serial = [string]$script:AssignedById[$plain[2]]; Note = 'test' }
        $script:ConditionByAsset[$plain[3]] = [pscustomobject]@{ Status = 'NotCollected'; Serial = ''; Note = '' }
        $script:ConditionByAsset[$plain[4]] = [pscustomobject]@{ Status = 'Decommissioned'; Serial = 'NOT-THIS-ONE'; Note = '' }
        $script:ReturnedAssets[$plain[4]] = $true
        $script:ReturnedAssets[$plain[5]] = $true; $script:IssuedByAsset[$plain[5]] = [pscustomobject]@{ StudentId = 'STU900001'; Name = 'Uitest Student' }
    }
    $script:NoNativeRows = $true; Update-Counters; $ps = $lblCount.Text
    $script:NoNativeRows = $false; Update-Counters; $nat = $lblCount.Text
    XCheck 'counters line: compiled tally as PowerShell' ($nat -eq $ps -and $nat -like 'Pool: *') "compiled '$nat' / PowerShell '$ps'"
    XCheck '  the test devices are in it' ($plain.Count -lt 6 -or ($nat -like '*Spares:*' -and $nat -like '*Not collected:*' -and $nat -like '*Out of service:*')) $nat
    $c = [AssetTagger.Native.Rows]::Counts(@{}, $null, $null, $null, $null, @())
    XCheck '  empty tables: all zero' ((@($c) -join ',') -eq '0,0,0,0') (@($c) -join ',')
}
finally {
    $script:NoNativeRows = $false
    $script:ConditionByAsset = $keepCond; $script:ReturnedAssets = $keepRet; $script:IssuedByAsset = $keepIss
    Update-Counters
}

# Which rows the picked OUs list: the compiled check and
# Test-StationRowListed agree for every row, with made-up schools, staged
# devices (current and not), places with an OU or only a school, and a
# device out to a student (made in memory only).
$keepSch = $script:Schools; $keepStg = $script:StagedByAsset.Clone(); $keepPl = $script:PlaceByAsset.Clone(); $keepIss = $script:IssuedByAsset.Clone(); $keepMode = $script:ScanMode
$keepDo = ${function:Get-DistributionOus}
try {
    $sch = [ordered]@{}
    foreach ($k in @($keepSch.Keys)) { $sch[$k] = $keepSch[$k] }
    $sch['Test School X'] = [pscustomobject]@{ Name = 'Test School X'; Top = '/Test/X' }
    $sch['Test School Y'] = [pscustomobject]@{ Name = 'Test School Y'; Top = '/Test/Y/' }
    $script:Schools = $sch
    $ids = @(@($script:Pool) + @($script:AssignedById.Keys) + @(Get-OldListAssetIds) | Sort-Object -Unique)
    $tg = @($script:AssignedById.Keys | Sort-Object | Select-Object -First 8)
    if ($tg.Count -ge 8) {
        $script:StagedByAsset[$tg[0]] = [pscustomobject]@{ School = 'Test School X'; At = '2026-12-01T00:00:00Z' }
        $script:StagedByAsset[$tg[1]] = [pscustomobject]@{ School = 'test school y'; At = '2026-01-01T00:00:00Z' }
        $script:PlaceByAsset[$tg[1]] = [pscustomobject]@{ School = 'Test School X'; OU = ''; At = '2026-06-01T00:00:00Z' }
        $script:PlaceByAsset[$tg[2]] = [pscustomobject]@{ School = ''; OU = '/Test/Y/Grade 2'; At = '2026-06-01T00:00:00Z' }
        $script:PlaceByAsset[$tg[3]] = [pscustomobject]@{ School = 'Nowhere'; OU = ''; At = '2026-06-01T00:00:00Z' }
        $script:StagedByAsset[$tg[4]] = [pscustomobject]@{ School = 'Test School Y'; At = '2026-12-01T00:00:00Z' }
        $script:IssuedByAsset[$tg[4]] = [pscustomobject]@{ StudentId = 'STU900001'; Name = 'Uitest Student' }
        $script:StagedByAsset[$tg[5]] = [pscustomobject]@{ School = 'Unknown School'; At = '2026-12-01T00:00:00Z' }
        $script:PlaceByAsset[$tg[6]] = [pscustomobject]@{ School = 'TEST SCHOOL Y'; OU = '  '; At = '2026-06-01T00:00:00Z' }
        $script:StagedByAsset['NO-SUCH-ID'] = [pscustomobject]@{ School = 'Test School X'; At = '2026-12-01T00:00:00Z' }
        $ids += 'NO-SUCH-ID'
    }
    $ix = Get-WorkspaceIndex
    $gous = @(if ($ix) { @($ix.Devices | ForEach-Object { "$($_.OU)" } | Where-Object { $_ } | Sort-Object -Unique | Select-Object -First 3) })
    # A made-up Google list too: some devices in /G/One, one in a school's OU,
    # one with no OU, and one also staged (staging wins while current).
    $fix = @{ BySerial = @{} }
    $gi = 0
    foreach ($id in @($script:AssignedById.Keys | Sort-Object | Select-Object -Skip 2 -First 40)) {
        $ou = switch ($gi % 4) { 0 { '/G/One' } 1 { '/Test/X/Grade 3' } 2 { '' } 3 { '/G/Two/' } }
        $fix.BySerial[(ConvertTo-SerialKey ([string]$script:AssignedById[$id]))] = [pscustomobject]@{ OU = $ou; Serial = [string]$script:AssignedById[$id] }
        $gi++
    }
    $cases = @(foreach ($o in @(@('/Test/X'), @('/test/y'), @('/Test'), @('/Test/X/', '/Elsewhere'), @('/'))) { ,@{ Ous = $o; Ix = $ix } })
    $cases += @{ Ous = @('/G/One'); Ix = $fix }; $cases += @{ Ous = @('/g'); Ix = $fix }; $cases += @{ Ous = @('/Test/X'); Ix = $fix }
    if ($gous.Count) { $cases += @{ Ous = $gous; Ix = $ix } }
    foreach ($case in $cases) {
        $ous = $case.Ous
        $f = @{ Ous = @($ous); Ix = $case.Ix }
        $script:NoNativeRows = $false; $lc = New-ListedContext $f
        $bad = @(foreach ($id in $ids) { $a = [bool](Test-StationRowListed "$id" $f); $b = [AssetTagger.Native.Listing]::Listed("$id", $lc); if ($a -ne $b) { "$id ps=$a c=$b" } })
        $n = @(foreach ($id in $ids) { if (Test-StationRowListed "$id" $f) { 1 } }).Count
        XCheck "OU list, $(@($ous).Count) OU(s): compiled check as PowerShell for $($ids.Count) rows ($n listed)" ($bad.Count -eq 0 -and $lc) (($bad | Select-Object -First 3) -join '; ')
        $many = @([AssetTagger.Native.Listing]::Filter([object[]]$ids, $lc))
        $one = @($ids | Where-Object { Test-StationRowListed "$_" $f })
        XCheck "  the whole list at once, in order" (($many -join ',') -eq ($one -join ',')) "$($many.Count) vs $($one.Count)"
    }
    # Get-ListIds itself, Hand out with an OU picked, both ways.
    function script:Get-DistributionOus { @('/Test/X') }
    Set-ScanMode HandOut -Quiet
    $script:NoNativeRows = $true; $p1 = @(Get-ListIds) -join ','
    $script:NoNativeRows = $false; $p2 = @(Get-ListIds) -join ','
    XCheck 'Get-ListIds with an OU picked: the same rows both ways' ($p1 -eq $p2) "$($p1.Length) / $($p2.Length)"
    XCheck '  OuUnder as Test-OuUnder' ((@(foreach ($p in @(@('/A/B', '/A'), @('/A', '/A/'), @('/AB', '/A'), @('/a/b', '/A'), @('', '/A'), @('/A', ''))) { [bool](Test-OuUnder $p[0] $p[1]) -eq [AssetTagger.Native.Listing]::OuUnder($p[0], $p[1]) }) -notcontains $false))
}
finally {
    $script:NoNativeRows = $false
    Set-Item function:script:Get-DistributionOus $keepDo
    $script:Schools = $keepSch; $script:StagedByAsset = $keepStg; $script:PlaceByAsset = $keepPl; $script:IssuedByAsset = $keepIss
    Set-ScanMode $keepMode -Quiet; Build-PoolView
}

# Format-ShortTime and the compiled one agree.
foreach ($t in @('2026-12-11T14:42:05Z', '2025-01-02T03:04:05Z', '', 'nonsense', '12/11/2026 14:42:05')) {
    XCheck "short time '$t': the same" ((Format-ShortTime $t) -eq [AssetTagger.Native.Rows]::ShortTime($t)) "$(Format-ShortTime $t) vs $([AssetTagger.Native.Rows]::ShortTime($t))"
}

Write-Host "$script:XPass passed, $script:XFail failed"
