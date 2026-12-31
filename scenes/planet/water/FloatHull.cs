using System;
using System.Collections.Generic;
using System.Numerics;

/// <summary>
/// What the water sees of a body: its closed volume cut into cells, its outer skin in panels, and the rooms inside it that can fill
/// (docs/WATER.md). Made once per model from its triangles, in the body's own frame, then only read: any number of bodies share one.
///
/// The triangles need not be a clean closed surface: they are laid on a grid, what the outside cannot reach through it is inside. A
/// hole narrower than a cell does not count here: it is a leak (FloatSim.Hole), not an open side.
///
/// The body's own sides fall in the middle of the grid's outer cells, half of which are outside: a box has its exact volume.
/// </summary>
public sealed class FloatHull
{
    /// <summary>A piece of volume (m3) round a point; Room: what it is part of, -1 for what never fills.</summary>
    public readonly record struct Cell(Vector3 At, float Volume, int Room);

    /// <summary>A piece of the outer skin: its area (m2) and the way out of the body.</summary>
    public readonly record struct Panel(Vector3 At, Vector3 Out, float Area, int Room);

    /// <summary>A closed space: how much water it holds (m3), its middle, and its box.</summary>
    public readonly record struct Space(float Holds, Vector3 Middle, Vector3 Low, Vector3 High, int[] Cells);

    /// <summary>A space smaller than this many cells is no room: the thickness of a wall.</summary>
    private const int LEAST_ROOM = 6;

    public readonly float Size;
    public readonly Cell[] Cells;
    public readonly Panel[] Panels;
    public readonly Space[] Rooms;
    public readonly float Volume, Skin;
    /// <summary>Where its matter is: the middles of the cells its triangles go through.</summary>
    public readonly Vector3[] Matter;
    public readonly Vector3 Low, High;

    private const byte OUT = 1, WALL = 2, IN = 3;

