using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The pad part of GradeBed.apply in C#: PadBed.apply on the pads of a point's cell (PadBed.cells_of),
/// notches included, in the SAME order of operations on IEEE doubles as the GDScript, so a levelled
/// height is bit-identical (test/unit/test_pad_bed_native.gd).
///
/// Why: a village chunk refines ~400 cells, ~24 000 sub-vertices, and the pad rule over the ~20-40 pads
/// of a cell was ~90 µs of GDScript each -- 2-2.7 s of a 7-9 s chunk in a 114-pad village (2026-11-29).
/// Built once per chunk context (GradeBed.make_ctx), read-only afterwards, so any thread may read it.
///
/// What the GDScript works out with the engine's own functions is copied here as the engine writes
/// it (core/math/math_funcs.h, core/typedefs.h): wrapf, is_equal_approx, smoothstep, lerp, MAX / MIN
/// as C ternaries (Math.Max and Math.Min differ on signed zeros). The pads' trigonometry (their frames),
/// their talus caps and their uuid ranks come from the GDScript (PadBed.frames, talus_cap, String
/// order), never recomputed here.
/// </summary>
public partial class PadBedNative : RefCounted
{
    private const double CmpEpsilon = 0.00001;

    private double _mPerDeg, _cellM, _spread, _slope, _fadeM;

    private sealed class Pad
    {
        public double Lon, Lat, LatScale, Cos, Sin, Hx, Hy, Z, Apron, Cap;
        public int Rank;
        public bool Notch;
    }

    private readonly List<Pad> _pads = new();
    private readonly Dictionary<long, int[]> _cells = new();

    /// <summary>The planet's metres per degree, PadBed.CELL_M, and PadSettings' TALUS_SPREAD,
    /// TALUS_SLOPE and NEIGHBOUR_FADE_M.</summary>
    public void Configure(double mPerDeg, double cellM, double spread, double slope, double fadeM)
    {
        _mPerDeg = mPerDeg;
        _cellM = cellM;
        _spread = spread;
        _slope = slope;
        _fadeM = fadeM;
    }

    /// <summary>One pad: its PadBed.frames entry (lon, lat, lat scale, cos yaw, sin yaw, hx, hy), its z,
    /// apron_m and talus_cap, its rank in uuid order (equal uuids, equal ranks), and whether it is a
    /// notch. Returns its index.</summary>
    public int AddPad(double[] frame, double z, double apron, double cap, int rank, bool notch)
    {
        _pads.Add(new Pad
        {
            Lon = frame[0], Lat = frame[1], LatScale = frame[2], Cos = frame[3], Sin = frame[4],
            Hx = frame[5], Hy = frame[6], Z = z, Apron = apron, Cap = cap, Rank = rank, Notch = notch,
        });
        return _pads.Count - 1;
    }

    /// <summary>The pads of PadBed cell (cx, cy), as AddPad indices, in the cell list's order.</summary>
    public void AddCell(int cx, int cy, int[] pads)
    {
        _cells[Key(cx, cy)] = pads ?? Array.Empty<int>();
    }

    public int CellCount() => _cells.Count;

    private static long Key(int cx, int cy) => ((long)cx << 32) | (uint)cy;

    /// <summary>GradeBed.apply's pad part at <paramref name="lonlat"/>: PadBed.apply(h, lonlat, the cell's
    /// pads). h untouched where the cell has no pad.</summary>
    public double Apply(double h, Vector2 lonlat)
    {
        double lon = lonlat.X, lat = lonlat.Y;
        // PadBed.cell_of: Vector2i(floori(lon * mpd / CELL_M), floori(lat * mpd / CELL_M)).
        int cx = (int)(long)Math.Floor(lon * _mPerDeg / _cellM);
        int cy = (int)(long)Math.Floor(lat * _mPerDeg / _cellM);
        if (!_cells.TryGetValue(Key(cx, cy), out int[] list) || list.Length == 0)
            return h;
        bool anyNotch = false;
        foreach (int i in list)
        {
            if (_pads[i].Notch) { anyNotch = true; break; }
        }
        if (!anyNotch)
            return ApplyPads(h, lon, lat, list);
        // PadBed._notches_split: pads first, then the notches cut down.
        var only = new List<int>(list.Length);
        var notches = new List<int>();
        foreach (int i in list)
            (_pads[i].Notch ? notches : only).Add(i);
        double outH = ApplyPads(h, lon, lat, only.ToArray());
        foreach (int i in notches)
        {
            if (Sdf(_pads[i], lon, lat) <= 0.0)
                outH = Min(outH, _pads[i].Z);
        }
        return outH;
    }

