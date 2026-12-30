using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using Godot;
using GArray = Godot.Collections.Array;
using GDictionary = Godot.Collections.Dictionary;
using Num = System.Numerics;

/// <summary>
/// Charpy, the frame, for a crash known beforehand (a ship that comes down, NovaCrash): all its blows worked out one after the other
/// on worker threads while it is still far away (CharpyFrameSim), then its metal through every shape they give it (CharpyMetal.Reel), as
/// blend shapes. One object per crash: Body, Hit for each blow in their order, Part where it breaks in two, Sheet for each mesh, Start,
/// then IsDone every frame.
///
/// A body that breaks has two pieces from then on: its front, and what lies past the cut (loose), each with its own lattice, that starts
/// from the shape the whole had.
/// </summary>
public partial class CharpyReelNative : RefCounted
{
    /// <summary>The shapes are asked for that often (s) during a blow; those are kept without which a point would be this far (m) from where
    /// it goes, and no more than so many for the front and for the loose piece: each costs the graphics card a copy of the metal.</summary>
    private const float EVERY_S = 0.05f, APART_M = 0.15f;
    private const int MOST = 26, MOST_LOOSE = 14;
    /// <summary>A blow is given this long (s) at least, however soon the next one comes.</summary>
    private const float LEAST_S = 0.16f;
    /// <summary>What the break pulls out of the metal on each side of it: how far from the cut (m), how far at most (m), in how long (s).</summary>
    private const float RAGGED_M = 2.4f, RAGGED_BY_M = 1.1f, RAGGED_S = 0.15f;
    /// <summary>Workers on the meshes at once: the game needs the others.</summary>
    private const int WORKERS = 3;

    private sealed record Blow(float When, Num.Vector3 Velocity, CharpyFrameSim.Obstacle Wall, bool Loose);
    private sealed record Shape(float When, float[] Moved, CharpyFrameSim Body);
    private sealed record Cloth(List<CharpyMetal.Surface> Metal, List<string> Names, CharpyMetal.Pose ToFrame, float Coarser, bool Loose);

    private readonly List<Blow> _blows = new();
    private readonly List<Cloth> _cloths = new();
    private readonly List<Shape>[] _shapes = {new(), new()};  // the front's (or the whole's), the loose piece's
    private readonly List<string> _said = new();
    private List<CharpyFrameNative.Sheet> _made;
    private float _cell, _mass, _force, _torn, _cut, _parts = float.MaxValue, _grain;
    private ArrayMesh[] _meshes = Array.Empty<ArrayMesh>(), _stills = Array.Empty<ArrayMesh>();
    private long _job = -1, _group = -1;
    private volatile bool _worked;
    private bool _released;
    private long _points, _spent;

    /// <summary>The body, from the [param sheets] of its metal (as CharpyFrameNative reads them): a lattice [param cell] m wide,
    /// [param mass] kg, resisting with [param force] N; a beam holds until it is [param torn] times its length. Past z = [param cut] is the
    /// piece that breaks away.</summary>
    public void Body(GArray sheets, double cell, double mass, double force, double torn, double cut)
    {
        _made = CharpyFrameNative.Read(sheets);
        (_cell, _mass, _force, _torn, _cut) = ((float)cell, (float)mass, (float)force, (float)torn, (float)cut);
    }

    /// <summary>A blow [param when] s on the crash's clock, on the front (or the whole) or on the [param loose] piece: as CharpyFrameNative.Start
    /// takes it, but the obstacle comes up to the body as it is bent by then: its depths tell its shape alone.</summary>
    public void Hit(double when, bool loose, Vector3 velocity, Basis way, float[] map, Vector2I count, Vector2 corner, double step, double mass,
            double yields)
    {
        _blows.Add(new Blow((float)when, CharpyMetalNative.Of(velocity), new CharpyFrameSim.Obstacle
        {
            D = CharpyMetalNative.Of(way.X), E = CharpyMetalNative.Of(way.Y), F = CharpyMetalNative.Of(way.Z), Map = map, Nu = count.X, Nv = count.Y,
            U0 = (float)corner.X, V0 = (float)corner.Y, Step = (float)step, Mass = (float)mass, Yields = (float)yields, Comes = true,
        }, loose));
    }

