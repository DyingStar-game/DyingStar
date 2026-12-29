using System;
using System.Collections.Generic;

// Pure C# (no Godot type), like DmMassifShape: the crystal bench reads it too (runtime\montagne_corindon\banc).

/// <summary>
/// A massif standing on a corundum plateau: the plateau's own rock, thrust up. Not a sheet of relief but a pile of solid
/// crystals, each a convex prism of six walls about an axis that leans, ended by the mineral's own faces (a flat one across
/// the axis, others at 57.6 degrees from it) and worn along its edges. Four sizes: giants that make the peaks, with their
/// smaller neighbours grown against them, great blocks like the plateau's, blocks, and splinters. Where two of them meet,
/// one goes into the other: nothing is ever cut.
///
/// Each crystal is a function of its own cell of the massif's plane alone (its seat: the smooth relief, the mask at its
/// middle): the client's mesh, the server's collision and a height read at one point see the same ones. + − × ÷, Floor,
/// Sqrt and DmDet's polynomials only.
/// </summary>
internal sealed partial class DmMassifShape
{
    /// <summary>What the crystals stand on at a point of the plane, given by the caller.</summary>
    public struct Soil
    {
        public double Mask;     // the massif's, in [0, 1]; 0 where none stands
        public double Share;    // how many of them: 1 on the corundum, then fewer and smaller, piercing the usual rock around it
        public double Rock;     // how much of the ground is the usual rock's relief, 0: the ground between the crystals alone (Sheet)
    }

    public delegate Soil SoilAt(double x, double y);

    /// <summary>One crystal: half-spaces n·p ≤ d about its seat (X, Y, Z: metres in the plane, height over the ground).</summary>
    public sealed class Crystal
    {
        public int Size;                    // 0 giant … 3 splinter
        public double X, Y, Z;              // its seat
        public double Reach, Foot, Tip;     // horizontal reach; the lowest and highest it goes, over its seat (m)
        public double Tall, Broad;          // the height of its end over its seat, its walls' mean distance to its axis (m)
        public double Lx, Ly, Fx, Fy;       // how its axis leans; the way its first wall faces
        public double Tone;                 // its own number in [0, 1]
        public int N;
        public readonly double[] A = new double[Most], B = new double[Most], C = new double[Most], D = new double[Most];
        public readonly byte[] Kind = new byte[Most];    // 0 a wall, 1 an end, 2 a worn edge
        public const int Most = 26;

        public void Add(double a, double b, double c, double x, double y, double z, byte kind)
        {
            if (N >= Most) return;
            double l = Math.Sqrt(a * a + b * b + c * c);
            a /= l; b /= l; c /= l;
            A[N] = a; B[N] = b; C[N] = c; D[N] = a * x + b * y + c * z; Kind[N++] = kind;
        }

        /// <summary>Its top (m over the seat's ground) above (x, y) of the plane; -inf beside it.</summary>
        public double Top(double x, double y)
        {
            double u = x - X, v = y - Y, hi = Tip, lo = Foot;
            if (u * u + v * v > Reach * Reach) return double.NegativeInfinity;
            for (int k = 0; k < N; k++)
            {
                double r = D[k] - A[k] * u - B[k] * v;
                if (C[k] > 1e-6) hi = Math.Min(hi, r / C[k]);
                else if (C[k] < -1e-6) lo = Math.Max(lo, r / C[k]);
                else if (r < 0.0) return double.NegativeInfinity;
                if (hi <= lo) return double.NegativeInfinity;
            }
            return Z + hi;
        }
    }

    /// <summary>The cells the crystals are seated in (m), largest first, and the furthest one reaches out of its seat (m).</summary>
    public static readonly double[] CrystalCell = { 760.0, 215.0, 74.0, 22.0 };
    public static readonly double[] CrystalReach = { 1400.0, 440.0, 230.0, 55.0 };
    private const double Rhombic = 1.0053096491487339;       // 57.6 degrees: corundum's rhombohedral faces to its axis

