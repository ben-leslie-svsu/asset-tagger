# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Fix > Print name label...: the student label with any name and ID typed in
# (a preferred name, say). Nothing is checked against the student list and
# nothing is recorded. It uses the student label design and the Brother
# printer, like the label printed at hand-out (Invoke-PrintStudentLabel).

$script:NameLabelPrinted = 0   # labels sent (self-test; DryRun included)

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
    $dlg.ClientSize = New-Object System.Drawing.Size(440, 236)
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
    $u.Note = Add-DialogControl $dlg 'Label' 'lblLabelNote' '' 16 156 408 34
    $u.Print = Add-DialogControl $dlg 'Button' 'btnLabelPrint' 'Print' 236 194 92 32
    $u.Close = Add-DialogControl $dlg 'Button' 'btnLabelClose' 'Close' 332 194 92 32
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
