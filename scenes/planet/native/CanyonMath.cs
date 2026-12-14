using System;

/// <summary>
/// The transcendental functions of the pack canyons (CanyonPackSetNative, CanyonLines through DetCos), the SAME bits on
/// every machine: Math.Sin / Cos / Tan / Atan / Atan2 / Asin / Pow go to the platform's C library (the UCRT on a Windows
/// client, glibc on a Linux server), whose results may differ in the last bit — and a canyon's ground must be the same
/// where the client draws it and where the server collides with it.
///
/// fdlibm's algorithms (Sun Microsystems, freely distributable: __kernel_sin, __kernel_cos, __ieee754_rem_pio2's medium
/// path, s_atan, e_atan2, e_log, e_exp), written with IEEE double +, -, *, / and Math.Sqrt only (all correctly rounded,
/// RyuJIT contracts no a*b+c into a fused multiply-add), plus integer bit work. Within ~1 ulp of the true value; what
/// matters here is that they are the same everywhere (test/unit/test_pack_canyons_golden.gd pins their bits).
/// Arguments are the canyon's: angles of a few radians, |x| well under 2^19·π/2 for the sines.
/// </summary>
internal static class CanyonMath
{
    private static int Hi(double x) => (int)(BitConverter.DoubleToInt64Bits(x) >> 32);
    private static uint Lo(double x) => (uint)BitConverter.DoubleToInt64Bits(x);

    private static double WithHi(double x, int hi) =>
        BitConverter.Int64BitsToDouble(((long)hi << 32) | Lo(x));

    private static double FromWords(int hi, uint lo) => BitConverter.Int64BitsToDouble(((long)hi << 32) | lo);

    // ── Sine and cosine ─────────────────────────────────────────────────────────────────────────────────────────────

    private const double S1 = -1.66666666666666324348e-01, S2 = 8.33333333332248946124e-03,
        S3 = -1.98412698298579493134e-04, S4 = 2.75573137070700676789e-06, S5 = -2.50507602534068634195e-08,
        S6 = 1.58969099521155010221e-10;

    private const double C1 = 4.16666666666666019037e-02, C2 = -1.38888888888741095749e-03,
        C3 = 2.48015872894767294178e-05, C4 = -2.75573143513906633035e-07, C5 = 2.08757232129817482790e-09,
        C6 = -1.13596475577881948265e-11;

    /// <summary>fdlibm __kernel_sin on [-π/4, π/4], x + y the argument (y its tail), iy = 0 when y is 0.</summary>
    private static double KernelSin(double x, double y, int iy)
    {
        double z = x * x;
        double v = z * x;
        double r = S2 + z * (S3 + z * (S4 + z * (S5 + z * S6)));
        if (iy == 0)
            return x + v * (S1 + z * r);
        return x - ((z * (0.5 * y - v * r) - y) - v * S1);
    }

    /// <summary>fdlibm __kernel_cos on [-π/4, π/4].</summary>
    private static double KernelCos(double x, double y)
    {
        int ix = Hi(x) & 0x7fffffff;
        if (ix < 0x3e400000 && (int)x == 0)
            return 1.0;
        double z = x * x;
        double r = z * (C1 + z * (C2 + z * (C3 + z * (C4 + z * (C5 + z * C6)))));
        if (ix < 0x3FD33333)
            return 1.0 - (0.5 * z - (z * r - x * y));
        double qx = ix > 0x3fe90000 ? 0.28125 : FromWords(ix - 0x00200000, 0);
        double hz = 0.5 * z - qx;
        double a = 1.0 - qx;
        return a - (hz - (z * r - x * y));
    }

    private const double InvPio2 = 6.36619772367581382433e-01, Pio2_1 = 1.57079632673412561417e+00,
        Pio2_1t = 6.07710050650619224932e-11, Pio2_2 = 6.07710050630396597660e-11,
        Pio2_2t = 2.02226624879595063154e-21, Pio2_3 = 2.02226624871116645580e-21,
        Pio2_3t = 8.47842766036889956997e-32;

