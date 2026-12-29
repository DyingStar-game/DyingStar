using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using Godot;

/// <summary>
/// A Dying Mountain massif where it stands on a corundum plateau: the crystals of DmMassifCrystals.cs, in the plateau's own
/// rock (terrain_biome.gdshaderinc, corundum_rock) and its colours. DmFineField asks for the tiles (BuildDrawnTile, the
/// client's meshes; BuildCollision, the server's faces) and MassifCrystals gives it the plateau under them (Missing, Put): the
/// mask, whether the ground is corundum, its altitude and its colours, on a lattice laid on the plane's own multiples. All that
/// stands is read from that lattice, so a crystal is the same whatever the tile that draws it. Any thread.
/// </summary>
public partial class DmCrystalNative : RefCounted
{
    /// <summary>Numbers of a site given to Put: mask, corundum (0 or 1), variant, altitude (m), tint (r, g, b), deep tint (r, g, b).</summary>
    public const int SiteNumbers = 10;

    /// <summary>The smallest crystals a tile of each pitch holds, coarsest first (DmFineField.LEVELS); -1: its grid only follows them.</summary>
    private static int Finest(double pitch) => pitch > 100.0 ? -1 : pitch > 50.0 ? 1 : pitch > 12.0 ? 2 : 3;

    /// <summary>How far inside the massif (m) its crystals begin: the plateau's canals have come up to nothing there, and its
    /// blocks stop (PlanetChunk.plateau_free).</summary>
    public const double BeginM = 600.0;

    private DmMassifShape _shape;
    private double _radius, _feather, _step;
    private double _cx, _cy = 1.0, _cz, _ex = 1.0, _ey, _ez, _nx, _ny, _nz;
    // Site (i, j) -> its numbers, the mask turned into metres inside the outline; the last one 1 while it must be asked again.
    private readonly ConcurrentDictionary<(int, int), double[]> _sites = new();

    /// <summary>The massif's numbers (DmMassifNative.Configure), its feather (m) and the step of the lattice (m).</summary>
    public void Configure(Vector3 centre, double radius, double height, double period, long seed, double feather, double step)
    {
        double l = Math.Sqrt((double)centre.X * centre.X + (double)centre.Y * centre.Y + (double)centre.Z * centre.Z);
        _cx = centre.X / l; _cy = centre.Y / l; _cz = centre.Z / l;
        double le = Math.Sqrt(_cz * _cz + _cx * _cx);
        if (le < 1e-12) { _ex = 1.0; _ey = 0.0; _ez = 0.0; }
        else { _ex = _cz / le; _ey = 0.0; _ez = -_cx / le; }
        _nx = _cy * _ez - _cz * _ey; _ny = _cz * _ex - _cx * _ez; _nz = _cx * _ey - _cy * _ex;
        _radius = radius; _feather = feather; _step = step;
        _shape = new DmMassifShape(height, period, seed, radius, _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz);
    }

    /// <summary>How far (m) from its corundum a massif is changed by it; read: how far past a tile the lattice must be known for that.</summary>
    public double Around(bool read) => 2.0 * DmMassifShape.CrystalCell[0] + DmMassifShape.CrystalReach[0] + (read ? (NearSites - 1) * _step : 0.0);

    /// <summary>The sites (i, j, one after the other) of the lattice the rectangle needs and has not got.</summary>
    public int[] Missing(double x0, double y0, double x1, double y1)
    {
        var o = new List<int>();
        for (int j = Site(y0) - 1; j <= Site(y1) + 1; j++)
            for (int i = Site(x0) - 1; i <= Site(x1) + 1; i++)
                if (!_sites.TryGetValue((i, j), out double[] s) || s[SiteNumbers] > 0.5) { o.Add(i); o.Add(j); }
        return o.ToArray();
    }

    /// <summary>The HEALPix pixels (nside) the Missing sites of the rectangle lie in, each once: the data to wait for.</summary>
    public long[] Pixels(long nside, double x0, double y0, double x1, double y1)
    {
        int[] sites = Missing(x0, y0, x1, y1);
        var o = new SortedSet<long>();
        for (int k = 0; k < sites.Length; k += 2)
        {
            double e = sites[k] * _step / _radius, n = sites[k + 1] * _step / _radius;
            Vector3 d = new Vector3(_cx + _ex * e + _nx * n, _cy + _ey * e + _ny * n, _cz + _ez * e + _nz * n).Normalized();
            o.Add(HealpixNative.Vec2PixNest(nside, d.X, d.Y, d.Z));
        }
        var list = new long[o.Count];
        o.CopyTo(list);
        return list;
    }

    /// <summary>Has the site been read, were it from data still downloading (Put)?</summary>
    public bool Known(int i, int j) => _sites.ContainsKey((i, j));

    /// <summary>What the caller read at those sites, SiteNumbers a site. ready: 0 where it must be read again (still downloading).</summary>
    public void Put(int[] sites, double[] numbers, byte[] ready)
    {
        for (int k = 0; k < ready.Length; k++)
        {
            var s = new double[SiteNumbers + 1];
            Array.Copy(numbers, k * SiteNumbers, s, 0, SiteNumbers);
            s[0] = Depth(s[0]);
            s[SiteNumbers] = ready[k] == 0 ? 1.0 : 0.0;
            _sites[(sites[2 * k], sites[2 * k + 1])] = s;
        }
    }

