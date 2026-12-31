using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// The great blocks a corundum plateau is broken into, standing on the terrain between its canals: swollen backs, worn
/// shoulders, walls in pillars, and one against the next, a mere fissure between them. One instance per terrain chunk: Layout
/// finds the blocks whose middle lies on the chunk and their outlines, Mesh builds some of them at one of the levels.
///
/// The blocks are cells of the horizontal plane (ground_slabs.gdshaderinc's slab_cells, bent): the ground shader draws
/// the same ones, flat, on the chunks too coarse to carry them. They keep off the canals (the network's own distance),
/// off the ground GDScript refuses (another zone, a POI's sphere, a massif) and off what Limit takes away (roads, pads).
///
/// The server collides with them and the client draws them: sines and angles come from CanyonMath, the same bits on Linux and
/// on Windows, never from Math or MathF (the platform's C library).
/// </summary>
public partial class PlateauBlocksNative : RefCounted
{
    public const float CellM = 182.0f;

    /// <summary>How far (m) a block's outline keeps from a canal's rim; its wall then stands over the canal's own.</summary>
    private const float RimM = 1.2f;

    /// <summary>The furthest (m) a wall over a canal stands out of its outline, whichever way the ray meets it.</summary>
    private const float ProudM = 9.5f;

    /// <summary>How far (m) over the ground a block lies before it rises.</summary>
    private const float LyingM = 0.4f;

    /// <summary>Under this share of its height (StandsBy) a block is left out: 3 m or less.</summary>
    private const float LeastStand = 0.08f;

    /// <summary>A piece a canal leaves of a cell is a block of its own when it is at least twice this wide (m).</summary>
    private const double LeastPiece = 1.5;

    /// <summary>The most the distance to the canals changes over a metre, their meander and their rims' noise included.</summary>
    private const double NetSlope = 2.0;

    /// <summary>Columns round a block, rings over its back, over its shoulder, down its wall.</summary>
    private static readonly int[][] Levels =
    {
        new[] { 400, 26, 8, 22 }, new[] { 150, 14, 6, 11 }, new[] { 52, 6, 3, 4 }, new[] { 20, 3, 2, 1 }, new[] { 10, 1, 1, 1 },
        new[] { 100, 18, 3, 4 },  // the collision's
    };

    private sealed class Block
    {
        public Vector3 Up, E1, E2, P;       // its frame and its middle on the ground (body frame, m)
        public double Alt, Gx, Gy;          // the ground under it: altitude at the middle, slopes
        public float Foot;                  // how far (m) its wall goes on under that ground
        public float[] R;                   // outline (m) by angle
        public float[] Open;                // by angle: 1 where the wall stands free (a canal, a road), 0 against the next block
        public bool Piece;                  // what a canal left of a cell beside its first block
        public bool Canal;                  // it stands over a canal somewhere
        public float[] Rim;                 // by angle: along a canal, metres of the ray per metre out of the rim; 0 elsewhere
        public double[] Corners;            // where the outline turns sharply (share of a turn), and how far (m)
        public float[] CornerR;
        public float Height, Dome, Shoulder, Tight, Tone, Mean;
        public Color Colour, Deep;  // the ground's, and the same rock at the foot
    }

    private readonly List<Block> _blocks = new();
    private Vector3 _centre, _wrapped;
    private double _radius, _spacing, _half, _vtx;
    private CrackVoronoiNative _net;
    private Vector3[] _grid;
    private byte[] _free;
    private Color[] _colours;
    private float[] _over;  // how far (m) a mountain's own ground stands over each of the grid's vertices; null: none near
    private float[] _stand; // the share of its height a block stands at over each of the grid's vertices; null: all of it
    private readonly List<int> _rimVertices = new();  // the ground's points on a canal's rim, which its walls hang from
    private int _res, _face;
    // The last place of the canals' network read by Inside, and how far (m) from a rim: what lies near needs no reading.
    private Vector3 _seenAt;
    private double _seen = double.NegativeInfinity;
    private long _ix, _iy, _nside;

    private Vector2 Plane(Vector3 p, Vector3 ta, Vector3 tb)
    {
        Vector3 w = _wrapped + (p - _centre);
        return new Vector2(w.Dot(ta), w.Dot(tb));
    }

    private static float N(double x, double y, float size)
        => CanalWallNative.Noise((float)Wrapped(x), (float)Wrapped(y), size);

    /// <summary>How far the cells' plane is bent at q (corundum_rock.gdshaderinc, cor_block).</summary>
    private static Vector2 Warp(Vector2 q)
        => new((N(q.X, q.Y, 310.0f) - 0.5f) * 72.0f + (N(q.X, q.Y, 47.0f) - 0.5f) * 8.0f,
            (N(q.X + 77.0, q.Y + 77.0, 310.0f) - 0.5f) * 72.0f + (N(q.X + 77.0, q.Y + 77.0, 47.0f) - 0.5f) * 8.0f);

    /// <summary>Half the fissure between two blocks at q (m).</summary>
    private static float HalfGap(Vector2 q) => 0.12f + 0.55f * CanalWallNative.Smooth(0.35f, 0.70f, N(q.X + 31.0, q.Y + 31.0, 90.0f));

    private bool Place(Vector3 centre, Vector3[] grid, byte[] free, Color[] colours, int res, double radius, GodotObject network,
        double spacing, double width, double vtxSpacing)
    {
        const double W = CanalWallNative.Wrap;
        _centre = centre;
        _wrapped = new Vector3(centre.X - W * Math.Floor(centre.X / W), centre.Y - W * Math.Floor(centre.Y / W),
            centre.Z - W * Math.Floor(centre.Z / W));
        _radius = radius; _spacing = spacing; _half = 0.5 * width; _vtx = vtxSpacing;
        _net = network as CrackVoronoiNative;
        _grid = grid; _free = free; _colours = colours; _res = res;
        return _net != null && grid.Length == (res + 1) * (res + 1) && free.Length == grid.Length;
    }

    /// <summary>The ground of the next Layout stands that far (m) over its grid's vertices: the foot of a massif (DmCrystalNative.Over),
    /// which the blocks climb.</summary>
    public void RaisedBy(float[] over) => _over = over.Length == 0 ? null : over;

