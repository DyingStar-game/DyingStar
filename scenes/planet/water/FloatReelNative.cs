using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Godot;
using V3 = System.Numerics.Vector3;

/// <summary>
/// The game's hold on a FloatReel (NovaCrashSea): worked out on a worker while the ship is still far off, then only read: where the ship and
/// its engines are, how hard the water hits them, and the foam they leave. Times are the reel's own (s), places in its frame: on the sea's mean
/// level where the ship is to touch, Y up, -Z ahead.
/// </summary>
public partial class FloatReelNative : RefCounted
{
    private readonly FloatReel _reel = new();
    private readonly SeaSwell.Look _look = new();
    private Task _work;
    private float[] _foam = Array.Empty<float>();
    private int _wide, _long;
    private Vector2 _corner;
    private float _step = 1f;

    public long GetSchema() => 1;

    /// <summary>Works it out: the hulls by their names (FloatNative.Make): whole, front, engines; [param frame], the reel's in the planet's;
    /// [param sea], its waves (null: flat) and the share of each the depth leaves; [param clock], the shared clock when it begins; [param bed], the
    /// bottom under the level, a height every [param metres] m ahead from [param from] on; [param at], the ship when it begins, at [param v] m/s,
    /// [param seconds] long.</summary>
    public void Start(string[] hulls, Transform3D frame, SeaSwellNative sea, float[] keep, double clock, float[] bed, double from, double metres,
            Transform3D at, Vector3 v, double gravity, double seconds)
    {
        Task<FloatHull>[] made = hulls.Select(FloatNative.Of).ToArray();
        _reel.Sea = sea == null || sea.Sea.Count == 0 || keep.Length == 0 ? null : sea.Sea.Now();
        (_reel.X, _reel.Y, _reel.Z) = (frame.Origin.X, frame.Origin.Y, frame.Origin.Z);
        (_reel.AxisX, _reel.AxisY, _reel.AxisZ) = (FloatNative.F(frame.Basis.X), FloatNative.F(frame.Basis.Y), FloatNative.F(frame.Basis.Z));
        (_reel.Keep, _reel.Clock, _reel.Bed, _reel.From, _reel.Metres) = (keep, clock, bed, (float)from, (float)metres);
        (_reel.Radius, _reel.Gravity) = (frame.Origin.Length(), (float)gravity);
        Quaternion q = at.Basis.GetRotationQuaternion();
        var turn = new System.Numerics.Quaternion((float)q.X, (float)q.Y, (float)q.Z, (float)q.W);
        _work = Task.Run(async () =>
        {
            FloatHull[] h = await Task.WhenAll(made);
            (_reel.Whole, _reel.Front, _reel.Engines) = (h[0], h[1], h[2]);
            _reel.Run((float)seconds, FloatNative.F(at.Origin), turn, FloatNative.F(v), V3.Zero);
            Whiten();
        });
    }

    public bool IsDone()
    {
        if (_work is {IsFaulted: true})
        {
            GD.PushError(_work.Exception.InnerException);
            _work = null;
        }
        return _work is {IsCompletedSuccessfully: true};
    }

    /// <summary>When its engines break away (s), -1 when they hold.</summary>
    public double Breaks() => _reel.Breaks < 0 ? -1.0 : (double)_reel.Breaks / FloatReel.TICKS;

    /// <summary>[the hardest pull on the engines' joints (N), plates torn].</summary>
    public Vector2 Said() => new(_reel.Pulled, _reel.Plates);

    private (FloatReel.Shot, FloatReel.Shot, float) Shots(double t, bool loose)
    {
        List<FloatReel.Shot> film = loose ? _reel.Loose : _reel.Ship;
        double k = Math.Clamp(t * FloatReel.TICKS - 1.0 - (loose ? _reel.Breaks : 0), 0.0, film.Count - 1.0);
        int i = Math.Min((int)k, film.Count - 1), j = Math.Min(i + 1, film.Count - 1);
        // The ship that breaks loses mass at once, not place: nothing to mend between the two shots.
        return (film[i], film[j], (float)(k - i));
    }

    /// <summary>Where the ship's model is at [param t], or ([param loose]) what its engines, still in the model's frame, have become.</summary>
    public Transform3D Place(double t, bool loose)
    {
        (FloatReel.Shot a, FloatReel.Shot b, float k) = Shots(t, loose && _reel.Breaks >= 0 && t * FloatReel.TICKS >= _reel.Breaks);
        var q = System.Numerics.Quaternion.Slerp(a.Turn, b.Turn, k);
        return new Transform3D(new Basis(new Quaternion(q.X, q.Y, q.Z, q.W).Normalized()), FloatNative.G(V3.Lerp(a.At, b.At, k)));
    }

    /// <summary>What the water does to it then: [its speed x, y, z (m/s); the share of it under water; the water aboard (m3); the force of the water
    /// (N); where x, y, z; the hardest pressure (Pa)].</summary>
    public float[] Told(double t, bool loose)
    {
        FloatReel.Shot s = Shots(t, loose).Item1;
        return new[] {s.V.X, s.V.Y, s.V.Z, s.Under, s.Aboard, s.Blow.Length(), s.BlowAt.X, s.BlowAt.Y, s.BlowAt.Z, s.Pressed};
    }

