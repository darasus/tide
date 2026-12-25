using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace Tide;

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        bool smoke = args is ["--smoke-test"] or ["--smoke-test", "--trial"];
        if (smoke && Edition.Paid != (args.Length == 2)) return 2;
        string? temp = smoke ? Directory.CreateTempSubdirectory("TideTest-").FullName : null;
        using var mutex = new Mutex(true, smoke ? null : @"Local\Darasus.Tide.Windows", out bool first);
        if (!first) { MessageBox.Show("Tide is already open. Drop the file into that window to import it.", "Tide"); return 0; }
        try
        {
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            app.Startup += async (_, _) =>
            {
                try
                {
                    if (temp != null) await Edition.Smoke(temp);
                    if (temp == null && !File.Exists(Path.Combine(Options.Root, "settings.json")))
                    {
                        if (MessageBox.Show("Tide connects directly to other peers. Peers and trackers can see your IP address. Transfers can upload while downloading and continue seeding until you pause them. Only share content you have permission to distribute.\n\nStart Tide?", "Welcome to Tide", MessageBoxButton.OKCancel, MessageBoxImage.Information) != MessageBoxResult.OK)
                        {
                            app.Shutdown();
                            return;
                        }
                        Options.Read().Save();
                    }
                    var settings = temp == null ? Options.Read() : new Options(temp);
                    if (temp == null && !await Edition.AllowStart()) { app.Shutdown(); return; }
                    var window = new MainWindow(settings);
                    app.MainWindow = window;
                    window.Closed += async (_, _) =>
                    {
                        if (temp == null) await Edition.Release();
                        app.Shutdown();
                    };
                    window.Show();
                    await window.Start(args, temp);
                    if (temp != null)
                    {
                        await window.Smoke(temp);
                        window.Close();
                    }
                }
                catch (Exception ex)
                {
                    if (smoke) File.WriteAllText("smoke-error.txt", ex.ToString());
                    else
                    {
                        await Edition.Release();
                        MessageBox.Show(ex.Message, "Tide couldn't start", MessageBoxButton.OK, MessageBoxImage.Error);
                    }
                    app.Shutdown(1);
                }
            };
            return app.Run();
        }
        finally
        {
            if (temp != null)
            {
                try { Directory.Delete(temp, true); } catch (IOException) { }
            }
        }
    }
}

internal sealed class Editor : Window
{
    readonly StackPanel fields = new();
    readonly TextBlock error = new() { Foreground = Brushes.LightSalmon, TextWrapping = TextWrapping.Wrap };
    public Action? Accept { get; set; }

    public Editor(Window owner, string title, string submit)
    {
        Title = title;
        Owner = owner;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        Background = owner.Background;
        Foreground = Brushes.White;
        FontSize = 14;
        Width = 500;
        MaxHeight = SystemParameters.WorkArea.Height;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        Resources = owner.Resources;
        var body = new StackPanel { Margin = new Thickness(25) };
        body.Children.Add(new TextBlock { Text = title, FontWeight = FontWeights.SemiBold, FontSize = 23 });
        body.Children.Add(fields);
        body.Children.Add(error);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 20, 0, 0) };
        buttons.Children.Add(new Button { Content = "Cancel", IsCancel = true, Margin = new Thickness(0, 0, 10, 0) });
        var save = new Button { Content = submit, IsDefault = true, Style = (Style)FindResource("Primary") };
        save.Click += (_, _) =>
        {
            try { Accept?.Invoke(); DialogResult = true; }
            catch (Exception e) { error.Text = e.Message; }
        };
        buttons.Children.Add(save);
        body.Children.Add(buttons);
        Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }
    public void Note(string label) => fields.Children.Add(new TextBlock
    {
        Text = label,
        TextWrapping = TextWrapping.Wrap,
        Foreground = (Brush)FindResource("Hint"),
        Margin = new Thickness(0, 15, 0, 5)
    });
    public TextBox Field(string label, string value)
    {
        Note(label);
        var box = new TextBox { Text = value };
        System.Windows.Automation.AutomationProperties.SetName(box, label);
        if (fields.Children.Count == 1) Loaded += (_, _) => box.Focus();
        fields.Children.Add(box);
        return box;
    }
    public CheckBox Check(string label, bool value)
    {
        var box = new CheckBox { Content = label, Foreground = Foreground, IsChecked = value, Margin = new Thickness(0, 14, 0, 0) };
        fields.Children.Add(box);
        return box;
    }
    public void ActionButton(string label, Action action)
    {
        var button = new Button { Content = label, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 8, 0, 0) };
        button.Click += (_, _) => action();
        fields.Children.Add(button);
    }
}
