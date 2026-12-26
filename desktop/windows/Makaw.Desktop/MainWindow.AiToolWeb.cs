using System.Diagnostics;
using System.Text.Json;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Makaw.Desktop;

/// <summary>
/// WebView2 bridge for the full-width Makaw AI studio conversation renderer
/// (<c>Assets/AiChat/chat.html</c>), handling rich Markdown/tables/code/math/SVG
/// streaming updates, theme sync, clickable links, and per-message exports.
/// </summary>
public sealed partial class MainWindow
{
    private bool _aiWebInitialized;
    private bool _aiWebReady;
    private bool _aiWebFailed;
    private bool _aiWebLoadedHooked;
    private bool _aiThemeHooked;
    private Task? _aiWebInitTask;
    private DateTime _aiWebLastStreamPost = DateTime.MinValue;

    private bool AiWebActive => _unified && AiToolWebView is not null && _aiWebReady && !_aiWebFailed;

    private void EnsureAiToolWeb()
    {
        if (!_unified || _aiWebInitialized || _aiWebInitTask is not null || _aiWebFailed || _closing) return;
        if (!_aiThemeHooked)
        {
            _aiThemeHooked = true;
            Root.ActualThemeChanged += (_, _) => SyncAiToolWebTheme();
        }
        if (AiToolWebView is null || !AiToolWebView.IsLoaded)
        {
            if (AiToolWebView is not null && !_aiWebLoadedHooked)
            {
                _aiWebLoadedHooked = true;
                AiToolWebView.Loaded += OnAiToolWebViewLoaded;
            }
            return;
        }
        _aiWebInitTask = InitializeAiToolWebAsync();
    }

    private void OnAiToolWebViewLoaded(object sender, RoutedEventArgs e)
    {
        if (AiToolWebView is not null) AiToolWebView.Loaded -= OnAiToolWebViewLoaded;
        _aiWebLoadedHooked = false;
        EnsureAiToolWeb();
    }

    private async Task InitializeAiToolWebAsync()
    {
        try
        {
            var profile = string.IsNullOrEmpty(_profilePath)
                ? Path.Combine(Path.GetTempPath(), "MakawDesktopAiChat")
                : _profilePath;
            var dataPath = Path.Combine(profile, "aichat-webview2");
            Directory.CreateDirectory(dataPath);

            var env = await CoreWebView2Environment.CreateWithOptionsAsync(null, dataPath, null).AsTask();
            await AiToolWebView.EnsureCoreWebView2Async(env);
            var core = AiToolWebView.CoreWebView2 ?? throw new InvalidOperationException("Missing AiTool WebView2 controller.");
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = true;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = true;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsZoomControlEnabled = false;
            core.WebMessageReceived += OnAiToolWebMessage;

            var aiAssets = Path.Combine(AppContext.BaseDirectory, "Assets", "AiChat");
            var docsAssets = Path.Combine(AppContext.BaseDirectory, "Assets", "DocsPro");
            core.SetVirtualHostNameToFolderMapping("makaw.aichat", aiAssets, CoreWebView2HostResourceAccessKind.Allow);
            core.SetVirtualHostNameToFolderMapping("makaw.docs", docsAssets, CoreWebView2HostResourceAccessKind.Allow);
            core.Navigate("https://makaw.aichat/chat.html");
            _aiWebInitialized = true;
        }
        catch (Exception ex)
        {
            _aiWebFailed = true;
            _aiWebReady = false;
            _aiWebInitTask = null;
            Debug.WriteLine($"AiTool WebView: {ex.GetType().Name} (0x{ex.HResult:X8})");
            if (!_closing && AiToolWebView is not null)
            {
                AiToolWebView.Opacity = 0;
                AiToolWebView.IsHitTestVisible = false;
                AiToolWebView.Visibility = Visibility.Collapsed;
                AutomationProperties.SetHelpText(AiToolWebView, $"AiChat fallback active: {ex.GetType().Name}");
            }
            if (AiToolList is not null) AiToolList.IsHitTestVisible = true;
        }
    }

