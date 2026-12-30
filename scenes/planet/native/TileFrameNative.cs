using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The height sampler's hot path in C# — PlanetData.sample_height_for_direction
/// and sample_height_boundary for a chunk that samples through a TileFrame.
///
/// It is the C# half of a PlanetData.TileFrame, and holds what that frame holds:
/// the tiles the chunk has touched, each with its face, its position in the face
/// and its eight neighbours, registered by GDScript as the frame first meets
/// them (AddTile), plus where a pruned tile was resolved to (Redirect). From those
/// it does the whole sample — local UV, the cross-tile bilinear kernel, the
/// metres, the procedural mountains, the corundum cracks — in one call, where
/// GDScript spent some twenty microseconds a sample walking five functions.
///
/// It answers ONLY what it can answer exactly as GDScript would, and returns NaN
/// for anything else: a tile not registered yet, a pruned tile whose ancestor has
/// not been resolved, the equirect fallback. The caller then takes the GDScript
/// path, which registers what was missing, so the next sample of that tile comes
/// here. Every value it returns equals the GDScript one bit for bit —
/// test/unit/test_tile_frame_native.gd holds the two equal, and the GDScript path
/// stays the reference and the fallback when the assembly is absent.
///
/// One per chunk, used by one thread: no locking.
/// </summary>
public partial class TileFrameNative : RefCounted
{
    private sealed class Tile
    {
        public float[] Floats = Array.Empty<float>();
        public long Nside;
        public int Side;
        public int Face;
        public long Ix;
        public long Iy;
        /// <summary>N, NE, E, SE, S, SW, W, NW; -1 where HEALPix has none.</summary>
        public long[] Neighbours = Array.Empty<long>();
        /// <summary>For a tile with no data: the id of the ancestor the sampler reads instead, or -1.</summary>
        public long Redirect = -1;
    }

    private readonly Dictionary<long, Tile> _tiles = new();
    private double _maxHeight;
    private double _heightOffset;
    private double _exaggeration;
    private double _radius;
    private double _finestSpacing;
    private MountainSetNative _mountains;
    private bool _hasRock;
    /// <summary>A mountain planet's tile with no feature: the GDScript adds 0.0, and so must this.</summary>
    private bool _addZero;

    // The corundum crack network (PlanetData._crack_carve), cracks mode as PlanetData.CRACKS_*.
    private const int CracksNone = 0;
    private const int CracksAuto = 1;
    private const int CracksCarve = 2;
    private bool _cracksOn;
    private double _crackSpacing;
    private double _crackWidth;
    private double _crackDepth;
    private bool _mountainPlanet;
    private double _mountainFade;
    /// <summary>The planet's CrackNoise twin (seed, meander, rim): the distance to the rim.</summary>
    private CrackVoronoiNative _crackNoise;
    /// <summary>prepare_crack_frame has run: the POI subset below is the frame's.</summary>
    private bool _crackPrepared;
    private double[] _poiX = Array.Empty<double>();
    private double[] _poiY = Array.Empty<double>();
    private double[] _poiZ = Array.Empty<double>();
    private double[] _poiR = Array.Empty<double>();
    private double _poiMargin;
    /// <summary>CRACKS_AUTO's zone rule over the export tile _zoneIpix: 1 carved, 0 not, -1 per zone
    /// (SetCrackZones) or, without them, ask GDScript.</summary>
    private int _crackZone = -1;
    private long _zoneIpix = -1;
    private long _zoneNside;
    /// <summary>The tile's populate zones in their order, those that can match (SetCrackZones).</summary>
    private bool _zonesSet;
    private int _zoneNoneCarves;
    private int[] _zoneFull = Array.Empty<int>();
    private int[] _zoneCarves = Array.Empty<int>();
    /// <summary>Zone i's outline: lon/lat pairs [_zoneStart[i], _zoneStart[i + 1]) of _zoneVerts.</summary>
    private int[] _zoneStart = Array.Empty<int>();
    private double[] _zoneVerts = Array.Empty<double>();
    /// <summary>Zone i's lon/lat box, widened by ClipEdgeTolDeg: min lon, min lat, max lon, max lat.</summary>
    private double[] _zoneBox = Array.Empty<double>();
    /// <summary>PlanetChunk.CLIP_EDGE_TOL_DEG.</summary>
    private const double ClipEdgeTolDeg = 2.0e-7;
    /// <summary>BiomeRelief.DETAIL_OCTAVE_W.</summary>
    private const double ReliefDetailOctaveW = 0.25;

