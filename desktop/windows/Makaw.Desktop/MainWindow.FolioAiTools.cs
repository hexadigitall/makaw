using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;
using Windows.UI.Core;

namespace Makaw.Desktop;

/// <summary>
/// Unified in-place AI bars for Makaw Sheets, Makaw Slides, and Makaw LaTeX Workbench:
/// shares the single <see cref="AiChatService"/> failover stack, read-only local file attachment
/// resolver (<see cref="DocumentAiSourceLoader"/>), and each tool's native Undo/Render pipeline.
/// </summary>
public sealed partial class MainWindow
{
    private CancellationTokenSource? _sheetsAiCts;
    private bool _sheetsAiStreaming;
    private SpreadsheetWorkbookSnapshot? _sheetsAiPreSnapshot;

    private CancellationTokenSource? _slidesAiCts;
    private bool _slidesAiStreaming;
    private PresentationDeckSnapshot? _slidesAiPreSnapshot;

    private CancellationTokenSource? _latexAiCts;
    private bool _latexAiStreaming;
    private string? _latexAiPreSnapshot;

    private CancellationTokenSource? _studioAiCts;
    private bool _studioAiStreaming;
    private string? _studioAiPreSnapshot;
    private string? _studioAiPrePath;

    private Control[] RegisterFolioAiToolsCommands()
    {
        if (!_unified) return [];

        // Sheets AI bar
        Add("SheetsAiInlineOpen", OpenSheetsAiInlineBar,
            () => _unified && _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_modalDialogOpen);
        Add("SheetsAiInlineAttachFile", () => _ = AttachFileToInlineBarAsync(SheetsAiPromptBox, SheetsAiStatusText, "Build Sheet"),
            () => _unified && _activeDocTool == ActiveDocTool.SheetsStudio && !_sheetsAiStreaming && !_modalDialogOpen);
        Add("SheetsAiInlineRun", () => _ = RunSheetsAiInlineAsync(),
            () => _unified && _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetsAiStreaming && !_modalDialogOpen);
        Add("SheetsAiInlineStop", () => _sheetsAiCts?.Cancel(), () => _unified && _sheetsAiStreaming);
        Add("SheetsAiInlineUndo", UndoSheetsAiInline,
            () => _unified && _activeDocTool == ActiveDocTool.SheetsStudio && !_sheetsAiStreaming && _sheetsAiPreSnapshot is not null);
        Add("SheetsAiInlineClose", CloseSheetsAiInlineBar,
            () => _unified && SheetsAiInlineBar.Visibility == Visibility.Visible);

        // Slides AI bar
        Add("SlidesAiInlineOpen", OpenSlidesAiInlineBar,
            () => _unified && _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && !_modalDialogOpen);
        Add("SlidesAiInlineAttachFile", () => _ = AttachFileToInlineBarAsync(SlidesAiPromptBox, SlidesAiStatusText, "Build Slides"),
            () => _unified && _activeDocTool == ActiveDocTool.SlidesStudio && !_slidesAiStreaming && !_modalDialogOpen);
        Add("SlidesAiInlineRun", () => _ = RunSlidesAiInlineAsync(),
            () => _unified && _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && !_slidesAiStreaming && !_modalDialogOpen);
        Add("SlidesAiInlineStop", () => _slidesAiCts?.Cancel(), () => _unified && _slidesAiStreaming);
        Add("SlidesAiInlineUndo", UndoSlidesAiInline,
            () => _unified && _activeDocTool == ActiveDocTool.SlidesStudio && !_slidesAiStreaming && _slidesAiPreSnapshot is not null);
        Add("SlidesAiInlineClose", CloseSlidesAiInlineBar,
            () => _unified && SlidesAiInlineBar.Visibility == Visibility.Visible);

        // LaTeX AI bar
        Add("LatexAiInlineOpen", OpenLatexAiInlineBar,
            () => _unified && _activeDocTool == ActiveDocTool.LatexStudio && !_modalDialogOpen);
        Add("LatexAiInlineAttachFile", () => _ = AttachFileToInlineBarAsync(LatexAiPromptBox, LatexAiStatusText, "Write TeX"),
            () => _unified && _activeDocTool == ActiveDocTool.LatexStudio && !_latexAiStreaming && !_modalDialogOpen);
        Add("LatexAiInlineRun", () => _ = RunLatexAiInlineAsync(),
            () => _unified && _activeDocTool == ActiveDocTool.LatexStudio && !_latexAiStreaming && !_modalDialogOpen);
        Add("LatexAiInlineStop", () => _latexAiCts?.Cancel(), () => _unified && _latexAiStreaming);
        Add("LatexAiInlineUndo", UndoLatexAiInline,
            () => _unified && _activeDocTool == ActiveDocTool.LatexStudio && !_latexAiStreaming && _latexAiPreSnapshot is not null);
        Add("LatexAiInlineClose", CloseLatexAiInlineBar,
            () => _unified && LatexAiInlineBar.Visibility == Visibility.Visible);

        // Anvil IDE AI bar
        Add("StudioAiInlineOpen", OpenStudioAiInlineBar,
            () => _unified && InStudio && CanUseStudio && !_modalDialogOpen);
        Add("StudioAiInlineAttachFile", () => _ = AttachFileToInlineBarAsync(StudioAiPromptBox, StudioAiStatusText, "Run AI"),
            () => _unified && InStudio && CanUseStudio && !_studioAiStreaming && !_modalDialogOpen);
        Add("StudioAiInlineRun", () => _ = RunStudioAiInlineAsync(),
            () => _unified && InStudio && CanUseStudio && !_studioAiStreaming && !_modalDialogOpen);
        Add("StudioAiInlineStop", () => _studioAiCts?.Cancel(), () => _unified && _studioAiStreaming);
        Add("StudioAiInlineUndo", UndoStudioAiInline,
            () => _unified && InStudio && !_studioAiStreaming && _studioAiPreSnapshot is not null &&
                  _studio.Document is { } d && string.Equals(d.Path, _studioAiPrePath, StringComparison.OrdinalIgnoreCase));
        Add("StudioAiInlineClose", CloseStudioAiInlineBar,
            () => _unified && StudioAiInlineBar.Visibility == Visibility.Visible);

        return
        [
            SheetsAiTransformButton, SheetsAiFileBtn, SheetsAiRunBtn, SheetsAiStopBtn, SheetsAiUndoBtn, SheetsAiCloseBtn,
            SlidesAiTransformButton, SlidesAiFileBtn, SlidesAiRunBtn, SlidesAiStopBtn, SlidesAiUndoBtn, SlidesAiCloseBtn,
            LatexAiTransformButton, LatexAiFileBtn, LatexAiRunBtn, LatexAiStopBtn, LatexAiUndoBtn, LatexAiCloseBtn,
            StudioAiTransformButton, StudioAiFileBtn, StudioAiRunBtn, StudioAiStopBtn, StudioAiUndoBtn, StudioAiCloseBtn,
        ];
    }

