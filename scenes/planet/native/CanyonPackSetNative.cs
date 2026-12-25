using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The canyon lines of ONE terrain-modifier pack tile (kind 13, CanyonLines), cut
/// into a regional strata stack tied to ABSOLUTE altitude: the same bed stands at the same altitude on both walls of
/// a canyon, in its tributaries and in the neighbouring canyons of the plateau, wherever they are cut.
///
/// The stack is one cycle of layers (cliff or slope, angle, bench) repeated without end above and below a datum, each
/// cycle with its own thicknesses (a deterministic share of the cycle per layer, the cycle's length fixed): a canyon
/// of any depth finds beds to cut, and finding the bed at an altitude costs one division. The relief is relative to
/// the local ground h: the floor at h - depth, the walls stepping up through the beds between the floor and h, the rim
/// at h (Offset(dir, h, pitch) is what the canyon takes off the ground, ≤ 0).
///
/// The walls wander in plan by a value noise read at the PLANET position (radius × dir), not in this tile's plane:
/// two tiles agree on it. One object per tile, filled by CanyonLines.build_set, read-only afterwards: every caller (both sampler
/// halves through CanyonTilesNative, the colour pass, the refinement, the crack mask) calls the same IEEE code.
/// </summary>
public partial class CanyonPackSetNative : RefCounted
{
    private const int KindCliff = 0;
    private const int KindSlope = 1;
    /// <summary>The grids GradeRefine refines see the exact profile, coarser ones a profile
    /// pushed outward by a share of their pitch.</summary>
    private const double ExactMaxSpacing = 32.0;
    private const double CoarseShift = 0.35;
    /// <summary>Past the rim the profile keeps rising like a cliff (10 m per m): the rim follows the ground.</summary>
    private const double AboveRimRise = 10.0;
    private const double NearMargin = 12.0;
    /// <summary>The most beds one wall may cross (a 3.4 km trough over beds of 20 m and more: ~170).</summary>
    private const int MaxLayers = 512;
    /// <summary>Wall share of the strata colours on the floor (Shade): the floor keeps more of the zone's ground.</summary>
    private const double FloorStrata = 0.35;

    // ── The stack: one cycle, top first, repeated every _period metres below and above _datum ──────────────────
    private double _datum;
    private double _period = 1.0;
    private double[] _share = Array.Empty<double>();
    private int[] _kind = Array.Empty<int>();
    private double[] _tan = Array.Empty<double>();
    private double[] _benchShare = Array.Empty<double>();
    private double _vary;
    private int _seed;
    private double _talusExp = 1.25;

    // ── Frame (a local tangent plane round the tile) and the planet-wide plan noise ──────────────────────────────
    private double _lon0, _lat0, _mPerDeg = 1.0, _cosLat0 = 1.0;
    private double _radius = 1.0;
    private double _noiseShare, _noiseLen = 1.0, _noiseMax;

    private sealed class Line
    {
        public double[] X, Y, Depth, Wt, Wf;
        public double MinX, MinY, MaxX, MaxY;
        public double Reach;
        // Stage 3 (AddLineEx): the abscissa of every vertex along the WHOLE line (m from its head, the pack's
        // along_start_m..along_end_m), the line's length and id (biome_index: the same in every tile), and how far from
        // the axis its relief can reach (rim, wander, side canyons).
        public double[] Al;
        public double Length;
        public long Id;
        public double Outer, Meander;
        // The side features of the line, worked out once (GullyCache): per tier, the first cell and, per cell and
        // side, the feature (Kind -1: none).
        public long[] GK0;
        public Gully[][] GC;
        // The gully cache's width key (GullyNth): 2 x Wt[0] for a line of constant fields, 2 x the nominal half-width
        // for a floor profile line.
        public double WTopKey;
        // Stage 5 (AddLineProfile): the ABSOLUTE floor profile of the line, uniform along it: point i at abscissa
        // (PI0 + i) x PDs, its floor altitude PZ (m, the sampler's datum), nominal depth PD (m, below the ground the
        // generator saw: what the relief's proportions follow), rim and floor half-widths PWt / PWf (m); interpolated
        // by monotone cubic Hermite (Pchip). The nominal fields (the record's width_top / width_bottom / depth, the same
        // in every record of the line) give every wavelength (WNom, WnNom wall, WfNom floor, DNom; WiNom / WfiNom the
        // inner canyon's): a wavelength that varied along the line would rescale the planet-wide noise lattice under the
        // samples. HeadMode / MouthMode: 0 a piece end inside the line, 1 a free end (tapered over Taper, the head to
        // HeadShare), 2 a junction (nothing is carved past it: the line it meets carries on).
        public bool Prof;
        public int PI0;
        public double PDs;
        public double[] PZ, PD, PWt, PWf;
        public double WNom, WnNom, WfNom, DNom, WiNom, WfiNom;
        public int HeadMode, MouthMode;
        public double Taper, HeadShare;
        public double DMax;
        // A junction end (HeadMode / MouthMode 2): the trunk's axis there as a half-plane (a point, the normal toward
        // this line's side; JN = false: no trunk in the set). Near that end nothing of this line is carved past the trunk's
        // axis: its walls do not notch the trunk's far wall.
        public bool JHead, JMouth;
        public double JHx, JHy, JHnx, JHny, JMx, JMy, JMnx, JMny;
    }

    private readonly List<Line> _lines = new();

    /// <summary>A cliff line (kind 14): crest line, high side on its LEFT, per vertex the record's height (m) and the
    /// share of it drawn (the taper at a free end); the talus share and the face's tan; the band ±B = max(3 × height,
    /// 200 m) — the record's reach, so every tile a cliff changes holds it.</summary>
    private sealed class Cliff
    {
        public double[] X, Y, H, Share;
        public double TalusShare, FaceTan;
        public double MinX, MinY, MaxX, MaxY;
    }

    private readonly List<Cliff> _cliffs = new();
    private const double CliffTalusTan = 0.649; // tan 33 deg, the talus at the foot
    private const double CliffBandMin = 200.0;
    private const double CliffWanderShare = 0.5, CliffWanderMax = 60.0;
    private double _minX, _minY, _maxX, _maxY;
    private bool _ready;

    /// <summary>Band of a sample (Shade, Near): the floor, a cliff band, a slope, a bench, above the rim.</summary>
    private const int BandFloor = 0, BandCliff = 1, BandSlope = 2, BandBench = 3, BandCone = 4, BandAbove = 5;

    /// <summary>The stack: datum (m, the top of cycle 0), one cycle's layers top first (thickness m, 0 cliff / 1 slope,
    /// angle deg, bench m at the layer's top), how much each cycle's thicknesses vary (share, 0..0.6), the seed of that
    /// variation, the talus exponent.</summary>
    public void SetStack(double datum, double[] thickness, int[] kind, double[] angleDeg, double[] bench, double vary,
                         int seed, double talusExponent)
    {
        int n = thickness?.Length ?? 0;
        _datum = datum;
        _share = new double[n];
        _kind = new int[n];
        _tan = new double[n];
        _benchShare = new double[n];
        double total = 0.0;
        for (int i = 0; i < n; i++)
            total += Math.Max(thickness[i], 0.0);
        _period = Math.Max(total, 1.0);
        for (int i = 0; i < n; i++)
        {
            _share[i] = Math.Max(thickness[i], 0.0) / _period;
            _kind[i] = kind != null && i < kind.Length ? kind[i] : KindSlope;
            double a = angleDeg != null && i < angleDeg.Length ? angleDeg[i] : 35.0;
            _tan[i] = CanyonMath.Tan(Math.Clamp(a, 5.0, 89.0) * Math.PI / 180.0);
            // A bench in metres of the cycle as given: it scales with the cycle's own thickness of that layer.
            _benchShare[i] = bench != null && i < bench.Length ? Math.Max(bench[i], 0.0) / Math.Max(thickness[i], 1e-6) : 0.0;
        }
        _vary = Math.Clamp(vary, 0.0, 0.6);
        _seed = seed;
        _talusExp = Math.Clamp(talusExponent, 1.0, 2.5);
        // The natural wall's width per metre of depth (every bed at its angle, its bench): the side features' walls.
        double nat = 0.0;
        for (int i = 0; i < n; i++)
            nat += _share[i] * _period / _tan[i] + _benchShare[i] * _share[i] * _period;
        _natPerM = nat / _period;
    }

    private double _natPerM = 1.0;

    public void SetOrigin(double lon0, double lat0, double mPerDeg)
    {
        _lon0 = lon0;
        _lat0 = lat0;
        _mPerDeg = mPerDeg;
        _cosLat0 = CanyonMath.Cos(lat0 * Math.PI / 180.0);
        _radius = mPerDeg * 180.0 / Math.PI;
    }

    /// <summary>The walls' wander: amplitude as a share of the rim half-width (capped at maxM), wavelength (m).</summary>
    public void SetPlanNoise(double share, double wavelength, double maxM)
    {
        _noiseShare = Math.Clamp(share, 0.0, 0.5);
        _noiseLen = Math.Max(wavelength, 10.0);
        _noiseMax = Math.Max(maxM, 0.0);
    }

    /// <summary>A canyon line: floor centreline (lon, lat), per vertex the depth below the local ground (m), the rim
    /// half-width and the floor half-width (m).</summary>
    public void AddLine(double[] lon, double[] lat, double[] depth, double[] halfTop, double[] halfFloor)
    {
        int n = lon?.Length ?? 0;
        if (n < 2 || lat.Length != n || depth.Length != n || halfTop.Length != n || halfFloor.Length != n)
            return;
        var l = new Line
        {
            X = new double[n], Y = new double[n], Depth = (double[])depth.Clone(), Wt = (double[])halfTop.Clone(),
            Wf = (double[])halfFloor.Clone(),
            MinX = double.PositiveInfinity, MinY = double.PositiveInfinity,
            MaxX = double.NegativeInfinity, MaxY = double.NegativeInfinity,
        };
        double wmax = 0.0;
        l.Al = new double[n];
        for (int i = 0; i < n; i++)
        {
            Local(lon[i], lat[i], out l.X[i], out l.Y[i]);
            wmax = Math.Max(wmax, halfTop[i]);
            if (i > 0)
                l.Al[i] = l.Al[i - 1] + Math.Sqrt((l.X[i] - l.X[i - 1]) * (l.X[i] - l.X[i - 1])
                                                  + (l.Y[i] - l.Y[i - 1]) * (l.Y[i] - l.Y[i - 1]));
        }
        l.Length = l.Al[n - 1];
        l.Id = _lines.Count;
        l.WTopKey = 2.0 * l.Wt[0];
        for (int i = 0; i < n; i++)
            l.DMax = Math.Max(l.DMax, depth[i]);
        l.Outer = wmax;
        l.Reach = wmax + Math.Min(_noiseShare * wmax, _noiseMax) + NearMargin;
        for (int i = 0; i < n; i++)
        {
            l.MinX = Math.Min(l.MinX, l.X[i] - l.Reach); l.MaxX = Math.Max(l.MaxX, l.X[i] + l.Reach);
            l.MinY = Math.Min(l.MinY, l.Y[i] - l.Reach); l.MaxY = Math.Max(l.MaxY, l.Y[i] + l.Reach);
        }
        _lines.Add(l);
    }

    /// <summary>Stage 3: a canyon line with its abscissa (m from the line's head, per vertex), its length (m) and its id
    /// (the pack's biome_index), which the relief (SetRelief) needs: the meander, the side canyons and the gorge are laid
    /// along the abscissa, so every tile holding a piece of the line draws them at the same places.</summary>
    public void AddLineEx(double[] lon, double[] lat, double[] depth, double[] halfTop, double[] halfFloor, double[] along,
                          double length, long id)
    {
        int n = lon?.Length ?? 0;
        if (n < 2 || along == null || along.Length != n)
            return;
        int before = _lines.Count;
        AddLine(lon, lat, depth, halfTop, halfFloor);
        if (_lines.Count == before)
            return;
        var l = _lines[_lines.Count - 1];
        l.Al = (double[])along.Clone();
        l.Length = Math.Max(length, along[n - 1]);
        l.Id = id;
        if (!_relief)
            return;
        double wmax = 0.0, wfmax = 0.0;
        for (int i = 0; i < n; i++)
        {
            wmax = Math.Max(wmax, halfTop[i]);
            wfmax = Math.Max(wfmax, l.Wf[i]);
        }
        l.Meander = MeanderAmp(2.0 * wmax);
        // The rim with its width variation, plus the side canyons' heads (GullyExtent), plus the fretting.
        double wall = Math.Max(wmax - wfmax, 1.0);
        l.Outer = wmax * (1.0 + _rWidth) + Math.Max(GullyReach, _rFret) * wall;
        l.Reach = l.Outer + l.Meander + NearMargin;
        GullyCache(l);
        l.MinX = l.MinY = double.PositiveInfinity;
        l.MaxX = l.MaxY = double.NegativeInfinity;
        for (int i = 0; i < n; i++)
        {
            l.MinX = Math.Min(l.MinX, l.X[i] - l.Reach); l.MaxX = Math.Max(l.MaxX, l.X[i] + l.Reach);
            l.MinY = Math.Min(l.MinY, l.Y[i] - l.Reach); l.MaxY = Math.Max(l.MaxY, l.Y[i] + l.Reach);
        }
    }

    /// <summary>Stage 5: a canyon line with an ABSOLUTE floor profile (CanyonLines.build_set, the pack's floor_* fields):
    /// its vertices and their abscissa (AddLineEx's), its length and id; the profile's points i0.. at abscissa
    /// (i0 + i) x ds: floor altitude (m), nominal depth (m), rim and floor half-widths (m); the line's nominal rim and
    /// floor half-widths and depth (the record's width_top / 2, width_bottom / 2, depth: the wavelengths); the free-end
    /// taper (m) and the head's share of the depth there; how each end ends (0 inside the line, 1 free, 2 junction).
    /// The floor is the profile's wherever the ground stands above it, the depth max(0, ground - floor): the canyon
    /// opens where the ground falls below its floor (a mouth onto a lower plain, a scarp's foot).</summary>
    public void AddLineProfile(double[] lon, double[] lat, double[] along, double length, long id, int i0, double ds,
                               double[] floorZ, double[] depth, double[] halfTop, double[] halfFloor, double nomHalfTop,
                               double nomHalfFloor, double nomDepth, double taper, double headShare, int headMode,
                               int mouthMode)
    {
        int n = lon?.Length ?? 0;
        int m = floorZ?.Length ?? 0;
        if (n < 2 || lat == null || lat.Length != n || along == null || along.Length != n || m < 2 || depth == null
            || depth.Length != m || halfTop == null || halfTop.Length != m || halfFloor == null || halfFloor.Length != m
            || !(ds > 0.0))
            return;
        var l = new Line
        {
            X = new double[n], Y = new double[n], Depth = new double[n], Wt = new double[n], Wf = new double[n],
            Al = (double[])along.Clone(), Length = Math.Max(length, along[n - 1]), Id = id,
            Prof = true, PI0 = i0, PDs = ds, PZ = (double[])floorZ.Clone(), PD = (double[])depth.Clone(),
            PWt = (double[])halfTop.Clone(), PWf = (double[])halfFloor.Clone(),
            WNom = Math.Max(nomHalfTop, 1.0), DNom = Math.Max(nomDepth, 1.0),
            Taper = Math.Max(taper, 0.0), HeadShare = Math.Clamp(headShare, 0.0, 1.0), HeadMode = headMode,
            MouthMode = mouthMode,
        };
        l.WfNom = Math.Clamp(nomHalfFloor, 0.0, l.WNom);
        l.WnNom = Math.Max(l.WNom - l.WfNom, 1.0);
        l.WTopKey = 2.0 * l.WNom;
        // The inner canyon's nominal widths (Inner at the nominal ratio, its noise at its mean): its wavelengths.
        double rN = l.WTopKey / l.DNom;
        double fiN = _rInRatioLo <= 0.0 ? 1.0 : Lerp(1.0, _rInShareMin, SmoothStep(_rInRatioLo, _rInRatioHi, rN));
        double diN = fiN * l.DNom;
        l.WiNom = Math.Min(0.5 * _rInWidth * diN * 0.725, l.WNom);
        l.WfiNom = Math.Max(Math.Min(0.5 * _rInFloor * diN, 0.8 * l.WiNom), 21.0);
        double wmax = 0.0, wfmax = 0.0;
        for (int i = 0; i < m; i++)
        {
            wmax = Math.Max(wmax, halfTop[i]);
            wfmax = Math.Max(wfmax, halfFloor[i]);
        }
        for (int i = 0; i < n; i++)
        {
            Local(lon[i], lat[i], out l.X[i], out l.Y[i]);
            // The stations at the vertices: what the plain staircase's paths (relief off) and the reach read.
            Station(l, 0, 0.0, l.Al[i], out l.Wt[i], out l.Wf[i], out l.Depth[i], out _, out _);
        }
        l.Outer = wmax;
        l.Reach = wmax + Math.Min(_noiseShare * wmax, _noiseMax) + NearMargin;
        if (_relief)
        {
            l.Meander = MeanderAmp(l.WTopKey);
            double wall = Math.Max(wmax - wfmax, 1.0);
            l.Outer = wmax * (1.0 + _rWidth) + Math.Max(GullyReach, _rFret) * wall;
            l.Reach = l.Outer + l.Meander + NearMargin;
            GullyCache(l);
        }
        l.MinX = l.MinY = double.PositiveInfinity;
        l.MaxX = l.MaxY = double.NegativeInfinity;
        for (int i = 0; i < n; i++)
        {
            l.MinX = Math.Min(l.MinX, l.X[i] - l.Reach); l.MaxX = Math.Max(l.MaxX, l.X[i] + l.Reach);
            l.MinY = Math.Min(l.MinY, l.Y[i] - l.Reach); l.MaxY = Math.Max(l.MaxY, l.Y[i] + l.Reach);
        }
        _lines.Add(l);
    }