    private int Site(double x) => (int)Math.Floor(x / _step + 0.5);

    /// <summary>Metres inside the outline from the mask (a smoothstep over the feather), by halves: the same on every machine.</summary>
    private double Depth(double mask)
    {
        double lo = 0.0, hi = 1.0;
        for (int k = 0; k < 40; k++)
        {
            double t = 0.5 * (lo + hi);
            if (t * t * (3.0 - 2.0 * t) < mask) lo = t; else hi = t;
        }
        return mask <= 0.0 ? 0.0 : hi * _feather;
    }

    /// <summary>The plateau at a point of the plane.</summary>
    private struct Place
    {
        public double Depth, Mask, Corundum, Ground;
        public Color Tint, Deep;
        public int Variant;
    }

    /// <summary>Reads the lattice at (x, y): each site weighs over three steps (a quadratic B-spline), without a crease.</summary>
    private Place At(double x, double y, bool colours)
    {
        double u = x / _step, v = y / _step;
        int i0 = (int)Math.Floor(u + 0.5), j0 = (int)Math.Floor(v + 0.5);
        double tx = u - i0, ty = v - j0;
        Span<double> wx = stackalloc double[] { 0.5 * (0.5 - tx) * (0.5 - tx), 0.75 - tx * tx, 0.5 * (0.5 + tx) * (0.5 + tx) };
        Span<double> wy = stackalloc double[] { 0.5 * (0.5 - ty) * (0.5 - ty), 0.75 - ty * ty, 0.5 * (0.5 + ty) * (0.5 + ty) };
        Span<double> sum = stackalloc double[6];
        var p = new Place();
        double depth = 0.0, best = 0.0;
        for (int j = 0; j < 3; j++)
            for (int i = 0; i < 3; i++)
            {
                if (!_sites.TryGetValue((i0 + i - 1, j0 + j - 1), out double[] s)) continue;
                double w = wx[i] * wy[j];
                depth += w * s[0]; p.Ground += w * s[3];
                if (s[1] < 0.5) continue;
                p.Corundum += w;
                if (!colours) continue;
                for (int c = 0; c < 6; c++) sum[c] += w * s[4 + c];
                if (w > best) { best = w; p.Variant = (int)s[2]; }
            }
        p.Depth = depth;
        p.Mask = DmDet.Smooth(depth / _feather);
        if (colours && p.Corundum > 0.0)
        {
            double k = 1.0 / p.Corundum;
            p.Tint = new Color((float)(sum[0] * k), (float)(sum[1] * k), (float)(sum[2] * k));
            p.Deep = new Color((float)(sum[3] * k), (float)(sum[4] * k), (float)(sum[5] * k));
        }
        return p;
    }

    /// <summary>How far (sites) the corundum is felt in the usual rock around it: its crystals pierce it there, its veins run through it.</summary>
    private const int NearSites = 5;
    // Site (i, j) -> how much corundum lies around it (0 to 1) and its mean colour (r, g, b).
    private readonly ConcurrentDictionary<(int, int), double[]> _near = new();

    private double[] NearSite(int i, int j)
    {
        if (_near.TryGetValue((i, j), out double[] o)) return o;
        o = new double[4];
        bool whole = true;
        const double All = (NearSites + 1) * (NearSites + 1);
        for (int b = -NearSites; b <= NearSites; b++)
            for (int a = -NearSites; a <= NearSites; a++)
            {
                if (!_sites.TryGetValue((i + a, j + b), out double[] s)) { whole = false; continue; }
                whole &= s[SiteNumbers] < 0.5;
                if (s[1] < 0.5) continue;
                double w = (NearSites + 1 - Math.Abs(a)) * (NearSites + 1 - Math.Abs(b)) / (All * All);
                o[0] += w;
                for (int c = 0; c < 3; c++) o[1 + c] += w * s[4 + c];
            }
        if (whole) _near[(i, j)] = o;
        return o;
    }

    /// <summary>How near the corundum is, off it: 1 at its edge, 0 from about two kilometres. colour: its own there.</summary>
    private double Near(double x, double y, out Color colour)
    {
        double u = x / _step, v = y / _step;
        int i0 = (int)Math.Floor(u + 0.5), j0 = (int)Math.Floor(v + 0.5);
        double tx = u - i0, ty = v - j0;
        Span<double> wx = stackalloc double[] { 0.5 * (0.5 - tx) * (0.5 - tx), 0.75 - tx * tx, 0.5 * (0.5 + tx) * (0.5 + tx) };
        Span<double> wy = stackalloc double[] { 0.5 * (0.5 - ty) * (0.5 - ty), 0.75 - ty * ty, 0.5 * (0.5 + ty) * (0.5 + ty) };
        Span<double> sum = stackalloc double[4];
        for (int j = 0; j < 3; j++)
            for (int i = 0; i < 3; i++)
            {
                double[] s = NearSite(i0 + i - 1, j0 + j - 1);
                for (int c = 0; c < 4; c++) sum[c] += wx[i] * wy[j] * s[c];
            }
        double k = sum[0] > 0.0 ? 1.0 / sum[0] : 0.0;
        colour = new Color((float)(sum[1] * k), (float)(sum[2] * k), (float)(sum[3] * k));
        return DmDet.Smooth(2.0 * sum[0]);
    }

