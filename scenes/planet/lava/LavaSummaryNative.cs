using System;
using Godot;

/// <summary>CLIENT: C# twin of LavaSummary.reconstruct (lava_summary.gd), the reference. A lava patch's summary
/// (wet mask + Voronoi seeds) becomes every wet cell's values, each interpolated from its NEAREST seeds.
/// Seeds never move: for one set of seeds still wet, a cell always takes the same seeds with the same weights.
/// That stencil is kept per cell and found again only when the set changes (the lava spread to a new seed, or a
/// seed dried up). Between two such changes a summary costs one weighted sum per wet cell.
/// One instance per patch (its grid: positions and ground); not shared between threads.</summary>
public partial class LavaSummaryNative : RefCounted
{
    private const int Header = 20, SeedBytes = 9, Nearest = 4, Values = 6;
    private double[] _x = Array.Empty<double>(), _z = Array.Empty<double>(), _bed = Array.Empty<double>();
    private int _count, _width;
    // The seeds still wet the stencils were found for, and the spacings they used.
    private int[] _stencilSeeds = Array.Empty<int>();
    private double _stencilSpacing = -1.0;
    private int _stencilStep = -1;
    // Per cell: its seeds (numbers among the wet seeds, -1 past its last), their weights, and whether found.
    private int[] _near = Array.Empty<int>();
    private double[] _weight = Array.Empty<double>();
    private bool[] _found = Array.Empty<bool>();
    /// <summary>Stencil searches of the last Reconstruct (0 when the seed set was unchanged).</summary>
    public int LastSearches { get; private set; }

    public long GetSchema() => 2;

    /// <summary>The patch's grid: cell centres in the patch plane (m) and their ground (m).</summary>
    public void Configure(Vector2[] positions, double[] bed)
    {
        _count = positions.Length;
        _x = new double[_count];
        _z = new double[_count];
        for (int i = 0; i < _count; i++) { _x[i] = positions[i].X; _z[i] = positions[i].Y; }
        _bed = bed;
        _near = new int[_count * Nearest];
        _weight = new double[_count * Nearest];
        _found = new bool[_count];
        _stencilSeeds = Array.Empty<int>();
    }

    /// <summary>The fields of LavaSummary.reconstruct from an inflated summary [param raw]; empty when malformed.</summary>
    public Godot.Collections.Dictionary Reconstruct(byte[] raw)
    {
        var result = new Godot.Collections.Dictionary();
        var f = Interpolate(raw);
        if (f == null) return result;
        var velocity = new Vector2[_count];
        for (int i = 0; i < _count; i++) velocity[i] = new Vector2(f.Vx[i], f.Vz[i]);
        result["tick"] = f.Tick;
        result["wet"] = f.Wet;
        result["depth"] = f.Depth;
        result["temperature"] = f.Temperature;
        result["age"] = f.Age;
        result["opacity"] = f.Opacity;
        result["velocity"] = velocity;
        return result;
    }

    private sealed class Fields
    {
        public long Tick;
        public byte[] Wet;
        public double[] Depth, Temperature, Age, Opacity, Vx, Vz;
    }

