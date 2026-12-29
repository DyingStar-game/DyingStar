using System;
using System.Threading;

// Pure C# (no Godot type), like the rest of DmMassifShape.

/// <summary>
/// The broken rock of a massif. Real cliffs are not smooth: rock parts along its joints, so a wall is made of flat
/// faces at slightly different angles, with steps, ledges and dark corners between them. Three sizes of blocks do that
/// here: faces (about 95 m), blocks (36 m) and flakes (15 m). Space is cut into irregular cells stretched along the
/// massif's own joint directions (drawn from its seed); inside a cell the ground follows ONE plane.
///
/// A function of the point of the planet alone, like the relief it breaks: cells are read in the planet's frame, a
/// face's plane comes from the smooth relief under its own cell's centre, never from the caller's grid. The client's
/// mesh and the server's collision stand on the same faces. + - x /, Floor and Sqrt only.
/// </summary>
internal sealed partial class DmMassifShape
{
    private const int JointSizes = 3;
    // Cell size (m) of the three sizes of blocks, and how each is stretched along its three joint directions.
    private static readonly double[] BlockM = { 95.0, 36.0, 15.0 };
    private static readonly double[] StretchB = { 0.62, 0.55, 0.60 };
    private static readonly double[] StretchC = { 1.50, 1.50, 1.40 };
    // Grid pitch (m) up to which a size is whole; it is gone at twice that.
    private static readonly double[] WholeUpTo = { 16.0, 8.0, 3.5 };
    // Step (m) the smooth relief's slope is read over, at a face's centre.
    private const double FaceStep = 30.0;

    private readonly double[] _joint = new double[9 * JointSizes];
    private readonly long _id = Interlocked.Increment(ref _ids);
    private static long _ids;

    // A face's plane, worked out once per cell: pure, so remembering it (per thread) changes nothing but the cost.
    private struct Face
    {
        public long Owner, I, J, K;
        public double X, Y, Z, H, Gx, Gy, Gz, Tone;
        public readonly double At(double x, double y, double z) => H + Gx * (x - X) + Gy * (y - Y) + Gz * (z - Z);
    }

    private const int FaceSlots = 2048;
    [ThreadStatic] private static Face[] _faces;

    private void SetJoints()
    {
        // One family of joints a massif, the smaller sizes turned a little from it.
        double yaw = 6.283185307179586 * MountainNoiseCore.Cell(1, 5, 7, _seed), tilt = 0.25 + 0.5 * MountainNoiseCore.Cell(2, 5, 7, _seed);
        for (int k = 0; k < JointSizes; k++)
        {
            DmDet.SinCos(yaw + 0.22 * k * (k == 1 ? 1 : -1), out double sa, out double ca);
            DmDet.SinCos(tilt + 0.14 * k, out double sb, out double cb);
            int o = 9 * k;
            _joint[o] = cb * ca; _joint[o + 1] = cb * sa; _joint[o + 2] = -sb;
            _joint[o + 3] = -sa; _joint[o + 4] = ca; _joint[o + 5] = 0.0;
            _joint[o + 6] = sb * ca; _joint[o + 7] = sb * sa; _joint[o + 8] = cb;
        }
    }

    // A cell: its lattice indices and its centre, first in the lattice's own units, then in the planet frame (m); its
    // squared distance to the point asked (lattice units) and its share of it.
    private struct Cell3
    {
        public long I, J, K;
        public double U, V, W, X, Y, Z, D, Share;
    }

    private const int MaxNear = 4;

