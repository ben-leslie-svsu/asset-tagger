using System.Security.Cryptography;
using Ats.Data.Import;

namespace Ats.Data.Tests;

public class ImportTests
{
    static string Unexplained(ImportRun run) => string.Join("\n", run.Checks.SelectMany(c => c.Differences.Where(d => !d.Explained).Select(d => $"{c.Topic}: {d.Key}: station {d.Station}, new {d.Database}")));

    static ImportRun Import(TempFolder tmp, params (string File, string Text)[] files)
    {
        var data = tmp.Sub("data");
        if (!files.Any(f => f.File == "assignments.csv")) files = [.. files, ("assignments.csv", Tags)];
        foreach (var (f, text) in files) { Directory.CreateDirectory(Path.GetDirectoryName(Path.Combine(data, f))!); File.WriteAllText(Path.Combine(data, f), text); }
        return ImportRun.Run(data, Path.Combine(tmp.Path, "out"));
    }

    static List<string> Query(TempFolder tmp, string sql)
    {
        using var cn = Database.Open(Path.Combine(tmp.Path, "out", ImportRun.DatabaseName));
        return [.. cn.Rows(sql).Select(r => string.Join("|", r))];
    }

    const string TagHead = "AssetID,Serial,Status,TimestampUtc,Operator,Notes\r\n";
    const string Tags = TagHead + "A1,S1,Assigned,2026-01-01T10:00:00Z,op,\r\nA2,S2,Assigned,2026-01-01T10:01:00Z,op,\r\n";
    const string IssueHead = "AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes\r\n";

    [Fact]
    public void Demo_records_match()
    {
        using var tmp = new TempFolder();
        var run = ImportRun.Run(Repo.DemoData, Path.Combine(tmp.Path, "out"));
        Assert.Equal(Outcome.Match, run.Outcome);
        Assert.Empty(run.Problems);
        Assert.Equal(["14"], Query(tmp, "SELECT count(*) FROM checkout WHERE ended_at IS NULL"));
    }

    [Theory]
    [InlineData(100, true), InlineData(200, true), InlineData(300, true), InlineData(400, false), InlineData(700, false), InlineData(1000, false), InlineData(1300, false)]
    public void Any_records_match_or_say_why(int firstSeed, bool clean)
    {
        for (var seed = firstSeed; seed < firstSeed + 40; seed++)
        {
            using var tmp = new TempFolder();
            var data = tmp.Sub("data");
            new MessyRecords(seed, clean).Write(data);
            var run = ImportRun.Run(data, Path.Combine(tmp.Path, "out"));
            Assert.True(run.Outcome == Outcome.Match, $"seed {seed}: {run.Outcome}\n{Unexplained(run)}\n{string.Join("\n", run.Problems.Where(p => p.Severity == Severity.Unknown))}");
            if (clean) Assert.True(run.Checks.All(c => c.Differences.Count == 0), $"seed {seed}");
        }
    }

