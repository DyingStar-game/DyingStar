using System;
using System.Collections.Concurrent;
using Godot;

/// <summary>
/// The canyon lines of the terrain-modifier pack (kind 13, CanyonLines), one
/// CanyonPackSetNative per pack tile, shared read-only by every sampler of the body.
///
/// A line is tiled in pieces, each Douglas-Peucker'd on its own by the exporter: two tiles' pieces of one line may
/// stand up to the level's tolerance apart where they overlap. So a direction is always answered by ONE tile, the one
/// the sampler reads its elevation from (the requested ipix — the canonical tile on a chunk border, see
/// PlanetData.sample_height_boundary): every chunk, every probe and the server get the same ground there.
///
/// The sets are relative: built on a datum of 0, their Offset(dir, 0, pitch) is what the canyon takes off the local
/// ground (≤ 0). A tile not registered yet answers NaN: TileFrameNative.Sample then hands the sample to the GDScript,
/// which builds and registers the tile (PlanetData.pack_canyon_set) and calls the same set — the same double.
/// </summary>
public partial class CanyonTilesNative : RefCounted
{
    /// <summary>Past this many registered tiles the registry starts over: every set is rebuilt identically on
    /// demand, so forgetting one changes no answer.</summary>
    public const int MaxEntries = 20000;

    private long _exportNside = 1;
    private int _exportShift;
    /// <summary>How far past a canyon's rim the crack network is kept off, and over what it comes back (m).</summary>
    private double _crackClearance = 250.0, _crackFade = 150.0;
    private readonly ConcurrentDictionary<long, CanyonPackSetNative> _sets = new();

    /// <summary>Sets the GDScript holds that the registry does not (a tile still streaming, a set built twice by two
    /// threads, a registry starting over): a managed reference keeps each alive HoldMs after its last Hold. A C# script
    /// instance held by a GDScript variable alone has a WEAK GC handle: the collector took it while a chunk task was
    /// still calling it, every call then threw "Handle is not initialized" (Near came back null, "Nonexistent 'bool'
    /// constructor"), and those errors raised from many worker threads at once corrupted the editor's debugger link
    /// (Nova's game view by a canyon, 2026-12-05).</summary>
    private readonly ConcurrentDictionary<ulong, (CanyonPackSetNative Set, long Tick)> _held = new();
    public const long HoldMs = 120000;

    /// <summary>The body's export nside: tiles finer than it read their ancestor at that level (the kind is baked
    /// n1..export_nside).</summary>
    public void Configure(long exportNside, double crackClearanceM, double crackFadeM)
    {
        _crackClearance = crackClearanceM;
        _crackFade = crackFadeM;
        _exportNside = Math.Max(exportNside, 1);
        _exportShift = 0;
        while ((1L << _exportShift) < _exportNside)
            _exportShift++;
    }

    /// <summary>The registry key of the pack tile that answers for elevation tile (ipix, nside): the tile itself
    /// up to the export level, its export-level ancestor below. PlanetData.pack_canyon_key is the same.</summary>
    public long Key(long ipix, long nside)
    {
        long level = nside;
        long ip = ipix;
        while (level > _exportNside)
        {
            level >>= 1;
            ip >>= 2;
        }
        return (level << 32) | ip;
    }

    /// <summary>Registers the set of tile key (null: the tile has no line to carve). The first one stays.</summary>
    public void Put(long key, GodotObject set)
    {
        if (_sets.Count >= MaxEntries)
            Clear();
        if (!_sets.TryAdd(key, set as CanyonPackSetNative))
            Hold(set);
    }

    /// <summary>Keeps [param set] alive (its managed instance) for HoldMs: for a set the GDScript uses that is not (or
    /// no longer) the registered one. Drops those held longer.</summary>
    public void Hold(GodotObject set)
    {
        if (set is not CanyonPackSetNative s)
            return;
        long now = System.Environment.TickCount64;
        _held[s.GetInstanceId()] = (s, now);
        if (_held.Count > 64)
            foreach (var kv in _held)
                if (now - kv.Value.Tick > HoldMs)
                    _held.TryRemove(kv.Key, out _);
    }

