using System.Globalization;
using System.Text;

namespace Ats.Data.Tests;

/// <summary>
/// Made-up station records with the damage real logs pick up: missing Voids,
/// one serial on two asset IDs, hand-outs with no check-in between, rows out of
/// order, odd capitals and spaces. The same seed gives the same records.
/// </summary>
sealed class MessyRecords(int seed, bool clean = false)
{
    readonly Random _rnd = new(seed);
    readonly Dictionary<string, StringBuilder> _files = [];
    DateTime _now = new(2025, 8, 20, 12, 0, 0, DateTimeKind.Utc);

    static readonly string[] Schools = ["North School", "South School", "Old Annex"];
    string Pick(params string[] of) => of[_rnd.Next(of.Length)];
    bool Chance(double p) => _rnd.NextDouble() < p;
    bool Mess(double p) => !clean && Chance(p);

    string Tick()
    {
        // Mostly forward, now and then the same second or a clock that is behind.
        _now = _now.AddSeconds(Mess(0.05) ? -_rnd.Next(5000) : _rnd.Next(4000));
        return _now.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
    }

    void Row(string file, params string[] f) =>
        _files[file].Append(string.Join(",", f.Select(v => "\"" + v.Replace("\"", "\"\"") + "\""))).Append("\r\n");
    void File(string file, string header) => _files[file] = new StringBuilder(header).Append("\r\n");

    string Case(string s) => Mess(0.03) ? s.ToLowerInvariant() : s;

