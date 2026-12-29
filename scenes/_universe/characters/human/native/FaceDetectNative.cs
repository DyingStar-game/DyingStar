using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Godot;
using Microsoft.ML.OnnxRuntime;
using Microsoft.ML.OnnxRuntime.Tensors;

/// <summary>
/// A face on a photo, as MediaPipe's face landmarker finds it, in the game: the face detector (BlazeFace short range,
/// 128 x 128), then the face mesh (478 landmarks with the irises, 256 x 256) on a square crop turned upright by the
/// eyes, and the multiclass selfie segmenter (hair, face skin...). Those ONNX models are MediaPipe's
/// (tools/character/face_survey/export_onnx.py); the pre- and post-processing follow MediaPipe's graphs and OpenCV's
/// pixel conventions, so the landmarks land within ~0.5 px of MediaPipe's (tools: scratchpad parity check). A fourth one,
/// ours (tools/character/face_survey/look_train.py), tells who the face is -- sex, age, origins (PhotoTraits) -- and what settings of
/// ours would draw their hair, their beard and their colours (PhotoLook); a fifth (shape_train.py) what shape it has (PhotoShape); a sixth
/// (lines_read.py) how deep its lines are, and its chin's dimple (PhotoLines).
/// Client only: the dedicated server never loads it. Runs on the CPU (ONNX Runtime), well under a second a photo.
/// </summary>
public partial class FaceDetectNative : RefCounted
{
    private const int DetectorSize = 128;
    private const int MeshSize = 256;
    private const int SegmenterSize = 256;
    private const int TraitsSize = 176;
    /// <summary>The upright pictures lines_read.py's network takes: the face, then the chin (width and height, pixels a millimetre, how far down
    /// what each is laid by is: the eyes' middle, the chin's).</summary>
    private const int FaceWide = 480, FaceHigh = 608, ChinWide = 160, ChinHigh = 144;
    private const double FacePerMm = 3.2, ChinPerMm = 4.0, EyesDown = 0.37, ChinDown = 0.45;
    // The pair of eyes its make-up is read on (tools/character/face_survey/makeup_read.py: 192 pixels between the pupils, 27 mm over them).
    private const int EyesWide = 384, EyesHigh = 132;
    private const double EyesPerMm = 192.0 / PupilsMm, EyesAt = 27.0 / 44.0;
    /// <summary>How far apart people's pupils are, mm: what a photo's millimetres are told by.</summary>
    private const double PupilsMm = 63.0;
    private const float MinScore = 0.5f;
    private const float NmsOverlap = 0.3f;
    private const float RoiScale = 1.5f;
    /// <summary>Segmenter classes (selfie_multiclass_256x256).</summary>
    public const int ClassBackground = 0, ClassHair = 1, ClassBodySkin = 2, ClassFaceSkin = 3, ClassClothes = 4, ClassOthers = 5;

    private InferenceSession _detector;
    private InferenceSession _mesh;
    private InferenceSession _segmenter;
    /// <summary>Our own three, which weigh more than those and are wanted once a photo is chosen only: opened on a thread (OpenOthers), the
    /// player's window opens meanwhile.</summary>
    private Lazy<InferenceSession> _traits, _shape, _lines;
    private volatile bool _broken;  // one of them did not open
    private float[] _anchors = Array.Empty<float>();

    /// <summary>Loads the models from a res:// folder (read as bytes: works from a packed export too).</summary>
    public bool Load(string folder)
    {
        try
        {
            var options = new SessionOptions { InterOpNumThreads = 1, IntraOpNumThreads = Math.Max(1, System.Environment.ProcessorCount / 2) };
            InferenceSession Open(string name) => new(FileAccess.GetFileAsBytes($"{folder}/{name}.onnx"), options);
            Lazy<InferenceSession> Later(string name) =>
                FileAccess.FileExists($"{folder}/{name}.onnx") ? new(() => Open(name)) : throw new System.IO.FileNotFoundException(name);
            _detector = Open("face_detector");
            _mesh = Open("face_landmarks");
            _segmenter = Open("selfie_multiclass");
            _traits = Later("face_traits");
            _shape = Later("face_shape");
            _lines = Later("face_lines");
            _anchors = Anchors();
            return true;
        }
        catch (Exception e)
        {
            GD.PushWarning($"FaceDetectNative: models not loaded ({e.Message})");
            return false;
        }
    }

    /// <summary>Opens our own networks, which Load only looks for, or waits for whoever is opening them. Whether all of them are there.</summary>
    public bool OpenOthers()
    {
        foreach (Lazy<InferenceSession> one in new[] { _traits, _lines, _shape })
            Opened(one);
        return IsLoaded();
    }

    /// <summary>Gives back what the networks hold, some 200 MB: this one is of no more use. None of them may be running or opening.</summary>
    public void Close()
    {
        foreach (InferenceSession one in new[] { _detector, _mesh, _segmenter })
            one?.Dispose();
        foreach (Lazy<InferenceSession> one in new[] { _traits, _shape, _lines })
            if (one is { IsValueCreated: true })
                one.Value.Dispose();
        _detector = _mesh = _segmenter = null;
        _traits = _shape = _lines = null;
    }

    /// <summary>[later]'s network, waited for when it is not open yet; null when it does not open.</summary>
    private InferenceSession Opened(Lazy<InferenceSession> later)
    {
        try
        {
            return later?.Value;
        }
        catch (Exception e)
        {
            _broken = true;
            GD.PushWarning($"FaceDetectNative: a model does not open ({e.Message})");
            return null;
        }
    }

    /// <summary>Whether its networks are there, as far as is known: those of OpenOthers until one was seen not to open.</summary>
    public bool IsLoaded() => !_broken && _detector != null && _mesh != null && _segmenter != null && _traits != null && _shape != null
        && _lines != null;

    // --- images as float RGB ---------------------------------------------------------------------------

    private sealed class Rgb
    {
        public int W, H;
        public float[] Data;  // W * H * 3, 0..255

        public static Rgb From(Image image)
        {
            using Image copy = (Image)image.Duplicate();
            if (copy.IsCompressed())
                copy.Decompress();
            copy.Convert(Image.Format.Rgb8);
            byte[] bytes = copy.GetData();
            var rgb = new Rgb { W = copy.GetWidth(), H = copy.GetHeight(), Data = new float[bytes.Length] };
            for (int i = 0; i < bytes.Length; i++)
                rgb.Data[i] = bytes[i];
            return rgb;
        }

