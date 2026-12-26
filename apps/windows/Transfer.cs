using System.ComponentModel;
using System.Windows;
using System.Windows.Media;

namespace Tide;

// Keep a row and its controls alive while stats change underneath it.
internal sealed class TransferRow(Transfer item) : INotifyPropertyChanged
{
    public Transfer Item { get; private set; } = item;
    public event PropertyChangedEventHandler? PropertyChanged;
    public void Update(Transfer next)
    {
        if (next == Item) return;
        Item = next;
        PropertyChanged?.Invoke(this, new(nameof(Item)));
    }
}

internal sealed record Transfer(string id, string name, string status, ulong done_bytes, ulong total_bytes,
    ulong down_bps, ulong up_bps, int peers, string? error, string path)
{
    internal bool Finished => total_bytes > 0 && done_bytes >= total_bytes;
    public double Fraction => total_bytes == 0 ? 0 : Math.Min(1, (double)done_bytes / total_bytes);
    public string State => status switch
    {
        "Paused" => $"Paused · {Fraction * 100:0}%",
        "Downloading" => $"{Fraction * 100:0}%",
        "Seeding" => "↑ Seeding",
        _ => status
    };
    public bool ToggleEnabled => status is "Paused" or "Seeding" or "Downloading";
    public string ToggleLabel => status == "Paused" ? "Resume" : "Pause";
    public string ToggleShape => status == "Paused" ? "M0 0L11 6L0 12Z" : "M0 0H4V12H0Z M7 0H11V12H7Z";
    public Brush Tint => (Brush)Application.Current.MainWindow.FindResource(status switch
    {
        "Paused" => "Ink",
        "Seeding" => "Upload",
        "Error" => "Error",
        _ => "Download"
    });
    public string Glyph => Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".mov" or ".mp4" or ".mkv" or ".avi" or ".webm" => "\uE714",
        ".zip" or ".rar" or ".tar" or ".gz" or ".7z" => "\uE7B8",
        ".iso" or ".dmg" => "\uE958",
        ".mp3" or ".aac" or ".flac" or ".wav" => "\uE8D6",
        "" => "\uE8B7",
        _ => "\uE8A5"
    };

    public string Details
    {
        get
        {
            if (error != null) return error;
            var parts = new List<string> { Finished ? Bytes(total_bytes) : $"{Bytes(done_bytes)} of {Bytes(total_bytes)}" };
            if (down_bps > 0 && done_bytes < total_bytes)
            {
                var seconds = (total_bytes - done_bytes) / down_bps;
                parts.Add((seconds switch
                {
                    < 60 => $"{seconds}s",
                    < 3600 => $"{seconds / 60}m",
                    < 86400 => $"{seconds / 3600}h {seconds / 60 % 60}m",
                    _ => $"{seconds / 86400}d"
                }) + " left");
            }
            if (status == "Downloading") parts.Add("↓ " + Rate(down_bps));
            if (status == "Seeding" || up_bps > 0) parts.Add("↑ " + Rate(up_bps));
            if (status is "Downloading" or "Seeding") parts.Add(peers == 1 ? "1 peer" : $"{peers} peers");
            return string.Join("  ·  ", parts);
        }
    }
    public static string Rate(ulong n) => Bytes(n) + "/s";
    static string Bytes(ulong n)
    {
        string[] units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"];
        double value = n;
        int i = 0;
        while (value >= 1000 && i < units.Length - 1) { value /= 1000; i++; }
        return (value < 100 ? $"{value:0.#}" : $"{value:0}") + " " + units[i];
    }
}
