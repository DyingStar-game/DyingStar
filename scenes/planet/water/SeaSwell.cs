using System;
using System.Numerics;
using System.Runtime.Intrinsics;

/// <summary>
/// The sea's waves as they are drawn (sea_waves.gdshaderinc, sea_gerstner: the displaced ones), for what floats on them: a sea state
/// (SeaWaves.gerstner_uniforms, or SeaStateFade's while one gives way to the next), and Look, that reads it round one point, tick after
/// tick. The twin of SeaWaves.gerstner_displacement, thirty times faster.
/// </summary>
public sealed class SeaSwell
{
    public const double WRAP = 8192.0, LOOP_S = 256.0;
    /// <summary>How far the crests sway, and where in its turn each of the two waves that sway them starts (SeaWaves.WAVER_RAD, WAVER_PHASE).</summary>
    private const float WAVER = 1.1f;
    private static readonly double[] WaverPhase = {17.0, 29.0};
    private const float TURN = 2f * MathF.PI;

    /// <summary>The waves: lattice vector and frequency (Hz); height, chop and phase; the two that sway it; the share of it the depth here
    /// leaves (1 at sea). Every machine must be given the same.</summary>
    public int Count;
    public double[] N = Array.Empty<double>(), Hz = Array.Empty<double>(), Phase = Array.Empty<double>();
    public float[] High = Array.Empty<float>(), Chop = Array.Empty<float>();
    /// <summary>1 / m at which the waves' own motion dies out with the depth: that of the wave that carries the most.</summary>
    public float Fade;

    /// <summary>[param n]: x, y, z of each lattice vector, its own then its two swaying ones'; [param hz], as many.</summary>
    public void Set(int count, double[] n, double[] hz, double[] phase, float[] high, float[] chop)
    {
        (Count, N, Hz, Phase, High, Chop) = (count, n, hz, phase, high, chop);
        double most = 0.0, sum = 0.0;
        for (int i = 0; i < count; i++)
        {
            double k = Math.Sqrt(n[i * 9] * n[i * 9] + n[i * 9 + 1] * n[i * 9 + 1] + n[i * 9 + 2] * n[i * 9 + 2]) * (2.0 * Math.PI / WRAP);
            sum += k * high[i] * high[i];
            most += high[i] * high[i];
        }
        Fade = (float)(sum / Math.Max(most, 1e-9));
    }

    /// <summary>This sea as it is now, for a worker: Set gives new arrays, it never writes in the old ones.</summary>
    public SeaSwell Now() => (SeaSwell)MemberwiseClone();

    /// <summary>The sea read round one point: Aim once a tick, then At for any point near it.</summary>
    public sealed class Look
    {
        /// <summary>The waves are summed eight by eight, whatever the machine.</summary>
        private const int LANES = 8;
        private readonly float[][] _th = new float[3][], _kx = new float[3][], _kz = new float[3][];  // the waves themselves, then what sways them
        private float[] _a = Array.Empty<float>(), _q, _w;
        private int _count;

        /// <summary>[param x], [param y], [param z]: the point (planet frame, m), [param t] s on the shared clock; the water frame's axes along
        /// the surface, in the planet's frame; [param keep]: the share of each wave kept (SeaShore.factor), all of it when null.</summary>
        public void Aim(SeaSwell sea, double x, double y, double z, double t, Vector3 along, Vector3 across, float[] keep)
        {
            _count = (sea.Count + LANES - 1) / LANES * LANES;
            if (_a.Length < _count)
            {
                for (int j = 0; j < 3; j++)
                {
                    (_th[j], _kx[j], _kz[j]) = (new float[_count], new float[_count], new float[_count]);
                }
                (_a, _q, _w) = (new float[_count], new float[_count], new float[_count]);
            }
            Array.Clear(_a, sea.Count, _count - sea.Count);  // the last eight are filled up with waves of no height
            Array.Clear(_q, sea.Count, _count - sea.Count);
            double wrapped = t - Math.Floor(t / LOOP_S) * LOOP_S;
            for (int i = 0; i < sea.Count; i++)
            {
                for (int j = 0; j < 3; j++)
                {
                    int m = 9 * i + 3 * j, o = 3 * i + j;
                    double turns = Whole(sea.N[m] * (x / WRAP)) + Whole(sea.N[m + 1] * (y / WRAP)) + Whole(sea.N[m + 2] * (z / WRAP))
                            - sea.Hz[o] * wrapped + sea.Phase[i] * (j == 0 ? 1.0 : WaverPhase[j - 1]);
                    _th[j][i] = (float)(Whole(turns) * 2.0 * Math.PI);
                    var n = new Vector3((float)sea.N[m], (float)sea.N[m + 1], (float)sea.N[m + 2]) * (TURN / (float)WRAP);
                    _kx[j][i] = Vector3.Dot(n, along);
                    _kz[j][i] = Vector3.Dot(n, across);
                }
                float left = keep != null && i < keep.Length ? keep[i] : 1f;
                _a[i] = sea.High[i] * left;
                _q[i] = sea.Chop[i] * left;
                _w[i] = TURN * (float)sea.Hz[3 * i];
            }
        }

        private static double Whole(double turns) => turns - Math.Floor(turns);

        /// <summary>The water's height (m over its mean level) [param u] m along and [param v] m across from the point, and how it moves there (m/s: X
        /// along, Y up, Z across). [param shift]: how far the waves have carried the water found there, kept from a tick to the next: it is what
        /// makes one round enough; [param rounds] at first.</summary>
        public float At(float u, float v, ref Vector2 shift, out Vector3 moves, int rounds)
        {
            float high = 0f;
            moves = Vector3.Zero;
            for (int r = 0; r < rounds; r++)
            {
                Vector256<float> x = Vector256.Create(u - shift.X), z = Vector256.Create(v - shift.Y);
                Vector256<float> up = default, dx = default, dz = default, vx = default, vy = default, vz = default;
                for (int i = 0; i < _count; i += LANES)
                {
                    Vector256<float> kx = Eight(_kx[0], i), kz = Eight(_kz[0], i), th = Eight(_th[0], i) + kx * x + kz * z;
                    for (int j = 1; j < 3; j++)
                    {
                        Vector256<float> sx = Eight(_kx[j], i), sz = Eight(_kz[j], i);
                        (Vector256<float> se, Vector256<float> ce) = Vector256.SinCos(Eight(_th[j], i) + sx * x + sz * z);
                        th += WAVER * se;
                        kx += sx * (WAVER * ce);
                        kz += sz * (WAVER * ce);
                    }
                    (Vector256<float> s, Vector256<float> c) = Vector256.SinCos(th);
                    Vector256<float> one = Vector256<float>.One / Vector256.Max(Vector256.Sqrt(kx * kx + kz * kz), Vector256.Create(1e-9f));
                    Vector256<float> a = Eight(_a, i), w = Eight(_w, i), qs = one * Eight(_q, i) * s, qc = one * Eight(_q, i) * w * c;
                    up += a * c;
                    dx -= kx * qs;
                    dz -= kz * qs;
                    vy += a * w * s;
                    vx += kx * qc;
                    vz += kz * qc;
                }
                high = Vector256.Sum(up);
                shift = new Vector2(Vector256.Sum(dx), Vector256.Sum(dz));
                moves = new Vector3(Vector256.Sum(vx), Vector256.Sum(vy), Vector256.Sum(vz));
            }
            return high;
        }

        private static Vector256<float> Eight(float[] of, int from) => Vector256.LoadUnsafe(ref of[from]);
    }
}
