using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private enum DocsFilterMode { All, Docs, Sheets, Slides, Latex, Books, Text, Mail, Vector, Folders }
    private enum DocsSortMode { Name, Size, Type, Date }
    private enum ActiveDocTool { None, Pdf, DocxLegacy, DocsStudio, SheetsStudio, SlidesStudio, LatexStudio, Epub, Text, Archive, SpecialViewer }

    public sealed class DocsLibraryRow : INotifyPropertyChanged
    {
        private BitmapImage? _thumbnail;

        public DocsLibraryRow(
            string path,
            string name,
            bool isDirectory,
            string badge,
            string colorHex,
            bool canOpenInReader,
            string category,
            string metaLabel,
            long sizeBytes = 0,
            string modifiedLabel = "",
            Thickness rowPadding = default,
            long modifiedTicks = 0)
        {
            Path = path;
            Name = name;
            IsDirectory = isDirectory;
            Badge = badge;
            ColorHex = colorHex;
            CanOpenInReader = canOpenInReader;
            Category = category;
            MetaLabel = metaLabel;
            SizeBytes = sizeBytes;
            ModifiedLabel = modifiedLabel;
            RowPadding = rowPadding;
            ModifiedTicks = modifiedTicks;
        }

        public event PropertyChangedEventHandler? PropertyChanged;

        public string Path { get; }
        public string Name { get; }
        public bool IsDirectory { get; }
        public string Badge { get; }
        public string ColorHex { get; }
        public bool CanOpenInReader { get; }
        public string Category { get; }
        public string MetaLabel { get; }
        public long SizeBytes { get; }
        public string ModifiedLabel { get; }
        public Thickness RowPadding { get; }
        public long ModifiedTicks { get; }

        public BitmapImage? Thumbnail => _thumbnail;
        public Visibility ThumbnailVisibility => _thumbnail is not null ? Visibility.Visible : Visibility.Collapsed;
        public Visibility BadgeVisibility => _thumbnail is null ? Visibility.Visible : Visibility.Collapsed;

        public SolidColorBrush BadgeBrush
        {
            get
            {
                var c = Color.FromArgb(255,
                    Convert.ToByte(ColorHex.Substring(1, 2), 16),
                    Convert.ToByte(ColorHex.Substring(3, 2), 16),
                    Convert.ToByte(ColorHex.Substring(5, 2), 16));
                return new SolidColorBrush(c);
            }
        }

        public DocsLibraryRow WithPadding(Thickness rowPadding)
        {
            var copy = new DocsLibraryRow(Path, Name, IsDirectory, Badge, ColorHex, CanOpenInReader,
                Category, MetaLabel, SizeBytes, ModifiedLabel, rowPadding, ModifiedTicks);
            copy._thumbnail = _thumbnail;
            return copy;
        }

        internal void SetThumbnail(BitmapImage? thumbnail)
        {
            _thumbnail = thumbnail;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Thumbnail)));
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(ThumbnailVisibility)));
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(BadgeVisibility)));
        }
    }

    public sealed record PdfPageThumbRow(int Page, string Label, string Badges);
    public sealed record PdfNoteJumpRow(int Page, string Label);
    public sealed record EpubJumpRow(int ChapterIndex, string Label);

    private FolderListing? _docsLibraryListing;
    private DocsLibraryRow[] _docsLibraryRows = [];
    private DocsFilterMode _docsFilter = DocsFilterMode.All;
    private DocsSortMode _docsSort = DocsSortMode.Name;
    private bool _docsSortDescending;
    private bool _docsGridView;
    private string[] _docsClipboardPaths = [];
    private bool _docsClipboardCut;
    private bool _autoLoadedDocs;
    private string? _activeExtraDocPath;
    private ActiveDocTool _activeDocTool = ActiveDocTool.None;
    private bool _showingDocsLibrary;

    // PDF Scroll, Rotation, Thumbnails, Ribbon & Notes CRUD
    private double _pdfRotationAngle;
    private bool _pdfContinuousMode;
    private bool _pdfPreferContinuous = true;
    private int _pdfContinuousCurrentPage = 1;
    private bool _pdfThumbsVisible;
    private long _lastSeamlessTurnTick;
    private readonly Dictionary<int, Image> _pdfContinuousImages = [];
    private readonly Dictionary<int, Border> _pdfContinuousCards = [];
    private readonly HashSet<int> _pdfRenderedPages = [];
    private int _pdfContinuousRenderGen;
    private Dictionary<string, string> _pdfPageNotes = new(StringComparer.Ordinal);

    private bool TryConsumeSeamlessTurn(int cooldownMs = 240)
    {
        var now = Environment.TickCount64;
        if (now - _lastSeamlessTurnTick < cooldownMs) return false;
        _lastSeamlessTurnTick = now;
        return true;
    }

    private static bool IsInsideEditableTextBox(DependencyObject? source)
    {
        var cur = source;
        while (cur is not null)
        {
            if (cur is TextBox or RichEditBox or PasswordBox) return true;
            cur = VisualTreeHelper.GetParent(cur);
        }
        return false;
    }

    // EPUB State, Bookmarks & Notes CRUD
    private EpubBook? _activeEpub;
    private int _activeEpubChapterIndex;
    private double _epubFontSize = 15.5;
    private int _epubThemeIndex; // 0=Obsidian, 1=Sepia, 2=Paper, 3=Midnight
    private int _epubFontFamilyIndex; // 0=Serif, 1=Sans, 2=Mono
    private bool _epubAssigningToc;
    private bool _epubNotesDrawerVisible;
    private int _epubRenderGeneration;
    private string _epubHighlightQuery = "";
    private Dictionary<string, int> _epubBookmarks = new(StringComparer.Ordinal); // "bookId:ch" -> ch
    private Dictionary<string, string> _epubNotes = new(StringComparer.Ordinal); // "bookId:ch" -> note
    private Dictionary<string, int> _epubLastChapter = new(StringComparer.Ordinal); // path -> ch

    // Text & Markdown / Technical Markup Studio CRUD
    private readonly DocumentUndoStack<string> _textUndo = new(120);
    private string? _textDocPath;
    private string _textDocSaved = "";
    private string _textUndoSnapshot = "";
    private string _textDocMhtmlTitle = "";
    private string _textDocMhtmlLocation = "";
    private bool _textDocAssigning;
    private bool _textDocWrap;
    private double _textDocFontSize = 13.5;
    private string _textDocLayout = "Edit"; // Edit | Split | Preview
    private int _textUntitledSeq;

    // Universal Find & Replace
    private bool _docsFindVisible;
    private int _docsFindCursor;

    private bool HasExtraDoc => _unified && _panel == ShellPanel.Reader && _activeExtraDocPath is not null && !_showingDocsLibrary;
    private bool IsEditableDocTool => _activeDocTool is ActiveDocTool.DocsStudio or ActiveDocTool.LatexStudio or ActiveDocTool.Text or ActiveDocTool.SheetsStudio or ActiveDocTool.SlidesStudio;
    private DocsLibraryRow? SelectedDocsLibraryRow => DocsLibraryList.SelectedItem as DocsLibraryRow;
    private IReadOnlyList<DocsLibraryRow> SelectedDocsLibraryRows =>
        DocsLibraryList.SelectedItems.OfType<DocsLibraryRow>().ToArray();
    private string PdfNotesFilePath => Path.Combine(_profilePath, "doc-notes.json");
    private string EpubStateFilePath => Path.Combine(_profilePath, "epub-state.json");

    internal static bool IsSheetPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".csv" or ".tsv";

    internal static bool IsXlsxPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".xlsx" or ".xlsm" or ".xltx" or ".xltm" or ".xls" or ".xlt";

    internal static bool IsOdfSheetPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".ods" or ".ots" or ".fods";

    internal static bool IsTabularDataPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".dif" or ".sylk" or ".slk" or ".gnumeric";

    internal static bool IsSlidesPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".pptx" or ".pptm" or ".potx" or ".potm" or ".ppsx" or ".ppsm" or ".ppt" or ".pot" or ".pps";

    internal static bool IsOdfSlidesPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".odp" or ".otp" or ".fodp";

    internal static bool IsLatexPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".tex" or ".latex" or ".bib";

    internal static bool IsScriptOrNotesPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".fdx" or ".fountain" or ".enex" or ".idml" or ".scriv" or ".celtx";

    internal static bool IsDocsVariantPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".docm" or ".dotx" or ".dotm";

    internal static bool IsOdfWordPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".odt" or ".ott" or ".fodt";

    internal static bool IsAbiWordPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".abw" or ".zabw";

    internal static bool IsLegacyDocPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".doc" or ".dot" or ".rtf";

    internal static bool IsEpubPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".epub" or ".fb2" or ".mobi" or ".azw" or ".azw3" or ".pdb" or ".prc" or ".tcr";

    internal static bool IsTextDocPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is
            ".txt" or ".md" or ".markdown" or ".html" or ".htm" or ".xhtml" or ".mhtml" or ".mht" or
            ".xml" or ".xsl" or ".xslt" or ".rst" or ".adoc" or ".asciidoc" or ".org" or
            ".wiki" or ".mediawiki" or ".textile" or ".pod" or ".man" or ".roff" or ".troff" or ".groff" or
            ".docbook" or ".dita" or ".sgml" or ".json" or ".log" or ".cs" or ".dart" or ".ps1";

    internal static bool IsArchivePath(string path) =>
        Path.GetExtension(path).Equals(".zip", StringComparison.OrdinalIgnoreCase);

    internal static bool IsComicPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".cbz" or ".cbt" or ".cbr" or ".cb7" or ".cba";

    internal static bool IsVectorCadPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".svg" or ".dxf" or ".odg" or ".vsdx" or ".vsdm" or ".plt" or ".wmf" or ".emf" or ".ai";

    internal static bool IsPdfFormPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".fdf" or ".xfdf";

    internal static bool IsXpsPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".xps" or ".oxps";

    internal static bool IsHtmlDocPath(string path) => false;

    internal static bool IsLegacyStructuredDocPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".hwpx" or ".kwd" or ".sxw" or ".stw" or ".uot";

    internal static bool IsLegacyStructuredSheetPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".ksp" or ".sxc" or ".stc" or ".uos" or ".xlsb" or ".wk1" or ".wks" or ".wb1" or ".wb2";

    internal static bool IsLegacyStructuredSlidesPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".sxi" or ".sti" or ".uop";

    internal static bool IsBinaryRecoveryPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is
            ".pages" or ".numbers" or ".key" or ".hwp" or ".wpd" or ".wps" or ".wri" or ".lwp" or
            ".sdw" or ".mcw" or ".mwd" or ".cwk" or ".wk3" or ".wk4" or ".123" or ".sdc" or
            ".qpw" or ".wb3" or ".sdd" or ".djvu" or ".ps" or ".eps" or ".pub" or ".indd" or
            ".qxp" or ".pmd" or ".one" or ".onepkg" or ".kfx" or ".lit" or ".lrf" or ".lrx" or
            ".rb" or ".snb" or ".dwg" or ".vsd" or ".cgm" or ".xar" or ".cdr";

    internal static bool IsPimPath(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".ics" or ".vcf" or ".eml" or ".mbox" or ".msg" or ".oft";

    internal static bool IsExtraDocumentPath(string path) =>
        IsSheetPath(path) || IsXlsxPath(path) || IsOdfSheetPath(path) || IsTabularDataPath(path) ||
        IsLegacyStructuredSheetPath(path) ||
        IsSlidesPath(path) || IsOdfSlidesPath(path) || IsLegacyStructuredSlidesPath(path) ||
        IsLatexPath(path) || IsScriptOrNotesPath(path) ||
        IsDocsVariantPath(path) || IsOdfWordPath(path) || IsAbiWordPath(path) || IsLegacyDocPath(path) ||
        IsLegacyStructuredDocPath(path) ||
        IsEpubPath(path) || IsTextDocPath(path) || IsPdfFormPath(path) || IsXpsPath(path) ||
        IsArchivePath(path) || IsComicPath(path) || IsVectorCadPath(path) || IsHtmlDocPath(path) ||
        IsPimPath(path) || IsBinaryRecoveryPath(path);

    private Control[] RegisterDocumentsLibraryCommands()
    {
        if (!_unified) return [];

        LoadPdfNotes();
        LoadEpubState();

        Add("DocsLibMyDocs", () => OpenDocumentsLibraryFolder(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments)), () => CanWork);
        Add("DocsLibDownloads", () => OpenDocumentsLibraryFolder(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads")), () => CanWork);
        Add("DocsLibUp", () =>
        {
            if (_docsLibraryListing is { Parent: { } parent } l) OpenDocumentsLibraryFolder(parent, l.Root);
        }, () => CanWork && _panel == ShellPanel.Reader && _docsLibraryListing?.Parent is not null);
        Add("DocsLibRefresh", RefreshDocumentsLibrary, () => CanWork && _panel == ShellPanel.Reader && _showingDocsLibrary && _docsLibraryListing is not null);
        Add("DocsBackToLibrary", ShowDocumentsLibrary, () => CanWork && _panel == ShellPanel.Reader && !_showingDocsLibrary);
        Add("DocsCloseDocument", () => _ = CloseActiveDocumentAsync(promptIfDirty: true),
            () => CanWork && _panel == ShellPanel.Reader && !_showingDocsLibrary && (_reader.Current is not null || _activeExtraDocPath is not null));

        Add("DocsNewNote", () => _ = NewTextNoteDocumentAsync(empty: false), () => CanWork);
        Add("DocsNewBlankNote", () => _ = NewTextNoteDocumentAsync(empty: true), () => CanWork);
        Add("DocsNewFolder", () => _ = CreateLibraryFolderDialogAsync(), () => CanWork && _docsLibraryListing is not null && !_modalDialogOpen);
        Add("DocsLibOpenSel", OpenSelectedDocsLibraryItem, () => CanWork && SelectedDocsLibraryRow?.CanOpenInReader == true);
        Add("DocsLibCopy", CopySelectedLibraryItems, () => CanWork && SelectedDocsLibraryRows.Count > 0);
        Add("DocsLibCut", CutSelectedLibraryItems, () => CanWork && SelectedDocsLibraryRows.Count > 0);
        Add("DocsLibPaste", () => _ = PasteLibraryItemsAsync(), () => CanWork && _docsLibraryListing is not null && _docsClipboardPaths.Length > 0);
        Add("DocsLibRename", () => _ = RenameSelectedLibraryItemAsync(), () => CanWork && SelectedDocsLibraryRows.Count == 1 && !_modalDialogOpen);
        Add("DocsLibDuplicate", DuplicateSelectedLibraryItem, () => CanWork && SelectedDocsLibraryRows.Count == 1 && SelectedDocsLibraryRow is { IsDirectory: false });
        Add("DocsLibReveal", RevealSelectedLibraryItem, () => CanWork && SelectedDocsLibraryRow is not null);
        Add("DocsLibDelete", () => _ = DeleteSelectedLibraryItemAsync(), () => CanWork && SelectedDocsLibraryRows.Count > 0 && !_modalDialogOpen);

        Add("DocsFilterAll", () => SetDocsFilter(DocsFilterMode.All), () => CanWork);
        Add("DocsFilterDocs", () => SetDocsFilter(DocsFilterMode.Docs), () => CanWork);
        Add("DocsFilterSheets", () => SetDocsFilter(DocsFilterMode.Sheets), () => CanWork);
        Add("DocsFilterSlides", () => SetDocsFilter(DocsFilterMode.Slides), () => CanWork);
        Add("DocsFilterLatex", () => SetDocsFilter(DocsFilterMode.Latex), () => CanWork);
        Add("DocsFilterBooks", () => SetDocsFilter(DocsFilterMode.Books), () => CanWork);
        Add("DocsFilterText", () => SetDocsFilter(DocsFilterMode.Text), () => CanWork);
        Add("DocsFilterMail", () => SetDocsFilter(DocsFilterMode.Mail), () => CanWork);
        Add("DocsFilterVector", () => SetDocsFilter(DocsFilterMode.Vector), () => CanWork);
        Add("DocsFilterFolders", () => SetDocsFilter(DocsFilterMode.Folders), () => CanWork);

        Add("DocsSortCycle", CycleDocsSort, () => CanWork);
        Add("DocsSortName", () => SetDocsSortColumn(DocsSortMode.Name), () => CanWork);
        Add("DocsSortDate", () => SetDocsSortColumn(DocsSortMode.Date), () => CanWork);
        Add("DocsSortSize", () => SetDocsSortColumn(DocsSortMode.Size), () => CanWork);
        Add("DocsSortType", () => SetDocsSortColumn(DocsSortMode.Type), () => CanWork);
        Add("DocsViewModeToggle", ToggleDocsViewMode, () => CanWork);

        // Universal Find & Replace
        Add("DocsFindOpen", ShowDocsFindReplace, () => _unified && _panel == ShellPanel.Reader && !_showingDocsLibrary && IsEditableDocTool);
        Add("DocsFindClose", HideDocsFindReplace, () => _docsFindVisible);
        Add("DocsFindNext", () => RunDocsFind(forward: true), () => _docsFindVisible);
        Add("DocsFindPrev", () => RunDocsFind(forward: false), () => _docsFindVisible);
        Add("DocsReplaceOne", () => RunDocsReplace(replaceAll: false), () => _docsFindVisible && _activeDocTool is ActiveDocTool.DocsStudio or ActiveDocTool.LatexStudio or ActiveDocTool.Text or ActiveDocTool.SheetsStudio);
        Add("DocsReplaceAll", () => RunDocsReplace(replaceAll: true), () => _docsFindVisible && _activeDocTool is ActiveDocTool.DocsStudio or ActiveDocTool.LatexStudio or ActiveDocTool.Text or ActiveDocTool.SheetsStudio);

        // PDF Scroll, Rotation, Thumbs & Notes CRUD
        Add("FindPrev", () => StartWork(t => FindAsync(t, forward: false)), () => HasReader);
        Add("PdfContinuousToggle", TogglePdfContinuousMode, () => HasPdf);
        Add("PdfThumbsToggle", TogglePdfThumbsRail, () => HasPdf);
        Add("PdfRotate", RotatePdfPage, () => HasPdf);
        Add("PdfCopyText", () => _ = CopyPdfPageTextAsync(), () => HasPdf);
        Add("PdfExportText", () => _ = ExportPdfFullTextAsync(), () => HasPdf);
        Add("PdfSaveNote", SaveCurrentPdfNote, () => HasPdf);
        Add("PdfDeleteNote", DeleteCurrentPdfNote, () => HasPdf);
        Add("PdfExportNotes", () => _ = ExportAllPdfNotesAsync(), () => HasPdf);
        Add("PdfInspectConformance", () => _ = ShowPdfConformanceDialogAsync(), () => HasPdf && !_modalDialogOpen);

        // EPUB Reader & Bookmarks/Notes CRUD
        Add("EpubPrevChapter", () => RenderEpubChapter(_activeEpubChapterIndex - 1), () => HasExtraDoc && _activeEpub is not null && _activeEpubChapterIndex > 0);
        Add("EpubNextChapter", () => RenderEpubChapter(_activeEpubChapterIndex + 1), () => HasExtraDoc && _activeEpub is not null && _activeEpubChapterIndex + 1 < _activeEpub.Chapters.Count);
        Add("EpubFontMinus", () => AdjustEpubFontSize(-1.5), () => HasExtraDoc && _activeEpub is not null);
        Add("EpubFontPlus", () => AdjustEpubFontSize(1.5), () => HasExtraDoc && _activeEpub is not null);
        Add("EpubFontFamilyCycle", CycleEpubFontFamily, () => HasExtraDoc && _activeEpub is not null);
        Add("EpubThemeCycle", CycleEpubTheme, () => HasExtraDoc && _activeEpub is not null);
        Add("EpubBookmarkToggle", ToggleEpubBookmark, () => HasExtraDoc && _activeEpub is not null);
        Add("EpubNotesToggle", ToggleEpubNotesDrawer, () => HasExtraDoc && _activeEpub is not null);
        Add("EpubNoteSave", SaveEpubChapterNote, () => HasExtraDoc && _activeEpub is not null);
        Add("EpubNoteDelete", DeleteEpubChapterNote, () => HasExtraDoc && _activeEpub is not null);
        Add("EpubEditBook", () => _ = ShowEpubEditDialogAsync(), () => HasExtraDoc && _activeEpub is not null && !_modalDialogOpen);

        // Text & Markdown Studio CRUD
        Add("TextModeEdit", () => SetTextDocLayout("Edit"), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextModeSplit", () => SetTextDocLayout("Split"), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextModePreview", () => SetTextDocLayout("Preview"), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextUndo", UndoTextDoc, () => _activeDocTool == ActiveDocTool.Text && _textUndo.CanUndo);
        Add("TextRedo", RedoTextDoc, () => _activeDocTool == ActiveDocTool.Text && _textUndo.CanRedo);
        Add("TextWrapToggle", ToggleTextDocWrap, () => _activeDocTool == ActiveDocTool.Text);
        Add("TextZoomOut", () => AdjustTextDocZoom(-1.0), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextZoomIn", () => AdjustTextDocZoom(1.0), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextFmtHeading", () => FormatTextDocSelection("# ", "", "Heading", linePrefix: true), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextFmtBold", () => FormatTextDocSelection("**", "**", "bold", linePrefix: false), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextFmtItalic", () => FormatTextDocSelection("*", "*", "italic", linePrefix: false), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextFmtCode", () => FormatTextDocSelection("`", "`", "code", linePrefix: false), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextFmtList", () => FormatTextDocSelection("- ", "", "List item", linePrefix: true), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextSave", () => _ = SaveTextDocumentAsync(saveAs: false), () => _activeDocTool == ActiveDocTool.Text, VirtualKey.S);
        Add("TextSaveAs", () => _ = SaveTextDocumentAsync(saveAs: true), () => _activeDocTool == ActiveDocTool.Text, VirtualKey.S, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        Add("TextExportPdf", () => _ = ExportTextDocPdfAsync(), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextExportMhtml", () => _ = ExportTextDocMhtmlAsync(), () => _activeDocTool == ActiveDocTool.Text);
        Add("TextRunXslt", () => _ = ShowXsltTransformDialogAsync(),
            () => _activeDocTool == ActiveDocTool.Text && !_modalDialogOpen &&
                  Path.GetExtension(_textDocPath ?? "").ToLowerInvariant() is ".xml" or ".xsl" or ".xslt");

        EpubViewport.AddHandler(UIElement.PointerWheelChangedEvent, new PointerEventHandler(OnEpubViewportPointerWheelChanged), handledEventsToo: true);
        EpubViewport.KeyDown += OnEpubViewportKeyDown;

        return
        [
            DocsLibOpenFileBtn, DocsLibFilesBtn, DocsLibMyDocsButton, DocsLibDownloadsButton, DocsLibUpButton, DocsLibRefreshButton,
            DocsProHubNewButton, DocsProHubOpenButton, DocsProHubDocsChip, DocsProHubSheetsChip, DocsProHubSlidesChip,
            DocsProHubLatexChip, DocsProHubJotChip, DocsProHubTodoChip, DocsProHubPdfChip, DocsProHubShelfChip,
            DocsCloseDocButton, PdfCloseDocButton, BooksCloseDocButton, SheetsCloseDocButton, SlidesCloseDocButton,
            LatexCloseDocButton, TextCloseDocButton, ChildDocCloseButton, SpecialCloseDocButton,
            DocsNewDocButton, DocsNewSheetButton, DocsNewSlidesButton, DocsNewLatexButton,
            DocsNewNoteButton, DocsNewFolderButton, DocsLibOpenSelButton, DocsLibRenameButton, DocsLibDuplicateButton,
            DocsLibRevealButton, DocsLibDeleteButton,
            DocsFilterAllButton, DocsFilterDocsButton, DocsFilterSheetsButton, DocsFilterSlidesButton,
            DocsFilterLatexButton, DocsFilterBooksButton, DocsFilterTextButton,
            DocsFilterMailButton, DocsFilterVectorButton, DocsFilterFoldersButton,
            DocsSortButton, DocsHeaderSortType, DocsHeaderSortName, DocsHeaderSortDate, DocsHeaderSortSize, DocsViewModeButton,
            DocsFindPrevButton, DocsFindNextButton, DocsReplaceOneButton, DocsReplaceAllButton, DocsFindCloseButton,
            FindPrevButton, PdfContinuousToggleButton, PdfThumbsToggleButton,
            PdfRotateButton, PdfCopyTextButton, PdfExportTextButton, PdfConformanceButton, PdfNoteSaveButton, PdfNoteDeleteButton, PdfNotesExportButton,
            EpubPrevChapterButton, EpubNextChapterButton, EpubFontMinusButton, EpubFontPlusButton, EpubFontFamilyButton,
            EpubThemeButton, EpubBookmarkButton, EpubNotesToggleButton, EpubEditBookButton, EpubNoteSaveButton, EpubNoteDeleteButton,
            TextModeEditButton, TextModeSplitButton, TextModePreviewButton, TextUndoButton, TextRedoButton,
            TextFmtHeadingButton, TextFmtBoldButton, TextFmtItalicButton, TextFmtListButton,
            TextWrapButton, TextFindButton, TextRunXsltButton, TextZoomOutButton, TextZoomInButton, TextSaveButton, TextSaveAsButton, TextExportPdfButton
        ];
    }

    private void HideAllDocumentViewports()
    {
        _docsFindVisible = false;
        StopDocListen();
        CloseReaderWebSheet();
        PdfHostGrid.Visibility = DocxViewport.Visibility = DocsStudioView.Visibility =
            SheetGridHost.Visibility = SlidesStudioView.Visibility = LatexStudioView.Visibility =
            TextDocViewport.Visibility = EpubHostGrid.Visibility =
            ArchiveViewerHost.Visibility = SpecialViewerHost.Visibility =
            SheetsRibbonBar.Visibility = SheetsFormulaBar.Visibility = DocsStudioBar.Visibility =
            SlidesStudioBar.Visibility = LatexStudioBar.Visibility = TextDocBar.Visibility =
            DocListenBar.Visibility =
            DocsAiInlineBar.Visibility = SheetsAiInlineBar.Visibility = SlidesAiInlineBar.Visibility = LatexAiInlineBar.Visibility =
            DocsFindReplaceBar.Visibility = DocsMiniToolbar.Visibility =
            PdfRibbonBar.Visibility = PdfZoomRow.Visibility = PdfJumpPageInput.Visibility =
            PdfContinuousToggleButton.Visibility = PdfThumbsToggleButton.Visibility =
            DocxMode.Visibility = ReaderEmpty.Visibility = Visibility.Collapsed;
    }

    private void SetDocsFilter(DocsFilterMode mode)
    {
        _docsFilter = mode;
        DocsFilterAllButton.IsChecked = mode == DocsFilterMode.All;
        DocsFilterDocsButton.IsChecked = mode == DocsFilterMode.Docs;
        DocsFilterSheetsButton.IsChecked = mode == DocsFilterMode.Sheets;
        DocsFilterSlidesButton.IsChecked = mode == DocsFilterMode.Slides;
        DocsFilterLatexButton.IsChecked = mode == DocsFilterMode.Latex;
        DocsFilterBooksButton.IsChecked = mode == DocsFilterMode.Books;
        DocsFilterTextButton.IsChecked = mode == DocsFilterMode.Text;
        DocsFilterMailButton.IsChecked = mode == DocsFilterMode.Mail;
        DocsFilterVectorButton.IsChecked = mode == DocsFilterMode.Vector;
        DocsFilterFoldersButton.IsChecked = mode == DocsFilterMode.Folders;
        FilterDocumentsLibrary();
    }

    private void CycleDocsSort()
    {
        var next = (DocsSortMode)(((int)_docsSort + 1) % 4);
        _docsSort = next;
        _docsSortDescending = next is DocsSortMode.Size or DocsSortMode.Date;
        UpdateDocsSortIndicators();
        FilterDocumentsLibrary();
    }

    private void SetDocsSortColumn(DocsSortMode mode)
    {
        if (_docsSort == mode) _docsSortDescending = !_docsSortDescending;
        else
        {
            _docsSort = mode;
            _docsSortDescending = mode is DocsSortMode.Size or DocsSortMode.Date;
        }
        UpdateDocsSortIndicators();
        FilterDocumentsLibrary();
    }

    private void UpdateDocsSortIndicators()
    {
        var arrow = _docsSortDescending ? " ▼" : " ▲";
        DocsSortButton.Content = _docsSort switch
        {
            DocsSortMode.Size => "Sort: Size",
            DocsSortMode.Type => "Sort: Type",
            DocsSortMode.Date => "Sort: Date",
            _ => "Sort: Name",
        };
        DocsHeaderSortType.Content = _docsSort == DocsSortMode.Type ? $"Type{arrow}" : "Type";
        DocsHeaderSortName.Content = _docsSort == DocsSortMode.Name ? $"Name{arrow}" : "Name";
        DocsHeaderSortDate.Content = _docsSort == DocsSortMode.Date ? $"Modified{arrow}" : "Modified";
        DocsHeaderSortSize.Content = _docsSort == DocsSortMode.Size ? $"Size{arrow}" : "Size";
    }

    private void ToggleDocsViewMode()
    {
        _docsGridView = !_docsGridView;
        DocsViewModeButton.Content = _docsGridView ? "View: Compact" : "View: List";
        // Re-project RowPadding so Compact vs List visually tightens/expands rows cleanly
        var pad = _docsGridView ? new Thickness(6, 2, 6, 2) : new Thickness(6, 8, 6, 8);
        _docsLibraryRows = _docsLibraryRows.Select(r => r.WithPadding(pad)).ToArray();
        FilterDocumentsLibrary();
    }

    private void EnsureDocumentsPopulated()
    {
        if (!_unified) return;
        if (_reader.Current is null && _activeExtraDocPath is null)
        {
            ShowDocumentsLibrary();
            if (_docsLibraryListing is null && !_autoLoadedDocs && !_working)
            {
                _autoLoadedDocs = true;
                var docs = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
                if (Directory.Exists(docs)) OpenDocumentsLibraryFolder(docs);
            }
        }
        else
        {
            UpdateDocumentsViewMode();
        }
    }

    private void ShowDocumentsLibrary()
    {
        StopDocListen();
        CloseReaderWebSheet();
        _showingDocsLibrary = true;
        UpdateDocumentsViewMode();
        if (_panel != ShellPanel.Reader) ShowPanel(ShellPanel.Reader);
    }

    private bool HasUnsavedActiveDocument() => _activeDocTool switch
    {
        ActiveDocTool.DocsStudio => DocsStudioDirty,
        ActiveDocTool.SheetsStudio => _sheetDirty,
        ActiveDocTool.SlidesStudio => _slidesDirty,
        ActiveDocTool.LatexStudio => LatexDirty,
        ActiveDocTool.Text => NormalizeCr(TextDocEditor.Text) != NormalizeCr(_textDocSaved),
        _ => false,
    };

    private async Task<bool> ConfirmDiscardOrSaveActiveDocumentAsync(string actionVerb = "closing")
    {
        if (!HasUnsavedActiveDocument()) return true;
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return false;
        _modalDialogOpen = true;
        ContentDialogResult res;
        try
        {
            var docName = string.IsNullOrWhiteSpace(ReaderTitle.Text) ? "this document" : $"“{ReaderTitle.Text}”";
            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Unsaved changes",
                Content = $"Save changes to {docName} before {actionVerb}?",
                PrimaryButtonText = "Save",
                SecondaryButtonText = "Don't Save",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dlg, "DocUnsavedChangesDialog");
            res = await dlg.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException)
        {
            return false;
        }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }

        if (res == ContentDialogResult.Secondary) return true;
        if (res != ContentDialogResult.Primary) return false;

        switch (_activeDocTool)
        {
            case ActiveDocTool.DocsStudio: await SaveDocsStudioAsync(saveAs: false); break;
            case ActiveDocTool.SheetsStudio: await SaveSpreadsheetAsync(saveAs: false); break;
            case ActiveDocTool.SlidesStudio: await SaveSlidesAsync(saveAs: false); break;
            case ActiveDocTool.LatexStudio: await SaveLatexAsync(saveAs: false); break;
            case ActiveDocTool.Text: await SaveTextDocumentAsync(saveAs: false); break;
        }
        return !HasUnsavedActiveDocument();
    }

    private void UnloadCurrentDocumentResources(ActiveDocTool keepTool = ActiveDocTool.None)
    {
        if (keepTool != ActiveDocTool.SlidesStudio && _slidesPresenting) SetSlidesPresentMode(false);
        HideAllDocumentViewports();

        if (keepTool is not (ActiveDocTool.Pdf or ActiveDocTool.DocxLegacy))
        {
            _reader.Close();
        }
        if (keepTool != ActiveDocTool.Pdf)
        {
            PdfImage.Source = null;
            PdfContinuousPanel.Children.Clear();
            _pdfContinuousImages.Clear();
            _pdfContinuousCards.Clear();
            _pdfRenderedPages.Clear();
        }
        if (keepTool != ActiveDocTool.DocxLegacy)
        {
            ResetDocxContent();
        }

        if (keepTool != ActiveDocTool.DocsStudio)
        {
            _docsStudioAssigning = true;
            DocsEditorBox.Text = "";
            _docsStudioAssigning = false;
            _docsStudioPath = null;
            _docsStudioSavedText = "";
            _docsUndoSnapshot = "";
            _docsUndo.Clear();
            _docsEmbeddedImages.Clear();
            _docsProLastPostedMarkup = null;
            DocsPreviewPanel.Children.Clear();
            DocsOutlineList.ItemsSource = null;
            if (_docsProReady && DocsProWebView.CoreWebView2 is not null)
            {
                try
                {
                    var emptyLayout = JsonSerializer.Deserialize<JsonElement>(FolioRichCodec.SerializeLayoutJson(new DocPageLayout()));
                    PostDocsProMessage(new { type = "load", markup = "", layout = emptyLayout, images = new Dictionary<string, string>(), theme = Root.ActualTheme == ElementTheme.Light ? "light" : "dark", zoom = 1.0, readOnly = false });
                }
                catch { }
            }
        }

        if (keepTool != ActiveDocTool.SheetsStudio)
        {
            _activeSpreadsheet = null;
            _sheetFilePath = null;
            _sheetDirty = false;
            _sheetEditMode = false;
            _sheetUndo.Clear();
            _sheetCellButtons.Clear();
            SheetRowsPanel.Children.Clear();
            SheetColHeaderStrip.Children.Clear();
            SheetRowHeaderStrip.Children.Clear();
            SheetTabsStrip.Children.Clear();
        }

        if (keepTool != ActiveDocTool.SlidesStudio)
        {
            _activeDeck = null;
            _slidesFilePath = null;
            _slidesDirty = false;
            _slidesUndo.Clear();
            SlidesFilmstripList.ItemsSource = null;
        }

        if (keepTool != ActiveDocTool.LatexStudio)
        {
            _latexAssigning = true;
            LatexEditor.Text = "";
            _latexAssigning = false;
            _latexFilePath = null;
            _latexSavedText = "";
            _latexUndoSnapshot = "";
            _latexUndo.Clear();
            LatexPreviewPanel.Children.Clear();
        }

        if (keepTool != ActiveDocTool.Text)
        {
            _textDocAssigning = true;
            TextDocEditor.Text = "";
            _textDocAssigning = false;
            _textDocPath = null;
            _textDocSaved = "";
            _textUndoSnapshot = "";
            _textUndo.Clear();
            TextDocPreviewPanel.Children.Clear();
        }

        if (keepTool != ActiveDocTool.Epub)
        {
            _activeEpub = null;
            EpubBlocksPanel.Children.Clear();
        }

        if (keepTool != ActiveDocTool.Archive && keepTool != ActiveDocTool.SpecialViewer)
        {
            _activeArchive = null;
            _activeRecovery = null;
            _activeSpecialPath = null;
            _activeSpecialKind = "";
            _activeSpecialSource = "";
            _comicPages = [];
            _activeDxf = null;
            _activeIcsEvents.Clear();
            _activeVcfContacts.Clear();
            _activeMailMessages.Clear();
            _activeFormFields.Clear();
            _xpsSvgPages = [];
            SpecialComicImage.Source = null;
            SpecialCadCanvas.Children.Clear();
            SpecialCardsPanel.Children.Clear();
            SpecialSourceBox.Text = "";
        }
    }

    private async Task<bool> CloseActiveDocumentAsync(bool promptIfDirty = true)
    {
        if (_panel != ShellPanel.Reader || (_reader.Current is null && _activeExtraDocPath is null)) return true;
        if (promptIfDirty && !await ConfirmDiscardOrSaveActiveDocumentAsync("closing")) return false;

        var closedName = ReaderTitle.Text;
        UnloadCurrentDocumentResources(ActiveDocTool.None);

        _activeExtraDocPath = null;
        _activeDocTool = ActiveDocTool.None;
        _showingDocsLibrary = true;
        ReaderTitle.Text = "";
        Title = $"{_shellTitle} — Folio";
        UpdateDocumentsViewMode();
        RefreshCommands();

        var msg = string.IsNullOrWhiteSpace(closedName) ? "Document closed" : $"Closed {closedName}";
        SetStatus(msg);
        ShowMakawToast(msg);
        return true;
    }

    private void UpdateDocumentsViewMode()
    {
        if (!_unified) return;
        var hasDoc = _reader.Current is not null || _activeExtraDocPath is not null;
        var showLib = _showingDocsLibrary || !hasDoc;
        DocumentsPage.Padding = showLib ? new Thickness(14, 6, 14, 8) : new Thickness(0);
        DocumentsLibraryView.Visibility = showLib ? Visibility.Visible : Visibility.Collapsed;
        DocumentsReaderView.Visibility = showLib ? Visibility.Collapsed : Visibility.Visible;
        if (showLib)
        {
            ReaderTitle.Text = "";
            PageStatus.Text = _docsLibraryListing?.Path ?? "";
            RefreshDocsContinueStrip();
        }
        UpdateTitleNavigation();
        UpdateUnifiedStatusBar();
        RefreshCommands();
    }

    private void RefreshDocsContinueStrip()
    {
        if (!_unified) return;
        DocsContinueItemsPanel.Children.Clear();
        var top = _recent.Take(4).ToArray();
        DocsContinueStrip.Visibility = top.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        foreach (var item in top)
        {
            var path = item.Source.Path;
            var btn = new Button
            {
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawSecondaryButtonStyle"],
                Padding = new Thickness(10, 5, 10, 5),
                Content = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 8,
                    Children =
                    {
                        new FontIcon { Glyph = "\uE8A5", FontSize = 13 },
                        new TextBlock { Text = $"{item.Title} · {item.ResumeLabel}", FontSize = 12 },
                    },
                },
            };
            btn.Click += (_, _) => RequestOpenFile(path);
            DocsContinueItemsPanel.Children.Add(btn);
        }
    }

    private void OpenDocumentsLibraryFolder(string folder, string? root = null, string? selectPath = null, string? statusAfter = null)
    {
        if (!Directory.Exists(folder))
        {
            ShowIssue("This Windows folder could not be found. Choose a folder instead.");
            return;
        }

        StartWork(async token =>
        {
            SetStatus("Reading documents folder…");
            var snapshot = await Task.Run(() => FolderBrowser.Read(root ?? folder, folder, token, allowDocx: true), token);
            token.ThrowIfCancellationRequested();
            _docsLibraryListing = snapshot;
            var pad = _docsGridView ? new Thickness(6, 2, 6, 2) : new Thickness(6, 8, 6, 8);
            _docsLibraryRows = snapshot.Entries.Select(e => BuildDocsLibraryRow(e, pad)).ToArray();
            DocsLibraryLocation.Text = snapshot.Path;
            ToolTipService.SetToolTip(DocsLibraryLocation, snapshot.Path);
            RebuildDocsLibraryBreadcrumbs(snapshot.Path, snapshot.Root);
            FilterDocumentsLibrary(selectPath);
            if (_showingDocsLibrary || (_reader.Current is null && _activeExtraDocPath is null))
            {
                _showingDocsLibrary = true;
                if (_panel != ShellPanel.Reader) ShowPanel(ShellPanel.Reader);
                else UpdateDocumentsViewMode();
                SetStatus(statusAfter ?? $"{_docsLibraryRows.Length} items in folder");
            }
        }, onIdle: () =>
        {
            UpdateTitleNavigation();
            RefreshCommands();
        });
    }

    private void RefreshDocumentsLibrary()
    {
        if (_docsLibraryListing is not { } listing) return;
        OpenDocumentsLibraryFolder(listing.Path, listing.Root, SelectedDocsLibraryRow?.Path);
    }

    private void RebuildDocsLibraryBreadcrumbs(string currentPath, string rootPath)
    {
        DocsLibraryBreadcrumbPanel.Children.Clear();
        if (string.IsNullOrWhiteSpace(currentPath)) return;

        var segments = new List<(string Label, string FullPath)>();
        var full = Path.GetFullPath(currentPath).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        var pathRoot = Path.GetPathRoot(full)?.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);

        if (!string.IsNullOrEmpty(full))
        {
            var cur = full;
            while (!string.IsNullOrEmpty(cur))
            {
                var label = Path.GetFileName(cur);
                if (string.IsNullOrEmpty(label)) label = cur;
                segments.Add((label, cur));
                var parent = Path.GetDirectoryName(cur);
                if (string.IsNullOrEmpty(parent) || string.Equals(parent, cur, StringComparison.OrdinalIgnoreCase)) break;
                cur = parent.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
                if (!string.IsNullOrEmpty(pathRoot) && string.Equals(cur, pathRoot, StringComparison.OrdinalIgnoreCase))
                {
                    segments.Add((pathRoot + Path.DirectorySeparatorChar, pathRoot + Path.DirectorySeparatorChar));
                    break;
                }
            }
            segments.Reverse();
        }

        for (var i = 0; i < segments.Count; i++)
        {
            if (i > 0)
            {
                DocsLibraryBreadcrumbPanel.Children.Add(new TextBlock
                {
                    Text = "›",
                    FontSize = 12,
                    VerticalAlignment = VerticalAlignment.Center,
                    Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorTertiaryBrush"],
                    Margin = new Thickness(1, 0, 1, 0),
                });
            }
            var (label, targetPath) = segments[i];
            var isCurrent = i == segments.Count - 1;
            var btn = new Button
            {
                Content = label,
                Padding = new Thickness(6, 2, 6, 2),
                FontSize = 11.5,
                FontWeight = isCurrent ? FontWeights.SemiBold : FontWeights.Normal,
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(4),
                IsEnabled = !isCurrent,
            };
            ToolTipService.SetToolTip(btn, targetPath);
            btn.Click += (_, _) => OpenDocumentsLibraryFolder(targetPath, rootPath);
            DocsLibraryBreadcrumbPanel.Children.Add(btn);
        }
    }

    private DocsLibraryRow BuildDocsLibraryRow(FolderEntry entry, Thickness pad)
    {
        string modLabel = "";
        long modTicks = 0;
        try
        {
            var dt = entry.IsDirectory ? Directory.GetLastWriteTime(entry.Path) : File.GetLastWriteTime(entry.Path);
            if (dt.Year > 1980)
            {
                modLabel = dt.ToString("MMM d, yyyy");
                modTicks = dt.ToUniversalTime().Ticks;
            }
        }
        catch { }

        if (entry.IsDirectory) return new(entry.Path, entry.Name, true, "DIR", "#F59E0B", true, "Folders", "Folder", 0, modLabel, pad, modTicks);
        long sizeBytes = 0;
        var sizeLabel = "";
        try
        {
            sizeBytes = new FileInfo(entry.Path).Length;
            sizeLabel = MediaSizeFormat.Format(sizeBytes);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }

        var ext = Path.GetExtension(entry.Name).ToLowerInvariant();
        var spec = FolioFormatRegistry.GetOrFallback(ext);
        var canOpen = FileReference.IsPdfFamilyPath(entry.Name) || FileReference.IsDocxPath(entry.Name) || IsExtraDocumentPath(entry.Name);
        return new(entry.Path, entry.Name, false, spec.Badge, spec.AccentHex, canOpen, spec.FilterKey, sizeLabel, sizeBytes, modLabel, pad, modTicks);
    }

    private void FilterDocumentsLibrary(string? selectPath = null)
    {
        selectPath ??= SelectedDocsLibraryRow?.Path;
        var query = DocsLibrarySearch.Text.Trim();
        IEnumerable<DocsLibraryRow> rows = _docsLibraryRows
            .Where(r => _docsFilter == DocsFilterMode.All || _docsFilter.ToString() == r.Category)
            .Where(r => query.Length == 0 || r.Name.Contains(query, StringComparison.OrdinalIgnoreCase));

        rows = (_docsSort, _docsSortDescending) switch
        {
            (DocsSortMode.Size, true) => rows.OrderByDescending(r => r.IsDirectory).ThenByDescending(r => r.SizeBytes).ThenBy(r => r.Name, NaturalSortComparer.Instance),
            (DocsSortMode.Size, false) => rows.OrderByDescending(r => r.IsDirectory).ThenBy(r => r.SizeBytes).ThenBy(r => r.Name, NaturalSortComparer.Instance),
            (DocsSortMode.Type, true) => rows.OrderByDescending(r => r.IsDirectory).ThenByDescending(r => r.Badge, StringComparer.OrdinalIgnoreCase).ThenBy(r => r.Name, NaturalSortComparer.Instance),
            (DocsSortMode.Type, false) => rows.OrderByDescending(r => r.IsDirectory).ThenBy(r => r.Badge, StringComparer.OrdinalIgnoreCase).ThenBy(r => r.Name, NaturalSortComparer.Instance),
            (DocsSortMode.Date, true) => rows.OrderByDescending(r => r.IsDirectory).ThenByDescending(r => r.ModifiedTicks).ThenBy(r => r.Name, NaturalSortComparer.Instance),
            (DocsSortMode.Date, false) => rows.OrderByDescending(r => r.IsDirectory).ThenBy(r => r.ModifiedTicks).ThenBy(r => r.Name, NaturalSortComparer.Instance),
            (_, true) => rows.OrderByDescending(r => r.IsDirectory).ThenByDescending(r => r.Name, NaturalSortComparer.Instance),
            _ => rows.OrderByDescending(r => r.IsDirectory).ThenBy(r => r.Name, NaturalSortComparer.Instance),
        };

        var filtered = rows.ToArray();
        DocsLibraryList.ItemsSource = filtered;
        QueueDocsLibraryThumbnails(filtered);
        if (!string.IsNullOrEmpty(selectPath))
        {
            var match = filtered.FirstOrDefault(r => string.Equals(r.Path, selectPath, StringComparison.OrdinalIgnoreCase));
            if (match is not null)
            {
                DocsLibraryList.SelectedItem = match;
                DocsLibraryList.ScrollIntoView(match);
            }
        }
        var totalDirs = filtered.Count(r => r.IsDirectory);
        var totalFiles = filtered.Length - totalDirs;
        DocsLibSummaryLabel.Text = $"{totalFiles} file(s), {totalDirs} folder(s) shown · Right-click or select an item for Rename (F2), Duplicate, Reveal, or Delete";
        DocsLibraryEmpty.Visibility = filtered.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        DocsLibraryEmpty.Text = query.Length == 0 && _docsFilter == DocsFilterMode.All
            ? "No readable files in this folder yet. Use + New above or click Open File…."
            : "No files match this filter.";
        RefreshCommands();
    }

    private void OnDocsLibraryFilterChanged(object sender, TextChangedEventArgs args) => FilterDocumentsLibrary();
    private void OnDocsLibrarySelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        UpdateDocsSelectionBar();
        RefreshCommands();
    }

    private void OnDocsLibraryItemClick(object sender, ItemClickEventArgs args) => RefreshCommands();

    private void OnDocsLibraryDoubleTapped(object sender, DoubleTappedRoutedEventArgs args) => OpenSelectedDocsLibraryItem();

    private void OpenSelectedDocsLibraryItem()
    {
        if (SelectedDocsLibraryRow is not { } row || !row.CanOpenInReader || _docsLibraryListing is not { } listing) return;
        if (row.IsDirectory) OpenDocumentsLibraryFolder(row.Path, listing.Root);
        else StartWork(token => OpenAsync(row.Path, token, listing.Root));
    }

    private void OnDocsLibraryKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter && SelectedDocsLibraryRow is { } row && _docsLibraryListing is { } listing)
        {
            if (row.IsDirectory) OpenDocumentsLibraryFolder(row.Path, listing.Root);
            else if (row.CanOpenInReader) StartWork(token => OpenAsync(row.Path, token, listing.Root));
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.F2 && SelectedDocsLibraryRow is not null)
        {
            _ = RenameSelectedLibraryItemAsync();
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.Escape && (_docsSelectMode || SelectedDocsLibraryRows.Count > 1))
        {
            Execute("DocsLibClearSelection");
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.Delete && SelectedDocsLibraryRows.Count > 0)
        {
            _ = DeleteSelectedLibraryItemAsync();
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.F5)
        {
            RefreshDocumentsLibrary();
            args.Handled = true;
        }
        else if (KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Menu))
        {
            if (args.Key == VirtualKey.C && SelectedDocsLibraryRows.Count > 0)
            {
                CopySelectedLibraryItems();
                args.Handled = true;
            }
            else if (args.Key == VirtualKey.X && SelectedDocsLibraryRows.Count > 0)
            {
                CutSelectedLibraryItems();
                args.Handled = true;
            }
            else if (args.Key == VirtualKey.V && _docsClipboardPaths.Length > 0)
            {
                _ = PasteLibraryItemsAsync();
                args.Handled = true;
            }
            else if (args.Key == VirtualKey.A && _docsLibraryRows.Length > 0)
            {
                DocsLibraryList.SelectAll();
                args.Handled = true;
            }
        }
    }

    private void CopySelectedLibraryItems() => StageLibraryClipboard(cut: false);
    private void CutSelectedLibraryItems() => StageLibraryClipboard(cut: true);

    private void StageLibraryClipboard(bool cut)
    {
        var items = SelectedDocsLibraryRows;
        if (items.Count == 0) return;
        _docsClipboardPaths = items.Select(r => r.Path).ToArray();
        _docsClipboardCut = cut;
        try
        {
            var package = new DataPackage
            {
                RequestedOperation = cut ? DataPackageOperation.Move : DataPackageOperation.Copy,
            };
            package.SetText(string.Join(Environment.NewLine, _docsClipboardPaths));
            Clipboard.SetContent(package);
        }
        catch { }
        SetStatus($"{(cut ? "Cut" : "Copied")} {items.Count} item(s) — press Ctrl+V in target folder");
        RefreshCommands();
    }

    private async Task PasteLibraryItemsAsync()
    {
        if (_docsLibraryListing is not { } listing || _docsClipboardPaths.Length == 0) return;
        var sources = _docsClipboardPaths;
        var move = _docsClipboardCut;
        try
        {
            var created = await Task.Run(() => FileOperations.CopyOrMoveItems(sources, listing.Path, move));
            if (move)
            {
                _docsClipboardPaths = [];
                _docsClipboardCut = false;
            }
            OpenDocumentsLibraryFolder(listing.Path, listing.Root, created.LastOrDefault(),
                $"{(move ? "Moved" : "Pasted")} {created.Count} item(s)");
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
    }

    private async Task CreateLibraryFolderDialogAsync()
    {
        if (_modalDialogOpen || _closing || _docsLibraryListing is not { } listing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var box = new TextBox { Header = "New Folder Name", PlaceholderText = "e.g. Research Notes", Text = "New Folder" };
            box.SelectAll();
            AutomationProperties.SetAutomationId(box, "DocsLibNewFolderInput");
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Create Folder",
                Content = box,
                PrimaryButtonText = "Create",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "DocsLibNewFolderDialog");
            if (await dialog.ShowAsync() == ContentDialogResult.Primary)
            {
                var created = FileOperations.CreateFolder(listing.Path, box.Text);
                OpenDocumentsLibraryFolder(listing.Path, listing.Root, created, $"Created folder {Path.GetFileName(created)}");
            }
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            UpdateTitleNavigation();
            RefreshCommands();
        }
    }

    private async Task RenameSelectedLibraryItemAsync()
    {
        if (_modalDialogOpen || _closing || _docsLibraryListing is not { } listing || SelectedDocsLibraryRow is not { } row || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var box = new TextBox { Header = "New Name", Text = row.Name };
            box.SelectAll();
            AutomationProperties.SetAutomationId(box, "DocsLibRenameInput");
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = $"Rename “{row.Name}”",
                Content = box,
                PrimaryButtonText = "Rename",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "DocsLibRenameDialog");
            if (await dialog.ShowAsync() == ContentDialogResult.Primary)
            {
                var renamed = FileOperations.RenameItem(row.Path, box.Text);
                OpenDocumentsLibraryFolder(listing.Path, listing.Root, renamed, $"Renamed to {Path.GetFileName(renamed)}");
            }
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            UpdateTitleNavigation();
            RefreshCommands();
        }
    }

    private void DuplicateSelectedLibraryItem()
    {
        if (_docsLibraryListing is not { } listing || SelectedDocsLibraryRow is not { IsDirectory: false } row) return;
        try
        {
            var copyPath = FileOperations.DuplicateFile(row.Path);
            OpenDocumentsLibraryFolder(listing.Path, listing.Root, copyPath);
            SetStatus($"Created {Path.GetFileName(copyPath)}");
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
    }

    private void RevealSelectedLibraryItem()
    {
        if (SelectedDocsLibraryRow is { } row) Explorer.RevealFile(row.Path);
    }

    private async Task DeleteSelectedLibraryItemAsync()
    {
        var selected = SelectedDocsLibraryRows;
        if (_modalDialogOpen || _closing || _docsLibraryListing is not { } listing || selected.Count == 0 || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var summary = selected.Count == 1
                ? $"Move “{selected[0].Name}” to the Windows Recycle Bin? You can restore it later from Recycle Bin."
                : $"Move {selected.Count} selected items to the Windows Recycle Bin? You can restore them later from Recycle Bin.";
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Move to Recycle Bin",
                Content = summary,
                PrimaryButtonText = "Move to Recycle Bin",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dialog, "DocsLibDeleteDialog");
            if (await dialog.ShowAsync() == ContentDialogResult.Primary)
            {
                await Task.Run(() =>
                {
                    foreach (var row in selected) FileOperations.MoveToRecycleBin(row.Path);
                });
                var statusMsg = selected.Count == 1
                    ? $"Moved “{selected[0].Name}” to Recycle Bin"
                    : $"Moved {selected.Count} items to Recycle Bin";
                OpenDocumentsLibraryFolder(listing.Path, listing.Root, statusAfter: statusMsg);
            }
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            UpdateTitleNavigation();
            RefreshCommands();
        }
    }

    // ==================== Universal Find & Replace ====================

    private void ShowDocsFindReplace()
    {
        if (!_unified || _panel != ShellPanel.Reader || _showingDocsLibrary || !IsEditableDocTool) return;
        _docsFindVisible = true;
        DocsFindReplaceBar.Visibility = Visibility.Visible;
        DocsFindInput.Focus(FocusState.Programmatic);
        DocsFindInput.SelectAll();
        UpdateDocsFindCountLabel();
        RefreshCommands();
    }

    private void HideDocsFindReplace()
    {
        _docsFindVisible = false;
        DocsFindReplaceBar.Visibility = Visibility.Collapsed;
        RefreshCommands();
    }

    private void OnDocsFindTextChanged(object sender, TextChangedEventArgs args)
    {
        _docsFindCursor = 0;
        UpdateDocsFindCountLabel();
    }

    private void OnDocsFindKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter)
        {
            RunDocsFind(forward: true);
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.Escape)
        {
            HideDocsFindReplace();
            args.Handled = true;
        }
    }

    private TextBox? GetActiveTextEditorBox() => _activeDocTool switch
    {
        ActiveDocTool.DocsStudio => DocsEditorBox,
        ActiveDocTool.LatexStudio => LatexEditor,
        ActiveDocTool.Text => TextDocEditor,
        _ => null,
    };

    private void UpdateDocsFindCountLabel()
    {
        var query = DocsFindInput.Text ?? "";
        if (query.Length == 0) { DocsFindCountLabel.Text = ""; return; }

        var count = 0;
        if (GetActiveTextEditorBox() is { } box)
        {
            var txt = box.Text ?? "";
            var idx = 0;
            while ((idx = txt.IndexOf(query, idx, StringComparison.OrdinalIgnoreCase)) >= 0) { count++; idx += Math.Max(1, query.Length); }
        }
        else if (_activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is { Sheets.Count: > 0 } wb)
        {
            var s = wb.Sheets[_activeSheetIndex];
            count = s.RawInputs.Keys.Count(k => s.GetDisplay(k.Row, k.Col).Contains(query, StringComparison.OrdinalIgnoreCase));
        }
        else if (_activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is { } deck)
        {
            count = deck.Slides.Count(s =>
                s.Title.Contains(query, StringComparison.OrdinalIgnoreCase) ||
                s.Body.Contains(query, StringComparison.OrdinalIgnoreCase));
        }

        DocsFindCountLabel.Text = count == 0 ? "0 matches" : $"{count} match(es)";
    }

    private void RunDocsFind(bool forward)
    {
        var query = DocsFindInput.Text ?? "";
        if (query.Length == 0) return;

        // Page (WebView2) mode: find in the canvas itself — searching the
        // hidden source box selected invisible text and looked broken.
        if (_activeDocTool == ActiveDocTool.DocsStudio && DocsProWebActive)
        {
            PostDocsProMessage(new { type = "find", query, backward = !forward });
            UpdateDocsFindCountLabel();
            return;
        }

        if (GetActiveTextEditorBox() is { } box)
        {
            var text = box.Text ?? "";
            if (text.Length == 0) return;
            int idx;
            if (forward)
            {
                var start = Math.Clamp(Math.Max(box.SelectionStart + box.SelectionLength, _docsFindCursor), 0, text.Length);
                idx = text.IndexOf(query, start, StringComparison.OrdinalIgnoreCase);
                if (idx < 0 && start > 0) idx = text.IndexOf(query, 0, StringComparison.OrdinalIgnoreCase);
            }
            else
            {
                var start = Math.Clamp(box.SelectionStart - 1, 0, Math.Max(0, text.Length - 1));
                idx = text.LastIndexOf(query, start, StringComparison.OrdinalIgnoreCase);
                if (idx < 0) idx = text.LastIndexOf(query, text.Length - 1, StringComparison.OrdinalIgnoreCase);
            }
            if (idx >= 0)
            {
                box.Focus(FocusState.Programmatic);
                box.Select(idx, query.Length);
                _docsFindCursor = idx + query.Length;
            }
            UpdateDocsFindCountLabel();
            return;
        }

        if (_activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is { Sheets.Count: > 0 } wb)
        {
            var sheet = wb.Sheets[_activeSheetIndex];
            var coords = new List<(int Row, int Col)>();
            for (var r = 1; r <= sheet.RowCount; r++)
                for (var c = 1; c <= sheet.ColumnCount; c++)
                    if (sheet.GetDisplay(r, c).Contains(query, StringComparison.OrdinalIgnoreCase)) coords.Add((r, c));
            if (coords.Count == 0) { UpdateDocsFindCountLabel(); return; }
            var curIdx = coords.FindIndex(k => k.Row == _selectedSheetRow && k.Col == _selectedSheetCol);
            var next = forward
                ? coords[(curIdx + 1) % coords.Count]
                : coords[((curIdx - 1) % coords.Count + coords.Count) % coords.Count];
            SelectSheetCell(next.Row, next.Col, focusFormulaBar: false, scrollIntoView: true);
            UpdateDocsFindCountLabel();
            return;
        }

        if (_activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is { Slides.Count: > 0 } deck)
        {
            for (var offset = 1; offset <= deck.Slides.Count; offset++)
            {
                var idx = forward
                    ? (_activeSlideIndex + offset) % deck.Slides.Count
                    : ((_activeSlideIndex - offset) % deck.Slides.Count + deck.Slides.Count) % deck.Slides.Count;
                var sl = deck.Slides[idx];
                if (sl.Title.Contains(query, StringComparison.OrdinalIgnoreCase) ||
                    sl.Body.Contains(query, StringComparison.OrdinalIgnoreCase))
                {
                    _activeSlideIndex = idx;
                    RefreshSlidesFilmstrip();
                    RenderActiveSlide(syncInputs: true);
                    break;
                }
            }
            UpdateDocsFindCountLabel();
        }
    }

    private void RunDocsReplace(bool replaceAll)
    {
        var query = DocsFindInput.Text ?? "";
        var replacement = DocsReplaceInput.Text ?? "";
        if (query.Length == 0) return;

        if (GetActiveTextEditorBox() is { } box)
        {
            var text = box.Text ?? "";
            if (replaceAll)
            {
                var next = text.Replace(query, replacement, StringComparison.OrdinalIgnoreCase);
                if (next != text) { box.Text = next; SetStatus("Replaced all occurrences"); }
            }
            else
            {
                if (box.SelectionLength > 0 && string.Equals(box.SelectedText, query, StringComparison.OrdinalIgnoreCase))
                {
                    var pos = box.SelectionStart;
                    box.Text = string.Concat(text.AsSpan(0, pos), replacement, text.AsSpan(pos + box.SelectionLength));
                    box.Select(pos + replacement.Length, 0);
                }
                RunDocsFind(forward: true);
            }
            UpdateDocsFindCountLabel();
            return;
        }

        if (_activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is { Sheets.Count: > 0 } wb)
        {
            var sheet = wb.Sheets[_activeSheetIndex];
            PushSheetUndo();
            var changed = 0;
            foreach (var coord in sheet.RawInputs.Keys.ToArray())
            {
                if (!replaceAll && (coord.Row != _selectedSheetRow || coord.Col != _selectedSheetCol)) continue;
                var raw = sheet.RawInputs[coord];
                var updated = raw.Replace(query, replacement, StringComparison.OrdinalIgnoreCase);
                if (updated != raw)
                {
                    wb.SetCell(_activeSheetIndex, coord.Row, coord.Col, updated);
                    changed++;
                }
            }
            if (changed > 0)
            {
                _sheetDirty = true;
                RenderInteractiveGrid(sheet);
                SyncFormulaBar();
                UpdateSheetStats(sheet);
                SetStatus($"Updated {changed} cell(s)");
            }
            UpdateDocsFindCountLabel();
        }
    }

    // ==================== Extra Documents Router ====================

    private async Task OpenExtraDocumentAsync(string path, string? selectedRoot, CancellationToken token)
    {
        var root = selectedRoot ?? Path.GetDirectoryName(path) ?? throw new NotSupportedException();
        var fileName = Path.GetFileName(path);
        var ext = Path.GetExtension(path).ToLowerInvariant();

        if (IsSheetPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} spreadsheet…");
            var sheet = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return DelimitedSheetReader.Read(fileName, stream, token);
            }, token);
            token.ThrowIfCancellationRequested();
            var wb = SpreadsheetWorkbook.FromDelimited(fileName, sheet);
            DisplaySpreadsheetStudio(path, fileName, wb, $"{ext.TrimStart('.').ToUpperInvariant()} imported into Sheets Studio · Save as .xlsx or export CSV/PDF");
            SetStatus($"{fileName} opened ({sheet.RowCount} rows × {sheet.ColumnCount} cols)");
            return;
        }

        if (IsXlsxPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} workbook…");
            var hasMacros = false;
            var rawWb = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                if (ext is ".xls" or ".xlt")
                    return LegacyOfficeReader.ReadLegacyXlsAsWorkbook(fileName, stream);
                hasMacros = CoreOfficeFormatsService.HasVbaMacros(stream);
                return XlsxWorkbookReader.Read(fileName, stream, token);
            }, token);
            token.ThrowIfCancellationRequested();
            var wb = SpreadsheetWorkbook.FromXlsx(rawWb);
            var note = ext is ".xls" or ".xlt"
                ? $"Legacy {ext.ToUpperInvariant()} imported into Sheets Studio · Save As .xlsx or .ods to preserve edits"
                : hasMacros
                    ? $"Macro-enabled {ext.ToUpperInvariant()} · Original VBA macros preserved untouched on disk; Save As .xlsx/.ods exports clean data"
                    : ext is ".xltx" or ".xltm"
                        ? $"Template {ext.ToUpperInvariant()} · Save As creates a new workbook without altering template"
                        : "Interactive Sheets Studio · Frozen Headers, Live Formulas & .xlsx/.ods/.csv/.pdf export";
            DisplaySpreadsheetStudio(path, fileName, wb, note);
            var active = wb.Sheets[0];
            SetStatus($"{fileName} opened ({wb.Sheets.Count} sheet(s) · {active.RowCount} × {active.ColumnCount})");
            return;
        }

        if (IsOdfSheetPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} OpenDocument spreadsheet…");
            var wb = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return OdfDocumentService.ReadOdsAsWorkbook(fileName, stream, isFlatXml: ext == ".fods");
            }, token);
            token.ThrowIfCancellationRequested();
            var note = ext == ".ots"
                ? "ODF Spreadsheet Template · Save As creates a new .ods/.xlsx workbook"
                : "OpenDocument Spreadsheet · Full formula CRUD & native .ods/.fods/.xlsx/.csv/.pdf Save";
            DisplaySpreadsheetStudio(path, fileName, wb, note);
            var active = wb.Sheets[0];
            SetStatus($"{fileName} opened ({wb.Sheets.Count} sheet(s) · {active.RowCount} × {active.ColumnCount})");
            return;
        }

        if (IsTabularDataPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} tabular workbook…");
            var wb = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return ext switch
                {
                    ".dif" => CoreOfficeFormatsService.ReadDifAsWorkbook(fileName, stream),
                    ".sylk" or ".slk" => CoreOfficeFormatsService.ReadSylkAsWorkbook(fileName, stream),
                    ".gnumeric" => CoreOfficeFormatsService.ReadGnumericAsWorkbook(fileName, stream),
                    _ => throw new ReaderException($"Unsupported tabular extension {ext}."),
                };
            }, token);
            token.ThrowIfCancellationRequested();
            DisplaySpreadsheetStudio(path, fileName, wb, $"{ext.ToUpperInvariant()} workbook · Full formula/cell edit & native Save or Export .xlsx/.ods/.csv/.pdf");
            var active = wb.Sheets[0];
            SetStatus($"{fileName} opened ({wb.Sheets.Count} sheet(s) · {active.RowCount} × {active.ColumnCount})");
            return;
        }

        if (IsSlidesPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} presentation…");
            var hasMacros = false;
            var deck = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                if (ext is ".ppt" or ".pot" or ".pps")
                {
                    var slides = LegacyOfficeReader.ReadLegacyPptSlides(fileName, stream);
                    return new PresentationDeck(fileName, DeckThemeKind.ObsidianExecutive, slides);
                }
                hasMacros = CoreOfficeFormatsService.HasVbaMacros(stream);
                return PptxDeckReader.Read(fileName, stream, token);
            }, token);
            token.ThrowIfCancellationRequested();
            var note = ext is ".ppt" or ".pot" or ".pps"
                ? $"Legacy {ext.ToUpperInvariant()} imported into Slides Studio · Save As .pptx or .odp to preserve edits"
                : hasMacros
                    ? $"Macro-enabled {ext.ToUpperInvariant()} · Original VBA macros untouched on disk; Save As .pptx/.odp exports clean deck"
                    : ext is ".potx" or ".potm"
                        ? $"Template {ext.ToUpperInvariant()} · Save As creates a new deck without modifying template"
                        : "Slides Studio · Sorter Grid, 16:9 Stage, Speaker Notes, Present Mode (F5) & .pptx/.odp/.pdf export";
            DisplaySlidesStudio(path, fileName, deck, note);
            SetStatus($"{fileName} opened ({deck.Slides.Count} slide(s))");
            return;
        }

        if (IsOdfSlidesPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} OpenDocument presentation…");
            var deck = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return OdfDocumentService.ReadOdpAsDeck(fileName, stream, isFlatXml: ext == ".fodp");
            }, token);
            token.ThrowIfCancellationRequested();
            var note = ext == ".otp"
                ? "ODF Presentation Template · Save As creates a new .odp/.pptx deck"
                : "OpenDocument Presentation · Full Slide CRUD, Speaker Notes, F5 Present Mode & native .odp/.fodp/.pptx/.pdf Save";
            DisplaySlidesStudio(path, fileName, deck, note);
            SetStatus($"{fileName} opened ({deck.Slides.Count} slide(s))");
            return;
        }

        if (IsLatexPath(path))
        {
            SetStatus("Opening LaTeX document…");
            var content = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                if (stream.Length > 4 * 1024 * 1024) throw new ReaderException("LaTeX file exceeds 4 MB limit.");
                using var reader = new StreamReader(stream, new UTF8Encoding(false, true), detectEncodingFromByteOrderMarks: true);
                return reader.ReadToEnd();
            }, token);
            token.ThrowIfCancellationRequested();
            DisplayLatexStudio(path, fileName, content, "LaTeX Workbench · Live Math Typesetting, Outline, Diagnostics & PDF/HTML Export");
            SetStatus($"{fileName} opened in LaTeX Workbench");
            return;
        }

        if (IsDocsVariantPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} document…");
            var hasMacros = false;
            var doc = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                hasMacros = CoreOfficeFormatsService.HasVbaMacros(stream);
                return DocxBodyReader.ReadVariant(fileName, stream, token);
            }, token);
            token.ThrowIfCancellationRequested();
            var imageStore = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            var markup = DocxWriter.DocxToEditableMarkup(doc, imageStore);
            var note = hasMacros
                ? $"Macro-enabled {ext.ToUpperInvariant()} · Original VBA macros preserved untouched on disk; Save As .docx/.odt exports clean text"
                : $"Word template {ext.ToUpperInvariant()} · Save As creates a new .docx/.odt/.rtf document";
            DisplayDocsStudio(path, fileName, markup, note, imageStore);
            SetStatus($"{fileName} opened in Docs Studio");
            return;
        }

        if (IsOdfWordPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} OpenDocument text…");
            var markup = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return OdfDocumentService.ReadOdtAsMarkup(stream, isFlatXml: ext == ".fodt");
            }, token);
            token.ThrowIfCancellationRequested();
            var note = ext == ".ott"
                ? "ODF Text Template · Save As creates a new .odt/.docx/.rtf document"
                : "OpenDocument Text · Native .odt/.fodt Save, Outline, Equations & .docx/.pdf/.html export";
            DisplayDocsStudio(path, fileName, markup, note);
            SetStatus($"{fileName} opened in Docs Studio");
            return;
        }

        if (IsAbiWordPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} AbiWord document…");
            var markup = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return CoreOfficeFormatsService.ReadAbiWordAsMarkup(stream, isGzip: ext == ".zabw");
            }, token);
            token.ThrowIfCancellationRequested();
            DisplayDocsStudio(path, fileName, markup, $"AbiWord ({ext.ToUpperInvariant()}) · Native .abw/.zabw Save & .docx/.odt/.pdf export");
            SetStatus($"{fileName} opened in Docs Studio");
            return;
        }

        if (IsLegacyDocPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} document…");
            var markup = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return LegacyOfficeReader.ReadLegacyDocOrRtfAsMarkup(fileName, stream);
            }, token);
            token.ThrowIfCancellationRequested();
            var note = ext == ".rtf"
                ? "Rich Text Format (.rtf) · Native .rtf Save & .docx/.odt/.pdf/HTML export"
                : $"Imported {ext.ToUpperInvariant()} into Docs Studio · Save As .docx, .odt or .rtf";
            DisplayDocsStudio(path, fileName, markup, note);
            SetStatus($"{fileName} opened in Docs Studio");
            return;
        }

        if (IsEpubPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} e-book…");
            var book = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return ext switch
                {
                    ".epub" => EpubBookReader.Read(fileName, stream, token),
                    ".fb2" => ShelfEbookAndComicService.ReadFb2AsEpubBook(fileName, stream),
                    _ => ShelfEbookAndComicService.ReadPalmOrTcrEbook(fileName, stream, ext),
                };
            }, token);
            token.ThrowIfCancellationRequested();
            DisplayEpubDocument(path, book);
            SetStatus($"{book.Title} opened ({book.Chapters.Count} chapter(s))");
            return;
        }

        if (IsArchivePath(path))
        {
            SetStatus("Inspecting archive…");
            await OpenArchiveDocumentAsync(path, token);
            return;
        }

        if (IsLegacyStructuredDocPath(path))
        {
            SetStatus($"Importing structured legacy {ext.TrimStart('.').ToUpperInvariant()} document…");
            var markup = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return LegacyStructuredOfficeService.ReadLegacyStructuredDocAsMarkup(fileName, stream, ext);
            }, token);
            token.ThrowIfCancellationRequested();
            DisplayDocsStudio(path, fileName, markup, $"Imported {ext.ToUpperInvariant()} into Docs Studio · Save As .docx, .odt, .rtf or .pdf");
            SetStatus($"{fileName} opened in Docs Studio");
            return;
        }

        if (IsLegacyStructuredSheetPath(path))
        {
            SetStatus($"Importing structured legacy {ext.TrimStart('.').ToUpperInvariant()} spreadsheet…");
            var rawWb = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return LegacyStructuredOfficeService.ReadLegacyStructuredSheetAsWorkbook(fileName, stream, ext);
            }, token);
            token.ThrowIfCancellationRequested();
            var wb = SpreadsheetWorkbook.FromXlsx(rawWb);
            DisplaySpreadsheetStudio(path, fileName, wb, $"Imported {ext.ToUpperInvariant()} into Sheets Studio · Save As .xlsx, .ods, .csv or .pdf");
            var active = wb.Sheets[0];
            SetStatus($"{fileName} opened ({wb.Sheets.Count} sheet(s) · {active.RowCount} × {active.ColumnCount})");
            return;
        }

        if (IsLegacyStructuredSlidesPath(path))
        {
            SetStatus($"Importing legacy {ext.TrimStart('.').ToUpperInvariant()} presentation…");
            var deck = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                return LegacyStructuredOfficeService.ReadLegacyStructuredSlidesAsDeck(fileName, stream, ext);
            }, token);
            token.ThrowIfCancellationRequested();
            DisplaySlidesStudio(path, fileName, deck, $"Imported {ext.ToUpperInvariant()} into Slides Studio · Save As .pptx, .odp or .pdf");
            SetStatus($"{fileName} opened ({deck.Slides.Count} slide(s))");
            return;
        }

        if (IsComicPath(path) || IsVectorCadPath(path) || IsHtmlDocPath(path) || IsPimPath(path) ||
            IsPdfFormPath(path) || IsXpsPath(path) || IsBinaryRecoveryPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} file…");
            await OpenSpecialViewerDocumentAsync(path, token);
            return;
        }

        if (IsScriptOrNotesPath(path))
        {
            SetStatus($"Opening {ext.TrimStart('.').ToUpperInvariant()} script/notes document…");
            var markup = await Task.Run(() =>
            {
                if (ext == ".scriv") return ScriptAndNotesService.ReadScrivAsMarkup(path);
                using var stream = LocalMusicFile.Open(root, path);
                return ext switch
                {
                    ".fdx" => ScriptAndNotesService.ReadFdxAsFountain(stream),
                    ".fountain" => new StreamReader(stream, new UTF8Encoding(false, true), detectEncodingFromByteOrderMarks: true).ReadToEnd(),
                    ".enex" => ScriptAndNotesService.ReadEnexAsMarkup(stream),
                    ".idml" => ScriptAndNotesService.ReadIdmlAsMarkup(stream),
                    ".celtx" => ScriptAndNotesService.ReadCeltxAsFountain(stream),
                    _ => throw new ReaderException($"Unsupported script/notes extension {ext}."),
                };
            }, token);
            token.ThrowIfCancellationRequested();
            var note = ext switch
            {
                ".fdx" => "Final Draft Screenplay (.fdx) · Fountain syntax CRUD & native .fdx Save",
                ".fountain" => "Fountain Screenplay (.fountain) · Full CRUD & native .fountain / .fdx Save",
                ".enex" => "Evernote Archive (.enex) · Structured Notes CRUD & native .enex / .docx / .pdf Save",
                _ => $"Imported {ext.ToUpperInvariant()} story/notes · Save As .docx, .odt, .fdx, .fountain, or .enex",
            };
            DisplayDocsStudio(path, fileName, markup, note);
            SetStatus($"{fileName} opened in Docs Studio");
            return;
        }

        if (IsTextDocPath(path))
        {
            SetStatus("Opening document in Text & Markup Studio…");
            string content;
            string mhtmlTitle = "";
            string mhtmlLocation = "";
            var rawContent = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.Open(root, path);
                if (stream.Length > 4 * 1024 * 1024) throw new ReaderException("Text file exceeds 4 MB limit. Open it in Code Studio for massive files.");
                using var reader = new StreamReader(stream, new UTF8Encoding(false, true), detectEncodingFromByteOrderMarks: true);
                return reader.ReadToEnd();
            }, token);
            token.ThrowIfCancellationRequested();
            if (ext is ".mhtml" or ".mht")
            {
                var mht = await Task.Run(() => TechnicalMarkupService.UnpackMhtml(rawContent), token);
                content = mht.BodyHtml;
                mhtmlTitle = mht.Title;
                mhtmlLocation = mht.ContentLocation;
            }
            else
            {
                content = rawContent;
            }
            DisplayTextDocument(path, fileName, content, mhtmlTitle, mhtmlLocation);
            SetStatus(ext is ".mhtml" or ".mht"
                ? $"{fileName} unpacked in Jot · Native MIME .mht/.mhtml Save"
                : $"{fileName} opened in Jot Markup Studio");
        }
    }

    // ==================== Upgraded EPUB Reader + Bookmarks & Notes CRUD ====================

    private void DisplayEpubDocument(string path, EpubBook book)
    {
        UnloadCurrentDocumentResources(ActiveDocTool.Epub);
        HideAllDocumentViewports();
        _activeDocTool = ActiveDocTool.Epub;
        _activeExtraDocPath = path;
        _activeEpub = book;
        _showingDocsLibrary = false;

        EpubHostGrid.Visibility = Visibility.Visible;
        ApplyEpubNotesDrawerVisibility();

        _epubAssigningToc = true;
        EpubTocCombo.ItemsSource = book.Chapters.Select((c, idx) => $"{idx + 1}. {c.Title}").ToArray();
        _epubAssigningToc = false;

        ApplyEpubTheme();
        ReaderTitle.Text = string.IsNullOrEmpty(book.Author) ? book.Title : $"{book.Title} — {book.Author}";
        Title = $"{_shellTitle} — {book.Title}";
        TitleBarContext.Text = $"Documents · {book.Title}";

        var savedCh = _epubLastChapter.GetValueOrDefault(path, 0);
        RenderEpubChapter(savedCh);
        ShowWorkspace(true);
        UpdateDocumentsViewMode();
    }

    private void RenderEpubChapter(int index, bool scrollToBottom = false)
    {
        if (_activeEpub is not { Chapters.Count: > 0 } book) return;
        _activeEpubChapterIndex = Math.Clamp(index, 0, book.Chapters.Count - 1);
        var chapter = book.Chapters[_activeEpubChapterIndex];

        if (!string.IsNullOrEmpty(_activeExtraDocPath))
        {
            _epubLastChapter[_activeExtraDocPath] = _activeEpubChapterIndex;
            SaveEpubState();
        }

        var fgBrush = _epubThemeIndex switch
        {
            1 => new SolidColorBrush(Color.FromArgb(255, 62, 46, 32)),
            2 => new SolidColorBrush(Color.FromArgb(255, 15, 23, 42)),
            3 => new SolidColorBrush(Color.FromArgb(255, 226, 232, 240)),
            _ => (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorPrimaryBrush"],
        };

        var font = _epubFontFamilyIndex switch
        {
            1 => new FontFamily("Segoe UI, Arial"),
            2 => new FontFamily("Cascadia Code, Consolas"),
            _ => new FontFamily("Georgia, Cambria, Times New Roman"),
        };

        EpubBlocksPanel.Children.Clear();
        var epubGen = ++_epubRenderGeneration;
        var cardBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"];
        var accentBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawAccentBrush"];
        var borderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"];
        FrameworkElement? firstHighlight = null;

        foreach (var block in chapter.Blocks)
        {
            if (block.ImageBytes is { Length: > 0 } imgBytes)
            {
                var img = new Image { MaxHeight = 420, MaxWidth = 680, Stretch = Stretch.Uniform, HorizontalAlignment = HorizontalAlignment.Center };
                _ = LoadEpubImageBytesAsync(img, imgBytes, epubGen);
                var stack = new StackPanel { Spacing = 6 };
                stack.Children.Add(img);
                if (!string.IsNullOrWhiteSpace(block.ImageAlt))
                {
                    stack.Children.Add(new TextBlock
                    {
                        Text = block.ImageAlt,
                        FontSize = 12,
                        Foreground = fgBrush,
                        Opacity = 0.75,
                        HorizontalAlignment = HorizontalAlignment.Center,
                        TextWrapping = TextWrapping.Wrap,
                    });
                }
                EpubBlocksPanel.Children.Add(new Border
                {
                    Background = cardBrush,
                    BorderBrush = borderBrush,
                    BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(8),
                    Padding = new Thickness(10),
                    Child = stack,
                });
                continue;
            }

            if (block.IsCode)
            {
                EpubBlocksPanel.Children.Add(new Border
                {
                    Background = cardBrush,
                    BorderBrush = borderBrush,
                    BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(6),
                    Padding = new Thickness(12, 10, 12, 10),
                    Child = new ScrollViewer
                    {
                        HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
                        HorizontalScrollMode = ScrollMode.Auto,
                        VerticalScrollMode = ScrollMode.Disabled,
                        Content = new TextBlock
                        {
                            Text = block.Text,
                            FontFamily = new FontFamily("Cascadia Code, Consolas"),
                            FontSize = Math.Max(11.5, _epubFontSize - 2),
                            Foreground = fgBrush,
                            IsTextSelectionEnabled = true,
                        },
                    },
                });
                continue;
            }

            var tb = new TextBlock
            {
                Text = block.Text,
                TextWrapping = TextWrapping.Wrap,
                IsTextSelectionEnabled = true,
                FontFamily = font,
                Foreground = fgBrush,
                FontSize = block.IsHeading ? _epubFontSize + 5 : _epubFontSize,
                FontWeight = block.IsHeading ? FontWeights.SemiBold : FontWeights.Normal,
                LineHeight = block.IsHeading ? _epubFontSize + 13 : _epubFontSize + 9,
                Margin = block.IsHeading ? new Thickness(0, 6, 0, 2) : new Thickness(0),
            };

            if (!string.IsNullOrEmpty(_epubHighlightQuery) &&
                block.Text.Contains(_epubHighlightQuery, StringComparison.OrdinalIgnoreCase))
            {
                var hitBorder = new Border
                {
                    BorderBrush = accentBrush,
                    BorderThickness = new Thickness(3, 0, 0, 0),
                    Background = new SolidColorBrush(Color.FromArgb(30, 59, 130, 246)),
                    CornerRadius = new CornerRadius(4),
                    Padding = new Thickness(10, 6, 10, 6),
                    Child = tb,
                };
                firstHighlight ??= hitBorder;
                EpubBlocksPanel.Children.Add(hitBorder);
            }
            else
            {
                EpubBlocksPanel.Children.Add(tb);
            }
        }

        _epubAssigningToc = true;
        EpubTocCombo.SelectedIndex = _activeEpubChapterIndex;
        _epubAssigningToc = false;

        var pct = (double)(_activeEpubChapterIndex + 1) / book.Chapters.Count * 100.0;
        EpubProgressBar.Value = pct;
        EpubProgressLabel.Text = $"{Math.Round(pct)}% ({_activeEpubChapterIndex + 1}/{book.Chapters.Count})";

        EpubChapterLabel.Text = $"Chapter {_activeEpubChapterIndex + 1} of {book.Chapters.Count} · {chapter.Title}";
        PageStatus.Text = $"Ch {_activeEpubChapterIndex + 1} / {book.Chapters.Count}";
        if (firstHighlight is not null)
        {
            var bringTarget = firstHighlight;
            DispatcherQueue.TryEnqueue(() => bringTarget.StartBringIntoView());
        }
        else if (scrollToBottom)
        {
            DispatcherQueue.TryEnqueue(() =>
            {
                EpubViewport.UpdateLayout();
                EpubViewport.ChangeView(0, EpubViewport.ScrollableHeight, null, disableAnimation: true);
            });
        }
        else
        {
            EpubViewport.ChangeView(0, 0, null, disableAnimation: true);
        }
        SyncEpubBookmarksAndNotesUi();
        RefreshCommands();
    }

    private void OnEpubViewportPointerWheelChanged(object sender, PointerRoutedEventArgs e)
    {
        if (_activeDocTool != ActiveDocTool.Epub || _activeEpub is not { Chapters.Count: > 1 } book) return;
        var props = e.GetCurrentPoint(EpubViewport).Properties;
        var delta = props.MouseWheelDelta;
        if (delta == 0) return;

        var shiftDown = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
        if (props.IsHorizontalMouseWheel || shiftDown)
        {
            var dir = props.IsHorizontalMouseWheel ? (delta > 0 ? 1 : -1) : (delta < 0 ? 1 : -1);
            var target = _activeEpubChapterIndex + dir;
            if (target >= 0 && target < book.Chapters.Count && TryConsumeSeamlessTurn(260))
            {
                RenderEpubChapter(target, scrollToBottom: false);
                e.Handled = true;
            }
            return;
        }

        if (delta < 0 && EpubViewport.VerticalOffset >= EpubViewport.ScrollableHeight - 2.0
            && _activeEpubChapterIndex + 1 < book.Chapters.Count && TryConsumeSeamlessTurn(280))
        {
            RenderEpubChapter(_activeEpubChapterIndex + 1, scrollToBottom: false);
            e.Handled = true;
        }
        else if (delta > 0 && EpubViewport.VerticalOffset <= 2.0
            && _activeEpubChapterIndex > 0 && TryConsumeSeamlessTurn(280))
        {
            RenderEpubChapter(_activeEpubChapterIndex - 1, scrollToBottom: true);
            e.Handled = true;
        }
    }

    private void OnEpubViewportKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (_activeDocTool != ActiveDocTool.Epub || _activeEpub is not { Chapters.Count: > 1 } book) return;
        if ((e.Key == VirtualKey.PageDown && EpubViewport.VerticalOffset >= EpubViewport.ScrollableHeight - 2.0) || e.Key == VirtualKey.Right)
        {
            if (_activeEpubChapterIndex + 1 < book.Chapters.Count)
            {
                RenderEpubChapter(_activeEpubChapterIndex + 1, scrollToBottom: false);
                e.Handled = true;
            }
        }
        else if ((e.Key == VirtualKey.PageUp && EpubViewport.VerticalOffset <= 2.0) || e.Key == VirtualKey.Left)
        {
            if (_activeEpubChapterIndex > 0)
            {
                RenderEpubChapter(_activeEpubChapterIndex - 1, scrollToBottom: e.Key == VirtualKey.PageUp);
                e.Handled = true;
            }
        }
    }

    private async Task LoadEpubImageBytesAsync(Image target, byte[] bytes, int generation)
    {
        try
        {
            using var ms = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            using (var writer = new Windows.Storage.Streams.DataWriter(ms.GetOutputStreamAt(0)))
            {
                writer.WriteBytes(bytes);
                await writer.StoreAsync();
                await writer.FlushAsync();
            }
            ms.Seek(0);
            if (generation != _epubRenderGeneration) return;
            var bmp = new BitmapImage();
            await bmp.SetSourceAsync(ms);
            if (generation == _epubRenderGeneration) target.Source = bmp;
        }
        catch { }
    }

    private string EpubBookKey => _activeExtraDocPath ?? _activeEpub?.Title ?? "epub";

    private void SyncEpubBookmarksAndNotesUi()
    {
        if (_activeEpub is not { } book) return;
        var bookKey = EpubBookKey;
        var curKey = $"{bookKey}:{_activeEpubChapterIndex}";
        var bookmarked = _epubBookmarks.ContainsKey(curKey);
        EpubBookmarkIcon.Glyph = bookmarked ? "\uE735" : "\uE734";
        EpubBookmarkLabel.Text = bookmarked ? "Bookmarked" : "Bookmark";
        AutomationProperties.SetName(EpubBookmarkButton, EpubBookmarkLabel.Text);
        EpubNoteBox.Text = _epubNotes.GetValueOrDefault(curKey, "");

        EpubBookmarksList.ItemsSource = _epubBookmarks
            .Where(kv => kv.Key.StartsWith(bookKey + ":", StringComparison.Ordinal))
            .OrderBy(kv => kv.Value)
            .Select(kv =>
            {
                var idx = Math.Clamp(kv.Value, 0, book.Chapters.Count - 1);
                return new EpubJumpRow(idx, $"★ Ch {idx + 1}: {book.Chapters[idx].Title}");
            }).ToArray();

        EpubAllNotesList.ItemsSource = _epubNotes
            .Where(kv => kv.Key.StartsWith(bookKey + ":", StringComparison.Ordinal))
            .Select(kv =>
            {
                var chPart = kv.Key[(bookKey.Length + 1)..];
                _ = int.TryParse(chPart, out var ch);
                var snippet = kv.Value.Replace('\n', ' ');
                if (snippet.Length > 42) snippet = snippet[..42] + "…";
                return new EpubJumpRow(Math.Clamp(ch, 0, book.Chapters.Count - 1), $"Ch {ch + 1}: {snippet}");
            }).ToArray();
    }

    private void ToggleEpubBookmark()
    {
        if (_activeEpub is null) return;
        var key = $"{EpubBookKey}:{_activeEpubChapterIndex}";
        if (!_epubBookmarks.Remove(key))
        {
            _epubBookmarks[key] = _activeEpubChapterIndex;
            SetStatus($"Bookmarked Chapter {_activeEpubChapterIndex + 1}");
        }
        else
        {
            SetStatus($"Removed bookmark for Chapter {_activeEpubChapterIndex + 1}");
        }
        SaveEpubState();
        SyncEpubBookmarksAndNotesUi();
    }

    private void ToggleEpubNotesDrawer()
    {
        _epubNotesDrawerVisible = !_epubNotesDrawerVisible;
        EpubNotesToggleButton.IsChecked = _epubNotesDrawerVisible;
        ApplyEpubNotesDrawerVisibility();
    }

    private void ApplyEpubNotesDrawerVisibility()
    {
        EpubNotesDrawer.Visibility = _epubNotesDrawerVisible ? Visibility.Visible : Visibility.Collapsed;
        EpubNotesDrawerCol.Width = _epubNotesDrawerVisible ? new GridLength(250) : new GridLength(0);
    }

    private void SaveEpubChapterNote()
    {
        if (_activeEpub is null) return;
        var key = $"{EpubBookKey}:{_activeEpubChapterIndex}";
        var txt = EpubNoteBox.Text?.Trim() ?? "";
        if (txt.Length == 0) _epubNotes.Remove(key);
        else _epubNotes[key] = txt;
        SaveEpubState();
        SyncEpubBookmarksAndNotesUi();
        SetStatus($"Saved note for Chapter {_activeEpubChapterIndex + 1}");
    }

    private void DeleteEpubChapterNote()
    {
        if (_activeEpub is null) return;
        var key = $"{EpubBookKey}:{_activeEpubChapterIndex}";
        _epubNotes.Remove(key);
        EpubNoteBox.Text = "";
        SaveEpubState();
        SyncEpubBookmarksAndNotesUi();
        SetStatus($"Deleted note for Chapter {_activeEpubChapterIndex + 1}");
    }

    private void OnEpubBookmarkItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is EpubJumpRow row) RenderEpubChapter(row.ChapterIndex);
    }

    private void OnEpubSavedNoteClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is EpubJumpRow row) RenderEpubChapter(row.ChapterIndex);
    }

    private void OnEpubTocSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_epubAssigningToc || EpubTocCombo.SelectedIndex < 0) return;
        RenderEpubChapter(EpubTocCombo.SelectedIndex);
    }

    private void AdjustEpubFontSize(double delta)
    {
        _epubFontSize = Math.Clamp(_epubFontSize + delta, 12, 26);
        RenderEpubChapter(_activeEpubChapterIndex);
    }

    private void CycleEpubFontFamily()
    {
        _epubFontFamilyIndex = (_epubFontFamilyIndex + 1) % 3;
        EpubFontFamilyButton.Content = _epubFontFamilyIndex switch
        {
            1 => "Sans",
            2 => "Mono",
            _ => "Serif",
        };
        RenderEpubChapter(_activeEpubChapterIndex);
    }

    private void CycleEpubTheme()
    {
        _epubThemeIndex = (_epubThemeIndex + 1) % 4;
        ApplyEpubTheme();
        RenderEpubChapter(_activeEpubChapterIndex);
    }

    private void ApplyEpubTheme()
    {
        EpubThemeButton.Content = _epubThemeIndex switch
        {
            1 => "Theme: Sepia",
            2 => "Theme: Paper",
            3 => "Theme: Midnight",
            _ => "Theme: Obsidian",
        };
        EpubViewport.Background = _epubThemeIndex switch
        {
            1 => new SolidColorBrush(Color.FromArgb(255, 244, 236, 216)),
            2 => new SolidColorBrush(Color.FromArgb(255, 255, 255, 255)),
            3 => new SolidColorBrush(Color.FromArgb(255, 8, 12, 22)),
            _ => null,
        };
    }

    private void OnEpubSearchKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key != VirtualKey.Enter || _activeEpub is not { Chapters.Count: > 0 } book) return;
        var q = EpubSearchBox.Text.Trim();
        if (q.Length == 0) { _epubHighlightQuery = ""; RenderEpubChapter(_activeEpubChapterIndex); return; }
        _epubHighlightQuery = q;
        for (var offset = 0; offset < book.Chapters.Count; offset++)
        {
            var idx = (_activeEpubChapterIndex + offset) % book.Chapters.Count;
            if (book.Chapters[idx].Blocks.Any(b => b.Text.Contains(q, StringComparison.OrdinalIgnoreCase)))
            {
                RenderEpubChapter(idx);
                SetStatus($"Found “{q}” in Chapter {idx + 1}");
                args.Handled = true;
                return;
            }
        }
        SetStatus($"No matches for “{q}” in book.");
        args.Handled = true;
    }

    private sealed class EpubStateDto
    {
        public Dictionary<string, int> Bookmarks { get; set; } = [];
        public Dictionary<string, string> Notes { get; set; } = [];
        public Dictionary<string, int> LastChapter { get; set; } = [];
    }

    private void LoadEpubState()
    {
        if (string.IsNullOrEmpty(_profilePath)) return;
        try
        {
            if (!File.Exists(EpubStateFilePath)) return;
            var dto = JsonSerializer.Deserialize<EpubStateDto>(File.ReadAllText(EpubStateFilePath));
            if (dto is null) return;
            _epubBookmarks = new Dictionary<string, int>(dto.Bookmarks, StringComparer.Ordinal);
            _epubNotes = new Dictionary<string, string>(dto.Notes, StringComparer.Ordinal);
            _epubLastChapter = new Dictionary<string, int>(dto.LastChapter, StringComparer.Ordinal);
        }
        catch { }
    }

    private void SaveEpubState()
    {
        if (string.IsNullOrEmpty(_profilePath)) return;
        try
        {
            Directory.CreateDirectory(_profilePath);
            var dto = new EpubStateDto { Bookmarks = _epubBookmarks, Notes = _epubNotes, LastChapter = _epubLastChapter };
            File.WriteAllText(EpubStateFilePath, JsonSerializer.Serialize(dto));
        }
        catch { }
    }

    // ==================== Upgraded Text & Markdown Studio (Full Edit/Split/Preview/Undo/Save) ====================

    private async Task NewTextNoteDocumentAsync(bool empty = false)
    {
        if (!await ConfirmDiscardOrSaveActiveDocumentAsync("creating a new note")) return;
        var nextTitle = _activeDocTool == ActiveDocTool.Text &&
                        ReaderTitle.Text.StartsWith("Note", StringComparison.OrdinalIgnoreCase)
            ? $"Note {_textUntitledSeq = Math.Max(2, _textUntitledSeq + 1)}.md"
            : (_textUntitledSeq = 1) == 1 ? "Note.md" : "Note.md";
        const string template = "# Quick Note\n\nWrite Markdown notes, code snippets, or research tasks cleanly with live preview and Undo/Redo.\n\n- [x] Full local file CRUD\n- [ ] Add your ideas here\n";
        var content = empty ? "" : template;
        var label = empty ? "Blank Jot note" : "New Jot note";
        DisplayTextDocument(path: null, title: nextTitle, content: content);
        SetTextDocLayout("Split");
        ShowMakawToast($"{label} ({nextTitle})");
        SetStatus($"{label} created ({nextTitle})");
    }

    private void DisplayTextDocument(string? path, string title, string content, string mhtmlTitle = "", string mhtmlLocation = "")
    {
        UnloadCurrentDocumentResources(ActiveDocTool.Text);
        HideAllDocumentViewports();
        _activeDocTool = ActiveDocTool.Text;
        _textDocPath = path;
        _activeExtraDocPath = path ?? "makaw-new://note.md";
        _textDocSaved = content;
        _textDocMhtmlTitle = mhtmlTitle;
        _textDocMhtmlLocation = mhtmlLocation;
        _textUndo.Clear();
        _textUndoSnapshot = content;
        _showingDocsLibrary = false;

        TextDocBar.Visibility = Visibility.Visible;
        TextDocViewport.Visibility = Visibility.Visible;
        DocxMode.Visibility = Visibility.Visible;

        var ext = Path.GetExtension(path ?? title).ToLowerInvariant();
        TextRunXsltButton.Visibility = ext is ".xml" or ".xsl" or ".xslt" ? Visibility.Visible : Visibility.Collapsed;
        DocxMode.Text = ext is ".xml" or ".xsl" or ".xslt"
            ? "XML / XSLT Studio · Live XslCompiledTransform Runner, Preview, Undo/Redo & PDF Export"
            : "Jot Technical Markup Studio · 29 Formats, Edit / Split Preview, Undo/Redo, Find & Replace & PDF Export";

        _textDocAssigning = true;
        TextDocEditor.Text = content;
        TextDocEditor.FontSize = _textDocFontSize;
        _textDocAssigning = false;

        ReaderTitle.Text = title;
        var isRichMarkup = ext is ".md" or ".markdown" or ".rst" or ".adoc" or ".asciidoc" or ".org" or
            ".wiki" or ".mediawiki" or ".textile" or ".pod" or ".man" or ".roff" or ".troff" or ".groff" or
            ".docbook" or ".dita" or ".sgml" or ".html" or ".htm" or ".xhtml" or ".mhtml" or ".mht";
        SetTextDocLayout(isRichMarkup ? "Split" : "Edit");
        UpdateTextDocStatsAndPreview();

        ShowWorkspace(true);
        UpdateDocumentsViewMode();
        Title = $"{_shellTitle} — {title}";
        TitleBarContext.Text = "";
    }

    private void FormatTextDocSelection(string before, string after, string sample, bool linePrefix)
    {
        if (_activeDocTool != ActiveDocTool.Text) return;
        var text = TextDocEditor.Text ?? "";
        var start = Math.Clamp(TextDocEditor.SelectionStart, 0, text.Length);
        var len = Math.Clamp(TextDocEditor.SelectionLength, 0, text.Length - start);
        if (linePrefix)
        {
            var lineStart = text.LastIndexOf('\n', Math.Max(0, start - 1));
            lineStart = lineStart < 0 ? 0 : lineStart + 1;
            var body = len > 0 ? text.Substring(start, len) : sample;
            if (len == 0 && lineStart == start)
            {
                TextDocEditor.Text = text.Insert(lineStart, before);
                TextDocEditor.SelectionStart = Math.Min(TextDocEditor.Text.Length, lineStart + before.Length);
            }
            else
            {
                TextDocEditor.Text = string.Concat(text.AsSpan(0, lineStart), before, text.AsSpan(lineStart));
                TextDocEditor.SelectionStart = Math.Min(TextDocEditor.Text.Length, start + before.Length);
            }
            TextDocEditor.Focus(FocusState.Programmatic);
            return;
        }
        var selected = len > 0 ? text.Substring(start, len) : sample;
        var insertion = before + selected + after;
        TextDocEditor.Text = string.Concat(text.AsSpan(0, start), insertion, text.AsSpan(start + len));
        TextDocEditor.SelectionStart = start + before.Length;
        TextDocEditor.SelectionLength = selected.Length;
        TextDocEditor.Focus(FocusState.Programmatic);
    }

    private void SetTextDocLayout(string mode)
    {
        _textDocLayout = mode;
        TextModeEditButton.IsChecked = mode == "Edit";
        TextModeSplitButton.IsChecked = mode == "Split";
        TextModePreviewButton.IsChecked = mode == "Preview";

        TextDocEditor.Visibility = mode == "Preview" ? Visibility.Collapsed : Visibility.Visible;
        TextDocPreviewScroller.Visibility = mode == "Edit" ? Visibility.Collapsed : Visibility.Visible;
        TextEditorCol.Width = mode == "Preview" ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
        TextPreviewCol.Width = mode == "Edit" ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
        if (mode != "Edit") UpdateTextDocStatsAndPreview();
    }

    private void OnTextDocEditorChanged(object sender, TextChangedEventArgs args)
    {
        if (_textDocAssigning || _activeDocTool != ActiveDocTool.Text) return;
        var cur = TextDocEditor.Text ?? "";
        if (cur != _textUndoSnapshot)
        {
            _textUndo.Push(_textUndoSnapshot);
            _textUndoSnapshot = cur;
        }
        UpdateTextDocStatsAndPreview();
        RefreshCommands();
    }

    private void UndoTextDoc()
    {
        var cur = TextDocEditor.Text ?? "";
        if (!_textUndo.Undo(cur, out var prev)) return;
        _textDocAssigning = true;
        TextDocEditor.Text = prev;
        _textDocAssigning = false;
        _textUndoSnapshot = prev;
        UpdateTextDocStatsAndPreview();
        RefreshCommands();
        SetStatus("Undid text edit");
    }

    private void RedoTextDoc()
    {
        var cur = TextDocEditor.Text ?? "";
        if (!_textUndo.Redo(cur, out var next)) return;
        _textDocAssigning = true;
        TextDocEditor.Text = next;
        _textDocAssigning = false;
        _textUndoSnapshot = next;
        UpdateTextDocStatsAndPreview();
        RefreshCommands();
        SetStatus("Redid text edit");
    }

    private void ToggleTextDocWrap()
    {
        _textDocWrap = !_textDocWrap;
        TextWrapButton.IsChecked = _textDocWrap;
        TextDocEditor.TextWrapping = _textDocWrap ? TextWrapping.Wrap : TextWrapping.NoWrap;
    }

    private void AdjustTextDocZoom(double delta)
    {
        _textDocFontSize = Math.Clamp(_textDocFontSize + delta, 10, 24);
        TextDocEditor.FontSize = _textDocFontSize;
        UpdateTextDocStatsAndPreview();
    }

    private static (int Lines, int Words) CountLinesAndWords(string text)
    {
        if (string.IsNullOrEmpty(text)) return (1, 0);
        var lines = 1;
        var words = 0;
        var inWord = false;
        for (var i = 0; i < text.Length; i++)
        {
            var ch = text[i];
            if (ch == '\r')
            {
                lines++;
                if (i + 1 < text.Length && text[i + 1] == '\n') i++;
                inWord = false;
            }
            else if (ch == '\n')
            {
                lines++;
                inWord = false;
            }
            else if (char.IsWhiteSpace(ch))
            {
                inWord = false;
            }
            else if (!inWord)
            {
                inWord = true;
                words++;
            }
        }
        return (lines, words);
    }

    private void UpdateTextDocStatsAndPreview()
    {
        var content = TextDocEditor.Text ?? "";
        var (lines, words) = CountLinesAndWords(content);
        var dirty = NormalizeCr(content) != NormalizeCr(_textDocSaved);
        TextDocStatsLabel.Text = $"{lines:N0} lines · {words:N0} words · {(dirty ? "● Unsaved" : "Saved")}";
        PageStatus.Text = dirty ? $"{lines:N0} lines · ● Unsaved" : $"{lines:N0} lines · {words:N0} words";

        if (_textDocLayout == "Edit") return;
        TextDocPreviewPanel.Children.Clear();
        var accentBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawAccentBrush"];
        var cardBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"];
        var secondaryBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"];

        const int maxPreviewChars = 24_000;
        const int maxPreviewBlocks = 400;
        var truncated = content.Length > maxPreviewChars;
        var previewSource = truncated ? content[..maxPreviewChars] : content;
        var previewExt = Path.GetExtension(_textDocPath ?? "").TrimStart('.').ToLowerInvariant();
        if (string.IsNullOrEmpty(previewExt)) previewExt = "md";
        var blocks = TechnicalMarkupService.BuildPreviewBlocks(previewExt, previewSource);
        var count = 0;

        foreach (var b in blocks)
        {
            if (count >= maxPreviewBlocks) { truncated = true; break; }
            if (DocxWriter.TryParseMarkdownImage(b.Text, out var imgAlt, out var imgSrc) && !string.IsNullOrEmpty(_textDocPath))
            {
                var candidate = Path.Combine(Path.GetDirectoryName(_textDocPath) ?? "", imgSrc);
                if (File.Exists(candidate))
                {
                    var stack = new StackPanel { Spacing = 4 };
                    stack.Children.Add(new Image { MaxHeight = 320, MaxWidth = 640, Stretch = Stretch.Uniform, Source = new BitmapImage(new Uri(candidate)) });
                    if (!string.IsNullOrWhiteSpace(imgAlt)) stack.Children.Add(new TextBlock { Text = imgAlt, FontSize = 12, Foreground = secondaryBrush, HorizontalAlignment = HorizontalAlignment.Center });
                    TextDocPreviewPanel.Children.Add(new Border { Background = cardBrush, CornerRadius = new CornerRadius(6), Padding = new Thickness(8), Child = stack });
                    count++;
                    continue;
                }
            }
            TextDocPreviewPanel.Children.Add(b.Kind switch
            {
                PdfExportBlockKind.Heading1 => new TextBlock { Text = b.Text, FontSize = 22, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 6, 0, 2) },
                PdfExportBlockKind.Heading2 => new TextBlock { Text = b.Text, FontSize = 17, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 1) },
                PdfExportBlockKind.Heading3 => new TextBlock { Text = b.Text, FontSize = 15, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap },
                PdfExportBlockKind.Callout => new Border { Background = cardBrush, BorderBrush = accentBrush, BorderThickness = new Thickness(3, 0, 0, 0), CornerRadius = new CornerRadius(4), Padding = new Thickness(10, 6, 10, 6), Child = new TextBlock { Text = b.Text, TextWrapping = TextWrapping.Wrap } },
                PdfExportBlockKind.ListItem => new TextBlock { Text = (b.Text.StartsWith('☑') || b.Text.StartsWith('☐')) ? b.Text : $"•  {b.Text}", TextWrapping = TextWrapping.Wrap, Margin = new Thickness(12, 0, 0, 0) },
                _ => new TextBlock { Text = b.Text, FontSize = _textDocFontSize + 0.5, LineHeight = 22, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true },
            });
            count++;
        }

        if (truncated)
        {
            TextDocPreviewPanel.Children.Add(new TextBlock
            {
                Text = $"Preview showing first {count} blocks (24 KB) for instant responsiveness — full {lines:N0}-line document remains editable.",
                FontSize = 12,
                Foreground = secondaryBrush,
                TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(0, 8, 0, 0),
            });
        }
    }

    private async Task SaveTextDocumentAsync(bool saveAs)
    {
        if (_activeDocTool != ActiveDocTool.Text) return;
        var target = _textDocPath;
        if (saveAs || string.IsNullOrEmpty(target))
        {
            var baseName = string.IsNullOrEmpty(target) ? "Note" : Path.GetFileNameWithoutExtension(target);
            var curExt = string.IsNullOrEmpty(target) ? ".md" : Path.GetExtension(target);
            if (string.IsNullOrEmpty(curExt)) curExt = ".md";
            var choices = new List<(string Label, string Ext)>
            {
                ("Markdown (.md)", ".md"),
                ("reStructuredText (.rst)", ".rst"),
                ("AsciiDoc (.adoc)", ".adoc"),
                ("HTML (.html)", ".html"),
                ("PDF Document (.pdf)", ".pdf"),
                ("MHTML Web Archive (.mht)", ".mht"),
                ("XML (.xml)", ".xml"),
                ("Plain Text (.txt)", ".txt"),
            };
            if (!choices.Any(c => string.Equals(c.Ext, curExt, StringComparison.OrdinalIgnoreCase)))
                choices.Insert(0, ($"Current Format ({curExt})", curExt));

            target = await DocumentPicker.PickSaveFileWithChoicesAsync(
                AppWindow.Id,
                baseName,
                choices,
                _lifetime.Token);
            if (string.IsNullOrEmpty(target)) return;
        }

        var content = TextDocEditor.Text ?? "";
        var outExt = Path.GetExtension(target).ToLowerInvariant();
        if (outExt == ".pdf")
        {
            await ExportTextDocPdfToPathAsync(target);
            ShowMakawToast($"Exported PDF: {Path.GetFileName(target)}");
            SetStatus($"Exported PDF: {Path.GetFileName(target)}");
            return;
        }
        var mhtmlTitle = string.IsNullOrWhiteSpace(_textDocMhtmlTitle) ? Path.GetFileNameWithoutExtension(target) : _textDocMhtmlTitle;
        var mhtmlLocation = _textDocMhtmlLocation;
        var payload = outExt is ".mht" or ".mhtml"
            ? TechnicalMarkupService.PackMhtml(mhtmlTitle, content, mhtmlLocation)
            : content;

        await Task.Run(() =>
        {
            if (FileExclusionFilter.ShouldExclude(target))
                throw new ReaderException("Destination path is excluded by Makaw privacy rules.");
            var dir = Path.GetDirectoryName(target) ?? ".";
            Directory.CreateDirectory(dir);
            var tmp = Path.Combine(dir, $".makaw-tmp-{Guid.NewGuid():N}");
            File.WriteAllText(tmp, payload, new UTF8Encoding(false));
            File.Move(tmp, target, overwrite: true);
        });
        _textDocPath = target;
        _activeExtraDocPath = target;
        _textDocSaved = content;
        var name = Path.GetFileName(target);
        ReaderTitle.Text = name;
        Title = $"{_shellTitle} — {name}";
        TextRunXsltButton.Visibility = outExt is ".xml" or ".xsl" or ".xslt" ? Visibility.Visible : Visibility.Collapsed;
        UpdateTextDocStatsAndPreview();
        SetStatus($"Saved {name}");
    }

    private async Task ExportTextDocMhtmlAsync()
    {
        if (_activeDocTool != ActiveDocTool.Text) return;
        var baseName = string.IsNullOrEmpty(_textDocPath) ? "Snapshot" : Path.GetFileNameWithoutExtension(_textDocPath);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "MHTML Web Archive (.mht)", ".mht", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;
        var content = TextDocEditor.Text ?? "";
        var payload = TechnicalMarkupService.PackMhtml(baseName, content, _textDocMhtmlLocation);
        await Task.Run(() => File.WriteAllText(target, payload, new UTF8Encoding(false)));
        SetStatus($"Exported MHTML: {Path.GetFileName(target)}");
    }

    private async Task ShowXsltTransformDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var curPath = _textDocPath ?? "";
            var curExt = Path.GetExtension(curPath).ToLowerInvariant();
            var activeIsStylesheet = curExt is ".xsl" or ".xslt";
            var initialOther = "";
            if (!string.IsNullOrEmpty(curPath) && Path.GetDirectoryName(curPath) is { } dir && Directory.Exists(dir))
            {
                var candidates = activeIsStylesheet
                    ? Directory.EnumerateFiles(dir, "*.xml").FirstOrDefault()
                    : Directory.EnumerateFiles(dir, "*.xsl*").FirstOrDefault(f => Path.GetExtension(f).ToLowerInvariant() is ".xsl" or ".xslt");
                initialOther = candidates ?? "";
            }

            var pathBox = new TextBox
            {
                Header = activeIsStylesheet ? "Source XML File Path" : "XSLT Stylesheet Path (.xsl / .xslt)",
                Text = initialOther,
                PlaceholderText = activeIsStylesheet ? @"D:\path\to\data.xml" : @"D:\path\to\style.xslt",
            };
            AutomationProperties.SetAutomationId(pathBox, "XsltOtherPathBox");

            var outputBox = new TextBox
            {
                Header = "Transformed Output",
                AcceptsReturn = true,
                IsReadOnly = true,
                MinHeight = 200,
                MaxHeight = 320,
                TextWrapping = TextWrapping.Wrap,
                FontFamily = new FontFamily("Cascadia Code, Consolas"),
                FontSize = 12,
            };
            AutomationProperties.SetAutomationId(outputBox, "XsltOutputBox");

            var status = new TextBlock { FontSize = 12, TextWrapping = TextWrapping.Wrap };
            var runBtn = new Button { Content = "Run Transform", Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"] };
            AutomationProperties.SetAutomationId(runBtn, "XsltRunButton");

            string? lastResult = null;
            runBtn.Click += async (_, _) =>
            {
                try
                {
                    var other = pathBox.Text.Trim().Trim('"');
                    if (string.IsNullOrEmpty(other) || !File.Exists(other) || FileExclusionFilter.ShouldExclude(other))
                    {
                        status.Text = "Enter an existing, non-excluded file path.";
                        return;
                    }
                    var otherText = await File.ReadAllTextAsync(other);
                    var activeText = TextDocEditor.Text ?? "";
                    var xmlText = activeIsStylesheet ? otherText : activeText;
                    var xslText = activeIsStylesheet ? activeText : otherText;
                    lastResult = await Task.Run(() => TechnicalMarkupService.ApplyXsltTransform(xmlText, xslText));
                    outputBox.Text = lastResult;
                    status.Text = $"Transformed cleanly ({lastResult.Length:N0} chars). Click Open in Jot or Close.";
                }
                catch (Exception ex)
                {
                    status.Text = ex.Message;
                }
            };

            var panel = new StackPanel
            {
                Spacing = 10,
                MinWidth = 520,
                Children = { pathBox, runBtn, outputBox, status },
            };

            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Live XSLT Transform (XslCompiledTransform)",
                Content = panel,
                PrimaryButtonText = "Open Output in Jot",
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dlg, "XsltTransformDialog");

            var res = await dlg.ShowAsync();
            if (res == ContentDialogResult.Primary && !string.IsNullOrEmpty(lastResult))
            {
                var outPath = Path.ChangeExtension(string.IsNullOrEmpty(curPath) ? Path.Combine(Path.GetTempPath(), "transformed.html") : curPath, ".transformed.html");
                DisplayTextDocument(path: null, title: Path.GetFileName(outPath), content: lastResult);
                SetStatus("Loaded XSLT output into Jot");
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally { _modalDialogOpen = false; RefreshCommands(); }
    }

    private async Task ExportTextDocPdfAsync()
    {
        if (_activeDocTool != ActiveDocTool.Text) return;
        var baseName = string.IsNullOrEmpty(_textDocPath) ? "Note" : Path.GetFileNameWithoutExtension(_textDocPath);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "PDF Document (.pdf)", ".pdf", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        await ExportTextDocPdfToPathAsync(target);
        SetStatus($"Exported PDF: {Path.GetFileName(target)}");
    }

    private async Task ExportTextDocPdfToPathAsync(string target)
    {
        var baseName = Path.GetFileNameWithoutExtension(target);
        var ext = Path.GetExtension(_textDocPath ?? "").TrimStart('.').ToLowerInvariant();
        if (string.IsNullOrEmpty(ext)) ext = "md";
        var blocks = TechnicalMarkupService.BuildPreviewBlocks(ext, TextDocEditor.Text ?? "");
        await Task.Run(() => SimplePdfExporter.ExportDocumentPdf(target, baseName, blocks));
    }

    // ==================== Upgraded PDF Studio: Continuous Scroll, Thumbs Rail & Notes CRUD ====================

    private void TogglePdfContinuousMode()
    {
        if (!HasPdf || _reader.Current is not { } current) return;
        _pdfContinuousMode = !_pdfContinuousMode;
        _pdfPreferContinuous = _pdfContinuousMode;
        PdfContinuousToggleButton.IsChecked = _pdfContinuousMode;

        if (!_pdfContinuousMode)
        {
            PdfContinuousPanel.Visibility = Visibility.Collapsed;
            PdfImage.Visibility = Visibility.Visible;
            var targetPage = Math.Clamp(_pdfContinuousCurrentPage, 1, current.PageCount);
            if (targetPage != current.Page)
            {
                TurnTo(targetPage);
            }
            else
            {
                StartWork(async token =>
                {
                    using var stream = await _reader.RenderPageAsync(current.Page, RasterWidth(), token);
                    var bmp = new BitmapImage();
                    await bmp.SetSourceAsync(stream);
                    PdfImage.Source = bmp;
                    AutomationProperties.SetName(PdfViewportContent, current.PageLabel);
                    AutomationProperties.SetName(PdfImage, current.PageLabel);
                    PageStatus.Text = current.PageLabel;
                    PdfJumpPageInput.Text = current.Page.ToString();
                    FitImageWidth();
                    PageViewport.ChangeView(0, 0, null, disableAnimation: true);
                    RefreshCommands();
                });
            }
            return;
        }

        PdfImage.Visibility = Visibility.Collapsed;
        PdfContinuousPanel.Visibility = Visibility.Visible;
        _pdfContinuousCurrentPage = current.Page;
        BuildPdfContinuousPages(current.PageCount, current.Page);
        _ = EnsureVisibleContinuousPagesAsync(explicitCenterPage: current.Page);
        RefreshCommands();
        SetStatus($"PDF Continuous Scroll enabled ({current.PageCount} pages)");
    }

    private void BuildPdfContinuousPages(int pageCount, int currentPage)
    {
        PdfContinuousPanel.Children.Clear();
        _pdfContinuousImages.Clear();
        _pdfContinuousCards.Clear();
        _pdfRenderedPages.Clear();
        _pdfContinuousRenderGen++;

        var maxPages = Math.Min(pageCount, 2000);
        var borderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"];
        var cardBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCodeSurfaceBrush"];
        var pageWidth = Math.Max(480, PageViewport.ActualWidth > 40 ? Math.Min(PageViewport.ActualWidth - 48, 1100) : 760);
        var placeholderHeight = Math.Round(pageWidth * 1.294);

        for (var p = 1; p <= maxPages; p++)
        {
            var img = new Image
            {
                Width = pageWidth,
                Height = placeholderHeight,
                Stretch = Stretch.Uniform,
                RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5),
                RenderTransform = new RotateTransform { Angle = _pdfRotationAngle },
            };
            AutomationProperties.SetName(img, $"PDF page {p}");
            _pdfContinuousImages[p] = img;

            var card = new Border
            {
                Tag = p,
                Background = cardBrush,
                BorderBrush = borderBrush,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(4),
                Child = new StackPanel
                {
                    Spacing = 4,
                    Children =
                    {
                        img,
                        new TextBlock
                        {
                            Text = $"Page {p} of {pageCount}",
                            FontSize = 11.5,
                            HorizontalAlignment = HorizontalAlignment.Center,
                            Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
                        },
                    },
                },
            };
            _pdfContinuousCards[p] = card;
            PdfContinuousPanel.Children.Add(card);
        }

        ScrollContinuousToPage(currentPage);
    }

    private void ScrollContinuousToPage(int page)
    {
        if (!HasPdf || _reader.Current is not { } current || !_pdfContinuousCards.TryGetValue(Math.Clamp(page, 1, current.PageCount), out _)) return;
        var clamped = Math.Clamp(page, 1, current.PageCount);
        _pdfContinuousCurrentPage = clamped;
        PageStatus.Text = $"Page {clamped} of {current.PageCount} (Scroll)";
        PdfJumpPageInput.Text = clamped.ToString();

        void ApplyScroll()
        {
            if (!_pdfContinuousMode || !_pdfContinuousCards.TryGetValue(clamped, out var targetCard)) return;
            PdfContinuousPanel.UpdateLayout();
            double targetY;
            try
            {
                var pt = targetCard.TransformToVisual(PdfContinuousPanel).TransformPoint(new Windows.Foundation.Point(0, 0));
                targetY = Math.Max(0, pt.Y);
            }
            catch
            {
                targetY = Math.Max(0, (clamped - 1) * (targetCard.ActualHeight > 20 ? targetCard.ActualHeight + 12 : 980.0));
            }
            PageViewport.ChangeView(null, targetY, null, disableAnimation: true);
            PageStatus.Text = $"Page {clamped} of {current.PageCount} (Scroll)";
            PdfJumpPageInput.Text = clamped.ToString();
            _ = EnsureVisibleContinuousPagesAsync(explicitCenterPage: clamped);
        }

        ApplyScroll();
        DispatcherQueue.TryEnqueue(ApplyScroll);
        RefreshCommands();
    }

    private void OnPdfViewportViewChanged(object? sender, ScrollViewerViewChangedEventArgs args)
    {
        if (_pdfContinuousMode && HasPdf)
        {
            _ = EnsureVisibleContinuousPagesAsync();
        }
    }

    private void OnPdfViewportPointerWheelChanged(object sender, PointerRoutedEventArgs e)
    {
        if (!HasPdf || _reader.Current is not { } current) return;
        var ctrlDown = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down);
        if (ctrlDown) return;

        var props = e.GetCurrentPoint(PageViewport).Properties;
        var delta = props.MouseWheelDelta;
        if (delta == 0) return;

        var shiftDown = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
        if ((props.IsHorizontalMouseWheel || shiftDown) && PageViewport.ScrollableWidth <= 1.0)
        {
            var dir = props.IsHorizontalMouseWheel ? (delta > 0 ? 1 : -1) : (delta < 0 ? 1 : -1);
            var curPage = _pdfContinuousMode ? _pdfContinuousCurrentPage : current.Page;
            var target = curPage + dir;
            if (target >= 1 && target <= current.PageCount && TryConsumeSeamlessTurn(220))
            {
                if (_pdfContinuousMode) ScrollContinuousToPage(target);
                else TurnTo(target);
                e.Handled = true;
            }
            return;
        }

        if (!_pdfContinuousMode)
        {
            if (delta < 0 && PageViewport.VerticalOffset >= PageViewport.ScrollableHeight - 2.0
                && current.Page < current.PageCount && TryConsumeSeamlessTurn(240))
            {
                TurnTo(current.Page + 1);
                e.Handled = true;
            }
            else if (delta > 0 && PageViewport.VerticalOffset <= 2.0
                && current.Page > 1 && TryConsumeSeamlessTurn(240))
            {
                TurnTo(current.Page - 1);
                e.Handled = true;
            }
        }
    }

    private void OnDocxViewportPointerWheelChanged(object sender, PointerRoutedEventArgs e)
    {
        if (!HasReader || _reader.Current is not { Source.IsDocx: true } current) return;
        var props = e.GetCurrentPoint(DocxViewport).Properties;
        var delta = props.MouseWheelDelta;
        if (delta == 0) return;

        var shiftDown = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
        if (props.IsHorizontalMouseWheel || shiftDown)
        {
            var dir = props.IsHorizontalMouseWheel ? (delta > 0 ? 1 : -1) : (delta < 0 ? 1 : -1);
            var target = current.Page + dir;
            if (target >= 1 && target <= current.PageCount && TryConsumeSeamlessTurn(240))
            {
                TurnTo(target);
                e.Handled = true;
            }
            return;
        }

        if (delta < 0 && DocxViewport.VerticalOffset >= DocxViewport.ScrollableHeight - 2.0
            && current.Page < current.PageCount && TryConsumeSeamlessTurn(260))
        {
            TurnTo(current.Page + 1);
            e.Handled = true;
        }
        else if (delta > 0 && DocxViewport.VerticalOffset <= 2.0
            && current.Page > 1 && TryConsumeSeamlessTurn(260))
        {
            TurnTo(current.Page - 1);
            e.Handled = true;
        }
    }

    private int FindContinuousPageAtOffset(double targetY, int count)
    {
        if (count <= 1) return 1;
        if (_pdfContinuousCards.TryGetValue(1, out var firstCard) && firstCard.ActualHeight > 20)
        {
            var lo = 1;
            var hi = count;
            var best = 1;
            while (lo <= hi)
            {
                var mid = lo + (hi - lo) / 2;
                if (!_pdfContinuousCards.TryGetValue(mid, out var card)) break;
                try
                {
                    var top = card.TransformToVisual(PdfContinuousPanel).TransformPoint(new Windows.Foundation.Point(0, 0)).Y;
                    var bottom = top + Math.Max(1, card.ActualHeight);
                    if (bottom <= targetY + 12)
                    {
                        lo = mid + 1;
                    }
                    else if (top > targetY + 12)
                    {
                        best = mid;
                        hi = mid - 1;
                    }
                    else
                    {
                        return mid;
                    }
                }
                catch { break; }
            }
            return Math.Clamp(best, 1, count);
        }
        return Math.Clamp((int)Math.Floor(targetY / 980.0) + 1, 1, count);
    }

    private async Task EnsureVisibleContinuousPagesAsync(int? explicitCenterPage = null)
    {
        if (!_pdfContinuousMode || !HasPdf || _reader.Current is not { } current) return;
        var gen = _pdfContinuousRenderGen;
        var count = _pdfContinuousImages.Count;
        if (count == 0) return;

        var vpHeight = PageViewport.ViewportHeight > 10 ? PageViewport.ViewportHeight : 650;
        var scrollY = PageViewport.VerticalOffset;
        int firstVisible;
        int lastVisible;
        if (explicitCenterPage is { } center)
        {
            firstVisible = Math.Clamp(center, 1, count);
            lastVisible = Math.Clamp(center + 1, 1, count);
        }
        else
        {
            firstVisible = FindContinuousPageAtOffset(scrollY, count);
            lastVisible = Math.Max(firstVisible, FindContinuousPageAtOffset(scrollY + vpHeight, count));
        }

        // Evict distant rendered bitmaps (> 12 pages away) so 500+ page books use flat RAM
        foreach (var renderedPage in _pdfRenderedPages.ToArray())
        {
            if (renderedPage < firstVisible - 12 || renderedPage > lastVisible + 12)
            {
                if (_pdfContinuousImages.TryGetValue(renderedPage, out var farImg)) farImg.Source = null;
                _pdfRenderedPages.Remove(renderedPage);
            }
        }

        var width = RasterWidth();
        for (var p = Math.Max(1, firstVisible - 1); p <= Math.Min(count, lastVisible + 2); p++)
        {
            if (_pdfRenderedPages.Contains(p) || !_pdfContinuousImages.TryGetValue(p, out var img)) continue;
            _pdfRenderedPages.Add(p);
            try
            {
                using var stream = await _reader.RenderPageAsync(p, width, _lifetime.Token);
                if (gen != _pdfContinuousRenderGen || !_pdfContinuousMode || _closing) return;
                var bmp = new BitmapImage();
                await bmp.SetSourceAsync(stream);
                if (gen != _pdfContinuousRenderGen || !_pdfContinuousMode || _closing) return;
                if (bmp.PixelWidth > 0 && bmp.PixelHeight > 0 && img.Width > 0)
                {
                    img.Height = Math.Round(img.Width * bmp.PixelHeight / bmp.PixelWidth);
                }
                img.Source = bmp;
            }
            catch { }
        }

        if (gen == _pdfContinuousRenderGen && _pdfContinuousMode && firstVisible >= 1 && firstVisible <= current.PageCount)
        {
            var pageChanged = _pdfContinuousCurrentPage != firstVisible;
            _pdfContinuousCurrentPage = firstVisible;
            PageStatus.Text = $"Page {firstVisible} of {current.PageCount} (Scroll)";
            if (PdfJumpPageInput.FocusState == FocusState.Unfocused)
            {
                PdfJumpPageInput.Text = firstVisible.ToString();
            }
            if (pageChanged) RefreshCommands();
        }
    }

    private void TogglePdfThumbsRail()
    {
        if (!HasPdf) return;
        _pdfThumbsVisible = !_pdfThumbsVisible;
        PdfThumbsToggleButton.IsChecked = _pdfThumbsVisible;
        ApplyPdfThumbsVisibility();
        if (_pdfThumbsVisible) RefreshPdfThumbsList();
    }

    private void ApplyPdfThumbsVisibility()
    {
        PdfThumbsBorder.Visibility = _pdfThumbsVisible ? Visibility.Visible : Visibility.Collapsed;
        PdfThumbsCol.Width = _pdfThumbsVisible ? new GridLength(168) : new GridLength(0);
    }

    private void RefreshPdfThumbsList()
    {
        if (!HasPdf || _reader.Current is not { } cur) return;
        var rows = new List<PdfPageThumbRow>(Math.Min(cur.PageCount, 2000));
        var bookmarks = new HashSet<int>(_reader.Bookmarks);
        for (var p = 1; p <= Math.Min(cur.PageCount, 2000); p++)
        {
            var noteKey = $"{cur.Source.Id}:{p}";
            var badges = "";
            if (bookmarks.Contains(p)) badges += "★ ";
            if (_pdfPageNotes.ContainsKey(noteKey)) badges += "✎";
            rows.Add(new PdfPageThumbRow(p, $"Page {p}", badges.Trim()));
        }
        PdfThumbnailList.ItemsSource = rows;
        PdfThumbnailList.SelectedIndex = Math.Clamp(cur.Page - 1, 0, Math.Max(0, rows.Count - 1));
    }

    private void OnPdfThumbSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        if (!HasPdf || PdfThumbnailList.SelectedItem is not PdfPageThumbRow row) return;
        if (_pdfContinuousMode) ScrollContinuousToPage(row.Page);
        else if (_reader.Current is { } cur && cur.Page != row.Page) TurnTo(row.Page);
    }

    private void OnPdfJumpKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key != VirtualKey.Enter || !HasPdf || _reader.Current is not { } current) return;
        if (int.TryParse(PdfJumpPageInput.Text.Trim(), out var targetPage))
        {
            var clamped = Math.Clamp(targetPage, 1, current.PageCount);
            PdfJumpPageInput.Text = clamped.ToString();
            if (_pdfContinuousMode && clamped <= _pdfContinuousImages.Count)
                ScrollContinuousToPage(clamped);
            else
                TurnTo(clamped);
        }
        args.Handled = true;
    }

    private void RotatePdfPage()
    {
        _pdfRotationAngle = (_pdfRotationAngle + 90) % 360;
        PdfRotateTransform.Angle = _pdfRotationAngle;
        foreach (var img in _pdfContinuousImages.Values)
        {
            img.RenderTransform = new RotateTransform { Angle = _pdfRotationAngle };
        }
        SetStatus($"PDF page rotated to {_pdfRotationAngle:0}°");
    }

    private async Task CopyPdfPageTextAsync()
    {
        if (!HasPdf) return;
        var text = await _reader.ReadPageTextAsync(_lifetime.Token);
        var pkg = new DataPackage();
        pkg.SetText(string.IsNullOrWhiteSpace(text) ? "" : text);
        Clipboard.SetContent(pkg);
        SetStatus($"Copied page {_reader.Current!.Page} text to clipboard");
    }

    private async Task ExportPdfFullTextAsync()
    {
        if (!HasPdf || _reader.Current is not { } current) return;
        var baseName = Path.GetFileNameWithoutExtension(current.Source.Path);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "Plain Text (.txt)", ".txt", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        var total = current.PageCount;
        var sb = new StringBuilder();
        for (var p = 1; p <= total; p++)
        {
            var pageText = await Task.Run(() =>
            {
                using var doc = UglyToad.PdfPig.PdfDocument.Open(current.Source.Path);
                return p <= doc.NumberOfPages
                    ? UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor.ContentOrderTextExtractor.GetText(doc.GetPage(p))
                    : "";
            }, _lifetime.Token);
            sb.AppendLine($"--- Page {p} ---");
            sb.AppendLine(pageText);
            sb.AppendLine();
        }
        await Task.Run(() => File.WriteAllText(target, sb.ToString(), Encoding.UTF8));
        SetStatus($"Exported {total} pages to {Path.GetFileName(target)}");
    }

    private void LoadPdfNotes()
    {
        if (string.IsNullOrEmpty(_profilePath)) return;
        try
        {
            if (File.Exists(PdfNotesFilePath))
            {
                var parsed = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(PdfNotesFilePath));
                if (parsed is not null) _pdfPageNotes = new Dictionary<string, string>(parsed, StringComparer.Ordinal);
            }
        }
        catch { }
    }

    private void PersistPdfNotes()
    {
        try
        {
            Directory.CreateDirectory(_profilePath);
            File.WriteAllText(PdfNotesFilePath, JsonSerializer.Serialize(_pdfPageNotes));
        }
        catch { }
    }

    private void SyncPdfNoteForCurrentPage()
    {
        if (_reader.Current is not { } cur || cur.Source.IsDocx)
        {
            PdfNotesBox.Text = "";
            PdfAllNotesList.ItemsSource = Array.Empty<PdfNoteJumpRow>();
            return;
        }
        var key = $"{cur.Source.Id}:{cur.Page}";
        PdfNotesBox.Text = _pdfPageNotes.GetValueOrDefault(key, "");

        var prefix = cur.Source.Id + ":";
        PdfAllNotesList.ItemsSource = _pdfPageNotes
            .Where(kv => kv.Key.StartsWith(prefix, StringComparison.Ordinal))
            .Select(kv =>
            {
                _ = int.TryParse(kv.Key[prefix.Length..], out var pg);
                var sn = kv.Value.Replace('\n', ' ');
                if (sn.Length > 36) sn = sn[..36] + "…";
                return new PdfNoteJumpRow(Math.Max(1, pg), $"p.{pg}: {sn}");
            })
            .OrderBy(n => n.Page)
            .ToArray();
    }

    private void SaveCurrentPdfNote()
    {
        if (!HasPdf || _reader.Current is not { } cur) return;
        var key = $"{cur.Source.Id}:{cur.Page}";
        var note = PdfNotesBox.Text?.Trim() ?? "";
        if (note.Length == 0) _pdfPageNotes.Remove(key);
        else _pdfPageNotes[key] = note;
        PersistPdfNotes();
        SyncPdfNoteForCurrentPage();
        if (_pdfThumbsVisible) RefreshPdfThumbsList();
        SetStatus($"Saved note for page {cur.Page}");
    }

    private void DeleteCurrentPdfNote()
    {
        if (!HasPdf || _reader.Current is not { } cur) return;
        var key = $"{cur.Source.Id}:{cur.Page}";
        _pdfPageNotes.Remove(key);
        PdfNotesBox.Text = "";
        PersistPdfNotes();
        SyncPdfNoteForCurrentPage();
        if (_pdfThumbsVisible) RefreshPdfThumbsList();
        SetStatus($"Deleted note for page {cur.Page}");
    }

    private void OnPdfAllNoteInvoked(object sender, ItemClickEventArgs args)
    {
        if (!HasPdf || args.ClickedItem is not PdfNoteJumpRow row) return;
        if (_pdfContinuousMode) ScrollContinuousToPage(row.Page);
        else TurnTo(row.Page);
    }

    private async Task ShowEpubEditDialogAsync()
    {
        if (_modalDialogOpen || _closing || _activeEpub is not { } book || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var chIdx = Math.Clamp(_activeEpubChapterIndex, 0, Math.Max(0, book.Chapters.Count - 1));
            var ch = book.Chapters.Count > 0
                ? book.Chapters[chIdx]
                : new EpubChapter("Chapter 1", [new EpubBlock(IsHeading: false, "")]);

            var titleBox = new TextBox { Header = "Book Title", Text = book.Title };
            var authorBox = new TextBox { Header = "Author", Text = book.Author };
            var chTitleBox = new TextBox { Header = $"Chapter {chIdx + 1} Title", Text = ch.Title };
            var chBodyBox = new TextBox
            {
                Header = "Chapter Paragraphs (blank line separates paragraphs)",
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                MinHeight = 180,
                MaxHeight = 280,
                Text = string.Join("\n\n", ch.Blocks
                    .Where(b => !string.IsNullOrWhiteSpace(b.Text) &&
                                !(b.IsHeading && string.Equals(b.Text.Trim(), ch.Title.Trim(), StringComparison.Ordinal)))
                    .Select(b => b.Text)),
            };
            AutomationProperties.SetAutomationId(titleBox, "EpubEditTitleBox");
            AutomationProperties.SetAutomationId(authorBox, "EpubEditAuthorBox");
            AutomationProperties.SetAutomationId(chTitleBox, "EpubEditChapterTitleBox");
            AutomationProperties.SetAutomationId(chBodyBox, "EpubEditChapterBodyBox");

            var panel = new StackPanel { Spacing = 8, MinWidth = 460, Children = { titleBox, authorBox, chTitleBox, chBodyBox } };
            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Edit E-Book & Save (Shelf 2.0)",
                Content = panel,
                PrimaryButtonText = "Apply & Save",
                SecondaryButtonText = "Save As…",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dlg, "EpubEditDialog");

            var res = await dlg.ShowAsync();
            if (res == ContentDialogResult.None) return;

            var newBookTitle = string.IsNullOrWhiteSpace(titleBox.Text) ? book.Title : titleBox.Text.Trim();
            var newAuthor = authorBox.Text.Trim();
            var newChTitle = string.IsNullOrWhiteSpace(chTitleBox.Text) ? ch.Title : chTitleBox.Text.Trim();
            var updatedBlocks = (chBodyBox.Text ?? "")
                .Split(["\r\n\r\n", "\n\n"], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .Select(p => new EpubBlock(IsHeading: false, p))
                .ToList();
            if (updatedBlocks.Count == 0) updatedBlocks.Add(new EpubBlock(IsHeading: false, ""));

            var chapters = book.Chapters.ToList();
            if (chapters.Count == 0) chapters.Add(new EpubChapter(newChTitle, updatedBlocks));
            else chapters[chIdx] = new EpubChapter(newChTitle, updatedBlocks);

            var updatedBook = new EpubBook(newBookTitle, newAuthor, chapters);
            var curPath = _activeExtraDocPath;
            var curExt = Path.GetExtension(curPath ?? "").ToLowerInvariant();
            string? targetPath = curPath;

            if (res == ContentDialogResult.Secondary || string.IsNullOrEmpty(targetPath) || curExt is not (".epub" or ".fb2"))
            {
                var baseName = Path.GetFileNameWithoutExtension(targetPath ?? newBookTitle);
                targetPath = await DocumentPicker.PickSaveFileWithChoicesAsync(
                    AppWindow.Id,
                    baseName,
                    [("EPUB E-Book (.epub)", ".epub"), ("FictionBook 2 (.fb2)", ".fb2")],
                    _lifetime.Token);
                if (string.IsNullOrEmpty(targetPath)) return;
            }

            await Task.Run(() =>
            {
                if (Path.GetExtension(targetPath).Equals(".fb2", StringComparison.OrdinalIgnoreCase))
                    ShelfEbookAndComicService.SaveFb2(targetPath, updatedBook);
                else
                    ShelfEbookAndComicService.SaveEpub(targetPath, updatedBook);
            });

            _activeExtraDocPath = targetPath;
            _activeEpub = updatedBook;
            _epubAssigningToc = true;
            EpubTocCombo.ItemsSource = updatedBook.Chapters.Select((c, idx) => $"{idx + 1}. {c.Title}").ToArray();
            _epubAssigningToc = false;
            ReaderTitle.Text = string.IsNullOrEmpty(updatedBook.Author) ? updatedBook.Title : $"{updatedBook.Title} — {updatedBook.Author}";
            Title = $"{_shellTitle} — {updatedBook.Title}";
            RenderEpubChapter(chIdx);
            SetStatus($"Saved e-book to {Path.GetFileName(targetPath)}");
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or IOException or ReaderException)
        {
            ShowIssue(ex.Message);
        }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task ShowPdfConformanceDialogAsync()
    {
        if (!HasPdf || _reader.Current is not { } cur || _modalDialogOpen || _closing || Root.XamlRoot is not { } root)
            return;
        _modalDialogOpen = true;
        try
        {
            var report = await Task.Run(() => PdfFormsAndXpsService.InspectPdfConformance(cur.Source.Path));
            var sb = new StringBuilder();
            sb.AppendLine($"File: {report.FileName}");
            sb.AppendLine($"PDF Version: {report.PdfVersion} · Pages: {report.PageCount}");
            sb.AppendLine($"PDF/A Archive: {report.PdfAProfile ?? "None detected"}");
            sb.AppendLine($"PDF/X Print: {report.PdfXProfile ?? "None detected"}");
            sb.AppendLine($"PDF/E Engineering: {report.PdfEProfile ?? "None detected"}");
            sb.AppendLine($"PDF/UA Accessibility: {report.PdfUaProfile ?? "None detected"}");
            sb.AppendLine($"Tagged Structure: {(report.IsTagged ? "Yes (Tagged)" : "No")} · Language: {report.Language ?? "Unspecified"}");
            sb.AppendLine($"Interactive AcroForm: {(report.HasAcroForm ? $"Yes ({report.FormFieldNames.Count} field(s))" : "No")}");
            if (report.FormFieldNames.Count > 0)
            {
                sb.AppendLine();
                sb.AppendLine("Form Fields:");
                foreach (var f in report.FormFieldNames.Take(25))
                    sb.AppendLine($"• {f}");
            }

            var summaryText = new TextBlock
            {
                Text = sb.ToString().Trim(),
                TextWrapping = TextWrapping.Wrap,
                IsTextSelectionEnabled = true,
                FontSize = 13,
                LineHeight = 20,
            };
            AutomationProperties.SetAutomationId(summaryText, "PdfConformanceSummaryText");

            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = $"PDF Standards & Form Report ({report.SummaryBadge})",
                Content = new ScrollViewer { MaxHeight = 360, Content = summaryText },
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dlg, "PdfConformanceDialog");
            await dlg.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or IOException or ReaderException)
        {
            ShowIssue(ex.Message);
        }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task ExportAllPdfNotesAsync()
    {
        if (!HasPdf || _reader.Current is not { } cur) return;
        var baseName = $"{Path.GetFileNameWithoutExtension(cur.Source.Path)}-notes";
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "Markdown Notes (.md)", ".md", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        var prefix = cur.Source.Id + ":";
        var sb = new StringBuilder();
        sb.AppendLine($"# Notes for {cur.Title}");
        sb.AppendLine();
        foreach (var kv in _pdfPageNotes.Where(kv => kv.Key.StartsWith(prefix, StringComparison.Ordinal)))
        {
            _ = int.TryParse(kv.Key[prefix.Length..], out var pg);
            sb.AppendLine($"## Page {pg}");
            sb.AppendLine(kv.Value);
            sb.AppendLine();
        }
        await Task.Run(() => File.WriteAllText(target, sb.ToString(), new UTF8Encoding(false)));
        SetStatus($"Exported PDF notes to {Path.GetFileName(target)}");
    }
}
