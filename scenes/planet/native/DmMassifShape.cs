using System;

// Pure C# (no Godot type): shared by the game and by the massif bench (runtime\pr_dm_outils\massif_banc).

/// <summary>
/// A Dying Mountain massif: a whole mountain block, not a crest along a line. Ridges branch out into spurs and
/// sub-spurs, with summits, passes and deep valleys between them; the block rises from its edge to its heart.
///
/// The relief is a function of the point of the planet alone (its position on the sphere, in metres): a massif
/// cut into pieces by the exporter's tiles, or meshed in two frames, gives the same height everywhere. Where
/// the massif stands is told by a mask in [0, 1] (its outline feathered inwards, MountainZoneNative.Envelope),
/// read by the caller: 0 outside, 1 in the heart.
///
/// The branching comes from a ridged multifractal on gradient noise: each octave is a field of sharp crests
/// (1 − |noise|) weighted by the octave above it, so small ridges grow only on the flanks of larger ones and
/// valleys stay open. Same rules as DmChainShape: integer-hash noise, + − × ÷, Floor and Sqrt in the hot path,
/// DmDet's polynomials; nothing depends on a neighbour, so the client's mesh, the server's collision and every
/// thread get the same value. Octaves too fine for the caller's spacing are faded, never dropped abruptly.
/// </summary>
internal sealed partial class DmMassifShape
{
    private const int Octaves = 9;

    private readonly double _height, _period, _radius;
    private readonly long _seed;
    // The plane's frame (unit centre, east, north): (x, y) metres in it -> a point of the sphere.
    private readonly double _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz;
    // Each octave reads the noise through its own rotation, so the lattice never lines the ridges up.
    private readonly double[] _rot = new double[9 * Octaves];

    /// <summary>height: the massif's highest summits above the ground (m). period: spacing (m) of its main ridges.
    /// seed: its own relief. radius: the planet's (m). centre, east, north: the plane the caller meshes in.</summary>
    public DmMassifShape(double height, double period, long seed, double radius,
                         double cx, double cy, double cz, double ex, double ey, double ez, double nx, double ny, double nz)
    {
        if (!double.IsFinite(height) || height <= 0) throw new ArgumentOutOfRangeException(nameof(height));
        if (!double.IsFinite(period) || period < 200) throw new ArgumentOutOfRangeException(nameof(period));
        _height = height; _period = period; _radius = radius;
        _seed = seed & 0x7FFFFFFFL;
        _cx = cx; _cy = cy; _cz = cz; _ex = ex; _ey = ey; _ez = ez; _nx = nx; _ny = ny; _nz = nz;
        for (int k = 0; k < Octaves; k++)
        {
            // Rotation about a hashed axis by a hashed angle (Rodrigues), from polynomials only.
            double a = MountainNoiseCore.Cell(k, 1, 3, _seed) * 2 - 1, b = MountainNoiseCore.Cell(k, 2, 3, _seed) * 2 - 1;
            double c = MountainNoiseCore.Cell(k, 3, 3, _seed) * 2 - 1;
            double l = Math.Sqrt(a * a + b * b + c * c);
            if (l < 1e-6) { a = 0.577; b = 0.577; c = 0.577; l = Math.Sqrt(a * a + b * b + c * c); }
            a /= l; b /= l; c /= l;
            DmDet.SinCos(0.9 + 2.0 * MountainNoiseCore.Cell(k, 4, 3, _seed), out double s, out double co);
            double t = 1 - co;
            int o = 9 * k;
            _rot[o] = co + a * a * t; _rot[o + 1] = a * b * t - c * s; _rot[o + 2] = a * c * t + b * s;
            _rot[o + 3] = b * a * t + c * s; _rot[o + 4] = co + b * b * t; _rot[o + 5] = b * c * t - a * s;
            _rot[o + 6] = c * a * t - b * s; _rot[o + 7] = c * b * t + a * s; _rot[o + 8] = co + c * c * t;
        }
        SetJoints();
    }

