using System;
using System.Collections.Generic;
using System.Numerics;

/// <summary>
/// One body in the water, a physics tick at a time (docs/WATER.md): what the water gives it. The push of what it displaces, cell by
/// cell, under the real shape of the waves; the pressure on every panel of its skin that moves through the water, the blow when it comes
/// in, the water it drags along; the water that comes in through its holes, runs to the lowest side of each room and weighs there.
///
/// Everything is about the body's centre of mass, along the axes of the water frame: X and Z along the surface, Y up. Forces that grow
/// with the speed are solved with it (a 6 x 6 system a step): a crate of ten kilos thrown at 60 m/s stands it as well as a ship.
///
/// Named simplifications: the water a body pushes aside does not come back to it (no wake to surf on, two hulls do not feel each
/// other); the air shut in a room is not pressed, it always finds its way out; the water in a room is level at once, it does not slosh.
/// </summary>
public sealed class FloatSim
{
    /// <summary>Water (kg/m3), and the air's pressure (Pa): behind what moves fast, the water cannot pull harder than that, it lets go.</summary>
    public const float WATER = 1000f, AIR_PA = 101325f;
    /// <summary>The pressure on a panel that goes into the water, over half the density times the speed squared: for a glancing speed (a
    /// planing hull) and for one straight in; the pull behind one that leaves it.</summary>
    private const float GLANCING = 0.45f, STRAIGHT = 0.75f, BEHIND = 0.3f;
    /// <summary>The waves a hull that heaves and rolls sends away: a pressure against its skin, over the water's density times the speed times
    /// that of the waves as long as the hull is wide. What moves faster than those leaves them behind.</summary>
    private const float SHEDS = 0.25f;
    /// <summary>What the skin's own friction takes.</summary>
    private const float RUBS = 0.006f;
    /// <summary>The water that goes along with a body, over what a ball would take.</summary>
    private const float ALONG = 1.5f;
    /// <summary>A hole lets through that share of what a perfect one would.</summary>
    private const float HOLE = 0.6f;
    private const int MOST_STEPS = 10;

    /// <summary>A way for the water: where, how big (m2), into which room, from outside (-1) or from another room (a door between them).</summary>
    public readonly record struct Hole(Vector3 At, float Area, int Room, int From = -1);

    public readonly FloatHull Hull;
    /// <summary>The water in each room (m3).</summary>
    public readonly float[] Taken;
    public readonly List<Hole> Holes = new();

    /// <summary>The body: its mass (kg), its inertia about its centre of mass (kg.m2, its own axes, 3 x 3 row by row), that centre.</summary>
    public float Mass = 1f;
    public Matrix4x4 Inertia = Matrix4x4.Identity;
    public Vector3 Centre;

    /// <summary>The ground under it (m from the centre of mass, as the water's heights), for a body no physics engine holds up.</summary>
    public float Bottom = float.NegativeInfinity;
    /// <summary>What is behind this (m, the body's Z) hangs on a joint: Pulled is the force of the water on it (N), over the last tick.</summary>
    public float Cut = float.PositiveInfinity;
    public Vector3 Pulled { get; private set; }

    /// <summary>After a Step, for who looks and who listens: the share of the skin and of the volume under water, the force of the water
    /// coming against it (N) and where (the water frame), the hardest a panel was pressed (Pa), the momentum the blow took this tick (N.s).</summary>
    public float Wet { get; private set; }
    public float Under { get; private set; }
    public Vector3 Blow { get; private set; }
    public Vector3 BlowAt { get; private set; }
    public float Pressed { get; private set; }
    /// <summary>The pressure on each panel at its hardest since Forget (Pa).</summary>
    public readonly float[] Hardest;

    private readonly float[] _wet, _hold;  // how far each panel was in the water a step ago, and what held it back (N for a m/s)
    private bool _dry = true;  // nothing of it was looked at yet: a body made in the water does not come into it
    private readonly float _broad;  // the least it is across, along the water (m)
    private readonly float[] _level;  // of the water in each room (m from the centre of mass as it was when the tick began)
    private readonly double[] _m = new double[36], _f = new double[6];
    private readonly (float Height, int Cell)[] _order;

