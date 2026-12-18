# Emails, sent through the Gmail API as the tech signed in on IT's station
# (one sender per building, so nobody gets two). Office stations never send.
#
#   email-settings.csv  Setting,Value - one set per building, shared whole
#                       through the building's Sheet (either station edits it)
#   email-log.csv       Type,Key,To,TimestampUtc - this station's sent mail,
#                       so a message isn't sent twice (local, not shared)
#
# Each type has On and Days (how long after it applies before mail starts):
#   ReadyPickup     the repair is marked ready (Hold): the student and the office
#   OverdueSummary  daily: each lender their overdue loaners; the tech all of them
#   OverdueStudent  daily: the student who has an overdue loaner
#   MissingDevice   every 2 days: the last user (not the assigned student), office copy
#   MissingToLost   the tech station asks whether a missing device is lost
# Student mail names only the device. Staff mail may name the student.

$script:EmailSettingsPath = Join-Path (Split-Path -Parent $script:AssignPath) 'email-settings.csv'
$script:EmailLogPath = Join-Path (Split-Path -Parent $script:AssignPath) 'email-log.csv'
$script:GmailScope = 'https://www.googleapis.com/auth/gmail.send'
$script:EmailTypes = [ordered]@{
    ReadyPickup    = @{ Name = 'Ready for pickup (student and front office)'; On = $true; Days = 0 }
    OverdueSummary = @{ Name = 'Overdue loaners (who lent them, and IT)'; On = $true; Days = 0 }
    OverdueStudent = @{ Name = 'Overdue loaner reminder (the student)'; On = $true; Days = 1 }
    MissingDevice  = @{ Name = 'Missing device (its last user, office copy)'; On = $true; Days = 1 }
    MissingToLost  = @{ Name = 'Ask whether a missing device is lost'; On = $true; Days = 3 }
}

function Get-EmailSettings {
    # @{ <type> = @{ On; Days }; OfficeEmail = '' } - the defaults, then the file.
    $o = @{ OfficeEmail = '' }
    foreach ($k in $script:EmailTypes.Keys) { $o[$k] = @{ On = [bool]$script:EmailTypes[$k].On; Days = [int]$script:EmailTypes[$k].Days } }
    if ([IO.File]::Exists($script:EmailSettingsPath)) {
        foreach ($r in @(Import-CsvFile $script:EmailSettingsPath)) {
            $n = "$($r.Setting)"; $v = "$($r.Value)".Trim()
            if ($n -eq 'OfficeEmail') { $o.OfficeEmail = $v; continue }
            $m = [regex]::Match($n, '^(\w+)\.(On|Days)$')
            if (-not $m.Success -or -not $o.ContainsKey($m.Groups[1].Value)) { continue }
            $t = $o[$m.Groups[1].Value]
            if ($m.Groups[2].Value -eq 'On') { $t.On = ($v -in 'true', 'yes', '1', 'on') }
            else { $d = 0; if ([int]::TryParse($v, [ref]$d) -and $d -ge 0 -and $d -le 60) { $t.Days = $d } }
        }
    }
    return $o
}

function Save-EmailSettings($Settings) {
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('Setting,Value')
    [void]$lines.Add("OfficeEmail,$(ConvertTo-CsvField "$($Settings.OfficeEmail)".Trim())")
    foreach ($k in $script:EmailTypes.Keys) {
        [void]$lines.Add("$k.On,$(if ($Settings[$k].On) { 'true' } else { 'false' })")
        [void]$lines.Add("$k.Days,$([int]$Settings[$k].Days)")
    }
    Write-TextFileAtomic -Path $script:EmailSettingsPath -Lines @($lines)
}

function Test-GmailScope {
    $s = Read-GoogleSignIn
    return [bool]($s -and (" $($s.Scope) " -match 'gmail\.send'))
}

function Test-EmailSender {
    # The station that sends: IT's (not Office), signed in, allowed to send.
    return (-not (Test-OfficeMode) -and [bool](Read-GoogleSignIn) -and (Test-GmailScope))
}

function Get-StudentEmail([string]$StudentId) {
    $i = Get-StudentInfo $StudentId
    if ($i -and "$($i.Email)" -match '@') { return "$($i.Email)".Trim() }
    $dom = ''; try { $dom = Get-StudentEmailDomain } catch { }
    if ($dom -and $StudentId) { return "$StudentId@$dom" }
    return ''
}