    /// <summary>The profile at abscissa s (m): floor altitude, nominal depth, rim and floor half-widths. Monotone cubic
    /// Hermite through the points (no overshoot: a monotone floor stays monotone, a width stays between its
    /// neighbours), held at the end points past the record's points.</summary>
    private static void ProfAt(Line l, double s, out double z, out double d, out double wt, out double wf)
    {
        int m = l.PZ.Length;
        double u = s / l.PDs - l.PI0;
        int j;
        double t;
        if (!(u > 0.0))
        {
            j = 0;
            t = 0.0;
        }
        else if (u >= m - 1)
        {
            j = m - 2;
            t = 1.0;
        }
        else
        {
            j = Math.Min((int)Math.Floor(u), m - 2);
            t = u - j;
        }
        z = Pchip(l.PZ, j, t);
        d = Pchip(l.PD, j, t);
        wt = Pchip(l.PWt, j, t);
        wf = Math.Min(Pchip(l.PWf, j, t), wt);
    }

    private static double Pchip(double[] v, int j, double t)
    {
        double a = v[j], b = v[j + 1];
        double ma = PchipSlope(v, j), mb = PchipSlope(v, j + 1);
        double t2 = t * t, t3 = t2 * t;
        return (2.0 * t3 - 3.0 * t2 + 1.0) * a + (t3 - 2.0 * t2 + t) * ma + (3.0 * t2 - 2.0 * t3) * b + (t3 - t2) * mb;
    }

    /// <summary>The Hermite slope at point j (per interval: the spacing is uniform): the harmonic mean of the two
    /// differences (0 at an extremum), the three-point end formula, limited, at the ends.</summary>
    private static double PchipSlope(double[] v, int j)
    {
        int m = v.Length;
        if (m == 2)
            return v[1] - v[0];
        if (j == 0)
            return PchipEnd(v[1] - v[0], v[2] - v[1]);
        if (j == m - 1)
            return PchipEnd(v[m - 1] - v[m - 2], v[m - 2] - v[m - 3]);
        double da = v[j] - v[j - 1], db = v[j + 1] - v[j];
        if (da * db <= 0.0)
            return 0.0;
        return 2.0 * da * db / (da + db);
    }

    private static double PchipEnd(double d0, double d1)
    {
        double s = 0.5 * (3.0 * d0 - d1);
        if (s * d0 <= 0.0)
            return 0.0;
        if (d0 * d1 <= 0.0 && Math.Abs(s) > Math.Abs(3.0 * d0))
            return 3.0 * d0;
        return s;
    }

    /// <summary>The share of a floor profile line's depth at s: 1, less near a free end (CanyonLines.depth_share's rule:
    /// to nothing at a free mouth, to HeadShare at a free head, over Taper).</summary>
    private static double ShareAt(Line l, double s)
    {
        double f = 1.0;
        if (l.Taper <= 0.0)
            return f;
        if (l.HeadMode == 1 && s < l.Taper)
            f = Math.Min(f, l.HeadShare + (1.0 - l.HeadShare) * Math.Max(s, 0.0) / l.Taper);
        if (l.MouthMode == 1 && l.Length - s < l.Taper)
            f = Math.Min(f, Math.Max(l.Length - s, 0.0) / l.Taper);
        return f;
    }

    /// <summary>A line's station at abscissa s (nearest segment seg, parameter t): rim and floor half-widths, the depth
    /// the relief's proportions follow, and for a floor profile line its floor altitude fz and the most the free-end
    /// taper lets it cut below the ground (cap: the floor stands at max(fz, ground - cap)). A line of constant fields:
    /// its vertices' values, fz NaN, cap +INF.</summary>
    private static void Station(Line l, int seg, double t, double s, out double wt0, out double wf0, out double depth0,
                                out double fz, out double cap)
    {
        if (!l.Prof)
        {
            depth0 = Lerp(l.Depth[seg], l.Depth[seg + 1], t);
            wt0 = Lerp(l.Wt[seg], l.Wt[seg + 1], t);
            wf0 = Lerp(l.Wf[seg], l.Wf[seg + 1], t);
            fz = double.NaN;
            cap = double.PositiveInfinity;
            return;
        }
        ProfAt(l, s, out fz, out double d, out wt0, out wf0);
        double f = ShareAt(l, s);
        depth0 = Math.Max(d, 1.0) * f;
        cap = f >= 1.0 ? double.PositiveInfinity : depth0 / Math.Max(1.0 - f, 1e-9);
    }

    /// <summary>Is abscissa s past a junction end of a floor profile line (nothing carved there)?</summary>
    private static bool PastJunction(Line l, double s) =>
        l.Prof && ((l.HeadMode == 2 && s < 0.0) || (l.MouthMode == 2 && s > l.Length));

    /// <summary>Is local (x, y), at abscissa s, across the trunk's axis from a junction end of line l (TrunkPlane), near
    /// that end? Nothing of l is carved there.</summary>
    private static bool PastTrunk(Line l, double s, double x, double y) =>
        (l.JMouth && s > l.Length - l.Outer && (x - l.JMx) * l.JMnx + (y - l.JMy) * l.JMny < 0.0)
        || (l.JHead && s < l.Outer && (x - l.JHx) * l.JHnx + (y - l.JHy) * l.JHny < 0.0);

    /// <summary>The nominal wall a line's wavelengths follow: its station's for a line of constant fields, the line's
    /// own for a floor profile line.</summary>
    private static double Wn(Line l, double wt0, double wf0) => l.Prof ? l.WnNom : Math.Max(wt0 - wf0, 1.0);

    /// <summary>A cliff line (CanyonLines.cliffs_from_records): crest (lon, lat), per vertex the height (m) and the
    /// share drawn (0..1), the talus share of the rise (0..0.8) and the face angle (deg).</summary>
    public void AddCliff(double[] lon, double[] lat, double[] height, double[] share, double talusShare, double faceDeg)
    {
        int n = lon?.Length ?? 0;
        if (n < 2 || lat.Length != n || height.Length != n || share.Length != n)
            return;
        var c = new Cliff
        {
            X = new double[n], Y = new double[n], H = (double[])height.Clone(), Share = (double[])share.Clone(),
            TalusShare = Math.Clamp(talusShare, 0.0, 0.8), FaceTan = CanyonMath.Tan(Math.Clamp(faceDeg, 45.0, 88.0) * Math.PI / 180.0),
            MinX = double.PositiveInfinity, MinY = double.PositiveInfinity,
            MaxX = double.NegativeInfinity, MaxY = double.NegativeInfinity,
        };
        for (int i = 0; i < n; i++)
        {
            Local(lon[i], lat[i], out c.X[i], out c.Y[i]);
            double b = Band(height[i]) + NearMargin;
            c.MinX = Math.Min(c.MinX, c.X[i] - b); c.MaxX = Math.Max(c.MaxX, c.X[i] + b);
            c.MinY = Math.Min(c.MinY, c.Y[i] - b); c.MaxY = Math.Max(c.MaxY, c.Y[i] + b);
        }
        _cliffs.Add(c);
    }

    public void Finish()
    {
        _minX = _minY = double.PositiveInfinity;
        _maxX = _maxY = double.NegativeInfinity;
        foreach (var l in _lines)
        {
            _minX = Math.Min(_minX, l.MinX); _maxX = Math.Max(_maxX, l.MaxX);
            _minY = Math.Min(_minY, l.MinY); _maxY = Math.Max(_maxY, l.MaxY);
        }
        foreach (var c in _cliffs)
        {
            _minX = Math.Min(_minX, c.MinX); _maxX = Math.Max(_maxX, c.MaxX);
            _minY = Math.Min(_minY, c.MinY); _maxY = Math.Max(_maxY, c.MaxY);
        }
        foreach (var l in _lines)
        {
            int n = l.X.Length;
            if (l.Prof && l.HeadMode == 2)
                l.JHead = TrunkPlane(l, 0, 1, out l.JHx, out l.JHy, out l.JHnx, out l.JHny);
            if (l.Prof && l.MouthMode == 2)
                l.JMouth = TrunkPlane(l, n - 1, n - 2, out l.JMx, out l.JMy, out l.JMnx, out l.JMny);
        }
        _ready = _share.Length > 0 && (_lines.Count > 0 || _cliffs.Count > 0);
    }

    /// <summary>The trunk line l meets at its vertex [param end] (the other line nearest to it, within 50 m): its axis there
    /// as a point and the unit normal toward l (from l's vertex [param inner]). False without one.</summary>
    private bool TrunkPlane(Line l, int end, int inner, out double jx, out double jy, out double nx, out double ny)
    {
        jx = l.X[end];
        jy = l.Y[end];
        nx = ny = 0.0;
        Line best = null;
        double bd = 50.0;
        int bs = 0;
        foreach (var o in _lines)
        {
            if (ReferenceEquals(o, l) || o.Id == l.Id)
                continue;
            Nearest(o, jx, jy, out double d, out int seg, out _);
            if (d < bd)
            {
                bd = d;
                best = o;
                bs = seg;
            }
        }
        if (best == null)
            return false;
        double tx = best.X[bs + 1] - best.X[bs], ty = best.Y[bs + 1] - best.Y[bs];
        double tl = Math.Sqrt(tx * tx + ty * ty);
        double bx = l.X[inner] - jx, by = l.Y[inner] - jy;
        if (tl <= 0.0)
            return false;
        tx /= tl;
        ty /= tl;
        double along = bx * tx + by * ty;
        nx = bx - along * tx;
        ny = by - along * ty;
        double nl = Math.Sqrt(nx * nx + ny * ny);
        if (nl < 1e-6)
            return false;
        nx /= nl;
        ny /= nl;
        return true;
    }

    public bool HasCliffs() => _ready && _cliffs.Count > 0;
    public int CliffCount() => _cliffs.Count;

    private static double Band(double height) => Math.Max(3.0 * height, CliffBandMin);

    /// <summary>The two foot points of every cliff whose band holds unit dir, in the cliffs' order: [low side, high
    /// side, low, high, ...], at ±B along the line's normal from dir's nearest point on the crest. The sampler reads
    /// the ground there (elevation and shore only) and hands it to CliffOffset. Empty off every band.</summary>
    public Vector3[] CliffFeet(Vector3 dir)
    {
        if (!_ready || _cliffs.Count == 0)
            return Array.Empty<Vector3>();
        LonLat(dir, out double lon, out double lat);
        Local(lon, lat, out double x, out double y);
        if (x < _minX || x > _maxX || y < _minY || y > _maxY)
            return Array.Empty<Vector3>();
        var feet = new List<Vector3>();
        foreach (var c in _cliffs)
        {
            if (!InBand(c, x, y, out _, out double qx, out double qy, out double nx, out double ny, out double b, out _, out _))
                continue;
            feet.Add(DirOf(qx - nx * b, qy - ny * b));
            feet.Add(DirOf(qx + nx * b, qy + ny * b));
        }
        return feet.ToArray();
    }

    /// <summary>What the cliffs whose band holds unit dir add to the ground (m, either sign): each sharpens the step
    /// the ground already has between its feet (feet: CliffFeet's grounds, in its order) into a face and a talus,
    /// G · (S(s) − R(s)) with G the rise between the feet (0..2 × height, times the share drawn), S the cliff profile,
    /// R the straight ramp from foot to foot: 0 at and past both feet, so the far field is untouched. Faded out near a
    /// canyon of the set (within its rim + the band): a cliff never cuts a canyon wall twice.</summary>
    public double CliffOffset(Vector3 dir, double[] feet, double vtxSpacing)
    {
        if (!_ready || _cliffs.Count == 0 || feet == null)
            return 0.0;
        LonLat(dir, out double lon, out double lat);
        Local(lon, lat, out double x, out double y);
        if (x < _minX || x > _maxX || y < _minY || y > _maxY)
            return 0.0;
        double n = Noise(dir);
        double sum = 0.0;
        int k = 0;
        foreach (var c in _cliffs)
        {
            if (!InBand(c, x, y, out double s, out _, out _, out _, out _, out double b, out double hgt, out double share))
                continue;
            if (2 * k + 1 >= feet.Length)
                break;
            double g = Math.Clamp(feet[2 * k + 1] - feet[2 * k], 0.0, 2.0 * hgt) * share;
            k++;
            if (g <= 0.0)
                continue;
            double sw = s + n * Math.Min(CliffWanderShare * hgt, CliffWanderMax);
            double r = Math.Clamp((s + b) / (2.0 * b), 0.0, 1.0);
            double d = g * (CliffProfile(c, sw, g) - r);
            sum += d * (1.0 - CanyonProximity(x, y, b));
        }
        return sum;
    }

    /// <summary>The cliff's profile across its crest, 0 (foot side) to 1 (top), for a rise g at signed distance s:
    /// a talus (concave) of TalusShare of the rise at 33 deg, the face at its angle, centred on the crest line.</summary>
    private static double CliffProfile(Cliff c, double s, double g)
    {
        double face = (1.0 - c.TalusShare) * g / c.FaceTan;
        double talus = c.TalusShare * g / CliffTalusTan;
        double f0 = -0.5 * face;
        if (s >= 0.5 * face)
            return 1.0;
        if (s >= f0)
            return c.TalusShare + (1.0 - c.TalusShare) * (s - f0) / Math.Max(face, 1e-9);
        if (s <= f0 - talus || talus <= 1e-9)
            return 0.0;
        double u = (s - (f0 - talus)) / talus;
        return c.TalusShare * CanyonMath.Pow(u, 1.5);
    }

    /// <summary>1 inside a canyon's rim, fading to 0 over [param fade] past it (the canyon lines of the set).</summary>
    private double CanyonProximity(double x, double y, double fade)
    {
        double m = 0.0;
        foreach (var l in _lines)
        {
            if (x < l.MinX - fade || x > l.MaxX + fade || y < l.MinY - fade || y > l.MaxY + fade)
                continue;
            Nearest(l, x, y, out double d, out int seg, out double t);
            double wt = _relief ? l.Outer + l.Meander
                                : Lerp(l.Wt[seg], l.Wt[seg + 1], t) + Math.Min(_noiseShare * l.Wt[seg], _noiseMax);
            double v = 1.0 - SmoothStep(wt, wt + Math.Max(fade, 1e-6), d);
            if (v > m)
                m = v;
        }
        return m;
    }

    /// <summary>Is local (x, y) inside cliff c's band? s = signed distance to the crest (+ on the high, left side), q
    /// = the nearest crest point, n = the unit normal toward the high side, b = the band, the height and share there.</summary>
    private bool InBand(Cliff c, double x, double y, out double s, out double qx, out double qy, out double nx,
                        out double ny, out double b, out double hgt, out double share)
    {
        s = 0.0; qx = qy = nx = ny = b = hgt = share = 0.0;
        if (x < c.MinX || x > c.MaxX || y < c.MinY || y > c.MaxY)
            return false;
        double best = double.PositiveInfinity;
        int seg = 0;
        double tb = 0.0;
        int n = c.X.Length;
        for (int i = 0; i < n - 1; i++)
        {
            double ax = c.X[i], ay = c.Y[i];
            double dx = c.X[i + 1] - ax, dy = c.Y[i + 1] - ay;
            double ss = dx * dx + dy * dy;
            double t = ss > 1e-12 ? Math.Clamp(((x - ax) * dx + (y - ay) * dy) / ss, 0.0, 1.0) : 0.0;
            double cx = x - (ax + t * dx), cy = y - (ay + t * dy);
            double dd = cx * cx + cy * cy;
            if (dd < best)
            {
                best = dd;
                seg = i;
                tb = t;
            }
        }
        double sx = c.X[seg + 1] - c.X[seg], sy = c.Y[seg + 1] - c.Y[seg];
        double len = Math.Sqrt(sx * sx + sy * sy);
        if (len <= 1e-9)
            return false;
        nx = -sy / len;
        ny = sx / len;
        qx = c.X[seg] + tb * sx;
        qy = c.Y[seg] + tb * sy;
        s = (x - qx) * nx + (y - qy) * ny;
        double along = (x - qx) * (sx / len) + (y - qy) * (sy / len);
        if (Math.Abs(along) > 1e-6)
        {
            // Past the whole line's end: no band (the taper brings it to 0 there anyway).
            if ((seg == 0 && tb <= 0.0) || (seg == n - 2 && tb >= 1.0))
                return false;
            // Round the outside of a bend the nearest point is the vertex: the true signed distance, and the normal
            // pointing from the vertex (continuous with both segments' normals at the wedge's edges).
            double rx = x - qx, ry = y - qy;
            double rl = Math.Sqrt(rx * rx + ry * ry);
            double sg = s >= 0.0 ? 1.0 : -1.0;
            s = sg * rl;
            if (rl > 1e-9)
            {
                nx = sg * rx / rl;
                ny = sg * ry / rl;
            }
        }
        hgt = Lerp(c.H[seg], c.H[seg + 1], tb);
        share = Lerp(c.Share[seg], c.Share[seg + 1], tb);
        b = Band(hgt);
        return Math.Abs(s) < b;
    }

    /// <summary>The unit direction of local (x, y) (the inverse of Local, HEALPix.lonlat2vec's convention).</summary>
    private Vector3 DirOf(double x, double y)
    {
        double lat = _lat0 + y / _mPerDeg;
        double lon = _lon0 + x / (_cosLat0 * _mPerDeg);
        double la = lat * Math.PI / 180.0, lo = lon * Math.PI / 180.0;
        double cl = CanyonMath.Cos(la);
        return new Vector3(cl * CanyonMath.Cos(lo), CanyonMath.Sin(la), -cl * CanyonMath.Sin(lo));
    }

    public bool IsReady() => _ready;
    public int LineCount() => _lines.Count;

    // ── Queries ─────────────────────────────────────────────────────────────────────────────────────────────────

    /// <summary>What the canyons take off the ground h (≤ 0, m) at unit dir, for a grid of pitch vtxSpacing (0 =
    /// exact).</summary>
    public double Offset(Vector3 dir, double h, double vtxSpacing)
    {
        if (!_ready)
            return 0.0;
        LonLat(dir, out double lon, out double lat);
        Local(lon, lat, out double x, out double y);
        if (x < _minX || x > _maxX || y < _minY || y > _maxY)
            return 0.0;
        double shift = vtxSpacing > ExactMaxSpacing ? CoarseShift * Math.Min(vtxSpacing, 400.0) : 0.0;
        Scratch.Get().HBand = BandH(vtxSpacing);
        if (_lodFilter > 1 && vtxSpacing > ExactMaxSpacing)
            return FilteredOffset(dir, x, y, h, shift, vtxSpacing);
        double p = Surface(dir, x, y, h, shift, out _, out _);
        return p < h ? p - h : 0.0;
    }