    /// <summary>It breaks in two [param when] s on the crash's clock.</summary>
    public void Part(double when) => _parts = (float)when;

    /// <summary>One mesh to draw through the crash (its surfaces as CharpyMetalNative.Start takes them), of the [param loose] piece or not. Its metal
    /// is cut [param coarser] times coarser than what is looked at closely; 0: it only follows the body (a seat, a lamp). Returns its
    /// number.</summary>
    public int Sheet(GArray surfaces, GArray arrays, int[] panes, float[] stretches, Transform3D toFrame, double coarser, bool loose)
    {
        var metal = new List<CharpyMetal.Surface>();
        var names = new List<string>();
        for (int i = 0; i < arrays.Count; i++)
        {
            using GArray read = arrays[i].AsGodotArray();
            using GDictionary surface = surfaces[i].AsGodotDictionary();
            metal.Add(CharpyMetalNative.Read(read, panes[i] != 0, stretches[i]));
            names.Add(surface.TryGetValue("name", out Variant name) ? name.AsString() : "");
        }
        _cloths.Add(new Cloth(metal, names, new CharpyMetal.Pose(CharpyMetalNative.Of(toFrame.Basis.X), CharpyMetalNative.Of(toFrame.Basis.Y),
                CharpyMetalNative.Of(toFrame.Basis.Z), CharpyMetalNative.Of(toFrame.Origin)), (float)coarser, loose));
        return _cloths.Count - 1;
    }

    /// <summary>Work it all out. [param grain]: how many times bigger than a car's its folds are.</summary>
    public void Start(double grain)
    {
        _grain = (float)grain;
        _meshes = new ArrayMesh[_cloths.Count];
        _stills = new ArrayMesh[_cloths.Count];
        _job = WorkerThreadPool.AddTask(Callable.From(() =>
        {
            try
            {
                Crash();
            }
            catch (Exception e)
            {
                GD.PushError($"[Charpy] the crash could not be worked out: {e}");
            }
            _worked = true;
        }), false, "Charpy: a crash to come");
    }

    /// <summary>Whether all of it is there. Main thread, every frame.</summary>
    public bool IsDone()
    {
        if (_worked && _group < 0 && _shapes.Any(s => s.Count > 0))
        {
            _group = WorkerThreadPool.AddGroupTask(Callable.From<int>(Draw), _cloths.Count, WORKERS, false, "Charpy: the metal of a crash");
        }
        return _group >= 0 && WorkerThreadPool.IsGroupTaskCompleted(_group);
    }

    /// <summary>Mesh [param i] as new, its blend shapes the shapes of its piece, in their order (without materials); null when nothing
    /// came near it.</summary>
    public ArrayMesh Mesh(int i) => _meshes[i];

    /// <summary>Mesh [param i] as it is left, alone: what is shown once the crash is over, a few tens of times lighter.</summary>
    public ArrayMesh Still(int i) => _stills[i];

    /// <summary>When (s, the crash's clock) the front, or the [param loose] piece, has each of its shapes; one line for each blow, for who
    /// looks.</summary>
    public double[] Times(bool loose) => _shapes[loose ? 1 : 0].Select(s => (double)s.When).ToArray();
    public string[] Said() => _said.Append($"{_points} points of metal, drawn in {_spent} ms of workers").ToArray();

    /// <summary>How much higher (m) its underside is in each of them: what it would hover by, laid down as it was.</summary>
    public float[] Lifted(bool loose) => _shapes[loose ? 1 : 0].Select(Lift).ToArray();

