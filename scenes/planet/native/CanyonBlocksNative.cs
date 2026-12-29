using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Godot;

/// <summary>
/// The rock of a canyon's walls: jointed rock breaks along its beds and two sets of upright joints, into blocks from 48 m to 10 m.
/// The space round a wall is cut into those cells, each whole or split (into pillars, slabs or eight), once more where the wall
/// turns; the piece of the wall in a cell is faced by one block, turned as it is, a little out of it, chipped, with its flat
/// faces, its ledge and its overhang. The terrain's own wall stays behind: between two blocks one sees the rock, never a hole.
/// What fell lies on the scree in front, on its back.
///
/// Laid out from the chunk's own triangles, once, by whole numbers: the order of the triangles changes nothing, and the server
/// (whose collision has these blocks) finds the same as the client, on Windows as on Linux.
/// </summary>
public partial class CanyonBlocksNative : RefCounted
{
    /// <summary>Floats of a pack before its first block (the axes of the joints, the up, how the beds fold), then a
    /// block's.</summary>
    public const int Head = 12, Stride = 17;

    // The largest cell (m): along the two joint sets, and the beds' thickness.
    private const double CellU = 48.0, CellV = 42.0, CellH = 28.0;
    private const int Levels = 3;
    /// <summary>How often a cell stays whole, by its level, where the wall is even.</summary>
    private static readonly double[] Whole = { 0.62, 0.80, 1.0 };
    /// <summary>The joints' own regions: chunks of this HEALPix level share their directions.</summary>
    private const long RegionNside = 1024;
    // Everything is summed in these: 1/1024 m, 1/4096 of a unit normal, 1/64 m².
    private const double Q = 1024.0, QN = 4096.0, QA = 64.0;
    /// <summary>The ground as points: this far apart (m), no further than LongM along a tall triangle.</summary>
    private const double SampleM = 3.0, LongM = 8.0;
    /// <summary>A wall is steeper than this (cosine to the up), and a cell holds a wall from this area of it (m²).</summary>
    private const double WallCos = 0.77, WallArea = 24.0;
    /// <summary>Less wall than this in one piece (m²) stays the terrain's: a block or two alone on a slope were crates. And
    /// than this where it goes on out of the chunk.</summary>
    private const double Lone = 4000.0, LoneEnd = 1500.0;
    /// <summary>The ground is known again by squares of 1 << SpotBits of Q (8 m).</summary>
    private const int SpotBits = 13;
    /// <summary>A fallen block's turn has this added: its broken back lies under it (Place).</summary>
    private const double Fallen = 100.0;

    /// <summary>A point of the ground: where along the joints, its altitude, its altitude in the beds (Fold), its normal, the area
    /// it stands for, a vertex of its triangle.</summary>
    private struct Sample
    {
        public int X, Y, A, B, Nx, Ny, Nz, W, Vertex;
    }

    private sealed class Cell
    {
        public readonly List<Sample> In = new();
        public long Steep, Sx, Sy, Sa;
        public bool Wall;
    }

    /// <summary>A square of the ground: its lowest altitude, and the point nearest to its middle.</summary>
    private struct Spot
    {
        public int Low;
        public long Off;
        public Sample At;
    }

    /// <summary>One cell of the rock, whole or a part of one: its bounds in the joints' frame (altitudes: in the beds), what it is
    /// numbered by.</summary>
    private struct Box
    {
        public double U0, U1, V0, V1, A0, A1;
        public uint Seed, Bed;
        public int Level;
    }

    private Vector3 _e1, _e2, _up, _axis;
    private double _radius, _skew, _fold1, _fold2, _fold3;
    private byte[] _skip;
    private Dictionary<(int, int), Spot> _spots;
    private HashSet<(int, int)> _taken;

    private static uint Mix(uint h)
    {
        unchecked
        {
            h ^= h >> 16; h *= 0x7FEB352Du; h ^= h >> 15; h *= 0x846CA68Bu; h ^= h >> 16;
            return h;
        }
    }

    private static uint Mix(uint h, int k)
    {
        unchecked { return Mix(h ^ ((uint)k * 0x9E3779B1u) ^ 0x27D4EB2Fu); }
    }

    private static uint Key(long a, long b, long c)
    {
        unchecked { return Mix(((uint)a * 0x8DA6B343u) ^ ((uint)b * 0xD8163841u) ^ ((uint)c * 0xCB1AB31Fu)); }
    }

    /// <summary>The k-th number of that seed, in [0, 1[.</summary>
    private static double Rnd(uint seed, int k) => (Mix(seed, k) >> 8) / 16777216.0;

    /// <summary>
    /// The blocks of a chunk. verts: its points from its centre, idx: its triangles, its grid's first, two a quad; skip: 1 for
    /// each quad replaced by finer triangles after them; shade: the canyons there (CanyonPackSetNative).
    /// Returns a pack: Head floats, then Stride a block — its middle, its half sizes (out of the wall, along it, up), its turn
    /// (over Fallen: it lies on its back) and its two leans (rad), its number, the way back into the rock that hides it, the
    /// vertex it takes its colour from, where it is in the joints' frame and its altitude (Build).
    /// </summary>
    public float[] Layout(Vector3[] verts, int[] idx, byte[] skip, Vector3 centre, double radius, long nside, long ipix, GodotObject shade)
    {
        var canyons = shade as CanyonPackSetNative;
        if (canyons == null || idx.Length == 0)
            return Array.Empty<float>();
        Region(nside, ipix, radius);
        _skip = skip;
        var cells = new Dictionary<(long, long, long), Cell>();
        // The walls first: which cells hold one. Then all the ground that crosses those.
        long[] at = Places(verts, idx, centre);
        Gather(at, idx, cells, true);
        foreach (Cell c in cells.Values)
        {
            if (c.Steep < WallArea * QA)
                continue;
            double x = c.Sx / (double)c.Steep / Q, y = c.Sy / (double)c.Steep / Q, a = c.Sa / (double)c.Steep / Q;
            // Up to its rim: its weight fades over the last tens of metres.
            c.Wall = canyons.ShadeAt(Point(x, y, a, out _), a).X > 0.05f;
        }
        _spots = new Dictionary<(int, int), Spot>();
        _taken = new HashSet<(int, int)>();
        Gather(at, idx, cells, false);
        var keys = new List<(long, long, long)>();
        foreach (var kv in cells)
        {
            if (kv.Value.Wall)
                keys.Add(kv.Key);
        }
        keys.Sort();
        DropLone(cells, keys);
        var o = new List<float>(Head + Stride * 8 * keys.Count);
        foreach (Vector3 axis in new[] { _e1, _e2, _up })
        {
            o.Add((float)axis.X); o.Add((float)axis.Y); o.Add((float)axis.Z);
        }
        o.Add((float)_fold1); o.Add((float)_fold2); o.Add((float)_fold3);
        foreach (var key in keys)
        {
            (long iu, long iv, long ib) = key;
            Box box = BoxOf(iu, iv, ib);
            bool foot = !Holds(cells, 0.5 * (box.U0 + box.U1), 0.5 * (box.V0 + box.V1), Under(ib - 1));
            Break(cells[key].In, box, foot, centre, o);
        }
        return o.Count > Head ? o.ToArray() : Array.Empty<float>();
    }

