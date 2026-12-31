using System;
using Godot;

/// <summary>
/// NovaScatter.lay_chunk in C#: the objects ask their cell, the chunk's ground, their variant's zones, the sea, the rivers, the
/// Earth-like massifs and the kopjes; the same cells refused, the same rows laid, the operations written in the SAME order on
/// IEEE doubles. The GDScript stays the reference (test_nova_lay_native.gd) and lays what stands on another landform, turns to
/// the wind, keeps to a wall or meets a road, among the cells this class leaves it (Sieve).
///
/// Why: a chunk of jungle holds tens of thousands of plants, and each asked its zone, its slope, its shore and its river through
/// the script: 0.9 to 1.9 s for the trunks alone of one collision tile on the server (2026-12-24).
/// One instance per laying, used by one thread; the working buffers are the thread's own, kept from one laying to the next.
/// </summary>
public partial class NovaLayNative : RefCounted
{
    /// <summary>What a layer is told by, in the order of NovaLay.numbers.</summary>
    private enum N
    {
        Variant, Seed, ClumpSeed, Density, Side, X0, Y0, R, ClumpCells, ClumpShare, Blocks, ScaleMin, ScaleMax, Sink, Align, Regular,
        ShoreMin, ShoreMax, BankMin, BankMax, BankCoarse, BankFace, CosSlope, Spill, Slot, BodyWide, Solid, Keeps, Scree, OnMassif, View, Carpet, Heap,
    }

    /// <summary>Numbers per model: height (m), reach (m), the scale it collides from, half the side of a piece of the far carpet
    /// (m, 0 for all else), 1 for a plant, the first model of the layer that is the same mesh, its wider side (m).</summary>
    private const int ModelRow = 7;
    /// <summary>NovaScatter.ROW, CELL_ROW, SHEET_WHOLE, SHEET_CROSS, SHEET_MARK.</summary>
    private const int Row = 16, CellRow = NovaCellsNative.Row, SheetWhole = 511, SheetCross = 341;
    private const double SheetMark = 1.0e6;
    /// <summary>NovaScatter.PLANT_INLAND_M, SEA_ASK_M, PLANT_OVER_SEA_M.</summary>
    private const double PlantInlandM = 2.0, SeaAskM = 30.0, PlantOverSeaM = 0.3;
    /// <summary>NovaScatter.AFAR_VIEW_M, AFAR_GROUND_M, AFAR_FALL_M, GROVE_REACH_M, GROVE_GAP_SHARE, SHEET_GAP_SHARE, SHEET_SINK_M,
    /// SHEET_CUT_SINK_M, MASSIF_INTO_SLOPE, MASSIF_YAW_SPREAD.</summary>
    private const double AfarViewM = 4000.0, AfarGroundM = 120.0, AfarFallM = 6.0, GroveReachM = 40.0, GroveGapShare = 0.12,
        SheetGapShare = 0.13, SheetSinkM = 12.0, SheetCutSinkM = 22.0, MassifIntoSlope = 0.35, MassifYawSpread = 0.5, BankYawSpread = 0.4;
    /// <summary>NovaScatter.FOOTPRINT_MIN_REACH_M, FOOTPRINT_GAP_SHARE, FOOTPRINT_GAP_M; PlainHillSite.FLANK, TOP.</summary>
    private const double FootprintMinReachM = 12.0, FootprintGapShare = 0.035, FootprintGapM = 1.0, HillFlank = 0.1, HillTop = 0.7;
    private const long M32 = 0xFFFFFFFFL, ClumpSalt = 0x5BD1E995L;
    private const double ClumpSoft = 0.07;
    /// <summary>GradeRefine.FINE_LEFT_OUT.</summary>
    private const byte FineLeftOut = 255;

    private long _face, _ix, _iy;
    private int _res;
    private Vector3[] _grid = Array.Empty<Vector3>();
    private Vector3 _center;
    private double _radius, _seaRadius;
    private NovaSharesNative _zones;
    private Callable _tile, _shoreX, _shoreLend;
    private long _level;
    private bool _oneVariant, _hasShoreX, _lends;
    private TileFrameNative _shoreTiles;
    private ShoreCliffNative _cliffs;
    private RiverNetNative _river;
    private EarthSiteNative _massifs;
    private MountainZoneNative[] _hills = Array.Empty<MountainZoneNative>();
    private Callable _groundAt;
    private bool _hasGroundAt;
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