        /// <summary>Bilinear sample at pixel coordinates (OpenCV's: pixel centres at integers), 0 outside.</summary>
        public void Sample(double x, double y, float[] into, int at)
        {
            int x0 = (int)Math.Floor(x), y0 = (int)Math.Floor(y);
            double fx = x - x0, fy = y - y0;
            for (int c = 0; c < 3; c++)
            {
                double v00 = Get(x0, y0, c), v10 = Get(x0 + 1, y0, c), v01 = Get(x0, y0 + 1, c), v11 = Get(x0 + 1, y0 + 1, c);
                into[at + c] = (float)((v00 * (1 - fx) + v10 * fx) * (1 - fy) + (v01 * (1 - fx) + v11 * fx) * fy);
            }
        }

        /// <summary>As cv2.resize's linear filter: clamped at the border.</summary>
        public void SampleClamped(double x, double y, float[] into, int at)
        {
            x = Math.Clamp(x, 0.0, W - 1.0);
            y = Math.Clamp(y, 0.0, H - 1.0);
            Sample(x, y, into, at);
        }

        /// <summary>Mean luminance (0..255) of the pixels in [x0, x1) x [y0, y1), 0 when none.</summary>
        public double MeanLuminance(double x0, double y0, double x1, double y1)
        {
            int ax = Math.Max(0, (int)x0), ay = Math.Max(0, (int)y0), bx = Math.Min(W, (int)x1), by = Math.Min(H, (int)y1);
            double sum = 0.0;
            long n = 0;
            for (int y = ay; y < by; y++)
                for (int x = ax; x < bx; x++)
                {
                    int i = (y * W + x) * 3;
                    sum += 0.2126 * Data[i] + 0.7152 * Data[i + 1] + 0.0722 * Data[i + 2];
                    n++;
                }
            return n > 0 ? sum / n : 0.0;
        }

        private double Get(int x, int y, int c)
        {
            if (x < 0 || y < 0 || x >= W || y >= H)
                return 0.0;
            return Data[(y * W + x) * 3 + c];
        }
    }

    // --- the face detector -------------------------------------------------------------------------------

    /// <summary>SSD anchors of BlazeFace short range: strides 8, 16, 16, 16 -> 16x16x2 + 8x8x6 = 896 (centres).</summary>
    private static float[] Anchors()
    {
        var anchors = new List<float>();
        int[] strides = { 8, 16, 16, 16 };
        int i = 0;
        while (i < strides.Length)
        {
            int stride = strides[i];
            int perCell = 0;
            while (i < strides.Length && strides[i] == stride)
            {
                perCell += 2;
                i++;
            }
            int grid = DetectorSize / stride;
            for (int y = 0; y < grid; y++)
                for (int x = 0; x < grid; x++)
                    for (int k = 0; k < perCell; k++)
                    {
                        anchors.Add((x + 0.5f) / grid);
                        anchors.Add((y + 0.5f) / grid);
                    }
        }
        return anchors.ToArray();
    }

    private sealed class Detection
    {
        public double X0, Y0, X1, Y1;  // image pixels
        public double[] Keypoints = new double[12];
        public double Score;
        public int Faces;  // how many distinct faces scored over MinScore (the photo should hold one)
    }

    private Detection Detect(Rgb rgb)
    {
        // Letterboxed into 128 x 128, values in -1..1 (cv2.resize, linear, then a black frame).
        double scale = (double)DetectorSize / Math.Max(rgb.W, rgb.H);
        int nw = (int)Math.Round(rgb.W * scale), nh = (int)Math.Round(rgb.H * scale);
        int px = (DetectorSize - nw) / 2, py = (DetectorSize - nh) / 2;
        var input = new float[DetectorSize * DetectorSize * 3];
        for (int i = 0; i < input.Length; i++)
            input[i] = -1.0f;
        var px3 = new float[3];
        double sx = (double)rgb.W / nw, sy = (double)rgb.H / nh;
        for (int y = 0; y < nh; y++)
            for (int x = 0; x < nw; x++)
            {
                rgb.SampleClamped((x + 0.5) * sx - 0.5, (y + 0.5) * sy - 0.5, px3, 0);
                int at = ((y + py) * DetectorSize + (x + px)) * 3;
                for (int c = 0; c < 3; c++)
                    input[at + c] = px3[c] / 127.5f - 1.0f;
            }
        var tensor = new DenseTensor<float>(input, new[] { 1, DetectorSize, DetectorSize, 3 });
        using var results = _detector.Run(new[] { NamedOnnxValue.CreateFromTensor(_detector.InputMetadata.Keys.First(), tensor) });
        float[] reg = results.First(r => r.Name.StartsWith("regressors")).AsEnumerable<float>().ToArray();
        float[] cls = results.First(r => r.Name.StartsWith("classificators")).AsEnumerable<float>().ToArray();
        int n = cls.Length;
        var score = new double[n];
        int best = 0;
        for (int i = 0; i < n; i++)
        {
            score[i] = 1.0 / (1.0 + Math.Exp(-Math.Clamp(cls[i], -100.0f, 100.0f)));
            if (score[i] > score[best])
                best = i;
        }
        if (score[best] < MinScore)
            return null;
        double[] Box(int i, double[] kp)
        {
            double ax = _anchors[i * 2], ay = _anchors[i * 2 + 1];
            double cx = reg[i * 16] / 128.0 + ax, cy = reg[i * 16 + 1] / 128.0 + ay;
            double w = reg[i * 16 + 2] / 128.0, h = reg[i * 16 + 3] / 128.0;
            for (int k = 0; k < 6; k++)
            {
                kp[k * 2] = reg[i * 16 + 4 + k * 2] / 128.0 + ax;
                kp[k * 2 + 1] = reg[i * 16 + 5 + k * 2] / 128.0 + ay;
            }
            return new[] { cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2 };
        }
        var kpBest = new double[12];
        double[] b0 = Box(best, kpBest);
        var accBox = new double[4];
        var accKp = new double[12];
        double accW = 0.0;
        var kp = new double[12];
        for (int i = 0; i < n; i++)
        {
            if (score[i] <= MinScore)
                continue;
            double[] b = Box(i, kp);
            double ix = Math.Max(0, Math.Min(b[2], b0[2]) - Math.Max(b[0], b0[0])) * Math.Max(0, Math.Min(b[3], b0[3]) - Math.Max(b[1], b0[1]));
            double union = (b[2] - b[0]) * (b[3] - b[1]) + (b0[2] - b0[0]) * (b0[3] - b0[1]) - ix;
            if (ix / union <= NmsOverlap)
                continue;
            for (int k = 0; k < 4; k++)
                accBox[k] += b[k] * score[i];
            for (int k = 0; k < 12; k++)
                accKp[k] += kp[k] * score[i];
            accW += score[i];
        }
        // Distinct faces: anchors over the threshold, best first, each not overlapping a kept one.
        var order = Enumerable.Range(0, n).Where(i => score[i] > MinScore).OrderByDescending(i => score[i]).ToList();
        var kept = new System.Collections.Generic.List<double[]>();
        foreach (int i in order)
        {
            double[] b = Box(i, kp);
            bool overlaps = kept.Any(k =>
            {
                double ix = Math.Max(0, Math.Min(b[2], k[2]) - Math.Max(b[0], k[0])) * Math.Max(0, Math.Min(b[3], k[3]) - Math.Max(b[1], k[1]));
                return ix / ((b[2] - b[0]) * (b[3] - b[1]) + (k[2] - k[0]) * (k[3] - k[1]) - ix) > NmsOverlap;
            });
            if (!overlaps)
                kept.Add(b);
        }
        double ToX(double u) => (u * DetectorSize - px) / scale;
        double ToY(double v) => (v * DetectorSize - py) / scale;
        var d = new Detection
        {
            X0 = ToX(accBox[0] / accW), Y0 = ToY(accBox[1] / accW), X1 = ToX(accBox[2] / accW), Y1 = ToY(accBox[3] / accW), Score = score[best],
            Faces = kept.Count,
        };
        for (int k = 0; k < 6; k++)
        {
            d.Keypoints[k * 2] = ToX(accKp[k * 2] / accW);
            d.Keypoints[k * 2 + 1] = ToY(accKp[k * 2 + 1] / accW);
        }
        return d;
    }

