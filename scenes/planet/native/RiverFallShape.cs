using System;
using System.Collections.Generic;

// Pure C# (no Godot type), like RiverCore.

/// <summary>
/// The rock a river falls from. The ground (RiverCore.Ground) cuts a cliff there, but its grid draws it as one bare plane: this is the cliff as it
/// stands before that plane, a ribbon that follows the lip and the valley's sides, q metres along it (0 the middle of the river, over 0 its left)
/// and z metres high (the planet's radius: 0). Its points stand D(q, z) metres out of the plain face:
/// - beds, hard ones that stand out and soft ones worn back, the hardest at the top: that is why the water falls there;
/// - in each bed blocks 3 to 10 m wide, each its own face, cut by open joints, and smaller ones in them;
/// - by the lip, boulders the river could not carry away part its water; along the foot and in the pool, the blocks that came down.
/// The water follows it (RiverNetNative.Falls) and the player meets it where it is drawn. A function of the river's net and of the bare relief alone.
/// </summary>
internal sealed class RiverFallShape
{
    /// <summary>Falls lower than this (m) keep the ground's own cliff.</summary>
    public const double LeastM = 9.0;

    /// <summary>A way in behind the water: its threshold (unit direction), how wide each side and how high (m), its floor (m, first over the sphere, then over
    /// the pool). Found by the shape: where it is along the cliff and how far out of the edge (m), from which side the ledge comes to it (-1, 1).</summary>
    public struct Mouth { public double X, Y, Z, Half, High, Floor, Q, Out; public int Side; }

    /// <summary>A block: its middle (m, the planet's frame), its half sizes, a number of its own, how wet it is.</summary>
    public struct Block { public double X, Y, Z, A, B, C, Wet; public long Id; public bool Pool; }

    private struct Col { public double Px, Py, Pz, Tx, Ty, Tz, Top, Foot, On, S; }

    public readonly double High, Hw, Half, Lip, Pool, Run;
    /// <summary>The river at the lip's middle: its place, its way (T), its left (S).</summary>
    public readonly RiverCore.Across Mid;
    public readonly Mouth? Way;
    public readonly List<Block> Blocks = new();
    private readonly RiverCore _core;
    private readonly RiverCore.Reach _r;
    private readonly Func<double, double, double, double> _bare;
    private readonly long _seed;
    private readonly double _at, _bed;
    private readonly Col[] _cols;
    private readonly (double Q, double W, double H)[] _stones;
    private const double StepM = 1.0;

    /// <summary>Fall [param f] of stretch [param r]; [param bare] the relief without rivers (m) at a unit direction; [param way] a cave's mouth, or null, its floor
    /// given over the sphere (m).</summary>
    public RiverFallShape(RiverCore core, RiverCore.Reach r, int f, Func<double, double, double, double> bare, Mouth? way)
    {
        _core = core; _r = r; _bare = bare; _at = r.FallAt[f]; High = r.FallM[f]; Run = RiverCore.Face(High); _seed = 9200 + 131L * r.Id + f;
        var mid = Mid = core.Cross(r, _at); Hw = mid.Hw;
        double before = 0.0; for (int k = 0; k < f; k++) before += r.FallM[k];
        Lip = r.Top - before - r.Run * _at; Pool = Lip - High; _bed = Math.Clamp(High / 5.0, 3.5, 10.0);
        Half = Hw + Math.Min(14.0 + 0.9 * High, 66.0);
        int n = 2 * (int)Math.Ceiling(Half / StepM);
        // The water of the pool lies a little lower than the end of the fall: the river has gone on down.
        double ox = mid.Ux + mid.Tx * (Run + 6.0) / core.Radius, oy = mid.Uy + mid.Ty * (Run + 6.0) / core.Radius, oz = mid.Uz + mid.Tz * (Run + 6.0) / core.Radius, ol = Math.Sqrt(ox * ox + oy * oy + oz * oz);
        var there = core.At(ox / ol, oy / ol, oz / ol); if (there.Found && Math.Abs(there.Level - Pool) < 3.0) Pool = there.Level;
        _cols = new Col[n + 1];
        for (int i = 0; i <= n; i++)
        {
            double q = (i - n / 2) * StepM, a = _at;
            RiverCore.Across c = mid; double x = 0, y = 0, z = 0;
            for (int it = 0; it < 6; it++)
            {
                c = core.Cross(r, a); core.Place(c, q / c.Hw, out x, out y, out z);
                a = Math.Clamp(a + 0.8 * (_at - core.Lip(r, a, Math.Abs(q), c.Hw, x, y, z)), 0.0, r.Along[r.N]);
            }
            _cols[i] = new Col { Px = x / core.Radius, Py = y / core.Radius, Pz = z / core.Radius, S = q / c.Hw, On = a > 0.5 && a < r.Along[r.N] - 0.5 ? 1.0 : 0.0 };
        }
        for (int i = 0; i <= n; i++)
        {
            // Out of the cliff: square to its edge, smoothed over a few metres.
            ref Col c = ref _cols[i]; Col a = _cols[Math.Max(i - 9, 0)], b = _cols[Math.Min(i + 9, n)];
            double ex = b.Px - a.Px, ey = b.Py - a.Py, ez = b.Pz - a.Pz;
            double tx = ey * c.Pz - ez * c.Py, ty = ez * c.Px - ex * c.Pz, tz = ex * c.Py - ey * c.Px, l = Math.Sqrt(tx * tx + ty * ty + tz * tz);
            if (tx * mid.Tx + ty * mid.Ty + tz * mid.Tz < 0.0) l = -l;
            c.Tx = tx / l; c.Ty = ty / l; c.Tz = tz / l;
        }
        for (int i = 0; i <= n; i++)
        {
            ref Col c = ref _cols[i];
            c.Top = At(c, -1.3); c.Foot = At(c, Run + 2.0);
            c.On *= MountainNoiseCore.Smoothstep(3.0, 7.0, c.Top - c.Foot) * MountainNoiseCore.Smoothstep(0.0, 12.0, Half - Math.Abs((i - n / 2) * StepM));
        }
        if (way is { } w)
        {
            double level = w.Floor; w.Floor -= Pool; w.Q = Along(core, mid, w.X, w.Y, w.Z);
            Col c = Column(w.Q); w.Out = ((w.X - c.Px) * c.Tx + (w.Y - c.Py) * c.Ty + (w.Z - c.Pz) * c.Tz) * core.Radius;
            // From the bank whose ground is nearest to its floor.
            double Bank(int side) => Math.Abs(At(Column(side * (Hw + 10.0)), Run + 4.0) - level);
            w.Side = Bank(1) < Bank(-1) ? 1 : -1; Way = w;
        }
        // The boulders on the lip: one for five metres of river, none in a brook.
        int m = Hw < 3.0 ? 0 : Math.Clamp((int)Math.Round(Hw / 3.4), 1, 9);
        _stones = new (double, double, double)[m];
        for (int k = 0; k < m; k++)
        {
            double wide = (0.7 + 1.5 * R(k, 1)) * Math.Min(1.0, 0.5 + Hw / 16.0);
            _stones[k] = (Hw * (-0.92 + 1.84 * (k + 0.15 + 0.7 * R(k, 2)) / m), wide, 0.25 + 1.25 * R(k, 3) * wide);
        }
        Fallen();
    }

