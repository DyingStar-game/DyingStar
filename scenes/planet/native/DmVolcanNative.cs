using System;
using Godot;

/// <summary>
/// A volcano shaped by Dying Mountain (DmVolcanRelief) evaluated in C# — the
/// arithmetic of dm_volcan_relief.gd in the same order, on IEEE doubles, so a
/// value computed here equals the GDScript one bit for bit
/// (test/unit/test_dm_volcan.gd). Configure once, then read-only from every
/// chunk worker, like MountainVolcanoNative.
///
/// Same rules as MountainNoiseCore: + − × ÷, Floor and Sqrt only in the hot
/// path — no Math.Sin / Cos / Atan2 / Exp / Pow anywhere (DmDet below is
/// polynomial), noise = the mountains' integer-hash value noise. The angle
/// around the vent comes from the coordinates (cos t = u / r, sin t = v / r).
/// </summary>
public partial class DmVolcanNative : RefCounted, IVolcanoNative
{
    private DmVolcanShape _shape;
    private double _cx, _cy = 1.0, _cz, _ex = 1.0, _ey, _ez, _nx, _ny, _nz;
    private double _reach = 1.0, _impurity = 1.0;

    /// <summary>centre: the record's unit cx/cy/cz. recipe: the numbers
    /// VolcanoRelief.dm_recipe resolved (the GDScript twin reads the same).</summary>
    public void Configure(Vector3 centre, Godot.Collections.Dictionary recipe, double impurity)
    {
        _shape = new DmVolcanShape(recipe);
        _impurity = impurity;
        _reach = _shape.Reach;
        _cx = centre.X; _cy = centre.Y; _cz = centre.Z;
        double l = Math.Sqrt(_cz * _cz + _cx * _cx);              // east = normalise(Y × c)
        if (l < 1e-12) { _ex = 1.0; _ey = 0.0; _ez = 0.0; }
        else { _ex = _cz / l; _ey = 0.0; _ez = -_cx / l; }
        _nx = _cy * _ez - _cz * _ey; _ny = _cz * _ex - _cx * _ez; _nz = _cx * _ey - _cy * _ex;   // north = c × east
    }

    public double Offset(Vector3 dir, double radius, double effSpacing) => OffsetD(dir.X, dir.Y, dir.Z, radius, effSpacing);
    public double Core(Vector3 dir, double radius) => CoreD(dir.X, dir.Y, dir.Z, radius);
    public double Mask(Vector3 dir, double radius, double fadeM) => MaskD(dir.X, dir.Y, dir.Z, radius, fadeM);
    /// <summary>Distance (m) past which the volcano adds nothing.</summary>
    public double Reach() => _reach;

    /// <summary>The fine mesh over the terrain (DmFineMesh.Build): per piece [vertices, normals, indices],
    /// relative to centre × (radius + ground at the centre). ground: the ground without the volcano.</summary>
    public Godot.Collections.Array BuildMesh(double radius, double pitch, int pieceCells, double[] ground,
                                             int groundN, double groundPitch, double sink)
        => DmFineMesh.Build(_shape, _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz, radius, pitch, pieceCells,
                            ground, groundN, groundPitch, sink);

    /// <summary>One tile of the fine mesh (DmFineMesh.BuildTile), relative to origin — safe from any thread.</summary>
    public Godot.Collections.Array BuildTile(double radius, double x0, double y0, int cells, double pitch,
                                             double[] ground, int groundN, double gx0, double gy0, double groundPitch,
                                             Vector3 origin, double sink, double skirt)
        => DmFineMesh.BuildTile(_shape, _cx, _cy, _cz, _ex, _ey, _ez, _nx, _ny, _nz, radius, x0, y0, cells, pitch,
                                ground, groundN, gx0, gy0, groundPitch, origin.X, origin.Y, origin.Z, sink, skirt);