    private Fields Interpolate(byte[] raw)
    {
        int count = _count;
        if (raw.Length < Header || raw[0] != 1) return null;
        int width = U16(raw, 2), crater = U16(raw, 6), nSeeds = U16(raw, 12);
        double spacing = Math.Max(1.0, U16(raw, 14));
        int step = Math.Max(1, (int)U16(raw, 16));
        if (width * U16(raw, 4) != count || _bed.Length != count) return null;
        int maskBytes = (count + 7) / 8;
        if (raw.Length != Header + maskBytes + nSeeds * SeedBytes) return null;
        _width = width;
        var wet = new byte[count];
        for (int i = 0; i < count; i++) wet[i] = (byte)((raw[Header + i / 8] >> (i % 8)) & 1);

        // The seeds still wet, in the summary's order, with their values.
        var cells = new int[nSeeds];
        var values = new double[nSeeds * Values];
        int n = 0, at = Header + maskBytes;
        for (int s = 0; s < nSeeds; s++, at += SeedBytes)
        {
            int cell = U16(raw, at);
            if (cell >= count || wet[cell] != 1) continue;
            cells[n] = cell;
            int v = n * Values;
            values[v] = U16(raw, at + 2) / 100.0;
            values[v + 1] = 20.0 + raw[at + 4] * 5.0;
            values[v + 2] = raw[at + 5];
            values[v + 3] = raw[at + 6] / 255.0;
            values[v + 4] = (sbyte)raw[at + 7] / 10.0;
            values[v + 5] = (sbyte)raw[at + 8] / 10.0;
            n++;
        }
        Array.Resize(ref cells, n);
        if (!SameSeeds(cells, spacing, step)) Forget(cells, spacing, step);

        var f = new Fields
        {
            Tick = BitConverter.ToUInt32(raw, 8), Wet = wet, Depth = new double[count], Temperature = new double[count],
            Age = new double[count], Opacity = new double[count], Vx = new double[count], Vz = new double[count],
        };
        LastSearches = 0;
        if (n == 0) return f;
        Index index = null;
        for (int i = 0; i < count; i++)
        {
            if (wet[i] == 0) continue;
            if (!_found[i])
            {
                index ??= new Index(this, cells, crater, spacing, step);
                index.Find(i);
                LastSearches++;
            }
            bool inCrater = i / width < crater;
            double level = 0.0, d0 = 0, d1 = 0, d2 = 0, d3 = 0, d4 = 0, d5 = 0;
            for (int k = 0; k < Nearest; k++)
            {
                int s = _near[i * Nearest + k];
                if (s < 0) break;
                double w = _weight[i * Nearest + k];
                int v = s * Values;
                level += (values[v] + _bed[cells[s]]) * w;
                d0 += values[v] * w; d1 += values[v + 1] * w; d2 += values[v + 2] * w;
                d3 += values[v + 3] * w; d4 += values[v + 4] * w; d5 += values[v + 5] * w;
            }
            // Weights are kept raw, total aside: the reference divides each sum by it, in this order.
            double total = _total[i];
            f.Depth[i] = d0 / total;
            if (inCrater) f.Depth[i] = GodotClamp(level / total - _bed[i], 0.01, f.Depth[i]);
            f.Temperature[i] = d1 / total;
            f.Age[i] = d2 / total;
            f.Opacity[i] = d3 / total;
            f.Vx[i] = d4 / total;
            f.Vz[i] = d5 / total;
        }
        return f;
    }

    // --- Presentation: the twins of LavaSummaryView.apply, ViscousLavaSurface._pack and LavaEdgeSmoke.edges_of,
    // their state kept here (the GDScript view and surface are not updated on this path).
    private int _nx, _nz;
    private bool _polar, _viewReady;
    private int[] _neighbors = Array.Empty<int>();
    private double[] _depth = Array.Empty<double>(), _temperature = Array.Empty<double>(), _age = Array.Empty<double>();
    private double[] _vx = Array.Empty<double>(), _vz = Array.Empty<double>();
    private float[] _opacity = Array.Empty<float>();
    private byte[] _volume = Array.Empty<byte>();
    private int[] _wetIndices = Array.Empty<int>();
    private float[] _state = Array.Empty<float>(), _phase = Array.Empty<float>();
    private double[] _phaseX = Array.Empty<double>(), _phaseZ = Array.Empty<double>();
    private double _maximum;

    /// <summary>The field as LavaSummaryView.from_grid and ViscousLavaSurface.prepare_grid leave it: dry, its
    /// textures' initial values. [param neighbors]: the view's 4 neighbours per cell (-1 past an edge).</summary>
    public void ConfigureView(int width, int height, bool polar, int[] neighbors)
    {
        int n = _count;
        _nx = width; _nz = height; _polar = polar; _neighbors = neighbors;
        _depth = new double[n]; _temperature = new double[n]; _age = new double[n];
        _vx = new double[n]; _vz = new double[n]; _opacity = new float[n]; _volume = new byte[n];
        Array.Fill(_temperature, 20.0);
        _wetIndices = Array.Empty<int>();
        _state = new float[n * 4]; _phase = new float[n * 4];
        _phaseX = new double[n]; _phaseZ = new double[n];
        _maximum = double.NegativeInfinity;
        for (int i = 0; i < n; i++)
        {
            _state[i * 4 + 2] = 1.0f;
            _state[i * 4 + 3] = (float)_bed[i];
            _maximum = GodotMax(_maximum, _bed[i]);
        }
        _viewReady = width * height == n && neighbors.Length == n * 4;
    }

