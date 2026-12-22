namespace Ats.Core.Tests;

/// <summary>The admin log: every step, newest first, and what was undone.</summary>
public sealed class AdminLogTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();

    [Fact]
    public void Steps_are_there_newest_first_and_undone_ones_say_so()
    {
        var d = _r.Device("31003");
        _r.Desk.Do($"d{d.Id}", "missing"); _r.Desk.UndoLast();
        var all = _r.Station.AdminLog("");
        Assert.True(all[0].Undo); Assert.Equal("missing.missing", all[1].Action); Assert.True(all[1].Undone); Assert.Equal("31003", all[1].Asset);
        Assert.True(all.Zip(all.Skip(1)).All(x => x.First.Seq > x.Second.Seq));
        Assert.All(_r.Station.AdminLog("31003"), r => Assert.Equal("31003", r.Asset));
        Assert.Empty(_r.Station.AdminLog("100%_\\ nothing like it"));
        var page = _r.Station.AdminLog("", all[0].Seq, 1); Assert.Equal(all[1].Seq, Assert.Single(page).Seq);
    }
}