    // --- the face mesh ---------------------------------------------------------------------------------

    // Each landmark's on the other side of the face, itself on the middle line (worked out on 184 photos' mean face).
    private static readonly short[] Mirrored =
    {
        0, 1, 2, 248, 4, 5, 6, 249, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 250, 251, 252, 253, 254, 255, 256, 257, 258, 259,
        260, 261, 262, 263, 264, 265, 266, 267, 268, 269, 270, 271, 272, 273, 274, 275, 276, 277, 278, 279, 280, 281, 282, 283, 284,
        285, 286, 287, 288, 289, 290, 291, 292, 293, 294, 295, 296, 297, 298, 299, 300, 301, 302, 303, 304, 305, 306, 307, 308, 309,
        310, 311, 312, 313, 314, 315, 316, 317, 318, 319, 320, 321, 322, 323, 94, 324, 325, 326, 327, 328, 329, 330, 331, 332, 333,
        334, 335, 336, 337, 338, 339, 340, 341, 342, 343, 344, 345, 346, 347, 348, 349, 350, 351, 352, 353, 354, 355, 356, 357, 358,
        359, 360, 361, 362, 363, 364, 365, 366, 367, 368, 369, 370, 371, 372, 373, 374, 375, 376, 377, 378, 379, 151, 152, 380, 381,
        382, 383, 384, 385, 386, 387, 388, 389, 390, 164, 391, 392, 393, 168, 394, 395, 396, 397, 398, 399, 175, 400, 401, 402, 403,
        404, 405, 406, 407, 408, 409, 410, 411, 412, 413, 414, 415, 416, 417, 418, 195, 419, 197, 420, 199, 200, 421, 422, 423, 424,
        425, 426, 427, 428, 429, 430, 431, 432, 433, 434, 435, 436, 437, 438, 439, 440, 441, 442, 443, 444, 445, 446, 447, 448, 449,
        450, 451, 452, 453, 454, 455, 456, 457, 458, 459, 460, 461, 462, 463, 464, 465, 466, 467, 3, 7, 20, 21, 22, 23, 24, 25, 26,
        27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57,
        58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88,
        89, 90, 91, 92, 93, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116,
        117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141,
        142, 143, 144, 145, 146, 147, 148, 149, 150, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 165, 166, 167, 169, 170,
        171, 172, 173, 174, 176, 177, 178, 179, 180, 181, 182, 183, 184, 185, 186, 187, 188, 189, 190, 191, 192, 193, 194, 196, 198,
        201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223, 224, 225,
        226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239, 240, 241, 242, 243, 244, 245, 246, 247, 473, 476, 475,
        474, 477, 468, 471, 470, 469, 472,
    };

    private Vector3[] Mesh(Rgb rgb, Detection d) => Mesh(rgb, d, 0.0, 1.0, 0.0, 0.0, false);

    /// <summary>
    /// The landmarks read on a square about the face, 1.5 times its box, turned so that the eyes (keypoints 0 and 1) are level -- then by
    /// [turn] (radians), its size times [scale], moved by [dx], [dy] (shares of it), and [mirror]ed.
    /// </summary>
    private Vector3[] Mesh(Rgb rgb, Detection d, double turn, double scale, double dx, double dy, bool mirror)
    {
        double angle = -Math.Atan2(-(d.Keypoints[3] - d.Keypoints[1]), d.Keypoints[2] - d.Keypoints[0]);
        angle -= 2 * Math.PI * Math.Floor((angle + Math.PI) / (2 * Math.PI));
        angle += turn;
        double size = Math.Max(d.X1 - d.X0, d.Y1 - d.Y0) * RoiScale;
        double cx = (d.X0 + d.X1) / 2 + dx * size, cy = (d.Y0 + d.Y1) / 2 + dy * size;
        size *= scale;
        double c = Math.Cos(angle), s = Math.Sin(angle), half = size / 2;
        // crop pixel (u, v) -> image: corner (-half, -half) at (0, 0), axes turned by the angle, size / 256 a pixel
        double k = size / MeshSize;
        double ox = cx + (-half) * c - (-half) * s, oy = cy + (-half) * s + (-half) * c;
        double ux = c * k, uy = s * k, vx = -s * k, vy = c * k;
        if (mirror)
        {
            ox += (MeshSize - 1) * ux;
            oy += (MeshSize - 1) * uy;
            ux = -ux;
            uy = -uy;
        }
        var input = new float[MeshSize * MeshSize * 3];
        for (int v = 0; v < MeshSize; v++)
            for (int u = 0; u < MeshSize; u++)
            {
                int at = (v * MeshSize + u) * 3;
                rgb.Sample(ox + u * ux + v * vx, oy + u * uy + v * vy, input, at);
                for (int ch = 0; ch < 3; ch++)
                    input[at + ch] /= 255.0f;
            }
        var tensor = new DenseTensor<float>(input, new[] { 1, MeshSize, MeshSize, 3 });
        using var results = _mesh.Run(new[] { NamedOnnxValue.CreateFromTensor(_mesh.InputMetadata.Keys.First(), tensor) });
        float[] raw = results.Select(r => r.AsEnumerable<float>().ToArray()).First(a => a.Length == 478 * 3);
        var points = new Vector3[478];
        for (int i = 0; i < 478; i++)
        {
            double u = raw[i * 3], v = raw[i * 3 + 1];
            points[mirror ? Mirrored[i] : i] = new Vector3((float)(ox + u * ux + v * vx), (float)(oy + u * uy + v * vy), (float)(raw[i * 3 + 2] * k));
        }
        return points;
    }

