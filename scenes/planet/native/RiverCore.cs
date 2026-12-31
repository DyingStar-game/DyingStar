using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;

/// <summary>
/// The rivers of a body, read from its rivers file (magic DSRV): where each one runs, how
/// wide, how deep, how high its water stands and how fast it goes, as functions of a direction. The ground of the terrain
/// (Ground), the server's collision, the drawn water and its simulation all read the same functions.
///
/// A river is a chain of nodes some 700 m apart, from its spring down. Between two nodes the axis is a Catmull-Rom curve,
/// moved sideways by its meanders (Meander: a phase the file carries, one half wave every eleven half widths), cut in short
/// straight steps (Reach). The file is cut in blocks of a cube grid, each complete by itself: a block is read when first
/// asked for, from any thread, and gives the same numbers whoever asks.
///
/// Where the land is steep the file says where the river falls and how far (Reach.FallAt, FallM): it goes down by runs and falls
/// (Stage), each fall with its lip, its cliff that goes on in the valley's sides, and its pool.
///
/// No Math.Sin, Pow or Exp: + - * / and Math.Sqrt give the same bits on the server and on every player's machine.
/// </summary>
internal sealed partial class RiverCore
{
    /// <summary>Bump when what Ground answers changes: it enters the terrain cache key.</summary>
    public const int Version = 5;
    /// <summary>How deep the rounding of a valley's rim is, at most (m).</summary>
    private const double RimM = 12.0;
    /// <summary>Over how much (m) the spur between two valleys is rounded, and how many rivers are told apart at one place.</summary>
    private const double SpurM = 16.0;
    private const int MaxCourses = 8, Means = 7;
    /// <summary>How far from the water (m) a river still shapes the ground, and where that starts to fade.</summary>
    public const double ReachM = 3000.0, FadeM = 2400.0;
    /// <summary>Half wave of a meander, in half widths.</summary>
    private const double HalfWave = 11.0;
    /// <summary>The valley's sides: how steep they end (tan), and how far from the bank they start to rise (half widths, m).</summary>
    private const double SideSlope = 0.42, FlatW = 3.0, FlatM = 30.0;
    /// <summary>A coarser grid than this (m) carries no river.</summary>
    public const double CoarseM = 420.0;
    /// <summary>A river stands at least so high (m) over the sea it comes down to, less and less where it fades into it: at the very height
    /// of the sea, both surfaces would show through each other.</summary>
    private const double OverSeaM = 0.35;
    private const int MaxBlocks = 256, MaxSteps = 160;
    /// <summary>How much steeper the valley's sides stand where the river falls: a gorge.</summary>
    private const double Gorge = 2.1;
    /// <summary>How steep the rock stands that bears a river's falls over a deeper valley.</summary>
    private const double SpurSlope = 1.6;
    /// <summary>Where a river falls, the nearest water decides alone this near to its edge (m), and no more from there on.</summary>
    private const double FallsNearM = 28.0, FallsFarM = 120.0;

    /// <summary>One stretch of river between two nodes, cut in short steps.</summary>
    internal sealed class Reach
    {
        /// <summary>Its first node, unique in the body.</summary>
        public int Id;
        public int Seed;
        public int N;
        /// <summary>The axis (m, the planet's frame, on the sphere of the body's radius), N + 1 points.</summary>
        public double[] X, Y, Z;
        /// <summary>At each point: half width, water level, depth, presence (0..1), widened floor (m), metres from the first point, slope.</summary>
        public double[] Hw, Level, Depth, Pres, Floor, Along, Slope;
        /// <summary>The direction at both ends (x, y, z of the first, then of the last), the same for the two stretches that meet there; null
        /// at the end of a river.</summary>
        public double[] Joint0, Joint1;
        /// <summary>Phase of the meanders at both ends, and how fast the water goes (m/s) there.</summary>
        public double Phase0, Phase1;
        /// <summary>Its middle and the radius of a ball holding its axis.</summary>
        public double Cx, Cy, Cz, Cr;
        /// <summary>The chord, for a quick look: ends, and how far the axis strays from it.</summary>
        public double Stray, HwMax, LevelMin, LevelMax, FloorMax;
        /// <summary>Its falls: where the lip of each stands (metres along) and how high it is (m), the first upstream; null without any. What
        /// the river goes down between them, as a slope.</summary>
        public double[] FallAt, FallM;
        public double Run, Top;
        /// <summary>At each point, how much steeper than elsewhere the valley's sides are; null: not at all.</summary>
        public double[] Steep;
    }

    private sealed class Block
    {
        public Reach[] Reaches = Array.Empty<Reach>();
        /// <summary>For each of Cells x Cells cells of the block, the reaches that may touch it.</summary>
        public Reach[][] Cells;
        public long Tick;
    }

    private const int CellsPerSide = 48;
    private static readonly Reach[] None = Array.Empty<Reach>();
    private readonly Func<int, int, byte[]> _read;
    private readonly int _side;
    public readonly double Radius;
    public readonly string Signature;
    private readonly Dictionary<int, (int At, int Size)> _where = new();
    private readonly ConcurrentDictionary<int, Lazy<Block>> _blocks = new();
    private long _tick;
    /// <summary>The widest reach (half width, m) of every block read once. The view from afar asks for the wide rivers alone, and the disc it
    /// looks at holds more blocks than MaxBlocks: read and made again at every look, they were 80 to 90 % of what the game allocated in
    /// flight, and the pauses that went with it (2026-12-24).</summary>
    private readonly ConcurrentDictionary<int, double> _widest = new();

    /// <summary>[param head] the file's first bytes, [param read] (offset, size) → its bytes, from any thread.</summary>
    public RiverCore(Func<int, int, byte[]> read)
    {
        _read = read;
        byte[] h = read(0, 32);
        if (h.Length < 32 || h[0] != 'D' || h[1] != 'S' || h[2] != 'R' || h[3] != 'V' || BitConverter.ToUInt32(h, 4) != 2)
            throw new InvalidDataException("not a rivers file");
        _side = (int)BitConverter.ToUInt32(h, 8);
        Radius = BitConverter.ToDouble(h, 12);
        Signature = Convert.ToHexString(h, 20, 8).ToLowerInvariant();
        int n = (int)BitConverter.ToUInt32(h, 28);
        byte[] index = read(32, 12 * n);
        for (int i = 0; i < n; i++)
            _where[(int)BitConverter.ToUInt32(index, 12 * i)] = ((int)BitConverter.ToUInt32(index, 12 * i + 4), (int)BitConverter.ToUInt32(index, 12 * i + 8));
    }

    public int BlockCount => _where.Count;

    // ------------------------------------------------------------------ the cube grid

    /// <summary>The cube face of a direction and its position on it, 0..1 (ecrire.py: axes in x, y, z order, the major one left out).</summary>
    private static int Face(double x, double y, double z, out double u, out double v)
    {
        double ax = Math.Abs(x), ay = Math.Abs(y), az = Math.Abs(z);
        int f; double a, b, m;
        if (ax >= ay && ax >= az) { f = x > 0 ? 0 : 1; m = ax; a = y; b = z; }
        else if (ay >= az) { f = y > 0 ? 2 : 3; m = ay; a = x; b = z; }
        else { f = z > 0 ? 4 : 5; m = az; a = x; b = y; }
        u = (a / m + 1.0) * 0.5; v = (b / m + 1.0) * 0.5;
        return f;
    }