    /// <summary>
    /// What is scattered on the ground of the quads replaced by finer triangles stands on (NovaScatter.Ground.fine), added to
    /// what another change of the ground cut finer (fine; empty: none), whose
    /// cells stay as it gave them or left them out. grid: the chunk's grid's points, whose other quads are
    /// then given too, as their two triangles (each its own diagonal here: read as the even surface between its corners, a cell
    /// of 25 m held stones a metre in the air); empty: they are left out. The other arguments: Layout's.
    /// </summary>
    public Godot.Collections.Array Ground(Vector3[] verts, int[] idx, byte[] skip, Vector3 centre, double radius,
        Godot.Collections.Array fine, Vector3[] grid)
    {
        int res = grid.Length > 0 ? (int)Math.Round(Math.Sqrt(grid.Length)) - 1 : 0;
        int cut = 0, from = 6 * skip.Length, level = 0;
        foreach (byte gone in skip)
            cut += gone == 1 ? 1 : 0;
        while (cut > 0 && cut * 6L << (2 * level) < idx.Length - from)
            level++;
        if (cut == 0 ? res == 0 : cut * 6L << (2 * level) != idx.Length - from)
            return fine;  // none, or a tunnel took some of its triangles away
        float H(Vector3 p) => (float)((centre + p).Length() - radius);
        int m = 1 << level;
        bool more = fine.Count > 0;
        byte[] levels = more ? fine[0].AsByteArray() : new byte[Math.Max(skip.Length, res * res)];
        int[] starts = more ? fine[1].AsInt32Array() : new int[levels.Length];
        var heights = new List<float>(more ? fine[2].AsFloat32Array() : Array.Empty<float>());
        var across = new List<byte>(more ? fine[3].AsByteArray() : Array.Empty<byte>());
        var node = new float[(m + 1) * (m + 1)];
        var turned = new byte[node.Length];
        for (int q = 0, t = from; q < skip.Length; q++)
        {
            if (skip[q] != 1)
                continue;
            if (levels[q] != 0)
            {
                t += 6 * m * m;
                continue;
            }
            for (int b = 0; b < m; b++)
            {
                for (int a = 0; a < m; a++, t += 6)
                {
                    // Two triangles (GradeRefine): from the first corner twice when they part along the way to the last one.
                    Vector3 V(int i) => verts[idx[t + i]];
                    bool last = V(3) == V(0);
                    Vector3 far = last ? (V(1) == V(4) || V(1) == V(5) ? V(1) : V(2)) : V(3);
                    Vector3 side = V(1) == far ? V(2) : V(1), other = V(4) == far || V(4) == side ? V(5) : V(4);
                    int n = b * (m + 1) + a;
                    turned[b * m + a] = last ? (byte)1 : (byte)0;
                    node[n] = H(V(0));
                    node[n + 1] = H(last ? other : far);
                    node[n + m + 1] = H(side);
                    node[n + m + 2] = H(last ? far : other);
                }
            }
            levels[q] = (byte)level;
            starts[q] = heights.Count;
            heights.AddRange(node);
            across.AddRange(turned);
        }
        for (int q = 0; q < res * res; q++)
        {
            if (levels[q] != 0 || (q < skip.Length && skip[q] == 1))
                continue;
            int i = q / res * (res + 1) + q % res;
            float a = H(grid[i]), b = H(grid[i + 1]), c = H(grid[i + res + 1]), d = H(grid[i + res + 2]);
            // Its first triangle starts from the first corner, but where the diagonal comes from that one.
            bool last = verts[idx[6 * q]] != grid[i];
            levels[q] = 1;
            starts[q] = heights.Count;
            heights.AddRange(new[] { a, 0.5f * (a + b), b, 0.5f * (a + c), last ? 0.5f * (a + d) : 0.5f * (b + c), 0.5f * (b + d),
                c, 0.5f * (c + d), d });
            byte way = last ? (byte)1 : (byte)0;
            across.AddRange(new byte[] { way, way, way, way, 0, 0, 0, 0, 0 });
        }
        return new Godot.Collections.Array { levels, starts, heights.ToArray(), across.ToArray(), radius };
    }

    private static Box BoxOf(long iu, long iv, long ib)
    {
        long pile = Pile(ib);
        return new Box { U0 = JointU(iu, pile), U1 = JointU(iu + 1, pile), V0 = JointV(iv, iu, pile), V1 = JointV(iv + 1, iu, pile),
            A0 = Bed(ib), A1 = Bed(Above(ib)), Seed = Key(iu, iv, ib), Bed = Key(ib, 23, 1) };
    }

    private static (long, long, long) KeyAt(double u, double v, long ib)
    {
        long pile = Pile(ib), iu = FindU(u, pile);
        return (iu, FindV(v, iu, pile), ib);
    }

    private static bool Holds(Dictionary<(long, long, long), Cell> cells, double u, double v, long ib) =>
        cells.TryGetValue(KeyAt(u, v, ib), out Cell c) && c.Wall;

    /// <summary>Takes out of keys, the walls' cells, those of the walls too small to break into blocks: cells that touch are one
    /// wall.</summary>
    private void DropLone(Dictionary<(long, long, long), Cell> cells, List<(long, long, long)> keys)
    {
        var number = new Dictionary<(long, long, long), int>();
        var root = new int[keys.Count];
        for (int i = 0; i < root.Length; i++)
            number[keys[i]] = root[i] = i;
        int Root(int i)
        {
            while (root[i] != i)
                i = root[i] = root[root[i]];
            return i;
        }
        var ends = new bool[root.Length];
        for (int i = 0; i < root.Length; i++)
        {
            (long iu, long iv, long ib) = keys[i];
            Box b = BoxOf(iu, iv, ib);
            void Meet(double u, double v, long bed)
            {
                if (number.TryGetValue(KeyAt(u, v, bed), out int j))
                    root[Root(j)] = Root(i);
            }
            for (int k = 0; k < 4; k++)
            {
                double along = (k & 1) == 0 ? 0.25 : 0.75;
                double u = b.U0 + (b.U1 - b.U0) * along, v = b.V0 + (b.V1 - b.V0) * along;
                double du = k < 2 ? b.U0 - 1.0 : b.U1 + 1.0, dv = k < 2 ? b.V0 - 1.0 : b.V1 + 1.0;
                Meet(du, v, ib);
                Meet(u, dv, ib);
                ends[i] |= !SpotAt(du, v, out _) || !SpotAt(u, dv, out _);
                double across = b.V0 + (b.V1 - b.V0) * (k < 2 ? 0.25 : 0.75);
                Meet(u, across, Above(ib));
                Meet(u, across, Under(ib - 1));
            }
        }
        var steep = new long[root.Length];
        var open = new bool[root.Length];
        for (int i = 0; i < root.Length; i++)
        {
            steep[Root(i)] += cells[keys[i]].Steep;
            open[Root(i)] |= ends[i];
        }
        for (int i = root.Length - 1; i >= 0; i--)
        {
            if (steep[Root(i)] >= (open[Root(i)] ? LoneEnd : Lone) * QA)
                continue;
            cells[keys[i]].Wall = false;
            keys.RemoveAt(i);
        }
    }

    /// <summary>The joints' directions round that chunk: those of its region, whose rock they cross from end to end.</summary>
    private void Region(long nside, long ipix, double radius)
    {
        long n = Math.Min(nside, RegionNside);
        for (long k = nside; k > n; k >>= 1)
            ipix >>= 2;
        long per = n * n;
        int face = (int)(ipix / per);
        HealpixNative.Nest2Xy(ipix % per, out long ix, out long iy);
        Vector3 c = HealpixNative.FaceXYToVec(face, ix + 0.5, iy + 0.5, n);
        _axis = new Vector3(Math.Round(c.X * 1e9) / 1e9, Math.Round(c.Y * 1e9) / 1e9, Math.Round(c.Z * 1e9) / 1e9).Normalized();
        _radius = radius;
        uint seed = Key(ipix, face, 7);
        Vector3 a = _axis.Cross(Math.Abs(_axis.Y) < 0.99 ? Vector3.Up : Vector3.Right).Normalized(), b = _axis.Cross(a);
        double turn = Rnd(seed, 1) * Math.PI * 0.5, other = turn + Math.PI * (0.5 + 0.07 * (Rnd(seed, 2) - 0.5));
        _e1 = a * CanyonMath.Cos(turn) + b * CanyonMath.Sin(turn);
        _e2 = a * CanyonMath.Cos(other) + b * CanyonMath.Sin(other);
        _up = _axis;
        _skew = _e1.Dot(_e2);
        _fold1 = Rnd(seed, 3) * 2.0 * Math.PI; _fold2 = Rnd(seed, 4) * 2.0 * Math.PI; _fold3 = Rnd(seed, 5) * 2.0 * Math.PI;
    }

