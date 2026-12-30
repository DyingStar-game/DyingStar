using System;
using Godot;

/// <summary>
/// NovaScatter.lay_chunk in C#: the objects ask their cell, the chunk's ground, their variant's zones and the shore cliffs; the same
/// cells refused, the same rows laid, the operations written in the SAME order on IEEE doubles. The GDScript stays the reference
/// (test_nova_lay_native.gd) and lays what stands on a landform, turns to the wind, keeps to a wall or meets a road, among the cells
/// this class leaves it (Sieve).
///
/// Why: every object asked its slope, its zone and its ground through the script, tens of thousands of times a chunk (2026-12-24).
/// One instance per laying, used by one thread; the working buffers are the thread's own, kept from one laying to the next.
/// </summary>
public partial class NovaLayNative : RefCounted
{
    /// <summary>What a layer is told by, in the order of NovaLay.numbers.</summary>
    private enum N
    {
        Variant, Seed, Density, Side, X0, Y0, R, ClumpCells, ClumpShare, Blocks, ScaleMin, ScaleMax, Sink, Align, Regular, CosSlope,
        Spill, Slot, BodyWide, Solid, Heap,
    }

    /// <summary>Numbers per model: height (m), reach (m), the scale it collides from, the first model of the layer that is the same
    /// mesh.</summary>
    private const int ModelRow = 4;
    /// <summary>NovaScatter.ROW, CELL_ROW.</summary>
    private const int Row = 16, CellRow = NovaCellsNative.Row;
    /// <summary>NovaScatter.FOOTPRINT_MIN_REACH_M, FOOTPRINT_GAP_SHARE, FOOTPRINT_GAP_M.</summary>
    private const double FootprintMinReachM = 12.0, FootprintGapShare = 0.035, FootprintGapM = 1.0;
    private const long M32 = 0xFFFFFFFFL, ClumpSalt = 0x5BD1E995L;
    private const double ClumpSoft = 0.07;
    /// <summary>GradeRefine.FINE_LEFT_OUT.</summary>
    private const byte FineLeftOut = 255;

    private long _face, _ix, _iy;
    private int _res;
    private Vector3[] _grid = Array.Empty<Vector3>();
    private Vector3 _center;
    private double _radius;
    private NovaSharesNative _zones;
    private Callable _tile, _groundAt;
    private long _level;
    private bool _oneVariant, _hasGroundAt;
    private ShoreCliffNative _cliffs;
    private byte[] _fineLevels, _fineTurned;
    private int[] _fineFrom;
    private float[] _fineHeights;
    private double _fineRadius;
    private CanalTalusNative _heaps;
    private double _pastToe;

    [ThreadStatic] private static float[] _rows;
    [ThreadStatic] private static float[] _sorted;
    [ThreadStatic] private static int[] _rowKey;
    [ThreadStatic] private static double[] _cells;
    [ThreadStatic] private static long[] _column;

    /// <summary>The chunk: its place on its face, its grid ((res + 1)² points from its centre).</summary>
    public void Begin(long face, long ix, long iy, long res, Vector3[] grid, Vector3 center)
    {
        _face = face;
        _ix = ix;
        _iy = iy;
        _res = (int)res;
        _grid = grid;
        _center = center;
    }

    /// <summary>The cells of the ground cut finer than the grid: NovaScatter.Ground.fine, not empty.</summary>
    public void SetFine(Godot.Collections.Array fine)
    {
        _fineLevels = fine[0].AsByteArray();
        _fineFrom = fine[1].AsInt32Array();
        _fineHeights = fine[2].AsFloat32Array();
        _fineTurned = fine[3].AsByteArray();
        _fineRadius = fine[4].AsDouble();
    }

    /// <summary>
    /// The variants: the zones of the tiles of a level, [param tile] giving this class one it was not given (tile -> nothing, it
    /// calls NovaSharesNative.AddTile). one: every point the chunk's objects can ask lies in the same variant.
    /// </summary>
    public void SetZones(GodotObject zones, long level, Callable tile, bool one, double groundRadius)
    {
        _zones = zones as NovaSharesNative;
        _level = level;
        _tile = tile;
        _oneVariant = one;
        _radius = groundRadius;
    }

