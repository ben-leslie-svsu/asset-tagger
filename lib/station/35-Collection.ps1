# Collection day: getting devices back from a group, with progress.
#
# Pick who is expected - grades, homerooms, everyone with a device, or the
# old devices still out (students holding two after a new hand-out, and
# devices a bulk swap marked Not collected) - and scan each device as it
# comes in, no student scan. A device handed out is checked in (with the
# reason picked, e.g. End of the school year); a Not collected one becomes a
# spare. The window counts what's back and what's left, by grade and
# homeroom, and Still out makes a page of who hasn't returned theirs, for
# teachers. Progress is worked out from the records each time, so a device
# checked in some other way counts too.
#
# data\collections\collection-<stamp>.json: the name, who is expected (the
# list fixed when it starts) and the reason; ...-scans.csv: each scan. Kept
# on this PC, with student IDs; not backed up (the check-ins themselves are,
# in issues.csv).

$script:CollectionsDir = Join-Path (Split-Path -Parent $script:IssuePath) 'collections'
$script:CollectionKinds = [ordered]@{
    Grade    = 'Grades'
    Homeroom = 'Homerooms'
    Old      = 'Old devices still out (students with two, and Not collected)'
    All      = 'Everyone with a device'
}

function Get-CollectionChoices([string]$Kind) {
    # What can be ticked for Grade or Homeroom (the roster's), else nothing.
    if ($Kind -in 'Grade', 'Homeroom') { return @(Get-AuditExpectedChoices $Kind) }
    return @()
}

function Get-CollectionGroup([string]$StudentId) {
    # 'Grade 5 / 12B' (grade and homeroom), for the progress list and the page.
    $i = Get-StudentInfo $StudentId
    $g = if ($i -and "$($i.Grade)".Trim()) { "Grade $(Format-GradeText $i.Grade)" } else { 'No grade' }
    $h = if ($i -and "$($i.Homeroom)".Trim()) { "$($i.Homeroom)".Trim() } else { '' }
    if ($h) { return "$g / $h" }
    return $g
}

function Get-LastHolders {
    # Asset ID -> the student who last had it (issues.csv), for Not collected devices.
    $map = @{}
    if (-not $script:IssuePath -or -not [IO.File]::Exists($script:IssuePath)) { return $map }
    foreach ($r in @(Import-CsvFile $script:IssuePath)) {
        if ("$($r.Action)" -eq 'Issued' -or "$($r.Action)" -eq 'Returned') { $map["$($r.AssetID)"] = @{ Id = "$($r.StudentID)".Trim(); Name = "$($r.StudentName)" } }
    }
    return $map
}

function Get-CollectionExpected {
    <#
        The devices expected back: each @{ AssetId; Serial; StudentId; Name;
        Group; Out ('Handed out' or 'Not collected') }. -Values: the grades or
        homerooms ticked (Grade, Homeroom).
    #>
    param([string]$Kind, [string[]]$Values = @())
    $want = @{}; foreach ($v in @($Values)) { if ("$v".Trim()) { $want[$(if ($Kind -eq 'Grade') { Format-GradeText $v } else { "$v".Trim() })] = $true } }
    $inGroup = {
        param([string]$Id)
        if ($Kind -in 'All', 'Old') { return $true }
        $i = Get-StudentInfo $Id
        if (-not $i) { return $false }
        $k = if ($Kind -eq 'Grade') { Format-GradeText $i.Grade } else { "$($i.Homeroom)".Trim() }
        return $want.ContainsKey($k)
    }
    $items = New-Object System.Collections.ArrayList
    # Handed out.
    $byStudent = @{}
    foreach ($a in @($script:IssuedByAsset.Keys)) {
        $h = $script:IssuedByAsset[$a]; $id = [string]$h.StudentId
        if (-not $byStudent.ContainsKey($id)) { $byStudent[$id] = New-Object System.Collections.ArrayList }
        [void]$byStudent[$id].Add(@{ AssetId = [string]$a; At = "$($h.At)"; Name = "$($h.Name)" })
    }
    foreach ($id in @($byStudent.Keys)) {
        if (-not (& $inGroup $id)) { continue }
        $list = @($byStudent[$id] | Sort-Object { $_.At })
        # Old: all but the newest, and only for a student who has two or more.
        if ($Kind -eq 'Old') { if ($list.Count -lt 2) { continue }; $list = @($list | Select-Object -First ($list.Count - 1)) }
        foreach ($x in $list) {
            [void]$items.Add(@{ AssetId = $x.AssetId; Serial = [string]$script:AssignedById[$x.AssetId]; StudentId = $id; Name = $x.Name; Group = (Get-CollectionGroup $id); Out = 'Handed out' })
        }
    }
    # Not collected (a bulk swap checked them off, the student still has them).
    $last = $null
    foreach ($a in @($script:AssignedById.Keys)) {
        if (-not (Test-NotCollected $a)) { continue }
        if (-not $last) { $last = Get-LastHolders }
        $w = $last[[string]$a]; $id = if ($w) { $w.Id } else { '' }
        if ($Kind -in 'Grade', 'Homeroom' -and -not ($id -and (& $inGroup $id))) { continue }
        $name = if ($id -and $script:Roster.ContainsKey($id)) { [string]$script:Roster[$id] } elseif ($w) { $w.Name } else { '' }
        [void]$items.Add(@{ AssetId = [string]$a; Serial = [string]$script:AssignedById[$a]; StudentId = $id; Name = $name; Group = $(if ($id) { Get-CollectionGroup $id } else { 'No student' }); Out = 'Not collected' })
    }
    return @($items | Sort-Object { $_.Group }, { $_.Name }, { $_.AssetId })
}