    private double Draw(int size, long i, long j, int what) => MountainNoiseCore.Cell(i, j, 1009 * size + what, _seed + 7001);

    /// <summary>The smooth relief (m) the crystals follow, at (x, y) of the plane.</summary>
    public double Seat(double x, double y, double mask)
    {
        if (mask <= 0.0) return 0.0;
        Point(x, y, out double px, out double py, out double pz);
        double rise = DmDet.Smooth(mask);
        return Base(px, py, pz, 90.0, rise, out _, out _, out _) * rise;
    }

    /// <summary>The ground left between the crystals (m), under a relief of h: it hardly goes on rising under the high ones, which stand
    /// proud of it.</summary>
    public static double Sheet(double h) => h / (1.0 + h / 900.0);

    /// <summary>The ground (m) a crystal stands on, under a smooth relief of h: between the crystals, or the usual rock they pierce.</summary>
    private double Low(double x, double y, double h, Soil on)
        => on.Rock <= 0.0 ? Sheet(h) : Sheet(h) * (1.0 - on.Rock) + Height(x, y, 8.0, on.Mask) * on.Rock;

    /// <summary>The crystals of one size seated in the square [x0, x1[ × [y0, y1[ of the plane, into found. least: the mask from which
    /// they stand; under it the plateau's own blocks go on (PlateauBlocksNative).</summary>
    public void Crystals(int size, double x0, double y0, double x1, double y1, SoilAt soil, double least, List<Crystal> found)
    {
        double cell = CrystalCell[size];
        for (long j = (long)Math.Floor(y0 / cell) - 1; j <= (long)Math.Floor(y1 / cell) + 1; j++)
            for (long i = (long)Math.Floor(x0 / cell) - 1; i <= (long)Math.Floor(x1 / cell) + 1; i++)
            {
                double x = (i + 0.12 + 0.76 * Draw(size, i, j, 1)) * cell, y = (j + 0.12 + 0.76 * Draw(size, i, j, 2)) * cell;
                bool seat = x >= x0 && x < x1 && y >= y0 && y < y1;
                if (size > 0 && !seat) continue;
                if (size == 0) Giant(i, j, x, y, x0, y0, x1, y1, soil, least, found);
                else Block(size, i, j, x, y, soil(x, y), least, found);
            }
        if (size != 2) return;
        // The lesser prisms grown against the great blocks: their walls are never one plain face.
        double far = CrystalReach[1];
        var great = new List<Crystal>();
        Crystals(1, x0 - far, y0 - far, x1 + far, y1 + far, soil, least, great);
        foreach (Crystal c in great)
        {
            long i = (long)Math.Floor(c.X / CrystalCell[1]), j = (long)Math.Floor(c.Y / CrystalCell[1]);
            int more = 3 + (int)(4.0 * Draw(1, i, j, 700));
            for (int k = 0; k < more; k++)
            {
                double R(int what) => Draw(1, i, j, 710 + 10 * k + what);
                DmDet.SinCos(6.283185307179586 * (k + 0.8 * R(0)) / more, out double s, out double co);
                // On the foot of its wall.
                double at = c.Broad * (0.80 + 0.22 * R(1)), sx = c.X + co * at, sy = c.Y + s * at;
                if (sx < x0 || sx >= x1 || sy < y0 || sy >= y1) continue;
                Soil on = soil(sx, sy);
                if (on.Mask < least) continue;
                double low = Low(sx, sy, Seat(sx, sy, on.Mask), on), tall = c.Z + c.Tall * (0.35 + 0.72 * R(2)) - low;
                if (tall > 2.0)
                    found.Add(Grow(2, 1 + k, i, j, sx, sy, low, c.Broad * (0.16 + 0.22 * R(3)), tall, 1.0 + 0.8 * R(4), 1.0, 0.10, c.Lx, c.Ly));
            }
        }
    }

