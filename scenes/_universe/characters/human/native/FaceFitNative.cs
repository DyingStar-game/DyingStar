using System;
using System.Runtime.CompilerServices;
using Godot;
using Several = System.Numerics.Vector<double>;

/// <summary>
/// A face's shape from its landmarks on one or more photos (FaceFit, the game's photo-to-character): the likeliest weights of a few shape
/// keys (the ways real heads differ, a photo's expression, some of the creator's sliders), told where a detector reads the landmarks of our
/// head on the photos and how it errs.
///
/// It does not err one landmark at a time: a brow, a jaw, a cheek's edge are read a few millimetres off all together, more so on
/// an unusual face. Taken for noise of each landmark, those errors went into the faces. So a photo has unknowns of its own beside
/// the head's weights: how the head stands on it (Stance), from how near it was taken, and how much of each of the reader's usual
/// errors it has. All are looked for together, by Gauss-Newton on what the photo shows, x and y, each unknown held as the
/// likeliest it is; from a stance that MediaPipe's depth starts.
///
/// MediaPipe's depth is no measure of a face but its guess from a mean one: followed, even at 0.15 of x and y, it spoilt the noses (NoW's
/// scans, 2026-12-26: 1.86 mm off, 1.68 without, a mean face's 1.66).
/// The landmarks' model (their positions on the base head and each key's displacement of them) comes from the
/// bank (FaceFit.gd samples it); this only solves.
/// </summary>
public partial class FaceFitNative : RefCounted
{
    /// <summary>
    /// How near a photo was taken, 1 over the metres to the head: what is likely before its landmarks say, and how far they may take it
    /// from there. A face from an arm's length has a nose a tenth larger than from across a room.
    /// </summary>
    private const double UsualNear = 1.0 / 1.2, NearSpread = 0.6, MostNear = 3.0;
    /// <summary>Gauss-Newton's steps for a stance alone.</summary>
    private const int StanceSteps = 8;
    /// <summary>The unknowns of a stance: a turn about x, y and z, a move across and up (m), its size (a logarithm), its nearness.</summary>
    private const int StanceUnknowns = 7;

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