function New-Collection {
    # Starts one: the expected list is fixed now. Returns the collection.
    param([string]$Name, [string]$Kind, [string[]]$Values = @(), [string]$Reason = '')
    if (-not $script:CollectionKinds.Contains($Kind)) { throw "Unknown kind '$Kind'." }
    if ($Kind -in 'Grade', 'Homeroom' -and -not @($Values | Where-Object { "$_".Trim() }).Count) { throw "Tick the $($script:CollectionKinds[$Kind].ToLowerInvariant()) to collect from." }
    $exp = @(Get-CollectionExpected -Kind $Kind -Values $Values)
    if (-not $exp.Count) { throw 'Nobody in that group has a device out. Nothing to collect.' }
    if (-not (Test-Path -LiteralPath $script:CollectionsDir)) { $null = New-Item -ItemType Directory -Path $script:CollectionsDir }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $c = [ordered]@{
        Name = $(if ("$Name".Trim()) { "$Name".Trim() } else { "Collection $(Get-Date -Format 'yyyy-MM-dd')" })
        Kind = $Kind; Values = @($Values); Reason = "$Reason".Trim(); Started = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
        By = $script:OperatorName; Expected = @($exp | ForEach-Object { [ordered]@{ AssetId = $_.AssetId; Serial = $_.Serial; StudentId = $_.StudentId; Name = $_.Name; Group = $_.Group; Out = $_.Out } })
    }
    $path = Join-Path $script:CollectionsDir "collection-$stamp.json"
    Write-TextFileAtomic -Path $path -Lines @(($c | ConvertTo-Json -Depth 5))
    return (Read-Collection $path)
}

function Read-Collection([string]$Path) {
    $j = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $exp = @(foreach ($e in @($j.Expected)) { @{ AssetId = "$($e.AssetId)"; Serial = "$($e.Serial)"; StudentId = "$($e.StudentId)"; Name = "$($e.Name)"; Group = "$($e.Group)"; Out = "$($e.Out)" } })
    return @{ Path = $Path; ScansPath = ($Path -replace '\.json$', '-scans.csv'); Name = "$($j.Name)"; Kind = "$($j.Kind)"; Values = @($j.Values | ForEach-Object { "$_" })
              Reason = "$($j.Reason)"; Started = "$($j.Started)"; By = "$($j.By)"; Expected = $exp }
}

function Get-Collections {
    # Every collection on this PC, newest first: @{ Path; Name; Started }.
    if (-not (Test-Path -LiteralPath $script:CollectionsDir)) { return @() }
    return @(Get-ChildItem -LiteralPath $script:CollectionsDir -Filter 'collection-*.json' | Sort-Object Name -Descending | ForEach-Object {
        try { $c = Read-Collection $_.FullName; @{ Path = $_.FullName; Name = $c.Name; Started = $c.Started } } catch { }
    })
}

function Test-CollectionItemIn($Item) {
    # Back: no longer handed out to that student, no longer Not collected.
    $a = $Item.AssetId
    if ($Item.Out -eq 'Not collected') { return -not (Test-NotCollected $a) }
    if (-not $script:IssuedByAsset.ContainsKey($a)) { return $true }
    return ([string]$script:IssuedByAsset[$a].StudentId -ne $Item.StudentId)
}