    /// <summary>x = n·π/2 + (y0 + y1), |y0 + y1| ≤ π/4 (fdlibm __ieee754_rem_pio2, its small and medium paths, the
    /// medium path always checked for a second and third round).</summary>
    private static int RemPio2(double x, out double y0, out double y1)
    {
        int hx = Hi(x);
        int ix = hx & 0x7fffffff;
        if (ix <= 0x3fe921fb)
        {
            y0 = x;
            y1 = 0.0;
            return 0;
        }
        if (ix < 0x4002d97c)
        {
            double z;
            if (hx > 0)
            {
                z = x - Pio2_1;
                if (ix != 0x3ff921fb)
                {
                    y0 = z - Pio2_1t;
                    y1 = (z - y0) - Pio2_1t;
                }
                else
                {
                    z -= Pio2_2;
                    y0 = z - Pio2_2t;
                    y1 = (z - y0) - Pio2_2t;
                }
                return 1;
            }
            z = x + Pio2_1;
            if (ix != 0x3ff921fb)
            {
                y0 = z + Pio2_1t;
                y1 = (z - y0) + Pio2_1t;
            }
            else
            {
                z += Pio2_2;
                y0 = z + Pio2_2t;
                y1 = (z - y0) + Pio2_2t;
            }
            return -1;
        }
        double t = Math.Abs(x);
        int n = (int)(t * InvPio2 + 0.5);
        double fn = n;
        double r = t - fn * Pio2_1;
        double w = fn * Pio2_1t;
        int j = ix >> 20;
        y0 = r - w;
        int i = j - ((Hi(y0) >> 20) & 0x7ff);
        if (i > 16)
        {
            t = r;
            w = fn * Pio2_2;
            r = t - w;
            w = fn * Pio2_2t - ((t - r) - w);
            y0 = r - w;
            i = j - ((Hi(y0) >> 20) & 0x7ff);
            if (i > 49)
            {
                t = r;
                w = fn * Pio2_3;
                r = t - w;
                w = fn * Pio2_3t - ((t - r) - w);
                y0 = r - w;
            }
        }
        y1 = (r - y0) - w;
        if (hx < 0)
        {
            y0 = -y0;
            y1 = -y1;
            return -n;
        }
        return n;
    }

    public static double Sin(double x)
    {
        int ix = Hi(x) & 0x7fffffff;
        if (ix <= 0x3fe921fb)
            return KernelSin(x, 0.0, 0);
        if (ix >= 0x7ff00000)
            return x - x;
        int n = RemPio2(x, out double y0, out double y1);
        switch (n & 3)
        {
            case 0: return KernelSin(y0, y1, 1);
            case 1: return KernelCos(y0, y1);
            case 2: return -KernelSin(y0, y1, 1);
            default: return -KernelCos(y0, y1);
        }
    }

    public static double Cos(double x)
    {
        int ix = Hi(x) & 0x7fffffff;
        if (ix <= 0x3fe921fb)
            return KernelCos(x, 0.0);
        if (ix >= 0x7ff00000)
            return x - x;
        int n = RemPio2(x, out double y0, out double y1);
        switch (n & 3)
        {
            case 0: return KernelCos(y0, y1);
            case 1: return -KernelSin(y0, y1, 1);
            case 2: return -KernelCos(y0, y1);
            default: return KernelSin(y0, y1, 1);
        }
    }

    /// <summary>sin(x) / cos(x) of the functions above.</summary>
    public static double Tan(double x) => Sin(x) / Cos(x);

    // ── Arctangents and arcsine ─────────────────────────────────────────────────────────────────────────────────────

    private static readonly double[] AtanHi =
        { 4.63647609000806093515e-01, 7.85398163397448278999e-01, 9.82793723247329054082e-01, 1.57079632679489655800e+00 };
    private static readonly double[] AtanLo =
        { 2.26987774529616870924e-17, 3.06161699786838301793e-17, 1.39033110312309984516e-17, 6.12323399573676603587e-17 };
    private static readonly double[] AT =
    {
        3.33333333333329318027e-01, -1.99999999998764832476e-01, 1.42857142725034663711e-01,
        -1.11111104054623557880e-01, 9.09088713343650656196e-02, -7.69187620504482999495e-02,
        6.66107313738753120669e-02, -5.83357013379057348645e-02, 4.97687799461593236017e-02,
        -3.65315727442169155270e-02, 1.62858201153657823623e-02,
    };

