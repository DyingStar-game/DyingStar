using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Threading.Tasks;
using Godot;

/// <summary>
/// The rivers of a body for the game (RiverCore holds the rules): the ground's carve, asked by the terrain sampler of the
/// server and of every player (TileFrameNative.Sample, PlanetData.sample_height_for_direction); where the banks are, for the
/// quadtree and the plants; the water's meshes and the maps its simulation starts from. Load on the main thread, then
/// read-only from any thread.
/// </summary>
public partial class RiverNetNative : RefCounted, ICalmWater
{
    private RiverCore _core;
    private readonly ConcurrentDictionary<int, RiverCore.Reach> _known = new();
    private FileAccess _file;
    private readonly object _reading = new();

    /// <summary>Opens a rivers file. False when it is not one.</summary>
    public bool Load(string path)
    {
        _core = null;
        _file = FileAccess.Open(path, FileAccess.ModeFlags.Read);
        if (_file == null) return false;
        try { _core = new RiverCore(Read); }
        catch (Exception e) { GD.PushWarning($"[rivers] {path}: {e.Message}"); }
        return _core != null;
    }

    private byte[] Read(int at, int size)
    {
        lock (_reading)
        {
            _file.Seek((ulong)at);
            return _file.GetBuffer(size);
        }
    }

    public string Signature() => _core == null ? "" : $"{RiverCore.Version}_{_core.Signature}{MarshSignature}";
    public int BlockCount() => _core?.BlockCount ?? 0;
    internal RiverCore Core => _core;

    // ------------------------------------------------------------------ the ground

    /// <summary>The ground (m) at unit [param dir] where the relief without rivers is [param h] (RiverCore.Ground).</summary>
    public double Ground(Vector3 dir, double h, double spacing) => GroundD(dir.X, dir.Y, dir.Z, h, spacing);

    internal double GroundD(double x, double y, double z, double h, double spacing)
    {
        h = _core.Ground(x, y, z, h, spacing);
        return _marshes == null ? h : _marshes.Ground(x, y, z, h, spacing);
    }

    /// <summary>How much of the biome's small relief stands on the ground here, 0..1 (MarshCore.Relief).</summary>
    public double Relief(Vector3 dir) => _marshes == null ? 1.0 : _marshes.Relief(dir.X, dir.Y, dir.Z);

    /// <summary>Metres to the nearest water's edge, negative in the water; 1e6 far from any river.</summary>
    public double Edge(Vector3 dir)
    {
        var s = SpotAt(dir.X, dir.Y, dir.Z);
        return s.Found && s.Presence > 0.1 ? s.Edge : 1.0e6;
    }

    /// <summary>Is there water within [param metres] of [param dir]?</summary>
    public bool Wet(Vector3 dir, double metres)
    {
        var s = SpotAt(dir.X, dir.Y, dir.Z);
        return s.Found && s.Presence > 0.1 && s.Edge < metres + 5.0 && (s.Edge < metres - 5.0 || ShoreAt(dir.X, dir.Y, dir.Z, s) < metres);
    }

    /// <summary>Does a river's own water, or the bank over it, stand at [param dir]? Not where it fades into the sea.</summary>
    public bool Covers(Vector3 dir)
    {
        var s = SpotAt(dir.X, dir.Y, dir.Z);
        return s.Found && s.Presence > 0.999 && s.Edge < 0.0;
    }

    /// <summary>(metres from the water's edge, negative in the river; how coarse its bank is, 0 silt .. 1 cobbles), (1e6, 0) far from any.</summary>
    public Vector2 Bank(Vector3 dir)
    {
        var s = SpotAt(dir.X, dir.Y, dir.Z);
        return s.Found && s.Presence > 0.5 ? new Vector2(ShoreAt(dir.X, dir.Y, dir.Z, s), Coarse(s)) : new Vector2(1.0e6, 0.0);
    }

    /// <summary>What a river's bed and banks are made of: 0 the silt of a great slow one, 1 the cobbles of a torrent.</summary>
    private static double Coarse(in RiverCore.Spot s) => s.Slope <= LakeSlope ? LakeBank : s.Slope < 0.0 ? MarshBank : Math.Clamp(0.30 + 55.0 * s.Slope + 0.45 * (1.0 - s.HalfWidth / 60.0), 0.0, 1.0);

    /// <summary>RiverCore.Calm, for the C# of the relief and its GDScript twin: 0 by the water .. 1 away from any river.</summary>
    public double Calm(Vector3 dir, double nearM, double farM) => _core.Calm(dir.X, dir.Y, dir.Z, nearM, farM, out _);

    /// <summary>The same for the reliefs that give way to the rivers (DmPlain).</summary>
    double ICalmWater.CalmD(double x, double y, double z, double nearM, double farM) => _core.Calm(x, y, z, nearM, farM, out _);

    /// <summary>How far each vertex of a chunk ([param grid], from [param centre]) stands from the water's edge, for the grass: half
    /// metres from 16 m inside the water (0) to 15.5 m away and more (63). Empty when no water comes near the chunk. Any thread may
    /// ask.</summary>
    public byte[] BankSteps(Vector3[] grid, Vector3 centre)
    {
        if (grid.Length == 0) return Array.Empty<byte>();
        Vector3 mid = (centre + grid[grid.Length / 2]).Normalized();
        if (!Wet(mid, 1.5 * (grid[grid.Length - 1] - grid[0]).Length() + 20.0)) return Array.Empty<byte>();
        var o = new byte[grid.Length];
        for (int i = 0; i < grid.Length; i++)
        {
            Vector3 d = (centre + grid[i]).Normalized();
            var s = SpotAt(d.X, d.Y, d.Z);
            double m = s.Found && s.Presence > 0.1 ? ShoreAt(d.X, d.Y, d.Z, s) : 1.0e6;
            o[i] = (byte)Math.Clamp(Math.Round(2.0 * (m + 16.0)), 0.0, 63.0);
        }
        return o;
    }

    /// <summary>[edge m, half width m, water level m, depth m, slope, presence, current x, y, z (m/s, the planet's frame)], empty far
    /// from any river.</summary>
    public double[] At(Vector3 dir)
    {
        var s = SpotAt(dir.X, dir.Y, dir.Z);
        if (!s.Found) return Array.Empty<double>();
        double v = Speed(s);
        return new[] { s.Edge, s.HalfWidth, s.Level, s.Depth, s.Slope, s.Presence, s.Fx * v, s.Fy * v, s.Fz * v };
    }

    /// <summary>Does a bank cross the ball of [param radiusM] metres round [param dir]?</summary>
    public bool Banks(Vector3 dir, double radiusM) => _core.Banks(dir.X, dir.Y, dir.Z, radiusM) || Shores(dir, radiusM);

    // ------------------------------------------------------------------ the water's meshes

