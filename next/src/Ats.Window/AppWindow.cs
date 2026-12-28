using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Ats.Window;

/// <summary>
/// ATS's screens in Edge's WebView2, with none of the browser around them: no address bar, Back, Reload or Inspect, and the
/// browser's own keys (F5, Ctrl+R, Ctrl+P...) left to ATS. Anything outside ATS (Google's sign-in, a Sheet, a help link) opens
/// in the PC's browser: Google refuses to sign in inside an app's window.
/// </summary>
sealed class AppWindow : Form
{
    readonly string _address;
    readonly WebView2 _web = new() { Dock = DockStyle.Fill };
    // Right-click in a box still offers these; the browser's own items (Back, Reload, Save as, Print, Inspect) are gone.
    static readonly HashSet<string> Editing = ["copy", "cut", "paste", "pasteAndMatchStyle", "selectAll", "undo", "redo", "emoji"];

    public AppWindow(string address)
    {
        _address = address;
        Text = "ATS-Next";
        using (var icon = typeof(AppWindow).Assembly.GetManifestResourceStream("station.ico")) if (icon != null) Icon = new Icon(icon);
        MinimumSize = new Size(1024, 680);
        Size = new Size(1366, 860);
        StartPosition = FormStartPosition.CenterScreen;
        WindowState = FormWindowState.Maximized;
        Controls.Add(_web);
        Load += async (_, _) => await Start();
    }

    async Task Start()
    {
        try
        {
            // The window's own browser data (its cache), apart from Edge's.
            var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ATS-Next", "WebView2");
            var env = await CoreWebView2Environment.CreateAsync(null, folder);
            await _web.EnsureCoreWebView2Async(env);
        }
        catch (Exception e) when (e is WebView2RuntimeNotFoundException or COMException or InvalidOperationException or ArgumentException)
        {
            // No WebView2 on this PC (Windows 11 has it): ATS opens in the browser instead, and this message keeps it running.
            Hide();
            Browser(_address);
            MessageBox.Show($"ATS-Next's window can't open on this PC ({e.Message}), so ATS opened in the browser instead.\n\nPress OK to stop ATS.",
                "ATS-Next", MessageBoxButtons.OK, MessageBoxIcon.Information);
            Close();
            return;
        }
        var core = _web.CoreWebView2;
        var settings = core.Settings;
        settings.AreDevToolsEnabled = false;
        settings.AreBrowserAcceleratorKeysEnabled = false;
        settings.IsStatusBarEnabled = false;
        settings.IsGeneralAutofillEnabled = false;
        settings.IsPasswordAutosaveEnabled = false;
        core.DocumentTitleChanged += (_, _) => Text = core.DocumentTitle is { Length: > 0 } t ? t : "ATS-Next";
        core.NewWindowRequested += (_, e) => { e.Handled = true; Browser(e.Uri); };
        core.NavigationStarting += (_, e) => { if (!Ours(e.Uri)) { e.Cancel = true; Browser(e.Uri); } };
        core.ContextMenuRequested += (_, e) =>
        {
            // Only a box someone types in gets a menu (Cut, Copy, Paste); ATS's own right-click menus are drawn by the page.
            if (!e.ContextMenuTarget.IsEditable && !e.ContextMenuTarget.HasSelection) { e.Handled = true; return; }
            var items = e.MenuItems;
            for (var i = items.Count - 1; i >= 0; i--) if (!Editing.Contains(items[i].Name)) items.RemoveAt(i);
            if (items.Count == 0) e.Handled = true;
        };
        core.Navigate(_address);
    }

    bool Ours(string uri) => uri.StartsWith(_address, StringComparison.OrdinalIgnoreCase) || uri.StartsWith("blob:" + _address, StringComparison.OrdinalIgnoreCase) || uri == "about:blank";

    static void Browser(string uri)
    {
        if (!Uri.TryCreate(uri, UriKind.Absolute, out var u) || u.Scheme is not ("http" or "https" or "mailto")) return;
        try { Process.Start(new ProcessStartInfo(u.AbsoluteUri) { UseShellExecute = true }); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { /* no browser: nothing to open it in */ }
    }

    /// <summary>A Google sign-in finished in the browser: show what it changed, and come back to the front.</summary>
    public void SignedIn()
    {
        if (IsDisposed) return;
        BeginInvoke(() =>
        {
            _web.CoreWebView2?.Navigate(_address);
            if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Maximized;
            Activate();
        });
    }
}