    /// <summary>How many sets Hold keeps alive now.</summary>
    public int HeldCount() => _held.Count;

    public bool Has(long key) => _sets.ContainsKey(key);

    /// <summary>The set registered under key (null: none, or a tile without lines; Has tells which).</summary>
    public GodotObject Get(long key) => _sets.TryGetValue(key, out var s) ? s : null;

    /// <summary>The set answering for elevation tile (ipix, nside): false when that tile is not registered yet.</summary>
    public bool TryGetSet(long ipix, long nside, out CanyonPackSetNative set) => _sets.TryGetValue(Key(ipix, nside), out set);

    /// <summary>CanyonPackSetNative.Near of the set registered for elevation tile (ipix, nside), asked here: 1 near, 0
    /// not (or a tile without lines), -1 that tile is not registered yet. One call into this long-lived registry
    /// instead of one into each tile's set from the GDScript: those calls, from Nova's scatter tasks on the worker
    /// threads, threw "Handle is not initialized" in CSharpInstanceBridge.Call (2026-12-05).</summary>
    public int NearOf(long ipix, long nside, Vector3 dir, double reachM)
    {
        if (!_sets.TryGetValue(Key(ipix, nside), out var set))
            return -1;
        return set != null && set.Near(dir, reachM) ? 1 : 0;
    }
    // Keep the managed reference local to the call, including during registry rollover.
    // The usual case needs no foot samples and no arrays across the scripting boundary.
    public double SimpleHeight(long ipix, long nside, Vector3 dir, double h, double spacing)
    {
        if (!_sets.TryGetValue(Key(ipix, nside), out var set)) return double.NaN;
        if (set == null) return h;
        return set.HasCliffs() ? double.NaN : h + set.Offset(dir, h, spacing);
    }

    public Vector3[] FeetAt(long key, Vector3 dir)
    {
        return _sets.TryGetValue(key, out var set) && set != null && set.HasCliffs()
            ? set.CliffFeet(dir) : Array.Empty<Vector3>();
    }

    public double CarveAt(long key, Vector3 dir, double h, double spacing, double[] feet)
    {
        if (!_sets.TryGetValue(key, out var set)) return double.NaN;
        if (set == null) return h;
        if (feet.Length > 0) h += set.CliffOffset(dir, feet, spacing);
        return h + set.Offset(dir, h, spacing);
    }

    public int Count() => _sets.Count;

    /// <summary>Forgets every registered set; each is held a while (Hold): a chunk task may still be calling it.</summary>
    public void Clear()
    {
        foreach (var kv in _sets)
            if (kv.Value != null)
                Hold(kv.Value);
        _sets.Clear();
    }

    /// <summary>What the pack's canyons take off the ground h (≤ 0, m) at unit dir, sampled from elevation tile
    /// (ipix, nside) on a grid of pitch vtxSpacing; NaN when that tile is not registered yet. The ground matters: the
    /// rim is at h and the beds are at absolute altitudes.</summary>
    public double Offset(Vector3 dir, double h, long ipix, long nside, double vtxSpacing)
    {
        if (!_sets.TryGetValue(Key(ipix, nside), out var set))
            return double.NaN;
        return set == null ? 0.0 : set.Offset(dir, h, vtxSpacing);
    }

    /// <summary>How much the crack network is kept off at unit dir by the pack's canyons (0..1, CanyonPackSetNative
    /// CrackMask), answered by the export-level tile holding dir whoever asks (the cracks are drawn on the finest grids
    /// only); NaN when that tile is not registered yet.</summary>
    public double CrackMask(Vector3 dir)
    {
        long ip = HealpixNative.Vec2PixNest(_exportNside, dir.X, dir.Y, dir.Z);
        if (!_sets.TryGetValue((_exportNside << 32) | ip, out var set))
            return double.NaN;
        return MaskOf(set, dir);
    }

    /// <summary>CrackMask over a given set (the GDScript's answer for a tile it has just built): the same constants.</summary>
    public double MaskOf(GodotObject set, Vector3 dir)
    {
        var s = set as CanyonPackSetNative;
        return s == null ? 0.0 : s.CrackMask(dir, _crackClearance, _crackFade);
    }
}