    /// <summary>[param triangles]: nine numbers each (m). [param size]: the cells' side (m), a little more or less so
    /// that a whole number of them fits. [param solid]: the share of a room that the
    /// structure and what is aboard take, that no water replaces, and the share of an open frame (a truck's bed, its chassis) that is matter:
    /// the water runs through the rest. A thing without a room (a stone) is full.</summary>
    public FloatHull(IReadOnlyList<float[]> triangles, float size, float solid)
    {
        Low = new Vector3(float.MaxValue);
        High = new Vector3(float.MinValue);
        foreach (float[] t in triangles)
        {
            for (int i = 0; i < t.Length - 2; i += 3)
            {
                var p = new Vector3(t[i], t[i + 1], t[i + 2]);
                Low = Vector3.Min(Low, p);
                High = Vector3.Max(High, p);
            }
        }
        Vector3 span = Vector3.Max(High - Low, new Vector3(0.02f));
        int nx = Fits(span.X, size) + 3, ny = Fits(span.Y, size) + 3, nz = Fits(span.Z, size) + 3;
        var side = new Vector3(span.X / (nx - 3), span.Y / (ny - 3), span.Z / (nz - 3));
        Vector3 corner = Low - 1.5f * side;
        float whole = side.X * side.Y * side.Z;
        Size = MathF.Cbrt(whole);
        var kind = new byte[nx * ny * nz];
        int At(int x, int y, int z) => x + nx * (y + ny * z);
        foreach (float[] t in triangles)
        {
            for (int i = 0; i + 8 < t.Length; i += 9)
            {
                Lay(new Vector3(t[i], t[i + 1], t[i + 2]) - corner, new Vector3(t[i + 3], t[i + 4], t[i + 5]) - corner,
                        new Vector3(t[i + 6], t[i + 7], t[i + 8]) - corner, side, kind, nx, ny, nz);
            }
        }
        var step = new[] {(1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)};
        void Fill(int from, byte with, Action<int> each)
        {
            var open = new Stack<int>();
            open.Push(from);
            kind[from] = with;
            while (open.Count > 0)
            {
                int c = open.Pop();
                each(c);
                int x = c % nx, y = c / nx % ny, z = c / (nx * ny);
                foreach ((int dx, int dy, int dz) in step)
                {
                    int a = x + dx, b = y + dy, d = z + dz;
                    if (a >= 0 && b >= 0 && d >= 0 && a < nx && b < ny && d < nz && kind[At(a, b, d)] == 0)
                    {
                        kind[At(a, b, d)] = with;
                        open.Push(At(a, b, d));
                    }
                }
            }
        }
        for (int c = 0; c < kind.Length; c++)  // the grid's border is all outside
        {
            int x = c % nx, y = c / nx % ny, z = c / (nx * ny);
            if (kind[c] == 0 && (x == 0 || y == 0 || z == 0 || x == nx - 1 || y == ny - 1 || z == nz - 1))
            {
                Fill(c, OUT, _ => { });
            }
        }
        var room = new int[kind.Length];
        Array.Fill(room, -1);
        var spaces = new List<List<int>>();
        for (int c = 0; c < kind.Length; c++)
        {
            if (kind[c] == 0)
            {
                var all = new List<int>();
                Fill(c, IN, all.Add);
                if (all.Count >= LEAST_ROOM)
                {
                    all.ForEach(k => room[k] = spaces.Count);
                    spaces.Add(all);
                }
            }
        }
        // The walls: each bare side leaves half of the cell outside; each is part of the room it closes.
        var cells = new List<Cell>();
        var matter = new List<Vector3>();
        var held = new List<int>[spaces.Count];
        for (int r = 0; r < held.Length; r++)
        {
            held[r] = new List<int>();
        }
        var panels = new List<Panel>();
        for (int c = 0; c < kind.Length; c++)
        {
            if (kind[c] == OUT)
            {
                continue;
            }
            int x = c % nx, y = c / nx % ny, z = c / (nx * ny);
            var middle = corner + new Vector3(x + 0.5f, y + 0.5f, z + 0.5f) * side;
            if (kind[c] == WALL)
            {
                matter.Add(middle);
            }
            Vector3 faces = Vector3.Zero;
            int bare = 0, of = room[c];
            foreach ((int dx, int dy, int dz) in step)
            {
                int a = x + dx, b = y + dy, d = z + dz;
                bool gone = a < 0 || b < 0 || d < 0 || a >= nx || b >= ny || d >= nz || kind[At(a, b, d)] == OUT;
                bare += gone ? 1 : 0;
                faces += gone ? new Vector3(dx, dy, dz) : Vector3.Zero;
                of = of < 0 && !gone ? room[At(a, b, d)] : of;
            }
            float volume = whole * MathF.Pow(0.5f, bare) * (of < 0 && spaces.Count > 0 ? solid : 1f);
            if (of >= 0)
            {
                held[of].Add(cells.Count);
            }
            cells.Add(new Cell(middle, volume, of));
            if (bare == 0)
            {
                continue;
            }
            // Which way is out, from the cells further round: a slanted side is slanted, not a flight of steps.
            Vector3 way = Vector3.Zero;
            for (int dz = -2; dz <= 2; dz++)
            {
                for (int dy = -2; dy <= 2; dy++)
                {
                    for (int dx = -2; dx <= 2; dx++)
                    {
                        int a = x + dx, b = y + dy, d = z + dz;
                        if (a < 0 || b < 0 || d < 0 || a >= nx || b >= ny || d >= nz || kind[At(a, b, d)] == OUT)
                        {
                            way += new Vector3(dx, dy, dz) / side / MathF.Max(dx * dx + dy * dy + dz * dz, 1f);
                        }
                    }
                }
            }
            if (way.LengthSquared() < 1e-6f)
            {
                way = faces;
            }
            if (way.LengthSquared() < 1e-6f)
            {
                continue;  // a thin plate, bare on both sides alike: two panels would cancel out
            }
            way = Vector3.Normalize(way);
            // The area whose shadow along the axes is that of the bare sides.
            float area = MathF.Max(MathF.Abs(Vector3.Dot(faces / side, way)) * whole, 0.3f * Size * Size);
            panels.Add(new Panel(middle, way, area, of));
        }
        Cells = cells.ToArray();
        Panels = panels.ToArray();
        Matter = matter.ToArray();
        Rooms = new Space[spaces.Count];
        for (int r = 0; r < Rooms.Length; r++)
        {
            float holds = 0f;
            var middle = Vector3.Zero;
            var low = new Vector3(float.MaxValue);
            var high = new Vector3(float.MinValue);
            foreach (int k in held[r])
            {
                holds += Cells[k].Volume;
                middle += Cells[k].At * Cells[k].Volume;
                low = Vector3.Min(low, Cells[k].At);
                high = Vector3.Max(high, Cells[k].At);
            }
            Rooms[r] = new Space(holds * (1f - solid), middle / holds, low, high, held[r].ToArray());
        }
        foreach (Cell c in Cells)
        {
            Volume += c.Volume;
        }
        foreach (Panel p in Panels)
        {
            Skin += p.Area;
        }
    }

