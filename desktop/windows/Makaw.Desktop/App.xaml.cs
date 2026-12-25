using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;

namespace Makaw.Desktop;

public partial class App : Microsoft.UI.Xaml.Application
{
    private readonly AppInstance _instance;
    private readonly string _profile;
    private readonly string? _initialFile;
    private readonly QaProof _proof;
    private readonly QaPreview _preview;
    private MainWindow? _window;

    internal App(AppInstance instance, string profile, string? initialFile, QaProof proof, QaPreview preview)
    {
        UnhandledException += (_, e) => WriteCrashLog(profile, "XamlUnhandledException", e.Exception);
        AppDomain.CurrentDomain.UnhandledException += (_, e) => WriteCrashLog(profile, "DomainUnhandledException", e.ExceptionObject as Exception);
        Makaw.Desktop.Platform.StartupTrace.Mark("app.ctor.enter");
        InitializeComponent();
        Makaw.Desktop.Platform.StartupTrace.Mark("app.ctor.afterInitializeComponent");
        _instance = instance;
        _profile = profile;
        _initialFile = initialFile;
        _proof = proof;
        _preview = preview;
        _instance.Activated += OnActivated;
    }

    private static void WriteCrashLog(string profile, string kind, Exception? ex)
    {
        try
        {
            Directory.CreateDirectory(profile);
            File.WriteAllText(Path.Combine(profile, "startup-crash.log"), $"{DateTimeOffset.UtcNow:o} [{kind}]\n{ex}\n");
        }
        catch { }
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        Makaw.Desktop.Platform.StartupTrace.Mark("app.onLaunched.enter");
        _window = new MainWindow(_profile, _preview);
        Makaw.Desktop.Platform.StartupTrace.Mark("app.onLaunched.afterWindowCtor");
        _window.Closed += (_, _) =>
        {
            _instance.Activated -= OnActivated;
            Exit();
        };
        _window.Activate();
        Makaw.Desktop.Platform.StartupTrace.Mark("app.onLaunched.afterActivate");
        switch (_proof)
        {
            case QaProof.ConPty: _window.StartTerminalProof(_profile); break;
            case QaProof.WebView2: _window.StartBrowserProof(_profile); break;
        }
        if (_initialFile is not null)
        {
            _window.RequestOpenFile(_initialFile);
        }
    }

    private void OnActivated(object? sender, AppActivationArguments args)
    {
        var window = _window;
        var file = _preview is QaPreview.None or QaPreview.Unified ? Program.GetActivatedFile(args) : null;
        window?.DispatcherQueue.TryEnqueue(() =>
        {
            window.Activate();
            if (file is not null)
            {
                window.RequestOpenFile(file);
            }
        });
    }
}
