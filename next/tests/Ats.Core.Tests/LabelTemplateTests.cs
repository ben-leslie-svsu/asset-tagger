using System.IO.Compression;
using Ats.Hub;

namespace Ats.Core.Tests;

/// <summary>Browse, in Settings, Labels: the templates ATS can find by a short name.</summary>
public sealed class LabelTemplateTests : IDisposable
{
    readonly string _a = Directory.CreateTempSubdirectory("ats-lbx-a-").FullName, _b = Directory.CreateTempSubdirectory("ats-lbx-b-").FullName;
    public void Dispose() { Directory.Delete(_a, true); Directory.Delete(_b, true); }

    static void Lbx(string file, string width, params string[] objects)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        using var zip = ZipFile.Open(file, ZipArchiveMode.Create);
        using var w = new StreamWriter(zip.CreateEntry("label.xml").Open());
        w.Write($"""<pt:document><style:paper media="0" width="{width}pt" height="162pt" marginLeft="3.2pt"/>{string.Concat(objects.Select(o => $"""<pt:objectStyle objectName="{o}"/>"""))}</pt:document>""");
    }

    [Fact]
    public void Each_template_is_listed_once_with_its_tape_and_objects()
    {
        Lbx(Path.Combine(_a, "templates", "Brother", "student-label -75.lbx"), "51.2", "StudentID", "StudentIDBarcode", "StudentName");
        Lbx(Path.Combine(_b, "templates", "Brother", "student-label -75.lbx"), "68");      // the same name further on: not the one used
        Lbx(Path.Combine(_b, "templates", "Brother", "asset.lbx"), "68", "AssetID");
        File.WriteAllText(Path.Combine(_b, "templates", "Brother", "broken.lbx"), "not a template");
        var all = new Labels(true, [_a, _b, Path.Combine(_a, "nothing here")]).Templates();
        Assert.Equal([@"templates\Brother\student-label -75.lbx", @"templates\Brother\asset.lbx", @"templates\Brother\broken.lbx"], all.Select(t => t.Path.Replace('/', '\\')));
        var s = all[0];
        Assert.Equal(("student-label -75", _a, 18, 57), (s.Name, s.Folder, s.Tape, s.Length));
        Assert.Equal(["StudentID", "StudentIDBarcode", "StudentName"], s.Objects);
        Assert.Equal(24, all[1].Tape); Assert.Equal(["AssetID"], all[1].Objects);
        Assert.Equal(0, all[2].Tape); Assert.Empty(all[2].Objects);
    }
    [Fact]
    public void A_picked_file_is_saved_by_its_short_path_inside_a_folder_ATS_looks_in()
    {
        var labels = new Labels(false, [_a, _b]);
        var inB = Path.Combine(_b, "templates", "Brother", "asset.lbx");
        Lbx(inB, "68", "AssetID");
        Assert.Equal(Path.Combine("templates", "Brother", "asset.lbx"), labels.Setting(inB));
        var elsewhere = Path.Combine(Path.GetTempPath(), "ats-elsewhere.lbx");
        Assert.Equal(elsewhere, labels.Setting(elsewhere));
        Assert.Equal(Path.Combine(_b, "templates", "Brother"), labels.PickFolder());
    }

    [Fact]
    public void A_leading_backslash_still_finds_the_template()
    {
        var labels = new Labels(false, [_a, _b]);
        var file = Path.Combine(_b, "templates", "Brother", "name.lbx");
        Lbx(file, "51.2", "StudentName");
        Assert.Equal(file, labels.Find(@"\templates\Brother\name.lbx"));
        Assert.Equal(file, labels.Find(@"templates\Brother\name.lbx"));
        Assert.Equal(file, labels.Find(file));
        Assert.Equal("", labels.Find(@"templates\Brother\gone.lbx"));
    }
}
