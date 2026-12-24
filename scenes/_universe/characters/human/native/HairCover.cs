using System;
using Godot;

/// <summary>
/// From where the light gets to each place in a head of hair seen from close by (HairPortraitNative), past the hairs that
/// lie over it there: what parts a lock from the one it lies on. By where a hair is rooted in its lock, as it was, one of a
/// furrow stayed dark all the way down the top of the hair, and long hair was straw. Over a centimetre and a half: the shade
/// of the whole head of hair is HairVolume's.
/// </summary>
internal static class HairCover
{
    /// <summary>A cell's side at least (m), and the most cells of a head.</summary>
    private const double Finest = 0.0025;
    private const int MostCells = 1000000;
    /// <summary>One hair in so many is laid in the cells, for so many.</summary>
    private const int Every = 3;
    /// <summary>What hairs hide of what is behind them, over a metre of them, at most: under the surface it is the depth that
    /// counts, not how many hairs there are in it.</summary>
    private const double Fullest = 800.0;
    /// <summary>How much of the light the hairs in its way stop, over what they hide.</summary>
    private const double Stopped = 1.5;
    /// <summary>How far on its way out the light is followed (m), and the length each step stands for. (From past the hairs
    /// beside it: taken from its own cell on, those of the surface were in the dark, and a thick fringe was black.)</summary>
    private static readonly double[] Steps = { 0.0045, 0.0076, 0.0115, 0.0164 };
    private static readonly double[] Lengths = { 0.0025, 0.0031, 0.0039, 0.0049 };
    /// <summary>The empty cells around the hair: as many as the longest step takes, and one.</summary>
    private const int Around = 8;
    /// <summary>How far under the scalp (m) nothing gets through.</summary>
    private const double UnderScalp = 0.004;

