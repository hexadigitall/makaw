using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;
using Windows.ApplicationModel.DataTransfer;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private LanContinuumHost? _lanHost;
    private readonly List<LanHandoffPayload> _pendingHandoffs = [];
    private Action? _refreshLanDialogQueue;

    private Control[] RegisterContinuityAndMediaProCommands()
    {
        if (!_unified) return [];

        Add("DocsLibPickFolder", () => _ = PickDocumentsLibraryFolderAsync(),
            () => _unified && CanWork && !_modalDialogOpen);
        Add("MusicLyricsCreator", () => _ = ShowLyricsCreatorDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen);
        Add("VideoOnlineSub", () => _ = ShowOnlineSubtitleDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen);
        Add("BrowserMediaSniffer", () => _ = ShowMediaSnifferDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen);
        Add("OpenLanContinuum", () => _ = ShowLanContinuumDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen);

        return
        [
            DocsLibBrowseFolderButton,
            BrowserMediaSnifferButton,
            MusicCreateLyricsButton,
            VideoOnlineSubButton,
        ];
    }

    private void DisposeContinuityResources()
    {
        _refreshLanDialogQueue = null;
        if (_lanHost is not null)
        {
            _lanHost.HandoffReceived -= OnLanHandoffReceived;
            _lanHost.Dispose();
            _lanHost = null;
        }
    }

    // ---------- 1. Folio Direct Folder Picker ----------

    private async Task PickDocumentsLibraryFolderAsync()
    {
        if (Root.XamlRoot is not { } root || _modalDialogOpen) return;

        var pathBox = new TextBox
        {
            Header = "Folder path to open in Folio",
            PlaceholderText = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
            Text = _docsLibraryListing?.Path ?? "",
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(pathBox, "FolioFolderPathBox");

        var browseBtn = new Button { Content = "Browse Windows Folder…" };
        AutomationProperties.SetAutomationId(browseBtn, "FolioFolderWindowsPickerButton");
        var status = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(status, "FolioFolderStatus");

        browseBtn.Click += async (_, _) =>
        {
            try
            {
                var picked = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token);
                if (!string.IsNullOrEmpty(picked))
                {
                    pathBox.Text = picked;
                    status.Text = "";
                }
            }
            catch (Exception ex)
            {
                status.Text = $"Folder picker unavailable: {ex.Message}";
            }
        };

        var panel = new StackPanel { Spacing = 10, MinWidth = 440 };
        panel.Children.Add(pathBox);
        panel.Children.Add(browseBtn);
        panel.Children.Add(status);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Open Folder in Folio",
            Content = panel,
            PrimaryButtonText = "Open Folder",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "FolioFolderDialog");

        string? chosenFolder = null;
        dlg.PrimaryButtonClick += (_, args) =>
        {
            var candidate = pathBox.Text.Trim().Trim('"');
            if (string.IsNullOrEmpty(candidate) || !Directory.Exists(candidate))
            {
                status.Text = "Enter an existing local folder path or click Browse Windows Folder…";
                args.Cancel = true;
                return;
            }
            chosenFolder = Path.GetFullPath(candidate);
        };

        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary || string.IsNullOrEmpty(chosenFolder)) return;
        }
        finally { _modalDialogOpen = false; }

        OpenDocumentsLibraryFolder(chosenFolder, chosenFolder);
        ShowMakawToast($"Opened in Folio: {Path.GetFileName(chosenFolder)}");
    }

    // ---------- 2. Echo Lyrics .lrc Creator & Sanitizer (WD-PARITY-AILYR) ----------

    private async Task ShowLyricsCreatorDialogAsync()
    {
        if (Root.XamlRoot is not { } root || _modalDialogOpen) return;

        var track = _playingTrack ?? SelectedTrack;
        var initialText = _activeLyrics is { Lines.Count: > 0 } lyrics
            ? string.Join(Environment.NewLine, lyrics.Lines.Select(l =>
                l.Timestamp is { } ts ? $"{LyricsCreatorService.FormatLrcTimestamp(ts)} {l.Text}" : l.Text))
            : string.Empty;

        var trackLabel = new TextBlock
        {
            Text = track is not null
                ? $"Track: {track.Title} ({Path.GetFileName(track.Path)})"
                : "No audio track selected — you can sanitize & stamp lyrics, or select a track in Echo to save sibling .lrc.",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 12,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(trackLabel, "LyricsTrackLabel");

        var editor = new TextBox
        {
            AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap,
            Height = 220,
            Text = initialText,
            PlaceholderText = "Paste lyrics here, sanitize ads/HTML, and stamp [mm:ss.ff] at playback position…",
        };
        ScrollViewer.SetVerticalScrollBarVisibility(editor, ScrollBarVisibility.Auto);
        AutomationProperties.SetAutomationId(editor, "LyricsEditorBox");

        var status = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(status, "LyricsCreatorStatus");

        var stampLineIdx = 0;
        var stampBtn = new Button { Content = "Stamp Time" };
        AutomationProperties.SetAutomationId(stampBtn, "LyricsStampButton");
        stampBtn.Click += (_, _) =>
        {
            var pos = _playback?.Position ?? TimeSpan.Zero;
            var allLines = editor.Text.Replace("\r\n", "\n").Split('\n');
            if (allLines.Length == 0) return;
            for (var tries = 0; tries < allLines.Length; tries++)
            {
                if (stampLineIdx >= allLines.Length) stampLineIdx = 0;
                if (!string.IsNullOrWhiteSpace(allLines[stampLineIdx])) break;
                stampLineIdx++;
            }
            if (stampLineIdx >= allLines.Length) stampLineIdx = 0;
            editor.Text = LyricsCreatorService.StampLineAtIndex(editor.Text, stampLineIdx, pos);
            status.Text = $"Stamped line {stampLineIdx + 1} at {LyricsCreatorService.FormatLrcTimestamp(pos)}.";
            stampLineIdx++;
        };

        var sanitizeBtn = new Button { Content = "Sanitize" };
        AutomationProperties.SetAutomationId(sanitizeBtn, "LyricsSanitizeButton");
        sanitizeBtn.Click += (_, _) =>
        {
            editor.Text = LyricsCreatorService.SanitizeLyrics(editor.Text);
            stampLineIdx = 0;
            status.Text = "Sanitized HTML tags, promo URLs, and extra blank lines.";
        };

        var aiBtn = new Button { Content = "AI Clean" };
        AutomationProperties.SetAutomationId(aiBtn, "LyricsAiCleanButton");
        aiBtn.Click += async (_, _) =>
        {
            var cleanedLocal = LyricsCreatorService.SanitizeLyrics(editor.Text);
            if (string.IsNullOrWhiteSpace(cleanedLocal))
            {
                status.Text = "Paste some lyrics text first.";
                return;
            }

            if (string.IsNullOrWhiteSpace(_assistantSettings.ApiKey) &&
                _assistantSettings.EndpointUrl.Contains("localhost", StringComparison.OrdinalIgnoreCase))
            {
                editor.Text = cleanedLocal;
                status.Text = "Local AI endpoint key not configured — applied deterministic lyrics sanitizer.";
                return;
            }

            aiBtn.IsEnabled = false;
            status.Text = "Requesting AI lyrics cleanup…";
            try
            {
                var aiText = await TryCleanLyricsWithAiAsync(cleanedLocal, track?.Title);
                editor.Text = string.IsNullOrWhiteSpace(aiText) ? cleanedLocal : LyricsCreatorService.SanitizeLyrics(aiText);
                status.Text = string.IsNullOrWhiteSpace(aiText)
                    ? "AI endpoint unreachable — applied deterministic lyrics sanitizer."
                    : "AI cleaned & structured lyrics.";
            }
            finally { aiBtn.IsEnabled = true; }
        };

        var transcribeBtn = new Button { Content = "AI Transcribe Audio" };
        AutomationProperties.SetAutomationId(transcribeBtn, "LyricsTranscribeButton");
        transcribeBtn.Click += async (_, _) =>
        {
            await TranscribeLyricsWithAiAsync(track, editor, status, transcribeBtn, () => stampLineIdx = 0);
        };

        var toolbar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        toolbar.Children.Add(stampBtn);
        toolbar.Children.Add(sanitizeBtn);
        toolbar.Children.Add(aiBtn);
        toolbar.Children.Add(transcribeBtn);

        var panel = new StackPanel { Spacing = 10, MinWidth = 480 };
        panel.Children.Add(trackLabel);
        panel.Children.Add(toolbar);
        panel.Children.Add(editor);
        panel.Children.Add(status);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Lyrics .lrc Creator & Sanitizer",
            Content = panel,
            PrimaryButtonText = "Save .lrc",
            IsPrimaryButtonEnabled = track is not null,
            CloseButtonText = "Close",
            DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dlg, "LyricsCreatorDialog");

        string? savedPath = null;
        dlg.PrimaryButtonClick += (_, args) =>
        {
            if (track is null)
            {
                status.Text = "Select an audio track in Echo before saving.";
                args.Cancel = true;
                return;
            }
            if (string.IsNullOrWhiteSpace(editor.Text))
            {
                status.Text = "Enter or paste lyrics before saving.";
                args.Cancel = true;
                return;
            }
            try
            {
                var doc = LyricsCreatorService.BuildLrcDocument(track.Title, track.Artist, editor.Text);
                savedPath = LyricsCreatorService.SaveSiblingLrc(track.Path, doc);
            }
            catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
            {
                status.Text = ex.Message;
                args.Cancel = true;
            }
        };

        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary || track is null || savedPath is null) return;
        }
        finally { _modalDialogOpen = false; }

        LoadLyricsForTrack(track, savedPath);
        if (!_lyricsVisible) ToggleMusicLyrics();
        SetMusicMessage($"Saved & loaded synced lyrics: {Path.GetFileName(savedPath)}");
        ShowMakawToast($"Saved {Path.GetFileName(savedPath)}");
    }

    private async Task<string?> TryCleanLyricsWithAiAsync(string rawLyrics, string? title)
    {
        try
        {
            var cfg = EnsureAiConfig();
            var entry = cfg.Active;
            if (entry is null) return null;
            var res = await _aiChatService.CompleteWithAutoFailoverAsync(cfg, entry,
            [
                new AiChatMessage("system", "Clean and line-split song lyrics concisely. Preserve any existing [mm:ss.ff] timestamps. Output plain lines only."),
                new AiChatMessage("user", $"Title: {title ?? "Unknown"}\n\n{rawLyrics}"),
            ], _lifetime.Token, TimeSpan.FromSeconds(20));
            return res.Text.Length > 0 ? res.Text : null;
        }
        catch { }
        return null;
    }

    private async Task TranscribeLyricsWithAiAsync(MusicTrack? track, TextBox editor, TextBlock status, Button transcribeBtn, Action resetStampIdx)
    {
        if (track is null)
        {
            status.Text = "Select a track in Echo first — transcription needs its audio file.";
            return;
        }
        var cfg = EnsureAiConfig();
        var gemini = cfg.Providers.FirstOrDefault(p => p.Enabled && string.Equals(p.Kind, AiProviderKinds.Gemini, StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(p.ApiKey))
                     ?? (cfg.Active is { Kind: var k } a && string.Equals(k, AiProviderKinds.Gemini, StringComparison.OrdinalIgnoreCase) ? a : null);
        if (gemini is null || string.IsNullOrWhiteSpace(gemini.ApiKey))
        {
            status.Text = "No Gemini API key configured. Open Makaw AI (Ctrl+Alt+A) → Providers… to add a free-tier Gemini key, then retry.";
            return;
        }
        transcribeBtn.IsEnabled = false;
        try
        {
            var existing = string.IsNullOrWhiteSpace(editor.Text) ? null : editor.Text;
            var result = await GeminiAudioLyricsService.TranscribeAsync(
                gemini.ApiKey,
                gemini.Model,
                track.Path,
                track.Title,
                track.Artist,
                track.Duration,
                existing,
                onStatus: s => DispatcherQueue.TryEnqueue(() => status.Text = s),
                ct: _lifetime.Token);
            editor.Text = string.Join(Environment.NewLine, result.Lines.Select(l => $"{LyricsCreatorService.FormatLrcTimestamp(l.Timestamp)} {l.Text}"));
            resetStampIdx();
            status.Text = $"AI transcribed {result.Lines.Count} lines via {result.ModelUsed}" +
                          (result.Warnings.Count > 0 ? $" ({result.Warnings.Count} warning(s): {result.Warnings[0]})" : "") +
                          ". Review, then Save .lrc.";
        }
        catch (Exception ex) when (ex is InvalidOperationException or IOException or HttpRequestException or TaskCanceledException)
        {
            status.Text = ex.Message;
        }
        finally
        {
            transcribeBtn.IsEnabled = true;
        }
    }

    // ---------- 3. Cinema Online Subtitles & .vtt -> .srt Converter (WD-PARITY-ONLINESUB) ----------

    private async Task ShowOnlineSubtitleDialogAsync()
    {
        VideoSubtitlesFlyout?.Hide();
        if (Root.XamlRoot is not { } root || _modalDialogOpen) return;

        var video = _activeVideo ?? SelectedVideo;
        var queryBox = new TextBox
        {
            Header = "Movie / episode search query",
            Text = video is not null ? OnlineSubtitleService.BuildSearchQuery(video.Path) : "",
            PlaceholderText = "e.g. Example Show S01E02",
            MinWidth = 260,
        };
        AutomationProperties.SetAutomationId(queryBox, "OnlineSubQueryBox");

        var langCombo = new ComboBox
        {
            Header = "Lang",
            ItemsSource = new[] { "en", "es", "fr", "de", "ja", "pt", "ar" },
            SelectedIndex = 0,
            Width = 88,
        };
        AutomationProperties.SetAutomationId(langCombo, "OnlineSubLangCombo");

        var searchBtn = new Button
        {
            Content = "Search Online",
            VerticalAlignment = VerticalAlignment.Bottom,
        };
        AutomationProperties.SetAutomationId(searchBtn, "OnlineSubSearchButton");

        var queryRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        queryRow.Children.Add(queryBox);
        queryRow.Children.Add(langCombo);
        queryRow.Children.Add(searchBtn);

        var status = new TextBlock
        {
            Text = video is not null
                ? $"Target video: {Path.GetFileName(video.Path)}"
                : "Search subtitles or paste a .vtt / .srt track below to convert to .srt.",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 12,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(status, "OnlineSubStatus");

        var resultsList = new ListView
        {
            Height = 90,
            DisplayMemberPath = nameof(OnlineSubtitleResult.DisplayLabel),
            SelectionMode = ListViewSelectionMode.Single,
        };
        AutomationProperties.SetAutomationId(resultsList, "OnlineSubResultsList");

        var contentBox = new TextBox
        {
            Header = "Subtitle content (.vtt or .srt)",
            AcceptsReturn = true,
            TextWrapping = TextWrapping.NoWrap,
            Height = 140,
            PlaceholderText = "WEBVTT\n\n00:00:01.250 --> 00:00:03.500\nHello from Makaw Cinema",
        };
        ScrollViewer.SetVerticalScrollBarVisibility(contentBox, ScrollBarVisibility.Auto);
        AutomationProperties.SetAutomationId(contentBox, "OnlineSubContentBox");

        var convertBtn = new Button { Content = "Convert .vtt → .srt" };
        AutomationProperties.SetAutomationId(convertBtn, "OnlineSubConvertButton");
        convertBtn.Click += (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(contentBox.Text))
            {
                status.Text = "Paste WebVTT or SRT content first.";
                return;
            }
            contentBox.Text = OnlineSubtitleService.NormalizeToSrt(contentBox.Text);
            status.Text = "Converted subtitle track to normalized SubRip (.srt).";
        };

        searchBtn.Click += async (_, _) =>
        {
            searchBtn.IsEnabled = false;
            status.Text = "Searching online subtitle catalog…";
            try
            {
                var lang = langCombo.SelectedItem as string ?? "en";
                var (results, msg) = await OnlineSubtitleService.SearchAsync(queryBox.Text, lang, null, _lifetime.Token);
                resultsList.ItemsSource = results;
                status.Text = msg;
            }
            catch (OperationCanceledException) { }
            finally { searchBtn.IsEnabled = true; }
        };

        resultsList.SelectionChanged += async (_, _) =>
        {
            if (resultsList.SelectedItem is not OnlineSubtitleResult chosen) return;
            status.Text = $"Fetching {chosen.Title}…";
            try
            {
                contentBox.Text = await OnlineSubtitleService.FetchSubtitleContentAsync(chosen, _lifetime.Token);
                status.Text = $"Loaded subtitle preview ({chosen.Format.ToUpperInvariant()} → .srt ready).";
            }
            catch (Exception ex) when (ex is ReaderException or HttpRequestException or TaskCanceledException)
            {
                status.Text = $"Could not fetch subtitle: {ex.Message}";
            }
        };

        var panel = new StackPanel { Spacing = 8, MinWidth = 500 };
        panel.Children.Add(queryRow);
        panel.Children.Add(status);
        panel.Children.Add(resultsList);
        panel.Children.Add(convertBtn);
        panel.Children.Add(contentBox);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Online Subtitles & .vtt Converter",
            Content = panel,
            PrimaryButtonText = "Save & Apply .srt",
            IsPrimaryButtonEnabled = video is not null,
            CloseButtonText = "Close",
            DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dlg, "OnlineSubDialog");

        string? savedSrt = null;
        dlg.PrimaryButtonClick += (_, args) =>
        {
            if (video is null)
            {
                status.Text = "Select or open a video first to save a sibling .srt file.";
                args.Cancel = true;
                return;
            }
            if (string.IsNullOrWhiteSpace(contentBox.Text))
            {
                status.Text = "Convert or fetch subtitle text before saving.";
                args.Cancel = true;
                return;
            }
            try
            {
                savedSrt = OnlineSubtitleService.SaveSiblingSubtitle(video.Path, contentBox.Text);
            }
            catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
            {
                status.Text = ex.Message;
                args.Cancel = true;
            }
        };

        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary || video is null || savedSrt is null) return;
        }
        finally { _modalDialogOpen = false; }

        try
        {
            _videoSubtitles = MediaSidecarParser.ParseSubtitles(savedSrt);
            _videoSubtitlesEnabled = _videoSubtitles.Count > 0;
            if (_activeVideo?.Path == video.Path)
            {
                VideoSubtitleButton.IsChecked = _videoSubtitlesEnabled;
                RefreshVideoPlayback();
            }
            SetVideoMessage($"Saved & loaded {_videoSubtitles.Count} subtitle cue(s) → {Path.GetFileName(savedSrt)}");
            ShowMakawToast($"Saved {Path.GetFileName(savedSrt)}");
        }
        catch (Exception ex)
        {
            SetVideoMessage($"Saved .srt, reload failed: {ex.Message}");
        }
    }

    // ---------- 4. Compass Web Media Sniffer & Local FFmpeg Stitcher (WD-PARITY-SNIFFER) ----------

    private async Task ShowMediaSnifferDialogAsync()
    {
        if (Root.XamlRoot is not { } root || _modalDialogOpen) return;

        var streams = ActiveTab?.Engine?.SniffedStreams ?? [];
        var ffmpegPath = MediaSnifferService.FindFfmpegPath();

        var ffmpegStatus = new TextBlock
        {
            Text = ffmpegPath is not null
                ? $"FFmpeg detected: {ffmpegPath}"
                : "FFmpeg not found on PATH — copy stream URLs or install ffmpeg.exe to mux locally.",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 12,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(ffmpegStatus, "SnifferFfmpegStatus");

        var list = new ListView
        {
            Height = 130,
            ItemsSource = streams,
            DisplayMemberPath = nameof(SniffedMediaStream.DisplayLabel),
            SelectionMode = ListViewSelectionMode.Single,
        };
        AutomationProperties.SetAutomationId(list, "SnifferStreamsList");

        var urlBox = new TextBox
        {
            Header = "Detected or manual media stream URL (.m3u8 / .mpd / .mp4 / .mp3)",
            PlaceholderText = "https://example.com/stream/master.m3u8",
            Text = streams.Count > 0 ? streams[0].Url : "",
        };
        AutomationProperties.SetAutomationId(urlBox, "SnifferUrlBox");

        var status = new TextBlock
        {
            Text = streams.Count == 0
                ? "No media stream requests observed in the active tab yet. Browse a media page or paste a stream URL."
                : $"{streams.Count} media stream request(s) observed in active tab.",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 12,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(status, "SnifferStatusText");

        list.SelectionChanged += (_, _) =>
        {
            if (list.SelectedItem is SniffedMediaStream item) urlBox.Text = item.Url;
        };

        var copyBtn = new Button { Content = "Copy URL" };
        AutomationProperties.SetAutomationId(copyBtn, "SnifferCopyUrlButton");
        copyBtn.Click += (_, _) =>
        {
            var url = urlBox.Text.Trim();
            if (string.IsNullOrEmpty(url))
            {
                status.Text = "Enter or select a media stream URL first.";
                return;
            }
            var pkg = new DataPackage();
            pkg.SetText(url);
            Clipboard.SetContent(pkg);
            status.Text = $"Copied stream URL ({url.Length} chars) to clipboard.";
        };

        var isPriv = ActiveTab?.IsPrivate == true;
        var downloadBtn = new Button { Content = isPriv ? "Download to Vault" : "Download Stream" };
        AutomationProperties.SetAutomationId(downloadBtn, "SnifferDownloadButton");
        downloadBtn.Click += (_, _) =>
        {
            var url = urlBox.Text.Trim();
            if (!Uri.TryCreate(url, UriKind.Absolute, out var u) || u.Scheme is not ("http" or "https"))
            {
                status.Text = "Select or enter a valid HTTP/HTTPS stream URL first.";
                return;
            }
            if (_segmentedDownloads is null)
            {
                status.Text = "Downloads manager is unavailable.";
                return;
            }
            try
            {
                var dest = isPriv ? GetPrivateDownloadsFolder() : GetPublicDefaultDownloadFolder();
                var seg = _segmentedDownloads.EnqueueAsync(url, dest, maxSegments: _appSettings.DownloadSegments, isPrivate: isPriv).GetAwaiter().GetResult();
                if (isPriv) _downloadsVaultMode = true;
                _downloadTimer ??= CreateDownloadTimer();
                _downloadTimer.Start();
                RebuildDownloadListView(selectTag: seg);
                status.Text = isPriv ? $"Queued in Vault downloads: {seg.FileName}" : $"Queued download: {seg.FileName}";
                ShowMakawToast(status.Text);
            }
            catch (Exception ex) { status.Text = ex.Message; }
        };

        var stitchBtn = new Button { Content = "FFmpeg Stitch…", IsEnabled = !isPriv };
        AutomationProperties.SetAutomationId(stitchBtn, "SnifferStitchButton");
        if (isPriv) ToolTipService.SetToolTip(stitchBtn, "Stream stitching is unavailable in Incognito (matches Android)");
        stitchBtn.Click += async (_, _) =>
        {
            if (isPriv)
            {
                status.Text = "Stream stitching is unavailable in Incognito.";
                return;
            }
            var url = urlBox.Text.Trim();
            var classified = MediaSnifferService.TryClassifyMediaUrl(url);
            if (classified is null)
            {
                status.Text = "Enter a valid HTTP/HTTPS stream URL (.m3u8, .mpd, .mp4, .mp3, etc.).";
                return;
            }
            if (MediaSnifferService.FindFfmpegPath() is null)
            {
                status.Text = "FFmpeg is not installed on PATH. Install ffmpeg.exe or copy the stream URL.";
                return;
            }

            var targetExt = classified.Extension is ".m3u8" or ".mpd" ? ".mp4" : classified.Extension;
            string? savePath;
            try
            {
                savePath = await DocumentPicker.PickSaveFileAsync(
                    AppWindow.Id,
                    "makaw-capture" + targetExt,
                    "Media File",
                    targetExt,
                    _lifetime.Token);
            }
            catch { return; }
            if (string.IsNullOrEmpty(savePath)) return;

            stitchBtn.IsEnabled = false;
            status.Text = "Stitching stream via FFmpeg (-c copy)…";
            try
            {
                var (ok, msg) = await MediaSnifferService.RunFfmpegStitchAsync(url, savePath, _lifetime.Token);
                status.Text = msg;
                if (ok) ShowMakawToast(msg);
            }
            finally { stitchBtn.IsEnabled = !isPriv; }
        };

        var actionRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        actionRow.Children.Add(downloadBtn);
        actionRow.Children.Add(copyBtn);
        actionRow.Children.Add(stitchBtn);

        var panel = new StackPanel { Spacing = 8, MinWidth = 480 };
        panel.Children.Add(ffmpegStatus);
        panel.Children.Add(list);
        panel.Children.Add(urlBox);
        panel.Children.Add(actionRow);
        panel.Children.Add(status);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Web Media Sniffer & FFmpeg Stitcher",
            Content = panel,
            CloseButtonText = "Close",
            DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dlg, "MediaSnifferDialog");

        _modalDialogOpen = true;
        try { await dlg.ShowAsync(); }
        finally { _modalDialogOpen = false; }
    }

    // ---------- 5. Opt-In LAN Continuum & Cross-Device Handoff (WD-PARITY-LANHANDOFF / CONTINUUM) ----------

    private void OnLanHandoffReceived(LanHandoffPayload payload)
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_closing) return;
            _pendingHandoffs.Add(payload);
            _refreshLanDialogQueue?.Invoke();
            ShowMakawToast($"Incoming LAN handoff: {payload.Title}");
        });
    }

    private (string Kind, string Title, string Target, double PositionSeconds) BuildCurrentHandoffContext()
    {
        if (_panel == ShellPanel.Browser && ActiveTab is { IsPrivate: false, Engine.Address: { } uri } tab)
        {
            return ("BrowserUrl", string.IsNullOrWhiteSpace(tab.Engine.Title) ? uri.IdnHost : tab.Engine.Title, uri.AbsoluteUri, 0);
        }
        if (IsVideoStageOpen && _activeVideo is { } video)
        {
            var pos = _videoPlayer?.PlaybackSession.Position.TotalSeconds ?? 0;
            return ("MediaPosition", video.Title, video.Path, Math.Round(pos, 1));
        }
        if (_panel == ShellPanel.Reader && _reader.Current is { } doc)
        {
            return ("DocumentNote", doc.Title, doc.Source.Path, doc.Page);
        }
        return ("BrowserUrl", "Makaw Session", "https://example.com", 0);
    }

    private async Task ShowLanContinuumDialogAsync()
    {
        if (Root.XamlRoot is not { } root || _modalDialogOpen) return;

        var toggle = new ToggleSwitch
        {
            Header = "Enable opt-in LAN discovery & handoff receiver (OFF by default)",
            IsOn = _lanHost?.IsRunning == true,
        };
        AutomationProperties.SetAutomationId(toggle, "LanContinuumToggle");

        var localUrlText = new TextBlock
        {
            Text = _lanHost?.IsRunning == true
                ? $"Receiver listening: {_lanHost.LocalBaseUrl}"
                : "Receiver offline — zero sockets open.",
            FontSize = 12,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(localUrlText, "LanLocalUrlText");

        var peerUrlBox = new TextBox
        {
            Header = "Target peer base URL",
            PlaceholderText = "http://127.0.0.1:48732",
            Text = _lanHost?.LocalBaseUrl ?? "",
        };
        AutomationProperties.SetAutomationId(peerUrlBox, "LanPeerUrlBox");

        var ctx = BuildCurrentHandoffContext();
        var targetBox = new TextBox
        {
            Header = $"Handoff target ({ctx.Kind})",
            Text = ctx.Target,
        };
        AutomationProperties.SetAutomationId(targetBox, "LanHandoffTargetBox");

        var sendBtn = new Button { Content = "Send Handoff" };
        AutomationProperties.SetAutomationId(sendBtn, "LanSendHandoffButton");

        var incomingList = new ListView
        {
            Height = 96,
            DisplayMemberPath = nameof(LanHandoffPayload.DisplayLabel),
            SelectionMode = ListViewSelectionMode.Single,
        };
        AutomationProperties.SetAutomationId(incomingList, "LanIncomingList");

        var acceptBtn = new Button { Content = "Accept & Open" };
        AutomationProperties.SetAutomationId(acceptBtn, "LanAcceptHandoffButton");
        var dismissBtn = new Button { Content = "Dismiss" };
        AutomationProperties.SetAutomationId(dismissBtn, "LanDismissHandoffButton");

        var status = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(status, "LanStatusText");

        void RefreshQueue()
        {
            incomingList.ItemsSource = _pendingHandoffs.ToArray();
            if (_pendingHandoffs.Count > 0 && incomingList.SelectedIndex < 0)
            {
                incomingList.SelectedIndex = 0;
            }
            var hasQueue = _pendingHandoffs.Count > 0;
            acceptBtn.IsEnabled = hasQueue;
            dismissBtn.IsEnabled = hasQueue;
        }
        RefreshQueue();

        toggle.Toggled += (_, _) =>
        {
            if (toggle.IsOn)
            {
                try
                {
                    _lanHost ??= new LanContinuumHost();
                    _lanHost.HandoffReceived -= OnLanHandoffReceived;
                    _lanHost.HandoffReceived += OnLanHandoffReceived;
                    _lanHost.Start(preferredHttpPort: 0, enableUdpBeacon: true);
                    localUrlText.Text = $"Receiver listening: {_lanHost.LocalBaseUrl}";
                    if (string.IsNullOrWhiteSpace(peerUrlBox.Text)) peerUrlBox.Text = _lanHost.LocalBaseUrl;
                    status.Text = $"Opt-in receiver started on {_lanHost.LocalBaseUrl} (UDP LAN beacon best-effort).";
                }
                catch (Exception ex)
                {
                    toggle.IsOn = false;
                    localUrlText.Text = $"Could not start receiver: {ex.Message}";
                }
            }
            else
            {
                DisposeContinuityResources();
                localUrlText.Text = "Receiver offline — zero sockets open.";
                status.Text = "LAN receiver stopped.";
            }
        };

        sendBtn.Click += async (_, _) =>
        {
            sendBtn.IsEnabled = false;
            try
            {
                var payload = new LanHandoffPayload(
                    ctx.Kind,
                    ctx.Title,
                    targetBox.Text.Trim(),
                    ctx.PositionSeconds,
                    Environment.MachineName,
                    DateTimeOffset.UtcNow.ToString("HH:mm:ss"));
                var (ok, msg) = await LanContinuumHost.SendHandoffAsync(peerUrlBox.Text.Trim(), payload, _lifetime.Token);
                status.Text = msg;
                if (ok) RefreshQueue();
            }
            catch (OperationCanceledException) { }
            finally { sendBtn.IsEnabled = true; }
        };

        LanHandoffPayload? acceptedItem = null;
        acceptBtn.Click += (_, _) =>
        {
            var chosen = incomingList.SelectedItem as LanHandoffPayload ?? _pendingHandoffs.FirstOrDefault();
            if (chosen is null) return;
            _pendingHandoffs.Remove(chosen);
            acceptedItem = chosen;
            RefreshQueue();
            status.Text = $"Approved handoff: {chosen.Title}";
        };

        dismissBtn.Click += (_, _) =>
        {
            var chosen = incomingList.SelectedItem as LanHandoffPayload ?? _pendingHandoffs.FirstOrDefault();
            if (chosen is null) return;
            _pendingHandoffs.Remove(chosen);
            RefreshQueue();
            status.Text = "Dismissed handoff without executing.";
        };

        var queueActions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        queueActions.Children.Add(acceptBtn);
        queueActions.Children.Add(dismissBtn);

        var panel = new StackPanel { Spacing = 8, MinWidth = 490 };
        panel.Children.Add(toggle);
        panel.Children.Add(localUrlText);
        panel.Children.Add(peerUrlBox);
        panel.Children.Add(targetBox);
        panel.Children.Add(sendBtn);
        panel.Children.Add(new TextBlock { Text = "Incoming handoff approval queue:", FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        panel.Children.Add(incomingList);
        panel.Children.Add(queueActions);
        panel.Children.Add(status);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "LAN Continuum & Cross-Device Handoff",
            Content = panel,
            CloseButtonText = "Close",
            DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dlg, "LanContinuumDialog");

        _refreshLanDialogQueue = RefreshQueue;
        _modalDialogOpen = true;
        try { await dlg.ShowAsync(); }
        finally
        {
            _refreshLanDialogQueue = null;
            _modalDialogOpen = false;
        }

        if (acceptedItem is not null)
        {
            ExecuteApprovedHandoff(acceptedItem);
        }
    }

    private void ExecuteApprovedHandoff(LanHandoffPayload payload)
    {
        if (!LanContinuumHost.ValidatePayload(payload).Valid) return;

        switch (payload.Kind)
        {
            case "BrowserUrl":
                if (Uri.TryCreate(payload.Target, UriKind.Absolute, out var uri))
                {
                    OpenUrlInNewTab(uri, isPrivate: false);
                    ShowMakawToast($"Opened handoff URL: {uri.IdnHost}");
                }
                break;
            case "DocumentNote" when File.Exists(payload.Target) && !FileExclusionFilter.ShouldExclude(payload.Target):
                RequestOpenFile(payload.Target);
                break;
            default:
                var pkg = new DataPackage();
                pkg.SetText(payload.Target);
                Clipboard.SetContent(pkg);
                ShowMakawToast($"Copied handoff ({payload.Kind}) to clipboard.");
                break;
        }
    }
}
