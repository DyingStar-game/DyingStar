using System;
using Godot;

/// <summary>
/// A face's shape from its landmarks on one or more photos (FaceFit, the game's photo-to-character): the weights of a
/// few shape keys (FLAME's identity directions, some of the creator's sliders) that make our head's landmarks land
/// on the photos'. Rounds alternate:
///   1. how the head stands on each photo (Stance): its size, turn and place, and from how near it was taken, by Gauss-Newton on what
///      the photo shows, x and y, from a similarity that MediaPipe's depth starts;
///   2. the weights, every photo at once, by regularised least squares on the photos' x and y, each key held to its bounds.
/// MediaPipe's depth is no measure of a face but its guess from a mean one: followed, even at 0.15 of x and y, it spoilt the noses (NoW's
/// scans, 2026-12-26: 1.86 mm off, 1.68 without, a mean face's 1.66).
/// The landmarks' model (their positions on the base head and each key's displacement of them) comes from the
/// bank (FaceFit.gd samples it); this only solves.
/// </summary>
public partial class FaceFitNative : RefCounted
{
    /// <summary>
    /// How near a photo was taken, 1 over the metres to the head: what is likely before its landmarks say, how far they may take it from
    /// there, and how exact one of them is on the head (m). A face from an arm's length has a nose a tenth larger than from across a room. On
    /// NoW's photos (2026-12-26) the selfies come out at 0.52 m, those somebody else took with a phone at 0.7 to 0.9.
    /// </summary>
    private const double UsualNear = 0.7, NearSpread = 0.8, MostNear = 3.0, LandmarkNoise = 0.35e-3;
    /// <summary>Gauss-Newton's steps for a stance: from nowhere, and from the last round's.</summary>
    private const int StanceSteps = 8, StanceAgain = 3;

    /// <summary>
    /// How a head stands on a photo: a point h of it (m) is at q = Turn * (h - Middle) before the camera (x right, y up, z towards it, m), and falls
    /// on the photo at At + Scale * q / (1 - Near * q.z) (pixels, y up). At.z is where MediaPipe's depth has the head's middle.
    /// </summary>
    private struct Stance
    {
        public Vector3 Middle, At;
        public double Scale, Near;
        public Basis Turn;

        public readonly Vector3 Before(Vector3 point) => Turn * (point - Middle);

        public readonly Vector2 Lay(Vector3 before)
        {
            double size = Scale / (1.0 - Near * before.Z);
            return new Vector2((float)(At.X + size * before.X), (float)(At.Y + size * before.Y));
        }

        /// <summary>
        /// { "scale", "basis", "origin" }: photo = scale * basis * head + origin in (x, -y, -z) pixels, for a head seen from afar, and "pivot", "near" (1 over
        /// pixels): what lies past the pivot's depth is drawn towards it (Bent).
        /// </summary>
        public readonly Godot.Collections.Dictionary Told() => new()
        {
            ["scale"] = Scale, ["basis"] = Turn, ["origin"] = At - Turn * Middle * (float)Scale, ["pivot"] = At, ["near"] = Near / Scale,
        };
    }

    /// <summary>
    /// Where a point laid as from afar (photo = scale * basis * head + origin, Stance.Told) falls on a photo taken from near: drawn away from
    /// [pivot] the more, the nearer the camera it is.
    /// </summary>
    public static Vector3 Bent(Vector3 laid, Vector3 pivot, double near)
    {
        double size = 1.0 / Math.Max(1.0 - near * (laid.Z - pivot.Z), 0.1);
        return new Vector3((float)(pivot.X + (laid.X - pivot.X) * size), (float)(pivot.Y + (laid.Y - pivot.Y) * size), laid.Z);
    }

    /// <summary>A landmark counts on a photo as its skin faces the camera: none under this cosine, all over the second
    /// (on a profile, the hidden half's landmarks are MediaPipe's guesses).</summary>
    private const double HiddenBelow = 0.05, SeenAbove = 0.35;

    /// <summary>
    /// How far a surface reaches from [centre] along each of [ways] (unit vectors), in the photo's pixels (x right, y down) once
    /// [toPhoto] has laid it there, as from afar, and [pivot] and [near] from as near as it was taken (Bent): per way the furthest crossing
    /// with a side of one of its [triangles] (three of [points] each), 0 where there is none. A head's outline, whatever way it is
    /// turned (PhotoOutline).
    /// </summary>
    public float[] Reach(Vector3[] points, int[] triangles, Transform3D toPhoto, Vector3 pivot, double near, Vector2 centre, Vector2[] ways)
    {
        var x = new double[points.Length];
        var y = new double[points.Length];
        var laid = new bool[points.Length];
        foreach (int i in triangles)
        {
            if (laid[i])
                continue;
            Vector3 p = Bent(toPhoto * points[i], pivot, near);
            x[i] = p.X - centre.X;
            y[i] = -p.Y - centre.Y;
            laid[i] = true;
        }
        var reach = new float[ways.Length];
        for (int w = 0; w < ways.Length; w++)
        {
            double dx = ways[w].X, dy = ways[w].Y, most = 0.0;
            for (int t = 0; t < triangles.Length; t += 3)
            {
                for (int e = 0; e < 3; e++)
                {
                    int a = triangles[t + e], b = triangles[t + (e + 1) % 3];
                    double ca = dx * y[a] - dy * x[a], cb = dx * y[b] - dy * x[b];
                    if (ca * cb > 0.0 || ca == cb)
                        continue;
                    double f = ca / (ca - cb), at = (dx * x[a] + dy * y[a]) * (1.0 - f) + (dx * x[b] + dy * y[b]) * f;
                    if (at > most)
                        most = at;
                }
            }
            reach[w] = (float)most;
        }
        return reach;
    }

