# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Compiled helpers (C#) for the few places where PowerShell itself is the
# slow part. Not run on its own.
#
#   AssetTagger.Native.Csv    reads a CSV file the way Import-Csv does, about
#                             twenty times faster: the saved copy of Google's
#                             Chromebook list (thousands of rows) is read with it.
#                             Import-CsvFile and Find-CsvRows (one device's
#                             rows of a log) use it for the station's logs.
#   AssetTagger.Native.Index  the saved copy indexed by serial and by asset ID.
#   AssetTagger.Native.Pump   waits for something running on another thread
#                             while the windows keep painting. Only paint
#                             messages are handled meanwhile: clicks, keys and
#                             scans wait in order and are handled after, as
#                             they always were, so none is lost or run twice.
#
# Compiled once and kept in lib\.native\ (git-ignored), named by a hash of the
# source, so a change compiles again. If it can't be written there it is
# compiled in memory. If it can't be compiled at all the station works as
# before, only slower: every caller checks $script:NativeReady.
#
# Invoke-WebCall runs one web request (Invoke-RestMethod) on a background
# runspace and waits with Pump, so the window doesn't freeze or show "Not
# responding" while Google or Jamf answers. Invoke-GoogleRequest and
# Invoke-JamfRequest go through it.

$script:NativeSource = @'
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Management.Automation;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace AssetTagger.Native {
    public static class Csv {
        // Rows of fields, the header first, by Import-Csv's rules: spaces and
        // tabs before a field are dropped; a quote opens a quoted field only at
        // its start ("" inside is a quote; commas and line breaks are kept);
        // after the closing quote, spaces before the comma are dropped and any
        // other text is kept as it is; a quote inside an unquoted field is an
        // ordinary character. Blank lines are skipped; a BOM is dropped.
        public static List<string[]> Parse(string text) {
            List<string[]> rows = new List<string[]>();
            List<string> row = new List<string>();
            StringBuilder sb = new StringBuilder();
            StringBuilder pend = new StringBuilder();
            const int Start = 0, Quoted = 1, AfterQuote = 2, Plain = 3;
            int state = Start;
            bool any = false;
            int i = 0, n = text == null ? 0 : text.Length;
            if (n > 0 && text[0] == '\uFEFF') i = 1;
            while (i < n) {
                char c = text[i];
                if (state == Quoted) {
                    if (c == '"') {
                        if (i + 1 < n && text[i + 1] == '"') { sb.Append('"'); i += 2; continue; }
                        state = AfterQuote; pend.Length = 0; i++; continue;
                    }
                    sb.Append(c); i++; continue;
                }
                if (c == ',') {
                    row.Add(sb.ToString()); sb.Length = 0; pend.Length = 0; any = true; state = Start; i++; continue;
                }
                if (c == '\r' || c == '\n') {
                    if (c == '\r' && i + 1 < n && text[i + 1] == '\n') i++;
                    i++;
                    if (any || sb.Length > 0 || row.Count > 0) { row.Add(sb.ToString()); rows.Add(row.ToArray()); }
                    row.Clear(); sb.Length = 0; pend.Length = 0; any = false; state = Start;
                    continue;
                }
                if (state == Start) {
                    if (c == ' ' || c == '\t') { i++; continue; }
                    any = true;
                    if (c == '"') { state = Quoted; i++; continue; }
                    state = Plain; sb.Append(c); i++; continue;
                }
                if (state == AfterQuote) {
                    if (c == ' ' || c == '\t') { pend.Append(c); i++; continue; }
                    sb.Append(pend.ToString()); pend.Length = 0;
                    state = Plain; sb.Append(c); i++; continue;
                }
                sb.Append(c); any = true; i++;
            }
            if (any || sb.Length > 0 || row.Count > 0) { row.Add(sb.ToString()); rows.Add(row.ToArray()); }
            return rows;
        }

        // UTF-8 unless the file has another BOM (UTF-16), as Import-Csv reads.
        // Shared so a file another program has open can still be read.
        public static List<string[]> ReadRows(string path) {
            using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (StreamReader sr = new StreamReader(fs, Encoding.UTF8, true)) {
                return Parse(sr.ReadToEnd());
            }
        }

        // The header as Import-Csv names it: a blank name becomes H1, H2...
        static string[] Names(string[] head) {
            string[] h = new string[head.Length];
            int n = 0;
            for (int i = 0; i < head.Length; i++) h[i] = head[i].Length == 0 ? "H" + (++n) : head[i];
            return h;
        }

        // One row as Import-Csv makes it: a PSCustomObject, a string per
        // column, $null for a column the row is short of, extra fields dropped.
        static PSObject Row(string[] names, string[] f) {
            PSObject o = new PSObject();
            for (int c = 0; c < names.Length; c++) o.Properties.Add(new PSNoteProperty(names[c], c < f.Length ? f[c] : null));
            return o;
        }

        static int Col(string[] names, string name) {
            for (int i = 0; i < names.Length; i++) if (string.Equals(names[i], name, StringComparison.OrdinalIgnoreCase)) return i;
            return -1;
        }

        // Import-Csv -LiteralPath, the same objects.
        public static PSObject[] Objects(string path) {
            List<string[]> rows = ReadRows(path);
            if (rows.Count == 0) return new PSObject[0];
            string[] names = Names(rows[0]);
            PSObject[] o = new PSObject[rows.Count - 1];
            for (int r = 1; r < rows.Count; r++) o[r - 1] = Row(names, rows[r]);
            return o;
        }

        // Only the rows for one device: AssetID equal to assetId (case
        // ignored, as PowerShell's -eq), or Serial equal to serial once both
        // are trimmed and upper-cased. Blank values match nothing.
        public static PSObject[] Match(string path, string assetId, string serial) {
            List<string[]> rows = ReadRows(path);
            List<PSObject> o = new List<PSObject>();
            if (rows.Count == 0) return o.ToArray();
            string[] names = Names(rows[0]);
            int ia = Col(names, "AssetID"), isn = Col(names, "Serial");
            string a = assetId == null ? "" : assetId;
            string sk = serial == null ? "" : serial.Trim().ToUpperInvariant();
            for (int r = 1; r < rows.Count; r++) {
                string[] f = rows[r];
                bool hit = a.Length > 0 && ia >= 0 && ia < f.Length && string.Equals(f[ia], a, StringComparison.OrdinalIgnoreCase);
                if (!hit && sk.Length > 0 && isn >= 0 && isn < f.Length && f[isn].Trim().ToUpperInvariant() == sk) hit = true;
                if (hit) o.Add(Row(names, f));
            }
            return o.ToArray();
        }

        // Like Import-Csv: one hashtable per row, keyed by the header (case
        // ignored), every value a string ("" for a field the row lacks).
        // Columns named in Want are there even when the file lacks them.
        public static Hashtable[] ReadTable(string path, string[] want) {
            List<string[]> rows = ReadRows(path);
            if (rows.Count == 0) return new Hashtable[0];
            string[] head = rows[0];
            Hashtable[] outRows = new Hashtable[rows.Count - 1];
            for (int r = 1; r < rows.Count; r++) {
                string[] f = rows[r];
                Hashtable h = new Hashtable(head.Length + (want == null ? 0 : want.Length), StringComparer.OrdinalIgnoreCase);
                if (want != null) { foreach (string w in want) h[w] = ""; }
                for (int c = 0; c < head.Length; c++) {
                    if (head[c].Length == 0) continue;
                    h[head[c]] = c < f.Length ? f[c] : "";
                }
                outRows[r - 1] = h;
            }
            return outRows;
        }
    }

    public static class Index {
        static string Str(object o) { return o == null ? "" : o.ToString(); }

        // [ BySerial, ByAsset ]: upper-case keys. BySerial: the device;
        // ByAsset: a list of devices, deprovisioned ones left out.
        public static Hashtable[] BuildGoogle(Hashtable[] devices) {
            Hashtable bySerial = new Hashtable(devices.Length, StringComparer.OrdinalIgnoreCase);
            Hashtable byAsset = new Hashtable(devices.Length, StringComparer.OrdinalIgnoreCase);
            foreach (Hashtable d in devices) {
                if (d == null) continue;
                string s = Str(d["Serial"]).Trim().ToUpperInvariant();
                if (s.Length > 0) bySerial[s] = d;
                string a = Str(d["AssetId"]).Trim().ToUpperInvariant();
                if (a.Length > 0 && Str(d["Status"]) != "DEPROVISIONED") {
                    ArrayList l = byAsset[a] as ArrayList;
                    if (l == null) { l = new ArrayList(); byAsset[a] = l; }
                    l.Add(d);
                }
            }
            return new Hashtable[] { bySerial, byAsset };
        }
    }

    public static class Pump {
        [StructLayout(LayoutKind.Sequential)]
        struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam; public uint time; public int x; public int y; }
        [DllImport("user32.dll")] static extern bool PeekMessage(out MSG msg, IntPtr hWnd, uint min, uint max, uint remove);
        [DllImport("user32.dll")] static extern IntPtr DispatchMessage(ref MSG msg);
        const uint WM_PAINT = 0x000F, PM_REMOVE = 1;

        // Waits for the handle (timeoutMs < 0: no limit), painting the windows
        // meanwhile. True when it was signalled.
        public static bool Wait(WaitHandle handle, int timeoutMs) {
            Stopwatch sw = Stopwatch.StartNew();
            while (true) {
                if (handle.WaitOne(20)) return true;
                MSG m;
                int k = 0;
                while (k++ < 50 && PeekMessage(out m, IntPtr.Zero, WM_PAINT, WM_PAINT, PM_REMOVE)) DispatchMessage(ref m);
                if (timeoutMs >= 0 && sw.ElapsedMilliseconds > timeoutMs) return false;
            }
        }
    }
}
'@

