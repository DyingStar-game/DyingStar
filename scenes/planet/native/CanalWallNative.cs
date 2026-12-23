using System;
using System.Runtime.Intrinsics;
using Godot;

/// <summary>
/// The walls of a corundum plateau's canals with a real relief: great pillars standing out and back, their worn edges,
/// the lesser pillars each storey breaks into, a rounded brow and a foot that spreads. Drawn a little in front of the
/// terrain's own flat wall, which stays where it was (the canal's line, its width and its depth are the terrain's).
///
/// The pillars are corundum_rock.gdshaderinc's: the same cells of the horizontal plane, worked out here in the same
/// single-precision steps, so the grooves the shader darkens are the grooves cut here. The client draws it (CanalWalls) and
/// the chunk's collision has it (PlanetChunk._canal_wall_faces).
/// </summary>
public partial class CanalWallNative : RefCounted
{
    internal const float Wrap = 8192.0f;

    internal static float Fract(float x) => x - MathF.Floor(x);
    private static float Mod(float x, float y) => x - y * MathF.Floor(x / y);

    /// <summary>The ground's colour at each point of a Build: tints, three a stretch (rim a, rim b, foot), read at its place.</summary>
    public Color[] Colours(Color[] tints, Vector2[] place)
    {
        var o = new Color[place.Length];
        for (int i = 0; i < o.Length; i++)
        {
            int at = (int)place[i].X * 3;
            Color c = new Color(0.5f, 0.5f, 0.5f);
            if (at + 2 < tints.Length)
                c = tints[at].Lerp(tints[at + 1], (float)(place[i].X - Math.Floor(place[i].X))).Lerp(tints[at + 2], (float)place[i].Y);
            o[i] = new Color(c.R, c.G, c.B);
        }
        return o;
    }

    /// <summary>CUSTOM3 of a mesh that wears one slot of its chunk's Nova palette: all the weight on it.</summary>
    public byte[] Weights(int vertices, int slot)
    {
        var w = new byte[4 * vertices];
        for (int i = slot; i < w.Length; i += 4)
            w[i] = 255;
        return w;
    }

    /// <summary>slab_hash of ground_slabs.gdshaderinc.</summary>
    internal static float Hash(float x, float y)
    {
        float a = Fract(x * 0.1031f), b = Fract(y * 0.1031f), c = a;
        float d = a * (b + 33.33f) + b * (c + 33.33f) + c * (a + 33.33f);
        a += d; b += d; c += d;
        return Fract((a + b) * c);
    }

    /// <summary>cor_n(...).x: the noise of the plane at about size metres, in [0, 1].</summary>
    internal static float Noise(float x, float y, float size)
    {
        float s = MathF.Max(MathF.Round(Wrap / size), 1.0f) / Wrap, period = Wrap * s;
        x *= s; y *= s;
        float ix = MathF.Floor(x), iy = MathF.Floor(y), fx = x - ix, fy = y - iy;
        float ux = fx * fx * fx * (fx * (fx * 6.0f - 15.0f) + 10.0f), uy = fy * fy * fy * (fy * (fy * 6.0f - 15.0f) + 10.0f);
        ref Corners k = ref (_corners ??= new Corners[Kept])[Slot(ix, iy, period)];
        if (k.X != ix || k.Y != iy || k.Period != period)
        {
            float x0 = Mod(ix, period), x1 = Mod(ix + 1.0f, period), y0 = Mod(iy, period), y1 = Mod(iy + 1.0f, period);
            k = new Corners { X = ix, Y = iy, Period = period, A = Hash(x0, y0), B = Hash(x1, y0), C = Hash(x0, y1), D = Hash(x1, y1) };
        }
        float a = k.A, b = k.B, c = k.C, d = k.D;
        return a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy;
    }

    // What the hashes gave for the cells read last, a thread: the points of a mesh follow one another in the same ones, and working
    // them out again at each was most of its time. The same numbers, whatever is kept.
    private const int Kept = 256;

    private struct Corners { public float X, Y, Period, A, B, C, D; }