    public void Write(string folder, int devices = 60, int steps = 900)
    {
        File("asset_ids.csv", "AssetID");
        File("schools.csv", "School,Grade,OU");
        File("students.csv", "StudentID,Name,Grade,Homeroom,Email,OU,GradeFrom");
        File("staff.csv", "Email,Name,School,Role");
        File("assignments.csv", "AssetID,Serial,Status,TimestampUtc,Operator,Notes");
        File("issues.csv", "AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes");
        File("return-reasons.csv", "EntryUtc,AssetID,StudentID,Reason,TimestampUtc,Operator");
        File("device-status.csv", "AssetID,Serial,Status,TimestampUtc,Operator,Notes");
        File("device-places.csv", "AssetID,Serial,StudentID,Action,School,Location,OU,TimestampUtc,Operator");
        File("device-staging.csv", "AssetID,Serial,School,TimestampUtc,Operator");
        File("device-types.csv", "Serial,Type,TimestampUtc,Operator,AssetID");
        File("carts.csv", "CartID,School,Name,OU,Slots");
        File("cart-log.csv", "TimestampUtc,AssetID,Serial,CartID,Slot,Action,Operator,Notes");
        File("cart-audits.csv", "TimestampUtc,CartID,Present,Missing,Wrong,Loose,Unknown,Operator");
        File("repairs.csv", "RepairID,Event,AssetID,Serial,StudentID,Problem,Ticket,LoanerAssetID,Outcome,TimestampUtc,Operator");
        File("loans.csv", "LoanId,Event,AssetID,Serial,StudentID,StudentName,DueUtc,TimestampUtc,Operator,Notes");
        File("loaner-pool.csv", "AssetID,Serial,Action,School,TimestampUtc,Operator,Notes");
        File("missing.csv", "AssetID,Serial,Event,StudentID,TimestampUtc,Operator,Notes");
        File("no-device.csv", "StudentID,Action,Reason,TimestampUtc,Operator");
        File("maintenance.csv", "AssetID,Serial,Type,TimestampUtc,Operator,Notes");
        File("maintenance-tickets.csv", "EntryUtc,AssetID,Serial,Type,Ticket,TimestampUtc,Operator");
        File("old-list.csv", "AssetID,Serial,StudentID,StudentName,StudentText,Source,Row,ImportedUtc");
        File("imports.csv", "ImportId,Action,TimestampUtc,Operator,Source,Tagged,HandedOut,Waiting,Notes");
        File("import-followups.csv", "ImportId,Row,AssetID,Serial,StudentText,Kind,NeedsHandOut,Problem,Source,TimestampUtc");
        File("google-changes.csv", "TimestampUtc,AssetID,Serial,DeviceID,Field,Before,After,Result,Operator");
        File("google-pending.csv", "TimestampUtc,AssetID,Serial,Action,Result,Error,Operator");
        File("solarwinds-pending.csv", "AssetID,Serial,State,TimestampUtc,Message");
        File("email-settings.csv", "Setting,Value");
        File("signin-history.csv", "Serial,Email,Days");
        File("audits/audit-20251001-0900.csv", "ScannedUtc,Operator,AssetID,Serial,StudentID,AtStation,GoogleStatus,Model,OsVersion,LastUsed,LastUser,LastSync,OU,Flags,LabelCheck");
        File("collections/collection-20260601-scans.csv", "ScannedUtc,AssetID,Serial,StudentID,Result,Operator");

        for (var i = 1; i <= devices + 20; i++) Row("asset_ids.csv", $"T{i:0000}");
        Row("schools.csv", Schools[0], "", "/Students/North"); Row("schools.csv", Schools[0], "6", "/Students/North/6");
        Row("schools.csv", Schools[1], "", "/Students/South"); Row("schools.csv", Schools[1].ToUpperInvariant(), "1st", "/Students/South/1");
        if (!clean) Row("schools.csv", "Wrong School", "", "no slash");
        var students = Enumerable.Range(1, devices).Select(i => $"{900000 + i}").ToArray();
        foreach (var s in students.SkipLast(5)) Row("students.csv", s, $"Test \"Nick\" Name{s}, Jr", $"{_rnd.Next(1, 13)}", "Room 1", $"{s}@example.org", "/Students/North", "");
        Row("staff.csv", "Pat.Tester@Example.org", "Pat Tester", Schools[0], "Teacher");
        Row("carts.csv", "C1", Schools[0], "Cart One", "", "30"); Row("carts.csv", "C2", Schools[1], "Cart Two", "/Carts", "10");
        Row("imports.csv", "I1", "Imported", Tick(), "op", "old.xlsx", "3", "1", "2", ""); Row("imports.csv", "I2", "Imported", Tick(), "op", "old2.xlsx", "3", "1", "2", "");
        Row("imports.csv", "I2", "Undone", Tick(), "op", "old2.xlsx", "3", "1", "2", "");
        Row("import-followups.csv", "I1", "4", "T0003", "", "Someone", "waiting", "yes", "no serial", "old.xlsx", Tick());
        Row("import-followups.csv", "I2", "4", "T0004", "", "Someone", "waiting", "yes", "no serial", "old2.xlsx", Tick());
        Row("old-list.csv", $"T{devices + 11:0000}", "", "900001", "A", "", "old.xlsx", "4", Tick()); Row("old-list.csv", "", "OLD00001", "", "", "B", "old.xlsx", "5", Tick());
        Row("old-list.csv", "", "OLD00002", "", "", "B", "old.xlsx", "6", Tick()); Row("old-list.csv", "", "OLD00002", "", "", "", "removed: tagged", "6", Tick());
        Row("email-settings.csv", "OfficeEmail", "office@example.org"); Row("signin-history.csv", "SN0001AA", "900001@example.org", "2000 2001");

        // tag: asset ID -> serial. out: asset ID -> student. Kept loosely, so that mistakes happen.
        var tag = new Dictionary<string, string>(); var held = new Dictionary<string, string>(); var loans = new Dictionary<string, (string Id, string Student)>();
        var pool = new HashSet<string>(); var cart = new Dictionary<string, (string Cart, int Slot)>(); var gone = new HashSet<string>(); var repairs = new Dictionary<string, string>(); var lost = new HashSet<string>();
        var nextTag = 0; var nextSerial = 0;
        string Serial() => $"SN{++nextSerial:0000}{Pick("AA", "BB")}";
        string Asset() => tag.Count == 0 ? "T9999" : tag.Keys.ElementAt(_rnd.Next(tag.Count));
        void Assign(string a, string s) { tag[a] = s; Row("assignments.csv", a, s, "Assigned", Tick(), "op", ""); if (Chance(0.5)) Row("device-staging.csv", a, s, Pick(Schools), Tick(), "op"); }

        for (var i = 0; i < devices / 2; i++) Assign($"T{++nextTag:0000}", Serial());
        for (var step = 0; step < steps; step++)
        {
            var a = Asset(); var sn = tag.GetValueOrDefault(a, "");
            var free = !held.ContainsKey(a) && !loans.ContainsKey(a) && !gone.Contains(a);
            switch (_rnd.Next(17))
            {
                case 0: case 1:
                    if (nextTag < devices) Assign($"T{++nextTag:0000}", Mess(0.08) ? sn : Serial());
                    break;
                case 2:
                    // The label is replaced: Void and Assigned, sometimes with the Void lost.
                    if ((!free || cart.ContainsKey(a) || pool.Contains(a) || repairs.ContainsKey(a) || lost.Contains(a)) && !Mess(0.3)) break;
                    if (nextTag >= devices) break;
                    if (!Mess(0.1)) { Row("assignments.csv", a, sn, "Void", Tick(), "op", "retagged"); tag.Remove(a); }
                    Assign(Mess(0.2) ? a : $"T{++nextTag:0000}", Mess(0.3) ? Serial() : sn);
                    break;
                case 3: case 4: case 5: case 6:
                {
                    if (!free && !Mess(0.05)) break;
                    var s = Chance(0.05) ? "pat.tester@example.org" : Pick(students);
                    if (held.ContainsValue(s) && !s.Contains('@') && !Mess(0.1)) break;
                    held[a] = s; var at = Tick();
                    Row("issues.csv", Case(a), sn, Mess(0.02) ? "" : s, $"Name {s}", "Issued", at, "op", Chance(0.1) ? "said \"ok\"\nthen left" : "");
                    Row("device-places.csv", a, sn, s, "Issued", Chance(0.8) ? Pick(Schools) : "", "Room 5", "/Students", at, "op");
                    break;
                }
                case 7: case 8: case 9:
                {
                    if (held.Count > 0 && Chance(0.7)) { a = held.Keys.ElementAt(_rnd.Next(held.Count)); sn = tag.GetValueOrDefault(a, ""); }
                    if (!held.Remove(a, out var s) && !Mess(0.05)) break;
                    var at = Tick();
                    Row("issues.csv", a, sn, s ?? "", "Name", "Returned", at, "op", Chance(0.1) ? "EXCEPTION: cracked" : "");
                    Row("device-places.csv", a, sn, "", "Returned", Pick(Schools), "", "/Students", at, "op");
                    if (Chance(0.4)) Row("return-reasons.csv", at, a, s ?? "", Pick("Damaged", "Moved away", ""), Tick(), "op");
                    break;
                }
                case 10:
                    if (held.ContainsKey(a) && !Mess(0.1)) break;
                    if (gone.Remove(a)) Row("device-status.csv", a, sn, "Spare", Tick(), "op", "fixed");
                    else if (!loans.ContainsKey(a)) { gone.Add(a); Row("device-status.csv", a, Mess(0.1) ? "" : sn, Pick("Broken", "Decommissioned", "NotCollected", "Stolen"), Tick(), "op", "note"); }
                    break;
                case 11:
                    if (pool.Contains(a) ? loans.ContainsKey(a) : !free) break;
                    var added = pool.Add(a); if (!added) pool.Remove(a);
                    Row("loaner-pool.csv", a, sn, added ? "Added" : "Removed", Pick(Schools), Tick(), "op", "");
                    break;
                case 12: case 13:
                {
                    if (pool.Count == 0) break;
                    a = pool.ElementAt(_rnd.Next(pool.Count)); sn = tag.GetValueOrDefault(a, "");
                    if (loans.TryGetValue(a, out var l))
                    {
                        if (Chance(0.3)) { Row("loans.csv", l.Id, "Due", a, sn, l.Student, "", "2026-09-09T20:00:00Z", Tick(), "op", ""); break; }
                        loans.Remove(a); Row("loans.csv", l.Id, "Back", a, sn, l.Student, "", "", Tick(), "op", "");
                        break;
                    }
                    if (held.ContainsKey(a) || gone.Contains(a)) break;
                    var s = Pick(students);
                    if (loans.Values.Any(x => x.Student == s) && !Mess(0.1)) break;
                    loans[a] = ($"L{step}", s); Row("loans.csv", $"L{step}", "Out", a, sn, s, "Name", "2026-01-01T20:00:00Z", Tick(), "op", Chance(0.2) ? "One-time loaner: x" : "");
                    break;
                }
                case 14:
                    if (cart.Remove(a, out var was)) { Row("cart-log.csv", Tick(), a, sn, was.Cart, $"{was.Slot}", "Out", "op", ""); break; }
                    var slot = (Cart: Pick("C1", "C2", Mess(0.05) ? "C9" : "C1"), Slot: _rnd.Next(1, 30));
                    if (cart.ContainsValue(slot) && !Mess(0.3)) break;
                    cart[a] = slot; Row("cart-log.csv", Tick(), a, sn, slot.Cart, $"{slot.Slot}", "In", "op", "");
                    break;
                case 15:
                    if (repairs.Remove(a, out var id)) { Row("repairs.csv", id, "Closed", a, sn, "", "", "", "", "Repaired", Tick(), "op"); break; }
                    repairs[a] = id = $"R{step}";
                    Row("repairs.csv", id, Mess(0.05) ? "Ready" : "Opened", a, sn, held.GetValueOrDefault(a, ""), "screen, cracked", "", "", "", Tick(), "op");
                    if (Chance(0.5)) Row("repairs.csv", id, Pick("Ticket", "Ready", "Warranty"), a, sn, "", "", "1234", "", "", Tick(), "op");
                    if (Chance(0.3)) Row("repairs.csv", id, "Loaner", a, sn, "", "", "", Asset(), "", Tick(), "op");
                    if (Chance(0.2)) Row("repairs.csv", id, "LoanerBack", a, sn, "", "", "", "", "", Tick(), "op");
                    break;
                case 16:
                    if (Chance(0.5)) lost.Add(a); else lost.Remove(a);
                    Row("missing.csv", a, sn, lost.Contains(a) ? "Missing" : "Found", held.GetValueOrDefault(a, ""), Tick(), "op", "");
                    Row("maintenance.csv", a, sn, "Cleaned", Tick(), "op", ""); Row("maintenance.csv", "", "NOTOURS123", "Audited", Tick(), "op", "audit-20251001-0900");
                    Row("device-types.csv", sn, Pick("iPad", "Chromebook"), Tick(), "op", a);
                    Row("no-device.csv", Pick(students), Pick("Skip", "Need"), "own laptop", Tick(), "op");
                    Row("google-pending.csv", Tick(), a, sn, "disable", Pick("pending", "done"), "offline", "op"); Row("solarwinds-pending.csv", a, sn, Pick("pending", "done"), Tick(), "offline");
                    Row("google-changes.csv", Tick(), a, sn, "id", "orgUnitPath", "/a", "/b", "done", "op");
                    Row("audits/audit-20251001-0900.csv", Tick(), "op", a, sn, "", "Handed out", "ACTIVE", "", "", "", "", "", "", "", "");
                    Row("collections/collection-20260601-scans.csv", Tick(), a, sn, "", "in", "op");
                    break;
            }
        }
        foreach (var (name, text) in _files)
        {
            var path = Path.Combine(folder, name); Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            System.IO.File.WriteAllText(path, text.ToString(), new UTF8Encoding(true));
        }
        System.IO.File.WriteAllText(Path.Combine(folder, "collections", "collection-20260601.json"), """{"Name":"Year end","Kind":"All","Expected":[]}""");
        System.IO.File.WriteAllText(Path.Combine(folder, "google-signin.dat"), "secret");
    }
}
