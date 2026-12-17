using System;

// Pure C# (no Godot type), like DmMassifShape: the rock bench reads it too.

/// <summary>
/// What a Dying Mountain massif's rock needs to know of the relief around each vertex, for dm_massif.gdshader: its
/// height, its cracks and edges, the broken block it belongs to, how much sky it sees. Drawing only: the server's
/// collision never works it out.
///
/// It stands in for the relief while DmFineMesh builds a tile and keeps what it read (heights, blocks), then adds one
/// more ring of points and a coarse grid (at least 32 m) laid on the plane's own multiples: two tiles of one pitch
/// agree along their edge.
/// </summary>
internal sealed class DmMassifLook : IDmHeight
{
    /// <summary>Finest pitch (m) of the coarse grid; a coarse tile's is twice its own.</summary>
    public const double MinCoarseM = 32.0;
    private const int Margin = 2, CoarseMargin = 5;
    private static readonly int[] DX = { 1, 1, 0, -1, -1, -1, 0, 1 }, DY = { 0, 1, 1, 1, 0, -1, -1, -1 };

    private readonly IDmFacetHeight _relief;
    private readonly double _x0, _y0, _pitch;
    private readonly int _cells, _m;
    private readonly double[] _h, _lh, _facet;
    private readonly bool[] _read;

    public DmMassifLook(IDmFacetHeight relief, double x0, double y0, int cells, double pitch)
    {
        _relief = relief; _x0 = x0; _y0 = y0; _cells = cells; _pitch = pitch;
        _m = cells + 1 + 2 * Margin;
        _h = new double[_m * _m]; _lh = new double[_m * _m]; _facet = new double[_m * _m]; _read = new bool[_m * _m];
    }

    public double Reach => _relief.Reach;

    public double Height(double x, double y, double spacing)
    {
        double h = _relief.Height(x, y, spacing, out double facet);
        double lh = _relief is IDmLookHeight lr ? lr.LastLookHeight() : h;
        int i = (int)Math.Floor((x - _x0) / _pitch + 0.5) + Margin, j = (int)Math.Floor((y - _y0) / _pitch + 0.5) + Margin;
        if (i >= 0 && j >= 0 && i < _m && j < _m)
        {
            int k = j * _m + i;
            _h[k] = h; _lh[k] = lh; _facet[k] = facet; _read[k] = true;
        }
        return h;
    }

    /// <summary>For each vertex of the (cells + 1)² tile, row = north, four numbers: the height above the ground (m);
    /// -1 in a crack to 1 on an edge; the block's own number (0 to 1); the share of the sky it sees (0 to 1).</summary>
    public float[] Read()
    {
        for (int j = 0; j < _m; j++)
            for (int i = 0; i < _m; i++)
                if (!_read[j * _m + i])
                    Height(_x0 + (i - Margin) * _pitch, _y0 + (j - Margin) * _pitch, _pitch);
        double cp = Math.Max(MinCoarseM, 2.0 * _pitch);
        int cn = (int)Math.Round(_cells * _pitch / cp) + 1 + 2 * CoarseMargin;
        double cx0 = _x0 - CoarseMargin * cp, cy0 = _y0 - CoarseMargin * cp;
        var coarse = new double[cn * cn];
        for (int j = 0; j < cn; j++)
            for (int i = 0; i < cn; i++)
                coarse[j * cn + i] = _relief.Height(cx0 + i * cp, cy0 + j * cp, cp);
        double At(double x, double y)
        {
            double fx = Math.Clamp((x - cx0) / cp, 0, cn - 1.000001), fy = Math.Clamp((y - cy0) / cp, 0, cn - 1.000001);
            int ix = (int)fx, iy = (int)fy; double tx = fx - ix, ty = fy - iy;
            double a = coarse[iy * cn + ix], b = coarse[iy * cn + ix + 1];
            double c = coarse[(iy + 1) * cn + ix], d = coarse[(iy + 1) * cn + ix + 1];
            double lo = a + (b - a) * tx, hi = c + (d - c) * tx;
            return lo + (hi - lo) * ty;
        }
        int n = _cells + 1;
        var look = new float[4 * n * n];
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++)
            {
                int k = (j + Margin) * _m + i + Margin;
                double h = _h[k], x = _x0 + i * _pitch, y = _y0 + j * _pitch, near = 0.0, wide = 0.0, sky = 0.0;
                for (int d = 0; d < 8; d++)
                {
                    double len = (d & 1) == 0 ? 1.0 : 1.4142135623730951;
                    double h1 = _h[k + DY[d] * _m + DX[d]], h2 = _h[k + 2 * (DY[d] * _m + DX[d])];
                    near += 2.0 * h1 + h2;
                    // The steepest thing that way, near and far, hides that much of the sky.
                    double t = Math.Max(0.0, Math.Max((h1 - h) / (_pitch * len), (h2 - h) / (2 * _pitch * len)));
                    for (int s = 1; s <= 4; s *= 2)
                    {
                        double hc = At(x + DX[d] * s * cp / len, y + DY[d] * s * cp / len);
                        t = Math.Max(t, (hc - h) / (s * cp));
                        if (s == 1) wide += hc;
                    }
                    sky += 1.0 - t / Math.Sqrt(1.0 + t * t);
                }
                double crack = 0.7 * Math.Clamp((h - near / 24.0) / (1.1 * _pitch), -1.0, 1.0)
                             + 0.3 * Math.Clamp((h - wide / 8.0) / (0.6 * cp), -1.0, 1.0);
                int o = 4 * (j * n + i);
                look[o] = (float)_lh[k];
                look[o + 1] = (float)crack;
                look[o + 2] = (float)_facet[k];
                look[o + 3] = (float)(sky / 8.0);
            }
        return look;
    }
}