function Initialize-Native {
    # Loads the compiled helpers (compiling them the first time). Sets
    # $script:NativeReady; never throws.
    $script:NativeReady = $false
    if ('AssetTagger.Native.Csv' -as [type]) { $script:NativeReady = $true; return }
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        $hash = -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($script:NativeSource))[0..7] | ForEach-Object { $_.ToString('x2') })
        $dir = Join-Path $script:AppRoot 'lib\.native'
        $dll = Join-Path $dir "AtsNative-$hash.dll"
        $loaded = $false
        if ([IO.File]::Exists($dll)) {
            try { Add-Type -Path $dll -ErrorAction Stop; $loaded = $true } catch { $loaded = $false }
        }
        if (-not $loaded) {
            try {
                if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -ErrorAction Stop }
                # Older builds are left for a station still running them; the newest is used.
                $tmp = "$dll.$PID.tmp"
                Add-Type -TypeDefinition $script:NativeSource -OutputAssembly $tmp -OutputType Library -ErrorAction Stop
                if (-not [IO.File]::Exists($dll)) { try { [IO.File]::Move($tmp, $dll) } catch { } }
                $use = if ([IO.File]::Exists($dll)) { $dll } else { $tmp }
                Add-Type -Path $use -ErrorAction Stop
                $loaded = $true
            } catch { $loaded = $false }
        }
        if (-not $loaded) { Add-Type -TypeDefinition $script:NativeSource -ErrorAction Stop }
        $script:NativeReady = [bool]('AssetTagger.Native.Csv' -as [type])
    } catch { $script:NativeReady = $false }
}

