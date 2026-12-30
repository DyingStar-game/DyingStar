using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The share of each Nova variant around a chunk's grid vertices, in C#: the twin of PlanetChunk._nova_shares over the
/// whole grid (nova_variant_at, _outline_holds, HEALPix.vec2pix_nest), the same operations in the same order, so the
/// same numbers bit for bit. The rays' sines and cosines come from GDScript: no sine is taken here.
///
/// Why: dozens of samples a vertex, 5-9 s of the 12-18 s a far shell of tarsis_3 took to build (2026-12-17).
/// The tiles' zones are GDScript's: Run stops at the first sample in a tile it was not given, the caller adds it
/// (AddTile) and calls again. One instance per chunk, used by one thread.
/// </summary>
public partial class NovaSharesNative : RefCounted
{
    /// <summary>PlanetChunk.CLIP_EDGE_TOL_DEG.</summary>
    private double _clipTol;
    private const double CmpEpsilon = 0.00001;
    /// <summary>Cells of a tile's grid per square root of its zones, and at most a side (only the speed depends on it).</summary>
    private const double CellsPerRoot = 2.0;
    private const int MaxSide = 64;

    /// <summary>A tile's zones in order, those with an outline sorted into a grid over their boxes.</summary>
    private sealed class Tile
    {
        public int Whole;
        public int[] Ids;
        public double[] Boxes;
        public int[] PointAt;
        public double[] Lons, Lats;
        public int[] BoundAt;
        public double[] Bounds;
        public int[] BandAt;
        public int[] Bands;
        public int[] ClipAt;
        public double[] Clips;
        public double LonMin, LatMin, LonMax, LatMax, CellW, CellH;
        public int Side;
        public List<int>[] Cells;
    }

    private readonly Dictionary<long, Tile> _tiles = new();
    private Vector3[] _dirs = Array.Empty<Vector3>();
    private int[] _vid = Array.Empty<int>();
    private int _res;
    private int _margin;
    private double[] _reachOfId;
    private double _radius;
    private long _level;
    private double[] _cos, _sin;
    private int _halvings;
    private double _sliverFrom, _sliverTo;
    private int _cursor;

    private readonly List<int> _outVertex = new();
    private readonly List<int> _outEnd = new();
    private readonly List<int> _outIds = new();
    private readonly List<double> _outShares = new();

    /// <summary>PlanetChunk.NOVA_RAYS (cosines, sines), NOVA_RAY_HALVINGS, NOVA_SLIVER_SHARES, CLIP_EDGE_TOL_DEG.</summary>
    public void SetRays(double[] cos, double[] sin, int halvings, double sliverFrom, double sliverTo, double clipTol)
    {
        _cos = cos;
        _sin = sin;
        _halvings = halvings;
        _sliverFrom = sliverFrom;
        _sliverTo = sliverTo;
        _clipTol = clipTol;
    }

    /// <summary>
    /// The grid's directions, (res + 1)² row by row, each one's variant id (empty: read here), and each id's reach (m).
    /// margin ≥ 0: only the vertices within that many rows of the chunk's edge; -1: all.
    /// </summary>
    public void Begin(Vector3[] dirs, int[] vid, int res, int margin, double[] reachOfId, double radius, long level)
    {
        _dirs = dirs;
        _vid = vid;
        _res = res;
        _margin = margin;
        _reachOfId = reachOfId;
        _radius = radius;
        _level = level;
        _cursor = 0;
        _outVertex.Clear();
        _outEnd.Clear();
        _outIds.Clear();
        _outShares.Clear();
    }

