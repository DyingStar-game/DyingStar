using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading.Tasks;
using Godot;
using GArray = Godot.Collections.Array;
using Num = System.Numerics;

/// <summary>
/// Charpy, the frame: what the game calls to have a crash worked out (CharpyFrameSim) on a worker thread. One object per
/// blow: Start, then IsDone every tick until the shape is there. The lattice of a model is built once and shared by
/// every body of that model (Model). GDScript side: scenes/common/charpy/charpy_crash.gd.
///
/// A shape is how far each point of the lattice went, in whole millimetres, three numbers per point: what goes on the
/// wire, and what the next blow starts from, so that the server and the clients never hold two different ones.
/// </summary>
public partial class CharpyFrameNative : RefCounted
{
    private static readonly ConcurrentDictionary<string, Task<CharpyFrameSim>> Models = new();

    private Task<CharpyFrameSim.Blow> _task;
    private float[] _moved = Array.Empty<float>();
    private double _ms;

    public bool HasModel(string key) => Models.ContainsKey(key);

    /// <summary>One surface of a body, made of one thing: its points (m, the body's frame), three indices a triangle.</summary>
    internal sealed record Sheet(Num.Vector3[] Points, int[] Indices, CharpyFrameSim.Stuff Stuff)
    {
        public void Lay(CharpyFrameSim sim)
        {
            Span<float> t = stackalloc float[9];
            for (int i = 0; i + 2 < Indices.Length; i += 3)
            {
                for (int c = 0; c < 9; c++)
                {
                    t[c] = Points[Indices[i + c / 3]][c % 3];
                }
                sim.AddTriangle(t, Stuff);
            }
        }
    }

    /// <summary>The surfaces of a body as CharpyCrash.sheet tells them: [points, indices, what it is made of (CharpyMaterial.beside_steel)]
    /// each.</summary>
    internal static List<Sheet> Read(GArray sheets)
    {
        var read = new List<Sheet>();
        foreach (Variant one in sheets)
        {
            using GArray sheet = one.AsGodotArray();
            Num.Vector3[] points = Array.ConvertAll(sheet[0].AsVector3Array(), Of);
            int[] indices = sheet[1].AsInt32Array();
            if (indices.Length == 0)
            {
                indices = new int[points.Length];
                for (int i = 0; i < indices.Length; i++)
                {
                    indices[i] = i;
                }
            }
            float[] made = sheet[2].AsFloat32Array();
            read.Add(new Sheet(points, indices, new CharpyFrameSim.Stuff(made[0], made[1], made[2], made[3], made[4] > 0f)));
        }
        return read;
    }

    /// <summary>The lattice of model [param key], from the [param sheets] of its metal (Read):
    /// [param size] points from [param origin], [param cell] m apart. Built off the main thread, once.</summary>
    public void Model(string key, GArray sheets, Vector3 origin, double cell, Vector3I size, double mass, double crushForce)
    {
        List<Sheet> metal = Read(sheets);
        Models.GetOrAdd(key, _ => Task.Run(() =>
        {
            var sim = new CharpyFrameSim((float)origin.X, (float)origin.Y, (float)origin.Z, (float)cell, size.X, size.Y, size.Z);
            metal.ForEach(s => s.Lay(sim));
            sim.Build((float)mass, (float)crushForce);
            // One blow for nothing: the first real one must not wait for its code to be compiled.
            float ahead = -(float)origin.Z;
            sim.Run(new float[sim.Count * 3], new Num.Vector3(0f, 0f, -14f), Num.Vector3.Zero, Num.Vector3.Zero, new CharpyFrameSim.Obstacle
            {
                D = -Num.Vector3.UnitZ, E = Num.Vector3.UnitX, F = Num.Vector3.UnitY, Map = new[] {ahead, ahead, ahead, ahead}, Nu = 2, Nv = 2,
                U0 = -20f, V0 = -20f, Step = 40f, Mass = float.PositiveInfinity, Yields = float.PositiveInfinity, First = ahead,
            });
            return sim;
        }));
    }

    /// <summary>Start one blow on a body of model [param key], its shape [param shape] so far (mm; empty = as new). [param velocity]
    /// and [param spin] are the body's, relative to the obstacle, [param centre] its centre of mass. The obstacle: [param way]
    /// (from the body to it) and the two axes across, [param map] its depths along the way, [param count] of them [param step] m
    /// apart from [param corner]; [param mass] (kg, infinite for what does not move) and [param yields] (Pa, infinite for what does
    /// not give way).</summary>
    public void Start(string key, int[] shape, Vector3 velocity, Vector3 spin, Vector3 centre, Basis way, float[] map, Vector2I count,
            Vector2 corner, double step, double mass, double yields)
    {
        Task<CharpyFrameSim> model = Models[key];
        _task = Task.Run(() =>
        {
            CharpyFrameSim sim = model.Result;
            var clock = Stopwatch.StartNew();
            _moved = new float[sim.Count * 3];
            for (int i = 0; i < Math.Min(shape.Length, _moved.Length); i++)
            {
                _moved[i] = shape[i] * 0.001f;
            }
            var wall = new CharpyFrameSim.Obstacle
            {
                D = Of(way.X), E = Of(way.Y), F = Of(way.Z), Map = map, Nu = count.X, Nv = count.Y, U0 = (float)corner.X, V0 = (float)corner.Y,
                Step = (float)step, Mass = (float)mass, Yields = (float)yields, First = float.MaxValue,
            };
            foreach (float depth in map)
            {
                wall.First = MathF.Min(wall.First, depth);
            }
            CharpyFrameSim.Blow blow = sim.Run(_moved, Of(velocity), Of(spin), Of(centre), wall);
            _ms = clock.Elapsed.TotalMilliseconds;
            return blow;
        });
    }

    public bool IsDone() => _task == null || _task.IsCompleted;

    /// <summary>The shape after the blow (mm); empty when it could not be worked out.</summary>
    public int[] Shape()
    {
        if (_task == null || !_task.IsCompletedSuccessfully)
        {
            if (_task?.Exception != null)
            {
                GD.PushError($"[Charpy] the crash could not be worked out: {_task.Exception.InnerException}");
            }
            return Array.Empty<int>();
        }
        var shape = new int[_moved.Length];
        for (int i = 0; i < shape.Length; i++)
        {
            shape[i] = (int)MathF.Round(_moved[i] * 1000f);
        }
        return shape;
    }

    /// <summary>The body's own motion during the blow, in the frame it had before.</summary>
    public Transform3D Motion()
    {
        float[] r = _task.Result.Turn, s = _task.Result.Shift;
        return new Transform3D(new Basis(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8]), new Vector3(s[0], s[1], s[2]));
    }

    /// <summary>The velocity (m/s) and the spin (rad/s) it leaves with, in the frame it had before, relative to the velocity the
    /// obstacle had before.</summary>
    public Vector3 Velocity() => Of(_task.Result.Velocity);
    public Vector3 Spin() => Of(_task.Result.Spin);

    /// <summary>How long the blow lasted (s), the energy the metal took (J), how far a point went at most (m), the time the
    /// computer needed (ms).</summary>
    public double[] Numbers() => new[] {_task.Result.Seconds, _task.Result.Plastic, _task.Result.Depth, _ms};

    private static Num.Vector3 Of(Vector3 v) => new((float)v.X, (float)v.Y, (float)v.Z);
    private static Vector3 Of(Num.Vector3 v) => new(v.X, v.Y, v.Z);
}
