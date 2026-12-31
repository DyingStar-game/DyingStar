using System;
using System.Collections.Generic;
using System.Numerics;
using System.Runtime.CompilerServices;

/// <summary>
/// Charpy, the frame (docs/CHARPY.md): the crash itself, worked out on a lattice of points and beams that fills the
/// body. Pure mathematics, no Godot type: CharpyFrameNative is what the game calls.
///
/// The lattice is a regular grid over the body. Its cells hold more or less metal (AddTriangle): that is their mass and
/// their strength, as strong and as heavy as what it is made of (Stuff). Neighbouring points are held by beams, elastic up to a
/// yield force, then plastic: past it a beam keeps its new length, and what it took is the energy of the crash. For a blow, every point starts at the velocity the
/// body had (Run), meets the obstacle -- a depth map seen along the way of the blow -- and the front rows fold because
/// everything behind them still pushes. Nothing says how deep a dent should be: a wall flattens, a pole cuts in, a corner
/// twists the body, and twice the speed crushes four times the energy, as the real thing does.
///
/// The time step is explicit (StepS): a few hundred steps for the tenth of a second a blow lasts, then nothing until the
/// next one. The result is where each point went, its rigid motion taken out (that one belongs to the physics engine).
/// </summary>
public sealed class CharpyFrameSim
{
    /// <summary>The time step, as a share of the longest one the stiffest point of the lattice stands.</summary>
    private const float STEADY = 0.358f;
    /// <summary>Longest a blow lasts (s) on a body one metre long: it grows as the square root of the length.</summary>
    private const float LASTS_S = 0.075f;
    /// <summary>Strain at which a beam yields: under it, it springs back.</summary>
    private const float YIELD_STRAIN = 0.028f;
    /// <summary>A beam shorter than this share of its first length is packed metal: it hardens fast.</summary>
    private const float PACKED = 0.38f;
    private const float PACKED_HARDENING = 30f;
    /// <summary>A beam of steel pulled past this many times its first length is torn: it holds nothing any more.</summary>
    public const float TORN = 1.55f;
    /// <summary>Share of the critical damping a beam has along itself.</summary>
    private const float DAMPING = 0.25f;
    /// <summary>Friction of the metal against what it hits.</summary>
    private const float FRICTION = 0.45f;
    /// <summary>A point found deeper than this share of a cell inside the obstacle came in by its side.</summary>
    private const float SIDE = 0.3f;
    /// <summary>What a cell holding any metal is worth at least, the mean cell being 1.</summary>
    private const float LEAST_FILL = 0.25f;

    private static readonly int[][] Ways =
    {
        new[] {1, 0, 0}, new[] {0, 1, 0}, new[] {0, 0, 1},
        new[] {1, 1, 0}, new[] {1, -1, 0}, new[] {1, 0, 1}, new[] {1, 0, -1}, new[] {0, 1, 1}, new[] {0, 1, -1},
        new[] {1, 1, 1}, new[] {1, 1, -1}, new[] {1, -1, 1}, new[] {1, -1, -1},
    };

    public readonly int Nx, Ny, Nz;
    public readonly float Cell;
    public readonly float[] Origin;
    public int Count => Nx * Ny * Nz;

    private readonly Fill[] _fill;       // per cell
    private readonly float[] _rest;      // per point: 3 coordinates
    private readonly float[] _mass;      // per point (0 = no metal around: it only follows)
    private readonly List<float> _samples = new();  // points of the metal itself: 3 coordinates each

    private Beam[] _beams = Array.Empty<Beam>();
    private float _torn = TORN;

    /// <summary>Time step (s) and longest a blow lasts (s), for this body (Build).</summary>
    public float StepS { get; private set; }
    public float MaxS { get; private set; }

    /// <summary>What a sheet is made of, beside plain steel (1 everywhere): its density, the strength it yields at, how far it bends
    /// and still springs back, how far it is pulled before it tears; and whether it breaks clean instead of folding.</summary>
    public readonly record struct Stuff(float Density, float Strength, float Spring, float Stretch, bool Brittle)
    {
        public static readonly Stuff Steel = new(1f, 1f, 1f, 1f, false);
    }

    /// <summary>What a cell holds: its metal (m2), the same as heavy, as strong as steel would be, then how far that springs back, how
    /// far it stretches and how much of it breaks clean, each counted for as much as it is strong. Build makes them shares.</summary>
    private struct Fill
    {
        public float Area, Heavy, Strong, Spring, Stretch, Clean;

