using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The body's shore cliffs (Dying Cliffs, ShoreCliffShape): the lines where the plateau ends in a wall over the dust
/// sea. Configure on the main thread (AddLine, then Finish), then read-only from any thread: the terrain sampler
/// (TileFrameNative.Sample, PlanetData.sample_height_for_direction) asks Offset, DmFineField builds each line's fine
/// mesh from Fine(i).
/// </summary>
public partial class ShoreCliffNative : RefCounted
{
    private readonly List<ShoreCliffShape> _lines = new();
    private double _radius = 1.0;
    private bool _ready;
    // The lines near each cell of a cube grid over the planet (CellsPerFace a face's side): a planet's shores are
    // hundreds of lines, a ground sample asks the two or three of its cell.
    private const int CellsPerFace = 1024;
    private readonly Dictionary<long, int[]> _index = new();
    private static readonly int[] None = Array.Empty<int>();

    public void Configure(double radius) => _radius = radius;

    /// <summary>A line (land on its left): lon / lat (deg) of its vertices and its fields (m, seed).</summary>
    public void AddLine(int id, double[] lon, double[] lat, double lip, double drop, double landFlat, double landBlend,
                        double seaFlat, double seaBlend, double endTaper, long seed)
    {
        if (lon == null || lat == null || lon.Length < 2 || lat.Length != lon.Length)
            return;
        _lines.Add(new ShoreCliffShape(id, lon, lat, _radius, lip, drop, landFlat, landBlend, seaFlat, seaBlend,
                                       endTaper, seed));
    }

    /// <summary>The last line added goes on in other lines at its start and / or its end (no taper there).</summary>
    public void SetOpenEnds(bool start, bool end)
    {
        if (_lines.Count > 0) _lines[_lines.Count - 1].SetOpenEnds(start, end);
    }

    /// <summary>Every line of a shore lines file (the generator's JSON, tests and tools), parsed here: a planet's
    /// file holds a million vertices. Returns the number of lines added.</summary>
    public int AddLinesJson(string text)
    {
        using var doc = System.Text.Json.JsonDocument.Parse(text);
        if (!doc.RootElement.TryGetProperty("lines", out var lines)) return 0;
        int added = 0;
        foreach (var line in lines.EnumerateArray())
        {
            if (!line.TryGetProperty("points", out var pts)) continue;
            int n = pts.GetArrayLength();
            var lon = new double[n]; var lat = new double[n];
            int k = 0;
            foreach (var p in pts.EnumerateArray())
            {
                lon[k] = p[0].GetDouble(); lat[k] = p[1].GetDouble(); k++;
            }
            double F(string name, double d) => line.TryGetProperty(name, out var v) ? v.GetDouble() : d;
            bool B(string name) => line.TryGetProperty(name, out var v) && v.ValueKind == System.Text.Json.JsonValueKind.True;
            int before = _lines.Count;
            AddLine(line.TryGetProperty("id", out var id) ? id.GetInt32() : 0, lon, lat, F("lip_m", 3345.0), F("drop_m", 200.0),
                    F("land_flat_m", 160.0), F("land_blend_m", 360.0), F("sea_flat_m", 140.0), F("sea_blend_m", 420.0),
                    F("end_taper_m", 300.0), line.TryGetProperty("seed", out var sd) ? sd.GetInt64() : 0);
            if (_lines.Count > before)
            {
                SetOpenEnds(B("open_start"), B("open_end"));
                added++;
            }
        }
        return added;
    }

    /// <summary>The metre fields a record leaves out take AddLinesJson's defaults (mm).</summary>
    private static readonly int[] PackDefaultsMm = { 3345000, 200000, 160000, 360000, 140000, 420000, 300000 };