    /// <summary>How much higher than here the beds lie at (u, v) (m): they swell and dip by a few degrees. Level from end to end,
    /// they made a wall look built.</summary>
    private double Fold(double u, double v) => FoldAt(u, v, _fold1, _fold2, _fold3);

    private static double FoldAt(double u, double v, double f1, double f2, double f3) => 15.0 * CanyonMath.Sin((u + 0.35 * v) / 290.0 + f1)
        + 12.0 * CanyonMath.Sin((v - 0.4 * u) / 210.0 + f2) + 4.0 * CanyonMath.Sin((u + v) / 83.0 + f3);

    /// <summary>A point of the ground in the joints' frame: along them (m), and its altitude.</summary>
    private void Local(Vector3 p, out double u, out double v, out double alt)
    {
        double l = p.Length(), t = _radius / p.Dot(_axis);
        double x = p.Dot(_e1) * t, y = p.Dot(_e2) * t, k = 1.0 / (1.0 - _skew * _skew);
        u = (x - y * _skew) * k;
        v = (y - x * _skew) * k;
        alt = l - _radius;
    }

    private Vector3 Point(double u, double v, double alt, out Vector3 at)
    {
        Vector3 dir = (_axis * _radius + _e1 * u + _e2 * v).Normalized();
        at = dir * (_radius + alt);
        return dir;
    }

    // Where the joints and the beds run: never at the same distance, the joints straight through a few beds, one across a slab.
    private static double Bed(long i) => Thin(ThinOf(i));

    /// <summary>The thin beds, so many in the thickness of a cell: every joint between two cells is one of theirs. A third of them
    /// are one with the bed under them, some with two or three.</summary>
    private const int Thins = 8;

    private static double Thin(long i) => (i + 0.6 * (Rnd(Key(i, 41, 3), 0) - 0.5)) * (CellH / Thins);

    private static long ThinOf(long bed) => bed * Thins + (long)(5.0 * Rnd(Key(bed, 11, 3), 0)) - 2;

    private static bool Fused(long i) => Rnd(Key(i, 41, 3), 1) < 0.45 && i != ThinOf((long)Math.Round(i / (double)Thins));

    private static long FindThin(double a)
    {
        long i = (long)Math.Floor(a / (CellH / Thins));
        while (a < Thin(i)) i--;
        while (a >= Thin(i + 1)) i++;
        while (Fused(i)) i--;
        return i;
    }

    /// <summary>The first of the beds whose joints bed ib shares: with new ones in each, the wall was laid like bricks.</summary>
    private static long Pile(long ib)
    {
        while (Rnd(Key(ib, 29, 3), 0) >= 0.36) ib--;
        return ib;
    }

    private static double JointU(long i, long pile) =>
        (i + 0.5 * (Rnd(Key(i, pile, 5), 0) - 0.5) + Rnd(Key(pile, 17, 5), 1)) * CellU;

    private static double JointV(long i, long iu, long pile) =>
        (i + 0.5 * (Rnd(Key(i, iu * 7919 + pile, 9), 0) - 0.5) + Rnd(Key(pile, iu, 9), 1)) * CellV;

    /// <summary>Whether bed i is one with the bed under it: a few are twice, three times as thick as the others.</summary>
    private static bool Welded(long i) => Rnd(Key(i, 31, 3), 0) < 0.34;

    /// <summary>The bed that has i in it, and the next one over bed i.</summary>
    private static long Under(long i)
    {
        while (Welded(i)) i--;
        return i;
    }

    private static long Above(long i)
    {
        do i++; while (Welded(i));
        return i;
    }

    private static long FindBed(double a)
    {
        long i = (long)Math.Floor(a / CellH);
        while (a < Bed(i)) i--;
        while (a >= Bed(i + 1)) i++;
        return Under(i);
    }

    private static long FindU(double u, long pile)
    {
        long i = (long)Math.Floor(u / CellU - Rnd(Key(pile, 17, 5), 1));
        while (u < JointU(i, pile)) i--;
        while (u >= JointU(i + 1, pile)) i++;
        return i;
    }

    private static long FindV(double v, long iu, long pile)
    {
        long i = (long)Math.Floor(v / CellV - Rnd(Key(pile, iu, 9), 1));
        while (v < JointV(i, iu, pile)) i--;
        while (v >= JointV(i + 1, iu, pile)) i++;
        return i;
    }

    /// <summary>The triangle t of idx is one of the ground (not of a quad that finer ones replace).</summary>
    private bool Kept(int t) => t / 6 >= _skip.Length || _skip[t / 6] != 1;

    /// <summary>The points of the triangles in the joints' frame, four numbers each: along them, the altitude, the altitude in the
    /// beds.</summary>
    private long[] Places(Vector3[] verts, int[] idx, Vector3 centre)
    {
        var at = new long[verts.Length * 4];
        var known = new bool[verts.Length];
        for (int t = 0; t + 2 < idx.Length; t += 3)
        {
            if (!Kept(t))
                continue;
            foreach (int i in new ReadOnlySpan<int>(idx, t, 3))
            {
                if (known[i])
                    continue;
                known[i] = true;
                Local(centre + verts[i], out double u, out double v, out double a);
                at[4 * i] = (long)Math.Round(u * Q); at[4 * i + 1] = (long)Math.Round(v * Q); at[4 * i + 2] = (long)Math.Round(a * Q);
                at[4 * i + 3] = (long)Math.Round((a - Fold(u, v)) * Q);
            }
        }
        return at;
    }

    /// <summary>The triangles as points, in the cells they fall in. walls: only the steep ones, summed, to find the
    /// cells of the walls; then all of them, kept, in those cells.</summary>
    private void Gather(long[] at, int[] idx, Dictionary<(long, long, long), Cell> cells, bool walls)
    {
        // The cell of the last point, its bounds: the next one is mostly in it too.
        double u0 = 0.0, u1 = -1.0, v0 = 0.0, v1 = 0.0, b0 = 0.0, b1 = 0.0;
        Cell cell = null;
        for (int t = 0; t + 2 < idx.Length; t += 3)
        {
            if (!Kept(t))
                continue;
            int i0 = idx[t], i1 = idx[t + 1], i2 = idx[t + 2];
            // Always from the same corner, whatever the one the triangle was written from.
            if (After(at, i0, i1)) (i0, i1) = (i1, i0);
            if (After(at, i1, i2)) (i1, i2) = (i2, i1);
            if (After(at, i0, i1)) (i0, i1) = (i1, i0);
            long ax = at[4 * i0], ay = at[4 * i0 + 1], az = at[4 * i0 + 2], ab = at[4 * i0 + 3];
            long bx = at[4 * i1], by = at[4 * i1 + 1], bz = at[4 * i1 + 2], bb = at[4 * i1 + 3];
            long cx = at[4 * i2], cy = at[4 * i2 + 1], cz = at[4 * i2 + 2], cb = at[4 * i2 + 3];
            // The joints' frame leans by _skew: near enough square for a slope.
            double px = (bx - ax) / Q, py = (by - ay) / Q, pz = (bz - az) / Q, qx = (cx - ax) / Q, qy = (cy - ay) / Q, qz = (cz - az) / Q;
            double nx = py * qz - pz * qy, ny = pz * qx - px * qz, nz = px * qy - py * qx;
            double twice = Math.Sqrt(nx * nx + ny * ny + nz * nz);
            if (twice < 1e-3)
                continue;
            double k = nz < 0.0 ? -1.0 / twice : 1.0 / twice;
            nx *= k; ny *= k; nz *= k;
            bool steep = nz < WallCos;
            if (walls && !steep)
                continue;
            double rx = qx - px, ry = qy - py, rz = qz - pz;
            double longest = Math.Sqrt(Math.Max(px * px + py * py + pz * pz,
                Math.Max(qx * qx + qy * qy + qz * qz, rx * rx + ry * ry + rz * rz)));
            int n = Math.Clamp((int)Math.Ceiling(Math.Max(Math.Sqrt(twice) / SampleM, longest / LongM)), 1, 24);
            var s = new Sample { Nx = (int)Math.Round(nx * QN), Ny = (int)Math.Round(ny * QN), Nz = (int)Math.Round(nz * QN),
                W = Math.Max((int)Math.Round(0.5 * twice / (n * n) * QA), 1), Vertex = i0 };
            for (int i = 0; i < n; i++)
            {
                for (int j = 0; j < 2 * (n - i) - 1; j++)
                {
                    // The middles of the n² triangles it parts into, in thirds of a step.
                    int up = j & 1, h = j >> 1;
                    long b = 3 * h + 1 + up, c = 3 * i + 1 + up, a = 3 * n - b - c;
                    long d = 3 * n;
                    s.X = (int)((ax * a + bx * b + cx * c) / d);
                    s.Y = (int)((ay * a + by * b + cy * c) / d);
                    s.A = (int)((az * a + bz * b + cz * c) / d);
                    s.B = (int)((ab * a + bb * b + cb * c) / d);
                    double u = s.X / Q, v = s.Y / Q, bed = s.B / Q;
                    if (u < u0 || u >= u1 || v < v0 || v >= v1 || bed < b0 || bed >= b1)
                    {
                        long ib = FindBed(bed), pile = Pile(ib), iu = FindU(u, pile), iv = FindV(v, iu, pile);
                        u0 = JointU(iu, pile); u1 = JointU(iu + 1, pile); v0 = JointV(iv, iu, pile); v1 = JointV(iv + 1, iu, pile);
                        b0 = Bed(ib); b1 = Bed(Above(ib));
                        if (!cells.TryGetValue((iu, iv, ib), out cell) && walls)
                            cells[(iu, iv, ib)] = cell = new Cell();
                    }
                    if (walls)
                    {
                        cell.Steep += s.W; cell.Sx += (long)s.X * s.W; cell.Sy += (long)s.Y * s.W; cell.Sa += (long)s.A * s.W;
                    }
                    else
                    {
                        Mark(s);
                        if (cell != null && cell.Wall)
                            cell.In.Add(s);
                    }
                }
            }
        }
    }

