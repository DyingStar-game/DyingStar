using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// GradeRefine.build for a chunk refined for the pack canyons' walls alone (CaveRefine's "pack" records, no road,
/// pad, village, or cave opening in the context), in C#: the same cells, sub-vertices, normals and
/// triangles as the GDScript, bit for bit — it stays the reference and does every other case. The arithmetic
/// follows the GDScript line by line on IEEE doubles: HEALPix._face_xy_to_vec, Godot's Vector3 cross / dot /
/// normalized / lerp written out as the engine computes them, the sampler through SampleBoundary (what
/// PlanetData.sample_height_boundary asks first). The sines and cosines of _face_xy_to_vec are the engine's own:
/// .NET's Math.Sin / Math.Cos differ from them by an ulp now and then (Windows), so the pass runs in two calls —
/// RefinePackPrepare lists the angles, GDScript takes sin() and cos() of them, RefinePackFinish builds the patch.
/// Status 2 (back to GDScript, nothing kept) when a case falls outside that: a coarse vertex the railway rule moved,
/// or a sample this frame cannot answer.
/// </summary>
public partial class TileFrameNative
{
    private const int RefineNone = 0, RefineDone = 1, RefineGdscript = 2;
    private static readonly int[] RfJrll = { 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4 };
    private static readonly int[] RfJpll = { 1, 3, 5, 7, 0, 2, 4, 6, 1, 3, 5, 7 };

    /// <summary>
    /// The patch of GradeRefine.build for pack-wall cells. grid: the (res + 1)² grid directions, row by row;
    /// gridH: the coarse vertices' final heights; band: the railway rule's moved vertices (must be all 0);
    /// skip: cells that stay coarse (may be empty); coarseWorld: where the coarse vertices stand (empty: grid ×
    /// (radius + h)); packSets: the CanyonPackSetNative of the "pack" records; steepTan, k: CaveRefine.pack_steep_tan
    /// and GradeRefine.pack_refine_k; face, baseIx, baseIy: the chunk's HEALPix face and corner; pitch: the grid's
    /// own pitch (m); sampleIpix / sampleNside / spacing: the sampler's (CrackCarve.AUTO). Returns the angles whose
    /// engine sin() and cos() RefinePackFinish needs, in order; RefinePackStatus tells 0 (no cell refined), 1 (go on
    /// with RefinePackFinish) or 2 (hand the chunk back to GDScript).
    /// </summary>
    public double[] RefinePackPrepare(Vector3[] grid, int res, double[] gridH, byte[] band, byte[] skip,
        Vector3[] coarseWorld, GodotObject[] packSets, double steepTan, int k, int face, double baseIx, double baseIy,
        long hpNside, double pitch, double radius, bool outward, long sampleIpix, long sampleNside, double spacing,
        double[] packSamples, double centreTol)
    {
        _rp = null;
        _rpStatus = RefineGdscript;
        var back = Array.Empty<double>();
        int stride = res + 1;
        int nCoarse = stride * stride;
        if (res < 1 || grid == null || grid.Length != nCoarse || gridH == null || gridH.Length != nCoarse
            || band == null || band.Length != nCoarse || k < 1 || packSets == null || packSets.Length == 0)
            return back;
        var sets = new CanyonPackSetNative[packSets.Length];
        for (int i = 0; i < packSets.Length; i++)
        {
            sets[i] = packSets[i] as CanyonPackSetNative;
            if (sets[i] == null)
                return back;
        }
        for (int i = 0; i < nCoarse; i++)
            if (band[i] == 1)
                return back;

        // Corners near a pack wall (CaveRefine.near_pack, one pitch of reach).
        var nearPk = new byte[nCoarse];
        for (int idx = 0; idx < nCoarse; idx++)
        {
            for (int s = 0; s < sets.Length; s++)
            {
                if (sets[s].Near(grid[idx], pitch))
                {
                    nearPk[idx] = 1;
                    break;
                }
            }
        }
        // Cells to refine: a pack wall's steep cells.
        var quads = new byte[res * res];
        bool any = false;
        for (int yi = 0; yi < res; yi++)
        {
            for (int xi = 0; xi < res; xi++)
            {
                int qi = yi * res + xi;
                if (skip != null && skip.Length > 0 && skip[qi] == 1)
                    continue;
                int c00 = yi * stride + xi, c10 = c00 + 1, c01 = c00 + stride, c11 = c01 + 1;
                if (nearPk[c00] == 1 || nearPk[c10] == 1 || nearPk[c01] == 1 || nearPk[c11] == 1)
                {
                    double lo = MinG(MinG(gridH[c00], gridH[c10]), MinG(gridH[c01], gridH[c11]));
                    double hi = MaxG(MaxG(gridH[c00], gridH[c10]), MaxG(gridH[c01], gridH[c11]));
                    if (hi - lo > steepTan * pitch || CentreOff(packSamples, res, qi, gridH, c00, c10, c01, c11, centreTol))
                    {
                        quads[qi] = 1;
                        any = true;
                    }
                }
            }
        }
        if (!any)
        {
            _rpStatus = RefineNone;
            return back;
        }

        double invRes = 1.0 / (double)res;
        double invK = 1.0 / (double)k;
        var coarsePos = new Vector3[nCoarse];
        bool haveWorld = coarseWorld != null && coarseWorld.Length == nCoarse;
        for (int idx = 0; idx < nCoarse; idx++)
            coarsePos[idx] = haveWorld ? coarseWorld[idx] : Mul(grid[idx], radius + gridH[idx]);
        var slide = new Vector3[nCoarse];
        if (haveWorld)
        {
            for (int idx = 0; idx < nCoarse; idx++)
            {
                Vector3 off = Sub(Norm(coarsePos[idx]), grid[idx]);
                if (LenSq(off) * radius * radius > 1e-6)
                    slide[idx] = off;
            }
        }

        _rp = new RefinePlan
        {
            Res = res, Quads = quads, CoarsePos = coarsePos, Slide = slide, K = k, Face = face,
            BaseIx = baseIx, BaseIy = baseIy, HpNside = hpNside, Radius = radius, Outward = outward,
            SampleIpix = sampleIpix, SampleNside = sampleNside, Spacing = spacing, InvRes = invRes, InvK = invK,
        };
        var phis = new List<double>();
        Walk(_rp, phis, null, null, out _);
        _rpStatus = RefineDone;
        return phis.ToArray();
    }

