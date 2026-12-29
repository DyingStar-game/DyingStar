using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The hairs of a head of hair seen from close by (HairPortrait), worked out from its guide strands (HairGroom): the
/// guides as displacements from their roots, and per hair where it is rooted, the guides it lies between, the lock and
/// the wisp it belongs to. No vertices: human_hair_portrait.gdshader places every hair from these two tables, over one
/// mesh shared by every head. Called from worker threads.
/// </summary>
public partial class HairPortraitNative : RefCounted
{
    /// <summary>Texels (4 floats) a hair takes in its table, and hairs in a row of it: the shader's HAIR_TEXELS,
    /// HAIRS_A_ROW.</summary>
    public const int HairTexels = 5, HairsARow = 512;
    /// <summary>Layers the hairs of a table come in, the deepest first (InLayers): HairPortrait.LAYERS, the shader's
    /// HAIR_LAYERS.</summary>
    public const int Layers = 32;
    /// <summary>What a hair's pull towards its wisp is packed with: 8 bits an axis, up to this far (m) (the shader's
    /// WISP_REACH).</summary>
    internal const double WispReach = 0.004;
    /// <summary>A guide rooted on the scalp, one that goes its own way (a flyaway), one rooted on the tie of a tied head
    /// of hair (a tail's, a bun's: by its HumanAssetData.strand_free, HairMotionBinding.TAIL_FIXED, WRAP_FIXED and
    /// BUN_FIXED).</summary>
    private const byte OnScalp = 0, Flyaway = 1, OnTie = 2;
    private const double TailFixed = 0.02, WrapFixed = 1.0, BunFixed = 0.03;
    /// <summary>A guide farther than this from every neighbour, over its length, goes its own way.</summary>
    private const double Loner = 0.4;
    /// <summary>A guide that turns this many times as much along a metre as the head's (their median), and this much in all
    /// at least (rad), is crumpled (Straighten).</summary>
    private const double Crumpled = 2.5, CrumpledTurn = 2.0;
    /// <summary>How far off the skin (m) hair lies at least, and how far from its root it is there.</summary>
    private const double Clear = 0.0008, ClearFrom = 0.004;
    /// <summary>The radius of a skull (m), where it is roundest. A hair is drawn straight from one of its points to the next: as much higher over the
    /// skin as that cuts into its round. The 2 cm segments of a bob dived under it from 3 to 7 mm off a parting, one hair in
    /// three on the top of the head, and left squares of bare skin.</summary>
    private const double SkullRound = 0.055;
    /// <summary>The radius of a skull over the forehead and the temples (m).</summary>
    private const double SkullRadius = 0.09;
    /// <summary>The width (m) of the hairs that are seen one by one: those that go their own way, and those at the
    /// hairline, along a parting and round the whorl, where nothing lies over the roots and the skin is covered no sooner
    /// than there are hairs to do it.</summary>
    private const double FineWidth = 0.0001;
    /// <summary>There, the hairs are as many times more as they are finer, up to this many.</summary>
    private const double FineRoots = 5.0;
    /// <summary>The most of a scalp a parting and a whorl take (Partings).</summary>
    private const double PartedAtMost = 0.25;
    /// <summary>Share of the hairs that stay short where hair is at its sparsest: those of a hairline that never grow out. Each goes
    /// its own way, by one of RimGuides guides of their own: RimShort to RimLong m long, turned from the way the hair is combed by RimTurn
    /// (rad, one deviation), and standing off the skin by RimStands (rad, the least and the most). Lying with the others and as long, a
    /// hairline was a comb's teeth.</summary>
    private const double SmallHairs = 0.75;
    private const int RimGuides = 900;
    private const double RimShort = 0.005, RimLong = 0.03, RimTurn = 0.55, RimBends = 0.3;
    private static readonly double[] RimStands = { 0.25, 0.8 };
    /// <summary>A point where a guide turns this many times as sharply as the head's hair does (its median), and this much
    /// at least (rad), is eased (Relax), so many times over.</summary>
    private const double SharpTurn = 3.0, SharpLeast = 0.12;
    private const int RelaxPasses = 16;
    /// <summary>How far a lock's middle stands over its edges (m), and that of tied hair: the shader's lock_relief (HairPortrait.
    /// TIED_RELIEF).</summary>
    private const double LockRelief = 0.003, TiedRelief = 0.002;
    /// <summary>Hair of a few millimetres stands by itself, hair by hair: this much of the others' width, in no wisp nor lock (in
    /// tufts, clipped sides were a black fur), and the lengths (m) over which it becomes like theirs.</summary>
    private const double ShortWidth = 0.5, ShortFrom = 0.010, ShortTo = 0.022;
    /// <summary>How wide the strands of tied hair are, round the way to its tie (rad: some 10 mm and 3 mm where the head is widest).</summary>
    private const double StripWide = 0.11, StripNarrow = 0.034;
    /// <summary>How near the skin (m) hair follows this head's own scalp, and how far off it no longer does.</summary>
    private const double FollowsFrom = 0.02, FollowsTo = 0.09;
    /// <summary>Along how many points of a guide that is worked out, at most.</summary>
    private const int FollowPoints = 16;
    /// <summary>Order of the knobs (HairPortrait.KNOBS).</summary>
    private const int ClumpRadius = 0, ClumpTip = 1, Frizz = 2, Longest = 3, LockRadius = 4, LockPull = 5, LockTight = 6,
        StrandPull = 7, StrayShare = 8, StrayReach = 9, FlyawayHairs = 10, LengthSpread = 11, WispHairs = 12, WispPull = 13,
        SwayRadius = 14, SwayReach = 15, SwayLength = 16, HairWidth = 17, PartX = 18, PartFrom = 19, Tied = 20, TieX = 21, TieY = 22,
        TieZ = 23;
    /// <summary>This near a parting (m), a hair goes with the guides of its own side of it. By the nearest ones it went over the
    /// line or not as their roots fell, and the parting was a stair of bare squares a centimetre wide.</summary>
    private const double PartReach = 0.012;
    /// <summary>... but for this share of those on the line itself, fewer and fewer up to PartCrossed (m) from it, which lie over
    /// it to the other side: a parting is a thin line some hairs cross, not a bare stripe.</summary>
    private const double PartCross = 0.4, PartCrossed = 0.005;
    /// <summary>How far a parting strays from a straight line (m), and over what length: the same as the scalp seen along it
    /// (human_hair_scalp.gdshader).</summary>
    private const double PartStray = 0.0006, PartWave = 0.031;

