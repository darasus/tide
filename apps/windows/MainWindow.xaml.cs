using Microsoft.Win32;
using System.Collections.ObjectModel;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace Tide;

public partial class MainWindow : Window
{
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(500) };
    readonly DispatcherTimer dismiss = new() { Interval = TimeSpan.FromSeconds(4) };
    readonly ObservableCollection<TransferRow> rows = [];
    readonly HashSet<string> busy = [], manualSeeding = [];
    Options options;
    Engine? engine;
    Transfer[] all = [];
    string filter = "All";
    bool closing, starting;
    int pending;

    internal MainWindow(Options preferences)
    {
        options = preferences;
        InitializeComponent();
        ApplyTheme(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
            "AppsUseLightTheme", 1) is 0);
        Rows.ItemsSource = rows;
        dismiss.Tick += (_, _) => { dismiss.Stop(); Notice.Visibility = Visibility.Collapsed; };
        timer.Tick += async (_, _) =>
        {
            if (!Edition.CanTransfer) { EndSession(); return; }
            Refresh(true);
            var update = await Edition.Tick();
            if (closing || update == null) return;
            if (!Edition.CanTransfer) { EndSession(update); return; }
            LicenseError.Text = update == Edition.Description ? "" : update;
            LicenseInfo();
        };
        Closed += (_, _) => { closing = true; timer.Stop(); dismiss.Stop(); engine?.Dispose(); };
    }

    static Visibility ShowIf(bool value) => value ? Visibility.Visible : Visibility.Collapsed;

    void ApplyTheme(bool dark)
    {
        Color ColorOf(string hex) => (Color)ColorConverter.ConvertFromString("#" + hex);
        void Set(string name, string light, string night) => Resources[name] = new SolidColorBrush(ColorOf(dark ? night : light));
        Resources["Sky"] = new LinearGradientBrush(ColorOf(dark ? "131C2B" : "F9FBFF"), ColorOf(dark ? "061431" : "D6EBFF"), 90);
        Set("Surface", "FFFFFF", "202D43");
        Set("Ink", "141C29", "F7FAFF");
        Set("Glass", "EBFFFFFF", "EB202D43");
        Set("Chip", "190F2440", "20FFFFFF");
        Set("Track", "290F2440", "29FFFFFF");
        Set("Rim", "220D2440", "26FFFFFF");
        Set("Download", "00479E", "75CFFF");
        Set("Upload", "00573D", "63F0C7");
        Set("Error", "A61717", "FFA8A1");
    }

    void ResizeContent(object sender, SizeChangedEventArgs e)
    {
        var compact = e.NewSize.Width < 580;
        var small = e.NewSize.Height < 380;
        var low = e.NewSize.Height < 410;
        Swell.Height = Math.Min(260, e.NewSize.Height * .35);
        Rows.Tag = ShowIf(!compact);
        List.Margin = new Thickness(compact ? 12 : 20, 5, compact ? 12 : 20, 0);
        ListHeader.Margin = new Thickness(3, small ? 9 : 14, 3, small ? 9 : 14);
        UpLine.Height = DownLine.Height = small ? 15 : 43;
        Up.FontSize = Down.FontSize = small ? 15 : 19;
        UpCard.Padding = DownCard.Padding = new Thickness(14, small ? 8 : 12, 14, small ? 8 : 12);
        Art.Height = low ? 86 : 148;
        EmptyTitle.FontSize = low ? 22 : 27;
        Empty.Margin = new Thickness(0, 0, 0, low ? 24 : 62);
        AddButtons.Margin = new Thickness(0, low ? 11 : 22, 0, 0);
    }

    void Notify(string message)
    {
        dismiss.Stop();
        Info.Text = message;
        Notice.Visibility = ShowIf(message.Length != 0);
        if (message.Length != 0) dismiss.Start();
    }

    internal async Task Start(string[] args, string? sandbox)
    {
        launchArgs = args;
        isolated = sandbox != null;
        review = !isolated && Options.FirstRun;
        InitializeOptions();
        if (review || !Edition.CanTransfer)
        {
            LicenseError.Text = Edition.StartupError ?? "";
            Navigation(true);
            if (Edition.CanTransfer) timer.Start();
            return;
        }
        await OpenEngine(sandbox);
    }

    async Task OpenEngine(string? sandbox)
    {
        if (starting || !Edition.CanTransfer || engine != null) return;
        starting = true;
        Workspace.IsEnabled = false;
        try
        {
            var started = await Task.Run(() => new Engine(options, sandbox));
            if (closing || !Edition.CanTransfer) { started.Dispose(); return; }
            engine = started;
            review = false;
            Navigation(false);
            Refresh(true);
            if (isolated) return;
            timer.Start();
            foreach (var input in launchArgs) Import(input);
            launchArgs = [];
        }
        finally { starting = false; Workspace.IsEnabled = true; }
    }

    void EndSession(string? message = null)
    {
        timer.Stop();
        engine?.Dispose();
        engine = null;
        all = [];
        rows.Clear();
        LicenseError.Text = message ?? "Your trial or online session ended. Reconnect or activate to continue.";
        Navigation(true);
    }

    void Refresh(bool sample = false)
    {
        if (engine == null || closing) return;
        try
        {
            var next = engine.Snapshot();
            if (!next.SequenceEqual(all)) { all = next; Display(); }
            if (sample)
            {
                ulong rx = 0, tx = 0;
                foreach (var t in all) { rx += t.down_bps; tx += t.up_bps; }
                Down.Text = Transfer.Rate(rx);
                Up.Text = Transfer.Rate(tx);
                DownLine.Sample(all.Length == 0 ? null : rx);
                UpLine.Sample(all.Length == 0 ? null : tx);
                if (options.KeepSeeding) manualSeeding.Clear();
                else
                {
                    manualSeeding.IntersectWith(all.Where(t => t.status is "Seeding" or "Starting" || busy.Contains(t.id)).Select(t => t.id));
                    foreach (var t in all.Where(t => t.status == "Seeding" && !manualSeeding.Contains(t.id)))
                        Command(t, "pause");
                }
            }
        }
        catch (Exception e) { Notify(e.Message); }
    }

    void Display()
    {
        if (all.Length == 0) filter = "All";
        Empty.Visibility = ShowIf(all.Length == 0);
        List.Visibility = ShowIf(all.Length != 0);
        Swell.Opacity = Preferences.IsVisible ? (review ? .25 : .5) : all.Length == 0 ? .94 : .62;
        var visible = all.Where(t => filter == "All" || t.status == filter || (filter == "Downloading" && t.status == "Starting")).ToArray();
        for (int i = 0; i < visible.Length; i++)
        {
            if (i == rows.Count || rows[i].Item.id != visible[i].id) rows.Insert(i, new TransferRow(visible[i]));
            else rows[i].Update(visible[i]);
        }
        while (rows.Count > visible.Length) rows.RemoveAt(rows.Count - 1);
        Count.Text = filter == "All" ? all.Length.ToString() : $"{visible.Length} of {all.Length}";
        FilterTitle.Text = filter == "All" ? "Filter" : filter;
        FilterButton.SetResourceReference(ForegroundProperty, filter == "All" ? "Ink" : "Download");
        NoMatches.Visibility = ShowIf(visible.Length == 0);
        NoMatchesTitle.Text = $"No {filter.ToLowerInvariant()} transfers";
    }

    void OpenFilter(object sender, RoutedEventArgs e)
    {
        var menu = FilterButton.ContextMenu;
        foreach (MenuItem item in menu.Items) item.IsChecked = (string)item.Header == filter;
        menu.PlacementTarget = FilterButton;
        menu.Placement = PlacementMode.Bottom;
        menu.IsOpen = true;
    }
    void Filter(object sender, RoutedEventArgs e) { filter = (string)((MenuItem)sender).Header; Display(); }
    void ResetFilter(object sender, RoutedEventArgs e) { filter = "All"; Display(); }

    void Shortcut(object sender, KeyEventArgs e)
    {
        if (KeyBox.IsKeyboardFocusWithin && e.Key != Key.Escape) return;
        if (e.Key == Key.Escape && Preferences.IsVisible && engine != null) Navigation(false);
        else if (engine == null || !Workspace.IsEnabled) return;
        else if (e.SystemKey == Key.F && Home.IsVisible)
        {
            Home.ContextMenu.PlacementTarget = Home;
            Home.ContextMenu.Placement = PlacementMode.Top;
            Home.ContextMenu.IsOpen = true;
        }
        else if (Keyboard.Modifiers == ModifierKeys.Control)
        {
            switch (e.Key)
            {
                case Key.O: OpenFile(this, e); break;
                case Key.V: Paste(this, e); break;
                case Key.OemComma: Navigation(true); break;
                case Key.D1: Navigation(false); break;
                default: return;
            }
        }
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
        else if (e.Data.GetData(DataFormats.UnicodeText) is string text) PasteText(text);
    }

    void Paste(object sender, RoutedEventArgs e)
    {
        try { PasteText(Clipboard.GetText()); } catch (Exception ex) { Notify(ex.Message); }
    }
    void PasteText(string text)
    {
        var links = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
            .Where(s => s.StartsWith("magnet:?", StringComparison.OrdinalIgnoreCase)).ToArray();
        if (links.Length == 0) Notify("No magnet link on the clipboard.");
        foreach (var link in links) Import(link);
    }
    void OpenFile(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFileDialog { Filter = "Torrent files|*.torrent", Multiselect = true };
        if (dialog.ShowDialog(this) == true) foreach (var file in dialog.FileNames) Import(file);
    }
    async void Import(string source)
    {
        if (engine == null || !Edition.CanTransfer) return;
        Navigation(false);
        pending++;
        Notify(pending == 1 ? "Adding transfer…" : $"Adding {pending} transfers…");
        dismiss.Stop();
        try { await engine.Add(source, options.Directory); }
        catch (Exception ex) { Notify(ex.Message); }
        finally
        {
            pending--;
            if (pending == 0 && !dismiss.IsEnabled) Notify("");
            Refresh();
        }
    }

    static Transfer? Target(object sender) => sender switch
    {
        Button { DataContext: TransferRow r } => r.Item,
        MenuItem { Tag: Transfer t } => t,
        _ => null
    };
    void RowMenuOpening(object sender, ContextMenuEventArgs e)
    {
        if (sender is not Border { Tag: Transfer t } row) return;
        foreach (var control in row.ContextMenu.Items.OfType<MenuItem>()) control.Tag = t;
        var toggle = (MenuItem)row.ContextMenu.Items[0];
        toggle.Header = t.ToggleLabel;
        toggle.IsEnabled = t.ToggleEnabled;
    }
    void ToggleTransfer(object sender, RoutedEventArgs e)
    {
        if (Target(sender) is { ToggleEnabled: true } t) Command(t, t.status == "Paused" ? "resume" : "pause");
    }
    void Remove(object sender, RoutedEventArgs e)
    {
        if (Target(sender) is not Transfer t) return;
        if (Keyboard.Modifiers.HasFlag(ModifierKeys.Alt)) DeleteFiles(sender, e);
        else Command(t, "remove");
    }
    void DeleteFiles(object sender, RoutedEventArgs e)
    {
        if (Target(sender) is Transfer t && MessageBox.Show(this,
           "This removes the transfer and permanently deletes its downloaded files.",
           $"Delete “{t.name}”?", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) == MessageBoxResult.Yes)
            Command(t, "remove", true);
    }
    async void Command(Transfer t, string action, bool delete = false)
    {
        if (engine == null || !Edition.CanTransfer || !busy.Add(t.id)) return;
        if (action == "resume" && t.Finished) manualSeeding.Add(t.id);
        else manualSeeding.Remove(t.id);
        try { await engine.Submit(new { action, t.id, delete }); }
        catch (Exception e) { manualSeeding.Remove(t.id); Notify(e.Message); }
        finally { busy.Remove(t.id); Refresh(); }
    }

    void OpenFolder(object sender, RoutedEventArgs e) => Explore(null);
    void Reveal(object sender, RoutedEventArgs e) { if (Target(sender) is Transfer t) Explore(t.path); }
    void Explore(string? path)
    {
        try
        {
            var start = new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe")) { UseShellExecute = false };
            if (Path.IsPathFullyQualified(path ?? "") && (File.Exists(path) || Directory.Exists(path)))
            {
                start.ArgumentList.Add("/select,");
                start.ArgumentList.Add(path!);
            }
            else start.ArgumentList.Add(options.Directory);
            Process.Start(start);
        }
        catch (Exception e) { Notify(e.Message); }
    }
}
