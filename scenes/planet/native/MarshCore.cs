using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text.Json;
using System.Threading;

/// <summary>The massif a marsh lies on (DmMassifShape): what is left of its rock there.</summary>
internal interface IMarshFloor
{
    /// <summary>The rock's height (m over the plain) at a point of the planet's frame (m) where it would be [param h] without the marsh.</summary>
    double Rock(double px, double py, double pz, double h, double spacing);
}

/// <summary>
/// The marshes of a body: clear shallow water that winds between low islands, on the flat floor of a valley. The rivers ask them
/// (RiverCore.At, Ground, Banks), so whatever knows a river knows a marsh: the ground of the server and of every player, the plants, the
/// grass, the drawn water and its simulation.
///
/// A marsh is worked out in the plane that touches the sphere at its middle, (u, v) metres east and north. Everything comes from one
/// number, the way to the water's edge (Edge): under 0 in the water, metres on both sides. The stream the record draws, the channels a noise
/// winds between the islands, and the outline all of them end in. The ground is a profile of that distance (Bank), the same along every shore:
/// what grows at the water's edge is modelled on it.
///
/// A lake is a marsh with a depth ("lake"): no channel and no island, only the wide capsules of its stream; its bed goes down to that depth,
/// and round it the land goes straight back to its own relief. The body's small lakes, thousands of them, come from a file of their own (LakeFile).
///
/// Every sample of the ground asks which marsh is near: they are told by the cube of CellM metres one stands in.
///
/// No Math.Sin, Pow or Exp: + - * / and Math.Sqrt give the same bits on the server and on every player's machine.
/// </summary>
internal sealed class MarshCore : IMarshFloor
{
    /// <summary>Bump when what Ground or Rock answers changes: it enters the terrain cache key.</summary>
    public const int Version = 7;
    /// <summary>Past the outline of the water (m): the marsh's own ground goes on that far, then the valley takes over.</summary>
    private const double LandM = 26.0, HandM = 60.0;
    /// <summary>A massif's mesh reads the ground every 64 m: it lies level that far past the hand-over, then goes back to the land over BackM.</summary>
    private const double LevelM = 100.0, BackM = 220.0;
    /// <summary>The land goes back to its own relief so far from a lake's edge (m), from there on.</summary>
    private const double LakeFromM = 5.0, LakeLandM = 70.0;
    /// <summary>A grid coarser than this (m) shows no marsh, whose valley floor lies whole over it.</summary>
    private const double CoarseM = 50.0, RockCoarseM = 10.0;
    /// <summary>How high its islands stand over the water, on average (m).</summary>
    public const double LandHighM = 0.45;
    /// <summary>How deep the massif's rock lies under the marsh's own ground (m).</summary>
    private const double UnderM = 30.0;
    /// <summary>From so far the marsh answers for its edge (m).</summary>
    private const double AskM = 3000.0;
    /// <summary>Farther than this from the shores (m), a rough distance to them is enough.</summary>
    private const double FarM = 12.0;
    /// <summary>The water hardly moves (m/s).</summary>
    public const double FlowMps = 0.09, LakeFlowMps = 0.015;

    internal sealed class Marsh
    {
        public double Cx, Cy, Cz, Ex, Ey, Ez, Nx, Ny, Nz;
        /// <summary>How far its water goes from the middle, how high it stands, the massif's rock over the plain there (0: none) (m).</summary>
        public double Water, Level, Rock;
        /// <summary>How deep a lake is away from its shores (m); 0: a marsh.</summary>
        public double Lake;
        public double Flow => Lake > 0.0 ? LakeFlowMps : FlowMps;
        public long Seed;
        /// <summary>The stream: u, v, half width (m), one point after the other.</summary>
        public double[] Stream;
        public double Reach => Water + LandM + HandM + LevelM + BackM;

        /// <summary>Its middle made a unit vector, and its east and north; never at a pole, where there is no jungle.</summary>
        public Marsh Turn()
        {
            double l = Math.Sqrt(Cx * Cx + Cy * Cy + Cz * Cz);
            Cx /= l; Cy /= l; Cz /= l;
            double e = Math.Sqrt(Cx * Cx + Cz * Cz);
            Ex = Cz / e; Ey = 0.0; Ez = -Cx / e;
            Nx = Cy * Ez - Cz * Ey; Ny = Cz * Ex - Cx * Ez; Nz = Cx * Ey - Cy * Ex;
            return this;
        }
        /// <summary>The height (m) of the plain under it, level: the massif's rock over it comes to the islands' height.</summary>
        public double Plain => Level + LandHighM - Rock;
    }