    /// <summary>
    /// The tables of a head of hair: [guides (float[], rgba per point: the displacement from the root (m), the guide's
    /// length (m)), the points per guide, the number of guides, hairs (float[], HairTexels rgba per hair), the number of
    /// hairs, then HairCover.Of's four]. [points], [size] per guide, [colours], [free] are the asset's; [weight] how many roots each scalp triangle
    /// takes, [density] the hair's at each of its vertices; [scalp] the neutral head's, which the guides grew on, [own]
    /// this head's (empty: the same); [samples] the points a guide is given in the table.
    /// </summary>
    public Godot.Collections.Array Build(Vector3[] points, int size, Color[] colours, float[] free, float[] weight, float[] density,
        int[] triangles, Vector3[] scalp, Vector3[] normal, Vector3[] own, Vector3 centre, int hairs, int samples, double[] knobs, long seed)
    {
        int guides = size > 1 ? points.Length / size : 0;
        if (guides == 0 || hairs <= 0)
            return new Godot.Collections.Array();
        var random = new Random((int)(seed & 0x7FFFFFFF));
        var root = new Vector3[guides];  // on the neutral head
        var length = new double[guides];
        var shape = new Vector3[guides * samples];  // displacement from the root
        for (int g = 0; g < guides; g++)
        {
            root[g] = points[g * size];
            for (int i = 1; i < size; i++)
                length[g] += points[g * size + i].DistanceTo(points[g * size + i - 1]);
            for (int i = 0; i < samples; i++)
                shape[g * samples + i] = Smooth(points, g * size, size, i / (double)(samples - 1)) - root[g];
        }
        Straighten(root, shape, samples, length);
        Relax(shape, samples, length);
        byte[] kind = Kinds(root, shape, samples, length, free);
        var kept = new List<int>();
        for (int g = 0; g < guides; g++)
            if (length[g] > 0.001 && kind[g] == OnScalp)
                kept.Add(g);
        var near = new Grid(root, kept, 0.012);
        Sway(root, shape, samples, length, kept, centre, knobs, random);
        Grid big = GatherLocks(root, shape, samples, length, kept, knobs, random);
        Around skull = Around.Of(scalp, centre);
        KeepOff(root, shape, samples, length, scalp, normal, skull);
        var landed = new Vector3[guides];
        if (own.Length == scalp.Length && own.Length > 0)
            FollowScalp(root, shape, samples, scalp, own, landed, skull);
        else
        {
            own = scalp;
            Array.Copy(root, landed, guides);
        }

        Grid rim = Rim(ref root, ref shape, ref length, ref landed, samples, near, triangles, scalp, normal, own, weight, density, random);
        // How the hairs are shared out: the scalp's, a few on each flyaway, the tail's or the bun's.
        var flyaways = new List<int>();
        var tied = new List<int>();
        for (int g = 0; g < guides; g++)
        {
            if (length[g] <= 0.001)
                continue;
            if (kind[g] == Flyaway)
                flyaways.Add(g);
            else if (kind[g] == OnTie)
                tied.Add(g);
        }
        int loose = Math.Min((int)(flyaways.Count * knobs[FlyawayHairs]), hairs / 8);
        int onTie = (int)((long)(hairs - loose) * tied.Count / guides);
        int onScalp = kept.Count > 0 ? hairs - loose - onTie : 0;
        var cumulative = new double[weight.Length];
        double total = 0.0;
        // Per triangle, how fine its hairs are: 0 as the others, 1 as those seen one by one.
        double fine = Math.Min(FineWidth / Math.Max(knobs[HairWidth], 1e-6), 1.0);
        double more = Math.Min(1.0 / fine, FineRoots) - 1.0;
        bool[] parts = Partings(root, shape, samples, length, near, triangles, scalp, weight);
        var finer = new double[weight.Length];
        for (int t = 0; t < weight.Length; t++)
        {
            double full = (density[triangles[t * 3]] + density[triangles[t * 3 + 1]] + density[triangles[t * 3 + 2]]) / 3.0;
            finer[t] = parts[t] ? 1.0 : 1.0 - Smoothstep(0.35, 0.95, full);
            total += weight[t] * (1.0 + more * finer[t]);
            cumulative[t] = total;
        }
        if (total <= 0.0)
            onScalp = 0;
        // Where the scalp's hairs are rooted: one in each equal share of its hair, as even as follicles, where chance
        // leaves gaps.
        var at = new Vector3[onScalp];
        var here = new Vector3[onScalp];
        var thick = new double[onScalp];
        var thin = new double[onScalp];
        for (int h = 0; h < onScalp; h++)
        {
            int t = Math.Min(Below(cumulative, (h + random.NextDouble()) / onScalp * total), weight.Length - 1);
            double r1 = Math.Sqrt(random.NextDouble()), r2 = random.NextDouble();
            double a = 1.0 - r1, b = r1 * (1.0 - r2), c = r1 * r2;
            int i0 = triangles[t * 3], i1 = triangles[t * 3 + 1], i2 = triangles[t * 3 + 2];
            at[h] = scalp[i0] * a + scalp[i1] * b + scalp[i2] * c;
            here[h] = own[i0] * a + own[i1] * b + own[i2] * c;
            thick[h] = density[i0] * a + density[i1] * b + density[i2] * c;
            thin[h] = parts[t] ? 1.0 : 1.0 - Smoothstep(0.35, 0.95, thick[h]);
        }
        Strips strips = knobs[Tied] > 0.5 ? new Strips(new Vector3(knobs[TieX], knobs[TieY], knobs[TieZ]), random) : null;
        Grid wisps = null;
        if (knobs[WispHairs] > 1.0 && onScalp > 0)
        {
            var middles = new List<int>();
            for (int h = 0; h < onScalp; h++)
                if (random.NextDouble() < 1.0 / knobs[WispHairs])
                    middles.Add(h);
            wisps = new Grid(at, middles, 0.004);
        }

        var table = new float[(hairs + HairsARow - 1) / HairsARow * HairsARow * HairTexels * 4];
        int[] rank = Order(hairs);
        var found = new int[3];
        var apart = new double[3];
        var two = new int[2];
        var far = new double[2];
        var share = new double[3];
        var around = new int[12];
        var howFar = new double[12];
        var some = new int[5];
        var someFar = new double[5];
        int made = Math.Min(hairs, onScalp + loose + onTie);
        for (int h = 0; h < made; h++)
        {
            Vector3 rooted = h < onScalp ? here[h] : Vector3.Zero, off = Vector3.Zero, wisp = Vector3.Zero;
            double wide = 1.0, solid = 1.0, stray = 0.0, sparse = 0.0;
            int lockTag = 63, bigTag = 63, bigSeed = 32, wispSeed = 32;
            bool isFlyaway = false, isSmall = false;
            share[0] = 1.0;
            share[1] = share[2] = 0.0;
            if (h < onScalp)
            {
                // (No two alike, or the hairline is a comb.)
                wide = 1.0 + (fine * (0.7 + 0.6 * random.NextDouble()) - 1.0) * thin[h];
                solid = 1.0 - Smoothstep(0.3, 0.9, thin[h]);
                sparse = 1.0 - Smoothstep(0.1, 0.9, thick[h]);
                // Where hair is sparse (the hairline, round a bald crown), some of it has stopped growing: short, fine hairs.
                isSmall = rim != null && random.NextDouble() < sparse * SmallHairs;
                if (isSmall)
                {
                    rim.Nearest(at[h], some, someFar);
                    found[0] = found[1] = found[2] = some[random.Next(some.Length)];
                    off = at[h] - root[found[0]];
                    solid = 0.0;
                }
            }
            if (h < onScalp && !isSmall)
            {
                near.Nearest(at[h], found, apart);
                Vector3 from = at[h] - centre;
                if (from.Z > knobs[PartFrom] && Math.Abs((double)from.X - knobs[PartX]) < PartReach)
                {
                    double along = (from.Z - knobs[PartFrom]) / PartWave * Math.Tau;
                    double line = knobs[PartX] + PartStray * (0.8 * Math.Sin(along) + 0.2 * Math.Sin(along * 2.7));
                    double side = from.X >= line ? 1.0 : -1.0;
                    if (random.NextDouble() < PartCross * (1.0 - Math.Abs(from.X - line) / PartCrossed))
                        side = -side;
                    OnItsSide(at[h], side, centre.X + knobs[PartX], root, near, around, howFar, found, apart);
                }
                Between(shape, samples, length, found, apart, share, random);
                off = at[h] - root[found[0]];
                lockTag = Middle(apart[0], apart[1], found[0] != found[1]);
                if (big != null)
                {
                    big.Nearest(at[h], two, far);
                    bigTag = Middle(far[0], far[1], two[0] != two[1]);
                    bigSeed = (int)(Hash(two[0] * 7 + 3) * 63.0);
                }
                if (wisps != null)
                {
                    wisps.Nearest(at[h], two, far);
                    wisp = at[two[0]] - at[h];
                    wispSeed = (int)(Hash(two[0] * 13 + 5) * 63.0);
                }
                if (strips != null)
                    (bigTag, bigSeed, lockTag, wispSeed) = strips.Of(from);
                if (random.NextDouble() < knobs[StrayShare])
                {
                    stray = knobs[StrayReach] * (0.4 + 0.6 * random.NextDouble());
                    wisp = Vector3.Zero;
                    wide = Math.Min(wide, fine);
                    solid = 0.0;
                }
            }
            else if (h >= onScalp)
            {
                isFlyaway = h < onScalp + loose;
                int g = isFlyaway ? flyaways[(h - onScalp) % flyaways.Count] : tied[(h - onScalp - loose) % tied.Count];
                found[0] = found[1] = found[2] = g;
                Vector3 along = shape[g * samples + 1].Normalized();
                Vector3 aside = along.Cross(Mathf.Abs(along.Y) < 0.9 ? Vector3.Up : Vector3.Right).Normalized();
                double angle = random.NextDouble() * Math.Tau;
                double reach = Math.Sqrt(random.NextDouble());
                off = (aside * Math.Cos(angle) + along.Cross(aside) * Math.Sin(angle)) * (reach * knobs[ClumpRadius] * (isFlyaway ? 0.5 : 1.0));
                rooted = landed[g] + off;
                lockTag = (int)((1.0 - reach) * 63.0);
                bigSeed = wispSeed = (int)(Hash(g * 7 + 3) * 63.0);
                if (isFlyaway)
                {
                    wide = fine;
                    solid = 0.0;
                }
            }
            double grown = length[found[0]] * share[0] + length[found[1]] * share[1] + length[found[2]] * share[2];
            double full = Smoothstep(ShortFrom, ShortTo, grown);
            wide *= ShortWidth + (1.0 - ShortWidth) * full;
            solid *= full;  // (seen through where it is thinner than a pixel: fewer of them, opaque, were black strokes on bare skin)
            double layer = 0.0, clipped = 0.0;
            for (int j = 0; j < 3; j++)
            {
                Color info = found[j] < colours.Length ? colours[found[j]] : new Color(1.0f, 0.5f, 0.5f, 1.0f);
                layer += info.B * share[j];
                clipped += info.R * share[j];
            }
            double left = 1.0 - knobs[LengthSpread] * random.NextDouble() * random.NextDouble();
            // How strongly the hairs of a guide draw together towards the tip: some locks tight, others loose.
            double pull = isFlyaway || isSmall ? 0.0 : knobs[StrandPull] * (0.15 + 0.85 * Hash(found[0])) * (0.7 + 0.3 * random.NextDouble()) * full;
            wisp *= knobs[WispPull] * (0.4 + 0.6 * random.NextDouble()) * full;
            Vector3 rel = rooted - centre;
            int k = rank[h] / HairsARow * HairsARow * HairTexels * 4 + rank[h] % HairsARow * HairTexels * 4;
            table[k] = (float)rel.X;
            table[k + 1] = (float)rel.Y;
            table[k + 2] = (float)rel.Z;
            table[k + 3] = (float)left;
            table[k + 4] = (float)off.X;
            table[k + 5] = (float)off.Y;
            table[k + 6] = (float)off.Z;
            table[k + 7] = (float)pull;
            table[k + 8] = found[0];
            table[k + 9] = found[1];
            table[k + 10] = found[2];
            table[k + 11] = Pack(wisp.X) + Pack(wisp.Y) * 256 + Pack(wisp.Z) * 65536;
            table[k + 12] = (float)share[1];
            table[k + 13] = (float)share[2];
            table[k + 14] = (float)(Math.Round(Math.Clamp(wide, 0.0, 1.0) * 100.0) + Math.Clamp(solid, 0.0, 1.0) * 0.99);
            table[k + 15] = (float)(knobs[Frizz] * (0.3 + 1.4 * random.NextDouble()) + stray);
            table[k + 16] = (float)random.NextDouble();
            table[k + 17] = (float)layer;
            table[k + 18] = lockTag + bigTag * 64 + bigSeed * 4096 + wispSeed * 262144;
            // How far along the style's longest strand its end is: what a shorter cut clips.
            table[k + 19] = (float)(clipped * grown * left / knobs[Longest]);
        }
        guides = root.Length;
        var bytes = new float[guides * samples * 4];
        for (int g = 0; g < guides; g++)
        {
            for (int i = 0; i < samples; i++)
            {
                int k = (g * samples + i) * 4;
                Vector3 p = shape[g * samples + i];
                bytes[k] = (float)p.X;
                bytes[k + 1] = (float)p.Y;
                bytes[k + 2] = (float)p.Z;
                bytes[k + 3] = (float)length[g];
            }
        }
        var all = new Godot.Collections.Array { bytes, samples, guides, table, made };
        double relief = knobs[Tied] > 0.5 ? TiedRelief : LockRelief;
        all.AddRange(HairCover.Of(table, HairTexels * 4, hairs, bytes, samples, knobs[HairWidth], relief, own, centre, skull));
        all[3] = InLayers(table, HairTexels * 4, hairs, bytes, samples, relief);
        return all;
    }