    private double R(long a, long b) => MountainNoiseCore.Cell(a, b, 77, _seed);
    private double H(long a, long b, long c) => MountainNoiseCore.Cell(a, b, c, _seed);
    private static double Noise(double x, double y, double z, long seed) => MountainNoiseCore.Snoise(x, y, z, seed);

    /// <summary>The ground (m) [param outward] metres out of the edge at a column.</summary>
    private double At(in Col c, double outward)
    {
        double k = outward / _core.Radius, x = c.Px + c.Tx * k, y = c.Py + c.Ty * k, z = c.Pz + c.Tz * k, l = Math.Sqrt(x * x + y * y + z * z);
        x /= l; y /= l; z /= l;
        return _core.Ground(x, y, z, _bare(x, y, z), 0.0);
    }

    private Col Column(double q)
    {
        double f = Math.Clamp(q / StepM + (_cols.Length - 1) / 2, 0.0, _cols.Length - 1.001); int i = (int)f; double t = f - i;
        Col a = _cols[i], b = _cols[i + 1];
        double M(double u, double v) => u + (v - u) * t;
        return new Col { Px = M(a.Px, b.Px), Py = M(a.Py, b.Py), Pz = M(a.Pz, b.Pz), Tx = M(a.Tx, b.Tx), Ty = M(a.Ty, b.Ty), Tz = M(a.Tz, b.Tz),
            Top = M(a.Top, b.Top), Foot = M(a.Foot, b.Foot), On = M(a.On, b.On), S = M(a.S, b.S) };
    }

    /// <summary>The point [param outward] metres out of the edge at [param q], [param z] m high (planet's frame, m).</summary>
    public void Point(double q, double outward, double z, out double x, out double y, out double zz)
    {
        Col c = Column(q); double r = _core.Radius + z;
        x = c.Px * r + c.Tx * outward; y = c.Py * r + c.Ty * outward; zz = c.Pz * r + c.Tz * outward;
    }

    // ------------------------------------------------------------------ the relief of the wall

    private static double Cut(long k, double size, double jit, Func<long, double> h) => size * (k + jit * (h(k) - 0.5));

    /// <summary>The cell of a line cut every [param size] metres or so that holds [param t]: its number, its two ends.</summary>
    private static long Cell(double t, double size, double jit, Func<long, double> h, out double lo, out double hi)
    {
        long k = (long)Math.Floor(t / size); lo = Cut(k, size, jit, h);
        while (t < lo) lo = Cut(--k, size, jit, h);
        hi = Cut(k + 1, size, jit, h);
        while (t >= hi) { lo = hi; hi = Cut(++k + 1, size, jit, h); }
        return k;
    }

    /// <summary>The broken faces of one size at (q, z): cells [param wide] x [param tall] m, each its own plane; how far out it stands there (-1..1 about), how far (m)
    /// the nearest border is, the cell's own number.</summary>
    private double Facets(double q, double z, double wide, double tall, double lean, long salt, out double border, out double own)
    {
        double u = q / wide + lean * z / tall, v = z / tall; long iu = (long)Math.Floor(u), iv = (long)Math.Floor(v);
        double d1 = 1e9, d2 = 1e9, u1 = 0, v1 = 0, u2 = 0, v2 = 0; long g1 = 0;
        for (long a = iu - 1; a <= iu + 1; a++)
            for (long b = iv - 1; b <= iv + 1; b++)
            {
                long g = MountainNoiseCore.HashI(a, b, salt, _seed); double cu = a + 0.08 + 0.84 * ((g & 1023) / 1024.0), cv = b + 0.08 + 0.84 * (((g >> 10) & 1023) / 1024.0), d = (u - cu) * (u - cu) + (v - cv) * (v - cv);
                if (d < d1) { d2 = d1; u2 = u1; v2 = v1; d1 = d; u1 = cu; v1 = cv; g1 = g; } else if (d < d2) { d2 = d; u2 = cu; v2 = cv; }
            }
        double su = (u2 - u1) / wide, sv = (v2 - v1) / tall;           // the slope of the difference of the two distances
        border = 0.5 * (d2 - d1) / Math.Max(Math.Sqrt(su * su + sv * sv), 1e-6);
        long k = MountainNoiseCore.HashI(g1, salt, 5, _seed); own = (k & 1023) / 1023.0;
        return 2.0 * own - 1.0 + 1.7 * (((k >> 10) & 1023) / 1023.0 - 0.5) * (u - u1) + 1.7 * (((k >> 20) & 1023) / 1023.0 - 0.5) * (v - v1);
    }

