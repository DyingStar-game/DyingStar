using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The dunes of one terrain chunk, cut finer than its grid where the sand turns: a crest is an edge of a few metres
/// instead of a 25 m facet, a flank or a hollow keeps the grid's own quads. One instance per chunk built, used by the
/// mesh (PlanetChunk.generate_mesh_healpix) and by the server's collision (generate_collision_shape) alike: the same
/// cells, the same vertices, the same triangles, so what is drawn is what is walked on.
///
/// The ground under the dunes (the chunk's heights less the dunes the sampler added at its vertices) is read
/// bilinearly between the vertices; the dunes are DuneFieldNative.Fine at each new vertex. A shared edge is cut by a
/// rule that reads that edge alone, so two chunks of the same level meet on the same points; toward another level the
/// two sides follow the same dunes within their tolerance, and a short skirt hides what is left.
///
/// Arithmetic on doubles: + - * /, square roots and floor, the same bits on every machine.
/// </summary>
public partial class DuneMeshNative : RefCounted
{
    public const int NoDune = 0, Ready = 1, MasksMissing = 2;

    private const double Gone = double.NaN;

    /// <summary>The change of slope a cut may keep at one of its points before it is halved again: a crest shades from one
    /// flank to the other over the triangles beside it, a wide one smears it.</summary>
    private const double Kink = 0.22;

    private DuneFieldNative _f;
    private int _res, _stride, _levels, _k, _n;
    private double _radius, _tol, _coarseEff, _fineEff;
    private Vector3[] _dirs;
    // At the grid's vertices: the ground under the dunes, the ground, the dunes, their mask, their share near a border.
    private double[] _base, _h, _d, _w, _fade;
    private float[] _low;
    private byte[] _usable;
    private readonly List<long> _missing = new();

    // The lattice: res * k + 1 points a side, k = 1 << levels.
    private double[] _nodeH, _nodeD;                       // the ground's height, the dunes' share of it
    private float[] _nodeLow;
    private int[] _nodeV;
    private byte[] _edgeH, _edgeV, _cell, _quads;
    private byte[] _nodeStep;                              // how far (lattice steps) the slope of a point is read

    // The vertices past the grid's.
    private readonly List<Vector3> _pos = new();
    private readonly List<double> _alt = new(), _dune = new();
    private readonly List<int> _quadOf = new();
    private readonly List<double> _fu = new(), _fv = new();
    private readonly List<float> _lowOf = new();
    private readonly List<int> _nodeOf = new();            // the lattice point a vertex stands on (a skirt's: its top's)
    private readonly List<Vector3> _drop = new();          // of a skirt vertex: how far under its top it hangs (planet frame)
    private readonly List<int> _tris = new();
    private readonly List<int> _skirtTris = new();
    private Vector3[] _slope = Array.Empty<Vector3>();     // the ground's own slope under the dunes at the grid's vertices

    // What the scattered objects stand on (Ground).
    private int[] _cellAt;
    private readonly List<float> _cellAlt = new();
    private readonly List<byte> _cellDiag = new();

    /// <summary>
    /// Reads the chunk: dirs, the (res + 1)² grid directions row by row; heights, their final heights (m); at, where the
    /// vertices stand (directions or positions in the planet's frame: one slid off its grid direction, a crack's rim, keeps
    /// its cells as they are); band and carved, the vertices a road, a pad or a crack moved (their cells too; may be empty).
    /// blend: the share of the coarser neighbour's level in each height (1 on an edge stitched to it; may be empty);
    /// coarser: the STITCH_* sides (PlanetChunk) that meet a coarser chunk. pitch and coarserPitch, the grid's and that
    /// neighbour's; levels, how many times a cell may be halved; tol, how far (m) the drawn ground may stand off the dunes.
    /// NoDune: nothing to do here. MasksMissing: the tiles Missing lists must be registered first (PlanetData.dune_mask).
    /// </summary>
    public int Begin(DuneFieldNative field, Vector3[] dirs, int res, float[] heights, Vector3[] at, byte[] band, byte[] carved,
        float[] blend, int coarser, double pitch, double coarserPitch, int levels, double tol, double radius)
    {
        _f = field;
        _res = res;
        _stride = res + 1;
        _levels = levels;
        _k = 1 << levels;
        _n = res * _k + 1;
        _radius = radius;
        _tol = tol;
        _dirs = dirs;
        int count = _stride * _stride;
        if (field == null || res < 2 || levels < 1 || dirs == null || dirs.Length != count || heights == null || heights.Length < count)
            return NoDune;
        _missing.Clear();
        _coarseEff = Math.Max(pitch, field.FinestSpacing);
        _fineEff = pitch / (double)_k;
        double nextEff = Math.Max(coarserPitch, field.FinestSpacing);
        // Toward a chunk too coarse for any dune, they sink to the ground it draws.
        _fade = new double[count];
        bool sinks = coarser != 0 && nextEff >= DuneFieldNative.GateAll;
        _w = new double[count];
        bool any = false;
        for (int i = 0; i < count; i++)
        {
            int x = i % _stride, y = i / _stride;
            _fade[i] = sinks ? Fade(x, y, coarser) : 1.0;
            Vector3 d = dirs[i];
            _w[i] = Weight(d);
            any |= _w[i] > 0.0;
            // The probes of the border's normals reach over it.
            if (x == 0 || x == _res)
                Weight(Norm(d + (d - dirs[i + (x == 0 ? 2 : -2)])));
            if (y == 0 || y == _res)
                Weight(Norm(d + (d - dirs[i + (y == 0 ? 2 : -2) * _stride])));
        }
        if (_missing.Count > 0)
            return MasksMissing;
        if (!any)
            return NoDune;

        _base = new double[count];
        _h = new double[count];
        _d = new double[count];
        _low = new float[count];
        _usable = new byte[count];
        bool haveBand = band != null && band.Length >= count, haveCarved = carved != null && carved.Length >= count;
        bool haveAt = at != null && at.Length >= count, haveBlend = blend != null && blend.Length >= count;
        for (int i = 0; i < count; i++)
        {
            double h = (double)heights[i];
            _h[i] = h;
            _base[i] = h;
            Vector3 d = dirs[i];
            bool slid = false;
            if (haveAt)
            {
                Vector3 off = Norm(at[i]) - d;
                slid = Dot(off, off) > Slid * Slid;
            }
            _usable[i] = (byte)(slid || (haveBand && band[i] != 0) || (haveCarved && carved[i] != 0) ? 0 : 1);
            if (_usable[i] == 0 || _w[i] <= 0.0)
                continue;
            double b = haveBlend ? (double)blend[i] : 0.0;
            double drawn = 0.0;
            if (b < 1.0)
                drawn = drawn + (1.0 - b) * DuneFieldNative.FieldD(d.X, d.Y, d.Z, radius, _coarseEff);
            if (b > 0.0)
                drawn = drawn + b * DuneFieldNative.FieldD(d.X, d.Y, d.Z, radius, nextEff);
            _base[i] = h - _w[i] * drawn;
        }
        if (haveBlend)
            MeanOfStitched(blend);
        for (int i = 0; i < count; i++)
        {
            if (_usable[i] == 0 || _w[i] <= 0.0)
                continue;
            Vector3 d = dirs[i];
            double w = _w[i] * _fade[i];
            double f = DuneFieldNative.FieldL(d.X, d.Y, d.Z, radius, _fineEff, out double low);
            _d[i] = w * f;
            _h[i] = _base[i] + _d[i];
            _low[i] = Low(_w[i], low);
        }
        return Ready;
    }

