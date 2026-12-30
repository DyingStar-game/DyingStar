using System;

/// <summary>
/// The ground of a dry plain (savanna, steppe): the shallow valleys water carved (DmReliefTile), here broad and calm, there
/// close together, and the low mounds of the kopjes, in small groups: the rocks themselves are Nova's (site "hill"), the ground
/// only lifts them over the grass. A mountain_range zone reads it in place of its noise
/// (MountainZoneNative.SetPlain), so every terrain chunk, its grass, its trees and the server's collision stand on it.
///
/// Worked out in the plane of one point named by the record (dm_lon, dm_lat), the same for all the zones of a region, so
/// that their valleys carry on from one to the next. Same rules as the Dying Mountain reliefs: a function of the point
/// alone, integer-hash noise, + - x /, Floor, Sqrt and DmDet's polynomials.
/// </summary>
internal sealed class DmPlain
{
    private const double CalmSize = 21000.0;     // m between a calm stretch and a hilly one
    private const double BendSize = 38000.0;     // the valleys are bent that slowly, and by that much, so the square never
    private const double Bend = 3200.0;          // comes back the same
    private const double HillCell = 3900.0;      // at most one group of kopjes in each square of that side (m)
    private const double HillReach = 1700.0;     // how far from its first kopje a group may spread, all its mounds in (m)
    private const double Coarsest = 160.0;       // grids wider than that show no mound (m)
    private const double Mound = 0.5;            // the part of a kopje's height that is ground, its rocks standing for the rest
    private const double Apron = 4.5;            // a mound's foot is that many times as wide as it is tall

    private readonly DmReliefTile _tile;
    private readonly double _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz;
    private readonly double _tall, _swell, _hill;
    private readonly long _seed;
    // Along a river the plain lies at its mean level, the one the river's course was drawn on: all flat that near the water,
    // all there that far (m).
    private const double Bank = 150.0, Dry = 2800.0;
    private ICalmWater _water;

    /// <summary>(x, y, z): the region's centre, unit vector. amplitude: height (m) between the valley floors and the backs
    /// where the ground is hilly. hill: height (m) of a large kopje over the grass, 0 for none.</summary>
    public DmPlain(DmReliefTile tile, double x, double y, double z, double amplitude, double hill, long seed)
    {
        double l = Math.Sqrt(x * x + y * y + z * z);
        _cx = x / l; _cy = y / l; _cz = z / l;
        // East and north of the centre; never at a pole, where there is no savanna.
        double e = Math.Sqrt(_cx * _cx + _cz * _cz);
        _ex = _cz / e; _ey = 0; _ez = -_cx / e;
        _nx = _cy * _ez - _cz * _ey; _ny = _cz * _ex - _cx * _ez; _nz = _cx * _ey - _cy * _ex;
        _tile = tile; _tall = amplitude / tile.Top; _swell = Math.Min(1.2, amplitude / 200.0); _hill = hill; _seed = seed;
    }

    /// <summary>The rivers the plain gives way to; null for none. Before the first height is asked.</summary>
    public void Keep(ICalmWater water) => _water = water;

    /// <summary>What is left of the relief there: 0 by a river, 1 far from any.</summary>
    private double Calm(double dx, double dy, double dz)
    {
        if (_water == null) return 1.0;
        double l = Math.Sqrt(dx * dx + dy * dy + dz * dz);
        return _water.CalmD(dx / l, dy / l, dz / l, Bank, Dry);
    }

    /// <summary>Height (m) over the plain's mean level at a direction, for a grid of that spacing.</summary>
    public double At(double dx, double dy, double dz, double radius, double spacing)
    {
        double calm = Calm(dx, dy, dz);
        if (calm <= 0) return 0;
        Place(dx, dy, dz, radius, out double x, out double y);
        double hilly = 0.5 + 0.8 * DmDet.Smooth((MountainNoiseCore.Vnoise(x / CalmSize, y / CalmSize, 0.5, _seed + 3) - 0.3) / 0.4);
        return calm * (hilly * (Valleys(x, y, spacing) + Swells(x, y, spacing)) + Hills(x, y, spacing, out _));
    }

    /// <summary>Where a direction stands on a kopje's mound: 0 off them, up to 1 on its flank, over 1 on its top.</summary>
    public double HillAt(double dx, double dy, double dz, double radius)
    {
        Place(dx, dy, dz, radius, out double x, out double y);
        Hills(x, y, 0, out double place);
        return place > 0 ? place * Calm(dx, dy, dz) : 0;
    }

    /// <summary>Whether a kopje may stand within reach (m) of a direction.</summary>
    public bool HillNear(double dx, double dy, double dz, double radius, double reach)
    {
        if (_hill <= 0) return false;
        Place(dx, dy, dz, radius, out double x, out double y);
        reach += HillReach;
        for (double b = Math.Floor((y - reach) / HillCell); b * HillCell <= y + reach; b++)
            for (double a = Math.Floor((x - reach) / HillCell); a * HillCell <= x + reach; a++)
                if (HasGroup((long)a, (long)b, out double px, out double py)
                    && (x - px) * (x - px) + (y - py) * (y - py) <= reach * reach) return true;
        return false;
    }

    private void Place(double dx, double dy, double dz, double radius, out double x, out double y)
    {
        double k = radius / Math.Sqrt(dx * dx + dy * dy + dz * dz);
        x = k * (dx * _ex + dy * _ey + dz * _ez); y = k * (dx * _nx + dy * _ny + dz * _nz);
    }

