using System.Reflection;
using System.Text.Json;

// ats-print: Brother labels through b-PAC, for ATS. b-PAC is 32-bit only, so this is a 32-bit program that ATS runs.
//   ats-print printers                   the Brother printers b-PAC sees, and whether each is on
//   ats-print objects <template.lbx>     the names of the objects in a template
//   ats-print print [--dry]              a label: {template, printer, copies, fields: {object: value}} on stdin.
//                                        --dry opens it and fills it in, and checks each value took, but prints nothing.
// One JSON object goes to stdout: {"ok": true, ...} or {"ok": false, "error": "..."}. Exit 0, 1 (didn't), or 2 (usage).
// The same steps as the current ATS (lib/station/07-Printing.ps1, Invoke-PrintLabelBpac).
static class Program
{
    // b-PAC is COM, and wants a single-threaded apartment, as PowerShell has.
    [STAThread]
    static int Main(string[] args)
    {
        Console.OutputEncoding = System.Text.Encoding.UTF8;
        var json = new JsonSerializerOptions { PropertyNamingPolicy = JsonNamingPolicy.CamelCase, PropertyNameCaseInsensitive = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
        int Say(object o, int code) { Console.Out.Write(JsonSerializer.Serialize(o, json)); return code; }
        int No(string why) => Say(new { ok = false, error = why }, 1);

        try
        {
            switch (args)
            {
                case ["printers"]:
                {
                    var p = Com.Make("bpac.Printer");
                    try
                    {
                        var names = Com.Call(p, "GetInstalledPrinters") is object[] a ? a.OfType<string>().ToList() : [];
                        return Say(new { ok = true, printers = names.Select(n => new { name = n, online = Com.Call(p, "IsPrinterOnline", n) is true }) }, 0);
                    }
                    finally { Com.Free(p); }
                }
                case ["objects", var template]:
                {
                    var doc = Com.Open(template);
                    try
                    {
                        var all = Com.Get(doc, "Objects")!;
                        var n = Convert.ToInt32(Com.Get(all, "Count"));
                        var names = Enumerable.Range(0, n).Select(i => Com.Get(Com.Item(all, i), "Name") as string ?? "").Where(s => s != "").ToList();
                        return Say(new { ok = true, objects = names }, 0);
                    }
                    finally { Com.Close(doc); }
                }
                case ["print", .. var rest] when rest is [] or ["--dry"]:
                {
                    var dry = rest is ["--dry"];
                    var job = JsonSerializer.Deserialize<Job>(Console.In.ReadToEnd(), json) ?? throw new Refused("Nothing to print was given.");
                    if (string.IsNullOrWhiteSpace(job.Template) || !File.Exists(job.Template)) throw new Refused($"The label template isn't there: {job.Template}");
                    var doc = Com.Open(job.Template);
                    try
                    {
                        if (!string.IsNullOrWhiteSpace(job.Printer) && Com.Call(doc, "SetPrinter", job.Printer, true) is false)
                            throw new Refused($"b-PAC can't use the printer '{job.Printer}'.");
                        var set = 0;
                        foreach (var (name, value) in job.Fields ?? [])
                        {
                            // A name that is set but isn't in the template would print its placeholder: a wrong label, which is worse than none.
                            // A name label's design may leave some out (no barcode, say): those are skipped, but it needs one.
                            var o = Com.Call(doc, "GetObject", name);
                            if (o == null && job.Optional) continue;
                            if (o == null) throw new Refused($"The template has no object named '{name}'.");
                            set++;
                            Com.Set(o, "Text", value);
                            if ((Com.Get(o, "Text") as string ?? "") != value) throw new Refused($"The template's '{name}' didn't take '{value}' (a barcode may not allow it).");
                        }
                        if (set == 0) throw new Refused($"The template has none of the objects {string.Join(", ", (job.Fields ?? []).Keys)}.");
                        if (dry) return Say(new { ok = true, dry = true }, 0);
                        if (Com.Call(doc, "StartPrint", "", 0) is false) throw new Refused("The printer didn't start. Is it on, with its cover shut and tape in it?");
                        if (Com.Call(doc, "PrintOut", Math.Max(1, job.Copies), 0) is false) throw new Refused("The label wasn't sent to the printer. If one came out anyway, throw it away.");
                        if (Com.Call(doc, "EndPrint") is false) throw new Refused("The print didn't finish. If a label came out anyway, throw it away.");
                        return Say(new { ok = true }, 0);
                    }
                    finally { Com.Close(doc); }
                }
                default:
                    Console.Error.WriteLine("ats-print printers | objects <template.lbx> | print [--dry] (the label as JSON on stdin)");
                    return 2;
            }
        }
        catch (Refused e) { return No(e.Message); }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or TargetInvocationException or JsonException or IOException or InvalidCastException)
        {
            return No($"b-PAC: {(e as TargetInvocationException)?.InnerException?.Message ?? e.Message}");
        }
    }
}

sealed record Job(string Template, string? Printer, int Copies, Dictionary<string, string>? Fields, bool Optional = false);

sealed class Refused(string why) : Exception(why);

/// <summary>b-PAC by late binding: no type library is needed, the same as from PowerShell.</summary>
static class Com
{
    public static object Make(string progId) =>
        Activator.CreateInstance(Type.GetTypeFromProgID(progId) ?? throw new Refused("Brother's b-PAC isn't installed on this PC (bpac.Document is missing)."))!;

    public static object Open(string template)
    {
        var doc = Make("bpac.Document");
        if (Call(doc, "Open", Path.GetFullPath(template)) is false) { Close(doc); throw new Refused($"b-PAC couldn't open the template: {template}"); }
        return doc;
    }

    public static object? Call(object o, string name, params object[] a) => o.GetType().InvokeMember(name, BindingFlags.InvokeMethod, null, o, a);
    public static object? Get(object o, string name) => o.GetType().InvokeMember(name, BindingFlags.GetProperty, null, o, null);
    public static void Set(object o, string name, object value) => o.GetType().InvokeMember(name, BindingFlags.SetProperty, null, o, [value]);

    public static object Item(object list, int i)
    {
        try { return Get2(list, "Item", i); } catch (Exception e) when (e is MissingMethodException or TargetInvocationException or System.Runtime.InteropServices.COMException) { return Call(list, "Item", i)!; }
        static object Get2(object o, string name, int i) => o.GetType().InvokeMember(name, BindingFlags.GetProperty, null, o, [i])!;
    }

    public static void Close(object doc) { try { Call(doc, "Close"); } catch (Exception e) when (e is TargetInvocationException or System.Runtime.InteropServices.COMException) { } Free(doc); }
    public static void Free(object o) { try { System.Runtime.InteropServices.Marshal.ReleaseComObject(o); } catch (ArgumentException) { } }
}