    public FloatSim(FloatHull hull)
    {
        Hull = hull;
        _broad = MathF.Min(hull.High.X - hull.Low.X, hull.High.Z - hull.Low.Z);
        Taken = new float[hull.Rooms.Length];
        _level = new float[hull.Rooms.Length];
        Hardest = new float[hull.Panels.Length];
        _wet = new float[hull.Panels.Length];
        _hold = new float[hull.Panels.Length];
        int most = 0;
        foreach (FloatHull.Space s in hull.Rooms)
        {
            most = Math.Max(most, s.Cells.Length);
        }
        _order = new (float, int)[most];
    }

    public float Aboard
    {
        get
        {
            float all = 0f;
            foreach (float w in Taken)
            {
                all += w;
            }
            return all;
        }
    }

    public void Forget() => Array.Clear(Hardest);

    /// <summary>A hole of [param area] m2 at the bottom of every room, and one of [param doors] m2 between two rooms side by side.</summary>
    public void LeakAll(float area, float doors)
    {
        FloatHull.Space[] rooms = Hull.Rooms;
        float near = 4f * Hull.Size;
        for (int r = 0; r < rooms.Length; r++)
        {
            Holes.Add(new Hole(rooms[r].Middle with {Y = rooms[r].Low.Y}, area, r));
            for (int b = 0; b < r && doors > 0f; b++)
            {
                Vector3 low = Vector3.Max(rooms[r].Low, rooms[b].Low), high = Vector3.Min(rooms[r].High, rooms[b].High), gap = low - high;
                if (gap.X < near && gap.Y < near && gap.Z < near)
                {
                    Holes.Add(new Hole(((low + high) * 0.5f) with {Y = MathF.Max(rooms[r].Low.Y, rooms[b].Low.Y)}, doors, r, b));
                }
            }
        }
    }

    /// <summary>One tick of [param dt] s for a body turned as [param turn], going at [param v] (m/s) and [param w] (rad/s), under gravity
    /// [param g] (m/s2): both become what they are at its end, but for the gravity, that the physics engine adds itself. False when no water
    /// touches it (nothing is changed).</summary>
    public bool Step(float dt, Quaternion turn, ref Vector3 v, ref Vector3 w, WaterSurface water, float g)
    {
        float reach = Vector3.Distance(Hull.Low, Hull.High);
        float top = float.MinValue;
        foreach (float h in water.Height)
        {
            top = MathF.Max(top, h);
        }
        if (top < -reach && Aboard <= 0f)
        {
            Array.Clear(_wet);
            _dry = false;
            (Wet, Under, Pressed, Blow) = (0f, 0f, 0f, Vector3.Zero);
            return false;
        }
        int steps = Math.Clamp((int)MathF.Ceiling((v.Length() + w.Length() * 0.5f * reach) * dt / (0.6f * Hull.Size)), 2, MOST_STEPS);
        float s = dt / steps;
        Vector3 at = Vector3.Zero, blow = Vector3.Zero, blowAt = Vector3.Zero;
        Pressed = 0f;
        Pulled = Vector3.Zero;
        bool touched = false;
        for (int k = 0; k < steps; k++)
        {
            touched |= Part(s, k * s, at, turn, ref v, ref w, water, g, ref blow, ref blowAt);
            _dry = false;
            at += v * s;
            float a = w.Length() * s;
            if (a > 1e-7f)
            {
                turn = Quaternion.Normalize(Quaternion.CreateFromAxisAngle(Vector3.Normalize(w), a) * turn);
            }
        }
        v.Y += g * dt;  // the engine takes it away again
        float hit = blow.Length();
        Blow = blow / dt;
        BlowAt = hit > 0f ? blowAt / hit : Vector3.Zero;
        Pulled /= dt;
        return touched;
    }

