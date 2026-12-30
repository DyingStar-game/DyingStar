using System;
using Godot;

/// <summary>One shore cliff's fine mesh for DmFineField: tiles of its plane, the same arrays for the client's mesh
/// (BuildDrawnTile, with what dm_massif.gdshader draws the rock from) and the server's collision (BuildTile).</summary>
public partial class ShoreCliffFineNative : RefCounted
{
    private ShoreCliffShape _shape;

    /// <summary>The wall is drawn by its own mesh (BuildWallPiece) and the drawn tiles' wall is pushed behind it.
    /// False: the height field's own wall is drawn.</summary>
    public bool WallMesh { get; set; } = true;

    internal void Set(ShoreCliffShape shape) => _shape = shape;

    public Vector3 Centre() => new(_shape.Cx, _shape.Cy, _shape.Cz);
    public Vector3 East() => new(_shape.Ex, _shape.Ey, _shape.Ez);
    public Vector3 North() => new(_shape.Nx, _shape.Ny, _shape.Nz);

    /// <summary>The lip's altitude (m over the planet radius), where the shader tells the top from the wall.</summary>
    public double Lip() => _shape.Lip;

    /// <summary>How far (m) from its centre anything of the line goes, its band included.</summary>
    public double Reach() => _shape.Radius2D + _shape.Band;

    /// <summary>A point of the plane 150 m inland of the line's middle (where its ground is read: its slabs).</summary>
    public Vector2 LandPoint()
    {
        _shape.LandPoint(150.0, out double x, out double y);
        return new Vector2((float)x, (float)y);
    }

    /// <summary>The rock's joints for shore_cliff.gdshader: family 1's and 2's unit normals in the plane (x east,
    /// y north).</summary>
    public Vector4 Joints()
    {
        _shape.Joints(out double a, out double b, out double c, out double d);
        return new Vector4((float)a, (float)b, (float)c, (float)d);
    }

    /// <summary>The big blocks' sizes along the two families (m) and the small blocks' divisor.</summary>
    public Vector3 BlockSizes()
    {
        var (a, b, d) = ShoreCliffShape.BlockSizes;
        return new Vector3((float)a, (float)b, (float)d);
    }

    /// <summary>Does the square [x0, x0 + size]² of the plane come near the core of the band (where the cliff is drawn)?
    /// Conservative: a segment of the line within the core's width of the square's circumscribed disc.</summary>
    public bool TouchesTile(double x0, double y0, double size)
        => _shape.NearSquare(x0 + 0.5 * size, y0 + 0.5 * size, 0.7072 * size);

    /// <summary>The tile's arrays [vertices, normals, indices, colours]. ground: the ground the terrain layer gives (shore
    /// included, no cracks) on the grid DmFineField reads; tint: its colour (r, g, b per point), as a massif's.</summary>
    public Godot.Collections.Array BuildTile(double radius, double x0, double y0, int cells, double pitch,
                                             double[] ground, int groundN, double gx0, double gy0, double groundPitch,
                                             double[] tint, Vector3 origin, double skirt)
    {
        var arr = Tile(new ShoreFineRelief(_shape, ground, groundN, gx0, gy0, groundPitch), radius, x0, y0, cells, pitch,
                       ground, groundN, gx0, gy0, groundPitch, tint, origin, skirt);
        if (WallMesh)
        {
            // The collision's wall is the wall's own mesh (BuildWallCollision): the height field's plain face is pushed
            // behind it as in the drawing, or its blocks stood up to several metres in front of the drawn wall.
            var verts = arr[0].AsVector3Array();
            HideWall(verts, radius, x0, y0, cells, pitch, origin);
            arr[0] = verts;
        }
        return arr;
    }

