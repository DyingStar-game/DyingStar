using System;

/// <summary>
/// The HEALPix arithmetic the height sampler's hot path needs — the C# twin of
/// the matching functions of scenes/planet/healpix.gd, written in the SAME order
/// on IEEE doubles so every result equals the GDScript one bit for bit.
///
/// Only what the sampler reaches per sample: a direction to its nested pixel,
/// and a direction to its continuous position inside a base face. Nothing here
/// allocates.
///
/// Its angles are CanyonMath's, the same bits on every machine; healpix.gd takes them
/// from here (PortableMath).
/// </summary>
internal static class HealpixNative
{
    private static readonly int[] Jrll = { 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4 };
    private static readonly int[] Jpll = { 1, 3, 5, 7, 0, 2, 4, 6, 1, 3, 5, 7 };
    private const double Tau = Math.PI * 2.0;

    /// <summary>Vector3.normalized() as Godot computes it.</summary>
    public static void Normalize(double x, double y, double z,
        out double nx, out double ny, out double nz)
    {
        double lengthsq = x * x + y * y + z * z;
        if (lengthsq == 0.0)
        {
            nx = 0.0; ny = 0.0; nz = 0.0;
            return;
        }
        double length = Math.Sqrt(lengthsq);
        nx = x / length;
        ny = y / length;
        nz = z / length;
    }

    /// <summary>HEALPix.vec2pix_nest — y is up.</summary>
    public static long Vec2PixNest(long nside, double x, double y, double z)
    {
        Normalize(x, y, z, out double dx, out double dy, out double dz);
        double zz = dy;
        double phi = CanyonMath.Atan2(-dz, dx);
        if (phi < 0.0)
            phi += Tau;
        return Vec2PixNestFromZPhi(nside, zz, phi);
    }

    /// <summary>HEALPix.vec2pix_nest_from_zphi.</summary>
    public static long Vec2PixNestFromZPhi(long nside, double z, double phi)
    {
        double za = Math.Abs(z);
        double tt = phi / (Math.PI * 0.5);
        while (tt < 0.0)
            tt += 4.0;
        while (tt >= 4.0)
            tt -= 4.0;

        long npface = nside * nside;
        long face, ix, iy;

        if (za <= 2.0 / 3.0)
        {
            double temp1 = (double)nside * (0.5 + tt);
            double temp2 = (double)nside * z * 0.75;
            long jp = (long)(temp1 - temp2);
            long jm = (long)(temp1 + temp2);
            long ifp = jp / nside;
            long ifm = jm / nside;
            if (ifp == ifm)
                face = ifp | 4;
            else if (ifp < ifm)
                face = ifp;
            else
                face = ifm + 8;
            ix = jm & (nside - 1);
            iy = nside - (jp & (nside - 1)) - 1;
        }
        else
        {
            double tp = tt - Math.Floor(tt);
            double tmp = (double)nside * Math.Sqrt(3.0 * (1.0 - za));
            long jp = (long)(tp * tmp);
            long jm = (long)((1.0 - tp) * tmp);
            jp = Math.Min(jp, nside - 1);
            jm = Math.Min(jm, nside - 1);
            if (z > 0)
            {
                face = (long)tt;
                if (face >= 4)
                    face = 3;
                ix = nside - jm - 1;
                iy = nside - jp - 1;
            }
            else
            {
                face = (long)tt + 8;
                if (face >= 12)
                    face = 11;
                ix = jp;
                iy = jm;
            }
        }
        return face * npface + Xy2Nest(ix, iy);
    }

    /// <summary>HEALPix._vec_to_face_xy: continuous (fx, fy) of dir within base face [face].</summary>
    public static void VecToFaceXY(double x, double y, double z, int face, long nside,
        out double fx, out double fy)
    {
        Normalize(x, y, z, out double dx, out double dy, out double dz);
        double zz = dy;
        double phi = CanyonMath.Atan2(-dz, dx);
        if (phi < 0.0)
            phi += Tau;

        double ns = (double)nside;
        double za = Math.Abs(zz);
        double jr, kp, scale;
        if (za <= 2.0 / 3.0)
        {
            jr = ns * (2.0 - zz * 1.5);
            scale = ns;
            kp = phi * 4.0 * ns / Math.PI;
        }
        else if (zz > 0.0)
        {
            scale = ns * Math.Sqrt(3.0 * (1.0 - za));
            jr = scale;
            kp = phi * 4.0 * scale / Math.PI;
        }
        else
        {
            scale = ns * Math.Sqrt(3.0 * (1.0 + zz));
            jr = 4.0 * ns - scale;
            kp = phi * 4.0 * scale / Math.PI;
        }

        double kpFace = (double)Jpll[face] * scale;
        if (kp - kpFace > 4.0 * scale)
            kp -= 8.0 * scale;
        else if (kp - kpFace < -4.0 * scale)
            kp += 8.0 * scale;

        double sumFxFy = (double)Jrll[face] * ns - jr;
        double diffFxFy = kp - kpFace;
        fx = (sumFxFy + diffFxFy) * 0.5;
        fy = (sumFxFy - diffFxFy) * 0.5;
    }