    /// <summary>The front's last lattice, as CharpyFrame holds one: its first point, its size, how far each point went (mm).</summary>
    public Vector3 Origin() => new(_shapes[0][^1].Body.Origin[0], _shapes[0][^1].Body.Origin[1], _shapes[0][^1].Body.Origin[2]);
    public Vector3I Size() => new(_shapes[0][^1].Body.Nx, _shapes[0][^1].Body.Ny, _shapes[0][^1].Body.Nz);
    public int[] Moved() => Array.ConvertAll(_shapes[0][^1].Moved, m => (int)MathF.Round(m * 1000f));

    /// <summary>Let go of the meshes, once they are shown or no longer wanted: waits for the workers.</summary>
    public void Release()
    {
        if (_released)
        {
            return;
        }
        _released = true;
        if (_job >= 0)
        {
            WorkerThreadPool.WaitForTaskCompletion(_job);
        }
        if (_group >= 0)
        {
            WorkerThreadPool.WaitForGroupTaskCompletion(_group);
        }
        foreach (ArrayMesh mesh in _meshes.Concat(_stills))
        {
            mesh?.Dispose();
        }
    }

    // ------------------------------------------------------------------------------
    // The blows
    // ------------------------------------------------------------------------------

    private void Crash()
    {
        var watch = Stopwatch.StartNew();
        var low = new Num.Vector3(float.MaxValue);
        var high = new Num.Vector3(float.MinValue);
        foreach (Num.Vector3 p in _made.SelectMany(s => s.Points))
        {
            low = Num.Vector3.Min(low, p);
            high = Num.Vector3.Max(high, p);
        }
        float share = (_cut - low.Z) / (high.Z - low.Z);
        CharpyFrameSim whole = Lattice(low, high, _mass);
        var before = _blows.Where(b => b.When <= _parts && !b.Loose).ToList();
        Take(whole, new float[whole.Count * 3], before, _shapes[0]);
        if (_parts == float.MaxValue)
        {
            _shapes[0] = Fewest(_shapes[0], MOST);
            return;
        }
        float[] then = _shapes[0].Count > 0 ? _shapes[0][^1].Moved : new float[whole.Count * 3];
        _shapes[1].AddRange(_shapes[0]);
        foreach (bool loose in new[] {false, true})
        {
            CharpyFrameSim piece = loose ? Lattice(low with {Z = _cut}, high, _mass * (1f - share)) : Lattice(low, high with {Z = _cut}, _mass * share);
            float[] moved = Sampled(whole, then, piece);
            List<Shape> shapes = _shapes[loose ? 1 : 0];
            float from = MathF.Max(_parts, shapes.Count > 0 ? shapes[^1].When + 0.01f : 0f);
            shapes.Add(new Shape(from, (float[])moved.Clone(), piece));
            Rag(piece, moved, loose ? 1f : -1f);
            shapes.Add(new Shape(from + RAGGED_S, (float[])moved.Clone(), piece));
            Take(piece, moved, _blows.Where(b => b.When > _parts && b.Loose == loose).ToList(), shapes);
        }
        string all = $"{_shapes[0].Count} and {_shapes[1].Count}";
        _shapes[0] = Fewest(_shapes[0], MOST);
        _shapes[1] = Fewest(_shapes[1], MOST_LOOSE);
        _said.Add($"{_shapes[0].Count} shapes of the front, {_shapes[1].Count} of the rest (out of {all}), worked out in {watch.ElapsedMilliseconds} ms");
    }

    private CharpyFrameSim Lattice(Num.Vector3 low, Num.Vector3 high, float mass)
    {
        var n = new int[3];
        var o = new float[3];
        for (int k = 0; k < 3; k++)
        {
            int cells = Math.Max((int)MathF.Ceiling((high[k] - low[k]) / _cell - 0.02f), 1);
            n[k] = cells + 1;
            o[k] = 0.5f * (low[k] + high[k] - cells * _cell);
        }
        var sim = new CharpyFrameSim(o[0], o[1], o[2], _cell, n[0], n[1], n[2]);
        _made.ForEach(s => s.Lay(sim));
        sim.Build(mass, _force, _torn);
        return sim;
    }