        public void Add(in Fill o, float share)
        {
            Area += o.Area * share;
            Heavy += o.Heavy * share;
            Strong += o.Strong * share;
            Spring += o.Spring * share;
            Stretch += o.Stretch * share;
            Clean += o.Clean * share;
        }
    }

    /// <summary>A beam between points A and B: its first length and the one it has now (m), the force it yields at (N), its
    /// stiffness (N/m), its damping (N.s/m), and the lengths (m) past which it breaks: pulled, or crushed (0: it packs).</summary>
    private struct Beam
    {
        public int A, B;
        public float First, Length, Force, Stiff, Damp, Longest, Shortest;
    }

    /// <summary>A point against the obstacle: how far the obstacle gave way in front of it (m), and where it last was across the
    /// blow with nothing on it.</summary>
    private struct Touch
    {
        public float Dent, U, V;
        public bool Free;
    }

    /// <summary>What one blow gave.</summary>
    public sealed class Blow
    {
        /// <summary>The energy the beams took (J), how far a point went at most (m), the time it lasted (s), the steps, the beams
        /// torn since the body was new.</summary>
        public float Plastic, Depth, Seconds;
        public int Steps, Torn;
        /// <summary>The body's own motion meanwhile, for the physics engine: the turn (3 x 3, row by row) and the shift (m) of
        /// its frame, then the velocity (m/s) and the spin (rad/s) it leaves with. In the frame it had before, relative to the
        /// obstacle's velocity before.</summary>
        public readonly float[] Turn = new float[9];
        public readonly float[] Shift = new float[3];
        public Vector3 Velocity, Spin;
        /// <summary>The shapes it went through (3 numbers per point, m), when they were asked for, and when (s) each was.</summary>
        public readonly List<float[]> Shapes = new();
        public readonly List<float> When = new();
    }

    public CharpyFrameSim(float ox, float oy, float oz, float cell, int nx, int ny, int nz)
    {
        Origin = new[] {ox, oy, oz};
        Cell = cell;
        Nx = nx;
        Ny = ny;
        Nz = nz;
        _fill = new Fill[(nx - 1) * (ny - 1) * (nz - 1)];
        _rest = new float[Count * 3];
        _mass = new float[Count];
        for (int z = 0, i = 0; z < nz; z++)
        {
            for (int y = 0; y < ny; y++)
            {
                for (int x = 0; x < nx; x++, i += 3)
                {
                    _rest[i] = ox + x * cell;
                    _rest[i + 1] = oy + y * cell;
                    _rest[i + 2] = oz + z * cell;
                }
            }
        }
    }

    public int Beams => _beams.Length;
    private Vector3 Rest(int i) => new(_rest[i * 3], _rest[i * 3 + 1], _rest[i * 3 + 2]);
    public float MassOf(int i) => _mass[i];
    private int Index(int x, int y, int z) => x + Nx * (y + Ny * z);

    private int CellAt(float x, float y, float z)
    {
        int cx = Math.Clamp((int)((x - Origin[0]) / Cell), 0, Nx - 2);
        int cy = Math.Clamp((int)((y - Origin[1]) / Cell), 0, Ny - 2);
        int cz = Math.Clamp((int)((z - Origin[2]) / Cell), 0, Nz - 2);
        return cx + (Nx - 1) * (cy + (Ny - 1) * cz);
    }

    /// <summary>Whether (x, y, z) is in the lattice: what is not belongs to another part of the body.</summary>
    private bool Holds(float x, float y, float z)
    {
        float slack = 0.05f * Cell;
        return x > Origin[0] - slack && y > Origin[1] - slack && z > Origin[2] - slack && x < Origin[0] + (Nx - 1) * Cell + slack
                && y < Origin[1] + (Ny - 1) * Cell + slack && z < Origin[2] + (Nz - 1) * Cell + slack;
    }

