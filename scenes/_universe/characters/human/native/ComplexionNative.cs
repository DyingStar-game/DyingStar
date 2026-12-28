using System;
using System.Runtime.InteropServices;
using Godot;

/// <summary>
/// One person's complexion as a small map over the face's UV square (ComplexionMaps): how much redder, greener and bluer
/// their skin is than the painted one, texel by texel. The model it draws from (ComplexionModel) is statistics over
/// many people's photos; no texel of anyone's skin is in it.
///
/// Colour is worked out in two numbers, ln(red / green) and ln(blue / green), and the lightness follows from them (Link):
/// where a skin is redder or browner it is darker, as measured in the photos. What does not follow -- lips, lids, the light apple of a
/// cheek -- is told apart (_ownLight), of photos whose light was taken off: no photo's light is ever baked.
/// Configure once, on one thread; Bake from any thread after that.
/// </summary>
public partial class ComplexionNative : RefCounted
{
    /// <summary>Texels of the baked map each way (~1 mm of skin each), and of the model's grids.</summary>
    private const int Side = 256;
    private const int Grid = 128;
    private const int Coarse = 64;
    private const int Bands = 3;
    /// <summary>Attributes of a person the mean skin depends on (Attributes).</summary>
    private const int Traits = 8;
    /// <summary>Places the model tells apart: the lips, under the eyes, the cheeks and forehead (what colours are told over).</summary>
    private const int PlaceKinds = 3;
    /// <summary>Zones of the face's lines, and where their depths start in what a person is given as (Bake's who).</summary>
    private const int LineZones = 10;
    private const int FirstLine = 9;
    /// <summary>ln(luminance) per unit of ln(r/g) and of ln(b/g): R2 0.65 to 0.8 over the photos' skins.</summary>
    private const float LinkRed = -1.24f;
    private const float LinkBlue = 0.44f;
    /// <summary>How far a component is drawn, in standard deviations: past that, a face nobody has.</summary>
    private const float FarthestDraw = 1.8f;
    // How much less the lips' colour differs from one person to the next on the darkest skin (72 dark-skinned faces of FFHQ
    // against 841 fair ones: red over green varies by 0.20 to 0.28, against 0.25 to 0.35).
    private const float LipsAlikeOnDark = 0.3f;
    // The eyes' openings on the map: the middle of the left one's (u), half its width, the upper lashes' line (v) and how far up the lid
    // goes, the lower ones' and how far down (tools/character/complexion/match_photos.py: EYE_AT, LID_AT). A foundation stops there.
    private const float EyeAt = 0.368f, EyeHalf = 0.078f, UpperLashes = 0.363f, UpperLid = 0.052f, LowerLashes = 0.377f, LowerLid = 0.02f;
    /// <summary>How much less a foundation evens the mottling's colour than the broad one (foundation.py: a woman who hides half of the
    /// one hides 0.3 of the other). Its light, which is the skin's grain, stays.</summary>
    private const float CoverOfMottling = 0.6f;
    /// <summary>The same of how light each part is: lit alike, a made-up woman's face keeps more of its play from light to dark than of its
    /// redness (own_light.py lack: a third to two fifths of the one hidden, for three fifths of the other).</summary>
    private const float CoverOfLight = 0.65f;
    // Where a blusher goes: the outer cheekbone (the left one's middle, u and v), how far along it and across (standard deviations), the
    // way the bone rises towards the temple (cosine, sine), and how much redder it makes the skin at most (ln r/g), half of that on the
    // darkest one: foundation.py, FFHQ's made-up women over bare ones.
    private const float BlushAcross = 0.262f, BlushDown = 0.45f, BlushLong = 0.062f, BlushWide = 0.042f, BlushCos = 0.76f, BlushSin = 0.65f;
    private const float BlushMost = 0.25f;
    /// <summary>How the mottling of each band grows with age, per 20 years from 40.</summary>
    private static readonly float[] AgeGain = { 0.2f, 0.15f, 0.08f };

