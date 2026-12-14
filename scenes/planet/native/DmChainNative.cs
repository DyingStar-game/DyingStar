using System;
using Godot;

/// <summary>
/// A Dying Mountain mountain chain (DmChainShape) on the planet: a ridge record whose `relief` is
/// "dying_mountain". Its terrain layer adds nothing — the chain is the fine mesh (DmFineMesh) the client
/// draws and the server collides with, built here from one height function. Configure once, then read-only
/// from any thread.
/// </summary>
public partial class DmChainNative : RefCounted
{
    private DmChainShape _shape;
    private double _cx, _cy = 1.0, _cz, _ex = 1.0, _ey, _ez, _nx, _ny, _nz;

    /// <summary>dirs: the ridge line as unit directions (HEALPix.lonlat2vec of its vertices).</summary>
    public void Configure(Vector3[] dirs, double radius, double height, double width, long seed)
        => ConfigureFamily(dirs, radius, height, width, seed, 0);

    // Explicit, per-chain selection. Zero preserves the Vallees test profile.
    public void ConfigureFamily(Vector3[] dirs, double radius, double height, double width, long seed, int family)
    {
        // Centre: the middle of the line's bounding box on the unit sphere.
        double minx = double.MaxValue, maxx = double.MinValue, miny = double.MaxValue, maxy = double.MinValue,
               minz = double.MaxValue, maxz = double.MinValue;
        foreach (var d in dirs)
        {
            minx = Math.Min(minx, d.X); maxx = Math.Max(maxx, d.X); miny = Math.Min(miny, d.Y); maxy = Math.Max(maxy, d.Y);
            minz = Math.Min(minz, d.Z); maxz = Math.Max(maxz, d.Z);
        }
        double mx = 0.5 * (minx + maxx), my = 0.5 * (miny + maxy), mz = 0.5 * (minz + maxz);
        double ml = Math.Sqrt(mx * mx + my * my + mz * mz);
        _cx = mx / ml; _cy = my / ml; _cz = mz / ml;
        double l = Math.Sqrt(_cz * _cz + _cx * _cx);              // east = normalise(Y × c)
        if (l < 1e-12) { _ex = 1.0; _ey = 0.0; _ez = 0.0; }
        else { _ex = _cz / l; _ey = 0.0; _ez = -_cx / l; }
        _nx = _cy * _ez - _cz * _ey; _ny = _cz * _ex - _cx * _ez; _nz = _cx * _ey - _cy * _ex;   // north = c × east
        var line = new double[dirs.Length * 2];
        for (int i = 0; i < dirs.Length; i++)
        {
            double dx = dirs[i].X - _cx, dy = dirs[i].Y - _cy, dz = dirs[i].Z - _cz;
            line[2 * i] = (dx * _ex + dy * _ey + dz * _ez) * radius;
            line[2 * i + 1] = (dx * _nx + dy * _ny + dz * _nz) * radius;
        }
        _shape = new DmChainShape(line, height, width, seed, family);
    }

    public Vector3 Centre() => new(_cx, _cy, _cz);
    public Vector3 East() => new(_ex, _ey, _ez);
    public Vector3 North() => new(_nx, _ny, _nz);
    /// <summary>Radius (m) around the plane's origin that holds the whole chain.</summary>
    public double Extent() => _shape.Reach + Math.Sqrt(_shape.CentreX * _shape.CentreX + _shape.CentreY * _shape.CentreY);
    public bool TouchesTile(double x0, double y0, double size) => _shape.TouchesTile(x0, y0, size);
    /// <summary>Height (m) above the ground at (x east, y north) metres in the chain's plane.</summary>
    public double Height(double x, double y, double spacing) => _shape.Height(x, y, spacing);

    /// <summary>One tile of the fine mesh (DmFineMesh.BuildTile), relative to origin — safe from any thread.</summary>
    public Godot.Collections.Array BuildTile(double radius, double x0, double y0, int cells, double pitch,
                                             double[] ground, int groundN, double gx0, double gy0, double groundPitch,
                                             Vector3 origin, double sink, double skirt)
        => DmFineMesh.BuildTile(_shape, _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz, radius, x0, y0, cells, pitch,
                                ground, groundN, gx0, gy0, groundPitch, origin.X, origin.Y, origin.Z, sink, skirt);
}
