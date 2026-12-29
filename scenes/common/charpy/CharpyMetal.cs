using System;
using System.Collections.Generic;
using System.Numerics;

/// <summary>
/// Charpy, the frame (look): the metal of a body crushed with its lattice. Pure mathematics, no Godot type:
/// CharpyMetalNative is what the game calls.
///
/// The mesh follows the lattice, and the sheet folds where the lattice says it got shorter: metal does not shrink, so what it lost
/// in length goes into creases, as high as it takes to keep the length. The edges are cut first where the metal is strained
/// (every edge by the same rule from its two ends alone, so no crack opens), the original points staying first and as they
/// were: the original's coarser levels of detail still fit. A triangle pulled too far is torn out. CUSTOM0 tells the scrape
/// pass (charpy_scrape.gdshader) how strained the metal is, how sharp its crease and how far it was pulled; CUSTOM1 where it
/// was on the body as new, which is where the marks of the blows are written.
/// </summary>
public static partial class CharpyMetal
{
    /// <summary>Edge length (m) aimed at along the way the metal was squeezed the most, and where it only bends.</summary>
    private const float FINE_M = 0.05f, COARSE_M = 0.3f;
    /// <summary>The same across the folds, where the sheet hardly changes, in times FINE_M.</summary>
    private const float ACROSS = 2.6f;
    /// <summary>Strain from which an edge is cut finer than COARSE_M, and at which it is cut to FINE_M.</summary>
    private const float CUT_FROM = 0.015f, CUT_TO = 0.2f;
    /// <summary>Farthest (m) the middle of an edge left whole may be from where its metal went.</summary>
    private const float STRAY_M = 0.003f;
    /// <summary>Most points one surface is cut to.</summary>
    private const int MAX_POINTS = 32000;
    /// <summary>Length (m) of a fold along the way the metal was squeezed.</summary>
    private const float FOLD_M = 0.17f;
    /// <summary>Share of the lost length the folds take back (1 = all of it).</summary>
    private const float FOLD_SHARE = 0.85f;
    /// <summary>Highest fold (m).</summary>
    private const float MAX_FOLD_M = 0.05f;
    /// <summary>An edge this many times its first length is torn.</summary>
    private const float TORN = 1.5f;
    /// <summary>Two faces turning from each other by less than this (cosine) are one curved sheet, by more a crease.</summary>
    private const float CRISP = 0.86f;
    /// <summary>A pane whose frame is strained this much shatters.</summary>
    public const float SHATTERS = 0.035f;

    /// <summary>One surface of a mesh, in its own frame; a [param Pane] of glass neither folds nor is cut; [param Stretch]: how far it is
    /// pulled before it tears, steel being 1.</summary>
    public sealed class Surface
    {
        public Vector3[] Points, Normals;
        public float[] Tangents;
        public Vector2[] Uv, Uv2;
        public Vector4[] Colours;
        public int[] Indices;
        public bool Triangles, Pane;
        public float Stretch = 1f;
    }

    /// <summary>The same once bent. Marks: four bytes a point (how strained, how sharp its crease, how far pulled); Places: four
    /// halves a point (where it was on the body as new, then 1).</summary>
    public sealed class Bent
    {
        public Vector3[] Points, Normals;
        public float[] Tangents;
        public Vector2[] Uv, Uv2;
        public Vector4[] Colours;
        public List<int> Indices;
        public byte[] Marks, Places;
        public int Moved;
    }

    /// <summary>A frame: its three axes and its origin.</summary>
    public readonly record struct Pose(Vector3 X, Vector3 Y, Vector3 Z, Vector3 O)
    {
        public Vector3 Along(Vector3 v) => X * v.X + Y * v.Y + Z * v.Z;
        public Vector3 Place(Vector3 p) => O + Along(p);

        /// <summary>The way a surface facing [param n] faces once in this frame, however stretched.</summary>
        public Vector3 Facing(Vector3 n)
        {
            Vector3 f = Vector3.Cross(Y, Z) * n.X + Vector3.Cross(Z, X) * n.Y + Vector3.Cross(X, Y) * n.Z;
            return Unit(Vector3.Dot(X, Vector3.Cross(Y, Z)) < 0f ? -f : f);
        }

        public Pose Inverse()
        {
            float all = Vector3.Dot(X, Vector3.Cross(Y, Z));
            Vector3 a = Vector3.Cross(Y, Z) / all, b = Vector3.Cross(Z, X) / all, c = Vector3.Cross(X, Y) / all;
            var turned = new Pose(new Vector3(a.X, b.X, c.X), new Vector3(a.Y, b.Y, c.Y), new Vector3(a.Z, b.Z, c.Z), Vector3.Zero);
            return turned with {O = -turned.Along(O)};
        }
    }