    /// <summary>Stage 6: does the surface at cell qi's centre (PackCellSamples) stand more than tol off the mean of its
    /// corners (a floor edge, a bench, a ravine, a butte the corners do not see)? GradeRefine.pack_centre_off.</summary>
    private static bool CentreOff(double[] samples, int res, int qi, double[] gridH, int c00, int c10, int c01, int c11,
                                  double tol)
    {
        if (samples == null || tol <= 0.0 || samples.Length < res * res)
            return false;
        double hc = samples[qi];
        if (double.IsNaN(hc))
            return false;
        double mean = (((gridH[c00] + gridH[c10]) + gridH[c01]) + gridH[c11]) * 0.25;
        return Math.Abs(hc - mean) > tol;
    }

    /// <summary>
    /// Stage 6 (the canyon meshes' saw-teeth): for a chunk a pack canyon's band reaches, the sampler's height at the
    /// centre of every cell with a corner within its band (CanyonPackSetNative.Near, one pitch of reach), then at the
    /// (res + 1)² corners of those cells: [res * res centres, (res + 1)² corners], NaN elsewhere. The centre is the
    /// normalised sum of the four corner directions (no trigonometry: the same bits everywhere). GradeRefine.pack_flips
    /// picks each such cell's diagonal from them (the one whose midpoint lies nearer the centre: along the break of
    /// slope), the refinement refines the cells whose centre stands off their corners. Empty when unusable (a sample
    /// this frame cannot answer): the chunk is then meshed as before.
    /// </summary>
    public double[] PackCellSamples(Vector3[] grid, int res, GodotObject[] packSets, double pitch, long sampleIpix,
                                    long sampleNside, double spacing)
    {
        int stride = res + 1;
        int nCoarse = stride * stride;
        if (res < 1 || grid == null || grid.Length != nCoarse || packSets == null || packSets.Length == 0)
            return Array.Empty<double>();
        var sets = new CanyonPackSetNative[packSets.Length];
        for (int i = 0; i < packSets.Length; i++)
        {
            sets[i] = packSets[i] as CanyonPackSetNative;
            if (sets[i] == null)
                return Array.Empty<double>();
        }
        var near = new byte[nCoarse];
        for (int idx = 0; idx < nCoarse; idx++)
            for (int s = 0; s < sets.Length; s++)
                if (sets[s].Near(grid[idx], pitch))
                {
                    near[idx] = 1;
                    break;
                }
        var outv = new double[res * res + nCoarse];
        for (int i = 0; i < outv.Length; i++)
            outv[i] = double.NaN;
        for (int yi = 0; yi < res; yi++)
        {
            for (int xi = 0; xi < res; xi++)
            {
                int c00 = yi * stride + xi, c10 = c00 + 1, c01 = c00 + stride, c11 = c01 + 1;
                if (near[c00] == 0 && near[c10] == 0 && near[c01] == 0 && near[c11] == 0)
                    continue;
                Vector3 c = Norm(Add(Add(Add(grid[c00], grid[c10]), grid[c01]), grid[c11]));
                double hc = SampleBoundary(c, sampleIpix, sampleNside, spacing, CracksAuto);
                if (double.IsNaN(hc))
                    return Array.Empty<double>();
                outv[yi * res + xi] = hc;
                foreach (int ci in new[] { c00, c10, c01, c11 })
                {
                    int o = res * res + ci;
                    if (!double.IsNaN(outv[o]))
                        continue;
                    double h = SampleBoundary(grid[ci], sampleIpix, sampleNside, spacing, CracksAuto);
                    if (double.IsNaN(h))
                        return Array.Empty<double>();
                    outv[o] = h;
                }
            }
        }
        return outv;
    }

