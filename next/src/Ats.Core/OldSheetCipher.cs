using System.Security.Cryptography;
using System.Text;

namespace Ats.Core;

/// <summary>
/// The old station's shared Sheet ("ATS shared log"), encrypted exactly as the old station does it (lib\station\47-SheetSync.ps1),
/// so what ATS-Next puts in opens there. A row is AES-256-CBC with an HMAC-SHA256 check; the 64-byte key (32 to encrypt, 32 to
/// check) comes from the passphrase, salted with the Sheet's ID. The passphrase itself isn't kept.
/// </summary>
public sealed class OldSheetCipher
{
    const string Mark = "v1:";
    readonly byte[] _key;

    public OldSheetCipher(byte[] key) => _key = key.Length == 64 ? key : throw new RefusedException("The key to the old station's Sheet is damaged. Connect to it again.");

    /// <summary>As the old station makes it: PBKDF2 with SHA-1, 150,000 rounds. The passphrase as typed, not trimmed.</summary>
    public static byte[] KeyFrom(string passphrase, string sheet) =>
        Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(passphrase), Encoding.UTF8.GetBytes($"ATS shared sheet|{sheet}"), 150_000, HashAlgorithmName.SHA1, 64);

    ReadOnlySpan<byte> Crypt => _key.AsSpan(0, 32);
    ReadOnlySpan<byte> Sign => _key.AsSpan(32, 32);

    /// <summary>In the Sheet's _ats tab: the same on every station with the same passphrase.</summary>
    public string Check() => Convert.ToHexStringLower(HMACSHA256.HashData(Sign, "ATS shared sheet check"u8));

    /// <summary>The row's Key column: the old station adds a row only once, by this.</summary>
    public string RowKey(string line) => Convert.ToHexStringLower(HMACSHA256.HashData(Sign, Encoding.UTF8.GetBytes($"key|{line}")))[..24];

    public string Lock(string line)
    {
        using var aes = Aes.Create();
        aes.Key = Crypt.ToArray();
        var iv = RandomNumberGenerator.GetBytes(16);
        var body = iv.Concat(aes.EncryptCbc(Encoding.UTF8.GetBytes(line), iv, PaddingMode.PKCS7)).ToArray();
        return Mark + Convert.ToBase64String([.. body, .. HMACSHA256.HashData(Sign, body)]);
    }

    /// <summary>Null when it was changed, or made with another passphrase.</summary>
    public string? Open(string text)
    {
        if (!text.StartsWith(Mark, StringComparison.Ordinal)) return null;
        try
        {
            var all = Convert.FromBase64String(text[Mark.Length..]);
            if (all.Length < 64) return null;
            var body = all.AsSpan(0, all.Length - 32);
            if (!CryptographicOperations.FixedTimeEquals(HMACSHA256.HashData(Sign, body), all.AsSpan(all.Length - 32))) return null;
            using var aes = Aes.Create();
            aes.Key = Crypt.ToArray();
            return Encoding.UTF8.GetString(aes.DecryptCbc(body[16..], body[..16], PaddingMode.PKCS7));
        }
        catch (Exception e) when (e is FormatException or CryptographicException) { return null; }
    }

    /// <summary>A record line as the old station writes one: every field in quotes.</summary>
    public static string Line(IEnumerable<string> fields) => string.Join(',', fields.Select(f => "\"" + f.Replace("\"", "\"\"") + "\""));

    /// <summary>A tab's column names, from its header line.</summary>
    public static string[] Columns(string header) => [.. header.TrimStart('\uFEFF').Split(',').Select(c => c.Trim().Trim('"'))];
}
