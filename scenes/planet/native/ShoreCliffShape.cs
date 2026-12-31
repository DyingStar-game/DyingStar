using System;
using System.Collections.Concurrent;
using System.Collections.Generic;

// Pure C# (no Godot type), like DmMassifShape.

/// <summary>
/// One shore cliff (Dying Cliffs): a line of the planet, land on its LEFT, where the plateau keeps its top flat up to
/// the lip and a near vertical wall falls into the dust sea, a simple talus at its foot. Two surfaces of the same line:
///
/// - the terrain layer (TerrainTarget): what the 25 m terrain and its collision become in a band around the line —
///   the plateau flattened to the lip right up to the lip's outline (the terrain draws the top: its own ground, cracks
///   and scatter), past it a trench under the foot so that the terrain's ramp, whatever its grid, stays behind the fine
///   wall; back to the ground as it was past the band. The chunks along the line refine their cells (NearEdge,
///   CaveRefine) so the terrain's edge follows the outline to a few metres. Nothing changes outside the band.
/// - the fine relief (FineHeight): the edge, the wall and the talus at the fine mesh's pitch (down to 4 m), broken into
///   blocks along two families of joints (the pillars of the wall), for DmFineField's mesh, the client's drawing and
///   the server's collision alike. On the top it lies just under the terrain's plateau: seen only where the terrain's
///   grid misses the edge.
///
/// Every value is a function of the point of the line's plane alone (x east, y north of its tangent plane, metres):
/// + - * /, Floor, Sqrt and DmDet only, the same bits on every machine.
/// </summary>
internal sealed class ShoreCliffShape
{
    // The terrain draws the plateau's top right up to the lip (its own ground, cracks and scatter: the top IS the plateau)
    // and the chunks along the line are refined (NearEdge) so its edge follows the lip's outline to a few metres. Past
    // the outline it falls into a trench TrenchDepth metres under the foot, TrenchW wide: whatever its grid, its ramp
    // then stays behind the fine wall (a ramp of one cell p wide leans less than the wall when Drop + TrenchDepth >
    // p / FaceRun), and the fine talus and foot cover the trench.
    public const double TrenchDepth = 320.0, TrenchW = 40.0, TrenchRise = 50.0;
    // The fine mesh draws the edge, the wall and the talus. On the top it lies FineTop metres under the terrain's plateau
    // (hidden where the terrain draws the lip, seen where the terrain's grid misses it), FineFlat metres inland, then
    // goes down to FineSinkOut under the ground at FineLand (its core's land side).
    public const double FineTop = 0.3, FineFlat = 34.0, FineLand = 46.0;
    // Out of the core of the band the fine mesh sinks this deep (m) under the ground it is handed.
    public const double FineSinkOut = 6.0;
    // The face: horizontal width (m) per metre of drop (tan of 86 deg ~ 14.3: 0.07), the talus' height share and slope.
    internal const double FaceRun = 0.07, TalusShare = 0.18, TalusRun = 1.6;
    // Joints: big blocks (the slabs of the top, the pillars of the wall) and small ones (m), and the crack width (m).
    private const double BigA = 34.0, BigB = 23.0, SmallDiv = 2.6, CrackW = 2.2;
    // The lip's outline: each big block stands out of the line or back from it by up to OutAmp / 2 (m), the same for
    // the terrain and the fine mesh. Under the lip the wall only stands further out (Protrude, m), never back: the
    // terrain's edge above it must not overhang.
    public const double OutAmp = 6.0, Protrude = 2.5, ProtrudeIn = 1.5;
    // Down the wall each big block steps further out at LedgeCount ledges (up to LedgeStep m each, over LedgeRun m of
    // height): irregular cornices; the wall only ever steps OUT going down, so it stays a height field.
    private const int LedgeCount = 3;
    private const double LedgeStep = 1.6, LedgeRun = 1.0;
    // On the top, the first metres behind the outline (RimMin to RimMax, a small block's own) are drawn by the fine mesh
    // RimUp metres over the terrain's plateau: its rock edge hides the terrain's refined cells' saw teeth.
    public const double RimMin = 2.5, RimMax = 6.0, RimUp = 0.15;
    // The fine mesh alone moves each small block's edge up to EdgeOut metres further out than the terrain's outline
    // (never in): a broken edge the terrain's grid could not follow, its top drawn by the rim.
    public const double EdgeOut = 3.0;

    public readonly double Cx, Cy, Cz, Ex, Ey, Ez, Nx, Ny, Nz, Radius;
    public readonly double Lip, Drop, LandFlat, LandBlend, SeaFlat, SeaBlend, EndTaper;
    public readonly long Seed;
    public readonly int Id;
    private readonly double[] _x, _y, _s;
    private readonly double _length;
    public readonly double MinX, MinY, MaxX, MaxY;

    // Segment grid: the segments within the band of each cell. Built on demand, cell by cell (Cell): a planet's lines
    // hold millions of cells, the ground near the player asks for a few thousand. Same cells as a grid built at once.
    private const double GridM = 128.0;
    private readonly double _gx0, _gy0;
    private readonly int _gnx, _gny;
    private readonly ConcurrentDictionary<int, int[]> _cells = new();
    // Runs of BlockSegs segments and their boxes, grown by the band: the segments a cell can hold are found from them.
    private const int BlockSegs = 32;
    private readonly double[] _bx0, _by0, _bx1, _by1;
    // An end of the line that goes on in another line (the same shore cut in pieces): no taper there.
    private bool _openStart, _openEnd;