    // Twelve cube-edge gradients (and four repeats), Perlin's improved noise.
    private static readonly double[] GX = { 1, -1, 1, -1, 1, -1, 1, -1, 0, 0, 0, 0, 1, -1, 0, 0 };
    private static readonly double[] GY = { 1, 1, -1, -1, 0, 0, 0, 0, 1, -1, 1, -1, 1, 1, -1, -1 };
    private static readonly double[] GZ = { 0, 0, 0, 0, 1, 1, -1, -1, 1, 1, -1, -1, 0, 0, 1, -1 };

    // The gradients at the eight corners of the cells read last, on each thread, like MountainNoiseCore.Vnoise's hashes.
    private const int KeptGradients = 256;

    private struct Gradients
    {
        public long Seed, X, Y, Z;
        public byte A, B, C, D, E, F, G, H;
        public bool Read;
    }

    [ThreadStatic] private static Gradients[] _gradients;

    private static byte Pick(long i, long j, long k, long seed) => (byte)(MountainNoiseCore.HashI(i, j, k, seed) & 15);

    private static double Grad(byte g, double dx, double dy, double dz) => GX[g] * dx + GY[g] * dy + GZ[g] * dz;

    /// <summary>3-D gradient noise, about [-1, 1]: its zero surfaces are thin, so 1 − |g| draws sharp crests.</summary>
    private static double Gnoise(double x, double y, double z, long seed)
    {
        double fx = Math.Floor(x), fy = Math.Floor(y), fz = Math.Floor(z);
        long ix = (long)fx, iy = (long)fy, iz = (long)fz;
        double tx = x - fx, ty = y - fy, tz = z - fz;
        double wx = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0);
        double wy = ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0);
        double wz = tz * tz * tz * (tz * (tz * 6.0 - 15.0) + 10.0);
        ref Gradients g = ref (_gradients ??= new Gradients[KeptGradients])[(int)((ix * 73 + iy * 19 + iz * 7 + seed * 37) & (KeptGradients - 1))];
        if (!g.Read || g.X != ix || g.Y != iy || g.Z != iz || g.Seed != seed)
        {
            g.Read = true; g.X = ix; g.Y = iy; g.Z = iz; g.Seed = seed;
            g.A = Pick(ix, iy, iz, seed); g.B = Pick(ix + 1, iy, iz, seed);
            g.C = Pick(ix, iy + 1, iz, seed); g.D = Pick(ix + 1, iy + 1, iz, seed);
            g.E = Pick(ix, iy, iz + 1, seed); g.F = Pick(ix + 1, iy, iz + 1, seed);
            g.G = Pick(ix, iy + 1, iz + 1, seed); g.H = Pick(ix + 1, iy + 1, iz + 1, seed);
        }
        double n000 = Grad(g.A, tx, ty, tz), n100 = Grad(g.B, tx - 1, ty, tz);
        double n010 = Grad(g.C, tx, ty - 1, tz), n110 = Grad(g.D, tx - 1, ty - 1, tz);
        double n001 = Grad(g.E, tx, ty, tz - 1), n101 = Grad(g.F, tx - 1, ty, tz - 1);
        double n011 = Grad(g.G, tx, ty - 1, tz - 1), n111 = Grad(g.H, tx - 1, ty - 1, tz - 1);
        double x00 = n000 + (n100 - n000) * wx, x10 = n010 + (n110 - n010) * wx;
        double x01 = n001 + (n101 - n001) * wx, x11 = n011 + (n111 - n011) * wx;
        double y0 = x00 + (x10 - x00) * wy, y1 = x01 + (x11 - x01) * wy;
        return y0 + (y1 - y0) * wz;
    }

    /// <summary>Value noise in [-1, 1] of one period (m) at a point of the sphere, faded where the grid is too coarse.</summary>
    private double N(double px, double py, double pz, double period, int k, double spacing)
    {
        double w = 1 - DmDet.Smooth((spacing - 0.25 * period) / (0.25 * period));
        if (w <= 0) return 0.0;
        return w * (MountainNoiseCore.Vnoise(px / period + 0.31 * k, py / period, pz / period, _seed + 101 * k) * 2.0 - 1.0);
    }

    /// <summary>The point of the sphere (m, planet frame) under (x, y) of the plane.</summary>
    public void Point(double x, double y, out double px, out double py, out double pz)
    {
        double dx = _cx + (_ex * x + _nx * y) / _radius, dy = _cy + (_ey * x + _ny * y) / _radius,
               dz = _cz + (_ez * x + _nz * y) / _radius;
        double s = _radius / Math.Sqrt(dx * dx + dy * dy + dz * dz);
        px = dx * s; py = dy * s; pz = dz * s;
    }

    /// <summary>Height (m) above the ground at (x east, y north) of the plane, for mask [param mask] (0 outside the
    /// massif, 1 in its heart) and grid [param spacing] (m).</summary>
    public double Height(double x, double y, double spacing, double mask)
    {
        if (mask <= 0.0) return 0.0;
        Point(x, y, out double px, out double py, out double pz);
        return HeightAt(px, py, pz, spacing, mask);
    }

    /// <summary>Height (m) at a point of the sphere (m, planet frame): the same whatever the plane.</summary>
    public double HeightAt(double px, double py, double pz, double spacing, double mask)
        => HeightAt(px, py, pz, spacing, mask, out _);

    /// <summary>The same height, and which broken block the point is on: facet in [0, 1], one number a block (for the
    /// rock's drawing, DmMassifLook).</summary>
    public double HeightAt(double px, double py, double pz, double spacing, double mask, out double facet)
    {
        facet = 0.5;
        if (mask <= 0.0) return 0.0;
        if (_earth) return EarthHeight(px, py, pz, spacing, mask, out facet);
        double rise = DmDet.Smooth(mask);
        double h = Base(px, py, pz, spacing, rise, out double u, out double v, out double w);

        // Buttresses, ribs and needles (13/12, Hugo : « de vrais contreforts et piliers de 100 a 400 m ») carved in the
        // relief itself, so they wear the massif's rock and face down its slopes everywhere.
        double slope = 0.0;
        if (spacing <= ButtressMaxSpacing && h > 120.0)
            h += Buttresses(px, py, pz, h, rise, spacing, out slope);

        // Rock: broken along its joints into faces, blocks and flakes (DmMassifBreak.cs). The soft joints and beds it
        // replaces only remain as a trace: alone they hung on the walls like a pleated curtain.
        double rock = DmDet.Clamp01(h / 120.0);
        if (rock > 0)
        {
            if (slope > 0.0)
                h += Break(px, py, pz, h, slope, rise, spacing, out facet);
            double joint = N(u + 0.32 * v, 0.24 * v, w, 32, 12, spacing);
            double cut = N(u + 0.32 * v, 0.25 * v, w, 13, 13, spacing);
            double rough = N(px, py, pz, 6, 14, spacing);
            h += rock * (3 * joint + 1.5 * cut + 1.2 * rough);
            double phase = h + 0.31 * u - 0.17 * v + 0.11 * w + 45 * N(u, v, w, 355, 16, spacing);
            h += rock * (Bed(phase, 102, 1.6, spacing) + Bed(phase, 43, 0.6, spacing));
        }
        // Scree at the foot of the slopes: lumpy, gentle.
        // Not on the outer band of the feather: there the mesh must stay under the plain (no patches of rock poking
        // through the ground where the massif has not risen yet).
        double low = 1.0 - DmDet.Smooth(h / (0.18 * _height));
        double band = DmDet.Smooth((mask - 0.15) / 0.3);
        h += low * rise * band * (10 * N(px, py, pz, 112, 17, spacing) + 4 * N(px, py, pz, 38, 18, spacing));
        if (h < 0) h = 0;
        return h * rise;
    }

    /// <summary>The massif's relief before its buttresses and its rock texture (m), and the warped point (u, v, w).</summary>
    private double Base(double px, double py, double pz, double spacing, double rise, out double u, out double v, out double w)
    {
        double p = _period;

        // Warp: the ridges bend and wander instead of running straight.
        double wu = 0.42 * p * N(px, py, pz, 2.3 * p, 1, spacing) + 0.14 * p * N(px, py, pz, 0.71 * p, 2, spacing);
        double wv = 0.42 * p * N(px, py, pz, 2.3 * p, 3, spacing) + 0.14 * p * N(px, py, pz, 0.71 * p, 4, spacing);
        double ww = 0.42 * p * N(px, py, pz, 2.3 * p, 5, spacing) + 0.14 * p * N(px, py, pz, 0.71 * p, 6, spacing);
        u = px + wu; v = py + wv; w = pz + ww;

        // Ridged multifractal: sharp crests, each octave growing on the flanks of the one above.
        double sum = 0.0, norm = 0.0, amp = 1.0, weight = 1.0, period = 0.8 * p, valley = 1.0;
        for (int k = 0; k < Octaves; k++)
        {
            double fade = 1 - DmDet.Smooth((spacing - 0.25 * period) / (0.25 * period));
            if (fade <= 0) break;
            int o = 9 * k;
            // Shift by whole lattice cells (exact): the coordinates stay small enough for the hash.
            double ru = (_rot[o] * u + _rot[o + 1] * v + _rot[o + 2] * w) / period;
            double rv = (_rot[o + 3] * u + _rot[o + 4] * v + _rot[o + 5] * w) / period;
            double rw = (_rot[o + 6] * u + _rot[o + 7] * v + _rot[o + 8] * w) / period;
            double r = 1.0 - Math.Abs(Gnoise(ru, rv, rw, _seed + 977 * k));
            r *= r * (0.55 + 0.45 * r);                                  // knife-edged crests
            double s = r * weight;
            sum += fade * amp * s;
            norm += amp;
            if (k == 0) valley = r;
            weight = DmDet.Clamp01(s * 2.6);
            amp *= k < 1 ? 0.55 : 0.5;
            period *= 0.5;
        }
        double ridges = sum / norm;

        // Uplift: the sub-ranges of the block, broad swells a few main-ridge spacings across (not ridged: a ridged
        // octave this coarse draws closed rings on the sphere, like crater rims). Higher towards the heart too.
        double up = 0.62 * MountainNoiseCore.Vnoise(u / (2.4 * p), v / (2.4 * p), w / (2.4 * p), _seed + 31)
                  + 0.38 * MountainNoiseCore.Vnoise(u / (1.1 * p), v / (1.1 * p), w / (1.1 * p), _seed + 37);
        double range = 0.18 + 0.82 * DmDet.Smooth((up - 0.22) / 0.56);
        double lift = (0.30 + 0.70 * Math.Sqrt(rise)) * range;
        // Bounded: the summits never pass the record's height, whatever the seed.
        // (a soft knee, never a cut: no flat top).
        double x = Math.Clamp((ridges - 0.12) / 0.62, 0.0, 2.0), xp = DmDet.Pow(x, 1.5);
        double h = _height * lift * xp / (1.0 + 0.35 * xp);
        // Valleys: open floors where the first octave falls away (not V notches all the way down).
        h *= 0.35 + 0.65 * DmDet.Smooth((valley - 0.05) / 0.45);

        return h;
    }

    // Buttresses are carved only where the grid can hold them (m): coarser tiles keep the plain relief.
    private const double ButtressMaxSpacing = 64.0;
    // Gradient step of the relief the buttresses follow (m).
    private const double SlopeStep = 70.0;

    /// <summary>Height (m) the buttresses add at a point of relief height [param h]: ribs running down the steep faces,
    /// broken into spurs, and needles on the high crests. Faded in with the grid so tiles of two pitches agree.
    /// slope: the smooth relief's own there (0 where the grid is too coarse for buttresses).</summary>
    private double Buttresses(double px, double py, double pz, double h, double rise, double spacing, out double slope)
    {
        slope = 0.0;
        double fadeIn = 1.0 - DmDet.Smooth((spacing - 0.5 * ButtressMaxSpacing) / (0.5 * ButtressMaxSpacing));
        if (fadeIn <= 0.0) return 0.0;
        // The tangent plane at the point: east (Y x p) and north.
        double l = Math.Sqrt(px * px + py * py + pz * pz);
        double ux = px / l, uy = py / l, uz = pz / l;
        double ex = uz, ey = 0.0, ez = -ux, el = Math.Sqrt(ex * ex + ez * ez);
        if (el < 1e-9) { ex = 1.0; ez = 0.0; el = 1.0; }
        ex /= el; ez /= el;
        double nx = uy * ez - uz * ey, ny = uz * ex - ux * ez, nz = ux * ey - uy * ex;
        // The slope of the coarse relief (the same coarse grid on every tile: the buttresses do not shift with the LOD).
        double cs = Math.Max(spacing, 48.0);
        double h0 = Base(px, py, pz, cs, rise, out _, out _, out _);
        double hE = Base(px + ex * SlopeStep, py + ey * SlopeStep, pz + ez * SlopeStep, cs, rise, out _, out _, out _);
        double hN = Base(px + nx * SlopeStep, py + ny * SlopeStep, pz + nz * SlopeStep, cs, rise, out _, out _, out _);
        double ge = (hE - h0) / SlopeStep, gn = (hN - h0) / SlopeStep;
        slope = Math.Sqrt(ge * ge + gn * gn);
        double steep = DmDet.Smooth((slope - 0.45) / 0.7);
        double add = 0.0;
        if (steep > 0.0)
        {
            // Across the slope (along the contour) and down it, in metres.
            double tx = (-gn * ex + ge * nx) / slope, ty = (-gn * ey + ge * ny) / slope, tz = (-gn * ez + ge * nz) / slope;
            double dx = -(ge * ex + gn * nx) / slope, dy = -(ge * ey + gn * ny) / slope, dz = -(ge * ez + gn * nz) / slope;
            double across = px * tx + py * ty + pz * tz, down = px * dx + py * dy + pz * dz;
            across += 60.0 * N(px, py, pz, 520, 31, spacing);
            // Two families of ribs, 210 m and 90 m apart: sharp crests (buttresses) and the gullies between them.
            double r1 = 1.0 - Math.Abs(2.0 * MountainNoiseCore.Vnoise(across / 210.0, 0.5, 0.5, _seed + 41) - 1.0);
            double r2 = 1.0 - Math.Abs(2.0 * MountainNoiseCore.Vnoise(across / 90.0, 3.5, 0.5, _seed + 43) - 1.0);
            double rib = 0.72 * r1 * r1 * r1 + 0.28 * r2 * r2;
            // Broken along the slope into spurs a few hundred metres long.
            double spur = DmDet.Smooth((MountainNoiseCore.Vnoise(across / 260.0, down / 420.0, 7.5, _seed + 47) - 0.28) / 0.4);
            double amp = Math.Min(0.16 * h, 260.0) * steep;
            add += amp * (rib * (0.55 + 0.45 * spur) - 0.38);
        }
        // Needles and pillars on the high crests: tall, narrow, one in a few cells of 320 m.
        double hi = DmDet.Smooth((h - 0.5 * _height) / (0.3 * _height)) * DmDet.Smooth((slope - 0.3) / 0.6);
        if (hi > 0.0)
        {
            const double Cell = 320.0;
            double fx = Math.Floor(px / Cell), fy = Math.Floor(py / Cell), fz = Math.Floor(pz / Cell);
            double best = 0.0;
            for (int a = -1; a <= 1; a++)
                for (int b = -1; b <= 1; b++)
                    for (int c = -1; c <= 1; c++)
                    {
                        long ix = (long)fx + a, iy = (long)fy + b, iz = (long)fz + c;
                        if (MountainNoiseCore.Cell(ix, iy, iz, _seed + 53) > 0.3) continue;   // one cell in three
                        double cx = (ix + MountainNoiseCore.Cell(ix, iy, iz, _seed + 57)) * Cell;
                        double cy = (iy + MountainNoiseCore.Cell(ix, iy, iz, _seed + 59)) * Cell;
                        double cz = (iz + MountainNoiseCore.Cell(ix, iy, iz, _seed + 61)) * Cell;
                        double ddx = px - cx, ddy = py - cy, ddz = pz - cz;
                        double dd = Math.Sqrt(ddx * ddx + ddy * ddy + ddz * ddz);
                        double radius = 45.0 + 70.0 * MountainNoiseCore.Cell(ix, iy, iz, _seed + 63);
                        if (dd >= radius) continue;
                        double tall = 90.0 + 170.0 * MountainNoiseCore.Cell(ix, iy, iz, _seed + 67);
                        double q = 1.0 - dd / radius;
                        best = Math.Max(best, tall * q * Math.Sqrt(q));
                    }
            add += hi * best;
        }
        return add * fadeIn;
    }

    /// <summary>atan(t) without libm (rational fit): only rounds the rock beds.</summary>
    private static double Atan(double t)
    {
        double a = t < 0 ? -t : t;
        double r = a <= 1 ? a / (1 + 0.28 * a * a) : 1.5707963267948966 - a / (a * a + 0.28);
        return t < 0 ? -r : r;
    }

    private static double Bed(double phase, double period, double amp, double spacing)
    {
        if (spacing > 0.25 * period) return 0.0;
        DmDet.SinCos(phase * (6.283185307179586 / period), out double sn, out _);
        return amp * Atan(2.2 * sn);
    }
}