    /// <summary>The reaches whose ground may hold direction (x, y, z).</summary>
    private Reach[] Near(double x, double y, double z)
    {
        int f = Face(x, y, z, out double u, out double v);
        double gu = u * _side, gv = v * _side;
        int i = Math.Clamp((int)gu, 0, _side - 1), j = Math.Clamp((int)gv, 0, _side - 1);
        int key = (f * _side + j) * _side + i;
        if (!_where.ContainsKey(key)) return None;
        Block b = Get(key);
        int ci = Math.Clamp((int)((gu - i) * CellsPerSide), 0, CellsPerSide - 1), cj = Math.Clamp((int)((gv - j) * CellsPerSide), 0, CellsPerSide - 1);
        return b.Cells[cj * CellsPerSide + ci] ?? None;
    }

    private Block Get(int key)
    {
        if (!_blocks.TryGetValue(key, out var lazy))
        {
            if (_blocks.Count >= MaxBlocks) Forget();
            lazy = _blocks.GetOrAdd(key, k => new Lazy<Block>(() => Load(k)));
        }
        Block b = lazy.Value;
        b.Tick = System.Threading.Interlocked.Increment(ref _tick);
        return b;
    }

    /// <summary>Drops the older half of the blocks read: any of them reads back the same.</summary>
    private void Forget()
    {
        var l = new List<(long, int)>();
        foreach (var kv in _blocks) if (kv.Value.IsValueCreated) l.Add((kv.Value.Value.Tick, kv.Key));
        l.Sort();
        for (int i = 0; i < l.Count / 2; i++) _blocks.TryRemove(l[i].Item2, out _);
    }

    private Block Load(int key)
    {
        var (at, size) = _where[key];
        byte[] raw;
        using (var z = new ZLibStream(new MemoryStream(_read(at, size)), CompressionMode.Decompress))
        using (var o = new MemoryStream()) { z.CopyTo(o); raw = o.ToArray(); }
        var reaches = new List<Reach>();
        int p = 4, runs = (int)BitConverter.ToUInt32(raw, 0);
        for (int r = 0; r < runs; r++)
        {
            int first = (int)BitConverter.ToUInt32(raw, p), seed = (int)BitConverter.ToUInt32(raw, p + 4), n = BitConverter.ToUInt16(raw, p + 8);
            int before = raw[p + 10], after = raw[p + 11];
            long x = BitConverter.ToInt32(raw, p + 12), y = BitConverter.ToInt32(raw, p + 16), zz = BitConverter.ToInt32(raw, p + 20), lv = BitConverter.ToInt32(raw, p + 24);
            double phase = BitConverter.ToDouble(raw, p + 28);
            p += 36;
            var nx = new double[n]; var ny = new double[n]; var nz = new double[n]; var level = new double[n]; var hw = new double[n]; var amp = new double[n]; var pres = new double[n]; var floor = new double[n];
            int m = n - 1, px = p, py = p + 2 * m, pz = p + 4 * m, pd = p + 6 * m, ph = p + 8 * m, pa = ph + 2 * n, pp = pa + n, pf = pp + n, pw = pf + n;
            for (int i = 0; i < n; i++)
            {
                if (i > 0)
                {
                    x += BitConverter.ToInt16(raw, px + 2 * (i - 1)); y += BitConverter.ToInt16(raw, py + 2 * (i - 1)); zz += BitConverter.ToInt16(raw, pz + 2 * (i - 1));
                    lv -= 2 * BitConverter.ToUInt16(raw, pd + 2 * (i - 1));
                }
                nx[i] = x / 10.0; ny[i] = y / 10.0; nz[i] = zz / 10.0; level[i] = lv / 100.0;
                hw[i] = BitConverter.ToUInt16(raw, ph + 2 * i) / 50.0;
                amp[i] = raw[pa + i] / 50.0 * hw[i]; pres[i] = raw[pp + i] / 255.0; floor[i] = raw[pw + i] * 16.0;
                level[i] = Math.Max(level[i], OverSeaM * MountainNoiseCore.Smoothstep(0.2, 0.9, pres[i]));
            }
            p = pw + n;
            var falls = new double[n][];
            for (int i = 0; i + 1 < n; i++)
            {
                if ((raw[pf + i] & 128) == 0) continue;
                int count = raw[p++]; falls[i] = new double[2 * count];
                for (int k = 0; k < count; k++, p += 4) { falls[i][2 * k] = BitConverter.ToUInt16(raw, p) / 65535.0; falls[i][2 * k + 1] = BitConverter.ToUInt16(raw, p + 2) / 10.0; }
            }
            // The slope at a node: the mean of the two steps it joins.
            var slope = new double[n];
            for (int i = 0; i < n; i++)
            {
                int q0 = Math.Max(i - 1, 0), q1 = Math.Min(i + 1, n - 1);
                double run = Math.Sqrt(Sq(nx[i] - nx[q0], ny[i] - ny[q0], nz[i] - nz[q0])) + Math.Sqrt(Sq(nx[q1] - nx[i], ny[q1] - ny[i], nz[q1] - nz[i]));
                slope[i] = (level[q0] - level[q1]) / Math.Max(run, 1.0);
            }
            // The phase the file gives is that of the run's first node of its own (after the spare one).
            for (int i = before; i + 1 < n - after; i++)
            {
                double dx = nx[i + 1] - nx[i], dy = ny[i + 1] - ny[i], dz = nz[i + 1] - nz[i], len = Math.Sqrt(dx * dx + dy * dy + dz * dz);
                double next = phase + len / (HalfWave * 0.5 * (hw[i] + hw[i + 1]));
                int a = Math.Max(i - 1, 0), b = Math.Min(i + 2, n - 1);
                reaches.Add(Cut(first + i, seed, len, phase, next, nx, ny, nz, a, i, b, level, hw, amp, pres, floor, slope,
                    falls[i] == null && i + 2 == n && after == 0 && amp[n - 1] == 0.0 && pres[n - 1] > 0.9, falls));
                int got = reaches.Count - 1;
                if (i > 0) reaches[got].Joint0 = Joint(i, phase, seed, nx, ny, nz, hw, amp);
                if (i + 2 < n) reaches[got].Joint1 = Joint(i + 1, next, seed, nx, ny, nz, hw, amp);
                phase = next;
            }
        }
        var block = new Block { Reaches = reaches.ToArray(), Cells = new Reach[CellsPerSide * CellsPerSide][] };
        // The block's cells: each cell's ball against each reach's.
        int bi = key % _side, bj = key / _side % _side, face = key / (_side * _side);
        var list = new List<Reach>();
        for (int cj = 0; cj < CellsPerSide; cj++)
            for (int ci = 0; ci < CellsPerSide; ci++)
            {
                FromFace(face, (bi + (ci + 0.5) / CellsPerSide) / _side, (bj + (cj + 0.5) / CellsPerSide) / _side, out double cx, out double cy, out double cz);
                FromFace(face, (bi + (double)ci / CellsPerSide) / _side, (bj + (double)cj / CellsPerSide) / _side, out double ex, out double ey, out double ez);
                FromFace(face, (bi + (ci + 1.0) / CellsPerSide) / _side, (bj + (cj + 1.0) / CellsPerSide) / _side, out double gx, out double gy, out double gz);
                double rad = 1.1 * Math.Sqrt(Math.Max(Sq(ex - cx, ey - cy, ez - cz), Sq(gx - cx, gy - cy, gz - cz))) * Radius;
                list.Clear();
                foreach (Reach q in block.Reaches)
                {
                    double d = Math.Sqrt(Sq(q.Cx - cx * Radius, q.Cy - cy * Radius, q.Cz - cz * Radius));
                    if (d < q.Cr + rad + ReachM + q.HwMax && ChordDistance(q, cx * Radius, cy * Radius, cz * Radius) < q.Stray + rad + ReachM + q.HwMax) list.Add(q);
                }
                if (list.Count > 0) block.Cells[cj * CellsPerSide + ci] = list.ToArray();
            }
        double widest = 0.0;
        foreach (Reach q in block.Reaches) widest = Math.Max(widest, q.HwMax);
        _widest[key] = widest;
        return block;
    }