    /// <summary>A vertex this far (rad) off its grid direction was slid: about a centimetre on the ground.</summary>
    private const double Slid = 2e-9;

    /// <summary>What a point of a dune field says of itself when it is no hollow: told from ground without dunes (0).</summary>
    private const double LowFloor = 0.04;

    /// <summary>How much of UV2.x's fraction a full hollow takes (terrain_biome.gdshaderinc, DUNE_LOW).</summary>
    private const double LowShare = 0.5;

    private static float Low(double w, double low) => (float)(w * (LowFloor + (1.0 - LowFloor) * low));

    /// <summary>The mask at a direction, 0 where its tile is missing (which is then listed).</summary>
    private double Weight(Vector3 d)
    {
        double w = _f.WeightD(d.X, d.Y, d.Z);
        if (!double.IsNaN(w))
            return w;
        long tile = _f.TileOf(d.X, d.Y, d.Z);
        if (!_missing.Contains(tile))
            _missing.Add(tile);
        return 0.0;
    }

    /// <summary>The dunes' share at a grid vertex of a chunk whose sides of the mask meet ground without dunes.</summary>
    private double Fade(int x, int y, int sides)
    {
        int d = FadeRows;
        if ((sides & 1) != 0)
            d = Math.Min(d, x);
        if ((sides & 2) != 0)
            d = Math.Min(d, _res - x);
        if ((sides & 4) != 0)
            d = Math.Min(d, y);
        if ((sides & 8) != 0)
            d = Math.Min(d, _res - y);
        double t = (double)d / (double)FadeRows;
        return t * t * (3.0 - 2.0 * t);
    }

    private const int FadeRows = 5;

    /// <summary>A stitched vertex standing between two vertices of the coarser neighbour took the middle of their
    /// straight edge: the ground under the dunes there is the middle of theirs.</summary>
    private void MeanOfStitched(float[] blend)
    {
        for (int i = 0; i < _base.Length; i++)
        {
            int x = i % _stride, y = i / _stride;
            if (blend[i] < 1.0f || _usable[i] == 0)
                continue;
            if ((x == 0 || x == _res) && y % 2 == 1)
                _base[i] = 0.5 * (_base[i - _stride] + _base[i + _stride]);
            else if ((y == 0 || y == _res) && x % 2 == 1)
                _base[i] = 0.5 * (_base[i - 1] + _base[i + 1]);
        }
    }

    /// <summary>The export tiles whose dune mask Begin found missing.</summary>
    public long[] Missing() => _missing.ToArray();

    // ── The grid's own vertices ──────────────────────────────────────────

    /// <summary>
    /// The chunk's first (res + 1)² vertices on the dunes as the finer cut reads them, after Build: [vertices (local to
    /// centre), normals, uv2 (its x keeps the detail layer, and takes how much of a hollow the point is in its fraction),
    /// heights]. eps: the half width (rad) of the probes the normals were read with. For the mesh; the collision asks Grid.
    /// </summary>
    public Godot.Collections.Array Corners(Vector3[] vertices, Vector3[] normals, Vector2[] uv2, float[] heights, Vector3 centre,
        double eps)
    {
        MoveCorners(vertices, normals, uv2, heights, centre, eps);
        return new Godot.Collections.Array { vertices, normals, uv2, heights };
    }