    private void Mark(in Sample s)
    {
        var key = (s.X >> SpotBits, s.Y >> SpotBits);
        const int half = 1 << (SpotBits - 1), all = (1 << SpotBits) - 1;
        long x = (s.X & all) - half, y = (s.Y & all) - half, off = x * x + y * y;
        ref Spot spot = ref CollectionsMarshal.GetValueRefOrAddDefault(_spots, key, out bool there);
        if (!there)
            spot = new Spot { Low = s.A, Off = long.MaxValue };
        spot.Low = Math.Min(spot.Low, s.A);
        // At the same distance, the first of them by its numbers: never the first met.
        ref readonly Sample b = ref spot.At;
        if (off < spot.Off || (off == spot.Off && (s.A, s.X, s.Y, s.Nz, s.Nx, s.Ny).CompareTo((b.A, b.X, b.Y, b.Nz, b.Nx, b.Ny)) < 0))
        {
            spot.Off = off;
            spot.At = s;
        }
    }

    private bool SpotAt(double x, double y, out Spot spot) =>
        _spots.TryGetValue(((int)Math.Round(x * Q) >> SpotBits, (int)Math.Round(y * Q) >> SpotBits), out spot);

    private static bool After(long[] at, int i, int j)
    {
        for (int k = 0; k < 3; k++)
        {
            if (at[4 * i + k] != at[4 * j + k])
                return at[4 * i + k] > at[4 * j + k];
        }
        return false;
    }

    /// <summary>A cell of the rock with the ground that crosses it: a block, or its eight parts.</summary>
    private void Break(List<Sample> ground, Box box, bool foot, Vector3 centre, List<float> o)
    {
        int steep = (int)(WallCos * QN);
        long w = 0, sx = 0, sy = 0, sa = 0, sb = 0, nx = 0, ny = 0, nz = 0;
        int top = int.MinValue, low = int.MaxValue;
        foreach (Sample s in ground)
        {
            top = Math.Max(top, s.A); low = Math.Min(low, s.A);
            if (s.Nz >= steep)
                continue;
            w += s.W; sx += (long)s.X * s.W; sy += (long)s.Y * s.W; sa += (long)s.A * s.W; sb += (long)s.B * s.W;
            nx += (long)s.Nx * s.W; ny += (long)s.Ny * s.W; nz += (long)s.Nz * s.W;
        }
        double tall = box.A1 - box.A0;
        if (w < 0.06 * (box.V1 - box.V0) * tall * QA)
            return;
        double across = Math.Sqrt((double)nx * nx + (double)ny * ny);
        if (across < 1e-3 * QN)
            return;  // two walls back to back
        // The wall there: its middle, the way out of it on the level, how far it goes back a metre up.
        double mx = sx / (double)w / Q, my = sy / (double)w / Q, ma = sa / (double)w / Q, fold = ma - sb / (double)w / Q;
        double dx = nx / across, dy = ny / across, lean = Math.Clamp(nz / across, 0.0, 1.3);
        double t0 = double.MaxValue, t1 = double.MinValue, swell = 0.0;
        foreach (Sample s in ground)
        {
            if (s.Nz >= steep)
                continue;
            double x = s.X / Q - mx, y = s.Y / Q - my, t = x * -dy + y * dx;
            t0 = Math.Min(t0, t); t1 = Math.Max(t1, t);
            swell = Math.Max(swell, x * dx + y * dy + lean * (s.A / Q - ma));
        }
        if (box.Level < Levels - 1 && (Rnd(box.Seed, 3) >= Whole[box.Level] || swell > 1.5 + 0.24 * tall))
        {
            Split(ground, box, foot, centre, o);
            return;
        }
        if (box.Level > 0 && Rnd(box.Seed, 4) < 0.05)
            return;  // it fell
        // Its ledge is the ground's where the ground ends (a rim, a bench), its foot goes down to what it stands on.
        double bed0 = box.A0 + fold, bed1 = box.A1 + fold;
        double a1 = Math.Min(bed1 - 0.14 * tall * Rnd(box.Seed, 5) * Rnd(box.Seed, 13), top / Q + 0.4 * Rnd(box.Seed, 5));
        double a0 = Math.Min(bed0 - (foot ? 0.25 : 0.10) * tall, low / Q - 0.8);
        // A little into its neighbours: what parts them is their worn edges, not a gap.
        double wide = 0.52 * (t1 - t0) + 0.4 + 0.5 * Rnd(box.Seed, 6);
        if (wide < 1.0 || a1 - Math.Max(bed0, low / Q) < 1.0)
            return;
        double half = 0.5 * (a1 - a0), mid = a0 + half, run = lean * (a1 - Math.Max(a0, low / Q));
        bool loose = Rnd(box.Seed, 7) < 0.10;
        // Some beds stick out all along, the wall comes and goes in buttresses, its foot is worn back under it.
        double jut = 0.45 * Rnd(box.Seed, 8) + 0.55 * Rnd(box.Bed, 9) + (loose ? 0.3 : 0.0);
        double buttress = 1.0 + CanyonMath.Sin(mx / 34.0 + _fold1) * CanyonMath.Sin(my / 29.0 + _fold2);
        double front = 0.42 * run + Math.Min(0.75 * swell, 1.0 + 0.25 * tall) + 0.4 + 0.6 * Give(wide)
            + (foot ? 0.3 : 1.0) * (jut * jut * Math.Min(0.6 * wide, 8.0) + 1.4 * buttress);
        double deep = 0.5 * (front + 0.6 * run + 2.0 + 0.4 * wide), off = front - deep - lean * (mid - ma), along = 0.5 * (t0 + t1);
        // Where its front finds the ground a little lower, it goes down to it: none hangs over the scree.
        double under = a0, reach = off + deep;
        for (int k = -1; k <= 1; k++)
        {
            double side = along + 0.8 * k * wide;
            if (SpotAt(mx + dx * reach - dy * side, my + dy * reach + dx * side, out Spot spot))
                under = Math.Min(under, spot.Low / Q - 0.6);
        }
        if (a0 - under < (foot ? 1.3 : 0.5) * tall + 3.0)
            a0 = under;
        half = 0.5 * (a1 - a0); mid = a0 + half;
        if (foot && box.Level < 2)
            Fall(box, mx, my, dx, dy, along, wide, reach, centre, o);
        Point(mx + dx * off - dy * along, my + dy * off + dx * along, mid, out Vector3 at);
        at -= centre;
        double yaw = CanyonMath.Atan2(dy, dx) + (Rnd(box.Seed, 9) - 0.5) * (loose ? 0.40 : 0.20);
        double lean1 = (Rnd(box.Seed, 10) - 0.5) * (loose ? 0.14 : 0.05), lean2 = (Rnd(box.Seed, 11) - 0.5) * (loose ? 0.14 : 0.05);
        // Straight back into the rock until nothing of it shows.
        Vector3 back = -(_e1 * dx + _e2 * dy).Normalized() * (front + 0.6 * run + swell + 1.0);
        o.Add((float)at.X); o.Add((float)at.Y); o.Add((float)at.Z);
        o.Add((float)deep); o.Add((float)wide); o.Add((float)half);
        o.Add((float)yaw); o.Add((float)lean1); o.Add((float)lean2);
        o.Add((float)Rnd(box.Seed, 12));
        o.Add((float)back.X); o.Add((float)back.Y); o.Add((float)back.Z);
        o.Add(Nearest(ground, mx, my, ma));
        o.Add((float)(mx + dx * off - dy * along)); o.Add((float)(my + dy * off + dx * along)); o.Add((float)mid);
    }

