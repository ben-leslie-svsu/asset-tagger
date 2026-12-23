namespace Ats.Core;

/// <summary>A QR code for the front office setup card: byte mode, error correction M, versions 1 to 20.
/// Small on purpose, so ATS needs no outside package. Follows ISO/IEC 18004 (and Project Nayuki's reading of it).</summary>
public static class QrCode
{
    // Error correction M: codewords per block, then (blocks, data codewords) of the short blocks; long ones carry one more.
    static readonly (int Ecc, int Short, int Data, int Long)[] M =
    [
        default, (10, 1, 16, 0), (16, 1, 28, 0), (26, 1, 44, 0), (18, 2, 32, 0), (24, 2, 43, 0), (16, 4, 27, 0), (18, 4, 31, 0),
        (22, 2, 38, 2), (22, 3, 36, 2), (26, 4, 43, 1), (30, 1, 50, 4), (22, 6, 36, 2), (22, 8, 37, 1), (24, 4, 40, 5),
        (24, 5, 41, 5), (28, 7, 45, 3), (28, 10, 46, 1), (26, 9, 43, 4), (26, 3, 44, 11), (26, 3, 41, 13),
    ];

    /// <summary>Rows of the code, true for dark, without the quiet zone around it.</summary>
    public static bool[,] Encode(string text)
    {
        var bytes = System.Text.Encoding.UTF8.GetBytes(text);
        int ver = 1;
        for (; ver <= 20; ver++) if (4 + (ver < 10 ? 8 : 16) + bytes.Length * 8 <= DataCodewords(ver) * 8) break;
        if (ver > 20) throw new RefusedException("That is too long for a QR code.");

        // The data: mode, count, bytes, end, padding.
        var bits = new List<bool>();
        void Put(int v, int n) { for (var i = n - 1; i >= 0; i--) bits.Add(((v >> i) & 1) != 0); }
        Put(4, 4); Put(bytes.Length, ver < 10 ? 8 : 16);
        foreach (var b in bytes) Put(b, 8);
        var cap = DataCodewords(ver) * 8;
        Put(0, Math.Min(4, cap - bits.Count));
        Put(0, (8 - bits.Count % 8) % 8);
        for (var pad = 0xEC; bits.Count < cap; pad ^= 0xEC ^ 0x11) Put(pad, 8);
        var data = new byte[bits.Count / 8];
        for (var i = 0; i < bits.Count; i++) if (bits[i]) data[i >> 3] |= (byte)(0x80 >> (i & 7));

        // Blocks, each with its error correction, then read across them.
        var (ecc, shortN, shortD, longN) = M[ver];
        var blocks = new List<(byte[] D, byte[] E)>();
        var div = Divisor(ecc);
        for (int k = 0, at = 0; k < shortN + longN; k++)
        {
            var n = shortD + (k < shortN ? 0 : 1);
            var d = data[at..(at + n)]; at += n;
            blocks.Add((d, Remainder(d, div)));
        }
        var all = new List<byte>();
        for (var i = 0; i <= shortD; i++) foreach (var b in blocks) if (i < b.D.Length) all.Add(b.D[i]);
        for (var i = 0; i < ecc; i++) foreach (var b in blocks) all.Add(b.E[i]);

        var q = new Grid(ver);
        q.Draw();
        q.Place([.. all]);
        int best = 0, score = int.MaxValue;
        for (var m = 0; m < 8; m++)
        {
            q.Mask(m); q.Format(m);
            var s = q.Penalty();
            if (s < score) (best, score) = (m, s);
            q.Mask(m);   // undone: a mask is its own opposite
        }
        q.Mask(best); q.Format(best);
        return q.Dark;
    }

    /// <summary>An SVG of it, with the quiet zone, for the screen.</summary>
    public static string Svg(string text)
    {
        var m = Encode(text); var n = m.GetLength(0);
        var sb = new System.Text.StringBuilder($"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {n + 8} {n + 8}\" shape-rendering=\"crispEdges\"><rect width=\"100%\" height=\"100%\" fill=\"#fff\"/><path fill=\"#000\" d=\"");
        for (var y = 0; y < n; y++) for (var x = 0; x < n; x++) if (m[y, x]) sb.Append($"M{x + 4} {y + 4}h1v1h-1z");
        return sb.Append("\"/></svg>").ToString();
    }

