using System;
using System.Threading.Tasks;
using Godot;

/// <summary>
/// The fine mesh of a Dying Mountain relief, laid over the 25 m terrain: a regular grid of
/// <c>pitch</c> metres over the relief's reach, cut in square pieces (culling), built from the SAME
/// height function as the terrain layer (DmVolcanShape.Height). Pure arithmetic on doubles, each vertex
/// a function of its grid index alone: the client's mesh and the server's collision built from it are
/// the same on every machine, whatever the number of threads.
/// </summary>
internal static class DmFineMesh
{
    /// <summary>Under this height (m) the relief is left to the terrain (its apron keeps the ground's look): the
    /// fine mesh dips under it, and the terrain layer sinks only above (DmVolcanNative.OffsetD).</summary>
    public const double FootM = 15.0;

    /// <summary>ground: the ground under the relief WITHOUT the relief (m above the planet radius), a
    /// (groundN × groundN) grid of pitch groundPitch centred on the relief, row = north. Returns, per
    /// piece, [vertices, normals, indices]; vertices are relative to centre × (radius + ground at the centre),
    /// in the planet's frame.</summary>
    public static Godot.Collections.Array Build(IDmHeight relief, double cx, double cy, double cz,
        double ex, double ey, double ez, double nx, double ny, double nz, double radius, double pitch,
        int pieceCells, double[] ground, int groundN, double groundPitch, double sink)
    {
        double reach = relief.Reach;
        int half = (int)Math.Ceiling(reach / pitch);
        int n = 2 * half + 1;
        var h = new double[n * n];
        double gHalf = 0.5 * (groundN - 1) * groundPitch;
        double Ground(double x, double y)
        {
            double fx = Math.Clamp((x + gHalf) / groundPitch, 0, groundN - 1.000001);
            double fy = Math.Clamp((y + gHalf) / groundPitch, 0, groundN - 1.000001);
            int ix = (int)fx, iy = (int)fy; double tx = fx - ix, ty = fy - iy;
            double a = ground[iy * groundN + ix], b = ground[iy * groundN + ix + 1];
            double c = ground[(iy + 1) * groundN + ix], d = ground[(iy + 1) * groundN + ix + 1];
            return (a + (b - a) * tx) + ((c + (d - c) * tx) - (a + (b - a) * tx)) * ty;
        }
        double g0 = Ground(0, 0);
        var px = new float[n * n]; var py = new float[n * n]; var pz = new float[n * n];
        Parallel.For(0, n, iy =>
        {
            double y = (iy - half) * pitch;
            for (int ix = 0; ix < n; ix++)
            {
                double x = (ix - half) * pitch;
                double r = Math.Sqrt(x * x + y * y);
                // Past the reach the relief is 0: the skirt sinks under the terrain so no edge shows.
                double hh = relief.Height(x, y, pitch);
                double edge = r >= reach ? 1.0 : 1.0 - DmDet.Smooth(hh / FootM);
                double alt = Ground(x, y) + hh - sink * edge;
                h[iy * n + ix] = alt;
                double dx = cx + (ex * x + nx * y) / radius, dy = cy + (ey * x + ny * y) / radius,
                       dz = cz + (ez * x + nz * y) / radius;
                double l = Math.Sqrt(dx * dx + dy * dy + dz * dz), s = (radius + alt) / l, s0 = radius + g0;
                px[iy * n + ix] = (float)(dx * s - cx * s0);
                py[iy * n + ix] = (float)(dy * s - cy * s0);
                pz[iy * n + ix] = (float)(dz * s - cz * s0);
            }
        });
        var outp = new Godot.Collections.Array();
        int cells = n - 1;
        for (int py0 = 0; py0 < cells; py0 += pieceCells)
            for (int px0 = 0; px0 < cells; px0 += pieceCells)
            {
                int w = Math.Min(pieceCells, cells - px0) + 1, hgt = Math.Min(pieceCells, cells - py0) + 1;
                // skip a piece wholly outside the reach
                double mx = (px0 + 0.5 * (w - 1) - half) * pitch, my = (py0 + 0.5 * (hgt - 1) - half) * pitch;
                if (Math.Sqrt(mx * mx + my * my) - 0.71 * pieceCells * pitch > reach) continue;
                var verts = new Vector3[w * hgt]; var norms = new Vector3[w * hgt];
                for (int j = 0; j < hgt; j++)
                    for (int i = 0; i < w; i++)
                    {
                        int gx = px0 + i, gy = py0 + j, k = gy * n + gx;
                        verts[j * w + i] = new Vector3(px[k], py[k], pz[k]);
                        int xl = Math.Max(gx - 1, 0), xr = Math.Min(gx + 1, n - 1), yd = Math.Max(gy - 1, 0), yu = Math.Min(gy + 1, n - 1);
                        double sx = (h[gy * n + xr] - h[gy * n + xl]) / ((xr - xl) * pitch);
                        double sy = (h[yu * n + gx] - h[yd * n + gx]) / ((yu - yd) * pitch);
                        // normal = up - slope_east·east - slope_north·north, in the planet's frame
                        double ax = cx - sx * ex - sy * nx, ay = cy - sx * ey - sy * ny, az = cz - sx * ez - sy * nz;
                        double al = Math.Sqrt(ax * ax + ay * ay + az * az);
                        norms[j * w + i] = new Vector3((float)(ax / al), (float)(ay / al), (float)(az / al));
                    }
                var idx = new int[(w - 1) * (hgt - 1) * 6]; int q = 0;
                for (int j = 0; j < hgt - 1; j++)
                    for (int i = 0; i < w - 1; i++)
                    {
                        int a = j * w + i, b = a + 1, c = a + w, d = c + 1;
                        // Godot front faces are clockwise: (a, c, b) seen from above with x east, y north
                        idx[q++] = a; idx[q++] = c; idx[q++] = b; idx[q++] = b; idx[q++] = c; idx[q++] = d;
                    }
                outp.Add(new Godot.Collections.Array { verts, norms, idx });
            }
        return outp;
    }