    /// <summary>[param blows] one after the other on [param body], bent as [param moved] so far; the shapes worth showing go to [param to].</summary>
    private void Take(CharpyFrameSim body, float[] moved, List<Blow> blows, List<Shape> to)
    {
        for (int b = 0; b < blows.Count; b++)
        {
            Blow blow = blows[b];
            float next = b + 1 < blows.Count ? MathF.Max(blows[b + 1].When - blow.When, LEAST_S) : float.MaxValue;
            float from = MathF.Max(blow.When, to.Count > 0 ? to[^1].When + 0.01f : 0f);
            var watch = Stopwatch.StartNew();
            var before = (float[])moved.Clone();
            to.Add(new Shape(from, before, body));  // as it was until then
            CharpyFrameSim.Blow gave = body.Run(moved, blow.Velocity, Num.Vector3.Zero, Num.Vector3.Zero, blow.Wall, EVERY_S, next);
            for (int k = 0; k < gave.Shapes.Count; k++)
            {
                if (gave.When[k] < gave.Seconds - 0.4f * EVERY_S)
                {
                    to.Add(new Shape(from + gave.When[k], gave.Shapes[k], body));
                }
            }
            to.Add(new Shape(from + gave.Seconds, (float[])moved.Clone(), body));
            _said.Add($"{blow.When:0.00} s: {blow.Velocity.Length():0} m/s, {gave.Plastic / 1e6f:0.0} MJ, {gave.Depth:0.0} m at most, "
                    + $"{gave.Torn} beams torn, {gave.Seconds * 1000f:0} ms, worked out in {watch.ElapsedMilliseconds} ms");
        }
    }

    /// <summary>The shapes of [param all] worth a copy of the metal, [param most] at most: the first, the last, both sides of the break, then
    /// each time the one that is the farthest from what the picture would show without it.</summary>
    private static List<Shape> Fewest(List<Shape> all, int most)
    {
        var keep = new SortedSet<int> {0, all.Count - 1};
        for (int i = 1; i < all.Count; i++)
        {
            if (all[i].Body != all[i - 1].Body)
            {
                keep.Add(i - 1);
                keep.Add(i);
            }
        }
        var off = new float[all.Count];
        void Between(int from, int to)
        {
            for (int i = from + 1; i < to; i++)
            {
                off[i] = Off(all[from], all[to], all[i]);
            }
        }
        int[] first = keep.ToArray();
        for (int k = 0; k + 1 < first.Length; k++)
        {
            Between(first[k], first[k + 1]);
        }
        while (keep.Count < most)
        {
            int next = Array.IndexOf(off, off.Max());
            if (off[next] < APART_M)
            {
                break;
            }
            off[next] = 0f;
            int from = keep.GetViewBetween(0, next).Max, to = keep.GetViewBetween(next, all.Count).Min;
            keep.Add(next);
            Between(from, next);
            Between(next, to);
        }
        return keep.Select(i => all[i]).ToList();
    }

    /// <summary>How far (m) a point of [param shape] is at most from where it would be shown between [param a] and [param b].</summary>
    private static float Off(Shape a, Shape b, Shape shape)
    {
        float share = (shape.When - a.When) / MathF.Max(b.When - a.When, 1e-4f), far = 0f;
        for (int i = 0; i < shape.Body.Count; i++)
        {
            if (shape.Body.MassOf(i) > 0f)
            {
                var off = new Num.Vector3();
                for (int c = 0; c < 3; c++)
                {
                    off[c] = shape.Moved[i * 3 + c] - float.Lerp(a.Moved[i * 3 + c], b.Moved[i * 3 + c], share);
                }
                far = MathF.Max(far, off.LengthSquared());
            }
        }
        return MathF.Sqrt(far);
    }