    private static double Sq(double x, double y, double z) => x * x + y * y + z * z;

    private static void FromFace(int f, double u, double v, out double x, out double y, out double z)
    {
        double a = u * 2.0 - 1.0, b = v * 2.0 - 1.0, s = (f & 1) == 0 ? 1.0 : -1.0, l = Math.Sqrt(1.0 + a * a + b * b);
        if (f < 2) { x = s; y = a; z = b; } else if (f < 4) { x = a; y = s; z = b; } else { x = a; y = b; z = s; }
        x /= l; y /= l; z /= l;
    }

    private static double ChordDistance(Reach q, double x, double y, double z)
        => Math.Sqrt(SegmentSq(x, y, z, q.X[0], q.Y[0], q.Z[0], q.X[q.N], q.Y[q.N], q.Z[q.N], out _));

    private static double SegmentSq(double px, double py, double pz, double ax, double ay, double az, double bx, double by, double bz, out double t)
    {
        double dx = bx - ax, dy = by - ay, dz = bz - az, l = dx * dx + dy * dy + dz * dz;
        double ex = px - ax, ey = py - ay, ez = pz - az;
        t = l > 0.0 ? (ex * dx + ey * dy + ez * dz) / l : 0.0;
        t = t < 0.0 ? 0.0 : (t > 1.0 ? 1.0 : t);
        ex -= dx * t; ey -= dy * t; ez -= dz * t;
        return ex * ex + ey * ey + ez * ez;
    }

    // ------------------------------------------------------------------ the axis

    /// <summary>A smooth random line, 0..1, one value every unit of [param p].</summary>
    private static double Line(double p, int seed)
    {
        double i = Math.Floor(p), f = p - i, s = f * f * (3.0 - 2.0 * f);
        double a = MountainNoiseCore.Cell((long)i, 1, 0, seed), b = MountainNoiseCore.Cell((long)i + 1, 1, 0, seed);
        return a + (b - a) * s;
    }

    /// <summary>-1..1, on the other side at every half wave, each its own size.</summary>
    private static double Swing(double p, int seed)
    {
        double i = Math.Floor(p), f = p - i, s = f * f * (3.0 - 2.0 * f);
        long k = (long)i;
        double a = ((k & 1) == 0 ? 1.0 : -1.0) * (0.45 + 0.55 * MountainNoiseCore.Cell(k, 0, 0, seed));
        double b = ((k & 1) == 0 ? -1.0 : 1.0) * (0.45 + 0.55 * MountainNoiseCore.Cell(k + 1, 0, 0, seed));
        return a + (b - a) * s;
    }

    /// <summary>The meanders at phase [param p], in shares of their amplitude: sideways (-1..1) and along the river, which leans the
    /// loops over. Their length and their size change along the river, over a slower sway of the whole bed.</summary>
    private static void Meander(double p, int seed, out double side, out double along)
    {
        double q = p + 1.7 * Line(p / 2.7, seed + 11), e = Line(p / 4.3, seed + 23);
        e = 0.12 + 0.88 * e * e * (3.0 - 2.0 * e);
        double m = Swing(q, seed);
        side = 0.66 * e * m + 0.34 * Swing(p / 3.9, seed + 37);
        along = -0.62 * e * m * Swing(q + 0.5, seed);
    }

    /// <summary>Depth of the bed's middle (m) for a half width: 0.34 Q^0.38 with a width of 4.8 Q^0.5.</summary>
    public static double DepthOf(double hw)
    {
        double w = hw * 2.0 / 4.8;
        return 0.34 * Math.Sqrt(w) * Math.Sqrt(Math.Sqrt(w));
    }

    /// <summary>From the water to the top of the bank (m).</summary>
    public static double Bank(double depth) => Math.Clamp(0.5 + 0.30 * depth, 0.8, 3.2);

    /// <summary>Where the river heads at node [param i], from the nodes on either side: what both its stretches square their ends to.</summary>
    private static double[] Joint(int i, double phase, int seed, double[] nx, double[] ny, double[] nz, double[] hw, double[] amp)
    {
        double x = nx[i], y = ny[i], z = nz[i], tx = 0.5 * (nx[i + 1] - nx[i - 1]), ty = 0.5 * (ny[i + 1] - ny[i - 1]), tz = 0.5 * (nz[i + 1] - nz[i - 1]);
        double tl = Math.Sqrt(tx * tx + ty * ty + tz * tz), run = 0.0;
        for (int k = i - 1; k <= i; k++)
            run += 0.5 * Math.Sqrt(Sq(nx[k + 1] - nx[k], ny[k + 1] - ny[k], nz[k + 1] - nz[k])) / (HalfWave * 0.5 * (hw[k] + hw[k + 1]));
        double sx = ty * z - tz * y, sy = tz * x - tx * z, sz = tx * y - ty * x, sl = Math.Sqrt(sx * sx + sy * sy + sz * sz);
        const double E = 0.01;
        Meander(phase - E, seed, out double s0, out double l0); Meander(phase + E, seed, out double s1, out double l1);
        double side = (s1 - s0) / (2.0 * E) * run * amp[i] / Math.Max(sl, 1e-9), lean = 1.0 + (l1 - l0) / (2.0 * E) * run * amp[i] / Math.Max(tl, 1e-9);
        double dx = tx * lean + sx * side, dy = ty * lean + sy * side, dz = tz * lean + sz * side, l = Math.Sqrt(dx * dx + dy * dy + dz * dz);
        return l > 1e-6 * tl && l > 0.0 ? new[] { dx / l, dy / l, dz / l } : new[] { tx / tl, ty / tl, tz / tl };
    }

