using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Makaw.PlatformProbe;

internal static class BrowserProof
{
    private static readonly TimeSpan Wait = Program.Timeout;

    public static async Task<object> RunAsync(Grid host, string run, string phase, Uri fixture, string expectedHash)
    {
        // Keep regular state across host launches; give each private view its own disposable directory.
        string regularDirectory = Path.Combine(run, "regular-profile");
        string privateDirectory = Path.Combine(run, $"private-{phase}");
        Require(!Directory.Exists(privateDirectory), "Expected a fresh private profile directory.");

        object regularExit;
        object privateExit;
        string runtime;
        string? downloadHash = null;
        var regular = await OpenAsync(host, 0, regularDirectory, isPrivate: false, fixture);
        try
        {
            var secret = await OpenAsync(host, 1, privateDirectory, isPrivate: true, fixture);
            try
            {
                runtime = regular.Environment.BrowserVersionString;
                Require(regular.Core.BrowserProcessId != secret.Core.BrowserProcessId,
                    "Regular and private views shared a browser process.");
                await ExpectStateAsync(regular.Core, phase == "seed" ? null : "regular", "regular startup");
                await ExpectStateAsync(secret.Core, null, "private startup");
                if (phase == "seed")
                {
                    await SetStateAsync(regular.Core, "regular");
                }

                await SetStateAsync(secret.Core, "private");
                await ExpectStateAsync(secret.Core, "private", "private after writing");
                await ExpectStateAsync(regular.Core, "regular", "regular after private write");
                if (phase == "seed")
                {
                    downloadHash = await DownloadAsync(regular.Core, fixture, run, expectedHash);
                    await ExpectStateAsync(secret.Core, "private", "private after regular download");
                }
            }
            finally
            {
                privateExit = await secret.CloseAsync();
            }
        }
        finally
        {
            regularExit = await regular.CloseAsync();
        }

        Directory.Delete(privateDirectory, recursive: true);
        return new { runtime, phase, regularState = "regular", privateStartedEmpty = true,
            isolatedWrites = true, downloadSha256 = downloadHash, regularExit, privateExit,
            privateProfileRemoved = !Directory.Exists(privateDirectory) };
    }

    private static async Task<Session> OpenAsync(Grid host, int column, string folder, bool isPrivate, Uri fixture)
    {
        var environment = await CoreWebView2Environment.CreateWithOptionsAsync(null, folder, null)
            .AsTask().WaitAsync(Wait);
        Require(string.Equals(Path.GetFullPath(environment.UserDataFolder), folder, StringComparison.OrdinalIgnoreCase),
            "The engine did not use the requested QA profile directory.");
        var options = environment.CreateCoreWebView2ControllerOptions();
        options.ProfileName = "MakawProbe";
        options.IsInPrivateModeEnabled = isPrivate;

        var view = new WebView2();
        Grid.SetColumn(view, column);
        host.Children.Add(view);
        var session = new Session(view, environment);
        try
        {
            await view.EnsureCoreWebView2Async(environment, options).AsTask().WaitAsync(Wait);
            var core = session.Core;
            Require(core.Profile.IsInPrivateModeEnabled == isPrivate, "The engine selected the wrong privacy mode.");
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = false;
            core.NavigationStarting += (_, args) =>
                args.Cancel = !Uri.TryCreate(args.Uri, UriKind.Absolute, out var requested)
                    || requested.GetLeftPart(UriPartial.Authority) != fixture.GetLeftPart(UriPartial.Authority);
            core.NewWindowRequested += (_, args) => args.Handled = true;
            var navigated = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            core.NavigationCompleted += (_, args) =>
            {
                if (args.IsSuccess) navigated.TrySetResult();
                else navigated.TrySetException(new InvalidOperationException($"Fixture navigation: {args.WebErrorStatus}"));
            };
            core.Navigate(fixture.AbsoluteUri);
            await navigated.Task.WaitAsync(Wait);
            Require(await ScriptAsync(core, "document.title") == "\"Makaw WebView2 fixture\"", "Unexpected fixture document.");
            return session;
        }
        catch
        {
            await session.CloseAsync();
            throw;
        }
    }