/// <summary>A massif seen through one tile's mask: the mask on a (n × n) grid of pitch [p] from (x0, y0), read
/// bilinearly (the layout of DmFineMesh's ground grid, so two neighbours agree along their edge).</summary>
internal sealed class DmMaskedMassif : IDmFacetHeight
{
    private readonly DmMassifShape _shape;
    private readonly double[] _mask;
    private readonly int _n;
    private readonly double _x0, _y0, _p;

    public DmMaskedMassif(DmMassifShape shape, double[] mask, int n, double x0, double y0, double pitch)
    { _shape = shape; _mask = mask; _n = n; _x0 = x0; _y0 = y0; _p = pitch; }

    public double Reach => double.MaxValue;

    public double Mask(double x, double y)
    {
        double fx = Math.Clamp((x - _x0) / _p, 0, _n - 1.000001), fy = Math.Clamp((y - _y0) / _p, 0, _n - 1.000001);
        int ix = (int)fx, iy = (int)fy; double tx = fx - ix, ty = fy - iy;
        double a = _mask[iy * _n + ix], b = _mask[iy * _n + ix + 1], c = _mask[(iy + 1) * _n + ix], d = _mask[(iy + 1) * _n + ix + 1];
        double lo = a + (b - a) * tx, hi = c + (d - c) * tx;
        return lo + (hi - lo) * ty;
    }

    public double Height(double x, double y, double spacing) => Height(x, y, spacing, out _);

    /// <summary>Height and the broken block the point is on (DmMassifShape.HeightAt).</summary>
    public double Height(double x, double y, double spacing, out double facet)
    {
        _shape.Point(x, y, out double px, out double py, out double pz);
        return _shape.HeightAt(px, py, pz, spacing, Mask(x, y), out facet);
    }
}