function Import-CsvFile([string]$Path) {
    # Import-Csv -LiteralPath, faster: the same objects (a string per column,
    # $null for a short row's missing ones) when the helpers are loaded.
    if ($script:NativeReady -and [IO.File]::Exists($Path)) { return [AssetTagger.Native.Csv]::Objects($Path) }
    return (Import-Csv -LiteralPath $Path)
}

function Find-CsvRows([string]$Path, [string]$AssetId = '', [string]$Serial = '') {
    # The rows of a log for one device: its AssetID, or its Serial (trimmed,
    # case ignored). Only those rows are made into objects, so it doesn't
    # slow down as the log grows. Nothing for a missing file.
    if (-not $Path -or -not [IO.File]::Exists($Path)) { return }
    if ($script:NativeReady) { return [AssetTagger.Native.Csv]::Match($Path, $AssetId, $Serial) }
    $sk = "$Serial".Trim().ToUpperInvariant()
    foreach ($r in @(Import-Csv -LiteralPath $Path)) {
        if (($AssetId -and "$($r.AssetID)" -eq $AssetId) -or ($sk -and "$($r.Serial)".Trim().ToUpperInvariant() -eq $sk)) { $r }
    }
}

function Read-CsvTable([string]$Path, [string[]]$Columns = @()) {
    # Import-Csv, faster: hashtables (every value a string) when the helpers
    # are loaded, else Import-Csv's objects. Either way $row.Column works.
    if ($script:NativeReady) { return [AssetTagger.Native.Csv]::ReadTable($Path, [string[]]$Columns) }
    return @(Import-Csv -LiteralPath $Path)
}

