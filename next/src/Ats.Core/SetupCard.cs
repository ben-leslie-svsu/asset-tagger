using System.Security.Cryptography;
using System.Text;

namespace Ats.Core;

/// <summary>The front office setup card: the school, the Sheet and the Sheet's passphrase, locked by a 6-digit code
/// that IT reads out. Shown as a QR code at IT, or saved to a USB stick. The code and the passphrase are kept nowhere.</summary>
public static class SetupCard
{
    public sealed record Card(string School, string Sheet, string Passphrase, DateTimeOffset Until);

    const string Start = "ATS1.";
    const int Rounds = 600_000;
    public static readonly TimeSpan Lasts = TimeSpan.FromHours(24);

    /// <summary>A passphrase nobody has to type: 128 random bits.</summary>
    public static string NewPassphrase() => Base64Url(RandomNumberGenerator.GetBytes(16));

    public static string NewCode() => RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6", System.Globalization.CultureInfo.InvariantCulture);

    /// <summary>"123 456": easier to read out.</summary>
    public static string Spaced(string code) => $"{code[..3]} {code[3..]}";

    public static bool Looks(string text) => text.Trim().StartsWith(Start, StringComparison.OrdinalIgnoreCase);

    public static string Make(Card c, string code)
    {
        var plain = Encoding.UTF8.GetBytes($"{c.School}\n{c.Sheet}\n{c.Passphrase}\n{c.Until.ToUnixTimeSeconds()}");
        var salt = RandomNumberGenerator.GetBytes(16); var nonce = RandomNumberGenerator.GetBytes(12);
        var sealedBytes = new byte[plain.Length]; var tag = new byte[16];
        using (var aes = new AesGcm(Key(code, salt), 16)) aes.Encrypt(nonce, plain, sealedBytes, tag);
        return Start + Base64Url([.. salt, .. nonce, .. tag, .. sealedBytes]);
    }

    public static Card Open(string text, string code, DateTimeOffset now)
    {
        code = Digits(code);
        if (code.Length != 6) throw new RefusedException("Type the 6-digit code IT read out with the card.");
        var t = text.Trim();
        if (!Looks(t)) throw new RefusedException("That isn't an ATS setup card. Scan the QR code on IT's screen, or use the file IT saved.");
        byte[] all;
        try { all = FromBase64Url(t[Start.Length..]); } catch (FormatException) { throw new RefusedException("The setup card didn't scan whole. Scan it again."); }
        if (all.Length < 45) throw new RefusedException("The setup card didn't scan whole. Scan it again.");
        var plain = new byte[all.Length - 44];
        try { using var aes = new AesGcm(Key(code, all[..16]), 16); aes.Decrypt(all[16..28], all[44..], all[28..44], plain); }
        catch (CryptographicException) { throw new RefusedException("That code doesn't open this setup card. Check the 6 digits with IT, or scan the card again."); }
        var p = Encoding.UTF8.GetString(plain).Split('\n');
        if (p.Length != 4 || !long.TryParse(p[3], out var until)) throw new RefusedException("That setup card can't be read. Ask IT for a new one.");
        var card = new Card(p[0], p[1], p[2], DateTimeOffset.FromUnixTimeSeconds(until));
        if (now > card.Until) throw new RefusedException($"That setup card ran out at {Words.LocalTime(card.Until.ToString("o"))}. Ask IT to make a new one: Settings, Sharing with front offices.");
        return card;
    }

    static byte[] Key(string code, byte[] salt) => Rfc2898DeriveBytes.Pbkdf2(Digits(code), salt, Rounds, HashAlgorithmName.SHA256, 32);

    static string Digits(string code) => new([.. code.Where(char.IsAsciiDigit)]);

    static string Base64Url(byte[] b) => Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    static byte[] FromBase64Url(string s)
    {
        s = s.Replace('-', '+').Replace('_', '/');
        return Convert.FromBase64String(s + new string('=', (4 - s.Length % 4) % 4));
    }

    // ------------------------------------------------------------ the USB stick

    const string FilePrefix = "ATS setup card";

    /// <summary>The roots of the USB sticks (and other removable drives) that are in.</summary>
    public static IReadOnlyList<string> RemovableRoots() =>
        [.. DriveInfo.GetDrives().Where(d => d.DriveType == DriveType.Removable && d.IsReady).Select(d => d.RootDirectory.FullName)];

    /// <summary>Saved to the first stick; returns where.</summary>
    public static string Save(string card, string school, IReadOnlyList<string> roots)
    {
        if (roots.Count == 0) throw new RefusedException("No USB stick was found. Put one in, then press Save to USB stick again.");
        var name = new string([.. school.Select(ch => Path.GetInvalidFileNameChars().Contains(ch) ? '-' : ch)]).Trim();
        var path = Path.Combine(roots[0], $"{FilePrefix} - {name}.txt");
        File.WriteAllText(path, card + "\n");
        return path;
    }

    /// <summary>The newest card on a stick, or null.</summary>
    public static (string Path, string Card)? Find(IReadOnlyList<string> roots)
    {
        foreach (var f in roots.SelectMany(r => { try { return Directory.GetFiles(r, FilePrefix + "*.txt"); } catch (IOException) { return []; } catch (UnauthorizedAccessException) { return []; } })
                     .OrderByDescending(File.GetLastWriteTimeUtc))
        {
            var text = File.ReadAllText(f).Trim();
            if (Looks(text)) return (f, text);
        }
        return null;
    }
}
