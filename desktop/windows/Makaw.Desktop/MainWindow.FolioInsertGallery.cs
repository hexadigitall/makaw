using System.Runtime.InteropServices;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Makaw.Desktop;

/// <summary>
/// Categorized Insert Elements gallery and specialized data/diagram inserters for
/// Docs Pro, Sheets, Slides, and LaTeX Workbench.
/// </summary>
public sealed partial class MainWindow
{
    private Control[] RegisterFolioInsertGalleryCommands()
    {
        if (!_unified) return [];

        // Docs Pro Insert Gallery + External File Importer
        Add("DocsInsertElements", () => _ = ShowFolioInsertElementsDialogAsync("docs"),
            () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocsInsertFromFile", () => _ = InsertTextFromExternalFileIntoDocsAsync(),
            () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);

        // Sheets Pivot, Sparklines & Interactive Elements
        Add("SheetInsertPivot", InsertPivotSummaryInSheets,
            () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetInsertSparkline", InsertSparklinesInSheets,
            () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetInsertElements", () => _ = ShowFolioInsertElementsDialogAsync("sheets"),
            () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode && !_modalDialogOpen);

        // Slides Visual Elements Gallery & Slide Numbering
        Add("SlidesInsertElements", () => _ = ShowFolioInsertElementsDialogAsync("slides"),
            () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && !_modalDialogOpen);
        Add("SlidesToggleSlideNumbers", ToggleSlidesNumbers,
            () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);

        // LaTeX Academic Environment Snippets
        Add("LatexSnipTable", () => InsertIntoLatexEditor("\n\\begin{table}[h]\n\\centering\n\\caption{Benchmark Summary}\n\\begin{tabular}{lcc}\n\\toprule\nMetric & Baseline & Result \\\\\n\\midrule\nThroughput & 1.0x & 2.4x \\\\\n\\bottomrule\n\\end{tabular}\n\\end{table}\n"),
            () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipFigure", () => InsertIntoLatexEditor("\n\\begin{figure}[h]\n\\centering\n\\fbox{Figure Placeholder}\n\\caption{System architecture diagram.}\n\\label{fig:arch}\n\\end{figure}\n"),
            () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipProof", () => InsertIntoLatexEditor("\n\\begin{proof}\nBy induction on $n \\geq 1$, the base case holds directly and the inductive step follows.\n\\end{proof}\n"),
            () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipCiteRef", () => InsertIntoLatexEditor("\\footnote{Verified explanatory note.} See Figure~\\ref{fig:arch} and \\cite{key2026}."),
            () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipTocBib", () => InsertIntoLatexEditor("\n\\tableofcontents\n\n\\begin{thebibliography}{9}\n\\bibitem{key2026} Author, A. (2026). \\textit{Foundations of Systems}. Academic Press.\n\\end{thebibliography}\n"),
            () => _activeDocTool == ActiveDocTool.LatexStudio);

        return
        [
            DocsInsertElementsButton, DocsInsertFromFileButton,
            SheetInsertPivotButton, SheetInsertSparklineButton, SheetsInsertElementsButton,
            SlidesInsertElementsButton, SlidesSlideNumbersButton,
            LatexSnipTableButton, LatexSnipFigureButton, LatexSnipProofButton, LatexSnipCiteRefButton, LatexSnipTocBibButton,
        ];
    }

    private async Task ShowFolioInsertElementsDialogAsync(string targetTool)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        var all = FolioInsertElementsService.GetTemplatesForTool(targetTool);
        if (all.Count == 0) return;

        var searchBox = new TextBox
        {
            PlaceholderText = "Filter elements (flowchart, chart, QR, barcode, shape, blank page, chip, pivot…)",
        };
        AutomationProperties.SetAutomationId(searchBox, "FolioInsertSearchBox");

        var list = new ListView
        {
            Height = 290,
            SelectionMode = ListViewSelectionMode.Single,
            DisplayMemberPath = "DisplayLabel",
        };
        AutomationProperties.SetAutomationId(list, "FolioInsertList");

