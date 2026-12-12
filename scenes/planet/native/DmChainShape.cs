using System;

// Pure C# (no Godot type): shared by the game and by the Dying Mountain bench (runtime\dying_mountain_v3).

/// <summary>
/// A Dying Mountain mountain chain: a rocky crest that follows a ridge line for kilometres, with its
/// summits, passes and side spurs, its inclined rock beds and its scree apron — the Dying Mountain
/// "echine" study (echine.py) rewritten point by point, so it can be evaluated anywhere along a line
/// tens of kilometres long. Height above the local ground at (x east, y north) metres in the chain's
/// plane.
///
/// Same rules as MountainNoiseCore / DmVolcanShape: integer-hash noise, + − × ÷, Floor and Sqrt in
/// the hot path, DmDet's polynomials for sine and exp; nothing depends on a neighbour, so the client's
/// mesh, the server's collision and every thread get the same value.
/// </summary>
internal sealed class DmChainShape : IDmHeight
{
    // Section of a spine across its width, at r = distance / width (echine.py "profil").
    private static readonly double[] SectionR = { 0, .10, .33, .55, .81, 1, 1.28 };
    private static readonly double[] SectionH = { 1, .96, .82, .67, .36, .16, 0 };

    private readonly double[] _px, _py, _s;      // the ridge line and its curvilinear abscissa (m)
    private double[] _bx0, _by0, _bx1, _by1;     // each segment's box, grown by the reach: the cheap reject
    private readonly double _len, _height, _spine, _spurLen, _spurStep, _reachSide, _width;
    // The sample can move 131.3 m on each axis before the distance test.
    private const double WarpRadius = 186.0;
    private readonly long _seed;
    private readonly double _cx, _cy, _radius;

    /// <summary>Half-width (m) of the band around the line the chain can raise.</summary>
    public double ReachSide => _reachSide;
    /// <summary>Radius (m) around Centre that holds the whole chain.</summary>
    public double Reach => _radius;
    public double CentreX => _cx;
    public double CentreY => _cy;