    /// <summary>What RefinePackPrepare says of its chunk: 0 no cell refined, 1 angles listed, 2 back to GDScript.</summary>
    public int RefinePackStatus() => _rpStatus;

    /// <summary>The patch, from the engine's sin() and cos() of RefinePackPrepare's angles, in their order. Status 1
    /// and GradeRefine's arrays (pos as PackedVector3Array), or status 2.</summary>
    public Godot.Collections.Dictionary RefinePackFinish(double[] sines, double[] cosines)
    {
        var back = new Godot.Collections.Dictionary { { "status", RefineGdscript } };
        var plan = _rp;
        _rp = null;
        if (plan == null || _rpStatus != RefineDone || sines == null || cosines == null || sines.Length != cosines.Length)
            return back;
        var outv = Walk(plan, null, sines, cosines, out bool ok);
        return ok ? outv : back;
    }

    private sealed class RefinePlan
    {
        public Vector3[] CoarsePos, Slide;
        public byte[] Quads;
        public int Res, K, Face;
        public double BaseIx, BaseIy, Radius, Spacing, InvRes, InvK;
        public long HpNside, SampleIpix, SampleNside;
        public bool Outward;
    }

    private RefinePlan _rp;
    private int _rpStatus = RefineGdscript;

    /// <summary>GradeRefine.build's cell loop. phis != null: list the angle of every sub-vertex that is re-sampled,
    /// in the loop's order (nothing else is built); else build the patch with the engine's sines and cosines of them.</summary>
    private Godot.Collections.Dictionary Walk(RefinePlan pl0, List<double> phis, double[] sines, double[] cosines,
        out bool ok)
    {
        ok = false;
        bool plan = phis != null;
        int trig = 0;
        Vector3[] coarsePos = pl0.CoarsePos, slide = pl0.Slide;
        byte[] quads = pl0.Quads;
        int res = pl0.Res, k = pl0.K, face = pl0.Face;
        int stride = res + 1, nCoarse = stride * stride;
        double baseIx = pl0.BaseIx, baseIy = pl0.BaseIy, radius = pl0.Radius, spacing = pl0.Spacing;
        double invRes = pl0.InvRes, invK = pl0.InvK;
        long hpNside = pl0.HpNside, sampleIpix = pl0.SampleIpix, sampleNside = pl0.SampleNside;
        bool outward = pl0.Outward;
        var pos = new List<Vector3>();
        var dirs = new List<Vector3>();
        var normals = new List<Vector3>();
        var quadOf = new List<int>();
        var frac = new List<Vector2>();
        var tris = new List<int>();
        var edgeCache = new Dictionary<long, int>();
        int kk = k + 1;
        var node = new int[kk * kk];
        var cellPos = new Vector3[kk * kk];
        for (int yi = 0; yi < res; yi++)
        {
            for (int xi = 0; xi < res; xi++)
            {
                int qi = yi * res + xi;
                if (quads[qi] == 0)
                    continue;
                Vector3 s00 = slide[yi * stride + xi], s10 = slide[yi * stride + xi + 1];
                Vector3 s01 = slide[(yi + 1) * stride + xi], s11 = slide[(yi + 1) * stride + xi + 1];
                bool slid = !IsZero(s00) || !IsZero(s10) || !IsZero(s01) || !IsZero(s11);
                for (int b = 0; b < kk; b++)
                {
                    for (int a = 0; a < kk; a++)
                    {
                        int ni = b * kk + a;
                        int gidx;
                        Vector3 p;
                        int aEnd = a == k ? 1 : 0, bEnd = b == k ? 1 : 0;
                        if ((a == 0 || a == k) && (b == 0 || b == k))
                        {
                            gidx = (yi + bEnd) * stride + (xi + aEnd);
                            p = coarsePos[gidx];
                        }
                        else if (a == 0 || a == k || b == 0 || b == k)
                        {
                            int cFrom, cTo, j;
                            bool otherRefined;
                            if (b == 0 || b == k)
                            {
                                cFrom = (yi + bEnd) * stride + xi;
                                cTo = cFrom + 1;
                                j = a;
                                int oy = b == 0 ? yi - 1 : yi + 1;
                                // Across the chunk border: GradeRefine._border_cell_shared, false without any
                                // near_track corner (none here: no road, pad or cave opening).
                                otherRefined = oy >= 0 && oy < res && quads[oy * res + xi] == 1;
                            }
                            else
                            {
                                cFrom = yi * stride + (xi + aEnd);
                                cTo = cFrom + stride;
                                j = b;
                                int ox = a == 0 ? xi - 1 : xi + 1;
                                otherRefined = ox >= 0 && ox < res && quads[yi * res + ox] == 1;
                            }
                            long key = ((long)cFrom * nCoarse + cTo) * kk + j;
                            if (edgeCache.TryGetValue(key, out int cached))
                            {
                                gidx = cached;
                                p = pos[gidx - nCoarse];
                            }
                            else
                            {
                                if (otherRefined)
                                {
                                    if (!Resample(face, baseIx, baseIy, hpNside, xi, yi, a, b, invRes, invK, radius,
                                            SlideAt(slid, s00, s10, s01, s11, a, b, invK), sampleIpix, sampleNside,
                                            spacing, phis, sines, cosines, ref trig, out p))
                                        return null;
                                }
                                else
                                {
                                    p = LerpV(coarsePos[cFrom], coarsePos[cTo], (double)j * invK);
                                }
                                gidx = nCoarse + pos.Count;
                                pos.Add(p);
                                dirs.Add(Norm(p));
                                normals.Add(new Vector3(0, 0, 0));
                                quadOf.Add(qi);
                                frac.Add(new Vector2((double)a * invK, (double)b * invK));
                                edgeCache[key] = gidx;
                            }
                        }
                        else
                        {
                            if (!Resample(face, baseIx, baseIy, hpNside, xi, yi, a, b, invRes, invK, radius,
                                    SlideAt(slid, s00, s10, s01, s11, a, b, invK), sampleIpix, sampleNside, spacing,
                                    phis, sines, cosines, ref trig, out p))
                                return null;
                            gidx = nCoarse + pos.Count;
                            pos.Add(p);
                            dirs.Add(Norm(p));
                            normals.Add(new Vector3(0, 0, 0));
                            quadOf.Add(qi);
                            frac.Add(new Vector2((double)a * invK, (double)b * invK));
                        }
                        node[ni] = gidx;
                        cellPos[ni] = p;
                    }
                }
                if (plan)
                    continue;
                // Normals of this cell's sub-vertices from the sub-grid (first writer wins on a shared edge).
                for (int b = 0; b < kk; b++)
                {
                    for (int a = 0; a < kk; a++)
                    {
                        int gidx = node[b * kk + a];
                        if (gidx < nCoarse)
                            continue;
                        int si = gidx - nCoarse;
                        if (!IsZero(normals[si]))
                            continue;
                        Vector3 pl = cellPos[b * kk + Math.Max(a - 1, 0)];
                        Vector3 pr = cellPos[b * kk + Math.Min(a + 1, k)];
                        Vector3 pb = cellPos[Math.Max(b - 1, 0) * kk + a];
                        Vector3 pt = cellPos[Math.Min(b + 1, k) * kk + a];
                        Vector3 nn = Cross(Sub(pr, pl), Sub(pt, pb));
                        Vector3 d = dirs[si];
                        if (Dot(nn, d) < 0.0)
                            nn = new Vector3(-nn.X, -nn.Y, -nn.Z);
                        normals[si] = LenSq(nn) > 0.0 ? Norm(nn) : d;
                    }
                }
                // Every refined cell is a pack wall's: each sub-quad cut along its shorter diagonal in 3D.
                for (int b = 0; b < k; b++)
                {
                    for (int a = 0; a < k; a++)
                    {
                        int v00 = node[b * kk + a], v10 = node[b * kk + a + 1];
                        int v01 = node[(b + 1) * kk + a], v11 = node[(b + 1) * kk + a + 1];
                        Vector3 p00 = cellPos[b * kk + a], p10 = cellPos[b * kk + a + 1];
                        Vector3 p01 = cellPos[(b + 1) * kk + a], p11 = cellPos[(b + 1) * kk + a + 1];
                        if (LenSq(Sub(p11, p00)) < LenSq(Sub(p01, p10)) - 1e-6)
                        {
                            Tri(tris, v00, v01, v11, p00, p01, p11, outward);
                            Tri(tris, v00, v11, v10, p00, p11, p10, outward);
                            continue;
                        }
                        Tri(tris, v00, v01, v10, p00, p01, p10, outward);
                        Tri(tris, v10, v01, v11, p10, p01, p11, outward);
                    }
                }
            }
        }
        if (plan || trig != sines.Length)
            return null;
        ok = true;
        return new Godot.Collections.Dictionary
        {
            { "status", RefineDone }, { "quads", quads }, { "pos", pos.ToArray() }, { "dirs", dirs.ToArray() },
            { "normals", normals.ToArray() }, { "quad_of", quadOf.ToArray() }, { "frac", frac.ToArray() },
            { "tris", tris.ToArray() },
        };
    }