    /// <summary>The blocks of the next Layout stand at that share of their height, by the vertex under their middle
    /// (PlanetChunk.block_heights): they come down towards the plateau's edge.</summary>
    public void StandsBy(float[] share) => _stand = share.Length == 0 ? null : share;

    /// <summary>
    /// Finds the chunk's blocks. grid: the drawn grid's vertices from centre, (res + 1)² of them, free: 1 where a block may
    /// stand, colours: the ground's. face, ix, iy, nside: the chunk's HEALPix place. rays: points of an outline. Returns the
    /// blocks' middles and reaches: x, y, z from centre, reach (m).
    /// </summary>
    public float[] Layout(Vector3 centre, Vector3[] grid, byte[] free, Color[] colours, int res, int face, long ix, long iy,
        long nside, double radius, GodotObject network, double spacing, double width, double vtxSpacing, int rays)
    {
        if (!Place(centre, grid, free, colours, res, radius, network, spacing, width, vtxSpacing))
            return Array.Empty<float>();
        _face = face; _ix = ix; _iy = iy; _nside = nside;
        _rimVertices.Clear();
        for (int v = 0; v < grid.Length && v < colours.Length; v++)
        {
            Vector3 u = (centre + grid[v]).Normalized();
            if (Math.Abs(_net.EdgeDistanceD(u.X, u.Y, u.Z, radius, spacing, vtxSpacing) - _half) < 0.6)
                _rimVertices.Add(v);
        }
        _seen = double.NegativeInfinity;
        CanalWallNative.SlabPlane(centre.Normalized(), out Vector3 ta, out Vector3 tb);
        Vector3 axis = ta.Cross(tb);
        double q0x = double.MaxValue, q0y = double.MaxValue, q1x = double.MinValue, q1y = double.MinValue;
        for (int c = 0; c < grid.Length; c += Math.Max(res / 8, 1))
        {
            Vector2 q = Plane((centre + grid[c]).Normalized() * radius, ta, tb);
            q0x = Math.Min(q0x, q.X); q0y = Math.Min(q0y, q.Y); q1x = Math.Max(q1x, q.X); q1y = Math.Max(q1y, q.Y);
        }
        const double W = CanalWallNative.Wrap;
        double n = Math.Round(W / CellM), cell = W / n;
        Vector2 qc = new(centre.Dot(ta), centre.Dot(tb)), wc = new(_wrapped.Dot(ta), _wrapped.Dot(tb));
        // All is laid on the bare sphere, like the shader's: read at the ground's altitude, a plane that leans would shift the
        // cells from one chunk to the next.
        for (double i = Math.Floor((q0x - 90.0) / cell); i <= Math.Floor((q1x + 90.0) / cell); i++)
        {
            for (double j = Math.Floor((q0y - 90.0) / cell); j <= Math.Floor((q1y + 90.0) / cell); j++)
            {
                float mx = (float)(i - n * Math.Floor(i / n)), my = (float)(j - n * Math.Floor(j / n));
                var seed = new Vector2((i + CanalWallNative.Hash(mx, my) * 0.85 + 0.075) * cell,
                    (j + CanalWallNative.Hash(mx + 71.3f, my + 71.3f) * 0.85 + 0.075) * cell);
                // Where the bend puts the seed.
                Vector2 q = seed;
                for (int k = 0; k < 10; k++)
                    q = 0.5 * q + 0.5 * (seed - Warp(q));
                Vector2 a = q - wc + qc;
                double z2 = radius * radius - a.X * a.X - a.Y * a.Y;
                if (z2 <= 0.0)
                    continue;
                Vector3 p = ta * a.X + tb * a.Y + axis * Math.Sqrt(z2);
                HealpixNative.VecToFaceXY(p.X, p.Y, p.Z, face, nside, out double fx, out double fy);
                if ((long)Math.Floor(fx) != ix || (long)Math.Floor(fy) != iy)
                    continue;
                float number = CanalWallNative.Hash(mx + 5.1f, my + 5.1f);
                int before = _blocks.Count;
                Block b = Outline(p, ta, tb, number, rays);
                if (b != null)
                    _blocks.Add(b);
                // A canal may leave of a cell more than one piece: each is a block.
                for (int more = 0; more < 2 && (b == null || b.Canal) && Left(p, ta, tb, number, before, out Vector3 rest); more++)
                {
                    b = Outline(rest, ta, tb, number, rays, true);
                    if (b == null)
                        break;
                    _blocks.Add(b);
                }
            }
        }
        return Found();
    }

    private float[] Found()
    {
        var found = new float[4 * _blocks.Count];
        for (int k = 0; k < _blocks.Count; k++)
        {
            Block b = _blocks[k];
            float reach = 0.0f;
            foreach (float r in b.R)
                reach = Math.Max(reach, r);
            Vector3 at = b.P + b.Up * b.Alt - _centre;
            found[4 * k] = (float)at.X; found[4 * k + 1] = (float)at.Y; found[4 * k + 2] = (float)at.Z; found[4 * k + 3] = reach;
        }
        return found;
    }

    /// <summary>What Layout found, to keep with the chunk's mesh: Unpack gives the blocks back without finding them again.</summary>
    public float[] Pack()
    {
        var o = new List<float> { _rimVertices.Count };
        foreach (int v in _rimVertices)
            o.Add(v);
        o.Add(_blocks.Count);
        foreach (Block b in _blocks)
        {
            Vector3 at = b.P - _centre;
            o.AddRange(new[] { (float)at.X, (float)at.Y, (float)at.Z, (float)b.Alt, (float)b.Gx, (float)b.Gy, b.Piece ? 1.0f : 0.0f,
                b.Canal ? 1.0f : 0.0f, b.Height, b.Dome, b.Shoulder, b.Tight, b.Tone, b.Mean, b.Colour.R, b.Colour.G, b.Colour.B,
                b.Deep.R, b.Deep.G, b.Deep.B, b.Corners.Length, b.R.Length, b.Foot });
            for (int c = 0; c < b.Corners.Length; c++)
            {
                o.Add((float)b.Corners[c]); o.Add(b.CornerR[c]);
            }
            o.AddRange(b.R);
            // Along a canal a wall always stands free: over 1, the rim's own number.
            for (int k = 0; k < b.R.Length; k++)
                o.Add(b.Rim[k] > 0.0f ? 1.0f + b.Rim[k] : b.Open[k]);
        }
        return o.ToArray();
    }