    /// <summary>What a marsh says of a point.</summary>
    public struct Spot
    {
        public Marsh At;
        /// <summary>Metres to the water's edge (under 0 in it), how deep the bed lies there (m), the way the water goes (unit, planet frame).</summary>
        public double Edge, Depth, Fx, Fy, Fz;
        public double U, V;
    }

    /// <summary>Where a marsh lies (its middle, m) and how far its water goes: what is asked of all of them.</summary>
    private struct Disc { public double X, Y, Z, Water; public bool Lake; }

    /// <summary>The side of a cube the marshes are told by (m).</summary>
    private const double CellM = 16384.0;
    private readonly List<Disc> _discs = new();
    private readonly List<Marsh> _drawn = new();
    /// <summary>The marshes a cube's ground may ask for, up to AskM from their water: cube -> its first link; link -> marsh, next link (-1: none).</summary>
    private readonly Dictionary<long, int> _cells = new();
    private readonly List<(int Marsh, int Next)> _links = new();
    private LakeFile _lakes;
    /// <summary>The lakes of the file, each made when first asked for; any thread may, and makes the same.</summary>
    private Marsh[] _made = Array.Empty<Marsh>();
    private readonly double _radius;

    public int Count => _discs.Count;
    public string Signature { get; private set; }

    /// <summary>[param json]: [{"dir": [x, y, z] (unit), "water": m, "level": m, "rock": m, "seed": n, "stream": [[u, v, half width], ...], "lake": m deep (a lake)}, ...]</summary>
    public MarshCore(string json, double radius)
    {
        _radius = radius;
        using JsonDocument doc = JsonDocument.Parse(json);
        foreach (JsonElement q in doc.RootElement.EnumerateArray())
        {
            JsonElement d = q.GetProperty("dir"), s = q.GetProperty("stream");
            var m = new Marsh { Cx = d[0].GetDouble(), Cy = d[1].GetDouble(), Cz = d[2].GetDouble(), Water = q.GetProperty("water").GetDouble(), Level = q.GetProperty("level").GetDouble(),
                Rock = q.GetProperty("rock").GetDouble(), Seed = q.GetProperty("seed").GetInt64(), Stream = new double[3 * s.GetArrayLength()],
                Lake = q.TryGetProperty("lake", out JsonElement deep) ? deep.GetDouble() : 0.0 };
            int k = 0;
            foreach (JsonElement p in s.EnumerateArray()) for (int i = 0; i < 3; i++) m.Stream[k++] = p[i].GetDouble();
            _drawn.Add(m.Turn());
            Place(m);
        }
        long h = Version;
        foreach (char c in json) h = MountainNoiseCore.HashI(h, c, 7, 41);
        Signature = h.ToString("x", CultureInfo.InvariantCulture);
    }

    /// <summary>The lakes of a file join the marshes, once, before any question.</summary>
    public void Add(LakeFile lakes)
    {
        _lakes = lakes;
        _made = new Marsh[lakes.Count];
        for (int i = 0; i < lakes.Count; i++) Place(lakes.Read(i).Turn());
        Signature += "_l" + lakes.Print.ToString("x", CultureInfo.InvariantCulture);
    }

    public Marsh Of(int i)
    {
        if (i < _drawn.Count) return _drawn[i];
        int k = i - _drawn.Count;
        Marsh m = Volatile.Read(ref _made[k]);
        if (m == null) Volatile.Write(ref _made[k], m = _lakes.Read(k).Turn());
        return m;
    }

    // ------------------------------------------------------------------ the cubes

    private static long Cube(double m) => (long)Math.Floor(m / CellM) + (1 << 20);
    private static long Key(long i, long j, long k) => (i << 42) | (j << 21) | k;