    // The plateau's crack network (CrackVoronoiNative, PlanetData._crack_carve): where a crack meets the line the fine
    // mesh goes down into it with the terrain (a flat floor CrackDepth under the ground), so the crack notches the lip.
    private CrackVoronoiNative _cracks;
    private double _crSpacing, _crWidth, _crDepth, _crVtx;
    private const double CrackEase = 5.0;

    /// <summary>The body's crack network (null: none), its spacing, width, depth (m) and the vertex spacing the terrain
    /// carves it with.</summary>
    public void SetCracks(CrackVoronoiNative cracks, double spacing, double width, double depth, double vtxSpacing)
    {
        _cracks = cracks; _crSpacing = spacing; _crWidth = width; _crDepth = depth; _crVtx = vtxSpacing;
    }

    /// <summary>How deep (m, >= 0) the crack network carves the ground at (x, y): the terrain's flat floor, or 0.</summary>
    public double CrackDrop(double x, double y)
    {
        double dM = CrackEdge(x, y);
        if (double.IsPositiveInfinity(dM)) return 0.0;
        // Its wall eased over CrackEase metres (the fine grid drew a comb of vertical teeth along it).
        return _crDepth * DmDet.Clamp01((0.5 * _crWidth - dM) / CrackEase);
    }

    /// <summary>The crack network's edge distance (m) at (x, y), as the terrain carves it; +inf without a network.</summary>
    public double CrackEdge(double x, double y)
    {
        if (_cracks == null || _crSpacing <= 0.0 || _crWidth <= 0.0 || _crDepth <= 0.0) return double.PositiveInfinity;
        double ux = Cx + (Ex * x + Nx * y) / Radius, uy = Cy + (Ey * x + Ny * y) / Radius, uz = Cz + (Ez * x + Nz * y) / Radius;
        double l = Math.Sqrt(ux * ux + uy * uy + uz * uz);
        return _cracks.EdgeDistanceD(ux / l, uy / l, uz / l, Radius, _crSpacing, _crVtx);
    }

    /// <summary>How far (m, >= 0) the fine mesh sinks at (x, y) out of the band's core, for a mesh of pitch spacing, so
    /// that it stays behind the terrain's crack walls: CrackOutSink x the crack's depth wherever the crack carves the
    /// terrain (its wall is vertical, at half the crack's width), eased OUTWARD, into the rock, over two pitches and
    /// CrackEase metres. The ease inward (CrackDrop) put the fine mesh's coarse triangles in front of the terrain's
    /// wall: pale and dark saw teeth all along the cracks near a shore.</summary>
    public double CrackSinkOut(double x, double y, double spacing)
    {
        double dM = CrackEdge(x, y);
        if (double.IsPositiveInfinity(dM)) return 0.0;
        double ease = 2.0 * spacing + CrackEase;
        return CrackOutSink * _crDepth * DmDet.Clamp01((0.5 * _crWidth + ease - dM) / ease);
    }

    // A triangle of the fine mesh straddling a crack's wall reaches up to a third of the way back to the plateau where it
    // crosses the wall: 1.5 x the depth keeps it under the crack's floor there.
    private const double CrackOutSink = 1.5;

    // Joint families: unit normals of the two sets of joint lines in the plane.
    private readonly double _j1x, _j1y, _j2x, _j2y;

    /// <summary>The joints for the rock's shader: family 1's and 2's unit normals (x east, y north).</summary>
    public void Joints(out double j1x, out double j1y, out double j2x, out double j2y)
    { j1x = _j1x; j1y = _j1y; j2x = _j2x; j2y = _j2y; }

    /// <summary>The big blocks' sizes along family 1 and 2 (m), and the small blocks' divisor.</summary>
    public static (double, double, double) BlockSizes => (BigA, BigB, SmallDiv);

    public double Band => Math.Max(LandFlat + LandBlend, SeaFlat + SeaBlend) + 20.0;

