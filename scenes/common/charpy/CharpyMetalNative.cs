using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading.Tasks;
using Godot;
using GArray = Godot.Collections.Array;
using GDictionary = Godot.Collections.Dictionary;
using Num = System.Numerics;

/// <summary>
/// Charpy, the frame (look): what the game calls to have one mesh crushed with its body (CharpyMetal) on a worker thread:
/// Start, then IsDone every frame. CharpyDents calls it for every mesh of a body whose frame is bent (CharpyFrame).
///
/// A blow lasts a tenth of a second, about what the folds take to work out: the mesh is first made as it is, moved by several
/// shares of the way from the shape before it (Meshes, to be shown one after the other), then cut and folded (Folded).
/// </summary>
public partial class CharpyMetalNative : RefCounted
{
    private long _job = -1;
    private volatile bool _plain;
    private volatile bool _whole;
    private ArrayMesh[] _meshes = Array.Empty<ArrayMesh>();
    private ArrayMesh _folded;
    private double _milliseconds;
    private readonly List<int> _shattered = new();
    private readonly List<GDictionary> _lods = new();
    private int _moved;

    /// <summary>What a surface has besides its points: kept as it is.</summary>
    private sealed record Dress(Mesh.PrimitiveType Primitive, ulong Format, string Name, GDictionary Lods);

    /// <summary>Bend a scrap of sheet for nothing, off the main thread: the first real blow must not wait for the code to be
    /// compiled.</summary>
    public void Warm() => Task.Run(CharpyMetal.Warm);

    /// <summary>Start on a mesh: its [param surfaces] and [param arrays] as CharpyDents reads them (ArrayMesh "_surfaces",
    /// surface_get_arrays), [param panes] which are glass (1), [param stretches] how far each is pulled before it tears, beside steel
    /// (CharpyMaterial.beside_steel), [param toFrame] from the mesh to the body's frame. The lattice of
    /// [param size] points from [param origin], [param cell] m apart, gone by [param before] then by [param after] (mm). [param dents]: 18
    /// numbers each (position, push, long axis, across, radius, aspect, depth, three phases). One plain mesh is made for each of
    /// [param shares] of the way (0..1).</summary>
    public void Start(GArray surfaces, GArray arrays, int[] panes, float[] stretches, Transform3D toFrame, Vector3 origin, double cell,
            Vector3I size, int[] before, int[] after, float[] dents, float[] shares)
    {
        var all = new List<(CharpyMetal.Surface metal, Dress dress)>();
        for (int i = 0; i < surfaces.Count; i++)
        {
            using GArray read = arrays[i].AsGodotArray();
            using GDictionary surface = surfaces[i].AsGodotDictionary();
            CharpyMetal.Surface metal = Read(read, panes[i] != 0, stretches[i]);
            Dress dress = Dressed(surface, metal.Points.Length);
            metal.Triangles = dress.Primitive == Mesh.PrimitiveType.Triangles;
            all.Add((metal, dress));
            _lods.Add(dress.Lods);
        }
        var pose = new CharpyMetal.Pose(Of(toFrame.Basis.X), Of(toFrame.Basis.Y), Of(toFrame.Basis.Z), Of(toFrame.Origin));
        Num.Vector3 from = Of(origin);
        // On Godot's own threads, not .NET's: the job makes meshes, and a thread of .NET's that did so may end while the game
        // closes, taking the game down with it.
        _job = WorkerThreadPool.AddTask(Callable.From(() =>
        {
            try
            {
                Work(all, panes, dents, pose, shares,
                        share => new CharpyMetal.Lattice(from, (float)cell, size.X, size.Y, size.Z, before, after, share));
            }
            catch (Exception e)
            {
                GD.PushError($"[Charpy] the metal could not be bent: {e}");
            }
            _plain = _whole = true;
        }), true, "Charpy: crushed metal");
    }