    private bool Part(float s, float late, Vector3 at, Quaternion turn, ref Vector3 v, ref Vector3 w, WaterSurface water, float g,
            ref Vector3 blow, ref Vector3 blowAt)
    {
        Array.Clear(_m);
        Array.Clear(_f);
        Matrix4x4 r = Matrix4x4.CreateFromQuaternion(turn);
        // The volume: what it displaces pushes it up, and down the slope of the waves.
        float under = 0f, half = 0.5f * Hull.Size;
        foreach (FloatHull.Cell c in Hull.Cells)
        {
            Vector3 p = Vector3.TransformNormal(c.At - Centre, r);
            float deep = water.Deep(p + at, late, out _, out Vector2 slope);
            float share = Math.Clamp(0.5f + deep / Hull.Size, 0f, 1f);
            if (share > 0f)
            {
                float volume = c.Volume * share;
                under += volume;
                Vector3 up = new Vector3(-slope.X, 1f, -slope.Y) * (WATER * g * volume);
                Push(p, up);
                Pulled += c.At.Z > Cut ? up * s : Vector3.Zero;
            }
        }
        Under = under / Hull.Volume;
        // The skin: the water it moves through, the water it takes along.
        float skin = 0f, waves = MathF.Sqrt(g * _broad);
        for (int i = 0; i < _wet.Length; i++)
        {
            FloatHull.Panel q = Hull.Panels[i];
            Vector3 p = Vector3.TransformNormal(q.At - Centre, r);
            float deep = water.Deep(p + at, late, out Vector3 moves, out _);
            float share = Math.Clamp(0.5f + deep / Hull.Size, 0f, 1f), before = _wet[i];
            _wet[i] = share;
            _hold[i] = 0f;
            if (p.Y + at.Y < Bottom)
            {
                Rest(p, Bottom - p.Y - at.Y, v + Vector3.Cross(w, p), s, g);
            }
            if (share <= 0f)
            {
                continue;
            }
            before = _dry ? share : before;
            skin += share * q.Area;
            Vector3 past = v + Vector3.Cross(w, p) - moves;
            Vector3 n = Vector3.TransformNormal(q.Out, r);
            float into = Vector3.Dot(past, n), speed = past.Length();
            // The water it takes along, straight out of the panel: a ball takes half its own volume of it.
            float along = WATER * ALONG * Hull.Volume / Hull.Skin * q.Area;
            float hold;
            if (into > 0f)
            {
                hold = 0.5f * WATER * (GLANCING * speed + STRAIGHT * into) * share * q.Area;
                float taken = along * MathF.Max(share - before, 0f) / s;  // new water to set going: the blow
                hold += taken;
                float pressure = hold * into / q.Area;
                Hardest[i] = MathF.Max(Hardest[i], pressure);
                Pressed = MathF.Max(Pressed, pressure);
                float gave = hold * into * s;
                blow -= n * gave;
                blowAt += (p + at) * gave;
            }
            else
            {
                float pull = 0.5f * WATER * BEHIND * speed * -into;
                hold = MathF.Min(pull, AIR_PA + WATER * g * MathF.Max(deep, 0f)) / MathF.Max(-into, 1e-3f) * share * q.Area;
            }
            Weigh(p, n, along * share);
            float shed = WATER * SHEDS * waves / (1f + speed * speed / (waves * waves)) * MathF.Exp(-2f * MathF.Max(deep, 0f) / _broad);
            Hold(p, n, hold + shed * share * q.Area, past, s);
            _hold[i] = hold;
            float rub = 0.5f * WATER * RUBS * speed * share * q.Area;
            Hold(p, Vector3.UnitX, rub, past, s);
            Hold(p, Vector3.UnitY, rub, past, s);
            Hold(p, Vector3.UnitZ, rub, past, s);
        }
        Wet = skin / Hull.Skin;
        for (int k = 0; k < Taken.Length; k++)
        {
            Lie(k, at, r, g);
        }
        foreach (Hole hole in Holes)
        {
            Run(hole, s, late, at, r, water, g);
        }
        if (under <= 0f && Aboard <= 0f && at.Y - 0.6f * Vector3.Distance(Hull.Low, Hull.High) > Bottom)
        {
            v.Y -= g * s;
            return false;
        }
        // The body itself.
        Point(Vector3.Zero, Mass);
        Matrix4x4 inertia = Matrix4x4.Transpose(r) * Inertia * r;
        for (int i = 0; i < 3; i++)
        {
            for (int j = 0; j < 3; j++)
            {
                _m[(i + 3) * 6 + j + 3] += inertia[i, j];
            }
        }
        _f[1] -= Mass * g;
        Vector3 spin = Vector3.TransformNormal(w, inertia);
        Vector3 gyro = Vector3.Cross(w, spin);
        _f[3] -= gyro.X;
        _f[4] -= gyro.Y;
        _f[5] -= gyro.Z;
        Solve();
        v += new Vector3((float)_f[0], (float)_f[1], (float)_f[2]) * s;
        w += new Vector3((float)_f[3], (float)_f[4], (float)_f[5]) * s;
        for (int i = 0; Cut < Hull.High.Z && i < _wet.Length; i++)
        {
            if (_hold[i] > 0f && Hull.Panels[i].At.Z > Cut)
            {
                Vector3 n = Vector3.TransformNormal(Hull.Panels[i].Out, r);
                Pulled -= n * (_hold[i] * Vector3.Dot(v + Vector3.Cross(w, Vector3.TransformNormal(Hull.Panels[i].At - Centre, r)), n) * s);
            }
        }
        return true;
    }

