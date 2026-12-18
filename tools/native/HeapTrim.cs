using System;
using System.Runtime.InteropServices;
using Godot;

/// <summary>
/// Hands the memory the C allocator keeps after a free back to the system (glibc's malloc_trim).
///
/// glibc returns freed memory to the system only from the top of each heap. What is freed in the
/// middle (the nodes of the props that went back to sleep when the players left, the dictionaries of a
/// zone hand-over...) stays mapped and counted in the process's RSS, reused by later allocations but
/// never given back: the dedicated server's RSS follows its own high-water mark. Measured with
/// test/perf/server_memory_soak (2026-12-02): after 12 players left, RSS 1727 MiB while Godot's own
/// tracked allocations had come back down, and malloc_trim(0) gave back 230 MiB. MALLOC_ARENA_MAX=2
/// changed nothing (the free memory is inside the heaps, not spread over arenas), and an allocator
/// preloaded in its place (jemalloc) aborts at start ("free(): invalid size").
///
/// Linux (glibc) only: elsewhere every method answers -1 and does nothing. Thread-safe, but every call
/// holds each arena's lock while it walks that arena's free chunks, and a thread allocating meanwhile
/// waits: 5-75 ms for mallinfo2, 10-60 ms for a trim on the soak's server. Call from a worker, rarely
/// (server/heap_trimmer.gd trims once per departure, never on a timer).
/// </summary>
public partial class HeapTrim : RefCounted
{
    [StructLayout(LayoutKind.Sequential)]
    private struct MallInfo2
    {
        public UIntPtr Arena;
        public UIntPtr Ordblks;
        public UIntPtr Smblks;
        public UIntPtr Hblks;
        public UIntPtr Hblkhd;
        public UIntPtr Usmblks;
        public UIntPtr Fsmblks;
        public UIntPtr Uordblks;
        public UIntPtr Fordblks;
        public UIntPtr Keepcost;
    }

    [DllImport("libc.so.6", EntryPoint = "mallinfo2")]
    private static extern MallInfo2 NativeMallInfo2();

    [DllImport("libc.so.6", EntryPoint = "malloc_trim")]
    private static extern int NativeMallocTrim(UIntPtr pad);

    /// <summary>
    /// Bytes the allocator holds free inside its heaps (mallinfo2 fordblks, all arenas): what a trim
    /// could give back at most. -1 off Linux, or on a libc without mallinfo2 (glibc older than 2.33).
    /// </summary>
    public long FreeBytes()
    {
        if (!OperatingSystem.IsLinux())
        {
            return -1;
        }
        try
        {
            return (long)NativeMallInfo2().Fordblks;
        }
        catch (Exception)
        {
            return -1;
        }
    }

    /// <summary>
    /// Bytes handed out by malloc and not freed yet (mallinfo2 uordblks + hblkhd, the mmapped big
    /// blocks): Godot's own allocations and every native library's. The rest of the RSS is the free
    /// memory above, the .NET heap, code and stacks. -1 where FreeBytes is -1.
    /// </summary>
    public long UsedBytes()
    {
        if (!OperatingSystem.IsLinux())
        {
            return -1;
        }
        try
        {
            MallInfo2 info = NativeMallInfo2();
            return (long)info.Uordblks + (long)info.Hblkhd;
        }
        catch (Exception)
        {
            return -1;
        }
    }

    /// <summary>
    /// malloc_trim(0): every free page of every heap given back to the system. Returns how long it took,
    /// in microseconds, or -1 when there is nothing to call (not Linux, not glibc).
    /// </summary>
    public long Trim()
    {
        if (!OperatingSystem.IsLinux())
        {
            return -1;
        }
        try
        {
            long t0 = System.Diagnostics.Stopwatch.GetTimestamp();
            NativeMallocTrim(UIntPtr.Zero);
            long t1 = System.Diagnostics.Stopwatch.GetTimestamp();
            return (t1 - t0) * 1_000_000 / System.Diagnostics.Stopwatch.Frequency;
        }
        catch (Exception)
        {
            return -1;
        }
    }
}