    public ShoreCliffShape(int id, double[] lon, double[] lat, double radius, double lip, double drop, double landFlat,
                           double landBlend, double seaFlat, double seaBlend, double endTaper, long seed)
    {
        Id = id; Radius = radius; Lip = lip; Drop = Math.Max(drop, 1.0); LandFlat = landFlat; LandBlend = Math.Max(landBlend, 1.0);
        SeaFlat = seaFlat; SeaBlend = Math.Max(seaBlend, 1.0); EndTaper = Math.Max(endTaper, 1.0); Seed = seed;
        int n = lon.Length;
        var ux = new double[n]; var uy = new double[n]; var uz = new double[n];
        double sx = 0, sy = 0, sz = 0;
        for (int i = 0; i < n; i++)
        {
            Unit(lon[i], lat[i], out ux[i], out uy[i], out uz[i]);
            sx += ux[i]; sy += uy[i]; sz += uz[i];
        }
        double l = Math.Sqrt(sx * sx + sy * sy + sz * sz);
        Cx = sx / l; Cy = sy / l; Cz = sz / l;
        double le = Math.Sqrt(Cz * Cz + Cx * Cx);                      // east = normalise(Y × c), north = c × east
        if (le < 1e-12) { Ex = 1.0; Ey = 0.0; Ez = 0.0; }
        else { Ex = Cz / le; Ey = 0.0; Ez = -Cx / le; }
        Nx = Cy * Ez - Cz * Ey; Ny = Cz * Ex - Cx * Ez; Nz = Cx * Ey - Cy * Ex;
        _x = new double[n]; _y = new double[n]; _s = new double[n];
        MinX = MinY = double.PositiveInfinity; MaxX = MaxY = double.NegativeInfinity;
        for (int i = 0; i < n; i++)
        {
            _x[i] = ((ux[i] - Cx) * Ex + (uy[i] - Cy) * Ey + (uz[i] - Cz) * Ez) * radius;
            _y[i] = ((ux[i] - Cx) * Nx + (uy[i] - Cy) * Ny + (uz[i] - Cz) * Nz) * radius;
            if (i > 0)
            {
                double dx = _x[i] - _x[i - 1], dy = _y[i] - _y[i - 1];
                _s[i] = _s[i - 1] + Math.Sqrt(dx * dx + dy * dy);
            }
            MinX = Math.Min(MinX, _x[i]); MaxX = Math.Max(MaxX, _x[i]);
            MinY = Math.Min(MinY, _y[i]); MaxY = Math.Max(MaxY, _y[i]);
        }
        _length = _s[n - 1];
        double b = Band;
        MinX -= b; MinY -= b; MaxX += b; MaxY += b;
        _gx0 = MinX; _gy0 = MinY;
        _gnx = (int)Math.Floor((MaxX - MinX) / GridM) + 1;
        _gny = (int)Math.Floor((MaxY - MinY) / GridM) + 1;
        int nb = (n - 1 + BlockSegs - 1) / BlockSegs;
        _bx0 = new double[nb]; _by0 = new double[nb]; _bx1 = new double[nb]; _by1 = new double[nb];
        for (int k = 0; k < nb; k++)
        {
            double x0 = double.PositiveInfinity, y0 = double.PositiveInfinity, x1 = double.NegativeInfinity, y1 = double.NegativeInfinity;
            for (int i = k * BlockSegs; i <= Math.Min((k + 1) * BlockSegs, n - 1); i++)
            {
                x0 = Math.Min(x0, _x[i]); x1 = Math.Max(x1, _x[i]); y0 = Math.Min(y0, _y[i]); y1 = Math.Max(y1, _y[i]);
            }
            _bx0[k] = x0 - b; _by0[k] = y0 - b; _bx1[k] = x1 + b; _by1[k] = y1 + b;
        }
        // Two joint families about 70 deg apart, turned by the seed.
        double yaw = 6.283185307179586 * MountainNoiseCore.Cell(1, 9, 3, seed);
        DmDet.SinCos(yaw, out double s1, out double c1);
        DmDet.SinCos(yaw + 1.2217304763960306, out double s2, out double c2);
        _j1x = c1; _j1y = s1; _j2x = c2; _j2y = s2;
    }

