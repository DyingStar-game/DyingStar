using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The marshes of a body (MarshCore holds the rules) as the rivers' bridge tells them: whoever asks for a river finds a marsh too, as a
/// river whose slope is under 0. Its water is drawn with the rivers' (river_water.gdshader: clear, over pale sand).
/// </summary>
public partial class RiverNetNative
{
    /// <summary>What Bank says of a marsh's shores: the layers that ask for as much (NovaSchema "bank_coarse" over 1) are its own.</summary>
    private const double MarshBank = 2.0, LakeBank = 3.0;
    /// <summary>What the slope of the river that stands for a marsh, or for a lake, is.</summary>
    private const double MarshSlope = -1.0, LakeSlope = -2.0;
    /// <summary>The numbers of the marshes among the stretches of river.</summary>
    private const int MarshIds = 1 << 29;
    /// <summary>What stands for a half width in a marsh, where each channel has its own (m); and how wide it is for the look from afar.</summary>
    private const double MarshHalfM = 6.0, MarshWideM = 20.0;
    private MarshCore _marshes;

    /// <summary>Opens a marshes file (MarshCore), after Load. False when it is not one.</summary>
    public bool LoadMarshes(string path)
    {
        try { _marshes = new MarshCore(FileAccess.GetFileAsString(path), _core.Radius); }
        catch (Exception e) { GD.PushWarning($"[marshes] {path}: {e.Message}"); }
        return _marshes != null;
    }

    /// <summary>Opens the file of the body's small lakes (LakeFile), after LoadMarshes. False when it is not one.</summary>
    public bool LoadLakes(string path)
    {
        try
        {
            var lakes = new LakeFile(FileAccess.GetFileAsBytes(path));
            _marshes ??= new MarshCore("[]", _core.Radius);
            _marshes.Add(lakes);
            return true;
        }
        catch (Exception e) { GD.PushWarning($"[lakes] {path}: {e.Message}"); }
        return false;
    }

    public int MarshCount() => _marshes?.Count ?? 0;
    internal IMarshFloor MarshFloor => _marshes;
    private string MarshSignature => _marshes == null ? "" : "_m" + _marshes.Signature;

    /// <summary>Does the ball of [param radiusM] metres round [param dir] hold any of a marsh's shores?</summary>
    public bool Shores(Vector3 dir, double radiusM) => _marshes != null && _marshes.Shores(dir.X, dir.Y, dir.Z, radiusM);

    /// <summary>The same of the marshes alone, without the lakes: what must be drawn finer than a river's bank.</summary>
    public bool Channels(Vector3 dir, double radiusM) => _marshes != null && _marshes.Channels(dir.X, dir.Y, dir.Z, radiusM);

    /// <summary>The ground (m) a massif's mesh stands on, where the body's is [param h].</summary>
    public double UnderRock(Vector3 dir, double h) => _marshes == null ? h : _marshes.UnderRock(dir.X, dir.Y, dir.Z, h);

    /// <summary>[the way down to a marsh's water (unit, planet frame) x, y, z, how far its edge is (m), the water's level (m)], empty off any.</summary>
    public double[] Downhill(Vector3 dir)
    {
        if (_marshes == null || !_marshes.Downhill(dir.X, dir.Y, dir.Z, out double x, out double y, out double z, out double edge)) return Array.Empty<double>();
        return new[] { x, y, z, edge, _marshes.Ask(dir.X, dir.Y, dir.Z).At.Level };
    }

    /// <summary>[where an object [param inland] metres from a marsh's water stands (unit) x, y, z, its distance from the body's centre (m), the way it
    /// faces, to the water (unit) x, y, z], from a direction near it; empty where there is no such shore (MarshCore.Stand). 0: where it is, on the marsh's
    /// own ground, the same however fine the ground is drawn; under 0: where it is, afloat.</summary>
    public double[] Stand(Vector3 dir, double inland) =>
        Stand(ref dir, inland, out double r, out Vector3 way) ? new double[] { dir.X, dir.Y, dir.Z, r, way.X, way.Y, way.Z } : Array.Empty<double>();

    internal bool Stand(ref Vector3 dir, double inland, out double r, out Vector3 way)
    {
        double x = dir.X, y = dir.Y, z = dir.Z, wx = 0.0, wy = 0.0, wz = 0.0, h = 0.0;
        bool found = _marshes != null && _marshes.Stand(ref x, ref y, ref z, inland, out wx, out wy, out wz, out h);
        r = _core.Radius + h; way = new Vector3(wx, wy, wz);
        if (found) dir = new Vector3(x, y, z);
        return found;
    }

    /// <summary>RiverCore.At, a marsh's water when it is the nearer one.</summary>
    private RiverCore.Spot SpotAt(double x, double y, double z)
    {
        var s = _core.At(x, y, z);
        if (_marshes == null) return s;
        var m = _marshes.Ask(x, y, z);
        if (m.At == null || (s.Found && s.Presence > 0.1 && s.Edge < m.Edge)) return s;
        return new RiverCore.Spot { Found = true, Edge = m.Edge, HalfWidth = MarshHalfM, Level = m.At.Level, Depth = m.Depth, Presence = 1.0, Slope = m.At.Lake > 0.0 ? LakeSlope : MarshSlope, Fx = m.Fx, Fy = m.Fy, Fz = m.Fz, Id = -1 };
    }

