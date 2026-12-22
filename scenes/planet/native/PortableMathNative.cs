using System;
using Godot;

/// <summary>
/// CanyonMath and HealpixNative lent to the GDScript (PortableMath, HEALPix): the engine's sin, cos, atan2, asin go to the
/// machine's C library, the UCRT on a Windows client and glibc on a Linux server, whose last bits differ. A chunk's directions
/// come out of them: the ground the client draws was not, to the bit, the one the server collides with.
/// No state: any thread may call it.
/// </summary>
public partial class PortableMathNative : RefCounted
{
    public double Sine(double x) => CanyonMath.Sin(x);
    public double Cosine(double x) => CanyonMath.Cos(x);
    public double Tangent(double x) => CanyonMath.Tan(x);
    public double ArcSine(double x) => CanyonMath.Asin(x);
    public double ArcTangent2(double y, double x) => CanyonMath.Atan2(y, x);
    public double Power(double x, double e) => CanyonMath.Pow(x, e);

    /// <summary>HEALPix.vec2pix_nest.</summary>
    public long PixelOf(long nside, Vector3 dir) => HealpixNative.Vec2PixNest(nside, dir.X, dir.Y, dir.Z);

    /// <summary>HEALPix._vec_to_face_xy.</summary>
    public Vector2 FaceXY(Vector3 dir, int face, long nside)
    {
        HealpixNative.VecToFaceXY(dir.X, dir.Y, dir.Z, face, nside, out double fx, out double fy);
        return new Vector2(fx, fy);
    }

    /// <summary>HEALPix._face_xy_to_vec.</summary>
    public Vector3 DirectionOf(int face, double fx, double fy, long nside) => HealpixNative.FaceXYToVec(face, fx, fy, nside);

    /// <summary>HEALPix.get_pixel_grid, its rows end to end.</summary>
    public Vector3[] Grid(long nside, long ipix, int resolution)
    {
        long npface = nside * nside;
        HealpixNative.Nest2Xy(ipix % npface, out long ix, out long iy);
        int face = (int)(ipix / npface), n = resolution + 1;
        double inv = 1.0 / resolution;
        var o = new Vector3[n * n];
        for (int y = 0; y < n; y++)
            for (int x = 0; x < n; x++)
                o[y * n + x] = HealpixNative.FaceXYToVec(face, ix + x * inv, iy + y * inv, nside);
        return o;
    }
}
