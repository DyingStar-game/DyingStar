using System;
using Godot;

/// <summary>
/// The shore profile of a body that opts in (PlanetData.shore_profile, ShoreProfile): the C# twin of
/// PlanetData._shore_offset and ShoreProfile.offset — the same arithmetic in the same order, so Sample stays equal
/// to the GDScript sampler bit for bit (test_shore_profile.gd). Off (SetShore never called, or with an empty table)
/// on every other body: Sample then runs exactly what it ran before.
/// </summary>
public partial class TileFrameNative
{
    // ShoreProfile.K_*.
    private const int KM = 0, KBeff = 1, KQ = 2, KKb = 3, KA = 4, KX0 = 5, KC0 = 6, KDc = 7, KKd = 8, KWl = 9,
        KWs = 10, KS0 = 11, KS1 = 12, KGmin = 13, KHi = 14, KLo = 15, KProbe = 16, KDune = 17, KBand = 18,
        KTop = 19, KN = 20;

    private bool _shoreOn;
    private double[] _shoreK = Array.Empty<double>();
    private double _shoreSea;

    /// <summary>The body's shore profile (ShoreProfile.make) and its still water level (m); empty k = off.</summary>
    public void SetShore(double[] k, double seaLevel)
    {
        _shoreK = k ?? Array.Empty<double>();
        _shoreOn = _shoreK.Length >= KN;
        _shoreSea = seaLevel;
    }

    /// <summary>PlanetData._shore_offset at dir over the exported height h; NaN when a probe's tile is not here.</summary>
    private double Shore(Vector3 dir, double h, long ns)
    {
        double z = h - _shoreSea;
        double[] k = _shoreK;
        if (z <= k[KLo] || z >= k[KTop])
            return 0.0;
        double g = ShoreSlope(dir, ns);
        if (double.IsNaN(g))
            return g;
        double beach = ShoreOffset(z, g, k);
        return k[KDune] > 0.0 ? beach + ShoreDunes(dir.X * _radius, dir.Y * _radius, dir.Z * _radius, z, g, k) : beach;
    }

    /// <summary>PlanetData._shore_slope: the exported slope (tan) at dir, infinite at the poles; NaN when a probe's tile is
    /// not here.</summary>
    private double ShoreSlope(Vector3 dir, long ns)
    {
        double[] k = _shoreK;
        // ShoreProfile.probes
        double dx = dir.X, dy = dir.Y, dz = dir.Z;
        double n = Math.Sqrt(dx * dx + dz * dz);
        if (n < 1e-6)
            return double.PositiveInfinity;
        double t = k[KProbe] / _radius;
        double ex = dz / n;
        double ez = -dx / n;
        double nx = -dx * dy / n;
        double nz = -dy * dz / n;
        double hE = Probe(dx + ex * t, dy, dz + ez * t, ns);
        double hW = Probe(dx - ex * t, dy, dz - ez * t, ns);
        double hN = Probe(dx + nx * t, dy + n * t, dz + nz * t, ns);
        double hS = Probe(dx - nx * t, dy - n * t, dz - nz * t, ns);
        if (double.IsNaN(hE) || double.IsNaN(hW) || double.IsNaN(hN) || double.IsNaN(hS))
            return double.NaN;
        // ShoreProfile.slope_of
        double gx = (hE - hW) / (2.0 * k[KProbe]);
        double gy = (hN - hS) / (2.0 * k[KProbe]);
        return Math.Sqrt(gx * gx + gy * gy);
    }

    /// <summary>The signed distance to the shoreline (m, positive inland) at dir, level ns: PlanetData.shore_at(dir).y.
    /// Infinite without a shore profile, NaN when a tile is not here (the GDScript answers and registers it).</summary>
    public double ShoreDistance(Vector3 dir, long ns)
    {
        if (!_shoreOn)
            return double.PositiveInfinity;
        double h = Base(dir, HealpixNative.Vec2PixNest(ns, dir.X, dir.Y, dir.Z), ns);
        if (double.IsNaN(h))
            return h;
        double g = ShoreSlope(dir, ns);
        return double.IsNaN(g) ? g : (h - _shoreSea) / Math.Max(g, _shoreK[KGmin]);
    }

