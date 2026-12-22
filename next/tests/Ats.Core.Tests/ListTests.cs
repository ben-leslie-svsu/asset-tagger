using System.IO.Compression;
using System.Text;
using Ats.Data;

namespace Ats.Core.Tests;

public sealed class ListTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    static TableFile Csv(params string[] lines) => TableFile.Read("list.csv", Encoding.UTF8.GetBytes(string.Join("\r\n", lines)));
    ListPlan Plan(string kind, TableFile f, bool replace = false) => _r.Station.PlanList(kind, f, Station.GuessColumns(kind, f), replace);
    const string Head = "Student Number,Last Name,First Name,Grade Level,Homeroom Teacher";
    static readonly string[] Same = ["1000001,Lark,Ada,5,Room 1", "1000002,Moss,Ben,6,", "1000003,Reed,Cy,6,", "1000004,Holt,Dee,7,", "1000005,Voss,Eli,7,", "1000006,Marsh,Fay,8,"];

    [Fact]
    public void Columns_are_guessed()
    {
        var g = Station.GuessColumns("students", Csv(Head, Same[0])); Assert.Equal(("Student Number", "", "First Name", "Last Name", "Grade Level", "Homeroom Teacher", ""), (g["id"], g["name"], g["first"], g["last"], g["grade"], g["homeroom"], g["email"]));
        g = Station.GuessColumns("staff", Csv("Display Name,Email Address,Building,Job Title", "a,b,c,d")); Assert.Equal(("Email Address", "Display Name", "Building", "Job Title"), (g["email"], g["name"], g["school"], g["role"]));
        Assert.Equal("Asset #", Station.GuessColumns("assets", Csv("Room,Asset #", "1,2"))["asset"]);
    }

    [Fact]
    public void Nothing_happens_until_it_is_applied()
    {
        var was = _r.Station.PeopleRows(); var plan = Plan("students", Csv([Head, .. Same, "1000009,New,Nia,5,Room 1"])); Assert.Equal(7, plan.Count); Assert.StartsWith("7 students: 1 new, 6 on the list already, 2 no longer on it.", plan.Text);
        Assert.Equal(was, _r.Station.PeopleRows()); Assert.Empty(_r.Station.Backups());
        plan.Apply(); Assert.Equal("Nia New", _r.Station.FindPerson("1000009")!.Name); Assert.Null(_r.Station.FindPerson("1000008")); Assert.Single(_r.Station.Backups());
        _r.Scan("1000009", "31003"); Assert.Equal("1000009", _r.Holder("31003"));
        _r.Restart(); Assert.Equal("Nia New", _r.Station.FindPerson("1000009")!.Name);
    }

    [Fact]
    public void Somebody_who_left_keeps_their_device_on_the_record()
    {
        var plan = Plan("students", Csv([Head, .. Same[1..]])); Assert.True(plan.Warn); Assert.Contains(plan.Notes, n => n.Contains("Ada Lark (1000001) has 31001"));
        plan.Apply(); Assert.Equal("1000001", _r.Holder("31001")); Assert.Contains(_r.Station.PeopleRows(), p => p.Key == "1000001" && p.Status == "Left with a device");
        Assert.Single(_r.Station.Report("leavers", default, default).Rows);
        // Back on the list, they are who they were.
        Plan("students", Csv([Head, .. Same])).Apply(); Assert.Equal("Has a device", _r.Station.PeopleRows().Single(p => p.Key == "1000001").Status);
    }

    [Fact]
    public void Odd_rows_are_said_and_skipped()
    {
        var plan = Plan("students", Csv([Head, .. Same, ",No,Number,5,", "1000001,Larkin,Ada,5,", "1000002,Moss,Ben,6,", "x,Too,Short,5,", "31003,Same,As,5,", "1000010,,,5,"]));
        Assert.Equal(8, plan.Count); Assert.Collection(plan.Notes, n => Assert.Contains("no student ID", n), n => Assert.Contains("skipped: x", n), n => Assert.Contains("1 of them have DIFFERENT names: 1000001 (Ada Lark / Ada Larkin)", n), n => Assert.Contains("no name", n), n => Assert.Contains("also asset IDs: 31003", n));
        Assert.Throws<RefusedException>(() => Plan("students", Csv("Student ID,Name", "x,Ada")));
    }

    [Fact]
    public void What_the_file_lacks_stays_as_it_was()
    {
        Plan("students", Csv("ID,Name", "1000001,Ada B Lark")).Apply(); var ada = _r.Station.PeopleRows().Single(p => p.Key == "1000001"); Assert.Equal(("Ada B Lark", "Room 1"), (ada.Name, ada.Homeroom)); Assert.Contains("5", ada.Grade);
    }

    [Fact]
    public void Staff_stay_unless_the_list_is_replaced()
    {
        var f = Csv("Email,Name,School,Role", "Ann.Teal@Example.org,Ann Teal,South School,Teacher", "not an email,Bo,,", "<ann.teal@example.org>,Ann Again,,", "1000001@example.org,Ada Lark,,");
        var plan = Plan("staff", f); Assert.Equal(1, plan.Count); Assert.Equal(3, plan.Notes.Count); Assert.Contains(plan.Notes, n => n.Contains("a student's account")); plan.Apply(); Assert.Null(_r.Station.FindPerson("1000001@example.org") is { Staff: true } wrong ? wrong : null);
        Assert.Contains("South School", _r.Station.FindPerson("ann.teal@example.org")!.Info); Assert.NotNull(_r.Station.FindPerson("pat@example.org"));
        plan = Plan("staff", f, true); Assert.Contains(plan.Notes, n => n.Contains("Pat Quill")); plan.Apply(); Assert.NotNull(_r.Station.FindPerson("pat@example.org"));   // has 31012
        _r.Mode(ScanMode.CheckIn).Scan("31012", "pat@example.org"); Plan("staff", f, true).Apply(); Assert.Null(_r.Station.FindPerson("pat@example.org")); Assert.Equal(8, _r.Station.PeopleRows().Count(p => !p.Staff));
    }

    [Fact]
    public void One_staff_member()
    {
        Assert.Throws<RefusedException>(() => _r.Station.AddStaff("nobody", "No Body", "", "")); Assert.Throws<RefusedException>(() => _r.Station.AddStaff("1000001@example.org", "Ada Lark", "", ""));
        Assert.Equal("STAFF MEMBER ADDED", _r.Station.AddStaff(" Kai@Example.org ", "Kai Poe", "North School", "Aide").Main); _r.Scan("kai@example.org", "31003"); Assert.Equal("kai@example.org", _r.Holder("31003"));
        Assert.Equal("STAFF MEMBER CHANGED", _r.Station.AddStaff("kai@example.org", "Kai Poe", "South School", "Aide").Main);
    }

    [Fact]
    public void Asset_ids_go_on_the_end()
    {
        var plan = Plan("assets", Csv("Asset Tag", "32001", "32002", "32001", "31003", "31015")); Assert.Contains("2 new", plan.Text); Assert.Contains(plan.Notes, n => n.Contains("on a device already"));
        plan.Apply(); Assert.Equal(["31015", "31017", "31018", "32001", "32002"], _r.Station.FreeIds().Select(f => f.Asset)); Assert.Throws<RefusedException>(() => Plan("assets", Csv("Asset Tag", "32001")));
        Plan("assets", Csv("Asset Tag", "32002", "33001"), true).Apply(); Assert.Equal(["32002", "33001"], _r.Station.FreeIds().Select(f => f.Asset)); Assert.Equal("31001", _r.Device("5CND1001X").Asset);
    }

    [Fact]
    public void A_run_of_numbers()
    {
        _r.Station.PlanSequence("LSV-", "98", "5", "3", true).Apply(); Assert.Equal(["LSV-00098", "LSV-00099", "LSV-00100"], _r.Station.FreeIds().Select(f => f.Asset));
        foreach (var (start, digits, count) in new[] { ("x", "5", "3"), ("1", "13", "3"), ("1", "5", "0"), ("1", "5", "100001"), ("-1", "5", "1") }) Assert.Throws<RefusedException>(() => _r.Station.PlanSequence("L", start, digits, count, false));
    }

    [Theory] [InlineData("ID\tName\r\n1\tAda, L")] [InlineData("ID;Name\n1;\"Ada, L\"")] [InlineData("ID|Name\n\n1|Ada, L\n")] [InlineData("ID,Name\n1,\"Ada, L\"")]
    public void Files_come_in_many_ways(string text) { var f = TableFile.Read("x.txt", Encoding.UTF8.GetBytes(text)); Assert.Equal(["ID", "Name"], f.Columns); Assert.Equal(["1", "Ada, L"], Assert.Single(f.Rows)); }

    [Fact]
    public void Other_letters_and_bad_files()
    {
        Assert.Equal("Zoë", TableFile.Read("x.csv", [.. "ID,Name\n1,Zo"u8, 0xEB]).Rows[0][1]); Assert.Equal("Zoë", TableFile.Read("x.csv", [0xFF, 0xFE, .. Encoding.Unicode.GetBytes("ID,Name\n1,Zoë")]).Rows[0][1]);
        Assert.Equal(["ID", "ID (2)", "Column 3"], TableFile.Read("x.csv", "ID,ID,\n1,2,3"u8.ToArray()).Columns);
        foreach (var bad in new byte[][] { [], "ID,Name"u8.ToArray(), "ID,Name\n1,\"Ada"u8.ToArray(), [0xD0, 0xCF, 0x11, 0xE0, 1], [.. "PK"u8, 3, 4, 0, 0] }) Assert.Throws<InvalidDataException>(() => TableFile.Read("x", bad));
    }

    [Fact]
    public void Excel()
    {
        var ms = new MemoryStream();
        using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, true))
        {
            void Put(string path, string text) { using var w = new StreamWriter(zip.CreateEntry(path).Open()); w.Write(text); }
            const string m = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"";
            Put("xl/workbook.xml", $"<workbook {m} xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"A\" sheetId=\"1\" r:id=\"rId7\"/></sheets></workbook>");
            Put("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId7\" Type=\"x\" Target=\"worksheets/sheet1.xml\"/></Relationships>");
            Put("xl/sharedStrings.xml", $"<sst {m}><si><t>Student ID</t></si><si><r><t>Na</t></r><r><t>me</t></r></si></sst>");
            Put("xl/worksheets/sheet1.xml", $"<worksheet {m}><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"C1\" t=\"s\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>1.000001E6</v></c><c r=\"C2\" t=\"inlineStr\"><is><t>Ada Lark</t></is></c></row></sheetData></worksheet>");
        }
        var f = TableFile.Read("x.xlsx", ms.ToArray()); Assert.Equal(["Student ID", "Column 2", "Name"], f.Columns); Assert.Equal(["1000001", "", "Ada Lark"], Assert.Single(f.Rows));
    }
}
