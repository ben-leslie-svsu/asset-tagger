# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# 49-Email.ps1 and 50-Missing.ps1: email settings, Gmail sends (faked: nothing
# leaves the PC), ready for pickup, overdue loaners, missing devices, lost.
# Sandbox records; made-up addresses (example.test); no names printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Email ==="
$live = Join-Path $script:AppRoot 'data-full'
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv') { if (Test-Path -LiteralPath "$live\$n") { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force } }
Initialize-Data; Initialize-Students
$cfg['StudentEmailDomain'] = 'students.example.test'
$dir = Split-Path -Parent $script:AssignPath
Set-Content -LiteralPath (Join-Path $dir 'client_secret_test.json') -Value '{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test-secret","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","redirect_uris":["http://localhost"]}}' -Encoding UTF8
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@example.test' -Scope 'openid email https://www.googleapis.com/auth/gmail.send'
$script:GoogleAccess = @{ Token = 'AT'; Expires = [DateTime]::UtcNow.AddHours(1) }
$script:OperatorName = 'tech@example.test'
$script:Mail = New-Object System.Collections.ArrayList
$script:StatusCalls = New-Object System.Collections.ArrayList
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    if ($Uri -like '*gmail.googleapis.com*') {
        $b = "$($Body.raw)".Replace('-', '+').Replace('_', '/'); while ($b.Length % 4) { $b += '=' }
        $m = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b))
        $to = ([regex]::Match($m, '(?m)^To: (.*)\r$')).Groups[1].Value
        $sub = ([regex]::Match($m, '(?m)^Subject: (.*)\r$')).Groups[1].Value
        $parts = $m -split "`r`n`r`n", 2
        $b64 = $parts[1] -replace '\s', ''
        $body = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
        [void]$script:Mail.Add(@{ To = $to; Subject = $sub; Body = $body })
        return [pscustomobject]@{ id = 'm1' }
    }
    throw "unexpected call $Method $Uri"
}
function Invoke-GoogleStatusChange { param($Targets, [string]$Action); [void]$script:StatusCalls.Add("$Action"); return @{ Results = @(@{ Result = 'done'; Text = '' }) } }
function Mails([string]$Like) { @($script:Mail | Where-Object { $_.Subject -like $Like }) }

# Settings: defaults, then saved and read back.
$s0 = Get-EmailSettings
XCheck 'defaults: all on; days 0, 0, 1, 1, 3' ($s0.ReadyPickup.On -and $s0.OverdueSummary.On -and $s0.OverdueStudent.On -and $s0.MissingDevice.On -and $s0.MissingToLost.On -and $s0.ReadyPickup.Days -eq 0 -and $s0.OverdueStudent.Days -eq 1 -and $s0.MissingDevice.Days -eq 1 -and $s0.MissingToLost.Days -eq 3)
$s0.OfficeEmail = 'office@example.test'; $s0.OverdueStudent.On = $false; $s0.MissingDevice.Days = 0
Save-EmailSettings $s0
$s1 = Get-EmailSettings
XCheck 'saved and read back (one set for the building)' ($s1.OfficeEmail -eq 'office@example.test' -and -not $s1.OverdueStudent.On -and $s1.MissingDevice.Days -eq 0)
XCheck 'shared through the Sheet' ((Get-SheetListFiles).Contains('email-settings') -and (Get-SheetLogFiles).Contains('missing'))
$cfg['StationMode'] = 'Office'
XCheck 'an Office station never sends' ((Invoke-EmailRound) -eq 0 -and $script:Mail.Count -eq 0)
$cfg['StationMode'] = 'Full'

# Ready for pickup: student and office, once.
$ids = @($script:IssuedByAsset.Keys | Sort-Object | Select-Object -First 3)
$A = [string]$script:IssuedByAsset[$ids[0]].StudentId
$null = Start-Repair -AssetId $ids[0] -Problem 'test' -StudentId $A
$rep = Get-OpenRepair $ids[0]
$null = Complete-Repair -RepairId $rep.Id -Outcome 'Repaired' -Then 'Hold'
$null = Invoke-EmailRound; $null = Invoke-EmailRound
$rp = @(Mails "Your Chromebook $($ids[0]) is repaired"); $ro = @(Mails "Repaired: $($ids[0]) *")
XCheck 'ready for pickup: the student once, the office once' ($rp.Count -eq 1 -and $rp[0].To -eq (Get-StudentEmail $A) -and $ro.Count -eq 1 -and $ro[0].To -eq 'office@example.test') "$($rp.Count) $($ro.Count)"
XCheck '  the student''s email names only the device' ($rp[0].Body -like "*$($ids[0])*" -and $rp[0].Body -notlike "*$A*")