    /// <summary>What the metal does at each point of the lattice: how far it went, how much shorter it got along each axis, and how
    /// strained it is.</summary>
    public sealed class Lattice
    {
        private readonly Vector3 _origin;
        private readonly float _cell;
        private readonly int _nx, _ny, _nz;
        private readonly Vector3[] _gone, _squeezed;
        private readonly float[] _strain;

        public Lattice(Vector3 origin, float cell, int nx, int ny, int nz, int[] before, int[] after, float share)
                : this(origin, cell, nx, ny, nz, Between(before, after, share))
        {
        }

        /// <summary>[param share] (0..1) of the way from [param before] (empty: as new) to [param after], in mm.</summary>
        private static Vector3[] Between(int[] before, int[] after, float share)
        {
            var gone = new Vector3[after.Length / 3];
            for (int i = 0; i < gone.Length; i++)
            {
                var to = new Vector3(after[i * 3], after[i * 3 + 1], after[i * 3 + 2]) * 0.001f;
                var from = before.Length == after.Length
                        ? new Vector3(before[i * 3], before[i * 3 + 1], before[i * 3 + 2]) * 0.001f : Vector3.Zero;
                gone[i] = Vector3.Lerp(from, to, share);
            }
            return gone;
        }

        /// <summary>The same from how far each point went ([param gone], the unit of [param origin] and [param cell]).</summary>
        public Lattice(Vector3 origin, float cell, int nx, int ny, int nz, Vector3[] gone)
        {
            _origin = origin;
            _cell = cell;
            _nx = nx;
            _ny = ny;
            _nz = nz;
            _gone = gone;
            _squeezed = new Vector3[_gone.Length];
            _strain = new float[_gone.Length];
            for (int z = 0, i = 0; z < _nz; z++)
            {
                for (int y = 0; y < _ny; y++)
                {
                    for (int x = 0; x < _nx; x++, i++)
                    {
                        Vector3 a = Vector3.UnitX + Slope(i, x, _nx, 1), b = Vector3.UnitY + Slope(i, y, _ny, _nx);
                        Vector3 c = Vector3.UnitZ + Slope(i, z, _nz, _nx * _ny);
                        var length = new Vector3(a.Length(), b.Length(), c.Length());
                        _squeezed[i] = Vector3.Clamp(Vector3.One - length, Vector3.Zero, new Vector3(0.62f));
                        Vector3 off = Vector3.Abs(length - Vector3.One);
                        float shear = MathF.Max(MathF.Abs(Vector3.Dot(a, b)), MathF.Max(MathF.Abs(Vector3.Dot(a, c)), MathF.Abs(Vector3.Dot(b, c))));
                        _strain[i] = MathF.Max(MathF.Max(off.X, MathF.Max(off.Y, off.Z)), 0.5f * shear);
                    }
                }
            }
        }

        private Vector3 Slope(int i, int at, int count, int stride)
        {
            int up = at < count - 1 ? stride : 0, down = at > 0 ? stride : 0;
            return (_gone[i + up] - _gone[i - down]) / (_cell * ((up + down) / stride));
        }

        private int Find(Vector3 p, out float x, out float y, out float z)
        {
            Vector3 g = (p - _origin) / _cell;
            x = Math.Clamp(g.X, 0f, _nx - 1.001f);
            y = Math.Clamp(g.Y, 0f, _ny - 1.001f);
            z = Math.Clamp(g.Z, 0f, _nz - 1.001f);
            int ix = (int)x, iy = (int)y, iz = (int)z;
            x -= ix;
            y -= iy;
            z -= iz;
            return ix + _nx * (iy + _ny * iz);
        }

        public Vector3 Gone(Vector3 p) => Mix(_gone, Find(p, out float x, out float y, out float z), x, y, z);
        public Vector3 Squeezed(Vector3 p) => Mix(_squeezed, Find(p, out float x, out float y, out float z), x, y, z);

        private Vector3 Mix(Vector3[] v, int i, float x, float y, float z)
        {
            int up = _nx, on = _nx * _ny;
            Vector3 near = Vector3.Lerp(Vector3.Lerp(v[i], v[i + 1], x), Vector3.Lerp(v[i + up], v[i + up + 1], x), y);
            i += on;
            return Vector3.Lerp(near, Vector3.Lerp(Vector3.Lerp(v[i], v[i + 1], x), Vector3.Lerp(v[i + up], v[i + up + 1], x), y), z);
        }

        public float Strain(Vector3 p)
        {
            int i = Find(p, out float x, out float y, out float z), up = _nx, on = _nx * _ny;
            float[] v = _strain;
            float a = float.Lerp(float.Lerp(v[i], v[i + 1], x), float.Lerp(v[i + up], v[i + up + 1], x), y);
            i += on;
            float b = float.Lerp(float.Lerp(v[i], v[i + 1], x), float.Lerp(v[i + up], v[i + up + 1], x), y);
            return float.Lerp(a, b, z);
        }