    /// <summary>The shore cliffs' keep-out, null without them.</summary>
    public void SetCliffs(GodotObject cliffs) => _cliffs = cliffs as ShoreCliffNative;

    /// <summary>The heaps at the foot of a plateau's canal walls, null without them: a layer kept to them (Heap) lies no farther
    /// than pastToe (m) from their toe.</summary>
    public void SetHeaps(GodotObject heaps, double pastToe)
    {
        _heaps = heaps as CanalTalusNative;
        _pastToe = pastToe;
    }

    /// <summary>The ground round a wide object (direction -> height, m): zone_context's "ground_at".</summary>
    public void SetGround(Callable groundAt)
    {
        _groundAt = groundAt;
        _hasGroundAt = true;
    }

    /// <summary>
    /// A layer laid whole: [(first model of its mesh, block) pairs in the order they came, the rows of each]. v: N's numbers; m:
    /// ModelRow numbers per model; mask: the blocks to lay.
    /// </summary>
    public Godot.Collections.Array Lay(double[] v, double[] m, long mask)
    {
        int models = m.Length / ModelRow, blocks = (int)v[(int)N.Blocks];
        int places = models * blocks * blocks;
        Span<int> keyOf = places <= 2048 ? stackalloc int[places] : new int[places];
        keyOf.Fill(-1);
        int keys = 0;
        int laid = Walk(v, m, mask, true, keyOf, ref keys);
        // Each key's rows together, in the order they came.
        Span<int> count = keys <= 1024 ? stackalloc int[keys] : new int[keys];
        count.Clear();
        for (int i = 0; i < laid; i++)
            count[_rowKey[i]]++;
        Span<int> at = keys <= 1024 ? stackalloc int[keys] : new int[keys];
        int sum = 0;
        for (int k = 0; k < keys; k++)
        {
            at[k] = sum;
            sum += count[k];
        }
        Room(ref _sorted, laid * Row);
        for (int i = 0; i < laid; i++)
            _rows.AsSpan(i * Row, Row).CopyTo(_sorted.AsSpan(at[_rowKey[i]]++ * Row, Row));
        Span<int> named = keys <= 512 ? stackalloc int[2 * keys] : new int[2 * keys];
        for (int k = 0; k < places; k++)
        {
            if (keyOf[k] < 0)
                continue;
            named[2 * keyOf[k]] = k / (blocks * blocks);
            named[2 * keyOf[k] + 1] = k % (blocks * blocks);
        }
        var o = new Godot.Collections.Array { Variant.CreateFrom(named) };
        for (int k = 0; k < keys; k++)
            o.Add(Variant.CreateFrom(_sorted.AsSpan((at[k] - count[k]) * Row, count[k] * Row)));
        return o;
    }

    /// <summary>The cells of a layer (NovaCellsNative's rows) that these questions do not refuse: the GDScript asks the others.</summary>
    public Variant Sieve(double[] v, double[] m, long mask)
    {
        int none = 0;
        int kept = Walk(v, m, mask, false, Span<int>.Empty, ref none);
        return Variant.CreateFrom(_cells.AsSpan(0, kept * CellRow));
    }

    private static void Room<T>(ref T[] buffer, int size)
    {
        if (buffer == null)
            buffer = new T[Math.Max(size, 4096)];
        else if (buffer.Length < size)
            Array.Resize(ref buffer, Math.Max(size, buffer.Length * 2));
    }