    /// <summary>What the crystals stand on: the corundum, or the usual rock near it.</summary>
    private DmMassifShape.Soil Soil(double x, double y)
    {
        Place p = At(x, y, false);
        double share = p.Corundum > 0.5 ? 1.0 : p.Mask < Begin ? 0.0 : Near(x, y, out _);
        return new DmMassifShape.Soil { Mask = share > 0.05 ? p.Mask : 0.0, Share = share, Rock = 1.0 - Share(p.Corundum) };
    }

    /// <summary>The corundum nearest to a point (sites, not whole numbers): its site, null without any that is felt there.</summary>
    private double[] Nearest(double u, double v)
    {
        int i0 = (int)Math.Floor(u), j0 = (int)Math.Floor(v);
        double[] best = null;
        double least = double.MaxValue;
        for (int r = 0; r <= NearSites + 1 && best == null; r++)
            for (int b = -r; b <= r; b++)
                for (int a = -r; a <= r; a += Math.Abs(b) == r || a == r ? 1 : 2 * r)
                {
                    if (!_sites.TryGetValue((i0 + a, j0 + b), out double[] s) || s[1] < 0.5) continue;
                    double dx = i0 + a + 0.5 - u, dy = j0 + b + 0.5 - v, d = dx * dx + dy * dy;
                    if (d < least) { least = d; best = s; }
                }
        return best;
    }

    /// <summary>A crystal wears one site's own colours, among those around it: a mean of them is none of the plateau's (blue and brown
    /// make grey).</summary>
    private void Own(DmMassifShape.Crystal c, ref Place p)
    {
        double a = c.Tone * 13.7, b = c.Tone * 71.3;
        Wear(c.X / _step + a - Math.Floor(a), c.Y / _step + b - Math.Floor(b), ref p);
    }

    private void Wear(double u, double v, ref Place p)
    {
        double[] s = Nearest(u, v);
        if (s == null) return;
        p.Variant = (int)s[2];
        p.Tint = new Color((float)s[4], (float)s[5], (float)s[6]);
        p.Deep = new Color((float)s[7], (float)s[8], (float)s[9]);
    }

    /// <summary>The massif's mask on the corundum, 0 off it.</summary>
    private double Mask(double x, double y)
    {
        Place p = At(x, y, false);
        return p.Corundum > 0.5 ? p.Mask : 0.0;
    }

    private double Begin => DmDet.Smooth(BeginM / _feather);

    /// <summary>Does any corundum lie in the rectangle? Its sites are known (Missing, Put).</summary>
    public bool Any(double x0, double y0, double x1, double y1)
    {
        for (int j = Site(y0) - 1; j <= Site(y1) + 1; j++)
            for (int i = Site(x0) - 1; i <= Site(x1) + 1; i++)
                if (_sites.TryGetValue((i, j), out double[] s) && s[1] > 0.5) return true;
        return false;
    }

    /// <summary>(x east, y north) of a direction of the planet.</summary>
    private void PlaneOf(Vector3 d, out double x, out double y)
    {
        double t = d.X * _cx + d.Y * _cy + d.Z * _cz;
        x = (d.X * _ex + d.Y * _ey + d.Z * _ez) / t * _radius; y = (d.X * _nx + d.Y * _ny + d.Z * _nz) / t * _radius;
    }

    /// <summary>The rectangle [x0, y0, x1, y1] of the plane that holds those directions.</summary>
    public double[] Bounds(Vector3[] dirs)
    {
        var o = new[] { double.MaxValue, double.MaxValue, double.MinValue, double.MinValue };
        foreach (Vector3 d in dirs)
        {
            PlaneOf(d, out double x, out double y);
            o[0] = Math.Min(o[0], x); o[1] = Math.Min(o[1], y); o[2] = Math.Max(o[2], x); o[3] = Math.Max(o[3], y);
        }
        return o;
    }

    /// <summary>How high (m) the corundum massif's ground stands over the plateau's at each direction, as its finest tiles draw it: 0
    /// where it still lies under it.</summary>
    public float[] Over(Vector3[] dirs)
    {
        var o = new float[dirs.Length];
        for (int k = 0; k < o.Length; k++) o[k] = (float)Over(dirs[k]);
        return o;
    }

    private double Over(Vector3 dir)
    {
        PlaneOf(dir, out double x, out double y);
        Place p = At(x, y, false);
        if (p.Mask <= 0.0 || p.Corundum <= 0.0) return 0.0;
        double h = DmMassifShape.Sheet(_shape.Seat(x, y, p.Mask)) * Share(p.Corundum);
        return Math.Max(0.0, h - FootSinkM * (1.0 - DmDet.Smooth(h / DmFineMesh.FootM)));
    }

