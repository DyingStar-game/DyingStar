using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The heavy loop of growing a head of hair (HairGroom._strands): roots drawn on the scalp, guide strands
/// grown and curled, kept out of the head, a tail or a bun, shuffled. ~50x faster than GDScript.
///
/// scenes/_universe/characters/human/hair_groom.gd is the reference and the fallback, and holds the rules'
/// reasons; test_hair_groom.gd holds the two equal. To match it, scalars and vectors are doubles (GDScript's float;
/// the engine is built with double-precision vectors), operated on in the same order; the random numbers are the same
/// integer stream, handed over in and out (state).
/// </summary>
public partial class HairGroomNative : RefCounted
{
    private int[] _scalpVertex = Array.Empty<int>();
    private Vector3[] _scalpPosition = Array.Empty<Vector3>();
    private Vector3[] _scalpNormal = Array.Empty<Vector3>();
    private int[] _triangles = Array.Empty<int>();
    private Vector3 _centre;
    private Vector3 _crown;
    private float[] _sdf = Array.Empty<float>();
    private Vector3 _sdfOrigin;
    private double _sdfCell;
    private int _sx, _sy, _sz;
    /// <summary>A thread's own: two bakes may grow two cuts at once, each drawing its own numbers.</summary>
    [ThreadStatic] private static long _state;

    // Style fields, in HairGroom.NATIVE_STYLE order.
    private const int Top = 0, Side = 1, StrandSeg = 2, Lift = 3, Gravity = 4, Comb = 5, CombReach = 6, Stiff = 7,
        Volume = 8, Frizz = 9, Curl = 10, Pitch = 11, Front = 12, Fringe = 13, Tail = 14, Bun = 15, Guides = 16,
        Clump = 17, ClumpTip = 18, KindFrizz = 19, Quiff = 20, Flyaways = 21, LooseLen = 22, DrawSeg = 23,
        FrizzCarry = 24, CurlTogether = 25, Curtain = 26, TopVolume = 27, Cling = 28, Swept = 29, Shaved = 30,
        Sweep = 31, SweptTo = 32, SweptDrop = 33, Domed = 34, Dome = 35, TailWideKnob = 36, TailCurl = 37, Puff = 38,
        PuffWide = 39, Laid = 40;
    // HairGroom.CURL_LOCKS (a Vector3 there: single precision, hence 0.35f).
    private const double CurlLocksX = 7.0, CurlLocksZ = 6.0, CurlLocksShift = 0.35f;
    // HairGroom.FLYAWAY_SHARE, FLYAWAY_EDGE, FLYAWAY_LIFT, FLYAWAY_GRAVITY, FLYAWAY_COMB, FLYAWAY_STIFF, FLYAWAY_FRIZZ, FLYAWAY_LENGTH.
    private const double FlyawayShare = 0.015, FlyawayEdge = 0.25, FlyawayLift = 0.2, FlyawayGravity = 0.9, FlyawayComb = 0.15,
        FlyawayStiff = 0.3, FlyawayFrizz = 0.35, FlyawayCling = 0.35, FlyawayLengthMin = 0.25, FlyawayLengthMax = 0.8;
    // HairGroom.FLYAWAY_CARRY: how much of a flyaway's random push carries from one step to the next.
    private const double FlyawayCarry = 0.7;
    // HairGroom.FLYAWAY_FRONT: above the forehead a flyaway is a short wisp.
    private const double FlyawayFrontMin = 0.015, FlyawayFrontMax = 0.04;
    // HairGroom.QUIFF_LIFT, QUIFF_STIFF, QUIFF_HOLD, QUIFF_COMB_DELAY, QUIFF_Z.
    private const double QuiffLift = 0.95, QuiffStiff = 0.95, QuiffHold = 1.0, QuiffCombDelay = 1.0;
    private const double QuiffFromZ = -0.01, QuiffToZ = 0.035;
    // Flow kinds, HairGroom.FLOWS order.
    private const int FlowCrown = 0, FlowCentre = 1, FlowLeft = 2, FlowRight = 3, FlowBack = 4, FlowTie = 5;
    private const int TieLoose = 0, TiePonytail = 1, TieTopBun = 3;
    private const int PartCrest = 5;
    private static readonly Vector3 TiePonytailAt = new Vector3(0.0, 0.035, -0.105);
    private static readonly Vector3 TieBunAt = new Vector3(0.0, 0.075, -0.085);
    private static readonly Vector3 TieTopBunAt = new Vector3(0.0, 0.112, -0.005);
    // HairGroom.TOP_BUN_RING, TOP_BUN_COIL, TOP_BUN_FLAT, TOP_BUN_HAIRS.
    private const double TopBunRing = 0.42, TopBunCoil = 0.58, TopBunFlat = 1.0;
    private const int TopBunHairs = 800;

    // HairGroom.TAIL_HAIRS, TAIL_WRAP, TAIL_BAND, TAIL_BAND_OUT, TAIL_BAND_ROUND, TAIL_TIED, TAIL_FULL, TAIL_THIN, TAIL_ENDS_FROM,
    // TAIL_ENDS_TO, TAIL_BENDS, TAIL_STRAY, TAIL_LINE, PUFF_OUT.
    private const int TailHairs = 420, TailWrap = 36, TailLine = 16;
    private const double TailBand = 0.012, TailBandOut = 0.0125, TailBandRound = 3.2, TailTied = 0.011, TailFull = 0.35, TailThin = 0.5;
    private const double TailEndsFrom = 0.45, TailEndsTo = 1.05, TailBends = 0.035, TailStray = 0.006, PuffOut = 0.8;
    private const double BackFallsFully = -0.08, BackFallsFrom = 0.0;  // HairGroom.BACK_FALLS
    private const double StrandsAllFrom = 0.013;
    private const double TiedReach = 1.45;
    private const double FadeFrom = 0.2, FadeTo = 1.4, FadeCurve = 1.2, FadedSidesFrom = 0.008, FadedSidesTo = 0.02;
    private const double FadedBehindFrom = 0.025, FadedBehindTo = 0.065, FadedBackFrom = 0.025, FadedBackTo = 0.045;

    /// <summary>HairGroom._tie_point.</summary>
    private static Vector3 TiePoint(int tie) => tie == TiePonytail ? TiePonytailAt : (tie == TieTopBun ? TieTopBunAt : TieBunAt);