    /// <summary>
    /// [baseLandmarks]: our head's N landmarks (m, +Y up, the face looking along +Z), [normals]: their skin's normals.
    /// [deltas]: K x N x 3, each key's
    /// displacement of them at weight 1. [lower] / [upper]: each key's bounds; [prior]: each key's ridge (m^2 a unit
    /// of weight squared, per unit of landmark weight). [landmarkWeights]: per landmark (0 to leave it out).
    /// [views]: per photo a Dictionary { "points": Vector3[] N (photo pixels: x right, y down, z MediaPipe's: towards
    /// the camera negative), "weight": float, "near": 1 over the metres it was taken from, looked for without it }. Returns { "weights":
    /// float[] K, "poses": an Array of Stance.Told()'s, "nears": float[] (1 over metres, per photo), "rms": residual (m, on the head) }.
    /// [priorMean]: per key, the weight its ridge pulls it towards, or null / empty for none (0). [loadDown] / [loadUp]: what a key loads
    /// the face by per unit of its weight squared, below 0 and above it (CreatorLimits), and [budget] the most they may come to together:
    /// the nearest face within it, not the nearest face shrunk to it afterwards. Empty: no such limit. [loadAfter]: per key, what is added
    /// to its weight once the face is fitted, which loads it too (null / empty: nothing).
    /// </summary>
    public Godot.Collections.Dictionary Fit(Vector3[] baseLandmarks, Vector3[] normals, float[] deltas, float[] lower, float[] upper,
        float[] prior, float[] landmarkWeights, Godot.Collections.Array views, int rounds, float[] priorMean = null, float[] loadDown = null,
        float[] loadUp = null, double budget = 0.0, float[] loadAfter = null)
    {
        int n = baseLandmarks.Length;
        int k = prior.Length;
        var w = new double[k];
        for (int j = 0; priorMean != null && j < Math.Min(k, priorMean.Length); j++)
            w[j] = priorMean[j];
        var poses = new Stance[views.Count];
        var near = new double[views.Count];
        var obs = new Vector3[views.Count][];
        var viewWeight = new double[views.Count];
        for (int v = 0; v < views.Count; v++)
        {
            var view = (Godot.Collections.Dictionary)views[v];
            Vector3[] pts = (Vector3[])view["points"];
            obs[v] = new Vector3[n];
            for (int i = 0; i < n; i++)
                obs[v][i] = new Vector3(pts[i].X, -pts[i].Y, -pts[i].Z);
            viewWeight[v] = view.ContainsKey("weight") ? (double)view["weight"] : 1.0;
            near[v] = view.ContainsKey("near") ? (double)view["near"] : -1.0;
        }
        var head = new Vector3[n];
        var seen = new float[views.Count][];
        double rms = 0.0;
        double price = 0.0;  // what a unit of load costs, once the budget is full (SolveWithin)
        for (int round = 0; round < rounds; round++)
        {
            for (int i = 0; i < n; i++)
            {
                double x = baseLandmarks[i].X, y = baseLandmarks[i].Y, z = baseLandmarks[i].Z;
                for (int j = 0; j < k; j++)
                {
                    int at = (j * n + i) * 3;
                    x += w[j] * deltas[at];
                    y += w[j] * deltas[at + 1];
                    z += w[j] * deltas[at + 2];
                }
                head[i] = new Vector3((float)x, (float)y, (float)z);
            }
            for (int v = 0; v < views.Count; v++)
            {
                if (round == 0)
                    poses[v] = StanceOf(head, normals, landmarkWeights, obs[v], near[v]);
                else
                    Settle(ref poses[v], head, normals, landmarkWeights, obs[v], near[v] < 0.0, StanceAgain);
                seen[v] = Visible(normals, landmarkWeights, poses[v].Turn);
            }
            w = SolveWeights(baseLandmarks, deltas, lower, upper, prior, priorMean, seen, obs, poses, viewWeight,
                new Limits(loadDown, loadUp, loadAfter, budget, k), round < rounds - 1 ? 2 : 8, head, w, ref price, out rms);
        }
        var weights = new float[k];
        for (int j = 0; j < k; j++)
            weights[j] = (float)w[j];
        var poseArray = new Godot.Collections.Array();
        var nears = new float[views.Count];
        for (int v = 0; v < views.Count; v++)
        {
            poseArray.Add(poses[v].Told());
            nears[v] = (float)poses[v].Near;
        }
        return new Godot.Collections.Dictionary { ["weights"] = weights, ["poses"] = poseArray, ["nears"] = nears, ["rms"] = rms };
    }

    /// <summary>
    /// [deltas] (K keys x N points x 3) with the keys from [first] on replaced by as many that each move several of them at once: the j-th
    /// new one moves them by the j-th column of [root] (rows: the old keys, one after the other).
    /// </summary>
    public float[] Mixed(float[] deltas, int keys, int first, float[] root)
    {
        int count = (int)Math.Round(Math.Sqrt(root.Length)), each = deltas.Length / Math.Max(keys, 1);
        var mixed = (float[])deltas.Clone();
        for (int j = 0; j < count; j++)
        {
            int to = (first + j) * each;
            Array.Clear(mixed, to, each);
            for (int k = 0; k < count; k++)
            {
                float share = root[k * count + j];
                int from = (first + k) * each;
                for (int i = 0; share != 0.0f && i < each; i++)
                    mixed[to + i] += share * deltas[from + i];
            }
        }
        return mixed;
    }

    /// <summary>
    /// The smallest change of a head fitted to a photo's landmarks that brings its outline to the photo's: its keys' steps. [marks] (K keys x N
    /// landmarks x 3): what each key moves of the landmarks at weight 1 (m), [landmarkWeights]: how much each counts (the mean of them is what
    /// a move is counted in); [prior]: each key's ridge (m^2 a unit of weight squared); [moves] (K x R): how far it moves the outline along each
    /// ray (m), [gap]: how much further each ray must go (m), [counts]: how much its square counts against the landmarks' mean (0: not told).
    /// </summary>
    public float[] Outlined(float[] marks, float[] landmarkWeights, float[] prior, float[] moves, float[] gap, float[] counts)
    {
        int k = prior.Length, n = landmarkWeights.Length, rays = gap.Length;
        double total = 0.0;
        foreach (float weight in landmarkWeights)
            total += weight;
        var a = new double[k, k];
        var b = new double[k];
        for (int j = 0; j < k; j++)
        {
            for (int l = 0; l <= j; l++)
            {
                double sum = 0.0;
                for (int i = 0; i < n; i++)
                {
                    int p = (j * n + i) * 3, q = (l * n + i) * 3;
                    sum += landmarkWeights[i] * ((double)marks[p] * marks[q] + (double)marks[p + 1] * marks[q + 1] + (double)marks[p + 2] * marks[q + 2]);
                }
                sum /= Math.Max(total, 1e-9);
                for (int r = 0; r < rays; r++)
                    sum += counts[r] * (double)moves[j * rays + r] * moves[l * rays + r];
                a[j, l] = a[l, j] = sum;
            }
            a[j, j] += prior[j];
            for (int r = 0; r < rays; r++)
                b[j] += counts[r] * (double)moves[j * rays + r] * gap[r];
        }
        double[] steps = SolveFixed(a, b, new double?[k]);
        var told = new float[k];
        for (int j = 0; j < k; j++)
            told[j] = (float)steps[j];
        return told;
    }

