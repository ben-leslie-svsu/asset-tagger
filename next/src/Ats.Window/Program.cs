using Ats.Hub;

namespace Ats.Window;

/// <summary>ATS-Next.exe: starts the hub (the same as ats.exe) and shows it in a window of its own. Closing the window stops ATS.</summary>
static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        var ready = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        var closed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        AppWindow? window = null;
        var shell = new Shell
        {
            Show = address => { ready.TrySetResult(address); return closed.Task; },
            Tell = text => MessageBox.Show(text, "ATS-Next", MessageBoxButtons.OK, MessageBoxIcon.Warning),
        };
        shell.SignedIn = () => window?.SignedIn();
        var hub = Task.Run(() => HubMain.Run(args, shell));
        try
        {
            // The hub opens the records and starts; until then there is nothing to show. If it can't start, it has said why.
            Task.WaitAny(ready.Task, hub);
            if (!ready.Task.IsCompleted) return hub.GetAwaiter().GetResult();
            window = new AppWindow(ready.Task.Result);
            Application.Run(window);
            closed.TrySetResult();
            return hub.GetAwaiter().GetResult();   // waits while ATS stops and makes its last backup
        }
        catch (Exception e)
        {
            MessageBox.Show($"ATS-Next stopped: {e.Message}", "ATS-Next", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