    /// <summary>HairGroom._loose_style: a flyaway's knobs.</summary>
    private static double[] LooseStyle(double[] style)
    {
        var s = (double[])style.Clone();
        s[Lift] = FlyawayLift;
        s[Gravity] = FlyawayGravity;
        s[Comb] = FlyawayComb;
        s[Stiff] = FlyawayStiff;
        s[Frizz] = style[Frizz] + FlyawayFrizz;
        s[FrizzCarry] = FlyawayCarry;
        s[Quiff] = 0.0;
        s[Curtain] = 0.0;
        s[TopVolume] = 0.0;
        s[Cling] = FlyawayCling;
        s[Laid] = 0.0;
        return s;
    }
    // HairGroom.BABY_EDGE, BABY_LENGTH: the hairline's short fine hairs.
    private const double BabyEdge = 0.6, BabyLengthMin = 0.014, BabyLengthMax = 0.04;
    private const double FaceHalfWidth = 0.072;
    private const double FaceTopFromCentre = 0.0306;
    // HairGroom.CURTAIN_COVER, CURTAIN_COVER_FADE, CURTAIN_ABOVE, TOP_VOLUME_FROM, TOP_VOLUME_FULLY.
    private const double CurtainCover = 0.01, CurtainCoverFade = 0.04, CurtainAbove = 0.012;
    private const double TopVolumeFrom = 0.6, TopVolumeFully = 0.92;
    private const double FringeTopFromCentre = 0.0166;
    private const double FringeFrom = 0.037;  // HairGroom.FRINGE_FROM, FRINGE_FRONT, FRINGE_REACH, FRINGE_FALLS
    private const double FringeFront = 0.045;
    private const double FringeReach = 1.4;
    private const double FringeShare = 0.1, FringeGainMax = 6.0;  // HairGroom.FRINGE_SHARE, FRINGE_GAIN_MAX
    private const double CombReachMax = 2.0;  // HairGroom.COMB_REACH_MAX
    private const double FringeFallsFrom = 0.033;
    private const double FringeFallsFully = 0.041;
    private const double PartedAt = 0.028;  // HairGroom.PARTINGS
    private const double FringeAsideWide = 0.95f, FringeAsideNarrow = 0.5, FringeSweptLength = 0.17;
    // HairGroom.PART_FADE, SHOULDER_BELOW, SHOULDER_Z, SHOULDER_STOPS, SHOULDER_OVER, LANDING_BELOW, LANDING_ROUNDS.
    private const double PartFade = 0.045, ShoulderBelow = 0.13, ShoulderZ = -0.035, ShoulderStops = 0.7;
    private const double ShoulderAcross = 0.3, ShoulderDown = 0.15, LandingBelow = 0.08, ShoulderSideways = 0.5;
    private const int LandingRounds = 2;
    // HairGroom.PART_LEAD, PART_RISE, PART_FLAT, PART_CLOSED, PART_PILED, VOLUME_OF_LENGTH, CLING_REACH, FRONT_ASIDE.
    private const double PartLead = 0.065, PartRise = 0.07, PartFlat = 0.12, PartClosed = 0.05, PartPiled = 0.6, VolumeOfLength = 0.4, ClingReach = 0.05;
    private const double FrontAside = 0.035;
    // HairGroom.PART_BEHIND, PART_BEHIND_FROM, PART_BEHIND_TO, ROOT_RISE.
    private const double CombedBackShort = 0.1, CombedBackLong = 0.18;  // HairGroom.COMBED_BACK_LENGTH
    private const double PartBehind = 0.8, PartBehindFrom = 0.065, PartBehindTo = 0.02, RootRise = 0.5;

    private const double WhorlTwist = 0.3, WhorlSwirl = 2.5, WhorlOver = 0.05;  // HairGroom.WHORL_TWIST, WHORL_SWIRL, WHORL_OVER
    // HairGroom.LAID_OUTER (a Vector2 there: single precision), LAID_WHORL, LAID_RISE.
    private const double LaidOuterFrom = 0.55f, LaidOuterOver = 0.4f, LaidWhorl = 0.8, LaidRise = 0.08;
    // HairGroom.COIL_DOME_DEEP, COIL_DOME_UNDER, COIL_DOME_WHOLE.
    private const double CoilDomeDeep = 0.7, CoilDomeUnder = -0.09, CoilDomeWhole = -0.03;

    /// <summary>The neutral head (HairHead's fields).</summary>
    public void Configure(int[] scalpVertex, Vector3[] scalpPosition, Vector3[] scalpNormal, int[] triangles,
        Vector3 centre, Vector3 crown, float[] sdf, Vector3 sdfOrigin, double sdfCell, Vector3I sdfSize)
    {
        _scalpVertex = scalpVertex;
        _scalpPosition = scalpPosition;
        _scalpNormal = scalpNormal;
        _triangles = triangles;
        _centre = centre;
        _crown = crown;
        _sdf = sdf;
        _sdfOrigin = sdfOrigin;
        _sdfCell = sdfCell;
        _sx = sdfSize.X;
        _sy = sdfSize.Y;
        _sz = sdfSize.Z;
    }

    public bool IsConfigured() => _scalpVertex.Length > 0;

    // --- random numbers (HairGroom._uniform...) ----------------------------------------------------------

    private double Uniform()
    {
        _state = (_state * 1664525L + 1013904223L) & 0xFFFFFFFFL;
        return _state / 4294967296.0;
    }

    private double Range(double a, double b) => a + (b - a) * Uniform();

    private double Normal() => (Uniform() + Uniform() + Uniform() + Uniform() - 2.0) * 1.7320508;

    private Vector3 Normal3()
    {
        double x = Normal();
        double y = Normal();
        double z = Normal();
        return new Vector3(x, y, z);
    }

    // --- GDScript's helpers on doubles -------------------------------------------------------------------