    /// <summary>One triangle of the body's metal (m, the body's frame), made of [param stuff].</summary>
    public void AddTriangle(ReadOnlySpan<float> t, in Stuff stuff)
    {
        float ux = t[3] - t[0], uy = t[4] - t[1], uz = t[5] - t[2], vx = t[6] - t[0], vy = t[7] - t[1], vz = t[8] - t[2];
        float nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
        float area = 0.5f * MathF.Sqrt(nx * nx + ny * ny + nz * nz);
        float longest = MathF.Sqrt(MathF.Max(ux * ux + uy * uy + uz * uz, vx * vx + vy * vy + vz * vz));
        int cuts = Math.Clamp((int)MathF.Ceiling(longest / (Cell * 0.33f)), 1, 48);
        float share = area / (cuts * cuts);
        var one = new Fill
        {
            Area = 1f, Heavy = stuff.Density, Strong = stuff.Strength, Spring = stuff.Strength * stuff.Spring,
            Stretch = stuff.Strength * stuff.Stretch, Clean = stuff.Brittle ? stuff.Strength : 0f,
        };
        for (int i = 0; i < cuts; i++)
        {
            for (int j = 0; j < cuts; j++)
            {
                float s = (i + 0.333f) / cuts, r = (j + 0.333f) / cuts;
                if (s + r > 1f)  // the other half of the parallelogram, folded back on the triangle
                {
                    s = 1f - s;
                    r = 1f - r;
                }
                float px = t[0] + ux * s + vx * r, py = t[1] + uy * s + vy * r, pz = t[2] + uz * s + vz * r;
                if (!Holds(px, py, pz))
                {
                    continue;
                }
                _fill[CellAt(px, py, pz)].Add(one, share);
                if (((i + j) & 1) == 0)
                {
                    _samples.Add(px);
                    _samples.Add(py);
                    _samples.Add(pz);
                }
            }
        }
        for (int c = 0; c < 9; c += 3)
        {
            if (Holds(t[c], t[c + 1], t[c + 2]))
            {
                _samples.Add(t[c]);
                _samples.Add(t[c + 1]);
                _samples.Add(t[c + 2]);
            }
        }
    }

    /// <summary>The metal is all there: the masses ([param mass] kg in all) and the beams, whose strength is such that a flat
    /// wall across the whole body meets about [param crushForce] N, were it all of steel. [param torn]: how many times its length a
    /// beam of steel is pulled before it tears.</summary>
    public void Build(float mass, float crushForce, float torn = TORN)
    {
        _torn = torn;
        float sum = 0f;
        int full = 0;
        foreach (Fill f in _fill)
        {
            sum += f.Area;
            full += f.Area > 1e-5f ? 1 : 0;
        }
        float mean = full > 0 ? sum / full : 1f;
        for (int i = 0; i < _fill.Length; i++)
        {
            Fill was = _fill[i];
            _fill[i] = default;
            if (was.Area > 1e-5f)
            {
                _fill[i].Add(was, Math.Clamp(MathF.Sqrt(was.Area / mean), LEAST_FILL, 2.5f) / was.Area);
            }
        }
        var share = new float[Count];
        float all = 0f;
        for (int z = 0; z < Nz - 1; z++)
        {
            for (int y = 0; y < Ny - 1; y++)
            {
                for (int x = 0; x < Nx - 1; x++)
                {
                    float f = _fill[x + (Nx - 1) * (y + (Ny - 1) * z)].Heavy;
                    if (f <= 0f)
                    {
                        continue;
                    }
                    all += f;
                    for (int c = 0; c < 8; c++)
                    {
                        share[Index(x + (c & 1), y + ((c >> 1) & 1), z + (c >> 2))] += f / 8f;
                    }
                }
            }
        }
        // A point at the edge of the metal is light: brought up to a share of the mean, the step would not hold otherwise.
        int held = 0;
        foreach (float s in share)
        {
            held += s > 0f ? 1 : 0;
        }
        float least = held > 0 ? 0.4f * all / held : 0f, total = 0f;
        for (int i = 0; i < Count; i++)
        {
            share[i] = share[i] > 0f ? MathF.Max(share[i], least) : 0f;
            total += share[i];
        }
        for (int i = 0; i < Count; i++)
        {
            _mass[i] = total > 0f ? mass * share[i] / total : 0f;
        }
        BuildBeams(crushForce);
    }

