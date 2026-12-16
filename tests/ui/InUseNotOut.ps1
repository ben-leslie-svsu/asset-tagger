# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Manage > Reports > In use, not handed out: active Chromebooks used in the
# last N days with no student at the station (carts left out). A made-up
# saved copy; made-up student and serials.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== In use, not handed out ==="

$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '9' * $base.Length } else { "$($base)ZZ9" }
$script:Roster[$sid] = 'Odo Pemberly'
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 4)
$a1, $a2, $a3, $a4 = $free
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId $sid -Device $a2)
$keepCart = $script:CartByAsset
if ($null -eq $script:CartByAsset) { $script:CartByAsset = @{} }
$script:CartByAsset[$a3] = @{ CartId = 'TESTCART'; Slot = '1' }
$now = [DateTime]::UtcNow
function XAgo([int]$d) { return $now.AddDays(-$d).ToString('yyyy-MM-ddTHH:mm:ssZ') }
function XDev([string]$sn, [string]$sync, [string]$st = 'ACTIVE', [string]$who = '') { @{ Serial = $sn; AssetId = ''; Status = $st; Model = 'Test Book 11'; OU = '/Test/Testfield Elementary'; Location = ''; User = ''; LastUser = $who; LastSync = $sync; AutoUpdateThrough = '' } }
$cache = @{ At = (Get-Date); Devices = @(
    (XDev ([string]$script:AssignedById[$a1]) (XAgo 1) 'ACTIVE' 'someone@example.test'),
    (XDev ([string]$script:AssignedById[$a2]) (XAgo 1)),
    (XDev ([string]$script:AssignedById[$a3]) (XAgo 1)),
    (XDev ([string]$script:AssignedById[$a4]) (XAgo 20)),
    (XDev 'ZUNTAGGED01' (XAgo 2)),
    (XDev 'ZDISABLED01' (XAgo 1) 'DISABLED')
) }

# The copied sign-in history is real: none here, so only the made-up copy counts.
function Read-SignInHistory { return @{} }
$rows = @(Get-InUseNotOutRows -Cache $cache -Days 7)
$by = @{}; foreach ($r in $rows) { $by[$r.Serial] = $r }
$s1 = [string]$script:AssignedById[$a1]
XCheck 'a spare used yesterday: listed, with who and what the station has' ($by.ContainsKey($s1) -and $by[$s1].AssetId -eq $a1 -and $by[$s1].User -eq 'someone@example.test' -and $by[$s1].Issue -like "$a1 *Last synced yesterday.") "$($by[$s1].Issue)"
XCheck 'not tagged here: listed' ($by.ContainsKey('ZUNTAGGED01') -and $by['ZUNTAGGED01'].Issue -like 'Not tagged at this station.*2 days ago*') "$($by['ZUNTAGGED01'].Issue)"
XCheck 'handed out, in a cart, disabled, or not used in 7 days: left out' (-not $by.ContainsKey([string]$script:AssignedById[$a2]) -and -not $by.ContainsKey([string]$script:AssignedById[$a3]) -and -not $by.ContainsKey('ZDISABLED01') -and -not $by.ContainsKey([string]$script:AssignedById[$a4]))
XCheck 'newest first' ($rows.Count -eq 2 -and $rows[0].Serial -eq $s1) "$($rows.Count)"
XCheck '30 days: the one used 20 days ago too' (@(Get-InUseNotOutRows -Cache $cache -Days 30).Count -eq 3)
XCheck 'from the Reports tab (Get-FleetReport)' (@(Get-FleetReport -Kind 'InUseNotOut' -Cache $cache -Number 7).Count -eq 2)
XCheck 'in the report list, with its own headings' ((Get-ReportIndex 'InUseNotOut') -ge 0 -and $script:ReportHeads['InUseNotOut'][5] -eq 'Last user')
$threw = $false; try { $null = Get-InUseNotOutRows -Cache $null } catch { $threw = $true }
XCheck 'no saved copy: says to refresh' $threw

$script:CartByAsset.Remove($a3)
if ($null -eq $keepCart) { $script:CartByAsset = $null }
Write-Host "$script:XPass passed, $script:XFail failed"
