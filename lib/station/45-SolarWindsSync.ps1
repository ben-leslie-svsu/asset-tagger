# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# SolarWinds Service Desk asset status, from the station's records. Not run
# on its own.
#
# What SolarWinds is told (Get-SolarWindsStatus):
#   handed out, in a cart, or a loaner out on loan   Operational
#   a spare, available, or a loaner in the pool      Spare
#   decommissioned (deprovisioned, recycled)         Disposed
#   lost (Mark lost or stolen..., Lost)              Lost
#   stolen                                           Stolen
#   in repair                                        nothing - unless it is a
#                                                    warranty repair shipped
#                                                    to a facility: In Repair
#   broken, not collected                            nothing
# Check-ins and hand-outs that are part of a repair (sent for repair, its
# loaner, swap back, back from repair) tell SolarWinds nothing, except for a
# warranty repair, and a device that can't be repaired (Disposed).
#
# With the status go two more fields, each time a tech handles a device
# (tagging, hand-out, check-in, a cart move, a status change, maintenance,
# back from repair, loaners):
#   Site          the device's school (Get-DeviceSchool), as the SolarWinds
#                 site it is matched to in solarwinds-sites.csv (SolarWinds
#                 sign-in > Sites...). No school, or no match: left alone.
#   Service Date  today, always (the custom date field 'Service Date').
# A device not collected yet (bulk swap) wasn't handled: nothing is sent.
# Marking one lost or stolen sends the status only: the service date stays the
# last day it was in hand, and the site stays. It also gets a tag 'Lost <date>'
# (or 'Stolen <date>', yyyy-MM-dd). Recovering it is a handling: the tag comes
# off, and the service date becomes that day. Other tags are never touched: only
# the station's own tag is added (add_to_tag_list) or taken off (remove_from_tag_list).
#
# The asset is found by serial number, else by Asset ID; one with more than
# one record, or none, is left alone. A record SolarWinds has as Duplicate,
# Hold or Replacement is never changed by the station. Only device fields are
# sent - never a student's name, ID or email.
#
#   solarwinds-changes.csv  every change sent: TimestampUtc,AssetID,Serial,SolarWindsId,From,To,Result,Why,Operator,Site,ServiceDate
#                           (From / To = the status; Site / ServiceDate = what was set, '' = not changed)
#   solarwinds-pending.csv  devices SolarWinds could not be told yet: AssetID,Serial,State (pending / done),TimestampUtc,Message
#   solarwinds-sites.csv    School,SolarWindsSite: which SolarWinds site each school is

$script:SolarWindsChangesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'solarwinds-changes.csv'
$script:SolarWindsPendingPath = Join-Path (Split-Path -Parent $script:AssignPath) 'solarwinds-pending.csv'
$script:SolarWindsSitesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'solarwinds-sites.csv'
$script:SolarWindsChangesHeader = 'TimestampUtc,AssetID,Serial,SolarWindsId,From,To,Result,Why,Operator,Site,ServiceDate'
$script:SolarWindsProtected = @('Duplicate', 'Hold', 'Replacement')
$script:SolarWindsServiceDateField = 'Service Date'
# How SolarWinds shows the date ('Dec 03, 2026'), so it is sent the same way.
$script:SolarWindsDateFormat = 'MMM dd, yyyy'
$script:SolarWindsQuiet = 0
# The station's own tags: 'Lost 2026-12-17', 'Stolen 2026-12-17'.
$script:SolarWindsLostTagPattern = '^(Lost|Stolen) \d{4}-\d{2}-\d{2}$'
# Until the sites are saved: the station's schools.csv names against the
# SolarWinds site names (Dec 2026).
$script:SolarWindsSiteDefaults = [ordered]@{
    'AMHS' = 'AMHS'; 'Bennington Elementary' = 'Bennington Elementary'; 'Fisher Elementary' = 'Fisher Elementary'
    'MAUHS' = 'MAUHS'; 'MAUMS' = 'MAUMS'; 'Molly Stark School' = 'Molly Stark Elementary'; 'Monument Elementary' = 'Monument Elementary'
    'Pownal Elementary' = 'Pownal Elementary'; 'Shaftsbury Elementary' = 'Shaftsbury Elementary'; 'Woodford Elementary' = 'Woodford Hollow'
}

# ---------------------------------------------------------------- sites and dates

function Get-SolarWindsSiteMap {
    # School -> SolarWinds site name (case ignored). The saved file, else the defaults.
    $m = @{}
    if (Test-Path -LiteralPath $script:SolarWindsSitesPath) {
        foreach ($r in @(Import-CsvFile $script:SolarWindsSitesPath)) {
            $k = "$($r.School)".Trim(); $v = "$($r.SolarWindsSite)".Trim()
            if ($k -and $v) { $m[$k] = $v }
        }
        return $m
    }
    foreach ($k in $script:SolarWindsSiteDefaults.Keys) { $m[$k] = $script:SolarWindsSiteDefaults[$k] }
    return $m
}

function Save-SolarWindsSiteMap($Map) {
    $lines = @('School,SolarWindsSite')
    foreach ($k in @($Map.Keys | Sort-Object)) { $v = "$($Map[$k])".Trim(); if ("$k".Trim() -and $v) { $lines += "$(ConvertTo-CsvField "$k".Trim()),$(ConvertTo-CsvField $v)" } }
    Write-TextFileAtomic -Path $script:SolarWindsSitesPath -Lines $lines
}

function Get-SolarWindsSchoolList {
    # Every school the station knows: schools.csv, carts, staging and places.
    $h = @{}
    foreach ($s in @(Get-SchoolNames)) { if ("$s".Trim()) { $h["$s".Trim()] = $true } }
    if ($script:Carts) { foreach ($c in @($script:Carts.Values)) { if ("$($c.School)".Trim()) { $h["$($c.School)".Trim()] = $true } } }
    foreach ($k in @((Get-SolarWindsSiteMap).Keys)) { $h[$k] = $true }
    return @($h.Keys | Sort-Object)
}

