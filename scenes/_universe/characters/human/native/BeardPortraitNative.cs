using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The hairs of a beard seen from close by (HairPortrait.of_beard), worked out from its strands (BeardGroom): the same two
/// tables as a head of hair's (HairPortraitNative), and per hair the triangle of skin it grows on, which carries it as the
/// face moves (BeardSkinNative). Called from worker threads.
/// </summary>
public partial class BeardPortraitNative : RefCounted
{
    /// <summary>Texels (4 floats) a hair takes in its table, and hairs in a row of it: the shader's HAIR_TEXELS,
    /// HAIRS_A_ROW.</summary>
    public const int HairTexels = 6, HairsARow = 512;
    /// <summary>How far along a strand (m) it turns with the skin it is rooted in, from the neutral head to this one: the
    /// shader's TURNS_WITH_SKIN.</summary>
    private const double TurnsWithSkin = 0.012;
    /// <summary>What a skin vertex's place in the skin and a weight are packed with.</summary>
    private const int Packed = 4096;
    /// <summary>How much finer hairs are where a beard thins out, over the others'.</summary>
    private const double EdgeWidth = 0.6;
    /// <summary>Times a hair's place is drawn again when it falls where none grows.</summary>
    private const int Draws = 6;
    /// <summary>Order of the knobs (HairPortrait.BEARD_KNOBS).</summary>
    private const int LockRadius = 0, LockPull = 1, LockTight = 2, StrandPull = 3, StrayShare = 4, StrayReach = 5, Frizz = 6,
        LengthSpread = 7, Solid = 8, Reach = 9;

    /// <summary>How thick a beard is where its zones are [z] (moustache, chin, cheeks, neck; bytes from [at]):
    /// BeardGroom.thickness.</summary>
    private static double Thick(double m, double c, double k, double n, Vector4 amounts, double connect)
    {
        double both = Math.Min(m, c);
        return Math.Clamp((m - both) * amounts.X + (c - both) * amounts.Y + both * connect * Math.Max(amounts.X, amounts.Y)
            + k * amounts.Z + n * amounts.W, 0.0, 1.0);
    }