    /// <summary>The segments of grid cell (gx, gy) that can be the nearest for one of its points (null: none), as the
    /// whole grid once held them: those whose box grown by the band meets the cell, kept when their distance from the cell
    /// (its centre's, less half its diagonal) is no more than the smallest farthest distance (its corners') of any of them.
    /// A wide band (a long inland ramp) holds hundreds of segments a cell otherwise. Thread-safe.</summary>
    private int[] Cell(int gx, int gy)
    {
        int key = gy * _gnx + gx;
        if (_cells.TryGetValue(key, out int[] got)) return got;
        double cx0 = _gx0 + gx * GridM, cy0 = _gy0 + gy * GridM, cx1 = cx0 + GridM, cy1 = cy0 + GridM, b = Band;
        double ccx = cx0 + 0.5 * GridM, ccy = cy0 + 0.5 * GridM, half = 0.7071067811865476 * GridM;
        int n = _x.Length;
        // The blocks whose grown box meets the cell, nearest first by their own box's distance from the cell's centre.
        // A block whose box is farther than the best farthest distance found so far (plus half the diagonal) holds no
        // segment that could be kept nor lower that best: it and every block after it are skipped. Same cells as
        // reading every block (a wide band held hundreds of segments a cell: 250 ms coarse tiles).
        var order = new List<(double, int)>();
        for (int k = 0; k < _bx0.Length; k++)
        {
            if (_bx1[k] < cx0 || _bx0[k] > cx1 || _by1[k] < cy0 || _by0[k] > cy1) continue;
            double ddx = Math.Max(Math.Max(_bx0[k] + b - ccx, ccx - (_bx1[k] - b)), 0.0);
            double ddy = Math.Max(Math.Max(_by0[k] + b - ccy, ccy - (_by1[k] - b)), 0.0);
            order.Add((Math.Sqrt(ddx * ddx + ddy * ddy), k));
        }
        order.Sort((u, v) => u.Item1.CompareTo(v.Item1));
        var segs = new List<int>();
        var near = new List<double>();
        double best = double.PositiveInfinity;
        foreach (var (dk, k) in order)
        {
            if (dk - half > best) break;
            for (int i = k * BlockSegs; i < Math.Min((k + 1) * BlockSegs, n - 1); i++)
            {
                if (Math.Max(_x[i], _x[i + 1]) + b < cx0 || Math.Min(_x[i], _x[i + 1]) - b >= cx1) continue;
                if (Math.Max(_y[i], _y[i + 1]) + b < cy0 || Math.Min(_y[i], _y[i + 1]) - b >= cy1) continue;
                // The whole grid's rule: the cells from floor((min - b - g0) / G) to floor((max + b - g0) / G).
                int x0 = (int)Math.Floor((Math.Min(_x[i], _x[i + 1]) - b - _gx0) / GridM);
                int x1 = (int)Math.Floor((Math.Max(_x[i], _x[i + 1]) + b - _gx0) / GridM);
                int y0 = (int)Math.Floor((Math.Min(_y[i], _y[i + 1]) - b - _gy0) / GridM);
                int y1 = (int)Math.Floor((Math.Max(_y[i], _y[i + 1]) + b - _gy0) / GridM);
                if (gx < x0 || gx > x1 || gy < y0 || gy > y1) continue;
                double far = Math.Max(Math.Max(SegDist(i, cx0, cy0), SegDist(i, cx1, cy0)),
                                      Math.Max(SegDist(i, cx0, cy1), SegDist(i, cx1, cy1)));
                best = Math.Min(best, far);
                segs.Add(i);
                near.Add(SegDist(i, ccx, ccy) - half);
            }
        }
        int[] cell = null;
        if (segs.Count > 0)
        {
            var keep = new List<int>();
            for (int q = 0; q < segs.Count; q++)
                if (near[q] <= best) keep.Add(segs[q]);
            // In the segments' own order, as before: the first of two equally near segments wins in Nearest.
            keep.Sort();
            cell = keep.ToArray();
        }
        _cells.TryAdd(key, cell);
        return cell;
    }

    /// <summary>Marks the ends that go on in another line (the same shore in pieces): no taper there.</summary>
    public void SetOpenEnds(bool start, bool end) { _openStart = start; _openEnd = end; }

    /// <summary>The free ends' taper at abscissa a (m): 0 at a closed end, 1 past EndTaper metres or at an open one.</summary>
    private double EndFade(double a)
    {
        double d = Math.Min(_openStart ? double.PositiveInfinity : a, _openEnd ? double.PositiveInfinity : _length - a);
        return double.IsPositiveInfinity(d) ? 1.0 : DmDet.Smooth(d / EndTaper);
    }

    /// <summary>Is unit dir (any length) on the line's side of the planet, near enough for its plane (Plane) to hold?
    /// Far from the line the plane's (x, y) mean nothing: the antipode falls on its centre.</summary>
    public bool Faces(double dx, double dy, double dz)
    {
        double l = Math.Sqrt(dx * dx + dy * dy + dz * dz);
        return (dx * Cx + dy * Cy + dz * Cz) > 0.98 * l;
    }

    /// <summary>The unit direction of vertex i.</summary>
    public void VertexUnit(int i, out double x, out double y, out double z)
    {
        x = Cx + (Ex * _x[i] + Nx * _y[i]) / Radius;
        y = Cy + (Ey * _x[i] + Ny * _y[i]) / Radius;
        z = Cz + (Ez * _x[i] + Nz * _y[i]) / Radius;
        double l = Math.Sqrt(x * x + y * y + z * z);
        x /= l; y /= l; z /= l;
    }

    public int VertexCount => _x.Length;

    private double _radius2D = -1.0;

    /// <summary>The farthest vertex's distance (m) from the line's centre in its plane. Worked out once: LinesNear asks it
    /// of every line of the body for every chunk (the vertices never move; two threads find the same number).</summary>
    public double Radius2D
    {
        get
        {
            if (_radius2D >= 0.0) return _radius2D;
            double r = 0.0;
            for (int i = 0; i < _x.Length; i++) r = Math.Max(r, _x[i] * _x[i] + _y[i] * _y[i]);
            _radius2D = Math.Sqrt(r);
            return _radius2D;
        }
    }

    private static void Unit(double lonDeg, double latDeg, out double x, out double y, out double z)
    {
        const double D2R = 0.017453292519943295;
        DmDet.SinCos(lonDeg * D2R, out double so, out double co);
        DmDet.SinCos(latDeg * D2R, out double sa, out double ca);
        x = ca * co; y = sa; z = -ca * so;
    }

    /// <summary>(x east, y north) in the line's plane of a direction of the planet (any length).</summary>
    public void Plane(double dx, double dy, double dz, out double x, out double y)
    {
        double l = Math.Sqrt(dx * dx + dy * dy + dz * dz);
        double ux = dx / l - Cx, uy = dy / l - Cy, uz = dz / l - Cz;
        x = (ux * Ex + uy * Ey + uz * Ez) * Radius;
        y = (ux * Nx + uy * Ny + uz * Nz) * Radius;
    }