    /// <summary>BuildTile's arrays and a fifth: DmMassifLook's four numbers per vertex, for the client's mesh.</summary>
    public Godot.Collections.Array BuildDrawnTile(double radius, double x0, double y0, int cells, double pitch,
                                                  double[] ground, int groundN, double gx0, double gy0, double groundPitch,
                                                  double[] tint, Vector3 origin, double skirt)
    {
        var reader = new DmMassifLook(new ShoreFineRelief(_shape, ground, groundN, gx0, gy0, groundPitch), x0, y0, cells, pitch);
        var arr = Tile(reader, radius, x0, y0, cells, pitch, ground, groundN, gx0, gy0, groundPitch, tint, origin, skirt);
        float[] look = reader.Read();
        int n = cells + 1;
        if (WallMesh)
        {
            // The wall is drawn by its own mesh (BuildWallPiece); the height field's is pushed behind it, its skirt
            // following its border.
            var verts = arr[0].AsVector3Array();
            var before = (Godot.Vector3[])verts.Clone();
            HideWall(verts, radius, x0, y0, cells, pitch, origin);
            int t = n * n;
            void Skirt(int src) { verts[t] += verts[src] - before[src]; t++; }
            for (int i = 0; i < cells; i++) Skirt(i);
            for (int j = 0; j < cells; j++) Skirt(j * n + cells);
            for (int i = cells; i > 0; i--) Skirt(cells * n + i);
            for (int j = cells; j > 0; j--) Skirt(j * n);
            arr[0] = verts;
        }
        // shore_cliff.gdshader draws the wall from the line's own frame (the fine mesh's grid zigzags across a near
        // vertical wall): look's first number becomes the abscissa along the line (m), its third the angle of the
        // line's normal (radians); the second (crack / edge) and the fourth (sky) stay.
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
            {
                int k = j * n + i;
                if (_shape.Frame(x0 + i * pitch, y0 + j * pitch, out double along, out double angle))
                {
                    look[4 * k] = (float)along;
                    // Interpolated between vertices: its jump (2 pi) put where the land would be north of the line
                    // (known limit: right for a line whose land is never to its north; two numbers would be needed otherwise).
                    look[4 * k + 2] = (float)(angle < 1.5707963267948966 ? angle : angle - 6.283185307179586);
                }
            }
        var cols = new Color[n * n + 4 * cells];
        for (int k = 0; k < n * n; k++) cols[k] = new Color(look[4 * k], look[4 * k + 1], look[4 * k + 2], look[4 * k + 3]);
        CopyBorder(cols, cells);
        arr.Add(cols);
        return arr;
    }