# ---------------------------------------------------------------- web calls

$script:WebRunspace = $null
$script:WebCallScript = {
    param([string]$Method, [string]$Uri, $Headers, $Body, [string]$ContentType, [int]$TimeoutSec)
    try {
        $a = @{ Method = $Method; Uri = $Uri; Headers = $Headers; TimeoutSec = $TimeoutSec; UseBasicParsing = $true }
        if ($null -ne $Body) { $a.Body = $Body }
        if ($ContentType) { $a.ContentType = $ContentType }
        $r = Invoke-RestMethod @a
        return @{ Ok = $true; Result = $r }
    } catch {
        $code = 0
        try { $code = [int]$_.Exception.Response.StatusCode } catch { }
        return @{ Ok = $false; Code = $code; Details = "$($_.ErrorDetails.Message)"; Message = "$($_.Exception.Message)" }
    }
}

function Invoke-WebCall {
    <#
        One web request: @{ Ok; Result } or @{ Ok = $false; Code; Details;
        Message } (Code 0: no answer). Never throws. Runs on a background
        runspace while the windows keep painting; inline when the helpers
        aren't loaded or $script:WebInline is set.
    #>
    param([string]$Method, [string]$Uri, $Headers = @{}, $Body = $null, [string]$ContentType = '', [int]$TimeoutSec = 30)
    $p = @{ Method = $Method; Uri = $Uri; Headers = $Headers; Body = $Body; ContentType = $ContentType; TimeoutSec = $TimeoutSec }
    if (-not $script:NativeReady -or $script:WebInline) { return (& $script:WebCallScript @p) }
    $ps = $null; $sent = $false
    try {
        $rs = $script:WebRunspace
        if (-not $rs -or $rs.RunspaceStateInfo.State -ne 'Opened' -or $rs.RunspaceAvailability -ne 'Available') {
            if ($rs) { try { $rs.Dispose() } catch { } }
            $rs = [runspacefactory]::CreateRunspace()
            $rs.Open()
            $script:WebRunspace = $rs
        }
        $ps = [PowerShell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($script:WebCallScript.ToString()).AddParameters($p)
        $ar = $ps.BeginInvoke()
        $sent = $true
        # Invoke-RestMethod gives up after TimeoutSec; this is a backstop.
        if (-not [AssetTagger.Native.Pump]::Wait($ar.AsyncWaitHandle, ($TimeoutSec + 30) * 1000)) {
            try { $ps.Stop() } catch { }
            return @{ Ok = $false; Code = 0; Details = ''; Message = "No answer within $($TimeoutSec + 30) seconds." }
        }
        $out = @($ps.EndInvoke($ar))
        if ($out.Count -and $out[-1] -is [hashtable] -and $out[-1].ContainsKey('Ok')) { return $out[-1] }
        $why = if ($ps.Streams.Error.Count) { "$($ps.Streams.Error[0])" } else { 'No answer.' }
        return @{ Ok = $false; Code = 0; Details = ''; Message = $why }
    } catch {
        # The background runspace failed. Before the request went out: once
        # more, inline. After: never again (a change must not be sent twice).
        if (-not $sent) { return (& $script:WebCallScript @p) }
        return @{ Ok = $false; Code = 0; Details = ''; Message = "$($_.Exception.Message)" }
    } finally {
        if ($ps) { try { $ps.Dispose() } catch { } }
    }
}

Initialize-Native
