using System;
using System.Collections.Generic;
using Godot;

/// <summary>
/// C# twin of CrowdSeparation (crowd_separation.gd): the same sums in the same order, so that a machine without this
/// assembly puts the citizens at the same places. The constants come from the GDScript. No state: any thread, several at once.
/// </summary>
public partial class CrowdSeparationNative : RefCounted
{
    private const double FloorM = 2.5;

    private static long Cell(double x, double z, double size) =>
        ((long)Math.Floor(x / size) << 32) ^ (uint)(int)Math.Floor(z / size);

    /// <summary>CrowdSeparation.offsets.</summary>
    public Vector3[] Offsets(Vector3[] pos, Vector3[] dir, byte[] hidden, double reach, double gap, double maxStep,
        double maxPush, int rounds)
    {
        int n = pos.Length;
        var result = new Vector3[n];
        var lastIn = new Dictionary<long, int>();
        var before = new int[n];
        for (int i = 0; i < n; i++)
        {
            if (hidden[i] != 0) continue;
            long cell = Cell(pos[i].X, pos[i].Z, reach);
            before[i] = lastIn.TryGetValue(cell, out int met) ? met : -1;
            lastIn[cell] = i;
        }
        double k = gap * 0.5 / reach;
        for (int i = 0; i < n; i++)
        {
            if (hidden[i] != 0) continue;
            double px = pos[i].X, py = pos[i].Y, pz = pos[i].Z, sx = 0.0, sz = 0.0;
            double rx = -dir[i].Z, rz = dir[i].X; // dir x up: to their right
            double rl = Math.Sqrt(rx * rx + rz * rz);
            bool moves = dir[i].LengthSquared() > 0.0;
            if (rl > 0.0) { rx /= rl; rz /= rl; }
            for (int dx = -1; dx <= 1; dx++)
            for (int dz = -1; dz <= 1; dz++)
            {
                if (!lastIn.TryGetValue(Cell(px + dx * reach, pz + dz * reach, reach), out int j)) continue;
                for (; j >= 0; j = before[j])
                {
                    if (j == i || Math.Abs(pos[j].Y - py) > FloorM) continue;
                    double ax = px - pos[j].X, az = pz - pos[j].Z;
                    double d = Math.Sqrt(ax * ax + az * az);
                    if (d >= reach) continue;
                    double push = (reach - d) * k;
                    if (moves) { sx += rx * push; sz += rz * push; }
                    else if (d > 0.0001) { sx += ax / d * push; sz += az / d * push; }
                    else sx += i < j ? push : -push;
                }
            }
            result[i] = Limited(sx, sz, maxStep);
        }
        PartWays(pos, hidden, result, reach, gap, maxPush, rounds);
        return result;
    }

    private static Vector3 Limited(double x, double z, double most)
    {
        double l = Math.Sqrt(x * x + z * z);
        return l > most ? new Vector3(x / l * most, 0.0, z / l * most) : new Vector3(x, 0.0, z);
    }

    private static void PartWays(Vector3[] pos, byte[] hidden, Vector3[] steps, double reach, double gap, double maxPush, int rounds)
    {
        var who = new List<int>();
        for (int i = 0; i < pos.Length; i++)
            if (hidden[i] == 0) who.Add(i);
        int n = who.Count;
        var x = new double[n];
        var z = new double[n];
        var before = new int[n];
        var lastIn = new Dictionary<long, int>();
        for (int k = 0; k < n; k++)
        {
            x[k] = pos[who[k]].X + steps[who[k]].X;
            z[k] = pos[who[k]].Z + steps[who[k]].Z;
            long cell = Cell(x[k], z[k], reach);
            before[k] = lastIn.TryGetValue(cell, out int met) ? met : -1;
            lastIn[cell] = k;
        }
        var a = new List<int>();
        var b = new List<int>();
        double near2 = 1.7 * reach * reach;
        for (int k = 0; k < n; k++)
        for (int dx = -1; dx <= 1; dx++)
        for (int dz = -1; dz <= 1; dz++)
        {
            if (!lastIn.TryGetValue(Cell(x[k] + dx * reach, z[k] + dz * reach, reach), out int j)) continue;
            for (; j >= 0; j = before[j])
            {
                double ax = x[j] - x[k], az = z[j] - z[k];
                if (j < k && Math.Abs(pos[who[j]].Y - pos[who[k]].Y) <= FloorM && ax * ax + az * az < near2) { a.Add(k); b.Add(j); }
            }
        }
        if (a.Count == 0) return;
        var fromX = (double[])x.Clone();
        var fromZ = (double[])z.Clone();
        var pushX = new double[n];
        var pushZ = new double[n];
        for (int round = 0; round < rounds; round++)
        {
            Array.Clear(pushX);
            Array.Clear(pushZ);
            bool moved = false;
            for (int p = 0; p < a.Count; p++)
            {
                int i = a[p], j = b[p];
                double ax = x[i] - x[j], az = z[i] - z[j], d2 = ax * ax + az * az;
                if (d2 >= gap * gap) continue;
                moved = true;
                double d = Math.Sqrt(d2), apart = d;
                if (d < 0.001) // on the very same spot: a way of their own
                {
                    double turn = (double)((uint)GD.Hash(new Vector2I(who[i], who[j])) % 628) * 0.01;
                    ax = Math.Cos(turn);
                    az = Math.Sin(turn);
                    d = 1.0;
                    apart = 0.0;
                }
                double by = (gap - apart) * 0.4 / d;
                pushX[i] += ax * by;
                pushZ[i] += az * by;
                pushX[j] -= ax * by;
                pushZ[j] -= az * by;
            }
            if (!moved) break;
            for (int k = 0; k < n; k++) { x[k] += pushX[k]; z[k] += pushZ[k]; }
        }
        for (int k = 0; k < n; k++) steps[who[k]] += Limited(x[k] - fromX[k], z[k] - fromZ[k], maxPush);
    }
}