    // The normal pass (Normals): what its probes add to the sampled heights.
    private int[] _nRelief = Array.Empty<int>();
    private float[] _nRoadWeight = Array.Empty<float>();
    private double[] _nReliefMin = Array.Empty<double>();
    private double[] _nReliefMax = Array.Empty<double>();
    private double[] _nReliefWavelength = Array.Empty<double>();
    private byte[] _nBand = Array.Empty<byte>();
    private GradeCarveNative _nGrade;
    private double _nGradeMPerDeg;
    private int _nGradeMode;
    private double _nGradeParam;
    private bool _nGradeServed = true;
    private byte[] _nServed = Array.Empty<byte>();

    public void Configure(double maxHeight, double heightOffset, double exaggeration, double radius)
    {
        _maxHeight = maxHeight;
        _heightOffset = heightOffset;
        _exaggeration = exaggeration;
        _radius = radius;
    }

    /// <summary>
    /// The planet's crack network: on = corundum_default_biome; mountainPlanet = _has_mountains == 1,
    /// under which crack_factor fades the carve over the massifs.
    /// </summary>
    public void SetCracks(bool on, double spacing, double width, double depth, bool mountainPlanet,
        double mountainFade, GodotObject noise)
    {
        _crackNoise = noise as CrackVoronoiNative;
        _cracksOn = on;
        _crackSpacing = spacing;
        _crackWidth = width;
        _crackDepth = depth;
        _mountainPlanet = mountainPlanet;
        _mountainFade = mountainFade;
    }

    /// <summary>
    /// What prepare_crack_frame resolved for the chunk: the POI spheres it can meet (planet-local unit
    /// directions, radii in m) and, for CRACKS_AUTO, the zone rule over its export tile.
    /// </summary>
    public void SetCrackFrame(Vector3[] poiDirs, double[] poiRadii, double margin, int zone,
        long zoneIpix, long zoneNside)
    {
        int n = Math.Min(poiDirs?.Length ?? 0, poiRadii?.Length ?? 0);
        _poiX = new double[n];
        _poiY = new double[n];
        _poiZ = new double[n];
        _poiR = new double[n];
        for (int i = 0; i < n; i++)
        {
            _poiX[i] = poiDirs[i].X;
            _poiY[i] = poiDirs[i].Y;
            _poiZ[i] = poiDirs[i].Z;
            _poiR[i] = poiRadii[i];
        }
        _poiMargin = margin;
        _crackZone = zone;
        _zoneIpix = zoneIpix;
        _zoneNside = zoneNside;
        _crackPrepared = true;
        _zonesSet = false;
    }

    /// <summary>
    /// CRACKS_AUTO's zone rule over a tile that HAS populate zones (zone -1 in SetCrackFrame): the zones
    /// of PlanetData.first_zone_at in their order, each with PlanetData.cracks_apply_to_zone's verdict
    /// (carves[i], 1 or 0) — decided once by GDScript, which owns the biome and rock tables — and
    /// noneCarves, the verdict where no zone holds the direction. full[i] = 1 for a "full" coverage zone,
    /// else zone i is the outline starts[i] .. starts[i + 1] (lon/lat pairs) of verts. Zones that can
    /// never match ("point", fewer than three vertices) are left out by the caller.
    /// </summary>
    public void SetCrackZones(int[] full, int[] carves, int[] starts, double[] verts, int noneCarves)
    {
        int n = Math.Min(full?.Length ?? 0, carves?.Length ?? 0);
        _zoneFull = full ?? Array.Empty<int>();
        _zoneCarves = carves ?? Array.Empty<int>();
        _zoneStart = starts ?? Array.Empty<int>();
        _zoneVerts = verts ?? Array.Empty<double>();
        _zoneNoneCarves = noneCarves;
        if (_zoneStart.Length < n + 1)
            return;
        _zoneBox = new double[n * 4];
        for (int i = 0; i < n; i++)
        {
            double minLon = double.PositiveInfinity, minLat = double.PositiveInfinity;
            double maxLon = double.NegativeInfinity, maxLat = double.NegativeInfinity;
            for (int k = _zoneStart[i]; k < _zoneStart[i + 1]; k++)
            {
                double lon = _zoneVerts[2 * k];
                double lat = _zoneVerts[2 * k + 1];
                minLon = Math.Min(minLon, lon);
                maxLon = Math.Max(maxLon, lon);
                minLat = Math.Min(minLat, lat);
                maxLat = Math.Max(maxLat, lat);
            }
            // Wider than the outline by the clip-edge tolerance: a direction outside cannot be inside
            // (no edge straddles its parallel, or every crossing lies on one side) nor on a clip edge.
            _zoneBox[4 * i] = minLon - 2.0 * ClipEdgeTolDeg;
            _zoneBox[4 * i + 1] = minLat - 2.0 * ClipEdgeTolDeg;
            _zoneBox[4 * i + 2] = maxLon + 2.0 * ClipEdgeTolDeg;
            _zoneBox[4 * i + 3] = maxLat + 2.0 * ClipEdgeTolDeg;
        }
        _zonesSet = true;
    }