        /// <summary>The metal's own frame turned and stretched at [param p]: identity where nothing moved.</summary>
        public Pose Turned(Vector3 p)
        {
            const float h = 0.03f;
            Vector3 x = Vector3.UnitX * h, y = Vector3.UnitY * h, z = Vector3.UnitZ * h;
            return new Pose(Vector3.UnitX + (Gone(p + x) - Gone(p - x)) / (2f * h), Vector3.UnitY + (Gone(p + y) - Gone(p - y)) / (2f * h),
                    Vector3.UnitZ + (Gone(p + z) - Gone(p - z)) / (2f * h), Vector3.Zero);
        }
    }

    /// <summary>Which way the sheets of a mesh face around each place: a sheet folds out of its own plane, and the two faces of a
    /// panel, or two sheets meeting at a corner, must fold as one.</summary>
    public sealed class Sheets
    {
        private const float CELL = 0.2f;
        private readonly Dictionary<(int, int, int), Vector3> _areas = new();

        public void Add(Vector3 a, Vector3 b, Vector3 c)
        {
            Vector3 area = Vector3.Abs(Vector3.Cross(b - a, c - a)), g = (a + b + c) / (3f * CELL);
            int x = (int)MathF.Floor(g.X), y = (int)MathF.Floor(g.Y), z = (int)MathF.Floor(g.Z);
            for (int i = 0; i < 8; i++)
            {
                var key = (x + (i & 1), y + ((i >> 1) & 1), z + (i >> 2));
                _areas.TryGetValue(key, out Vector3 sum);
                _areas[key] = sum + area * Share(g, x, y, z, i);
            }
        }

        /// <summary>How much of a fold goes along each axis at [param p] (0..1): all of it across a flat panel, none in its plane.</summary>
        public Vector3 At(Vector3 p)
        {
            Vector3 g = p / CELL, sum = Vector3.Zero;
            int x = (int)MathF.Floor(g.X), y = (int)MathF.Floor(g.Y), z = (int)MathF.Floor(g.Z);
            for (int i = 0; i < 8; i++)
            {
                if (_areas.TryGetValue((x + (i & 1), y + ((i >> 1) & 1), z + (i >> 2)), out Vector3 area))
                {
                    sum += area * Share(g, x, y, z, i);
                }
            }
            float all = sum.X + sum.Y + sum.Z;
            return all < 1e-9f ? Vector3.Zero : Vector3.Clamp(sum * (1.7f / all) - new Vector3(0.15f), Vector3.Zero, Vector3.One);
        }

        private static float Share(Vector3 g, int x, int y, int z, int i)
        {
            float fx = g.X - x, fy = g.Y - y, fz = g.Z - z;
            return ((i & 1) == 0 ? 1f - fx : fx) * ((i & 2) == 0 ? 1f - fy : fy) * ((i & 4) == 0 ? 1f - fz : fz);
        }
    }

    /// <summary>One surface: its points on the body as new, cut where the metal is strained, then bent.</summary>
    public sealed partial class Sheet
    {
        private readonly Surface _from;
        private readonly List<Vector3> _rest = new(), _normals = new();
        private readonly List<Vector4> _tangents = new();
        private readonly List<Vector2> _uv = new(), _uv2 = new();
        private readonly List<Vector4> _colours = new();
        private List<int> _indices;

        public Sheet(Surface from, Pose toFrame)
        {
            _from = from;
            for (int i = 0; i < from.Points.Length; i++)
            {
                _rest.Add(toFrame.Place(from.Points[i]));
                _normals.Add(i < from.Normals.Length ? toFrame.Facing(from.Normals[i]) : Vector3.UnitY);
                if (from.Tangents.Length > 0)
                {
                    Vector3 t = toFrame.Along(new Vector3(from.Tangents[i * 4], from.Tangents[i * 4 + 1], from.Tangents[i * 4 + 2]));
                    _tangents.Add(new Vector4(t.X, t.Y, t.Z, from.Tangents[i * 4 + 3]));
                }
            }
            _uv.AddRange(from.Uv);
            _uv2.AddRange(from.Uv2);
            _colours.AddRange(from.Colours);
            _indices = new List<int>(from.Indices);
        }

        /// <summary>Tell [param sheets] which way this one faces.</summary>
        public void Lay(Sheets sheets)
        {
            for (int k = 0; k + 2 < _indices.Count; k += 3)
            {
                sheets.Add(_rest[_indices[k]], _rest[_indices[k + 1]], _rest[_indices[k + 2]]);
            }
        }

        public float Farthest(Lattice l)
        {
            float far = 0f;
            foreach (Vector3 p in _rest)
            {
                far = MathF.Max(far, l.Gone(p).LengthSquared());
            }
            return MathF.Sqrt(far);
        }

        public float Strained(Lattice l)
        {
            float most = 0f;
            foreach (Vector3 p in _rest)
            {
                most = MathF.Max(most, l.Strain(p));
            }
            return most;
        }

        private float _coarser = 1f;