    private float[] _mean;        // [y, x, trait, 2]: the skin of people of these traits
    private float[] _ownLight;    // [y, x, trait]: lightness the colour does not tell: all of the lips', what lids have less, cheekbones more
    private float[] _axes;        // [y, x, 2, 3]: redness, shadows under the eyes: r/g, b/g, lightness
    private float[] _parts;       // [y, x, component, 2]: the ways people differ, one standard deviation each
    private float[] _places;      // [y, x, 3]: how much of a lip, how much of under an eye, how much of the skin all is told over
    private int _partCount;
    private float[] _painted;     // [light | dark, y, x, 3], linear
    private byte[] _lineZones;    // [y, x, zone], the left half: how much of each zone of the face's lines
    private byte[] _cover;        // [y, x]: how much of the map shows (it ends before the ears, the neck, the scalp)
    /// <summary>The darkest tone the photos tell of: past it a skin is coloured as it is there. Carried on, the lower lip of the
    /// darkest skins was half as light again as their cheeks.</summary>
    private const float DarkestTold = 0.76f;
    /// <summary>The most a map makes of the painted skin, either way (ln): half of human_skin_detail's COMPLEXION_RANGE.</summary>
    private const float Reach = 0.7f;
    private readonly float[][] _mottle = new float[Bands][];   // [y, x, 3]: how far each band varies (r/g, b/g with it, b/g alone)
    private readonly float[][] _noise = new float[Bands * 2][];  // tiles of band-passed noise, one standard deviation

    /// <summary>Read the model: half floats, little-endian, the left half of each symmetric grid (ComplexionModel).</summary>
    public bool Configure(byte[] mean, byte[] ownLight, byte[] axes, byte[] parts, byte[] places, byte[] mottle, byte[] painted,
            byte[] cover, byte[] lineZones)
    {
        int cells = Grid * Grid / 2;
        if (mean.Length != cells * Traits * 4 || ownLight.Length != cells * Traits * 2 || axes.Length != cells * 12
                || places.Length != cells * PlaceKinds * 2 || parts.Length % (cells * 4) != 0 || cover.Length != Side * Side
                || mottle.Length != Bands * Coarse * Coarse / 2 * 6 || painted.Length != 2 * Side * Side * 6
                || lineZones.Length != Coarse * Coarse / 2 * LineZones)
            return false;
        _partCount = parts.Length / (cells * 4);
        _mean = Whole(mean, 0, Grid, Traits * 2);
        _ownLight = Whole(ownLight, 0, Grid, Traits);
        _axes = Whole(axes, 0, Grid, 6);
        _parts = Whole(parts, 0, Grid, _partCount * 2);
        _places = Whole(places, 0, Grid, PlaceKinds);
        for (int b = 0; b < Bands; b++)
            _mottle[b] = Finer(Whole(mottle, b * Coarse * Coarse / 2 * 3, Coarse, 3), Coarse, 3);
        _painted = new float[2 * Side * Side * 3];
        ReadOnlySpan<Half> p = MemoryMarshal.Cast<byte, Half>(painted);
        for (int i = 0; i < _painted.Length; i++)
            _painted[i] = (float)p[i];
        _cover = cover;
        _lineZones = lineZones;
        MakeNoise();
        return true;
    }