    /// <summary>
    /// [rgba bytes, how many cells each way, the first one's corner from the skull's centre (m), the size of them all (m)] of
    /// the hairs of [table] (HairPortraitNative.Build's, [row] floats a hair, the first [hairs]) around the guides of [guides]
    /// (its own, [samples] points each). A cell's a is the share of the ways the light may come from that are free, 0..1; its
    /// rgb how much more of them on which side, -1..1 along each axis (the shader's cover_of). [width] a hair's (m), [relief]
    /// how far a lock's middle stands over its edges (m), [scalp] from the skull's [centre], by direction in [skull].
    /// </summary>
    public static Godot.Collections.Array Of(float[] table, int row, int hairs, float[] guides, int samples, double width, double relief,
        Vector3[] scalp, Vector3 centre, HairPortraitNative.Around skull)
    {
        int points = (samples - 1) / 2 + 1, laid = Math.Max(hairs / Every, Math.Min(hairs, 4000));
        var path = new float[laid * points * 3];
        Trace(path, points, laid, table, row, guides, samples, relief);
        double x0 = 1.0, y0 = 1.0, z0 = 1.0, x1 = -1.0, y1 = -1.0, z1 = -1.0;
        for (int i = 0; i < path.Length; i += 3)
        {
            x0 = Math.Min(x0, path[i]);
            x1 = Math.Max(x1, path[i]);
            y0 = Math.Min(y0, path[i + 1]);
            y1 = Math.Max(y1, path[i + 1]);
            z0 = Math.Min(z0, path[i + 2]);
            z1 = Math.Max(z1, path[i + 2]);
        }
        double cell = Math.Max(Finest, Math.Cbrt((x1 - x0 + 0.01) * (y1 - y0 + 0.01) * (z1 - z0 + 0.01) / MostCells));
        x0 -= Around * cell;
        y0 -= Around * cell;
        z0 -= Around * cell;
        int nx = (int)((x1 - x0) / cell) + Around + 1, ny = (int)((y1 - y0) / cell) + Around + 1, nz = (int)((z1 - z0) / cell) + Around + 1;
        var hides = new float[nx * ny * nz];
        double each = width * hairs / laid / (cell * cell * cell);
        for (int h = 0; h < laid; h++)
        {
            double wide = Math.Floor(table[h * row + 14]) * 0.01 * each;
            for (int i = 0; i < points - 1 && wide > 0.0; i++)
            {
                int at = (h * points + i) * 3;
                double x = (path[at] - x0) / cell, y = (path[at + 1] - y0) / cell, z = (path[at + 2] - z0) / cell;
                double dx = (path[at + 3] - path[at]) / cell, dy = (path[at + 4] - path[at + 1]) / cell, dz = (path[at + 5] - path[at + 2]) / cell;
                double length = Math.Sqrt(dx * dx + dy * dy + dz * dz);
                int steps = (int)length + 1;
                var here = (float)(wide * length * cell / steps);
                for (int s = 0; s < steps; s++)
                {
                    double t = (s + 0.5) / steps;
                    hides[(int)(x + dx * t) + nx * ((int)(y + dy * t) + ny * (int)(z + dz * t))] += here;
                }
            }
        }
        for (int i = 0; i < hides.Length; i++)
            if (hides[i] > 0.0f)
                hides[i] = (float)(Fullest * (1.0 - Math.Exp(-hides[i] / Fullest)));
        Even(hides, 1, nx, nx, ny, nx * ny, nz);
        Even(hides, nx, ny, 1, nx, nx * ny, nz);
        Even(hides, nx * ny, nz, 1, nx, nx, ny);
        var hairy = new bool[hides.Length];
        for (int i = 0; i < hides.Length; i++)
            hairy[i] = hides[i] >= 1.0f;
        for (int iz = 0, c = 0; iz < nz; iz++)
            for (int iy = 0; iy < ny; iy++)
                for (int ix = 0; ix < nx; ix++, c++)
                {
                    var p = new Vector3(x0 + (ix + 0.5) * cell, y0 + (iy + 0.5) * cell, z0 + (iz + 0.5) * cell);
                    double far = p.LengthSquared();
                    if (far > 0.13 * 0.13)
                        continue;
                    Vector3 skin = scalp[skull.Vertex[skull.CellOf(centre + p)]] - centre;
                    double over = Math.Sqrt(skin.LengthSquared()) - UnderScalp;
                    if (far < over * over && p.Dot(skin) > 0.96 * Math.Sqrt(far * skin.LengthSquared()))
                        hides[c] = (float)(4.0 * Fullest);
                }
        // (The empty cells round the hair but the first are no use past here.)
        const int off = Around - 1;
        var kept = new Vector3I(nx - 2 * off, ny - 2 * off, nz - 2 * off);
        return new Godot.Collections.Array
        {
            Open(hides, hairy, nx, ny, off, kept, cell), kept, new Vector3(x0, y0, z0) + Vector3.One * (off * cell), new Vector3(kept.X, kept.Y, kept.Z) * cell,
        };
    }

    /// <summary>The points of each hair, from the skull's centre: where the shader places them, but for how each strays.</summary>
    internal static void Trace(float[] path, int points, int laid, float[] table, int row, float[] guides, int samples, double relief)
    {
        var way = new double[3];
        for (int h = 0; h < laid; h++)
        {
            int k = h * row;
            double left = table[k + 3], pull = table[k + 7], second = table[k + 12], third = table[k + 13], first = 1.0 - second - third;
            int g0 = (int)table[k + 8] * samples * 4, g1 = (int)table[k + 9] * samples * 4, g2 = (int)table[k + 10] * samples * 4;
            uint packed = (uint)table[k + 11], tag = (uint)table[k + 18];
            double raised = relief * (0.5 * (tag & 63u) / 63.0 + 0.5 * (tag >> 6 & 63u) / 63.0 - 0.5);
            for (int i = 0; i < points; i++)
            {
                double along = i / (double)(points - 1), t = along * left, at = t * (samples - 1);
                int j = Math.Min((int)at, samples - 2);
                double u = at - j, drawn = pull * HairPortraitNative.Smoothstep(0.05, 0.85, t);
                double near = HairPortraitNative.WispReach * HairPortraitNative.Smoothstep(0.05, 0.6, t);
                double square = 0.0;
                for (int a = 0; a < 3; a++)
                {
                    int p = j * 4 + a;
                    double own = guides[g0 + p] + (guides[g0 + p + 4] - guides[g0 + p]) * u;
                    double between = own * first + (guides[g1 + p] + (guides[g1 + p + 4] - guides[g1 + p]) * u) * second
                        + (guides[g2 + p] + (guides[g2 + p + 4] - guides[g2 + p]) * u) * third;
                    between += ((packed >> (8 * a) & 255u) / 127.5 - 1.0) * near;
                    way[a] = table[k + a] + between + (own - table[k + 4 + a] - between) * drawn;
                    square += way[a] * way[a];
                }
                double over = 1.0 + raised * HairPortraitNative.Smoothstep(0.0, 0.1, along) / Math.Sqrt(Math.Max(square, 1e-9));
                int to = (h * points + i) * 3;
                path[to] = (float)(way[0] * over);
                path[to + 1] = (float)(way[1] * over);
                path[to + 2] = (float)(way[2] * over);
            }
        }
    }