    internal void MoveCorners(Vector3[] vertices, Vector3[] normals, Vector2[] uv2, float[] heights, Vector3 centre, double eps)
    {
        int count = _stride * _stride;
        _slope = new Vector3[count];
        for (int i = 0; i < count; i++)
        {
            Vector3 up = _dirs[i];
            double nu = Dot(normals[i], up);
            _slope[i] = nu > 1e-6 ? up - normals[i] / nu : new Vector3(0, 0, 0);
            if (_usable[i] == 0 || _w[i] <= 0.0)
                continue;
            // The slope of the ground alone: the probes' less that of the dunes over the same probes.
            Frame(up, out Vector3 tu, out Vector3 tv);
            double su = (DuneAt(Norm(up + tu * eps), _coarseEff) - DuneAt(Norm(up - tu * eps), _coarseEff)) / (2.0 * eps * _radius);
            double sv = (DuneAt(Norm(up + tv * eps), _coarseEff) - DuneAt(Norm(up - tv * eps), _coarseEff)) / (2.0 * eps * _radius);
            _slope[i] = _slope[i] - (tu * su + tv * sv);
        }
        for (int i = 0; i < count; i++)
        {
            if (_usable[i] == 0 || _w[i] <= 0.0)
                continue;
            Vector3 up = _dirs[i];
            normals[i] = NormalAt(i % _stride * _k, i / _stride * _k, up, _slope[i]);
            vertices[i] = ToFloat(up * (_radius + _h[i]) - centre);
            uv2[i] = new Vector2(Math.Floor(uv2[i].X) + LowShare * _low[i], uv2[i].Y);
            heights[i] = (float)_h[i];
        }
    }

    /// <summary>The same for the collision: its grid of points (planet frame) on the dunes as the finer cut reads them.</summary>
    public Vector3[] Grid(Vector3[] grid)
    {
        for (int i = 0; i < grid.Length && i < _h.Length; i++)
            if (_usable[i] != 0 && _w[i] > 0.0)
                grid[i] = _dirs[i] * (_radius + _h[i]);
        return grid;
    }

    // ── The cut ──────────────────────────────────────────────────────────

    /// <summary>
    /// Cuts the cells. skip: the cells something else draws (an overlay, a refined road cell; may be empty). outward: the
    /// triangles wound to face away from the planet (else toward it). skirtM: depth (m) of the skirts, 0 for none.
    /// Returns how many cells are cut.
    /// </summary>
    public int Build(byte[] skip, bool outward, double skirtM)
    {
        int cells = _res * _res;
        _nodeH = new double[_n * _n];
        Array.Fill(_nodeH, Gone);
        _nodeD = new double[_n * _n];
        _nodeStep = new byte[_n * _n];
        _nodeLow = new float[_n * _n];
        _nodeV = new int[_n * _n];
        Array.Fill(_nodeV, -1);
        _quads = new byte[cells];
        _cell = new byte[cells];
        _cellAt = new int[cells];
        Array.Fill(_cellAt, -1);
        // A cell drawn by something else, or with a corner something else moved: it keeps its straight edges, and so do the
        // cells beside it there.
        bool Kept(int x, int y)
        {
            int c = y * _stride + x;
            return (skip != null && skip.Length >= cells && skip[y * _res + x] != 0)
                || _usable[c] == 0 || _usable[c + 1] == 0 || _usable[c + _stride] == 0 || _usable[c + _stride + 1] == 0;
        }

        // The edges, each by what lies on it alone.
        _edgeH = new byte[_res * _stride];
        _edgeV = new byte[_stride * _res];
        for (int y = 0; y < _stride; y++)
            for (int x = 0; x < _res; x++)
                if (EdgeOn(y * _stride + x, y * _stride + x + 1) && !(y > 0 && Kept(x, y - 1)) && !(y < _res && Kept(x, y)))
                    _edgeH[y * _res + x] = (byte)EdgeLevel(x * _k, y * _k, 1, 0);
        for (int y = 0; y < _res; y++)
            for (int x = 0; x < _stride; x++)
                if (EdgeOn(y * _stride + x, (y + 1) * _stride + x) && !(x > 0 && Kept(x - 1, y)) && !(x < _res && Kept(x, y)))
                    _edgeV[y * _stride + x] = (byte)EdgeLevel(x * _k, y * _k, 0, 1);

        int cut = 0;
        for (int y = 0; y < _res; y++)
        {
            for (int x = 0; x < _res; x++)
            {
                int c00 = y * _stride + x, c10 = c00 + 1, c01 = c00 + _stride, c11 = c01 + 1;
                if (Kept(x, y) || (_w[c00] <= 0.0 && _w[c10] <= 0.0 && _w[c01] <= 0.0 && _w[c11] <= 0.0))
                    continue;
                int l = CellLevel(x, y);
                if (l == 0)
                    continue;
                _cell[y * _res + x] = (byte)l;
                _quads[y * _res + x] = 1;
                cut++;
                Cut(x, y, l, outward);
            }
        }
        if (skirtM > 0.0)
            Skirts(skirtM, outward);
        return cut;
    }

    /// <summary>1 for each of the res² cells that was cut: its own quad is not to be drawn.</summary>
    public byte[] Quads() => _quads;

    private bool EdgeOn(int a, int b) => _usable[a] != 0 && _usable[b] != 0 && (_w[a] > 0.0 || _w[b] > 0.0);

    // What is cut is decided on the dunes alone, a pure function of the place: the ground under them runs straight between
    // the grid's vertices, and its heights, the same for the players and the server but for their last bit, decide nothing.

