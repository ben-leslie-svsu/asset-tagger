using System.Runtime.Versioning;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// What opens the Sheets, in a file of its own beside the database, so it is in no backup of the records: Google's
/// permission, and the key of each Sheet. On Windows only this Windows user can read it (DPAPI). Elsewhere it is a file
/// only this user may open. The passphrase itself isn't kept anywhere.
/// </summary>
sealed class SheetKeys(string folder)
{
    sealed record Kept(string Account, string Permission, Dictionary<string, string> Keys);

    string File => Path.Combine(folder, "google-sheets.key");
    readonly Lock _gate = new();
    Kept? _kept;
    /// <summary>The file there couldn't be opened, and isn't what is in use: it is kept beside the next one, not saved over.</summary>
    bool _unreadable;
    static readonly Kept Empty = new("", "", []);

    /// <summary>Null when the file couldn't be read just now (busy, or locked by a backup or virus check): asked again next time.</summary>
    Kept? Read()
    {
        if (_kept != null) return _kept;
        byte[] file;
        try { if (!System.IO.File.Exists(File)) return _kept = Empty; file = System.IO.File.ReadAllBytes(File); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
        try { return _kept = JsonSerializer.Deserialize<Kept>(Open(file)) is { Account: not null, Permission: not null, Keys: not null } k ? k : throw new JsonException("Nothing in it."); }
        // From another computer or user, or damaged: it has to be allowed again.
        catch (Exception e) when (e is CryptographicException or JsonException) { _unreadable = true; return _kept = Empty; }
    }

    Kept Now => Read() ?? Empty;

    public string Account { get { lock (_gate) return Now.Account; } }
    public string Permission { get { lock (_gate) return Now.Permission; } }
    public byte[]? Key(string sheet) { lock (_gate) return Now.Keys.TryGetValue(sheet, out var k) ? Convert.FromBase64String(k) : null; }
    public void Allow(string account, string permission) => Save(k => k with { Account = account, Permission = permission });
    public void Keep(string sheet, byte[] key) => Save(k => k with { Keys = new(k.Keys) { [sheet] = Convert.ToBase64String(key) } });
    public void Forget(string sheet) => Save(k => k with { Keys = k.Keys.Where(x => x.Key != sheet).ToDictionary() });

    void Save(Func<Kept, Kept> change)
    {
        lock (_gate)
        {
            // Not over a file that couldn't be read just now: Google's permission and every Sheet's key would be lost.
            var next = change(Read() ?? throw new RefusedException("What opens the Sheets can't be read just now, so nothing was changed. Try again in a moment."));
            var part = File + ".part";
            try
            {
                var o = new FileStreamOptions { Mode = FileMode.Create, Access = FileAccess.Write };
                if (!OperatingSystem.IsWindows()) { System.IO.File.Delete(part); o.UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite; }
                using (var f = new FileStream(part, o)) f.Write(Close(JsonSerializer.SerializeToUtf8Bytes(next)));
                if (_unreadable && System.IO.File.Exists(File)) System.IO.File.Copy(File, $"{File}.unreadable-{DateTime.Now:yyyyMMdd-HHmmss}", true);
                System.IO.File.Move(part, File, true);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { throw new RefusedException($"What opens the Sheet can't be saved: {e.Message}"); }
            (_kept, _unreadable) = (next, false);
        }
    }

    static byte[] Close(byte[] text) => OperatingSystem.IsWindows() ? Dpapi(text, true) : text;
    static byte[] Open(byte[] file) => OperatingSystem.IsWindows() ? Dpapi(file, false) : file;
    [SupportedOSPlatform("windows")]
    static byte[] Dpapi(byte[] b, bool close) => close ? ProtectedData.Protect(b, Encoding.UTF8.GetBytes("ATS sheets"), DataProtectionScope.CurrentUser) : ProtectedData.Unprotect(b, Encoding.UTF8.GetBytes("ATS sheets"), DataProtectionScope.CurrentUser);
}
