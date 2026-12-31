using System;
using System.Collections.Generic;
using System.Numerics;

/// <summary>
/// Charpy, the frame (look), for a crash known beforehand: a big body's metal through all the shapes it goes through, on one set
/// of points (Reel), to be drawn as blend shapes: the picture then goes from one to the next without a jump, for as long as the crash
/// lasts, and nothing is worked out while it is seen. CharpyReelNative is what the game calls.
///
/// A bigger body folds in bigger creases: everything here is given to CharpyMetal at a smaller scale (Lattice and Pose divided by
/// the grain), so that all its lengths hold as they are.
/// </summary>
public static partial class CharpyMetal
{
    /// <summary>What Shade leaves for the same corners to be shaded again: the triangles it left out, and around each point whose face
    /// follows the metal, the triangles it is made of.</summary>
    private sealed class Seams
    {
        public readonly List<int> Torn = new();
        public readonly Dictionary<int, List<int>> Around = new();
    }

    /// <summary>One surface through its shapes. First: as new, with the marks of the last one (CUSTOM0's last byte: at which shape, over
    /// their number, the metal there first gave way). Then one array of each per shape.</summary>
    public sealed class Film
    {
        public Bent First;
        /// <summary>How many of its indices are those of the triangles that hold to the end; the others tear.</summary>
        public int Whole;
        public Vector3[][] Points, Normals;
        public float[][] Tangents;
    }

    public sealed partial class Sheet
    {
        /// <summary>The strain at which the metal is seen to have given way.</summary>
        private const float GIVES = 0.03f;

        /// <summary>The surface through [param shapes], folded as [param sheets] face (null: it only follows), in its mesh's own frame.
        /// What tears stays whole until the shape that tears it, then closes on itself. [param grain]: metres for one unit
        /// here.</summary>
        public Film Reel(Lattice[] shapes, Pose toFrame, Sheets sheets, float grain)
        {
            int n = _rest.Count, last = shapes.Length - 1;
            var now = new Vector3[shapes.Length][];
            var strain = new float[shapes.Length][];
            var marks = new byte[n * 4];
            Ply[] plies = sheets != null && !_from.Pane ? new Ply[n * 6] : null;
            Vector3[] most = plies != null ? Lay(plies, shapes, sheets) : null;
            for (int f = 0; f <= last; f++)
            {
                now[f] = new Vector3[n];
                strain[f] = new float[n];
                for (int i = 0; i < n; i++)
                {
                    float crease = 0f;
                    now[f][i] = _rest[i] + shapes[f].Gone(_rest[i]) + (plies != null && most[i] != Vector3.Zero
                            ? Folded(plies, i, shapes[f].Squeezed(_rest[i]), ref crease) : Vector3.Zero);
                    strain[f][i] = shapes[f].Strain(_rest[i]);
                    marks[i * 4 + 1] = f == last ? Byte(crease) : marks[i * 4 + 1];
                }
            }
            for (int i = 0; i < n; i++)
            {
                int first = 0;
                while (first < last && strain[first][i] < GIVES)
                {
                    first++;
                }
                marks[i * 4] = Byte(strain[last][i] * 2.5f);
                marks[i * 4 + 3] = Byte((first + 1f) / shapes.Length);
            }
            var whole = new List<int>(_indices.Count);
            var seams = new Seams();
            List<int> from;
            if (_from.Pane)
            {
                from = Broken(shapes, whole, seams);
            }
            else
            {
                var own = new float[n];
                var normals = new List<Vector3>(n + n / 4);
                for (int i = 0; i < n; i++)
                {
                    own[i] = Smooth(0.004f, 0.04f, strain[last][i]);
                    normals.Add(shapes[last].Turned(_rest[i]).Facing(_normals[i]));
                }
                from = Shade(now[last], own, marks, normals, whole, seams);
            }
            int[] torn = Tear(now, strain, from, whole, seams);
            return Shot(shapes, now, strain, marks, from, whole, seams, torn, toFrame.Inverse(), grain);
        }

        /// <summary>The folds of every point squeezed in any of [param shapes], in [param plies] (6 a point). Returns how much each is at most
        /// (zero: it never folds).</summary>
        private Vector3[] Lay(Ply[] plies, Lattice[] shapes, Sheets sheets)
        {
            var most = new Vector3[_rest.Count];
            for (int i = 0; i < most.Length; i++)
            {
                foreach (Lattice shape in shapes)
                {
                    most[i] = Vector3.Max(most[i], shape.Squeezed(_rest[i]));
                }
                if (MathF.Max(most[i].X, MathF.Max(most[i].Y, most[i].Z)) < FOLDS_FROM)
                {
                    most[i] = Vector3.Zero;
                    continue;
                }
                Vector3 share = sheets.At(_rest[i]);
                for (int c = 0; c < 6; c++)
                {
                    plies[i * 6 + c] = most[i][c / 2] >= FOLDS_FROM ? Ply.At(_rest[i], share, c / 2, c % 2 + 1) : default;
                }
            }
            return most;
        }

        private static Vector3 Folded(Ply[] plies, int i, Vector3 squeezed, ref float crease)
        {
            Vector3 gone = Vector3.Zero;
            for (int c = 0; c < 6; c++)
            {
                if (plies[i * 6 + c].Folds && squeezed[c / 2] >= FOLDS_FROM)
                {
                    gone[(c / 2 + c % 2 + 1) % 3] += plies[i * 6 + c].Lay(squeezed[c / 2], ref crease);
                }
            }
            return gone;
        }

