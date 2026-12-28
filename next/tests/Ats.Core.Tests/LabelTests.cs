using Ats.Data.Import;
using Ats.Hub;

namespace Ats.Core.Tests;

/// <summary>Brother labels: what is printed, what is recorded, and the profile taken from the station. Nothing here reaches a printer.</summary>
public sealed class LabelTests : IDisposable
{
    readonly Room _r = new();
    readonly string _dir = Directory.CreateTempSubdirectory("ats-labels").FullName;
    public void Dispose() { _r.Dispose(); Directory.Delete(_dir, true); }
    void Set(params (string Key, string Value)[] s) => _r.Desk.SaveSettings(s.ToDictionary(x => x.Key, x => x.Value));

    [Fact]
    public void A_printed_label_is_recorded_and_a_failed_one_is_not()
    {
        _r.Mode(ScanMode.Tag).Scan("5CND2001A"); var d = _r.Device("31015"); Assert.True(d.LabelNeeded); Assert.Equal(d.Id, _r.Desk.JustTagged);
        _r.Desk.LabelOutcome(d.Id, 1, "The printer didn't start."); Assert.Equal("LABEL NOT PRINTED", _r.Main); Assert.True(_r.Device("31015").LabelNeeded);
        _r.Desk.LabelOutcome(d.Id, 2, ""); Assert.Equal("LABEL PRINTED 31015", _r.Main); Assert.Contains("2 labels were sent", _r.Sub); Assert.False(_r.Device("31015").LabelNeeded);
        _r.Desk.LabelOutcome(d.Id, 1, ""); Assert.Equal("LABEL PRINTED 31015", _r.Main);   // a reprint
        _r.Desk.LabelOutcome(0, 1, ""); Assert.Equal("TEST LABEL PRINTED", _r.Main);
    }

    [Fact]
    public void Student_label_on_queues_the_students_label_at_each_hand_out_but_never_for_staff()
    {
        _r.Scan("1000008", "31004"); Assert.Equal("HANDED OUT 31004", _r.Main); Assert.Null(_r.Desk.JustHandedOut);   // off to start with
        _r.Desk.SetNameLabel(true); Assert.Equal("STUDENT LABELS ON", _r.Main); Assert.True(_r.Station.Settings.NameLabelAtHandOut);
        _r.Scan("1000007", "31003"); Assert.Equal("HANDED OUT 31003", _r.Main);
        var l = _r.Desk.JustHandedOut; Assert.NotNull(l); Assert.Equal("1000007", l.Id); Assert.Equal(1, l.Copies);
        _r.Desk.JustHandedOut = null;
        _r.Desk.NameLabelOutcome(""); Assert.Equal("HANDED OUT 31003", _r.Main);   // printed: the hand-out's banner stays
        _r.Desk.NameLabelOutcome("The printer didn't start."); Assert.Equal("STUDENT LABEL NOT PRINTED", _r.Main); Assert.Contains("hand-out itself is recorded", _r.Sub);
        _r.Station.AddStaff("kai@example.org", "Kai Poe", "", "");
        _r.Mode(ScanMode.Tag).Scan("5CND2001A"); _r.Mode(ScanMode.HandOut).Scan("kai@example.org", "31015"); Assert.Equal("HANDED OUT 31015", _r.Main); Assert.Null(_r.Desk.JustHandedOut);
        _r.Desk.SetNameLabelTemplate(@"templates\Brother\student-label-75.lbx"); Assert.Equal("STUDENT LABEL SIZE", _r.Main); Assert.Equal(@"templates\Brother\student-label-75.lbx", _r.Station.Settings.NameLabelTemplate);
        _r.Desk.SetNameLabelTemplate("label.txt"); Assert.Equal("NOT CHANGED", _r.Main);
        _r.Desk.SetNameLabel(false); Assert.Equal("STUDENT LABELS OFF", _r.Main); Assert.False(_r.Station.Settings.NameLabelAtHandOut);
    }

    [Fact]
    public void The_print_action_shows_once_a_template_is_set()
    {
        _r.Mode(ScanMode.Tag).Scan("5CND2001A"); var d = _r.Device("31015");
        Assert.DoesNotContain(_r.Desk.DeviceActions(d), a => a.Name == "print");
        Set(("LabelTemplate", "label.txt")); Assert.Equal("SETTINGS NOT SAVED", _r.Main);
        Set(("LabelTemplate", @"templates\Brother\small.lbx")); Assert.Equal("SETTINGS SAVED", _r.Main);
        Assert.Contains(_r.Desk.DeviceActions(_r.Device("31015")), a => a is { Name: "print", Text: "Print label", Main: true });
    }

    [Fact]
    public void A_label_job_has_the_template_found_and_the_objects_named()
    {
        var s = _r.Station.Settings; var real = new Labels(false, [_dir]);
        Assert.Contains("No label template", real.For(s, "31015", "5CND2001A").Error);
        Set(("LabelTemplate", "small.lbx"), ("LabelPrinter", "Label printer"), ("LabelCopies", "2"), ("LabelSerialBarcodeObject", ""));
        Assert.Contains("isn't there", real.For(_r.Station.Settings, "31015", "5CND2001A").Error);
        File.WriteAllText(Path.Combine(_dir, "small.lbx"), "");
        var (job, error) = real.For(_r.Station.Settings, "31015", "5CND2001A");
        Assert.Equal("", error); Assert.Equal((Path.Combine(_dir, "small.lbx"), "Label printer", 2), (job!.Template, job.Printer, job.Copies));
        Assert.Equal(["AssetID=31015", "AssetIDBarcode=31015", "Serial=5CND2001A"], job.Fields.Select(f => $"{f.Key}={f.Value}"));
        Set(("LabelAssetObject", ""), ("LabelAssetBarcodeObject", ""), ("LabelSerialObject", ""));
        Assert.Contains("nothing on it", real.For(_r.Station.Settings, "31015", "5CND2001A").Error);
    }

    [Fact]
    public void The_station_label_profile_in_use_is_carried_over()
    {
        var path = Path.Combine(_dir, "config.json");
        File.WriteAllText(path, """
            { "ActiveTemplate": "Small", "Templates": [
              { "Name": "Big", "Engine": "bpac", "TemplatePath": "big.lbx" },
              { "Name": "Small", "Engine": "bpac", "TemplatePath": "templates\\Brother\\small.lbx", "PrinterName": "Label printer", "Copies": 2,
                "AssetIdObjectName": "A", "AssetIdBarcodeObjectName": "AB", "SerialObjectName": "S", "SerialBarcodeObjectName": "" } ] }
            """);
        var s = LegacyConfig.Read(path).Station;
        Assert.Equal((@"templates\Brother\small.lbx", "Label printer", "2", "A", "AB", "S", ""),
            (s["LabelTemplate"], s["LabelPrinter"], s["LabelCopies"], s["LabelAssetObject"], s["LabelAssetBarcodeObject"], s["LabelSerialObject"], s["LabelSerialBarcodeObject"]));
        File.WriteAllText(path, """{ "ActiveTemplate": "Sheet", "Templates": [ { "Name": "Sheet", "Engine": "avery", "TemplatePath": "x" } ] }""");
        Assert.False(LegacyConfig.Read(path).Station.ContainsKey("LabelTemplate"));
    }
}
