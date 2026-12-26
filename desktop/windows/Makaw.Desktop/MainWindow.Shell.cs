using Makaw.Desktop.Application;
using Makaw.Desktop.Domain;
using Microsoft.UI;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.System;
using Windows.UI;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private bool _isFullScreen;
    private bool _sidebarAutoCompactOverride;
    private bool _paletteOpen;
    private Control? _paletteReturnFocus;
    private PaletteItem[] _filteredPaletteItems = [];
    private readonly SolidColorBrush _transparentBrush = new(Colors.Transparent);

    public sealed record PaletteItem(string Glyph, string Title, string Subtitle, string Shortcut, Action Run);

    private bool IsAutoFocusPanel(ShellPanel panel) => panel is ShellPanel.Browser or ShellPanel.Studio or ShellPanel.Gallery || IsMediaStageOpen;

    private bool IsSidebarEffectivelyExpanded()
    {
        if (_isFullScreen || Root.ActualWidth < 1000) return false;
        if (IsAutoFocusPanel(_panel) && !_sidebarAutoCompactOverride) return false;
        return _sidebarExpanded;
    }

    private void InitializeShellChrome()
    {
        var logoPath = Path.Combine(AppContext.BaseDirectory, "Assets", "MakawLogo.png");
        if (File.Exists(logoPath))
        {
            BrandLogoImage.Source = new BitmapImage(new Uri(logoPath));
        }
        Makaw.Desktop.Platform.StartupTrace.Mark("chrome.afterLogo");

        if (MicaController.IsSupported())
        {
            SystemBackdrop = new MicaBackdrop { Kind = MicaKind.BaseAlt };
        }
        Makaw.Desktop.Platform.StartupTrace.Mark("chrome.afterMica");

        ExtendsContentIntoTitleBar = true;
        SetTitleBar(TitleBarDragRegion);
        Makaw.Desktop.Platform.StartupTrace.Mark("chrome.afterTitleBar");

        if (AppWindowTitleBar.IsCustomizationSupported())
        {
            ApplyTitleBarTheme();
        }
        Makaw.Desktop.Platform.StartupTrace.Mark("chrome.afterTitleColors");

        Root.ActualThemeChanged += (_, _) => ApplyTitleBarTheme();
        Root.PreviewKeyDown += OnShellPreviewKeyDown;
    }

    private void ApplyTitleBarTheme()
    {
        if (!AppWindowTitleBar.IsCustomizationSupported()) return;
        _titleBarThemeApplied = true;
        var dark = Root.ActualTheme == ElementTheme.Dark;
        var bar = AppWindow.TitleBar;
        bar.ButtonBackgroundColor = Colors.Transparent;
        bar.ButtonInactiveBackgroundColor = Colors.Transparent;
        bar.ButtonForegroundColor = dark ? Color.FromArgb(255, 243, 243, 243) : Color.FromArgb(255, 28, 28, 28);
        bar.ButtonHoverForegroundColor = dark ? Colors.White : Colors.Black;
        bar.ButtonHoverBackgroundColor = dark ? Color.FromArgb(24, 255, 255, 255) : Color.FromArgb(16, 0, 0, 0);
        bar.ButtonPressedBackgroundColor = dark ? Color.FromArgb(38, 255, 255, 255) : Color.FromArgb(26, 0, 0, 0);
        bar.ButtonInactiveForegroundColor = dark ? Color.FromArgb(255, 160, 160, 160) : Color.FromArgb(255, 120, 120, 120);
        SyncStudioMonacoOptions();
    }

    private void UpdateTitleBarInsets()
    {
        if (!AppWindowTitleBar.IsCustomizationSupported() || _isFullScreen) return;
        var scale = Math.Max(Root.XamlRoot?.RasterizationScale ?? 1.0, 1.0);
        var rightInset = AppWindow.TitleBar.RightInset / scale;
        if (rightInset > 0)
        {
            CaptionButtonsSpacer.Width = new GridLength(Math.Max(136, Math.Ceiling(rightInset)));
        }
    }

    private Control[] RegisterShellCommands()
    {
        if (_unified) ToolSwitcherPill.Visibility = Visibility.Visible;
        Add("NavigateBack", NavigateBackStep, CanNavigateBack);
        Add("CommandPalette", ToggleCommandPalette, () => _initialized && !_closing && !_studioClosePrompt, VirtualKey.K);
        Add("FullScreen", ToggleFullScreen, () => _initialized && !_closing && !_studioClosePrompt, VirtualKey.F11, VirtualKeyModifiers.None);
        return [CommandPaletteMenu, CommandPaletteButton, FullScreenMenu, FullScreenButton, FullScreenExitButton,
            ToggleDetailsTitleButton, RailToggleButton, BrandHomeButton, TitleBackButton];
    }

    private (string Label, Action Run)? GetBackNavigationStep()
    {
        if (!_unified) return null;
        if (_panel == ShellPanel.Music && _activeVideo is not null) return ("Cinema", CloseVideoPlayer);
        if (_panel == ShellPanel.Music && _echoStageOpen) return ("Echo", () => SetEchoNowPlayingStage(false));
        if (_panel == ShellPanel.Gallery && _activePhoto is not null) return ("Iris", ClosePhotoLightbox);
        if (_panel == ShellPanel.Reader && !_showingDocsLibrary && (_reader.Current is not null || _activeExtraDocPath is not null))
            return ("Folio", ShowDocumentsLibrary);
        if (_panel == ShellPanel.Reader && _showingDocsLibrary && _docsLibraryListing?.Parent is { } docParent)
            return ("Up", () => OpenDocumentsLibraryFolder(docParent, _docsLibraryListing.Root));
        if (_panel == ShellPanel.Files && _folder?.Parent is { } folderParent)
            return ("Up", () => StartFolderRead(_folder.Root, folderParent, _folder.Path));
        if (_panel == ShellPanel.Files) return ("Folio", ShowDocumentsLibrary);
        if (_panel == ShellPanel.Studio && _terminalOriginPanel is { } origin && origin != ShellPanel.Studio)
        {
            var label = origin switch
            {
                ShellPanel.Home => "Perch",
                ShellPanel.Reader => "Folio",
                ShellPanel.Music => "Lounge",
                ShellPanel.Browser => "Compass",
                ShellPanel.Gallery => "Iris",
                _ => origin.ToString(),
            };
            return (label, () => { var target = origin; _terminalOriginPanel = null; ShowPanel(target); });
        }
        return null;
    }

    private bool CanNavigateBack() => _unified && CanWork && !_studioClosePrompt && GetBackNavigationStep() is not null;

    private void NavigateBackStep() => GetBackNavigationStep()?.Run();

    private void UpdateTitleNavigation()
    {
        var isHome = _panel == ShellPanel.Home;
        var isBrowser = _panel == ShellPanel.Browser;
        var isMedia = _panel == ShellPanel.Music;
        var isGallery = _panel == ShellPanel.Gallery;
        var isStudio = _panel == ShellPanel.Studio;
        var isDocsLib = _panel == ShellPanel.Reader && _showingDocsLibrary;
        var isDocsOpen = _panel == ShellPanel.Reader && !_showingDocsLibrary &&
                         (_reader.Current is not null || _activeExtraDocPath is not null);
        var isDocsChild = isDocsOpen && _activeDocTool == ActiveDocTool.DocsStudio;
        var isPdfChild = isDocsOpen && _activeDocTool == ActiveDocTool.Pdf;
        var isBooksChild = isDocsOpen && _activeDocTool == ActiveDocTool.Epub;
        var isSheetsChild = isDocsOpen && _activeDocTool == ActiveDocTool.SheetsStudio;
        var isSlidesChild = isDocsOpen && _activeDocTool == ActiveDocTool.SlidesStudio;
        var isLatexChild = isDocsOpen && _activeDocTool == ActiveDocTool.LatexStudio;
        var isTextChild = isDocsOpen && _activeDocTool == ActiveDocTool.Text;
        var isSpecialChild = isDocsOpen && _activeDocTool is ActiveDocTool.Archive or ActiveDocTool.SpecialViewer;
        var isLegacyDocChild = isDocsOpen && !isDocsChild && !isPdfChild && !isBooksChild &&
                               !isSheetsChild && !isSlidesChild && !isLatexChild && !isTextChild && !isSpecialChild;

        var isEchoLib = isMedia && _mediaSection == MediaSection.Music && !_echoStageOpen;
        var isEchoPlayer = isMedia && _echoStageOpen;
        var isCinemaLib = isMedia && _mediaSection == MediaSection.Video && !IsVideoStageOpen;
        HomeMenuBar.Visibility = _unified && isHome && !_isFullScreen ? Visibility.Visible : Visibility.Collapsed;
        BrowserTabStrip.Visibility = isBrowser && !_isFullScreen ? Visibility.Visible : Visibility.Collapsed;
        EchoLibraryTitleBar.Visibility = _unified && isEchoLib && !_isFullScreen ? Visibility.Visible : Visibility.Collapsed;
        EchoPlayerTitleBar.Visibility = _unified && isEchoPlayer && !_isFullScreen ? Visibility.Visible : Visibility.Collapsed;
        CinemaLibraryTitleBar.Visibility = _unified && isCinemaLib && !_isFullScreen ? Visibility.Visible : Visibility.Collapsed;
        MediaAppTitleBar.Visibility = _unified && IsVideoStageOpen && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        GalleryTitleHeader.Visibility = _unified && isGallery && !IsPhotoStageOpen && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        PhotoAppTitleBar.Visibility = _unified && IsPhotoStageOpen && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        DocsLibTitleHeader.Visibility = _unified && isDocsLib && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        DocsAppTitleBar.Visibility = _unified && isDocsChild && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        PdfAppTitleBar.Visibility = _unified && isPdfChild && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        BooksAppTitleBar.Visibility = _unified && isBooksChild && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        SheetsAppTitleBar.Visibility = _unified && isSheetsChild && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        SlidesAppTitleBar.Visibility = _unified && isSlidesChild && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        LatexAppTitleBar.Visibility = _unified && isLatexChild && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        TextAppTitleBar.Visibility = _unified && isTextChild && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        SpecialAppTitleBar.Visibility = _unified && isSpecialChild && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        ChildDocTitleBar.Visibility = _unified && isLegacyDocChild && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        StudioTitleHeader.Visibility = _unified && isStudio && !_isFullScreen
            ? Visibility.Visible : Visibility.Collapsed;
        if (isStudio && _unified)
        {
            var standalone = _terminalStandaloneMode;
            StudioFileMenu.Visibility = StudioEditMenu.Visibility = StudioViewMenu.Visibility =
                StudioGitMenu.Visibility = StudioRunMenu.Visibility = StudioProjectPillBorder.Visibility =
                    standalone ? Visibility.Collapsed : Visibility.Visible;
            ShellOpenCodeStudioButton.Visibility = standalone ? Visibility.Visible : Visibility.Collapsed;
        }

        DocsAppTitleFileName.Text = ReaderTitle.Text;
        PdfAppTitleFileName.Text = ReaderTitle.Text;
        SheetsAppTitleFileName.Text = ReaderTitle.Text;
        SlidesAppTitleFileName.Text = ReaderTitle.Text;
        LatexAppTitleFileName.Text = ReaderTitle.Text;
        TextAppTitleFileName.Text = ReaderTitle.Text;
        SpecialAppTitleFileName.Text = ReaderTitle.Text;
        ChildDocTitleFileName.Text = ReaderTitle.Text;
        if (_unified && (isHome || isMedia || isGallery || isDocsLib || isDocsOpen || isStudio || isBrowser)) TitleBarContext.Text = "";

        var showDetailsBtn = _panel == ShellPanel.Reader && !_showingDocsLibrary &&
                             _activeDocTool is ActiveDocTool.Pdf or ActiveDocTool.DocxLegacy &&
                             _reader.Current is not null &&
                             (_pdfRibbonCollapsed || _activeDocTool == ActiveDocTool.DocxLegacy);
        ToggleDetailsTitleButton.Visibility = showDetailsBtn ? Visibility.Visible : Visibility.Collapsed;

        if (Root.ActualWidth > 0)
        {
            BrowserTabStrip.MaxWidth = Math.Max(260, Root.ActualWidth - 360);
            TitleDocsFilterBar.MaxWidth = Math.Max(340, Root.ActualWidth - 340);
        }

        if (_unified)
        {
            var onHome = _panel == ShellPanel.Home;
            BrandHomeButton.Background = onHome
                ? (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"]
                : _transparentBrush;
            BrandHomeButton.BorderBrush = onHome
                ? (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"]
                : _transparentBrush;

            ToolSwitcherPill.Visibility = _isFullScreen ? Visibility.Collapsed : Visibility.Visible;
            (ToolSwitcherIcon.Glyph, ToolSwitcherLabel.Text) = (_panel, isDocsOpen, _activeDocTool) switch
            {
                (ShellPanel.Gallery, _, _) => ("\uEB9F", "Iris"),
                (ShellPanel.Music, _, _) when IsVideoStageOpen => ("\uE714", "Cinema"),
                (ShellPanel.Music, _, _) when IsEchoStageOpen => ("\uE8D6", "Echo"),
                (ShellPanel.Music, _, _) when _mediaSection == MediaSection.Video => ("\uE714", "Cinema"),
                (ShellPanel.Music, _, _) => ("\uE8D6", "Echo"),
                (ShellPanel.Reader, true, ActiveDocTool.Pdf) => ("\uEA90", "PDF"),
                (ShellPanel.Reader, true, ActiveDocTool.DocsStudio or ActiveDocTool.DocxLegacy) => ("\uE8A5", "Docs"),
                (ShellPanel.Reader, true, ActiveDocTool.SheetsStudio) => ("\uE9F9", "Sheets"),
                (ShellPanel.Reader, true, ActiveDocTool.SlidesStudio) => ("\uE8A1", "Slides"),
                (ShellPanel.Reader, true, ActiveDocTool.Epub) => ("\uE736", "Shelf"),
                (ShellPanel.Reader, true, ActiveDocTool.LatexStudio) => ("\uE943", "TeX"),
                (ShellPanel.Reader, true, ActiveDocTool.Text) => ("\uE70B", "Jot"),
                (ShellPanel.Reader, true, ActiveDocTool.Archive) => ("\uE8B7", "Archive"),
                (ShellPanel.Reader, true, ActiveDocTool.SpecialViewer) => ("\uEB9F", "Viewer"),
                (ShellPanel.Reader or ShellPanel.Files, _, _) => ("\uE8A5", "Folio"),
                (ShellPanel.Browser, _, _) => ("\uE774", "Compass"),
                (ShellPanel.Studio, _, _) when _terminalStandaloneMode => ("\uE756", "Shell"),
                (ShellPanel.Studio, _, _) => ("\uE943", "Anvil"),
                _ => ("\uE80F", "Perch"),
            };

            // Hide the currently active tool from the Tool Switcher dropdown menu
            ToolSwitchHome.Visibility = _panel == ShellPanel.Home ? Visibility.Collapsed : Visibility.Visible;
            ToolSwitchMedia.Visibility = isMedia ? Visibility.Collapsed : Visibility.Visible;
            ToolSwitchEcho.Visibility = isMedia && _mediaSection == MediaSection.Music ? Visibility.Collapsed : Visibility.Visible;
            ToolSwitchCinema.Visibility = isMedia && _mediaSection == MediaSection.Video ? Visibility.Collapsed : Visibility.Visible;
            ToolSwitchGallery.Visibility = isGallery ? Visibility.Collapsed : Visibility.Visible;
            ToolSwitchDocuments.Visibility = _panel is ShellPanel.Reader ? Visibility.Collapsed : Visibility.Visible;
            ToolSwitchBrowser.Visibility = isBrowser ? Visibility.Collapsed : Visibility.Visible;
            ToolSwitchStudio.Visibility = isStudio && !_terminalStandaloneMode ? Visibility.Collapsed : Visibility.Visible;
            ToolSwitchShell.Visibility = isStudio && _terminalStandaloneMode ? Visibility.Collapsed : Visibility.Visible;
            ToolSwitchFiles.Visibility = _panel == ShellPanel.Files ? Visibility.Collapsed : Visibility.Visible;
        }
        else
        {
            ToolSwitcherPill.Visibility = Visibility.Collapsed;
        }

        if (!IsPhotoStageOpen && !IsVideoStageOpen && !IsEchoStageOpen && GetBackNavigationStep() is { } step)
        {
            TitleBackButton.Visibility = Visibility.Visible;
            TitleBackLabel.Text = step.Label;
            var tip = step.Label == "Up" ? "Up to parent folder" : $"Back to {step.Label}";
            ToolTipService.SetToolTip(TitleBackButton, tip);
            AutomationProperties.SetName(TitleBackButton, tip);
        }
        else
        {
            TitleBackButton.Visibility = Visibility.Collapsed;
        }

        var compactPalette = Root.ActualWidth > 0 && (Root.ActualWidth < 1180 || isBrowser || isMedia || isGallery || isDocsLib || isDocsOpen || isStudio);
        CommandPaletteLabel.Visibility = compactPalette ? Visibility.Collapsed : Visibility.Visible;
        CommandPaletteShortcut.Visibility = compactPalette ? Visibility.Collapsed : Visibility.Visible;
        CommandPaletteGrid.ColumnSpacing = compactPalette ? 0 : 8;
        CommandPaletteButton.Padding = compactPalette ? new Thickness(0) : new Thickness(12, 0, 12, 0);
        CommandPaletteButton.HorizontalContentAlignment = compactPalette ? HorizontalAlignment.Center : HorizontalAlignment.Stretch;
        CommandPaletteButton.Width = compactPalette ? 34 : 160;
        UpdateUnifiedStatusBar();
    }

    private void ToggleFullScreen() => SetFullScreen(!_isFullScreen);

    private void SetFullScreen(bool enable)
    {
        if (_closing) return;
        AppWindow.SetPresenter(enable ? AppWindowPresenterKind.FullScreen : AppWindowPresenterKind.Overlapped);
        _isFullScreen = AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen;
        ApplyFullScreenChrome();
        UpdateLayout();
        if (_isFullScreen && FullScreenExitButton.FocusState == FocusState.Unfocused)
        {
            DispatcherQueue.TryEnqueue(() =>
            {
                if (_isFullScreen) FullScreenExitButton.Focus(FocusState.Programmatic);
            });
        }
    }

    private void SyncFullScreenPresenter()
    {
        var fullScreen = AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen;
        if (fullScreen == _isFullScreen) return;
        _isFullScreen = fullScreen;
        ApplyFullScreenChrome();
        UpdateLayout();
    }

    private void ApplyFullScreenChrome()
    {
        AppTitleBar.Visibility = _isFullScreen ? Visibility.Collapsed : Visibility.Visible;
        FullScreenExitPill.Visibility = _isFullScreen ? Visibility.Visible : Visibility.Collapsed;
        FullScreenMenu.Text = _isFullScreen ? "Exit Full Screen" : "Full Screen";
        FullScreenIcon.Glyph = _isFullScreen ? "\uE73F" : "\uE740";
        var tip = _isFullScreen ? "Exit Full Screen (F11)" : "Full Screen (F11)";
        ToolTipService.SetToolTip(FullScreenButton, tip);
        AutomationProperties.SetName(FullScreenButton, tip);
        UpdateMusicDockVisibility();

        if (_panel == ShellPanel.Browser)
        {
            BrowserAddressBar.Visibility = _isFullScreen ? Visibility.Collapsed : Visibility.Visible;
            if (_isFullScreen) BrowserBookmarksBar.Visibility = Visibility.Collapsed;
            else RefreshBookmarksBar();
        }
        UpdateTitleNavigation();
        UpdateUnifiedStatusBar();
    }

    private void ToggleCommandPalette()
    {
        if (_paletteOpen) CloseCommandPalette(restoreFocus: true);
        else OpenCommandPalette();
    }

    private void OpenCommandPalette()
    {
        if (!_initialized || _closing) return;
        _paletteReturnFocus = Root.XamlRoot is { } root ? FocusManager.GetFocusedElement(root) as Control : null;
        _paletteOpen = true;
        CommandPaletteOverlay.Visibility = Visibility.Visible;
        if (CommandPaletteInput.Text.Length != 0) CommandPaletteInput.Text = string.Empty;
        else RefreshCommandPalette();
        CommandPaletteInput.Focus(FocusState.Programmatic);
        FrameworkElementAutomationPeer.FromElement(CommandPaletteOverlay)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    private void CloseCommandPalette(bool restoreFocus = true)
    {
        if (!_paletteOpen) return;
        _paletteOpen = false;
        CommandPaletteOverlay.Visibility = Visibility.Collapsed;
        if (restoreFocus && _paletteReturnFocus is { IsLoaded: true, IsEnabled: true, Visibility: Visibility.Visible } prev &&
            Root.XamlRoot is { } root && prev.XamlRoot == root)
        {
            prev.Focus(FocusState.Programmatic);
        }
        _paletteReturnFocus = null;
    }

    private List<PaletteItem> BuildPaletteItems()
    {
        var items = new List<PaletteItem>
        {
            new("\uE80F", "Go to Perch (Home)", "Dashboard, Continue cards & Recent activity", "Ctrl+1", () => Execute("Home")),
            new("\uE8D6", "Go to Lounge (Media · Echo & Cinema)", "Echo music & Cinema video libraries", "Ctrl+2", () => Execute("Media")),
            new("\uE8A5", "Go to Folio (Documents)", "PDF, Docs, Sheets, Slides, TeX, Shelf & Jot", "Ctrl+3", () => Execute("Documents")),
            new("\uE774", "Go to Compass (Browser)", "Web tabs, Content Shield, AI assistant & downloads", "Ctrl+4", () => Execute("Browser")),
            new("\uE943", "Go to Anvil (Code Studio)", "Code editor, project explorer & Shell", "Ctrl+5", () => Execute("Studio")),
            new("\uEB9F", "Go to Iris (Gallery)", "Image Gallery & zoomable Photo Lightbox", "Ctrl+6", () => Execute("Gallery")),
            new("\uE8B7", "Go to Files", "Browse local folders & documents", "", () => Execute("Files")),
        };

        void AddCmd(string glyph, string title, string subtitle, string shortcut, string commandName)
        {
            if (_commands.TryGetValue(commandName, out var cmd) && cmd.CanRun())
            {
                items.Add(new PaletteItem(glyph, title, subtitle, shortcut, () => Execute(commandName)));
            }
        }

        AddCmd("\uE710", "New Browser Tab", "Open a blank Compass web tab", "Ctrl+T", "BrowserNew");
        AddCmd("\uE727", "Compass: New Private Tab", "Open isolated InPrivate tab (never saved)", "Ctrl+Shift+N", "BrowserNewPrivate");
        AddCmd("\uE72C", "Compass: Reopen Closed Tab", "Restore most recently closed regular tab", "Ctrl+Shift+T", "BrowserReopenClosed");
        AddCmd("\uEA18", "Compass: Pause/Resume Shield on Site", "Toggle Content Shield allowlist for active host", "", "BrowserShieldSiteToggle");
        AddCmd("\uE8E5", "Open File…", "Open a PDF, DOCX, EPUB, XLSX, PPTX, LaTeX, or text file", "Ctrl+O", "Open");
        AddCmd("\uE711", "Close Active Document", "Close the open document and return to Folio", "Ctrl+W", "DocsCloseDocument");
        AddCmd("\uE7C3", "New Blank Document (.docx)", "Create an empty document in Docs Pro", "Ctrl+N", "DocsNewBlankDoc");
        AddCmd("\uE8A5", "New Docs Document (.docx)", "Create a rich document with Equations & Symbols", "", "DocsNewDoc");
        AddCmd("\uE7C3", "New Blank Spreadsheet (.xlsx)", "Create an empty workbook in Sheets", "", "DocsNewBlankSheet");
        AddCmd("\uE9F9", "New Sheets Spreadsheet (.xlsx)", "Create a sample spreadsheet with formulas", "", "DocsNewSheet");
        AddCmd("\uE7C3", "New Blank Presentation (.pptx)", "Create an empty 16:9 slide deck", "", "DocsNewBlankSlides");
        AddCmd("\uE8A1", "New Slides Presentation (.pptx)", "Create a sample slide deck with Present Mode", "", "DocsNewSlides");
        AddCmd("\uE7C3", "New Blank TeX Paper (.tex)", "Create an empty LaTeX document", "", "DocsNewBlankLatex");
        AddCmd("\uE943", "New TeX Paper (.tex)", "Open split-pane LaTeX math workbench", "", "DocsNewLatex");
        AddCmd("\uE7C3", "New Blank Jot Note (.md)", "Create an empty Markdown note", "", "DocsNewBlankNote");
        AddCmd("\uE70B", "New Jot Note (.md)", "Create a starter Markdown note", "", "DocsNewNote");
        AddCmd("\uE792", "Docs: Export OpenDocument (.odt)…", "Save active Docs Studio document as .odt", "", "DocsExportOdt");
        AddCmd("\uE792", "Docs: Export Rich Text (.rtf)…", "Save active Docs Studio document as .rtf", "", "DocsExportRtf");
        AddCmd("\uE792", "Sheets: Export OpenDocument (.ods)…", "Save active workbook as .ods", "", "SheetExportOds");
        AddCmd("\uE792", "Sheets: Export TSV (.tsv)…", "Export active worksheet as tab-delimited .tsv", "", "SheetExportTsv");
        AddCmd("\uE792", "Slides: Export OpenDocument (.odp)…", "Save active presentation as .odp", "", "SlidesExportOdp");
        AddCmd("\uE943", "Jot: Run XSLT Transform…", "Transform active XML/XSLT stylesheet via XslCompiledTransform", "", "TextRunXslt");
        AddCmd("\uE792", "Jot: Export MHTML (.mht)…", "Pack active markup/HTML document as RFC 2557 .mht archive", "", "TextExportMhtml");
        AddCmd("\uE710", "Mail & PIM: Add Event / Contact / Message", "Add item to active .ics, .vcf, .eml, or .mbox file", "", "SpecialAddPimItem");
        AddCmd("\uE74E", "Mail & PIM: Save Changes", "Save edits natively to .ics, .vcf, .eml, or .mbox", "", "SpecialSavePim");
        AddCmd("\uE721", "Find & Replace in Document", "Search and replace across active document studio", "Ctrl+H", "DocsFindOpen");
        AddCmd("\uE8A1", "Toggle PDF Continuous Scroll", "Switch between single-page and multi-page vertical scroll", "", "PdfContinuousToggle");
        AddCmd("\uE8EF", "Toggle Document Outline", "Jump to headings and equations in Docs or TeX", "", _activeDocTool == ActiveDocTool.LatexStudio ? "LatexOutlineToggle" : "DocsOutlineToggle");
        AddCmd("\uE8B1", "Folio: PDF Page Organizer & Merger", "Merge, reorder, rotate, extract or delete PDF pages", "", "DocsPdfOrganizer");
        AddCmd("\uE946", "PDF: Inspect Standards & Conformance", "Inspect PDF/A, PDF/X, PDF/E, PDF/UA, Tagging & AcroForm fields", "", "PdfInspectConformance");
        AddCmd("\uE70F", "Shelf: Edit & Save E-Book (EPUB / FB2)", "Edit book title, author & current chapter and save natively", "", "EpubEditBook");
        AddCmd("\uE74E", "Vector / CAD: Save SVG or DXF Source", "Validate and save edited SVG XML or DXF entities", "", "SpecialSaveSource");
        AddCmd("\uE792", "Recovery: Save Recovered Content…", "Export recovered legacy binary text/metadata as .docx, .pdf, .md, or .csv", "", "SpecialSaveRecovered");
        AddCmd("\uE943", "Recovery: Local Toolchain Bridge…", "Detect/invoke optional local soffice, Calibre, Ghostscript, or 7z converters", "", "SpecialToolchainBridge");
        AddCmd("\uE838", "Open Folder in Folio…", "Switch Folio document hub to any local folder", "", "DocsLibPickFolder");
        AddCmd("\uE768", "Folio: Read Aloud (Listen)", "Chunked speech synthesis across PDF, EPUB, Docs & Jot", "", "DocListenToggle");
        AddCmd("\uE7B8", "Folio: Compress Selected to .zip", "Create a privacy-filtered .zip archive in Folio", "", "DocsLibCompress");
        AddCmd("\uE71B", "Folio: Preview Link in Reader", "Inspect an HTTP/HTTPS link without leaving your document", "", "ReaderPreviewLink");
        AddCmd("\uE838", "Open Folder…", "Browse a local folder in Files", "Ctrl+Shift+O", "PickFolder");
        AddCmd("\uE8F4", "Open Anvil Project…", "Choose a codebase folder", "Ctrl+Alt+O", "StudioProject");
        AddCmd("\uE740", _isFullScreen ? "Exit Full Screen" : "Enter Full Screen", "Toggle exclusive distraction-free canvas", "F11", "FullScreen");
        AddCmd("\uE89F", "Toggle Navigation Rail", "Expand or compact left workspace sidebar", "Ctrl+B", "ToggleSidebar");
        AddCmd("\uE8A1", "Toggle Details Inspector", "Show or hide right document details pane", "Ctrl+I", "Details");
        AddCmd("\uE896", "Compass Downloads", "Approve and track transfers in this window", "Ctrl+J", "BrowserDownloads");
        AddCmd("\uE734", "Compass Bookmarks", "View and manage saved bookmarks", "", "BrowserBookmarksDrawer");
        AddCmd("\uE81C", "Compass History", "View visited pages in Compass", "Ctrl+H", "BrowserHistoryDrawer");
        AddCmd("\uE99A", "Compass AI Assistant", "Open streaming AI side drawer", "Ctrl+Shift+A", "BrowserAssistantDrawer");
        AddCmd("\uE99A", "Makaw AI Chat", "Standalone AI chat with provider switching and insert-into-tool actions", "Ctrl+Alt+A", "AiToolOpen");
        AddCmd("\uE8B2", "Web Media Sniffer & FFmpeg Stitcher…", "Inspect detected web media streams and stitch with FFmpeg", "", "BrowserMediaSniffer");
        AddCmd("\uE721", "Find on Page", "Search text inside the current web page", "Ctrl+F", "BrowserFindToggle");
        AddCmd("\uE8A9", "Toggle Bookmarks Bar", "Show or hide quick bookmark bar", "Ctrl+Shift+B", "BrowserBookmarksBarToggle");
        AddCmd("\uE8D6", "Lounge · Echo Music", "Browse local audio folders & play tracks", "", "MediaTabMusicCmd");
        AddCmd("\uE714", "Lounge · Cinema Video", "Browse local videos & open full-canvas player", "", "MediaTabVideoCmd");
        AddCmd("\uE774", "Echo: Discover & Curated Charts", "Browse regional charts, 30s previews, Free CC MP3s & playlists", "", "EchoDiscoverTab");
        AddCmd("\uE896", "Echo: MP3 Playlist Downloads", "Manage offline MP3 playlist downloads, ID3 tags & .m3u8 exports", "", "EchoDownloadsTab");
        AddCmd("\uE713", "Echo: Self-Hosted Sources…", "Configure OpenSubsonic, Navidrome, Jellyfin or Custom Catalog JSON URL", "", "EchoDiscoverSources");
        AddCmd("\uE8D6", "Echo: Toggle Lyrics", "Show or hide synced .lrc lyrics drawer", "", "MusicLyricsToggle");
        AddCmd("\uE90B", "Echo: Toggle Up Next Queue", "Manage queued music tracks (Q)", "Q", "MusicQueueToggle");
        AddCmd("\uE708", "Echo: Sleep Timer…", "Set 10 s fade-out sleep timer or End of Track", "", "MusicSleepTimer");
        AddCmd("\uE740", "Echo: Now Playing Stage", "Open full-canvas album artwork & lyrics stage", "", "EchoExpandStage");
        AddCmd("\uE70F", "Create Synced Lyrics (.lrc)…", "Stamp timestamps, sanitize ads & save sibling .lrc", "", "MusicLyricsCreator");
        AddCmd("\uE9E9", "Echo: 5-Band Hardware Audio Equalizer…", "Configure 60 Hz–14 kHz WinRT AudioGraph DSP & Loudness Boost", "", "MusicEqualizer");
        AddCmd("\uE8C1", "Lounge: Lyrics & Subtitles Sidecar Hub…", "Browse .lrc lyrics and .srt/.vtt subtitles across loaded folders", "", "MediaSidecarsHub");
        AddCmd("\uE81C", "Makaw: Unified Cross-System History…", "Search Echo, Cinema, Folio & Compass history together", "", "UnifiedHistorySearch");
        AddCmd("\uEB9F", "Open Folder in Iris…", "Switch Iris Photo Gallery to any local folder", "", "PhotoOpenFolderDialog");
        AddCmd("\uE946", "Iris: Photo Info & Luminance Histogram", "Inspect EXIF details and 32-bin histogram (I)", "I", "PhotoInfoToggle");
        AddCmd("\uE70F", "Iris: Toggle Non-Destructive Photo Studio", "Open filters, tone sliders, crop & annotation studio", "", "PhotoEditToggle");
        AddCmd("\uE70E", "Iris: Auto Enhance Photo", "Apply automatic tone levels & gray-world white balance", "", "PhotoAutoEnhance");
        AddCmd("\uE7B8", "Iris: Remove Background (Transparent Cutout)", "Isolate foreground subject into transparent PNG cutout", "", "PhotoRemoveBgCutout");
        AddCmd("\uE8C1", "Iris: Extract Text from Image (OCR)", "Recognize and copy text from the open photo", "", "PhotoOcrExtract");
        AddCmd("\uE792", "Iris: Save Lossless Photo Copy…", "Export edited PNG / JPEG / BMP without modifying original", "", "PhotoExportCopy");
        AddCmd("\uE710", "Echo: New Playlist", "Create a saved music playlist", "", "MusicNewPlaylist");
        AddCmd("\uE8F1", "Echo: Manage / Add Track to Playlists…", "Assign selected track(s) or create playlists", "", "MusicAddToPlaylist");
        AddCmd("\uE8FD", "Echo: Manage All Playlists…", "Create, play, queue, rename, export & delete playlists", "", "MusicManagePlaylists");
        AddCmd("\uE8E5", "Echo: Import Playlist (.m3u8)…", "Import an M3U / M3U8 playlist into Echo", "", "MusicImportPlaylistM3u");
        AddCmd("\uE792", "Echo: Export Active Playlist (.m3u8)…", "Export active playlist to an M3U8 file", "", "MusicExportPlaylistM3u");
        AddCmd("\uE70F", "Echo: Edit Track Tags", "Edit Title, Artist, Album, Genre & Year metadata", "", "MusicEditTags");
        AddCmd("\uE8A7", "Cinema: Picture-in-Picture (CompactOverlay)", "Float playing video always-on-top (P)", "P", "VideoPipToggle");
        AddCmd("\uE8D6", "Cinema: Play Video as Audio in Echo", "Hand video playback to Echo audio mini-player", "", "VideoPlayAsAudio");
        AddCmd("\uE8D6", "Cinema: Extract Lossless Audio (.m4a)…", "Save lossless .m4a audio or A-B clip via FFmpeg", "", "VideoExtractAudio");
        AddCmd("\uE8B1", "Cinema: Set Video Series", "Assign or reset manual series grouping for selected video", "", "VideoSetSeries");
        AddCmd("\uE713", "Cinema: Playback Settings", "Default speed, auto-resume, auto-next episode & watch history", "", "VideoSettings");
        AddCmd("\uE8C1", "Search Online Subtitles & Convert .vtt…", "Search online subtitles, convert .vtt to .srt & save", "", "VideoOnlineSub");
        AddCmd("\uE893", "Cinema: Play Next Episode", "Advance to the next episode in the active series", "", "VideoNextEpisode");
        AddCmd("\uE839", "LAN Continuum & Cross-Device Handoff…", "Opt-in peer discovery & cross-device handoff queue", "", "OpenLanContinuum");
        AddCmd("\uE8E5", "Anvil: Open File…", "Open a single source or text file in Anvil", "Ctrl+O", "StudioOpenSingleFile");
        AddCmd("\uE792", "Anvil: Save As…", "Save the active file to a new path", "Ctrl+Shift+S", "StudioSaveAs");
        AddCmd("\uE74E", "Anvil: Save All Dirty Tabs", "Save all modified tabs in the current project", "Ctrl+Alt+S", "StudioSaveAll");
        AddCmd("\uE711", "Anvil: Close Project", "Close the active project and all tabs", "", "StudioCloseProject");
        AddCmd("\uE721", "Anvil: Quick Open Project File…", "Fuzzy jump to any file in the open project", "Ctrl+Shift+P", "StudioQuickOpenFile");
        AddCmd("\uE8AD", "Anvil Git Source Control", "Inspect status, diffs, stage & commit", "", "StudioGitToggle");
        AddCmd("\uE721", "Anvil: Find in Files", "Search text across all project files", "Ctrl+Shift+F", "StudioSideSearch");
        AddCmd("\uE8AD", "Anvil: New Git Branch", "Create and switch to a new Git branch", "", "StudioGitNewBranch");
        AddCmd("\uE8AD", "Anvil: GitHub & Remotes", "GitHub auth, fetch/pull/push, clone repository and open on GitHub", "Ctrl+Shift+G", "StudioGitHubPanel");
        AddCmd("\uE8B7", "Anvil: Remote SFTP Files", "Browse saved SSH hosts and live-edit remote files in Monaco", "Ctrl+Shift+R", "StudioSftpExplorer");
        AddCmd("\uE943", "Anvil: Toggle Monaco / Plain Text Editor", "Switch active code editor between Monaco and plain text", "", "StudioEditorModeToggle");
        AddCmd("\uE8A1", "Anvil: Toggle Code Minimap", "Show or hide Monaco code minimap", "", "StudioMinimapToggle");
        AddCmd("\uE7BA", "Anvil: Next Problem / Diagnostic", "Jump to next error or warning in active file", "F8", "StudioProblemsNext");
        AddCmd("\uE8B9", "Anvil: Symbol Outline", "Open the Anvil Symbol Outline sidebar", "", "StudioSideOutline");
        AddCmd("\uE783", "Anvil: Problems Panel", "Open the clickable Problems & Diagnostics panel", "", "StudioSideProblems");
        AddCmd("\uE89E", "Anvil: Toggle Split Editor", "Open or close side-by-side split editor pane", "", "StudioSplitToggle");
        AddCmd("\uE81A", "Anvil: Git Side-by-Side Diff", "Compare active file against Git HEAD in Monaco Diff", "", "StudioGitOpenDiff");
        AddCmd("\uE82D", "Anvil: Go to Line", "Jump to line number in active editor", "Ctrl+G", "StudioGotoLine");
        AddCmd("\uE74E", "Anvil: Format Document", "Format active file (LSP / built-in JSON & XML / Monaco)", "Shift+Alt+F", "StudioFormatDocument");
        AddCmd("\uE71B", "Anvil: Go to Definition", "Jump to symbol definition via LSP", "F12", "StudioGotoDefinition");
        AddCmd("\uE8AC", "Anvil: Rename Symbol", "Rename symbol across file/workspace via LSP", "F2", "StudioRenameSymbol");
        AddCmd("\uE768", "Anvil: Build Project", "Auto-detect & build (.NET, npm, Cargo, Go, Python, Make)", "Ctrl+Shift+B", "StudioBuildProject");
        AddCmd("\uE946", "Anvil: Run Project Tests", "Auto-detect & run project test suite in Anvil Shell", "", "StudioTestProject");
        AddCmd("\uE774", "Anvil: Toggle Live HTML Preview", "Serve active project in loopback live preview pane", "", "StudioPreviewToggle");
        AddCmd("\uE768", "Anvil: Run Active Script", "Run the open .ps1, .py, .js, .bat, or .sh file", "F5", "TerminalRunFile");
        AddCmd("\uE756", "Shell: Open Standalone Terminal", "Full-canvas PowerShell / CMD / Git Bash / SSH terminal outside Code Studio", "Ctrl+`", "OpenStandaloneShell");
        AddCmd("\uE756", _terminalVisible ? "Hide Anvil Shell" : "Show Anvil Shell (Studio Terminal)", "Toggle embedded PowerShell / CMD / Git Bash terminal", "Ctrl+`", "TerminalToggle");
        AddCmd("\uE9A9", _terminalMaximized ? "Restore Anvil Shell Size" : "Maximize Anvil Shell", "Expand shell to full Anvil height", "Ctrl+Shift+M", "TerminalMaximize");
        AddCmd("\uE756", "Anvil Shell Ecosystem Hub", "Toolchain, Runbooks, AI CLI Vault & Doctor, Models, SSH Hosts & Sessions", "Ctrl+Shift+E", "StudioEcosystem");
        AddCmd("\uE8A1", "Anvil Shell Text / Interactive View", "Switch between the xterm.js terminal and plain transcript", "", "TerminalTextToggle");
        AddCmd("\uE7A7", "Reset Pane Sizes", "Restore default sidebar and inspector widths", "", "ResetPanes");
        AddCmd("\uE765", "Keyboard Shortcuts", "View all Makaw keyboard shortcuts", "F1", "HelpShortcuts");
        AddCmd("\uE713", "Makaw Settings", "Appearance, Startup, Shields, Downloads, Vault, Media & Updates", "Ctrl+,", "OpenSettings");
        AddCmd("\uE774", "Compass: Browser Settings…", "Search engine, Content Shield, zoom, permissions & Clear Browsing Data", "", "OpenBrowserSettings");
        AddCmd("\uE82D", "Compass: Reader Mode", "Extract clean article reading view from active web page", "", "BrowserReaderMode");
        AddCmd("\uE8C1", "Compass: Translate Page", "Open active page in Google Translate", "", "BrowserTranslatePage");
        AddCmd("\uE8EA", "Compass: Toggle Desktop / Mobile Site", "Switch user-agent between Desktop and Mobile", "", "BrowserToggleMobileUa");
        AddCmd("\uE749", "Compass: Print / Export PDF…", "Open print dialog or save page as PDF", "", "BrowserPrintPdf");
        AddCmd("\uEB9F", "Compass: Capture Page Screenshot…", "Save visible page screenshot as PNG", "", "BrowserCaptureScreenshot");
        AddCmd("\uEC7A", "Compass: Developer Tools (F12)", "Inspect DOM, Network & Console in WebView2 DevTools", "F12", "BrowserDevTools");
        AddCmd("\uE74D", "Compass: Clear Browsing Data…", "Clear WebView2 cache, cookies, history or downloads by time range", "", "BrowserClearBrowsingData");
        AddCmd("\uE727", "Compass: Close All Incognito Tabs", "Close all Private tabs and wipe InPrivate cookies & cache", "", "BrowserCloseAllPrivate");
        AddCmd("\uE792", "Compass: Export Bookmarks (HTML)…", "Export saved bookmarks as standard Netscape HTML", "", "BrowserExportBookmarks");
        AddCmd("\uE8E5", "Compass: Import Bookmarks (HTML)…", "Import bookmarks from Chrome/Edge/Firefox HTML", "", "BrowserImportBookmarks");
        AddCmd("\uE72E", "Private Vault", "DPAPI-protected hidden storage guarded by Privacy Gate", "", "OpenPrivateVault");
        AddCmd("\uE8D7", "Password Manager & Autofill", "DPAPI saved logins, same-site autofill & CSV/HTML import", "", "OpenPasswordManager");
        AddCmd("\uE72E", "Lock Privacy Gate Now", "Immediately clear unlocked session and re-lock Vault", "", "LockPrivacyGate");
        AddCmd("\uE8A5", "Compass: Export AI Chat (.md)", "Save AI conversation as Markdown", "", "BrowserAssistantExportMd");
        AddCmd("\uEA90", "Compass: Export AI Chat (.pdf)", "Save AI conversation as PDF", "", "BrowserAssistantExportPdf");
        AddCmd("\uE895", "Check for Updates…", "Check GitHub for newer Windows releases", "", "CheckUpdates");
        AddCmd("\uE946", "About Makaw", "Version, architecture & profile info", "", "AboutMakaw");
        AddCmd("\uE73A", "Folio: Todo Lists Studio", "Manage persistent JSON checklists & Markdown export", "", "OpenFolioTodos");
        AddCmd("\uE8A5", "Docs: APA 7th Manuscript Template", "Open a formatted APA 7th paper template in Docs Studio", "", "DocsNewApa7th");
        AddCmd("\uE8A5", "Docs: MLA 9th Essay Template", "Open an MLA 9 formatted essay with last-name running header", "", "DocsNewMla9");
        AddCmd("\uE8A5", "Docs: Chicago Manual Style Template", "Open a Chicago 17th paper with Bibliography", "", "DocsNewChicago");
        AddCmd("\uE8A5", "Docs: IEEE Two-Column Paper Template", "Open a two-column IEEE conference manuscript", "", "DocsNewIeee");
        AddCmd("\uE70F", "Docs: Page Setup (Margins, Spacing, Columns, Headers)", "Configure paper size, margins, line spacing, columns & headers", "", "DocsPageSetup");
        AddCmd("\uEB9F", "Docs: Insert Picture…", "Embed PNG, JPEG, GIF, BMP, or WebP figure into active document", "", "DocsInsertImage");
        AddCmd("\uE943", "Docs: Insert Code Snippet…", "Insert a syntax-labeled monospace code block", "", "DocsInsertCode");
        AddCmd("\uE74E", "Docs: Export APA 7th (.docx)", "Save active document with 1-inch margins, double spacing & hanging references", "", "DocsExportApa7th");
        AddCmd("\uE8F2", "Docs: Insert Footnote", "Insert a superscript scholarly footnote reference", "", "DocsInsertFootnote");
        AddCmd("\uE82D", "Docs: Citations & Bibliography Manager", "Manage BibTeX sources and format APA 7 / MLA 9 / Chicago / IEEE citations", "", "DocsCitationsManager");
        AddCmd("\uE8FD", "Docs: Insert Auto Table of Contents", "Generate hierarchical Table of Contents from document headings", "", "DocsInsertToc");
        AddCmd("\uE7BE", "Docs: Insert Academic Title Page", "Generate formatted APA 7 / MLA 9 / Chicago / IEEE title page", "", "DocsInsertTitlePage");
        AddCmd("\uE99A", "Document AI Transform (Summarize / Shorten / Humanize / Proofread)", "Transform selected text or full document", "", "DocAiTransform");
        AddCmd("\uE8C1", "PDF / Image OCR (Windows Native)", "Extract recognizable text via Windows OCR", "", "PdfOcrCurrentPage");
        AddCmd("\uE72E", "Change Privacy Gate PIN…", "Update Privacy PIN with fresh PBKDF2-SHA256 salt", "", "ChangePrivacyPin");
        AddCmd("\uE896", "Segmented Download from URL…", "Download file via parallel HTTP byte-range workers", "", "DownloadAddUrl");
        AddCmd("\uE708", "Theme: Dark", "Switch to obsidian dark theme", "", "ThemeDark");
        AddCmd("\uE706", "Theme: Light", "Switch to crisp light theme", "", "ThemeLight");
        AddCmd("\uE770", "Theme: System default", "Match Windows app theme", "", "ThemeSystem");

        for (var i = 0; i < _tabs.Count; i++)
        {
            var tab = _tabs[i];
            if (tab.IsPrivate) continue;
            var title = string.IsNullOrWhiteSpace(tab.Header.Text) ? "New Tab" : tab.Header.Text;
            var host = tab.CommittedDestination ?? "Blank tab";
            items.Add(new PaletteItem("\uE774", $"Tab: {title}", $"Switch to tab · {host}", "", () =>
            {
                ShowPanel(ShellPanel.Browser);
                BrowserTabStrip.SelectedItem = tab.Item;
                ShowSelectedBrowserTab();
            }));
        }

        foreach (var doc in _recent.Take(8))
        {
            items.Add(new PaletteItem("\uE8A5", doc.Title, $"Recent document · {doc.PageLabel}", "", () => RequestOpenFile(doc.Source.Path)));
        }

        if (_unified)
        {
            foreach (var bookmark in _browserBookmarks.Take(8))
            {
                items.Add(new PaletteItem("\uE735", bookmark.Title, $"Bookmark · {bookmark.Host}", "", () => OpenUrlInActiveTab(bookmark.Url)));
            }

            foreach (var visit in _browserHistory.Take(6))
            {
                items.Add(new PaletteItem("\uE81C", visit.Title, $"History · {visit.Host}", "", () => OpenUrlInActiveTab(visit.Url)));
            }
        }

        if (_musicCollection is { Tracks.Count: > 0 } collection)
        {
            foreach (var track in collection.Tracks.Take(8))
            {
                var subtitle = string.IsNullOrEmpty(track.Artist) ? "Loaded music track" : $"Play track · {track.Artist}";
                items.Add(new PaletteItem("\uE8D6", track.Title, subtitle, "", () =>
                {
                    ShowPanel(ShellPanel.Music);
                    MusicList.SelectedItem = track;
                    Execute("MusicPlaySelected");
                }));
            }
        }

        if (_unified && _studio.Folder is { Entries.Count: > 0 } studioFolder)
        {
            foreach (var entry in studioFolder.Entries.Where(e => !e.IsDirectory && StudioText.Supports(e.Path)).Take(15))
            {
                var path = entry.Path;
                items.Add(new PaletteItem("\uE943", $"File: {entry.Name}", $"Open in Studio · {studioFolder.Path}", "", () =>
                {
                    ShowPanel(ShellPanel.Studio);
                    OpenStudioFile(path, reload: false);
                }));
            }
        }

        return items;
    }

    private void RefreshCommandPalette()
    {
        var query = CommandPaletteInput.Text.Trim();
        var all = BuildPaletteItems();
        _filteredPaletteItems = query.Length == 0
            ? all.ToArray()
            : all.Where(item =>
                item.Title.Contains(query, StringComparison.OrdinalIgnoreCase) ||
                item.Subtitle.Contains(query, StringComparison.OrdinalIgnoreCase)).ToArray();

        CommandPaletteList.ItemsSource = _filteredPaletteItems;
        CommandPaletteEmpty.Visibility = _filteredPaletteItems.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        if (_filteredPaletteItems.Length > 0)
        {
            CommandPaletteList.SelectedIndex = 0;
        }
    }

    private void ExecutePaletteSelection(PaletteItem? item)
    {
        if (item is null) return;
        CloseCommandPalette(restoreFocus: false);
        item.Run();
    }

    private void OnCommandPaletteInputChanged(object sender, TextChangedEventArgs args)
    {
        if (_paletteOpen) RefreshCommandPalette();
    }

    private void OnCommandPaletteInputKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (!_paletteOpen) return;
        if (args.Key == VirtualKey.Escape)
        {
            CloseCommandPalette(restoreFocus: true);
            args.Handled = true;
            return;
        }

        if (_filteredPaletteItems.Length == 0) return;

        if (args.Key == VirtualKey.Down)
        {
            var next = Math.Min(_filteredPaletteItems.Length - 1, CommandPaletteList.SelectedIndex + 1);
            CommandPaletteList.SelectedIndex = next;
            CommandPaletteList.ScrollIntoView(_filteredPaletteItems[next]);
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.Up)
        {
            var prev = Math.Max(0, CommandPaletteList.SelectedIndex - 1);
            CommandPaletteList.SelectedIndex = prev;
            CommandPaletteList.ScrollIntoView(_filteredPaletteItems[prev]);
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.Enter)
        {
            var chosen = CommandPaletteList.SelectedItem as PaletteItem ?? _filteredPaletteItems[0];
            ExecutePaletteSelection(chosen);
            args.Handled = true;
        }
    }

    private void OnCommandPaletteItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is PaletteItem item) ExecutePaletteSelection(item);
    }

    private void OnCommandPaletteScrimTapped(object sender, TappedRoutedEventArgs args)
    {
        CloseCommandPalette(restoreFocus: true);
    }

    private void OnShellPreviewKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Escape)
        {
            if (_paletteOpen)
            {
                CloseCommandPalette(restoreFocus: true);
                args.Handled = true;
                return;
            }

            if (_browserFindVisible && InBrowser)
            {
                HideBrowserFind();
                args.Handled = true;
                return;
            }

            if (_studioFindVisible && InStudio)
            {
                HideStudioFind();
                args.Handled = true;
                return;
            }

            if (_docsFindVisible && _panel == ShellPanel.Reader)
            {
                HideDocsFindReplace();
                args.Handled = true;
                return;
            }

            if (_panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SheetsStudio && _sheetEditMode)
            {
                CancelSheetFormulaEdit();
                args.Handled = true;
                return;
            }

            if (_slidesSorterView && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SlidesStudio)
            {
                ToggleSlidesSorterView();
                args.Handled = true;
                return;
            }

            if (_browserDrawer != BrowserDrawerMode.None && InBrowser && !IsFocusInTextInput())
            {
                SetBrowserDrawer(BrowserDrawerMode.None);
                args.Handled = true;
                return;
            }

            if (_slidesPresenting)
            {
                SetSlidesPresentMode(false);
                args.Handled = true;
                return;
            }

            if (_isFullScreen && !IsFocusInTextInput())
            {
                SetFullScreen(false);
                args.Handled = true;
                return;
            }

            if (IsVideoStageOpen)
            {
                CloseVideoPlayer();
                args.Handled = true;
                return;
            }

            if (IsPhotoStageOpen)
            {
                ClosePhotoLightbox();
                args.Handled = true;
                return;
            }

            if (IsEchoStageOpen)
            {
                SetEchoNowPlayingStage(false);
                args.Handled = true;
                return;
            }

            if (ReaderWebSheet.Visibility == Visibility.Visible && !IsFocusInTextInput())
            {
                CloseReaderWebSheet();
                args.Handled = true;
                return;
            }

            if (_unified && MakawSettingsPanel is not null && MakawSettingsPanel.Visibility == Visibility.Visible && !IsFocusInTextInput())
            {
                MakawSettingsPanel.Visibility = Visibility.Collapsed;
                args.Handled = true;
                return;
            }
        }

        if (args.Key == VirtualKey.F12 && !_paletteOpen && _unified && InBrowser &&
            !KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Shift) && !KeyIsDown(VirtualKey.Menu))
        {
            if (Execute("BrowserDevTools")) { args.Handled = true; return; }
        }

        if ((args.Key == VirtualKey.Left || args.Key == VirtualKey.Right) && !_paletteOpen && _unified &&
            _panel == ShellPanel.Reader && !_showingDocsLibrary &&
            _activeDocTool == ActiveDocTool.SpecialViewer && _activeSpecialKind == "cbz" && !IsFocusInTextInput())
        {
            MoveSpecialComicPage(args.Key == VirtualKey.Right ? 1 : -1);
            args.Handled = true;
            return;
        }

        if (args.Key == VirtualKey.F2 && !_paletteOpen && _unified && _panel == ShellPanel.Reader &&
            !_showingDocsLibrary && _activeDocTool == ActiveDocTool.SheetsStudio && !IsFocusInTextInput())
        {
            EnterSheetEditMode();
            args.Handled = true;
            return;
        }

        if (args.Key == VirtualKey.F5 && !_paletteOpen)
        {
            if (_unified && _panel == ShellPanel.Reader && !_showingDocsLibrary &&
                _activeDocTool == ActiveDocTool.SlidesStudio && !_slidesPresenting)
            {
                SetSlidesPresentMode(true, fromStart: !KeyIsDown(VirtualKey.Shift));
                args.Handled = true;
                return;
            }
            if (_unified && InStudio && CanUseStudio)
            {
                args.Handled = Execute("TerminalRunFile");
                if (args.Handled) return;
            }
        }

        if (args.Key == VirtualKey.N && !_paletteOpen && _unified &&
            KeyIsDown(VirtualKey.Control) && KeyIsDown(VirtualKey.Shift) && !KeyIsDown(VirtualKey.Menu))
        {
            args.Handled = Execute("BrowserNewPrivate");
            if (args.Handled) return;
        }

        if (args.Key == VirtualKey.T && !_paletteOpen && _unified && InBrowser &&
            KeyIsDown(VirtualKey.Control) && KeyIsDown(VirtualKey.Shift) && !KeyIsDown(VirtualKey.Menu))
        {
            args.Handled = Execute("BrowserReopenClosed");
            if (args.Handled) return;
        }

        if (args.Key == VirtualKey.F && !_paletteOpen && _unified && InStudio && _studio.Project is not null &&
            KeyIsDown(VirtualKey.Control) && KeyIsDown(VirtualKey.Shift) && !KeyIsDown(VirtualKey.Menu))
        {
            SetStudioSideMode(searchMode: true);
            args.Handled = true;
            return;
        }

        if (!_paletteOpen && _unified && _panel == ShellPanel.Reader && !_showingDocsLibrary &&
            KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Menu))
        {
            if (args.Key == VirtualKey.Z && !IsFocusInTextInput())
            {
                if (_activeDocTool == ActiveDocTool.SheetsStudio) { UndoSpreadsheet(); args.Handled = true; return; }
                if (_activeDocTool == ActiveDocTool.SlidesStudio) { UndoSlidesStudio(); args.Handled = true; return; }
            }
            if (args.Key == VirtualKey.Y && !IsFocusInTextInput())
            {
                if (_activeDocTool == ActiveDocTool.SheetsStudio) { RedoSpreadsheet(); args.Handled = true; return; }
                if (_activeDocTool == ActiveDocTool.SlidesStudio) { RedoSlidesStudio(); args.Handled = true; return; }
            }
        }

        if (!_paletteOpen && _slidesPresenting)
        {
            if (args.Key is VirtualKey.Right or VirtualKey.Space or VirtualKey.PageDown) { StepPresentationSlide(1); args.Handled = true; return; }
            if (args.Key is VirtualKey.Left or VirtualKey.PageUp) { StepPresentationSlide(-1); args.Handled = true; return; }
        }

        if (!_paletteOpen && !IsFocusInTextInput() && !KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Menu))
        {
            if (IsVideoStageOpen)
            {
                if (args.Key is VirtualKey.Space or VirtualKey.K) { ToggleVideoPlayPause(); args.Handled = true; return; }
                if (args.Key == VirtualKey.F) { ToggleFullScreen(); args.Handled = true; return; }
                if (args.Key == VirtualKey.P) { ToggleVideoCompactOverlay(); args.Handled = true; return; }
                if (args.Key == VirtualKey.S) { ToggleVideoSubtitles(); args.Handled = true; return; }
                if (args.Key == VirtualKey.M) { ToggleVideoMute(); args.Handled = true; return; }
                if (args.Key is VirtualKey.Left or VirtualKey.J) { SeekVideoBy(TimeSpan.FromSeconds(-10)); args.Handled = true; return; }
                if (args.Key is VirtualKey.Right or VirtualKey.L) { SeekVideoBy(TimeSpan.FromSeconds(10)); args.Handled = true; return; }
            }
            else if (IsPhotoStageOpen)
            {
                if (args.Key == VirtualKey.Left) { StepPhoto(-1); args.Handled = true; return; }
                if (args.Key == VirtualKey.Right) { StepPhoto(1); args.Handled = true; return; }
                if (args.Key == VirtualKey.R) { RotatePhoto(); args.Handled = true; return; }
                if (args.Key == VirtualKey.I) { TogglePhotoInfoPanel(); args.Handled = true; return; }
                if (args.Key == VirtualKey.Number0) { Execute("PhotoZoomFit"); args.Handled = true; return; }
                if (args.Key == VirtualKey.F) { ToggleFullScreen(); args.Handled = true; return; }
            }
            else if (_panel == ShellPanel.Music && _mediaSection == MediaSection.Music)
            {
                if (args.Key == VirtualKey.Q) { ToggleMusicQueueDrawer(); args.Handled = true; return; }
            }
        }

        if ((args.Key == (VirtualKey)0xBF || args.OriginalKey == (VirtualKey)0xBF) &&
            !args.KeyStatus.WasKeyDown &&
            KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Shift) && !KeyIsDown(VirtualKey.Menu) &&
            !KeyIsDown(VirtualKey.LeftWindows) && !KeyIsDown(VirtualKey.RightWindows))
        {
            if (_unified && InStudio && StudioEditorFocused())
            {
                ToggleStudioLineComment();
                args.Handled = true;
                return;
            }
            if (_initialized && !_closing && !_studioClosePrompt && !_paletteOpen)
            {
                args.Handled = Execute("HelpShortcuts");
                return;
            }
        }

        if (args.Key == VirtualKey.M && !_paletteOpen && InTerminal && CanUseStudio &&
            KeyIsDown(VirtualKey.Control) && KeyIsDown(VirtualKey.Shift) && !KeyIsDown(VirtualKey.Menu))
        {
            args.Handled = Execute("TerminalMaximize");
            if (args.Handled) return;
        }

        if (!_paletteOpen && _unified)
        {
            var ctrl = KeyIsDown(VirtualKey.Control);
            var shift = KeyIsDown(VirtualKey.Shift);
            var alt = KeyIsDown(VirtualKey.Menu);

            // Alt+Left -> Workspace back navigation (outside Compass where Alt+Left navigates web history)
            if (args.Key == VirtualKey.Left && alt && !ctrl && !shift && !InBrowser)
            {
                if (Execute("NavigateBack")) { args.Handled = true; return; }
            }

            // Alt+Up -> Up to parent folder in Folio, Files, or Anvil
            if (args.Key == VirtualKey.Up && alt && !ctrl && !shift)
            {
                if (_panel == ShellPanel.Reader && _showingDocsLibrary && Execute("DocsLibUp")) { args.Handled = true; return; }
                if (_panel == ShellPanel.Files && Execute("FilesUp")) { args.Handled = true; return; }
                if (InStudio && Execute("StudioParent")) { args.Handled = true; return; }
            }

            // F5 -> Refresh folder in Folio, Lounge, or Iris (when not in Slides/Anvil where F5 is Present/Run)
            if (args.Key == VirtualKey.F5 && !ctrl && !shift && !alt)
            {
                if (_panel == ShellPanel.Reader && _showingDocsLibrary && Execute("DocsLibRefresh")) { args.Handled = true; return; }
                if (CanBrowseVideos && Execute("VideoRefresh")) { args.Handled = true; return; }
                if (_panel == ShellPanel.Music && _mediaSection == MediaSection.Music && Execute("MusicRefresh")) { args.Handled = true; return; }
                if (CanBrowsePhotos && Execute("PhotoRefresh")) { args.Handled = true; return; }
            }

            // Ctrl+L -> Focus Folio library filter (Compass already owns Ctrl+L for Omnibox)
            if (args.Key == VirtualKey.L && ctrl && !shift && !alt && _panel == ShellPanel.Reader && _showingDocsLibrary)
            {
                DocsLibrarySearch.Focus(FocusState.Programmatic);
                DocsLibrarySearch.SelectAll();
                args.Handled = true;
                return;
            }

            // Ctrl+N -> New file in Anvil or new Docs document in Folio
            if (args.Key == VirtualKey.N && ctrl && !shift && !alt)
            {
                if (InStudio && Execute("StudioNewFile")) { args.Handled = true; return; }
                if (_panel == ShellPanel.Reader && _showingDocsLibrary && Execute("DocsNewDoc")) { args.Handled = true; return; }
            }

            // Anvil IDE workspace, navigation, build, format & refactoring shortcuts
            if (InStudio && CanUseStudio)
            {
                if (args.Key == VirtualKey.O && ctrl && !shift && !alt && Execute("StudioOpenSingleFile")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.S && ctrl && shift && !alt && Execute("StudioSaveAs")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.S && ctrl && !shift && alt && Execute("StudioSaveAll")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.P && ctrl && shift && !alt && Execute("StudioQuickOpenFile")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.B && ctrl && shift && !alt && Execute("StudioBuildProject")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.G && ctrl && !shift && !alt && Execute("StudioGotoLine")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.F && !ctrl && shift && alt && Execute("StudioFormatDocument")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.Down && !ctrl && shift && alt && StudioEditorFocused() && Execute("StudioDuplicateLine")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.F12 && !ctrl && !shift && !alt && Execute("StudioGotoDefinition")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.F8 && !ctrl && !shift && !alt && Execute("StudioProblemsNext")) { args.Handled = true; return; }
                if (args.Key == VirtualKey.F2 && !ctrl && !shift && !alt && StudioEditorFocused() && Execute("StudioRenameSymbol")) { args.Handled = true; return; }
            }

            // Ctrl+Tab / Ctrl+Shift+Tab -> Cycle tabs in Compass or Anvil
            if (args.Key == VirtualKey.Tab && ctrl && !alt)
            {
                var step = shift ? -1 : 1;
                if (InBrowser && _tabs.Count > 1)
                {
                    var cur = Math.Max(0, BrowserTabStrip.SelectedIndex);
                    BrowserTabStrip.SelectedIndex = ((cur + step) % _tabs.Count + _tabs.Count) % _tabs.Count;
                    args.Handled = true;
                    return;
                }
                if (InStudio && _studioTabs.Count > 1)
                {
                    var cur = Math.Max(0, StudioTabStrip.SelectedIndex);
                    StudioTabStrip.SelectedIndex = ((cur + step) % _studioTabs.Count + _studioTabs.Count) % _studioTabs.Count;
                    args.Handled = true;
                    return;
                }
            }

            // Ctrl+Shift+Z -> Redo across editable Document studios
            if (args.Key == VirtualKey.Z && ctrl && shift && !alt && _panel == ShellPanel.Reader && !_showingDocsLibrary)
            {
                var redoCmd = _activeDocTool switch
                {
                    ActiveDocTool.DocsStudio => "DocsRedo",
                    ActiveDocTool.SheetsStudio => "SheetRedo",
                    ActiveDocTool.SlidesStudio => "SlidesRedo",
                    ActiveDocTool.LatexStudio => "LatexRedo",
                    ActiveDocTool.Text => "TextRedo",
                    _ => null,
                };
                if (redoCmd is not null && Execute(redoCmd)) { args.Handled = true; return; }
            }

            // Ctrl + (= / - / 0) -> Zoom in PDF, Iris Lightbox, or Compass
            if (ctrl && !alt)
            {
                var isZoomIn = args.Key is VirtualKey.Add or (VirtualKey)187;
                var isZoomOut = args.Key is VirtualKey.Subtract or (VirtualKey)189;
                var isZoomReset = args.Key is VirtualKey.Number0 or VirtualKey.NumberPad0;
                if (isZoomIn || isZoomOut || isZoomReset)
                {
                    if (IsPhotoStageOpen)
                    {
                        if (isZoomIn && Execute("PhotoZoomIn")) { args.Handled = true; return; }
                        if (isZoomOut && Execute("PhotoZoomOut")) { args.Handled = true; return; }
                        if (isZoomReset && Execute("PhotoZoomFit")) { args.Handled = true; return; }
                    }
                    else if (HasPdf)
                    {
                        if (isZoomIn && Execute("ZoomIn")) { args.Handled = true; return; }
                        if (isZoomOut && Execute("ZoomOut")) { args.Handled = true; return; }
                        if (isZoomReset && Execute("ZoomReset")) { args.Handled = true; return; }
                    }
                    else if (InBrowser && (args.Key is (VirtualKey)187 or (VirtualKey)189 or VirtualKey.NumberPad0))
                    {
                        if (isZoomIn && Execute("BrowserZoomIn")) { args.Handled = true; return; }
                        if (isZoomOut && Execute("BrowserZoomOut")) { args.Handled = true; return; }
                        if (isZoomReset && Execute("BrowserZoomReset")) { args.Handled = true; return; }
                    }
                    else if (InStudio && _studio.Document is not null)
                    {
                        if (isZoomIn && Execute("StudioZoomIn")) { args.Handled = true; return; }
                        if (isZoomOut && Execute("StudioZoomOut")) { args.Handled = true; return; }
                        if (isZoomReset && Execute("StudioZoomReset")) { args.Handled = true; return; }
                    }
                }
            }
        }
    }

    private bool IsFocusInTextInput()
    {
        if (Root.XamlRoot is not { } root) return false;
        return FocusManager.GetFocusedElement(root) is TextBox or PasswordBox;
    }
}