    /// <summary>The blocks Pack kept, on the same ground: what Layout returned for them.</summary>
    public float[] Unpack(float[] kept, Vector3 centre, Vector3[] grid, byte[] free, Color[] colours, int res, double radius,
        GodotObject network, double spacing, double width, double vtxSpacing)
    {
        if (kept.Length < 2 || !Place(centre, grid, free, colours, res, radius, network, spacing, width, vtxSpacing))
            return Array.Empty<float>();
        int i = 0;
        for (int n = (int)kept[i++]; n > 0; n--)
            _rimVertices.Add((int)kept[i++]);
        for (int n = (int)kept[i++]; n > 0; n--)
        {
            var b = new Block { P = centre + new Vector3(kept[i], kept[i + 1], kept[i + 2]), Alt = kept[i + 3], Gx = kept[i + 4],
                Gy = kept[i + 5], Piece = kept[i + 6] > 0.5f, Canal = kept[i + 7] > 0.5f, Height = kept[i + 8], Dome = kept[i + 9],
                Shoulder = kept[i + 10], Tight = kept[i + 11], Tone = kept[i + 12], Mean = kept[i + 13],
                Colour = new Color(kept[i + 14], kept[i + 15], kept[i + 16]), Deep = new Color(kept[i + 17], kept[i + 18], kept[i + 19]) };
            Frame(b.P, out b.Up, out b.E1, out b.E2);
            int corners = (int)kept[i + 20], rays = (int)kept[i + 21];
            b.Foot = kept[i + 22];
            i += 23;
            b.Corners = new double[corners]; b.CornerR = new float[corners];
            for (int c = 0; c < corners; c++)
            {
                b.Corners[c] = kept[i++]; b.CornerR[c] = kept[i++];
            }
            b.R = kept[i..(i + rays)];
            i += rays;
            b.Open = new float[rays]; b.Rim = new float[rays];
            for (int k = 0; k < rays; k++, i++)
            {
                b.Open[k] = Math.Min(kept[i], 1.0f);
                b.Rim[k] = Math.Max(kept[i] - 1.0f, 0.0f);
            }
            _blocks.Add(b);
        }
        return Found();
    }

    /// <summary>How far (m) the ground at p is inside the block of that number; under 0 out of it.</summary>
    private double Inside(Vector3 p, Vector3 ta, Vector3 tb, float number, bool canals)
    {
        Vector2 q = Plane(p, ta, tb), w = q + Warp(q);
        float e = CanalWallNative.Cells((float)w.X, (float)w.Y, CellM, out float id);
        if (Math.Abs(id - number) > 1e-4f)
            return -Math.Max(e, 0.01f) - HalfGap(q);
        double d = e - HalfGap(q);
        // The network's distance changes by less than NetSlope a metre: far from the last place read, it is the block's own
        // edge that counts.
        if (canals && d > 0.0 && _seen - NetSlope * (p - _seenAt).Length() < d)
        {
            Vector3 u = p.Normalized();
            _seen = _net.EdgeDistanceD(u.X, u.Y, u.Z, _radius, _spacing, _vtx) - _half - RimM;
            _seenAt = p;
            d = Math.Min(d, _seen);
        }
        return d;
    }

    /// <summary>How far (m) a direction (p: on the bare sphere, body frame) is from the wall of the nearest block: over 0 in a fissure,
    /// under 0 where a block stands. For the scatter: no instance state.</summary>
    public double PassageAt(Vector3 p)
    {
        CanalWallNative.SlabPlane(p.Normalized(), out Vector3 ta, out Vector3 tb);
        Vector2 q = new(p.Dot(ta), p.Dot(tb)), w = q + Warp(q);
        return HalfGap(q) - CanalWallNative.Cells((float)Wrapped(w.X), (float)Wrapped(w.Y), CellM, out _);
    }

    private static double Wrapped(double x) => x - CanalWallNative.Wrap * Math.Floor(x / CanalWallNative.Wrap);

    /// <summary>The grid vertex nearest p; off the chunk by more than a cell: -1, or the border's with clamp.</summary>
    private int Vertex(Vector3 p, bool clamp)
    {
        HealpixNative.VecToFaceXY(p.X, p.Y, p.Z, _face, _nside, out double fx, out double fy);
        double gx = (fx - _ix) * _res, gy = (fy - _iy) * _res;
        if (!clamp && (gx < -1.0 || gy < -1.0 || gx > _res + 1 || gy > _res + 1))
            return -1;
        return Math.Clamp((int)Math.Round(gy), 0, _res) * (_res + 1) + Math.Clamp((int)Math.Round(gx), 0, _res);
    }

    private bool Refused(Vector3 p)
    {
        int v = Vertex(p, false);
        return v >= 0 && _free[v] == 0;
    }

    private static void Frame(Vector3 p, out Vector3 up, out Vector3 e1, out Vector3 e2)
    {
        up = p.Normalized();
        e1 = up.Cross(Math.Abs(up.Y) < 0.99 ? Vector3.Up : Vector3.Right).Normalized();
        e2 = up.Cross(e1);
    }

    /// <summary>How far (m) a block goes from its middle p that way (radians); refused: it ends at ground no block may stand on.
    /// from: a first step known to be inside.</summary>
    private double Reach(Vector3 p, Vector3 e1, Vector3 e2, double t, double from, Vector3 ta, Vector3 tb, float number, bool canals,
        out bool refused)
    {
        Vector3 dir = e1 * CanyonMath.Cos(t) + e2 * CanyonMath.Sin(t);
        double r = from, last = 0.0, inside = 0.0;
        refused = false;
        // The distance to the nearest edge is how far one may step without crossing it (the bend shortens it a little).
        for (int s = 0; s < 48 && r < 260.0; s++)
        {
            Vector3 c = p + dir * r;
            refused = Refused(c);
            double d = refused ? -1.0 : Inside(c, ta, tb, number, canals);
            if (d < 0.0)
            {
                double lo = last, hi = r, dl = inside, dh = d;
                for (int m = 0; m < 7 && hi - lo > 0.01; m++)
                {
                    // Where the line between the two distances meets the edge, kept off both ends.
                    double mid = lo + (hi - lo) * (refused || dl <= 0.0 ? 0.5 : Math.Clamp(dl / (dl - dh), 0.05, 0.95));
                    Vector3 cm = p + dir * mid;
                    double dm = Refused(cm) ? -1.0 : Inside(cm, ta, tb, number, canals);
                    if (dm >= 0.0) { lo = mid; dl = dm; } else { hi = mid; dh = dm; }
                    if (!refused && Math.Abs(dm) < 0.01)
                        return mid;
                }
                return lo;
            }
            last = r;
            inside = d;
            r += Math.Max(0.85 * d, 0.5);
        }
        return last;
    }

