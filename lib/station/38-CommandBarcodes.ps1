# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Command barcodes: a printed sheet of barcodes that do what a button does,
# so a line of students can be run with the scanner alone. Scanning
# CMD-HANDOUT switches to Hand out, CMD-UNDO undoes the last hand-out or
# check-in, and so on. Only these exact values are commands; anything else
# is scanned as usual. Collection day's scan box takes CMD-UNDO and
# CMD-DAMAGED too. File > Command barcode sheet prints them. Not run on its own.

$script:CommandPrefix = 'CMD-'
$script:Commands = [ordered]@{
    HANDOUT = @{ Title = 'Hand out';    Text = 'Switch to Hand out (F2).' }
    CHECKIN = @{ Title = 'Check in';    Text = 'Switch to Check in (F3).' }
    UNDO    = @{ Title = 'Undo last';   Text = 'Undo the last hand-out (in Hand out) or check-in (in Check in), as in the Fix menu.' }
    DAMAGED = @{ Title = 'Damaged';     Text = 'Mark the device just checked in as broken (asks what is wrong).' }
    CANCEL  = @{ Title = 'Cancel';      Text = 'Drop the student or device being held, like Esc.' }
    MANAGE  = @{ Title = 'Manage';      Text = 'Open Manage (Ctrl+M).' }
}

function Get-CommandName([string]$Raw) {
    # 'UNDO' for 'CMD-UNDO' (any case, spaces trimmed), else ''.
    $v = "$Raw".Trim().ToUpperInvariant()
    if (-not $v.StartsWith($script:CommandPrefix)) { return '' }
    $n = $v.Substring($script:CommandPrefix.Length)
    if ($script:Commands.Contains($n)) { return $n }
    return ''
}

function Invoke-CommandScan([string]$Raw) {
    # Runs a command barcode scanned on the main screen. $true when it was one.
    $n = Get-CommandName $Raw
    if (-not $n) { return $false }
    switch ($n) {
        'HANDOUT' { Set-ScanMode 'HandOut' }
        'CHECKIN' { Set-ScanMode 'CheckIn' }
        'MANAGE'  { if (${function:Enter-ManageMode}) { Enter-ManageMode } }
        'UNDO' {
            if ($script:ScanMode -eq 'HandOut') { Invoke-UndoLastHandOut }
            elseif ($script:ScanMode -eq 'CheckIn') { Invoke-UndoLastReturn }
            else { Set-Status 'NOT UNDONE' 'Undo works in Hand out and Check in. To void a label, use Fix > Void last.' 'info' }
        }
        'DAMAGED' {
            $a = "$($script:LastHandledId)"
            if (-not $a) { Set-Status 'DAMAGED' 'Scan a device in first, then Damaged.' 'info' }
            elseif ($script:IssuedByAsset.ContainsKey($a)) { Set-Status 'NOT MARKED' "$a is handed out to a student. Check it in first, then scan Damaged." 'warn' }
            else { $null = Request-DeviceCondition -Owner $form -AssetId $a -Status 'Broken' }
        }
        'CANCEL' {
            if ($script:LinkAsset -or $script:OldHold) { Clear-OldListWait; Set-Status 'Ready' 'Nothing was linked or printed. Scan the next device.' 'idle' }
            elseif ($script:PendingDevice) { $pd = $script:PendingDevice; Clear-PendingDevice; Set-Status 'CHECK IN' "$($pd.AssetId) was not checked in. Scan the next device." 'info' }
            elseif ($script:PendingStudent) { $held = $script:PendingStudent; Clear-PendingStudent; Set-Status 'HAND OUT' "No longer holding $(Format-Student $held). Scan the next student's card." 'info' }
            else { Set-Status 'Ready' 'Nothing to cancel.' 'idle' }
        }
    }
    return $true
}

function Export-CommandSheet {
    # The printable sheet: one big barcode per command, with what it does.
    # Returns the path (data\reports\).
    if (-not ${function:Get-Code128Modules}) { throw 'The barcode engine (lib\Avery-Engine.ps1) is missing.' }
    $h = { param($s) [System.Net.WebUtility]::HtmlEncode("$s") }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>ATS command barcodes</title><style>')
    [void]$sb.AppendLine('body { font-family: "Segoe UI", Arial, sans-serif; margin: 0.5in; color: #111; } h1 { font-size: 20px; margin: 0 0 4px; } p.sub { margin: 0 0 18px; color: #444; font-size: 13px; }')
    [void]$sb.AppendLine('.grid { display: grid; grid-template-columns: 1fr 1fr; gap: 18px 28px; } .cmd { border: 1px solid #bbb; border-radius: 6px; padding: 12px 14px; break-inside: avoid; }')
    [void]$sb.AppendLine('.cmd h2 { font-size: 22px; margin: 0 0 6px; } .cmd p { margin: 6px 0 0; font-size: 12px; color: #333; } .bc { display: block; } .code { font-family: Consolas, monospace; font-size: 11px; color: #555; }')
    [void]$sb.AppendLine('@media print { body { margin: 0.4in; } }</style></head><body>')
    [void]$sb.AppendLine("<h1>ATS command barcodes</h1><p class=`"sub`">Scan one with the station's scanner to do what its button does. Printed $(& $h ((Get-Date).ToString('yyyy-MM-dd'))).</p><div class=`"grid`">")
    foreach ($k in $script:Commands.Keys) {
        $c = $script:Commands[$k]; $data = "$script:CommandPrefix$k"
        [void]$sb.AppendLine("<div class=`"cmd`"><h2>$(& $h $c.Title)</h2>$(Get-BarcodeSvg -Data $data -ModuleInches 0.018 -HeightInches 0.6)<div class=`"code`">$(& $h $data)</div><p>$(& $h $c.Text)</p></div>")
    }
    [void]$sb.AppendLine('</div></body></html>')
    $path = Join-Path (Get-ReportsFolder) ("command-barcodes-{0}.html" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    [IO.File]::WriteAllText($path, $sb.ToString(), (New-Object Text.UTF8Encoding($true)))
    return $path
}

function Invoke-CommandSheetMenu {
    try {
        $p = Export-CommandSheet
        Set-Status 'COMMAND BARCODES' "The sheet is open in your browser: print it and keep it by the scanner. ($([IO.Path]::GetFileName($p)))" 'ok'
        if (-not $script:UiTest) { Start-Process $p }
    } catch { Set-Status 'NOT MADE' "$($_.Exception.Message)" 'error' }
}

if ($mnuFile) {
    $at = $mnuFile.DropDownItems.Count
    for ($i = 0; $i -lt $mnuFile.DropDownItems.Count; $i++) { if ("$($mnuFile.DropDownItems[$i].Text)" -eq 'Student barcode sheets...') { $at = $i + 1 } }
    $mnuFile.DropDownItems.Insert($at, (New-MenuItem 'Command barcode sheet' { Invoke-CommandSheetMenu; Reset-Input }))
}
