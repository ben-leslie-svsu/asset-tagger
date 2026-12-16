# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Manage > Device > Status...: the station's own status for the device looked
# up, with the right-click menu's choices and rules. The windows those choices
# open are replaced here. Sandbox data, made-up student; DryRun is on.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Manage > Device > Status ==="

$base = [string]@($script:Roster.Keys | Sort-Object | Select-Object -First 1)[0]
$sid = if ($base -match '^\d+$') { '2' * $base.Length } else { "$($base)ZZ2" }
$script:Roster[$sid] = 'Pell Archwright'
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($_)) } | Select-Object -First 2)
$a1, $a2 = $free
# The windows the choices open: answered here.
function Request-DeviceCondition { param($Owner, [string]$AssetId, [string]$Status) $r = Set-DeviceCondition -AssetId $AssetId -Status $Status -Note 'test'; Set-Status $r.Main $r.Sub $r.Kind; return $true }
$script:StolenCalls = 0
function Start-StolenFlow { param([string]$AssetId, $Owner) $script:StolenCalls++; $r = Set-DeviceCondition -AssetId $AssetId -Status 'Stolen' -Note 'Lost: test'; Set-Status $r.Main $r.Sub $r.Kind; return $true }
function XMenu($u) { & $u.DoDevStatusMenu; $m = @{}; foreach ($i in $u.StatusMenu.Items) { $m[[string]$i.Tag] = $i }; return $m }

$keep = $script:ManUi
$u = Show-ManagePopup -Kind 'Device' -Value $a1 -Owner $form -Test
try {
    XCheck 'the Status... button, next to Log maintenance' ($u.Form.Controls.Find('btnDevStatus', $true).Count -eq 1)
    $m = XMenu $u
    XCheck 'a spare: the six choices (with Make it a loaner); Back in service greyed' ($m.Count -eq 6 -and $m['Loaner'].Enabled -and $m['Repair'].Enabled -and $m['Stolen'].Enabled -and $m['Broken'].Enabled -and $m['Decommissioned'].Enabled -and -not $m['Spare'].Enabled) "$($m.Keys -join ',')"
    $m['Broken'].PerformClick()
    XCheck 'Mark broken...: done, and the panels say so' ((Get-DeviceCondition $a1).Status -eq 'Broken' -and $u.DevResult.Text -like "BROKEN $a1*" -and $u.Station.Text -like '*Broken*') $u.DevResult.Text
    $m = XMenu $u
    XCheck '  now: Back in service on, Mark broken greyed' ($m['Spare'].Enabled -and -not $m['Broken'].Enabled)
    $m['Spare'].PerformClick()
    XCheck 'Back in service: a spare again' ($null -eq (Get-DeviceCondition $a1) -or (Get-DeviceCondition $a1).Status -eq 'Spare') "$((Get-DeviceCondition $a1).Status)"
    $m = XMenu $u
    $m['Stolen'].PerformClick()
    XCheck 'Mark lost or stolen...: its window, then marked' ($script:StolenCalls -eq 1 -and (Get-DeviceCondition $a1).Status -eq 'Stolen')
    $m = XMenu $u
    XCheck '  now: Recovered...; Back in service greyed' ($m['Stolen'].Text -eq 'Recovered (was lost or stolen)...' -and -not $m['Spare'].Enabled)

    Write-Host "`n--- handed out"
    $null = Invoke-Issue -Plan (Get-IssuePlan -StudentId $sid -Device $a2)
    Show-ManageTarget $u 'Device' $a2
    $m = XMenu $u
    XCheck 'broken and decommission: check it in first' (-not $m['Broken'].Enabled -and $m['Broken'].Text -like '*(check it in first)' -and -not $m['Decommissioned'].Enabled)
    XCheck '  lost or stolen still offered (it checks it in first)' ($m['Stolen'].Enabled -and $m['Stolen'].Text -like '*(checks it in first)')

    Write-Host "`n--- not tagged here"
    $c = @(Get-DeviceStatusChoices 'NOTAGZZ999')
    XCheck 'one greyed line' ($c.Count -eq 1 -and -not $c[0].Enabled) "$($c.Count)"
    XCheck 'Invoke-DeviceStatusChoice: an unknown choice changes nothing' (-not (Invoke-DeviceStatusChoice -AssetId $a2 -Key 'Nope'))
} finally { $u.Form.Dispose(); $script:ManUi = $keep }
Write-Host "$script:XPass passed, $script:XFail failed"