    /// <summary>The stretches of river within [param metres] of [param dir] at least [param minHalfWidth] wide each side:
    /// [ids], [distance m, half width m, middle x, y, z] each.</summary>
    public Godot.Collections.Array Near(Vector3 dir, double metres, double minHalfWidth)
    {
        var ids = new List<int>(); var v = new List<double>();
        double px = dir.X * _core.Radius, py = dir.Y * _core.Radius, pz = dir.Z * _core.Radius;
        foreach (var r in _core.Within(dir.X, dir.Y, dir.Z, metres, minHalfWidth))
        {
            _known[r.Id] = r;
            ids.Add(r.Id);
            double d = Math.Sqrt((r.Cx - px) * (r.Cx - px) + (r.Cy - py) * (r.Cy - py) + (r.Cz - pz) * (r.Cz - pz)) - r.Cr - r.HwMax;
            v.Add(Math.Max(d, 0.0)); v.Add(r.HwMax); v.Add(r.Cx); v.Add(r.Cy); v.Add(r.Cz);
        }
        NearMarshes(px, py, pz, metres, minHalfWidth, ids, v);
        return new Godot.Collections.Array { ids.ToArray(), v.ToArray() };
    }

    /// <summary>The [param most] mouths that show most from [param dir], within [param metres]: [x, y, z (the planet's frame), the way out to sea x, y, z, half
    /// width] each. Where a river comes to the sea, or where it goes on past an arm of it.</summary>
    public double[] Mouths(Vector3 dir, double metres, int most)
    {
        double px = dir.X * _core.Radius, py = dir.Y * _core.Radius, pz = dir.Z * _core.Radius;
        var all = new List<(double Far, double[] At)>();
        foreach (var r in _core.Within(dir.X, dir.Y, dir.Z, metres))
        {
            bool goes = RiverCore.ToSea(r, false), comes = RiverCore.ToSea(r, true);
            if (!goes && !comes) continue;
            int k = goes ? 0 : r.N; double w = goes ? 1.0 : -1.0;
            RiverCore.Tangent(r, k, out double tx, out double ty, out double tz);
            double d = Math.Sqrt((r.X[k] - px) * (r.X[k] - px) + (r.Y[k] - py) * (r.Y[k] - py) + (r.Z[k] - pz) * (r.Z[k] - pz));
            all.Add((Math.Max(d - 40.0 * r.Hw[k], 0.0) / r.Hw[k], new[] { r.X[k], r.Y[k], r.Z[k], tx * w, ty * w, tz * w, r.Hw[k] }));
        }
        all.Sort((a, b) => a.Far.CompareTo(b.Far));
        var o = new List<double>();
        for (int i = 0; i < Math.Min(most, all.Count); i++) o.AddRange(all[i].At);
        return o.ToArray();
    }

    /// <summary>Forgets the stretches no longer drawn.</summary>
    public void Drop(int[] ids)
    {
        foreach (int id in ids)
            if (_known.TryRemove(id, out var r) && r.FallAt != null)
                for (int f = 0; f < r.FallAt.Length; f++) _cliffs.TryRemove((id, f), out _);
    }

    /// <summary>How far the water's sheet goes under the bank, in half widths: the ground cuts it at the true edge.</summary>
    private const double Under = 1.22;

    /// <summary>
    /// The water of stretch [param id] as mesh arrays (Mesh.ArrayType order), its vertices relative to [param centre] (planet frame, m).
    /// [param cell] the size of its quads (m), 0: the river's own steps, [param every] of them at a time.
    /// Per vertex: NORMAL the radial; UV (side -Under..Under, metres along the stretch); UV2 (depth m of the bed there, half width m);
    /// CUSTOM0 the current (m/s, planet frame) and the water's share there (0..1: a mouth, a confluence); CUSTOM1 (slope,
    /// speed on the axis, how much it boils under a fall or, under 0, -1 less the kilometres from the shore of a mouth, -).
    /// </summary>
    public Godot.Collections.Array Water(int id, Vector3 centre, double cell, int every)
    {
        if (id >= MarshIds) return MarshWater(_marshes.Of(id - MarshIds), centre, cell > 0.0 ? 1.5 : every <= 1 ? 4.0 : 8.0);
        var a = new Godot.Collections.Array();
        if (!_known.TryGetValue(id, out var r)) return a;
        if (r.FallAt != null && every <= 1) return Stepped(r, centre, cell);
        double len = r.Along[r.N];
        int rows, cols;
        if (cell > 0.0)
        {
            rows = Math.Clamp((int)Math.Ceiling(len / cell), r.N, 700);
            cols = Math.Clamp((int)Math.Ceiling(2.0 * Under * r.HwMax / cell), 8, 160);
        }
        else
        {
            rows = Math.Max(2, r.N / Math.Max(every, 1));
            cols = every <= 1 ? 8 : (every <= 3 ? 4 : 2);
        }
        bool goes = RiverCore.ToSea(r, false), comes = !goes && RiverCore.ToSea(r, true);
        if (goes || comes) rows = Math.Max(rows, 24);                 // the hand-over to the sea, from afar too
        int nv = (rows + 1) * (cols + 1);
        var pos = new Vector3[nv]; var nor = new Vector3[nv]; var uv = new Vector2[nv]; var uv2 = new Vector2[nv];
        var c0 = new float[4 * nv]; var c1 = new float[4 * nv]; var idx = new int[rows * cols * 6];
        bool other = false;
        for (int e = 0; e <= 4 && !other; e++)
        {
            int k = r.N * e / 4; double il = 1.0 / _core.Radius;
            other = _core.InsideWider(r.X[k] * il, r.Y[k] * il, r.Z[k] * il, r.Seed, r.HwMax) > -4.0 * r.HwMax - 0.3 * len;
        }
        // A river that has come into a wider one on its way out to sea does not come out of it again.
        bool toSea = other && r.Pres[0] > 0.9 && r.Pres[r.N] < 0.1;
        double taken = 0.0;
        for (int j = 0; j <= rows; j++)
        {
            double f = (double)j / rows * r.N; int k = Math.Min((int)f, r.N - 1); double t = f - k;
            double M(double[] v) => v[k] + (v[k + 1] - v[k]) * t;
            double x = M(r.X), y = M(r.Y), z = M(r.Z), hw = M(r.Hw), level = M(r.Level), dep = M(r.Depth), pres = M(r.Pres);
            // The direction, smooth over the steps: between the middles of the steps before and after.
            RiverCore.Tangent(r, f, out double tx, out double ty, out double tz);
            double l = Math.Sqrt(x * x + y * y + z * z), ux = x / l, uy = y / l, uz = z / l;
            double sx = uy * tz - uz * ty, sy = uz * tx - ux * tz, sz = ux * ty - uy * tx;     // left of the current
            double slope = r.FallAt == null ? M(r.Slope) : (r.LevelMax - r.LevelMin) / len, v = RiverCore.Speed(hw, dep, slope);
            if (toSea) taken = Math.Max(taken, MountainNoiseCore.Smoothstep(0.0, Math.Max(0.5 * hw, 6.0), _core.InsideWider(ux, uy, uz, r.Seed, r.HwMax)));
            double shore = 0.0;                                       // metres out from the shore, at a mouth
            if (goes || comes)
            {
                double al = r.Along[k] + (r.Along[k + 1] - r.Along[k]) * t;
                shore = goes ? al : len - al;
                // It comes down to the sea's level there, whose surface takes over farther out (river_plume.gdshaderinc: river_stands).
                double over = 48.0 + hw;
                level *= 1.0 - MountainNoiseCore.Smoothstep(0.0, over, shore);
                pres = 1.0 - MountainNoiseCore.Smoothstep(over, over + 40.0 + 1.5 * hw, shore);
            }
            for (int i = 0; i <= cols; i++)
            {
                double s = -Under + 2.0 * Under * i / cols, off = s * hw;
                double qx = ux * _core.Radius + sx * off, qy = uy * _core.Radius + sy * off, qz = uz * _core.Radius + sz * off;
                double ql = Math.Sqrt(qx * qx + qy * qy + qz * qz), nx = qx / ql, ny = qy / ql, nz = qz / ql, h = _core.Radius + level;
                int o = j * (cols + 1) + i;
                pos[o] = new Vector3(nx * h - centre.X, ny * h - centre.Y, nz * h - centre.Z);
                nor[o] = new Vector3(nx, ny, nz);
                double q = Math.Min(Math.Abs(s), 1.0), q2 = q * q, prof = 1.0 - q2 * q2 * 0.6 - q2 * 0.4;
                double share = pres * (1.0 - taken);
                if (other)
                {
                    double inside = _core.InsideWider(nx, ny, nz, r.Seed, r.HwMax);
                    if (inside > 0.0) share *= 1.0 - MountainNoiseCore.Smoothstep(0.0, Math.Max(0.5 * hw, 6.0), inside);
                }
                double here = v * (0.12 + 0.88 * (1.0 - q2 * q));
                uv[o] = new Vector2(s, r.Along[k] + (r.Along[k + 1] - r.Along[k]) * t);
                uv2[o] = new Vector2(dep * prof, hw);
                c0[4 * o] = (float)(tx * here); c0[4 * o + 1] = (float)(ty * here); c0[4 * o + 2] = (float)(tz * here); c0[4 * o + 3] = (float)share;
                c1[4 * o] = (float)slope; c1[4 * o + 1] = (float)v; c1[4 * o + 2] = goes || comes ? (float)(-1.0 - 0.001 * shore) : 0f;
            }
        }
        int w = 0;
        for (int j = 0; j < rows; j++)
            for (int i = 0; i < cols; i++)
            {
                int p = j * (cols + 1) + i, q = p + cols + 1;
                idx[w++] = p; idx[w++] = p + 1; idx[w++] = q; idx[w++] = p + 1; idx[w++] = q + 1; idx[w++] = q;
            }
        a.Resize((int)Mesh.ArrayType.Max);
        a[(int)Mesh.ArrayType.Vertex] = pos; a[(int)Mesh.ArrayType.Normal] = nor; a[(int)Mesh.ArrayType.TexUV] = uv; a[(int)Mesh.ArrayType.TexUV2] = uv2;
        a[(int)Mesh.ArrayType.Custom0] = c0; a[(int)Mesh.ArrayType.Custom1] = c1; a[(int)Mesh.ArrayType.Index] = idx;
        return a;
    }

