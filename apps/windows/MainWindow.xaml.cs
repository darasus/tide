using Microsoft.Win32;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace Tide;

public partial class MainWindow : Window
{
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly Queue<ulong> down = new(), up = new();
    Options options;
    Engine? engine;
    Transfer[] all = [];
    string filter = "All";
    bool updating, closing;
    int pending;

    internal MainWindow(Options preferences)
    {
        options = preferences;
        InitializeComponent();
        timer.Tick += async (_, _) =>
        {
            if (!Edition.CanTransfer) { EndSession(); return; }
            Refresh();
            var update = await Edition.Tick();
            if (closing) return;
            if (update != null) Info.Text = update;
            if (!Edition.CanTransfer) EndSession();
        };
        Closed += (_, _) => { closing = true; timer.Stop(); engine?.Dispose(); };
    }

    void EndSession()
    {
        if (closing) return;
        timer.Stop();
        engine?.Dispose();
        engine = null;
        Workspace.IsEnabled = false;
        MessageBox.Show(this, "Your trial or online session ended. Reopen Tide to reconnect or activate.", "Tide", MessageBoxButton.OK, MessageBoxImage.Information);
        Close();
    }

    internal async Task Start(string[] args, string? sandbox)
    {
        Workspace.IsEnabled = false;
        var started = await Task.Run(() => new Engine(options, sandbox));
        if (closing) { started.Dispose(); return; }
        engine = started;
        Workspace.IsEnabled = true;
        Refresh();
        if (sandbox != null) return;
        Info.Text = Edition.Description;
        timer.Start();
        if (args.Length != 0) Import(args[0]);
    }

    static void Plot(Queue<ulong> values, System.Windows.Shapes.Polyline curve, ulong value)
    {
        while (values.Count < 60) values.Enqueue(0);
        values.Dequeue();
        values.Enqueue(value);
        double high = Math.Max(1UL, values.Max());
        curve.Points = new PointCollection(values.Select((v, i) => new Point(i * 82.0 / 59, 36 - 34 * v / high)));
    }

    void Refresh()
    {
        if (engine == null || closing) return;
        try
        {
            var next = engine.Snapshot();
            ulong rx = 0, tx = 0;
            foreach (var t in next) { rx += t.down_bps; tx += t.up_bps; }
            Down.Text = Transfer.Rate(rx);
            Up.Text = Transfer.Rate(tx);
            Peers.Text = next.Sum(t => t.peers).ToString();
            Plot(down, DownLine, rx);
            Plot(up, UpLine, tx);
            if (!next.SequenceEqual(all) || Count.Text.StartsWith("Starting")) { all = next; Display(); }
        }
        catch (Exception e) { Info.Text = e.Message; }
    }

    void Display()
    {
        if (!IsInitialized || Rows == null) return;
        var selected = (Rows.SelectedItem as Transfer)?.id;
        var visible = all.Where(t => (filter == "All" || t.status == filter || (filter == "Downloading" && t.status == "Starting"))
            && t.name.Contains(Search.Text.Trim(), StringComparison.OrdinalIgnoreCase)).ToArray();
        updating = true;
        Rows.ItemsSource = visible;
        Rows.SelectedItem = visible.FirstOrDefault(t => t.id == selected);
        updating = false;
        UpdateCommands();
        Count.Text = visible.Length == all.Length ? $"{all.Length} transfer{(all.Length == 1 ? "" : "s")}" : $"{visible.Length} of {all.Length} transfers";
        Empty.Visibility = visible.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        EmptyTitle.Text = all.Length == 0 ? "Your transfers will appear here" : "No matching transfers";
        EmptyHint.Text = all.Length == 0 ? "Drop a .torrent file here or paste a magnet link with Ctrl+V." : "Change your search or choose another filter.";
    }

