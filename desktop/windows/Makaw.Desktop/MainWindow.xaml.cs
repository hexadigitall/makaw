using System.Diagnostics;
using System.Runtime.InteropServices;
using Makaw.Desktop.Application;
using Makaw.Desktop.Data;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Makaw.Desktop.QA;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics;
using Windows.Storage;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow : Window
{
    private readonly ReaderStateStore _store;
    private readonly ReaderWorkspace _reader;
    private readonly bool _unified;
    private readonly bool _docxPreview;
    private ConPtyProof? _terminalProof;
    private WebView2Proof? _browserProof;
    private readonly nint _handle;
    private readonly CancellationTokenSource _lifetime = new();
    private readonly Dictionary<string, Command> _commands = new(StringComparer.Ordinal);
    private Control[] _commandControls = [];
    private IReadOnlyList<DocumentState> _recent = [];
    private Task _work = Task.CompletedTask;
    private string? _pendingFile;
    private string? _lastSearch;
    private RectInt32 _normalBounds;
    private bool _initialized;
    private bool _working;
    private bool _closing;
    private bool _allowClose;
    private ShellPanel _panel;
    private bool _sidebarExpanded = true;
    private bool _inspectorPinned = true;
    private bool _inspectorPeek;
    private double _sidebarWidth = 240;
    private double _inspectorWidth = 280;
    private readonly HashSet<ShellPanel> _scrollEnhancedPanels = [];
    private readonly Dictionary<ShellPanel, string> _panelStatus = [];
    private bool _chromeScrollEnhanced;

    private enum ShellPanel { Home, Reader, Files, Browser, Music, Gallery, Studio }
    private sealed record Command(Action Run, Func<bool> CanRun);
    private readonly record struct StartupReadData((WindowState? Window, List<DocumentState> Recent) Reader, BrowserSessionRead BrowserRestore, string Theme);
    private Task<StartupReadData>? _startupRead;
    private bool _titleBarThemeApplied;

    internal MainWindow(string profile, QaPreview preview)
    {
        _profilePath = profile;
        _store = new ReaderStateStore(profile);
        _unified = preview == QaPreview.Unified;
        _docxPreview = _unified || preview == QaPreview.Docx;
        _browserPreview = _unified || preview is QaPreview.Browser or QaPreview.BrowserSession or QaPreview.BrowserDownloads or QaPreview.Music;
        _downloadsPreview = _unified || preview == QaPreview.BrowserDownloads;
        if (_downloadsPreview) _downloadJournal = new DownloadStageJournal(profile);
        if (_unified || preview == QaPreview.BrowserSession) _browserSessions = new BrowserSessionStore(profile);
        if (_unified) _browserLibrary = new BrowserLibraryStore(profile);
        _studioPreview = _unified || preview is QaPreview.Studio or QaPreview.StudioTerminal;
        _terminalPreview = _unified || preview == QaPreview.StudioTerminal;
        _terminalScratch = Path.Combine(profile, "terminal-scratch");
        _musicPreview = _unified || preview == QaPreview.Music;
        _browserDataPath = Path.Combine(profile, "browser-webview2");
        _shellTitle = preview switch
        {
            QaPreview.Unified => "Makaw",
            QaPreview.Music => "Makaw Media QA",
            QaPreview.Docx => "Makaw DOCX QA",
            QaPreview.Studio => "Makaw Studio QA",
            QaPreview.StudioTerminal => "Makaw Studio Terminal QA",
            QaPreview.Browser => "Makaw Browser QA",
            QaPreview.BrowserSession => "Makaw Browser Session QA",
            QaPreview.BrowserDownloads => "Makaw Browser Downloads QA",
            _ => "Makaw Desktop QA",
        };
        _reader = new ReaderWorkspace(_store, _docxPreview);
        // Read durable home/window/browser/theme state while XAML is still loading.
        _startupRead = Task.Run(() => new StartupReadData(
            _store.ReadStartupState(_docxPreview),
            _browserSessions?.Read() ?? default,
            ReadShellThemePreference()));
        Makaw.Desktop.Platform.StartupTrace.Mark("window.ctor.beforeInitializeComponent");
        InitializeComponent();
        Makaw.Desktop.Platform.StartupTrace.Mark("window.ctor.afterInitializeComponent");
        InitializeShellChrome();
        Makaw.Desktop.Platform.StartupTrace.Mark("window.ctor.afterShellChrome");
        if (_unified)
        {
            HomeQuickActions.Visibility = Visibility.Collapsed;
            EmptyContinue.Text = "Open a PDF, DOCX, EPUB, XLSX, PPTX, LaTeX, or text file to start reading.";
            ReaderEmpty.Text = "Open a PDF, DOCX, EPUB, XLSX, PPTX, LaTeX, or text file, or pick one from Documents Library.";
            RecentSearch.PlaceholderText = "Find recent documents";
            AutomationProperties.SetName(RecentSearch, "Find recent documents");
            FilesSummary.Text = "Browse a local folder. Open PDF, DOCX, EPUB, XLSX, PPTX, LaTeX, or text files in Documents.";
        }
        else if (_docxPreview)
        {
            EmptyContinue.Text = "Open a PDF or DOCX to start reading.";
            ReaderEmpty.Text = "Open a PDF or DOCX, or drop one here from Explorer.";
            RecentSearch.PlaceholderText = "Find recent documents";
            AutomationProperties.SetName(RecentSearch, "Find recent documents");
            FilesSummary.Text = "Browse a local folder. Open PDFs and DOCX files in the Reader.";
        }
        Title = _shellTitle;
        _handle = WinRT.Interop.WindowNative.GetWindowHandle(this);
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "makaw.ico"));
        AppWindow.Closing += OnClosing;
        AppWindow.Changed += OnWindowChanged;
        Makaw.Desktop.Platform.StartupTrace.Mark("window.ctor.beforeRegisterCommands");
        RegisterCommands();
        Makaw.Desktop.Platform.StartupTrace.Mark("window.ctor.afterRegisterCommands");
        PageViewport.SizeChanged += (_, _) => FitImageWidth();
        PageViewport.AddHandler(UIElement.PointerWheelChangedEvent, new PointerEventHandler(OnPdfViewportPointerWheelChanged), handledEventsToo: true);
        DocxViewport.AddHandler(UIElement.PointerWheelChangedEvent, new PointerEventHandler(OnDocxViewportPointerWheelChanged), handledEventsToo: true);
        Makaw.Desktop.Platform.StartupTrace.Mark("window.ctor.end");
    }

    private bool CanWork => _initialized && !_working && !_closing && !_studioClosePrompt;
    private bool HasReader => CanWork && _panel == ShellPanel.Reader && _reader.Current is not null;
    private bool HasPdf => HasReader && _reader.Current?.Source.IsDocx == false;

    internal void StartTerminalProof(string profile) => _terminalProof ??= new ConPtyProof(profile);

    internal void StartBrowserProof(string profile) => _browserProof ??= new WebView2Proof(Root, profile);

    internal void RequestOpenFile(string path)
    {
        if (_closing)
        {
            return;
        }

        _pendingFile = path;
        OpenPendingFile();
    }

    private void OnLoaded(object sender, RoutedEventArgs args)
    {
        Makaw.Desktop.Platform.StartupTrace.Mark("window.loaded.enter");
        Root.Loaded -= OnLoaded;
        StartWork(async cancellationToken =>
        {
            var startup = await (_startupRead ??= Task.Run(() => new StartupReadData(
                _store.ReadStartupState(_docxPreview),
                _browserSessions?.Read() ?? default,
                ReadShellThemePreference()))).WaitAsync(cancellationToken);
            var ((window, recent), browserRestore, themePref) = (startup.Reader, startup.BrowserRestore, startup.Theme);
            Makaw.Desktop.Platform.StartupTrace.Mark("window.loaded.afterStartupData");

            if (window is not null)
            {
                _sidebarWidth = Math.Clamp(window.SidebarWidth, 180, 320);
                _inspectorWidth = Math.Clamp(window.InspectorWidth, 240, 360);
                _sidebarExpanded = window.SidebarVisible;
                _inspectorPinned = window.InspectorVisible;
            }

            _normalBounds = WindowPlacement.Restore(AppWindow, _handle, window);
            _browserRestore = browserRestore;
            LoadAnvilLayout();
            ApplySplitterCursors();
            _initialized = true;
            _recent = recent;
            _themePreference = themePref;
            ApplyThemePreference(_themePreference, save: false);
            UpdateTitleBarInsets();
            RefreshHome();
            UpdateLayout();
            SetStatus(_unified
                ? (recent.Count == 0 ? "Ready · Perch, Lounge, Folio, Compass, Anvil & Iris" : "Reading activity restored")
                : (recent.Count == 0 ? (_docxPreview ? "Ready to open a PDF or DOCX" : "Ready to open a PDF") : "Reading activity restored"));
            if (_unified)
            {
                EnsureAppSettingsLoaded();
                if (!string.Equals(_appSettings.DefaultWorkspace, "Home", StringComparison.OrdinalIgnoreCase))
                {
                    switch (_appSettings.DefaultWorkspace)
                    {
                        case "Compass": ShowBrowser(); break;
                        case "Folio": ShowWorkspace(true); break;
                        case "Lounge": ShowPanel(ShellPanel.Music); break;
                        case "Anvil": ShowStudio(); break;
                        case "Iris": ShowPanel(ShellPanel.Gallery); break;
                    }
                }
            }
            else
            {
                if (_musicPreview) { ShowPanel(ShellPanel.Music); }
                else if (_browserPreview) { ShowBrowser(); }
                else if (_studioPreview) { ShowStudio(); }
            }

            Makaw.Desktop.Platform.StartupTrace.Mark("window.loaded.afterReadyUi");
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                if (!_closing) AttachScrollEnhancersForPanel(_panel);
            });
            StartDeferredStartupWork(cancellationToken);
        });
    }

    private async void StartDeferredStartupWork(CancellationToken cancellationToken)
    {
        if (_downloadJournal is null && _browserLibrary is null) return;
        try
        {
            var (bookmarks, history) = await Task.Run(() =>
            {
                _downloadJournal?.RecoverOrphans();
                return _browserLibrary?.ReadStartupLibrary() ?? ([], []);
            }, cancellationToken);

            if (cancellationToken.IsCancellationRequested || _closing) return;
            DispatcherQueue.TryEnqueue(() => ApplyDeferredBrowserLibrary(bookmarks, history));
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { }
        catch (Exception ex)
        {
            Debug.WriteLine($"Deferred startup work: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
    }

    private void AttachScrollEnhancersForPanel(ShellPanel panel)
    {
        if (!_chromeScrollEnhanced)
        {
            _chromeScrollEnhanced = true;
            ScrollEnhancer.AttachAll(AppTitleBar);
        }
        if (!_scrollEnhancedPanels.Add(panel)) return;
        DependencyObject? target = panel switch
        {
            ShellPanel.Home => HomePage,
            ShellPanel.Reader => DocumentsPage,
            ShellPanel.Files => FilesPage,
            ShellPanel.Browser => BrowserPage,
            ShellPanel.Music => MediaPage,
            ShellPanel.Gallery => GalleryPage,
            ShellPanel.Studio => StudioPage,
            _ => null,
        };
        if (target is not null) ScrollEnhancer.AttachAll(target);
    }

    private void RegisterCommands()
    {
        Add("Open", StartPicker, () => CanWork, VirtualKey.O);
        if (_unified) Add("QuickOpen", ToggleCommandPalette, () => _initialized && !_closing && !_studioClosePrompt, VirtualKey.P);
        else Add("QuickOpen", () => { ShowWorkspace(false); RecentSearch.Focus(FocusState.Programmatic); }, () => CanWork && !InStudio, VirtualKey.P);
        Add("Continue", () => RequestOpenFile(_recent[0].Source.Path), () => CanWork && _recent.Count > 0);
        Add("OpenSelected", () => RequestOpenFile(((DocumentState)RecentList.SelectedItem).Source.Path),
            () => CanWork && RecentList.SelectedItem is DocumentState);
        Add("Home", () => ShowWorkspace(false), () => !_closing && !StudioModalOrWork, VirtualKey.Number1);
        Add("Documents", () => ShowWorkspace(true), () => !_closing && !StudioModalOrWork, VirtualKey.Number3);
        Add("Previous", () => { if (_pdfContinuousMode && HasPdf) ScrollContinuousToPage(_pdfContinuousCurrentPage - 1); else TurnTo(_reader.Current!.Page - 1); },
            () => HasReader && (_pdfContinuousMode && HasPdf ? _pdfContinuousCurrentPage > 1 : _reader.Current!.Page > 1));
        Add("Next", () => { if (_pdfContinuousMode && HasPdf) ScrollContinuousToPage(_pdfContinuousCurrentPage + 1); else TurnTo(_reader.Current!.Page + 1); },
            () => HasReader && (_pdfContinuousMode && HasPdf ? _pdfContinuousCurrentPage < _reader.Current!.PageCount : _reader.Current!.Page < _reader.Current.PageCount));
        Add("FindFocus", FocusLocalSearch,
            () => HasReader ||
                  (_unified && CanWork && _panel == ShellPanel.Reader && (_showingDocsLibrary || IsEditableDocTool)) ||
                  (CanWork && _panel == ShellPanel.Music) ||
                  (_unified && InBrowser && ActiveTab?.Engine?.State == BrowserLoadState.Ready) ||
                  (_unified && InStudio && _studio.Document is not null),
            VirtualKey.F);
        Add("Find", () => StartWork(t => FindAsync(t, forward: true)), () => HasReader);
        Add("Bookmark", () =>
        {
            if (InBrowser) ToggleCurrentPageBookmark();
            else StartWork(BookmarkAsync);
        }, () => HasReader || (_unified && InBrowser && ActiveTab?.Engine?.Address is not null), VirtualKey.D);
        Add("Details", ToggleDetails, () => HasReader, VirtualKey.I);
        Add("ToggleSidebar", () =>
        {
            if (_unified && _panel == ShellPanel.Studio)
            {
                _studioExplorerVisible = !_studioExplorerVisible;
                UpdateStudioExplorerWidth();
                RefreshCommands();
            }
            else if (!_unified || _panel == ShellPanel.Home)
            {
                if (IsAutoFocusPanel(_panel)) _sidebarAutoCompactOverride = !_sidebarAutoCompactOverride;
                else _sidebarExpanded = !_sidebarExpanded;
                UpdateLayout();
            }
        }, () => !_closing && !_isFullScreen && (!_unified || _panel is ShellPanel.Home or ShellPanel.Studio), VirtualKey.B);
        Add("ResetPanes", () => { _sidebarWidth = 220; _inspectorWidth = 280; UpdateLayout(); }, () => !_closing);
        Add("PageText", () => StartWork(ShowPageTextAsync), () => HasPdf);
        Add("Reveal", () => StartWork(RevealAsync), () => HasReader);
        Add("ZoomIn", () => Zoom(Math.Min(PageViewport.ZoomFactor + 0.25f, 3)), () => HasPdf);
        Add("ZoomOut", () => Zoom(Math.Max(PageViewport.ZoomFactor - 0.25f, 1)), () => HasPdf);
        Add("ZoomReset", () => Zoom(1), () => HasPdf);
        Add("Exit", BeginClose, () => !_closing && !StudioModalOrWork);

        _commandControls = [OpenMenu, QuickOpenMenu, HomeOpen, HomeDocFallbackOpen, ContinueButton, OpenSelected,
            PreviousPage, NextPage, FindButton, DetailsButton,
            BookmarkButton, BookmarkContext, RevealContext, RevealButton, TextButton, ZoomInButton, ZoomOutButton, FitPageButton,
            PdfBarZoomOutButton, PdfBarZoomFitButton, PdfBarZoomInButton,
            ReaderFullScreenButton,
            .. (_unified ? new Control[] { HomeQuickBrowser, HomeQuickMedia, HomeQuickFiles, HomeQuickStudio } : []),
            .. RegisterShellCommands(), .. RegisterHelpAndThemeCommands(), .. RegisterHomeCommands(), .. RegisterPrivacyAndSettingsCommands(), .. RegisterDocumentsLibraryCommands(), .. RegisterFolioCraftCommands(),
            .. RegisterDocsStudioCommands(), .. RegisterDocsProCommands(), .. RegisterDocsCitationsCommands(), .. RegisterSheetsStudioCommands(), .. RegisterSlidesStudioCommands(), .. RegisterLatexStudioCommands(), .. RegisterFolioAiToolsCommands(), .. RegisterFolioInsertGalleryCommands(), .. RegisterParityWave2Commands(),
            .. RegisterFilesCommands(), .. RegisterBrowserCommands(), .. RegisterBrowserLibraryCommands(), .. RegisterNewsDiscoverCommands(), .. RegisterBrowserAssistantCommands(), .. RegisterMusicCommands(), .. RegisterMediaCommands(), .. RegisterMediaCraftCommands(), .. RegisterContinuityAndMediaProCommands(), .. RegisterIrisAndEqCommands(), .. RegisterIrisStudioProCommands(), .. RegisterMediaUxProCommands(), .. RegisterEchoDiscoverCommands(), .. RegisterAnvilIdeCommands(), .. RegisterFileSelectionCommands(), .. RegisterStudioCommands(), .. RegisterStudioMonacoCommands(), .. RegisterStudioSftpCommands(), .. RegisterStudioGitCommands(), .. RegisterStudioGitHubCommands(), .. RegisterStudioPreviewCommands(), .. RegisterTerminalCommands(), .. RegisterTerminalEcosystemCommands(), .. RegisterAiToolCommands()];
        Makaw.Desktop.Platform.StartupTrace.Mark("window.commands.afterArrays");
        var closeAccelerator = new KeyboardAccelerator { Key = VirtualKey.W, Modifiers = VirtualKeyModifiers.Control };
        closeAccelerator.Invoked += (_, args) =>
        {
            if (InBrowser) args.Handled = Execute("BrowserClose");
            else if (InStudio && StudioEditorFocused()) args.Handled = Execute("StudioClose");
            else if (_unified && _panel == ShellPanel.Reader && !_showingDocsLibrary) args.Handled = Execute("DocsCloseDocument");
        };
        Root.KeyboardAccelerators.Add(closeAccelerator);
        if (_unified)
        {
            var docSaveAccelerator = new KeyboardAccelerator { Key = VirtualKey.S, Modifiers = VirtualKeyModifiers.Control };
            docSaveAccelerator.Invoked += (_, args) =>
            {
                if (_panel == ShellPanel.Reader && !_showingDocsLibrary)
                {
                    args.Handled = _activeDocTool switch
                    {
                        ActiveDocTool.DocsStudio => Execute("DocsSave"),
                        ActiveDocTool.SheetsStudio => Execute("SheetSave"),
                        ActiveDocTool.SlidesStudio => Execute("SlidesSave"),
                        ActiveDocTool.LatexStudio => Execute("LatexSave"),
                        ActiveDocTool.Text => Execute("TextSave"),
                        _ => false,
                    };
                }
            };
            Root.KeyboardAccelerators.Add(docSaveAccelerator);

            var docNewAccelerator = new KeyboardAccelerator { Key = VirtualKey.N, Modifiers = VirtualKeyModifiers.Control };
            docNewAccelerator.Invoked += (_, args) =>
            {
                if (_panel == ShellPanel.Reader && !_showingDocsLibrary)
                {
                    args.Handled = _activeDocTool switch
                    {
                        ActiveDocTool.SheetsStudio => Execute("DocsNewBlankSheet"),
                        ActiveDocTool.SlidesStudio => Execute("DocsNewBlankSlides"),
                        ActiveDocTool.LatexStudio => Execute("DocsNewBlankLatex"),
                        ActiveDocTool.Text => Execute("DocsNewBlankNote"),
                        _ => Execute("DocsNewBlankDoc"),
                    };
                }
            };
            Root.KeyboardAccelerators.Add(docNewAccelerator);

            var docReplaceAccelerator = new KeyboardAccelerator { Key = VirtualKey.H, Modifiers = VirtualKeyModifiers.Control };
            docReplaceAccelerator.Invoked += (_, args) =>
            {
                if (_panel == ShellPanel.Reader && !_showingDocsLibrary && IsEditableDocTool)
                {
                    args.Handled = Execute("DocsFindOpen");
                }
            };
            Root.KeyboardAccelerators.Add(docReplaceAccelerator);
        }
        Makaw.Desktop.Platform.StartupTrace.Mark("window.commands.beforeRefresh");
        RefreshCommands();
        Makaw.Desktop.Platform.StartupTrace.Mark("window.commands.afterRefresh");
    }

    private void Add(string name, Action run, Func<bool> available, VirtualKey? key = null,
        VirtualKeyModifiers modifiers = VirtualKeyModifiers.Control, Func<bool>? shortcutContext = null)
    {
        _commands.Add(name, new Command(run, available));
        if (key is { } shortcut)
        {
            var accelerator = new KeyboardAccelerator { Key = shortcut, Modifiers = modifiers };
            accelerator.Invoked += (_, args) =>
            {
                args.Handled = (shortcutContext?.Invoke() ?? true) && Execute(name);
            };
            Root.KeyboardAccelerators.Add(accelerator);
        }
    }

    private void OnCommand(object sender, RoutedEventArgs args)
    {
        if (sender is FrameworkElement { Tag: string name })
        {
            Execute(name);
        }
    }

    private bool Execute(string name)
    {
        if (_commands.TryGetValue(name, out var command))
        {
            if (command.CanRun())
            {
                command.Run();
                return true;
            }
            // Busy-gated commands (CanWork) previously failed silently —
            // e.g. File > New Document appeared dead while an operation ran.
            if (_working)
            {
                SetStatus("Please wait — Makaw is finishing the current operation.");
            }
        }
        return false;
    }

    private void RefreshCommands()
    {
        foreach (var control in _commandControls)
        {
            var enabled = _commands[(string)control.Tag].CanRun();
            if (control.IsEnabled != enabled) control.IsEnabled = enabled;
        }
        if (_studioPreview)
        {
            var readOnly = !CanUseStudio;
            if (StudioEditor.IsReadOnly != readOnly) StudioEditor.IsReadOnly = readOnly;
            if (_unified && _studioMonacoReady && _studioMonacoLastReadOnly != readOnly) SyncStudioMonacoOptions();
        }
        if (_terminalPreview)
        {
            var readOnly = !InTerminal || !CanUseStudio || _studioTerminal is null;
            if (TerminalCommand.IsReadOnly != readOnly) TerminalCommand.IsReadOnly = readOnly;
        }
    }

    private void OpenPendingFile()
    {
        if (CanWork && _pendingFile is { } path)
        {
            _pendingFile = null;
            StartWork(token => OpenAsync(path, token));
        }
    }

    private void StartWork(Func<CancellationToken, Task> work, Action? onIdle = null)
    {
        if (_working || _closing)
        {
            return;
        }

        _working = true;
        Issue.IsOpen = false;
        RefreshCommands();
        _work = RunWorkAsync(work, _lifetime.Token, onIdle);
    }

    private async Task RunWorkAsync(Func<CancellationToken, Task> work, CancellationToken cancellationToken,
        Action? onIdle)
    {
        try
        {
            await work(cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { }
        catch (Exception ex)
        {
            Debug.WriteLine($"Reader operation: {ex.GetType().Name} (0x{ex.HResult:X8})");
            ShowIssue(ex switch
            {
                ReaderException => ex.Message,
                FileNotFoundException or DirectoryNotFoundException => _docxPreview ? "The file could not be found. Locate it and open it again."
                    : "The PDF could not be found. Locate it and open it again.",
                UnauthorizedAccessException => "Makaw can’t access this file or profile. Check its permissions and try again.",
                Microsoft.Data.Sqlite.SqliteException => _docxPreview
                    ? "Makaw couldn’t read or save the reading profile. Your source file was not changed."
                    : "Makaw couldn’t read or save the reading profile. Your source PDF was not changed.",
                NotSupportedException or ArgumentException when _docxPreview => "Choose a supported local PDF or DOCX file.",
                _ => _docxPreview ? "Makaw couldn’t read the file. Close it in other apps and try opening it again."
                    : "Makaw couldn’t complete this PDF operation. Try again, or open a readable PDF without a password.",
            });
        }
        finally
        {
            _working = false;
            if (_unified && !_closing && !cancellationToken.IsCancellationRequested)
            {
                UpdateTitleNavigation();
            }
            RefreshCommands();
            if (_pendingFile is not null && CanWork)
            {
                DispatcherQueue.TryEnqueue(OpenPendingFile);
            }
            else if (!_closing && !cancellationToken.IsCancellationRequested)
            {
                onIdle?.Invoke();
            }
        }
    }

    private void StartPicker()
    {
        // Disabling the command group can move focus before the native dialog
        // opens. Remember focus first, and restore only after commands re-enable.
        var previous = Root.XamlRoot is { } root ? FocusManager.GetFocusedElement(root) as Control : null;
        var opened = false;
        StartWork(async token => { opened = await PickFileAsync(token); }, () =>
        {
            if (!opened)
            {
                RestorePickerFocus(previous);
            }
        });
    }

    private void RestorePickerFocus(Control? previous, Control? fallback = null)
    {
        if (Root.XamlRoot is not { } root)
        {
            return;
        }

        if (previous is { IsLoaded: true, IsEnabled: true, IsTabStop: true, Visibility: Visibility.Visible } &&
            previous.XamlRoot == root && previous.Focus(FocusState.Programmatic))
        {
            return;
        }

        // A menu item or a control in a pane that was dismissed can no longer take focus.
        fallback ??= _panel switch { ShellPanel.Reader => _showingDocsLibrary ? DocsLibOpenFileBtn : DetailsButton, ShellPanel.Files => FilesChoose, _ => HomeOpen };
        fallback.Focus(FocusState.Programmatic);
    }

    private async Task<bool> PickFileAsync(CancellationToken cancellationToken)
    {
        string? path;
        try
        {
            path = await DocumentPicker.PickDocumentAsync(AppWindow.Id, _docxPreview, cancellationToken, allowExtra: _unified);
        }
        catch (Exception ex) when (ex is COMException or UnauthorizedAccessException)
        {
            cancellationToken.ThrowIfCancellationRequested();
            Debug.WriteLine($"File picker: {ex.GetType().Name} (0x{ex.HResult:X8})");
            ShowIssue(_docxPreview ? "Windows couldn’t open the file picker. Try again, or drop a PDF or DOCX here from Explorer."
                : "Windows couldn’t open the file picker. Try again, or drop a PDF here from Explorer.");
            return false;
        }

        if (path is null)
        {
            return false;
        }

        await OpenAsync(path, cancellationToken);
        return true;
    }

    private async Task OpenAsync(string path, CancellationToken cancellationToken, string? selectedRoot = null)
    {
        if (_unified && (PhotoItem.IsPhotoPath(path) || VideoItem.IsVideoPath(path) || MusicTrack.ContentTypeFor(path) is not null))
        {
            SetStatus("Opening media…");
            await OpenMediaFileAsync(path, cancellationToken);
            SetStatus("Media opened");
            return;
        }
        if (_unified && Path.GetExtension(path).Equals(".ai", StringComparison.OrdinalIgnoreCase) &&
            VectorAndCadService.IsPdfCompatibleAi(path))
        {
            SetStatus("Opening PDF-compatible Illustrator (.ai) in PDF Studio…");
        }
        else if (_unified && Path.GetExtension(path).Equals(".azw4", StringComparison.OrdinalIgnoreCase))
        {
            SetStatus("Opening Kindle Print Replica (.azw4)…");
            var azwPdfBytes = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(selectedRoot ?? Path.GetDirectoryName(path) ?? ".", path);
                return ShelfEbookAndComicService.TryExtractEmbeddedPdf(stream, out var extracted) ? extracted : null;
            }, cancellationToken);
            if (azwPdfBytes is { Length: > 0 })
            {
                var cacheDir = Path.Combine(string.IsNullOrEmpty(_profilePath) ? Path.GetTempPath() : _profilePath, "azw4-cache");
                Directory.CreateDirectory(cacheDir);
                var extractedPdfPath = Path.Combine(cacheDir, Path.GetFileNameWithoutExtension(path) + ".pdf");
                await File.WriteAllBytesAsync(extractedPdfPath, azwPdfBytes, cancellationToken);
                path = extractedPdfPath;
            }
            else
            {
                await OpenExtraDocumentAsync(path, selectedRoot, cancellationToken);
                return;
            }
        }
        else if (_unified && IsExtraDocumentPath(path))
        {
            await OpenExtraDocumentAsync(path, selectedRoot, cancellationToken);
            return;
        }
        if (_unified && FileReference.IsDocxPath(path))
        {
            SetStatus("Opening DOCX in Docs Studio…");
            var root = selectedRoot ?? Path.GetDirectoryName(path) ?? throw new NotSupportedException();
            var doc = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.OpenReadShared(root, path);
                return DocxBodyReader.Read(Path.GetFileName(path), stream, cancellationToken);
            }, cancellationToken);
            var imageStore = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            var markup = DocxWriter.DocxToEditableMarkup(doc, imageStore);
            var note = doc.HasOmissions
                ? "Opened in Docs Studio · Some complex Word elements were simplified; use Save As to preserve original"
                : imageStore.Count > 0
                    ? $"Opened in Docs Studio · {imageStore.Count} embedded figure(s), Equations, Symbols & PDF export"
                    : "Opened in Docs Studio · Equations, Symbols, .docx & PDF export";
            DisplayDocsStudio(path, Path.GetFileName(path), markup, note, imageStore);
            SetStatus($"{Path.GetFileName(path)} opened in Docs Studio");
            return;
        }
        SetStatus(_docxPreview && FileReference.IsDocxPath(path) ? "Opening DOCX…" : "Opening PDF…");
        _pdfPreferContinuous = true;
        _pdfContinuousCurrentPage = 1;
        using var surface = await _reader.OpenAsync(path, selectedRoot, RasterWidth(), cancellationToken);
        _lastSearch = null;
        FindText.Text = string.Empty;
        await DisplayLocationAsync(surface);
        await RefreshRecentAsync(cancellationToken);
        ShowWorkspace(true);
        var current = _reader.Current!;
        (current.Source.IsDocx ? DocxViewport : PageViewport).Focus(FocusState.Programmatic);
        var format = current.Source.IsDocx ? "DOCX" : "PDF";
        SetStatus(surface.SourceChanged
            ? $"The file changed. Opened the new version at {current.PositionName.ToLowerInvariant()} 1."
            : $"{format} opened");
    }

    private void TurnTo(int page) => StartWork(token => TurnToAsync(page, token));

    private async Task TurnToAsync(int number, CancellationToken cancellationToken)
    {
        if (_reader.Current is not { } current || number == current.Page || number < 1 || number > current.PageCount)
        {
            return;
        }

        var kind = current.PositionName.ToLowerInvariant();
        SetStatus($"Opening {kind} {number}…");
        using var surface = await _reader.MoveToAsync(number, RasterWidth(), cancellationToken);
        await DisplayLocationAsync(surface);
        await RefreshRecentAsync(cancellationToken);
        SetStatus($"On {kind} {number}");
    }

    private async Task DisplayLocationAsync(RenderedLocation surface)
    {
        var current = _reader.Current!;
        var docx = surface.Section is not null;
        UnloadCurrentDocumentResources(docx ? ActiveDocTool.DocxLegacy : ActiveDocTool.Pdf);
        _activeExtraDocPath = null;
        _activeEpub = null;
        _showingDocsLibrary = false;
        HideAllDocumentViewports();
        _activeDocTool = docx ? ActiveDocTool.DocxLegacy : ActiveDocTool.Pdf;
        _pdfRotationAngle = 0;
        _pdfContinuousMode = !docx && _unified && _pdfPreferContinuous;
        _pdfContinuousCurrentPage = current.Page;
        _pdfThumbsVisible = false;
        PdfContinuousToggleButton.IsChecked = _pdfContinuousMode;
        PdfThumbsToggleButton.IsChecked = false;
        PdfRotateTransform.Angle = 0;
        if (surface.Section is { } section)
        {
            DisplayDocx(section, surface.HasOmissions, current.PageLabel);
            PdfHostGrid.Visibility = Visibility.Collapsed;
            PdfImage.Source = null;
        }
        else if (_pdfContinuousMode)
        {
            PdfImage.Source = null;
            PdfImage.Visibility = Visibility.Collapsed;
            PdfContinuousPanel.Visibility = Visibility.Visible;
            PdfHostGrid.Visibility = Visibility.Visible;
            ApplyPdfThumbsVisibility();
            DocxViewport.Visibility = Visibility.Collapsed;
            ResetDocxContent();
            AutomationProperties.SetName(PdfViewportContent, current.PageLabel);
            BuildPdfContinuousPages(current.PageCount, current.Page);
            _ = EnsureVisibleContinuousPagesAsync(explicitCenterPage: current.Page);
        }
        else
        {
            var image = new BitmapImage();
            await image.SetSourceAsync(surface.Image!);
            PdfImage.Source = image;
            PdfImage.Visibility = Visibility.Visible;
            PdfContinuousPanel.Visibility = Visibility.Collapsed;
            PdfHostGrid.Visibility = Visibility.Visible;
            ApplyPdfThumbsVisibility();
            DocxViewport.Visibility = Visibility.Collapsed;
            ResetDocxContent();
            AutomationProperties.SetName(PdfViewportContent, current.PageLabel);
            AutomationProperties.SetName(PdfImage, current.PageLabel);
            FitImageWidth();
            PageViewport.ChangeView(0, 0, null, disableAnimation: true);
        }

        ReaderTitle.Text = InspectorTitle.Text = current.Title;
        InspectorLocation.Text = current.Location;
        PageStatus.Text = _pdfContinuousMode ? $"Page {current.Page} of {current.PageCount} (Scroll)" : current.PageLabel;
        Title = $"{_shellTitle} — {current.Title}";
        PdfRibbonBar.Visibility = Visibility.Visible;
        PdfJumpPageInput.Visibility = PdfZoomRow.Visibility = PdfContinuousToggleButton.Visibility = PdfThumbsToggleButton.Visibility =
            FindPrevButton.Visibility = _unified && !docx ? Visibility.Visible : Visibility.Collapsed;
        PdfJumpPageInput.Text = current.Page.ToString();
        PdfRotateButton.Visibility = PdfCopyTextButton.Visibility = PdfExportTextButton.Visibility =
            _unified && !docx ? Visibility.Visible : Visibility.Collapsed;
        if (!docx)
        {
            SelectPdfRibbonTab("Home", toggleCollapseIfSame: false);
            SyncPdfNoteForCurrentPage();
        }
        UpdateDocumentsViewMode();
        ReaderEmpty.Visibility = AccessibleText.Visibility = Visibility.Collapsed;
        DocxMode.Visibility = docx ? Visibility.Visible : Visibility.Collapsed;
        TextButton.Visibility = ZoomInButton.Visibility = ZoomOutButton.Visibility = FitPageButton.Visibility =
            docx ? Visibility.Collapsed : Visibility.Visible;
        FindButton.Content = docx ? "Find section" : "Find";
        RefreshBookmarks();
        UpdateUnifiedStatusBar();
    }

    private async Task FindAsync(CancellationToken cancellationToken, bool forward = true)
    {
        var query = FindText.Text.Trim();
        var current = _reader.Current!;
        var docx = current.Source.IsDocx;
        var format = docx ? "DOCX" : "PDF";
        if (query.Length == 0)
        {
            if (docx) HighlightDocxMatches(null);
            _lastSearch = null;
            SetStatus($"Enter text to find in this {format}.");
            FindText.Focus(FocusState.Programmatic);
            return;
        }

        SetStatus($"Finding text in this {format}…");
        var same = string.Equals(query, _lastSearch, StringComparison.OrdinalIgnoreCase);
        var start = !same ? current.Page
            : forward ? current.Page % current.PageCount + 1
            : (current.Page - 2 + current.PageCount) % current.PageCount + 1;
        var hit = await _reader.FindAsync(query, start, cancellationToken, forward);
        _lastSearch = query;
        if (hit is null)
        {
            if (docx) HighlightDocxMatches(null);
            SetStatus(docx ? "No matching text in the readable DOCX content." : "No matching text. Scanned PDFs may not have searchable text.");
            return;
        }

        await TurnToAsync(hit.Value, cancellationToken);
        if (docx) HighlightDocxMatches(query);
        SetStatus(docx ? $"Found in section {hit.Value}" : $"Found on page {hit.Value}");
    }

    private async Task BookmarkAsync(CancellationToken cancellationToken)
    {
        var added = await _reader.ToggleBookmarkAsync(cancellationToken);
        RefreshBookmarks();
        var current = _reader.Current!;
        var anchor = $"{current.PositionName.ToLowerInvariant()} {current.Page}";
        SetStatus(added ? $"Bookmarked {anchor}" : $"Removed bookmark for {anchor}");
    }

    public sealed record BookmarkEntry(int Position, string Label);

    private void RefreshBookmarks()
    {
        var saved = _reader.Bookmarks;
        var current = _reader.Current!;
        var kind = current.PositionName;
        BookmarkSummary.Text = saved.Count == 0 ? "No bookmarks yet" :
            $"Bookmarked: {string.Join(", ", saved.Select(p => $"{kind.ToLowerInvariant()} {p}"))}";
        BookmarkList.ItemsSource = saved.Select(p => new BookmarkEntry(p, $"{kind} {p}")).ToArray();
        var action = saved.Contains(current.Page) ? "Remove Bookmark" : $"Bookmark {kind}";
        BookmarkButton.Content = BookmarkContext.Text = action;
    }

    private void OnBookmarkInvoked(object sender, ItemClickEventArgs args)
    {
        if (HasReader && args.ClickedItem is BookmarkEntry item) TurnTo(item.Position);
    }

    private async Task ShowPageTextAsync(CancellationToken cancellationToken)
    {
        var text = await _reader.ReadPageTextAsync(cancellationToken);
        AccessibleText.Text = string.IsNullOrWhiteSpace(text) ? "No text was found on this page." : text;
        AccessibleText.Visibility = Visibility.Visible;
        AccessibleText.Focus(FocusState.Programmatic);
        SetStatus($"Page {_reader.Current!.Page} text is available in Details");
    }

    private Task RevealAsync(CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        Explorer.RevealFile(_reader.Current!.Source.Path);
        return Task.CompletedTask;
    }

    private async Task RefreshRecentAsync(CancellationToken cancellationToken)
    {
        _recent = await Task.Run(() => _store.ReadRecent(_docxPreview), cancellationToken);
        RefreshHome();
    }

    private void RefreshHome()
    {
        var latest = _recent.FirstOrDefault();
        EmptyContinue.Visibility = latest is null ? Visibility.Visible : Visibility.Collapsed;
        ContinueTitle.Visibility = latest is null ? Visibility.Collapsed : Visibility.Visible;
        ContinuePanel.Visibility = latest is null ? Visibility.Collapsed : Visibility.Visible;
        HomeDocFallbackOpen.Visibility = latest is null ? Visibility.Visible : Visibility.Collapsed;
        if (latest is not null)
        {
            ContinueTitle.Text = latest.Title;
            ContinueButton.Content = latest.ResumeLabel;
            AutomationProperties.SetHelpText(ContinueButton, latest.Title);
        }

        FilterRecent();
        RefreshHomeDashboard();
        if (_unified && _panel == ShellPanel.Reader) RefreshDocsContinueStrip();
    }

    private void FilterRecent()
    {
        var query = RecentSearch.Text.Trim();
        var selected = (RecentList.SelectedItem as DocumentState)?.Source.Id;
        var matches = _recent.Where(d => d.Title.Contains(query, StringComparison.OrdinalIgnoreCase)).ToArray();
        RecentList.ItemsSource = matches;
        RecentList.SelectedItem = matches.FirstOrDefault(d => d.Source.Id == selected);
        var label = _docxPreview ? "documents" : "PDFs";
        RecentEmpty.Text = query.Length == 0 ? $"Recent {label} will appear here." : $"No recent {label} match your search.";
        RecentEmpty.Visibility = matches.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void OnRecentFilterChanged(object sender, TextChangedEventArgs args) => FilterRecent();
    private void OnRecentSelectionChanged(object sender, SelectionChangedEventArgs args) => RefreshCommands();
    private void OnRecentDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        if (args.OriginalSource is FrameworkElement { DataContext: DocumentState document })
        {
            RequestOpenFile(document.Source.Path);
        }
    }

    private void OnRecentKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter) { Execute("OpenSelected"); args.Handled = true; }
    }

    private void OnFindKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter) { Execute("Find"); args.Handled = true; }
    }

    private void OnDragOver(object sender, DragEventArgs args)
    {
        if (CanWork && (_unified ? _panel != ShellPanel.Browser : _panel is not (ShellPanel.Browser or ShellPanel.Music)) &&
            args.DataView.Contains(StandardDataFormats.StorageItems))
        {
            args.AcceptedOperation = DataPackageOperation.Copy;
            args.DragUIOverride.Caption = _unified ? "Open in Makaw" : "Open in Reader";
        }
    }

    private async void OnDrop(object sender, DragEventArgs args)
    {
        if (!CanWork || (_unified ? _panel == ShellPanel.Browser : _panel is ShellPanel.Browser or ShellPanel.Music) ||
            !args.DataView.Contains(StandardDataFormats.StorageItems))
        {
            return;
        }

        var deferral = args.GetDeferral();
        try
        {
            var files = await args.DataView.GetStorageItemsAsync();
            if (files.Count == 1 && files[0] is StorageFile file)
            {
                RequestOpenFile(file.Path);
            }
            else
            {
                ShowIssue(_docxPreview ? "Drop one PDF or DOCX to open it in the Reader." : "Drop one PDF to open it in the Reader.");
            }
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"File drop: {ex.GetType().Name} (0x{ex.HResult:X8})");
            ShowIssue("Makaw couldn’t open the dropped file. Try Open File instead.");
        }
        finally
        {
            deferral.Complete();
        }
    }

    private static string DefaultStatusForPanel(ShellPanel panel) => panel switch
    {
        ShellPanel.Music => "Ready · Lounge (Echo Music & Cinema Video)",
        ShellPanel.Gallery => "Ready · Iris",
        ShellPanel.Reader => "Ready · Folio",
        ShellPanel.Files => "Ready · Folio Files",
        ShellPanel.Browser => "Ready · Compass",
        ShellPanel.Studio => "Ready · Anvil",
        _ => "Ready · Perch, Lounge, Folio, Compass, Anvil & Iris",
    };

    private void ShowWorkspace(bool documents) => ShowPanel(documents ? ShellPanel.Reader : ShellPanel.Home);

    private void ShowPanel(ShellPanel panel)
    {
        var panelChanged = _panel != panel;
        if (panelChanged)
        {
            _sidebarAutoCompactOverride = false;
            if (panel != ShellPanel.Studio)
            {
                _terminalOriginPanel = null;
                _terminalStandaloneMode = false;
            }
            if (Issue.IsOpen) Issue.IsOpen = false;
        }
        if (MakawSettingsPanel is not null && MakawSettingsPanel.Visibility == Visibility.Visible)
        {
            MakawSettingsPanel.Visibility = Visibility.Collapsed;
        }
        _panel = panel;
        HomePage.Visibility = panel == ShellPanel.Home ? Visibility.Visible : Visibility.Collapsed;
        DocumentsPage.Visibility = panel == ShellPanel.Reader ? Visibility.Visible : Visibility.Collapsed;
        FilesPage.Visibility = panel == ShellPanel.Files ? Visibility.Visible : Visibility.Collapsed;
        HomeNavigation.IsChecked = panel == ShellPanel.Home;
        DocumentsNavigation.IsChecked = panel is ShellPanel.Files or ShellPanel.Reader;
        BrowserNavigation.IsChecked = panel == ShellPanel.Browser;
        MediaNavigation.IsChecked = panel == ShellPanel.Music;
        GalleryNavigation.IsChecked = panel == ShellPanel.Gallery;
        StudioNavigation.IsChecked = panel == ShellPanel.Studio && !_terminalStandaloneMode;
        ShellNavigation.IsChecked = panel == ShellPanel.Studio && _terminalStandaloneMode;
        StudioPage.Visibility = panel == ShellPanel.Studio ? Visibility.Visible : Visibility.Collapsed;
        MediaPage.Visibility = panel == ShellPanel.Music ? Visibility.Visible : Visibility.Collapsed;
        GalleryPage.Visibility = panel == ShellPanel.Gallery ? Visibility.Visible : Visibility.Collapsed;
        BrowserPage.Visibility = panel == ShellPanel.Browser ? Visibility.Visible : Visibility.Collapsed;
        UpdateBrowserSurface();
        if (panelChanged && _unified)
        {
            Status.Text = _panelStatus.TryGetValue(panel, out var saved) && !string.IsNullOrEmpty(saved)
                ? saved
                : DefaultStatusForPanel(panel);
        }
        TitleBarContext.Text = panel switch
        {
            ShellPanel.Files => _unified ? "Browse Folder" : "Documents · Files",
            ShellPanel.Browser => _unified ? "" : "Browser",
            ShellPanel.Music => _unified ? "" : "Media Library · Music",
            ShellPanel.Gallery => _unified ? "" : "Iris",
            ShellPanel.Studio => _unified ? "" : "Studio",
            ShellPanel.Reader when _reader.Current is { } current => _unified ? "" : $"Documents · {current.Title}",
            ShellPanel.Reader => _unified ? "" : "Documents",
            _ => _unified ? "" : "Home",
        };
        Title = panel switch
        {
            ShellPanel.Files => $"{_shellTitle} — Folio Files",
            ShellPanel.Browser => $"{_shellTitle} — Compass",
            ShellPanel.Music => $"{_shellTitle} — Lounge",
            ShellPanel.Gallery => $"{_shellTitle} — Iris",
            ShellPanel.Studio => _terminalStandaloneMode ? $"{_shellTitle} — Shell" : $"{_shellTitle} — Anvil",
            ShellPanel.Reader when _reader.Current is { } current => $"{_shellTitle} — {current.Title}",
            ShellPanel.Reader when !_showingDocsLibrary && !string.IsNullOrWhiteSpace(ReaderTitle.Text) => $"{_shellTitle} — {ReaderTitle.Text}",
            ShellPanel.Reader => $"{_shellTitle} — Folio",
            _ => _shellTitle,
        };
        if (panel == ShellPanel.Home) RefreshHomeDashboard();
        if (panel == ShellPanel.Reader) EnsureDocumentsPopulated();
        if (panel == ShellPanel.Music)
        {
            UpdateMediaSurface();
            EnsureMediaLibraryPopulated(_mediaSection);
        }
        if (panel == ShellPanel.Gallery)
        {
            UpdateGallerySurface();
            EnsureGalleryPopulated();
        }
        UpdateMusicDockVisibility();
        UpdateLayout();
        AttachScrollEnhancersForPanel(panel);
    }

    private void ToggleDetails()
    {
        if (Root.ActualWidth > 1400) { _inspectorPinned = !_inspectorPinned; }
        else { _inspectorPeek = !_inspectorPeek; }
        UpdateLayout();
    }

    private void OnLayoutChanged(object sender, SizeChangedEventArgs args) => UpdateLayout();

    private void UpdateLayout()
    {
        UpdateTitleBarInsets();
        var expanded = IsSidebarEffectivelyExpanded();
        var railVisible = !_isFullScreen && (!_unified || _panel == ShellPanel.Home);
        SidebarBorder.Visibility = railVisible ? Visibility.Visible : Visibility.Collapsed;
        var labeled = railVisible && expanded ? Visibility.Visible : Visibility.Collapsed;
        NavigationHeading.Visibility = HomeNavigationLabel.Visibility = DocumentsNavigationLabel.Visibility =
            BrowserNavigationLabel.Visibility = MediaNavigationLabel.Visibility = GalleryNavigationLabel.Visibility =
            StudioNavigationLabel.Visibility = ShellNavigationLabel.Visibility = RailToggleLabel.Visibility = labeled;
        SidebarSplitter.Visibility = labeled;
        SidebarColumn.Width = new GridLength(!railVisible ? 0 : (expanded ? _sidebarWidth : 52));
        WorkspaceSurfaceBorder.CornerRadius = railVisible ? new CornerRadius(8, 0, 0, 0) : new CornerRadius(0);
        WorkspaceSurfaceBorder.BorderThickness = railVisible ? new Thickness(1, 1, 0, 0) : new Thickness(0, 1, 0, 0);
        UpdateTitleNavigation();
        var railTip = expanded ? "Collapse rail (Ctrl+B)" : "Expand rail (Ctrl+B)";
        RailToggleLabel.Text = expanded ? "Collapse rail" : "Expand rail";
        ToolTipService.SetToolTip(RailToggleButton, railTip);
        AutomationProperties.SetName(RailToggleButton, railTip);
        var wide = Root.ActualWidth > 1400;
        var details = _panel == ShellPanel.Reader && !_showingDocsLibrary &&
                      _activeDocTool is ActiveDocTool.Pdf or ActiveDocTool.DocxLegacy &&
                      _reader.Current is not null && (wide ? _inspectorPinned : _inspectorPeek);
        Inspector.Visibility = details ? Visibility.Visible : Visibility.Collapsed;
        InspectorSplitter.Visibility = details && wide ? Visibility.Visible : Visibility.Collapsed;
        InspectorColumn.Width = new GridLength(details ? (wide ? _inspectorWidth : 240) : 0);
        if (_unified && HomeContinueCardsGrid is not null)
        {
            var twoCol = Root.ActualWidth > 0 && Root.ActualWidth < 940;
            HomeContCol2.Width = twoCol ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
            HomeContCol3.Width = twoCol ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
            Grid.SetRow(HomeContinueMediaCard, twoCol ? 1 : 0);
            Grid.SetColumn(HomeContinueMediaCard, twoCol ? 0 : 2);
            Grid.SetRow(HomeContinueStudioCard, twoCol ? 1 : 0);
            Grid.SetColumn(HomeContinueStudioCard, twoCol ? 1 : 3);
            if (HomeBottomGrid is not null)
            {
                HomeBottomCol0.Width = twoCol ? new GridLength(1, GridUnitType.Star) : new GridLength(2, GridUnitType.Star);
                HomeBottomCol1.Width = twoCol ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
                Grid.SetRow(HomeQuickLibrariesSection, twoCol ? 1 : 0);
                Grid.SetColumn(HomeQuickLibrariesSection, twoCol ? 0 : 1);
            }
            if (HomeInnerGrid is not null && HomeScroll is not null)
            {
                HomeInnerGrid.MinHeight = twoCol ? 0 : Math.Max(0, HomeScroll.ViewportHeight);
            }
        }
        if (InStudio) { UpdateStudioExplorerWidth(); UpdateStudioRightPaneWidth(); ApplyTerminalLayout(); }
        RefreshCommands();
    }

    private void OnSidebarDrag(object sender, DragDeltaEventArgs args) => ResizeSidebar(args.HorizontalChange);
    private void OnInspectorDrag(object sender, DragDeltaEventArgs args) => ResizeDetails(-args.HorizontalChange);
    private void OnSidebarKeyDown(object sender, KeyRoutedEventArgs args) => ResizeWithKey(args, ResizeSidebar, 12);
    private void OnInspectorKeyDown(object sender, KeyRoutedEventArgs args) => ResizeWithKey(args, ResizeDetails, -12);
    private void ResizeSidebar(double delta)
    {
        if (IsAutoFocusPanel(_panel)) _sidebarAutoCompactOverride = true;
        _sidebarWidth = Math.Clamp(_sidebarWidth + delta, 180, 320);
        UpdateLayout();
    }
    private void ResizeDetails(double delta) { _inspectorWidth = Math.Clamp(_inspectorWidth + delta, 240, 360); UpdateLayout(); }

    private static void ResizeWithKey(KeyRoutedEventArgs args, Action<double> resize, int step)
    {
        if (args.Key is VirtualKey.Left or VirtualKey.Right)
        {
            resize(args.Key == VirtualKey.Left ? -step : step);
            args.Handled = true;
        }
    }

    private void FitImageWidth()
    {
        if (PageViewport.ActualWidth > 16)
        {
            PdfImage.Width = Math.Min(PageViewport.ActualWidth - 8, 1200);
        }
    }

    private uint RasterWidth() => (uint)Math.Clamp(Math.Ceiling(
        (Root.ActualWidth - SidebarColumn.Width.Value - InspectorColumn.Width.Value - 48) * WindowPlacement.DpiScale(_handle)), 800, 2048);

    private void Zoom(float zoom) => PageViewport.ChangeView(null, null, zoom);

    private void ShowIssue(string message)
    {
        Issue.Message = message;
        Issue.IsOpen = true;
        SetStatus(message);
    }

    private void SetStatus(string message)
    {
        _panelStatus[_panel] = message;
        Status.Text = message;
        FrameworkElementAutomationPeer.FromElement(Status)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    private void OnWindowChanged(AppWindow sender, AppWindowChangedEventArgs args)
    {
        if (args.DidPresenterChange) SyncFullScreenPresenter();
        if (_unified && args.DidPresenterChange &&
            sender.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } &&
            _appSettings.AutoLockOnMinimize)
        {
            LockPrivacyGate();
        }
        if (sender.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Restored }
            && (args.DidPositionChange || args.DidSizeChange || args.DidPresenterChange))
        {
            _normalBounds = WindowPlacement.GetBounds(sender);
        }
    }

    private void OnClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (_allowClose)
        {
            return;
        }

        args.Cancel = true;
        BeginClose();
    }

    private async void BeginClose()
    {
        if (_closing || _studioClosePrompt || (_studioPreview && _working)) return;
        if (_studioPreview && HasAnyDirtyStudioTab)
        {
            _studioClosePrompt = true;
            RefreshCommands();
            bool discard;
            try { discard = await CanLeaveStudioDraftAsync("close Makaw"); }
            finally { _studioClosePrompt = false; RefreshCommands(); }
            if (!discard) { FocusStudioEditor(); return; }
        }
        _closing = true;
        _updateCts?.Cancel();
        if (_isFullScreen)
        {
            AppWindow.SetPresenter(AppWindowPresenterKind.Overlapped);
            _isFullScreen = false;
        }
        _lifetime.Cancel();
        var terminalClose = EndAllTerminalTabsAsync();
        RefreshCommands();
        var browserSave = SaveBrowserTabsAsync();
        var downloadDrain = StopBrowserDownloadsAsync();
        DisposeBrowserTabs();
        DisposeStudioMonaco();
        DisposeFolioCraftResources();
        DisposePrivacyAndSettingsResources();
        DisposeContinuityResources();
        DisposeIrisAndEqResources();
        DisposeMediaUxProResources();
        DisposeEchoDiscoverResources();
        DisposeAnvilIdeResources();
        DisposeParityWave2Resources();
        DisposeDocsProResources();
        StopStudioPreview();
        StopMusic();
        SaveActiveVideoProgress();
        DisposeVideoResources();
        if (_terminalProof is not null)
        {
            await _terminalProof.StopAsync();
        }
        if (_browserProof is not null)
        {
            await _browserProof.StopAsync();
        }
        await terminalClose;
        await browserSave;
        await downloadDrain;
        await _work;
        _reader.Dispose();
        if (_initialized)
        {
            var sender = AppWindow;
            var bounds = _normalBounds.Width > 0 ? _normalBounds : WindowPlacement.GetBounds(sender);
            var state = new WindowState(bounds.X, bounds.Y, bounds.Width, bounds.Height,
                sender.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Maximized },
                _sidebarWidth, _inspectorWidth, _sidebarExpanded, _inspectorPinned);
            try { await Task.Run(() => _store.SaveWindow(state)); }
            catch (Microsoft.Data.Sqlite.SqliteException ex)
            {
                Debug.WriteLine($"Window state: {ex.GetType().Name} (0x{ex.HResult:X8})");
            }
        }

        _lifetime.Dispose();
        _allowClose = true;
        DispatcherQueue.TryEnqueue(Close);
    }
}