# Overdue: the lender and the tech get a summary; the student reminder is off.
$L = @($script:AssignedById.Keys | Where-Object { -not $script:IssuedByAsset.ContainsKey($_) -and -not (Get-DeviceCondition $_) } | Sort-Object | Select-Object -First 1)[0]
$null = Add-LoanerToPool -AssetId $L -NoGoogle
$B = [string]$script:IssuedByAsset[$ids[1]].StudentId
$script:OperatorName = 'office-user@example.test'
$null = Invoke-Lend -AssetId $L -StudentId $B
$null = Set-LoanDue -AssetId $L -Due ((Get-Date).AddMinutes(-5))
$script:OperatorName = 'tech@example.test'
$script:Mail.Clear(); $null = Invoke-EmailRound
$ov = Mails '*overdue loaner*'
XCheck 'overdue: summary to the lender and to the tech' ($ov.Count -eq 2 -and (@($ov | ForEach-Object { $_.To } | Sort-Object) -join ',') -eq 'office-user@example.test,tech@example.test' -and $ov[0].Body -like "*$L*") (@($ov | ForEach-Object { $_.To }) -join ',')
XCheck '  student reminder switched off: none' (@(Mails 'Please return*').Count -eq 0)
$s1.OverdueStudent.On = $true; $s1.OverdueStudent.Days = 0; Save-EmailSettings $s1
$script:Mail.Clear(); $null = Invoke-EmailRound; $null = Invoke-EmailRound
$st = @(Mails "Please return loaner Chromebook $L")
XCheck '  switched on: the student, once a day; summary not sent twice' ($st.Count -eq 1 -and $st[0].To -eq (Get-StudentEmail $B) -and @(Mails '*overdue loaner*').Count -eq 0) "$($st.Count)"
$null = Invoke-LoanReturn -AssetId $L

# Missing: stays with the student; the last user (not the student) and the office are emailed.
$M = $ids[2]; $C = [string]$script:IssuedByAsset[$M].StudentId
$r = Set-DeviceMissing -AssetId $M -Note 'test'
XCheck 'missing: still with its student, nothing disabled' ($script:IssuedByAsset.ContainsKey($M) -and (Get-DeviceMissing $M) -and $script:StatusCalls.Count -eq 0 -and $r.Main -eq "MISSING $M")
function Get-GoogleCopyBySerial([string]$Serial) { return [pscustomobject]@{ LastUser = $script:FakeLastUser } }
$script:FakeLastUser = Get-StudentEmail $C
$script:Mail.Clear(); $null = Invoke-EmailRound
XCheck '  last user is its own student: only the office copy' (@(Mails "Chromebook $M is missing").Count -eq 0 -and @(Mails "Missing Chromebook $M").Count -eq 1) (@($script:Mail | ForEach-Object { "$($_.To): $($_.Subject)" }) -join '; ')
$null = Clear-DeviceMissing -AssetId $M; $null = Set-DeviceMissing -AssetId $M
$script:FakeLastUser = 'someone-else@students.example.test'
$script:Mail.Clear(); $null = Invoke-EmailRound
$mu = @(Mails "Chromebook $M is missing")
XCheck '  last user is someone else: they are emailed, without the student''s name' ($mu.Count -eq 1 -and $mu[0].To -eq 'someone-else@students.example.test' -and $mu[0].Body -notlike "*$C*" -and $mu[0].Body -notlike "*$($script:Roster[$C])*") (@($script:Mail | ForEach-Object { "$($_.To): $($_.Subject)" }) -join '; ')
XCheck '  never to the assigned student' (-not @($script:Mail | Where-Object { $_.To -eq (Get-StudentEmail $C) }).Count)
Set-ScanMode 'CheckIn' -Quiet
$sv = (Get-Item -LiteralPath $script:IssuePath).Length
Invoke-Scan $M
XCheck 'scanned: found' (-not (Get-DeviceMissing $M))

# Missing to lost: IT's station asks; lost is disabled in Google.
$M2 = @($script:IssuedByAsset.Keys | Sort-Object | Select-Object -Skip 5 -First 1)[0]
$null = Set-DeviceMissing -AssetId $M2
$script:MissingByAsset[$M2].At = [DateTime]::UtcNow.AddDays(-4).ToString('yyyy-MM-ddTHH:mm:ssZ')
Set-ScanMode 'HandOut' -Quiet; $script:MissingPromptShown = $null; Show-MissingLostPrompt
XCheck 'missing 3+ days: IT is asked whether it is lost' ($lblStatus.Text -like 'MISSING 3+ DAYS*' -and $lblStatusSub.Text -like "*$M2*") $lblStatus.Text
function Test-StolenCanDisable([string]$AssetId) { return $true }
$lr = Invoke-StolenReport -AssetId $M2 -Note 'lost by the student' -Kind 'Lost'
XCheck 'marked lost: disabled in Google, no longer missing' ($script:StatusCalls -contains 'Disable' -and -not (Get-DeviceMissing $M2) -and $lr.Sub -like '*Disabled in Google*') $lr.Sub

# The loaner desk: Skip (no device) marks the student's own device missing.
$cfg['StationMode'] = 'Office'
$D = @($script:IssuedByAsset.Keys | Where-Object { -not (Get-DeviceMissing $_) } | Sort-Object | Select-Object -Skip 8 -First 1)[0]
$E = [string]$script:IssuedByAsset[$D].StudentId
$cfg['StationMode'] = 'Full'; $L2 = $L; $cfg['StationMode'] = 'Office'
Invoke-Scan $E; Invoke-Scan $L2
Complete-OfficeLoan -NoDevice
XCheck 'loaner desk Skip: their device is marked missing' ([bool](Get-DeviceMissing $D)) "$($lblStatus.Text)"
Initialize-Missing
XCheck '  kept after a reload' ([bool](Get-DeviceMissing $D))
$cfg['StationMode'] = 'Full'
Write-Host "Email: $script:XPass passed, $script:XFail failed"