    public bool InBox(double x, double y) => x >= MinX && x <= MaxX && y >= MinY && y <= MaxY;

    /// <summary>Signed distance (m) to the line, + on the land (left) side, and the taper of the line's free ends
    /// (0 at an end, 1 past EndTaper metres). False out of every band.</summary>
    public bool Nearest(double x, double y, out double s, out double taper)
    {
        s = 0.0; taper = 0.0;
        if (!InBox(x, y)) return false;
        int gx = (int)Math.Floor((x - _gx0) / GridM), gy = (int)Math.Floor((y - _gy0) / GridM);
        if (gx < 0 || gy < 0 || gx >= _gnx || gy >= _gny) return false;
        int[] segs = Cell(gx, gy);
        if (segs == null) return false;
        double best = double.PositiveInfinity, bt = 0.0;
        int bs = -1;
        foreach (int i in segs)
        {
            double ax = _x[i], ay = _y[i], dx = _x[i + 1] - ax, dy = _y[i + 1] - ay;
            double ss = dx * dx + dy * dy;
            double t = ss > 1e-12 ? ((x - ax) * dx + (y - ay) * dy) / ss : 0.0;
            t = t < 0 ? 0 : (t > 1 ? 1 : t);
            double cx = x - (ax + t * dx), cy = y - (ay + t * dy), dd = cx * cx + cy * cy;
            if (dd < best) { best = dd; bs = i; bt = t; }
        }
        if (bs < 0) return false;
        double d = Math.Sqrt(best);
        if (d > Band) return false;
        // The side: the segment's left normal, or at a vertex the mean of its two segments' (the pseudo-normal).
        double nxl, nyl;
        SegNormal(bs, out nxl, out nyl);
        int n = _x.Length;
        if (bt <= 0.0 && bs > 0)
        {
            SegNormal(bs - 1, out double ax2, out double ay2);
            nxl += ax2; nyl += ay2;
        }
        else if (bt >= 1.0 && bs < n - 2)
        {
            SegNormal(bs + 1, out double ax2, out double ay2);
            nxl += ax2; nyl += ay2;
        }
        double px = _x[bs] + bt * (_x[bs + 1] - _x[bs]), py = _y[bs] + bt * (_y[bs + 1] - _y[bs]);
        double side = (x - px) * nxl + (y - py) * nyl;
        s = side >= 0 ? d : -d;
        double a = _s[bs] + bt * (_s[bs + 1] - _s[bs]);
        // Past an end of the line: nothing (the taper is 0 there anyway).
        if ((bs == 0 && bt <= 0.0) || (bs == n - 2 && bt >= 1.0))
        {
            double along = bs == 0 ? (x - _x[0]) * (_x[1] - _x[0]) + (y - _y[0]) * (_y[1] - _y[0])
                                   : (x - _x[n - 1]) * (_x[n - 1] - _x[n - 2]) + (y - _y[n - 1]) * (_y[n - 1] - _y[n - 2]);
            if ((bs == 0 && along < 0) || (bs == n - 2 && along > 0)) return false;
        }
        taper = EndFade(a);
        return true;
    }

    /// <summary>For the rock's drawing: the abscissa (m) along the line of the nearest point to (x, y) and the angle
    /// (radians, from east towards north) of the line's normal towards the land there. False out of every band.</summary>
    public bool Frame(double x, double y, out double along, out double angle)
    {
        along = 0.0; angle = 0.0;
        if (!InBox(x, y)) return false;
        int gx = (int)Math.Floor((x - _gx0) / GridM), gy = (int)Math.Floor((y - _gy0) / GridM);
        if (gx < 0 || gy < 0 || gx >= _gnx || gy >= _gny) return false;
        int[] segs = Cell(gx, gy);
        if (segs == null) return false;
        double best = double.PositiveInfinity, bt = 0.0;
        int bs = -1;
        foreach (int i in segs)
        {
            double ax = _x[i], ay = _y[i], dx = _x[i + 1] - ax, dy = _y[i + 1] - ay;
            double ss = dx * dx + dy * dy;
            double t = ss > 1e-12 ? ((x - ax) * dx + (y - ay) * dy) / ss : 0.0;
            t = t < 0 ? 0 : (t > 1 ? 1 : t);
            double cx = x - (ax + t * dx), cy = y - (ay + t * dy), dd = cx * cx + cy * cy;
            if (dd < best) { best = dd; bs = i; bt = t; }
        }
        if (bs < 0) return false;
        along = _s[bs] + bt * (_s[bs + 1] - _s[bs]);
        // The normal eased from one segment's to the next over each segment, so the faces turn smoothly.
        SegNormal(bs, out double nx, out double ny);
        int nb = bt < 0.5 ? bs - 1 : bs + 1;
        if (nb >= 0 && nb < _x.Length - 1)
        {
            SegNormal(nb, out double mx, out double my);
            double w = bt < 0.5 ? 0.5 - bt : bt - 0.5;
            nx += w * (mx - nx); ny += w * (my - ny);
        }
        angle = Math.Atan2(ny, nx);
        return true;
    }