    /// <summary>
    /// How a head stands on a photo, as Fit poses it (Stance.Told()), the head as it is (no key solved): [head] its N landmarks (m), [normals]
    /// and [landmarkWeights] as Fit's, [points] the photo's (pixels, as Fit's views), [near] 1 over the metres it was taken from, looked for
    /// under 0.
    /// </summary>
    public Godot.Collections.Dictionary Pose(Vector3[] head, Vector3[] normals, float[] landmarkWeights, Vector3[] points, double near)
    {
        return StanceOf(head, normals, landmarkWeights, Observed(points), near).Told();
    }

    /// <summary>
    /// Where the points [head] (m) fall on a photo they stand on as [told] says (Pose's or one of Fit's "poses"): its pixels (x right, y down).
    /// </summary>
    public Vector2[] Lay(Vector3[] head, Godot.Collections.Dictionary told)
    {
        double scale = (double)told["scale"], near = (double)told["near"];
        var basis = (Basis)told["basis"];
        Vector3 origin = (Vector3)told["origin"], pivot = (Vector3)told["pivot"];
        var laid = new Vector2[head.Length];
        for (int i = 0; i < head.Length; i++)
        {
            Vector3 p = Bent(basis * head[i] * (float)scale + origin, pivot, near);
            laid[i] = new Vector2(p.X, -p.Y);
        }
        return laid;
    }

    /// <summary>A photo's landmarks (pixels: x right, y down, MediaPipe's depth) as the camera has them: x right, y up, z towards it.</summary>
    private static Vector3[] Observed(Vector3[] points)
    {
        var seen = new Vector3[points.Length];
        for (int i = 0; i < points.Length; i++)
            seen[i] = new Vector3(points[i].X, -points[i].Y, -points[i].Z);
        return seen;
    }

    /// <summary>The stance of [head] on a photo ([obs]: Observed's), as near as [near] says, or as its landmarks do under 0.</summary>
    private static Stance StanceOf(Vector3[] head, Vector3[] normals, float[] weights, Vector3[] obs, double near)
    {
        // Twice: a similarity by every landmark, then by those it shows only.
        var laid = Similarity(head, obs, weights);
        laid = Similarity(head, obs, Visible(normals, weights, laid.Item2));
        Vector3 middle = Vector3.Zero;
        double sum = 0.0;
        for (int i = 0; i < head.Length; i++)
        {
            if (weights[i] <= 0.0f)
                continue;
            middle += head[i] * weights[i];
            sum += weights[i];
        }
        middle /= (float)sum;
        var stance = new Stance
        {
            Middle = middle, Scale = laid.Item1, Turn = laid.Item2, Near = near < 0.0 ? UsualNear : near,
            At = laid.Item2 * middle * (float)laid.Item1 + laid.Item3,
        };
        Settle(ref stance, head, normals, weights, obs, near < 0.0, StanceSteps);
        return stance;
    }

    /// <summary>
    /// Gauss-Newton's [steps] of a stance on the landmarks' x and y: its turn, place and size and, where [free], from how near it was taken.
    /// </summary>
    private static void Settle(ref Stance stance, Vector3[] head, Vector3[] normals, float[] weights, Vector3[] obs, bool free, int steps)
    {
        const int Unknown = 7;
        var row = new double[2, Unknown];
        for (int step = 0; step < steps; step++)
        {
            float[] shown = Visible(normals, weights, stance.Turn);
            var m = new double[Unknown, Unknown];
            var g = new double[Unknown];
            double sum = 0.0, scale = stance.Scale, near = stance.Near;
            for (int i = 0; i < head.Length; i++)
            {
                double w = shown[i];
                if (w <= 0.0)
                    continue;
                sum += w;
                Vector3 q = stance.Before(head[i]);
                double f = 1.0 / (1.0 - near * q.Z), bend = f * f * near;
                double[] off = { (obs[i].X - stance.At.X) / scale - q.X * f, (obs[i].Y - stance.At.Y) / scale - q.Y * f };
                for (int axis = 0; axis < 2; axis++)
                {
                    double at = axis == 0 ? q.X : q.Y;
                    // Turned a little about x, y, z: q moves by the axis crossed with it.
                    row[axis, 0] = (axis == 0 ? 0.0 : -q.Z * f) + at * bend * q.Y;
                    row[axis, 1] = (axis == 0 ? q.Z * f : 0.0) - at * bend * q.X;
                    row[axis, 2] = axis == 0 ? -q.Y * f : q.X * f;
                    row[axis, 3] = axis == 0 ? 1.0 : 0.0;
                    row[axis, 4] = axis == 0 ? 0.0 : 1.0;
                    row[axis, 5] = at * f;
                    row[axis, 6] = at * f * f * q.Z;
                    for (int a = 0; a < Unknown; a++)
                    {
                        g[a] += w * row[axis, a] * off[axis];
                        for (int b = 0; b < Unknown; b++)
                            m[a, b] += w * row[axis, a] * row[axis, b];
                    }
                }
            }
            if (free)
            {
                double hold = LandmarkNoise * LandmarkNoise * sum / (NearSpread * NearSpread);
                m[6, 6] += hold;
                g[6] += hold * (UsualNear - near);
            }
            else
            {
                for (int a = 0; a < Unknown; a++)
                    m[6, a] = m[a, 6] = 0.0;
                m[6, 6] = 1.0;
                g[6] = 0.0;
            }
            for (int a = 0; a < Unknown; a++)
                m[a, a] *= 1.0 + 1e-9;
            double[] d = SolveFixed(m, g, new double?[Unknown]);
            var turned = new Vector3((float)d[0], (float)d[1], (float)d[2]);
            if (turned.Length() > 1e-12)
                stance.Turn = new Basis(turned.Normalized(), turned.Length()) * stance.Turn;
            stance.At += new Vector3((float)(d[3] * scale), (float)(d[4] * scale), 0.0f);
            stance.Scale = scale * Math.Exp(Math.Clamp(d[5], -0.2, 0.2));
            stance.Near = Math.Clamp(near + d[6], 0.0, MostNear);
        }
    }

