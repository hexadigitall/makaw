using System.Diagnostics;
using System.IO.Compression;
using System.Net;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Microsoft.Web.WebView2.Core;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.Graphics.Imaging;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Media.SpeechSynthesis;
using Microsoft.Windows.Storage.Pickers;
using Windows.Storage.Streams;
using Windows.UI;
using NativePdf = Windows.Data.Pdf;
using PdfPigDocument = UglyToad.PdfPig.PdfDocument;
using TextExtractor = UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor.ContentOrderTextExtractor;
using Path = System.IO.Path;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    // ---------- Thumbnails ----------
    private readonly SemaphoreSlim _docThumbGate = new(2, 2);
    private CancellationTokenSource? _docThumbCts;
    private int _docThumbGeneration;

    // ---------- Read-Aloud Narration (WD-PARITY-LISTEN) ----------
    private SpeechSynthesizer? _speechSynthesizer;
    private MediaPlayer? _listenPlayer;
    private CancellationTokenSource? _listenCts;
    private IReadOnlyList<NarrationChunk> _listenChunks = [];
    private int _listenIndex;
    private bool _listenPlaying;
    private double _listenRate = 1.0;
    private int _listenSessionId;
    private bool _listenVoicesPopulated;
    private bool _updatingListenUi;

    // ---------- Archive & Specialized Viewers ----------
    private ArchiveInspection? _activeArchive;
    private string? _activeSpecialPath;
    private string _activeSpecialKind = "";
    private string _activeSpecialSource = "";
    private IReadOnlyList<string> _comicPages = [];
    private int _comicPageIndex;
    private DxfDrawing? _activeDxf;
    private bool _specialShowingSource;
    private readonly List<PimEvent> _activeIcsEvents = [];
    private readonly List<PimContact> _activeVcfContacts = [];
    private readonly List<MailMessageRecord> _activeMailMessages = [];
    private readonly List<PdfFormField> _activeFormFields = [];
    private string? _activeFormTargetPdf;
    private IReadOnlyList<string> _xpsSvgPages = [];
    private int _xpsPageIndex;
    private BinaryRecoveryResult? _activeRecovery;

    // ---------- In-Reader Web Sheet (WD-PARITY-READERWEB) ----------
    private WebView2? _readerWebView;
    private Task<CoreWebView2Environment>? _readerWebEnv;
    private bool _readerWebInitialized;
    private string? _readerWebCurrentUrl;

    private string DocThumbCacheDir => Path.Combine(
        string.IsNullOrEmpty(_profilePath) ? Path.GetTempPath() : _profilePath,
        "doc-thumbs");

    private Control[] RegisterFolioCraftCommands()
    {
        if (!_unified) return [];

        Add("DocsPdfOrganizer", () => _ = ShowPdfOrganizerDialogAsync(),
            () => _unified && CanWork && !_modalDialogOpen && (_panel == ShellPanel.Reader));
        Add("DocsLibCompress", () => _ = CompressSelectedLibraryItemsAsync(),
            () => _unified && CanWork && _panel == ShellPanel.Reader && _showingDocsLibrary &&
                  SelectedDocsLibraryRows.Count > 0 && !_modalDialogOpen);
        Add("ArchiveExtractHere", () => _ = ExtractActiveArchiveAsync(pickFolder: false),
            () => _unified && CanWork && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.Archive && _activeArchive is not null && !_modalDialogOpen);
        Add("ArchiveExtractTo", () => _ = ExtractActiveArchiveAsync(pickFolder: true),
            () => _unified && CanWork && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.Archive && _activeArchive is not null && !_modalDialogOpen);

        Add("DocListenToggle", () => _ = ToggleDocListenAsync(),
            () => _unified && CanWork && _panel == ShellPanel.Reader && !_showingDocsLibrary &&
                  (_reader.Current is not null || _activeExtraDocPath is not null));
        Add("DocListenPlayPause", ToggleDocListenPlayPause,
            () => _unified && ! _closing && _listenChunks.Count > 0);
        Add("DocListenPrev", () => MoveListenChunk(-1),
            () => _unified && !_closing && _listenIndex > 0);
        Add("DocListenNext", () => MoveListenChunk(1),
            () => _unified && !_closing && _listenIndex + 1 < _listenChunks.Count);
        Add("DocListenStop", StopDocListen,
            () => _unified && DocListenBar.Visibility == Visibility.Visible);

        Add("ReaderPreviewLink", () => _ = ShowReaderLinksDialogAsync(),
            () => _unified && CanWork && _panel == ShellPanel.Reader && !_showingDocsLibrary && !_modalDialogOpen &&
                  (_reader.Current is not null || _activeExtraDocPath is not null));
        Add("ReaderWebClose", CloseReaderWebSheet,
            () => _unified && ReaderWebSheet.Visibility == Visibility.Visible);
        Add("ReaderWebOpenCompass", OpenReaderWebUrlInCompass,
            () => _unified && !string.IsNullOrEmpty(_readerWebCurrentUrl));
        Add("ReaderWebCopyUrl", CopyReaderWebUrl,
            () => _unified && !string.IsNullOrEmpty(_readerWebCurrentUrl));

        Add("SpecialPrevPage", () => MoveSpecialComicPage(-1),
            () => _unified && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SpecialViewer &&
                  ((_activeSpecialKind is "cbz" or "cbt" or "cbr" or "cb7" && _comicPageIndex > 0) ||
                   (_activeSpecialKind is "xps" or "oxps" && _xpsPageIndex > 0)));
        Add("SpecialNextPage", () => MoveSpecialComicPage(1),
            () => _unified && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SpecialViewer &&
                  ((_activeSpecialKind is "cbz" or "cbt" or "cbr" or "cb7" && _comicPageIndex + 1 < _comicPages.Count) ||
                   (_activeSpecialKind is "xps" or "oxps" && _xpsPageIndex + 1 < _xpsSvgPages.Count)));
        Add("SpecialToggleSource", ToggleSpecialSourceView,
            () => _unified && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SpecialViewer &&
                  (_activeSpecialKind is "svg" or "odg" or "html" or "htm" or "ics" or "vcf" or "dxf" or "eml" or "mbox" or "msg" or "oft" or "fdf" or "xfdf" or "vsdx" or "vsdm" or "plt" or "ai" ||
                   (_activeSpecialKind == "recovery" && !string.IsNullOrEmpty(_activeSpecialSource))));
        Add("SpecialAddPimItem", () => _ = ShowPimItemEditDialogAsync(editIndex: -1),
            () => _unified && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SpecialViewer &&
                  _activeSpecialKind is "ics" or "vcf" or "eml" or "mbox" or "msg" or "oft" or "fdf" or "xfdf" && !_modalDialogOpen);
        Add("SpecialSavePim", () => _ = SaveActivePimAsync(),
            () => _unified && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SpecialViewer &&
                  _activeSpecialKind is "ics" or "vcf" or "eml" or "mbox" or "msg" or "oft" or "fdf" or "xfdf" && !_modalDialogOpen);
        Add("SpecialSaveSource", () => _ = SaveActiveSpecialSourceAsync(),
            () => _unified && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SpecialViewer &&
                  _activeSpecialKind is "svg" or "dxf" && !_modalDialogOpen);
        Add("SpecialSaveRecovered", () => _ = SaveRecoveredContentAsync(),
            () => _unified && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SpecialViewer &&
                  _activeSpecialKind == "recovery" && _activeRecovery is not null && !_modalDialogOpen);
        Add("SpecialToolchainBridge", () => _ = RunToolchainBridgeDialogAsync(),
            () => _unified && _panel == ShellPanel.Reader && _activeDocTool == ActiveDocTool.SpecialViewer &&
                  _activeSpecialKind == "recovery" && _activeRecovery is { IsDrmOrEncrypted: false } && !_modalDialogOpen);

        return
        [
            DocsPdfMergeButton, DocsLibCompressButton,
            PdfOrganizeButton, PdfConformanceButton, PdfListenButton, PdfLinksButton,
            EpubListenButton, EpubLinksButton, EpubEditBookButton,
            TextListenButton, TextLinksButton,
            SpecialListenButton, SpecialLinksButton,
            DocListenPlayPauseButton, DocListenPrevButton, DocListenNextButton, DocListenStopButton,
            ArchiveExtractHereButton, ArchiveExtractToButton,
            SpecialPrevPageButton, SpecialNextPageButton, SpecialToggleSourceButton, SpecialSaveSourceButton,
            SpecialSaveRecoveredButton, SpecialToolchainBridgeButton,
            SpecialAddPimItemButton, SpecialSavePimButton,
            ReaderWebOpenCompassButton, ReaderWebCopyUrlButton, ReaderWebCloseButton
        ];
    }

    // ==================== 1. PDF PAGE ORGANIZER & MERGER (WD-PARITY-PDFORG) ====================

    private async Task ShowPdfOrganizerDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var initialPdfs = new List<string>();
            if (!_showingDocsLibrary && _reader.Current is { Source.IsDocx: false } currentPdf)
            {
                initialPdfs.Add(currentPdf.Source.Path);
            }
            else if (_showingDocsLibrary)
            {
                foreach (var row in SelectedDocsLibraryRows)
                {
                    if (!row.IsDirectory && row.Path.EndsWith(".pdf", StringComparison.OrdinalIgnoreCase))
                        initialPdfs.Add(row.Path);
                }
            }

            var pageItems = new List<PdfOrganizerPage>();
            foreach (var pdf in initialPdfs)
            {
                try { pageItems.AddRange(await Task.Run(() => PdfOrganizerService.LoadPages(pdf))); }
                catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
                {
                    ShowIssue(ex.Message);
                }
            }

            var suggestedDir = initialPdfs.Count > 0
                ? Path.GetDirectoryName(initialPdfs[0]) ?? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments)
                : _docsLibraryListing?.Path ?? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            var baseTitle = initialPdfs.Count == 1
                ? $"{Path.GetFileNameWithoutExtension(initialPdfs[0])}-organized.pdf"
                : "Makaw-Merged.pdf";
            var defaultOutPath = Path.Combine(suggestedDir, baseTitle);

            var statusLabel = new TextBlock
            {
                FontSize = 12,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
                TextWrapping = TextWrapping.Wrap,
            };
            var listView = new ListView
            {
                Height = 230,
                SelectionMode = ListViewSelectionMode.Single,
            };
            AutomationProperties.SetAutomationId(listView, "PdfOrgPagesList");

            void RefreshPageList(int selectIdx = -1)
            {
                listView.ItemsSource = pageItems.Select((p, idx) => $"{idx + 1}. {p.DisplayLabel}").ToArray();
                if (pageItems.Count > 0)
                {
                    listView.SelectedIndex = Math.Clamp(selectIdx < 0 ? 0 : selectIdx, 0, pageItems.Count - 1);
                }
                statusLabel.Text = pageItems.Count == 0
                    ? "Add one or more PDFs below to merge, reorder, rotate, extract, or delete pages."
                    : $"{pageItems.Count} page(s) staged · select a page to reorder, rotate, or extract";
            }

            var addBtn = new Button
            {
                Content = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 6,
                    Children = { new FontIcon { Glyph = "\uE710", FontSize = 12 }, new TextBlock { Text = "Add PDF…" } },
                },
            };
            AutomationProperties.SetName(addBtn, "Add PDF");
            var upBtn = new Button
            {
                Content = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 5,
                    Children = { new FontIcon { Glyph = "\uE74A", FontSize = 11 }, new TextBlock { Text = "Up" } },
                },
            };
            AutomationProperties.SetName(upBtn, "Move Up");
            var downBtn = new Button
            {
                Content = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 5,
                    Children = { new FontIcon { Glyph = "\uE74B", FontSize = 11 }, new TextBlock { Text = "Down" } },
                },
            };
            AutomationProperties.SetName(downBtn, "Move Down");
            var rotBtn = new Button
            {
                Content = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 5,
                    Children = { new FontIcon { Glyph = "\uE7AD", FontSize = 12 }, new TextBlock { Text = "Rotate 90°" } },
                },
            };
            AutomationProperties.SetName(rotBtn, "Rotate 90 degrees");
            var delBtn = new Button
            {
                Content = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 5,
                    Children = { new FontIcon { Glyph = "\uE74D", FontSize = 12 }, new TextBlock { Text = "Remove" } },
                },
            };
            AutomationProperties.SetName(delBtn, "Remove");
            var extractBtn = new Button { Content = "Extract Page…" };
            AutomationProperties.SetAutomationId(addBtn, "PdfOrgAddButton");
            AutomationProperties.SetAutomationId(rotBtn, "PdfOrgRotateButton");
            AutomationProperties.SetAutomationId(upBtn, "PdfOrgUpButton");
            AutomationProperties.SetAutomationId(downBtn, "PdfOrgDownButton");
            AutomationProperties.SetAutomationId(delBtn, "PdfOrgDeleteButton");
            AutomationProperties.SetAutomationId(extractBtn, "PdfOrgExtractButton");

            var outputBox = new TextBox
            {
                Header = "Output PDF Path",
                Text = defaultOutPath,
            };
            AutomationProperties.SetAutomationId(outputBox, "PdfOrgOutputBox");
            var browseOutBtn = new Button { Content = "Browse…", VerticalAlignment = VerticalAlignment.Bottom };

            ContentDialog? activeDialog = null;

            addBtn.Click += async (_, _) =>
            {
                var picked = await DocumentPicker.PickFileByExtensionsAsync(
                    AppWindow.Id, PickerLocationId.DocumentsLibrary, [".pdf"], _lifetime.Token);
                if (string.IsNullOrEmpty(picked)) return;
                try
                {
                    var loaded = await Task.Run(() => PdfOrganizerService.LoadPages(picked));
                    var firstNew = pageItems.Count;
                    pageItems.AddRange(loaded);
                    RefreshPageList(firstNew);
                }
                catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
                {
                    statusLabel.Text = ex.Message;
                }
            };

            upBtn.Click += (_, _) =>
            {
                var idx = listView.SelectedIndex;
                if (idx <= 0 || idx >= pageItems.Count) return;
                (pageItems[idx - 1], pageItems[idx]) = (pageItems[idx], pageItems[idx - 1]);
                RefreshPageList(idx - 1);
            };

            downBtn.Click += (_, _) =>
            {
                var idx = listView.SelectedIndex;
                if (idx < 0 || idx + 1 >= pageItems.Count) return;
                (pageItems[idx + 1], pageItems[idx]) = (pageItems[idx], pageItems[idx + 1]);
                RefreshPageList(idx + 1);
            };

            rotBtn.Click += (_, _) =>
            {
                var idx = listView.SelectedIndex;
                if (idx < 0 || idx >= pageItems.Count) return;
                var cur = pageItems[idx];
                pageItems[idx] = cur with { ExtraRotationDegrees = (cur.ExtraRotationDegrees + 90) % 360 };
                RefreshPageList(idx);
            };

            delBtn.Click += (_, _) =>
            {
                var idx = listView.SelectedIndex;
                if (idx < 0 || idx >= pageItems.Count) return;
                pageItems.RemoveAt(idx);
                RefreshPageList(Math.Min(idx, pageItems.Count - 1));
            };

            extractBtn.Click += (_, _) =>
            {
                var idx = listView.SelectedIndex;
                if (idx < 0 || idx >= pageItems.Count) return;
                var chosen = pageItems[idx];
                try
                {
                    var target = outputBox.Text.Trim();
                    if (string.IsNullOrEmpty(target)) return;
                    var dir = Path.GetDirectoryName(target) ?? suggestedDir;
                    var stem = Path.GetFileNameWithoutExtension(chosen.SourceName);
                    var extractPath = Path.Combine(dir, $"{stem}-page-{chosen.SourcePageNumber}.pdf");
                    PdfOrganizerService.BuildOrganizedPdf([chosen], extractPath);
                    statusLabel.Text = $"Extracted page {chosen.SourcePageNumber} to {Path.GetFileName(extractPath)}";
                }
                catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
                {
                    statusLabel.Text = ex.Message;
                }
            };

            browseOutBtn.Click += async (_, _) =>
            {
                var picked = await DocumentPicker.PickSaveFileAsync(
                    AppWindow.Id,
                    Path.GetFileNameWithoutExtension(outputBox.Text),
                    "PDF Document (.pdf)", ".pdf", _lifetime.Token);
                if (!string.IsNullOrEmpty(picked)) outputBox.Text = picked;
            };

            RefreshPageList();

            var actionsBar = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 6,
                Children = { addBtn, upBtn, downBtn, rotBtn, delBtn, extractBtn },
            };

            var outRow = new Grid { ColumnSpacing = 8 };
            outRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            outRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(outputBox, 0);
            Grid.SetColumn(browseOutBtn, 1);
            outRow.Children.Add(outputBox);
            outRow.Children.Add(browseOutBtn);

            var panel = new StackPanel
            {
                Spacing = 10,
                MinWidth = 540,
                Children = { statusLabel, actionsBar, listView, outRow },
            };

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "PDF Page Organizer & Merger",
                Content = panel,
                PrimaryButtonText = "Save Organized PDF",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            activeDialog = dialog;
            AutomationProperties.SetAutomationId(dialog, "PdfOrganizerDialog");

            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var finalOut = outputBox.Text.Trim();
            if (string.IsNullOrEmpty(finalOut) || pageItems.Count == 0)
            {
                ShowIssue("Add at least one PDF page and specify a valid output path.");
                return;
            }

            await Task.Run(() => PdfOrganizerService.BuildOrganizedPdf(pageItems, finalOut));
            SetStatus($"Saved organized PDF: {Path.GetFileName(finalOut)} ({pageItems.Count} page(s))");
            if (_showingDocsLibrary && _docsLibraryListing is { } listing &&
                string.Equals(Path.GetDirectoryName(finalOut), listing.Path, StringComparison.OrdinalIgnoreCase))
            {
                OpenDocumentsLibraryFolder(listing.Path, listing.Root, finalOut,
                    $"Saved organized PDF: {Path.GetFileName(finalOut)}");
            }
            else if (File.Exists(finalOut))
            {
                RequestOpenFile(finalOut);
            }
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException or COMException or InvalidOperationException)
        {
            if (ex is not COMException) ShowIssue(ex.Message);
        }
        finally
        {
            _modalDialogOpen = false;
            UpdateTitleNavigation();
            RefreshCommands();
        }
    }

    // ==================== 2. DOCUMENT THUMBNAIL CACHE (WD-PARITY-DOCTHUMBS) ====================

    private void QueueDocsLibraryThumbnails(IReadOnlyList<DocsLibraryRow> rows)
    {
        if (!_unified || _closing) return;
        try { _docThumbCts?.Cancel(); } catch { }
        var cts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        _docThumbCts = cts;
        var generation = ++_docThumbGeneration;

        var candidates = rows
            .Where(r => !r.IsDirectory && r.Thumbnail is null && IsThumbEligible(r.Path))
            .Take(48)
            .ToArray();
        if (candidates.Length == 0)
        {
            _docThumbCts = null;
            cts.Dispose();
            return;
        }

        _ = LoadDocsThumbnailsBatchAsync(candidates, generation, cts);
    }

    private static bool IsThumbEligible(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".pdf" or ".epub" or ".cbz";

    private async Task LoadDocsThumbnailsBatchAsync(DocsLibraryRow[] rows, int generation, CancellationTokenSource batchCts)
    {
        var token = batchCts.Token;
        var cacheDir = DocThumbCacheDir;
        try
        {
            try { Directory.CreateDirectory(cacheDir); } catch { return; }

            var tasks = rows.Select(async row =>
            {
                try
                {
                    await _docThumbGate.WaitAsync(token).ConfigureAwait(false);
                }
                catch (OperationCanceledException)
                {
                    return;
                }

                try
                {
                    if (token.IsCancellationRequested || generation != _docThumbGeneration || _closing) return;
                    var cachedFile = await EnsureThumbnailCacheFileAsync(row.Path, cacheDir, token).ConfigureAwait(false);
                    if (cachedFile is null || token.IsCancellationRequested || generation != _docThumbGeneration || _closing) return;

                    var tcs = new TaskCompletionSource();
                    var enqueued = DispatcherQueue.TryEnqueue(async () =>
                    {
                        try
                        {
                            if (!token.IsCancellationRequested && generation == _docThumbGeneration && !_closing)
                            {
                                var bytes = await File.ReadAllBytesAsync(cachedFile, token);
                                using var mem = new InMemoryRandomAccessStream();
                                await mem.WriteAsync(bytes.AsBuffer());
                                mem.Seek(0);
                                var bmp = new BitmapImage();
                                await bmp.SetSourceAsync(mem);
                                if (generation == _docThumbGeneration && !_closing)
                                {
                                    row.SetThumbnail(bmp);
                                }
                            }
                        }
                        catch { }
                        finally { tcs.TrySetResult(); }
                    });
                    if (!enqueued) tcs.TrySetResult();
                    await tcs.Task.ConfigureAwait(false);
                }
                catch (OperationCanceledException) { }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidDataException or COMException)
                {
                    Debug.WriteLine($"DocThumb: {ex.GetType().Name} for {row.Name}");
                }
                finally
                {
                    try { _docThumbGate.Release(); } catch { }
                }
            });

            await Task.WhenAll(tasks).ConfigureAwait(false);
        }
        finally
        {
            if (ReferenceEquals(_docThumbCts, batchCts)) _docThumbCts = null;
            batchCts.Dispose();
        }
    }

    private static async Task<string?> EnsureThumbnailCacheFileAsync(string docPath, string cacheDir, CancellationToken token)
    {
        if (FileExclusionFilter.ShouldExclude(docPath) || !File.Exists(docPath)) return null;

        long ticks = 0;
        long len = 0;
        try
        {
            var info = new FileInfo(docPath);
            ticks = info.LastWriteTimeUtc.Ticks;
            len = info.Length;
        }
        catch { return null; }

        var keyRaw = $"{docPath.ToUpperInvariant()}|{ticks}|{len}|v1";
        var keyHex = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(keyRaw)))[..16];
        var ext = Path.GetExtension(docPath).ToLowerInvariant();
        var cachePath = Path.Combine(cacheDir, $"{keyHex}.thumb");
        if (File.Exists(cachePath)) return cachePath;

        byte[]? thumbBytes = null;
        if (ext == ".epub")
        {
            thumbBytes = await Task.Run(() => EpubCoverExtractor.TryExtractEpubCover(docPath), token).ConfigureAwait(false);
        }
        else if (ext == ".cbz")
        {
            thumbBytes = await Task.Run(() =>
            {
                var pages = CbzComicArchive.ListPages(docPath);
                return pages.Count > 0 ? CbzComicArchive.ReadPageBytes(docPath, pages[0]) : null;
            }, token).ConfigureAwait(false);
        }
        else if (ext == ".cbt")
        {
            thumbBytes = await Task.Run(() =>
            {
                var pages = ShelfEbookAndComicService.ListCbtPages(docPath);
                return pages.Count > 0 ? ShelfEbookAndComicService.ReadCbtPageBytes(docPath, pages[0]) : null;
            }, token).ConfigureAwait(false);
        }
        else if (ext is ".pdf" or ".pdfa" or ".pdfx" or ".pdfe" or ".pdfua")
        {
            if (len > 25L * 1024 * 1024) return null;
            using var pdfTimeout = CancellationTokenSource.CreateLinkedTokenSource(token);
            pdfTimeout.CancelAfter(TimeSpan.FromSeconds(5));
            var pdfToken = pdfTimeout.Token;
            try
            {
                thumbBytes = await Task.Run(async () =>
                {
                    using var fs = new FileStream(docPath, FileMode.Open, FileAccess.Read, FileShare.Read, 32 * 1024, FileOptions.Asynchronous);
                    using var ras = fs.AsRandomAccessStream();
                    var doc = await NativePdf.PdfDocument.LoadFromStreamAsync(ras).AsTask(pdfToken).ConfigureAwait(false);
                    if (doc.PageCount == 0) return null;
                    using var page = doc.GetPage(0);
                    using var outStream = new InMemoryRandomAccessStream();
                    var width = Math.Clamp(page.Size.Width > 0 ? 114u : 114u, 64u, 180u);
                    await page.RenderToStreamAsync(outStream, new NativePdf.PdfPageRenderOptions
                    {
                        DestinationWidth = width,
                        BitmapEncoderId = BitmapEncoder.PngEncoderId,
                    }).AsTask(pdfToken).ConfigureAwait(false);
                    outStream.Seek(0);
                    using var reader = new DataReader(outStream.GetInputStreamAt(0));
                    var count = (uint)outStream.Size;
                    await reader.LoadAsync(count).AsTask(pdfToken).ConfigureAwait(false);
                    var bytes = new byte[count];
                    reader.ReadBytes(bytes);
                    return bytes;
                }, pdfToken).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (!token.IsCancellationRequested)
            {
                return null;
            }
        }

        if (thumbBytes is null || thumbBytes.Length == 0) return null;
        var tmp = Path.Combine(cacheDir, $".tmp-{keyHex}-{Guid.NewGuid():N}");
        await File.WriteAllBytesAsync(tmp, thumbBytes, token).ConfigureAwait(false);
        File.Move(tmp, cachePath, overwrite: true);
        return cachePath;
    }

    // ==================== 3. ZIP ARCHIVE VIEWER & COMPRESSOR (WD-PARITY-ARCHIVE) ====================

    private async Task OpenArchiveDocumentAsync(string path, CancellationToken token)
    {
        var inspection = await Task.Run(() => ZipArchiveService.InspectZip(path), token);
        token.ThrowIfCancellationRequested();

        HideAllDocumentViewports();
        _activeDocTool = ActiveDocTool.Archive;
        _activeExtraDocPath = path;
        _activeArchive = inspection;
        _showingDocsLibrary = false;

        ArchiveViewerHost.Visibility = Visibility.Visible;
        ArchiveFilterBox.Text = "";
        UpdateArchiveEntriesView();

        var title = Path.GetFileName(path);
        ReaderTitle.Text = title;
        SpecialAppTitleFileName.Text = title;
        Title = $"{_shellTitle} — {title}";
        TitleBarContext.Text = $"Archive · {title}";

        var excludedNote = inspection.ExcludedCount > 0
            ? $" · {inspection.ExcludedCount} privacy-excluded item(s) blocked from extraction"
            : "";
        var truncNote = inspection.Truncated ? " (showing first 2,000 entries)" : "";
        ArchiveSummaryLabel.Text =
            $"{title} · {inspection.TotalFiles:N0} file(s), {MediaSizeFormat.Format(inspection.TotalUncompressedBytes)}{excludedNote}{truncNote}";

        ShowWorkspace(true);
        UpdateDocumentsViewMode();
        SetStatus($"{title}: {inspection.TotalFiles} file(s)");
    }

    private void OnArchiveFilterChanged(object sender, TextChangedEventArgs args) => UpdateArchiveEntriesView();

    private void UpdateArchiveEntriesView()
    {
        if (_activeArchive is null) return;
        var query = ArchiveFilterBox.Text.Trim();
        var filtered = query.Length == 0
            ? _activeArchive.Entries
            : _activeArchive.Entries.Where(e => e.FullName.Contains(query, StringComparison.OrdinalIgnoreCase)).ToArray();
        ArchiveEntriesList.ItemsSource = filtered;
    }

    private async Task ExtractActiveArchiveAsync(bool pickFolder)
    {
        if (_activeArchive is not { } inspection || _closing) return;
        string? destDir = null;
        if (pickFolder)
        {
            destDir = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token);
            if (string.IsNullOrEmpty(destDir)) return;
        }
        else
        {
            var parent = Path.GetDirectoryName(inspection.ArchivePath) ?? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            var folderName = Path.GetFileNameWithoutExtension(inspection.ArchivePath);
            if (string.IsNullOrWhiteSpace(folderName)) folderName = "Extracted";
            destDir = Path.Combine(parent, folderName);
        }

        try
        {
            var result = await Task.Run(() => ZipArchiveService.ExtractZip(inspection.ArchivePath, destDir, _lifetime.Token));
            var skippedParts = new List<string>();
            if (result.SkippedExcluded > 0) skippedParts.Add($"{result.SkippedExcluded} privacy-excluded skipped");
            if (result.SkippedUnsafe > 0) skippedParts.Add($"{result.SkippedUnsafe} unsafe path(s) blocked");
            var suffix = skippedParts.Count > 0 ? $" ({string.Join(", ", skippedParts)})" : "";
            SetStatus($"Extracted {result.ExtractedFiles} file(s) to {Path.GetFileName(destDir)}{suffix}");
        }
        catch (Exception ex) when (ex is ReaderException or IOException or InvalidDataException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
    }

    private async Task CompressSelectedLibraryItemsAsync()
    {
        if (_docsLibraryListing is not { } listing || SelectedDocsLibraryRows.Count == 0 || _modalDialogOpen) return;
        var selectedPaths = SelectedDocsLibraryRows.Select(r => r.Path).ToArray();
        var defaultBase = selectedPaths.Length == 1
            ? Path.GetFileNameWithoutExtension(selectedPaths[0])
            : "Makaw-Archive";
        if (string.IsNullOrWhiteSpace(defaultBase)) defaultBase = "Makaw-Archive";

        var destZip = Path.Combine(listing.Path, $"{defaultBase}.zip");
        var suffix = 2;
        while (File.Exists(destZip))
        {
            destZip = Path.Combine(listing.Path, $"{defaultBase} ({suffix++}).zip");
        }

        try
        {
            var result = await Task.Run(() => ZipArchiveService.CompressToZip(selectedPaths, destZip, _lifetime.Token));
            var skipNote = result.SkippedExcluded > 0 ? $" ({result.SkippedExcluded} excluded skipped)" : "";
            OpenDocumentsLibraryFolder(listing.Path, listing.Root, destZip,
                $"Created {Path.GetFileName(destZip)} ({result.AddedFiles} file(s){skipNote})");
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
    }

    // ==================== 4. READ-ALOUD CHUNKED TTS (WD-PARITY-LISTEN) ====================

    private async Task ToggleDocListenAsync()
    {
        if (DocListenBar.Visibility == Visibility.Visible)
        {
            StopDocListen();
            return;
        }

        PopulateListenVoices();
        var text = await ExtractListenTextAsync();
        var chunks = NarrationChunker.ChunkText(text);
        if (chunks.Count == 0)
        {
            ShowIssue("No speakable text found in the active document view.");
            return;
        }

        _listenChunks = chunks;
        _listenIndex = 0;
        _listenPlaying = true;
        DocListenBar.Visibility = Visibility.Visible;
        UpdateListenUi();
        RefreshCommands();
        await SpeakListenChunkAsync(0);
    }

    private void PopulateListenVoices()
    {
        if (_listenVoicesPopulated) return;
        _listenVoicesPopulated = true;
        _updatingListenUi = true;
        try
        {
            DocListenVoiceCombo.Items.Clear();
            var voices = SpeechSynthesizer.AllVoices;
            var currentId = SpeechSynthesizer.DefaultVoice?.Id;
            var selectIdx = 0;
            for (var i = 0; i < voices.Count; i++)
            {
                var v = voices[i];
                DocListenVoiceCombo.Items.Add(new ComboBoxItem { Content = $"{v.DisplayName} ({v.Language})", Tag = v.Id });
                if (v.Id == currentId) selectIdx = i;
            }
            if (DocListenVoiceCombo.Items.Count > 0)
            {
                DocListenVoiceCombo.SelectedIndex = selectIdx;
            }
            else
            {
                DocListenVoiceCombo.Items.Add(new ComboBoxItem { Content = "Default Voice", Tag = "" });
                DocListenVoiceCombo.SelectedIndex = 0;
            }
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"Listen voices: {ex.GetType().Name}");
            DocListenVoiceCombo.Items.Clear();
            DocListenVoiceCombo.Items.Add(new ComboBoxItem { Content = "System Voice", Tag = "" });
            DocListenVoiceCombo.SelectedIndex = 0;
        }
        finally
        {
            _updatingListenUi = false;
        }
    }

    private async Task<string> ExtractListenTextAsync()
    {
        try
        {
            switch (_activeDocTool)
            {
                case ActiveDocTool.Pdf when _reader.Current is { Source.IsDocx: false } current:
                {
                    var pageNum = _pdfContinuousMode ? _pdfContinuousCurrentPage : current.Page;
                    var path = current.Source.Path;
                    return await Task.Run(() =>
                    {
                        using var pdf = PdfPigDocument.Open(path);
                        return pageNum >= 1 && pageNum <= pdf.NumberOfPages
                            ? TextExtractor.GetText(pdf.GetPage(pageNum))
                            : "";
                    }, _lifetime.Token);
                }
                case ActiveDocTool.DocxLegacy:
                    return string.Join("\n\n", DocxTextBlocks());
                case ActiveDocTool.DocsStudio:
                    return DocsEditorBox.Text ?? "";
                case ActiveDocTool.LatexStudio:
                    return LatexEditor.Text ?? "";
                case ActiveDocTool.Text:
                    return TextDocEditor.Text ?? "";
                case ActiveDocTool.Epub when _activeEpub is not null && _activeEpubChapterIndex < _activeEpub.Chapters.Count:
                {
                    var ch = _activeEpub.Chapters[_activeEpubChapterIndex];
                    var sb = new StringBuilder();
                    sb.AppendLine(ch.Title);
                    foreach (var b in ch.Blocks)
                    {
                        if (!b.IsCode && !string.IsNullOrWhiteSpace(b.Text))
                            sb.AppendLine(b.Text);
                    }
                    return sb.ToString();
                }
                case ActiveDocTool.SpecialViewer:
                    return _activeSpecialSource;
                default:
                    return "";
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or OperationCanceledException)
        {
            return "";
        }
    }

    private IEnumerable<string> DocxTextBlocks() =>
        _docxText.Select(tb => tb.Text).Where(t => !string.IsNullOrWhiteSpace(t));

    private void ToggleDocListenPlayPause()
    {
        if (_listenChunks.Count == 0) return;
        if (_listenPlaying)
        {
            _listenPlaying = false;
            try { _listenPlayer?.Pause(); } catch { }
            UpdateListenUi();
        }
        else
        {
            _listenPlaying = true;
            if (_listenPlayer is not null && _listenPlayer.Source is not null &&
                _listenPlayer.PlaybackSession.PlaybackState == MediaPlaybackState.Paused)
            {
                try { _listenPlayer.Play(); } catch { }
                UpdateListenUi();
            }
            else
            {
                _ = SpeakListenChunkAsync(_listenIndex);
            }
        }
    }

    private void MoveListenChunk(int delta)
    {
        if (_listenChunks.Count == 0) return;
        var next = Math.Clamp(_listenIndex + delta, 0, _listenChunks.Count - 1);
        if (next == _listenIndex && delta != 0) return;
        _listenPlaying = true;
        _ = SpeakListenChunkAsync(next);
    }

    private void StopDocListen()
    {
        _listenSessionId++;
        _listenPlaying = false;
        _listenChunks = [];
        _listenIndex = 0;
        _listenCts?.Cancel();
        _listenCts?.Dispose();
        _listenCts = null;
        try
        {
            if (_listenPlayer is not null)
            {
                _listenPlayer.Pause();
                _listenPlayer.Source = null;
            }
        }
        catch { }
        DocListenBar.Visibility = Visibility.Collapsed;
        RefreshCommands();
    }

    private async Task SpeakListenChunkAsync(int index)
    {
        if (index < 0 || index >= _listenChunks.Count || _closing) return;
        _listenIndex = index;
        var sessionId = ++_listenSessionId;

        _listenCts?.Cancel();
        _listenCts?.Dispose();
        _listenCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var token = _listenCts.Token;

        UpdateListenUi();
        RefreshCommands();

        try
        {
            _speechSynthesizer ??= new SpeechSynthesizer();
            _speechSynthesizer.Options.SpeakingRate = _listenRate;

            if (DocListenVoiceCombo.SelectedItem is ComboBoxItem { Tag: string voiceId } && !string.IsNullOrEmpty(voiceId))
            {
                var voice = SpeechSynthesizer.AllVoices.FirstOrDefault(v => v.Id == voiceId);
                if (voice is not null) _speechSynthesizer.Voice = voice;
            }

            if (_listenPlayer is null)
            {
                _listenPlayer = new MediaPlayer();
                _listenPlayer.MediaEnded += OnListenPlayerMediaEnded;
            }

            var chunkText = _listenChunks[index].Text;
            var stream = await _speechSynthesizer.SynthesizeTextToStreamAsync(chunkText).AsTask(token);
            if (token.IsCancellationRequested || sessionId != _listenSessionId || _closing)
            {
                stream.Dispose();
                return;
            }

            _listenPlayer.Pause();
            _listenPlayer.Source = MediaSource.CreateFromStream(stream, stream.ContentType);
            _listenPlayer.PlaybackSession.PlaybackRate = _listenRate;
            if (_listenPlaying) _listenPlayer.Play();
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) when (ex is COMException or FileNotFoundException or UnauthorizedAccessException or NotSupportedException)
        {
            Debug.WriteLine($"Listen TTS unavailable: {ex.GetType().Name} (0x{ex.HResult:X8})");
            _listenPlaying = false;
            UpdateListenUi();
            SetStatus($"Read-Aloud chunk {index + 1}/{_listenChunks.Count} ready (Windows TTS voice unavailable)");
        }
    }

    private void OnListenPlayerMediaEnded(MediaPlayer sender, object args)
    {
        var sessionId = _listenSessionId;
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_closing || sessionId != _listenSessionId || !_listenPlaying) return;
            if (_listenIndex + 1 < _listenChunks.Count)
            {
                _ = SpeakListenChunkAsync(_listenIndex + 1);
            }
            else
            {
                _listenPlaying = false;
                UpdateListenUi();
                RefreshCommands();
                SetStatus("Finished reading aloud");
            }
        });
    }

    private void OnDocListenRateChanged(object sender, SelectionChangedEventArgs args)
    {
        if (DocListenRateCombo.SelectedItem is ComboBoxItem { Tag: string raw } &&
            double.TryParse(raw, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var rate))
        {
            _listenRate = Math.Clamp(rate, 0.5, 2.5);
            try
            {
                if (_listenPlayer is not null) _listenPlayer.PlaybackSession.PlaybackRate = _listenRate;
                if (_speechSynthesizer is not null) _speechSynthesizer.Options.SpeakingRate = _listenRate;
            }
            catch { }
        }
    }

    private void OnDocListenVoiceChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_updatingListenUi || DocListenBar.Visibility != Visibility.Visible || !_listenPlaying) return;
        _ = SpeakListenChunkAsync(_listenIndex);
    }

    private void UpdateListenUi()
    {
        if (_listenChunks.Count == 0)
        {
            DocListenProgressLabel.Text = "";
            DocListenSnippetLabel.Text = "";
            return;
        }
        var current = _listenChunks[Math.Clamp(_listenIndex, 0, _listenChunks.Count - 1)];
        DocListenProgressLabel.Text = $"Read Aloud · Chunk {_listenIndex + 1} of {_listenChunks.Count} ({_listenRate:0.##}×)";
        DocListenSnippetLabel.Text = current.Text;
        DocListenPlayIcon.Glyph = _listenPlaying ? "\uE769" : "\uE768";
        DocListenPlayLabel.Text = _listenPlaying ? "Pause" : "Play";
        AutomationProperties.SetName(DocListenPlayPauseButton, _listenPlaying ? "Pause" : "Play");
    }

    // ==================== 5. SPECIALIZED VIEWERS (.cbz, .dxf, .svg, .html, .ics, .vcf) ====================

    private async Task OpenSpecialViewerDocumentAsync(string path, CancellationToken token)
    {
        var ext = Path.GetExtension(path).ToLowerInvariant();
        var title = Path.GetFileName(path);

        UnloadCurrentDocumentResources(ActiveDocTool.SpecialViewer);
        HideAllDocumentViewports();
        _activeDocTool = ActiveDocTool.SpecialViewer;
        _activeExtraDocPath = path;
        _activeSpecialPath = path;
        _activeSpecialKind = ext.TrimStart('.');
        _activeSpecialSource = "";
        _comicPages = [];
        _comicPageIndex = 0;
        _activeDxf = null;
        _specialShowingSource = false;
        _activeIcsEvents.Clear();
        _activeVcfContacts.Clear();
        _activeMailMessages.Clear();
        _activeFormFields.Clear();
        _activeFormTargetPdf = null;
        _xpsSvgPages = [];
        _xpsPageIndex = 0;
        _activeRecovery = null;
        _showingDocsLibrary = false;

        SpecialViewerHost.Visibility = Visibility.Visible;
        SpecialImageScroll.Visibility = Visibility.Collapsed;
        SpecialCadHost.Visibility = Visibility.Collapsed;
        SpecialCardsScroll.Visibility = Visibility.Collapsed;
        SpecialSourceBox.Visibility = Visibility.Collapsed;
        SpecialSourceBox.IsReadOnly = true;
        SpecialPrevPageButton.Visibility = Visibility.Collapsed;
        SpecialPageLabel.Visibility = Visibility.Collapsed;
        SpecialNextPageButton.Visibility = Visibility.Collapsed;
        SpecialToggleSourceButton.Visibility = Visibility.Collapsed;
        SpecialToggleSourceButton.IsChecked = false;
        SpecialSaveSourceButton.Visibility = Visibility.Collapsed;
        SpecialSaveRecoveredButton.Visibility = Visibility.Collapsed;
        SpecialToolchainBridgeButton.Visibility = Visibility.Collapsed;
        SpecialAddPimItemButton.Visibility = Visibility.Collapsed;
        SpecialAddPimItemButton.Content = "+ Add Item";
        SpecialSavePimButton.Visibility = Visibility.Collapsed;
        SpecialCardsPanel.Children.Clear();
        SpecialCadCanvas.Children.Clear();
        SpecialComicImage.Source = null;

        ReaderTitle.Text = title;
        SpecialAppTitleFileName.Text = title;
        Title = $"{_shellTitle} — {title}";
        TitleBarContext.Text = $"Viewer · {title}";

        if (ext is ".cbz" or ".cbt")
        {
            var pages = await Task.Run(() => ext == ".cbt" ? ShelfEbookAndComicService.ListCbtPages(path) : CbzComicArchive.ListPages(path), token);
            token.ThrowIfCancellationRequested();
            if (pages.Count == 0)
                throw new ReaderException($"No readable comic image pages were found inside this {ext} archive.");

            _comicPages = pages;
            _comicPageIndex = 0;
            SpecialImageScroll.Visibility = Visibility.Visible;
            SpecialPrevPageButton.Visibility = Visibility.Visible;
            SpecialPageLabel.Visibility = Visibility.Visible;
            SpecialNextPageButton.Visibility = Visibility.Visible;
            SpecialViewerInfoLabel.Text = $"{title} · {pages.Count} page(s) (natural sorted)";
            await RenderComicPageAsync(0, token);
        }
        else if (ext is ".cbr" or ".cb7" or ".cba")
        {
            var insp = await Task.Run(() => ShelfEbookAndComicService.InspectLegacyComic(path), token);
            token.ThrowIfCancellationRequested();
            if (insp.IsActuallyZip && insp.Entries.Count > 0)
            {
                _comicPages = insp.Entries;
                _comicPageIndex = 0;
                SpecialImageScroll.Visibility = Visibility.Visible;
                SpecialPrevPageButton.Visibility = Visibility.Visible;
                SpecialPageLabel.Visibility = Visibility.Visible;
                SpecialNextPageButton.Visibility = Visibility.Visible;
                SpecialViewerInfoLabel.Text = $"{title} · {insp.Entries.Count} page(s) ({insp.FormatName})";
                await RenderComicPageAsync(0, token);
            }
            else
            {
                SpecialCardsScroll.Visibility = Visibility.Visible;
                SpecialViewerInfoLabel.Text = $"{title} · {insp.FormatName}";
                AddSpecialCard($"{insp.FormatName} ({insp.ContainerSignature})", insp.SummaryNote, null);
            }
        }
        else if (ext is ".xps" or ".oxps")
        {
            var svgPages = await Task.Run(() =>
            {
                using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                return PdfFormsAndXpsService.ReadXpsAsSvgPages(fs);
            }, token);
            token.ThrowIfCancellationRequested();
            _xpsSvgPages = svgPages;
            _xpsPageIndex = 0;
            SpecialImageScroll.Visibility = Visibility.Visible;
            SpecialPrevPageButton.Visibility = Visibility.Visible;
            SpecialPageLabel.Visibility = Visibility.Visible;
            SpecialNextPageButton.Visibility = Visibility.Visible;
            SpecialViewerInfoLabel.Text = $"{title} · {ext.TrimStart('.').ToUpperInvariant()} Fixed Paper ({svgPages.Count} page(s))";
            await RenderXpsPageAsync(0);
        }
        else if (ext == ".svg")
        {
            var svgText = await File.ReadAllTextAsync(path, token);
            _activeSpecialSource = svgText;
            SpecialSourceBox.IsReadOnly = false;
            SpecialSaveSourceButton.Visibility = Visibility.Visible;
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialImageScroll.Visibility = Visibility.Visible;
            SpecialComicImage.Source = new SvgImageSource(new Uri(Path.GetFullPath(path)));
            SpecialViewerInfoLabel.Text = $"{title} · Vector SVG (Live Editable Source + Save)";
        }
        else if (ext == ".odg")
        {
            var svgText = await Task.Run(() =>
            {
                using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                return OdfDocumentService.ReadOdgAsSvg(fs);
            }, token);
            token.ThrowIfCancellationRequested();
            _activeSpecialSource = svgText;
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialImageScroll.Visibility = Visibility.Visible;
            await LoadSvgStringIntoComicImageAsync(svgText);
            SpecialViewerInfoLabel.Text = $"{title} · OpenDocument Drawing (ODG)";
        }
        else if (ext is ".vsdx" or ".vsdm")
        {
            var svgText = await Task.Run(() =>
            {
                using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                return VectorAndCadService.ReadVisioAsSvg(fs);
            }, token);
            token.ThrowIfCancellationRequested();
            _activeSpecialSource = svgText;
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialImageScroll.Visibility = Visibility.Visible;
            await LoadSvgStringIntoComicImageAsync(svgText);
            SpecialViewerInfoLabel.Text = $"{title} · Visio OPC Diagram ({ext.ToUpperInvariant()})";
        }
        else if (ext == ".plt")
        {
            var pltText = await File.ReadAllTextAsync(path, token);
            var svgText = await Task.Run(() => VectorAndCadService.ReadHpglAsSvg(pltText), token);
            token.ThrowIfCancellationRequested();
            _activeSpecialSource = svgText;
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialImageScroll.Visibility = Visibility.Visible;
            await LoadSvgStringIntoComicImageAsync(svgText);
            SpecialViewerInfoLabel.Text = $"{title} · HPGL CAD Plotter (.plt)";
        }
        else if (ext is ".wmf" or ".emf")
        {
            var (pngBytes, summary) = await Task.Run(() =>
            {
                var bytes = VectorAndCadService.TryRenderMetafileToPng(path, out var sum);
                return (bytes, sum);
            }, token);
            token.ThrowIfCancellationRequested();
            if (pngBytes is { Length: > 0 })
            {
                using var mem = new InMemoryRandomAccessStream();
                await mem.WriteAsync(pngBytes.AsBuffer());
                mem.Seek(0);
                var bmp = new BitmapImage();
                await bmp.SetSourceAsync(mem);
                SpecialComicImage.Source = bmp;
                SpecialImageScroll.Visibility = Visibility.Visible;
                SpecialViewerInfoLabel.Text = $"{title} · {summary}";
            }
            else
            {
                SpecialCardsScroll.Visibility = Visibility.Visible;
                SpecialViewerInfoLabel.Text = $"{title} · {summary}";
                AddSpecialCard(summary, "Metafile container did not produce a valid GDI+ image surface.", null);
            }
        }
        else if (ext == ".ai")
        {
            var rawAi = await File.ReadAllTextAsync(path, token);
            _activeSpecialSource = rawAi;
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialCardsScroll.Visibility = Visibility.Visible;
            SpecialViewerInfoLabel.Text = $"{title} · Adobe Illustrator (Legacy PostScript)";
            AddSpecialCard("PostScript Illustrator Vector Header", VectorAndCadService.ReadLegacyPostScriptSummary(rawAi), null);
        }
        else if (ext == ".dxf")
        {
            var dxfText = await File.ReadAllTextAsync(path, token);
            _activeSpecialSource = dxfText;
            SpecialSourceBox.IsReadOnly = false;
            SpecialSaveSourceButton.Visibility = Visibility.Visible;
            var drawing = await Task.Run(() => DxfDrawingParser.Parse(dxfText), token);
            token.ThrowIfCancellationRequested();
            _activeDxf = drawing;
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialCadHost.Visibility = Visibility.Visible;
            SpecialViewerInfoLabel.Text = $"{title} · {drawing.Entities.Count:N0} CAD entities · {drawing.Layers.Count} layer(s)";
            RenderDxfCanvas();
        }
        else if (ext is ".fdf" or ".xfdf")
        {
            var rawForm = await File.ReadAllTextAsync(path, token);
            _activeSpecialSource = rawForm;
            var (targetPdf, fields) = await Task.Run(() => ext == ".fdf"
                ? PdfFormsAndXpsService.ParseFdf(rawForm)
                : PdfFormsAndXpsService.ParseXfdf(rawForm), token);
            token.ThrowIfCancellationRequested();
            _activeFormTargetPdf = targetPdf;
            _activeFormFields.AddRange(fields);
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialAddPimItemButton.Content = "+ Add Field";
            SpecialAddPimItemButton.Visibility = Visibility.Visible;
            SpecialSavePimButton.Visibility = Visibility.Visible;
            SpecialCardsScroll.Visibility = Visibility.Visible;
            RenderPdfFormCards(title, _activeFormFields, _activeFormTargetPdf);
        }
        else if (ext is ".html" or ".htm")
        {
            var html = await File.ReadAllTextAsync(path, token);
            _activeSpecialSource = html;
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialCardsScroll.Visibility = Visibility.Visible;
            RenderHtmlSummaryCards(title, html);
        }
        else if (ext == ".ics")
        {
            var ics = await File.ReadAllTextAsync(path, token);
            _activeSpecialSource = ics;
            var events = await Task.Run(() => PimParser.ParseIcs(ics), token);
            token.ThrowIfCancellationRequested();
            _activeIcsEvents.AddRange(events);
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialAddPimItemButton.Visibility = Visibility.Visible;
            SpecialSavePimButton.Visibility = Visibility.Visible;
            SpecialCardsScroll.Visibility = Visibility.Visible;
            RenderIcsCards(title, _activeIcsEvents);
        }
        else if (ext == ".vcf")
        {
            var vcf = await File.ReadAllTextAsync(path, token);
            _activeSpecialSource = vcf;
            var contacts = await Task.Run(() => PimParser.ParseVcf(vcf), token);
            token.ThrowIfCancellationRequested();
            _activeVcfContacts.AddRange(contacts);
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialAddPimItemButton.Visibility = Visibility.Visible;
            SpecialSavePimButton.Visibility = Visibility.Visible;
            SpecialCardsScroll.Visibility = Visibility.Visible;
            RenderVcfCards(title, _activeVcfContacts);
        }
        else if (ext is ".eml" or ".mbox")
        {
            var rawMail = await File.ReadAllTextAsync(path, token);
            _activeSpecialSource = rawMail;
            var parsed = await Task.Run(() => ext == ".mbox" ? MailAndPimService.ParseMbox(rawMail) : [MailAndPimService.ParseEml(rawMail)], token);
            token.ThrowIfCancellationRequested();
            _activeMailMessages.AddRange(parsed);
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialAddPimItemButton.Visibility = Visibility.Visible;
            SpecialSavePimButton.Visibility = Visibility.Visible;
            SpecialCardsScroll.Visibility = Visibility.Visible;
            RenderMailCards(title, _activeMailMessages, allowCrud: true);
        }
        else if (ext is ".msg" or ".oft")
        {
            var msgRecord = await Task.Run(() =>
            {
                using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                return MailAndPimService.ReadOutlookMsg(fs);
            }, token);
            token.ThrowIfCancellationRequested();
            _activeMailMessages.Add(msgRecord);
            _activeSpecialSource = MailAndPimService.SerializeEml(msgRecord);
            SpecialToggleSourceButton.Visibility = Visibility.Visible;
            SpecialAddPimItemButton.Visibility = Visibility.Collapsed;
            SpecialSavePimButton.Visibility = Visibility.Visible;
            SpecialCardsScroll.Visibility = Visibility.Visible;
            RenderMailCards(title, _activeMailMessages, allowCrud: false);
        }
        else if (IsBinaryRecoveryPath(path))
        {
            var rec = await Task.Run(() => BinaryRecoveryService.InspectAndRecover(path), token);
            token.ThrowIfCancellationRequested();
            _activeRecovery = rec;
            _activeSpecialKind = "recovery";
            _activeSpecialSource = rec.RecoveredText;

            SpecialSaveRecoveredButton.Visibility = Visibility.Visible;
            SpecialToolchainBridgeButton.Visibility = !rec.IsDrmOrEncrypted && !string.IsNullOrEmpty(rec.RecommendedBridgeToolId)
                ? Visibility.Visible
                : Visibility.Collapsed;
            SpecialToggleSourceButton.Visibility = !string.IsNullOrEmpty(rec.RecoveredText)
                ? Visibility.Visible
                : Visibility.Collapsed;
            SpecialCardsScroll.Visibility = Visibility.Visible;
            SpecialViewerInfoLabel.Text = $"{title} · {rec.DetectedSignature}";
            RenderRecoveryInspectorCards(rec);
        }

        ShowWorkspace(true);
        UpdateDocumentsViewMode();
        SetStatus($"{title} opened in Makaw Viewer");
    }

    private async Task LoadSvgStringIntoComicImageAsync(string svgText)
    {
        var svgSrc = new SvgImageSource();
        using var mem = new InMemoryRandomAccessStream();
        await mem.WriteAsync(Encoding.UTF8.GetBytes(svgText).AsBuffer());
        mem.Seek(0);
        await svgSrc.SetSourceAsync(mem);
        SpecialComicImage.Source = svgSrc;
    }

    private async Task RenderXpsPageAsync(int pageIndex)
    {
        if (_xpsSvgPages.Count == 0) return;
        _xpsPageIndex = Math.Clamp(pageIndex, 0, _xpsSvgPages.Count - 1);
        await LoadSvgStringIntoComicImageAsync(_xpsSvgPages[_xpsPageIndex]);
        SpecialPageLabel.Text = $"Page {_xpsPageIndex + 1} / {_xpsSvgPages.Count}";
        RefreshCommands();
    }

    private async Task RenderComicPageAsync(int pageIndex, CancellationToken token = default)
    {
        if (_activeSpecialPath is null || _comicPages.Count == 0) return;
        _comicPageIndex = Math.Clamp(pageIndex, 0, _comicPages.Count - 1);
        var entryName = _comicPages[_comicPageIndex];
        var kind = _activeSpecialKind;
        var bytes = await Task.Run(() => kind == "cbt"
            ? ShelfEbookAndComicService.ReadCbtPageBytes(_activeSpecialPath, entryName)
            : CbzComicArchive.ReadPageBytes(_activeSpecialPath, entryName), token);
        using var mem = new InMemoryRandomAccessStream();
        await mem.WriteAsync(bytes.AsBuffer());
        mem.Seek(0);
        var bmp = new BitmapImage();
        await bmp.SetSourceAsync(mem);
        SpecialComicImage.Source = bmp;
        SpecialPageLabel.Text = $"Page {_comicPageIndex + 1} / {_comicPages.Count} ({Path.GetFileName(entryName)})";
        RefreshCommands();
    }

    private void MoveSpecialComicPage(int delta)
    {
        if (_activeSpecialKind is "xps" or "oxps" && _xpsSvgPages.Count > 0)
        {
            var next = Math.Clamp(_xpsPageIndex + delta, 0, _xpsSvgPages.Count - 1);
            if (next != _xpsPageIndex) _ = RenderXpsPageAsync(next);
            return;
        }
        if (_activeSpecialKind is "cbz" or "cbt" or "cbr" or "cb7" && _comicPages.Count > 0)
        {
            var next = Math.Clamp(_comicPageIndex + delta, 0, _comicPages.Count - 1);
            if (next != _comicPageIndex) _ = RenderComicPageAsync(next);
        }
    }

    private void ToggleSpecialSourceView()
    {
        if (_specialShowingSource && _activeSpecialKind is "svg" or "dxf")
        {
            _activeSpecialSource = SpecialSourceBox.Text ?? _activeSpecialSource;
        }
        _specialShowingSource = !_specialShowingSource;
        SpecialToggleSourceButton.IsChecked = _specialShowingSource;
        SpecialSourceBox.Text = _activeSpecialSource;
        SpecialSourceBox.Visibility = _specialShowingSource ? Visibility.Visible : Visibility.Collapsed;

        if (_specialShowingSource)
        {
            SpecialImageScroll.Visibility = Visibility.Collapsed;
            SpecialCadHost.Visibility = Visibility.Collapsed;
            SpecialCardsScroll.Visibility = Visibility.Collapsed;
        }
        else
        {
            SpecialImageScroll.Visibility = _activeSpecialKind is "svg" or "odg" or "vsdx" or "vsdm" or "plt" or "wmf" or "emf" ? Visibility.Visible : Visibility.Collapsed;
            SpecialCadHost.Visibility = _activeSpecialKind == "dxf" ? Visibility.Visible : Visibility.Collapsed;
            SpecialCardsScroll.Visibility = _activeSpecialKind is "html" or "htm" or "ics" or "vcf" or "eml" or "mbox" or "msg" or "oft" or "fdf" or "xfdf" or "ai" or "recovery" ? Visibility.Visible : Visibility.Collapsed;
            if (_activeSpecialKind == "dxf") RenderDxfCanvas();
        }
    }

    private void RenderRecoveryInspectorCards(BinaryRecoveryResult rec)
    {
        SpecialCardsPanel.Children.Clear();
        if (rec.IsDrmOrEncrypted && !string.IsNullOrEmpty(rec.ProtectionNotice))
        {
            AddSpecialCard("Protected / DRM File (Fail-Closed)", rec.ProtectionNotice, null);
        }

        var metaBody = string.Join("\n", rec.Metadata.Select(kv => $"{kv.Key}: {kv.Value}"));
        AddSpecialCard($"{rec.FormatLabel} · Binary Inspector", metaBody, null);

        if (rec.EmbeddedPdfBytes is { Length: > 0 } pdfBytes)
        {
            var openPdfBtn = new Button
            {
                Content = $"Open Embedded Preview PDF ({MediaSizeFormat.Format(pdfBytes.Length)})",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"],
                Padding = new Thickness(12, 6, 12, 6),
            };
            AutomationProperties.SetAutomationId(openPdfBtn, "RecoveryOpenEmbeddedPdfButton");
            openPdfBtn.Click += async (_, _) =>
            {
                var cacheDir = Path.Combine(string.IsNullOrEmpty(_profilePath) ? Path.GetTempPath() : _profilePath, "iwork-cache");
                Directory.CreateDirectory(cacheDir);
                var previewPdfPath = Path.Combine(cacheDir, Path.GetFileNameWithoutExtension(rec.FileName) + "-preview.pdf");
                await File.WriteAllBytesAsync(previewPdfPath, pdfBytes, _lifetime.Token);
                await OpenAsync(previewPdfPath, _lifetime.Token);
            };
            SpecialCardsPanel.Children.Add(new Border
            {
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["SurfaceCardStyle"],
                Padding = new Thickness(14, 10, 14, 10),
                Child = new StackPanel
                {
                    Spacing = 8,
                    Children =
                    {
                        new TextBlock
                        {
                            Text = "Embedded QuickLook PDF Found",
                            Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["BodyStrongTextBlockStyle"],
                        },
                        openPdfBtn,
                    },
                },
            });
        }

        if (rec.EmbeddedPreviewImageBytes is { Length: > 0 } imgBytes)
        {
            var previewImg = new Image { MaxHeight = 300, MaxWidth = 560, Stretch = Stretch.Uniform };
            _ = LoadCardPreviewImageAsync(previewImg, imgBytes);
            SpecialCardsPanel.Children.Add(new Border
            {
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["SurfaceCardStyle"],
                Padding = new Thickness(14, 10, 14, 10),
                Child = new StackPanel
                {
                    Spacing = 8,
                    Children =
                    {
                        new TextBlock
                        {
                            Text = "Embedded Thumbnail Preview",
                            Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["BodyStrongTextBlockStyle"],
                        },
                        previewImg,
                    },
                },
            });
        }

        if (!string.IsNullOrWhiteSpace(rec.RecoveredText))
        {
            var previewText = rec.RecoveredText.Length > 4000 ? rec.RecoveredText[..4000] + "\n…" : rec.RecoveredText;
            AddSpecialCard("Recovered Text & Metadata Runs", previewText, null);
        }
        else if (!rec.IsDrmOrEncrypted)
        {
            AddSpecialCard("No Plaintext Strings Extracted",
                "Use Convert… above if you have LibreOffice / Ghostscript / Calibre installed locally, or Save Recovered… to export a metadata report.", null);
        }
    }

    private static async Task LoadCardPreviewImageAsync(Image target, byte[] bytes)
    {
        try
        {
            using var mem = new InMemoryRandomAccessStream();
            await mem.WriteAsync(bytes.AsBuffer());
            mem.Seek(0);
            var bmp = new BitmapImage();
            await bmp.SetSourceAsync(mem);
            target.Source = bmp;
        }
        catch { }
    }

    private async Task SaveRecoveredContentAsync()
    {
        if (_activeDocTool != ActiveDocTool.SpecialViewer || _activeRecovery is not { } rec || _modalDialogOpen) return;
        try
        {
            var baseName = Path.GetFileNameWithoutExtension(rec.FileName) + "-recovered";
            var target = await DocumentPicker.PickSaveFileWithChoicesAsync(
                AppWindow.Id,
                baseName,
                [
                    ("Markdown Report (.md)", ".md"),
                    ("Word Document (.docx)", ".docx"),
                    ("PDF Document (.pdf)", ".pdf"),
                    ("CSV Values (.csv)", ".csv"),
                    ("Plain Text (.txt)", ".txt"),
                ],
                _lifetime.Token);
            if (string.IsNullOrEmpty(target)) return;

            await Task.Run(() => BinaryRecoveryService.SaveRecoveredContent(target, rec), _lifetime.Token);
            SetStatus($"Saved recovered copy to {Path.GetFileName(target)} (original preserved)");
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException or COMException)
        {
            ShowIssue(ex.Message);
        }
    }

    private async Task RunToolchainBridgeDialogAsync()
    {
        if (_modalDialogOpen || _closing || _activeRecovery is not { } rec || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var tools = await Task.Run(FolioToolchainBridgeService.DetectBridgeTools);
            var recTool = tools.FirstOrDefault(t => t.Id == rec.RecommendedBridgeToolId) ?? tools[0];

            var sb = new StringBuilder();
            sb.AppendLine($"Recommended Bridge for .{rec.Extension.ToUpperInvariant()}: {recTool.DisplayName}");
            sb.AppendLine();
            foreach (var t in tools)
            {
                var st = t.Installed ? $"Installed ({t.ExecutablePath})" : "Not found on PATH";
                sb.AppendLine($"• {t.DisplayName}: {st}");
                sb.AppendLine($"  Supports: {t.SupportedFormats}");
            }

            var statusText = new TextBlock
            {
                Text = sb.ToString().Trim(),
                TextWrapping = TextWrapping.Wrap,
                FontSize = 13,
                LineHeight = 20,
            };
            AutomationProperties.SetAutomationId(statusText, "FolioBridgeStatusText");

            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Opt-In Local Toolchain Conversion Bridge",
                Content = new ScrollViewer { MaxHeight = 340, Content = statusText },
                PrimaryButtonText = recTool.Installed ? "Convert & Open" : "",
                IsPrimaryButtonEnabled = recTool.Installed,
                CloseButtonText = "Close",
                DefaultButton = recTool.Installed ? ContentDialogButton.Primary : ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dlg, "FolioBridgeDialog");

            var res = await dlg.ShowAsync();
            if (res == ContentDialogResult.Primary && recTool.Installed && !string.IsNullOrEmpty(_activeSpecialPath))
            {
                var targetExt = recTool.Id switch
                {
                    "gswin64c" => "pdf",
                    "ebook-convert" => "epub",
                    _ => rec.SuggestedSaveExtension.TrimStart('.'),
                };
                var outDir = Path.Combine(string.IsNullOrEmpty(_profilePath) ? Path.GetTempPath() : _profilePath, "bridge-out");
                SetStatus($"Converting {rec.FileName} via {recTool.Id}…");
                var outPath = await FolioToolchainBridgeService.RunConversionAsync(
                    recTool.Id, _activeSpecialPath, outDir, targetExt, _lifetime.Token);
                _modalDialogOpen = false;
                await OpenAsync(outPath, _lifetime.Token);
            }
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException or COMException or InvalidOperationException)
        {
            ShowIssue(ex.Message);
        }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task SaveActiveSpecialSourceAsync()
    {
        if (_activeDocTool != ActiveDocTool.SpecialViewer || string.IsNullOrEmpty(_activeSpecialPath) ||
            _activeSpecialKind is not ("svg" or "dxf"))
        {
            return;
        }

        try
        {
            var content = _specialShowingSource ? (SpecialSourceBox.Text ?? "") : _activeSpecialSource;
            var path = _activeSpecialPath;
            var kind = _activeSpecialKind;
            if (kind == "svg")
            {
                await Task.Run(() => VectorAndCadService.SaveSvg(path, content));
                _activeSpecialSource = content;
                await LoadSvgStringIntoComicImageAsync(content);
                SpecialViewerInfoLabel.Text = $"{Path.GetFileName(path)} · Vector SVG (Saved)";
            }
            else
            {
                var drawing = await Task.Run(() => VectorAndCadService.SaveDxf(path, content));
                _activeSpecialSource = content;
                _activeDxf = drawing;
                if (!_specialShowingSource) RenderDxfCanvas();
                SpecialViewerInfoLabel.Text = $"{Path.GetFileName(path)} · {drawing.Entities.Count:N0} CAD entities · {drawing.Layers.Count} layer(s) (Saved)";
            }
            SetStatus($"Saved {Path.GetFileName(path)}");
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException or System.Xml.XmlException)
        {
            ShowIssue(ex.Message);
        }
    }

    private void OnSpecialCadHostSizeChanged(object sender, SizeChangedEventArgs args)
    {
        if (_activeDocTool == ActiveDocTool.SpecialViewer && _activeSpecialKind == "dxf" && !_specialShowingSource)
        {
            RenderDxfCanvas();
        }
    }

    private void RenderDxfCanvas()
    {
        if (_activeDxf is not { } drawing) return;
        SpecialCadCanvas.Children.Clear();
        var w = Math.Max(SpecialCadHost.ActualWidth - 24, 620);
        var h = Math.Max(SpecialCadHost.ActualHeight - 24, 400);
        SpecialCadCanvas.Width = w;
        SpecialCadCanvas.Height = h;

        var dx = Math.Max(drawing.MaxX - drawing.MinX, 1e-3);
        var dy = Math.Max(drawing.MaxY - drawing.MinY, 1e-3);
        var pad = 28.0;
        var scale = Math.Min((w - pad * 2) / dx, (h - pad * 2) / dy);
        double MapX(double x) => pad + (x - drawing.MinX) * scale;
        double MapY(double y) => h - pad - (y - drawing.MinY) * scale;

        var strokePalette = new[]
        {
            new SolidColorBrush(Color.FromArgb(255, 56, 189, 248)),
            new SolidColorBrush(Color.FromArgb(255, 52, 211, 153)),
            new SolidColorBrush(Color.FromArgb(255, 251, 191, 36)),
            new SolidColorBrush(Color.FromArgb(255, 244, 114, 182)),
        };

        Brush LayerBrush(string layer)
        {
            var idx = Math.Abs(layer.GetHashCode(StringComparison.OrdinalIgnoreCase)) % strokePalette.Length;
            return strokePalette[idx];
        }

        foreach (var entity in drawing.Entities.Take(2500))
        {
            var brush = LayerBrush(entity.Layer);
            switch (entity)
            {
                case DxfLine l:
                    SpecialCadCanvas.Children.Add(new Line
                    {
                        X1 = MapX(l.X1),
                        Y1 = MapY(l.Y1),
                        X2 = MapX(l.X2),
                        Y2 = MapY(l.Y2),
                        Stroke = brush,
                        StrokeThickness = 1.6,
                    });
                    break;
                case DxfCircle c:
                {
                    var r = Math.Max(c.Radius * scale, 1.5);
                    var ellipse = new Ellipse { Width = r * 2, Height = r * 2, Stroke = brush, StrokeThickness = 1.6 };
                    Canvas.SetLeft(ellipse, MapX(c.Cx) - r);
                    Canvas.SetTop(ellipse, MapY(c.Cy) - r);
                    SpecialCadCanvas.Children.Add(ellipse);
                    break;
                }
                case DxfPolyline pl:
                {
                    var poly = new Polyline { Stroke = brush, StrokeThickness = 1.6 };
                    foreach (var (px, py) in pl.Points)
                    {
                        poly.Points.Add(new Point(MapX(px), MapY(py)));
                    }
                    if (pl.Closed && pl.Points.Count > 0)
                    {
                        poly.Points.Add(new Point(MapX(pl.Points[0].X), MapY(pl.Points[0].Y)));
                    }
                    SpecialCadCanvas.Children.Add(poly);
                    break;
                }
                case DxfArc a:
                {
                    var r = Math.Max(a.Radius * scale, 1.5);
                    var sRad = a.StartDeg * Math.PI / 180.0;
                    var eRad = a.EndDeg * Math.PI / 180.0;
                    var startPt = new Point(MapX(a.Cx + a.Radius * Math.Cos(sRad)), MapY(a.Cy + a.Radius * Math.Sin(sRad)));
                    var endPt = new Point(MapX(a.Cx + a.Radius * Math.Cos(eRad)), MapY(a.Cy + a.Radius * Math.Sin(eRad)));
                    var sweep = ((a.EndDeg - a.StartDeg) % 360 + 360) % 360;
                    var fig = new PathFigure { StartPoint = startPt };
                    fig.Segments.Add(new ArcSegment
                    {
                        Point = endPt,
                        Size = new Size(r, r),
                        IsLargeArc = sweep > 180,
                        SweepDirection = SweepDirection.Counterclockwise,
                    });
                    var geo = new PathGeometry();
                    geo.Figures.Add(fig);
                    SpecialCadCanvas.Children.Add(new Microsoft.UI.Xaml.Shapes.Path
                    {
                        Data = geo,
                        Stroke = brush,
                        StrokeThickness = 1.6,
                    });
                    break;
                }
                case DxfTextLabel t:
                {
                    var tb = new TextBlock
                    {
                        Text = t.Text,
                        FontSize = Math.Clamp(t.Height * scale, 10, 22),
                        Foreground = brush,
                    };
                    Canvas.SetLeft(tb, MapX(t.X));
                    Canvas.SetTop(tb, MapY(t.Y));
                    SpecialCadCanvas.Children.Add(tb);
                    break;
                }
            }
        }
    }

    private void RenderHtmlSummaryCards(string fileName, string html)
    {
        var titleMatch = Regex.Match(html, @"<title[^>]*>([\s\S]*?)</title>", RegexOptions.IgnoreCase);
        var pageTitle = titleMatch.Success ? WebUtility.HtmlDecode(titleMatch.Groups[1].Value).Trim() : fileName;

        var cleaned = Regex.Replace(html, @"<(script|style)[^>]*>[\s\S]*?</\1>", " ", RegexOptions.IgnoreCase);
        var textOnly = WebUtility.HtmlDecode(Regex.Replace(cleaned, "<[^>]+>", "\n"));
        var lines = textOnly.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Take(80).ToArray();
        var links = ReaderLinkHelper.ExtractUrls(html, 20);

        SpecialViewerInfoLabel.Text = $"{pageTitle} · HTML preview · {links.Count} external link(s)";
        AddSpecialCard(pageTitle, string.Join("\n", lines), links.FirstOrDefault());
        foreach (var link in links.Skip(1))
        {
            AddSpecialCard("External Link", link, link);
        }
    }

    private void RenderIcsCards(string fileName, IReadOnlyList<PimEvent> events)
    {
        SpecialCardsPanel.Children.Clear();
        SpecialViewerInfoLabel.Text = $"{fileName} · {events.Count} calendar event(s)";
        if (events.Count == 0)
        {
            AddSpecialCard("No Calendar Events Found", "Click + Add Item above to create a calendar event.", null);
            return;
        }

        for (var i = 0; i < events.Count; i++)
        {
            var ev = events[i];
            var idx = i;
            var sb = new StringBuilder();
            if (!string.IsNullOrWhiteSpace(ev.Start)) sb.AppendLine($"Starts: {ev.Start}");
            if (!string.IsNullOrWhiteSpace(ev.End)) sb.AppendLine($"Ends: {ev.End}");
            if (!string.IsNullOrWhiteSpace(ev.Location)) sb.AppendLine($"Location: {ev.Location}");
            if (!string.IsNullOrWhiteSpace(ev.Description)) sb.AppendLine(ev.Description);
            AddSpecialCard(ev.Summary, sb.ToString().Trim(), ReaderLinkHelper.SanitizeExternalUrl(ev.Url),
                onEdit: () => _ = ShowPimItemEditDialogAsync(idx),
                onDelete: () => DeletePimItemAt(idx));
        }
    }

    private void RenderVcfCards(string fileName, IReadOnlyList<PimContact> contacts)
    {
        SpecialCardsPanel.Children.Clear();
        SpecialViewerInfoLabel.Text = $"{fileName} · {contacts.Count} contact(s)";
        if (contacts.Count == 0)
        {
            AddSpecialCard("No Contacts Found", "Click + Add Item above to create a contact.", null);
            return;
        }

        for (var i = 0; i < contacts.Count; i++)
        {
            var c = contacts[i];
            var idx = i;
            var sb = new StringBuilder();
            if (!string.IsNullOrWhiteSpace(c.Title) || !string.IsNullOrWhiteSpace(c.Organization))
                sb.AppendLine($"{c.Title} {(string.IsNullOrWhiteSpace(c.Organization) ? "" : "· " + c.Organization)}".Trim());
            if (!string.IsNullOrWhiteSpace(c.Phone)) sb.AppendLine($"Phone: {c.Phone}");
            if (!string.IsNullOrWhiteSpace(c.Email)) sb.AppendLine($"Email: {c.Email}");
            if (!string.IsNullOrWhiteSpace(c.Note)) sb.AppendLine(c.Note);
            AddSpecialCard(c.FullName, sb.ToString().Trim(), ReaderLinkHelper.SanitizeExternalUrl(c.Url),
                onEdit: () => _ = ShowPimItemEditDialogAsync(idx),
                onDelete: () => DeletePimItemAt(idx));
        }
    }

    private void RenderMailCards(string fileName, IReadOnlyList<MailMessageRecord> messages, bool allowCrud)
    {
        SpecialCardsPanel.Children.Clear();
        var note = allowCrud ? "" : " (Outlook OLE2 read-only; click Save to export .eml)";
        SpecialViewerInfoLabel.Text = $"{fileName} · {messages.Count} message(s){note}";
        if (messages.Count == 0)
        {
            AddSpecialCard("No Email Messages", allowCrud ? "Click + Add Item above to compose a message." : "No readable MAPI message streams found.", null);
            return;
        }

        for (var i = 0; i < messages.Count; i++)
        {
            var msg = messages[i];
            var idx = i;
            var sb = new StringBuilder();
            if (!string.IsNullOrWhiteSpace(msg.From)) sb.AppendLine($"From: {msg.From}");
            if (!string.IsNullOrWhiteSpace(msg.To)) sb.AppendLine($"To: {msg.To}");
            if (!string.IsNullOrWhiteSpace(msg.Cc)) sb.AppendLine($"Cc: {msg.Cc}");
            if (!string.IsNullOrWhiteSpace(msg.Date)) sb.AppendLine($"Date: {msg.Date}");
            if (msg.Attachments.Count > 0) sb.AppendLine($"Attachments ({msg.Attachments.Count}): {string.Join(", ", msg.Attachments)}");
            if (!string.IsNullOrWhiteSpace(msg.Body)) sb.AppendLine().Append(msg.Body);
            AddSpecialCard(msg.Subject, sb.ToString().Trim(), null,
                onEdit: allowCrud ? () => _ = ShowPimItemEditDialogAsync(idx) : null,
                onDelete: allowCrud && _activeSpecialKind == "mbox" ? () => DeletePimItemAt(idx) : null);
        }
    }

    private void AddSpecialCard(string heading, string body, string? externalUrl, Action? onEdit = null, Action? onDelete = null)
    {
        var stack = new StackPanel { Spacing = 6 };
        stack.Children.Add(new TextBlock
        {
            Text = heading,
            Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["BodyStrongTextBlockStyle"],
            FontSize = 14.5,
            TextWrapping = TextWrapping.Wrap,
        });
        if (!string.IsNullOrWhiteSpace(body))
        {
            stack.Children.Add(new TextBlock
            {
                Text = body,
                FontSize = 13,
                LineHeight = 20,
                TextWrapping = TextWrapping.Wrap,
                IsTextSelectionEnabled = true,
            });
        }

        if (!string.IsNullOrWhiteSpace(externalUrl) || onEdit is not null || onDelete is not null)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            if (!string.IsNullOrWhiteSpace(externalUrl))
            {
                var urlBtn = new Button
                {
                    Content = $"Preview Link: {externalUrl}",
                    Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawSecondaryButtonStyle"],
                    Padding = new Thickness(10, 4, 10, 4),
                };
                urlBtn.Click += (_, _) => _ = OpenReaderLinkPreviewAsync(externalUrl);
                row.Children.Add(urlBtn);
            }
            if (onEdit is not null)
            {
                var editBtn = new Button { Content = "Edit", Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawSecondaryButtonStyle"], Padding = new Thickness(10, 4, 10, 4) };
                editBtn.Click += (_, _) => onEdit();
                row.Children.Add(editBtn);
            }
            if (onDelete is not null)
            {
                var delBtn = new Button { Content = "Delete", Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawSecondaryButtonStyle"], Padding = new Thickness(10, 4, 10, 4) };
                delBtn.Click += (_, _) => onDelete();
                row.Children.Add(delBtn);
            }
            stack.Children.Add(row);
        }
        SpecialCardsPanel.Children.Add(new Border
        {
            Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["SurfaceCardStyle"],
            Padding = new Thickness(14, 10, 14, 10),
            Child = stack,
        });
    }

    private void RenderPdfFormCards(string fileName, IReadOnlyList<PdfFormField> fields, string? targetPdf)
    {
        SpecialCardsPanel.Children.Clear();
        var targetNote = string.IsNullOrWhiteSpace(targetPdf) ? "" : $" · Target: {targetPdf}";
        SpecialViewerInfoLabel.Text = $"{fileName} · {fields.Count} PDF form field(s){targetNote}";
        if (fields.Count == 0)
        {
            AddSpecialCard("No Form Fields", "Click + Add Field above to add an FDF/XFDF form field.", null);
            return;
        }

        for (var i = 0; i < fields.Count; i++)
        {
            var f = fields[i];
            var idx = i;
            AddSpecialCard(f.Name, string.IsNullOrEmpty(f.Value) ? "(empty)" : f.Value, null,
                onEdit: () => _ = ShowPimItemEditDialogAsync(idx),
                onDelete: () => DeletePimItemAt(idx));
        }
    }

    private void DeletePimItemAt(int index)
    {
        var title = Path.GetFileName(_activeSpecialPath ?? _activeSpecialKind);
        if (_activeSpecialKind is "fdf" or "xfdf" && index >= 0 && index < _activeFormFields.Count)
        {
            _activeFormFields.RemoveAt(index);
            _activeSpecialSource = _activeSpecialKind == "fdf"
                ? PdfFormsAndXpsService.SerializeFdf(_activeFormFields, _activeFormTargetPdf)
                : PdfFormsAndXpsService.SerializeXfdf(_activeFormFields, _activeFormTargetPdf);
            RenderPdfFormCards(title, _activeFormFields, _activeFormTargetPdf);
            SetStatus($"Removed form field (click Save to write .{_activeSpecialKind})");
        }
        else if (_activeSpecialKind == "ics" && index >= 0 && index < _activeIcsEvents.Count)
        {
            _activeIcsEvents.RemoveAt(index);
            _activeSpecialSource = MailAndPimService.SerializeIcs(_activeIcsEvents);
            RenderIcsCards(title, _activeIcsEvents);
            SetStatus("Removed event (click Save to write .ics)");
        }
        else if (_activeSpecialKind == "vcf" && index >= 0 && index < _activeVcfContacts.Count)
        {
            _activeVcfContacts.RemoveAt(index);
            _activeSpecialSource = MailAndPimService.SerializeVcf(_activeVcfContacts);
            RenderVcfCards(title, _activeVcfContacts);
            SetStatus("Removed contact (click Save to write .vcf)");
        }
        else if (_activeSpecialKind == "mbox" && index >= 0 && index < _activeMailMessages.Count)
        {
            _activeMailMessages.RemoveAt(index);
            _activeSpecialSource = MailAndPimService.SerializeMbox(_activeMailMessages);
            RenderMailCards(title, _activeMailMessages, allowCrud: true);
            SetStatus("Removed message (click Save to write .mbox)");
        }
    }

    private async Task ShowPimItemEditDialogAsync(int editIndex)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var isEdit = editIndex >= 0;
            var f1 = new TextBox { HorizontalAlignment = HorizontalAlignment.Stretch };
            var f2 = new TextBox { HorizontalAlignment = HorizontalAlignment.Stretch };
            var f3 = new TextBox { HorizontalAlignment = HorizontalAlignment.Stretch };
            var f4 = new TextBox { HorizontalAlignment = HorizontalAlignment.Stretch };
            var f5 = new TextBox { HorizontalAlignment = HorizontalAlignment.Stretch, AcceptsReturn = true, MinHeight = 80, TextWrapping = TextWrapping.Wrap };
            AutomationProperties.SetAutomationId(f1, "PimField1Box");
            AutomationProperties.SetAutomationId(f2, "PimField2Box");
            AutomationProperties.SetAutomationId(f3, "PimField3Box");
            AutomationProperties.SetAutomationId(f4, "PimField4Box");
            AutomationProperties.SetAutomationId(f5, "PimField5Box");

            string dlgTitle;
            if (_activeSpecialKind is "fdf" or "xfdf")
            {
                dlgTitle = isEdit ? "Edit PDF Form Field" : "Add PDF Form Field";
                var f = isEdit && editIndex < _activeFormFields.Count ? _activeFormFields[editIndex] : new PdfFormField("", "");
                f1.Header = "Field Name"; f1.Text = f.Name;
                f2.Header = "Target PDF (optional)"; f2.Text = _activeFormTargetPdf ?? "";
                f3.Visibility = Visibility.Collapsed;
                f4.Visibility = Visibility.Collapsed;
                f5.Header = "Field Value"; f5.Text = f.Value;
            }
            else if (_activeSpecialKind == "ics")
            {
                dlgTitle = isEdit ? "Edit Calendar Event" : "Add Calendar Event";
                var ev = isEdit && editIndex < _activeIcsEvents.Count ? _activeIcsEvents[editIndex] : new("", "20261221T120000Z", "", "", "", "");
                f1.Header = "Summary"; f1.Text = ev.Summary;
                f2.Header = "Start (UTC YYYYMMDDTHHMMSSZ)"; f2.Text = ev.Start;
                f3.Header = "End (optional)"; f3.Text = ev.End;
                f4.Header = "Location"; f4.Text = ev.Location;
                f5.Header = "Description"; f5.Text = ev.Description;
            }
            else if (_activeSpecialKind == "vcf")
            {
                dlgTitle = isEdit ? "Edit Contact" : "Add Contact";
                var c = isEdit && editIndex < _activeVcfContacts.Count ? _activeVcfContacts[editIndex] : new("", "", "", "", "", "", "");
                f1.Header = "Full Name"; f1.Text = c.FullName;
                f2.Header = "Email"; f2.Text = c.Email;
                f3.Header = "Phone"; f3.Text = c.Phone;
                f4.Header = "Organization"; f4.Text = c.Organization;
                f5.Header = "Note"; f5.Text = c.Note;
            }
            else
            {
                dlgTitle = isEdit ? "Edit Email Message" : "Compose / Add Email Message";
                var m = isEdit && editIndex < _activeMailMessages.Count ? _activeMailMessages[editIndex] : new("user@makaw.local", "", "", "", "", "", []);
                f1.Header = "Subject"; f1.Text = m.Subject;
                f2.Header = "From"; f2.Text = m.From;
                f3.Header = "To"; f3.Text = m.To;
                f4.Header = "Cc"; f4.Text = m.Cc;
                f5.Header = "Body"; f5.Text = m.Body;
            }

            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = dlgTitle,
                Content = new StackPanel { Spacing = 8, MinWidth = 440, Children = { f1, f2, f3, f4, f5 } },
                PrimaryButtonText = "Apply",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dlg, "PimItemEditDialog");

            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;

            var title = Path.GetFileName(_activeSpecialPath ?? _activeSpecialKind);
            if (_activeSpecialKind is "fdf" or "xfdf")
            {
                var updated = new PdfFormField(
                    string.IsNullOrWhiteSpace(f1.Text) ? $"Field{_activeFormFields.Count + 1}" : f1.Text.Trim(),
                    f5.Text.Trim());
                if (!string.IsNullOrWhiteSpace(f2.Text)) _activeFormTargetPdf = f2.Text.Trim();
                if (isEdit && editIndex < _activeFormFields.Count) _activeFormFields[editIndex] = updated;
                else _activeFormFields.Add(updated);
                _activeSpecialSource = _activeSpecialKind == "fdf"
                    ? PdfFormsAndXpsService.SerializeFdf(_activeFormFields, _activeFormTargetPdf)
                    : PdfFormsAndXpsService.SerializeXfdf(_activeFormFields, _activeFormTargetPdf);
                RenderPdfFormCards(title, _activeFormFields, _activeFormTargetPdf);
            }
            else if (_activeSpecialKind == "ics")
            {
                var updated = new PimEvent(
                    string.IsNullOrWhiteSpace(f1.Text) ? "Untitled Event" : f1.Text.Trim(),
                    f2.Text.Trim(), f3.Text.Trim(), f4.Text.Trim(), f5.Text.Trim(), "");
                if (isEdit && editIndex < _activeIcsEvents.Count) _activeIcsEvents[editIndex] = updated;
                else _activeIcsEvents.Add(updated);
                _activeSpecialSource = MailAndPimService.SerializeIcs(_activeIcsEvents);
                RenderIcsCards(title, _activeIcsEvents);
            }
            else if (_activeSpecialKind == "vcf")
            {
                var updated = new PimContact(
                    string.IsNullOrWhiteSpace(f1.Text) ? "Unnamed Contact" : f1.Text.Trim(),
                    f2.Text.Trim(), f3.Text.Trim(), f4.Text.Trim(), "", "", f5.Text.Trim());
                if (isEdit && editIndex < _activeVcfContacts.Count) _activeVcfContacts[editIndex] = updated;
                else _activeVcfContacts.Add(updated);
                _activeSpecialSource = MailAndPimService.SerializeVcf(_activeVcfContacts);
                RenderVcfCards(title, _activeVcfContacts);
            }
            else
            {
                var updated = new MailMessageRecord(
                    f2.Text.Trim(), f3.Text.Trim(), f4.Text.Trim(),
                    string.IsNullOrWhiteSpace(f1.Text) ? "(No Subject)" : f1.Text.Trim(),
                    DateTimeOffset.UtcNow.ToString("R"), f5.Text.Trim(), []);
                if (isEdit && editIndex < _activeMailMessages.Count) _activeMailMessages[editIndex] = updated;
                else if (_activeSpecialKind == "eml")
                {
                    _activeMailMessages.Clear();
                    _activeMailMessages.Add(updated);
                }
                else _activeMailMessages.Add(updated);
                _activeSpecialSource = _activeSpecialKind == "mbox"
                    ? MailAndPimService.SerializeMbox(_activeMailMessages)
                    : MailAndPimService.SerializeEml(_activeMailMessages[0]);
                RenderMailCards(title, _activeMailMessages, allowCrud: true);
            }
            if (_specialShowingSource) SpecialSourceBox.Text = _activeSpecialSource;
            SetStatus($"Updated {title} (click Save to persist)");
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally { _modalDialogOpen = false; RefreshCommands(); }
    }

    private async Task SaveActivePimAsync()
    {
        if (_activeDocTool != ActiveDocTool.SpecialViewer || string.IsNullOrEmpty(_activeSpecialPath)) return;
        var target = _activeSpecialPath;
        if (_activeSpecialKind is "msg" or "oft")
        {
            var baseName = Path.GetFileNameWithoutExtension(target);
            target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "Email Message (.eml)", ".eml", _lifetime.Token);
            if (string.IsNullOrEmpty(target)) return;
        }

        var kind = _activeSpecialKind;
        var icsSnap = _activeIcsEvents.ToArray();
        var vcfSnap = _activeVcfContacts.ToArray();
        var mailSnap = _activeMailMessages.ToArray();
        var formSnap = _activeFormFields.ToArray();
        var formTargetPdf = _activeFormTargetPdf;

        await Task.Run(() =>
        {
            switch (kind)
            {
                case "fdf": PdfFormsAndXpsService.SaveFdf(target, formSnap, formTargetPdf); break;
                case "xfdf": PdfFormsAndXpsService.SaveXfdf(target, formSnap, formTargetPdf); break;
                case "ics": MailAndPimService.SaveIcs(target, icsSnap); break;
                case "vcf": MailAndPimService.SaveVcf(target, vcfSnap); break;
                case "mbox": MailAndPimService.SaveMbox(target, mailSnap); break;
                default:
                    var first = mailSnap.FirstOrDefault() ?? new MailMessageRecord("", "", "", "(Empty)", "", "", []);
                    MailAndPimService.SaveEml(target, first);
                    break;
            }
        });
        _activeSpecialPath = target;
        _activeExtraDocPath = target;
        if (kind is "msg" or "oft") _activeSpecialKind = "eml";
        var name = Path.GetFileName(target);
        ReaderTitle.Text = name;
        SpecialAppTitleFileName.Text = name;
        Title = $"{_shellTitle} — {name}";
        SetStatus($"Saved {name}");
    }

    // ==================== 6. IN-READER LINK PREVIEW SHEET (WD-PARITY-READERWEB) ====================

    private async Task ShowReaderLinksDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var rawText = await ExtractListenTextAsync();
            var detected = ReaderLinkHelper.ExtractUrls(rawText, 25);

            var urlInput = new TextBox
            {
                Header = "HTTPS / HTTP URL to Preview",
                PlaceholderText = "https://example.com",
                Text = detected.FirstOrDefault() ?? "https://example.com",
            };
            AutomationProperties.SetAutomationId(urlInput, "ReaderLinkUrlInput");

            var panel = new StackPanel { Spacing = 8, MinWidth = 420 };
            panel.Children.Add(urlInput);

            if (detected.Count > 0)
            {
                panel.Children.Add(new TextBlock
                {
                    Text = $"Detected Links ({detected.Count})",
                    Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["BodyStrongTextBlockStyle"],
                });
                var list = new ListView
                {
                    MaxHeight = 160,
                    ItemsSource = detected,
                    SelectionMode = ListViewSelectionMode.Single,
                };
                list.SelectionChanged += (_, _) =>
                {
                    if (list.SelectedItem is string s) urlInput.Text = s;
                };
                panel.Children.Add(list);
            }

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Preview Link Without Leaving Document",
                Content = panel,
                PrimaryButtonText = "Open Sheet",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "ReaderLinksDialog");

            if (await dialog.ShowAsync() == ContentDialogResult.Primary)
            {
                await OpenReaderLinkPreviewAsync(urlInput.Text);
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task OpenReaderLinkPreviewAsync(string? rawUrl)
    {
        var safeUrl = ReaderLinkHelper.SanitizeExternalUrl(rawUrl);
        if (safeUrl is null)
        {
            ShowIssue("Only http:// and https:// links can be previewed inside the reader.");
            return;
        }

        _readerWebCurrentUrl = safeUrl;
        ReaderWebUrlText.Text = safeUrl;
        ReaderWebSheet.Visibility = Visibility.Visible;
        ReaderWebSheetCol.Width = new GridLength(460);
        RefreshCommands();

        try
        {
            if (_readerWebView is null)
            {
                var webView = new WebView2
                {
                    HorizontalAlignment = HorizontalAlignment.Stretch,
                    VerticalAlignment = VerticalAlignment.Stretch,
                };
                AutomationProperties.SetAutomationId(webView, "ReaderWebView");
                ReaderWebHost.Children.Add(webView);
                _readerWebView = webView;
            }

            if (!_readerWebInitialized)
            {
                var profile = string.IsNullOrEmpty(_profilePath) ? Path.GetTempPath() : _profilePath;
                var dataDir = Path.Combine(profile, "reader-web-webview2");
                Directory.CreateDirectory(dataDir);
                _readerWebEnv ??= CoreWebView2Environment.CreateWithOptionsAsync(null, dataDir, null).AsTask();
                var env = await _readerWebEnv;
                await _readerWebView.EnsureCoreWebView2Async(env);
                var core = _readerWebView.CoreWebView2;
                if (core is not null)
                {
                    core.Settings.AreHostObjectsAllowed = false;
                    core.Settings.AreDevToolsEnabled = false;
                    core.Settings.IsStatusBarEnabled = false;
                    core.NavigationStarting += (_, navArgs) =>
                    {
                        var next = ReaderLinkHelper.SanitizeExternalUrl(navArgs.Uri);
                        if (next is null) navArgs.Cancel = true;
                        else
                        {
                            _readerWebCurrentUrl = next;
                            ReaderWebUrlText.Text = next;
                        }
                    };
                }
                _readerWebInitialized = true;
            }

            _readerWebView.Source = new Uri(safeUrl);
            SetStatus($"Previewing link beside document: {safeUrl}");
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or IOException)
        {
            Debug.WriteLine($"ReaderWeb: {ex.GetType().Name} (0x{ex.HResult:X8})");
            SetStatus($"Link preview sheet open ({safeUrl})");
        }
    }

    private void CloseReaderWebSheet()
    {
        if (ReaderWebSheet is null) return;
        ReaderWebSheet.Visibility = Visibility.Collapsed;
        ReaderWebSheetCol.Width = new GridLength(0);
        RefreshCommands();
    }

    private void OpenReaderWebUrlInCompass()
    {
        if (string.IsNullOrEmpty(_readerWebCurrentUrl)) return;
        var url = _readerWebCurrentUrl;
        CloseReaderWebSheet();
        OpenUrlInActiveTab(url);
    }

    private void CopyReaderWebUrl()
    {
        if (string.IsNullOrEmpty(_readerWebCurrentUrl)) return;
        try
        {
            var pkg = new DataPackage();
            pkg.SetText(_readerWebCurrentUrl);
            Clipboard.SetContent(pkg);
            SetStatus("Copied preview URL");
        }
        catch { }
    }

    private void DisposeFolioCraftResources()
    {
        try { _docThumbCts?.Cancel(); } catch { }
        _docThumbCts = null;
        StopDocListen();
        try { _listenPlayer?.Dispose(); } catch { }
        _listenPlayer = null;
        try { _speechSynthesizer?.Dispose(); } catch { }
        _speechSynthesizer = null;
        try { _readerWebView?.Close(); } catch { }
        _readerWebView = null;
    }
}