    /// <summary>What fell from the wall over that foot: up to three blocks on the scree in front, the nearer the more. None that
    /// would leave no way, were there one like it before the wall across; nor where the chunk ends before one can tell.</summary>
    private void Fall(in Box box, double x, double y, double dx, double dy, double along, double wide, double reach, Vector3 centre,
        List<float> o)
    {
        for (int k = 0; k < 3; k++)
        {
            uint seed = Mix(box.Seed, 60 + k);
            double far = reach + 4.0 + 38.0 * Rnd(seed, 0) * Rnd(seed, 1), side = along + 1.2 * wide * (2.0 * Rnd(seed, 2) - 1.0);
            double px = x + dx * far - dy * side, py = y + dy * far + dx * side;
            // Few are large.
            double size = 1.3 + 6.0 * Rnd(seed, 4) * Rnd(seed, 5);
            bool narrow = false;
            for (double on = 5.0; on < far - reach + 2.4 * size + 11.0 && !narrow; on += 5.0)
                narrow = !SpotAt(px + dx * on, py + dy * on, out Spot there) || there.At.Nz < WallCos * QN;
            if (narrow || Rnd(seed, 3) > 0.62 || !SpotAt(px, py, out Spot spot) || spot.At.Nz < WallCos * QN
                || !_taken.Add((spot.At.X >> SpotBits, spot.At.Y >> SpotBits)))
                continue;
            Sample s = spot.At;
            // It lies along the slope, a third of it in the stones.
            double high = size * (0.55 + 0.5 * Rnd(seed, 6)), broad = size * (0.8 + 0.5 * Rnd(seed, 7));
            double length = size * (0.8 + 0.8 * Rnd(seed, 8));
            Point(s.X / Q, s.Y / Q, s.A / Q + 0.38 * high, out Vector3 at);
            at -= centre;
            double tilt = Math.Max(s.Nz / QN, 0.5);
            Vector3 down = -_up * (2.2 * high);
            o.Add((float)at.X); o.Add((float)at.Y); o.Add((float)at.Z);
            o.Add((float)high); o.Add((float)broad); o.Add((float)length);
            o.Add((float)(Fallen + 2.0 * Math.PI * Rnd(seed, 9)));
            o.Add((float)(s.Nx / QN / tilt + 0.5 * (Rnd(seed, 10) - 0.5))); o.Add((float)(s.Ny / QN / tilt + 0.5 * (Rnd(seed, 11) - 0.5)));
            o.Add((float)Rnd(seed, 12));
            o.Add((float)down.X); o.Add((float)down.Y); o.Add((float)down.Z);
            o.Add(s.Vertex);
            o.Add((float)(s.X / Q)); o.Add((float)(s.Y / Q)); o.Add((float)(s.A / Q + 0.38 * high));
        }
    }

    private static float Nearest(List<Sample> ground, double x, double y, double a)
    {
        double best = 1e18;
        int v = 0;
        foreach (Sample s in ground)
        {
            double dx = s.X / Q - x, dy = s.Y / Q - y, da = s.A / Q - a, d = dx * dx + dy * dy + da * da;
            if (d < best) { best = d; v = s.Vertex; }
        }
        return v;
    }

    private void Split(List<Sample> ground, Box box, bool foot, Vector3 centre, List<float> o)
    {
        // A bed parts mostly one way: into pillars, into slabs, or into eight.
        double way = Rnd(box.Seed, 14) < 0.7 ? Rnd(box.Bed, 1) : Rnd(box.Seed, 15);
        bool upright = way < 0.72, flat = way > 0.42;
        double um = upright ? box.U0 + (box.U1 - box.U0) * (0.36 + 0.28 * Rnd(box.Seed, 20)) : double.MaxValue;
        double am = flat ? box.A0 + (box.A1 - box.A0) * (0.36 + 0.28 * Rnd(box.Seed, 21)) : double.MaxValue;
        // Each half's own joints: the parts of two beds do not line up.
        var vm = new double[4];
        for (int k = 0; k < 4; k++)
            vm[k] = upright ? box.V0 + (box.V1 - box.V0) * (0.34 + 0.32 * Rnd(box.Seed, 22 + k)) : double.MaxValue;
        var parts = new List<Sample>[8];
        foreach (Sample s in ground)
        {
            int k = (s.X / Q >= um ? 1 : 0) + (s.B / Q >= am ? 2 : 0);
            k += s.Y / Q >= vm[k] ? 4 : 0;
            (parts[k] ??= new List<Sample>()).Add(s);
        }
        for (int k = 0; k < 8; k++)
        {
            if (parts[k] == null)
                continue;
            bool u = (k & 1) != 0, a = (k & 2) != 0, v = (k & 4) != 0;
            var b = new Box { U0 = u ? um : box.U0, U1 = u ? box.U1 : Math.Min(um, box.U1), A0 = a ? am : box.A0,
                A1 = a ? box.A1 : Math.Min(am, box.A1), V0 = v ? vm[k & 3] : box.V0, V1 = v ? box.V1 : Math.Min(vm[k & 3], box.V1),
                Seed = Mix(box.Seed, 40 + k), Bed = Mix(box.Bed, a ? 3 : 2), Level = box.Level + 1 };
            Break(parts[k], b, foot && !a, centre, o);
        }
    }

    // ---- the shape of a block -------------------------------------------------------------------------------------------

    /// <summary>A block in the chunk's frame: its points, their normals, how far each is from the nearest joint between its beds
    /// (0 in it, 1 where the bed's face starts, 2 far on it; on the block's top 1 at the edge, 3 in the middle), how far round the
    /// block (m), its triangles (anticlockwise seen from outside).</summary>
    private sealed class Shape
    {
        public readonly List<Vector3> P = new();
        public readonly List<float> Off = new(), Round = new();
        public readonly List<int> Idx = new();
        public Vector3[] N;
        public Vector3 Back;
        public float Number;
    }

    /// <summary>Detail 0: rough faces; 1: the beds and the joints worn between them; 2: the beds' steps, from afar; and Solid, what
    /// a player meets: 1 over its joints.</summary>
    private const int Solid = 3;

    /// <summary>A column of a block's outline on one of its beds: where it stands (out of the wall, along it, this much further
    /// along a metre up), the way out of the block there, how far back the bed is, from what height to what height it goes, how much
    /// its edges are worn there; Open: 1 in a crack, 0 elsewhere.</summary>
    private struct Column
    {
        public double X, Y, Slant, Ox, Oy, Back, Foot, Head, Worn, Open;
    }