    /// <summary>line: x0, y0, x1, y1… (m) in the chain's plane. height: mean crest height (m). width: full
    /// width of the chain at its foot (m), the ridge record's width_m.</summary>
    private readonly int _family;
    private readonly record struct Spur(double Start, double Length, double Lean,
        double J1, double J2, double J4, double Summit, double Inv, double Run);
    private readonly Spur[] _spurs;
    public DmChainShape(double[] line, double height, double width, long seed, int family = 0)
    {
        int n = line.Length / 2;
        _px = new double[n]; _py = new double[n]; _s = new double[n];
        double minx = double.MaxValue, maxx = double.MinValue, miny = double.MaxValue, maxy = double.MinValue;
        for (int i = 0; i < n; i++)
        {
            _px[i] = line[2 * i]; _py[i] = line[2 * i + 1];
            if (i > 0)
            {
                double dx = _px[i] - _px[i - 1], dy = _py[i] - _py[i - 1];
                _s[i] = _s[i - 1] + Math.Sqrt(dx * dx + dy * dy);
            }
            minx = Math.Min(minx, _px[i]); maxx = Math.Max(maxx, _px[i]);
            miny = Math.Min(miny, _py[i]); maxy = Math.Max(maxy, _py[i]);
        }
        _len = _s[n - 1];
        _family = family;
        _height = height;
        _seed = seed & 0x7FFFFFFFL;
        _spine = 0.234 * width;             // the main spine's own width (echine "largeur")
        _spurLen = 0.565 * width;           // how far a spur runs from the crest
        _spurStep = 0.52 * width;          // one spur a side every step
        if (!double.IsFinite(_spurStep) || _spurStep <= 0 || !double.IsFinite(_len) || _len / _spurStep > 65536)
            throw new ArgumentOutOfRangeException(nameof(width));
        // Immutable after configuration. No per-vertex hashing or crest evaluation for fixed spurs.
        _spurs = new Spur[2 * (1 + (int)Math.Floor(_len / _spurStep))];
        for (int id = 0; id < _spurs.Length; ++id)
        {
            double a = MountainNoiseCore.Cell(id, 3, 5, _seed), b = MountainNoiseCore.Cell(id, 11, 5, _seed);
            double c = MountainNoiseCore.Cell(id, 17, 5, _seed), d = MountainNoiseCore.Cell(id, 23, 5, _seed);
            double start = (id / 2 + .15 + .7 * a) * _spurStep;
            double length = _spurLen * (.45 + .75 * b), lean = (.25 + .5 * c) * (d < .5 ? 1 : -1);
            double norm = Math.Sqrt(1 + lean * lean);
            _spurs[id] = new Spur(start, length, lean, a, b, d, Crest(start), 1 / norm, length * norm);
        }
        // Spurs, apron and the warp — inside the band the exporter tiles the record over (width + its slack).
        // The piedmont (foothills and scree fans, 12/12) runs out to 0.86 of the width: still inside the band the
        // exporter tiles a ridge over (width (1 + |asymmetry|) + warp + slack), with the 130 m fade and the warp.
        _width = width;
        _reachSide = 0.86 * width;
        _cx = 0.5 * (minx + maxx); _cy = 0.5 * (miny + maxy);
        double hx = 0.5 * (maxx - minx) + _reachSide, hy = 0.5 * (maxy - miny) + _reachSide;
        _radius = Math.Sqrt(hx * hx + hy * hy) + 130.0 + WarpRadius;
        // reach, its fade, the warp (82 + 32 + 11 + 4.8 + 1.5 m) and the soft-nearest band (Height: up to ~700 m) —
        // a segment must not drop out of the blend at its box's edge.
        double grow = _reachSide + 130.0 + 140.0 + 120.0 + 0.12 * (_reachSide + 130.0);
        _bx0 = new double[n - 1]; _by0 = new double[n - 1]; _bx1 = new double[n - 1]; _by1 = new double[n - 1];
        for (int i = 0; i < n - 1; i++)
        {
            _bx0[i] = Math.Min(_px[i], _px[i + 1]) - grow; _bx1[i] = Math.Max(_px[i], _px[i + 1]) + grow;
            _by0[i] = Math.Min(_py[i], _py[i + 1]) - grow; _by1[i] = Math.Max(_py[i], _py[i + 1]) + grow;
        }
    }

    /// <summary>Does the square [x0, x0 + size]² of the chain's plane come within reach of the line?</summary>
    public bool TouchesTile(double x0, double y0, double size)
    {
        double mx = x0 + 0.5 * size, my = y0 + 0.5 * size, lim = _reachSide + 130.0 + WarpRadius + 0.71 * size;
        double best = double.MaxValue;
        for (int i = 0; i < _px.Length - 1; i++)
        {
            double ax = _px[i], ay = _py[i], bx = _px[i + 1] - ax, by = _py[i + 1] - ay;
            double l2 = bx * bx + by * by;
            double t = l2 < 1e-9 ? 0 : ((mx - ax) * bx + (my - ay) * by) / l2;
            t = t < 0 ? 0 : (t > 1 ? 1 : t);
            double qx = mx - (ax + bx * t), qy = my - (ay + by * t);
            best = Math.Min(best, qx * qx + qy * qy);
        }
        return best <= lim * lim;
    }

    // --- noise helpers -------------------------------------------------------------------------------

    /// <summary>Value noise in [-1, 1] of one period (m), faded out where the grid is too coarse for it.</summary>
    private double N(double x, double y, double period, int k, double spacing)
    {
        double w = 1 - DmDet.Smooth((spacing - 0.25 * period) / (0.25 * period));
        if (w <= 0) return 0.0;
        return w * (MountainNoiseCore.Vnoise(x / period, y / period, 0.5 + k, _seed + 101 * k) * 2.0 - 1.0);
    }

    /// <summary>Noise in [0, 1] along the line (not faded: it sets the summits, kept at every pitch).</summary>
    private double Along(double s, double period, int k)
        => MountainNoiseCore.Vnoise(s / period, 0.37 + k, 0.5, _seed + 7919 * k);