    // How many readings Steady means, and how far they go about the first: the turn (radians), the size and the shift (shares of the square's).
    private const int SteadyReadings = 12;
    private const double SteadyTurn = 0.1, SteadyScale = 0.08, SteadyShift = 0.03;

    /// <summary>
    /// The landmarks, the mean of SteadyReadings readings on squares a little turned, sized and moved, every second one mirrored. One reading
    /// moves by 0.28 mm of a face for a square a pixel aside, more on one side of the face than on the other, and what it moves by is
    /// taken for the face's shape; the mean moves by 0.12 (2026-12-25: 0.17 with 4 readings, 0.14 with 8, 0.11 with 20), for 40 ms more.
    /// </summary>
    private Vector3[] Steady(Rgb rgb, Detection d)
    {
        var readings = new Vector3[SteadyReadings][];
        // (Steps that fill the range evenly however many there are, the first in its middle.)
        static double Spread(int t, double step) => 2.0 * (0.5 + t * step - Math.Floor(0.5 + t * step)) - 1.0;
        Parallel.For(0, readings.Length, t => readings[t] = Mesh(rgb, d, SteadyTurn * Spread(t, 0.8566748838), 1.0 + SteadyScale * Spread(t, 0.7338918566),
            SteadyShift * Spread(t, 0.6287067210), SteadyShift * Spread(t, 0.5385972572), t % 2 == 1));
        var mean = new Vector3[478];
        foreach (Vector3[] reading in readings)
            for (int i = 0; i < mean.Length; i++)
                mean[i] += reading[i] / readings.Length;
        return mean;
    }

    // --- the segmenter ----------------------------------------------------------------------------------

    // A face darker than this (mean luminance of its box's middle, 0..255) is brightened up to it for the segmenter,
    // at most by MaxSegmentGain: on a dim photo it loses the skin (a dark profile: no face skin at all, x2.5 finds it).
    private const double SegmentFaceLuminance = 100.0;
    private const double MaxSegmentGain = 4.0;

    /// <summary>Per pixel of the photo, its class (ClassHair, ClassFaceSkin...), as an L8 image of the photo's size.</summary>
    private Image Segment(Rgb rgb, Detection d)
    {
        var input = new float[SegmenterSize * SegmenterSize * 3];
        double sx = (double)rgb.W / SegmenterSize, sy = (double)rgb.H / SegmenterSize;
        double gain = 1.0 / 255.0;
        double luminance = rgb.MeanLuminance(0.75 * d.X0 + 0.25 * d.X1, 0.75 * d.Y0 + 0.25 * d.Y1, 0.25 * d.X0 + 0.75 * d.X1, 0.25 * d.Y0 + 0.75 * d.Y1);
        if (luminance > 0.0 && luminance < SegmentFaceLuminance)
            gain *= Math.Min(SegmentFaceLuminance / luminance, MaxSegmentGain);
        for (int y = 0; y < SegmenterSize; y++)
            for (int x = 0; x < SegmenterSize; x++)
            {
                int at = (y * SegmenterSize + x) * 3;
                rgb.SampleClamped((x + 0.5) * sx - 0.5, (y + 0.5) * sy - 0.5, input, at);
                for (int ch = 0; ch < 3; ch++)
                    input[at + ch] = (float)Math.Min(input[at + ch] * gain, 1.0);
            }
        var tensor = new DenseTensor<float>(input, new[] { 1, SegmenterSize, SegmenterSize, 3 });
        using var results = _segmenter.Run(new[] { NamedOnnxValue.CreateFromTensor(_segmenter.InputMetadata.Keys.First(), tensor) });
        float[] probs = results.First().AsEnumerable<float>().ToArray();  // 256 x 256 x 6
        var mask = new byte[rgb.W * rgb.H];
        double gx = (double)SegmenterSize / rgb.W, gy = (double)SegmenterSize / rgb.H;
        var p = new double[6];
        for (int y = 0; y < rgb.H; y++)
            for (int x = 0; x < rgb.W; x++)
            {
                double fx = Math.Clamp((x + 0.5) * gx - 0.5, 0.0, SegmenterSize - 1.0), fy = Math.Clamp((y + 0.5) * gy - 0.5, 0.0, SegmenterSize - 1.0);
                int x0 = (int)fx, y0 = (int)fy, x1 = Math.Min(x0 + 1, SegmenterSize - 1), y1 = Math.Min(y0 + 1, SegmenterSize - 1);
                double ax = fx - x0, ay = fy - y0;
                int best = 0;
                for (int ch = 0; ch < 6; ch++)
                {
                    p[ch] = (probs[(y0 * SegmenterSize + x0) * 6 + ch] * (1 - ax) + probs[(y0 * SegmenterSize + x1) * 6 + ch] * ax) * (1 - ay)
                        + (probs[(y1 * SegmenterSize + x0) * 6 + ch] * (1 - ax) + probs[(y1 * SegmenterSize + x1) * 6 + ch] * ax) * ay;
                    if (p[ch] > p[best])
                        best = ch;
                }
                mask[y * rgb.W + x] = (byte)best;
            }
        return Image.CreateFromData(rgb.W, rgb.H, false, Image.Format.L8, mask);
    }

    // --- who it is -------------------------------------------------------------------------------------------