        /// <summary>Moved by the step of its StanceUnknowns that [steps] has from [at] on.</summary>
        public void Move(double[] steps, int at)
        {
            var turned = new Vector3((float)steps[at], (float)steps[at + 1], (float)steps[at + 2]);
            if (turned.Length() > 1e-12)
                Turn = new Basis(turned.Normalized(), turned.Length()) * Turn;
            At += new Vector3((float)(steps[at + 3] * Scale), (float)(steps[at + 4] * Scale), 0.0f);
            Scale *= Math.Exp(Math.Clamp(steps[at + 5], -0.2, 0.2));
            Near = Math.Clamp(Near + steps[at + 6], 0.0, MostNear);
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

    /// <summary>A photo the head is fitted to, and what is looked for of it alone.</summary>
    private sealed class Photo
    {
        public Vector3[] Points;
        public float[] Counts, Ways;
        public Vector3[] Off;
        public double Near;
        /// <summary>How many Ways, and where theirs and the stance's unknowns are among them all.</summary>
        public int WayCount, WaysAt, StanceAt;
        public Stance Stance;
    }

    /// <summary>
    /// [baseLandmarks]: our head's N landmarks (m, +Y up, the face looking along +Z), [normals]: their skin's normals. [deltas]: K x N x 3,
    /// each key's displacement of them at weight 1. [lower] / [upper]: each key's bounds; [prior]: how sure it is that a key is not moved (1
    /// over the square of what is usual of its weight). [views]: per photo a Dictionary { "points": Vector3[] N (photo pixels: x right, y
    /// down, z MediaPipe's: towards the camera negative), "counts": float[] N (how surely each landmark is read: 1 over the square of the
    /// metres it is off on the head, 0 to leave it out), "off": Vector3[] N or nothing (m, on the head: what the reader adds to every
    /// photo's landmarks), "ways": float[] M x N x 3 or nothing (the ways it errs from a photo to the next, one deviation each), "near": 1
    /// over the metres it was taken from, looked for where it is under 0 or missing }.
    /// Returns { "weights": float[] K, "poses": an Array of Stance.Told()'s, "nears": float[] (1 over metres, per photo), "read": an Array of
    /// Vector3[] N (m, on the head: how far off it reads each landmark there, both told together), "rms": what is left between the
    /// landmarks (m, on the head); for [toldTogether] over 0, "sure": float[] T x T, how surely the first T keys are then known, together (the
    /// inverse of their covariance) }.
    /// [loadDown] / [loadUp]: what a key loads the face by per unit of its weight squared, below 0 and above it (CreatorLimits), and
    /// [budget] the most they may come to together: the nearest face within it, not the nearest face shrunk to it afterwards. Empty: no such
    /// limit. [saysSure] and [says] (S x S, S): another reader's word on the first S keys, who looks at the pictures and not at their
    /// landmarks (Retold). Empty: nobody's.
    /// </summary>
    public Godot.Collections.Dictionary Fit(Vector3[] baseLandmarks, Vector3[] normals, float[] deltas, float[] lower, float[] upper,
        float[] prior, Godot.Collections.Array views, int rounds, int toldTogether, float[] loadDown, float[] loadUp, double budget,
        float[] saysSure, float[] says)
    {
        int k = prior.Length, all = k;
        var photos = new Photo[views.Count];
        for (int v = 0; v < photos.Length; v++)
        {
            photos[v] = PhotoOf((Godot.Collections.Dictionary)views[v], baseLandmarks.Length);
            photos[v].WaysAt = all;
            all += photos[v].WayCount;
        }
        var w = new double[all];
        foreach (Photo photo in photos)
        {
            photo.StanceAt = all;
            all += StanceUnknowns;
        }
        // (The keys alone have bounds and load the face.)
        float[] least = Widened(lower, all, float.MinValue), most = Widened(upper, all, float.MaxValue);
        var limits = new Limits(Widened(loadDown, all, 0.0f), Widened(loadUp, all, 0.0f), budget, all);
        double[,] a = null;
        double price = 0.0;  // what a unit of load costs, once the budget is full (SolveWithin)
        for (int round = 0; round < rounds; round++)
        {
            a = new double[all, all];
            var b = new double[all];
            Vector3[] head = Moved(baseLandmarks, deltas, w, 0, k);
            foreach (Photo photo in photos)
            {
                Vector3[] shows = Shown(photo, head, w);
                if (round == 0)
                    photo.Stance = StanceOf(shows, normals, photo.Counts, photo.Points, photo.Near);
                Gather(photo, shows, normals, deltas, k, w, a, b);
            }
            for (int j = 0; j < w.Length; j++)
                a[j, j] += j < k ? prior[j] : 1.0;
            for (int j = 0; j < says.Length; j++)
            {
                b[j] += says[j];
                for (int l = 0; l < says.Length; l++)
                    a[j, l] += saysSure[j * says.Length + l];
            }
            double[] found = SolveWithin(a, b, least, most, limits, round < rounds - 1 ? 2 : 8, ref price);
            Array.Copy(found, w, w.Length);
            foreach (Photo photo in photos)
                photo.Stance.Move(found, photo.StanceAt);
        }
        var out_ = new Godot.Collections.Dictionary { ["weights"] = Singles(w, 0, k) };
        var poses = new Godot.Collections.Array();
        var read = new Godot.Collections.Array();
        var nears = new float[photos.Length];
        Vector3[] fitted = Moved(baseLandmarks, deltas, w, 0, k);
        double left = 0.0, counted = 0.0;
        for (int v = 0; v < photos.Length; v++)
        {
            Photo photo = photos[v];
            poses.Add(photo.Stance.Told());
            nears[v] = (float)photo.Stance.Near;
            Vector3[] shows = Shown(photo, fitted, w);
            float[] seen = Visible(normals, photo.Counts, photo.Stance.Turn);
            var off = new Vector3[shows.Length];
            for (int i = 0; i < shows.Length; i++)
            {
                off[i] = shows[i] - fitted[i];
                Vector2 on = photo.Stance.Lay(photo.Stance.Before(shows[i]));
                double x = (on.X - photo.Points[i].X) / photo.Stance.Scale, y = (on.Y - photo.Points[i].Y) / photo.Stance.Scale;
                left += seen[i] * (x * x + y * y);
                counted += seen[i];
            }
            read.Add(off);
        }
        out_["poses"] = poses;
        out_["read"] = read;
        out_["nears"] = nears;
        out_["rms"] = Math.Sqrt(left / Math.Max(counted, 1e-12));
        if (toldTogether > 0)
            out_["sure"] = Sure(a, toldTogether, j => j < k && (w[j] <= lower[j] || w[j] >= upper[j]));
        return out_;
    }

    private static Photo PhotoOf(Godot.Collections.Dictionary view, int n)
    {
        float[] ways = view.ContainsKey("ways") ? (float[])view["ways"] : Array.Empty<float>();
        Vector3[] off = view.ContainsKey("off") ? (Vector3[])view["off"] : Array.Empty<Vector3>();
        return new Photo
        {
            Points = Observed((Vector3[])view["points"]), Counts = (float[])view["counts"], Ways = ways, WayCount = ways.Length / (3 * n),
            Off = off.Length == n ? off : null, Near = view.ContainsKey("near") ? (double)view["near"] : -1.0,
        };
    }

    private static float[] Widened(float[] values, int size, float with)
    {
        var wide = new float[size];
        int count = values == null ? 0 : Math.Min(values.Length, size);
        for (int j = 0; j < size; j++)
            wide[j] = j < count ? values[j] : with;
        return wide;
    }

    private static float[] Singles(double[] values, int from, int count)
    {
        var out_ = new float[count];
        for (int j = 0; j < count; j++)
            out_[j] = (float)values[from + j];
        return out_;
    }

    /// <summary>[points] moved by the [count] keys of [deltas] whose weights are [w]'s from [from] on.</summary>
    private static Vector3[] Moved(Vector3[] points, float[] deltas, double[] w, int from, int count)
    {
        int n = points.Length;
        var moved = new Vector3[n];
        for (int i = 0; i < n; i++)
        {
            double x = points[i].X, y = points[i].Y, z = points[i].Z;
            for (int j = 0; j < count; j++)
            {
                int at = (j * n + i) * 3;
                double weight = w[from + j];
                x += weight * deltas[at];
                y += weight * deltas[at + 1];
                z += weight * deltas[at + 2];
            }
            moved[i] = new Vector3((float)x, (float)y, (float)z);
        }
        return moved;
    }

    /// <summary>Where the reader has the landmarks of [head] on [photo]: the errors it makes on all, and those it makes there, on top.</summary>
    private static Vector3[] Shown(Photo photo, Vector3[] head, double[] w)
    {
        Vector3[] shows = Moved(head, photo.Ways, w, photo.WaysAt, photo.WayCount);
        for (int i = 0; photo.Off != null && i < shows.Length; i++)
            shows[i] += photo.Off[i];
        return shows;
    }

    /// <summary>
    /// Adds to the normal equations [a] x = [b] what [photo] says of the unknowns: the keys' weights, how much it has of each way the reader
    /// errs (both as they are, [w] being the last found), and a step of its stance. [shows]: its Shown() landmarks.
    /// </summary>
    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    private static void Gather(Photo photo, Vector3[] shows, Vector3[] normals, float[] deltas, int k, double[] w, double[,] a, double[] b)
    {
        int n = shows.Length, weights = k + photo.WayCount, count = weights + StanceUnknowns;
        Stance pose = photo.Stance;
        float[] seen = Visible(normals, photo.Counts, pose.Turn);
        Vector3 toX = pose.Turn.Row0, toY = pose.Turn.Row1, toZ = pose.Turn.Row2;
        double xx = toX.X, xy = toX.Y, xz = toX.Z, yx = toY.X, yy = toY.Y, yz = toY.Z, zx = toZ.X, zy = toZ.Y, zz = toZ.Z;
        // One row a landmark shown and an axis: what each unknown moves there, what is told there, and what it counts.
        var moved = new double[2 * n][];
        var told = new double[2 * n];
        var counts = new double[2 * n];
        var steps = new double[2, StanceUnknowns];
        int rows = 0;
        for (int i = 0; i < n; i++)
        {
            if (seen[i] <= 0.0f)
                continue;
            // On the photo, at the head's scale, about the head of the weights so far: what a move towards the camera enlarges.
            Vector3 q = pose.Before(shows[i]);
            double f = 1.0 / (1.0 - pose.Near * q.Z), bendX = q.X * f * f * pose.Near, bendY = q.Y * f * f * pose.Near;
            double toldX = (photo.Points[i].X - pose.At.X) / pose.Scale - q.X * f, toldY = (photo.Points[i].Y - pose.At.Y) / pose.Scale - q.Y * f;
            double[] across = moved[rows] = new double[count], up = moved[rows + 1] = new double[count];
            for (int j = 0; j < weights; j++)
            {
                float[] from = j < k ? deltas : photo.Ways;
                int at = ((j < k ? j : j - k) * n + i) * 3;
                double dx = from[at], dy = from[at + 1], dz = from[at + 2], nearer = zx * dx + zy * dy + zz * dz;
                double x = (xx * dx + xy * dy + xz * dz) * f + bendX * nearer, y = (yx * dx + yy * dy + yz * dz) * f + bendY * nearer;
                double now = w[j < k ? j : photo.WaysAt + j - k];
                across[j] = x;
                up[j] = y;
                toldX += now * x;
                toldY += now * y;
            }
            StanceRows(q, f, f * f * pose.Near, steps);
            for (int j = 0; j < StanceUnknowns; j++)
            {
                across[weights + j] = steps[0, j];
                up[weights + j] = steps[1, j];
            }
            told[rows] = toldX;
            told[rows + 1] = toldY;
            counts[rows] = counts[rows + 1] = seen[i];
            rows += 2;
        }
        // The unknowns against each other, two landmarks at a time: most of the time a face takes to fit.
        var together = new double[count][];
        for (int j = 0; j < count; j++)
            together[j] = new double[count];
        for (int r = 0; r < rows; r += 4)
        {
            double[] none = moved[r];
            bool last = r + 2 >= rows;
            Together(together, moved[r], moved[r + 1], last ? none : moved[r + 2], last ? none : moved[r + 3], counts[r], last ? 0.0 : counts[r + 2]);
        }
        int Place(int j) => j < k ? j : j < weights ? photo.WaysAt + j - k : photo.StanceAt + j - weights;
        for (int j = 0; j < count; j++)
        {
            int row = Place(j);
            for (int l = j; l < count; l++)
            {
                a[row, Place(l)] += together[j][l];
                if (l != j)
                    a[Place(l), row] += together[j][l];
            }
            double all = 0.0;
            for (int r = 0; r < rows; r++)
                all += counts[r] * told[r] * moved[r][j];
            b[row] += all;
        }
        HoldStance(a, b, photo.StanceAt, pose.Near, photo.Near < 0.0);
    }

    /// <summary>
    /// Adds to [sums], from its diagonal on, the products of the unknowns of four rows with each other: those of a landmark ([x], [y]), which
    /// count [first], and of another's ([z], [t]), which count [second].
    /// </summary>
    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    private static void Together(double[][] sums, double[] x, double[] y, double[] z, double[] t, double first, double second)
    {
        int count = x.Length, each = Several.Count;
        for (int j = 0; j < count; j++)
        {
            double[] sum = sums[j];
            double p = first * x[j], q = first * y[j], r = second * z[j], s = second * t[j];
            var (ps, qs, rs, ss) = (new Several(p), new Several(q), new Several(r), new Several(s));
            int l = j;
            for (; l <= count - each; l += each)
                (new Several(sum, l) + ps * new Several(x, l) + qs * new Several(y, l) + rs * new Several(z, l) + ss * new Several(t, l)).CopyTo(sum, l);
            for (; l < count; l++)
                sum[l] += p * x[l] + q * y[l] + r * z[l] + s * t[l];
        }
    }

    /// <summary>
    /// The sum of the products of the first [count] of [x] and of [y], as many at once as the processor takes. (Compiled at its best the first
    /// time: a photo is one fit, over before the runtime would have made it fast.)
    /// </summary>
    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    private static double Products(double[] x, double[] y, int count)
    {
        int each = Several.Count, i = 0;
        Several p = Several.Zero, q = Several.Zero, r = Several.Zero, s = Several.Zero;
        for (; i <= count - 4 * each; i += 4 * each)
        {
            p += new Several(x, i) * new Several(y, i);
            q += new Several(x, i + each) * new Several(y, i + each);
            r += new Several(x, i + 2 * each) * new Several(y, i + 2 * each);
            s += new Several(x, i + 3 * each) * new Several(y, i + 3 * each);
        }
        double sum = System.Numerics.Vector.Sum(p + q + r + s);
        for (; i < count; i++)
            sum += x[i] * y[i];
        return sum;
    }

    /// <summary>
    /// Of the unknowns of a stance from [at] on: its nearness held to what is usual where it is looked for ([free]), else to what it is; and the
    /// others kept solvable.
    /// </summary>
    private static void HoldStance(double[,] a, double[] b, int at, double near, bool free)
    {
        int last = at + StanceUnknowns - 1;
        if (free)
        {
            a[last, last] += 1.0 / (NearSpread * NearSpread);
            b[last] += (UsualNear - near) / (NearSpread * NearSpread);
        }
        else
        {
            for (int j = 0; j < b.Length; j++)
                a[last, j] = a[j, last] = 0.0;
            a[last, last] = 1.0;
            b[last] = 0.0;
        }
        for (int j = at; j <= last; j++)
            a[j, j] *= 1.0 + 1e-9;
    }

    /// <summary>
    /// How surely the first [count] unknowns of the normal equations [a] are known, together, whatever the others are (the inverse of their
    /// covariance: the others' share taken off), those [known] left out.
    /// </summary>
    private static float[] Sure(double[,] a, int count, Func<int, bool> known)
    {
        var others = new System.Collections.Generic.List<int>();
        for (int j = count; j < a.GetLength(0); j++)
            if (!known(j))
                others.Add(j);
        int m = others.Count;
        var held = new double[m, m];
        for (int x = 0; x < m; x++)
            for (int y = 0; y < m; y++)
                held[x, y] = a[others[x], others[y]];
        var none = new double?[m];
        var sure = new float[count * count];
        System.Threading.Tasks.Parallel.For(0, count, l =>
        {
            var column = new double[m];
            for (int x = 0; x < m; x++)
                column[x] = a[others[x], l];
            double[] solved = SolveFixed(held, column, none);
            for (int j = 0; j < count; j++)
            {
                double sum = a[j, l];
                for (int x = 0; x < m; x++)
                    sum -= a[j, others[x]] * solved[x];
                sure[j * count + l] = (float)sum;
            }
        });
        return sure;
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
    /// The S weights a reader means who [says] this of them (S numbers: [sure], S x S, how surely it tells them, together, times them).
    /// </summary>
    internal static float[] Meant(float[] says, float[] sure)
    {
        int count = says.Length;
        var surely = new double[count, count];
        for (int j = 0; j < count; j++)
            for (int l = 0; l < count; l++)
                surely[j, l] = sure[j * count + l];
        return Singles(SolveFixed(surely, Array.ConvertAll(says, one => (double)one), new double?[count]), 0, count);
    }

    /// <summary>
    /// What a reader says of a face's keys, as Fit takes its word: [told] (S weights) and [sure] (S x S: how surely, together, the inverse of
    /// its errors' covariance), in place of the first T keys what they move as they go together, [root]'s columns (T x T: Mixed), told from
    /// [usual] (T weights). Those past them (a photo's smiles) are told as they are, from none. Returns { "sure": S x S, "says": S, "sure"
    /// times what it says }.
    /// </summary>
    public Godot.Collections.Dictionary Retold(float[] told, float[] sure, float[] usual, float[] root)
    {
        int count = told.Length, mixed = usual.Length;
        var ways = new double[count, count];
        for (int j = 0; j < count; j++)
        {
            for (int c = 0; c < count; c++)
                ways[j, c] = j < mixed && c < mixed ? root[j * mixed + c] : j == c ? 1.0 : 0.0;
        }
        var half = new double[count, count];  // sure * ways
        var gap = new double[count];          // sure * (told - usual)
        for (int j = 0; j < count; j++)
        {
            for (int l = 0; l < count; l++)
            {
                double share = sure[j * count + l];
                gap[j] += share * (l < mixed ? told[l] - (double)usual[l] : told[l]);
                for (int c = 0; share != 0.0 && c < count; c++)
                    half[j, c] += share * ways[l, c];
            }
        }
        var surely = new float[count * count];
        var says = new float[count];
        for (int j = 0; j < count; j++)
        {
            double all = 0.0;
            for (int l = 0; l < count; l++)
                all += ways[l, j] * gap[l];
            says[j] = (float)all;
            for (int c = 0; c < count; c++)
            {
                double sum = 0.0;
                for (int l = 0; l < count; l++)
                    sum += ways[l, j] * half[l, c];
                surely[j * count + c] = (float)sum;
            }
        }
        return new Godot.Collections.Dictionary { ["sure"] = surely, ["says"] = says };
    }

    /// <summary>
    /// How well what a reader says of a face ([told], [sure]: Retold's) goes with each of several usual ones ([usuals]: per one its T weights,
    /// end to end), from which people differ by [root] (T x T): the logarithm of how likely it is from each, 0 for the likeliest. What it
    /// says past the first T keys (a photo's smiles) tells nothing of it.
    /// </summary>
    public float[] Kin(float[] told, float[] sure, float[] usuals, float[] root)
    {
        int count = told.Length, mixed = (int)Math.Round(Math.Sqrt(root.Length)), faces = usuals.Length / mixed;
        var surely = new double[count, count];
        for (int j = 0; j < count; j++)
        {
            for (int l = 0; l < count; l++)
                surely[j, l] = sure[j * count + l];
        }
        // How far from a usual face its word is as a rule: by its own errors, and as people are.
        var apart = new double[mixed, mixed];
        for (int l = 0; l < mixed; l++)
        {
            var one = new double[count];
            one[l] = 1.0;
            double[] errors = SolveFixed(surely, one, new double?[count]);
            for (int j = 0; j < mixed; j++)
            {
                apart[j, l] = errors[j];
                for (int c = 0; c < mixed; c++)
                    apart[j, l] += (double)root[j * mixed + c] * root[l * mixed + c];
            }
        }
        var likely = new double[faces];
        double most = double.NegativeInfinity;
        for (int g = 0; g < faces; g++)
        {
            var gap = new double[mixed];
            for (int j = 0; j < mixed; j++)
                gap[j] = told[j] - (double)usuals[g * mixed + j];
            double[] weighed = SolveFixed(apart, gap, new double?[mixed]);
            for (int j = 0; j < mixed; j++)
                likely[g] -= 0.5 * gap[j] * weighed[j];
            most = Math.Max(most, likely[g]);
        }
        for (int g = 0; g < faces; g++)
            likely[g] -= most;
        return Singles(likely, 0, faces);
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
        Settle(ref stance, head, normals, weights, obs, near < 0.0);
        return stance;
    }

    /// <summary>
    /// Gauss-Newton's steps of a stance on the landmarks' x and y: its turn, place and size and, where [free], from how near it was taken.
    /// </summary>
    private static void Settle(ref Stance stance, Vector3[] head, Vector3[] normals, float[] weights, Vector3[] obs, bool free)
    {
        var rows = new double[2, StanceUnknowns];
        for (int step = 0; step < StanceSteps; step++)
        {
            float[] shown = Visible(normals, weights, stance.Turn);
            var a = new double[StanceUnknowns, StanceUnknowns];
            var b = new double[StanceUnknowns];
            for (int i = 0; i < head.Length; i++)
            {
                double w = shown[i];
                if (w <= 0.0)
                    continue;
                Vector3 q = stance.Before(head[i]);
                double f = 1.0 / (1.0 - stance.Near * q.Z);
                double offX = (obs[i].X - stance.At.X) / stance.Scale - q.X * f, offY = (obs[i].Y - stance.At.Y) / stance.Scale - q.Y * f;
                StanceRows(q, f, f * f * stance.Near, rows);
                for (int j = 0; j < StanceUnknowns; j++)
                {
                    b[j] += w * (rows[0, j] * offX + rows[1, j] * offY);
                    for (int l = 0; l < StanceUnknowns; l++)
                        a[j, l] += w * (rows[0, j] * rows[0, l] + rows[1, j] * rows[1, l]);
                }
            }
            HoldStance(a, b, 0, stance.Near, free);
            stance.Move(SolveFixed(a, b, new double?[StanceUnknowns]), 0);
        }
    }

    /// <summary>
    /// How a point [q] before the camera moves on the photo (m, at the head's scale; rows: x and y) with each unknown of the stance, enlarged [f]
    /// times there and by [bend] more a metre nearer.
    /// </summary>
    private static void StanceRows(Vector3 q, double f, double bend, double[,] rows)
    {
        for (int axis = 0; axis < 2; axis++)
        {
            double at = axis == 0 ? q.X : q.Y;
            // Turned a little about x, y, z: q moves by the axis crossed with it.
            rows[axis, 0] = (axis == 0 ? 0.0 : -q.Z * f) + at * bend * q.Y;
            rows[axis, 1] = (axis == 0 ? q.Z * f : 0.0) - at * bend * q.X;
            rows[axis, 2] = axis == 0 ? -q.Y * f : q.X * f;
            rows[axis, 3] = axis == 0 ? 1.0 : 0.0;
            rows[axis, 4] = axis == 0 ? 0.0 : 1.0;
            rows[axis, 5] = at * f;
            rows[axis, 6] = at * f * f * q.Z;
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

    // --- the unknowns, each within its bounds and the face within its budget ------------------------------

    /// <summary>
    /// What a face's weights load it by (Fit's loadDown and loadUp) and the most they may come to; no limit without a budget,
    /// or without a load for each of the [keys].
    /// </summary>
    private readonly struct Limits
    {
        private readonly float[] _down, _up;
        private readonly double _budget;
        private readonly bool _any;

        public Limits(float[] down, float[] up, double budget, int keys)
        {
            _down = down;
            _up = up;
            _budget = budget;
            _any = budget > 0.0 && down != null && up != null && down.Length >= keys && up.Length >= keys;
        }

        /// <summary>What key [j] at weight [w] loads the face by, per unit of it squared.</summary>
        public double Of(int j, double w) => w < 0.0 ? _down[j] : _up[j];

        /// <summary>Whether [w] loads the face more than it may be.</summary>
        public bool Past(double[] w)
        {
            if (!_any)
                return false;
            double sum = 0.0;
            for (int j = 0; j < w.Length; j++)
                sum += Of(j, w[j]) * w[j] * w[j];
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
        double[] side = w;
        double[] At(double at)
        {
            for (int j = 0; j < k; j++)
                ata[j, j] = held[j] + at * limits.Of(j, side[j]);
            double[] found = SolveBounded(ata, atb, lower, upper);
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

    /// <summary>
    /// Bounds: solve, hold the keys past theirs at the bound, solve the others again, until none is past its own (each pass holds one more).
    /// Left after four passes, an expression came out at -0.0002: below the 0 it starts from, no bounds for the next fit, and no character
    /// (2 photos of 680).
    /// </summary>
    private static double[] SolveBounded(double[,] ata, double[] atb, float[] lower, float[] upper)
    {
        int k = atb.Length;
        var fixedAt = new double?[k];
        double[] w = new double[k];
        for (int pass = 0; pass <= k; pass++)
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
    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    private static double[] SolveFixed(double[,] ata, double[] atb, double?[] fixedAt)
    {
        int k = atb.Length;
        var free = new System.Collections.Generic.List<int>();
        for (int j = 0; j < k; j++)
            if (fixedAt[j] == null)
                free.Add(j);
        int m = free.Count;
        var a = new double[m][];  // (its rows, up to the diagonal)
        var left = new double[m];
        for (int x = 0; x < m; x++)
        {
            int j = free[x];
            left[x] = atb[j];
            for (int l = 0; l < k; l++)
                if (fixedAt[l] != null)
                    left[x] -= ata[j, l] * fixedAt[l].Value;
            a[x] = new double[x + 1];
            for (int y = 0; y <= x; y++)
                a[x][y] = ata[j, free[y]];
        }
        // Cholesky: a = L L^T.
        for (int x = 0; x < m; x++)
        {
            double[] row = a[x];
            for (int y = 0; y <= x; y++)
            {
                double sum = row[y] - Products(row, a[y], y);
                row[y] = x == y ? Math.Sqrt(Math.Max(sum, 1e-18)) : sum / a[y][y];
            }
            left[x] = (left[x] - Products(row, left, x)) / row[x];
        }
        for (int x = m - 1; x >= 0; x--)
        {
            left[x] /= a[x][x];
            for (int z = 0; z < x; z++)
                left[z] -= a[x][z] * left[x];
        }
        var w = new double[k];
        for (int j = 0; j < k; j++)
            w[j] = fixedAt[j] ?? 0.0;
        for (int x = 0; x < m; x++)
            w[free[x]] = left[x];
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
