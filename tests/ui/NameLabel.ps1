# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Fix > Print name label (12c-NameLabel.ps1): any name and ID, nothing checked
# or recorded. The printer is faked; made-up names only.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== NameLabel ==="

$item = @($mnuFix.DropDownItems | Where-Object { $_.Text -eq 'Print name label...' })[0]
XCheck 'Fix menu has Print name label..., right after Reprint a label...' ($item -and $mnuFix.DropDownItems.IndexOf($item) -eq 1)

$script:NLCalls = New-Object System.Collections.ArrayList
$script:NLThrow = ''
function Invoke-PrintStudentLabel { param($Student, [string]$AssetId, [int]$Copies = 1); if ($script:NLThrow) { throw $script:NLThrow }; [void]$script:NLCalls.Add(@{ Name = $Student.Name; Id = $Student.Id; AssetId = $AssetId; Copies = $Copies }) }
$issues0 = if (Test-Path -LiteralPath $script:IssuePath) { (Get-Item -LiteralPath $script:IssuePath).Length } else { 0 }

XCheck 'no name: refused' ((Invoke-NameLabelPrint '  ' 'X-1') -like '*name*' -and $script:NLCalls.Count -eq 0)
XCheck 'no ID: refused' ((Invoke-NameLabelPrint 'Sam Example' '') -like '*ID*' -and $script:NLCalls.Count -eq 0)
$w = Invoke-NameLabelPrint ' Sammy Example ' ' NOT-IN-ROSTER-9 ' 3
$c = $script:NLCalls[0]
XCheck 'any name and ID print, trimmed, no device, copies kept' (-not $w -and $c.Name -eq 'Sammy Example' -and $c.Id -eq 'NOT-IN-ROSTER-9' -and $c.AssetId -eq '' -and $c.Copies -eq 3) "$w"
XCheck '  copies capped at 20' (-not (Invoke-NameLabelPrint 'A' 'B' 99) -and $script:NLCalls[1].Copies -eq 20)

$script:NLu = $null
Show-NameLabelDialog -Test {
    param($u)
    $script:NLu = @{ PrintOff = (-not $u.Print.Enabled) }
    $u.Name.Text = 'Alex Example'; $script:NLu.NameOnly = (-not $u.Print.Enabled)
    $u.Id.Text = 'T-100'; $u.Copies.Value = 2; $script:NLu.Ready = $u.Print.Enabled
    & $u.DoPrint
    $script:NLu.Cleared = ($u.Name.Text -eq '' -and $u.Id.Text -eq '' -and $u.Copies.Value -eq 1)
    $script:NLu.Note = $u.Note.Text
    $script:NLThrow = 'Student labels print on the Brother printer only.'
    $u.Name.Text = 'Jo Example'; $u.Id.Text = 'T-101'
    & $u.DoPrint
    $script:NLu.Kept = ($u.Name.Text -eq 'Jo Example' -and $u.Id.Text -eq 'T-101')
    $script:NLu.Err = $u.Note.Text
    $script:NLThrow = ''
}
$last = $script:NLCalls[$script:NLCalls.Count - 1]
XCheck 'window: Print is off until a name and an ID are typed' ($script:NLu.PrintOff -and $script:NLu.NameOnly -and $script:NLu.Ready)
XCheck '  Print sends the label and clears the boxes' ($last.Name -eq 'Alex Example' -and $last.Id -eq 'T-100' -and $last.Copies -eq 2 -and $script:NLu.Cleared -and $script:NLu.Note -like 'Printed 2 label(s)*') $script:NLu.Note
XCheck '  a printer problem is shown and the boxes are kept' ($script:NLu.Kept -and $script:NLu.Err -like 'Not printed: *Brother*') $script:NLu.Err
$issues1 = if (Test-Path -LiteralPath $script:IssuePath) { (Get-Item -LiteralPath $script:IssuePath).Length } else { 0 }
XCheck 'nothing recorded' ($issues1 -eq $issues0)