    private void BuildBeams(float strength)
    {
        var beams = new List<Beam>();
        // The beams of a full row share the crush force: Nx x Ny of them along the body, the slanted ones helping.
        float each = strength / ((Nx - 1) * (Ny - 1)) * 0.42f;
        for (int z = 0; z < Nz; z++)
        {
            for (int y = 0; y < Ny; y++)
            {
                for (int x = 0; x < Nx; x++)
                {
                    foreach (int[] w in Ways)
                    {
                        int x2 = x + w[0], y2 = y + w[1], z2 = z + w[2];
                        if (x2 >= Nx || y2 < 0 || y2 >= Ny || z2 < 0 || z2 >= Nz)
                        {
                            continue;
                        }
                        Fill fill = SharedFill(x, y, z, x2, y2, z2);
                        if (fill.Strong <= 0f)
                        {
                            continue;
                        }
                        int order = Math.Abs(w[0]) + Math.Abs(w[1]) + Math.Abs(w[2]);
                        var beam = new Beam {A = Index(x, y, z), B = Index(x2, y2, z2), First = Cell * MathF.Sqrt(order)};
                        beam.Force = each * fill.Strong * (order == 1 ? 1f : order == 2 ? 0.5f : 0.35f)
                                * (0.75f + 0.5f * Hash(beams.Count));  // no two beams alike: it folds here, not there
                        beam.Stiff = beam.Force / (YIELD_STRAIN * fill.Spring / fill.Strong * beam.First);
                        float holds = (_torn - 1f) * fill.Stretch / fill.Strong;
                        beam.Longest = (1f + holds) * beam.First;
                        beam.Shortest = fill.Clean > 0.5f * fill.Strong ? (1f - MathF.Min(holds, 0.9f)) * beam.First : 0f;
                        beam.Damp = 2f * DAMPING * MathF.Sqrt(beam.Stiff * MathF.Min(_mass[beam.A], _mass[beam.B]) * 0.5f);
                        beams.Add(beam);
                    }
                }
            }
        }
        _beams = beams.ToArray();
        var stiff = new float[Count];
        foreach (Beam b in _beams)
        {
            stiff[b.A] += b.Stiff;
            stiff[b.B] += b.Stiff;
        }
        float worst = 1f;
        for (int i = 0; i < Count; i++)
        {
            worst = _mass[i] > 0f ? MathF.Max(worst, stiff[i] / _mass[i]) : worst;
        }
        StepS = STEADY * 2f / MathF.Sqrt(2f * worst);
        MaxS = LASTS_S * MathF.Sqrt(Cell * (Math.Max(Nx, Math.Max(Ny, Nz)) - 1));
    }

    /// <summary>The metal of the cells both ends of a beam are corners of (none: no beam).</summary>
    private Fill SharedFill(int x, int y, int z, int x2, int y2, int z2)
    {
        var sum = new Fill();
        int cells = 0;
        for (int cz = Math.Max(z, z2) - 1; cz <= Math.Min(z, z2); cz++)
        {
            for (int cy = Math.Max(y, y2) - 1; cy <= Math.Min(y, y2); cy++)
            {
                for (int cx = Math.Max(x, x2) - 1; cx <= Math.Min(x, x2); cx++)
                {
                    cells++;
                    if (cx >= 0 && cy >= 0 && cz >= 0 && cx < Nx - 1 && cy < Ny - 1 && cz < Nz - 1)
                    {
                        sum.Add(_fill[cx + (Nx - 1) * (cy + (Ny - 1) * cz)], 1f);
                    }
                }
            }
        }
        var mean = new Fill();
        mean.Add(sum, cells > 0 ? 1f / cells : 0f);
        return mean;
    }

    private static float Hash(int n)
    {
        uint h = (uint)n * 2654435761u;
        h ^= h >> 15;
        h *= 2246822519u;
        h ^= h >> 13;
        return (h & 0xFFFFFF) / (float)0x1000000;
    }

    /// <summary>The obstacle, seen from the body along the way of the blow.</summary>
    public sealed class Obstacle
    {
        /// <summary>The way of the blow (unit, from the body to the obstacle) and the two axes across it.</summary>
        public Vector3 D, E, F;
        /// <summary>Nu x Nv depths (m along D from the body's origin), Step m apart from (U0, V0) along E and F.
        /// float.MaxValue where there is nothing.</summary>
        public float[] Map;
        public int Nu, Nv;
        public float U0, V0, Step;
        /// <summary>Its mass (kg): PositiveInfinity for what does not move.</summary>
        public float Mass = float.PositiveInfinity;
        /// <summary>The pressure (Pa) under which it gives way itself: PositiveInfinity for rock, a wall.</summary>
        public float Yields = float.PositiveInfinity;
        /// <summary>The nearest it is anywhere: a point short of it touches nothing.</summary>
        public float First = float.NegativeInfinity;
        /// <summary>Whether it is brought up to the body, as it is bent by then, before the blow starts: its depths only tell its
        /// shape.</summary>
        public bool Comes;

        /// <summary>The nearest it is within [param half] m of (u, v), its edge going on past the map.</summary>
        public float Nearest(float u, float v, float half)
        {
            int u0 = Math.Clamp((int)MathF.Ceiling((u - half - U0) / Step), 0, Nu - 1), u1 = Math.Clamp((int)((u + half - U0) / Step), u0, Nu - 1);
            int v0 = Math.Clamp((int)MathF.Ceiling((v - half - V0) / Step), 0, Nv - 1), v1 = Math.Clamp((int)((v + half - V0) / Step), v0, Nv - 1);
            float best = float.MaxValue;
            for (int j = v0; j <= v1; j++)
            {
                for (int i = u0; i <= u1; i++)
                {
                    best = MathF.Min(best, Map[i + Nu * j]);
                }
            }
            return best;
        }
    }