    /// <summary>How far under its place joint i of the thin beds waves at (u, v) (m).</summary>
    private static double Wave(long i, double u, double v)
    {
        uint h = Key(i, 47, 3);
        return 0.75 * CanyonMath.Sin(u / 17.0 + 6.0 * Rnd(h, 0)) * CanyonMath.Sin(v / 14.0 + 6.0 * Rnd(h, 1))
            + 0.30 * CanyonMath.Sin((u - v) / 5.3 + 6.0 * Rnd(h, 2));
    }

    /// <summary>How far back thin bed i stands at (u, v), 0 to 1: some stick out from end to end, all come and go, a few are
    /// hollowed deep under the next.</summary>
    private static double Recess(long i, double u, double v)
    {
        uint h = Key(i, 53, 3);
        double come = 0.5 + 0.5 * CanyonMath.Sin(u / 14.0 + 6.0 * Rnd(h, 0)) * CanyonMath.Sin(v / 12.0 + 6.0 * Rnd(h, 1));
        double hollow = Math.Clamp(4.0 * (come * (0.7 + 0.5 * Rnd(h, 3)) - 0.72), 0.0, 1.0);
        return 0.25 * Rnd(h, 2) + 0.35 * come + 0.40 * hollow;
    }

    /// <summary>The most a bed stands back on a block so wide (m).</summary>
    private static double Give(double wide) => Math.Min(4.5, 0.36 * wide);