    /// <summary>How the plateau's slabs have been tilted there: the way they go down (unit) and their slope. The same over kilometres,
    /// so that neighbours look alike; none at the foot, where they still lie flat.</summary>
    private void Dip(double x, double y, double h, out double dx, out double dy, out double slope)
    {
        DmDet.SinCos(12.566370614359172 * MountainNoiseCore.Vnoise(x / 9000.0, y / 9000.0, 0.5, _seed + 7013), out dy, out dx);
        slope = (0.30 + 0.45 * MountainNoiseCore.Vnoise(x / 3100.0, y / 3100.0, 0.5, _seed + 7019)) * DmDet.Smooth((h - 15.0) / 450.0);
    }

    private void Giant(long i, long j, double x, double y, double x0, double y0, double x1, double y1, SoilAt soil, double least,
        List<Crystal> found)
    {
        Soil on = soil(x, y);
        double m = on.Mask, share = on.Share;
        if (m < 1.6 * least) return;
        double h = Seat(x, y, m);
        double chance = 0.97 * DmDet.Smooth((h - 70.0) / 200.0) * share * share;
        if (Draw(0, i, j, 3) >= chance) return;
        double u = Draw(0, i, j, 4), v = Draw(0, i, j, 5);
        double young = DmDet.Smooth((h - 100.0) / 900.0);
        double r = 0.17 * CrystalCell[0] * (0.75 + 0.6 * v) * (0.7 + 0.5 * young) * (0.5 + 0.5 * share);
        double thin = 1.3 + 1.9 * Draw(0, i, j, 9);
        double top = h * (1.40 + 0.80 * u * u * u) + 30.0 + 70.0 * u;
        double low = Low(x, y, h, on);
        top = Math.Min(top, low + 12.0 * r / Math.Sqrt(thin));
        // In the usual rock they come out of it: as high as the others by the corundum, then less and less.
        if (on.Rock > 0.0) top = low + Math.Max((top - low) * (0.4 + 0.6 * share), 1.2 * r);
        var main = Grow(0, 0, i, j, x, y, low, r, top - low, thin, 1.0, 0.18, 0.0, 0.0);
        if (x >= x0 && x < x1 && y >= y0 && y < y1) found.Add(main);
        // The bundle it stands in: the same faces, side by side, going down by steps.
        int more = 6 + (int)(7.0 * Draw(0, i, j, 10));
        double tx = main.Fx, ty = main.Fy, narrow = r / Math.Sqrt(thin), wide = r * Math.Sqrt(thin);
        for (int k = 0; k < more; k++)
        {
            int o = 40 + 10 * k;
            double at = 6.283185307179586 * (k + 0.7 * Draw(0, i, j, o)) / more, far = 0.85 + 1.15 * Draw(0, i, j, o + 1);
            DmDet.SinCos(at, out double s, out double c);
            double da = c * far * narrow * 1.25, db = s * far * wide;
            double sx = x + tx * da - ty * db, sy = y + ty * da + tx * db;
            if (sx < x0 || sx >= x1 || sy < y0 || sy >= y1) continue;
            double w = Draw(0, i, j, o + 2), sr = r * (0.26 + 0.34 * Draw(0, i, j, o + 3));
            Soil under = soil(sx, sy);
            if (under.Mask < least || Draw(0, i, j, o + 7) > under.Share) continue;
            double sh = Seat(sx, sy, under.Mask), sl = Low(sx, sy, sh, under);
            double st = Math.Min(top, sh + 0.55 * Math.Max(0.0, top - sh)) * (1.02 - 0.34 * w * far * 0.6);
            if (st - sl < 0.8 * sr) st = sl + 0.8 * sr;
            found.Add(Grow(0, k + 1, i, j, sx, sy, sl, sr, st - sl, 1.0 + 1.0 * Draw(0, i, j, o + 6), 1.0, 0.05, main.Lx, main.Ly));
        }
    }