        /// <summary>Every edge longer than the strain there allows cut in two, until none is. [param coarser]: how many times longer than
        /// a car's they may be, for metal that is seen from farther off.</summary>
        public void Cut(Lattice l, float coarser = 1f)
        {
            if (!_from.Triangles)
            {
                return;
            }
            _coarser = coarser;
            for (int pass = 0; pass < 7 && _rest.Count < MAX_POINTS; pass++)
            {
                var middles = new Dictionary<long, int>();
                var next = new List<int>(_indices.Count * 2);
                for (int k = 0; k < _indices.Count; k += 3)
                {
                    int a = _indices[k], b = _indices[k + 1], c = _indices[k + 2];
                    int ab = Middle(a, b, l, middles), bc = Middle(b, c, l, middles), ca = Middle(c, a, l, middles);
                    Divide(next, a, b, c, ab, bc, ca);
                }
                _indices = next;
                if (middles.Count == 0)
                {
                    break;
                }
            }
        }

        /// <summary>The point in the middle of edge [param a]-[param b] when it is too long for the strain there, else -1.</summary>
        private int Middle(int a, int b, Lattice l, Dictionary<long, int> middles)
        {
            long key = a < b ? ((long)a << 32) | (uint)b : ((long)b << 32) | (uint)a;
            if (middles.TryGetValue(key, out int found))
            {
                return found;
            }
            Vector3 edge = Vector3.Abs(_rest[b] - _rest[a]);
            if (edge.LengthSquared() <= FINE_M * FINE_M * _coarser * _coarser)
            {
                return -1;
            }
            Vector3 middle = (_rest[a] + _rest[b]) * 0.5f;
            bool cut = Needs(l, middle, edge) || Strays(l, a, b, 0.5f);
            if (!cut && edge.LengthSquared() > COARSE_M * COARSE_M * _coarser * _coarser)  // it may run through strained metal its middle does not touch
            {
                cut = Needs(l, (_rest[a] + middle) * 0.5f, edge) || Needs(l, (_rest[b] + middle) * 0.5f, edge)
                        || Strays(l, a, b, 0.25f) || Strays(l, a, b, 0.75f);
            }
            if (!cut)
            {
                return -1;
            }
            int made = _rest.Count;
            _rest.Add(middle);
            _normals.Add(Unit(_normals[a] + _normals[b]));
            if (_tangents.Count > 0)
            {
                Vector4 t = _tangents[a] + _tangents[b];
                _tangents.Add(new Vector4(Unit(new Vector3(t.X, t.Y, t.Z)), _tangents[a].W));
            }
            if (_uv.Count > 0)
            {
                _uv.Add((_uv[a] + _uv[b]) * 0.5f);
            }
            if (_uv2.Count > 0)
            {
                _uv2.Add((_uv2[a] + _uv2[b]) * 0.5f);
            }
            if (_colours.Count > 0)
            {
                _colours.Add((_colours[a] + _colours[b]) * 0.5f);
            }
            middles[key] = made;
            return made;
        }

        /// <summary>Whether an edge going [param edge] along each axis is too long for the strain at [param p]: short along the way the
        /// metal was squeezed, longer across.</summary>
        private bool Needs(Lattice l, Vector3 p, Vector3 edge)
        {
            float strain = l.Strain(p);
            if (strain < CUT_FROM)
            {
                return false;
            }
            Vector3 squeezed = l.Squeezed(p);
            float across = float.Lerp(COARSE_M, FINE_M * ACROSS, Finer(strain)), sum = 0f;
            for (int k = 0; k < 3; k++)
            {
                float part = edge[k] / MathF.Min(across, float.Lerp(COARSE_M, FINE_M, Finer(squeezed[k])));
                sum += part * part;
            }
            return sum > _coarser * _coarser;
        }

        private static float Finer(float strain) => MathF.Sqrt(Math.Clamp((strain - CUT_FROM) / (CUT_TO - CUT_FROM), 0f, 1f));

        /// <summary>Whether the metal at [param share] of edge [param a]-[param b] goes elsewhere than the straight edge would: two sheets a
        /// centimetre apart, cut differently, would show through each other.</summary>
        private bool Strays(Lattice l, int a, int b, float share)
        {
            Vector3 straight = Vector3.Lerp(l.Gone(_rest[a]), l.Gone(_rest[b]), share);
            return Vector3.DistanceSquared(l.Gone(Vector3.Lerp(_rest[a], _rest[b], share)), straight) > STRAY_M * STRAY_M * _coarser * _coarser;
        }