    private void Work(List<(CharpyMetal.Surface metal, Dress dress)> all, int[] panes, float[] dents, CharpyMetal.Pose pose,
            float[] shares, Func<float, CharpyMetal.Lattice> gone)
    {
        var watch = Stopwatch.StartNew();
        CharpyMetal.Lattice last = gone(1f);
        CharpyMetal.Sheet[] sheets = all.Select(s => new CharpyMetal.Sheet(s.metal, pose)).ToArray();
        if (dents.Length == 0 && sheets.All(s => s.Farthest(last) < 0.002f))
        {
            return;  // nothing came near it
        }
        for (int i = 0; i < sheets.Length; i++)
        {
            if (panes[i] != 0 && sheets[i].Strained(last) > CharpyMetal.SHATTERS)
            {
                _shattered.Add(i);
            }
        }
        _meshes = shares.Select(share => Bent(sheets, all, dents, pose, null, gone(share))).ToArray();
        _plain = true;
        var facing = new CharpyMetal.Sheets();
        for (int i = 0; i < sheets.Length; i++)
        {
            if (panes[i] == 0)
            {
                sheets[i].Lay(facing);
                sheets[i].Cut(last);
            }
        }
        _folded = Bent(sheets, all, dents, pose, facing, last);
        _milliseconds = watch.Elapsed.TotalMilliseconds;
    }

    private ArrayMesh Bent(CharpyMetal.Sheet[] sheets, List<(CharpyMetal.Surface metal, Dress dress)> all, float[] dents,
            CharpyMetal.Pose pose, CharpyMetal.Sheets facing, CharpyMetal.Lattice lattice)
    {
        var mesh = new ArrayMesh();
        _moved = 0;
        for (int i = 0; i < sheets.Length; i++)
        {
            CharpyMetal.Bent bent = sheets[i].Bend(lattice, dents, pose, facing);
            _moved += bent.Moved;
            Add(mesh, bent, all[i].dress);
        }
        return mesh;
    }

    /// <summary>Whether the plain meshes are there.</summary>
    public bool IsDone() => _plain;

    /// <summary>Whether the folded one is.</summary>
    public bool IsFolded() => _whole;

    /// <summary>The plain meshes (without their materials, as Folded), one for each share asked.</summary>
    public GArray Meshes()
    {
        var made = new GArray();
        foreach (ArrayMesh mesh in _meshes)
        {
            made.Add(mesh);
        }
        return made;
    }

    /// <summary>The mesh cut and folded, null when the blow did not reach this one.</summary>
    public ArrayMesh Folded() => _folded;

    /// <summary>Let go of the meshes and of what they were made from: a managed reference would keep them, and their place in video
    /// memory, until the garbage collector passes. Call once, when they are taken and shown or no longer wanted.</summary>
    public void Release()
    {
        if (_job >= 0)
        {
            WorkerThreadPool.WaitForTaskCompletion(_job);
            _job = -1;
        }
        foreach (ArrayMesh mesh in _meshes)
        {
            mesh.Dispose();
        }
        _folded?.Dispose();
        _lods.ForEach(lods => lods.Dispose());
        _lods.Clear();
        _meshes = Array.Empty<ArrayMesh>();
        _folded = null;
    }

    /// <summary>What it took the workers (ms).</summary>
    public double Milliseconds() => _milliseconds;

    /// <summary>The surfaces whose pane is gone.</summary>
    public int[] Shattered() => _shattered.ToArray();

    /// <summary>How many points moved.</summary>
    public int Moved() => _moved;

    internal static CharpyMetal.Surface Read(GArray arrays, bool pane, float stretch)
    {
        var s = new CharpyMetal.Surface
        {
            Points = Array.ConvertAll(arrays[(int)Mesh.ArrayType.Vertex].AsVector3Array(), Of),
            Normals = Array.ConvertAll(arrays[(int)Mesh.ArrayType.Normal].AsVector3Array(), Of),
            Tangents = arrays[(int)Mesh.ArrayType.Tangent].AsFloat32Array(),
            Uv = Array.ConvertAll(arrays[(int)Mesh.ArrayType.TexUV].AsVector2Array(), Of),
            Uv2 = Array.ConvertAll(arrays[(int)Mesh.ArrayType.TexUV2].AsVector2Array(), Of),
            Colours = Array.ConvertAll(arrays[(int)Mesh.ArrayType.Color].AsColorArray(), c => new Num.Vector4(c.R, c.G, c.B, c.A)),
            Indices = arrays[(int)Mesh.ArrayType.Index].AsInt32Array(),
            Pane = pane, Stretch = stretch, Triangles = true,
        };
        if (s.Indices.Length == 0)
        {
            s.Indices = Enumerable.Range(0, s.Points.Length).ToArray();
        }
        return s;
    }

    /// <summary>What a coarser level of the mesh as new is wrong by (m) once the metal is folded: a flat panel's was exact however
    /// coarse, and stayed flat, in full view, among the folds of the others.</summary>
    private const float COARSE_ERROR_M = 0.04f;

