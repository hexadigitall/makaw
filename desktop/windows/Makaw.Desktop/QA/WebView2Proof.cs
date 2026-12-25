using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Makaw.Desktop.Platform;

namespace Makaw.Desktop.QA;

// Mounted in the native frame only for the DA1 fixture launch. All operations run on the WinUI thread.
internal sealed class WebView2Proof
{
    internal const string PlanFile = "webview2-plan.json";
    private const string RegularValue = "regular-fixture";
    private const string PrivateValue = "private-fixture";
    private static readonly TimeSpan Timeout = TimeSpan.FromSeconds(15);
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web) { WriteIndented = true };
    private readonly Grid _host;
    private readonly Grid _pane;
    private readonly string _profile;
    private readonly WebView2 _regularView = new();
    private readonly WebView2 _privateView = new();
    private readonly CancellationTokenSource _closing = new();
    private readonly TaskCompletionSource _paneLoaded = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource<CoreWebView2BrowserProcessExitedEventArgs> _engineExit = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly Dictionary<string, object?> _trace = new() { ["appPid"] = Environment.ProcessId, ["passed"] = false };
    private readonly Task _work;
    private CoreWebView2Environment? _environment;
    private WebView2FixtureSession? _regular;
    private WebView2FixtureSession? _private;
    private string _scenario = "invalid";
    private int _navigationNumber;
    private uint _browserPid;
    private bool _ready;

    private sealed record Plan(string Origin, string Sha256, string Scenario);
    private sealed record SiteState(string Title, string? Cookie, string? Storage);

    internal WebView2Proof(Grid host, string profile)
    {
        _host = host;
        _profile = profile;
        _pane = new Grid { Background = host.Background, Padding = new Thickness(16), ColumnSpacing = 16, RowSpacing = 8 };
        _pane.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _pane.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        AddView(_regularView, "Regular · QA fixture", 0);
        AddView(_privateView, "InPrivate · QA fixture", 1);
        Grid.SetRow(_pane, 1);
        _pane.Loaded += OnPaneLoaded;
        host.Children.Add(_pane);
        _work = RunAsync(_closing.Token);
    }

    private void AddView(WebView2 view, string label, int column)
    {
        _pane.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var heading = new TextBlock { Text = label };
        Grid.SetColumn(heading, column);
        _pane.Children.Add(heading);
        AutomationProperties.SetName(view, label);
        Grid.SetRow(view, 1);
        Grid.SetColumn(view, column);
        _pane.Children.Add(view);
    }

    private void OnPaneLoaded(object sender, RoutedEventArgs args) => _paneLoaded.TrySetResult();

    private async Task RunAsync(CancellationToken cancel)
    {
        try
        {
            var plan = JsonSerializer.Deserialize<Plan>(await File.ReadAllTextAsync(Path.Combine(_profile, PlanFile), cancel), JsonOptions);
            if (plan?.Scenario is not ("seed" or "reopen") || !Uri.TryCreate(plan.Origin, UriKind.Absolute, out var origin) ||
                origin.Scheme != Uri.UriSchemeHttp || origin.Host != "127.0.0.1" || origin.UserInfo != "" ||
                origin.PathAndQuery != "/" || origin.Fragment != "" || plan.Sha256 is not { Length: 64 } hash ||
                !hash.All(Uri.IsHexDigit))
            {
                throw new InvalidDataException("The native browser probe requires a named cycle, a loopback fixture and a SHA-256.");
            }
            _scenario = plan.Scenario;
            _trace["scenario"] = _scenario;
            _trace["origin"] = origin.AbsoluteUri;
            await _paneLoaded.Task.WaitAsync(Timeout, cancel);

            var data = Directory.CreateDirectory(Path.Combine(_profile, "webview2-data")).FullName;
            var temp = Directory.CreateDirectory(Path.Combine(_profile, "webview2-temp")).FullName;
            Environment.SetEnvironmentVariable("TEMP", temp);
            Environment.SetEnvironmentVariable("TMP", temp);
            var environment = _environment = await CoreWebView2Environment.CreateWithOptionsAsync("", data, new CoreWebView2EnvironmentOptions())
                .AsTask().WaitAsync(Timeout, cancel);
            _trace["userDataFolder"] = environment.UserDataFolder;
            _trace["runtimeVersion"] = environment.BrowserVersionString;
            if (!string.Equals(environment.UserDataFolder, data, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException("WebView2 did not use the disposable profile directory.");
            }
            environment.BrowserProcessExited += OnBrowserExit;

            var regular = _regular = new WebView2FixtureSession(_regularView, origin);
            await regular.InitializeAsync(environment, inPrivate: false, cancel);
            _browserPid = regular.Core.BrowserProcessId;
            var inPrivate = _private = new WebView2FixtureSession(_privateView, origin);
            await inPrivate.InitializeAsync(environment, inPrivate: true, cancel);
            if (_browserPid == 0 || inPrivate.Core.BrowserProcessId != _browserPid)
            {
                throw new InvalidOperationException("The two controllers did not share the expected browser process.");
            }
            _trace["profileName"] = regular.Core.Profile.ProfileName;
            _trace["regularIsInPrivate"] = regular.Core.Profile.IsInPrivateModeEnabled;
            _trace["privateIsInPrivate"] = inPrivate.Core.Profile.IsInPrivateModeEnabled;
            var seed = _scenario == "seed";
            await AssertStateAsync(regular, origin, seed ? null : RegularValue, "regularOnLaunch", cancel);
            if (seed)
            {
                await WriteStateAsync(regular, RegularValue, cancel);
                await AssertStateAsync(regular, origin, RegularValue, "regularAfterWrite", cancel);
            }
            await AssertStateAsync(inPrivate, origin, null, "privateOnLaunch", cancel);
            if (seed)
            {
                await WriteStateAsync(inPrivate, PrivateValue, cancel);
                await AssertStateAsync(inPrivate, origin, PrivateValue, "privateAfterWrite", cancel);
                await AssertStateAsync(regular, origin, RegularValue, "regularWhilePrivateOpen", cancel);

                var downloads = Directory.CreateDirectory(Path.Combine(_profile, "webview2-downloads")).FullName;
                var destination = Path.Combine(downloads, "verified-fixture.bin");
                var bytes = await regular.DownloadAsync(destination, cancel);
                var info = new FileInfo(destination);
                if (!info.Exists || info.Length <= 0 || info.Length != bytes) { throw new IOException("Download length did not match WebView2."); }
                await using var file = info.OpenRead();
                var downloadedHash = Convert.ToHexString(await SHA256.HashDataAsync(file, cancel)).ToLowerInvariant();
                if (!string.Equals(downloadedHash, hash, StringComparison.OrdinalIgnoreCase))
                {
                    throw new IOException("Download SHA-256 did not match the owned fixture.");
                }
                _trace["download"] = new { path = destination, size = bytes, sha256 = downloadedHash };
            }

            var processes = environment.GetProcessInfos().Select(p => new { pid = p.ProcessId, kind = p.Kind.ToString() }).ToArray();
            if (processes.All(p => p.pid != _browserPid)) { throw new InvalidOperationException("No live browser process snapshot."); }
            _trace["browserPid"] = _browserPid;
            _trace["engineProcesses"] = processes;
            Save("ready");
            _ready = true;
        }
        catch (Exception ex)
        {
            _trace["error"] = $"{ex.GetType().Name}: {ex.Message}";
            Save("result");
        }
    }

    private async Task AssertStateAsync(WebView2FixtureSession view, Uri origin, string? expected, string phase, CancellationToken cancel)
    {
        await view.NavigateAsync(new Uri(origin, $"state?visit={++_navigationNumber}"), cancel);
        var script = """
            ({ title: document.title, cookie: document.getElementById('cookie')?.textContent || null,
               storage: localStorage.getItem('makaw_da1') })
            """;
        var actual = JsonSerializer.Deserialize<SiteState>(await view.ScriptAsync(script, cancel), JsonOptions);
        _trace[phase] = actual;
        if (actual?.Title != "Makaw WebView2 fixture" || actual.Cookie != expected || actual.Storage != expected)
        {
            throw new InvalidOperationException($"Unexpected cookie or storage at {phase} (expected {expected ?? "empty"}).");
        }
    }

    private static async Task WriteStateAsync(WebView2FixtureSession view, string value, CancellationToken cancel)
    {
        var safeValue = JsonSerializer.Serialize(value);
        _ = await view.ScriptAsync($"document.cookie = 'makaw_da1=' + {safeValue} + '; Max-Age=3600; Path=/; SameSite=Lax'; " +
            $"localStorage.setItem('makaw_da1', {safeValue});", cancel);
    }

    private void OnBrowserExit(CoreWebView2Environment sender, CoreWebView2BrowserProcessExitedEventArgs args) =>
        _engineExit.TrySetResult(args);

    internal async Task StopAsync()
    {
        var stopwatch = Stopwatch.StartNew();
        _closing.Cancel();
        try { await _work; }
        catch (Exception ex) { _trace["error"] = $"{ex.GetType().Name}: {ex.Message}"; }
        try
        {
            var failure = _regular?.ProcessFailure ?? _private?.ProcessFailure;
            try
            {
                if (_private is not null) { _private.Dispose(); } else { _privateView.Close(); }
            }
            finally
            {
                if (_regular is not null) { _regular.Dispose(); } else { _regularView.Close(); }
            }
            _pane.Children.Clear();
            _host.Children.Remove(_pane);
            if (_ready)
            {
                var exit = await _engineExit.Task.WaitAsync(Timeout);
                _trace["exitedBrowserPid"] = exit.BrowserProcessId;
                _trace["engineExitKind"] = exit.BrowserProcessExitKind.ToString();
                if (exit.BrowserProcessId != _browserPid || exit.BrowserProcessExitKind != CoreWebView2BrowserProcessExitKind.Normal || failure is not null)
                {
                    throw new InvalidOperationException($"WebView2 did not shut down normally. Process failure: {failure ?? "none"}.");
                }
                _trace["passed"] = true;
            }
        }
        catch (Exception ex) { _trace["closeError"] = $"{ex.GetType().Name}: {ex.Message}"; }
        finally
        {
            if (_environment is { } environment) { environment.BrowserProcessExited -= OnBrowserExit; }
            _pane.Loaded -= OnPaneLoaded;
            _closing.Dispose();
        }
        _trace["engineCloseMs"] = stopwatch.ElapsedMilliseconds;
        try { Save("result"); }
        catch (IOException ex) { Debug.WriteLine($"WebView2 QA evidence: {ex.Message}"); }
        catch (UnauthorizedAccessException ex) { Debug.WriteLine($"WebView2 QA evidence: {ex.Message}"); }
    }

    private void Save(string stage)
    {
        var path = Path.Combine(_profile, $"webview2-{_scenario}-{stage}.json");
        File.WriteAllText(path + ".tmp", JsonSerializer.Serialize(_trace, JsonOptions));
        File.Move(path + ".tmp", path, overwrite: true);
    }
}
