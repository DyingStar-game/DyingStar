using System.Collections.Generic;
using Godot;

/// <summary>
/// Charpy, step 0: the hot part of CharpyProbe (the velocity-jump gate and the contacts grouped per
/// collider) in C#, over EVERY watched body in one call per tick instead of one GDScript callback per
/// body. Measured on the crash-test bench (test/charpy/, cost scenario, modes "csharp" and
/// "csharp_gated") against the GDScript probe; the impact windows and energies stay in GDScript, they
/// run only on the rare tick where something hit.
///
/// Same rules as CharpyProbe: the jump is the change of linear velocity since the last tick with gravity
/// taken out; a contact closes at (v_other - v_self) . n (Godot's normal points from the other body
/// towards this one); per collider, the highest closing speed, the contact index where it is, the sum of
/// the normal impulses (clamped at 0) and the number of points.
/// </summary>
public partial class CharpyContactsNative : RefCounted
{
    private readonly List<Rid> _bodies = new();
    private readonly List<Vector3> _lastV = new();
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
    /// its index in the rows Gather writes.</summary>
    public int Watch(Rid body)
    {
        _bodies.Add(body);
        _lastV.Add(Vector3.Zero);
        _seen.Add(false);
        return _bodies.Count - 1;
    }

    /// <summary>One physics tick over every watched body. A body is read when its velocity jumped by
    /// [param gateDv] m/s or more (0 = always). Returns, flat, 6 numbers per collider closing faster than
    /// [param v0] m/s: body index, collider instance id, closing speed, contact index, normal impulse,
    /// points.</summary>
    public double[] Gather(double delta, double gateDv, double v0)
    {
        var rows = new List<double>();
        Ticks++;
        for (int b = 0; b < _bodies.Count; b++)
        {
            PhysicsDirectBodyState3D state = PhysicsServer3D.BodyGetDirectState(_bodies[b]);
            if (state == null)
            {
                continue;
            }
            Vector3 v = state.LinearVelocity;
            Vector3 dv = _seen[b] ? v - _lastV[b] - state.TotalGravity * delta : Vector3.Zero;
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
                rows.Add(kv.Key);
                rows.Add(kv.Value.Closing);
                rows.Add(kv.Value.Index);
                rows.Add(kv.Value.Jn);
                rows.Add(kv.Value.Points);
            }
        }
        return rows.ToArray();
    }
}
