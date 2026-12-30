using System;
using System.Collections.Concurrent;
using Godot;

/// <summary>
/// The dune fields of a body in C# — the twin of scenes/planet/dune_relief.gd: the same arithmetic in the
/// same order on IEEE doubles (integer-hash noise, polynomials, square roots; no trigonometry, no pow), so
/// Field equals DuneRelief.field bit for bit on every machine (test/unit/test_dune_relief.gd).
///
/// One per body, shared read-only by every TileFrameNative and by PlanetData: it also holds the mask tiles
/// (DuneRelief.build_mask, made by GDScript and registered with Put), one per export tile, and answers
/// Offset = mask × field in one call. NaN when the tile's mask is not registered yet: the caller then takes
/// the GDScript path, which builds and registers it.
/// </summary>
public partial class DuneFieldNative : RefCounted
{
    // DuneRelief constants.
    private const double Tan = 0.6008606190275604;
    private const double GateAllM = 380.0;
    private const double GateRippleM = 42.0;
    private const double PatchM = 96000.0;
    private const double PatchBlend = 0.0625;
    private const double PatchJitter = 0.8;
    private const double SupplyM = 40000.0;
    private const double LongM = 55000.0;
    private const double MeridianShare = 0.35;
    private const long Seed = 9200;
    private const int MaskN = 32;

    private long _exportNside = 1;
    private double _radius = 1.0;
    private double _finestSpacing;
    private readonly ConcurrentDictionary<long, float[]> _masks = new();

    public void Configure(long exportNside, double radius, double finestSpacing)
    {
        _exportNside = exportNside;
        _radius = radius;
        _finestSpacing = finestSpacing;
    }

    /// <summary>Registers export tile ipix's mask: (MaskN + 1)² weights, or one value for the whole tile.</summary>
    public void Put(long ipix, float[] mask)
    {
        _masks[ipix] = mask ?? Array.Empty<float>();
    }

    public bool Has(long ipix) => _masks.ContainsKey(ipix);

    public int Count() => _masks.Count;

    /// <summary>PlanetData._dune_offset: what the dunes add (m) at dir on a grid of pitch vtxSpacing; NaN
    /// when the mask of dir's export tile is not registered.</summary>
    public double Offset(Vector3 dir, double vtxSpacing) => OffsetD(dir.X, dir.Y, dir.Z, vtxSpacing);

    internal double OffsetD(double x, double y, double z, double vtxSpacing)
    {
        double eff = Math.Max(vtxSpacing, _finestSpacing);
        if (eff >= GateAllM)
            return 0.0;
        double w = WeightD(x, y, z);
        if (double.IsNaN(w))
            return double.NaN;
        if (w <= 0.0)
            return 0.0;
        return w * FieldD(x, y, z, _radius, eff);
    }

    /// <summary>PlanetData.dune_fine_offset: the dunes (m) at dir for a mesh finer than the terrain, of pitch
    /// <c>pitch</c> — the same surface as Offset, read between the terrain's vertices (the terrain's finest
    /// pitch is no floor here). NaN when the mask of dir's export tile is not registered.</summary>
    public double Fine(Vector3 dir, double pitch) => FineD(dir.X, dir.Y, dir.Z, pitch);

    internal double FineD(double x, double y, double z, double pitch)
    {
        if (pitch >= GateAllM)
            return 0.0;
        double w = WeightD(x, y, z);
        if (double.IsNaN(w))
            return double.NaN;
        if (w <= 0.0)
            return 0.0;
        return w * FieldD(x, y, z, _radius, pitch);
    }

    internal double Radius => _radius;
    internal double FinestSpacing => _finestSpacing;
    internal static double GateAll => GateAllM;

    /// <summary>The export tile a direction lies in.</summary>
    internal long TileOf(double x, double y, double z) => HealpixNative.Vec2PixNest(_exportNside, x, y, z);