    private double Valleys(double x, double y, double spacing)
    {
        double fade = 1 - DmDet.Smooth((spacing - 500.0) / 900.0);
        if (fade <= 0) return 0;
        double u = x + Bend * MountainNoiseCore.Snoise(x / BendSize, y / BendSize, 0.5, _seed + 1);
        double v = y + Bend * MountainNoiseCore.Snoise(x / BendSize, y / BendSize, 0.5, _seed + 2);
        return fade * _tall * (_tile.At(u, v, spacing, out _, out _) - _tile.Zero);
    }

    /// <summary>What someone on foot goes up and down between two valleys: a few metres every few hundred metres.</summary>
    private double Swells(double x, double y, double spacing)
    {
        double wide = 1 - DmDet.Smooth((spacing - 100.0) / 160.0), small = 1 - DmDet.Smooth((spacing - 40.0) / 80.0), h = 0;
        if (wide > 0) h += wide * 8.0 * MountainNoiseCore.Snoise(x / 640.0, y / 640.0, 0.5, _seed + 7);
        if (small > 0) h += small * 3.0 * MountainNoiseCore.Snoise(x / 270.0, y / 270.0, 0.5, _seed + 8);
        return _swell * h;
    }

    private double Hills(double x, double y, double spacing, out double place)
    {
        place = 0;
        if (_hill <= 0 || spacing >= Coarsest) return 0;
        double fx = Math.Floor(x / HillCell), fy = Math.Floor(y / HillCell), best = 0;
        for (int j = -1; j <= 1; j++)
            for (int i = -1; i <= 1; i++)
            {
                long a = (long)fx + i, b = (long)fy + j;
                if (!Within(x, y, a, b) || !HasGroup(a, b, out double px, out double py)) continue;
                double dx = x - px, dy = y - py;
                if (dx * dx + dy * dy <= HillReach * HillReach) Group(a, b, dx, dy, ref best, ref place);
            }
        return best * (1 - DmDet.Smooth((spacing - 60.0) / (Coarsest - 60.0)));
    }

    /// <summary>Whether a group standing in square (a, b) could reach (x, y): the squares too far are not even drawn.</summary>
    private static bool Within(double x, double y, long a, long b)
    {
        double dx = Math.Max(0, Math.Max((a + 0.2) * HillCell - x, x - (a + 0.8) * HillCell));
        double dy = Math.Max(0, Math.Max((b + 0.2) * HillCell - y, y - (b + 0.8) * HillCell));
        return dx * dx + dy * dy <= HillReach * HillReach;
    }

    /// <summary>Whether square (a, b) has its group of kopjes, and where the first stands (m).</summary>
    private bool HasGroup(long a, long b, out double px, out double py)
    {
        px = (a + 0.2 + 0.6 * MountainNoiseCore.Cell(a, b, 1, _seed)) * HillCell;
        py = (b + 0.2 + 0.6 * MountainNoiseCore.Cell(a, b, 2, _seed)) * HillCell;
        // Whole stretches of plain have none, others one group in every square.
        double many = 0.10 + 0.8 * DmDet.Smooth((MountainNoiseCore.Vnoise(px / 17000.0, py / 17000.0, 0.5, _seed + 4) - 0.35) / 0.3);
        return MountainNoiseCore.Cell(a, b, 3, _seed) <= many;
    }

    /// <summary>One large kopje and two to eight more, most of them small, strewn round it.</summary>
    private void Group(long a, long b, double dx, double dy, ref double best, ref double place)
    {
        double wx = double.NaN, wy = 0, uneven = 0;
        int count = 3 + (int)(6.99 * MountainNoiseCore.Cell(a, b, 5, _seed));
        for (int k = 0; k < count; k++)
        {
            double size = MountainNoiseCore.Cell(a, b, 10 + k, _seed);
            size = k == 0 ? 0.55 + 0.45 * size : size * size;
            double top = 20.0 + 62.0 * size, tall = Mound * _hill * (0.45 + 0.55 * size), foot = Apron * tall;
            DmDet.SinCos(6.283185307179586 * MountainNoiseCore.Cell(a, b, 20 + k, _seed), out double s, out double c);
            double away = MountainNoiseCore.Cell(a, b, 30 + k, _seed);
            away = k == 0 ? 0 : 170.0 + 1150.0 * away * away;
            double qx = dx - away * c, qy = dy - away * s, reach = 1.5 * top + foot + 20.0;
            if (qx * qx + qy * qy > reach * reach) continue;
            if (double.IsNaN(wx))
            {
                // Their feet are not round, nor their backs smooth.
                wx = 17.0 * MountainNoiseCore.Snoise((dx + 97.0 * a) / 75.0, dy / 75.0, 0.5, _seed + 5);
                wy = 17.0 * MountainNoiseCore.Snoise((dx + 97.0 * a) / 75.0, dy / 75.0, 0.5, _seed + 6);
                uneven = 1 + 0.25 * MountainNoiseCore.Snoise((dx + 97.0 * a) / 48.0, dy / 48.0, 0.5, _seed + 9);
            }
            qx += wx; qy += wy;
            // Longer than wide, along its own joints.
            DmDet.SinCos(3.141592653589793 * MountainNoiseCore.Cell(a, b, 40 + k, _seed), out double s2, out double c2);
            double longer = 1.0 + 0.45 * MountainNoiseCore.Cell(a, b, 50 + k, _seed);
            double u = (qx * c2 + qy * s2) / longer, v = (qy * c2 - qx * s2) * longer;
            double d = Math.Sqrt(u * u + v * v);
            if (d >= top + foot) continue;
            double t = Math.Min(1.0, (top + foot - d) / foot);
            place = Math.Max(place, d < top ? 2.0 - d / top : t);
            // A foot that starts gently, a flank, then a back that is nearly flat.
            best = Math.Max(best, tall * uneven * (0.88 * DmDet.Smooth(t) + 0.12 * t));
        }
    }
}