    /// <summary>How far (m) the rock stands out of the plain face at (q, z), for a mesh of that pitch; [param cav] how hollow it is there (0..1),
    /// [param tone] the bed's own number.</summary>
    public double Relief(double q, double z, double pitch, out double cav, out double tone)
    {
        // The beds dip a little and sway; nothing in them is quite straight.
        double zz = z - Lip + 0.05 * q + 1.7 * Noise(q / 31.0, z / 60.0, 0.5, _seed + 1) + 0.45 * Noise(q / 5.3, z / 6.1, 1.5, _seed + 2);
        double wq = q + 1.3 * Noise(q / 9.0, z / 8.0, 2.5, _seed + 15) + 0.35 * Noise(q / 2.6, z / 2.3, 3.5, _seed + 16);
        long b = Cell(zz + 0.35 * _bed, _bed, 0.9, k => H(k, 1, 0), out double lo, out double hi);
        lo -= 0.35 * _bed; hi -= 0.35 * _bed;
        // The bed the lip lies on is the hardest, the next one down the softest: a roof over a hollow.
        long top = Cell(0.35 * _bed - 0.8, _bed, 0.9, k => H(k, 1, 0), out _, out _);
        double Hard(long k) => k >= top ? 0.95 : k == top - 1 ? 0.0 : H(k, 2, 0);
        tone = H(b, 3, 0);
        // A hard bed breaks off sharp above the soft one under it, and is worn back towards the one over it.
        double hard = Hard(b), above = Hard(b + 1), up = (zz - lo) / (hi - lo);
        double fade = 0.25 + 0.75 * MountainNoiseCore.Vnoise(q / 14.0, b, 0.5, _seed + 17);
        double d = 1.1 + fade * (2.3 * hard + (above < hard ? 2.3 * (above - hard) * MountainNoiseCore.Smoothstep(0.55, 1.0, up) : 0.0));
        double edge = Math.Min(zz - lo, hi - zz);
        // Buttresses and hollows as high as the cliff, then its broken faces, three sizes of them.
        d += 2.1 * Noise(q / 19.0, z / 85.0, 4.5, _seed + 3) + 0.7 * Noise(q / 8.0, z / 26.0, 5.5, _seed + 18);
        double broken = MountainNoiseCore.Smoothstep(-0.35, 0.35, Noise(q / 17.0, z / 13.0, 6.5, _seed + 19));
        double f1 = Facets(wq, zz, 1.25 * _bed, 1.05 * _bed, 0.18, 21, out double e1, out double o1);
        d += 1.15 * f1;
        double f2 = Facets(wq, zz, 0.46 * _bed, 0.34 * _bed, -0.25, 22, out double e2, out double o2);
        d += (0.35 + 0.45 * broken) * f2;
        double j1 = Math.Max(0.40, 0.8 * pitch), g = o1 < 0.75 ? Math.Max(0.0, 1.0 - e1 / j1) : 0.0;
        cav = g; d -= 0.8 * g;
        g = (0.3 + 0.7 * broken) * Math.Max(0.0, 1.0 - e2 / Math.Max(0.24, 0.7 * pitch)); cav = Math.Max(cav, 0.6 * g); d -= 0.30 * g;
        g = Math.Max(0.0, 1.0 - edge / Math.Max(0.3, 0.8 * pitch)) * fade; cav = Math.Max(cav, 0.6 * g); d -= 0.35 * g;
        if (pitch <= 1.3)
        {
            double f3 = Facets(wq, zz, 1.25, 0.75, 0.3, 23, out double e3, out _);
            d += (0.08 + 0.26 * broken) * f3;
            // Thin beds that stand out as shelves here and there.
            double thin = Noise(zz / 0.75, q / 21.0, b, _seed + 20);
            d += 0.30 * (1.0 - broken) * MountainNoiseCore.Smoothstep(-0.15, 0.25, thin);
        }
        d += 0.18 * Noise(q / 2.1, z / 1.7, 7.5, _seed + 4) + (pitch <= 0.7 ? 0.08 * Noise(q / 0.8, z / 0.7, 8.5, _seed + 5) : 0.0);
        // Never back into the plain face.
        d -= 0.3; return 0.3 + 0.5 * (d + Math.Sqrt(d * d + 1.2));
    }

    /// <summary>How high the rock stands over the ground at the edge of the cliff (m).</summary>
    private double Rise(double q, in Col c)
    {
        double s = Math.Abs(c.S), wq = q + 0.6 * Noise(q / 3.0, 0.5, 7.5, _seed + 6);
        long k = Cell(wq, 3.6, 0.75, i => H(i, 50, 0), out double lo, out double hi);
        double own = H(k, 51, 0), flat = Math.Min(1.0, Math.Min(wq - lo, hi - wq) / 0.5), rise = 0.12 + 0.75 * own * flat;
        // Shoulders of rock hold the river on both sides of the lip.
        rise += 0.9 * (0.3 + own) * Math.Max(0.0, 1.0 - Math.Abs(s - 1.10) / 0.18);
        double wet = MountainNoiseCore.Smoothstep(1.04, 0.92, s);
        rise += (-0.25 - rise) * wet;
        // The boulders the water parts at: over its surface, not its bed.
        if (wet > 0.0)
            foreach (var (sq, w, h) in _stones)
            {
                double x = (q - sq) / w; if (x * x >= 1.0) continue;
                rise = Math.Max(rise, (Lip + h - c.Top) * Math.Min(1.0, 1.6 * Math.Sqrt(1.0 - x * x)));
            }
        return rise;
    }

    /// <summary>How much of the river's water goes over the lip at [param q]: none where a boulder stands (0..1).</summary>
    public double Open(double q)
    {
        double open = 1.0;
        foreach (var (sq, w, h) in _stones) open *= MountainNoiseCore.Smoothstep(0.55, 1.15, Math.Abs(q - sq) / w);
        return open;
    }

