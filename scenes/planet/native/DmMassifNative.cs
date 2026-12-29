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

    private static readonly System.Collections.Concurrent.ConcurrentDictionary<string, DmReliefTile> Reliefs = new();

    /// <summary>Makes it an Earth-like massif of that kind (DmMassifShape.EarthStyles), after Configure. relief: the kind's
    /// carved relief (two bytes a height, low byte first; metadata cell, unit, top), kept for the next massifs of that kind:
    /// null asks for the one kept. False when there is none, or no such kind.</summary>
    public bool SetEarth(string kind, Image relief)
    {
        if (!DmMassifShape.EarthStyles.TryGetValue(kind, out var style)) return false;
        var tile = Relief(kind, relief);
        if (tile != null) _shape.SetEarth(style, tile);
        return tile != null;
    }

    /// <summary>The body's rivers (RiverNetNative): the massif gives way to their marshes.</summary>
    public void SetMarshes(GodotObject rivers) => _shape.Marshes = (rivers as RiverNetNative)?.MarshFloor;

    /// <summary>The carved relief of that name: the one kept, or read from its image; null when there is neither.</summary>
    internal static DmReliefTile Relief(string kind, Image relief)
    {
        if (Reliefs.TryGetValue(kind, out var tile) || relief == null) return tile;
        byte[] raw = relief.GetData();
        int n = relief.GetWidth();
        var h = new ushort[n * n];
        for (int i = 0; i < h.Length; i++) h[i] = (ushort)(raw[2 * i] | (raw[2 * i + 1] << 8));
        return Reliefs.GetOrAdd(kind, new DmReliefTile(h, n, relief.GetMeta("cell").AsDouble(), relief.GetMeta("unit").AsDouble(),
                                                       relief.GetMeta("top").AsDouble(), relief.GetMeta("zero", 0.0).AsDouble()));
    }

    /// <summary>The point of the massif's plane (m east, m north of its centre) at a unit direction (DmFineField.Relief.dir_at).</summary>
    public Vector2 PlaneAt(Vector3 dir, double radius)
    {
        Plane(dir, radius, out double x, out double y);
        return new Vector2((float)x, (float)y);
    }

    private void Plane(Vector3 dir, double radius, out double x, out double y)
    {
        double k = radius / ((double)dir.X * _cx + (double)dir.Y * _cy + (double)dir.Z * _cz);
        x = ((double)dir.X * _ex + (double)dir.Y * _ey + (double)dir.Z * _ez) * k;
        y = ((double)dir.X * _nx + (double)dir.Y * _ny + (double)dir.Z * _nz) * k;
    }

    /// <summary>The finest triangle of the massif's mesh at a unit direction (DmFineMesh.BuildTile, 4 m): its height (m) over the
    /// ground, then its unit normal. ground (m) and mask: at the corners of the square of the ground's grid (groundPitch) that
    /// holds the point, south-west, south-east, north-west, north-east. sink: BuildTile's.</summary>
    public Vector4 DrawnAt(Vector3 dir, double radius, double groundPitch, Vector4 ground, Vector4 mask, double sink)
    {
        const double pitch = 4.0;
        Plane(dir, radius, out double x, out double y);
        double x0 = Math.Floor(x / groundPitch) * groundPitch, y0 = Math.Floor(y / groundPitch) * groundPitch;
        double Read(Vector4 v, double px, double py)
        {
            double tx = (px - x0) / groundPitch, ty = (py - y0) / groundPitch;
            double lo = v.X + ((double)v.Y - v.X) * tx, hi = v.Z + ((double)v.W - v.Z) * tx;
            return lo + (hi - lo) * ty;
        }
        double At(double px, double py)
        {
            double h = _shape.Height(px, py, pitch, Read(mask, px, py));
            return Read(ground, px, py) + h - sink * (1.0 - DmDet.Smooth(h / DmFineMesh.FootM));
        }
        double i = Math.Floor(x / pitch) * pitch, j = Math.Floor(y / pitch) * pitch, u = (x - i) / pitch, v = (y - j) / pitch;
        bool low = u + v <= 1.0;                            // the square's south-west triangle, or its north-east one
        double b = At(i + pitch, j), c = At(i, j + pitch), a = low ? At(i, j) : At(i + pitch, j + pitch);
        double east = low ? b - a : a - c, north = low ? c - a : a - b;
        double alt = low ? a + u * east + v * north : a - (1.0 - u) * east - (1.0 - v) * north;
        double nx = dir.X - (east * _ex + north * _nx) / pitch, ny = dir.Y - (east * _ey + north * _ny) / pitch,
               nz = dir.Z - (east * _ez + north * _nz) / pitch, l = Math.Sqrt(nx * nx + ny * ny + nz * nz);
        return new Vector4((float)(alt - Read(ground, x, y)), (float)(nx / l), (float)(ny / l), (float)(nz / l));
    }

    /// <summary>How much fallen rock lies on an Earth-like massif at a unit direction, 0 to 1 (DmMassifShape.Talus).</summary>
    public double TalusAt(Vector3 dir, double radius, double mask)
    {
        double k = radius / Math.Sqrt((double)dir.X * dir.X + (double)dir.Y * dir.Y + (double)dir.Z * dir.Z);
        return _shape.Talus(dir.X * k, dir.Y * k, dir.Z * k, mask);
    }

    /// <summary>How many limestone towers stand on an Earth-like massif at a unit direction, 0 to 1 (DmMassifShape.Towers).</summary>
    public double TowersAt(Vector3 dir, double radius, double mask)
    {
        double k = radius / Math.Sqrt((double)dir.X * dir.X + (double)dir.Y * dir.Y + (double)dir.Z * dir.Z);
        return _shape.Towers(dir.X * k, dir.Y * k, dir.Z * k, mask);
    }

    /// <summary>The window of the carved relief an Earth-like massif reads (DmMassifShape.Window): x, y (m), cos, sin.</summary>
    public Vector4 Window()
    {
        _shape.Window(out double x, out double y, out double cos, out double sin, out _);
        return new Vector4((float)x, (float)y, (float)cos, (float)sin);
    }

    /// <summary>An Earth-like massif's heights over the carved relief's.</summary>
    public double Tall()
    {
        _shape.Window(out _, out _, out _, out _, out double tall);
        return tall;
    }

    public Vector3 Centre() => new(_cx, _cy, _cz);
    public Vector3 East() => new(_ex, _ey, _ez);
    public Vector3 North() => new(_nx, _ny, _nz);

    /// <summary>Side (m) of the carved relief's square an Earth-like massif reads: it joins up with itself.</summary>
    public double ReliefSide() => _shape.ReliefSide;

    /// <summary>Height (m) above the ground at a unit direction of the planet, for a mask in [0, 1].</summary>
    public double HeightAt(Vector3 dir, double radius, double spacing, double mask)
    {
        double l = Math.Sqrt((double)dir.X * dir.X + (double)dir.Y * dir.Y + (double)dir.Z * dir.Z);
        return _shape.HeightAt(dir.X / l * radius, dir.Y / l * radius, dir.Z / l * radius, spacing, mask);
    }

    /// <summary>The rock at a unit direction of the planet, for a mask in [0, 1]: its height above the ground (m), then its unit
    /// normal over 6 m (MountainRelief.dm_massif_surface, in one call).</summary>
    public Vector4 SurfaceAt(Vector3 dir, double radius, double mask)
    {
        const double step = 6.0;
        Vector3 e = Vector3.Up.Cross(dir);
        e = e.LengthSquared() < 1e-8f ? Vector3.Right : e.Normalized();
        Vector3 n = dir.Cross(e).Normalized();
        double h = HeightAt(dir, radius, 2.0, mask);
        double he = HeightAt(dir + e * (float)(step / radius), radius, 2.0, mask) - h;
        double hn = HeightAt(dir + n * (float)(step / radius), radius, 2.0, mask) - h;
        Vector3 up = (dir - e * (float)(he / step) - n * (float)(hn / step)).Normalized();
        return new Vector4((float)h, up.X, up.Y, up.Z);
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
        if (_shape.IsEarth) Rise(arr, new DmMaskedMassif(_shape, mask, groundN, gx0, gy0, groundPitch), x0, y0, cells, pitch);
        return arr;
    }

    /// <summary>The shape BuildDrawnTile's tile has in the coarser one that holds it (cells / 2 squares at twice the pitch, over a
    /// ground and a mask read at every other point): [for each vertex, skirt included, how much higher it is there (m) and its unit
    /// normal there; DmMassifLook's four numbers there; the greatest of those heights (m)]. A tile that takes the coarser one's place
    /// starts with that shape (dm_fine_swap.gd, dm_earth.gdshader). ground, mask: BuildDrawnTile's, from one point before the tile,
    /// four squares across it. verts: the vertices it gave. sink: the coarser tile's.</summary>
    public Godot.Collections.Array Coarser(double radius, double x0, double y0, int cells, double pitch, double[] ground, int groundN,
                                           double groundPitch, double[] mask, Vector3[] verts, Vector3 origin, double sink)
    {
        const int gn = 5;                                       // the points at its corners and between, and one ring
        double[] EveryOther(double[] g, double lo, double hi)
        {
            var o = new double[gn * gn];
            for (int j = 1; j < gn - 1; j++)
                for (int i = 1; i < gn - 1; i++)
                    o[j * gn + i] = g[(2 * j - 1) * groundN + 2 * i - 1];
            // The ring lies beyond this tile's own: carried on straight. Only the slope along the edges reads it.
            for (int j = 1; j < gn - 1; j++)
            {
                o[j * gn] = Math.Clamp(2.0 * o[j * gn + 1] - o[j * gn + 2], lo, hi);
                o[j * gn + gn - 1] = Math.Clamp(2.0 * o[j * gn + gn - 2] - o[j * gn + gn - 3], lo, hi);
            }
            for (int i = 0; i < gn; i++)
            {
                o[i] = Math.Clamp(2.0 * o[gn + i] - o[2 * gn + i], lo, hi);
                o[(gn - 1) * gn + i] = Math.Clamp(2.0 * o[(gn - 2) * gn + i] - o[(gn - 3) * gn + i], lo, hi);
            }
            return o;
        }
        int half = cells / 2, hn = half + 1, n = cells + 1;
        double wide = 2.0 * pitch, gp = 2.0 * groundPitch, gx0 = x0 - gp, gy0 = y0 - gp;
        var reader = new DmMassifLook(new DmMaskedMassif(_shape, EveryOther(mask, 0.0, 1.0), gn, gx0, gy0, gp), x0, y0, half, wide);
        var arr = DmFineMesh.BuildTile(reader, _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz, radius, x0, y0, half, wide,
                                       EveryOther(ground, double.NegativeInfinity, double.PositiveInfinity), gn, gx0, gy0, gp,
                                       origin.X, origin.Y, origin.Z, sink, 0.0);
        var at = arr[0].AsVector3Array();
        var normals = arr[1].AsVector3Array();
        float[] look = reader.Read();
        var shape = new Color[n * n + 4 * cells];
        var looks = new Color[n * n + 4 * cells];
        double most = 0.0;
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
            {
                // Between two of its vertices, on its triangles: a square is cut from its south-east to its north-west corner.
                int a = (j >> 1) * hn + ((i + 1) >> 1), b = ((j + 1) >> 1) * hn + (i >> 1), k = j * n + i;
                double ux = (double)origin.X + verts[k].X, uy = (double)origin.Y + verts[k].Y, uz = (double)origin.Z + verts[k].Z;
                double dx = 0.5 * ((double)at[a].X + at[b].X) - verts[k].X, dy = 0.5 * ((double)at[a].Y + at[b].Y) - verts[k].Y,
                       dz = 0.5 * ((double)at[a].Z + at[b].Z) - verts[k].Z;
                double higher = (dx * ux + dy * uy + dz * uz) / Math.Sqrt(ux * ux + uy * uy + uz * uz);
                Vector3 normal = (normals[a] + normals[b]).Normalized();
                most = Math.Max(most, Math.Abs(higher));
                shape[k] = new Color((float)higher, (float)normal.X, (float)normal.Y, (float)normal.Z);
                looks[k] = new Color(0.5f * (look[4 * a] + look[4 * b]), 0.5f * (look[4 * a + 1] + look[4 * b + 1]),
                                     0.5f * (look[4 * a + 2] + look[4 * b + 2]), 0.5f * (look[4 * a + 3] + look[4 * b + 3]));
            }
        CopyBorder(shape, cells);
        CopyBorder(looks, cells);
        return new Godot.Collections.Array { shape, looks, most };
    }

    /// <summary>How much an Earth-like massif has risen at each vertex, in COLOR.r: its picture from afar needs it
    /// (dm_earth.gdshader).</summary>
    private static void Rise(Godot.Collections.Array arr, DmMaskedMassif massif, double x0, double y0, int cells, double pitch)
    {
        var cols = arr[3].AsColorArray();
        int n = cells + 1;
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
                cols[j * n + i].R = (float)DmDet.Smooth(massif.Mask(x0 + i * pitch, y0 + j * pitch));
        CopyBorder(cols, cells);
        arr[3] = cols;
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