    /// <summary>Stage 6: a coarse grid's vertex takes the MEAN of what the canyons take off over its own footprint (an
    /// n x n box of the vertex spacing round it, RELIEF "lod_filter"), not the value at its point: the benches, cliff
    /// bands, ravines and the wash narrower than the grid are averaged instead of aliased into spikes. Pure function
    /// of the position (the stencil in this set's plane, CanyonMath for its directions).</summary>
    private double FilteredOffset(Vector3 dir, double x, double y, double h, double shift, double vtxSpacing)
    {
        int n = _lodFilter;
        double step = vtxSpacing / n;
        double sum = 0.0;
        for (int j = 0; j < n; j++)
        {
            double oy = (j - 0.5 * (n - 1)) * step;
            for (int i = 0; i < n; i++)
            {
                double ox = (i - 0.5 * (n - 1)) * step;
                double px = x + ox, py = y + oy;
                Vector3 d = (i * 2 == n - 1 && j * 2 == n - 1) ? dir : DirOf(px, py);
                double p = Surface(d, px, py, h, shift, out _, out _);
                if (p < h)
                    sum += p - h;
            }
        }
        return sum / (n * n);
    }

    private int _lodFilter;

    /// <summary>The canyon surface over a ground h at unit dir (m, exact; +INF off the lines): tests, probes.</summary>
    public double SurfaceAt(Vector3 dir, double h)
    {
        if (!_ready)
            return double.PositiveInfinity;
        LonLat(dir, out double lon, out double lat);
        Local(lon, lat, out double x, out double y);
        if (x < _minX || x > _maxX || y < _minY || y > _maxY)
            return double.PositiveInfinity;
        Scratch.Get().HBand = FineH;
        return Surface(dir, x, y, h, 0.0, out _, out _);
    }

    /// <summary>For the colour pass at unit dir: x = strata weight (1 on the walls, FloorStrata on the floor, 0 off),
    /// y = the floor's weight (sand, wash), z = the band (0 floor, 1 cliff, 2 slope, 3 bench, 5 above), w = the floor's
    /// weight as the vertex colour carries it (FootRamp: LINEAR across the wall's foot, so a triangle of any size
    /// interpolates it exactly and the shader shapes the sand's edge per pixel; y's own edge drew the mesh's cells as a
    /// row of teeth). Pitch-free; needs no ground: the walls are
    /// told by the distance to the line.</summary>
    public Vector4 Shade(Vector3 dir) => ShadeAt(dir, double.NaN);

    /// <summary>Shade for a vertex at altitude z (m, the carved surface's): a floor profile line colours no wall where
    /// the surface stands at or below its floor (past its mouth: the plain it opens onto), no floor far below it. The
    /// lines of constant fields ignore z (Shade's answer).</summary>
    public Vector4 ShadeAt(Vector3 dir, double z)
    {
        if (!_ready)
            return new Vector4(0, 0, BandAbove, 0);
        LonLat(dir, out double lon, out double lat);
        Local(lon, lat, out double x, out double y);
        if (x < _minX || x > _maxX || y < _minY || y > _maxY)
            return new Vector4(0, 0, BandAbove, 0);
        double best = 0.0;
        int band = BandAbove;
        double bedW = 0.0;
        double footW = 0.0;
        double n = Noise(dir);
        Scratch.Get().HBand = FineH;
        if (_relief)
            ShadeRelief(dir, x, y, z, ref best, ref band, ref bedW, ref footW);
        foreach (var l in _lines)
        {
            if (_relief)
                break;
            if (x < l.MinX || x > l.MaxX || y < l.MinY || y > l.MaxY)
                continue;
            Nearest(l, x, y, out double d, out int seg, out double t);
            double wt = Lerp(l.Wt[seg], l.Wt[seg + 1], t);
            double wf = Lerp(l.Wf[seg], l.Wf[seg + 1], t);
            double de = Math.Max(0.0, d + n * Amp(wt));
            double w;
            int b;
            if (de <= wf)
            {
                w = FloorStrata;
                b = BandFloor;
            }
            else if (de <= wt)
            {
                w = 1.0;
                b = BandSlope;
            }
            else
            {
                w = Math.Clamp(1.0 - (de - wt) / 8.0, 0.0, 1.0);
                b = BandAbove;
            }
            if (w > best || (w == best && b < band))
            {
                best = w;
                band = b;
            }
        }
        // A cliff's face and talus show their beds too (the rise taken as the record's height: no ground here).
        foreach (var c in _cliffs)
        {
            if (!InBand(c, x, y, out double s, out _, out _, out _, out _, out _, out double hgt, out double share))
                continue;
            double sw = s + n * Math.Min(CliffWanderShare * hgt, CliffWanderMax);
            double reach = FaceReach(c, hgt * share, 0.0);
            double w = Math.Clamp(1.0 - (Math.Abs(sw) - reach) / 8.0, 0.0, 1.0);
            if (w > best)
            {
                best = w;
                band = BandCliff;
            }
        }
        return new Vector4((float)best, (float)bedW, band, (float)footW);
    }

    /// <summary>How far from the crest a cliff of rise g reaches with its face, its talus and its wander, plus extra.</summary>
    private static double FaceReach(Cliff c, double g, double extra) =>
        0.5 * (1.0 - c.TalusShare) * g / c.FaceTan + c.TalusShare * g / CliffTalusTan + CliffWanderMax + extra;

    /// <summary>Does unit dir stand within reachM of a WALL (GradeRefine: the cells to refine)? The floor and the
    /// plateau are left to the grid: a regional canyon's floor is a kilometre wide.</summary>
    public bool Near(Vector3 dir, double reachM)
    {
        if (!_ready)
            return false;
        LonLat(dir, out double lon, out double lat);
        Local(lon, lat, out double x, out double y);
        double r = reachM;
        if (x < _minX - r || x > _maxX + r || y < _minY - r || y > _maxY + r)
            return false;
        double n = Noise(dir);
        foreach (var l in _lines)
        {
            if (x < l.MinX - r || x > l.MaxX + r || y < l.MinY - r || y > l.MaxY + r)
                continue;
            Nearest(l, x, y, out double d, out int seg, out double t);
            if (_relief)
            {
                // The whole carved band (walls, side canyons, gorge, buttes): GradeRefine refines only its steep
                // cells, so the flat floor costs nothing more.
                if (d <= l.Outer + l.Meander + NearMargin + r)
                    return true;
                continue;
            }
            double wt = Lerp(l.Wt[seg], l.Wt[seg + 1], t);
            double wf = Lerp(l.Wf[seg], l.Wf[seg + 1], t);
            double de = d + n * Amp(wt);
            if (de >= wf - NearMargin - r && de <= wt + NearMargin + r)
                return true;
        }
        // A cliff's face and talus (the rise may reach twice the record's height).
        foreach (var c in _cliffs)
        {
            if (InBand(c, x, y, out double s, out _, out _, out _, out _, out _, out double hgt, out double share)
                && Math.Abs(s) <= FaceReach(c, 2.0 * hgt * share, NearMargin + r))
                return true;
        }
        return false;
    }

    /// <summary>How much the crack network is kept off at unit dir (1 inside the rim plus clearanceM, fading to 0 over
    /// fadeM): the hand-made canyon's rule (its crack spheres) for the pack's lines.</summary>
    public double CrackMask(Vector3 dir, double clearanceM, double fadeM)
    {
        if (!_ready)
            return 0.0;
        LonLat(dir, out double lon, out double lat);
        Local(lon, lat, out double x, out double y);
        double r = clearanceM + fadeM;
        if (x < _minX - r || x > _maxX + r || y < _minY - r || y > _maxY + r)
            return 0.0;
        double m = 0.0;
        Scratch.Get().HBand = FineH;
        if (_relief)
            m = CrackMaskRelief(dir, x, y, clearanceM, fadeM);
        foreach (var l in _lines)
        {
            if (_relief)
                break;
            if (x < l.MinX - r || x > l.MaxX + r || y < l.MinY - r || y > l.MaxY + r)
                continue;
            Nearest(l, x, y, out double d, out int seg, out double t);
            double wt = Lerp(l.Wt[seg], l.Wt[seg + 1], t);
            double edge = wt + Math.Min(_noiseShare * wt, _noiseMax) + clearanceM;
            double v = 1.0 - SmoothStep(edge, edge + Math.Max(fadeM, 1e-6), d);
            if (v > m)
                m = v;
        }
        // Off a cliff's face and talus too, with the same clearance.
        foreach (var c in _cliffs)
        {
            if (!InBand(c, x, y, out double s, out _, out _, out _, out _, out _, out double hgt, out double share))
                continue;
            double edge = FaceReach(c, 2.0 * hgt * share, 0.0);
            double v = 1.0 - SmoothStep(edge, edge + Math.Max(fadeM, 1e-6), Math.Abs(s));
            if (v > m)
                m = v;
        }
        return m;
    }

    /// <summary>The bed at absolute altitude z: x = the layer's global index (cycle × layers + layer), y = its top (m),
    /// z = its bottom (m), w = 0 cliff / 1 slope. The LUT (CanyonLines.build_lut) and the tests read the same.</summary>
    public Vector4 BedAt(double z)
    {
        LayerAt(z, out long c, out int i, out double top, out double bot);
        return new Vector4((float)(c * _share.Length + i), (float)top, (float)bot, _kind.Length > 0 ? _kind[i] : 1);
    }

    /// <summary>Like BedAt, in doubles: [top, bottom] of the bed at z (tests compare the walls' bench altitudes).</summary>
    public double[] BedBounds(double z)
    {
        LayerAt(z, out _, out _, out double top, out double bot);
        return new[] { top, bot };
    }

    /// <summary>The profile alone (tests, plots): altitude at distance d (m) from the axis of a station whose ground
    /// (rim) is at top, depth below it, rim half-width wTop, floor half-width wFloor.</summary>
    public double StationZ(double top, double depth, double wTop, double wFloor, double d) =>
        Profile(top - depth, top, wTop, wFloor, d, out _);

    // ── The surface ─────────────────────────────────────────────────────────────────────────────────────────────

    private double Surface(Vector3 dir, double x, double y, double h, double shift, out int band, out double floorShare)
    {
        if (_relief)
            return SurfaceRelief(dir, x, y, h, shift, out band, out floorShare);
        double n = Noise(dir);
        double best = double.PositiveInfinity;
        band = BandAbove;
        floorShare = 0.0;
        foreach (var l in _lines)
        {
            if (x < l.MinX || x > l.MaxX || y < l.MinY || y > l.MaxY)
                continue;
            Nearest(l, x, y, out double d, out int seg, out double t);
            double zfl;
            double wt, wf;
            if (l.Prof)
            {
                // The floor profile: the floor at its altitude, as deep as the ground stands above it.
                double sp = Along(l, x, y, seg, t);
                if (PastJunction(l, sp) || PastTrunk(l, sp, x, y))
                    continue;
                Station(l, seg, t, sp, out wt, out wf, out double dp, out double fz, out double cap);
                if (dp <= 0.0)
                    continue;
                zfl = Math.Max(fz, h - cap);
                if (zfl >= h)
                    continue;
            }
            else
            {
                double depth = Lerp(l.Depth[seg], l.Depth[seg + 1], t);
                if (depth <= 0.0)
                    continue;
                wt = Lerp(l.Wt[seg], l.Wt[seg + 1], t);
                wf = Lerp(l.Wf[seg], l.Wf[seg + 1], t);
                zfl = h - depth;
            }
            double de = Math.Max(0.0, d + n * Amp(wt) - shift);
            double z = Profile(zfl, h, wt, wf, de, out int bd);
            if (z < best)
            {
                best = z;
                band = bd;
                floorShare = de < wf ? 1.0 : 0.0;
            }
        }
        return best;
    }

    private double Amp(double wt) => Math.Min(_noiseShare * wt, _noiseMax);

    /// <summary>The cycle and layer of absolute altitude z, and that layer's top and bottom (m). An altitude on a bed
    /// boundary belongs to the bed above it.</summary>
    private void LayerAt(double z, out long c, out int i, out double top, out double bot)
    {
        int n = _share.Length;
        c = (long)Math.Floor((_datum - z) / _period);
        i = 0;
        top = _datum - c * _period;
        bot = top - _period;
        if (n == 0)
            return;
        Span<double> tops = stackalloc double[n + 1];
        CycleTops(c, tops);
        i = n - 1;
        for (int k = 0; k < n; k++)
        {
            if (z >= tops[k + 1])
            {
                i = k;
                break;
            }
        }
        top = tops[i];
        bot = tops[i + 1];
    }

    /// <summary>The tops of cycle c's layers, top first, and its bottom in tops[n]: each layer's share of the cycle
    /// varied by a hash of (seed, cycle, layer), the cycle's length fixed (so finding a cycle is one division).</summary>
    private void CycleTops(long c, Span<double> tops)
    {
        int n = _share.Length;
        double sum = 0.0;
        for (int k = 0; k < n; k++)
        {
            double s = _share[k] * (1.0 + _vary * (2.0 * Hash(_seed, c, k) - 1.0));
            tops[k + 1] = s;
            sum += s;
        }
        double top = _datum - c * _period;
        tops[0] = top;
        double acc = 0.0;
        for (int k = 0; k < n; k++)
        {
            acc += tops[k + 1];
            tops[k + 1] = k == n - 1 ? top - _period : top - _period * (acc / sum);
        }
    }

    /// <summary>The staircase from the floor (half-width wFloor at zf) up through the stack's beds to the rim at top:
    /// a cliff layer rises at its angle, a slope (talus, concave) at its angle scaled to fill the station's width, a
    /// bench at each bed's top below the rim; past the rim, a cliff. [param band]: what d falls on.</summary>
    private double Profile(double zf, double top, double wTop, double wFloor, double d, out int band)
    {
        band = BandFloor;
        if (d <= wFloor)
            return zf;
        if (top <= zf || _share.Length == 0)
        {
            band = BandAbove;
            return zf + (d - wFloor) * AboveRimRise;
        }
        // First walk: the cliffs' widths (kept) and the slopes' and benches' (scaled to fill the station).
        double cliffs = 0.0, soft = 0.0;
        Walk(zf, top, 1.0, double.NaN, ref cliffs, ref soft, out _, out _);
        double scale = soft <= 1e-9 ? 1.0 : Math.Clamp((wTop - wFloor - cliffs) / soft, 0.25, 8.0);
        double dummyC = 0.0, dummyS = 0.0;
        double x = Walk(zf, top, scale, d - wFloor, ref dummyC, ref dummyS, out double result, out band);
        if (double.IsNaN(result))
        {
            band = BandAbove;
            result = top + (d - wFloor - x) * AboveRimRise;
        }
        return result;
    }

    /// <summary>One walk up the beds between zf and top. With target NaN it sums the cliffs' and the soft widths; with a
    /// target distance (from the floor's edge) it returns, in result, the altitude there (NaN past the rim). Returns the
    /// distance walked.</summary>
    private double Walk(double zf, double top, double scale, double target, ref double cliffs, ref double soft,
                        out double result, out int band)
    {
        result = double.NaN;
        band = BandAbove;
        bool measure = double.IsNaN(target);
        double x = 0.0;
        double z = zf;
        int n = _share.Length;
        // The bed holding zf, then upward bed by bed (a cycle's tops computed once per cycle).
        LayerAt(zf, out long c, out int i, out _, out _);
        Span<double> tops = stackalloc double[n + 1];
        CycleTops(c, tops);
        int guard = 0;
        while (z < top && guard++ < MaxLayers)
        {
            double lt = tops[i];
            double lb = tops[i + 1];
            double layerTop = Math.Min(lt, top);
            double te = layerTop - z;
            // Next bed up: the layer above in this cycle, or the bottom layer of the cycle above.
            int ci = i;
            if (i == 0)
            {
                c -= 1;
                CycleTops(c, tops);
                i = n - 1;
            }
            else
            {
                i -= 1;
            }
            if (te <= 0.0)
                continue;
            bool cliff = _kind[ci] == KindCliff;
            double w = te / _tan[ci];
            if (measure)
            {
                if (cliff)
                    cliffs += w;
                else
                    soft += w;
            }
            else
            {
                if (!cliff)
                    w *= scale;
                if (target <= x + w)
                {
                    double u = w > 1e-9 ? (target - x) / w : 1.0;
                    if (!cliff)
                        u = CanyonMath.Pow(u, _talusExp);
                    result = z + te * u;
                    band = cliff ? BandCliff : BandSlope;
                    return x;
                }
            }
            x += w;
            z = layerTop;
            // A bench at the bed's top, below the rim only (the rim is the ground's own edge).
            if (layerTop < top)
            {
                double full = lt - lb;
                double bench = _benchShare[ci] * full;
                if (measure)
                    soft += bench;
                else
                {
                    bench *= scale;
                    if (target <= x + bench)
                    {
                        result = layerTop;
                        band = BandBench;
                        return x;
                    }
                }
                x += bench;
            }
        }
        return x;
    }

    // ── Stage 3: the relief of a regional canyon (SetRelief) ────────────────────────────────────────────────────────
    //
    // Stage 2 drew every station of a line alike: one straight axis, the same staircase stretched to the rim, a flat
    // floor — a cutting, not a canyon (runtime notes, stage3\DESIGN.md). With the relief on, a sample is read in the
    // line's own frame (s = its abscissa along the WHOLE line, the pack's along_*: every tile agrees on it; u = its
    // signed distance to the meandering axis), and:
    //  - the axis meanders by a 1D noise of s (zero at the line's true ends: the reaches of a network stay joined);
    //  - the rim and floor half-widths and the depth vary with a noise of the planet position, each wall its own;
    //  - ONE wall is walked per sample (the beds between the floor and the ground, cliffs at their angle, slopes at
    //    theirs with their own retreat, the width left over given to a few platforms on hard beds), as two tables x → z:
    //    the main wall (with the platforms) and the natural one (without): the side canyons, alcoves and buttes stand on
    //    the natural wall from their own floor, so they cut the same beds as the main wall;
    //  - side canyons, hanging alcoves and bays with a butte are laid per cell of the abscissa and per side (a hash of
    //    the line's id, the side and the cell);
    //  - the floor holds an inner gorge along a meander of its own, a dry wash at its bottom (Shade's y), talus aprons
    //    at the wall feet; talus cones, slumps and flutes on the walls (the hand-made canyon's erosion, scaled).
    // Every term is a function of the planet position and the line's data: the client, the server, the collision and
    // every LOD read the same ground. With SetRelief never called (or "on" false) the stage 2 staircase is unchanged.