function Get-CollectionProgress($Collection) {
    # @{ Total; In; Left; Groups (each @{ Group; Expected; In; Left }); LeftItems }.
    $groups = [ordered]@{}; $left = New-Object System.Collections.ArrayList; $in = 0
    foreach ($e in @($Collection.Expected)) {
        if (-not $groups.Contains($e.Group)) { $groups[$e.Group] = @{ Group = $e.Group; Expected = 0; In = 0; Left = 0 } }
        $g = $groups[$e.Group]; $g.Expected++
        if (Test-CollectionItemIn $e) { $g.In++; $in++ } else { $g.Left++; [void]$left.Add($e) }
    }
    $t = @($Collection.Expected).Count
    return @{ Total = $t; In = $in; Left = $t - $in; Groups = @($groups.Values); LeftItems = @($left) }
}

function Format-CollectionProgress($P) {
    $pc = if ($P.Total) { [int][Math]::Floor(100 * $P.In / $P.Total) } else { 0 }
    return "$($P.In) of $($P.Total) back ($pc%), $($P.Left) still out."
}

function Add-CollectionScan($Collection, [string]$AssetId, [string]$Serial, [string]$StudentId, [string]$Result) {
    $p = $Collection.ScansPath
    if (-not [IO.File]::Exists($p)) { Set-Content -LiteralPath $p -Value 'ScannedUtc,AssetID,Serial,StudentID,Result,Operator' -Encoding UTF8 }
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
    Add-LogLines $p @(((@($now, $AssetId, $Serial, $StudentId, $Result, $script:OperatorName) | ForEach-Object { ConvertTo-CsvField $_ }) -join ','))
}