        private void Divide(List<int> to, int a, int b, int c, int ab, int bc, int ca)
        {
            int cuts = (ab >= 0 ? 1 : 0) + (bc >= 0 ? 1 : 0) + (ca >= 0 ? 1 : 0);
            if (cuts == 0)
            {
                Add(to, a, b, c);
            }
            else if (cuts == 3)
            {
                Add(to, a, ab, ca);
                Add(to, ab, b, bc);
                Add(to, ca, bc, c);
                Add(to, ab, bc, ca);
            }
            else if (cuts == 1)
            {
                if (bc >= 0)
                {
                    (a, b, c, ab) = (b, c, a, bc);
                }
                else if (ca >= 0)
                {
                    (a, b, c, ab) = (c, a, b, ca);
                }
                Add(to, a, ab, c);
                Add(to, ab, b, c);
            }
            else
            {
                if (ab < 0)
                {
                    (a, b, c, ab, bc) = (b, c, a, bc, ca);
                }
                else if (bc < 0)
                {
                    (a, b, c, ab, bc) = (c, a, b, ca, ab);
                }
                // The cut edges are now a-b and b-c: one corner off, the rest along its shorter diagonal.
                Add(to, ab, b, bc);
                if (Vector3.DistanceSquared(_rest[a], _rest[bc]) < Vector3.DistanceSquared(_rest[ab], _rest[c]))
                {
                    Add(to, a, ab, bc);
                    Add(to, a, bc, c);
                }
                else
                {
                    Add(to, a, ab, c);
                    Add(to, ab, bc, c);
                }
            }
        }

        private static void Add(List<int> to, int a, int b, int c)
        {
            to.Add(a);
            to.Add(b);
            to.Add(c);
        }

        /// <summary>The surface on lattice [param l], in its mesh's own frame, folded as [param sheets] face (null: not folded).</summary>
        public Bent Bend(Lattice l, float[] dents, Pose toFrame, Sheets sheets)
        {
            int n = _rest.Count, moved = 0;
            var now = new Vector3[n];
            var strain = new float[n];
            var marks = new byte[n * 4];
            for (int i = 0; i < n; i++)
            {
                Vector3 r = _rest[i], gone = l.Gone(r);
                strain[i] = l.Strain(r);
                if (!_from.Pane && sheets != null)
                {
                    gone += Fold(r, l.Squeezed(r), sheets, out float crease);
                    gone += Dented(r, dents, ref strain[i]);
                    marks[i * 4 + 1] = Byte(crease);
                }
                marks[i * 4] = Byte(strain[i] * 2.5f);
                marks[i * 4 + 3] = 255;
                now[i] = r + gone;
                moved += gone.LengthSquared() > 1e-8f ? 1 : 0;
            }
            var turned = new Pose[n];
            var normals = new List<Vector3>(n + n / 4);
            var own = new float[n];
            for (int i = 0; i < n; i++)
            {
                turned[i] = l.Turned(_rest[i]);
                normals.Add(turned[i].Facing(_normals[i]));
                own[i] = Smooth(0.004f, 0.04f, strain[i]);
            }
            var whole = new List<int>(_indices.Count);
            List<int> from = Shade(now, own, marks, normals, whole);
            return Dress(now, turned, normals, whole, from, marks, moved, toFrame.Inverse());
        }

        /// <summary>The bent surface as the mesh wants it: point k is a copy of point [param from][k]. [param look] false: its shape only,
        /// without what does not change with it.</summary>
        private Bent Dress(Vector3[] now, Pose[] turned, List<Vector3> normals, List<int> whole, List<int> from, byte[] marks, int moved,
                Pose back, bool look = true)
        {
            int count = from.Count;
            var bent = new Bent
            {
                Points = new Vector3[count], Normals = new Vector3[count], Tangents = new float[_tangents.Count > 0 ? count * 4 : 0],
                Indices = whole, Moved = moved,
            };
            if (look)
            {
                (bent.Uv, bent.Uv2, bent.Colours) = (Copied(_uv, from), Copied(_uv2, from), Copied(_colours, from));
                (bent.Marks, bent.Places) = (new byte[count * 4], new byte[count * 8]);
            }
            for (int k = 0; k < count; k++)
            {
                int i = from[k];
                Vector3 normal = back.Facing(normals[k]);
                bent.Points[k] = back.Place(now[i]);
                bent.Normals[k] = normal;
                if (look)
                {
                    Array.Copy(marks, i * 4, bent.Marks, k * 4, 4);
                    for (int c = 0; c < 4; c++)
                    {
                        BitConverter.TryWriteBytes(bent.Places.AsSpan(k * 8 + c * 2), (Half)(c < 3 ? _rest[i][c] : 1f));
                    }
                }
                if (_tangents.Count > 0)
                {
                    Vector3 t = back.Along(turned[i].Along(new Vector3(_tangents[i].X, _tangents[i].Y, _tangents[i].Z)));
                    t = Unit(t - normal * Vector3.Dot(normal, t));
                    bent.Tangents[k * 4] = t.X;
                    bent.Tangents[k * 4 + 1] = t.Y;
                    bent.Tangents[k * 4 + 2] = t.Z;
                    bent.Tangents[k * 4 + 3] = _tangents[i].W;
                }
            }
            return bent;
        }

        private static T[] Copied<T>(List<T> of, List<int> from)
        {
            var copy = new T[of.Count > 0 ? from.Count : 0];
            for (int k = 0; k < copy.Length; k++)
            {
                copy[k] = of[from[k]];
            }
            return copy;
        }

