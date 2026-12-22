using Ats.Hub;

namespace Ats.Core.Tests;

/// <summary>What opens the Sheets: losing it means a new Sheet, because the passphrase isn't kept.</summary>
public sealed class SheetKeysTests : IDisposable
{
    readonly string _dir = Directory.CreateTempSubdirectory("ats-keys-").FullName;
    string KeyFile => Path.Combine(_dir, "google-sheets.key");
    public void Dispose() => Directory.Delete(_dir, true);

    [Fact]
    public void A_file_that_is_busy_for_a_moment_is_never_saved_over()
    {
        var first = new SheetKeys(_dir); first.Allow("kim@example.org", "p"); first.Keep("sheet1", [1, 2, 3]);
        var keys = new SheetKeys(_dir);
        using (new FileStream(KeyFile, FileMode.Open, FileAccess.Read, FileShare.None))
        {
            Assert.Null(keys.Key("sheet1")); Assert.Equal("", keys.Account);
            Assert.Throws<RefusedException>(() => keys.Keep("sheet2", [4]));
        }
        Assert.Equal([1, 2, 3], keys.Key("sheet1")); Assert.Equal("kim@example.org", keys.Account);
        keys.Keep("sheet2", [4]); var again = new SheetKeys(_dir); Assert.Equal([1, 2, 3], again.Key("sheet1")); Assert.Equal([4], again.Key("sheet2"));
    }

    [Fact]
    public void A_file_that_cant_be_opened_is_kept_beside_the_new_one()
    {
        System.IO.File.WriteAllBytes(KeyFile, [9, 9, 9]);
        var keys = new SheetKeys(_dir); Assert.Null(keys.Key("sheet1")); Assert.Equal("", keys.Account);
        keys.Keep("sheet1", [1]);
        Assert.Equal([9, 9, 9], System.IO.File.ReadAllBytes(Assert.Single(Directory.GetFiles(_dir, "google-sheets.key.unreadable-*"))));
        Assert.Equal([1], new SheetKeys(_dir).Key("sheet1"));
        keys.Keep("sheet2", [2]); Assert.Single(Directory.GetFiles(_dir, "google-sheets.key.unreadable-*"));
    }
}
