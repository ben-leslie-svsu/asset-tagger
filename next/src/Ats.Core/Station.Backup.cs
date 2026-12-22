using System.Globalization;
using System.Text.RegularExpressions;
using Ats.Data;
using Microsoft.Data.Sqlite;

namespace Ats.Core;

public sealed record BackupFile(string Name, DateTime When, long Bytes);

/// <summary>
/// Copies of the whole database, in a backups folder beside it: when ATS starts and stops, every few minutes if
/// something changed, and before a list is imported or a copy is put back (05-Backup.ps1).
/// </summary>
public sealed partial class Station
{
    string BackupFolder => Path.Combine(Folder, "backups");
    string _backedUp = "";

    [GeneratedRegex(@"^ats-(\d{8}-\d{6})\.db$")] private static partial Regex BackupName();
    static DateTime? BackupTime(string name) => BackupName().Match(name) is { Success: true } m && DateTime.TryParseExact(m.Groups[1].Value, "yyyyMMdd-HHmmss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var t) ? t : null;

    /// <summary>The newest first.</summary>
    public List<BackupFile> Backups() => !Directory.Exists(BackupFolder) ? [] :
        [.. new DirectoryInfo(BackupFolder).GetFiles("ats-*.db").Where(f => BackupTime(f.Name) != null).Select(f => new BackupFile(f.Name, BackupTime(f.Name)!.Value, f.Length)).OrderByDescending(b => b.Name, StringComparer.Ordinal)];

    /// <summary>Changes whenever the records or the settings do.</summary>
    static string State(SqliteConnection cn) => $"{cn.Scalar("SELECT max(seq) FROM event")}|{cn.Scalar("SELECT group_concat(key || '=' || value, char(10)) FROM (SELECT * FROM setting ORDER BY key)")}";

    /// <summary>Makes a copy if anything changed since the last one, or always. Returns its name, or "".</summary>
    public string Backup(bool always = false)
    {
        var state = State(_cn);
        if (_backedUp == "" && Backups() is [var newest, ..])
            try { using var last = ReadOnly(Path.Combine(BackupFolder, newest.Name)); _backedUp = State(last); } catch (SqliteException) { }
        if (!always && state == _backedUp) return "";

        Directory.CreateDirectory(BackupFolder);
        string name; var at = Now.LocalDateTime;
        do { name = $"ats-{at.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)}.db"; at = at.AddSeconds(1); } while (File.Exists(Path.Combine(BackupFolder, name)));
        var part = Path.Combine(BackupFolder, name + ".part");
        File.Delete(part);
        _cn.Run("VACUUM INTO ?1", part);
        File.Move(part, Path.Combine(BackupFolder, name), true);
        _backedUp = state;
        foreach (var old in Expired([.. Backups().Select(b => b.Name)], Settings.BackupKeep, Settings.BackupKeepDays, Now.LocalDateTime))
            try { File.Delete(Path.Combine(BackupFolder, old)); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        return name;
    }

    /// <summary>All but the newest ones, and the last of each day for a while (Get-ExpiredBackups).</summary>
    public static List<string> Expired(IReadOnlyList<string> names, int keep, int days, DateTime now)
    {
        var seen = new HashSet<DateTime>();
        return [.. names.OrderByDescending(n => n, StringComparer.Ordinal).Where((n, i) => BackupTime(n) is { } at && !(seen.Add(at.Date) && at.Date > now.Date.AddDays(-days)) && i >= keep)];
    }

    static SqliteConnection ReadOnly(string path)
    {
        var cn = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = path, Mode = SqliteOpenMode.ReadOnly, Pooling = false }.ToString());
        cn.Open();
        return cn;
    }

    /// <summary>Puts everything back as it was in a copy. How things are now is copied first, so this can be put back too.</summary>
    public Result Restore(string name)
    {
        if (Office) throw new RefusedException(ItDoesThat);
        var path = Path.Combine(BackupFolder, name);
        if (BackupTime(name) is not { } when || !File.Exists(path)) throw new RefusedException("That backup is not there any more.");
        string safety;
        // Opened before the copy is made: making one clears old ones away.
        using (var from = ReadOnly(path))
        {
            try { if (from.Scalar("PRAGMA quick_check") as string != "ok" || from.Scalar("SELECT value FROM setting WHERE key = 'mode'") as string != _cn.Scalar("SELECT value FROM setting WHERE key = 'mode'") as string || (long)from.Scalar("PRAGMA user_version")! > (long)_cn.Scalar("PRAGMA user_version")!) throw new RefusedException("That backup can't be used: it is damaged, or from another version of ATS. Nothing was changed."); }
            catch (SqliteException) { throw new RefusedException("That backup is damaged and can't be used. Nothing was changed."); }
            safety = Backup(true);
            from.BackupDatabase(_cn);
        }
        Database.Migrate(_cn);
        // The Sheet is further than these records: the front office is told how things stand from here.
        _cn.Run("UPDATE share SET fresh = 1"); ShareChecked.Clear(); _sentAt.Clear();
        _backedUp = "";
        Load(); SaveSignIn(SignedIn);
        using var c = new Change(this, _cn, always: true);
        c.Log("restored", null, null, $"as it was at {when.ToString("yyyy-MM-dd h:mm tt", CultureInfo.InvariantCulture)}", name);
        c.Commit();
        return new("RECORDS PUT BACK", $"Everything is as it was at {when.ToString("yyyy-MM-dd h:mm tt", CultureInfo.InvariantCulture)}. How it was just now is kept as the backup of {BackupTime(safety)!.Value.ToString("yyyy-MM-dd h:mm tt", CultureInfo.InvariantCulture)}, if you need to go back.", "warn");
    }
}
