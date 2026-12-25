using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Win32.SafeHandles;

namespace Tide;

internal sealed record Options(string Directory, uint Down = 0, uint Up = 0, bool Incoming = false, ushort Port = 6881)
{
    internal static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Tide");
    static string FileName => Path.Combine(Root, "settings.json");

    internal static Options Read()
    {
        if (File.Exists(FileName))
            return JsonSerializer.Deserialize<Options>(File.ReadAllText(FileName)) ?? throw new InvalidDataException("Invalid preferences");
        return new Options(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads", "Tide"));
    }

    internal void Save()
    {
        System.IO.Directory.CreateDirectory(Root);
        File.WriteAllText(FileName + ".tmp", JsonSerializer.Serialize(this));
        File.Move(FileName + ".tmp", FileName, true);
    }
}

internal sealed record Transfer(string id, string name, string status, ulong done_bytes, ulong total_bytes,
    ulong down_bps, ulong up_bps, int peers, string? error, string path)
{
    public double Progress => total_bytes == 0 ? 0 : Math.Min(100, done_bytes * 100.0 / total_bytes);
    public string Size => $"{Bytes(done_bytes)} of {Bytes(total_bytes)}";
    public string Percent => $"{Progress:0.#}%";
    public string Down => Rate(down_bps);
    public string Up => Rate(up_bps);
    public string State => status == "Starting" ? "Checking" : status;
    public string Color => status switch
    {
        "Seeding" => "#59DFBC",
        "Paused" => "#9FADCA",
        "Error" => "#FF948C",
        _ => "#70BEFF"
    };
    public static string Rate(ulong n) => Bytes(n) + "/s";
    public static string Bytes(ulong n)
    {
        string[] units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"];
        double amount = n;
        int index = 0;
        while (amount >= 1024 && index < units.Length - 1) { amount /= 1024; index++; }
        return $"{amount:0.#} {units[index]}";
    }
}

// One owner per process. Retain the native handle until each Rust callback has returned.
internal sealed class Engine : SafeHandleZeroOrMinusOneIsInvalid
{
    const string Library = "tide_engine";
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate void Callback(nint context, nint error);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    static extern nint tide_open([MarshalAs(UnmanagedType.LPUTF8Str)] string config, out nint error);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    static extern void tide_close(nint handle);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    static extern nint tide_snapshot(Engine engine);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    static extern void tide_free(nint text);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    static extern void tide_limits(Engine engine, uint down, uint up);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    static extern void tide_submit(Engine engine, [MarshalAs(UnmanagedType.LPUTF8Str)] string json, nint context, Callback done);

    internal Engine(Options options, string? sandbox = null) : base(true)
    {
        Directory.CreateDirectory(options.Directory);
        var config = JsonSerializer.Serialize(new
        {
            download_dir = options.Directory,
            download_limit = options.Down,
            upload_limit = options.Up,
            accept_incoming = options.Incoming,
            port = options.Port,
            isolated_root = sandbox
        });
        var ptr = tide_open(config, out var error);
        if (ptr == 0) throw new InvalidOperationException(Take(error));
        SetHandle(ptr);
    }

    static string Take(nint ptr)
    {
        if (ptr == 0) throw new InvalidOperationException("No response from the transfer engine.");
        try { return Marshal.PtrToStringUTF8(ptr)!; }
        finally { tide_free(ptr); }
    }

    protected override bool ReleaseHandle() { tide_close(handle); return true; }
    internal Transfer[] Snapshot() => JsonSerializer.Deserialize<Transfer[]>(Take(tide_snapshot(this))) ?? [];
    internal void Limits(Options options) => tide_limits(this, options.Down, options.Up);

    static readonly Callback Finish = (context, error) =>
    {
        var handle = GCHandle.FromIntPtr(context);
        var completion = (TaskCompletionSource)handle.Target!;
        handle.Free();
        if (error == 0) completion.TrySetResult();
        else completion.TrySetException(new InvalidOperationException(Marshal.PtrToStringUTF8(error)));
    };

    internal async Task Submit(object command)
    {
        var json = JsonSerializer.Serialize(command);
        bool retained = false;
        DangerousAddRef(ref retained);
        try
        {
            var task = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var context = GCHandle.Alloc(task);
            try { tide_submit(this, json, GCHandle.ToIntPtr(context), Finish); }
            catch { context.Free(); throw; }
            await task.Task.ConfigureAwait(false);
        }
        finally { if (retained) DangerousRelease(); }
    }

    internal Task Add(string source, string folder)
    {
        source = source.Trim();
        bool remote = source.StartsWith("magnet:?", StringComparison.OrdinalIgnoreCase);
        if (!remote && (!source.EndsWith(".torrent", StringComparison.OrdinalIgnoreCase)
                        || !Path.IsPathFullyQualified(source) || !File.Exists(source)))
            throw new InvalidDataException("Choose a local .torrent file or paste a magnet link.");
        if (remote && !source.Contains("xt=urn:btih:", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("The magnet link is missing a BitTorrent info hash.");
        return Submit(new { action = "add", source, folder, remote });
    }
}
