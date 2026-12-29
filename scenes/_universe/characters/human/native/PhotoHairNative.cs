using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// A head of hair laid over a photo, to tell how far what it shows is from the photo's own hair (PhotoHairFit). The photo is a grid of
/// cells about the face (FaceDetectNative.Cells): the share of each that is hair, how sure that is, and which way its strands
/// run. The head stands before it as the photo's does: its skin is drawn once into the grid (depth alone), then each cut tried,
/// its scalp where hair grows on it and its guides, each as wide as the lock it stands for, hidden by the head where it is
/// behind it. Coordinates are the grid's: x right, y down, z towards the camera, in cells.
/// One instance a photo; Compare may be called from several threads at once, once the photo and the head are set.
/// </summary>
public partial class PhotoHairNative : RefCounted
{
    private int _w, _h;
    private float[] _hair = Array.Empty<float>();
    private float[] _weight = Array.Empty<float>();
    private float[] _across = Array.Empty<float>();
    private float[] _lean = Array.Empty<float>();
    private float[] _depth = Array.Empty<float>();
    private double _shown;
    private Vector3 _pivot;
    private double _nearness;

    /// <summary>How far behind the skin (cells) hair still shows: what lies on the scalp is drawn at its depth.</summary>
    private const float Skin = 1.0f;
    /// <summary>
    /// A cut and the photo are compared by the mean of the cells this far round each: the teeth of a hair's edge, which any other
    /// setting would shuffle, cost as much as a line that is a finger too high.
    /// </summary>
    private const int Blur = 2;

    [ThreadStatic] private static float[] _near;
    [ThreadStatic] private static float[] _cos;
    [ThreadStatic] private static float[] _sin;
    [ThreadStatic] private static float[] _off;
    [ThreadStatic] private static float[] _rows;

    /// <summary>
    /// The photo's grid, [w] x [h] cells: per cell the share of [hair] (0..1), how much the cell counts ([weight], 0 past the photo's
    /// edge), and its strands' way ([across], [lean]: the coherence x -cos 2t and x sin 2t, t from the vertical, FaceDetectNative.HairFlow's).
    /// </summary>
    public void SetPhoto(int w, int h, float[] hair, float[] weight, float[] across, float[] lean)
    {
        _w = w;
        _h = h;
        _hair = hair;
        _weight = weight;
        _across = across;
        _lean = lean;
        _depth = new float[w * h];
        Array.Fill(_depth, float.NegativeInfinity);
        _shown = 0.0;
        for (int i = 0; i < w * h; i++)
            _shown += hair[i] * weight[i];
    }

    /// <summary>
    /// How far each cell of a [w] x [h] grid is from the edge of the hair in it ([hair]: 0..1 a cell, hair from a half on), in cells: positive
    /// inside, negative outside, [most] at most either way.
    /// </summary>
    public float[] Edge(int w, int h, float[] hair, float most)
    {
        float[] inside = Reach(w, h, hair, false, most), outside = Reach(w, h, hair, true, most);
        for (int i = 0; i < inside.Length; i++)
            inside[i] = inside[i] > 0.0f ? Math.Min(inside[i] - 0.5f, most) : -Math.Min(outside[i] - 0.5f, most);
        return inside;
    }