    /// <summary>How many times an edge is halved: until the points left out stand within the tolerance of the line drawn.</summary>
    private int EdgeLevel(int x0, int y0, int sx, int sy)
    {
        double At(int j) => Dune(x0 + sx * j, y0 + sy * j);
        // The edge's own step: the chunk's pitch is not quite that of the chunk across it.
        int a = y0 / _k * _stride + x0 / _k;
        Vector3 along = _dirs[a + sy * _stride + sx] - _dirs[a];
        double step = Math.Sqrt(Dot(along, along)) * _radius / (double)_k;
        double h0 = At(0), h1 = At(_k);
        int q = _levels >= 2 ? _k / 4 : _k / 2;
        double dev = 0.0;
        for (int j = q; j < _k; j += q)
            dev = Math.Max(dev, Math.Abs(At(j) - (h0 + (h1 - h0) * ((double)j / (double)_k))));
        if (dev <= _tol)
            return 0;
        for (int l = 1; l < _levels; l++)
        {
            int s = _k >> (l + 1);
            dev = 0.0;
            for (int j = s; j < _k; j += 2 * s)
                dev = Math.Max(dev, Math.Abs(At(j) - 0.5 * (At(j - s) + At(j + s))));
            if (dev > _tol)
                continue;
            double bend = 0.0;
            for (int j = 2 * s; j < _k; j += 2 * s)
                bend = Math.Max(bend, Math.Abs(At(j - 2 * s) + At(j + 2 * s) - 2.0 * At(j)));
            if (bend <= Kink * step * (double)(2 * s))
                return l;
        }
        return _levels;
    }

    private int CellLevel(int cx, int cy)
    {
        int l = Math.Max(Math.Max(_edgeH[cy * _res + cx], _edgeH[(cy + 1) * _res + cx]),
            Math.Max(_edgeV[cy * _stride + cx], _edgeV[cy * _stride + cx + 1]));
        int x0 = cx * _k, y0 = cy * _k;
        if (Bends(x0, y0) || Bends(x0 + _k, y0) || Bends(x0, y0 + _k) || Bends(x0 + _k, y0 + _k))
            return _levels;
        if (l == 0)
        {
            double h00 = Dune(x0, y0), h10 = Dune(x0 + _k, y0), h01 = Dune(x0, y0 + _k), h11 = Dune(x0 + _k, y0 + _k);
            int q = _levels >= 2 ? _k / 4 : _k / 2;
            double dev = 0.0;
            for (int b = q; b < _k; b += q)
            {
                double v = (double)b / (double)_k;
                for (int a = q; a < _k; a += q)
                {
                    double u = (double)a / (double)_k;
                    dev = Math.Max(dev, Math.Abs(Dune(x0 + a, y0 + b) - ((h00 + (h10 - h00) * u) * (1.0 - v) + (h01 + (h11 - h01) * u) * v)));
                }
            }
            if (dev <= _tol)
                return 0;
            l = 1;
        }
        for (; l < _levels; l++)
        {
            int s = _k >> (l + 1);
            double dev = 0.0;
            for (int b = 0; b <= _k && dev <= _tol; b += s)
            {
                bool bo = b / s % 2 == 1;
                for (int a = 0; a <= _k; a += s)
                {
                    bool ao = a / s % 2 == 1;
                    if (!ao && !bo)
                        continue;
                    int x = x0 + a, y = y0 + b;
                    double h = Dune(x, y);
                    double d;
                    if (ao && bo)
                        d = Math.Min(Math.Abs(h - 0.5 * (Dune(x - s, y - s) + Dune(x + s, y + s))),
                            Math.Abs(h - 0.5 * (Dune(x - s, y + s) + Dune(x + s, y - s))));
                    else if (ao)
                        d = Math.Abs(h - 0.5 * (Dune(x - s, y) + Dune(x + s, y)));
                    else
                        d = Math.Abs(h - 0.5 * (Dune(x, y - s) + Dune(x, y + s)));
                    dev = Math.Max(dev, d);
                }
            }
            if (dev > _tol)
                continue;
            int t = 2 * s;
            double bend = 0.0;
            for (int b = 0; b <= _k; b += t)
            {
                for (int a = 0; a <= _k; a += t)
                {
                    int x = x0 + a, y = y0 + b;
                    if (a > 0 && a < _k)
                        bend = Math.Max(bend, Math.Abs(Dune(x - t, y) + Dune(x + t, y) - 2.0 * Dune(x, y)));
                    if (b > 0 && b < _k)
                        bend = Math.Max(bend, Math.Abs(Dune(x, y - t) + Dune(x, y + t) - 2.0 * Dune(x, y)));
                }
            }
            if (bend <= Kink * _fineEff * (double)t)
                return l;
        }
        return _levels;
    }

    /// <summary>A crest runs over this corner of a cell: its shade is that of neither flank, and must not reach far.</summary>
    private bool Bends(int x, int y)
    {
        int f = FarStep;
        double most = Kink * _fineEff * (double)f, h = Dune(x, y);
        return (x >= f && x + f < _n && Math.Abs(Dune(x - f, y) + Dune(x + f, y) - 2.0 * h) > most)
            || (y >= f && y + f < _n && Math.Abs(Dune(x, y - f) + Dune(x, y + f) - 2.0 * h) > most);
    }

    /// <summary>The ground's height at a lattice point: a grid vertex's own, else the ground under the dunes plus the dunes.</summary>
    private double Node(int x, int y)
    {
        int i = y * _n + x;
        double h = _nodeH[i];
        if (!double.IsNaN(h))
            return h;
        if (x % _k == 0 && y % _k == 0)
        {
            int c = y / _k * _stride + x / _k;
            h = _h[c];
            _nodeD[i] = _d[c];
            _nodeLow[i] = _low[c];
        }
        else
        {
            h = Read(x, y, out _nodeD[i], out _nodeLow[i]);
        }
        _nodeH[i] = h;
        return h;
    }

