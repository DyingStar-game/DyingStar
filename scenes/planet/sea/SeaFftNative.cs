using System;
using System.Threading.Tasks;
using Godot;

/// <summary>
/// The FFT ocean of the level sea (ocean step 3, docs/SEA.md, Waves), CPU half: the directional
/// spectrum (JONSWAP, Donelan-Banner spreading, as SeaWaves.gd for the Gerstner waves) of each cascade, its
/// initial amplitudes h0 for the GPU simulation (W3, SeaGpuFft), and the baked looping frames of W2: per cascade
/// and frame two RGBA half-float images, (Dx, Dz, h, dDx/dz) and (dh/dx, dh/dz, dDx/dx, dDz/dz), along the
/// anchor's tangent basis b1 (downwind), b2. A cascade's tile maps planet-local wrapped positions p by
/// uv = (p.m1, p.m2) / 8192 with integer m1, m2 (SeaWaves.cascade_lattice): mode (a, b) has the wave vector
/// 2 pi (a m1 + b m2) / 8192, made tangent at the anchor, and its frequency and energy come from THAT vector.
/// Frequencies are multiples of 2 pi / loop (the cascade's loop for W2, SeaWaves.LOOP_S for W3).
/// The baked frames stay here too, for <see cref="HeightAt"/>: the water's height at a point, as the GPU samples it.
/// </summary>
public partial class SeaFftNative : RefCounted
{
    private const double Wrap = 8192.0;
    private const double G = 9.81;
    private const int Cascades = 4;

    private double _wind = 7.0, _fetch = 200000.0, _chop = 0.8, _omegaP = 1.0, _alpha = 0.0081;
    private int _seed = 1;
    private Vector3 _b1 = Vector3.Right, _b2 = Vector3.Forward, _up = Vector3.Up;
    private readonly Vector3[] _m1 = new Vector3[Cascades], _m2 = new Vector3[Cascades];
    private readonly double[] _kLo = new double[Cascades], _kHi = new double[Cascades], _loop = new double[Cascades];
    private int _size, _frames;
    // Baked frames: [cascade][frame] -> 8 floats a texel (disp RGBA, deriv RGBA).
    private float[][][] _baked = Array.Empty<float[][]>();
    private double[] _bandVar = new double[Cascades * 2], _hs = new double[Cascades], _kept = new double[Cascades * 4];
    private double _foamJacobian = -1.0;

    public long GetSchema() => 1;

    /// <summary>The sea state and the cascades: m = 6 doubles a cascade (m1, m2), bands = 3 a cascade (k_lo, k_hi,
    /// loop s); b1, b2 the anchor's tangent basis, up its radial.</summary>
    public void Configure(double wind, double fetch, double chop, double omegaP, double alpha, long seed,
        Vector3 b1, Vector3 b2, Vector3 up, double[] m, double[] bands)
    {
        _wind = wind; _fetch = fetch; _chop = chop; _omegaP = omegaP; _alpha = alpha; _seed = (int)seed;
        _b1 = b1; _b2 = b2; _up = up;
        for (int c = 0; c < Cascades; c++)
        {
            _m1[c] = new Vector3((float)m[c * 6], (float)m[c * 6 + 1], (float)m[c * 6 + 2]);
            _m2[c] = new Vector3((float)m[c * 6 + 3], (float)m[c * 6 + 4], (float)m[c * 6 + 5]);
            _kLo[c] = bands[c * 3]; _kHi[c] = bands[c * 3 + 1]; _loop[c] = bands[c * 3 + 2];
        }
    }

    // --- the spectrum: SeaWaves.gd's twin ------------------------------------------------------------------

    public static double Jonswap(double omega, double omegaP, double alpha)
    {
        if (omega <= 0.0) return 0.0;
        double sigma = omega <= omegaP ? 0.07 : 0.09;
        double r = Math.Exp(-Math.Pow(omega - omegaP, 2.0) / (2.0 * sigma * sigma * omegaP * omegaP));
        return alpha * G * G / Math.Pow(omega, 5.0) * Math.Exp(-1.25 * Math.Pow(omegaP / omega, 4.0)) * Math.Pow(3.3, r);
    }