    // ------------------------------------------------------------------ the falls

    /// <summary>The water of a stretch that falls: a sheet for each run between two falls, from the foot of one to the lip of the next, which
    /// its rows follow. As Water; CUSTOM1.z how much the pool boils there (0..1).</summary>
    private Godot.Collections.Array Stepped(RiverCore.Reach r, Vector3 centre, double cell)
    {
        int m = r.FallAt.Length, cols = cell > 0.0 ? Math.Clamp((int)Math.Ceiling(2.0 * Under * r.HwMax / cell), 8, 120) : 8;
        double step = cell > 0.0 ? cell : 0.9 * r.HwMax;
        var from = new double[cols + 1]; var to = new double[cols + 1];
        var pos = new List<Vector3>(); var nor = new List<Vector3>(); var uv = new List<Vector2>(); var uv2 = new List<Vector2>(); var c0 = new List<float>(); var c1 = new List<float>(); var idx = new List<int>();
        double level = r.Top;
        for (int j = 0; j <= m; j++)
        {
            for (int i = 0; i <= cols; i++)
            {
                double s = -Under + 2.0 * Under * i / cols;
                // It goes a little under the sheet that falls in it.
                from[i] = j == 0 ? 0.0 : _core.Edge(r, r.FallAt[j - 1] + 0.6 * RiverCore.Face(r.FallM[j - 1]), s);
                to[i] = j == m ? r.Along[r.N] : Math.Max(_core.Edge(r, r.FallAt[j], s), from[i] + 1.0);
            }
            if (j > 0) level -= r.FallM[j - 1];
            double high = j > 0 ? r.FallM[j - 1] : 0.0;
            int rows = Math.Clamp((int)Math.Ceiling((to[cols / 2] - from[cols / 2]) / step), 3, 400), first = pos.Count;
            for (int k = 0; k <= rows; k++)
                for (int i = 0; i <= cols; i++)
                {
                    double s = -Under + 2.0 * Under * i / cols, a = from[i] + (to[i] - from[i]) * k / rows;
                    var c = _core.Cross(r, a);
                    _core.Place(c, s, out double x, out double y, out double z);
                    double il = 1.0 / _core.Radius, nx = x * il, ny = y * il, nz = z * il, h = _core.Radius + level - r.Run * a;
                    pos.Add(new Vector3(nx * h - centre.X, ny * h - centre.Y, nz * h - centre.Z)); nor.Add(new Vector3(nx, ny, nz));
                    double q = Math.Min(Math.Abs(s), 1.0), q2 = q * q, v = RiverCore.Speed(c.Hw, c.Depth, r.Run), here = v * (0.12 + 0.88 * (1.0 - q2 * q));
                    // Faster and faster over the last metres before a lip.
                    if (j < m) here *= 1.0 + 0.8 * Math.Min(1.0, r.FallM[j] / 15.0) * (1.0 - MountainNoiseCore.Smoothstep(0.0, 0.8 * c.Hw, to[i] - a));
                    double boil = j == 0 ? 0.0 : Math.Min(1.0, 0.25 + high / 20.0) * Boil((a - from[i] - 0.4 * RiverCore.Face(high)) / (0.55 * c.Hw + 0.10 * high));
                    uv.Add(new Vector2(s, a)); uv2.Add(new Vector2(c.Depth * (1.0 - q2 * q2 * 0.6 - q2 * 0.4), c.Hw));
                    c0.Add((float)(c.Tx * here)); c0.Add((float)(c.Ty * here)); c0.Add((float)(c.Tz * here)); c0.Add((float)c.Pres);
                    c1.Add((float)r.Run); c1.Add((float)v); c1.Add((float)boil); c1.Add(0.0f);
                }
            Quads(idx, first, rows, cols);
        }
        return Arrays(pos, nor, uv, uv2, c0, c1, idx);
    }

