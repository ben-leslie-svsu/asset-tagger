# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Fix > Print name label...: the student label with any name and ID typed in
# (a preferred name, say). Nothing is checked against the student list and
# nothing is recorded. It uses the student label design and the Brother
# printer, like the label printed at hand-out (Invoke-PrintStudentLabel).

$script:NameLabelPrinted = 0   # labels sent (self-test; DryRun included)
$script:LabelDesignInfo = @{}  # full path -> @{ Stamp; Student; Tape }, read once per change of the file

function Get-LabelDesignInfo([string]$Full) {
    # Whether a Brother design is a student label (it has StudentName, StudentID
    # or StudentIDBarcode) and its tape width in mm (0: couldn't be read).
    $stamp = (Get-Item -LiteralPath $Full).LastWriteTimeUtc.Ticks
    $c = $script:LabelDesignInfo[$Full]
    if ($c -and $c.Stamp -eq $stamp) { return $c }
    $student = $false; $tape = 0
    try {
        $xml = Get-TemplateXml $Full
        if ($xml) {
            $student = $xml -match 'objectName\s*=\s*"(StudentName|StudentID|StudentIDBarcode)"'
            $paper = [regex]::Match($xml, '<style:paper\b[^>]*>').Value
            $w = [regex]::Match($paper, '\bwidth="([\d.]+)pt"'); $h = [regex]::Match($paper, '\bheight="([\d.]+)pt"')
            if ($w.Success -and $h.Success) {
                $inv = [System.Globalization.CultureInfo]::InvariantCulture
                $tape = [int][Math]::Round([Math]::Min([double]::Parse($w.Groups[1].Value, $inv), [double]::Parse($h.Groups[1].Value, $inv)) * 25.4 / 72)
            }
        }
    } catch { }
    $c = @{ Stamp = $stamp; Student = $student; Tape = $tape }
    $script:LabelDesignInfo[$Full] = $c
    return $c
}

function Get-StudentLabelDesigns {
    # The student label sizes to pick from: every design in templates\Brother
    # with a student object, smallest tape first, plus the one in use if it is
    # somewhere else or missing. Each: Path (as saved in StudentLabelTemplate),
    # Name, Tape (mm, 0 if unknown), Text (what the menu and the window show),
    # Current.
    $now = [string]$cfg.StudentLabelTemplate
    $nowFull = Resolve-AppPath $now
    $list = New-Object System.Collections.ArrayList
    $dir = Join-Path $script:AppRoot 'templates\Brother'
    if (Test-Path -LiteralPath $dir) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.lbx' -File)) {
            $i = Get-LabelDesignInfo $f.FullName
            $cur = [bool]($nowFull -and [string]::Equals($f.FullName, [System.IO.Path]::GetFullPath($nowFull), [System.StringComparison]::OrdinalIgnoreCase))
            if (-not $i.Student -and -not $cur) { continue }
            [void]$list.Add(@{ Path = 'templates\Brother\' + $f.Name; Name = $f.BaseName; Tape = $i.Tape; Current = $cur })
        }
    }
    if ($now -and -not @($list | Where-Object { $_.Current }).Count) {
        $there = Test-Path -LiteralPath $nowFull
        $tape = if ($there) { (Get-LabelDesignInfo $nowFull).Tape } else { 0 }
        [void]$list.Add(@{ Path = $now; Name = [System.IO.Path]::GetFileNameWithoutExtension($now); Tape = $tape; Current = $true; Missing = (-not $there) })
    }
    $sorted = @($list | Sort-Object @{ Expression = { if ($_.Tape) { $_.Tape } else { 999 } } }, @{ Expression = { $_.Name } })
    foreach ($d in $sorted) {
        $size = if ($d.Tape) { '{0} mm ({1} in)' -f $d.Tape, ([Math]::Round($d.Tape / 25.4, 1)).ToString([System.Globalization.CultureInfo]::InvariantCulture) } else { 'Size unknown' }
        $d.Text = "$size - $($d.Name)$(if ($d.Missing) { ' (not found)' })"
    }
    return $sorted
}

function Set-StudentLabelDesign([string]$Path) {
    # The student label design for name labels and hand-out labels (saved).
    # The Setup menu and the Print name label window both come here.
    if ([string]$cfg.StudentLabelTemplate -eq $Path) { return }
    $cfg['StudentLabelTemplate'] = $Path
    try { Save-Config } catch { }
}

function Invoke-NameLabelPrint([string]$Name, [string]$Id, [int]$Copies = 1) {
    # Prints one name label (-Copies of it). Returns '' or why nothing printed.
    $Name = "$Name".Trim(); $Id = "$Id".Trim()
    if (-not $Name) { return 'Type the name to print.' }
    if (-not $Id) { return 'Type the ID to print.' }
    $Copies = [Math]::Max(1, [Math]::Min(20, $Copies))
    try { Invoke-PrintStudentLabel -Student @{ Name = $Name; Id = $Id } -AssetId '' -Copies $Copies }
    catch { return "$($_.Exception.Message)" }
    $script:NameLabelPrinted += $Copies
    return ''
}

