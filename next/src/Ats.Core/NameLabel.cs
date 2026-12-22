namespace Ats.Core;

/// <summary>
/// A label with any name and ID typed in: a preferred name, a replacement, a spare (Invoke-NameLabelPrint). Nothing is
/// checked against the student list, and nothing is recorded or kept.
/// </summary>
/// <param name="Barcode">"" when the ID can't be one that fits and scans. The ID is still printed.</param>
public sealed record NameLabel(string Name, string Id, int Copies, string Barcode)
{
    public const int MostCopies = 20;
    // What a label has room for, and the thinnest bar an ordinary printer and scanner manage.
    const double Room = 2.35, Usual = 0.013, Thinnest = 0.0075;

    public static NameLabel Make(string name, string id, int copies)
    {
        name = Words.Clean(name); id = Words.Clean(id);
        if (name == "") throw new RefusedException("Type the name to print.");
        if (id == "") throw new RefusedException("Type the ID to print.");
        if (name.Length > 60) throw new RefusedException("That name is too long for a label.");
        if (id.Length > 30) throw new RefusedException("That ID is too long for a label.");
        var bar = id.All(c => c is >= ' ' and <= '~') ? Math.Min(Usual, Room / Ats.Core.Barcode.Units(id)) : 0;
        return new(name, id, Math.Clamp(copies, 1, MostCopies), bar < Thinnest ? "" : Ats.Core.Barcode.Svg(id, bar, 0.42));
    }
}