    /// <summary>The [param most] hardest slams, [param apart] s apart at least: their times, in order (the engines': from their break on).</summary>
    public double[] Slams(long most, double apart, bool loose)
    {
        List<FloatReel.Shot> film = loose ? _reel.Loose : _reel.Ship;
        var out_ = new List<double>();
        foreach (int i in Enumerable.Range(0, film.Count).OrderByDescending(i => film[i].Blow.LengthSquared()))
        {
            double t = (double)(i + 1 + (loose ? _reel.Breaks : 0)) / FloatReel.TICKS;
            if (out_.Count >= most || film[i].Blow.Length() < 1e6f)
            {
                break;
            }
            if (out_.All(o => Math.Abs(o - t) >= apart))
            {
                out_.Add(t);
            }
        }
        out_.Sort();
        return out_.ToArray();
    }

    /// <summary>The water's height at each of [param at] (x, z), in the reel's frame.</summary>
    public float[] Level(double t, Vector2[] at)
    {
        var o = new float[at.Length];
        if (_reel.Sea != null)
        {
            _look.Aim(_reel.Sea, _reel.X, _reel.Y, _reel.Z, _reel.Clock + t, _reel.AxisX, _reel.AxisZ, _reel.Keep);
        }
        for (int i = 0; i < at.Length; i++)
        {
            System.Numerics.Vector2 shift = default;
            float x = (float)at[i].X, z = (float)at[i].Y;
            o[i] = (_reel.Sea != null ? _look.At(x, z, ref shift, out _, 5) : 0f) - (float)((x * x + z * z) / (2.0 * _reel.Radius));
        }
        return o;
    }

    // --- the foam --------------------------------------------------------------------------------------------------------------------

    /// <summary>The foam it leaves on the sea, as a picture: when it is born (s) and how thick (0..1), on Box.</summary>
    public Image Foam() => Image.CreateFromData(_wide, _long, false, Image.Format.Rgf, System.Runtime.InteropServices.MemoryMarshal.AsBytes(_foam.AsSpan()).ToArray());

    /// <summary>Where Foam lies: its corner (x, z) and its size (m).</summary>
    public Rect2 Box() => new(_corner, new Vector2(_wide, _long) * _step);

    /// <summary>What the water it throws up covers as it falls back: a round of foam for each blow, born later the farther from it.</summary>
    private void Whiten()
    {
        var rounds = new List<(float T, V3 At, float Wide, float Thick)>();
        for (int film = 0; film < 2; film++)
        {
            List<FloatReel.Shot> shots = film == 0 ? _reel.Ship : _reel.Loose;
            for (int i = 0; i < shots.Count; i += 3)
            {
                FloatReel.Shot s = shots[i];
                float t = (i + 1f + (film == 1 ? _reel.Breaks : 0)) / FloatReel.TICKS, hit = 0f;
                for (int k = i; k < Math.Min(i + 3, shots.Count); k++)
                {
                    hit = MathF.Max(hit, shots[k].Blow.Length());
                }
                float speed = s.V.Length();
                if (hit > 3e5f && speed > 3f)
                {
                    float wide = 5f + 13f * MathF.Sqrt(MathF.Min(hit / 1.5e7f, 1f)) + 0.06f * speed;
                    rounds.Add((t, s.BlowAt, wide, Math.Clamp(0.45f + 0.55f * hit / 5e6f, 0f, 1f)));
                }
                else if (s.Under > 0.005f && i % 30 == 0)
                {
                    // Afloat, it breaks the waves against its sides.
                    V3 middle = s.At + V3.Transform(new V3(0f, 0f, film == 0 ? -5f : 21f), s.Turn);
                    rounds.Add((t, middle, 9f + 0.4f * speed, 0.28f + 0.03f * MathF.Min(speed, 10f)));
                }
            }
        }
        if (rounds.Count == 0)
        {
            return;
        }
        Vector2 low = new(1e9f, 1e9f), high = -low;
        foreach (var r in rounds)
        {
            var at = new Vector2(r.At.X, r.At.Z);
            low = low.Min(at - Vector2.One * r.Wide * 1.7f);
            high = high.Max(at + Vector2.One * r.Wide * 1.7f);
        }
        _step = MathF.Max(1f, (float)Math.Max(high.X - low.X, high.Y - low.Y) / 1024f);
        (_corner, _wide, _long) = (low, (int)Math.Ceiling((high.X - low.X) / _step), (int)Math.Ceiling((high.Y - low.Y) / _step));
        _foam = new float[_wide * _long * 2];
        rounds.Sort((a, b) => a.T.CompareTo(b.T));
        foreach (var r in rounds)
        {
            float cx = (float)((r.At.X - _corner.X) / _step), cz = (float)((r.At.Z - _corner.Y) / _step), wide = r.Wide / _step, reach = wide * 1.6f;
            for (int j = Math.Max((int)(cz - reach), 0); j <= Math.Min((int)(cz + reach), _long - 1); j++)
            {
                for (int i = Math.Max((int)(cx - reach), 0); i <= Math.Min((int)(cx + reach), _wide - 1); i++)
                {
                    float d = MathF.Sqrt((i - cx) * (i - cx) + (j - cz) * (j - cz)) / wide;
                    if (d > 1.6f)
                    {
                        continue;
                    }
                    int k = 2 * (j * _wide + i);
                    float born = r.T + d * r.Wide / 14f, thick = r.Thick * Math.Clamp(1.25f - 1.25f * d * d, 0f, 1f);
                    float left = _foam[k + 1] * MathF.Exp(-MathF.Max(born - _foam[k], 0f) / 25f);
                    if (thick > left || _foam[k] == 0f)
                    {
                        (_foam[k], _foam[k + 1]) = (born, thick);
                    }
                }
            }
        }
    }
}