    [Theory]
    [InlineData("UPDATE tag SET ended_at = 'x' WHERE id = (SELECT min(id) FROM tag WHERE ended_at IS NULL)", "Tags")]
    [InlineData("UPDATE checkout SET ended_at = 'x' WHERE id = (SELECT max(id) FROM checkout WHERE ended_at IS NULL AND kind = 'assigned')", Topics.Holders)]
    [InlineData("UPDATE checkout SET due_at = 'x' WHERE ended_at IS NULL AND kind = 'loan'", Topics.Loans)]
    [InlineData("UPDATE device SET condition = 'Lost' WHERE condition = 'Stolen'", Topics.Conditions)]
    [InlineData("UPDATE device SET returned = 1 - returned", Topics.Spares)]
    [InlineData("UPDATE device SET is_loaner = 1 - is_loaner", Topics.Loaners)]
    [InlineData("DELETE FROM cart_slot WHERE device_id = (SELECT min(device_id) FROM cart_slot)", Topics.Carts)]
    [InlineData("UPDATE device SET building_id = 1 + building_id % 2 WHERE building_id IS NOT NULL", Topics.Buildings)]
    [InlineData("UPDATE repair SET ticket = 'x'", "Repairs, details")]
    [InlineData("UPDATE missing SET ended_at = 'x'", Topics.Missing)]
    [InlineData("UPDATE person SET grade = '99'", "Students")]
    [InlineData("DELETE FROM legacy_row WHERE rowid = (SELECT max(rowid) FROM legacy_row)", "Rows kept, by file")]
    public void The_comparison_notices_a_wrong_database(string damage, string topic)
    {
        using var tmp = new TempFolder();
        var data = tmp.Sub("data");
        new MessyRecords(101, clean: true).Write(data);
        var rec = new LegacyRecords(Snapshot.Take(data, tmp.Sub("snap")));
        using var cn = Database.Open(Path.Combine(tmp.Path, "x.db"));
        var problems = Importer.Run(rec, cn);
        Assert.True(Comparison.Run(rec, new StationView(rec), cn, problems).Matches);
        Assert.True(cn.Run(damage) > 0);
        var after = Comparison.Run(rec, new StationView(rec), cn, problems);
        Assert.False(after.Matches);
        Assert.Contains(after.Checks, c => c.Topic == topic && c.Differences.Exists(d => !d.Explained));
    }