    private sealed class Around
    {
        public float X, Y, N;
        // The points of the cells round it, from its corner: the 9 nearest first, then the 12 of the next ring, then none.
        public readonly float[] Px = new float[24], Py = new float[24], Number = new float[9];
    }

    [ThreadStatic] private static Corners[] _corners;
    [ThreadStatic] private static Around[] _around;

    private static int Slot(float x, float y, float n) => ((int)x * 31 + (int)y * 977 + (int)n * 131) & (Kept - 1);

    private static Around Near(float ix, float iy, float n)
    {
        Around[] all = _around ??= new Around[Kept];
        int slot = Slot(ix, iy, n);
        Around o = all[slot];
        if (o != null && o.X == ix && o.Y == iy && o.N == n)
            return o;
        o ??= all[slot] = new Around();
        o.X = ix; o.Y = iy; o.N = n;
        int inner = 0, outer = 9;
        for (int a = -2; a <= 2; a++)
        {
            for (int b = -2; b <= 2; b++)
            {
                if (Math.Abs(a) + Math.Abs(b) > 3)
                    continue;
                float mx = Mod(ix + a, n), my = Mod(iy + b, n);
                bool first = Math.Abs(a) < 2 && Math.Abs(b) < 2;
                int at = first ? inner++ : outer++;
                o.Px[at] = a + Hash(mx, my) * 0.85f + 0.075f;
                o.Py[at] = b + Hash(mx + 71.3f, my + 71.3f) * 0.85f + 0.075f;
                if (first)
                    o.Number[at] = Hash(mx + 5.1f, my + 5.1f);
            }
        }
        for (; outer < 24; outer++)
            o.Px[outer] = o.Py[outer] = 1000.0f;
        return o;
    }

    /// <summary>slab_cells: the distance (m) to the nearest joint and the cell's own number.</summary>
    internal static float Cells(float qx, float qy, float cell, out float number)
    {
        float n = MathF.Max(MathF.Round(Wrap / cell), 1.0f);
        cell = Wrap / n;
        float x = qx / cell, y = qy / cell, ix = MathF.Floor(x), iy = MathF.Floor(y), fx = x - ix, fy = y - iy;
        Around near = Near(ix, iy, n);
        float bx = 0, by = 0, best = 1e9f;
        int k = 0;
        for (int i = 0; i < 9; i++)
        {
            float rx = near.Px[i] - fx, ry = near.Py[i] - fy, d = rx * rx + ry * ry;
            if (d < best) { best = d; bx = rx; by = ry; k = i; }
        }
        Vector256<float> vx = Vector256.Create(fx), vy = Vector256.Create(fy), wx = Vector256.Create(bx), wy = Vector256.Create(by);
        Vector256<float> edges = Vector256.Create(1e9f), half = Vector256.Create(0.5f), least = Vector256.Create(1e-6f);
        for (int i = 0; i < 24; i += 8)
        {
            Vector256<float> rx = Vector256.Create(near.Px, i) - vx, ry = Vector256.Create(near.Py, i) - vy;
            Vector256<float> dx = rx - wx, dy = ry - wy, l2 = dx * dx + dy * dy;
            Vector256<float> e = half * ((wx + rx) * dx + (wy + ry) * dy) / Vector256.Sqrt(l2);
            edges = Vector256.ConditionalSelect(Vector256.GreaterThan(l2, least), Vector256.Min(edges, e), edges);
        }
        float edge = 1e9f;
        for (int i = 0; i < 8; i++)
            edge = MathF.Min(edge, edges[i]);
        number = near.Number[k];
        return edge * cell;
    }

    internal static float Smooth(float a, float b, float x)
    {
        float t = Math.Clamp((x - a) / (b - a), 0.0f, 1.0f);
        return t * t * (3.0f - 2.0f * t);
    }

    /// <summary>How far (m) the great buttresses of a canal's cliff stand out, over several pillars: what breaks its line from
    /// afar. They come and go with the height, too.</summary>
    internal static float Buttress(float hx, float hy, float alt)
    {
        float wide = Noise(hx + 0.35f * alt + 401.0f, hy + 0.22f * alt + 401.0f, 88.0f);
        float step = Noise(hx - 0.5f * alt + 211.0f, hy + 0.6f * alt + 211.0f, 47.0f);
        return 4.4f * Smooth(0.38f, 0.66f, 0.7f * wide + 0.3f * step);
    }