    private Reach Cut(int id, int seed, double len, double ph0, double ph1, double[] nx, double[] ny, double[] nz, int a, int i, int b,
        double[] level, double[] hw, double[] amp, double[] pres, double[] floor, double[] slope, bool mouth, double[][] falls)
    {
        int j = i + 1, n = Math.Clamp((int)Math.Ceiling(len / Math.Max(0.45 * (hw[i] + hw[j]), 7.0)), 4, MaxSteps);
        double[] at = falls[i] == null ? null : Places(n, falls[i], len, 0.5 * (hw[i] + hw[j]));
        if (at != null) n = at.Length - 1;
        var r = new Reach { Id = id, Seed = seed, N = n, Phase0 = ph0, Phase1 = ph1, X = new double[n + 1], Y = new double[n + 1], Z = new double[n + 1], Hw = new double[n + 1],
            Level = new double[n + 1], Depth = new double[n + 1], Pres = new double[n + 1], Floor = new double[n + 1], Along = new double[n + 1], Slope = new double[n + 1] };
        for (int k = 0; k <= n; k++)
        {
            double t = at != null ? at[k] : (double)k / n, t2 = t * t, t3 = t2 * t;
            double wa = -0.5 * t3 + t2 - 0.5 * t, wi = 1.5 * t3 - 2.5 * t2 + 1.0, wj = -1.5 * t3 + 2.0 * t2 + 0.5 * t, wb = 0.5 * t3 - 0.5 * t2;
            double da = -1.5 * t2 + 2.0 * t - 0.5, di = 4.5 * t2 - 5.0 * t, dj = -4.5 * t2 + 4.0 * t + 0.5, db = 1.5 * t2 - t;
            double x = wa * nx[a] + wi * nx[i] + wj * nx[j] + wb * nx[b], y = wa * ny[a] + wi * ny[i] + wj * ny[j] + wb * ny[b], z = wa * nz[a] + wi * nz[i] + wj * nz[j] + wb * nz[b];
            double tx = da * nx[a] + di * nx[i] + dj * nx[j] + db * nx[b], ty = da * ny[a] + di * ny[i] + dj * ny[j] + db * ny[b], tz = da * nz[a] + di * nz[i] + dj * nz[j] + db * nz[b];
            // Sideways: tangent x up.
            double sx = ty * z - tz * y, sy = tz * x - tx * z, sz = tx * y - ty * x, sl = Math.Sqrt(sx * sx + sy * sy + sz * sz);
            double size = amp[i] + (amp[j] - amp[i]) * t, fade = 12.0 * (hw[i] + hw[j]) * 0.5 + 40.0;
            if (amp[i] == 0.0 && amp[j] > 0.0) size = amp[j] * MountainNoiseCore.Smoothstep(0.0, fade, t * len);
            else if (amp[j] == 0.0 && amp[i] > 0.0) size = amp[i] * MountainNoiseCore.Smoothstep(0.0, fade, (1.0 - t) * len);
            double tl = Math.Sqrt(tx * tx + ty * ty + tz * tz);
            Meander(ph0 + (ph1 - ph0) * t, seed, out double side, out double lean);
            if (sl > 0.0 && tl > 0.0)
            {
                side *= size / sl; lean *= size / tl;
                x += sx * side + tx * lean; y += sy * side + ty * lean; z += sz * side + tz * lean;
            }
            double l = Radius / Math.Sqrt(x * x + y * y + z * z);
            r.X[k] = x * l; r.Y[k] = y * l; r.Z[k] = z * l;
            r.Hw[k] = hw[i] + (hw[j] - hw[i]) * t; r.Level[k] = level[i] + (level[j] - level[i]) * t; r.Slope[k] = slope[i] + (slope[j] - slope[i]) * t;
            if (mouth)
            {
                // It comes down to the river it joins as its bed is worn: steeper above, level with it where they meet.
                r.Level[k] = level[j] + (level[i] - level[j]) * (1.0 - t) * (1.0 - t);
                r.Slope[k] = slope[i] * (1.0 - t) * (1.0 - t) + 2.0 * (level[i] - level[j]) / Math.Max(len, 1.0) * t * (1.0 - t);
            }
            r.Depth[k] = DepthOf(r.Hw[k]);
            r.Pres[k] = pres[i] + (pres[j] - pres[i]) * t; r.Floor[k] = floor[i] + (floor[j] - floor[i]) * t;
            if (k > 0) r.Along[k] = r.Along[k - 1] + Math.Sqrt(Sq(r.X[k] - r.X[k - 1], r.Y[k] - r.Y[k - 1], r.Z[k] - r.Z[k - 1]));
        }
        if (at != null) Fall(r, falls[i], at, level[i], level[j]);
        if (falls[i] != null || a < i && falls[a] != null || falls[j] != null)
        {
            // The gorge opens where the falls end.
            double g0 = falls[i] != null && a < i && falls[a] != null ? Gorge : 1.0, g1 = falls[i] != null && falls[j] != null ? Gorge : 1.0;
            r.Steep = new double[n + 1];
            for (int k = 0; k <= n; k++)
            {
                double t = r.Along[k] / r.Along[n], mid = falls[i] != null ? Gorge : 1.0;
                r.Steep[k] = t < 0.5 ? g0 + (mid - g0) * MountainNoiseCore.Smoothstep(0.0, 0.3, t) : mid + (g1 - mid) * MountainNoiseCore.Smoothstep(0.7, 1.0, t);
            }
        }
        int h = n / 2;
        r.Cx = r.X[h]; r.Cy = r.Y[h]; r.Cz = r.Z[h];
        for (int k = 0; k <= n; k++)
        {
            r.Cr = Math.Max(r.Cr, Math.Sqrt(Sq(r.X[k] - r.Cx, r.Y[k] - r.Cy, r.Z[k] - r.Cz)));
            r.Stray = Math.Max(r.Stray, ChordDistance(r, r.X[k], r.Y[k], r.Z[k]));
        }
        r.HwMax = Math.Max(hw[i], hw[j]); if (at != null) foreach (double w in r.Hw) r.HwMax = Math.Max(r.HwMax, w);
        r.FloorMax = Math.Max(floor[i], floor[j]);
        r.LevelMin = Math.Min(level[i], level[j]); r.LevelMax = Math.Max(level[i], level[j]);
        return r;
    }

    /// <summary>Does stretch [param r] go out to sea from its first point ([param back]: come from the sea to its last)?</summary>
    public static bool ToSea(Reach r, bool back)
    {
        double shore = back ? r.Pres[r.N] : r.Pres[0], off = back ? r.Pres[0] : r.Pres[r.N];
        return shore > 0.99 && off < 0.01 && r.LevelMax < 1.0;
    }

    // ------------------------------------------------------------------ the falls

    /// <summary>Over how many metres along the river a fall of [param h] metres comes down: its cliff leans back a little.</summary>
    public static double Face(double h) => 2.5 + 0.15 * h;

    /// <summary>Where a stretch that falls is cut (0..1 of its length): its [param n] even steps, and closer ones round each fall.</summary>
    private static double[] Places(int n, double[] falls, double len, double hw)
    {
        var l = new List<double>();
        for (int k = 0; k <= n; k++) l.Add((double)k / n);
        for (int f = 0; f < falls.Length; f += 2)
        {
            double t = falls[f], face = Face(falls[f + 1]);
            foreach (double m in new[] { -2.0 * hw, -1.1 * hw, -0.4 * hw, 0.0, 0.5 * face, face, face + 0.3 * hw, face + 0.8 * hw, face + 1.4 * hw, face + 2.2 * hw })
                if (t + m / len > 0.0 && t + m / len < 1.0) l.Add(t + m / len);
        }
        l.Sort();
        var o = new List<double> { 0.0 };
        foreach (double t in l) if ((t - o[^1]) * len > 0.8 && (1.0 - t) * len > 0.8) o.Add(t);
        o.Add(1.0);
        return o.ToArray();
    }

