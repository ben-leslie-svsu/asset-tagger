using System.Security.Cryptography;
using System.Text;

namespace Ats.Core;

/// <summary>
/// What goes in the Sheet is encrypted (AES-256-GCM) with a key made from the passphrase and the Sheet's own ID. A row
/// also only opens in the tab and at the number it was made for, so rows can't be changed, copied or put in another order.
/// </summary>
public sealed class SheetCipher
{
    const int Nonce = 12, Tag = 16;
    const string Mark = "ats2:";
    readonly byte[] _key;

    public SheetCipher(byte[] key) => _key = key.Length == 32 ? key : throw new RefusedException("The key to the Sheet is damaged. Connect to it again.");

    /// <summary>Slow on purpose: guessing passphrases takes as long, each time.</summary>
    public static byte[] KeyFrom(string passphrase, string sheet) => Rfc2898DeriveBytes.Pbkdf2(passphrase.Trim().Normalize(), Encoding.UTF8.GetBytes($"ATS sheet|{sheet}"), 600_000, HashAlgorithmName.SHA256, 32);

    /// <summary>In the Sheet, to tell whether another computer's passphrase is the same one. It says nothing about it.</summary>
    public string Check() => Convert.ToHexStringLower(HMACSHA256.HashData(_key, "ATS sheet check"u8));

    static byte[] Place(string tab, long seq) => Encoding.UTF8.GetBytes($"{tab}|{seq}");

    public string Lock(string tab, long seq, string text)
    {
        var plain = Encoding.UTF8.GetBytes(text); var all = new byte[Nonce + plain.Length + Tag];
        RandomNumberGenerator.Fill(all.AsSpan(0, Nonce));
        using var aes = new AesGcm(_key, Tag);
        aes.Encrypt(all.AsSpan(0, Nonce), plain, all.AsSpan(Nonce, plain.Length), all.AsSpan(Nonce + plain.Length), Place(tab, seq));
        return Mark + Convert.ToBase64String(all);
    }

    /// <summary>Null when it was changed, moved, or locked with another passphrase.</summary>
    public string? Open(string tab, long seq, string text)
    {
        if (!text.StartsWith(Mark, StringComparison.Ordinal)) return null;
        try
        {
            var all = Convert.FromBase64String(text[Mark.Length..]);
            if (all.Length < Nonce + Tag) return null;
            var plain = new byte[all.Length - Nonce - Tag];
            using var aes = new AesGcm(_key, Tag);
            aes.Decrypt(all.AsSpan(0, Nonce), all.AsSpan(Nonce, plain.Length), all.AsSpan(Nonce + plain.Length), plain, Place(tab, seq));
            return Encoding.UTF8.GetString(plain);
        }
        catch (Exception e) when (e is FormatException or CryptographicException) { return null; }
    }
}
