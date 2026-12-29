using System;
using Godot;

/// <summary>
/// The skin a beard grows on, as the face moves: where each of its vertices is now, for the shader that carries the
/// beard's hairs with it (BeardPortraitNative's tables, human_beard_portrait.gdshader). One per head; its Update takes the
/// face's blend shapes and the neck's bones, some 30 µs, and says whether anything moved.
/// </summary>
public partial class BeardSkinNative : RefCounted
{
    /// <summary>A weight or a bone that moved less than this is where it was.</summary>
    private const double Still = 0.0004;
    private int _count;
    private Vector3[] _rest = Array.Empty<Vector3>();
    private Vector3[][] _moves = Array.Empty<Vector3[]>();
    private int[] _shapes = Array.Empty<int>();
    private float[] _follow = Array.Empty<float>();  // per bone of Setup's [bones], per vertex: its weight
    private int _bones;
    private double[] _lastWeights = Array.Empty<double>();
    private Transform3D[] _lastBones = Array.Empty<Transform3D>();
    private float[] _texels = Array.Empty<float>();
    private Vector3[] _now = Array.Empty<Vector3>();

    /// <summary>[grown]: the skin the hairs were made for, in the frame they are drawn in; [rest]: this head's, its vertices
    /// the same; [moves]: per blend shape, how far
    /// each goes at its full weight (empty = none does); [follow]: per bone that carries some of them otherwise than the
    /// head does, per vertex, how much (0..1).</summary>
    public void Setup(Vector3[] grown, Vector3[] rest, Godot.Collections.Array moves, float[] follow)
    {
        _count = rest.Length;
        _rest = rest;
        var shapes = new System.Collections.Generic.List<int>();
        var kept = new System.Collections.Generic.List<Vector3[]>();
        for (int s = 0; s < moves.Count; s++)
        {
            Vector3[] move = moves[s].AsVector3Array();
            if (move.Length != _count)
                continue;
            shapes.Add(s);
            kept.Add(move);
        }
        _shapes = shapes.ToArray();
        _moves = kept.ToArray();
        _follow = follow;
        _bones = _count > 0 ? follow.Length / _count : 0;
        _lastWeights = new double[_shapes.Length];
        _lastBones = new Transform3D[_bones];
        Array.Fill(_lastBones, Transform3D.Identity);
        _now = (Vector3[])rest.Clone();
        _texels = new float[_count * 2 * 4];
        for (int v = 0; v < _count; v++)
        {
            Put(v, grown[v]);
            Put(_count + v, _rest[v]);
        }
    }

    /// <summary>The blend shapes that move this skin, by their place among Setup's.</summary>
    public int[] Shapes() => _shapes;

    /// <summary>[weights]: those of Shapes(), [bones]: how Setup's bones moved, seen from the head. True when the skin is no
    /// longer where Texels last had it.</summary>
    public bool Update(double[] weights, Godot.Collections.Array<Transform3D> bones)
    {
        bool moved = false;
        for (int s = 0; s < _shapes.Length; s++)
            moved |= Math.Abs(weights[s] - _lastWeights[s]) > Still;
        for (int b = 0; b < _bones; b++)
            moved |= Apart(bones[b], _lastBones[b]) > Still;
        if (!moved)
            return false;
        Array.Copy(_rest, _now, _count);
        for (int s = 0; s < _shapes.Length; s++)
        {
            double w = _lastWeights[s] = weights[s];
            if (Math.Abs(w) < 1e-5)
                continue;
            Vector3[] move = _moves[s];
            for (int v = 0; v < _count; v++)
                _now[v] += move[v] * w;
        }
        for (int b = 0; b < _bones; b++)
            _lastBones[b] = bones[b];
        for (int v = 0; v < _count; v++)
        {
            Vector3 p = _now[v], to = p;
            for (int b = 0; b < _bones; b++)
            {
                float w = _follow[b * _count + v];
                if (w > 0.0f)
                    to += (_lastBones[b] * p - p) * w;
            }
            Put(_count + v, to);
        }
        return true;
    }

    /// <summary>A table of 2 rows of rgba texels, one per vertex: where the hairs were made for it, and where it is now.</summary>
    public byte[] Texels()
    {
        var bytes = new byte[_texels.Length * sizeof(float)];
        Buffer.BlockCopy(_texels, 0, bytes, 0, bytes.Length);
        return bytes;
    }

    private void Put(int at, Vector3 p)
    {
        _texels[at * 4] = (float)p.X;
        _texels[at * 4 + 1] = (float)p.Y;
        _texels[at * 4 + 2] = (float)p.Z;
    }

    private static double Apart(Transform3D a, Transform3D b) =>
        Math.Max(Math.Max(Math.Sqrt(a.Origin.DistanceSquaredTo(b.Origin)), Math.Sqrt(a.Basis.X.DistanceSquaredTo(b.Basis.X)) * 0.1),
            Math.Max(Math.Sqrt(a.Basis.Y.DistanceSquaredTo(b.Basis.Y)), Math.Sqrt(a.Basis.Z.DistanceSquaredTo(b.Basis.Z))) * 0.1);
}