    /// <summary>The widest place of a canal's cell (middle p) none of its blocks, from that one on, covers.</summary>
    private bool Left(Vector3 p, Vector3 ta, Vector3 tb, float number, int first, out Vector3 best)
    {
        best = p;
        Vector3 u = p.Normalized();
        if (_net.EdgeDistanceD(u.X, u.Y, u.Z, _radius, _spacing, _vtx) - _half > CellM)
            return false;
        Frame(p, out _, out Vector3 e1, out Vector3 e2);
        double most = LeastPiece;
        for (int ring = 1; ring <= 13; ring++)
        {
            int around = 8 + 3 * ring;
            for (int k = 0; k < around; k++)
            {
                double t = Math.Tau * k / around;
                Vector3 c = p + (e1 * CanyonMath.Cos(t) + e2 * CanyonMath.Sin(t)) * (14.0 * ring);
                double d = Inside(c, ta, tb, number, true);
                if (d <= most || _free[Vertex(c, true)] == 0)
                    continue;
                bool covered = false;
                for (int i = first; i < _blocks.Count && !covered; i++)
                {
                    Block b = _blocks[i];
                    double x = (c - b.P).Dot(b.E1), y = (c - b.P).Dot(b.E2), turn = CanyonMath.Atan2(y, x) / Math.Tau;
                    covered = Math.Sqrt(x * x + y * y) < At(b.R, turn - Math.Floor(turn)) + 2.0;
                }
                if (!covered) { most = d; best = c; }
            }
        }
        // From there to the middle of the piece: it may be a strip thinner than the steps above.
        Vector3 from = best;
        for (double step = 6.0; step > 1.0 && most > LeastPiece; step *= 0.6)
        {
            for (int k = 0; k < 8; k++)
            {
                double t = Math.Tau * k / 8.0;
                Vector3 c = from + (e1 * CanyonMath.Cos(t) + e2 * CanyonMath.Sin(t)) * step;
                double d = Inside(c, ta, tb, number, true);
                if (d > most) { most = d; best = c; }
            }
            from = best;
        }
        return most > LeastPiece;
    }

    // settled: p is where the block stands, whatever is wider nearby.
    private Block Outline(Vector3 p, Vector3 ta, Vector3 tb, float number, int rays, bool settled = false)
    {
        Frame(p, out Vector3 up, out Vector3 e1, out Vector3 e2);
        bool canals = _net.EdgeDistanceD(up.X, up.Y, up.Z, _radius, _spacing, _vtx) - _half < 2.0 * CellM;
        double at = Inside(p, ta, tb, number, canals);
        // A cell a canal cuts: its middle moves to where it is widest.
        if (canals && at < 45.0 && !settled)
        {
            Vector3 best = p;
            for (int ring = 1; ring <= 8; ring++)
            {
                for (int k = 0; k < 16; k++)
                {
                    double t = Math.Tau * (k + 0.5 * (ring & 1)) / 16.0;
                    Vector3 c = p + (e1 * CanyonMath.Cos(t) + e2 * CanyonMath.Sin(t)) * (18.0 * ring);
                    double d = Inside(c, ta, tb, number, true);
                    if (d > at) { at = d; best = c; }
                }
            }
            p = best;
            Frame(p, out up, out e1, out e2);
        }
        float stand = _stand != null ? _stand[Vertex(p, true)] : 1.0f;
        if (at < (settled ? LeastPiece : 2.5) || _free[Vertex(p, true)] == 0 || stand < LeastStand)
            return null;
        var b = new Block { P = p, Up = up, E1 = e1, E2 = e2, Tone = number,
            R = new float[rays], Open = new float[rays], Rim = new float[rays] };
        float mean = 0.0f;
        for (int k = 0; k < rays; k++)
        {
            b.R[k] = (float)Reach(p, e1, e2, Math.Tau * k / rays, 0.6 * at, ta, tb, number, canals, out bool refused);
            b.Open[k] = refused ? 1.0f : 0.0f;
        }
        // Worn corners; along a canal the wall stays on its rim, so the block's wall goes on from the canal's.
        var sharp = (float[])b.R.Clone();
        for (int pass = 0; pass < 1; pass++)
        {
            var s = new float[rays];
            for (int k = 0; k < rays; k++)
            {
                // Of a thin piece the next ray may go much further: no more than a step past its own end.
                s[k] = Math.Min(0.25f * b.R[(k + rays - 1) % rays] + 0.5f * b.R[k] + 0.25f * b.R[(k + 1) % rays], b.R[k] + 1.0f);
            }
            b.R = s;
        }
        for (int k = 0; k < rays && canals; k++)
        {
            double t = Math.Tau * k / rays;
            Vector3 u = (p + (e1 * CanyonMath.Cos(t) + e2 * CanyonMath.Sin(t)) * sharp[k]).Normalized();
            if (_net.EdgeDistanceD(u.X, u.Y, u.Z, _radius, _spacing, _vtx) - _half < 3.0)
            {
                b.R[k] = sharp[k];
                b.Open[k] = 1.0f;
                b.Canal = true;
                // How the ray crosses the rim, from the outline's own run there.
                double s = Math.Tau / rays, l = sharp[(k + rays - 1) % rays], r = sharp[(k + 1) % rays];
                double dx = (r - l) * CanyonMath.Cos(s), dy = (r + l) * CanyonMath.Sin(s);
                b.Rim[k] = (float)(1.0 / Math.Max(dy / Math.Max(Math.Sqrt(dx * dx + dy * dy), 1e-6), 0.5));
            }
        }
        b.Corners = Corners(sharp);
        b.CornerR = new float[b.Corners.Length];
        for (int c = 0; c < b.Corners.Length; c++)
        {
            // Between two rays: the furthest of a few more is the corner itself.
            double at0 = b.Corners[c];
            b.CornerR[c] = sharp[(int)Math.Round(at0 * rays) % rays];
            if (b.Rim[(int)Math.Round(at0 * rays) % rays] > 0.0f)
                continue;
            foreach (double off in new[] { -0.7, -0.45, -0.2, 0.2, 0.45, 0.7 })
            {
                double turn = at0 + off / rays;
                float r = (float)Reach(p, e1, e2, Math.Tau * turn, 0.9 * b.CornerR[c], ta, tb, number, canals, out _);
                if (r > b.CornerR[c]) { b.CornerR[c] = r; b.Corners[c] = turn; }
            }
        }
        foreach (float r in b.R)
            mean += r / rays;
        if (mean < (settled ? 4.0f : 6.0f))
            return null;
        b.Mean = mean;
        if (!Ground(b, mean))
            return null;
        Vector2 qm = Plane(p, ta, tb);
        float h1 = CanalWallNative.Fract(number * 17.3f), h2 = CanalWallNative.Fract(number * 41.9f);
        float h3 = CanalWallNative.Fract(number * 73.1f);
        b.Height = (25.0f + 18.0f * N(qm.X + 11.0, qm.Y + 11.0, 900.0f) + 8.0f * (h1 - 0.5f)) * CanalWallNative.Smooth(2.0f, 22.0f, mean);
        b.Dome = Math.Min(0.14f * mean, 13.0f) * (0.7f + 0.6f * h2);
        b.Piece = settled;
        if (settled)
        {
            // A piece beside its cell's first block: as high as the blocks around however thin, a little lower where it meets it.
            b.Height = Math.Min((25.0f + 18.0f * N(qm.X + 11.0, qm.Y + 11.0, 900.0f)) * 0.9f, 2.4f * mean);
            b.Dome *= 0.4f;
        }
        b.Shoulder = Math.Min(3.5f + 4.0f * h3, 0.22f * mean);
        b.Tight = Math.Min(1.7f + 1.5f * h3, 0.22f * mean);
        if (stand < 1.0f)
        {
            b.Height *= stand;
            b.Dome *= stand;
            b.Shoulder = Math.Min(b.Shoulder, 0.5f * b.Height);
            b.Tight = Math.Min(b.Tight, 0.5f * b.Height);
        }
        return b;
    }