    /// <summary>Do the plateau's blocks go on over a direction, up the massif's foot, to where its crystals begin? mountain: how much of
    /// a mountain keeps the canals off there (PlanetData.mountain_mask); more than this massif's own share is another's, or a plain's
    /// inside it.</summary>
    public bool Climbs(Vector3 dir, double mountain)
    {
        PlaneOf(dir, out double x, out double y);
        Place p = At(x, y, false);
        return p.Corundum > 0.5 && p.Mask < Begin && mountain <= DmDet.Smooth((p.Depth + 300.0) / BeginM) + 0.02;
    }

    /// <summary>Does the ground at a direction wear the corundum's rock?</summary>
    public bool On(Vector3 dir)
    {
        PlaneOf(dir, out double x, out double y);
        return At(x, y, false).Corundum > 0.5;
    }

    /// <summary>Is a direction on the massif's crystals?</summary>
    public bool Holds(Vector3 dir)
    {
        PlaneOf(dir, out double x, out double y);
        return Mask(x, y) >= Begin;
    }

    /// <summary>The finest tiles' sink where the massif has not risen (DmFineField: RIM_SINK_M + MASSIF_SINK_PER_PITCH × 4 m).</summary>
    private const double FootSinkM = 16.0;

    /// <summary>How much of the relief is the corundum's, by the share of corundum around: none off it, so that the usual rock keeps its own
    /// to the last metre.</summary>
    private static double Share(double corundum) => DmDet.Smooth((corundum - 0.5) / 0.5);

    /// <summary>Does the ground wear the corundum (from 0.5)? The edge goes in and out of the usual rock by tongues.</summary>
    private static double Worn(double corundum, double x, double y)
    {
        double w = DmDet.Smooth((corundum - 0.1) / 0.8);
        if (w <= 0.0 || w >= 1.0) return w;
        double n = 0.6 * MountainNoiseCore.Vnoise(x / 420.0, y / 420.0, 0.5, 7103) + 0.4 * MountainNoiseCore.Vnoise(x / 130.0, y / 130.0, 0.5, 7109);
        return w + 5.0 * w * (1.0 - w) * (n - 0.5);
    }

    /// <summary>The massif's relief over a tile: its usual rock (DmMaskedMassif) off the corundum, the ground between the crystals on it,
    /// going from one to the other; over a coarse tile, the crystals too.</summary>
    private sealed class Relief : IDmHeight
    {
        private readonly DmCrystalNative _on;
        private readonly IDmHeight _rock;
        private readonly double _x0, _y0, _pitch;
        private readonly int _n;
        private readonly double[] _far;

        /// <summary>The points of the grid (the ring around it too) a crystal's top is drawn at.</summary>
        public readonly bool[] Stands;

        public Relief(DmCrystalNative on, IDmHeight rock, double x0, double y0, int cells, double pitch, double[] far)
        { _on = on; _rock = rock; _x0 = x0 - pitch; _y0 = y0 - pitch; _pitch = pitch; _n = cells + 3; _far = far; Stands = new bool[far?.Length ?? 0]; }

        public double Reach => double.MaxValue;

        public double Height(double x, double y, double spacing)
        {
            Place p = _on.At(x, y, false);
            double w = Share(p.Corundum), h = w > 0.0 ? DmMassifShape.Sheet(_on._shape.Seat(x, y, p.Mask)) : 0.0;
            if (w < 1.0) h = h * w + _rock.Height(x, y, spacing) * (1.0 - w);
            if (_far == null) return h;
            int i = (int)Math.Floor((x - _x0) / _pitch + 0.5), j = (int)Math.Floor((y - _y0) / _pitch + 0.5);
            if (i < 0 || j < 0 || i >= _n || j >= _n || _far[j * _n + i] <= h) return h;
            Stands[j * _n + i] = true;
            return _far[j * _n + i];
        }
    }

    /// <summary>The crystals' tops over a coarse tile's grid and the ring around it (m over the plateau), -inf beside them.</summary>
    private double[] Tops(double x0, double y0, int cells, double pitch)
    {
        int n = cells + 3;
        double ax = x0 - pitch, ay = y0 - pitch, side = (n - 1) * pitch, most = DmMassifShape.CrystalReach[0];
        var found = new List<DmMassifShape.Crystal>();
        _shape.Crystals(0, ax - most, ay - most, ax + side + most, ay + side + most, Soil, Begin, found);
        most = DmMassifShape.CrystalReach[1];
        _shape.Crystals(1, ax - most, ay - most, ax + side + most, ay + side + most, Soil, Begin, found);
        var o = new double[n * n];
        Array.Fill(o, double.NegativeInfinity);
        foreach (DmMassifShape.Crystal c in found)
        {
            int i0 = Math.Max(0, (int)Math.Ceiling((c.X - c.Reach - ax) / pitch)), i1 = Math.Min(n - 1, (int)Math.Floor((c.X + c.Reach - ax) / pitch));
            int j0 = Math.Max(0, (int)Math.Ceiling((c.Y - c.Reach - ay) / pitch)), j1 = Math.Min(n - 1, (int)Math.Floor((c.Y + c.Reach - ay) / pitch));
            for (int j = j0; j <= j1; j++)
                for (int i = i0; i <= i1; i++)
                    o[j * n + i] = Math.Max(o[j * n + i], c.Top(ax + i * pitch, ay + j * pitch));
        }
        return o;
    }