    /// <summary>The body's dune fields (DuneFieldNative, shared read-only by every frame), null without any.</summary>
    public void SetDunes(GodotObject dunes)
    {
        _dunes = dunes as DuneFieldNative;
    }

    private DuneFieldNative _dunes;

    /// <summary>The body's shore cliffs (ShoreCliffNative, shared read-only by every frame), null without any.</summary>
    public void SetShores(GodotObject shores)
    {
        _shores = shores as ShoreCliffNative;
    }

    private ShoreCliffNative _shores;

    /// <summary>The body's rivers (RiverNetNative, shared read-only by every frame), null without any.</summary>
    public void SetRivers(GodotObject rivers)
    {
        _rivers = rivers as RiverNetNative;
    }

    private RiverNetNative _rivers;

    /// <summary>The pack's canyon lines (CanyonTilesNative, one registry per body), null without any.</summary>
    public void SetCanyonTiles(GodotObject tiles)
    {
        _canyonTiles = tiles as CanyonTilesNative;
    }

    private CanyonTilesNative _canyonTiles;

    /// <summary>The frame's mountain set, and the floor of the mountains' LOD gate.</summary>
    public void SetMountains(GodotObject set, double finestSpacing)
    {
        _mountains = set as MountainSetNative;
        _addZero = _mountains == null;
        _hasRock = _mountains != null && _mountains.HasRock();
        _finestSpacing = finestSpacing;
    }

    /// <summary>A tile as the frame's entry() made it. neighbours: N, NE, E, SE, S, SW, W, NW.</summary>
    public void AddTile(long id, float[] floats, int face, long ix, long iy, long[] neighbours)
    {
        if (!_tiles.TryGetValue(id, out var tile))
        {
            tile = new Tile();
            _tiles[id] = tile;
        }
        tile.Floats = floats ?? Array.Empty<float>();
        tile.Nside = id >> 32;
        tile.Side = SideOf(tile.Floats.Length);
        tile.Face = face;
        tile.Ix = ix;
        tile.Iy = iy;
        tile.Neighbours = neighbours ?? Array.Empty<long>();
    }

    /// <summary>The data-less tile [id] is read from its ancestor [toId] (the climb, resolved once).</summary>
    public void Redirect(long id, long toId)
    {
        if (_tiles.TryGetValue(id, out var tile))
            tile.Redirect = toId;
    }

    public int TileCount() => _tiles.Count;

    /// <summary>
    /// sample_height_for_direction(dir, knownIpix, …, nside, frame, vtxSpacing, cracks).
    /// NaN when this frame cannot answer exactly — see the class summary.
    /// </summary>
    public double Sample(Vector3 dir, long knownIpix, long nside, double vtxSpacing, int cracks)
    {
        long ipix = knownIpix >= 0 ? knownIpix : HealpixNative.Vec2PixNest(nside, dir.X, dir.Y, dir.Z);
        double h = Base(dir, ipix, nside);
        if (double.IsNaN(h))
            return h;
        if (_shoreOn)
        {
            // The shore profile (TileFrameNative.Shore.cs), on the exported height, before the mountains.
            double shore = Shore(dir, h, nside);
            if (double.IsNaN(shore))
                return shore;
            h = h + shore;
        }
        if (_mountains == null)
        {
            if (_addZero)
                h = h + 0.0;
        }
        else
        {
            double eff = Math.Max(vtxSpacing, _finestSpacing);
            h = h + _mountains.Offset(dir, _radius, eff);
            // The rocky terrain terraces the ground the mountains give (RockFieldRelief) —
            // PlanetData.sample_height_for_direction's order.
            if (_hasRock)
                h = h + _mountains.Rock(dir, _radius, eff, h);
        }
        // The dune fields (DuneFieldNative), laid on the relief before the canyons cut it (NaN: the mask of that
        // tile is not registered yet, the GDScript builds it and answers) — PlanetData.sample_height_for_direction's order.
        if (_dunes != null)
        {
            double dune = _dunes.OffsetD(dir.X, dir.Y, dir.Z, vtxSpacing);
            if (double.IsNaN(dune))
                return dune;
            h = h + dune;
        }
        // The shore cliffs (ShoreCliffNative): the plateau flattened to their lip, the sea side lowered to their foot,
        // before the canyons cut it — PlanetData.sample_height_for_direction's order.
        if (_shores != null)
            h = h + _shores.OffsetD(dir.X, dir.Y, dir.Z, h);
        // The pack's canyon lines, relative to the ground so far, answered by the tile this sample reads (NaN: that
        // tile is not registered yet, the GDScript registers it and answers).
        if (_canyonTiles != null)
        {
            if (!_canyonTiles.TryGetSet(ipix, nside, out var cset))
                return double.NaN;
            // The pack's cliffs first: they sharpen the step the ground has between their feet, read here (elevation and
            // shore, each from its own canonical tile) — PlanetData.sample_height_for_direction's order.
            if (cset != null && cset.HasCliffs())
            {
                Vector3[] feet = cset.CliffFeet(dir);
                if (feet.Length > 0)
                {
                    var hf = new double[feet.Length];
                    for (int k = 0; k < feet.Length; k++)
                    {
                        Vector3 f = feet[k];
                        long fip = HealpixNative.Vec2PixNest(nside, f.X, f.Y, f.Z);
                        double fb = Base(f, fip, nside);
                        if (double.IsNaN(fb))
                            return fb;
                        if (_shoreOn)
                        {
                            double fs = Shore(f, fb, nside);
                            if (double.IsNaN(fs))
                                return fs;
                            fb = fb + fs;
                        }
                        hf[k] = fb;
                    }
                    h = h + cset.CliffOffset(dir, hf, vtxSpacing);
                }
            }
            double cy = cset == null ? 0.0 : cset.Offset(dir, h, vtxSpacing);
            h = h + cy;
        }
        // The rivers (RiverNetNative), over all the relief: their valley, their banks, their bed.
        if (_rivers != null)
            h = _rivers.GroundD(dir.X, dir.Y, dir.Z, h, vtxSpacing);
        if (cracks == CracksNone || !_cracksOn)
            return h;
        double carve = Crack(dir, vtxSpacing, cracks);
        if (double.IsNaN(carve))
            return carve;
        return h + carve;
    }