    /// <summary>Every line of the SHORE_CLIFF block (kind 15, layout "whole_line_v1", export/planet/shore_cliffs.py)
    /// of a modifier pack tile: [param count] POPULATE records, each a whole open line, biome_index its id, the i32
    /// props lip_mm … end_taper_mm (mm), seed, open_start, open_end. [param keySids] gives the string id of those ten
    /// keys in that order (-1: not in the pack's table). Coordinates are i32 in 1e-7 degree. Returns the number of
    /// lines added. ShoreCliffRelief.AddLinesPack reads the same bytes the same way.</summary>
    public int AddLinesPack(byte[] block, int count, int[] keySids)
    {
        if (block == null || keySids == null || keySids.Length < 10) return 0;
        int added = 0, p = 0;
        var v = new int[10];
        for (int r = 0; r < count; r++)
        {
            if (p + 12 > block.Length) break;
            int coverage = block[p + 2], props = block[p + 3];
            int id = BitConverter.ToInt32(block, p + 4);
            int n = BitConverter.ToUInt16(block, p + 8);
            p += 12;
            for (int k = 0; k < 7; k++) v[k] = PackDefaultsMm[k];
            v[7] = 0; v[8] = 0; v[9] = 0;
            for (int q = 0; q < props; q++, p += 8)
            {
                int key = BitConverter.ToUInt16(block, p);
                if (block[p + 2] != 2) continue;   // VTYPE_I32 only
                int slot = Array.IndexOf(keySids, key);
                if (slot >= 0 && slot < 10) v[slot] = BitConverter.ToInt32(block, p + 4);
            }
            if (coverage != 1) continue;           // COVERAGE_PARTIAL: the vertices follow
            if (p + n * 8 > block.Length) break;
            var lon = new double[n]; var lat = new double[n];
            for (int i = 0; i < n; i++, p += 8)
            {
                lon[i] = BitConverter.ToInt32(block, p) * 1.0e-7;
                lat[i] = BitConverter.ToInt32(block, p + 4) * 1.0e-7;
            }
            int before = _lines.Count;
            AddLine(id, lon, lat, v[0] / 1000.0, v[1] / 1000.0, v[2] / 1000.0, v[3] / 1000.0, v[4] / 1000.0,
                    v[5] / 1000.0, v[6] / 1000.0, v[7]);
            if (_lines.Count > before)
            {
                SetOpenEnds(v[8] != 0, v[9] != 0);
                added++;
            }
        }
        return added;
    }

    // Each line's centre (unit) and how far its band goes from it (m), for LinesNear.
    private double[] _centres = Array.Empty<double>();

    public void Finish()
    {
        _ready = _lines.Count > 0;
        var centres = new double[_lines.Count * 4];
        for (int i = 0, k = 0; i < _lines.Count; i++, k += 4)
        {
            var l = _lines[i];
            centres[k] = l.Cx; centres[k + 1] = l.Cy; centres[k + 2] = l.Cz;
            centres[k + 3] = l.Radius2D + l.Band;
        }
        _centres = centres;
        _index.Clear();
        var cells = new Dictionary<long, List<int>>();
        // The finest cell's side (m), at a face's corner: the ring of cells round each vertex covers the band.
        double cellMin = _radius * 2.0 / CellsPerFace / 3.0;
        for (int i = 0; i < _lines.Count; i++)
        {
            var l = _lines[i];
            int ring = (int)Math.Ceiling((l.Band + 50.0) / cellMin);
            var seen = new HashSet<long>();
            int nv = l.VertexCount;
            // Vertices every cellMin / 2 or so (12 m apart in the files: one in a stride).
            double step = Math.Max(l.Length / Math.Max(nv - 1, 1), 1.0);
            int stride = Math.Max(1, (int)(0.5 * cellMin / step));
            for (int v = 0; v < nv; v += stride)
            {
                l.VertexUnit(v, out double x, out double y, out double z);
                Mark(x, y, z, ring, seen);
            }
            l.VertexUnit(nv - 1, out double ex, out double ey, out double ez);
            Mark(ex, ey, ez, ring, seen);
            foreach (long key in seen)
            {
                if (!cells.TryGetValue(key, out var list)) cells[key] = list = new List<int>();
                list.Add(i);
            }
        }
        foreach (var kv in cells) _index[kv.Key] = kv.Value.ToArray();
    }