    private static CharpyMetal.Lattice Of(CharpyFrameSim body, float[] moved, float grain)
    {
        var gone = new Num.Vector3[body.Count];
        for (int i = 0; i < gone.Length; i++)
        {
            gone[i] = new Num.Vector3(moved[i * 3], moved[i * 3 + 1], moved[i * 3 + 2]) / grain;
        }
        return new CharpyMetal.Lattice(new Num.Vector3(body.Origin[0], body.Origin[1], body.Origin[2]) / grain, body.Cell / grain, body.Nx, body.Ny,
                body.Nz, gone);
    }

    private static Num.Vector3 Place(CharpyFrameSim body, int i) => new Num.Vector3(i % body.Nx, i / body.Nx % body.Ny, i / (body.Nx * body.Ny)) * body.Cell
            + new Num.Vector3(body.Origin[0], body.Origin[1], body.Origin[2]);

    /// <summary>What the points of [param piece] went by on [param whole].</summary>
    private static float[] Sampled(CharpyFrameSim whole, float[] moved, CharpyFrameSim piece)
    {
        CharpyMetal.Lattice from = Of(whole, moved, 1f);
        var to = new float[piece.Count * 3];
        for (int i = 0; i < piece.Count; i++)
        {
            from.Gone(Place(piece, i)).CopyTo(to, i * 3);
        }
        return to;
    }

    /// <summary>The metal at the break, drawn out and twisted before it gave way: each point its own way, the nearer the cut the
    /// farther. [param way]: the side of the cut the piece is on.</summary>
    private void Rag(CharpyFrameSim piece, float[] moved, float way)
    {
        for (int i = 0; i < piece.Count; i++)
        {
            float near = Math.Clamp(1f - MathF.Abs(Place(piece, i).Z - _cut) / RAGGED_M, 0f, 1f);
            near *= near * RAGGED_BY_M;
            moved[i * 3] += near * 0.8f * (2f * Chance(i, 1) - 1f);
            moved[i * 3 + 1] += near * 0.8f * (2f * Chance(i, 2) - 1f);
            moved[i * 3 + 2] -= near * way * (1.6f * Chance(i, 3) - 0.5f);
        }
    }

    private static float Chance(int i, int salt)
    {
        uint h = (uint)i * 2654435761u + (uint)salt * 374761393u;
        h = (h ^ (h >> 15)) * 2246822519u;
        return ((h ^ (h >> 13)) & 0xFFFFFF) / (float)0x1000000;
    }

    /// <summary>How much higher (m) the underside of a shape is than as new: the middle of what each row along it says.</summary>
    private static float Lift(Shape shape)
    {
        CharpyFrameSim body = shape.Body;
        var rows = new List<float>();
        for (int z = 0; z < body.Nz; z++)
        {
            float was = float.MaxValue, now = float.MaxValue;
            for (int i = z * body.Nx * body.Ny; i < (z + 1) * body.Nx * body.Ny; i++)
            {
                if (body.MassOf(i) > 0f)
                {
                    float y = Place(body, i).Y;
                    was = MathF.Min(was, y);
                    now = MathF.Min(now, y + shape.Moved[i * 3 + 1]);
                }
            }
            if (was < float.MaxValue)
            {
                rows.Add(now - was);
            }
        }
        rows.Sort();
        return rows.Count > 0 ? rows[rows.Count / 2] : 0f;
    }

    // ------------------------------------------------------------------------------
    // The meshes
    // ------------------------------------------------------------------------------