    /// <summary>
    /// PlanetData._crack_carve: the crack network's offset at dir (≤ 0), NaN where the frame cannot
    /// decide it as GDScript would (no prepare_crack_frame, or CRACKS_AUTO outside a tile whose zone
    /// rule it holds).
    /// </summary>
    private double Crack(Vector3 dir, double vtxSpacing, int cracks)
    {
        // ArideDesertCorundumPlateauTerrain.crack_edge_distance_m, then crack_offset_from_edge.
        if (_crackSpacing <= 0.0 || _crackWidth <= 0.0)
            return 0.0;
        if (vtxSpacing > 0.0 && vtxSpacing >= _crackWidth * CrackVoronoiNative.CarvePitch)
            return 0.0;
        if (_crackDepth <= 0.0)
            return 0.0;
        if (_crackNoise == null)
            return double.NaN;
        double dM = _crackNoise.EdgeDistanceD(dir.X, dir.Y, dir.Z, _radius, _crackSpacing, vtxSpacing);
        if (dM >= _crackWidth * 0.5)
            return 0.0;
        double off = -_crackDepth;
        if (!_crackPrepared)
            return double.NaN;
        if (cracks == CracksAuto)
        {
            if ((_crackZone < 0 && !_zonesSet)
                || HealpixNative.Vec2PixNest(_zoneNside, dir.X, dir.Y, dir.Z) != _zoneIpix)
                return double.NaN;
            int carves = _crackZone >= 0 ? _crackZone : ZoneCarves(dir);
            if (carves == 0)
                return 0.0;
        }
        return off * Factor(dir);
    }

    /// <summary>
    /// PlanetData.cracks_apply_at over the frame's tile: cracks_apply_to_zone of the first zone holding
    /// dir (PlanetChunk._dir_in_populate_zone), as 1 or 0.
    /// </summary>
    private int ZoneCarves(Vector3 dir)
    {
        // BiomeQuery._dir_to_lonlat
        Vector3 d = dir.Normalized();
        double lon = CanyonMath.Atan2(-(double)d.Z, (double)d.X) * (180.0 / Math.PI);
        double y = d.Y;
        double lat = CanyonMath.Asin(y < -1.0 ? -1.0 : (y > 1.0 ? 1.0 : y)) * (180.0 / Math.PI);
        int n = Math.Min(_zoneFull.Length, _zoneCarves.Length);
        for (int i = 0; i < n; i++)
        {
            if (_zoneFull[i] == 0)
            {
                if (lon < _zoneBox[4 * i] || lat < _zoneBox[4 * i + 1]
                    || lon > _zoneBox[4 * i + 2] || lat > _zoneBox[4 * i + 3])
                    continue;
                int a = _zoneStart[i];
                int count = _zoneStart[i + 1] - a;
                if (!PointInPolygon(_zoneVerts, lon, lat, a, count) && !OnClipEdge(_zoneVerts, lon, lat, a, count))
                    continue;
            }
            return _zoneCarves[i];
        }
        return _zoneNoneCarves;
    }