    /// <summary>The map of one person, RGBA8, Side x Side: their skin's colours over the painted one's, and in alpha how much
    /// of the face's lines shows. [who]: how much of a woman (-1 a man .. 1), age in years, skin tone 0..1, how East Asian
    /// 0..1, redness and shadows under the eyes in standard deviations from people like them, how uneven the skin is (1 = as
    /// people like them), how much of its colours a foundation hides (0 = none .. 1 = all: one colour), how much blusher the cheeks
    /// wear (0..1), then how deep the lines of each zone are (ComplexionMaps.line_depths), 0..1 of LINES_FULL.</summary>
    public byte[] Bake(float[] who, long seed)
    {
        float sex = who[0], age = (Math.Clamp(who[1], 18f, 80f) - 40f) / 20f, tone = who[2], asian = who[3];
        float redness = who[4], shadow = who[5], uneven = who[6], foundation = who[7];
        float blusher = who[8] * BlushMost * (1f - 0.5f * Math.Clamp(tone, 0f, 1f));
        float u = (Math.Min(tone, DarkestTold) - 0.2f) / 0.56f;
        float[] trait = { 1f, age, age * age - 0.5f, u, u * u, asian, sex, sex * age };
        var dice = new Dice((ulong)seed);
        var z = new float[_partCount];
        for (int k = 0; k < _partCount; k++)
            z[k] = Math.Clamp(dice.Normal(), -FarthestDraw, FarthestDraw);
        // The broad colours, on the model's grid: r/g, b/g, lightness; and what of them a foundation hides.
        var broad = new float[Grid * Grid * 3];
        float[] hidden = foundation > 0f ? new float[Grid * Grid] : null;
        for (int c = 0; c < Grid * Grid; c++)
        {
            float rg = 0f, bg = 0f, own = 0f;
            for (int t = 0; t < Traits; t++)
            {
                rg += trait[t] * _mean[(c * Traits + t) * 2];
                bg += trait[t] * _mean[(c * Traits + t) * 2 + 1];
                own += trait[t] * _ownLight[c * Traits + t];
            }
            float inLip = _places[c * PlaceKinds], underEye = _places[c * PlaceKinds + 1];
            float light = (rg * LinkRed + bg * LinkBlue) * (1f - inLip) + own;
            int a = c * 6;
            float dr = redness * _axes[a] + shadow * _axes[a + 3], db = redness * _axes[a + 1] + shadow * _axes[a + 4];
            float apart = 1f - LipsAlikeOnDark * inLip * Math.Clamp(tone, 0f, 1f);
            for (int k = 0; k < _partCount; k++)
            {
                dr += apart * z[k] * _parts[(c * _partCount + k) * 2];
                db += apart * z[k] * _parts[(c * _partCount + k) * 2 + 1];
            }
            light += dr * LinkRed + db * LinkBlue;
            light += shadow * underEye * 0.6f * (_axes[a + 5] - _axes[a + 3] * LinkRed - _axes[a + 4] * LinkBlue);
            float hides = hidden == null ? 0f : hidden[c] = foundation * (1f - inLip) * Covered(c);
            float blushed = blusher > 0f ? blusher * Blushing(c) : 0f;
            broad[c * 3] = (rg + dr) * (1f - hides) + blushed;
            broad[c * 3 + 1] = (bg + db) * (1f - hides);
            broad[c * 3 + 2] = light * (1f - CoverOfLight * hides) + blushed * LinkRed;
        }
        float[] fine = Finer(broad, Grid, 3), finelyHidden = hidden == null ? null : Finer(hidden, Grid, 1);
        // The mottling of each band, from tiles of noise laid elsewhere for each person.
        var shift = new int[Bands * 2];
        var gain = new float[Bands];
        float mottled = uneven * MathF.Exp(dice.Normal() * 0.15f);
        for (int b = 0; b < Bands; b++)
        {
            shift[b * 2] = (int)(dice.Next() % (ulong)(Side * Side));
            shift[b * 2 + 1] = (int)(dice.Next() % (ulong)(Side * Side));
            gain[b] = mottled * MathF.Exp(AgeGain[b] * age);
        }
        // The painted skin of this tone is taken off: its large blotches were everyone's.
        float dark = MathF.Pow(Math.Clamp(tone, 0f, 1f), 0.6f);
        float[] even = PaintedOver(dark);
        float[] lined = Lined(who);
        var map = new byte[Side * Side * 4];
        for (int y = 0; y < Side; y++)
        {
            for (int x = 0; x < Side; x++)
            {
                int i = y * Side + x;
                float cover = _cover[i] / 255f;
                int o = i * 4;
                map[o + 3] = (byte)Math.Clamp((int)(lined[i] * 255f + 0.5f), 0, 255);
                if (cover <= 0f)
                {
                    map[o] = map[o + 1] = map[o + 2] = 128;
                    continue;
                }
                float rg = fine[i * 3], bg = fine[i * 3 + 1], light = fine[i * 3 + 2];
                float mottleThrough = finelyHidden == null ? 1f : 1f - CoverOfMottling * finelyHidden[i];
                for (int b = 0; b < Bands; b++)
                {
                    float[] m = _mottle[b];
                    float n0 = _noise[b * 2][Wrapped(x, y, shift[b * 2])], n1 = _noise[b * 2 + 1][Wrapped(x, y, shift[b * 2 + 1])];
                    float dr = m[i * 3] * n0 * gain[b], db = (m[i * 3 + 1] * n0 + m[i * 3 + 2] * n1) * gain[b];
                    rg += dr * mottleThrough;
                    bg += db * mottleThrough;
                    light += dr * LinkRed + db * LinkBlue;
                }
                float green = light - (0.27f * rg + 0.06f * bg);
                float jitter = (((x * 73 + y * 151) & 63) + 0.5f) / 64f;
                float toRed = green + rg - Paint(i, 0, dark) + even[0], toGreen = green - Paint(i, 1, dark) + even[1];
                float toBlue = green + bg - Paint(i, 2, dark) + even[2];
                // Past the map's reach the lightness is given up, not the colour: cut one by one, all three ended alike, and
                // the inside of the lips came out grey.
                float over = MathF.Min(0f, MathF.Min(toRed, MathF.Min(toGreen, toBlue)) + Reach)
                    + MathF.Max(0f, MathF.Max(toRed, MathF.Max(toGreen, toBlue)) - Reach);
                map[o] = Coded((toRed - over) * cover, jitter);
                map[o + 1] = Coded((toGreen - over) * cover, jitter);
                map[o + 2] = Coded((toBlue - over) * cover, jitter);
            }
        }
        return map;
    }