    // PadBed._apply_pads
    private double ApplyPads(double h, double lon, double lat, int[] list)
    {
        int n = list.Length;
        if (n == 0)
            return h;
        var ds = new double[n];
        for (int k = 0; k < n; k++)
            ds[k] = Sdf(_pads[list[k]], lon, lat);
        double bestD = double.PositiveInfinity;
        int best = -1;
        for (int k = 0; k < n; k++)
        {
            double d = ds[k];
            if (d < bestD - 1e-9)
            {
                bestD = d;
                best = k;
            }
            else if (Math.Abs(d - bestD) <= 1e-9 && best >= 0 && _pads[list[k]].Rank < _pads[list[best]].Rank)
            {
                best = k;
            }
        }
        if (best < 0)
            return h;
        double dMin = bestD;
        double nearH = HeightAt(h, _pads[list[best]], dMin);
        if (n < 2 || dMin <= 0.0)
            return nearH;
        var aprons = new List<int>();
        var blend = new List<int>();
        var fades = new double[n];
        for (int k = 0; k < n; k++)
        {
            Pad p = _pads[list[k]];
            double d = ds[k];
            double apron = p.Apron;
            if (d <= apron)
            {
                aprons.Add(k);
                continue;
            }
            double fade = (apron + p.Cap - d) / _fadeM;
            if (fade > 0.0)
            {
                fades[k] = Min(fade, 1.0);
                blend.Add(k);
            }
        }
        if (aprons.Count > 0)
        {
            if (aprons.Count == 1)
                return _pads[list[aprons[0]]].Z;
            SortByRank(aprons, list);
            double aw = 0.0;
            double awz = 0.0;
            foreach (int k in aprons)
            {
                double d = ds[k];
                double w = (_pads[list[k]].Apron - d) / (d * d);
                aw += w;
                awz += w * _pads[list[k]].Z;
            }
            return aw > 0.0 ? awz / aw : _pads[list[aprons[0]]].Z;
        }
        if (blend.Count == 0)
            return nearH;
        if (blend.Count == 1)
            return HeightAt(h, _pads[list[blend[0]]], ds[blend[0]]);
        SortByRank(blend, list);
        double sw = 0.0;
        double swh = 0.0;
        foreach (int k in blend)
        {
            Pad p = _pads[list[k]];
            double d = ds[k];
            double s = d - p.Apron;
            double w = fades[k] / (s * s);
            sw += w;
            swh += w * HeightAt(h, p, d);
        }
        return swh / sw;
    }

    // The GDScript sorts [uuid, …] entries with x[0] < y[0]: ranks give that order (stable on ties).
    private void SortByRank(List<int> ks, int[] list)
    {
        for (int a = 1; a < ks.Count; a++)
        {
            int v = ks[a];
            int r = _pads[list[v]].Rank;
            int b = a - 1;
            while (b >= 0 && _pads[list[ks[b]]].Rank > r)
            {
                ks[b + 1] = ks[b];
                b--;
            }
            ks[b + 1] = v;
        }
    }

    // PadBed.height_at
    private double HeightAt(double h, Pad p, double d)
    {
        double z = p.Z;
        double apron = p.Apron;
        if (d <= apron)
            return z;
        double talus = Min(_spread * Math.Abs(h - z) / _slope, p.Cap);
        if (talus <= 1e-6 || d >= apron + talus)
            return h;
        return Lerp(z, h, Smoothstep(0.0, 1.0, (d - apron) / talus));
    }

    // PadBed.nearest_d / _distances: sdf_m from the pad's frame.
    private double Sdf(Pad p, double lon, double lat)
    {
        double e = Wrapf(lon - p.Lon, -180.0, 180.0) * p.LatScale * _mPerDeg;
        double nn = (lat - p.Lat) * _mPerDeg;
        double c = p.Cos;
        double s = p.Sin;
        double px = e * c + nn * s;
        double py = -e * s + nn * c;
        double qx = Math.Abs(px) - p.Hx;
        double qy = Math.Abs(py) - p.Hy;
        double mx = Max(qx, 0.0);
        double my = Max(qy, 0.0);
        return Math.Sqrt(mx * mx + my * my) + Min(Max(qx, qy), 0.0);
    }

    // core/typedefs.h MAX / MIN.
    private static double Max(double a, double b) => a > b ? a : b;
    private static double Min(double a, double b) => a < b ? a : b;

    // core/math/math_funcs.h
    private static bool IsEqualApprox(double a, double b)
    {
        if (a == b)
            return true;
        double tolerance = CmpEpsilon * Math.Abs(a);
        if (tolerance < CmpEpsilon)
            tolerance = CmpEpsilon;
        return Math.Abs(a - b) < tolerance;
    }

    private static double Wrapf(double value, double min, double max)
    {
        double range = max - min;
        if (Math.Abs(range) < CmpEpsilon)
            return min;
        double result = value - (range * Math.Floor((value - min) / range));
        if (IsEqualApprox(result, max))
            return min;
        return result;
    }

    private static double Smoothstep(double from, double to, double x)
    {
        if (IsEqualApprox(from, to))
        {
            if (from <= to)
                return x <= from ? 0.0 : 1.0;
            return x <= to ? 1.0 : 0.0;
        }
        double s = (x - from) / (to - from);
        s = s < 0.0 ? 0.0 : (s > 1.0 ? 1.0 : s);
        return s * s * (3.0 - 2.0 * s);
    }

    private static double Lerp(double from, double to, double weight) => from + (to - from) * weight;
}