    void Filter(object sender, RoutedEventArgs e) { filter = ((RadioButton)sender).Content as string ?? "All"; Display(); }
    void SearchChanged(object sender, TextChangedEventArgs e)
    {
        if (Prompt != null) Prompt.Visibility = Search.Text.Length == 0 ? Visibility.Visible : Visibility.Hidden;
        Display();
    }
    void Selected(object sender, SelectionChangedEventArgs e) { if (!updating) UpdateCommands(); }
    void UpdateCommands()
    {
        var t = Rows.SelectedItem as Transfer;
        Commands.IsEnabled = t != null;
        Toggle.Content = t?.status == "Paused" ? "Resume" : "Pause";
        Toggle.IsEnabled = t?.status is "Downloading" or "Seeding" or "Paused";
    }

    void Shortcut(object sender, KeyEventArgs e)
    {
        if (engine == null || !Workspace.IsEnabled) return;
        if (Keyboard.Modifiers == ModifierKeys.Control)
        {
            switch (e.Key)
            {
                case Key.O: OpenFile(this, e); break;
                case Key.F: Search.Focus(); Search.SelectAll(); break;
                case Key.L: AddMagnet(this, e); break;
                case Key.V when !Search.IsKeyboardFocused:
                    try { Magnet(Clipboard.GetText().Trim()); } catch (Exception ex) { Info.Text = ex.Message; }
                    break;
                default: return;
            }
        }
        else if (Rows.IsKeyboardFocusWithin && e.Key == Key.Delete) Remove(this, e);
        else if (Rows.IsKeyboardFocusWithin && e.Key == Key.Space && Toggle.IsEnabled) ToggleTransfer(this, e);
        else return;
        e.Handled = true;
    }

    void Dropped(object sender, DragEventArgs e)
    {
        if (engine == null) return;
        if (e.Data.GetData(DataFormats.FileDrop) is string[] files)
        {
            foreach (var file in files.Where(x => x.EndsWith(".torrent", StringComparison.OrdinalIgnoreCase))) Import(file);
        }
        else if (e.Data.GetData(DataFormats.UnicodeText) is string link) Magnet(link.Trim());
    }

    void OpenFile(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFileDialog { Filter = "Torrent files|*.torrent", Multiselect = true };
        if (dialog.ShowDialog(this) == true) foreach (var file in dialog.FileNames) Import(file);
    }

    void Import(string source)
    {
        if (source.StartsWith("magnet:", StringComparison.OrdinalIgnoreCase)) { Magnet(source); return; }
        if (!source.EndsWith(".torrent", StringComparison.OrdinalIgnoreCase)) { Info.Text = "Choose a .torrent file."; return; }
        Run(() => engine!.Add(source, options.Directory), "Adding torrent…");
    }

    void AddMagnet(object sender, RoutedEventArgs e) => Magnet("");
    void Magnet(string value)
    {
        var dialog = new Editor(this, "Add a magnet link", "Add transfer");
        var link = dialog.Field("Magnet link", value);
        dialog.Note("Download to " + options.Directory);
        dialog.Accept = () =>
        {
            var text = link.Text.Trim();
            if (!text.StartsWith("magnet:?", StringComparison.OrdinalIgnoreCase)) throw new ArgumentException("Paste a magnet link starting with magnet:?");
            Run(() => engine!.Add(text, options.Directory), "Fetching metadata…");
        };
        dialog.ShowDialog();
    }

    void Settings(object sender, RoutedEventArgs e)
    {
        var dialog = new Editor(this, "Settings", "Save changes");
        var folder = dialog.Field("Save new transfers to", options.Directory);
        dialog.ActionButton("Browse…", () =>
        {
            var picker = new OpenFolderDialog { InitialDirectory = options.Directory };
            if (picker.ShowDialog(dialog) == true) folder.Text = picker.FolderName;
        });
        var dl = dialog.Field("Download limit (KiB/s)", (options.Down / 1024).ToString());
        var ul = dialog.Field("Upload limit (KiB/s)", (options.Up / 1024).ToString());
        dialog.Note("Use 0 for unlimited speed. Other peers can see your IP address. Completed transfers keep seeding until paused.");
        var incoming = dialog.Check("Accept incoming connections on port 6881 after restart", options.Incoming);
        dialog.Note(Edition.Description);
        Edition.AddActions(dialog);
        dialog.Accept = () =>
        {
            static uint Limit(TextBox box) => uint.TryParse(box.Text, out var n) && n <= uint.MaxValue / 1024 ? n * 1024 : throw new ArgumentException("Enter a whole number between 0 and 4194303.");
            var path = folder.Text.Trim();
            if (!Path.IsPathFullyQualified(path)) throw new ArgumentException("Choose a full folder path.");
            var next = new Options(path, Limit(dl), Limit(ul), incoming.IsChecked == true);
            Directory.CreateDirectory(path);
            next.Save();
            options = next;
            engine!.Limits(options);
            Info.Text = "Settings saved.";
        };
        dialog.ShowDialog();
    }

