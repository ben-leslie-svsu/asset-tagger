# What the station's own code makes of a data folder, as JSON.
#
# Runs the functions the station loads its records with, straight from
# lib\station, so the tests can check the importer against the real thing and
# not against somebody's reading of it. Reads only; no window, no printer.
param([Parameter(Mandatory)][string]$Station, [Parameter(Mandatory)][string]$Data, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$lib = Join-Path (Join-Path $Station 'lib') 'station'

# Only the function definitions: the rest of each part starts the program.
foreach ($part in '02-Records', '02b-Native', '03-OldList', '04-Devices', '18-Carts', '21-Workspace', '25-DeviceTypes', '31-Repairs', '34-NoDevice', '43-Loaners', '45-SolarWindsSync', '46-Staff', '50-Missing') {
    $e = $null; $t = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $lib "$part.ps1"), [ref]$t, [ref]$e)
    foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
    foreach ($s in $ast.EndBlock.Statements) { if ($s.Extent.Text -match '^\$script:ConditionStatuses\s*=') { . ([scriptblock]::Create($s.Extent.Text)) } }
}
if (-not ${function:Initialize-ImportFollowUps}) {
    foreach ($p in Get-ChildItem -LiteralPath $lib -Filter *.ps1) {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($p.FullName, [ref]$null, [ref]$null)
        foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Initialize-ImportFollowUps' }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
    }
}

$p = { param($n) Join-Path $Data $n }
$cfg = @{ AssetIdColumn = 'AssetID'; DefaultDeviceType = 'Chromebook' }
$script:NativeReady = $false
$script:AssetCsvPath = & $p 'asset_ids.csv'; $script:AssignPath = & $p 'assignments.csv'; $script:StudentsPath = & $p 'students.csv'; $script:IssuePath = & $p 'issues.csv'
$script:OldListPath = & $p 'old-list.csv'; $script:ConditionPath = & $p 'device-status.csv'; $script:ImportLogPath = & $p 'imports.csv'; $script:ImportFollowUpPath = & $p 'import-followups.csv'
$script:PlacesPath = & $p 'device-places.csv'; $script:StagingPath = & $p 'device-staging.csv'; $script:SchoolsPath = & $p 'schools.csv'; $script:GooglePendingPath = & $p 'google-pending.csv'
$script:CartsPath = & $p 'carts.csv'; $script:CartLogPath = & $p 'cart-log.csv'; $script:DeviceTypesPath = & $p 'device-types.csv'; $script:RepairsPath = & $p 'repairs.csv'
$script:NoDevicePath = & $p 'no-device.csv'; $script:LoanerPoolPath = & $p 'loaner-pool.csv'; $script:LoansPath = & $p 'loans.csv'; $script:SolarWindsPendingPath = & $p 'solarwinds-pending.csv'
$script:StaffPath = & $p 'staff.csv'; $script:MissingPath = & $p 'missing.csv'
$script:AssignedById = @{}; $script:AssignedBySerial = @{}; $script:AssignedAt = @{}; $script:ReprintBySerial = @{}; $script:Queue = New-Object System.Collections.ArrayList
Initialize-Data; Initialize-Students; Initialize-Missing

$view = [ordered]@{ Tags = @{}; Holders = @{}; Loans = @{}; Conditions = @{}; Spares = @{}; Flags = @{}; Loaners = @{}; Missing = @{}; Carts = @{}; Buildings = @{}; Types = @{}
    Repairs = @{}; Students = @{}; Staff = @{}; NoDevice = @{}; CartList = @{}; Pool = @{}; Next = @{}; Old = @{}; FollowUps = @{}; Google = @{}; SolarWinds = @{} }
foreach ($a in $script:AssignedById.Keys) {
    $view.Tags[$a] = "$($script:AssignedById[$a])".Trim()
    $c = Get-DeviceCondition $a; if ($c) { $view.Conditions[$a] = $c.Status }
    if ($script:ReturnedAssets.ContainsKey($a) -and -not $script:IssuedByAsset.ContainsKey($a)) { $view.Spares[$a] = 'spare' }
    $s = Get-DeviceSchool $a; if ($s) { $view.Buildings[$a] = $s }
    $view.Types[$a] = Get-DeviceType $a
}
foreach ($a in $script:IssuedByAsset.Keys) { $view.Holders[$a] = $script:IssuedByAsset[$a].StudentId }
foreach ($a in $script:FlaggedAssets.Keys) { $view.Flags[$a] = $script:FlaggedAssets[$a] }
foreach ($a in $script:LoanByAsset.Keys) { $l = Get-DeviceLoan $a; $view.Loans[$a] = "$($l.StudentId)|$($l.DueUtc)" }
foreach ($a in $script:LoanerPool.Keys) { $view.Loaners[$a] = "$($script:LoanerPool[$a].School)".Trim() }
foreach ($a in $script:MissingByAsset.Keys) { $view.Missing[$a] = 'missing' }
foreach ($a in $script:CartByAsset.Keys) { $c = Get-DeviceCart $a; if ($c) { $view.Carts[$a] = "$($c.Cart.Id)|$($c.Slot)" } }
foreach ($r in @(Get-Repairs -All)) { $view.Repairs[$r.Id] = "$($r.AssetId)|$($r.State)|$($r.Ticket)|$($r.Problem)|$($r.Loaner)|$($r.LoanerBack)|$($r.Warranty)|$($r.Open)" }
foreach ($k in $script:Roster.Keys) { $i = $script:RosterInfo[$k]; $view.Students[$k] = "$($script:Roster[$k])|$($i.Grade)|$($i.Homeroom)|$($i.Email)|$($i.Ou)" }
foreach ($k in $script:Staff.Keys) { $view.Staff[$k] = "$($script:Staff[$k].Name)|$($script:Staff[$k].Role)" }
$n = Get-NoDeviceMarks; foreach ($k in $n.Keys) { $view.NoDevice[$k] = $n[$k].Reason }
foreach ($k in @($script:Carts.Keys)) { $c = $script:Carts[$k]; $view.CartList[$k] = "$($c.Name)|$($c.School)|$($c.Ou)|$($c.Slots)" }
$i = 0; foreach ($x in $script:Pool) { $i++; $view.Pool[$x] = "$i" }
if ($script:NextId) { $view.Next['next'] = "$($script:NextId)" }
foreach ($k in $script:OldByAsset.Keys) { $view.Old[$k] = 'asset' }; foreach ($k in $script:OldBySerial.Keys) { $view.Old["serial $k"] = 'serial' }
foreach ($e in $script:FollowUpEntries) { $view.FollowUps["$($e.AssetId)|$($e.Serial)"] = '' }
$g = Get-GooglePending; foreach ($k in $g.Keys) { $view.Google[$k] = '' }; $g = Get-SolarWindsPending; foreach ($k in $g.Keys) { $view.SolarWinds[$k] = '' }
[IO.File]::WriteAllText($Out, ($view | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding $false))