    /// <summary>The mask's weight at a direction; NaN when its export tile's mask is not registered.</summary>
    internal double WeightD(double x, double y, double z)
    {
        long ipix = HealpixNative.Vec2PixNest(_exportNside, x, y, z);
        if (!_masks.TryGetValue(ipix, out var mask) || mask.Length == 0)
            return double.NaN;
        if (mask.Length == 1)
            return mask[0];
        long npface = _exportNside * _exportNside;
        int face = (int)(ipix / npface);
        HealpixNative.Nest2Xy(ipix % npface, out long tx, out long ty);
        HealpixNative.VecToFaceXY(x, y, z, face, _exportNside, out double fcx, out double fcy);
        return MaskAt(mask, Clamp01(fcx - (double)tx), Clamp01(fcy - (double)ty));
    }

    /// <summary>DuneRelief.field.</summary>
    public double Field(Vector3 dir, double radius, double eff) => FieldD(dir.X, dir.Y, dir.Z, radius, eff);

    /// <summary>DuneRelief.mask_at.</summary>
    public double Mask(float[] mask, double u, double v) => MaskAt(mask, u, v);

    private static double Clamp01(double x) => x < 0.0 ? 0.0 : (x > 1.0 ? 1.0 : x);

    private static double MaskAt(float[] mask, double u, double v)
    {
        if (mask.Length == 1)
            return mask[0];
        int n = MaskN + 1;
        double fx = u * (double)MaskN;
        double fy = v * (double)MaskN;
        int x0 = (int)Math.Floor(fx);
        int y0 = (int)Math.Floor(fy);
        if (x0 < 0) x0 = 0; else if (x0 > MaskN - 1) x0 = MaskN - 1;
        if (y0 < 0) y0 = 0; else if (y0 > MaskN - 1) y0 = MaskN - 1;
        double tx = fx - (double)x0;
        double ty = fy - (double)y0;
        double a = mask[y0 * n + x0];
        double b = mask[y0 * n + x0 + 1];
        double c = mask[(y0 + 1) * n + x0];
        double d = mask[(y0 + 1) * n + x0 + 1];
        return (a + (b - a) * tx) * (1.0 - ty) + (c + (d - c) * tx) * ty;
    }

    // ── Noise ────────────────────────────────────────────────────────────

    private static double Cell(long ix, long iy, long iz, long seed) => MountainNoiseCore.Cell(ix, iy, iz, seed);

    private static double Sstep(double a, double b, double x)
    {
        double t = (x - a) / (b - a);
        if (t < 0.0) t = 0.0; else if (t > 1.0) t = 1.0;
        return t * t * (3.0 - 2.0 * t);
    }

    private static double Vnoise2(double x, double y, long sz, long seed)
    {
        double fx = Math.Floor(x), fy = Math.Floor(y);
        long ix = (long)fx, iy = (long)fy;
        double tx = x - fx, ty = y - fy;
        tx = tx * tx * (3.0 - 2.0 * tx);
        ty = ty * ty * (3.0 - 2.0 * ty);
        double a = Cell(ix, iy, sz, seed);
        double b = Cell(ix + 1, iy, sz, seed);
        double c = Cell(ix, iy + 1, sz, seed);
        double d = Cell(ix + 1, iy + 1, sz, seed);
        return (a + (b - a) * tx) * (1.0 - ty) + (c + (d - c) * tx) * ty;
    }

    private static double Fbm(double x, double y, double scale, int octaves, long sz, long seed)
    {
        double s = 0.0, a = 1.0, n = 0.0, f = 1.0;
        for (int o = 0; o < octaves; o++)
        {
            s = s + a * Vnoise2(x / scale * f, y / scale * f, sz, seed + o * 7);
            n = n + a;
            a = a * 0.5;
            f = f * 2.0;
        }
        return s / n;
    }