    /// <summary>The line's length (m).</summary>
    public double Length => _length;

    /// <summary>The line at abscissa a (m, clamped to the line): its point (x, y), its normal towards the land eased from
    /// segment to segment as Frame eases it (unit), and the free ends' taper there.</summary>
    public void PointAt(double a, out double x, out double y, out double nx, out double ny, out double taper)
    {
        int n = _x.Length;
        a = Math.Clamp(a, 0.0, _length);
        int lo = 0, hi = n - 1;
        while (hi - lo > 1)
        {
            int mid = (lo + hi) >> 1;
            if (_s[mid] <= a) lo = mid; else hi = mid;
        }
        int bs = Math.Min(lo, n - 2);
        double len = _s[bs + 1] - _s[bs];
        double bt = len > 1e-9 ? (a - _s[bs]) / len : 0.0;
        x = _x[bs] + bt * (_x[bs + 1] - _x[bs]);
        y = _y[bs] + bt * (_y[bs + 1] - _y[bs]);
        SegNormal(bs, out nx, out ny);
        int nb = bt < 0.5 ? bs - 1 : bs + 1;
        if (nb >= 0 && nb < n - 1)
        {
            SegNormal(nb, out double mx, out double my);
            double w = bt < 0.5 ? 0.5 - bt : bt - 0.5;
            nx += w * (mx - nx); ny += w * (my - ny);
        }
        double l = Math.Sqrt(nx * nx + ny * ny);
        if (l > 1e-12) { nx /= l; ny /= l; }
        taper = EndFade(a);
    }

    /// <summary>Is a segment of the line within the core's width (plus r) of (cx, cy)?</summary>
    public bool NearSquare(double cx, double cy, double r)
    {
        if (cx + r < MinX || cx - r > MaxX || cy + r < MinY || cy - r > MaxY) return false;
        double reach = Math.Max(Math.Min(FineLand, LandFlat), SeaCore) + 10.0 + r, r2 = reach * reach;
        for (int i = 0; i < _x.Length - 1; i++)
        {
            double ax = _x[i], ay = _y[i], dx = _x[i + 1] - ax, dy = _y[i + 1] - ay;
            double ss = dx * dx + dy * dy;
            double t = ss > 1e-12 ? ((cx - ax) * dx + (cy - ay) * dy) / ss : 0.0;
            t = t < 0 ? 0 : (t > 1 ? 1 : t);
            double ex = cx - (ax + t * dx), ey = cy - (ay + t * dy);
            if (ex * ex + ey * ey <= r2) return true;
        }
        return false;
    }

    private double SegDist(int i, double x, double y)
    {
        double ax = _x[i], ay = _y[i], dx = _x[i + 1] - ax, dy = _y[i + 1] - ay;
        double ss = dx * dx + dy * dy;
        double t = ss > 1e-12 ? ((x - ax) * dx + (y - ay) * dy) / ss : 0.0;
        t = t < 0 ? 0 : (t > 1 ? 1 : t);
        double cx = x - (ax + t * dx), cy = y - (ay + t * dy);
        return Math.Sqrt(cx * cx + cy * cy);
    }

    private void SegNormal(int i, out double nx, out double ny)
    {
        double dx = _x[i + 1] - _x[i], dy = _y[i + 1] - _y[i];
        double l = Math.Sqrt(dx * dx + dy * dy);
        if (l < 1e-9) { nx = ny = 0.0; return; }
        nx = -dy / l; ny = dx / l;
    }

    /// <summary>The terrain layer: the height the 25 m terrain takes at (x, y) for the ground h it had there.</summary>
    public double TerrainTarget(double x, double y, double h)
    {
        if (!Nearest(x, y, out double s, out double taper) || taper <= 0.0) return h;
        double e = s + Outline(x, y) * taper;
        if (e >= 0.0)
        {
            double w = s <= LandFlat ? 1.0 : 1.0 - DmDet.Smooth((s - LandFlat) / LandBlend);
            return h + w * taper * (Lip - h);
        }
        double sp = -e;
        double ws = sp <= SeaFlat ? 1.0 : 1.0 - DmDet.Smooth((sp - SeaFlat) / SeaBlend);
        double trench = sp <= TrenchW ? 1.0 : 1.0 - DmDet.Smooth((sp - TrenchW) / TrenchRise);
        return h + ws * taper * (Lip - Drop - h) - taper * TrenchDepth * trench;
    }

    /// <summary>Is unit dir within reach (m) of the lip's outline (the cells the terrain refines, CaveRefine)?</summary>
    public bool NearEdge(double dx, double dy, double dz, double reach)
    {
        Plane(dx, dy, dz, out double x, out double y);
        if (!Nearest(x, y, out double s, out double taper) || taper <= 0.0) return false;
        return Math.Abs(s) <= reach + 0.5 * OutAmp + 1.0;
    }

    /// <summary>Is (x, y) where the scatter lays nothing (NovaScatter): the whole sea side of the lip's outline (the wall,
    /// the terrain's trench, the foot under the dust sea) and the land within FineLand + inland metres of it, where the
    /// fine mesh, not the terrain's grid the objects are laid on, draws the ground.</summary>
    public bool KeepOut(double x, double y, double inland)
    {
        if (!Nearest(x, y, out double s, out double taper) || taper <= 0.0) return false;
        return s + Outline(x, y) * taper < FineLand + inland;
    }