    /// <summary>The cells of size k a point (planet frame, m) is in, and their shares (they add up to 1): one inside a
    /// block, two near a border, three or four where blocks meet. The step from a block to the next is spread over reach
    /// metres each side: sharper than the grid, it came out as saw teeth along the rows of vertices. Every near cell
    /// counts, not the first two: the second one changing from a vertex to the next was a cut of its own.</summary>
    private int Near(int k, double x, double y, double z, double reach, Span<Cell3> near)
    {
        int o = 9 * k, n = 0;
        double sa = BlockM[k], sb = sa * StretchB[k], sc = sa * StretchC[k];
        double u = (_joint[o] * x + _joint[o + 1] * y + _joint[o + 2] * z) / sa;
        double v = (_joint[o + 3] * x + _joint[o + 4] * y + _joint[o + 5] * z) / sb;
        double w = (_joint[o + 6] * x + _joint[o + 7] * y + _joint[o + 8] * z) / sc;
        double fu = Math.Floor(u), fv = Math.Floor(v), fw = Math.Floor(w);
        long iu = (long)fu, iv = (long)fv, iw = (long)fw;
        for (int a = -1; a <= 1; a++)
            for (int b = -1; b <= 1; b++)
                for (int c = -1; c <= 1; c++)
                {
                    long g = MountainNoiseCore.HashI(iu + a, iv + b, iw + c, _seed + 211 + k);
                    var cell = new Cell3
                    {
                        I = iu + a, J = iv + b, K = iw + c,
                        U = fu + a + 0.1 + 0.8 * ((g & 1023) / 1024.0),
                        V = fv + b + 0.1 + 0.8 * (((g >> 10) & 1023) / 1024.0),
                        W = fw + c + 0.1 + 0.8 * (((g >> 20) & 1023) / 1024.0),
                    };
                    cell.D = (u - cell.U) * (u - cell.U) + (v - cell.V) * (v - cell.V) + (w - cell.W) * (w - cell.W);
                    int at = n < MaxNear ? n++ : MaxNear;
                    for (; at > 0 && near[at - 1].D > cell.D; at--)
                        if (at < MaxNear) near[at] = near[at - 1];
                    if (at < MaxNear) near[at] = cell;
                }
        // Two centres a block apart: the difference of their squared distances grows by 2 a block's width.
        double fade = 2.0 * reach / sb, sum = 0.0, first = near[0].D;
        for (int i = 0; i < n; i++)
        {
            double s = 1.0 - (near[i].D - first) / fade;
            if (s <= 0.0) { n = i; break; }
            near[i].Share = s * s;
            sum += s * s;
            Centre(ref near[i], o, sa, sb, sc);
        }
        for (int i = 0; i < n; i++) near[i].Share /= sum;
        return n;
    }

    private void Centre(ref Cell3 c, int o, double sa, double sb, double sc)
    {
        double u = c.U * sa, v = c.V * sb, w = c.W * sc;
        c.X = _joint[o] * u + _joint[o + 3] * v + _joint[o + 6] * w;
        c.Y = _joint[o + 1] * u + _joint[o + 4] * v + _joint[o + 7] * w;
        c.Z = _joint[o + 2] * u + _joint[o + 5] * v + _joint[o + 8] * w;
    }

    /// <summary>East and north at a point of the sphere (unit vectors).</summary>
    private static void Tangents(double px, double py, double pz, out double ex, out double ez,
                                 out double nx, out double ny, out double nz)
    {
        double l = Math.Sqrt(px * px + py * py + pz * pz);
        double ux = px / l, uy = py / l, uz = pz / l;
        ex = uz; ez = -ux;
        double el = Math.Sqrt(ex * ex + ez * ez);
        if (el < 1e-9) { ex = 1.0; ez = 0.0; el = 1.0; }
        ex /= el; ez /= el;
        nx = uy * ez; ny = uz * ex - ux * ez; nz = -uy * ex;
    }

    /// <summary>The relief before it breaks, in the heart of the massif (mask 1), at one fixed grid.</summary>
    private double Unbroken(double px, double py, double pz)
    {
        if (_earth) return EarthUnbroken(px, py, pz);
        double h = Base(px, py, pz, 16.0, 1.0, out _, out _, out _);
        return h > 120.0 ? h + Buttresses(px, py, pz, h, 1.0, 16.0, out _) : h;
    }

    private Face FaceOf(in Cell3 c)
    {
        _faces ??= new Face[FaceSlots];
        int slot = (int)(MountainNoiseCore.HashI(c.I, c.J, c.K, _seed + 223) & (FaceSlots - 1));
        ref Face f = ref _faces[slot];
        if (f.Owner == _id && f.I == c.I && f.J == c.J && f.K == c.K) return f;
        double s = _radius / Math.Sqrt(c.X * c.X + c.Y * c.Y + c.Z * c.Z);      // the ground under the cell's centre
        double x = c.X * s, y = c.Y * s, z = c.Z * s;
        Tangents(x, y, z, out double ex, out double ez, out double nx, out double ny, out double nz);
        double h = Unbroken(x, y, z);
        double ge = (Unbroken(x + ex * FaceStep, y, z + ez * FaceStep)
                     - Unbroken(x - ex * FaceStep, y, z - ez * FaceStep)) / (2 * FaceStep);
        double gn = (Unbroken(x + nx * FaceStep, y + ny * FaceStep, z + nz * FaceStep)
                     - Unbroken(x - nx * FaceStep, y - ny * FaceStep, z - nz * FaceStep)) / (2 * FaceStep);
        double steep = Math.Min(Math.Sqrt(ge * ge + gn * gn), 1.6);
        long g = MountainNoiseCore.HashI(c.I, c.J, c.K, _seed + 227);
        double r0 = (g & 255) / 255.0, r1 = ((g >> 8) & 255) / 255.0, r2 = ((g >> 16) & 255) / 255.0, r3 = ((g >> 24) & 255) / 255.0;
        // The face leans as the slope does there, a little more or less, and stands a little in or out.
        ge = ge * (0.75 + 0.6 * r0) + 0.5 * (r1 - 0.5);
        gn = gn * (0.75 + 0.6 * r0) + 0.5 * (r2 - 0.5);
        f = new Face
        {
            Owner = _id, I = c.I, J = c.J, K = c.K, X = x, Y = y, Z = z, H = h + 26.0 * (r3 - 0.5) * steep,
            Gx = ex * ge + nx * gn, Gy = ny * gn, Gz = ez * ge + nz * gn, Tone = r3,
        };
        return f;
    }

