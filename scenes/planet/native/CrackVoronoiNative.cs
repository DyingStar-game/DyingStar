using System;
using Godot;

/// <summary>
/// The corundum crack network in C# — the twin of ArideDesertCorundumPlateauTerrain's
/// _voronoi_gd, _edge_distance and _snap and of CrackNoise's warp and rim, written in the
/// SAME order on IEEE doubles so it returns the GDScript's value bit for bit.
///
/// Why: the Voronoi is the expensive half of every crack query — two 3×3×3 passes, 54
/// lattice hashes — and the rim snap asks it about ten times per vertex near a wall.
///
/// No sine anywhere: the feature points are jittered by MountainNoiseCore's integer hash
/// and the meander and rim noise are its value noise, so every machine computes the same
/// network. One instance per planet network (Configure), read-only afterwards: safe from
/// any thread.
/// </summary>
public partial class CrackVoronoiNative : RefCounted
{
    /// <summary>ArideDesertCorundumPlateauTerrain.CARVE_PITCH.</summary>
    internal const double CarvePitch = 0.35;
    private const int MeanderOctaves = 2;
    private const int RimOctaves = 3;
    private const double SnapProbeM = 0.5;
    private const int SnapIterations = 5;
    private const double SnapReachSlope = 2.0;
    private const double SnapMinGradientSq = 1.0e-4;
    private const double SnapToleranceM = 0.02;

    private long _seed;
    private double _meanderAmp;
    private double _meanderWavelength = 1500.0;
    private double _rimAmp;
    private double _rimWavelength = 400.0;
    private double _finest;

    /// <summary>CrackNoise's fields (already clamped there).</summary>
    public void Configure(long seed, double meanderAmp, double meanderWavelength, double rimAmp,
        double rimWavelength, double finest)
    {
        _seed = seed;
        _meanderAmp = meanderAmp;
        _meanderWavelength = meanderWavelength;
        _rimAmp = rimAmp;
        _rimWavelength = rimWavelength;
        _finest = finest;
    }

    /// <summary>_voronoi_edge_dn(x): nearest edge plane's unit normal in xyz, distance (cells) in w.</summary>
    public Vector4 EdgeDn(Vector3 x)
    {
        double edge = Edge(x.X, x.Y, x.Z, out double ex, out double ey, out double ez);
        return new Vector4(ex, ey, ez, edge);
    }

    /// <summary>_edge_distance(dir, radius, spacing, vtx): the rim distance in metres, before the width.</summary>
    public double EdgeDistance(Vector3 dir, double radius, double spacing, double vtxSpacing)
        => EdgeDistanceD(dir.X, dir.Y, dir.Z, radius, spacing, vtxSpacing);

    /// <summary>_snap(dir, radius, spacing, width, vtx, maxMove): the moved direction, and its declared distance.</summary>
    public Vector4 Snap(Vector3 dir, double radius, double spacing, double width, double vtxSpacing,
        double maxMove, double footInset)
    {
        double dx = dir.X, dy = dir.Y, dz = dir.Z;
        double d = EdgeDistanceD(dx, dy, dz, radius, spacing, vtxSpacing);
        if (maxMove <= 0.0)
            return new Vector4(dx, dy, dz, d);
        double half = width * 0.5;
        double target = d >= half ? half : half - footInset;
        double f = d - target;
        if (Math.Abs(f) > maxMove * SnapReachSlope)
            return new Vector4(dx, dy, dz, d);
        double xx = dx, xy = dy, xz = dz;
        double hr = SnapProbeM / radius;
        for (int it = 0; it < SnapIterations; it++)
        {
            // up_ref = UP if |x.y| < 0.99 else RIGHT; t1 = x.cross(up_ref).normalized(); t2 = x.cross(t1)
            double rx, ry, rz;
            if (Math.Abs(xy) < 0.99) { rx = 0.0; ry = 1.0; rz = 0.0; }
            else { rx = 1.0; ry = 0.0; rz = 0.0; }
            Cross(xx, xy, xz, rx, ry, rz, out double c1x, out double c1y, out double c1z);
            Normalize(c1x, c1y, c1z, out double t1x, out double t1y, out double t1z);
            Cross(xx, xy, xz, t1x, t1y, t1z, out double t2x, out double t2y, out double t2z);
            double here = f + target;
            double g1 = (Probe(xx, xy, xz, t1x * hr, t1y * hr, t1z * hr, radius, spacing, vtxSpacing) - here)
                / SnapProbeM;
            double g2 = (Probe(xx, xy, xz, t2x * hr, t2y * hr, t2z * hr, radius, spacing, vtxSpacing) - here)
                / SnapProbeM;
            double gl2 = g1 * g1 + g2 * g2;
            if (gl2 < SnapMinGradientSq)
                return new Vector4(dx, dy, dz, d);
            double step = -f / gl2;
            double sa = step * g1, sb = step * g2;
            double mx = (t1x * sa + t2x * sb) / radius;
            double my = (t1y * sa + t2y * sb) / radius;
            double mz = (t1z * sa + t2z * sb) / radius;
            Normalize(xx + mx, xy + my, xz + mz, out xx, out xy, out xz);
            f = EdgeDistanceD(xx, xy, xz, radius, spacing, vtxSpacing) - target;
            if (Math.Abs(f) <= SnapToleranceM)
                break;
        }
        double ddx = dx - xx, ddy = dy - xy, ddz = dz - xz;
        if (Math.Abs(f) > SnapToleranceM || Math.Sqrt(ddx * ddx + ddy * ddy + ddz * ddz) * radius > maxMove)
            return new Vector4(dx, dy, dz, d);
        return new Vector4(xx, xy, xz, target);
    }