function Invoke-CollectionScan {
    <#
        One device scanned on collection day. Checked in if handed out (the
        collection's reason as why), a spare if Not collected; Google is told
        as for any check-in. Returns @{ Main; Sub; Kind; AssetId; Done }.
    #>
    param($Collection, [string]$Value)
    $v = Get-CleanSerial $Value
    if (-not $v) { return @{ Main = ''; Sub = ''; Kind = 'idle'; AssetId = ''; Done = $false } }
    $d = Resolve-Device $v
    if ($d.State -ne 'tagged') {
        $stu = Find-Student $v
        $why = if ($stu) { "That's a student card. Collection day needs only the device." } else { "'$v' is not a device this station has tagged." }
        return @{ Main = 'NOT A DEVICE'; Sub = "$why Nothing changed."; Kind = 'error'; AssetId = ''; Done = $false }
    }
    $a = $d.AssetId
    if (${function:Get-StolenText}) { $t = Get-StolenText $a; if ($t) { return @{ Main = "REPORTED STOLEN $a"; Sub = "$t Nothing changed here."; Kind = 'error'; AssetId = $a; Done = $false } } }
    $exp = @($Collection.Expected | Where-Object { $_.AssetId -eq $a })
    $note = if ($exp.Count) { '' } else { ' It was not on this collection''s list.' }
    if ($script:IssuedByAsset.ContainsKey($a)) {
        $h = $script:IssuedByAsset[$a]
        $r = Invoke-Return -AssetId $a -Note "collection: $($Collection.Name)"
        if ($Collection.Reason) { try { Set-ReturnReason -AssetId $a -StudentId ([string]$h.StudentId) -At $r.At -Reason $Collection.Reason } catch { } }
        $g = if (${function:Invoke-GoogleAfterScan}) { Invoke-GoogleAfterScan -CheckedIn @($a) } else { @{ Text = ''; Warn = $false } }
        Add-CollectionScan $Collection $a $d.Serial ([string]$h.StudentId) 'Checked in'
        return @{ Main = "BACK $a"; Sub = "$a (serial $($d.Serial)) is checked in from $($h.Name) ($($h.StudentId)).$note$($g.Text)"; Kind = $(if ($g.Warn) { 'warn' } else { 'ok' }); AssetId = $a; Done = $true }
    }
    if (Test-NotCollected $a) {
        $null = Set-DeviceCondition -AssetId $a -Status 'Spare' -Note "collected: $($Collection.Name)"
        $g = if (${function:Invoke-GoogleAfterScan}) { Invoke-GoogleAfterScan -CheckedIn @($a) } else { @{ Text = ''; Warn = $false } }
        $sid = if ($exp.Count) { $exp[0].StudentId } else { '' }
        Add-CollectionScan $Collection $a $d.Serial $sid 'Collected'
        return @{ Main = "BACK $a"; Sub = "$a (serial $($d.Serial)) was not collected; now it's a spare.$note$($g.Text)"; Kind = $(if ($g.Warn) { 'warn' } else { 'ok' }); AssetId = $a; Done = $true }
    }
    $cond = Get-DeviceCondition $a
    $what = if ($cond) { "is $(Format-DeviceCondition $cond)" } elseif (Test-SpareDevice $a) { 'is already a spare' } else { 'was not handed out to anyone' }
    Add-CollectionScan $Collection $a $d.Serial '' 'Already in'
    return @{ Main = "ALREADY IN $a"; Sub = "$a (serial $($d.Serial)) $what. Nothing changed."; Kind = 'warn'; AssetId = $a; Done = $false }
}

function Export-CollectionPage($Collection) {
    # Still out: a page of who hasn't returned theirs, by grade and homeroom,
    # for teachers. Holds names: kept on this PC. Returns the path.
    $p = Get-CollectionProgress $Collection
    $h = { param($s) [System.Net.WebUtility]::HtmlEncode("$s") }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("<!DOCTYPE html><html lang=`"en`"><head><meta charset=`"utf-8`"><title>Still out: $(& $h $Collection.Name)</title><style>")
    [void]$sb.AppendLine((Get-ReportCss))
    [void]$sb.AppendLine('h2 { font-size: 16px; margin: 24px 0 6px; } @media print { h2 { break-before: auto; } table { break-inside: auto; } }</style></head><body>')
    [void]$sb.AppendLine("<h1>Still out: $(& $h $Collection.Name)</h1><div class=`"sub`">$(& $h (Format-CollectionProgress $p)) As of $((Get-Date).ToString('yyyy-MM-dd HH:mm')).</div>")
    foreach ($grp in @($p.LeftItems | Group-Object { $_.Group } | Sort-Object Name)) {
        [void]$sb.AppendLine("<h2>$(& $h $grp.Name) ($($grp.Count))</h2><table><tr><th>Student</th><th>ID</th><th>Asset</th><th>Serial</th><th>Note</th></tr>")
        foreach ($e in @($grp.Group | Sort-Object { $_.Name })) {
            $n = if ($e.Out -eq 'Not collected') { 'Old device (a new one was handed out)' } else { '' }
            [void]$sb.AppendLine("<tr><td>$(& $h $e.Name)</td><td class=`"mono`">$(& $h $e.StudentId)</td><td class=`"mono`">$(& $h $e.AssetId)</td><td class=`"mono`">$(& $h $e.Serial)</td><td>$(& $h $n)</td></tr>")
        }
        [void]$sb.AppendLine('</table>')
    }
    if (-not $p.LeftItems.Count) { [void]$sb.AppendLine('<p>Everything is back.</p>') }
    [void]$sb.AppendLine('</body></html>')
    $path = Join-Path (Get-ReportsFolder) ("still-out-{0}-{1}.html" -f (ConvertTo-FileLabel $Collection.Name), (Get-Date -Format 'yyyyMMdd-HHmmss'))
    [IO.File]::WriteAllText($path, $sb.ToString(), (New-Object Text.UTF8Encoding($true)))
    return $path
}

# ---------------------------------------------------------------- the window

function Show-CollectionWindow {
    # Collection day: start one (or carry on with one), scan, watch it fill.
    # -Test: the built window's parts, never shown; the scriptblock runs instead.
    param($Owner = $null, [scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Collection day'; $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(900, 640); $dlg.MinimumSize = New-Object System.Drawing.Size(760, 560)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $u = @{ Form = $dlg; Collection = $null; Last = '' }
    # ---- start
    $u.Pick = Add-DialogControl $dlg 'ComboBox' 'cboCollection' '' 12 12 520 24
    $u.Pick.DropDownStyle = 'DropDownList'
    $u.Kind = Add-DialogControl $dlg 'ComboBox' 'cboKind' '' 12 48 360 24
    $u.Kind.DropDownStyle = 'DropDownList'
    foreach ($k in $script:CollectionKinds.Keys) { [void]$u.Kind.Items.Add($script:CollectionKinds[$k]) }
    $u.Values = Add-DialogControl $dlg 'CheckedListBox' 'lstValues' '' 12 80 360 120
    $u.Values.CheckOnClick = $true
    $null = Add-DialogControl $dlg 'Label' '' 'Name' 384 51 60 20
    $u.Name = Add-DialogControl $dlg 'TextBox' 'txtName' '' 444 48 300 24
    $u.Name.Text = "Collection $(Get-Date -Format 'yyyy-MM-dd')"
    $null = Add-DialogControl $dlg 'Label' '' 'Reason' 384 85 60 20
    $u.Reason = Add-DialogControl $dlg 'ComboBox' 'cboReason' '' 444 82 300 24
    foreach ($r in @($cfg.CheckInReasons)) { [void]$u.Reason.Items.Add("$r") }
    $u.Reason.Text = if (@($cfg.CheckInReasons) -contains 'End of the school year') { 'End of the school year' } else { '' }
    $u.Start = Add-DialogControl $dlg 'Button' 'btnStart' 'Start' 444 118 110 32
    # ---- scanning
    $u.Progress = Add-DialogControl $dlg 'Label' 'lblProgress' 'Pick who is expected, then Start.' 12 212 876 30
    $u.Progress.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 13)
    $u.Scan = Add-DialogControl $dlg 'TextBox' 'txtScan' '' 12 248 360 28
    $u.Scan.Font = New-Object System.Drawing.Font('Segoe UI', 12); $u.Scan.Enabled = $false
    $u.Damaged = Add-DialogControl $dlg 'Button' 'btnDamaged' 'Damaged...' 380 247 100 30
    $u.Undo = Add-DialogControl $dlg 'Button' 'btnUndo' 'Undo last' 486 247 100 30
    $u.Out = Add-DialogControl $dlg 'Button' 'btnStillOut' 'Still out (page)' 592 247 130 30
    foreach ($b in @($u.Damaged, $u.Undo, $u.Out)) { $b.Enabled = $false }
    $u.Say = Add-DialogControl $dlg 'Label' 'lblSay' '' 12 284 876 40
    $u.Groups = Add-DialogControl $dlg 'ListView' 'lvGroups' '' 12 328 876 300
    $u.Groups.View = 'Details'; $u.Groups.FullRowSelect = $true
    foreach ($c in @(@('Grade / homeroom', 300), @('Expected', 90), @('Back', 90), @('Still out', 90))) { [void]$u.Groups.Columns.Add($c[0], $c[1]) }
    $u.Groups.Anchor = 'Top,Bottom,Left,Right'; $u.Say.Anchor = 'Top,Left,Right'; $u.Progress.Anchor = 'Top,Left,Right'
    $dlg.Tag = $u

    $u.FillPick = {
        param($u)
        $u.Pick.Items.Clear(); [void]$u.Pick.Items.Add('New collection')
        $u.Saved = @(Get-Collections)
        foreach ($c in $u.Saved) { [void]$u.Pick.Items.Add("Carry on: $($c.Name) (started $(Format-ReportDate $c.Started))") }
        $u.Pick.SelectedIndex = 0
    }
    $u.FillValues = {
        param($u)
        $u.Values.Items.Clear()
        $k = @($script:CollectionKinds.Keys)[[Math]::Max(0, $u.Kind.SelectedIndex)]
        foreach ($v in @(Get-CollectionChoices $k)) { [void]$u.Values.Items.Add($v) }
        $u.Values.Enabled = $k -in 'Grade', 'Homeroom'
    }
    $u.Refresh = {
        param($u)
        $c = $u.Collection
        if (-not $c) { return }
        $p = Get-CollectionProgress $c
        $u.Progress.Text = "$($c.Name): $(Format-CollectionProgress $p)"
        $u.Groups.BeginUpdate(); $u.Groups.Items.Clear()
        foreach ($g in @($p.Groups | Sort-Object { $_.Group })) {
            $it = New-Object System.Windows.Forms.ListViewItem($g.Group)
            foreach ($x in @($g.Expected, $g.In, $g.Left)) { [void]$it.SubItems.Add("$x") }
            [void]$u.Groups.Items.Add($it)
        }
        $u.Groups.EndUpdate()
    }
    $u.Begin = {
        param($u, $c)
        $u.Collection = $c
        foreach ($x in @($u.Kind, $u.Values, $u.Name, $u.Reason, $u.Start, $u.Pick)) { $x.Enabled = $false }
        foreach ($x in @($u.Scan, $u.Out)) { $x.Enabled = $true }
        & $u.Refresh $u
        $u.Say.Text = 'Scan each device as it comes in: no student scan needed.'
        $u.Scan.Focus() | Out-Null
    }
    $u.DoStart = {
        param($u)
        if ($u.Pick.SelectedIndex -gt 0) { & $u.Begin $u (Read-Collection $u.Saved[$u.Pick.SelectedIndex - 1].Path); return }
        $k = @($script:CollectionKinds.Keys)[[Math]::Max(0, $u.Kind.SelectedIndex)]
        $vals = @($u.Values.CheckedItems | ForEach-Object { "$_" })
        try { $c = New-Collection -Name $u.Name.Text -Kind $k -Values $vals -Reason $u.Reason.Text }
        catch { $u.Say.Text = "NOT STARTED: $($_.Exception.Message)"; return }
        & $u.Begin $u $c
    }
    $u.DoScan = {
        param($u)
        $v = $u.Scan.Text; $u.Scan.Clear()
        # Command barcodes (38-CommandBarcodes.ps1): Undo last and Damaged work here.
        $cmd = if (${function:Get-CommandName}) { Get-CommandName $v } else { '' }
        if ($cmd -eq 'UNDO') { & $u.DoUndo $u; return }
        if ($cmd -eq 'DAMAGED') { & $u.DoDamaged $u; return }
        if ($cmd) { $u.Say.Text = "That command doesn't work on collection day: only Undo last and Damaged."; return }
        $r = Invoke-CollectionScan -Collection $u.Collection -Value $v
        if (-not $r.Main) { return }
        $u.Say.Text = "$($r.Main): $($r.Sub)"
        $u.Say.ForeColor = if ($r.Kind -eq 'error') { [System.Drawing.Color]::Firebrick } elseif ($r.Kind -eq 'warn') { [System.Drawing.Color]::DarkGoldenrod } else { [System.Drawing.SystemColors]::ControlText }
        if ($r.AssetId) { $u.Last = $r.AssetId }
        $u.LastDone = [bool]$r.Done
        $u.Damaged.Enabled = [bool]$u.Last -and -not $script:IssuedByAsset.ContainsKey($u.Last)
        $u.Undo.Enabled = [bool]$r.Done
        & $u.Refresh $u
    }
    $u.DoDamaged = {
        param($u)
        if (-not $u.Last) { return }
        if (Request-DeviceCondition -Owner $u.Form -AssetId $u.Last -Status 'Broken') { $u.Say.Text = "$($u.Last) is marked broken." }
    }
    $u.DoUndo = {
        param($u)
        if (-not $u.Last -or -not $u.LastDone) { return }
        try { $r = Invoke-UndoReturn -AssetId $u.Last -Reason "undone on collection day ($($u.Collection.Name))"; $u.Say.Text = "$($r.Main): $($r.Sub)" }
        catch {
            # A Not collected device made a spare: marked Not collected again.
            try { $null = Set-DeviceCondition -AssetId $u.Last -Status 'NotCollected' -Note 'collection scan undone'; $u.Say.Text = "$($u.Last) is Not collected again." }
            catch { $u.Say.Text = "NOT UNDONE: $($_.Exception.Message)" }
        }
        $u.LastDone = $false; $u.Undo.Enabled = $false
        & $u.Refresh $u
    }
    $u.DoOut = {
        param($u)
        $path = Export-CollectionPage $u.Collection
        $u.Say.Text = "Still out page: $([IO.Path]::GetFileName($path)) (in data\reports)."
        if (-not $script:UiTest) { Start-Process $path }
        $u.LastPage = $path
    }
    $u.Kind.Add_SelectedIndexChanged({ $x = $this.FindForm().Tag; & $x.FillValues $x })
    $u.Pick.Add_SelectedIndexChanged({ $x = $this.FindForm().Tag; $new = $x.Pick.SelectedIndex -le 0; foreach ($c in @($x.Kind, $x.Values, $x.Name, $x.Reason)) { $c.Enabled = $new }; $x.Start.Text = if ($new) { 'Start' } else { 'Carry on' } })
    $u.Start.Add_Click({ $x = $this.FindForm().Tag; & $x.DoStart $x })
    $u.Scan.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; $x = $s.FindForm().Tag; & $x.DoScan $x } })
    $u.Damaged.Add_Click({ $x = $this.FindForm().Tag; & $x.DoDamaged $x })
    $u.Undo.Add_Click({ $x = $this.FindForm().Tag; & $x.DoUndo $x })
    $u.Out.Add_Click({ $x = $this.FindForm().Tag; & $x.DoOut $x })
    & $u.FillPick $u
    $u.Kind.SelectedIndex = 0
    & $u.FillValues $u
    try {
        if ($Test) { $null = $dlg.Handle; & $Test $u; return $u }
        $o = if ($Owner) { $Owner } else { $form }
        [void]$dlg.ShowDialog($o)
    } finally { $dlg.Dispose() }
}
