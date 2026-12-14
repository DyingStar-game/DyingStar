using System;
using Godot;

/// <summary>
/// A patch of a body's dune fields as a height above the local ground, in a tangent plane (x east, y north,
/// metres from the patch's centre): the shape a fine mesh laid over the 25 m terrain reads — the two members of
/// the Dying Mountain fine mesh's source (IDmHeight: Reach, Height(x, y, spacing)), so the dunes plug into that
/// mesh as one more relief, with the same worker, the same seam and the same server collision.
///
/// Height is DuneFieldNative.Fine at the plane point's direction: the SAME surface as the terrain's own dune
/// relief, read between its vertices — the fine mesh passes through the terrain's vertices. Pure arithmetic on
/// doubles, a function of (x, y) alone: the client's mesh and a server's collision built from it are equal.
///
/// The masks of the export tiles the patch covers must be registered first (PlanetData.prepare_dune_patch); a
/// point whose tile has none reads 0.
/// </summary>
public partial class DuneFineHeightNative : RefCounted, IDmHeight
{
    private DuneFieldNative _field;
    private double _cx, _cy = 1.0, _cz, _ex = 1.0, _ey, _ez, _nx, _ny, _nz;
    private double _reach = 1.0;

    /// <summary>field: the body's dune field. centre: unit direction of the patch's centre. reach: how far (m)
    /// from it the patch is read.</summary>
    public void Configure(DuneFieldNative field, Vector3 centre, double reach)
    {
        _field = field;
        _reach = reach;
        _cx = centre.X; _cy = centre.Y; _cz = centre.Z;
        // East = normalise(Y × c), north = c × east: the frame of DmVolcanNative.
        double l = Math.Sqrt(_cz * _cz + _cx * _cx);
        if (l < 1e-12) { _ex = 1.0; _ey = 0.0; _ez = 0.0; }
        else { _ex = _cz / l; _ey = 0.0; _ez = -_cx / l; }
        _nx = _cy * _ez - _cz * _ey; _ny = _cz * _ex - _cx * _ez; _nz = _cx * _ey - _cy * _ex;
    }

    /// <summary>Distance (m) from the centre the patch is read to.</summary>
    public double Reach => _reach;

    /// <summary>East and north unit vectors of the patch's plane (planet frame).</summary>
    public Vector3 East() => new(_ex, _ey, _ez);
    public Vector3 North() => new(_nx, _ny, _nz);

    /// <summary>Unit direction of plane point (x east, y north), as PlanetData.dune_plane_dir.</summary>
    public Vector3 Dir(double x, double y)
    {
        PlaneDir(x, y, out double dx, out double dy, out double dz);
        return new Vector3(dx, dy, dz);
    }

    /// <summary>Dune height (m) over the ground at plane point (x, y) for a mesh of pitch <c>spacing</c>.</summary>
    public double Height(double x, double y, double spacing)
    {
        PlaneDir(x, y, out double dx, out double dy, out double dz);
        double h = _field.FineD(dx, dy, dz, spacing);
        return double.IsNaN(h) ? 0.0 : h;
    }

    private void PlaneDir(double x, double y, out double dx, out double dy, out double dz)
    {
        double r = _field.Radius;
        dx = _cx + (_ex * x + _nx * y) / r;
        dy = _cy + (_ey * x + _ny * y) / r;
        dz = _cz + (_ez * x + _nz * y) / r;
        double l = Math.Sqrt(dx * dx + dy * dy + dz * dz);
        dx = dx / l; dy = dy / l; dz = dz / l;
    }

    // Blend only the first metre into bare ground. A mountain apron would bury small dunes.
    private const double DuneFootM = 1.0;

    /// <summary>Build a dune tile using the shared terrain grid and collision geometry.</summary>
    public Godot.Collections.Array BuildTile(double radius, double x0, double y0, int cells, double pitch,
                                             double[] ground, int groundN, double gx0, double gy0, double groundPitch,
                                             Vector3 origin, double sink, double skirt)
        => DmFineMesh.BuildTile(this, _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz, radius, x0, y0, cells, pitch,
                                ground, groundN, gx0, gy0, groundPitch, origin.X, origin.Y, origin.Z, sink, skirt, DuneFootM);
}