        var paramBox = new TextBox
        {
            Header = "Custom text / URL / label (optional)",
            PlaceholderText = "e.g. https://makaw.hexadigitall.com or Q3 Revenue Breakdown",
        };
        AutomationProperties.SetAutomationId(paramBox, "FolioInsertParamBox");

        var descText = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
        };

        var filtered = new List<InsertElementChoiceItem>();
        void Refilter()
        {
            var q = (searchBox.Text ?? "").Trim();
            filtered = all
                .Where(t => q.Length == 0 ||
                            t.Title.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                            t.Category.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                            t.Description.Contains(q, StringComparison.OrdinalIgnoreCase))
                .Select(t => new InsertElementChoiceItem(t))
                .ToList();
            list.ItemsSource = filtered;
            if (filtered.Count > 0) list.SelectedIndex = 0;
        }
        searchBox.TextChanged += (_, _) => Refilter();
        list.SelectionChanged += (_, _) =>
        {
            if (list.SelectedItem is InsertElementChoiceItem sel)
                descText.Text = $"{sel.Template.Category} — {sel.Template.Description}";
        };
        Refilter();

        var panel = new StackPanel { Spacing = 8, MinWidth = 480 };
        panel.Children.Add(searchBox);
        panel.Children.Add(list);
        panel.Children.Add(paramBox);
        panel.Children.Add(descText);

        var title = targetTool switch
        {
            "sheets" => "Insert Interactive & Data Element (Sheets)",
            "slides" => "Insert Visual & Interactive Element (Slides)",
            _ => "Insert Visual, Structural & Interactive Element (Docs Pro)",
        };
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = title,
            Content = panel,
            PrimaryButtonText = "Insert",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dialog, "FolioInsertElementsDialog");

        _modalDialogOpen = true;
        try
        {
            if (await ShowFolioModalWithRetryAsync(dialog) != ContentDialogResult.Primary) return;
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { return; }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }

        if (list.SelectedItem is not InsertElementChoiceItem chosen) return;
        var paramVal = (paramBox.Text ?? "").Trim();
        var content = chosen.Template.BuildContent(paramVal);
        ApplyInsertedGalleryElement(targetTool, chosen.Template, content);
    }

    private sealed record InsertElementChoiceItem(InsertElementTemplate Template)
    {
        public string DisplayLabel => $"[{Template.Category}] {Template.Title}";
    }

    private async Task<ContentDialogResult> ShowFolioModalWithRetryAsync(ContentDialog dialog)
    {
        for (var i = 0; i < 6; i++)
        {
            try { return await dialog.ShowAsync(); }
            catch (COMException) when (i < 5) { await Task.Delay(120); }
        }
        return ContentDialogResult.None;
    }

    private void ApplyInsertedGalleryElement(string targetTool, InsertElementTemplate tpl, string content)
    {
        if (targetTool == "docs" && _activeDocTool == ActiveDocTool.DocsStudio)
        {
            var cur = DocsEditorBox.Text ?? "";
            var prefix = string.IsNullOrWhiteSpace(cur) || cur.EndsWith('\n') ? "" : "\n\n";
            DocsEditorBox.Text = cur + prefix + content + "\n";
            if (DocsProWebActive) SyncDocToDocsProWebView(force: true);
            RenderDocsStudioPreview();
            UpdateDocsStudioStats();
            SetStatus($"Inserted {tpl.Title}");
            ShowMakawToast($"Inserted {tpl.Title}");
            return;
        }

        if (targetTool == "sheets" && _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is { } wb)
        {
            PushSheetUndo();
            if (content.Contains("| --- |"))
            {
                var (sCnt, rows, _) = FolioAiWorkbookAndDeckService.ApplyAiOutputToWorkbook(wb, _activeSheetIndex, content, replaceWorkbook: false);
                if (sCnt == 0) wb.SetCell(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol, content);
                else SetStatus($"Inserted {tpl.Title} ({rows} row(s))");
            }
            else
            {
                wb.SetCell(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol, content);
            }
            _sheetDirty = true;
            RenderInteractiveSheet(_activeSheetIndex);
            SetStatus($"Inserted {tpl.Title}");
            ShowMakawToast($"Inserted {tpl.Title} into sheet");
            return;
        }

        if (targetTool == "slides" && _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is { Slides.Count: > 0 } deck)
        {
            PushSlidesUndo();
            var slide = deck.Slides[Math.Clamp(_activeSlideIndex, 0, deck.Slides.Count - 1)];
            if (tpl.Id == "slides-notes-template")
            {
                slide.Notes = string.IsNullOrWhiteSpace(slide.Notes)
                    ? content
                    : slide.Notes.TrimEnd() + "\n" + content;
            }
            else if (tpl.Id == "slides-two-col")
            {
                var idxRight = content.IndexOf("Right:", StringComparison.OrdinalIgnoreCase);
                if (idxRight >= 0)
                {
                    slide.Layout = SlideLayoutKind.TwoColumn;
                    slide.Body = content[..idxRight].Trim();
                    slide.RightColumn = content[(idxRight + "Right:".Length)..].Trim();
                }
            }
            else
            {
                slide.Body = string.IsNullOrWhiteSpace(slide.Body)
                    ? content
                    : slide.Body.TrimEnd() + "\n\n" + content;
            }
            if (slide.HasRichVisuals)
                SyncTextInputsToVisualElements(slide);
            _slidesDirty = true;
            RefreshSlidesFilmstrip();
            RenderActiveSlide(syncInputs: true);
            SetStatus($"Inserted {tpl.Title}");
            ShowMakawToast($"Inserted {tpl.Title} onto slide");
        }
    }

    private async Task InsertTextFromExternalFileIntoDocsAsync()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio || _modalDialogOpen) return;
        try
        {
            var picked = await DocumentPicker.PickAnyFileAsync(AppWindow.Id, _lifetime.Token);
            if (string.IsNullOrWhiteSpace(picked)) return;
            var imgs = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            var resolved = await DocumentAiSourceLoader.ResolvePromptWithFilesAsync($"\"{picked}\"", imgs, _lifetime.Token);
            var text = resolved.LoadedFileNames.Count > 0
                ? resolved.EnrichedPrompt
                : await File.ReadAllTextAsync(picked, _lifetime.Token);
            InsertIntoDocsEditor($"\n\n<!-- Inserted from {Path.GetFileName(picked)} -->\n{text.Trim()}\n");
            if (DocsProWebActive) SyncDocToDocsProWebView(force: true);
            ShowMakawToast($"Inserted text from {Path.GetFileName(picked)}");
            SetStatus($"Inserted text from {Path.GetFileName(picked)}");
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ReaderException)
        {
            ShowMakawToast($"Could not insert file: {ex.Message}");
        }
    }

    private void InsertPivotSummaryInSheets()
    {
        if (_activeDocTool != ActiveDocTool.SheetsStudio || _activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        PushSheetUndo();
        var pivotName = FolioInsertElementsService.BuildPivotSummarySheet(wb, _activeSheetIndex);
        _activeSheetIndex = wb.Sheets.Count - 1;
        _selectedSheetRow = 1;
        _selectedSheetCol = 1;
        _sheetDirty = true;
        RenderInteractiveSheet(_activeSheetIndex);
        SetStatus($"Created '{pivotName}' with live COUNTIF/SUMIF/AVERAGEIF formulas");
        ShowMakawToast($"Created '{pivotName}' sheet");
    }

    private void InsertSparklinesInSheets()
    {
        if (_activeDocTool != ActiveDocTool.SheetsStudio || _activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        PushSheetUndo();
        var sheet = wb.Sheets[_activeSheetIndex];
        var updated = FolioInsertElementsService.InsertSparklinesAndBars(sheet);
        _sheetDirty = true;
        RenderInteractiveSheet(_activeSheetIndex);
        SetStatus($"Added Sparklines & Chart Bars across {updated} row(s)");
        ShowMakawToast($"Added Sparklines & Visual Bars ({updated} row(s))");
    }

    private void ToggleSlidesNumbers()
    {
        if (_activeDocTool != ActiveDocTool.SlidesStudio || _activeDeck is null) return;
        _slidesShowSlideNumbers = !_slidesShowSlideNumbers;
        RenderActiveSlide(syncInputs: false);
        var state = _slidesShowSlideNumbers ? "shown" : "hidden";
        ShowMakawToast($"Slide numbers {state}");
        SetStatus($"Slide numbers {state} on footer");
    }
}
