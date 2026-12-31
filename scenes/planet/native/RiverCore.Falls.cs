using System;

/// <summary>Places on a stretch that falls, for the water that falls there (RiverNetNative) and the rock it falls from (RiverFallShape).</summary>
internal sealed partial class RiverCore
{
    /// <summary>A place across a stretch: the axis there and its left, how wide and deep the river is.</summary>
    public struct Across
    {
        public double Ux, Uy, Uz, Tx, Ty, Tz, Sx, Sy, Sz, Hw, Depth, Pres;
    }

    public Across Cross(Reach r, double along)
    {
        int k = Array.BinarySearch(r.Along, along); k = Math.Clamp(k < 0 ? ~k - 1 : k, 0, r.N - 1);
        double t = Math.Clamp((along - r.Along[k]) / (r.Along[k + 1] - r.Along[k]), 0.0, 1.0);
        double M(double[] v) => v[k] + (v[k + 1] - v[k]) * t;
        double x = M(r.X), y = M(r.Y), z = M(r.Z), l = Math.Sqrt(x * x + y * y + z * z);
        var c = new Across { Ux = x / l, Uy = y / l, Uz = z / l, Hw = M(r.Hw), Depth = M(r.Depth), Pres = M(r.Pres) };
        Tangent(r, k + t, out c.Tx, out c.Ty, out c.Tz);
        c.Sx = c.Uy * c.Tz - c.Uz * c.Ty; c.Sy = c.Uz * c.Tx - c.Ux * c.Tz; c.Sz = c.Ux * c.Ty - c.Uy * c.Tx;
        return c;
    }

    /// <summary>The point [param side] half widths left of the axis, on the sphere of the body's radius.</summary>
    public void Place(in Across c, double side, out double x, out double y, out double z)
    {
        double off = side * c.Hw;
        x = c.Ux * Radius + c.Sx * off; y = c.Uy * Radius + c.Sy * off; z = c.Uz * Radius + c.Sz * off;
        double l = Radius / Math.Sqrt(x * x + y * y + z * z); x *= l; y *= l; z *= l;
    }

    /// <summary>Where the falls count [param want] metres along stretch [param r] (RiverCore.Lip), [param side] half widths off its axis.</summary>
    public double Edge(Reach r, double want, double side)
    {
        double a = want;
        for (int it = 0; it < 5; it++)
        {
            var c = Cross(r, a);
            Place(c, side, out double x, out double y, out double z);
            a = Math.Clamp(a + 0.8 * (want - Lip(r, a, Math.Abs(side) * c.Hw, c.Hw, x, y, z)), 0.0, r.Along[r.N]);
        }
        return a;
    }

    public static void Tangent(Reach r, double f, out double x, out double y, out double z)
    {
        double g = Math.Clamp(f - 0.5, 0.0, r.N - 1.0); int k = Math.Min((int)g, Math.Max(r.N - 2, 0)); double t = g - k;
        int b = Math.Min(k + 1, r.N - 1);
        Step(r, k, out double ax, out double ay, out double az); Step(r, b, out double bx, out double by, out double bz);
        x = ax + (bx - ax) * t; y = ay + (by - ay) * t; z = az + (bz - az) * t;
        // Over its first and last step it turns to the direction it shares with the stretch it touches there: no gap between them.
        double[] end = f < 1.0 ? r.Joint0 : f > r.N - 1.0 ? r.Joint1 : null;
        if (end != null)
        {
            double w = 1.0 - (f < 1.0 ? f : r.N - f), q = Math.Sqrt(x * x + y * y + z * z);
            x = x / q * (1.0 - w) + end[0] * w; y = y / q * (1.0 - w) + end[1] * w; z = z / q * (1.0 - w) + end[2] * w;
        }
        double l = Math.Sqrt(x * x + y * y + z * z); x /= l; y /= l; z /= l;
    }

    public static void Step(Reach r, int k, out double x, out double y, out double z)
    {
        x = r.X[k + 1] - r.X[k]; y = r.Y[k + 1] - r.Y[k]; z = r.Z[k + 1] - r.Z[k];
        double l = Math.Max(Math.Sqrt(x * x + y * y + z * z), 1e-9); x /= l; y /= l; z /= l;
    }
}
