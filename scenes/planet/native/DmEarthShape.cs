using System;

// Pure C# (no Godot type), like the rest of DmMassifShape: an offline bench can read it too.

/// <summary>
/// A mountain relief carved beforehand by running water and ice, on a square that joins up
/// with itself: a massif reads its own window of it. Heights as whole numbers, so every machine reads the same ones.
/// </summary>
internal sealed class DmReliefTile
{
    public readonly int N;
    public readonly double Cell, Unit, Top;      // m a cell, m a step, height (m) of its high summits
    public readonly double Zero;                 // the height (m) that stands for the mean level, for a plain (DmPlain)
    private readonly ushort[][] _h;              // the relief, then the same averaged 2 x 2, 4 x 4...

    public DmReliefTile(ushort[] heights, int n, double cell, double unit, double top, double zero = 0)
    {
        N = n; Cell = cell; Unit = unit; Top = top; Zero = zero;
        _h = new ushort[5][]; _h[0] = heights;
        for (int l = 1; l < _h.Length; l++)
        {
            int m = n >> l; var a = _h[l - 1]; var b = new ushort[m * m];
            for (int j = 0; j < m; j++)
                for (int i = 0; i < m; i++)
                {
                    int o = 4 * j * m + 2 * i;
                    b[j * m + i] = (ushort)((a[o] + a[o + 1] + a[o + 2 * m] + a[o + 2 * m + 1] + 2) >> 2);
                }
            _h[l] = b;
        }
    }

    /// <summary>Height (m) and slope at (x, y) metres in the square, for a grid of that spacing.</summary>
    public double At(double x, double y, double spacing, out double gx, out double gy)
    {
        int l = 0; double cell = Cell;
        while (l < _h.Length - 1 && spacing > 1.5 * cell) { l++; cell *= 2; }
        var a = _h[l]; int n = N >> l, m = n - 1;
        double u = x / cell - 0.5, v = y / cell - 0.5, fu = Math.Floor(u), fv = Math.Floor(v), s = u - fu, t = v - fv;
        long iu = (long)fu, iv = (long)fv;
        double h = 0, hs = 0, ht = 0;
        for (int j = 0; j < 4; j++)
        {
            int o = (int)((iv + j - 1) & m) * n;
            double p0 = a[o + (int)((iu - 1) & m)], p1 = a[o + (int)(iu & m)], p2 = a[o + (int)((iu + 1) & m)], p3 = a[o + (int)((iu + 2) & m)];
            double c1 = 0.5 * (p2 - p0), c2 = p0 - 2.5 * p1 + 2 * p2 - 0.5 * p3, c3 = 1.5 * (p1 - p2) + 0.5 * (p3 - p0);
            double r = p1 + s * (c1 + s * (c2 + s * c3)), rs = c1 + s * (2 * c2 + 3 * s * c3), w, wt;
            switch (j)
            {
                case 0: w = t * (-0.5 + t * (1 - 0.5 * t)); wt = -0.5 + t * (2 - 1.5 * t); break;
                case 1: w = 1 + t * t * (-2.5 + 1.5 * t); wt = t * (-5 + 4.5 * t); break;
                case 2: w = t * (0.5 + t * (2 - 1.5 * t)); wt = 0.5 + t * (4 - 4.5 * t); break;
                default: w = t * t * (-0.5 + 0.5 * t); wt = t * (-1 + 1.5 * t); break;
            }
            h += w * r; hs += w * rs; ht += wt * r;
        }
        gx = hs * Unit / cell; gy = ht * Unit / cell;
        return h * Unit;
    }
}

/// <summary>
/// An Earth-like massif: the relief water and ice carved (DmReliefTile) instead of DmMassifShape.Base's ridged noise,
/// then the couloirs too narrow for it, and the rock broken as on any Dying Mountain massif (Break).
///
/// Worked out in the massif's own plane (the outline's centre, the same for every piece of the record). Same rules as
/// the rest: a function of the point alone, integer-hash noise, + - x /, Floor, Sqrt and DmDet's polynomials, so the
/// player's mesh and the server's collision agree on every machine.
/// </summary>
internal sealed partial class DmMassifShape
{
    /// <summary>What makes one kind of Earth mountain, over its carved relief.</summary>
    internal struct EarthStyle
    {
        public double Couloir;       // spacing of the couloirs cut in the steep faces (m)
        public double CouloirSlope;  // slope of their sides
        public double Break;         // how much the rock breaks (0 none, 1 as Tarsis 3's)
        public bool Towers;          // limestone towers stand on its ridges and between them (Towers)
    }

