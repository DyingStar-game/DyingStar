using System;

// Pure C# (no Godot type), like ShoreCliffShape.

/// <summary>
/// The relief of a shore cliff's wall (Dying Cliffs), for its own mesh (ShoreCliffFineNative.BuildWallPiece): a
/// ribbon along the line, parametrised by the abscissa a along it and the depth d under the lip (m), whose points stand
/// D(a, d) metres seaward of the plain 86 deg face. D is broken rock:
/// - bands of height 40 to 90 m, each cut along the line into panels 6 to 38 m wide (a third of their sides closed:
///   wider panels beside narrow ones), their sides leaning a little; each panel stands out 1 to 8 m, leans its own way,
///   and the panels of one band are staggered against the next (a cornice where the bands meet);
/// - in each panel, sub-blocks 1.5 to 5 m wide and 2.5 to 6 m high standing 0.3 to 1.5 m apart, rows staggered;
/// - grooves: open panel sides, some band limits, one or two vertical or oblique fractures per panel, the sub-blocks'
///   joints;
/// - in some panels a big oblique break (30 to 55 deg from the vertical), the rock above it standing out or back;
/// - ledges at heights of their own in each panel (the wall stepping out or back by 0.7 to 2.3 m);
/// - a slow drift along the coast (whole stretches standing out or back).
/// The client draws it and the server's collision is made of it (ShoreCliffFineNative.BuildWallCollision). A function of
/// (a, d) and the line's seed alone, so the same wall is drawn at every visit and met where it is drawn.
/// </summary>
internal static class ShoreCliffWall
{
    private const double BandM = 65.0, BandJit = 24.0, PanM = 22.0, PanJit = 16.0;

    private static double H(long a, long b, long c, long seed) => MountainNoiseCore.Cell(a, b, c, seed);

    private static double Noise1(double t, long seed)
    {
        double f = Math.Floor(t);
        long i = (long)f;
        double u = t - f;
        u = u * u * (3.0 - 2.0 * u);
        double h0 = H(i, 0, 0, seed);
        return h0 + (H(i + 1, 0, 0, seed) - h0) * u;
    }

    private static double Cut(long k, long seed) => BandM * k + BandJit * (H(k, 1, 0, seed) - 0.5);

