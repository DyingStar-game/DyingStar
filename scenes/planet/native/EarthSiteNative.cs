using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The Earth-like massifs under one chunk (MassifSite.EarthSite) in C#, for NovaLayNative: the zone of a point, the rock there as the
/// massif's mesh draws it, the wall under a wide piece and the fallen rock, the operations written in the SAME order on IEEE
/// doubles. The GDScript stays the reference (test_nova_lay_native.gd). For one laying, on one thread.
/// </summary>
public partial class EarthSiteNative : RefCounted
{
    /// <summary>MassifSite.GROUND_M, SINK_M, FOOT_M; MountainRelief.DM_VOLCANO_CLEAR_M.</summary>
    private const double GroundM = 64.0, SinkM = 16.0, FootM = 15.0, VolcanoClearM = 2500.0;

    /// <summary>Where a point stands (NovaSites.SITES "massif/foot", "massif/slope", "massif/crest").</summary>
    internal enum Place { None, Foot, Slope, Crest }

    private sealed class Zone
    {
        public MountainZoneNative Outline;
        public DmMassifNative Dm;
        public string Key;
        public double Tree, Snow;
    }

    /// <summary>One massif of a tile: its zones there, the plains inside it, and the zone that answers for it (the last one).</summary>
    private sealed class Massif
    {
        public readonly List<Zone> Parts = new(), Holes = new();
        public Zone Named => Parts[^1];
    }

    private sealed class Tile
    {
        public readonly List<Massif> Massifs = new();
        public double[] Volcanoes = Array.Empty<double>();
    }

    private double _radius, _mpd;
    private long _level;
    private Callable _lend, _node;
    private Zone _alone, _here, _found;
    private Vector3 _up;
    private Vector4 _rock;
    private double _shift;
    private readonly Dictionary<long, Tile> _tiles = new();
    private readonly Dictionary<(string, long, long), Vector2> _nodes = new();

    /// <summary>
    /// lend: tile of that level -> its massifs, in the order of its records: [each zone's outline, what shapes it (null for a plain
    /// inside a massif), its massif's key, its tree line and its lasting snow (m), each volcano's direction (x, y, z) and reach (m)].
    /// node: (direction, massif's key) -> its ground's height (m) and the massif's mask there.
    /// </summary>
    public void Begin(double radius, long level, Callable lend, Callable node)
    {
        _radius = radius;
        _mpd = radius * Math.PI / 180.0;
        _level = level;
        _lend = lend;
        _node = node;
    }

    /// <summary>The only massif that reaches the chunk: its envelope is the mask.</summary>
    public void SetAlone(GodotObject outline, GodotObject dm, string key, double tree, double snow)
        => _alone = new Zone { Outline = outline as MountainZoneNative, Dm = dm as DmMassifNative, Key = key, Tree = tree, Snow = snow };

    private Tile Read(long id)
    {
        Godot.Collections.Array said = _lend.Call(id).AsGodotArray();
        Godot.Collections.Array outlines = said[0].AsGodotArray(), shapes = said[1].AsGodotArray();
        string[] keys = said[2].AsStringArray();
        double[] lines = said[3].AsFloat64Array();
        var o = new Tile { Volcanoes = said[4].AsFloat64Array() };
        var named = new Dictionary<string, Massif>();
        for (int i = 0; i < keys.Length; i++)
        {
            var z = new Zone { Outline = outlines[i].AsGodotObject() as MountainZoneNative, Dm = shapes[i].AsGodotObject() as DmMassifNative,
                Key = keys[i], Tree = lines[2 * i], Snow = lines[2 * i + 1] };
            if (z.Dm == null)
                continue;
            if (!named.TryGetValue(z.Key, out Massif m))
            {
                named[z.Key] = m = new Massif();
                o.Massifs.Add(m);
            }
            m.Parts.Add(z);
        }
        for (int i = 0; i < keys.Length; i++)
            if (shapes[i].AsGodotObject() == null && named.TryGetValue(keys[i], out Massif m))
                m.Holes.Add(new Zone { Outline = outlines[i].AsGodotObject() as MountainZoneNative });
        return o;
    }

    /// <summary>EarthSite.zone.</summary>
    internal Place PlaceAt(Vector3 up, double altitude)
    {
        Look(up, altitude);
        if (_here == null)
            return Place.None;
        if (_rock.X <= 0.0)
            return Place.Foot;
        return altitude + _rock.X > _here.Tree ? Place.Crest : Place.Slope;
    }

    /// <summary>EarthSite.surface, at the point asked last (PlaceAt).</summary>
    internal Vector4 Rock => _rock;

    /// <summary>EarthSite.scree.</summary>
    internal double Scree(Vector3 up, double altitude)
    {
        double m = Mask(up);
        double share = _found != null ? _found.Dm.TalusAt(up, _radius, m) : 0.0;
        if (share <= 0.0)
            return 0.0;
        Look(up, altitude);
        double snow = _here.Snow;
        return share * (1.0 - NovaLayNative.Smoothstep(snow - 300.0, snow + 500.0, altitude + _rock.X));
    }

    /// <summary>EarthSite.height.</summary>
    internal double Height(Vector3 up, double pitch)
    {
        double m = Mask(up);
        if (_found == null)
            return 0.0;
        double h = _found.Dm.HeightAt(up, _radius, pitch, m);
        return Math.Max(h - SinkM * (1.0 - NovaLayNative.Smoothstep(0.0, FootM, h)) + _shift, 0.0);
    }