    static int RawModules(int ver)
    {
        var r = (16 * ver + 128) * ver + 64;
        if (ver >= 2) { var a = ver / 7 + 2; r -= (25 * a - 10) * a - 55; if (ver >= 7) r -= 36; }
        return r;
    }

    static int DataCodewords(int ver) { var (e, s, d, l) = M[ver]; return s * d + l * (d + 1); }

    /// <summary>For the tests: the table agrees with the size of each version.</summary>
    public static bool TableFits() => Enumerable.Range(1, 20).All(v => DataCodewords(v) + M[v].Ecc * (M[v].Short + M[v].Long) == RawModules(v) / 8);

    static byte Mul(int x, int y)
    {
        var z = 0;
        for (var i = 7; i >= 0; i--) { z = (z << 1) ^ ((z >> 7) * 0x11D); z ^= ((y >> i) & 1) * x; }
        return (byte)z;
    }

    static byte[] Divisor(int degree)
    {
        var r = new byte[degree]; r[degree - 1] = 1; var root = 1;
        for (var i = 0; i < degree; i++)
        {
            for (var j = 0; j < degree; j++) { r[j] = Mul(r[j], root); if (j + 1 < degree) r[j] ^= r[j + 1]; }
            root = Mul(root, 2);
        }
        return r;
    }

    static byte[] Remainder(byte[] data, byte[] div)
    {
        var r = new byte[div.Length];
        foreach (var b in data)
        {
            var f = b ^ r[0];
            Array.Copy(r, 1, r, 0, r.Length - 1); r[^1] = 0;
            for (var i = 0; i < r.Length; i++) r[i] ^= Mul(div[i], f);
        }
        return r;
    }

    sealed class Grid(int ver)
    {
        readonly int n = ver * 4 + 17;
        public readonly bool[,] Dark = new bool[ver * 4 + 17, ver * 4 + 17];
        readonly bool[,] fixedAt = new bool[ver * 4 + 17, ver * 4 + 17];

        void Set(int x, int y, bool dark) { Dark[y, x] = dark; fixedAt[y, x] = true; }

        public void Draw()
        {
            for (var i = 0; i < n; i++) { Set(6, i, i % 2 == 0); Set(i, 6, i % 2 == 0); }
            Finder(3, 3); Finder(n - 4, 3); Finder(3, n - 4);
            var at = Aligns(); var last = at.Count - 1;
            for (var i = 0; i <= last; i++)
                for (var j = 0; j <= last; j++)
                    if (!(i == 0 && j == 0 || i == 0 && j == last || i == last && j == 0)) Align(at[i], at[j]);
            Format(0);   // keeps the place; the real one goes in after the mask
            if (ver >= 7)
            {
                var r = ver;
                for (var i = 0; i < 12; i++) r = (r << 1) ^ ((r >> 11) * 0x1F25);
                var bits = ver << 12 | r;
                for (var i = 0; i < 18; i++) { var d = ((bits >> i) & 1) != 0; int a = n - 11 + i % 3, b = i / 3; Set(a, b, d); Set(b, a, d); }
            }
        }

        void Finder(int cx, int cy)
        {
            for (var dy = -4; dy <= 4; dy++)
                for (var dx = -4; dx <= 4; dx++)
                {
                    int x = cx + dx, y = cy + dy, d = Math.Max(Math.Abs(dx), Math.Abs(dy));
                    if (x >= 0 && x < n && y >= 0 && y < n) Set(x, y, d != 2 && d != 4);
                }
        }

        void Align(int cx, int cy)
        {
            for (var dy = -2; dy <= 2; dy++) for (var dx = -2; dx <= 2; dx++) Set(cx + dx, cy + dy, Math.Max(Math.Abs(dx), Math.Abs(dy)) != 1);
        }