    private double Read(double x, double y, out double dune, out float low)
    {
        Bilinear(x, y, out Vector3 dir, out double ground, out _);
        low = 0.0f;
        dune = 0.0;
        double w = Weight(dir);
        if (!(w > 0.0))
            return ground;
        double f = DuneFieldNative.FieldL(dir.X, dir.Y, dir.Z, _radius, _fineEff, out double lo);
        low = Low(w, lo);
        dune = w * FadeAt(x, y) * f;
        return ground + dune;
    }

    private double FadeAt(double x, double y)
    {
        int cx = Math.Clamp((int)(x / (double)_k), 0, _res - 1), cy = Math.Clamp((int)(y / (double)_k), 0, _res - 1);
        double u = (x - (double)(cx * _k)) / (double)_k, v = (y - (double)(cy * _k)) / (double)_k;
        int c = cy * _stride + cx;
        double f = (_fade[c] * (1.0 - u) + _fade[c + 1] * u) * (1.0 - v) + (_fade[c + _stride] * (1.0 - u) + _fade[c + _stride + 1] * u) * v;
        return Math.Clamp(f, 0.0, 1.0);
    }

    /// <summary>Between the four grid vertices round a lattice point: its direction, the ground under the dunes, its slope.</summary>
    private void Bilinear(double x, double y, out Vector3 dir, out double ground, out Vector3 slope)
    {
        int cx = Math.Clamp((int)(x / (double)_k), 0, _res - 1), cy = Math.Clamp((int)(y / (double)_k), 0, _res - 1);
        double u = (x - (double)(cx * _k)) / (double)_k, v = (y - (double)(cy * _k)) / (double)_k;
        int c00 = cy * _stride + cx, c10 = c00 + 1, c01 = c00 + _stride, c11 = c01 + 1;
        double w00 = (1.0 - u) * (1.0 - v), w10 = u * (1.0 - v), w01 = (1.0 - u) * v, w11 = u * v;
        dir = Norm(_dirs[c00] * w00 + _dirs[c10] * w10 + _dirs[c01] * w01 + _dirs[c11] * w11);
        ground = _base[c00] * w00 + _base[c10] * w10 + _base[c01] * w01 + _base[c11] * w11;
        slope = _slope.Length > c11 ? _slope[c00] * w00 + _slope[c10] * w10 + _slope[c01] * w01 + _slope[c11] * w11 : new Vector3(0, 0, 0);
    }

    // ── Vertices and triangles ───────────────────────────────────────────

    /// <summary>The position (planet frame) of a vertex: the grid's below (res + 1)², then this patch's.</summary>
    private Vector3 At(int vertex)
    {
        int grid = _stride * _stride;
        return vertex < grid ? _dirs[vertex] * (_radius + _h[vertex]) : _pos[vertex - grid];
    }

    private double AltAt(int vertex)
    {
        int grid = _stride * _stride;
        return vertex < grid ? _h[vertex] : _alt[vertex - grid];
    }

    private double DuneOf(int vertex)
    {
        int grid = _stride * _stride;
        return vertex < grid ? _d[vertex] : _dune[vertex - grid];
    }

    private int Vertex(int x, int y, int quad)
    {
        int i = y * _n + x;
        int v = _nodeV[i];
        if (v >= 0)
            return v;
        if (x % _k == 0 && y % _k == 0)
        {
            v = y / _k * _stride + x / _k;
        }
        else
        {
            double h = Node(x, y);
            Bilinear(x, y, out Vector3 dir, out _, out _);
            v = Add(dir * (_radius + h), h, _nodeD[i], quad, x, y, _nodeLow[i], i);
        }
        _nodeV[i] = v;
        return v;
    }

    private int Add(Vector3 pos, double alt, double dune, int quad, int x, int y, float low, int node)
    {
        int cx = quad % _res, cy = quad / _res;
        _pos.Add(pos);
        _alt.Add(alt);
        _dune.Add(dune);
        _quadOf.Add(quad);
        _fu.Add((double)(x - cx * _k) / (double)_k);
        _fv.Add((double)(y - cy * _k) / (double)_k);
        _lowOf.Add(low);
        _nodeOf.Add(node);
        _drop.Add(new Vector3(0, 0, 0));
        return _stride * _stride + _pos.Count - 1;
    }

    /// <summary>A vertex on an edge cut less finely than the cell beside it: on the straight line the edge draws there.</summary>
    private int OnEdge(int x, int y, int level, bool along_x, int quad)
    {
        int s = _k >> level;
        int j = along_x ? x % _k : y % _k;
        if (j % s == 0)
            return Vertex(x, y, quad);
        int i = y * _n + x;
        if (_nodeV[i] >= 0)
            return _nodeV[i];
        int j0 = j / s * s;
        int a = along_x ? Vertex(x - (j - j0), y, quad) : Vertex(x, y - (j - j0), quad);
        int b = along_x ? Vertex(x - (j - j0) + s, y, quad) : Vertex(x, y - (j - j0) + s, quad);
        double t = (double)(j - j0) / (double)s;
        Vector3 pa = At(a), pb = At(b);
        double alt = AltAt(a) + (AltAt(b) - AltAt(a)) * t;
        int grid = _stride * _stride;
        float la = a < grid ? _low[a] : _lowOf[a - grid], lb = b < grid ? _low[b] : _lowOf[b - grid];
        int v = Add(pa + (pb - pa) * t, alt, DuneOf(a) + (DuneOf(b) - DuneOf(a)) * t, quad, x, y, (float)(la + (lb - la) * t), i);
        _nodeV[i] = v;
        return v;
    }