    private void Place(Marsh m)
    {
        var d = new Disc { X = m.Cx * _radius, Y = m.Cy * _radius, Z = m.Cz * _radius, Water = m.Water, Lake = m.Lake > 0.0 };
        double far = m.Water + AskM;
        for (long i = Cube(d.X - far); i <= Cube(d.X + far); i++)
            for (long j = Cube(d.Y - far); j <= Cube(d.Y + far); j++)
                for (long k = Cube(d.Z - far); k <= Cube(d.Z + far); k++)
                {
                    long key = Key(i, j, k);
                    _links.Add((_discs.Count, _cells.TryGetValue(key, out int first) ? first : -1));
                    _cells[key] = _links.Count - 1;
                }
        _discs.Add(d);
    }

    /// <summary>The marshes whose water comes within [param metres] of a point (m, planet frame), each once.</summary>
    public IEnumerable<int> Within(double x, double y, double z, double metres)
    {
        var seen = new HashSet<int>();
        // A cube knows those up to AskM from its ground: the point itself, or the cubes up to that much nearer.
        double far = Math.Max(metres - AskM, 0.0);
        for (long i = Cube(x - far); i <= Cube(x + far); i++)
            for (long j = Cube(y - far); j <= Cube(y + far); j++)
                for (long k = Cube(z - far); k <= Cube(z + far); k++)
                    for (int l = _cells.TryGetValue(Key(i, j, k), out int first) ? first : -1; l >= 0; l = _links[l].Next)
                    {
                        Disc d = _discs[_links[l].Marsh];
                        double dx = x - d.X, dy = y - d.Y, dz = z - d.Z, most = metres + d.Water;
                        if (dx * dx + dy * dy + dz * dz <= most * most && seen.Add(_links[l].Marsh)) yield return _links[l].Marsh;
                    }
    }

    /// <summary>The nearest marsh whose reach [param within] (m past its water) holds a unit direction, and the point in its plane; null off all. [param lakes]: the lakes among them.</summary>
    private Marsh Find(double x, double y, double z, double within, out double u, out double v, out double r, bool lakes = true)
    {
        int found = -1; double best = double.PositiveInfinity, px = x * _radius, py = y * _radius, pz = z * _radius;
        u = v = r = 0.0;
        if (within > AskM)
            foreach (int i in Within(px, py, pz, within)) Nearer(i);
        else if (_cells.TryGetValue(Key(Cube(px), Cube(py), Cube(pz)), out int l))
            for (; l >= 0; l = _links[l].Next) Nearer(_links[l].Marsh);
        if (found < 0) return null;
        Marsh m = Of(found);
        double ax = (x - m.Cx) * _radius, ay = (y - m.Cy) * _radius, az = (z - m.Cz) * _radius;
        u = ax * m.Ex + ay * m.Ey + az * m.Ez; v = ax * m.Nx + ay * m.Ny + az * m.Nz; r = Math.Sqrt(u * u + v * v);
        return m;

        void Nearer(int i)
        {
            Disc d = _discs[i];
            if (d.Lake && !lakes) return;
            double dx = px - d.X, dy = py - d.Y, dz = pz - d.Z, d2 = dx * dx + dy * dy + dz * dz, far = d.Water + within;
            if (d2 > far * far) return;
            double past = Math.Sqrt(d2) - d.Water;
            if (past >= best) return;
            best = past; found = i;
        }
    }

    // ------------------------------------------------------------------ the water's edge

    private static double N(double u, double v, double size, long seed) => MountainNoiseCore.Snoise(u / size, v / size, 0.5, seed);

    /// <summary>The smaller of two, rounded where they meet over [param k].</summary>
    private static double Min(double a, double b, double k)
    {
        double h = Math.Max(k - Math.Abs(a - b), 0.0) / k;
        return Math.Min(a, b) - h * h * k * 0.25;
    }

    /// <summary>About how far (m) the water's edge is: right at the edge, bent away from it.</summary>
    private static double Field(Marsh m, double u, double v, double r)
    {
        // Nothing here is drawn with a ruler: the plane itself is bent, by great slow bends and by small ones.
        if (m.Lake > 0.0) return LakeField(m, u, v, r);
        double a = u + 8.0 * N(u, v, 37.0, m.Seed + 1) + 2.6 * N(u, v, 11.0, m.Seed + 2), b = v + 8.0 * N(u, v, 37.0, m.Seed + 3) + 2.6 * N(u, v, 11.0, m.Seed + 4);
        double e = Capsules(m, a, b);
        // The channels: where a noise changes sign, wider here, choked there.
        double wide = 3.3 + 2.6 * N(u, v, 29.0, m.Seed + 5), side = 24.0 * Math.Abs(N(a, b, 38.0, m.Seed + 6)) - wide;
        e = Min(e, side, 5.0);
        // All of it ends in the outline.
        double rim = r + 11.0 * N(u, v, 52.0, m.Seed + 7) - m.Water + 11.0;
        return -Min(-e, -rim, 6.0);
    }

