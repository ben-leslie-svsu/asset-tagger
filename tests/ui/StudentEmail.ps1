# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# A student's email pasted where their ID goes is searched by the ID: Find,
# the Student tab and every scan (Find-Student). Made-up student and domain.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Student emails as IDs ==="

$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '8' * $base.Length } else { "$($base)ZZ8" }
$script:Roster[$sid] = 'Tess Marblo'

XCheck 'id@domain: the ID' ((ConvertFrom-StudentEmail "$sid@example.test") -eq $sid)
XCheck 'spaces, mailto: and <...> too' ((ConvertFrom-StudentEmail "  mailto:$sid@example.test ") -eq $sid -and (ConvertFrom-StudentEmail "<$sid@example.test>") -eq $sid)
XCheck 'no @: unchanged' ((ConvertFrom-StudentEmail " $sid ") -eq $sid -and (ConvertFrom-StudentEmail 'Tess Marblo') -eq 'Tess Marblo')
XCheck 'someone not a student: left as typed' ((ConvertFrom-StudentEmail 'front.office@example.test') -eq 'front.office@example.test')
$keepDom = $cfg['StudentEmailDomain']
$cfg['StudentEmailDomain'] = 'kids.example.test'
XCheck 'the student email domain: the part before the @, even if not on the roster' ((ConvertFrom-StudentEmail 'newkid99@kids.example.test') -eq 'newkid99')
$cfg['StudentEmailDomain'] = $keepDom

$f = Find-Student "$sid@example.test"
XCheck 'Find-Student: found by the email' ($f -and $f.Id -eq $sid)
$r = Find-RosterStudents "$sid@example.test"
XCheck 'Student tab search: found by the email' ($r.Total -ge 1 -and @($r.Students | Where-Object { $_.Id -eq $sid }).Count -eq 1) "$($r.Total)"
Set-Filter "$sid@example.test"
XCheck 'Find box: searches for the ID' ($script:Filter -eq $sid) $script:Filter
Set-Filter ''
Write-Host "$script:XPass passed, $script:XFail failed"
