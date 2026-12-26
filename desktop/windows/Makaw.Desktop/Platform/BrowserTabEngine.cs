using System.Globalization;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Makaw.Desktop.Platform;

internal enum BrowserLoadState { New, Starting, Loading, Ready, Failed }

// The shell owns effective visibility and focus. Each live tab owns one controller and
// its navigation history. Downloads are denied unless the shell supplies an isolated host workflow.
internal sealed class BrowserTabEngine(
    Func<BrowserDownloadRequest, (bool Offered, string Notice)>? requestDownload = null,
    string? unapprovedFolder = null,
    Action<Uri>? openInNewTab = null,
    bool isPrivate = false,
    bool devToolsEnabled = true,
    string sitePermissionDefault = "Ask",
    bool mobileUserAgent = false,
    bool doNotTrack = true,
    Func<Uri, CoreWebView2PermissionKind, Task<CoreWebView2PermissionState>>? requestPermission = null,
    Func<Uri, string, long, bool, string?>? resolveDirectDownload = null,
    Action<Uri, string, NativeDownloadOperation>? onDirectDownloadStarted = null) : IDisposable
{
    private const string MobileUserAgentString =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36";

    private CoreWebView2? _core;
    private BrowserAttachmentGate? _attachments;
    private DownloadStartingSubscription? _downloadSubscription;
    private readonly JsDialogFloodGuard _dialogGuard = new();
    private readonly List<SniffedMediaStream> _sniffedStreams = [];
    private readonly Dictionary<string, CoreWebView2PermissionState> _permissionDecisions = new(StringComparer.OrdinalIgnoreCase);
    private string _defaultUserAgent = "";
    private bool _devToolsEnabled = devToolsEnabled;
    private string _sitePermissionDefault = sitePermissionDefault;
    private bool _mobileUserAgent = mobileUserAgent;
    private bool _doNotTrack = doNotTrack;
    private string? _lastFindQuery;
    private int _lastFindIndex = -1;
    private ulong? _navigation;
    private Uri? _pageAddress;
    private Uri? _attachmentAddress;
    private bool _disposed;
    internal bool IsPrivate { get; } = isPrivate;
    internal bool IsMobileUserAgent => _mobileUserAgent;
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
                var environment = await getEnvironment().WaitAsync(TimeSpan.FromSeconds(30), lifetime);
                if (_disposed || lifetime.IsCancellationRequested) return;
                if (IsPrivate)
                {
                    var options = environment.CreateCoreWebView2ControllerOptions();
                    options.ProfileName = "MakawPrivate";
                    options.IsInPrivateModeEnabled = true;
                    await View.EnsureCoreWebView2Async(environment, options).AsTask().WaitAsync(TimeSpan.FromSeconds(30), lifetime);
                }
                else
                {
                    await View.EnsureCoreWebView2Async(environment).AsTask().WaitAsync(TimeSpan.FromSeconds(30), lifetime);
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
        if (unapprovedFolder is not null && !core.Profile.IsInPrivateModeEnabled)
        {
            try
            {
                Directory.CreateDirectory(unapprovedFolder);
                core.Profile.DefaultDownloadFolderPath = unapprovedFolder;
            }
            catch { }
        }
        _core = core;
        var settings = core.Settings;
        _defaultUserAgent = settings.UserAgent;
        settings.IsPasswordAutosaveEnabled = false;
        settings.IsGeneralAutofillEnabled = false;
        settings.AreHostObjectsAllowed = false;
        settings.IsWebMessageEnabled = false;
        settings.AreDevToolsEnabled = _devToolsEnabled;
        settings.AreDefaultContextMenusEnabled = true;
        settings.AreBrowserAcceleratorKeysEnabled = true;
        settings.AreDefaultScriptDialogsEnabled = false;
        if (_mobileUserAgent) settings.UserAgent = MobileUserAgentString;
        try
        {
            core.Profile.PreferredTrackingPreventionLevel = (_doNotTrack || BrowserContentShield.BlockTrackers)
                ? CoreWebView2TrackingPreventionLevel.Balanced
                : CoreWebView2TrackingPreventionLevel.None;
        }
        catch { }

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

    internal async Task<(int Current, int Total)> FindInPageAsync(string query, bool backwards)
    {
        if (_core is not { } core || _disposed || NeedsController || string.IsNullOrEmpty(query)) return (0, 0);
        try
        {
            var sameQuery = string.Equals(_lastFindQuery, query, StringComparison.Ordinal);
            _lastFindQuery = query;
            var step = backwards ? -1 : 1;
            var startIdx = sameQuery ? _lastFindIndex + step : (backwards ? -1 : 0);
            var escaped = JsonSerializer.Serialize(query);
            var script = $$"""
                (() => {
                  const q = {{escaped}};
                  const lower = q.toLowerCase();
                  document.querySelectorAll('mark[data-makaw-find="1"]').forEach(m => {
                    const p = m.parentNode;
                    if (!p) return;
                    p.replaceChild(document.createTextNode(m.textContent || ''), m);
                    p.normalize();
                  });
                  if (!q || !document.body) return { current: 0, total: 0 };
                  const skip = new Set(['SCRIPT','STYLE','NOSCRIPT','TEXTAREA','INPUT','SELECT']);
                  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
                    acceptNode(node) {
                      const el = node.parentElement;
                      if (!el || skip.has(el.tagName)) return NodeFilter.FILTER_REJECT;
                      const cs = getComputedStyle(el);
                      if (cs.display === 'none' || cs.visibility === 'hidden') return NodeFilter.FILTER_REJECT;
                      return (node.nodeValue || '').toLowerCase().includes(lower) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
                    }
                  });
                  const nodes = [];
                  let n;
                  while ((n = walker.nextNode())) nodes.push(n);
                  const marks = [];
                  for (const textNode of nodes) {
                    const val = textNode.nodeValue || '';
                    const valLower = val.toLowerCase();
                    let pos = 0, idx;
                    const frag = document.createDocumentFragment();
                    while ((idx = valLower.indexOf(lower, pos)) !== -1) {
                      if (idx > pos) frag.appendChild(document.createTextNode(val.slice(pos, idx)));
                      const mark = document.createElement('mark');
                      mark.setAttribute('data-makaw-find', '1');
                      mark.style.cssText = 'background:#fde047;color:#111827;border-radius:2px;padding:0 1px;';
                      mark.textContent = val.slice(idx, idx + q.length);
                      frag.appendChild(mark);
                      marks.push(mark);
                      pos = idx + q.length;
                    }
                    if (pos < val.length) frag.appendChild(document.createTextNode(val.slice(pos)));
                    textNode.parentNode && textNode.parentNode.replaceChild(frag, textNode);
                  }
                  const total = marks.length;
                  if (total === 0) return { current: 0, total: 0 };
                  let target = {{startIdx}};
                  target = ((target % total) + total) % total;
                  const active = marks[target];
                  active.style.cssText = 'background:#fb923c;color:#111827;border-radius:2px;padding:0 1px;outline:2px solid #ea580c;';
                  active.scrollIntoView({ block: 'center', inline: 'nearest' });
                  return { current: target + 1, total };
                })()
                """;
            var raw = await core.ExecuteScriptAsync(script);
            using var doc = JsonDocument.Parse(raw);
            var current = doc.RootElement.TryGetProperty("current", out var c) ? c.GetInt32() : 0;
            var total = doc.RootElement.TryGetProperty("total", out var t) ? t.GetInt32() : 0;
            _lastFindIndex = current > 0 ? current - 1 : -1;
            return (current, total);
        }
        catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException or JsonException)
        {
            return (0, 0);
        }
    }

    internal async Task ClearFindSelectionAsync()
    {
        _lastFindQuery = null;
        _lastFindIndex = -1;
        if (_core is not { } core || _disposed || NeedsController) return;
        try
        {
            await core.ExecuteScriptAsync("""
                (() => {
                  document.querySelectorAll('mark[data-makaw-find="1"]').forEach(m => {
                    const p = m.parentNode;
                    if (!p) return;
                    p.replaceChild(document.createTextNode(m.textContent || ''), m);
                    p.normalize();
                  });
                  window.getSelection()?.removeAllRanges();
                })()
                """);
        }
        catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException) { }
    }

    internal void SetDevToolsEnabled(bool enabled)
    {
        _devToolsEnabled = enabled;
        if (_core is { } core && !_disposed && !NeedsController) core.Settings.AreDevToolsEnabled = enabled;
    }

    internal void SetSitePermissionPolicy(string policy, bool doNotTrack)
    {
        _sitePermissionDefault = policy;
        _doNotTrack = doNotTrack;
        if (_core is { } core && !_disposed && !NeedsController)
        {
            try
            {
                core.Profile.PreferredTrackingPreventionLevel = (doNotTrack || BrowserContentShield.BlockTrackers)
                    ? CoreWebView2TrackingPreventionLevel.Balanced
                    : CoreWebView2TrackingPreventionLevel.None;
            }
            catch { }
        }
    }

    internal void SetMobileUserAgent(bool mobile)
    {
        _mobileUserAgent = mobile;
        if (_core is { } core && !_disposed && !NeedsController)
        {
            core.Settings.UserAgent = mobile ? MobileUserAgentString : _defaultUserAgent;
            Reload();
        }
        Changed?.Invoke();
    }

    internal void OpenDevTools()
    {
        if (_core is { } core && !_disposed && !NeedsController)
        {
            core.Settings.AreDevToolsEnabled = true;
            try { core.OpenDevToolsWindow(); } catch { }
        }
    }

    internal void ShowPrintUi()
    {
        if (_core is { } core && !_disposed && !NeedsController)
        {
            try { core.ShowPrintUI(CoreWebView2PrintDialogKind.Browser); } catch { }
        }
    }

    internal async Task<bool> PrintToPdfAsync(string path)
    {
        if (_core is not { } core || _disposed || NeedsController) return false;
        return await core.PrintToPdfAsync(path, null);
    }

    internal async Task<bool> CaptureScreenshotAsync(string path)
    {
        if (_core is not { } core || _disposed || NeedsController) return false;
        using var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
        await core.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, stream);
        stream.Seek(0);
        using var read = stream.AsStreamForRead();
        await using var fs = File.Create(path);
        await read.CopyToAsync(fs);
        return true;
    }

    internal async Task<bool> EnterReaderModeAsync(bool darkTheme)
    {
        if (_core is not { } core || _disposed || NeedsController) return false;
        try
        {
            var raw = await core.ExecuteScriptAsync("""
                (() => {
                  const title = document.title || location.hostname;
                  const root = document.querySelector('article, main, [role="main"]') || document.body;
                  const clone = root ? root.cloneNode(true) : null;
                  if (!clone) return null;
                  clone.querySelectorAll('script,style,nav,aside,footer,header,form,iframe,ins,.adsbygoogle').forEach(e => e.remove());
                  const blocks = Array.from(clone.querySelectorAll('h1,h2,h3,p,blockquote,li,pre'))
                    .map(el => ({ tag: el.tagName.toLowerCase(), text: (el.innerText || '').trim() }))
                    .filter(b => b.text.length > 0 && (b.tag !== 'li' || b.text.length > 8))
                    .slice(0, 400);
                  return { title, url: location.href, blocks };
                })()
                """);
            using var doc = JsonDocument.Parse(raw);
            if (doc.RootElement.ValueKind != JsonValueKind.Object) return false;
            var title = doc.RootElement.TryGetProperty("title", out var t) ? t.GetString() ?? "Reader View" : "Reader View";
            var url = doc.RootElement.TryGetProperty("url", out var u) ? u.GetString() ?? "" : "";
            var sb = new System.Text.StringBuilder();
            var bg = darkTheme ? "#111827" : "#f8fafc";
            var fg = darkTheme ? "#e5e7eb" : "#0f172a";
            var muted = darkTheme ? "#9ca3af" : "#475569";
            var link = darkTheme ? "#60a5fa" : "#2563eb";
            var card = darkTheme ? "#1f2937" : "#ffffff";
            sb.Append($"<!doctype html><html><head><meta charset='utf-8'><title>{System.Net.WebUtility.HtmlEncode(title)}</title>");
            sb.Append($"<style>body{{margin:0;background:{bg};color:{fg};font:18px/1.75 Georgia,'Segoe UI',serif;}}main{{max-width:1040px;margin:28px auto;padding:32px 44px;background:{card};border-radius:12px;}}h1{{font-family:'Segoe UI',sans-serif;line-height:1.25;margin-top:0;}}a{{color:{link};}}.meta{{color:{muted};font:13px 'Segoe UI',sans-serif;margin-bottom:24px;}}pre{{overflow-x:auto;padding:12px;border-radius:8px;background:rgba(128,128,128,0.12);font-size:14px;}}blockquote{{border-left:3px solid {link};padding-left:14px;margin-left:0;color:{muted};}}</style></head><body><main>");
            sb.Append($"<div class='meta'>Makaw Reader Mode · <a href='{System.Net.WebUtility.HtmlEncode(url)}'>Return to original page</a></div>");
            sb.Append($"<h1>{System.Net.WebUtility.HtmlEncode(title)}</h1>");
            if (doc.RootElement.TryGetProperty("blocks", out var blocks) && blocks.ValueKind == JsonValueKind.Array)
            {
                foreach (var b in blocks.EnumerateArray())
                {
                    var tag = b.TryGetProperty("tag", out var tg) ? tg.GetString() ?? "p" : "p";
                    var txt = b.TryGetProperty("text", out var tx) ? tx.GetString() ?? "" : "";
                    var safeTag = tag is "h1" or "h2" or "h3" or "blockquote" or "pre" or "li" or "p" ? tag : "p";
                    sb.Append($"<{safeTag}>{System.Net.WebUtility.HtmlEncode(txt)}</{safeTag}>");
                }
            }
            sb.Append("</main></body></html>");
            core.NavigateToString(sb.ToString());
            SetNotice("Reader Mode enabled");
            return true;
        }
        catch { return false; }
    }

    internal async Task ClearProfileDataAsync(CoreWebView2BrowsingDataKinds kinds, DateTimeOffset? since = null)
    {
        if (_core is not { } core || _disposed || NeedsController) return;
        try
        {
            if (since is { } start)
                await core.Profile.ClearBrowsingDataAsync(kinds, start, DateTimeOffset.UtcNow);
            else
                await core.Profile.ClearBrowsingDataAsync(kinds);
        }
        catch { }
    }

    internal async Task ClearPrivateProfileDataAsync()
    {
        if (_core is not { } core || _disposed || NeedsController || !IsPrivate) return;
        try
        {
            await core.Profile.ClearBrowsingDataAsync(CoreWebView2BrowsingDataKinds.AllProfile)
                .AsTask().WaitAsync(TimeSpan.FromSeconds(4));
        }
        catch { }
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

        if (BrowserContentShield.HttpsOnlyMode &&
            uri.Scheme == Uri.UriSchemeHttp &&
            !uri.IsLoopback &&
            !BrowserContentShield.IsSitePaused(uri.IdnHost))
        {
            args.Cancel = true;
            var upgraded = new UriBuilder(uri) { Scheme = Uri.UriSchemeHttps, Port = uri.IsDefaultPort ? -1 : uri.Port }.Uri;
            SetNotice($"Upgrading to HTTPS ({upgraded.IdnHost})…");
            RunNavigation(core => core.Navigate(upgraded.AbsoluteUri));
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

    private void OnFrameStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
    {
        if (args.Uri == "about:blank" || args.Uri == "about:srcdoc") return;
        if (!Uri.TryCreate(args.Uri, UriKind.Absolute, out var uri) || !BrowserAddress.Allows(uri))
        {
            args.Cancel = true;
            return;
        }
        var pageHost = _pageAddress?.IdnHost ?? Address?.IdnHost;
        if (BrowserContentShield.Enabled && !BrowserContentShield.IsSitePaused(pageHost) &&
            (BrowserContentShield.BlockAds || BrowserContentShield.BlockTrackers || BrowserContentShield.BlockMalware) &&
            BrowserContentShield.IsBlockedAdHost(uri))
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

    private async void OnPermission(CoreWebView2 sender, CoreWebView2PermissionRequestedEventArgs args)
    {
        args.SavesInProfile = false;
        if (!Uri.TryCreate(args.Uri, UriKind.Absolute, out var uri))
        {
            args.State = CoreWebView2PermissionState.Deny;
            return;
        }
        var key = $"{uri.Scheme}://{uri.Authority}|{args.PermissionKind}";
        if (_permissionDecisions.TryGetValue(key, out var cached))
        {
            args.State = cached;
            return;
        }
        if (args.PermissionKind == CoreWebView2PermissionKind.Notifications &&
            BrowserContentShield.Enabled && BrowserContentShield.BlockNotifications &&
            !BrowserContentShield.IsSitePaused(uri.IdnHost))
        {
            args.State = CoreWebView2PermissionState.Deny;
            _permissionDecisions[key] = CoreWebView2PermissionState.Deny;
            SetNotice($"Shield blocked notification prompt from {uri.IdnHost}.");
            return;
        }
        if (string.Equals(_sitePermissionDefault, "Block", StringComparison.OrdinalIgnoreCase))
        {
            args.State = CoreWebView2PermissionState.Deny;
            _permissionDecisions[key] = CoreWebView2PermissionState.Deny;
            return;
        }
        if (requestPermission is null)
        {
            args.State = CoreWebView2PermissionState.Default;
            return;
        }
        var deferral = args.GetDeferral();
        try
        {
            var decision = await requestPermission(uri, args.PermissionKind);
            _permissionDecisions[key] = decision;
            args.State = decision;
        }
        catch
        {
            args.State = CoreWebView2PermissionState.Deny;
        }
        finally
        {
            deferral.Complete();
        }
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

            if (resolveDirectDownload is not null &&
                Uri.TryCreate(operation.Uri, UriKind.Absolute, out var dlUri))
            {
                var rawPath = operation.ResultFilePath;
                var candidateName = !string.IsNullOrWhiteSpace(rawPath)
                    ? Path.GetFileName(rawPath)
                    : dlUri.Segments.LastOrDefault()?.Trim('/') ?? "download.bin";
                if (string.IsNullOrWhiteSpace(candidateName)) candidateName = "download.bin";

                var ext = Path.GetExtension(candidateName).ToLowerInvariant();
                var dangerous = BrowserContentShield.Enabled && BrowserContentShield.BlockDriveByDownloads &&
                                ext is ".exe" or ".msi" or ".bat" or ".cmd" or ".ps1" or ".vbs" or ".scr" or ".pif" or ".hta";
                if (dangerous)
                {
                    SetNotice($"Blocked potentially dangerous drive-by file ({candidateName}).");
                    return;
                }

                var targetPath = resolveDirectDownload(dlUri, candidateName, operation.TotalBytesToReceive, IsPrivate);
                if (!string.IsNullOrWhiteSpace(targetPath))
                {
                    args.SetResultFilePath(targetPath);
                    args.SetCancel(false);
                    args.SetHandled(true);
                    accepted = true;
                    onDirectDownloadStarted?.Invoke(dlUri, targetPath, operation);
                    return;
                }
            }
        }
        catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or System.Runtime.InteropServices.COMException)
        {
            System.Diagnostics.Debug.WriteLine($"Browser download handoff: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
        try
        {
            var message = resolveDirectDownload is null
                ? "Downloads are disabled in this configuration."
                : "Download was cancelled or could not be verified.";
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