    /// <summary>What the water meets as it falls: how far down the river's way (Mid.T, m from the lip's middle) the rock stands, [param nu] places
    /// from [param u0] every [param du] metres to the river's left (Mid.S) by [param nz] heights every [param dz] metres down from the lip.</summary>
    public double[] Front(double u0, double du, int nu, double dz, int nz)
    {
        var f = new double[nu * nz]; Array.Fill(f, -20.0); double r = _core.Radius, mx = Mid.Ux * r, my = Mid.Uy * r, mz = Mid.Uz * r;
        for (int j = 0; j < nz; j++)
        {
            double bu = 0.0, bw = 0.0;
            for (int i = 0; i < _cols.Length; i++)
            {
                Col c = _cols[i]; double q = (i - (_cols.Length - 1) / 2) * StepM, z = Lip - j * dz, d = Face(c, z) + Out(q, z, c.Top, c, 1.5, out _, out _);
                double x = c.Px * r + c.Tx * d - mx, y = c.Py * r + c.Ty * d - my, zz = c.Pz * r + c.Tz * d - mz;
                double u = (x * Mid.Sx + y * Mid.Sy + zz * Mid.Sz - u0) / du, w = x * Mid.Tx + y * Mid.Ty + zz * Mid.Tz;
                if (i > 0 && c.On > 0.0)
                    for (int k = Math.Max((int)Math.Ceiling(Math.Min(u, bu)), 0), last = Math.Min((int)Math.Floor(Math.Max(u, bu)), nu - 1); k <= last; k++)
                        f[j * nu + k] = Math.Max(f[j * nu + k], Math.Abs(u - bu) < 1e-6 ? Math.Max(w, bw) : bw + (w - bw) * (k - bu) / (u - bu));
                bu = u; bw = w;
            }
        }
        return f;
    }

    /// <summary>The place along the cliff nearest to a unit direction (m).</summary>
    public static double Along(RiverCore core, in RiverCore.Across mid, double x, double y, double z)
        => ((x - mid.Ux) * mid.Sx + (y - mid.Uy) * mid.Sy + (z - mid.Uz) * mid.Sz) * core.Radius;

    private double Face(in Col c, double z) => Run * Math.Clamp((c.Top - z) / Math.Max(c.Top - c.Foot, 1.0), 0.0, 1.05);

    private double Out(double q, double z, double top, in Col c, double pitch, out double cav, out double tone)
    {
        double d = Relief(q, z, pitch, out cav, out tone) * MountainNoiseCore.Smoothstep(-0.25, 1.4, top - z);
        return d * c.On - 1.6 * (1.0 - c.On);
    }

    /// <summary>How wet the rock is: by the falling water, and round the foot where its spray drifts.</summary>
    private double Wet(double q, double z, double s)
    {
        double n = 0.3 * Noise(q / 3.3, z / 7.0, 5.5, _seed + 7), by = 1.0 - MountainNoiseCore.Smoothstep(0.95, 1.55, Math.Abs(s) + n);
        double spray = (1.0 - MountainNoiseCore.Smoothstep(2.0, 6.0 + 0.35 * High, z - Pool + 4.0 * n)) * (1.0 - MountainNoiseCore.Smoothstep(4.0, 16.0 + 0.2 * High, Math.Abs(q) - Hw));
        return Math.Max(by, 0.8 * spray);
    }

    // ------------------------------------------------------------------ its mesh

    public sealed class Mesh
    {
        /// <summary>Metres from the centre asked, three a vertex; normals likewise.</summary>
        public readonly List<double> Pos = new();
        public double[] Nor;
        /// <summary>Four numbers a vertex: how wet, how hollow, the bed's or the block's own number, metres over the pool.</summary>
        public readonly List<float> Of = new();
        public readonly List<int> Idx = new();
        /// <summary>How many of its vertices are the cliff's face, before what lines a mouth and the blocks.</summary>
        public int Face;
    }

    private static readonly double[] Cap = { 6.5, 4.6, 3.1, 1.9, 1.0, 0.4 };

    /// <summary>The cliff at that pitch (m), its vertices from [param cx], [param cy], [param cz]. [param blocks] with what fell from it.</summary>
    public Mesh Build(double pitch, double cx, double cy, double cz, bool blocks)
    {
        var m = new Mesh(); int n = 2 * (int)Math.Ceiling(Half / pitch); double step = 2.0 * Half / n, most = 0.0;
        foreach (Col c in _cols) if (c.On > 0.0) most = Math.Max(most, c.Top - c.Foot);
        int rows = Math.Max(4, (int)Math.Ceiling((most + 2.5) / pitch)), caps = Cap.Length, all = caps + rows + 1;
        var hole = new bool[(n + 1) * all]; var on = new double[n + 1]; int jl = -1;
        if (Way is { } to) { double t0 = Column(0.0).Top, f0 = Column(0.0).Foot - 2.0; jl = Math.Clamp((int)Math.Round((t0 - Pool - to.Floor) / (t0 - f0) * rows), 2, rows - 4); }
        for (int i = 0; i <= n; i++)
        {
            double q = -Half + step * i; Col c = Column(q); on[i] = c.On;
            double top = c.Top + Rise(q, c) * c.On, foot = c.Foot - 2.0, ledge = 0.0;
            // The ledge that leads behind the water.
            double bench = 0.0, lean = 0.12;
            if (Way is { } w)
            {
                // Level behind the water, then down to the bank, its edge ever gentler there.
                double x = q * w.Side, end = w.Q * w.Side + w.Half, down = MountainNoiseCore.Smoothstep(end - 3.0, end + 6.0, x);
                bench = Bench(w, q); lean += 2.0 * MountainNoiseCore.Smoothstep(Hw + 0.5, Hw + 5.0, x);
                ledge = Pool + w.Floor + 0.08; ledge += down * (Math.Min(At(c, Run + 4.0) + 0.12, ledge) - ledge) + 0.06 * Noise(q / 1.7, 0.5, 8.5, _seed + 8);
                // The same row of the mesh all along the cliff.
                double keep = 0.2 * (top - foot); ledge = Math.Clamp(ledge, foot + Math.Min(0.8, keep), top - Math.Min(0.8, keep));
            }
            for (int j = 0; j < all; j++)
            {
                double outward, z, cav = 0.0, tone = 0.3;
                if (j < caps)
                {
                    double u = Cap[j]; outward = -u + 0.35 * Noise(q / 1.9, u, 9.5, _seed + 9) * (j > 0 ? 1.0 : 0.0);
                    double g = At(c, outward), lift = Rise(q, c) * c.On;
                    z = g + (j == 0 ? -0.7 : lift * (j == 1 ? 0.25 : 1.0 - 0.10 * u) + 0.10 * Noise(q / 1.1, u / 1.1, 10.5, _seed + 10)) - 1.2 * (1.0 - c.On);
                    // A shoulder or a boulder goes on upstream only so far.
                    if (j > 0) z = Math.Min(z, g + Math.Max(lift, 0.0));
                }
                else
                {
                    int k = j - caps; z = top - (top - foot) * k / rows;
                    if (jl >= 0)
                    {
                        double under = Math.Min(0.8, 0.5 * (ledge - foot));
                        z = k <= jl ? top - (top - ledge) * k / jl : k == jl + 1 ? ledge - 0.10 : ledge - under - (ledge - under - foot) * (k - jl - 2) / (rows - jl - 2);
                    }
                    outward = Face(c, z) + Out(q, z, top, c, pitch, out cav, out tone);
                    if (bench > 0.0 && k > jl)
                    {
                        double wall = Face(c, ledge) + Out(q, ledge, top, c, pitch, out _, out _);
                        outward = Math.Max(outward, Math.Max(wall + bench, Way.Value.Out + 1.1 * bench / 3.2) + 0.45 * Noise(q / 2.3, z / 1.5, 11.5, _seed + 11) + 0.2 * Noise(q / 0.8, z / 0.7, 12.5, _seed + 14) + lean * (ledge - z)); cav = 0.0;
                    }
                }
                Point(q, outward, z, out double x, out double y, out double zz);
                m.Pos.Add(x - cx); m.Pos.Add(y - cy); m.Pos.Add(zz - cz);
                m.Of.Add((float)Wet(q, z, c.S)); m.Of.Add((float)cav); m.Of.Add((float)tone); m.Of.Add((float)(z - Pool));
                hole[i * all + j] = Way != null && j - caps < jl && Inside(Way.Value, q, z) < 1.0;
            }
        }
        var gone = new bool[n * (all - 1)];
        for (int i = 0; i < n; i++)
            for (int j = 0; j < all - 1; j++)
            {
                int p = i * all + j, r = p + all;
                if (gone[i * (all - 1) + j] = on[i] <= 0.0 && on[i + 1] <= 0.0 || hole[p] || hole[p + 1] || hole[r] || hole[r + 1]) continue;
                m.Idx.Add(p); m.Idx.Add(r); m.Idx.Add(p + 1); m.Idx.Add(p + 1); m.Idx.Add(r); m.Idx.Add(r + 1);
            }
        m.Face = m.Of.Count / 4;
        if (Way != null) Lining(m, n, all, caps, step, hole, gone, on, cx, cy, cz);
        if (blocks) foreach (Block b in Blocks) Add(m, b, pitch, cx, cy, cz);
        Normals(m);
        return m;
    }