    /// <summary>Is (x, y) in the core of the band, where the fine mesh draws the cliff itself?</summary>
    public bool InCore(double x, double y, out double s, out double taper)
    {
        if (!Nearest(x, y, out s, out taper)) return false;
        return taper > 0.0 && s <= Math.Min(FineLand, LandFlat) && s >= -SeaCore;
    }

    /// <summary>How far (m) seaward of the line the fine mesh draws: the wall, its blocks, the talus and the terrain's
    /// trench under them, not the whole flat foot (it lies under the dust sea).</summary>
    public double SeaCore => Math.Min(SeaFlat, Math.Max(FaceRun * Drop + Protrude + 1.0 + EdgeOut + LedgeCount * LedgeStep + TalusRun * TalusShare * Drop,
                                                         TrenchW + TrenchRise) + 0.5 * OutAmp + 20.0);

    // ---------------------------------------------------------------- the broken rock

    // The block a point is in for joint sizes (a, b): its indices, the distance (m) to the nearest joint line.
    private void Block(double x, double y, double a, double b, long salt, out long i, out long j, out double edge)
    {
        double v = (x * _j2x + y * _j2y) / b;
        double fv = Math.Floor(v);
        j = (long)fv;
        // Rows of blocks staggered like brickwork: each row of family 2 shifts family 1's joints (the golden ratio's
        // fraction: the shore's rock shader finds the same blocks, shore_cliff.gdshader).
        double sj = j * 0.6180339887498949 + salt * 0.1373;
        double shift = sj - Math.Floor(sj);
        double u = (x * _j1x + y * _j1y) / a + shift;
        double fu = Math.Floor(u);
        i = (long)fu;
        double du = Math.Min(u - fu, fu + 1 - u) * a, dv = Math.Min(v - fv, fv + 1 - v) * b;
        edge = Math.Min(du, dv);
    }

    /// <summary>How far (m) the big block at (x, y) moves the lip's outline into the land (+) or out over the sea (-).
    /// </summary>
    public double Outline(double x, double y)
    {
        Block(x, y, BigA, BigB, 0, out long bi, out long bj, out _);
        long g = MountainNoiseCore.HashI(bi, bj, 5, Seed + 101);
        return -((g & 1023) / 1023.0 - 0.5) * OutAmp;
    }

    /// <summary>A point of the plane (x, y) on the land, inland metres behind the line's middle vertex.</summary>
    public void LandPoint(double inland, out double x, out double y)
    {
        int i = Math.Clamp(_x.Length / 2, 0, _x.Length - 2);
        SegNormal(i, out double nx, out double ny);
        x = _x[i] + inland * nx; y = _y[i] + inland * ny;
    }

    /// <summary>The fine mesh's own edge at (x, y) for a mesh of pitch spacing, as FineHeight draws it: e (m, + inland
    /// of it), and the line's taper there. False out of every band.</summary>
    public bool FineEdge(double x, double y, double spacing, out double e, out double taper)
    {
        e = 0.0;
        if (!Nearest(x, y, out double s, out taper)) return false;
        Block(x, y, BigA, BigB, 0, out long bi, out long bj, out _);
        long g = MountainNoiseCore.HashI(bi, bj, 5, Seed + 101);
        double r0 = (g & 1023) / 1023.0, out2 = 0.0;
        if (spacing <= 8.0)
        {
            Block(x, y, BigA / SmallDiv, BigB / SmallDiv, 7, out long si, out long sj, out double se);
            long h2 = MountainNoiseCore.HashI(si, sj, 9, Seed + 131);
            double w2 = 1.0 - DmDet.Smooth(se / Math.Max(1.2, 0.8 * spacing));
            out2 = EdgeOut * ((h2 >> 20) & 1023) / 1023.0 * (1.0 - w2);
        }
        e = s - ((r0 - 0.5) * OutAmp) * taper + out2 * taper;
        return true;
    }