    private void Cut(int cx, int cy, int level, bool outward)
    {
        int m = 1 << level, s = _k >> level;
        byte step = (byte)Math.Min(s, FarStep);
        int x0 = cx * _k, y0 = cy * _k, quad = cy * _res + cx;
        var at = new int[(m + 1) * (m + 1)];
        for (int b = 0; b <= m; b++)
        {
            for (int a = 0; a <= m; a++)
            {
                int x = x0 + a * s, y = y0 + b * s;
                int v;
                if ((a == 0 || a == m) && (b == 0 || b == m))
                    v = Vertex(x, y, quad);
                else if (b == 0 || b == m)
                    v = OnEdge(x, y, _edgeH[(cy + (b == 0 ? 0 : 1)) * _res + cx], true, quad);
                else if (a == 0 || a == m)
                    v = OnEdge(x, y, _edgeV[cy * _stride + cx + (a == 0 ? 0 : 1)], false, quad);
                else
                    v = Vertex(x, y, quad);
                at[b * (m + 1) + a] = v;
                ref byte reach = ref _nodeStep[y * _n + x];
                if (reach == 0 || reach > step)
                    reach = step;
            }
        }
        _cellAt[quad] = _cellAlt.Count;
        for (int j = 0; j < at.Length; j++)
            _cellAlt.Add((float)AltAt(at[j]));
        for (int b = 0; b < m; b++)
        {
            for (int a = 0; a < m; a++)
            {
                int v00 = at[b * (m + 1) + a], v10 = at[b * (m + 1) + a + 1];
                int v01 = at[(b + 1) * (m + 1) + a], v11 = at[(b + 1) * (m + 1) + a + 1];
                // Along the crest: the diagonal whose middle stands nearer the ground at the centre.
                double mid;
                if (s >= 2)
                    mid = Dune(x0 + a * s + s / 2, y0 + b * s + s / 2);
                else
                    Read((double)(x0 + a) + 0.5, (double)(y0 + b) + 0.5, out mid, out _);
                bool other = Math.Abs(0.5 * (DuneOf(v00) + DuneOf(v11)) - mid) < Math.Abs(0.5 * (DuneOf(v10) + DuneOf(v01)) - mid) - 1e-6;
                _cellDiag.Add((byte)(other ? 1 : 0));
                if (other)
                {
                    Tri(v00, v01, v11, outward);
                    Tri(v00, v11, v10, outward);
                }
                else
                {
                    Tri(v00, v01, v10, outward);
                    Tri(v10, v01, v11, outward);
                }
            }
        }
        // _cellAlt and _cellDiag run side by side: the same start serves both.
        while (_cellDiag.Count < _cellAlt.Count)
            _cellDiag.Add(0);
    }

    private void Tri(int a, int b, int c, bool outward)
    {
        Vector3 pa = At(a), pb = At(b), pc = At(c);
        bool isOut = Dot(Cross(pb - pa, pc - pa), pa) > 0.0;
        _tris.Add(a);
        _tris.Add(isOut == outward ? b : c);
        _tris.Add(isOut == outward ? c : b);
    }

    /// <summary>Under each border edge of the dunes, a strip of ground: a neighbour of another level cuts its own side of the
    /// border at other points, a tolerance away.</summary>
    private void Skirts(double depth, bool outward)
    {
        for (int side = 0; side < 4; side++)
        {
            bool alongX = side < 2;
            int line = side % 2 == 0 ? 0 : _res;
            for (int c = 0; c < _res; c++)
            {
                int cx = alongX ? c : Math.Min(line, _res - 1), cy = alongX ? Math.Min(line, _res - 1) : c;
                int a0 = alongX ? line * _stride + c : c * _stride + line;
                int b0 = alongX ? a0 + 1 : a0 + _stride;
                if (!EdgeOn(a0, b0))
                    continue;
                int level = alongX ? _edgeH[line * _res + c] : _edgeV[c * _stride + line];
                int s = _k >> level, quad = cy * _res + cx;
                // Away from the chunk: from the far side of its cell to this one.
                int inner = alongX ? a0 + (line == 0 ? _stride : -_stride) : a0 + (line == 0 ? 1 : -1);
                Vector3 away = At(a0) - At(inner);
                int top = -1, low = -1;
                for (int j = 0; j <= _k; j += s)
                {
                    int x = alongX ? c * _k + j : line * _k, y = alongX ? line * _k : c * _k + j;
                    int t = Vertex(x, y, quad);
                    Vector3 p = At(t);
                    Vector3 fall = Norm(p) * depth;
                    float lo = t < _stride * _stride ? _low[t] : _lowOf[t - _stride * _stride];
                    int u = Add(p - fall, AltAt(t) - depth, 0.0, quad, x, y, lo, y * _n + x);
                    _drop[^1] = fall;
                    if (top >= 0)
                    {
                        Vector3 n = Cross(At(low) - At(top), p - At(top));
                        bool faces = Dot(n, away) > 0.0;
                        SkirtTri(top, low, t, faces == outward);
                        SkirtTri(t, low, u, faces == outward);
                    }
                    top = t;
                    low = u;
                }
            }
        }
    }

    private void SkirtTri(int a, int b, int c, bool keep)
    {
        _skirtTris.Add(a);
        _skirtTris.Add(keep ? b : c);
        _skirtTris.Add(keep ? c : b);
    }

    // ── Normals ──────────────────────────────────────────────────────────