    /// <summary>What grows on the cliff: a place a row, sixteen numbers as the scatter's blocks have them (NovaScatter.ROW: a transform by rows, then four of its own), one
    /// list a kind. Kinds: 0-1 small leaves, 2-3 great leaves, 4 flowers, 5-6 tree ferns, 7 a shrub, 8-10 low cover (it lies flat: on level rock alone), 11-13 creepers.</summary>
    public void Grow(double cx, double cy, double cz, List<float>[] rows)
    {
        const double Pitch = 0.8; var m = Build(Pitch, cx, cy, cz, false); double l = Math.Sqrt(cx * cx + cy * cy + cz * cz), ux = Mid.Ux, uy = Mid.Uy, uz = Mid.Uz;
        for (int k = 0; k < m.Face; k++)
        {
            double wet = m.Of[4 * k], over = m.Of[4 * k + 3], nx = m.Nor[3 * k], ny = m.Nor[3 * k + 1], nz = m.Nor[3 * k + 2], level = nx * ux + ny * uy + nz * uz; if (over < 1.2) continue;
            double pick = H(k, 1, 70), size = H(k, 2, 70), which = H(k, 3, 70), turn = 6.283185 * H(k, 4, 70), clump = Noise(m.Pos[3 * k] / 7.0, m.Pos[3 * k + 1] / 7.0, m.Pos[3 * k + 2] / 7.0, _seed + 30);
            int kind; double scale, lean;
            if (level > 0.50)
            {
                if (pick > (wet > 0.85 ? 0.05 : 0.34) * (1.0 + clump)) continue;
                bool brink = over > High - 1.0;
                (kind, scale, lean) = which < 0.30 ? (0, 0.55 + 0.6 * size, 0.35) : which < 0.55 ? (1, 0.55 + 0.6 * size, 0.35) : which < 0.68 ? (2, 0.35 + 0.35 * size, 0.3) : which < 0.78 ? (3, 0.3 + 0.35 * size, 0.3)
                    : which < 0.84 ? (4, 0.45 + 0.4 * size, 0.3) : which < 0.88 ? (brink ? 5 : 6, 0.22 + 0.22 * size, 0.35) : which < 0.92 || level < 0.85 ? (7, 0.35 + 0.4 * size, 0.4) : (8 + (int)(37.0 * which) % 3, 0.35 + 0.35 * size, 1.0);
            }
            else if (level > -0.15 && wet < 0.9)
            {
                if (pick > 0.10 * (0.55 + 1.6 * clump + 0.8 * wet)) continue;
                (kind, scale, lean) = which < 0.45 ? (11 + (int)(97.0 * which) % 3, 0.55 + 0.75 * size, 1.0) : which < 0.62 ? (5 + (int)(37.0 * which) % 2, 0.16 + 0.14 * size, 0.6) : (which < 0.81 ? 0 : 1, 0.45 + 0.45 * size, 0.55);
            }
            else continue;
            // Up, or out of the rock.
            double yx = ux + (nx - ux) * lean, yy = uy + (ny - uy) * lean, yz = uz + (nz - uz) * lean, q = Math.Sqrt(yx * yx + yy * yy + yz * yz); yx /= q; yy /= q; yz /= q;
            double ax = Mid.Sx, ay = Mid.Sy, az = Mid.Sz, d = ax * yx + ay * yy + az * yz; ax -= yx * d; ay -= yy * d; az -= yz * d; q = Math.Sqrt(ax * ax + ay * ay + az * az); ax /= q; ay /= q; az /= q;
            double bx = ay * yz - az * yy, by = az * yx - ax * yz, bz = ax * yy - ay * yx, c = CanyonMath.Cos(turn) * scale, s = CanyonMath.Sin(turn) * scale;
            double xx = ax * c + bx * s, xy = ay * c + by * s, xz = az * c + bz * s, zx = -ax * s + bx * c, zy = -ay * s + by * c, zz = -az * s + bz * c;
            var o = rows[kind];
            o.Add((float)xx); o.Add((float)(yx * scale)); o.Add((float)zx); o.Add((float)(m.Pos[3 * k] - 0.06 * nx));
            o.Add((float)xy); o.Add((float)(yy * scale)); o.Add((float)zy); o.Add((float)(m.Pos[3 * k + 1] - 0.06 * ny));
            o.Add((float)xz); o.Add((float)(yz * scale)); o.Add((float)zz); o.Add((float)(m.Pos[3 * k + 2] - 0.06 * nz));
            o.Add((float)(m.Pos[3 * k])); o.Add((float)(m.Pos[3 * k + 1])); o.Add((float)(m.Pos[3 * k + 2])); o.Add((float)size);
        }
    }

