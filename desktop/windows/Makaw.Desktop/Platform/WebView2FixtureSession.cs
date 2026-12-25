using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Makaw.Desktop.Platform;

// DA1-only: owns the WinUI control and gates it to the synthetic loopback fixture.
internal sealed class WebView2FixtureSession(WebView2 view, Uri origin) : IDisposable
{
    private static readonly TimeSpan Timeout = TimeSpan.FromSeconds(15);
    internal const string ProfileName = "MakawFixture";
    private CoreWebView2? _core;
    private TaskCompletionSource<CoreWebView2DownloadOperation>? _pendingDownload;
    private string? _destination;
    internal CoreWebView2 Core => _core ?? throw new InvalidOperationException("WebView2 is not initialized.");
    internal string? ProcessFailure { get; private set; }

    internal async Task InitializeAsync(CoreWebView2Environment environment, bool inPrivate, CancellationToken cancel)
    {
        var options = environment.CreateCoreWebView2ControllerOptions();
        options.ProfileName = ProfileName;
        options.IsInPrivateModeEnabled = inPrivate;
        await view.EnsureCoreWebView2Async(environment, options).AsTask().WaitAsync(Timeout, cancel);
        var core = _core = view.CoreWebView2 ?? throw new InvalidOperationException("WebView2 did not expose the initialized controller.");
        if (core.Profile.IsInPrivateModeEnabled != inPrivate || core.Profile.ProfileName != ProfileName)
        {
            throw new InvalidOperationException("WebView2 opened a different profile than requested.");
        }
        core.Settings.IsPasswordAutosaveEnabled = false;
        core.Settings.IsGeneralAutofillEnabled = false;
        core.Settings.AreDevToolsEnabled = false;
        core.Settings.AreDefaultContextMenusEnabled = false;
        core.NavigationStarting += OnNavigationStarting;
        core.NewWindowRequested += OnNewWindow;
        core.PermissionRequested += OnPermission;
        core.DownloadStarting += OnDownloadStarting;
        core.ProcessFailed += OnProcessFailed;
    }

    internal async Task NavigateAsync(Uri uri, CancellationToken cancel)
    {
        var next = new TaskCompletionSource<CoreWebView2NavigationCompletedEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
        var core = Core;
        void Completed(CoreWebView2 sender, CoreWebView2NavigationCompletedEventArgs args) => next.TrySetResult(args);
        core.NavigationCompleted += Completed;
        try
        {
            core.Navigate(uri.AbsoluteUri);
            var result = await next.Task.WaitAsync(Timeout, cancel);
            if (!result.IsSuccess || result.HttpStatusCode != 200 || !string.Equals(core.Source, uri.AbsoluteUri, StringComparison.Ordinal))
            {
                throw new InvalidOperationException($"Fixture navigation failed: HTTP {result.HttpStatusCode}; {result.WebErrorStatus}.");
            }
        }
        finally { core.NavigationCompleted -= Completed; }
    }

    internal Task<string> ScriptAsync(string script, CancellationToken cancel) =>
        Core.ExecuteScriptAsync(script).AsTask().WaitAsync(Timeout, cancel);

    internal async Task<long> DownloadAsync(string destination, CancellationToken cancel)
    {
        if (Core.Profile.IsInPrivateModeEnabled || File.Exists(destination) || _pendingDownload is not null)
        {
            throw new InvalidOperationException("Only one regular fixture download to a fresh destination is allowed.");
        }
        var pending = new TaskCompletionSource<CoreWebView2DownloadOperation>(TaskCreationOptions.RunContinuationsAsynchronously);
        _destination = destination;
        _pendingDownload = pending;
        try
        {
            _ = await ScriptAsync("document.getElementById('download').click();", cancel);
            var download = await pending.Task.WaitAsync(Timeout, cancel);
            try
            {
                var watch = System.Diagnostics.Stopwatch.StartNew();
                while (download.State == CoreWebView2DownloadState.InProgress)
                {
                    if (watch.Elapsed >= Timeout) { throw new TimeoutException("The fixture download did not finish."); }
                    await Task.Delay(35, cancel);
                }
                if (download.State != CoreWebView2DownloadState.Completed ||
                    !string.Equals(download.ResultFilePath, destination, StringComparison.OrdinalIgnoreCase))
                {
                    throw new InvalidOperationException($"The fixture download did not complete at its chosen path: {download.InterruptReason}.");
                }
                return download.BytesReceived;
            }
            finally
            {
                if (download.State == CoreWebView2DownloadState.InProgress) { download.Cancel(); }
            }
        }
        finally { _pendingDownload = null; _destination = null; }
    }

    public void Dispose()
    {
        if (_core is { } core)
        {
            core.NavigationStarting -= OnNavigationStarting;
            core.NewWindowRequested -= OnNewWindow;
            core.PermissionRequested -= OnPermission;
            core.DownloadStarting -= OnDownloadStarting;
            core.ProcessFailed -= OnProcessFailed;
            _core = null;
        }
        view.Close();
    }

    private void OnNavigationStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
    {
        if (!Uri.TryCreate(args.Uri, UriKind.Absolute, out var url) ||
            url.GetLeftPart(UriPartial.Authority) != origin.GetLeftPart(UriPartial.Authority) ||
            url.AbsolutePath is not ("/state" or "/download"))
        {
            args.Cancel = true;
        }
    }

    private static void OnNewWindow(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs args) => args.Handled = true;

    private static void OnPermission(CoreWebView2 sender, CoreWebView2PermissionRequestedEventArgs args) =>
        args.State = CoreWebView2PermissionState.Deny;

    private void OnProcessFailed(CoreWebView2 sender, CoreWebView2ProcessFailedEventArgs args) =>
        ProcessFailure ??= args.ProcessFailedKind.ToString();

    private void OnDownloadStarting(CoreWebView2 sender, CoreWebView2DownloadStartingEventArgs args)
    {
        args.Handled = true;
        if (_pendingDownload is not { Task.IsCompleted: false } pending || _destination is not { } destination ||
            sender.Profile.IsInPrivateModeEnabled || File.Exists(destination) ||
            !string.Equals(args.DownloadOperation.Uri, new Uri(origin, "download").AbsoluteUri, StringComparison.Ordinal))
        {
            args.Cancel = true;
            return;
        }
        args.ResultFilePath = destination;
        pending.TrySetResult(args.DownloadOperation);
    }
}
