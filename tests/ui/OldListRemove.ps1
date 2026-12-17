# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Remove-OldListEntry (03-OldList.ps1): one imported asset ID that isn't a real
# device taken off the imported list; and Get-RecentUserName (17-Google.ps1):
# names beside Recent users. Made-up people (example.test) only.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== OldListRemove ==="

# ---- an asset ID an import left waiting (a typo on the sheet)
$typo = 'ZZTYPO1'
if (-not (Test-Path -LiteralPath $script:OldListPath)) {
    Set-Content -LiteralPath $script:OldListPath -Value 'AssetID,Serial,StudentID,StudentName,StudentText,Source,Row,ImportedUtc' -Encoding UTF8
}
Add-LogLines $script:OldListPath @("$typo,,,,Quillon Marbleworth,made-up.csv,7,2026-12-01T10:00:00Z", "ZZTYPO2,,,,,made-up.csv,8,2026-12-01T10:00:00Z")
Initialize-OldList
XCheck 'the typo is waiting on the imported list' ([bool](Get-OldAssetWaiting $typo))
$fu = @{ AssetId = $typo; Serial = ''; Student = 'Quillon Marbleworth'; Kind = 'link'; Needs = $true; Problem = 'no serial on the list'; Row = '7'; Source = 'made-up.csv'; ImportId = 'X' }
XCheck '  and has an open follow-up (Check import)' ($null -ne (Get-ImportFollowUpState $fu))
$before = @(Get-Content -LiteralPath $script:OldListPath).Count
$e = ''; try { $null = Remove-OldListEntry -AssetId $typo } catch { $e = "$($_.Exception.Message)" }
XCheck 'removed' (-not $e) $e
XCheck '  no longer waiting' (-not (Get-OldAssetWaiting $typo))
XCheck '  its follow-up drops off' ($null -eq (Get-ImportFollowUpState $fu))
XCheck '  the other entry still waits' ([bool](Get-OldAssetWaiting 'ZZTYPO2'))
$rows = @(Get-Content -LiteralPath $script:OldListPath)
XCheck '  one row added, nothing rewritten' ($rows.Count -eq $before + 1 -and $rows[-1] -like "*$typo*removed: by *not a real device*") $rows[-1]
XCheck '  not tagged, not handed out' (-not $script:AssignedById.ContainsKey($typo) -and -not ($script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($typo)))
Initialize-OldList
XCheck '  still removed after a reload' (-not (Get-OldAssetWaiting $typo))
$e = ''; try { $null = Remove-OldListEntry -AssetId $typo } catch { $e = "$($_.Exception.Message)" }
XCheck 'removing it again says it isn''t waiting' ($e -like "*isn't waiting*") $e
$e = ''; try { $null = Remove-OldListEntry -AssetId 'NOPE999' } catch { $e = "$($_.Exception.Message)" }
XCheck 'an ID never imported: refused' ($e -like "*isn't waiting*") $e
XCheck 'right-click menu has the item' ($miOldRemove -and $cmPool.Items.Contains($miOldRemove))
$null = Remove-OldListEntry -AssetId 'ZZTYPO2'

# ---- names beside Recent users (from this PC's lists only)
$wasR = $script:Roster; $wasI = $script:RosterInfo; $wasS = $script:Staff; $wasD = $cfg['StudentEmailDomain']
try {
    $script:Roster = @{ 'Q9001' = 'Quillon Marbleworth'; 'Z9002' = 'Zed Newperson' }
    $script:RosterInfo = @{ 'Q9001' = @{ Email = 'qmarble@example.test'; Grade = '9' } }
    $script:Staff = @{ 'odo@example.test' = @{ Name = 'Odo Pemberly'; Email = 'odo@example.test'; Role = ''; School = '' } }
    $cfg['StudentEmailDomain'] = 'students.example.test'
    XCheck 'name by the roster email' ((Get-RecentUserName 'QMarble@example.test') -eq 'Quillon Marbleworth') (Get-RecentUserName 'qmarble@example.test')
    XCheck 'name by the ID before @' ((Get-RecentUserName 'z9002@students.example.test') -eq 'Zed Newperson')
    XCheck 'an ID in another domain: no name' ((Get-RecentUserName 'z9002@elsewhere.test') -eq '')
    XCheck 'a roster email that differs: the ID alone is not trusted' ((Get-RecentUserName 'q9001@students.example.test') -eq '')
    XCheck 'staff: name and (staff)' ((Get-RecentUserName 'odo@example.test') -eq 'Odo Pemberly (staff)') (Get-RecentUserName 'odo@example.test')
    XCheck 'unknown account: no name' ((Get-RecentUserName 'made-up-9@example.org') -eq '')
    $users = @([pscustomobject]@{ Email = 'z9002@students.example.test'; Managed = $true }, [pscustomobject]@{ Email = ''; Managed = $false }, [pscustomobject]@{ Email = 'made-up-9@example.org'; Managed = $true })
    $tx = Format-RecentUsers -Users $users -Name 'X1 (S1)' -StudentMail 'z9002@students.example.test'
    XCheck 'text: the name beside the account, then the mark' ($tx -match '(?m)^\s+1\. z9002@students\.example\.test\s+Zed Newperson   <- handed out to this student\r?$') $tx
    XCheck '  personal and unknown accounts as before' ($tx -match '(?m)^\s+2\. \(personal account\)\r?$' -and $tx -match '(?m)^\s+3\. made-up-9@example\.org\r?$') $tx
} finally { $script:Roster = $wasR; $script:RosterInfo = $wasI; $script:Staff = $wasS; $cfg['StudentEmailDomain'] = $wasD }

Write-Host "OldListRemove: $script:XPass passed, $script:XFail failed"