    private void Block(int size, long i, long j, double x, double y, Soil on, double least, List<Crystal> found)
    {
        double m = on.Mask, share = on.Share, few = share * share;
        if (m <= 0.0 || m < least) return;
        double h = Seat(x, y, m);
        if (h < (size == 1 ? 8.0 : 4.0)) return;
        double u = Draw(size, i, j, 4), v = Draw(size, i, j, 5), proud = Draw(size, i, j, 3);
        double high = DmDet.Smooth((h - 60.0) / 300.0), low = Low(x, y, h, on);
        double r, tall, thin = 1.0 + 1.0 * v;
        if (size == 1)
        {
            // At the foot, the plateau's great backs; higher up, what stands between the giants.
            if (proud < 1.0 - (1.0 - 0.35 * high) * few) return;
            r = (98.0 + 26.0 * u) * (1.0 - high) + (50.0 + 50.0 * u) * high;
            tall = (12.0 + 30.0 * v) * (1.0 - high) + (h - Sheet(h)) * (0.35 + 0.5 * v) * high * share + 14.0 * high;
        }
        else if (size == 2)
        {
            if (proud < 1.0 - (0.75 - 0.35 * high) * few) return;
            r = 18.0 + 20.0 * u; tall = (4.0 + 14.0 * v) * (1.0 - high) + (10.0 + 30.0 * v) * high;
        }
        else
        {
            if (proud < 1.0 - 0.55 * few) return;
            r = 4.5 + 6.5 * u; tall = 1.5 + 5.0 * v + 7.0 * v * high;
        }
        found.Add(Grow(size, 0, i, j, x, y, low, r * (0.5 + 0.5 * share), tall, thin, 0.9, 0.22, 0.0, 0.0));
    }

