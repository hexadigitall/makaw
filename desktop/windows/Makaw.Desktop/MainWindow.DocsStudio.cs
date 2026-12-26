using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;
using Windows.UI;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    public sealed record DocsOutlineRow(int Level, string DisplayLabel, int CharOffset);

    private readonly DocumentUndoStack<string> _docsUndo = new(120);
    private readonly Dictionary<string, byte[]> _docsEmbeddedImages = new(StringComparer.OrdinalIgnoreCase);
    private string? _docsStudioPath;
    private string _docsStudioSavedText = "";
    private string _docsUndoSnapshot = "";
    private bool _docsStudioAssigning;
    private bool _docsOutlineVisible;
    private double _docsPreviewZoom = 1.0;
    private string _docsStudioLayout = "Page"; // Page | Edit | Split | Preview
    private int _docsRenderGeneration;
    private int _docsUntitledSeq;
    private static string NormalizeCr(string? s) => (s ?? "").Replace("\r\n", "\n").Replace('\r', '\n');
    private bool DocsStudioDirty => _activeDocTool == ActiveDocTool.DocsStudio &&
                                    NormalizeCr(DocsEditorBox.Text) != NormalizeCr(_docsStudioSavedText);

    private Control[] RegisterDocsStudioCommands()
    {
        if (!_unified) return [];

        Add("DocsNewDoc", NewDocsStudioDocument, () => CanWork);
        Add("DocsNewBlankDoc", () => _ = NewBlankDocsStudioDocumentAsync(), () => CanWork);
        Add("DocsStudioModeEdit", () => SetDocsStudioLayout("Edit"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsStudioModeSplit", () => SetDocsStudioLayout("Split"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsStudioModePreview", () => SetDocsStudioLayout("Preview"), () => _activeDocTool == ActiveDocTool.DocsStudio);

        Add("DocsUndo", UndoDocsStudio, () => _activeDocTool == ActiveDocTool.DocsStudio && _docsUndo.CanUndo);
        Add("DocsRedo", RedoDocsStudio, () => _activeDocTool == ActiveDocTool.DocsStudio && _docsUndo.CanRedo);
        Add("DocsOutlineToggle", ToggleDocsOutline, () => _activeDocTool == ActiveDocTool.DocsStudio);

        Add("DocsFmtH1", () => PrefixDocsLine("# "), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtH2", () => PrefixDocsLine("## "), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtH3", () => PrefixDocsLine("### "), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtBold", () => WrapDocsSelection("**", "**", "bold text"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtItalic", () => WrapDocsSelection("*", "*", "italic text"), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtList", () => PrefixDocsLine("- "), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtCheck", () => PrefixDocsLine("- [ ] "), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtQuote", () => PrefixDocsLine("> "), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsFmtTable", () => InsertIntoDocsEditor("\n| Column 1 | Column 2 | Column 3 |\n| --- | --- | --- |\n| Value A | Value B | Value C |\n"),
            () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsInsertEquation", () => _ = ShowEquationComposerDialogAsync(EquationTarget.Docs),
            () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocsInsertSymbol", () => _ = ShowSymbolPickerDialogAsync(EquationTarget.Docs),
            () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);

        Add("DocsZoomOut", () => AdjustDocsZoom(-0.15), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsZoomIn", () => AdjustDocsZoom(0.15), () => _activeDocTool == ActiveDocTool.DocsStudio);

        Add("DocsSave", () => _ = SaveDocsStudioAsync(saveAs: false), () => _activeDocTool == ActiveDocTool.DocsStudio, VirtualKey.S);
        Add("DocsSaveAs", () => _ = SaveDocsStudioAsync(saveAs: true), () => _activeDocTool == ActiveDocTool.DocsStudio, VirtualKey.S, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        Add("DocsPrint", () => _ = PrintDocsStudioAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio, VirtualKey.P);
        Add("DocsTextCut", CutDocsEditorSelection, () => _activeDocTool == ActiveDocTool.DocsStudio && DocsEditorBox.SelectionLength > 0);
        Add("DocsTextCopy", CopyDocsEditorSelection, () => _activeDocTool == ActiveDocTool.DocsStudio && DocsEditorBox.SelectionLength > 0);
        Add("DocsTextPaste", () => _ = PasteDocsEditorAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsTextSelectAll", () => DocsEditorBox.SelectAll(), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsExportPdf", () => _ = ExportDocsStudioPdfAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsExportHtml", () => _ = ExportDocsStudioHtmlAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsExportOdt", () => _ = ExportDocsStudioOdtAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsExportRtf", () => _ = ExportDocsStudioRtfAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio);

        return
        [
            DocsNewBlankDocButton, DocsNewDocButton, DocsModeEditButton, DocsModeSplitButton, DocsModePreviewButton,
            DocsUndoButton, DocsRedoButton, DocsOutlineToggleButton,
            DocsFmtH1Button, DocsFmtH2Button, DocsFmtH3Button, DocsFmtBoldButton, DocsFmtItalicButton,
            DocsFmtListButton, DocsFmtCheckButton, DocsFmtQuoteButton, DocsFmtTableButton,
            DocsEquationButton, DocsSymbolButton, DocsFindButton, DocsZoomOutButton, DocsZoomInButton,
            DocsSaveButton, DocsSaveAsButton, DocsExportPdfButton, DocsExportHtmlButton
        ];
    }

    private enum EquationTarget { Docs, Latex, Slides }

    private void NewDocsStudioDocument()
    {
        DisplayDocsStudio(path: null, title: "Untitled.docx", markup: DocxWriter.StarterTemplate,
            statusNote: "Rich Document Studio · Outline, Undo/Redo, Equations, Symbols, DOCX & PDF export",
            initialLayout: new DocPageLayout());
        SetStatus("New document created (Untitled.docx)");
    }

    private async Task NewBlankDocsStudioDocumentAsync()
    {
        if (!await ConfirmDiscardOrSaveActiveDocumentAsync("creating a new document")) return;
        var nextTitle = NextUntitledDocTitle();
        DisplayDocsStudio(path: null, title: nextTitle, markup: "",
            statusNote: "Blank Document · Docs Pro Paginated Editor, Equations, Symbols, DOCX & PDF export",
            initialLayout: new DocPageLayout());
        if (DocsProWebActive) PostDocsProMessage(new { type = "focus" });
        ShowMakawToast($"New blank document ({nextTitle})");
        SetStatus($"New blank document created ({nextTitle})");
    }

    private string NextUntitledDocTitle()
    {
        if (_activeDocTool == ActiveDocTool.DocsStudio &&
            ReaderTitle.Text.StartsWith("Untitled", StringComparison.OrdinalIgnoreCase))
        {
            _docsUntitledSeq = Math.Max(2, _docsUntitledSeq + 1);
            return $"Untitled {_docsUntitledSeq}.docx";
        }
        _docsUntitledSeq = 1;
        return "Untitled.docx";
    }

    private void DisplayDocsStudio(string? path, string title, string markup, string statusNote,
        IDictionary<string, byte[]>? images = null, DocPageLayout? initialLayout = null)
    {
        UnloadCurrentDocumentResources(ActiveDocTool.DocsStudio);
        HideAllDocumentViewports();
        var (parsedLayout, cleanMarkup) = FolioRichCodec.ExtractLayoutAndBody(markup);
        _docsPageLayout = initialLayout ?? parsedLayout ?? new DocPageLayout();
        _activeDocTool = ActiveDocTool.DocsStudio;
        _activeExtraDocPath = path ?? "makaw-new://document.docx";
        _docsStudioPath = path;
        _docsStudioSavedText = cleanMarkup;
        ReloadDocsCitationsFromMarkup(cleanMarkup);
        _docsUndo.Clear();
        _docsUndoSnapshot = cleanMarkup;
        _docsAiPreStreamSnapshot = null;
        _docsAiPreStreamLayout = null;
        _docsAiPreStreamImages = null;
        if (DocsAiInlineUndoBtn is not null) DocsAiInlineUndoBtn.Visibility = Visibility.Collapsed;
        _docsProLastPostedMarkup = null;
        _docsEmbeddedImages.Clear();
        if (images is not null)
        {
            foreach (var kv in images) _docsEmbeddedImages[kv.Key] = kv.Value;
        }
        _showingDocsLibrary = false;

        DocsStudioBar.Visibility = Visibility.Visible;
        DocsStudioView.Visibility = Visibility.Visible;
        DocxMode.Visibility = Visibility.Visible;
        DocxMode.Text = statusNote;
        SelectDocsRibbonTab("Home", toggleCollapseIfSame: false);

        _docsStudioAssigning = true;
        DocsEditorBox.Text = cleanMarkup;
        _docsStudioAssigning = false;

        ReaderTitle.Text = title;
        SyncDocsRibbonPickers();
        UpdateDocsLayoutStatusLabel();
        ShowWorkspace(true);
        UpdateDocumentsViewMode();
        SetDocsStudioLayout(_docsStudioLayout);
        ApplyDocsOutlineVisibility();
        RenderDocsStudioPreview();
        UpdateDocsStudioStats();

        Title = $"{_shellTitle} — {title}";
        TitleBarContext.Text = "";
        DocsMiniToolbar.Visibility = Visibility.Collapsed;
        UpdateUnifiedStatusBar();
    }

    private void SetDocsStudioLayout(string mode)
    {
        if (mode == "Page" && _docsProFailed) mode = "Split";
        _docsStudioLayout = mode;
        DocsModePageButton.IsChecked = mode == "Page";
        DocsModeEditButton.IsChecked = mode == "Edit";
        DocsModeSplitButton.IsChecked = mode == "Split";
        DocsModePreviewButton.IsChecked = mode == "Preview";

        if (mode == "Page")
        {
            DocsProWebView.Visibility = Visibility.Visible;
            DocsProWebView.IsHitTestVisible = true;
            DocsEditorBox.Visibility = Visibility.Visible;
            DocsEditorBox.Opacity = 0;
            DocsEditorBox.IsHitTestVisible = false;
            DocsEditorBox.IsTabStop = false;
            DocsPreviewScroller.Visibility = Visibility.Collapsed;
            DocsEditorColumn.Width = new GridLength(1, GridUnitType.Star);
            DocsPreviewColumn.Width = new GridLength(0);
            DocsMiniToolbar.Visibility = Visibility.Collapsed;
            EnsureDocsProWeb();
            SyncDocToDocsProWebView(force: true);
        }
        else
        {
            DocsProWebView.Visibility = Visibility.Collapsed;
            DocsProWebView.IsHitTestVisible = false;
            DocsEditorBox.Opacity = 1;
            DocsEditorBox.IsHitTestVisible = true;
            DocsEditorBox.IsTabStop = true;
            DocsEditorBox.Visibility = mode == "Preview" ? Visibility.Collapsed : Visibility.Visible;
            DocsPreviewScroller.Visibility = mode == "Edit" ? Visibility.Collapsed : Visibility.Visible;
            DocsEditorColumn.Width = mode == "Preview" ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
            DocsPreviewColumn.Width = mode == "Edit" ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
            if (mode == "Preview") DocsMiniToolbar.Visibility = Visibility.Collapsed;
        }
        UpdateDocsProHelpText();
    }

    private void OnDocsEditorSelectionChanged(object sender, RoutedEventArgs e)
    {
        if (!_initialized || _docsStudioAssigning || _activeDocTool != ActiveDocTool.DocsStudio) return;
        var hasSelection = DocsEditorBox.SelectionLength > 0;
        DocsMiniToolbar.Visibility = hasSelection && _docsStudioLayout != "Preview"
            ? Visibility.Visible
            : Visibility.Collapsed;
    }

    private void ToggleDocsOutline()
    {
        _docsOutlineVisible = !_docsOutlineVisible;
        DocsOutlineToggleButton.IsChecked = _docsOutlineVisible;
        ApplyDocsOutlineVisibility();
    }

    private void ApplyDocsOutlineVisibility()
    {
        DocsOutlineBorder.Visibility = _docsOutlineVisible ? Visibility.Visible : Visibility.Collapsed;
        DocsOutlineCol.Width = _docsOutlineVisible ? new GridLength(200) : new GridLength(0);
    }

    private void AdjustDocsZoom(double delta)
    {
        _docsPreviewZoom = Math.Clamp(_docsPreviewZoom + delta, 0.75, 1.75);
        RenderDocsStudioPreview();
        if (_docsProReady) PostDocsProMessage(new { type = "setZoom", zoom = _docsPreviewZoom });
        UpdateDocsStudioStats();
        SetStatus($"Document preview zoom: {Math.Round(_docsPreviewZoom * 100)}%");
    }

    private void OnDocsEditorTextChanged(object sender, TextChangedEventArgs args)
    {
        if (_docsStudioAssigning || _activeDocTool != ActiveDocTool.DocsStudio) return;
        var cur = DocsEditorBox.Text ?? "";
        if (cur != _docsUndoSnapshot)
        {
            _docsUndo.Push(_docsUndoSnapshot);
            _docsUndoSnapshot = cur;
        }
        RenderDocsStudioPreview();
        if (!_docsProSyncingFromWeb && DocsProWebActive) SyncDocToDocsProWebView();
        UpdateDocsStudioStats();
        RefreshCommands();
    }

    private void UndoDocsStudio()
    {
        var cur = DocsEditorBox.Text ?? "";
        if (!_docsUndo.Undo(cur, out var prev)) return;
        _docsStudioAssigning = true;
        DocsEditorBox.Text = prev;
        _docsStudioAssigning = false;
        _docsUndoSnapshot = prev;
        RenderDocsStudioPreview();
        if (DocsProWebActive) SyncDocToDocsProWebView(force: true);
        UpdateDocsStudioStats();
        RefreshCommands();
        SetStatus("Undid document edit");
    }

    private void RedoDocsStudio()
    {
        var cur = DocsEditorBox.Text ?? "";
        if (!_docsUndo.Redo(cur, out var next)) return;
        _docsStudioAssigning = true;
        DocsEditorBox.Text = next;
        _docsStudioAssigning = false;
        _docsUndoSnapshot = next;
        RenderDocsStudioPreview();
        if (DocsProWebActive) SyncDocToDocsProWebView(force: true);
        UpdateDocsStudioStats();
        RefreshCommands();
        SetStatus("Redid document edit");
    }

    private void UpdateDocsStudioStats()
    {
        var text = DocsEditorBox.Text ?? "";
        var words = 0;
        var inWord = false;
        foreach (var ch in text)
        {
            if (char.IsWhiteSpace(ch)) { inWord = false; }
            else if (!inWord) { inWord = true; words++; }
        }
        var chars = text.Length;
        var paras = NormalizeCr(text).Split("\n\n", StringSplitOptions.RemoveEmptyEntries).Length;
        var readMin = Math.Max(1, (int)Math.Ceiling(words / 220.0));
        var state = DocsStudioDirty ? "Modified" : "Saved";
        DocsStatsLabel.Text = $"{words} words · {chars} chars · {paras} blocks · ~{readMin} min read · {Math.Round(_docsPreviewZoom * 100)}% · {state}";
        PageStatus.Text = DocsStudioDirty ? $"{words} words · ● Unsaved" : $"{words} words";
    }

    private void RenderDocsStudioPreview()
    {
        var text = DocsEditorBox.Text ?? "";
        DocsOutlineList.ItemsSource = DocxWriter.ExtractOutline(text)
            .Select(o => new DocsOutlineRow(o.Level, $"{new string(' ', (o.Level - 1) * 2)}{o.Title}", o.CharOffset))
            .ToArray();

        DocsPreviewPanel.Children.Clear();
        var gen = ++_docsRenderGeneration;
        var accentBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawAccentBrush"];
        var cardBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"];
        var borderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"];
        var secondaryBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"];
        var scale = _docsPreviewZoom;

        // Parse markdown lines directly for rich inline **bold**/*italic*/`code` + embedded ![alt](src) figures!
        var rawLines = NormalizeCr(text).Split('\n');
        var i = 0;
        var tableLines = new List<string[]>();

        void FlushTable()
        {
            if (tableLines.Count > 0)
            {
                DocsPreviewPanel.Children.Add(BuildPreviewTable(tableLines, cardBrush, borderBrush, scale));
                tableLines.Clear();
            }
        }

        while (i < rawLines.Length)
        {
            var line = rawLines[i].Trim();
            if (line.Length == 0) { FlushTable(); i++; continue; }

            if (line.StartsWith('|') && line.EndsWith('|'))
            {
                var cleaned = line.Trim('|').Replace("|", "").Replace("-", "").Replace(":", "").Trim();
                if (cleaned.Length > 0)
                {
                    tableLines.Add(line.Trim('|').Split('|').Select(c => LatexMathRenderer.RenderInlineTextWithMath(c.Trim())).ToArray());
                }
                i++;
                continue;
            }
            FlushTable();

            if (DocxWriter.TryParseMarkdownImage(line, out var imgAlt, out var imgSrc))
            {
                DocsPreviewPanel.Children.Add(BuildDocFigureControl(imgAlt, imgSrc, cardBrush, borderBrush, secondaryBrush, gen));
                i++;
                continue;
            }

            if (line.StartsWith("$$", StringComparison.Ordinal))
            {
                var eqSb = new System.Text.StringBuilder();
                if (line.Length > 4 && line.EndsWith("$$", StringComparison.Ordinal))
                {
                    eqSb.Append(line[2..^2].Trim());
                    i++;
                }
                else
                {
                    eqSb.Append(line[2..]).Append(' ');
                    i++;
                    while (i < rawLines.Length)
                    {
                        var cur = rawLines[i].Trim();
                        i++;
                        if (cur.EndsWith("$$", StringComparison.Ordinal)) { eqSb.Append(cur[..^2]); break; }
                        eqSb.Append(cur).Append(' ');
                    }
                }
                DocsPreviewPanel.Children.Add(new Border
                {
                    Background = cardBrush,
                    BorderBrush = accentBrush,
                    BorderThickness = new Thickness(2, 0, 0, 0),
                    CornerRadius = new CornerRadius(6),
                    Padding = new Thickness(16, 12, 16, 12),
                    Child = new TextBlock
                    {
                        Text = LatexMathRenderer.RenderMathToUnicode(eqSb.ToString()),
                        FontFamily = new FontFamily("Cambria Math, Georgia, Segoe UI"),
                        FontSize = 17 * scale,
                        HorizontalAlignment = HorizontalAlignment.Center,
                        TextWrapping = TextWrapping.Wrap,
                        IsTextSelectionEnabled = true,
                    },
                });
                continue;
            }

            if (line.StartsWith("# ", StringComparison.Ordinal))
            {
                var tb = new TextBlock { FontSize = 24 * scale, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, Margin = new Thickness(0, 8, 0, 2) };
                AppendFormattedMarkdownInlines(tb, line[2..], boldDefault: true);
                DocsPreviewPanel.Children.Add(tb);
            }
            else if (line.StartsWith("## ", StringComparison.Ordinal))
            {
                var tb = new TextBlock { FontSize = 18 * scale, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, Margin = new Thickness(0, 6, 0, 1) };
                AppendFormattedMarkdownInlines(tb, line[3..], boldDefault: true);
                DocsPreviewPanel.Children.Add(tb);
            }
            else if (line.StartsWith("### ", StringComparison.Ordinal))
            {
                var tb = new TextBlock { FontSize = 15 * scale, FontWeight = FontWeights.SemiBold, Foreground = secondaryBrush, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
                AppendFormattedMarkdownInlines(tb, line[4..], boldDefault: true);
                DocsPreviewPanel.Children.Add(tb);
            }
            else if (line.StartsWith("> ", StringComparison.Ordinal))
            {
                var tb = new TextBlock { FontSize = 14 * scale, FontStyle = Windows.UI.Text.FontStyle.Italic, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
                AppendFormattedMarkdownInlines(tb, line[2..]);
                DocsPreviewPanel.Children.Add(new Border
                {
                    Background = cardBrush,
                    BorderBrush = accentBrush,
                    BorderThickness = new Thickness(3, 0, 0, 0),
                    CornerRadius = new CornerRadius(4),
                    Padding = new Thickness(12, 8, 12, 8),
                    Child = tb,
                });
            }
            else if (line.StartsWith("- ", StringComparison.Ordinal) || line.StartsWith("* ", StringComparison.Ordinal))
            {
                if (line.StartsWith("- [x] ", StringComparison.OrdinalIgnoreCase) || line.StartsWith("- [ ] ", StringComparison.Ordinal))
                {
                    var isChecked = line.StartsWith("- [x] ", StringComparison.OrdinalIgnoreCase);
                    var body = line.Length >= 6 ? line[6..] : "";
                    var tb = new TextBlock { FontSize = 14.5 * scale, LineHeight = 23 * scale, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
                    AppendFormattedMarkdownInlines(tb, body);
                    var row = new Grid { Margin = new Thickness(12, 0, 0, 0), ColumnSpacing = 8 };
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    var icon = new FontIcon
                    {
                        Glyph = isChecked ? "\uE73A" : "\uE739",
                        FontSize = 13.5 * scale,
                        VerticalAlignment = VerticalAlignment.Top,
                        Margin = new Thickness(0, 4, 0, 0),
                        Foreground = isChecked ? accentBrush : secondaryBrush,
                    };
                    Grid.SetColumn(tb, 1);
                    row.Children.Add(icon);
                    row.Children.Add(tb);
                    DocsPreviewPanel.Children.Add(row);
                }
                else
                {
                    var body = line[2..];
                    var tb = new TextBlock { FontSize = 14.5 * scale, LineHeight = 23 * scale, Margin = new Thickness(12, 0, 0, 0), TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
                    tb.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = "•  " });
                    AppendFormattedMarkdownInlines(tb, body);
                    DocsPreviewPanel.Children.Add(tb);
                }
            }
            else
            {
                var tb = new TextBlock { FontSize = 14.5 * scale, LineHeight = 23 * scale, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
                AppendFormattedMarkdownInlines(tb, line);
                DocsPreviewPanel.Children.Add(tb);
            }
            i++;
        }
        FlushTable();
    }

    private Border BuildDocFigureControl(string alt, string src, Brush cardBrush, Brush borderBrush, Brush secondaryBrush, int generation)
    {
        var img = new Image
        {
            MaxHeight = 360 * _docsPreviewZoom,
            MaxWidth = 680 * _docsPreviewZoom,
            Stretch = Stretch.Uniform,
            HorizontalAlignment = HorizontalAlignment.Center,
        };
        if (src.StartsWith("makaw-img://", StringComparison.OrdinalIgnoreCase))
        {
            var key = src["makaw-img://".Length..];
            if (_docsEmbeddedImages.TryGetValue(key, out var bytes))
            {
                _ = LoadDocFigureBytesAsync(img, bytes, generation);
            }
        }
        else if (!string.IsNullOrEmpty(_docsStudioPath))
        {
            var candidate = Path.Combine(Path.GetDirectoryName(_docsStudioPath) ?? "", src);
            if (File.Exists(candidate)) img.Source = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(candidate));
        }

        var stack = new StackPanel { Spacing = 6 };
        stack.Children.Add(img);
        if (!string.IsNullOrWhiteSpace(alt))
        {
            stack.Children.Add(new TextBlock
            {
                Text = alt,
                FontSize = 12,
                Foreground = secondaryBrush,
                HorizontalAlignment = HorizontalAlignment.Center,
                TextWrapping = TextWrapping.Wrap,
            });
        }
        return new Border
        {
            Background = cardBrush,
            BorderBrush = borderBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(10),
            Child = stack,
        };
    }

    private async Task LoadDocFigureBytesAsync(Image target, byte[] bytes, int generation)
    {
        if (bytes.Length == 0 || generation != _docsRenderGeneration) return;
        try
        {
            using var ms = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            await ms.WriteAsync(bytes.AsBuffer());
            ms.Seek(0);
            if (generation != _docsRenderGeneration) return;
            var bmp = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage();
            await bmp.SetSourceAsync(ms);
            if (generation == _docsRenderGeneration) target.Source = bmp;
        }
        catch { }
    }

    private static void AppendFormattedMarkdownInlines(TextBlock tb, string raw, bool boldDefault = false)
    {
        var withMath = LatexMathRenderer.RenderInlineTextWithMath(raw);
        var parts = Regex.Split(withMath, @"(\*\*[^*]+\*\*|\*[^*]+\*|`[^`]+`)");
        var mono = new FontFamily("Cascadia Code, Consolas");
        foreach (var part in parts)
        {
            if (string.IsNullOrEmpty(part)) continue;
            if (part.StartsWith("**", StringComparison.Ordinal) && part.EndsWith("**", StringComparison.Ordinal) && part.Length > 4)
            {
                tb.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = part[2..^2], FontWeight = FontWeights.Bold });
            }
            else if (part.StartsWith('*') && part.EndsWith('*') && part.Length > 2)
            {
                tb.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run
                {
                    Text = part[1..^1],
                    FontStyle = Windows.UI.Text.FontStyle.Italic,
                    FontWeight = boldDefault ? FontWeights.Bold : FontWeights.Normal,
                });
            }
            else if (part.StartsWith('`') && part.EndsWith('`') && part.Length > 2)
            {
                tb.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = part[1..^1], FontFamily = mono });
            }
            else
            {
                tb.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run
                {
                    Text = part,
                    FontWeight = boldDefault ? FontWeights.Bold : FontWeights.Normal,
                });
            }
        }
    }

    private static Border BuildPreviewTable(List<string[]> rows, Brush cardBrush, Brush borderBrush, double scale)
    {
        var maxCols = Math.Max(1, rows.Max(r => r.Length));
        var grid = new Grid();
        for (var c = 0; c < maxCols; c++) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        for (var r = 0; r < rows.Count; r++)
        {
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            for (var c = 0; c < maxCols; c++)
            {
                var text = c < rows[r].Length ? rows[r][c] : "";
                var cell = new Border
                {
                    Background = r == 0 ? cardBrush : null,
                    BorderBrush = borderBrush,
                    BorderThickness = new Thickness(0, 0, c + 1 < maxCols ? 1 : 0, r + 1 < rows.Count ? 1 : 0),
                    Padding = new Thickness(10, 6, 10, 6),
                    Child = new TextBlock
                    {
                        Text = text,
                        FontWeight = r == 0 ? FontWeights.SemiBold : FontWeights.Normal,
                        FontSize = 13 * scale,
                        TextWrapping = TextWrapping.Wrap,
                        IsTextSelectionEnabled = true,
                    },
                };
                Grid.SetRow(cell, r);
                Grid.SetColumn(cell, c);
                grid.Children.Add(cell);
            }
        }
        return new Border
        {
            BorderBrush = borderBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(6),
            Child = grid,
        };
    }

    private void OnDocsOutlineItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is not DocsOutlineRow row) return;
        var text = DocsEditorBox.Text ?? "";
        var pos = Math.Clamp(row.CharOffset, 0, text.Length);
        if (_docsStudioLayout == "Preview") SetDocsStudioLayout("Split");
        DocsEditorBox.Focus(FocusState.Programmatic);
        DocsEditorBox.SelectionStart = pos;
        DocsEditorBox.SelectionLength = 0;
        var ratio = text.Length > 0 ? (double)pos / text.Length : 0;
        if (DocsPreviewScroller.ScrollableHeight > 0)
            DocsPreviewScroller.ChangeView(null, DocsPreviewScroller.ScrollableHeight * ratio, null, disableAnimation: false);
    }

    private void InsertIntoDocsEditor(string snippet)
    {
        if (DocsProWebActive && snippet.Contains("| --- |"))
        {
            PostDocsProMessage(new { type = "execFormat", cmd = "insertTable", value = new { rows = 3, cols = 3 } });
            return;
        }
        var text = DocsEditorBox.Text ?? "";
        var pos = Math.Clamp(DocsEditorBox.SelectionStart, 0, text.Length);
        var len = Math.Clamp(DocsEditorBox.SelectionLength, 0, text.Length - pos);
        DocsEditorBox.Text = string.Concat(text.AsSpan(0, pos), snippet, text.AsSpan(pos + len));
        DocsEditorBox.SelectionStart = pos + snippet.Length;
        DocsEditorBox.SelectionLength = 0;
        if (DocsProWebActive) SyncDocToDocsProWebView(force: true);
        else DocsEditorBox.Focus(FocusState.Programmatic);
    }

    private void CopyDocsEditorSelection()
    {
        if (DocsEditorBox.SelectionLength == 0) return;
        try
        {
            var pkg = new DataPackage();
            pkg.SetText(DocsEditorBox.SelectedText ?? "");
            Clipboard.SetContent(pkg);
        }
        catch { }
    }

    private void CutDocsEditorSelection()
    {
        if (DocsEditorBox.SelectionLength == 0) return;
        CopyDocsEditorSelection();
        var text = DocsEditorBox.Text ?? "";
        var pos = Math.Clamp(DocsEditorBox.SelectionStart, 0, text.Length);
        var len = Math.Clamp(DocsEditorBox.SelectionLength, 0, text.Length - pos);
        DocsEditorBox.Text = string.Concat(text.AsSpan(0, pos), text.AsSpan(pos + len));
        DocsEditorBox.SelectionStart = pos;
        DocsEditorBox.SelectionLength = 0;
        DocsEditorBox.Focus(FocusState.Programmatic);
    }

    private async Task PasteDocsEditorAsync()
    {
        try
        {
            var view = Clipboard.GetContent();
            if (!view.Contains(StandardDataFormats.Text)) return;
            var text = await view.GetTextAsync();
            if (string.IsNullOrEmpty(text)) return;
            if (DocsProWebActive)
            {
                PostDocsProMessage(new { type = "execFormat", cmd = "insertHTML", value = System.Net.WebUtility.HtmlEncode(text).Replace("\n", "<br>") });
                return;
            }
            InsertIntoDocsEditor(text);
        }
        catch { }
    }

    private async Task PrintDocsStudioAsync()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        if (DocsProWebActive && DocsProWebView.CoreWebView2 is { } core)
        {
            try { await core.PrintAsync(core.Environment.CreatePrintSettings()); return; }
            catch { /* fall through to PDF + shell print */ }
        }
        var tmpPdf = Path.Combine(Path.GetTempPath(), $"MakawPrint-{Guid.NewGuid():N}.pdf");
        if (await ExportDocsProPdfAsync(tmpPdf))
        {
            PrintFileViaShell(tmpPdf);
        }
    }

    internal void PrintFileViaShell(string path)
    {
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(path)
            {
                Verb = "print",
                UseShellExecute = true,
            });
        }
        catch
        {
            ShowMakawToast("Could not open the print dialog for the exported PDF.");
        }
    }

    private void PrefixDocsLine(string prefix)
    {
        if (DocsProWebActive)
        {
            if (prefix == "# ") { PostDocsProMessage(new { type = "execFormat", cmd = "formatBlock", value = "h1" }); return; }
            if (prefix == "## ") { PostDocsProMessage(new { type = "execFormat", cmd = "formatBlock", value = "h2" }); return; }
            if (prefix == "### ") { PostDocsProMessage(new { type = "execFormat", cmd = "formatBlock", value = "h3" }); return; }
            if (prefix == "- ") { PostDocsProMessage(new { type = "execFormat", cmd = "insertUnorderedList" }); return; }
            if (prefix == "> ") { PostDocsProMessage(new { type = "execFormat", cmd = "formatBlock", value = "blockquote" }); return; }
        }
        var text = DocsEditorBox.Text ?? "";
        var pos = Math.Clamp(DocsEditorBox.SelectionStart, 0, text.Length);
        var lineStart = text.LastIndexOf('\n', Math.Max(0, pos - 1)) + 1;
        DocsEditorBox.Text = string.Concat(text.AsSpan(0, lineStart), prefix, text.AsSpan(lineStart));
        DocsEditorBox.SelectionStart = pos + prefix.Length;
        if (!DocsProWebActive) DocsEditorBox.Focus(FocusState.Programmatic);
    }

    private void WrapDocsSelection(string before, string after, string placeholder)
    {
        if (DocsProWebActive)
        {
            if (before == "**" && after == "**") { PostDocsProMessage(new { type = "execFormat", cmd = "bold" }); return; }
            if (before == "*" && after == "*") { PostDocsProMessage(new { type = "execFormat", cmd = "italic" }); return; }
        }
        var text = DocsEditorBox.Text ?? "";
        var pos = Math.Clamp(DocsEditorBox.SelectionStart, 0, text.Length);
        var len = Math.Clamp(DocsEditorBox.SelectionLength, 0, text.Length - pos);
        var inner = len > 0 ? text.Substring(pos, len) : placeholder;
        var wrapped = $"{before}{inner}{after}";
        DocsEditorBox.Text = string.Concat(text.AsSpan(0, pos), wrapped, text.AsSpan(pos + len));
        DocsEditorBox.SelectionStart = pos + before.Length;
        DocsEditorBox.SelectionLength = inner.Length;
        if (!DocsProWebActive) DocsEditorBox.Focus(FocusState.Programmatic);
    }

    private async Task ShowEquationComposerDialogAsync(EquationTarget target, string? initialLatexOverride = null)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            // Detect existing equation around caret or matching clicked WebView2 formula
            (int Start, int Length, string Body)? existingEq = null;
            if (!string.IsNullOrWhiteSpace(initialLatexOverride) && target == EquationTarget.Docs)
            {
                var curDoc = NormalizeCr(DocsEditorBox.Text);
                foreach (Match m in Regex.Matches(curDoc, @"\$\$([\s\S]*?)\$\$|\$([^\$\r\n]+)\$"))
                {
                    var body = m.Groups[1].Success ? m.Groups[1].Value.Trim() : m.Groups[2].Value.Trim();
                    if (string.Equals(body, initialLatexOverride.Trim(), StringComparison.Ordinal))
                    {
                        existingEq = (m.Index, m.Length, body);
                        break;
                    }
                }
            }
            existingEq ??= target switch
            {
                EquationTarget.Docs => FindSurroundingEquation(DocsEditorBox.Text ?? "", DocsEditorBox.SelectionStart),
                EquationTarget.Latex => FindSurroundingEquation(LatexEditor.Text ?? "", LatexEditor.SelectionStart),
                _ => null,
            };

            var initialTex = existingEq?.Body ?? initialLatexOverride?.Trim() ?? @"\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}";
            var input = new TextBox
            {
                Header = existingEq is not null ? "Edit Existing LaTeX Equation" : "LaTeX Math Expression",
                PlaceholderText = @"e.g. \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}",
                Text = initialTex,
                FontFamily = new FontFamily("Cascadia Code, Consolas"),
            };
            AutomationProperties.SetAutomationId(input, "EquationComposerInput");

            var preview = new TextBlock
            {
                Text = LatexMathRenderer.RenderMathToUnicode(input.Text),
                FontFamily = new FontFamily("Cambria Math, Georgia, Segoe UI"),
                FontSize = 19,
                HorizontalAlignment = HorizontalAlignment.Center,
                TextWrapping = TextWrapping.Wrap,
            };
            AutomationProperties.SetAutomationId(preview, "EquationComposerPreview");

            input.TextChanged += (_, _) => preview.Text = LatexMathRenderer.RenderMathToUnicode(input.Text);

            var presetRows = new StackPanel { Spacing = 6 };
            var chips = new (string Label, string Expr)[]
            {
                ("Quadratic", @"\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}"),
                ("Integral", @"\int_{0}^{\infty} e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}"),
                ("Sum", @"\sum_{k=1}^{n} k = \frac{n(n+1)}{2}"),
                ("Euler", @"e^{i\pi} + 1 = 0"),
                ("Matrix 2×2", @"\begin{bmatrix} a & b \\ c & d \end{bmatrix}"),
                ("Limit", @"\lim_{x \to 0} \frac{\sin x}{x} = 1"),
                ("Binomial", @"\binom{n}{k} = \frac{n!}{k!(n-k)!}"),
                ("Partial ∂", @"\frac{\partial u}{\partial t} = \alpha \nabla^2 u"),
                ("Chemistry", @"\ce{H2SO4 + 2NaOH -> Na2SO4 + 2H2O}"),
                ("Cases f(x)", @"\begin{cases} x^2 & x \ge 0 \\ -x & x < 0 \end{cases}"),
                ("Normal PDF", @"f(x) = \frac{1}{\sigma\sqrt{2\pi}} e^{-\frac{1}{2}\left(\frac{x-\mu}{\sigma}\right)^2}"),
                ("Bayes' Rule", @"P(A \mid B) = \frac{P(B \mid A) P(A)}{P(B)}"),
            };
            for (var start = 0; start < chips.Length; start += 4)
            {
                var rowPanel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
                foreach (var (label, expr) in chips.Skip(start).Take(4))
                {
                    var btn = new Button { Content = label, Padding = new Thickness(8, 4, 8, 4) };
                    btn.Click += (_, _) => input.Text = expr;
                    rowPanel.Children.Add(btn);
                }
                presetRows.Children.Add(rowPanel);
            }

            var panel = new StackPanel { Spacing = 10, MinWidth = 480 };
            panel.Children.Add(presetRows);
            panel.Children.Add(input);
            panel.Children.Add(new Border
            {
                Background = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"],
                BorderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"],
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(14, 10, 14, 10),
                Child = preview,
            });

            var deleteRequested = false;
            ContentDialog? dialog = null;
            if (existingEq is not null)
            {
                var delBtn = new Button { Content = "Delete Equation", HorizontalAlignment = HorizontalAlignment.Left };
                delBtn.Click += (_, _) => { deleteRequested = true; dialog?.Hide(); };
                panel.Children.Add(delBtn);
            }

            dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = existingEq is not null ? "Edit Equation" : "Equation Composer",
                Content = panel,
                PrimaryButtonText = existingEq is not null ? "Update Display $$…$$" : "Insert Display $$…$$",
                SecondaryButtonText = target == EquationTarget.Slides ? "Insert Inline $…$" : (existingEq is not null ? "Update Inline $…$" : "Insert Inline $…$"),
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "EquationComposerDialog");

            var res = await dialog.ShowAsync();
            if (deleteRequested && existingEq is { } spanDel)
            {
                ReplaceTargetSpan(target, spanDel.Start, spanDel.Length, "");
                SetStatus("Removed equation");
                return;
            }

            var eq = input.Text.Trim();
            if (eq.Length == 0) return;

            if (res == ContentDialogResult.Primary || res == ContentDialogResult.Secondary)
            {
                var snippet = res == ContentDialogResult.Primary ? $"\n$$\n{eq}\n$$\n" : $"${eq}$";
                if (existingEq is { } span)
                {
                    ReplaceTargetSpan(target, span.Start, span.Length, res == ContentDialogResult.Primary ? $"$$\n{eq}\n$$" : $"${eq}$");
                    SetStatus("Updated equation");
                }
                else
                {
                    InsertIntoEquationTarget(target, snippet);
                }
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private void InsertIntoEquationTarget(EquationTarget target, string snippet)
    {
        if (target == EquationTarget.Docs) InsertIntoDocsEditor(snippet);
        else if (target == EquationTarget.Latex) InsertIntoLatexEditor(snippet);
        else if (target == EquationTarget.Slides)
        {
            var cur = SlideBodyInput.Text ?? "";
            var pos = Math.Clamp(SlideBodyInput.SelectionStart, 0, cur.Length);
            SlideBodyInput.Text = string.Concat(cur.AsSpan(0, pos), snippet, cur.AsSpan(pos));
            SlideBodyInput.SelectionStart = pos + snippet.Length;
            SlideBodyInput.Focus(FocusState.Programmatic);
        }
    }

    private void ReplaceTargetSpan(EquationTarget target, int start, int length, string replacement)
    {
        var box = target == EquationTarget.Latex ? LatexEditor : DocsEditorBox;
        var cur = box.Text ?? "";
        var s = Math.Clamp(start, 0, cur.Length);
        var len = Math.Clamp(length, 0, cur.Length - s);
        box.Text = string.Concat(cur.AsSpan(0, s), replacement, cur.AsSpan(s + len));
        box.SelectionStart = s + replacement.Length;
        box.SelectionLength = 0;
        box.Focus(FocusState.Programmatic);
    }

    private static (int Start, int Length, string Body)? FindSurroundingEquation(string text, int caret)
    {
        if (string.IsNullOrEmpty(text)) return null;
        var pos = Math.Clamp(caret, 0, text.Length);
        foreach (Match m in Regex.Matches(text, @"\$\$([\s\S]*?)\$\$|\$([^\$\r\n]+)\$"))
        {
            if (pos >= m.Index && pos <= m.Index + m.Length)
            {
                var body = m.Groups[1].Success ? m.Groups[1].Value.Trim() : m.Groups[2].Value.Trim();
                return (m.Index, m.Length, body);
            }
        }
        return null;
    }

    private async Task ShowSymbolPickerDialogAsync(EquationTarget target)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var searchBox = new TextBox
            {
                PlaceholderText = "Search 8 categories (Greek, Operators, Chemistry, IPA, Accented, Currency)…",
            };
            AutomationProperties.SetAutomationId(searchBox, "SymbolPickerSearchBox");

            var latexModeCheck = new CheckBox
            {
                Content = "Insert as LaTeX expression ($…$)",
                IsChecked = target != EquationTarget.Slides,
            };

            var categoriesHost = new StackPanel { Spacing = 10 };
            ContentDialog? dialog = null;

            void PopulateSymbols(string query)
            {
                categoriesHost.Children.Clear();
                var matches = LatexMathRenderer.SearchSymbols(query);
                foreach (var group in matches.GroupBy(m => m.Category))
                {
                    categoriesHost.Children.Add(new TextBlock
                    {
                        Text = group.Key,
                        FontWeight = FontWeights.SemiBold,
                        FontSize = 13,
                    });

                    var wrap = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
                    var chunkIndex = 0;
                    foreach (var (_, sym) in group)
                    {
                        if (chunkIndex > 0 && chunkIndex % 9 == 0)
                        {
                            categoriesHost.Children.Add(wrap);
                            wrap = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
                        }
                        var captured = sym;
                        var btn = new Button
                        {
                            Content = captured.Symbol,
                            MinWidth = 42,
                            Height = 36,
                            Padding = new Thickness(4, 0, 4, 0),
                            FontSize = 15,
                        };
                        ToolTipService.SetToolTip(btn, $"{captured.Label} ({captured.Latex})");
                        btn.Click += (_, _) =>
                        {
                            var asLatex = latexModeCheck.IsChecked == true;
                            var token = target == EquationTarget.Latex
                                ? $"{captured.Latex} "
                                : (asLatex ? $"${captured.Latex}$" : captured.Symbol);
                            InsertIntoEquationTarget(target, token);
                            dialog?.Hide();
                        };
                        wrap.Children.Add(btn);
                        chunkIndex++;
                    }
                    categoriesHost.Children.Add(wrap);
                }
                if (categoriesHost.Children.Count == 0)
                {
                    categoriesHost.Children.Add(new TextBlock { Text = "No matching symbols found.", Opacity = 0.72 });
                }
            }

            searchBox.TextChanged += (_, _) => PopulateSymbols(searchBox.Text);
            PopulateSymbols("");

            var outer = new StackPanel { Spacing = 8, MinWidth = 440 };
            outer.Children.Add(searchBox);
            outer.Children.Add(latexModeCheck);
            outer.Children.Add(new ScrollViewer { MaxHeight = 360, Content = categoriesHost });

            dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Symbols & Special Characters (8 Categories)",
                Content = outer,
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dialog, "SymbolPickerDialog");
            await dialog.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task SaveDocsStudioAsync(bool saveAs)
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        var target = _docsStudioPath;
        var curExt = string.IsNullOrEmpty(target) ? ".docx" : Path.GetExtension(target).ToLowerInvariant();
        var supportsInPlaceSave = curExt is ".docx" or ".odt" or ".fodt" or ".rtf" or ".abw" or ".zabw" or ".fdx" or ".fountain" or ".enex" or ".md" or ".tex" or ".txt";

        if (saveAs || string.IsNullOrEmpty(target) || !supportsInPlaceSave)
        {
            var baseName = string.IsNullOrEmpty(target) ? "Document" : Path.GetFileNameWithoutExtension(target);
            target = await DocumentPicker.PickSaveFileWithChoicesAsync(
                AppWindow.Id,
                baseName,
                [
                    ("Word Document (.docx)", ".docx"),
                    ("PDF Document (.pdf)", ".pdf"),
                    ("HTML Document (.html)", ".html"),
                    ("Markdown (.md)", ".md"),
                    ("LaTeX Manuscript (.tex)", ".tex"),
                    ("Plain Text (.txt)", ".txt"),
                    ("OpenDocument Text (.odt)", ".odt"),
                    ("Flat OpenDocument (.fodt)", ".fodt"),
                    ("Rich Text Format (.rtf)", ".rtf"),
                    ("AbiWord Document (.abw)", ".abw"),
                    ("Compressed AbiWord (.zabw)", ".zabw"),
                    ("Final Draft Screenplay (.fdx)", ".fdx"),
                    ("Fountain Screenplay (.fountain)", ".fountain"),
                    ("Evernote Archive (.enex)", ".enex"),
                ],
                _lifetime.Token);
            if (string.IsNullOrEmpty(target)) return;
        }

        var markup = NormalizeCr(DocsEditorBox.Text);
        var layoutSnap = _docsPageLayout;
        var titleName = Path.GetFileNameWithoutExtension(target);
        var outExt = Path.GetExtension(target).ToLowerInvariant();
        if (outExt == ".pdf")
        {
            if (!await ExportDocsProPdfAsync(target))
            {
                var blocks = DocxWriter.BuildPdfBlocks(markup);
                await Task.Run(() => SimplePdfExporter.ExportDocumentPdf(target, titleName, blocks));
            }
            var pdfName = Path.GetFileName(target);
            ShowMakawToast($"Exported PDF: {pdfName}");
            SetStatus($"Exported PDF: {pdfName}");
            return;
        }
        await Task.Run(() =>
        {
            switch (outExt)
            {
                case ".html": DocxWriter.ExportHtml(target, titleName, markup, null, _docsEmbeddedImages, layoutSnap); break;
                case ".md": DocxWriter.ExportMarkdown(target, FolioRichCodec.InjectLayoutHeader(layoutSnap, markup)); break;
                case ".tex": DocxWriter.ExportLatex(target, titleName, markup, layoutSnap); break;
                case ".txt": DocxWriter.ExportPlainText(target, markup); break;
                case ".odt": OdfDocumentService.SaveOdt(target, FolioRichCodec.InjectLayoutHeader(layoutSnap, markup), isTemplate: false); break;
                case ".ott": OdfDocumentService.SaveOdt(target, FolioRichCodec.InjectLayoutHeader(layoutSnap, markup), isTemplate: true); break;
                case ".fodt": OdfDocumentService.SaveFodt(target, markup); break;
                case ".rtf": CoreOfficeFormatsService.SaveRtf(target, markup); break;
                case ".abw": CoreOfficeFormatsService.SaveAbiWord(target, markup, isGzip: false); break;
                case ".zabw": CoreOfficeFormatsService.SaveAbiWord(target, markup, isGzip: true); break;
                case ".fdx": ScriptAndNotesService.SaveFdx(target, markup); break;
                case ".fountain": ScriptAndNotesService.SaveFountain(target, markup); break;
                case ".enex": ScriptAndNotesService.SaveEnex(target, markup); break;
                default: DocxWriter.SaveDocx(target, markup, null, _docsEmbeddedImages, layoutSnap); break;
            }
        });
        _docsStudioPath = target;
        _activeExtraDocPath = target;
        _docsStudioSavedText = markup;
        var name = Path.GetFileName(target);
        ReaderTitle.Text = name;
        Title = $"{_shellTitle} — {name}";
        UpdateDocsStudioStats();
        SetStatus($"Saved {name}");
    }

    private async Task ExportDocsStudioOdtAsync()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        var baseName = string.IsNullOrEmpty(_docsStudioPath) ? "Document" : Path.GetFileNameWithoutExtension(_docsStudioPath);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "OpenDocument Text (.odt)", ".odt", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;
        var markup = NormalizeCr(DocsEditorBox.Text);
        await Task.Run(() => OdfDocumentService.SaveOdt(target, markup, isTemplate: false));
        SetStatus($"Exported ODT: {Path.GetFileName(target)}");
    }

    private async Task ExportDocsStudioRtfAsync()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        var baseName = string.IsNullOrEmpty(_docsStudioPath) ? "Document" : Path.GetFileNameWithoutExtension(_docsStudioPath);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "Rich Text Format (.rtf)", ".rtf", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;
        var markup = NormalizeCr(DocsEditorBox.Text);
        await Task.Run(() => CoreOfficeFormatsService.SaveRtf(target, markup));
        SetStatus($"Exported RTF: {Path.GetFileName(target)}");
    }

    private async Task ExportDocsStudioPdfAsync()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        var baseName = string.IsNullOrEmpty(_docsStudioPath) ? "Document" : Path.GetFileNameWithoutExtension(_docsStudioPath);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "PDF Document (.pdf)", ".pdf", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        if (!await ExportDocsProPdfAsync(target))
        {
            var markup = NormalizeCr(DocsEditorBox.Text);
            var blocks = DocxWriter.BuildPdfBlocks(markup);
            await Task.Run(() => SimplePdfExporter.ExportDocumentPdf(target, baseName, blocks));
        }
        ShowMakawToast($"Exported PDF: {Path.GetFileName(target)}");
        SetStatus($"Exported PDF: {Path.GetFileName(target)}");
    }

    private async Task ExportDocsStudioHtmlAsync()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        var baseName = string.IsNullOrEmpty(_docsStudioPath) ? "Document" : Path.GetFileNameWithoutExtension(_docsStudioPath);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "HTML Page (.html)", ".html", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        var markup = NormalizeCr(DocsEditorBox.Text);
        var layoutSnap = _docsPageLayout;
        await Task.Run(() => DocxWriter.ExportHtml(target, baseName, markup, null, _docsEmbeddedImages, layoutSnap));
        SetStatus($"Exported HTML: {Path.GetFileName(target)}");
    }
}