    /// <summary>The fine relief: the absolute height (m above the planet radius) of the cliff at (x, y) for a mesh of
    /// pitch spacing, in the core of the band; ground: the ground the terrain layer gives there (bilinear); facet = the
    /// block's own number in [0, 1] (the rock's drawing); look = the height the rock's drawing reads.</summary>
    public double FineHeight(double x, double y, double spacing, double s, double taper, double ground,
                             out double facet, out double look)
    {
        Block(x, y, BigA, BigB, 0, out long bi, out long bj, out double be);
        long g = MountainNoiseCore.HashI(bi, bj, 5, Seed + 101);
        double r0 = (g & 1023) / 1023.0, r1 = ((g >> 10) & 1023) / 1023.0, r2 = ((g >> 20) & 1023) / 1023.0;
        facet = 0.15 + 0.7 * r2;
        // Joints are drawn only as wide as the grid can show: a crack narrower than two pitches is left out.
        double crackW = Math.Max(CrackW, 0.9 * spacing);
        double crack = spacing <= 12.0 ? 1.0 - DmDet.Smooth(be / crackW) : 0.0;
        double open = 1.0 - crack;
        // Under the lip each block stands out by its own share of Protrude, less in its joints (they read as recesses).
        double prot = Protrude * (0.25 + 0.75 * r1) * open;
        double rim = RimMin + (RimMax - RimMin) * r2, out2 = 0.0;
        if (spacing <= 8.0)
        {
            Block(x, y, BigA / SmallDiv, BigB / SmallDiv, 7, out long si, out long sj, out double se);
            long h2 = MountainNoiseCore.HashI(si, sj, 9, Seed + 131);
            double q0 = (h2 & 1023) / 1023.0, q1 = ((h2 >> 10) & 1023) / 1023.0;
            double w2 = 1.0 - DmDet.Smooth(se / Math.Max(1.2, 0.8 * spacing));
            prot += 1.0 * q0 * (1.0 - w2) * open;
            facet += 0.12 * (q0 - 0.5);
            rim = RimMin + (RimMax - RimMin) * q1;
            out2 = EdgeOut * ((h2 >> 20) & 1023) / 1023.0 * (1.0 - w2);
        }
        prot *= taper;
        double et = s - ((r0 - 0.5) * OutAmp) * taper;    // the terrain's outline (Outline(x, y), its hash read once)
        double e = et + out2 * taper;                      // the fine mesh's own edge, never inland of it
        double drop = Drop * taper;
        double lip = Lip * taper + ground * (1.0 - taper);
        double z;
        look = 0.0;
        if (e >= 0.0)
        {
            // The top. Its first metres behind the outline (the rim, a small block's own width) stand RimUp over the
            // terrain's plateau: a rock edge over the terrain's refined cells and their saw teeth. Further in it lies
            // under the plateau (seen only where the terrain's grid misses the edge). The edge itself is worn a little.
            look = 12.0 + 20.0 * DmDet.Smooth(1.0 - e / 3.0);
            z = et < rim ? lip + RimUp * taper : lip - FineTop;
            if (e < 2.0) z -= 0.6 * (1.0 - e / 2.0) * taper;
            // Inland it goes down under the ground: further where the mesh is coarse (the terrain's grid with it).
            double flat = Math.Min(Math.Max(FineFlat, 6.0 * spacing), LandFlat - 20.0);
            double end = flat + (FineLand - FineFlat);
            if (s > flat)
            {
                double back = DmDet.Smooth((s - flat) / (end - flat));
                z += back * ((ground - FineSinkOut) - z);
            }
            return z;
        }
        // The wall: d metres under the lip at e (m seaward of the outline), -e = FaceRun d + P(d), P the block's
        // standing out: reached over a bevel under the lip (the top edge chipped), then stepping further out at its
        // ledges. P never decreases with d, so d is found by halving.
        double bevel = ProtrudeIn;
        double l0 = 0, l1 = 0, l2 = 0, s0 = 0, s1 = 0, s2 = 0;
        if (spacing <= 16.0)
        {
            for (int k = 0; k < LedgeCount; k++)
            {
                long h3 = MountainNoiseCore.HashI(bi, bj, 11 + k, Seed + 151);
                double u = (h3 & 1023) / 1023.0, v = ((h3 >> 10) & 1023) / 1023.0;
                double dk = drop * (0.12 + 0.26 * k + 0.16 * u), sk = LedgeStep * v * v * open * taper;
                if (k == 0) { l0 = dk; s0 = sk; } else if (k == 1) { l1 = dk; s1 = sk; } else { l2 = dk; s2 = sk; }
            }
        }
        double P(double dd) => prot * Math.Min(dd / bevel, 1.0)
            + s0 * DmDet.Clamp01((dd - l0) / LedgeRun) + s1 * DmDet.Clamp01((dd - l1) / LedgeRun)
            + s2 * DmDet.Clamp01((dd - l2) / LedgeRun);
        double want = -e, atFoot = FaceRun * drop + P(drop);
        if (want < atFoot)
        {
            double lo = 0.0, hi = drop;
            for (int it = 0; it < 18; it++)
            {
                double mid = 0.5 * (lo + hi);
                if (FaceRun * mid + P(mid) < want) lo = mid; else hi = mid;
            }
            double d = 0.5 * (lo + hi);
            z = lip - d;
            look = 70.0 + d;
            // Beds: a slight ledge every 9 to 15 m of height, not right under the lip.
            double ph = d / 12.0 + 0.3 * r1;
            double fr = ph - Math.Floor(ph);
            z += 0.8 * (fr < 0.2 ? fr / 0.2 : 1.0 - (fr - 0.2) / 0.8) * taper * DmDet.Clamp01((d - 2.0) / 4.0);
            return z;
        }
        // The talus: a heap of fallen blocks against the foot, then the flat foot.
        double foot = lip - drop;
        double th = TalusShare * drop, tw = TalusRun * th;
        double dt = want - atFoot;
        double uu = DmDet.Clamp01(dt / tw);
        z = foot + th * (1.0 - uu) * (1.0 - uu) + 2.0 * (r0 - 0.5) * (1.0 - uu);
        look = 70.0 + drop * (1.0 - uu);
        return z;
    }
}