    /// <summary>Under 1 in the mouth of the cave, by a ragged arch.</summary>
    private double Inside(in Mouth w, double q, double z)
    {
        double x = Math.Abs(q - w.Q) / w.Half, y = (z - Pool - w.Floor) / w.High;
        if (y < -0.015) return 2.0;
        y = Math.Max(y, 0.0);
        double turn = CanyonMath.Atan2(y, (q - w.Q) / w.Half);
        return Math.Sqrt(Math.Sqrt(x * x * x * x + y * y * y * y)) * (1.0 + 0.16 * Noise(2.2 * turn, 0.5, 12.5, _seed + 12) + 0.08 * Noise(6.0 * turn, 0.5, 13.5, _seed + 13));
    }

    /// <summary>How wide (m) the ledge is at [param q]: from the bank to the far side of the mouth.</summary>
    private double Bench(in Mouth w, double q)
    {
        double x = (q - w.Q) * w.Side;
        return 3.2 * MountainNoiseCore.Smoothstep(-w.Half - 2.0, -w.Half + 0.5, x) * (1.0 - MountainNoiseCore.Smoothstep(w.Half + 5.0, w.Half + 11.0, x));
    }

    private static (double, double, double) Turned(IReadOnlyList<double> at, int p, int q, int r)
    {
        double ax = at[3 * q] - at[3 * p], ay = at[3 * q + 1] - at[3 * p + 1], az = at[3 * q + 2] - at[3 * p + 2], bx = at[3 * r] - at[3 * p], by = at[3 * r + 1] - at[3 * p + 1], bz = at[3 * r + 2] - at[3 * p + 2];
        return (ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx);
    }

    /// <summary>The cave's arch in shares of the mouth's: 1 / MOUTH_SHARE of river_cliffs.gd.</summary>
    private const double CaveArch = 1.11;

    /// <summary>The thickness of the rock round the mouth: from the holes' border back into the ground's own face.</summary>
    private void Lining(Mesh m, int n, int all, int caps, double step, bool[] hole, bool[] gone, double[] on, double cx, double cy, double cz)
    {
        var back = new Dictionary<(int, int), int>(); var face = new Dictionary<int, double>(); var shift = new Dictionary<int, double>(); int whole = m.Idx.Count; var was = m.Pos.ToArray(); Mouth way = Way.Value; const int Before = 5, Rings = 9; double[] Past = { 0.0, 0.8, 1.8, 3.2, 5.0 }, Flare = { 0.0, 0.10, 0.27, 0.45, 0.62 };
        // The rim stands on the arch itself, not on the steps of the mesh.
        double Rim(int p)
        {
            if (shift.TryGetValue(p, out double moved)) return moved;
            double q = -Half + step * (p / all), up = m.Of[4 * p + 3] - way.Floor, l = Inside(way, q, m.Of[4 * p + 3] + Pool); moved = 0.0;
            if (up > 0.4 && l > 1.0 && l < 1.4)
            {
                moved = (q - way.Q) * (1.0 / l - 1.0); up *= 1.0 / l - 1.0; Move(p, q, moved, up); m.Of[4 * p + 3] += (float)up;
            }
            return shift[p] = moved;
        }
        void Move(int p, double q, double across, double up)
        {
            Col c = Column(q), c1 = Column(Math.Min(q + 1.0, Half)); across *= _core.Radius;
            m.Pos[3 * p] += c.Px * up + (c1.Px - c.Px) * across; m.Pos[3 * p + 1] += c.Py * up + (c1.Py - c.Py) * across; m.Pos[3 * p + 2] += c.Pz * up + (c1.Pz - c.Pz) * across;
        }
        // How far in (m, from the cave's threshold) the ground's face stands at that height.
        double Ground(int p, double q, double z)
        {
            if (face.TryGetValue(p, out double d)) return d;
            Col c = Column(q); d = 0.0;
            while (d < 9.0 && At(c, way.Out - d) < z) d += 0.25;
            return face[p] = d;
        }
        int Deep(int p, int k)
        {
            double q = -Half + step * (p / all) + Rim(p);
            if (k == 0) return p;
            if (back.TryGetValue((p, k), out int o)) return o;
            // The cave's own arch starts where the ground's face is, a little wider than the mouth: this rock stands inside it until it is past that edge, so that
            // nothing of the ground shows between the two, then flares through the cave's wall and ends behind it. Its floor goes a little under the cave's.
            Col c = Column(q); o = m.Of.Count / 4; double up = m.Of[4 * p + 3] - way.Floor, x = (q - way.Q) / way.Half, y = Math.Max(up, 0.0) / way.High, l = Math.Max(Math.Sqrt(Math.Sqrt(x * x * x * x + y * y * y * y)), 0.05);
            double from = way.Out - ((m.Pos[3 * p] + cx) * c.Tx + (m.Pos[3 * p + 1] + cy) * c.Ty + (m.Pos[3 * p + 2] + cz) * c.Tz), grow = CaveArch / Math.Max(l, 1.0) - 1.0;
            double edge = Math.Max(Ground(p, Math.Clamp(q + grow * (q - way.Q), -Half, Half), Pool + way.Floor + Math.Max(up, 0.0) * (1.0 + grow)), from) + 1.2;
            double by = k <= Before ? (edge - from) * k / Before : edge - from + Past[k - Before], z = from + by;
            double inner = l * (1.0 + (Math.Min(1.0, 0.96 / Math.Max(Math.Sqrt(x * x + y * y), 0.05)) - 1.0) * MountainNoiseCore.Smoothstep(-2.0, 0.5, z)) + (k <= Before ? 0.022 * Math.Min(k, 3) / 3.0 * Noise(q / 2.1, up / 2.1 + 3.0 * k, 14.5, _seed + 15) : Flare[k - Before]), across = (inner / l - 1.0) * (q - way.Q);
            up = up < 0.4 ? -0.09 * k : up * (inner / l - 1.0);
            m.Pos.Add(m.Pos[3 * p] - c.Tx * by); m.Pos.Add(m.Pos[3 * p + 1] - c.Ty * by); m.Pos.Add(m.Pos[3 * p + 2] - c.Tz * by); Move(o, q, across, up);
            m.Of.Add(m.Of[4 * p]); m.Of.Add(Math.Max(m.Of[4 * p + 1], 0.15f * Math.Min(k, 4))); m.Of.Add(m.Of[4 * p + 2]); m.Of.Add(m.Of[4 * p + 3]);
            back[(p, k)] = o; return o;
        }
        // Every face turned to the middle of the opening, by the way its side goes round it: the steps of the mesh do not all come in order.
        void Wall(int a, int b)
        {
            double Across(int p) => -Half + step * (p / all) + Rim(p) - way.Q;
            double Above(int p) => m.Of[4 * p + 3] - way.Floor - 0.4 * way.High;
            Deep(a, 0); Deep(b, 0); bool turned = Across(a) * Above(b) - Above(a) * Across(b) > 0.0;
            for (int k = 0; k < Rings; k++)
            {
                int p = Deep(a, k), q = Deep(b, k), r = Deep(a, k + 1), s = Deep(b, k + 1);
                if (turned) m.Idx.AddRange([p, r, q, q, r, s]); else m.Idx.AddRange([p, q, r, q, s, r]);
            }
        }
        bool Gone(int i, int j) => i >= 0 && j >= 0 && i < n && j < all - 1 && gone[i * (all - 1) + j] && (on[i] > 0.0 || on[i + 1] > 0.0);
        for (int i = 0; i < n; i++)
            for (int j = 0; j < all - 1; j++)
            {
                if (!Gone(i, j)) continue;
                int p = i * all + j, r = p + all;
                if (!Gone(i, j - 1)) Wall(p, r);
                if (!Gone(i, j + 1)) Wall(r + 1, p + 1);
                if (!Gone(i - 1, j)) Wall(p + 1, p);
                if (!Gone(i + 1, j)) Wall(r, r + 1);
            }
        // Where the arch cut a corner of the mesh, what is left of it has turned over.
        for (int t = 0; t < whole; t += 3)
        {
            int p = m.Idx[t], q = m.Idx[t + 1], r = m.Idx[t + 2];
            if (!shift.ContainsKey(p) && !shift.ContainsKey(q) && !shift.ContainsKey(r)) continue;
            var (ax, ay, az) = Turned(was, p, q, r); var (bx, by, bz) = Turned(m.Pos, p, q, r);
            if (ax * bx + ay * by + az * bz < 0.0) (m.Idx[t + 1], m.Idx[t + 2]) = (r, q);
        }
    }