    /// <summary>Per landmark, its weight on a photo seen from [r]: as its skin faces the camera.</summary>
    private static float[] Visible(Vector3[] normals, float[] weights, Basis r)
    {
        Vector3 camera = r.Transposed() * new Vector3(0.0f, 0.0f, 1.0f);  // the camera's direction, in the head's frame
        var out_ = new float[weights.Length];
        for (int i = 0; i < weights.Length; i++)
        {
            double facing = normals[i].Dot(camera);
            double t = Math.Clamp((facing - HiddenBelow) / (SeenAbove - HiddenBelow), 0.0, 1.0);
            out_[i] = (float)(weights[i] * t * t * (3.0 - 2.0 * t));
        }
        return out_;
    }

    // --- pose: obs ~= s R head + t ---------------------------------------------------------------------

    private static (double, Basis, Vector3) Similarity(Vector3[] head, Vector3[] obs, float[] weights)
    {
        double sw = 0.0;
        Vector3 mh = Vector3.Zero, mo = Vector3.Zero;
        for (int i = 0; i < head.Length; i++)
        {
            double wi = weights[i];
            if (wi <= 0.0)
                continue;
            sw += wi;
            mh += head[i] * (float)wi;
            mo += obs[i] * (float)wi;
        }
        mh /= (float)sw;
        mo /= (float)sw;
        // Cross-covariance S = sum w (h - mh)(o - mo)^T, then Horn's 4 x 4 matrix.
        var S = new double[3, 3];
        double hh = 0.0;
        for (int i = 0; i < head.Length; i++)
        {
            double wi = weights[i];
            if (wi <= 0.0)
                continue;
            Vector3 a = head[i] - mh, b = obs[i] - mo;
            double[] av = { a.X, a.Y, a.Z }, bv = { b.X, b.Y, b.Z };
            for (int r = 0; r < 3; r++)
                for (int c = 0; c < 3; c++)
                    S[r, c] += wi * av[r] * bv[c];
            hh += wi * a.LengthSquared();
        }
        double sxx = S[0, 0], sxy = S[0, 1], sxz = S[0, 2], syx = S[1, 0], syy = S[1, 1], syz = S[1, 2], szx = S[2, 0], szy = S[2, 1], szz = S[2, 2];
        var N = new double[4, 4]
        {
            { sxx + syy + szz, syz - szy, szx - sxz, sxy - syx },
            { syz - szy, sxx - syy - szz, sxy + syx, szx + sxz },
            { szx - sxz, sxy + syx, -sxx + syy - szz, syz + szy },
            { sxy - syx, szx + sxz, syz + szy, -sxx - syy + szz },
        };
        double[] q = LargestEigenvector(N);
        var quat = new Quaternion((float)q[1], (float)q[2], (float)q[3], (float)q[0]).Normalized();
        var basis = new Basis(quat);
        double num = 0.0;
        for (int i = 0; i < head.Length; i++)
        {
            double wi = weights[i];
            if (wi <= 0.0)
                continue;
            num += wi * (obs[i] - mo).Dot(basis * (head[i] - mh));
        }
        double s = num / hh;
        Vector3 t = mo - basis * mh * (float)s;
        return (s, basis, t);
    }

    /// <summary>The eigenvector of the largest eigenvalue of a symmetric 4 x 4 matrix (Jacobi rotations).</summary>
    private static double[] LargestEigenvector(double[,] m)
    {
        var a = (double[,])m.Clone();
        var v = new double[4, 4];
        for (int i = 0; i < 4; i++)
            v[i, i] = 1.0;
        for (int sweep = 0; sweep < 50; sweep++)
        {
            double off = 0.0;
            for (int p = 0; p < 4; p++)
                for (int q = p + 1; q < 4; q++)
                    off += a[p, q] * a[p, q];
            if (off < 1e-24)
                break;
            for (int p = 0; p < 4; p++)
                for (int q = p + 1; q < 4; q++)
                {
                    if (Math.Abs(a[p, q]) < 1e-300)
                        continue;
                    double theta = (a[q, q] - a[p, p]) / (2.0 * a[p, q]);
                    double t = Math.Sign(theta) / (Math.Abs(theta) + Math.Sqrt(theta * theta + 1.0));
                    if (theta == 0.0)
                        t = 1.0;
                    double c = 1.0 / Math.Sqrt(t * t + 1.0), s = t * c;
                    for (int r = 0; r < 4; r++)
                    {
                        double arp = a[r, p], arq = a[r, q];
                        a[r, p] = c * arp - s * arq;
                        a[r, q] = s * arp + c * arq;
                    }
                    for (int r = 0; r < 4; r++)
                    {
                        double apr = a[p, r], aqr = a[q, r];
                        a[p, r] = c * apr - s * aqr;
                        a[q, r] = s * apr + c * aqr;
                    }
                    for (int r = 0; r < 4; r++)
                    {
                        double vrp = v[r, p], vrq = v[r, q];
                        v[r, p] = c * vrp - s * vrq;
                        v[r, q] = s * vrp + c * vrq;
                    }
                }
        }
        int best = 0;
        for (int i = 1; i < 4; i++)
            if (a[i, i] > a[best, best])
                best = i;
        return new[] { v[0, best], v[1, best], v[2, best], v[3, best] };
    }

    // --- weights: regularised least squares in the cameras' frames ---------------------------------------