    /// <summary>One blow. [param moved]: how far each point was from its place before it (3 per point, m), changed into
    /// how far it is after. [param v] (m/s) and [param w] (rad/s): the body's velocity and spin relative to the obstacle just
    /// before, in its own frame, [param com] its centre of mass. [param every] (s): also keep the shapes it goes through, so far
    /// apart (0: the last one only); [param longest] (s): it is cut short then, another blow comes. Nothing of this object changes: a model has one lattice, and any number of its bodies crash at
    /// once.</summary>
    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    public Blow Run(float[] moved, Vector3 v, Vector3 w, Vector3 com, Obstacle wall, float every = 0f,
            float longest = float.MaxValue)
    {
        int n = Count;
        var p = new Vector3[n];
        var s = new Vector3[n];
        var push = new Vector3[n];
        for (int i = 0; i < n; i++)
        {
            p[i] = Rest(i) + new Vector3(moved[i * 3], moved[i * 3 + 1], moved[i * 3 + 2]);
            s[i] = v + Vector3.Cross(w, p[i] - com);
        }
        var beams = new Beam[_beams.Length];
        int held = 0;
        foreach (Beam b in _beams)
        {
            Beam mine = b;
            mine.Length = Vector3.Distance(p[b.A], p[b.B]);
            if (mine.Length <= b.Longest && mine.Length >= b.Shortest)
            {
                beams[held++] = mine;
            }
        }
        int whole = held;
        // What stood in front is gone: what comes behind has this long to reach the obstacle in its turn.
        float follows = 1.2f * Cell / MathF.Max(v.Length(), 1f);
        float[] skin = Skin(wall);
        var touch = new Touch[n];
        float gone = 0f, speed = 0f, hold = wall.Yields * Cell * Cell;
        var blow = new Blow();
        int still = 0;
        float step = StepS;
        if (wall.Comes)
        {
            gone = -Gap(p, skin, wall);
        }
        for (float t = 0f; t < MathF.Min(MaxS, longest); t += step)
        {
            blow.Steps++;
            Array.Clear(push);
            blow.Plastic += Pull(beams, ref held, p, s, push);
            float taken = 0f;
            bool closing = false;
            for (int i = 0; i < n; i++)
            {
                if (_mass[i] > 0f)
                {
                    s[i] += push[i] * (step / _mass[i]);
                    p[i] += s[i] * step;
                    taken += Meet(ref p[i], ref s[i], ref touch[i], skin[i], _mass[i], wall, gone, speed, hold, ref closing);
                }
            }
            speed += taken / wall.Mass;  // 0 for what does not move
            gone += speed * step;
            // It has left the obstacle, or goes away from it as a whole: the metal has said what it had to.
            still = !closing || ((blow.Steps & 7) == 0 ? Away(s, wall.D, speed) : still > 0) ? still + 1 : 0;
            if (still * step > (held < whole ? MathF.Max(MaxS / 16f, follows) : MaxS / 16f) && t > MaxS / 8f)
            {
                break;
            }
            if (every > 0f && t + step >= every * (blow.Shapes.Count + 1))
            {
                var shape = new float[n * 3];
                TakeRigidOut(p, shape, new Blow());
                Follow(shape);
                blow.Shapes.Add(shape);
                blow.When.Add(t + step);
            }
        }
        blow.Torn = _beams.Length - held;
        blow.Seconds = blow.Steps * step;
        Leave(p, s, blow);
        Settle(beams, held, p);
        TakeRigidOut(p, moved, blow);
        Follow(moved);
        for (int i = 0; i < n; i++)
        {
            if (_mass[i] > 0f)
            {
                blow.Depth = MathF.Max(blow.Depth, new Vector3(moved[i * 3], moved[i * 3 + 1], moved[i * 3 + 2]).Length());
            }
        }
        return blow;
    }

    /// <summary>How far the obstacle is from the body (m, along the way of the blow).</summary>
    private float Gap(Vector3[] p, float[] skin, Obstacle o)
    {
        float gap = float.MaxValue;
        for (int i = 0; i < p.Length; i++)
        {
            if (_mass[i] > 0f && skin[i] > -Cell)
            {
                float there = o.Nearest(Vector3.Dot(p[i], o.E), Vector3.Dot(p[i], o.F), Cell * 0.5f);
                gap = there < float.MaxValue ? MathF.Min(gap, there - Vector3.Dot(p[i], o.D) - skin[i]) : gap;
            }
        }
        return gap < float.MaxValue ? gap : 0f;
    }