    /// <summary>A summary's whole client job (LavaSummaryView.rebuild): its values interpolated, applied, packed into
    /// the next textures with [param dt] s of flow, and the hot edges for the smoke. {tick, wet_indices, state,
    /// phase (the textures' bytes), maximum, edges, heat, volume, depth, temperature}; empty when malformed.</summary>
    public Godot.Collections.Dictionary Rebuild(byte[] raw, double dt)
    {
        var result = new Godot.Collections.Dictionary();
        if (!_viewReady) return result;
        var f = Interpolate(raw);
        if (f == null) return result;
        int[] dirty = Apply(f);
        Pack(dirty, dt);
        var (edges, heat) = Edges();
        var stateBytes = new byte[_state.Length * 4];
        Buffer.BlockCopy(_state, 0, stateBytes, 0, stateBytes.Length);
        var phaseBytes = new byte[_phase.Length * 4];
        Buffer.BlockCopy(_phase, 0, phaseBytes, 0, phaseBytes.Length);
        result["tick"] = f.Tick;
        result["wet_indices"] = _wetIndices;
        result["state"] = stateBytes;
        result["phase"] = phaseBytes;
        result["maximum"] = _maximum;
        result["edges"] = edges;
        result["heat"] = heat;
        // The view's main fields, for what reads it besides the renderer (a copy each, no loop on the GDScript side).
        var volume = new long[_count];
        for (int i = 0; i < _count; i++) volume[i] = _volume[i];
        result["volume"] = volume;
        result["depth"] = _depth;
        result["temperature"] = _temperature;
        return result;
    }

    /// <summary>LavaSummaryView.apply: every cell wet before or now is dirty (in index order).</summary>
    private int[] Apply(Fields f)
    {
        int n = _count;
        var mark = new byte[n];
        foreach (int i in _wetIndices) mark[i] = 1;
        var wetNow = new System.Collections.Generic.List<int>();
        for (int i = 0; i < n; i++)
        {
            _volume[i] = f.Wet[i];
            if (f.Wet[i] == 1)
            {
                wetNow.Add(i);
                mark[i] = 1;
                _depth[i] = f.Depth[i];
                _temperature[i] = f.Temperature[i];
                _age[i] = f.Age[i];
                _opacity[i] = (float)f.Opacity[i];
                _vx[i] = f.Vx[i];
                _vz[i] = f.Vz[i];
            }
            else _depth[i] = 0.0;
        }
        _wetIndices = wetNow.ToArray();
        var dirty = new System.Collections.Generic.List<int>();
        for (int i = 0; i < n; i++) if (mark[i] == 1) dirty.Add(i);
        return dirty.ToArray();
    }

    /// <summary>ViscousLavaSurface._pack of a summary patch (only the dirty cells, dt &gt; 0).</summary>
    private void Pack(int[] dirty, double dt)
    {
        foreach (int i in dirty)
        {
            int j = i * 4;
            if (_volume[i] == 0)
            {
                _state[j] = 0f; _state[j + 1] = 0f; _state[j + 2] = 1f;
                _phase[j] = 0f; _phase[j + 1] = 0f; _phase[j + 2] = 0f;
                _phaseX[i] = 0.0; _phaseZ[i] = 0.0;
                continue;
            }
            double depth = _depth[i], temperature = _temperature[i];
            double crust = GodotClamp(1.0 - Math.Exp(-_age[i] / 55.0), 0.0, 0.94);
            crust = GodotMax(crust, 1.0 - GodotClamp((temperature - 950.0) / 150.0, 0.0, 1.0));
            _phaseX[i] += _vx[i] * dt;
            _phaseZ[i] += _vz[i] * dt;
            _state[j] = (float)depth;
            _state[j + 1] = (float)GodotClamp((temperature - 850.0) / 350.0, 0.0, 1.0);
            _state[j + 2] = (float)crust;
            _state[j + 3] = (float)_bed[i];
            _phase[j] = (float)_phaseX[i];
            _phase[j + 1] = (float)_phaseZ[i];
            _phase[j + 2] = _opacity[i];
            _maximum = GodotMax(_maximum, _bed[i] + depth);
        }
        // _spread_to_dry_neighbours: dry cells beside the lava take its heat and crust, in the same order.
        foreach (int i in dirty)
        {
            if (_volume[i] == 0) continue;
            int x = i % _nx, z = i / _nx;
            int left = x > 0 ? i - 1 : (_polar ? i + _nx - 1 : -1);
            int right = x < _nx - 1 ? i + 1 : (_polar ? i - _nx + 1 : -1);
            CopyHeatToDry(i, left);
            CopyHeatToDry(i, right);
            CopyHeatToDry(i, z > 0 ? i - _nx : -1);
            CopyHeatToDry(i, z < _nz - 1 ? i + _nx : -1);
        }
    }