    /// <summary>
    /// The strands of a tied head of hair: all of it runs to its tie, so that two hairs lie in one strand when they go the same way round
    /// it, wherever along the way they are rooted. By where they are rooted, as loose hair's, each place showed hairs of ten locks
    /// lying over one another, and a tied head was one even brown. In wide strands, and in each of these narrow ones.
    /// </summary>
    private sealed class Strips
    {
        private readonly Vector3 _across, _aside;
        private readonly double[] _wide, _narrow;  // where each ends (rad round the tie's way, 0 .. a turn)
        private readonly int[] _wideSeed, _narrowSeed;

        internal Strips(Vector3 tie, Random random)
        {
            Vector3 axis = tie.Normalized();
            _across = axis.Cross(Mathf.Abs(axis.X) < 0.9 ? Vector3.Right : Vector3.Up).Normalized();
            _aside = axis.Cross(_across);
            (_wide, _wideSeed) = Cut(StripWide, random);
            (_narrow, _narrowSeed) = Cut(StripNarrow, random);
        }

        private static (double[], int[]) Cut(double width, Random random)
        {
            var ends = new List<double>();
            var seeds = new List<int>();
            for (double at = 0.0; at < Math.Tau;)
            {
                at += width * Math.Exp(Gauss(random) * 0.45);
                ends.Add(Math.Min(at, Math.Tau));
                seeds.Add(random.Next(64));
            }
            return (ends.ToArray(), seeds.ToArray());
        }