    /// <summary>Whether the body as a whole goes away from an obstacle going at [param speed] m/s along [param way].</summary>
    private bool Away(Vector3[] s, Vector3 way, float speed)
    {
        float momentum = 0f, sum = 0f;
        for (int i = 0; i < s.Length; i++)
        {
            momentum += Vector3.Dot(s[i], way) * _mass[i];
            sum += _mass[i];
        }
        return momentum < (speed - 0.3f) * sum;
    }

    /// <summary>Every beam still whole ([param held] of them, at the head of [param beams]) pulls or pushes its two ends.
    /// Returns the energy they took (J).</summary>
    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    private float Pull(Beam[] beams, ref int held, Vector3[] p, Vector3[] s, Vector3[] push)
    {
        float took = 0f;
        for (int k = 0; k < held; k++)
        {
            ref Beam b = ref beams[k];
            Vector3 d = p[b.B] - p[b.A];
            float now = d.Length();
            if (now < 1e-5f)
            {
                continue;
            }
            d /= now;
            float f = b.Stiff * (now - b.Length);
            if (MathF.Abs(f) > b.Force)
            {
                float yields = b.Force, ratio = b.Length / b.First;
                if (ratio < PACKED && f < 0f)
                {
                    yields *= 1f + PACKED_HARDENING * (PACKED - ratio);
                }
                if (MathF.Abs(f) > yields)
                {
                    float past = (f - MathF.CopySign(yields, f)) / b.Stiff;
                    b.Length += past;
                    took += yields * MathF.Abs(past);
                    f = MathF.CopySign(yields, f);
                    if (b.Length > b.Longest || b.Length < b.Shortest)
                    {
                        beams[k--] = beams[--held];  // torn, or broken: it holds nothing any more
                        continue;
                    }
                }
            }
            Vector3 pull = d * (f + b.Damp * Vector3.Dot(s[b.B] - s[b.A], d));
            push[b.A] += pull;
            push[b.B] -= pull;
        }
        return took;
    }

    /// <summary>A point against the obstacle, which has gone [param gone] m and goes at [param speed] m/s. Returns the
    /// momentum it gave it (kg.m/s).</summary>
    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private float Meet(ref Vector3 p, ref Vector3 s, ref Touch touch, float skin, float mass, Obstacle o, float gone, float speed,
            float hold, ref bool closing)
    {
        float along = Vector3.Dot(p, o.D) + skin;
        if (along <= o.First + gone)
        {
            return 0f;
        }
        float u = Vector3.Dot(p, o.E), v = Vector3.Dot(p, o.F);
        float back = along - o.Nearest(u, v, Cell * 0.5f) - gone - touch.Dent;
        if (back <= 0f)
        {
            touch.U = u;
            touch.V = v;
            touch.Free = true;
            return 0f;
        }
        if (back > SIDE * Cell && touch.Free)  // it came in by the side (a pole, a corner): it stays beside, it does not jump in front
        {
            p += o.E * (touch.U - u) + o.F * (touch.V - v);
            s = o.D * Vector3.Dot(s, o.D);
            return 0f;
        }
        float into = Vector3.Dot(s, o.D) - speed, lost = 0f;
        if (into > 0f)
        {
            closing = true;
            float stop = mass * into, can = hold * StepS;
            lost = into;
            if (stop > can)  // the obstacle gives way: it keeps the mark
            {
                touch.Dent += back;
                back = 0f;
                lost = into * can / stop;
            }
            Vector3 along2 = s - o.D * (into + speed);
            float slide = along2.Length();
            s -= o.D * lost + along2 * (slide > 1e-4f ? MathF.Min(FRICTION * lost / slide, 1f) : 0f);
        }
        p -= o.D * back;
        return mass * lost;
    }

    /// <summary>How far past each point its metal reaches along the way of the blow (m, less than a cell, often negative:
    /// the grid is a box, the body is not).</summary>
    private float[] Skin(Obstacle o)
    {
        var skin = new float[Count];
        Array.Fill(skin, -10f * Cell);
        for (int k = 0; k < _samples.Count; k += 3)
        {
            float x = (_samples[k] - Origin[0]) / Cell, y = (_samples[k + 1] - Origin[1]) / Cell, z = (_samples[k + 2] - Origin[2]) / Cell;
            int cx = Math.Clamp((int)x, 0, Nx - 2), cy = Math.Clamp((int)y, 0, Ny - 2), cz = Math.Clamp((int)z, 0, Nz - 2);
            for (int c = 0; c < 8; c++)
            {
                int qx = cx + (c & 1), qy = cy + ((c >> 1) & 1), qz = cz + (c >> 2);
                var off = new Vector3(x - qx, y - qy, z - qz) * Cell;
                float ahead = Vector3.Dot(off, o.D);
                float across = MathF.Max(MathF.Abs(Vector3.Dot(off, o.E)), MathF.Abs(Vector3.Dot(off, o.F)));
                if (across > Cell * 0.62f || ahead > Cell * 0.5f)
                {
                    continue;  // the metal of another point
                }
                int i = Index(qx, qy, qz);
                skin[i] = MathF.Max(skin[i], ahead);
            }
        }
        return skin;
    }