    /// <summary>_edge_distance((x + h).normalized(), …).</summary>
    private double Probe(double xx, double xy, double xz, double hx, double hy, double hz,
        double radius, double spacing, double vtxSpacing)
    {
        Normalize(xx + hx, xy + hy, xz + hz, out double nx, out double ny, out double nz);
        return EdgeDistanceD(nx, ny, nz, radius, spacing, vtxSpacing);
    }

    /// <summary>_edge_distance: the Voronoi at the warped point, less the rim noise.</summary>
    public double EdgeDistanceD(double dx, double dy, double dz, double radius, double spacing, double vtxSpacing)
    {
        double eff = Math.Max(vtxSpacing, _finest);
        // q = dir * radius, then the meander (CrackNoise.warp)
        double qx = dx * radius, qy = dy * radius, qz = dz * radius;
        if (_meanderAmp > 0.0)
        {
            double wx = 0.0, wy = 0.0, wz = 0.0;
            double lam = _meanderWavelength;
            double w = 1.0;
            double norm = 0.0;
            for (int o = 0; o < MeanderOctaves; o++)
            {
                norm += w;
                if (lam >= 2.0 * eff)
                {
                    double s = radius / lam;
                    double sx = dx * s, sy = dy * s, sz = dz * s;
                    long k = _seed * 16 + 5 + o * 3;
                    wx += w * MountainNoiseCore.Snoise(sx, sy, sz, k);
                    wy += w * MountainNoiseCore.Snoise(sx, sy, sz, k + 1);
                    wz += w * MountainNoiseCore.Snoise(sx, sy, sz, k + 2);
                }
                lam *= 0.5;
                w *= 0.5;
            }
            double a = _meanderAmp / norm;
            qx = qx + wx * a;
            qy = qy + wy * a;
            qz = qz + wz * a;
        }
        double d = Edge(qx / spacing, qy / spacing, qz / spacing, out double _, out double _, out double _)
            * spacing;
        return d - Rim(dx, dy, dz, radius, eff);
    }

    /// <summary>Metres from each surface point (verts + offs + centre, body frame) to the nearest wall of the network: over 0
    /// on a block, under 0 in the crack, exactly 0 on the rim and -footInset at the foot where the snap put a vertex.
    /// </summary>
    public float[] RimDistances(Vector3[] verts, float[] offs, Vector3 centre, double radius, double spacing, double width,
        double vtxSpacing, double footInset)
    {
        var w = new float[verts.Length];
        for (int i = 0; i < verts.Length; i++)
        {
            Normalize(centre.X + verts[i].X + offs[3 * i], centre.Y + verts[i].Y + offs[3 * i + 1],
                centre.Z + verts[i].Z + offs[3 * i + 2], out double x, out double y, out double z);
            double d = EdgeDistanceD(x, y, z, radius, spacing, vtxSpacing) - 0.5 * width;
            if (Math.Abs(d) <= SnapToleranceM + 0.004)
                d = 0.0;
            else if (Math.Abs(d + footInset) <= SnapToleranceM + 0.004)
                d = -footInset;
            w[i] = (float)Math.Clamp(d, -1000.0, 1000.0);
        }
        return w;
    }

    /// <summary>CrackNoise.rim.</summary>
    private double Rim(double dx, double dy, double dz, double radius, double eff)
    {
        if (_rimAmp <= 0.0)
            return 0.0;
        double total = 0.0;
        double lam = _rimWavelength;
        double w = 1.0;
        double norm = 0.0;
        for (int o = 0; o < RimOctaves; o++)
        {
            norm += w;
            if (lam >= 2.0 * eff)
            {
                double s = radius / lam;
                total += w * MountainNoiseCore.Snoise(dx * s, dy * s, dz * s, _seed * 16 + 11 + o);
            }
            lam *= 0.5;
            w *= 0.5;
        }
        return _rimAmp * total / norm;
    }