    /// <summary>The ground holds the panel at [param p], [param deep] m in it: twenty panels a tenth of a metre deep carry the whole body.</summary>
    private void Rest(Vector3 p, float deep, Vector3 past, float s, float g)
    {
        float stiff = Mass * g / (0.1f * 20f), press = stiff * MathF.Min(deep, 1f);
        Push(p, new Vector3(0f, press, 0f));
        Hold(p, Vector3.UnitY, stiff * s + 2f * MathF.Sqrt(stiff * Mass / 20f), past, s);
        float rubs = 0.5f * press / MathF.Max(MathF.Sqrt(past.X * past.X + past.Z * past.Z), 0.05f);
        Hold(p, Vector3.UnitX, rubs, past, s);
        Hold(p, Vector3.UnitZ, rubs, past, s);
    }

    /// <summary>The water in room [param k]: where it lies, what it weighs.</summary>
    private void Lie(int k, Vector3 at, Matrix4x4 r, float g)
    {
        _level[k] = float.MinValue;
        if (Taken[k] <= 1e-5f)
        {
            return;
        }
        FloatHull.Space room = Hull.Rooms[k];
        int n = room.Cells.Length;
        for (int i = 0; i < n; i++)
        {
            _order[i] = (Vector3.TransformNormal(Hull.Cells[room.Cells[i]].At - Centre, r).Y, room.Cells[i]);
        }
        Array.Sort(_order, 0, n, Lowest);
        float left = Taken[k], keeps = room.Holds / Total(room);
        var middle = Vector3.Zero;
        for (int i = 0; i < n && left > 0f; i++)
        {
            FloatHull.Cell c = Hull.Cells[_order[i].Cell];
            float here = MathF.Min(c.Volume * keeps, left);
            left -= here;
            middle += c.At * here;
            _level[k] = _order[i].Height + Hull.Size * (here / (c.Volume * keeps) - 0.5f) + at.Y;
        }
        Vector3 p = Vector3.TransformNormal(middle / Taken[k] - Centre, r);
        Push(p, new Vector3(0f, -WATER * g * Taken[k], 0f));
        Point(p, WATER * Taken[k]);
    }

