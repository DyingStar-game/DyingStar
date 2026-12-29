using Godot;
using System;
using System.Collections.Generic;
using GDict = Godot.Collections.Dictionary;

/// <summary>A piece of a mining rock, cut out of the whole rock's closed mesh by the planes of its cuts: what the
/// CSG subtraction boxes of RockMining._make_cut_box leave, without the CSG (45 ms a piece on the main thread).
///
/// Nothing here depends on the previous cut's result, only on the whole rock: its skin is every triangle clipped by
/// every plane, and the face of a cut is the rock's cross-section by that plane, clipped by the other planes. Pure
/// arithmetic on the arrays it is given, any thread.</summary>
public partial class RockCarver : RefCounted
{
    private readonly record struct Corner(Vector3 P, Vector3 N);

    private readonly record struct Plane(Vector3 N, double D)
    {
        /// <summary>How far [p] is inside the kept half.</summary>
        public double Inside(Vector3 p) => N.Dot(p) - D;
    }

    /// <summary>The indexed triangles of one surface. A corner met twice is one vertex.</summary>
    private sealed class Surface
    {
        public readonly List<Vector3> Vertices = new();
        public readonly List<Vector3> Normals = new();
        public readonly List<int> Indices = new();
        private readonly Dictionary<Corner, int> _known = new();

        private int Index(Corner corner)
        {
            if (_known.TryGetValue(corner, out int found)) return found;
            _known[corner] = Vertices.Count;
            Vertices.Add(corner.P);
            Normals.Add(corner.N);
            return Vertices.Count - 1;
        }

        public void AddFan(List<Corner> polygon)
        {
            for (int k = 1; k + 1 < polygon.Count; k++)
            {
                int a = Index(polygon[0]), b = Index(polygon[k]), c = Index(polygon[k + 1]);
                if (a == b || b == c || c == a) continue;
                Indices.Add(a);
                Indices.Add(b);
                Indices.Add(c);
            }
        }
    }

    /// <summary>The piece left of a closed mesh ([vertices], [normals], [indices], Godot's winding) by the cuts:
    /// cut i's plane has the normal Basis.from_euler([rotations][i], rad) * X and the offset [offsets][i] along it;
    /// [sides][i] 1 keeps what is past it along the normal, 2 the other half.
    ///
    /// Returns skin and cut (each vertices / normals / indices), points (its corners, each once: its hull's), box
    /// (AABB), centre (the middle of its surface, RockMining.surface_centre) and volume; or only "failed", why the caller must carve it with CSG: an open or
    /// tangled mesh, nothing left, or a cut whose subtraction box is too short to remove its whole half (the box is
    /// twice the rock's own, so a long thin rock can keep an end past it).</summary>
    public GDict Carve(Vector3[] vertices, Vector3[] normals, int[] indices, Vector3[] rotations, double[] offsets,
        int[] sides)
    {
        if (vertices.Length < 4 || indices.Length < 12 || normals.Length != vertices.Length) return Failed("empty");
        int cuts = offsets.Length;
        var planes = new Plane[cuts];
        for (int i = 0; i < cuts; i++)
        {
            var normal = Basis.FromEuler(rotations[i]).X;
            planes[i] = sides[i] == 1 ? new Plane(normal, offsets[i]) : new Plane(-normal, -offsets[i]);
        }
        if (LeavesAnEnd(vertices, planes, rotations, offsets, sides)) return Failed("box");

        // Vertices split for their normals are one point of the closed surface.
        var points = new Dictionary<Vector3, int>();
        var weld = new int[vertices.Length];
        for (int i = 0; i < vertices.Length; i++)
        {
            if (!points.TryGetValue(vertices[i], out weld[i])) points[vertices[i]] = weld[i] = points.Count;
        }

        var skin = new Surface();
        var polygon = new List<Corner>();
        var spare = new List<Corner>();
        for (int t = 0; t < indices.Length; t += 3)
        {
            polygon.Clear();
            for (int k = 0; k < 3; k++) polygon.Add(new Corner(vertices[indices[t + k]], normals[indices[t + k]]));
            for (int i = 0; i < cuts && polygon.Count > 0; i++) Clip(ref polygon, ref spare, planes[i]);
            skin.AddFan(polygon);
        }

        var cut = new Surface();
        for (int i = 0; i < cuts; i++)
        {
            var section = Section(vertices, weld, indices, planes[i]);
            if (section == null) return Failed("section");
            var outward = -planes[i].N;
            for (int t = 0; t < section.Count; t += 3)
            {
                polygon.Clear();
                for (int k = 0; k < 3; k++) polygon.Add(new Corner(section[t + k], outward));
                for (int j = 0; j < cuts && polygon.Count > 0; j++)
                {
                    if (j != i) Clip(ref polygon, ref spare, planes[j]);
                }
                cut.AddFan(polygon);
            }
        }
        return Measured(skin, cut);
    }

