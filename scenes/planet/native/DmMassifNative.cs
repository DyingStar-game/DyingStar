using System;
using Godot;

/// <summary>
/// A Dying Mountain massif (DmMassifShape) on the planet: a mountain_range record whose `relief` is
/// "dying_mountain". Its terrain layer adds nothing — the massif is the fine mesh (DmFineMesh) the client draws
/// and the server collides with. Where it stands is the record's outline feathered inwards (the mask), which
/// the caller reads from the pack (MountainZoneNative.Envelope) and hands to each tile. Configure once, then
/// read-only from any thread.
/// </summary>
public partial class DmMassifNative : RefCounted
{
    private DmMassifShape _shape;
    private double _cx, _cy = 1.0, _cz, _ex = 1.0, _ey, _ez, _nx, _ny, _nz;

    /// <summary>centre: the unit direction the plane is tangent at (the whole outline's centre, the same for every
    /// piece of the record). height: highest summits (m). period: spacing of the main ridges (m).</summary>
    public void Configure(Vector3 centre, double radius, double height, double period, long seed)
    {
        double l = Math.Sqrt((double)centre.X * centre.X + (double)centre.Y * centre.Y + (double)centre.Z * centre.Z);
        _cx = centre.X / l; _cy = centre.Y / l; _cz = centre.Z / l;
        double le = Math.Sqrt(_cz * _cz + _cx * _cx);              // east = normalise(Y × c)
        if (le < 1e-12) { _ex = 1.0; _ey = 0.0; _ez = 0.0; }
        else { _ex = _cz / le; _ey = 0.0; _ez = -_cx / le; }
        _nx = _cy * _ez - _cz * _ey; _ny = _cz * _ex - _cx * _ez; _nz = _cx * _ey - _cy * _ex;   // north = c × east
        _shape = new DmMassifShape(height, period, seed, radius, _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz);
    }

    public Vector3 Centre() => new(_cx, _cy, _cz);
    public Vector3 East() => new(_ex, _ey, _ez);
    public Vector3 North() => new(_nx, _ny, _nz);

    /// <summary>Height (m) above the ground at a unit direction of the planet, for a mask in [0, 1].</summary>
    public double HeightAt(Vector3 dir, double radius, double spacing, double mask)
    {
        double l = Math.Sqrt((double)dir.X * dir.X + (double)dir.Y * dir.Y + (double)dir.Z * dir.Z);
        return _shape.HeightAt(dir.X / l * radius, dir.Y / l * radius, dir.Z / l * radius, spacing, mask);
    }

    /// <summary>One tile of the fine mesh (DmFineMesh.BuildTile), relative to origin — safe from any thread. mask:
    /// the massif's mask on the ground grid's points (same layout as ground). tint: the plain's colour there (r, g,
    /// b per point, same layout), written into the vertices' COLOR.gba so the rock takes the hue of the biome around
    /// it (dm_massif.gdshader); empty = white.</summary>
    public Godot.Collections.Array BuildTile(double radius, double x0, double y0, int cells, double pitch,
                                             double[] ground, int groundN, double gx0, double gy0, double groundPitch,
                                             double[] mask, double[] tint, Vector3 origin, double sink, double skirt)
        => Tile(new DmMaskedMassif(_shape, mask, groundN, gx0, gy0, groundPitch), radius, x0, y0, cells, pitch, ground,
                groundN, gx0, gy0, groundPitch, tint, origin, sink, skirt);

    /// <summary>BuildTile's own arrays and a fifth: DmMassifLook's four numbers at each vertex (skirt included), as a
    /// colour. For the client's mesh; the server's collision does without.</summary>
    public Godot.Collections.Array BuildDrawnTile(double radius, double x0, double y0, int cells, double pitch,
                                                  double[] ground, int groundN, double gx0, double gy0, double groundPitch,
                                                  double[] mask, double[] tint, Vector3 origin, double sink, double skirt)
    {
        var reader = new DmMassifLook(new DmMaskedMassif(_shape, mask, groundN, gx0, gy0, groundPitch), x0, y0, cells, pitch);
        var arr = Tile(reader, radius, x0, y0, cells, pitch, ground, groundN, gx0, gy0, groundPitch, tint, origin, sink, skirt);
        float[] look = reader.Read();
        int n = cells + 1;
        var cols = new Color[n * n + 4 * cells];
        for (int k = 0; k < n * n; k++) cols[k] = new Color(look[4 * k], look[4 * k + 1], look[4 * k + 2], look[4 * k + 3]);
        CopyBorder(cols, cells);
        arr.Add(cols);
        return arr;
    }

    private Godot.Collections.Array Tile(IDmHeight relief, double radius, double x0, double y0, int cells, double pitch,
                                         double[] ground, int groundN, double gx0, double gy0, double groundPitch,
                                         double[] tint, Vector3 origin, double sink, double skirt)
    {
        var arr = DmFineMesh.BuildTile(relief,
                                       _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz, radius, x0, y0, cells, pitch,
                                       ground, groundN, gx0, gy0, groundPitch, origin.X, origin.Y, origin.Z, sink, skirt);
        if (tint == null || tint.Length < 3 * groundN * groundN)
            return arr;
        var cols = arr[3].AsColorArray();
        int n = cells + 1;
        double Tint(double x, double y, int c)
        {
            double fx = Math.Clamp((x - gx0) / groundPitch, 0, groundN - 1.000001);
            double fy = Math.Clamp((y - gy0) / groundPitch, 0, groundN - 1.000001);
            int ix = (int)fx, iy = (int)fy; double tx = fx - ix, ty = fy - iy;
            double a = tint[3 * (iy * groundN + ix) + c], b = tint[3 * (iy * groundN + ix + 1) + c];
            double cc = tint[3 * ((iy + 1) * groundN + ix) + c], d = tint[3 * ((iy + 1) * groundN + ix + 1) + c];
            double lo = a + (b - a) * tx, hi = cc + (d - cc) * tx;
            return lo + (hi - lo) * ty;
        }
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
            {
                double x = x0 + i * pitch, y = y0 + j * pitch;
                int k = j * n + i;
                cols[k] = new Color(cols[k].R, (float)Tint(x, y, 0), (float)Tint(x, y, 1), (float)Tint(x, y, 2));
            }
        CopyBorder(cols, cells);
        arr[3] = cols;
        return arr;
    }

    /// <summary>The skirt's vertices follow the border, in DmFineMesh's order (south, east, north, west).</summary>
    private static void CopyBorder(Color[] cols, int cells)
    {
        int n = cells + 1, t = n * n;
        for (int i = 0; i < cells; i++) cols[t++] = cols[i];
        for (int j = 0; j < cells; j++) cols[t++] = cols[j * n + cells];
        for (int i = cells; i > 0; i--) cols[t++] = cols[cells * n + i];
        for (int j = cells; j > 0; j--) cols[t++] = cols[j * n];
    }
}