    private static async Task<string> DownloadAsync(CoreWebView2 core, Uri fixture, string run, string expectedHash)
    {
        string target = Path.Combine(run, "webview-download.bin");
        string expectedUrl = new Uri(fixture, "download").AbsoluteUri;
        Require(!File.Exists(target), "The download path was not fresh.");

        var downloaded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        core.DownloadStarting += (_, args) =>
        {
            var operation = args.DownloadOperation;
            args.Handled = true;
            if (operation.Uri != expectedUrl || File.Exists(target))
            {
                args.Cancel = true;
                downloaded.TrySetException(new InvalidOperationException("Unexpected download request."));
                return;
            }

            args.ResultFilePath = target;
            void Update()
            {
                if (operation.State == CoreWebView2DownloadState.Completed) downloaded.TrySetResult();
                if (operation.State == CoreWebView2DownloadState.Interrupted)
                    downloaded.TrySetException(new IOException($"Fixture download: {operation.InterruptReason}"));
            }

            operation.StateChanged += (_, _) => Update();
            Update();
        };

        await ScriptAsync(core, "document.getElementById('download').click()");
        await downloaded.Task.WaitAsync(Wait);
        string actual = Convert.ToHexString(SHA256.HashData(await File.ReadAllBytesAsync(target))).ToLowerInvariant();
        Require(actual.Equals(expectedHash, StringComparison.OrdinalIgnoreCase), "Downloaded bytes did not match the fixture.");
        return actual;
    }

    private static async Task ExpectStateAsync(CoreWebView2 core, string? expected, string label)
    {
        using var state = JsonDocument.Parse(await ScriptAsync(core,
            "({ storage: localStorage.getItem('makaw-probe'), cookie: document.cookie })"));
        var root = state.RootElement;
        Require(root.GetProperty("storage").GetString() == expected, $"Unexpected local storage at {label}.");
        Require(root.GetProperty("cookie").GetString() == (expected is null ? "" : $"makawProbe={expected}"),
            $"Unexpected cookie at {label}.");
    }

    private static Task<string> SetStateAsync(CoreWebView2 core, string value) => ScriptAsync(core,
        $"localStorage.setItem('makaw-probe','{value}'); document.cookie='makawProbe={value}; Path=/; Max-Age=3600; SameSite=Lax';");

    private static Task<string> ScriptAsync(CoreWebView2 core, string script) =>
        core.ExecuteScriptAsync(script).AsTask().WaitAsync(Wait);

    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class Session
    {
        private readonly WebView2 _view;
        private readonly TaskCompletionSource<CoreWebView2BrowserProcessExitedEventArgs> _exited =
            new(TaskCreationOptions.RunContinuationsAsynchronously);

        public Session(WebView2 view, CoreWebView2Environment environment)
        {
            _view = view;
            Environment = environment;
            Environment.BrowserProcessExited += OnBrowserExited;
        }

        public CoreWebView2 Core => _view.CoreWebView2;
        public CoreWebView2Environment Environment { get; }

        public async Task<object> CloseAsync()
        {
            var owned = new List<Process>();
            try
            {
                uint pid = _view.CoreWebView2?.BrowserProcessId ?? 0;
                if (pid == 0)
                {
                    _view.Close();
                    return new { initialized = false };
                }

                foreach (var id in Environment.GetProcessInfos().Select(info => (int)info.ProcessId).Distinct())
                {
                    try { owned.Add(Process.GetProcessById(id)); }
                    catch (ArgumentException) { /* Already exited between enumeration and opening. */ }
                }

                _view.Close();
                var exit = await _exited.Task.WaitAsync(Wait);
                Require(exit.BrowserProcessId == pid && exit.BrowserProcessExitKind == CoreWebView2BrowserProcessExitKind.Normal,
                    $"Unexpected browser exit: {exit.BrowserProcessId}, {exit.BrowserProcessExitKind}.");
                await Task.WhenAll(owned.Select(process => process.WaitForExitAsync())).WaitAsync(Wait);
                return new { browserPid = pid, processIds = owned.Select(process => process.Id).ToArray(), exit = "Normal" };
            }
            finally
            {
                Environment.BrowserProcessExited -= OnBrowserExited;
                foreach (var process in owned) process.Dispose();
            }
        }

        private void OnBrowserExited(CoreWebView2Environment sender, CoreWebView2BrowserProcessExitedEventArgs args) =>
            _exited.TrySetResult(args);
    }
}