    internal static readonly System.Collections.Generic.Dictionary<string, EarthStyle> EarthStyles = new()
    {
        ["alpine"] = new() { Couloir = 260, CouloirSlope = 0.5, Break = 1.0 },
        ["granite"] = new() { Couloir = 320, CouloirSlope = 0.7, Break = 1.15 },      // spires and walls
        ["limestone"] = new() { Couloir = 180, CouloirSlope = 0.45, Break = 0.9 },    // pale towers on gentle slopes
        ["old"] = new() { Couloir = 300, CouloirSlope = 0.2, Break = 0.6 },           // a worn massif, all backs
        ["dry"] = new() { Couloir = 170, CouloirSlope = 0.55, Break = 0.45 },         // a gullied desert range
        ["mesa"] = new() { Couloir = 140, CouloirSlope = 0.4, Break = 1.0 },          // desert tables
        ["shield"] = new() { Couloir = 300, CouloirSlope = 0.7, Break = 0.35 },       // fluted old volcanoes
        ["karst"] = new() { Couloir = 110, CouloirSlope = 0.35, Break = 0.9 },        // jungle pinnacles
        ["cockpit"] = new() { Couloir = 90, CouloirSlope = 0.15, Break = 0.35, Towers = true },   // wooded hills under the karst towers
    };

    private EarthStyle _e;
    private DmReliefTile _tile;
    private double _wx, _wy, _wc = 1, _ws, _tall = 1;
    private bool _earth;
    /// <summary>The marshes that may lie on its valley floors, null without any.</summary>
    public IMarshFloor Marshes;

    public bool IsEarth => _earth;

    /// <summary>Side of the relief's square (m).</summary>
    public double ReliefSide => _tile.N * _tile.Cell;

    /// <summary>The massif is a window of that relief: where, and which way round, comes from its seed.</summary>
    public void SetEarth(in EarthStyle style, DmReliefTile tile)
    {
        _e = style; _tile = tile; _earth = true;
        double side = tile.N * tile.Cell;
        _wx = MountainNoiseCore.Cell(3, 1, 11, _seed) * side; _wy = MountainNoiseCore.Cell(3, 2, 11, _seed) * side;
        DmDet.SinCos(6.283185307179586 * MountainNoiseCore.Cell(3, 3, 11, _seed), out _ws, out _wc);
        _tall = _height / tile.Top;
    }

    /// <summary>The window: (x, y) of the plane is read at (X + Cos x - Sin y, Y + Sin x + Cos y) of the relief (m), its
    /// heights times Tall. For the drawing, which reads the same relief as a picture.</summary>
    public void Window(out double x, out double y, out double cos, out double sin, out double tall)
    { x = _wx; y = _wy; cos = _wc; sin = _ws; tall = _tall; }

    private const int Couloirs = 3;

    /// <summary>How high its lowest valley floors stand over the plain (m): the massif's mesh is the ground all over it.</summary>
    private const double ValleyFloor = 30.0;

    /// <summary>The massif before its rock breaks (m), and its slope.</summary>
    private double Carved(double x, double y, double spacing, out double slope)
    {
        double h = Gullied(_e, _tile, _wx + _wc * x - _ws * y, _wy + _ws * x + _wc * y, spacing, _tall, out double gx, out double gy);
        slope = Math.Sqrt(gx * gx + gy * gy);
        return h;
    }