function ConvertTo-MimeHeader([string]$Text) {
    if ($Text -match '^[\x20-\x7E]*$') { return $Text }
    return "=?UTF-8?B?$([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Text)))?="
}

function Send-AtsEmail {
    # One plain-text message through Gmail, from the signed-in account.
    param([string[]]$To, [string]$Subject, [string]$Body)
    $to = @($To | Where-Object { "$_" -match '^[^@\s]+@[^@\s]+$' } | Select-Object -Unique)
    if (-not $to.Count) { return $false }
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Body)) -replace '(.{76})', "`$1`r`n"
    $mime = "To: $($to -join ', ')`r`nSubject: $(ConvertTo-MimeHeader $Subject)`r`nMIME-Version: 1.0`r`nContent-Type: text/plain; charset=UTF-8`r`nContent-Transfer-Encoding: base64`r`n`r`n$b64"
    $raw = ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes($mime))
    $null = Invoke-GoogleRequest -Method 'Post' -Uri 'https://gmail.googleapis.com/gmail/v1/users/me/messages/send' -Body @{ raw = $raw } -Token (Get-GoogleAccessToken) -Json
    return $true
}

function Test-EmailSent([string]$Type, [string]$Key) {
    if (-not [IO.File]::Exists($script:EmailLogPath)) { return $false }
    return [bool](@(Import-CsvFile $script:EmailLogPath | Where-Object { $_.Type -eq $Type -and $_.Key -eq $Key }).Count)
}

