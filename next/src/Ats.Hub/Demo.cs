using System.Reflection;
using Ats.Data.Import;

namespace Ats.Hub;

/// <summary>Made-up records (the station's own demo), imported fresh each time.</summary>
public static class Demo
{
    public static string Create(int port)
    {
        var root = Path.Combine(Path.GetTempPath(), $"ats-demo-{Environment.UserName}-{port}");
        var data = Path.Combine(root, "data"); var output = Path.Combine(root, "new");
        foreach (var d in new[] { data, output }) { if (Directory.Exists(d)) Directory.Delete(d, true); Directory.CreateDirectory(d); }
        var asm = Assembly.GetExecutingAssembly();
        foreach (var name in asm.GetManifestResourceNames().Where(n => n.StartsWith("demo/", StringComparison.Ordinal)))
        {
            using var from = asm.GetManifestResourceStream(name)!;
            using var to = File.Create(Path.Combine(data, name[5..]));
            from.CopyTo(to);
        }
        ImportRun.Run(data, output);
        return Path.Combine(output, ImportRun.DatabaseName);
    }
}