    private double DuneAt(Vector3 d, double eff)
    {
        double w = Weight(d);
        return w > 0.0 ? w * DuneFieldNative.FieldD(d.X, d.Y, d.Z, _radius, eff) : 0.0;
    }

    /// <summary>The widest reach of a slope, in lattice steps: the points the cells were tried at.</summary>
    private int FarStep => Math.Max(_k / 4, 1);

    /// <summary>The normal at a lattice point, over a ground of slope (3D, tangent): the dunes' slope from the points round
    /// it, as far apart as its finest cell cuts them. On the chunk's border the finest reach, whichever chunk asks.</summary>
    private Vector3 NormalAt(int x, int y, Vector3 up, Vector3 slope)
    {
        bool border = x == 0 || y == 0 || x == _n - 1 || y == _n - 1;
        int s = border ? 1 : _nodeStep[y * _n + x];
        if (s == 0)
            s = FarStep;
        Vector3 a = (DirAt(x + s, y) - DirAt(x - s, y)) * _radius, b = (DirAt(x, y + s) - DirAt(x, y - s)) * _radius;
        double da = Dune(x + s, y) - Dune(x - s, y), db = Dune(x, y + s) - Dune(x, y - s);
        double aa = Dot(a, a), bb = Dot(b, b), ab = Dot(a, b), det = aa * bb - ab * ab;
        if (!(det > 0.0))
            return Norm(up - slope);
        return Norm(up - (slope + a * ((da * bb - db * ab) / det) + b * ((db * aa - da * ab) / det)));
    }

    private Vector3 DirAt(int x, int y)
    {
        Bilinear(x, y, out Vector3 dir, out _, out _);
        return dir;
    }

    /// <summary>The dunes' own height at a lattice point, or past the chunk's border.</summary>
    private double Dune(int x, int y)
    {
        if (x >= 0 && y >= 0 && x < _n && y < _n)
        {
            Node(x, y);
            return _nodeD[y * _n + x];
        }
        Read(x, y, out double dune, out _);
        return dune;
    }

    private static void Frame(Vector3 up, out Vector3 tu, out Vector3 tv)
    {
        Vector3 other = Math.Abs(up.Y) < 0.99 ? new Vector3(0, 1, 0) : new Vector3(1, 0, 0);
        tu = Norm(Cross(up, other));
        tv = Norm(Cross(up, tu));
    }

    // ── What the mesh takes ──────────────────────────────────────────────

    /// <summary>How many vertices the cut adds past the chunk's.</summary>
    public int Count() => _pos.Count;

    /// <summary>The added vertices, local to centre (float32 as every chunk's).</summary>
    public Vector3[] Positions(Vector3 centre)
    {
        var o = new Vector3[_pos.Count];
        for (int i = 0; i < o.Length; i++)
            o[i] = ToFloat(_pos[i] - centre);
        return o;
    }

    /// <summary>Their normals (after Corners).</summary>
    public Vector3[] Normals()
    {
        var o = new Vector3[_pos.Count];
        for (int i = 0; i < o.Length; i++)
        {
            int x = _nodeOf[i] % _n, y = _nodeOf[i] / _n;
            Bilinear(x, y, out Vector3 dir, out _, out Vector3 slope);
            o[i] = NormalAt(x, y, dir, slope);
        }
        return o;
    }

    private void Corner4(int i, out int c00, out int c10, out int c01, out int c11)
    {
        int q = _quadOf[i];
        c00 = q / _res * _stride + q % _res;
        c10 = c00 + 1;
        c01 = c00 + _stride;
        c11 = c01 + 1;
    }

    private int Nearest(int i)
    {
        Corner4(i, out int c00, out int c10, out int c01, out int c11);
        return _fv[i] >= 0.5 ? (_fu[i] >= 0.5 ? c11 : c01) : (_fu[i] >= 0.5 ? c10 : c00);
    }

    /// <summary>A Vector2 of the grid's vertices, read between them.</summary>
    public Vector2[] Pairs(Vector2[] grid)
    {
        var o = new Vector2[_pos.Count];
        for (int i = 0; i < o.Length; i++)
        {
            Corner4(i, out int c00, out int c10, out int c01, out int c11);
            Vector2 a = grid[c00] + (grid[c10] - grid[c00]) * _fu[i], b = grid[c01] + (grid[c11] - grid[c01]) * _fu[i];
            o[i] = a + (b - a) * _fv[i];
        }
        return o;
    }

    /// <summary>The detail layer and scale of the nearest grid vertex, and how much of a hollow the point is (Corners).</summary>
    public Vector2[] Detail(Vector2[] grid)
    {
        var o = new Vector2[_pos.Count];
        for (int i = 0; i < o.Length; i++)
        {
            Vector2 near = grid[Nearest(i)];
            o[i] = new Vector2(Math.Floor(near.X) + LowShare * _lowOf[i], near.Y);
        }
        return o;
    }

    public Color[] Colors(Color[] grid)
    {
        var o = new Color[_pos.Count];
        for (int i = 0; i < o.Length; i++)
        {
            Corner4(i, out int c00, out int c10, out int c01, out int c11);
            float u = (float)_fu[i], v = (float)_fv[i];
            o[i] = grid[c00].Lerp(grid[c10], u).Lerp(grid[c01].Lerp(grid[c11], u), v);
        }
        return o;
    }

    /// <summary>One int of the nearest grid vertex (the Nova variant's id).</summary>
    public int[] Ids(int[] grid)
    {
        var o = new int[_pos.Count];
        for (int i = 0; i < o.Length; i++)
            o[i] = grid[Nearest(i)];
        return o;
    }