    /// <summary>d held between -down and +up (m), smoothly: rock falls off a wall, it hardly grows out of it.</summary>
    private static double Held(double d, double up, double down)
    {
        double q = d / (d > 0 ? up : down);
        return d / Math.Sqrt(1.0 + q * q);
    }

    private static double Whole(int k, double spacing) => 1.0 - DmDet.Smooth((spacing - WholeUpTo[k]) / WholeUpTo[k]);

    /// <summary>A small block's own face at a point (m): tilted about its centre, a step in or out.</summary>
    private double Block(int b, in Cell3 c, double x, double y, double z, double ex, double ez, double nx, double ny, double nz,
                         out double tone)
    {
        long g = MountainNoiseCore.HashI(c.I, c.J, c.K, _seed + 233 + b);
        double r0 = (g & 255) / 255.0, r1 = ((g >> 8) & 255) / 255.0, r2 = ((g >> 16) & 255) / 255.0;
        tone = ((g >> 24) & 255) / 255.0;
        double vx = x - c.X, vy = y - c.Y, vz = z - c.Z;
        double east = vx * ex + vz * ez, north = vx * nx + vy * ny + vz * nz;
        return 0.9 * ((r0 - 0.5) * east + (r1 - 0.5) * north) + (b == 1 ? 13.0 : 5.0) * (r2 * r2 - 0.33);
    }

    /// <summary>The wall's build (m, added to h): beds of hard and soft rock, the hard ones cliffs and the soft ones ledges
    /// that run along the mountain with the massif's own dip; and its great joints, clefts that cut the beds from top
    /// to bottom. Sharp along the rock, but never narrower than the finest grid (4 m) can draw.</summary>
    private double Build(double px, double py, double pz, double h, double slope, double spacing)
    {
        double on = DmDet.Smooth((slope - 0.40) / 0.45), add = 0.0;
        if (on <= 0.0) return 0.0;
        // The dip: the beds' plane leans along the joints' horizontal direction.
        double across = _joint[3] * px + _joint[4] * py + _joint[5] * pz, along = _joint[0] * px + _joint[1] * py + _joint[2] * pz;
        double sway = MountainNoiseCore.Vnoise(px / 610.0, py / 610.0, pz / 610.0, _seed + 241) - 0.5;
        double phase = h + 0.17 * across + 90.0 * sway;
        double hard = 0.25 + 0.75 * DmDet.Smooth((MountainNoiseCore.Vnoise(px / 880.0, py / 880.0, pz / 880.0, _seed + 243) - 0.25) / 0.35);
        // Already near vertical: no ledge holds there.
        double ledges = on * hard * (1.0 - 0.7 * DmDet.Smooth((slope - 1.5) / 1.0));
        add += ledges * (Lip(phase, 128.0, spacing, 247) * Whole(0, spacing)
                + 0.8 * Lip(phase + 31.0, 46.0, spacing, 251) * Whole(1, spacing));
        // Great joints, two families crossing at the massif's own angle.
        double w = Whole(1, spacing);
        if (w > 0.0)
        {
            double bend = 34.0 * (MountainNoiseCore.Vnoise(px / 240.0, py / 240.0, pz / 240.0, _seed + 257) - 0.5);
            add -= w * on * (Cleft(across + bend, 118.0, along, h, 259) + Cleft(along - bend, 163.0, across, h, 263));
        }
        return add;
    }

    /// <summary>Ledge with its lips worn over the height a wall climbs in one step of the grid: cut sharp, they read as a
    /// row of small teeth.</summary>
    private double Lip(double phase, double thick, double spacing, long salt)
    {
        double r = 0.7 * spacing;
        return 0.25 * Ledge(phase - r, thick, salt) + 0.5 * Ledge(phase, thick, salt) + 0.25 * Ledge(phase + r, thick, salt);
    }

    /// <summary>What turning an even slope into cliff and ledge moves a point by (m): beds of about thick m.</summary>
    private double Ledge(double phase, double thick, long salt)
    {
        double q = phase / thick, i = Math.Floor(q), f = q - i;
        double soft = 0.22 + 0.22 * MountainNoiseCore.Cell((long)i, 3, 5, _seed + salt);                 // the bed's share that is ledge
        const double Flat = 0.18;                                                                      // its slope there
        double rise = (1.0 - Flat * soft) / (1.0 - soft);
        return thick * ((f < soft ? Flat * f : Flat * soft + rise * (f - soft)) - f);
    }