        private static byte Byte(float v) => (byte)Math.Clamp(v * 255f, 0f, 255f);

        /// <summary>The way the bent metal faces, crisp along its creases: at each corner of a triangle, the faces around the point (those
        /// across a seam included) that turn from this one by less than CRISP; by share [param own] of it, the rest staying as
        /// the lattice turned the [param normals]. A point whose corners disagree is copied: returns which point each one is a copy
        /// of. A triangle pulled past TORN is left out of [param whole]; [param marks] gets how far each point was pulled. [param seams], when
        /// given, gets what it takes to shade the same corners again on another shape (Reel).</summary>
        private List<int> Shade(Vector3[] now, float[] own, byte[] marks, List<Vector3> normals, List<int> whole, Seams seams = null)
        {
            var from = new List<int>(now.Length + now.Length / 4);
            for (int i = 0; i < now.Length; i++)
            {
                from.Add(i);
            }
            Vector3[] kept = normals.ToArray();
            var faces = new List<Vector3>(_indices.Count / 3);
            for (int k = 0; k + 2 < _indices.Count; k += 3)
            {
                int a = _indices[k], b = _indices[k + 1], c = _indices[k + 2];
                float pulled = MathF.Max(Pull(now, a, b), MathF.Max(Pull(now, b, c), Pull(now, c, a)));
                byte mark = Byte((pulled - 1f) * 1.6f);
                marks[a * 4 + 2] = Math.Max(marks[a * 4 + 2], mark);
                marks[b * 4 + 2] = Math.Max(marks[b * 4 + 2], mark);
                marks[c * 4 + 2] = Math.Max(marks[c * 4 + 2], mark);
                if (pulled > Holds(a))
                {
                    seams?.Torn.AddRange(new[] {a, b, c});
                    continue;
                }
                Add(whole, a, b, c);
                Vector3 was = Vector3.Cross(_rest[b] - _rest[a], _rest[c] - _rest[a]);
                Vector3 face = Vector3.Cross(now[b] - now[a], now[c] - now[a]);
                faces.Add(Vector3.Dot(was, _normals[a] + _normals[b] + _normals[c]) < 0f ? -face : face);
            }
            // The triangles around each place, one place after the other.
            var places = new Dictionary<(int, int, int), int>(now.Length);
            var place = new int[now.Length];
            for (int i = 0; i < now.Length; i++)
            {
                var key = ((int)MathF.Round(_rest[i].X * 4000f), (int)MathF.Round(_rest[i].Y * 4000f), (int)MathF.Round(_rest[i].Z * 4000f));
                if (!places.TryGetValue(key, out place[i]))
                {
                    places[key] = place[i] = places.Count;
                }
            }
            var start = new int[places.Count + 1];
            foreach (int i in whole)
            {
                start[place[i] + 1]++;
            }
            for (int i = 0; i < places.Count; i++)
            {
                start[i + 1] += start[i];
            }
            var filled = new int[places.Count];
            var around = new int[whole.Count];
            for (int k = 0; k < whole.Count; k++)
            {
                int p = place[whole[k]];
                around[start[p] + filled[p]++] = k / 3;
            }
            var next = new List<int>(now.Length);  // the copy made after this one, -1 = the last; -2 = its corners not seen yet
            for (int i = 0; i < now.Length; i++)
            {
                next.Add(-2);
            }
            for (int k = 0; k < whole.Count; k++)
            {
                int i = whole[k];
                if (own[i] <= 0f)
                {
                    continue;
                }
                Vector3 face = faces[k / 3], sum = Vector3.Zero;
                float length = face.Length() * CRISP;
                for (int j = start[place[i]]; j < start[place[i] + 1]; j++)
                {
                    Vector3 other = faces[around[j]];
                    if (Vector3.Dot(face, other) >= length * other.Length())
                    {
                        sum += other;
                    }
                }
                Vector3 normal = sum == Vector3.Zero ? kept[i] : Unit(Vector3.Lerp(kept[i], Unit(sum), own[i]));
                whole[k] = Corner(i, normal, from, normals, next);
                if (seams != null && seams.Around.TryAdd(whole[k], new List<int>()))
                {
                    for (int j = start[place[i]]; j < start[place[i] + 1]; j++)
                    {
                        if (Vector3.Dot(face, faces[around[j]]) >= length * faces[around[j]].Length())
                        {
                            seams.Around[whole[k]].Add(around[j]);
                        }
                    }
                }
            }
            return from;
        }

        /// <summary>Point [param i] facing [param normal]: itself, or the copy of it that already faces that way, or a new one.</summary>
        private static int Corner(int i, Vector3 normal, List<int> from, List<Vector3> normals, List<int> next)
        {
            if (next[i] == -2)
            {
                normals[i] = normal;
                next[i] = -1;
                return i;
            }
            int j = i;
            while (Vector3.Dot(normals[j], normal) < 0.985f)
            {
                if (next[j] < 0)
                {
                    next[j] = from.Count;
                    from.Add(i);
                    normals.Add(normal);
                    next.Add(-1);
                    return next[j];
                }
                j = next[j];
            }
            return j;
        }