    private bool _relief;
    private double _rMeander, _rMeanderLen = 1.7, _rMeanderMax = 1500.0;
    private double _rWidth, _rFloorVary, _rDepth, _rVaryLen = 3.0;
    private double _rRetreat, _rRetreatLen = 0.3, _rBenchVary;
    private double _rFret, _rGullyCell = 1.1, _rGullyShare = 0.8;
    private double _rGorge, _rApron;
    private double _rConeShare, _rConeCover, _rConeLen = 220.0, _rConeTan = 0.67;
    private double _rSlumpShare, _rSlumpLen = 600.0, _rSlumpTan = 1.19;
    private double _rFluteA, _rFluteLen = 60.0;
    private double _rBenchTilt, _rBumpM, _rFloorStrata = FloorStrata, _rMainShare = 1.0, _rSlopeTake, _rFineA, _rFineLen = 90.0, _rRetreat2, _rRetreatLen2 = 60.0, _rBenchScale = 1.0,
        _rInRatioLo, _rInRatioHi = 5.0, _rInShareMin = 1.0, _rInWidth = 2.5, _rInFloor = 0.15, _rInPlatform = 0.3, _rInMeander = 0.6, _rRimFade, _rInTilt, _rInSand = 0.22, _rNarrow, _rWarp, _rEase, _rCurve = 0.3;
    /// <summary>How far past the rim a side canyon's head reaches, as a share of the wall (the exporter's reach is half
    /// a width_top past the rim: meander + width variation + heads stay inside it, canyons.py line_reach_m).</summary>
    private const double GullyReach = 0.55;
    private const int MaxBeds = 96;
    /// <summary>Where each wall reads the noise: the same field at a place of its own (m).</summary>
    private const double SideOffX = 5171.0, SideOffY = -3137.0, SideOffZ = 2113.0;

    /// <summary>The relief (canyon_lines.gd RELIEF; a key absent = 0 = off). Before the first AddLine (it widens the
    /// lines' reach).</summary>
    public void SetRelief(Godot.Collections.Dictionary e)
    {
        double G(string k, double def = 0.0) => e != null && e.ContainsKey(k) ? e[k].AsDouble() : def;
        _relief = e != null && e.ContainsKey("on") && e["on"].AsBool();
        _rMeander = Math.Clamp(G("meander_share"), 0.0, 0.2);
        _rMeanderLen = Math.Max(G("meander_len", 1.7), 0.5);
        _rMeanderMax = Math.Max(G("meander_max_m", 1500.0), 0.0);
        _rWidth = Math.Clamp(G("width_vary"), 0.0, 0.16);
        _rFloorVary = Math.Clamp(G("floor_vary"), 0.0, 0.5);
        _rDepth = Math.Clamp(G("depth_vary"), 0.0, 0.3);
        _rVaryLen = Math.Max(G("vary_len", 3.0), 0.5);
        _rRetreat = Math.Clamp(G("retreat"), 0.0, 0.7);
        _rRetreatLen = Math.Max(G("retreat_len", 0.3), 0.05);
        _rBenchVary = Math.Clamp(G("bench_vary"), 0.0, 0.9);
        _rFret = Math.Clamp(G("fret"), 0.0, 0.15);
        _rGullyCell = Math.Max(G("gully_cell", 1.1), 0.6);
        _rGullyShare = Math.Clamp(G("gully_share", 0.8), 0.0, 1.0);
        _rGorge = Math.Clamp(G("gorge"), 0.0, 0.2);
        _rApron = Math.Clamp(G("apron"), 0.0, 0.15);
        _rConeShare = Math.Clamp(G("cone_share"), 0.0, 0.9);
        _rConeCover = Math.Clamp(G("cone_cover"), 0.0, 1.0);
        _rConeLen = Math.Max(G("cone_len_m", 220.0), 10.0);
        _rConeTan = CanyonMath.Tan(Math.Clamp(G("cone_angle_deg", 34.0), 20.0, 45.0) * Math.PI / 180.0);
        _rSlumpShare = Math.Clamp(G("slump_share"), 0.0, 0.8);
        _rSlumpLen = Math.Max(G("slump_len_m", 600.0), 20.0);
        _rSlumpTan = CanyonMath.Tan(Math.Clamp(G("slump_angle_deg", 50.0), 20.0, 80.0) * Math.PI / 180.0);
        _rFluteA = Math.Max(G("flute_m"), 0.0);
        _rFluteLen = Math.Max(G("flute_len_m", 60.0), 5.0);
        _rBenchTilt = CanyonMath.Tan(Math.Clamp(G("bench_tilt_deg"), 0.0, 10.0) * Math.PI / 180.0);
        _rBumpM = Math.Max(G("bump_m"), 0.0);
        _rFloorStrata = Math.Clamp(G("floor_strata", FloorStrata), 0.0, 1.0);
        _rMainShare = Math.Clamp(G("main_share", 1.0), 0.0, 1.0);
        _rSlopeTake = Math.Clamp(G("slope_take"), 0.0, 0.9);
        _rFineA = Math.Max(G("fine_m"), 0.0);
        _rFineLen = Math.Max(G("fine_len_m", 90.0), 10.0);
        _rRetreat2 = Math.Clamp(G("retreat2"), 0.0, 0.6);
        _rRetreatLen2 = Math.Max(G("retreat2_len_m", 60.0), 10.0);
        _rBenchScale = Math.Clamp(G("bench_scale", 1.0), 0.0, 2.0);
        _rInRatioLo = Math.Max(G("inner_ratio_lo"), 0.0);
        _rInRatioHi = Math.Max(G("inner_ratio_hi", 5.0), _rInRatioLo + 0.1);
        _rInShareMin = Math.Clamp(G("inner_share_min", 1.0), 0.2, 1.0);
        _rInWidth = Math.Max(G("inner_width", 2.5), 1.0);
        _rInFloor = Math.Clamp(G("inner_floor", 0.15), 0.0, 1.0);
        _rInPlatform = Math.Clamp(G("inner_platform", 0.3), 0.0, 0.8);
        _rInMeander = Math.Clamp(G("inner_meander", 0.6), 0.0, 0.9);
        _rRimFade = Math.Clamp(G("rim_fade"), 0.0, 1.0);
        _rInTilt = Math.Clamp(G("inner_tilt"), 0.0, 0.5);
        _rInSand = Math.Clamp(G("inner_sand", 0.22), 0.0, 0.95);
        _rNarrow = Math.Clamp(G("narrow_vary"), 0.0, 0.7);
        _rWarp = Math.Clamp(G("plan_warp"), 0.0, 0.1);
        _rEase = Math.Clamp(G("ease"), 0.0, 1.0);
        _rCurve = Math.Clamp(G("gully_curve", 0.3), 0.0, 1.2);
        _lodFilter = Math.Clamp((int)G("lod_filter", 0.0), 0, 5);
    }

    public bool ReliefOn() => _relief;

    /// <summary>CanyonMath.Cos for CanyonLines (the lines' abscissa): the same bits on every machine.</summary>
    public double DetCos(double x) => CanyonMath.Cos(x);

    /// <summary>The revision of the relief's code, in the chunk cache key with RELIEF (CanyonLines.relief_signature):
    /// bump on any change of what the relief carves or colours. 12: the absolute floor profile lines (AddLineProfile,
    /// 2026-12-04); the lines of constant fields carve and colour as in 11. 13: the relief band-limited to the level's
    /// spacing, side features faded with depth and scaled with the canyon's size, colour weights for the per-pixel
    /// colour (stage 6 lot 2). 14: the coarse levels band-limited like the fine one, a junction end clipped at its
    /// trunk's axis (TrunkPlane). 15: the floor's sand kept 12 m off the walls' foot. 16: the wash band-limited to the
    /// floor's 25 m cells (FloorH), its cut and its colour. 17: a cliff at least two fine cells wide (no blade). 18: no vertical step left
    /// in the surface (the wall switch on the inner canyon's axis, benches crossed over a span, cones thinned out, every
    /// side feature within reach counted). 19 to 21: the floor's weight
    /// linear across the walls' foot (FootRamp), the feet coloured where the surface has them, a butte down on the floor
    /// before the axis. 22: a wall's first bench and a cliff's least width come in gradually.
    /// The published line profiles and crossings and the pads' settled altitudes hold on it: a change of the colour weights alone
    /// (RimTail) bumps the chunk cache key instead (PlanetTerrain.initialize), or a server works them all out again.</summary>
    public int ReliefRevision() => 22;

    private double MeanderAmp(double widthTop) => _relief ? Math.Min(_rMeander * widthTop, _rMeanderMax) : 0.0;

    /// <summary>The axis' lateral offset at abscissa s (m, + to the left): a 1D noise of s of the line's own seed, zero
    /// at the line's true ends (a junction, a mouth, a head) so that the reaches of a network meet where they should.</summary>
    private double Meander(Line l, double s, double widthTop)
    {
        if (l.Meander <= 0.0)
            return 0.0;
        double len = Math.Max(_rMeanderLen * widthTop, 200.0);
        double v = 0.72 * Value1(s / len, l.Id * 31 + 5) + 0.28 * Value1(s / (0.37 * len), l.Id * 31 + 6);
        double f = SmoothStep(0.0, 0.5 * len, s) * SmoothStep(0.0, 0.5 * len, l.Length - s);
        return l.Meander * v * f;
    }

    private void Planet(Vector3 dir, out double px, out double py, out double pz)
    {
        double len = Math.Sqrt((double)dir.X * dir.X + (double)dir.Y * dir.Y + (double)dir.Z * dir.Z);
        double k = _radius / len;
        px = dir.X * k;
        py = dir.Y * k;
        pz = dir.Z * k;
    }

    /// <summary>A 3D value noise in [-1, 1] of the planet position (m) over wavelength len (m), field k.</summary>
    private double N3(double px, double py, double pz, double len, int k) =>
        Value3(px / len, py / len, pz / len, 3000 + k);

    /// <summary>The station at a sample: rim and floor half-widths and depth with their variation (the rim of each
    /// wall [param side] its own; the floor and the depth the same on both sides: no step on the axis).</summary>
    private void Vary(double px, double py, double pz, double side, double wt0, double wf0, double depth0, double wTop,
                      out double wt, out double wf, out double depth)
    {
        double vl = _rVaryLen * wTop;
        // The band between the walls: mostly the same for both walls (they pinch together into a slot, they open into
        // an amphitheatre), a little each its own; at two wavelengths. Never wider than the record's rim (+_rWidth),
        // down to (1 - _rNarrow) of it.
        double n = 0.7 * (0.6 * N3(px, py, pz, vl, 64) + 0.4 * N3(px, py, pz, 0.3 * vl, 65))
                   + 0.3 * N3(px + side * SideOffX, py + side * SideOffY, pz + side * SideOffZ, vl, 61);
        double f = n >= 0.0 ? 1.0 + _rWidth * n : 1.0 + _rNarrow * n;
        wt = wt0 * f;
        wf = wf0 * f * (1.0 + _rFloorVary * N3(px, py, pz, 0.7 * vl, 62));
        wf = Math.Min(wf, 0.85 * wt);
        depth = depth0 * (1.0 + _rDepth * N3(px, py, pz, 2.0 * vl, 63));
    }

    /// <summary>The rim's fretting at a sample (m, + = the wall retreats), ramped from nothing at the wall's foot to
    /// all of it at the rim: small amphitheatres and spurs between the side canyons.</summary>
    private double Fret(double px, double py, double pz, double side, double wall, double fromFoot, double wn)
    {
        if (_rFret <= 0.0 || wall <= 1.0)
            return 0.0;
        // Wavelengths from the line's NOMINAL wall wn: a wavelength that varied from sample to sample would rescale the
        // planet-wide lattice under the sample (noise of a planet position divided by a changing length = white noise).
        double qx = px + side * SideOffX, qy = py + side * SideOffY, qz = pz + side * SideOffZ;
        // Three scales: spurs and bays of the whole upper wall, then smaller ones, then the rim's ragged edge.
        // Band-limited (each octave kept only where the samples can draw it) and scaled with the canyon's size.
        double hb = Scratch.Get().HBand;
        double f = _rFret * wall * (0.6 + 0.4 * SizeQ(2.0 * wn + 200.0))
                   * (0.7 * N3(qx, qy, qz, 0.5 * wn, 51) * Keep(0.25 * wn, hb)
                      + 0.23 * N3(qx, qy, qz, 0.16 * wn, 52) * Keep(0.08 * wn, hb)
                      + 0.07 * N3(qx, qy, qz, 0.06 * wn, 53) * Keep(0.03 * wn, hb));
        return f * SmoothStep(-0.05 * wall, 0.6 * wall, fromFoot);
    }

    /// <summary>How much of the width the beds leave goes to the main wall's platforms at a wall's noise position (the
    /// rest is the side canyons' and amphitheatres': the spurs between them reach toward the axis, as in the Grand
    /// Canyon). Varies along the canyon and from wall to wall.</summary>
    private double MainShare(double qx, double qy, double qz, double wTop) =>
        Math.Clamp(_rMainShare + 0.35 * N3(qx, qy, qz, 2.5 * wTop, 64), 0.05, 0.9);

    /// <summary>The per-thread working arrays of a sample (SurfaceRelief, BuildWall): every chunk task and the main
    /// thread have their own; nothing in them outlives the call that fills them.</summary>
    private sealed class Scratch
    {
        [ThreadStatic] private static Scratch _t;
        public readonly double[] BTop = new double[MaxBeds], BTan = new double[MaxBeds], BF = new double[MaxBeds],
            BFl = new double[MaxBeds], BBench = new double[MaxBeds], BBeta = new double[MaxBeds], BV = new double[MaxBeds], BBot = new double[MaxBeds];
        public readonly int[] BCl = new int[MaxBeds], BFk = new int[MaxBeds];
        public readonly double[] WTab = new double[MaxBeds * 7], NTab = new double[MaxBeds * 7], Cones = new double[MaxBeds * 4];
        public readonly double[] WTab2 = new double[MaxBeds * 7], NTab2 = new double[MaxBeds * 7], Cones2 = new double[MaxBeds * 4];
        public readonly double[] WTab3 = new double[MaxBeds * 7], NTab3 = new double[MaxBeds * 7], Cones3 = new double[MaxBeds * 4];
        public readonly Gully[] Near = new Gully[GullyCandidates];
        public readonly double[] NearT = new double[GullyCandidates], NearD = new double[GullyCandidates];
        /// <summary>Stage 6 lot 2: the sample spacing the relief is band-limited to for the call in progress (m, BandH).</summary>
        public double HBand = FineH;
        /// <summary>GullyCount's cells each way per tier, for the GullyNth calls that follow it.</summary>
        public readonly int[] GHalf = { 1, 1, 1 };
        public static Scratch Get() => _t ??= new Scratch();
    }

    /// <summary>Stage 6 lot 2 (band-limited relief): the finest level's band. Its 25 m grid is refined to a 6.2 m sub-grid
    /// where the canyon needs it, so every exact sample (grid or sub-grid, mesh or collision) is band-limited alike to
    /// this, whatever the cell, and so is a coarser grid (BandH). The same on every machine, client and server.</summary>
    private const double FineH = 6.0;

    /// The coarse levels keep the fine band too: a coarse grid must see the canyon at least as deep as the fine one (its
    /// walls widened by the coarse shift, never a side canyon filled in), or a far chunk could stand over a near one.
    private static double BandH(double vtxSpacing) => FineH;

    /// <summary>The floor's cells (never refined): the finest grid's spacing at Tarsis 3 (n8192, ~25 m). The wash
    /// (Gorge) is band-limited to it.</summary>
    private const double FloorH = 25.0;

    /// <summary>How much of a feature of [param width] (m) a surface band-limited to [param h] keeps: none under
    /// 1.5 h, all past 3 h (a grid of h cannot draw it without aliasing).</summary>
    private static double Keep(double width, double h) => SmoothStep(1.5 * h, 3.0 * h, width);

    /// <summary>A canyon's size share (0 a 1 km wide canyon, 1 from 3 km): small canyons get simple walls (few, large side
    /// canyons, less fretting), large ones the rich dissection.</summary>
    private static double SizeQ(double wTop) => SmoothStep(1000.0, 3000.0, wTop);

    /// <summary>The walls' fine plan noise (m, the hand-made canyon's 22-90 m octaves), each wall its own.</summary>
    private double Fine(double px, double py, double pz, double side)
    {
        if (_rFineA <= 0.0)
            return 0.0;
        double qx = px + side * SideOffX, qy = py + side * SideOffY, qz = pz + side * SideOffZ;
        double hb = Scratch.Get().HBand;
        return _rFineA * (0.65 * N3(qx, qy, qz, _rFineLen, 81) * Keep(0.5 * _rFineLen, hb)
                          + 0.35 * N3(qx, qy, qz, 0.35 * _rFineLen, 82) * Keep(0.175 * _rFineLen, hb));
    }