    /// <summary>The distance (cells) from each cell to the nearest one that is hair, or that is not ([toHair] false), looked for [most] + 1 cells round.</summary>
    private static float[] Reach(int w, int h, float[] hair, bool toHair, float most)
    {
        // Along the columns first, then the rows over those distances, both within the reach asked: exact, and small for a small one.
        int reach = (int)Math.Ceiling(most) + 1;
        float far = (reach + 1) * (reach + 1);
        var down = new float[w * h];
        var got = new float[w * h];
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                float best = far;
                for (int d = 0; d <= reach && d * d < best; d++)
                    if ((y - d >= 0 && hair[(y - d) * w + x] >= 0.5f == toHair) || (y + d < h && hair[(y + d) * w + x] >= 0.5f == toHair))
                        best = d * d;
                down[y * w + x] = best;
            }
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                float best = far;
                for (int i = Math.Max(0, x - reach); i <= Math.Min(w - 1, x + reach); i++)
                    best = Math.Min(best, down[y * w + i] + (i - x) * (i - x));
                got[y * w + x] = (float)Math.Sqrt(best);
            }
        return got;
    }

    /// <summary>
    /// The head's skin ([points] in the grid, three [triangles]' corners a triangle), which hides what is behind it. Laid as from afar, it and
    /// the cuts tried on it are drawn as from where the photo was taken: [pivot] and [near], FaceFitNative.Bent's, in the grid.
    /// </summary>
    public void SetHead(Vector3[] points, int[] triangles, Vector3 pivot, double near)
    {
        _pivot = pivot;
        _nearness = near;
        for (int t = 0; t < triangles.Length; t += 3)
            Fill(Bent(points[triangles[t]]), Bent(points[triangles[t + 1]]), Bent(points[triangles[t + 2]]), (cell, z) =>
            {
                if (z > _depth[cell])
                    _depth[cell] = z;
            });
    }

    private Vector3 Bent(Vector3 laid) => FaceFitNative.Bent(laid, _pivot, _nearness);

    /// <summary>Calls [at] with each cell whose middle the triangle covers, and its depth there.</summary>
    private void Fill(Vector3 a, Vector3 b, Vector3 c, Action<int, float> at)
    {
        double area = (b.X - a.X) * (c.Y - a.Y) - (b.Y - a.Y) * (c.X - a.X);
        if (Math.Abs(area) < 1e-9)
            return;
        int x0 = Math.Max(0, (int)Math.Ceiling(Math.Min(a.X, Math.Min(b.X, c.X)) - 0.5)), x1 = Math.Min(_w - 1, (int)Math.Floor(Math.Max(a.X, Math.Max(b.X, c.X)) - 0.5));
        int y0 = Math.Max(0, (int)Math.Ceiling(Math.Min(a.Y, Math.Min(b.Y, c.Y)) - 0.5)), y1 = Math.Min(_h - 1, (int)Math.Floor(Math.Max(a.Y, Math.Max(b.Y, c.Y)) - 0.5));
        for (int y = y0; y <= y1; y++)
            for (int x = x0; x <= x1; x++)
            {
                double px = x + 0.5, py = y + 0.5;
                double u = ((b.X - px) * (c.Y - py) - (b.Y - py) * (c.X - px)) / area;
                double v = ((c.X - px) * (a.Y - py) - (c.Y - py) * (a.X - px)) / area;
                double w = 1.0 - u - v;
                if (u < -1e-6 || v < -1e-6 || w < -1e-6)
                    continue;
                at(y * _w + x, (float)(u * a.Z + v * b.Z + w * c.Z));
            }
    }

    /// <summary>Draws a cut into this thread's grids: where its hair shows (_near, its depth) and which way it runs there.</summary>
    private void Draw(Vector3[] guides, int size, Vector3[] scalp, int[] scalpTriangles, float[] density, Transform3D toGrid, float wide, float bare)
    {
        int cells = _w * _h;
        if (_near == null || _near.Length < cells)
        {
            _near = new float[cells];
            _cos = new float[cells];
            _sin = new float[cells];
        }
        Array.Fill(_near, float.NegativeInfinity, 0, cells);
        Array.Clear(_cos, 0, cells);
        Array.Clear(_sin, 0, cells);
        float[] near = _near, cos = _cos, sin = _sin, depth = _depth;
        var skin = new Vector3[scalp.Length];
        for (int i = 0; i < scalp.Length; i++)
            skin[i] = Bent(toGrid * scalp[i]);
        for (int t = 0; t < scalpTriangles.Length; t += 3)
        {
            int a = scalpTriangles[t], b = scalpTriangles[t + 1], c = scalpTriangles[t + 2];
            if ((density[a] + density[b] + density[c]) / 3.0f < bare)
                continue;
            Fill(skin[a], skin[b], skin[c], (cell, z) =>
            {
                if (z >= depth[cell] - Skin && z > near[cell])
                    near[cell] = z;
            });
        }
        int reach = (int)Math.Ceiling(wide);
        float wide2 = wide * wide;
        for (int g = 0; g + size <= guides.Length; g += size)
        {
            Vector3 from = Bent(toGrid * guides[g]);
            for (int k = 1; k < size; k++)
            {
                Vector3 to = Bent(toGrid * guides[g + k]);
                double dx = to.X - from.X, dy = to.Y - from.Y, long2 = dx * dx + dy * dy;
                float c2 = 0.0f, s2 = 0.0f;
                if (long2 > 1e-9)
                {
                    // t from the vertical, positive when it leans to the right going down: -cos 2t and sin 2t.
                    c2 = (float)((dx * dx - dy * dy) / long2);
                    s2 = (float)(2.0 * dx * dy / long2);
                }
                int steps = Math.Max(1, (int)Math.Ceiling(Math.Sqrt(long2)));
                for (int s = 0; s < steps; s++)
                {
                    double f = (s + 0.5) / steps;
                    double x = from.X + dx * f, y = from.Y + dy * f;
                    float z = (float)(from.Z + (to.Z - from.Z) * f);
                    int cx = (int)Math.Floor(x), cy = (int)Math.Floor(y);
                    for (int j = Math.Max(0, cy - reach); j <= Math.Min(_h - 1, cy + reach); j++)
                        for (int i = Math.Max(0, cx - reach); i <= Math.Min(_w - 1, cx + reach); i++)
                        {
                            double ex = i + 0.5 - x, ey = j + 0.5 - y;
                            int cell = j * _w + i;
                            if (ex * ex + ey * ey > wide2 || z < depth[cell] - Skin || z <= near[cell])
                                continue;
                            near[cell] = z;
                            cos[cell] = c2;
                            sin[cell] = s2;
                        }
                }
                from = to;
            }
        }
    }

    /// <summary>
    /// How far a cut's hair is from the photo's: [the photo's hair it leaves bare, the hair it shows where the photo has none (both
    /// in shares of the photo's hair, or of [least] cells when it has less), how far its strands run from the photo's (0 as they do .. 1 across
    /// them), how much of the hair that was read on]. [guides]: [size] points each (the neutral head's space), [scalp] with its
    /// [scalpTriangles] and the [density] of the hair on it, drawn over [bare]; [toGrid] carries that space to the grid; [wide]: a
    /// lock's half width (cells).
    /// </summary>
    public float[] Compare(Vector3[] guides, int size, Vector3[] scalp, int[] scalpTriangles, float[] density, Transform3D toGrid, float wide, float bare, float least)
    {
        Draw(guides, size, scalp, scalpTriangles, density, toGrid, wide, bare);
        double missing = 0.0, extra = 0.0, turned = 0.0, sure = 0.0, common = 0.0;
        if (_off == null || _off.Length < _w * _h)
        {
            _off = new float[_w * _h];
            _rows = new float[_w * _h];
        }
        for (int i = 0; i < _w * _h; i++)
            _off[i] = _weight[i] <= 0.0f ? 0.0f : (float.IsNegativeInfinity(_near[i]) ? 0.0f : 1.0f) - _hair[i];
        Smooth(_off, _rows, _w, _h, Blur);
        for (int i = 0; i < _w * _h; i++)
        {
            float weight = _weight[i];
            if (weight <= 0.0f)
                continue;
            if (_off[i] < 0.0f)
                missing -= weight * _off[i];
            else
                extra += weight * _off[i];
            if (float.IsNegativeInfinity(_near[i]))
                continue;
            double there = weight * _hair[i];
            common += there;
            if (_cos[i] == 0.0f && _sin[i] == 0.0f)
                continue;
            double coherence = Math.Sqrt(_across[i] * _across[i] + _lean[i] * _lean[i]);
            turned += there * 0.5 * (coherence - (_across[i] * _cos[i] + _lean[i] * _sin[i]));
            sure += there * coherence;
        }
        double all = Math.Max(_shown, least);
        return new[] { (float)(missing / all), (float)(extra / all), (float)(sure > 0.0 ? turned / sure : 0.0), (float)(common > 0.0 ? sure / common : 0.0) };
    }

    /// <summary>[values], a [w] x [h] grid, each replaced by the mean of the square [reach] cells round it ([rows]: as large, to work in).</summary>
    private static void Smooth(float[] values, float[] rows, int w, int h, int reach)
    {
        float share = 1.0f / (2 * reach + 1);
        for (int y = 0; y < h; y++)
        {
            float sum = 0.0f;
            for (int x = -reach; x < w; x++)
            {
                sum += x + reach < w ? values[y * w + x + reach] : 0.0f;
                sum -= x - reach - 1 >= 0 ? values[y * w + x - reach - 1] : 0.0f;
                if (x >= 0)
                    rows[y * w + x] = sum * share;
            }
        }
        for (int x = 0; x < w; x++)
        {
            float sum = 0.0f;
            for (int y = -reach; y < h; y++)
            {
                sum += y + reach < h ? rows[(y + reach) * w + x] : 0.0f;
                sum -= y - reach - 1 >= 0 ? rows[(y - reach - 1) * w + x] : 0.0f;
                if (y >= 0)
                    values[y * w + x] = sum * share;
            }
        }
    }

    /// <summary>What Compare draws, to look at: per cell 0 nothing, 1 the head, 2 hair (L8, the grid's size).</summary>
    public Image Drawn(Vector3[] guides, int size, Vector3[] scalp, int[] scalpTriangles, float[] density, Transform3D toGrid, float wide, float bare)
    {
        Draw(guides, size, scalp, scalpTriangles, density, toGrid, wide, bare);
        var data = new byte[_w * _h];
        for (int i = 0; i < data.Length; i++)
            data[i] = (byte)(!float.IsNegativeInfinity(_near[i]) ? 2 : float.IsNegativeInfinity(_depth[i]) ? 0 : 1);
        return Image.CreateFromData(_w, _h, false, Image.Format.L8, data);
    }
}