    /// <summary>GradeRefine._resample without the bed rule (an empty context leaves the height as sampled).</summary>
    private bool Resample(int face, double baseIx, double baseIy, long nside, int xi, int yi, int a, int b, double invRes,
        double invK, double radius, Vector3 slide, long sampleIpix, long sampleNside, double spacing, List<double> phis,
        double[] sines, double[] cosines, ref int trig, out Vector3 p)
    {
        double fx = baseIx + ((double)xi + (double)a * invK) * invRes;
        double fy = baseIy + ((double)yi + (double)b * invK) * invRes;
        FaceXyToZPhi(face, fx, fy, nside, out double z, out double st, out double phi);
        if (phis != null)
        {
            phis.Add(phi);
            p = default;
            return true;
        }
        if (trig >= sines.Length)
        {
            p = default;
            return false;
        }
        Vector3 dir = new Vector3(st * cosines[trig], z, -st * sines[trig]);
        trig++;
        if (!IsZero(slide))
            dir = Norm(new Vector3(dir.X + slide.X, dir.Y + slide.Y, dir.Z + slide.Z));
        double h = SampleBoundary(dir, sampleIpix, sampleNside, spacing, CracksAuto);
        if (double.IsNaN(h))
        {
            p = default;
            return false;
        }
        p = Mul(dir, radius + h);
        return true;
    }