    /// <summary>
    /// The zones of a tile (PlanetChunk.nova_entries), flat: whole = the variant where no outline holds; per zone with
    /// an outline its id, its box (lon min, lon max, lat min, lat max) and where its points, its bands' bounds, its
    /// clip edges end in their arrays; bandAt = where each band ends in bands, a zone having one band more than bounds.
    /// </summary>
    public void AddTile(long tile, int whole, int[] ids, double[] boxes, int[] pointAt, double[] lons, double[] lats,
        int[] boundAt, double[] bounds, int[] bandAt, int[] bands, int[] clipAt, double[] clips)
    {
        var t = new Tile
        {
            Whole = whole, Ids = ids, Boxes = boxes, PointAt = pointAt, Lons = lons, Lats = lats, BoundAt = boundAt,
            Bounds = bounds, BandAt = bandAt, Bands = bands, ClipAt = clipAt, Clips = clips,
        };
        _tiles[tile] = t;
        int n = ids.Length;
        if (n == 0)
            return;
        t.LonMin = t.LatMin = double.PositiveInfinity;
        t.LonMax = t.LatMax = double.NegativeInfinity;
        for (int k = 0; k < n; k++)
        {
            t.LonMin = Math.Min(t.LonMin, boxes[4 * k]);
            t.LonMax = Math.Max(t.LonMax, boxes[4 * k + 1]);
            t.LatMin = Math.Min(t.LatMin, boxes[4 * k + 2]);
            t.LatMax = Math.Max(t.LatMax, boxes[4 * k + 3]);
        }
        t.Side = Math.Clamp((int)Math.Ceiling(Math.Sqrt(n) * CellsPerRoot), 1, MaxSide);
        t.CellW = Math.Max((t.LonMax - t.LonMin) / t.Side, 1e-9);
        t.CellH = Math.Max((t.LatMax - t.LatMin) / t.Side, 1e-9);
        t.Cells = new List<int>[t.Side * t.Side];
        for (int k = 0; k < n; k++)
        {
            int c0 = Cell(boxes[4 * k], t.LonMin, t.CellW, t.Side), c1 = Cell(boxes[4 * k + 1], t.LonMin, t.CellW, t.Side);
            int r0 = Cell(boxes[4 * k + 2], t.LatMin, t.CellH, t.Side), r1 = Cell(boxes[4 * k + 3], t.LatMin, t.CellH, t.Side);
            for (int r = r0; r <= r1; r++)
                for (int c = c0; c <= c1; c++)
                    (t.Cells[r * t.Side + c] ??= new List<int>()).Add(k);
        }
    }

    /// <summary>Goes on from where it stopped: -1 at the end of the grid, else the tile it needs (AddTile).</summary>
    public long Run()
    {
        int n = _res + 1;
        Span<int> ids = stackalloc int[2 * _cos.Length + 1];
        Span<double> shares = stackalloc double[2 * _cos.Length + 1];
        for (; _cursor < _dirs.Length; _cursor++)
        {
            int xi = _cursor % n, yi = _cursor / n;
            if (_margin >= 0 && xi >= _margin && yi >= _margin && xi <= _res - _margin && yi <= _res - _margin)
                continue;
            long missing = Vertex(_cursor, ids, shares, out int count);
            if (missing >= 0)
                return missing;
            if (count == 0)
                continue;
            for (int k = 0; k < count; k++)
            {
                _outIds.Add(ids[k]);
                _outShares.Add(shares[k]);
            }
            _outVertex.Add(_cursor);
            _outEnd.Add(_outIds.Count);
        }
        return -1;
    }

    /// <summary>
    /// The vertices that are not wholly in their own variant: [their indices, where each one's shares end, the
    /// variant ids (the vertex's own first, the others as they were met), the shares].
    /// </summary>
    public Godot.Collections.Array Result()
        => new() { _outVertex.ToArray(), _outEnd.ToArray(), _outIds.ToArray(), _outShares.ToArray() };

    /// <summary>
    /// Per vertex, the share held around it by the variants of its own one's family (family: id to group; empty: each
    /// variant is its own): 1 where they hold everything.
    /// </summary>
    public float[] OwnShares(int[] family)
    {
        var own = new float[_dirs.Length];
        Array.Fill(own, 1f);
        for (int v = 0, k = 0; v < _outVertex.Count; v++)
        {
            int first = _outIds[k];
            double share = 0.0;
            for (; k < _outEnd[v]; k++)
                if (_outIds[k] == first || (family.Length > 0 && family[_outIds[k]] == family[first]))
                    share += _outShares[k];
            own[_outVertex[v]] = (float)share;
        }
        return own;
    }