    /// <summary>Where an outline turns sharply (share of a turn): a coarse level keeps a column there, or the corners it cuts
    /// would leave holes between the blocks.</summary>
    private static double[] Corners(float[] r)
    {
        int n = r.Length, d = Math.Max(n / 40, 1);
        var bend = new double[n];
        for (int k = 0; k < n; k++)
        {
            double t = Math.Tau * d / n, a = r[(k + n - d) % n], c = r[(k + d) % n];
            // The way in and the way out, along the ray and across it.
            double ix = r[k] - a * CanyonMath.Cos(t), iy = a * CanyonMath.Sin(t), ox = c * CanyonMath.Cos(t) - r[k], oy = c * CanyonMath.Sin(t);
            bend[k] = CanyonMath.Atan2(ix * oy - iy * ox, ix * ox + iy * oy);
        }
        var found = new List<double>();
        for (int k = 0; k < n; k++)
        {
            bool most = bend[k] > 0.4;
            for (int j = 1; j <= d && most; j++)
                most = bend[k] >= bend[(k + j) % n] && bend[k] > bend[(k + n - j) % n];
            if (most)
                found.Add((double)k / n);
        }
        return found.ToArray();
    }

    /// <summary>The columns of a block's mesh (share of a turn), each corner of the outline on one.</summary>
    private static double[] Columns(Block b, int cols, out float[] radii, out bool[] corner)
    {
        var turns = new double[cols];
        corner = new bool[cols];
        radii = new float[cols];
        for (int c = 0; c < cols; c++)
            turns[c] = (double)c / cols;
        for (int k = 0; k < b.Corners.Length; k++)
        {
            double at = b.Corners[k];
            int c = (int)Math.Round(at * cols), i = (c + cols) % cols;
            turns[i] = at - Math.Floor((double)c / cols);
            radii[i] = b.CornerR[k];
            corner[i] = true;
        }
        for (int c = 0; c < cols; c++)
        {
            if (radii[c] <= 0.0f)
                radii[c] = At(b.R, turns[c]);
        }
        return turns;
    }

    /// <summary>The ground's colour on the nearest canal rim (p from the chunk's centre), as its wall wears it.</summary>
    private Color RimColour(Vector3 p, Color otherwise)
    {
        double r = 0, g = 0, b = 0, sum = 0;
        foreach (int v in _rimVertices)
        {
            double d = (_grid[v] - p).LengthSquared();
            if (d > 90.0 * 90.0)
                continue;
            double w = 1.0 / ((d + 4.0) * (d + 4.0));
            r += w * _colours[v].R; g += w * _colours[v].G; b += w * _colours[v].B; sum += w;
        }
        return sum > 0.0 ? new Color((float)(r / sum), (float)(g / sum), (float)(b / sum)) : otherwise;
    }