    /// <summary>GradeRefine._slide_at.</summary>
    private static Vector3 SlideAt(bool slid, Vector3 s00, Vector3 s10, Vector3 s01, Vector3 s11, int a, int b,
        double invK)
    {
        if (!slid)
            return new Vector3(0, 0, 0);
        double u = (double)a * invK;
        double v = (double)b * invK;
        Vector3 r = Add(Add(Add(Mul(s00, (1.0 - u) * (1.0 - v)), Mul(s10, u * (1.0 - v))), Mul(s01, (1.0 - u) * v)),
            Mul(s11, u * v));
        return r;
    }

    /// <summary>GradeRefine._tri without the bore test (no profiled line).</summary>
    private static void Tri(List<int> tris, int i0, int i1, int i2, Vector3 p0, Vector3 p1, Vector3 p2, bool outward)
    {
        Vector3 n = Cross(Sub(p1, p0), Sub(p2, p0));
        bool isOut = Dot(n, p0) > 0.0;
        tris.Add(i0);
        if (isOut == outward)
        {
            tris.Add(i1);
            tris.Add(i2);
        }
        else
        {
            tris.Add(i2);
            tris.Add(i1);
        }
    }

    /// <summary>HEALPix._face_xy_to_vec up to its sine and cosine, the same operations in the same order: the
    /// direction is (st cos(phi), z, -st sin(phi)).</summary>
    private static void FaceXyToZPhi(int face, double fx, double fy, long nside, out double z, out double st,
        out double phi)
    {
        double ns = (double)nside;
        double jr = (double)RfJrll[face] * ns - fx - fy;
        double nr, kp;
        if (jr < ns)
        {
            nr = jr;
            z = 1.0 - nr * nr / (3.0 * ns * ns);
            kp = (double)RfJpll[face] * nr + fx - fy;
            phi = nr > 0.0 ? kp * Math.PI / (4.0 * nr) : 0.0;
        }
        else if (jr > 3.0 * ns)
        {
            nr = 4.0 * ns - jr;
            z = -1.0 + nr * nr / (3.0 * ns * ns);
            kp = (double)RfJpll[face] * nr + fx - fy;
            phi = nr > 0.0 ? kp * Math.PI / (4.0 * nr) : 0.0;
        }
        else
        {
            nr = ns;
            z = (2.0 * ns - jr) * 2.0 / (3.0 * ns);
            kp = (double)RfJpll[face] * ns + fx - fy;
            phi = kp * Math.PI / (4.0 * ns);
        }
        double q = 1.0 - z * z;
        st = Math.Sqrt(q > 0.0 ? q : 0.0);
    }