    /// <summary>PlanetChunk._nova_shares: count = 0 where it answers {}; returns the tile it needs, or -1.</summary>
    private long Vertex(int idx, Span<int> ids, Span<double> shares, out int count)
    {
        count = 0;
        Vector3 d = _dirs[idx];
        int own;
        if (_vid.Length > 0)
        {
            own = _vid[idx];
        }
        else
        {
            long under = HealpixNative.Vec2PixNest(_level, d.X, d.Y, d.Z);
            if (!_tiles.TryGetValue(under, out Tile there))
                return under;
            own = VariantAt(there, d);
        }
        double reach = _reachOfId[own];
        Vector3 t1 = d.Cross(Math.Abs(d.Y) < 0.9 ? Vector3.Up : Vector3.Right).Normalized();
        Vector3 t2 = d.Cross(t1);
        int rays = _cos.Length;
        Span<int> ends = stackalloc int[rays];
        bool whole = true;
        long missing;
        for (int k = 0; k < rays; k++)
        {
            if (!Along(d, t1 * _cos[k] + t2 * _sin[k], reach / _radius, out ends[k], out missing))
                return missing;
            whole = whole && ends[k] == own;
        }
        if (whole)
            return -1;
        ids[0] = own;
        shares[0] = 0.0;
        int met = 1;
        for (int k = 0; k < rays; k++)
        {
            Vector3 along = t1 * _cos[k] + t2 * _sin[k];
            int slot = 0;
            double from = 0.0;
            for (int half = 1; half <= 2; half++)
            {
                double to = 0.5 * half;
                int next = ends[k];
                if (half == 1 && !Along(d, along, to * reach / _radius, out next, out missing))
                    return missing;
                double cut = to;
                int into = slot;
                if (next != ids[slot])
                {
                    double beyond = to;
                    cut = from;
                    for (int i = 0; i < _halvings; i++)
                    {
                        double mid = 0.5 * (cut + beyond);
                        if (!Along(d, along, mid * reach / _radius, out int there, out missing))
                            return missing;
                        if (there == ids[slot])
                            cut = mid;
                        else
                            beyond = mid;
                    }
                    cut = 0.5 * (cut + beyond);
                    into = 0;
                    while (into < met && ids[into] != next)
                        into++;
                    if (into == met)
                    {
                        ids[met] = next;
                        shares[met] = 0.0;
                        met++;
                    }
                    shares[into] += to * to - cut * cut;
                }
                shares[slot] += cut * cut - from * from;
                slot = into;
                from = to;
            }
        }
        double total = rays;
        if (met > 1)
        {
            for (int i = 0; i < met; i++)
            {
                if (ids[i] != 1)
                    continue;
                double kept = shares[i] * Smoothstep(_sliverFrom, _sliverTo, shares[i] / total);
                total += kept - shares[i];
                shares[i] = kept;
                break;
            }
        }
        for (int i = 0; i < met; i++)
            shares[i] /= total;
        count = met;
        return -1;
    }

    /// <summary>PlanetChunk._nova_variant_along; false, and the tile it lacks, when it was not given it.</summary>
    private bool Along(Vector3 d, Vector3 along, double r, out int id, out long missing)
        => TryVariant((d + along * r).Normalized(), _level, out id, out missing);

    /// <summary>CLIP_EDGE_TOL_DEG alone, for who only asks TryVariant.</summary>
    public void SetTolerance(double clipTol) => _clipTol = clipTol;

    /// <summary>The variant at dir among the zones of its tile of that level (PlanetChunk.nova_variant_in); false, and the tile it
    /// lacks, when it was not given them (AddTile).</summary>
    internal bool TryVariant(Vector3 dir, long level, out int id, out long missing)
    {
        missing = HealpixNative.Vec2PixNest(level, dir.X, dir.Y, dir.Z);
        id = 1;
        if (!_tiles.TryGetValue(missing, out Tile tile))
            return false;
        id = VariantAt(tile, dir);
        return true;
    }