    /// <summary>One crystal: r: its half width at the ground, tall: its height over it, thin: how much longer than wide (across the
    /// way the slabs go down), follow: how much of the slabs' tilt it has, loose: how far it strays from its neighbours' ways,
    /// (alongX, alongY): the lean of the one it is bundled with, if any.</summary>
    private Crystal Grow(int size, int nth, long i, long j, double x, double y, double h, double r, double tall, double thin, double follow,
        double loose, double alongX, double alongY)
    {
        int o = 400 + 40 * nth;
        double R(int k) => Draw(size, i, j, o + k);
        var c = new Crystal { Size = size, X = x, Y = y, Z = h, Tone = R(0) };
        Dip(x, y, h, out double dx, out double dy, out double slope);
        slope *= follow;
        // Its axis: half way between upright and across the slabs.
        double lx = 0.45 * slope * dx + loose * 0.5 * (R(26) - 0.5), ly = 0.45 * slope * dy + loose * 0.5 * (R(27) - 0.5);
        if (nth > 0) { lx = alongX; ly = alongY; }
        c.Lx = lx; c.Ly = ly; c.Tall = tall;
        double az = 1.0 / Math.Sqrt(1.0 + lx * lx + ly * ly), ax = lx * az, ay = ly * az, sl = Math.Sqrt(ax * ax + ay * ay);
        // Two directions across it, the first the way the slabs go down.
        DmDet.SinCos(loose * 1.6 * (R(28) - 0.5), out double st, out double ct);
        double tx = ct * dx - st * dy, ty = st * dx + ct * dy;
        c.Fx = tx; c.Fy = ty;
        double d = tx * ax + ty * ay, bx = tx - d * ax, by = ty - d * ay, bz = -d * az, bl = Math.Sqrt(bx * bx + by * by + bz * bz);
        bx /= bl; by /= bl; bz /= bl;
        double qx = ay * bz - az * by, qy = az * bx - ax * bz, qz = ax * by - ay * bx;
        double narrow = r / Math.Sqrt(thin), wide = r * Math.Sqrt(thin);
        double most = 0.0;
        Span<double> wx = stackalloc double[6], wy = stackalloc double[6], wz = stackalloc double[6], wr = stackalloc double[6];
        double taper = (size == 0 ? 0.05 : 0.04) + 0.10 * R(1);
        c.Broad = Math.Sqrt(narrow * wide);
        for (int k = 0; k < 6; k++)
        {
            double a = 1.0471975511965976 * k + 0.22 * (R(2 + k) - 0.5);
            DmDet.SinCos(a, out double s, out double cs);
            // The walls stand further off along the crystal's length.
            double off = (narrow * Math.Abs(cs) + wide * Math.Abs(s)) * (0.82 + 0.30 * R(8 + k));
            wx[k] = cs * bx + s * qx; wy[k] = cs * by + s * qy; wz[k] = cs * bz + s * qz; wr[k] = off;
            most = Math.Max(most, off);
            c.Add(wx[k] + taper * ax, wy[k] + taper * ay, wz[k] + taper * az, wx[k] * off, wy[k] * off, wz[k] * off, 0);
        }
        // Its end: the slab's old top, gone down with it.
        double ex = slope * dx + 0.4 * loose * (R(14) - 0.5), ey = slope * dy + 0.4 * loose * (R(15) - 0.5), ez = 1.0;
        double el = Math.Sqrt(ex * ex + ey * ey + ez * ez);
        ex /= el; ey /= el; ez /= el;
        c.Add(ex, ey, ez, ax * tall, ay * tall, az * tall, 1);
        // ... broken since: other faces a few degrees off it, each lower on its own side.
        for (int k = 0; k < 2 && size > 0; k++)
        {
            DmDet.SinCos(6.283185307179586 * R(29 + k), out double bs, out double bc);
            double lie = 0.10 + 0.28 * R(31 + k);
            c.Add(ex + lie * bc, ey + lie * bs, ez, ax * tall + 0.25 * r * bc, ay * tall + 0.25 * r * bs, az * tall, 1);
        }
        // The faces at 57.6 degrees, three by three round the axis, some deep, some not there.
        double slant = tall > 1.4 * r ? 1.0 : 0.45;
        DmDet.SinCos(Rhombic, out double sr, out double cr);
        int first = R(16) < 0.5 ? 0 : 1;
        for (int k = 0; k < 3; k++)
        {
            double t = R(17 + k);
            if (t > 0.45 + 0.5 * slant) continue;
            int w = 2 * k + first;
            // Where it meets its wall, down from the end.
            double down = Math.Min(tall * 0.6, 1.9 * wr[w]) * (0.10 + 0.90 * t) * slant, up = tall - down;
            c.Add(sr * wx[w] + cr * ax, sr * wy[w] + cr * ay, sr * wz[w] + cr * az,
                wx[w] * wr[w] + ax * up, wy[w] * wr[w] + ay * up, wz[w] * wr[w] + az * up, 1);
        }
        // Worn edges: between the end and each wall.
        double worn = (size == 0 ? 0.045 : size == 1 ? 0.07 : 0.06) * r;
        for (int k = 0; k < 6; k++)
        {
            double chip = R(20 + k), at = wr[k] - taper * tall - worn * (0.25 + 3.2 * chip * chip * chip);
            c.Add(wx[k] + ex, wy[k] + ey, wz[k] + ez, wx[k] * at + ax * tall, wy[k] * at + ay * tall, wz[k] * at + az * tall, 2);
        }
        // Two of its corners gone, all the way down or nearly.
        for (int k = 0; k < 2; k++)
        {
            int w = (int)(6.0 * R(33 + k)) % 6, w2 = (w + 1) % 6;
            double cut = 0.74 + 0.22 * R(35 + k), steep = 0.10 + 0.55 * R(37 + k) * R(37 + k);
            double nx = wx[w] + wx[w2], ny = wy[w] + wy[w2], nz = wz[w] + wz[w2], nl = Math.Sqrt(nx * nx + ny * ny + nz * nz);
            nx /= nl; ny /= nl; nz /= nl;
            double at = 1.1547 * Math.Max(wr[w], wr[w2]) * cut - taper * tall, up = tall * (0.55 + 0.45 * R(39));
            c.Add(nx + steep * ax, ny + steep * ay, nz + steep * az, nx * at + ax * up, ny * at + ay * up, nz * at + az * up, 2);
        }
        c.Foot = -(size == 0 ? 2.2 * r + 60.0 : 3.6 * r + 10.0);
        c.Tip = tall + 1.2 * most;
        c.Reach = Math.Min(1.25 * most - c.Foot * taper + sl * Math.Max(tall, -c.Foot) + 2.0, CrystalReach[size]);
        return c;
    }