    /// <summary>The carved relief, tall times as high, at (u, v) of its square (m), with its couloirs: stripes that run down
    /// the steep faces, each size following the ground the larger ones left. A function of the square alone, so that its
    /// picture (DmEarth's textures) shows the same couloirs.</summary>
    internal static double Gullied(in EarthStyle e, DmReliefTile tile, double u, double v, double spacing, double tall, out double gx, out double gy)
    {
        double h = tall * tile.At(u, v, spacing, out gx, out gy);
        gx *= tall; gy *= tall;
        double slope = Math.Sqrt(gx * gx + gy * gy), target = 0.0, whole = DmDet.Smooth((slope - 0.5) / 0.6);
        double wave = e.Couloir, ox = gx, oy = gy, side = tile.N * tile.Cell;
        for (int k = 0; k < Couloirs && whole > 0; k++)
        {
            double fade = 1 - DmDet.Smooth((spacing - 0.16 * wave) / (0.16 * wave));
            if (fade <= 0) break;
            double s = Math.Sqrt(ox * ox + oy * oy);
            if (s < 1e-6) break;
            double tx = -oy / s, ty = ox / s;
            Stripes(u, v, tx, ty, wave, side, 641 + 7 * k, out double c, out double sn);
            double now = target + (c - target) * whole, run = -e.CouloirSlope * fade * whole, turn = sn > 0 ? run : -run;
            h += fade * e.CouloirSlope * wave / 6.283185307179586 * now;
            gx += run * sn * tx; gy += run * sn * ty;
            ox += turn * tx; oy += turn * ty;
            target = now;
            whole *= Math.Abs(sn) * (2 - Math.Abs(sn));      // the smaller ones turn to the other side at a rib and in a gully: none there, or the ground jumps
            wave *= 0.5;
        }
        return h;
    }

    /// <summary>One size of gullies: (cos, sin) of stripes that run across (tx, ty), wave metres apart, their phase
    /// pinned to one point a cell so they turn with the slope. 1 on a rib, -1 in a gully. They join up over the side (m)
    /// of the square, as the relief does.</summary>
    private static void Stripes(double x, double y, double tx, double ty, double wave, double side, long seed, out double c, out double s)
    {
        double count = Math.Floor(side / (1.25 * wave) + 0.5), cell = side / count, qx = x / cell, qy = y / cell;
        double fx = Math.Floor(qx), fy = Math.Floor(qy), sc = 0, ss = 0, sw = 0;
        long n = (long)count, cx = (long)fx, cy = (long)fy;
        for (int j = -1; j <= 1; j++)
            for (int i = -1; i <= 1; i++)
            {
                long g = MountainNoiseCore.HashI(((cx + i) % n + n) % n, ((cy + j) % n + n) % n, 9, seed);
                double dx = qx - (fx + i + 0.15 + 0.7 * ((g & 4095) / 4095.0)), dy = qy - (fy + j + 0.15 + 0.7 * (((g >> 12) & 4095) / 4095.0));
                double w = 1 - (dx * dx + dy * dy) / (1.15 * 1.15);
                if (w <= 0) continue;
                w *= w * w;
                DmDet.SinCos((dx * tx + dy * ty) * cell * (6.283185307179586 / wave), out double sn, out double co);
                sc += w * co; ss += w * sn; sw += w;
            }
        if (sw <= 0) { c = 0; s = 0; return; }
        sc /= sw; ss /= sw;
        double l = Math.Sqrt(sc * sc + ss * ss), k = l < 0.5 ? 2.0 : 1.0 / l;
        c = sc * k; s = ss * k;
    }

    /// <summary>HeightAt for an Earth-like massif.</summary>
    private double EarthHeight(double px, double py, double pz, double spacing, double mask, out double facet)
    {
        facet = 0.5;
        double rise = DmDet.Smooth(mask);
        Flat(px, py, pz, out double x, out double y);
        double h = Carved(x, y, spacing, out double slope);
        // Turf and scree lie even: only what is too steep for them is bare rock, and breaks.
        double bare = _e.Break * (0.08 + 0.92 * DmDet.Smooth((slope - 0.62) / 0.40));
        if (bare > 0 && h > 120.0)
        {
            double d = Break(px, py, pz, h, slope, rise, spacing, out facet);
            if (d < 0) { double q = d / (3.0 + 57.0 * bare * bare); d /= Math.Sqrt(1.0 + q * q); }      // no pit in the turf beside the rock
            h += bare * d;
            facet = 0.5 + bare * (facet - 0.5);
        }
        h = (Math.Max(h, 0.0) + ValleyFloor) * rise;
        return Marshes == null ? h : Marshes.Rock(px, py, pz, h, spacing);
    }

