using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// What fell from the walls of a corundum plateau's canals: a heap of broken rock all along their foot, wider and higher in some
/// places than in others, steep against the wall and gentle at its toe. It lies on the terrain's own floor, which stays where it
/// was; the middle of the canal stays free.
///
/// One height (Shape) for all: the client draws it (CanalWalls), the chunk's collision has it (PlanetChunk), the scattered stones
/// lie on it (CrackSite). corundum_rock.gdshaderinc knows its reach by the same noises (cor_reach), and paints it where it is not
/// drawn.
/// </summary>
public partial class CanalTalusNative : RefCounted
{
    /// <summary>The least and the most it reaches from the wall (m), and its height over the wall's line for a metre of reach.</summary>
    private const float LeastM = 13.0f, MoreM = 35.0f, Rise = 0.52f;
    /// <summary>How far its toe wanders (m).</summary>
    private const float WanderM = 5.0f;
    /// <summary>No heap past this (m) from a wall.</summary>
    internal const double ReachM = LeastM + MoreM + 0.5 * WanderM;
    /// <summary>Its surface goes on this deep (m) under the floor, for a clean line where the two meet.</summary>
    private const float UnderM = 0.4f;

    private CrackVoronoiNative _net;
    private double _radius = 1.0, _spacing = 1.0, _half, _vtx;
    private Vector3 _centre, _wrapped;

    /// <summary>The network, and the point everything given and returned is counted from.</summary>
    public void Configure(GodotObject network, double radius, double spacing, double width, double vtxSpacing, Vector3 centre)
    {
        _net = network as CrackVoronoiNative;
        _radius = radius;
        _spacing = spacing;
        _half = 0.5 * width;
        _vtx = vtxSpacing;
        _centre = centre;
        const double w = CanalWallNative.Wrap;
        _wrapped = new Vector3(centre.X - w * Math.Floor(centre.X / w), centre.Y - w * Math.Floor(centre.Y / w),
            centre.Z - w * Math.Floor(centre.Z / w));
    }

    /// <summary>How far (m) the heap reaches from the wall at the horizontal place (hx, hy), and how far its toe wanders there: cor_reach
    /// of corundum_rock.gdshaderinc.</summary>
    private static float Reach(float hx, float hy, out float wander)
    {
        wander = WanderM * (CanalWallNative.Noise(hx + 53.0f, hy + 53.0f, 9.0f) - 0.5f);
        float s = 0.75f * CanalWallNative.Noise(hx + 137.0f, hy + 137.0f, 90.0f) + 0.25f * CanalWallNative.Noise(hx + 311.0f, hy + 311.0f, 45.0f);
        return LeastM + MoreM * CanalWallNative.Smooth(0.10f, 0.90f, s);
    }

    /// <summary>The height (m) over the floor at the horizontal place (hx, hy), into metres from the wall; under 0 past the toe.
    /// fine: with its lesser lumps.</summary>
    private static float Shape(float hx, float hy, float into, bool fine)
    {
        float reach = Reach(hx, hy, out float wander);
        float t = 1.0f - (into + wander) / reach;
        float h = Rise * reach * t * (0.45f + 0.55f * MathF.Max(t, 0.0f));
        if (fine && h > 0.0f)
            h += (CanalWallNative.Noise(hx + 89.0f, hy + 89.0f, 3.7f) - 0.5f) * 0.7f * MathF.Min(h * 0.4f, 1.0f);
        return MathF.Max(h, -2.0f);
    }

    private double Into(Vector3 up) => _half - _net.EdgeDistanceD(up.X, up.Y, up.Z, _radius, _spacing, _vtx);

    /// <summary>The height (m) at p, a point from the centre, on a floor whose place on the plane of up is told by (ta, tb).</summary>
    private float At(Vector3 p, Vector3 ta, Vector3 tb, bool fine, out float into)
    {
        Vector3 at = _centre + p;
        double far = at.Length();
        Vector3 up = at / far;
        into = (float)Into(up);
        Vector3 pc = _wrapped + p - up * (far - _radius);
        return Shape((float)pc.Dot(ta), (float)pc.Dot(tb), into, fine);
    }