    private void CopyHeatToDry(int wet, int dry)
    {
        if (dry < 0 || _volume[dry] != 0) return;
        _state[dry * 4 + 1] = _state[wet * 4 + 1];
        _state[dry * 4 + 2] = _state[wet * 4 + 2];
    }

    /// <summary>LavaEdgeSmoke.edges_of: a point by each hot wet cell's first dry side, and its heat.</summary>
    private (Vector3[], float[]) Edges()
    {
        var edges = new System.Collections.Generic.List<Vector3>();
        var heat = new System.Collections.Generic.List<float>();
        foreach (int i in _wetIndices)
        {
            if (_depth[i] < 0.015 || _temperature[i] < 900.0) continue;
            for (int d = 0; d < 4; d++)
            {
                int j = _neighbors[i * 4 + d];
                if (j < 0 || _depth[j] >= 0.004) continue;
                // Vector2.lerp: from + (to - from) * weight, per component.
                double px = _x[i] + (_x[j] - _x[i]) * 0.4, pz = _z[i] + (_z[j] - _z[i]) * 0.4;
                double y = GodotMax(_bed[i] + _depth[i], _bed[j]) + 0.25;
                edges.Add(new Vector3(px, y, pz));
                heat.Add((float)GodotClamp((_temperature[i] - 850.0) / 350.0, 0.1, 1.0));
                break;
            }
        }
        return (edges.ToArray(), heat.ToArray());
    }

    /// <summary>maxf as the engine computes it.</summary>
    private static double GodotMax(double a, double b) => a < b ? b : a;

    private double[] _total = Array.Empty<double>();

    private bool SameSeeds(int[] cells, double spacing, int step)
    {
        if (spacing != _stencilSpacing || step != _stencilStep || cells.Length != _stencilSeeds.Length) return false;
        for (int s = 0; s < cells.Length; s++) if (cells[s] != _stencilSeeds[s]) return false;
        return true;
    }

    private void Forget(int[] cells, double spacing, int step)
    {
        _stencilSeeds = cells;
        _stencilSpacing = spacing;
        _stencilStep = step;
        Array.Clear(_found);
        if (_total.Length != _count) _total = new double[_count];
    }

    private static int U16(byte[] raw, int at) => raw[at] | (raw[at + 1] << 8);

    /// <summary>clampf as the engine computes it: the minimum wins over a maximum below it.</summary>
    private static double GodotClamp(double value, double min, double max) =>
        value < min ? min : (value > max ? max : value);

    /// <summary>The seeds' bins (flanks: squares of spacing m; crater: rings), built once per seed set.</summary>
    private sealed class Index
    {
        private readonly LavaSummaryNative _owner;
        private readonly int[] _cells;
        private readonly int _crater, _step;
        private readonly double _spacing;
        private readonly System.Collections.Generic.Dictionary<long, System.Collections.Generic.List<int>> _bins = new();
        private readonly System.Collections.Generic.List<int>[] _rings;
        private readonly System.Collections.Generic.List<int> _foundSeeds = new();
        private readonly System.Collections.Generic.List<double> _foundDist = new();
        private readonly int[] _order = new int[4096];