    /// <summary>PlanetChunk._point_in_polygon_lonlat, same arithmetic in the same order.</summary>
    private static bool PointInPolygon(double[] verts, double lon, double lat, int a, int n)
    {
        if (n < 3)
            return false;
        bool inside = false;
        int j = n - 1;
        for (int i = 0; i < n; i++)
        {
            double vix = verts[2 * (a + i)];
            double viy = verts[2 * (a + i) + 1];
            double vjx = verts[2 * (a + j)];
            double vjy = verts[2 * (a + j) + 1];
            if ((viy > lat) != (vjy > lat) && lon < (vjx - vix) * (lat - viy) / (vjy - viy) + vix)
                inside = !inside;
            j = i;
        }
        return inside;
    }

    /// <summary>PlanetChunk._on_clip_edge: on an outline edge along a meridian or a parallel.</summary>
    private static bool OnClipEdge(double[] verts, double lon, double lat, int a, int n)
    {
        int j = n - 1;
        for (int i = 0; i < n; i++)
        {
            double ax = verts[2 * (a + j)];
            double ay = verts[2 * (a + j) + 1];
            double bx = verts[2 * (a + i)];
            double by = verts[2 * (a + i) + 1];
            j = i;
            if (Math.Abs(ax - bx) <= ClipEdgeTolDeg)
            {
                if (Math.Abs(lon - ax) <= ClipEdgeTolDeg
                    && lat >= Math.Min(ay, by) - ClipEdgeTolDeg && lat <= Math.Max(ay, by) + ClipEdgeTolDeg)
                    return true;
            }
            else if (Math.Abs(ay - by) <= ClipEdgeTolDeg)
            {
                if (Math.Abs(lat - ay) <= ClipEdgeTolDeg
                    && lon >= Math.Min(ax, bx) - ClipEdgeTolDeg && lon <= Math.Max(ax, bx) + ClipEdgeTolDeg)
                    return true;
            }
        }
        return false;
    }

    /// <summary>PlanetData.crack_factor at each direction (NaN where only the GDScript can tell).</summary>
    public float[] CrackFactors(Vector3[] dirs)
    {
        var w = new float[dirs.Length];
        for (int i = 0; i < dirs.Length; i++)
            w[i] = (float)Factor(dirs[i]);
        return w;
    }

    /// <summary>PlanetData.crack_factor over the frame's POI subset and mountain set.</summary>
    private double Factor(Vector3 dir)
    {
        // crack_clearance
        double w = 1.0;
        for (int i = 0; i < _poiR.Length; i++)
        {
            double dx = dir.X - _poiX[i];
            double dy = dir.Y - _poiY[i];
            double dz = dir.Z - _poiZ[i];
            double dM = Math.Sqrt(dx * dx + dy * dy + dz * dz) * _radius;
            double r = _poiR[i];
            if (dM <= r)
                return 0.0;
            double s = SmoothStep(r, r + _poiMargin, dM);
            w = w < s ? w : s;
        }
        if (w <= 0.0 || (!_mountainPlanet && _canyonTiles == null))
            return w;
        if (_mountainPlanet)
        {
            double mask = _mountains != null ? _mountains.Mask(dir, _radius, _mountainFade) : 0.0;
            w = w * (1.0 - mask);
        }
        // The pack's canyon lines keep the network off their walls (CanyonTilesNative.CrackMask; NaN: its tile is not
        // registered yet, the GDScript answers).
        if (_canyonTiles != null)
        {
            double cm = _canyonTiles.CrackMask(dir);
            if (double.IsNaN(cm))
                return cm;
            w = w * (1.0 - cm);
        }
        return w;
    }

    /// <summary>The engine's smoothstep (Math::smoothstep, Godot 4.3+).</summary>
    private static double SmoothStep(double from, double to, double s)
    {
        if (IsEqualApprox(from, to))
        {
            if (from <= to)
                return s <= from ? 0.0 : 1.0;
            return s <= to ? 1.0 : 0.0;
        }
        double x = (s - from) / (to - from);
        x = x < 0.0 ? 0.0 : (x > 1.0 ? 1.0 : x);
        return x * x * (3.0 - 2.0 * x);
    }

    /// <summary>The engine's is_equal_approx(double, double).</summary>
    private static bool IsEqualApprox(double a, double b)
    {
        if (a == b)
            return true;
        double tolerance = 1e-5 * Math.Abs(a);
        if (tolerance < 1e-5)
            tolerance = 1e-5;
        return Math.Abs(a - b) < tolerance;
    }