    private static readonly Comparer<(float Height, int Cell)> Lowest = Comparer<(float Height, int Cell)>.Create((a, b) => a.Height.CompareTo(b.Height));

    /// <summary>What runs through [param hole], from the side where the water stands higher over it.</summary>
    private void Run(in Hole hole, float s, float late, Vector3 at, Matrix4x4 r, WaterSurface water, float g)
    {
        if (hole.Area <= 0f)
        {
            return;
        }
        Vector3 p = Vector3.TransformNormal(hole.At - Centre, r) + at;
        float there = hole.From < 0 ? water.Deep(p, late, out _, out _) : _level[hole.From] - p.Y, inside = _level[hole.Room] - p.Y;
        float drop = MathF.Max(there, 0f) - MathF.Max(inside, 0f);
        float runs = MathF.Sign(drop) * HOLE * hole.Area * MathF.Sqrt(2f * g * MathF.Abs(drop)) * s;
        runs = MathF.Min(runs, Hull.Rooms[hole.Room].Holds - Taken[hole.Room]);
        runs = MathF.Max(runs, -Taken[hole.Room]);
        if (hole.From >= 0)
        {
            runs = MathF.Min(runs, Taken[hole.From]);
            runs = MathF.Max(runs, Taken[hole.From] - Hull.Rooms[hole.From].Holds);
            Taken[hole.From] -= runs;
        }
        Taken[hole.Room] += runs;
    }

    private float Total(in FloatHull.Space room)
    {
        float all = 0f;
        foreach (int c in room.Cells)
        {
            all += Hull.Cells[c].Volume;
        }
        return all;
    }

    // --- the 6 x 6 system: M a = f, both about the centre of mass --------------------------------------------------------------

    private void Push(Vector3 p, Vector3 f)
    {
        Vector3 t = Vector3.Cross(p, f);
        _f[0] += f.X;
        _f[1] += f.Y;
        _f[2] += f.Z;
        _f[3] += t.X;
        _f[4] += t.Y;
        _f[5] += t.Z;
    }

    /// <summary>[param kg] more to move along [param n] only, at [param p].</summary>
    private void Weigh(Vector3 p, Vector3 n, float kg)
    {
        Vector3 t = Vector3.Cross(p, n);
        Span<double> j = stackalloc double[] {n.X, n.Y, n.Z, t.X, t.Y, t.Z};
        for (int a = 0; a < 6; a++)
        {
            for (int b = 0; b < 6; b++)
            {
                _m[a * 6 + b] += kg * j[a] * j[b];
            }
        }
    }

    /// <summary>A force of [param c] N for each m/s of [param past] along [param n], at [param p], as the speed is at the step's end.</summary>
    private void Hold(Vector3 p, Vector3 n, float c, Vector3 past, float s)
    {
        Weigh(p, n, c * s);
        Push(p, n * (-c * Vector3.Dot(past, n)));
    }

    private void Point(Vector3 p, float kg)
    {
        Weigh(p, Vector3.UnitX, kg);
        Weigh(p, Vector3.UnitY, kg);
        Weigh(p, Vector3.UnitZ, kg);
    }

    /// <summary>_f becomes the accelerations. The matrix is symmetric and positive: no pivot is needed.</summary>
    private void Solve()
    {
        for (int i = 0; i < 6; i++)
        {
            double d = 1.0 / _m[i * 6 + i];
            for (int j = i + 1; j < 6; j++)
            {
                double q = _m[j * 6 + i] * d;
                if (q != 0.0)
                {
                    for (int c = i; c < 6; c++)
                    {
                        _m[j * 6 + c] -= q * _m[i * 6 + c];
                    }
                    _f[j] -= q * _f[i];
                }
            }
        }
        for (int i = 5; i >= 0; i--)
        {
            for (int j = i + 1; j < 6; j++)
            {
                _f[i] -= _m[i * 6 + j] * _f[j];
            }
            _f[i] /= _m[i * 6 + i];
        }
    }
}