    /// <summary>width bytes a vertex (the palette's weights): the grid's array, the added vertices' read between them.</summary>
    public byte[] Bytes(byte[] grid, int width)
    {
        int first = grid.Length;
        var o = new byte[first + _pos.Count * width];
        Array.Copy(grid, o, first);
        for (int i = 0; i < _pos.Count; i++)
        {
            Corner4(i, out int c00, out int c10, out int c01, out int c11);
            for (int k = 0; k < width; k++)
            {
                double a = grid[c00 * width + k] + (grid[c10 * width + k] - grid[c00 * width + k]) * _fu[i];
                double b = grid[c01 * width + k] + (grid[c11 * width + k] - grid[c01 * width + k]) * _fu[i];
                o[first + i * width + k] = (byte)Math.Floor(a + (b - a) * _fv[i] + 0.5);
            }
        }
        return o;
    }

    /// <summary>width floats a vertex: the grid's array, the added vertices' read between them. drops (CUSTOM0): the first
    /// three are the way from a skirt's foot back to the ground.</summary>
    public float[] Floats(float[] grid, int width, bool drops)
    {
        int first = grid.Length;
        var o = new float[first + _pos.Count * width];
        Array.Copy(grid, o, first);
        for (int i = 0; i < _pos.Count; i++)
        {
            int at = first + i * width;
            Corner4(i, out int c00, out int c10, out int c01, out int c11);
            for (int k = 0; k < width; k++)
            {
                double a = grid[c00 * width + k] + (grid[c10 * width + k] - grid[c00 * width + k]) * _fu[i];
                double b = grid[c01 * width + k] + (grid[c11 * width + k] - grid[c01 * width + k]) * _fu[i];
                o[at + k] = (float)(a + (b - a) * _fv[i]);
            }
            if (!drops)
                continue;
            o[at] = (float)_drop[i].X;
            o[at + 1] = (float)_drop[i].Y;
            o[at + 2] = (float)_drop[i].Z;
        }
        return o;
    }

    /// <summary>CUSTOM1 (a rocky field's blocks, a canyon's strata): the nearest grid vertex's, whose last float is an altitude,
    /// flagged or not: moved by what the added vertex stands over that one.</summary>
    public float[] Rocks(float[] grid)
    {
        int first = grid.Length;
        var o = new float[first + _pos.Count * 4];
        Array.Copy(grid, o, first);
        for (int i = 0; i < _pos.Count; i++)
        {
            int c = Nearest(i), at = first + i * 4;
            o[at] = grid[c * 4];
            o[at + 1] = grid[c * 4 + 1];
            o[at + 2] = grid[c * 4 + 2];
            o[at + 3] = (float)(grid[c * 4 + 3] + _alt[i] - _h[c]);
        }
        return o;
    }

    /// <summary>CUSTOM2 (the ease from the coarser grid, four half floats a vertex): the grid's, without the steps of the
    /// vertices the dunes hold — the coarser level draws the same dunes — and none for the added ones.</summary>
    public byte[] Steps(byte[] grid)
    {
        var o = new byte[grid.Length + _pos.Count * 8];
        Array.Copy(grid, o, grid.Length);
        void Still(int c) => Array.Clear(o, c * 8, 6);
        for (int c = 0; c < _stride * _stride; c++)
            if (_usable[c] != 0 && _w[c] > 0.0)
                Still(c);
        for (int q = 0; q < _quads.Length; q++)
        {
            if (_quads[q] == 0)
                continue;
            int c = q / _res * _stride + q % _res;
            Still(c);
            Still(c + 1);
            Still(c + _stride);
            Still(c + _stride + 1);
        }
        return o;
    }

    /// <summary>The triangles, the skirts' last: the grid's vertices by their index, the added ones from first on.</summary>
    public int[] Triangles(int first)
    {
        int grid = _stride * _stride;
        var o = new int[_tris.Count + _skirtTris.Count];
        for (int i = 0; i < o.Length; i++)
        {
            int v = i < _tris.Count ? _tris[i] : _skirtTris[i - _tris.Count];
            o[i] = v < grid ? v : first + v - grid;
        }
        return o;
    }

    /// <summary>The collision's faces of the cut cells (no skirt), local to origin.</summary>
    public Vector3[] Faces(Vector3 origin)
    {
        var o = new Vector3[_tris.Count];
        for (int i = 0; i < o.Length; i++)
            o[i] = At(_tris[i]) - origin;
        return o;
    }

    /// <summary>
    /// The ground of the cut cells for what is scattered on it (NovaScatter): [levels, res² (0: the grid's own quad);
    /// where each cell's points start; the points' heights (m), (2^level + 1)² a cell, row by row; at the same starts, 1 for
    /// each of its 4^level quads cut from its first corner to its last].
    /// </summary>
    public Godot.Collections.Array Ground() => new() { _cell, _cellAt, _cellAlt.ToArray(), _cellDiag.ToArray() };

    // ── Vectors, written out ─────────────────────────────────────────────

    private static double Dot(Vector3 a, Vector3 b) => a.X * b.X + a.Y * b.Y + a.Z * b.Z;

    private static Vector3 Cross(Vector3 a, Vector3 b) =>
        new(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X);

    private static Vector3 Norm(Vector3 a)
    {
        double l = Math.Sqrt(a.X * a.X + a.Y * a.Y + a.Z * a.Z);
        return l == 0.0 ? new Vector3(0, 0, 0) : new Vector3(a.X / l, a.Y / l, a.Z / l);
    }

    private static Vector3 ToFloat(Vector3 a) => new((float)a.X, (float)a.Y, (float)a.Z);
}