    /// <summary>
    /// The tables of a beard: [guides (float[], rgba per point: the displacement from the root (m), the guide's length (m)),
    /// the points per guide, the number of guides, hairs (float[], HairTexels rgba per hair), the number of hairs].
    /// [points], [size] per strand, [colours], [roots] (three skin vertices each) and [weights] (theirs) are BeardGroom's; [index], [vertexOf], [uv] the triangles of the beard's
    /// skin over render vertices, [zones] 4 per skin vertex and [map] the same finer (HairHead.beard_map, [side] texels a
    /// side); [neutral], [normal] the skin the strands grew on, [own] this head's; [amounts], [connect] what of it is worn.
    /// </summary>
    public Godot.Collections.Array Build(Vector3[] points, int size, Color[] colours, int[] roots, Vector3[] weights, int[] index, int[] vertexOf, Vector2[] uv,
        byte[] map, int side, float[] zones, Vector3[] neutral, Vector3[] normal, Vector3[] own, Vector3 centre, Vector4 amounts,
        double connect, int hairs, int samples, double[] knobs, long seed)
    {
        int guides = size > 1 ? points.Length / size : 0;
        int triangles = index.Length / 3;
        if (guides == 0 || hairs <= 0 || own.Length != neutral.Length)
            return new Godot.Collections.Array();
        var random = new Random((int)(seed & 0x7FFFFFFF));
        var root = new Vector3[guides];  // on the neutral head
        var length = new double[guides];
        var shape = new Vector3[guides * samples];  // displacement from the root
        var kept = new List<int>();
        for (int g = 0; g < guides; g++)
        {
            root[g] = points[g * size];
            for (int i = 1; i < size; i++)
                length[g] += points[g * size + i].DistanceTo(points[g * size + i - 1]);
            for (int i = 0; i < samples; i++)
                shape[g * samples + i] = HairPortraitNative.Smooth(points, g * size, size, i / (double)(samples - 1)) - root[g];
            kept.Add(g);
        }
        var near = new HairPortraitNative.Grid(root, kept, 0.006);
        HairPortraitNative.Grid locks = HairPortraitNative.GatherLocks(root, shape, samples, length, kept,
            Knobs(knobs[LockRadius], knobs[LockPull], knobs[LockTight]), random);
        // From the neutral head to this one: turned as the skin under its root is, near it, and kept out of this one's.
        Vector3[] ownNormal = Normals(index, vertexOf, own, normal);
        var landed = new Vector3[guides];
        for (int g = 0; g < guides; g++)
        {
            int i0 = roots[g * 3], i1 = roots[g * 3 + 1], i2 = roots[g * 3 + 2];
            landed[g] = own[i0] * weights[g].X + own[i1] * weights[g].Y + own[i2] * weights[g].Z;
            Basis turn = Axes(own[i0], own[i1], own[i2]) * Axes(neutral[i0], neutral[i1], neutral[i2]).Transposed();
            for (int i = 1; i < samples; i++)
            {
                Vector3 from = shape[g * samples + i];
                Vector3 close = from * Math.Min(1.0, TurnsWithSkin / Math.Max(from.Length(), 1e-6));
                shape[g * samples + i] = from + turn * close - close;
            }
        }
        HairPortraitNative.KeepOff(landed, shape, samples, length, own, ownNormal, HairPortraitNative.Around.Of(own, centre));

        // Where the hairs are rooted: by the beard's thickness, one in each equal share of it.
        var dense = new double[neutral.Length];
        for (int v = 0; v < dense.Length; v++)
            dense[v] = Thick(zones[v * 4], zones[v * 4 + 1], zones[v * 4 + 2], zones[v * 4 + 3], amounts, connect);
        var cumulative = new double[triangles];
        var most = new double[triangles];
        double total = 0.0;
        for (int t = 0; t < triangles; t++)
        {
            int a = vertexOf[index[t * 3]], b = vertexOf[index[t * 3 + 1]], c = vertexOf[index[t * 3 + 2]];
            most[t] = Math.Max(dense[a], Math.Max(dense[b], dense[c]));
            total += (own[b] - own[a]).Cross(own[c] - own[a]).Length() * most[t];
            cumulative[t] = total;
        }
        if (total <= 0.0)
            return new Godot.Collections.Array();
        var table = new float[(hairs + HairsARow - 1) / HairsARow * HairsARow * HairTexels * 4];
        int[] rank = HairPortraitNative.Order(hairs);
        var found = new int[3];
        var apart = new double[3];
        var two = new int[2];
        var far = new double[2];
        var share = new double[3];
        for (int h = 0; h < hairs; h++)
        {
            int t = 0, i0 = 0, i1 = 0, i2 = 0;
            double a = 0.0, b = 0.0, c = 0.0, thick = 0.0;
            for (int draw = 0; draw < Draws; draw++)
            {
                double at = draw == 0 ? (h + random.NextDouble()) / hairs : random.NextDouble();
                t = Math.Min(HairPortraitNative.Below(cumulative, at * total), triangles - 1);
                double r1 = Math.Sqrt(random.NextDouble()), r2 = random.NextDouble();
                a = 1.0 - r1;
                b = r1 * (1.0 - r2);
                c = r1 * r2;
                i0 = vertexOf[index[t * 3]];
                i1 = vertexOf[index[t * 3 + 1]];
                i2 = vertexOf[index[t * 3 + 2]];
                thick = ThickAt(map, side, uv[index[t * 3]] * a + uv[index[t * 3 + 1]] * b + uv[index[t * 3 + 2]] * c, amounts, connect);
                if (random.NextDouble() * most[t] < thick)
                    break;
                thick = 0.0;
            }
            int k = rank[h] / HairsARow * HairsARow * HairTexels * 4 + rank[h] % HairsARow * HairTexels * 4;
            if (thick <= 0.0)
                continue;  // no hair: all its points at the head's centre, its length 0
            Vector3 there = neutral[i0] * a + neutral[i1] * b + neutral[i2] * c;
            Vector3 rooted = own[i0] * a + own[i1] * b + own[i2] * c;
            near.Nearest(there, found, apart);
            HairPortraitNative.Between(shape, samples, length, found, apart, share, random);
            Vector3 off = there - root[found[0]];
            int lockTag = HairPortraitNative.Middle(apart[0], apart[1], found[0] != found[1]), bigTag = 63, bigSeed = 32;
            if (locks != null)
            {
                locks.Nearest(there, two, far);
                bigTag = HairPortraitNative.Middle(far[0], far[1], two[0] != two[1]);
                bigSeed = (int)(HairPortraitNative.Hash(two[0] * 7 + 3) * 63.0);
            }
            double edge = HairPortraitNative.Smoothstep(0.1, 0.75, thick);
            double wide = (0.75 + 0.5 * random.NextDouble()) * (EdgeWidth + (1.0 - EdgeWidth) * edge);
            double solid = knobs[Solid] * edge;
            double stray = 0.0;
            if (random.NextDouble() < knobs[StrayShare])
            {
                stray = knobs[StrayReach] * (0.4 + 0.6 * random.NextDouble());
                solid = 0.0;
            }
            double grown = length[found[0]] * share[0] + length[found[1]] * share[1] + length[found[2]] * share[2];
            double layer = 0.0;
            for (int j = 0; j < 3; j++)
                layer += (found[j] < colours.Length ? colours[found[j]].B : 0.5) * share[j];
            double left = 1.0 - knobs[LengthSpread] * random.NextDouble() * random.NextDouble();
            double pull = knobs[StrandPull] * (0.15 + 0.85 * HairPortraitNative.Hash(found[0])) * (0.7 + 0.3 * random.NextDouble());
            Vector3 rel = rooted - centre;
            Vector3 outward = (ownNormal[i0] * a + ownNormal[i1] * b + ownNormal[i2] * c).Normalized();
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
            table[k + 11] = HairPortraitNative.Pack(0.0) * (1 + 256 + 65536);
            table[k + 12] = (float)share[1];
            table[k + 13] = (float)share[2];
            table[k + 14] = (float)(Math.Round(Math.Clamp(wide, 0.0, 1.0) * 100.0) + Math.Clamp(solid, 0.0, 1.0) * 0.99);
            table[k + 15] = (float)(knobs[Frizz] * (0.3 + 1.4 * random.NextDouble()) + stray);
            table[k + 16] = (float)random.NextDouble();
            table[k + 17] = (float)layer;
            table[k + 18] = lockTag + bigTag * 64 + bigSeed * 4096 + bigSeed * 262144;
            table[k + 19] = (float)(grown * left / knobs[Reach]);
            table[k + 20] = i0 + i1 * Packed;
            table[k + 21] = i2 + (int)Math.Round(b * (Packed - 1)) * Packed;
            table[k + 22] = (float)c;
            table[k + 23] = PackWay(outward);
        }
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
        return new Godot.Collections.Array
        {
            bytes, samples, guides, HairPortraitNative.InLayers(table, HairTexels * 4, hairs, bytes, samples, 0.0), hairs,
        };
    }

