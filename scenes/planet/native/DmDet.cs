using System;

// Pure C# (no Godot type): shared by the game and by the Dying Mountain bench (runtime\dying_mountain_v3).

/// <summary>A Dying Mountain relief as a height above the local ground, in its tangent plane
/// (x east, y north, metres from its centre) — a volcano today, a mountain tomorrow.</summary>
internal interface IDmHeight
{
    double Reach { get; }
    double Height(double x, double y, double spacing);
}

/// <summary>A relief that also tells which broken block a point is on (facet in [0, 1]): what DmMassifLook reads.</summary>
internal interface IDmFacetHeight : IDmHeight
{
    double Height(double x, double y, double spacing, out double facet);
}

/// <summary>A relief whose rock is drawn from another height than the mesh's (DmMassifLook's first number): the
/// height of the point last asked (Height) as dm_massif.gdshader should see it, its foot fading to the plain.</summary>
internal interface IDmLookHeight
{
    double LastLookHeight();
}

/// <summary>Deterministic transcendental functions: polynomials, the same operations in the same order on every machine.</summary>
internal static class DmDet
{
    private const double HalfPi = 1.5707963267948966, Ln2 = 0.6931471805599453;
    private static readonly double[] Two = Powers();

    private static double[] Powers()                      // 2^k, k = -60..2, by exact halvings
    {
        var t = new double[63];
        t[60] = 1.0;
        for (int i = 59; i >= 0; i--) t[i] = t[i + 1] * 0.5;
        t[61] = 2.0; t[62] = 4.0;
        return t;
    }

    public static void SinCos(double x, out double s, out double c)
    {
        double k = Math.Floor(x / HalfPi + 0.5);
        double r = x - k * HalfPi, r2 = r * r;
        double sr = r * (1 + r2 * (-1.0 / 6 + r2 * (1.0 / 120 + r2 * (-1.0 / 5040 + r2 * (1.0 / 362880
                    + r2 * (-1.0 / 39916800 + r2 * (1.0 / 6227020800)))))));
        double cr = 1 + r2 * (-0.5 + r2 * (1.0 / 24 + r2 * (-1.0 / 720 + r2 * (1.0 / 40320 + r2 * (-1.0 / 3628800
                    + r2 * (1.0 / 479001600 + r2 * (-1.0 / 87178291200)))))));
        switch ((int)((long)k & 3))
        {
            case 0: s = sr; c = cr; break;
            case 1: s = cr; c = -sr; break;
            case 2: s = -sr; c = -cr; break;
            default: s = -cr; c = sr; break;
        }
    }

    /// <summary>e^x for x &lt;= 1 (0 below -40).</summary>
    public static double Exp(double x)
    {
        if (x < -40) return 0.0;
        double k = Math.Floor(x / Ln2 + 0.5);
        double r = x - k * Ln2;
        double p = 1 + r * (1 + r * (1.0 / 2 + r * (1.0 / 6 + r * (1.0 / 24 + r * (1.0 / 120 + r * (1.0 / 720
                   + r * (1.0 / 5040 + r * (1.0 / 40320 + r * (1.0 / 362880 + r * (1.0 / 3628800
                   + r * (1.0 / 39916800 + r * (1.0 / 479001600))))))))))));
        return p * Two[(int)k + 60];
    }

    public static double Ln(double x)
    {
        double m = x; int e = 0;
        while (m >= 2) { m *= 0.5; e += 1; }
        while (m < 1) { m *= 2; e -= 1; }
        if (m > 1.4142135623730951) { m *= 0.5; e += 1; }
        double s = (m - 1) / (m + 1), s2 = s * s;
        double series = s * (2 + s2 * (2.0 / 3 + s2 * (2.0 / 5 + s2 * (2.0 / 7 + s2 * (2.0 / 9 + s2 * (2.0 / 11
                        + s2 * (2.0 / 13 + s2 * (2.0 / 15 + s2 * (2.0 / 17 + s2 * (2.0 / 19))))))))));
        return e * Ln2 + series;
    }

    /// <summary>x^e for 0 &lt;= x &lt;= 2, e &gt; 0.</summary>
    public static double Pow(double x, double e)
    {
        if (x < 1e-12) return 0.0;
        if (e == 1.0) return x;
        return Exp(e * Ln(x));
    }

    public static double Smooth(double x) { double t = x < 0 ? 0 : (x > 1 ? 1 : x); return t * t * (3 - 2 * t); }
    public static double Clamp01(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);
}