    /// <summary>How far (m) the wall stands out at (a, d) for a mesh of that pitch (details finer than the pitch left
    /// out); cav: how hollow it is there (0 to 1: grooves, joints, niches); tone: the panel's own number in [0, 1[.
    /// </summary>
    public static double Relief(double a, double d, double pitch, long seed, out double cav, out double tone)
    {
        // The band of height.
        long bk = (long)Math.Floor(d / BandM);
        double clo = Cut(bk, seed);
        if (d < clo) { bk--; clo = Cut(bk, seed); }
        double chi = Cut(bk + 1, seed);
        if (d >= chi) { bk++; clo = chi; chi = Cut(bk + 1, seed); }
        double mid = 0.5 * (clo + chi);
        // Its panels: sides jittered, leaning.
        // A third of the sides lean steeply (+-0.4: the diagonal breaks of a fractured face), the others nearly vertical.
        double B(long m)
        {
            double h3 = H(m, bk, 3, seed);
            double lean = h3 < 0.33 ? 0.4 * (6.0 * h3 - 1.0) : 0.1 * (2.0 * H(m, bk, 13, seed) - 1.0);
            return PanM * m + PanJit * (H(m, bk, 2, seed) - 0.5) + lean * (d - mid);
        }
        long m0 = (long)Math.Floor(a / PanM) - 1;
        double blo = B(m0), bhi = B(m0 + 1);
        for (int it = 0; it < 4 && a >= bhi; it++) { m0++; blo = bhi; bhi = B(m0 + 1); }
        for (int it = 0; it < 4 && a < blo; it++) { m0--; bhi = blo; blo = B(m0); }
        bool Open(long m) => H(m, bk, 4, seed) >= 0.3;
        long pid = m0;
        for (int it = 0; it < 3 && !Open(pid); it++) pid--;
        double hp = H(pid, bk, 5, seed);
        tone = hp;
        double D = 1.0 + 6.5 * hp * Math.Sqrt(hp);
        // Each panel a plane of its own: turned along the coast (+-17 deg) and leaning down the wall (+-6 deg), so the
        // sun lights panels unevenly (faces, not offsets).
        double pc = 0.5 * (blo + bhi);
        D += 0.3 * (2.0 * H(pid, bk, 6, seed) - 1.0) * (a - pc) + 0.1 * (2.0 * H(pid, bk, 14, seed) - 1.0) * (d - mid);
        D += 2.5 * Noise1(a / 170.0, seed + 7) + 1.0 * Noise1(d / 55.0 + a / 400.0, seed + 9);
        cav = 0.0;
        double gw = Math.Max(1.1, 1.5 * pitch);
        // Open panel sides: dark grooves.
        double db = Math.Min(Open(m0) ? a - blo : 1e9, Open(m0 + 1) ? bhi - a : 1e9);
        double g = Math.Max(0.0, 1.0 - db / gw);
        D -= 2.2 * g; cav = Math.Max(cav, g);
        // Some band limits open too.
        long kc = d - clo < chi - d ? bk : bk + 1;
        if (H(kc, 8, 0, seed) < 0.6)
        {
            g = Math.Max(0.0, 1.0 - Math.Min(d - clo, chi - d) / Math.Max(0.8, 0.6 * pitch));
            D -= 1.4 * g; cav = Math.Max(cav, 0.8 * g);
        }
        // Vertical or oblique fractures, one or two a panel.
        for (int k = 0; k < 2; k++)
        {
            if (H(pid, bk, 20 + k, seed) >= (k == 0 ? 0.35 : 0.08)) continue;
            double f = blo + (bhi - blo) * (0.2 + 0.6 * H(pid, bk, 22 + k, seed)) + 0.08 * (2.0 * H(pid, bk, 24 + k, seed) - 1.0) * (d - mid);
            double wf = Math.Max(0.8 + 0.8 * H(pid, bk, 26 + k, seed), 1.5 * pitch);
            double gf = Math.Max(0.0, 1.0 - Math.Abs(a - f) / wf);
            D -= (1.8 + 1.8 * H(pid, bk, 28 + k, seed)) * gf; cav = Math.Max(cav, gf);
        }
        // A big oblique break across some panels: the part above it stands out (or back) by 1 to 3.5 m, a leaning
        // scale rather than a column (30 to 55 deg from the vertical, either way).
        if (H(pid, bk, 40, seed) < 0.4)
        {
            double sl = (0.6 + 0.8 * H(pid, bk, 41, seed)) * (H(pid, bk, 42, seed) < 0.5 ? -1.0 : 1.0);
            double ob = (a - pc - sl * (d - mid - (chi - clo) * (H(pid, bk, 43, seed) - 0.5) * 0.6)) / Math.Sqrt(1.0 + sl * sl);
            double step = (1.0 + 2.5 * H(pid, bk, 44, seed)) * (H(pid, bk, 45, seed) < 0.3 ? -1.0 : 1.0);
            D += step * DmDet.Smooth(-ob / Math.Max(0.8, 2.0 * pitch));
            double go = Math.Max(0.0, 1.0 - Math.Abs(ob) / Math.Max(1.0, 2.5 * pitch));
            D -= 1.2 * go; cav = Math.Max(cav, 0.8 * go);
        }
        // Ledges: the wall steps out (or back, under an overhang) at heights of the panel's own.
        for (int k = 0; k < 2; k++)
        {
            double lk = clo + (chi - clo) * (0.2 + 0.6 * H(pid, bk, 30 + k, seed));
            double st = (0.7 + 1.6 * H(pid, bk, 32 + k, seed)) * (H(pid, bk, 34 + k, seed) < 0.4 ? -1.0 : 1.0);
            D += st * DmDet.Smooth((d - lk) / Math.Max(0.5, 0.5 * pitch));
        }
        // Sub-blocks (only where the mesh can show them).
        if (pitch <= 4.0)
        {
            double hr = 4.0 + 6.0 * H(pid, bk, 9, seed);
            double rr = (d - clo) / hr + H(pid, bk, 10, seed);
            long r = (long)Math.Floor(rr);
            double rf = rr - r;
            double wc = 3.0 + 6.0 * H(pid * 31 + r, bk, 11, seed);
            double qq = (a - blo) / wc + 0.5 * r;
            long q = (long)Math.Floor(qq);
            double qf = qq - q;
            double hs = H(q, r, pid * 7 + bk, seed + 13);
            // Strong in a third of the panels (broken rock), faint in the others (sound rock).
            double strength = (H(pid, bk, 12, seed) < 0.3 ? 1.0 : 0.15) * (1.0 - DmDet.Smooth((pitch - 1.0) / 3.0) * 0.7);
            D += (0.3 + 1.2 * hs) * strength;
            if (pitch <= 2.0)
            {
                double ds = Math.Min(Math.Min(rf, 1.0 - rf) * hr, Math.Min(qf, 1.0 - qf) * wc);
                g = Math.Max(0.0, 1.0 - ds / 0.35);
                D -= 0.5 * g * strength; cav = Math.Max(cav, 0.5 * g * strength);
            }
        }
        return D;
    }

    /// <summary>The top's chamfer at abscissa a: how deep (m) under the lip the wall takes to stand out fully (the edge
    /// chipped, a few metres a piece).</summary>
    public static double Chamfer(double a, long seed)
    {
        long c = (long)Math.Floor(a / 3.3);
        return 0.5 + 2.6 * H(c, 0, 40, seed);
    }
}