    /// <summary>1 where the water falls in, 0 some three lengths farther.</summary>
    private static double Boil(double x) => x <= 0.0 ? 1.0 : 1.0 / (1.0 + x * x * (1.0 + 0.6 * x));

    private static void Quads(List<int> idx, int first, int rows, int cols)
    {
        for (int j = 0; j < rows; j++)
            for (int i = 0; i < cols; i++)
            {
                int p = first + j * (cols + 1) + i, q = p + cols + 1;
                idx.Add(p); idx.Add(p + 1); idx.Add(q); idx.Add(p + 1); idx.Add(q + 1); idx.Add(q);
            }
    }

    private static Godot.Collections.Array Arrays(List<Vector3> pos, List<Vector3> nor, List<Vector2> uv, List<Vector2> uv2, List<float> c0, List<float> c1, List<int> idx)
    {
        var a = new Godot.Collections.Array();
        if (idx.Count == 0) return a;
        a.Resize((int)Mesh.ArrayType.Max);
        a[(int)Mesh.ArrayType.Vertex] = pos.ToArray(); a[(int)Mesh.ArrayType.Normal] = nor.ToArray(); a[(int)Mesh.ArrayType.TexUV] = uv.ToArray(); a[(int)Mesh.ArrayType.TexUV2] = uv2.ToArray();
        a[(int)Mesh.ArrayType.Custom0] = c0.ToArray(); a[(int)Mesh.ArrayType.Custom1] = c1.ToArray(); a[(int)Mesh.ArrayType.Index] = idx.ToArray();
        return a;
    }

    /// <summary>A fall lower than this (m) is only a break in the river: no sheet, no mist.</summary>
    private const double SheetM = 2.0;
    private const double G = 9.81;

    /// <summary>
    /// The falls of stretch [param id], relative to [param centre]: [the sheets of water, the mist at their feet] as mesh arrays, empty
    /// without any. [param lod] 0 near .. 2 far.
    /// The sheets leave the lip at the river's speed and fall free: UV (metres across, seconds since the lip), UV2 (metres fallen, the
    /// fall's height), CUSTOM0 (how far from the middle 0..1, layer 0 the water 1 the spray before it, how thick the water is there 0..1, a
    /// number of its own). NORMAL faces out of the cliff.
    /// The mist: four corners a puff, all at the place it rises from: UV its corner (-1..1), UV2 (a number of its own, its size m), CUSTOM0
    /// (how high it rises m, how long it lasts s, the fall's height, how wide the river is), CUSTOM1 the way the river goes.
    /// </summary>
    public Godot.Collections.Array Falls(int id, Vector3 centre, int lod)
    {
        var none = new Godot.Collections.Array();
        if (!_known.TryGetValue(id, out var r) || r.FallAt == null) return new Godot.Collections.Array { none, none };
        var pos = new List<Vector3>(); var nor = new List<Vector3>(); var uv = new List<Vector2>(); var uv2 = new List<Vector2>(); var c0 = new List<float>(); var c1 = new List<float>(); var idx = new List<int>();
        var mp = new List<Vector3>(); var mn = new List<Vector3>(); var mu = new List<Vector2>(); var mv = new List<Vector2>(); var m0 = new List<float>(); var m1 = new List<float>(); var mi = new List<int>();
        double level = r.Top;
        for (int f = 0; f < r.FallAt.Length; f++)
        {
            double high = r.FallM[f], lipLevel = level - r.Run * r.FallAt[f]; level -= high;
            if (high < SheetM) continue;
            if (lod < 2 && _cliffs.TryGetValue((id, f), out var rock))
            {
                Broken(rock, r.Id * 7 + f, centre, lod, (pos, nor, uv, uv2, c0, c1, idx), (mp, mn, mu, mv, m0, m1, mi));
                continue;
            }
            var mid = _core.Cross(r, r.FallAt[f]);
            double hw = mid.Hw, last = Math.Sqrt(2.0 * high / G), face = RiverCore.Face(high);
            // Fast enough to clear the cliff.
            double speed = Math.Max(1.35 * face / last, 1.6);
            int cols = Math.Clamp((int)Math.Ceiling(2.0 * hw / (lod == 0 ? 0.8 : lod == 1 ? 2.5 : 10.0)), lod == 0 ? 8 : 4, lod == 0 ? 72 : 32), rows = Math.Clamp((int)Math.Ceiling(high / (lod == 0 ? 1.6 : lod == 1 ? 5.0 : 20.0)), 5, 40);
            int seed = r.Id * 7 + f; float own = (float)MountainNoiseCore.Cell(seed, 3, 0, 9131);
            for (int layer = 0; layer < (lod == 2 ? 1 : 2); layer++)
            {
                int first = pos.Count;
                var lip = new double[cols + 1]; var thick = new double[cols + 1]; var at = new RiverCore.Across[cols + 1];
                for (int i = 0; i <= cols; i++)
                {
                    double s = -1.0 + 2.0 * i / cols;
                    lip[i] = _core.Edge(r, r.FallAt[f], s); at[i] = _core.Cross(r, lip[i]);
                    _core.Place(at[i], s, out double x, out double y, out double z);
                    double n = 0.5 + 0.5 * MountainNoiseCore.Snoise(x / 9.0, y / 9.0, z / 9.0, 9132), q = Math.Abs(s);
                    thick[i] = Math.Clamp((0.35 + 0.85 * n) * (1.0 - q * q * q * q), 0.0, 1.0);
                }
                for (int j = -2; j <= rows; j++)
                    for (int i = 0; i <= cols; i++)
                    {
                        double s = -1.0 + 2.0 * i / cols, v0 = speed * (0.80 + 0.45 * thick[i]);
                        // Over the lip first (two rows), then freely down, to a little under the pool.
                        double t = j <= 0 ? j * 0.5 * Math.Min(2.5, 0.3 * hw) / v0 : last * 1.02 * CanyonMath.Pow((double)j / rows, 0.8);
                        double x = v0 * t, y = j <= 0 ? 0.0 : 0.5 * G * t * t, open = 1.0 + (j > 0 ? 0.03 * t : 0.0);
                        if (layer == 1 && j > 0) { x += 0.25 + 0.30 * Math.Sqrt(y); open += 0.03 * t; }
                        var c = at[i];
                        _core.Place(c, s * open, out double px, out double py, out double pz);
                        double il = 1.0 / _core.Radius, ux = px * il, uy = py * il, uz = pz * il, h = _core.Radius + lipLevel - y + (j <= 0 ? 0.04 : 0.02);
                        pos.Add(new Vector3(ux * h + c.Tx * x - centre.X, uy * h + c.Ty * x - centre.Y, uz * h + c.Tz * x - centre.Z));
                        double vy = j <= 0 ? 0.0 : G * t, l = Math.Sqrt(v0 * v0 + vy * vy);
                        nor.Add(new Vector3((ux * v0 + c.Tx * vy) / l, (uy * v0 + c.Ty * vy) / l, (uz * v0 + c.Tz * vy) / l));
                        uv.Add(new Vector2(s * hw, t)); uv2.Add(new Vector2(y, high));
                        c0.Add((float)Math.Abs(s)); c0.Add(layer); c0.Add((float)thick[i]); c0.Add(own); c1.Add((float)v0); c1.Add((float)hw); c1.Add(0.0f); c1.Add(0.0f);
                    }
                Quads(idx, first, rows + 2, cols);
            }
            if (high < 5.0) continue;
            int puffs = Math.Clamp((int)(0.7 * hw + 0.22 * high), 6, lod == 2 ? 8 : 44);
            for (int k = 0; k < puffs; k++)
            {
                double a = MountainNoiseCore.Cell(seed, 4, k, 9133), b = MountainNoiseCore.Cell(seed, 5, k, 9134), g = MountainNoiseCore.Cell(seed, 6, k, 9135);
                double s = -0.9 + 1.8 * (k + a) / puffs, along = Math.Min(_core.Edge(r, r.FallAt[f], s) + speed * last * (0.8 + 0.7 * b), r.Along[r.N]);
                var c = _core.Cross(r, along);
                _core.Place(c, s, out double px, out double py, out double pz);
                double il = 1.0 / _core.Radius, h = _core.Radius + lipLevel - high;
                var p = new Vector3(px * il * h - centre.X, py * il * h - centre.Y, pz * il * h - centre.Z); var up = new Vector3(px * il, py * il, pz * il);
                double size = (2.5 + 0.13 * high + 0.05 * hw) * (0.7 + 0.6 * g) * (lod == 2 ? 1.8 : 1.0), rise = (2.0 + 0.30 * high) * (0.5 + 0.8 * b), life = 3.5 + 0.05 * high + 3.0 * g;
                Puff((mp, mn, mu, mv, m0, m1, mi), p, up, new Vector3(c.Tx, c.Ty, c.Tz), a, g, size, rise, life, high, hw);
            }
        }
        return new Godot.Collections.Array { Arrays(pos, nor, uv, uv2, c0, c1, idx), Arrays(mp, mn, mu, mv, m0, m1, mi) };
    }