    private static double[] SolveWeights(Vector3[] baseLandmarks, float[] deltas, float[] lower, float[] upper, float[] prior,
        float[] priorMean, float[][] landmarkWeights, Vector3[][] obs, Stance[] poses, double[] viewWeight,
        Limits limits, int steps, Vector3[] about, double[] so, ref double price, out double rms)
    {
        int n = baseLandmarks.Length, k = prior.Length;
        var ata = new double[k, k];
        var atb = new double[k];
        double total = 0.0;
        // One row a landmark shown, a photo and an axis: per key what it moves there, and that times the row's weight.
        var moved = new double[k][];
        var weighed = new double[k][];
        for (int j = 0; j < k; j++)
        {
            moved[j] = new double[obs.Length * n * 2];
            weighed[j] = new double[obs.Length * n * 2];
        }
        int rows = 0;
        for (int v = 0; v < obs.Length; v++)
        {
            Stance pose = poses[v];
            for (int i = 0; i < n; i++)
            {
                double wi = landmarkWeights[v][i] * viewWeight[v];
                if (wi <= 0.0)
                    continue;
                // On the photo, at the head's scale, about the head of the weights so far ([about]): what a move towards the camera enlarges.
                Vector3 q = pose.Before(about[i]);
                double f = 1.0 / (1.0 - pose.Near * q.Z), bend = f * f * pose.Near;
                double offX = (obs[v][i].X - pose.At.X) / pose.Scale - q.X * f, offY = (obs[v][i].Y - pose.At.Y) / pose.Scale - q.Y * f;
                for (int j = 0; j < k; j++)
                {
                    int at = (j * n + i) * 3;
                    Vector3 dk = pose.Turn * new Vector3(deltas[at], deltas[at + 1], deltas[at + 2]);
                    double x = dk.X * f + q.X * bend * dk.Z, y = dk.Y * f + q.Y * bend * dk.Z;
                    moved[j][rows] = x;
                    moved[j][rows + 1] = y;
                    weighed[j][rows] = wi * x;
                    weighed[j][rows + 1] = wi * y;
                    offX += so[j] * x;
                    offY += so[j] * y;
                }
                for (int j = 0; j < k; j++)
                    atb[j] += weighed[j][rows] * offX + weighed[j][rows + 1] * offY;
                total += wi * 2.0;
                rows += 2;
            }
        }
        // The keys against each other, on every core: nine tenths of the time a face takes to fit.
        System.Threading.Tasks.Parallel.For(0, k, j =>
        {
            double[] a = weighed[j];
            for (int l = j; l < k; l++)
            {
                double[] b = moved[l];
                double sum = 0.0;
                for (int q = 0; q < rows; q++)
                    sum += a[q] * b[q];
                ata[j, l] = sum;
            }
        });
        for (int j = 0; j < k; j++)
            for (int l = 0; l < j; l++)
                ata[j, l] = ata[l, j];
        for (int j = 0; j < k; j++)
        {
            ata[j, j] += prior[j] * total;
            if (priorMean != null && j < priorMean.Length)
                atb[j] += prior[j] * total * priorMean[j];
        }
        double[] w = SolveWithin(ata, atb, lower, upper, limits, steps, ref price);
        // The residual, for the report (m on the head, all views and axes weighted).
        double err = 0.0;
        for (int v = 0; v < obs.Length; v++)
        {
            Stance pose = poses[v];
            for (int i = 0; i < n; i++)
            {
                double wi = landmarkWeights[v][i] * viewWeight[v];
                if (wi <= 0.0)
                    continue;
                Vector3 p = baseLandmarks[i];
                for (int j = 0; j < k; j++)
                {
                    int at = (j * n + i) * 3;
                    p += new Vector3(deltas[at], deltas[at + 1], deltas[at + 2]) * (float)w[j];
                }
                Vector2 on = pose.Lay(pose.Before(p));
                double dx = (on.X - obs[v][i].X) / pose.Scale, dy = (on.Y - obs[v][i].Y) / pose.Scale;
                err += wi * (dx * dx + dy * dy);
            }
        }
        rms = Math.Sqrt(err / Math.Max(total, 1e-12) * 2.0);
        return w;
    }

    /// <summary>
    /// What a face's weights load it by (Fit's loadDown, loadUp and loadAfter) and the most they may come to; no limit without a budget,
    /// or without a load for each of the [keys].
    /// </summary>
    private readonly struct Limits
    {
        private readonly float[] _down, _up, _after;
        private readonly double _budget;
        private readonly bool _any;

        public Limits(float[] down, float[] up, float[] after, double budget, int keys)
        {
            _down = down;
            _up = up;
            _after = after != null && after.Length >= keys ? after : null;
            _budget = budget;
            _any = budget > 0.0 && down != null && up != null && down.Length >= keys && up.Length >= keys;
        }

        /// <summary>What is added to key [j] once the face is fitted.</summary>
        public double After(int j) => _after != null ? _after[j] : 0.0;

        /// <summary>What key [j] at weight [w] loads the face by, per unit of what it then is squared.</summary>
        public double Of(int j, double w) => w + After(j) < 0.0 ? _down[j] : _up[j];

        /// <summary>Whether [w] loads the face more than it may be.</summary>
        public bool Past(double[] w)
        {
            if (!_any)
                return false;
            double sum = 0.0;
            for (int j = 0; j < w.Length; j++)
                sum += Of(j, w[j]) * (w[j] + After(j)) * (w[j] + After(j));
            return sum > _budget;
        }
    }

    /// <summary>
    /// SolveBounded's weights whose load is within the budget: where theirs is over it, what each key loads the face by is added to its
    /// ridge at a [price] raised until they are (the least costly way to give up some of the fit). A key's load depends on its side
    /// of 0: the one the last weights tried had. The price found, the closer to the least one the more [steps],
    /// is where the next round starts looking.
    /// </summary>
    private static double[] SolveWithin(double[,] ata, double[] atb, float[] lower, float[] upper, Limits limits, int steps, ref double price)
    {
        double[] w = SolveBounded(ata, atb, lower, upper);
        if (!limits.Past(w))
            return w;
        int k = atb.Length;
        var held = new double[k];
        for (int j = 0; j < k; j++)
            held[j] = ata[j, j];
        var pulled = new double[k];
        double[] side = w;
        double[] At(double at)
        {
            for (int j = 0; j < k; j++)
            {
                double load = at * limits.Of(j, side[j]);
                ata[j, j] = held[j] + load;
                pulled[j] = atb[j] - load * limits.After(j);  // (towards where it weighs nothing once that is added)
            }
            double[] found = SolveBounded(ata, pulled, lower, upper);
            side = found;
            return found;
        }
        // The price that fills the budget: four times as much until it is under, then between the last two.
        double low = 0.0, high = price > 0.0 ? price : 1e-6;
        double[] best = At(high);
        while (limits.Past(best) && high < 1e6)
        {
            low = high;
            high *= 4.0;
            best = At(high);
        }
        for (int step = 0; step < steps; step++)
        {
            double middle = low > 0.0 ? Math.Sqrt(low * high) : 0.5 * high;
            double[] tried = At(middle);
            if (limits.Past(tried))
                low = middle;
            else
            {
                high = middle;
                best = tried;
            }
        }
        price = high;
        for (int j = 0; j < k; j++)
            ata[j, j] = held[j];
        return best;
    }