    /// <summary>The cells of the layer, one by one: how many stay, their rows in _rows and _rowKey, or their numbers in _cells.</summary>
    private int Walk(double[] v, double[] m, long mask, bool whole, Span<int> keyOf, ref int keys)
    {
        int variant = (int)v[(int)N.Variant];
        long seed = (long)v[(int)N.Seed];
        double density = v[(int)N.Density];
        long side = (long)v[(int)N.Side], x0 = (long)v[(int)N.X0], y0 = (long)v[(int)N.Y0], r = (long)v[(int)N.R];
        long clumpCells = (long)v[(int)N.ClumpCells], blocks = (long)v[(int)N.Blocks];
        double clumpShare = v[(int)N.ClumpShare], scaleMin = v[(int)N.ScaleMin], scaleMax = v[(int)N.ScaleMax];
        double sink = v[(int)N.Sink], align = v[(int)N.Align], regular = v[(int)N.Regular];
        double cosSlope = v[(int)N.CosSlope], spill = v[(int)N.Spill], slot = v[(int)N.Slot];
        bool bodyWide = v[(int)N.BodyWide] != 0.0, solid = v[(int)N.Solid] != 0.0, heap = v[(int)N.Heap] != 0.0;
        int models = m.Length / ModelRow, n = _res + 1, kept = 0;

        // The cell's hash, its part along x worked out once a column (NovaCellsNative.CellHash).
        long hSeed = NovaCellsNative.Mix32(NovaCellsNative.Mix32(seed ^ 0x9e3779b9L) ^ _face);
        Room(ref _column, (int)r);
        for (long cx = 0; cx < r; cx++)
        {
            long ix = x0 + cx;
            _column[cx] = NovaCellsNative.Mix32(NovaCellsNative.Mix32(hSeed ^ (ix & M32)) ^ ((ix >> 32) & M32));
        }
        var clumps = new Clumps(seed, _face, clumpCells, clumpShare);

        for (long cy = 0; cy < r; cy++)
        {
            long iy = y0 + cy, iyLow = iy & M32, iyHigh = (iy >> 32) & M32;
            long rowBlock = (cy * blocks / r) * blocks;
            for (long cx = 0; cx < r; cx++)
            {
                long block = rowBlock + cx * blocks / r;
                if (((mask >> (int)block) & 1L) == 0)
                    continue;
                long h = NovaCellsNative.Mix32(NovaCellsNative.Mix32(_column[cx] ^ iyLow) ^ iyHigh);
                if (NovaCellsNative.Unit(h, 0) >= density)
                    continue;
                double cellX = (double)(x0 + cx) + NovaCellsNative.Unit(h, 1), cellY = (double)iy + NovaCellsNative.Unit(h, 2);
                double uMesh = NovaCellsNative.Unit(h, 3), uScale = NovaCellsNative.Unit(h, 5), uEdge = NovaCellsNative.Unit(h, 6);
                int mi = Math.Min((int)(uMesh * models), models - 1), at = mi * ModelRow;
                double sc = scaleMin + (scaleMax - scaleMin) * uScale;
                if (solid && sc < m[at + 2])
                    continue;
                if (clumpCells > 1 && uEdge >= clumps.Weight(cellX, cellY))
                    continue;
                double fx = cellX, fy = cellY;
                if (regular > 0.0)
                {
                    double mx = (double)(x0 + cx) + 0.5, my = (double)iy + 0.5;
                    fx = mx + (fx - mx) * (1.0 - regular);
                    fy = my + (fy - my) * (1.0 - regular);
                }
                double gx = (fx / (double)r - (double)_ix) * _res, gy = (fy / (double)r - (double)_iy) * _res;
                int xi = Math.Clamp((int)gx, 0, _res - 1), yi = Math.Clamp((int)gy, 0, _res - 1);
                double tx = gx - xi, ty = gy - yi;
                int i00 = yi * n + xi, i10 = i00 + 1, i01 = i00 + n, i11 = i01 + 1;
                Vector3 g00 = _grid[i00], g10 = _grid[i10], g01 = _grid[i01], g11 = _grid[i11];
                Vector3 up = FaceXyToVec(_face, fx, fy, side);
                Vector3 ex = g10 - g00 + g11 - g01, ey = g01 - g00 + g11 - g10;
                bool finer = FineAt(yi * _res + xi, tx, ty, out double fineRad, out double alongX, out double alongY);
                if (finer)
                {
                    ex += up * (2.0 * alongX - ex.Dot(up));
                    ey += up * (2.0 * alongY - ey.Dot(up));
                }
                Vector3 normal = ex.Cross(ey).Normalized();
                if (normal.Dot(up) < 0.0)
                    normal = -normal;
                if (normal.Dot(up) < cosSlope)
                    continue;
                if (heap && _heaps != null && !_heaps.Holds(up, _pastToe))
                    continue;
                double reach = m[at + 1] * sc;
                double uYaw = NovaCellsNative.Unit(h, 4), uTurn = NovaCellsNative.Unit(h, 7), uFar = NovaCellsNative.Unit(h, 8);
                if (!bodyWide && !_oneVariant && VariantAt(Spilled(up, uTurn, uFar, spill)) != variant)
                    continue;
                if (_cliffs != null && _cliffs.KeepOut(up, reach))
                    continue;
                if (!whole)
                {
                    Room(ref _cells, (kept + 1) * CellRow);
                    Span<double> c = _cells.AsSpan(kept * CellRow, CellRow);
                    c[0] = cx;
                    c[1] = cy;
                    c[2] = cellX;
                    c[3] = cellY;
                    c[4] = uMesh;
                    c[5] = uYaw;
                    c[6] = uScale;
                    c[7] = uEdge;
                    c[8] = uTurn;
                    c[9] = uFar;
                    c[10] = NovaCellsNative.Unit(h, 9);
                    kept++;
                    continue;
                }
                double r00 = Radial(g00), r10 = Radial(g10), r01 = Radial(g01), r11 = Radial(g11);
                double rad = tx + ty <= 1.0 ? r00 + tx * (r10 - r00) + ty * (r01 - r00)
                    : r11 + (1.0 - tx) * (r01 - r11) + (1.0 - ty) * (r10 - r11);
                if (finer)
                    rad = fineRad;
                bool wide = _hasGroundAt && reach >= FootprintMinReachM;
                if (wide)
                {
                    double sunk = sink * m[at] * sc;
                    if (!FootprintFit(up, reach, out Vector3 lies, out double gap, out double drop) || lies.Dot(up) < cosSlope
                        || gap > sunk + FootprintGapShare * m[at + 1] * sc + FootprintGapM)
                        continue;
                    normal = lies;
                    rad += Math.Min(drop, 0.0);
                }
                var p = new Vector3(up.X * rad - _center.X, up.Y * rad - _center.Y, up.Z * rad - _center.Z);
                Vector3 axis = up.Slerp(normal, align).Normalized();
                Basis b = BasisOn(axis, uYaw * Math.Tau).Scaled(Vector3.One * sc);
                Vector3 origin = p - axis * (sink * m[at] * sc);
                int key = (int)m[at + 3] * (int)(blocks * blocks) + (int)block;
                if (keyOf[key] < 0)
                    keyOf[key] = keys++;
                Room(ref _rows, (kept + 1) * Row);
                Room(ref _rowKey, kept + 1);
                _rowKey[kept] = keyOf[key];
                Span<float> o = _rows.AsSpan(kept * Row, Row);
                o[0] = (float)b.X.X;
                o[1] = (float)b.Y.X;
                o[2] = (float)b.Z.X;
                o[3] = (float)origin.X;
                o[4] = (float)b.X.Y;
                o[5] = (float)b.Y.Y;
                o[6] = (float)b.Z.Y;
                o[7] = (float)origin.Y;
                o[8] = (float)b.X.Z;
                o[9] = (float)b.Y.Z;
                o[10] = (float)b.Z.Z;
                o[11] = (float)origin.Z;
                o[12] = (float)origin.X;
                o[13] = (float)origin.Y;
                o[14] = (float)origin.Z;
                o[15] = (float)(sc >= m[at + 2] ? slot : -slot);
                kept++;
            }
        }
        return kept;
    }

