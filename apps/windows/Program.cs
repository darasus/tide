using System.Windows;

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
                    var settings = temp == null ? Options.Read() : new Options(temp);
                    if (temp == null) await Edition.Load();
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