    /// <summary>Is unit up in a canal, on the heap or no farther than past (m) from its toe?</summary>
    public bool Holds(Vector3 up, double past) => Beyond(up) <= past;

    /// <summary>How far (m) past the heap's toe unit up is, under 0 on the heap, and very far out of the canals.</summary>
    public double Beyond(Vector3 up)
    {
        double into = _net == null ? 1e9 : Into(up);
        if (into <= 0.0)
            return 1e9;
        if (into > ReachM)
            return into - LeastM;
        CanalWallNative.SlabPlane(up, out Vector3 ta, out Vector3 tb);
        Vector3 pc = _wrapped + up * _radius - _centre;
        return into - Reach((float)pc.Dot(ta), (float)pc.Dot(tb), out float wander) + wander;
    }

    /// <summary>The heap at unit up: its height over the floor (m) and its normal; zero where there is none.</summary>
    public Vector4 Surface(Vector3 up)
    {
        if (_net == null || Into(up) > ReachM)
            return Vector4.Zero;
        CanalWallNative.SlabPlane(up, out Vector3 ta, out Vector3 tb);
        Vector3 p = up * _radius - _centre;
        float h = At(p, ta, tb, true, out _);
        if (h <= 0.0f)
            return Vector4.Zero;
        Vector3 n = Normal(p, up, ta, tb, h, 0.6f, true);
        return new Vector4(h, n.X, n.Y, n.Z);
    }

    private Vector3 Normal(Vector3 p, Vector3 up, Vector3 ta, Vector3 tb, float h, float e, bool fine)
    {
        Vector3 t1 = up.Cross(Math.Abs(up.Y) < 0.99 ? Vector3.Up : Vector3.Right).Normalized(), t2 = up.Cross(t1);
        float d1 = (At(p + t1 * e, ta, tb, fine, out _) - h) / e, d2 = (At(p + t2 * e, ta, tb, fine, out _) - h) / e;
        return (up - t1 * d1 - t2 * d2).Normalized();
    }

    /// <summary>Of the floor's triangles (three corners each, numbers of points), those a heap can lie on.</summary>
    public int[] Near(int[] tris, Vector3[] points)
    {
        var o = new List<int>();
        if (_net == null)
            return o.ToArray();
        var into = new Dictionary<int, double>();
        double Of(int v)
        {
            if (!into.TryGetValue(v, out double d))
                into[v] = d = Into((_centre + points[v]).Normalized());
            return d;
        }
        for (int i = 0; i + 2 < tris.Length; i += 3)
        {
            // Between two corners the wall can come nearer than at either: by a few metres, where a canal turns.
            if (Math.Min(Of(tris[i]), Math.Min(Of(tris[i + 1]), Of(tris[i + 2]))) > ReachM + 12.0)
                continue;
            o.Add(tris[i]); o.Add(tris[i + 1]); o.Add(tris[i + 2]);
        }
        return o.ToArray();
    }

    /// <summary>The pitch of the mesh a Build takes the place of (0: the bare floor, under 0: none), as CanalWallNative.From.</summary>
    public double From { get; set; } = -1.0;

    private readonly List<Vector3> _verts = new(), _norms = new();
    private readonly List<float> _custom = new();
    private readonly List<byte> _steps = new();
    private readonly List<int> _idx = new();
    private readonly List<Color> _cols = new();

    /// <summary>A point of the lattice: where it is on the floor, the heap's height there (under 0 past its toe), how much of the
    /// heap there is, the metres to the wall, the ground's colour, and its vertex (-1: no face has asked for it).</summary>
    private struct Place
    {
        public Vector3 At;
        public float High, Share, Into;
        public Color Tint;
        public int Vertex;
    }

    private readonly List<Place> _places = new();

