using System.Globalization;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Makaw.Desktop.Platform;

internal enum BrowserLoadState { New, Starting, Loading, Ready, Failed }

// The shell owns effective visibility and focus. Each live tab owns one controller and
// its navigation history. Downloads are denied unless the shell supplies an isolated host workflow.
internal sealed class BrowserTabEngine(Func<BrowserDownloadRequest, (bool Offered, string Notice)>? requestDownload = null,
    string? unapprovedFolder = null, Action<Uri>? openInNewTab = null, bool isPrivate = false) : IDisposable
{
    private CoreWebView2? _core;
    private BrowserAttachmentGate? _attachments;
    private DownloadStartingSubscription? _downloadSubscription;
    private readonly JsDialogFloodGuard _dialogGuard = new();
    private readonly List<SniffedMediaStream> _sniffedStreams = [];
    private ulong? _navigation;
    private Uri? _pageAddress;
    private Uri? _attachmentAddress;
    private bool _disposed;
    internal bool IsPrivate { get; } = isPrivate;
    internal WebView2 View { get; } = new() { AllowDrop = false };
    internal Uri? Address { get; private set; }
    internal string Title { get; private set; } = "New Tab";
    internal BrowserLoadState State { get; private set; }
    internal bool IsLoading { get; private set; }
    internal string Notice { get; private set; } = "";
    internal bool CanGoBack { get; private set; }
    internal bool CanGoForward { get; private set; }
    internal bool NeedsController { get; private set; }
    internal int BlockedCount { get; private set; }
    internal int BlockedPopupCount { get; private set; }
    internal int BlockedDialogsCount { get; private set; }
    internal IReadOnlyList<SniffedMediaStream> SniffedStreams => _sniffedStreams;
    internal int SniffedCount => _sniffedStreams.Count;
    internal Uri? LastBlockedPopupUri { get; private set; }
    internal double ZoomFactor { get; private set; } = 1.0;

    internal event Action? Changed;
    internal event Action<string?>? DestinationCommitted;
    internal event Action<string, string>? VisitCommitted;
    internal event Action<bool>? FullScreenChanged;
    internal event Action<Uri, string>? PopupBlocked;

    internal async Task OpenAsync(Uri address, Func<Task<CoreWebView2Environment>> getEnvironment, CancellationToken lifetime)
    {
        if (_disposed || State == BrowserLoadState.Starting) return;
        Address = address;
        if (_core is null)
        {
            Update(BrowserLoadState.Starting, "Starting the browser engine…");
            try
            {
                var environment = await getEnvironment().WaitAsync(TimeSpan.FromSeconds(20), lifetime);
                if (_disposed || lifetime.IsCancellationRequested) return;
                if (IsPrivate)
                {
                    var options = environment.CreateCoreWebView2ControllerOptions();
                    options.ProfileName = "MakawPrivate";
                    options.IsInPrivateModeEnabled = true;
                    await View.EnsureCoreWebView2Async(environment, options).AsTask().WaitAsync(TimeSpan.FromSeconds(20), lifetime);
                }
                else
                {
                    await View.EnsureCoreWebView2Async(environment).AsTask().WaitAsync(TimeSpan.FromSeconds(20), lifetime);
                }
                if (_disposed || lifetime.IsCancellationRequested) return;
                var core = View.CoreWebView2 ?? throw new InvalidOperationException("Missing WebView2 controller.");
                await AttachAsync(core, lifetime);
                if (requestDownload is not null && !core.Profile.IsInPrivateModeEnabled)
                {
                    _attachments = new(core, OnAttachment, ex =>
                    {
                        System.Diagnostics.Debug.WriteLine($"Browser attachment gate: {ex.GetType().Name} (0x{ex.HResult:X8})");
                        FailEngine("The download check stopped responding. Choose Reload to reopen the page.");
                    });
                    await _attachments.EnableAsync(lifetime);
                }
            }
            catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { return; }
            catch (Exception ex)
            {
                System.Diagnostics.Debug.WriteLine($"Browser startup: {ex.GetType().Name} (0x{ex.HResult:X8})");
                if (!_disposed) FailEngine("The browser engine could not start. Check the WebView2 Runtime and choose Reload.");
                return;
            }
        }
        if (!_disposed && !lifetime.IsCancellationRequested)
        {
            IsLoading = true;
            Update(BrowserLoadState.Loading, "Loading page…");
            RunNavigation(core => core.Navigate(address.AbsoluteUri));
        }
    }

    internal void Back() { if (CanGoBack) RunNavigation(core => core.GoBack()); }
    internal void Forward() { if (CanGoForward) RunNavigation(core => core.GoForward()); }
    internal void Stop()
    {
        IsLoading = false;
        RunNavigation(core => core.Stop());
        if (State == BrowserLoadState.Loading && _pageAddress is not null) State = BrowserLoadState.Ready;
        Changed?.Invoke();
    }

    internal void Reload()
    {
        if (State == BrowserLoadState.Failed && Address is { } address)
            RunNavigation(core => core.Navigate(address.AbsoluteUri));
        else if (Address is not null)
            RunNavigation(core => core.Reload());
    }

    internal void SetZoom(double factor)
    {
        ZoomFactor = Math.Clamp(Math.Round(factor, 2), 0.5, 2.5);
        if (_core is { } core && !_disposed && !NeedsController)
        {
            try
            {
                _ = core.ExecuteScriptAsync($"document.documentElement.style.zoom = '{ZoomFactor.ToString(CultureInfo.InvariantCulture)}';");
            }
            catch { }
        }
        Changed?.Invoke();
    }

    internal void SyncShieldSetting()
    {
        if (_core is not { } core || _disposed || NeedsController) return;
        try
        {
            var host = _pageAddress?.IdnHost ?? Address?.IdnHost;
            var active = BrowserContentShield.Enabled && !BrowserContentShield.IsSitePaused(host);
            var flag = active ? "true" : "false";
            _ = core.ExecuteScriptAsync($"window.__makawCosmeticShieldEnabled = {flag};");
        }
        catch { }
    }

    internal void AllowBlockedPopup(Uri target)
    {
        LastBlockedPopupUri = null;
        if (openInNewTab is not null && BrowserAddress.Allows(target))
        {
            openInNewTab(target);
        }
        Changed?.Invoke();
    }

    internal void DismissBlockedPopup()
    {
        LastBlockedPopupUri = null;
        Changed?.Invoke();
    }

    private void RunNavigation(Action<CoreWebView2> action)
    {
        if (_core is not { } core || _disposed || NeedsController) return;
        try { action(core); }
        catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or System.Runtime.InteropServices.COMException)
        {
            FailEngine("The browser engine stopped responding. Choose Reload to retry.");
        }
    }

    private async Task AttachAsync(CoreWebView2 core, CancellationToken lifetime)
    {
        if (unapprovedFolder is not null)
        {
            Directory.CreateDirectory(unapprovedFolder);
            core.Profile.DefaultDownloadFolderPath = unapprovedFolder;
        }
        _core = core;
        var settings = core.Settings;
        settings.IsPasswordAutosaveEnabled = false;
        settings.IsGeneralAutofillEnabled = false;
        settings.AreHostObjectsAllowed = false;
        settings.IsWebMessageEnabled = false;
        settings.AreDevToolsEnabled = false;
        settings.AreDefaultContextMenusEnabled = true;
        settings.AreBrowserAcceleratorKeysEnabled = false;
        settings.AreDefaultScriptDialogsEnabled = false;

        core.ScriptDialogOpening += OnScriptDialogOpening;
        core.NavigationStarting += OnStarting;
        core.FrameNavigationStarting += OnFrameStarting;
        core.ContentLoading += OnContentLoading;
        core.DOMContentLoaded += OnDomContentLoaded;
        core.SourceChanged += OnSourceChanged;
        core.HistoryChanged += OnHistoryChanged;
        core.DocumentTitleChanged += OnTitleChanged;
        core.NavigationCompleted += OnCompleted;
        core.NewWindowRequested += OnNewWindow;
        core.LaunchingExternalUriScheme += OnExternalScheme;
        core.PermissionRequested += OnPermission;
        core.ProcessFailed += OnProcessFailed;
        core.ContainsFullScreenElementChanged += OnContainsFullScreenChanged;
        try
        {
            core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All);
            core.WebResourceRequested += OnWebResourceRequested;
        }
        catch (Exception ex)
        {
            System.Diagnostics.Debug.WriteLine($"Shield filter attach: {ex.Message}");
        }
        try
        {
            await core.AddScriptToExecuteOnDocumentCreatedAsync(BrowserContentShield.CosmeticShieldScript)
                .AsTask().WaitAsync(TimeSpan.FromSeconds(5), lifetime);
        }
        catch (Exception ex)
        {
            System.Diagnostics.Debug.WriteLine($"Cosmetic shield attach: {ex.Message}");
        }
        _downloadSubscription = DownloadStartingSubscription.Attach(core, OnDownload);
    }

    private void OnWebResourceRequested(CoreWebView2 sender, CoreWebView2WebResourceRequestedEventArgs args)
    {
        var pageHost = _pageAddress?.IdnHost ?? Address?.IdnHost;
        if (Uri.TryCreate(args.Request.Uri, UriKind.Absolute, out var uri) &&
            BrowserContentShield.ShouldBlock(uri, args.ResourceContext, pageHost))
        {
            args.Response = sender.Environment.CreateWebResourceResponse(
                new Windows.Storage.Streams.InMemoryRandomAccessStream(), 403, "Blocked by Makaw Content Shield", "Content-Type: text/plain");
            BlockedCount++;
            Changed?.Invoke();
            return;
        }

        if (_sniffedStreams.Count < 50 &&
            MediaSnifferService.TryClassifyMediaUrl(args.Request.Uri) is { } detected &&
            !_sniffedStreams.Any(s => string.Equals(s.Url, detected.Url, StringComparison.OrdinalIgnoreCase)))
        {
            _sniffedStreams.Add(detected);
            Changed?.Invoke();
        }
    }

    internal async Task<(string Title, string Url, string Excerpt)?> ExtractPageSnapshotAsync()
    {
        if (_core is not { } core || _disposed || NeedsController) return null;
        try
        {
            var raw = await core.ExecuteScriptAsync(
                "({title: document.title || '', url: location.href || '', text: (document.body && document.body.innerText ? document.body.innerText : '').slice(0, 4000)})");
            using var doc = JsonDocument.Parse(raw);
            if (doc.RootElement.ValueKind != JsonValueKind.Object) return null;
            var title = doc.RootElement.TryGetProperty("title", out var t) ? t.GetString() ?? "" : "";
            var url = doc.RootElement.TryGetProperty("url", out var u) ? u.GetString() ?? "" : "";
            var text = doc.RootElement.TryGetProperty("text", out var b) ? b.GetString() ?? "" : "";
            return (title, url, text);
        }
        catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException or JsonException)
        {
            return null;
        }
    }

    internal async Task FindInPageAsync(string query, bool backwards)
    {
        if (_core is not { } core || _disposed || NeedsController || string.IsNullOrEmpty(query)) return;
        try
        {
            var escaped = JsonSerializer.Serialize(query);
            await core.ExecuteScriptAsync($"window.find({escaped}, false, {(backwards ? "true" : "false")}, true, false, false, false);");
        }
        catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException) { }
    }

    internal async Task ClearFindSelectionAsync()
    {
        if (_core is not { } core || _disposed || NeedsController) return;
        try { await core.ExecuteScriptAsync("window.getSelection()?.removeAllRanges();"); }
        catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException) { }
    }

    private void OnStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
    {
        if (_navigation != args.NavigationId) _attachmentAddress = null;
        if (!Uri.TryCreate(args.Uri, UriKind.Absolute, out var uri) || !BrowserAddress.Allows(uri))
        {
            args.Cancel = true;
            if (_navigation == args.NavigationId)
            {
                _navigation = null;
                IsLoading = false;
                Update(BrowserLoadState.Failed, "A redirect to an unsupported address was blocked. Use Back or enter a new address.");
            }
            else
            {
                SetNotice("This address was blocked. Use HTTPS or HTTP links only.");
            }
            return;
        }

        if (BrowserContentShield.ShouldBlockTopLevelNavigation(uri, _pageAddress))
        {
            args.Cancel = true;
            BlockedCount++;
            SetNotice($"Shield blocked an ad/pop-under redirect to {uri.IdnHost}.");
            return;
        }

        Address = uri;
        _navigation = args.NavigationId;
        IsLoading = true;
        BlockedCount = 0;
        BlockedPopupCount = 0;
        BlockedDialogsCount = 0;
        _sniffedStreams.Clear();
        _dialogGuard.Reset();
        LastBlockedPopupUri = null;
        Update(BrowserLoadState.Loading, $"Connecting to {uri.IdnHost}…");
    }

    private void OnScriptDialogOpening(CoreWebView2 sender, CoreWebView2ScriptDialogOpeningEventArgs args)
    {
        if (_disposed) return;
        if (_dialogGuard.RecordDialog(DateTimeOffset.UtcNow))
        {
            BlockedDialogsCount++;
            SetNotice("Content Shield suppressed rapid script dialogs on this page.");
            return;
        }
        if (args.Kind == CoreWebView2ScriptDialogKind.Alert)
        {
            args.Accept();
        }
        var preview = string.IsNullOrWhiteSpace(args.Message)
            ? args.Kind.ToString()
            : args.Message.Length > 80 ? args.Message[..80] + "…" : args.Message;
        SetNotice($"Page script dialog handled: {preview}");
    }

    internal async Task<bool> FillCredentialsAsync(string username, string password)
    {
        if (_core is not { } core || _disposed || NeedsController) return false;
        try
        {
            var userJson = JsonSerializer.Serialize(username);
            var passJson = JsonSerializer.Serialize(password);
            var script = $$"""
                (() => {
                    const pass = document.querySelector('input[type="password"]:not([disabled]):not([readonly])');
                    if (!pass) return false;
                    const form = pass.form || document;
                    const inputs = Array.from(form.querySelectorAll('input:not([disabled]):not([readonly])'));
                    let userInput = null;
                    for (const inp of inputs) {
                        if (inp === pass) break;
                        const t = (inp.type || 'text').toLowerCase();
                        if (t === 'text' || t === 'email' || t === 'tel') userInput = inp;
                    }
                    const setVal = (el, val) => {
                        el.focus();
                        el.value = val;
                        el.dispatchEvent(new Event('input', { bubbles: true }));
                        el.dispatchEvent(new Event('change', { bubbles: true }));
                    };
                    if (userInput) setVal(userInput, {{userJson}});
                    setVal(pass, {{passJson}});
                    return true;
                })()
                """;
            var raw = await core.ExecuteScriptAsync(script);
            return string.Equals(raw?.Trim(), "true", StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException)
        {
            return false;
        }
    }

    internal async Task<(string Origin, string Username, string Password)?> CaptureFormCredentialsAsync()
    {
        if (_core is not { } core || _disposed || NeedsController) return null;
        try
        {
            var raw = await core.ExecuteScriptAsync("""
                (() => {
                    const pass = document.querySelector('input[type="password"]');
                    if (!pass || !pass.value) return null;
                    const form = pass.form || document;
                    const inputs = Array.from(form.querySelectorAll('input'));
                    let user = '';
                    for (const inp of inputs) {
                        if (inp === pass) break;
                        const t = (inp.type || 'text').toLowerCase();
                        if (t === 'text' || t === 'email' || t === 'tel') user = inp.value || '';
                    }
                    return { origin: location.origin, username: user, password: pass.value };
                })()
                """);
            using var doc = JsonDocument.Parse(raw);
            if (doc.RootElement.ValueKind != JsonValueKind.Object) return null;
            var origin = doc.RootElement.TryGetProperty("origin", out var o) ? o.GetString() ?? "" : "";
            var user = doc.RootElement.TryGetProperty("username", out var u) ? u.GetString() ?? "" : "";
            var pwd = doc.RootElement.TryGetProperty("password", out var p) ? p.GetString() ?? "" : "";
            if (string.IsNullOrEmpty(origin) || string.IsNullOrEmpty(pwd)) return null;
            return (origin, user, pwd);
        }
        catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException or JsonException)
        {
            return null;
        }
    }

    private void OnContentLoading(CoreWebView2 sender, CoreWebView2ContentLoadingEventArgs args)
    {
        if (_disposed || NeedsController) return;
        // Reveal progressive web content immediately instead of trapping behind a loading curtain
        if (State == BrowserLoadState.Loading)
        {
            State = BrowserLoadState.Ready;
            Changed?.Invoke();
        }
    }

    private void OnDomContentLoaded(CoreWebView2 sender, CoreWebView2DOMContentLoadedEventArgs args)
    {
        if (_disposed || NeedsController) return;
        if (State != BrowserLoadState.Failed) State = BrowserLoadState.Ready;
        ReadTitle(sender);
        SyncShieldSetting();
        if (Math.Abs(ZoomFactor - 1.0) > 0.01) SetZoom(ZoomFactor);
        Changed?.Invoke();
    }

    private static void OnFrameStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
    {
        if (args.Uri == "about:blank" || args.Uri == "about:srcdoc") return;
        if (!Uri.TryCreate(args.Uri, UriKind.Absolute, out var uri) || !BrowserAddress.Allows(uri))
        {
            args.Cancel = true;
            return;
        }
        if (BrowserContentShield.Enabled && BrowserContentShield.IsBlockedAdHost(uri))
        {
            args.Cancel = true;
        }
    }

    private void OnSourceChanged(CoreWebView2 sender, CoreWebView2SourceChangedEventArgs args)
    {
        if (!args.IsNewDocument && State == BrowserLoadState.Ready && _navigation is null &&
            Uri.TryCreate(sender.Source, UriKind.Absolute, out var source) && BrowserAddress.Allows(source) &&
            (_attachmentAddress is null || !BrowserDownloadRequest.SameAddress(_attachmentAddress, source)))
        {
            Address = _pageAddress = source;
            DestinationCommitted?.Invoke(sender.Source);
            Changed?.Invoke();
        }
    }

    private void OnHistoryChanged(CoreWebView2 sender, object args)
    {
        if (NeedsController) return;
        CanGoBack = sender.CanGoBack;
        CanGoForward = sender.CanGoForward;
        Changed?.Invoke();
    }

    private void OnTitleChanged(CoreWebView2 sender, object args)
    {
        if (State is BrowserLoadState.Ready or BrowserLoadState.Loading)
        {
            ReadTitle(sender);
            Changed?.Invoke();
        }
    }

    private void OnCompleted(CoreWebView2 sender, CoreWebView2NavigationCompletedEventArgs args)
    {
        if (_navigation != args.NavigationId) return;
        _navigation = null;
        IsLoading = false;

        if (!args.IsSuccess && args.HttpStatusCode == 0)
        {
            if (args.WebErrorStatus == CoreWebView2WebErrorStatus.OperationCanceled)
            {
                if (_pageAddress is not null) Update(BrowserLoadState.Ready, "Navigation stopped");
                else Update(BrowserLoadState.New, "Ready");
                return;
            }
            Update(BrowserLoadState.Failed, $"This page could not be loaded ({args.WebErrorStatus}). Check your connection and choose Reload.");
            return;
        }

        var committed = sender.Source;
        if (Uri.TryCreate(committed, UriKind.Absolute, out var source) && BrowserAddress.Allows(source))
        {
            Address = _pageAddress = source;
        }
        DestinationCommitted?.Invoke(committed);
        ReadTitle(sender);
        if (Address is { } committedUri) VisitCommitted?.Invoke(committedUri.AbsoluteUri, Title);

        if (Math.Abs(ZoomFactor - 1.0) > 0.01) SetZoom(ZoomFactor);

        var statusNote = args.HttpStatusCode >= 400
            ? $"Page returned HTTP {args.HttpStatusCode}"
            : "Page loaded";
        Update(BrowserLoadState.Ready, statusNote);
    }

    private void ReadTitle(CoreWebView2 core)
    {
        var title = string.Concat(core.DocumentTitle.Take(120).Where(c => !char.IsControl(c) &&
            char.GetUnicodeCategory(c) != System.Globalization.UnicodeCategory.Format)).Trim();
        Title = title.Length == 0 ? Address?.IdnHost ?? "Tab" : title;
    }

    private void OnNewWindow(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs args)
    {
        if (!Uri.TryCreate(args.Uri, UriKind.Absolute, out var target))
        {
            args.Handled = true;
            return;
        }

        var wf = args.WindowFeatures;
        var hasFeatures = wf is not null && (wf.HasSize || wf.HasPosition);
        var decision = BrowserContentShield.ClassifyPopup(target, _pageAddress, args.IsUserInitiated, hasFeatures);

        switch (decision)
        {
            case PopupDecision.AllowAsPopup:
                // Let WebView2 open legitimate OAuth/payment small popups with window.opener intact
                args.Handled = false;
                return;

            case PopupDecision.AllowInNewTab:
                args.Handled = true;
                if (openInNewTab is not null)
                {
                    openInNewTab(target);
                }
                else
                {
                    LastBlockedPopupUri = target;
                    BlockedPopupCount++;
                    PopupBlocked?.Invoke(target, target.IdnHost);
                    SetNotice($"Pop-ups open in new tabs (blocked from {target.IdnHost}).");
                }
                return;

            case PopupDecision.BlockHarmful:
                args.Handled = true;
                BlockedCount++;
                BlockedPopupCount++;
                SetNotice($"Shield blocked a harmful pop-up/ad from {target.IdnHost}.");
                return;

            case PopupDecision.BlockWithPrompt:
            default:
                args.Handled = true;
                BlockedPopupCount++;
                LastBlockedPopupUri = target;
                PopupBlocked?.Invoke(target, target.IdnHost);
                SetNotice($"Blocked a pop-up from {target.IdnHost}.");
                return;
        }
    }

    private void OnContainsFullScreenChanged(CoreWebView2 sender, object args) =>
        FullScreenChanged?.Invoke(sender.ContainsFullScreenElement);

    private void OnExternalScheme(CoreWebView2 sender, CoreWebView2LaunchingExternalUriSchemeEventArgs args)
    {
        args.Cancel = true;
        SetNotice("Opening external applications from a web page is disabled.");
    }

    private static void OnPermission(CoreWebView2 sender, CoreWebView2PermissionRequestedEventArgs args)
    {
        args.SavesInProfile = false;
        args.State = CoreWebView2PermissionState.Deny;
    }

    private void OnDownload(NativeDownloadStartingArgs args)
    {
        args.SetHandled(true);
        args.SetCancel(true);
        NativeDownloadOperation? operation = null;
        var accepted = false;
        try
        {
            operation = args.GetDownloadOperation();
            if (_attachments?.TryAccept(args, operation) == true)
            {
                accepted = true;
                return;
            }
        }
        catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or System.Runtime.InteropServices.COMException)
        {
            System.Diagnostics.Debug.WriteLine($"Browser download handoff: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
        try
        {
            var message = _attachments is null ? "Downloads are unavailable in this preview. No file was saved." :
                "This preview only saves approved website attachments. No file was saved.";
            string? uriText = null;
            try { uriText = operation?.Uri; }
            catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or System.Runtime.InteropServices.COMException) { }
            if (Uri.TryCreate(uriText, UriKind.Absolute, out var uri) && IsCurrentAttachment(uri))
                ReturnToPage(uri, message);
            else SetNotice(message);
        }
        finally
        {
            if (!accepted) operation?.Dispose();
        }
    }

    private bool OnAttachment(Uri address, BrowserDownloadRequest? request)
    {
        if (!IsCurrentAttachment(address)) return false;
        var (offered, notice) = request is not null ? requestDownload!(request) :
            (false, "This download address or filename is not supported. No file was saved.");
        ReturnToPage(address, notice);
        return offered;
    }

    private bool IsCurrentAttachment(Uri uri) => Address is { } target && _navigation is not null &&
        BrowserDownloadRequest.SameAddress(target, uri);

    private void ReturnToPage(Uri attachment, string notice)
    {
        _attachmentAddress = attachment;
        _navigation = null;
        IsLoading = false;
        Address = _pageAddress;
        Update(_pageAddress is null ? BrowserLoadState.New : BrowserLoadState.Ready, notice);
    }

    private void OnProcessFailed(CoreWebView2 sender, CoreWebView2ProcessFailedEventArgs args)
    {
        if (args.ProcessFailedKind is CoreWebView2ProcessFailedKind.BrowserProcessExited or
            CoreWebView2ProcessFailedKind.RenderProcessExited or CoreWebView2ProcessFailedKind.RenderProcessUnresponsive)
            FailEngine("The browser engine stopped. Choose Reload to reopen this page.");
    }

    private void FailEngine(string text)
    {
        _navigation = null;
        IsLoading = false;
        NeedsController = true;
        CanGoBack = CanGoForward = false;
        Update(BrowserLoadState.Failed, text);
    }

    private void Update(BrowserLoadState state, string message)
    {
        State = state;
        SetNotice(message);
    }

    private void SetNotice(string message)
    {
        Notice = message;
        Changed?.Invoke();
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _attachments?.Dispose();
        _attachments = null;
        _downloadSubscription?.Dispose();
        _downloadSubscription = null;
        if (_core is { } core)
        {
            core.ScriptDialogOpening -= OnScriptDialogOpening;
            core.NavigationStarting -= OnStarting;
            core.FrameNavigationStarting -= OnFrameStarting;
            core.ContentLoading -= OnContentLoading;
            core.DOMContentLoaded -= OnDomContentLoaded;
            core.SourceChanged -= OnSourceChanged;
            core.HistoryChanged -= OnHistoryChanged;
            core.DocumentTitleChanged -= OnTitleChanged;
            core.NavigationCompleted -= OnCompleted;
            core.NewWindowRequested -= OnNewWindow;
            core.LaunchingExternalUriScheme -= OnExternalScheme;
            core.PermissionRequested -= OnPermission;
            core.ProcessFailed -= OnProcessFailed;
            core.ContainsFullScreenElementChanged -= OnContainsFullScreenChanged;
            core.WebResourceRequested -= OnWebResourceRequested;
            _core = null;
        }
        Changed = null;
        DestinationCommitted = null;
        VisitCommitted = null;
        FullScreenChanged = null;
        PopupBlocked = null;
        View.Close();
    }
}