    private async Task AttachFileToInlineBarAsync(TextBox targetBox, TextBlock statusBlock, string verbLabel)
    {
        if (_modalDialogOpen || _closing) return;
        try
        {
            var picked = await DocumentPicker.PickAnyFileAsync(AppWindow.Id, _lifetime.Token);
            if (string.IsNullOrWhiteSpace(picked)) return;
            var quoted = picked.Contains(' ') ? $"\"{picked}\"" : picked;
            var existing = (targetBox.Text ?? "").Trim();
            targetBox.Text = string.IsNullOrEmpty(existing)
                ? $"Complete and format {quoted}"
                : $"{existing} {quoted}";
            statusBlock.Text = $"Attached {Path.GetFileName(picked)} — click {verbLabel}.";
            targetBox.Focus(FocusState.Programmatic);
        }
        catch (OperationCanceledException) { }
    }

    private void OnSheetsAiPromptKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter &&
            InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down))
        {
            args.Handled = true;
            _ = RunSheetsAiInlineAsync();
        }
        else if (args.Key == VirtualKey.Escape)
        {
            args.Handled = true;
            CloseSheetsAiInlineBar();
        }
    }

    private void OnSlidesAiPromptKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter &&
            InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down))
        {
            args.Handled = true;
            _ = RunSlidesAiInlineAsync();
        }
        else if (args.Key == VirtualKey.Escape)
        {
            args.Handled = true;
            CloseSlidesAiInlineBar();
        }
    }

    private void OnLatexAiPromptKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter &&
            InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down))
        {
            args.Handled = true;
            _ = RunLatexAiInlineAsync();
        }
        else if (args.Key == VirtualKey.Escape)
        {
            args.Handled = true;
            CloseLatexAiInlineBar();
        }
    }

    // ---------- Sheets Inline AI ----------

    private void OpenSheetsAiInlineBar()
    {
        if (_activeDocTool != ActiveDocTool.SheetsStudio || _activeSpreadsheet is null) return;
        var activeProv = ActiveAiProvider();
        SheetsAiStatusText.Text = activeProv is not null
            ? $"Active AI: {activeProv.Name} · {activeProv.Model} (auto-switch {(EnsureAiConfig().AutoSwitch ? "ON" : "OFF")})"
            : "Configure an AI provider in Makaw AI (Ctrl+Alt+A → Providers…).";
        SheetsAiInlineBar.Visibility = Visibility.Visible;
        SheetsAiPromptBox.Focus(FocusState.Programmatic);
        RefreshCommands();
    }

    private void CloseSheetsAiInlineBar()
    {
        if (_sheetsAiStreaming) _sheetsAiCts?.Cancel();
        SheetsAiInlineBar.Visibility = Visibility.Collapsed;
        RefreshCommands();
    }

    private void UndoSheetsAiInline()
    {
        if (_activeSpreadsheet is not { } wb || _sheetsAiPreSnapshot is null) return;
        (_activeSheetIndex, _selectedSheetRow, _selectedSheetCol) = wb.RestoreSnapshot(_sheetsAiPreSnapshot);
        _sheetsAiPreSnapshot = null;
        SheetsAiUndoBtn.Visibility = Visibility.Collapsed;
        _sheetDirty = true;
        RenderInteractiveSheet(_activeSheetIndex);
        SheetsAiStatusText.Text = "Reverted workbook to state before AI generation.";
        RefreshCommands();
    }

    private async Task RunSheetsAiInlineAsync()
    {
        if (_activeDocTool != ActiveDocTool.SheetsStudio || _activeSpreadsheet is not { } wb || _sheetsAiStreaming) return;
        var cfg = EnsureAiConfig();
        if (cfg.Active is not { } active)
        {
            SheetsAiStatusText.Text = "No AI provider configured — open Makaw AI → Providers… first.";
            return;
        }

        var rawPrompt = (SheetsAiPromptBox.Text ?? "").Trim();
        var modeIdx = Math.Clamp(SheetsAiModeCombo.SelectedIndex, 0, 2);
        var mode = modeIdx switch { 1 => "formula", 2 => "summary", _ => "workbook" };
        if (rawPrompt.Length == 0)
        {
            rawPrompt = mode == "formula"
                ? $"Write the optimal formula for cell {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow}."
                : "Build a clean structured spreadsheet model with real Excel formulas and totals.";
        }

        _sheetsAiCts?.Dispose();
        _sheetsAiCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var ct = _sheetsAiCts.Token;

        _sheetsAiStreaming = true;
        _sheetsAiPreSnapshot = wb.CaptureSnapshot(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol);
        SheetsAiStopBtn.Visibility = Visibility.Visible;
        SheetsAiUndoBtn.Visibility = Visibility.Collapsed;
        RefreshCommands();

        var loadedSummary = "";
        try
        {
            var effectivePrompt = rawPrompt;
            if (DocumentAiSourceLoader.ContainsCandidateFilePath(rawPrompt))
            {
                SheetsAiStatusText.Text = "Loading attached file…";
                var imgs = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
                var resolved = await DocumentAiSourceLoader.ResolvePromptWithFilesAsync(rawPrompt, imgs, ct);
                if (resolved.LoadedFileNames.Count == 0 && !string.IsNullOrWhiteSpace(resolved.ErrorMessage))
                {
                    SheetsAiStatusText.Text = resolved.ErrorMessage;
                    return;
                }
                effectivePrompt = resolved.EnrichedPrompt;
                loadedSummary = $"Loaded {string.Join(", ", resolved.LoadedFileNames)} · ";
            }

            var context = FolioAiWorkbookAndDeckService.BuildWorkbookContextSummary(wb, _activeSheetIndex, _selectedSheetRow, _selectedSheetCol);
            var userMsg = $"{effectivePrompt}\n\n[Current Workbook State]\n{context}";
            var sysPrompt = FolioAiWorkbookAndDeckService.BuildSheetsAiSystemPrompt(mode);
            SheetsAiStatusText.Text = $"Building via {active.Name} · {active.Model}…";

            var res = await _aiChatService.StreamWithAutoFailoverAsync(
                cfg,
                active,
                [new AiChatMessage("system", sysPrompt), new AiChatMessage("user", userMsg)],
                _ => { },
                (nextProv, nextModel, _) => DispatcherQueue.TryEnqueue(() =>
                {
                    if (!_closing) SheetsAiStatusText.Text = $"Auto-switching to {nextProv.Name} · {nextModel}…";
                }),
                ct,
                timeout: TimeSpan.FromSeconds(75),
                minResponseChars: mode == "formula" ? 2 : 80,
                autoContinueOnLength: mode == "workbook");

            var badge = res.Switched
                ? $"Auto-switched → {res.UsedProvider.Name} · {res.UsedModel}"
                : $"{res.UsedProvider.Name} · {res.UsedModel}";

            if (mode == "formula")
            {
                var formula = FolioAiWorkbookAndDeckService.ExtractSingleFormula(res.Text);
                PushSheetUndo();
                wb.SetCell(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol, formula);
                _sheetDirty = true;
                RenderInteractiveSheet(_activeSheetIndex);
                SheetsAiUndoBtn.Visibility = Visibility.Visible;
                SheetsAiStatusText.Text = $"Done ({badge}) · {loadedSummary}Applied {formula} at {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow}";
            }
            else
            {
                PushSheetUndo();
                var (sheetCount, rowCount, formulaCount) = FolioAiWorkbookAndDeckService.ApplyAiOutputToWorkbook(
                    wb, _activeSheetIndex, res.Text, replaceWorkbook: mode == "workbook");
                if (sheetCount == 0)
                {
                    SheetsAiStatusText.Text = $"Done ({badge}) · AI did not return tabular rows to apply.";
                    return;
                }
                _sheetDirty = true;
                _activeSheetIndex = mode == "summary" ? wb.Sheets.Count - 1 : 0;
                _selectedSheetRow = 1;
                _selectedSheetCol = 1;
                RenderInteractiveSheet(_activeSheetIndex);
                SheetsAiUndoBtn.Visibility = Visibility.Visible;
                SheetsAiStatusText.Text = $"Done ({badge}) · {loadedSummary}sheets={sheetCount};rows={rowCount};formulas={formulaCount}";
                ShowMakawToast($"Built {sheetCount} sheet(s) ({formulaCount} live formula(s))");
            }
        }
        catch (OperationCanceledException)
        {
            SheetsAiStatusText.Text = "Sheets AI generation stopped.";
        }
        catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or IOException or ReaderException)
        {
            SheetsAiStatusText.Text = $"Sheets AI failed: {ex.Message}";
        }
        finally
        {
            _sheetsAiStreaming = false;
            SheetsAiStopBtn.Visibility = Visibility.Collapsed;
            RefreshCommands();
        }
    }

    // ---------- Slides Inline AI ----------

    private void OpenSlidesAiInlineBar()
    {
        if (_activeDocTool != ActiveDocTool.SlidesStudio || _activeDeck is null) return;
        var activeProv = ActiveAiProvider();
        SlidesAiStatusText.Text = activeProv is not null
            ? $"Active AI: {activeProv.Name} · {activeProv.Model} (auto-switch {(EnsureAiConfig().AutoSwitch ? "ON" : "OFF")})"
            : "Configure an AI provider in Makaw AI (Ctrl+Alt+A → Providers…).";
        SlidesAiInlineBar.Visibility = Visibility.Visible;
        SlidesAiPromptBox.Focus(FocusState.Programmatic);
        RefreshCommands();
    }

    private void CloseSlidesAiInlineBar()
    {
        if (_slidesAiStreaming) _slidesAiCts?.Cancel();
        SlidesAiInlineBar.Visibility = Visibility.Collapsed;
        RefreshCommands();
    }

    private void UndoSlidesAiInline()
    {
        if (_activeDeck is not { } deck || _slidesAiPreSnapshot is null) return;
        _activeSlideIndex = deck.RestoreSnapshot(_slidesAiPreSnapshot);
        _slidesAiPreSnapshot = null;
        SlidesAiUndoBtn.Visibility = Visibility.Collapsed;
        _slidesDirty = true;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
        SlidesAiStatusText.Text = "Reverted deck to state before AI generation.";
        RefreshCommands();
    }

    private async Task RunSlidesAiInlineAsync()
    {
        if (_activeDocTool != ActiveDocTool.SlidesStudio || _activeDeck is not { } deck || _slidesAiStreaming) return;
        var cfg = EnsureAiConfig();
        if (cfg.Active is not { } active)
        {
            SlidesAiStatusText.Text = "No AI provider configured — open Makaw AI → Providers… first.";
            return;
        }

        var rawPrompt = (SlidesAiPromptBox.Text ?? "").Trim();
        var modeIdx = Math.Clamp(SlidesAiModeCombo.SelectedIndex, 0, 2);
        var mode = modeIdx switch { 1 => "slide", 2 => "notes", _ => "deck" };
        if (rawPrompt.Length == 0)
        {
            rawPrompt = mode == "notes"
                ? "Write concise speaker notes for the active slide."
                : "Create an executive 8-slide deck on this topic with structured bullets, tables, and speaker notes.";
        }

        _slidesAiCts?.Dispose();
        _slidesAiCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var ct = _slidesAiCts.Token;

        _slidesAiStreaming = true;
        _slidesAiPreSnapshot = deck.CaptureSnapshot(_activeSlideIndex);
        SlidesAiStopBtn.Visibility = Visibility.Visible;
        SlidesAiUndoBtn.Visibility = Visibility.Collapsed;
        RefreshCommands();

        var loadedSummary = "";
        try
        {
            var effectivePrompt = rawPrompt;
            if (DocumentAiSourceLoader.ContainsCandidateFilePath(rawPrompt))
            {
                SlidesAiStatusText.Text = "Loading attached brief…";
                var imgs = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
                var resolved = await DocumentAiSourceLoader.ResolvePromptWithFilesAsync(rawPrompt, imgs, ct);
                if (resolved.LoadedFileNames.Count == 0 && !string.IsNullOrWhiteSpace(resolved.ErrorMessage))
                {
                    SlidesAiStatusText.Text = resolved.ErrorMessage;
                    return;
                }
                effectivePrompt = resolved.EnrichedPrompt;
                loadedSummary = $"Loaded {string.Join(", ", resolved.LoadedFileNames)} · ";
            }

            var context = FolioAiWorkbookAndDeckService.BuildDeckContextSummary(deck, _activeSlideIndex);
            var userMsg = $"{effectivePrompt}\n\n[Current Presentation State]\n{context}";
            var sysPrompt = FolioAiWorkbookAndDeckService.BuildSlidesAiSystemPrompt(mode);
            SlidesAiStatusText.Text = $"Building via {active.Name} · {active.Model}…";

            var res = await _aiChatService.StreamWithAutoFailoverAsync(
                cfg,
                active,
                [new AiChatMessage("system", sysPrompt), new AiChatMessage("user", userMsg)],
                _ => { },
                (nextProv, nextModel, _) => DispatcherQueue.TryEnqueue(() =>
                {
                    if (!_closing) SlidesAiStatusText.Text = $"Auto-switching to {nextProv.Name} · {nextModel}…";
                }),
                ct,
                timeout: TimeSpan.FromSeconds(75),
                minResponseChars: mode == "notes" ? 40 : 220,
                autoContinueOnLength: mode == "deck");

            var badge = res.Switched
                ? $"Auto-switched → {res.UsedProvider.Name} · {res.UsedModel}"
                : $"{res.UsedProvider.Name} · {res.UsedModel}";

            PushSlidesUndo();
            if (mode == "notes")
            {
                deck.Slides[_activeSlideIndex].Notes = DocxWriter.CleanMarkdownText(res.Text);
                _slidesDirty = true;
                RefreshSlidesFilmstrip();
                RenderActiveSlide(syncInputs: true);
                SlidesAiUndoBtn.Visibility = Visibility.Visible;
                SlidesAiStatusText.Text = $"Done ({badge}) · {loadedSummary}Updated speaker notes on Slide {_activeSlideIndex + 1}";
            }
            else if (mode == "slide")
            {
                var parsed = FolioAiWorkbookAndDeckService.ParseAiSlidesDeck(res.Text, deck.Theme);
                deck.Slides[_activeSlideIndex] = parsed[0];
                _slidesDirty = true;
                RefreshSlidesFilmstrip();
                RenderActiveSlide(syncInputs: true);
                SlidesAiUndoBtn.Visibility = Visibility.Visible;
                SlidesAiStatusText.Text = $"Done ({badge}) · {loadedSummary}Updated Slide {_activeSlideIndex + 1}";
            }
            else
            {
                var parsed = FolioAiWorkbookAndDeckService.ParseAiSlidesDeck(res.Text, deck.Theme);
                deck.Slides.Clear();
                deck.Slides.AddRange(parsed);
                _activeSlideIndex = 0;
                _slidesDirty = true;
                RefreshSlidesFilmstrip();
                RenderActiveSlide(syncInputs: true);
                var noteCount = deck.Slides.Count(s => !string.IsNullOrWhiteSpace(s.Notes));
                SlidesAiUndoBtn.Visibility = Visibility.Visible;
                SlidesAiStatusText.Text = $"Done ({badge}) · {loadedSummary}slides={deck.Slides.Count};notes={noteCount}";
                ShowMakawToast($"Built {deck.Slides.Count}-slide deck with speaker notes");
            }
        }
        catch (OperationCanceledException)
        {
            SlidesAiStatusText.Text = "Slides AI generation stopped.";
        }
        catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or IOException or ReaderException)
        {
            SlidesAiStatusText.Text = $"Slides AI failed: {ex.Message}";
        }
        finally
        {
            _slidesAiStreaming = false;
            SlidesAiStopBtn.Visibility = Visibility.Collapsed;
            RefreshCommands();
        }
    }

    // ---------- LaTeX Inline AI ----------

    private void OpenLatexAiInlineBar()
    {
        if (_activeDocTool != ActiveDocTool.LatexStudio) return;
        var activeProv = ActiveAiProvider();
        LatexAiStatusText.Text = activeProv is not null
            ? $"Active AI: {activeProv.Name} · {activeProv.Model} (auto-switch {(EnsureAiConfig().AutoSwitch ? "ON" : "OFF")})"
            : "Configure an AI provider in Makaw AI (Ctrl+Alt+A → Providers…).";
        LatexAiInlineBar.Visibility = Visibility.Visible;
        LatexAiPromptBox.Focus(FocusState.Programmatic);
        RefreshCommands();
    }

    private void CloseLatexAiInlineBar()
    {
        if (_latexAiStreaming) _latexAiCts?.Cancel();
        LatexAiInlineBar.Visibility = Visibility.Collapsed;
        RefreshCommands();
    }

    private void UndoLatexAiInline()
    {
        if (_activeDocTool != ActiveDocTool.LatexStudio || _latexAiPreSnapshot is null) return;
        _latexUndo.Push(LatexEditor.Text ?? "");
        _latexAssigning = true;
        LatexEditor.Text = _latexAiPreSnapshot;
        _latexAssigning = false;
        _latexUndoSnapshot = _latexAiPreSnapshot;
        _latexAiPreSnapshot = null;
        LatexAiUndoBtn.Visibility = Visibility.Collapsed;
        RenderLatexPreview();
        LatexAiStatusText.Text = "Reverted LaTeX source to state before AI generation.";
        RefreshCommands();
    }

    private async Task RunLatexAiInlineAsync()
    {
        if (_activeDocTool != ActiveDocTool.LatexStudio || _latexAiStreaming) return;
        var cfg = EnsureAiConfig();
        if (cfg.Active is not { } active)
        {
            LatexAiStatusText.Text = "No AI provider configured — open Makaw AI → Providers… first.";
            return;
        }

        var rawPrompt = (LatexAiPromptBox.Text ?? "").Trim();
        var modeIdx = Math.Clamp(LatexAiModeCombo.SelectedIndex, 0, 2);
        var mode = modeIdx switch { 1 => "section", 2 => "fix", _ => "full" };
        if (rawPrompt.Length == 0)
        {
            rawPrompt = mode switch
            {
                "fix" => "Fix syntax issues, missing packages, and polish the LaTeX formatting.",
                "section" => "Add a rigorous proof section with align equations and a theorem block.",
                _ => "Typeset a complete LaTeX paper with \\maketitle, equations, proofs, and a booktabs table.",
            };
        }

        _latexAiCts?.Dispose();
        _latexAiCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var ct = _latexAiCts.Token;

        _latexAiStreaming = true;
        _latexAiPreSnapshot = LatexEditor.Text ?? "";
        LatexAiStopBtn.Visibility = Visibility.Visible;
        LatexAiUndoBtn.Visibility = Visibility.Collapsed;
        RefreshCommands();

        var loadedSummary = "";
        try
        {
            var effectivePrompt = rawPrompt;
            if (DocumentAiSourceLoader.ContainsCandidateFilePath(rawPrompt))
            {
                LatexAiStatusText.Text = "Loading attached problem set…";
                var imgs = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
                var resolved = await DocumentAiSourceLoader.ResolvePromptWithFilesAsync(rawPrompt, imgs, ct);
                if (resolved.LoadedFileNames.Count == 0 && !string.IsNullOrWhiteSpace(resolved.ErrorMessage))
                {
                    LatexAiStatusText.Text = resolved.ErrorMessage;
                    return;
                }
                effectivePrompt = resolved.EnrichedPrompt;
                loadedSummary = $"Loaded {string.Join(", ", resolved.LoadedFileNames)} · ";
            }

            var curTex = LatexEditor.Text ?? "";
            var userMsg = string.IsNullOrWhiteSpace(curTex)
                ? effectivePrompt
                : $"{effectivePrompt}\n\n[Current LaTeX Source]\n{curTex}";
            var sysPrompt = FolioAiWorkbookAndDeckService.BuildLatexAiSystemPrompt(mode);
            LatexAiStatusText.Text = $"Typesetting via {active.Name} · {active.Model}…";

            var res = await _aiChatService.StreamWithAutoFailoverAsync(
                cfg,
                active,
                [new AiChatMessage("system", sysPrompt), new AiChatMessage("user", userMsg)],
                _ => { },
                (nextProv, nextModel, _) => DispatcherQueue.TryEnqueue(() =>
                {
                    if (!_closing) LatexAiStatusText.Text = $"Auto-switching to {nextProv.Name} · {nextModel}…";
                }),
                ct,
                timeout: TimeSpan.FromSeconds(75),
                minResponseChars: mode == "section" ? 80 : 220,
                autoContinueOnLength: mode == "full");

            var badge = res.Switched
                ? $"Auto-switched → {res.UsedProvider.Name} · {res.UsedModel}"
                : $"{res.UsedProvider.Name} · {res.UsedModel}";

            var extracted = FolioAiWorkbookAndDeckService.ExtractCleanLatexSource(res.Text);
            _latexUndo.Push(_latexAiPreSnapshot);
            string nextSource;
            if (mode == "section" && !extracted.Contains(@"\documentclass", StringComparison.Ordinal))
            {
                var endDoc = curTex.LastIndexOf(@"\end{document}", StringComparison.Ordinal);
                nextSource = endDoc >= 0
                    ? $"{curTex[..endDoc].TrimEnd()}\n\n{extracted}\n{curTex[endDoc..]}"
                    : $"{curTex.TrimEnd()}\n\n{extracted}";
            }
            else
            {
                nextSource = extracted;
            }

            _latexAssigning = true;
            LatexEditor.Text = nextSource;
            _latexAssigning = false;
            _latexUndoSnapshot = nextSource;
            RenderLatexPreview();
            LatexAiUndoBtn.Visibility = Visibility.Visible;
            var lineCount = nextSource.Split('\n').Length;
            LatexAiStatusText.Text = $"Done ({badge}) · {loadedSummary}lines={lineCount}";
            ShowMakawToast($"Typeset {lineCount} lines of LaTeX");
        }
        catch (OperationCanceledException)
        {
            LatexAiStatusText.Text = "LaTeX AI generation stopped.";
        }
        catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or IOException or ReaderException)
        {
            LatexAiStatusText.Text = $"LaTeX AI failed: {ex.Message}";
        }
        finally
        {
            _latexAiStreaming = false;
            LatexAiStopBtn.Visibility = Visibility.Collapsed;
            RefreshCommands();
        }
    }

    // ---------- Anvil IDE Inline AI ----------

    private void OnStudioAiPromptKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter &&
            InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down))
        {
            args.Handled = true;
            _ = RunStudioAiInlineAsync();
        }
        else if (args.Key == VirtualKey.Escape)
        {
            args.Handled = true;
            CloseStudioAiInlineBar();
        }
    }

    private void OpenStudioAiInlineBar()
    {
        if (!InStudio) return;
        var activeProv = ActiveAiProvider();
        StudioAiStatusText.Text = activeProv is not null
            ? $"Active AI: {activeProv.Name} · {activeProv.Model} (auto-switch {(EnsureAiConfig().AutoSwitch ? "ON" : "OFF")})"
            : "Configure an AI provider in Makaw AI (Ctrl+Alt+A → Providers…).";
        StudioAiInlineBar.Visibility = Visibility.Visible;
        StudioAiPromptBox.Focus(FocusState.Programmatic);
        RefreshCommands();
    }

    private void CloseStudioAiInlineBar()
    {
        if (_studioAiStreaming) _studioAiCts?.Cancel();
        StudioAiInlineBar.Visibility = Visibility.Collapsed;
        RefreshCommands();
    }

    private void UndoStudioAiInline()
    {
        if (!InStudio || _studio.Document is not { } doc || _studioAiPreSnapshot is null ||
            !string.Equals(doc.Path, _studioAiPrePath, StringComparison.OrdinalIgnoreCase))
            return;
        ApplyEditedTextToActiveStudioBuffer(doc, _studioAiPreSnapshot);
        _studioAiPreSnapshot = null;
        _studioAiPrePath = null;
        StudioAiUndoBtn.Visibility = Visibility.Collapsed;
        StudioAiStatusText.Text = $"Reverted {Path.GetFileName(doc.Path)} to state before AI edit.";
        RefreshCommands();
    }

    private async Task RunStudioAiInlineAsync()
    {
        if (!InStudio || _studioAiStreaming) return;
        var cfg = EnsureAiConfig();
        if (cfg.Active is not { } active)
        {
            StudioAiStatusText.Text = "No AI provider configured — open Makaw AI → Providers… first.";
            return;
        }

        var rawPrompt = (StudioAiPromptBox.Text ?? "").Trim();
        var modeIdx = Math.Clamp(StudioAiModeCombo.SelectedIndex, 0, 3);
        var mode = modeIdx switch { 1 => "tests", 2 => "script", 3 => "explain", _ => "refactor" };
        if (rawPrompt.Length == 0)
        {
            rawPrompt = mode switch
            {
                "tests" => "Write a comprehensive unit test suite covering normal paths and all edge cases.",
                "script" => "Write a clean, defensive, production-ready script fulfilling the specification.",
                "explain" => "Explain the code, any bugs or merge conflicts, and exact next terminal commands.",
                _ => "Fix all logical defects, edge cases, and validation issues in this file.",
            };
        }

        _studioAiCts?.Dispose();
        _studioAiCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var ct = _studioAiCts.Token;

        var activeDoc = _studio.Document;
        var preDraft = activeDoc is not null ? _studio.Draft : null;
        _studioAiStreaming = true;
        StudioAiStopBtn.Visibility = Visibility.Visible;
        StudioAiUndoBtn.Visibility = Visibility.Collapsed;
        RefreshCommands();

        var loadedSummary = "";
        try
        {
            var effectivePrompt = rawPrompt;
            if (DocumentAiSourceLoader.ContainsCandidateFilePath(rawPrompt))
            {
                StudioAiStatusText.Text = "Loading attached specification / file…";
                var imgs = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
                var resolved = await DocumentAiSourceLoader.ResolvePromptWithFilesAsync(rawPrompt, imgs, ct);
                if (resolved.LoadedFileNames.Count == 0 && !string.IsNullOrWhiteSpace(resolved.ErrorMessage))
                {
                    StudioAiStatusText.Text = resolved.ErrorMessage;
                    return;
                }
                effectivePrompt = resolved.EnrichedPrompt;
                loadedSummary = $"Loaded {string.Join(", ", resolved.LoadedFileNames)} · ";
            }

            var targetName = activeDoc is not null ? Path.GetFileName(activeDoc.Path) : "";
            var targetExt = activeDoc is not null ? Path.GetExtension(activeDoc.Path).ToLowerInvariant() : "";
            var isPythonTarget = targetExt == ".py" || effectivePrompt.Contains("python", StringComparison.OrdinalIgnoreCase);
            var isBashTarget = targetExt == ".sh" || effectivePrompt.Contains(".sh", StringComparison.OrdinalIgnoreCase) || effectivePrompt.Contains("bash", StringComparison.OrdinalIgnoreCase);

            var sysPrompt = mode switch
            {
                "tests" =>
                    "You are Makaw Anvil AI, a senior software engineer writing unit tests. " +
                    "Output ONLY ONE clean fenced code block containing the complete, immediately runnable test file (no prose before or after). " +
                    (isPythonTarget
                        ? "IMPORTANT for Python: write tests using Python standard library `unittest` (`import unittest`, `class Test...(unittest.TestCase):`, `def test_...`) PLUS `if __name__ == '__main__': unittest.main()` so BOTH `python -m unittest -v` and `pytest -v` execute every test cleanly without external dependencies. Import the module under test cleanly and include at least 6 distinct `test_*` methods covering normal behavior and every edge case."
                        : "Ensure all tests use standard assertions and run cleanly with zero missing dependencies."),
                "script" or "refactor" =>
                    "You are Makaw Anvil AI, a senior software and systems engineer inside Makaw Anvil IDE. " +
                    "Output ONLY ONE clean fenced code block containing the complete fixed or implemented source file with zero placeholders or omissions. " +
                    (isBashTarget
                        ? "If writing a Bash script: start line 1 with `#!/usr/bin/env bash` followed by `set -euo pipefail`, validate arguments/paths cleanly (printing usage to stderr and exiting with code 1), quote variables properly (e.g. `\"$1\"`), and handle all specified pipelines/archives."
                        : "Preserve function signatures and module exports, fix all defects and boundary validations cleanly, and ensure valid syntax."),
                _ =>
                    "You are Makaw Anvil AI, a senior debugging, Git, and CLI systems mentor. Give concise, accurate root-cause analysis and exact commands or code fixes.",
            };

            var userSb = new StringBuilder();
            userSb.AppendLine(effectivePrompt);
            if (activeDoc is not null)
            {
                var lang = StudioCodeLanguage.Resolve(activeDoc.Path).MonacoId;
                var body = (preDraft ?? "").Length > 24_000 ? preDraft![..24_000] : (preDraft ?? "");
                userSb.AppendLine().AppendLine($"[Active File in Anvil: {targetName} ({lang})]")
                      .AppendLine($"```{lang}").AppendLine(body).AppendLine("```");
            }
            if (_terminalVisible && !string.IsNullOrWhiteSpace(_latestTerminalOutput))
            {
                var termTail = _latestTerminalOutput.Length > 2500 ? _latestTerminalOutput[^2500..] : _latestTerminalOutput;
                userSb.AppendLine().AppendLine("[Recent Terminal Output]").AppendLine(termTail);
            }

            StudioAiStatusText.Text = $"Generating via {active.Name} · {active.Model}…";
            var res = await _aiChatService.StreamWithAutoFailoverAsync(
                cfg,
                active,
                [new AiChatMessage("system", sysPrompt), new AiChatMessage("user", userSb.ToString())],
                _ => { },
                (nextProv, nextModel, _) => DispatcherQueue.TryEnqueue(() =>
                {
                    if (!_closing) StudioAiStatusText.Text = $"Auto-switching to {nextProv.Name} · {nextModel}…";
                }),
                ct,
                timeout: TimeSpan.FromSeconds(75),
                minResponseChars: mode == "explain" ? 20 : 40,
                autoContinueOnLength: mode is "refactor" or "script" or "tests");

            var badge = res.Switched
                ? $"Auto-switched → {res.UsedProvider.Name} · {res.UsedModel}"
                : $"{res.UsedProvider.Name} · {res.UsedModel}";

            if (mode == "explain")
            {
                AppendExternalQaPairToAiChat(rawPrompt, res.Text);
                var linesExplain = (res.Text ?? "").Replace("\r\n", "\n").Split('\n');
                var firstLine = linesExplain.FirstOrDefault(l => !string.IsNullOrWhiteSpace(l))?.Trim() ?? "Analysis complete.";
                if (firstLine.Length > 120) firstLine = firstLine[..120] + "…";
                StudioAiStatusText.Text = $"{badge} · {firstLine}";
                ShowMakawToast("Explanation added to Makaw AI Studio");
                return;
            }

            var (blockExt, _, extractedCode) = ExtractStudioCodeBlock(res.Text, targetExt);
            var cleanCode = NormalizeStudioCodeEndings(extractedCode, blockExt, targetExt);

            if (mode == "tests")
            {
                var testPath = ResolveStudioTestFilePath(activeDoc, rawPrompt, blockExt);
                await WriteStudioUtf8NoBomAsync(testPath, cleanCode, ct);
                if (_studio.Folder is { } curFolder &&
                    string.Equals(Path.GetDirectoryName(testPath), curFolder.Path, StringComparison.OrdinalIgnoreCase))
                {
                    ReadStudioFolder(curFolder.Path, testPath);
                }
                OpenStudioFile(testPath, reload: true);
                var lines = cleanCode.Split('\n').Length;
                StudioAiStatusText.Text = $"Generated {Path.GetFileName(testPath)} ({lines} lines · {badge})";
                ShowMakawToast($"Created {Path.GetFileName(testPath)}");
                return;
            }

            if (activeDoc is not null && preDraft is not null)
            {
                var finalCode = NormalizeStudioCodeEndings(cleanCode, targetExt, targetExt);
                _studioAiPreSnapshot = preDraft;
                _studioAiPrePath = activeDoc.Path;
                ApplyEditedTextToActiveStudioBuffer(activeDoc, finalCode);
                StudioAiUndoBtn.Visibility = Visibility.Visible;
                var lines = finalCode.Split('\n').Length;
                StudioAiStatusText.Text = $"Applied to {Path.GetFileName(activeDoc.Path)} ({lines} lines · {loadedSummary}{badge})";
                ShowMakawToast($"Updated {Path.GetFileName(activeDoc.Path)} — Save with Ctrl+S");
            }
            else
            {
                var targetDir = _studio.Project?.Root ?? Path.Combine(
                    string.IsNullOrEmpty(_profilePath) ? Path.GetTempPath() : _profilePath,
                    "anvil-ai-scratch");
                Directory.CreateDirectory(targetDir);
                var newPath = ResolveScratchScriptPath(targetDir, rawPrompt, blockExt);
                var finalCode = NormalizeStudioCodeEndings(cleanCode, Path.GetExtension(newPath), blockExt);
                await WriteStudioUtf8NoBomAsync(newPath, finalCode, ct);
                await OpenStandaloneStudioFileAsync(newPath);
                var lines = finalCode.Split('\n').Length;
                StudioAiStatusText.Text = $"Created {Path.GetFileName(newPath)} ({lines} lines · {loadedSummary}{badge})";
                ShowMakawToast($"Opened {Path.GetFileName(newPath)} in Anvil IDE");
            }
        }
        catch (OperationCanceledException)
        {
            StudioAiStatusText.Text = "Anvil AI generation stopped.";
        }
        catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or IOException or ReaderException or StudioException)
        {
            StudioAiStatusText.Text = $"Anvil AI failed: {ex.Message}";
        }
        finally
        {
            _studioAiStreaming = false;
            StudioAiStopBtn.Visibility = Visibility.Collapsed;
            RefreshCommands();
        }
    }

    private static (string Extension, string Label, string Content) ExtractStudioCodeBlock(string aiOutput, string preferredExt)
    {
        var matches = Regex.Matches(aiOutput ?? "", @"```([A-Za-z0-9_+#.-]*)[ \t]*\r?\n([\s\S]*?)```");
        if (matches.Count == 0)
            return AiMultiFormatExporter.DetectPrimaryCodeBlock(aiOutput ?? "");

        var best = matches[0];
        var bestScore = -1;
        foreach (Match m in matches)
        {
            var lang = m.Groups[1].Value.Trim().ToLowerInvariant();
            var ext = AiMultiFormatExporter.DetectPrimaryCodeBlock($"```{lang}\nx\n```").Extension;
            var body = m.Groups[2].Value.TrimEnd();
            var score = body.Length + (!string.IsNullOrEmpty(preferredExt) && string.Equals(ext, preferredExt, StringComparison.OrdinalIgnoreCase) ? 10_000 : 0);
            if (score > bestScore)
            {
                bestScore = score;
                best = m;
            }
        }
        var chosenLang = best.Groups[1].Value.Trim();
        var chosenBody = best.Groups[2].Value.TrimEnd() + "\n";
        var detected = AiMultiFormatExporter.DetectPrimaryCodeBlock($"```{chosenLang}\n{chosenBody}```");
        return (detected.Extension, detected.Label, chosenBody);
    }

    private static string NormalizeStudioCodeEndings(string code, string extA, string extB)
    {
        var normalized = (code ?? "").Replace("\r\n", "\n").TrimEnd() + "\n";
        var isShell = string.Equals(extA, ".sh", StringComparison.OrdinalIgnoreCase) ||
                      string.Equals(extB, ".sh", StringComparison.OrdinalIgnoreCase) ||
                      normalized.StartsWith("#!/", StringComparison.Ordinal);
        return isShell ? normalized : normalized;
    }

    private string ResolveStudioTestFilePath(StudioDocument? activeDoc, string prompt, string blockExt)
    {
        var dir = activeDoc is not null
            ? Path.GetDirectoryName(activeDoc.Path)!
            : (_studio.Project?.Root ?? Path.Combine(
                string.IsNullOrEmpty(_profilePath) ? Path.GetTempPath() : _profilePath,
                "anvil-ai-scratch"));
        Directory.CreateDirectory(dir);

        if (prompt.Contains("run_tests.sh", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(blockExt, ".sh", StringComparison.OrdinalIgnoreCase))
            return Path.Combine(dir, "run_tests.sh");

        if (activeDoc is null)
            return Path.Combine(dir, blockExt == ".js" ? "app.test.js" : "test_solution.py");

        var name = Path.GetFileNameWithoutExtension(activeDoc.Path);
        var ext = Path.GetExtension(activeDoc.Path).ToLowerInvariant();
        if (name.StartsWith("test_", StringComparison.OrdinalIgnoreCase) ||
            name.EndsWith("_test", StringComparison.OrdinalIgnoreCase) ||
            name.EndsWith(".test", StringComparison.OrdinalIgnoreCase) ||
            name.EndsWith(".spec", StringComparison.OrdinalIgnoreCase))
        {
            return activeDoc.Path;
        }
        return ext switch
        {
            ".py" => Path.Combine(dir, $"test_{name}.py"),
            ".js" => Path.Combine(dir, $"{name}.test.js"),
            ".ts" => Path.Combine(dir, $"{name}.test.ts"),
            ".sh" => Path.Combine(dir, "run_tests.sh"),
            _ => Path.Combine(dir, $"test_{name}{(string.IsNullOrEmpty(blockExt) ? ext : blockExt)}"),
        };
    }

    private static string ResolveScratchScriptPath(string dir, string prompt, string fallbackExt)
    {
        var nameMatch = Regex.Match(prompt ?? "", @"\b([A-Za-z0-9_.-]+\.(py|sh|js|ts|cs|ps1|go))\b", RegexOptions.IgnoreCase);
        if (nameMatch.Success)
            return Path.Combine(dir, nameMatch.Groups[1].Value);
        var ext = string.IsNullOrEmpty(fallbackExt) || fallbackExt == ".txt" ? ".py" : fallbackExt;
        return Path.Combine(dir, $"ai_script_{DateTime.Now:yyyyMMdd_HHmmss}{ext}");
    }

    private static Task WriteStudioUtf8NoBomAsync(string path, string content, CancellationToken ct)
    {
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        // Normalize shell scripts to Unix LF so Git Bash never fails with '\r: command not found'.
        var final = path.EndsWith(".sh", StringComparison.OrdinalIgnoreCase)
            ? content.Replace("\r\n", "\n")
            : content;
        return File.WriteAllTextAsync(path, final, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false), ct);
    }
}