        /// <summary>Of a hair rooted [from] the skull's centre: how far in its wide strand it is (0 at its edge .. 63 in its middle) and that
        /// strand's own number, then the same of its narrow one.</summary>
        internal (int, int, int, int) Of(Vector3 from)
        {
            double round = Math.Atan2(from.Dot(_aside), from.Dot(_across));
            if (round < 0.0)
                round += Math.Tau;
            int i = Math.Min(Below(_wide, round), _wide.Length - 1), j = Math.Min(Below(_narrow, round), _narrow.Length - 1);
            return (Within(_wide, i, round), _wideSeed[i], Within(_narrow, j, round), _narrowSeed[j]);
        }

        private static int Within(double[] ends, int i, double round)
        {
            double start = i > 0 ? ends[i - 1] : 0.0;
            double half = Math.Max(0.5 * (ends[i] - start), 1e-6);
            return (int)(Math.Clamp(Math.Min(round - start, ends[i] - round) / half, 0.0, 1.0) * 63.0);
        }
    }

    /// <summary>
    /// Guides for the short fine hairs of a hairline (SmallHairs), added after the others: rooted where hair thins out ([weight], [density]:
    /// Build's), each turned its own way from that of the hair around it. Null where hair thins out nowhere.
    /// </summary>
    private static Grid Rim(ref Vector3[] root, ref Vector3[] shape, ref double[] length, ref Vector3[] landed, int samples, Grid near,
        int[] triangles, Vector3[] scalp, Vector3[] normal, Vector3[] own, float[] weight, float[] density, Random random)
    {
        var cumulative = new double[weight.Length];
        double total = 0.0;
        for (int t = 0; t < weight.Length; t++)
        {
            double full = (density[triangles[t * 3]] + density[triangles[t * 3 + 1]] + density[triangles[t * 3 + 2]]) / 3.0;
            total += weight[t] * (1.0 - Smoothstep(0.1, 0.9, full));
            cumulative[t] = total;
        }
        int before = root.Length;
        if (total <= 0.0 || before == 0)
            return null;
        Array.Resize(ref root, before + RimGuides);
        Array.Resize(ref shape, (before + RimGuides) * samples);
        Array.Resize(ref length, before + RimGuides);
        Array.Resize(ref landed, before + RimGuides);
        var added = new List<int>();
        var found = new int[1];
        var apart = new double[1];
        for (int g = before; g < root.Length; g++)
        {
            int t = Math.Min(Below(cumulative, (g - before + random.NextDouble()) / RimGuides * total), weight.Length - 1);
            double r1 = Math.Sqrt(random.NextDouble()), r2 = random.NextDouble();
            double a = 1.0 - r1, b = r1 * (1.0 - r2), c = r1 * r2;
            int i0 = triangles[t * 3], i1 = triangles[t * 3 + 1], i2 = triangles[t * 3 + 2];
            root[g] = scalp[i0] * a + scalp[i1] * b + scalp[i2] * c;
            landed[g] = own[i0] * a + own[i1] * b + own[i2] * c;
            Vector3 outward = (normal[i0] * a + normal[i1] * b + normal[i2] * c).Normalized();
            near.Nearest(root[g], found, apart);
            double of = length[found[0]];
            // Which way the hair around it goes over its first centimetre, along the skin.
            Vector3 way = shape[found[0] * samples + Math.Clamp((int)(0.01 / Math.Max(of, 0.001) * (samples - 1)), 1, samples - 1)];
            way -= outward * way.Dot(outward);
            if (way.LengthSquared() < 1e-12)
                way = outward.Cross(Vector3.Right);
            way = way.Normalized();
            double turn = Math.Clamp(Gauss(random) * RimTurn, -1.8, 1.8);
            way = way * Math.Cos(turn) + outward.Cross(way) * Math.Sin(turn);
            Vector3 aside = outward.Cross(way);
            double full = density[i0] * a + density[i1] * b + density[i2] * c;
            length[g] = Math.Min((RimShort + (RimLong - RimShort) * Math.Pow(random.NextDouble(), 1.5)) * (0.6 + 0.4 * full), 0.8 * of);
            double stands = RimStands[0] + (RimStands[1] - RimStands[0]) * random.NextDouble(), bends = Gauss(random) * RimBends;
            for (int i = 1; i < samples; i++)
            {
                double u = i / (double)(samples - 1), s = u * length[g];
                // (It stands up from its root, then lies down along the round of the skull.)
                double up = s * Math.Sin(stands) * (1.0 - 0.7 * u) - 0.5 * s * s / SkullRadius;
                shape[g * samples + i] = way * (s * Math.Cos(stands)) + aside * (s * u * bends) + outward * up;
            }
            added.Add(g);
        }
        return new Grid(root, added, 0.012);
    }

    /// <summary>A number of no more than a few units, one deviation being 1 (Box and Muller's).</summary>
    private static double Gauss(Random random) =>
        Math.Sqrt(-2.0 * Math.Log(1.0 - random.NextDouble())) * Math.Cos(Math.Tau * random.NextDouble());

    /// <summary>The guides nearest [p] on its [side] (1 or -1) of the line at [x]: into [found] and [apart], left as they were
    /// where none of those [around] it is.</summary>
    private static void OnItsSide(Vector3 p, double side, double x, Vector3[] root, Grid near, int[] around, double[] howFar,
        int[] found, double[] apart)
    {
        near.Nearest(p, around, howFar);
        int kept = 0;
        for (int j = 0; j < around.Length && kept < found.Length; j++)
        {
            if (((double)root[around[j]].X - x) * side < 0.0 || howFar[j] >= 1.0)
                continue;
            found[kept] = around[j];
            apart[kept++] = howFar[j];
        }
        for (; kept > 0 && kept < found.Length; kept++)
        {
            found[kept] = found[0];
            apart[kept] = 1.0;
        }
    }

    /// <summary>How far in its lock a hair is, 0 (between two) .. 63 (in its middle), from how far the lock's middle and
    /// the next one's are.</summary>
    internal static int Middle(double nearest, double next, bool another) =>
        another ? (int)(Math.Clamp((next - nearest) / Math.Max(next, 1e-6), 0.0, 1.0) * 63.0) : 63;

    internal static int Pack(double v) => (int)Math.Round((Math.Clamp(v / WispReach, -1.0, 1.0) * 0.5 + 0.5) * 255.0);