    /// <summary>The centre of mass and the inertia about it (kg.m2) of [param mass] kg spread evenly over its matter.</summary>
    public (Vector3 Centre, Matrix4x4 Inertia) Spread(float mass)
    {
        var centre = Vector3.Zero;
        foreach (Vector3 m in Matter)
        {
            centre += m / Matter.Length;
        }
        float xx = 0f, yy = 0f, zz = 0f, xy = 0f, xz = 0f, yz = 0f, one = mass / Matter.Length;
        foreach (Vector3 m in Matter)
        {
            Vector3 d = m - centre;
            xx += one * d.X * d.X;
            yy += one * d.Y * d.Y;
            zz += one * d.Z * d.Z;
            xy += one * d.X * d.Y;
            xz += one * d.X * d.Z;
            yz += one * d.Y * d.Z;
        }
        return (centre, new Matrix4x4(yy + zz, -xy, -xz, 0f, -xy, xx + zz, -yz, 0f, -xz, -yz, xx + yy, 0f, 0f, 0f, 0f, 1f));
    }

    /// <summary>The room nearest [param at], within [param reach] m of its cells: -1 for none.</summary>
    public int RoomNear(Vector3 at, float reach)
    {
        int best = -1;
        float near = reach * reach;
        for (int r = 0; r < Rooms.Length; r++)
        {
            foreach (int k in Rooms[r].Cells)
            {
                float d = Vector3.DistanceSquared(Cells[k].At, at);
                if (d < near)
                {
                    (near, best) = (d, r);
                }
            }
        }
        return best;
    }

    private static int Fits(float span, float size) => Math.Max((int)MathF.Round(span / size), 1);

    private static void Lay(Vector3 a, Vector3 b, Vector3 c, Vector3 side, byte[] kind, int nx, int ny, int nz)
    {
        float longest = MathF.Sqrt(MathF.Max(Vector3.DistanceSquared(a, b), MathF.Max(Vector3.DistanceSquared(b, c), Vector3.DistanceSquared(a, c))));
        int n = Math.Max((int)MathF.Ceiling(longest / (0.45f * MathF.Min(side.X, MathF.Min(side.Y, side.Z)))), 1);
        for (int i = 0; i <= n; i++)
        {
            for (int j = 0; j <= n - i; j++)
            {
                Vector3 p = (a + (b - a) * ((float)i / n) + (c - a) * ((float)j / n)) / side;
                int x = Math.Clamp((int)p.X, 0, nx - 1), y = Math.Clamp((int)p.Y, 0, ny - 1), z = Math.Clamp((int)p.Z, 0, nz - 1);
                kind[x + nx * (y + ny * z)] = WALL;
            }
        }
    }
}
