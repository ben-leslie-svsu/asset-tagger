# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Staff (46-Staff.ps1): the staff list, its import, handing devices to staff,
# their Google user and OU. Made-up people and emails (example.test); Google
# is faked. No student names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Staff ==="

if (Test-Path -LiteralPath $script:StaffPath) { Remove-Item -LiteralPath $script:StaffPath }
Initialize-Staff
$oldUg = $cfg.UpdateGoogleOnHandOut; $cfg['UpdateGoogleOnHandOut'] = $false
$oldDom = $cfg.StudentEmailDomain; $cfg['StudentEmailDomain'] = 'students.example.test'
$stuId = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]

# ---- Google, faked: a staff account in a staff OU
$script:GCalls = New-Object System.Collections.ArrayList
function Test-GoogleCanReadUsers { return $true }
function Get-GoogleAccessToken { return 'GT-1' }
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:GCalls.Add($Uri)
    if ($Method -eq 'Get' -and $Uri -match '/users/([^?]+)\?') {
        $m = [Uri]::UnescapeDataString($Matches[1])
        if ($m -eq 'quillon.marbleworth@staff.example.test') { return [pscustomobject]@{ primaryEmail = $m; name = [pscustomobject]@{ fullName = 'Quillon Marbleworth' }; orgUnitPath = '/Users and Groups/Staff/AMHS'; suspended = $false } }
        $e = New-Object System.Exception('Not found'); $e.Data['Status'] = 404; throw $e
    }
    throw "unexpected Google call $Method $Uri"
}
$script:GoogleStudentCache = @{}

XCheck 'no staff list yet: nobody is staff' (-not (Test-StaffId 'quillon.marbleworth@staff.example.test') -and $script:Staff.Count -eq 0)
$fi = @($mnuFile.DropDownItems | ForEach-Object { $_.Text })
$ri = [Array]::IndexOf($fi, 'Import student roster...')
XCheck 'File menu: Import staff list... and Add staff member... after Import student roster... / Sync students' ($ri -ge 0 -and ($fi -join '|') -like '*Import student roster...|Sync students from Google...|Import staff list...|Add staff member...|*') ($fi -join ' | ')

# ---- import
$rows = @(
    [pscustomobject]@{ 'Work Email' = 'Quillon.Marbleworth@Staff.Example.test'; 'First Name' = 'Quillon'; 'Last Name' = 'Marbleworth'; Building = 'AMHS'; 'Job Title' = 'Teacher' }
    [pscustomobject]@{ 'Work Email' = 'odo.pemberly@staff.example.test'; 'First Name' = 'Odo'; 'Last Name' = 'Pemberly'; Building = 'Fisher Elementary'; 'Job Title' = 'Para' }
    [pscustomobject]@{ 'Work Email' = 'not an email'; 'First Name' = 'Bad'; 'Last Name' = 'Row'; Building = ''; 'Job Title' = '' }
    [pscustomobject]@{ 'Work Email' = "$stuId@students.example.test"; 'First Name' = 'A'; 'Last Name' = 'Student'; Building = ''; 'Job Title' = '' }
    [pscustomobject]@{ 'Work Email' = 'odo.pemberly@staff.example.test'; 'First Name' = 'Odo'; 'Last Name' = 'Again'; Building = ''; 'Job Title' = '' }
    [pscustomobject]@{ 'Work Email' = ''; 'First Name' = 'Blank'; 'Last Name' = ''; Building = ''; 'Job Title' = '' }
)
$data = @{ Columns = @('Work Email', 'First Name', 'Last Name', 'Building', 'Job Title'); Rows = $rows }
$res = Show-StaffImportDialog -Data $data -FileName 'staff-test.csv' -Test {
    param($u)
    XCheck 'import window guesses every column' ([string]$u.Email.SelectedItem -eq 'Work Email' -and [string]$u.Name.SelectedItem -eq $u.Parts -and [string]$u.First.SelectedItem -eq 'First Name' -and [string]$u.Last.SelectedItem -eq 'Last Name' -and [string]$u.School.SelectedItem -eq 'Building' -and [string]$u.Role.SelectedItem -eq 'Job Title') "$($u.Email.SelectedItem) $($u.School.SelectedItem) $($u.Role.SelectedItem)"
    XCheck '  preview: 2 new, bad row, student account and duplicate skipped' ($u.Preview.Text -like 'Staff list after import: 2. New: 2.*' -and $u.Preview.Text -match '1 rows are not email addresses' -and $u.Preview.Text -match '1 are student accounts' -and $u.Preview.Text -match '1 emails appear more than once' -and $u.Ok.Enabled) $u.Preview.Text
    $u.Email.SelectedItem = $u.None
    XCheck '  no email column: Import off' (-not $u.Ok.Enabled -and $u.Preview.Text -like 'Pick the column*')
    $u.Email.SelectedItem = 'Work Email'
    XCheck '  Import gives the plan' ((& $u.DoImport $u) -and $u.Result.Plan.Added -eq 2)
}
$n = Save-StaffList $res.Plan.List
XCheck 'saved: two staff, emails in lower case, school and role kept' ($n -eq 2 -and (Test-StaffId 'quillon.marbleworth@staff.example.test') -and $script:Staff['odo.pemberly@staff.example.test'].School -eq 'Fisher Elementary' -and $script:Staff['odo.pemberly@staff.example.test'].Role -eq 'Para' -and $script:Staff['odo.pemberly@staff.example.test'].Name -eq 'Odo Pemberly')
XCheck '  staff.csv in data\ (git-ignored) and in the backups; students.csv untouched' ((Split-Path -Parent $script:StaffPath) -eq (Split-Path -Parent $script:AssignPath) -and (@(Get-BackupFiles) -contains $script:StaffPath) -and (Get-Content -LiteralPath $script:StaffPath -TotalCount 1) -eq 'Email,Name,School,Role' -and -not (Select-String -LiteralPath $script:StudentsPath -Pattern 'example\.test' -Quiet))
XCheck '  not counted as students' (-not $script:Roster.ContainsKey('quillon.marbleworth@staff.example.test') -and (Get-RosterSummary) -notmatch 'staff')