    /// <summary>Bounds: solve, hold the keys past theirs at the bound, solve the others again.</summary>
    private static double[] SolveBounded(double[,] ata, double[] atb, float[] lower, float[] upper)
    {
        int k = atb.Length;
        var fixedAt = new double?[k];
        double[] w = new double[k];
        for (int pass = 0; pass < 4; pass++)
        {
            w = SolveFixed(ata, atb, fixedAt);
            bool changed = false;
            for (int j = 0; j < k; j++)
                if (fixedAt[j] == null && (w[j] < lower[j] || w[j] > upper[j]))
                {
                    fixedAt[j] = Math.Clamp(w[j], lower[j], upper[j]);
                    changed = true;
                }
            if (!changed)
                break;
        }
        return w;
    }

    /// <summary>Solves ata w = atb with some weights held (Cholesky on the free ones).</summary>
    private static double[] SolveFixed(double[,] ata, double[] atb, double?[] fixedAt)
    {
        int k = atb.Length;
        var free = new System.Collections.Generic.List<int>();
        for (int j = 0; j < k; j++)
            if (fixedAt[j] == null)
                free.Add(j);
        int m = free.Count;
        var a = new double[m, m];
        var b = new double[m];
        for (int x = 0; x < m; x++)
        {
            int j = free[x];
            b[x] = atb[j];
            for (int l = 0; l < k; l++)
                if (fixedAt[l] != null)
                    b[x] -= ata[j, l] * fixedAt[l].Value;
            for (int y = 0; y < m; y++)
                a[x, y] = ata[j, free[y]];
        }
        // Cholesky: a = L L^T.
        for (int x = 0; x < m; x++)
        {
            for (int y = 0; y <= x; y++)
            {
                double sum = a[x, y];
                for (int z = 0; z < y; z++)
                    sum -= a[x, z] * a[y, z];
                a[x, y] = x == y ? Math.Sqrt(Math.Max(sum, 1e-18)) : sum / a[y, y];
            }
        }
        var u = new double[m];
        for (int x = 0; x < m; x++)
        {
            double sum = b[x];
            for (int z = 0; z < x; z++)
                sum -= a[x, z] * u[z];
            u[x] = sum / a[x, x];
        }
        var sol = new double[m];
        for (int x = m - 1; x >= 0; x--)
        {
            double sum = u[x];
            for (int z = x + 1; z < m; z++)
                sum -= a[z, x] * sol[z];
            sol[x] = sum / a[x, x];
        }
        var w = new double[k];
        for (int j = 0; j < k; j++)
            w[j] = fixedAt[j] ?? 0.0;
        for (int x = 0; x < m; x++)
            w[free[x]] = sol[x];
        return w;
    }

    // --- the profile photo: the bridge's sliders from the face's outline (tools/character/face_survey/profile_fit.py) ---

    private const double ProfileBin = 0.5;  // mm: the outlines' height steps
    private const double ProfileTrim = 0.8;  // the share of the photo's outline points (nearest ours) each laying step follows
    // Our face's height (mm) per detector box height to start from: the box's size on a profile varies (0.5 on our renders,
    // about 1 on NoW's photos).
    private static readonly double[] ProfileStarts = { 0.7, 0.9, 1.1, 1.3 };
    private const int ProfileViewFrom = -25, ProfileViewTo = 10, ProfileViewStep = 5;  // degrees off a pure profile
    private const int ProfileLayIterations = 30;
    private const int ProfileLayRounds = 2;  // the rounds that lay the photo's outline again
    private const int ProfileFill = 2;  // height steps either side an outline step takes its furthest from

