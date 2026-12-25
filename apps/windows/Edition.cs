using System.Diagnostics;
using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;

namespace Tide;

internal static class Edition
{
#if TIDE_STORE
    internal static readonly bool Paid = true;
#else
    internal static readonly bool Paid = false;
#endif
    static readonly HttpClient Client = new(new HttpClientHandler { AllowAutoRedirect = false })
    {
        BaseAddress = new Uri("https://itstide.com/"),
        Timeout = TimeSpan.FromSeconds(15)
    };
    static string KeyFile => Path.Combine(Options.Root, "activation.bin");
    static readonly Guid Session = Guid.NewGuid();
    static Guid device;
    static string? key;
    static DateTimeOffset trialEnd;
    // Monotonic time protects against wall-clock changes. UTC also covers system sleep.
    readonly record struct Deadline(long Ticks, DateTimeOffset Wall)
    {
        public static Deadline Now => new(Environment.TickCount64, DateTimeOffset.UtcNow);
        public Deadline After(int seconds) => new(Ticks + seconds * 1000L, Wall.AddSeconds(seconds));
        public bool Reached(Deadline now) => now.Ticks >= Ticks || now.Wall >= Wall;
    }
    static Deadline expiry, next;
    static int connected;
    static bool checking, closing;
    static readonly SemaphoreSlim Claims = new(1, 1);
    internal static bool Activated => key != null && !expiry.Reached(Deadline.Now);
    internal static bool CanTransfer => !Paid || Activated || (key == null && DateTimeOffset.UtcNow < trialEnd);
    internal static string Description => !Paid ? "Tide for Windows · Community build" :
        Activated ? $"Activated · {connected} of 5 devices connected" :
        $"Trial · {Math.Max(0, Math.Ceiling((trialEnd - DateTimeOffset.UtcNow).TotalDays))} days left";

    static string ReadOrCreate(string root, string name, string initial)
    {
        Directory.CreateDirectory(root);
        var file = Path.Combine(root, name);
        if (!File.Exists(file)) File.WriteAllText(file, initial);
        return File.ReadAllText(file);
    }

    internal static DateTimeOffset Trial(string root, DateTimeOffset now) =>
        DateTimeOffset.ParseExact(ReadOrCreate(root, "trial.txt", now.ToString("O")), "O",
            System.Globalization.CultureInfo.InvariantCulture).AddDays(14);

    static byte[] Protect(string value) => ProtectedData.Protect(Encoding.UTF8.GetBytes(value), null, DataProtectionScope.CurrentUser);
    static string Unprotect(byte[] value) => Encoding.UTF8.GetString(ProtectedData.Unprotect(value, null, DataProtectionScope.CurrentUser));

    internal static async Task<bool> AllowStart()
    {
        if (!Paid) return true;
        device = Guid.Parse(ReadOrCreate(Options.Root, "device-id", Guid.NewGuid().ToString()));
        trialEnd = Trial(Options.Root, DateTimeOffset.UtcNow);
        if (File.Exists(KeyFile))
        {
            try
            {
                var saved = Unprotect(File.ReadAllBytes(KeyFile));
                await Claim(saved, false);
                return true;
            }
            catch (Exception e)
            {
                MessageBox.Show(e.Message, "Tide activation", MessageBoxButton.OK, MessageBoxImage.Information);
                return Activate(null);
            }
        }
        return CanTransfer || Activate(null);
    }

    sealed record Lease(int connected, int limit, int leaseSeconds);
    sealed class Denied(string message) : Exception(message);
    static async Task<Lease> Call(string value, string action, CancellationToken cancel = default)
    {
        using var response = await Client.PostAsJsonAsync("api/devices", new { key = value, device, session = Session, action }, cancel);
        return await Parse(response, action, cancel);
    }

    static async Task<Lease> Parse(HttpResponseMessage response, string action, CancellationToken cancel = default)
    {
        if (response.StatusCode == HttpStatusCode.Conflict)
            throw new Denied(action == "claim" ? "All five devices are in use. Quit Tide on another device and try again." : "Your device session ended. Reopen Tide to reconnect.");
        if (response.StatusCode == HttpStatusCode.Forbidden)
            throw new Denied("This activation key is invalid or has been refunded.");
        response.EnsureSuccessStatusCode();
        var result = await response.Content.ReadFromJsonAsync<Lease>(cancel);
        if (result is not { limit: 5, leaseSeconds: 900, connected: >= 0 and <= 5 }) throw new InvalidDataException("Unexpected license response.");
        return result;
    }

    static void Renew(Deadline start, Lease lease)
    {
        connected = lease.connected;
        expiry = start.After(lease.leaseSeconds);
        next = start.After(300);
    }