    /// <summary>NovaScatter.clump_weight, the noise's four corners kept from one cell to the next.</summary>
    private struct Clumps
    {
        private readonly long _hash, _cells;
        private readonly double _from, _to;
        private long _gx, _gy;
        private double _c00, _c10, _c01, _c11;
        private bool _known;

        public Clumps(long layerSeed, long face, long cells, double share)
        {
            _hash = NovaCellsNative.Mix32(NovaCellsNative.Mix32((layerSeed ^ ClumpSalt) ^ 0x9e3779b9L) ^ face);
            _cells = cells;
            _from = 1.0 - share - ClumpSoft;
            _to = 1.0 - share + ClumpSoft;
            _gx = _gy = 0;
            _c00 = _c10 = _c01 = _c11 = 0.0;
            _known = false;
        }

        private readonly double Corner(long ix, long iy)
        {
            long h = NovaCellsNative.Mix32(_hash ^ (ix & M32));
            h = NovaCellsNative.Mix32(h ^ ((ix >> 32) & M32));
            h = NovaCellsNative.Mix32(h ^ (iy & M32));
            return NovaCellsNative.Unit(NovaCellsNative.Mix32(h ^ ((iy >> 32) & M32)), 0);
        }

        public double Weight(double fx, double fy)
        {
            double gx = fx / _cells, gy = fy / _cells;
            long gx0 = (long)Math.Floor(gx), gy0 = (long)Math.Floor(gy);
            if (!_known || gx0 != _gx || gy0 != _gy)
            {
                _known = true;
                _gx = gx0;
                _gy = gy0;
                _c00 = Corner(gx0, gy0);
                _c10 = Corner(gx0 + 1, gy0);
                _c01 = Corner(gx0, gy0 + 1);
                _c11 = Corner(gx0 + 1, gy0 + 1);
            }
            double tx = Smoothstep(0.0, 1.0, gx - gx0), ty = Smoothstep(0.0, 1.0, gy - gy0);
            double noise = Lerp(Lerp(_c00, _c10, tx), Lerp(_c01, _c11, tx), ty);
            noise = Math.Clamp((noise - 0.5) * 1.8 + 0.5, 0.0, 1.0);
            return Smoothstep(_from, _to, noise);
        }
    }