    /// <summary>
    /// The heap on some triangles of the floor. tris: their corners' numbers in the chunk's grid of res cells a side; points,
    /// shares, tints: at each of those corners, in the same order, its place, how much of the heap there is (0 to 1) and the
    /// ground's colour; pitch: the mesh's (m); join: CanalWallNative.Build's answer and its colours, which this is put after (empty:
    /// none). Returns vertices, normals, indices, CUSTOM0 (0, 0, 0, -1000 - metres to the wall), CUSTOM2, colours; the
    /// vertices and the indices alone when drawn is false (a collision), wound as the triangles were.
    /// </summary>
    public Godot.Collections.Array Build(int[] tris, Vector3[] points, float[] shares, Color[] tints, long res, double pitch, bool drawn,
        Godot.Collections.Array join)
    {
        _verts.Clear(); _norms.Clear(); _custom.Clear(); _steps.Clear(); _idx.Clear(); _cols.Clear(); _places.Clear();
        if (join.Count > 0)
        {
            _verts.AddRange(join[0].AsVector3Array());
            _norms.AddRange(join[1].AsVector3Array());
            _idx.AddRange(join[2].AsInt32Array());
            _custom.AddRange(join[3].AsFloat32Array());
            _steps.AddRange(join[5].AsByteArray());
            _cols.AddRange(join[6].AsColorArray());
        }
        // The same number of steps along every side, so that two triangles share the points of theirs.
        int n = Math.Max((int)Math.Round(_vtx / pitch), 1), row = (int)res + 1;
        long wide = res * n + 1;
        var known = new Dictionary<long, int>();
        bool fine = pitch < 4.0, fineFrom = From > 0.0 && From < 4.0;
        var sides = new Dictionary<long, int>();
        for (int i = 0; _net != null && i + 2 < tris.Length; i += 3)
        {
            Vector3 a = points[i], b = points[i + 1], c = points[i + 2];
            Vector3 up = (_centre + a).Normalized();
            CanalWallNative.SlabPlane(up, out Vector3 ta, out Vector3 tb);
            bool turn = drawn && (b - a).Cross(c - a).Dot(up) > 0.0;
            long ax = tris[i] % row, ay = tris[i] / row, bx = tris[i + 1] % row - ax, by = tris[i + 1] / row - ay,
                cx = tris[i + 2] % row - ax, cy = tris[i + 2] / row - ay;
            int Point(int u, int v)
            {
                long key = (ay * n + by * u + cy * v) * wide + ax * n + bx * u + cx * v;
                if (known.TryGetValue(key, out int at))
                    return at;
                double fu = (double)u / n, fv = (double)v / n;
                Vector3 p = a + (b - a) * fu + (c - a) * fv;
                float share = (float)(shares[i] + (shares[i + 1] - shares[i]) * fu + (shares[i + 2] - shares[i]) * fv);
                float h = At(p, ta, tb, fine, out float into);
                known[key] = at = _places.Count;
                _places.Add(new Place { At = p, High = h, Share = share, Into = into, Vertex = -1,
                    Tint = drawn ? tints[i].Lerp(tints[i + 1], (float)fu) + (tints[i + 2] - tints[i]) * (float)fv : default });
                return at;
            }
            int Vertex(int place)
            {
                Place o = _places[place];
                if (o.Vertex >= 0)
                    return o.Vertex;
                o.Vertex = _verts.Count;
                _places[place] = o;
                float up0 = o.High > 0.0f ? o.High * o.Share : o.High;
                _verts.Add(o.At + up * up0);
                if (!drawn)
                    return o.Vertex;
                Vector3 norm = Normal(o.At, up, ta, tb, o.High, (float)Math.Max(0.4 * pitch, 0.35), fine);
                _norms.Add(o.Share < 0.999f ? up.Lerp(norm, o.Share).Normalized() : norm);
                _custom.Add(0.0f); _custom.Add(0.0f); _custom.Add(0.0f);
                _custom.Add(-1000.0f - MathF.Max(o.Into, 0.0f));
                _cols.Add(new Color(o.Tint.R, o.Tint.G, o.Tint.B));
                // Never quite on the floor: the two would flicker.
                float was = From > 0.0 ? At(o.At, ta, tb, fineFrom, out _) * (o.High > 0.0f ? o.Share : 1.0f) : Math.Min(up0, 0.1f);
                Vector3 step = up * (was - up0);
                Span<byte> half = stackalloc byte[8];
                BitConverter.TryWriteBytes(half, (Half)step.X);
                BitConverter.TryWriteBytes(half[2..], (Half)step.Y);
                BitConverter.TryWriteBytes(half[4..], (Half)step.Z);
                BitConverter.TryWriteBytes(half[6..], (Half)0.0f);
                foreach (byte q in half)
                    _steps.Add(q);
                return o.Vertex;
            }
            void Face(int p, int q, int r)
            {
                if (MathF.Max(Height(p), MathF.Max(Height(q), Height(r))) < -UnderM)
                    return;
                _idx.Add(Vertex(p)); _idx.Add(Vertex(turn ? r : q)); _idx.Add(Vertex(turn ? q : r));
            }
            for (int v = 0; v < n; v++)
            {
                for (int u = 0; u + v < n; u++)
                {
                    Face(Point(u, v), Point(u + 1, v), Point(u, v + 1));
                    if (u + v + 1 < n)
                        Face(Point(u + 1, v), Point(u + 1, v + 1), Point(u, v + 1));
                }
            }
            if (!drawn)
                continue;
            for (int k = 0; k < 3; k++)
            {
                long p = tris[i + k], q = tris[i + (k + 1) % 3], key = Math.Min(p, q) * 1000003L + Math.Max(p, q);
                sides[key] = sides.TryGetValue(key, out int seen) ? -1 : 3 * i + k;
            }
        }
        // Along the sides no other triangle of these shares, down to the floor: the mesh next to this one may have another pitch.
        foreach (int side in sides.Values)
        {
            if (side < 0)
                continue;
            int i = side / 3, k = side % 3;
            Skirt(tris[i + k], tris[i + (k + 1) % 3], tris[i + (k + 2) % 3], points[i + k], points[i + (k + 1) % 3], points[i + (k + 2) % 3],
                n, row, wide, known);
        }
        if (!drawn)
            return new Godot.Collections.Array { _verts.ToArray(), _idx.ToArray() };
        return new Godot.Collections.Array { _verts.ToArray(), _norms.ToArray(), _idx.ToArray(), _custom.ToArray(), _steps.ToArray(),
            _cols.ToArray() };
    }