    /// <summary>How far (m) the rock stands out of the flat wall at the horizontal place (hx, hy), the altitude alt, down
    /// metres under the rim of a wall depth metres high; for a mesh of that pitch (lesser features left out).</summary>
    /// cliff: a canal's, with its buttresses.
    internal static float Relief(float hx, float hy, float alt, float down, float depth, float pitch, bool cliff = false)
    {
        float out0 = cliff ? Buttress(hx, hy, alt) + 2.4f * Smooth(0.15f, 1.0f, down / depth) : 0.0f;
        // As corundum_rock's wall: the same warp, the same cells, the same storeys.
        float wx = Noise(alt, hx * 0.2f, 41.0f), wy = Noise(alt + 91.0f, hy * 0.2f, 41.0f);
        hx += (wx - 0.5f) * 1.6f;
        hy += (wy - 0.5f) * 1.6f;
        // Every step from one block to the next goes through its joint, as deep on both sides: the relief is continuous, and
        // a joint is never narrower than the mesh can follow.
        float soft = MathF.Max(2.4f * pitch, 2.2f);
        float eb = Cells(hx, hy, 38.0f, out float big);
        float turn = Fract(big * 57.3f) - 0.5f;
        float inBig = Smooth(0.0f, MathF.Max(3.4f, 2.4f * pitch), eb);
        float d = 0.25f + (1.5f + 2.9f * Fract(big * 23.7f)) * inBig;
        float cutM = 38.0f + 46.0f * big;
        float cv = alt / cutM + 7.0f * big + (hx * 0.030f + hy * 0.022f) * turn + 0.12f * Noise(hx, hy, 9.0f);
        float piece = Hash(MathF.Floor(cv), MathF.Floor(big * 977.0f));
        float ec = MathF.Min(Fract(cv), 1.0f - Fract(cv)) * cutM;
        float inPiece = Smooth(0.0f, soft, ec) * inBig;
        d += ((piece - 0.35f) * 1.3f + 0.3f) * inPiece;
        d += (Noise(hx + 17.0f, hy + 17.0f, 13.0f) - 0.5f) * 1.6f * inBig;
        if (pitch < 5.0f)
        {
            float es = Cells(hx + 13.0f + 31.0f * piece + alt * turn * 0.24f,
                hy + 13.0f + 31.0f * piece + alt * (Fract(piece * 7.7f) - 0.5f) * 0.24f, 10.5f, out float small);
            d += (0.35f + 1.5f * (small - 0.4f)) * Smooth(0.0f, soft, es) * inPiece;
        }
        if (pitch < 1.6f)
            d += (Noise(hx + 0.30f * alt, hy + 0.22f * alt, 3.1f) - 0.5f) * 0.45f;
        d = MathF.Min(d + out0, 9.0f);
        // The foot spreads under what fell on it.
        d += 1.3f * Smooth(9.0f, 0.0f, depth - down);
        d = Math.Clamp(d, 0.18f, 9.0f);
        // The brow: back to the rim, sharply, for a great block's wall goes on above it (PlateauBlocksNative).
        float round = 0.8f, t = Math.Clamp(1.0f - down / round, 0.0f, 1.0f);
        return d * MathF.Sqrt(MathF.Max(1.0f - t * t, 0.0f));
    }

    /// <summary>The pitch of the mesh a Build takes the place of (0: the flat wall, under 0: none): its CUSTOM2 is the way
    /// from the new shape to that one, which it starts on (lod_morph).</summary>
    public double From { get; set; } = -1.0;

