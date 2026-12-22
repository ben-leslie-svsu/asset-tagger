using System.Reflection;
using Microsoft.Data.Sqlite;

namespace Ats.Data;

/// <summary>Opens an ATS database and brings its tables up to date.</summary>
public static class Database
{
    public static SqliteConnection Open(string path)
    {
        var cn = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = path, ForeignKeys = true, Pooling = false }.ToString());
        cn.Open();
        Migrate(cn);
        return cn;
    }

    /// <summary>The numbered .sql files in Migrations, each run once, in order: brings an older database up to this version.</summary>
    public static void Migrate(SqliteConnection cn)
    {
        var asm = Assembly.GetExecutingAssembly();
        var steps = asm.GetManifestResourceNames().Where(n => n.EndsWith(".sql", StringComparison.Ordinal))
            .Select(n => (Number: int.Parse(n[..3]), Name: n)).OrderBy(s => s.Number).ToList();
        var now = Convert.ToInt32(cn.Scalar("PRAGMA user_version"));
        if (now > steps[^1].Number) throw new InvalidOperationException("This database was made by a newer version of ATS.");
        foreach (var (number, name) in steps.Where(s => s.Number > now))
        {
            using var sr = new StreamReader(asm.GetManifestResourceStream(name)!);
            using var tx = cn.BeginTransaction();
            cn.Run(sr.ReadToEnd());
            cn.Run($"PRAGMA user_version = {number}");
            tx.Commit();
        }
    }

    public static object? Scalar(this SqliteConnection cn, string sql, params object?[] args)
    {
        using var cmd = Command(cn, sql, args);
        return cmd.ExecuteScalar();
    }

    public static int Run(this SqliteConnection cn, string sql, params object?[] args)
    {
        using var cmd = Command(cn, sql, args);
        return cmd.ExecuteNonQuery();
    }

    public static IEnumerable<string[]> Rows(this SqliteConnection cn, string sql, params object?[] args)
    {
        using var cmd = Command(cn, sql, args);
        using var rd = cmd.ExecuteReader();
        while (rd.Read())
        {
            var row = new string[rd.FieldCount];
            for (var i = 0; i < row.Length; i++) row[i] = rd.IsDBNull(i) ? "" : rd.GetValue(i).ToString()!;
            yield return row;
        }
    }

    /// <summary>
    /// Rows with each value by its column's name (give every column an AS name). Adding a column can't shift the others,
    /// and two columns with the same name, or a name that isn't there, stop with an error rather than mixing them up.
    /// </summary>
    public static IEnumerable<Dictionary<string, string>> Named(this SqliteConnection cn, string sql, params object?[] args)
    {
        using var cmd = Command(cn, sql, args);
        using var rd = cmd.ExecuteReader();
        while (rd.Read())
        {
            var row = new Dictionary<string, string>(rd.FieldCount, StringComparer.Ordinal);
            for (var i = 0; i < rd.FieldCount; i++) row.Add(rd.GetName(i), rd.IsDBNull(i) ? "" : rd.GetValue(i).ToString()!);
            yield return row;
        }
    }

    /// <summary>One whole row, by column name, or null.</summary>
    public static Dictionary<string, object?>? Record(this SqliteConnection cn, string sql, params object?[] args)
    {
        using var cmd = Command(cn, sql, args);
        using var rd = cmd.ExecuteReader();
        return rd.Read() ? Enumerable.Range(0, rd.FieldCount).ToDictionary(rd.GetName, i => rd.IsDBNull(i) ? null : rd.GetValue(i)) : null;
    }

    /// <summary>Parameters are ?1, ?2... in the order given.</summary>
    static SqliteCommand Command(SqliteConnection cn, string sql, object?[] args)
    {
        var cmd = cn.CreateCommand();
        cmd.CommandText = sql;
        for (var i = 0; i < args.Length; i++) cmd.Parameters.AddWithValue($"?{i + 1}", args[i] ?? DBNull.Value);
        return cmd;
    }
}

/// <summary>One INSERT, prepared once and run for many rows.</summary>
public sealed class Inserter : IDisposable
{
    readonly SqliteCommand _cmd;

    public Inserter(SqliteConnection cn, string table, string columns)
    {
        _cmd = cn.CreateCommand();
        var n = columns.Split(',').Length;
        _cmd.CommandText = $"INSERT INTO {table}({columns}) VALUES({string.Join(',', Enumerable.Range(1, n).Select(i => $"?{i}"))})";
        for (var i = 1; i <= n; i++) _cmd.Parameters.Add(new SqliteParameter($"?{i}", null));
    }

    public void Add(params object?[] values)
    {
        if (values.Length != _cmd.Parameters.Count) throw new ArgumentException($"{values.Length} values for {_cmd.CommandText}");
        for (var i = 0; i < values.Length; i++) _cmd.Parameters[i].Value = values[i] switch { null => DBNull.Value, bool b => b ? 1 : 0, var v => v };
        _cmd.ExecuteNonQuery();
    }

    public void Dispose() => _cmd.Dispose();
}