    /// <summary>fdlibm s_atan.</summary>
    public static double Atan(double x)
    {
        int hx = Hi(x);
        int ix = hx & 0x7fffffff;
        int id;
        if (ix >= 0x44100000)
        {
            if (double.IsNaN(x))
                return x + x;
            return hx > 0 ? AtanHi[3] + AtanLo[3] : -AtanHi[3] - AtanLo[3];
        }
        if (ix < 0x3fdc0000)
        {
            if (ix < 0x3e200000)
                return x;
            id = -1;
        }
        else
        {
            x = Math.Abs(x);
            if (ix < 0x3ff30000)
            {
                if (ix < 0x3fe60000)
                {
                    id = 0;
                    x = (2.0 * x - 1.0) / (2.0 + x);
                }
                else
                {
                    id = 1;
                    x = (x - 1.0) / (x + 1.0);
                }
            }
            else if (ix < 0x40038000)
            {
                id = 2;
                x = (x - 1.5) / (1.0 + 1.5 * x);
            }
            else
            {
                id = 3;
                x = -1.0 / x;
            }
        }
        double z = x * x;
        double w = z * z;
        double s1 = z * (AT[0] + w * (AT[2] + w * (AT[4] + w * (AT[6] + w * (AT[8] + w * AT[10])))));
        double s2 = w * (AT[1] + w * (AT[3] + w * (AT[5] + w * (AT[7] + w * AT[9]))));
        if (id < 0)
            return x - x * (s1 + s2);
        double zz = AtanHi[id] - ((x * (s1 + s2) - AtanLo[id]) - x);
        return hx < 0 ? -zz : zz;
    }

    private const double PiHi = 3.14159265358979311600e+00, PiLo = 1.2246467991473531772E-16,
        PiO2 = 1.57079632679489655800E+00;

    /// <summary>fdlibm e_atan2 for finite arguments.</summary>
    public static double Atan2(double y, double x)
    {
        if (double.IsNaN(x) || double.IsNaN(y))
            return x + y;
        if (x == 1.0)
            return Atan(y);
        int hx = Hi(x), hy = Hi(y);
        int ix = hx & 0x7fffffff, iy = hy & 0x7fffffff;
        int m = ((hy >> 31) & 1) | ((hx >> 30) & 2);
        if (y == 0.0)
        {
            switch (m)
            {
                case 0:
                case 1: return y;
                case 2: return PiHi + PiLo;
                default: return -PiHi - PiLo;
            }
        }
        if (x == 0.0)
            return hy < 0 ? -PiO2 : PiO2;
        int k = (iy - ix) >> 20;
        double z;
        if (k > 60)
            z = PiO2 + 0.5 * PiLo;
        else if (hx < 0 && k < -60)
            z = 0.0;
        else
            z = Atan(Math.Abs(y / x));
        switch (m)
        {
            case 0: return z;
            case 1: return -z;
            case 2: return PiHi - (z - PiLo);
            default: return (z - PiLo) - PiHi;
        }
    }

    /// <summary>arcsine as atan2(x, sqrt((1 - x)(1 + x))), x clamped to [-1, 1].</summary>
    public static double Asin(double x)
    {
        if (x >= 1.0)
            return PiO2;
        if (x <= -1.0)
            return -PiO2;
        return Atan2(x, Math.Sqrt((1.0 - x) * (1.0 + x)));
    }

    // ── Logarithm, exponential, power ───────────────────────────────────────────────────────────────────────────────

    private const double Ln2Hi = 6.93147180369123816490e-01, Ln2Lo = 1.90821492927058770002e-10,
        Two54 = 1.80143985094819840000e+16;
    private const double Lg1 = 6.666666666666735130e-01, Lg2 = 3.999999999940941908e-01,
        Lg3 = 2.857142874366239149e-01, Lg4 = 2.222219843214978396e-01, Lg5 = 1.818357216161805012e-01,
        Lg6 = 1.531383769920937332e-01, Lg7 = 1.479819860511658591e-01;