        /// <summary>A pane's triangles: those the last of [param shapes] strains too much are to break.</summary>
        private List<int> Broken(Lattice[] shapes, List<int> whole, Seams seams)
        {
            var from = new List<int>(_rest.Count);
            for (int i = 0; i < _rest.Count; i++)
            {
                from.Add(i);
            }
            for (int k = 0; k + 2 < _indices.Count; k += 3)
            {
                int a = _indices[k], b = _indices[k + 1], c = _indices[k + 2];
                Add(shapes[^1].Strain((_rest[a] + _rest[b] + _rest[c]) / 3f) > SHATTERS ? seams.Torn : whole, a, b, c);
            }
            return from;
        }

        /// <summary>The triangles that tear, on points of their own at the end of [param from] and [param whole]. Returns for each of them the
        /// first shape it is gone in.</summary>
        private int[] Tear(Vector3[][] now, float[][] strain, List<int> from, List<int> whole, Seams seams)
        {
            var at = new int[seams.Torn.Count / 3];
            for (int k = 0; k < at.Length; k++)
            {
                int a = seams.Torn[k * 3], b = seams.Torn[k * 3 + 1], c = seams.Torn[k * 3 + 2];
                float holds = Holds(a);
                while (at[k] < now.Length - 1 && (_from.Pane ? (strain[at[k]][a] + strain[at[k]][b] + strain[at[k]][c]) / 3f <= SHATTERS
                        : MathF.Max(Pull(now[at[k]], a, b), MathF.Max(Pull(now[at[k]], b, c), Pull(now[at[k]], c, a))) <= holds))
                {
                    at[k]++;
                }
                Add(whole, from.Count, from.Count + 1, from.Count + 2);
                Add(from, a, b, c);
            }
            return at;
        }

        private Film Shot(Lattice[] shapes, Vector3[][] now, float[][] strain, byte[] marks, List<int> from, List<int> whole, Seams seams,
                int[] torn, Pose back, float grain)
        {
            int count = from.Count, loose = count - torn.Length * 3;
            var film = new Film {Points = new Vector3[shapes.Length][], Normals = new Vector3[shapes.Length][], Tangents = new float[shapes.Length][],
                Whole = whole.Count - torn.Length * 3};
            var asNew = new Pose[_rest.Count];
            Array.Fill(asNew, new Pose(Vector3.UnitX, Vector3.UnitY, Vector3.UnitZ, Vector3.Zero));
            film.First = Dress(_rest.ToArray(), asNew, from.ConvertAll(i => _normals[i]), whole, from, marks, _rest.Count, back);
            for (int k = 0; k < count; k++)
            {
                for (int c = 0; c < 3; c++)
                {
                    BitConverter.TryWriteBytes(film.First.Places.AsSpan(k * 8 + c * 2), (Half)(_rest[from[k]][c] * grain));
                }
            }
            var turned = new Pose[_rest.Count];
            for (int f = 0; f < shapes.Length; f++)
            {
                for (int i = 0; i < turned.Length; i++)
                {
                    turned[i] = shapes[f].Turned(_rest[i]);
                }
                Vector3[] faces = Faces(now[f], whole, from, loose);
                var normals = new List<Vector3>(count);
                for (int k = 0; k < count; k++)
                {
                    int i = from[k];
                    Vector3 normal = turned[i].Facing(_normals[i]);
                    if (seams.Around.TryGetValue(k, out List<int> around))
                    {
                        Vector3 sum = Vector3.Zero;
                        foreach (int face in around)
                        {
                            sum += faces[face];
                        }
                        normal = sum == Vector3.Zero ? normal : Unit(Vector3.Lerp(normal, Unit(sum), Smooth(0.004f, 0.04f, strain[f][i])));
                    }
                    normals.Add(normal);
                }
                Bent bent = Dress(now[f], turned, normals, whole, from, marks, 0, back, false);
                for (int k = 0; k < torn.Length; k++)
                {
                    if (f >= torn[k])
                    {
                        int a = loose + k * 3;
                        bent.Points[a] = bent.Points[a + 1] = bent.Points[a + 2] = (bent.Points[a] + bent.Points[a + 1] + bent.Points[a + 2]) / 3f;
                    }
                }
                (film.Points[f], film.Normals[f], film.Tangents[f]) = (bent.Points, bent.Normals, bent.Tangents);
            }
            return film;
        }

        /// <summary>The way every triangle of [param whole] made of points before [param loose] faces, as long as its area.</summary>
        private Vector3[] Faces(Vector3[] now, List<int> whole, List<int> from, int loose)
        {
            var faces = new Vector3[whole.Count / 3];
            for (int k = 0; k < faces.Length && whole[k * 3] < loose; k++)
            {
                int a = from[whole[k * 3]], b = from[whole[k * 3 + 1]], c = from[whole[k * 3 + 2]];
                Vector3 was = Vector3.Cross(_rest[b] - _rest[a], _rest[c] - _rest[a]);
                Vector3 face = Vector3.Cross(now[b] - now[a], now[c] - now[a]);
                faces[k] = Vector3.Dot(was, _normals[a] + _normals[b] + _normals[c]) < 0f ? -face : face;
            }
            return faces;
        }
    }
}
