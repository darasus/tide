using Microsoft.Win32;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace Tide;

public partial class MainWindow
{
    bool review, isolated, initializing, activating;
    string[] launchArgs = [];
    void Navigation(bool settings)
    {
        if (!settings && engine == null) return;
        Title = settings && !review ? "Settings" : "Tide";
        Home.Visibility = ShowIf(!settings);
        Preferences.Visibility = ShowIf(settings);
        Back.Visibility = ShowIf(settings && !review && engine != null);
        Gear.Visibility = ShowIf(!settings);
        Review.Visibility = ReviewActions.Visibility = ShowIf(review);
        Downloads.Visibility = AppSummary.Visibility = ShowIf(!review && engine != null);
        Sharing.Visibility = ShowIf(review || engine != null);
        PortHint.Text = $"Ask your router to forward port {options.Port} via UPnP." + (review ? "" : " Restart to apply changes.");
        if (settings) Preferences.ScrollToHome();
        else KeyBox.Clear();
        LicenseInfo();
        Display();
    }

    void LicenseInfo()
    {
        var active = Edition.Activated;
        var paid = Edition.Paid;
        EditionLabel.Text = paid ? Edition.Description : "Built from source";
        LicenseTitle.Visibility = ShowIf(paid && !review && engine != null);
        LicensePanel.Visibility = ShowIf(paid && (!review || !active));
        Buy.Visibility = Activation.Visibility = ShowIf(!active);
        TrialLink.Visibility = ShowIf(Home.Visibility == Visibility.Visible && paid && !active);
        SeatStatus.Text = active ? Edition.Description + " · Checked every five minutes" : "One key for up to five devices at once.";
        LicenseStatus.Text = active ? "Tide is activated on this PC" : Edition.TrialStatus;
        StartButton.IsEnabled = Edition.CanTransfer && !activating;
        Reconnect.Visibility = ShowIf(paid && !isolated && Edition.CanReconnect);
    }

    void Settings(object sender, RoutedEventArgs e) => Navigation(true);
    void ShowTransfers(object sender, RoutedEventArgs e) => Navigation(false);
    void Quit(object sender, RoutedEventArgs e) => Close();

    void InitializeOptions()
    {
        initializing = true;
        VersionLabel.Text = "Tide " + typeof(MainWindow).Assembly.GetName().Version?.ToString(3);
        Destination.Text = options.Directory;
        Destination.ToolTip = options.Directory;
        Seeding.IsChecked = options.KeepSeeding;
        Incoming.IsChecked = options.Incoming;
        static void Configure(ComboBox picker, uint current, params uint[] choices)
        {
            foreach (var value in choices.Append(current).Distinct().Order())
            {
                var entry = new ComboBoxItem { Content = value == 0 ? "Unlimited" : Transfer.Rate(value), Tag = value };
                picker.Items.Add(entry);
                if (value == current) picker.SelectedItem = entry;
            }
        }
        Configure(DownLimit, options.Down, 0, 1_000_000, 5_000_000, 20_000_000);
        Configure(UpLimit, options.Up, 0, 100_000, 1_000_000, 5_000_000);
        initializing = false;
    }

    void ChangeOptions(object sender, RoutedEventArgs e)
    {
        if (initializing || UpLimit?.SelectedItem is not ComboBoxItem up || DownLimit.SelectedItem is not ComboBoxItem down) return;
        ApplyOptions(options with
        {
            Incoming = Incoming.IsChecked == true,
            KeepSeeding = Seeding.IsChecked == true,
            Down = (uint)down.Tag,
            Up = (uint)up.Tag
        });
    }
    void ChooseFolder(object sender, RoutedEventArgs e)
    {
        var picker = new OpenFolderDialog { InitialDirectory = options.Directory };
        if (picker.ShowDialog(this) == true) ApplyOptions(options with { Directory = picker.FolderName });
    }
    void ApplyOptions(Options next)
    {
        try
        {
            if (!review && !isolated) next.Save();
            options = next;
            Destination.Text = next.Directory;
            Destination.ToolTip = next.Directory;
            engine?.Limits(options);
        }
        catch (Exception e)
        {
            DownLimit.Items.Clear(); UpLimit.Items.Clear();
            InitializeOptions();
            Notify(e.Message);
        }
    }

    async void Begin(object sender, RoutedEventArgs e)
    {
        if (!review || !Edition.CanTransfer || isolated || starting) return;
        try { options.Save(); await OpenEngine(null); }
        catch (Exception ex) { Notify(ex.Message); }
    }
    void Privacy(object sender, RoutedEventArgs e)
    {
        try { Process.Start(new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, "Privacy.txt")) { UseShellExecute = true }); }
        catch (Exception ex) { Notify(ex.Message); }
    }

    void Purchase(object sender, RoutedEventArgs e)
    {
        try { Process.Start(new ProcessStartInfo("https://itstide.com/#buy") { UseShellExecute = true }); }
        catch (Exception ex) { Notify(ex.Message); }
    }
    void KeyChanged(object sender, RoutedEventArgs e)
    {
        KeyPrompt.Visibility = ShowIf(KeyBox.Password.Length == 0);
        ActivateButton.IsEnabled = !activating && KeyBox.Password.Length != 0;
    }
    void KeyEntered(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Return && ActivateButton.IsEnabled) SubmitKey(sender, e);
    }
    async void Retry(object sender, RoutedEventArgs e) => await ActivateKey(true);
    async void SubmitKey(object sender, RoutedEventArgs e) => await ActivateKey(false);

    async Task ActivateKey(bool reconnect)
    {
        if (activating || isolated) return;
        activating = true;
        ActivateButton.IsEnabled = Reconnect.IsEnabled = StartButton.IsEnabled = false;
        LicenseError.Text = "Connecting…";
        try
        {
            if (reconnect) await Edition.Reconnect();
            else await Edition.Activate(KeyBox.Password);
            KeyBox.Clear();
            LicenseError.Text = "";
            if (!closing)
            {
                timer.Start();
                if (engine == null && !review) await OpenEngine(null);
            }
        }
        catch (Exception e) { LicenseError.Text = e.Message; }
        finally
        {
            activating = false;
            Reconnect.IsEnabled = true;
            ActivateButton.IsEnabled = KeyBox.Password.Length != 0;
            LicenseInfo();
        }
    }
}