    /// <summary>The plane of the plateau's ground under the block (its canals' floor left out), and its colour.</summary>
    private bool Ground(Block b, float mean)
    {
        int v0 = Vertex(b.P, true), x0 = v0 % (_res + 1), y0 = v0 / (_res + 1);
        double pitch = (_grid[1] - _grid[0]).Length() + 1e-6;
        int reach = Math.Max((int)Math.Ceiling(Math.Max(mean, 1.6 * pitch) / pitch), 2);
        var near = new List<int>();
        // Wider when all that lies near is a canal's (a block over the chunk's edge).
        for (int wider = 0; wider < 5; wider++, reach *= 2)
        {
            near.Clear();
            for (int y = Math.Max(y0 - reach, 0); y <= Math.Min(y0 + reach, _res); y++)
            {
                for (int x = Math.Max(x0 - reach, 0); x <= Math.Min(x0 + reach, _res); x++)
                {
                    int v = y * (_res + 1) + x;
                    Vector3 u = (_centre + _grid[v]).Normalized();
                    if (_net.EdgeDistanceD(u.X, u.Y, u.Z, _radius, _spacing, _vtx) - _half > 1.0)
                        near.Add(v);
                }
            }
            if (near.Count >= 4)
                break;
        }
        if (near.Count == 0)
            return false;
        double n = 0, sx = 0, sy = 0, sh = 0, sxx = 0, syy = 0, sxy = 0, sxh = 0, syh = 0;
        double cr = 0, cg = 0, cb = 0, cn = 0, dr = 0, dg = 0, db = 0;
        foreach (int v in near)
        {
            Vector3 g = _centre + _grid[v], d = g - b.P;
            double h = g.Length() - _radius + (_over != null ? _over[v] : 0.0), x = d.Dot(b.E1), y = d.Dot(b.E2);
            n++; sx += x; sy += y; sh += h; sxx += x * x; syy += y * y; sxy += x * y; sxh += x * h; syh += y * h;
            if (_free[v] != 0 && v < _colours.Length)
            {
                cr += _colours[v].R; cg += _colours[v].G; cb += _colours[v].B; cn++;
                Color deep = _colours[v + _grid.Length < _colours.Length ? v + _grid.Length : v];
                dr += deep.R; dg += deep.G; db += deep.B;
            }
        }
        double mx = sx / n, my = sy / n, mh = sh / n;
        double cxx = sxx / n - mx * mx, cyy = syy / n - my * my, cxy = sxy / n - mx * my, cxh = sxh / n - mx * mh, cyh = syh / n - my * mh;
        double det = cxx * cyy - cxy * cxy;
        if (n >= 4 && det > 1.0)
        {
            b.Gx = Math.Clamp((cxh * cyy - cyh * cxy) / det, -0.3, 0.3);
            b.Gy = Math.Clamp((cyh * cxx - cxh * cxy) / det, -0.3, 0.3);
        }
        b.Alt = mh - b.Gx * mx - b.Gy * my;
        b.Foot = 3.0f;
        if (_over != null)
        {
            // A massif's foot is not flat: down to the lowest of it.
            foreach (int v in near)
            {
                Vector3 g = _centre + _grid[v], d = g - b.P;
                double low = b.Alt + b.Gx * d.Dot(b.E1) + b.Gy * d.Dot(b.E2) - (g.Length() - _radius + _over[v]);
                b.Foot = Math.Clamp((float)low + 2.0f, b.Foot, 25.0f);
            }
        }
        b.Colour = cn > 0 ? new Color((float)(cr / cn), (float)(cg / cn), (float)(cb / cn)) : new Color(0.5f, 0.5f, 0.5f);
        b.Deep = cn > 0 ? new Color((float)(dr / cn), (float)(dg / cn), (float)(db / cn)) : b.Colour;
        return true;
    }

    /// <summary>Where the outline's ray k of a block meets the ground (from the chunk's centre), at that share of it.</summary>
    public Vector3 RayPoint(int block, int ray, double share)
    {
        Block b = _blocks[block];
        double t = Math.Tau * ray / b.R.Length;
        return b.P + (b.E1 * CanyonMath.Cos(t) + b.E2 * CanyonMath.Sin(t)) * (b.R[ray] * share) - _centre;
    }

    /// <summary>Cuts a block's outline (shares per ray, 1 = whole), or takes the block away when too little is left.</summary>
    public bool Limit(int block, float[] shares)
    {
        Block b = _blocks[block];
        float mean = 0.0f;
        for (int k = 0; k < b.R.Length; k++)
        {
            float u = (float)k * shares.Length / b.R.Length;
            int a = (int)u;
            float share = Math.Min(shares[a % shares.Length], shares[(a + 1) % shares.Length]);
            b.R[k] *= share;
            if (share < 1.0f)
            {
                b.Open[k] = 1.0f;
                b.Rim[k] = 0.0f;
            }
            mean += b.R[k] / b.R.Length;
        }
        for (int c = 0; c < b.Corners.Length; c++)
        {
            double u = (b.Corners[c] - Math.Floor(b.Corners[c])) * shares.Length;
            b.CornerR[c] *= Math.Min(shares[(int)u % shares.Length], shares[((int)u + 1) % shares.Length]);
        }
        b.Mean = mean;
        b.Shoulder = Math.Min(b.Shoulder, 0.3f * mean);
        b.Tight = Math.Min(b.Tight, 0.3f * mean);
        b.Dome = Math.Min(b.Dome, 0.12f * mean);
        if (mean >= 14.0f)
            return true;
        b.Height = 0.0f;
        return false;
    }

    private static float Between(float[] r, double turn)
    {
        double u = (turn - Math.Floor(turn)) * r.Length;
        int a = (int)Math.Floor(u);
        float f = (float)(u - a);
        return r[a % r.Length] * (1.0f - f) + r[(a + 1) % r.Length] * f;
    }

    private static float At(float[] r, double turn)
    {
        double u = (turn - Math.Floor(turn)) * r.Length;
        int a = (int)Math.Floor(u), n = r.Length;
        float f = (float)(u - a), p0 = r[(a - 1 + n) % n], p1 = r[a % n], p2 = r[(a + 1) % n], p3 = r[(a + 2) % n];
        return p1 + 0.5f * f * (p2 - p0 + f * (2.0f * p0 - 5.0f * p1 + 4.0f * p2 - p3 + f * (3.0f * (p1 - p2) + p3 - p0)));
    }