    private double ShoreAt(double x, double y, double z, in RiverCore.Spot s) => s.Slope < 0.0 ? s.Edge : _core.Shore(x, y, z, s);

    private static double Speed(in RiverCore.Spot s) => s.Slope <= LakeSlope ? MarshCore.LakeFlowMps : s.Slope < 0.0 ? MarshCore.FlowMps : RiverCore.Speed(s.HalfWidth, s.Depth, s.Slope);

    private void NearMarshes(double px, double py, double pz, double metres, double minHalfWidth, List<int> ids, List<double> v)
    {
        if (_marshes == null || minHalfWidth > MarshWideM) return;
        foreach (int i in _marshes.Within(px, py, pz, metres))
        {
            var m = _marshes.Of(i); double r = _core.Radius, x = m.Cx * r, y = m.Cy * r, z = m.Cz * r;
            double d = Math.Sqrt((x - px) * (x - px) + (y - py) * (y - py) + (z - pz) * (z - pz)) - m.Water;
            ids.Add(MarshIds + i); v.Add(Math.Max(d, 0.0)); v.Add(MarshWideM); v.Add(x); v.Add(y); v.Add(z);
        }
    }

    /// <summary>The water of a marsh, laid out as Water: one level sheet, only where there is water and a little under its shores.</summary>
    private Godot.Collections.Array MarshWater(MarshCore.Marsh m, Vector3 centre, double cell)
    {
        const double Under = 2.5;                                     // how far the sheet goes into the land, that cuts it (m)
        int n = (int)Math.Ceiling(2.0 * (m.Water + 6.0) / cell) + 1; double r = _core.Radius, half = 0.5 * (n - 1) * cell;
        var spots = new MarshCore.Spot[n * n]; var of = new int[n * n];
        System.Threading.Tasks.Parallel.For(0, n, new System.Threading.Tasks.ParallelOptions { MaxDegreeOfParallelism = 3 }, j =>
        {
            for (int i = 0; i < n; i++)
            {
                Place(i, j, out double x, out double y, out double z);
                spots[j * n + i] = _marshes.Ask(x, y, z);
            }
        });
        void Place(int i, int j, out double x, out double y, out double z)
        {
            double u = (i * cell - half) / r, v = (j * cell - half) / r;
            x = m.Cx + m.Ex * u + m.Nx * v; y = m.Cy + m.Ey * u + m.Ny * v; z = m.Cz + m.Ez * u + m.Nz * v;
            double l = Math.Sqrt(x * x + y * y + z * z); x /= l; y /= l; z /= l;
        }
        var pos = new List<Vector3>(); var nor = new List<Vector3>(); var uv = new List<Vector2>(); var uv2 = new List<Vector2>(); var c0 = new List<float>(); var c1 = new List<float>(); var idx = new List<int>();
        int Vertex(int i, int j)
        {
            int k = j * n + i;
            if (of[k] > 0) return of[k] - 1;
            Place(i, j, out double x, out double y, out double z);
            var s = spots[k]; double h = r + m.Level, v = s.Edge > 0.0 ? 0.0 : m.Flow * Math.Min(-s.Edge / 3.0, 1.0);
            pos.Add(new Vector3(x * h - centre.X, y * h - centre.Y, z * h - centre.Z)); nor.Add(new Vector3(x, y, z));
            uv.Add(new Vector2(Math.Clamp(1.0 + s.Edge / MarshHalfM, 0.0, 2.0), 0.0)); uv2.Add(new Vector2(s.Depth, MarshHalfM));
            c0.Add((float)(s.Fx * v)); c0.Add((float)(s.Fy * v)); c0.Add((float)(s.Fz * v)); c0.Add(1.0f);
            c1.Add((float)(m.Lake > 0.0 ? LakeSlope : MarshSlope)); c1.Add((float)m.Flow); c1.Add(0.0f); c1.Add(0.0f);
            of[k] = pos.Count;
            return pos.Count - 1;
        }
        for (int j = 0; j + 1 < n; j++)
            for (int i = 0; i + 1 < n; i++)
            {
                int k = j * n + i;
                if (Math.Min(Math.Min(spots[k].Edge, spots[k + 1].Edge), Math.Min(spots[k + n].Edge, spots[k + n + 1].Edge)) > Under) continue;
                int a = Vertex(i, j), b = Vertex(i + 1, j), c = Vertex(i, j + 1), d = Vertex(i + 1, j + 1);
                idx.Add(a); idx.Add(c); idx.Add(b); idx.Add(b); idx.Add(c); idx.Add(d);
            }
        return Arrays(pos, nor, uv, uv2, c0, c1, idx);
    }
}