    private static void Puff((List<Vector3> Pos, List<Vector3> Nor, List<Vector2> Uv, List<Vector2> Uv2, List<float> C0, List<float> C1, List<int> Idx) m, Vector3 at, Vector3 up, Vector3 way,
        double own, double turn, double size, double rise, double life, double high, double hw)
    {
        int first = m.Pos.Count;
        for (int q = 0; q < 4; q++)
        {
            m.Pos.Add(at); m.Nor.Add(up); m.Uv.Add(new Vector2(q == 0 || q == 3 ? -1.0 : 1.0, q < 2 ? -1.0 : 1.0)); m.Uv2.Add(new Vector2(own * 0.999, size));
            m.C0.Add((float)rise); m.C0.Add((float)life); m.C0.Add((float)high); m.C0.Add((float)hw); m.C1.Add((float)way.X); m.C1.Add((float)way.Y); m.C1.Add((float)way.Z); m.C1.Add((float)turn);
        }
        m.Idx.Add(first); m.Idx.Add(first + 1); m.Idx.Add(first + 2); m.Idx.Add(first); m.Idx.Add(first + 2); m.Idx.Add(first + 3);
    }

    // ------------------------------------------------------------------ the rock they fall from

    private readonly ConcurrentDictionary<(int, int), RiverFallShape> _cliffs = new();

    /// <summary>The cliffs of stretch [param id] that are not known yet, six numbers each: its number in the stretch, its middle (unit direction),
    /// how far round it (m) the relief is asked for (Cliff), how high it is (m).</summary>
    public double[] CliffsToAsk(int id)
    {
        var o = new List<double>();
        if (_known.TryGetValue(id, out var r) && r.FallAt != null)
            for (int f = 0; f < r.FallAt.Length; f++)
            {
                if (r.FallM[f] < RiverFallShape.LeastM || _cliffs.ContainsKey((id, f))) continue;
                var c = _core.Cross(r, r.FallAt[f]);
                o.Add(f); o.Add(c.Ux); o.Add(c.Uy); o.Add(c.Uz); o.Add(c.Hw + Math.Min(14.0 + 0.9 * r.FallM[f], 66.0) + 25.0); o.Add(r.FallM[f]);
            }
        return o.ToArray();
    }

    /// <summary>Forgets every cliff: they are asked for again (CliffsToAsk).</summary>
    public void Uncut() => _cliffs.Clear();

    /// <summary>Makes cliff [param f] of stretch [param id] (RiverFallShape). [param bare] the relief without rivers (m), [param n] x [param n] points over
    /// a square of [param side] metres round [param dir] along [param e1] and [param e2]. [param way] the mouth of a cave behind the water or
    /// nothing: its threshold (unit direction), its half width and its height (m), its floor (m over the sphere).</summary>
    public void Cliff(int id, int f, Vector3 dir, Vector3 e1, Vector3 e2, double side, float[] bare, int n, double[] way)
    {
        if (!_known.TryGetValue(id, out var r) || r.FallAt == null) return;
        RiverFallShape.Mouth? mouth = way.Length < 6 ? null : new RiverFallShape.Mouth { X = way[0], Y = way[1], Z = way[2], Half = way[3], High = way[4], Floor = way[5] };
        _cliffs[(id, f)] = new RiverFallShape(_core, r, f, Bare(dir, e1, e2, side, bare, n), mouth);
    }

    private Func<double, double, double, double> Bare(Vector3 dir, Vector3 e1, Vector3 e2, double side, float[] bare, int n) => (x, y, z) =>
    {
        double a = ((x * e1.X + y * e1.Y + z * e1.Z) * _core.Radius / side + 0.5) * (n - 1), b = ((x * e2.X + y * e2.Y + z * e2.Z) * _core.Radius / side + 0.5) * (n - 1);
        a = Math.Clamp(a, 0.0, n - 1.001); b = Math.Clamp(b, 0.0, n - 1.001); int i = (int)a, j = (int)b, k = j * n + i; a -= i; b -= j;
        return (bare[k] * (1.0 - a) + bare[k + 1] * a) * (1.0 - b) + (bare[k + n] * (1.0 - a) + bare[k + n + 1] * a) * b;
    };