    /// <summary>sample_height_boundary(dir, chainIpix, …, nside, frame, vtxSpacing, cracks).</summary>
    public double SampleBoundary(Vector3 dir, long chainIpix, long nside, double vtxSpacing, int cracks)
    {
        long vecIpix = HealpixNative.Vec2PixNest(nside, dir.X, dir.Y, dir.Z);
        if (vecIpix == chainIpix)
            return Sample(dir, chainIpix, nside, vtxSpacing, cracks);
        // The canonical tile when it is loaded, the chain's otherwise: the GDScript asks the cache
        // whether vec_ipix has data. A tile registered here has been asked already; one that has not
        // cannot be told apart from a missing one, so it goes back to GDScript.
        if (!_tiles.TryGetValue(Id(vecIpix, nside), out var canonical))
            return double.NaN;
        // A pruned canonical tile reads from its ancestor (Base follows the redirect): it is there
        // for both sides, not missing. Not redirected yet (or a guessed climb): the GDScript decides,
        // as it does for the chain tile's own climb.
        if (canonical.Floats.Length > 0 || canonical.Redirect >= 0)
            return Sample(dir, vecIpix, nside, vtxSpacing, cracks);
        return double.NaN;
    }

    /// <summary>
    /// The four gradient probes of a vertex in one call — what a chunk's normals ask for every vertex:
    /// Sample (or SampleBoundary on the chunk's rim) for each. A NaN component means that probe has to
    /// go through the GDScript; the caller then asks for all four the usual way.
    /// </summary>
    public Vector4 Sample4(Vector3 a, Vector3 b, Vector3 c, Vector3 d, long ipix, long nside,
        double vtxSpacing, bool boundary, int cracks)
    {
        if (boundary)
            return new Vector4(SampleBoundary(a, ipix, nside, vtxSpacing, cracks),
                SampleBoundary(b, ipix, nside, vtxSpacing, cracks),
                SampleBoundary(c, ipix, nside, vtxSpacing, cracks),
                SampleBoundary(d, ipix, nside, vtxSpacing, cracks));
        return new Vector4(Sample(a, ipix, nside, vtxSpacing, cracks), Sample(b, ipix, nside, vtxSpacing, cracks),
            Sample(c, ipix, nside, vtxSpacing, cracks), Sample(d, ipix, nside, vtxSpacing, cracks));
    }

    /// <summary>
    /// The relief of PlanetChunk.generate_mesh_healpix's probes for the next Normals: per vertex its biome
    /// (0 = none, k = entry k - 1 of the tables, one per relief biome of the chunk) and road weight.
    /// </summary>
    public void SetNormalRelief(int[] vertex, float[] roadWeight, double[] minM, double[] maxM, double[] wavelengthM)
    {
        _nRelief = vertex ?? Array.Empty<int>();
        _nRoadWeight = roadWeight ?? Array.Empty<float>();
        _nReliefMin = minM ?? Array.Empty<double>();
        _nReliefMax = maxM ?? Array.Empty<double>();
        _nReliefWavelength = wavelengthM ?? Array.Empty<double>();
    }

    /// <summary>
    /// GradeBed.apply on the next Normals' probes of the vertices band marks: what GradeBed.native_args
    /// gave. served = false: only GDScript can apply it (pads), and those vertices stay GDScript's.
    /// </summary>
    public void SetNormalGrade(byte[] band, GodotObject grade, double mPerDeg, int mode, double param, bool served)
    {
        _nBand = band ?? Array.Empty<byte>();
        _nGrade = grade as GradeCarveNative;
        _nGradeMPerDeg = mPerDeg;
        _nGradeMode = mode;
        _nGradeParam = param;
        _nGradeServed = served;
    }