    /// <summary>The axes of a triangle of skin: along its first side, across it, off the skin (the shader's skin_axes).</summary>
    private static Basis Axes(Vector3 a, Vector3 b, Vector3 c)
    {
        Vector3 along = (b - a).Normalized(), off = (b - a).Cross(c - a).Normalized();
        return new Basis(along, off.Cross(along), off);
    }

    /// <summary>The knobs HairPortraitNative.GatherLocks reads, at their places.</summary>
    private static double[] Knobs(double radius, double pull, double tight)
    {
        var knobs = new double[18];
        knobs[4] = radius;
        knobs[5] = pull;
        knobs[6] = tight;
        return knobs;
    }

    /// <summary>How thick the beard is at [uv] of the face's square: its map, between its texels.</summary>
    private static double ThickAt(byte[] map, int side, Vector2 uv, Vector4 amounts, double connect)
    {
        double x = uv.X * side - 0.5, y = uv.Y * side - 0.5;
        int i = Math.Clamp((int)Math.Floor(x), 0, side - 2), j = Math.Clamp((int)Math.Floor(y), 0, side - 2);
        double u = Math.Clamp(x - i, 0.0, 1.0), v = Math.Clamp(y - j, 0.0, 1.0);
        int at = (j * side + i) * 4, under = at + side * 4;
        Span<double> z = stackalloc double[4];
        for (int k = 0; k < 4; k++)
            z[k] = ((map[at + k] * (1.0 - u) + map[at + 4 + k] * u) * (1.0 - v) + (map[under + k] * (1.0 - u) + map[under + 4 + k] * u) * v) / 255.0;
        return Thick(z[0], z[1], z[2], z[3], amounts, connect);
    }

    /// <summary>The normals of the skin at [at]: its triangles' mean around each vertex, the side [like]'s are on.</summary>
    private static Vector3[] Normals(int[] index, int[] vertexOf, Vector3[] at, Vector3[] like)
    {
        var sum = new Vector3[at.Length];
        for (int t = 0; t < index.Length; t += 3)
        {
            int a = vertexOf[index[t]], b = vertexOf[index[t + 1]], c = vertexOf[index[t + 2]];
            Vector3 n = (at[b] - at[a]).Cross(at[c] - at[a]);
            if (n.Dot(like[a]) < 0.0)
                n = -n;
            sum[a] += n;
            sum[b] += n;
            sum[c] += n;
        }
        for (int v = 0; v < sum.Length; v++)
            sum[v] = sum[v].LengthSquared() > 1e-20 ? sum[v].Normalized() : like[v];
        return sum;
    }

    /// <summary>A direction in 24 bits (octahedral, 12 an axis): the shader's way_of.</summary>
    private static float PackWay(Vector3 n)
    {
        double sum = Math.Abs((double)n.X) + Math.Abs((double)n.Y) + Math.Abs((double)n.Z);
        double x = n.X / sum, y = n.Y / sum;
        if (n.Z < 0.0)
            (x, y) = ((1.0 - Math.Abs(y)) * (x >= 0.0 ? 1.0 : -1.0), (1.0 - Math.Abs(x)) * (y >= 0.0 ? 1.0 : -1.0));
        return (int)Math.Round((x * 0.5 + 0.5) * 4095.0) + (int)Math.Round((y * 0.5 + 0.5) * 4095.0) * 4096;
    }
}