    /// <summary>The rock of the falls of stretch [param id] as mesh arrays, relative to [param centre], empty without any; [param pitch] metres between two points.
    /// UV (metres along the cliff's top, metres over the pool), CUSTOM0 (how wet, how hollow, the bed's or the block's own number, how level the rock round is).</summary>
    public Godot.Collections.Array Crags(int id, Vector3 centre, double pitch)
    {
        var pos = new List<Vector3>(); var nor = new List<Vector3>(); var uv = new List<Vector2>(); var c0 = new List<float>(); var idx = new List<int>();
        foreach (var ((of, f), s) in _cliffs)
        {
            if (of != id) continue;
            double p = Math.Max(pitch, Math.Sqrt(2.0 * s.Half * s.High / 45000.0) * pitch / 0.5);
            var m = s.Build(p, centre.X, centre.Y, centre.Z, true); int first = pos.Count, n = m.Of.Count / 4;
            for (int k = 0; k < n; k++)
            {
                pos.Add(new Vector3(m.Pos[3 * k], m.Pos[3 * k + 1], m.Pos[3 * k + 2])); nor.Add(new Vector3(m.Nor[3 * k], m.Nor[3 * k + 1], m.Nor[3 * k + 2]));
                uv.Add(new Vector2(m.Of[4 * k + 3], 0.0)); c0.Add(m.Of[4 * k]); c0.Add(m.Of[4 * k + 1]); c0.Add(m.Of[4 * k + 2]); c0.Add(0.0f);
            }
            foreach (int k in m.Idx) idx.Add(first + k);
        }
        var a = new Godot.Collections.Array(); if (idx.Count == 0) return a;
        a.Resize((int)Mesh.ArrayType.Max);
        a[(int)Mesh.ArrayType.Vertex] = pos.ToArray(); a[(int)Mesh.ArrayType.Normal] = nor.ToArray(); a[(int)Mesh.ArrayType.TexUV] = uv.ToArray(); a[(int)Mesh.ArrayType.Custom0] = c0.ToArray();
        a[(int)Mesh.ArrayType.Index] = idx.ToArray();
        return a;
    }

    /// <summary>The way along the first cliff of stretch [param id]: its beds lie along it.</summary>
    public Vector3 CragAlong(int id)
    {
        foreach (var ((of, _), s) in _cliffs) if (of == id) return new Vector3(s.Mid.Sx, s.Mid.Sy, s.Mid.Sz);
        return Vector3.Right;
    }

    /// <summary>What grows on the cliffs of stretch [param id] (RiverFallShape.Grow): the rows of a scatter block for each of [param kinds] kinds.</summary>
    public Godot.Collections.Array Ledges(int id, Vector3 centre, int kinds)
    {
        var rows = new List<float>[kinds]; for (int k = 0; k < kinds; k++) rows[k] = new List<float>();
        foreach (var ((of, _), s) in _cliffs) if (of == id) s.Grow(centre.X, centre.Y, centre.Z, rows);
        var o = new Godot.Collections.Array(); foreach (var r in rows) o.Add(r.ToArray());
        return o;
    }

    private static double At(double[] f, int nu, int nz, double u, double z)
    {
        u = Math.Clamp(u, 0.0, nu - 1.001); z = Math.Clamp(z, 0.0, nz - 1.001); int i = (int)u, j = (int)z, k = j * nu + i; u -= i; z -= j;
        return (f[k] * (1.0 - u) + f[k + 1] * u) * (1.0 - z) + (f[k + nu] * (1.0 - u) + f[k + nu + 1] * u) * z;
    }