    public static double SpreadingBeta(double omega, double omegaP)
    {
        double r = omega / omegaP;
        if (r < 0.95) return 2.61 * Math.Pow(r, 1.3);
        if (r < 1.6) return 2.28 * Math.Pow(r, -1.3);
        return Math.Pow(10.0, -0.4 + 0.8393 * Math.Exp(-0.567 * Math.Log(r * r)));
    }

    public static double Spreading(double theta, double omega, double omegaP)
    {
        double beta = SpreadingBeta(omega, omegaP);
        double c = Math.Cosh(beta * theta);
        return beta / (2.0 * Math.Tanh(beta * Math.PI)) / (c * c);
    }

    /// <summary>For GDScript (tests): <see cref="Jonswap"/> and <see cref="Spreading"/> on an instance.</summary>
    public double JonswapOf(double omega, double omegaP, double alpha) => Jonswap(omega, omegaP, alpha);
    public double SpreadingOf(double theta, double omega, double omegaP) => Spreading(theta, omega, omegaP);

    /// <summary>The directional wavenumber spectrum Psi(k) (m^4) at tangent components (kx along b1, kz along b2).</summary>
    public double Psi(double kx, double kz)
    {
        double k = Math.Sqrt(kx * kx + kz * kz);
        if (k <= 1e-9) return 0.0;
        double omega = Math.Sqrt(G * k);
        double dOmegaDk = 0.5 * Math.Sqrt(G / k);
        double theta = Math.Atan2(kz, kx);
        return Jonswap(omega, _omegaP, _alpha) * Spreading(theta, omega, _omegaP) * dOmegaDk / k;
    }

    // Deterministic standard normal pair for (cascade, a, b).
    private (double, double) Gauss(int c, int a, int b)
    {
        uint h = Hash((uint)(_seed * 7919 + c * 104729) ^ Hash((uint)a * 73856093u ^ Hash((uint)b * 19349663u)));
        uint h2 = Hash(h ^ 0x9E3779B9u);
        double u1 = (h + 1.0) / 4294967297.0, u2 = h2 / 4294967296.0;
        double r = Math.Sqrt(-2.0 * Math.Log(u1));
        return (r * Math.Cos(2.0 * Math.PI * u2), r * Math.Sin(2.0 * Math.PI * u2));
    }

    private static uint Hash(uint h)
    {
        h = h * 747796405u + 2891336453u;
        h = ((h >> (int)((h >> 28) + 4u)) ^ h) * 277803737u;
        return (h >> 22) ^ h;
    }

    // Mode (a, b) of cascade c: its tangent wave vector along (b1, b2), and the area of its cell in k-space.
    private (double kx, double kz, double dk) Mode(int c, int a, int b)
    {
        Vector3 k = (_m1[c] * a + _m2[c] * b) * (float)(2.0 * Math.PI / Wrap);
        Vector3 da = _m1[c] * (float)(2.0 * Math.PI / Wrap), db = _m2[c] * (float)(2.0 * Math.PI / Wrap);
        da -= _up * da.Dot(_up); db -= _up * db.Dot(_up);
        double cellArea = da.Cross(db).Length();
        return (k.Dot(_b1), k.Dot(_b2), cellArea);
    }

    private static int Freq(int i, int n) => i < n / 2 ? i : i - n;

    private bool InBand(int c, double k) => k >= _kLo[c] && k < _kHi[c] && k > 0.0;