    [Fact]
    public void Importing_again_gives_the_same_database_and_leaves_the_station_alone()
    {
        using var tmp = new TempFolder();
        var data = tmp.Sub("data"); var output = Path.Combine(tmp.Path, "out");
        new MessyRecords(7).Write(data);
        string Hash() => string.Join(",", Directory.EnumerateFiles(data, "*", SearchOption.AllDirectories).Order().Select(f => Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(f)))));
        var before = Hash();
        List<string> Dump() => Query(tmp, "SELECT * FROM event ORDER BY seq").Concat(Query(tmp, "SELECT * FROM checkout ORDER BY id")).Concat(Query(tmp, "SELECT * FROM device ORDER BY id")).ToList();
        ImportRun.Run(data, output); var first = Dump();
        ImportRun.Run(data, output);
        Assert.Equal(first, Dump());
        Assert.Equal(before, Hash());
    }

    [Fact]
    public void A_student_with_two_devices_keeps_both_and_is_reported()
    {
        using var tmp = new TempFolder();
        var run = Import(tmp, ("issues.csv", IssueHead + "A1,S1,900001,Jo Test,Issued,2026-01-02T10:00:00Z,op,\r\nA2,S2,900001,Jo Test,Issued,2026-01-03T10:00:00Z,op,\r\n"));
        Assert.Equal(Outcome.Match, run.Outcome);
        Assert.Equal(["S1|0", "S2|1"], Query(tmp, "SELECT d.serial, c.one_per_person FROM checkout c JOIN device d ON d.id = c.device_id WHERE c.ended_at IS NULL ORDER BY 1"));
        Assert.Contains(run.Problems, p => p.Severity == Severity.Fix && p.Text.Contains("A1, A2"));
    }

    [Fact]
    public void An_asset_ID_that_loses_its_device_is_not_printed_again()
    {
        using var tmp = new TempFolder();
        var run = Import(tmp, ("asset_ids.csv", "AssetID\r\nA1\r\nA2\r\nA3\r\n"),
            ("assignments.csv", TagHead + "A1,S1,Assigned,2026-01-01T10:00:00Z,op,\r\nA2,S1,Assigned,2026-01-02T10:00:00Z,op,\r\n"));
        Assert.Equal(Outcome.Match, run.Outcome);
        Assert.Equal(["A1"], Query(tmp, "SELECT asset_id FROM asset_id WHERE hold IS NOT NULL"));
        Assert.Contains(run.Problems, p => p.Severity == Severity.Fix && p.Text.Contains("A1, A2"));
    }

    [Fact]
    public void A_relabelled_device_keeps_its_history()
    {
        using var tmp = new TempFolder();
        Import(tmp,
            ("assignments.csv", TagHead + "A1,S1,Assigned,2026-01-01T10:00:00Z,op,\r\nA1,S1,Void,2026-03-01T10:00:00Z,op,new label\r\nA9,S1,Assigned,2026-03-01T10:00:00Z,op,\r\n"),
            ("issues.csv", IssueHead + "A1,S1,900001,Jo Test,Issued,2026-01-02T10:00:00Z,op,\r\nA1,S1,900001,Jo Test,Returned,2026-02-02T10:00:00Z,op,\r\n"),
            ("return-reasons.csv", "EntryUtc,AssetID,StudentID,Reason,TimestampUtc,Operator\r\n2026-02-02T10:00:00Z,A1,900001,Moved away,2026-02-02T10:00:05Z,op\r\n"));
        Assert.Equal(["tag.assigned", "handout.issued", "handout.returned", "return-reason", "tag.void", "tag.assigned"], Query(tmp, "SELECT action FROM event JOIN device d ON d.id = device_id WHERE d.serial = 'S1' ORDER BY seq"));
        Assert.Equal(["Moved away"], Query(tmp, "SELECT return_reason FROM checkout"));
    }

    [Theory]
    [InlineData("issues.csv", IssueHead + "A1,S1,900001,Jo Test,Teleported,2026-01-02T10:00:00Z,op,\r\n")]
    [InlineData("issues.csv", "AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes,Mood\r\nA1,S1,900001,Jo Test,Issued,2026-01-02T10:00:00Z,op,,happy\r\n")]
    [InlineData("issues.csv", IssueHead + "A1,S1,900001,\"Jo Test,Issued,2026-01-02T10:00:00Z,op,\r\nA2,S2,900002,Al,Issued,2026-01-02T10:00:00Z,op,\r\n")]
    [InlineData("brand-new-feature.csv", "AssetID\r\nA1\r\n")]
    [InlineData("new-folder/x.csv", "AssetID\r\nA1\r\n")]
    public void Stops_at_anything_it_does_not_know(string file, string text)
    {
        using var tmp = new TempFolder();
        Assert.Equal(Outcome.Stopped, Import(tmp, (file, text)).Outcome);
    }

    [Fact]
    public void The_report_names_no_student()
    {
        using var tmp = new TempFolder();
        var data = tmp.Sub("data");
        new MessyRecords(11).Write(data);
        var run = ImportRun.Run(data, Path.Combine(tmp.Path, "out"));
        Assert.NotEmpty(run.Problems);
        Assert.DoesNotMatch(@"9000\d\d|Name9|example\.org", run.Report);
    }

    [Fact]
    public void Saved_sign_ins_are_never_copied()
    {
        using var tmp = new TempFolder();
        Import(tmp, ("google-signin.dat", "secret"), ("sheet-keys.txt", "secret"));
        Assert.DoesNotContain(Directory.EnumerateFiles(Path.Combine(tmp.Path, "out"), "*", SearchOption.AllDirectories), f => f.EndsWith(".dat") || f.EndsWith("sheet-keys.txt"));
    }

    [Fact]
    public void Refuses_the_stations_folder_a_git_folder_and_a_database_in_use()
    {
        using var tmp = new TempFolder();
        Import(tmp);
        var data = Path.Combine(tmp.Path, "data"); var output = Path.Combine(tmp.Path, "out");
        Assert.Throws<ImportException>(() => ImportRun.Run(data, Path.Combine(data, "new")));
        Assert.Throws<ImportException>(() => ImportRun.Run(data, tmp.Path));
        Assert.Throws<ImportException>(() => ImportRun.Run(data, Path.Combine(Repo.Root, "somewhere")));
        using (var cn = Database.Open(Path.Combine(output, ImportRun.DatabaseName))) cn.Run("UPDATE setting SET value = 'live' WHERE key = 'mode'");
        Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();
        var live = Path.Combine(output, ImportRun.DatabaseName); var bytes = File.ReadAllBytes(live);
        Assert.Throws<ImportException>(() => ImportRun.Run(data, output));
        Assert.Equal(bytes, File.ReadAllBytes(live));   // turned down without being opened for writing
        Assert.Throws<ImportException>(() => ImportRun.Run(tmp.Sub("empty"), Path.Combine(tmp.Path, "o2")));
    }
}