    private static void Cell(double x, double y, double z, out int face, out int iu, out int iv)
    {
        double ax = Math.Abs(x), ay = Math.Abs(y), az = Math.Abs(z), u, v;
        if (ax >= ay && ax >= az) { face = x > 0 ? 0 : 1; u = y / ax; v = z / ax; }
        else if (ay >= az) { face = y > 0 ? 2 : 3; u = x / ay; v = z / ay; }
        else { face = z > 0 ? 4 : 5; u = x / az; v = y / az; }
        iu = Math.Clamp((int)((u + 1.0) * 0.5 * CellsPerFace), 0, CellsPerFace - 1);
        iv = Math.Clamp((int)((v + 1.0) * 0.5 * CellsPerFace), 0, CellsPerFace - 1);
    }

    private static long Key(int face, int iu, int iv) => ((long)face * CellsPerFace + iu) * CellsPerFace + iv;

    // The cells within ring of the vertex's (a ring crossing a face's edge is cut there: the vertices of the next face
    // mark their own side).
    private static void Mark(double x, double y, double z, int ring, HashSet<long> seen)
    {
        Cell(x, y, z, out int f, out int iu, out int iv);
        for (int a = Math.Max(iu - ring, 0); a <= Math.Min(iu + ring, CellsPerFace - 1); a++)
            for (int b = Math.Max(iv - ring, 0); b <= Math.Min(iv + ring, CellsPerFace - 1); b++)
                seen.Add(Key(f, a, b));
    }

    private int[] Near(double x, double y, double z)
    {
        Cell(x, y, z, out int f, out int iu, out int iv);
        return _index.TryGetValue(Key(f, iu, iv), out int[] got) ? got : None;
    }

    public bool HasLines() => _ready;
    public int LineCount() => _lines.Count;

    /// <summary>What the shore cliffs make of the ground h (m) at unit dir: the terrain layer's offset (m, either sign);
    /// 0 out of every band. The line first met wins (lines do not overlap).</summary>
    public double Offset(Vector3 dir, double h, double vtxSpacing) => OffsetD(dir.X, dir.Y, dir.Z, h);

    public double OffsetD(double dx, double dy, double dz, double h)
    {
        if (!_ready) return 0.0;
        foreach (int i in Near(dx, dy, dz))
        {
            var l = _lines[i];
            if (!l.Faces(dx, dy, dz)) continue;
            l.Plane(dx, dy, dz, out double x, out double y);
            if (!l.InBox(x, y)) continue;
            double t = l.TerrainTarget(x, y, h);
            if (t != h) return t - h;
        }
        return 0.0;
    }

    /// <summary>Indices of the lines whose band comes within reach (m) of unit dir.</summary>
    public int[] LinesNear(Vector3 dir, double reach)
    {
        var o = new List<int>();
        double len = dir.Length(), ux = dir.X / len, uy = dir.Y / len, uz = dir.Z / len;
        double[] at = _centres;
        for (int i = 0, k = 0; i < _lines.Count; i++, k += 4)
        {
            // The chord to the line's centre, never longer than the arc below: most of the planet's lines stop here. Asked
            // of the lines themselves, this took 5 ms a chunk on the main thread (tarsis_3, 2026-12-22).
            if (at.Length > k)
            {
                double x0 = ux - at[k], y0 = uy - at[k + 1], z0 = uz - at[k + 2], far = (reach + at[k + 3]) / _radius;
                if (x0 * x0 + y0 * y0 + z0 * z0 > far * far) continue;
            }
            var l = _lines[i];
            // Within a chunk's reach of the line's centre (Faces' cone is too narrow for the coarse chunks).
            double d = dir.Length();
            double cosA = (dir.X * l.Cx + dir.Y * l.Cy + dir.Z * l.Cz) / d;
            if (cosA <= 0.0) continue;
            double ang = Math.Acos(Math.Min(cosA, 1.0)) * _radius;
            if (ang > reach + l.Radius2D + l.Band) continue;
            l.Plane(dir.X, dir.Y, dir.Z, out double x, out double y);
            if (x >= l.MinX - reach && x <= l.MaxX + reach && y >= l.MinY - reach && y <= l.MaxY + reach)
                o.Add(i);
        }
        return o.ToArray();
    }

