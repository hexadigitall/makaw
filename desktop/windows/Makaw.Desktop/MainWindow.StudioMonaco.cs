using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private bool _studioMonacoInitialized;
    private bool _studioMonacoReady;
    private bool _studioMonacoFailed;
    private bool _studioPlainTextMode;
    private bool _studioSyncingFromMonaco;
    private bool _studioMinimapEnabled = true;
    private bool _studioMonacoLastReadOnly;
    private Task? _studioMonacoInit;
    private int _studioMonacoLine = 1;
    private int _studioMonacoCol = 1;
    private int _studioDiagErrors;
    private int _studioDiagWarnings;
    private List<StudioDiagnostic> _studioDiagnostics = [];
    private int _studioDiagCursor = -1;

    private bool StudioMonacoActive =>
        _unified && _studio.Document is not null && _studioMonacoReady && !_studioMonacoFailed && !_studioPlainTextMode;

    private Control[] RegisterStudioMonacoCommands()
    {
        if (!_unified) return [];
        Add("StudioEditorModeToggle", ToggleStudioEditorMode, () => _unified && !_closing && !_studioClosePrompt);
        Add("StudioMinimapToggle", ToggleStudioMinimap, () => _unified && !_closing && !_studioClosePrompt);
        Add("StudioProblemsNext", JumpToNextStudioProblem, () => InStudio && _studio.Document is not null);
        StudioEditorModeButton.Visibility = Visibility.Visible;
        StudioProblemsButton.Visibility = Visibility.Visible;
        return [StudioEditorModeButton, StudioEditorModeMenu, StudioMinimapMenu, StudioProblemsButton];
    }

    private bool StudioUsesLargeFileFastPath(StudioDocument? doc) =>
        _unified && doc is { Text.IsLargeFile: true } && !_studioPlainTextMode && !_studioMonacoFailed;

    private void ToggleStudioEditorMode()
    {
        if (!_studioPlainTextMode && _studio.Document is { Text.IsLargeFile: true })
        {
            StudioMessageText("Files >= 2 MiB stay in Monaco for virtualized large-file performance.");
            return;
        }
        _studioPlainTextMode = !_studioPlainTextMode;
        if (!_studioPlainTextMode && _studio.Document is not null)
        {
            EnsureStudioMonacoWeb();
        }
        ApplyStudioEditorSurface();
        if (StudioMonacoActive)
        {
            OpenActiveDocumentInMonaco(focus: InStudio);
        }
        RunStudioHostDiagnostics();
        UpdateStudioEditorState();
        FocusStudioEditor();
    }

    private void ToggleStudioMinimap()
    {
        _studioMinimapEnabled = !_studioMinimapEnabled;
        StudioMinimapMenu.Text = _studioMinimapEnabled ? "Minimap: On" : "Minimap: Off";
        SyncStudioMonacoOptions();
    }

    private void JumpToNextStudioProblem()
    {
        if (_studio.Document is null) return;
        if (StudioMonacoActive)
        {
            PostStudioMonacoMessage(new { type = "nextMarker" });
            StudioMonacoWebView.Focus(FocusState.Programmatic);
            return;
        }

        if (_studioDiagnostics.Count == 0)
        {
            StudioMessageText("No problems in the active file.");
            return;
        }

        _studioDiagCursor = (_studioDiagCursor + 1) % _studioDiagnostics.Count;
        var diag = _studioDiagnostics[_studioDiagCursor];
        var text = StudioEditor.Text ?? "";
        var offset = FindOffsetForLineColumn(text, diag.StartLine, diag.StartColumn);
        StudioEditor.Focus(FocusState.Programmatic);
        StudioEditor.Select(offset, Math.Min(1, Math.Max(0, text.Length - offset)));
        StudioMessageText($"Ln {diag.StartLine}, Col {diag.StartColumn}: {diag.Message}");
    }

    private static int FindOffsetForLineColumn(string text, int targetLine, int targetCol)
    {
        var line = 1;
        var i = 0;
        while (i < text.Length && line < targetLine)
        {
            if (text[i] == '\r')
            {
                if (i + 1 < text.Length && text[i + 1] == '\n') i++;
                line++;
            }
            else if (text[i] == '\n')
            {
                line++;
            }
            i++;
        }

        var col = 1;
        while (i < text.Length && col < targetCol && text[i] != '\r' && text[i] != '\n')
        {
            i++;
            col++;
        }
        return i;
    }

    private void EnsureStudioMonacoWeb()
    {
        if (!_unified || _studioMonacoInitialized || _studioMonacoInit is not null || _studioMonacoFailed || _closing) return;
        _studioMonacoInit = InitializeStudioMonacoWebAsync();
    }

    private async Task InitializeStudioMonacoWebAsync()
    {
        try
        {
            var profile = string.IsNullOrEmpty(_profilePath)
                ? Path.Combine(Path.GetTempPath(), "MakawDesktopMonaco") : _profilePath;
            var dataPath = Path.Combine(profile, "monaco-webview2");
            Directory.CreateDirectory(dataPath);
            var environment = await CoreWebView2Environment.CreateWithOptionsAsync(null, dataPath, null).AsTask();
            await StudioMonacoWebView.EnsureCoreWebView2Async(environment);
            var core = StudioMonacoWebView.CoreWebView2 ?? throw new InvalidOperationException("Missing Monaco WebView2 controller.");
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = true;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = true;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsZoomControlEnabled = false;
            core.WebMessageReceived += OnStudioMonacoWebMessage;
            var assets = Path.Combine(AppContext.BaseDirectory, "Assets", "Monaco");
            core.SetVirtualHostNameToFolderMapping("makaw.monaco", assets, CoreWebView2HostResourceAccessKind.Allow);
            core.Navigate("https://makaw.monaco/editor.html");
            _studioMonacoInitialized = true;
        }
        catch (Exception ex)
        {
            _studioMonacoFailed = true;
            _studioMonacoReady = false;
            _studioMonacoInit = null;
            Debug.WriteLine($"Monaco WebView: {ex.GetType().Name} (0x{ex.HResult:X8})");
            if (!_closing)
            {
                AutomationProperties.SetName(StudioMonacoWebView, "Code editor (Monaco unavailable)");
                ApplyStudioEditorSurface();
                RunStudioHostDiagnostics();
                UpdateStudioEditorState();
            }
        }
    }

    private void OnStudioMonacoWebMessage(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        try
        {
            using var document = JsonDocument.Parse(args.WebMessageAsJson);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("type", out var typeElement)) return;
            var type = typeElement.GetString();

            if (type == "warning")
            {
                var message = root.TryGetProperty("message", out var msgEl) ? msgEl.GetString() ?? "" : "";
                Debug.WriteLine($"Monaco warning: {message}");
            }
            else if (type == "error")
            {
                var message = root.TryGetProperty("message", out var msgEl) ? msgEl.GetString() ?? "" : "";
                Debug.WriteLine($"Monaco script error: {message}");
                if (_studioMonacoReady || message.Contains("ResizeObserver loop", StringComparison.OrdinalIgnoreCase)) return;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing || _studioMonacoReady) return;
                    _studioMonacoFailed = true;
                    _studioMonacoReady = false;
                    AutomationProperties.SetName(StudioMonacoWebView, "Code editor (Monaco unavailable)");
                    ApplyStudioEditorSurface();
                    RunStudioHostDiagnostics();
                    UpdateStudioEditorState();
                });
            }
            else if (type == "ready")
            {
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing) return;
                    _studioMonacoReady = true;
                    AutomationProperties.SetName(StudioMonacoWebView, "Code editor (Monaco ready)");
                    ApplyStudioEditorSurface();
                    if (_studio.Document is not null && !_studioPlainTextMode)
                    {
                        OpenActiveDocumentInMonaco(focus: InStudio && StudioEditorFocused());
                        RunStudioHostDiagnostics();
                    }
                    UpdateStudioEditorState();
                });
            }
            else if (type == "change")
            {
                var path = root.TryGetProperty("path", out var pathEl) ? pathEl.GetString() : null;
                var text = root.TryGetProperty("text", out var textEl) ? textEl.GetString() : null;
                var line = root.TryGetProperty("line", out var lineEl) && lineEl.TryGetInt32(out var l) ? l : 1;
                var col = root.TryGetProperty("col", out var colEl) && colEl.TryGetInt32(out var c) ? c : 1;
                if (path is null || text is null) return;

                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing || _studio.Document is not { } doc) return;
                    if (!string.Equals(doc.Path, path, StringComparison.OrdinalIgnoreCase)) return;

                    var normalized = StudioText.NormalizeEditor(text);
                    _studioAssigning = true;
                    _studioSyncingFromMonaco = true;
                    try
                    {
                        _studio.Edit(normalized);
                        if (ActiveStudioTab is { } tab && string.Equals(tab.Document.Path, doc.Path, StringComparison.OrdinalIgnoreCase))
                        {
                            tab.Draft = normalized;
                            UpdateStudioTabHeader(tab);
                        }
                        if (!StudioUsesLargeFileFastPath(doc) && StudioEditor.Text != normalized)
                        {
                            StudioEditor.Text = normalized;
                        }
                        _studioMonacoLine = Math.Max(1, line);
                        _studioMonacoCol = Math.Max(1, col);
                        if (!StudioUsesLargeFileFastPath(doc)) UpdateStudioGutter();
                        UpdateStudioEditorState();
                    }
                    finally
                    {
                        _studioSyncingFromMonaco = false;
                        _studioAssigning = false;
                    }
                    RunStudioHostDiagnostics();
                });
            }
            else if (type == "cursor")
            {
                var line = root.TryGetProperty("line", out var lineEl) && lineEl.TryGetInt32(out var l) ? l : 1;
                var col = root.TryGetProperty("col", out var colEl) && colEl.TryGetInt32(out var c) ? c : 1;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing || _studio.Document is null) return;
                    _studioMonacoLine = Math.Max(1, line);
                    _studioMonacoCol = Math.Max(1, col);
                    if (StudioMonacoActive) UpdateStudioEditorState();
                });
            }
            else if (type == "markers")
            {
                var path = root.TryGetProperty("path", out var pathEl) ? pathEl.GetString() : null;
                var errors = root.TryGetProperty("errors", out var errEl) && errEl.TryGetInt32(out var eCount) ? eCount : 0;
                var warnings = root.TryGetProperty("warnings", out var warnEl) && warnEl.TryGetInt32(out var wCount) ? wCount : 0;
                var parsed = new List<StudioDiagnostic>();
                if (root.TryGetProperty("items", out var itemsEl) && itemsEl.ValueKind == JsonValueKind.Array)
                {
                    foreach (var item in itemsEl.EnumerateArray())
                    {
                        parsed.Add(new StudioDiagnostic(
                            item.TryGetProperty("startLine", out var sl) && sl.TryGetInt32(out var slv) ? slv : 1,
                            item.TryGetProperty("startColumn", out var sc) && sc.TryGetInt32(out var scv) ? scv : 1,
                            item.TryGetProperty("endLine", out var el) && el.TryGetInt32(out var elv) ? elv : 1,
                            item.TryGetProperty("endColumn", out var ec) && ec.TryGetInt32(out var ecv) ? ecv : 1,
                            item.TryGetProperty("severity", out var sv) ? sv.GetString() ?? "error" : "error",
                            item.TryGetProperty("message", out var mg) ? mg.GetString() ?? "" : "",
                            item.TryGetProperty("source", out var sr) ? sr.GetString() ?? "monaco" : "monaco"));
                    }
                }
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing || _studio.Document is not { } doc) return;
                    if (!string.Equals(doc.Path, path, StringComparison.OrdinalIgnoreCase)) return;
                    _studioDiagErrors = Math.Max(0, errors);
                    _studioDiagWarnings = Math.Max(0, warnings);
                    _studioDiagnostics = parsed;
                    _studioDiagCursor = -1;
                    UpdateStudioProblemsIndicator();
                    UpdateStudioMonacoHelpText();
                    RefreshStudioProblemsPanel();
                });
            }
            else if (type == "lspRequest" &&
                     root.TryGetProperty("reqId", out var reqIdEl) && reqIdEl.GetString() is { Length: > 0 } reqId &&
                     root.TryGetProperty("method", out var methodEl) && methodEl.GetString() is { Length: > 0 } lspMethod)
            {
                var path = root.TryGetProperty("path", out var pathEl) ? pathEl.GetString() ?? "" : "";
                var line = root.TryGetProperty("line", out var lineEl) && lineEl.TryGetInt32(out var l) ? l : 1;
                var col = root.TryGetProperty("col", out var colEl) && colEl.TryGetInt32(out var c) ? c : 1;
                _ = HandleStudioMonacoLspRequestAsync(reqId, lspMethod, path, line, col);
            }
            else if (type == "command" && root.TryGetProperty("name", out var nameEl) && nameEl.GetString() is { Length: > 0 } cmdName)
            {
                var path = root.TryGetProperty("path", out var pathEl) ? pathEl.GetString() : null;
                var text = root.TryGetProperty("text", out var textEl) ? textEl.GetString() : null;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing) return;
                    if (cmdName == "StudioSave" && path is not null && text is not null && _studio.Document is { } doc &&
                        string.Equals(doc.Path, path, StringComparison.OrdinalIgnoreCase))
                    {
                        var normalized = StudioText.NormalizeEditor(text);
                        _studioAssigning = true;
                        _studioSyncingFromMonaco = true;
                        try
                        {
                            _studio.Edit(normalized);
                            if (ActiveStudioTab is { } tab && string.Equals(tab.Document.Path, doc.Path, StringComparison.OrdinalIgnoreCase))
                            {
                                tab.Draft = normalized;
                                UpdateStudioTabHeader(tab);
                            }
                            if (!StudioUsesLargeFileFastPath(doc) && StudioEditor.Text != normalized) StudioEditor.Text = normalized;
                        }
                        finally
                        {
                            _studioSyncingFromMonaco = false;
                            _studioAssigning = false;
                        }
                    }
                    Execute(cmdName);
                });
            }
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or ObjectDisposedException)
        {
        }
    }

    private string CurrentMonacoTheme() => Root.ActualTheme == ElementTheme.Light ? "vs" : "vs-dark";

    private void ApplyStudioEditorSurface()
    {
        if (!_unified || StudioMonacoWebView is null || StudioEditorScroll is null) return;

        if (_studio.Document is null)
        {
            StudioMonacoWebView.Visibility = Visibility.Collapsed;
            StudioEditorScroll.Visibility = Visibility.Collapsed;
            StudioEditorScroll.IsHitTestVisible = false;
        }
        else
        {
            var largeMonaco = StudioUsesLargeFileFastPath(_studio.Document);
            StudioEditorScroll.Visibility = largeMonaco ? Visibility.Collapsed : Visibility.Visible;
            var wantMonaco = !_studioPlainTextMode && !_studioMonacoFailed;
            var monacoActive = StudioMonacoActive;
            StudioMonacoWebView.Visibility = wantMonaco ? Visibility.Visible : Visibility.Collapsed;
            StudioMonacoWebView.Opacity = monacoActive ? 1 : 0;
            StudioMonacoWebView.IsHitTestVisible = monacoActive;
            StudioMonacoWebView.IsTabStop = monacoActive;
            StudioEditorScroll.Opacity = monacoActive ? 0 : 1;
            StudioEditorScroll.IsHitTestVisible = !monacoActive;
            StudioEditor.IsHitTestVisible = !monacoActive;
            StudioEditor.IsTabStop = !monacoActive;
        }

        var buttonLabel = _studioPlainTextMode ? "Monaco" : "Plain Text";
        if (!Equals(StudioEditorModeButton.Content, buttonLabel)) StudioEditorModeButton.Content = buttonLabel;
        var menuLabel = _studioPlainTextMode ? "Editor: Switch to Monaco" : "Editor: Switch to Plain Text";
        if (StudioEditorModeMenu.Text != menuLabel) StudioEditorModeMenu.Text = menuLabel;
        var modeTip = _studioPlainTextMode
            ? "Switch to the Monaco code editor"
            : _studioMonacoFailed ? "Monaco unavailable; using plain text editor" : "Switch to the plain text editor fallback";
        ToolTipService.SetToolTip(StudioEditorModeButton, modeTip);
        AutomationProperties.SetName(StudioEditorModeButton, buttonLabel);
        UpdateStudioMonacoHelpText();
    }

    private void OpenActiveDocumentInMonaco(bool focus = false)
    {
        if (!_studioMonacoReady || _studioMonacoFailed || _studio.Document is not { } doc) return;
        var lang = StudioCodeLanguage.Resolve(doc.Path);
        PostStudioMonacoMessage(new
        {
            type = "open",
            path = doc.Path,
            language = lang.MonacoId,
            text = _studio.Draft,
            readOnly = !CanUseStudio,
            wordWrap = _studioWordWrap,
            theme = CurrentMonacoTheme(),
            minimap = _studioMinimapEnabled,
            fontSize = _studioFontSize,
            focus,
        });
    }

    private void SyncStudioMonacoOptions()
    {
        if (!_unified || !_studioMonacoReady || _studioMonacoFailed) return;
        _studioMonacoLastReadOnly = !CanUseStudio;
        PostStudioMonacoMessage(new
        {
            type = "options",
            wordWrap = _studioWordWrap,
            readOnly = _studioMonacoLastReadOnly,
            theme = CurrentMonacoTheme(),
            minimap = _studioMinimapEnabled,
            fontSize = _studioFontSize,
        });
    }

    private void SyncStudioMonacoValue(string path, string text)
    {
        if (!_unified || !_studioMonacoReady || _studioMonacoFailed) return;
        PostStudioMonacoMessage(new { type = "setValue", path, text });
    }

    private void RevealOffsetInMonaco(int offset, int length)
    {
        if (!StudioMonacoActive) return;
        PostStudioMonacoMessage(new { type = "revealOffset", offset, length });
    }

    private void CloseDocumentInMonaco(string path)
    {
        if (!_unified || !_studioMonacoReady || _studioMonacoFailed) return;
        PostStudioMonacoMessage(new { type = "close", path });
    }

    private void ClearAllDocumentsInMonaco()
    {
        if (!_unified || !_studioMonacoReady || _studioMonacoFailed) return;
        PostStudioMonacoMessage(new { type = "clearAll" });
    }

    private void RunStudioHostDiagnostics()
    {
        if (!_unified) return;
        if (_studio.Document is not { } doc)
        {
            _studioDiagnostics = [];
            _studioDiagErrors = 0;
            _studioDiagWarnings = 0;
            _studioDiagCursor = -1;
            UpdateStudioProblemsIndicator();
            UpdateStudioMonacoHelpText();
            return;
        }

        var includeJsonFallback = !StudioMonacoActive;
        var hostMarkers = StudioDiagnostics.Analyze(doc.Path, _studio.Draft, includeJsonFallback);
        if (StudioMonacoActive)
        {
            PostStudioMonacoMessage(new
            {
                type = "setHostMarkers",
                path = doc.Path,
                markers = hostMarkers.Select(m => new
                {
                    startLine = m.StartLine,
                    startColumn = m.StartColumn,
                    endLine = m.EndLine,
                    endColumn = m.EndColumn,
                    severity = m.Severity,
                    message = m.Message,
                    source = m.Source,
                }).ToArray(),
            });
        }
        else
        {
            _studioDiagnostics = [.. hostMarkers];
            _studioDiagErrors = hostMarkers.Count(m => m.Severity == "error");
            _studioDiagWarnings = hostMarkers.Count(m => m.Severity == "warning");
            _studioDiagCursor = -1;
            UpdateStudioProblemsIndicator();
            UpdateStudioMonacoHelpText();
            RefreshStudioProblemsPanel();
        }
    }

    private void UpdateStudioProblemsIndicator()
    {
        if (!_unified || StudioProblemsButton is null) return;
        string text;
        if (_studioDiagErrors == 0 && _studioDiagWarnings == 0)
        {
            text = "0 problems";
        }
        else
        {
            var parts = new List<string>(2);
            if (_studioDiagErrors > 0) parts.Add(_studioDiagErrors == 1 ? "1 error" : $"{_studioDiagErrors} errors");
            if (_studioDiagWarnings > 0) parts.Add(_studioDiagWarnings == 1 ? "1 warning" : $"{_studioDiagWarnings} warnings");
            text = string.Join(", ", parts);
        }
        if (!Equals(StudioProblemsButton.Content, text)) StudioProblemsButton.Content = text;
        AutomationProperties.SetName(StudioProblemsButton, text);

        if (_studioDiagnostics.Count > 0)
        {
            var preview = string.Join("\n", _studioDiagnostics.Take(3).Select(d => $"Ln {d.StartLine}: {d.Message}"));
            ToolTipService.SetToolTip(StudioProblemsButton, preview);
            AutomationProperties.SetHelpText(StudioProblemsButton, preview);
        }
        else
        {
            ToolTipService.SetToolTip(StudioProblemsButton, "Diagnostics in active file (click to jump to next)");
            AutomationProperties.SetHelpText(StudioProblemsButton, "No diagnostics");
        }
    }

    private void UpdateStudioMonacoHelpText()
    {
        if (!_unified || StudioMonacoWebView is null) return;
        var mode = StudioMonacoActive ? "monaco" : "text";
        var lang = _studio.Document is { } doc ? StudioCodeLanguage.Resolve(doc.Path).MonacoId : "none";
        AutomationProperties.SetHelpText(StudioMonacoWebView, $"mode={mode};lang={lang};errors={_studioDiagErrors};warnings={_studioDiagWarnings}");
    }

    private void PostStudioMonacoMessage(object payload)
    {
        if (!_studioMonacoReady || StudioMonacoWebView.CoreWebView2 is not { } core) return;
        try { core.PostWebMessageAsJson(JsonSerializer.Serialize(payload)); }
        catch (Exception ex) when (ex is InvalidOperationException or ObjectDisposedException or COMException) { }
    }

    private void DisposeStudioMonaco()
    {
        if (!_studioMonacoInitialized) return;
        try
        {
            if (StudioMonacoWebView.CoreWebView2 is { } core)
            {
                core.WebMessageReceived -= OnStudioMonacoWebMessage;
            }
            StudioMonacoWebView.Close();
        }
        catch (Exception ex) when (ex is InvalidOperationException or ObjectDisposedException or COMException) { }
    }
}