    /// <summary>
    /// The mesh of some blocks at a level (0 the finest): vertices from the chunk's centre, normals, indices, CUSTOM0 (the
    /// way back to where the rock is read, then 5000 + metres to the edge on the back, 7000 + the share of the height
    /// above on the wall), colours, UV (x: how deep in a joint, 0 to 1) and CUSTOM2 (half floats: the way down to the block
    /// lying flat on the ground, which it rises from: lod_morph). drawn false: vertices and indices only.
    /// </summary>
    public Godot.Collections.Array Mesh(int[] which, int level, bool drawn)
    {
        int cols = Levels[level][0], back = Levels[level][1], shoulder = Levels[level][2], wall = Levels[level][3];
        int rows = 1 + back + shoulder + wall, per = cols * rows;
        var verts = new Vector3[per * which.Length];
        var norms = new Vector3[drawn ? verts.Length : 0];
        var custom = new float[drawn ? 4 * verts.Length : 0];
        var colour = new Color[drawn ? verts.Length : 0];
        var uv = new Vector2[drawn ? verts.Length : 0];
        var down2 = new byte[drawn ? 8 * verts.Length : 0];
        var idx = new List<int>();
        const float K = 2.7f;  // the canals' pillars, that much smaller
        for (int w = 0; w < which.Length; w++)
        {
            Block b = _blocks[which[w]];
            if (b.Height <= 0.0f)
                continue;
            int first = w * per;
            CanalWallNative.SlabPlane(b.Up, out Vector3 ta, out Vector3 tb);
            // The collision follows the relief of the finest level: the one drawn under the feet.
            float pitch = (float)Math.Tau * b.Mean / (drawn ? cols : Levels[0][0]);
            Vector3 o = b.Up * (_radius + b.Alt);
            double[] turns = Columns(b, cols, out float[] radii, out bool[] corner);
            for (int c = 0; c < cols; c++)
            {
                double turn = turns[c], t = Math.Tau * turn;
                Vector3 dir = b.E1 * CanyonMath.Cos(t) + b.E2 * CanyonMath.Sin(t);
                float R = Math.Max(radii[c], 1.0f), brow = 0.0f, open = Between(b.Open, turn);
                float rim = Between(b.Rim, turn);
                if (corner[c])
                    rim = Math.Max(rim, Math.Max(Between(b.Rim, turn - 1.0 / b.Rim.Length), Between(b.Rim, turn + 1.0 / b.Rim.Length)));
                bool canal = rim > 0.5f;
                float tilt = (float)(b.Gx * CanyonMath.Cos(t) + b.Gy * CanyonMath.Sin(t));
                Vector2 qe = Plane(b.P + dir * R, ta, tb);
                // Worn wide where the wall stands free; against the next block the edges are only chipped.
                float worn = b.Tight + (b.Shoulder - b.Tight) * open;
                if (pitch < 7.0f)
                    worn *= 0.6f + 0.8f * N(qe.X + 19.0, qe.Y + 19.0, 17.0f);
                // Over a canal the wall leans back as it goes up, here more than there; its foot stays on the canal's.
                float lean = canal ? rim * (1.0f + 14.0f * CanalWallNative.Smooth(0.35f, 0.7f, N(qe.X + 151.0, qe.Y + 151.0, 66.0f))) : 0.0f;
                lean = Math.Min(lean, 0.22f * R);
                float rs = Math.Max(R - worn - lean, 0.3f * R);
                Color rimAt = canal && drawn ? RimColour(o + dir * R - _centre, b.Deep) : b.Deep;
                for (int k = 0; k < rows; k++)
                {
                    float r, z, joint = 0.0f, onWall = 0.0f, down = 0.0f;
                    if (k <= back)
                    {
                        // The back: rings closer together towards the edge.
                        float s = (float)k / back;
                        s = 1.0f - (1.0f - s) * MathF.Sqrt(1.0f - s);
                        r = rs * s;
                        z = Top(b, s, dir, r, ta, tb, pitch, ref joint);
                        if (b.Canal && r > 0.3f * R)
                            z *= 1.0f - Fallen(b.P + dir * r, ta, tb);
                        brow = z;
                    }
                    else
                    {
                        float sv = Math.Min(worn * 1.25f, 0.62f * brow), phi = 0.5f * MathF.PI;
                        if (k <= back + shoulder)
                        {
                            phi *= (float)(k - back) / shoulder;
                            z = brow - sv * (1.0f - (float)CanyonMath.Cos(phi));
                        }
                        else
                        {
                            z = brow - sv + (-b.Foot - (brow - sv)) * (k - back - shoulder) / wall;
                        }
                        onWall = (float)CanyonMath.Sin(phi);
                        down = Math.Clamp((brow - z) / Math.Max(brow, 1.0f), 0.0f, 1.0f);
                        float proud = pitch < 7.0f ? CanalWallNative.Relief((float)qe.X * K, (float)qe.Y * K,
                            ((float)b.Alt + z) * K, 1000.0f, 1e6f, pitch * 1.4f) / K : 0.8f;
                        joint = canal ? 0.0f : Math.Clamp(1.0f - proud / 0.9f, 0.0f, 1.0f) * onWall;
                        // Never past its outline by more than a hand: along a canal the outline is the rim.
                        float swell = Math.Min(1.5f * (proud - 1.4f) + 1.4f * CanalWallNative.Smooth(7.0f, 0.0f, z), 0.4f);
                        swell *= 0.25f + 0.75f * open;
                        if (canal)
                        {
                            // The canal's wall goes on upwards: the same pillars, as far out of the rim, a little behind at the foot.
                            float d = pitch < 14.0f
                                ? CanalWallNative.Relief((float)qe.X, (float)qe.Y, (float)b.Alt + z, 1000.0f, 1e6f, pitch, true)
                                : 2.2f + CanalWallNative.Buttress((float)qe.X, (float)qe.Y, (float)b.Alt + z);
                            // A thin piece keeps to its rim: pushed out all round, it would hang over the canal.
                            if (b.Piece)
                                d = Math.Min(d, 1.5f);
                            swell = Math.Min((b.Piece ? 1.0f : rim) * (RimM + d - 0.6f * CanalWallNative.Smooth(3.0f, -2.0f, z)), ProudM);
                        }
                        // The collision's flat faces cut inside a round wall: half a metre out, one does not sink in it. Between
                        // two blocks they meet, further at the corners, where three do: nobody falls down a fissure.
                        float solid = 0.5f + (corner[c] ? 3.7f : 1.9f) * (1.0f - open);
                        r = rs + ((R - rs) + swell + (drawn ? 0.0f : solid)) * onWall;
                        r -= lean * onWall * Math.Clamp(z / Math.Max(brow - sv, 1.0f), 0.0f, 1.0f);
                    }
                    // On the sphere: the ground falls away from the tangent plane.
                    int v = first + c * rows + k;
                    verts[v] = o + dir * r + b.Up * (z + tilt * r - 0.5 * r * r / _radius) - _centre;
                    if (!drawn)
                        continue;
                    Vector3 to = dir * ((R - r) * onWall);
                    custom[4 * v] = (float)to.X; custom[4 * v + 1] = (float)to.Y; custom[4 * v + 2] = (float)to.Z;
                    custom[4 * v + 3] = onWall > 0.5f ? (canal ? 7010.0f : 7000.0f) + down : 5000.0f + Math.Max(R - r, 0.0f);
                    // Over a canal its foot has the very colour of the wall it stands on, at that place of the rim.
                    colour[v] = canal ? b.Colour.Lerp(rimAt, onWall * CanalWallNative.Smooth(0.05f, 0.8f, down))
                        : b.Colour.Lerp(b.Deep, onWall * CanalWallNative.Smooth(0.0f, 0.55f, down));
                    uv[v] = new Vector2(joint, b.Tone);
                    Vector3 fall = b.Up * Math.Min(LyingM - z, 0.0);
                    BitConverter.TryWriteBytes(down2.AsSpan(8 * v), (Half)fall.X);
                    BitConverter.TryWriteBytes(down2.AsSpan(8 * v + 2), (Half)fall.Y);
                    BitConverter.TryWriteBytes(down2.AsSpan(8 * v + 4), (Half)fall.Z);
                }
            }
            for (int c = 0; c < cols; c++)
            {
                int a0 = first + c * rows, b0 = first + (c + 1) % cols * rows;
                for (int k = 0; k + 1 < rows; k++)
                {
                    if (k > 0) { idx.Add(a0 + k); idx.Add(a0 + k + 1); idx.Add(b0 + k); }
                    idx.Add(b0 + k); idx.Add(a0 + k + 1); idx.Add(b0 + k + 1);
                }
            }
            if (!drawn)
                continue;
            for (int c = 0; c < cols; c++)
            {
                double t = Math.Tau * turns[c];
                Vector3 dir = b.E1 * CanyonMath.Cos(t) + b.E2 * CanyonMath.Sin(t);
                int me = first + c * rows, l = first + (c + cols - 1) % cols * rows, rr = first + (c + 1) % cols * rows;
                norms[me] = b.Up;
                for (int k = 1; k < rows; k++)
                {
                    Vector3 nn = (verts[me + Math.Min(k + 1, rows - 1)] - verts[me + k - 1]).Cross(verts[rr + k] - verts[l + k]);
                    // Out of the rock: up, and away from the middle.
                    // The back looks up, even where it falls steeply inwards; the wall looks out.
                    if (nn.Dot(k <= back ? b.Up : b.Up + dir) < 0.0)
                        nn = -nn;
                    norms[me + k] = nn.LengthSquared() > 0.0 ? nn.Normalized() : b.Up;
                }
            }
        }
        return new Godot.Collections.Array { verts, norms, idx.ToArray(), custom, colour, uv, down2 };
    }