    private static double Section(double r)
    {
        if (r >= SectionR[6]) return 0.0;
        int i = 0;
        while (r > SectionR[i + 1]) i++;
        double t = (r - SectionR[i]) / (SectionR[i + 1] - SectionR[i]);
        return SectionH[i] + (SectionH[i + 1] - SectionH[i]) * t;
    }

    /// <summary>atan(t) without libm: a rational fit, 0.005 rad off at worst — it only rounds the rock beds.</summary>
    private static double Atan(double t)
    {
        double a = t < 0 ? -t : t;
        double r = a <= 1 ? a / (1 + 0.28 * a * a) : 1.5707963267948966 - a / (a * a + 0.28);
        return t < 0 ? -r : r;
    }

    /// <summary>Crest height (m) at abscissa s: summits and passes, tapered to nothing at both ends.</summary>
    private double Crest(double s)
    {
        double big = Along(s, 2.6 * _spurStep, 1), mid = Along(s, 0.9 * _spurStep, 2), small = Along(s, 0.31 * _spurStep, 3);
        double ridged = 1 - Math.Abs(2 * mid - 1);                    // sharp summits
        double h = _height * (0.27 + 0.79 * big + 0.61 * ridged + 0.18 * small);
        double taper = DmDet.Smooth(s / (1.6 * _spine)) * DmDet.Smooth((_len - s) / (1.6 * _spine));
        return h * (0.12 + 0.88 * taper);
    }

    // --- the chain -----------------------------------------------------------------------------------

