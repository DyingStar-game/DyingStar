using System;
using System.Numerics;

/// <summary>
/// The water's surface over a body (FloatSim): heights (m from the centre of mass) on a grid of Nx x Nz points Step m apart from (X0, Z0),
/// along the axes of the water frame; how fast the waves move the water there (m/s), how fast that dies out with the depth (1/m), and the
/// current that carries it all.
/// </summary>
public sealed class WaterSurface
{
    public int Nx = 1, Nz = 1;
    public float X0, Z0, Step = 1f, Fade;
    public Vector3 Current;
    public float[] Height = new float[1];
    public Vector3[] Moves = new Vector3[1];
    private Vector2[] _shift = new Vector2[1];
    private bool _known;

    /// <summary>Forgets where the waves had carried the water: the next Read finds it anew.</summary>
    public void Leave() => _known = false;

    /// <summary>Lays the grid over [param hull], its centre of mass at [param centre], turned as [param turn] in the water frame: [param most]
    /// points at most along a side, a metre apart at least.</summary>
    public void Lay(FloatHull hull, Vector3 centre, Quaternion turn, int most)
    {
        Vector3 middle = Vector3.Transform((hull.Low + hull.High) * 0.5f - centre, turn), half = (hull.High - hull.Low) * 0.5f;
        Vector3 x = Vector3.Abs(Vector3.Transform(Vector3.UnitX, turn)) * half.X, y = Vector3.Abs(Vector3.Transform(Vector3.UnitY, turn)) * half.Y,
                z = Vector3.Abs(Vector3.Transform(Vector3.UnitZ, turn)) * half.Z, all = x + y + z;
        Step = MathF.Max(MathF.Max(all.X, all.Z) * 2f / (most - 1), 1f);
        Nx = Math.Max((int)MathF.Ceiling(2f * all.X / Step - 0.05f), 1) + 1;
        Nz = Math.Max((int)MathF.Ceiling(2f * all.Z / Step - 0.05f), 1) + 1;
        if (Nx * Nz != Height.Length)
        {
            Height = new float[Nx * Nz];
            Moves = new Vector3[Nx * Nz];
            _shift = new Vector2[Nx * Nz];
            _known = false;
        }
        X0 = middle.X - Step * (Nx - 1) * 0.5f;
        Z0 = middle.Z - Step * (Nz - 1) * 0.5f;
    }

    /// <summary>Reads the heights: the waves of [param look] (aimed at the centre of mass; null: none), on a mean level [param down] m over the
    /// centre of mass, falling by [param fall] m a metre along X and Z.</summary>
    public void Read(SeaSwell.Look look, float down, Vector2 fall)
    {
        for (int i = 0; i < Height.Length; i++)
        {
            float x = X0 + i % Nx * Step, z = Z0 + i / Nx * Step, h = 0f;
            Moves[i] = Vector3.Zero;
            if (look != null)
            {
                h = look.At(x, z, ref _shift[i], out Moves[i], _known ? 1 : 5);
            }
            Height[i] = h + down - fall.X * x - fall.Y * z;
        }
        _known = look != null;
    }

    /// <summary>How deep the point [param p] is under the surface (m, under zero over it) [param late] s after the heights were read, how the
    /// water moves there, and the waves' slope felt there.</summary>
    public float Deep(Vector3 p, float late, out Vector3 moves, out Vector2 slope)
    {
        float deep = At(p.X, p.Z, out moves, out slope);
        deep += moves.Y * late - p.Y;
        float u = Fade * MathF.Max(deep, 0f), left = 1f / (1f + u + 0.5f * u * u);
        slope *= left;
        moves = moves * left + Current;
        return deep;
    }

    private float At(float x, float z, out Vector3 moves, out Vector2 slope)
    {
        float u = Nx > 1 ? Math.Clamp((x - X0) / Step, 0f, Nx - 1.001f) : 0f, v = Nz > 1 ? Math.Clamp((z - Z0) / Step, 0f, Nz - 1.001f) : 0f;
        int i = (int)u, j = (int)v, a = i + Nx * j, r = Nx > 1 ? 1 : 0, d = Nz > 1 ? Nx : 0;
        u -= i;
        v -= j;
        float h0 = Height[a] + (Height[a + r] - Height[a]) * u, h1 = Height[a + d] + (Height[a + d + r] - Height[a + d]) * u;
        moves = Vector3.Lerp(Vector3.Lerp(Moves[a], Moves[a + r], u), Vector3.Lerp(Moves[a + d], Moves[a + d + r], u), v);
        slope = new Vector2(((Height[a + r] - Height[a]) * (1f - v) + (Height[a + d + r] - Height[a + d]) * v) / Step, (h1 - h0) / Step);
        return h0 + (h1 - h0) * v;
    }
}
