using System.Diagnostics;
using System.Globalization;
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
    private DocPageLayout _docsPageLayout = new();
    private bool _docsProInitialized;
    private bool _docsProReady;
    private bool _docsProFailed;
    private bool _docsProSyncingFromWeb;
    private bool _docsProLoadedHooked;
    private Task? _docsProInit;
    private int _docsProWebPages = 1;
    private int _docsProMathCount;
    private int _docsProFootnoteCount;
    private string? _docsProLastPostedMarkup;
    private string _docsProSelectedText = "";

    private bool InDocsStudio => _unified && CanWork && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.DocsStudio;
    private bool DocsProWebActive => _unified && _activeDocTool == ActiveDocTool.DocsStudio && _docsStudioLayout == "Page" && _docsProReady && !_docsProFailed;

    private Control[] RegisterDocsProCommands()
    {
        if (!_unified) return [];

        Add("DocsStudioModePage", () => SetDocsStudioLayout("Page"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsNewMla9", () => NewScholarlyDocsDocument(DocScholarlyPreset.Mla9), () => CanWork);
        Add("DocsNewChicago", () => NewScholarlyDocsDocument(DocScholarlyPreset.Chicago), () => CanWork);
        Add("DocsNewIeee", () => NewScholarlyDocsDocument(DocScholarlyPreset.Ieee), () => CanWork);
        Add("DocsNewUnivCover", () => NewScholarlyDocsDocument(DocScholarlyPreset.UniversityCover), () => CanWork);

        Add("DocsFmtUnderline", () => WrapOrExecDocs("underline", "<u>", "</u>", "underlined"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtStrike", () => WrapOrExecDocs("strikeThrough", "~~", "~~", "strikethrough"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtSuperscript", () => WrapOrExecDocs("superscript", "<sup>", "</sup>", "2"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtSubscript", () => WrapOrExecDocs("subscript", "<sub>", "</sub>", "i"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtInlineCode", () => WrapOrExecDocs("inlineCode", "`", "`", "code"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtOrderedList", () => ExecOrPrefixDocs("insertOrderedList", "1. "), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtClearFormat", ExecClearDocsFormat, () => _activeDocTool == ActiveDocTool.DocsStudio);

        Add("DocsAlignLeft", () => SetDocsAlignment("left"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsAlignCenter", () => SetDocsAlignment("center"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsAlignRight", () => SetDocsAlignment("right"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsAlignJustify", () => SetDocsAlignment("justify"), () => _activeDocTool == ActiveDocTool.DocsStudio);

        Add("DocsTextColorCrimson", () => ApplyDocsTextColor("#dc2626"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsTextColorBlue", () => ApplyDocsTextColor("#2563eb"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsTextColorGreen", () => ApplyDocsTextColor("#16a34a"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsTextColorDefault", () => ApplyDocsTextColor("#111827"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsHighlightYellow", () => ApplyDocsHighlight("#fef08a"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsHighlightNone", () => ApplyDocsHighlight("transparent"), () => _activeDocTool == ActiveDocTool.DocsStudio);

        Add("DocsInsertImage", () => _ = InsertDocsImageFromPickerAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocsInsertCode", () => _ = ShowDocsInsertCodeDialogAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocsInsertPageBreak", InsertDocsPageBreak, () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsInsertHr", InsertDocsHorizontalRule, () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsTableAddRow", () => ExecDocsTableEdit("tableAddRow"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsTableAddCol", () => ExecDocsTableEdit("tableAddCol"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsTableDeleteRow", () => ExecDocsTableEdit("tableDeleteRow"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsTableDeleteCol", () => ExecDocsTableEdit("tableDeleteCol"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsInsertHyperlink", () => _ = ShowDocsHyperlinkDialogAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);

        Add("DocsPageSetup", () => _ = ShowDocsPageSetupDialogAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocsHeaderFooter", () => _ = ShowDocsHeaderFooterDialogAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocsToggleColumns", ToggleDocsColumns, () => _activeDocTool == ActiveDocTool.DocsStudio);

        return
        [
            DocsModePageButton, DocsFmtUnderlineButton, DocsFmtStrikeButton,
            DocsFmtSupButton, DocsFmtSubButton, DocsFmtInlineCodeButton,
            DocsFmtOrderedListButton, DocsFmtClearButton,
            DocsAlignLeftButton, DocsAlignCenterButton, DocsAlignRightButton, DocsAlignJustifyButton,
            DocsInsertImageButton, DocsInsertCodeButton, DocsInsertPageBreakButton, DocsInsertHrButton,
            DocsTableAddRowButton, DocsTableAddColButton, DocsTableDeleteRowButton, DocsTableDeleteColButton, DocsHyperlinkButton,
            DocsPageSetupButton, DocsHeaderFooterButton, DocsToggleColumnsButton,
            DocsNewMla9Button, DocsNewChicagoButton, DocsNewIeeeButton,
        ];
    }

    private void EnsureDocsProWeb()
    {
        if (!_unified || _docsProInitialized || _docsProInit is not null || _docsProFailed || _closing) return;
        if (!DocsProWebView.IsLoaded)
        {
            if (!_docsProLoadedHooked)
            {
                _docsProLoadedHooked = true;
                DocsProWebView.Loaded += OnDocsProWebViewLoaded;
            }
            return;
        }
        _docsProInit = InitializeDocsProWebAsync();
    }

    private void OnDocsProWebViewLoaded(object sender, RoutedEventArgs e)
    {
        DocsProWebView.Loaded -= OnDocsProWebViewLoaded;
        _docsProLoadedHooked = false;
        EnsureDocsProWeb();
    }

    private async Task InitializeDocsProWebAsync()
    {
        try
        {
            var profile = string.IsNullOrEmpty(_profilePath)
                ? Path.Combine(Path.GetTempPath(), "MakawDesktopDocsPro") : _profilePath;
            var dataPath = Path.Combine(profile, "docspro-webview2");
            Directory.CreateDirectory(dataPath);
            var env = await CoreWebView2Environment.CreateWithOptionsAsync(null, dataPath, null).AsTask();
            await DocsProWebView.EnsureCoreWebView2Async(env);
            var core = DocsProWebView.CoreWebView2 ?? throw new InvalidOperationException("Missing DocsPro WebView2 controller.");
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = true;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = true;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsZoomControlEnabled = false;
            core.WebMessageReceived += OnDocsProWebMessage;
            var assets = Path.Combine(AppContext.BaseDirectory, "Assets", "DocsPro");
            core.SetVirtualHostNameToFolderMapping("makaw.docs", assets, CoreWebView2HostResourceAccessKind.Allow);
            core.Navigate("https://makaw.docs/editor.html");
            _docsProInitialized = true;
        }
        catch (Exception ex)
        {
            _docsProFailed = true;
            _docsProReady = false;
            _docsProInit = null;
            Debug.WriteLine($"DocsPro WebView: {ex.GetType().Name} (0x{ex.HResult:X8})");
            if (!_closing)
            {
                const string unavailable = "Docs Pro unavailable (fallback active)";
                AutomationProperties.SetHelpText(DocsProWebView, unavailable);
                if (DocsModePageButton is not null) AutomationProperties.SetHelpText(DocsModePageButton, unavailable);
                if (_docsStudioLayout == "Page") SetDocsStudioLayout("Split");
            }
        }
    }

    private void OnDocsProWebMessage(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        try
        {
            using var doc = JsonDocument.Parse(args.WebMessageAsJson);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("type", out var tEl)) return;
            var type = tEl.GetString();

            if (type == "ready")
            {
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing) return;
                    _docsProReady = true;
                    UpdateDocsProHelpText();
                    SyncDocToDocsProWebView(force: true);
                });
                return;
            }

            if (type == "contentChanged")
            {
                var markup = root.TryGetProperty("markup", out var mEl) ? mEl.GetString() ?? "" : "";
                var pages = root.TryGetProperty("pages", out var pEl) && pEl.TryGetInt32(out var p) ? Math.Max(1, p) : 1;
                var mathCnt = root.TryGetProperty("mathCount", out var mcEl) && mcEl.TryGetInt32(out var mc) ? Math.Max(0, mc) : 0;
                var fnCnt = root.TryGetProperty("footnoteCount", out var fcEl) && fcEl.TryGetInt32(out var fc) ? Math.Max(0, fc) : 0;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing || _activeDocTool != ActiveDocTool.DocsStudio) return;
                    _docsProWebPages = pages;
                    _docsProMathCount = mathCnt;
                    _docsProFootnoteCount = fnCnt;
                    _docsProLastPostedMarkup = markup;
                    if (NormalizeCr(DocsEditorBox.Text) != NormalizeCr(markup))
                    {
                        var cur = DocsEditorBox.Text ?? "";
                        if (cur != _docsUndoSnapshot)
                        {
                            _docsUndo.Push(_docsUndoSnapshot);
                            _docsUndoSnapshot = cur;
                        }
                        _docsProSyncingFromWeb = true;
                        _docsStudioAssigning = true;
                        DocsEditorBox.Text = markup;
                        _docsStudioAssigning = false;
                        _docsProSyncingFromWeb = false;
                        RenderDocsStudioPreview();
                    }
                    UpdateDocsStudioStats();
                    UpdateDocsProHelpText();
                    RefreshCommands();
                });
                return;
            }

            if (type == "headerFooterChanged")
            {
                var header = root.TryGetProperty("headerText", out var hEl) ? hEl.GetString() ?? "" : "";
                var footer = root.TryGetProperty("footerText", out var fEl) ? fEl.GetString() ?? "" : "";
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing) return;
                    _docsPageLayout = _docsPageLayout with { HeaderText = header, FooterText = footer };
                    UpdateDocsProHelpText();
                });
                return;
            }

            if (type == "pastedImage")
            {
                var dataUrl = root.TryGetProperty("dataUrl", out var dEl) ? dEl.GetString() ?? "" : "";
                DispatcherQueue.TryEnqueue(() => HandlePastedImageFromWeb(dataUrl));
                return;
            }

            if (type == "loadedStats")
            {
                var mathCnt = root.TryGetProperty("mathCount", out var mcEl) && mcEl.TryGetInt32(out var mc) ? Math.Max(0, mc) : 0;
                var fnCnt = root.TryGetProperty("footnoteCount", out var fcEl) && fcEl.TryGetInt32(out var fc) ? Math.Max(0, fc) : 0;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing) return;
                    _docsProMathCount = mathCnt;
                    _docsProFootnoteCount = fnCnt;
                    UpdateDocsProHelpText();
                });
                return;
            }

            if (type == "editEquation")
            {
                var latex = root.TryGetProperty("latex", out var lEl) ? lEl.GetString() ?? "" : "";
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing || _activeDocTool != ActiveDocTool.DocsStudio || _modalDialogOpen) return;
                    _ = ShowEquationComposerDialogAsync(EquationTarget.Docs, latex);
                });
                return;
            }

            if (type == "selectionChanged")
            {
                var txt = root.TryGetProperty("text", out var sEl) ? sEl.GetString() ?? "" : "";
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (!_closing) _docsProSelectedText = txt;
                });
                return;
            }

            if (type == "command")
            {
                var cmdName = root.TryGetProperty("name", out var nEl) ? nEl.GetString() ?? "" : "";
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (cmdName == "DocsSave") _ = SaveDocsStudioAsync(saveAs: false);
                    else if (cmdName == "DocsSaveAs") _ = SaveDocsStudioAsync(saveAs: true);
                    else if (cmdName == "DocsPrint") _ = PrintDocsStudioAsync();
                    else if (cmdName == "DocsNewDoc") _ = NewBlankDocsStudioDocumentAsync();
                    else if (cmdName == "DocsCloseDocument") _ = CloseActiveDocumentAsync(promptIfDirty: true);
                    else if (cmdName == "DocsFindOpen") ShowDocsFindReplace();
                    else if (cmdName == "DocAiTransform") Execute("DocAiTransform");
                });
            }
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"DocsPro message parse error: {ex.Message}");
        }
    }

    private void HandlePastedImageFromWeb(string dataUrl)
    {
        var comma = dataUrl.IndexOf(',');
        if (comma <= 0 || !dataUrl.StartsWith("data:image/", StringComparison.OrdinalIgnoreCase)) return;
        try
        {
            var bytes = Convert.FromBase64String(dataUrl[(comma + 1)..]);
            InsertEmbeddedImageBytes(bytes, "Clipboard Figure");
        }
        catch (FormatException) { }
    }

    private string GetActiveDocsSelection() =>
        DocsProWebActive ? _docsProSelectedText : (DocsEditorBox.SelectedText ?? "");

    private (DocPageLayout Layout, string CleanBody) ParseAiDocsProOutput(
        string rawOutput,
        DocScholarlyPreset? requestedPreset,
        bool enablePageNumbersDefault)
    {
        var text = (rawOutput ?? "").Replace("\r\n", "\n").Replace("\r", "\n").Trim();
        if (text.StartsWith("```", StringComparison.Ordinal))
        {
            var firstNl = text.IndexOf('\n');
            if (firstNl > 0)
            {
                text = text.EndsWith("```", StringComparison.Ordinal)
                    ? text[(firstNl + 1)..^3].Trim()
                    : text[(firstNl + 1)..].Trim();
            }
        }

        string? parsedHeader = null;
        string? parsedFooter = null;
        bool? parsedPageNumbers = null;
        bool? parsedDiffFirstPage = null;
        DocScholarlyPreset? parsedPreset = requestedPreset;

        var headerM = System.Text.RegularExpressions.Regex.Match(text, @"<!--\s*makaw-header:([^\r\n]*?)-->", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        if (headerM.Success) parsedHeader = headerM.Groups[1].Value.Trim();

        var footerM = System.Text.RegularExpressions.Regex.Match(text, @"<!--\s*makaw-footer:([^\r\n]*?)-->", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        if (footerM.Success) parsedFooter = footerM.Groups[1].Value.Trim();

        var pgM = System.Text.RegularExpressions.Regex.Match(text, @"<!--\s*makaw-page-numbers:\s*(true|false)\s*-->", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        if (pgM.Success && bool.TryParse(pgM.Groups[1].Value, out var pgVal)) parsedPageNumbers = pgVal;

        var dfpM = System.Text.RegularExpressions.Regex.Match(text, @"<!--\s*makaw-different-first-page:\s*(true|false)\s*-->", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        if (dfpM.Success && bool.TryParse(dfpM.Groups[1].Value, out var dfpVal)) parsedDiffFirstPage = dfpVal;

        if (parsedPreset is null)
        {
            var preM = System.Text.RegularExpressions.Regex.Match(text, @"<!--\s*makaw-preset:\s*([A-Za-z0-9]+)\s*-->", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
            if (preM.Success && Enum.TryParse<DocScholarlyPreset>(preM.Groups[1].Value.Trim(), ignoreCase: true, out var pr))
                parsedPreset = pr;
        }

        var cleanBody = System.Text.RegularExpressions.Regex.Replace(
            text,
            @"^\s*<!--\s*makaw-(?:header|footer|page-numbers|different-first-page|preset):[^\r\n]*?-->\s*",
            "",
            System.Text.RegularExpressions.RegexOptions.Multiline | System.Text.RegularExpressions.RegexOptions.IgnoreCase).Trim();
        cleanBody = CollapseConsecutiveLlmRepetition(cleanBody);

        var baseLayout = parsedPreset is { } targetPreset && targetPreset != _docsPageLayout.Preset
            ? DocPageLayout.ForPreset(targetPreset)
            : _docsPageLayout;
        var nextLayout = baseLayout with
        {
            HeaderText = parsedHeader ?? baseLayout.HeaderText,
            FooterText = parsedFooter ?? baseLayout.FooterText,
            ShowPageNumbers = parsedPageNumbers ?? (enablePageNumbersDefault ? true : baseLayout.ShowPageNumbers),
            DifferentFirstPage = parsedDiffFirstPage ?? baseLayout.DifferentFirstPage,
        };
        return (nextLayout, cleanBody);
    }

    private static string CollapseConsecutiveLlmRepetition(string body)
    {
        if (string.IsNullOrWhiteSpace(body)) return body;
        var lines = body.Replace("\r\n", "\n").Split('\n');
        var outLines = new List<string>(lines.Length);
        string? runKey = null;
        var runNonEmpty = 0;
        var runBuffer = new List<string>();

        void FlushRun()
        {
            if (runBuffer.Count == 0) return;
            if (runNonEmpty >= 3)
            {
                // LLM degeneration loop: keep only the first occurrence (and trailing blank separator if any).
                outLines.Add(runBuffer[0]);
                if (runBuffer.Count > 1 && string.IsNullOrWhiteSpace(runBuffer[^1]))
                    outLines.Add("");
            }
            else
            {
                outLines.AddRange(runBuffer);
            }
            runBuffer.Clear();
            runKey = null;
            runNonEmpty = 0;
        }

        foreach (var line in lines)
        {
            var t = line.Trim();
            if (t.Length == 0)
            {
                if (runKey is not null) runBuffer.Add(line);
                else outLines.Add(line);
                continue;
            }
            var eligible = t.Length >= 16 && !t.StartsWith('|') && !t.StartsWith("```", StringComparison.Ordinal) && t != "---";
            if (eligible && string.Equals(t, runKey, StringComparison.Ordinal))
            {
                runNonEmpty++;
                runBuffer.Add(line);
                continue;
            }
            FlushRun();
            if (eligible)
            {
                runKey = t;
                runNonEmpty = 1;
                runBuffer.Add(line);
            }
            else
            {
                outLines.Add(line);
            }
        }
        FlushRun();
        return string.Join("\n", outLines).Trim();
    }

    private Dictionary<string, string> BuildDocsProImageDataMap()
    {
        var imgDict = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var kv in _docsEmbeddedImages)
        {
            if (FolioRichCodec.TryReadImageDimensions(kv.Value, out _, out _, out _, out var mime))
                imgDict[kv.Key] = $"data:{mime};base64,{Convert.ToBase64String(kv.Value)}";
        }
        return imgDict;
    }

    private void StreamPreviewToDocsProCanvas(string partialRaw, DocScholarlyPreset? requestedPreset)
    {
        if (_closing || _activeDocTool != ActiveDocTool.DocsStudio) return;
        var (nextLayout, cleanBody) = ParseAiDocsProOutput(partialRaw, requestedPreset, enablePageNumbersDefault: true);
        if (DocsProWebActive)
        {
            if (nextLayout != _docsPageLayout)
            {
                _docsPageLayout = nextLayout;
                SyncDocsRibbonPickers();
                UpdateDocsLayoutStatusLabel();
            }
            var layoutObj = JsonSerializer.Deserialize<JsonElement>(FolioRichCodec.SerializeLayoutJson(nextLayout));
            var imgs = _docsEmbeddedImages.Count > 0 ? BuildDocsProImageDataMap() : null;
            PostDocsProMessage(new { type = "streamPreview", markup = cleanBody, layout = layoutObj, images = imgs });
        }
        else
        {
            _docsStudioAssigning = true;
            DocsEditorBox.Text = cleanBody;
            _docsStudioAssigning = false;
            RenderDocsStudioPreview();
            UpdateDocsStudioStats();
        }
    }

    private void ApplyAiGeneratedDocumentToDocsPro(
        string rawOutput,
        DocScholarlyPreset? requestedPreset,
        bool replaceDocument,
        bool replaceSelection)
    {
        var (nextLayout, cleanBody) = ParseAiDocsProOutput(rawOutput, requestedPreset, replaceDocument);
        if (nextLayout != _docsPageLayout)
            ApplyDocsPageLayout(nextLayout);

        var curText = DocsEditorBox.Text ?? "";
        if (curText != _docsUndoSnapshot)
        {
            _docsUndo.Push(_docsUndoSnapshot);
            _docsUndoSnapshot = curText;
        }

        if (replaceDocument)
        {
            if (curText != cleanBody) _docsUndo.Push(curText);
            _docsStudioAssigning = true;
            DocsEditorBox.Text = cleanBody;
            _docsStudioAssigning = false;
            _docsUndoSnapshot = cleanBody;
            ReloadDocsCitationsFromMarkup(cleanBody);
            _docsCitations = FolioAiWorkbookAndDeckService.SyncReferencesIntoCitationsState(cleanBody, _docsCitations);
            RenderDocsStudioPreview();
            if (DocsProWebActive) SyncDocToDocsProWebView(force: true);
            UpdateDocsStudioStats();
            UpdateDocsProHelpText();
            RefreshCommands();
            return;
        }

        if (DocsProWebActive)
        {
            PostDocsProMessage(new
            {
                type = "insertMarkup",
                markup = cleanBody,
                replaceSelection,
            });
            return;
        }

        if (replaceSelection && DocsEditorBox.SelectionLength > 0)
        {
            var start = DocsEditorBox.SelectionStart;
            var len = DocsEditorBox.SelectionLength;
            var next = start + len <= curText.Length
                ? string.Concat(curText.AsSpan(0, start), cleanBody, curText.AsSpan(start + len))
                : cleanBody;
            _docsUndo.Push(curText);
            _docsStudioAssigning = true;
            DocsEditorBox.Text = next;
            _docsStudioAssigning = false;
            _docsUndoSnapshot = next;
        }
        else
        {
            var next = string.IsNullOrWhiteSpace(curText) ? cleanBody : $"{curText.TrimEnd()}\n\n{cleanBody}";
            _docsUndo.Push(curText);
            _docsStudioAssigning = true;
            DocsEditorBox.Text = next;
            _docsStudioAssigning = false;
            _docsUndoSnapshot = next;
        }
        RenderDocsStudioPreview();
        UpdateDocsStudioStats();
        RefreshCommands();
    }

    private void SyncDocToDocsProWebView(bool force = false)
    {
        if (!_docsProReady || DocsProWebView.CoreWebView2 is null || _activeDocTool != ActiveDocTool.DocsStudio) return;
        var markup = NormalizeCr(DocsEditorBox.Text);
        if (!force && markup == _docsProLastPostedMarkup) return;
        _docsProLastPostedMarkup = markup;

        var imgDict = BuildDocsProImageDataMap();

        var layoutObj = JsonSerializer.Deserialize<JsonElement>(FolioRichCodec.SerializeLayoutJson(_docsPageLayout));
        PostDocsProMessage(new
        {
            type = "load",
            markup,
            layout = layoutObj,
            images = imgDict,
            theme = Root.ActualTheme == ElementTheme.Light ? "light" : "dark",
            zoom = _docsPreviewZoom,
            readOnly = false,
        });
        UpdateDocsProHelpText();
    }

    private void PostDocsProMessage(object payload)
    {
        if (!_docsProReady || DocsProWebView.CoreWebView2 is not { } core) return;
        try { core.PostWebMessageAsJson(JsonSerializer.Serialize(payload)); }
        catch (Exception ex) when (ex is InvalidOperationException or ObjectDisposedException or COMException) { }
    }

    private void UpdateDocsProHelpText()
    {
        if (!_unified || DocsProWebView is null) return;
        var readyTag = _docsProReady ? "Docs Pro ready" : (_docsProFailed ? "Docs Pro fallback" : "Docs Pro loading");
        var summary = $"{readyTag};{_docsPageLayout.ToHelpSummary()};pages={_docsProWebPages};images={_docsEmbeddedImages.Count};math={_docsProMathCount};footnotes={_docsProFootnoteCount}";
        AutomationProperties.SetHelpText(DocsProWebView, summary);
        if (DocsModePageButton is not null) AutomationProperties.SetHelpText(DocsModePageButton, summary);
    }

    private void ApplyDocsPageLayout(DocPageLayout layout, string? toast = null)
    {
        _docsPageLayout = layout;
        SyncDocsRibbonPickers();
        UpdateDocsProHelpText();
        UpdateDocsLayoutStatusLabel();
        if (_docsProReady)
        {
            var layoutObj = JsonSerializer.Deserialize<JsonElement>(FolioRichCodec.SerializeLayoutJson(_docsPageLayout));
            PostDocsProMessage(new { type = "applyLayout", layout = layoutObj });
        }
        if (!string.IsNullOrEmpty(toast))
        {
            ShowMakawToast(toast);
            SetStatus(toast);
        }
    }

    private void UpdateDocsLayoutStatusLabel()
    {
        if (DocxMode is null || _activeDocTool != ActiveDocTool.DocsStudio) return;
        var presetLabel = _docsPageLayout.Preset switch
        {
            DocScholarlyPreset.Apa7th => "APA 7th",
            DocScholarlyPreset.Mla9 => "MLA 9",
            DocScholarlyPreset.Chicago => "Chicago",
            DocScholarlyPreset.Ieee => "IEEE 2-Col",
            DocScholarlyPreset.UniversityCover => "University Cover",
            _ => "Docs Pro",
        };
        DocxMode.Text = string.Create(CultureInfo.InvariantCulture,
            $"{presetLabel} · {_docsPageLayout.PaperSize} {_docsPageLayout.Orientation} · {_docsPageLayout.DefaultFontFamily} {_docsPageLayout.DefaultFontSizePt:0.#}pt · {_docsPageLayout.LineSpacing:0.##}x · Margins {_docsPageLayout.MarginLeftIn:0.##}\"");
    }

    private void SyncDocsRibbonPickers()
    {
        if (DocsFontFamilyCombo is null) return;
        var prev = _docsStudioAssigning;
        _docsStudioAssigning = true;
        try
        {
            SelectComboTag(DocsFontFamilyCombo, _docsPageLayout.DefaultFontFamily);
            SelectComboTag(DocsFontSizeCombo, _docsPageLayout.DefaultFontSizePt.ToString("0", CultureInfo.InvariantCulture));
            SelectComboTag(DocsLineSpacingCombo, _docsPageLayout.LineSpacing.ToString("0.##", CultureInfo.InvariantCulture));
            SelectComboTag(DocsPresetCombo, _docsPageLayout.Preset.ToString());
        }
        finally
        {
            _docsStudioAssigning = prev;
        }
    }

    private static void SelectComboTag(ComboBox combo, string tag)
    {
        for (var i = 0; i < combo.Items.Count; i++)
        {
            if (combo.Items[i] is ComboBoxItem item &&
                string.Equals(item.Tag?.ToString(), tag, StringComparison.OrdinalIgnoreCase))
            {
                combo.SelectedIndex = i;
                return;
            }
        }
    }

    private void OnDocsFontFamilyChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized || _docsStudioAssigning || _activeDocTool != ActiveDocTool.DocsStudio) return;
        if (DocsFontFamilyCombo.SelectedItem is ComboBoxItem item && item.Tag is string font)
        {
            ApplyDocsPageLayout(_docsPageLayout with { DefaultFontFamily = font }, $"Font set to {font}");
        }
    }

    private void OnDocsFontSizeChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized || _docsStudioAssigning || _activeDocTool != ActiveDocTool.DocsStudio) return;
        if (DocsFontSizeCombo.SelectedItem is ComboBoxItem item &&
            double.TryParse(item.Tag?.ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var pt))
        {
            ApplyDocsPageLayout(_docsPageLayout with { DefaultFontSizePt = pt }, $"Font size set to {pt:0.#} pt");
        }
    }

    private void OnDocsLineSpacingChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized || _docsStudioAssigning || _activeDocTool != ActiveDocTool.DocsStudio) return;
        if (DocsLineSpacingCombo.SelectedItem is ComboBoxItem item &&
            double.TryParse(item.Tag?.ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var ls))
        {
            ApplyDocsPageLayout(_docsPageLayout with { LineSpacing = ls }, $"Line spacing: {ls:0.##}x");
        }
    }

    private void OnDocsMarginsComboChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized || _docsStudioAssigning || _activeDocTool != ActiveDocTool.DocsStudio) return;
        if (DocsMarginsCombo.SelectedItem is ComboBoxItem item && item.Tag is string mode)
        {
            var next = mode switch
            {
                "Narrow" => _docsPageLayout with { MarginTopIn = 0.5, MarginBottomIn = 0.5, MarginLeftIn = 0.5, MarginRightIn = 0.5 },
                "Moderate" => _docsPageLayout with { MarginTopIn = 0.75, MarginBottomIn = 0.75, MarginLeftIn = 0.75, MarginRightIn = 0.75 },
                "Wide" => _docsPageLayout with { MarginTopIn = 1.0, MarginBottomIn = 1.0, MarginLeftIn = 1.5, MarginRightIn = 1.5 },
                "Academic" => _docsPageLayout with { MarginTopIn = 1.0, MarginBottomIn = 1.0, MarginLeftIn = 1.25, MarginRightIn = 1.0 },
                _ => _docsPageLayout with { MarginTopIn = 1.0, MarginBottomIn = 1.0, MarginLeftIn = 1.0, MarginRightIn = 1.0 },
            };
            ApplyDocsPageLayout(next, $"Margins: {mode}");
        }
    }

    private void OnDocsPresetComboChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized || _docsStudioAssigning || _activeDocTool != ActiveDocTool.DocsStudio) return;
        if (DocsPresetCombo.SelectedItem is ComboBoxItem item &&
            Enum.TryParse<DocScholarlyPreset>(item.Tag?.ToString(), out var preset))
        {
            ApplyDocsPageLayout(DocPageLayout.ForPreset(preset), $"Applied {preset} layout & typography");
        }
    }

    private void NewScholarlyDocsDocument(DocScholarlyPreset preset)
    {
        var (title, markup, note) = preset switch
        {
            DocScholarlyPreset.Mla9 => ("MLA9-Essay.docx", DocxWriter.Mla9StarterTemplate,
                "MLA 9 Essay · Times New Roman 12 pt, 1\" margins, double spacing & Works Cited"),
            DocScholarlyPreset.Chicago => ("Chicago-Paper.docx", DocxWriter.ChicagoStarterTemplate,
                "Chicago Manual of Style · Times New Roman 12 pt, 1\" margins & Bibliography"),
            DocScholarlyPreset.Ieee => ("IEEE-Paper.docx", DocxWriter.IeeeStarterTemplate,
                "IEEE Conference Two-Column · Times New Roman 10 pt, 0.75\" margins, 2 columns"),
            DocScholarlyPreset.UniversityCover => ("Coursework-CoverSheet.docx", DocxWriter.UniversityCoverStarterTemplate,
                "University Cover Sheet · Times New Roman 12 pt, uniform coursework cover & References"),
            _ => ("APA7-Manuscript.docx", DocxWriter.Apa7thStarterTemplate,
                "APA 7th Student Paper · Times New Roman 12 pt, 1\" margins, double spacing & hanging references"),
        };
        DisplayDocsStudio(path: null, title: title, markup: markup, statusNote: note, initialLayout: DocPageLayout.ForPreset(preset));
        ShowMakawToast($"Opened {preset} template");
    }

    private void WrapOrExecDocs(string webCmd, string mdBefore, string mdAfter, string placeholder)
    {
        if (DocsProWebActive)
        {
            if (webCmd == "inlineCode")
            {
                PostDocsProMessage(new { type = "execFormat", cmd = "insertHTML", value = "<code class=\"makaw-inline-code\">code</code>" });
            }
            else
            {
                PostDocsProMessage(new { type = "execFormat", cmd = webCmd });
            }
            return;
        }
        WrapDocsSelection(mdBefore, mdAfter, placeholder);
    }

    private void ExecOrPrefixDocs(string webCmd, string mdPrefix)
    {
        if (DocsProWebActive)
        {
            PostDocsProMessage(new { type = "execFormat", cmd = webCmd });
            return;
        }
        PrefixDocsLine(mdPrefix);
    }

    private void ExecClearDocsFormat()
    {
        if (DocsProWebActive)
        {
            PostDocsProMessage(new { type = "execFormat", cmd = "clearFormat" });
            return;
        }
        SetStatus("Formatting cleared");
    }

    private void SetDocsAlignment(string align)
    {
        _docsPageLayout = _docsPageLayout with { DefaultAlignment = align };
        if (DocsProWebActive)
        {
            PostDocsProMessage(new { type = "execFormat", cmd = "align", value = align });
        }
        else
        {
            PrefixDocsLine($"<!-- align:{align} -->\n");
        }
        SetStatus($"Paragraph aligned {align}");
    }

    private void ApplyDocsTextColor(string hex)
    {
        if (DocsProWebActive)
        {
            PostDocsProMessage(new { type = "execFormat", cmd = "foreColor", value = hex });
        }
        else
        {
            WrapDocsSelection($"<span style=\"color:{hex}\">", "</span>", "colored text");
        }
    }

    private void ApplyDocsHighlight(string color)
    {
        if (DocsProWebActive)
        {
            PostDocsProMessage(new { type = "execFormat", cmd = "hiliteColor", value = color });
        }
        else if (color != "transparent")
        {
            WrapDocsSelection($"<span style=\"background:{color}\">", "</span>", "highlighted");
        }
    }

    private void ExecDocsTableEdit(string cmd)
    {
        if (DocsProWebActive)
        {
            PostDocsProMessage(new { type = "execFormat", cmd });
        }
        else if (cmd == "tableAddRow")
        {
            InsertIntoDocsEditor("\n| Cell 1 | Cell 2 | Cell 3 |\n");
        }
        else if (cmd.StartsWith("tableDelete", StringComparison.Ordinal))
        {
            SetStatus("Switch to Page view to delete table rows/columns.");
        }
    }

    private async Task ShowDocsHyperlinkDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root || _activeDocTool != ActiveDocTool.DocsStudio) return;
        _modalDialogOpen = true;
        try
        {
            var urlBox = new TextBox
            {
                Header = "URL",
                PlaceholderText = "https://example.com/page",
                MinWidth = 420,
            };
            AutomationProperties.SetAutomationId(urlBox, "DocsHyperlinkUrlInput");
            var textBox = new TextBox
            {
                Header = "Link text (optional — uses selection in Page view)",
                MinWidth = 420,
            };
            AutomationProperties.SetAutomationId(textBox, "DocsHyperlinkTextInput");

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Insert Hyperlink",
                Content = new StackPanel { Spacing = 10, Children = { urlBox, textBox } },
                PrimaryButtonText = "Insert Link",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "DocsHyperlinkDialog");

            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            var url = (urlBox.Text ?? "").Trim();
            if (url.Length == 0) { SetStatus("Hyperlink needs a URL."); return; }
            if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme is not ("http" or "https" or "mailto"))
            {
                if (!url.Contains("://", StringComparison.Ordinal) && url.Contains('.', StringComparison.Ordinal) &&
                    Uri.TryCreate("https://" + url, UriKind.Absolute, out uri) && uri.Host.Length > 0)
                {
                    url = uri.AbsoluteUri;
                }
                else
                {
                    SetStatus("Enter a valid http(s) or mailto URL.");
                    return;
                }
            }
            var label = (textBox.Text ?? "").Trim();
            if (DocsProWebActive)
            {
                PostDocsProMessage(new { type = "execFormat", cmd = "insertHyperlink", value = new { url, text = label } });
                SetStatus("Inserted hyperlink");
            }
            else
            {
                WrapDocsSelection("[", $"]({url})", label.Length > 0 ? label : url);
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private void InsertDocsPageBreak()
    {
        if (DocsProWebActive)
        {
            PostDocsProMessage(new { type = "execFormat", cmd = "insertPageBreak" });
            return;
        }
        InsertIntoDocsEditor("\n\n<!-- pagebreak -->\n\n");
    }

    private void InsertDocsHorizontalRule()
    {
        if (DocsProWebActive)
        {
            PostDocsProMessage(new { type = "execFormat", cmd = "insertHr" });
            return;
        }
        InsertIntoDocsEditor("\n\n---\n\n");
    }

    private void ToggleDocsColumns()
    {
        var cols = _docsPageLayout.Columns == 2 ? 1 : 2;
        ApplyDocsPageLayout(_docsPageLayout with { Columns = cols }, $"Document columns: {cols}");
    }

    private async Task InsertDocsImageFromPickerAsync()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        string? path;
        try { path = await DocumentPicker.PickImageAsync(AppWindow.Id, _lifetime.Token); }
        catch (OperationCanceledException) { return; }
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return;
        if (FileExclusionFilter.ShouldExclude(path))
        {
            ShowMakawToast("Skipped excluded file path");
            return;
        }

        byte[] bytes;
        try { bytes = await File.ReadAllBytesAsync(path, _lifetime.Token); }
        catch { return; }

        var caption = Path.GetFileNameWithoutExtension(path);
        InsertEmbeddedImageBytes(bytes, caption);
    }

    private void InsertEmbeddedImageBytes(byte[] bytes, string caption)
    {
        if (!FolioRichCodec.TryReadImageDimensions(bytes, out _, out _, out _, out var mime))
        {
            ShowMakawToast("Unsupported image format");
            return;
        }

        var next = _docsEmbeddedImages.Count + 1;
        while (_docsEmbeddedImages.ContainsKey($"fig_{next}")) next++;
        var key = $"fig_{next}";
        _docsEmbeddedImages[key] = bytes;

        if (DocsProWebActive)
        {
            var dataUrl = $"data:{mime};base64,{Convert.ToBase64String(bytes)}";
            PostDocsProMessage(new
            {
                type = "execFormat",
                cmd = "insertImage",
                value = new { key, dataUrl, caption, widthPercent = 80, align = "center" },
            });
        }
        else
        {
            var meta = FolioRichCodec.FormatImageMeta(caption, 80, "center");
            InsertIntoDocsEditor($"\n\n![{meta}](makaw-img://{key})\n\n");
        }
        UpdateDocsProHelpText();
        SetStatus($"Inserted figure {caption} ({key})");
    }

    private async Task ShowDocsInsertCodeDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root || _activeDocTool != ActiveDocTool.DocsStudio) return;
        _modalDialogOpen = true;
        try
        {
            var langBox = new ComboBox { Header = "Language", HorizontalAlignment = HorizontalAlignment.Stretch };
            foreach (var l in new[] { "csharp", "python", "typescript", "javascript", "rust", "go", "sql", "cpp", "java", "latex", "bash" })
                langBox.Items.Add(l);
            langBox.SelectedIndex = 0;
            AutomationProperties.SetAutomationId(langBox, "DocsCodeLangCombo");

            var codeBox = new TextBox
            {
                Header = "Code Snippet",
                AcceptsReturn = true,
                TextWrapping = TextWrapping.NoWrap,
                MinWidth = 440,
                MinHeight = 160,
                FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Code, Consolas"),
                Text = "public static double Variance(double[] samples)\n{\n    var mean = samples.Average();\n    return samples.Average(x => Math.Pow(x - mean, 2));\n}",
            };
            AutomationProperties.SetAutomationId(codeBox, "DocsCodeSnippetInput");

            var panel = new StackPanel { Spacing = 10 };
            panel.Children.Add(langBox);
            panel.Children.Add(codeBox);

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Insert Syntax Code Block",
                Content = panel,
                PrimaryButtonText = "Insert Code",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "DocsInsertCodeDialog");
            var res = await dialog.ShowAsync();
            if (res == ContentDialogResult.Primary)
            {
                var lang = langBox.SelectedItem?.ToString() ?? "csharp";
                var code = codeBox.Text ?? "";
                if (DocsProWebActive)
                {
                    PostDocsProMessage(new { type = "execFormat", cmd = "insertCode", value = new { lang, code } });
                }
                else
                {
                    InsertIntoDocsEditor($"\n\n```{lang}\n{code}\n```\n\n");
                }
                SetStatus($"Inserted {lang} code snippet");
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task ShowDocsPageSetupDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root || _activeDocTool != ActiveDocTool.DocsStudio) return;
        _modalDialogOpen = true;
        try
        {
            var paperBox = new ComboBox { Header = "Paper Size", HorizontalAlignment = HorizontalAlignment.Stretch };
            foreach (var p in Enum.GetNames<DocPaperSize>()) paperBox.Items.Add(p);
            paperBox.SelectedItem = _docsPageLayout.PaperSize.ToString();
            AutomationProperties.SetAutomationId(paperBox, "PageSetupPaperBox");

            var orientBox = new ComboBox { Header = "Orientation", HorizontalAlignment = HorizontalAlignment.Stretch };
            foreach (var o in Enum.GetNames<DocOrientation>()) orientBox.Items.Add(o);
            orientBox.SelectedItem = _docsPageLayout.Orientation.ToString();
            AutomationProperties.SetAutomationId(orientBox, "PageSetupOrientBox");

            var marginLeftBox = new TextBox { Header = "Left / Right Margin (in)", Text = _docsPageLayout.MarginLeftIn.ToString("0.##", CultureInfo.InvariantCulture) };
            AutomationProperties.SetAutomationId(marginLeftBox, "PageSetupMarginLRBox");
            var marginTopBox = new TextBox { Header = "Top / Bottom Margin (in)", Text = _docsPageLayout.MarginTopIn.ToString("0.##", CultureInfo.InvariantCulture) };
            AutomationProperties.SetAutomationId(marginTopBox, "PageSetupMarginTBBox");

            var spacingBox = new TextBox { Header = "Line Spacing (1.0, 1.15, 1.5, 2.0)", Text = _docsPageLayout.LineSpacing.ToString("0.##", CultureInfo.InvariantCulture) };
            AutomationProperties.SetAutomationId(spacingBox, "PageSetupLineSpacingBox");

            var colsBox = new ComboBox { Header = "Columns", HorizontalAlignment = HorizontalAlignment.Stretch };
            colsBox.Items.Add("1 Column");
            colsBox.Items.Add("2 Columns");
            colsBox.SelectedIndex = _docsPageLayout.Columns == 2 ? 1 : 0;
            AutomationProperties.SetAutomationId(colsBox, "PageSetupColsBox");

            var headerBox = new TextBox { Header = "Running Header", Text = _docsPageLayout.HeaderText };
            AutomationProperties.SetAutomationId(headerBox, "PageSetupHeaderBox");
            var footerBox = new TextBox { Header = "Footer Text", Text = _docsPageLayout.FooterText };
            AutomationProperties.SetAutomationId(footerBox, "PageSetupFooterBox");

            var pageNumToggle = new CheckBox { Content = "Show page numbers", IsChecked = _docsPageLayout.ShowPageNumbers };
            AutomationProperties.SetAutomationId(pageNumToggle, "PageSetupPageNumbersCheck");

            var panel = new StackPanel { Spacing = 8, MinWidth = 420 };
            panel.Children.Add(paperBox);
            panel.Children.Add(orientBox);
            panel.Children.Add(marginTopBox);
            panel.Children.Add(marginLeftBox);
            panel.Children.Add(spacingBox);
            panel.Children.Add(colsBox);
            panel.Children.Add(headerBox);
            panel.Children.Add(footerBox);
            panel.Children.Add(pageNumToggle);

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Page Setup — Margins, Spacing & Headers",
                Content = new ScrollViewer { MaxHeight = 460, Content = panel },
                PrimaryButtonText = "Apply Layout",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "DocsPageSetupDialog");
            if (await dialog.ShowAsync() == ContentDialogResult.Primary)
            {
                var paper = Enum.TryParse<DocPaperSize>(paperBox.SelectedItem?.ToString(), out var ps) ? ps : _docsPageLayout.PaperSize;
                var orient = Enum.TryParse<DocOrientation>(orientBox.SelectedItem?.ToString(), out var or) ? or : _docsPageLayout.Orientation;
                var mTB = double.TryParse(marginTopBox.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out var tb) ? Math.Clamp(tb, 0.25, 3.0) : _docsPageLayout.MarginTopIn;
                var mLR = double.TryParse(marginLeftBox.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out var lr) ? Math.Clamp(lr, 0.25, 3.0) : _docsPageLayout.MarginLeftIn;
                var ls = double.TryParse(spacingBox.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out var lsv) ? Math.Clamp(lsv, 0.8, 3.0) : _docsPageLayout.LineSpacing;
                var cols = colsBox.SelectedIndex == 1 ? 2 : 1;

                ApplyDocsPageLayout(_docsPageLayout with
                {
                    PaperSize = paper,
                    Orientation = orient,
                    MarginTopIn = mTB,
                    MarginBottomIn = mTB,
                    MarginLeftIn = mLR,
                    MarginRightIn = mLR,
                    LineSpacing = ls,
                    Columns = cols,
                    HeaderText = headerBox.Text?.Trim() ?? "",
                    FooterText = footerBox.Text?.Trim() ?? "",
                    ShowPageNumbers = pageNumToggle.IsChecked == true,
                }, "Applied custom Page Setup");
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
        }
    }

    private async Task ShowDocsHeaderFooterDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root || _activeDocTool != ActiveDocTool.DocsStudio) return;
        _modalDialogOpen = true;
        try
        {
            var headerBox = new TextBox { Header = "Header / Running Head", Text = _docsPageLayout.HeaderText, MinWidth = 360 };
            AutomationProperties.SetAutomationId(headerBox, "DocsHeaderInput");
            var footerBox = new TextBox { Header = "Footer", Text = _docsPageLayout.FooterText };
            AutomationProperties.SetAutomationId(footerBox, "DocsFooterInput");
            var numChk = new CheckBox { Content = "Include page numbering", IsChecked = _docsPageLayout.ShowPageNumbers };
            var panel = new StackPanel { Spacing = 8 };
            panel.Children.Add(headerBox);
            panel.Children.Add(footerBox);
            panel.Children.Add(numChk);

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Header & Footer",
                Content = panel,
                PrimaryButtonText = "Apply",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            if (await dialog.ShowAsync() == ContentDialogResult.Primary)
            {
                ApplyDocsPageLayout(_docsPageLayout with
                {
                    HeaderText = headerBox.Text?.Trim() ?? "",
                    FooterText = footerBox.Text?.Trim() ?? "",
                    ShowPageNumbers = numChk.IsChecked == true,
                }, "Updated Header & Footer");
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
        }
    }

    private async Task<bool> ExportDocsProPdfAsync(string targetPath)
    {
        try
        {
            EnsureDocsProWeb();
            if (_docsProInit is { } initTask && !_docsProReady && !_docsProFailed)
            {
                await initTask.WaitAsync(TimeSpan.FromSeconds(5));
            }
            var sw = Stopwatch.StartNew();
            while (!_docsProReady && !_docsProFailed && sw.ElapsedMilliseconds < 4000)
            {
                await Task.Delay(50, _lifetime.Token);
            }
            if (!_docsProReady || _docsProFailed || DocsProWebView.CoreWebView2 is not { } core) return false;

            SyncDocToDocsProWebView(force: true);
            await Task.Delay(180, _lifetime.Token);

            var settings = core.Environment.CreatePrintSettings();
            var (wIn, hIn) = _docsPageLayout.DimensionsInches();
            settings.PageWidth = wIn;
            settings.PageHeight = hIn;
            settings.MarginTop = _docsPageLayout.MarginTopIn;
            settings.MarginBottom = _docsPageLayout.MarginBottomIn;
            settings.MarginLeft = _docsPageLayout.MarginLeftIn;
            settings.MarginRight = _docsPageLayout.MarginRightIn;
            settings.ShouldPrintBackgrounds = true;
            settings.ShouldPrintHeaderAndFooter = false;
            settings.Orientation = _docsPageLayout.Orientation == DocOrientation.Landscape
                ? CoreWebView2PrintOrientation.Landscape
                : CoreWebView2PrintOrientation.Portrait;

            return await core.PrintToPdfAsync(targetPath, settings);
        }
        catch
        {
            return false;
        }
    }

    private void DisposeDocsProResources()
    {
        if (!_docsProInitialized) return;
        try
        {
            if (DocsProWebView.CoreWebView2 is { } core)
            {
                core.WebMessageReceived -= OnDocsProWebMessage;
            }
            DocsProWebView.Close();
        }
        catch (Exception ex) when (ex is InvalidOperationException or ObjectDisposedException or COMException) { }
    }
}