    /// <summary>The inner canyon of a station (the relief's "inner_*" terms): a wide line (width_top over depth past
    /// inner_ratio_lo) is drawn as an outer terraced canyon holding a narrow inner one of the hand-made canyon's
    /// proportions (inner_width x its depth rim to rim, inner_floor x its depth of floor), its share of the depth falling
    /// to inner_share_min at inner_ratio_hi; a narrow line is its inner canyon alone. Out: the inner depth, its rim and
    /// floor half-widths, the outer floor's half-width (the platform round the inner rim), the inner axis' offset.</summary>
    private void Inner(Line l, double s, double wt, double depth, double wTop, double wGeo, double px, double py,
                       double pz, out double di, out double wi, out double wfi, out double wfo, out double mi)
    {
        // wGeo: the station's rim to rim (the ratio that decides the inner canyon), wTop: the wavelengths' (the same for
        // a line of constant fields).
        double r = wGeo / Math.Max(depth, 1.0);
        double fi = _rInRatioLo <= 0.0 ? 1.0 : Lerp(1.0, _rInShareMin, SmoothStep(_rInRatioLo, _rInRatioHi, r));
        di = fi * depth;
        // The inner gorge's width varies too: from a slot to its full width.
        double gv = 0.45 + 0.55 * Smooth01(0.5 + 0.8 * N3(px, py, pz, 1.2 * wTop, 66));
        wi = Math.Min(0.5 * _rInWidth * di * gv, wt);
        wfi = Math.Min(0.5 * _rInFloor * di, 0.8 * wi);
        double open = _rInShareMin < 1.0 ? Math.Clamp((1.0 - fi) / (1.0 - _rInShareMin), 0.0, 1.0) : 0.0;
        // The platform's width varies along the canyon (and from wall to wall: px.. already carry the side offset).
        double pv = Smooth01(0.5 + 0.9 * (0.65 * N3(px, py, pz, 3.0 * wTop, 91) + 0.35 * N3(px, py, pz, wTop, 93)));
        wfo = Math.Min(wi + _rInPlatform * pv * Math.Max(wt - wi, 0.0) * open, 0.9 * wt);
        double len = Math.Max(6.0 * (l.Prof ? l.WiNom : wi), 300.0);
        mi = _rInMeander * Math.Max(wfo - wi, 0.0)
             * (0.7 * Value1(s / len, l.Id * 31 + 11) + 0.3 * Value1(s / (0.38 * len), l.Id * 31 + 12));
    }

    /// <summary>The station of a sample at (s, u) with its inner canyon, and the wall it belongs to: [param side] (+1 /
    /// -1), [param a] its distance from the line's axis toward that wall (m; negative across the axis), the rim, floor
    /// and depth with their variation (Vary), the inner canyon (Inner).
    /// Each wall has its own noise (rim, platform, beds, side features), so the surface changes of wall along one line
    /// in the plan, and nothing but flat floor may stand on that line. With no inner canyon it is the line's axis. With
    /// one, the axis lies on the platform or in an inner wall (the inner canyon wanders off it), and changing of wall
    /// there cut a step as high as the inner wall along the whole canyon, one mesh cell wide: a row of spikes
    /// (2026-12-07). The walls now change on the INNER canyon's axis, the middle of its floor; what places the inner
    /// canyon (its depth, its rim, its floor, its wander) is the same for both walls: read at the axis' own noise
    /// position, from the narrower rim and the narrower platform of the two.</summary>
    private void WallSide(Line l, double s, double u, double px, double py, double pz, double wt0, double wf0,
                          double depth0, double wTop, out double side, out double a, out double wt, out double wf,
                          out double depth, out double di, out double wi, out double wfi, out double wfo, out double mi)
    {
        side = u >= 0.0 ? 1.0 : -1.0;
        a = Math.Abs(u);
        Vary(px, py, pz, side, wt0, wf0, depth0, wTop, out wt, out wf, out depth);
        if (l.Prof)
            depth = depth0;
        double wGeo = l.Prof ? 2.0 * wt0 : wTop;
        if (_rInRatioLo <= 0.0)
        {
            Inner(l, s, wt, depth, wTop, wGeo, px + side * SideOffX, py + side * SideOffY, pz + side * SideOffZ,
                  out di, out wi, out wfi, out wfo, out mi);
            return;
        }
        Vary(px, py, pz, -side, wt0, wf0, depth0, wTop, out double wtB, out double wfB, out _);
        Inner(l, s, Math.Min(wt, wtB), depth, wTop, wGeo, px, py, pz, out di, out wi, out wfi, out _, out _);
        double fi = Lerp(1.0, _rInShareMin, SmoothStep(_rInRatioLo, _rInRatioHi, wGeo / Math.Max(depth, 1.0)));
        double open = _rInShareMin < 1.0 ? Math.Clamp((1.0 - fi) / (1.0 - _rInShareMin), 0.0, 1.0) : 0.0;
        wfo = Platform(wi, wt, open, wTop, px + side * SideOffX, py + side * SideOffY, pz + side * SideOffZ);
        double wfoB = Platform(wi, wtB, open, wTop, px - side * SideOffX, py - side * SideOffY, pz - side * SideOffZ);
        // The wander's wavelength from the station's NOMINAL inner width (its noise at its mean), never from the
        // sample's: a wavelength that changes from sample to sample slides the noise under it (the inner canyon
        // jumped sideways by metres between two samples half a metre apart).
        double d0 = Math.Max(depth0, 1.0);
        double wiN = Math.Min(0.5 * _rInWidth * d0 * 0.725
                              * Lerp(1.0, _rInShareMin, SmoothStep(_rInRatioLo, _rInRatioHi, wGeo / d0)), wt0);
        double len = Math.Max(6.0 * (l.Prof ? l.WiNom : wiN), 300.0);
        mi = _rInMeander * Math.Max(Math.Min(wfo, wfoB) - wi, 0.0)
             * (0.7 * Value1(s / len, l.Id * 31 + 11) + 0.3 * Value1(s / (0.38 * len), l.Id * 31 + 12));
        if ((u - mi >= 0.0 ? 1.0 : -1.0) != side)
        {
            side = -side;
            wt = wtB;
            wf = wfB;
            wfo = wfoB;
        }
        a = side * u;
    }

    /// <summary>The outer floor's half-width of one wall (the platform round the inner rim; Inner's wfo), at that wall's
    /// noise position.</summary>
    private double Platform(double wi, double wt, double open, double wTop, double qx, double qy, double qz)
    {
        double pv = Smooth01(0.5 + 0.9 * (0.65 * N3(qx, qy, qz, 3.0 * wTop, 91) + 0.35 * N3(qx, qy, qz, wTop, 93)));
        return Math.Min(wi + _rInPlatform * pv * Math.Max(wt - wi, 0.0) * open, 0.9 * wt);
    }

    /// <summary>The plan read through a multi-octave warp (s, u moved by noise of the planet position, wavelengths from
    /// the nominal wall wn): no outline is a straight segment, spurs and alcove heads come out as lobes.</summary>
    private void PlanWarp(double px, double py, double pz, double wn, ref double s, ref double u)
    {
        if (_rWarp <= 0.0)
            return;
        double a = _rWarp * wn;
        double k2 = Keep(0.085 * wn, Scratch.Get().HBand);
        s += a * (0.7 * N3(px, py, pz, 0.5 * wn, 94) + 0.3 * k2 * N3(px, py, pz, 0.17 * wn, 95));
        u += a * (0.7 * N3(px, py, pz, 0.5 * wn, 97) + 0.3 * k2 * N3(px, py, pz, 0.17 * wn, 98));
    }

    /// <summary>A side feature of a line: a side canyon to the floor (kind 0), a hanging alcove (1), a bay with a
    /// butte (2). In the line's frame (s, u): mouth (S, U), unit axis (Es, Eu), length L; floor half-width Wg at the
    /// mouth (half that at the head), its walls' width Ww; its floor rises from G0 of the depth (0 = the main floor)
    /// to the ground at its head; the butte's top radius and lobe phase.</summary>
    private struct Gully
    {
        public int Kind;
        public double S, U, Es, Eu, L, Wg, Ww, G0, Rise, Rtop, Phase, Curve;
    }

    /// <summary>How many candidate features GullyNth enumerates for a sample of line l, and per tier how many cells
    /// each way of the sample's own (Scratch.GHalf): every cell whose feature can reach the sample, from the feature's
    /// extent along the canyon (its length, its bow, its floor) plus [param reach] (m: its walls' width there, the
    /// crack clearance...). Three cells per tier, whatever the canyon, dropped a deep canyon's ravine as the sample
    /// passed a cell's edge while the ravine's wall still stood under it: a step of hundreds of metres (2026-12-07).</summary>
    private int GullyCount(Line l, double wt0, double wf0, double wTop, double reach)
    {
        var half = Scratch.Get().GHalf;
        double wn = 1.3 * Math.Max(Wn(l, wt0, wf0), wt0 - wf0);
        double wf = 1.3 * wf0;
        int n = 0;
        for (int tier = 0; tier < 3; tier++)
        {
            double along = tier == 0 ? 4.4 * wn + 0.3 * wf : (tier == 1 ? 1.0 * wn : 1.1 * wn);
            half[tier] = Math.Clamp((int)Math.Ceiling((along + Math.Max(reach, 0.0)) / CellOf(tier, wTop)) + 1, 1, GullyHalfMax);
            n += 2 * half[tier] + 1;
        }
        return n;
    }

    /// <summary>The it-th candidate feature that may reach abscissa s (GullyCount's enumeration: the big ones of the
    /// cells round s, then the small alcoves and the ravines of their own finer cells).</summary>
    private bool GullyNth(Line l, int it, double s, double side, double wt0, double wf0, double wTop, double depth0,
                          out Gully g)
    {
        var half = Scratch.Get().GHalf;
        int tier = 0;
        while (tier < 2 && it >= 2 * half[tier] + 1)
        {
            it -= 2 * half[tier] + 1;
            tier++;
        }
        double c = CellOf(tier, wTop);
        long k = (long)Math.Floor(s / c) - half[tier] + it;
        if (l.GC != null && Math.Abs(l.WTopKey - wTop) < 1e-9)
        {
            long idx = k - l.GK0[tier];
            if (idx >= 0 && 2 * idx + 1 < l.GC[tier].Length)
            {
                g = l.GC[tier][2 * idx + (side > 0.0 ? 1 : 0)];
                if (g.Kind < 0)
                    return false;
                g.Ww = _natPerM * Math.Max(depth0, 0.0);
                return FadeGully(l, ref g, depth0);
            }
        }
        return GullyAt(l, tier, k, side, wt0, wf0, wTop, depth0, out g) && FadeGully(l, ref g, depth0);
    }

    /// <summary>Stage 6 lot 2: a side feature narrower than the samples can draw (Keep of its mouth's width at the
    /// call's band) or on a shallow stretch of its canyon (its depth under 0.25 .. 0.6 of the line's own) is raised
    /// toward the ground (its floor's share G0 toward 1): shallow ends are smooth, not a comb of notches. False when
    /// nothing of it is left.</summary>
    private bool FadeGully(Line l, ref Gully g, double depth0)
    {
        double dref = l.Prof ? l.DNom : l.DMax;
        double f = Keep(2.0 * g.Wg, Scratch.Get().HBand) * SmoothStep(0.25, 0.6, depth0 / Math.Max(dref, 1.0));
        if (f < 0.02)
            return false;
        if (f < 1.0)
            g.G0 = 1.0 - f * (1.0 - g.G0);
        return true;
    }

    /// <summary>Every side feature of line l over its pieces' abscissa (its widths are the same at every vertex: the
    /// pack's fields), so that a sample reads them instead of hashing them again. Ww is set at the sample (depth).</summary>
    private void GullyCache(Line l)
    {
        double wTop = l.WTopKey;
        l.GK0 = new long[3];
        l.GC = new Gully[3][];
        for (int tier = 0; tier < 3; tier++)
        {
            double c = CellOf(tier, wTop);
            long k0 = (long)Math.Floor(l.Al[0] / c) - 2;
            long k1 = (long)Math.Floor(l.Al[l.Al.Length - 1] / c) + 2;
            long nk = Math.Max(k1 - k0 + 1, 0);
            if (nk > 4096)
            {
                l.GC = null;
                return;
            }
            l.GK0[tier] = k0;
            var arr = new Gully[2 * nk];
            for (long k = 0; k < nk; k++)
                for (int sd = 0; sd < 2; sd++)
                {
                    if (!GullyAt(l, tier, k0 + k, sd == 1 ? 1.0 : -1.0, l.Wt[0], l.Wf[0], wTop, 0.0, out Gully g))
                        g.Kind = -1;
                    arr[2 * k + sd] = g;
                }
            l.GC[tier] = arr;
        }
    }

    /// <summary>Cells of the small alcoves and of the ravines (share of width_top) and the shares of them that hold one.</summary>
    private const double MinorCell = 0.33, MinorShare = 0.6, RavineCell = 0.14, RavineShare = 0.75;
    /// <summary>The most cells each way of the sample's a tier is searched (GullyCount), and the most candidates.</summary>
    private const int GullyHalfMax = 12;
    private const int GullyCandidates = 3 * (2 * GullyHalfMax + 1);

    private double CellOf(int tier, double wTop) => tier switch
    {
        0 => Math.Max(_rGullyCell * wTop * (1.6 - 0.6 * SizeQ(wTop)), 400.0),
        1 => Math.Max(MinorCell * wTop, 250.0),
        _ => Math.Max(RavineCell * wTop, 150.0),
    };

    private bool GullyAt(Line l, int tier, long k, double side, double wt0, double wf0, double wTop, double depth0,
                         out Gully g)
    {
        g = default;
        long hs = l.Id * 1000003L + (side > 0.0 ? 17 : 29) + tier * 7777L;
        double hk = Hash(hs, k, 1);
        double share = tier == 0 ? _rGullyShare : (tier == 1 ? MinorShare : RavineShare) * Math.Min(_rGullyShare / 0.9, 1.0);
        // Stage 6 lot 2: fewer side features on small canyons (a 1 km canyon: half its side canyons, a quarter of its
        // alcoves, a tenth of its ravines; all of them from 3 km).
        double sq = SizeQ(wTop);
        share *= tier == 0 ? 0.5 + 0.5 * sq : (tier == 1 ? 0.25 + 0.75 * sq : 0.1 + 0.9 * sq);
        if (hk >= share)
            return false;
        double c = CellOf(tier, wTop);
        double sk = (k + 0.15 + 0.7 * Hash(hs, k, 2)) * c;
        if (sk < 0.6 * wTop || sk > l.Length - 0.6 * wTop)
            return false;
        // A floor profile line: the feature's proportions from the station at its own mouth (the same for every sample
        // and every tile).
        if (l.Prof)
            ProfAt(l, sk, out _, out _, out wt0, out wf0);
        double q = hk / Math.Max(share, 1e-9);
        g.Kind = tier == 2 ? 4 : tier == 1 ? 3 : q < 0.55 ? 0 : q < 0.85 ? 1 : 2;
        double ang = (tier == 2 ? 3.0 + 25.0 * Hash(hs, k, 3) : 15.0 + 25.0 * Hash(hs, k, 3)) * Math.PI / 180.0;
        // Mostly the head upstream (toward the line's head): a tributary joins its trunk pointing downstream.
        double sg = Hash(hs, k, 4) < (tier == 2 ? 0.5 : 0.7) ? -1.0 : 1.0;
        double cs = CanyonMath.Cos(ang);
        double wn = Math.Max(wt0 - wf0, 1.0);
        double h5 = Hash(hs, k, 5), h6 = Hash(hs, k, 6), h8 = Hash(hs, k, 8);
        // Its walls: the natural wall's width for the depth (the beds at their own angles, no platform).
        g.Ww = _natPerM * Math.Max(depth0, 0.0);
        switch (g.Kind)
        {
            case 0:
                // A side canyon: as deep as the trunk at its mouth, its floor rising late toward a head past the rim.
                g.U = 0.9 * wf0;
                g.L = (wt0 - g.U + wn * (0.15 + 0.25 * h5)) / cs;
                g.Wg = wn * (0.12 + 0.16 * h6);
                g.G0 = 0.0;
                g.Rise = 2.2;
                break;
            case 1:
                // A hanging alcove: an amphitheatre in the upper beds, its floor on a bench of the wall.
                g.U = wf0 + wn * (0.25 + 0.2 * h5);
                g.L = (wt0 + wn * (0.15 + 0.15 * h6) - g.U) / cs;
                g.Wg = wn * (0.15 + 0.15 * h6);
                g.G0 = 0.2 + 0.25 * h8;
                g.Rise = 1.5;
                break;
            case 4:
                // A ravine down the wall to the floor: a narrow floor, a notch through the ledges.
                g.U = 0.95 * wf0;
                g.L = wn * (0.6 + 0.4 * h5) / cs;
                g.Wg = wn * (0.012 + 0.03 * h6);
                g.G0 = 0.0;
                g.Rise = 1.8;
                break;
            case 3:
                // A small alcove scalloping the rim: it cuts the upper beds only.
                g.U = wf0 + wn * (0.5 + 0.2 * h5);
                g.L = (wt0 + wn * (0.04 + 0.1 * h6) - g.U) / cs;
                g.Wg = wn * (0.04 + 0.06 * h6);
                g.G0 = 0.45 + 0.25 * h8;
                g.Rise = 1.3;
                break;
            default:
                // A bay round a butte.
                g.U = 0.9 * wf0;
                g.L = (wt0 - g.U + wn * (0.1 + 0.15 * h5)) / cs;
                g.Wg = wn * (0.32 + 0.12 * h6);
                g.G0 = 0.04 + 0.1 * h8;
                g.Rise = 2.0;
                g.Rtop = wn * (0.05 + 0.06 * Hash(hs, k, 9));
                g.Phase = Hash(hs, k, 10) * Math.PI;
                break;
        }
        // Its axis bows to one side (a share of its length at its middle).
        g.Curve = _rCurve * (Hash(hs, k, 11) - 0.5);
        g.S = sk;
        g.U *= side;
        g.Es = sg * CanyonMath.Sin(ang);
        g.Eu = side * cs;
        return true;
    }

    /// <summary>Where (s, u) stands from gully g: tg along its axis (0 mouth .. 1 head), dg the distance to it (m).</summary>
    private static void GullyDist(in Gully g, double s, double u, out double tg, out double dg)
    {
        double ds = s - g.S, du = u - g.U;
        double proj = ds * g.Es + du * g.Eu;
        double lat = ds * -g.Eu + du * g.Es;
        tg = Math.Clamp(proj / Math.Max(g.L, 1e-6), 0.0, 1.0);
        double qa = proj - tg * g.L;
        double ql = lat - g.Curve * g.L * CanyonMath.Sin(Math.PI * tg);
        dg = Math.Sqrt(qa * qa + ql * ql);
    }

    private static double GullyRise(in Gully g, double tg) => g.G0 + (1.0 - g.G0) * CanyonMath.Pow(tg, g.Rise);


