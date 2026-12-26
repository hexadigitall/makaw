using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private LspWorkspaceManager? _lspManager;
    private bool _studioSplitOpen;
    private bool _studioDiffOpen;
    private IReadOnlyList<StudioDiagnostic> _studioLspDiagnostics = [];
    private CancellationTokenSource? _studioLspEditDebounceCts;
    private double _studioFontSize = 13.5;

    private Control[] RegisterAnvilIdeCommands()
    {
        if (!_unified) return [];

        StudioSplitEditorButton.Visibility = Visibility.Visible;
        StudioLspStatusText.Visibility = Visibility.Visible;

        Add("StudioSideOutline", () => SetStudioSidebarTab("outline"), () => InStudio && _studio.Document is not null);
        Add("StudioSideProblems", () => SetStudioSidebarTab("problems"), () => InStudio && _studio.Document is not null);
        Add("StudioSplitToggle", ToggleStudioSplitEditor, () => InStudio && _studioTabs.Count >= 1 && _studio.Document is not null);
        Add("StudioGitOpenDiff", () => _ = OpenGitDiffInEditorAsync(), () =>
            InStudio && _studio.Project is not null && (_studioGitStatus?.Changes.Count ?? 0) > 0);
        Add("StudioCloseDiff", CloseGitDiffInEditor, () => InStudio && _studioDiffOpen);
        Add("StudioGotoLine", () => _ = ShowStudioGotoLineDialogAsync(), () => InStudio && _studio.Document is not null && !_modalDialogOpen);
        Add("StudioFormatDocument", () => _ = FormatActiveStudioDocumentAsync(), () => InStudio && CanUseStudio && _studio.Document is not null);
        Add("StudioGotoDefinition", () => _ = GotoStudioDefinitionAsync(), () => InStudio && _studio.Document is not null);
        Add("StudioRenameSymbol", () => _ = RenameActiveStudioSymbolAsync(), () => InStudio && CanUseStudio && _studio.Document is not null && !_modalDialogOpen);
        Add("StudioUndo", () => TriggerStudioEditAction("undo"), () => InStudio && CanUseStudio && _studio.Document is not null);
        Add("StudioRedo", () => TriggerStudioEditAction("redo"), () => InStudio && CanUseStudio && _studio.Document is not null);
        Add("StudioToggleComment", ToggleStudioLineComment, () => InStudio && CanUseStudio && _studio.Document is not null);
        Add("StudioDuplicateLine", DuplicateActiveStudioLine, () => InStudio && CanUseStudio && _studio.Document is not null);
        Add("StudioQuickOpenFile", () => _ = ShowStudioQuickOpenDialogAsync(), () => InStudio && CanUseStudio && _studio.Project is not null && !_modalDialogOpen);
        Add("StudioZoomIn", () => AdjustStudioFontSize(1.5), () => InStudio && _studio.Document is not null);
        Add("StudioZoomOut", () => AdjustStudioFontSize(-1.5), () => InStudio && _studio.Document is not null);
        Add("StudioZoomReset", () => AdjustStudioFontSize(0, reset: true), () => InStudio && _studio.Document is not null);
        Add("StudioBuildProject", () => RunAutoDetectedProjectCommand(isTest: false), () => InStudio && _terminalPreview && CanUseStudio && _studio.Project is not null && !_terminalStarting && !_terminalEnding);
        Add("StudioTestProject", () => RunAutoDetectedProjectCommand(isTest: true), () => InStudio && _terminalPreview && CanUseStudio && _studio.Project is not null && !_terminalStarting && !_terminalEnding);

        return
        [
            StudioSideOutlineButton, StudioSideProblemsButton, StudioSplitEditorButton,
            StudioDiffCloseButton, StudioGitOpenDiffButton,
        ];
    }

    private LspWorkspaceManager EnsureLspManager()
    {
        if (_lspManager is not null) return _lspManager;
        var mgr = new LspWorkspaceManager();
        mgr.ServerStatusChanged += status => DispatcherQueue.TryEnqueue(() =>
        {
            if (!_closing && StudioLspStatusText is not null) StudioLspStatusText.Text = status;
        });
        mgr.DiagnosticsUpdated += (filePath, diags) => DispatcherQueue.TryEnqueue(() =>
        {
            if (_closing || _studio.Document is not { } doc) return;
            if (!string.Equals(doc.Path, filePath, StringComparison.OrdinalIgnoreCase)) return;
            _studioLspDiagnostics = diags;
            PushLspMarkersToMonaco(doc.Path, diags);
            RefreshStudioProblemsPanel();
        });
        _lspManager = mgr;
        return mgr;
    }

    private void OnStudioDocumentOpenedForIde(StudioDocument? doc)
    {
        if (!_unified) return;
        _studioDiffOpen = false;
        StudioDiffBanner.Visibility = Visibility.Collapsed;
        _studioLspDiagnostics = [];
        RefreshStudioOutline();

        if (doc is not null && _studio.Project is { } proj && !FileExclusionFilter.ShouldExclude(doc.Path))
        {
            var lang = StudioCodeLanguage.Resolve(doc.Path).MonacoId;
            var mgr = EnsureLspManager();
            var existingDiags = mgr.GetDiagnosticsForFile(doc.Path);
            if (existingDiags.Count > 0)
            {
                _studioLspDiagnostics = existingDiags;
                PushLspMarkersToMonaco(doc.Path, existingDiags);
            }
            _ = NotifyAndLoadLspSymbolsAsync(mgr, proj.Root, doc.Path, lang, doc.Text.Value);
        }
        RefreshStudioProblemsPanel();
    }

    private async Task NotifyAndLoadLspSymbolsAsync(LspWorkspaceManager mgr, string root, string path, string lang, string text)
    {
        try
        {
            await mgr.NotifyDocumentOpenedAsync(root, path, lang, text, _lifetime.Token);
            var session = mgr.FindExistingSession(root, lang);
            if (session is null || _closing) return;
            var lspSymbols = await session.DocumentSymbolsAsync(path, _lifetime.Token);
            if (!_closing && _studio.Document is { } cur &&
                string.Equals(cur.Path, path, StringComparison.OrdinalIgnoreCase) &&
                lspSymbols.Count > 0)
            {
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing || StudioOutlineList is null) return;
                    StudioOutlineList.ItemsSource = lspSymbols;
                    StudioOutlineStatus.Text = $"{lspSymbols.Count} symbols (LSP)";
                });
            }
        }
        catch { }
    }

    private void OnStudioDocumentChangedForIde(StudioDocument doc, string text)
    {
        if (!_unified) return;
        RefreshStudioOutline();
        if (_studio.Project is not { } proj || FileExclusionFilter.ShouldExclude(doc.Path)) return;
        var mgr = _lspManager;
        if (mgr is null) return;

        _studioLspEditDebounceCts?.Cancel();
        _studioLspEditDebounceCts?.Dispose();
        var cts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        _studioLspEditDebounceCts = cts;
        var lang = StudioCodeLanguage.Resolve(doc.Path).MonacoId;

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(250, cts.Token);
                await mgr.NotifyDocumentChangedAsync(proj.Root, doc.Path, lang, text, cts.Token);
            }
            catch { }
        }, cts.Token);
    }

    private void OnStudioDocumentSavedForIde(StudioDocument doc)
    {
        if (!_unified || _studio.Project is not { } proj || _lspManager is null) return;
        var lang = StudioCodeLanguage.Resolve(doc.Path).MonacoId;
        _ = _lspManager.NotifyDocumentSavedAsync(proj.Root, doc.Path, lang, doc.Text.Value, _lifetime.Token);
    }

    private void OnStudioDocumentClosedForIde(string path)
    {
        if (!_unified || _studio.Project is not { } proj || _lspManager is null) return;
        var lang = StudioCodeLanguage.Resolve(path).MonacoId;
        _ = _lspManager.NotifyDocumentClosedAsync(proj.Root, path, lang, _lifetime.Token);
    }

    private void OnStudioProjectChangedForIde()
    {
        _studioSplitOpen = false;
        _studioDiffOpen = false;
        if (StudioSplitEditorButton is not null) StudioSplitEditorButton.IsChecked = false;
        if (StudioDiffBanner is not null) StudioDiffBanner.Visibility = Visibility.Collapsed;
        _studioLspDiagnostics = [];
        _lspManager?.StopAll();
        _studioAiPreSnapshot = null;
        _studioAiPrePath = null;
        if (StudioAiUndoBtn is not null) StudioAiUndoBtn.Visibility = Visibility.Collapsed;
        RefreshStudioOutline();
        RefreshStudioProblemsPanel();
    }

    private void PushLspMarkersToMonaco(string path, IReadOnlyList<StudioDiagnostic> diags)
    {
        if (!StudioMonacoActive) return;
        PostStudioMonacoMessage(new
        {
            type = "setHostMarkers",
            owner = "makaw-lsp",
            path,
            markers = diags.Select(m => new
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

    private void RefreshStudioOutline()
    {
        if (!_unified || StudioOutlineList is null || StudioOutlineStatus is null) return;
        if (_studio.Document is not { } doc)
        {
            StudioOutlineList.ItemsSource = Array.Empty<StudioSymbolItem>();
            StudioOutlineStatus.Text = "Open a code file to inspect its symbols.";
            return;
        }
        if (doc.Text.IsLargeFile)
        {
            StudioOutlineList.ItemsSource = Array.Empty<StudioSymbolItem>();
            StudioOutlineStatus.Text = "Outline disabled for files >= 2 MiB to keep editing responsive.";
            return;
        }
        var items = StudioOutlineParser.Extract(doc.Path, _studio.Draft);
        StudioOutlineList.ItemsSource = items;
        StudioOutlineStatus.Text = items.Count == 0
            ? $"No symbols parsed in {Path.GetFileName(doc.Path)}."
            : items.Count == 1 ? "1 symbol" : $"{items.Count} symbols";
    }

    private void RefreshStudioProblemsPanel()
    {
        if (!_unified || StudioProblemsList is null || StudioProblemsSummary is null) return;
        var merged = new List<StudioDiagnostic>(_studioDiagnostics.Count + _studioLspDiagnostics.Count);
        merged.AddRange(_studioDiagnostics);
        foreach (var d in _studioLspDiagnostics)
        {
            if (!merged.Any(x => x.StartLine == d.StartLine && x.StartColumn == d.StartColumn && x.Message == d.Message))
                merged.Add(d);
        }
        StudioProblemsList.ItemsSource = merged;
        var errCount = merged.Count(m => m.Severity.Equals("error", StringComparison.OrdinalIgnoreCase));
        var warnCount = merged.Count(m => m.Severity.Equals("warning", StringComparison.OrdinalIgnoreCase));
        StudioProblemsSummary.Text = merged.Count == 0
            ? "No problems detected."
            : $"{errCount} error(s), {warnCount} warning(s)";
        if (_studioLspDiagnostics.Count > 0 && !StudioMonacoActive)
        {
            _studioDiagErrors = errCount;
            _studioDiagWarnings = warnCount;
            UpdateStudioProblemsIndicator();
            UpdateStudioMonacoHelpText();
        }
    }

    private void OnStudioOutlineItemClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is not StudioSymbolItem sym) return;
        JumpToStudioLineColumn(sym.Line, sym.Column);
    }

    private void OnStudioProblemsItemClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is not StudioDiagnostic diag) return;
        JumpToStudioLineColumn(diag.StartLine, diag.StartColumn);
    }

    private void JumpToStudioLineColumn(int line, int column)
    {
        if (_studio.Document is null) return;
        if (_studioDiffOpen) CloseGitDiffInEditor();
        if (StudioMonacoActive)
        {
            PostStudioMonacoMessage(new { type = "gotoLine", line, col = column });
            StudioMonacoWebView.Focus(FocusState.Programmatic);
        }
        else
        {
            var text = StudioEditor.Text ?? "";
            var offset = FindOffsetForLineColumn(text, line, column);
            StudioEditor.Focus(FocusState.Programmatic);
            StudioEditor.Select(offset, Math.Min(1, Math.Max(0, text.Length - offset)));
        }
        UpdateStudioEditorState();
    }

    private void ToggleStudioSplitEditor()
    {
        if (!_unified || _studio.Document is not { } activeDoc) return;
        _studioSplitOpen = !_studioSplitOpen;
        StudioSplitEditorButton.IsChecked = _studioSplitOpen;
        if (!_studioSplitOpen)
        {
            if (_studioMonacoReady) PostStudioMonacoMessage(new { type = "closeSplit" });
            return;
        }
        var secondTab = _studioTabs.FirstOrDefault(t => !string.Equals(t.Document.Path, activeDoc.Path, StringComparison.OrdinalIgnoreCase));
        var splitPath = secondTab?.Document.Path ?? activeDoc.Path;
        var splitText = secondTab?.Draft ?? _studio.Draft;
        var lang = StudioCodeLanguage.Resolve(splitPath).MonacoId;
        if (StudioMonacoActive)
        {
            PostStudioMonacoMessage(new { type = "openSplit", path = splitPath, language = lang, text = splitText });
            StudioMessageText($"Split view open: {Path.GetFileName(splitPath)}");
        }
    }

    private async Task OpenGitDiffInEditorAsync()
    {
        if (_studio.Project is not { } proj || _studioGitStatus is not { Changes.Count: > 0 } status) return;
        var change = (StudioGitList.SelectedItem as GitFileChange) ?? status.Changes[0];
        var relPath = change.Path;
        var fullPath = Path.GetFullPath(Path.Combine(proj.Root, relPath));
        if (FileExclusionFilter.ShouldExclude(fullPath))
        {
            ShowMakawToast("Protected credential or metadata files cannot be opened in Diff.");
            return;
        }
        var (okHead, headText) = await Task.Run(() => StudioGit.GetHeadContentAsync(proj.Root, relPath, _lifetime.Token));
        var origText = okHead ? headText : "";
        string modText;
        var openTab = _studioTabs.FirstOrDefault(t => string.Equals(t.Document.Path, fullPath, StringComparison.OrdinalIgnoreCase));
        if (openTab is not null) modText = openTab.Draft;
        else if (File.Exists(fullPath))
        {
            try
            {
                var doc = await Task.Run(() => ProjectDisk.ReadFile(proj, fullPath, _lifetime.Token));
                modText = doc.Text.Value;
            }
            catch { modText = ""; }
        }
        else modText = "";

        if (!StudioMonacoActive) EnsureStudioMonacoWeb();
        if (_studioMonacoReady && !_studioMonacoFailed)
        {
            _studioDiffOpen = true;
            StudioDiffTitle.Text = $"Git Diff · HEAD ↔ {relPath}";
            StudioDiffBanner.Visibility = Visibility.Visible;
            var lang = StudioCodeLanguage.Resolve(fullPath).MonacoId;
            PostStudioMonacoMessage(new { type = "openDiff", path = relPath, language = lang, originalText = origText, modifiedText = modText });
        }
        RefreshCommands();
    }

    private void CloseGitDiffInEditor()
    {
        _studioDiffOpen = false;
        StudioDiffBanner.Visibility = Visibility.Collapsed;
        if (_studioMonacoReady) PostStudioMonacoMessage(new { type = "closeDiff" });
        RefreshCommands();
    }

    private async Task ShowStudioGotoLineDialogAsync()
    {
        if (_modalDialogOpen || _studio.Document is null || Root.XamlRoot is not { } root) return;
        var box = new TextBox
        {
            Header = "Go to line number",
            PlaceholderText = "e.g. 42 or 42:10",
            Text = _studioMonacoLine.ToString(),
        };
        AutomationProperties.SetAutomationId(box, "StudioGotoLineInput");
        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Go to Line",
            Content = box,
            PrimaryButtonText = "Go",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "StudioGotoLineDialog");
        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;
        }
        finally { _modalDialogOpen = false; }

        var parts = box.Text.Trim().Split(':');
        if (int.TryParse(parts[0], out var line) && line > 0)
        {
            var col = parts.Length > 1 && int.TryParse(parts[1], out var c) && c > 0 ? c : 1;
            JumpToStudioLineColumn(line, col);
        }
    }

    private async Task FormatActiveStudioDocumentAsync()
    {
        if (_studio.Project is not { } proj || _studio.Document is not { } doc || FileExclusionFilter.ShouldExclude(doc.Path)) return;
        var lang = StudioCodeLanguage.Resolve(doc.Path).MonacoId;
        var session = EnsureLspManager().FindExistingSession(proj.Root, lang) ??
                      await EnsureLspManager().GetOrStartSessionAsync(proj.Root, lang, _lifetime.Token);
        if (session is not null)
        {
            var edits = await session.FormattingAsync(doc.Path, 4, true, _lifetime.Token);
            if (edits.Count == 0)
            {
                StudioMessageText("Document already formatted.");
                return;
            }
            var updated = LspClientSession.ApplyTextEdits(_studio.Draft, edits);
            ApplyEditedTextToActiveStudioBuffer(doc, updated);
            StudioMessageText($"Formatted {Path.GetFileName(doc.Path)} via {session.Spec.ServerKey}.");
            return;
        }

        // Built-in format fallback when no external LSP formatter is active
        var ext = Path.GetExtension(doc.Path).ToLowerInvariant();
        if (ext is ".json" or ".jsonc")
        {
            try
            {
                using var parsed = JsonDocument.Parse(_studio.Draft, new JsonDocumentOptions
                {
                    AllowTrailingCommas = true,
                    CommentHandling = JsonCommentHandling.Skip,
                });
                using var ms = new MemoryStream();
                using (var writer = new Utf8JsonWriter(ms, new JsonWriterOptions { Indented = true }))
                {
                    parsed.RootElement.WriteTo(writer);
                }
                var formatted = Encoding.UTF8.GetString(ms.ToArray());
                ApplyEditedTextToActiveStudioBuffer(doc, formatted);
                StudioMessageText($"Formatted {Path.GetFileName(doc.Path)} cleanly (built-in JSON formatter).");
                return;
            }
            catch (JsonException jex)
            {
                StudioMessageText($"JSON syntax error (Ln {(jex.LineNumber ?? 0) + 1}): {jex.Message}");
                return;
            }
        }
        if (ext is ".xml" or ".xaml" or ".csproj" or ".props" or ".targets" or ".svg")
        {
            try
            {
                var xdoc = XDocument.Parse(_studio.Draft, LoadOptions.PreserveWhitespace);
                var formatted = xdoc.Declaration is not null
                    ? xdoc.Declaration + Environment.NewLine + xdoc.ToString(SaveOptions.None)
                    : xdoc.ToString(SaveOptions.None);
                ApplyEditedTextToActiveStudioBuffer(doc, formatted);
                StudioMessageText($"Formatted {Path.GetFileName(doc.Path)} cleanly (built-in XML formatter).");
                return;
            }
            catch (Exception xex)
            {
                StudioMessageText($"XML syntax error: {xex.Message}");
                return;
            }
        }

        if (StudioMonacoActive)
        {
            PostStudioMonacoMessage(new { type = "editorAction", action = "formatDocument" });
            StudioMessageText($"Triggered Monaco formatting for {Path.GetFileName(doc.Path)}.");
            return;
        }

        var lines = _studio.Draft.Split('\n');
        for (var i = 0; i < lines.Length; i++) lines[i] = lines[i].TrimEnd(' ', '\t');
        var trimmed = string.Join('\n', lines);
        if (trimmed != _studio.Draft)
        {
            ApplyEditedTextToActiveStudioBuffer(doc, trimmed);
            StudioMessageText($"Trimmed trailing whitespace in {Path.GetFileName(doc.Path)}.");
        }
        else
        {
            StudioMessageText($"No LSP formatter installed for {lang}; whitespace already clean.");
        }
    }

    private void TriggerStudioEditAction(string action)
    {
        if (!CanUseStudio || _studio.Document is null) return;
        if (StudioMonacoActive)
        {
            PostStudioMonacoMessage(new { type = "editorAction", action });
            StudioMonacoWebView.Focus(FocusState.Programmatic);
            return;
        }
        if (action == "undo" && StudioEditor.CanUndo) StudioEditor.Undo();
        else if (action == "redo" && StudioEditor.CanRedo) StudioEditor.Redo();
        StudioEditor.Focus(FocusState.Programmatic);
    }

    private void DuplicateActiveStudioLine()
    {
        if (!CanUseStudio || _studio.Document is not { } doc) return;
        if (StudioMonacoActive)
        {
            PostStudioMonacoMessage(new { type = "editorAction", action = "duplicateLine" });
            StudioMonacoWebView.Focus(FocusState.Programmatic);
            return;
        }
        var raw = StudioEditor.Text ?? "";
        var pos = Math.Clamp(StudioEditor.SelectionStart, 0, raw.Length);
        var lineStart = pos > 0 ? raw.LastIndexOf('\n', pos - 1) + 1 : 0;
        var lineEnd = raw.IndexOf('\n', pos);
        if (lineEnd < 0) lineEnd = raw.Length;
        var line = raw[lineStart..lineEnd].TrimEnd('\r');
        var updated = raw.Insert(lineEnd, Environment.NewLine + line);
        ApplyEditedTextToActiveStudioBuffer(doc, updated);
    }

    private void AdjustStudioFontSize(double delta, bool reset = false)
    {
        _studioFontSize = reset ? 13.5 : Math.Clamp(_studioFontSize + delta, 9.0, 26.0);
        if (StudioEditor is not null) StudioEditor.FontSize = _studioFontSize;
        if (StudioLineNumbers is not null) StudioLineNumbers.FontSize = _studioFontSize;
        SyncStudioMonacoOptions();
        StudioMessageText($"Editor zoom: {_studioFontSize:0.#} px");
    }

    private async Task ShowStudioQuickOpenDialogAsync()
    {
        if (_modalDialogOpen || _studio.Project is not { } proj || Root.XamlRoot is not { } root) return;
        var allFiles = await Task.Run(() =>
        {
            var list = new List<(string Rel, string Full)>(256);
            var dirs = new Stack<string>();
            dirs.Push(proj.Root);
            while (dirs.Count > 0 && list.Count < 400)
            {
                var dir = dirs.Pop();
                try
                {
                    foreach (var file in Directory.EnumerateFiles(dir))
                    {
                        if (list.Count >= 400) break;
                        if (FileExclusionFilter.ShouldExclude(file) || !StudioText.Supports(file)) continue;
                        list.Add((Path.GetRelativePath(proj.Root, file), file));
                    }
                    foreach (var sub in Directory.EnumerateDirectories(dir))
                    {
                        var name = Path.GetFileName(sub);
                        if (name is ".git" or "bin" or "obj" or "node_modules" or ".vs" or "dist" or "build" or "packages") continue;
                        if (FileExclusionFilter.ShouldExclude(sub)) continue;
                        dirs.Push(sub);
                    }
                }
                catch { }
            }
            list.Sort((a, b) => StringComparer.OrdinalIgnoreCase.Compare(a.Rel, b.Rel));
            return list;
        }, _lifetime.Token);

        var filterBox = new TextBox { PlaceholderText = "Type part of a file path…", MaxLength = 120 };
        AutomationProperties.SetAutomationId(filterBox, "StudioQuickOpenInput");
        var listView = new ListView
        {
            Height = 280,
            SelectionMode = ListViewSelectionMode.Single,
            ItemsSource = allFiles.Select(f => f.Rel).ToArray(),
        };
        AutomationProperties.SetAutomationId(listView, "StudioQuickOpenList");
        if (allFiles.Count > 0) listView.SelectedIndex = 0;

        filterBox.TextChanged += (_, _) =>
        {
            var q = filterBox.Text.Trim();
            var filtered = string.IsNullOrEmpty(q)
                ? allFiles.Select(f => f.Rel).ToArray()
                : allFiles.Where(f => f.Rel.Contains(q, StringComparison.OrdinalIgnoreCase)).Select(f => f.Rel).ToArray();
            listView.ItemsSource = filtered;
            if (filtered.Length > 0) listView.SelectedIndex = 0;
        };

        var panel = new StackPanel { Spacing = 8, MinWidth = 480 };
        panel.Children.Add(filterBox);
        panel.Children.Add(listView);
        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Quick Open Project File",
            Content = panel,
            PrimaryButtonText = "Open",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "StudioQuickOpenDialog");
        listView.DoubleTapped += (_, _) => { if (listView.SelectedItem is string) dlg.Hide(); };
        _modalDialogOpen = true;
        ContentDialogResult res;
        try { res = await dlg.ShowAsync(); }
        finally { _modalDialogOpen = false; }

        if ((res == ContentDialogResult.Primary || res == ContentDialogResult.None) &&
            listView.SelectedItem is string rel &&
            allFiles.FirstOrDefault(f => f.Rel == rel).Full is { Length: > 0 } full)
        {
            OpenStudioFile(full, reload: false);
        }
    }

    private void RunAutoDetectedProjectCommand(bool isTest)
    {
        if (!_unified || !CanUseStudio || _studio.Project is not { } proj) return;
        var root = proj.Root;
        string? cmd = null;
        Func<TerminalShellKind, string>? cmdFactory = null;
        string? label = null;
        try
        {
            if (isTest && File.Exists(Path.Combine(root, "run_tests.sh")))
            {
                var runner = Path.Combine(root, "run_tests.sh");
                cmdFactory = shell => BuildRunScriptCommand(runner, shell);
                label = "Bash test runner (run_tests.sh)";
            }
            else if (Directory.EnumerateFiles(root, "*.sln").Any() || Directory.EnumerateFiles(root, "*.csproj").Any())
            {
                cmd = isTest ? "dotnet test" : "dotnet build";
                label = isTest ? ".NET tests" : ".NET build";
            }
            else if (File.Exists(Path.Combine(root, "package.json")))
            {
                cmd = isTest ? "npm test" : "npm run build";
                label = isTest ? "npm test" : "npm build";
            }
            else if (File.Exists(Path.Combine(root, "Cargo.toml")))
            {
                cmd = isTest ? "cargo test" : "cargo build";
                label = isTest ? "Cargo tests" : "Cargo build";
            }
            else if (File.Exists(Path.Combine(root, "go.mod")))
            {
                cmd = isTest ? "go test ./..." : "go build ./...";
                label = isTest ? "Go tests" : "Go build";
            }
            else if (File.Exists(Path.Combine(root, "pyproject.toml")) ||
                     File.Exists(Path.Combine(root, "pytest.ini")) ||
                     Directory.EnumerateFiles(root, "test_*.py").Any() ||
                     Directory.EnumerateFiles(root, "*_test.py").Any())
            {
                if (isTest)
                {
                    var hasPytest = HasCommandOnPath("pytest.exe") || HasCommandOnPath("pytest.cmd");
                    cmd = hasPytest ? "pytest -v --tb=short" : "python -m unittest discover -v";
                    label = hasPytest ? "pytest" : "Python unittest";
                }
                else
                {
                    cmd = "python -m compileall .";
                    label = "Python compile check";
                }
            }
            else if (File.Exists(Path.Combine(root, "Makefile")))
            {
                cmd = isTest ? "make test" : "make";
                label = isTest ? "make test" : "make";
            }
        }
        catch { }

        if (cmd is null && cmdFactory is null)
        {
            StudioMessageText("No .csproj, package.json, Cargo.toml, go.mod, pyproject.toml, Python tests, run_tests.sh, or Makefile detected at project root.");
            return;
        }
        var chosenFactory = cmdFactory ?? (_ => cmd!);
        var chosenDisplay = cmd ?? "run_tests.sh";
        ShowMakawToast($"Running {label} ({chosenDisplay})");
        RunCommandInStudioTerminal(chosenFactory, $"Running {chosenDisplay} in Anvil Shell…");
    }

    private static bool HasCommandOnPath(string exeName)
    {
        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var dir in pathEnv.Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            try
            {
                if (File.Exists(Path.Combine(dir, exeName))) return true;
            }
            catch { }
        }
        return false;
    }

    private async Task GotoStudioDefinitionAsync()
    {
        if (_studio.Project is not { } proj || _studio.Document is not { } doc || FileExclusionFilter.ShouldExclude(doc.Path)) return;
        var lang = StudioCodeLanguage.Resolve(doc.Path).MonacoId;
        var session = EnsureLspManager().FindExistingSession(proj.Root, lang);
        if (session is null) return;
        var locs = await session.DefinitionAsync(doc.Path, _studioMonacoLine, _studioMonacoCol, _lifetime.Token);
        if (locs.Count == 0) return;
        var target = locs[0];
        if (string.Equals(target.Path, doc.Path, StringComparison.OrdinalIgnoreCase))
            JumpToStudioLineColumn(target.Line, target.Column);
        else if (File.Exists(target.Path) && !FileExclusionFilter.ShouldExclude(target.Path))
        {
            OpenStudioFile(target.Path, reload: false);
            DispatcherQueue.TryEnqueue(() => JumpToStudioLineColumn(target.Line, target.Column));
        }
    }

    private async Task RenameActiveStudioSymbolAsync()
    {
        if (_modalDialogOpen || _studio.Project is not { } proj || _studio.Document is not { } doc ||
            Root.XamlRoot is not { } root || FileExclusionFilter.ShouldExclude(doc.Path)) return;
        var lang = StudioCodeLanguage.Resolve(doc.Path).MonacoId;
        var session = EnsureLspManager().FindExistingSession(proj.Root, lang);
        if (session is null)
        {
            StudioMessageText($"Start an LSP language pack for {lang} to rename symbols.");
            return;
        }

        var box = new TextBox { Header = "New symbol name", PlaceholderText = "RenamedIdentifier" };
        AutomationProperties.SetAutomationId(box, "StudioRenameSymbolInput");
        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Rename Symbol",
            Content = box,
            PrimaryButtonText = "Rename",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "StudioRenameSymbolDialog");
        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;
        }
        finally { _modalDialogOpen = false; }

        var newName = box.Text.Trim();
        if (string.IsNullOrWhiteSpace(newName)) return;
        var changes = await session.RenameAsync(doc.Path, _studioMonacoLine, _studioMonacoCol, newName, _lifetime.Token);
        if (changes.TryGetValue(doc.Path, out var edits) && edits.Count > 0)
        {
            var updated = LspClientSession.ApplyTextEdits(_studio.Draft, edits);
            ApplyEditedTextToActiveStudioBuffer(doc, updated);
            StudioMessageText($"Renamed symbol across {edits.Count} edit(s).");
        }
    }

    private void ApplyEditedTextToActiveStudioBuffer(StudioDocument doc, string updated)
    {
        var normalized = StudioText.NormalizeEditor(updated);
        _studioAssigning = true;
        try
        {
            _studio.Edit(normalized);
            if (ActiveStudioTab is { } tab && string.Equals(tab.Document.Path, doc.Path, StringComparison.OrdinalIgnoreCase))
            {
                tab.Draft = normalized;
                UpdateStudioTabHeader(tab);
            }
            if (!StudioUsesLargeFileFastPath(doc) && StudioEditor.Text != normalized) StudioEditor.Text = normalized;
            SyncStudioMonacoValue(doc.Path, normalized);
            UpdateStudioGutter();
            UpdateStudioEditorState();
            RefreshStudioOutline();
        }
        finally { _studioAssigning = false; }
    }

    private async Task HandleStudioMonacoLspRequestAsync(string reqId, string method, string path, int line, int col)
    {
        object? data = null;
        try
        {
            if (_studio.Project is { } proj && !string.IsNullOrWhiteSpace(path) && !FileExclusionFilter.ShouldExclude(path))
            {
                var lang = StudioCodeLanguage.Resolve(path).MonacoId;
                var session = EnsureLspManager().FindExistingSession(proj.Root, lang);
                if (session is not null)
                {
                    if (method == "completion")
                    {
                        var items = await session.CompletionAsync(path, line, col, _lifetime.Token);
                        data = items.Select(i => new { label = i.Label, detail = i.Detail, insertText = i.InsertText, kind = i.Kind }).ToArray();
                    }
                    else if (method == "hover")
                    {
                        var hover = await session.HoverAsync(path, line, col, _lifetime.Token);
                        if (hover is not null) data = new { markdown = hover.Markdown };
                    }
                }
            }
        }
        catch (Exception ex) { Debug.WriteLine($"LSP bridge {method}: {ex.Message}"); }
        DispatcherQueue.TryEnqueue(() =>
        {
            if (!_closing && _studioMonacoReady)
                PostStudioMonacoMessage(new { type = "lspResponse", reqId, data });
        });
    }

    private void DisposeAnvilIdeResources()
    {
        try { _studioLspEditDebounceCts?.Cancel(); _studioLspEditDebounceCts?.Dispose(); } catch { }
        try { _lspManager?.Dispose(); } catch { }
    }
}