    internal static double Lerp(double from, double to, double weight) => from + (to - from) * weight;

    /// <summary>Math::smoothstep (core/math/math_funcs.h) between two bounds apart: NovaCellsNative.Smoothstep.</summary>
    internal static double Smoothstep(double from, double to, double x)
    {
        double s = Math.Clamp((x - from) / (to - from), 0.0, 1.0);
        return s * s * (3.0 - 2.0 * s);
    }

    /// <summary>NovaScatter.Ground.fine_at: false where the grid itself is the ground.</summary>
    private bool FineAt(int q, double tx, double ty, out double rad, out double alongX, out double alongY)
    {
        rad = alongX = alongY = 0.0;
        if (_fineLevels == null || _fineLevels[q] == 0 || _fineLevels[q] == FineLeftOut)
            return false;
        int m = 1 << _fineLevels[q];
        int a = Math.Clamp((int)(tx * m), 0, m - 1), b = Math.Clamp((int)(ty * m), 0, m - 1);
        double u = tx * m - a, v = ty * m - b;
        int start = _fineFrom[q], at = start + b * (m + 1) + a;
        double h00 = _fineHeights[at], h10 = _fineHeights[at + 1], h01 = _fineHeights[at + m + 1], h11 = _fineHeights[at + m + 2];
        double du, dv, h;
        if (_fineTurned[start + b * m + a] == 1)
        {
            du = v >= u ? h11 - h01 : h10 - h00;
            dv = v >= u ? h01 - h00 : h11 - h10;
            h = h00 + u * du + v * dv;
        }
        else if (u + v <= 1.0)
        {
            du = h10 - h00;
            dv = h01 - h00;
            h = h00 + u * du + v * dv;
        }
        else
        {
            du = h11 - h01;
            dv = h11 - h10;
            h = h11 - (1.0 - u) * du - (1.0 - v) * dv;
        }
        rad = _fineRadius + h;
        alongX = du * m;
        alongY = dv * m;
        return true;
    }

    /// <summary>NovaScatter._radial.</summary>
    private double Radial(Vector3 v)
    {
        double x = _center.X + v.X, y = _center.Y + v.Y, z = _center.Z + v.Z;
        return Math.Sqrt(x * x + y * y + z * z);
    }

    /// <summary>NovaScatter.zone_context's variant_at.</summary>
    private int VariantAt(Vector3 dir)
    {
        if (!_zones.TryVariant(dir, _level, out int id, out long missing))
        {
            _tile.Call(missing);
            _zones.TryVariant(dir, _level, out id, out _);
        }
        return id;
    }

    /// <summary>NovaScatter._spilled.</summary>
    private static Vector3 Spilled(Vector3 up, double uTurn, double uFar, double spill)
    {
        if (spill <= 0.0)
            return up;
        Vector3 t1 = up.Cross(Math.Abs(up.Y) < 0.9 ? Vector3.Up : Vector3.Right).Normalized();
        double turn = uTurn * Math.Tau;
        return (up + (t1 * CanyonMath.Cos(turn) + up.Cross(t1) * CanyonMath.Sin(turn)) * (spill * Math.Sqrt(uFar))).Normalized();
    }