    /// <summary>Does the square [x0, x0 + size]² of the volcano's plane touch it?</summary>
    public bool TouchesTile(double x0, double y0, double size)
    {
        double mx = x0 + 0.5 * size, my = y0 + 0.5 * size;
        return Math.Sqrt(mx * mx + my * my) - 0.71 * size <= _reach;
    }

    public Vector3 Centre() => new(_cx, _cy, _cz);

    /// <summary>East and north unit vectors of the volcano's plane (planet frame).</summary>
    public Vector3 East() => new((float)_ex, (float)_ey, (float)_ez);
    public Vector3 North() => new((float)_nx, (float)_ny, (float)_nz);

    public double OffsetD(double x, double y, double z, double radius, double effSpacing)
    {
        if (effSpacing >= 0.5 * _shape.BaseRadius) return 0.0;
        double dx = x - _cx, dy = y - _cy, dz = z - _cz;
        if ((dx * dx + dy * dy + dz * dz) * radius * radius >= _reach * _reach) return 0.0;
        double px = (dx * _ex + dy * _ey + dz * _ez) * radius, py = (dx * _nx + dy * _ny + dz * _nz) * radius;
        // The terrain is only the base under the fine mesh (DmFineMesh), which is the surface drawn and walked
        // on: it lies Sink metres under the relief, back to the ground over the outer tenth of the reach.
        // Where the relief is but a few metres high (its apron) the terrain stays the ground, with its own look,
        // and the fine mesh dips under it instead (DmFineMesh.FootM).
        double h = _shape.Height(px, py, effSpacing);
        return h - Sink() * DmDet.Smooth((h - DmFineMesh.FootM) / 40.0);
    }

    /// <summary>How deep under the relief the terrain layer lies (m): past the deepest ravine a coarse grid misses.</summary>
    public double Sink() => 0.12 * _shape.RimHeight + 20.0;

    public double CoreD(double x, double y, double z, double radius)
    {
        if (_impurity <= 0.0) return 0.0;
        double dx = x - _cx, dy = y - _cy, dz = z - _cz;
        double r = Math.Sqrt(dx * dx + dy * dy + dz * dz) * radius;
        if (r >= _reach) return 0.0;
        if (r < _shape.CraterRadius) return _impurity * 1.4;
        return _impurity * (1.0 - r / _reach);
    }

    public double MaskD(double x, double y, double z, double radius, double fadeM)
    {
        double dx = x - _cx, dy = y - _cy, dz = z - _cz;
        double r = Math.Sqrt(dx * dx + dy * dy + dz * dz) * radius;
        // The ramp lies OUTSIDE the foot (DmVolcanRelief.mask): no crack of the plateau cuts the volcano's edge.
        if (r >= _reach + fadeM) return 0.0;
        return MountainNoiseCore.Smoothstep(0.0, fadeM, _reach + fadeM - r);
    }
}

/// <summary>The volcano in its local plane: x east, y north (m) from the vent; height above the ground (m).
/// Port of Dying Mountain's volcan.py relief().</summary>
internal sealed class DmVolcanShape : IDmHeight
{
    private const int NMax = 120;

    /// <summary>Parameter draws: the mountains' 32-bit hash on a counter.</summary>
    private sealed class Draw
    {
        private readonly long _seed; private long _n;
        public Draw(long seed) { _seed = seed & 0x7FFFFFFFL; }
        public long Next() { long h = MountainNoiseCore.HashI(_n, 7, 11, _seed); _n += 1; return h; }
        public double Uniform(double a, double b) => a + (b - a) * ((double)(Next() >> 8) / 16777216.0);
    }

    /// <summary>Value noise of one period (m), centred; faded out where the grid is too coarse for it.</summary>
    private sealed class Noise
    {
        private const double Gain = 4.4;
        private readonly long _seed; private readonly double _inv, _period;
        public Noise(Draw d, double period) { _seed = d.Next() & 0x7FFFFFFFL; _period = period; _inv = 1.0 / period; }
        public double At(double x, double y, double spacing)
        {
            double w = 1 - DmDet.Smooth((spacing - 0.25 * _period) / (0.25 * _period));
            if (w <= 0) return 0.0;
            return w * Gain * (MountainNoiseCore.Vnoise(x * _inv, y * _inv, 0.5, _seed) - 0.5);
        }
    }

