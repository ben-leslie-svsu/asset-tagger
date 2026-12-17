# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Staff: teachers, paras and other staff who are handed devices (Chromebooks
# now, Windows laptops later). Not run on its own.
#
# data\staff.csv (Email,Name,School,Role) holds the list, apart from
# students.csv so a roster import or Sync students from Google never touches
# it. A staff member is known by their school email, which is the ID the
# station records for them: in issues.csv (StudentID column), in
# $script:IssuedByAsset, and as the user Google is told for their Chromebook.
# Their device goes to their own Google account's OU (their staff OU). They
# can hold any number of devices. Nothing about staff goes to SolarWinds.
#
# The student code finds staff through Find-Student / Get-StudentInfo /
# Resolve-StudentText, which look here too (Test-StaffId tells them apart).

$script:StaffPath = Join-Path (Split-Path -Parent $script:AssignPath) 'staff.csv'
$script:StaffHeader = 'Email,Name,School,Role'
$script:Staff = @{}

function ConvertTo-StaffEmail([string]$Value) {
    # 'Jane.Doe@District.org', 'mailto:...', '<...>' -> 'jane.doe@district.org';
    # '' when it isn't an email address.
    $v = "$Value".Trim()
    $m = [regex]::Match($v, '^(?:mailto:)?<?\s*([^@\s<>,;]+@[^@\s<>,;]+\.[^@\s<>,;]+?)\s*>?$', 'IgnoreCase')
    if (-not $m.Success) { return '' }
    return $m.Groups[1].Value.TrimEnd('.').ToLowerInvariant()
}

function Initialize-Staff {
    $script:Staff = @{}
    if (-not $script:StaffPath -or -not (Test-Path -LiteralPath $script:StaffPath)) { return }
    foreach ($r in @(Import-CsvFile $script:StaffPath)) {
        $e = ConvertTo-StaffEmail "$($r.Email)"
        if (-not $e -or $script:Staff.ContainsKey($e)) { continue }
        $script:Staff[$e] = @{ Email = $e; Name = "$($r.Name)".Trim(); School = "$($r.School)".Trim(); Role = "$($r.Role)".Trim() }
    }
}

function Test-StaffId([string]$Id) {
    return [bool]($script:Staff -and "$Id".Trim() -and $script:Staff.ContainsKey("$Id".Trim()))
}

function Find-StaffMember([string]$Value) {
    # @{ Id; Name } (Id = their email) for a staff member, or $null.
    $e = ConvertTo-StaffEmail $Value
    if (-not $e -or -not $script:Staff.ContainsKey($e)) { return $null }
    $s = $script:Staff[$e]
    return @{ Id = $e; Name = $(if ($s.Name) { $s.Name } else { $e }) }
}

function Get-StaffInfo([string]$Id) {
    # The shape Get-StudentInfo returns, for a staff member: Grade 'Staff',
    # Homeroom their role, Email their email; Staff and School besides.
    if (-not (Test-StaffId $Id)) { return $null }
    $s = $script:Staff["$Id".Trim()]
    return @{ Grade = 'Staff'; Homeroom = $s.Role; Email = $s.Email; Ou = ''; GradeFrom = ''; Staff = $true; School = $s.School; Role = $s.Role }
}

function Format-StaffInfo([string]$Id) {
    # 'staff, Para, Fisher Elementary'.
    $i = Get-StaffInfo $Id
    if (-not $i) { return '' }
    return (@('staff', $i.Role, $i.School) | Where-Object { "$_".Trim() }) -join ', '
}

function Get-StaffNames {
    # email -> name, for the name search and the suggestions.
    $o = @{}
    foreach ($k in @($script:Staff.Keys)) { $o[$k] = [string]$script:Staff[$k].Name }
    return $o
}

function Find-StaffColumns([string[]]$Columns) {
    # Best guesses: @{ Email; Name; First; Last; School; Role } (column names or '').
    $g = @{ Email = ''; Name = ''; First = ''; Last = ''; School = ''; Role = '' }
    foreach ($c in @($Columns)) {
        $k = ("$c" -replace '[^A-Za-z]', '').ToLowerInvariant()
        if (-not $g.Email -and $k -match '^(email|emailaddress|mail|primaryemail|workemail|schoolemail|staffemail|username)$') { $g.Email = $c; continue }
        if (-not $g.Name -and $k -match '^(name|fullname|staffname|displayname|employeename|teachername)$') { $g.Name = $c; continue }
        if (-not $g.First -and $k -match '^(first|firstname|givenname|fname)$') { $g.First = $c; continue }
        if (-not $g.Last -and $k -match '^(last|lastname|surname|familyname|lname)$') { $g.Last = $c; continue }
        if (-not $g.School -and $k -match '^(school|building|site|location|schoolname|campus)$') { $g.School = $c; continue }
        if (-not $g.Role -and $k -match '^(role|title|jobtitle|position|staffrole|type|stafftype)$') { $g.Role = $c; continue }
    }
    return $g
}