    /// <summary>The water of a fall that has its rock (Falls gives the arrays): it goes over the lip between the boulders that stand there, slides on the
    /// bed that sticks out, leaves it, breaks on what it meets again. UV2 as Falls has it, CUSTOM1 (its speed out of the lip, the river's half width, how
    /// little water there is 0..1, how much it breaks on the rock there 0..1). Thin trickles beside it.</summary>
    private void Broken(RiverFallShape s, int seed, Vector3 centre, int lod, (List<Vector3> Pos, List<Vector3> Nor, List<Vector2> Uv, List<Vector2> Uv2, List<float> C0, List<float> C1, List<int> Idx) o,
        (List<Vector3> Pos, List<Vector3> Nor, List<Vector2> Uv, List<Vector2> Uv2, List<float> C0, List<float> C1, List<int> Idx) mist)
    {
        double hw = s.Hw, high = s.High, last = Math.Sqrt(2.0 * high / G), wide = hw * 1.7 + 4.0, du = Math.Max(0.5, wide / 80.0), dz = Math.Max(0.5, high / 160.0);
        int nu = 2 * (int)Math.Ceiling(wide / du) + 1, nz = (int)Math.Ceiling(high * 1.06 / dz) + 2; double u0 = -du * (nu / 2);
        var front = s.Front(u0, du, nu, dz, nz); var mid = s.Mid;
        // What it clears: the foot of the cliff, and who walks to the cave behind it.
        double speed = Math.Max((s.Run + (s.Way != null ? 7.0 : 2.5)) / last, 1.6); float own = (float)MountainNoiseCore.Cell(seed, 3, 0, 9131);
        double r = _core.Radius, mx = mid.Ux * r, my = mid.Uy * r, mz = mid.Uz * r;
        var land = new double[41];
        void Strand(double u, double v0, double open, int rows, double[] y, double[] w, double[] t, double[] hit)
        {
            // Where the lip lies there, then freely, against the rock when it is in the way.
            double x = Math.Min(At(front, nu, nz, (u - u0) / du, 0.0), 0.0) - 0.2, vx = v0, vy = 0.0, down = 0.0, time = 0.0, foam = 0.0; const double Dt = 0.02; int j = 0;
            for (int k = 0; k < 1200 && j <= rows; k++)
            {
                while (j <= rows && down >= y[j]) { w[j] = x; t[j] = time; hit[j] = foam; j++; }
                vy += G * Dt; down += vy * Dt; x += vx * Dt; time += Dt; foam = Math.Max(0.0, foam - 1.1 * Dt);
                double rock = At(front, nu, nz, (u - u0) / du, down / dz) + 0.10;
                if (x >= rock) continue;
                double push = Math.Min((rock - x) / Dt, 1.2 * vy); foam = Math.Min(1.0, foam + 0.10 + 0.05 * push * Math.Min(vy / 8.0, 1.0));
                x = rock; vx = Math.Max(0.55 * vx, Math.Min(0.5 * push, 3.5)); vy *= 1.0 - Math.Min(0.05 + 0.02 * push, 0.35);
            }
            for (; j <= rows; j++) { w[j] = x; t[j] = time; hit[j] = foam; }
            // Water turns, it does not break: no corner where it leaves the rock.
            for (int pass = 0; pass < 6; pass++)
            {
                double was = w[0];
                for (int k = 1; k < rows; k++)
                {
                    double here = w[k]; w[k] = Math.Max(0.25 * was + 0.5 * here + 0.25 * w[k + 1], At(front, nu, nz, (u - u0) / du, y[k] / dz) + 0.10); was = here;
                }
            }
        }
        void Sheet(double from, double to, int cols, int rows, int layer, Func<double, (double V, double Thick, double Few)> of, double depth)
        {
            int first = o.Pos.Count; var y = new double[rows + 1]; var w = new double[rows + 1]; var t = new double[rows + 1]; var hit = new double[rows + 1];
            for (int j = 0; j <= rows; j++) y[j] = 1.02 * depth * CanyonMath.Pow((double)j / rows, 1.15);
            var at = new Vector3[(cols + 1) * (rows + 3)]; int c = 0, line = rows + 3; var rest = new (double U, double V, double Few, double Thick)[cols + 1]; var ts = new double[at.Length]; var ds = new double[at.Length]; var hs = new double[at.Length];
            for (int i = 0; i <= cols; i++)
            {
                double u = from + (to - from) * i / cols; var (v0, thick, few) = of(u); rest[i] = (u, v0, few, thick);
                Strand(u, v0, 1.0 - few, rows, y, w, t, hit);
                if (cols >= 40 && layer == 0) { int q = (int)Math.Round((u / hw + 1.0) * 20.0); if (q >= 0 && q <= 40) land[q] = w[rows]; }
                for (int j = -2; j <= rows; j++, c++)
                {
                    double back = j < 0 ? -j * 0.6 * Math.Min(2.5, 0.3 * hw) : 0.0, x = (j < 0 ? w[0] : w[j]) - back, d = j < 0 ? 0.0 : y[j], time = j < 0 ? -back / v0 : t[j];
                    if (layer == 1 && j > 0) x += 0.25 + 0.28 * Math.Sqrt(d);
                    double uu = u * (1.0 + 0.012 * Math.Max(time, 0.0)), px = mx + mid.Sx * uu + mid.Tx * x, py = my + mid.Sy * uu + mid.Ty * x, pz = mz + mid.Sz * uu + mid.Tz * x;
                    double l = (r + s.Lip - d + (j <= 0 ? 0.04 : 0.02)) / Math.Sqrt(px * px + py * py + pz * pz);
                    at[c] = new Vector3(px * l - centre.X, py * l - centre.Y, pz * l - centre.Z); ts[c] = time; ds[c] = d; hs[c] = j < 0 ? 0.0 : hit[j];
                }
            }
            for (int j = 0; j < line; j++)
                for (int i = 0; i <= cols; i++)
                {
                    int k = i * line + j; Vector3 a = at[Math.Min(i + 1, cols) * line + j] - at[Math.Max(i - 1, 0) * line + j], b = at[i * line + Math.Min(j + 1, line - 1)] - at[i * line + Math.Max(j - 1, 0)], n = b.Cross(a).Normalized();
                    if (n.X * mid.Tx + n.Y * mid.Ty + n.Z * mid.Tz + 0.3 * (n.X * mid.Ux + n.Y * mid.Uy + n.Z * mid.Uz) < 0.0) n = -n;
                    double side = Math.Abs(2.0 * i / cols - 1.0);
                    o.Pos.Add(at[k]); o.Nor.Add(n); o.Uv.Add(new Vector2(rest[i].U, ts[k])); o.Uv2.Add(new Vector2(ds[k], depth));
                    o.C0.Add((float)side); o.C0.Add(layer); o.C0.Add((float)rest[i].Thick); o.C0.Add(own); o.C1.Add((float)rest[i].V); o.C1.Add((float)hw); o.C1.Add((float)rest[i].Few); o.C1.Add((float)hs[k]);
                }
            Quads(o.Idx, first, rows + 2, cols);
        }
        int cs = Math.Clamp((int)Math.Ceiling(2.0 * hw / (lod == 0 ? 0.5 : 2.0)), lod == 0 ? 40 : 12, lod == 0 ? 110 : 48), rs = Math.Clamp((int)Math.Ceiling(high / (lod == 0 ? 0.9 : 3.0)), 8, lod == 0 ? 80 : 30);
        for (int layer = 0; layer < 2; layer++)
            Sheet(-0.985 * hw, 0.985 * hw, cs, rs, layer, u =>
            {
                double e = Math.Abs(u) / hw, n = 0.5 + 0.5 * MountainNoiseCore.Snoise(u / 7.0, seed, 0.5, 9132), thick = Math.Clamp((0.30 + 0.95 * n) * (1.0 - e * e * e * e), 0.0, 1.0);
                return (speed * (0.72 + 0.5 * thick), thick, 1.0 - s.Open(u));
            }, high);
        // Beside it, what seeps through the shoulders and runs down the rock.
        for (int k = 0; k < (lod == 0 ? 8 : 0); k++)
        {
            double a = MountainNoiseCore.Cell(seed, 11, k, 9136), b = MountainNoiseCore.Cell(seed, 12, k, 9137), g = MountainNoiseCore.Cell(seed, 13, k, 9138), side = k % 2 == 0 ? -1.0 : 1.0;
            double u = side * hw * (1.02 + 0.10 * (k / 2) + 0.14 * a) + side * 0.5 * (k / 2), half = 0.18 + 0.5 * b * b;
            if (Math.Abs(u) + half > wide - 1.0) continue;
            Sheet(u - half, u + half, 3, rs, 2, _ => (0.35 + 0.5 * g, 0.55 + 0.4 * g, 0.0), high);
        }
        int puffs = Math.Clamp((int)(1.1 * hw + 0.35 * high), 8, 64);
        for (int k = 0; k < puffs; k++)
        {
            double a = MountainNoiseCore.Cell(seed, 4, k, 9133), b = MountainNoiseCore.Cell(seed, 5, k, 9134), g = MountainNoiseCore.Cell(seed, 6, k, 9135), e = -0.95 + 1.9 * (k + a) / puffs;
            double x = land[Math.Clamp((int)((e + 1.0) * 20.0), 0, 40)] + 2.5 * b * b * (1.0 + 0.04 * high), px = mx + mid.Sx * e * hw + mid.Tx * x, py = my + mid.Sy * e * hw + mid.Ty * x, pz = mz + mid.Sz * e * hw + mid.Tz * x, l = Math.Sqrt(px * px + py * py + pz * pz), h = (r + s.Pool) / l;
            double size = (2.2 + 0.11 * high + 0.05 * hw) * (0.6 + 0.7 * g), rise = (2.0 + 0.28 * high) * (0.4 + 0.9 * b), life = 3.5 + 0.05 * high + 3.0 * g;
            Puff(mist, new Vector3(px * h - centre.X, py * h - centre.Y, pz * h - centre.Z), new Vector3(px / l, py / l, pz / l), new Vector3(mid.Tx, mid.Ty, mid.Tz), a, g, size, rise, life, high, hw);
        }
    }

    // ------------------------------------------------------------------ the maps