    /// <summary>
    /// The analytical normal pass of PlanetChunk.generate_mesh_healpix over a whole chunk, in one call instead of
    /// one Sample4 per vertex plus the tangent frame in GDScript. A vertex it cannot answer exactly (a
    /// probe NaN, see Sample; a band vertex under pads) keeps its direction here and 0 in NormalsServed,
    /// and the caller does that one the usual way, which registers what was missing.
    /// </summary>
    public Vector3[] Normals(Vector3[] dirs, float[] crackEdge, byte[] snapped, int res, long ipix, long nside,
        double vtxSpacing, double epsRad, double crackSkipM, bool corundum, double epsWideRad, double wideFromM)
    {
        var normals = new Vector3[dirs.Length];
        _nServed = new byte[dirs.Length];
        for (int yi = 0; yi <= res; yi++)
        {
            for (int xi = 0; xi <= res; xi++)
            {
                int idx = yi * (res + 1) + xi;
                Vector3 dirC = dirs[idx];
                normals[idx] = dirC;
                bool inBand = _nBand.Length > 0 && _nBand[idx] == 1;
                if (inBand && !_nGradeServed)
                    continue;
                Vector3 arbitrary = Math.Abs(dirC.Dot(Vector3.Up)) < 0.99 ? Vector3.Up : Vector3.Right;
                Vector3 tanU = dirC.Cross(arbitrary).Normalized();
                Vector3 tanV = dirC.Cross(tanU).Normalized();
                // Wide probes away from cracks, narrow ones near a rim (PlanetChunk, normals pass).
                double eps = corundum && crackEdge[idx] < wideFromM ? epsRad : epsWideRad;
                Vector3 dirL = (dirC - tanU * eps).Normalized();
                Vector3 dirR = (dirC + tanU * eps).Normalized();
                Vector3 dirB = (dirC - tanV * eps).Normalized();
                Vector3 dirT = (dirC + tanV * eps).Normalized();
                bool rim = xi == 0 || xi == res || yi == 0 || yi == res;
                int mode = corundum && crackEdge[idx] < crackSkipM && snapped[idx] == 0 ? CracksCarve : CracksNone;
                Vector4 h = Sample4(dirL, dirR, dirB, dirT, ipix, nside, vtxSpacing, rim, mode);
                if (double.IsNaN(h.X) || double.IsNaN(h.Y) || double.IsNaN(h.Z) || double.IsNaN(h.W))
                    continue;
                double hL = h.X, hR = h.Y, hB = h.Z, hT = h.W;
                if (_nRelief.Length > 0 && _nRelief[idx] > 0)
                {
                    int k = _nRelief[idx] - 1;
                    double w = _nRoadWeight[idx];
                    hL += w * ReliefOffset(dirL, k, vtxSpacing);
                    hR += w * ReliefOffset(dirR, k, vtxSpacing);
                    hB += w * ReliefOffset(dirB, k, vtxSpacing);
                    hT += w * ReliefOffset(dirT, k, vtxSpacing);
                }
                if (inBand && _nGrade != null)
                {
                    hL = GradeApply(hL, dirL);
                    hR = GradeApply(hR, dirR);
                    hB = GradeApply(hB, dirB);
                    hT = GradeApply(hT, dirT);
                }
                Vector3 worldL = dirL * (_radius + hL);
                Vector3 worldR = dirR * (_radius + hR);
                Vector3 worldB = dirB * (_radius + hB);
                Vector3 worldT = dirT * (_radius + hT);
                Vector3 n = (worldR - worldL).Cross(worldT - worldB);
                // HEALPix face winding varies between base pixels: flip a normal pointing inward.
                if (n.Dot(dirC) < 0.0)
                    n = -n;
                if (n.LengthSquared() > 0.0)
                    normals[idx] = n.Normalized();
                _nServed[idx] = 1;
            }
        }
        return normals;
    }

    /// <summary>Per vertex of the last Normals: 1 = its normal is final, 0 = the caller's to do.</summary>
    public byte[] NormalsServed() => _nServed;

    /// <summary>BiomeRelief.offset for relief biome k of SetNormalRelief, whose relief is known to exist.</summary>
    private double ReliefOffset(Vector3 dir, int k, double vtxSpacing)
    {
        double wl = _nReliefWavelength[k];
        if (vtxSpacing > 0.0 && vtxSpacing >= wl * 0.5)
            return 0.0;
        double s = _radius / wl;
        double n = SurfaceNoiseCore.Vnoise(dir.X * s, dir.Y * s, dir.Z * s);
        double wl2 = wl / 3.0;
        if (vtxSpacing <= 0.0 || vtxSpacing < wl2 * 0.5)
        {
            double s2 = _radius / wl2;
            n = (1.0 - ReliefDetailOctaveW) * n + ReliefDetailOctaveW * SurfaceNoiseCore.Vnoise(dir.X * s2, dir.Y * s2, dir.Z * s2);
        }
        return MountainNoiseCore.Lerp(_nReliefMin[k], _nReliefMax[k], MountainNoiseCore.Clamp(n, 0.0, 1.0));
    }

    /// <summary>GradeBed.apply without pads, at the probe's lon/lat (HEALPix.vec2lonlat).</summary>
    private double GradeApply(double h, Vector3 dir)
    {
        MountainNoiseCore.ToLonLat(dir.X, dir.Y, dir.Z, out double lon, out double lat);
        return _nGrade.Apply(h, new Vector2(lon, lat), _nGradeMPerDeg, _nGradeMode, _nGradeParam);
    }