function Test-StudentEmail([string]$Email) {
    # A student's account (ID@StudentEmailDomain, or on the roster): never staff.
    $e = ConvertTo-StaffEmail $Email
    if (-not $e) { return $false }
    $id = ($e -split '@')[0]; $dom = ($e -split '@')[1]
    if ($script:Roster -and $script:Roster.ContainsKey($id)) {
        $cd = ''; if ($cfg -and $cfg.Contains('StudentEmailDomain')) { $cd = "$($cfg.StudentEmailDomain)".Trim().TrimStart('@').ToLowerInvariant() }
        if (-not $cd -or $dom -eq $cd) { return $true }
    }
    foreach ($i in @($script:RosterInfo.Values)) { if ("$($i.Email)".Trim().ToLowerInvariant() -eq $e) { return $true } }
    return $false
}

function Get-StaffImportPlan {
    <#
        What importing these rows would do to the staff list: @{ List (email ->
        @{ Email; Name; School; Role }); Added; Updated; Same; Removed; Kept
        (removed but holding a device, so kept); Invalid; Students; Duplicates }.
        Staff already on the list and not in the file stay, unless -Replace;
        anyone holding a device always stays.
    #>
    param($Rows, [string]$EmailColumn, [string]$NameColumn = '', [string]$FirstColumn = '', [string]$LastColumn = '',
          [string]$SchoolColumn = '', [string]$RoleColumn = '', [switch]$Replace)
    $list = @{}
    if (-not $Replace) { foreach ($k in @($script:Staff.Keys)) { $s = $script:Staff[$k]; $list[$k] = @{ Email = $s.Email; Name = $s.Name; School = $s.School; Role = $s.Role } } }
    $seen = @{}; $added = 0; $updated = 0; $same = 0; $dupes = 0
    $invalid = New-Object System.Collections.ArrayList; $students = New-Object System.Collections.ArrayList
    foreach ($r in @($Rows)) {
        $raw = Get-RowText $EmailColumn $r
        if (-not "$raw".Trim()) { continue }
        $e = ConvertTo-StaffEmail $raw
        if (-not $e) { [void]$invalid.Add("$raw".Trim()); continue }
        if (Test-StudentEmail $e) { [void]$students.Add($e); continue }
        if ($seen.ContainsKey($e)) { $dupes++; continue }
        $seen[$e] = $true
        $name = if ($NameColumn) { Get-RowText $NameColumn $r } else { ((Get-RowText $FirstColumn $r) + ' ' + (Get-RowText $LastColumn $r)).Trim() }
        $name = ("$name" -replace '\s+', ' ').Trim()
        $school = if ($SchoolColumn) { "$(Get-RowText $SchoolColumn $r)".Trim() } else { '' }
        $role = if ($RoleColumn) { "$(Get-RowText $RoleColumn $r)".Trim() } else { '' }
        $old = $script:Staff[$e]
        # A column not picked keeps what the list has.
        if ($old) {
            if (-not $name) { $name = $old.Name }
            if (-not $SchoolColumn) { $school = $old.School }
            if (-not $RoleColumn) { $role = $old.Role }
            if ($name -ceq $old.Name -and $school -ceq $old.School -and $role -ceq $old.Role) { $same++ } else { $updated++ }
        } else { $added++ }
        $list[$e] = @{ Email = $e; Name = $name; School = $school; Role = $role }
    }
    $removed = 0; $kept = New-Object System.Collections.ArrayList
    if ($Replace) {
        $holders = @{}; foreach ($h in @($script:IssuedByAsset.Values)) { $holders[[string]$h.StudentId] = $true }
        foreach ($k in @($script:Staff.Keys)) {
            if ($list.ContainsKey($k)) { continue }
            if ($holders.ContainsKey($k)) { $s = $script:Staff[$k]; $list[$k] = @{ Email = $s.Email; Name = $s.Name; School = $s.School; Role = $s.Role }; [void]$kept.Add($k) }
            else { $removed++ }
        }
    }
    return @{ List = $list; Added = $added; Updated = $updated; Same = $same; Removed = $removed; Kept = @($kept)
              Invalid = @($invalid); Students = @($students); Duplicates = $dupes }
}