    /// <summary>
    /// The block of a pack at that detail. Its outline is cut at the corners, now and then right across, its front parted by a few
    /// cracks; the thin beds of the rock run through it as through its neighbours, each swelling between two joints that wave, meet
    /// and die out, its corners more or less worn, broken a little beside the cracks into pieces that stand more or less back; its
    /// lip is round. All details go through the same points: what is drawn is where a player meets it, but for the depth of the
    /// joints and the cracks.
    /// </summary>
    private static Shape Build(float[] pack, int block, int detail)
    {
        int k = Head + Stride * block, n = 0;
        Vector3 V(int i) => new(pack[i], pack[i + 1], pack[i + 2]);
        double deep = pack[k + 3], wide = pack[k + 4], half = pack[k + 5], u0 = pack[k + 14], v0 = pack[k + 15], a0 = pack[k + 16];
        double cy = CanyonMath.Cos(pack[k + 6]), sy = CanyonMath.Sin(pack[k + 6]), give = Give(wide);
        uint seed = Key(BitConverter.SingleToInt32Bits(pack[k + 9]), 71, 13);
        double R() => Rnd(seed, n++);
        double Fold(double u, double v) => FoldAt(u, v, pack[9], pack[10], pack[11]);
        double fold = Fold(u0, v0);
        // The outline: its corners, the cracks of its front and how far back the panels between them stand, at their two ends.
        double Cut(bool gone, double of) => Math.Min(gone ? (0.3 + 0.45 * R()) * of : 0.8 + Math.Min(0.35 * of, 6.0) * R(), 0.65 * of);
        double broken = R(), sound = R() < 0.34 ? 0.4 : 1.0;  // of sound rock: few joints but near its top, large even faces
        double x0 = Cut(broken < 0.45, deep), y0 = Cut(broken < 0.45, wide), x1 = Cut(broken > 0.60, deep), y1 = Cut(broken > 0.60, wide);
        int panels = Math.Clamp((int)(2.0 * wide / (sound < 1.0 ? 22.0 : 13.0)), 0, 2) + 1;
        double piece = (2.0 * wide - y0 - y1) / panels, gape = Math.Min(0.35, 0.1 * piece);
        var split = new double[panels - 1];
        for (int c = 0; c < split.Length; c++)
            split[c] = y0 - wide + piece * (c + 1.0 + 0.5 * (R() - 0.5));
        var set = new double[panels, 2];
        for (int c = 0; c < panels; c++)
        {
            double behind = 0.45 * give * R() * R(), turn = 0.35 * give * (R() - 0.5);
            set[c, 0] = Math.Max(behind + turn, 0.0);
            set[c, 1] = Math.Max(behind - turn, 0.0);
        }
        // The joints that cross it, from under to over it.
        double low = a0 - half - fold, top = a0 + half - fold, lip = Math.Min(0.6 + 4.0 * R() * R(), 0.35 * half);
        double under = Math.Min(0.3 + 1.2 * R(), 0.2 * deep), crown = Math.Min(0.06 * wide, 1.2) * R();
        var joints = new List<long>();
        long first = FindThin(low);
        for (long i = first + 1; Thin(i) < top - lip - 0.8; i++)
        {
            double kept = sound == 1.0 ? 1.0 : Thin(i) > top - 0.6 * half ? 0.85 : 0.2;
            if (Thin(i) > low + 1.0 && !Fused(i) && Rnd(Mix(seed, 90), (int)i) < kept)
                joints.Add(i);
        }
        int beds = joints.Count + 1;
        double dip0 = Fold(u0 - sy * -wide, v0 + cy * -wide) - fold, dip1 = Fold(u0 - sy * wide, v0 + cy * wide) - fold;
        double highest = Math.Max(Math.Max(dip0, dip1), 0.0);
        Column Stand(int b, double x, double y, double ox, double oy, double more, double slant = 0.0, double worn = 0.5)
        {
            double u = u0 + cy * x - sy * y, v = v0 + sy * x + cy * y, dip = Fold(u, v) - fold;
            double drop = b == beds - 1 ? 0.12 * wide * worn * worn : 0.0;
            double over = half + Math.Max(dip - highest - drop, -0.4 * half), high = over - lip - 0.5;
            double Joint(int j) => Thin(joints[j]) + fold - a0 + dip + Wave(joints[j], u, v);
            // Over the joint before it and under the lip.
            double At(int j) => Math.Clamp(j > 0 ? Math.Max(Joint(j), Joint(j - 1) + 0.3) : Joint(j),
                0.5 - half + 0.1 * j, high - 0.1 * (beds - 1 - j));
            var c = new Column { X = x, Y = y, Ox = ox, Oy = oy, Worn = 0.5 + worn };
            c.Foot = b == 0 ? -half : At(b - 1);
            c.Head = b == beds - 1 ? over : At(b);
            c.Back = more + 0.6 * give * sound * Recess(b == 0 ? first : joints[b - 1], u, v);
            c.Slant = slant / Math.Max(c.Head - c.Foot, 1.0);
            return c;
        }
        // Each crack runs through a few beds on end.
        var runs = new (double from, double to, double open)[split.Length];
        for (int c = 0; c < split.Length; c++)
        {
            double from = beds * (1.3 * R() - 0.5);
            runs[c] = (from, from + Math.Max(0.35 * beds, 1.5) + 0.5 * beds * R(), 0.1 + 0.7 * R() * R());
        }
        // Each bed's own columns.
        var lines = new Column[beds][];
        for (int b = 0; b < beds; b++)
        {
            var line = new List<Column>();
            double Worn(double cut) => Math.Min(cut * (0.5 + 1.2 * R()), cut + 0.2 * piece);
            double c0 = Worn(y0), c1 = Worn(y1), d0 = x0 * c0 / y0, d1 = x1 * c1 / y1, back = 0.35 * give * sound * R() * R();
            if (b > 0 && b == beds - 1)
                back += 0.9 * give * R() * R();
            line.Add(Stand(b, -deep, -wide, 0.0, -1.0, back));
            double e0 = R(), e1 = R(), e2 = R(), e3 = R();
            line.Add(Stand(b, deep - d0 - set[0, 0], -wide, 0.35, -0.9, back, 0.0, e0));
            line.Add(Stand(b, deep - set[0, 0], c0 - wide, 0.9, -0.4, back, 0.0, e1));
            for (int c = 0; c < panels; c++)
            {
                // A wide panel is never even.
                double from = c == 0 ? c0 - wide : split[c - 1], to = c == panels - 1 ? wide - c1 : split[c];
                double knee = 0.35 + 0.3 * R(), bent = 0.5 * give * (R() - 0.3), w0 = R(), w1 = R(), w2 = R();
                double front = deep - set[c, 0] + (set[c, 0] - set[c, 1]) * knee - bent;
                if (piece > 8.0)
                    line.Add(Stand(b, front, from + (to - from) * knee, 1.0, 0.0, back, 0.0, w0));
                if (c == panels - 1)
                    break;
                // Where the crack does not run, nothing shows where it would.
                double y = split[c] + (R() < 0.6 ? 0.0 : 0.5 * piece * (R() - 0.5));
                double slant = Math.Min(0.3 * piece, 1.5) * (2.0 * R() - 1.0), other = 0.6 * give * R() * R();
                double open = b + 0.5 > runs[c].from && b + 0.5 < runs[c].to ? Math.Min(runs[c].open, 0.3 * deep) : 0.0;
                double next = open > 0.0 ? other : back;
                line.Add(Stand(b, deep - set[c, 1], y - gape, 1.0, 0.0, back, slant, w1));
                if (detail < 2)
                {
                    double bottom = Math.Max(set[c, 1] + back, set[c + 1, 0] + next) + open;
                    Column crack = Stand(b, deep - bottom, y, 1.0, 0.0, 0.0, slant, 0.5 * (w1 + w2));
                    crack.Open = open > 0.0 ? 1.0 : 0.0;
                    line.Add(crack);
                }
                back = next;
                line.Add(Stand(b, deep - set[c + 1, 0], y + gape, 1.0, 0.0, back, slant, w2));
            }
            line.Add(Stand(b, deep - set[panels - 1, 1], wide - c1, 0.9, 0.4, back, 0.0, e2));
            line.Add(Stand(b, deep - d1 - set[panels - 1, 1], wide, 0.35, 0.9, back, 0.0, e3));
            line.Add(Stand(b, -deep, wide, 0.0, 1.0, back));
            lines[b] = line.ToArray();
        }
        // Met or from afar, a column or a joint is worth its faces from this far (m) off what would be there without it.
        double least = detail == 2 ? 2.0 : detail == Solid ? 0.25 : 0.0;
        if (least > 0.0)
            Thinned(lines, 0.7 * least);
        var s = new Shape { Back = V(k + 10), Number = pack[k + 9] };
        bool lies = pack[k + 6] > 0.5 * Fallen, rough = detail == 0;
        Frame(pack, k, cy, sy, lies, out Vector3 at, out Vector3 ax, out Vector3 ay, out Vector3 az);
        int columns = lines[0].Length, across = rough ? 2 * columns - 1 : columns, rows = 0;
        var row = new (double x, double y, double z, double off)[columns];
        void Point(double x, double y, double z, double off)
        {
            s.P.Add(at + ax * (float)x + ay * (float)y + az * (float)z);
            s.Off.Add((float)off);
            // Its faces unrolled, the sides on from the front.
            s.Round.Add((float)(y + (lies ? z : y / wide * (deep - x))));
        }
        // off: 0 deep in a joint, 1 at the edge of a bed's face, 2 on it.
        void Row(Column[] line, double off, Func<Column, (double z, double inset)> of)
        {
            for (int c = 0; c < columns; c++)
            {
                Column l = line[c];
                (double z, double inset) = of(l);
                row[c] = (l.X - l.Ox * inset, l.Y - l.Oy * inset + l.Slant * (z - 0.5 * (l.Foot + l.Head)), z, off * (1.0 - l.Open));
            }
            for (int c = 0; c < columns; c++)
            {
                var a = row[c];
                Point(a.x, a.y, a.z, a.off);
                if (!rough || c + 1 == columns)
                    continue;
                // Between two columns the face swells a little.
                var b = row[c + 1];
                double x = b.x - a.x, y = b.y - a.y, l = Math.Max(Math.Sqrt(x * x + y * y), 0.1);
                double swell = Math.Min(0.03 * l, 0.12) * R() / l;
                Point(0.5 * (a.x + b.x) + y * swell, 0.5 * (a.y + b.y) - x * swell, 0.5 * (a.z + b.z), 0.5 * (a.off + b.off));
            }
            rows++;
        }
        static double Edge(in Column c) => Math.Clamp(0.26 * c.Worn * (c.Head - c.Foot), 0.02, 1.4);
        // Near, a bed's face is a little hollow to its edges: a player meets it no further in than what he sees.
        double Hollow(in Column c) => rough ? Math.Min(0.04 * (c.Head - c.Foot), 0.25) : 0.0;
        bool even = false;
        Row(lines[0], 1.0, c => (-half, c.Back + under));
        for (int b = 0; b < beds; b++)
        {
            Column[] line = lines[b];
            double rise = b == 0 ? 1.6 : 0.7, ends = b + 1 == beds ? lip + 0.1 : 0.0;
            // Its upper edge more worn than the one that hangs over the next bed.
            if (!even)
                Row(line, 1.0, c => (Math.Min(c.Foot + rise * Edge(c), c.Head - ends), c.Back + Hollow(c)));
            if (rough)
                Row(line, 2.0, c => (Math.Min(0.48 * c.Foot + 0.52 * c.Head, c.Head - ends + 0.05), c.Back));
            if (b + 1 == beds)
            {
                Row(line, 1.0, c => (c.Head - lip, c.Back));
                if (detail < 2)
                    Row(line, 1.0, c => (c.Head - 0.3 * lip, c.Back + 0.25 * lip));
                Row(line, 1.0, c => (c.Head, c.Back + 0.85 * lip));
                break;
            }
            var joint = new Column[columns];
            double step = 0.0;
            for (int c = 0; c < columns; c++)
            {
                Column a = line[c], o = lines[b + 1][c];
                step = Math.Max(step, Math.Abs(a.X - a.Ox * a.Back - o.X + o.Ox * o.Back) + 0.5 * Math.Abs(a.Y - o.Y));
                double worn = Recess(joints[b] + 977, 2.0 * (u0 - sy * a.Y), 2.0 * (v0 + cy * a.Y));
                // The joint: behind both, deep here, a hair's crack there.
                double y = 0.5 * (a.Y + a.Slant * 0.5 * (a.Head - a.Foot) + o.Y - o.Slant * 0.5 * (o.Head - o.Foot));
                joint[c] = a with { X = 0.5 * (a.X + o.X), Y = y, Slant = 0.0,
                    Head = 0.5 * (a.Head + o.Foot), Back = Math.Max(a.Back, o.Back), Open = Math.Clamp(1.8 * worn - 0.6, 0.0, 1.0) };
            }
            even = step < least;
            if (even)
            {
                Row(joint, 1.0, c => (c.Head, c.Back));
                continue;
            }
            Row(line, 1.0, c => (c.Head - 1.3 * Edge(c), c.Back + Hollow(c)));
            if (detail < 2)
                Row(joint, 0.35, c => (c.Head, c.Back + Hollow(c) + 0.04 + 0.9 * c.Open));
        }
        for (int q = 0; q + 1 < rows; q++)
        {
            for (int c = 0; c + 1 < across; c++)
            {
                int a = q * across + c;
                s.Idx.AddRange(new[] { a, a + 1, a + across + 1, a, a + across + 1, a + across });
            }
        }
        void Close(int from, double z, bool over)
        {
            Point(-0.5 * deep, 0.0, z, over ? 3.0 : 1.0);
            int mid = s.P.Count - 1;
            for (int c = 0; c < across; c++)
            {
                int a = from + c, b = from + (c + 1) % across;
                s.Idx.AddRange(over ? new[] { mid, a, b } : new[] { mid, b, a });
            }
        }
        Close((rows - 1) * across, 0.5 * (lines[^1][0].Head + lines[^1][^1].Head) + crown, true);
        if (detail != 2)
            Close(0, -half, false);  // from afar what faces down is never seen
        s.N = new Vector3[s.P.Count];
        for (int t = 0; t < s.Idx.Count; t += 3)
        {
            // By their areas: a face stays flat to its edges, which are round.
            int a = s.Idx[t], b = s.Idx[t + 1], c = s.Idx[t + 2];
            Vector3 area = (s.P[b] - s.P[a]).Cross(s.P[c] - s.P[a]);
            s.N[a] += area; s.N[b] += area; s.N[c] += area;
        }
        for (int i = 0; i < s.N.Length; i++)
            s.N[i] = s.N[i].Normalized();
        return s;
    }