        public Index(LavaSummaryNative owner, int[] cells, int crater, double spacing, int step)
        {
            _owner = owner; _cells = cells; _crater = crater; _spacing = spacing; _step = step;
            _rings = new System.Collections.Generic.List<int>[Math.Max(crater, 1)];
            int width = owner._width;
            for (int s = 0; s < cells.Length; s++)
            {
                int cell = cells[s];
                if (cell / width < crater)
                {
                    int ring = cell / width;
                    (_rings[ring] ??= new()).Add(s);
                }
                else
                {
                    long key = Key((long)Math.Floor(owner._x[cell] / spacing), (long)Math.Floor(owner._z[cell] / spacing));
                    if (!_bins.TryGetValue(key, out var bin)) _bins[key] = bin = new();
                    bin.Add(s);
                }
            }
        }

        private static long Key(long bx, long bz) => (bx << 32) ^ (bz & 0xffffffffL);

        /// <summary>The stencil of cell [param i]: as LavaSummary._nearest / _nearest_in_crater, then the weights.</summary>
        public void Find(int i)
        {
            var o = _owner;
            int width = o._width;
            _foundSeeds.Clear();
            _foundDist.Clear();
            bool inCrater = i / width < _crater;
            if (inCrater)
            {
                int ring = i / width;
                for (int reach = 1; reach <= _crater; reach++)
                {
                    _foundSeeds.Clear();
                    _foundDist.Clear();
                    for (int z = Math.Max(0, ring - reach); z < Math.Min(_crater, ring + reach + 1); z++)
                    {
                        var list = _rings[z];
                        if (list == null) continue;
                        foreach (int s in list) { _foundSeeds.Add(s); _foundDist.Add(CraterD2(i, _cells[s], width, _step)); }
                    }
                    if (_foundSeeds.Count >= Nearest) break;
                }
            }
            else
            {
                double px = o._x[i], pz = o._z[i];
                long hx = (long)Math.Floor(px / _spacing), hz = (long)Math.Floor(pz / _spacing);
                bool settled = false;
                for (int reach = 1; reach < 64; reach++)
                {
                    _foundSeeds.Clear();
                    _foundDist.Clear();
                    for (int dx = -reach; dx <= reach; dx++)
                        for (int dz = -reach; dz <= reach; dz++)
                        {
                            if (!_bins.TryGetValue(Key(hx + dx, hz + dz), out var bin)) continue;
                            foreach (int s in bin)
                            {
                                int c = _cells[s];
                                double ex = px - o._x[c], ez = pz - o._z[c];
                                _foundSeeds.Add(s);
                                _foundDist.Add(ex * ex + ez * ez);
                            }
                        }
                    if (_foundSeeds.Count >= Nearest || (_foundSeeds.Count > 0 && reach >= 8))
                    {
                        if (settled) break;
                        settled = true;
                    }
                }
            }
            // The NEAREST closest, nearest first (ties: the order they were found).
            int found = Math.Min(_foundSeeds.Count, _order.Length);
            for (int k = 0; k < found; k++) _order[k] = k;
            Array.Sort(_order, 0, found, new ByDistance(_foundDist));
            int baseAt = i * Nearest;
            double total = 0.0;
            for (int k = 0; k < Nearest; k++)
            {
                if (k >= found) { o._near[baseAt + k] = -1; continue; }
                int s = _foundSeeds[_order[k]];
                double w = inCrater ? 1.0 / (CraterD2(i, _cells[s], width, _step) + 0.05)
                    : 1.0 / (_foundDist[_order[k]] + _spacing * _spacing * 0.05);
                o._near[baseAt + k] = s;
                o._weight[baseAt + k] = w;
                total += w;
            }
            o._total[i] = total;
            o._found[i] = true;
        }

        private static double CraterD2(int i, int j, int width, int step)
        {
            int steps = Math.Abs(i % width - j % width);
            double sectors = Math.Min(steps, width - steps) / (double)step;
            double rings = i / width - j / width;
            return sectors * sectors + rings * rings;
        }

        private sealed class ByDistance : System.Collections.Generic.IComparer<int>
        {
            private readonly System.Collections.Generic.List<double> _d;
            public ByDistance(System.Collections.Generic.List<double> d) { _d = d; }
            public int Compare(int a, int b)
            {
                int c = _d[a].CompareTo(_d[b]);
                return c != 0 ? c : a.CompareTo(b);
            }
        }
    }
}