    // The landmarks the face is framed by: the irises' centres and the mouth's corners.
    private const int IrisL = 468, IrisR = 473, MouthL = 61, MouthR = 291;
    // The square the shape's network is given: Framed's wide, tall and down (shape_crops.py has the same).
    private const double ShapeWide = 1.5, ShapeTall = 1.35, ShapeDown = 0.35;
    // Those of the chin, whose middle its dimple is looked for about (tools/character/face_survey/cleft_measure.py).
    private static readonly int[] ChinMarks = { 199, 200, 175 };

    /// <summary>
    /// What the traits' network gives for the face of landmarks [points] (Detect's) on [image], as it comes (PhotoTraits and PhotoLook have
    /// its order), then what it gives for its mirror image; empty without a face. The face is framed as the photos it learnt on (FFHQ's
    /// own framing, look_crops.py): four times as wide as the eyes are apart.
    /// </summary>
    public float[] Traits(Image image, Vector3[] points)
    {
        float[] faces = Framed(image, points, TraitsSize, 2.0, 1.8, 0.1);
        InferenceSession traits = Opened(_traits);
        return faces.Length == 0 || traits == null ? Array.Empty<float>() : Read(traits, faces, TraitsSize)[0];
    }

    /// <summary>
    /// What the shape's network gives for the same face, from its picture and from its mirror image, together: "ways", the weight of each of
    /// the ways real heads differ, then of each smile (PhotoShape has their order), and "sure", how surely it tells them, together (the
    /// inverse of their errors' covariance). Empty without a face. Framed closer than for Traits: shape_crops.py; as large as the network
    /// was taught. It is given where the landmarks lie on that picture, to look there, and to tell how far the head is turned.
    /// </summary>
    public Godot.Collections.Dictionary Shape(Image image, Vector3[] points)
    {
        InferenceSession shape = Opened(_shape);
        if (shape == null)
            return new Godot.Collections.Dictionary();
        int side = shape.InputMetadata["face"].Dimensions[2];
        float[] faces = Framed(image, points, side, ShapeWide, ShapeTall, ShapeDown);
        if (faces.Length == 0)
            return new Godot.Collections.Dictionary();
        float[] places = Placed(points, SquareOf(points, ShapeWide, ShapeTall, ShapeDown));
        using var results = shape.Run(new[]
        {
            NamedOnnxValue.CreateFromTensor("face", new DenseTensor<float>(faces, new[] { 2, 3, side, side })),
            NamedOnnxValue.CreateFromTensor("points", new DenseTensor<float>(places, new[] { 2, points.Length, 2 })),
        });
        Dictionary<string, float[]> told = results.ToDictionary(one => one.Name, one => one.AsEnumerable<float>().ToArray());
        return new Godot.Collections.Dictionary { ["ways"] = FaceFitNative.Meant(told["says"], told["sure"]), ["sure"] = told["sure"] };
    }

    /// <summary>
    /// What the lines' network gives for the same face (PhotoLines has its order): "lines", how deep those of each zone are and how surely
    /// it tells, then its mirror image's, end to end; "chin_told", of the chin's dimple, both ways too; "eyes_told", of the eyes' make-up
    /// (PhotoMakeup has the order of these). Empty without a face.
    /// </summary>
    public Godot.Collections.Dictionary Lines(Image image, Vector3[] points)
    {
        InferenceSession lines = Opened(_lines);
        if (lines == null || image == null || image.IsEmpty() || points == null || points.Length <= IrisR)
            return new Godot.Collections.Dictionary();
        Rgb rgb = Rgb.From(image);
        Vector3 eyes = (points[IrisL] + points[IrisR]) / 2f, chin = (points[ChinMarks[0]] + points[ChinMarks[1]] + points[ChinMarks[2]]) / 3f;
        float[] face = Upright(rgb, points, eyes, FaceWide, FaceHigh, EyesDown, FacePerMm);
        float[] under = Upright(rgb, points, chin, ChinWide, ChinHigh, ChinDown, ChinPerMm);
        float[] pair = Upright(rgb, points, eyes, EyesWide, EyesHigh, EyesAt, EyesPerMm);
        if (face.Length == 0)
            return new Godot.Collections.Dictionary();
        using var results = lines.Run(new[]
        {
            NamedOnnxValue.CreateFromTensor("face", new DenseTensor<float>(face, new[] { 2, 3, FaceHigh, FaceWide })),
            NamedOnnxValue.CreateFromTensor("chin", new DenseTensor<float>(under, new[] { 2, 3, ChinHigh, ChinWide })),
            NamedOnnxValue.CreateFromTensor("eyes", new DenseTensor<float>(pair, new[] { 2, 3, EyesHigh, EyesWide })),
        });
        var told = new Godot.Collections.Dictionary();
        foreach (DisposableNamedOnnxValue one in results)
            told[one.Name] = one.AsEnumerable<float>().ToArray();
        return told;
    }

    /// <summary>
    /// A part of the face of landmarks [points], as big as life and level with its eyes, and its mirror image: 2 x 3 x [high] x [wide], 0..1, at
    /// [perMm] pixels a millimetre, [middle] in the middle across and [down] of the way down; empty when its eyes are one. Past the photo's
    /// edge, that edge (cv2.warpAffine's BORDER_REPLICATE, on which the network was taught).
    /// </summary>
    private static float[] Upright(Rgb rgb, Vector3[] points, Vector3 middle, int wide, int high, double down, double perMm)
    {
        double ax = points[IrisR].X - points[IrisL].X, ay = points[IrisR].Y - points[IrisL].Y;
        double apart = Math.Sqrt(ax * ax + ay * ay);
        if (apart < 1e-6)
            return Array.Empty<float>();
        double step = apart / (perMm * PupilsMm);  // the photo's pixels in one of this picture's
        ax *= step / apart;
        ay *= step / apart;
        int n = Math.Max(1, (int)Math.Ceiling(step));
        var input = new float[2 * 3 * high * wide];
        int plane = high * wide;
        Parallel.For(0, high, y =>
        {
            var sample = new float[3];
            var sum = new double[3];
            for (int x = 0; x < wide; x++)
            {
                Array.Clear(sum);
                for (int j = 0; j < n; j++)
                    for (int i = 0; i < n; i++)
                    {
                        double u = x + (i + 0.5) / n - 0.5 - 0.5 * wide, v = y + (j + 0.5) / n - 0.5 - down * high;
                        rgb.SampleClamped(middle.X + u * ax - v * ay, middle.Y + u * ay + v * ax, sample, 0);
                        for (int c = 0; c < 3; c++)
                            sum[c] += sample[c];
                    }
                for (int c = 0; c < 3; c++)
                {
                    float value = (float)(sum[c] / (n * n * 255.0));
                    input[c * plane + y * wide + x] = value;
                    input[(3 + c) * plane + y * wide + (wide - 1 - x)] = value;
                }
            }
        });
        return input;
    }