    /// <summary>The heap's height at a place, as deep under the floor as it goes where there is no share of it.</summary>
    private float Height(int place) => _places[place].Share > 0.02f ? _places[place].High : -2.0f;

    private void Skirt(int a, int b, int c, Vector3 pa, Vector3 pb, Vector3 pc, int n, int row, long wide, Dictionary<long, int> known)
    {
        long ax = a % row, ay = a / row, bx = b % row - ax, by = b / row - ay;
        Vector3 up = (_centre + pa).Normalized();
        // Seen from outside the triangle.
        bool turn = (pb - pa).Cross(up).Dot(pc - pa) < 0.0;
        int before = -1, low = -1;
        for (int u = 0; u <= n; u++)
        {
            int place = known[(ay * n + by * u) * wide + ax * n + bx * u];
            float h = Height(place);
            int at = _places[place].Vertex;
            int under = -1;
            if (h > 0.05f)
            {
                under = _verts.Count;
                _verts.Add(pa + (pb - pa) * ((double)u / n) - up * 0.3);
                _norms.Add(_norms[at]);
                for (int k = 0; k < 4; k++)
                    _custom.Add(_custom[4 * at + k]);
                for (int k = 0; k < 8; k++)
                    _steps.Add(0);
                _cols.Add(_cols[at]);
            }
            if (before >= 0 && (under >= 0 || low >= 0))
            {
                int p = low >= 0 ? low : before, q = under >= 0 ? under : at;
                if (low >= 0) { _idx.Add(before); _idx.Add(turn ? q : p); _idx.Add(turn ? p : q); }
                if (under >= 0) { _idx.Add(before); _idx.Add(turn ? at : q); _idx.Add(turn ? q : at); }
            }
            before = at;
            low = under;
        }
    }

    /// <summary>The faces of Build, three corners each, for the collision.</summary>
    public Vector3[] Faces(int[] tris, Vector3[] points, float[] shares, long res, double pitch)
    {
        Godot.Collections.Array a = Build(tris, points, shares, Array.Empty<Color>(), res, pitch, false, new Godot.Collections.Array());
        Vector3[] v = a[0].AsVector3Array();
        int[] idx = a[1].AsInt32Array();
        var o = new Vector3[idx.Length];
        for (int k = 0; k < idx.Length; k++)
            o[k] = v[idx[k]];
        return o;
    }
}