    /// <summary>How much of a foundation a cell of the model's grid wears, 0..1: none on the lids, less red than the cheeks as they are,
    /// and which have their own make-up.</summary>
    private static float Covered(int cell)
    {
        float u = (cell % Grid + 0.5f) / Grid, v = (cell / Grid + 0.5f) / Grid;
        float across = (MathF.Min(u, 1f - u) - EyeAt) / EyeHalf;
        float down = v < UpperLashes ? (UpperLashes - v) / UpperLid : v > LowerLashes ? (v - LowerLashes) / LowerLid : 0f;
        float t = Math.Clamp((across * across + down * down - 0.8f) / 0.7f, 0f, 1f);
        return t * t * (3f - 2f * t);
    }

    /// <summary>How much of a blusher a cell of the model's grid wears, 0..1.</summary>
    private static float Blushing(int cell)
    {
        float u = (cell % Grid + 0.5f) / Grid, v = (cell / Grid + 0.5f) / Grid;
        float x = MathF.Min(u, 1f - u) - BlushAcross, y = v - BlushDown;
        float along = (x * BlushCos + y * BlushSin) / BlushLong, across = (y * BlushCos - x * BlushSin) / BlushWide;
        return MathF.Exp(-0.5f * (along * along + across * across));
    }

    /// <summary>A number of 32 bits only [seed] and [key] tell (ComplexionMaps._mixed is its twin).</summary>
    private static uint Mixed(long seed, long key)
    {
        uint h = (uint)(seed * 0x9E3779B1L + key * 0x85EBCA6BL + 1L);
        h = (h ^ (h >> 15)) * 0x2C1B3C6D;
        h = (h ^ (h >> 12)) * 0x297A2D39;
        return h ^ (h >> 15);
    }

    /// <summary>How far from most people's one thing about somebody's skin is, in standard deviations (ComplexionMaps.luck is its twin).</summary>
    private static float Luck(long seed, long key)
    {
        uint h = Mixed(seed, key);
        return ((h & 255) + ((h >> 8) & 255) + ((h >> 16) & 255) + (h >> 24)) * (1.7320508f / 255f) - 3.4641016f;
    }