    /// <summary>Is unit dir within reach (m) of a line's lip (the terrain's cells refined there, CaveRefine)?</summary>
    public bool NearEdge(Vector3 dir, double reach)
    {
        if (!_ready) return false;
        foreach (int i in Near(dir.X, dir.Y, dir.Z))
        {
            var l = _lines[i];
            if (l.Faces(dir.X, dir.Y, dir.Z) && l.NearEdge(dir.X, dir.Y, dir.Z, reach)) return true;
        }
        return false;
    }

    /// <summary>Does the scatter keep clear of unit dir (ShoreCliffShape.KeepOut): an object of reach (m, its half width)
    /// whose middle stands there would reach the wall, the sea side or the fine mesh's edge.</summary>
    public bool KeepOut(Vector3 dir, double reach)
    {
        if (!_ready) return false;
        foreach (int i in Near(dir.X, dir.Y, dir.Z))
        {
            var l = _lines[i];
            if (!l.Faces(dir.X, dir.Y, dir.Z)) continue;
            l.Plane(dir.X, dir.Y, dir.Z, out double x, out double y);
            if (l.InBox(x, y) && l.KeepOut(x, y, reach + KeepMargin)) return true;
        }
        return false;
    }

    /// <summary>The ground's slabs band (ShoreSlabBand): on an n × n grid of pitch (m) centred on unit dir c, in the
    /// plane of the tangent axes e and nn, two numbers per point: how far inland (m) of the nearest lip it is (0 on the
    /// sea side; a line's free end adds up to EndFar as its taper fades), then the same without the end's fade (where the
    /// line still lifts the ground at all: the terrain's own walls of a tapering end are the cliff's stone too). FarM
    /// out of every band. Row-major, nn rows, the two numbers side by side.</summary>
    public float[] BandMap(Vector3 c, Vector3 e, Vector3 nn, int n, double pitch)
    {
        var o = new float[2 * n * n];
        double half = 0.5 * (n - 1);
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
            {
                double u = (i - half) * pitch, v = (j - half) * pitch;
                double px = c.X * _radius + u * e.X + v * nn.X, py = c.Y * _radius + u * e.Y + v * nn.Y,
                    pz = c.Z * _radius + u * e.Z + v * nn.Z;
                double l = Math.Sqrt(px * px + py * py + pz * pz);
                double dx = px / l, dy = py / l, dz = pz / l, best = FarM, bare = FarM;
                if (_ready)
                    foreach (int k in Near(dx, dy, dz))
                    {
                        var line = _lines[k];
                        if (!line.Faces(dx, dy, dz)) continue;
                        line.Plane(dx, dy, dz, out double x, out double y);
                        if (!line.Nearest(x, y, out double s, out double taper) || taper <= 0.0) continue;
                        best = Math.Min(best, Math.Max(s, 0.0) + (1.0 - taper) * EndFar);
                        bare = Math.Min(bare, Math.Max(s, 0.0));
                    }
                o[2 * (j * n + i)] = (float)best;
                o[2 * (j * n + i) + 1] = (float)bare;
            }
        return o;
    }

    /// <summary>BandMap's value out of every band (m), and what a line's free end adds where its taper is gone.</summary>
    public const double FarM = 9000.0, EndFar = 3000.0;

    /// <summary>Margin (m) on top of an object's reach in KeepOut: the fine edge stands out up to EdgeOut past the
    /// terrain's outline.</summary>
    private const double KeepMargin = 4.0;