    private DmMaskedMassif Rock(double[] mask, int groundN, double gx0, double gy0, double groundPitch)
        => new(_shape, mask, groundN, gx0, gy0, groundPitch);

    private Godot.Collections.Array Grid(IDmHeight relief, double x0, double y0, int cells, double pitch, double[] ground, int groundN,
        double gx0, double gy0, double groundPitch, Vector3 origin, double sink, double skirt)
        => DmFineMesh.BuildTile(relief, _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz, _radius, x0, y0, cells, pitch, ground, groundN,
            gx0, gy0, groundPitch, origin.X, origin.Y, origin.Z, sink, skirt);

    private Vector3 PointAt(double x, double y, double alt, Vector3 origin)
    {
        double dx = _cx + (_ex * x + _nx * y) / _radius, dy = _cy + (_ey * x + _ny * y) / _radius, dz = _cz + (_ez * x + _nz * y) / _radius;
        double s = (_radius + alt) / Math.Sqrt(dx * dx + dy * dy + dz * dz);
        return new Vector3(dx * s - origin.X, dy * s - origin.Y, dz * s - origin.Z);
    }

    /// <summary>The altitude a crystal is seated from: the lattice's for the great ones, which stand over many tiles; the tile's own ground
    /// for the others.</summary>
    private double Under(DmMassifShape.Crystal c, double[] ground, int groundN, double gx0, double gy0, double groundPitch)
    {
        if (c.Size < 2) return At(c.X, c.Y, false).Ground;
        double fx = Math.Clamp((c.X - gx0) / groundPitch, 0, groundN - 1.000001), fy = Math.Clamp((c.Y - gy0) / groundPitch, 0, groundN - 1.000001);
        int ix = (int)fx, iy = (int)fy;
        double tx = fx - ix, ty = fy - iy, a = ground[iy * groundN + ix], b = ground[iy * groundN + ix + 1];
        double lo = a + (b - a) * tx;
        a = ground[(iy + 1) * groundN + ix]; b = ground[(iy + 1) * groundN + ix + 1];
        return lo + (a + (b - a) * tx - lo) * ty;
    }

    /// <summary>The massif's tile as DmMassifNative.BuildDrawnTile gives it ([vertices, normals, indices, colours, look]), its triangles on the
    /// corundum left out, and three more: the corundum's own mesh ([vertices, normals, indices, colours, UV, CUSTOM0, CUSTOM3], empty
    /// without any), the Nova variants of its palette (four), and what each grid vertex wears of the corundum (the first (cells + 1)²:
    /// its colour, its variant as alpha, -1 on the usual rock), for the strips that join two levels.</summary>
    public Godot.Collections.Array BuildDrawnTile(DmMassifNative rock, double x0, double y0, int cells, double pitch, double[] ground, int groundN,
        double gx0, double gy0, double groundPitch, double[] mask, double[] tint, Vector3 origin, double sink, double skirt)
    {
        int finest = Finest(pitch), n = cells + 1;
        var masked = Rock(mask, groundN, gx0, gy0, groundPitch);
        var relief = new Relief(this, masked, x0, y0, cells, pitch, finest < 0 ? Tops(x0, y0, cells, pitch) : null);
        Godot.Collections.Array arr = Grid(relief, x0, y0, cells, pitch, ground, groundN, gx0, gy0, groundPitch, origin, sink, skirt);
        Vector3[] verts = arr[0].AsVector3Array(), norms = arr[1].AsVector3Array();
        int[] idx = arr[2].AsInt32Array();
        // What each vertex stands on.
        var on = new float[verts.Length];
        var places = new Place[n * n];
        bool all = true;
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
            {
                double x = x0 + i * pitch, y = y0 + j * pitch;
                int k = j * n + i;
                places[k] = At(x, y, true);
                bool stands = relief.Stands.Length > 0 && relief.Stands[(j + 1) * (n + 2) + i + 1];
                on[k] = stands ? 1.0f : (float)Worn(places[k].Corundum, x, y);
                if (on[k] >= 0.5f && places[k].Corundum < 0.05) Wear(x / _step + 0.5, y / _step + 0.5, ref places[k]);
                all &= on[k] >= 0.5f;
            }
        Border(cells, (from, to) => on[to] = on[from]);
        Color[] look = Array.Empty<Color>();
        if (!all)
        {
            // The usual rock's look, on its own relief: what the corundum wears is not drawn from it.
            var other = rock.BuildDrawnTile(_radius, x0, y0, cells, pitch, ground, groundN, gx0, gy0, groundPitch, mask, tint, origin, sink, skirt);
            // Near the corundum its colour runs through the rock (dm_massif.gdshader): how much, then the colour.
            Color[] plain = other[3].AsColorArray();
            for (int j = 0; j < n; j++)
                for (int i = 0; i < n; i++)
                {
                    int k = j * n + i;
                    float near = (float)Near(x0 + i * pitch, y0 + j * pitch, out Color its), t = Math.Min(3.0f * near, 1.0f);
                    Color was = plain[k];
                    plain[k] = new Color(near, was.G + (its.R - was.G) * t, was.B + (its.G - was.B) * t, was.A + (its.B - was.A) * t);
                }
            Border(cells, (from, to) => plain[to] = plain[from]);
            arr[3] = plain;
            look = other[4].AsColorArray();
        }
        arr.Add(look);
        var mine = new List<int>();
        var theirs = new List<int>();
        for (int t = 0; t + 2 < idx.Length; t += 3)
        {
            bool cor = on[idx[t]] >= 0.5f && on[idx[t + 1]] >= 0.5f && on[idx[t + 2]] >= 0.5f;
            (cor ? mine : theirs).AddRange(new[] { idx[t], idx[t + 1], idx[t + 2] });
        }
        arr[2] = theirs.ToArray();
        var mesh = new Mesh();
        // The ground between the crystals: dust where it lies flat, bare rock where it does not (corundum_rock.gdshaderinc). In the
        // outer band, where the plateau's blocks go on, it wears them painted when they are too far to stand.
        var place = new int[verts.Length];
        Array.Fill(place, -1);
        foreach (int v in mine)
        {
            if (place[v] < 0)
            {
                int g = v < n * n ? v : BorderOf(v - n * n, cells);
                Place p = places[g];
                Vector3 up = (origin + verts[v]).Normalized();
                double flat = norms[v].Dot(up);
                float code = finest < 0 ? 2600.0f : p.Mask < Begin && pitch > 12.0 ? 4000.0f : 13000.0f + (float)(100.0 * DmDet.Smooth((0.92 - flat) / 0.3));
                place[v] = mesh.Add(verts[v], norms[v], p.Tint, Vector2.Zero, code, p.Variant);
            }
            mesh.Index.Add(place[v]);
        }
        if (finest >= 0)
        {
            var found = new List<DmMassifShape.Crystal>();
            for (int s = 0; s <= finest; s++)
                _shape.Crystals(s, x0, y0, x0 + cells * pitch, y0 + cells * pitch, Soil, Begin, found);
            var faces = new Faces();
            foreach (DmMassifShape.Crystal c in found)
                Draw(mesh, c, faces, Under(c, ground, groundN, gx0, gy0, groundPitch), origin, pitch <= 16.0);
        }
        arr.Add(mesh.Arrays());
        arr.Add(mesh.Palette);
        var wear = new Color[n * n];
        for (int k = 0; k < wear.Length; k++)
            wear[k] = new Color(places[k].Tint, on[k] >= 0.5f ? places[k].Variant : -1.0f);
        arr.Add(wear);
        return arr;
    }