    /// <summary>Gives stretch [param r] its falls: [param falls] (where, 0..1; how high, m), the places [param at] it was cut at, its
    /// level at both ends. A river draws in as it comes to a lip and digs a pool, wider and deeper than its bed, under it.</summary>
    private static void Fall(Reach r, double[] falls, double[] at, double top, double foot)
    {
        int n = r.N, m = falls.Length / 2;
        r.FallAt = new double[m]; r.FallM = new double[m];
        double rest = top - foot;
        for (int f = 0; f < m; f++)
        {
            int k = Array.BinarySearch(at, falls[2 * f]); k = Math.Clamp(k < 0 ? ~k : k, 1, n);
            r.FallAt[f] = r.Along[k - 1] + (r.Along[k] - r.Along[k - 1]) * (falls[2 * f] - at[k - 1]) / (at[k] - at[k - 1]);
            r.FallM[f] = falls[2 * f + 1]; rest -= r.FallM[f];
        }
        r.Run = rest / r.Along[n];
        for (int k = 0; k <= n; k++)
        {
            double s = r.Along[k], hw = r.Hw[k], pool = 0.0, lip = 0.0;
            for (int f = 0; f < m; f++)
            {
                double face = Face(r.FallM[f]), x = s - r.FallAt[f] - face, next = f + 1 < m ? r.FallAt[f + 1] - r.FallAt[f] - face : r.Along[n] - r.FallAt[f] - face;
                double size = Math.Min(1.0, r.FallM[f] / 22.0), long_ = Math.Min(hw * (1.0 + 0.012 * r.FallM[f]), 0.4 * next);
                pool = Math.Max(pool, size * MountainNoiseCore.Smoothstep(-face, 0.3 * hw, x) * (1.0 - MountainNoiseCore.Smoothstep(long_, 2.3 * long_, x)));
                lip = Math.Max(lip, size * MountainNoiseCore.Smoothstep(-Math.Min(2.4 * hw, f == 0 ? r.FallAt[0] : double.PositiveInfinity), -0.3 * Math.Min(hw, r.FallAt[f]), s - r.FallAt[f]) * (1.0 - MountainNoiseCore.Smoothstep(0.0, face, s - r.FallAt[f])));
            }
            r.Level[k] = Stage(r, s, s, top); r.Slope[k] = r.Run;
            r.Hw[k] = hw * (1.0 + 0.55 * pool) * (1.0 - 0.22 * lip);
            r.Depth[k] *= (1.0 + 1.8 * pool) * (1.0 - 0.35 * lip);
        }
        r.Top = top;
    }

    /// <summary>The water's level [param along] metres down a stretch that falls; [param lip] the same for its falls (Lip).</summary>
    private static double Stage(Reach r, double along, double lip, double top)
    {
        double l = top - r.Run * along;
        for (int f = 0; f < r.FallAt.Length; f++)
        {
            double x = lip - r.FallAt[f];
            if (x <= 0.0) break;
            l -= r.FallM[f] * Math.Min(x / Face(r.FallM[f]), 1.0);
        }
        return l;
    }

    public static double Stage(Reach r, double along, double lip) => Stage(r, along, lip, r.Top);

    /// <summary>
    /// How far down the stretch a place counts for its falls, when the nearest point of the axis is [param along] metres down it and
    /// [param d] away: the edge of a fall is no ruler's line. It is notched, drawn back upstream in the middle, where the most water wears it,
    /// and its cliff swings downstream in the valley's sides.
    /// </summary>
    public double Lip(Reach r, double along, double d, double hw, double px, double py, double pz)
    {
        double e = Math.Max(d - hw, 0.0), q = Math.Min(d / hw, 1.0), far = double.PositiveInfinity;
        foreach (double f in r.FallAt) far = Math.Min(far, Math.Abs(along - f));
        if (far > 80.0 + hw + 0.4 * e) return along;
        double n = Math.Min(0.16 * hw, 4.0) * MountainNoiseCore.Snoise(px / 27.0, py / 27.0, pz / 27.0, 9121) + 0.5 * MountainNoiseCore.Snoise(px / 7.0, py / 7.0, pz / 7.0, 9122);
        return along + 0.30 * hw * (1.0 - q * q) - 0.35 * e + n;
    }

    // ------------------------------------------------------------------ the ground

    /// <summary>How high the valley's side stands over the top of the bank, [param x] metres away from it: steeper and steeper far up, so that
    /// a gorge a kilometre deep closes on its own slope before the river's reach ends (FadeM), not on a wall there.</summary>
    private static double Side(double x, double hw)
    {
        if (x <= 0.0) return 0.0;
        double q = x / FadeM;
        return SideSlope * x * x / (x + FlatW * hw + FlatM) * (1.0 + 1.5 * q * q * q);
    }

    /// <summary>How far land raised to the water's level has come down, [param x] metres past the flat it makes: a long gentle slope, no dyke.</summary>
    private static double Fall(double x) => x <= 0.0 ? 0.0 : x * x / (x + 60.0) * (0.045 + x * 0.0006);