    /// <summary>
    /// Hair lies on the skin, not in it: a guide's points are grown centimetres apart, and what is drawn between two of
    /// them cut through the round of the skull -- hair parted flat came out of the skin half a centimetre from its root,
    /// and left the parting as wide.
    /// </summary>
    internal static void KeepOff(Vector3[] root, Vector3[] shape, int samples, double[] length, Vector3[] scalp, Vector3[] normal,
        Around skull)
    {
        for (int g = 0; g < root.Length; g++)
        {
            double step = length[g] / (samples - 1);
            double clear = Clear + Math.Min(step * step / SkullRound, 0.002);
            for (int i = 1; i < samples; i++)
            {
                Vector3 p = root[g] + shape[g * samples + i];
                int cell = skull.CellOf(p);
                if (p.DistanceSquaredTo(scalp[skull.Vertex[cell]]) > 0.02 * 0.02)
                    continue;
                double over = 0.0, sum = 0.0;
                Vector3 outward = Vector3.Zero;
                for (int j = 0; j < 3; j++)
                {
                    int v = skull.Vertex[cell + j];
                    Vector3 from = p - scalp[v];
                    double w = 1.0 / (from.LengthSquared() + 1e-6);
                    over += from.Dot(normal[v]) * w;
                    outward += normal[v] * w;
                    sum += w;
                }
                double under = clear * Math.Min(i * step / ClearFrom, 1.0) - over / sum;
                if (under > 0.0)
                    shape[g * samples + i] += outward.Normalized() * under;
            }
        }
    }

