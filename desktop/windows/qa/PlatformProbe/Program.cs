using System.Text.Json;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Makaw.PlatformProbe;

internal static class Program
{
    internal static readonly TimeSpan Timeout = TimeSpan.FromSeconds(15);

    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Length < 2 || !Path.IsPathFullyQualified(args[1]) || !Directory.Exists(args[1]))
        {
            return 2;
        }

        string run = Path.GetFullPath(args[1]);
        if (args is ["terminal", _])
        {
            return Record(run, "terminal", TerminalProof.RunAsync).GetAwaiter().GetResult();
        }

        if (args is not ["browser", _, "seed" or "relaunch", var origin, var sha256]
            || !Uri.TryCreate(origin, UriKind.Absolute, out var fixture)
            || fixture.Scheme != Uri.UriSchemeHttp || fixture.Host != "127.0.0.1"
            || fixture.PathAndQuery != "/" || fixture.UserInfo.Length != 0
            || sha256.Length != 64 || !sha256.All(Uri.IsHexDigit))
        {
            return 2;
        }

        Environment.ExitCode = 1;
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Application.Start(_ =>
        {
            SynchronizationContext.SetSynchronizationContext(
                new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            _ = new ProbeApp(run, args[2], fixture, sha256);
        });
        return Environment.ExitCode;
    }

    private static async Task<int> Record(string run, string name, Func<string, Task<object>> proof)
    {
        object record;
        int exitCode;
        try
        {
            record = new { passed = true, pid = Environment.ProcessId, evidence = await proof(run) };
            exitCode = 0;
        }
        catch (Exception error)
        {
            record = new { passed = false, pid = Environment.ProcessId, error = error.ToString() };
            exitCode = 1;
        }

        await File.WriteAllTextAsync(Path.Combine(run, name + ".json"),
            JsonSerializer.Serialize(record, new JsonSerializerOptions { WriteIndented = true }));
        return exitCode;
    }

    private sealed class ProbeApp(string run, string phase, Uri fixture, string sha256) : Application
    {
        private Window? _window;

        protected override async void OnLaunched(LaunchActivatedEventArgs args)
        {
            var views = new Grid();
            views.ColumnDefinitions.Add(new ColumnDefinition());
            views.ColumnDefinitions.Add(new ColumnDefinition());
            _window = new Window { Title = $"Makaw WebView2 QA — {phase}", Content = views };
            _window.Activate();

            Environment.ExitCode = await Record(run, $"browser-{phase}",
                _ => BrowserProof.RunAsync(views, run, phase, fixture, sha256));
            _window.Close();
        }
    }
}