    /// <summary>Of the skins of seeds 0 to [seeds] - 1, the one whose lucks (keys 0, 1, 2...) are the nearest to [wanted], [weights] being what
    /// a standard deviation of each counts; and, where [cleft] asks for one ([kind], its place among the shader's three, then [height] 0..1,
    /// then the weight of each), whose chin's dimple is of that kind and at that height (human_skin_cleft.gdshaderinc).</summary>
    public int Nearest(float[] wanted, float[] weights, float[] cleft, int seeds)
    {
        int best = 0;
        float least = float.MaxValue;
        for (int seed = 0; seed < seeds; seed++)
        {
            float off = 0f;
            for (int key = 0; key < wanted.Length && off < least; key++)
            {
                float apart = Math.Clamp(Luck(seed, key), -2f, 2f) - wanted[key];
                off += weights[key] * apart * apart;
            }
            if (cleft.Length == 4 && off < least)
            {
                float own = (float)seed / seeds;
                float kind = own * 29.31f % 1f, high = own * 17.93f % 1f;
                if ((kind < 0.45f ? 0 : kind < 0.75f ? 1 : 2) != (int)cleft[0])
                    off += cleft[2];
                off += cleft[3] * (high - cleft[1]) * (high - cleft[1]);
            }
            if (off < least)
            {
                least = off;
                best = seed;
            }
        }
        return best;
    }

    /// <summary>How much of the lines shows at each texel, 0..1, from how deep those of each zone are.</summary>
    private float[] Lined(float[] who)
    {
        var coarse = new float[Coarse * Coarse];
        for (int y = 0; y < Coarse; y++)
            for (int x = 0; x < Coarse / 2; x++)
            {
                float sum = 0f;
                for (int z = 0; z < LineZones; z++)
                    sum += who[FirstLine + z] * _lineZones[(y * Coarse / 2 + x) * LineZones + z] / 255f;
                coarse[y * Coarse + x] = coarse[y * Coarse + Coarse - 1 - x] = sum;
            }
        return Finer(coarse, Coarse, 1);
    }

    /// <summary>The colour (ln) of the painted skin's cheeks and forehead, which every colour here is told over.</summary>
    private float[] PaintedOver(float dark)
    {
        var sum = new float[3];
        float all = 0f;
        for (int y = 0; y < Grid; y++)
            for (int x = 0; x < Grid; x++)
            {
                float w = _places[(y * Grid + x) * PlaceKinds + 2];
                if (w <= 0f)
                    continue;
                all += w;
                for (int c = 0; c < 3; c++)
                    sum[c] += w * Paint(y * 2 * Side + x * 2, c, dark);
            }
        for (int c = 0; c < 3; c++)
            sum[c] /= MathF.Max(all, 1e-6f);
        return sum;
    }

    /// <summary>The painted skin of a tone (ln of its linear colour), channel by channel.</summary>
    private float Paint(int texel, int channel, float dark)
    {
        int i = texel * 3 + channel;
        return MathF.Log(MathF.Max(_painted[i] * (1f - dark) + _painted[Side * Side * 3 + i] * dark, 1e-4f));
    }

    private static int Wrapped(int x, int y, int shift)
    {
        int at = shift % Side, down = shift / Side;
        return ((y + down) & (Side - 1)) * Side + ((x + at) & (Side - 1));
    }

    /// <summary>A log ratio as a byte: 128 = none, Reach at either end.</summary>
    private static byte Coded(float v, float jitter) =>
        (byte)Math.Clamp((int)MathF.Floor(v / (2f * Reach) * 255f + 127.5f + jitter), 0, 255);

    /// <summary>A symmetric grid from the half that is stored.</summary>
    private static float[] Whole(byte[] halves, int from, int side, int channels)
    {
        ReadOnlySpan<Half> half = MemoryMarshal.Cast<byte, Half>(halves);
        var whole = new float[side * side * channels];
        for (int y = 0; y < side; y++)
            for (int x = 0; x < side; x++)
            {
                int kept = x < side / 2 ? x : side - 1 - x;
                int a = from + (y * (side / 2) + kept) * channels, b = (y * side + x) * channels;
                for (int c = 0; c < channels; c++)
                    whole[b + c] = (float)half[a + c];
            }
        return whole;
    }