    /// <summary>
    /// The ground (m) at unit direction (x, y, z) where the relief without rivers gives [param h], on a grid of [param spacing] metres
    /// (0 = every detail): cut down to the valley's sides, raised to the banks where it lies lower than the water, and the bed itself.
    /// </summary>
    public double Ground(double x, double y, double z, double h, double spacing)
    {
        if (spacing > CoarseM) return h;
        Reach[] near = Near(x, y, z);
        if (near.Length == 0) return h;
        double px = x * Radius, py = y * Radius, pz = z * Radius;
        // Most ground already lies between its valley's sides: nothing to do.
        double nearest = double.PositiveInfinity; bool touched = false;
        foreach (Reach r in near)
        {
            double chord = ChordDistance(r, px, py, pz), far = chord - r.Stray - r.HwMax;
            if (far > ReachM) continue;
            nearest = Math.Min(nearest, chord + r.Stray);
            if (touched) continue;
            if (far > 0.0 && far > r.HwMax * 0.6 + 12.0)
            {
                double s0 = Side(0.94 * far, r.HwMax), low0 = Fall(0.94 * (far - r.FloorMax));
                if (h < r.LevelMin + 0.8 + 0.4 * s0 - 1.5 - Math.Min(RimM, 0.5 * s0) && h > r.LevelMax + 3.2 - low0) continue;
            }
            touched = true;
        }
        if (!touched) return h;
        // Close to the water, the nearest bank decides. Farther up the valley's sides, the river as it is seen from there: means over
        // its steps, each weighing 1 / distance^12, so the inside of a bend, a rapid or a mouth leaves no crease across the slope.
        double upN = double.PositiveInfinity, loN = double.NegativeInfinity, bed = double.PositiveInfinity, wob = 0.0, edgeMin = double.PositiveInfinity, fallen = double.PositiveInfinity;
        Span<double> sum = stackalloc double[MaxCourses * Means], close = stackalloc double[MaxCourses]; Span<int> who = stackalloc int[MaxCourses]; sum.Clear(); close.Fill(double.PositiveInfinity); int courses = 0; bool wobbled = false;
        // A river that falls: its nearest place alone decides close to the water. Its lower water, a few steps farther, would dig back under the lip.
        Span<int> steps = stackalloc int[MaxCourses], at = stackalloc int[MaxCourses]; Span<double> part1 = stackalloc double[MaxCourses], hold = stackalloc double[MaxCourses]; steps.Fill(-1); at.Fill(-1); hold.Fill(double.NegativeInfinity);
        // A river much farther than the nearest one no longer counts: it has faded out (Weight) by the time it is left out here.
        double within = Math.Min(2.5 * nearest + 60.0, ReachM + 400.0);
        for (int i0 = 0; i0 < near.Length; i0++)
        {
            Reach r = near[i0];
            if (ChordDistance(r, px, py, pz) - r.Stray - r.HwMax > within) continue;
            int c0 = 0;
            while (c0 < courses && who[c0] != r.Seed) c0++;
            if (c0 == courses) { if (courses == MaxCourses) c0--; else who[courses++] = r.Seed; }
            Span<double> m = sum.Slice(c0 * Means, Means);
            bool falls = Falls(near, r.Seed);
            if (falls)
            {
                Means7(r, px, py, pz, m);
                Nearest(r, px, py, pz, out int k0, out double t0, out double d0);
                if (d0 < close[c0]) { close[c0] = d0; at[c0] = i0; steps[c0] = k0; part1[c0] = t0; }
                continue;
            }
            for (int k = 0; k < r.N; k++)
            {
                double d2 = SegmentSq(px, py, pz, r.X[k], r.Y[k], r.Z[k], r.X[k + 1], r.Y[k + 1], r.Z[k + 1], out double t);
                double hw = r.Hw[k] + (r.Hw[k + 1] - r.Hw[k]) * t, level = r.Level[k] + (r.Level[k + 1] - r.Level[k]) * t, dep = r.Depth[k] + (r.Depth[k + 1] - r.Depth[k]) * t;
                double pres = r.Pres[k] + (r.Pres[k + 1] - r.Pres[k]) * t, fl = r.Floor[k] + (r.Floor[k + 1] - r.Floor[k]) * t, top = level + Bank(dep);
                double c = 1.0e4 / Math.Max(d2, 1.0), c3 = c * c * c, w = c3 * c3 * (r.Along[k + 1] - r.Along[k]);
                m[0] += w; m[1] += w * d2; m[2] += w * hw; m[3] += w * top; m[4] += w * fl; m[5] += w * pres; m[6] += w;
                double e = Math.Sqrt(d2) - hw;
                close[c0] = Math.Min(close[c0], e);
                double near2 = hw * 3.0 + 60.0;                            // where the nearest bank still counts
                if (d2 >= near2 * near2) continue;
                double loose = (1.0 - pres) * 60.0, part = Weight(e, within);
                edgeMin = Math.Min(edgeMin, e);
                upN = Math.Min(upN, Cut(h, top + Side(e, hw) + loose, part));
                loN = Math.Max(loN, Fill(h, top - Fall(e - fl) - loose, part));
                double run = Math.Min(2.0 + 0.10 * hw, 14.0);              // the bank's own width
                if (e < run * 2.0)
                {
                    if (!wobbled) { wob = Wobble(px, py, pz); wobbled = true; }
                    double edge = e + wob * Math.Min(0.12 * hw, 5.0);
                    bed = Math.Min(bed, BedAt(edge, hw, run, level, dep * pres, top + (1.0 - pres) * 60.0));
                }
            }
        }
        if (courses == 0) return h;
        for (int c0 = 0; c0 < courses; c0++)
        {
            if (at[c0] < 0) continue;
            Reach r = near[at[c0]]; int k = steps[c0]; double t = part1[c0];
            double M(double[] v) => v[k] + (v[k + 1] - v[k]) * t;
            double hw = M(r.Hw), e = close[c0] - hw;
            close[c0] = e;
            if (e >= FallsFarM) continue;
            fallen = Math.Min(fallen, e);
            double dep = M(r.Depth), pres = M(r.Pres), fl = M(r.Floor), along = M(r.Along), steepS = r.Steep == null ? 1.0 : M(r.Steep);
            double level = r.FallAt == null ? M(r.Level) : Stage(r, along, Lip(r, along, e + hw, hw, px, py, pz)), top = level + Bank(dep);
            double loose = (1.0 - pres) * 60.0, part = Weight(e, within);
            edgeMin = Math.Min(edgeMin, e);
            upN = Math.Min(upN, Cut(h, top + Side(e, hw) * steepS + loose, part));
            loN = Math.Max(loN, Fill(h, top - Fall(e - fl) - loose, part));
            double run = Math.Min(2.0 + 0.10 * hw, 14.0);
            double edge = e < run * 2.0 ? e + Wobble(px, py, pz) * Math.Min(0.12 * hw, 5.0) : e;
            if (e < run * 2.0) bed = Math.Min(bed, BedAt(edge, hw, run, level, dep * pres, top + (1.0 - pres) * 60.0));
            hold[c0] = (edge < run ? BedAt(edge, hw, run, level, dep * pres, top) : top - SpurSlope * (edge - run)) - loose;
        }
        double up = double.PositiveInfinity, lo = double.NegativeInfinity, soft = 0.0, steep = 1.0, gully = 0.0, grain = 0.0, riseUp = 0.0; bool roughed = false;
        for (int c0 = 0; c0 < courses; c0++)
        {
            Span<double> m = sum.Slice(c0 * Means, Means);
            if (!(m[0] > 0.0)) continue;
            double hwS = m[2] / m[0], eS = Math.Sqrt(0.9 * m[1] / m[0]) - hwS, topS = m[3] / m[0], open = (1.0 - m[5] / m[0]) * 60.0, round = 0.0, part = Weight(close[c0], within);
            if (eS > FadeM) open += (eS - FadeM) / (ReachM - FadeM) * 4000.0;
            double rise = Side(eS, hwS) * (m[6] / m[0]);
            // Its spurs and gullies, only where the side may be cut at all (they leave it 0.4 of itself, less 1.5 m, at least).
            if (rise > 0.0 && h > topS + 0.4 * rise - 1.5 - Math.Min(RimM, 0.5 * rise))
            {
                if (!roughed) { Rough(px, py, pz, out steep, out gully, out grain); roughed = true; }
                rise = rise * steep + gully * Math.Min(0.2 * rise, 7.0) + grain * Math.Min(0.1 * rise, 1.2);
                round = Math.Min(RimM, 0.35 * rise) * part;
            }
            double u = Cut(h, topS + rise + open, part);
            // Two valleys meet on a worn spur, not on a blade.
            double k = SpurM, gapU = Math.Abs(up - u);
            double worn = gapU < k ? (k - gapU) * (k - gapU) / (4.0 * k) * Math.Min(1.0, Math.Min(rise, riseUp) / 20.0) : 0.0;
            if (u < up) { soft = round; riseUp = rise; up = u; }
            up -= worn;
            lo = Math.Max(lo, Fill(h, topS - Fall(eS - m[4] / m[0]) - open, part));
        }
        // The ground by a lip holds its water, and the cliff beside it stands, farther than an ordinary bank.
        double far1 = edgeMin == double.PositiveInfinity ? 1.0 : fallen <= edgeMin ? MountainNoiseCore.Smoothstep(FallsNearM, FallsFarM, edgeMin) : MountainNoiseCore.Smoothstep(0.0, 60.0, edgeMin);
        if (far1 < 1.0) { up = upN + (up - upN) * far1; lo = loN + (lo - loN) * far1; }
        if (h < lo) h = lo;
        // The land bends over the valley's rim instead of breaking.
        double gap = Math.Abs(up - h);
        if (h > up) h = up;
        if (gap < soft) { double t = (soft - gap) / soft; h -= 0.25 * soft * t * t; }
        if (bed < h)
        {
            // The bed fades out of a grid too coarse to hold it.
            double w = spacing <= 0.0 ? 1.0 : 1.0 - MountainNoiseCore.Smoothstep(0.5, 1.1, spacing / (2.0 * WidthAt(near, px, py, pz)));
            h += (bed - h) * w;
        }
        // Where another river's valley, far lower, comes right up to the falls, a spur of rock still bears the water down to that river's edge.
        for (int c0 = 0; c0 < courses; c0++)
        {
            if (!(hold[c0] > h)) continue;
            double free = double.PositiveInfinity;
            for (int c1 = 0; c1 < courses; c1++) if (c1 != c0) free = Math.Min(free, close[c1]);
            h += (hold[c0] - h) * MountainNoiseCore.Smoothstep(0.0, 4.0, free);
        }
        return h;
    }