    private void Draw(int i)
    {
        try
        {
            var watch = Stopwatch.StartNew();
            Cloth cloth = _cloths[i];
            CharpyMetal.Lattice[] shapes = _shapes[cloth.Loose ? 1 : 0].Select(s => Of(s.Body, s.Moved, _grain)).ToArray();
            CharpyMetal.Pose pose = cloth.ToFrame;
            pose = new CharpyMetal.Pose(pose.X / _grain, pose.Y / _grain, pose.Z / _grain, pose.O / _grain);
            CharpyMetal.Sheet[] sheets = cloth.Metal.Select(m => new CharpyMetal.Sheet(m, pose)).ToArray();
            if (sheets.All(s => s.Farthest(shapes[^1]) < 0.002f))
            {
                return;
            }
            var facing = new CharpyMetal.Sheets();
            for (int k = 0; k < sheets.Length; k++)
            {
                if (!cloth.Metal[k].Pane && cloth.Coarser > 0f)
                {
                    sheets[k].Lay(facing);
                    sheets[k].Cut(shapes[^1], cloth.Coarser);
                }
            }
            CharpyMetal.Film[] films = sheets.Select(s => s.Reel(shapes, pose, cloth.Coarser > 0f ? facing : null, _grain)).ToArray();
            _meshes[i] = Filmed(films, cloth.Names, shapes.Length);
            _stills[i] = Still(films, cloth.Names);
            Interlocked.Add(ref _points, films.Sum(f => f.First.Points.Length));
            Interlocked.Add(ref _spent, watch.ElapsedMilliseconds);
        }
        catch (Exception e)
        {
            GD.PushError($"[Charpy] the metal of a crash could not be bent: {e}");
        }
    }

    private static ArrayMesh Filmed(CharpyMetal.Film[] films, List<string> names, int shapes)
    {
        var mesh = new ArrayMesh {BlendShapeMode = Godot.Mesh.BlendShapeMode.Normalized};
        for (int f = 0; f < shapes; f++)
        {
            mesh.AddBlendShape($"s{f}");
        }
        for (int i = 0; i < films.Length; i++)
        {
            using GArray arrays = Arrays(films[i].First.Points, films[i].First.Normals, films[i].First.Tangents);
            CharpyMetalNative.Dressing(arrays, films[i].First);
            var moved = new Godot.Collections.Array<GArray>();
            for (int f = 0; f < shapes; f++)
            {
                using GArray shape = Arrays(films[i].Points[f], films[i].Normals[f], films[i].Tangents[f]);
                moved.Add(shape);
            }
            mesh.AddSurfaceFromArrays(Godot.Mesh.PrimitiveType.Triangles, arrays, moved, null, CharpyMetalNative.MARKED);
            mesh.SurfaceSetName(mesh.GetSurfaceCount() - 1, names[i]);
            ((GArray)moved).Dispose();
        }
        return mesh;
    }

    private static ArrayMesh Still(CharpyMetal.Film[] films, List<string> names)
    {
        var mesh = new ArrayMesh();
        for (int i = 0; i < films.Length; i++)
        {
            CharpyMetal.Film film = films[i];
            using GArray arrays = Arrays(film.Points[^1], film.Normals[^1], film.Tangents[^1]);
            film.First.Indices.RemoveRange(film.Whole, film.First.Indices.Count - film.Whole);  // what tore is gone
            if (film.Whole == 0)
            {
                continue;  // a pane that broke whole
            }
            CharpyMetalNative.Dressing(arrays, film.First);
            mesh.AddSurfaceFromArrays(Godot.Mesh.PrimitiveType.Triangles, arrays, null, null, CharpyMetalNative.MARKED);
            mesh.SurfaceSetName(mesh.GetSurfaceCount() - 1, names[i]);
        }
        return mesh;
    }

    private static GArray Arrays(Num.Vector3[] points, Num.Vector3[] normals, float[] tangents)
    {
        var arrays = new GArray();
        arrays.Resize((int)Godot.Mesh.ArrayType.Max);
        arrays[(int)Godot.Mesh.ArrayType.Vertex] = Array.ConvertAll(points, CharpyMetalNative.Of);
        arrays[(int)Godot.Mesh.ArrayType.Normal] = Array.ConvertAll(normals, CharpyMetalNative.Of);
        if (tangents.Length > 0)
        {
            arrays[(int)Godot.Mesh.ArrayType.Tangent] = tangents;
        }
        return arrays;
    }
}