    /// <summary>Depth (m) of the joint planes every gap m or so along c: a V cleft, here wide, there closed.</summary>
    private double Cleft(double c, double gap, double run, double h, long salt)
    {
        double q = c / gap, i = Math.Floor(q), best = 0.0;
        for (int k = -1; k <= 1; k++)
        {
            long g = MountainNoiseCore.HashI((long)i + k, 11, 7, _seed + salt);
            double at = i + k + 0.15 + 0.7 * ((g & 255) / 255.0), wide = 11.0 + 15.0 * (((g >> 8) & 255) / 255.0);
            double d = 1.0 - Math.Abs(q - at) * gap / wide;
            if (d <= 0.0) continue;
            double open = DmDet.Smooth((MountainNoiseCore.Vnoise(run / 310.0, h / 260.0, at, _seed + salt) - 0.38) / 0.22);
            best = Math.Max(best, d * open * 1.35 * wide);
        }
        return best;
    }

    /// <summary>What breaking adds to a point of height h (m) on a relief of that slope; facet: the block's own number.</summary>
    private double Break(double px, double py, double pz, double h, double slope, double rise, double spacing, out double facet)
    {
        facet = 0.5;
        // On a wall the grid's points are further apart along the rock than on the plane: small blocks read there between
        // two points stood as a comb of needles.
        spacing *= Math.Sqrt(1.0 + slope * slope);
        double w0 = Whole(0, spacing);
        if (w0 <= 0.0) return 0.0;
        double steep = DmDet.Smooth((slope - 0.45) / 0.55), high = DmDet.Clamp01((h - 120.0) / 120.0), start = h;
        if (high <= 0.0) return 0.0;
        double up = 1.0 / _radius;                                        // p x up = the unit vertical
        // Faces. Their plane was worked out for the massif's heart: scaled as its edge scales the relief (Base's lift).
        double lift = 0.30 + 0.70 * Math.Sqrt(rise), z = 1.0 + 0.9 * h * up, plane = 0.0, tone = 0.0;
        Span<Cell3> near = stackalloc Cell3[MaxNear];
        int n = Near(0, px * z, py * z, pz * z, Math.Max(5.0, 1.1 * spacing), near);
        for (int i = 0; i < n; i++)
        {
            Face f = FaceOf(near[i]);
            plane += near[i].Share * Held(lift * f.At(px, py, pz) - h, 14.0, 60.0);
            tone += near[i].Share * f.Tone;
        }
        h += w0 * high * 0.95 * steep * plane;
        facet += w0 * 0.45 * (tone - 0.5);
        h += high * Build(px, py, pz, h, slope, spacing);
        double w1 = Whole(1, spacing);
        double bury = 0.25 + 0.75 * steep;                                // blocks hide under the gentle slopes
        if (w1 <= 0.0)
        {
            facet = 0.5 + bury * (facet - 0.5);
            return h - start;
        }
        Tangents(px, py, pz, out double ex, out double ez, out double nx, out double ny, out double nz);
        double s = Math.Clamp(slope, 0.3, 2.0);
        // Sound walls and shattered ones.
        double broken = 0.45 + 0.55 * MountainNoiseCore.Vnoise(px / 170.0, py / 170.0, pz / 170.0, _seed + 229);
        for (int b = 1; b < JointSizes; b++)
        {
            double w = b == 1 ? w1 : Whole(b, spacing);
            if (w <= 0.0) break;
            z = 1.0 + h * up;
            double x3 = px * z, y3 = py * z, z3 = pz * z;
            n = Near(b, x3, y3, z3, Math.Min(Math.Max(b == 1 ? 3.5 : 2.0, 0.8 * spacing), 0.2 * BlockM[b]), near);
            double d = 0.0;
            tone = 0.0;
            for (int i = 0; i < n; i++)
            {
                d += near[i].Share * Block(b, near[i], x3, y3, z3, ex, ez, nx, ny, nz, out double own);
                tone += near[i].Share * own;
            }
            d *= broken * s;
            d = (b == 1 ? Held(d, 7.0, 18.0) : Held(d, 2.4, 7.0)) / Math.Sqrt(1.0 + (b == 1 ? 0.12 : 0.5) * slope * slope);
            h += w * high * (0.15 + 0.85 * steep) * d;
            facet += w * (b == 1 ? 0.35 : 0.20) * (tone - 0.5);
        }
        facet = 0.5 + bury * (facet - 0.5);
        return h - start;
    }
}
