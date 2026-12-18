using System.Collections.Generic;
using Godot;

/// <summary>
/// The C# twin of CharpyContacts (scenes/common/charpy/charpy_contacts.gd): the velocity-jump gate and the
/// contacts grouped per collider, over EVERY watched body in one call per tick. Same rules, same rows
/// (test/unit/test_charpy_contacts.gd); 5 to 6 times faster on the crash-test bench (test/charpy/, cost
/// scenario: 300 awake boxes, 0.41 ms against 2.36 ms per tick, 0.07 against 0.35 with the gate). The
/// impact windows and energies stay in GDScript (CharpyWatch): they run only on a tick where something hit.
///
/// The jump is the change of linear velocity since the last tick with gravity taken out; a contact closes
/// at (v_other - v_self) . n (Godot's normal points from the other body towards this one); per collider,
/// the highest closing speed, the contact index where it is, the sum of the normal impulses (clamped at
/// 0) and the number of points.
/// </summary>
public partial class CharpyContactsNative : RefCounted
{
    private readonly List<Rid> _bodies = new();
    private readonly List<Vector3> _lastV = new();
    private readonly List<Vector3> _prevV = new();
    private readonly List<bool> _seen = new();

    /// <summary>Most contacts one body reported in one tick, and ticks gathered.</summary>
    public int PeakContacts { get; private set; }
    public int Ticks { get; private set; }

    private sealed class Group
    {
        public double Closing;
        public int Index;
        public double Jn;
        public int Points;
    }

    private readonly Dictionary<ulong, Group> _groups = new();

    /// <summary>Watch the body [param body] (a RigidBody3D's RID, contact reporting already on). Returns
    /// its index in the rows Gather writes: a slot left by Unwatch, else a new one.</summary>
    public int Watch(Rid body)
    {
        int index = _bodies.IndexOf(new Rid());
        if (index < 0)
        {
            index = _bodies.Count;
            _bodies.Add(body);
            _lastV.Add(Vector3.Zero);
            _prevV.Add(Vector3.Zero);
            _seen.Add(false);
        }
        _bodies[index] = body;
        _seen[index] = false;
        return index;
    }

    /// <summary>Stop watching the body of index [param index]; its slot goes to the next Watch.</summary>
    public void Unwatch(int index)
    {
        if (index >= 0 && index < _bodies.Count)
        {
            _bodies[index] = new Rid();
        }
    }

    /// <summary>One physics tick over every watched body. A body is read when its velocity jumped by
    /// [param gateDv] m/s or more (0 = always). Returns, flat, 5 numbers per collider closing faster than
    /// [param v0] m/s: body index, contact index (of the highest closing), closing speed, normal impulse,
    /// points.</summary>
    public double[] Gather(double delta, double gateDv, double v0)
    {
        var rows = new List<double>();
        Ticks++;
        for (int b = 0; b < _bodies.Count; b++)
        {
            if (!_bodies[b].IsValid)
            {
                continue;
            }
            PhysicsDirectBodyState3D state = PhysicsServer3D.BodyGetDirectState(_bodies[b]);
            if (state == null)
            {
                continue;
            }
            Vector3 v = state.LinearVelocity;
            Vector3 dv = _seen[b] ? v - _lastV[b] - state.TotalGravity * delta : Vector3.Zero;
            _prevV[b] = _seen[b] ? _lastV[b] : v;
            _lastV[b] = v;
            _seen[b] = true;
            if (gateDv > 0.0 && dv.Length() < gateDv)
            {
                continue;
            }
            int count = state.GetContactCount();
            if (count > PeakContacts)
            {
                PeakContacts = count;
            }
            _groups.Clear();
            for (int i = 0; i < count; i++)
            {
                ulong id = state.GetContactColliderId(i);
                Vector3 n = state.GetContactLocalNormal(i);
                double closing = (state.GetContactColliderVelocityAtPosition(i)
                        - state.GetContactLocalVelocityAtPosition(i)).Dot(n);
                double jn = state.GetContactImpulse(i).Dot(n);
                if (!_groups.TryGetValue(id, out Group g))
                {
                    g = new Group { Closing = closing, Index = i };
                    _groups[id] = g;
                }
                g.Jn += jn > 0.0 ? jn : 0.0;
                g.Points++;
                if (closing > g.Closing)
                {
                    g.Closing = closing;
                    g.Index = i;
                }
            }
            foreach (KeyValuePair<ulong, Group> kv in _groups)
            {
                if (kv.Value.Closing <= v0)
                {
                    continue;
                }
                rows.Add(b);
                rows.Add(kv.Value.Index);
                rows.Add(kv.Value.Closing);
                rows.Add(kv.Value.Jn);
                rows.Add(kv.Value.Points);
            }
        }
        return rows.ToArray();
    }

    /// <summary>The velocity body [param index] had the tick before the last Gather (m/s): its velocity
    /// before the step whose contacts that Gather read.</summary>
    public Vector3 PreviousVelocity(int index)
    {
        return _prevV[index];
    }
}
