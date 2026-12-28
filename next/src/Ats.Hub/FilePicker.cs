using System.Runtime.InteropServices;
using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// The Windows Open dialog, shown by the hub on this computer's screen for Settings, Browse..., Choose a file...
/// The hub only listens on this computer, so whoever asks is sitting at it. One at a time.
/// </summary>
static class FilePicker
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct OpenFileName
    {
        public int Size; public IntPtr Owner; public IntPtr Instance; public string Filter; public IntPtr CustomFilter; public int MaxCustomFilter; public int FilterIndex;
        public IntPtr File; public int MaxFile; public IntPtr FileTitle; public int MaxFileTitle; public string? InitialDir; public string Title; public int Flags;
        public short FileOffset; public short FileExtension; public string? DefExt; public IntPtr CustData; public IntPtr Hook; public IntPtr Template;
        public IntPtr Reserved; public int Reserved2; public int FlagsEx;
    }

    [DllImport("comdlg32.dll", EntryPoint = "GetOpenFileNameW", CharSet = CharSet.Unicode)] static extern bool GetOpenFileName(ref OpenFileName ofn);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();

    const int Explorer = 0x80000, FileMustExist = 0x1000, PathMustExist = 0x800, NoChangeDir = 0x8, HideReadOnly = 0x4;
    static int _open;

    /// <summary>The .lbx file picked, or null when the dialog was closed without one. Refused while one is already open.</summary>
    public static Task<string?> Template(string? folder)
    {
        if (!OperatingSystem.IsWindows()) throw new RefusedException("The Windows file picker only works on Windows. Type the template's full path instead.");
        if (Interlocked.Exchange(ref _open, 1) == 1) throw new RefusedException("The file picker is already open. Look for it behind this window.");
        // The window in front is the browser the button was clicked in: the dialog opens over it.
        var owner = GetForegroundWindow();
        var done = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var t = new Thread(() =>
        {
            var buffer = Marshal.AllocHGlobal(2 * 1024);
            try
            {
                Marshal.WriteInt16(buffer, 0);
                var ofn = new OpenFileName
                {
                    Size = Marshal.SizeOf<OpenFileName>(), Owner = owner, Filter = "Brother templates (*.lbx)\0*.lbx\0All files (*.*)\0*.*\0\0", FilterIndex = 1,
                    File = buffer, MaxFile = 1024, InitialDir = folder, Title = "Choose a Brother label template", DefExt = "lbx",
                    Flags = Explorer | FileMustExist | PathMustExist | NoChangeDir | HideReadOnly,
                };
                done.SetResult(GetOpenFileName(ref ofn) ? Marshal.PtrToStringUni(buffer) : null);
            }
            catch (Exception e) { done.SetException(e); }
            finally { Marshal.FreeHGlobal(buffer); Interlocked.Exchange(ref _open, 0); }
        }) { IsBackground = true, Name = "file picker" };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        return done.Task;
    }
}