    /// <summary>
    /// The weights of a few shape keys (the bridge's) that make our head's outline seen from the side follow a profile
    /// photo's. [samples]: points on the front of our head as the other photos made it (mm, +Y up, the face looking
    /// along +Z); [deltas]: K x S x 3, each key's move of them at weight 1; [weights]: the keys' weights now (also
    /// what the ridge [ridge] pulls them back to), within [lower] / [upper]. [outline]: the photo's face edge, in
    /// detector box heights from the nose's tip, (forward, up). [noseLow] / [noseHigh]: our nose's heights (mm: its
    /// base, its root), what is fitted -- the rest of the outline (forehead, lips, chin) lays the photo's on ours: per
    /// view off a pure profile and starting scale, a trimmed ICP by a 2D similarity, the best kept. [fromY] / [toY]:
    /// our outline's heights; [faceHeight]: mm, forehead to chin. Returns { "weights": float[] K, "score": the laying's
    /// rms (mm, its best TRIM share), "view": degrees, "laid": Vector2[] the photo's outline as laid, "ours": Vector2[]
    /// our outline at the weights found (both (forward, up), mm) }.
    /// </summary>
    public Godot.Collections.Dictionary FitProfile(Vector3[] samples, float[] deltas, float[] weights, float[] lower, float[] upper,
        float ridge, Vector2[] outline, float noseLow, float noseHigh, float fromY, float toY, float faceHeight, int rounds)
    {
        int k = weights.Length, n = samples.Length;
        var w = new double[k];
        for (int j = 0; j < k; j++)
            w[j] = weights[j];
        var pts = new Vector3[n];
        // Laid by the forehead, lips and chin, which the bridge's keys leave where they are -- again after the first
        // round only, the nose's tip (where the laying starts) having moved (on NoW: laid once 1.384 mm, every round
        // 1.372, twice as well for two fifths of the cost).
        Current(samples, deltas, w, pts);
        var laid = Lay(pts, outline, noseLow, noseHigh, fromY, toY, faceHeight);
        var result = new float[k];
        if (laid.q == null)
        {
            Array.Copy(weights, result, k);
            return new Godot.Collections.Dictionary { ["weights"] = result, ["score"] = double.NaN, ["view"] = 0.0 };
        }
        for (int round = 0; round < rounds; round++)
        {
            if (round > 0)
                Current(samples, deltas, w, pts);
            if (round > 0 && round < ProfileLayRounds)
            {
                var again = Lay(pts, outline, noseLow, noseHigh, fromY, toY, faceHeight);
                if (again.q != null)
                    laid = again;
            }
            double hx = Math.Sin(laid.view * Math.PI / 180.0), hz = Math.Cos(laid.view * Math.PI / 180.0);
            // The photo's nose, root to base, against ours: how much further out it is, per point.
            double lo = noseLow - 2.0, hi = noseHigh + 4.0;
            var (zs, idx) = Envelope(pts, hx, hz, lo - ProfileBin, hi + ProfileBin);
            var ata = new double[k, k];
            var atb = new double[k];
            int rows = 0;
            foreach (Vector2 p in laid.q)
            {
                if (p.Y <= lo || p.Y >= hi)
                    continue;
                int b = (int)Math.Floor((p.Y - (lo - ProfileBin)) / ProfileBin);
                if (b < 0 || b >= idx.Length || idx[b] < 0)
                    continue;
                int s = idx[b];
                double r = p.X - zs[b];
                var jac = new double[k];
                for (int j = 0; j < k; j++)
                {
                    int at = (j * n + s) * 3;
                    jac[j] = deltas[at] * hx + deltas[at + 2] * hz;
                }
                for (int a = 0; a < k; a++)
                {
                    atb[a] += jac[a] * r;
                    for (int c = 0; c < k; c++)
                        ata[a, c] += jac[a] * jac[c];
                }
                rows++;
            }
            if (rows < 10)
                break;
            var shifted = new float[k * 2];
            for (int j = 0; j < k; j++)
            {
                ata[j, j] += ridge * rows;
                atb[j] += ridge * rows * (weights[j] - w[j]);
                shifted[j] = (float)(lower[j] - w[j]);
                shifted[k + j] = (float)(upper[j] - w[j]);
            }
            double[] step = SolveBounded(ata, atb, shifted[..k], shifted[k..]);
            for (int j = 0; j < k; j++)
                w[j] = Math.Clamp(w[j] + step[j], lower[j], upper[j]);
        }
        for (int j = 0; j < k; j++)
            result[j] = (float)w[j];
        // What was compared, for a look: the photo's outline as laid, ours (its final weights) seen from that view.
        Current(samples, deltas, w, pts);
        double vx = Math.Sin(laid.view * Math.PI / 180.0), vz = Math.Cos(laid.view * Math.PI / 180.0);
        var (finalFar, _) = Envelope(pts, vx, vz, fromY, toY);
        var ours = new System.Collections.Generic.List<Vector2>();
        for (int b = 0; b < finalFar.Length; b++)
            if (!double.IsNaN(finalFar[b]))
                ours.Add(new Vector2((float)finalFar[b], (float)(fromY + (b + 0.5) * ProfileBin)));
        return new Godot.Collections.Dictionary
        {
            ["weights"] = result, ["score"] = laid.score, ["view"] = laid.view, ["laid"] = laid.q, ["ours"] = ours.ToArray(),
        };
    }

    /// <summary>[pts] = [samples] moved by the keys at weights [w] ([deltas]: K x S x 3).</summary>
    private static void Current(Vector3[] samples, float[] deltas, double[] w, Vector3[] pts)
    {
        int n = samples.Length;
        for (int i = 0; i < n; i++)
        {
            double x = samples[i].X, y = samples[i].Y, z = samples[i].Z;
            for (int j = 0; j < w.Length; j++)
            {
                int at = (j * n + i) * 3;
                x += w[j] * deltas[at];
                y += w[j] * deltas[at + 1];
                z += w[j] * deltas[at + 2];
            }
            pts[i] = new Vector3((float)x, (float)y, (float)z);
        }
    }

    /// <summary>Our outline seen along (hx, 0, hz): per ProfileBin of height from [from], the furthest sample along it
    /// (NaN, -1 where none falls).</summary>
    private static (double[] far, int[] idx) Envelope(Vector3[] pts, double hx, double hz, double from, double to)
    {
        int bins = Math.Max(1, (int)Math.Ceiling((to - from) / ProfileBin));
        var far = new double[bins];
        var idx = new int[bins];
        for (int b = 0; b < bins; b++)
        {
            far[b] = double.NaN;
            idx[b] = -1;
        }
        for (int i = 0; i < pts.Length; i++)
        {
            int b = (int)Math.Floor((pts[i].Y - from) / ProfileBin);
            if (b < 0 || b >= bins)
                continue;
            double f = pts[i].X * hx + pts[i].Z * hz;
            if (idx[b] < 0 || f > far[b])
            {
                far[b] = f;
                idx[b] = i;
            }
        }
        // A height step no point of the face's front falls in takes one further back (the forehead's large
        // triangles): each step is the furthest of its neighbours', else the photo is laid on those dents.
        var outFar = new double[bins];
        var outIdx = new int[bins];
        for (int b = 0; b < bins; b++)
        {
            outFar[b] = double.NaN;
            outIdx[b] = -1;
            for (int c = Math.Max(0, b - ProfileFill); c <= Math.Min(bins - 1, b + ProfileFill); c++)
                if (idx[c] >= 0 && (outIdx[b] < 0 || far[c] > outFar[b]))
                {
                    outFar[b] = far[c];
                    outIdx[b] = idx[c];
                }
        }
        return (outFar, outIdx);
    }