    /// <summary>One square tile of the fine mesh: [vertices, normals, indices], vertices relative to the point
    /// (ox, oy, oz) of the planet's frame (the tile's own origin: a chain is hundreds of km long, and a mesh holds
    /// 32-bit floats). The tile spans [x0, x0 + cells·pitch] × [y0, y0 + cells·pitch]
    /// in the relief's plane. ground: the ground WITHOUT the relief on a (groundN × groundN) grid of pitch
    /// groundPitch whose first point is (gx0, gy0) and which covers the tile plus one pitch. Normals come from
    /// heights one ring past the tile, so two neighbours shade alike along their edge; a skirt of skirt metres
    /// hangs from the border, hiding the crack between two tiles of different pitch. Every vertex is a function
    /// of its own coordinates: the same tile on every machine.</summary>
    public static Godot.Collections.Array BuildTile(IDmHeight relief, double cx, double cy, double cz,
        double ex, double ey, double ez, double nx, double ny, double nz, double radius,
        double x0, double y0, int cells, double pitch, double[] ground, int groundN, double gx0, double gy0,
        double groundPitch, double ox, double oy, double oz, double sink, double skirt, double footM = FootM)
    {
        int n = cells + 1, m = n + 2;                       // m: with the one-ring margin
        var h = new double[m * m];
        var hr = new double[m * m];                         // the relief's own height: the colour's fade to the ground
        double Ground(double x, double y)
        {
            double fx = Math.Clamp((x - gx0) / groundPitch, 0, groundN - 1.000001);
            double fy = Math.Clamp((y - gy0) / groundPitch, 0, groundN - 1.000001);
            int ix = (int)fx, iy = (int)fy; double tx = fx - ix, ty = fy - iy;
            double a = ground[iy * groundN + ix], b = ground[iy * groundN + ix + 1];
            double c = ground[(iy + 1) * groundN + ix], d = ground[(iy + 1) * groundN + ix + 1];
            double lo = a + (b - a) * tx, hi = c + (d - c) * tx;
            return lo + (hi - lo) * ty;
        }
        for (int j = 0; j < m; j++)
            for (int i = 0; i < m; i++)
            {
                double x = x0 + (i - 1) * pitch, y = y0 + (j - 1) * pitch;
                double hh = relief.Height(x, y, pitch);
                double edge = 1.0 - DmDet.Smooth(hh / footM);
                h[j * m + i] = Ground(x, y) + hh - sink * edge;
                hr[j * m + i] = hh;
            }
        int ring = 4 * cells;                               // border vertices, doubled for the skirt
        var verts = new Vector3[n * n + ring]; var norms = new Vector3[n * n + ring];
        Vector3 At(double x, double y, double alt)
        {
            double dx = cx + (ex * x + nx * y) / radius, dy = cy + (ey * x + ny * y) / radius,
                   dz = cz + (ez * x + nz * y) / radius;
            double l = Math.Sqrt(dx * dx + dy * dy + dz * dz), s = (radius + alt) / l;
            return new Vector3((float)(dx * s - ox), (float)(dy * s - oy), (float)(dz * s - oz));
        }
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
            {
                int k = (j + 1) * m + i + 1;
                verts[j * n + i] = At(x0 + i * pitch, y0 + j * pitch, h[k]);
                double sx = (h[k + 1] - h[k - 1]) / (2 * pitch), sy = (h[k + m] - h[k - m]) / (2 * pitch);
                double ax = cx - sx * ex - sy * nx, ay = cy - sx * ey - sy * ny, az = cz - sx * ez - sy * nz;
                double al = Math.Sqrt(ax * ax + ay * ay + az * az);
                norms[j * n + i] = new Vector3((float)(ax / al), (float)(ay / al), (float)(az / al));
            }
        var idx = new int[cells * cells * 6 + ring * 6]; int q = 0;
        for (int j = 0; j < cells; j++)
            for (int i = 0; i < cells; i++)
            {
                int a = j * n + i, b = a + 1, c = a + n, d = c + 1;
                idx[q++] = a; idx[q++] = c; idx[q++] = b; idx[q++] = b; idx[q++] = c; idx[q++] = d;
            }
        // Skirt: walk the border counter-clockwise seen from above (south, east, north, west).
        var border = new int[ring]; int bi = 0;
        for (int i = 0; i < cells; i++) border[bi++] = i;                         // south edge, eastward
        for (int j = 0; j < cells; j++) border[bi++] = j * n + cells;             // east edge, northward
        for (int i = cells; i > 0; i--) border[bi++] = cells * n + i;             // north edge, westward
        for (int j = cells; j > 0; j--) border[bi++] = j * n;                     // west edge, southward
        for (int t = 0; t < ring; t++)
        {
            int v = border[t], gi = v % n, gj = v / n;
            verts[n * n + t] = At(x0 + gi * pitch, y0 + gj * pitch, h[(gj + 1) * m + gi + 1] - skirt);
            norms[n * n + t] = norms[v];
        }
        for (int t = 0; t < ring; t++)
        {
            int t2 = (t + 1) % ring, a = border[t], b = border[t2], c = n * n + t, d = n * n + t2;
            // outward face: a -> b along the border, the skirt below
            idx[q++] = a; idx[q++] = b; idx[q++] = c; idx[q++] = b; idx[q++] = d; idx[q++] = c;
        }
        // COLOR.r = the relief's height over the ground / 250 m (dm_roche.gdshader fades the rock into the ground's
        // colour at the foot); skirts count as relief.
        var cols = new Color[verts.Length];
        for (int k = 0; k < cols.Length; k++) cols[k] = new Color(1, 1, 1, 1);
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
                cols[j * n + i] = new Color((float)Math.Clamp(hr[(j + 1) * m + i + 1] / 250.0, 0.0, 1.0), 1, 1, 1);
        for (int t = 0; t < ring; t++)
            cols[n * n + t] = cols[border[t]];
        return new Godot.Collections.Array { verts, norms, idx, cols };
    }
}