function Get-SolarWindsSiteNames {
    # The site names SolarWinds has (reads every page).
    $names = New-Object System.Collections.ArrayList
    for ($p = 1; $p -le 20; $p++) {
        $d = @(@(Invoke-SolarWindsRequest -Method 'Get' -Path "/sites.json?per_page=100&page=$p") | ForEach-Object { $_ } | Where-Object { $_ })
        foreach ($s in $d) { if ("$($s.name)".Trim()) { [void]$names.Add("$($s.name)".Trim()) } }
        if ($d.Count -lt 100) { break }
    }
    return @($names | Sort-Object -Unique)
}

function Get-SolarWindsSite([string]$AssetId) {
    # @{ Site; Why }: the SolarWinds site for the device's school. Site '' = left alone.
    $sch = "$(Get-DeviceSchool $AssetId)".Trim()
    if (-not $sch) { return @{ Site = ''; Why = 'no school at the station' } }
    $m = Get-SolarWindsSiteMap
    if ($m.ContainsKey($sch)) { return @{ Site = [string]$m[$sch]; Why = '' } }
    return @{ Site = ''; Why = "no SolarWinds site for $sch (SolarWinds sign-in > Sites...)" }
}

function ConvertFrom-SolarWindsDate([string]$Text) {
    # The date in a SolarWinds date field, or $null.
    $t = "$Text".Trim()
    if (-not $t) { return $null }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $d = [DateTime]::MinValue
    foreach ($f in @($script:SolarWindsDateFormat, 'MMM d, yyyy', 'yyyy-MM-dd', 'yyyy-MM-ddTHH:mm:ss.fffzzz', 'yyyy-MM-ddTHH:mm:sszzz', 'M/d/yyyy')) {
        if ([DateTime]::TryParseExact($t, $f, $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d.Date }
    }
    if ([DateTime]::TryParse($t, $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d.Date }
    return $null
}

function Format-SolarWindsDate($Date) { if ($null -eq $Date) { return '' }; return ([DateTime]$Date).ToString($script:SolarWindsDateFormat, [System.Globalization.CultureInfo]::InvariantCulture) }

function Get-SolarWindsStatus([string]$AssetId) {
    # @{ Status; Why } for a device tagged here. Status '' = SolarWinds is not
    # told anything for it as it is now.
    $a = "$AssetId".Trim()
    if (-not $a -or -not $script:AssignedById.ContainsKey($a)) { return @{ Status = ''; Why = 'Not tagged at this station.' } }
    $c = Get-DeviceCondition $a
    if ($c) {
        switch ($c.Status) {
            'Decommissioned' { return @{ Status = 'Disposed'; Why = 'Decommissioned at the station.' } }
            'Stolen' {
                # Not in anyone's hands: the status only, the service date and site stay.
                if ("$($c.Note)" -like 'Lost:*') { return @{ Status = 'Lost'; Why = 'Marked lost at the station.'; StatusOnly = $true } }
                return @{ Status = 'Stolen'; Why = 'Marked stolen at the station.'; StatusOnly = $true }
            }
            'InRepair' {
                $r = if (${function:Get-OpenRepair}) { Get-OpenRepair $a } else { $null }
                if ($r -and $r.Warranty) { return @{ Status = 'In Repair'; Why = 'Warranty repair, shipped to a repair facility.' } }
                return @{ Status = ''; Why = 'In repair here: SolarWinds is only told about warranty repairs shipped out.' }
            }
            'Broken' { return @{ Status = ''; Why = 'Broken: the status is left as it is.' } }
            'NotCollected' { return @{ Status = ''; Why = 'Not collected yet: SolarWinds is not told.'; Skip = $true } }
        }
    }
    if ($script:IssuedByAsset.ContainsKey($a)) { return @{ Status = 'Operational'; Why = 'Handed out.' } }
    if (${function:Test-LoanerDevice} -and (Test-LoanerDevice $a)) {
        if (Get-DeviceLoan $a) { return @{ Status = 'Operational'; Why = 'A loaner, out on loan.' } }
        return @{ Status = 'Spare'; Why = 'A loaner, in the pool.' }
    }
    if ($script:CartByAsset -and $script:CartByAsset.ContainsKey($a)) { return @{ Status = 'Operational'; Why = 'In a cart.' } }
    return @{ Status = 'Spare'; Why = 'Available at the station (a spare).' }
}

function ConvertTo-SolarWindsAsset($Rec) {
    if (-not $Rec) { return $null }
    $sd = ''
    foreach ($c in @($Rec.custom_fields_values)) { if ($c -and "$($c.name)" -eq $script:SolarWindsServiceDateField) { $sd = [string]$c.value } }
    return @{ Id = [string]$Rec.id; Name = [string]$Rec.name; AssetId = [string]$Rec.asset_id; Serial = [string]$Rec.serial_number
              Status = [string]$Rec.status.name; Type = [string]$Rec.asset_type.name; Model = [string]$Rec.model
              Site = [string]$Rec.site.name; ServiceDate = $sd
              Tags = @(@($Rec.tags) | Where-Object { $_ } | ForEach-Object { if ($_.name) { [string]$_.name } else { [string]$_ } } | Where-Object { $_.Trim() }) }
}

function Find-SolarWindsAsset {
    # @{ Asset; Problem; By }: the one record with this serial, else with this
    # Asset ID. Asset $null and a Problem when there is none, or more than one.
    param([string]$Serial = '', [string]$AssetId = '')
    $sn = "$Serial".Trim(); $a = "$AssetId".Trim()
    if ($sn) {
        $hits = @(@(Invoke-SolarWindsRequest -Method 'Get' -Path "/other_assets.json?serial_number=$([Uri]::EscapeDataString($sn))") | ForEach-Object { $_ } |
                  Where-Object { $_ -and "$($_.serial_number)".Trim() -eq $sn })
        if ($hits.Count -eq 1) { return @{ Asset = (ConvertTo-SolarWindsAsset $hits[0]); Problem = ''; By = 'serial' } }
        if ($hits.Count -gt 1) { return @{ Asset = $null; Problem = "SolarWinds has $($hits.Count) assets with serial $sn."; By = '' } }
    }
    if ($a) {
        $hits = @(@(Invoke-SolarWindsRequest -Method 'Get' -Path "/other_assets.json?asset_id=$([Uri]::EscapeDataString($a))") | ForEach-Object { $_ } |
                  Where-Object { $_ -and "$($_.asset_id)".Trim() -eq $a })
        if ($hits.Count -eq 1) { return @{ Asset = (ConvertTo-SolarWindsAsset $hits[0]); Problem = ''; By = 'asset ID' } }
        if ($hits.Count -gt 1) { return @{ Asset = $null; Problem = "SolarWinds has $($hits.Count) assets with Asset ID $a."; By = '' } }
    }
    $what = @(); if ($sn) { $what += "serial $sn" }; if ($a) { $what += "Asset ID $a" }
    return @{ Asset = $null; Problem = "Not in SolarWinds ($($what -join ' or '))."; By = '' }
}

function Write-SolarWindsChange {
    param([string]$AssetId, [string]$Serial, $Asset, [string]$To, [string]$Result, [string]$Why, [string]$Site = '', [string]$ServiceDate = '')
    $p = $script:SolarWindsChangesPath
    if (-not (Test-Path -LiteralPath $p)) { Set-Content -LiteralPath $p -Value $script:SolarWindsChangesHeader -Encoding UTF8 }
    else {
        # A file from before Site and ServiceDate: two empty columns on every line.
        $lines = @(Get-Content -LiteralPath $p -Encoding UTF8)
        if ($lines.Count -and $lines[0] -notlike '*,Site,ServiceDate') {
            $new = @($script:SolarWindsChangesHeader) + @($lines | Select-Object -Skip 1 | Where-Object { "$_".Trim() } | ForEach-Object { "$_,," })
            Write-TextFileAtomic -Path $p -Lines $new
        }
    }
    $f = @([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $AssetId, $Serial,
           $(if ($Asset) { $Asset.Id } else { '' }), $(if ($Asset -and $To) { $Asset.Status } else { '' }), $To, $Result, $Why, $script:OperatorName, $Site, $ServiceDate)
    Add-LogLines $p @((($f | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
}

function Set-SolarWindsAsset {
    # Sends the fields given ('' / $null = not sent): -Status, -Site (a site
    # name), -ServiceDate (a date). Returns the asset as SolarWinds has it
    # afterwards; throws when SolarWinds refuses or doesn't take one.
    param($Asset, [string]$Status = '', [string]$Site = '', $ServiceDate = $null, [string[]]$AddTags = @(), [string[]]$RemoveTags = @())
    $o = @{}
    if ($Status) { $o.status = @{ name = $Status } }
    if ($Site) { $o.site = @{ name = $Site } }
    if ($null -ne $ServiceDate) { $o.custom_fields_values = @{ custom_fields_value = @(@{ name = $script:SolarWindsServiceDateField; value = (Format-SolarWindsDate $ServiceDate) }) } }
    # Tags: only the station's own, one by one (tag_list would replace the whole list).
    $AddTags = @($AddTags | Where-Object { "$_".Trim() }); $RemoveTags = @($RemoveTags | Where-Object { "$_".Trim() })
    if ($AddTags.Count) { $o.add_to_tag_list = ($AddTags -join ', ') }
    if ($RemoveTags.Count) { $o.remove_from_tag_list = ($RemoveTags -join ', ') }
    if (-not $o.Count) { return $Asset }
    $r = Invoke-SolarWindsRequest -Method 'Put' -Path "/other_assets/$($Asset.Id).json" -Body @{ other_asset = $o }
    $after = ConvertTo-SolarWindsAsset $r
    if (-not $after) { throw 'SolarWinds answered, but sent no asset back.' }
    $bad = @()
    if ($Status -and $after.Status -ne $Status) { $bad += "its status is $(if ($after.Status) { "'$($after.Status)'" } else { 'not shown' }), not '$Status'" }
    if ($Site -and $after.Site -ne $Site) { $bad += "its site is $(if ($after.Site) { "'$($after.Site)'" } else { 'not shown' }), not '$Site'" }
    if ($null -ne $ServiceDate) {
        $got = ConvertFrom-SolarWindsDate $after.ServiceDate
        if ($null -eq $got -or $got -ne ([DateTime]$ServiceDate).Date) { $bad += "its $script:SolarWindsServiceDateField is $(if ($after.ServiceDate) { "'$($after.ServiceDate)'" } else { 'not shown' }), not '$(Format-SolarWindsDate $ServiceDate)'" }
    }
    $got = @($after.Tags | ForEach-Object { "$_".Trim() })
    foreach ($g in $AddTags) { if ($got -notcontains $g.Trim()) { $bad += "the tag '$g' isn't on it" } }
    foreach ($g in $RemoveTags) { if ($got -contains $g.Trim()) { $bad += "the tag '$g' is still on it" } }
    if ($bad.Count) { throw "SolarWinds answered, but $($bad -join '; ')." }
    return $after
}

function Set-SolarWindsAssetStatus {
    # Sends one status (Set-SolarWindsAsset -Status).
    param($Asset, [string]$Status)
    return (Set-SolarWindsAsset -Asset $Asset -Status $Status)
}

function Get-SolarWindsPlanRow {
    # What would happen to one device: @{ Input; AssetId; Serial; Tagged;
    # Asset; Now; New; Why; NewSite; NewDate; SetStatus; SetSite; SetDate;
    # Will; Send; Note }. -Status: send this one instead of the station's
    # (Disposed, for recycled devices). -Touch: a tech has the device in hand,
    # so the Service Date becomes today. Reads SolarWinds only.
    param([string]$Value, [string]$Status = '', [switch]$Touch, $On = $null, [switch]$DateOnly)
    $v = "$Value".Trim()
    $t = Resolve-ManageTarget $v
    $row = @{ Input = $v; AssetId = [string]$t.AssetId; Serial = [string]$t.Serial; Tagged = [bool]$t.Tagged; Asset = $null; Now = ''; New = ''; Why = ''
              NewSite = ''; NewDate = $null; SetStatus = $false; SetSite = $false; SetDate = $false; Will = ''; Send = $false; Note = ''
              AddTags = @(); RemoveTags = @(); SetTags = $false; TagText = '' }
    $skip = $false; $statusOnly = $false
    if ($Status) { $row.New = $Status; $row.Why = $(if ($Status -eq 'Disposed') { 'Recycled.' } else { "Set to $Status." }) }
    elseif ($t.Tagged) { $s = Get-SolarWindsStatus $t.AssetId; $row.New = $s.Status; $row.Why = $s.Why; $skip = [bool]$s.Skip; $statusOnly = [bool]$s.StatusOnly }
    elseif (-not $Touch) { $row.Why = 'Not tagged at this station: pick Disposed (recycled) to change it.' }
    else { $row.Why = 'Not tagged at this station: only the service date.' }
    if (-not $skip) {
        if ($t.Tagged) {
            $st = Get-SolarWindsSite $t.AssetId
            $row.NewSite = $st.Site
            if (-not $st.Site -and $st.Why) { $row.Why = "$($row.Why) Site left alone: $($st.Why)." }
        }
        if ($Touch) { $row.NewDate = $(if ($null -ne $On) { ([DateTime]$On).Date } else { [DateTime]::Today }) }
    }
    # Lost or stolen: only the status (the service date stays the last day it was in hand).
    if ($statusOnly -and -not $DateOnly) { $row.NewSite = ''; $row.NewDate = $null }
    # An audit: only the service date (its status and site stay as SolarWinds has them).
    if ($DateOnly) { $row.New = ''; $row.NewSite = ''; $row.Why = 'Audited: service date only.' }
    # Not tagged here: the scan is a serial, or an asset ID SolarWinds may know.
    $sn = $row.Serial; $aid = $row.AssetId
    if (-not $t.Tagged) { if ($v -match '^\d{1,8}$') { $aid = $v; $sn = '' } else { $sn = Get-CleanSerial $v } }
    try { $f = Find-SolarWindsAsset -Serial $sn -AssetId $aid } catch { $row.Note = "$($_.Exception.Message)"; return $row }
    if (-not $f.Asset) { $row.Note = $f.Problem; return $row }
    $row.Asset = $f.Asset; $row.Now = $f.Asset.Status
    if (-not $row.AssetId) { $row.AssetId = $f.Asset.AssetId }
    if (-not $row.Serial) { $row.Serial = $f.Asset.Serial }
    $row.SetStatus = [bool]($row.New -and $row.Now -ne $row.New)
    $row.SetSite = [bool]($row.NewSite -and $f.Asset.Site -ne $row.NewSite)
    $row.SetDate = [bool]($null -ne $row.NewDate -and (ConvertFrom-SolarWindsDate $f.Asset.ServiceDate) -ne $row.NewDate)
    # The lost / stolen tag: on while the station has it lost or stolen, off otherwise.
    if ($t.Tagged -and -not $skip -and -not $DateOnly) {
        $cur = @($f.Asset.Tags)
        $keep = @($cur | Where-Object { $_ -notmatch $script:SolarWindsLostTagPattern })
        $mine = @($cur | Where-Object { $_ -match $script:SolarWindsLostTagPattern })
        $want = @()
        if ($row.New -in @('Lost', 'Stolen')) {
            $have = @($mine | Where-Object { $_ -like "$($row.New) *" })
            $day = if ($null -ne $On) { [DateTime]$On } else { [DateTime]::Today }
            $want = if ($have.Count) { @($have[0]) } else { @("$($row.New) $($day.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture))") }
        }
        $desired = @($keep) + @($want)
        if ((@($desired | Sort-Object) -join '|') -ne (@($cur | Sort-Object) -join '|')) {
            $add = @($want | Where-Object { $_ -notin $cur }); $off = @($mine | Where-Object { $_ -notin $want })
            $row.AddTags = $add; $row.RemoveTags = $off; $row.SetTags = $true
            $row.TagText = ((@($add | ForEach-Object { "tag $_" }) + @($off | ForEach-Object { "tag $_ removed" })) -join ', ')
        }
    }
    $row.Will = Format-SolarWindsWill $row
    if (-not $row.New -and -not $row.NewSite -and $null -eq $row.NewDate -and -not $row.SetTags) { $row.Note = $row.Why }
    elseif (-not $row.Will) { $row.Note = 'Already the same in SolarWinds.' }
    elseif ($row.Now -in $script:SolarWindsProtected) { $row.Note = "SolarWinds has it as $($row.Now): the station doesn't change that."; $row.Will = '' ; $row.SetStatus = $false; $row.SetSite = $false; $row.SetDate = $false; $row.SetTags = $false }
    else { $row.Send = $true; $row.Note = "Found by $($f.By)." }
    return $row
}

function Format-SolarWindsWill($Row) {
    # What a plan row changes, e.g. "Operational, site AMHS, service date Dec 16, 2026" ('' = nothing).
    $p = @()
    if ($Row.SetStatus) { $p += $Row.New }
    if ($Row.SetSite) { $p += "site $($Row.NewSite)" }
    if ($Row.SetDate) { $p += "service date $(Format-SolarWindsDate $Row.NewDate)" }
    if ($Row.SetTags -and $Row.TagText) { $p += $Row.TagText }
    return ($p -join ', ')
}

function Format-SolarWindsNow($Asset) {
    if (-not $Asset) { return '' }
    return ((@($Asset.Status, $Asset.Site, $Asset.ServiceDate) | Where-Object { "$_".Trim() }) -join ', ')
}

function Invoke-SolarWindsPlanRow($Row) {
    # Sends a row Get-SolarWindsPlanRow marked Send. Returns @{ Ok; Text }.
    $to = if ($Row.SetStatus) { $Row.New } else { '' }
    $site = if ($Row.SetSite) { $Row.NewSite } else { '' }
    $date = if ($Row.SetDate) { $Row.NewDate } else { $null }
    $addT = if ($Row.SetTags) { [string[]]@($Row.AddTags) } else { [string[]]@() }
    $offT = if ($Row.SetTags) { [string[]]@($Row.RemoveTags) } else { [string[]]@() }
    $why = if ($Row.SetTags -and $Row.TagText) { "$($Row.Why) ($($Row.TagText))" } else { $Row.Why }
    try {
        $after = Set-SolarWindsAsset -Asset $Row.Asset -Status $to -Site $site -ServiceDate $date -AddTags $addT -RemoveTags $offT
        Write-SolarWindsChange -AssetId $Row.AssetId -Serial $Row.Serial -Asset $Row.Asset -To $to -Result 'sent' -Why $why -Site $site -ServiceDate (Format-SolarWindsDate $date)
        $Row.Now = $after.Status; $Row.Send = $false
        $Row.Note = "Updated: $($Row.Will)$(if ($to) { " (was $($Row.Asset.Status))" })."
        $Row.Asset = $after
        $Row.SetStatus = $false; $Row.SetSite = $false; $Row.SetDate = $false; $Row.SetTags = $false
        return @{ Ok = $true; Text = $Row.Note }
    } catch {
        $m = "$($_.Exception.Message)"
        try { Write-SolarWindsChange -AssetId $Row.AssetId -Serial $Row.Serial -Asset $Row.Asset -To $to -Result "failed: $m" -Why $Row.Why -Site $site -ServiceDate (Format-SolarWindsDate $date) } catch { }
        $Row.Note = "NOT UPDATED: $m"
        return @{ Ok = $false; Text = $m }
    }
}

# ---------------------------------------------------------------- with each change at the station

function Test-SolarWindsUpdating {
    return ([bool]$cfg.UpdateSolarWinds -and $script:SolarWindsQuiet -le 0 -and (Test-SolarWindsReady))
}

function Get-SolarWindsPending {
    # AssetID -> @{ Serial; At; Message } for devices still waiting.
    $p = @{}
    if (-not (Test-Path -LiteralPath $script:SolarWindsPendingPath)) { return $p }
    foreach ($r in @(Import-CsvFile $script:SolarWindsPendingPath)) {
        $a = "$($r.AssetID)".Trim()
        if (-not $a) { continue }
        if ("$($r.State)" -eq 'pending') { $p[$a] = @{ Serial = "$($r.Serial)"; At = "$($r.TimestampUtc)"; Message = "$($r.Message)" } } else { $p.Remove($a) | Out-Null }
    }
    return $p
}

function Add-SolarWindsPendingRow([string]$AssetId, [string]$Serial, [string]$State, [string]$Message = '') {
    if (-not (Test-Path -LiteralPath $script:SolarWindsPendingPath)) { Set-Content -LiteralPath $script:SolarWindsPendingPath -Value 'AssetID,Serial,State,TimestampUtc,Message' -Encoding UTF8 }
    $f = @($AssetId, $Serial, $State, [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $Message)
    Add-LogLines $script:SolarWindsPendingPath @((($f | ForEach-Object { ConvertTo-CsvField "$_" }) -join ','))
}

function Sync-SolarWindsDevice {
    # A tech has just handled the device: tells SolarWinds its status, site
    # and today's service date. Never throws. Returns text for the banner
    # ('' when nothing was needed). On failure it goes on the waiting list
    # (SolarWinds sign-in > Send waiting). -On: the day it was handled, when
    # that wasn't today (an audit queued, a retry).
    param([string]$AssetId, $On = $null, [switch]$DateOnly)
    $a = "$AssetId".Trim()
    $sn = if ($script:AssignedById.ContainsKey($a)) { [string]$script:AssignedById[$a] } else { '' }
    $was = (Get-SolarWindsPending).ContainsKey($a)
    try {
        $s = Get-SolarWindsStatus $a
        if ($s.Skip -or -not $script:AssignedById.ContainsKey($a)) { if ($was) { Add-SolarWindsPendingRow $a $sn 'done' 'nothing to send now' }; return '' }
        $row = Get-SolarWindsPlanRow -Value $a -Touch -On $On -DateOnly:$DateOnly
        if (-not $row.Asset) {
            if ($was) { Add-SolarWindsPendingRow $a $sn 'done' $row.Note }
            # Not in SolarWinds, or a look-up that failed: only the second is retried.
            if ($row.Note -like 'Not in SolarWinds*' -or $row.Note -like 'SolarWinds has * assets*') { return " SolarWinds: $($row.Note)" }
            throw $row.Note
        }
        if (-not $row.Send) { if ($was) { Add-SolarWindsPendingRow $a $sn 'done' $row.Note }; return $(if ($row.Note -like 'Already*') { '' } else { " SolarWinds: $($row.Note)" }) }
        $r = Invoke-SolarWindsPlanRow $row
        if (-not $r.Ok) { throw $r.Text }
        if ($was) { Add-SolarWindsPendingRow $a $sn 'done' }
        return " SolarWinds: $($row.Will -replace 'service date [A-Z][a-z]{2} \d{2}, \d{4}', 'service date')."
    } catch {
        $m = "$($_.Exception.Message)"
        # An audit's stays an audit's (service date only) when Send waiting tries again.
        try { Add-SolarWindsPendingRow $a $sn 'pending' $(if ($DateOnly) { "$($script:SolarWindsAuditNote): $m" } else { $m }) } catch { }
        return " SOLARWINDS NOT UPDATED: $m (it is on the waiting list: Setup > SolarWinds sign-in)."
    }
}

function Request-SolarWindsSync([string[]]$AssetIds) {
    # After a change at the station: SolarWinds is told, when Update
    # SolarWinds is on, the station is signed in, and it isn't part of a
    # repair. Returns banner text ('' when nothing was said).
    if (-not (Test-SolarWindsUpdating)) { return '' }
    $out = @(foreach ($a in @($AssetIds | Where-Object { "$_".Trim() } | Select-Object -Unique)) { Sync-SolarWindsDevice $a })
    return (($out | Where-Object { $_ }) -join '')
}

function Add-SolarWindsBannerText([string]$Text) {
    # Adds what SolarWinds said to the banner's second line.
    if (-not $Text -or -not $lblStatusSub) { return }
    try { $lblStatusSub.Text = "$($lblStatusSub.Text)$Text" } catch { }
}

function Invoke-SolarWindsPendingRetry {
    # Every device on the waiting list, again. Returns one line per device.
    $lines = New-Object System.Collections.ArrayList
    $pend = Get-SolarWindsPending
    foreach ($a in @($pend.Keys | Sort-Object)) {
        $t = Sync-SolarWindsDevice -AssetId $a -On (ConvertFrom-SolarWindsPendingAt $pend[$a].At) -DateOnly:("$($pend[$a].Message)" -like "$($script:SolarWindsAuditNote)*")
        [void]$lines.Add("$($a):$(if ($t) { $t } else { ' nothing to send.' })")
    }
    return @($lines)
}

function ConvertFrom-SolarWindsPendingAt([string]$At) {
    # A waiting-list time (UTC text) as the local day, or $null.
    $d = [DateTime]::MinValue
    if ([DateTime]::TryParse("$At", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$d)) { return $d.ToLocalTime().Date }
    return $null
}

# ---- audits: queued, sent while the station is idle
#
# An audit scan is quick; telling SolarWinds takes about a second a device. So
# each device an audit finds goes on the waiting list marked 'audited', and
# the minute timer (16-Menus.ps1) sends a few at a time while the station is
# idle: the audit's day as the service date, and nothing else (an audit never
# changes the status or site in SolarWinds).

$script:SolarWindsAuditNote = 'audited'

function Add-SolarWindsAuditQueue([string[]]$AssetIds) {
    # Returns how many went on the queue (none when SolarWinds isn't updated).
    if (-not [bool]$cfg.UpdateSolarWinds -or -not (Test-SolarWindsReady)) { return 0 }
    $n = 0
    foreach ($a in @($AssetIds | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() } | Select-Object -Unique)) {
        if (-not $script:AssignedById.ContainsKey($a)) { continue }
        try { Add-SolarWindsPendingRow $a ([string]$script:AssignedById[$a]) 'pending' $script:SolarWindsAuditNote; $n++ } catch { }
    }
    return $n
}

function Invoke-SolarWindsQueueTick {
    # Sends up to -Max audited devices from the queue when the station is
    # idle. -Force: now, idle or not (tests). Returns one line per device.
    param([int]$Max = 5, [switch]$Force)
    if (-not $Force -and $script:UiTest) { return @() }
    if (-not (Test-SolarWindsUpdating)) { return @() }
    if (-not $Force -and ${function:Test-StationIdle} -and -not (Test-StationIdle)) { return @() }
    $pend = Get-SolarWindsPending
    $todo = @($pend.Keys | Where-Object { "$($pend[$_].Message)" -eq $script:SolarWindsAuditNote } | Sort-Object { "$($pend[$_].At)" } | Select-Object -First $Max)
    return @(foreach ($a in $todo) { "$($a):$(Sync-SolarWindsDevice -AssetId $a -On (ConvertFrom-SolarWindsPendingAt $pend[$a].At) -DateOnly)" })
}

function Invoke-SolarWindsQuietly([scriptblock]$Do) {
    # Runs a repair step without telling SolarWinds.
    $script:SolarWindsQuiet++
    try { return (& $Do) } finally { $script:SolarWindsQuiet-- }
}

# ---------------------------------------------------------------- sites window

function Show-SolarWindsSitesDialog {
    # Which SolarWinds site each school is. The choices are the sites
    # SolarWinds has (read when the window opens); -SiteNames gives them
    # instead (tests). -Test: built, never shown; gets the parts.
    param($Owner = $null, [string[]]$SiteNames = $null, [scriptblock]$Test = $null)
    $say = ''
    if ($null -eq $SiteNames) {
        try { $SiteNames = @(Get-SolarWindsSiteNames) }
        catch { $SiteNames = @(); $say = "Couldn't read the sites from SolarWinds: $($_.Exception.Message) Only the sites already picked can be chosen." }
    }
    $map = Get-SolarWindsSiteMap
    $names = @(@($SiteNames) + @($map.Values) | Where-Object { "$_".Trim() } | Sort-Object -Unique)
    $schools = @(Get-SolarWindsSchoolList)
    $none = '(leave the site alone)'
    $rowsH = [Math]::Min(420, [Math]::Max(120, 32 * $schools.Count + 8))
    $dlg = New-SmallDialog 'SolarWinds sites' 600 ($rowsH + 200)
    $null = Add-DialogControl $dlg 'Label' '' 'Pick the SolarWinds site for each school. When a tech handles a device, its asset in SolarWinds gets the site of the device''s school. A school left alone keeps whatever site SolarWinds has.' 14 12 572 54
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Location = New-Object System.Drawing.Point(14, 72); $panel.Size = New-Object System.Drawing.Size(572, $rowsH); $panel.AutoScroll = $true
    $panel.BorderStyle = 'FixedSingle'
    $dlg.Controls.Add($panel)
    $u = @{ Form = $dlg; Boxes = @{}; Map = $map }
    $y = 6
    foreach ($s in $schools) {
        $l = New-Object System.Windows.Forms.Label; $l.Text = $s; $l.Location = New-Object System.Drawing.Point(6, ($y + 3)); $l.Size = New-Object System.Drawing.Size(220, 22); $l.AutoEllipsis = $true
        $c = New-Object System.Windows.Forms.ComboBox; $c.DropDownStyle = 'DropDownList'; $c.Location = New-Object System.Drawing.Point(232, $y); $c.Size = New-Object System.Drawing.Size(310, 24)
        [void]$c.Items.Add($none); foreach ($n in $names) { [void]$c.Items.Add($n) }
        $c.SelectedIndex = 0
        if ($map.ContainsKey($s)) { $i = $c.Items.IndexOf([string]$map[$s]); if ($i -ge 0) { $c.SelectedIndex = $i } }
        $panel.Controls.Add($l); $panel.Controls.Add($c)
        $u.Boxes[$s] = $c
        $y += 32
    }
    $u.Say = Add-DialogControl $dlg 'Label' 'lblSwSitesSay' $say 14 ($rowsH + 80) 572 54
    $u.Save = Add-DialogControl $dlg 'Button' 'btnSwSitesSave' 'Save' 380 ($rowsH + 146) 100 32
    $u.Cancel = Add-DialogControl $dlg 'Button' 'btnSwSitesCancel' 'Cancel' 486 ($rowsH + 146) 100 32
    $u.Cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $u.Cancel; $dlg.AcceptButton = $u.Save
    $dlg.Tag = $u
    $u.DoSave = {
        param($u)
        $m = @{}
        foreach ($k in $u.Boxes.Keys) { $v = [string]$u.Boxes[$k].SelectedItem; if ($v -and $v -ne '(leave the site alone)') { $m[$k] = $v } }
        try { Save-SolarWindsSiteMap $m } catch { $u.Say.Text = "NOT SAVED: $($_.Exception.Message)"; return $false }
        $u.Say.Text = "Saved: $($m.Count) of $($u.Boxes.Count) schools have a SolarWinds site."
        return $true
    }
    $u.Save.Add_Click({ $x = $this.FindForm().Tag; if (& $x.DoSave $x) { $x.Form.DialogResult = [System.Windows.Forms.DialogResult]::OK } })
    try {
        if ($Test) { $null = $dlg.Handle; & $Test $u; return }
        $o = if ($Owner) { $Owner } else { $form }
        [void]$dlg.ShowDialog($o)
    } finally { $dlg.Dispose() }
}

# ---------------------------------------------------------------- the window

function Show-SolarWindsWindow {
    # Check a list of devices against SolarWinds and update the ticked ones.
    # -Lines: devices to start with. -Disposed: recycled (Disposed) instead of
    # the station's status. -Test: built, never shown.
    param($Owner = $null, [string[]]$Lines = @(), [switch]$Disposed, [scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'SolarWinds: check and update'; $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(1000, 640); $dlg.MinimumSize = New-Object System.Drawing.Size(820, 480)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $u = @{ Form = $dlg; Rows = (New-Object System.Collections.ArrayList) }
    $null = Add-DialogControl $dlg 'Label' '' 'Scan or paste asset tags or serials (any mix, one a line, Enter adds them). Check SolarWinds only reads; Update ticked changes the ticked ones (status, site and service date).' 12 10 976 34
    $u.Scan = Add-DialogControl $dlg 'TextBox' 'txtSwScan' '' 12 48 300 70
    $u.Scan.Multiline = $true; $u.Scan.AcceptsReturn = $false; $u.Scan.ScrollBars = 'Vertical'
    $u.AddBtn = Add-DialogControl $dlg 'Button' 'btnSwAdd' 'Add' 320 48 80 28
    $u.Every = Add-DialogControl $dlg 'Button' 'btnSwEvery' 'Every station device' 320 82 160 28
    $null = Add-DialogControl $dlg 'Label' '' 'Set them to' 500 52 80 20
    $u.Mode = Add-DialogControl $dlg 'ComboBox' 'cboSwMode' '' 580 48 300 24
    $u.Mode.DropDownStyle = 'DropDownList'
    [void]$u.Mode.Items.Add('What the station says (Operational, Spare, ...)')
    [void]$u.Mode.Items.Add('Disposed (recycled)')
    $u.Mode.SelectedIndex = $(if ($Disposed) { 1 } else { 0 })
    $u.Date = Add-DialogControl $dlg 'CheckBox' 'chkSwDate' 'Service date today' 836 84 160 24
    $u.Date.Checked = $true
    $u.Check = Add-DialogControl $dlg 'Button' 'btnSwCheck' 'Check SolarWinds' 580 82 140 28
    $u.Clear = Add-DialogControl $dlg 'Button' 'btnSwClear' 'Clear list' 726 82 90 28
    $u.List = Add-DialogControl $dlg 'ListView' 'lvSolarWinds' '' 12 126 976 420
    $u.List.View = 'Details'; $u.List.FullRowSelect = $true; $u.List.CheckBoxes = $true; $u.List.HideSelection = $false
    foreach ($c in @(@('Scanned', 140), @('Asset ID', 80), @('Serial', 150), @('SolarWinds now', 190), @('Will change to', 200), @('Why', 170), @('Note', 150))) { [void]$u.List.Columns.Add($c[0], $c[1]) }
    $u.Say = Add-DialogControl $dlg 'Label' 'lblSwSay' '' 12 552 976 40
    $u.Send = Add-DialogControl $dlg 'Button' 'btnSwSend' 'Update ticked' 12 598 130 30
    $u.Close = Add-DialogControl $dlg 'Button' 'btnSwClose' 'Close' 888 598 100 30
    $u.Close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $u.Close
    $u.List.Anchor = 'Top,Bottom,Left,Right'; $u.Say.Anchor = 'Bottom,Left,Right'; $u.Send.Anchor = 'Bottom,Left'; $u.Close.Anchor = 'Bottom,Right'
    $dlg.Tag = $u

    $u.Tell = { param($u, [string]$Text) $u.Say.Text = $Text; try { $u.Say.Refresh() } catch { } }
    $u.Fill = {
        param($u)
        $u.List.BeginUpdate(); $u.List.Items.Clear()
        foreach ($r in $u.Rows) {
            $it = New-Object System.Windows.Forms.ListViewItem([string]$r.Input)
            foreach ($v in @($r.AssetId, $r.Serial, (Format-SolarWindsNow $r.Asset), $r.Will, $r.Why, $r.Note)) { [void]$it.SubItems.Add([string]$v) }
            $it.Tag = $r
            $it.Checked = [bool]$r.Send
            if ($r.Note -like 'NOT UPDATED*') { $it.ForeColor = [System.Drawing.Color]::Firebrick }
            elseif (-not $r.Send -and $r.Checked) { $it.ForeColor = [System.Drawing.Color]::Gray }
            [void]$u.List.Items.Add($it)
        }
        $u.List.EndUpdate()
    }
    $u.DoAdd = {
        param($u, [string[]]$Values)
        $seen = @{}; foreach ($r in $u.Rows) { $seen[$r.Input.ToUpperInvariant()] = $true }
        $n = 0
        foreach ($v in @($Values | ForEach-Object { "$_" -split "`r?`n" } | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
            if ($seen.ContainsKey($v.ToUpperInvariant())) { continue }
            $seen[$v.ToUpperInvariant()] = $true
            $t = Resolve-ManageTarget $v
            [void]$u.Rows.Add(@{ Input = $v; AssetId = [string]$t.AssetId; Serial = [string]$t.Serial; Asset = $null; Now = ''; New = ''; Why = ''; Send = $false; Note = 'Not checked yet.'; Checked = $false })
            $n++
        }
        & $u.Fill $u
        & $u.Tell $u "$n added; $($u.Rows.Count) in the list. Click Check SolarWinds."
    }
    $u.DoCheck = {
        param($u)
        if (-not (Test-SolarWindsReady)) { & $u.Tell $u 'Not signed in to SolarWinds: Setup > SolarWinds sign-in...'; return }
        $status = if ($u.Mode.SelectedIndex -eq 1) { 'Disposed' } else { '' }
        $i = 0
        for ($k = 0; $k -lt $u.Rows.Count; $k++) {
            $i++
            & $u.Tell $u "Reading $i of $($u.Rows.Count) from SolarWinds..."
            $r = Get-SolarWindsPlanRow -Value $u.Rows[$k].Input -Status $status -Touch:([bool]$u.Date.Checked)
            $r.Checked = $true
            $u.Rows[$k] = $r
        }
        & $u.Fill $u
        $go = @($u.Rows | Where-Object { $_.Send }).Count
        $miss = @($u.Rows | Where-Object { -not $_.Asset }).Count
        & $u.Tell $u "Checked $($u.Rows.Count): $go to update (ticked), $miss not found in SolarWinds or not readable, the rest already right or left alone. Nothing was changed."
    }
    $u.DoSend = {
        param($u, [switch]$Yes)
        $todo = @(foreach ($it in $u.List.Items) { if ($it.Checked -and $it.Tag.Asset -and $it.Tag.Will -and $it.Tag.Now -notin $script:SolarWindsProtected) { $it.Tag } })
        if (-not $todo.Count) { & $u.Tell $u 'Nothing ticked to update. Check SolarWinds first.'; return }
        if (-not $Yes -and -not $script:UiTest) {
            $by = ($todo | Group-Object { $_.Will } | ForEach-Object { "$($_.Count): $($_.Name)" }) -join '; '
            $ans = [System.Windows.Forms.MessageBox]::Show($u.Form, "Change $($todo.Count) assets in SolarWinds?`r`n`r`n$by", 'Update SolarWinds', 'YesNo', 'Question')
            if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        }
        $ok = 0; $bad = 0; $i = 0
        foreach ($r in $todo) {
            $i++
            & $u.Tell $u "Updating $i of $($todo.Count)..."
            if ((Invoke-SolarWindsPlanRow $r).Ok) { $ok++ } else { $bad++ }
        }
        & $u.Fill $u
        & $u.Tell $u "Updated $ok in SolarWinds$(if ($bad) { "; $bad NOT updated (red: see Note)" }). Every change is in data\solarwinds-changes.csv."
    }
    $u.AddBtn.Add_Click({ $x = $this.FindForm().Tag; & $x.DoAdd $x @($x.Scan.Text); $x.Scan.Clear() })
    $u.Scan.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; $x = $s.FindForm().Tag; & $x.DoAdd $x @($s.Text); $s.Clear() } })
    $u.Every.Add_Click({ $x = $this.FindForm().Tag; & $x.DoAdd $x @($script:AssignedById.Keys | Sort-Object) })
    $u.Check.Add_Click({ $x = $this.FindForm().Tag; & $x.DoCheck $x })
    $u.Clear.Add_Click({ $x = $this.FindForm().Tag; $x.Rows.Clear(); & $x.Fill $x; & $x.Tell $x '' })
    $u.Send.Add_Click({ $x = $this.FindForm().Tag; & $x.DoSend $x })
    $u.Date.Add_CheckedChanged({ $x = $this.FindForm().Tag; foreach ($r in $x.Rows) { $r.Send = $false; $r.Note = 'Not checked yet.'; $r.Checked = $false; $r.Will = '' }; & $x.Fill $x; & $x.Tell $x 'Changed: click Check SolarWinds again.' })
    $u.Mode.Add_SelectedIndexChanged({ $x = $this.FindForm().Tag; foreach ($r in $x.Rows) { $r.Send = $false; $r.Note = 'Not checked yet.'; $r.Checked = $false; $r.Will = '' }; & $x.Fill $x; & $x.Tell $x 'Changed: click Check SolarWinds again.' })
    if (@($Lines).Count) { & $u.DoAdd $u $Lines }
    try {
        if ($Test) { $null = $dlg.Handle; & $Test $u; return $u }
        $o = if ($Owner) { $Owner } else { $form }
        [void]$dlg.ShowDialog($o)
    } finally { $dlg.Dispose() }
}

# Fix > SolarWinds: check and update...
if ($mnuFix) { [void]$mnuFix.DropDownItems.Add((New-MenuItem 'SolarWinds: check and update...' { $null = Show-SolarWindsWindow -Owner $form; Reset-Input })) }