    // The feature points of the 5 x 5 x 5 cells round one, each its place from that cell's corner. A chunk, its canals' walls
    // and its blocks ask for thousands of points of the same cell (4 km wide): hashed again for each, they were most of the time.
    private const int Side = 5, Middle = 3 * (2 + Side * (2 + Side * 2)), Kept = 16;

    private sealed class Cells
    {
        public long Seed, X, Y, Z;
        public readonly double[] At = new double[3 * Side * Side * Side];
    }

    [ThreadStatic] private static Cells[] _kept;

    private double[] Near(long ix, long iy, long iz)
    {
        _kept ??= new Cells[Kept];
        int slot = (int)((ix * 73 + iy * 19 + iz * 7) & (Kept - 1));
        Cells c = _kept[slot];
        if (c != null && c.X == ix && c.Y == iy && c.Z == iz && c.Seed == _seed)
            return c.At;
        c ??= _kept[slot] = new Cells();
        c.X = ix; c.Y = iy; c.Z = iz; c.Seed = _seed;
        long s0 = _seed * 16 + 1, s1 = _seed * 16 + 2, s2 = _seed * 16 + 3;
        int at = 0;
        for (int k = -2; k <= 2; k++)
        {
            for (int j = -2; j <= 2; j++)
            {
                for (int i = -2; i <= 2; i++)
                {
                    c.At[at++] = i + MountainNoiseCore.Cell(ix + i, iy + j, iz + k, s0);
                    c.At[at++] = j + MountainNoiseCore.Cell(ix + i, iy + j, iz + k, s1);
                    c.At[at++] = k + MountainNoiseCore.Cell(ix + i, iy + j, iz + k, s2);
                }
            }
        }
        return c.At;
    }

    /// <summary>_voronoi_gd: the distance in cells, the edge normal out.</summary>
    public double Edge(double xx, double xy, double xz, out double ex, out double ey, out double ez)
    {
        double nx = Math.Floor(xx), ny = Math.Floor(xy), nz = Math.Floor(xz);
        double fx = xx - nx, fy = xy - ny, fz = xz - nz;
        double[] near = Near((long)nx, (long)ny, (long)nz);

        // Pass 1: the closest feature point.
        double mrx = 0.0, mry = 0.0, mrz = 0.0;
        int nearest = Middle;
        double md = 1.0e9;
        for (int k = -1; k < 2; k++)
        {
            for (int j = -1; j < 2; j++)
            {
                for (int i = -1; i < 2; i++)
                {
                    int at = Middle + 3 * (i + Side * (j + Side * k));
                    double rx = near[at] - fx, ry = near[at + 1] - fy, rz = near[at + 2] - fz;
                    double d = rx * rx + ry * ry + rz * rz;
                    if (d < md)
                    {
                        md = d;
                        mrx = rx; mry = ry; mrz = rz;
                        nearest = at;
                    }
                }
            }
        }

        // Pass 2: the distance to the edge between it and each neighbour.
        double edge = 1.0e9;
        ex = 0.0; ey = 0.0; ez = 0.0;
        for (int k = -1; k < 2; k++)
        {
            for (int j = -1; j < 2; j++)
            {
                for (int i = -1; i < 2; i++)
                {
                    int at = nearest + 3 * (i + Side * (j + Side * k));
                    double rx = near[at] - fx, ry = near[at + 1] - fy, rz = near[at + 2] - fz;
                    double dx = rx - mrx, dy = ry - mry, dz = rz - mrz, l2 = dx * dx + dy * dy + dz * dz;
                    if (l2 > 1.0e-5)
                    {
                        // Further than the edge already found by more than the last bits below could make up: no root to take.
                        double far = 0.5 * ((mrx + rx) * dx + (mry + ry) * dy + (mrz + rz) * dz);
                        if (far > 0.0 && edge > 0.0 && far * far > edge * edge * l2 * (1.0 + 1.0e-9))
                            continue;
                        Normalize(dx, dy, dz, out double ndx, out double ndy, out double ndz);
                        double e = (0.5 * (mrx + rx)) * ndx + (0.5 * (mry + ry)) * ndy
                            + (0.5 * (mrz + rz)) * ndz;
                        if (e < edge)
                        {
                            edge = e;
                            ex = ndx; ey = ndy; ez = ndz;
                        }
                    }
                }
            }
        }
        return edge;
    }

    /// <summary>Vector3.cross as Godot computes it.</summary>
    private static void Cross(double ax, double ay, double az, double bx, double by, double bz,
        out double cx, out double cy, out double cz)
    {
        cx = ay * bz - az * by;
        cy = az * bx - ax * bz;
        cz = ax * by - ay * bx;
    }

    /// <summary>Vector3.normalized() as Godot computes it.</summary>
    private static void Normalize(double x, double y, double z, out double nx, out double ny, out double nz)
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
}