    /// <summary>A grid at the baked map's size, bent smoothly between its cells (cubic B-spline: no overshoot, no creases).</summary>
    private static float[] Finer(float[] grid, int side, int channels)
    {
        int times = Side / side;
        var across = new float[side * Side * channels];
        var fine = new float[Side * Side * channels];
        Span<float> w = stackalloc float[4];
        for (int x = 0; x < Side; x++)
        {
            float at = (x + 0.5f) / times - 0.5f;
            int cell = (int)MathF.Floor(at);
            Spline(at - cell, w);
            for (int y = 0; y < side; y++)
                for (int c = 0; c < channels; c++)
                {
                    float v = 0f;
                    for (int k = 0; k < 4; k++)
                        v += w[k] * grid[(y * side + Math.Clamp(cell - 1 + k, 0, side - 1)) * channels + c];
                    across[(y * Side + x) * channels + c] = v;
                }
        }
        for (int y = 0; y < Side; y++)
        {
            float at = (y + 0.5f) / times - 0.5f;
            int cell = (int)MathF.Floor(at);
            Spline(at - cell, w);
            for (int k = 0; k < 4; k++)
            {
                int row = Math.Clamp(cell - 1 + k, 0, side - 1) * Side * channels, to = y * Side * channels;
                for (int i = 0; i < Side * channels; i++)
                    fine[to + i] += w[k] * across[row + i];
            }
        }
        return fine;
    }

    private static void Spline(float t, Span<float> w)
    {
        float s = 1f - t;
        w[0] = s * s * s / 6f;
        w[1] = (4f - 6f * t * t + 3f * t * t * t) / 6f;
        w[2] = (4f - 6f * s * s + 3f * s * s * s) / 6f;
        w[3] = t * t * t / 6f;
    }

    /// <summary>Tiles of noise a person's mottling is cut from: white noise between two blurs, 1 to 2 texels, 2 to 4 and 4 to
    /// 8 (3 to 6 mm of skin, 6 to 12, 12 to 24), each of one standard deviation.</summary>
    private void MakeNoise()
    {
        var dice = new Dice(20261224);
        for (int t = 0; t < Bands * 2; t++)
        {
            var white = new float[Side * Side];
            for (int i = 0; i < white.Length; i++)
                white[i] = dice.Normal();
            float sigma = 1 << (t / 2);
            float[] near = Blurred(white, sigma), far = Blurred(white, sigma * 2f);
            double sum = 0.0;
            for (int i = 0; i < near.Length; i++)
            {
                near[i] -= far[i];
                sum += near[i] * near[i];
            }
            float scale = (float)(1.0 / Math.Sqrt(sum / near.Length));
            for (int i = 0; i < near.Length; i++)
                near[i] *= scale;
            _noise[t] = near;
        }
    }

    /// <summary>A tile blurred by a Gaussian of [sigma] texels, its edges joined.</summary>
    private static float[] Blurred(float[] tile, float sigma)
    {
        int reach = (int)MathF.Ceiling(sigma * 3f);
        var kernel = new float[reach * 2 + 1];
        float sum = 0f;
        for (int k = -reach; k <= reach; k++)
            sum += kernel[k + reach] = MathF.Exp(-k * k / (2f * sigma * sigma));
        var across = new float[tile.Length];
        var both = new float[tile.Length];
        for (int y = 0; y < Side; y++)
            for (int x = 0; x < Side; x++)
            {
                float v = 0f;
                for (int k = -reach; k <= reach; k++)
                    v += kernel[k + reach] * tile[y * Side + ((x + k) & (Side - 1))];
                across[y * Side + x] = v / sum;
            }
        for (int y = 0; y < Side; y++)
            for (int k = -reach; k <= reach; k++)
            {
                float w = kernel[k + reach] / sum;
                int from = ((y + k) & (Side - 1)) * Side;
                for (int x = 0; x < Side; x++)
                    both[y * Side + x] += w * across[from + x];
            }
        return both;
    }

    /// <summary>Numbers that are the same on every machine for the same seed (splitmix64).</summary>
    private sealed class Dice
    {
        private ulong _state;

        public Dice(ulong seed) => _state = seed * 0x9E3779B97F4A7C15UL + 0x1234567UL;

        public ulong Next()
        {
            ulong z = _state += 0x9E3779B97F4A7C15UL;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
            return z ^ (z >> 31);
        }

        /// <summary>0 .. 1.</summary>
        public float Unit() => (Next() >> 40) / 16777216f;

        /// <summary>A normal draw, from twelve even ones (never past 6).</summary>
        public float Normal()
        {
            float sum = -6f;
            for (int i = 0; i < 12; i++)
                sum += Unit();
            return sum;
        }
    }
}