    /// <summary>What [network] gives for two pictures of [size] px a side (Framed's), each of its outputs as it comes.</summary>
    private static float[][] Read(InferenceSession network, float[] faces, int size)
    {
        var tensor = new DenseTensor<float>(faces, new[] { 2, 3, size, size });
        using var results = network.Run(new[] { NamedOnnxValue.CreateFromTensor(network.InputMetadata.Keys.First(), tensor) });
        return results.Select(one => one.AsEnumerable<float>().ToArray()).ToArray();
    }

    /// <summary>The square Framed cuts: its middle, and from there to its right side (px); no side for eyes that are one.</summary>
    private static (double X, double Y, double AcrossX, double AcrossY) SquareOf(Vector3[] points, double wide, double tall, double down)
    {
        double elx = points[IrisL].X, ely = points[IrisL].Y, erx = points[IrisR].X, ery = points[IrisR].Y;
        double eyeX = (elx + erx) / 2, eyeY = (ely + ery) / 2, eyesX = erx - elx, eyesY = ery - ely;
        double downX = (points[MouthL].X + points[MouthR].X) / 2 - eyeX, downY = (points[MouthL].Y + points[MouthR].Y) / 2 - eyeY;
        double ax = eyesX + downY, ay = eyesY - downX;  // half the square's side, along the eyes
        double length = Math.Sqrt(ax * ax + ay * ay);
        if (length < 1e-6)
            return (eyeX, eyeY, 0.0, 0.0);
        double half = Math.Max(Math.Sqrt(eyesX * eyesX + eyesY * eyesY) * wide, Math.Sqrt(downX * downX + downY * downY) * tall);
        return (eyeX + downX * down, eyeY + downY * down, ax * half / length, ay * half / length);
    }

    /// <summary>
    /// Where the landmarks [points] lie on that [square] and, as they would be read there, on its mirror image: 2 x their count x 2, -1 to 1 from
    /// side to side.
    /// </summary>
    private static float[] Placed(Vector3[] points, (double X, double Y, double AcrossX, double AcrossY) square)
    {
        var (cx, cy, ax, ay) = square;
        double size = ax * ax + ay * ay;
        var places = new float[2 * points.Length * 2];
        for (int i = 0; i < points.Length; i++)
        {
            double dx = points[i].X - cx, dy = points[i].Y - cy;
            int other = points.Length + Mirrored[i];
            places[i * 2] = (float)((dx * ax + dy * ay) / size);
            places[i * 2 + 1] = places[other * 2 + 1] = (float)((dy * ax - dx * ay) / size);
            places[other * 2] = -places[i * 2];
        }
        return places;
    }

    /// <summary>
    /// The face of landmarks [points] on [image] as a network takes it, and its mirror image: 2 x 3 x [size] x [size], 0..1; empty without
    /// one. A square level with the eyes and the mouth, half of it [wide] times as wide as the eyes are apart (or [tall] times as they are
    /// from the mouth, the larger), its middle [down] of the way from the eyes to the mouth; black past the photo's edge.
    /// </summary>
    private static float[] Framed(Image image, Vector3[] points, int size, double wide, double tall, double down)
    {
        if (image == null || image.IsEmpty() || points == null || points.Length <= IrisR)
            return Array.Empty<float>();
        Rgb rgb = Rgb.From(image);
        var (cx, cy, ax, ay) = SquareOf(points, wide, tall, down);
        double half = Math.Sqrt(ax * ax + ay * ay);
        if (half < 1e-6)
            return Array.Empty<float>();
        // Each pixel is the mean of as many samples a side as it covers pixels of the photo.
        int n = Math.Max(1, (int)Math.Ceiling(2.0 * half / size));
        var input = new float[2 * 3 * size * size];
        int plane = size * size;
        Parallel.For(0, size, y =>
        {
            var sample = new float[3];
            var sum = new double[3];
            for (int x = 0; x < size; x++)
            {
                Array.Clear(sum);
                for (int j = 0; j < n; j++)
                    for (int i = 0; i < n; i++)
                    {
                        double u = 2.0 * (x + (i + 0.5) / n) / size - 1.0, v = 2.0 * (y + (j + 0.5) / n) / size - 1.0;
                        rgb.Sample(cx + u * ax - v * ay, cy + u * ay + v * ax, sample, 0);
                        for (int c = 0; c < 3; c++)
                            sum[c] += sample[c];
                    }
                for (int c = 0; c < 3; c++)
                {
                    float value = (float)(sum[c] / (n * n * 255.0));
                    input[c * plane + y * size + x] = value;
                    input[(3 + c) * plane + y * size + (size - 1 - x)] = value;
                }
            }
        });
        return input;
    }

    // --- hair texture --------------------------------------------------------------------------------------

    /// <summary>
    /// How straight a photo's hair runs: the median coherence of the image's structure tensor (gradients' products
    /// blurred at [sigma] pixels) inside the [mask]'s class [cls] eroded [erode] times (its outline left out), on
    /// textured pixels only (blown-out or black hair tells nothing). 1 = parallel strands, low = curls and coils;
    /// -1 when too little hair shows (tools/character/face_survey/hair_measure.py's measure).
    /// </summary>
    public float HairCoherence(Image image, Image mask, int cls, float sigma, int erode)
    {
        if (image == null || mask == null || image.GetSize() != mask.GetSize())
            return -1.0f;
        Rgb rgb = Rgb.From(image);
        Tensor(rgb, sigma, out float[] jxx, out float[] jyy, out float[] jxy);
        return Coherence(jxx, jyy, jxy, Erode(Inside(mask, cls), rgb.W, rgb.H, erode, false));
    }

