# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Sandbox data only; DryRun is forced on, nothing prints, nothing goes to Google.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
# A control's own Visible setting: .Visible reads false for everything while
# the window itself has never been shown, as in a test run without screenshots.
$script:GetState = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance')
function IsOn($c) { [bool]$script:GetState.Invoke($c, @([int]2)) }
function LastPlaceRow([string]$a) { @(Import-Csv -LiteralPath $script:PlacesPath | Where-Object { $_.AssetID -eq $a }) | Select-Object -Last 1 }
Write-Host "`n=== schools and the School box ==="
$script:SwapAnswerOverride = $null
$txtBatch.Text = ''

# Grades are matched however either side writes them.
$keys = @('01', '1', '1st', '1st.', 'Grade 1', '6th. Grade', '12', 'K', 'KG', 'Grade K', 'PK3', 'ee4') | ForEach-Object { ConvertTo-GradeKey $_ }
XCheck 'grade spellings' (($keys -join ',') -eq '1,1,1,1,1,6,12,K,K,K,PK3,EE4') ($keys -join ',')

# The shipped schools.csv, cut to the two schools this suite was written for:
# AMHS and Fisher Elementary, a top OU and grades each.
$shipped = Join-Path $script:AppRoot 'schools.csv'
XCheck 'schools.csv ships beside the script' (Test-Path -LiteralPath $shipped)
XCheck '  with every school, not only the two tested here' (@(Import-Csv -LiteralPath $shipped | ForEach-Object { $_.School } | Sort-Object -Unique).Count -ge 10)
$script:SchoolsPath = Join-Path $script:UiTestSandbox 'schools.csv'
$lines = @(Get-Content -LiteralPath (Join-Path $script:AppRoot 'schools.csv') | Where-Object { $_ -match '^(School|AMHS|Fisher Elementary),' }) + @('Bad School,1,Students/Bad School/1st Grade')
Set-Content -LiteralPath $script:SchoolsPath -Value $lines -Encoding UTF8
if (Test-Path -LiteralPath $script:PlacesPath) { Remove-Item -LiteralPath $script:PlacesPath }
Set-Content -LiteralPath $script:StudentsPath -Value @(
    'StudentID,Name,Grade,Homeroom,Email',
    'SC100001,Ann Lee,02,Smith,',
    'SC100002,Ben Ode,07,Jones,',
    'SC100003,Cy Day,PK3,Hall,',
    'SC100004,Di Fox,,,',
    'SC100005,Ed Moe,K,Hall,') -Encoding UTF8
Initialize-Students
XCheck 'two schools' ((@(Get-SchoolNames) -join '|') -eq 'AMHS|Fisher Elementary') (@(Get-SchoolNames) -join '|')
XCheck 'top-level OUs' ((Find-School 'amhs').Top -eq '/Users and Groups/Students/AMHS' -and (Find-School 'Fisher Elementary').Top -eq '/Users and Groups/Students/Fisher Elementary')
XCheck 'grade OUs' ((Find-School 'AMHS').Grades['6'] -eq '/Users and Groups/Students/AMHS/6th. Grade' -and (Find-School 'Fisher Elementary').Grades['K'] -eq '/Users and Groups/Students/Fisher Elementary/Grade K')
XCheck 'a bad OU is skipped and reported' (@($script:SchoolProblems).Count -eq 1 -and @($script:SchoolProblems)[0] -like '*row 16*starts with /*' -and -not (Find-School 'Bad School')) (@($script:SchoolProblems) -join ' | ')

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) })
$d1 = [string]$free[0]; $d2 = [string]$free[1]; $d3 = [string]$free[2]; $d4 = [string]$free[3]
Write-Host "  devices $d1 $d2 $d3 $d4"

# The School box is there in Hand out only, where the serial qualifier is.
Set-HandOutSchool ''
Set-ScanMode 'HandOut'
XCheck 'Hand out shows the School box, not the qualifier' ((IsOn $lblSchool) -and (IsOn $cboSchool) -and -not (IsOn $txtQual) -and -not (IsOn $lblQual))
XCheck 'it lists the schools' ((@($cboSchool.Items) -join '|') -eq 'AMHS|Fisher Elementary') (@($cboSchool.Items) -join '|')
XCheck 'no school yet: the prompt says so' ($lblPrompt.Text -like '*NO SCHOOL PICKED*') $lblPrompt.Text
XCheck 'and the banner asks for one' ($lblStatusSub.Text -like '*Pick the school at the top first*') $lblStatusSub.Text
Set-ScanMode 'Tag' -Quiet
XCheck 'Tag devices shows the qualifier, not the School box' ((IsOn $txtQual) -and -not (IsOn $cboSchool))
Set-ScanMode 'HandOut' -Quiet

# Picking a school: kept with its own capitals, saved, and the scan box gets the cursor back.
Confirm-SchoolPicker 'fisher elementary'
XCheck 'picked' ($script:HandOutSchool -eq 'Fisher Elementary' -and $cboSchool.Text -eq 'Fisher Elementary') "$($script:HandOutSchool) / $($cboSchool.Text)"
$saved = (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json).HandOutSchool
XCheck 'saved in the config' ($saved -eq 'Fisher Elementary') $saved
XCheck 'banner says what it does' ($lblStatus.Text -eq 'SCHOOL' -and $lblStatusSub.Text -like "*Fisher Elementary*grade OU*") "$($lblStatus.Text) / $($lblStatusSub.Text)"
XCheck 'prompt no longer warns' ($lblPrompt.Text -notlike '*NO SCHOOL*') $lblPrompt.Text