    /// <summary>ShoreProfile.dunes.</summary>
    private static double ShoreDunes(double px, double py, double pz, double z, double g, double[] k)
    {
        if (k[KDune] <= 0.0 || z <= 0.0 || z >= k[KTop])
            return 0.0;
        double band = k[KBand];
        double x = z / Math.Max(g, k[KGmin]);
        if (x <= 50.0 || x >= band)
            return 0.0;
        double w = (1.0 - Step(k[KS0], k[KS1], g)) * Step(0.0010, 0.0025, g);
        if (w <= 0.0)
            return 0.0;
        double a = 0.55 + 0.45 * Step(0.30, 0.62, Noise(px, py, pz, 4200.0, 701));
        double x2 = x + 110.0 * (Noise(px, py, pz, 640.0, 702) - 0.5) + 34.0 * (Noise(px, py, pz, 170.0, 703) - 0.5);
        double u = x2 - 122.0;
        double t = u < 0.0 ? 1.0 + u / 54.0 : 1.0 - u / 30.0;
        double fore = 0.0;
        if (t > 0.0)
            fore = t * t * (3.0 - 2.0 * t) * (0.30 + 0.45 * Noise(px, py, pz, 260.0, 704))
                * (0.10 + 0.90 * Step(0.20, 0.44, Noise(px, py, pz, 230.0, 705)));
        double fade = 1.0 - Step(0.6 * band, band, x);
        double env = Step(170.0, 270.0, x) * fade;
        double ridge = 0.0;
        if (env > 0.0)
        {
            double ph = x2 / 138.0 + 3.0 * (Noise(px, py, pz, 360.0, 706) - 0.5);
            double s = ph - Math.Floor(ph);
            double q = s < 0.72 ? s / 0.72 : 1.0 - (s - 0.72) / 0.28;
            ridge = q * q * (3.0 - 2.0 * q) * (0.10 + 1.10 * Noise(px, py, pz, 230.0, 707))
                * (0.40 + 0.60 * Step(0.26, 0.60, Noise(px, py, pz, 190.0, 708))) * env;
        }
        double low = (0.16 * Noise(px, py, pz, 88.0, 709) + 0.05 * Noise(px, py, pz, 41.0, 710)) * Step(70.0, 150.0, x) * fade;
        return k[KDune] * a * w * (fore + ridge + low) * Step(50.0, 70.0, x);
    }

    /// <summary>ShoreProfile._n.</summary>
    private static double Noise(double px, double py, double pz, double m, long seed)
        => MountainNoiseCore.Vnoise(px / m, py / m, pz / m, seed);

    /// <summary>The exported height at the probe direction (x, y, z) normalised (ShoreProfile._unit), its own tile.</summary>
    private double Probe(double x, double y, double z, long ns)
    {
        double l = Math.Sqrt(x * x + y * y + z * z);
        var p = new Vector3(x / l, y / l, z / l);
        return Base(p, HealpixNative.Vec2PixNest(ns, p.X, p.Y, p.Z), ns);
    }

    /// <summary>ShoreProfile.offset.</summary>
    private static double ShoreOffset(double z, double g, double[] k)
    {
        if (z <= k[KLo] || z >= k[KHi])
            return 0.0;
        double w = 1.0 - Step(k[KS0], k[KS1], g);
        if (w <= 0.0)
            return 0.0;
        double gg = Math.Max(g, k[KGmin]);
        if (z >= 0.0)
        {
            double xl = z / gg;
            double p = SMin(k[KM] * xl, k[KBeff] - k[KQ] * xl, k[KKb]);
            double up = p - z;
            if (up <= 0.0)
                return 0.0;
            return up * w * (1.0 - Step(0.7 * k[KWl], k[KWl], xl));
        }
        double xs = -z / gg;
        double dean = k[KA] * (Pow23(xs + k[KX0]) - k[KC0]);
        double down = SMin(dean, k[KDc], k[KKd]) + z;
        if (down <= 0.0)
            return 0.0;
        return -down * w * (1.0 - Step(0.7 * k[KWs], k[KWs], xs));
    }

    /// <summary>ShoreProfile.pow23: v^(2/3) by Newton's cube root, no Math.Pow (its last bit is not the engine's).</summary>
    private static double Pow23(double v)
    {
        double y = Math.Sqrt(Math.Sqrt(v));
        for (int i = 0; i < 8; i++)
            y = (2.0 * y + v / (y * y)) / 3.0;
        return y * y;
    }

    /// <summary>ShoreProfile._step.</summary>
    private static double Step(double a, double b, double x)
    {
        double s = (x - a) / (b - a);
        s = s < 0.0 ? 0.0 : (s > 1.0 ? 1.0 : s);
        return s * s * (3.0 - 2.0 * s);
    }

    /// <summary>ShoreProfile._smin.</summary>
    private static double SMin(double a, double b, double kk)
    {
        double h = Math.Max(kk - Math.Abs(a - b), 0.0) / kk;
        return Math.Min(a, b) - h * h * kk * 0.25;
    }
}