    /// <summary>The line's frame at local (x, y): the abscissa s, the signed distance to the meandering axis u, the
    /// nominal station (rim and floor half-widths, depth) and width_top. False when the line is out of reach.</summary>
    private bool Frame(Line l, double x, double y, out double s, out double u, out double wt0, out double wf0,
                       out double depth0, out double wTop, out double d, out double fz, out double cap)
    {
        s = u = wt0 = wf0 = depth0 = wTop = d = 0.0;
        fz = double.NaN;
        cap = double.PositiveInfinity;
        if (x < l.MinX || x > l.MaxX || y < l.MinY || y > l.MaxY)
            return false;
        NearestSigned(l, x, y, out d, out double signed, out int seg, out double t);
        s = Along(l, x, y, seg, t);
        if (PastJunction(l, s) || PastTrunk(l, s, x, y))
            return false;
        Station(l, seg, t, s, out wt0, out wf0, out depth0, out fz, out cap);
        // The wavelengths' width: the station's for a line of constant fields, the line's nominal one otherwise.
        wTop = l.Prof ? l.WTopKey : 2.0 * wt0;
        u = signed - Meander(l, s, wTop);
        return true;
    }

    /// <summary>The inner gorge across the floor at (s, u): how deep it cuts (m), and the dry wash's weight (0..1).</summary>
    private double Gorge(Line l, double s, double u, double wf0, double depth0, double shift, double wfLen, out double wash)
    {
        wash = 0.0;
        if (_rGorge <= 0.0 || wf0 <= 20.0)
            return 0.0;
        // wfLen: the floor half-width its wavelengths follow (wf0 itself for a line of constant fields).
        double len = Math.Max(4.4 * wfLen, 300.0);
        // Its depth, its bottom's width and its banks vary along the canyon: a channel, not a road.
        double vd = 0.5 + 0.5 * Value1(s / (2.3 * len), l.Id * 31 + 9);
        double vb = 0.5 + 0.5 * Value1(s / (1.7 * len), l.Id * 31 + 10);
        double gd = Math.Clamp(_rGorge * depth0, 0.0, 80.0) * (0.45 + 0.55 * vd);
        double bh = Math.Clamp(0.1 * wf0, 8.0, 45.0) * (0.5 + 1.0 * vb);
        // The floor is not refined: its cells are the finest grid's (~25 m, FloorH). A wash narrower than they can draw
        // is faded out, its cut AND its pale colour (else a vertex in, the next out: pyramids and pale triangles).
        double keepF = Keep(2.0 * bh, Math.Max(Scratch.Get().HBand, FloorH));
        // Its pale colour is kept a little further (half the band): a soft line, the cut gone.
        double keepC = Keep(2.0 * bh, Math.Max(Scratch.Get().HBand, 0.5 * FloorH));
        gd *= keepF;
        // Soft banks (a wash cut in alluvium, not a gorge in rock): 3 to 6 times its depth wide.
        double gh = bh + gd * (3.0 + 3.0 * (1.0 - vb));
        double room = Math.Max(0.85 * wf0 - gh, 0.0);
        double ug = room * (0.75 * Value1(s / len, l.Id * 31 + 7) + 0.25 * Value1(s / (0.41 * len), l.Id * 31 + 8));
        double r = Math.Max(Math.Abs(u - ug) - shift, 0.0);
        if (r <= bh)
        {
            wash = (1.0 - Smooth01(r / bh) * 0.4) * keepC;
            return gd;
        }
        if (r >= gh || gd <= 0.0)
            return 0.0;
        double ub = (r - bh) / (gh - bh);
        wash = 0.6 * (1.0 - ub) * keepC;
        return gd * (1.0 - Smooth01(ub));
    }