    private double Base(Vector3 dir, long ipix, long ns)
    {
        if (!_tiles.TryGetValue(Id(ipix, ns), out var tile))
            return double.NaN;
        if (tile.Floats.Length == 0)
        {
            // A pruned tile: read from the ancestor the GDScript climb settled on, once it has.
            if (tile.Redirect < 0 || !_tiles.TryGetValue(tile.Redirect, out var ancestor)
                || ancestor.Floats.Length == 0)
                return double.NaN;
            tile = ancestor;
            ns = ancestor.Nside;
        }
        if (tile.Side <= 0)
            return double.NaN;

        // _direction_to_pixel_uv
        HealpixNative.VecToFaceXY(dir.X, dir.Y, dir.Z, tile.Face, ns, out double fcx, out double fcy);
        double u = Clamp01(fcx - (double)tile.Ix);
        double v = Clamp01(fcy - (double)tile.Iy);

        // _sample_image_bilinear_healpix
        int w = tile.Side;
        int hgt = tile.Side;
        double fpx = u * (double)w - 0.5;
        double fpy = v * (double)hgt - 0.5;
        int x0 = (int)Math.Floor(fpx);
        int y0 = (int)Math.Floor(fpy);
        int x1 = x0 + 1;
        int y1 = y0 + 1;
        double fx = Clamp01(fpx - Math.Floor(fpx));
        double fy = Clamp01(fpy - Math.Floor(fpy));

        double h;
        if (x0 >= 0 && x1 < w && y0 >= 0 && y1 < hgt)
        {
            float[] f = tile.Floats;
            double a00 = f[y0 * w + x0];
            double a10 = f[y0 * w + x1];
            double a01 = f[y1 * w + x0];
            double a11 = f[y1 * w + x1];
            h = a00 * (1.0 - fx) * (1.0 - fy)
                + a10 * fx * (1.0 - fy)
                + a01 * (1.0 - fx) * fy
                + a11 * fx * fy;
        }
        else
        {
            if (!Texel(tile, ns, x0, y0, w, hgt, out double v00)
                || !Texel(tile, ns, x1, y0, w, hgt, out double v10)
                || !Texel(tile, ns, x0, y1, w, hgt, out double v01)
                || !Texel(tile, ns, x1, y1, w, hgt, out double v11))
                return double.NaN;
            h = v00 * (1.0 - fx) * (1.0 - fy)
                + v10 * fx * (1.0 - fy)
                + v01 * (1.0 - fx) * fy
                + v11 * fx * fy;
        }
        return (h * _maxHeight + _heightOffset) * _exaggeration;
    }

    /// <summary>_get_pixel_healpix. False when a neighbour tile the kernel needs is not registered.</summary>
    private bool Texel(Tile tile, long ns, int px, int py, int w, int h, out double value)
    {
        if (px >= 0 && px < w && py >= 0 && py < h)
        {
            value = tile.Floats[py * w + px];
            return true;
        }
        int nbPx = px;
        int nbPy = py;
        int ew = 0; // -1 W, +1 E
        int sn = 0; // -1 S, +1 N
        if (px < 0) { ew = -1; nbPx = w + px; }
        else if (px >= w) { ew = 1; nbPx = px - w; }
        if (py < 0) { sn = -1; nbPy = h + py; }
        else if (py >= h) { sn = 1; nbPy = py - h; }
        long nbIpix = NeighbourOf(tile, sn, ew);
        if (nbIpix >= 0)
        {
            if (!_tiles.TryGetValue(Id(nbIpix, ns), out var nb))
            {
                value = 0.0;
                return false; // GDScript would load it: let it, and register it on the way
            }
            if (nb.Floats.Length == w * h)
            {
                nbPx = Math.Clamp(nbPx, 0, w - 1);
                nbPy = Math.Clamp(nbPy, 0, h - 1);
                // On another base face the neighbour's axes may be turned (HEALPix.neighbor_axis_bits, 2026-11-26).
                if (nbIpix / (ns * ns) != tile.Face)
                {
                    int bits = HealpixNative.NeighbourAxisBits(tile.Face, tile.Ix, tile.Iy, ns, ew, sn);
                    if ((bits & 1) != 0)
                        nbPx = w - 1 - nbPx;
                    if ((bits & 2) != 0)
                        nbPy = h - 1 - nbPy;
                    if ((bits & 4) != 0)
                        (nbPx, nbPy) = (nbPy, nbPx);
                }
                value = nb.Floats[nbPy * w + nbPx];
                return true;
            }
        }
        value = tile.Floats[Math.Clamp(py, 0, h - 1) * w + Math.Clamp(px, 0, w - 1)];
        return true;
    }

    private static long NeighbourOf(Tile tile, int sn, int ew)
    {
        // N, NE, E, SE, S, SW, W, NW
        int index = (sn, ew) switch
        {
            (1, 0) => 0,
            (1, 1) => 1,
            (0, 1) => 2,
            (-1, 1) => 3,
            (-1, 0) => 4,
            (-1, -1) => 5,
            (0, -1) => 6,
            (1, -1) => 7,
            _ => -1,
        };
        if (index < 0 || index >= tile.Neighbours.Length)
            return -1;
        return tile.Neighbours[index];
    }

    private static double Clamp01(double x) => x < 0.0 ? 0.0 : (x > 1.0 ? 1.0 : x);

    private static long Id(long ipix, long nside) => (nside << 32) | ipix;

    private static int SideOf(int count)
    {
        if (count <= 0)
            return -1;
        int side = (int)Math.Round(Math.Sqrt((double)count));
        return side * side == count ? side : -1;
    }
}