    /// <summary>A mesh of the terrain's own material: CUSTOM0 as PlateauBlocksNative.Mesh writes it, one slot of the palette a vertex.</summary>
    private sealed class Mesh
    {
        public readonly List<Vector3> Verts = new(), Norms = new();
        public readonly List<Color> Colours = new();
        public readonly List<Vector2> Uv = new();
        public readonly List<float> Custom = new();
        public readonly List<byte> Slots = new();
        public readonly List<int> Index = new();
        public readonly int[] Palette = new int[4];
        private int _slots;

        public int Slot(int variant)
        {
            for (int k = 0; k < _slots; k++)
                if (Palette[k] == variant) return k;
            if (_slots == 4) return 0;
            Palette[_slots] = variant;
            return _slots++;
        }

        public int Add(Vector3 at, Vector3 normal, Color colour, Vector2 uv, float code, int variant)
        {
            int slot = Slot(variant);
            Verts.Add(at); Norms.Add(normal); Colours.Add(colour); Uv.Add(uv);
            Custom.Add(0.0f); Custom.Add(0.0f); Custom.Add(0.0f); Custom.Add(code);
            for (int k = 0; k < 4; k++) Slots.Add(k == slot ? (byte)255 : (byte)0);
            return Verts.Count - 1;
        }

        public Godot.Collections.Array Arrays() => Index.Count == 0 ? new Godot.Collections.Array()
            : new Godot.Collections.Array { Verts.ToArray(), Norms.ToArray(), Index.ToArray(), Colours.ToArray(), Uv.ToArray(), Custom.ToArray(), Slots.ToArray() };
    }

    /// <summary>The corundum's part of the strips joining a tile to coarser ones (DmFineField._update_joins), as BuildDrawnTile gives it: the
    /// triangles whose three corners wear it (wear). palette: the tile's own.</summary>
    public Godot.Collections.Array BuildJoin(Vector3[] verts, Vector3[] norms, int[] idx, Color[] wear, int[] palette)
    {
        var mesh = new Mesh();
        foreach (int v in palette) if (v > 0) mesh.Slot(v);
        for (int k = 0; k < verts.Length; k++)
            mesh.Add(verts[k], norms[k], new Color(wear[k], 1.0f), Vector2.Zero, 2600.0f, wear[k].A > 0.0f ? (int)wear[k].A : palette[0]);
        for (int t = 0; t + 2 < idx.Length; t += 3)
            if (wear[idx[t]].A > 0.0f && wear[idx[t + 1]].A > 0.0f && wear[idx[t + 2]].A > 0.0f)
                mesh.Index.AddRange(new[] { idx[t], idx[t + 1], idx[t + 2] });
        return mesh.Arrays();
    }