    /// <summary>PlanetChunk.nova_variant_at.</summary>
    private int VariantAt(Tile t, Vector3 dir)
    {
        if (t.Ids.Length == 0)
            return t.Whole;
        // BiomeQuery._dir_to_lonlat
        Vector3 d = dir.Normalized();
        double lon = CanyonMath.Atan2(-d.Z, d.X) * (180.0 / Math.PI);
        double lat = CanyonMath.Asin(d.Y < -1.0 ? -1.0 : (d.Y > 1.0 ? 1.0 : d.Y)) * (180.0 / Math.PI);
        if (!(lon >= t.LonMin && lon <= t.LonMax && lat >= t.LatMin && lat <= t.LatMax))
            return t.Whole;
        List<int> cell = t.Cells[Cell(lat, t.LatMin, t.CellH, t.Side) * t.Side + Cell(lon, t.LonMin, t.CellW, t.Side)];
        if (cell == null)
            return t.Whole;
        foreach (int k in cell)
        {
            if (lon < t.Boxes[4 * k] || lon > t.Boxes[4 * k + 1] || lat < t.Boxes[4 * k + 2] || lat > t.Boxes[4 * k + 3])
                continue;
            if (OutlineHolds(t, k, lon, lat))
                return t.Ids[k];
        }
        return t.Whole;
    }

    private static int Cell(double v, double min, double size, int side)
        => Math.Clamp((int)Math.Floor((v - min) / size), 0, side - 1);

    /// <summary>PlanetChunk._outline_holds on zone k.</summary>
    private bool OutlineHolds(Tile t, int k, double lon, double lat)
    {
        int first = k > 0 ? t.PointAt[k - 1] : 0;
        int n = t.PointAt[k] - first;
        int b0 = k > 0 ? t.BoundAt[k - 1] : 0;
        // bsearch: the first bound not under lat. A zone has one band more than bounds: k extra ones before it.
        int lo = b0, hi = t.BoundAt[k];
        while (lo < hi)
        {
            int mid = (lo + hi) >> 1;
            if (t.Bounds[mid] < lat)
                lo = mid + 1;
            else
                hi = mid;
        }
        int band = lo + k;
        bool inside = false;
        for (int e = band > 0 ? t.BandAt[band - 1] : 0; e < t.BandAt[band]; e++)
        {
            int i = t.Bands[e];
            int j = i > 0 ? i - 1 : n - 1;
            double viy = t.Lats[first + i], vjy = t.Lats[first + j];
            double vix = t.Lons[first + i], vjx = t.Lons[first + j];
            if ((viy > lat) != (vjy > lat) && lon < (vjx - vix) * (lat - viy) / (vjy - viy) + vix)
                inside = !inside;
        }
        if (inside)
            return true;
        for (int c = k > 0 ? t.ClipAt[k - 1] : 0; c < t.ClipAt[k]; c += 4)
        {
            double ax = t.Clips[c], ay = t.Clips[c + 1], bx = t.Clips[c + 2], by = t.Clips[c + 3];
            if (Math.Abs(ax - bx) <= _clipTol)
            {
                if (Math.Abs(lon - ax) <= _clipTol && lat >= Math.Min(ay, by) - _clipTol && lat <= Math.Max(ay, by) + _clipTol)
                    return true;
            }
            else if (Math.Abs(ay - by) <= _clipTol)
            {
                if (Math.Abs(lat - ay) <= _clipTol && lon >= Math.Min(ax, bx) - _clipTol && lon <= Math.Max(ax, bx) + _clipTol)
                    return true;
            }
        }
        return false;
    }

    /// <summary>Math::smoothstep (core/math/math_funcs.h), its two bounds apart.</summary>
    private static double Smoothstep(double from, double to, double x)
    {
        if (Math.Abs(from - to) < CmpEpsilon)
            return x <= from ? 0.0 : 1.0;
        double s = (x - from) / (to - from);
        s = s < 0.0 ? 0.0 : (s > 1.0 ? 1.0 : s);
        return s * s * (3.0 - 2.0 * s);
    }
}