    /// <summary>Initial amplitudes of every cascade for an N x N tile: per texel h0(k) and conj(h0(-k)) (4 floats),
    /// and in "kvec" (kx, kz, k or 0 outside the band, omega quantised to multiples of 2 pi / loop).
    /// Layout: cascade-major, row (b) major. Also fills the statistics (BandVariance, SignificantHeight, Kept).</summary>
    public Godot.Collections.Dictionary H0(int size, double loop)
    {
        _size = size;
        var h0 = new float[Cascades * size * size * 4];
        var kvec = new float[Cascades * size * size * 4];
        var amp = new double[size * size * 2];
        for (int c = 0; c < Cascades; c++)
        {
            Amplitudes(c, size, amp);
            for (int y = 0; y < size; y++)
            for (int x = 0; x < size; x++)
            {
                int i = y * size + x;
                int j = ((size - y) % size) * size + (size - x) % size;  // the texel of -k
                int o = (c * size * size + i) * 4;
                h0[o] = (float)amp[i * 2]; h0[o + 1] = (float)amp[i * 2 + 1];
                h0[o + 2] = (float)amp[j * 2]; h0[o + 3] = (float)-amp[j * 2 + 1];
                var (kx, kz, _) = Mode(c, Freq(x, size), Freq(y, size));
                double k = Math.Sqrt(kx * kx + kz * kz);
                kvec[o] = (float)kx; kvec[o + 1] = (float)kz;
                kvec[o + 2] = (float)(InBand(c, k) ? k : 0.0); kvec[o + 3] = (float)QuantisedOmega(k, loop);
            }
        }
        Statistics(size);
        return new Godot.Collections.Dictionary { { "h0", h0 }, { "kvec", kvec } };
    }

    private static double QuantisedOmega(double k, double loop)
    {
        double step = 2.0 * Math.PI / loop;
        return Math.Max(Math.Round(Math.Sqrt(G * k) / step), 1.0) * step;
    }

    // h0 of cascade c: 0.5 (xi_r + i xi_i) sqrt(Psi dk), zero outside the cascade's band.
    private void Amplitudes(int c, int size, double[] amp)
    {
        for (int y = 0; y < size; y++)
        for (int x = 0; x < size; x++)
        {
            int a = Freq(x, size), b = Freq(y, size);
            var (kx, kz, dk) = Mode(c, a, b);
            double k = Math.Sqrt(kx * kx + kz * kz);
            int i = (y * size + x) * 2;
            if (!InBand(c, k) || a == -size / 2 || b == -size / 2)
            {
                amp[i] = 0.0; amp[i + 1] = 0.0;
                continue;
            }
            var (g1, g2) = Gauss(c, a, b);
            double s = 0.5 * Math.Sqrt(Psi(kx, kz) * dk);
            amp[i] = g1 * s; amp[i + 1] = g2 * s;
        }
    }

    // Expected slope variance of each band along b1, b2, its significant height, and the share of its slope
    // variance a mip m keeps (modes under the mip's Nyquist), m = 0..3.
    private void Statistics(int size)
    {
        for (int c = 0; c < Cascades; c++)
        {
            double vx = 0, vz = 0, m0 = 0;
            var byMip = new double[4];
            for (int y = 0; y < size; y++)
            for (int x = 0; x < size; x++)
            {
                int a = Freq(x, size), b = Freq(y, size);
                var (kx, kz, dk) = Mode(c, a, b);
                double k = Math.Sqrt(kx * kx + kz * kz);
                if (!InBand(c, k)) continue;
                double e = Psi(kx, kz) * dk;
                m0 += e; vx += e * kx * kx; vz += e * kz * kz;
                int reach = Math.Max(Math.Abs(a), Math.Abs(b));
                for (int mip = 0; mip < 4; mip++)
                    if (reach < (size >> (mip + 1))) byMip[mip] += e * (kx * kx + kz * kz);
            }
            _bandVar[c * 2] = vx; _bandVar[c * 2 + 1] = vz;
            _hs[c] = 4.0 * Math.Sqrt(m0);
            double tot = Math.Max(vx + vz, 1e-30);
            for (int mip = 0; mip < 4; mip++) _kept[c * 4 + mip] = byMip[mip] / tot;
        }
    }

    public double[] BandVariance() => (double[])_bandVar.Clone();
    public double[] SignificantHeight() => (double[])_hs.Clone();
    public double[] Kept() => (double[])_kept.Clone();
    public double FoamJacobian() => _foamJacobian;

    // --- the FFT -------------------------------------------------------------------------------------------