        /// <summary>How many times its length a triangle starting at point [param a] is pulled before it tears.</summary>
        private float Holds(int a)
        {
            Vector3 p = _rest[a] * 50f;
            return 1f + (TORN - 1f + 0.35f * Hash((int)MathF.Round(p.X), (int)MathF.Round(p.Y), (int)MathF.Round(p.Z))) * _from.Stretch;
        }

        private float Pull(Vector3[] now, int a, int b)
        {
            float first = Vector3.Distance(_rest[a], _rest[b]);
            return first < 0.004f ? 1f : Vector3.Distance(now[a], now[b]) / first;
        }
    }

    // ------------------------------------------------------------------------------
    // The folds
    // ------------------------------------------------------------------------------

    /// <summary>One family of folds at a place, across one axis and out along another: how it stands there, however squeezed the metal
    /// is. Worked out once (Ply.At), it folds as far as each shape says (Lay).</summary>
    private struct Ply
    {
        private float _wave, _tall, _bulge, _sharp;
        public bool Folds;

        /// <summary>The folds across axis [param k], [param side] (1, 2) of the two ways out of it, at [param p], where the sheets face
        /// [param share].</summary>
        public static Ply At(Vector3 p, Vector3 share, int k, int side)
        {
            int u = (k + side) % 3, v = (k + 3 - side) % 3;
            if (share[u] <= 0f)
            {
                return default;
            }
            // Two families of creases leaning either way, the one or the other by places: diamonds where they meet.
            var seed = new Vector3(7f * k + 24f * side);
            float t = p[k] / FOLD_M + 1.2f * Noise(p * 2.6f + seed) + 0.45f * Noise(p * 7.1f + seed);
            float one = Crease(t + 0.55f * p[v] / FOLD_M, out float sharp), two = Crease(t - 0.7f * p[v] / FOLD_M, out float sharp2);
            float which = Smooth(0.38f, 0.62f, Noise(p * 1.9f + seed));
            return new Ply
            {
                Folds = true, _wave = float.Lerp(one, two, which), _sharp = float.Lerp(sharp, sharp2, which),
                _tall = share[u] * (0.6f + 0.6f * Noise(p * 5.3f + new Vector3(10f * side))),
                _bulge = share[u] * (2f * Noise(p * 2.1f + seed) - 1f),
            };
        }

        /// <summary>How far out it goes when the metal got shorter by [param e]: half a wave FOLD_M / 2 long is now (1 - e) times that,
        /// and what is missing is the height of its flank.</summary>
        public readonly float Lay(float e, ref float crease)
        {
            float tall = MathF.Min(MathF.Sqrt(e * (2f - e)) * FOLD_M * 0.25f * FOLD_SHARE, MAX_FOLD_M) * Math.Clamp(e / 0.05f, 0f, 1f) * _tall;
            crease = MathF.Max(crease, _sharp * Math.Clamp(tall / 0.02f, 0f, 1f));
            return tall * _wave + MathF.Min(0.14f * e, 0.05f) * _bulge;
        }
    }

    /// <summary>The metal folds from this much shorter.</summary>
    private const float FOLDS_FROM = 0.012f;

    /// <summary>Where the sheet goes when the metal around [param p] got shorter by [param squeezed] along each axis: creases across that
    /// axis, one side then the other out of the plane of the [param sheets] there, as high as the lost length makes them.</summary>
    private static Vector3 Fold(Vector3 p, Vector3 squeezed, Sheets sheets, out float crease)
    {
        crease = 0f;
        Vector3 gone = Vector3.Zero;
        if (MathF.Max(squeezed.X, MathF.Max(squeezed.Y, squeezed.Z)) < FOLDS_FROM)
        {
            return gone;
        }
        Vector3 share = sheets.At(p);
        for (int k = 0; k < 3; k++)
        {
            for (int side = 1; side <= 2 && squeezed[k] >= FOLDS_FROM; side++)
            {
                Ply ply = Ply.At(p, share, k, side);
                gone[(k + side) % 3] += ply.Folds ? ply.Lay(squeezed[k], ref crease) : 0f;
            }
        }
        return gone;
    }

    /// <summary>A wave of straight flanks between creases, -1..1; [param sharp]: how near its crease the place is (0..1).</summary>
    private static float Crease(float t, out float sharp)
    {
        float f = t - MathF.Floor(t), w = 1f - 4f * MathF.Abs(f - 0.5f);
        sharp = Math.Clamp((MathF.Abs(w) - 0.6f) / 0.4f, 0f, 1f);
        return w;
    }

