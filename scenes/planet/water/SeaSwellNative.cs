using System;
using Godot;

/// <summary>The game's hold on a SeaSwell: a sea state from the shader's own arrays, and its height at a point.</summary>
public partial class SeaSwellNative : RefCounted
{
    public readonly SeaSwell Sea = new();
    private readonly SeaSwell.Look _look = new();

    public long GetSchema() => 1;

    /// <summary>The [param count] displaced waves of the shader's arrays (sea_waves.gdshaderinc, sea_gw_*).</summary>
    public void Set(Vector4[] nf, Vector4[] aq, Vector4[] s1, Vector4[] s2, long count)
    {
        int c = (int)Math.Min(count, nf.Length);
        var n = new double[9 * c];
        var hz = new double[3 * c];
        var phase = new double[c];
        var high = new float[c];
        var chop = new float[c];
        for (int i = 0; i < c; i++)
        {
            for (int j = 0; j < 3; j++)
            {
                Vector4 w = j == 0 ? nf[i] : j == 1 ? s1[i] : s2[i];
                n[9 * i + 3 * j] = w.X;
                n[9 * i + 3 * j + 1] = w.Y;
                n[9 * i + 3 * j + 2] = w.Z;
                hz[3 * i + j] = w.W;
            }
            high[i] = (float)aq[i].X;
            chop[i] = (float)aq[i].Y;
            phase[i] = aq[i].Z;
        }
        Sea.Set(c, n, hz, phase, high, chop);
    }

    /// <summary>The frequencies (Hz) of the waves, for SeaShore.factor to say what the depth leaves of each.</summary>
    public float[] Frequencies()
    {
        var o = new float[Sea.Count];
        for (int i = 0; i < o.Length; i++)
        {
            o[i] = (float)Sea.Hz[3 * i];
        }
        return o;
    }

    /// <summary>1 / m at which the waves' motion dies out with the depth.</summary>
    public double Dies() => Sea.Fade;

    /// <summary>The water's height (m over the sea's level) at [param p] (planet frame) at [param t] s and how it moves there (m/s, planet
    /// frame): [height, x, y, z]. [param keep] as SeaSwell.Look.Aim.</summary>
    public Vector4 At(Vector3 p, double t, float[] keep)
    {
        Vector3 up = p.Normalized(), along = up.Cross(Mathf.Abs(up.Y) < 0.9 ? Vector3.Up : Vector3.Right).Normalized(), across = along.Cross(up);
        _look.Aim(Sea, p.X, p.Y, p.Z, t, FloatNative.F(along), FloatNative.F(across), keep.Length == 0 ? null : keep);
        System.Numerics.Vector2 shift = default;
        float h = _look.At(0f, 0f, ref shift, out System.Numerics.Vector3 v, 5);
        Vector3 moves = along * v.X + up * v.Y + across * v.Z;
        return new Vector4(h, moves.X, moves.Y, moves.Z);
    }
}