    /// <summary>EarthSite.wall (MountainRelief.dm_massif_wall): false without one.</summary>
    internal bool Wall(Vector3 d, double reach, Vector4 from, out double height, out Vector3 normal, out double gap)
    {
        height = gap = 0.0;
        normal = Vector3.Zero;
        double m = At(d, out Zone zone);
        var here = new Vector3(from.Y, from.Z, from.W);
        Vector3 down = here - d * here.Dot(d);
        if (m <= 0.0 || zone == null || reach <= 0.0 || down.LengthSquared() < 1e-4)
            return false;
        down = down.Normalized();
        Vector3 along = d.Cross(down).Normalized();
        double a = 0.85 * reach * Math.Clamp(here.Dot(d), 0.35, 1.0), b = 0.85 * reach;
        Span<double> hs = stackalloc double[9];
        double mean = 0.0, fall = 0.0, tilt = 0.0;
        for (int i = 0; i < 9; i++)
        {
            double x = i / 3 - 1, y = i % 3 - 1;
            double h = zone.Dm.HeightAt((d + (down * (x * a) + along * (y * b)) / _radius).Normalized(), _radius, 2.0, m);
            hs[i] = h;
            mean += h / 9.0;
            fall += x * h / 6.0;
            tilt += y * h / 6.0;
        }
        normal = (d - down * (fall / a) - along * (tilt / b)).Normalized();
        for (int i = 0; i < 9; i++)
            gap = Math.Max(gap, mean + fall * (double)(i / 3 - 1) + tilt * (double)(i % 3 - 1) - hs[i]);
        gap *= normal.Dot(d);
        height = mean + _shift;
        return true;
    }

    /// <summary>EarthSite._look; altitude: the chunk's own ground at up.</summary>
    private void Look(Vector3 up, double altitude)
    {
        if (up == _up)
            return;
        _up = up;
        Mask(up);
        _here = _found;
        _rock = Vector4.Zero;
        _shift = 0.0;
        if (_here == null)
            return;
        DmMassifNative dm = _here.Dm;
        Vector2 at = dm.PlaneAt(up, _radius) / GroundM;
        double ci = Math.Floor(at.X), cj = Math.Floor(at.Y);
        Vector4 ground = Vector4.Zero, mask = Vector4.Zero;
        for (int i = 0; i < 4; i++)
        {
            Vector2 known = Node(dm, _here.Key, (long)ci + i % 2, (long)cj + i / 2);
            ground[i] = known.X;
            mask[i] = known.Y;
        }
        _rock = dm.DrawnAt(up, _radius, GroundM, ground, mask, SinkM);
        double tx = at.X - ci, ty = at.Y - cj;
        double lo = NovaLayNative.Lerp(ground.X, ground.Y, tx), hi = NovaLayNative.Lerp(ground.Z, ground.W, tx);
        _shift = NovaLayNative.Lerp(lo, hi, ty) - altitude;
        _rock.X += _shift;
    }

    private Vector2 Node(DmMassifNative dm, string key, long i, long j)
    {
        if (_nodes.TryGetValue((key, i, j), out Vector2 known))
            return known;
        Vector3 d = (dm.Centre() + (dm.East() * i + dm.North() * j) * (GroundM / _radius)).Normalized();
        return _nodes[(key, i, j)] = _node.Call(d, key).AsVector2();
    }

    /// <summary>EarthSite._mask, and _found.</summary>
    private double Mask(Vector3 up)
    {
        if (_alone == null)
            return At(up, out _found);
        _found = _alone;
        MountainNoiseCore.ToLonLat(up.X, up.Y, up.Z, out double lon, out double lat);
        double m = _alone.Outline.Envelope(lon, lat, _mpd, -1.0);
        if (m <= 0.0)
            _found = null;
        return m;
    }

    /// <summary>MountainRelief.dm_massif_at, of any massif.</summary>
    private double At(Vector3 d, out Zone winner)
    {
        long id = HealpixNative.Vec2PixNest(_level, d.X, d.Y, d.Z);
        if (!_tiles.TryGetValue(id, out Tile tile))
            _tiles[id] = tile = Read(id);
        winner = null;
        double o = 0.0;
        if (tile.Massifs.Count == 0)
            return o;
        MountainNoiseCore.ToLonLat(d.X, d.Y, d.Z, out double lon, out double lat);
        foreach (Massif massif in tile.Massifs)
        {
            double best = Highest(massif.Parts, lon, lat);
            if (best <= o)
                continue;  // its plains only take from it
            double m = best * (1.0 - Highest(massif.Holes, lon, lat));
            if (m > o)
            {
                o = m;
                winner = massif.Named;
            }
        }
        if (o <= 0.0)
            return 0.0;
        double[] v = tile.Volcanoes;
        for (int i = 0; i + 3 < v.Length; i += 4)
        {
            double far = d.AngleTo(new Vector3(v[i], v[i + 1], v[i + 2])) * _radius, r = v[i + 3];
            if (far < r + VolcanoClearM)
                o *= NovaLayNative.Smoothstep(r, r + VolcanoClearM, far);
        }
        if (o <= 0.0)
            winner = null;
        return o;
    }

    private double Highest(List<Zone> zones, double lon, double lat)
    {
        double o = 0.0;
        foreach (Zone z in zones)
            o = Math.Max(o, z.Outline.Envelope(lon, lat, _mpd, -1.0));
        return o;
    }
}