    /// <summary>A square metre of sheet crushed by a third, and thrown away.</summary>
    public static void Warm()
    {
        var after = new int[6 * 3 * 6 * 3];
        for (int i = 0; i < after.Length; i += 3)
        {
            after[i + 2] = -100 * (i / 3 / 18);
        }
        var lattice = new Lattice(new Vector3(-0.3f, -0.3f, -0.3f), 0.31f, 6, 3, 6, Array.Empty<int>(), after, 1f);
        var pose = new Pose(Vector3.UnitX, Vector3.UnitY, Vector3.UnitZ, Vector3.Zero);
        Vector3 up = Vector3.UnitY;
        for (int turn = 0; turn < 4; turn++)
        {
            var sheet = new Sheet(new Surface
            {
                Points = new[] {Vector3.Zero, Vector3.UnitX, Vector3.UnitZ, Vector3.UnitX + Vector3.UnitZ}, Normals = new[] {up, up, up, up},
                Tangents = new float[16], Uv = new Vector2[4], Uv2 = Array.Empty<Vector2>(), Colours = Array.Empty<Vector4>(),
                Indices = new[] {0, 1, 2, 1, 3, 2}, Triangles = true,
            }, pose);
            var facing = new Sheets();
            sheet.Bend(lattice, Array.Empty<float>(), pose, null);
            sheet.Lay(facing);
            sheet.Cut(lattice);
            sheet.Bend(lattice, new float[DENT], pose, facing);
        }
    }

    private static Vector3 Unit(Vector3 v)
    {
        float length = v.Length();
        return length > 1e-12f ? v / length : Vector3.Zero;
    }

    private static float Smooth(float from, float to, float x)
    {
        float t = Math.Clamp((x - from) / (to - from), 0f, 1f);
        return t * t * (3f - 2f * t);
    }

    private static float Hash(int x, int y, int z)
    {
        uint h = (uint)x * 374761393u + (uint)y * 668265263u + (uint)z * 2147483647u;
        h = (h ^ (h >> 13)) * 1274126177u;
        return ((h ^ (h >> 16)) & 0xFFFFFF) / (float)0x1000000;
    }

    private static float Noise(Vector3 p)
    {
        int x = (int)MathF.Floor(p.X), y = (int)MathF.Floor(p.Y), z = (int)MathF.Floor(p.Z);
        float fx = p.X - x, fy = p.Y - y, fz = p.Z - z;
        fx = fx * fx * (3f - 2f * fx);
        fy = fy * fy * (3f - 2f * fy);
        fz = fz * fz * (3f - 2f * fz);
        float a = float.Lerp(float.Lerp(Hash(x, y, z), Hash(x + 1, y, z), fx), float.Lerp(Hash(x, y + 1, z), Hash(x + 1, y + 1, z), fx), fy);
        float b = float.Lerp(float.Lerp(Hash(x, y, z + 1), Hash(x + 1, y, z + 1), fx), float.Lerp(Hash(x, y + 1, z + 1), Hash(x + 1, y + 1, z + 1), fx), fy);
        return float.Lerp(a, b, fz);
    }

    // ------------------------------------------------------------------------------
    // The dents: CharpyDents.displace, the same bump
    // ------------------------------------------------------------------------------

    /// <summary>Numbers per dent in Start's "dents".</summary>
    public const int DENT = 18;
    private const float AXIAL_START = 0.3f, AXIAL_END = 0.8f, WARP = 0.22f;

    private static Vector3 Dented(Vector3 p, float[] dents, ref float strain)
    {
        Vector3 gone = Vector3.Zero;
        for (int d = 0; d + DENT <= dents.Length; d += DENT)
        {
            Vector3 r = p - new Vector3(dents[d], dents[d + 1], dents[d + 2]), push = new(dents[d + 3], dents[d + 4], dents[d + 5]);
            float radius = dents[d + 12], aspect = dents[d + 13], depth = dents[d + 14], a = MathF.Abs(Vector3.Dot(r, push)) / radius;
            if (a >= AXIAL_END)
            {
                continue;
            }
            float u = Vector3.Dot(r, new Vector3(dents[d + 6], dents[d + 7], dents[d + 8])) / (radius * aspect);
            float v = Vector3.Dot(r, new Vector3(dents[d + 9], dents[d + 10], dents[d + 11])) / radius, theta = MathF.Atan2(v, u);
            float s = MathF.Sqrt(u * u + v * v) / (1f + WARP * (0.5f * MathF.Sin(3f * theta + dents[d + 15])
                    + 0.3f * MathF.Sin(5f * theta + dents[d + 16]) + 0.2f * MathF.Sin(7f * theta + dents[d + 17])));
            if (s >= 1f)
            {
                continue;
            }
            float bump = (1f - s * s) * (1f - s * s) * (1f - Smooth(AXIAL_START, AXIAL_END, a));
            gone += push * (depth * bump);
            strain = MathF.Max(strain, MathF.Min(depth * bump / radius, 0.2f));
        }
        return gone;
    }
}