    /// <summary>How far the stream the record draws is (m, under 0 in it).</summary>
    private static double Capsules(Marsh m, double a, double b)
    {
        double e = double.PositiveInfinity;
        double[] s = m.Stream;
        for (int k = 0; k + 5 < s.Length; k += 3)
        {
            double dx = s[k + 3] - s[k], dy = s[k + 4] - s[k + 1], t = Math.Clamp(((a - s[k]) * dx + (b - s[k + 1]) * dy) / (dx * dx + dy * dy), 0.0, 1.0);
            double x = a - s[k] - t * dx, y = b - s[k + 1] - t * dy;
            e = Math.Min(e, Math.Sqrt(x * x + y * y) - (s[k + 2] + (s[k + 5] - s[k + 2]) * t));
        }
        return e;
    }

    /// <summary>Field for a lake: bays and points, no channel.</summary>
    private static double LakeField(Marsh m, double u, double v, double r)
    {
        double a = u + 15.0 * N(u, v, 95.0, m.Seed + 1) + 5.0 * N(u, v, 33.0, m.Seed + 2) + 1.1 * N(u, v, 9.0, m.Seed + 8);
        double b = v + 15.0 * N(u, v, 95.0, m.Seed + 3) + 5.0 * N(u, v, 33.0, m.Seed + 4) + 1.1 * N(u, v, 9.0, m.Seed + 9);
        return Math.Max(Capsules(m, a, b), r - m.Water);
    }

    /// <summary>How far the water's edge is (m, under 0 in the water), walked down Field to where it is 0, and the way to the water there (unit). Field
    /// alone tells half of it on an island's back: the shores would not all have one slope, and what stands on them would not fit.</summary>
    private static double Edge(Marsh m, double u, double v, double r, out double wu, out double wv)
    {
        const double E = 0.4;
        double a = u, b = v, f = Field(m, u, v, r), left = 0.0, side = f < 0.0 ? -1.0 : 1.0, most = Math.Abs(f) / 0.15; wu = wv = 0.0;
        for (int i = 0; i < 6; i++)
        {
            double fu = Field(m, a + E, b, Math.Sqrt((a + E) * (a + E) + b * b)) - f, fv = Field(m, a, b + E, Math.Sqrt(a * a + (b + E) * (b + E))) - f, l = Math.Max(Math.Sqrt(fu * fu + fv * fv), 1e-9);
            wu = -fu / l; wv = -fv / l; left = f / Math.Max(l / E, 0.2);
            if (i == 0 && Math.Abs(left) > FarM) return left;
            if (i == 5 || Math.Abs(left) < 0.02) break;
            a += wu * left; b += wv * left; f = Field(m, a, b, Math.Sqrt(a * a + b * b));
        }
        return side * Math.Clamp(Math.Sqrt((a - u) * (a - u) + (b - v) * (b - v)) + side * left, 0.0, most);
    }

    private static double Edge(Marsh m, double u, double v, double r)
    {
        double f = Field(m, u, v, r);
        return f > 14.0 ? f : Edge(m, u, v, r, out _, out _);
    }

    // ------------------------------------------------------------------ the ground

    /// <summary>How deep the bed lies away from the shores (m): sand one wades over, deeper holes where the stream runs.</summary>
    private static double Bed(Marsh m, double u, double v)
    {
        if (m.Lake > 0.0) return m.Lake * (1.0 + 0.18 * N(u, v, 48.0, m.Seed + 11));
        double s = 0.5 + 0.5 * N(u, v, 31.0, m.Seed + 11);
        return 0.85 + 0.50 * s * s * (3.0 - 2.0 * s) + 0.10 * N(u, v, 6.0, m.Seed + 12);
    }