    /// <summary>
    /// The sea: its level's radius (0 without one); the distance to it (PlanetData.shore_distance_sampler); and what lends the tiles
    /// that tell it (direction -> TileFrameNative, that direction's tile read), so that the sampler is asked only where they cannot.
    /// </summary>
    public void SetSea(double radius, bool hasShoreX, Callable shoreX, bool lends, Callable lend)
    {
        _seaRadius = radius;
        _hasShoreX = hasShoreX;
        _shoreX = shoreX;
        _lends = lends;
        _shoreLend = lend;
    }

    /// <summary>The shore cliffs' keep-out and the rivers, null without them.</summary>
    public void SetWater(GodotObject cliffs, GodotObject river)
    {
        _cliffs = cliffs as ShoreCliffNative;
        _river = river as RiverNetNative;
    }

    /// <summary>The landforms the layers with a site ask: the Earth-like massifs (null without any), the dry plains whose kopjes may
    /// reach the chunk.</summary>
    public void SetSites(GodotObject massifs, Godot.Collections.Array hills)
    {
        _massifs = massifs as EarthSiteNative;
        _hills = new MountainZoneNative[hills.Count];
        for (int i = 0; i < _hills.Length; i++)
            _hills[i] = hills[i].AsGodotObject() as MountainZoneNative;
    }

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
    /// A layer laid whole: [(first model of its mesh, block, 1 on a massif's rock) triples in the order they came, the rows of each]. v: N's numbers; m:
    /// ModelRow numbers per model; mask: the blocks to lay.
    /// </summary>
    public Godot.Collections.Array Lay(double[] v, double[] m, long mask)
    {
        int models = m.Length / ModelRow, blocks = (int)v[(int)N.Blocks];
        int places = 2 * models * blocks * blocks;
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
        Span<int> named = keys <= 512 ? stackalloc int[3 * keys] : new int[3 * keys];
        for (int k = 0; k < keyOf.Length; k++)
        {
            if (keyOf[k] < 0)
                continue;
            int at3 = 3 * keyOf[k], inHalf = k % (places / 2);
            named[at3] = inHalf / (blocks * blocks);
            named[at3 + 1] = inHalf % (blocks * blocks);
            named[at3 + 2] = k / (places / 2);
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
        long seed = (long)v[(int)N.Seed], clumpSeed = (long)v[(int)N.ClumpSeed];
        double density = v[(int)N.Density];
        long side = (long)v[(int)N.Side], x0 = (long)v[(int)N.X0], y0 = (long)v[(int)N.Y0], r = (long)v[(int)N.R];
        long clumpCells = (long)v[(int)N.ClumpCells], blocks = (long)v[(int)N.Blocks];
        double clumpShare = v[(int)N.ClumpShare], scaleMin = v[(int)N.ScaleMin], scaleMax = v[(int)N.ScaleMax];
        double sink = v[(int)N.Sink], align = v[(int)N.Align], regular = v[(int)N.Regular];
        double beltMin = v[(int)N.ShoreMin], beltMax = v[(int)N.ShoreMax];
        double bankMin = v[(int)N.BankMin], bankMax = v[(int)N.BankMax], bankCoarse = v[(int)N.BankCoarse], bankFace = v[(int)N.BankFace];
        double cosSlope = v[(int)N.CosSlope], spill = v[(int)N.Spill], slot = v[(int)N.Slot];
        bool bodyWide = v[(int)N.BodyWide] != 0.0, solid = v[(int)N.Solid] != 0.0, heap = v[(int)N.Heap] != 0.0;
        int models = m.Length / ModelRow, n = _res + 1, kept = 0;
        int keeps = (int)v[(int)N.Keeps];  // the layer's site: a bit per place it is kept to (NovaLay.PLACES), -1 without one
        bool scree = v[(int)N.Scree] != 0.0, onMassif = v[(int)N.OnMassif] != 0.0;
        double view = v[(int)N.View];
        bool carpet = v[(int)N.Carpet] != 0.0 && _radius > 0.0;
        if (scree && _massifs == null)
            return 0;

        // The cell's hash, its part along x worked out once a column (NovaCellsNative.CellHash).
        long hSeed = NovaCellsNative.Mix32(NovaCellsNative.Mix32(seed ^ 0x9e3779b9L) ^ _face);
        Room(ref _column, (int)r);
        for (long cx = 0; cx < r; cx++)
        {
            long ix = x0 + cx;
            _column[cx] = NovaCellsNative.Mix32(NovaCellsNative.Mix32(hSeed ^ (ix & M32)) ^ ((ix >> 32) & M32));
        }
        var clumps = new Clumps(clumpSeed, _face, clumpCells, clumpShare);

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
                if (!carpet && clumpCells > 1 && uEdge >= clumps.Weight(cellX, cellY))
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
                if (beltMin > 0.0 || beltMax > 0.0)
                {
                    double inland = _hasShoreX ? ShoreX(up) : double.PositiveInfinity;
                    if (inland < beltMin * (0.8 + 0.4 * uEdge) || (beltMax > 0.0 && inland > beltMax * (0.7 + 0.6 * uEdge)))
                        continue;
                }
                double uYaw = NovaCellsNative.Unit(h, 4), uTurn = NovaCellsNative.Unit(h, 7), uFar = NovaCellsNative.Unit(h, 8);
                double sheet = _radius > 0.0 ? m[at + 3] : 0.0;
                int cover = SheetWhole;
                if (carpet)
                {
                    cover = ClumpCover(ref clumps, fx, fy, side, up, uYaw * Math.Tau, sheet * sc / _radius);
                    if (cover == 0)
                        continue;
                }
                if (bodyWide || _oneVariant)
                {
                }
                else if (sheet > 0.0)
                {
                    cover &= SheetCover(variant, up, uYaw * Math.Tau, sheet * sc / _radius);
                    if (cover == 0)
                        continue;
                }
                else if (VariantAt(Spilled(up, uTurn, uFar, spill)) != variant)
                    continue;
                if (_cliffs != null && _cliffs.KeepOut(up, reach))
                    continue;
                if (bankMax != 0.0)
                {
                    Vector2 bank = _river.Bank(up);
                    if (bank.X < bankMin * (0.8 + 0.4 * uEdge) || bank.X > bankMax * (0.5 + 0.7 * uEdge) || bank.Y < bankCoarse
                        || (bankCoarse < 0.0 && bank.Y > -bankCoarse) || (bank.Y > 1.5 && Math.Abs(bank.Y - bankCoarse) > 0.5))
                        continue;
                }
                else if (_river != null && _river.Wet(up, Math.Min(reach, 6.0) + 0.6 + 2.0 * uEdge))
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
                Vector3 toWater = Vector3.Zero;
                double shoreRad = 0.0;
                bool onMarsh = bankCoarse > 1.0;
                if (onMarsh && !_river.Stand(ref up, bankFace, out shoreRad, out toWater))
                    continue;
                double r00 = Radial(g00), r10 = Radial(g10), r01 = Radial(g01), r11 = Radial(g11);
                double rad = tx + ty <= 1.0 ? r00 + tx * (r10 - r00) + ty * (r01 - r00)
                    : r11 + (1.0 - tx) * (r01 - r11) + (1.0 - ty) * (r10 - r11);
                if (finer)
                    rad = fineRad;
                bool wide = _hasGroundAt && reach >= FootprintMinReachM, onRock = false;
                Vector3 uphill = Vector3.Zero;
                if (keeps >= 0)
                {
                    double altitude = rad - _radius;
                    if (scree && _massifs.Scree(up, altitude) <= uEdge)
                        continue;
                    EarthSiteNative.Place place = _massifs != null ? _massifs.PlaceAt(up, altitude) : EarthSiteNative.Place.None;
                    int here = place != EarthSiteNative.Place.None ? (int)place : HillPlace(up);
                    if (((keeps >> here) & 1) == 0)
                        continue;
                    Vector4 lift = place >= EarthSiteNative.Place.Slope ? _massifs.Rock : Vector4.Zero;
                    if (lift.X > 0.0)
                    {
                        if (!onMassif)
                            continue;
                        var ln = new Vector3(lift.Y, lift.Z, lift.W);
                        if (ln.Dot(up) < cosSlope && sheet <= 0.0)
                            continue;
                        rad += lift.X;
                        normal = ln;
                        wide = false;
                        if (m[at + 4] == 0.0)
                        {
                            if (!scree)
                            {
                                uphill = -(ln - up * ln.Dot(up));
                                if (uphill.LengthSquared() > 1e-10)
                                    uphill = uphill.Normalized();
                            }
                            onRock = true;
                        }
                        else if (sheet > 0.0)
                        {
                            cover &= SheetOnRock(up, uYaw * Math.Tau, sheet * sc, out double lies, out normal, out bool whole9);
                            if (cover == 0 || normal.Dot(up) < cosSlope)
                                continue;
                            rad += lies - lift.X - (whole9 ? SheetSinkM : SheetCutSinkM);
                        }
                        else if (view >= AfarViewM)
                        {
                            double half = 0.5 * m[at + 6] * sc;
                            if (half > GroveReachM)
                            {
                                if (_massifs.Wall(up, half, lift, out double under, out Vector3 plane, out double gap))
                                {
                                    if (gap > GroveGapShare * half)
                                        continue;
                                    rad += under - lift.X;
                                    normal = plane;
                                }
                            }
                            else if (StandsOut(up, lift.X))
                                continue;
                        }
                    }
                }
                if (onMarsh)
                {
                    rad = shoreRad;
                    normal = up;
                    wide = false;
                }
                if (wide)
                {
                    double sunk = sink * m[at] * sc;
                    if (!FootprintFit(up, reach, out Vector3 lies, out double gap, out double drop) || lies.Dot(up) < cosSlope
                        || gap > sunk + FootprintGapShare * m[at + 1] * sc + FootprintGapM)
                        continue;
                    normal = lies;
                    rad += Math.Min(drop, 0.0);
                }
                if (rad < _seaRadius + SeaAskM && beltMax <= 0.0 && m[at + 4] != 0.0
                    && (_hasShoreX ? ShoreX(up) < PlantInlandM : rad < _seaRadius + PlantOverSeaM))
                    continue;
                var p = new Vector3(up.X * rad - _center.X, up.Y * rad - _center.Y, up.Z * rad - _center.Z);
                if (uphill != Vector3.Zero)
                    p += uphill * (MassifIntoSlope * m[at + 1] * sc);
                Vector3 axis = up.Slerp(normal, align).Normalized();
                Basis b = (bankFace > 0.0 ? BasisToward(axis, toWater, (uYaw - 0.5) * BankYawSpread) : uphill != Vector3.Zero ? BasisToward(axis, uphill, (uYaw - 0.5) * MassifYawSpread) : BasisOn(axis, uYaw * Math.Tau))
                    .Scaled(Vector3.One * sc);
                Vector3 origin = p - axis * (sink * m[at] * sc);
                int key = ((onRock ? models : 0) + (int)m[at + 5]) * (int)(blocks * blocks) + (int)block;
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
                o[12] = (float)(sheet > 0.0 ? SheetMark + cover : origin.X);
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

    /// <summary>
    /// The metres to the sea at up, as the sampler tells them: from the tiles themselves, NaN where one is not there yet (it is then
    /// read), and from the sampler when they still cannot tell.
    /// </summary>
    private double ShoreX(Vector3 up)
    {
        double fast = _shoreTiles != null ? _shoreTiles.ShoreDistance(up, _level) : double.NaN;
        if (double.IsNaN(fast) && _lends)
        {
            _shoreTiles = _shoreLend.Call(up).AsGodotObject() as TileFrameNative;
            _lends = _shoreTiles != null;
            fast = _lends ? _shoreTiles.ShoreDistance(up, _level) : double.NaN;
        }
        return double.IsNaN(fast) ? _shoreX.Call(up).AsDouble() : fast;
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

    /// <summary>NovaScatter.sheet_cover.</summary>
    private int SheetCover(int variant, Vector3 up, double yaw, double half)
    {
        Basis frame = BasisOn(up, yaw);
        Vector3 x = frame.X, z = frame.Z;
        int o = 0;
        for (int i = 0; i < 9; i += 2)
            o |= Inside(i);
        if (o == 0 || o == SheetCross)
            return o != 0 ? SheetWhole : 0;
        for (int i = 1; i < 8; i += 2)
            o |= Inside(i);
        return o;

        int Inside(int i)
        {
            Vector3 dir = (up + (x * (i % 3 - 1) + z * (i / 3 - 1)) * half).Normalized();
            return VariantAt(dir) == variant ? 1 << i : 0;
        }
    }

    /// <summary>NovaScatter.clump_cover.</summary>
    private int ClumpCover(ref Clumps clumps, double fx, double fy, long side, Vector3 up, double yaw, double half)
    {
        Vector3 ex = FaceXyToVec(_face, fx + 0.5, fy, side) - FaceXyToVec(_face, fx - 0.5, fy, side);
        Vector3 ey = FaceXyToVec(_face, fx, fy + 0.5, side) - FaceXyToVec(_face, fx, fy - 0.5, side);
        double xx = ex.Dot(ex), yy = ey.Dot(ey), xy = ex.Dot(ey), det = xx * yy - xy * xy;
        Basis frame = BasisOn(up, yaw);
        Vector3 x = frame.X, z = frame.Z;
        double ax = (x.Dot(ex) * yy - x.Dot(ey) * xy) / det * half, ay = (x.Dot(ey) * xx - x.Dot(ex) * xy) / det * half;
        double bx = (z.Dot(ex) * yy - z.Dot(ey) * xy) / det * half, by = (z.Dot(ey) * xx - z.Dot(ex) * xy) / det * half;
        int o = 0;
        for (int i = 0; i < 9; i++)
        {
            int u = i % 3 - 1, v = i / 3 - 1;
            if (clumps.Weight(fx + u * ax + v * bx, fy + u * ay + v * by) >= 0.5)
                o |= 1 << i;
        }
        return o;
    }

    /// <summary>PlainHillSite.zone, as a bit of the layer's places: 0 off the kopjes, 4 on their flanks, 5 on their tops.</summary>
    private int HillPlace(Vector3 up)
    {
        double place = 0.0;
        foreach (MountainZoneNative plain in _hills)
            place = Math.Max(place, plain.HillAt(up, _radius));
        return place > HillTop ? 5 : place > HillFlank ? 4 : 0;
    }

    /// <summary>NovaScatter.stands_out.</summary>
    private bool StandsOut(Vector3 up, double height)
    {
        Basis frame = BasisOn(up, 0.0);
        Vector3 x = frame.X, z = frame.Z;
        double ring = 0.0;
        for (int i = 0; i < 6; i++)
        {
            Vector3 to = (x * CanyonMath.Cos(i * Math.Tau / 6.0) + z * CanyonMath.Sin(i * Math.Tau / 6.0)) * (AfarGroundM / _radius);
            ring += _massifs.Height((up + to).Normalized(), AfarGroundM / 8.0) / 6.0;
        }
        return ring < height - AfarFallM;
    }

    /// <summary>NovaScatter.sheet_on_rock: which of the nine points have the rock close under them.</summary>
    private int SheetOnRock(Vector3 up, double yaw, double half, out double height, out Vector3 normal, out bool whole)
    {
        double pitch = half / 8.0, far = 0.6 * half;
        Basis frame = BasisOn(up, yaw);
        Vector3 fall = Vector3.Zero;
        for (int i = 0; i < 2; i++)
        {
            Vector3 way = i == 0 ? frame.X : frame.Z, to = way * (far / _radius);
            fall += way * ((_massifs.Height((up + to).Normalized(), pitch) - _massifs.Height((up - to).Normalized(), pitch)) / (2.0 * far));
        }
        normal = (up - fall).Normalized();
        frame = BasisOn(normal, yaw);
        Vector3 x = frame.X, z = frame.Z;
        Span<double> over = stackalloc double[9];
        for (int i = 0; i < 9; i++)
        {
            Vector3 to = (x * (i % 3 - 1) + z * (i / 3 - 1)) * half;
            over[i] = _massifs.Height((up + to / _radius).Normalized(), pitch) - to.Dot(up);
        }
        double gap = SheetGapShare * half;
        int most = 0;
        height = over[4];
        for (int k = 0; k < 9; k++)
        {
            int j = k == 0 ? 4 : k <= 4 ? k - 1 : k, near = 0;
            foreach (double h in over)
                near += Math.Abs(over[j] - h) <= gap ? 1 : 0;
            if (near > most)
            {
                most = near;
                height = over[j];
            }
        }
        int cover = 0;
        for (int i = 0; i < 9; i++)
            cover |= (height - over[i] <= gap ? 1 : 0) << i;
        whole = cover == SheetWhole;
        return cover;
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

    /// <summary>NovaScatter._basis_to_wind.</summary>
    private static Basis BasisToward(Vector3 up, Vector3 way, double off)
    {
        Vector3 x = way - up * way.Dot(up);
        if (x.LengthSquared() < 1e-8)
            return BasisOn(up, off);
        x = x.Normalized();
        return new Basis(x, up, x.Cross(up).Normalized()) * new Basis(Vector3.Up, off);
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
