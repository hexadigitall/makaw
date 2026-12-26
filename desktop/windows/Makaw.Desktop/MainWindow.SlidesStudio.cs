using System.Runtime.InteropServices.WindowsRuntime;
using Makaw.Desktop.Platform;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.Storage.Streams;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;
using Path = System.IO.Path;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    public sealed record SlideFilmstripRow(int Index, string HeaderLabel, string Title, string Snippet, string MediaBadge = "");

    private readonly DocumentUndoStack<PresentationDeckSnapshot> _slidesUndo = new(80);
    private PresentationDeck? _activeDeck;
    private string? _slidesFilePath;
    private int _activeSlideIndex;
    private bool _slidesAssigning;
    private bool _slidesDirty;
    private bool _slidesEditVisible = true;
    private bool _slidesNotesVisible = true;
    private bool _slidesShowSlideNumbers = true;
    private bool _slidesPresenting;
    private bool _slidesSorterView;
    private double _slidesZoom = 1.0;
    private int _slideRenderGeneration;
    private DateTimeOffset _presentStartedAt;
    private DispatcherQueueTimer? _presentTimer;
    private int _slidesUntitledSeq;

    private Control[] RegisterSlidesStudioCommands()
    {
        if (!_unified) return [];

        SlidesLayoutCombo.ItemsSource = new[] { "Title Slide", "Title & Bullets", "Two Column", "Section Header", "Equation Showcase" };
        SlidesThemeCombo.ItemsSource = new[] { "Obsidian Executive", "Editorial Light", "Cobalt Gradient", "Emerald Minimal" };

        Add("DocsNewSlides", () => _ = NewSlidesDeckAsync(empty: false), () => CanWork);
        Add("DocsNewBlankSlides", () => _ = NewSlidesDeckAsync(empty: true), () => CanWork);
        Add("SlidesUndo", UndoSlidesStudio, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && _slidesUndo.CanUndo);
        Add("SlidesRedo", RedoSlidesStudio, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && _slidesUndo.CanRedo);
        Add("SlidesAdd", AddNewSlide, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null, VirtualKey.M);
        Add("SlidesDuplicate", DuplicateCurrentSlide, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesMoveUp", () => MoveCurrentSlide(-1), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && _activeSlideIndex > 0);
        Add("SlidesMoveDown", () => MoveCurrentSlide(1), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && _activeSlideIndex + 1 < _activeDeck.Slides.Count);
        Add("SlidesDelete", DeleteCurrentSlide, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is { Slides.Count: > 1 });
        Add("SlidesEquation", () => _ = ShowEquationComposerDialogAsync(EquationTarget.Slides), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && !_modalDialogOpen);
        Add("SlidesSymbol", () => _ = ShowSymbolPickerDialogAsync(EquationTarget.Slides), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && !_modalDialogOpen);
        Add("SlidesInsertImage", () => _ = InsertImageOntoSlideAsync(), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesInsertTable", InsertTableOntoSlide, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesZoomOut", () => AdjustSlidesZoom(-0.15), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesZoomIn", () => AdjustSlidesZoom(0.15), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesSorterToggle", ToggleSlidesSorterView, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && !_slidesPresenting);
        Add("SlidesNormalView", () => { if (_slidesSorterView) ToggleSlidesSorterView(); }, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && !_slidesPresenting);
        Add("SlidesToggleEdit", ToggleSlidesEditPanel, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesToggleNotes", ToggleSlidesNotesPanel, () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesThemeObsidian", () => ApplySlideThemePreset(0), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesThemeEditorial", () => ApplySlideThemePreset(1), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesThemeCobalt", () => ApplySlideThemePreset(2), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesThemeEmerald", () => ApplySlideThemePreset(3), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesPresent", () => SetSlidesPresentMode(true), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesPresentPrev", () => StepPresentationSlide(-1), () => _slidesPresenting && _activeDeck is not null && _activeSlideIndex > 0);
        Add("SlidesPresentNext", () => StepPresentationSlide(1), () => _slidesPresenting && _activeDeck is not null && _activeSlideIndex + 1 < _activeDeck.Slides.Count);
        Add("SlidesPresentExit", () => SetSlidesPresentMode(false), () => _slidesPresenting);
        Add("SlidesSave", () => _ = SaveSlidesAsync(saveAs: false), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null, VirtualKey.S);
        Add("SlidesSaveAs", () => _ = SaveSlidesAsync(saveAs: true), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null, VirtualKey.S, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        Add("SlidesExportOdp", () => _ = ExportSlidesOdpAsync(), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);
        Add("SlidesExportPdf", () => _ = ExportSlidesPdfAsync(), () => _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null);

        SlidesMainScroller.AddHandler(UIElement.PointerWheelChangedEvent, new PointerEventHandler(OnSlidesWheelChanged), handledEventsToo: true);

        return
        [
            DocsNewSlidesButton, SlidesUndoButton, SlidesRedoButton,
            SlidesAddButton, SlidesDuplicateButton, SlidesMoveUpButton, SlidesMoveDownButton,
            SlidesDeleteButton, SlidesEquationButton, SlidesSymbolButton,
            SlidesInsertImageButton, SlidesInsertTableButton,
            SlidesThemeObsidianButton, SlidesThemeEditorialButton, SlidesThemeCobaltButton, SlidesThemeEmeraldButton,
            SlidesZoomOutButton, SlidesZoomInButton, SlidesNormalViewButton, SlidesNotesToggleButton,
            SlidesSorterToggleButton, SlidesEditToggleButton, SlidesPresentButton, SlidesStatusPresentButton, SlidesSaveButton,
            SlidesSaveAsButton, SlidesExportPdfButton, SlidesPresentPrevButton, SlidesPresentNextButton, SlidesPresentExitButton
        ];
    }

    private async Task NewSlidesDeckAsync(bool empty = false)
    {
        if (!await ConfirmDiscardOrSaveActiveDocumentAsync("creating a new presentation")) return;
        var nextTitle = _activeDocTool == ActiveDocTool.SlidesStudio &&
                        ReaderTitle.Text.StartsWith("Untitled", StringComparison.OrdinalIgnoreCase)
            ? $"Untitled {_slidesUntitledSeq = Math.Max(2, _slidesUntitledSeq + 1)}.pptx"
            : (_slidesUntitledSeq = 1) == 1 ? "Untitled.pptx" : "Untitled.pptx";
        var deck = empty ? PresentationDeck.CreateEmpty(nextTitle) : PresentationDeck.CreateBlank(nextTitle);
        var label = empty ? "Blank presentation" : "New presentation";
        DisplaySlidesStudio(path: null, title: nextTitle, deck: deck,
            statusNote: "Slides Studio · Full Canvas, Images, Tables, Equations, Present Mode (F5) & PDF export");
        ShowMakawToast($"{label} ({nextTitle})");
        SetStatus($"{label} created ({nextTitle})");
    }

    private void DisplaySlidesStudio(string? path, string title, PresentationDeck deck, string statusNote)
    {
        UnloadCurrentDocumentResources(ActiveDocTool.SlidesStudio);
        HideAllDocumentViewports();
        _activeDocTool = ActiveDocTool.SlidesStudio;
        _activeDeck = deck;
        _slidesFilePath = path;
        _activeExtraDocPath = path ?? "makaw-new://presentation.pptx";
        _activeSlideIndex = 0;
        _slidesDirty = false;
        _slidesPresenting = false;
        _slidesSorterView = false;
        _slidesZoom = 1.0;
        _slidesUndo.Clear();
        _showingDocsLibrary = false;

        SlidesStudioBar.Visibility = Visibility.Visible;
        SlidesStudioView.Visibility = Visibility.Visible;
        SlidesMainScroller.Visibility = Visibility.Visible;
        SlidesSorterScroller.Visibility = Visibility.Collapsed;
        SlidesSorterToggleButton.IsChecked = false;
        SlidesNormalViewButton.IsChecked = true;
        SlidesNotesToggleButton.IsChecked = _slidesNotesVisible;
        SlidesNotesInput.Visibility = _slidesNotesVisible ? Visibility.Visible : Visibility.Collapsed;
        DocxMode.Visibility = Visibility.Visible;
        DocxMode.Text = statusNote;
        SelectSlidesRibbonTab("Home", toggleCollapseIfSame: false);

        _slidesAssigning = true;
        SlidesThemeCombo.SelectedIndex = (int)deck.Theme;
        _slidesAssigning = false;

        ReaderTitle.Text = title;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);

        ShowWorkspace(true);
        UpdateDocumentsViewMode();
        Title = $"{_shellTitle} — {title}";
        TitleBarContext.Text = "";
        UpdateUnifiedStatusBar();
    }

    private void PushSlidesUndo()
    {
        if (_activeDeck is null) return;
        _slidesUndo.Push(_activeDeck.CaptureSnapshot(_activeSlideIndex));
    }

    private void UndoSlidesStudio()
    {
        if (_activeDeck is not { } deck) return;
        var cur = deck.CaptureSnapshot(_activeSlideIndex);
        if (!_slidesUndo.Undo(cur, out var prev)) return;
        _activeSlideIndex = deck.RestoreSnapshot(prev);
        _slidesDirty = true;
        _slidesAssigning = true;
        SlidesThemeCombo.SelectedIndex = (int)deck.Theme;
        _slidesAssigning = false;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
        SetStatus("Undid slide edit");
    }

    private void RedoSlidesStudio()
    {
        if (_activeDeck is not { } deck) return;
        var cur = deck.CaptureSnapshot(_activeSlideIndex);
        if (!_slidesUndo.Redo(cur, out var next)) return;
        _activeSlideIndex = deck.RestoreSnapshot(next);
        _slidesDirty = true;
        _slidesAssigning = true;
        SlidesThemeCombo.SelectedIndex = (int)deck.Theme;
        _slidesAssigning = false;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
        SetStatus("Redid slide edit");
    }

    private void AdjustSlidesZoom(double delta)
    {
        _slidesZoom = Math.Clamp(_slidesZoom + delta, 0.55, 2.0);
        RenderActiveSlide(syncInputs: false);
        SetStatus($"Slide canvas zoom: {Math.Round(_slidesZoom * 100)}%");
    }

    private void RefreshSlidesFilmstrip()
    {
        if (_activeDeck is not { } deck) return;
        _slidesAssigning = true;
        var rows = deck.Slides.Select((s, idx) =>
        {
            var badges = new List<string>();
            if (s.ImageCount > 0) badges.Add($"Img:{s.ImageCount}");
            if (s.TableCount > 0) badges.Add($"Tbl:{s.TableCount}");
            return new SlideFilmstripRow(
                idx,
                $"SLIDE {idx + 1}",
                string.IsNullOrWhiteSpace(s.Title) ? "Untitled Slide" : s.Title,
                LatexMathRenderer.RenderInlineTextWithMath(s.Body),
                string.Join(" ", badges));
        }).ToArray();
        SlidesFilmstripList.ItemsSource = rows;
        SlidesFilmstripList.SelectedIndex = Math.Clamp(_activeSlideIndex, 0, deck.Slides.Count - 1);
        SlidesSorterGrid.ItemsSource = rows;
        _slidesAssigning = false;
    }

    private void RenderActiveSlide(bool syncInputs = true)
    {
        if (_activeDeck is not { Slides.Count: > 0 } deck) return;
        _activeSlideIndex = Math.Clamp(_activeSlideIndex, 0, deck.Slides.Count - 1);
        var slide = deck.Slides[_activeSlideIndex];
        var generation = ++_slideRenderGeneration;

        var (bg, fg, sub, accent) = GetSlideThemeColors(deck.Theme);
        var stageW = _slidesPresenting && Root.ActualWidth > 200
            ? Math.Max(720.0, Root.ActualWidth - 48)
            : Math.Round(940.0 * _slidesZoom);
        var stageH = Math.Round(stageW * deck.AspectRatio);

        SlideStageCard.Width = stageW;
        SlideStageCard.Height = Math.Max(360, stageH);

        // Background color / gradient (respect imported PPTX background if present)
        if (slide.Background?.SolidHex is { Length: 6 } hex && TryParseHexColor(hex, out var importedBg))
        {
            bg = importedBg;
            if (slide.Background.GradientEndHex is { Length: 6 } endHex && TryParseHexColor(endHex, out var endCol))
            {
                var grad = new LinearGradientBrush
                {
                    StartPoint = new Windows.Foundation.Point(0, 0),
                    EndPoint = new Windows.Foundation.Point(1, 1),
                };
                grad.GradientStops.Add(new GradientStop { Color = bg, Offset = 0 });
                grad.GradientStops.Add(new GradientStop { Color = endCol, Offset = 1 });
                SlideStageCard.Background = grad;
            }
            else
            {
                SlideStageCard.Background = new SolidColorBrush(bg);
            }
        }
        else if (slide.HasRichVisuals && slide.Background?.ImageBytes is null)
        {
            // Standard PowerPoint slides default to clean light paper unless theme or bg dictates otherwise
            bg = Color.FromArgb(255, 250, 251, 253);
            SlideStageCard.Background = new SolidColorBrush(bg);
        }
        else
        {
            SlideStageCard.Background = new SolidColorBrush(bg);
        }

        if (slide.HasRichVisuals)
        {
            SlideRichStage.Visibility = Visibility.Visible;
            SlideStructuredStage.Visibility = Visibility.Collapsed;
            RenderRichVisualCanvas(slide, stageW, stageH, bg, generation);
        }
        else
        {
            SlideRichStage.Visibility = Visibility.Collapsed;
            SlideRichBgImage.Source = null;
            SlideFidelityCanvas.Children.Clear();
            SlideStructuredStage.Visibility = Visibility.Visible;

            SlideStageTitle.Foreground = new SolidColorBrush(fg);
            SlideStageBody.Foreground = new SolidColorBrush(sub);
            SlideStageRightBody.Foreground = new SolidColorBrush(sub);
            SlideAccentRule.Background = new SolidColorBrush(accent);

            SlideStageTitle.Text = string.IsNullOrWhiteSpace(slide.Title) ? "Untitled Slide" : slide.Title;
            SlideStageBody.Text = LatexMathRenderer.RenderInlineTextWithMath(slide.Body);
            SlideStageRightBody.Text = LatexMathRenderer.RenderInlineTextWithMath(slide.RightColumn);

            var twoCol = slide.Layout == SlideLayoutKind.TwoColumn;
            SlideRightStageCol.Width = twoCol ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
            SlideEditRightCol.Width = twoCol ? new GridLength(1, GridUnitType.Star) : new GridLength(0);

            SlideStageTitle.FontSize = slide.Layout == SlideLayoutKind.TitleSlide ? 34 * _slidesZoom : 26 * _slidesZoom;
            SlideStageBody.FontSize = slide.Layout == SlideLayoutKind.EquationShowcase ? 20 * _slidesZoom : 16 * _slidesZoom;
        }

        SlideEditRightCol.Width = slide.Layout == SlideLayoutKind.TwoColumn && !slide.HasRichVisuals
            ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
        SlideStageFooter.Text = _slidesShowSlideNumbers
            ? $"{deck.FileName} · Slide {_activeSlideIndex + 1} of {deck.Slides.Count} · {Math.Round(_slidesZoom * 100)}%"
            : $"{deck.FileName} · {Math.Round(_slidesZoom * 100)}%";
        var slideA11y = $"Slide {_activeSlideIndex + 1}: {slide.Title}";
        AutomationProperties.SetName(SlideStageCard, slideA11y);
        AutomationProperties.SetName(SlideFidelityHost, slideA11y);

        if (syncInputs)
        {
            _slidesAssigning = true;
            SlideTitleInput.Text = slide.Title;
            SlideBodyInput.Text = slide.Body;
            SlideRightInput.Text = slide.RightColumn;
            SlidesNotesInput.Text = slide.Notes;
            SlidesLayoutCombo.SelectedIndex = (int)slide.Layout;
            _slidesAssigning = false;
        }

        var mediaNote = slide.ImageCount > 0 || slide.TableCount > 0
            ? $" · {slide.ImageCount} img, {slide.TableCount} tbl"
            : "";
        PageStatus.Text = _slidesDirty
            ? $"Slide {_activeSlideIndex + 1} / {deck.Slides.Count}{mediaNote} · ● Unsaved"
            : $"Slide {_activeSlideIndex + 1} / {deck.Slides.Count}{mediaNote}";
        RefreshCommands();
    }

    private void RenderRichVisualCanvas(PresentationSlide slide, double stageW, double stageH, Color slideBg, int generation)
    {
        SlideFidelityCanvas.Width = stageW;
        SlideFidelityCanvas.Height = stageH;
        SlideFidelityCanvas.Children.Clear();
        SlideRichBgImage.Source = null;

        if (slide.Background?.ImageBytes is { Length: > 0 } bgBytes)
        {
            _ = LoadImageBytesAsync(SlideRichBgImage, bgBytes, generation);
        }

        var fontScale = stageW / 720.0;
        var darkBg = PerceivedLuminance(slideBg) < 0.45;
        var defaultFg = darkBg ? Color.FromArgb(255, 241, 245, 249) : Color.FromArgb(255, 18, 24, 38);

        foreach (var el in slide.VisualElements)
        {
            var left = el.X * stageW;
            var top = el.Y * stageH;
            var w = Math.Max(8, el.W * stageW);
            var h = Math.Max(8, el.H * stageH);

            FrameworkElement? visual = el switch
            {
                SlideShapeElement shp => BuildShapeControl(shp, w, h),
                SlideImageElement img => BuildImageControl(img, w, h, generation),
                SlideTableElement tbl => BuildTableControl(tbl, w, h, fontScale),
                SlideTextElement txt => BuildTextBoxControl(txt, w, h, fontScale, slideBg, defaultFg),
                _ => null,
            };

            if (visual is null) continue;
            Canvas.SetLeft(visual, left);
            Canvas.SetTop(visual, top);
            SlideFidelityCanvas.Children.Add(visual);
        }
    }

    private static FrameworkElement BuildShapeControl(SlideShapeElement shp, double w, double h)
    {
        var fill = TryParseHexColor(shp.FillHex, out var fc) ? new SolidColorBrush(fc) : null;
        var stroke = TryParseHexColor(shp.StrokeHex, out var sc) ? new SolidColorBrush(sc) : null;

        if (shp.Geometry.Contains("ellipse", StringComparison.OrdinalIgnoreCase) ||
            shp.Geometry.Contains("oval", StringComparison.OrdinalIgnoreCase))
        {
            return new Ellipse
            {
                Width = w,
                Height = h,
                Fill = fill,
                Stroke = stroke,
                StrokeThickness = stroke is not null ? shp.StrokePt : 0,
            };
        }

        return new Border
        {
            Width = w,
            Height = h,
            Background = fill,
            BorderBrush = stroke,
            BorderThickness = stroke is not null ? new Thickness(shp.StrokePt) : new Thickness(0),
            CornerRadius = shp.Geometry.Contains("round", StringComparison.OrdinalIgnoreCase)
                ? new CornerRadius(Math.Min(16, Math.Min(w, h) * 0.15))
                : new CornerRadius(0),
        };
    }

    private FrameworkElement BuildImageControl(SlideImageElement img, double w, double h, int generation)
    {
        var image = new Image
        {
            Width = w,
            Height = h,
            Stretch = Stretch.Uniform,
        };
        AutomationProperties.SetName(image, string.IsNullOrWhiteSpace(img.AltText) ? img.FileName : img.AltText);
        _ = LoadImageBytesAsync(image, img.ImageBytes, generation);
        return image;
    }

    private static FrameworkElement BuildTableControl(SlideTableElement tbl, double w, double h, double fontScale)
    {
        var maxCols = Math.Max(1, tbl.Rows.Max(r => r.Count));
        var grid = new Grid { Width = w };
        for (var c = 0; c < maxCols; c++)
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var headerBg = new SolidColorBrush(Color.FromArgb(255, 30, 58, 138));
        var oddBg = new SolidColorBrush(Color.FromArgb(245, 248, 250, 252));
        var evenBg = new SolidColorBrush(Color.FromArgb(245, 226, 232, 240));
        var border = new SolidColorBrush(Color.FromArgb(200, 148, 163, 184));

        for (var r = 0; r < tbl.Rows.Count; r++)
        {
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var isHeader = tbl.HasHeaderRow && r == 0;
            for (var c = 0; c < maxCols; c++)
            {
                var cellText = c < tbl.Rows[r].Count ? tbl.Rows[r][c] : "";
                var cellBorder = new Border
                {
                    Background = isHeader ? headerBg : (r % 2 == 0 ? evenBg : oddBg),
                    BorderBrush = border,
                    BorderThickness = new Thickness(0, 0, c + 1 < maxCols ? 1 : 0, r + 1 < tbl.Rows.Count ? 1 : 0),
                    Padding = new Thickness(8, 5, 8, 5),
                    Child = new TextBlock
                    {
                        Text = LatexMathRenderer.RenderInlineTextWithMath(cellText),
                        FontSize = Math.Clamp(11.5 * fontScale, 10, 18),
                        FontWeight = isHeader ? FontWeights.SemiBold : FontWeights.Normal,
                        Foreground = new SolidColorBrush(isHeader
                            ? Color.FromArgb(255, 255, 255, 255)
                            : Color.FromArgb(255, 15, 23, 42)),
                        TextWrapping = TextWrapping.Wrap,
                        IsTextSelectionEnabled = true,
                    },
                };
                Grid.SetRow(cellBorder, r);
                Grid.SetColumn(cellBorder, c);
                grid.Children.Add(cellBorder);
            }
        }

        return new Border
        {
            Width = w,
            MinHeight = h,
            BorderBrush = border,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(6),
            Child = grid,
        };
    }

    private static FrameworkElement BuildTextBoxControl(
        SlideTextElement txt,
        double w,
        double h,
        double fontScale,
        Color slideBg,
        Color defaultFg)
    {
        var boxBgColor = TryParseHexColor(txt.FillHex, out var fc) ? fc : slideBg;
        var hasFill = TryParseHexColor(txt.FillHex, out _);
        var hasStroke = TryParseHexColor(txt.StrokeHex, out var sc);

        var stack = new StackPanel { Spacing = Math.Max(2, 3 * fontScale) };
        foreach (var para in txt.Paragraphs)
        {
            var tb = new TextBlock
            {
                TextWrapping = TextWrapping.Wrap,
                IsTextSelectionEnabled = true,
                Margin = new Thickness(para.IndentLevel * 14 * fontScale, 0, 0, 0),
                TextAlignment = para.Alignment switch
                {
                    "ctr" => TextAlignment.Center,
                    "r" => TextAlignment.Right,
                    _ => TextAlignment.Left,
                },
            };

            if (!string.IsNullOrEmpty(para.BulletPrefix))
            {
                var firstColor = para.Runs.FirstOrDefault()?.ColorHex;
                var col = ResolveContrastingColor(firstColor, boxBgColor, defaultFg);
                tb.Inlines.Add(new Run
                {
                    Text = para.BulletPrefix,
                    FontSize = Math.Clamp((para.Runs.FirstOrDefault()?.FontSizePt ?? 14) * fontScale * 0.88, 10, 56),
                    Foreground = new SolidColorBrush(col),
                });
            }

            foreach (var run in para.Runs)
            {
                var col = ResolveContrastingColor(run.ColorHex, boxBgColor, defaultFg);
                tb.Inlines.Add(new Run
                {
                    Text = LatexMathRenderer.RenderInlineTextWithMath(run.Text),
                    FontSize = Math.Clamp(run.FontSizePt * fontScale * 0.88, 10, 58),
                    FontWeight = run.Bold ? FontWeights.Bold : FontWeights.Normal,
                    FontStyle = run.Italic ? Windows.UI.Text.FontStyle.Italic : Windows.UI.Text.FontStyle.Normal,
                    Foreground = new SolidColorBrush(col),
                });
            }

            stack.Children.Add(tb);
        }

        return new Border
        {
            Width = w,
            MinHeight = h,
            Background = hasFill ? new SolidColorBrush(boxBgColor) : null,
            BorderBrush = hasStroke ? new SolidColorBrush(sc) : null,
            BorderThickness = hasStroke ? new Thickness(1) : new Thickness(0),
            CornerRadius = hasFill ? new CornerRadius(6) : new CornerRadius(0),
            Padding = new Thickness(6, 4, 6, 4),
            Child = stack,
        };
    }

    private async Task LoadImageBytesAsync(Image target, byte[] bytes, int generation)
    {
        if (bytes.Length == 0 || generation != _slideRenderGeneration) return;
        try
        {
            using var stream = new InMemoryRandomAccessStream();
            await stream.WriteAsync(bytes.AsBuffer());
            stream.Seek(0);
            if (generation != _slideRenderGeneration) return;
            var bmp = new BitmapImage();
            await bmp.SetSourceAsync(stream);
            if (generation == _slideRenderGeneration)
            {
                target.Source = bmp;
            }
        }
        catch { }
    }

    private static bool TryParseHexColor(string? hex6, out Color color)
    {
        color = default;
        if (hex6 is not { Length: 6 } || !hex6.All(Uri.IsHexDigit)) return false;
        color = Color.FromArgb(255,
            Convert.ToByte(hex6[..2], 16),
            Convert.ToByte(hex6[2..4], 16),
            Convert.ToByte(hex6[4..6], 16));
        return true;
    }

    private static double PerceivedLuminance(Color c) =>
        (0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B) / 255.0;

    private static Color ResolveContrastingColor(string? hex6, Color bgColor, Color fallback)
    {
        var chosen = TryParseHexColor(hex6, out var parsed) ? parsed : fallback;
        var lumDiff = Math.Abs(PerceivedLuminance(chosen) - PerceivedLuminance(bgColor));
        if (lumDiff < 0.18)
        {
            return PerceivedLuminance(bgColor) < 0.45
                ? Color.FromArgb(255, 241, 245, 249)
                : Color.FromArgb(255, 15, 23, 42);
        }
        return chosen;
    }

    private static (Color Bg, Color Fg, Color Sub, Color Accent) GetSlideThemeColors(DeckThemeKind theme) => theme switch
    {
        DeckThemeKind.EditorialLight => (Color.FromArgb(255, 248, 250, 252), Color.FromArgb(255, 15, 23, 42), Color.FromArgb(255, 51, 65, 85), Color.FromArgb(255, 37, 99, 235)),
        DeckThemeKind.CobaltGradient => (Color.FromArgb(255, 15, 23, 42), Color.FromArgb(255, 248, 250, 252), Color.FromArgb(255, 191, 219, 254), Color.FromArgb(255, 56, 189, 248)),
        DeckThemeKind.EmeraldMinimal => (Color.FromArgb(255, 12, 24, 22), Color.FromArgb(255, 236, 253, 245), Color.FromArgb(255, 167, 243, 208), Color.FromArgb(255, 16, 185, 129)),
        _ => (Color.FromArgb(255, 19, 24, 35), Color.FromArgb(255, 248, 250, 252), Color.FromArgb(255, 203, 213, 225), Color.FromArgb(255, 59, 130, 246)),
    };

    private void OnSlidesFilmstripSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_slidesAssigning || SlidesFilmstripList.SelectedIndex < 0) return;
        _activeSlideIndex = SlidesFilmstripList.SelectedIndex;
        RenderActiveSlide(syncInputs: true);
    }

    private void StepToSlide(int delta)
    {
        if (_activeDeck is not { Slides.Count: > 0 } deck) return;
        var next = _activeSlideIndex + delta;
        if (next < 0 || next >= deck.Slides.Count) return;
        _activeSlideIndex = next;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
        SlidesMainScroller.ChangeView(0, 0, null, disableAnimation: true);
        RefreshCommands();
    }

    private void OnSlidesWheelChanged(object sender, PointerRoutedEventArgs e)
    {
        if (_activeDocTool != ActiveDocTool.SlidesStudio || _activeDeck is not { Slides.Count: > 1 } || _slidesSorterView) return;
        if (IsInsideEditableTextBox(e.OriginalSource as DependencyObject)) return;

        var props = e.GetCurrentPoint(SlidesMainScroller).Properties;
        var delta = props.MouseWheelDelta;
        if (delta == 0) return;

        var shiftDown = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
        if (props.IsHorizontalMouseWheel || shiftDown)
        {
            var dir = props.IsHorizontalMouseWheel ? (delta > 0 ? 1 : -1) : (delta < 0 ? 1 : -1);
            if (TryConsumeSeamlessTurn(240))
            {
                StepToSlide(dir);
                e.Handled = true;
            }
            return;
        }

        if (delta < 0 && SlidesMainScroller.VerticalOffset >= SlidesMainScroller.ScrollableHeight - 2.0
            && TryConsumeSeamlessTurn(240))
        {
            StepToSlide(1);
            e.Handled = true;
        }
        else if (delta > 0 && SlidesMainScroller.VerticalOffset <= 2.0
            && TryConsumeSeamlessTurn(240))
        {
            StepToSlide(-1);
            e.Handled = true;
        }
    }

    private void OnSlidesSorterItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is not SlideFilmstripRow row) return;
        _activeSlideIndex = row.Index;
        _slidesSorterView = false;
        SlidesSorterToggleButton.IsChecked = false;
        SlidesNormalViewButton.IsChecked = true;
        SlidesSorterScroller.Visibility = Visibility.Collapsed;
        SlidesMainScroller.Visibility = Visibility.Visible;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
    }

    private void ToggleSlidesSorterView()
    {
        _slidesSorterView = !_slidesSorterView;
        SlidesSorterToggleButton.IsChecked = _slidesSorterView;
        SlidesNormalViewButton.IsChecked = !_slidesSorterView;
        SlidesSorterScroller.Visibility = _slidesSorterView ? Visibility.Visible : Visibility.Collapsed;
        SlidesMainScroller.Visibility = _slidesSorterView ? Visibility.Collapsed : Visibility.Visible;
        if (_slidesSorterView) RefreshSlidesFilmstrip();
    }

    private void OnSlideContentChanged(object sender, TextChangedEventArgs args)
    {
        if (_slidesAssigning || _activeDeck is not { Slides.Count: > 0 } deck) return;
        var slide = deck.Slides[_activeSlideIndex];
        var nextTitle = SlideTitleInput.Text ?? "";
        var nextBody = SlideBodyInput.Text ?? "";
        var nextRight = SlideRightInput.Text ?? "";
        var nextNotes = SlidesNotesInput.Text ?? "";
        if (nextTitle == slide.Title && nextBody == slide.Body &&
            nextRight == slide.RightColumn && nextNotes == slide.Notes) return;

        PushSlidesUndo();
        slide.Title = nextTitle;
        slide.Body = nextBody;
        slide.RightColumn = nextRight;
        slide.Notes = nextNotes;

        if (slide.HasRichVisuals)
        {
            SyncTextInputsToVisualElements(slide);
        }

        _slidesDirty = true;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: false);
    }

    private static void SyncTextInputsToVisualElements(PresentationSlide slide)
    {
        var titleEl = slide.VisualElements.OfType<SlideTextElement>()
            .FirstOrDefault(t => t.PlaceholderType is "title" or "ctrTitle")
            ?? slide.VisualElements.OfType<SlideTextElement>().FirstOrDefault();

        if (titleEl is not null)
        {
            var idx = slide.VisualElements.IndexOf(titleEl);
            slide.VisualElements[idx] = titleEl with
            {
                Paragraphs = [new SlideParagraph([new SlideTextRun(slide.Title, 26, true, false, titleEl.Paragraphs.FirstOrDefault()?.Runs.FirstOrDefault()?.ColorHex)])],
            };
        }

        var bodyEl = slide.VisualElements.OfType<SlideTextElement>()
            .FirstOrDefault(t => t != titleEl && t.PlaceholderType is "body" or "subTitle")
            ?? slide.VisualElements.OfType<SlideTextElement>().FirstOrDefault(t => t != titleEl);

        if (bodyEl is not null)
        {
            var idx = slide.VisualElements.IndexOf(bodyEl);
            var existingColor = bodyEl.Paragraphs.FirstOrDefault()?.Runs.FirstOrDefault()?.ColorHex;
            var newParas = slide.Body.Replace("\r\n", "\n").Split('\n')
                .Select(line => new SlideParagraph([new SlideTextRun(line, 15, false, false, existingColor)]))
                .ToList();
            slide.VisualElements[idx] = bodyEl with { Paragraphs = newParas };
        }
    }

    private async Task InsertImageOntoSlideAsync()
    {
        if (_activeDeck is not { Slides.Count: > 0 } deck) return;
        string? path;
        try { path = await DocumentPicker.PickImageAsync(AppWindow.Id, _lifetime.Token); }
        catch { return; }
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return;

        var info = new FileInfo(path);
        if (info.Length <= 0 || info.Length > 8 * 1024 * 1024)
        {
            ShowIssue("Image file is empty or exceeds the 8 MB limit.");
            return;
        }

        var bytes = await File.ReadAllBytesAsync(path, _lifetime.Token);
        PushSlidesUndo();
        var slide = deck.Slides[_activeSlideIndex];
        PromoteStructuredSlideToRichCanvasIfNeeded(slide);
        var offset = (slide.ImageCount % 3) * 0.04;
        slide.VisualElements.Add(new SlideImageElement(
            0.50 + offset, 0.22 + offset, 0.44, 0.60,
            bytes, Path.GetFileName(path), Path.GetFileNameWithoutExtension(path)));
        _slidesDirty = true;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: false);
        SetStatus($"Inserted image {Path.GetFileName(path)}");
    }

    private void InsertTableOntoSlide()
    {
        if (_activeDeck is not { Slides.Count: > 0 } deck) return;
        PushSlidesUndo();
        var slide = deck.Slides[_activeSlideIndex];
        PromoteStructuredSlideToRichCanvasIfNeeded(slide);
        var rows = new List<IReadOnlyList<string>>
        {
            new[] { "Metric", "Baseline", "Target" },
            new[] { "Latency", "42 ms", "12 ms" },
            new[] { "Reliability", "99.5%", "99.99%" },
        };
        slide.VisualElements.Add(new SlideTableElement(0.08, 0.56, 0.84, 0.30, rows, HasHeaderRow: true));
        _slidesDirty = true;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: false);
        SetStatus("Inserted 3×3 table onto slide");
    }

    private void PromoteStructuredSlideToRichCanvasIfNeeded(PresentationSlide slide)
    {
        if (slide.HasRichVisuals || _activeDeck is null) return;
        var (bg, fg, sub, _) = GetSlideThemeColors(_activeDeck.Theme);
        string ToHex(Color c) => $"{c.R:X2}{c.G:X2}{c.B:X2}";

        slide.Background = new SlideBackground(ToHex(bg));
        slide.VisualElements.Add(new SlideTextElement(0.06, 0.06, 0.88, 0.14, null, null,
            [new SlideParagraph([new SlideTextRun(slide.Title, 28, true, false, ToHex(fg))])], "title"));

        if (!string.IsNullOrWhiteSpace(slide.Body))
        {
            var paras = slide.Body.Replace("\r\n", "\n").Split('\n')
                .Select(line => new SlideParagraph([new SlideTextRun(line, 15, false, false, ToHex(sub))]))
                .ToList();
            slide.VisualElements.Add(new SlideTextElement(0.06, 0.22, string.IsNullOrWhiteSpace(slide.RightColumn) ? 0.88 : 0.42, 0.42,
                null, null, paras, "body"));
        }
    }

    private void OnSlidesLayoutChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_slidesAssigning || _activeDeck is not { Slides.Count: > 0 } deck || SlidesLayoutCombo.SelectedIndex < 0) return;
        var chosen = (SlideLayoutKind)SlidesLayoutCombo.SelectedIndex;
        if (deck.Slides[_activeSlideIndex].Layout == chosen) return;
        PushSlidesUndo();
        deck.Slides[_activeSlideIndex].Layout = chosen;
        _slidesDirty = true;
        RenderActiveSlide(syncInputs: false);
    }

    private void OnSlidesThemeChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_slidesAssigning || _activeDeck is not { } deck || SlidesThemeCombo.SelectedIndex < 0) return;
        var chosen = (DeckThemeKind)SlidesThemeCombo.SelectedIndex;
        if (deck.Theme == chosen) return;
        PushSlidesUndo();
        deck.Theme = chosen;
        _slidesDirty = true;
        RenderActiveSlide(syncInputs: false);
    }

    private void AddNewSlide()
    {
        if (_activeDeck is not { } deck) return;
        PushSlidesUndo();
        deck.Slides.Insert(_activeSlideIndex + 1, new PresentationSlide(
            $"Slide {deck.Slides.Count + 1}",
            "• Key point one\n• Key point two",
            notes: ""));
        _activeSlideIndex++;
        _slidesDirty = true;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
    }

    private void DuplicateCurrentSlide()
    {
        if (_activeDeck is not { Slides.Count: > 0 } deck) return;
        PushSlidesUndo();
        deck.Slides.Insert(_activeSlideIndex + 1, deck.Slides[_activeSlideIndex].Clone());
        _activeSlideIndex++;
        _slidesDirty = true;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
    }

    private void MoveCurrentSlide(int delta)
    {
        if (_activeDeck is not { } deck) return;
        var next = _activeSlideIndex + delta;
        if (next < 0 || next >= deck.Slides.Count) return;
        PushSlidesUndo();
        (deck.Slides[_activeSlideIndex], deck.Slides[next]) = (deck.Slides[next], deck.Slides[_activeSlideIndex]);
        _activeSlideIndex = next;
        _slidesDirty = true;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
    }

    private void DeleteCurrentSlide()
    {
        if (_activeDeck is not { Slides.Count: > 1 } deck) return;
        PushSlidesUndo();
        deck.Slides.RemoveAt(_activeSlideIndex);
        _activeSlideIndex = Math.Clamp(_activeSlideIndex, 0, deck.Slides.Count - 1);
        _slidesDirty = true;
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
    }

    private void ApplySlideThemePreset(int index)
    {
        if (_activeDeck is null) return;
        SlidesThemeCombo.SelectedIndex = Math.Clamp(index, 0, 3);
    }

    private void ToggleSlidesEditPanel()
    {
        _slidesEditVisible = !_slidesEditVisible;
        SlidesEditToggleButton.IsChecked = _slidesEditVisible;
        SlideEditFields.Visibility = _slidesEditVisible && !_slidesPresenting ? Visibility.Visible : Visibility.Collapsed;
    }

    private void ToggleSlidesNotesPanel()
    {
        _slidesNotesVisible = !_slidesNotesVisible;
        SlidesNotesToggleButton.IsChecked = _slidesNotesVisible;
        SlidesNotesInput.Visibility = _slidesNotesVisible && !_slidesPresenting ? Visibility.Visible : Visibility.Collapsed;
    }

    private void SetSlidesPresentMode(bool enable, bool fromStart = false)
    {
        if (_activeDocTool != ActiveDocTool.SlidesStudio || _activeDeck is null) return;
        if (enable && _slidesSorterView)
        {
            _slidesSorterView = false;
            SlidesSorterToggleButton.IsChecked = false;
            SlidesNormalViewButton.IsChecked = true;
            SlidesSorterScroller.Visibility = Visibility.Collapsed;
            SlidesMainScroller.Visibility = Visibility.Visible;
        }
        if (enable && fromStart)
        {
            _activeSlideIndex = 0;
            RefreshSlidesFilmstrip();
        }
        _slidesPresenting = enable;
        ApplySlidesRibbonVisuals();
        SlidesFilmstripBorder.Visibility = enable ? Visibility.Collapsed : Visibility.Visible;
        SlidesFilmstripCol.Width = enable ? new GridLength(0) : new GridLength(216);
        SlideEditFields.Visibility = !enable && _slidesEditVisible ? Visibility.Visible : Visibility.Collapsed;
        SlidesNotesInput.Visibility = !enable && _slidesNotesVisible ? Visibility.Visible : Visibility.Collapsed;
        SlidesPresentHud.Visibility = enable ? Visibility.Visible : Visibility.Collapsed;
        UpdateUnifiedStatusBar();

        if (enable)
        {
            _presentStartedAt = DateTimeOffset.UtcNow;
            UpdatePresentTimerLabel();
            _presentTimer ??= DispatcherQueue.CreateTimer();
            _presentTimer.Interval = TimeSpan.FromSeconds(1);
            _presentTimer.Tick -= OnPresentTimerTick;
            _presentTimer.Tick += OnPresentTimerTick;
            _presentTimer.Start();
        }
        else
        {
            _presentTimer?.Stop();
        }

        SetFullScreen(enable);
        RenderActiveSlide(syncInputs: enable && fromStart);
        RefreshCommands();
    }

    private void OnPresentTimerTick(DispatcherQueueTimer sender, object args) => UpdatePresentTimerLabel();

    private void UpdatePresentTimerLabel()
    {
        if (!_slidesPresenting) return;
        var elapsed = DateTimeOffset.UtcNow - _presentStartedAt;
        SlidesPresentTimerLabel.Text = $"{(int)elapsed.TotalMinutes:00}:{elapsed.Seconds:00}";
    }

    private void StepPresentationSlide(int delta)
    {
        if (_activeDeck is not { Slides.Count: > 0 } deck) return;
        _activeSlideIndex = Math.Clamp(_activeSlideIndex + delta, 0, deck.Slides.Count - 1);
        RefreshSlidesFilmstrip();
        RenderActiveSlide(syncInputs: true);
    }

    private async Task SaveSlidesAsync(bool saveAs)
    {
        if (_activeDeck is not { } deck) return;
        var target = _slidesFilePath;
        var curExt = string.IsNullOrEmpty(target) ? ".pptx" : Path.GetExtension(target).ToLowerInvariant();
        var supportsInPlaceSave = curExt is ".pptx" or ".ppsx" or ".odp" or ".fodp";

        if (saveAs || string.IsNullOrEmpty(target) || !supportsInPlaceSave)
        {
            var baseName = string.IsNullOrEmpty(target) ? "Presentation" : Path.GetFileNameWithoutExtension(target);
            target = await DocumentPicker.PickSaveFileWithChoicesAsync(
                AppWindow.Id,
                baseName,
                [
                    ("PowerPoint Presentation (.pptx)", ".pptx"),
                    ("OpenDocument Presentation (.odp)", ".odp"),
                    ("Flat OpenDocument Deck (.fodp)", ".fodp"),
                    ("PowerPoint Show (.ppsx)", ".ppsx"),
                    ("PDF Presentation (.pdf)", ".pdf"),
                ],
                _lifetime.Token);
            if (string.IsNullOrEmpty(target)) return;
        }

        var outExt = Path.GetExtension(target).ToLowerInvariant();
        if (outExt == ".pdf")
        {
            await ExportSlidesPdfToPathAsync(deck, target);
            ShowMakawToast($"Exported PDF: {Path.GetFileName(target)}");
            SetStatus($"Exported PDF deck: {Path.GetFileName(target)}");
            return;
        }
        await Task.Run(() =>
        {
            switch (outExt)
            {
                case ".odp": OdfDocumentService.SaveOdp(target, deck, isTemplate: false); break;
                case ".otp": OdfDocumentService.SaveOdp(target, deck, isTemplate: true); break;
                case ".fodp": OdfDocumentService.SaveFodp(target, deck); break;
                default: PptxDeckWriter.SavePptx(target, deck); break;
            }
        });
        _slidesFilePath = target;
        _activeExtraDocPath = target;
        _slidesDirty = false;
        var name = Path.GetFileName(target);
        deck.FileName = name;
        ReaderTitle.Text = name;
        Title = $"{_shellTitle} — {name}";
        RenderActiveSlide(syncInputs: false);
        SetStatus($"Saved {name}");
    }

    private async Task ExportSlidesOdpAsync()
    {
        if (_activeDeck is not { } deck) return;
        var baseName = Path.GetFileNameWithoutExtension(_slidesFilePath ?? deck.FileName);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "OpenDocument Presentation (.odp)", ".odp", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;
        await Task.Run(() => OdfDocumentService.SaveOdp(target, deck, isTemplate: false));
        SetStatus($"Exported ODP deck: {Path.GetFileName(target)}");
    }

    private async Task ExportSlidesPdfAsync()
    {
        if (_activeDeck is not { } deck) return;
        var baseName = Path.GetFileNameWithoutExtension(_slidesFilePath ?? deck.FileName);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "PDF Deck (.pdf)", ".pdf", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        await ExportSlidesPdfToPathAsync(deck, target);
        SetStatus($"Exported PDF deck: {Path.GetFileName(target)}");
    }

    private async Task ExportSlidesPdfToPathAsync(PresentationDeck deck, string target)
    {
        var baseName = Path.GetFileNameWithoutExtension(target);
        var (bg, fg, sub, accent) = GetSlideThemeColors(deck.Theme);
        static string Rgb(Color c) => $"{c.R / 255.0:0.00} {c.G / 255.0:0.00} {c.B / 255.0:0.00}";
        var pages = deck.Slides.Select(s =>
        {
            var sBg = bg;
            if (s.Background?.SolidHex is { Length: 6 } hex && TryParseHexColor(hex, out var parsedBg)) sBg = parsedBg;
            var isDark = PerceivedLuminance(sBg) < 0.45;
            var sFg = isDark ? Color.FromArgb(255, 248, 250, 252) : Color.FromArgb(255, 15, 23, 42);
            var sSub = isDark ? Color.FromArgb(255, 203, 213, 225) : Color.FromArgb(255, 51, 65, 85);
            return new SlideExportPage(
                s.Title,
                s.Body,
                s.RightColumn,
                isDark,
                Rgb(accent),
                Rgb(sBg),
                Rgb(sFg),
                Rgb(sSub));
        }).ToArray();

        await Task.Run(() => SimplePdfExporter.ExportSlidesPdf(target, baseName, pages));
    }
}