# ---- finding them
$q = 'quillon.marbleworth@staff.example.test'
XCheck 'found by email, any case, mailto too' ((Find-Student 'Quillon.Marbleworth@STAFF.example.test').Id -eq $q -and (Find-Student "mailto:$q").Name -eq 'Quillon Marbleworth')
XCheck '  found by the start of their name' ((Resolve-StudentText 'quillon marb').Student.Id -eq $q -and (Resolve-StudentText 'Marbleworth, Q').Student.Id -eq $q)
XCheck '  in the suggestions, with their email' (@(Get-StudentSuggestions) -contains "Quillon Marbleworth ($q)")
XCheck '  a picked suggestion resolves' ((Resolve-StudentText "Quillon Marbleworth ($q)").Student.Id -eq $q)
XCheck '  info: Staff, role, school' ((Get-StudentInfo $q).Grade -eq 'Staff' -and (Format-StudentInfo $q) -eq 'staff, Teacher, AMHS') (Format-StudentInfo $q)
$fr = Find-RosterStudents 'marbleworth'
XCheck '  the Student tab finds them, grade Staff' ($fr.Total -eq 1 -and $fr.Students[0].Id -eq $q -and $fr.Students[0].Grade -eq 'Staff')
XCheck '  an email not on the list: not found, says to add them' (-not (Find-Student 'nobody@staff.example.test') -and (Get-IssuePlan -StudentId 'nobody@staff.example.test' -Device 'X').Message -like 'No staff member*Add staff member*')

# ---- handing out: any number of devices
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not (Get-DeviceCart $_) -and -not (Test-LoanerDevice $_) } | Select-Object -First 3)
XCheck 'three free devices' ($free.Count -eq 3)
$d1, $d2, $d3 = $free
$null = Set-DeviceStaging -AssetIds @($d1, $d2) -School 'AMHS'
$p1 = Get-IssuePlan -StudentId $q -Device $d1
XCheck 'plan: hand out to the staff member' ($p1.Action -eq 'issue') $p1.Message
$r1 = Invoke-Issue -Plan $p1 -PrintLabel $true
XCheck '  handed out, no student label, recorded under their email' ($script:IssuedByAsset[$d1].StudentId -eq $q -and $r1.Sub -notmatch 'label' -and @(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $d1 })[-1].StudentID -eq $q) $r1.Sub
XCheck '  the OU is their staff account''s, read from Google; not amber' ($script:LastPlace.OU -eq '/Users and Groups/Staff/AMHS' -and -not $script:LastPlace.Warn -and $script:LastPlace.Location -eq 'AMHS') "$($script:LastPlace.OU) | $($script:LastPlace.Note)"
XCheck '  only their email went to Google' (@($script:GCalls | Where-Object { $_ -notmatch [regex]::Escape([Uri]::EscapeDataString($q)) }).Count -eq 0 -and $script:GCalls.Count -ge 1) ($script:GCalls -join ' ')
$p2 = Get-IssuePlan -StudentId $q -Device $d2
XCheck 'a second device: no one-device rule for staff' ($p2.Action -eq 'issue' -and $p2.Message -match 'They already have') $p2.Message
$null = Invoke-Issue -Plan $p2
XCheck '  they have both' (@(Get-StudentDevices $q).Count -eq 2)

