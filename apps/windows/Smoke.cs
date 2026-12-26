using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Tide;

public partial class MainWindow
{
    static IEnumerable<T> Descendants<T>(DependencyObject root) where T : DependencyObject
    {
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is T match) yield return match;
            foreach (var nested in Descendants<T>(child)) yield return nested;
        }
    }

    internal async Task Smoke(string root)
    {
        if (engine == null || all.Length != 0 || !isolated) throw new Exception("Expected a fresh isolated session.");
        Program.SetTheme(true);
        await LayoutReady();
        if (!Empty.IsVisible || List.IsVisible || Descendants<Button>(Empty).Count() != 2)
            throw new Exception("Expected the two empty-state actions.");
        foreach (var button in Descendants<Button>(Empty))
        {
            var border = Descendants<Border>(button).First();
            if (border.CornerRadius.TopLeft > 6 || button.ActualHeight < 28)
                throw new Exception("Expected a Windows-style action button.");
        }
        Capture("Tide-Windows.png");
        Program.SetTheme(false);
        await LayoutReady();
        Capture("Tide-Light.png");
        Program.SetTheme(true);
        await LayoutReady();
        Gear.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        await LayoutReady();
        if (!Back.IsVisible || Home.IsVisible || !Downloads.IsVisible) throw new Exception($"Settings navigation failed. Back={Back.IsVisible} home={Home.IsVisible} downloads={Downloads.IsVisible} size={Preferences.ActualHeight}");
        Capture("Tide-Settings.png");
        DownLimit.IsDropDownOpen = true;
        await LayoutReady();
        DownLimit.SelectedIndex = 1;
        DownLimit.IsDropDownOpen = false;
        if (options.Down != 1_000_000) throw new Exception("Download preset failed.");
        DownLimit.SelectedIndex = 0;
        Seeding.IsChecked = false;
        ChangeOptions(Seeding, new RoutedEventArgs());
        if (options.KeepSeeding) throw new Exception("Sharing toggle failed.");
        Program.SetTheme(false);
        review = true;
        Navigation(true);
        await LayoutReady();
        void CheckReview()
        {
            var top = StartButton.TranslatePoint(new Point(), Root).Y;
            if (Swell.IsVisible || !StartButton.IsVisible || top < Preferences.TranslatePoint(new Point(), Root).Y + Preferences.ActualHeight ||
                top + StartButton.ActualHeight > Root.ActualHeight)
                throw new Exception("First-run actions must stay visible below the scrolling content.");
        }
        CheckReview();
        Capture("Tide-Review.png");
        var size = new Size(Width, Height);
        Width = MinWidth; Height = MinHeight;
        await LayoutReady();
        CheckReview();
        Width = size.Width; Height = size.Height;
        await LayoutReady();
        review = false;
        Program.SetTheme(true);
        Navigation(true);
        Back.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        await LayoutReady();
        var file = Path.Combine(root, "test.torrent");
        const string name = "Tide Sample.iso";
        await File.WriteAllTextAsync(file, $"d4:infod6:lengthi1e4:name{name.Length}:{name}12:piece lengthi16384e6:pieces20:01234567890123456789ee");
        await engine.Add(file, root).WaitAsync(TimeSpan.FromSeconds(30));
        for (int i = 0; i < 60 && engine.Snapshot().FirstOrDefault()?.status == "Starting"; i++) await Task.Delay(100);
        Refresh(true);
        await LayoutReady();
        var item = all.Single();
        if (item.name != name || Rows.Items.Count != 1 || !List.IsVisible || Empty.IsVisible) throw new Exception("Import failed");
        Filter(FilterButton.ContextMenu.Items[2], new RoutedEventArgs());
        await LayoutReady();
        if (rows.Count != 0 || !NoMatches.IsVisible) throw new Exception("Filter failed");
        ResetFilter(this, new RoutedEventArgs());
        engine.Limits(options with { Down = 1024, Up = 1024 });

        async Task ClickRow(int index)
        {
            await LayoutReady();
            var actions = Descendants<Button>(Rows).ToArray();
            if (actions.Length != 3 || Target(actions[index])?.id != item.id) throw new Exception("Expected three transfer actions on the row.");
            actions[index].RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            for (int i = 0; i < 100 && busy.Count > 0; i++) await Task.Delay(50);
            Refresh(true);
        }
        await ClickRow(0);
        if (all.Single().status != "Paused") throw new Exception("Row pause failed");
        Capture("Tide-Transfers.png");
        Width = 440; Height = 340;
        await LayoutReady();
        if (Rows.Tag is not Visibility.Collapsed) throw new Exception("Compact row failed");
        Capture("Tide-Compact.png");
        await ClickRow(0);
        if (all.Single().status == "Paused") throw new Exception("Row resume failed");
        await ClickRow(2);
        await LayoutReady();
        if (all.Length != 0 || !Empty.IsVisible || !File.Exists(file)) throw new Exception("Remove failed");
    }

    // A collapsed ScrollViewer creates its content presenter on the next layout pass.
    async Task LayoutReady() =>
        await Dispatcher.InvokeAsync(UpdateLayout, System.Windows.Threading.DispatcherPriority.ApplicationIdle);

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
