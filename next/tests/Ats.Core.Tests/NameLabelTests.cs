namespace Ats.Core.Tests;

public class NameLabelTests
{
    [Theory] [InlineData("  ", "X-1", "name")] [InlineData("Sam Example", "", "ID")]
    public void Both_are_needed(string name, string id, string why) => Assert.Contains(why, Assert.Throws<RefusedException>(() => NameLabel.Make(name, id, 1)).Message);

    [Fact]
    public void Any_name_and_id_tidied_and_at_most_twenty()
    {
        var l = NameLabel.Make(" Sammy  Example ", " NOT-ON-THE-LIST-9 ", 3); Assert.Equal((Words.Clean(" Sammy  Example "), "NOT-ON-THE-LIST-9", 3), (l.Name, l.Id, l.Copies));
        Assert.Equal((20, 1), (NameLabel.Make("A", "B", 99).Copies, NameLabel.Make("A", "B", 0).Copies)); Assert.Equal("Zo\u00eb", NameLabel.Make("Zo\u00eb", "1", 1).Name);
    }

    /// <summary>An ID barcode on a label is the same as on the ID sheet, thinner only when it has to be, and never cut off.</summary>
    [Fact]
    public void The_barcode_fits_or_is_left_out()
    {
        Assert.Equal(Barcode.Svg("9100001", 0.013, 0.42), NameLabel.Make("A", "9100001", 1).Barcode);
        double Wide(string id) => double.Parse(System.Text.RegularExpressions.Regex.Match(NameLabel.Make("A", id, 1).Barcode, "width=\"([0-9.]+)in").Groups[1].Value, System.Globalization.CultureInfo.InvariantCulture);
        Assert.InRange(Wide("NOT-ON-THE-LIST-9"), 2.3, 2.36); Assert.InRange(Wide(new string('8', 23)), 2.3, 2.36);
        Assert.Equal("", NameLabel.Make("A", new string('8', 30), 1).Barcode); Assert.Equal("", NameLabel.Make("A", "Caf\u00e9", 1).Barcode);
    }
}