    /// <summary>Harmonics k..2k-1 of the azimuth, read from the point's cos(n t), sin(n t) tables.</summary>
    private sealed class Ring
    {
        private readonly int _k; private readonly double[] _ca, _sa; private readonly double _norm;
        public Ring(Draw d, int k)
        {
            _k = k; _ca = new double[k]; _sa = new double[k]; _norm = 1.0 / Math.Sqrt(k);
            for (int i = 0; i < k; i++)
            {
                double amp = d.Uniform(.55, 1), phi = d.Uniform(-3.14, 3.14);
                DmDet.SinCos(phi, out double s, out double c);
                _ca[i] = amp * c; _sa[i] = amp * s;
            }
        }
        public int Max => 2 * _k - 1;
        public double At(double[] cn, double[] sn, double circ, double spacing)
        {
            double sum = 0;
            for (int i = 0; i < _ca.Length; i++)
            {
                int n = _k + i;
                double lambda = circ / n;
                double w = 1 - DmDet.Smooth((spacing - 0.25 * lambda) / (0.25 * lambda));
                if (w <= 0) break;
                sum += w * (sn[n] * _ca[i] + cn[n] * _sa[i]);
            }
            return sum * _norm;
        }
    }

    private readonly double R, C, H, fond, def, dent, ff, eff, rough, gul, irr, breche, largeur, fe, cr125, sr125;
    private readonly Noise b90, b36, b13, b65, b24, b225, b54, b19, b7, b3;
    private readonly Ring levre3, levre9, bord3, bord7, an3, an10, an30, si12, si25, si57, ra6, ra18, de38;

    public double Reach { get; }
    public double BaseRadius => R;
    public double RimHeight => H;
    public double CraterRadius => C;

    public DmVolcanShape(Godot.Collections.Dictionary p)
    {
        double Get(string k) => p[k].AsDouble();
        R = Get("base_diameter_m") / 2; C = Get("crater_diameter_m") / 2; H = Get("height_m");
        double D = Get("crater_depth_m");
        fond = H - D; def = Get("deformation"); dent = Get("dentelure"); ff = Get("floor_frac");
        eff = Get("effondrement"); rough = Get("roughness"); gul = Get("gullies"); irr = Get("irregularity");
        breche = Get("breche"); largeur = Get("largeur"); fe = Get("flank_exponent");
        Reach = Math.Min(R * (1 + 1.75 * irr + .14) + 60, Get("reach_max_m"));
        DmDet.SinCos(1.25, out sr125, out cr125);
        var d = new Draw((long)Get("seed"));
        b90 = new(d, 90); b36 = new(d, 36); b13 = new(d, 13); b65 = new(d, 65); b24 = new(d, 24);
        levre3 = new(d, 3); levre9 = new(d, 9); bord3 = new(d, 3); bord7 = new(d, 7);
        an3 = new(d, 3); an10 = new(d, 10); an30 = new(d, 30);
        b225 = new(d, 225);
        si12 = new(d, 12); si25 = new(d, 25); si57 = new(d, 57); ra6 = new(d, 6); ra18 = new(d, 18); de38 = new(d, 38);
        b54 = new(d, 54); b19 = new(d, 19); b7 = new(d, 7); b3 = new(d, 3);
    }

    private static void Harmonics(double c1, double s1, double[] cn, double[] sn, int nmax)
    {
        cn[0] = 1; sn[0] = 0;
        for (int n = 1; n <= nmax; n++)
        {
            cn[n] = cn[n - 1] * c1 - sn[n - 1] * s1;
            sn[n] = sn[n - 1] * c1 + cn[n - 1] * s1;
        }
    }