    /// <summary>The motion the body leaves with: its velocity and its spin, from what every point still has.</summary>
    private void Leave(Vector3[] p, Vector3[] s, Blow blow)
    {
        Vector3 centre = Vector3.Zero, velocity = Vector3.Zero, spin = Vector3.Zero;
        float sum = 0f;
        for (int i = 0; i < p.Length; i++)
        {
            centre += p[i] * _mass[i];
            velocity += s[i] * _mass[i];
            sum += _mass[i];
        }
        centre /= sum;
        velocity /= sum;
        float xx = 0f, yy = 0f, zz = 0f, xy = 0f, xz = 0f, yz = 0f;
        for (int i = 0; i < p.Length; i++)
        {
            Vector3 r = p[i] - centre;
            spin += Vector3.Cross(r, s[i] - velocity) * _mass[i];
            xx += _mass[i] * r.X * r.X;
            yy += _mass[i] * r.Y * r.Y;
            zz += _mass[i] * r.Z * r.Z;
            xy += _mass[i] * r.X * r.Y;
            xz += _mass[i] * r.X * r.Z;
            yz += _mass[i] * r.Y * r.Z;
        }
        var inertia = new Matrix4x4(yy + zz, -xy, -xz, 0f, -xy, xx + zz, -yz, 0f, -xz, -yz, xx + yy, 0f, 0f, 0f, 0f, 1f);
        blow.Velocity = velocity;
        blow.Spin = Matrix4x4.Invert(inertia, out Matrix4x4 inverse) ? Vector3.Transform(spin, inverse) : Vector3.Zero;
    }

    /// <summary>The beams spring back the little they still can: a few damped turns with nothing in front.</summary>
    private void Settle(Beam[] beams, int held, Vector3[] p)
    {
        for (int turn = 0; turn < 12; turn++)
        {
            for (int k = 0; k < held; k++)
            {
                ref Beam b = ref beams[k];
                Vector3 d = p[b.B] - p[b.A];
                float now = d.Length();
                if (now > 1e-5f)
                {
                    float ma = _mass[b.A], mb = _mass[b.B];
                    d *= 0.3f * (now - b.Length) / now / (ma + mb);
                    p[b.A] += d * mb;
                    p[b.B] -= d * ma;
                }
            }
        }
    }

