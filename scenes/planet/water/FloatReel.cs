using System;
using System.Collections.Generic;
using System.Numerics;

/// <summary>
/// A ship that comes down in the water, worked out before it does (NovaCrashSea, on a worker): FloatSim tick after tick, the engines that
/// break away when the water pulls harder on them than their joints hold, the holes the blows tear, the water that comes in by them, till it
/// floats or lies on the bottom. From the same start and the same sea every machine gets the same crash.
///
/// Its frame: on the sea's mean level where it is to touch, Y up, -Z ahead. The ship's own frame is that of its model.
/// </summary>
public sealed class FloatReel
{
    public const int TICKS = 60;

    /// <summary>The ship: its hulls whole, without its engines, and they alone (one frame for the three), what the engines and the rest weigh
    /// (kg), where the engines break away (m, its Z), the force their joints hold (N).</summary>
    public FloatHull Whole, Front, Engines;
    public float FrontKg = 74000f, EnginesKg = 36000f, CutZ = 17f, Holds = 5.5e6f;
    /// <summary>The pressure under which its skin opens (Pa), and the share of the plate that does.</summary>
    public float TearsAt = 5e5f, Torn = 0.05f;
    /// <summary>The bulkhead the engines leave open (m2), the ways between two rooms (m2), what leaks at every room's bottom (m2).</summary>
    public float Behind = 5f, Doors = 1.6f, Leak = 0.02f;

    /// <summary>The sea: its waves (null: flat), where the reel's frame is on the planet (m), its axes there, the shared clock when the reel begins
    /// (s); the bottom at a distance ahead (m under the level, below zero), Metres apart from From.</summary>
    public SeaSwell Sea;
    public double X, Y, Z, Clock;
    public Vector3 AxisX = Vector3.UnitX, AxisY = Vector3.UnitY, AxisZ = Vector3.UnitZ;
    public float[] Keep, Bed = {-1000f};
    public float From, Metres = 1f, Gravity = 9.04f;
    /// <summary>The planet's radius there (m): the sea falls away under the frame's flat ground.</summary>
    public double Radius = 1e9;

    /// <summary>One moment of a body: where its model's origin is, how it is turned, the speed of its centre of mass and its spin, the share of it
    /// under water, the water aboard (m3), the force of the water against it (N), where, and the hardest pressure (Pa).</summary>
    public readonly record struct Shot(Vector3 At, Quaternion Turn, Vector3 V, Vector3 W, float Under, float Aboard, Vector3 Blow, Vector3 BlowAt, float Pressed);

    /// <summary>What was filmed, a shot a tick: the ship, and its engines from the tick Breaks on (-1: they held).</summary>
    public readonly List<Shot> Ship = new(), Loose = new();
    public int Breaks { get; private set; } = -1;
    /// <summary>The hardest pull on the engines' joints (N).</summary>
    public float Pulled { get; private set; }
    /// <summary>What opened: how many plates, how many m2.</summary>
    public int Plates { get; private set; }

    private sealed class Body
    {
        public FloatSim Sim;
        public Vector3 At, V, W;  // of the centre of mass
        public Quaternion Turn;
        public readonly WaterSurface Water = new();
        public readonly SeaSwell.Look Look = new();
        public bool[] Open;

        public Vector3 Origin => At - Vector3.Transform(Sim.Centre, Turn);
    }

    /// <summary>Films [param seconds] s, the model's origin starting [param at], turned as [param turn], at [param v] m/s and [param w] rad/s.</summary>
    public void Run(float seconds, Vector3 at, Quaternion turn, Vector3 v, Vector3 w)
    {
        (Vector3 front, Matrix4x4 frontInertia) = Front.Spread(FrontKg);
        (Vector3 engines, Matrix4x4 enginesInertia) = Engines.Spread(EnginesKg);
        float mass = FrontKg + EnginesKg;
        Vector3 centre = (front * FrontKg + engines * EnginesKg) / mass;
        Body ship = Made(Whole, mass, Moved(frontInertia, FrontKg, front - centre) + Moved(enginesInertia, EnginesKg, engines - centre), centre, at, turn, v, w);
        ship.Sim.Cut = CutZ;
        Body loose = null;
        float dt = 1f / TICKS;
        int ticks = (int)(seconds * TICKS);
        for (int i = 0; i < ticks; i++)
        {
            Vector3 v0 = ship.V, w0 = ship.W;
            Tick(ship, i, dt, Ship);
            if (loose != null)
            {
                Tick(loose, i, dt, Loose);
                continue;
            }
            // What the joints hold: the engines' share of the motion, less what the water does to them itself.
            Vector3 arm = Vector3.Transform(engines - centre, ship.Turn);
            Vector3 gains = (ship.V - v0) / dt + Vector3.Cross((ship.W - w0) / dt, arm) + Vector3.Cross(ship.W, Vector3.Cross(ship.W, arm));
            float pull = (gains * EnginesKg + new Vector3(0f, EnginesKg * Gravity, 0f) - ship.Sim.Pulled).Length();
            Pulled = MathF.Max(Pulled, pull);
            if (pull > Holds)
            {
                Breaks = i + 1;
                Vector3 origin = ship.Origin;
                Body rest = Made(Front, FrontKg, frontInertia, front, origin, ship.Turn, Of(ship, front), ship.W);
                loose = Made(Engines, EnginesKg, enginesInertia, engines, origin, ship.Turn, Of(ship, engines), ship.W);
                int back = Front.RoomNear(new Vector3(0f, 2f, CutZ), 6f * Front.Size);
                if (back >= 0)
                {
                    rest.Sim.Holes.Add(new FloatSim.Hole(new Vector3(0f, MathF.Max(Front.Rooms[back].Low.Y, 0f), CutZ), Behind, back));
                }
                foreach (FloatSim.Hole hole in ship.Sim.Holes)
                {
                    int room = hole.From < 0 ? Front.RoomNear(hole.At, 3f * Front.Size) : -1;
                    if (room >= 0 && hole.At.Z < CutZ)
                    {
                        rest.Sim.Holes.Add(hole with {Room = room});
                    }
                }
                ship = rest;
            }
        }
    }