# A 2nd grader at Fisher: location and grade OU recorded.
Invoke-Scan 'SC100001'
Invoke-Scan $d1
XCheck 'handed out' ($lblStatus.Text -eq "HANDED OUT $d1") "$($lblStatus.Text) / $($lblStatusSub.Text)"
XCheck 'banner shows the location and OU' ($lblStatusSub.Text -like '*Location: Fisher Elementary, OU 2nd. Grade.*') $lblStatusSub.Text
$r = LastPlaceRow $d1
XCheck 'device-places row' ($r -and $r.Action -eq 'Issued' -and $r.StudentID -eq 'SC100001' -and $r.School -eq 'Fisher Elementary' -and $r.Location -eq 'Fisher Elementary' -and $r.OU -eq '/Users and Groups/Students/Fisher Elementary/2nd. Grade' -and $r.Serial -eq $script:AssignedById[$d1]) (($r | Out-String).Trim())
XCheck 'no student name in device-places.csv' (-not ((Get-Content -LiteralPath $script:PlacesPath -Raw) -match 'Ann Lee'))
if ($env:ASSET_TAGGER_UITEST_SHOTS) { Save-UiTestShot 'handout-school' }

# A grade the school has no OU for: still handed out, location kept, amber.
Invoke-Scan 'SC100003'
Invoke-Scan $d2
XCheck 'PK3 at Fisher: handed out, amber' ($lblStatus.Text -eq "HANDED OUT $d2" -and $pnlStatus.BackColor -eq $clrWarn) "$($lblStatus.Text) / $($pnlStatus.BackColor)"
XCheck 'says why there is no OU' ($lblStatusSub.Text -like '*no OU for grade PK3*') $lblStatusSub.Text
$r = LastPlaceRow $d2
XCheck 'location without OU' ($r.Location -eq 'Fisher Elementary' -and $r.OU -eq '') (($r | Out-String).Trim())

# Any text: a location, but no OU.
Confirm-SchoolPicker 'Library cart'
XCheck 'typed location kept, amber' ($script:HandOutSchool -eq 'Library cart' -and $pnlStatus.BackColor -eq $clrWarn -and $lblStatusSub.Text -like '*not in schools.csv*') $lblStatusSub.Text
Invoke-Scan 'SC100005'
Invoke-Scan $d3
$r = LastPlaceRow $d3
XCheck 'typed location recorded, no OU' ($r.Location -eq 'Library cart' -and $r.School -eq '' -and $r.OU -eq '') (($r | Out-String).Trim())

# AMHS 7th grade.
Confirm-SchoolPicker 'AMHS'
Invoke-Scan 'SC100002'
Invoke-Scan $d4
$r = LastPlaceRow $d4
XCheck 'AMHS 7th grade OU' ($r.OU -eq '/Users and Groups/Students/AMHS/7th Grade') (($r | Out-String).Trim())

# Check-in: back to the top-level OU of the school it went out at, not the
# School box (AMHS now), and no student on it.
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $d1
Invoke-Scan 'SC100001'
XCheck 'checked in' ($lblStatus.Text -eq "CHECKED IN $d1") "$($lblStatus.Text) / $($lblStatusSub.Text)"
$r = LastPlaceRow $d1
XCheck 'spare goes to the school top level' ($r.Action -eq 'Returned' -and $r.StudentID -eq '' -and $r.School -eq 'Fisher Elementary' -and $r.OU -eq '/Users and Groups/Students/Fisher Elementary') (($r | Out-String).Trim())
XCheck 'check-in banner shows it' ($lblStatusSub.Text -like '*Location: Fisher Elementary, OU Fisher Elementary.*') $lblStatusSub.Text

# Undo that check-in: back to the student and the Fisher grade OU.
$null = Invoke-UndoReturn -AssetId $d1 -Reason 'test'
$r = LastPlaceRow $d1
XCheck 'undo check-in: Fisher grade OU again' ($r.Action -eq 'Issued' -and $r.StudentID -eq 'SC100001' -and $r.OU -eq '/Users and Groups/Students/Fisher Elementary/2nd. Grade') (($r | Out-String).Trim())

# After a restart the last place of each device is read back.
Initialize-Students
XCheck 'read back after a restart' ($script:PlaceByAsset[$d4].OU -eq '/Users and Groups/Students/AMHS/7th Grade' -and $script:PlaceByAsset[$d1].School -eq 'Fisher Elementary')
XCheck 'device-places.csv is backed up' (@(Get-BackupFiles) -contains $script:PlacesPath -and @(Get-BackupFiles) -contains $script:SchoolsPath)

# No schools.csv: nothing extra in the banner, no warning.
$script:SchoolsPath = Join-Path $script:UiTestSandbox 'none.csv'
Initialize-Schools
Set-HandOutSchool ''
Set-ScanMode 'HandOut' -Quiet
XCheck 'no schools.csv: no warning in the prompt' ($lblPrompt.Text -notlike '*SCHOOL*') $lblPrompt.Text
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $d3
Invoke-Scan 'SC100005'
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan 'SC100004'
Invoke-Scan $d3
XCheck 'no schools.csv: plain banner, green' ($lblStatus.Text -eq "HANDED OUT $d3" -and $lblStatusSub.Text -notlike '*Location*' -and $lblStatusSub.Text -notlike '*, OU *' -and $lblStatusSub.Text -notlike '*no OU*' -and $pnlStatus.BackColor -eq $clrOk) "$($lblStatusSub.Text) / $($pnlStatus.BackColor)"
Set-ScanMode 'Tag' -Quiet

Write-Host "$script:XPass passed, $script:XFail failed"
