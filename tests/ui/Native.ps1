# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# The compiled helpers (02b-Native.ps1): the CSV reader gives what Import-Csv
# gives, the Google index matches the PowerShell one, and web calls made on
# the background runspace come back as inline ones do. The web calls go to a
# throwaway server on 127.0.0.1 started here; nothing leaves this PC.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
Write-Host "`n=== Compiled helpers ==="

XCheck 'helpers compiled and loaded' ([bool]$script:NativeReady)
$nd = Join-Path $script:AppRoot 'lib\.native'
XCheck 'compiled copy kept in lib\.native' (@(Get-ChildItem -LiteralPath $nd -Filter 'AtsNative-*.dll' -ErrorAction SilentlyContinue).Count -ge 1)

# ---- CSV: same rows and values as Import-Csv
$script:NtDir = Join-Path $env:TEMP ("ats-native-" + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $script:NtDir
function XCsvSame([string]$name, [string]$text, [string[]]$cols) {
    $p = Join-Path $script:NtDir "$name.csv"
    [IO.File]::WriteAllText($p, $text, (New-Object Text.UTF8Encoding($false)))
    $want = @(Import-Csv -LiteralPath $p)
    $got = @([AssetTagger.Native.Csv]::ReadTable($p, [string[]]$cols))
    $ok = ($want.Count -eq $got.Count); $why = "rows $($got.Count) vs $($want.Count)"
    if ($ok) {
        for ($i = 0; $i -lt $want.Count; $i++) {
            foreach ($c in $cols) {
                $w = "$($want[$i].$c)"; $g = "$($got[$i][$c])"
                if ($w -ne $g) { $ok = $false; $why = "row $i $c [$g] vs [$w]"; break }
            }
            if (-not $ok) { break }
        }
    }
    XCheck "CSV same as Import-Csv: $name" $ok $why
}
$bom = [string][char]0xFEFF
XCsvSame 'plain' "Serial,AssetID,Status`r`nS1,10001,ACTIVE`r`nS2,10002,DISABLED`r`n" @('Serial', 'AssetID', 'Status')
XCsvSame 'bom and LF' "$($bom)Serial,AssetID`nS1,10001`nS2,10002`n" @('Serial', 'AssetID')
XCsvSame 'quotes, commas, doubled quotes' "Serial,Notes`r`n""S 1"",""a, b""`r`nS2,""say """"hi""""""`r`n" @('Serial', 'Notes')
XCsvSame 'line break inside quotes' "Serial,Notes`r`nS1,""one`r`ntwo""`r`nS2,x`r`n" @('Serial', 'Notes')
XCsvSame 'blank lines and short rows' "Serial,AssetID,Status`r`nS1,10001,ACTIVE`r`n`r`nS2`r`nS3,,`r`n" @('Serial', 'AssetID', 'Status')
XCsvSame 'header only' "Serial,AssetID`r`n" @('Serial', 'AssetID')
XCsvSame 'no newline at end' "Serial,AssetID`r`nS1,10001" @('Serial', 'AssetID')
XCsvSame 'spaces at the ends' "Serial,AssetID`r`n S1 , 10001 `r`n" @('Serial', 'AssetID')
XCsvSame 'tabs and spaces before quotes' "Serial,AssetID,Notes`r`n`tS1,  ""10001"",`t x`r`n" @('Serial', 'AssetID', 'Notes')
$p = Join-Path $script:NtDir 'missing.csv'
[IO.File]::WriteAllText($p, "Serial`r`nS1`r`n")
$r = @([AssetTagger.Native.Csv]::ReadTable($p, [string[]]@('Serial', 'AssetID')))
XCheck 'a column the file lacks reads as empty' ($r.Count -eq 1 -and $r[0].Serial -eq 'S1' -and "$($r[0].AssetID)" -eq '') "$($r.Count)"
XCheck 'column names ignore case' ($r[0]['serial'] -eq 'S1')
$r = @(Read-CsvTable $p @('Serial'))
XCheck 'Read-CsvTable reads the file' ($r.Count -eq 1 -and $r[0].Serial -eq 'S1')

# ---- Import-CsvFile: the very objects Import-Csv makes
function XObj($o) { ($o.PSObject.Properties | ForEach-Object { "$($_.Name)=" + $(if ($null -eq $_.Value) { '<null>' } else { "[$($_.Value)]" }) }) -join ' ' }
function XObjSame([string]$name, [string]$text) {
    $p = Join-Path $script:NtDir "o-$name.csv"
    [IO.File]::WriteAllText($p, $text, (New-Object Text.UTF8Encoding($false)))
    $want = @(Import-Csv -LiteralPath $p -WarningAction SilentlyContinue | ForEach-Object { XObj $_ })
    $got = @(Import-CsvFile $p | ForEach-Object { XObj $_ })
    XCheck "objects same as Import-Csv: $name" (($want -join '|') -ceq ($got -join '|')) "[$($got -join '|')] vs [$($want -join '|')]"
}
XObjSame 'plain' "AssetID,Serial,Status`r`n10001,S1,Assigned`r`n10002,S2,Void`r`n"
XObjSame 'short and long rows' "A,B,C`r`n1`r`n1,2,3,4,5`r`n,,`r`n"
XObjSame 'blank header' "A,,C`r`n1,2,3`r`n"
XObjSame 'quotes and spaces' "A,B`r`n ""x, y"" ,  z `r`n""say hi"",`r`n"
XObjSame 'empty file' ""
XObjSame 'text after a closing quote' "A,B,C,D,E,F`r`n""ab""cd,""ab"" cd,""ab""  ,a""b""c,""ab"" ""cd"",""a,b"" z `r`n"
XObjSame 'quote at the very end' "A,B`r`n""ab""  `r`nx,""y`r`n"
$p = Join-Path $script:NtDir 'o-plain.csv'
$o = @(Import-CsvFile $p)
XCheck 'objects: PSCustomObject, sortable and groupable' ($o[0] -is [pscustomobject] -and @($o | Sort-Object Serial -Descending)[0].Serial -eq 'S2' -and @($o | Group-Object Status).Count -eq 2)
XCheck 'objects: a missing file reads as Import-Csv does (an error)' ($(try { $ErrorActionPreference = 'Stop'; $null = @(Import-CsvFile (Join-Path $script:NtDir 'none.csv')); $false } catch { $true } finally { $ErrorActionPreference = 'Continue' }))

# ---- Find-CsvRows: one device's rows
$p = Join-Path $script:NtDir 'log.csv'
[IO.File]::WriteAllText($p, "AssetID,Serial,Status`r`n10001,ab1,Assigned`r`n10002, AB1 ,Void`r`nms-10003,cd3,Assigned`r`n10001,zz9,Reprint`r`n,,`r`n", (New-Object Text.UTF8Encoding($false)))
function XRows($r) { (@($r) | ForEach-Object { "$($_.AssetID)/$($_.Serial)/$($_.Status)" }) -join '|' }
XCheck 'Find-CsvRows: by asset ID' ((XRows (Find-CsvRows $p '10001')) -eq '10001/ab1/Assigned|10001/zz9/Reprint') (XRows (Find-CsvRows $p '10001'))
XCheck '  by serial, trimmed, case ignored' ((XRows (Find-CsvRows $p '' 'Ab1 ')) -eq '10001/ab1/Assigned|10002/AB1 /Void') (XRows (Find-CsvRows $p '' 'Ab1 '))
XCheck '  either one' ((XRows (Find-CsvRows $p 'MS-10003' 'zz9')) -eq 'ms-10003/cd3/Assigned|10001/zz9/Reprint') (XRows (Find-CsvRows $p 'MS-10003' 'zz9'))
XCheck '  blank asks match nothing; missing file nothing' (-not @(Find-CsvRows $p '' '').Count -and -not @(Find-CsvRows (Join-Path $script:NtDir 'none.csv') '10001').Count)
$script:NativeReady = $false
$slow = XRows (Find-CsvRows $p 'MS-10003' 'ab1')
$slowObj = @(Import-CsvFile $p | ForEach-Object { XObj $_ }) -join '|'
$script:NativeReady = $true
XCheck '  without the helpers: the same rows' ($slow -eq (XRows (Find-CsvRows $p 'MS-10003' 'ab1'))) $slow
XCheck 'Import-CsvFile without the helpers: the same objects' ($slowObj -ceq (@(Import-CsvFile $p | ForEach-Object { XObj $_ }) -join '|'))

# ---- the Google index: same keys as the PowerShell build
$devs = @(
    @{ Serial = 'ab1'; AssetId = '20001'; Status = 'ACTIVE' },
    @{ Serial = ' AB2 '; AssetId = 'ms-20002'; Status = 'DISABLED' },
    @{ Serial = 'ab3'; AssetId = '20003'; Status = 'DEPROVISIONED' },
    @{ Serial = ''; AssetId = ''; Status = 'ACTIVE' }
)
$ix = [AssetTagger.Native.Index]::BuildGoogle([hashtable[]]$devs)
$bs = $ix[0]; $ba = $ix[1]
XCheck 'index by serial, upper case and trimmed' ($bs.ContainsKey('AB1') -and $bs.ContainsKey('AB2') -and $bs.ContainsKey('AB3') -and $bs.Count -eq 3) "$($bs.Keys -join ',')"
XCheck 'index by asset ID leaves out deprovisioned' ($ba.ContainsKey('20001') -and $ba.ContainsKey('MS-20002') -and -not $ba.ContainsKey('20003')) "$($ba.Keys -join ',')"
XCheck 'index entries are the device rows' ([object]::ReferenceEquals($bs['AB1'], $devs[0]))

# ---- web calls on the background runspace, against a server on 127.0.0.1
$tl = New-Object System.Net.Sockets.TcpListener ([Net.IPAddress]::Loopback), 0
$tl.Start()
$port = ([Net.IPEndPoint]$tl.LocalEndpoint).Port
$srv = [PowerShell]::Create()
[void]$srv.AddScript({
    param($tl)
    $seen = New-Object System.Collections.ArrayList
    while ($true) {
        try { $c = $tl.AcceptTcpClient() } catch { break }
        try {
            $st = $c.GetStream(); $st.ReadTimeout = 5000
            $buf = New-Object byte[] 65536; $got = 0; $head = ''
            do {
                $n = $st.Read($buf, $got, $buf.Length - $got); $got += $n
                $head = [Text.Encoding]::ASCII.GetString($buf, 0, $got)
            } while ($n -gt 0 -and $head.IndexOf("`r`n`r`n") -lt 0)
            $hEnd = $head.IndexOf("`r`n`r`n") + 4
            $len = 0; if ($head -match '(?im)^Content-Length:\s*(\d+)') { $len = [int]$Matches[1] }
            while ($got - $hEnd -lt $len) { $n = $st.Read($buf, $got, $buf.Length - $got); if ($n -le 0) { break }; $got += $n }
            $line = ($head -split "`r`n")[0]
            $body = [Text.Encoding]::UTF8.GetString($buf, $hEnd, [Math]::Max(0, $got - $hEnd))
            $auth = if ($head -match '(?im)^Authorization:\s*(.+)$') { $Matches[1].Trim() } else { '' }
            [void]$seen.Add("$line|$auth|$body")
            $path = ($line -split ' ')[1]
            $code = 200; $json = '{"name":"ok","list":[1,2,3]}'
            switch -Wildcard ($path) {
                '/array' { $json = '[{"x":1},{"x":2}]' }
                '/one' { $json = '[{"x":1}]' }
                '/echo' { $json = '{"got":' + $(if ($body) { $body } else { 'null' }) + '}' }
                '/bad' { $code = 400; $json = '{"error":{"code":400,"message":"Invalid thing"}}' }
                '/gone' { $code = 404; $json = '{"error":"not found"}' }
                '/seen' { $json = (ConvertTo-Json -InputObject @($seen) -Compress) }
            }
            $why = @{ 200 = 'OK'; 400 = 'Bad Request'; 404 = 'Not Found' }[$code]
            $b = [Text.Encoding]::UTF8.GetBytes($json)
            $h = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $code $why`r`nContent-Type: application/json; charset=utf-8`r`nContent-Length: $($b.Length)`r`nConnection: close`r`n`r`n")
            $st.Write($h, 0, $h.Length); $st.Write($b, 0, $b.Length); $st.Flush()
        } catch { } finally { $c.Close() }
    }
}).AddArgument($tl)
$srvAr = $srv.BeginInvoke()
$base = "http://127.0.0.1:$port"

$script:WebInline = $false
$w = Invoke-WebCall -Method Get -Uri "$base/obj" -Headers @{ Authorization = 'Bearer T1' } -TimeoutSec 10
XCheck 'background call: answer' ($w.Ok -and $w.Result.name -eq 'ok' -and @($w.Result.list).Count -eq 3) "$($w.Message)"
XCheck 'background call used the background runspace' ($null -ne $script:WebRunspace)
$w = Invoke-WebCall -Method Get -Uri "$base/array" -TimeoutSec 10
XCheck 'background call: a JSON list stays a list' ($w.Ok -and $w.Result -is [array] -and $w.Result.Count -eq 2) "$($w.Result.GetType().Name)"
$w = Invoke-WebCall -Method Post -Uri "$base/echo" -Body '{"a":5}' -ContentType 'application/json' -TimeoutSec 10
XCheck 'background call: a JSON body is sent' ($w.Ok -and $w.Result.got.a -eq 5) "$($w.Message)"
$w = Invoke-WebCall -Method Post -Uri "$base/bad" -Body '{}' -ContentType 'application/json' -TimeoutSec 10
XCheck 'background call: an error gives its code and text' (-not $w.Ok -and $w.Code -eq 400 -and "$($w.Details)" -match 'Invalid thing') "$($w.Code) $($w.Details)"
$w = Invoke-WebCall -Method Get -Uri "$base/gone" -TimeoutSec 10
XCheck 'background call: 404' (-not $w.Ok -and $w.Code -eq 404) "$($w.Code)"

$script:WebInline = $true
$w = Invoke-WebCall -Method Get -Uri "$base/array" -TimeoutSec 10
XCheck 'inline call: the same list' ($w.Ok -and $w.Result -is [array] -and $w.Result.Count -eq 2)
$w = Invoke-WebCall -Method Get -Uri "$base/bad" -TimeoutSec 10
XCheck 'inline call: the same error' (-not $w.Ok -and $w.Code -eq 400 -and "$($w.Details)" -match 'Invalid thing') "$($w.Code)"
$script:WebInline = $false

# Through the Google and Jamf request functions.
$script:GoogleAccess = @{ Token = 'AT-test'; Expires = [DateTime]::UtcNow.AddHours(1) }
$r = Invoke-GoogleRequest -Method Get -Uri "$base/one" -Token 'AT-test'
XCheck 'Google request: a one-item list stays a list' (@($r).Count -eq 1 -and $r -is [array]) "$($r.GetType().Name)"
$err = ''; try { $null = Invoke-GoogleRequest -Method Post -Uri "$base/bad" -Body @{ a = 1 } -Token 'AT-test' -Json } catch { $err = "$($_.Exception.Message)" }
XCheck 'Google request: an error throws with the reason' ($err -match 'Invalid thing') $err

# Jamf: a 404 on a Get is "not there", not an error.
$jr = $null; $jerr = ''
try { $jr = Invoke-JamfRequest -Method Get -Uri "$base/gone" -Token 'JT-test' } catch { $jerr = "$($_.Exception.Message)" }
XCheck 'Jamf request: 404 on a Get is nothing' ($null -eq $jr -and -not $jerr) $jerr

$w = Invoke-WebCall -Method Get -Uri "$base/seen" -TimeoutSec 10
$seen = @($w.Result)
XCheck 'server saw the calls, with the sign-in header' (@($seen | Where-Object { $_ -match '^GET /obj .*\|Bearer T1\|' }).Count -eq 1) "$($seen.Count)"
XCheck 'each call sent once (no retries)' (@($seen | Where-Object { $_ -match '^POST /bad ' }).Count -eq 2) "$(@($seen | Where-Object { $_ -match '^POST /bad ' }).Count)"

$w = Invoke-WebCall -Method Get -Uri "http://127.0.0.1:1/none" -TimeoutSec 5
XCheck 'no server: an error, code 0, no throw' (-not $w.Ok -and $w.Code -eq 0 -and $w.Message) "$($w.Message)"

# ---- the record check: the compiled one finds what the PowerShell one finds
function XProbs { param([switch]$Ps) if ($Ps) { @(Get-RecordProblemsPs) } else { @(Get-RecordProblems) } }
function XProbText($p) { ($p | ForEach-Object { "$($_.File)|$($_.Row)|$($_.Text)|$($_.Key)" }) -join "`n" }
XCheck 'record check: the compiled one is used' ([bool]('AssetTagger.Native.Records' -as [type]))
$both = XProbText (XProbs); $ps = XProbText (XProbs -Ps)
XCheck 'record check, these records: same problems, same order' ($both -eq $ps) "native $(@(XProbs).Count) vs ps $(@(XProbs -Ps).Count)"
$keepA = $script:AssignPath; $keepI = $script:IssuePath; $keepP = $script:Pool
try {
    $script:AssignPath = Join-Path $script:NtDir 'assignments.csv'; $script:IssuePath = Join-Path $script:NtDir 'issues.csv'
    $script:Pool = @('1001', '1002', '1003', '1004', 'x1')
    [IO.File]::WriteAllText($script:AssignPath, (@(
        'AssetID,Serial,Status,TimestampUtc,Operator,Notes',
        '"1001","AAA11111","Assigned","2026-12-01T10:00:00Z","op",""',
        '"1002","BBB22222","Void","2026-12-01T10:01:00Z","op",""',
        '"1003","CCC33333","Assigned","2026-12-01T10:02:00Z","op",""',
        '"1003","DDD44444","Assigned","2026-12-01T10:03:00Z","op",""',
        '',
        '"1004","AAA11111","Assigned","yesterday","op",""',
        '"1005","EEE55555","Assigned","2026-12-01T10:05:00Z","op","","extra"',
        '"1006","FFF66666","assigned","2026-12-01T10:06:00Z","op","Imported from old.csv"',
        '"1007","GGG7777","Lost","2026-12-01T10:07:00Z","op",""',
        '"1008","H"H","Assigned","2026-12-01T10:08:00Z","op",""',
        '"x1","ccc33333","ASSIGNED","2026-12-01T10:09:00Z","op",""',
        '"X1","CCC33333","Assigned","2026-12-01T10:10:00Z","op",""',
        '"1003","zzz","Void","2026-12-01T10:11:00Z","op",""',
        '"","III99999","Assigned","2026-12-01T10:12:00Z","op",""',
        '"2001","S1","Assigned","2026-12-01T10:13:00Z","op",""',
        '"2002","S2","Assigned","2026-12-01T10:13:00Z","op",""',
        '"2003","S3","Assigned","2026-12-01T10:13:00Z","op",""',
        '"2004","S4","Assigned","2026-12-01T10:13:00Z","op",""',
        '"2005","S5","Assigned","2026-12-01T10:13:00Z","op",""',
        '"2006","S6","Assigned","2026-12-01T10:13:00Z","op",""'
    ) -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding($true)))
    [IO.File]::WriteAllText($script:IssuePath, (@(
        'AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes',
        '"1001","AAA11111","S100","Ann Lee","Issued","2026-12-01T11:00:00Z","op",""',
        '"1001","AAA11111","S200","Bo Kim","Issued","2026-12-01T11:01:00Z","op",""',
        '"1002","BBB22222","S300","Cy Day","Returned","2026-12-01T11:02:00Z","op",""',
        '"1003","DDD44444","s200","Bo Kim","issued","2026-12-01T11:03:00Z","op",""',
        '"1002","BBB22222","S400","Di Fox","Issued","2026-12-01T11:04:00Z","op",""',
        '"2001","S1","S500","Ed Gray","Lent","not a time","op",""',
        '"2002","S2","S600","Flo Hu","Issued","bad","op"'
    ) -join "`r`n"), (New-Object Text.UTF8Encoding($false)))
    $n = XProbs; $p = XProbs -Ps
    XCheck 'record check, made-up bad logs: same problems, same order' ((XProbText $n) -eq (XProbText $p)) "native $($n.Count) vs ps $($p.Count)`n$(XProbText $n)`n---`n$(XProbText $p)"
    XCheck '  and there are plenty of them' ($n.Count -ge 15) "$($n.Count)"
    XCheck '  each one a Key, File, Row (a number) and Text' (@($n | Where-Object { $_.Key -and $_.File -and $_.Row -is [int] -and $_.Text }).Count -eq $n.Count)
    Remove-Item -LiteralPath $script:IssuePath
    $script:Pool = @()
    XCheck 'record check, no issues file and no asset list: same' ((XProbText (XProbs)) -eq (XProbText (XProbs -Ps)))
    [IO.File]::WriteAllText($script:AssignPath, 'Asset,Serial', (New-Object Text.UTF8Encoding($false)))
    XCheck 'record check, a header missing columns: same' ((XProbText (XProbs)) -eq (XProbText (XProbs -Ps)) -and @(XProbs).Count -eq 3)
}
finally { $script:AssignPath = $keepA; $script:IssuePath = $keepI; $script:Pool = $keepP }
$sw = [Diagnostics.Stopwatch]::StartNew(); $null = XProbs; $tn = $sw.ElapsedMilliseconds
$sw.Restart(); $null = XProbs -Ps; $tp = $sw.ElapsedMilliseconds
Write-Host "  (record check: compiled $tn ms, PowerShell $tp ms)"
$tl.Stop()
try { [void]$srvAr.AsyncWaitHandle.WaitOne(5000); $srv.Dispose() } catch { }
Remove-Item -LiteralPath $script:NtDir -Recurse -Force -ErrorAction SilentlyContinue

Write-Host "$script:XPass passed, $script:XFail failed"