    /// <summary>HEALPix._face_xy_to_vec: the unit direction of (fx, fy), in [0, nside], within base face [face].</summary>
    public static Godot.Vector3 FaceXYToVec(int face, double fx, double fy, long nside)
    {
        double ns = (double)nside;
        double jr = (double)Jrll[face] * ns - fx - fy;
        double nr, z, phi;
        if (jr < ns)
        {
            nr = jr;
            z = 1.0 - nr * nr / (3.0 * ns * ns);
            phi = nr > 0.0 ? ((double)Jpll[face] * nr + fx - fy) * Math.PI / (4.0 * nr) : 0.0;
        }
        else if (jr > 3.0 * ns)
        {
            nr = 4.0 * ns - jr;
            z = -1.0 + nr * nr / (3.0 * ns * ns);
            phi = nr > 0.0 ? ((double)Jpll[face] * nr + fx - fy) * Math.PI / (4.0 * nr) : 0.0;
        }
        else
        {
            z = (2.0 * ns - jr) * 2.0 / (3.0 * ns);
            phi = ((double)Jpll[face] * ns + fx - fy) * Math.PI / (4.0 * ns);
        }
        double st = Math.Sqrt(Math.Max(1.0 - z * z, 0.0));
        return new Godot.Vector3(st * CanyonMath.Cos(phi), z, -st * CanyonMath.Sin(phi));
    }

    /// <summary>HEALPix._NB_FACE: the base face one step away, by 4 + sx + 3·sy then by face; −1 none.</summary>
    private static readonly int[,] NbFace =
    {
        { 8, 9, 10, 11, -1, -1, -1, -1, 10, 11, 8, 9 },
        { 5, 6, 7, 4, 8, 9, 10, 11, 9, 10, 11, 8 },
        { -1, -1, -1, -1, 5, 6, 7, 4, -1, -1, -1, -1 },
        { 4, 5, 6, 7, 11, 8, 9, 10, 11, 8, 9, 10 },
        { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 },
        { 1, 2, 3, 0, 0, 1, 2, 3, 5, 6, 7, 4 },
        { -1, -1, -1, -1, 7, 4, 5, 6, -1, -1, -1, -1 },
        { 3, 0, 1, 2, 3, 0, 1, 2, 4, 5, 6, 7 },
        { 2, 3, 0, 1, -1, -1, -1, -1, 0, 1, 2, 3 },
    };

    /// <summary>HEALPix._NB_SWAP: 1 x mirrored, 2 y mirrored, 4 swapped; by row of NbFace then row of faces.</summary>
    private static readonly int[,] NbSwap =
    {
        { 0, 0, 3 }, { 0, 0, 6 }, { 0, 0, 0 }, { 0, 0, 5 }, { 0, 0, 0 }, { 5, 0, 0 }, { 0, 0, 0 }, { 6, 0, 0 }, { 3, 0, 0 },
    };

    /// <summary>HEALPix.neighbor_axis_bits for the pixel (face, ix, iy) at nside, step (dx, dy).</summary>
    public static int NeighbourAxisBits(int face, long ix, long iy, long nside, int dx, int dy)
    {
        int nb = 4;
        long x = ix + dx;
        long y = iy + dy;
        if (x < 0)
            nb -= 1;
        else if (x >= nside)
            nb += 1;
        if (y < 0)
            nb -= 3;
        else if (y >= nside)
            nb += 3;
        if (nb == 4 || NbFace[nb, face] < 0)
            return 0;
        return NbSwap[nb, face >> 2];
    }

    /// <summary>HEALPix.xy2nest: interleave the bits of x (even) and y (odd).</summary>
    public static long Xy2Nest(long x, long y)
    {
        return Spread(x) | (Spread(y) << 1);
    }

    /// <summary>HEALPix.nest2xy.</summary>
    public static void Nest2Xy(long ipixInFace, out long x, out long y)
    {
        x = Compress(ipixInFace);
        y = Compress(ipixInFace >> 1);
    }

    private static long Spread(long v)
    {
        long result = 0;
        for (int bit = 0; bit < 32; bit++)
            result |= ((v >> bit) & 1L) << (2 * bit);
        return result;
    }

    private static long Compress(long v)
    {
        long result = 0;
        for (int bit = 0; bit < 32; bit++)
            result |= ((v >> (2 * bit)) & 1L) << bit;
        return result;
    }
}