    private Godot.Collections.Array Tile(IDmHeight relief, double radius, double x0, double y0, int cells, double pitch,
                                         double[] ground, int groundN, double gx0, double gy0, double groundPitch,
                                         double[] tint, Vector3 origin, double skirt)
    {
        var s = _shape;
        // sink 0: the relief is exactly the cliff where it draws it, and its own depth under the ground elsewhere.
        var arr = DmFineMesh.BuildTile(relief, s.Cx, s.Cy, s.Cz, s.Ex, s.Ey, s.Ez, s.Nx, s.Ny, s.Nz, radius, x0, y0, cells,
                                       pitch, ground, groundN, gx0, gy0, groundPitch, origin.X, origin.Y, origin.Z, 0.0, skirt);
        SnapEdge(arr[0].AsVector3Array(), radius, x0, y0, cells, pitch, origin, out var moved);
        if (moved != null) arr[0] = moved;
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

    /// <summary>The top's last row of vertices along the edge moved onto the fine edge itself (e = 0), horizontally,
    /// at the rim's height: the grid's 4 m steps no longer show as saw teeth along the lip seen from above. A top vertex
    /// moves when one of its 8 neighbours is on the wall; the move depends only on positions, so a vertex shared by two
    /// tiles moves the same in both (and the server's collision with the client's mesh).</summary>
    private void SnapEdge(Vector3[] verts, double radius, double x0, double y0, int cells, double pitch, Vector3 origin,
                          out Vector3[] moved)
    {
        moved = null;
        var s = _shape;
        int n = cells + 1, m = n + 2;
        var e = new double[m * m];
        var ok = new bool[m * m];
        bool any = false;
        for (int j = 0; j < m; j++)
            for (int i = 0; i < m; i++)
            {
                double x = x0 + (i - 1) * pitch, y = y0 + (j - 1) * pitch;
                int k = j * m + i;
                // The crack network (a Voronoi) and the core only read near the edge: a vertex farther than 3 pitches
                // from it neither moves nor is a moved vertex's neighbour (reading them on every vertex cost +60 % a tile).
                ok[k] = s.FineEdge(x, y, pitch, out e[k], out double taper) && taper >= 1.0 && Math.Abs(e[k]) <= 3.0 * pitch
                        && s.CrackDrop(x, y) <= 0.0 && s.InCore(x, y, out _, out _);
                any |= ok[k] && e[k] < 0.0;
            }
        if (!any) return;
        double ox = origin.X, oy = origin.Y, oz = origin.Z, rimZ = s.Lip + ShoreCliffShape.RimUp;
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
            {
                int k = (j + 1) * m + i + 1;
                if (!ok[k] || e[k] < 0.0 || e[k] > 1.5 * pitch) continue;
                bool wall = false;
                for (int dj = -1; dj <= 1 && !wall; dj++)
                    for (int di = -1; di <= 1; di++)
                    {
                        int kk = k + dj * m + di;
                        if (kk != k && ok[kk] && e[kk] < 0.0) { wall = true; break; }
                    }
                if (!wall) continue;
                double x = x0 + i * pitch, y = y0 + j * pitch;
                // The direction towards the sea: down the edge distance's slope (central differences of e).
                if (!s.FineEdge(x + 0.5, y, pitch, out double ex1, out _) || !s.FineEdge(x - 0.5, y, pitch, out double ex0, out _)
                    || !s.FineEdge(x, y + 0.5, pitch, out double ey1, out _) || !s.FineEdge(x, y - 0.5, pitch, out double ey0, out _))
                    continue;
                // Block outlines jump across joints: the slope of the line's own distance instead where they do.
                double gx = ex1 - ex0, gy = ey1 - ey0, gl = Math.Sqrt(gx * gx + gy * gy);
                if (gl < 0.5 || gl > 1.5) continue;
                gx /= gl; gy /= gl;
                double step = Math.Min(e[k], 0.95 * pitch);
                double nxp = x - gx * step, nyp = y - gy * step;
                var v = verts[j * n + i];
                double px = v.X + ox, py = v.Y + oy, pz = v.Z + oz;
                double alt = Math.Max(Math.Sqrt(px * px + py * py + pz * pz) - radius, rimZ);
                double dx = s.Cx + (s.Ex * nxp + s.Nx * nyp) / radius, dy = s.Cy + (s.Ey * nxp + s.Ny * nyp) / radius,
                       dz = s.Cz + (s.Ez * nxp + s.Nz * nyp) / radius;
                double l = Math.Sqrt(dx * dx + dy * dy + dz * dz), sc = (radius + alt) / l;
                moved ??= (Vector3[])verts.Clone();
                moved[j * n + i] = new Vector3((float)(dx * sc - ox), (float)(dy * sc - oy), (float)(dz * sc - oz));
            }
    }

    // ------------------------------------------------------------------ the wall's own mesh (drawing; the server's collision builds it too)

        /// <summary>The line's length (m): the wall's pieces run along it.</summary>
    public double WallLength() => _shape.Length;

    /// <summary>The line's point at abscissa a (m) at the lip's altitude, in the body's frame (m from its centre).</summary>
    public Godot.Vector3 WallPoint(double radius, double a)
    {
        _shape.PointAt(a, out double x, out double y, out _, out _, out _);
        return Dir(_shape, radius, x, y) * (float)(radius + _shape.Lip);
    }

    /// <summary>The wall's piece from abscissa a0 to a1 (m) at a grid pitch (m) along and down; pitchBefore / pitchAfter:
    /// the neighbouring pieces' (0: none), so its end columns follow a coarser neighbour's rows (no crack). Arrays
    /// [vertices, normals, indices, custom (a, d, hollow, tone per vertex, RGBA float), origin] relative to origin (the
    /// piece's first edge point at altitude 0). Empty vertices where the piece has no wall (ends of the line).</summary>
    public Godot.Collections.Array BuildWallPiece(double radius, double a0, double a1, double pitch, double pitchBefore,
                                                  double pitchAfter)
    {
        var s = _shape;
        long seed = s.Seed + 977;
        int nc = Math.Max(1, (int)Math.Round((a1 - a0) / pitch));
        double depthMax = 0.64 * s.Drop;   // the dust sea hides the rest
        int nr = (int)Math.Ceiling(depthMax / pitch);
        int rows = nr + 2;                      // the lid row (inland, on the top) then the rows d = 0, pitch, ...
        int cols = nc + 1;
        var px = new double[cols]; var py = new double[cols]; var pnx = new double[cols]; var pny = new double[cols];
        var oe = new double[cols]; var top = new double[cols]; var ok = new bool[cols];
        for (int i = 0; i < cols; i++)
        {
            double a = a0 + i * pitch;
            s.PointAt(a, out px[i], out py[i], out pnx[i], out pny[i], out double taper);
            ok[i] = taper >= 0.999;
            if (!ok[i]) continue;
            // The fine edge along the normal (e = 0): FineEdge's e falls by 1 a metre seaward, its blocks aside.
            double o = 0.0;
            for (int it = 0; it < 5; it++)
            {
                if (!s.FineEdge(px[i] - pnx[i] * o, py[i] - pny[i] * o, Math.Min(pitch, 4.0), out double e, out _)) break;
                o += e;
            }
            oe[i] = o;
            double cr = s.CrackDrop(px[i] - pnx[i] * o, py[i] - pny[i] * o);
            top[i] = s.Lip + ShoreCliffShape.RimUp - cr;
        }
        var origin = Dir(s, radius, px[0] - pnx[0] * oe[0], py[0] - pny[0] * oe[0]) * radius;
        var verts = new Godot.Vector3[cols * rows];
        var custom = new float[4 * cols * rows];
        var dd = new double[cols * rows];
        double lipFloor = s.Lip - depthMax;
        for (int i = 0; i < cols; i++)
        {
            if (!ok[i]) continue;
            double a = a0 + i * pitch;
            double cham = ShoreCliffWall.Chamfer(a, seed);
            for (int j = 0; j < rows; j++)
            {
                double d, o, z, cav = 0.0, tone = 0.5;
                if (j == 0)
                {
                    // The lid: just under the top's rim, a few metres inland (covers whatever the rim misses at the edge).
                    d = -1.0; o = oe[i] - 5.0; z = top[i] - 0.05;
                }
                else
                {
                    d = (j - 1) * pitch;
                    z = Math.Max(top[i] - d, lipFloor);
                    double rel = ShoreCliffWall.Relief(a, d, pitch, seed, out cav, out tone);
                    double D = Math.Max(rel, 0.0) * DmDet.Smooth(d / cham);
                    o = oe[i] + ShoreCliffShape.FaceRun * d + D;
                }
                int k = i * rows + j;
                dd[k] = o;
                verts[k] = Pos(s, radius, px[i] - pnx[i] * o, py[i] - pny[i] * o, z, origin);
                custom[4 * k] = (float)a; custom[4 * k + 1] = (float)d; custom[4 * k + 2] = (float)cav; custom[4 * k + 3] = (float)tone;
            }
        }
        // End columns next to a coarser piece: their rows between the coarser one's follow its straight segments.
        void Stitch(int i, double other)
        {
            if (!ok[i] || other <= pitch * 1.01) return;
            int ratio = (int)Math.Round(other / pitch);
            for (int j = 2; j < rows; j++)
            {
                int jj = j - 1, j0 = jj / ratio * ratio, j1 = j0 + ratio;
                if (jj == j0 || j1 + 1 >= rows) continue;
                double t = (double)(jj - j0) / ratio;
                var v0 = verts[i * rows + j0 + 1]; var v1 = verts[i * rows + j1 + 1];
                verts[i * rows + j] = v0.Lerp(v1, (float)t);
            }
        }
        if (pitchBefore > 0.0) Stitch(0, pitchBefore);
        if (pitchAfter > 0.0) Stitch(cols - 1, pitchAfter);
        var idx = new System.Collections.Generic.List<int>(nc * (rows - 1) * 6);
        for (int i = 0; i < nc; i++)
        {
            if (!ok[i] || !ok[i + 1]) continue;
            for (int j = 0; j < rows - 1; j++)
            {
                int a = i * rows + j, b = a + 1, c = a + rows, e = c + 1;
                // Land on the left of the line, the wall faces the sea: wound so its front faces seaward.
                idx.Add(a); idx.Add(c); idx.Add(b);
                idx.Add(b); idx.Add(c); idx.Add(e);
            }
        }
        var arr = new Godot.Collections.Array();
        if (idx.Count == 0)
        {
            arr.Add(Array.Empty<Godot.Vector3>()); arr.Add(Array.Empty<Godot.Vector3>()); arr.Add(Array.Empty<int>());
            arr.Add(Array.Empty<float>()); arr.Add(origin);
            return arr;
        }
        // Smooth vertex normals (the shader draws flat faces from the derivatives; these light the shadow pass).
        var norms = new Godot.Vector3[verts.Length];
        for (int t = 0; t < idx.Count; t += 3)
        {
            var p0 = verts[idx[t]]; var p1 = verts[idx[t + 1]]; var p2 = verts[idx[t + 2]];
            var fn = (p1 - p0).Cross(p2 - p0);
            norms[idx[t]] += fn; norms[idx[t + 1]] += fn; norms[idx[t + 2]] += fn;
        }
        for (int k = 0; k < norms.Length; k++)
            norms[k] = norms[k].LengthSquared() > 1e-12f ? norms[k].Normalized() : Godot.Vector3.Up;
        arr.Add(verts); arr.Add(norms); arr.Add(idx.ToArray()); arr.Add(custom); arr.Add(origin);
        return arr;
    }

    /// <summary>The collision of the wall's own mesh in the square [x0, x0 + size]² of the plane (a finest collision tile,
    /// DmFineField.collision_shape): the same ribbon as BuildWallPiece draws, at a grid pitch (m) along and down, as
    /// triangles (three vertices each) relative to origin. The ribbon's columns whose edge point lies in the square (a
    /// pitch of slack, so neighbouring tiles overlap by a column rather than leave a gap) make its runs. Client and server
    /// alike: the player meets the wall where it is drawn, not the fine height field's plain 86 deg face behind it.
    /// </summary>
    public Godot.Vector3[] BuildWallCollision(double radius, double x0, double y0, double size, double pitch, Godot.Vector3 origin)
    {
        var s = _shape;
        var faces = new System.Collections.Generic.List<Godot.Vector3>();
        double len = s.Length;
        if (len <= 0.0 || pitch <= 0.0) return faces.ToArray();
        double lo = -1.0, last = -1.0;
        // The ribbon stands up to its relief and the face's run seaward of the line: a column is the tile's when its line
        // point is within that (and a pitch) of the square.
        double reach = ShoreCliffShape.FaceRun * s.Drop + 12.0 + pitch;
        void Flush(double a0, double a1)
        {
            if (a1 - a0 < 0.5 * pitch) return;
            var arr = BuildWallPiece(radius, a0, a1, pitch, 0.0, 0.0);
            var verts = arr[0].AsVector3Array();
            var idx = arr[2].AsInt32Array();
            var shift = arr[4].AsVector3() - origin;
            for (int k = 0; k < idx.Length; k++) faces.Add(verts[idx[k]] + shift);
        }
        int n = (int)Math.Ceiling(len / pitch);
        for (int i = 0; i <= n; i++)
        {
            double a = Math.Min(i * pitch, len);
            s.PointAt(a, out double x, out double y, out _, out _, out double taper);
            bool inside = taper >= 0.999 && x >= x0 - reach && x <= x0 + size + reach && y >= y0 - reach && y <= y0 + size + reach;
            if (inside)
            {
                if (lo < 0.0) lo = Math.Max(a - pitch, 0.0);
                last = a;
            }
            else if (lo >= 0.0)
            {
                Flush(lo, Math.Min(last + pitch, len));
                lo = -1.0;
            }
        }
        if (lo >= 0.0) Flush(lo, Math.Min(last + pitch, len));
        return faces.ToArray();
    }

    private static Godot.Vector3 Dir(ShoreCliffShape s, double radius, double x, double y)
    {
        double dx = s.Cx + (s.Ex * x + s.Nx * y) / radius, dy = s.Cy + (s.Ey * x + s.Ny * y) / radius,
               dz = s.Cz + (s.Ez * x + s.Nz * y) / radius;
        double l = Math.Sqrt(dx * dx + dy * dy + dz * dz);
        return new Godot.Vector3((float)(dx / l), (float)(dy / l), (float)(dz / l));
    }

    private static Godot.Vector3 Pos(ShoreCliffShape s, double radius, double x, double y, double z, Godot.Vector3 origin)
    {
        double dx = s.Cx + (s.Ex * x + s.Nx * y) / radius, dy = s.Cy + (s.Ey * x + s.Ny * y) / radius,
               dz = s.Cz + (s.Ez * x + s.Nz * y) / radius;
        double l = Math.Sqrt(dx * dx + dy * dy + dz * dz), sc = (radius + z) / l;
        return new Godot.Vector3((float)(dx * sc - origin.X), (float)(dy * sc - origin.Y), (float)(dz * sc - origin.Z));
    }

    /// <summary>The tile's wall (the height field's vertices seaward of the fine edge, under the lip, out of the plateau's
    /// cracks and the line's ends) pushed down under the dust sea, behind the wall's own mesh: in the drawing, and in the
    /// collision (BuildTile), where the wall's own mesh is the wall (BuildWallCollision). The skirt is left out: the
    /// collision takes none.</summary>
    private void HideWall(Godot.Vector3[] verts, double radius, double x0, double y0, int cells, double pitch, Godot.Vector3 origin)
    {
        var s = _shape;
        int n = cells + 1;
        double ox = origin.X, oy = origin.Y, oz = origin.Z, under = s.Lip - 0.5, low = s.Lip - 0.9 * s.Drop;
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
            {
                double x = x0 + i * pitch, y = y0 + j * pitch;
                if (!s.FineEdge(x, y, pitch, out double e, out double taper) || e >= 0.0 || taper < 0.999) continue;
                int k = j * n + i;
                var v = verts[k];
                double vx = v.X + ox, vy = v.Y + oy, vz = v.Z + oz;
                double r = Math.Sqrt(vx * vx + vy * vy + vz * vz), alt = r - radius;
                if (alt > under || alt <= low || s.CrackDrop(x, y) > 0.0) continue;
                // Straight down, under the dust sea: the faces between the top's last row and these fall from the edge
                // nearly vertically, behind the wall's own mesh (it stands at least FaceRun d seaward of the edge).
                double sc = (radius + low) / r;
                verts[k] = new Godot.Vector3((float)(vx * sc - ox), (float)(vy * sc - oy), (float)(vz * sc - oz));
            }
    }

    private static void CopyBorder(Color[] cols, int cells)
    {
        int n = cells + 1, t = n * n;
        for (int i = 0; i < cells; i++) cols[t++] = cols[i];
        for (int j = 0; j < cells; j++) cols[t++] = cols[j * n + cells];
        for (int i = cells; i > 0; i--) cols[t++] = cols[cells * n + i];
        for (int j = cells; j > 0; j--) cols[t++] = cols[j * n];
    }
}