    /// <summary>How much fallen rock lies over that point, 0 to 1: its slope is one that loose stones hold (7 to 43 degrees) and a
    /// wall stands over it, within 300 m. dm_earth.gdshader paints its scree by the same rule.</summary>
    public double Talus(double px, double py, double pz, double mask)
    {
        if (!_earth) return 0;
        double k = DmDet.Smooth(mask);
        Flat(px, py, pz, out double x, out double y);
        double u = _wx + _wc * x - _ws * y, v = _wy + _ws * x + _wc * y;
        Gullied(_e, _tile, u, v, 25.0, _tall, out double gx, out double gy);
        double s = Math.Sqrt(gx * gx + gy * gy), hold = DmDet.Smooth((k * s - 0.12) / 0.18) * (1 - DmDet.Smooth((k * s - 0.74) / 0.21));
        if (hold <= 0 || s < 1e-6) return 0;
        gx /= s; gy /= s;
        k *= _tall;
        double wall = 0, before = _tile.At(u, v, _tile.Cell, out _, out _), from = 0;
        for (int i = 0; i < 3; i++)
        {
            double to = i == 0 ? 60.0 : 150.0 * i, h = _tile.At(u + to * gx, v + to * gy, _tile.Cell, out _, out _);
            wall = Math.Max(wall, (h - before) / (to - from));
            before = h; from = to;
        }
        return hold * DmDet.Smooth((k * wall - 0.80) / 0.35);
    }

    /// <summary>How many limestone towers stand at that point, 0 to 1: most on the ridges and the tops, over the ground 260 m
    /// around, some on the plain, none on a steep side. Told by the relief alone, the same for every player and the server.</summary>
    public double Towers(double px, double py, double pz, double mask)
    {
        if (!_earth || !_e.Towers) return 0;
        double k = DmDet.Smooth(mask);
        if (k < 0.35) return 0;
        Flat(px, py, pz, out double x, out double y);
        double u = _wx + _wc * x - _ws * y, v = _wy + _ws * x + _wc * y, around = 0;
        double h = _tile.At(u, v, 100.0, out double gx, out double gy);
        for (int i = 0; i < 8; i++)
        {
            double a = (i & 1) == 0 ? 260.0 : 183.848, dx = i == 0 || i == 1 || i == 7 ? a : i == 2 || i == 6 ? 0 : -a;
            double dy = i == 1 || i == 2 || i == 3 ? a : i == 0 || i == 4 ? 0 : -a;
            around += 0.125 * _tile.At(u + dx, v + dy, 100.0, out _, out _);
        }
        k *= _tall;
        double slope = k * Math.Sqrt(gx * gx + gy * gy);
        // in chains that wind between valleys left to the forest, a kilometre and a half apart, thicker where the hills stand
        double chain = DmDet.Smooth((0.24 - Math.Abs(MountainNoiseCore.Snoise(x / 1600.0, y / 1600.0, 0.5, _seed + 71))) / 0.18);
        double hill = DmDet.Smooth((k * (h - around) - 3.0) / 21.0);
        return (0.008 + chain * (0.09 + 0.91 * hill)) * (1 - DmDet.Smooth((slope - 0.60) / 0.30));
    }

    private double EarthUnbroken(double px, double py, double pz)
    {
        Flat(px, py, pz, out double x, out double y);
        return Carved(x, y, 16.0, out _);
    }

    /// <summary>The point of the massif's plane (m) over a point of the sphere: Point's inverse.</summary>
    private void Flat(double px, double py, double pz, out double x, out double y)
    {
        double k = _radius / (px * _cx + py * _cy + pz * _cz);
        x = (px * _ex + py * _ey + pz * _ez) * k; y = (px * _nx + py * _ny + pz * _nz) * k;
    }
}