    // In-place radix-2 inverse transform (sum of X_k e^{+2 pi i k n / N}, no 1/N) of n complex values at
    // re[off + s*i], im[off + s*i].
    private static void Ifft(double[] re, double[] im, int off, int stride, int n)
    {
        for (int i = 1, j = 0; i < n; i++)
        {
            int bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) j ^= bit;
            j ^= bit;
            if (i < j)
            {
                int pi = off + i * stride, pj = off + j * stride;
                (re[pi], re[pj]) = (re[pj], re[pi]);
                (im[pi], im[pj]) = (im[pj], im[pi]);
            }
        }
        for (int len = 2; len <= n; len <<= 1)
        {
            double ang = 2.0 * Math.PI / len;
            double wr = Math.Cos(ang), wi = Math.Sin(ang);
            for (int i = 0; i < n; i += len)
            {
                double cr = 1.0, ci = 0.0;
                for (int k = 0; k < len / 2; k++)
                {
                    int p = off + (i + k) * stride, q = off + (i + k + len / 2) * stride;
                    double tr = re[q] * cr - im[q] * ci, ti = re[q] * ci + im[q] * cr;
                    re[q] = re[p] - tr; im[q] = im[p] - ti;
                    re[p] += tr; im[p] += ti;
                    double ncr = cr * wr - ci * wi;
                    ci = cr * wi + ci * wr; cr = ncr;
                }
            }
        }
    }

    private static void Ifft2(double[] re, double[] im, int n)
    {
        for (int y = 0; y < n; y++) Ifft(re, im, y * n, 1, n);
        for (int x = 0; x < n; x++) Ifft(re, im, x, n, n);
    }

    // One frame of cascade c at time t (s): 8 floats a texel.
    private float[] Frame(int c, int size, double[] amp, double t, double loop)
    {
        int n2 = size * size;
        var re = new double[4][]; var im = new double[4][];
        for (int f = 0; f < 4; f++) { re[f] = new double[n2]; im[f] = new double[n2]; }
        for (int y = 0; y < size; y++)
        for (int x = 0; x < size; x++)
        {
            int i = y * size + x;
            int j = ((size - y) % size) * size + (size - x) % size;
            var (kx, kz, _) = Mode(c, Freq(x, size), Freq(y, size));
            double k = Math.Sqrt(kx * kx + kz * kz);
            if (k <= 0.0) continue;
            double w = QuantisedOmega(k, loop) * t;
            double cw = Math.Cos(w), sw = Math.Sin(w);
            // h~ = h0(k) e^{iwt} + conj(h0(-k)) e^{-iwt}
            double ar = amp[i * 2], ai = amp[i * 2 + 1], br = amp[j * 2], bi = -amp[j * 2 + 1];
            double hr = ar * cw - ai * sw + br * cw + bi * sw;
            double hi = ar * sw + ai * cw - br * sw + bi * cw;
            double ux = kx / k, uz = kz / k, l = _chop;
            // Dx = +i ux h l, Dz = +i uz h l (x' = x + D: a cosine crest bunches, like the Gerstner waves'
            // -Q A k sin): c0 = Dx + i Dz
            double dxr = -ux * hi * l, dxi = ux * hr * l, dzr = -uz * hi * l, dzi = uz * hr * l;
            re[0][i] = dxr - dzi; im[0][i] = dxi + dzr;
            // c1 = h + i Dxz, Dxz = d(Dx)/dz = -l kx kz / k h
            double cxz = -l * kx * kz / k;
            re[1][i] = hr - cxz * hi; im[1][i] = hi + cxz * hr;
            // hx = i kx h, hz = i kz h: c2 = hx + i hz
            double hxr = -kx * hi, hxi = kx * hr, hzr = -kz * hi, hzi = kz * hr;
            re[2][i] = hxr - hzi; im[2][i] = hxi + hzr;
            // Dxx = -l kx^2 / k h, Dzz = -l kz^2 / k h: c3 = Dxx + i Dzz
            double cxx = -l * kx * kx / k, czz = -l * kz * kz / k;
            re[3][i] = cxx * hr - czz * hi; im[3][i] = cxx * hi + czz * hr;
        }
        for (int f = 0; f < 4; f++) Ifft2(re[f], im[f], size);
        var o = new float[n2 * 8];
        for (int i = 0; i < n2; i++)
        {
            o[i * 8] = (float)re[0][i]; o[i * 8 + 1] = (float)im[0][i];
            o[i * 8 + 2] = (float)re[1][i]; o[i * 8 + 3] = (float)im[1][i];
            o[i * 8 + 4] = (float)re[2][i]; o[i * 8 + 5] = (float)im[2][i];
            o[i * 8 + 6] = (float)re[3][i]; o[i * 8 + 7] = (float)im[3][i];
        }
        return o;
    }

    /// <summary>One frame of cascade <paramref name="c"/> at time t (s) with frequencies quantised to 2 pi / loop:
    /// 8 floats a texel (disp RGBA then deriv RGBA), the reference the GPU simulation (W3) is checked against.</summary>
    public float[] FrameAt(int c, int size, double t, double loop)
    {
        _size = size;
        var amp = new double[size * size * 2];
        Amplitudes(c, size, amp);
        return Frame(c, size, amp, t, loop);
    }

    /// <summary>Bakes every cascade's loop (W2): <paramref name="frames"/> frames over the cascade's own loop. Returns
    /// {"disp": Array[Image], "deriv": Array[Image]} (RGBAH, cascade-major, then frame), "ms" the time it took, and
    /// fits the foam threshold (FoamJacobian) so the Jacobian folds over Monahan's whitecap coverage.</summary>
    public Godot.Collections.Dictionary Bake(int size, int frames)
    {
        var watch = System.Diagnostics.Stopwatch.StartNew();
        H0(size, 256.0);
        _frames = frames;
        _baked = new float[Cascades][][];
        var amps = new double[Cascades][];
        for (int c = 0; c < Cascades; c++)
        {
            amps[c] = new double[size * size * 2];
            Amplitudes(c, size, amps[c]);
            _baked[c] = new float[frames][];
        }
        Parallel.For(0, Cascades * frames, job =>
        {
            int c = job / frames, f = job % frames;
            _baked[c][f] = Frame(c, size, amps[c], _loop[c] * f / frames, _loop[c]);
        });
        double fftMs = watch.Elapsed.TotalMilliseconds;
        var disp = new Godot.Collections.Array<Image>();
        var deriv = new Godot.Collections.Array<Image>();
        var a = new byte[size * size * 8];
        var b = new byte[size * size * 8];
        for (int c = 0; c < Cascades; c++)
        for (int f = 0; f < frames; f++)
        {
            float[] src = _baked[c][f];
            for (int i = 0; i < size * size; i++)
            {
                for (int ch = 0; ch < 4; ch++)
                {
                    BitConverter.TryWriteBytes(new Span<byte>(a, (i * 4 + ch) * 2, 2), (Half)src[i * 8 + ch]);
                    BitConverter.TryWriteBytes(new Span<byte>(b, (i * 4 + ch) * 2, 2), (Half)src[i * 8 + 4 + ch]);
                }
            }
            // disp = (Dx, Dz, h, Dxz), deriv = (hx, hz, Dxx, Dzz): reorder from (Dx, Dz | h, Dxz | hx, hz | Dxx, Dzz).
            var ia = Image.CreateFromData(size, size, false, Image.Format.Rgbah, a);
            var ib = Image.CreateFromData(size, size, false, Image.Format.Rgbah, b);
            ia.GenerateMipmaps();
            ib.GenerateMipmaps();
            disp.Add(ia);
            deriv.Add(ib);
        }
        FitFoam();
        return new Godot.Collections.Dictionary {
            { "disp", disp }, { "deriv", deriv }, { "fft_ms", fftMs }, { "ms", watch.Elapsed.TotalMilliseconds } };
    }

    // --- sampling, as the GPU does -------------------------------------------------------------------------

    // Bilinear sample (repeat) of channel block [0..7] of a baked frame at tile coordinates uv (texel centres at
    // (i + 0.5) / N, as the GPU's textureLod at mip 0).
    private void SampleFrame(float[] img, double u, double v, double[] o)
    {
        int n = _size;
        double x = u * n - 0.5, y = v * n - 0.5;
        int x0 = (int)Math.Floor(x), y0 = (int)Math.Floor(y);
        double fx = x - x0, fy = y - y0;
        Array.Clear(o);
        for (int dy = 0; dy < 2; dy++)
        for (int dx = 0; dx < 2; dx++)
        {
            int xi = ((x0 + dx) % n + n) % n, yi = ((y0 + dy) % n + n) % n;
            double w = (dx == 1 ? fx : 1 - fx) * (dy == 1 ? fy : 1 - fy);
            int p = (yi * n + xi) * 8;
            for (int ch = 0; ch < 8; ch++) o[ch] += w * img[p + ch];
        }
    }

    // The 8 channels summed over cascades at wrapped position p and time t (W2: frames blended like the shader).
    private void Sample(Vector3 pWrap, double t, double[] sum)
    {
        Array.Clear(sum);
        var a = new double[8]; var b = new double[8];
        for (int c = 0; c < Cascades; c++)
        {
            double u = pWrap.Dot(_m1[c]) / Wrap, v = pWrap.Dot(_m2[c]) / Wrap;
            double f = (t % _loop[c] + _loop[c]) % _loop[c] / _loop[c] * _frames;
            int f0 = (int)Math.Floor(f) % _frames, f1 = (f0 + 1) % _frames;
            double blend = f - Math.Floor(f);
            SampleFrame(_baked[c][f0], u, v, a);
            SampleFrame(_baked[c][f1], u, v, b);
            for (int ch = 0; ch < 8; ch++) sum[ch] += a[ch] + (b[ch] - a[ch]) * blend;
        }
    }

    /// <summary>W2's water height (m over the sea level) at planet-local p and time t (s, the shared clock): the
    /// baked frames sampled as the GPU samples them, the horizontal displacement undone by fixed-point steps.</summary>
    public double HeightAt(Vector3 p, double t, long iterations)
    {
        if (_baked.Length == 0) return 0.0;
        var s = new double[8];
        Vector3 up = p.Normalized();
        Vector3 t1 = (_b1 - up * _b1.Dot(up)).Normalized(), t2 = up.Cross(t1);
        Vector3 x = p;
        for (int it = 0; it <= iterations; it++)
        {
            Sample(WrapOf(x), t, s);
            if (it == iterations) break;
            x = p - (t1 * (float)s[0] + t2 * (float)s[1]);
        }
        return s[2];
    }

    private static Vector3 WrapOf(Vector3 p) =>
        new((float)Mod(p.X, Wrap), (float)Mod(p.Y, Wrap), (float)Mod(p.Z, Wrap));

    private static double Mod(double a, double m) => (a % m + m) % m;

    // The Jacobian's distribution over a tile of the finest-but-one cascade's size, frame 0: the foam threshold is
    // its quantile at the foam's share of the surface: Monahan's whitecap coverage x Koepke's 0.22 / 0.7 (the mean
    // reflectance of whitecaps over the fresh foam's albedo; SeaWaves.foam_coverage is its twin).
    private void FitFoam()
    {
        double cover = Math.Min(3.84e-6 * Math.Pow(Math.Max(_wind, 0.0), 3.41), 1.0) * 0.22 / 0.7;
        if (cover <= 1e-5) { _foamJacobian = -1.0; return; }
        const int samples = 4096;
        var js = new double[samples];
        var s = new double[8];
        var rng = new Random(_seed);
        double span = Wrap / 8.0;
        for (int i = 0; i < samples; i++)
        {
            var p = _b1 * (float)(rng.NextDouble() * span) + _b2 * (float)(rng.NextDouble() * span);
            Sample(WrapOf(p), 0.0, s);
            // jac = (Dxx, Dzz, Dxz) = (s[6], s[7], s[3])
            js[i] = (1.0 + s[6]) * (1.0 + s[7]) - s[3] * s[3];
        }
        Array.Sort(js);
        _foamJacobian = js[Math.Clamp((int)(cover * samples), 0, samples - 1)];
    }

    /// <summary>The foam threshold for the GPU simulation (W3): the same quantile over fresh frames at t = 0, from
    /// h0 of size N (computes them, keeps them for HeightAt).</summary>
    public double FitFoamFor(int size, double loop)
    {
        _size = size; _frames = 1;
        _baked = new float[Cascades][][];
        var amp = new double[size * size * 2];
        for (int c = 0; c < Cascades; c++)
        {
            Amplitudes(c, size, amp);
            _baked[c] = new[] { Frame(c, size, amp, 0.0, loop) };
            _loop[c] = loop;
        }
        FitFoam();
        return _foamJacobian;
    }
}
