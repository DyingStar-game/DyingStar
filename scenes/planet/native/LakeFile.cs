using System;
using System.IO;

/// <summary>
/// The small lakes of a body, thousands of them, read from its lakes file (magic DSLK). Each is
/// laid in a hollow of the ground, looked for once for the whole body on the ground the game draws: the file says where and how high its water
/// stands, how deep it is, and four points of a line through it with its half width there. MarshCore makes a marsh with a depth of it.
///
/// The numbers of the file are the same on the server and on every player's machine, and so is all that comes from them (+ - * / and Math.Sqrt).
/// </summary>
internal sealed class LakeFile
{
    private const uint Magic = 0x4B4C5344;                            // "DSLK"
    private const int Version = 1, HeadB = 12, Points = 4, RecordB = 17 + 3 * Points;
    /// <summary>What one unit of the file stands for: along the lake, across it, in its depth (m).</summary>
    private const double AlongM = 2.0, AcrossM = 0.5, DeepM = 0.05;
    /// <summary>What the bays and points add to the line's own shape, at most (m): MarshCore bends a lake's plane that much.</summary>
    private const double BendM = 24.0;
    private readonly byte[] _b;

    public readonly int Count;
    /// <summary>One number for all the file says.</summary>
    public readonly long Print;

    public LakeFile(byte[] bytes)
    {
        if (bytes.Length < HeadB || BitConverter.ToUInt32(bytes, 0) != Magic || BitConverter.ToInt32(bytes, 4) != Version) throw new InvalidDataException("not a lakes file");
        Count = BitConverter.ToInt32(bytes, 8);
        if (Count < 0 || bytes.Length != HeadB + (long)Count * RecordB) throw new InvalidDataException("a lakes file cut short");
        _b = bytes;
        long h = Version;
        for (int i = 0; i + 8 <= bytes.Length; i += 8) h = MountainNoiseCore.HashI(h, BitConverter.ToInt32(bytes, i), BitConverter.ToInt32(bytes, i + 4), 43);
        for (int i = bytes.Length & ~7; i < bytes.Length; i++) h = MountainNoiseCore.HashI(h, bytes[i], 7, 43);
        Print = h;
    }

    /// <summary>Lake [param i], without its frame (MarshCore.Marsh.Turn).</summary>
    public MarshCore.Marsh Read(int i)
    {
        int at = HeadB + i * RecordB;
        var m = new MarshCore.Marsh { Cx = BitConverter.ToSingle(_b, at), Cy = BitConverter.ToSingle(_b, at + 4), Cz = BitConverter.ToSingle(_b, at + 8), Level = BitConverter.ToSingle(_b, at + 12),
            Lake = _b[at + 16] * DeepM, Stream = new double[3 * Points],
            Seed = MountainNoiseCore.HashI(BitConverter.ToInt32(_b, at), BitConverter.ToInt32(_b, at + 4), BitConverter.ToInt32(_b, at + 8), 47) & 0xFFFFFF };
        for (int k = 0; k < Points; k++)
        {
            double u = (sbyte)_b[at + 17 + 3 * k] * AlongM, v = (sbyte)_b[at + 18 + 3 * k] * AlongM, w = _b[at + 19 + 3 * k] * AcrossM;
            m.Stream[3 * k] = u; m.Stream[3 * k + 1] = v; m.Stream[3 * k + 2] = w;
            m.Water = Math.Max(m.Water, Math.Sqrt(u * u + v * v) + w + BendM);
        }
        return m;
    }
}
