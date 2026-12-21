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
#   AssetTagger.Native.Idle   seconds since the mouse or keyboard was last used
#                             (Test-StationIdle: background work waits for it).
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
using Microsoft.VisualBasic.FileIO;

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

    // What Build-PoolView knows while it fills the list's rows: the station's
    // tables (the same objects PowerShell uses, never changed here), the mode,
    // the pointer rows and the row looks. Any of the tables may be null.
    public class RowContext {
        public IDictionary AssignedById, WorkspaceRows, TypeBySerial, ConditionByAsset, FollowUpByAsset, FollowUpBySerial;
        public IDictionary IssuedByAsset, OldByAsset, ReturnedAssets, CartByAsset, ImportedIds, AssignedAt, FlaggedAssets;
        public IDictionary Pending, Sent, BySerial;
        public bool HasFollowUps, Google, HasGoogleCtx;
        public string DefaultType = "", ScanMode = "", NextFreeId, NextId;
        public System.Drawing.Color Done, Next, Flag, White, Ink;
        public System.Drawing.Font Font, FontBold;
        public int Filled;
    }

    // One row of the main list, filled as Update-RowItem fills it (same
    // texts, colours and fonts), for an ordinary row. A row with anything
    // unusual - a Google-only row, out of service, an import follow-up, in a
    // cart, waiting for its serial - is left untouched for Update-RowItem
    // (returns false), as is any row while Google's side isn't looked up.
    public static class Rows {
        static readonly StringComparer CI = StringComparer.CurrentCultureIgnoreCase;
        internal static bool Has(IDictionary d, string k) { return d != null && k != null && d.Contains(k); }
        static object Get(IDictionary d, string k) { return Has(d, k) ? d[k] : null; }
        internal static string Str(object o) {
            if (o == null) return "";
            PSObject p = o as PSObject; if (p != null) o = p.BaseObject;
            IFormattable f = o as IFormattable;
            return f != null ? f.ToString(null, System.Globalization.CultureInfo.InvariantCulture) : o.ToString();
        }
        internal static object Prop(object o, string name) {
            if (o == null) return null;
            IDictionary d = o as IDictionary; if (d != null) return d.Contains(name) ? d[name] : null;
            PSObject p = o as PSObject ?? PSObject.AsPSObject(o);
            PSPropertyInfo pi = p.Properties[name];
            return pi == null ? null : pi.Value;
        }

        // Format-ShortTime: 'Dec 11 9:42 AM' on this PC's clock; '' if unreadable.
        public static string ShortTime(string utc) {
            DateTime d;
            if (!DateTime.TryParse(utc ?? "", System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AssumeUniversal | System.Globalization.DateTimeStyles.AdjustToUniversal, out d)) return "";
            DateTime l = d.ToLocalTime();
            string fmt = l.Year == DateTime.Now.Year ? "MMM d h:mm tt" : "yyyy-MM-dd h:mm tt";
            return l.ToString(fmt, System.Globalization.CultureInfo.InvariantCulture);
        }

        // Update-Counters' tally, as Get-DeviceCondition and Test-SpareDevice
        // decide it: { pool devices tagged, spares, out of service, not collected }.
        public static int[] Counts(IDictionary assignedById, IDictionary conditionByAsset, IDictionary returnedAssets,
                                   IDictionary issuedByAsset, IDictionary cartByAsset, object[] pool) {
            int done = 0, spare = 0, outOf = 0, unc = 0;
            if (assignedById == null) return new int[] { 0, 0, 0, 0 };
            if (pool != null) {
                foreach (object o in pool) {
                    object x = o is PSObject ? ((PSObject)o).BaseObject : o;
                    if (x != null && assignedById.Contains(x)) done++;
                }
            }
            foreach (object ko in assignedById.Keys) {
                string k = Str(ko);
                object cond = null;
                if (Has(conditionByAsset, k)) {
                    cond = conditionByAsset[k];
                    string cs = Str(Prop(cond, "Serial"));
                    string now = Str(assignedById[k]);
                    if (cs.Length > 0 && now.Length > 0 && !string.Equals(cs, now, StringComparison.CurrentCultureIgnoreCase)) cond = null;
                }
                if (cond != null) {
                    if (string.Equals(Str(Prop(cond, "Status")), "NotCollected", StringComparison.CurrentCultureIgnoreCase)) unc++; else outOf++;
                } else if (Has(returnedAssets, k) && !Has(issuedByAsset, k) && !Has(cartByAsset, k)) spare++;
            }
            return new int[] { done, spare, outOf, unc };
        }

        public static bool TryFill(System.Windows.Forms.ListViewItem item, string id, RowContext c) {
            if (item == null || id == null || item.SubItems.Count < 9) return false;
            bool assigned = Has(c.AssignedById, id);
            if (!assigned && Has(c.WorkspaceRows, id)) return false;
            string serial = assigned ? Str(c.AssignedById[id]) : "";
            if (assigned && Has(c.ConditionByAsset, id)) {
                object cond = c.ConditionByAsset[id];
                string cs = Str(Prop(cond, "Serial"));
                if (!(cs.Length > 0 && serial.Length > 0 && !string.Equals(cs, serial, StringComparison.CurrentCultureIgnoreCase))) return false;
            }
            if (c.HasFollowUps && (Has(c.FollowUpByAsset, id) || (assigned && Has(c.FollowUpBySerial, serial)))) return false;
            if (Has(c.CartByAsset, id)) return false;
            if (!assigned && Has(c.OldByAsset, id)) return false;
            if (c.Google && assigned && !c.HasGoogleCtx) return false;

            bool issued = assigned && Has(c.IssuedByAsset, id);
            string type = "";
            if (assigned && c.TypeBySerial != null) {
                string k = serial.Trim().ToUpperInvariant();
                if (k.Length > 0 && c.TypeBySerial.Contains(k)) type = Str(c.TypeBySerial[k]);
                else type = c.DefaultType.Length > 0 ? c.DefaultType : "Chromebook";
            }
            string status;
            if (c.Google) status = issued ? "Assigned" : (assigned ? "Available" : "Not tagged");
            else if (assigned && Has(c.ReturnedAssets, id) && !Has(c.IssuedByAsset, id)) status = "Spare";
            else if (assigned) status = Has(c.ImportedIds, id) ? "Old list" : "Tagged";
            else status = "Available";

            string upd = "", lastUser = "", lastSync = "";
            if (c.Google) {
                if (assigned) {
                    if (Has(c.Pending, id)) upd = "Waiting since " + ShortTime(Str(Prop(c.Pending[id], "At")));
                    else if (Has(c.Sent, id)) upd = Str(Prop(c.Sent[id], "Kind")) + " " + ShortTime(Str(Prop(c.Sent[id], "At")));
                    string k = serial.Trim().ToUpperInvariant();
                    object d = (k.Length > 0 && Has(c.BySerial, k)) ? c.BySerial[k] : null;
                    if (d != null) {
                        lastUser = Str(Prop(d, "LastUser"));
                        string ls = Str(Prop(d, "LastSync"));
                        lastSync = ls.Length > 0 ? ShortTime(ls) : "";
                    }
                }
            } else if (assigned && Has(c.AssignedAt, id)) upd = Str(c.AssignedAt[id]);

            object iss = Get(c.IssuedByAsset, id);
            bool flagged = Has(c.FlaggedAssets, id);
            string who = iss != null ? Str(Prop(iss, "Name")) + " (" + Str(Prop(iss, "StudentId")) + ")"
                       : flagged ? Str(c.FlaggedAssets[id]) : "";

            item.SubItems[2].Text = serial;
            item.SubItems[8].Text = type;
            item.SubItems[3].Text = status;
            item.SubItems[4].Text = upd;
            item.SubItems[6].Text = lastUser; item.SubItems[7].Text = lastSync;
            item.SubItems[5].Text = who;

            // Set-RowStyle -Known, with no condition and no follow-up.
            item.ForeColor = c.Ink;
            if (flagged) { item.BackColor = c.Flag; item.Font = c.FontBold; }
            else if (string.Equals(c.ScanMode, "HandOut", StringComparison.CurrentCultureIgnoreCase)) {
                if (string.Equals(id, c.NextFreeId, StringComparison.CurrentCultureIgnoreCase)) { item.BackColor = c.Next; item.Font = c.FontBold; }
                else if (assigned) { item.BackColor = c.Done; item.Font = c.Font; }
                else { item.BackColor = c.White; item.Font = c.Font; }
            }
            else if (assigned) { item.BackColor = c.Done; item.Font = c.Font; }
            else if (string.Equals(id, c.NextId, StringComparison.CurrentCultureIgnoreCase)) { item.BackColor = c.Next; item.Font = c.FontBold; }
            else { item.BackColor = c.White; item.Font = c.Font; }
            c.Filled++;
            return true;
        }
    }

    // The record check at start-up (Get-RecordProblems): replays
    // assignments.csv and issues.csv and lists what doesn't add up, exactly as
    // the PowerShell version does - same wording, row numbers and order.
    // Comparisons ignore case, as PowerShell's do.
    public static class Records {
        static readonly StringComparer CI = StringComparer.CurrentCultureIgnoreCase;
        static bool Eq(string a, string b) { return string.Equals(a, b, StringComparison.CurrentCultureIgnoreCase); }
        class Rec { public long Row; public string[] Fields; }
        class Group { public string Name; public List<string> Members = new List<string>(); }

        // Each line with its line number, by TextFieldParser's rules (blank
        // lines skipped); Fields null for a line that cannot be read.
        static List<Rec> Read(string text) {
            List<Rec> list = new List<Rec>();
            if (text == null) return list;
            using (TextFieldParser p = new TextFieldParser(new StringReader(text))) {
                p.TextFieldType = FieldType.Delimited; p.SetDelimiters(","); p.HasFieldsEnclosedInQuotes = true; p.TrimWhiteSpace = false;
                while (!p.EndOfData) {
                    long row = p.LineNumber;
                    string[] f;
                    try { f = p.ReadFields(); } catch (Exception) { f = null; }
                    list.Add(new Rec { Row = row, Fields = f });
                }
            }
            return list;
        }

        static Hashtable Index(string[] head) {
            Hashtable ix = new Hashtable(CI);
            for (int i = 0; i < head.Length; i++) ix[(head[i] ?? "").Trim()] = i;
            return ix;
        }

        static string Col(string[] v, Hashtable ix, string name) {
            if (!ix.ContainsKey(name)) return "";
            int i = (int)ix[name];
            return i < v.Length ? (v[i] ?? "").Trim() : "";
        }

        static bool IsTime(string t) {
            DateTime d;
            return DateTime.TryParse(t, System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AssumeUniversal | System.Globalization.DateTimeStyles.AdjustToUniversal, out d);
        }

        static void Add(List<Hashtable> probs, string file, long row, string text) {
            Hashtable h = new Hashtable(StringComparer.OrdinalIgnoreCase);
            h["Key"] = file + "|" + row + "|" + text; h["File"] = file; h["Row"] = (int)row; h["Text"] = text;
            probs.Add(h);
        }

        // Group-Object: groups in the order their first member comes, case ignored.
        static List<Group> GroupBy(Hashtable table, Func<object, string> value) {
            List<Group> groups = new List<Group>();
            Dictionary<string, Group> by = new Dictionary<string, Group>(CI);
            foreach (object k in table.Keys) {
                string v = value(k) ?? "";
                Group g;
                if (!by.TryGetValue(v, out g)) { g = new Group { Name = v }; by[v] = g; groups.Add(g); }
                g.Members.Add((string)k);
            }
            return groups;
        }

        static List<string> Sorted(IEnumerable<string> items) { List<string> l = new List<string>(items); l.Sort(CI); return l; }
        static IEnumerable<string> Keys(Hashtable t) { foreach (object k in t.Keys) yield return (string)k; }

        public static List<Hashtable> Problems(string assignText, string assignFile, string issueText, string issueFile, string[] pool) {
            List<Hashtable> probs = new List<Hashtable>();
            string f = assignFile;
            List<Rec> recs = Read(assignText);
            Hashtable byId = new Hashtable(CI);
            Hashtable oldIds = new Hashtable(CI);
            if (recs.Count > 0) {
                string[] head = recs[0].Fields ?? new string[] { null };
                Hashtable ix = Index(head);
                foreach (string c in new string[] { "AssetID", "Serial", "Status", "TimestampUtc" }) if (!ix.ContainsKey(c)) Add(probs, f, 1, "The header has no '" + c + "' column.");
                for (int k = 1; k < recs.Count; k++) {
                    long n = recs[k].Row; string[] v = recs[k].Fields;
                    if (v == null) { Add(probs, f, n, "This line cannot be read (a stray quote mark?)."); continue; }
                    if (v.Length != head.Length) Add(probs, f, n, "Has " + v.Length + " columns instead of " + head.Length + " - was the file edited by hand?");
                    string a = Col(v, ix, "AssetID"), s = Col(v, ix, "Serial"), st = Col(v, ix, "Status"), t = Col(v, ix, "TimestampUtc");
                    if ((Eq(st, "Assigned") || Eq(st, "Void") || Eq(st, "Reprint")) && !IsTime(t)) Add(probs, f, n, "The time '" + t + "' is not a date.");
                    string nt = Col(v, ix, "Notes");
                    if (Eq(st, "Assigned") && (nt.StartsWith("imported from", StringComparison.OrdinalIgnoreCase) || nt.StartsWith("old list:", StringComparison.OrdinalIgnoreCase))) oldIds[a] = true;
                    if (Eq(st, "Assigned")) {
                        if (a == "" || s == "") { Add(probs, f, n, "An Assigned row with no asset ID or no serial."); continue; }
                        if (byId.ContainsKey(a)) {
                            if (Eq((string)byId[a], s)) Add(probs, f, n, a + " is assigned to " + s + " twice in a row.");
                            else Add(probs, f, n, a + " is assigned to " + s + " while it was still on " + byId[a] + " - there is no Void between them.");
                        }
                        byId[a] = s;
                    } else if (Eq(st, "Void")) {
                        if (!byId.ContainsKey(a)) Add(probs, f, n, "A Void for " + a + ", but " + a + " was not tagged at that point - its Assigned row is missing.");
                        else if (s != "" && !Eq((string)byId[a], s)) Add(probs, f, n, "A Void for " + a + " names serial " + s + ", but " + a + " was on " + byId[a] + ".");
                        byId.Remove(a);
                    } else if (!Eq(st, "Reprint")) {
                        Add(probs, f, n, "Unknown status '" + st + "' (expected Assigned, Void or Reprint).");
                    }
                }
                foreach (Group g in GroupBy(byId, delegate(object k) { return (string)byId[k]; })) {
                    if (g.Members.Count > 1) Add(probs, f, 0, "Serial " + g.Name + " is on more than one asset ID: " + string.Join(", ", Sorted(g.Members)) + ".");
                }
                if (pool != null && pool.Length > 0) {
                    Hashtable inPool = new Hashtable(CI);
                    foreach (string x in pool) inPool[x ?? ""] = true;
                    List<string> outside = new List<string>();
                    foreach (string k in Keys(byId)) if (!inPool.ContainsKey(k) && !oldIds.ContainsKey(k)) outside.Add(k);
                    outside = Sorted(outside);
                    if (outside.Count > 0) {
                        string eg = string.Join(", ", outside.GetRange(0, Math.Min(5, outside.Count))) + (outside.Count > 5 ? ", ..." : "");
                        Add(probs, f, 0, outside.Count + " tagged asset ID(s) are not in your asset ID list: " + eg + ". Fine if they came from an older list.");
                    }
                }
            }

            f = issueFile;
            recs = Read(issueText);
            Hashtable outTo = new Hashtable(CI);
            if (recs.Count > 0) {
                string[] head = recs[0].Fields ?? new string[] { null };
                Hashtable ix = Index(head);
                for (int k = 1; k < recs.Count; k++) {
                    long n = recs[k].Row; string[] v = recs[k].Fields;
                    if (v == null) { Add(probs, f, n, "This line cannot be read (a stray quote mark?)."); continue; }
                    if (v.Length != head.Length) Add(probs, f, n, "Has " + v.Length + " columns instead of " + head.Length + " - was the file edited by hand?");
                    string a = Col(v, ix, "AssetID"), sid = Col(v, ix, "StudentID"), nm = Col(v, ix, "StudentName");
                    string act = Col(v, ix, "Action"), t = Col(v, ix, "TimestampUtc");
                    if ((Eq(act, "Issued") || Eq(act, "Returned")) && !IsTime(t)) Add(probs, f, n, "The time '" + t + "' is not a date.");
                    if (Eq(act, "Issued")) {
                        if (outTo.ContainsKey(a)) { string[] o = (string[])outTo[a]; Add(probs, f, n, a + " is handed out to " + nm + " (" + sid + ") while it was still out to " + o[1] + " (" + o[0] + ") - no check-in between."); }
                        outTo[a] = new string[] { sid, nm };
                    } else if (Eq(act, "Returned")) {
                        if (!outTo.ContainsKey(a)) Add(probs, f, n, a + " is checked in, but it was not handed out.");
                        outTo.Remove(a);
                    } else {
                        Add(probs, f, n, "Unknown action '" + act + "' (expected Issued or Returned).");
                    }
                }
                foreach (Group g in GroupBy(outTo, delegate(object k) { return ((string[])outTo[k])[0]; })) {
                    if (g.Members.Count < 2) continue;
                    string[] first = (string[])outTo[g.Members[0]];
                    Add(probs, f, 0, first[1] + " (" + g.Name + ") has " + g.Members.Count + " devices: " + string.Join(", ", Sorted(g.Members)) + ".");
                }
                foreach (string a in Sorted(Keys(outTo))) {
                    if (!byId.ContainsKey(a)) { string[] o = (string[])outTo[a]; Add(probs, f, 0, a + " is out to " + o[1] + " (" + o[0] + ") but is not tagged."); }
                }
            }
            return probs;
        }
    }

    // Which of the station's rows belong to the OUs picked for Hand out and
    // Check in: Test-StationRowListed (21-Workspace.ps1) for many rows at
    // once, with the same rules - keep the two in step.
    public class ListedContext {
        public IDictionary AssignedById, StagedByAsset, PlaceByAsset, IssuedByAsset, Schools, BySerial;
        public string[] Ous;
        public bool Staging = true;
    }
    public static class Listing {
        static bool Has(IDictionary d, string k) { return Rows.Has(d, k); }
        static string Str(object o) { return Rows.Str(o); }
        static object Prop(object o, string n) { return Rows.Prop(o, n); }

        // Test-OuUnder: $Ou is $Top or inside it.
        public static bool OuUnder(string ou, string top) {
            string o = (ou ?? "").Trim().TrimEnd('/'), t = (top ?? "").Trim().TrimEnd('/');
            if (o.Length == 0 || t.Length == 0) return false;
            return string.Equals(o, t, StringComparison.CurrentCultureIgnoreCase) || o.StartsWith(t + "/", StringComparison.OrdinalIgnoreCase);
        }

        static object FindSchool(IDictionary schools, string name) {
            string t = (name ?? "").Trim();
            if (t.Length == 0 || schools == null) return null;
            if (schools.Contains(t)) return schools[t];
            foreach (object k in schools.Keys) if (string.Equals(Str(k), t, StringComparison.CurrentCultureIgnoreCase)) return schools[k];
            return null;
        }

        // The rows listed, in the order given (the objects as given).
        public static object[] Filter(object[] ids, ListedContext c) {
            List<object> keep = new List<object>();
            if (ids == null) return keep.ToArray();
            Dictionary<string, bool> memo = new Dictionary<string, bool>(StringComparer.Ordinal);
            foreach (object o in ids) if (Listed(Str(o), c, memo)) keep.Add(o);
            return keep.ToArray();
        }

        public static bool Listed(string id, ListedContext c) { return Listed(id, c, new Dictionary<string, bool>(StringComparer.Ordinal)); }

        static bool InList(string ou, ListedContext c, Dictionary<string, bool> memo) {
            string key = ou ?? "";
            bool r;
            if (memo.TryGetValue(key, out r)) return r;
            r = false;
            if (c.Ous != null) foreach (string t in c.Ous) if (OuUnder(key, t)) { r = true; break; }
            memo[key] = r;
            return r;
        }

        static bool Listed(string id, ListedContext c, Dictionary<string, bool> memo) {
            id = id ?? "";
            string sn = Has(c.AssignedById, id) ? Str(c.AssignedById[id]) : "";
            object staged = (id.Length > 0 && Has(c.StagedByAsset, id)) ? c.StagedByAsset[id] : null;
            object place = Has(c.PlaceByAsset, id) ? c.PlaceByAsset[id] : null;
            object st = (sn.Length > 0 && c.Staging && staged != null) ? FindSchool(c.Schools, Str(Prop(staged, "School"))) : null;
            string stTop = st != null ? Str(Prop(st, "Top")).Trim() : "";
            bool isOut = Has(c.IssuedByAsset, id);
            if (stTop.Length > 0 && !isOut) {
                // Test-StagingCurrent
                bool current = staged != null && (place == null || string.CompareOrdinal(Str(Prop(staged, "At")), Str(Prop(place, "At"))) > 0);
                if (current) return InList(stTop, c, memo);
            }
            if (sn.Length > 0 && c.BySerial != null) {
                string sk = sn.Trim().ToUpperInvariant();
                object g = Has(c.BySerial, sk) ? c.BySerial[sk] : null;
                if (g != null) { string gou = Str(Prop(g, "OU")); if (gou.Trim().Length > 0) return InList(gou, c, memo); }
            }
            if (place != null) {
                string pou = Str(Prop(place, "OU"));
                if (pou.Trim().Length > 0) return InList(pou, c, memo);
                object s = FindSchool(c.Schools, Str(Prop(place, "School")));
                if (s != null) { string top = Str(Prop(s, "Top")); if (top.Trim().Length > 0) return InList(top, c, memo); }
            }
            if (stTop.Length > 0) return InList(stTop, c, memo);
            return sn.Length > 0;
        }
    }

    public static class Idle {
        [StructLayout(LayoutKind.Sequential)] struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
        [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
        // Seconds since the last mouse or keyboard input in this session.
        public static double Seconds() {
            LASTINPUTINFO i = new LASTINPUTINFO();
            i.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
            if (!GetLastInputInfo(ref i)) return 1e6;
            return unchecked((uint)Environment.TickCount - i.dwTime) / 1000.0;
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

# Microsoft.VisualBasic: the record check's CSV parser. Drawing and Forms: the list rows.
$script:NativeRefs = @('Microsoft.VisualBasic', 'System.Drawing', 'System.Windows.Forms')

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
                Add-Type -TypeDefinition $script:NativeSource -ReferencedAssemblies $script:NativeRefs -OutputAssembly $tmp -OutputType Library -ErrorAction Stop
                if (-not [IO.File]::Exists($dll)) { try { [IO.File]::Move($tmp, $dll) } catch { } }
                $use = if ([IO.File]::Exists($dll)) { $dll } else { $tmp }
                Add-Type -Path $use -ErrorAction Stop
                $loaded = $true
            } catch { $loaded = $false }
        }
        if (-not $loaded) { Add-Type -TypeDefinition $script:NativeSource -ReferencedAssemblies $script:NativeRefs -ErrorAction Stop }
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