    private static void Normals(Mesh m)
    {
        var nor = new double[m.Pos.Count]; var p = m.Pos; var idx = m.Idx;
        for (int t = 0; t < idx.Count; t += 3)
        {
            int a = 3 * idx[t], b = 3 * idx[t + 1], c = 3 * idx[t + 2];
            double ux = p[b] - p[a], uy = p[b + 1] - p[a + 1], uz = p[b + 2] - p[a + 2], vx = p[c] - p[a], vy = p[c + 1] - p[a + 1], vz = p[c + 2] - p[a + 2];
            // Godot's front faces turn clockwise.
            double nx = uz * vy - uy * vz, ny = ux * vz - uz * vx, nz = uy * vx - ux * vy;
            nor[a] += nx; nor[a + 1] += ny; nor[a + 2] += nz; nor[b] += nx; nor[b + 1] += ny; nor[b + 2] += nz; nor[c] += nx; nor[c + 1] += ny; nor[c + 2] += nz;
        }
        for (int k = 0; k < nor.Length; k += 3)
        {
            double l = Math.Sqrt(nor[k] * nor[k] + nor[k + 1] * nor[k + 1] + nor[k + 2] * nor[k + 2]);
            if (l > 1e-12) { nor[k] /= l; nor[k + 1] /= l; nor[k + 2] /= l; } else nor[k + 1] = 1.0;
        }
        m.Nor = nor;
    }

    // ------------------------------------------------------------------ what fell from it

    private void Fallen()
    {
        // On both banks, thick by the foot, and in the pool on both sides of where the water comes down.
        int n = (int)(0.55 * (2.0 * Half) * (0.6 + High / 60.0));
        for (int k = 0; k < n; k++)
        {
            double q = Half * (-0.95 + 1.9 * (k + R(k, 20)) / n), r = R(k, 21), big = 0.45 + 2.3 * r * r * r + (R(k, 22) < 0.12 ? 1.3 : 0.0);
            big *= Math.Min(1.0, 0.45 + High / 45.0);
            double beyond = Run + 0.8 + big + (2.0 + 0.16 * High) * R(k, 23) * R(k, 24);
            Col c = Column(q); if (c.On < 0.35) continue;
            bool river = Math.Abs(c.S) < 1.05;
            if (river && (Math.Abs(c.S) < 0.35 || R(k, 25) < 0.45)) continue;
            Put(k, q, beyond, big);
        }
        // Some the fall breaks on.
        int m = Hw < 4.0 ? 0 : 1 + (int)(3.0 * R(1, 30));
        for (int k = 0; k < m; k++)
            Put(1000 + k, Hw * (-0.7 + 1.4 * (k + 0.2 + 0.6 * R(k, 31)) / m), Run * (1.30 + 0.5 * R(k, 32)) + 2.0, (1.3 + 1.6 * R(k, 33)) * Math.Min(1.0, Hw / 9.0));
    }

