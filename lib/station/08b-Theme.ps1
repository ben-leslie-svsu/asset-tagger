# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# The look of every window: colours, type, rounded buttons and panels, and
# the lists. Not run on its own.
#
#   Graphite  #1E2328  text, Tag devices, main buttons
#   Slate     #5A6470  secondary text
#   Mist      #E9EDF1  the main window behind everything
#   Rule      #CDD3DA  borders and dividers
#   White               panels, buttons, dialogs
#   Signals   green #17733F, amber #A86A00, red #B3261E,
#             cobalt #1F5FBF (Hand out), violet #6B3FC9 (Check in)
#
# Bahnschrift (DIN 1451, the face of industrial labels; it ships with Windows)
# sets the banner, asset IDs and counters, so a scan result reads like a tag.
# Everything else is Segoe UI.
#
# Buttons keep their own BackColor and ForeColor as the fill and text, so code
# that colours a button (the mode buttons, the banner buttons) still works;
# the painter only rounds and shades them.

$script:ThemeReady = $false
try {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace AssetTagger {
public static class Skin {
    public static Color Ink = Color.FromArgb(30, 35, 40);
    public static Color Slate = Color.FromArgb(90, 100, 112);
    public static Color Mist = Color.FromArgb(233, 237, 241);
    public static Color Rule = Color.FromArgb(205, 211, 218);
    public static Color Accent = Color.FromArgb(31, 95, 191);
    public static int Radius = 8;

    // ---- icons: Windows' own icon font (Segoe Fluent Icons on Windows 11,
    // Segoe MDL2 Assets on Windows 10), so there are no image files. Null
    // when neither is there: buttons and tabs are then text only.
    static Font iconFont; static bool iconTried;
    public static Font IconFont {
        get {
            if (!iconTried) {
                iconTried = true;
                foreach (string n in new string[] { "Segoe Fluent Icons", "Segoe MDL2 Assets" }) {
                    try { Font f = new Font(n, 10f); if (f.Name == n) { iconFont = f; break; } f.Dispose(); } catch { }
                }
            }
            return iconFont;
        }
    }
    // Button name -> glyph (set from PowerShell, $script:ThemeIcons).
    public static Dictionary<string, string> Icons = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    // A button's shortcut key, by button name, drawn in a small box at its
    // right ("F2", "Ctrl+G"). Left off when the button is too narrow for it.
    public static Dictionary<string, string> KeyHints = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    public static Font KeyFont = new Font("Segoe UI", 7.5f);

    // ---- the window frame (Windows 11): graphite title bar, white title,
    // rounded corners. Windows 10 ignores these, and nothing else changes.
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    static int ColorRef(Color c) { return c.R | (c.G << 8) | (c.B << 16); }
    public static void Frame(Form f) {
        if (f.IsHandleCreated) ApplyFrame(f);
        f.HandleCreated += delegate { ApplyFrame(f); };
    }
    static void ApplyFrame(Form f) {
        try {
            int round = 2, caption = ColorRef(Ink), text = ColorRef(Color.White), border = ColorRef(Ink);
            DwmSetWindowAttribute(f.Handle, 33, ref round, 4);     // DWMWA_WINDOW_CORNER_PREFERENCE: round
            DwmSetWindowAttribute(f.Handle, 35, ref caption, 4);   // DWMWA_CAPTION_COLOR
            DwmSetWindowAttribute(f.Handle, 36, ref text, 4);      // DWMWA_TEXT_COLOR
            DwmSetWindowAttribute(f.Handle, 34, ref border, 4);    // DWMWA_BORDER_COLOR
        } catch { }
    }

    // ---- a notice: a label that shows its text on a soft coloured band
    // (green, amber or red by its ForeColor; blue-grey otherwise) and hides
    // the text again after a while.
    public static void Notice(Label l, int seconds) {
        l.AutoSize = false;
        l.TextAlign = ContentAlignment.MiddleLeft;
        l.Padding = new Padding(8, 0, 8, 0);
        Timer t = new Timer();
        t.Interval = Math.Max(1, seconds) * 1000;
        t.Tick += delegate { t.Stop(); if (!l.IsDisposed) l.Text = ""; };
        l.TextChanged += delegate { t.Stop(); l.Invalidate(); if (l.Text.Length > 0 && seconds > 0) t.Start(); };
        l.Disposed += delegate { t.Dispose(); };
        l.Paint += delegate(object sender, PaintEventArgs e) {
            Graphics g = e.Graphics;
            g.Clear(Behind(l));
            if (l.Text.Length == 0) return;
            Color c = l.ForeColor;
            bool plain = c == Ink || c == SystemColors.ControlText || c.A < 255;
            Color tone = plain ? Accent : c;
            Size ts = TextRenderer.MeasureText(l.Text, l.Font, new Size(int.MaxValue, l.Height), TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix);
            int w = Math.Min(l.Width - 1, ts.Width + 18), h = Math.Min(l.Height - 1, l.Font.Height + 8);
            RectangleF r = new RectangleF(0.5f, (l.Height - h) / 2f, w, h);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (GraphicsPath p = Round(r, 6)) using (SolidBrush br = new SolidBrush(Mix(tone, Color.White, 0.86f))) g.FillPath(br, p);
            g.SmoothingMode = SmoothingMode.None;
            Rectangle tr = new Rectangle(8, (int)r.Y, w - 10, h);
            TextRenderer.DrawText(g, l.Text, l.Font, tr, plain ? Ink : Mix(c, Color.Black, 0.1f), TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        };
    }

    // ---- flat tabs: the TabControl's own (raised, grey) tab headers are
    // hidden and a white bar above it draws the tabs: an icon, the name, and
    // a blue rule under the open one. The TabControl itself stays, so code
    // that picks tabs (SelectedTab, SelectedIndex) works as before.
    public static Dictionary<string, string> TabIcons = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    public static TabStrip FlatTabs(TabControl tc) {
        TabStrip s = new TabStrip(tc);
        IntPtr h = tc.Handle;   // the page area is measured by Windows
        int before = tc.DisplayRectangle.Top;
        tc.Appearance = TabAppearance.FlatButtons;
        tc.SizeMode = TabSizeMode.Fixed;
        tc.ItemSize = new Size(0, 1);
        int saved = before - tc.DisplayRectangle.Top;   // what hiding the headers gave back
        Control p = tc.Parent;
        s.SetBounds(tc.Left, tc.Top, tc.Width, s.Height);
        s.Anchor = (tc.Anchor & ~AnchorStyles.Bottom) | AnchorStyles.Top;
        if (tc.Dock == DockStyle.Fill) s.Dock = DockStyle.Top;
        if (p != null) {
            p.Controls.Add(s);
            if (tc.Dock == DockStyle.Fill) s.SendToBack();
            else {
                // The bar sits where the TabControl's top was; its bottom edge
                // stays. Its smallest size still gives the pages the room they
                // had (the headers it no longer draws are taken off).
                // What is left of the header strip (a few pixels) tucks under
                // the bar, so the page meets it with no grey seam.
                int left = Math.Max(0, tc.DisplayRectangle.Top);
                if (tc.MinimumSize.Height > 0) tc.MinimumSize = new Size(tc.MinimumSize.Width, Math.Max(0, tc.MinimumSize.Height - saved));
                tc.SetBounds(tc.Left, tc.Top + s.Height - left, tc.Width, Math.Max(tc.MinimumSize.Height, tc.Height - s.Height + left));
                s.BringToFront();
            }
        }
        return s;
    }


    class State { public bool Hot; public bool Down; }
    static ConditionalWeakTable<Control, State> states = new ConditionalWeakTable<Control, State>();

    public static GraphicsPath Round(RectangleF r, float rad) {
        GraphicsPath p = new GraphicsPath();
        float d = Math.Max(1f, Math.Min(rad * 2, Math.Min(r.Width, r.Height)));
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }
    public static Color Mix(Color a, Color b, float t) {
        return Color.FromArgb((int)(a.R + (b.R - a.R) * t), (int)(a.G + (b.G - a.G) * t), (int)(a.B + (b.B - a.B) * t));
    }
    public static bool IsLight(Color c) { return (c.R * 299 + c.G * 587 + c.B * 114) / 1000 > 190; }
    public static Color Behind(Control c) {
        Control p = c.Parent;
        while (p != null && p.BackColor.A < 255) p = p.Parent;
        return p == null ? SystemColors.Control : p.BackColor;
    }

    // ---- buttons (Button, and RadioButton/CheckBox drawn as buttons)
    public static void Button(ButtonBase b) {
        State s;
        if (states.TryGetValue(b, out s)) { b.Invalidate(); return; }
        s = new State();
        states.Add(b, s);
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderSize = 0;
        b.MouseEnter += delegate { s.Hot = true; b.Invalidate(); };
        b.MouseLeave += delegate { s.Hot = false; s.Down = false; b.Invalidate(); };
        b.MouseDown += delegate { s.Down = true; b.Invalidate(); };
        b.MouseUp += delegate { s.Down = false; b.Invalidate(); };
        b.EnabledChanged += delegate { b.Invalidate(); };
        b.GotFocus += delegate { b.Invalidate(); };
        b.LostFocus += delegate { b.Invalidate(); };
        b.Paint += PaintButton;
        b.Invalidate();
    }
    static void PaintButton(object sender, PaintEventArgs e) {
        ButtonBase b = (ButtonBase)sender;
        State s; states.TryGetValue(b, out s);
        Graphics g = e.Graphics;
        g.Clear(Behind(b));
        g.SmoothingMode = SmoothingMode.AntiAlias;
        Color fill = b.BackColor;
        if (fill.A < 255 || fill == SystemColors.Control) fill = Color.White;
        bool light = IsLight(fill);
        Color text = b.ForeColor;
        bool hot = s != null && s.Hot, down = s != null && s.Down;
        if (!b.Enabled) {
            fill = light ? Color.FromArgb(243, 245, 247) : Mix(fill, Color.White, 0.55f);
            text = Color.FromArgb(150, 157, 166);
        } else if (down) fill = light ? Mix(fill, Ink, 0.12f) : Mix(fill, Color.Black, 0.25f);
        else if (hot) fill = light ? Mix(fill, Ink, 0.06f) : Mix(fill, Color.Black, 0.14f);
        Color border = light ? (b.Enabled ? Color.FromArgb(178, 187, 197) : Rule) : Mix(fill, Color.Black, 0.18f);
        RectangleF r = new RectangleF(0.5f, 0.5f, b.Width - 1.5f, b.Height - 1.5f);
        using (GraphicsPath p = Round(r, Radius)) {
            using (SolidBrush br = new SolidBrush(fill)) g.FillPath(br, p);
            using (Pen pen = new Pen(border)) g.DrawPath(pen, p);
        }
        if (b.Focused && b.Enabled && b.TabStop) {
            RectangleF f = new RectangleF(2.5f, 2.5f, b.Width - 5.5f, b.Height - 5.5f);
            using (GraphicsPath p = Round(f, Math.Max(2, Radius - 2)))
            using (Pen pen = new Pen(light ? Accent : Color.White, 1.5f)) g.DrawPath(pen, p);
        }
        g.SmoothingMode = SmoothingMode.None;
        TextFormatFlags tf = TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter |
                             TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.HidePrefix;
        // The shortcut key's box, at the right; the icon and text centre in
        // what is left.
        int right = b.Width;
        string key;
        if (b.Name != null && b.Text.Length > 0 && KeyHints.TryGetValue(b.Name, out key) && key.Length > 0) {
            TextFormatFlags one = TextFormatFlags.SingleLine | TextFormatFlags.HidePrefix | TextFormatFlags.NoPadding;
            int kw = TextRenderer.MeasureText(g, key, KeyFont, new Size(int.MaxValue, b.Height), one).Width + 8;
            int need = TextRenderer.MeasureText(g, b.Text, b.Font, new Size(int.MaxValue, b.Height), one).Width + kw + 20;
            if (need <= b.Width) {
                int kh = Math.Max(12, Math.Min(18, b.Height - 12));
                Rectangle kr = new Rectangle(b.Width - kw - 6, (b.Height - kh) / 2, kw, kh);
                Color kf = (!b.Enabled || light) ? Color.FromArgb(236, 239, 243) : Mix(fill, Color.White, 0.22f);
                Color kt = !b.Enabled ? text : light ? Slate : Color.White;
                g.SmoothingMode = SmoothingMode.AntiAlias;
                using (GraphicsPath p = Round(new RectangleF(kr.X, kr.Y, kr.Width, kr.Height), 4))
                using (SolidBrush br = new SolidBrush(kf)) g.FillPath(br, p);
                g.SmoothingMode = SmoothingMode.None;
                TextRenderer.DrawText(g, key, KeyFont, kr, kt, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | one);
                right = kr.X - 2;
            }
        }
        Rectangle tr = new Rectangle(6, 0, right - 12, b.Height - 1);
        // An icon before the text when the button has one and both fit.
        string glyph; Font ic = IconFont;
        if (ic != null && b.Name != null && Icons.TryGetValue(b.Name, out glyph) && b.Text.Length > 0) {
            int tw = TextRenderer.MeasureText(g, b.Text, b.Font, new Size(int.MaxValue, b.Height), TextFormatFlags.SingleLine | TextFormatFlags.HidePrefix).Width;
            int gw = TextRenderer.MeasureText(g, glyph, ic, new Size(int.MaxValue, b.Height), TextFormatFlags.SingleLine | TextFormatFlags.NoPadding).Width;
            int total = gw + 6 + tw;
            if (total <= right - 14) {
                int x0 = (right - total) / 2;
                TextRenderer.DrawText(g, glyph, ic, new Rectangle(x0, 1, gw + 2, b.Height - 1), text, TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPadding);
                TextRenderer.DrawText(g, b.Text, b.Font, new Rectangle(x0 + gw + 6, 0, right - x0 - gw - 8, b.Height - 1), text,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.HidePrefix);
                return;
            }
        }
        TextRenderer.DrawText(g, b.Text, b.Font, tr, text, tf);
    }

    // A status word drawn as a pill: a soft band of its colour, the word in
    // a darker shade. "Recent user (2 of 4)" uses the colour of "Recent user".
    public static bool StatusColour(string text, out Color c) {
        if (StatusColours.TryGetValue(text, out c)) return true;
        int i = text.IndexOf(" (");
        return i > 0 && StatusColours.TryGetValue(text.Substring(0, i), out c);
    }
    public static int Pill(Graphics g, string text, Font font, Rectangle cell, Color c) {
        Size ts = TextRenderer.MeasureText(g, text, font, new Size(int.MaxValue, cell.Height), TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix);
        int h = Math.Min(cell.Height - 6, font.Height + 4), w = Math.Min(cell.Width - 8, ts.Width + 12);
        if (w <= 12 || h <= 8) return -1;
        RectangleF r = new RectangleF(cell.X + 4.5f, cell.Y + (cell.Height - h) / 2f, w, h);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        using (GraphicsPath p = Round(r, h / 2f)) using (SolidBrush br = new SolidBrush(Mix(c, Color.White, IsLight(c) ? 0.55f : 0.86f))) g.FillPath(br, p);
        g.SmoothingMode = SmoothingMode.None;
        Color fg = IsLight(c) ? Ink : Mix(c, Color.Black, 0.12f);
        TextRenderer.DrawText(g, text, font, new Rectangle((int)r.X + 6, (int)r.Y, w - 10, h), fg, TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        return w;
    }

    // ---- panels with rounded corners: the corners take the colour behind
    // (or the colour given, where the parent paints a band of its own).
    public static void RoundCorners(Control c, int radius) { RoundCorners(c, radius, Color.Empty); }
    public static void RoundCorners(Control c, int radius, Color behind) {
        c.Paint += delegate(object sender, PaintEventArgs e) {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (GraphicsPath gp = new GraphicsPath(FillMode.Alternate)) {
                gp.AddRectangle(new RectangleF(-1, -1, c.Width + 2, c.Height + 2));
                using (GraphicsPath r = Round(new RectangleF(0, 0, c.Width - 0.5f, c.Height - 0.5f), radius)) gp.AddPath(r, false);
                using (SolidBrush br = new SolidBrush(behind.IsEmpty ? Behind(c) : behind)) g.FillPath(br, gp);
            }
        };
        c.Resize += delegate { c.Invalidate(); };
    }

    // ---- lists: a plain header with a dark rule under it, taller rows,
    // a hairline between rows, and a coloured mark before known statuses.
    public static Dictionary<string, Color> StatusColours = new Dictionary<string, Color>(StringComparer.OrdinalIgnoreCase);
    class ListInfo {
        public int StatusColumn = -1; public int IdColumn = -1; public Font IdFont; public int Hot = -1; public bool Drawn;
        // Link cells (Skin.Links): column -> the text a link must match (null: any).
        public Dictionary<int, System.Text.RegularExpressions.Regex> Links = new Dictionary<int, System.Text.RegularExpressions.Regex>();
        public int HotCol = -1, HotLinkRow = -1; public bool LinkHooked;
    }
    // Is this cell a link? Its column is one, and its text matches.
    static bool IsLink(ListInfo li, int col, string text) {
        System.Text.RegularExpressions.Regex r;
        if (li == null || !li.Links.TryGetValue(col, out r)) return false;
        text = (text ?? "").Trim();
        return text.Length > 0 && (r == null || r.IsMatch(text));
    }
    // The link column under the point (only over the text itself), or -1.
    public static int LinkAt(ListView lv, Point pt) {
        ListInfo li;
        if (!lists.TryGetValue(lv, out li) || li.Links.Count == 0) return -1;
        ListViewHitTestInfo h = lv.HitTest(pt);
        if (h.Item == null || h.SubItem == null) return -1;
        int c = h.Item.SubItems.IndexOf(h.SubItem);
        if (c < 0 || !IsLink(li, c, h.SubItem.Text)) return -1;
        Rectangle b = c == 0 ? lv.GetItemRect(h.Item.Index, ItemBoundsPortion.Label) : h.SubItem.Bounds;
        Font f = (c == li.IdColumn && li.IdFont != null) ? li.IdFont : (h.Item.Font ?? lv.Font);
        int tw = TextRenderer.MeasureText(h.SubItem.Text.Trim(), f).Width;
        return (pt.X >= b.X && pt.X <= b.X + 8 + tw) ? c : -1;
    }
    // Some columns' cells are links: drawn in the accent colour, underlined
    // with a hand cursor under the mouse. What a click does is the caller's.
    public static void Links(ListView lv, int[] cols, string[] patterns) {
        ListInfo li;
        if (!lists.TryGetValue(lv, out li)) { li = new ListInfo(); lists.Add(lv, li); }
        li.Links.Clear();
        for (int i = 0; i < cols.Length; i++) {
            string p = (patterns != null && i < patterns.Length) ? patterns[i] : null;
            li.Links[cols[i]] = string.IsNullOrEmpty(p) ? null : new System.Text.RegularExpressions.Regex(p, System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        }
        if (li.LinkHooked) { lv.Invalidate(); return; }
        li.LinkHooked = true;
        lv.MouseMove += delegate(object sender, MouseEventArgs e) {
            int c = LinkAt(lv, e.Location);
            ListViewItem it = c >= 0 ? lv.HitTest(e.Location).Item : null;
            int row = it == null ? -1 : it.Index;
            Cursor want = c >= 0 ? Cursors.Hand : Cursors.Default;
            if (lv.Cursor != want) lv.Cursor = want;
            if (c == li.HotCol && row == li.HotLinkRow) return;
            int old = li.HotLinkRow;
            li.HotCol = c; li.HotLinkRow = row;
            foreach (int k in new int[] { old, row }) if (k >= 0 && k < lv.Items.Count) { try { lv.Invalidate(lv.GetItemRect(k)); } catch { } }
        };
        lv.MouseLeave += delegate {
            int old = li.HotLinkRow; li.HotCol = -1; li.HotLinkRow = -1; lv.Cursor = Cursors.Default;
            if (old >= 0 && old < lv.Items.Count) { try { lv.Invalidate(lv.GetItemRect(old)); } catch { } }
        };
        lv.Invalidate();
    }
    static void HotRow(ListView lv, ListInfo li, int i) {
        if (i == li.Hot) return;
        int old = li.Hot; li.Hot = i;
        foreach (int k in new int[] { old, i }) {
            if (k >= 0 && k < lv.Items.Count) { try { lv.Invalidate(lv.GetItemRect(k)); } catch { } }
        }
    }
    static ConditionalWeakTable<ListView, ListInfo> lists = new ConditionalWeakTable<ListView, ListInfo>();

    public static void List(ListView lv, int rowHeight, int statusColumn, int idColumn, Font idFont) {
        ListInfo li;
        if (lists.TryGetValue(lv, out li)) {
            li.StatusColumn = statusColumn; li.IdColumn = idColumn; li.IdFont = idFont;
            if (li.Drawn) { lv.Invalidate(); return; }
        } else {
            li = new ListInfo { StatusColumn = statusColumn, IdColumn = idColumn, IdFont = idFont };
            lists.Add(lv, li);
        }
        li.Drawn = true;
        try { typeof(Control).GetProperty("DoubleBuffered", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance).SetValue(lv, true, null); } catch { }
        lv.GridLines = false;
        if (lv.SmallImageList == null && rowHeight > 0) {
            ImageList il = new ImageList();
            il.ImageSize = new Size(1, rowHeight);
            lv.SmallImageList = il;
        }
        if (lv.CheckBoxes || lv.View != View.Details) return;   // checkboxes: Windows draws those rows
        lv.OwnerDraw = true;
        // The row under the mouse is shaded.
        lv.MouseMove += delegate(object sender, MouseEventArgs e) {
            ListViewItem hit = lv.GetItemAt(e.X, e.Y);
            HotRow(lv, li, hit == null ? -1 : hit.Index);
        };
        lv.MouseLeave += delegate { HotRow(lv, li, -1); };
        lv.DrawColumnHeader += delegate(object sender, DrawListViewColumnHeaderEventArgs e) {
            Graphics g = e.Graphics;
            using (SolidBrush br = new SolidBrush(Color.White)) g.FillRectangle(br, e.Bounds);
            using (Pen pen = new Pen(Ink, 1.5f)) g.DrawLine(pen, e.Bounds.Left, e.Bounds.Bottom - 1, e.Bounds.Right, e.Bounds.Bottom - 1);
            using (Font f = new Font(lv.Font, FontStyle.Bold)) {
                Rectangle r = new Rectangle(e.Bounds.X + 6, e.Bounds.Y, e.Bounds.Width - 10, e.Bounds.Height - 2);
                ListSorter srt = lv.ListViewItemSorter as ListSorter;
                string head = e.Header.Text;
                if (srt != null && srt.Column == e.ColumnIndex) head += srt.Desc ? "  \u25BC" : "  \u25B2";
                TextRenderer.DrawText(g, head, f, r, Slate, TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            }
        };
        lv.DrawItem += delegate(object sender, DrawListViewItemEventArgs e) { e.DrawDefault = false; };
        lv.DrawSubItem += delegate(object sender, DrawListViewSubItemEventArgs e) {
            Graphics g = e.Graphics;
            ListViewItem it = e.Item;
            bool sel = it.Selected;
            Color bg = sel ? Color.FromArgb(207, 223, 246) : it.BackColor;
            if (bg.A < 255) bg = Color.White;
            if (!sel && it.Index == li.Hot && bg == Color.White) bg = Color.FromArgb(243, 246, 250);
            using (SolidBrush br = new SolidBrush(bg)) g.FillRectangle(br, e.Bounds);
            using (Pen pen = new Pen(Color.FromArgb(234, 237, 241))) g.DrawLine(pen, e.Bounds.Left, e.Bounds.Bottom - 1, e.Bounds.Right, e.Bounds.Bottom - 1);
            if (sel && e.ColumnIndex == 0) using (SolidBrush br = new SolidBrush(Accent)) g.FillRectangle(br, e.Bounds.Left, e.Bounds.Top, 3, e.Bounds.Height - 1);
            string text = e.SubItem.Text;
            Font font = (e.ColumnIndex == li.IdColumn && li.IdFont != null) ? li.IdFont : (it.Font ?? lv.Font);
            if (e.ColumnIndex == li.IdColumn && li.IdFont != null && it.Font != null && it.Font.Bold) font = new Font(li.IdFont, FontStyle.Bold);
            int x = e.Bounds.X + 6;
            Color mark;
            // A known status, in its column (or any column of a list given
            // StatusColumn -2), is a pill.
            if ((e.ColumnIndex == li.StatusColumn || li.StatusColumn == -2) && text.Length > 0 && StatusColour(text, out mark)) {
                if (Pill(g, text, it.Font ?? lv.Font, new Rectangle(e.Bounds.X + 1, e.Bounds.Y, e.Bounds.Width - 2, e.Bounds.Height - 1), mark) > 0) {
                    if (!ReferenceEquals(font, li.IdFont) && !ReferenceEquals(font, it.Font) && !ReferenceEquals(font, lv.Font)) font.Dispose();
                    return;
                }
            }
            Rectangle r = new Rectangle(x, e.Bounds.Y, Math.Max(0, e.Bounds.Right - x - 4), e.Bounds.Height - 1);
            Color fg = it.ForeColor;
            if (fg.A < 255 || fg == SystemColors.WindowText) fg = Ink;
            Font draw = font; bool under = false;
            if (IsLink(li, e.ColumnIndex, text)) {
                fg = Accent;
                if (li.HotCol == e.ColumnIndex && li.HotLinkRow == it.Index) { draw = new Font(font, font.Style | FontStyle.Underline); under = true; }
            }
            TextRenderer.DrawText(g, text, draw, r, fg, TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            if (under) draw.Dispose();
            if (!ReferenceEquals(font, li.IdFont) && !ReferenceEquals(font, it.Font) && !ReferenceEquals(font, lv.Font)) font.Dispose();
        };
        lv.Invalidate();
    }
}
// The flat tab bar (Skin.FlatTabs): one tab per TabPage, the open one dark
// with a blue rule under it, the one under the mouse shaded.
public class TabStrip : Control {
    TabControl tabs; int hot = -1;
    public TabStrip(TabControl t) {
        tabs = t;
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        SetStyle(ControlStyles.Selectable, false);
        Height = 40;
        BackColor = Color.White;
        Font = new Font("Segoe UI", 9.5f);
        Name = "tabStrip";
        t.SelectedIndexChanged += delegate { Invalidate(); };
        t.ControlAdded += delegate { Invalidate(); };
        t.ControlRemoved += delegate { Invalidate(); };
    }
    // Where each tab is drawn (also what a click hits).
    public List<Rectangle> TabRects() {
        List<Rectangle> list = new List<Rectangle>();
        int x = 8;
        Font ic = Skin.IconFont;
        foreach (TabPage p in tabs.TabPages) {
            int w = TextRenderer.MeasureText(p.Text, Font).Width + 20;
            string g;
            if (ic != null && Skin.TabIcons.TryGetValue(p.Text, out g)) w += 22;
            list.Add(new Rectangle(x, 0, w, Height));
            x += w + 6;
        }
        return list;
    }
    protected override void OnPaint(PaintEventArgs e) {
        Graphics g = e.Graphics;
        g.Clear(BackColor);
        using (Pen pen = new Pen(Skin.Rule)) g.DrawLine(pen, 0, Height - 1, Width, Height - 1);
        List<Rectangle> rs = TabRects();
        Font ic = Skin.IconFont;
        for (int i = 0; i < rs.Count; i++) {
            TabPage p = tabs.TabPages[i];
            Rectangle r = rs[i];
            bool sel = i == tabs.SelectedIndex;
            if (!sel && i == hot) {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                using (GraphicsPath gp = Skin.Round(new RectangleF(r.X, 5, r.Width, r.Height - 10), 6))
                using (SolidBrush br = new SolidBrush(Color.FromArgb(240, 243, 247))) g.FillPath(br, gp);
                g.SmoothingMode = SmoothingMode.None;
            }
            Color fg = sel ? Skin.Ink : Skin.Slate;
            int x = r.X + 10;
            string glyph;
            if (ic != null && Skin.TabIcons.TryGetValue(p.Text, out glyph)) {
                TextRenderer.DrawText(g, glyph, ic, new Rectangle(x, 0, 20, Height - 2), sel ? Skin.Accent : Skin.Slate,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPadding);
                x += 22;
            }
            using (Font f = new Font(Font, sel ? FontStyle.Bold : FontStyle.Regular))
                TextRenderer.DrawText(g, p.Text, f, new Rectangle(x, 0, r.Right - x, Height - 2), fg,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix);
            if (sel) using (SolidBrush br = new SolidBrush(Skin.Accent)) g.FillRectangle(br, r.X + 4, Height - 3, r.Width - 8, 3);
        }
    }
    int HitTab(Point pt) { List<Rectangle> rs = TabRects(); for (int i = 0; i < rs.Count; i++) if (rs[i].Contains(pt)) return i; return -1; }
    protected override void OnMouseMove(MouseEventArgs e) { int h = HitTab(e.Location); if (h != hot) { hot = h; Cursor = h >= 0 ? Cursors.Hand : Cursors.Default; Invalidate(); } base.OnMouseMove(e); }
    protected override void OnMouseLeave(EventArgs e) { hot = -1; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) {
        int h = HitTab(e.Location);
        if (e.Button == MouseButtons.Left && h >= 0 && h < tabs.TabCount) tabs.SelectedIndex = h;
        base.OnMouseDown(e);
    }
}

// Click a column header to sort by it; click again to reverse. Numbers sort
// as numbers, times as times ("Sent Dec 11 9:42 AM": the words, then the
// time), blanks always last. Keys are worked out once per item per sort.
public class ListSorter : System.Collections.IComparer {
    public int Column; public bool Desc;
    class Key { public bool Blank; public bool IsNum; public double Num; public string Pre; public bool IsTime; public DateTime Time; public string Text; }
    Dictionary<ListViewItem, Key> cache = new Dictionary<ListViewItem, Key>();
    static System.Globalization.CultureInfo Inv = System.Globalization.CultureInfo.InvariantCulture;
    public ListSorter(int column, bool desc) { Column = column; Desc = desc; }

    public static ListSorter Apply(ListView lv, int column, bool desc) {
        ListSorter s = new ListSorter(column, desc);
        lv.ListViewItemSorter = s;
        lv.Invalidate();
        return s;
    }

    static Key Make(string t) {
        Key k = new Key();
        t = (t ?? "").Trim();
        k.Text = t;
        if (t.Length == 0 || t == "-") { k.Blank = true; return k; }
        double n;
        if (double.TryParse(t, System.Globalization.NumberStyles.Float, Inv, out n)) { k.IsNum = true; k.Num = n; return k; }
        if (t.IndexOf(':') >= 0 || t.IndexOf('-') > 0) {
            int i = 0;
            while (i >= 0 && i < t.Length) {
                DateTime d;
                if (ParseTime(t.Substring(i), out d)) {
                    k.IsTime = true; k.Time = d; k.Pre = t.Substring(0, i).Trim(); return k;
                }
                int sp = t.IndexOf(' ', i);
                i = sp < 0 ? -1 : sp + 1;
            }
        }
        return k;
    }

    // The station's own time formats (Format-ShortTime and the Tagged column);
    // a short date with no year is this year.
    static string[] Formats = { "MMM d h:mm tt", "yyyy-MM-dd h:mm tt", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyy-MM-ddTHH:mm:ssZ", "yyyy-MM-ddTHH:mm:ss.fffZ" };
    static bool ParseTime(string t, out DateTime d) {
        return DateTime.TryParseExact(t.Trim(), Formats, Inv, System.Globalization.DateTimeStyles.AllowWhiteSpaces, out d);
    }

    Key Get(ListViewItem it) {
        Key k;
        if (!cache.TryGetValue(it, out k)) {
            k = Make(Column < it.SubItems.Count ? it.SubItems[Column].Text : "");
            cache[it] = k;
        }
        return k;
    }

    public int Compare(object x, object y) {
        ListViewItem a = (ListViewItem)x, b = (ListViewItem)y;
        Key ka = Get(a), kb = Get(b);
        if (ka.Blank || kb.Blank) {
            if (ka.Blank && kb.Blank) return Tie(a, b);
            return ka.Blank ? 1 : -1;
        }
        int c;
        if (ka.IsNum && kb.IsNum) c = ka.Num.CompareTo(kb.Num);
        else if (ka.IsTime && kb.IsTime) {
            c = string.Compare(ka.Pre, kb.Pre, StringComparison.OrdinalIgnoreCase);
            if (c == 0) c = ka.Time.CompareTo(kb.Time);
        }
        else if (ka.IsNum != kb.IsNum) c = ka.IsNum ? -1 : 1;
        else c = string.Compare(ka.Text, kb.Text, StringComparison.OrdinalIgnoreCase);
        if (c == 0) return Tie(a, b);
        return Desc ? -c : c;
    }

    // Equal values keep the list's own order (the # column).
    static int Tie(ListViewItem a, ListViewItem b) {
        double na, nb;
        if (double.TryParse(a.Text, System.Globalization.NumberStyles.Float, Inv, out na) && double.TryParse(b.Text, System.Globalization.NumberStyles.Float, Inv, out nb)) return na.CompareTo(nb);
        return string.CompareOrdinal(a.Text, b.Text);
    }
}
}
'@
    $script:ThemeReady = $true
} catch {
    # No compiler (very locked-down PC): the station still works, in the plain look.
    $script:ThemeReady = $false
}

# Colours, for PowerShell code.
$script:Theme = @{
    Ink    = [System.Drawing.Color]::FromArgb(30, 35, 40)
    Slate  = [System.Drawing.Color]::FromArgb(90, 100, 112)
    Mist   = [System.Drawing.Color]::FromArgb(233, 237, 241)
    Rule   = [System.Drawing.Color]::FromArgb(205, 211, 218)
    White  = [System.Drawing.Color]::White
    Green  = [System.Drawing.Color]::FromArgb(23, 115, 63)
    Amber  = [System.Drawing.Color]::FromArgb(168, 106, 0)
    Red    = [System.Drawing.Color]::FromArgb(179, 38, 30)
    Cobalt = [System.Drawing.Color]::FromArgb(31, 95, 191)
    Violet = [System.Drawing.Color]::FromArgb(107, 63, 201)
    Teal   = [System.Drawing.Color]::FromArgb(14, 116, 128)
    Yellow = [System.Drawing.Color]::FromArgb(230, 172, 0)
}

function New-ThemeFont([string]$Family, [single]$Size, [System.Drawing.FontStyle]$Style = [System.Drawing.FontStyle]::Regular, [string]$Fallback = 'Segoe UI') {
    # Bahnschrift ships with Windows 10 and 11; anything older falls back.
    $f = New-Object System.Drawing.Font($Family, $Size, $Style)
    if ($f.Name -ne $Family) { $f.Dispose(); $f = New-Object System.Drawing.Font($Fallback, $Size, $Style) }
    return $f
}
$script:FontTag      = New-ThemeFont 'Bahnschrift SemiBold' 22 -Fallback 'Segoe UI Semibold'
$script:FontId       = New-ThemeFont 'Bahnschrift' 10
$script:FontCount    = New-ThemeFont 'Bahnschrift' 10.5
$script:FontSemibold = New-ThemeFont 'Segoe UI Semibold' 9

if ($script:ThemeReady) {
    $sc = [AssetTagger.Skin]::StatusColours
    $sc['Tagged'] = $script:Theme.Green; $sc['Spare'] = $script:Theme.Teal; $sc['In cart'] = $script:Theme.Violet
    $sc['Available'] = $script:Theme.Rule; $sc['Old list'] = $script:Theme.Slate; $sc['Needs serial'] = $script:Theme.Amber
    $sc['Check import'] = $script:Theme.Violet
    # Hand out and Check in: Assigned green, Available yellow, Broken and
    # Decommissioned black, Not collected (a student hasn't returned it) red.
    $sc['Assigned'] = $script:Theme.Green; $sc['Not tagged'] = $script:Theme.Rule
    $sc['Broken'] = $script:Theme.Ink; $sc['Decommissioned'] = $script:Theme.Ink
    $sc['Not collected'] = $script:Theme.Red; $sc['Stolen'] = $script:Theme.Red
    # Manage > Repairs (and In repair in the main list).
    $sc['In repair'] = $script:Theme.Amber; $sc['Ready'] = $script:Theme.Green; $sc['Repaired'] = $script:Theme.Teal
    $sc['Swapped back'] = $script:Theme.Green; $sc['Back to student'] = $script:Theme.Green
    # Google's device states, in Manage's lists.
    $sc['ACTIVE'] = $script:Theme.Green; $sc['DISABLED'] = $script:Theme.Red; $sc['DEPROVISIONED'] = $script:Theme.Slate
    # Manage > Student.
    $sc['Has it now'] = $script:Theme.Green; $sc['Last user'] = $script:Theme.Cobalt; $sc['Recent user'] = $script:Theme.Slate
    $sc['Handed out to this student'] = $script:Theme.Green; $sc['Handed out to another student'] = $script:Theme.Amber
    $sc['Not handed out'] = $script:Theme.Rule; $sc['Not tagged here'] = $script:Theme.Rule

    # Icons (Segoe Fluent Icons / Segoe MDL2 Assets code points) for buttons,
    # by name, and for Manage's tabs, by their text. A button too narrow for
    # its icon and text shows the text only.
    $script:ThemeIcons = @{
        btnFind = 0xE721; btnStudentCheckGoogle = 0xE774; btnStudentOpenDevice = 0xE8A7; btnStudentHistory = 0xE81C; btnStudentReason = 0xE70F
        btnRefresh = 0xE72C; btnGoogle = 0xE77B; btnAudit = 0xE9D5; btnDevUpdate = 0xE70F; btnDevMaint = 0xE90F
        btnDevTouches = 0xE81C; btnDevRecentUsers = 0xE716; btnDevDisable = 0xE72E; btnDevReenable = 0xE785
        btnDevReboot = 0xE7E8; btnDevWipeUsers = 0xE74D; btnBatchRun = 0xE768; btnBatchClear = 0xE894
        btnReportShow = 0xE890; btnReportExport = 0xE896; btnReportCopy = 0xE8C8; btnReportToBatch = 0xE8FD
        btnReportOpen = 0xE8E5; btnCartNew = 0xE710; btnCartEdit = 0xE70F; btnCartDelete = 0xE74D; btnCartLabels = 0xE749
        btnSave = 0xE74E; btnTagNew = 0xE8EC; btnRecycle = 0xE895
        btnRepairStart = 0xE90F; btnRepairLoaner = 0xE8AB; btnRepairDone = 0xE73E; btnRepairSwap = 0xE8AB; btnRepairTicket = 0xE8C8; btnRepairOpen = 0xE8A7
    }
    foreach ($k in $script:ThemeIcons.Keys) { [AssetTagger.Skin]::Icons[$k] = [string][char]$script:ThemeIcons[$k] }
    # Shortcut keys shown on their buttons (the keys themselves: Invoke-StationKey
    # in 20-Manage.ps1, and the menus).
    $script:ThemeKeys = @{
        rbHandOut = 'F2'; rbCheckIn = 'F3'; btnManage = 'Ctrl+M'; btnFind = 'Enter'; btnStudentCheckGoogle = 'Ctrl+G'
        btnReprint = 'Ctrl+R'; btnVoid = 'Ctrl+Z'; btnJump = 'Ctrl+J'
    }
    foreach ($k in $script:ThemeKeys.Keys) { [AssetTagger.Skin]::KeyHints[$k] = [string]$script:ThemeKeys[$k] }
    $ti = [AssetTagger.Skin]::TabIcons
    $ti['Device'] = [string][char]0xE7F8; $ti['Student'] = [string][char]0xE77B; $ti['Carts'] = [string][char]0xE7BF
    $ti['Batch'] = [string][char]0xE8FD; $ti['Reports'] = [string][char]0xE9D2; $ti['Repairs'] = [string][char]0xE90F
}

function Set-StatusColoursForMode([string]$Mode) {
    # 'Available' is an unused asset ID in Tag new devices (grey), and a device
    # ready to hand out in Hand out and Check in (yellow).
    if (-not $script:ThemeReady) { return }
    [AssetTagger.Skin]::StatusColours['Available'] = if ($Mode -in 'HandOut', 'CheckIn') { $script:Theme.Yellow } else { $script:Theme.Rule }
}

# Buttons that are the main action of their window (besides each window's
# AcceptButton): filled graphite. Danger buttons: filled red.
$script:ThemePrimary = @('btnSend', 'btnFind', 'btnBatchRun', 'btnReportShow', 'btnSave', 'btnLookup', 'btnCartPut')
$script:ThemeDanger = @('btnDeprovisionOk', 'btnRecycleDeprovision')

function Set-ButtonLook($b, [string]$Kind = '') {
    # Kind: primary, danger, or '' (white). Then rounded.
    if (-not $script:ThemeReady) { return }
    switch ($Kind) {
        'primary' { $b.BackColor = $script:Theme.Ink; $b.ForeColor = [System.Drawing.Color]::White }
        'danger'  { $b.BackColor = $script:Theme.Red; $b.ForeColor = [System.Drawing.Color]::White }
        default {
            $p = $b.Parent
            if ($b.BackColor -eq [System.Drawing.SystemColors]::Control -or ($p -and $b.BackColor -eq $p.BackColor)) { $b.BackColor = [System.Drawing.Color]::White }
            if ($b.ForeColor -eq [System.Drawing.SystemColors]::ControlText) { $b.ForeColor = $script:Theme.Ink }
        }
    }
    [AssetTagger.Skin]::Button($b)
}

function Set-StationTheme($Root) {
    # Walks a window and gives every control the station's look. Safe to run
    # twice. Lists with their own drawing (the main list) are left alone.
    if (-not $script:ThemeReady -or -not $Root) { return }
    $accept = if ($Root -is [System.Windows.Forms.Form]) { $Root.AcceptButton } else { $null }
    if ($Root.BackColor -eq [System.Drawing.SystemColors]::Control) { $Root.BackColor = [System.Drawing.Color]::White }
    $stack = New-Object System.Collections.Stack
    foreach ($c in $Root.Controls) { $stack.Push($c) }
    while ($stack.Count) {
        $c = $stack.Pop()
        foreach ($k in $c.Controls) { $stack.Push($k) }
        if ($c -is [System.Windows.Forms.Button]) {
            $kind = if ($script:ThemeDanger -contains $c.Name) { 'danger' } elseif ($accept -and [object]::ReferenceEquals($c, $accept)) { 'primary' } elseif ($script:ThemePrimary -contains $c.Name) { 'primary' } else { '' }
            Set-ButtonLook $c $kind
        } elseif (($c -is [System.Windows.Forms.RadioButton] -or $c -is [System.Windows.Forms.CheckBox]) -and $c.Appearance -eq 'Button') {
            Set-ButtonLook $c
        } elseif ($c -is [System.Windows.Forms.Label] -or $c -is [System.Windows.Forms.CheckBox] -or $c -is [System.Windows.Forms.RadioButton] -or $c -is [System.Windows.Forms.GroupBox]) {
            if ($c.ForeColor -eq [System.Drawing.SystemColors]::ControlText) { $c.ForeColor = $script:Theme.Ink }
        } elseif ($c -is [System.Windows.Forms.TextBoxBase] -and $c.ReadOnly -and $c.BackColor -eq [System.Drawing.SystemColors]::Control) {
            # Read-only text (lookups, reports): a light page, not grey.
            $c.BackColor = [System.Drawing.Color]::FromArgb(248, 249, 251)
        } elseif ($c -is [System.Windows.Forms.ListView]) {
            if (-not $c.OwnerDraw) { [AssetTagger.Skin]::List($c, 28, -1, -1, $null) }
        }
    }
}

# ---------------------------------------------------------------- resizing
# Lists whose columns fill their width. Each column keeps the width it was
# made with (its base); one column (-Fill) takes whatever is left over, so a
# wider window shows more of it instead of blank space. Narrower than the
# columns add up to, they shrink together, down to -Floor of their base
# widths, and then the list scrolls sideways. Dragging a column's edge sets
# that column's base; a hidden column (width 0) stays hidden.
$script:ListFill = @{}

function Enable-ListFill($List, [int]$Fill, [double]$Floor = 1.0) {
    $bases = New-Object 'int[]' $List.Columns.Count
    for ($i = 0; $i -lt $bases.Count; $i++) { $bases[$i] = $List.Columns[$i].Width }
    $script:ListFill[$List] = @{ Bases = $bases; Fill = $Fill; Floor = $Floor; Busy = $false }
    $List.Add_Resize({ param($s, $e) Update-ListFill $s })
    $List.Add_ColumnWidthChanged({
        param($s, $e)
        $f = $script:ListFill[$s]
        if (-not $f -or $f.Busy -or $e.ColumnIndex -eq $f.Fill -or $e.ColumnIndex -ge $f.Bases.Count) { return }
        $f.Bases[$e.ColumnIndex] = $s.Columns[$e.ColumnIndex].Width
        Update-ListFill $s
    })
    Update-ListFill $List
}

function Set-ListColumnBase($List, [hashtable]$Widths) {
    # @{ column = width }: new base widths (0 hides a column), then refit.
    $f = $script:ListFill[$List]
    foreach ($k in $Widths.Keys) {
        if ($f) { $f.Bases[[int]$k] = [int]$Widths[$k] } else { $List.Columns[[int]$k].Width = [int]$Widths[$k] }
    }
    if ($f) { Update-ListFill $List }
}

function Get-ListColumnBase($List, [int]$Column) {
    $f = $script:ListFill[$List]
    if ($f) { return $f.Bases[$Column] }
    return $List.Columns[$Column].Width
}

function Update-ListFill($List, [int]$Width = -1) {
    # -Width: fit for that list width (the tests).
    $f = $script:ListFill[$List]
    if (-not $f -or $f.Busy) { return }
    $b = $f.Bases
    $total = 0; foreach ($x in $b) { $total += $x }
    if ($total -le 0) { return }
    $w = if ($Width -ge 0) { $Width } else { $List.Width }
    # Room for the border and a vertical scrollbar, so filling never brings
    # on a sideways one when the list grows long enough to scroll.
    $avail = $w - 4 - [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth
    $scale = 1.0
    if ($avail -lt $total) { $scale = [Math]::Max($f.Floor, $avail / $total) }
    $widths = New-Object 'int[]' $b.Count
    $sum = 0
    for ($i = 0; $i -lt $b.Count; $i++) { $widths[$i] = [int][Math]::Floor($b[$i] * $scale); $sum += $widths[$i] }
    if ($b[$f.Fill] -gt 0 -and $sum -lt $avail) { $widths[$f.Fill] += $avail - $sum }
    $f.Busy = $true
    try {
        $List.BeginUpdate()
        for ($i = 0; $i -lt $b.Count; $i++) { if ($List.Columns[$i].Width -ne $widths[$i]) { $List.Columns[$i].Width = $widths[$i] } }
    }
    finally { $List.EndUpdate(); $f.Busy = $false }
}

function Set-DialogSizable($Dialog, $Grow, [double]$Split = 0.5) {
    # A window that can be resized, never smaller than it was made, with
    # -Grow (its main list or text) taking the extra room. Call it once every
    # control is in place; the others are anchored by where they sit:
    #   below -Grow                      move down with the bottom edge
    #   starting right of -Split of its
    #     width (or right of it)          move with the right edge
    #   reaching its right edge          stretch sideways
    #   beside it, as tall as it         stretch downwards
    # A control placed again later should be placed from another control's
    # position, not from fixed numbers.
    $Dialog.FormBorderStyle = 'Sizable'
    $Dialog.MaximizeBox = $true
    $Dialog.SizeGripStyle = 'Show'
    $Dialog.MinimumSize = $Dialog.Size
    $g = $Grow.Bounds
    $mid = $g.Left + [int]($g.Width * $Split)
    foreach ($c in @($Dialog.Controls)) {
        if ([object]::ReferenceEquals($c, $Grow)) { $c.Anchor = 'Top,Bottom,Left,Right'; continue }
        $v = if ($c.Top -ge $g.Bottom - 2) { 'Bottom' }
             elseif ($c.Bottom -gt $g.Top + 2 -and $c.Bottom -ge $g.Bottom - 6) { 'Top,Bottom' }
             else { 'Top' }
        $h = if ($c.Left -ge $mid) { 'Right' }
             elseif ($c.Right -ge $g.Right - 6) { 'Left,Right' }
             else { 'Left' }
        $c.Anchor = "$v,$h"
    }
}
function Register-StationForm($Form) {
    # Every window calls this once it is made: the look is applied as it
    # loads, when all its controls are in place.
    if (-not $Form) { return }
    # The Windows 11 frame (graphite title bar, rounded corners).
    if ($script:ThemeReady) { try { [AssetTagger.Skin]::Frame($Form) } catch { } }
    $Form.Add_Load({ try { Set-StationTheme $this } catch { } })
}