    /// <summary>
    /// A photo's hair texture, read once: its "coherence" (HairCoherence, the hair eroded [erode] times) and which
    /// way its strands run above the row [bottom], column by column from [x0] to [x1] (PhotoHair reads a parting
    /// from them): per column, "count" the hair's pixels (the class eroded [flowErode] times; the image's edges do
    /// not erode it, hair the frame cuts counts), "weight" the sum of their coherence, "across" the sum of
    /// coherence x -cos 2t and "lean" that of coherence x sin 2t, t the strand's angle from the vertical, positive
    /// when it leans to the image's right going down: "across" over "weight" is 1 where strands lie level and -1
    /// where they stand, "lean" over "weight" 1 where they slant like a backslash and -1 like a slash. Empty when
    /// the image and the mask do not match.
    /// </summary>
    public Godot.Collections.Dictionary HairFlow(Image image, Image mask, int cls, float sigma, int erode, int flowErode,
        int x0, int x1, int bottom)
    {
        var result = new Godot.Collections.Dictionary();
        if (image == null || mask == null || image.GetSize() != mask.GetSize() || x1 < x0)
            return result;
        Rgb rgb = Rgb.From(image);
        int w = rgb.W, h = rgb.H;
        Tensor(rgb, sigma, out float[] jxx, out float[] jyy, out float[] jxy);
        bool[] hair = Inside(mask, cls);
        result["coherence"] = Coherence(jxx, jyy, jxy, Erode(hair, w, h, erode, false));
        bool[] inside = Erode(hair, w, h, flowErode, true);
        int columns = x1 - x0 + 1;
        var count = new float[columns];
        var weight = new float[columns];
        var across = new float[columns];
        var lean = new float[columns];
        int rows = Math.Clamp(bottom, 0, h);
        for (int c = 0; c < columns; c++)
        {
            int x = x0 + c;
            if (x < 0 || x >= w)
                continue;
            for (int y = 0; y < rows; y++)
            {
                int i = y * w + x;
                if (!inside[i])
                    continue;
                count[c] += 1.0f;
                float trace = jxx[i] + jyy[i];
                if (trace <= 1e-4f)
                    continue;
                float root = MathF.Sqrt((jxx[i] - jyy[i]) * (jxx[i] - jyy[i]) + 4.0f * jxy[i] * jxy[i]);
                weight[c] += root / trace;
                // The tensor's main direction is the gradient's, a quarter turn from the strand's.
                across[c] += (jyy[i] - jxx[i]) / trace;
                lean[c] += -2.0f * jxy[i] / trace;
            }
        }
        result["count"] = count;
        result["weight"] = weight;
        result["across"] = across;
        result["lean"] = lean;
        return result;
    }

    /// <summary>
    /// What a photo shows cell by cell over a grid of [w] x [h] square cells of [cell] pixels, its corner at [corner]: { "classes": per
    /// cell the share of each of the segmenter's six classes (w x h x 6), "known": how much of the cell is in the photo, "across"
    /// and "lean": which way the strands of the class [cls] run (HairFlow's, a mean over the cell's pixels of that class) }.
    /// [sigma]: the structure tensor's blur (pixels). Empty when the image and the mask do not match.
    /// </summary>
    public Godot.Collections.Dictionary Cells(Image image, Image mask, Vector2 corner, float cell, int w, int h, int cls, float sigma)
    {
        var result = new Godot.Collections.Dictionary();
        if (image == null || mask == null || image.GetSize() != mask.GetSize() || cell <= 0.0f)
            return result;
        Rgb rgb = Rgb.From(image);
        Tensor(rgb, sigma, out float[] jxx, out float[] jyy, out float[] jxy);
        byte[] m = mask.GetData();
        int n = Math.Clamp((int)Math.Ceiling(cell), 2, 8);
        var classes = new float[w * h * 6];
        var known = new float[w * h];
        var across = new float[w * h];
        var lean = new float[w * h];
        Parallel.For(0, h, y =>
        {
            for (int x = 0; x < w; x++)
            {
                int at = y * w + x, inside = 0, strands = 0;
                for (int j = 0; j < n; j++)
                    for (int i = 0; i < n; i++)
                    {
                        int px = (int)Math.Floor(corner.X + (x + (i + 0.5) / n) * cell), py = (int)Math.Floor(corner.Y + (y + (j + 0.5) / n) * cell);
                        if (px < 0 || py < 0 || px >= rgb.W || py >= rgb.H)
                            continue;
                        int p = py * rgb.W + px;
                        inside++;
                        classes[at * 6 + Math.Min((int)m[p], 5)] += 1.0f;
                        float trace = jxx[p] + jyy[p];
                        if (m[p] != cls || trace <= 1e-4f)
                            continue;
                        strands++;
                        across[at] += (jyy[p] - jxx[p]) / trace;
                        lean[at] += -2.0f * jxy[p] / trace;
                    }
                known[at] = inside / (float)(n * n);
                for (int c = 0; c < 6 && inside > 0; c++)
                    classes[at * 6 + c] /= inside;
                if (strands > 0)
                {
                    across[at] /= strands;
                    lean[at] /= strands;
                }
            }
        });
        result["classes"] = classes;
        result["known"] = known;
        result["across"] = across;
        result["lean"] = lean;
        return result;
    }

    /// <summary>The pixels of [mask] of the class [cls].</summary>
    private static bool[] Inside(Image mask, int cls)
    {
        byte[] m = mask.GetData();
        var inside = new bool[m.Length];
        for (int i = 0; i < m.Length; i++)
            inside[i] = m[i] == cls;
        return inside;
    }

    /// <summary>
    /// [inside] eroded [times] times (a pixel stays while its eight neighbours do); what lies past the image's edge
    /// counts as [edge]: false, the edge erodes like an outline.
    /// </summary>
    private static bool[] Erode(bool[] inside, int w, int h, int times, bool edge)
    {
        for (int it = 0; it < times; it++)
        {
            var next = new bool[w * h];
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                {
                    int i = y * w + x;
                    if (!inside[i])
                        continue;
                    if (x == 0 || x == w - 1 || y == 0 || y == h - 1)
                    {
                        bool keep = edge;
                        for (int dy = -1; dy <= 1 && keep; dy++)
                            for (int dx = -1; dx <= 1 && keep; dx++)
                            {
                                int nx = x + dx, ny = y + dy;
                                keep = nx < 0 || nx >= w || ny < 0 || ny >= h || inside[ny * w + nx];
                            }
                        next[i] = keep;
                        continue;
                    }
                    next[i] = inside[i - 1] && inside[i + 1] && inside[i - w] && inside[i + w]
                        && inside[i - w - 1] && inside[i - w + 1] && inside[i + w - 1] && inside[i + w + 1];
                }
            inside = next;
        }
        return inside;
    }

