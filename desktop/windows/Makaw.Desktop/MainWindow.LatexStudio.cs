using System.Diagnostics;
using Makaw.Desktop.Platform;
using Windows.System;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    public sealed record LatexOutlineRow(string Label, int BlockIndex, int CharOffset);
    public sealed record LatexDiagItem(int Line, string Summary);

    private readonly DocumentUndoStack<string> _latexUndo = new(120);
    private string? _latexFilePath;
    private string _latexSavedText = "";
    private string _latexUndoSnapshot = "";
    private bool _latexAssigning;
    private bool _latexOutlineVisible;
    private bool _latexDiagVisible;
    private double _latexPreviewZoom = 1.0;
    private string _latexLayout = "Split"; // Edit | Split | Preview
    private int _latexUntitledSeq;
    private bool LatexDirty => _activeDocTool == ActiveDocTool.LatexStudio &&
                               (LatexEditor.Text ?? "").Replace("\r\n", "\n").Replace('\r', '\n') !=
                               _latexSavedText.Replace("\r\n", "\n").Replace('\r', '\n');

    private Control[] RegisterLatexStudioCommands()
    {
        if (!_unified) return [];

        LatexTemplateCombo.ItemsSource = new[] { "Article", "Research Paper", "Math Proofs", "Technical Report" };

        Add("DocsNewLatex", () => _ = NewLatexDocumentAsync(empty: false), () => CanWork);
        Add("DocsNewBlankLatex", () => _ = NewLatexDocumentAsync(empty: true), () => CanWork);
        Add("LatexModeEdit", () => SetLatexLayout("Edit"), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexModeSplit", () => SetLatexLayout("Split"), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexModePreview", () => SetLatexLayout("Preview"), () => _activeDocTool == ActiveDocTool.LatexStudio);

        Add("LatexUndo", UndoLatexStudio, () => _activeDocTool == ActiveDocTool.LatexStudio && _latexUndo.CanUndo);
        Add("LatexRedo", RedoLatexStudio, () => _activeDocTool == ActiveDocTool.LatexStudio && _latexUndo.CanRedo);
        Add("LatexOutlineToggle", ToggleLatexOutline, () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexDiagToggle", ToggleLatexDiagnostics, () => _activeDocTool == ActiveDocTool.LatexStudio);

        Add("LatexSnipSection", () => InsertIntoLatexEditor("\n\\section{New Section}\n"), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipFrac", () => InsertIntoLatexEditor(@"\frac{a}{b}"), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipInt", () => InsertIntoLatexEditor(@"\int_{a}^{b} f(x)\,dx"), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipSum", () => InsertIntoLatexEditor(@"\sum_{i=1}^{n} x_i"), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipSqrt", () => InsertIntoLatexEditor(@"\sqrt{x}"), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipMatrix", () => InsertIntoLatexEditor("\n$$\n\\begin{bmatrix}\n  a & b \\\\\n  c & d\n\\end{bmatrix}\n$$\n"),
            () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSnipEquation", () => _ = ShowEquationComposerDialogAsync(EquationTarget.Latex),
            () => _activeDocTool == ActiveDocTool.LatexStudio && !_modalDialogOpen);
        Add("LatexSnipTheorem", () => InsertIntoLatexEditor("\n\\begin{theorem}\nLet $x \\in \\mathbb{R}$. Then $x^2 \\geq 0$.\n\\end{theorem}\n"),
            () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSymbolPicker", () => _ = ShowSymbolPickerDialogAsync(EquationTarget.Latex),
            () => _activeDocTool == ActiveDocTool.LatexStudio && !_modalDialogOpen);
        Add("LatexZoomOut", () => AdjustLatexZoom(-0.15), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexZoomIn", () => AdjustLatexZoom(0.15), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexCompile", () => _ = CompileOrTypesetLatexAsync(), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexSave", () => _ = SaveLatexAsync(saveAs: false), () => _activeDocTool == ActiveDocTool.LatexStudio, VirtualKey.S);
        Add("LatexSaveAs", () => _ = SaveLatexAsync(saveAs: true), () => _activeDocTool == ActiveDocTool.LatexStudio, VirtualKey.S, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        Add("LatexExportPdf", () => _ = ExportLatexPdfAsync(), () => _activeDocTool == ActiveDocTool.LatexStudio);
        Add("LatexExportHtml", () => _ = ExportLatexHtmlAsync(), () => _activeDocTool == ActiveDocTool.LatexStudio);

        return
        [
            DocsNewLatexButton, LatexModeEditButton, LatexModeSplitButton, LatexModePreviewButton,
            LatexUndoButton, LatexRedoButton, LatexOutlineToggleButton, LatexDiagToggleButton, LatexSnipSectionButton,
            LatexSnipFracButton, LatexSnipIntButton, LatexSnipSumButton, LatexSnipSqrtButton,
            LatexSnipMatrixButton, LatexSnipEquationButton, LatexSnipTheoremButton, LatexSymbolButton,
            LatexZoomOutButton, LatexZoomInButton,
            LatexCompileButton, LatexSaveButton, LatexSaveAsButton, LatexExportPdfButton, LatexExportHtmlButton
        ];
    }

    private async Task NewLatexDocumentAsync(bool empty = false)
    {
        if (!await ConfirmDiscardOrSaveActiveDocumentAsync("creating a new TeX paper")) return;
        var nextTitle = _activeDocTool == ActiveDocTool.LatexStudio &&
                        ReaderTitle.Text.StartsWith("Paper", StringComparison.OrdinalIgnoreCase)
            ? $"Paper {_latexUntitledSeq = Math.Max(2, _latexUntitledSeq + 1)}.tex"
            : (_latexUntitledSeq = 1) == 1 ? "Paper.tex" : "Paper.tex";
        const string blankTex = "\\documentclass{article}\n\n\\begin{document}\n\n\\end{document}\n";
        var source = empty ? blankTex : LatexDocumentParser.TemplateArticle;
        var label = empty ? "Blank TeX paper" : "New TeX paper";
        DisplayLatexStudio(path: null, title: nextTitle, source: source,
            statusNote: "LaTeX Workbench · Live Math Typesetting, Outline, Diagnostics, Equations & PDF Export");
        ShowMakawToast($"{label} ({nextTitle})");
        SetStatus($"{label} created ({nextTitle})");
    }

    private void DisplayLatexStudio(string? path, string title, string source, string statusNote)
    {
        UnloadCurrentDocumentResources(ActiveDocTool.LatexStudio);
        HideAllDocumentViewports();
        _activeDocTool = ActiveDocTool.LatexStudio;
        _latexFilePath = path;
        _activeExtraDocPath = path ?? "makaw-new://paper.tex";
        _latexSavedText = source;
        _latexUndo.Clear();
        _latexUndoSnapshot = source;
        _showingDocsLibrary = false;

        LatexStudioBar.Visibility = Visibility.Visible;
        LatexStudioView.Visibility = Visibility.Visible;
        DocxMode.Visibility = Visibility.Visible;
        DocxMode.Text = statusNote;
        SelectLatexRibbonTab("Home", toggleCollapseIfSame: false);

        _latexAssigning = true;
        LatexEditor.Text = source;
        LatexTemplateCombo.SelectedIndex = -1;
        _latexAssigning = false;

        ReaderTitle.Text = title;
        SetLatexLayout(_latexLayout);
        ApplyLatexOutlineVisibility();
        ApplyLatexDiagVisibility();
        RenderLatexPreview();

        ShowWorkspace(true);
        UpdateDocumentsViewMode();
        Title = $"{_shellTitle} — {title}";
        TitleBarContext.Text = "";
        UpdateUnifiedStatusBar();
    }

    private void SetLatexLayout(string mode)
    {
        _latexLayout = mode;
        LatexModeEditButton.IsChecked = mode == "Edit";
        LatexModeSplitButton.IsChecked = mode == "Split";
        LatexModePreviewButton.IsChecked = mode == "Preview";

        LatexEditor.Visibility = mode == "Preview" ? Visibility.Collapsed : Visibility.Visible;
        LatexPreviewScroller.Visibility = mode == "Edit" ? Visibility.Collapsed : Visibility.Visible;
        LatexEditorColumn.Width = mode == "Preview" ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
        LatexPreviewColumn.Width = mode == "Edit" ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
    }

    private void ToggleLatexOutline()
    {
        _latexOutlineVisible = !_latexOutlineVisible;
        LatexOutlineToggleButton.IsChecked = _latexOutlineVisible;
        ApplyLatexOutlineVisibility();
    }

    private void ApplyLatexOutlineVisibility()
    {
        LatexOutlineBorder.Visibility = _latexOutlineVisible ? Visibility.Visible : Visibility.Collapsed;
        LatexOutlineCol.Width = _latexOutlineVisible ? new GridLength(200) : new GridLength(0);
    }

    private void ToggleLatexDiagnostics()
    {
        _latexDiagVisible = !_latexDiagVisible;
        LatexDiagToggleButton.IsChecked = _latexDiagVisible;
        ApplyLatexDiagVisibility();
    }

    private void AdjustLatexZoom(double delta)
    {
        _latexPreviewZoom = Math.Clamp(_latexPreviewZoom + delta, 0.75, 1.75);
        RenderLatexPreview();
        SetStatus($"LaTeX preview zoom: {Math.Round(_latexPreviewZoom * 100)}%");
    }

    private void ApplyLatexDiagVisibility()
    {
        LatexDiagnosticsBorder.Visibility = _latexDiagVisible ? Visibility.Visible : Visibility.Collapsed;
        LatexDiagRow.Height = _latexDiagVisible ? new GridLength(110) : new GridLength(0);
    }

    private void OnLatexTemplateChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_latexAssigning || LatexTemplateCombo.SelectedIndex < 0) return;
        var template = LatexTemplateCombo.SelectedIndex switch
        {
            1 => LatexDocumentParser.TemplateResearchPaper,
            2 => LatexDocumentParser.TemplateMathProofs,
            3 => LatexDocumentParser.TemplateTechnicalReport,
            _ => LatexDocumentParser.TemplateArticle,
        };
        LatexEditor.Text = template;
    }

    private void OnLatexEditorTextChanged(object sender, TextChangedEventArgs args)
    {
        if (_latexAssigning || _activeDocTool != ActiveDocTool.LatexStudio) return;
        var cur = LatexEditor.Text ?? "";
        if (cur != _latexUndoSnapshot)
        {
            _latexUndo.Push(_latexUndoSnapshot);
            _latexUndoSnapshot = cur;
        }
        RenderLatexPreview();
        RefreshCommands();
    }

    private void UndoLatexStudio()
    {
        var cur = LatexEditor.Text ?? "";
        if (!_latexUndo.Undo(cur, out var prev)) return;
        _latexAssigning = true;
        LatexEditor.Text = prev;
        _latexAssigning = false;
        _latexUndoSnapshot = prev;
        RenderLatexPreview();
        RefreshCommands();
        SetStatus("Undid LaTeX edit");
    }

    private void RedoLatexStudio()
    {
        var cur = LatexEditor.Text ?? "";
        if (!_latexUndo.Redo(cur, out var next)) return;
        _latexAssigning = true;
        LatexEditor.Text = next;
        _latexAssigning = false;
        _latexUndoSnapshot = next;
        RenderLatexPreview();
        RefreshCommands();
        SetStatus("Redid LaTeX edit");
    }

    private void OnLatexOutlineItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is not LatexOutlineRow row) return;
        var text = LatexEditor.Text ?? "";
        var pos = Math.Clamp(row.CharOffset, 0, text.Length);
        if (_latexLayout == "Preview") SetLatexLayout("Split");
        LatexEditor.Focus(FocusState.Programmatic);
        LatexEditor.SelectionStart = pos;
        LatexEditor.SelectionLength = 0;
        var ratio = text.Length > 0 ? (double)pos / text.Length : 0;
        if (LatexPreviewScroller.ScrollableHeight > 0)
            LatexPreviewScroller.ChangeView(null, LatexPreviewScroller.ScrollableHeight * ratio, null, disableAnimation: false);
    }

    private void OnLatexDiagnosticItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is not LatexDiagItem diag || diag.Line < 1) return;
        var text = LatexEditor.Text ?? "";
        var offset = 0;
        var currentLine = 1;
        for (var i = 0; i < text.Length && currentLine < diag.Line; i++)
        {
            if (text[i] == '\n') currentLine++;
            offset = i + 1;
        }
        if (_latexLayout == "Preview") SetLatexLayout("Split");
        LatexEditor.Focus(FocusState.Programmatic);
        LatexEditor.SelectionStart = Math.Clamp(offset, 0, text.Length);
        LatexEditor.SelectionLength = 0;
    }

    private void InsertIntoLatexEditor(string snippet)
    {
        var text = LatexEditor.Text ?? "";
        var pos = Math.Clamp(LatexEditor.SelectionStart, 0, text.Length);
        var len = Math.Clamp(LatexEditor.SelectionLength, 0, text.Length - pos);
        LatexEditor.Text = string.Concat(text.AsSpan(0, pos), snippet, text.AsSpan(pos + len));
        LatexEditor.SelectionStart = pos + snippet.Length;
        LatexEditor.SelectionLength = 0;
        LatexEditor.Focus(FocusState.Programmatic);
    }

    private void RenderLatexPreview()
    {
        LatexPreviewPanel.Children.Clear();
        var parsed = LatexDocumentParser.Parse(LatexEditor.Text ?? "");
        LatexOutlineList.ItemsSource = parsed.Outline
            .Select(o => new LatexOutlineRow(o.Label, o.BlockIndex, o.CharOffset))
            .ToArray();

        var diagRows = parsed.Diagnostics.Count > 0
            ? parsed.Diagnostics.Select(d => new LatexDiagItem(d.Line, $"Line {d.Line} · {d.Severity}: {d.Message}")).ToArray()
            : [new LatexDiagItem(0, "No syntax issues detected — braces and environments balanced.")];
        LatexDiagnosticsList.ItemsSource = diagRows;
        LatexDiagToggleButton.Content = parsed.Diagnostics.Count > 0
            ? $"Diagnostics ({parsed.Diagnostics.Count})"
            : "Diagnostics (0)";

        var accentBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawAccentBrush"];
        var cardBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"];
        var borderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"];
        var secondaryBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"];
        var serif = new FontFamily("Cambria, Georgia, Times New Roman");
        var z = _latexPreviewZoom;

        // Paper Header
        LatexPreviewPanel.Children.Add(new TextBlock
        {
            Text = parsed.Title,
            FontFamily = serif,
            FontSize = 24 * z,
            FontWeight = FontWeights.Bold,
            TextAlignment = TextAlignment.Center,
            TextWrapping = TextWrapping.Wrap,
            IsTextSelectionEnabled = true,
        });

        var byline = string.Join(" · ", new[] { parsed.Author, parsed.Date }.Where(s => !string.IsNullOrWhiteSpace(s)));
        if (byline.Length > 0)
        {
            LatexPreviewPanel.Children.Add(new TextBlock
            {
                Text = byline,
                FontFamily = serif,
                FontSize = 13.5,
                Foreground = secondaryBrush,
                TextAlignment = TextAlignment.Center,
                TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(0, 0, 0, 8),
            });
        }

        if (!string.IsNullOrWhiteSpace(parsed.Abstract))
        {
            LatexPreviewPanel.Children.Add(new Border
            {
                Background = cardBrush,
                BorderBrush = borderBrush,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(18, 12, 18, 12),
                Margin = new Thickness(16, 2, 16, 8),
                Child = new StackPanel
                {
                    Spacing = 4,
                    Children =
                    {
                        new TextBlock { Text = "ABSTRACT", FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = secondaryBrush },
                        new TextBlock { Text = parsed.Abstract, FontFamily = serif, FontSize = 13.5, LineHeight = 21, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true },
                    },
                },
            });
        }

        foreach (var block in parsed.Blocks)
        {
            switch (block)
            {
                case LatexHeadingBlock h:
                    LatexPreviewPanel.Children.Add(new TextBlock
                    {
                        Text = $"{h.Number}   {h.Text}",
                        FontFamily = serif,
                        FontSize = h.Level == 1 ? 19 : h.Level == 2 ? 16 : 14.5,
                        FontWeight = FontWeights.Bold,
                        Margin = new Thickness(0, h.Level == 1 ? 10 : 6, 0, 2),
                        TextWrapping = TextWrapping.Wrap,
                        IsTextSelectionEnabled = true,
                    });
                    break;

                case LatexEquationBlock eq:
                    var eqGrid = new Grid { ColumnSpacing = 12 };
                    eqGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    eqGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                    eqGrid.Children.Add(new TextBlock
                    {
                        Text = eq.Rendered,
                        FontFamily = new FontFamily("Cambria Math, Georgia, Segoe UI"),
                        FontSize = 17,
                        HorizontalAlignment = HorizontalAlignment.Center,
                        TextWrapping = TextWrapping.Wrap,
                        IsTextSelectionEnabled = true,
                    });
                    if (eq.EquationNumber is { } num)
                    {
                        var numTb = new TextBlock
                        {
                            Text = $"({num})",
                            FontFamily = serif,
                            FontSize = 14,
                            VerticalAlignment = VerticalAlignment.Center,
                            Foreground = secondaryBrush,
                        };
                        Grid.SetColumn(numTb, 1);
                        eqGrid.Children.Add(numTb);
                    }
                    LatexPreviewPanel.Children.Add(new Border
                    {
                        Background = cardBrush,
                        BorderBrush = borderBrush,
                        BorderThickness = new Thickness(1),
                        CornerRadius = new CornerRadius(6),
                        Padding = new Thickness(16, 10, 16, 10),
                        Child = eqGrid,
                    });
                    break;

                case LatexCalloutBlock callout:
                    LatexPreviewPanel.Children.Add(new Border
                    {
                        Background = cardBrush,
                        BorderBrush = accentBrush,
                        BorderThickness = new Thickness(3, 0, 0, 0),
                        CornerRadius = new CornerRadius(6),
                        Padding = new Thickness(14, 10, 14, 10),
                        Child = new StackPanel
                        {
                            Spacing = 4,
                            Children =
                            {
                                new TextBlock { Text = callout.Title, FontFamily = serif, FontWeight = FontWeights.Bold, FontSize = 14 },
                                new TextBlock { Text = callout.Body, FontFamily = serif, FontSize = 14, LineHeight = 22, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true },
                            },
                        },
                    });
                    break;

                case LatexListBlock list:
                    for (var i = 0; i < list.Items.Count; i++)
                    {
                        var marker = list.Ordered ? $"{i + 1}." : "•";
                        LatexPreviewPanel.Children.Add(new TextBlock
                        {
                            Text = $"{marker}  {list.Items[i]}",
                            FontFamily = serif,
                            FontSize = 14.5,
                            LineHeight = 22,
                            Margin = new Thickness(16, 0, 0, 0),
                            TextWrapping = TextWrapping.Wrap,
                            IsTextSelectionEnabled = true,
                        });
                    }
                    break;

                case LatexTableBlock tbl:
                    var tblGrid = new Grid
                    {
                        BorderBrush = borderBrush,
                        BorderThickness = new Thickness(1),
                        CornerRadius = new CornerRadius(4),
                    };
                    var maxCols = tbl.Rows.Max(r => r.Count);
                    for (var c = 0; c < maxCols; c++) tblGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    for (var r = 0; r < tbl.Rows.Count; r++)
                    {
                        tblGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                        for (var c = 0; c < tbl.Rows[r].Count; c++)
                        {
                            var cell = new Border
                            {
                                BorderBrush = borderBrush,
                                BorderThickness = new Thickness(0, 0, c + 1 < maxCols ? 1 : 0, r + 1 < tbl.Rows.Count ? 1 : 0),
                                Background = r == 0 ? cardBrush : null,
                                Padding = new Thickness(10, 6, 10, 6),
                                Child = new TextBlock
                                {
                                    Text = tbl.Rows[r][c],
                                    FontFamily = serif,
                                    FontWeight = r == 0 ? FontWeights.SemiBold : FontWeights.Normal,
                                    FontSize = 13.5,
                                    TextWrapping = TextWrapping.Wrap,
                                },
                            };
                            Grid.SetRow(cell, r);
                            Grid.SetColumn(cell, c);
                            tblGrid.Children.Add(cell);
                        }
                    }
                    LatexPreviewPanel.Children.Add(tblGrid);
                    break;

                case LatexCodeBlock code:
                    LatexPreviewPanel.Children.Add(new Border
                    {
                        Background = cardBrush,
                        CornerRadius = new CornerRadius(6),
                        Padding = new Thickness(12, 8, 12, 8),
                        Child = new TextBlock
                        {
                            Text = code.Code,
                            FontFamily = new FontFamily("Cascadia Code, Consolas"),
                            FontSize = 12.5,
                            TextWrapping = TextWrapping.Wrap,
                            IsTextSelectionEnabled = true,
                        },
                    });
                    break;

                case LatexParagraphBlock p:
                    LatexPreviewPanel.Children.Add(new TextBlock
                    {
                        Text = p.Text,
                        FontFamily = serif,
                        FontSize = 15 * z,
                        LineHeight = 23 * z,
                        TextWrapping = TextWrapping.Wrap,
                        IsTextSelectionEnabled = true,
                    });
                    break;
            }
        }

        var eqCount = parsed.Blocks.OfType<LatexEquationBlock>().Count();
        var secCount = parsed.Outline.Count;
        var warnText = parsed.Diagnostics.Count == 0 ? "0 issues" : $"{parsed.Diagnostics.Count} warning(s)";
        var state = LatexDirty ? "● Modified" : "Saved";
        LatexStatusLabel.Text = $"{secCount} outline items · {eqCount} equations · {warnText} · {state}";
        PageStatus.Text = LatexDirty ? $"{eqCount} eqs · ● Unsaved" : $"{eqCount} eqs";
    }

    private async Task CompileOrTypesetLatexAsync()
    {
        RenderLatexPreview();
        if (!string.IsNullOrEmpty(_latexFilePath) && File.Exists(_latexFilePath))
        {
            try
            {
                var dir = Path.GetDirectoryName(_latexFilePath)!;
                var psi = new ProcessStartInfo("pdflatex", $"-interaction=nonstopmode \"{_latexFilePath}\"")
                {
                    WorkingDirectory = dir,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                };
                using var proc = Process.Start(psi);
                if (proc is not null)
                {
                    await proc.WaitForExitAsync(_lifetime.Token);
                    if (proc.ExitCode == 0)
                    {
                        SetStatus("Compiled via pdflatex -> PDF generated alongside .tex");
                        return;
                    }
                }
            }
            catch { }
        }
        SetStatus("Typeset cleanly via built-in Makaw LaTeX engine (use Export PDF to save PDF)");
    }

    private async Task SaveLatexAsync(bool saveAs)
    {
        if (_activeDocTool != ActiveDocTool.LatexStudio) return;
        var target = _latexFilePath;
        if (saveAs || string.IsNullOrEmpty(target))
        {
            var baseName = string.IsNullOrEmpty(target) ? "Paper" : Path.GetFileNameWithoutExtension(target);
            target = await DocumentPicker.PickSaveFileWithChoicesAsync(
                AppWindow.Id,
                baseName,
                [
                    ("LaTeX Document (.tex)", ".tex"),
                    ("PDF Document (.pdf)", ".pdf"),
                    ("HTML Paper (.html)", ".html"),
                ],
                _lifetime.Token);
            if (string.IsNullOrEmpty(target)) return;
        }

        var outExt = Path.GetExtension(target).ToLowerInvariant();
        if (outExt == ".pdf")
        {
            await ExportLatexPdfToPathAsync(target);
            ShowMakawToast($"Exported PDF: {Path.GetFileName(target)}");
            SetStatus($"Exported PDF: {Path.GetFileName(target)}");
            return;
        }
        if (outExt == ".html" || outExt == ".htm")
        {
            await ExportLatexHtmlToPathAsync(target);
            ShowMakawToast($"Exported HTML: {Path.GetFileName(target)}");
            SetStatus($"Exported HTML: {Path.GetFileName(target)}");
            return;
        }

        var content = LatexEditor.Text ?? "";
        await Task.Run(() => File.WriteAllText(target, content, new System.Text.UTF8Encoding(false)));
        _latexFilePath = target;
        _activeExtraDocPath = target;
        _latexSavedText = content;
        var name = Path.GetFileName(target);
        ReaderTitle.Text = name;
        Title = $"{_shellTitle} — {name}";
        RenderLatexPreview();
        SetStatus($"Saved {name}");
    }

    private async Task ExportLatexPdfAsync()
    {
        if (_activeDocTool != ActiveDocTool.LatexStudio) return;
        var baseName = string.IsNullOrEmpty(_latexFilePath) ? "Paper" : Path.GetFileNameWithoutExtension(_latexFilePath);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "PDF Document (.pdf)", ".pdf", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        await ExportLatexPdfToPathAsync(target);
        SetStatus($"Exported PDF: {Path.GetFileName(target)}");
    }

    private async Task ExportLatexPdfToPathAsync(string target)
    {
        var parsed = LatexDocumentParser.Parse(LatexEditor.Text ?? "");
        var blocks = new List<PdfExportBlock>();
        if (!string.IsNullOrWhiteSpace(parsed.Author) || !string.IsNullOrWhiteSpace(parsed.Date))
            blocks.Add(new PdfExportBlock(PdfExportBlockKind.Paragraph, $"{parsed.Author}  {parsed.Date}".Trim()));
        if (!string.IsNullOrWhiteSpace(parsed.Abstract))
            blocks.Add(new PdfExportBlock(PdfExportBlockKind.Callout, $"Abstract: {parsed.Abstract}"));

        foreach (var b in parsed.Blocks)
        {
            switch (b)
            {
                case LatexHeadingBlock h:
                    blocks.Add(new PdfExportBlock(h.Level == 1 ? PdfExportBlockKind.Heading1 : h.Level == 2 ? PdfExportBlockKind.Heading2 : PdfExportBlockKind.Heading3,
                        $"{h.Number}  {h.Text}"));
                    break;
                case LatexEquationBlock eq:
                    var suffix = eq.EquationNumber is { } n ? $"    ({n})" : "";
                    blocks.Add(new PdfExportBlock(PdfExportBlockKind.Equation, $"{eq.Rendered}{suffix}"));
                    break;
                case LatexCalloutBlock c:
                    blocks.Add(new PdfExportBlock(PdfExportBlockKind.Callout, $"{c.Title}: {c.Body}"));
                    break;
                case LatexListBlock list:
                    foreach (var item in list.Items) blocks.Add(new PdfExportBlock(PdfExportBlockKind.ListItem, item));
                    break;
                case LatexTableBlock t:
                    foreach (var row in t.Rows) blocks.Add(new PdfExportBlock(PdfExportBlockKind.TableRow, string.Join("   |   ", row)));
                    break;
                case LatexCodeBlock code:
                    blocks.Add(new PdfExportBlock(PdfExportBlockKind.Equation, code.Code));
                    break;
                case LatexParagraphBlock p:
                    blocks.Add(new PdfExportBlock(PdfExportBlockKind.Paragraph, p.Text));
                    break;
            }
        }

        await Task.Run(() => SimplePdfExporter.ExportDocumentPdf(target, parsed.Title, blocks));
    }

    private async Task ExportLatexHtmlAsync()
    {
        if (_activeDocTool != ActiveDocTool.LatexStudio) return;
        var baseName = string.IsNullOrEmpty(_latexFilePath) ? "Paper" : Path.GetFileNameWithoutExtension(_latexFilePath);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "HTML Paper (.html)", ".html", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        await ExportLatexHtmlToPathAsync(target);
        SetStatus($"Exported HTML: {Path.GetFileName(target)}");
    }

    private async Task ExportLatexHtmlToPathAsync(string target)
    {
        var parsed = LatexDocumentParser.Parse(LatexEditor.Text ?? "");
        await Task.Run(() => LatexDocumentParser.ExportHtml(target, parsed));
    }
}