    public double Height(double x, double y, double spacing)
    {
        double r0 = Math.Sqrt(x * x + y * y);
        if (r0 >= Reach) return 0.0;
        double grain = b90.At(x, y, spacing) * 8 + b36.At(x, y, spacing) * 4 + b13.At(x, y, spacing) * 1.8;
        double u = x + grain * def;
        double v = y + (b65.At(x, y, spacing) * 9 + b24.At(x, y, spacing) * 4) * def;
        double rr = Math.Sqrt(u * u + v * v);
        double c1 = rr > 1e-9 ? u / rr : 1, s1 = rr > 1e-9 ? v / rr : 0;
        var cn = new double[NMax]; var sn = new double[NMax];
        Harmonics(c1, s1, cn, sn, an30.Max);
        double circ = 6.283185307179586 * Math.Max(rr, 1);
        double lev = C * (1 + .105 * levre3.At(cn, sn, circ, spacing) + .055 * levre9.At(cn, sn, circ, spacing));
        double bord = R * (1 + irr * bord3.At(cn, sn, circ, spacing) + .05 * bord7.At(cn, sn, circ, spacing));
        double f = DmDet.Clamp01((rr - lev) / Math.Max(bord - lev, 120));
        double gg = rr / lev;
        double q = ((c1 * cr125 - s1 * sr125) - 1) / largeur;
        double rupture = DmDet.Exp(-q * q);
        double anneau = an3.At(cn, sn, circ, spacing) * .093 + an10.At(cn, sn, circ, spacing) * .049 + an30.At(cn, sn, circ, spacing) * .024;
        double bord_h = H * (1 + anneau * dent) - breche * rupture;
        double profil = DmDet.Pow(1 - f, fe);
        double delta = .17 * f + .08 * b225.At(x, y, spacing) * f;
        DmDet.SinCos(delta, out double sd, out double cd);
        Harmonics(c1 * cd - s1 * sd, s1 * cd + c1 * sd, cn, sn, si57.Max);
        double sillons = Math.Abs(si12.At(cn, sn, circ, spacing) + .42 * si25.At(cn, sn, circ, spacing) + .17 * si57.At(cn, sn, circ, spacing));
        double flanc = bord_h * profil;
        DmDet.SinCos(f * Math.PI, out double sfp, out _);
        flanc += H * gul * DmDet.Pow(Math.Max(sfp, 0), .86) * (.19 * ra6.At(cn, sn, circ, spacing) + .087 * ra18.At(cn, sn, circ, spacing) - .23 * DmDet.Exp(-sillons * 3.8));
        flanc += DmDet.Smooth(f * 7) * DmDet.Smooth((1 - f) * 3) * H * .022 * dent * de38.At(cn, sn, circ, spacing);
        double talus = H * .26 * DmDet.Pow(Math.Max(0, 1 - f), .85);
        if (talus > flanc) flanc = talus;
        double j = DmDet.Clamp01((gg - ff) / (1 - ff));
        DmDet.SinCos(Math.PI * j, out double sj, out double cj);
        double s2 = 2 * sj * cj, s6j = 3 * s2 - 4 * s2 * s2 * s2;           // sin(6 pi j) from sin(2 pi j)
        double paroi = .45 * j + .55 * DmDet.Smooth(j) + .035 * s6j * sj;
        double h = gg < 1 ? fond + paroi * (bord_h - fond) : flanc;
        if (eff > 0)
        {
            double versant = DmDet.Smooth((gg - .3) / .7) * rupture;
            h -= eff * versant * Math.Max(0, h - fond * DmDet.Pow(1 - f, 1.6));
        }
        h += DmDet.Smooth(h / 90) * DmDet.Smooth(j * 2) * rough * (b54.At(x, y, spacing) * 15 + b19.At(x, y, spacing) * 8 + b7.At(x, y, spacing) * 4 + b3.At(x, y, spacing) * 1.6);
        return h * DmDet.Smooth((Reach - r0) / (.08 * R));
    }
}