    /// <summary>
    /// The mesh of some stretches of wall. walls: rim a, rim b, a foot under them, three points a stretch, from the
    /// chunk's centre; pitch: the mesh's (m); network: the planet's CrackVoronoiNative, whose distance gives the way out
    /// of the rock, the same at a point two stretches share. Returns vertices, normals, indices, CUSTOM0 (the way back to
    /// the flat wall, then -2 - the share of the wall's height above the point: corundum_rock reads the rock there); the
    /// place of each point (its stretch + the share along it, the share of the height above); the
    /// normals, CUSTOM0 and places empty without normals (a collision: a third of the work).
    /// </summary>
    public Godot.Collections.Array Build(Vector3[] walls, Vector3 centre, double pitch, double radius, GodotObject network,
        double spacing, double vtxSpacing, bool normals)
    {
        var net = network as CrackVoronoiNative;
        int stretches = walls.Length / 3;
        var verts = new System.Collections.Generic.List<Vector3>();
        var norms = new System.Collections.Generic.List<Vector3>();
        var custom = new System.Collections.Generic.List<float>();
        var place = new System.Collections.Generic.List<Vector2>();
        var idx = new System.Collections.Generic.List<int>();
        var steps = new System.Collections.Generic.List<byte>();
        var half = new byte[8];
        double wx = centre.X - Wrap * Math.Floor(centre.X / Wrap), wy = centre.Y - Wrap * Math.Floor(centre.Y / Wrap),
            wz = centre.Z - Wrap * Math.Floor(centre.Z / Wrap);
        var wrapped = new Vector3(wx, wy, wz);
        for (int s = 0; s < stretches; s++)
        {
            Vector3 a = walls[3 * s], b = walls[3 * s + 1], f = walls[3 * s + 2];
            double length = (b - a).Length();
            double depth = Math.Min((centre + a).Length(), (centre + b).Length()) - (centre + f).Length();
            if (net == null || length < 0.05 || depth < 8.0)
                continue;
            Vector3 na = Outward(net, (centre + a).Normalized(), radius, spacing, vtxSpacing);
            Vector3 nb = Outward(net, (centre + b).Normalized(), radius, spacing, vtxSpacing);
            if (na == Vector3.Zero || nb == Vector3.Zero)
                continue;
            int cols = Math.Max((int)Math.Ceiling(length / pitch), 1);
            // Rows: close together over the brow, then at the pitch, down past the floor.
            var rows = new System.Collections.Generic.List<double> { 0.0 };
            for (double y = 0.3; y < 6.0; y += Math.Max(0.5 * pitch, 0.4 + 0.25 * y))
                rows.Add(y);
            // At the same heights in every stretch, so two of them share their edge's points.
            int rest = Math.Max((int)Math.Ceiling((depth + 1.0 - 6.0) / pitch), 1);
            for (int k = 0; k <= rest; k++)
                rows.Add(6.0 + pitch * k);
            int first = verts.Count;
            Vector3 along = (b - a) / length;
            for (int i = 0; i <= cols; i++)
            {
                double u = (double)i / cols;
                Vector3 rim = a + (b - a) * u;
                Vector3 up = (centre + rim).Normalized();
                Vector3 n = na + (nb - na) * u;
                n = (n - up * n.Dot(up)).Normalized();
                Vector3 side = up.Cross(n).Normalized();
                SlabPlane(up, out Vector3 ta, out Vector3 tb);
                double altRim = (centre + rim).Length() - radius;
                foreach (double y in rows)
                {
                    Vector3 p = rim - up * y;
                    double alt = altRim - y;
                    Vector3 pc = wrapped + p - up * alt;
                    float hx = (float)pc.Dot(ta), hy = (float)pc.Dot(tb);
                    float sx = (float)side.Dot(ta), sy = (float)side.Dot(tb);
                    float e = (float)Math.Max(0.3 * pitch, 0.25);
                    float P(float du, float dy) => Relief(hx + sx * du, hy + sy * du, (float)alt - dy, (float)y + dy, (float)depth,
                        (float)pitch, true);
                    float d = P(0, 0);
                    Vector3 off = n * d;
                    verts.Add(p + off);
                    if (!normals)
                        continue;
                    float slopeU = (P(e, 0) - P(-e, 0)) / (2.0f * e);
                    float up0 = y > e ? -e : 0.0f;
                    float slopeY = (P(0, e) - (y > e ? P(0, up0) : d)) / (e - up0);
                    // d grows along side and downwards: the normal leans against both slopes.
                    norms.Add((n - side * slopeU + up * slopeY).Normalized());
                    custom.Add((float)-off.X);
                    custom.Add((float)-off.Y);
                    custom.Add((float)-off.Z);
                    custom.Add(-2.0f - (float)Math.Clamp(y / depth, 0.0, 1.0));
                    place.Add(new Vector2(s + 0.999 * u, Math.Clamp(y / depth, 0.0, 1.0)));
                    if (From < 0.0)
                        continue;
                    // Never quite on the flat wall: the two would flicker.
                    float was = From > 0.0 ? Relief(hx, hy, (float)alt, (float)y, (float)depth, (float)From, true) : Math.Min(d, 0.15f);
                    Vector3 step = n * (was - d);
                    BitConverter.TryWriteBytes(half.AsSpan(0), (Half)step.X);
                    BitConverter.TryWriteBytes(half.AsSpan(2), (Half)step.Y);
                    BitConverter.TryWriteBytes(half.AsSpan(4), (Half)step.Z);
                    steps.AddRange(half);
                }
            }
            int r = rows.Count;
            bool turned = along.Cross((centre + a).Normalized()).Dot(na) > 0.0;
            for (int i = 0; i < cols; i++)
            {
                for (int k = 0; k + 1 < r; k++)
                {
                    int q = first + i * r + k;
                    if (turned) { idx.Add(q); idx.Add(q + r); idx.Add(q + 1); idx.Add(q + 1); idx.Add(q + r); idx.Add(q + r + 1); }
                    else { idx.Add(q); idx.Add(q + 1); idx.Add(q + r); idx.Add(q + 1); idx.Add(q + r + 1); idx.Add(q + r); }
                }
            }
        }
        return new Godot.Collections.Array { verts.ToArray(), norms.ToArray(), idx.ToArray(), custom.ToArray(), place.ToArray(),
            steps.ToArray() };
    }

