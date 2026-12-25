using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private string _docsRibbonTab = "Home";
    private bool _docsRibbonCollapsed;

    private string _sheetsRibbonTab = "Home";
    private bool _sheetsRibbonCollapsed;

    private string _slidesRibbonTab = "Home";
    private bool _slidesRibbonCollapsed;

    private string _latexRibbonTab = "Home";
    private bool _latexRibbonCollapsed;

    private string _pdfRibbonTab = "Home";
    private bool _pdfRibbonCollapsed;

    private static void ApplyGroupedRibbon(
        bool activeToolVisible,
        string activeTab,
        bool collapsed,
        FrameworkElement ribbonBar,
        Button collapseButton,
        params (string TabKey, ToggleButton TabButton, FrameworkElement Panel)[] tabs)
    {
        foreach (var (key, btn, panel) in tabs)
        {
            var isCurrent = key == activeTab;
            btn.IsChecked = !collapsed && isCurrent;
            panel.Visibility = isCurrent ? Visibility.Visible : Visibility.Collapsed;
        }

        ribbonBar.Visibility = activeToolVisible && !collapsed ? Visibility.Visible : Visibility.Collapsed;
        var glyph = collapsed ? "\uE70D" : "\uE70E";
        if (collapseButton.Content is FontIcon icon)
        {
            icon.Glyph = glyph;
        }
        else
        {
            collapseButton.Content = new FontIcon { Glyph = glyph, FontSize = 11 };
        }
    }

    private static void SelectRibbonTab(
        ref string currentTab,
        ref bool collapsed,
        string requestedTab,
        bool toggleCollapseIfSame,
        Action applyVisuals)
    {
        if (toggleCollapseIfSame && currentTab == requestedTab)
        {
            collapsed = !collapsed;
        }
        else
        {
            currentTab = requestedTab;
            collapsed = false;
        }
        applyVisuals();
    }

    // ---- 1. Makaw Docs Ribbon (Home | Insert | Layout | View) ----
    private void OnDocsRibbonTabClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized || sender is not FrameworkElement { Tag: string tab }) return;
        SelectDocsRibbonTab(tab, toggleCollapseIfSame: true);
    }

    private void OnDocsRibbonCollapseClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized) return;
        _docsRibbonCollapsed = !_docsRibbonCollapsed;
        ApplyDocsRibbonVisuals();
    }

    private void SelectDocsRibbonTab(string tab, bool toggleCollapseIfSame = true) =>
        SelectRibbonTab(ref _docsRibbonTab, ref _docsRibbonCollapsed, tab, toggleCollapseIfSame, ApplyDocsRibbonVisuals);

    private void ApplyDocsRibbonVisuals() => ApplyGroupedRibbon(
        _activeDocTool == ActiveDocTool.DocsStudio,
        _docsRibbonTab,
        _docsRibbonCollapsed,
        DocsStudioBar,
        DocsRibbonCollapseButton,
        ("Home", DocsRibbonTabHome, DocsRibbonHomePanel),
        ("Insert", DocsRibbonTabInsert, DocsRibbonInsertPanel),
        ("Layout", DocsRibbonTabLayout, DocsRibbonLayoutPanel),
        ("View", DocsRibbonTabView, DocsRibbonViewPanel));

    // ---- 2. Makaw Sheets Ribbon (Home | Insert | Formulas | Data | View) ----
    private void OnSheetsRibbonTabClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized || sender is not FrameworkElement { Tag: string tab }) return;
        SelectSheetsRibbonTab(tab, toggleCollapseIfSame: true);
    }

    private void OnSheetsRibbonCollapseClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized) return;
        _sheetsRibbonCollapsed = !_sheetsRibbonCollapsed;
        ApplySheetsRibbonVisuals();
    }

    private void SelectSheetsRibbonTab(string tab, bool toggleCollapseIfSame = true) =>
        SelectRibbonTab(ref _sheetsRibbonTab, ref _sheetsRibbonCollapsed, tab, toggleCollapseIfSame, ApplySheetsRibbonVisuals);

    private void ApplySheetsRibbonVisuals() => ApplyGroupedRibbon(
        _activeDocTool == ActiveDocTool.SheetsStudio,
        _sheetsRibbonTab,
        _sheetsRibbonCollapsed,
        SheetsRibbonBar,
        SheetsRibbonCollapseButton,
        ("Home", SheetsRibbonTabHome, SheetsRibbonHomePanel),
        ("Insert", SheetsRibbonTabInsert, SheetsRibbonInsertPanel),
        ("Formulas", SheetsRibbonTabFormulas, SheetsRibbonFormulasPanel),
        ("Data", SheetsRibbonTabData, SheetsRibbonDataPanel),
        ("View", SheetsRibbonTabView, SheetsRibbonViewPanel));

    // ---- 3. Makaw Slides Ribbon (Home | Insert | Design | Slide Show | View) ----
    private void OnSlidesRibbonTabClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized || sender is not FrameworkElement { Tag: string tab }) return;
        SelectSlidesRibbonTab(tab, toggleCollapseIfSame: true);
    }

    private void OnSlidesRibbonCollapseClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized) return;
        _slidesRibbonCollapsed = !_slidesRibbonCollapsed;
        ApplySlidesRibbonVisuals();
    }

    private void SelectSlidesRibbonTab(string tab, bool toggleCollapseIfSame = true) =>
        SelectRibbonTab(ref _slidesRibbonTab, ref _slidesRibbonCollapsed, tab, toggleCollapseIfSame, ApplySlidesRibbonVisuals);

    private void ApplySlidesRibbonVisuals() => ApplyGroupedRibbon(
        _activeDocTool == ActiveDocTool.SlidesStudio && !_slidesPresenting,
        _slidesRibbonTab,
        _slidesRibbonCollapsed,
        SlidesStudioBar,
        SlidesRibbonCollapseButton,
        ("Home", SlidesRibbonTabHome, SlidesRibbonHomePanel),
        ("Insert", SlidesRibbonTabInsert, SlidesRibbonInsertPanel),
        ("Design", SlidesRibbonTabDesign, SlidesRibbonDesignPanel),
        ("SlideShow", SlidesRibbonTabShow, SlidesRibbonShowPanel),
        ("View", SlidesRibbonTabView, SlidesRibbonViewPanel));

    // ---- 4. Makaw LaTeX Ribbon (Home | Math | Environments | Build | View) ----
    private void OnLatexRibbonTabClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized || sender is not FrameworkElement { Tag: string tab }) return;
        SelectLatexRibbonTab(tab, toggleCollapseIfSame: true);
    }

    private void OnLatexRibbonCollapseClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized) return;
        _latexRibbonCollapsed = !_latexRibbonCollapsed;
        ApplyLatexRibbonVisuals();
    }

    private void SelectLatexRibbonTab(string tab, bool toggleCollapseIfSame = true) =>
        SelectRibbonTab(ref _latexRibbonTab, ref _latexRibbonCollapsed, tab, toggleCollapseIfSame, ApplyLatexRibbonVisuals);

    private void ApplyLatexRibbonVisuals() => ApplyGroupedRibbon(
        _activeDocTool == ActiveDocTool.LatexStudio,
        _latexRibbonTab,
        _latexRibbonCollapsed,
        LatexStudioBar,
        LatexRibbonCollapseButton,
        ("Home", LatexRibbonTabHome, LatexRibbonHomePanel),
        ("Math", LatexRibbonTabMath, LatexRibbonMathPanel),
        ("Environments", LatexRibbonTabEnv, LatexRibbonEnvPanel),
        ("Build", LatexRibbonTabBuild, LatexRibbonBuildPanel),
        ("View", LatexRibbonTabView, LatexRibbonViewPanel));

    // ---- 5. Makaw PDF Ribbon (Home | Annotate | View) ----
    private void OnPdfRibbonTabClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized || sender is not FrameworkElement { Tag: string tab }) return;
        SelectPdfRibbonTab(tab, toggleCollapseIfSame: true);
    }

    private void OnPdfRibbonCollapseClick(object sender, RoutedEventArgs e)
    {
        if (!_initialized) return;
        _pdfRibbonCollapsed = !_pdfRibbonCollapsed;
        ApplyPdfRibbonVisuals();
    }

    private void SelectPdfRibbonTab(string tab, bool toggleCollapseIfSame = true) =>
        SelectRibbonTab(ref _pdfRibbonTab, ref _pdfRibbonCollapsed, tab, toggleCollapseIfSame, ApplyPdfRibbonVisuals);

    private void ApplyPdfRibbonVisuals()
    {
        ApplyGroupedRibbon(
            _activeDocTool is ActiveDocTool.Pdf or ActiveDocTool.DocxLegacy,
            _pdfRibbonTab,
            _pdfRibbonCollapsed,
            PdfRibbonBar,
            PdfRibbonCollapseButton,
            ("Home", PdfRibbonTabHome, PdfRibbonHomePanel),
            ("Annotate", PdfRibbonTabAnnotate, PdfRibbonAnnotatePanel),
            ("View", PdfRibbonTabView, PdfRibbonViewPanel));
        if (_initialized) UpdateTitleNavigation();
    }

    // ---- Unified Single Bottom Status Bar Coordinator ----
    private void UpdateUnifiedStatusBar()
    {
        if (!_initialized) return;

        var hideBar = _isFullScreen ||
                      IsVideoStageOpen ||
                      IsEchoStageOpen ||
                      IsPhotoStageOpen ||
                      (_panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SlidesStudio && _slidesPresenting);
        ShellStatusBar.Visibility = hideBar ? Visibility.Collapsed : Visibility.Visible;
        if (hideBar) return;

        var isDocsOpen = _panel == ShellPanel.Reader && !_showingDocsLibrary &&
                         (_reader.Current is not null || _activeExtraDocPath is not null);

        StatusHomeStrip.Visibility = Visibility.Collapsed;
        StatusBrowserStrip.Visibility = Visibility.Collapsed;
        StatusDocsLibStrip.Visibility = Visibility.Collapsed;
        StatusDocsStrip.Visibility = Visibility.Collapsed;
        StatusSheetsStrip.Visibility = Visibility.Collapsed;
        StatusSlidesStrip.Visibility = Visibility.Collapsed;
        StatusLatexStrip.Visibility = Visibility.Collapsed;
        StatusPdfStrip.Visibility = Visibility.Collapsed;
        StatusEpubStrip.Visibility = Visibility.Collapsed;
        StatusTextStrip.Visibility = Visibility.Collapsed;
        StatusStudioStrip.Visibility = Visibility.Collapsed;
        PageStatus.Visibility = Visibility.Collapsed;

        switch (_panel)
        {
            case ShellPanel.Browser:
                StatusBrowserStrip.Visibility = Visibility.Visible;
                break;

            case ShellPanel.Studio:
                StatusStudioStrip.Visibility = Visibility.Visible;
                var codeColsVis = _terminalStandaloneMode ? Visibility.Collapsed : Visibility.Visible;
                StudioLspStatusText.Visibility = codeColsVis;
                StudioProblemsButton.Visibility = codeColsVis;
                StudioEditorModeButton.Visibility = codeColsVis;
                StudioWrapStatusButton.Visibility = codeColsVis;
                if (_terminalStandaloneMode) StudioBufferState.Text = "Makaw Shell · Standalone Terminal";
                else UpdateStudioEditorState();
                break;

            case ShellPanel.Reader when _unified && !isDocsOpen:
                StatusDocsLibStrip.Visibility = Visibility.Visible;
                break;

            case ShellPanel.Reader when isDocsOpen:
                switch (_activeDocTool)
                {
                    case ActiveDocTool.DocsStudio:
                        StatusDocsStrip.Visibility = Visibility.Visible;
                        break;
                    case ActiveDocTool.SheetsStudio:
                        StatusSheetsStrip.Visibility = Visibility.Visible;
                        PageStatus.Visibility = Visibility.Visible;
                        break;
                    case ActiveDocTool.SlidesStudio:
                        StatusSlidesStrip.Visibility = Visibility.Visible;
                        PageStatus.Visibility = Visibility.Visible;
                        break;
                    case ActiveDocTool.LatexStudio:
                        StatusLatexStrip.Visibility = Visibility.Visible;
                        break;
                    case ActiveDocTool.Epub:
                        StatusEpubStrip.Visibility = Visibility.Visible;
                        break;
                    case ActiveDocTool.Text:
                        StatusTextStrip.Visibility = Visibility.Visible;
                        break;
                    default:
                        StatusPdfStrip.Visibility = Visibility.Visible;
                        PageStatus.Visibility = Visibility.Visible;
                        break;
                }
                break;

            default:
                StatusHomeStrip.Visibility = Visibility.Visible;
                break;
        }
    }
}
