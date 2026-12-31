using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Threading.Tasks;
using Godot;
using V3 = System.Numerics.Vector3;

/// <summary>
/// One floating body of the game (WaterFloat): FloatSim fed with its physics state, and with the water round it as every machine sees it.
/// The hulls (FloatHull) are made once per model, on a worker, and shared.
/// </summary>
public partial class FloatNative : RefCounted
{
    private static readonly ConcurrentDictionary<string, Task<FloatHull>> Hulls = new();
    private const int MOST_ACROSS = 9;

    private FloatSim _sim;
    private string _key = "";
    private readonly WaterSurface _water = new();
    private readonly SeaSwell.Look _look = new();
    private double _level;
    private Vector3 _current, _fall;
    private float[] _keep;
    private Vector3 _along = Vector3.Right, _up = Vector3.Up, _across = Vector3.Back;  // the water frame of the last step, in the world

    public long GetSchema() => 1;

    public static V3 F(Vector3 v) => new((float)v.X, (float)v.Y, (float)v.Z);
    public static Vector3 G(V3 v) => new(v.X, v.Y, v.Z);

    // --- what it is made of ------------------------------------------------------------------------------------------------------

    /// <summary>Is the hull of the model [param key] made, or being made?</summary>
    public static bool Known(string key) => Hulls.ContainsKey(key);

    /// <summary>Makes the hull of the model [param key] on a worker: [param faces], the triangles of its meshes (three points each), each list
    /// with its frame to the body's in [param to]; [param size], [param solid] as FloatHull's.</summary>
    public static void Make(string key, Godot.Collections.Array<Vector3[]> faces, Godot.Collections.Array<Transform3D> to, double size, double solid)
    {
        var lists = new List<(Vector3[] Points, Transform3D To)>();
        for (int i = 0; i < faces.Count; i++)
        {
            lists.Add((faces[i], to[i]));
        }
        Hulls.GetOrAdd(key, _ => Task.Run(() =>
        {
            var all = new List<float[]>();
            foreach ((Vector3[] points, Transform3D at) in lists)
            {
                var t = new float[points.Length * 3];
                for (int k = 0; k < points.Length; k++)
                {
                    Vector3 p = at * points[k];
                    (t[3 * k], t[3 * k + 1], t[3 * k + 2]) = ((float)p.X, (float)p.Y, (float)p.Z);
                }
                all.Add(t);
            }
            return new FloatHull(all, (float)size, (float)solid);
        }));
    }

    /// <summary>The hull of the model [param key], or what is to be it once made; null when nobody asked for it (Make).</summary>
    public static Task<FloatHull> Of(string key) => Hulls.GetValueOrDefault(key);

    /// <summary>Takes the hull of the model [param key]: false until it is made.</summary>
    public bool Take(string key)
    {
        if (_sim != null && _key == key)
        {
            return true;
        }
        if (!Hulls.TryGetValue(key, out Task<FloatHull> made) || !made.IsCompletedSuccessfully)
        {
            return false;
        }
        _key = key;
        _sim = new FloatSim(made.Result);
        return true;
    }

    /// <summary>A way in for the water at [param at] (the body's frame) of [param area] m2, into the nearest room: its number, -1 when no room is
    /// near.</summary>
    public long Hole(Vector3 at, double area)
    {
        int room = _sim?.Hull.RoomNear(F(at), 4f * _sim.Hull.Size) ?? -1;
        if (room < 0)
        {
            return -1;
        }
        _sim.Holes.Add(new FloatSim.Hole(F(at), (float)area, room));
        return _sim.Holes.Count - 1;
    }

    /// <summary>FloatSim.LeakAll.</summary>
    public void Leak(double area, double doors) => _sim.LeakAll((float)area, (float)doors);

    /// <summary>Opens or shuts the hole [param i] (m2).</summary>
    public void Open(long i, double area)
    {
        _sim.Holes[(int)i] = _sim.Holes[(int)i] with {Area = (float)area};
    }

    // --- the water round it ------------------------------------------------------------------------------------------------------

    /// <summary>The water where it is (PlanetWater.look), now and then: its mean level (m from the planet's middle), the current (m/s) and how
    /// the level falls along the ground (m a metre), planet frame, and the share of each wave the depth leaves (SeaShore; empty: no waves).</summary>
    public void Water(double level, Vector3 current, Vector3 fall, float[] keep)
    {
        (_level, _current, _fall, _keep) = (level, current, fall, keep);
    }

