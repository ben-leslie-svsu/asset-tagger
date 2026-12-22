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

    Kept Now
    {
        get
        {
            if (_kept != null) return _kept;
            try { if (System.IO.File.Exists(File)) return _kept = JsonSerializer.Deserialize<Kept>(Open(System.IO.File.ReadAllBytes(File)))!; }
            // From another computer or user, or damaged: it has to be allowed again.
            catch (Exception e) when (e is CryptographicException or JsonException or IOException or UnauthorizedAccessException) { }
            return _kept = new("", "", []);
        }
    }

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
            var next = change(Now); var part = File + ".part";
            try
            {
                var o = new FileStreamOptions { Mode = FileMode.Create, Access = FileAccess.Write };
                if (!OperatingSystem.IsWindows()) { System.IO.File.Delete(part); o.UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite; }
                using (var f = new FileStream(part, o)) f.Write(Close(JsonSerializer.SerializeToUtf8Bytes(next)));
                System.IO.File.Move(part, File, true);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { throw new RefusedException($"What opens the Sheet can't be saved: {e.Message}"); }
            _kept = next;
        }
    }

    static byte[] Close(byte[] text) => OperatingSystem.IsWindows() ? Dpapi(text, true) : text;
    static byte[] Open(byte[] file) => OperatingSystem.IsWindows() ? Dpapi(file, false) : file;
    [SupportedOSPlatform("windows")]
    static byte[] Dpapi(byte[] b, bool close) => close ? ProtectedData.Protect(b, Encoding.UTF8.GetBytes("ATS sheets"), DataProtectionScope.CurrentUser) : ProtectedData.Unprotect(b, Encoding.UTF8.GetBytes("ATS sheets"), DataProtectionScope.CurrentUser);
}