    /// <summary>The place of stretch [param r]'s axis nearest to a point: step [param k], share [param t] of it, [param d] metres away.</summary>
    private static void Nearest(Reach r, double px, double py, double pz, out int k, out double t, out double d)
    {
        double best = double.PositiveInfinity; k = 0; t = 0.0;
        for (int i = 0; i < r.N; i++)
        {
            double d2 = SegmentSq(px, py, pz, r.X[i], r.Y[i], r.Z[i], r.X[i + 1], r.Y[i + 1], r.Z[i + 1], out double q);
            if (d2 < best) { best = d2; k = i; t = q; }
        }
        d = Math.Sqrt(best);
    }

    /// <summary>Adds stretch [param r] to a river's means over its steps (Ground), each step by Simpson's rule: the steps of a river that falls
    /// are not all as long, their ends would show across the slopes.</summary>
    private static void Means7(Reach r, double px, double py, double pz, Span<double> m)
    {
        double last = 0.0;
        for (int k = 0; k <= 2 * r.N; k++)
        {
            int a = k >> 1, b = a + (k & 1);
            double x = 0.5 * (r.X[a] + r.X[b]) - px, y = 0.5 * (r.Y[a] + r.Y[b]) - py, z = 0.5 * (r.Z[a] + r.Z[b]) - pz, d2 = x * x + y * y + z * z;
            double c = 1.0e4 / Math.Max(d2, 1.0), c3 = c * c * c, next = b > a ? r.Along[b] - r.Along[a] : a < r.N ? r.Along[a + 1] - r.Along[a] : 0.0;
            double w = c3 * c3 * (b > a ? 4.0 * next : last + next) / 6.0;
            if (b == a) last = next;
            double hw = 0.5 * (r.Hw[a] + r.Hw[b]), dep = 0.5 * (r.Depth[a] + r.Depth[b]);
            m[0] += w; m[1] += w * d2; m[2] += w * hw; m[3] += w * (0.5 * (r.Level[a] + r.Level[b]) + Bank(dep)); m[4] += w * 0.5 * (r.Floor[a] + r.Floor[b]); m[5] += w * 0.5 * (r.Pres[a] + r.Pres[b]);
            m[6] += w * (r.Steep == null ? 1.0 : 0.5 * (r.Steep[a] + r.Steep[b]));
        }
    }

    /// <summary>Does river [param seed] fall somewhere here?</summary>
    private static bool Falls(Reach[] near, int seed)
    {
        foreach (Reach r in near) if (r.FallAt != null && r.Seed == seed) return true;
        return false;
    }

    /// <summary>What a river whose edge is [param e] metres away still counts for, those beyond [param within] being left out.</summary>
    private static double Weight(double e, double within) => e <= 0.5 * within ? 1.0 : 1.0 - MountainNoiseCore.Smoothstep(0.5 * within, within, e);

    /// <summary>The highest ground a river leaves to [param h], when it only counts for [param part].</summary>
    private static double Cut(double h, double up, double part) => up < h ? h + (up - h) * part : up;

    /// <summary>The lowest ground a river leaves to [param h], when it only counts for [param part].</summary>
    private static double Fill(double h, double lo, double part) => lo > h ? h + (lo - h) * part : lo;

    /// <summary>The bed and its bank's face at [param e] metres from the water's edge (negative: in the river).</summary>
    private static double BedAt(double e, double hw, double run, double level, double depth, double top)
    {
        if (e >= run) return top + (e - run) * 1.5;
        if (e >= 0.0)
        {
            double s = e / run;
            return level + (top - level) * s * s * (3.0 - 2.0 * s);
        }
        double q = 1.0 + e / hw;                                          // 1 at the edge, 0 on the axis
        if (q < 0.0) q = 0.0;
        double q2 = q * q;
        return level - depth * (1.0 - q2 * q2 * 0.6 - q2 * 0.4);
    }

    /// <summary>The water's edge is not a ruler's line: -1..1 over some 30 and 9 m.</summary>
    private static double Wobble(double x, double y, double z)
        => 0.65 * MountainNoiseCore.Snoise(x / 31.0, y / 31.0, z / 31.0, 9101) + 0.35 * MountainNoiseCore.Snoise(x / 9.0, y / 9.0, z / 9.0, 9102);

    /// <summary>The valley's side here: how steep (0.65..1.45 of SideSlope, over some 500 m), its gullies (-1..1, 150 m), its grain
    /// (-1..1, 38 m).</summary>
    private static void Rough(double x, double y, double z, out double steep, out double gully, out double grain)
    {
        steep = 1.05 + 0.40 * MountainNoiseCore.Snoise(x / 520.0, y / 520.0, z / 520.0, 9111);
        double b = MountainNoiseCore.Snoise(x / 150.0, y / 150.0, z / 150.0, 9112);
        gully = 1.0 - 2.6 * Math.Sqrt(b * b + 0.0064);
        grain = MountainNoiseCore.Snoise(x / 38.0, y / 38.0, z / 38.0, 9113);
    }

    private double WidthAt(Reach[] near, double px, double py, double pz)
    {
        double best = double.PositiveInfinity, w = 1.0;
        foreach (Reach r in near)
            for (int k = 0; k < r.N; k++)
            {
                double d = Math.Sqrt(SegmentSq(px, py, pz, r.X[k], r.Y[k], r.Z[k], r.X[k + 1], r.Y[k + 1], r.Z[k + 1], out _)) / r.Hw[k];
                if (d < best) { best = d; w = r.Hw[k]; }
            }
        return w;
    }

    // ------------------------------------------------------------------ questions

    /// <summary>The river nearest to a direction, by its distance to the water's edge.</summary>
    public struct Spot
    {
        public bool Found;
        /// <summary>Metres from the water's edge (negative in the river), signed metres from the axis (left of the current positive).</summary>
        public double Edge, Side;
        public double HalfWidth, Level, Depth, Presence, Slope, Along;
        /// <summary>Unit direction of the current, the planet's frame.</summary>
        public double Fx, Fy, Fz;
        public int Id;
    }