    /// <summary>One physics tick, from _integrate_forces: the water gives [param state] its speeds. [param planet]: the planet's place in the
    /// world; [param sea]: the waves (null: flat); [param t]: the shared clock (s). False when it touches no water.</summary>
    public bool Step(PhysicsDirectBodyState3D state, Transform3D planet, SeaSwellNative sea, double t)
    {
        Transform3D place = state.Transform;
        Basis body = place.Basis.Orthonormalized();
        Vector3 centre = place.Origin + state.CenterOfMass;
        Transform3D home = planet.Orthonormalized().Inverse();
        Vector3 here = home * centre;
        double radius = here.Length();
        FloatHull hull = _sim.Hull;
        float reach = V3.Distance(hull.Low, hull.High);
        float swell = 0f;
        for (int i = 0; sea != null && i < sea.Sea.Count; i++)
        {
            swell += sea.Sea.High[i];
        }
        double g = state.TotalGravity.Length();
        if (state.InverseMass <= 0f || g < 1e-3 || (radius - _level > reach + swell && _sim.Aboard <= 0f))
        {
            _water.Leave();
            return false;
        }
        // The water frame: up, and along the body, so that the grid follows a long hull.
        _up = planet.Basis.Orthonormalized() * (here / radius);
        Vector3 size = G(hull.High - hull.Low);
        Vector3 longest = size.Z >= size.X && size.Z >= size.Y ? body.Z : size.X >= size.Y ? body.X : body.Y;
        _across = longest - _up * longest.Dot(_up);
        if (_across.LengthSquared() < 0.04)
        {
            Vector3 other = body.X - _up * body.X.Dot(_up);
            _across = other.LengthSquared() > 0.1 ? other : body.Y - _up * body.Y.Dot(_up);
        }
        _across = _across.Normalized();
        _along = _up.Cross(_across);
        var frame = new Basis(_along, _up, _across);
        Basis into = frame.Transposed();
        Quaternion q = (into * body).GetRotationQuaternion();
        var turn = new System.Numerics.Quaternion((float)q.X, (float)q.Y, (float)q.Z, (float)q.W);
        _water.Lay(hull, F(state.CenterOfMassLocal), turn, MOST_ACROSS);
        Read(home, here, radius, sea, t);

        // The body, about its centre of mass.
        _sim.Mass = 1f / (float)state.InverseMass;
        _sim.Centre = F(state.CenterOfMassLocal);
        Basis inertia = (body.Transposed() * state.InverseInertiaTensor * body).Inverse();
        _sim.Inertia = new System.Numerics.Matrix4x4((float)inertia[0, 0], (float)inertia[0, 1], (float)inertia[0, 2], 0f, (float)inertia[1, 0], (float)inertia[1, 1],
                (float)inertia[1, 2], 0f, (float)inertia[2, 0], (float)inertia[2, 1], (float)inertia[2, 2], 0f, 0f, 0f, 0f, 1f);
        V3 v = F(into * state.LinearVelocity), w = F(into * state.AngularVelocity);
        if (!_sim.Step((float)state.Step, turn, ref v, ref w, _water, (float)g))
        {
            return false;
        }
        state.LinearVelocity = frame * G(v);
        state.AngularVelocity = frame * G(w);
        return true;
    }

    private void Read(Transform3D home, Vector3 here, double radius, SeaSwellNative sea, double t)
    {
        Vector3 along = home.Basis * _along, across = home.Basis * _across, up = here / radius;
        _water.Current = new V3((float)_current.Dot(along), (float)_current.Dot(up), (float)_current.Dot(across));
        bool waves = sea != null && _keep.Length > 0 && sea.Sea.Count > 0;
        _water.Fade = waves ? sea.Sea.Fade : 0f;
        if (waves)
        {
            _look.Aim(sea.Sea, here.X, here.Y, here.Z, t, F(along), F(across), _keep);
        }
        _water.Read(waves ? _look : null, (float)(_level - radius), new System.Numerics.Vector2((float)_fall.Dot(along), (float)_fall.Dot(across)));
    }

    // --- for who looks and who listens -------------------------------------------------------------------------------------------

    /// <summary>[share of its volume under water, water aboard (m3), the hardest pressure now (Pa), the force of the water against it (N)].</summary>
    public Vector4 Told() => _sim == null ? Vector4.Zero : new Vector4(_sim.Under, _sim.Aboard, _sim.Pressed, _sim.Blow.Length());

    /// <summary>Where the water hits it (world, from its centre of mass), and with what force (N).</summary>
    public Vector3[] Blow()
    {
        var frame = new Basis(_along, _up, _across);
        return new[] {frame * G(_sim.BlowAt), frame * G(_sim.Blow)};
    }

    /// <summary>The height of the water over the middle of the body (m, from its centre of mass).</summary>
    public double Over()
    {
        float[] h = _water.Height;
        return h[_water.Nx * (_water.Nz / 2) + _water.Nx / 2];
    }

    /// <summary>[volume m3, cells, panels, rooms] of its hull.</summary>
    public Vector4 Hull() => _sim == null ? Vector4.Zero
            : new Vector4(_sim.Hull.Volume, _sim.Hull.Cells.Length, _sim.Hull.Panels.Length, _sim.Hull.Rooms.Length);
}