    private void OnAiToolWebMessage(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        try
        {
            using var doc = JsonDocument.Parse(args.WebMessageAsJson);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("type", out var typeEl)) return;
            var type = typeEl.GetString();

            if (type == "ready")
            {
                var w = root.TryGetProperty("width", out var wEl) && wEl.TryGetInt32(out var wi) ? wi : 0;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing) return;
                    _aiWebReady = true;
                    AiToolWebView.Visibility = Visibility.Visible;
                    AiToolWebView.Opacity = 1;
                    AiToolWebView.IsHitTestVisible = true;
                    AiToolList.IsHitTestVisible = false;
                    AutomationProperties.SetHelpText(AiToolWebView, $"AiChat ready;msgs={_aiToolMessages.Count};tables=0;code=0;math=0;svgs=0;width={w}");
                    SyncAiToolWebTheme();
                    SyncAiToolWebThread();
                });
                return;
            }

            if (type == "stats")
            {
                var msgs = root.TryGetProperty("msgs", out var mEl) && mEl.TryGetInt32(out var mv) ? mv : 0;
                var tables = root.TryGetProperty("tables", out var tEl) && tEl.TryGetInt32(out var tv) ? tv : 0;
                var code = root.TryGetProperty("code", out var cEl) && cEl.TryGetInt32(out var cv) ? cv : 0;
                var math = root.TryGetProperty("math", out var maEl) && maEl.TryGetInt32(out var mav) ? mav : 0;
                var svgs = root.TryGetProperty("svgs", out var sEl) && sEl.TryGetInt32(out var sv) ? sv : 0;
                var width = root.TryGetProperty("width", out var wdEl) && wdEl.TryGetInt32(out var wv) ? wv : 0;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing || AiToolWebView is null) return;
                    AutomationProperties.SetHelpText(
                        AiToolWebView,
                        $"AiChat ready;msgs={msgs};tables={tables};code={code};math={math};svgs={svgs};width={width}");
                });
                return;
            }

            if (type == "openLink")
            {
                var url = root.TryGetProperty("url", out var uEl) ? uEl.GetString() : null;
                if (!string.IsNullOrWhiteSpace(url) && Uri.TryCreate(url, UriKind.Absolute, out var uri) &&
                    (uri.Scheme == Uri.UriSchemeHttp || uri.Scheme == Uri.UriSchemeHttps))
                {
                    DispatcherQueue.TryEnqueue(() =>
                    {
                        if (_closing) return;
                        AiToolPanel.Visibility = Visibility.Collapsed;
                        OpenUrlInNewTab(uri);
                    });
                }
                return;
            }

            if (type == "usePrompt")
            {
                var prompt = root.TryGetProperty("prompt", out var pEl) ? pEl.GetString() ?? "" : "";
                var modeStr = root.TryGetProperty("mode", out var mEl) ? mEl.GetString() ?? "" : "";
                var autoSend = root.TryGetProperty("autoSend", out var sEl) && sEl.ValueKind == JsonValueKind.True;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing) return;
                    if (Enum.TryParse<AiAssistantMode>(modeStr, ignoreCase: true, out var parsedMode))
                        SelectAiMode(parsedMode);
                    AiToolInput.Text = prompt;
                    AiToolInput.Select(AiToolInput.Text.Length, 0);
                    AiToolInput.Focus(FocusState.Programmatic);
                    RefreshCommands();
                    if (autoSend && !_aiToolStreaming) _ = SendAiToolPromptAsync();
                });
                return;
            }

            if (type == "msgAction")
            {
                var action = root.TryGetProperty("action", out var aEl) ? aEl.GetString() ?? "" : "";
                var index = root.TryGetProperty("index", out var iEl) && iEl.TryGetInt32(out var iv) ? iv : -1;
                var payload = root.TryGetProperty("payload", out var pEl) ? pEl.GetString() ?? "" : "";
                var lang = root.TryGetProperty("lang", out var lEl) ? lEl.GetString() ?? "" : "";
                DispatcherQueue.TryEnqueue(() => HandleAiWebMessageAction(action, index, payload, lang));
            }
        }
        catch { }
    }

    private void HandleAiWebMessageAction(string action, int index, string payload, string lang)
    {
        if (_closing) return;
        if (action == "editPrompt")
        {
            EditAiPromptMessage(index);
            return;
        }
        if (action == "regenerate")
        {
            _ = RegenerateAiReplyAsync(index);
            return;
        }

        var markdown = !string.IsNullOrWhiteSpace(payload)
            ? payload
            : (index >= 0 && index < _aiToolMessages.Count ? _aiToolMessages[index].Body : LastAiReply());
        if (string.IsNullOrWhiteSpace(markdown)) return;

        switch (action)
        {
            case "openInDocs":
                OpenAiReplyInDocsPro(markdown);
                break;
            case "openInSheets":
                OpenAiReplyInSheets(markdown);
                break;
            case "openInSlides":
                OpenAiReplyInSlides(markdown);
                break;
            case "openInLatex":
                OpenAiReplyInLatex(markdown);
                break;
            case "openInAnvil":
                _ = OpenAiReplyInAnvilAsync(string.IsNullOrWhiteSpace(lang) ? markdown : $"```{lang}\n{markdown}\n```");
                break;
            case "runInTerminal":
                RunAiCommandInTerminal(markdown, lang);
                break;
            case "insertSheets":
                InsertAiReplyIntoSheetsFromMarkdown(markdown);
                break;
            case "exportDocx":
                _ = ExportAiContentAsAsync("docx", markdown);
                break;
            case "exportPdf":
                _ = ExportAiContentAsAsync("pdf", markdown);
                break;
            case "exportHtml":
                _ = ExportAiContentAsAsync("html", markdown);
                break;
            case "exportXlsx":
                _ = ExportAiContentAsAsync("xlsx", markdown);
                break;
            case "exportPptx":
                _ = ExportAiContentAsAsync("pptx", markdown);
                break;
            case "exportTex":
                _ = ExportAiContentAsAsync("tex", markdown);
                break;
            case "exportMd":
                _ = ExportAiContentAsAsync("md", markdown);
                break;
            case "exportSvg":
                _ = ExportAiContentAsAsync("svg", markdown);
                break;
            case "saveCode":
            {
                var fenced = string.IsNullOrWhiteSpace(lang) ? markdown : $"```{lang}\n{markdown}\n```";
                _ = ExportAiContentAsAsync("code", fenced);
                break;
            }
        }
    }

    private void PostAiWebMessage(object payload)
    {
        if (!AiWebActive) return;
        try
        {
            AiToolWebView.CoreWebView2?.PostWebMessageAsJson(JsonSerializer.Serialize(payload));
        }
        catch { }
    }

    private void SyncAiToolWebTheme()
    {
        var theme = Root.ActualTheme == ElementTheme.Light ? "light" : "dark";
        PostAiWebMessage(new { type = "setTheme", theme });
    }

    private void SyncAiToolWebThread()
    {
        if (!AiWebActive) return;
        var session = ActiveAiChatSession();
        var serialized = _aiToolMessages.Select((m, idx) =>
        {
            var atts = session is not null && idx < session.Messages.Count
                ? session.Messages[idx].Attachments?.Select(a => new
                {
                    kind = a.Kind,
                    label = a.Label,
                    imageDataUri = a.ImageDataUri,
                }).ToArray()
                : null;
            return new
            {
                role = m.Role,
                isUser = m.IsUser,
                isWelcome = idx == 0 && !m.IsUser && _aiToolMessages.Count == 1 && m.Body == AiChatSessionStore.WelcomeText,
                timestamp = m.Timestamp,
                body = m.Body,
                attachments = atts,
            };
        }).ToArray();

        PostAiWebMessage(new { type = "renderThread", messages = serialized });
    }

    private void SyncAiToolStreamingUpdate(int index, string body)
    {
        if (!AiWebActive) return;
        var now = DateTime.UtcNow;
        if ((now - _aiWebLastStreamPost).TotalMilliseconds < 65) return;
        _aiWebLastStreamPost = now;
        PostAiWebMessage(new { type = "updateMessage", index, body });
    }
}