    /// <summary>The triangles BuildJoin leaves to the usual rock.</summary>
    public int[] Others(int[] idx, Color[] wear)
    {
        var o = new List<int>();
        for (int t = 0; t + 2 < idx.Length; t += 3)
            if (!(wear[idx[t]].A > 0.0f && wear[idx[t + 1]].A > 0.0f && wear[idx[t + 2]].A > 0.0f))
                o.AddRange(new[] { idx[t], idx[t + 1], idx[t + 2] });
        return o.ToArray();
    }

    private sealed class Faces
    {
        public readonly List<double> P = new();
        public readonly List<int> Count = new(), Plane = new();
    }

    /// <summary>One crystal, each face flat. close: its faces carry the way to their edges (worn pale), a middle point each.</summary>
    private void Draw(Mesh mesh, DmMassifShape.Crystal c, Faces f, double under, Vector3 origin, bool close)
    {
        f.P.Clear(); f.Count.Clear(); f.Plane.Clear();
        DmMassifShape.Faces(c, f.P, f.Count, f.Plane);
        Place p = At(c.X, c.Y, true);
        Own(c, ref p);
        Vector3 up = (origin + PointAt(c.X, c.Y, under + c.Z, origin)).Normalized();
        CanalWallNative.SlabPlane(up, out Vector3 ta, out Vector3 tb);
        // The plane's axes there (the plane is the ground's to a few hundredths of a degree a kilometre).
        Vector3 east = PointAt(c.X + 100.0, c.Y, under, Vector3.Zero) - PointAt(c.X, c.Y, under, Vector3.Zero);
        Vector3 north = PointAt(c.X, c.Y + 100.0, under, Vector3.Zero) - PointAt(c.X, c.Y, under, Vector3.Zero);
        east = east.Normalized(); north = north.Normalized();
        // Its pillars run along its axis, not down: how far they go sideways a metre up.
        Vector3 lean = east * c.Lx + north * c.Ly;
        var way = new Vector2(lean.Dot(ta), lean.Dot(tb));
        // The plateau's own colour, a little richer from one crystal to the next.
        float rich = (float)(0.24 * (c.Tone - 0.35));
        Color light = p.Tint.Lerp(p.Deep, Math.Clamp(rich, 0.0f, 0.7f));
        float size = c.Size == 0 ? 11000.0f : 12000.0f;
        double foot = Math.Min(0.0, -0.1 * c.Tip), tall = Math.Max(c.Tall - foot, 1.0);
        int at = 0;
        for (int k = 0; k < f.Count.Count; k++)
        {
            int n = f.Count[k], plane = f.Plane[k];
            Vector3 normal = (east * c.A[plane] + north * c.B[plane] + up * c.C[plane]).Normalized();
            bool wall = c.C[plane] < 0.72;
            int first = mesh.Verts.Count;
            double mx = 0.0, my = 0.0, mz = 0.0;
            // One way round or the other, its front is the outside.
            bool turned = Turned(f.P, at, n, c.A[plane], c.B[plane], c.C[plane]);
            for (int q = 0; q < n; q++)
            {
                double x = f.P[at + 3 * q], y = f.P[at + 3 * q + 1], z = f.P[at + 3 * q + 2];
                mx += x / n; my += y / n; mz += z / n;
                Point(x, y, z);
            }
            if (close && n > 3)
            {
                // The middle, as far from the edges as the nearest one is.
                double edge = double.MaxValue;
                for (int q = 0; q < n; q++)
                {
                    int r = at + 3 * q, s = at + 3 * ((q + 1) % n);
                    double ux = f.P[s] - f.P[r], uy = f.P[s + 1] - f.P[r + 1], uz = f.P[s + 2] - f.P[r + 2], l = Math.Sqrt(ux * ux + uy * uy + uz * uz);
                    if (l < 1e-6) continue;
                    double vx = mx - f.P[r], vy = my - f.P[r + 1], vz = mz - f.P[r + 2], d = (vx * ux + vy * uy + vz * uz) / l;
                    edge = Math.Min(edge, Math.Sqrt(Math.Max(vx * vx + vy * vy + vz * vz - d * d, 0.0)));
                }
                int middle = Point(mx, my, mz, edge);
                for (int q = 0; q < n; q++) Triangle(middle, first + q, first + (q + 1) % n);
            }
            else
            {
                for (int q = 1; q + 1 < n; q++) Triangle(first, first + q, first + q + 1);
            }
            at += 3 * n;

            int Point(double x, double y, double z, double edge = 0.0)
            {
                float down = (float)Math.Clamp(1.0 - (z - foot) / tall, 0.0, 1.0);
                // Without its middle a face keeps the look of one, away from its edges.
                float code = wall ? size + down : 5000.0f + (float)(close ? edge : c.Kind[plane] == 2 ? 0.0 : 12.0);
                Color colour = wall ? light.Lerp(p.Deep, 0.25f * CanalWallNative.Smooth(0.0f, 0.55f, down)) : light;
                return mesh.Add(PointAt(c.X + x, c.Y + y, under + c.Z + z, origin), normal, colour, way, code, p.Variant);
            }

            void Triangle(int a, int b, int d)
            {
                mesh.Index.Add(a); mesh.Index.Add(turned ? b : d); mesh.Index.Add(turned ? d : b);
            }
        }
    }

