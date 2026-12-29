using Godot;
using System;
using System.Collections.Generic;

/// <summary>Triangles filling flat outlines, holes and all (RockCarver: the face of a cut). An outline runs
/// counter-clockwise seen from the tip of u × v, a hole clockwise.</summary>
internal static class PolygonFill
{
    /// <summary>The triangles (points of the outlines, counter-clockwise) filling [loops], which lie in the plane of
    /// [u] and [v]. Null when they cross each other or no triangulation covers their area.</summary>
    public static List<Vector3> Triangles(List<List<Vector3>> loops, Vector3 u, Vector3 v)
    {
        var outlines = new List<List<Point>>();
        var holes = new List<List<Point>>();
        double expected = 0;
        foreach (var loop in loops)
        {
            var flat = new List<Point>(loop.Count);
            foreach (var p in loop)
            {
                var point = new Point(p.Dot(u), p.Dot(v), p);
                if (flat.Count == 0 || !Same(flat[^1], point)) flat.Add(point);
            }
            while (flat.Count > 1 && Same(flat[0], flat[^1])) flat.RemoveAt(flat.Count - 1);
            double area = Area(flat);
            // A speck: a corner of the rock just touched by the plane.
            if (flat.Count < 3 || Math.Abs(area) < 1e-10) continue;
            expected += area;
            (area > 0 ? outlines : holes).Add(flat);
        }
        // A hole belongs to the smallest outline round it, and joins it from its rightmost point on.
        outlines.Sort((a, b) => Area(a).CompareTo(Area(b)));
        holes.Sort((a, b) => Rightmost(b).X.CompareTo(Rightmost(a).X));
        foreach (var hole in holes)
        {
            var home = outlines.Find(outline => Contains(outline, hole[0]));
            if (home == null || !Join(home, hole)) return null;
        }
        var triangles = new List<Vector3>();
        double covered = 0;
        foreach (var outline in outlines)
        {
            if (!Clip(outline, triangles, ref covered)) return null;
        }
        return Math.Abs(covered - expected) <= 1e-6 * Math.Max(expected, 1e-3) ? triangles : null;
    }

    private readonly record struct Point(double X, double Y, Vector3 P);

    private static bool Same(Point a, Point b) => Math.Abs(a.X - b.X) < 1e-9 && Math.Abs(a.Y - b.Y) < 1e-9;

    private static double Cross(Point a, Point b, Point c) => (b.X - a.X) * (c.Y - a.Y) - (b.Y - a.Y) * (c.X - a.X);

    private static double Area(List<Point> loop)
    {
        double sum = 0;
        for (int i = 0, j = loop.Count - 1; i < loop.Count; j = i++) sum += loop[j].X * loop[i].Y - loop[i].X * loop[j].Y;
        return sum * 0.5;
    }

    private static Point Rightmost(List<Point> loop)
    {
        var best = loop[0];
        foreach (var p in loop)
        {
            if (p.X > best.X) best = p;
        }
        return best;
    }

    private static bool Contains(List<Point> loop, Point p)
    {
        bool inside = false;
        for (int i = 0, j = loop.Count - 1; i < loop.Count; j = i++)
        {
            if (loop[i].Y > p.Y != loop[j].Y > p.Y &&
                p.X < (loop[j].X - loop[i].X) * (p.Y - loop[i].Y) / (loop[j].Y - loop[i].Y) + loop[i].X) inside = !inside;
        }
        return inside;
    }

    /// <summary>Opens [hole] into [outline] by a cut there and back between a point of each that see each other
    /// (Eberly's ear clipping with holes).</summary>
    private static bool Join(List<Point> outline, List<Point> hole)
    {
        int from = 0;
        for (int i = 1; i < hole.Count; i++)
        {
            if (hole[i].X > hole[from].X) from = i;
        }
        var m = hole[from];
        // The first edge met going right from the hole.
        double nearest = double.MaxValue;
        int to = -1;
        for (int i = 0, j = outline.Count - 1; i < outline.Count; j = i++)
        {
            var a = outline[j];
            var b = outline[i];
            if (a.Y > m.Y == b.Y > m.Y) continue;
            double x = a.X + (m.Y - a.Y) * (b.X - a.X) / (b.Y - a.Y);
            if (x < m.X || x >= nearest) continue;
            nearest = x;
            to = a.X > b.X ? j : i;
        }
        if (to < 0) return false;
        // A corner standing between the two hides that edge's end: the one least off the way is seen instead.
        var hit = new Point(nearest, m.Y, m.P);
        var end = outline[to];
        double best = double.MaxValue;
        for (int i = 0; i < outline.Count; i++)
        {
            var p = outline[i];
            if (Same(p, end) || p.X < m.X || !InTriangle(p, m, hit, end)) continue;
            double slope = Math.Abs(p.Y - m.Y) / Math.Max(p.X - m.X, 1e-12);
            if (slope >= best) continue;
            best = slope;
            to = i;
        }
        var joined = new List<Point>(hole.Count + 2);
        for (int i = 0; i <= hole.Count; i++) joined.Add(hole[(from + i) % hole.Count]);
        joined.Add(outline[to]);
        outline.InsertRange(to + 1, joined);
        return true;
    }

    /// <summary>Is [p] in the triangle a b c, whichever way it runs (its rim included)?</summary>
    private static bool InTriangle(Point p, Point a, Point b, Point c)
    {
        double ab = Cross(a, b, p), bc = Cross(b, c, p), ca = Cross(c, a, p);
        return (ab >= 0 && bc >= 0 && ca >= 0) || (ab <= 0 && bc <= 0 && ca <= 0);
    }

    /// <summary>Ear clipping: cuts off, one after the other, a corner with nothing of the outline inside it.</summary>
    private static bool Clip(List<Point> outline, List<Vector3> triangles, ref double covered)
    {
        var left = new List<Point>(outline);
        int at = 0, missed = 0;
        while (left.Count > 3)
        {
            int n = left.Count;
            at %= n;
            var a = left[(at + n - 1) % n];
            var b = left[at];
            var c = left[(at + 1) % n];
            double area = Cross(a, b, c);
            // A corner on a straight side is taken last: it covers nothing, and its neighbours may still need it.
            bool ear = area > (missed < n ? 1e-14 : -1e-12);
            for (int k = 0; ear && k < n; k++)
            {
                var p = left[k];
                if (Same(p, a) || Same(p, b) || Same(p, c)) continue;
                ear = !(Cross(a, b, p) >= 0 && Cross(b, c, p) >= 0 && Cross(c, a, p) >= 0);
            }
            if (!ear)
            {
                at++;
                if (++missed > 2 * n) return false;
                continue;
            }
            Add(triangles, a, b, c, ref covered);
            left.RemoveAt(at);
            // On to the next corner but one: always the same corner would leave a fan of slivers.
            at++;
            missed = 0;
        }
        if (left.Count == 3) Add(triangles, left[0], left[1], left[2], ref covered);
        return true;
    }

    private static void Add(List<Vector3> triangles, Point a, Point b, Point c, ref double covered)
    {
        triangles.Add(a.P);
        triangles.Add(b.P);
        triangles.Add(c.P);
        covered += Cross(a, b, c) * 0.5;
    }
}