    /// <summary>The photo's outline laid on ours (forward, up; mm) by its forehead, lips and chin.</summary>
    private static (Vector2[] q, double score, double view) Lay(Vector3[] pts, Vector2[] outline, double noseLow, double noseHigh,
        double fromY, double toY, double faceHeight)
    {
        (Vector2[] q, double score, double view) best = (null, double.MaxValue, 0.0);
        for (int deg = ProfileViewFrom; deg <= ProfileViewTo; deg += ProfileViewStep)
        {
            double hx = Math.Sin(deg * Math.PI / 180.0), hz = Math.Cos(deg * Math.PI / 180.0);
            var (far, _) = Envelope(pts, hx, hz, fromY, toY);
            var anchors = new System.Collections.Generic.List<Vector2>();
            Vector2 tip = Vector2.Zero;
            bool hasTip = false;
            double lowest = double.MaxValue, highest = double.MinValue;
            for (int b = 0; b < far.Length; b++)
            {
                if (double.IsNaN(far[b]))
                    continue;
                double y = fromY + (b + 0.5) * ProfileBin;
                lowest = Math.Min(lowest, y);
                highest = Math.Max(highest, y);
                var p = new Vector2((float)far[b], (float)y);
                if (y < noseLow - 4.0 || y > noseHigh + 4.0)
                    anchors.Add(p);
                if (y > noseLow && y < noseHigh && (!hasTip || p.X > tip.X))
                {
                    tip = p;
                    hasTip = true;
                }
            }
            if (!hasTip || anchors.Count < 10)
                continue;
            Vector2[] ours = anchors.ToArray();  // in height order: the nearest search walks out from a height
            foreach (double start in ProfileStarts)
            {
                var q = new Vector2[outline.Length];
                for (int i = 0; i < q.Length; i++)
                    q[i] = outline[i] * (float)(start * faceHeight) + tip;
                double score = double.MaxValue;
                for (int it = 0; it <= ProfileLayIterations; it++)
                {
                    var (d, j) = Nearest(q, ours);
                    // Only the photo's points within our outline's heights: its neck, the top of its head have nothing
                    // to match and would pull the laying (shrink it towards our ends).
                    var inside = new System.Collections.Generic.List<double>();
                    for (int i = 0; i < q.Length; i++)
                        if (q[i].Y > lowest - 1.0 && q[i].Y < highest + 1.0)
                            inside.Add(d[i]);
                    if (inside.Count < 10)
                        break;
                    var sorted = inside.ToArray();
                    Array.Sort(sorted);
                    int keepCount = Math.Max(1, (int)(ProfileTrim * sorted.Length));
                    double cut = sorted[keepCount - 1];
                    double sum = 0.0;
                    for (int i = 0; i < keepCount; i++)
                        sum += sorted[i] * sorted[i];
                    score = Math.Sqrt(sum / keepCount);
                    if (it == ProfileLayIterations)
                        break;
                    var src = new System.Collections.Generic.List<Vector2>();
                    var dst = new System.Collections.Generic.List<Vector2>();
                    for (int i = 0; i < q.Length; i++)
                        if (d[i] <= cut && q[i].Y > lowest - 1.0 && q[i].Y < highest + 1.0)
                        {
                            src.Add(q[i]);
                            dst.Add(ours[j[i]]);
                        }
                    q = Similarity2(src, dst, q);
                }
                if (score < best.score)
                    best = (q, score, deg);
            }
        }
        return best;
    }

    /// <summary>Per point of [q], its nearest of [ours] (sorted by height): distance and index.</summary>
    private static (double[] d, int[] j) Nearest(Vector2[] q, Vector2[] ours)
    {
        var d = new double[q.Length];
        var j = new int[q.Length];
        for (int i = 0; i < q.Length; i++)
        {
            int lo = 0, hi = ours.Length;
            while (lo < hi)
            {
                int mid = (lo + hi) / 2;
                if (ours[mid].Y < q[i].Y)
                    lo = mid + 1;
                else
                    hi = mid;
            }
            double best = double.MaxValue;
            int at = 0;
            for (int a = lo; a < ours.Length && ours[a].Y - q[i].Y < best; a++)
            {
                double dd = q[i].DistanceTo(ours[a]);
                if (dd < best)
                {
                    best = dd;
                    at = a;
                }
            }
            for (int a = lo - 1; a >= 0 && q[i].Y - ours[a].Y < best; a--)
            {
                double dd = q[i].DistanceTo(ours[a]);
                if (dd < best)
                {
                    best = dd;
                    at = a;
                }
            }
            d[i] = best;
            j[i] = at;
        }
        return (d, j);
    }

    /// <summary>[all] moved by the 2D similarity taking [src] onto [dst]: Horn's symmetric scale (a curve's nearest
    /// points pull no collapse).</summary>
    private static Vector2[] Similarity2(System.Collections.Generic.List<Vector2> src, System.Collections.Generic.List<Vector2> dst,
        Vector2[] all)
    {
        int m = src.Count;
        double msx = 0, msy = 0, mdx = 0, mdy = 0;
        for (int i = 0; i < m; i++)
        {
            msx += src[i].X;
            msy += src[i].Y;
            mdx += dst[i].X;
            mdy += dst[i].Y;
        }
        msx /= m;
        msy /= m;
        mdx /= m;
        mdy /= m;
        double sxx = 0, sxy = 0, syx = 0, syy = 0, na = 0, nb = 0;
        for (int i = 0; i < m; i++)
        {
            double ax = src[i].X - msx, ay = src[i].Y - msy, bx = dst[i].X - mdx, by = dst[i].Y - mdy;
            sxx += ax * bx;
            sxy += ax * by;
            syx += ay * bx;
            syy += ay * by;
            na += ax * ax + ay * ay;
            nb += bx * bx + by * by;
        }
        double angle = Math.Atan2(sxy - syx, sxx + syy);  // the rotation taking a onto b
        double c = Math.Cos(angle), s = Math.Sin(angle);
        double scale = Math.Sqrt(nb / Math.Max(na, 1e-12));
        var outp = new Vector2[all.Length];
        for (int i = 0; i < all.Length; i++)
        {
            double ax = all[i].X - msx, ay = all[i].Y - msy;
            outp[i] = new Vector2((float)(scale * (c * ax - s * ay) + mdx), (float)(scale * (s * ax + c * ay) + mdy));
        }
        return outp;
    }
}