    /// <summary>Do a face's corners turn clockwise seen from outside (from where its normal points)?</summary>
    private static bool Turned(List<double> p, int at, int n, double a, double b, double c)
    {
        double sum = 0.0;
        for (int q = 1; q + 1 < n; q++)
        {
            int s = at + 3 * q, t = s + 3;
            double ux = p[s] - p[at], uy = p[s + 1] - p[at + 1], uz = p[s + 2] - p[at + 2];
            double vx = p[t] - p[at], vy = p[t + 1] - p[at + 1], vz = p[t + 2] - p[at + 2];
            sum += a * (uy * vz - uz * vy) + b * (uz * vx - ux * vz) + c * (ux * vy - uy * vx);
        }
        return sum < 0.0;
    }

    /// <summary>The faces a player meets on a tile, three corners a face, relative to origin: its ground (its skirt left out) and the crystals
    /// that stand on it, whichever tile they are seated in.</summary>
    public Vector3[] BuildCollision(double x0, double y0, int cells, double pitch, double[] ground, int groundN, double gx0, double gy0,
        double groundPitch, double[] mask, Vector3 origin, double sink)
    {
        Godot.Collections.Array arr = Grid(new Relief(this, Rock(mask, groundN, gx0, gy0, groundPitch), x0, y0, cells, pitch, null), x0, y0, cells,
            pitch, ground, groundN, gx0, gy0, groundPitch, origin, sink, 1.0);
        Vector3[] verts = arr[0].AsVector3Array();
        int[] idx = arr[2].AsInt32Array();
        var o = new List<Vector3>(cells * cells * 6);
        for (int k = 0; k < cells * cells * 6; k++) o.Add(verts[idx[k]]);
        double side = cells * pitch, x1 = x0 + side, y1 = y0 + side;
        var found = new List<DmMassifShape.Crystal>();
        for (int s = 0; s <= Finest(pitch); s++)
        {
            double most = DmMassifShape.CrystalReach[s];
            _shape.Crystals(s, x0 - most, y0 - most, x1 + most, y1 + most, Soil, Begin, found);
        }
        var f = new Faces();
        foreach (DmMassifShape.Crystal c in found)
        {
            if (c.X + c.Reach < x0 || c.X - c.Reach > x1 || c.Y + c.Reach < y0 || c.Y - c.Reach > y1) continue;
            // The small ones over the edge stand on their own tile's ground, a little off this one's: left to that tile, which has them whole.
            if (c.Size >= 2 && (c.X < x0 || c.X >= x1 || c.Y < y0 || c.Y >= y1)) continue;
            f.P.Clear(); f.Count.Clear(); f.Plane.Clear();
            DmMassifShape.Faces(c, f.P, f.Count, f.Plane);
            double under = Under(c, ground, groundN, gx0, gy0, groundPitch);
            int at = 0;
            for (int k = 0; k < f.Count.Count; k++)
            {
                int n = f.Count[k], plane = f.Plane[k];
                double ax = double.MaxValue, ay = double.MaxValue, bx = double.MinValue, by = double.MinValue;
                for (int q = 0; q < n; q++)
                {
                    ax = Math.Min(ax, c.X + f.P[at + 3 * q]); bx = Math.Max(bx, c.X + f.P[at + 3 * q]);
                    ay = Math.Min(ay, c.Y + f.P[at + 3 * q + 1]); by = Math.Max(by, c.Y + f.P[at + 3 * q + 1]);
                }
                // A small one is this tile's alone, whole: what hangs over the edge would be missing from the next tile too.
                if (c.Size >= 2 || (bx >= x0 && ax <= x1 && by >= y0 && ay <= y1))
                {
                    bool turned = Turned(f.P, at, n, c.A[plane], c.B[plane], c.C[plane]);
                    Vector3 P(int q) => PointAt(c.X + f.P[at + 3 * q], c.Y + f.P[at + 3 * q + 1], under + c.Z + f.P[at + 3 * q + 2], origin);
                    for (int q = 1; q + 1 < n; q++)
                    {
                        o.Add(P(0)); o.Add(P(turned ? q : q + 1)); o.Add(P(turned ? q + 1 : q));
                    }
                }
                at += 3 * n;
            }
        }
        return o.ToArray();
    }

    /// <summary>The skirt's vertices and the border's they hang from, in DmFineMesh's order.</summary>
    private static void Border(int cells, Action<int, int> pair)
    {
        int n = cells + 1;
        for (int t = 0; t < 4 * cells; t++) pair(BorderOf(t, cells), n * n + t);
    }

    private static int BorderOf(int t, int cells)
    {
        int n = cells + 1, k = t % cells;
        return (t / cells) switch { 0 => k, 1 => k * n + cells, 2 => cells * n + cells - k, _ => (cells - k) * n };
    }
}
