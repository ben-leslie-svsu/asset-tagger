namespace Ats.Core.Tests;

public sealed class BackupTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    string Folder => Path.Combine(Path.GetDirectoryName(_r.Db)!, "backups");

    [Fact]
    public void Only_when_something_changed()
    {
        Assert.NotEqual("", _r.Station.Backup()); Assert.Equal("", _r.Station.Backup()); _r.Restart(); Assert.Equal("", _r.Station.Backup());
        _r.Clock.Pass(5); _r.Scan("1000006", "31003"); Assert.NotEqual("", _r.Station.Backup()); _r.Station.Settings.SerialMustContain = "ABC"; Assert.NotEqual("", _r.Station.Backup()); Assert.NotEqual("", _r.Station.Backup(true));
        Assert.Equal(4, _r.Station.Backups().Count); Assert.Empty(Directory.GetFiles(Folder, "*.part"));
    }

    [Fact]
    public void Putting_one_back_and_going_back_again()
    {
        var before = _r.Everything(); var name = _r.Station.Backup(); _r.Clock.Pass(60);
        _r.Scan("1000006", "31003"); _r.Station.AddStaff("kai@example.org", "Kai Poe", "", ""); _r.Station.Settings.SerialMustContain = "ABC"; var after = _r.Everything(); _r.Clock.Pass(60);
        Assert.Equal("RECORDS PUT BACK", _r.Station.Restore(name).Main); Assert.Equal(before, _r.Everything()); Assert.Null(_r.Station.FindPerson("kai@example.org")); Assert.Equal("CND", _r.Station.Settings.SerialMustContain);
        _r.Restart(); Assert.Equal(before, _r.Everything()); Assert.Equal("ok", _r.Sql("PRAGMA integrity_check")); Assert.Equal("wal", _r.Sql("PRAGMA journal_mode"));
        _r.Scan("1000008", "31004"); Assert.Equal("HANDED OUT 31004", _r.Main);
        var kept = _r.Station.Backups().First(b => b.Name != name); _r.Station.Restore(kept.Name); Assert.Equal(after, _r.Everything()); Assert.NotNull(_r.Station.FindPerson("kai@example.org"));
    }

    [Fact]
    public void There_is_always_a_way_back()
    {
        var name = _r.Station.Backup(); _r.Clock.Pass(60); _r.Station.Restore(name); Assert.Equal(2, _r.Station.Backups().Count);
    }

    /// <summary>It opens, and most of it reads: only a full look finds the damage.</summary>
    [Fact]
    public void Damage_inside_is_found()
    {
        var path = Path.Combine(Folder, _r.Station.Backup()); var bytes = File.ReadAllBytes(path); var size = bytes[16] << 8 | bytes[17]; var damaged = 0;
        for (var page = 2; page < bytes.Length / size; page++)
        {
            var bad = (byte[])bytes.Clone(); Array.Fill(bad, (byte)0xA5, page * size, size); File.WriteAllBytes(path, bad); damaged++;
            Assert.Throws<RefusedException>(() => _r.Station.Restore(Path.GetFileName(path)));
        }
        Assert.True(damaged > 20);
    }

    [Fact]
    public void A_bad_one_changes_nothing()
    {
        var name = _r.Station.Backup(); var was = _r.Everything(); var bytes = File.ReadAllBytes(Path.Combine(Folder, name));
        File.WriteAllBytes(Path.Combine(Folder, "ats-20200101-000000.db"), bytes[..(bytes.Length / 2)]); File.WriteAllText(Path.Combine(Folder, "ats-20200102-000000.db"), "not a database");
        foreach (var bad in new[] { "ats-20200101-000000.db", "ats-20200102-000000.db", "ats-20200103-000000.db", "../ats.db", "" }) Assert.Throws<RefusedException>(() => _r.Station.Restore(bad));
        Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void The_newest_and_one_a_day_are_kept()
    {
        var now = new DateTime(2026, 12, 21, 12, 0, 0);
        static string N(DateTime t) => $"ats-{t:yyyyMMdd-HHmmss}.db";
        var names = Enumerable.Range(0, 100).SelectMany(d => new[] { N(now.AddDays(-d).AddHours(-1)), N(now.AddDays(-d).AddHours(-3)) }).ToList();
        var kept = names.Except(Station.Expired(names, 6, 10, now)).ToList();
        Assert.Equal(13, kept.Count); Assert.Equal(names.Take(6), kept.Take(6)); Assert.Equal(Enumerable.Range(3, 7).Select(d => N(now.AddDays(-d).AddHours(-1))), kept.Skip(6));
        Assert.Empty(Station.Expired(["notes.db", "ats-1.db"], 1, 0, now));
    }
}