    /// <summary>Evens each cell with the two next to it (1 2 1), [step] cells apart in the array, [count] of them in line.</summary>
    private static void Even(float[] cells, int step, int count, int u, int nu, int v, int nv)
    {
        for (int b = 0; b < nv; b++)
            for (int a = 0; a < nu; a++)
            {
                int at = a * u + b * v;
                float before = 0.0f, here = cells[at];
                for (int i = 1; i < count; i++, at += step)
                {
                    float after = cells[at + step];
                    cells[at] = 0.25f * (before + after) + 0.5f * here;
                    before = here;
                    here = after;
                }
                cells[at] = 0.25f * before + 0.5f * here;
            }
    }

    /// <summary>The rgba of each of the [kept] cells, [off] from the edges of all of them.</summary>
    private static byte[] Open(float[] hides, bool[] hairy, int nx, int ny, int off, Vector3I kept, double cell)
    {
        // A cube's faces and corners: what comes from each of the fourteen adds up to a mean and a lean, with no bias.
        var ways = new Vector3[14];
        for (int w = 0; w < 14; w++)
            ways[w] = w < 6
                ? new Vector3(w / 2 == 0 ? 1 - w % 2 * 2 : 0, w / 2 == 1 ? 1 - w % 2 * 2 : 0, w / 2 == 2 ? 1 - w % 2 * 2 : 0)
                : new Vector3(1 - (w - 6) % 2 * 2, 1 - (w - 6) / 2 % 2 * 2, 1 - (w - 6) / 4 * 2) / Math.Sqrt(3.0);
        var step = new int[ways.Length * Steps.Length];
        var length = new float[Steps.Length];
        for (int s = 0; s < Steps.Length; s++)
        {
            length[s] = (float)(-Stopped * Lengths[s]);
            for (int w = 0; w < ways.Length; w++)
            {
                Vector3 cells = ways[w] * (Math.Min(Steps[s] / cell, Around - 1.0));
                step[w * Steps.Length + s] = (int)Math.Round(cells.X) + nx * ((int)Math.Round(cells.Y) + ny * (int)Math.Round(cells.Z));
            }
        }
        var open = new byte[kept.X * kept.Y * kept.Z * 4];
        for (int i = 0; i < open.Length; i += 4)
        {
            int at = i / 4;
            int c = at % kept.X + off + nx * (at / kept.X % kept.Y + off + ny * (at / (kept.X * kept.Y) + off));
            if (!hairy[c])
            {
                open[i] = open[i + 1] = open[i + 2] = 128;
                open[i + 3] = 255;
                continue;
            }
            float all = 0.0f, x = 0.0f, y = 0.0f, z = 0.0f;
            for (int w = 0, k = 0; w < ways.Length; w++)
            {
                float hidden = 0.0f;
                for (int s = 0; s < length.Length; s++, k++)
                    hidden += hides[c + step[k]] * length[s];
                float got = MathF.Exp(hidden);
                all += got;
                x += got * (float)ways[w].X;
                y += got * (float)ways[w].Y;
                z += got * (float)ways[w].Z;
            }
            open[i] = Packed(x);
            open[i + 1] = Packed(y);
            open[i + 2] = Packed(z);
            open[i + 3] = (byte)(all / 14.0f * 255.0f + 0.5f);
        }
        return open;
    }

    private static byte Packed(float lean) => (byte)(Math.Clamp(lean * 3.0f / 14.0f, -1.0f, 1.0f) * 127.0f + 128.5f);
}