    /// <summary>NovaScatter.footprint_fit: false when a sample has no answer.</summary>
    private bool FootprintFit(Vector3 up, double reach, out Vector3 normal, out double gap, out double drop)
    {
        normal = up;
        gap = drop = 0.0;
        if (_radius <= 0.0 || reach <= 0.0)
            return false;
        Vector3 along = Math.Abs(up.Y) < 0.9 ? Vector3.Up : Vector3.Right;
        Vector3 east = along.Cross(up).Normalized(), north = up.Cross(east).Normalized();
        Span<double> xs = stackalloc double[13], ys = stackalloc double[13], hs = stackalloc double[13];
        xs[0] = ys[0] = 0.0;
        hs[0] = _groundAt.Call(up).AsDouble();
        if (double.IsNaN(hs[0]))
            return false;
        int n = 1;
        for (int ring = 0; ring < 2; ring++)
        {
            double rho = (ring == 0 ? 0.9 : 0.5) * reach;
            int count = ring == 0 ? 8 : 4;
            for (int k = 0; k < count; k++, n++)
            {
                double turn = Math.Tau * ((double)k + 0.5 * (double)ring) / (double)count;
                xs[n] = rho * CanyonMath.Cos(turn);
                ys[n] = rho * CanyonMath.Sin(turn);
                hs[n] = _groundAt.Call((up + (east * xs[n] + north * ys[n]) / _radius).Normalized()).AsDouble();
                if (double.IsNaN(hs[n]))
                    return false;
            }
        }
        double sxx = 0.0, syy = 0.0, shx = 0.0, shy = 0.0, mean = 0.0;
        for (int i = 0; i < n; i++)
        {
            sxx += xs[i] * xs[i];
            syy += ys[i] * ys[i];
            shx += hs[i] * xs[i];
            shy += hs[i] * ys[i];
            mean += hs[i];
        }
        mean /= (double)n;
        double ax = shx / sxx, ay = shy / syy;
        for (int i = 0; i < n; i++)
            gap = Math.Max(gap, mean + ax * xs[i] + ay * ys[i] - hs[i]);
        normal = (up - east * ax - north * ay).Normalized();
        drop = mean - hs[0];
        return true;
    }

    /// <summary>NovaScatter._basis_on.</summary>
    private static Basis BasisOn(Vector3 up, double yaw)
    {
        Vector3 forward = Vector3.Forward;
        Vector3 along = Math.Abs(up.Dot(forward)) < 0.9 ? forward : Vector3.Right;
        Vector3 x = along.Cross(up).Normalized();
        Vector3 z = x.Cross(up).Normalized();
        return new Basis(x, up, z) * new Basis(Vector3.Up, yaw);
    }

    private static readonly int[] Jrll = { 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4 };
    private static readonly int[] Jpll = { 1, 3, 5, 7, 0, 2, 4, 6, 1, 3, 5, 7 };

    /// <summary>HEALPix._face_xy_to_vec.</summary>
    private static Vector3 FaceXyToVec(long face, double fx, double fy, long nside)
    {
        double ns = (double)nside;
        double jr = (double)Jrll[face] * ns - fx - fy;
        double nr, z, kp, phi;
        if (jr < ns)
        {
            nr = jr;
            z = 1.0 - nr * nr / (3.0 * ns * ns);
            kp = (double)Jpll[face] * nr + fx - fy;
            phi = nr > 0.0 ? kp * Math.PI / (4.0 * nr) : 0.0;
        }
        else if (jr > 3.0 * ns)
        {
            nr = 4.0 * ns - jr;
            z = -1.0 + nr * nr / (3.0 * ns * ns);
            kp = (double)Jpll[face] * nr + fx - fy;
            phi = nr > 0.0 ? kp * Math.PI / (4.0 * nr) : 0.0;
        }
        else
        {
            nr = ns;
            z = (2.0 * ns - jr) * 2.0 / (3.0 * ns);
            kp = (double)Jpll[face] * ns + fx - fy;
            phi = kp * Math.PI / (4.0 * ns);
        }
        double st = Math.Sqrt(Math.Max(1.0 - z * z, 0.0));
        return new Vector3(st * CanyonMath.Cos(phi), z, -st * CanyonMath.Sin(phi));
    }
}
