namespace Ats.Data.Tests;

static class Repo
{
    public static string Root { get; } = Find();
    public static string DemoData => Path.Combine(Root, "demo", "data");

    static string Find()
    {
        for (var d = AppContext.BaseDirectory; d != null; d = Path.GetDirectoryName(d))
            if (File.Exists(Path.Combine(d, "Scan-And-Print.ps1"))) return d;
        throw new InvalidOperationException("The station's folder was not found above the tests.");
    }
}

sealed class TempFolder : IDisposable
{
    public string Path { get; } = Directory.CreateTempSubdirectory("ats-test-").FullName;
    public string Sub(string name) => Directory.CreateDirectory(System.IO.Path.Combine(Path, name)).FullName;
    public static void Copy(string from, string to) { foreach (var f in Directory.EnumerateFiles(from)) File.Copy(f, System.IO.Path.Combine(to, System.IO.Path.GetFileName(f))); }
    public void Dispose() { try { Directory.Delete(Path, true); } catch (IOException) { } }
}