    private static GDict Failed(string why) => new() { ["failed"] = why };

    /// <summary>Would the subtraction boxes leave a part of the rock that the planes remove? Each box is twice the
    /// rock's own size, turned on its plane and centred on the axis through the rock's origin.</summary>
    private static bool LeavesAnEnd(Vector3[] vertices, Plane[] planes, Vector3[] rotations, double[] offsets,
        int[] sides)
    {
        var low = vertices[0];
        var high = vertices[0];
        foreach (var v in vertices)
        {
            low = low.Min(v);
            high = high.Max(v);
        }
        var size = high - low;
        var toBox = new Basis[planes.Length];
        for (int i = 0; i < planes.Length; i++) toBox[i] = Basis.FromEuler(rotations[i]).Transposed();
        foreach (var v in vertices)
        {
            bool kept = true, boxed = false;
            for (int i = 0; i < planes.Length && !boxed; i++)
            {
                if (planes[i].Inside(v) >= 0) continue;
                kept = false;
                var local = toBox[i] * v;
                double depth = sides[i] == 1 ? offsets[i] - local.X : local.X - offsets[i];
                boxed = depth <= 2.0 * size.X && Math.Abs(local.Y) <= size.Y && Math.Abs(local.Z) <= size.Z;
            }
            if (!kept && !boxed) return true;
        }
        return false;
    }

    /// <summary>[polygon] (convex) cut down to the kept half of [plane].</summary>
    private static void Clip(ref List<Corner> polygon, ref List<Corner> spare, Plane plane)
    {
        int inside = 0;
        foreach (var corner in polygon) inside += plane.Inside(corner.P) >= 0 ? 1 : 0;
        if (inside == polygon.Count) return;
        spare.Clear();
        if (inside > 0)
        {
            var from = polygon[^1];
            bool fromIn = plane.Inside(from.P) >= 0;
            foreach (var to in polygon)
            {
                bool toIn = plane.Inside(to.P) >= 0;
                if (fromIn != toIn) spare.Add(Crossing(from, to, plane));
                if (toIn) spare.Add(to);
                from = to;
                fromIn = toIn;
            }
        }
        (polygon, spare) = (spare, polygon);
    }

    /// <summary>Where an edge meets [plane], always reckoned from the same end: the triangles on both sides of the
    /// edge, and the cut's face, get the very same point.</summary>
    private static Corner Crossing(Corner a, Corner b, Plane plane)
    {
        if (After(a.P, b.P)) (a, b) = (b, a);
        double da = plane.Inside(a.P), db = plane.Inside(b.P);
        double t = da / (da - db);
        var normal = a.N.Lerp(b.N, t);
        return new Corner(a.P.Lerp(b.P, t), normal.LengthSquared() > 1e-18 ? normal.Normalized() : a.N);
    }

    private static bool After(Vector3 a, Vector3 b)
        => a.X != b.X ? a.X > b.X : a.Y != b.Y ? a.Y > b.Y : a.Z > b.Z;