    /// <summary>The faces of some blocks at a level, three corners each, for the collision. up: out of the ground; ground: how the
    /// terrain's own triangles turn seen from there (over or under 0), which these follow: the navmesh reads one side only.</summary>
    public Vector3[] Faces(int[] which, int level, Vector3 up, double ground)
    {
        Godot.Collections.Array a = Mesh(which, level, false);
        Vector3[] v = a[0].AsVector3Array();
        int[] idx = a[2].AsInt32Array();
        if (idx.Length == 0)
            return Array.Empty<Vector3>();
        bool turned = ground * (v[idx[1]] - v[idx[0]]).Cross(v[idx[2]] - v[idx[0]]).Dot(up) < 0.0;
        var o = new Vector3[idx.Length];
        for (int k = 0; k < idx.Length; k += 3)
        {
            o[k] = v[idx[k]];
            o[k + 1] = v[idx[turned ? k + 2 : k + 1]];
            o[k + 2] = v[idx[turned ? k + 1 : k + 2]];
        }
        return o;
    }

    /// <summary>Where a piece of the plateau's brow fell into the canal: the share of its height the block lost at p.</summary>
    private float Fallen(Vector3 p, Vector3 ta, Vector3 tb)
    {
        Vector2 q = Plane(p, ta, tb);
        float here = CanalWallNative.Smooth(0.54f, 0.64f, N(q.X + 307.0, q.Y + 307.0, 74.0f));
        if (here <= 0.0f)
            return 0.0f;
        Vector3 u = p.Normalized();
        double d = _net.EdgeDistanceD(u.X, u.Y, u.Z, _radius, _spacing, _vtx) - _half;
        return 0.55f * here * CanalWallNative.Smooth(38.0f, 14.0f, (float)d);
    }

    /// <summary>The height of a block's back over the ground, at the share s of the way to its shoulder.</summary>
    private float Top(Block b, float s, Vector3 dir, float r, Vector3 ta, Vector3 tb, float pitch, ref float joint)
    {
        Vector2 q = Plane(b.P + dir * r, ta, tb);
        float x = (float)q.X, y = (float)q.Y;
        float z = b.Height + b.Dome * (1.0f - s * s * (0.75f + 0.25f * s * s));
        if (pitch > 14.0f)
            return z;
        z += (N(x + 3.0f, y + 3.0f, 61.0f) - 0.5f) * 5.0f;
        if (pitch > 6.0f)
            return z;
        z += (N(x + 9.0f, y + 9.0f, 21.0f) - 0.5f) * 2.8f;
        // Healed cracks part the back into swellings of its own (the shader's joints of 64 m).
        float wx = (N(x + 13.0f, y + 13.0f, 26.0f) - 0.5f) * 17.0f, wy = (N(x + 57.0f, y + 57.0f, 26.0f) - 0.5f) * 17.0f;
        float e = CanalWallNative.Cells(x + wx, y + wy, 64.0f, out float id);
        float soft = 1.0f - CanalWallNative.Smooth(0.0f, 15.0f, e);
        z += 1.6f * (id - 0.5f) * (1.0f - soft) - 1.5f * soft * soft
            - 0.8f * (1.0f - CanalWallNative.Smooth(0.0f, MathF.Max(2.2f, 2.5f * pitch), e));
        joint = 1.0f - CanalWallNative.Smooth(0.0f, 1.3f, e);
        return z;
    }
}