    /// <summary>The ground over the water's level (m), [param e] metres from its edge: the shore is steep, the same everywhere for its first metres
    /// (the root models stand on it), then the bed or the island has its own height.</summary>
    private static double Profile(Marsh m, double u, double v, double e)
    {
        if (e < 0.0)
        {
            double t = -e, q = Math.Min(t / 1.8, 1.0), far = MountainNoiseCore.Smoothstep(1.0, m.Lake > 0.0 ? 5.0 + 7.0 * m.Lake : 6.5, t);
            return -0.60 * q * (2.0 - q) - (Bed(m, u, v) - 0.60) * far - 0.035 * N(u, v, 1.7, m.Seed + 13) * far;
        }
        double inland = MountainNoiseCore.Smoothstep(1.0, 5.0, e);
        return Shore(e) + (LandHighM - 0.40 + 0.20 * N(u, v, 17.0, m.Seed + 14) + 0.07 * N(u, v, 3.7, m.Seed + 15)) * inland;
    }

    /// <summary>The first metres of the land over the water (m), the same everywhere.</summary>
    private static double Shore(double e)
    {
        double p = Math.Min(e / 1.8, 1.0);
        return 0.40 * p * (2.0 - p);
    }

    /// <summary>The ground (m) at a unit direction where the relief gives [param h], on a grid of [param spacing] metres.</summary>
    public double Ground(double x, double y, double z, double h, double spacing)
    {
        Marsh m = Find(x, y, z, LandM + HandM + LevelM + BackM, out double u, out double v, out double r);
        if (m == null) return h;
        if (m.Lake > 0.0)
        {
            if (spacing > CoarseM || r >= m.Water + LakeLandM) return h;
            double e = Edge(m, u, v, r);
            if (e >= LakeLandM) return h;
            double lies = m.Level + Profile(m, u, v, e);
            return lies + (h - lies) * MountainNoiseCore.Smoothstep(LakeFromM, LakeLandM, e);
        }
        double land = m.Water + LandM, back = land + HandM + LevelM;
        // Level under the massif's rock first, back to the land farther out.
        h = m.Plain + (h - m.Plain) * MountainNoiseCore.Smoothstep(back, back + BackM, r);
        if (r >= land + HandM || spacing > CoarseM) return h;
        double top = r < m.Water + 14.0 ? m.Level + Profile(m, u, v, Edge(m, u, v, r)) : m.Level + LandHighM;
        // Over the rock's rim, then down under it.
        return m.Rock > 0.0 ? top + (m.Plain - top) * MountainNoiseCore.Smoothstep(land, land + HandM, r) : top + (h - top) * MountainNoiseCore.Smoothstep(land - 12.0, land + HandM, r);
    }

    /// <summary>How much of the biome's own small relief (BiomeRelief) is left, 0..1: none in a marsh, whose ground is all its own.</summary>
    public double Relief(double x, double y, double z)
    {
        Marsh m = Find(x, y, z, LandM + HandM, out double u, out double v, out double r);
        if (m != null && m.Lake > 0.0) return MountainNoiseCore.Smoothstep(LakeFromM, LakeLandM, Field(m, u, v, r));
        return m == null ? 1.0 : MountainNoiseCore.Smoothstep(m.Water + LandM, m.Water + LandM + HandM, r);
    }

    /// <summary>The ground a massif's mesh stands on (m), where Ground gives [param h]: level all under the marsh.</summary>
    public double UnderRock(double x, double y, double z, double h)
    {
        Marsh m = Find(x, y, z, LandM + HandM + LevelM, out _, out _, out _);
        return m == null || m.Rock <= 0.0 ? h : m.Plain;
    }

    /// <summary>IMarshFloor: gone under the marsh, level with its land along its rim, then the valley's own floor.</summary>
    public double Rock(double px, double py, double pz, double h, double spacing)
    {
        if (spacing > RockCoarseM) return h;
        double il = 1.0 / Math.Sqrt(px * px + py * py + pz * pz);
        Marsh m = Find(px * il, py * il, pz * il, LandM + HandM + 60.0, out _, out _, out double r);
        if (m == null || m.Rock <= 0.0) return h;
        double land = m.Water + LandM;
        if (r < land - 8.0) return m.Rock - UnderM;
        double rim = m.Rock - 0.12 + (h - m.Rock + 0.12) * MountainNoiseCore.Smoothstep(land + 6.0, land + HandM + 60.0, r);
        return r < land ? m.Rock - UnderM + (rim - m.Rock + UnderM) * MountainNoiseCore.Smoothstep(land - 8.0, land, r) : rim;
    }