    /// <summary>The body's crack network for every line's fine mesh (ShoreCliffShape.SetCracks).</summary>
    public void SetCracks(GodotObject cracks, double spacing, double width, double depth, double vtxSpacing)
    {
        foreach (var l in _lines)
            l.SetCracks(cracks as CrackVoronoiNative, spacing, width, depth, vtxSpacing);
    }

    public int LineId(int i) => _lines[i].Id;
    public long LineSeed(int i) => _lines[i].Seed;

    /// <summary>The fine relief of line i, for DmFineField (Centre, East, North, TouchesTile, BuildTile).</summary>
    public ShoreCliffFineNative Fine(int i)
    {
        var f = new ShoreCliffFineNative();
        f.Set(_lines[i]);
        return f;
    }
}

/// <summary>The shore cliff as DmFineMesh reads a relief: the height over the ground it is handed (its bilinear
/// reading, the same DmFineMesh makes), so the mesh stands exactly on the cliff in the core of the band and
/// FineSinkOut under the ground elsewhere.</summary>
internal sealed class ShoreFineRelief : IDmFacetHeight, IDmLookHeight
{
    private readonly ShoreCliffShape _s;
    private readonly double[] _g;
    private readonly int _n;
    private readonly double _x0, _y0, _p;

    public ShoreFineRelief(ShoreCliffShape s, double[] ground, int n, double x0, double y0, double pitch)
    { _s = s; _g = ground; _n = n; _x0 = x0; _y0 = y0; _p = pitch; }

    public double Reach => double.MaxValue;
    // The taper under which the fine relief lies wholly under the terrain (a line's free end).
    private const double EndSinkFrom = 0.8;
    private double _look;

    public double LastLookHeight() => _look;

    private double Ground(double x, double y)
    {
        double fx = Math.Clamp((x - _x0) / _p, 0, _n - 1.000001), fy = Math.Clamp((y - _y0) / _p, 0, _n - 1.000001);
        int ix = (int)fx, iy = (int)fy; double tx = fx - ix, ty = fy - iy;
        double a = _g[iy * _n + ix], b = _g[iy * _n + ix + 1], c = _g[(iy + 1) * _n + ix], d = _g[(iy + 1) * _n + ix + 1];
        double lo = a + (b - a) * tx, hi = c + (d - c) * tx;
        return lo + (hi - lo) * ty;
    }

    public double Height(double x, double y, double spacing) => Height(x, y, spacing, out _);

    public double Height(double x, double y, double spacing, out double facet)
    {
        facet = 0.5;
        _look = 0.0;
        if (!_s.InCore(x, y, out double s, out double taper))
            return -ShoreCliffShape.FineSinkOut - _s.CrackSinkOut(x, y, spacing);
        double g = Ground(x, y);
        double z = _s.FineHeight(x, y, spacing, s, taper, g, out facet, out _look);
        // Towards a free end (taper under 1) the wall's own mesh is not drawn and the fine relief's foot rose out of the
        // dust sea as dark heaps: the mesh sinks under the terrain there, which draws the tapering edge (its walls in the
        // cliff's stone, terrain_biome shore_wall_rock).
        if (taper < 0.999)
        {
            double k = DmDet.Smooth((taper - EndSinkFrom) / (0.999 - EndSinkFrom));
            z = (g - ShoreCliffShape.FineSinkOut) + k * (z - (g - ShoreCliffShape.FineSinkOut));
        }
        // In a crack of the plateau the terrain draws the walls (vertical, its rim snapped): the mesh sinks behind them,
        // as out of the core. Lying on the crack's floor with an inward ease, its coarse triangles stood in front of the
        // terrain's wall, a row of pale and black saw teeth at every crack's mouth.
        double sink = _s.CrackSinkOut(x, y, spacing);
        if (sink > 0.0)
        {
            double lip = _s.Lip * taper + g * (1.0 - taper);
            double floor = lip - ShoreCliffShape.FineTop - sink;
            if (floor < z)
            {
                z = floor;
                _look = Math.Max(_look, 70.0 + lip - z);
            }
        }
        return z - g;
    }
}
