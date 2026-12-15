# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Compiled helpers (C#) for the few places where PowerShell itself is the
# slow part. Not run on its own.
#
#   AssetTagger.Native.Csv    reads a CSV file the way Import-Csv does, about
#                             twenty times faster: the saved copy of Google's
#                             Chromebook list (thousands of rows) is read with it.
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
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace AssetTagger.Native {
    public static class Csv {
        // Rows of fields, the header first. Quoted fields may hold commas,
        // quotes ("") and line breaks. Blank lines are skipped; a BOM is dropped.
        public static List<string[]> Parse(string text) {
            List<string[]> rows = new List<string[]>();
            List<string> row = new List<string>();
            StringBuilder sb = new StringBuilder();
            bool inQ = false, any = false, start = true;
            int i = 0, n = text == null ? 0 : text.Length;
            if (n > 0 && text[0] == '\uFEFF') i = 1;
            while (i < n) {
                char c = text[i];
                if (inQ) {
                    if (c == '"') {
                        if (i + 1 < n && text[i + 1] == '"') { sb.Append('"'); i += 2; continue; }
                        inQ = false; i++; continue;
                    }
                    sb.Append(c); i++; continue;
                }
                // As Import-Csv: spaces and tabs before a field are dropped.
                if (start && (c == ' ' || c == '\t')) { i++; continue; }
                start = false;
                if (c == '"') { inQ = true; any = true; i++; continue; }
                if (c == ',') { row.Add(sb.ToString()); sb.Length = 0; any = true; start = true; i++; continue; }
                if (c == '\r' || c == '\n') {
                    if (c == '\r' && i + 1 < n && text[i + 1] == '\n') i++;
                    i++;
                    if (any || sb.Length > 0 || row.Count > 0) { row.Add(sb.ToString()); rows.Add(row.ToArray()); }
                    row.Clear(); sb.Length = 0; any = false; start = true;
                    continue;
                }
                sb.Append(c); any = true; i++;
            }
            if (any || sb.Length > 0 || row.Count > 0) { row.Add(sb.ToString()); rows.Add(row.ToArray()); }
            return rows;
        }

        public static List<string[]> ReadRows(string path) {
            return Parse(File.ReadAllText(path, Encoding.UTF8));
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