    /// <summary>The rock's cross-section by [plane], as triangles facing out of the kept half. Null when its outline
    /// does not close (an open mesh) or cannot be filled.</summary>
    private static List<Vector3> Section(Vector3[] vertices, int[] weld, int[] indices, Plane plane)
    {
        // Every triangle across the plane gives one step of the outline, from an edge it shares with one neighbour to
        // an edge it shares with another.
        var next = new Dictionary<(int, int), (int, int)>();
        var at = new Dictionary<(int, int), Vector3>();
        (int, int) Edge(int a, int b)
        {
            var key = weld[a] < weld[b] ? (weld[a], weld[b]) : (weld[b], weld[a]);
            if (!at.ContainsKey(key))
                at[key] = Crossing(new Corner(vertices[a], Vector3.Up), new Corner(vertices[b], Vector3.Up), plane).P;
            return key;
        }
        for (int t = 0; t < indices.Length; t += 3)
        {
            int a = indices[t], b = indices[t + 1], c = indices[t + 2];
            if (weld[a] == weld[b] || weld[b] == weld[c] || weld[c] == weld[a]) continue;
            bool ia = plane.Inside(vertices[a]) >= 0, ib = plane.Inside(vertices[b]) >= 0;
            bool ic = plane.Inside(vertices[c]) >= 0;
            if (ia == ib && ib == ic) continue;
            // Turned so that a is alone on its side.
            if (ib != ia && ib != ic) (a, b, c, ia) = (b, c, a, ib);
            else if (ic != ia && ic != ib) (a, b, c, ia) = (c, a, b, ic);
            var ab = Edge(a, b);
            var ca = Edge(c, a);
            // The kept part goes round from the edge that leaves it to the edge that comes back; its face the other way.
            var (start, end) = ia ? (ca, ab) : (ab, ca);
            if (!next.TryAdd(start, end)) return null;
        }
        var u = plane.N.Cross(Math.Abs(plane.N.X) < 0.7 ? Vector3.Right : Vector3.Up).Normalized();
        var v = plane.N.Cross(u);
        var loops = new List<List<Vector3>>();
        while (next.Count > 0)
        {
            (int, int) first = default;
            foreach (var key in next.Keys)
            {
                first = key;
                break;
            }
            var loop = new List<Vector3>();
            var step = first;
            do
            {
                loop.Add(at[step]);
                if (!next.Remove(step, out var following)) return null;
                step = following;
            } while (step != first);
            loops.Add(loop);
        }
        return PolygonFill.Triangles(loops, u, v);
    }

    private static GDict Measured(Surface skin, Surface cut)
    {
        if (skin.Indices.Count == 0) return Failed("nothing");
        var low = skin.Vertices[0];
        var high = low;
        var points = new HashSet<Vector3>();
        foreach (var surface in new[] { skin, cut })
        {
            foreach (var p in surface.Vertices)
            {
                low = low.Min(p);
                high = high.Max(p);
                points.Add(p);
            }
        }
        var middle = (low + high) * 0.5;
        double volume = 0, total = 0;
        var facing = Vector3.Zero;
        var centre = Vector3.Zero;
        foreach (var surface in new[] { skin, cut })
        {
            for (int t = 0; t < surface.Indices.Count; t += 3)
            {
                var a = surface.Vertices[surface.Indices[t]] - middle;
                var b = surface.Vertices[surface.Indices[t + 1]] - middle;
                var c = surface.Vertices[surface.Indices[t + 2]] - middle;
                var outward = (c - a).Cross(b - a);
                double area = outward.Length();
                facing += outward;
                total += area;
                centre += (a + b + c) * area;
                volume += a.Dot(c.Cross(b)) / 6.0;
            }
        }
        // A closed surface faces every way equally. One that does not has a hole: a source mesh that was open.
        if (total <= 0 || volume <= 1e-9) return Failed("nothing");
        if (facing.Length() > total * 1e-4) return Failed("open");
        return new GDict
        {
            ["skin"] = Arrays(skin), ["cut"] = Arrays(cut), ["points"] = System.Linq.Enumerable.ToArray(points),
            ["box"] = new Aabb(low, high - low), ["centre"] = middle + centre / (3.0 * total),
            ["volume"] = volume,
        };
    }

    private static GDict Arrays(Surface surface) => new()
    {
        ["vertices"] = surface.Vertices.ToArray(), ["normals"] = surface.Normals.ToArray(),
        ["indices"] = surface.Indices.ToArray(),
    };
}