    static async Task Claim(string input, bool save)
    {
        var value = input.Trim().ToUpperInvariant();
        if (!Regex.IsMatch(value, @"^TIDE(-[A-F0-9]{8}){4}$")) throw new ArgumentException("Enter the full activation key starting with TIDE-.");
        await Claims.WaitAsync();
        try
        {
            var start = Deadline.Now;
            var lease = await Call(value, "claim");
            try
            {
                if (save)
                {
                    File.WriteAllBytes(KeyFile + ".tmp", Protect(value));
                    File.Move(KeyFile + ".tmp", KeyFile, true);
                }
                key = value;
                Renew(start, lease);
            }
            catch
            {
                await Call(value, "release");
                throw;
            }
        }
        finally { Claims.Release(); }
    }

    internal static async Task<string?> Tick()
    {
        if (!Paid || closing || !CanTransfer || key == null || checking || !next.Reached(Deadline.Now)) return null;
        checking = true;
        var start = Deadline.Now;
        try
        {
            Renew(start, await Call(key, "renew"));
            return Description;
        }
        catch (Denied e) { expiry = default; return e.Message; }
        catch (Exception) { next = start.After(30); return "Offline. Reconnect within 15 minutes of the last successful check."; }
        finally { checking = false; }
    }

    internal static async Task Release()
    {
        closing = true;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(3));
        try
        {
            await Claims.WaitAsync(timeout.Token);
            try { if (key != null) await Call(key, "release", timeout.Token); }
            finally { Claims.Release(); }
        }
        catch (Exception) { /* The lease also expires on the server. */ }
    }

    static bool Activate(Window? owner)
    {
        var dialog = new Window
        {
            Width = 480,
            SizeToContent = SizeToContent.Height,
            Title = "Activate Tide",
            WindowStartupLocation = owner == null ? WindowStartupLocation.CenterScreen : WindowStartupLocation.CenterOwner,
            ResizeMode = ResizeMode.NoResize,
            Owner = owner,
            FontSize = 14
        };
        var body = new StackPanel { Margin = new Thickness(25) };
        dialog.Content = body;
        body.Children.Add(new TextBlock { Text = "Activate Tide", FontSize = 25, FontWeight = FontWeights.SemiBold });
        body.Children.Add(new TextBlock
        {
            Text = "Use one key on five devices across Mac and Windows. Start online. Tide checks every five minutes and releases your slot on quit or after 15 minutes offline.",
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 12, 0, 14)
        });
        var input = new PasswordBox { Padding = new Thickness(8), MaxLength = 60 };
        System.Windows.Automation.AutomationProperties.SetName(input, "Activation key");
        body.Children.Add(input);
        var feedback = new TextBlock { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 10) };
        body.Children.Add(feedback);
        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        body.Children.Add(actions);
        var submit = new Button { Content = "Activate", IsDefault = true, Padding = new Thickness(14, 7, 14, 7) };
        actions.Children.Add(submit);
        foreach (var (title, link) in new[] { ("Buy · €9.99", "buy"), ("Recover key", "recover") })
        {
            var button = new Button { Content = title, Margin = new Thickness(8, 0, 0, 0), Padding = submit.Padding };
            button.Click += (_, _) => Process.Start(new ProcessStartInfo("https://itstide.com/#" + link) { UseShellExecute = true });
            actions.Children.Add(button);
        }
        dialog.Closing += (_, e) => e.Cancel = !submit.IsEnabled;
        submit.Click += async (_, _) =>
        {
            submit.IsEnabled = false;
            feedback.Text = "Connecting…";
            try { await Claim(input.Password, true); submit.IsEnabled = true; dialog.DialogResult = true; }
            catch (Exception e) { feedback.Text = e.Message; submit.IsEnabled = true; }
        };
        dialog.Loaded += (_, _) => input.Focus();
        return dialog.ShowDialog() == true;
    }

    internal static void AddActions(Editor editor)
    {
        if (Paid && !Activated) editor.ActionButton("Activate Tide…", () => { if (Activate(editor)) editor.Note(Description); });
    }

    internal static async Task Smoke(string root)
    {
        var start = DateTimeOffset.UtcNow;
        if (Trial(root, start) != start.AddDays(14) || Trial(root, start.AddDays(17)) != start.AddDays(14))
            throw new Exception("Trial did not persist.");
        const string sample = "Tide secure storage check";
        if (Unprotect(Protect(sample)) != sample) throw new Exception("Windows protected storage failed.");
        using var success = new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = JsonContent.Create(new { connected = 5, limit = 5, leaseSeconds = 900 })
        };
        var first = Deadline.Now;
        Renew(first, await Parse(success, "claim"));
        if (connected != 5 || next.Reached(first.After(299)) || !next.Reached(first.After(300))
            || expiry.Reached(first.After(899)) || !expiry.Reached(first.After(900))
            || !expiry.Reached(first with { Wall = first.Wall.AddMinutes(16) })
            || !expiry.Reached(first with { Ticks = first.Ticks + 900_000 }))
            throw new Exception("Incorrect session deadlines.");
        foreach (var status in new[] { HttpStatusCode.Conflict, HttpStatusCode.Forbidden })
        {
            using var denial = new HttpResponseMessage(status);
            try { await Parse(denial, "claim"); throw new Exception("Accepted a denied session."); }
            catch (Denied) { }
        }
    }
}