    internal static double Smoothstep(double from, double to, double x)
    {
        double t = Math.Clamp((x - from) / (to - from), 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }

    /// <summary>A few guides are crumpled where they were kept out of the face again and again as they grew: they take
    /// the shape of the nearest one that is not.</summary>
    private static void Straighten(Vector3[] root, Vector3[] shape, int samples, double[] length)
    {
        var kept = new List<int>();
        var turn = new double[root.Length];
        for (int g = 0; g < root.Length; g++)
        {
            if (length[g] <= 0.001)
                continue;
            kept.Add(g);
            for (int i = 2; i < samples; i++)
            {
                Vector3 a = shape[g * samples + i - 1] - shape[g * samples + i - 2], b = shape[g * samples + i] - shape[g * samples + i - 1];
                if (a.LengthSquared() > 1e-14 && b.LengthSquared() > 1e-14)
                    turn[g] += Math.Acos(Math.Clamp(a.Normalized().Dot(b.Normalized()), -1.0, 1.0));
            }
        }
        if (kept.Count < 12)
            return;
        var rates = new double[kept.Count];
        for (int k = 0; k < rates.Length; k++)
            rates[k] = turn[kept[k]] / length[kept[k]];
        Array.Sort(rates);
        double most = rates[rates.Length / 2] * Crumpled;
        var good = new List<int>();
        var bad = new List<int>();
        foreach (int g in kept)
            (turn[g] > Math.Max(most * length[g], CrumpledTurn) ? bad : good).Add(g);
        var near = new Grid(root, good, 0.012);
        var found = new int[1];
        var apart = new double[1];
        foreach (int g in bad)
        {
            near.Nearest(root[g], found, apart);
            Array.Copy(shape, found[0] * samples, shape, g * samples, samples);
            length[g] = length[found[0]];
        }
    }

    /// <summary>What is left of that along guides that are crumpled for a part of their length: the points where they turn
    /// far more sharply than the head's hair does are drawn between their neighbours.</summary>
    private static void Relax(Vector3[] shape, int samples, double[] length)
    {
        // (One guide in seven tells the head's.)
        var turns = new List<double>();
        for (int g = 0; g < length.Length; g += 7)
            if (length[g] > 0.001)
                for (int i = 1; i < samples - 1; i++)
                    turns.Add(Math.Acos(Math.Clamp(Straightness(shape, g * samples + i), -1.0, 1.0)));
        if (turns.Count == 0)
            return;
        turns.Sort();
        double least = Math.Cos(Math.Min(Math.Max(turns[turns.Count / 2] * SharpTurn, SharpLeast), Math.PI));
        for (int g = 0; g < length.Length; g++)
        {
            if (length[g] <= 0.001)
                continue;
            for (int pass = 0; pass < RelaxPasses; pass++)
            {
                bool sharp = false;
                for (int i = 1; i < samples - 1; i++)
                {
                    int at = g * samples + i;
                    if (Straightness(shape, at) >= least)
                        continue;
                    shape[at] = shape[at] * 0.4 + (shape[at - 1] + shape[at + 1]) * 0.3;
                    sharp = true;
                }
                if (!sharp)
                    break;
            }
        }
    }

    /// <summary>The cosine of a guide's turn at its point [at]: 1 = it goes straight on.</summary>
    private static double Straightness(Vector3[] shape, int at)
    {
        Vector3 a = shape[at] - shape[at - 1], b = shape[at + 1] - shape[at];
        double along = Math.Sqrt(a.LengthSquared() * b.LengthSquared());
        return along > 1e-14 ? a.Dot(b) / along : 1.0;
    }

    /// <summary>Per scalp triangle, whether hair goes two ways from it: of the guides around it, two leave at more than a
    /// right angle. Curls go every way everywhere: where much of a head does, none of it is a parting.</summary>
    private static bool[] Partings(Vector3[] root, Vector3[] shape, int samples, double[] length, Grid near, int[] triangles,
        Vector3[] scalp, float[] weight)
    {
        var parts = new bool[weight.Length];
        var found = new int[6];
        var apart = new double[6];
        var way = new Vector3[6];
        int hairy = 0, many = 0;
        for (int t = 0; t < parts.Length; t++)
        {
            if (weight[t] <= 0.0f)
                continue;
            near.Nearest((scalp[triangles[t * 3]] + scalp[triangles[t * 3 + 1]] + scalp[triangles[t * 3 + 2]]) / 3.0, found, apart);
            for (int j = 0; j < 6; j++)
            {
                int g = found[j], i = Math.Clamp((int)(0.02 / Math.Max(length[g], 0.001) * (samples - 1)), 1, samples - 1);
                way[j] = shape[g * samples + i].Normalized();
                for (int k = 0; k < j; k++)
                    parts[t] |= way[j].Dot(way[k]) < 0.0;
            }
            hairy++;
            many += parts[t] ? 1 : 0;
        }
        return many > hairy * PartedAtMost ? new bool[weight.Length] : parts;
    }

    private static byte[] Kinds(Vector3[] root, Vector3[] shape, int samples, double[] length, float[] free)
    {
        var kind = new byte[root.Length];
        var kept = new List<int>();
        for (int g = 0; g < root.Length; g++)
        {
            if (g < free.Length && (Math.Abs(free[g] - TailFixed) < 1e-5 || Math.Abs(free[g] - BunFixed) < 1e-5
                || Math.Abs(free[g] - WrapFixed) < 1e-5))
                kind[g] = OnTie;
            else if (length[g] > 0.001)
                kept.Add(g);
        }
        var near = new Grid(root, kept, 0.012);
        var found = new int[6];
        var apart = new double[6];
        var alone = new List<int>();
        foreach (int g in kept)
        {
            near.Nearest(root[g], found, apart);
            double least = 1.0;
            foreach (int f in found)
                if (f != g)
                    least = Math.Min(least, Unlike(shape, samples, length, g, f));
            if (least > Loner)
                alone.Add(g);
        }
        foreach (int g in alone)
            kind[g] = Flyaway;
        return kind;
    }

    /// <summary>
    /// Hair grown on the neutral head laid on this one: near the skin each point goes where the scalp under it went, and
    /// less and less farther off. [landed]: where the guides are rooted then. The one transform a style's shared mesh is
    /// carried by leaves up to 3 mm between the two: hair lying flat by a parting ran under the skin for a centimetre.
    /// </summary>
    internal static void FollowScalp(Vector3[] root, Vector3[] shape, int samples, Vector3[] scalp, Vector3[] own, Vector3[] landed,
        Around skull)
    {
        int step = Math.Max((samples - 1) / FollowPoints, 1);
        var moved = new Vector3[(samples - 1) / step + 2];
        for (int g = 0; g < root.Length; g++)
        {
            for (int k = 0; k < moved.Length; k++)
            {
                Vector3 p = root[g] + shape[g * samples + Math.Min(k * step, samples - 1)];
                moved[k] = Vector3.Zero;
                int cell = skull.CellOf(p);
                double apart = p.DistanceTo(scalp[skull.Vertex[cell]]);
                if (apart > FollowsTo)
                    continue;
                double sum = 0.0;
                for (int j = 0; j < Around.Kept; j++)
                {
                    int v = skull.Vertex[cell + j];
                    double w = 1.0 / (p.DistanceSquaredTo(scalp[v]) + 1e-6);
                    moved[k] += (own[v] - scalp[v]) * w;
                    sum += w;
                }
                moved[k] *= (1.0 - Math.Clamp((apart - FollowsFrom) / (FollowsTo - FollowsFrom), 0.0, 1.0)) / sum;
            }
            landed[g] = root[g] + moved[0];
            for (int i = 0; i < samples; i++)
                shape[g * samples + i] += moved[i / step].Lerp(moved[i / step + 1], i % step / (double)step) - moved[0];
        }
    }

    /// <summary>A guide at [t] (0..1), on the smooth curve through its points (Catmull-Rom).</summary>
    internal static Vector3 Smooth(Vector3[] points, int first, int size, double t)
    {
        double at = t * (size - 1);
        int i = Math.Min((int)at, size - 2);
        double u = at - i;
        Vector3 b = points[first + i], c = points[first + i + 1];
        Vector3 a = i > 0 ? points[first + i - 1] : b * 2.0 - c;
        Vector3 d = i + 2 < size ? points[first + i + 2] : c * 2.0 - b;
        return (b * 2.0 + (c - a) * u + (a * 2.0 - b * 5.0 + c * 4.0 - d) * (u * u) + (b * 3.0 - a - c * 3.0 + d) * (u * u * u)) * 0.5;
    }

    /// <summary>
    /// No two parts of a head of hair fall alike: every few centimetres it waves its own way (SwayReach m aside, a wave in
    /// SwayLength m of hair), one part passing into the next. Combed all by one rule, a head of hair is a helmet: it
    /// catches the light in one smooth sheet.
    /// </summary>
    private static void Sway(Vector3[] root, Vector3[] shape, int samples, double[] length, List<int> kept, Vector3 centre,
        double[] knobs, Random random)
    {
        double radius = knobs[SwayRadius];
        bool tied = knobs[Tied] > 0.5;
        if (radius <= 0.0 || knobs[SwayReach] <= 0.0 || kept.Count == 0)
            return;
        List<int> middles = Apart(root, kept, radius, random);
        var grid = new Grid(root, middles, radius);
        var phase = new Dictionary<int, double[]>();
        foreach (int m in middles)
            phase[m] = new[] { random.NextDouble() * Math.Tau, random.NextDouble() * Math.Tau, 0.7 + 0.6 * random.NextDouble() };
        var found = new int[3];
        var apart = new double[3];
        foreach (int g in kept)
        {
            grid.Nearest(root[g], found, apart);
            var weight = new double[3];
            double sum = 0.0;
            for (int j = 0; j < 3; j++)
            {
                weight[j] = 1.0 / Math.Pow(apart[j] + 0.15 * radius, 3.0);
                sum += weight[j];
            }
            // (Along the guide as it was: read off the point just moved, the way it goes turned with it, more at each point where
            // they lie nearer each other than they are moved, and wavy hair wound into springs a centimetre long.)
            Vector3 before = shape[g * samples];
            for (int i = 1; i < samples; i++)
            {
                double t = i / (double)(samples - 1), s = t * length[g];
                Vector3 along = (shape[g * samples + i] - before).Normalized();
                before = shape[g * samples + i];
                Vector3 outward = (root[g] + shape[g * samples + i] - centre).Normalized();
                Vector3 aside = along.Cross(outward);
                double side = 0.0, up = 0.0;
                for (int j = 0; j < 3; j++)
                {
                    double[] p = phase[found[j]];
                    double turn = Math.Tau * s / (knobs[SwayLength] * p[2]);
                    side += (Math.Sin(p[0] + turn) - Math.Sin(p[0]) * (1.0 - t)) * weight[j] / sum;
                    up += (Math.Sin(p[1] + turn) - Math.Sin(p[1]) * (1.0 - t)) * weight[j] / sum;
                }
                double reach = knobs[SwayReach] * Math.Min(s / 0.04, 1.0);
                // Never into the head: what goes up may only go up. (Drawn to a tie, hair hardly goes aside.)
                shape[g * samples + i] += (aside * (side * (tied ? 0.3 : 1.0)) + outward * Math.Max(up * (tied ? 0.8 : 0.6), 0.0)) * reach;
            }
        }
    }

    /// <summary>Points of [of], at random, no two of them nearer than [radius], that leave none farther than it from one.</summary>
    private static List<int> Apart(Vector3[] point, List<int> of, double radius, Random random)
    {
        var order = new List<int>(of);
        for (int i = order.Count - 1; i > 0; i--)
        {
            int j = random.Next(i + 1);
            (order[i], order[j]) = (order[j], order[i]);
        }
        var middles = new List<int>();
        foreach (int g in order)
        {
            bool free = true;
            foreach (int m in middles)
                if (point[m].DistanceSquaredTo(point[g]) < radius * radius)
                {
                    free = false;
                    break;
                }
            if (free)
                middles.Add(g);
        }
        return middles;
    }

    /// <summary>
    /// Hair hangs in locks a finger wide, each its own way: every guide is drawn towards the one at the middle of its
    /// lock, more towards the tip, as strongly as its lock holds. Guides that go another way (across a parting) or are
    /// of another length are not drawn. Returns the locks' middles.
    /// </summary>
    internal static Grid GatherLocks(Vector3[] root, Vector3[] shape, int samples, double[] length, List<int> kept, double[] knobs,
        Random random)
    {
        double radius = knobs[LockRadius];
        if (radius <= 0.0 || kept.Count == 0)
            return null;
        var grid = new Grid(root, Apart(root, kept, radius, random), Math.Max(radius, 0.012));
        if (knobs[LockPull] <= 0.0)
            return grid;
        var drawn = new Vector3[shape.Length];
        Array.Copy(shape, drawn, shape.Length);
        var found = new int[3];
        var apart = new double[3];
        foreach (int g in kept)
        {
            grid.Nearest(root[g], found, apart);
            int m = -1;
            for (int j = 0; j < 3 && m < 0; j++)
                if (Unlike(shape, samples, length, g, found[j]) < 0.3)
                    m = found[j];
            if (m < 0 || m == g)
                continue;
            double hold = knobs[LockPull] * (0.25 + 0.75 * Hash(m * 7 + 3));
            Vector3 off = root[g] - root[m];
            for (int i = 1; i < samples; i++)
            {
                double t = i / (double)(samples - 1);
                double k = hold * t * t * (3.0 - 2.0 * t);
                Vector3 towards = shape[m * samples + i] - off * (1.0 - knobs[LockTight]);
                drawn[g * samples + i] = shape[g * samples + i].Lerp(towards, k);
            }
        }
        Array.Copy(drawn, shape, shape.Length);
        return grid;
    }

    /// <summary>How differently two guides fall: the farthest apart their points are, their roots brought together, over
    /// the longer one's length.</summary>
    private static double Unlike(Vector3[] shape, int samples, double[] length, int a, int b)
    {
        double most = 0.0;
        for (int i = 2; i < samples; i += Math.Max((samples - 1) / 6, 1))
            most = Math.Max(most, shape[a * samples + i].DistanceSquaredTo(shape[b * samples + i]));
        return Math.Sqrt(most) / Math.Max(Math.Max(length[a], length[b]), 0.001);
    }

    /// <summary>The weights of a hair's three guides: the nearer the more, none for one that falls another way than the
    /// nearest (two sides of a parting, two curls out of step: their mean is neither).</summary>
    internal static void Between(Vector3[] shape, int samples, double[] length, int[] found, double[] apart, double[] share, Random random)
    {
        double sum = 0.0;
        for (int j = 0; j < 3; j++)
        {
            double w = (0.5 + random.NextDouble()) / (apart[j] * apart[j] + 4e-6);
            if (j > 0)
            {
                double unlike = Unlike(shape, samples, length, found[0], found[j]);
                w *= 1.0 - Math.Clamp((unlike - 0.1) / 0.15, 0.0, 1.0);
            }
            share[j] = w;
            sum += w;
        }
        for (int j = 0; j < 3; j++)
            share[j] /= sum;
    }

    /// <summary>The place of each hair in the table, before InLayers: any first share of them covers the whole head (levels
    /// of detail).</summary>
    internal static int[] Order(int count)
    {
        var key = new double[count];
        var at = new int[count];
        for (int i = 0; i < count; i++)
        {
            key[i] = (i * 0.6180339887498949) % 1.0;
            at[i] = i;
        }
        Array.Sort(key, at);
        var rank = new int[count];
        for (int i = 0; i < count; i++)
            rank[at[i]] = i;
        return rank;
    }

    /// <summary>
    /// The hairs of [table] ([row] floats each, laid out by Order) in Layers equal layers, the deepest first. Drawn in that
    /// order, the soft edge of a hair lies over those under it: a deep, dark hair drawn after it painted it over, and
    /// dotted black lines ran between the hairs of a lock. Within its layer each keeps its place: any first share of
    /// every layer covers the whole head. [guides], [samples], [relief]: HairCover.Trace's.
    /// </summary>
    internal static float[] InLayers(float[] table, int row, int hairs, float[] guides, int samples, double relief)
    {
        int size = hairs / Layers;
        if (size == 0)
            return table;
        // How far out a point is, against those that are where it is: from the skull's middle, or for what hangs lower from
        // the line down from it.
        const int points = 9, around = 36, up = 8, down = 48;
        const double band = 0.015;
        var path = new float[hairs * points * 3];
        HairCover.Trace(path, points, hairs, table, row, guides, samples, relief);
        var cell = new int[hairs * points];
        var far = new float[hairs * points];
        var count = new int[(up + down) * around];
        var sum = new double[count.Length];
        var squares = new double[count.Length];
        for (int i = 0; i < far.Length; i++)
        {
            double x = path[i * 3], y = path[i * 3 + 1], z = path[i * 3 + 2];
            double flat = x * x + z * z, d = Math.Sqrt(y > 0.0 ? flat + y * y : flat);
            double ring = around;
            int level = up + Math.Min((int)(-y / band), down - 1);
            if (y > 0.0)
            {
                level = Math.Min((int)(Math.Asin(Math.Min(y / d, 1.0)) / (0.5 * Math.PI) * up), up - 1);
                // (As wide near the crown as over the ears.)
                ring = Math.Max(Math.Floor(around * Math.Cos((level + 0.5) / up * 0.5 * Math.PI)), 4.0);
            }
            int c = level * around + Math.Clamp((int)((Math.Atan2(x, z) / Math.Tau + 0.5) * ring), 0, around - 1);
            cell[i] = c;
            far[i] = (float)d;
            count[c]++;
            sum[c] += d;
            squares[c] += d * d;
        }
        var outer = new double[hairs];
        var slot = new int[hairs];
        for (int h = 0; h < hairs; h++)
        {
            slot[h] = h;
            for (int i = h * points + 1; i < (h + 1) * points; i++)
            {
                int c = cell[i];
                double mean = sum[c] / count[c];
                outer[h] += (far[i] - mean) / (Math.Sqrt(Math.Max(squares[c] / count[c] - mean * mean, 0.0)) + 0.001);
            }
        }
        Array.Sort(outer, slot);
        var layer = new int[hairs];
        for (int i = 0; i < hairs; i++)
            layer[slot[i]] = Math.Min(i / size, Layers - 1);
        var filled = new int[Layers];
        var sorted = new float[table.Length];
        for (int h = 0; h < hairs; h++)
            Array.Copy(table, h * row, sorted, (layer[h] * size + filled[layer[h]]++) * row, row);
        return sorted;
    }

    /// <summary>0..1, the same for the same number.</summary>
    internal static double Hash(int n)
    {
        uint x = (uint)n * 2654435761u;
        x ^= x >> 15;
        x *= 2246822519u;
        x ^= x >> 13;
        return (x & 0xFFFFFF) / 16777216.0;
    }

    internal static int Below(double[] a, double value)
    {
        int lo = 0, hi = a.Length;
        while (lo < hi)
        {
            int mid = (lo + hi) / 2;
            if (a[mid] < value)
                lo = mid + 1;
            else
                hi = mid;
        }
        return lo;
    }

    /// <summary>The scalp's points around each direction from the skull's centre: near the skin, those nearest a point are
    /// those its direction comes out between. Worked out once: the neutral head's never change.</summary>
    internal sealed class Around
    {
        /// <summary>Points kept per direction, and directions along a cube's side.</summary>
        public const int Kept = 4;
        private const int Side = 40;
        private static readonly object Making = new();
        private static Around _last;

        /// <summary>Per direction (CellOf), its points in the scalp, nearest first.</summary>
        public readonly int[] Vertex = new int[6 * Side * Side * Kept];
        private readonly Vector3[] _scalp;
        private readonly Vector3 _centre;

        public static Around Of(Vector3[] scalp, Vector3 centre)
        {
            lock (Making)
            {
                if (_last == null || _last._centre != centre || !_last._scalp.AsSpan().SequenceEqual(scalp))
                    _last = new Around(scalp, centre);
                return _last;
            }
        }

        private Around(Vector3[] scalp, Vector3 centre)
        {
            _scalp = scalp;
            _centre = centre;
            var way = new Vector3[scalp.Length];
            for (int v = 0; v < scalp.Length; v++)
                way[v] = (scalp[v] - centre).Normalized();
            Span<double> best = stackalloc double[Kept];
            for (int cell = 0; cell < 6 * Side * Side; cell++)
            {
                Vector3 towards = Way(cell);
                best.Fill(-2.0);
                for (int v = 0; v < scalp.Length; v++)
                {
                    double near = towards.Dot(way[v]);
                    if (near <= best[Kept - 1])
                        continue;
                    int j = Kept - 1;
                    for (; j > 0 && near > best[j - 1]; j--)
                    {
                        best[j] = best[j - 1];
                        Vertex[cell * Kept + j] = Vertex[cell * Kept + j - 1];
                    }
                    best[j] = near;
                    Vertex[cell * Kept + j] = v;
                }
            }
        }

        private static Vector3 Way(int cell)
        {
            int face = cell / (Side * Side), at = cell % (Side * Side);
            double u = (at % Side + 0.5) / Side * 2.0 - 1.0, v = (at / Side + 0.5) / Side * 2.0 - 1.0, w = face % 2 == 0 ? 1.0 : -1.0;
            return (face / 2) switch
            {
                0 => new Vector3(w, u, v).Normalized(),
                1 => new Vector3(u, w, v).Normalized(),
                _ => new Vector3(u, v, w).Normalized(),
            };
        }

        /// <summary>Where in Vertex the points around the direction of [p] are.</summary>
        public int CellOf(Vector3 p)
        {
            Vector3 d = p - _centre;
            double x = Math.Abs((double)d.X), y = Math.Abs((double)d.Y), z = Math.Abs((double)d.Z);
            double most = Math.Max(Math.Max(x, y), Math.Max(z, 1e-9)), u, v;
            int face;
            if (x >= y && x >= z)
                (face, u, v) = (d.X >= 0.0 ? 0 : 1, d.Y / most, d.Z / most);
            else if (y >= z)
                (face, u, v) = (d.Y >= 0.0 ? 2 : 3, d.X / most, d.Z / most);
            else
                (face, u, v) = (d.Z >= 0.0 ? 4 : 5, d.X / most, d.Y / most);
            int i = Math.Clamp((int)((u + 1.0) * 0.5 * Side), 0, Side - 1), j = Math.Clamp((int)((v + 1.0) * 0.5 * Side), 0, Side - 1);
            return (face * Side * Side + j * Side + i) * Kept;
        }
    }

    /// <summary>Points by the cell they are in, to find the nearest ones.</summary>
    internal sealed class Grid
    {
        private readonly double _cell;
        private readonly Vector3 _from;
        private readonly int _nx, _ny, _nz;
        private readonly int[] _start;  // per cell, where its points are in _held; one more at the end
        private readonly int[] _held;
        private readonly Vector3[] _point;

        public Grid(Vector3[] point, List<int> kept, double cell)
        {
            _point = point;
            _cell = cell;
            _held = new int[kept.Count];
            if (kept.Count == 0)
            {
                _start = new int[1];
                return;
            }
            Vector3 low = point[kept[0]], high = low;
            foreach (int g in kept)
            {
                low = low.Min(point[g]);
                high = high.Max(point[g]);
            }
            _from = low;
            _nx = (int)((high.X - low.X) / cell) + 1;
            _ny = (int)((high.Y - low.Y) / cell) + 1;
            _nz = (int)((high.Z - low.Z) / cell) + 1;
            _start = new int[_nx * _ny * _nz + 1];
            foreach (int g in kept)
                _start[CellOf(point[g]) + 1]++;
            for (int c = 1; c < _start.Length; c++)
                _start[c] += _start[c - 1];
            var filled = new int[_start.Length];
            foreach (int g in kept)
            {
                int c = CellOf(point[g]);
                _held[_start[c] + filled[c]++] = g;
            }
        }

        private int CellOf(Vector3 p) =>
            (int)((p.X - _from.X) / _cell) + _nx * ((int)((p.Y - _from.Y) / _cell) + _ny * (int)((p.Z - _from.Z) / _cell));

        /// <summary>The points nearest [p] (as many as [found] holds), nearest first (the first again when there are fewer),
        /// and how far. Looks no farther than about [within]: false when none is that near.</summary>
        public bool Nearest(Vector3 p, int[] found, double[] apart, double within = double.MaxValue)
        {
            for (int j = 0; j < found.Length; j++)
            {
                found[j] = -1;
                apart[j] = double.MaxValue;
            }
            if (_held.Length > 0)
            {
                int x = Math.Clamp((int)Math.Floor((p.X - _from.X) / _cell), 0, _nx - 1);
                int y = Math.Clamp((int)Math.Floor((p.Y - _from.Y) / _cell), 0, _ny - 1);
                int z = Math.Clamp((int)Math.Floor((p.Z - _from.Z) / _cell), 0, _nz - 1);
                Vector3 low = _from + new Vector3(x, y, z) * _cell;
                double outside = (low - p).Max(p - low - Vector3.One * _cell).Max(Vector3.Zero).LengthSquared();
                int last = Math.Max(_nx, Math.Max(_ny, _nz));
                for (int ring = 0; ring <= last; ring++)
                {
                    // No point of this ring is nearer than its cells are.
                    double least = Math.Max(ring - 1, 0) * _cell;
                    if (found[^1] >= 0 && apart[^1] * apart[^1] <= least * least + outside || least * least + outside > within * within)
                        break;
                    for (int cz = Math.Max(z - ring, 0); cz <= Math.Min(z + ring, _nz - 1); cz++)
                        for (int cy = Math.Max(y - ring, 0); cy <= Math.Min(y + ring, _ny - 1); cy++)
                        {
                            int row = _nx * (cy + _ny * cz);
                            if (Math.Abs(cz - z) == ring || Math.Abs(cy - y) == ring)
                            {
                                for (int cx = Math.Max(x - ring, 0); cx <= Math.Min(x + ring, _nx - 1); cx++)
                                    Look(cx + row, p, found, apart);
                                continue;
                            }
                            if (x - ring >= 0)
                                Look(x - ring + row, p, found, apart);
                            if (x + ring < _nx)
                                Look(x + ring + row, p, found, apart);
                        }
                }
            }
            for (int j = 0; j < found.Length; j++)
                if (found[j] < 0)
                {
                    found[j] = Math.Max(found[0], 0);
                    apart[j] = 1.0;
                }
            return apart[0] < within;
        }

        private void Look(int cell, Vector3 p, int[] found, double[] apart)
        {
            for (int i = _start[cell]; i < _start[cell + 1]; i++)
            {
                int g = _held[i];
                double d = _point[g].DistanceTo(p);
                if (d >= apart[^1])
                    continue;
                int j = found.Length - 1;
                while (j > 0 && d < apart[j - 1])
                {
                    apart[j] = apart[j - 1];
                    found[j] = found[j - 1];
                    j--;
                }
                apart[j] = d;
                found[j] = g;
            }
        }
    }
}