# ---- Google: the user is their email, the OU their staff OU
$dev = [pscustomobject]@{ AssetId = $d1; Location = ''; User = ''; OU = '/Some/Old' }
$plan = Get-GoogleUpdatePlan -AssetId $d1 -Device $dev
$pf = @{}; foreach ($x in $plan) { $pf[$x.Field] = $x }
XCheck 'Update Google: user = their email, OU = their staff OU' ($pf.User.New -eq $q -and $pf.OU.New -eq '/Users and Groups/Staff/AMHS' -and $pf.User.Note -like 'The staff member*' -and $pf.OU.Note -like "The staff member's Google account OU*") "$($pf.User.New) | $($pf.OU.New) | $($pf.OU.Note)"

# ---- scanning in Hand out
$oldHold = $cfg.StudentHoldSeconds
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $q
XCheck 'scanning their email in Hand out holds them, even with devices' ($lblStatus.Text -eq 'STUDENT: Quillon Marbleworth' -and $lblStatusSub.Text -match 'staff, Teacher, AMHS' -and $lblStatusSub.Text -notmatch 'student label') "$($lblStatus.Text) | $($lblStatusSub.Text)"
Invoke-Scan $d3
XCheck '  then a device: handed out, a third one' ($lblStatus.Text -eq "HANDED OUT $d3" -and $script:IssuedByAsset[$d3].StudentId -eq $q) "$($lblStatus.Text) | $($lblStatusSub.Text)"
Set-ScanMode 'Tag' -Quiet

# ---- a student roster import never counts staff as missing
$rp = Get-RosterImportPlan -Rows @([pscustomobject]@{ ID = $stuId; Name = 'Made Up' }) -IdColumn 'ID' -NameColumn 'Name'
XCheck 'roster import: staff holders are not listed as missing students' (-not @($rp.Dropped | Where-Object { $_ -match 'example\.test' }).Count)

# ---- check-in
$ret = Invoke-Return -AssetId $d3 -Note 'test'
XCheck 'check-in from a staff member names them' ($ret.Sub -like "*checked in from Quillon Marbleworth ($q)*" -and -not $script:IssuedByAsset.ContainsKey($d3)) $ret.Sub

# ---- re-import with Replace: someone with a device stays
$data2 = @{ Columns = @('Email', 'Name'); Rows = @([pscustomobject]@{ Email = 'zed.newperson@staff.example.test'; Name = 'Zed Newperson' }) }
$res2 = Show-StaffImportDialog -Data $data2 -Test { param($u) $u.Replace.Checked = $true; XCheck 'replace: preview says one removed, one kept' ($u.Preview.Text -match 'Removed \(not in this file\): 1' -and $u.Preview.Text -match '1 not in this file still have a device') $u.Preview.Text; $null = & $u.DoImport $u }
$null = Save-StaffList $res2.Plan.List
XCheck '  Quillon (has devices) stays, Odo (none) is off, Zed is on' ((Test-StaffId $q) -and -not (Test-StaffId 'odo.pemberly@staff.example.test') -and (Test-StaffId 'zed.newperson@staff.example.test'))

# ---- Add staff member
$t = Show-AddStaffDialog -Test {
    param($u)
    $u.Email.Text = 'no-at-sign'; $u.Name.Text = 'X'
    XCheck 'add: not an email, says so' (-not (& $u.DoAdd $u) -and $u.Say.Text -like "*isn't an email address*") $u.Say.Text
    $u.Email.Text = "$stuId@students.example.test"
    XCheck '  a student account is refused' (-not (& $u.DoAdd $u) -and $u.Say.Text -like "*student's account*") $u.Say.Text
    $u.Email.Text = 'Odo.Pemberly@staff.example.test'; $u.Name.Text = 'Odo Pemberly'; $u.Role.Text = 'Para'
    XCheck '  added' ((& $u.DoAdd $u) -and $u.Result -like 'Added Odo Pemberly*') $u.Result
}
XCheck '  on the list again' ((Test-StaffId 'odo.pemberly@staff.example.test') -and $script:Staff['odo.pemberly@staff.example.test'].Role -eq 'Para')

# ---- tidy
foreach ($a in @($d1, $d2)) { if ($script:IssuedByAsset.ContainsKey($a)) { $null = Invoke-Return -AssetId $a -Note 'test tidy' } }
Remove-Item -LiteralPath $script:StaffPath -ErrorAction SilentlyContinue; Initialize-Staff
$cfg['UpdateGoogleOnHandOut'] = $oldUg; $cfg['StudentEmailDomain'] = $oldDom
Write-Host "$script:XPass passed, $script:XFail failed"