    private static Vector3 Of(Body b, Vector3 at) => b.V + Vector3.Cross(b.W, Vector3.Transform(at - b.Sim.Centre, b.Turn));

    private static Matrix4x4 Moved(Matrix4x4 inertia, float mass, Vector3 d)
    {
        float s = d.LengthSquared();
        return inertia + new Matrix4x4(mass * (s - d.X * d.X), -mass * d.X * d.Y, -mass * d.X * d.Z, 0f, -mass * d.X * d.Y, mass * (s - d.Y * d.Y), -mass * d.Y * d.Z, 0f,
                -mass * d.X * d.Z, -mass * d.Y * d.Z, mass * (s - d.Z * d.Z), 0f, 0f, 0f, 0f, 0f);
    }

    private Body Made(FloatHull hull, float mass, Matrix4x4 inertia, Vector3 centre, Vector3 origin, Quaternion turn, Vector3 v, Vector3 w)
    {
        inertia.M44 = 1f;
        var sim = new FloatSim(hull) {Mass = mass, Inertia = inertia, Centre = centre};
        sim.LeakAll(Leak, Doors);
        return new Body {Sim = sim, At = origin + Vector3.Transform(centre, turn), Turn = turn, V = v, W = w, Open = new bool[hull.Panels.Length]};
    }

    private void Tick(Body b, int i, float dt, List<Shot> film)
    {
        FloatSim sim = b.Sim;
        b.Water.Lay(sim.Hull, sim.Centre, b.Turn, 11);
        if (Sea != null)
        {
            Vector3 p = AxisX * b.At.X + AxisY * b.At.Y + AxisZ * b.At.Z;
            b.Look.Aim(Sea, X + p.X, Y + p.Y, Z + p.Z, Clock + i * (double)dt, AxisX, AxisZ, Keep);
            b.Water.Fade = Sea.Fade;
        }
        float sags = (float)((b.At.X * b.At.X + b.At.Z * b.At.Z) / (2.0 * Radius));
        b.Water.Read(Sea != null ? b.Look : null, -b.At.Y - sags, Vector2.Zero);
        float k = Math.Clamp((-b.At.Z - From) / Metres, 0f, Bed.Length - 1f);
        int n = Math.Min((int)k, Bed.Length - 2);
        sim.Bottom = (n < 0 ? Bed[0] : Bed[n] + (Bed[n + 1] - Bed[n]) * (k - n)) - b.At.Y;
        sim.Step(dt, b.Turn, ref b.V, ref b.W, b.Water, Gravity);
        b.V.Y -= Gravity * dt;
        b.At += b.V * dt;
        float a = b.W.Length() * dt;
        if (a > 1e-7f)
        {
            b.Turn = Quaternion.Normalize(Quaternion.CreateFromAxisAngle(Vector3.Normalize(b.W), a) * b.Turn);
        }
        // Where its skin opened.
        for (int q = 0; q < b.Open.Length; q++)
        {
            FloatHull.Panel panel = sim.Hull.Panels[q];
            if (!b.Open[q] && sim.Hardest[q] > TearsAt)
            {
                b.Open[q] = true;
                Plates++;
                if (panel.Room >= 0)
                {
                    sim.Holes.Add(new FloatSim.Hole(panel.At, Torn * panel.Area, panel.Room));
                }
            }
        }
        film.Add(new Shot(b.Origin, b.Turn, b.V, b.W, sim.Under, sim.Aboard, sim.Blow, sim.BlowAt + b.At, sim.Pressed));
    }
}