    /// <summary>The faces of a crystal, each a convex polygon of its own (x, y, z of its corners about the seat), cut at its foot:
    /// corners into p (three numbers each), their number a face into count, the face's plane into plane.</summary>
    public static void Faces(Crystal c, List<double> p, List<int> count, List<int> plane)
    {
        Span<double> a = stackalloc double[3 * 40], b = stackalloc double[3 * 40];
        for (int k = 0; k < c.N; k++)
        {
            double nx = c.A[k], ny = c.B[k], nz = c.C[k], ux, uy, uz;
            // A great square on the plane, cut by all the others.
            if (Math.Abs(nz) < 0.9) { ux = -ny; uy = nx; uz = 0; } else { ux = 1 - nx * nx; uy = -nx * ny; uz = -nx * nz; }
            double ul = Math.Sqrt(ux * ux + uy * uy + uz * uz);
            ux /= ul; uy /= ul; uz /= ul;
            double vx = ny * uz - nz * uy, vy = nz * ux - nx * uz, vz = nx * uy - ny * ux;
            double s = 4.0 * (c.Reach + c.Tip - c.Foot), ox = nx * c.D[k], oy = ny * c.D[k], oz = nz * c.D[k];
            int n = 4;
            for (int q = 0; q < 4; q++)
            {
                double fu = q == 0 || q == 3 ? -s : s, fv = q < 2 ? -s : s;
                a[3 * q] = ox + ux * fu + vx * fv; a[3 * q + 1] = oy + uy * fu + vy * fv; a[3 * q + 2] = oz + uz * fu + vz * fv;
            }
            for (int m = 0; m <= c.N && n >= 3; m++)
            {
                if (m == k) continue;
                bool foot = m == c.N;
                double cx = foot ? 0 : c.A[m], cy = foot ? 0 : c.B[m], cz = foot ? -1 : c.C[m], cd = foot ? -c.Foot : c.D[m];
                int o = 0;
                for (int q = 0; q < n; q++)
                {
                    int t = (q + 1) % n;
                    double x0 = a[3 * q], y0 = a[3 * q + 1], z0 = a[3 * q + 2], x1 = a[3 * t], y1 = a[3 * t + 1], z1 = a[3 * t + 2];
                    double d0 = cx * x0 + cy * y0 + cz * z0 - cd, d1 = cx * x1 + cy * y1 + cz * z1 - cd;
                    if (d0 <= 0) { b[3 * o] = x0; b[3 * o + 1] = y0; b[3 * o + 2] = z0; o++; }
                    if ((d0 < 0 && d1 > 0) || (d0 > 0 && d1 < 0))
                    {
                        double f = d0 / (d0 - d1);
                        b[3 * o] = x0 + (x1 - x0) * f; b[3 * o + 1] = y0 + (y1 - y0) * f; b[3 * o + 2] = z0 + (z1 - z0) * f; o++;
                    }
                }
                n = Math.Min(o, 38);
                b.Slice(0, 3 * n).CopyTo(a);
            }
            if (n < 3) continue;
            for (int q = 0; q < 3 * n; q++) p.Add(a[q]);
            count.Add(n); plane.Add(k);
        }
    }
}