        List<int> Aligns()
        {
            if (ver == 1) return [];
            var a = ver / 7 + 2;
            var step = (ver * 4 + a * 2 + 1) / (a * 2 - 2) * 2;
            var r = new List<int> { 6 };
            for (var p = n - 7; r.Count < a; p -= step) r.Insert(1, p);
            return r;
        }

        public void Format(int mask)
        {
            var data = 0 << 3 | mask;   // M is 00
            var r = data;
            for (var i = 0; i < 10; i++) r = (r << 1) ^ ((r >> 9) * 0x537);
            var bits = (data << 10 | r) ^ 0x5412;
            bool B(int i) => ((bits >> i) & 1) != 0;
            for (var i = 0; i <= 5; i++) Set(8, i, B(i));
            Set(8, 7, B(6)); Set(8, 8, B(7)); Set(7, 8, B(8));
            for (var i = 9; i < 15; i++) Set(14 - i, 8, B(i));
            for (var i = 0; i < 8; i++) Set(n - 1 - i, 8, B(i));
            for (var i = 8; i < 15; i++) Set(8, n - 15 + i, B(i));
            Set(8, n - 8, true);
        }

        public void Place(byte[] data)
        {
            var i = 0;
            for (var right = n - 1; right >= 1; right -= 2)
            {
                if (right == 6) right = 5;
                for (var v = 0; v < n; v++)
                    for (var j = 0; j < 2; j++)
                    {
                        var x = right - j;
                        var y = ((right + 1) & 2) == 0 ? n - 1 - v : v;
                        if (!fixedAt[y, x] && i < data.Length * 8) { Dark[y, x] = ((data[i >> 3] >> (7 - (i & 7))) & 1) != 0; i++; }
                    }
            }
        }

        public void Mask(int m)
        {
            for (var y = 0; y < n; y++)
                for (var x = 0; x < n; x++)
                {
                    if (fixedAt[y, x]) continue;
                    var flip = m switch
                    {
                        0 => (x + y) % 2 == 0,
                        1 => y % 2 == 0,
                        2 => x % 3 == 0,
                        3 => (x + y) % 3 == 0,
                        4 => (x / 3 + y / 2) % 2 == 0,
                        5 => x * y % 2 + x * y % 3 == 0,
                        6 => (x * y % 2 + x * y % 3) % 2 == 0,
                        _ => ((x + y) % 2 + x * y % 3) % 2 == 0,
                    };
                    if (flip) Dark[y, x] = !Dark[y, x];
                }
        }

        /// <summary>How hard it would be to read: runs, blocks, finder look-alikes and balance.</summary>
        public int Penalty()
        {
            var s = 0; var dark = 0;
            for (var pass = 0; pass < 2; pass++)
                for (var a = 0; a < n; a++)
                {
                    var run = 0; var last = false; var line = new bool[n];
                    for (var b = 0; b < n; b++)
                    {
                        var d = pass == 0 ? Dark[a, b] : Dark[b, a];
                        line[b] = d;
                        if (b > 0 && d == last) run++; else { if (run >= 5) s += run - 2; run = 1; last = d; }
                    }
                    if (run >= 5) s += run - 2;
                    for (var b = 0; b + 11 <= n; b++)
                        if (Is(line, b, "10111010000") || Is(line, b, "00001011101")) s += 40;
                }
            for (var y = 0; y < n; y++)
                for (var x = 0; x < n; x++)
                {
                    if (Dark[y, x]) dark++;
                    if (x + 1 < n && y + 1 < n && Dark[y, x] == Dark[y, x + 1] && Dark[y, x] == Dark[y + 1, x] && Dark[y, x] == Dark[y + 1, x + 1]) s += 3;
                }
            s += Math.Abs(dark * 20 - n * n * 10) / (n * n) * 10;
            return s;
        }

        static bool Is(bool[] line, int at, string p)
        {
            for (var i = 0; i < p.Length; i++) if (line[at + i] != (p[i] == '1')) return false;
            return true;
        }
    }
}