    // Godot's Vector3 arithmetic (core/math/vector3.h), written out so that nothing depends on how GodotSharp
    // implements it.
    private static Vector3 Add(Vector3 a, Vector3 b) => new(a.X + b.X, a.Y + b.Y, a.Z + b.Z);
    private static Vector3 Sub(Vector3 a, Vector3 b) => new(a.X - b.X, a.Y - b.Y, a.Z - b.Z);
    private static Vector3 Mul(Vector3 a, double s) => new(a.X * s, a.Y * s, a.Z * s);
    private static double Dot(Vector3 a, Vector3 b) => a.X * b.X + a.Y * b.Y + a.Z * b.Z;
    private static double LenSq(Vector3 a) => a.X * a.X + a.Y * a.Y + a.Z * a.Z;
    private static bool IsZero(Vector3 a) => a.X == 0.0 && a.Y == 0.0 && a.Z == 0.0;
    private static double MinG(double a, double b) => a < b ? a : b;
    private static double MaxG(double a, double b) => a > b ? a : b;

    private static Vector3 Cross(Vector3 a, Vector3 b) =>
        new(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X);

    private static Vector3 Norm(Vector3 a)
    {
        double l2 = LenSq(a);
        if (l2 == 0.0)
            return new Vector3(0, 0, 0);
        double l = Math.Sqrt(l2);
        return new Vector3(a.X / l, a.Y / l, a.Z / l);
    }

    private static Vector3 LerpV(Vector3 a, Vector3 b, double w) =>
        new(a.X + (b.X - a.X) * w, a.Y + (b.Y - a.Y) * w, a.Z + (b.Z - a.Z) * w);
}