function Show-NameLabelDialog {
    # The window: Name, ID, Copies, Print. It stays open for the next label;
    # the boxes are cleared after each one. -Test (self-test) gets the built
    # window and its controls, never shown.
    param($Owner = $form, [scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    if (${function:Register-StationForm}) { Register-StationForm $dlg }
    $dlg.Text = 'Print name label'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(440, 270)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $u = @{ Form = $dlg }
    $null = Add-DialogControl $dlg 'Label' '' 'Prints the student label with any name and ID you type (a preferred name, say). Nothing is checked or recorded.' 16 12 408 36
    $null = Add-DialogControl $dlg 'Label' '' 'Name:' 16 58 70 22
    $u.Name = Add-DialogControl $dlg 'TextBox' 'txtLabelName' '' 90 55 334 24
    $u.Name.MaxLength = 60
    $null = Add-DialogControl $dlg 'Label' '' 'ID:' 16 92 70 22
    $u.Id = Add-DialogControl $dlg 'TextBox' 'txtLabelId' '' 90 89 200 24
    $u.Id.MaxLength = 30
    $null = Add-DialogControl $dlg 'Label' '' 'Copies:' 16 126 70 22
    $u.Copies = Add-DialogControl $dlg 'NumericUpDown' 'numLabelCopies' '' 90 123 70 24
    $u.Copies.Minimum = 1; $u.Copies.Maximum = 20; $u.Copies.Value = 1
    # Size: the student label design, the same setting as Setup > Student label
    # size, so it is kept for hand-out labels too.
    $null = Add-DialogControl $dlg 'Label' '' 'Size:' 16 160 70 22
    $u.Size = Add-DialogControl $dlg 'ComboBox' 'cboLabelSize' '' 90 157 334 24
    $u.Size.DropDownStyle = 'DropDownList'
    $u.Designs = @(Get-StudentLabelDesigns)
    foreach ($d in $u.Designs) { [void]$u.Size.Items.Add($d.Text) }
    for ($k = 0; $k -lt $u.Designs.Count; $k++) { if ($u.Designs[$k].Current) { $u.Size.SelectedIndex = $k } }
    $u.Size.Enabled = ($u.Designs.Count -gt 1)
    $u.Note = Add-DialogControl $dlg 'Label' 'lblLabelNote' '' 16 190 408 34
    $u.Print = Add-DialogControl $dlg 'Button' 'btnLabelPrint' 'Print' 236 228 92 32
    $u.Close = Add-DialogControl $dlg 'Button' 'btnLabelClose' 'Close' 332 228 92 32
    $u.Size.Add_SelectedIndexChanged({
        $d = $u.Designs[$u.Size.SelectedIndex]
        if (-not $d -or [string]$cfg.StudentLabelTemplate -eq $d.Path) { return }
        Set-StudentLabelDesign $d.Path
        $u.Note.ForeColor = [System.Drawing.Color]::FromArgb(70, 70, 70)
        $u.Note.Text = "Name and hand-out labels now print on $($d.Text). Load that tape in the Brother."
    })
    $u.Close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $u.Close
    $u.Print.Enabled = $false
    $check = { $u.Print.Enabled = [bool]("$($u.Name.Text)".Trim() -and "$($u.Id.Text)".Trim()) }
    $u.Name.Add_TextChanged($check); $u.Id.Add_TextChanged($check)
    $u.DoPrint = {
        $n = "$($u.Name.Text)".Trim(); $i = "$($u.Id.Text)".Trim(); $c = [int]$u.Copies.Value
        $why = Invoke-NameLabelPrint $n $i $c
        if ($why) {
            $u.Note.ForeColor = [System.Drawing.Color]::FromArgb(178, 42, 42)
            $u.Note.Text = "Not printed: $why"
            return
        }
        $dry = if ($cfg.DryRun) { ' (DryRun is on: nothing actually printed)' } else { '' }
        $u.Note.ForeColor = [System.Drawing.Color]::FromArgb(30, 110, 50)
        $u.Note.Text = "Printed $c label(s) for $n ($i).$dry"
        $u.Name.Text = ''; $u.Id.Text = ''; $u.Copies.Value = 1
        $u.Name.Focus() | Out-Null
    }
    $u.Print.Add_Click({ & $u.DoPrint })
    # Enter in either box prints (a scanned ID ends with Enter).
    $enter = {
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            $_.SuppressKeyPress = $true; $_.Handled = $true
            if ($u.Print.Enabled) { & $u.DoPrint } elseif (-not "$($u.Id.Text)".Trim()) { $u.Id.Focus() | Out-Null }
        }
    }
    $u.Name.Add_KeyDown($enter); $u.Id.Add_KeyDown($enter)
    $dlg.Add_Shown({ $u.Name.Focus() | Out-Null })
    if ($Test) { try { & $Test $u } finally { $dlg.Dispose() }; return }
    try { [void]$dlg.ShowDialog($Owner) } finally { $dlg.Dispose() }
}