    private void Put(long id, double q, double outward, double big)
    {
        if (Way is { } w && (q - w.Q) * w.Side > -w.Half - big && (q - w.Q) * w.Side < w.Half + 12.0 + big && outward < Run + 7.5 + big) return;
        Col c = Column(q); double g = At(c, outward), a = big * (0.85 + 0.5 * R(id, 40)), b = big * (0.6 + 0.35 * R(id, 41)), d = big * (0.7 + 0.4 * R(id, 42));
        bool pool = g < Pool - 0.3;
        if (pool && g + 2.0 * b < Pool + 0.2) { if (big < 1.2 || Pool - g > 4.5) return; g = Pool + 0.4 * b - 1.3 * b; }
        Point(q, outward, g + 0.45 * b, out double x, out double y, out double z);
        Blocks.Add(new Block { X = x, Y = y, Z = z, A = a, B = b, C = d, Id = id, Pool = pool, Wet = Wet(q, Pool + 0.5, c.S) });
    }

    /// <summary>A block broken from the rock: a dozen planes cut it out, their edges worn.</summary>
    private void Add(Mesh m, in Block b, double pitch, double cx, double cy, double cz)
    {
        double size = Math.Max(b.A, b.C); int g = Math.Clamp((int)Math.Round(size * 1.7 / Math.Max(pitch, 0.3)), 2, 7);
        const int Planes = 13; Span<double> pn = stackalloc double[4 * Planes];
        for (int k = 0; k < Planes; k++)
        {
            double z = 1.0 - 2.0 * (k + 0.5) / Planes + 0.10 * (H(b.Id, k, 60) - 0.5), t = 2.399963 * k + 0.9 * H(b.Id, k, 61), r = Math.Sqrt(Math.Max(0.0, 1.0 - z * z));
            pn[4 * k] = r * CanyonMath.Cos(t); pn[4 * k + 1] = z; pn[4 * k + 2] = r * CanyonMath.Sin(t); pn[4 * k + 3] = 0.66 + 0.34 * H(b.Id, k, 62);
        }
        double ux = b.X + 0.0, uy = b.Y, uz = b.Z, l = Math.Sqrt(ux * ux + uy * uy + uz * uz); ux /= l; uy /= l; uz /= l;
        // Turned any way about the vertical, and tilted.
        double yaw = 6.283185 * H(b.Id, 0, 63), tilt = 0.55 * (H(b.Id, 0, 64) - 0.3), ex = uz, ez = -ux, el = Math.Sqrt(ex * ex + ez * ez); ex /= el; ez /= el;
        double nx = uy * ez, ny = uz * ex - ux * ez, nz = -uy * ex, ca = CanyonMath.Cos(yaw), sa = CanyonMath.Sin(yaw), ct = CanyonMath.Cos(tilt), st = CanyonMath.Sin(tilt);
        double ax = ex * ca + nx * sa, ay = ny * sa, az = ez * ca + nz * sa, bx = -ex * sa + nx * ca, by = ny * ca, bz = -ez * sa + nz * ca;
        double vx = ux * ct + ax * st, vy = uy * ct + ay * st, vz = uz * ct + az * st, wx = ax * ct - ux * st, wy = ay * ct - uy * st, wz = az * ct - uz * st;
        for (int face = 0; face < 6; face++)
        {
            int first = m.Of.Count / 4;
            for (int i = 0; i <= g; i++)
                for (int j = 0; j <= g; j++)
                {
                    double s = CanyonMath.Tan(0.7853982 * (2.0 * i / g - 1.0)), t = CanyonMath.Tan(0.7853982 * (2.0 * j / g - 1.0));
                    double x = face == 0 ? 1 : face == 1 ? -1 : s, y = face == 2 ? 1 : face == 3 ? -1 : face < 2 ? t : t, z = face == 4 ? 1 : face == 5 ? -1 : face < 2 ? s : 0.0;
                    if (face is 2 or 3) { x = s; z = t; } else if (face >= 4) { x = s; y = t; }
                    double q = Math.Sqrt(x * x + y * y + z * z); x /= q; y /= q; z /= q;
                    double sum = 0.0, best = 0.0;
                    for (int k = 0; k < Planes; k++)
                    {
                        double c = (pn[4 * k] * x + pn[4 * k + 1] * y + pn[4 * k + 2] * z) / pn[4 * k + 3]; if (c <= 0.0) continue;
                        double c2 = c * c, c4 = c2 * c2, c8 = c4 * c4, c16 = c8 * c8; sum += c16 * c8; best = Math.Max(best, c);
                    }
                    double rad = CanyonMath.Pow(sum, -1.0 / 24.0) * (1.0 + 0.035 * Noise(3.0 * x + b.Id, 3.0 * y, 3.0 * z, _seed + 14)), hx = x * rad * b.A, hy = y * rad * b.B, hz = z * rad * b.C;
                    m.Pos.Add(b.X + wx * hx + vx * hy + bx * hz - cx); m.Pos.Add(b.Y + wy * hx + vy * hy + by * hz - cy); m.Pos.Add(b.Z + wz * hx + vz * hy + bz * hz - cz);
                    double up = l + hy * ct - _core.Radius - Pool;
                    m.Of.Add((float)Math.Max(b.Wet, b.Pool ? 1.0 - MountainNoiseCore.Smoothstep(0.3, 1.6, up) : 0.0)); m.Of.Add((float)Math.Clamp(-0.6 * y, 0.0, 0.6)); m.Of.Add((float)H(b.Id, 0, 65)); m.Of.Add((float)up);
                }
            bool flip = face is 1 or 3 or 4;
            for (int i = 0; i < g; i++)
                for (int j = 0; j < g; j++)
                {
                    int p = first + i * (g + 1) + j, r = p + g + 1;
                    if (flip) { m.Idx.Add(p); m.Idx.Add(r); m.Idx.Add(p + 1); m.Idx.Add(p + 1); m.Idx.Add(r); m.Idx.Add(r + 1); }
                    else { m.Idx.Add(p); m.Idx.Add(p + 1); m.Idx.Add(r); m.Idx.Add(p + 1); m.Idx.Add(r + 1); m.Idx.Add(r); }
                }
        }
    }
}