    public double Height(double x, double y, double spacing)
    {
        // Far from every segment: nothing, and none of the noise below is read.
        bool near = false;
        for (int i = 0; i < _bx0.Length; i++)
            if (x >= _bx0[i] && x <= _bx1[i] && y >= _by0[i] && y <= _by1[i]) { near = true; break; }
        if (!near) return 0.0;
        // Common warp of the crest and its spurs, from hundreds of metres down to the block.
        double u = x, v = y;
        u += 82 * N(x, y, 330, 1, spacing) + 32 * N(x, y, 126, 2, spacing) + 11 * N(x, y, 46, 3, spacing)
             + 4.8 * N(x, y, 19, 4, spacing) + 1.5 * N(x, y, 7, 5, spacing);
        v += 82 * N(x, y, 330, 6, spacing) + 32 * N(x, y, 126, 7, spacing) + 11 * N(x, y, 46, 8, spacing)
             + 4.8 * N(x, y, 19, 9, spacing) + 1.5 * N(x, y, 7, 10, spacing);

        double warp = _family switch { 2 => .42, 3 => .32, 4 => .48, 5 => .36, 6 => .5, _ => 1 };
        u = x + (u - x) * warp;
        v = y + (v - y) * warp;
        // Nearest point of the line: abscissa s, signed side distance d (left of the line > 0), past-the-end e.
        double best = double.MaxValue, s = 0, d = 0, e = 0;
        int n = _px.Length;
        for (int i = 0; i < n - 1; i++)
        {
            if (x < _bx0[i] || x > _bx1[i] || y < _by0[i] || y > _by1[i]) continue;
            double ax = _px[i], ay = _py[i], bx = _px[i + 1] - ax, by = _py[i + 1] - ay;
            double l2 = bx * bx + by * by;
            if (l2 < 1e-9) continue;
            double t = ((u - ax) * bx + (v - ay) * by) / l2;
            double tc = t < 0 ? 0 : (t > 1 ? 1 : t);
            double qx = u - (ax + bx * tc), qy = v - (ay + by * tc);
            double q2 = qx * qx + qy * qy;
            if (q2 < best)
            {
                best = q2;
                double l = Math.Sqrt(l2);
                s = _s[i] + tc * l;
                d = (bx * (v - ay) - by * (u - ax)) / l;
                // Past an end of the whole line only (inner vertices are covered by the next segment).
                e = (i == 0 && t < 0) ? -t * l : ((i == n - 2 && t > 1) ? (t - 1) * l : 0.0);
            }
        }
        double side = Math.Sqrt(best);
        if (side > _reachSide + 130.0) return 0.0;
        // 12/12 : inside a bend of the line two segments are equally near and the abscissa s jumped from one to the
        // other along the bisector — every feature keyed on s (summits, spurs, gullies, piedmont lobes) broke there into
        // a straight slit running down the flank. Blend s and d over the segments nearly as near (soft nearest).
        {
            double tau = 120.0 + 0.12 * side;
            double ws = 0.0, ss = 0.0, sd = 0.0;
            for (int i = 0; i < n - 1; i++)
            {
                if (x < _bx0[i] || x > _bx1[i] || y < _by0[i] || y > _by1[i]) continue;
                double ax = _px[i], ay = _py[i], bx = _px[i + 1] - ax, by = _py[i + 1] - ay;
                double l2 = bx * bx + by * by;
                if (l2 < 1e-9) continue;
                double t = ((u - ax) * bx + (v - ay) * by) / l2;
                double tc = t < 0 ? 0 : (t > 1 ? 1 : t);
                double qx = u - (ax + bx * tc), qy = v - (ay + by * tc);
                double di = Math.Sqrt(qx * qx + qy * qy);
                double w = 1.0 - DmDet.Smooth((di - side) / tau);
                if (w <= 0.0) continue;
                double l = Math.Sqrt(l2);
                ws += w;
                ss += w * (_s[i] + tc * l);
                sd += w * ((bx * (v - ay) - by * (u - ax)) / l);
            }
            if (ws > 0.0) { s = ss / ws; d = sd / ws; }
        }

        double shift = N(u, v, 190, 11, spacing);
        double joint = N(u + .32 * v, v * .24, 32, 12, spacing);
        double cut = N(u + .32 * v, v * .25, 13, 13, spacing);
        double rough = N(x, y, 6, 14, spacing);

        // Main spine: the crest meanders a little around the drawn line.
        double zc = Crest(s);
        double centre = 0.53 * _spine * (2 * Along(s, 2.1 * _spurStep, 4) - 1);
        double dm = d - centre;
        double dist = Math.Sqrt(dm * dm + 1.4884 * e * e);
        // Alternate broad shoulders and narrow cirques independently on each flank.
        double shoulder = DmDet.Smooth((Along(s, .83 * _spurStep, dm > 0 ? 21 : 22) - .18) / .64);
        double rock = Spine(zc, dist, dm > 0, _spine * (.55 + .55 * shoulder), s + .22 * dm, .14 * dm, shift, joint, spacing);
        // Limit talus runout on tall, narrow ridges without clipping the crest.
        double apron = Math.Max(0.0, (.25 + .15 * shoulder) * zc - Math.Max(.43, .22 * zc / _spine) * dist);

        // Side spurs: one a side every _spurStep, leaving the crest obliquely and running down to the foot.
        double cell = Math.Floor(s / _spurStep);
        for (int k = -1; k <= 1; k++)
        {
            for (int sd = 0; sd < 2; sd++)
            {
                long id = (long)(cell + k) * 2 + sd;
                if (id < 0 || id >= _spurs.Length) continue;
                ref readonly var spur = ref _spurs[(int)id];
                double s0 = spur.Start;
                if (s0 < 0.6 * _spine || s0 > _len - 0.6 * _spine) continue;
                double sign = sd == 0 ? 1.0 : -1.0;
                double len = spur.Length, lean = spur.Lean, j1 = spur.J1, j2 = spur.J2, j4 = spur.J4;
                // The spur's axis in (s, d): from (s0, centre) to (s0 + lean·len, centre + sign·len).
                double ds = s - s0, dd = dm * sign;                          // dd: outward distance on its side
                double il = spur.Inv;
                double t = (dd + ds * lean) * il;                            // along the spur (m)
                double across = (ds - dd * lean) * il;
                double window = 1.0 - DmDet.Smooth((Math.Abs(ds) / _spurStep - 0.92) / 0.22);
                if (window <= 0.0) continue;
                double z0 = window * spur.Summit * (0.55 + 0.43 * j2);
                double tt = t < 0 ? 0 : (t > spur.Run ? spur.Run : t);
                double beyond = t - tt;
                double frac = tt / (spur.Run);
                double zs = z0 * (1 - 0.58 * frac - 0.36 * frac * frac) * (0.9 + 0.2 * Along(s0 + tt, 0.4 * _spurStep, 5));
                double sdist = Math.Sqrt(across * across + 1.4884 * beyond * beyond);
                double w = (.48 + .32 * j2) * _spine * (1 - .38 * frac);
                // Split long spurs into two toes below the shoulder.
                if (j2 > .4 && frac > .26)
                {
                    double split = DmDet.Smooth((frac - .26) / .56);
                    double fork = across + (j4 < .5 ? 1 : -1) * split * len * .24;
                    double fd = Math.Sqrt(fork * fork + 1.4884 * beyond * beyond);
                    double fz = zs * (.70 + .15 * j1) * split;
                    rock = Math.Max(rock, Spine(fz, fd, fork > 0, .65 * w, tt + id * 67, .14 * fork, shift, joint, spacing));
                    apron = Math.Max(apron, .34 * fz - .52 * fd);
                }
                rock = Math.Max(rock, Spine(zs, sdist, across > 0, w, tt + .22 * across + 31 * id, .14 * across, shift, joint, spacing));
                apron = Math.Max(apron, Math.Max(0.0, .36 * zs - Math.Max(.49, .32 * zs / _spine) * sdist));
            }
        }

        // Erosion valleys (12/12) : gullies run down each flank from below the crest to the foot, two per spur step,
        // wandering, deepest half-way down; what they take out of the rock feeds the scree fans at their mouths.
        {
            double gs = 0.5 * _spurStep;
            double gpos = s / gs + 0.35 * N(u, v, 1.7 * gs, 27, spacing) + (dm > 0 ? 0.5 : 0.0);
            // The nearest gully axis among this cell's and its neighbours' (no step where the cell changes).
            double gcell0 = Math.Floor(gpos), gd = double.MaxValue, gj = 0.0;
            for (int gk = -1; gk <= 1; gk++)
            {
                double gc = gcell0 + gk;
                double jj = MountainNoiseCore.Cell((long)gc, dm > 0 ? 5 : 6, 9, _seed);
                double dd2 = Math.Abs(gpos - gc - (0.35 + 0.3 * jj)) * gs;  // metres to that gully's axis
                if (dd2 < gd) { gd = dd2; gj = jj; }
            }
            double gw = (0.16 + 0.06 * gj) * gs * (0.6 + 0.8 * DmDet.Clamp01(Math.Abs(dm) / Math.Max(_spine, 1.0) - 0.2));
            double down = Math.Abs(dm) / Math.Max(1.6 * _spine, 1.0);           // 0 at the crest, ~1 at the foot
            double along = DmDet.Smooth((down - 0.12) / 0.25) * (1 - DmDet.Smooth((down - 0.45) / 0.35));
            double gcut = (1 - DmDet.Smooth(gd / Math.Max(gw, 1.0))) * along;
            if (gcut > 0)
            {
                double depth = zc * (0.10 + 0.08 * gj) * gcut;
                rock = Math.Max(rock - depth, rock * 0.55);
                apron += 0.25 * depth * DmDet.Smooth((down - 0.6) / 0.3);
            }
        }

        // Fissures, inclined beds of uneven thickness cut by joints (echine.py).
        double fissures = Math.Abs(N(u + .18 * v, v * .13, 94, 15, spacing));
        rock *= 1 - .11 * DmDet.Exp(-fissures * 10);
        // Use the same coordinates for the surface and for collision queries.
        double scale = _spine;
        double outwards = Math.Sqrt(dm * dm + e * e);
        double taper = DmDet.Smooth(s / (1.45 * scale)) * DmDet.Smooth((_len - s) / (1.45 * scale));
        double broad = Along(s, 2.8 * scale, 37);
        double relief = _height * taper;
        if (_family == 1)
        {
            // Alpine saddles, with a higher central divide.
            double rib = 1 - Math.Abs(2 * Along(s, .88 * scale, 30) - 1);
            rock *= .58 + .52 * rib;
        }
        else if (_family == 2)
        {
            double q = outwards / (scale * (1.65 + .52 * broad));
            double dome = relief * (.51 + .49 * broad) * (1 - DmDet.Smooth(q));
            rock = .17 * rock + dome * (.91 + .095 * shift);
            apron *= .78;
        }
        else if (_family == 3 || _family == 5)
        {
            // Towers rooted on a low continuous ridge. Jitter both the axis and the radius.
            bool needle = _family == 5;
            double step = scale * (needle ? .72 : 1.05);
            long slot = (long)Math.Floor(s / step);
            double foundation = .18 * rock;
            rock = foundation;
            apron *= .72;
            for (long j = slot - 2; j <= slot + 2; ++j)   // 12/12 : a block reaches past one step (no cut along s)
            {
                double a = MountainNoiseCore.Cell(j, 51, 7, _seed);
                double b = MountainNoiseCore.Cell(j, 53, 7, _seed);
                double c = MountainNoiseCore.Cell(j, 55, 7, _seed);
                double ds = s - (j + .22 + .56 * a) * step;
                double lateral = dm - (b - .5) * scale * 1.36;
                double group = DmDet.Smooth((c - .19) / .56);
                if (group <= 0 || Math.Abs(ds) > 1.7 * step) continue;
                // Cluster a tilted blade with shorter outcrops sharing the same bedding.
                double axis = lateral + (.36 - .72 * a) * ds;
                if (needle) axis += step * (.16 * shift + .055 * joint);
                double block = 0;
                for (int l = 0; l < 4; ++l)
                {
                    double m = MountainNoiseCore.Cell(j, 67 + l, 7, _seed);
                    double n1 = MountainNoiseCore.Cell(j, 79 + l, 7, _seed);
                    double dx = ds / step - (l == 0 ? 0 : (m - .5) * .87);
                    double dy = axis / step - (l == 0 ? 0 : (n1 - .5) * 1.24);
                    double radius = (needle ? .32 + .15 * m : .51) * (.75 + .42 * b) * (l == 0 ? 1 : .66);
                    if (needle)
                    {
                        dx += .09 * shift + .04 * joint + dy * (m - .5);
                        dy *= .64 + .43 * n1;
                    }
                    double q = Math.Max(Math.Abs(dx), Math.Max(Math.Abs(.53*dx + .76*dy),
                        Math.Abs(.53*dx - .76*dy))) / radius;
                    q += .11 * shift + .045 * joint;
                    if (q >= 1.05) continue;
                    double top = needle ? (1 - DmDet.Smooth((q - .17) / .88)) * (1 - .54 * q)
                                        : 1 - DmDet.Smooth((q - .54) / .51);
                    double height = (l == 0 ? 1 : .36 + .47 * m) * top * (1 + .26 * dx + .08 * shift);
                    block = Math.Max(block, height);
                }
                double fade = needle ? 1 - DmDet.Smooth((Math.Abs(ds) / step - .75) / .25) : 1;
                rock = Math.Max(rock, foundation + relief * (.22 + .88 * group) * block * fade);
                if (needle) apron = Math.Max(apron, relief * .31 * group * fade *
                    (1 - DmDet.Smooth(Math.Abs(axis) / (1.85 * step))));
            }
        }
        else if (_family == 4)
        {
            // Inclined resistant beds, fading out at the toe.
            double phaseM = rock + .19 * u - .13 * v;
            double t = phaseM / 128 - Math.Floor(phaseM / 128);
            rock += 105 * (DmDet.Smooth((t - .39) / .22) - t) * DmDet.Smooth(rock / 180) * (1 - DmDet.Smooth(spacing / 55));
        }
        else if (_family == 6)
        {
            // Eroded caprock. Deflect the drainage lines across the flank and
            // keep a lower bench under the gaps between resistant buttresses.
            double bank = outwards / scale;
            double along = s + .26 * dm + scale * (.17 * shift + .045 * joint);
            double notch = Math.Abs(2 * Along(along, scale * 1.4, 42) - 1);
            double rib = Along(s - .32 * dm, scale * .58, 43);
            double edge = 1.01 + .34 * shift + .21 * (rib - .5) + .05 * joint;
            double rim = 1 - DmDet.Smooth((bank - edge) / (.52 + .26 * rib));
            double bench = 1 - DmDet.Smooth((bank - edge - .19) / .56);
            double cap = .56 + .48 * broad + .115 * rib + .092 * shift;
            double cutback = DmDet.Smooth(notch / (.21 + .13 * rib));
            double mesa = relief * cap * (.26 * bench + .74 * rim * (.25 + .75 * cutback));
            rock = Math.Max(rock * .42, mesa);
        }
        double grip = DmDet.Clamp01(rock / 105);
        rock += grip * (19 * joint + 8 * cut + 3 * rough);
        double phase = rock + .31 * u - .17 * v + 35 * shift + 45 * N(u, v, 355, 16, spacing);
        double bed = DmDet.Clamp01(rock / 110);
        rock += bed * (Bed(phase, 102, 3.4, spacing) + Bed(phase, 43, 1.7, spacing) + Bed(phase, 17, .65, spacing));

        // Scree apron: gentler than the rock, lumpy, thicker at the foot of the gullies.
        double talus = apron * .89;
        talus += Math.Min(1.0, talus / 70) * (12 * N(x, y, 112, 17, spacing) + 6 * N(x, y, 38, 18, spacing) + 2.8 * rough + 3.5 * joint);
        double h = rock > talus ? rock : talus;
        // Soft maximum where rock meets scree (no crease), and nothing past the reach.
        double k2 = 6.0, diff = rock - talus;
        if (diff < k2 && diff > -k2) h += (k2 - Math.Abs(diff)) * (k2 - Math.Abs(diff)) / (4 * k2);
        // Piedmont (12/12, Hugo : « pas de contreforts, pas d'éboulis ») : the chain does not stand on the plain like
        // a wall. Foothills and scree fans spread from its foot over the plain, lobed along the crest (thickest below
        // the spurs and gullies), hummocky, dying out at 0.86 of the width.
        double fall = 1 - DmDet.Smooth((side - 0.28 * _width) / (0.58 * _width));
        if (fall > 0)
        {
            double lobes = 0.55 + 0.45 * Along(s, 0.9 * _spurStep, 24);
            double fans = 0.6 + 0.4 * N(u, v, 0.45 * _width, 23, spacing);
            double pied = _height * 0.16 * fall * fall * lobes * fans
                          + fall * (14 * N(x, y, 260, 25, spacing) + 6 * N(x, y, 90, 26, spacing) + 2 * rough);
            if (pied > 0)
            {
                double k3 = 12.0, d3 = h - pied;
                h = h > pied ? h : pied;
                if (d3 < k3 && d3 > -k3) h += (k3 - Math.Abs(d3)) * (k3 - Math.Abs(d3)) / (4 * k3);
            }
        }
        if (h < 0) h = 0;
        return h * (1 - DmDet.Smooth((side - _reachSide) / 130.0));
    }

    /// <summary>One spine's rock at distance dist from its axis: two-slope faces, ribs spreading downhill.</summary>
    private double Spine(double z, double dist, bool left, double width, double la, double lb, double shift, double joint, double spacing)
    {
        double w = width * (.72 + .45 * (z / 950.0)) * (1 + .24 * shift) * (left ? 1.36 : .92);
        double r = dist / w;
        if (r >= 1.28) return 0.0;
        double ledges = N(la, lb, 64, 19, spacing);
        return z * (1 + .09 * shift + .062 * ledges + .025 * joint) * Section(r);
    }

    /// <summary>One family of rock beds: amp · atan(2.2 sin(2π phase / period)), dropped on a grid too coarse.</summary>
    private static double Bed(double phase, double period, double amp, double spacing)
    {
        if (spacing > 0.5 * period) return 0.0;
        DmDet.SinCos(phase * (6.283185307179586 / period), out double sn, out _);
        return amp * Atan(2.2 * sn);
    }
}