    /// <summary>
    /// What the simulation of the water starts from, over a square of [param n] x [param n] cells of [param cell] metres on the plane touching
    /// the sphere at [param dir], its axes [param e1] and [param e2]: the cells from [param x0], [param y0] (in cells, from the centre), row
    /// by row, four floats each: the bed (m over [param ground0]), the water's own level (the same), its current along e1 and e2 (m/s).
    /// [param bare] the relief without rivers at the corners of a coarser grid ([param bareN] a side, over the same square, m). Stones:
    /// x, y (m on the plane), radius, top (m over the sphere) each. Runs on [param threads] threads.
    /// </summary>
    public byte[] Bed(Vector3 dir, Vector3 e1, Vector3 e2, double cell, int x0, int y0, int nx, int ny, double ground0, float[] bare, int bareN, double[] stones, int threads)
    {
        var o = new float[4 * nx * ny];
        double rr = _core.Radius;
        Parallel.For(0, ny, new ParallelOptions { MaxDegreeOfParallelism = Math.Clamp(threads, 1, 4) }, j =>
        {
            for (int i = 0; i < nx; i++)
            {
                double a = (x0 + i + 0.5) * cell, b = (y0 + j + 0.5) * cell;
                double x = dir.X + (e1.X * a + e2.X * b) / rr, y = dir.Y + (e1.Y * a + e2.Y * b) / rr, z = dir.Z + (e1.Z * a + e2.Z * b) / rr;
                double l = Math.Sqrt(x * x + y * y + z * z); x /= l; y /= l; z /= l;
                double fx = (i + 0.5) / nx * (bareN - 1), fy = (j + 0.5) / ny * (bareN - 1);
                int ix = Math.Min((int)fx, bareN - 2), iy = Math.Min((int)fy, bareN - 2); fx -= ix; fy -= iy;
                int c = iy * bareN + ix;
                double h = (bare[c] * (1 - fx) + bare[c + 1] * fx) * (1 - fy) + (bare[c + bareN] * (1 - fx) + bare[c + bareN + 1] * fx) * fy;
                double bed = GroundD(x, y, z, h, 0.0), land = bed;
                var s = SpotAt(x, y, z);
                int k = 4 * (j * nx + i);
                for (int q = 0; q + 3 < stones.Length; q += 4)
                {
                    double dx = a - stones[q], dy = b - stones[q + 1], rad = stones[q + 2]; if (dy >= rad || -dy >= rad) continue;
                    double d2 = (dx * dx + dy * dy) / (rad * rad);
                    if (d2 < 1.0) bed = Math.Max(bed, stones[q + 3] - (stones[q + 3] - land) * (1.0 - Math.Sqrt(1.0 - d2)));
                }
                o[k] = (float)(bed - ground0);
                if (!s.Found || s.Presence < 0.02) { o[k + 1] = -1.0e4f; continue; }
                o[k + 1] = (float)(s.Level - ground0);
                double v = Speed(s), e = Math.Clamp(1.0 + s.Edge / s.HalfWidth, 0.0, 1.0);
                v *= s.Edge > 0.0 ? 0.0 : 0.12 + 0.88 * (1.0 - e * e * e);
                o[k + 2] = (float)((s.Fx * e1.X + s.Fy * e1.Y + s.Fz * e1.Z) * v);
                o[k + 3] = (float)((s.Fx * e2.X + s.Fy * e2.Y + s.Fz * e2.Z) * v);
            }
        });
        var bytes = new byte[o.Length * 4];
        Buffer.BlockCopy(o, 0, bytes, 0, bytes.Length);
        return bytes;
    }

    /// <summary>Where the rivers are over the same kind of square, two floats a cell: metres to the water's edge (negative in the water, at
    /// most [param farM]), and the height of the water over [param ground0]. For the ground's banks and the grass.</summary>
    public byte[] BankMap(Vector3 dir, Vector3 e1, Vector3 e2, double cell, int n, double farM, double ground0, int threads)
    {
        var o = new float[4 * n * n];
        double rr = _core.Radius;
        Parallel.For(0, n, new ParallelOptions { MaxDegreeOfParallelism = Math.Clamp(threads, 1, 4) }, j =>
        {
            for (int i = 0; i < n; i++)
            {
                double a = (i + 0.5 - n / 2) * cell, b = (j + 0.5 - n / 2) * cell;
                double x = dir.X + (e1.X * a + e2.X * b) / rr, y = dir.Y + (e1.Y * a + e2.Y * b) / rr, z = dir.Z + (e1.Z * a + e2.Z * b) / rr;
                double l = Math.Sqrt(x * x + y * y + z * z);
                var s = SpotAt(x / l, y / l, z / l);
                int k = 4 * (j * n + i);
                bool on = s.Found && s.Presence > 0.05;
                o[k] = (float)(on ? Math.Min((cell < 10.0 ? ShoreAt(x / l, y / l, z / l, s) : s.Edge) + (1.0 - s.Presence) * farM, farM) : farM);
                o[k + 1] = (float)(on ? s.Level - ground0 : -1.0e4);
                // Cobbles where it falls or runs in a narrow bed, silt where it is wide and flat.
                o[k + 2] = (float)(on ? Coarse(s) : 0.0);
                o[k + 3] = (float)(on ? s.HalfWidth : 0.0);
            }
        });
        var bytes = new byte[o.Length * 4];
        Buffer.BlockCopy(o, 0, bytes, 0, bytes.Length);
        return bytes;
    }

    /// <summary>What the forest seen from afar opens over: one float a cell of the square of [param bank] (a BankMap), metres to the nearest
    /// water's edge, a river's or the sea's (negative in it). [param sea] a TileFrameNative that holds the heights there, null without a
    /// sea. Every eighth cell tells whether the shore is near: only there is each cell asked.</summary>
    public byte[] OpenMap(byte[] bank, GodotObject sea, Vector3 dir, Vector3 e1, Vector3 e2, double cell, int n, long nside)
    {
        const int Step = 8;
        const double NearM = 400.0;
        var o = new float[n * n];
        for (int i = 0; i < o.Length; i++) o[i] = BitConverter.ToSingle(bank, 16 * i);
        if (sea is TileFrameNative frame)
        {
            double Sea(double i, double j)
            {
                double a = (i + 0.5 - n / 2) * cell, b = (j + 0.5 - n / 2) * cell;
                double m = frame.ShoreDistance((dir + (e1 * a + e2 * b) / _core.Radius).Normalized(), nside);
                return double.IsNaN(m) ? double.PositiveInfinity : m;
            }
            int blocks = (n + Step - 1) / Step;
            var at = new double[(blocks + 1) * (blocks + 1)];
            for (int j = 0; j <= blocks; j++)
                for (int i = 0; i <= blocks; i++) at[j * (blocks + 1) + i] = Sea(i * Step, j * Step);
            for (int j = 0; j < n; j++)
                for (int i = 0; i < n; i++)
                {
                    int q = j / Step * (blocks + 1) + i / Step;
                    double a = at[q], b = at[q + 1], c = at[q + blocks + 1], d = at[q + blocks + 2];
                    double low = Math.Min(Math.Min(a, b), Math.Min(c, d)), high = Math.Max(Math.Max(a, b), Math.Max(c, d));
                    if (low > NearM) continue;
                    int k = j * n + i;
                    o[k] = (float)Math.Min(o[k], high < -NearM ? high : Math.Clamp(Sea(i, j), -NearM, NearM));
                }
        }
        var bytes = new byte[o.Length * 4];
        Buffer.BlockCopy(o, 0, bytes, 0, bytes.Length);
        return bytes;
    }
}