function Save-StaffList($List) {
    # Writes staff.csv (sorted by name) and reloads it.
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($script:StaffHeader)
    foreach ($s in @($List.Values | Sort-Object @{ Expression = { "$($_.Name)".ToLowerInvariant() } }, Email)) {
        $lines.Add((@($s.Email, $s.Name, $s.School, $s.Role) | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ',')
    }
    Write-TextFileAtomic -Path $script:StaffPath -Lines @($lines)
    Initialize-Staff
    return $List.Count
}

function Add-StaffMember {
    # One staff member, added or updated. Returns the text to show.
    param([string]$Email, [string]$Name, [string]$School = '', [string]$Role = '')
    $e = ConvertTo-StaffEmail $Email
    if (-not $e) { throw "'$("$Email".Trim())' isn't an email address." }
    if (Test-StudentEmail $e) { throw "$e is a student's account, not staff." }
    $n = ("$Name" -replace '\s+', ' ').Trim()
    if (-not $n) { throw 'Type their name.' }
    $list = @{}
    foreach ($k in @($script:Staff.Keys)) { $s = $script:Staff[$k]; $list[$k] = @{ Email = $s.Email; Name = $s.Name; School = $s.School; Role = $s.Role } }
    $was = $list.ContainsKey($e)
    $list[$e] = @{ Email = $e; Name = $n; School = "$School".Trim(); Role = "$Role".Trim() }
    $null = Save-StaffList $list
    return $(if ($was) { "Updated $n ($e)." } else { "Added $n ($e) to the staff list." })
}

function Format-StaffPlanText($Plan) {
    $nl = "`r`n"
    $t = "Staff list after import: $($Plan.List.Count). New: $($Plan.Added). Changed: $($Plan.Updated). Unchanged: $($Plan.Same)."
    if ($Plan.Removed) { $t += " Removed (not in this file): $($Plan.Removed)." }
    if (@($Plan.Kept).Count) { $t += "$nl- $(@($Plan.Kept).Count) not in this file still have a device, so they stay." }
    if (@($Plan.Invalid).Count) { $t += "$nl- $(@($Plan.Invalid).Count) rows are not email addresses and are skipped: $(Format-SomeItems $Plan.Invalid)." }
    if (@($Plan.Students).Count) { $t += "$nl- $(@($Plan.Students).Count) are student accounts and are skipped." }
    if ($Plan.Duplicates) { $t += "$nl- $($Plan.Duplicates) emails appear more than once; the first row is kept." }
    return $t
}

function Show-StaffImportDialog {
    <#
        Which columns hold the email, name, school and role; whether staff not
        in the file come off the list. Returns @{ Plan } on Import, $null on
        Cancel. -Test: built, handed to the script block, closed.
    #>
    param($Owner = $null, $Data, [string]$FileName = '', [scriptblock]$Test = $null)
    $guess = Find-StaffColumns $Data.Columns
    $none = '(none)'; $useParts = '(use first and last name below)'
    $dlg = New-SmallDialog 'Import a staff list' 500 430
    $null = Add-DialogControl $dlg 'Label' 'lblStaffIntro' "$FileName - $(@($Data.Rows).Count) rows. Pick the columns. Staff are known by their school email; only the email goes to Google, as the user of their Chromebook." 16 12 468 48
    $cols = @($Data.Columns)
    $mk = {
        param([string]$Name, [string]$Caption, [int]$Y, [string[]]$Items, [string]$Pick)
        $null = Add-DialogControl $dlg 'Label' '' $Caption 16 ($Y + 3) 110 20
        $c = Add-DialogControl $dlg 'ComboBox' $Name '' 130 $Y 354 24
        $c.DropDownStyle = 'DropDownList'
        foreach ($i in $Items) { [void]$c.Items.Add($i) }
        $c.SelectedItem = $Pick
        if ($c.SelectedIndex -lt 0 -and $c.Items.Count) { $c.SelectedIndex = 0 }
        return $c
    }
    $u = @{ Dialog = $dlg; Data = $Data; None = $none; Parts = $useParts; Result = $null }
    $u.Email  = & $mk 'cmbStaffEmail' 'Email' 68 (@($none) + $cols) ($(if ($guess.Email) { $guess.Email } else { $none }))
    $u.Name   = & $mk 'cmbStaffName' 'Full name' 102 (@($useParts) + $cols) ($(if ($guess.Name) { $guess.Name } else { $useParts }))
    $u.First  = & $mk 'cmbStaffFirst' 'First name' 136 (@($none) + $cols) ($(if ($guess.First) { $guess.First } else { $none }))
    $u.Last   = & $mk 'cmbStaffLast' 'Last name' 170 (@($none) + $cols) ($(if ($guess.Last) { $guess.Last } else { $none }))
    $u.School = & $mk 'cmbStaffSchool' 'School' 204 (@($none) + $cols) ($(if ($guess.School) { $guess.School } else { $none }))
    $u.Role   = & $mk 'cmbStaffRole' 'Role or title' 238 (@($none) + $cols) ($(if ($guess.Role) { $guess.Role } else { $none }))
    $u.Replace = Add-DialogControl $dlg 'CheckBox' 'chkStaffReplace' 'Take staff who are not in this file off the list (anyone with a device stays)' 16 274 468 22
    $u.Preview = Add-DialogControl $dlg 'Label' 'lblStaffPreview' '' 16 302 468 76
    $u.Ok = Add-DialogControl $dlg 'Button' 'btnStaffImport' 'Import' 286 388 100 32
    $cancel = Add-DialogControl $dlg 'Button' 'btnStaffCancel' 'Cancel' 394 388 90 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel; $dlg.CancelButton = $cancel
    $u.Read = {
        param($x)
        $pick = { param($c) $v = [string]$c.SelectedItem; if ($v -eq $x.None -or $v -eq $x.Parts) { '' } else { $v } }
        $n = & $pick $x.Name
        return @{ Email = (& $pick $x.Email); Name = $n; First = $(if ($n) { '' } else { & $pick $x.First }); Last = $(if ($n) { '' } else { & $pick $x.Last })
                  School = (& $pick $x.School); Role = (& $pick $x.Role); Replace = [bool]$x.Replace.Checked }
    }
    $u.Plan = {
        param($x)
        $c = & $x.Read $x
        if (-not $c.Email) { return $null }
        return (Get-StaffImportPlan -Rows $x.Data.Rows -EmailColumn $c.Email -NameColumn $c.Name -FirstColumn $c.First -LastColumn $c.Last -SchoolColumn $c.School -RoleColumn $c.Role -Replace:$c.Replace)
    }
    $u.Sync = {
        param($x)
        $parts = ([string]$x.Name.SelectedItem -eq $x.Parts)
        $x.First.Enabled = $parts; $x.Last.Enabled = $parts
        $p = & $x.Plan $x
        if (-not $p) { $x.Ok.Enabled = $false; $x.Preview.Text = 'Pick the column with their email.'; return }
        $x.Ok.Enabled = [bool]($p.Added -or $p.Updated -or $p.Removed)
        $x.Preview.Text = Format-StaffPlanText $p
    }
    $u.DoImport = {
        param($x)
        $p = & $x.Plan $x
        if (-not $p) { return $false }
        $x.Result = @{ Plan = $p }
        return $true
    }
    $dlg.Tag = $u
    foreach ($c in @($u.Email, $u.Name, $u.First, $u.Last, $u.School, $u.Role)) { $c.Add_SelectedIndexChanged({ $x = $this.FindForm().Tag; & $x.Sync $x }) }
    $u.Replace.Add_CheckedChanged({ $x = $this.FindForm().Tag; & $x.Sync $x })
    $u.Ok.Add_Click({ $x = $this.FindForm().Tag; if (& $x.DoImport $x) { $x.Dialog.DialogResult = [System.Windows.Forms.DialogResult]::OK } })
    & $u.Sync $u
    if ($Test) { try { & $Test $u } finally { $dlg.Dispose() }; return $u.Result }
    if ($Owner) { [void]$dlg.ShowDialog($Owner) } else { [void]$dlg.ShowDialog() }
    $dlg.Dispose()
    return $u.Result
}

function Invoke-ImportStaff($Owner) {
    # File > Import staff list...: pick a file, pick its columns, save.
    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Title = 'Import a staff list'
    $ofd.Filter = 'Staff lists (*.csv;*.txt;*.xlsx;*.xls)|*.csv;*.txt;*.xlsx;*.xls|All files (*.*)|*.*'
    if ($ofd.ShowDialog($Owner) -ne [System.Windows.Forms.DialogResult]::OK) { return }
    try { $data = Read-TabularFile $ofd.FileName }
    catch { [void][System.Windows.Forms.MessageBox]::Show($Owner, $_.Exception.Message, 'Import a staff list', 'OK', 'Error'); return }
    $r = Show-StaffImportDialog -Owner $Owner -Data $data -FileName ([System.IO.Path]::GetFileName($ofd.FileName))
    if (-not $r) { return }
    try { $n = Save-StaffList $r.Plan.List }
    catch { [void][System.Windows.Forms.MessageBox]::Show($Owner, $_.Exception.Message, 'Import a staff list', 'OK', 'Error'); return }
    [void][System.Windows.Forms.MessageBox]::Show($Owner, "The staff list has $n people now. Hand out to them as to a student: scan or type their email, or start typing their name.", 'Import a staff list', 'OK', 'Information')
}

function Show-AddStaffDialog {
    # File > Add staff member...: one person, typed in. -Test: built, handed
    # to the script block, closed. Returns the text shown, or $null.
    param($Owner = $null, [scriptblock]$Test = $null)
    $dlg = New-SmallDialog 'Add a staff member' 440 250
    $null = Add-DialogControl $dlg 'Label' '' 'Adds them to the staff list (or updates them, if their email is on it). Then hand out to them as to a student.' 16 12 408 36
    $null = Add-DialogControl $dlg 'Label' '' 'School email' 16 60 100 20
    $u = @{ Dialog = $dlg; Result = $null }
    $u.Email = Add-DialogControl $dlg 'TextBox' 'txtStaffEmail' '' 120 57 304 24
    $null = Add-DialogControl $dlg 'Label' '' 'Name' 16 94 100 20
    $u.Name = Add-DialogControl $dlg 'TextBox' 'txtStaffName' '' 120 91 304 24
    $null = Add-DialogControl $dlg 'Label' '' 'School' 16 128 100 20
    $u.School = Add-DialogControl $dlg 'ComboBox' 'cmbStaffAddSchool' '' 120 125 304 24
    foreach ($s in @($script:Schools.Values | ForEach-Object { [string]$_.Name } | Sort-Object)) { [void]$u.School.Items.Add($s) }
    $null = Add-DialogControl $dlg 'Label' '' 'Role' 16 162 100 20
    $u.Role = Add-DialogControl $dlg 'ComboBox' 'cmbStaffAddRole' '' 120 159 304 24
    foreach ($r in @('Teacher', 'Para', 'Staff')) { [void]$u.Role.Items.Add($r) }
    $u.Say = Add-DialogControl $dlg 'Label' 'lblStaffAddSay' '' 16 192 200 40
    $u.Ok = Add-DialogControl $dlg 'Button' 'btnStaffAdd' 'Add' 236 206 90 30
    $cancel = Add-DialogControl $dlg 'Button' 'btnStaffAddCancel' 'Cancel' 334 206 90 30
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel; $dlg.CancelButton = $cancel
    $u.DoAdd = {
        param($x)
        try { $x.Result = Add-StaffMember -Email $x.Email.Text -Name $x.Name.Text -School $x.School.Text -Role $x.Role.Text; return $true }
        catch { $x.Say.ForeColor = [System.Drawing.Color]::FromArgb(179, 38, 30); $x.Say.Text = $_.Exception.Message; return $false }
    }
    $dlg.Tag = $u
    $u.Ok.Add_Click({ $x = $this.FindForm().Tag; if (& $x.DoAdd $x) { $x.Dialog.DialogResult = [System.Windows.Forms.DialogResult]::OK } })
    if ($Test) { try { & $Test $u } finally { $dlg.Dispose() }; return $u.Result }
    if ($Owner) { [void]$dlg.ShowDialog($Owner) } else { [void]$dlg.ShowDialog() }
    $dlg.Dispose()
    return $u.Result
}

Initialize-Staff

# File menu: after Import student roster... (and Sync students from Google..., which goes right under it).
$staffAt = 0
for ($i = 0; $i -lt $mnuFile.DropDownItems.Count; $i++) { if ($mnuFile.DropDownItems[$i].Text -in 'Import student roster...', 'Sync students from Google...') { $staffAt = $i + 1 } }
$mnuFile.DropDownItems.Insert($staffAt, (New-MenuItem 'Add staff member...' {
    $t = Show-AddStaffDialog -Owner $form
    if ($t) { Set-Status 'STAFF LIST' $t 'ok' }
    Set-ScanSuggestions ($script:ScanMode -in 'HandOut', 'CheckIn')
    Reset-Input
}))
$mnuFile.DropDownItems.Insert($staffAt, (New-MenuItem 'Import staff list...' {
    Invoke-ImportStaff $form
    Set-ScanSuggestions ($script:ScanMode -in 'HandOut', 'CheckIn')
    Reset-Input
}))