    private static double Vnoise3(double x, double y, double z, long seed)
    {
        double fx = Math.Floor(x), fy = Math.Floor(y), fz = Math.Floor(z);
        long ix = (long)fx, iy = (long)fy, iz = (long)fz;
        double tx = x - fx, ty = y - fy, tz = z - fz;
        double wx = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0);
        double wy = ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0);
        double wz = tz * tz * tz * (tz * (tz * 6.0 - 15.0) + 10.0);
        double c000 = Cell(ix, iy, iz, seed);
        double c100 = Cell(ix + 1, iy, iz, seed);
        double c010 = Cell(ix, iy + 1, iz, seed);
        double c110 = Cell(ix + 1, iy + 1, iz, seed);
        double c001 = Cell(ix, iy, iz + 1, seed);
        double c101 = Cell(ix + 1, iy, iz + 1, seed);
        double c011 = Cell(ix, iy + 1, iz + 1, seed);
        double c111 = Cell(ix + 1, iy + 1, iz + 1, seed);
        double x00 = c000 + (c100 - c000) * wx;
        double x10 = c010 + (c110 - c010) * wx;
        double x01 = c001 + (c101 - c001) * wx;
        double x11 = c011 + (c111 - c011) * wx;
        double y0 = x00 + (x10 - x00) * wy;
        double y1 = x01 + (x11 - x01) * wy;
        return y0 + (y1 - y0) * wz;
    }

    // ── Recipes ──────────────────────────────────────────────────────────

    private static double Sheet(double x, double y, long sz, double eff)
    {
        double z = 3.5 * Fbm(x, y, 500.0, 3, sz, Seed + 6);
        if (eff >= GateRippleM)
            return z + 0.344;
        double ph = x / 85.0 + 2.0 * (Fbm(x, y, 600.0, 2, sz, Seed + 9) - 0.5);
        double t = ph - Math.Floor(ph);
        double prof;
        if (t < 0.7)
        {
            double a = t / 0.7;
            prof = a * Math.Sqrt(a);
        }
        else
        {
            prof = 1.0 - (t - 0.7) / 0.3;
        }
        return z + 1.6 * Fbm(x, y, 300.0, 2, sz, Seed + 10) * prof;
    }

    private static double TransversePhase(double x, double y, double lam, long sz, long seed)
        => x / lam + 2.6 * (Fbm(x, y, 1500.0, 3, sz, seed) - 0.5) + 1.1 * (Fbm(x, y, 520.0, 2, sz, seed + 3) - 0.5);

    private static double Transverse(double x, double y, double lam, double h0, long seed, long sz, out double low)
    {
        double p0 = TransversePhase(x, y, lam, sz, seed);
        double gx = (TransversePhase(x + 2.0, y, lam, sz, seed) - p0) / 2.0;
        double gy = (TransversePhase(x, y + 2.0, lam, sz, seed) - p0) / 2.0;
        double g = Math.Sqrt(gx * gx + gy * gy) * lam;
        if (g < 0.35)
            g = 0.35;
        double ph = p0 + 0.15 * (Fbm(x, y, 190.0, 2, sz, seed + 8) - 0.5);
        double kf = Math.Floor(ph);
        double t = ph - kf;
        double amp = 0.25 + 1.25 * Sstep(0.28, 0.72, Fbm(y + kf * 533.0, kf * 91.0 + x * 0.15, 420.0, 3, sz, seed + 5));
        double h = h0 * amp;
        double lw = h * g / (Tan * lam) * 1.25;
        if (lw < 0.08) lw = 0.08; else if (lw > 0.6) lw = 0.6;
        double tw = 1.0 - lw;
        double prof;
        if (t < tw)
        {
            double a = t / tw;
            prof = 0.6 * a * Math.Sqrt(a) + 0.4 * a * a;
        }
        else
        {
            prof = 1.0 - (t - tw) / lw;
        }
        double cap = 0.75 * Tan * lam / g * tw / 1.7;
        if (h > cap)
            h = cap;
        low = 1.0 - Sstep(0.04, 0.34, prof);
        return h * prof;
    }

    private static double Barchans(double x, double y, double dens, long sz)
    {
        double cellM = 330.0;
        long cx = (long)Math.Floor(x / cellM);
        long cy = (long)Math.Floor(y / cellM);
        double h = 0.0;
        for (int ox = 0; ox < 3; ox++)
        {
            for (int oy = 0; oy < 3; oy++)
            {
                long i = cx + ox - 1;
                long j = cy + oy - 1;
                if (Cell(i, j, sz, Seed + 23) >= dens)
                    continue;
                double r1 = Cell(i, j, sz, Seed + 20);
                double r2 = Cell(i, j, sz, Seed + 21);
                double r3 = Cell(i, j, sz, Seed + 22);
                double r5 = Cell(i, j, sz, Seed + 24);
                double px = ((double)i + 0.15 + 0.7 * r1) * cellM;
                double py = ((double)j + 0.15 + 0.7 * r2) * cellM;
                double hd = 7.0 + 26.0 * r3 * Math.Sqrt(r3);
                double w = (4.5 + 2.5 * r5) * hd + 20.0;
                double asym = 0.35 * (Cell(i, j, sz, Seed + 25) - 0.5);
                double u = x - px;
                double vn = (y - py) / w;
                double e = 1.0 - vn * vn;
                if (e <= 0.0)
                    continue;
                double hc = hd * e * (0.9 + 0.1 * e);
                double side = vn > 0.0 ? 1.0 : (vn < 0.0 ? -1.0 : 0.0);
                double uc = 0.85 * w * vn * vn * (1.0 + asym * side) - 0.25 * w;
                double v;
                if (u < uc)
                {
                    double s = (uc - u) / (5.2 * hc + 12.0);
                    if (s >= 1.0)
                        continue;
                    v = hc * (1.0 - s) * (1.0 - s) * (1.0 + 2.0 * s);
                }
                else
                {
                    v = hc - (u - uc) * Tan;
                }
                if (v > h)
                    h = v;
            }
        }
        return h;
    }

    private static double LongitudinalPhase(double x, double y, double lam, long sz)
        => y / lam + 1.5 * (Fbm(x, y, 3000.0, 2, sz, Seed + 30) - 0.5);

    /// <summary>How far (in spacings) the crest of dune kf stands off the middle of its strip at x: each has its own bends.</summary>
    private static double Meander(double x, double kf, long sz)
        => 0.36 * (Fbm(x + kf * 977.0, kf * 1300.0, 600.0, 2, sz, Seed + 32) - 0.5);

    private static double Longitudinal(double x, double y, long sz, out double low)
    {
        double lam = 620.0;
        double h0 = 55.0;
        double p0 = LongitudinalPhase(x, y, lam, sz);
        double kf = Math.Floor(p0);
        double turn = (Meander(x + 40.0, kf, sz) - Meander(x - 40.0, kf, sz)) / 80.0;
        double gx = (LongitudinalPhase(x + 2.0, y, lam, sz) - p0) / 2.0 - turn;
        double gy = (LongitudinalPhase(x, y + 2.0, lam, sz) - p0) / 2.0;
        double g = Math.Sqrt(gx * gx + gy * gy) * lam;
        if (g < 0.35)
            g = 0.35;
        double off = p0 - kf - 0.5 - Meander(x, kf, sz);
        double amp = 0.35 + 1.0 * Sstep(0.25, 0.75, Fbm(x + kf * 977.0, kf * 1300.0 + y * 0.1, 1100.0, 3, sz, Seed + 34));
        double h = h0 * amp;
        double half = 1.75 * h / Tan;
        // The strip's room on the side the crest leans to, and the wide flank's share of it.
        double halfMax = 0.32 * lam / g / 1.25;
        if (half > halfMax)
            half = halfMax;
        double hMax = half * Tan / 1.75;
        if (h > hMax)
            h = hMax;
        // The flank inside a bend is the steep one, from one side of the crest to the other along the dune.
        double bend = 4.0 * lam * turn;
        bend = bend / Math.Sqrt(1.0 + bend * bend);
        double side = off > 0.0 ? 1.0 + 0.25 * bend : 1.0 - 0.25 * bend;
        double q = 1.0 - Math.Abs(off) * lam / g / (half * side);
        low = 1.0 - Sstep(0.0, 0.3, q);
        if (q <= 0.0)
            return 0.0;
        return h * q * q * (2.0 - q);
    }

    private static double MegaPhase(double x, double y, long sz)
        => x / 1700.0 + 0.9 * (Fbm(x, y, 4000.0, 2, sz, Seed + 40) - 0.5) + 0.16 * (Fbm(x, y, 900.0, 2, sz, Seed + 44) - 0.5);

    /// <summary>Where a point stands on its mega dune: its height, 0..1 (prof), how much of the smaller dunes it carries (none on
    /// the crest nor on the slip face under it).</summary>
    private static double Mega(double x, double y, long sz, out double low)
    {
        double p0 = MegaPhase(x, y, sz);
        double gx = (MegaPhase(x + 4.0, y, sz) - p0) / 4.0;
        double gy = (MegaPhase(x, y + 4.0, sz) - p0) / 4.0;
        double g = Math.Sqrt(gx * gx + gy * gy) * 1700.0;
        if (g < 0.35)
            g = 0.35;
        double t = p0 - Math.Floor(p0);
        double hm = 150.0 * (0.6 + 0.7 * Fbm(x, y, 2500.0, 2, sz, Seed + 42));
        // The lee: a slip face near the angle of repose down a third of its width, then a foot that flattens out.
        double lw = 1.5 * hm * g / (0.92 * Tan * 1700.0);
        if (lw < 0.1) lw = 0.1; else if (lw > 0.42) lw = 0.42;
        double tw = 1.0 - lw;
        double prof, small;
        if (t < tw)
        {
            double a = t / tw;
            prof = a * a * (2.0 - a);
            small = 1.0 - Sstep(0.78, 0.97, a);
        }
        else
        {
            double b = (t - tw) / lw;
            prof = b < 1.0 / 3.0 ? 1.0 - 1.5 * b : 1.125 * (1.0 - b) * (1.0 - b);
            small = Sstep(0.6, 1.0, b);
        }
        double h = hm * prof;
        double between = 0.0;
        if (small > 0.0)
            h = h + small * Transverse(x, y, 260.0, 14.0, Seed + 50, sz, out between) * (0.35 + 0.65 * prof);
        double foot = 1.0 - Sstep(0.04, 0.3, prof);
        low = foot + (1.0 - foot) * 0.6 * between * small;
        return h;
    }

    // ── The field on the sphere ──────────────────────────────────────────

    private static double PatchHeight(double dx, double dy, double dz, double radius, double eff,
        double sx, double sy, double sz, long ix, long iy, long iz,
        double w0, double w1, double w2, double w3, double w4, double dens, out double low)
    {
        double sl = Math.Sqrt(sx * sx + sy * sy + sz * sz);
        double ux = sx / sl, uy = sy / sl, uz = sz / sl;
        double s = uy;
        if (s < -1.0) s = -1.0; else if (s > 1.0) s = 1.0;
        double c2 = 1.0 - s * s;
        double wx = 1.0, wy = 0.0, wz = 0.0;
        if (c2 >= 1e-9)
        {
            double c = Math.Sqrt(c2);
            double cos4 = 1.0 - 8.0 * s * s * c2;
            double sin4 = 4.0 * s * c * (1.0 - 2.0 * s * s);
            double m = MeridianShare * sin4;
            wx = (uz / c) * -cos4 - (-ux * s / c) * m;
            wy = -(c2 / c) * m;
            wz = (-ux / c) * -cos4 - (-uz * s / c) * m;
            double wl = Math.Sqrt(wx * wx + wy * wy + wz * wz);
            wx = wx / wl;
            wy = wy / wl;
            wz = wz / wl;
        }
        double yx = uy * wz - uz * wy;
        double yy = uz * wx - ux * wz;
        double yz = ux * wy - uy * wx;
        double qx = (dx - ux) * radius;
        double qy = (dy - uy) * radius;
        double qz = (dz - uz) * radius;
        double x = qx * wx + qy * wy + qz * wz + 20000.0 * Cell(ix, iy, iz, Seed + 13);
        double y = qx * yx + qy * yy + qz * yz + 20000.0 * Cell(ix, iy, iz, Seed + 14);
        long ps = MountainNoiseCore.HashI(ix, iy, iz, Seed + 15) & 0xFFFF;
        double hs = 0.0;
        if (w0 > 0.0 || w1 > 0.0 || w4 > 0.0)
            hs = Sheet(x, y, ps, eff);
        double h = 0.0;
        // How much of a hollow the point is: a sand sheet is neither one nor the other.
        low = w0 * SheetLow;
        if (w0 > 0.0)
            h = h + w0 * hs;
        if (w1 > 0.0)
        {
            double b = Barchans(x, y, dens, ps);
            low = low + w1 * 0.75 * (1.0 - Sstep(0.2, 3.0, b));
            h = h + w1 * (b + 0.6 * hs);
        }
        if (w2 > 0.0)
        {
            h = h + w2 * Transverse(x, y, 230.0, 22.0, Seed + 60, ps, out double t);
            low = low + w2 * t;
        }
        if (w3 > 0.0)
        {
            h = h + w3 * Mega(x, y, ps, out double t);
            low = low + w3 * t;
        }
        if (w4 > 0.0)
        {
            h = h * (1.0 - w4) + w4 * (Longitudinal(x, y, ps, out double t) + 0.5 * hs);
            low = low * (1.0 - w4) + w4 * t;
        }
        return h;
    }

    /// <summary>A sand sheet's share of a hollow (FieldL): where the ground's own patches are left alone.</summary>
    internal const double SheetLow = 0.4;

    internal static double FieldD(double dx, double dy, double dz, double radius, double eff)
        => FieldL(dx, dy, dz, radius, eff, out _);

    /// <summary>FieldD, and how much of a hollow between dunes the point is (0 on a flank or a crest, 1 at the bottom):
    /// what the ground's colour follows (DuneMeshNative).</summary>
    internal static double FieldL(double dx, double dy, double dz, double radius, double eff, out double low)
    {
        low = 0.0;
        if (eff >= GateAllM)
            return 0.0;
        // DuneRelief.recipe_weights
        double ks = radius / SupplyM;
        double sup = Sstep(0.15, 0.75, Vnoise3(dx * ks, dy * ks, dz * ks, Seed + 1));
        double kl = radius / LongM;
        double lng = Vnoise3(dx * kl, dy * kl, dz * kl, Seed + 2);
        double wa = Sstep(0.02, 0.08, sup);
        double wb = Sstep(0.45, 0.57, sup);
        double wc = Sstep(0.72, 0.84, sup);
        double dens = 0.25 + 0.75 * Sstep(0.2, 0.5, sup);
        double w0 = 1.0 - wa;
        double w1 = wa * (1.0 - wb);
        double w2 = wb * (1.0 - wc);
        double w3 = wc;
        double w4 = Sstep(0.62, 0.72, lng) * Sstep(0.20, 0.35, sup);

        double k = radius / PatchM;
        double px = dx * k, py = dy * k, pz = dz * k;
        long cx = (long)Math.Floor(px), cy = (long)Math.Floor(py), cz = (long)Math.Floor(pz);
        Span<double> sxs = stackalloc double[27];
        Span<double> sys = stackalloc double[27];
        Span<double> szs = stackalloc double[27];
        Span<double> ds = stackalloc double[27];
        double dmin = double.PositiveInfinity;
        int n = 0;
        for (int oz = 0; oz < 3; oz++)
        {
            for (int oy = 0; oy < 3; oy++)
            {
                for (int ox = 0; ox < 3; ox++)
                {
                    long ix = cx + ox - 1, iy = cy + oy - 1, iz = cz + oz - 1;
                    double jx = (double)ix + 0.1 + PatchJitter * Cell(ix, iy, iz, Seed + 10);
                    double jy = (double)iy + 0.1 + PatchJitter * Cell(ix, iy, iz, Seed + 11);
                    double jz = (double)iz + 0.1 + PatchJitter * Cell(ix, iy, iz, Seed + 12);
                    double ex = px - jx, ey = py - jy, ez = pz - jz;
                    double d = Math.Sqrt(ex * ex + ey * ey + ez * ez);
                    sxs[n] = jx;
                    sys[n] = jy;
                    szs[n] = jz;
                    ds[n] = d;
                    if (d < dmin)
                        dmin = d;
                    n++;
                }
            }
        }
        double total = 0.0, wsum = 0.0, lsum = 0.0;
        n = 0;
        for (int oz = 0; oz < 3; oz++)
        {
            for (int oy = 0; oy < 3; oy++)
            {
                for (int ox = 0; ox < 3; ox++)
                {
                    double u = 1.0 - (ds[n] - dmin) / PatchBlend;
                    if (u > 0.0)
                    {
                        double pw = u * u * (3.0 - 2.0 * u);
                        total = total + pw * PatchHeight(dx, dy, dz, radius, eff, sxs[n], sys[n], szs[n],
                            cx + ox - 1, cy + oy - 1, cz + oz - 1, w0, w1, w2, w3, w4, dens, out double lo);
                        wsum = wsum + pw;
                        lsum = lsum + pw * lo;
                    }
                    n++;
                }
            }
        }
        low = lsum / wsum;
        return total / wsum;
    }
}