    private static double Smooth01(double t)
    {
        t = Math.Clamp(t, 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }

    /// <summary>The wall of a station from the floor zf up to the ground top: the beds' faces and benches as two
    /// tables (x from the floor's edge → z), main (the platforms take the width the beds leave, to [param wall]) and
    /// natural (no platform: the side canyons'), and the talus cones at the main wall's cliff feet. Noise read at the
    /// planet position (qx, qy, qz) of the wall's side. Returns the number of faces.</summary>
    private int Pass1(double zf, double top, double wn, double qx, double qy, double qz)
    {
        int n = _share.Length;
        if (n == 0 || top <= zf)
            return 0;
        // Pass 1: the beds exposed between zf and top, their face's angle and widening, their bench and its weight.
        var sc = Scratch.Get();
        Span<double> bTop = sc.BTop, bTan = sc.BTan, bF = sc.BF, bFl = sc.BFl, bBench = sc.BBench, bBeta = sc.BBeta,
                     bV = sc.BV;
        Span<int> bCl = sc.BCl, bFk = sc.BFk;
        Span<double> tops = stackalloc double[n + 1];
        LayerAt(zf, out long c, out int i, out _, out _);
        CycleTops(c, tops);
        double rl = Math.Max(_rRetreatLen * wn, 40.0);
        int m = 0;
        double z = zf;
        double cliffW = 0.0, softW = 0.0, betaSum = 0.0, benchSum = 0.0;
        while (z < top && m < MaxBeds)
        {
            double lt = tops[i], lb = tops[i + 1];
            int ci = i;
            long gi = c * n + ci;
            if (i == 0)
            {
                c -= 1;
                CycleTops(c, tops);
                i = n - 1;
            }
            else
            {
                i -= 1;
            }
            double layerTop = Math.Min(lt, top);
            double te = layerTop - z;
            if (te <= 0.0)
                continue;
            bool cliff = _kind[ci] == KindCliff;
            int fk = (int)(((gi % 997) + 997) % 997);
            double tn = _tan[ci];
            double f = 1.0, fl = 0.0;
            // ONE noise per bed (the cost of a sample is mostly these): a cliff's slumps (high) and talus cones (low), a
            // soft bed's retreat; the platform on its top widens with it.
            double nv = N3(qx, qy, qz, cliff ? _rSlumpLen : rl, (cliff ? 100 : 2300) + fk);
            if (cliff)
            {
                if (_rSlumpShare > 0.0)
                {
                    double sl = SmoothStep(1.0 - _rSlumpShare, 1.0 - _rSlumpShare + 0.15, 0.5 + 0.5 * nv);
                    if (sl > 0.0)
                        tn = CanyonMath.Tan(Lerp(CanyonMath.Atan(tn), CanyonMath.Atan(Math.Min(_rSlumpTan, tn)), sl));
                }
                if (_rFluteA > 0.0)
                    fl = _rFluteA * N3(qx, qy, qz, _rFluteLen, 1200 + fk);
            }
            else if (_rRetreat > 0.0)
            {
                // Each soft bed retreats by its own amount along the canyon: the bands are never parallel rings.
                f = Math.Max(1.0 + _rRetreat * nv, 0.2);
                if (_rRetreat2 > 0.0)
                    f = Math.Max(f + _rRetreat2 * N3(qx, qy, qz, _rRetreatLen2, 2600 + fk), 0.2);
            }
            double w = Math.Max(te / tn * f + fl, 0.3 * te / tn);
            if (cliff)
                cliffW += w;
            else
                softW += w;
            double bench = 0.0, beta = 0.0;
            if (layerTop < top)
            {
                // A bench appears gradually as the ground rises over its bed's top (no jump in the rim's place).
                double expo = SmoothStep(0.0, 30.0, top - layerTop);
                bench = _benchShare[ci] * (lt - lb) * expo * _rBenchScale;
                // The platforms: a few beds, the same everywhere (a hash of the bed), mostly on hard beds' tops.
                double hb = Hash(_seed + 811, gi, 3);
                beta = (0.05 + 4.0 * CanyonMath.Pow(hb, 6.0)) * (cliff ? 1.6 : 0.5) * expo;
                if (_rBenchVary > 0.0)
                    beta *= Math.Max(1.0 + _rBenchVary * nv, 0.05);
                softW += bench;
                benchSum += bench;
                betaSum += beta;
            }
            bTop[m] = layerTop;
            bTan[m] = tn;
            bF[m] = f;
            bFl[m] = fl;
            bBench[m] = bench;
            bBeta[m] = beta;
            bCl[m] = cliff ? 1 : 0;
            bFk[m] = fk;
            bV[m] = nv;
            sc.BBot[m] = z;
            m++;
            z = layerTop;
        }
        return m;
    }

    /// <summary>Pass 2 of a wall walk over the beds Pass1 found (sc.B*), from zStart (a bed's middle or its foot) up to
    /// top: the main table (its platforms and talus take mainShare of the width the beds leave to [param wall]), the
    /// natural one, and the main wall's talus cones. Two walls of one station (the inner canyon's natural wall from the
    /// true floor, the outer wall from the platform) share one Pass1: their beds and noise are the same.</summary>
    /// <summary>The height (m) of the walk's first bed left above its start over which its bench comes in.</summary>
    private const double FootBedM = 8.0;
    /// <summary>The benches' summed weight (Pass1's beta) from which the wall is laid out round its platforms: the
    /// smallest a fully exposed bench has.</summary>
    private const double BenchInBeta = 0.025;

    private int Pass2(int m, double zStart, double top, double wall, double mainShare, Span<double> wtab, Span<double> ntab,
                      Span<double> cones, out int nCones)
    {
        nCones = 0;
        var sc = Scratch.Get();
        Span<double> bTop = sc.BTop, bTan = sc.BTan, bF = sc.BF, bFl = sc.BFl, bBench = sc.BBench, bBeta = sc.BBeta,
                     bV = sc.BV, bBot = sc.BBot;
        Span<int> bCl = sc.BCl;
        int j0 = 0;
        while (j0 < m && bTop[j0] <= zStart)
            j0++;
        double cliffW = 0.0, softW = 0.0, betaSum = 0.0, benchSum = 0.0;
        // The bed the walk starts in keeps as much of its bench as of itself stands above zStart (FootBedM): a floor
        // rising along the canyon leaves a bed little by little, its bench with it — not all at once, which moved the
        // whole wall above it by its width (a straight step across the wall, 10 to 40 m high).
        double k0 = j0 < m ? SmoothStep(0.0, FootBedM, bTop[j0] - Math.Max(bBot[j0], zStart)) : 1.0;
        for (int j = j0; j < m; j++)
        {
            double te = bTop[j] - Math.Max(bBot[j], zStart);
            double w = Math.Max(te / bTan[j] * bF[j] + bFl[j], 0.3 * te / bTan[j]);
            double kj = j == j0 ? k0 : 1.0;
            if (bCl[j] == 1)
                cliffW += w;
            else
                softW += w;
            softW += bBench[j] * kj;
            benchSum += bBench[j] * kj;
            betaSum += bBeta[j] * kj;
        }
        double zf = zStart;
        double hb = sc.HBand;
        double left = wall - cliffW - softW;
        double softNat = softW - benchSum;
        double scale = 1.0;
        if (left < 0.0)
        {
            scale = softW > 1e-9 ? Math.Clamp((wall - cliffW) / softW, 0.25, 1.0) : 1.0;
            left = 0.0;
        }
        else
        {
            // No bench exposed (a shallow cut inside one bed): the slopes take the width, as in stage 2. The first bench
            // comes in gradually (BenchInBeta): the width passes from the slopes to the platforms as it appears.
            double e = Math.Clamp(betaSum / BenchInBeta, 0.0, 1.0);
            if (e < 1.0)
            {
                double alone = softW > 1e-9 ? Math.Clamp((wall - cliffW) / softW, 1.0, 8.0) : 1.0;
                scale = Lerp(alone, 1.0, e);
                left *= e;
            }
        }
        // Pass 2: the two tables, each [x0, z0, te, fw, bench, mantle, cliff] per face.
        double xm = 0.0, xn = 0.0, zm = zf, zn = zf;
        int nf = 0;
        for (int j = j0; j < m; j++)
        {
            double kj = j == j0 ? k0 : 1.0;
            double extra = betaSum > 1e-9 ? (1.0 - _rSlopeTake) * mainShare * left * bBeta[j] * kj / betaSum : 0.0;
            // The slopes take the rest of the main wall's share, each by its own width: longer, gentler talus.
            double slopeK = bCl[j] == 0 && softNat > 1e-9 ? 1.0 + _rSlopeTake * mainShare * left / softNat : 1.0;
            for (int t = 0; t < 2; t++)
            {
                Span<double> tab = t == 0 ? wtab : ntab;
                double x0 = t == 0 ? xm : xn;
                double z0 = t == 0 ? zm : zn;
                double te = Math.Max(bTop[j] - z0, 0.0);
                double fw = te <= 0.0 ? 0.0 : Math.Max(te / bTan[j] * bF[j] + bFl[j], 0.3 * te / bTan[j]);
                if (bCl[j] == 0)
                    fw *= scale * (t == 0 ? slopeK : 1.0);
                else if (te > 0.0)
                    // A cliff no narrower than two of the finest cells (the grid draws it, no blade), reached as it rises
                    // out of the floor or under the rim: a cliff of no height takes no width.
                    fw = hb > 0.0 ? Math.Max(fw, 2.0 * hb * SmoothStep(0.0, 2.0 * hb, te)) : fw;
                double bw = bBench[j] * kj * scale + (t == 0 ? extra : 0.0);
                bw *= Keep(bw, hb);
                double mant = Math.Min(bw * _rBenchTilt, 0.35 * (j + 1 < m ? Math.Max(bTop[j + 1] - bTop[j], 0.0) : 0.0));
                int o = nf * 7;
                tab[o] = x0;
                tab[o + 1] = z0;
                tab[o + 2] = te;
                tab[o + 3] = fw;
                tab[o + 4] = bw;
                tab[o + 5] = mant;
                tab[o + 6] = bCl[j];
                if (t == 0)
                {
                    xm = x0 + fw + bw;
                    zm = bTop[j] + mant;
                    if (bCl[j] == 1 && _rConeShare > 0.0 && te > 2.0 && nCones < MaxBeds)
                    {
                        double cc = SmoothStep(1.0 - _rConeCover, 1.0 - _rConeCover + 0.25, 0.5 - 0.5 * bV[j]);
                        double ch = _rConeShare * te * cc;
                        if (ch > 1.0)
                        {
                            int co = nCones * 4;
                            cones[co] = x0;
                            cones[co + 1] = z0;
                            cones[co + 2] = ch;
                            cones[co + 3] = te / Math.Max(fw, 1e-6);
                            nCones++;
                        }
                    }
                }
                else
                {
                    xn = x0 + fw + bw;
                    zn = bTop[j] + mant;
                }
            }
            nf++;
        }
        return nf;
    }

    private int BuildWall(double zf, double top, double wall, double wn, double mainShare, double qx, double qy, double qz,
                          Span<double> wtab, Span<double> ntab, Span<double> cones, out int nCones)
    {
        nCones = 0;
        if (_share.Length == 0 || top <= zf)
            return 0;
        int m = Pass1(zf, top, wn, qx, qy, qz);
        return Pass2(m, zf, top, wall, mainShare, wtab, ntab, cones, out nCones);
    }

    /// <summary>A wall table's altitude at x (m from the floor's edge): the floor below 0, a cliff face straight, a
    /// slope concave, a bench rising toward the cliff behind it; past the last face the ground (top) rising like a
    /// cliff. band: what x falls on.</summary>
    private double WallZ(Span<double> tab, int nf, double zf, double top, double x, out int band)
    {
        band = BandFloor;
        if (x <= 0.0 || nf == 0)
            return zf;
        for (int j = 0; j < nf; j++)
        {
            int o = j * 7;
            double x0 = tab[o], z0 = tab[o + 1], te = tab[o + 2], fw = tab[o + 3], bw = tab[o + 4], mant = tab[o + 5];
            if (x <= x0 + fw)
            {
                double u = fw > 1e-9 ? (x - x0) / fw : 1.0;
                bool cliff = tab[o + 6] > 0.5;
                if (!cliff)
                    u = CanyonMath.Pow(u, _talusExp);
                else if (_rEase > 0.0)
                    u = Lerp(u, Smooth01(u), _rEase); // the cliff's foot and top eased, not sharp corners
                band = cliff ? BandCliff : BandSlope;
                return z0 + te * u;
            }
            if (x <= x0 + fw + bw)
            {
                double u = bw > 1e-9 ? (x - x0 - fw) / bw : 1.0;
                band = BandBench;
                return z0 + te + mant * u * u;
            }
        }
        int last = (nf - 1) * 7;
        double xe = tab[last] + tab[last + 3] + tab[last + 4];
        double ze = tab[last + 1] + tab[last + 2] + tab[last + 5];
        band = BandAbove;
        return Math.Max(ze, top) + (x - xe) * AboveRimRise;
    }

    /// <summary>The inverse: the first x (m from the floor's edge) at which a wall table reaches altitude z.</summary>
    private double WallX(Span<double> tab, int nf, double z)
    {
        double xe = 0.0;
        for (int j = 0; j < nf; j++)
        {
            int o = j * 7;
            double x0 = tab[o], z0 = tab[o + 1], te = tab[o + 2], fw = tab[o + 3], bw = tab[o + 4];
            if (z <= z0)
                return x0;
            if (z <= z0 + te)
            {
                double u = te > 1e-9 ? (z - z0) / te : 1.0;
                if (tab[o + 6] < 0.5)
                    u = CanyonMath.Pow(u, 1.0 / _talusExp);
                return x0 + fw * u;
            }
            xe = x0 + fw + bw;
        }
        return xe;
    }

    /// <summary>The talus cones of a wall (Pass2's: foot x, base altitude, height, the cliff's slope) over the surface
    /// under them at x (m from the wall's foot, negative on the floor), [param under] its altitude there, [param
    /// floorHalf] the floor's half-width: the highest cone's altitude, -INF when none stands above the surface.
    /// A cone was cut where it ended: at the wall's foot (the floor took over: a step of the cone's height all along
    /// the foot) and half its height under its cliff's base (a step down to whatever lay under it). Each was a row of
    /// teeth in the mesh (2026-12-07). A cone now thins out instead: under its cliff's base, from all of it at the
    /// base to nothing half its height lower; on the floor, to nothing ConeToeShare of the floor's half-width from
    /// the foot (before the middle of the floor, where the two walls meet: WallSide).</summary>
    private double ConeOver(Span<double> cones, int nc, double x, double under, double floorHalf)
    {
        double best = double.NegativeInfinity;
        double toe = x < 0.0 ? Math.Clamp(1.0 + x / (ConeToeShare * Math.Max(floorHalf, 1.0)), 0.0, 1.0) : 1.0;
        if (toe <= 0.0)
            return best;
        for (int j = 0; j < nc; j++)
        {
            int co = j * 4;
            double ch = cones[co + 2];
            double ax = cones[co] + ch / cones[co + 3];
            if (x > ax)
                continue;
            double zc = cones[co + 1] + ch - (ax - x) * _rConeTan;
            if (zc <= under)
                continue;
            double w = toe * Math.Clamp((zc - (cones[co + 1] - 0.5 * ch)) / (0.5 * ch), 0.0, 1.0);
            if (w > 0.0)
                best = Math.Max(best, under + (zc - under) * w);
        }
        return best;
    }

    /// <summary>How far onto a floor a talus cone of the wall's foot runs out, as a share of the floor's half-width.</summary>
    private const double ConeToeShare = 0.6;

    /// <summary>Over how many of its widths, along a side feature's floor, a bench of the wall comes in.</summary>
    private const double GullyBenchRun = 1.5;

    /// <summary>WallX for a side feature's floor: where its own walls start in the natural wall, for a floor at altitude
    /// z. WallX itself jumps by a bench's whole width when z passes the bench's altitude: a side canyon's walls then
    /// stepped by the next cliff's height on a straight line across it, one mesh cell wide (2026-12-07). Here the bench
    /// is crossed over a span of altitude ([param grade] of its width: the floor's own slope x GullyBenchRun, so that
    /// the bench comes in over GullyBenchRun of its width along the feature; taken from the top of the face under it,
    /// 0.9 of that face at most): continuous, monotone, the same as WallX at the floor and at the rim.</summary>
    private double WallXSoft(Span<double> tab, int nf, double z, double grade)
    {
        double xe = 0.0;
        for (int j = 0; j < nf; j++)
        {
            int o = j * 7;
            double x0 = tab[o], z0 = tab[o + 1], te = tab[o + 2], fw = tab[o + 3], bw = tab[o + 4], mant = tab[o + 5];
            if (z <= z0)
                return x0;
            double zs = z0 + te - Math.Min(0.9 * te, Math.Max(grade * bw - Math.Max(mant, 0.0), 0.0));
            double zt = z0 + te + Math.Max(mant, 0.0);
            if (z <= zt)
            {
                double u = te > 1e-9 ? (Math.Min(z, zs) - z0) / te : 1.0;
                if (tab[o + 6] < 0.5)
                    u = CanyonMath.Pow(u, 1.0 / _talusExp);
                double xs = x0 + fw * u;
                if (z <= zs || zt - zs <= 1e-9)
                    return xs;
                return xs + (x0 + fw + bw - xs) * ((z - zs) / (zt - zs));
            }
            xe = x0 + fw + bw;
        }
        return xe;
    }

    private double SurfaceRelief(Vector3 dir, double x, double y, double h, double shift, out int band,
                                 out double floorShare)
    {
        band = BandAbove;
        floorShare = 0.0;
        double best = double.PositiveInfinity;
        Planet(dir, out double px, out double py, out double pz);
        // Per-thread scratch (no stackalloc: zeroing 15 KB a sample cost more than the relief itself).
        var sc = Scratch.Get();
        Span<double> wtab = sc.WTab, ntab = sc.NTab, cones = sc.Cones;
        Span<Gully> near = sc.Near;
        Span<double> nearT = sc.NearT, nearD = sc.NearD;
        foreach (var l in _lines)
        {
            if (!Frame(l, x, y, out double s, out double u, out double wt0, out double wf0, out double depth0,
                       out double wTop, out _, out double fz, out double cap))
                continue;
            if (depth0 <= 0.0)
                continue;
            PlanWarp(px, py, pz, Wn(l, wt0, wf0), ref s, ref u);
            // The wall this sample belongs to (WallSide), the station and its inner canyon. A floor profile line: no
            // depth variation (the floor is the profile's, monotone), the floor at its altitude where the ground stands
            // above it (the free ends' taper aside).
            WallSide(l, s, u, px, py, pz, wt0, wf0, depth0, wTop, out double side, out double a, out double wt,
                     out double wf, out double depth, out double di, out double wiI, out double wfI, out double wfO,
                     out double mI);
            double zf = l.Prof ? Math.Max(fz, h - cap) : h - depth;
            // The wash and the floor's bumps cut below the floor: a floor profile line fades them out over the last
            // 10 m of wall, so that nothing is carved where the ground stands at or below its floor (its mouth).
            double fadeW = l.Prof ? SmoothStep(0.0, 10.0, h - zf) : 1.0;
            double wall = Math.Max(wt - wf, 1.0);
            double qx = px + side * SideOffX, qy = py + side * SideOffY, qz = pz + side * SideOffZ;
            double wn = Wn(l, wt0, wf0);
            // Which features can reach this sample (bounds from the natural wall's mean width, generous): most samples
            // of a canyon's chunks are plateau or open floor, and need no wall at all. A floor profile line's walls
            // rise as high as the ground stands above its floor.
            double natEst = 1.6 * _natPerM * (l.Prof ? Math.Max(depth, h - zf) : depth) + 50.0;
            double reachX = a - wf - shift;
            bool mainCan = reachX <= Math.Max(wall, natEst) * (1.0 + _rFret) + 10.0;
            int nn = 0;
            for (int it = 0, nIt = GullyCount(l, wt0, wf0, wTop, natEst + shift); it < nIt; it++)
            {
                if (!GullyNth(l, it, s, side, wt0, wf0, wTop, depth0, out Gully g))
                    continue;
                GullyDist(g, s, u, out double tg, out double dg);
                double wg = g.Wg * (1.0 - 0.5 * tg);
                bool cut = dg - wg - shift <= natEst * (1.0 - GullyRise(g, tg));
                bool mesa = g.Kind == 2 && dg <= g.L + g.Wg + g.Rtop + natEst;
                if (!cut && !mesa)
                    continue;
                near[nn] = g;
                nearT[nn] = tg;
                nearD[nn] = dg;
                nn++;
            }
            if (!mainCan && nn == 0)
                continue;
            if (_rInRatioLo <= 0.0 && nn == 0 && reachX < -Math.Max(0.35 * wf, 250.0) - _rFret * wall)
            {
                // The open floor: no wall, no cone, no apron reaches it.
                double zo = zf - Gorge(l, s, u, wf0, depth0, shift, l.Prof ? l.WfNom : wf0, out _) * fadeW;
                if (_rBumpM > 0.0)
                    zo -= _rBumpM * (0.5 + 0.5 * N3(px, py, pz, 140.0, 71)) * fadeW;
                if (zo < best)
                {
                    best = zo;
                    band = BandFloor;
                    floorShare = 1.0;
                }
                continue;
            }
            // The inner canyon (Inner): the outer canyon's floor is its rim platform, at zf, the true floor at zfi.
            double zfi = zf;
            bool inner = _rInRatioLo > 0.0;
            if (inner)
            {
                zf = l.Prof ? zfi + di : h - (depth - di);
                wf = wfO;
                wall = Math.Max(wt - wf, 1.0);
            }
            // The main (outer) wall: walked only where it can matter (not deep on the platform or the inner floor).
            double fine = Fine(px, py, pz, side);
            double xm = a - wf - Fret(px, py, pz, side, wall, a - wf, wn) - fine - shift;
            bool needOuter = !inner || xm > -Math.Max(0.35 * wf, 250.0);
            int nf = 0, nc = 0, mBeds = 0;
            if (inner)
                mBeds = h > zfi ? Pass1(zfi, h, wn, qx, qy, qz) : 0;
            if (needOuter)
                nf = inner ? (h > zf ? Pass2(mBeds, zf, h, wall, MainShare(qx, qy, qz, wTop), wtab, ntab, cones, out nc) : 0)
                           : BuildWall(zf, h, wall, wn, MainShare(qx, qy, qz, wTop), qx, qy, qz, wtab, ntab, cones, out nc);
            int bd = BandFloor;
            double z = needOuter ? WallZ(wtab, nf, zf, h, xm, out bd) : zf;
            double fs = 0.0;
            if (xm < 0.0)
            {
                // The floor: the wash's channel, the floor's own bumps (faded at the wall's foot). With an inner canyon
                // this is its rim platform: no wash there.
                z = zf - (inner ? 0.0 : Gorge(l, s, u, wf0, depth0, shift, l.Prof ? l.WfNom : wf0, out _) * fadeW);
                if (_rBumpM > 0.0)
                    z -= _rBumpM * (0.5 + 0.5 * N3(px, py, pz, 140.0, 71)) * SmoothStep(0.0, 0.3 * Math.Max(wf, 1.0), -xm)
                         * fadeW;
                fs = 1.0;
            }
            // The talus cones at the cliffs' feet, laid on the wall and on the floor at its foot (ConeOver).
            double zFlat = z;
            double zCone = ConeOver(cones, nc, xm, z, wf);
            if (zCone > z)
            {
                z = zCone;
                bd = BandCone;
                fs = 0.0;
            }
            if (_rApron > 0.0 && xm > -Math.Max(0.35 * wf, 1.0))
            {
                // A talus apron at the wall's foot.
                double ha = _rApron * depth * (0.55 + 0.45 * N3(qx, qy, qz, 0.5 * wn, 72));
                double la = Math.Max(0.35 * wf, 1.0);
                double ua = Math.Clamp(-xm / la, 0.0, 1.0);
                // Laid on the floor as it is (its wash, its bumps), nothing past its toe.
                double za = (xm < 0.0 ? zFlat : zf) + ha * (1.0 - ua) * (1.0 - ua);
                if (za > z)
                {
                    z = za;
                    bd = BandCone;
                }
            }
            if (inner && _rInTilt > 0.0 && wfO > wiI + 1.0)
            {
                // The platform is not a shelf: it rises from the inner rim toward the outer wall's foot (its rubble).
                double th = _rInTilt * (depth - di) * (0.6 + 0.4 * N3(qx, qy, qz, 0.5 * wn, 92));
                double ur = Math.Clamp((Math.Abs(u - mI) - wiI) / (wfO - wiI), 0.0, 1.0);
                double zt = zf + th * (xm >= 0.0 ? 1.0 : CanyonMath.Pow(ur, 1.3));
                if (zt > z)
                {
                    z = zt;
                    bd = BandBench;
                }
            }
            if (inner)
            {
                // ONE natural wall from the true floor up to the ground (its beds at their angles, no platform, with its
                // talus cones): the inner canyon's walls (the min with the outer surface ends them at the platform) and
                // the side features' (they cut down to the inner floor).
                ntab = sc.NTab3;
                Span<double> wt3 = sc.WTab3, co3 = sc.Cones3;
                nf = Pass2(mBeds, zfi, h, Math.Max(wt - wfI, 1.0), 0.0, wt3, ntab, co3, out int nc3);
                if (di > 1.0)
                {
                    double ui = u - mI;
                    double sideI = ui >= 0.0 ? 1.0 : -1.0;
                    // Its rim scalloped like the outer one (wavelengths from the line's nominal inner wall).
                    double dw = l.Prof ? l.DNom : depth0;
                    double wnI = Math.Max(0.5 * _rInWidth * dw * _rInShareMin - 0.5 * _rInFloor * dw, 1.0);
                    // The plan noise never brings a wall's foot past the middle of its half of the floor: the two walls
                    // meet on flat floor (WallSide).
                    double xi = Math.Abs(ui) - wfI
                                - Math.Max(Fret(px, py, pz, sideI, Math.Max(wiI - wfI, 1.0), Math.Abs(ui) - wfI, wnI)
                                           + 0.5 * fine, -0.5 * wfI) - shift;
                    double zi = WallZ(wt3, nf, zfi, h, xi, out int bi);
                    if (xi < 0.0)
                    {
                        zi = zfi - Gorge(l, s, ui, Math.Max(wfI, 21.0), di, shift, l.Prof ? l.WfiNom : Math.Max(wfI, 21.0),
                                         out _) * fadeW;
                        bi = BandFloor;
                    }
                    double zConeI = ConeOver(co3, nc3, xi, zi, wfI);
                    bool coneI = zConeI > zi;
                    if (coneI)
                    {
                        zi = zConeI;
                        bi = BandCone;
                    }
                    if (zi < z)
                    {
                        z = zi;
                        bd = bi;
                        fs = xi < 0.0 && !coneI ? 1.0 : 0.0;
                    }
                }
                zf = zfi;
            }
            double natFloor = WallX(ntab, nf, zf);
            double natSpan = WallX(ntab, nf, h) - natFloor;
            double butte = double.NegativeInfinity;
            for (int ig = 0; ig < nn; ig++)
            {
                Gully g = near[ig];
                double tg = nearT[ig], dg = nearD[ig];
                double wg = g.Wg * (1.0 - 0.5 * tg);
                if (dg <= wg + 2.5 * g.Ww + natSpan + 60.0)
                {
                    double zfg = zf + (h - zf) * GullyRise(g, tg);
                    if (zfg < h)
                    {
                        // The floor's slope along the feature (GullyRise's derivative).
                        double gf = (1.0 - g.G0) * g.Rise * CanyonMath.Pow(Math.Max(tg, 1e-6), g.Rise - 1.0) * (h - zf)
                                    / Math.Max(g.L, 1.0);
                        double xg = Math.Max(dg - wg - fine - shift, 0.0)
                                    + WallXSoft(ntab, nf, zfg, Math.Clamp(GullyBenchRun * gf, 0.02, 3.0));
                        double zg = WallZ(ntab, nf, zf, h, xg, out int bg);
                        if (zg < z)
                        {
                            z = zg;
                            bd = bg;
                            fs = 0.0;
                        }
                    }
                }
                if (g.Kind == 2)
                {
                    // The bay's butte: a remnant mesa on the natural wall's beds, lobed.
                    double bend = g.Curve * g.L * CanyonMath.Sin(Math.PI * 0.55);
                    double cs = g.S + 0.55 * g.L * g.Es - bend * g.Eu, cu = g.U + 0.55 * g.L * g.Eu + bend * g.Es;
                    double bs = s - cs, bu = u - cu;
                    double br = Math.Sqrt(bs * bs + bu * bu);
                    double an = CanyonMath.Atan2(bu, bs);
                    double rr = br * (1.0 + 0.4 * CanyonMath.Cos(2.0 * an - g.Phase) + 0.2 * CanyonMath.Cos(3.0 * an + 2.0 * g.Phase)
                                      + 0.1 * CanyonMath.Cos(5.0 * an + g.Phase))
                                + shift + 2.0 * fine;
                    if (rr < g.Rtop + natSpan)
                    {
                        double zb = rr <= g.Rtop ? h : WallZ(ntab, nf, zf, h, natFloor + natSpan - (rr - g.Rtop), out _);
                        butte = Math.Max(butte, zb);
                    }
                }
            }
            if (butte > z)
            {
                // A butte belongs to its side's features: it stands no higher than a natural wall rising from the floor's
                // foot, so it is down on the floor before the canyon's axis, where the other side's features take over
                // (in a deep canyon its skirt reached the axis, cut there as a cliff of the canyon's whole depth).
                double xCap = inner ? Math.Abs(u - mI) - wfI : a - wf;
                butte = Math.Min(butte, WallZ(ntab, nf, zf, h, natFloor + Math.Max(xCap, 0.0), out _));
            }
            if (butte > z)
            {
                z = butte;
                bd = BandSlope;
                fs = 0.0;
            }
            if (z < best)
            {
                best = z;
                band = bd;
                floorShare = fs;
            }
        }
        return best;
    }

    /// <summary>Shade with the relief: the plan alone (no ground): x = canyon weight (1 inside, fading past the rim),
    /// y = floor weight (sand, wash), for the per-pixel colour of canyon_strata.gdshaderinc.</summary>
    /// <summary>The floor's weight a vertex carries, d m inside the floor from a wall's foot (negative on the wall), the
    /// sand full len m in: linear from half of len up the wall (0) through the foot (1/3) to len (1), so the mesh's
    /// triangles interpolate it exactly whatever their size; canyon_strata.gdshaderinc lays the sand from 0.47.</summary>
    /// <summary>How far up a wall from its foot (m, in plan) a vertex at the floor's altitude is still the canyon's
    /// (ShadeAt's test of a floor profile line's mouth): one fine cell.</summary>
    private const double FootStrip = 6.5;

    /// <summary>How far past the plan of a wall wide m its last trace of weight goes (m): where the ground stands higher than the
    /// line's own depth the wall climbs on past that plan, and what is steep there is still its rock.</summary>
    private static double RimTail(double wide) => Math.Max(0.35 * wide, 30.0);

    private static double FootRamp(double d, double len) => Math.Clamp((d + 0.5 * len) / (1.5 * len), 0.0, 1.0);

    /// <summary>The vertex's floor weight: the foot's ramp in its lower half, the wash's extra paleness (over the
    /// sand's 0.22) in its upper half.</summary>
    private static double FootCode(double ramp, double wash)
        => 0.5 * ramp + 0.5 * Math.Clamp((0.95 * wash - 0.22) / 0.73, 0.0, 1.0);

    private void ShadeRelief(Vector3 dir, double x, double y, double zv, ref double best, ref int band, ref double bedW,
                             ref double footW)
    {
        Planet(dir, out double px, out double py, out double pz);
        foreach (var l in _lines)
        {
            if (!Frame(l, x, y, out double s, out double u, out double wt0, out double wf0, out double depth0,
                       out double wTop, out _, out double fz, out _))
                continue;
            if (depth0 <= 0.0)
                continue;
            PlanWarp(px, py, pz, Wn(l, wt0, wf0), ref s, ref u);
            WallSide(l, s, u, px, py, pz, wt0, wf0, depth0, wTop, out double side, out double a, out double wt,
                     out double wf, out double depth, out double di, out double wiI, out double wfI, out double wfO,
                     out double mI);
            bool inner = _rInRatioLo > 0.0;
            double xi = 1e9, ui = u;
            // The walls' feet where the surface has them (its fine relief included): a foot drawn a few metres off left
            // floor vertices on the "wall" side, uncoloured past-the-mouth style, as pale patches along the foot.
            double fine = Fine(px, py, pz, side);
            if (inner)
            {
                ui = u - mI;
                double sideI = ui >= 0.0 ? 1.0 : -1.0;
                double dw = l.Prof ? l.DNom : depth0;
                double wnI = Math.Max(0.5 * _rInWidth * dw * _rInShareMin - 0.5 * _rInFloor * dw, 1.0);
                xi = Math.Abs(ui) - wfI
                     - Math.Max(Fret(px, py, pz, sideI, Math.Max(wiI - wfI, 1.0), Math.Abs(ui) - wfI, wnI) + 0.5 * fine,
                                -0.5 * wfI);
                wf = wfO;
                depth -= di;
            }
            double wall = Math.Max(wt - wf, 1.0);
            double xm = a - wf - Fret(px, py, pz, side, wall, a - wf, Wn(l, wt0, wf0)) - fine;
            // The main wall's own extent (no ground here: the natural wall for the depth plus its platforms' share).
            double nat = _natPerM * depth;
            double qx = px + side * SideOffX, qy = py + side * SideOffY, qz = pz + side * SideOffZ;
            double mainW = Math.Min(wall, nat + MainShare(qx, qy, qz, wTop) * Math.Max(wall - nat, 0.0));
            // Stage 6 lot 2: SMOOTH weights for the per-pixel colour (canyon_strata.gdshaderinc): w = how much this is
            // canyon (1 from the floor to the top of the walls, fading past the rim), fl = how much floor it is (the sand
            // and the wash: the shader lays them on the flat pixels only, the beds on the steep ones). No class per vertex:
            // the colour's edges follow the slope of each pixel, not the triangles.
            double w;
            double fl = 0.0;
            // The floor's weight for the vertex colour: the foot's ramp of the floor that takes sand (the inner canyon's
            // where there is one), on its walls' foot too.
            double code = inner ? FootCode(FootRamp(-xi, 50.0), 0.0)
                                : FootCode(FootRamp(-xm, Math.Max(0.4 * wf, 50.0)), 0.0);
            int b;
            if (inner && xi < 0.0)
            {
                // The inner canyon's floor: alluvium and its wash.
                Gorge(l, s, ui, Math.Max(wfI, 21.0), di, 0.0, l.Prof ? l.WfiNom : Math.Max(wfI, 21.0), out double washI);
                w = 1.0;
                b = BandFloor;
                // The sand comes in from 12 m off the inner walls' foot: the foot zigzags across the mesh's cells, and the
                // flat pixels of its steps must stay rock, not a row of pale teeth.
                fl = Math.Max(0.95 * washI, _rInSand * SmoothStep(12.0, 50.0, -xi));
                code = FootCode(FootRamp(-xi, 50.0), washI);
            }
            else if (inner && xi <= Math.Max(wiI - wfI, 1.0) * 1.05)
            {
                w = 1.0;
                b = BandSlope;
            }
            else if (inner && xm < 0.0)
            {
                // The platform round the inner rim: a bench, rubble of its bed.
                w = 1.0;
                b = BandBench;
            }
            else if (xm < 0.0)
            {
                Gorge(l, s, u, wf0, depth0, 0.0, l.Prof ? l.WfNom : wf0, out double wash);
                w = 1.0;
                b = BandFloor;
                // The floor is alluvium: sand over the zone's ground, the wash at the gorge's bottom paler still; it
                // comes in from 12 m off the wall's foot (the foot zigzags across the mesh's cells: the flat pixels of its
                // steps stay rock, not a row of pale teeth) over 40 % of the floor's width.
                fl = Math.Max(0.95 * wash, 0.22 * SmoothStep(12.0, Math.Max(0.4 * wf, 50.0), -xm));
                code = FootCode(FootRamp(-xm, Math.Max(0.4 * wf, 50.0)), wash);
            }
            else if (xm <= mainW)
            {
                // The beds fade into the plateau's own ground over the top of the wall: no colour step at the rim.
                w = 1.0 - _rRimFade * SmoothStep(mainW - Math.Max(0.12 * mainW, 30.0), mainW, xm);
                b = BandSlope;
            }
            else
            {
                w = (1.0 - _rRimFade) * (1.0 - SmoothStep(mainW, mainW + RimTail(mainW), xm));
                b = BandAbove;
            }
            for (int it = 0, nIt = GullyCount(l, wt0, wf0, wTop, 1.35 * _natPerM * Math.Max(depth0, 0.0) + 38.0); it < nIt; it++)
            {
                if (!GullyNth(l, it, s, side, wt0, wf0, wTop, depth0, out Gully g))
                    continue;
                GullyDist(g, s, u, out double tg, out double dg);
                double wg = g.Wg * (1.0 - 0.5 * tg);
                double rise = GullyRise(g, tg);
                double reach = wg + g.Ww * (1.0 - rise) + 8.0;
                w = Math.Max(w, (1.0 - _rRimFade) * (1.0 - SmoothStep(reach, reach + RimTail(g.Ww * (1.0 - rise)), dg)));
                if (dg <= reach)
                {
                    // A side canyon: canyon all of it; its floor alluvium low down (the flat pixels), rock higher up.
                    w = Math.Max(w, 1.0 - SmoothStep(reach - 8.0, reach, dg));
                    code = Math.Max(code, 0.5 * FootRamp(wg - dg, Math.Clamp(0.5 * wg, 12.0, 50.0))
                                          * (1.0 - SmoothStep(0.0, 0.4, rise)));
                    if (dg <= wg)
                    {
                        fl = Math.Max(fl, 0.35 * (1.0 - SmoothStep(0.0, 0.4, rise)));
                        if (rise < 0.5)
                            b = BandFloor;
                    }
                    else if (xm >= 0.0)
                        b = BandSlope;
                }
            }
            // A floor profile line past its mouth: the surface at or below its floor is the plain it opens onto (no
            // wall there), far below it no floor either.
            // (The first metres of a wall stand at its floor's altitude: they are the canyon's, like the floor.)
            bool low = b == BandFloor || (inner ? xi : xm) < FootStrip;
            if (l.Prof && !double.IsNaN(zv) && zv < (low ? fz - Math.Max(30.0, 0.05 * depth0) : fz + 1.0))
            {
                w = 0.0;
                fl = 0.0;
            }
            if (w > 0.0)
            {
                bedW = Math.Max(bedW, fl);
                footW = Math.Max(footW, code);
            }
            if (w > best || (w == best && b < band))
            {
                best = w;
                band = b;
            }
        }
    }

    private double CrackMaskRelief(Vector3 dir, double x, double y, double clearanceM, double fadeM)
    {
        Planet(dir, out double px, out double py, out double pz);
        double m = 0.0;
        foreach (var l in _lines)
        {
            if (x < l.MinX - clearanceM - fadeM || x > l.MaxX + clearanceM + fadeM
                || y < l.MinY - clearanceM - fadeM || y > l.MaxY + clearanceM + fadeM)
                continue;
            NearestSigned(l, x, y, out _, out double signed, out int seg, out double t);
            double s = Along(l, x, y, seg, t);
            if (PastJunction(l, s) || PastTrunk(l, s, x, y))
                continue;
            Station(l, seg, t, s, out double wt0, out double wf0, out double depth0, out _, out _);
            double wTop = l.Prof ? l.WTopKey : 2.0 * wt0;
            double u = signed - Meander(l, s, wTop);
            double side = u >= 0.0 ? 1.0 : -1.0;
            Vary(px, py, pz, side, wt0, wf0, depth0, wTop, out double wt, out double wf, out _);
            double wall = Math.Max(wt - wf, 1.0);
            double e = Math.Abs(u) - wt - Math.Max(0.0, Fret(px, py, pz, side, wall, wall, Wn(l, wt0, wf0)));
            for (int it = 0, nIt = GullyCount(l, wt0, wf0, wTop, _natPerM * Math.Max(depth0, 0.0) + clearanceM + fadeM);
                 it < nIt; it++)
            {
                if (!GullyNth(l, it, s, side, wt0, wf0, wTop, depth0, out Gully g))
                    continue;
                GullyDist(g, s, u, out double tg, out double dg);
                e = Math.Min(e, dg - (g.Wg * (1.0 - 0.5 * tg) + g.Ww));
            }
            double v = 1.0 - SmoothStep(clearanceM, clearanceM + Math.Max(fadeM, 1e-6), e);
            if (v > m)
                m = v;
        }
        return m;
    }

    /// <summary>The abscissa of local (x, y) along line l (m from its head), continuous everywhere: the projection on
    /// the nearest segment jumps on the inside of a bend (two segments' projections meet at the bisector), so round each
    /// vertex the two segments' projections are blended by a smooth function of the position alone. Past the piece's
    /// ends, the end segment's projection is extended. seg, t: the nearest segment and its (clamped) parameter.</summary>
    private static double Along(Line l, double x, double y, int seg, double t)
    {
        int n = l.X.Length;
        int v = t < 0.5 ? seg : seg + 1;
        if (v <= 0 || v >= n - 1)
        {
            int sg = v <= 0 ? 0 : n - 2;
            double dx = l.X[sg + 1] - l.X[sg], dy = l.Y[sg + 1] - l.Y[sg];
            double ss = dx * dx + dy * dy;
            double tu = ss > 1e-12 ? ((x - l.X[sg]) * dx + (y - l.Y[sg]) * dy) / ss : 0.0;
            return l.Al[sg] + tu * (l.Al[sg + 1] - l.Al[sg]);
        }
        double ax = l.X[v] - l.X[v - 1], ay = l.Y[v] - l.Y[v - 1];
        double bx = l.X[v + 1] - l.X[v], by = l.Y[v + 1] - l.Y[v];
        double la = Math.Sqrt(ax * ax + ay * ay), lb = Math.Sqrt(bx * bx + by * by);
        if (la <= 1e-9 || lb <= 1e-9)
            return Lerp(l.Al[seg], l.Al[seg + 1], t);
        double px = x - l.X[v], py = y - l.Y[v];
        double ua = (px * ax + py * ay) / la, ub = (px * bx + py * by) / lb;
        double ka = (l.Al[v] - l.Al[v - 1]) / la, kb = (l.Al[v + 1] - l.Al[v]) / lb;
        double band = 0.35 * Math.Min(la, lb);
        double w = SmoothStep(-band, band, 0.5 * (ua + ub));
        return l.Al[v] + (1.0 - w) * ua * ka + w * ub * kb;
    }

    /// <summary>Nearest with the signed distance (+ on the left of the line's direction), the usual rule.</summary>
    private static void NearestSigned(Line l, double x, double y, out double dist, out double signed, out int seg,
                                      out double tSeg)
    {
        double best = double.PositiveInfinity;
        signed = 0.0;
        seg = 0;
        tSeg = 0.0;
        int n = l.X.Length;
        for (int i = 0; i < n - 1; i++)
        {
            double ax = l.X[i], ay = l.Y[i];
            double dx = l.X[i + 1] - ax, dy = l.Y[i + 1] - ay;
            double ss = dx * dx + dy * dy;
            double t = ss > 1e-12 ? Math.Clamp(((x - ax) * dx + (y - ay) * dy) / ss, 0.0, 1.0) : 0.0;
            double cx = x - (ax + t * dx), cy = y - (ay + t * dy);
            double dd = cx * cx + cy * cy;
            if (dd < best)
            {
                best = dd;
                seg = i;
                tSeg = t;
                double len = Math.Sqrt(ss);
                signed = len > 1e-9 ? (dx * cy - dy * cx) / len : 0.0;
            }
        }
        dist = Math.Sqrt(best);
        if (dist > 1e-9 && Math.Abs(signed) < dist)
            signed = signed >= 0.0 ? dist : -dist;
    }

    /// <summary>A 1D value noise in [-1, 1] (quintic), field k.</summary>
    private double Value1(double x, long k)
    {
        double fx = Math.Floor(x);
        long ix = (long)fx;
        double u = Fade(x - fx);
        // Hash(seed, k, ix) and Hash(seed, k, ix + 1) share their first two products (Value3's note).
        long s = _seed + 7907;
        ulong sk = (ulong)s * HashC1 ^ (ulong)k * HashC2;
        double a = Mixed(sk ^ (ulong)ix * HashC3) * 2.0 - 1.0;
        double b = Mixed(sk ^ (ulong)(ix + 1) * HashC3) * 2.0 - 1.0;
        return a + (b - a) * u;
    }

    // ── Geometry helpers ────────────────────────────────────────────────────────────────────────────────────────

    private static void Nearest(Line l, double x, double y, out double dist, out int seg, out double tSeg)
    {
        double best = double.PositiveInfinity;
        seg = 0;
        tSeg = 0.0;
        int n = l.X.Length;
        for (int i = 0; i < n - 1; i++)
        {
            double ax = l.X[i], ay = l.Y[i];
            double dx = l.X[i + 1] - ax, dy = l.Y[i + 1] - ay;
            double ss = dx * dx + dy * dy;
            double t = ss > 1e-12 ? Math.Clamp(((x - ax) * dx + (y - ay) * dy) / ss, 0.0, 1.0) : 0.0;
            double cx = x - (ax + t * dx), cy = y - (ay + t * dy);
            double dd = cx * cx + cy * cy;
            if (dd < best)
            {
                best = dd;
                seg = i;
                tSeg = t;
            }
        }
        dist = Math.Sqrt(best);
    }

    private void Local(double lon, double lat, out double x, out double y)
    {
        double dl = lon - _lon0;
        if (dl > 180.0) dl -= 360.0;
        else if (dl < -180.0) dl += 360.0;
        x = dl * _cosLat0 * _mPerDeg;
        y = (lat - _lat0) * _mPerDeg;
    }

    // HEALPix.vec2lonlat
    private static void LonLat(Vector3 dir, out double lon, out double lat)
    {
        double len = Math.Sqrt((double)dir.X * dir.X + (double)dir.Y * dir.Y + (double)dir.Z * dir.Z);
        double dx = dir.X / len, dy = dir.Y / len, dz = dir.Z / len;
        lat = CanyonMath.Asin(Math.Clamp(dy, -1.0, 1.0)) * (180.0 / Math.PI);
        lon = CanyonMath.Atan2(-dz, dx) * (180.0 / Math.PI);
    }

    /// <summary>The plan noise in [-1, 1] at the planet position of unit dir: a 3D value noise (quintic), two octaves.
    /// Read in planet metres, so every tile's set gives the same value at the same place.</summary>
    private double Noise(Vector3 dir)
    {
        if (_noiseShare <= 0.0 || _noiseMax <= 0.0)
            return 0.0;
        double len = Math.Sqrt((double)dir.X * dir.X + (double)dir.Y * dir.Y + (double)dir.Z * dir.Z);
        double k = _radius / (len * _noiseLen);
        double px = dir.X * k, py = dir.Y * k, pz = dir.Z * k;
        return 0.7 * Value3(px, py, pz, 1) + 0.3 * Value3(px * 3.1, py * 3.1, pz * 3.1, 2);
    }

    private double Value3(double x, double y, double z, int octave)
    {
        double fx = Math.Floor(x), fy = Math.Floor(y), fz = Math.Floor(z);
        long ix = (long)fx, iy = (long)fy, iz = (long)fz;
        double u = Fade(x - fx), v = Fade(y - fy), w = Fade(z - fz);
        long s = _seed + octave * 1013;
        // A corner (a, b, c) is Hash(s + c K, a, b) * 2 - 1, whose first step is (s + c K) C1 ^ a C2 ^ b C3: each axis'
        // two products once instead of once per corner (24 products -> 6), then the same mix. The same bits as hashing
        // every corner (the integer arithmetic is exact, the doubles are made and blended in the same order).
        ulong z0 = (ulong)(s + iz * H3K) * HashC1, z1 = (ulong)(s + (iz + 1) * H3K) * HashC1;
        ulong a0 = (ulong)ix * HashC2, a1 = (ulong)(ix + 1) * HashC2;
        ulong b0 = (ulong)iy * HashC3, b1 = (ulong)(iy + 1) * HashC3;
        double c000 = Mixed(z0 ^ a0 ^ b0) * 2.0 - 1.0, c100 = Mixed(z0 ^ a1 ^ b0) * 2.0 - 1.0;
        double c010 = Mixed(z0 ^ a0 ^ b1) * 2.0 - 1.0, c110 = Mixed(z0 ^ a1 ^ b1) * 2.0 - 1.0;
        double c001 = Mixed(z1 ^ a0 ^ b0) * 2.0 - 1.0, c101 = Mixed(z1 ^ a1 ^ b0) * 2.0 - 1.0;
        double c011 = Mixed(z1 ^ a0 ^ b1) * 2.0 - 1.0, c111 = Mixed(z1 ^ a1 ^ b1) * 2.0 - 1.0;
        double l00 = c000 + (c100 - c000) * u, l10 = c010 + (c110 - c010) * u;
        double l01 = c001 + (c101 - c001) * u, l11 = c011 + (c111 - c011) * u;
        double a = l00 + (l10 - l00) * v;
        double b = l01 + (l11 - l01) * v;
        return a + (b - a) * w;
    }

    private static double Fade(double t) => t * t * t * (t * (t * 6.0 - 15.0) + 10.0);

    private const long H3K = 0x632BE59BD9B4E019L;
    private const ulong HashC1 = 0x9E3779B97F4A7C15UL, HashC2 = 0xBF58476D1CE4E5B9UL, HashC3 = 0x94D049BB133111EBUL;

    /// <summary>A hash in [0, 1) of three integers (SplitMix64): the same on every machine.</summary>
    private static double Hash(long s, long a, long b) =>
        Mixed((ulong)s * HashC1 ^ (ulong)a * HashC2 ^ (ulong)b * HashC3);

    /// <summary>Hash's mix of its combined inputs, in [0, 1).</summary>
    private static double Mixed(ulong z)
    {
        z += 0x9E3779B97F4A7C15UL;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
        z ^= z >> 31;
        return (z >> 11) * (1.0 / 9007199254740992.0);
    }

    private static double Lerp(double a, double b, double t) => a + (b - a) * t;

    private static double SmoothStep(double e0, double e1, double x)
    {
        double t = Math.Clamp((x - e0) / Math.Max(e1 - e0, 1e-9), 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }
}