    /// <summary>The faces of Build, three corners each, for the collision.</summary>
    public Vector3[] Faces(Vector3[] walls, Vector3 centre, double pitch, double radius, GodotObject network, double spacing,
        double vtxSpacing)
    {
        Godot.Collections.Array a = Build(walls, centre, pitch, radius, network, spacing, vtxSpacing, false);
        Vector3[] v = a[0].AsVector3Array();
        int[] idx = a[2].AsInt32Array();
        var o = new Vector3[idx.Length];
        for (int k = 0; k < idx.Length; k++)
            o[k] = v[idx[k]];
        return o;
    }

    /// <summary>Out of the rock at a rim point: where the distance to the canal's middle decreases (unit, level).</summary>
    private static Vector3 Outward(CrackVoronoiNative net, Vector3 dir, double radius, double spacing, double vtx)
    {
        Vector3 reference = Math.Abs(dir.Y) < 0.99 ? Vector3.Up : Vector3.Right;
        Vector3 t1 = dir.Cross(reference).Normalized(), t2 = dir.Cross(t1);
        double h = 1.5 / radius;
        double D(Vector3 t)
        {
            Vector3 q = (dir + t * h).Normalized();
            return net.EdgeDistanceD(q.X, q.Y, q.Z, radius, spacing, vtx);
        }
        Vector3 g = t1 * (D(t1) - D(-t1)) + t2 * (D(t2) - D(-t2));
        return g.LengthSquared() < 1e-6 ? Vector3.Zero : -g.Normalized();
    }

    /// <summary>slab_plane of ground_slabs.gdshaderinc.</summary>
    internal static void SlabPlane(Vector3 up, out Vector3 ta, out Vector3 tb)
    {
        double x = Math.Abs(up.X), y = Math.Abs(up.Y), z = Math.Abs(up.Z);
        if (x >= y && x >= z) { ta = new Vector3(0, 0, 1); tb = new Vector3(0, 1, 0); }
        else if (y >= z) { ta = new Vector3(1, 0, 0); tb = new Vector3(0, 0, 1); }
        else { ta = new Vector3(1, 0, 0); tb = new Vector3(0, 1, 0); }
        if (ta.Cross(tb).Dot(up) < 0.0)
            tb = -tb;
    }
}
