using Godot;
using System;
using System.Collections.Generic;

/// <summary>A closed mesh cut down by planes, one after the other, staying closed: what gives a broken block
/// (CaveNetworkMesher.BuildFragments) its true edges. On the lattice alone every edge between two cracks came out
/// bevelled by up to a lattice step.
///
/// Triangles are wound as BuildRegion's (-(b-a)×(c-a) points out). Pure arithmetic, any thread.</summary>
internal sealed class BlockCutter
{
    /// <summary>The surface a triangle came with, not a cut's face.</summary>
    public const int Skin = -1;

    /// <summary>The same, on a crack rather than on the wall.</summary>
    public const int Crack = -2;

    private readonly List<Vector3> _points;
    private List<(int A, int B, int C, int Face)> _triangles;
    private readonly List<Vector3> _facing = new();

    public BlockCutter(List<Vector3> points, List<(int, int, int, int)> triangles)
    {
        _points = points;
        _triangles = triangles;
    }

    public IReadOnlyList<Vector3> Points => _points;

    public IReadOnlyList<(int A, int B, int C, int Face)> Triangles => _triangles;

    /// <summary>Keeps what lies under the plane p · [normal] = [offset] and closes the mesh with a face there. False
    /// when that face cannot be filled: the mesh is then no use.</summary>
    public bool Cut(Vector3 normal, double offset)
    {
        var height = new double[_points.Count];
        bool any = false;
        for (int i = 0; i < height.Length; i++)
        {
            height[i] = normal.Dot(_points[i]) - offset;
            // Never on the plane: a crossing there would give an edge of no length.
            if (Math.Abs(height[i]) < 1e-7) height[i] = -1e-7;
        }
        foreach (var (a, b, c, _) in _triangles) any |= height[a] > 0 || height[b] > 0 || height[c] > 0;
        if (!any) return true;
        int face = _facing.Count;
        _facing.Add(normal);
        var kept = new List<(int, int, int, int)>(_triangles.Count);
        var crossings = new Dictionary<(int, int), int>();
        var next = new Dictionary<int, int>();
        int Crossing(int a, int b)
        {
            var key = a < b ? (a, b) : (b, a);
            if (crossings.TryGetValue(key, out int found)) return found;
            double t = height[key.Item1] / (height[key.Item1] - height[key.Item2]);
            _points.Add(_points[key.Item1].Lerp(_points[key.Item2], t));
            return crossings[key] = _points.Count - 1;
        }
        foreach (var triangle in _triangles)
        {
            var (a, b, c, from) = triangle;
            bool ia = height[a] <= 0, ib = height[b] <= 0, ic = height[c] <= 0;
            if (ia && ib && ic)
            {
                kept.Add(triangle);
                continue;
            }
            if (!ia && !ib && !ic) continue;
            // Turned so that a is alone on its side.
            if (ib != ia && ib != ic) (a, b, c, ia) = (b, c, a, ib);
            else if (ic != ia && ic != ib) (a, b, c, ia) = (c, a, b, ic);
            int ab = Crossing(a, b), ca = Crossing(c, a);
            if (ia)
            {
                kept.Add((a, ab, ca, from));
                if (!next.TryAdd(ca, ab)) return false;
            }
            else
            {
                kept.Add((ab, b, c, from));
                kept.Add((ab, c, ca, from));
                if (!next.TryAdd(ab, ca)) return false;
            }
        }
        var index = new Dictionary<Vector3, int>();
        var loops = new List<List<Vector3>>();
        while (next.Count > 0)
        {
            int first = -1;
            foreach (int key in next.Keys)
            {
                first = key;
                break;
            }
            var loop = new List<Vector3>();
            int step = first;
            do
            {
                loop.Add(_points[step]);
                index[_points[step]] = step;
                if (!next.Remove(step, out int following)) return false;
                step = following;
            } while (step != first);
            loops.Add(loop);
        }
        var inward = -normal;
        var u = inward.Cross(Math.Abs(inward.X) < 0.7 ? Vector3.Right : Vector3.Up).Normalized();
        var fill = PolygonFill.Triangles(loops, u, inward.Cross(u));
        if (fill == null) return false;
        for (int t = 0; t < fill.Count; t += 3)
            kept.Add((index[fill[t]], index[fill[t + 1]], index[fill[t + 2]], face));
        _triangles = kept;
        return true;
    }

    /// <summary>The way each corner of each triangle faces (three per triangle, in order): a cut's face is flat, the
    /// skin is smooth but for the edges sharper than [crease] (cosine of the angle between two triangles).</summary>
    public Vector3[] CornerNormals(double crease)
    {
        int count = _triangles.Count;
        var flat = new Vector3[count];
        var area = new Vector3[count];
        var round = new Dictionary<int, List<int>>();
        for (int t = 0; t < count; t++)
        {
            var (a, b, c, face) = _triangles[t];
            area[t] = -(_points[b] - _points[a]).Cross(_points[c] - _points[a]);
            flat[t] = face >= 0 ? _facing[face] : area[t].LengthSquared() > 1e-24 ? area[t].Normalized() : Vector3.Zero;
            if (face >= 0) continue;
            foreach (int p in new[] { a, b, c })
            {
                if (!round.TryGetValue(p, out var list)) round[p] = list = new List<int>();
                list.Add(t);
            }
        }
        var normals = new Vector3[count * 3];
        for (int t = 0; t < count; t++)
        {
            var (a, b, c, face) = _triangles[t];
            int corner = t * 3;
            foreach (int p in new[] { a, b, c })
            {
                var sum = Vector3.Zero;
                if (face < 0)
                {
                    foreach (int other in round[p])
                        if (flat[other].Dot(flat[t]) >= crease) sum += area[other];
                }
                normals[corner++] = sum.LengthSquared() > 1e-24 ? sum.Normalized()
                    : flat[t].LengthSquared() > 0 ? flat[t] : Vector3.Up;
            }
        }
        return normals;
    }
}