    async void Run(Func<Task> action, string progress)
    {
        if (engine == null || closing || !Edition.CanTransfer) return;
        pending++;
        Info.Text = progress;
        try { await action(); if (!closing && pending == 1) Info.Text = ""; }
        catch (Exception ex) { if (!closing) Info.Text = ex.Message; }
        finally { pending--; if (!closing) Refresh(); }
    }

    void ToggleTransfer(object sender, RoutedEventArgs e)
    {
        if (Rows.SelectedItem is Transfer t) Run(() => engine!.Submit(new { action = t.status == "Paused" ? "resume" : "pause", t.id }), "Updating transfer…");
    }

    void Remove(object sender, RoutedEventArgs e)
    {
        if (Rows.SelectedItem is not Transfer t) return;
        var dialog = new Editor(this, "Remove transfer", "Remove");
        dialog.Note(t.name);
        dialog.Note("Your downloaded files will stay on disk.");
        dialog.Accept = () => Run(() => engine!.Submit(new { action = "remove", t.id, delete = false }), "Removing transfer…");
        dialog.ShowDialog();
    }

    void Reveal(object sender, RoutedEventArgs e)
    {
        if (Rows.SelectedItem is not Transfer t || !Path.IsPathFullyQualified(t.path)) return;
        try
        {
            var target = File.Exists(t.path) || Directory.Exists(t.path) ? t.path : options.Directory;
            Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"))
            {
                UseShellExecute = false,
                ArgumentList = { "/select,", target }
            });
        }
        catch (Exception ex) { Info.Text = ex.Message; }
    }

    internal async Task Smoke(string root)
    {
        if (engine == null || all.Length != 0) throw new Exception("Expected a fresh isolated session.");
        var file = Path.Combine(root, "test.torrent");
        await File.WriteAllTextAsync(file, "d4:infod6:lengthi1e4:name1:x12:piece lengthi16384e6:pieces20:01234567890123456789ee");
        await engine.Add(file, root).WaitAsync(TimeSpan.FromSeconds(30));
        for (int i = 0; i < 60 && engine.Snapshot().FirstOrDefault()?.status == "Starting"; i++) await Task.Delay(100);
        Refresh();
        var item = all.Single();
        if (item.name != "x" || Rows.Items.Count != 1) throw new Exception($"Import failed: name={item.name} state={item.status} rows={Rows.Items.Count} filter={filter} info={Info.Text} initialized={IsInitialized}");
        Rows.SelectedIndex = 0;
        Search.Text = "missing";
        if (Rows.Items.Count != 0) throw new Exception("Filter failed");
        Search.Clear();
        engine.Limits(options with { Down = 1024, Up = 1024 });
        await engine.Submit(new { action = "pause", item.id });
        if (engine.Snapshot().Single().status != "Paused") throw new Exception("Pause failed");
        Refresh();
        Rows.SelectedIndex = 0;
        Capture("Tide-Transfers.png");
        await engine.Submit(new { action = "resume", item.id });
        await engine.Submit(new { action = "remove", item.id, delete = false });
        Refresh();
        if (all.Length != 0) throw new Exception("Remove failed");
        Capture("Tide-Windows.png");
    }

    void Capture(string name)
    {
        UpdateLayout();
        var picture = new RenderTargetBitmap((int)Root.ActualWidth, (int)Root.ActualHeight, 96, 96, PixelFormats.Pbgra32);
        picture.Render(Root);
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(picture));
        using var output = File.Create(name);
        png.Save(output);
    }
}