    public Spot At(double x, double y, double z)
    {
        var s = new Spot { Edge = double.PositiveInfinity }; Reach falls = null;
        double px = x * Radius, py = y * Radius, pz = z * Radius;
        foreach (Reach r in Near(x, y, z))
        {
            if (ChordDistance(r, px, py, pz) - r.Stray - r.HwMax > s.Edge) continue;
            int only = -1;
            if (r.FallAt != null) Nearest(r, px, py, pz, out only, out _, out _);
            for (int k = Math.Max(only, 0); k < (only >= 0 ? only + 1 : r.N); k++)
            {
                double d = Math.Sqrt(SegmentSq(px, py, pz, r.X[k], r.Y[k], r.Z[k], r.X[k + 1], r.Y[k + 1], r.Z[k + 1], out double t));
                double hw = r.Hw[k] + (r.Hw[k + 1] - r.Hw[k]) * t;
                if (d - hw >= s.Edge) continue;
                double tx = r.X[k + 1] - r.X[k], ty = r.Y[k + 1] - r.Y[k], tz = r.Z[k + 1] - r.Z[k], tl = Math.Sqrt(Sq(tx, ty, tz));
                double qx = r.X[k] + tx * t, qy = r.Y[k] + ty * t, qz = r.Z[k] + tz * t;
                // Left of the current: up x tangent.
                double lx = y * tz - z * ty, ly = z * tx - x * tz, lz = x * ty - y * tx;
                s = new Spot { Found = true, Edge = d - hw, Side = (px - qx) * lx + (py - qy) * ly + (pz - qz) * lz >= 0.0 ? d : -d, HalfWidth = hw, Level = r.Level[k] + (r.Level[k + 1] - r.Level[k]) * t,
                    Depth = r.Depth[k] + (r.Depth[k + 1] - r.Depth[k]) * t, Presence = r.Pres[k] + (r.Pres[k + 1] - r.Pres[k]) * t, Slope = r.Slope[k] + (r.Slope[k + 1] - r.Slope[k]) * t, Along = r.Along[k] + (r.Along[k + 1] - r.Along[k]) * t,
                    Fx = tx / tl, Fy = ty / tl, Fz = tz / tl, Id = r.Id };
                falls = r.FallAt == null ? null : r;
            }
        }
        if (falls != null) s.Level = Stage(falls, s.Along, Lip(falls, s.Along, s.Edge + s.HalfWidth, s.HalfWidth, px, py, pz));
        return s;
    }

    /// <summary>Metres to the true water's edge from a place found by At: its bank's own wobble with it.</summary>
    public double Shore(double x, double y, double z, in Spot s)
        => s.Edge > 60.0 || s.Edge < -60.0 ? s.Edge : s.Edge + Wobble(x * Radius, y * Radius, z * Radius) * Math.Min(0.12 * s.HalfWidth, 5.0);

    /// <summary>
    /// 0 from the water to [param nearM] metres from its edge, 1 beyond [param farM] (at most ReachM) and wherever there is no river: what
    /// hills and swells of the relief are multiplied by, so that a river does not cut its valley through them. [param level] the
    /// water's level there (m), NaN without a river.
    /// </summary>
    public double Calm(double x, double y, double z, double nearM, double farM, out double level)
    {
        level = double.NaN;
        if (Near(x, y, z).Length == 0) return 1.0;
        Spot s = At(x, y, z);
        if (!s.Found || s.Edge >= farM) return 1.0;
        level = s.Level;
        return 1.0 - s.Presence * (1.0 - MountainNoiseCore.Smoothstep(nearM, farM, s.Edge));
    }

    /// <summary>The reaches within [param metres] of a direction (each once) at least [param minHalfWidth] wide each side, for the water
    /// drawn round the eye.</summary>
    public List<Reach> Within(double x, double y, double z, double metres, double minHalfWidth = 0.0)
    {
        var seen = new HashSet<int>(); var got = new List<Reach>();
        double px = x * Radius, py = y * Radius, pz = z * Radius;
        int f = Face(x, y, z, out double u, out double v);
        double m = metres / Radius * 1.6 * 0.5 * (1.0 + 3.0 * ((u - 0.5) * (u - 0.5) + (v - 0.5) * (v - 0.5)) * 4.0);
        // Every block a grid of points over the disc falls in.
        int g = Math.Clamp((int)Math.Ceiling(m * _side * 2.0) + 1, 2, 12);
        var keys = new HashSet<int>();
        for (int j = -g; j <= g; j++)
            for (int i = -g; i <= g; i++)
            {
                FromFace(f, u + m * i / g, v + m * j / g, out double qx, out double qy, out double qz);
                int ff = Face(qx, qy, qz, out double uu, out double vv);
                keys.Add((ff * _side + Math.Clamp((int)(vv * _side), 0, _side - 1)) * _side + Math.Clamp((int)(uu * _side), 0, _side - 1));
            }
        foreach (int key in keys)
        {
            if (!_where.ContainsKey(key) || (_widest.TryGetValue(key, out double widest) && widest < minHalfWidth)) continue;
            foreach (Reach r in Get(key).Reaches)
                if (r.HwMax >= minHalfWidth && Math.Sqrt(Sq(r.Cx - px, r.Cy - py, r.Cz - pz)) < metres + r.Cr + r.HwMax && seen.Add(r.Id)) got.Add(r);
        }
        got.Sort((a, b) => a.Id.CompareTo(b.Id));
        return got;
    }

    /// <summary>Does the water's edge (its bank and its wobble) of a river cross the ball of [param radius] metres round a direction?
    /// The ground there wants its finest grid.</summary>
    public bool Banks(double x, double y, double z, double radius)
    {
        double px = x * Radius, py = y * Radius, pz = z * Radius;
        foreach (Reach r in Near(x, y, z))
        {
            if (ChordDistance(r, px, py, pz) - r.Stray - r.HwMax - 34.0 > radius) continue;
            for (int k = 0; k < r.N; k++)
            {
                if (r.Pres[k] + r.Pres[k + 1] < 0.1) continue;
                double d = Math.Sqrt(SegmentSq(px, py, pz, r.X[k], r.Y[k], r.Z[k], r.X[k + 1], r.Y[k + 1], r.Z[k + 1], out double t));
                double hw = r.Hw[k] + (r.Hw[k + 1] - r.Hw[k]) * t;
                if (r.FallAt != null && d < radius + hw + 40.0 && Near(r, r.Along[k], r.Along[k + 1], radius + 0.4 * hw + 30.0)) return true;
                if (Math.Abs(d - hw) < radius + 2.0 * Math.Min(2.0 + 0.10 * hw, 14.0) + Math.Min(0.12 * hw, 5.0)) return true;
            }
        }
        return false;
    }

    /// <summary>Does stretch [param r] fall between [param from] and [param to] metres along, [param m] metres more or less?</summary>
    private static bool Near(Reach r, double from, double to, double m)
    {
        for (int f = 0; f < r.FallAt.Length; f++) if (r.FallAt[f] > from - m && r.FallAt[f] + Face(r.FallM[f]) < to + m) return true;
        return false;
    }

    /// <summary>How far (m) a direction is inside a river wider than [param hw] that is not [param seed]'s: a tributary's water stops
    /// there. Negative outside.</summary>
    public double InsideWider(double x, double y, double z, int seed, double hw)
    {
        double px = x * Radius, py = y * Radius, pz = z * Radius, best = double.NegativeInfinity;
        foreach (Reach r in Near(x, y, z))
        {
            if (r.Seed == seed || r.HwMax < hw) continue;
            if (r.HwMax + r.Stray - ChordDistance(r, px, py, pz) < best) continue;
            for (int k = 0; k < r.N; k++)
            {
                double d = Math.Sqrt(SegmentSq(px, py, pz, r.X[k], r.Y[k], r.Z[k], r.X[k + 1], r.Y[k + 1], r.Z[k + 1], out double t));
                best = Math.Max(best, r.Hw[k] + (r.Hw[k + 1] - r.Hw[k]) * t - d);
            }
        }
        return best;
    }

    /// <summary>How fast the water goes on the axis (m/s): Q over the bed's section, a little more where it falls.</summary>
    public static double Speed(double hw, double depth, double slope)
    {
        double w = 2.0 * hw, q = w / 4.8 * (w / 4.8), v = q / Math.Max(w * depth * 0.78, 0.1);
        double s = Math.Sqrt(Math.Max(slope, 0.0)) * 6.0;
        return Math.Min(v * (0.75 + s), 6.0);
    }
}