    /// <summary>The image's structure tensor: the products of its grey gradients, blurred at [sigma] pixels.</summary>
    private static void Tensor(Rgb rgb, float sigma, out float[] jxx, out float[] jyy, out float[] jxy)
    {
        int w = rgb.W, h = rgb.H;
        var grey = new float[w * h];
        for (int i = 0; i < w * h; i++)
            grey[i] = (0.299f * rgb.Data[i * 3] + 0.587f * rgb.Data[i * 3 + 1] + 0.114f * rgb.Data[i * 3 + 2]) / 255.0f;
        jxx = new float[w * h];
        jyy = new float[w * h];
        jxy = new float[w * h];
        for (int y = 1; y < h - 1; y++)
            for (int x = 1; x < w - 1; x++)
            {
                int i = y * w + x;
                float gx = (grey[i - w + 1] + 2 * grey[i + 1] + grey[i + w + 1]) - (grey[i - w - 1] + 2 * grey[i - 1] + grey[i + w - 1]);
                float gy = (grey[i + w - 1] + 2 * grey[i + w] + grey[i + w + 1]) - (grey[i - w - 1] + 2 * grey[i - w] + grey[i - w + 1]);
                jxx[i] = gx * gx;
                jyy[i] = gy * gy;
                jxy[i] = gx * gy;
            }
        Blur(jxx, w, h, sigma);
        Blur(jyy, w, h, sigma);
        Blur(jxy, w, h, sigma);
    }

    /// <summary>The median coherence of a structure tensor over the textured pixels of [inside], -1 under 200.</summary>
    private static float Coherence(float[] jxx, float[] jyy, float[] jxy, bool[] inside)
    {
        var values = new List<float>();
        for (int i = 0; i < inside.Length; i++)
        {
            float trace = jxx[i] + jyy[i];
            if (!inside[i] || trace <= 1e-4f)
                continue;
            float root = MathF.Sqrt((jxx[i] - jyy[i]) * (jxx[i] - jyy[i]) + 4.0f * jxy[i] * jxy[i]);
            values.Add(root / Math.Max(trace, 1e-6f));
        }
        if (values.Count <= 200)
            return -1.0f;
        values.Sort();
        return values[values.Count / 2];
    }

    /// <summary>
    /// A separable Gaussian blur, in place (edges clamped). Each pixel sums its taps in the kernel's order, a tap
    /// at a time over a whole row: the same floats as a loop per pixel, a hundred times sooner (a 1024 px photo's
    /// three blurs at 13 px took 6 s, most of what reading a photo cost).
    /// </summary>
    private static void Blur(float[] data, int w, int h, float sigma)
    {
        int r = Math.Max(1, (int)Math.Ceiling(3.0f * sigma));
        var k = new float[2 * r + 1];
        float sum = 0.0f;
        for (int i = -r; i <= r; i++)
            sum += k[i + r] = MathF.Exp(-0.5f * i * i / (sigma * sigma));
        for (int i = 0; i < k.Length; i++)
            k[i] /= sum;
        var tmp = new float[w * h];
        // Along the rows: the middle of a row reads no clamped pixel, its ends do.
        int inner0 = Math.Min(r, w), inner1 = Math.Max(inner0, w - r);
        Parallel.For(0, h, y =>
        {
            int row = y * w;
            for (int i = 0; i < k.Length; i++)
                AddScaled(tmp, row + inner0, data, row + inner0 + i - r, inner1 - inner0, k[i]);
            for (int x = 0; x < w; x++)
            {
                if (x >= inner0 && x < inner1)
                {
                    x = inner1 - 1;
                    continue;
                }
                float v = 0.0f;
                for (int i = -r; i <= r; i++)
                    v += k[i + r] * data[row + Math.Clamp(x + i, 0, w - 1)];
                tmp[row + x] = v;
            }
        });
        // Along the columns.
        Array.Clear(data, 0, w * h);
        Parallel.For(0, h, y =>
        {
            for (int i = -r; i <= r; i++)
                AddScaled(data, y * w, tmp, Math.Clamp(y + i, 0, h - 1) * w, w, k[i + r]);
        });
    }

    /// <summary>[into] += [scale] x [from] over [count] values, eight at a time where the processor can.</summary>
    private static void AddScaled(float[] into, int at, float[] from, int source, int count, float scale)
    {
        int x = 0;
        if (System.Numerics.Vector.IsHardwareAccelerated)
        {
            int step = System.Numerics.Vector<float>.Count;
            var factor = new System.Numerics.Vector<float>(scale);
            for (; x <= count - step; x += step)
            {
                var sum = new System.Numerics.Vector<float>(into, at + x)
                    + factor * new System.Numerics.Vector<float>(from, source + x);
                sum.CopyTo(into, at + x);
            }
        }
        for (; x < count; x++)
            into[at + x] += scale * from[source + x];
    }

    // --- the API ---------------------------------------------------------------------------------------

    /// <summary>
    /// The face on [image]: { "found": bool, "score": float, "faces": int (distinct faces seen), "box": Rect2,
    /// "points": PackedVector3Array (478 landmarks:
    /// x, y in the photo's pixels, z in pixels too, towards the camera negative -- MediaPipe's order), "mask": Image (L8,
    /// the segmenter's classes) }. "found" false when no face scores over 0.5. A photo a character is made from is read with [whole]: the mask,
    /// and landmarks steadied over several readings. Without it, there is no mask and the landmarks are one reading's (the webcam's live check).
    /// </summary>
    public Godot.Collections.Dictionary Detect(Image image, bool whole)
    {
        var result = new Godot.Collections.Dictionary { ["found"] = false };
        if (!IsLoaded() || image == null || image.IsEmpty())
            return result;
        Rgb rgb = Rgb.From(image);
        Detection d = Detect(rgb);
        if (d == null)
            return result;
        result["found"] = true;
        result["score"] = d.Score;
        result["faces"] = d.Faces;
        result["box"] = new Rect2((float)d.X0, (float)d.Y0, (float)(d.X1 - d.X0), (float)(d.Y1 - d.Y0));
        result["points"] = whole ? Steady(rgb, d) : Mesh(rgb, d);
        if (whole)
            result["mask"] = Segment(rgb, d);
        return result;
    }
}