    /// <summary>[param p] brought back over the body as it stands: the turn and the shift that lay the points that kept their
    /// shape on their first places are the physics engine's business. What is left is the deformation, [param moved].</summary>
    private void TakeRigidOut(Vector3[] p, float[] moved, Blow blow)
    {
        int n = Count;
        var strain = new float[n];
        foreach (Beam b in _beams)
        {
            float e = MathF.Abs(Vector3.Distance(p[b.A], p[b.B]) / b.First - 1f);
            strain[b.A] = MathF.Max(strain[b.A], e);
            strain[b.B] = MathF.Max(strain[b.B], e);
        }
        var weight = new float[n];
        for (int i = 0; i < n; i++)
        {
            float e = strain[i] * 12f;
            weight[i] = _mass[i] / (1f + e * e * e * e);
        }
        double[] r = {1, 0, 0, 0, 1, 0, 0, 0, 1};
        var from = new double[3];
        var to = new double[3];
        double sum = 0;
        for (int i = 0; i < n; i++)
        {
            for (int c = 0; c < 3; c++)
            {
                from[c] += weight[i] * p[i][c];
                to[c] += weight[i] * _rest[i * 3 + c];
            }
            sum += weight[i];
        }
        if (sum <= 0)
        {
            return;
        }
        for (int c = 0; c < 3; c++)
        {
            from[c] /= sum;
            to[c] /= sum;
        }
        for (int turn = 0; turn < 20; turn++)  // the best turn, by small ones
        {
            var torque = new double[3];
            double inertia = 1e-9;
            for (int i = 0; i < n; i++)
            {
                if (weight[i] <= 0f)
                {
                    continue;
                }
                double x = p[i].X - from[0], y = p[i].Y - from[1], z = p[i].Z - from[2];
                double ax = r[0] * x + r[1] * y + r[2] * z, ay = r[3] * x + r[4] * y + r[5] * z, az = r[6] * x + r[7] * y + r[8] * z;
                double bx = _rest[i * 3] - to[0], by = _rest[i * 3 + 1] - to[1], bz = _rest[i * 3 + 2] - to[2];
                torque[0] += weight[i] * (ay * bz - az * by);
                torque[1] += weight[i] * (az * bx - ax * bz);
                torque[2] += weight[i] * (ax * by - ay * bx);
                inertia += weight[i] * (ax * bx + ay * by + az * bz);
            }
            double wx = torque[0] / inertia, wy = torque[1] / inertia, wz = torque[2] / inertia;
            double angle = Math.Sqrt(wx * wx + wy * wy + wz * wz);
            if (angle < 1e-7)
            {
                break;
            }
            r = Turned(r, wx / angle, wy / angle, wz / angle, angle);
        }
        for (int i = 0; i < n; i++)
        {
            double x = p[i].X - from[0], y = p[i].Y - from[1], z = p[i].Z - from[2];
            moved[i * 3] = (float)(r[0] * x + r[1] * y + r[2] * z + to[0]) - _rest[i * 3];
            moved[i * 3 + 1] = (float)(r[3] * x + r[4] * y + r[5] * z + to[1]) - _rest[i * 3 + 1];
            moved[i * 3 + 2] = (float)(r[6] * x + r[7] * y + r[8] * z + to[2]) - _rest[i * 3 + 2];
        }
        // The body's own motion: what undoes the turn and the shift above (its transpose, then the way back).
        for (int k = 0; k < 9; k++)
        {
            blow.Turn[k] = (float)r[k / 3 + 3 * (k % 3)];
        }
        for (int c = 0; c < 3; c++)
        {
            blow.Shift[c] = (float)(from[c] - (r[c] * to[0] + r[3 + c] * to[1] + r[6 + c] * to[2]));
        }
    }

    private static double[] Turned(double[] r, double x, double y, double z, double angle)
    {
        double c = Math.Cos(angle), s = Math.Sin(angle), k = 1 - c;
        double[] q = {c + x * x * k, x * y * k - z * s, x * z * k + y * s, y * x * k + z * s, c + y * y * k, y * z * k - x * s,
                z * x * k - y * s, z * y * k + x * s, c + z * z * k};
        var o = new double[9];
        for (int i = 0; i < 3; i++)
        {
            for (int j = 0; j < 3; j++)
            {
                o[i * 3 + j] = q[i * 3] * r[j] + q[i * 3 + 1] * r[3 + j] + q[i * 3 + 2] * r[6 + j];
            }
        }
        return o;
    }

    /// <summary>The points with no metal around go where their neighbours go: what is drawn between is never torn from them.</summary>
    private void Follow(float[] moved)
    {
        var known = new bool[Count];
        for (int i = 0; i < Count; i++)
        {
            known[i] = _mass[i] > 0f;
        }
        for (int turn = 0; turn < Nx + Ny + Nz; turn++)
        {
            var next = (bool[])known.Clone();
            bool left = false;
            for (int z = 0, i = 0; z < Nz; z++)
            {
                for (int y = 0; y < Ny; y++)
                {
                    for (int x = 0; x < Nx; x++, i++)
                    {
                        if (!known[i])
                        {
                            next[i] = Average(moved, known, x, y, z);
                            left |= !next[i];
                        }
                    }
                }
            }
            known = next;
            if (!left)
            {
                break;
            }
        }
    }

    private bool Average(float[] moved, bool[] known, int x, int y, int z)
    {
        float a = 0f, b = 0f, c = 0f;
        int seen = 0;
        for (int k = 0; k < 6; k++)
        {
            int qx = x + (k == 0 ? 1 : k == 1 ? -1 : 0), qy = y + (k == 2 ? 1 : k == 3 ? -1 : 0), qz = z + (k == 4 ? 1 : k == 5 ? -1 : 0);
            if (qx < 0 || qy < 0 || qz < 0 || qx >= Nx || qy >= Ny || qz >= Nz || !known[Index(qx, qy, qz)])
            {
                continue;
            }
            int j = Index(qx, qy, qz) * 3;
            a += moved[j];
            b += moved[j + 1];
            c += moved[j + 2];
            seen++;
        }
        if (seen == 0)
        {
            return false;
        }
        int i = Index(x, y, z) * 3;
        moved[i] = a / seen;
        moved[i + 1] = b / seen;
        moved[i + 2] = c / seen;
        return true;
    }
}