    /// <summary>Takes out of every bed's columns those that stand, on all of them, within least (m) of the line from the one before
    /// to the one after.</summary>
    private static void Thinned(Column[][] lines, double least)
    {
        var kept = new List<int> { 0 };
        int last = lines[0].Length - 1;
        for (int c = 1; c < last; c++)
        {
            double off = 0.0;
            foreach (Column[] line in lines)
            {
                Column a = line[kept[^1]], b = line[c], d = line[c + 1];
                double ax = a.X - a.Ox * a.Back, ay = a.Y - a.Oy * a.Back, x = d.X - d.Ox * d.Back - ax, y = d.Y - d.Oy * d.Back - ay;
                double px = b.X - b.Ox * b.Back - ax, py = b.Y - b.Oy * b.Back - ay, l = Math.Max(Math.Sqrt(x * x + y * y), 0.01);
                double t = Math.Clamp((px * x + py * y) / (l * l), 0.0, 1.0);
                off = Math.Max(off, Math.Max(Math.Abs(px * y - py * x) / l, Math.Abs(a.Head + (d.Head - a.Head) * t - b.Head)));
            }
            if (off >= least)
                kept.Add(c);
        }
        kept.Add(last);
        for (int b = 0; b < lines.Length; b++)
        {
            Column[] line = lines[b];
            lines[b] = kept.ConvertAll(c => line[c]).ToArray();
        }
    }

    /// <summary>Where a block is and its axes: out of the wall, along it, up. One that lies has what looked out look up, square to
    /// the slope.</summary>
    private static void Frame(float[] pack, int k, double cy, double sy, bool lies, out Vector3 at, out Vector3 x, out Vector3 y,
        out Vector3 z)
    {
        Vector3 V(int i) => new(pack[i], pack[i + 1], pack[i + 2]);
        Vector3 e1 = V(0), e2 = V(3), up = V(6);
        at = V(k);
        x = e1 * (float)cy + e2 * (float)sy; y = e2 * (float)cy - e1 * (float)sy; z = up + e1 * pack[k + 7] + e2 * pack[k + 8];
        if (lies)
        {
            Vector3 flat = x;
            x = z.Normalized();
            y = (flat - x * flat.Dot(x)).Normalized();
            z = x.Cross(y);
            return;
        }
        x -= up * pack[k + 7];
        y -= up * pack[k + 8];
    }

    /// <summary>
    /// The mesh of the blocks of (numbers) at that detail. look: what each wears (Look). Returns vertices, normals, indices,
    /// CUSTOM0 (no offset, then 20000 + the block's number: canyon_rock.gdshaderinc), colours, UV (0 in a joint or a
    /// crack to 1 where a face starts and over 1 on it, the block's number), CUSTOM2 (the way back into the rock: lod_morph),
    /// CUSTOM3 (its weights on the chunk's palette), UV2 (no detail layer; metres round the block, from Round: below 0, no scale
    /// of a detail).
    /// </summary>
    public Godot.Collections.Array Mesh(float[] pack, byte[] look, int[] of, int detail)
    {
        var m = MeshOf(pack, look, of, detail);
        return new Godot.Collections.Array { m.verts, m.norms, m.idx, m.custom, m.colours, m.uv, m.back, m.weights, m.round };
    }

    private const float Round = -1000.0f;

    internal (Vector3[] verts, Vector3[] norms, int[] idx, float[] custom, Color[] colours, Vector2[] uv, byte[] back, byte[] weights,
        Vector2[] round) MeshOf(float[] pack, byte[] look, int[] of, int detail)
    {
        int points = 0, corners = 0;
        var shapes = new Shape[of.Length];
        for (int i = 0; i < of.Length; i++)
        {
            shapes[i] = Build(pack, of[i], detail);
            points += shapes[i].P.Count;
            corners += shapes[i].Idx.Count;
        }
        var verts = new Vector3[points];
        var norms = new Vector3[points];
        var custom = new float[4 * points];
        var colours = new Color[points];
        var uv = new Vector2[points];
        var round = new Vector2[points];
        var back = new byte[8 * points];
        var weights = new byte[4 * points];
        var idx = new int[corners];
        int v = 0, t = 0;
        for (int i = 0; i < of.Length; i++)
        {
            Shape s = shapes[i];
            int own = 8 * of[i], first = v;
            Color colour = new(look[own] / 255.0f, look[own + 1] / 255.0f, look[own + 2] / 255.0f, 0.51f);
            for (int k = 0; k < s.P.Count; k++, v++)
            {
                verts[v] = s.P[k];
                norms[v] = s.N[k];
                custom[4 * v + 3] = 20000.0f + s.Number;
                colours[v] = colour;
                uv[v] = new Vector2(s.Off[k], s.Number);
                round[v] = new Vector2(0.0f, Round + s.Round[k]);
                BitConverter.TryWriteBytes(back.AsSpan(8 * v), (Half)s.Back.X);
                BitConverter.TryWriteBytes(back.AsSpan(8 * v + 2), (Half)s.Back.Y);
                BitConverter.TryWriteBytes(back.AsSpan(8 * v + 4), (Half)s.Back.Z);
                look.AsSpan(own + 4, 4).CopyTo(weights.AsSpan(4 * v));
            }
            // The renderer's fronts turn the other way.
            for (int k = 0; k < s.Idx.Count; k += 3, t += 3)
            {
                idx[t] = first + s.Idx[k]; idx[t + 1] = first + s.Idx[k + 2]; idx[t + 2] = first + s.Idx[k + 1];
            }
        }
        return (verts, norms, idx, custom, colours, uv, back, weights, round);
    }

    /// <summary>The faces of the blocks of (numbers) for the collision, three corners each. clockwise: seen from outside.</summary>
    public Vector3[] Faces(float[] pack, int[] of, bool clockwise)
    {
        var o = new List<Vector3>();
        foreach (int block in of)
        {
            Shape s = Build(pack, block, Solid);
            for (int k = 0; k < s.Idx.Count; k += 3)
            {
                o.Add(s.P[s.Idx[k]]); o.Add(s.P[s.Idx[k + (clockwise ? 2 : 1)]]); o.Add(s.P[s.Idx[k + (clockwise ? 1 : 2)]]);
            }
        }
        return o.ToArray();
    }

    /// <summary>What each block of a pack wears, 8 bytes: the ground's colour where it stands (three, one unused), then that
    /// ground's weights on the chunk's palette (weights: CUSTOM3, four bytes a vertex).</summary>
    public byte[] Look(float[] pack, Color[] colours, byte[] weights)
    {
        int n = (pack.Length - Head) / Stride;
        var o = new byte[Math.Max(8 * n, 0)];
        for (int i = 0; i < n; i++)
        {
            int v = (int)pack[Head + Stride * i + 13];
            if (v >= colours.Length)
                continue;
            o[8 * i] = Byte(colours[v].R); o[8 * i + 1] = Byte(colours[v].G); o[8 * i + 2] = Byte(colours[v].B);
            for (int k = 0; k < 4 && 4 * v + k < weights.Length; k++)
                o[8 * i + 4 + k] = weights[4 * v + k];
        }
        return o;
    }

    private static byte Byte(float x) => (byte)Math.Clamp(Math.Round(x * 255.0f), 0.0f, 255.0f);

    /// <summary>The blocks of a pack by cells of side metres: their numbers, a cell after the other, then where each cell ends.</summary>
    public Godot.Collections.Array Groups(float[] pack, double side)
    {
        var cells = new SortedDictionary<(long, long, long), List<int>>();
        for (int i = 0; Head + Stride * (i + 1) <= pack.Length; i++)
        {
            int k = Head + Stride * i;
            var key = ((long)Math.Floor(pack[k] / side), (long)Math.Floor(pack[k + 1] / side), (long)Math.Floor(pack[k + 2] / side));
            if (!cells.TryGetValue(key, out List<int> list))
                cells[key] = list = new List<int>();
            list.Add(i);
        }
        var o = new Godot.Collections.Array();
        foreach (List<int> list in cells.Values)
            o.Add(list.ToArray());
        return o;
    }
}