    /// <summary>What [param surface] (as ArrayMesh "_surfaces" holds it, [param points] points) has besides its points. Its coarser
    /// levels: edge length, indices, edge length, indices...</summary>
    private static Dress Dressed(GDictionary surface, int points)
    {
        var lods = new GDictionary();
        if (surface.TryGetValue("lods", out Variant found))
        {
            using GArray packed = found.AsGodotArray();
            int wide = points <= 65536 ? 2 : 4;
            for (int i = 0; i + 1 < packed.Count; i += 2)
            {
                byte[] bytes = packed[i + 1].AsByteArray();
                var indices = new int[bytes.Length / wide];
                for (int k = 0; k < indices.Length; k++)
                {
                    indices[k] = wide == 2 ? BitConverter.ToUInt16(bytes, k * 2) : BitConverter.ToInt32(bytes, k * 4);
                }
                lods[(float)packed[i].AsDouble() + COARSE_ERROR_M] = indices;
            }
        }
        return new Dress((Mesh.PrimitiveType)surface["primitive"].AsInt32(), surface["format"].AsUInt64(),
                surface.TryGetValue("name", out Variant name) ? name.AsString() : "", lods);
    }

    private static void Add(ArrayMesh mesh, CharpyMetal.Bent bent, Dress dress)
    {
        using var arrays = new GArray();
        arrays.Resize((int)Mesh.ArrayType.Max);
        arrays[(int)Mesh.ArrayType.Vertex] = Array.ConvertAll(bent.Points, Of);
        arrays[(int)Mesh.ArrayType.Normal] = Array.ConvertAll(bent.Normals, Of);
        if (bent.Tangents.Length > 0)
        {
            arrays[(int)Mesh.ArrayType.Tangent] = bent.Tangents;
        }
        Dressing(arrays, bent);
        ulong flags = (dress.Format & (ulong)Mesh.ArrayFormat.FlagCompressAttributes) | (ulong)MARKED;
        using var lods = new GDictionary();
        foreach ((Variant edge, Variant indices) in dress.Lods)
        {
            if (indices.AsInt32Array().Length < bent.Indices.Count)  // so much is torn away that a coarser level is none any more
            {
                lods[edge] = indices;
            }
        }
        mesh.AddSurfaceFromArrays(dress.Primitive, arrays, null, lods, (Mesh.ArrayFormat)flags);
        int last = mesh.GetSurfaceCount() - 1;
        mesh.SurfaceSetName(last, dress.Name);
    }

    /// <summary>The format of CUSTOM0 (the marks) and CUSTOM1 (the places).</summary>
    internal const Mesh.ArrayFormat MARKED = (Mesh.ArrayFormat)(((ulong)Mesh.ArrayCustomFormat.Rgba8Unorm << (int)Mesh.ArrayFormat.FormatCustom0Shift)
            | ((ulong)Mesh.ArrayCustomFormat.RgbaHalf << (int)Mesh.ArrayFormat.FormatCustom1Shift));

    /// <summary>What a bent surface has besides its shape, put in [param arrays].</summary>
    internal static void Dressing(GArray arrays, CharpyMetal.Bent bent)
    {
        arrays[(int)Mesh.ArrayType.Index] = bent.Indices.Count > 0 ? bent.Indices.ToArray() : new int[3];  // all torn: a point, not nothing
        arrays[(int)Mesh.ArrayType.Custom0] = bent.Marks;
        arrays[(int)Mesh.ArrayType.Custom1] = bent.Places;
        if (bent.Uv.Length > 0)
        {
            arrays[(int)Mesh.ArrayType.TexUV] = Array.ConvertAll(bent.Uv, Of);
        }
        if (bent.Uv2.Length > 0)
        {
            arrays[(int)Mesh.ArrayType.TexUV2] = Array.ConvertAll(bent.Uv2, Of);
        }
        if (bent.Colours.Length > 0)
        {
            arrays[(int)Mesh.ArrayType.Color] = Array.ConvertAll(bent.Colours, c => new Color(c.X, c.Y, c.Z, c.W));
        }
    }

    internal static Num.Vector3 Of(Vector3 v) => new((float)v.X, (float)v.Y, (float)v.Z);
    internal static Vector3 Of(Num.Vector3 v) => new(v.X, v.Y, v.Z);
    private static Num.Vector2 Of(Vector2 v) => new((float)v.X, (float)v.Y);
    internal static Vector2 Of(Num.Vector2 v) => new(v.X, v.Y);
}