    /// <summary>fdlibm e_log for x &gt; 0 (NaN below, -∞ at 0).</summary>
    public static double Log(double x)
    {
        int hx = Hi(x);
        uint lx = Lo(x);
        int k = 0;
        if (hx < 0x00100000)
        {
            if (((hx & 0x7fffffff) | (int)lx) == 0)
                return double.NegativeInfinity;
            if (hx < 0)
                return double.NaN;
            k -= 54;
            x *= Two54;
            hx = Hi(x);
        }
        if (hx >= 0x7ff00000)
            return x + x;
        k += (hx >> 20) - 1023;
        hx &= 0x000fffff;
        int i = (hx + 0x95f64) & 0x100000;
        x = WithHi(x, hx | (i ^ 0x3ff00000));
        k += i >> 20;
        double f = x - 1.0;
        double dk;
        if ((0x000fffff & (2 + hx)) < 3)
        {
            if (f == 0.0)
            {
                if (k == 0)
                    return 0.0;
                dk = k;
                return dk * Ln2Hi + dk * Ln2Lo;
            }
            double rr = f * f * (0.5 - 0.33333333333333333 * f);
            if (k == 0)
                return f - rr;
            dk = k;
            return dk * Ln2Hi - ((rr - dk * Ln2Lo) - f);
        }
        double s = f / (2.0 + f);
        dk = k;
        double z = s * s;
        i = hx - 0x6147a;
        double w = z * z;
        int j = 0x6b851 - hx;
        double t1 = w * (Lg2 + w * (Lg4 + w * Lg6));
        double t2 = z * (Lg1 + w * (Lg3 + w * (Lg5 + w * Lg7)));
        i |= j;
        double r = t2 + t1;
        if (i > 0)
        {
            double hfsq = 0.5 * f * f;
            if (k == 0)
                return f - (hfsq - s * (hfsq + r));
            return dk * Ln2Hi - ((hfsq - (s * (hfsq + r) + dk * Ln2Lo)) - f);
        }
        if (k == 0)
            return f - s * (f - r);
        return dk * Ln2Hi - ((s * (f - r) - dk * Ln2Lo) - f);
    }

    private const double OThreshold = 7.09782712893383973096e+02, UThreshold = -7.45133219101941108420e+02,
        InvLn2 = 1.44269504088896338700e+00;
    private const double P1 = 1.66666666666666019037e-01, P2 = -2.77777777770155933842e-03,
        P3 = 6.61375632143793436117e-05, P4 = -1.65339022054652515390e-06, P5 = 4.13813679705723846039e-08;
    private const double TwoM1000 = 9.33263618503218878990e-302;

    /// <summary>fdlibm e_exp.</summary>
    public static double Exp(double x)
    {
        int hx = Hi(x);
        int xsb = (hx >> 31) & 1;
        hx &= 0x7fffffff;
        if (hx >= 0x40862E42)
        {
            if (double.IsNaN(x))
                return x + x;
            if (x > OThreshold)
                return double.PositiveInfinity;
            if (x < UThreshold)
                return 0.0;
        }
        double hi = 0.0, lo = 0.0;
        int k = 0;
        if (hx > 0x3fd62e42)
        {
            if (hx < 0x3FF0A2B2)
            {
                hi = xsb == 0 ? x - Ln2Hi : x + Ln2Hi;
                lo = xsb == 0 ? Ln2Lo : -Ln2Lo;
                k = 1 - xsb - xsb;
            }
            else
            {
                k = (int)(InvLn2 * x + (xsb == 0 ? 0.5 : -0.5));
                double tk = k;
                hi = x - tk * Ln2Hi;
                lo = tk * Ln2Lo;
            }
            x = hi - lo;
        }
        else if (hx < 0x3e300000)
        {
            return 1.0 + x;
        }
        double t = x * x;
        double c = x - t * (P1 + t * (P2 + t * (P3 + t * (P4 + t * P5))));
        if (k == 0)
            return 1.0 - ((x * c) / (c - 2.0) - x);
        double y = 1.0 - ((lo - (x * c) / (2.0 - c)) - hi);
        if (k >= -1021)
            return WithHi(y, Hi(y) + (k << 20));
        return WithHi(y, Hi(y) + ((k + 1000) << 20)) * TwoM1000;
    }

    /// <summary>x^e for x ≥ 0 (0 at 0 for e &gt; 0): the exact products for the exponents that have one (MountainNoiseCore
    /// .PowFast's set and 6), exp(e log x) otherwise.</summary>
    public static double Pow(double x, double e)
    {
        if (e == 1.0) return x;
        if (e == 2.0) return x * x;
        if (e == 3.0) return x * x * x;
        if (e == 1.5) return x * Math.Sqrt(x);
        if (e == 0.5) return Math.Sqrt(x);
        if (e == 6.0)
        {
            double c = x * x * x;
            return c * c;
        }
        if (x <= 0.0)
            return x == 0.0 && e > 0.0 ? 0.0 : (x == 0.0 ? double.PositiveInfinity : double.NaN);
        if (x == 1.0)
            return 1.0;
        return Exp(e * Log(x));
    }
}