# Student label size (Setup > Student label size, Size in the window): made-up
# designs, written only into the temporary copy Run-Tests makes.
if ($env:ASSET_TAGGER_TEST_APP) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $bro = Join-Path $script:AppRoot 'templates\Brother'
    function New-FakeLbx([string]$Name, [string]$W, [string]$H, [string[]]$Objects) {
        $p = Join-Path $bro $Name
        $fs = [System.IO.File]::Create($p)
        try {
            $z = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
            try {
                $e = $z.CreateEntry('label.xml')
                $sw = New-Object System.IO.StreamWriter($e.Open())
                $objs = ($Objects | ForEach-Object { "<pt:objectStyle objectName=`"$_`"/>" }) -join ''
                try { $sw.Write("<?xml version=`"1.0`"?><pt:document><style:sheet><style:paper media=`"0`" width=`"$W`" height=`"$H`" marginLeft=`"2pt`"/></style:sheet>$objs</pt:document>") } finally { $sw.Dispose() }
            } finally { $z.Dispose() }
        } finally { $fs.Dispose() }
    }
    $was = [string]$cfg.StudentLabelTemplate
    New-FakeLbx 'zz-uitest-name-18.lbx' '51.2pt' '162pt' @('StudentName', 'StudentID', 'StudentIDBarcode')
    New-FakeLbx 'zz-uitest-asset.lbx' '68pt' '216pt' @('AssetID', 'Serial')
    try {
        $cfg['StudentLabelTemplate'] = 'templates\Brother\zz-uitest-name-18.lbx'
        $ds = @(Get-StudentLabelDesigns)
        $first = $ds[0]
        XCheck 'sizes: student designs only, smallest tape first' ($first.Name -eq 'zz-uitest-name-18' -and $first.Tape -eq 18 -and $first.Text -eq '18 mm (0.7 in) - zz-uitest-name-18' -and -not @($ds | Where-Object { $_.Name -eq 'zz-uitest-asset' }).Count) (($ds | ForEach-Object { $_.Text }) -join ' | ')
        XCheck '  the one in use is marked' ($first.Current -and @($ds | Where-Object { $_.Current }).Count -eq 1)
        Set-StudentLabelDesign 'templates\Brother\student-label.lbx'
        $saved = (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json).StudentLabelTemplate
        XCheck '  picking one saves it' ($cfg.StudentLabelTemplate -eq 'templates\Brother\student-label.lbx' -and $saved -eq 'templates\Brother\student-label.lbx') "$saved"

        Update-StudentLabelSizeMenu
        XCheck 'Setup has Student label size, after the student label item' ($mnuSetup.DropDownItems.IndexOf($miStudentLabelSize) -eq $mnuSetup.DropDownItems.IndexOf($miStudentLabels) + 1)
        $items = @($miStudentLabelSize.DropDownItems)
        $on = @($items | Where-Object { $_.Checked })
        XCheck '  it lists the sizes and ticks the one in use' ($items.Count -eq $ds.Count -and $on.Count -eq 1 -and $on[0].Text -like '*- student-label') (($items | ForEach-Object { "$($_.Text)$(if ($_.Checked) { '*' })" }) -join ' | ')
        $items[0].PerformClick()
        XCheck '  clicking a size switches to it' ($cfg.StudentLabelTemplate -eq 'templates\Brother\zz-uitest-name-18.lbx' -and $lblStatus.Text -like '*STUDENT LABEL SIZE*') "$($cfg.StudentLabelTemplate) / $($lblStatus.Text)"

        $script:NLs = $null
        Show-NameLabelDialog -Test {
            param($u)
            $script:NLs = @{ Count = $u.Size.Items.Count; Picked = $u.Size.SelectedItem; On = $u.Size.Enabled }
            $k = [array]::IndexOf(@($u.Designs | ForEach-Object { $_.Name }), 'student-label')
            $u.Size.SelectedIndex = $k
            $script:NLs.Note = $u.Note.Text
        }
        XCheck 'window: Size lists the sizes, the one in use picked' ($script:NLs.Count -eq $ds.Count -and $script:NLs.Picked -eq '18 mm (0.7 in) - zz-uitest-name-18' -and $script:NLs.On) "$($script:NLs.Picked)"
        XCheck '  changing Size switches the design for hand-outs too' ($cfg.StudentLabelTemplate -eq 'templates\Brother\student-label.lbx' -and $script:NLs.Note -like 'Name and hand-out labels now print on *student-label*') $script:NLs.Note

        $cfg['StudentLabelTemplate'] = 'templates\Brother\zz-uitest-gone.lbx'
        $gone = @(Get-StudentLabelDesigns | Where-Object { $_.Current })
        XCheck 'a design in use that is missing is still listed, marked not found' ($gone.Count -eq 1 -and $gone[0].Text -eq 'Size unknown - zz-uitest-gone (not found)') "$($gone[0].Text)"
    } finally {
        $cfg['StudentLabelTemplate'] = $was
        foreach ($n in 'zz-uitest-name-18.lbx', 'zz-uitest-asset.lbx') { Remove-Item -LiteralPath (Join-Path $bro $n) -Force -ErrorAction SilentlyContinue }
    }
}

Write-Host "NameLabel: $script:XPass passed, $script:XFail failed"