function Add-EmailSent([string]$Type, [string]$Key, [string[]]$To) {
    if (-not [IO.File]::Exists($script:EmailLogPath)) { Set-Content -LiteralPath $script:EmailLogPath -Value 'Type,Key,To,TimestampUtc' -Encoding UTF8 }
    Add-LogLines $script:EmailLogPath @(((@($Type, $Key, (@($To) -join ' '), [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')) | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
}

function Send-EmailOnce([string]$Type, [string]$Key, [string[]]$To, [string]$Subject, [string]$Body) {
    # Sent once per Type and Key (a repair, a loan on a day). $true when sent now.
    if (Test-EmailSent $Type $Key) { return $false }
    if (-not (Send-AtsEmail -To $To -Subject $Subject -Body $Body)) { return $false }
    Add-EmailSent $Type $Key $To
    return $true
}

function Get-EmailAge([string]$Utc) {
    # Whole days since a UTC time, or -1.
    $d = ConvertFrom-LoanerUtc $Utc
    if ($null -eq $d) { return -1 }
    return [int][Math]::Floor(((Get-Date) - $d).TotalDays)
}

function Invoke-EmailRound {
    <#
        Sends what is due now. Runs from the Sheet timer on IT's station; each
        message is sent once (email-log.csv). Returns how many were sent.
    #>
    if (-not (Test-EmailSender)) { return 0 }
    $set = Get-EmailSettings
    $sent = 0
    $day = (Get-Date).ToString('yyyy-MM-dd')
    $office = "$($set.OfficeEmail)".Trim()
    # Ready for pickup: the student and the office, once per repair.
    if ($set.ReadyPickup.On -and ${function:Get-Repairs}) {
        foreach ($r in @(Get-Repairs | Where-Object { $_.Open -and $_.State -eq 'Ready' -and $_.StudentId })) {
            if ((Get-EmailAge "$($r.ReadyAt)") -lt $set.ReadyPickup.Days) { continue }
            $stu = Get-StudentEmail $r.StudentId
            if ($stu -and (Send-EmailOnce 'ReadyPickup' "$($r.Id)|student" @($stu) "Your Chromebook $($r.AssetId) is repaired" "Your Chromebook $($r.AssetId) has been repaired. Pick it up at the front office, and bring the loaner you were given (if you have one).")) { $sent++ }
            $nm = if ($script:Roster.ContainsKey($r.StudentId)) { "$($script:Roster[$r.StudentId]) ($($r.StudentId))" } else { $r.StudentId }
            if ($office -and (Send-EmailOnce 'ReadyPickup' "$($r.Id)|office" @($office) "Repaired: $($r.AssetId) for $nm" "$($r.AssetId) has been repaired and is ready for $nm. When you hand it to them, scan it at the loaner desk, then scan their loaner back in.")) { $sent++ }
        }
    }
    $over = @($script:LoanByAsset.Values | Where-Object { Test-LoanOverdue $_ })
    # The student: one reminder a day per loan.
    if ($set.OverdueStudent.On) {
        foreach ($l in $over) {
            if ((Get-EmailAge "$($l.DueUtc)") -lt $set.OverdueStudent.Days) { continue }
            $stu = Get-StudentEmail $l.StudentId
            if ($stu -and (Send-EmailOnce 'OverdueStudent' "$($l.LoanId)|$day" @($stu) "Please return loaner Chromebook $($l.AssetId)" "The loaner Chromebook $($l.AssetId) you were given is overdue. Please bring it back to the front office today.")) { $sent++ }
        }
    }
    # The summary: each lender their own; the tech (this sender) all of them.
    if ($set.OverdueSummary.On) {
        $due = @($over | Where-Object { (Get-EmailAge "$($_.DueUtc)") -ge $set.OverdueSummary.Days })
        if ($due.Count) {
            $to = @{}
            foreach ($l in $due) {
                foreach ($w in @("$($l.By)", "$($l.DueBy)") | Where-Object { $_ -match '@' } | Select-Object -Unique) { if (-not $to.ContainsKey($w)) { $to[$w] = @() }; $to[$w] += $l }
            }
            $me = "$($script:OperatorName)"
            if ($me -match '@') { $to[$me] = $due }
            foreach ($w in $to.Keys) {
                $ls = @($to[$w] | Sort-Object AssetId -Unique)
                $lines = @($ls | ForEach-Object { "  $($_.AssetId)  $($_.Name) ($($_.StudentId)), $(Format-LoanDue $_)" })
                if (Send-EmailOnce 'OverdueSummary' "$w|$day" @($w) "$($ls.Count) overdue loaner$(if ($ls.Count -ne 1) { 's' })" "Overdue loaner Chromebooks:`r`n$($lines -join "`r`n")`r`n`r`nScan each one back in at the loaner desk when it comes back.") { $sent++ }
            }
        }
    }
    if (${function:Invoke-MissingEmails}) { $sent += [int](Invoke-MissingEmails $set) }
    return $sent
}

# ---------------------------------------------------------------- settings tab
function Add-EmailSettingsTab($Tabs) {
    # Station settings > Email: one set for the building (shared through the Sheet).
    $p = New-Object System.Windows.Forms.TabPage 'Email'
    $p.UseVisualStyleBackColor = $true
    [void]$Tabs.TabPages.Add($p)
    $set = Get-EmailSettings
    $u = @{ Page = $p; Rows = @{} }
    $null = Add-DialogControl $p 'Label' '' 'For the whole building: shared with the other stations through the Sheet. IT''s station sends them, as whoever is signed in there.' 12 12 520 36
    $null = Add-DialogControl $p 'Label' '' 'Front office email:' 12 56 120 22
    $u.Office = Add-DialogControl $p 'TextBox' 'txtOfficeEmail' $set.OfficeEmail 136 52 300 24
    $null = Add-DialogControl $p 'Label' '' 'Starts after (days)' 400 88 130 20
    $y = 112
    foreach ($k in $script:EmailTypes.Keys) {
        $c = Add-DialogControl $p 'CheckBox' "chkEmail$k" $script:EmailTypes[$k].Name 12 $y 380 24
        $c.Checked = [bool]$set[$k].On
        $n = Add-DialogControl $p 'NumericUpDown' "numEmail$k" '' 410 $y 60 24
        $n.Minimum = 0; $n.Maximum = 60; $n.Value = [int]$set[$k].Days
        $u.Rows[$k] = @{ On = $c; Days = $n }
        $y += 32
    }
    $u.Note = Add-DialogControl $p 'Label' 'lblEmailNote' '' 12 ($y + 6) 520 40
    $u.Note.Text = if (Test-OfficeMode) { 'IT''s station sends these.' } elseif (Test-GmailScope) { 'This station sends them.' } else { 'To send them, sign out of Google and sign in again, and allow sending email.' }
    return $u
}

function Save-EmailSettingsTab($u) {
    # '' when saved, or why not.
    $o = "$($u.Office.Text)".Trim()
    if ($o -and $o -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { return "The front office email doesn't look like an email address." }
    $set = Get-EmailSettings
    $set.OfficeEmail = $o
    foreach ($k in $script:EmailTypes.Keys) { $set[$k].On = [bool]$u.Rows[$k].On.Checked; $set[$k].Days = [int]$u.Rows[$k].Days.Value }
    Save-EmailSettings $set
    return ''
}