    // ------------------------------------------------------------------ questions

    /// <summary>What the marsh nearby says of a unit direction; its At is null far from any.</summary>
    public Spot Ask(double x, double y, double z)
    {
        var s = new Spot { At = Find(x, y, z, AskM, out double u, out double v, out double r), Edge = double.PositiveInfinity };
        if (s.At == null) return s;
        Marsh m = s.At;
        s.U = u; s.V = v;
        // Past its land the outline is enough.
        s.Edge = r > m.Water + LandM ? r - m.Water : Edge(m, u, v, r);
        s.Depth = s.Edge < 0.0 ? -Profile(m, u, v, s.Edge) : 0.0;
        double[] q = m.Stream; double best = double.PositiveInfinity, fu = 1.0, fv = 0.0;
        for (int k = 0; k + 5 < q.Length; k += 3)
        {
            double dx = q[k + 3] - q[k], dy = q[k + 4] - q[k + 1], l2 = dx * dx + dy * dy, t = Math.Clamp(((u - q[k]) * dx + (v - q[k + 1]) * dy) / l2, 0.0, 1.0);
            double a = u - q[k] - t * dx, b = v - q[k + 1] - t * dy, d = a * a + b * b, l = Math.Sqrt(l2);
            if (d < best) { best = d; fu = dx / l; fv = dy / l; }
        }
        s.Fx = m.Ex * fu + m.Nx * fv; s.Fy = m.Ey * fu + m.Ny * fv; s.Fz = m.Ez * fu + m.Nz * fv;
        return s;
    }

    /// <summary>The way down to the water at a unit direction (unit, planet frame), and how far its edge is (m).</summary>
    public bool Downhill(double x, double y, double z, out double wx, out double wy, out double wz, out double edge)
    {
        wx = wy = wz = 0.0; edge = double.PositiveInfinity;
        Marsh m = Find(x, y, z, LandM, out double u, out double v, out double r);
        if (m == null) return false;
        edge = Edge(m, u, v, r, out double fu, out double fv);
        wx = m.Ex * fu + m.Nx * fv; wy = m.Ey * fu + m.Ny * fv; wz = m.Ez * fu + m.Nz * fv;
        return true;
    }

    /// <summary>Takes a unit direction to the place [param inland] metres from the water's edge right before it, for what stands there turned to the
    /// water: the way to the water (unit, planet frame) and the shore's height there (m). False where no such place is near.</summary>
    public bool Stand(ref double x, ref double y, ref double z, double inland, out double wx, out double wy, out double wz, out double height)
    {
        if (inland <= 0.0)                                            // where it is
        {
            wx = wy = wz = height = 0.0;
            Marsh m = Find(x, y, z, LandM, out _, out _, out _);
            if (m == null) return false;
            height = inland < 0.0 ? m.Level : Ground(x, y, z, 0.0, 0.0);
            return true;
        }
        const double Off = 0.25;                                      // how far from there it may end (m): between two waters there is no such place
        height = 0.0;
        for (int i = 0; ; i++)
        {
            if (!Downhill(x, y, z, out wx, out wy, out wz, out double edge)) return false;
            double go = edge - inland;
            if (i == 3)
            {
                if (Math.Abs(go) > Off) return false;
                break;
            }
            go /= _radius; x += wx * go; y += wy * go; z += wz * go;
            double l = Math.Sqrt(x * x + y * y + z * z); x /= l; y /= l; z /= l;
        }
        height = Find(x, y, z, LandM, out _, out _, out _).Level + Shore(inland);
        return true;
    }

    /// <summary>Does the ball of [param radius] metres round a unit direction hold any of a marsh's shores?</summary>
    public bool Shores(double x, double y, double z, double radius)
    {
        Marsh m = Find(x, y, z, radius + 6.0, out double u, out double v, out double r);
        return m != null && (m.Lake <= 0.0 || Math.Abs(Field(m, u, v, r)) < 1.3 * radius + 6.0);
    }

    /// <summary>The same of the marshes alone: their channels are a stride wide, a lake's shore is as plain as a river's bank.</summary>
    public bool Channels(double x, double y, double z, double radius) => Find(x, y, z, radius + 6.0, out _, out _, out _, false) != null;
}