    private static double Smoothstep(double from, double to, double s)
    {
        if (Mathf.IsEqualApprox(from, to))
            return from;
        double t = Math.Clamp((s - from) / (to - from), 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }

    private static double Lerp(double a, double b, double t) => a + (b - a) * t;

    private static Vector3 Mul(Vector3 v, double s) => v * s;

    private static Vector3 Div(Vector3 v, double s) => v / s;

    // --- the head --------------------------------------------------------------------------------------

    /// <summary>HairHead.surface: signed distance (m) and outward normal.</summary>
    private (double d, Vector3 n) Surface(Vector3 p)
    {
        Vector3 g = Div(p - _sdfOrigin, _sdfCell);
        int x0 = (int)Math.Floor((double)g.X);
        int y0 = (int)Math.Floor((double)g.Y);
        int z0 = (int)Math.Floor((double)g.Z);
        if (x0 < 0 || y0 < 0 || z0 < 0 || x0 >= _sx - 1 || y0 >= _sy - 1 || z0 >= _sz - 1)
            return (1.0, (p - _centre).Normalized());
        double fx = (double)g.X - x0;
        double fy = (double)g.Y - y0;
        double fz = (double)g.Z - z0;
        int sy = _sx;
        int sz = _sx * _sy;
        int i = x0 + y0 * sy + z0 * sz;
        double c000 = _sdf[i], c100 = _sdf[i + 1], c010 = _sdf[i + sy], c110 = _sdf[i + 1 + sy];
        double c001 = _sdf[i + sz], c101 = _sdf[i + 1 + sz], c011 = _sdf[i + sy + sz], c111 = _sdf[i + 1 + sy + sz];
        double c00 = Lerp(c000, c100, fx), c10 = Lerp(c010, c110, fx), c01 = Lerp(c001, c101, fx), c11 = Lerp(c011, c111, fx);
        double c0 = Lerp(c00, c10, fy), c1 = Lerp(c01, c11, fy);
        double d = Lerp(c0, c1, fz);
        double dx = Lerp(Lerp(c100 - c000, c110 - c010, fy), Lerp(c101 - c001, c111 - c011, fy), fz);
        double dy = Lerp(c10 - c00, c11 - c01, fz);
        double dz = c1 - c0;
        var grad = new Vector3(dx, dy, dz);
        return (d, grad.LengthSquared() > 1e-12 ? grad.Normalized() : (p - _centre).Normalized());
    }

    private Vector3 ClearOfHead(Vector3 p, double clear)
    {
        var (d, n) = Surface(p);
        if (d >= clear)
            return p;
        // Under the neck the body pushes a hair up, forward or back, and less sideways (HairGroom.SHOULDER_BELOW).
        if ((double)p.Y < (double)_centre.Y - ShoulderBelow)
            return p + Mul(new Vector3((double)n.X * ShoulderSideways, n.Y, n.Z), clear - d);
        return p + Mul(n, clear - d);
    }

    /// <summary>HairGroom._past_parting: how far a parting is closed there.</summary>
    private double PastParting(Vector3 p) => Smoothstep(-PartLead, PartFade - PartLead, (double)_crown.Z - (double)p.Z);

    /// <summary>HairGroom._fringe_aside: how far aside a parted head's fringe is thrown there (FRINGE_ASIDE).</summary>
    private static double FringeAside(int kind, double x)
    {
        if (kind != FlowLeft && kind != FlowRight)
            return 0.0;
        double partX = kind == FlowLeft ? PartedAt : -PartedAt;
        double side = x >= partX ? 1.0 : -1.0;
        return side * (side * partX < 0.0 ? FringeAsideWide : FringeAsideNarrow);
    }

    private Vector3 Flow(int kind, Vector3 p, double[] style, int tie)
    {
        Vector3 rel = p - _centre;
        Vector3 f;
        double frontSide = Smoothstep(-FrontAside, FrontAside, (double)rel.X) * 2.0 - 1.0;
        switch (kind)
        {
            case FlowBack:
            {
                double falls = 1.0 - Smoothstep(BackFallsFully, BackFallsFrom, rel.Z);
                f = Mul(new Vector3(0.0, -0.25, -1.0), 1.0 - falls) + Mul(new Vector3(0.0, -1.0, -0.25), falls);
                break;
            }
            case FlowTie:
                f = _centre + TiePoint(tie) - p;
                break;
            case FlowCentre:
            case FlowLeft:
            case FlowRight:
            {
                double partX = kind == FlowCentre ? 0.0 : (kind == FlowLeft ? PartedAt : -PartedAt);
                double side = rel.X >= partX ? 1.0 : -1.0;
                frontSide = side;
                double swept = style[Swept];
                f = Mul(new Vector3(side * 0.95, -0.7, -0.2), 1.0 - swept) + Mul(new Vector3(side * 0.6, -0.35, -0.85), swept);
                double behind = PastParting(p);
                double aside = Math.Clamp((double)rel.X / PartClosed, -1.0, 1.0);
                f = Mul(f, 1.0 - behind) + Mul(new Vector3(aside * aside * aside * 0.2, -1.0, -0.25), behind);
                if (style[Fringe] > 0.0)
                {
                    double front = Smoothstep(FringeFallsFrom, FringeFallsFully, rel.Z) * (Math.Abs((double)rel.X) < 0.06 ? 1.0 : 0.0)
                        * (1.0 - style[Sweep]);
                    f = Mul(f, 1.0 - front) + Mul(new Vector3(FringeAside(kind, (double)rel.X), -0.8, 0.75), front);
                }
                break;
            }
            default:
            {
                Vector3 away = (p - _crown).Normalized();
                // Along the head, never off it (hair_groom.gd's _flow).
                Vector3 offHead = rel.Normalized();
                away = (away - Mul(offHead, Math.Max((double)away.Dot(offHead), 0.0))).Normalized();
                double swirl = WhorlSwirl * (1.0 - Smoothstep(0.0, WhorlOver, (double)p.DistanceTo(_crown)));
                f = away + Mul(Vector3.Up.Cross(away), WhorlTwist) + Mul(offHead.Cross(away), swirl);
                break;
            }
        }
        if (style[Fringe] <= 0.0 && kind != FlowBack && kind != FlowTie)
        {
            // Long hair without a parting is combed back from its whorl on (HairGroom.COMBED_BACK_LONG).
            double back = kind == FlowCrown ? Smoothstep(CombedBackShort, CombedBackLong, style[Top]) : 0.0;
            double front = Smoothstep(Lerp(0.02, -0.055, back), Lerp(0.06, -0.01, back), rel.Z)
                * (Math.Abs((double)rel.X) < 0.07 ? 1.0 : 0.0) * (1.0 - style[Curtain]);
            f = Mul(f, 1.0 - front) + Mul(new Vector3(frontSide * Lerp(0.6, 0.4, back), Lerp(0.25, -0.15, back), -0.8), front);
        }
        return f.Normalized();
    }

    // --- growing ---------------------------------------------------------------------------------------

    /// <summary>HairGroom._root_weight: a scalp triangle's area by its density.</summary>
    private double RootWeight(int t, float[] density)
    {
        Vector3 a = _scalpPosition[_triangles[t * 3]];
        Vector3 b = _scalpPosition[_triangles[t * 3 + 1]];
        Vector3 c = _scalpPosition[_triangles[t * 3 + 2]];
        double dens = ((double)density[_triangles[t * 3]] + density[_triangles[t * 3 + 1]] + density[_triangles[t * 3 + 2]]) / 3.0;
        return (double)(b - a).Cross(c - a).Length() * dens;
    }

    /// <summary>HairGroom._in_fringe: the triangle's middle is in a fringe's section.</summary>
    private bool InFringe(int t)
    {
        Vector3 a = _scalpPosition[_triangles[t * 3]];
        Vector3 b = _scalpPosition[_triangles[t * 3 + 1]];
        Vector3 c = _scalpPosition[_triangles[t * 3 + 2]];
        return ((double)a.Z + (double)b.Z + (double)c.Z) / 3.0 - (double)_centre.Z > FringeFrom
            && Math.Abs(((double)a.X + (double)b.X + (double)c.X) / 3.0 - (double)_centre.X) < 0.06;
    }

    /// <summary>HairGroom._fringe_gain: how many times more roots a fringe's section takes for its area.</summary>
    private double FringeGain(float[] density)
    {
        double all = 0.0, section = 0.0;
        for (int t = 0; t < _triangles.Length / 3; t++)
        {
            double w = RootWeight(t, density);
            all += w;
            if (InFringe(t))
                section += w;
        }
        if (section <= 0.0 || all <= section)
            return 1.0;
        return Math.Clamp(FringeShare * (all - section) / (section * (1.0 - FringeShare)), 1.0, FringeGainMax);
    }

    /// <summary>
    /// HairGroom._strands, from the random state after the shell. Returns [points (Vector3[]), colours (Color[]),
    /// refs (int[]), weights (float[]), offsets (Vector3[]), state (long)], the guides already shuffled; empty
    /// arrays when no hair grows.
    /// </summary>
    public Godot.Collections.Array Strands(long state, float[] density, double[] style, int flow, int part, int tie) =>
        Grow(state, density, style, flow, part, tie, false);

    /// <summary>The guides of the hair Strands leaves to the shell, too short for its strands (HairGroom.short_guides).</summary>
    public Godot.Collections.Array ShortStrands(long state, float[] density, double[] style, int flow, int part) =>
        Grow(state, density, style, flow, part, TieLoose, true);

    private Godot.Collections.Array Grow(long state, float[] density, double[] style, int flow, int part, int tie, bool shortOnly)
    {
        _state = state;
        int triCount = _triangles.Length / 3;
        var cumulative = new double[triCount];
        double fringe = style[Fringe];
        double gain = fringe > 0.0 ? FringeGain(density) : 1.0;
        double total = 0.0;
        for (int t = 0; t < triCount; t++)
        {
            double w = RootWeight(t, density);
            if (gain > 1.0 && InFringe(t))
                w *= gain;
            total += w;
            cumulative[t] = total;
        }
        if (total <= 0.0)
            return new Godot.Collections.Array { Array.Empty<Vector3>(), Array.Empty<Color>(), Array.Empty<int>(), Array.Empty<float>(), Array.Empty<Vector3>(), _state };
        int count = (int)style[Guides];
        int n = (int)style[DrawSeg] + 1;
        double top = style[Top];
        var points = new List<Vector3>(count * n);
        var colours = new List<Color>(count);
        var refs = new List<int>(count * 3);
        var weights = new List<float>(count * 3);
        double faceTop = (double)_centre.Y + (fringe > 0.0 ? FringeTopFromCentre : FaceTopFromCentre);
        for (int s = 0; s < count; s++)
        {
            int t = Math.Min(LowerBound(cumulative, Uniform() * total), triCount - 1);
            double r1 = Math.Sqrt(Uniform());
            double r2 = Uniform();
            var bary = new Vector3(1.0 - r1, r1 * (1.0 - r2), r1 * r2);
            int i0 = _triangles[t * 3], i1 = _triangles[t * 3 + 1], i2 = _triangles[t * 3 + 2];
            Vector3 root = _scalpPosition[i0] * bary.X + _scalpPosition[i1] * bary.Y + _scalpPosition[i2] * bary.Z;
            Vector3 normal = (_scalpNormal[i0] * bary.X + _scalpNormal[i1] * bary.Y + _scalpNormal[i2] * bary.Z).Normalized();
            double rootDensity = (double)density[i0] * bary.X + (double)density[i1] * bary.Y + (double)density[i2] * bary.Z;
            Vector3 rel = root - _centre;
            double own = Range(0.8, 1.1);
            double length = LengthAt(rel, part, style);
            length *= 1.0 + (style[Front] - 1.0) * Smoothstep(0.035, 0.07, rel.Z) * (Math.Abs((double)rel.X) < 0.07 ? 1.0 : 0.0);
            // How many of the hairs are strands there, by the cut's length at this place, not by this hair's own (hair_groom.gd).
            double stranded = Smoothstep(style[Shaved], StrandsAllFrom, length);
            length *= own;
            if (tie != TieLoose)
                length = Math.Max(length, (double)root.DistanceTo(_centre + TiePoint(tie)) * TiedReach);
            if (fringe > 0.0 && rel.Z > FringeFrom && Math.Abs((double)rel.X) < 0.06)
            {
                double thrown = FringeAside(flow, (double)rel.X) / Math.Sqrt(0.8 * 0.8 + 0.75 * 0.75);
                length = (fringe + FringeReach * Math.Max(FringeFront - (double)rel.Z, 0.0)) * Math.Sqrt(1.0 + thrown * thrown);
                length = Lerp(length, Math.Min(top, FringeSweptLength), style[Sweep]) * Range(0.85, 1.1);
                stranded = 1.0;
            }
            double layer = Uniform();
            if (rootDensity < BabyEdge && layer > rootDensity / BabyEdge)
            {
                length = Math.Min(length, BabyLengthMin + (BabyLengthMax - BabyLengthMin) * (rootDensity / BabyEdge));
            }
            if (layer >= stranded != shortOnly)
                continue;
            double reach = style[CombReach];
            if (fringe <= 0.0 && style[Curtain] < 0.5 && rel.Z > 0.03 && Math.Abs((double)rel.X) < 0.07)
                reach = 2.0;
            double[] growStyle = style;
            int growFlow = flow;
            bool loose = false;
            if (style[Flyaways] > 0.0 && Uniform() < style[Flyaways] * (FlyawayShare + FlyawayEdge * (1.0 - rootDensity)))
            {
                loose = true;
                length = style[LooseLen] * Range(FlyawayLengthMin, FlyawayLengthMax);
                if ((double)rel.Z > 0.03 && Math.Abs((double)rel.X) < 0.07)
                    length = Math.Min(length, FlyawayFrontMin + (FlyawayFrontMax - FlyawayFrontMin) * layer);
                growStyle = LooseStyle(style);
                growFlow = FlowCrown;
            }
            Vector3[] strand = GrowOne(root, normal, length, layer, growStyle, growFlow, tie, reach);
            if (tie != TieLoose && !loose)
                strand = ToTie(strand, _centre + TiePoint(tie));
            strand = Smoothed(strand, n);
            if (style[Curl] > 0.0)
                strand = CurlStrand(strand, style, 0.0015 + Math.Min(style[Volume], length * VolumeOfLength) * layer);
            // Aside on the side the hair came from, not its root's (a hair combed over a side parting crossed the face).
            // A curtain hangs nearer the eyes (HairGroom.CURTAIN_COVER).
            double cover = CurtainCover * growStyle[Curtain];
            int ended = -1;
            for (int k = 0; k < strand.Length; k++)
            {
                Vector3 q = strand[k];
                double half = FaceHalfWidth - cover * Smoothstep(faceTop - CurtainCoverFade, faceTop, q.Y);
                if ((double)q.Z - (double)_centre.Z > 0.04 && q.Y < faceTop && Math.Abs((double)q.X - (double)_centre.X) < half)
                {
                    if (k > 0 && Math.Abs((double)strand[k - 1].X - (double)_centre.X) < half * 0.8)
                    {
                        ended = k - 1;
                        break;
                    }
                    double from = k > 0 ? (double)strand[k - 1].X : (double)root.X;
                    double aside = half * (1.0 + 0.12 * layer);
                    strand[k] = new Vector3(from >= 0.0 ? aside : -aside, q.Y, q.Z);
                }
            }
            if (ended >= 0)
                strand = CutAt(strand, ended);
            points.AddRange(strand);
            double g = Uniform();
            colours.Add(new Color(loose || tie == TieLoose ? 1.0f : 0.0f, (float)g, (float)layer, (float)rootDensity));
            refs.Add(_scalpVertex[i0]);
            refs.Add(_scalpVertex[i1]);
            refs.Add(_scalpVertex[i2]);
            weights.Add((float)bary.X);
            weights.Add((float)bary.Y);
            weights.Add((float)bary.Z);
        }
        if (tie != TieLoose)
        {
            List<Vector3[]> extra = Gathered(style, (int)style[StrandSeg] + 1, tie);
            Vector3 tiePoint = _centre + TiePoint(tie);
            int[] near = NearestScalp(tiePoint);
            var past = (double[])style.Clone();
            past[Curl] = style[TailCurl];
            for (int s = 0; s < extra.Count; s++)
            {
                bool hangs = tie == TiePonytail && s >= TailWrap;
                Vector3[] strand = Smoothed(extra[s], n);
                if (hangs && past[Curl] > 0.0)
                    strand = CurlStrand(strand, past, 0.006);
                points.AddRange(strand);
                double g = Uniform();
                double l = Uniform();
                colours.Add(new Color(hangs ? 1.0f : 0.0f, (float)g, (float)l, 1.0f));
                refs.AddRange(near);
                for (int j = 0; j < 3; j++)
                    weights.Add((float)(1.0 / 3.0));
            }
        }
        return Shuffled(points, colours, refs, weights, n);
    }

    /// <summary>HairGroom._length_at: how long the hair is where the scalp is [rel] from the skull's centre.</summary>
    private static double LengthAt(Vector3 rel, int part, double[] style)
    {
        double height = Math.Clamp((double)rel.Normalized().Y, 0.0, 1.0);
        double onTop = Smoothstep(0.25, 0.85, height);
        if (part == PartCrest)
            onTop = Smoothstep(0.66, 0.74, height) * Smoothstep(0.04, 0.03, Math.Abs((double)rel.X));
        else
        {
            double fade = Math.Pow(Math.Clamp((Math.Asin(height) - FadeFrom) / (FadeTo - FadeFrom), 0.0, 1.0), FadeCurve);
            onTop = Lerp(fade, onTop, Smoothstep(FadedSidesFrom, FadedSidesTo, style[Side]));
            onTop = Lerp(onTop, fade, Smoothstep(FadedBehindFrom, FadedBehindTo, -(double)rel.Z) * (1.0 - Smoothstep(FadedBackFrom, FadedBackTo, style[Side])));
        }
        return style[Side] + (style[Top] - style[Side]) * onTop;
    }

    private static int LowerBound(double[] a, double value)
    {
        int lo = 0, hi = a.Length;
        while (lo < hi)
        {
            int mid = (lo + hi) >> 1;
            if (a[mid] < value)
                lo = mid + 1;
            else
                hi = mid;
        }
        return lo;
    }

    private Vector3[] GrowOne(Vector3 root, Vector3 normal, double length, double layer, double[] style, int flow, int tie, double reach)
    {
        int n = (int)style[StrandSeg] + 1;
        int seg = n - 1;
        double step = length / seg;
        double volume = Math.Min(style[Volume], length * VolumeOfLength);
        double clear = 0.0015 + volume * layer;
        Vector3 comb = Flow(flow, root, style, tie);
        comb -= Mul(normal, comb.Dot(normal));
        Vector3 rel = root - _centre;
        double quiff = style[Quiff] * Smoothstep(QuiffFromZ, QuiffToZ, rel.Z) * (Math.Abs((double)rel.X) < 0.07 ? 1.0 : 0.0);
        double lift = style[Lift] + (QuiffLift - style[Lift]) * quiff;
        double stiff = style[Stiff] + (QuiffStiff - style[Stiff]) * quiff;
        double gravity = style[Gravity] * (1.0 - QuiffHold * quiff);
        Vector3 direction = (Mul(normal, lift) + Mul(comb.Normalized(), 1.0 - lift)).Normalized();
        Vector3 point = root;
        var output = new Vector3[n];
        output[0] = root;
        double ownReach = style[CombReach];
        // A curtain: the front falls from the parting, to the edge of the face on its root's side of it.
        double curtain = style[Curtain];
        bool bareFront = style[Fringe] <= 0.0 && curtain < 0.5;
        double edge = FaceHalfWidth - CurtainCover * curtain;
        double edgeY = (double)_centre.Y + FaceTopFromCentre + CurtainAbove * layer;
        double partX = flow == FlowLeft ? PartedAt : (flow == FlowRight ? -PartedAt : 0.0);
        double partSide = (double)rel.X >= partX ? 1.0 : -1.0;
        double drop = 0.0;
        if (partSide * partX <= 0.0)  // a fringe swept over the wide side of the parting (HairGroom.FRINGE_SWEPT)
        {
            edgeY += (style[SweptTo] - FaceTopFromCentre) * style[Sweep];
            drop = style[SweptDrop] * style[Sweep];
        }
        double topVolume = style[TopVolume];
        bool parted = flow == FlowCentre || flow == FlowLeft || flow == FlowRight;
        double cling = style[Cling] * (1.0 - quiff);
        // Long hair lies on itself on top of the head (HairGroom.LAID_OUTER).
        double laid = style[Laid];
        double outer = layer - laid * (1.0 - LaidOuterOver) * Math.Max(layer - LaidOuterFrom, 0.0);
        double whorl = flow == FlowCrown ? laid * LaidWhorl : 0.0;
        double domed = style[Domed];
        double dome = style[Dome] * (CoilDomeDeep + (1.0 - CoilDomeDeep) * layer);
        double over = 0.0;
        double carry = style[FrizzCarry];
        Vector3 push = Vector3.Zero;
        for (int k = 0; k < seg; k++)
        {
            double t = (double)(k + 1) / seg;
            // Over a forehead worn bare, a hair is combed off it wherever it is rooted (HairGroom.COMB_REACH_MAX).
            if (bareFront && (double)point.Z - (double)_centre.Z > 0.03 && Math.Abs((double)point.X - (double)_centre.X) < 0.07)
                reach = Math.Max(reach, CombReachMax);
            // A front hair combed aside all along is, once beside the face, combed no further than the cut's.
            if (reach > ownReach && Math.Abs((double)point.X - (double)_centre.X) > FaceHalfWidth)
                reach = ownReach;
            Vector3 drawn = Normal3();
            push = k == 0 || carry <= 0.0 ? drawn : Mul(push, carry) + Mul(drawn, Math.Sqrt(1.0 - carry * carry));
            Vector3 want = Mul(direction, stiff) + Mul(Mul(Vector3.Down, gravity), 0.4 + 0.6 * t)
                + Mul(Mul(Mul(Flow(flow, point, style, tie), style[Comb]), Math.Max(0.0, 1.0 - t / reach)),
                    1.0 - QuiffCombDelay * quiff * (1.0 - t))
                + Mul(push, style[Frizz]);
            if (curtain > 0.0 && (double)point.Z - (double)_centre.Z > 0.03 && Math.Abs((double)point.X - (double)_centre.X) < edge)
            {
                // Over the forehead a curtain's hair falls no steeper than straight to the face's edge, along the skin.
                double toEdge = edge - partSide * ((double)point.X - (double)_centre.X);
                double room = Math.Max((double)point.Y - edgeY, 0.0) * (1.0 + drop * toEdge / (edge + Math.Abs(partX)));
                Vector3 falling = want.Normalized();
                double held = -(double)falling.Y * toEdge > room * partSide * (double)falling.X ? curtain : drop;
                if (held > 0.0)
                {
                    Vector3 skin = Surface(point).Item2;
                    var along = new Vector3(partSide * toEdge, -room, 0.0);
                    along -= Mul(skin, along.Dot(skin));
                    want = falling.Lerp(along.Normalized(), held);
                }
            }
            Vector3 previous = point;
            point += Mul(want.Normalized(), step);
            double off = volume;
            if (topVolume > 0.0)
                off += topVolume * Smoothstep(TopVolumeFrom, TopVolumeFully, (point - _centre).Normalized().Y);
            if (parted)
            {
                double closed = PastParting(point);
                double beside = Smoothstep(0.0, PartRise, Math.Abs((double)point.X - (double)_centre.X - partX));
                double behind = PartBehind * Smoothstep(-PartBehindFrom, PartBehindTo, (double)_crown.Z - (double)point.Z);
                off *= Lerp(PartFlat, 1.0, Math.Max(behind, beside)) * Lerp(layer, 1.0, PartPiled * closed * (1.0 - beside));
            }
            else
            {
                off *= outer * (1.0 - whorl * (1.0 - Smoothstep(0.0, LaidRise, point.DistanceTo(_crown))));
            }
            off = Math.Min(off, RootRise * step * (k + 1)) + 0.0015;
            for (int pass = 0; pass < 2; pass++)
                point = ClearOfHead(point, off);
            if (cling > 0.0)
            {
                var (away, outward) = Surface(point);
                if (away > off && away < ClingReach)
                    point -= Mul(outward, (away - off) * cling);
            }
            if (domed > 0.0)
            {
                var (away, outward) = Surface(point);
                double past = away - Math.Max(dome, off);
                if (past > 0.0)
                    point -= Mul(outward, past * domed * Smoothstep(CoilDomeUnder, CoilDomeWhole, (double)point.Y - (double)_centre.Y));
            }
            // A hair landed on a shoulder goes on over it, to the front or to the back, and falls from its edge.
            if ((double)point.Y < (double)_centre.Y - ShoulderBelow && point.DistanceTo(previous) < step * ShoulderStops)
            {
                Vector3 up = Surface(point).Item2;
                if (over == 0.0)
                    over = (double)point.Z - (double)_centre.Z > ShoulderZ ? 1.0 : -1.0;
                var slide = new Vector3(0.0, (double)up.Y * (double)up.Y - 1.0 - ShoulderDown,
                    (double)up.Y * (double)up.Z + over * ShoulderAcross);
                point = previous + Mul(slide.Normalized(), step);
                for (int pass = 0; pass < 2; pass++)
                    point = ClearOfHead(point, off);
            }
            direction = (point - previous).Normalized();
            output[k + 1] = point;
        }
        // Where a hair lands on the body it bends, it does not fold.
        double under = (double)_centre.Y - LandingBelow;
        for (int round = 0; round < LandingRounds; round++)
            for (int i = 1; i < seg; i++)
                if ((double)output[i].Y < under)
                    output[i] = ClearOfHead(Mul(output[i], 0.5) + Mul(output[i - 1] + output[i + 1], 0.25), clear);
        return output;
    }

    /// <summary>HairGroom._smoothed: the strand as [count] points on the smooth curve through its own.</summary>
    private static Vector3[] Smoothed(Vector3[] strand, int count)
    {
        int n = strand.Length;
        if (count == n || n < 2)
            return strand;
        var output = new Vector3[count];
        for (int j = 0; j < count; j++)
        {
            double at = (double)j * (double)(n - 1) / (double)(count - 1);
            int i = Math.Min((int)at, n - 2);
            double t = at - i;
            Vector3 p1 = strand[i];
            Vector3 p2 = strand[i + 1];
            Vector3 p0 = i > 0 ? strand[i - 1] : Mul(p1, 2.0) - p2;
            Vector3 p3 = i + 2 < n ? strand[i + 2] : Mul(p2, 2.0) - p1;
            output[j] = Mul(Mul(p1, 2.0) + Mul(p2 - p0, t) + Mul(Mul(p0, 2.0) - Mul(p1, 5.0) + Mul(p2, 4.0) - p3, t * t)
                + Mul(Mul(p1, 3.0) - p0 - Mul(p2, 3.0) + p3, t * t * t), 0.5);
        }
        output[0] = strand[0];
        output[count - 1] = strand[n - 1];
        return output;
    }

    /// <summary>HairGroom._cut_at: the strand cut at its point [last], as many points evenly along what is left.</summary>
    private static Vector3[] CutAt(Vector3[] strand, int last)
    {
        int n = strand.Length;
        var output = new Vector3[n];
        var arcs = new double[last + 1];
        double total = 0.0;
        for (int i = 1; i <= last; i++)
        {
            total += strand[i].DistanceTo(strand[i - 1]);
            arcs[i] = total;
        }
        if (total <= 0.0)
        {
            Array.Fill(output, strand[0]);
            return output;
        }
        int seg = 1;
        for (int j = 0; j < n; j++)
        {
            double at = total * j / (n - 1);
            while (seg < last && arcs[seg] < at)
                seg++;
            double span = arcs[seg] - arcs[seg - 1];
            output[j] = strand[seg - 1].Lerp(strand[seg], (float)(span > 0.0 ? (at - arcs[seg - 1]) / span : 0.0));
        }
        output[0] = strand[0];
        output[n - 1] = strand[last];
        return output;
    }

    /// <summary>HairGroom._lock_wave.</summary>
    private static double LockWave(double u)
    {
        double s = Math.Abs((u - Math.Floor(u)) * 2.0 - 1.0);
        return s * s * (3.0 - 2.0 * s);
    }

    private Vector3[] CurlStrand(Vector3[] strand, double[] style, double clear)
    {
        int n = strand.Length;
        double together = style[CurlTogether];
        double phase = Range(0.0, Math.Tau) * (1.0 - together);
        double drawnTurns = Range(0.8, 1.25);
        double turns = Math.Tau / style[Pitch] * (drawnTurns + (1.0 - drawnTurns) * together);
        double radiusScale = style[Curl] * Range(0.6, 1.3);
        var output = (Vector3[])strand.Clone();
        double arc = 0.0;
        Vector3 side = Vector3.Zero;  // carried along the strand (HairGroom._curl): no spin where a hair hangs straight
        for (int k = 1; k < n; k++)
        {
            arc += strand[k].DistanceTo(strand[k - 1]);
            Vector3 tangent = (strand[Math.Min(k + 1, n - 1)] - strand[k - 1]).Normalized();
            Vector3 across = side - Mul(tangent, side.Dot(tangent));
            side = across.LengthSquared() > 1e-12 ? across.Normalized() : tangent.Cross(new Vector3(0.001, 1.001, 0.001)).Normalized();
            Vector3 e2 = tangent.Cross(side);
            // HairGroom._curl: wavy hairs lying together wave together (by the place, not by each one's length).
            Vector3 at = strand[k] - _centre;
            double lockShift = (LockWave((double)at.X * CurlLocksX) + LockWave((double)at.Z * CurlLocksZ + 0.3)) * 0.5;
            double placed = strand[k].DistanceTo(_crown) + lockShift * CurlLocksShift * style[Pitch];
            double along = arc + (placed - arc) * together;
            double angle = along * turns + phase;
            double radius = radiusScale * Smoothstep(0.0, 0.03, arc);
            output[k] = ClearOfHead(strand[k] + Mul(Mul(side, Math.Cos(angle)), radius) + Mul(Mul(e2, Math.Sin(angle)), radius), clear * 0.5);
        }
        return output;
    }

    /// <summary>HairGroom._to_tie: a hair combed towards a tie, as far as where it comes nearest to it.</summary>
    private static Vector3[] ToTie(Vector3[] strand, Vector3 tie)
    {
        double least = strand[strand.Length - 1].DistanceSquaredTo(tie);
        int at = -1;
        Vector3 end = Vector3.Zero;
        for (int k = 0; k < strand.Length - 1; k++)
        {
            Vector3 along = strand[k + 1] - strand[k];
            Vector3 q = strand[k] + Mul(along, Math.Clamp((double)(tie - strand[k]).Dot(along) / Math.Max((double)along.LengthSquared(), 1e-12), 0.0, 1.0));
            double d = q.DistanceSquaredTo(tie);
            if (d < least)
            {
                least = d;
                at = k;
                end = q;
            }
        }
        if (at < 0)
            return CutAt(strand, strand.Length - 1);
        var cut = (Vector3[])strand.Clone();
        cut[at + 1] = end;
        return CutAt(cut, at + 1);
    }

    /// <summary>HairGroom._ponytail: a sheaf of hair hanging from its tie, or a ball of coils round it.</summary>
    private List<Vector3[]> Ponytail(double[] style, int n, Vector3 tie, Vector3 outward)
    {
        double tail = style[Tail], wide = style[TailWideKnob], puff = style[Puff], ball = style[PuffWide];
        double step = tail * TailEndsTo / TailLine;
        double keep = TailBends / (TailBends + step);
        Vector3 direction = (Mul(outward, 0.9) + new Vector3(0.0, 0.25, 0.0)).Normalized();
        var line = new Vector3[TailLine + 1];
        line[0] = ClearOfHead(tie, TailTied);
        for (int k = 0; k < TailLine; k++)
        {
            direction = (Mul(direction, keep) + Mul(Vector3.Down, 1.0 - keep)).Normalized();
            line[k + 1] = ClearOfHead(line[k] + Mul(direction, step), TailWide(TailEndsTo * (k + 1) / TailLine, wide) * 0.8);
            direction = (line[k + 1] - line[k]).Normalized();
        }
        var strands = new List<Vector3[]>();
        for (int s = 0; s < TailHairs; s++)
        {
            bool wrap = s < TailWrap;
            double angle = Range(0.0, Math.Tau);
            double outBy = Math.Sqrt(Uniform());
            double ends = TailEndsFrom + (TailEndsTo - TailEndsFrom) * Math.Sqrt(Uniform());
            double turn = Range(-0.7, 0.7);
            Vector3 stray = Normal3();
            Vector3 way = (Mul(outward, 0.5) + Mul(stray, 0.6)).Normalized();
            double towards = (double)way.Dot(outward) * ball * PuffOut;
            double reach = (towards + Math.Sqrt(Math.Max(towards * towards + ball * ball * (1.0 - PuffOut * PuffOut), 0.0))) * (0.8 + 0.2 * outBy);
            var strand = new Vector3[n];
            for (int k = 0; k < n; k++)
            {
                double u = (double)k / (n - 1);
                double t = wrap ? outBy * TailBand / tail : ends * u;
                double at = t / TailEndsTo * TailLine;
                int i = Math.Min((int)at, TailLine - 1);
                Vector3 across = (line[i + 1] - line[i]).Normalized().Cross(Vector3.Right).Normalized();
                double a = angle + (wrap ? TailBandRound * u : turn * t);
                double r = wrap ? TailBandOut : outBy * TailWide(t, wide);
                Vector3 p = line[i] + Mul(line[i + 1] - line[i], at - i) + Mul(Mul(Vector3.Right, Math.Cos(a)) + Mul(across, Math.Sin(a)), r);
                if (!wrap)
                {
                    p += Mul(stray, TailStray * t);
                    p += Mul(line[0] + Mul(way, reach * u) - p, puff);
                }
                strand[k] = ClearOfHead(p, 0.003);
            }
            strands.Add(strand);
        }
        return strands;
    }

    /// <summary>HairGroom._tail_wide.</summary>
    private static double TailWide(double t, double wide) =>
        (TailTied + (wide - TailTied) * Smoothstep(0.0, TailFull, t)) * (1.0 - TailThin * Smoothstep(TailFull, TailEndsTo, t));

    /// <summary>HairGroom._top_bun: hairs spiralling round a flattened ring on the tie, messy with the flyaways.</summary>
    private List<Vector3[]> TopBun(double[] style, int n, Vector3 tie, Vector3 outward)
    {
        double radius = style[Bun];
        double mess = style[Flyaways];
        Vector3 e1 = outward.Cross(new Vector3(0.0, 0.0, 1.0)).Normalized();
        Vector3 e2 = outward.Cross(e1);
        double ring = radius * TopBunRing;
        double coil = radius * TopBunCoil;
        Vector3 centre = tie + Mul(Mul(outward, coil), 0.9);
        var strands = new List<Vector3[]>();
        for (int s = 0; s < TopBunHairs; s++)
        {
            double u0 = Range(0.0, Math.Tau);
            double sweep = Range(1.5, 3.5);
            double v0 = Range(0.0, Math.Tau);
            double twist = Range(1.5, 3.0);
            double thick = Range(1.0 - 0.15 * mess, 1.0 + 0.2 * mess);
            double loop = Uniform() < 0.04 + 0.08 * mess ? Range(1.3, 1.6) : 1.0;
            double end = Uniform() < 0.03 + 0.1 * mess ? Range(0.3, 0.8) * radius : 0.0;
            var strand = new Vector3[n];
            for (int k = 0; k < n; k++)
            {
                double t = (double)k / (n - 1);
                double u = u0 + sweep * t;
                double v = v0 + twist * sweep * t;
                double r = coil * thick * (1.0 + (loop - 1.0) * Math.Sin(Math.PI * t));
                Vector3 around = Mul(e1, Math.Cos(u)) + Mul(e2, Math.Sin(u));
                Vector3 p = centre + Mul(around, ring + r * Math.Cos(v)) + Mul(outward, r * Math.Sin(v) * TopBunFlat);
                if (end > 0.0 && t > 0.7)
                    p += Mul((Mul(around, 0.7) + Mul(outward, 0.3)).Normalized(), end * ((t - 0.7) / 0.3));
                p += Mul(Normal3(), 0.0015 * mess);
                strand[k] = ClearOfHead(p, 0.003);
            }
            strands.Add(strand);
        }
        return strands;
    }

    private List<Vector3[]> Gathered(double[] style, int n, int tie)
    {
        Vector3 tiePoint = _centre + TiePoint(tie);
        Vector3 outward = (tiePoint - _centre).Normalized();
        var strands = new List<Vector3[]>();
        if (tie == TiePonytail)
            return Ponytail(style, n, tiePoint, outward);
        if (tie == TieTopBun)
            return TopBun(style, n, tiePoint, outward);
        double radius = style[Bun];
        Vector3 centre = tiePoint + Mul(Mul(outward, radius), 0.6);
        for (int s = 0; s < 400; s++)
        {
            Vector3 axis = (outward + Mul(Normal3(), 0.35)).Normalized();
            Vector3 e1 = axis.Cross(Normal3()).Normalized();
            Vector3 e2 = axis.Cross(e1);
            double shift = Range(-0.75, 0.75) * radius;
            double ring = Math.Sqrt(Math.Max(radius * radius - shift * shift, 1e-8)) * Range(0.95, 1.08);
            double start = Range(0.0, Math.Tau);
            double sweep = Range(1.6, 3.2);
            var strand = new Vector3[n];
            for (int k = 0; k < n; k++)
            {
                double angle = start + sweep * k / (n - 1);
                strand[k] = ClearOfHead(centre + Mul(axis, shift) + Mul(Mul(e1, Math.Cos(angle)), ring) + Mul(Mul(e2, Math.Sin(angle)), ring), 0.003);
            }
            strands.Add(strand);
        }
        return strands;
    }

    private int[] NearestScalp(Vector3 p)
    {
        var best = new (double d, int v)[] { (double.PositiveInfinity, 0), (double.PositiveInfinity, 0), (double.PositiveInfinity, 0) };
        for (int v = 0; v < _scalpPosition.Length; v++)
        {
            double d = p.DistanceSquaredTo(_scalpPosition[v]);
            if (d < best[2].d)
            {
                best[2] = (d, v);
                Array.Sort(best, (x, y) => x.d.CompareTo(y.d));
            }
        }
        return new[] { _scalpVertex[best[0].v], _scalpVertex[best[1].v], _scalpVertex[best[2].v] };
    }

    private Vector3 ScalpPoint(int compact)
    {
        int at = Array.BinarySearch(_scalpVertex, compact);
        return at >= 0 ? _scalpPosition[at] : Vector3.Zero;
    }

    /// <summary>HairGroom._strand_asset's shuffle and root offsets.</summary>
    private Godot.Collections.Array Shuffled(List<Vector3> points, List<Color> colours, List<int> refs, List<float> weights, int n)
    {
        int count = colours.Count;
        var order = new int[count];
        for (int k = 0; k < count; k++)
            order[k] = k;
        for (int k = count - 1; k > 0; k--)
        {
            int j = (int)(Uniform() * (k + 1));
            (order[k], order[j]) = (order[j], order[k]);
        }
        var outPoints = new Vector3[count * n];
        var outColours = new Color[count];
        var outRefs = new int[count * 3];
        var outWeights = new float[count * 3];
        var outOffsets = new Vector3[count];
        for (int s = 0; s < count; s++)
        {
            int k = order[s];
            points.CopyTo(k * n, outPoints, s * n, n);
            outColours[s] = colours[k];
            Vector3 bound = Vector3.Zero;
            for (int j = 0; j < 3; j++)
            {
                outRefs[s * 3 + j] = refs[k * 3 + j];
                outWeights[s * 3 + j] = weights[k * 3 + j];
                bound += Mul(ScalpPoint(refs[k * 3 + j]), weights[k * 3 + j]);
            }
            outOffsets[s] = points[k * n] - bound;
        }
        return new Godot.Collections.Array { outPoints, outColours, outRefs, outWeights, outOffsets, _state };
    }

    // --- the hairs around the guides (HairStrands.build) -------------------------------------------------

    /// <summary>
    /// HairStrands.build's loops: [positions (Vector3[]), normals (Vector3[]), tangents (float[]), UVs (Vector2[]),
    /// colours (Color[]), indices (int[])] of a style's hairs, made with the engine's own random generator
    /// seeded as the GDScript seeds it, in the same order.
    /// </summary>
    public Godot.Collections.Array Hairs(Vector3[] points, Color[] guideColours, int size, int children, double clump,
        double clumpTip, double frizz, double longest, Vector3 centre, long seed)
    {
        var rng = new Pcg((ulong)seed);
        int guides = points.Length / Math.Max(size, 1);
        int hairs = guides * children;
        int vertexCount = hairs * size * 2;
        var pos = new Vector3[vertexCount];
        var nrm = new Vector3[vertexCount];
        var tan = new float[vertexCount * 4];
        var uv = new Vector2[vertexCount];
        var col = new Color[vertexCount];
        var index = new int[hairs * (size - 1) * 6];
        var hairPoints = new Vector3[size];
        int v = 0, t = 0;
        double last = size - 1;
        for (int child = 0; child < children; child++)
        {
            for (int k = 0; k < guides; k++)
            {
                int first = k * size;
                Vector3 root = points[first];
                Vector3 along = (points[first + 1] - root).Normalized();
                Vector3 outward = (root - centre).Normalized();
                Vector3 lateral = outward.Cross(along);
                lateral = lateral.LengthSquared() > 1e-6 ? lateral.Normalized() : outward.Cross(Vector3.Up).Normalized();
                Vector3 forward = lateral.Cross(outward);
                double angle = rng.Randf() * Math.Tau;
                double reach = child > 0 ? clump * Math.Sqrt(rng.Randf()) : 0.0;
                Vector3 offset = Mul(Mul(lateral, Math.Cos(angle)) + Mul(forward, Math.Sin(angle)), reach);
                double lengthShare = child > 0 ? 0.78 + 0.26 * rng.Randf() : 1.0;
                double sx = rng.Randf() - 0.5;
                double sy = rng.Randf() - 0.5;
                Vector3 stray = Mul(Mul(Mul(lateral, sx) + Mul(outward, sy), 2.0), frizz);
                double phase = rng.Randf() * Math.Tau;
                double waves = 1.5 + 2.5 * rng.Randf();
                double guideLength = 0.0;
                for (int i = 0; i < size - 1; i++)
                    guideLength += points[first + i].DistanceTo(points[first + i + 1]);
                Color info = k < guideColours.Length ? guideColours[k] : new Color(1.0f, 0.5f, 0.5f, 1.0f);
                double ident = rng.Randf();
                for (int i = 0; i < size; i++)
                {
                    double share = i / last;
                    double at = share * lengthShare * last;
                    int lower = Math.Min((int)at, size - 2);
                    Vector3 p = points[first + lower].Lerp(points[first + lower + 1], at - lower);
                    hairPoints[i] = p + Mul(offset, Lerp(1.0, clumpTip, share)) + Mul(Mul(stray, share), Math.Sin(phase + share * waves));
                }
                for (int i = 0; i < size; i++)
                {
                    double share = i / last;
                    Vector3 p = hairPoints[i];
                    Vector3 direction = (hairPoints[Math.Min(i + 1, size - 1)] - hairPoints[Math.Max(i - 1, 0)]).Normalized();
                    Vector3 normal = (p - centre).Normalized();
                    var colour = new Color((float)(info.R * share * lengthShare * guideLength / longest), (float)ident, info.B, info.A);
                    for (int side = 0; side < 2; side++)
                    {
                        pos[v] = p;
                        nrm[v] = normal;
                        tan[v * 4] = (float)direction.X;
                        tan[v * 4 + 1] = (float)direction.Y;
                        tan[v * 4 + 2] = (float)direction.Z;
                        tan[v * 4 + 3] = 1.0f;
                        uv[v] = new Vector2(side, (float)share);
                        col[v] = colour;
                        v++;
                    }
                    if (i < size - 1)
                    {
                        int a = v - 2;
                        index[t] = a;
                        index[t + 1] = a + 2;
                        index[t + 2] = a + 1;
                        index[t + 3] = a + 1;
                        index[t + 4] = a + 2;
                        index[t + 5] = a + 3;
                        t += 6;
                    }
                }
            }
        }
        return new Godot.Collections.Array { pos, nrm, tan, uv, col, index };
    }

    /// <summary>HairStrands.stride_index: the first [hairs] hairs' triangles, drawn every [stride] points.</summary>
    public int[] StrideIndex(int hairs, int size, int stride)
    {
        int steps = (size - 1) / stride;
        var index = new int[hairs * steps * 6];
        int t = 0;
        for (int h = 0; h < hairs; h++)
        {
            for (int i = 0; i < steps; i++)
            {
                int a = (h * size + i * stride) * 2;
                int b = a + stride * 2;
                index[t] = a;
                index[t + 1] = b;
                index[t + 2] = a + 1;
                index[t + 3] = a + 1;
                index[t + 4] = b;
                index[t + 5] = b + 1;
                t += 6;
            }
        }
        return index;
    }

    /// <summary>
    /// HairStrands.pack: CUSTOM0 of HairStrands.PACKED_FORMAT, per vertex the direction (tangent xyz) and the share
    /// along the hair (uv.y), as signed bytes. Same rounding as the GDScript.
    /// </summary>
    public byte[] PackStrands(float[] tan, Vector2[] uv)
    {
        int n = uv.Length;
        var c0 = new byte[n * 4];
        for (int v = 0; v < n; v++)
        {
            int at = v * 4;
            c0[at] = Snorm(tan[at]);
            c0[at + 1] = Snorm(tan[at + 1]);
            c0[at + 2] = Snorm(tan[at + 2]);
            c0[at + 3] = Snorm(uv[v].Y);
        }
        return c0;
    }

    // -1..1 as a signed byte, rounded half away from zero like GDScript's roundi().
    private static byte Snorm(double x)
    {
        return (byte)(sbyte)Math.Clamp(Math.Round(x * 127.0, MidpointRounding.AwayFromZero), -127.0, 127.0);
    }

    /// <summary>
    /// HairVolume.build: [origin (Vector3), size (Vector3), dims (Vector3I), cell (double), data (float[]: per cell,
    /// the extinction then the optical depth from outside)] of a strand mesh's hairs; empty without hairs. Same
    /// loops and order as the GDScript, which holds their reasons.
    /// </summary>
    public Godot.Collections.Array Density(Vector3[] pos, Color[] col, int size, double width, int resolution, int margin)
    {
        int count = size > 1 ? pos.Length / (2 * size) : 0;
        if (count == 0)
            return new Godot.Collections.Array();
        Vector3 lo = pos[0], hi = pos[0];
        for (int i = 0; i < pos.Length; i += 2)
        {
            lo = lo.Min(pos[i]);
            hi = hi.Max(pos[i]);
        }
        Vector3 extent = hi - lo;
        double cell = Math.Max(Math.Max(extent.X, Math.Max(extent.Y, extent.Z)) / (resolution - 2 * margin), 0.001);
        int nx = Math.Clamp((int)Math.Ceiling(extent.X / cell) + 2 * margin, 1, resolution);
        int ny = Math.Clamp((int)Math.Ceiling(extent.Y / cell) + 2 * margin, 1, resolution);
        int nz = Math.Clamp((int)Math.Ceiling(extent.Z / cell) + 2 * margin, 1, resolution);
        Vector3 origin = lo - Vector3.One * (margin * cell);
        int nxy = nx * ny;
        int cells = nxy * nz;
        var sigma = new float[cells];
        double perCell = width / (cell * cell * cell);
        double inv = 1.0 / cell;
        for (int h = 0; h < count; h++)
        {
            int b = h * size * 2;
            if (col[b].G > col[b].A * 1.4 + 0.1)
                continue;
            Vector3 prev = pos[b];
            for (int k = 1; k < size; k++)
            {
                Vector3 p = pos[b + k * 2];
                Vector3 at = ((prev + p) * 0.5 - origin) * inv;
                int ix = Math.Clamp((int)at.X, 0, nx - 1), iy = Math.Clamp((int)at.Y, 0, ny - 1), iz = Math.Clamp((int)at.Z, 0, nz - 1);
                int c = ix + iy * nx + iz * nxy;
                sigma[c] = (float)(sigma[c] + prev.DistanceTo(p) * perCell);
                prev = p;
            }
        }
        int[] steps = { 1, nx, nxy };
        int[] counts = { nx, ny, nz };
        for (int axis = 0; axis < 3; axis++)
        {
            var blurred = new float[cells];
            int step = steps[axis], n = counts[axis];
            for (int i = 0; i < cells; i++)
            {
                int k = (i / step) % n;
                double before = k > 0 ? sigma[i - step] : 0.0;
                double after = k < n - 1 ? sigma[i + step] : 0.0;
                blurred[i] = (float)(0.5 * sigma[i] + 0.25 * (before + after));
            }
            sigma = blurred;
        }
        var light = new float[cells];
        for (int axis = 0; axis < 3; axis++)
        {
            int step = steps[axis], n = counts[axis];
            for (int i = 0; i < cells; i++)
            {
                if ((i / step) % n != 0)
                    continue;
                double tau = 0.0;
                for (int k = 0; k < n; k++)
                {
                    int c = i + k * step;
                    light[c] = (float)(light[c] + Math.Exp(-(tau + 0.5 * sigma[c] * cell)));
                    tau += sigma[c] * cell;
                }
                tau = 0.0;
                for (int k = n - 1; k >= 0; k--)
                {
                    int c = i + k * step;
                    light[c] = (float)(light[c] + Math.Exp(-(tau + 0.5 * sigma[c] * cell)));
                    tau += sigma[c] * cell;
                }
            }
        }
        var data = new float[cells * 2];
        for (int i = 0; i < cells; i++)
        {
            data[i * 2] = sigma[i];
            data[i * 2 + 1] = (float)(-Math.Log(Math.Max(light[i] / 6.0, 1e-6)));
        }
        return new Godot.Collections.Array { origin, new Vector3(nx, ny, nz) * cell, new Vector3I(nx, ny, nz), cell, data };
    }

    /// <summary>Godot's RandomNumberGenerator (core/math/random_pcg.h): PCG32 on its default stream; randf
    /// takes the exponent from the leading zeros of one draw and the significand from the next. Made here
    /// rather than through the engine: these loops run on workers.</summary>
    private sealed class Pcg
    {
        private ulong _state;
        private readonly ulong _inc;

        public Pcg(ulong seed)
        {
            _state = 0;
            _inc = (1442695040888963407UL << 1) | 1UL;
            Next();
            _state += seed;
            Next();
        }

        public uint Next()
        {
            ulong old = _state;
            _state = old * 6364136223846793005UL + _inc;
            uint xorshifted = (uint)(((old >> 18) ^ old) >> 27);
            int rot = (int)(old >> 59);
            return (xorshifted >> rot) | (xorshifted << ((-rot) & 31));
        }

        public float Randf()
        {
            uint proto = Next();
            if (proto == 0)
                return 0.0f;
            return MathF.ScaleB((float)(Next() | 0x80000001u), -32 - System.Numerics.BitOperations.LeadingZeroCount(proto));
        }
    }
}
