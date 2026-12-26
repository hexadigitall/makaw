using System.Diagnostics;
using System.Runtime.InteropServices;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.Windows.Storage.Pickers;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private enum EchoSubMode { Library, Discover, Downloads }

    private EchoSubMode _echoSubMode = EchoSubMode.Library;
    private EchoPlaylistDownloadManager? _echoDownloadManager;
    private HttpClient? _echoDiscoverHttp;
    private CancellationTokenSource? _echoDiscoverFetchCts;
    private IReadOnlyList<EchoCuratedPlaylist> _echoDiscoverAllPlaylists = [];
    private IReadOnlyList<EchoCuratedPlaylist> _echoDiscoverVisiblePlaylists = [];
    private int _echoTargetBitrateKbps = 192;
    private string? _lastEchoDownloadedFolder;
    private string? _lastEchoDownloadedFirstTrack;
    private bool _echoDiscoverLoadedOnce;
    private DispatcherQueueTimer? _echoDlUiRefreshTimer;

    // Android parity: genre pills + playlist-template chips (mutually
    // exclusive with each other and with free-text search).
    private static readonly (string Label, string Suffix)[] EchoDiscoverGenres =
    [
        ("Electronic", "Electronic"), ("Rock", "Rock"), ("Pop", "Pop"), ("Jazz", "Jazz"),
        ("Classical", "Classical"), ("Ambient", "Ambient"), ("Latin", "Latin"),
        ("Afrobeats", "Afrobeats"), ("Amapiano", "Amapiano"), ("Hip-Hop", "HipHop"),
    ];

    private static readonly (string Key, string Suffix, string Label)[] EchoDiscoverTemplates =
    [
        ("best_of", "BestOf", "Best of Artistes"),
        ("top_year", "TopYear", "Top Songs of Year"),
        ("awards", "Awards", "Award Winning"),
        ("trending", "Trending", "Trending Now"),
        ("new_releases", "NewReleases", "New Releases"),
        ("essentials", "Essentials", "Timeless Hits"),
    ];

    private string? _echoDiscoverActiveGenre;
    private string? _echoDiscoverActiveTemplate;
    private string? _echoDiscoverBadgeSignature;
    private ToggleButton[] _echoDiscoverGenreButtons = [];
    private ToggleButton[] _echoDiscoverTemplateButtons = [];

    private Control[] RegisterEchoDiscoverCommands()
    {
        if (!_unified) return [];

        EchoSubModeBar.Visibility = Visibility.Visible;
        EchoDlFolderInput.Text = EchoPlaylistDownloadManager.LoadDownloadsRoot(_profilePath);

        Add("EchoLibraryTab", () => OpenEchoSubMode(EchoSubMode.Library), () => _unified && !_closing && !StudioModalOrWork);
        Add("EchoDiscoverTab", () => OpenEchoSubMode(EchoSubMode.Discover), () => _unified && !_closing && !StudioModalOrWork);
        Add("EchoDownloadsTab", () => OpenEchoSubMode(EchoSubMode.Downloads), () => _unified && !_closing && !StudioModalOrWork);

        Add("EchoDiscoverRefresh", () => _ = RefreshEchoDiscoverAsync(forceRefresh: true), () => _unified && !_closing);
        Add("EchoDiscoverSearch", () => _ = SearchEchoDiscoverAsync(), () => _unified && !_closing);
        Add("EchoDiscoverEngineSetup", () => _ = InstallOrVerifyEchoEngineAsync(), () => _unified && !_closing);
        Add("EchoDiscoverFormats", () => _ = ShowEchoDownloadFormatDialogAsync(), () => _unified && !_closing && !_modalDialogOpen && EchoDiscoverTracksList.SelectedItem is EchoCatalogTrack);
        Add("EchoDiscoverSources", () => _ = ShowEchoSelfHostedSourcesDialogAsync(), () => _unified && !_closing && !_modalDialogOpen);
        Add("EchoDiscoverDownloadPlaylist", DownloadSelectedDiscoverPlaylist, () => _unified && !_closing && EchoDiscoverPlaylistsList.SelectedItem is EchoCuratedPlaylist);
        Add("EchoDiscoverDownloadTrack", DownloadSelectedDiscoverTrack, () => _unified && !_closing && EchoDiscoverTracksList.SelectedItem is EchoCatalogTrack);
        Add("EchoDiscoverPreviewTrack", () => _ = PreviewOrPlayDiscoverTrackAsync(), () => _unified && !_closing && EchoDiscoverTracksList.SelectedItem is EchoCatalogTrack);
        Add("EchoDiscoverExportM3u", ExportSelectedDiscoverPlaylistM3u, () => _unified && !_closing && EchoDiscoverPlaylistsList.SelectedItem is EchoCuratedPlaylist);

        Add("EchoDlBrowseFolder", () => _ = BrowseEchoDownloadsFolderAsync(), () => _unified && !_closing);
        Add("EchoDlPauseAll", () => { EnsureEchoDownloadManager().PauseAll(); RefreshEchoDownloadsView(); }, () => _unified && !_closing);
        Add("EchoDlResumeAll", () => { EnsureEchoDownloadManager().ResumeAll(); RefreshEchoDownloadsView(); }, () => _unified && !_closing);
        Add("EchoDlRetry", () => { EnsureEchoDownloadManager().RetryFailed(); RefreshEchoDownloadsView(); }, () => _unified && !_closing);
        Add("EchoDlClearDone", () => { EnsureEchoDownloadManager().ClearCompleted(); RefreshEchoDownloadsView(); }, () => _unified && !_closing);
        Add("EchoDlOpenLibrary", OpenDownloadedInEchoLibrary, () => _unified && !_closing && CanOpenDownloadedInEcho());

        // Per-job download actions (Android per-track actions parity).
        Add("EchoDlPauseSelected", () => ActOnSelectedEchoDownloadJob(static (mgr, job) => mgr.PauseJob(job.JobId)),
            () => _unified && !_closing && EchoDownloadsList.SelectedItem is EchoDownloadJob j1 &&
                  j1.Status is EchoDownloadJobStatus.Queued or EchoDownloadJobStatus.Downloading or EchoDownloadJobStatus.Transcoding or EchoDownloadJobStatus.Tagging);
        Add("EchoDlResumeSelected", () => ActOnSelectedEchoDownloadJob(static (mgr, job) => mgr.ResumeJob(job.JobId)),
            () => _unified && !_closing && EchoDownloadsList.SelectedItem is EchoDownloadJob j2 &&
                  j2.Status == EchoDownloadJobStatus.Paused);
        Add("EchoDlRetrySelected", () => ActOnSelectedEchoDownloadJob(static (mgr, job) => mgr.RetryJob(job.JobId)),
            () => _unified && !_closing && EchoDownloadsList.SelectedItem is EchoDownloadJob j3 &&
                  j3.Status is EchoDownloadJobStatus.Failed or EchoDownloadJobStatus.Cancelled);
        Add("EchoDlRemoveSelected", () => ActOnSelectedEchoDownloadJob(static (mgr, job) => mgr.RemoveJob(job.JobId)),
            () => _unified && !_closing && EchoDownloadsList.SelectedItem is EchoDownloadJob j4 &&
                  j4.Status is EchoDownloadJobStatus.Failed or EchoDownloadJobStatus.Cancelled or EchoDownloadJobStatus.Paused);
        Add("EchoDlPlaySelected", () => _ = PlaySelectedEchoDownloadAsync(),
            () => _unified && !_closing && EchoDownloadsList.SelectedItem is EchoDownloadJob j5 &&
                  j5.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting &&
                  File.Exists(j5.DestinationPath));
        Add("EchoDlAddToPlaylist", () => _ = AddSelectedDownloadToPlaylistAsync(),
            () => _unified && !_closing && !_modalDialogOpen && EchoDownloadsList.SelectedItem is EchoDownloadJob j6 &&
                  !j6.IsVideo &&
                  j6.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting &&
                  File.Exists(j6.DestinationPath) &&
                  !VideoItem.IsVideoPath(j6.DestinationPath));

        _echoDiscoverGenreButtons =
        [
            EchoGenreElectronicBtn, EchoGenreRockBtn, EchoGenrePopBtn, EchoGenreJazzBtn,
            EchoGenreClassicalBtn, EchoGenreAmbientBtn, EchoGenreLatinBtn, EchoGenreAfrobeatsBtn,
            EchoGenreAmapianoBtn, EchoGenreHipHopBtn,
        ];
        _echoDiscoverTemplateButtons =
        [
            EchoTemplateBestOfBtn, EchoTemplateTopYearBtn, EchoTemplateAwardsBtn,
            EchoTemplateTrendingBtn, EchoTemplateNewReleasesBtn, EchoTemplateEssentialsBtn,
        ];
        foreach (var (label, suffix) in EchoDiscoverGenres)
        {
            var capturedLabel = label;
            Add($"EchoDiscoverGenre_{suffix}", () => _ = SelectEchoDiscoverGenreAsync(capturedLabel), () => _unified && !_closing);
        }
        foreach (var (key, suffix, _) in EchoDiscoverTemplates)
        {
            var capturedKey = key;
            Add($"EchoDiscoverTemplate_{suffix}", () => _ = SelectEchoDiscoverTemplateAsync(capturedKey), () => _unified && !_closing);
        }

        UpdateEchoEngineButtonState();

        return
        [
            EchoModeLibraryBtn, EchoModeDiscoverBtn, EchoModeDownloadsBtn,
            EchoDiscoverRefreshBtn, EchoDiscoverSearchBtn, EchoDiscoverEngineBtn, EchoDiscoverFormatsBtn,
            EchoDiscoverSourcesBtn, EchoDiscoverDownloadPlaylistBtn,
            EchoDiscoverDownloadTrackBtn, EchoDiscoverPreviewBtn, EchoDiscoverExportM3uBtn,
            EchoDlBrowseFolderBtn, EchoDlPauseAllBtn, EchoDlResumeAllBtn, EchoDlRetryBtn,
            EchoDlClearDoneBtn, EchoDlOpenLibraryBtn,
            EchoDlPauseSelectedBtn, EchoDlResumeSelectedBtn, EchoDlRetrySelectedBtn, EchoDlRemoveSelectedBtn, EchoDlPlaySelectedBtn,
            .. _echoDiscoverGenreButtons, .. _echoDiscoverTemplateButtons,
        ];
    }

    private EchoPlaylistDownloadManager EnsureEchoDownloadManager()
    {
        if (_echoDownloadManager is not null) return _echoDownloadManager;
        var mgr = new EchoPlaylistDownloadManager(_profilePath, maxConcurrency: 2);
        mgr.JobChanged += job =>
        {
            ScheduleEchoDlRefresh();
            if (job.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting &&
                !string.IsNullOrWhiteSpace(job.DestinationPath) &&
                File.Exists(job.DestinationPath))
            {
                var path = job.DestinationPath;
                if (!job.IsVideo)
                {
                    DispatcherQueue.TryEnqueue(() =>
                    {
                        if (_closing) return;
                        _ = SyncDownloadedAudioTracksIntoLibraryAsync([path]);
                    });
                }
                else
                {
                    DispatcherQueue.TryEnqueue(() =>
                    {
                        if (_closing || _videoCollection is null || _videoUserPickedCustomFolder) return;
                        _ = LoadVideosAsync(_videoCollection.Root, SelectedVideo?.Path ?? path, _lifetime.Token);
                    });
                }
            }
        };
        mgr.PlaylistCompletedOrUpdated += (title, folder, m3uPath, tracks) =>
            DispatcherQueue.TryEnqueue(() => OnEchoDownloadPlaylistUpdated(title, folder, m3uPath, tracks));
        mgr.ExistingInLibraryResolver = FindInEchoLibrary;
        _echoDownloadManager = mgr;
        mgr.ResumePendingFromJournal();
        return mgr;
    }

    private HttpClient EnsureEchoDiscoverHttp()
    {
        if (_echoDiscoverHttp is not null) return _echoDiscoverHttp;
        _echoDiscoverHttp = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        _echoDiscoverHttp.DefaultRequestHeaders.UserAgent.ParseAdd("Makaw-EchoDiscover/3.15.0");
        return _echoDiscoverHttp;
    }

    private void ScheduleEchoDlRefresh()
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_closing) return;
            RefreshEchoDownloadsBadge();
            if (_echoSubMode == EchoSubMode.Library) return;
            if (_echoDlUiRefreshTimer is null)
            {
                _echoDlUiRefreshTimer = DispatcherQueue.CreateTimer();
                _echoDlUiRefreshTimer.Interval = TimeSpan.FromMilliseconds(180);
                _echoDlUiRefreshTimer.IsRepeating = false;
                _echoDlUiRefreshTimer.Tick += (_, _) =>
                {
                    if (_closing) return;
                    if (_echoSubMode == EchoSubMode.Downloads) RefreshEchoDownloadsView();
                    else if (_echoSubMode == EchoSubMode.Discover) RefreshEchoDiscoverDownloadedBadges();
                };
            }
            if (!_echoDlUiRefreshTimer.IsRunning) _echoDlUiRefreshTimer.Start();
        });
    }

    private string? FindInEchoLibrary(EchoCatalogTrack track)
    {
        var tracks = _musicCollection?.Tracks;
        if (tracks is null || tracks.Count == 0) return null;
        if (!string.IsNullOrWhiteSpace(track.ResolvedLocalPath) && File.Exists(track.ResolvedLocalPath))
            return track.ResolvedLocalPath;
        var key = EchoLibraryResolver.NormalizeMatchKey(track.Artist, track.Title);
        foreach (var t in tracks)
        {
            if (string.Equals(EchoLibraryResolver.NormalizeMatchKey(t.Artist, t.Title), key, StringComparison.OrdinalIgnoreCase) &&
                File.Exists(t.Path))
                return t.Path;
        }
        return null;
    }

    private IReadOnlyList<EchoCuratedPlaylist> BuildEchoLocalCharts(string region)
    {
        var tracks = _musicCollection?.Tracks ?? [];
        if (tracks.Count == 0) return [];
        EnsureMusicStatsLoaded();
        var playCounts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        var lastPlayed = new Dictionary<string, DateTimeOffset>(StringComparer.OrdinalIgnoreCase);
        foreach (var (path, entry) in _musicPlayStats)
        {
            playCounts[path] = entry.PlayCount;
            if (DateTimeOffset.TryParse(entry.LastPlayedUtc, System.Globalization.CultureInfo.InvariantCulture,
                    System.Globalization.DateTimeStyles.RoundtripKind, out var parsed))
                lastPlayed[path] = parsed;
        }
        HashSet<string>? favorites = null;
        if (_musicPlaylists.TryGetValue("Favorites", out var favPaths) && favPaths.Count > 0)
            favorites = new HashSet<string>(favPaths, StringComparer.OrdinalIgnoreCase);
        return EchoLocalCharts.Build(tracks, playCounts, lastPlayed, favorites, region);
    }

    private CancellationTokenSource NewEchoDiscoverFetchCts()
    {
        _echoDiscoverFetchCts?.Cancel();
        _echoDiscoverFetchCts?.Dispose();
        var cts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        _echoDiscoverFetchCts = cts;
        return cts;
    }

    private void ClearEchoDiscoverModes()
    {
        _echoDiscoverActiveGenre = null;
        _echoDiscoverActiveTemplate = null;
        foreach (var btn in _echoDiscoverGenreButtons) btn.IsChecked = false;
        foreach (var btn in _echoDiscoverTemplateButtons) btn.IsChecked = false;
    }

    private void SyncEchoDiscoverChipChecks()
    {
        for (var i = 0; i < _echoDiscoverGenreButtons.Length && i < EchoDiscoverGenres.Length; i++)
            _echoDiscoverGenreButtons[i].IsChecked = string.Equals(_echoDiscoverActiveGenre, EchoDiscoverGenres[i].Label, StringComparison.OrdinalIgnoreCase);
        for (var i = 0; i < _echoDiscoverTemplateButtons.Length && i < EchoDiscoverTemplates.Length; i++)
            _echoDiscoverTemplateButtons[i].IsChecked = string.Equals(_echoDiscoverActiveTemplate, EchoDiscoverTemplates[i].Key, StringComparison.OrdinalIgnoreCase);
    }

    private async Task SelectEchoDiscoverGenreAsync(string label)
    {
        if (string.Equals(_echoDiscoverActiveGenre, label, StringComparison.OrdinalIgnoreCase))
        {
            _echoDiscoverActiveGenre = null;
            SyncEchoDiscoverChipChecks();
            await RefreshEchoDiscoverAsync(forceRefresh: false);
            return;
        }
        _echoDiscoverActiveGenre = label;
        _echoDiscoverActiveTemplate = null;
        SyncEchoDiscoverChipChecks();
        EchoDiscoverSearchBox.Text = "";
        var cts = NewEchoDiscoverFetchCts();
        var region = SelectedDiscoverRegion();
        EchoDiscoverStatusText.Text = $"Loading {label} full tracks…";
        try
        {
            var playlists = await EchoDiscoverCatalogService.FetchGenrePlaylistsAsync(
                label, region, _musicCollection?.Tracks ?? [],
                _echoDownloadManager?.CompletedTrackIds(), _echoDownloadManager?.CompletedDownloadsByKey(),
                EnsureEchoDiscoverHttp(), cts.Token);
            if (cts.IsCancellationRequested || _closing) return;
            _echoDiscoverAllPlaylists = playlists;
            if (!string.Equals(SelectedDiscoverCategory(), "All", StringComparison.OrdinalIgnoreCase))
                EchoDiscoverCategoryCombo.SelectedIndex = 0;
            ApplyEchoDiscoverCategoryFilter();
            EchoDiscoverStatusText.Text = playlists.Count > 0
                ? $"{label} · {playlists.Count} playlists ({playlists.Sum(p => p.Tracks.Count)} tracks)"
                : $"No {label} tracks right now. Check your connection and refresh.";
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            if (!_closing) EchoDiscoverStatusText.Text = $"Could not load {label}: {ex.Message}";
        }
    }

    private async Task SelectEchoDiscoverTemplateAsync(string templateKey)
    {
        if (string.Equals(_echoDiscoverActiveTemplate, templateKey, StringComparison.OrdinalIgnoreCase))
        {
            _echoDiscoverActiveTemplate = null;
            SyncEchoDiscoverChipChecks();
            await RefreshEchoDiscoverAsync(forceRefresh: false);
            return;
        }
        _echoDiscoverActiveTemplate = templateKey;
        _echoDiscoverActiveGenre = null;
        SyncEchoDiscoverChipChecks();
        EchoDiscoverSearchBox.Text = "";
        var cts = NewEchoDiscoverFetchCts();
        var region = SelectedDiscoverRegion();
        var templateLabel = EchoDiscoverTemplates.FirstOrDefault(t => t.Key == templateKey).Label ?? templateKey;
        EchoDiscoverStatusText.Text = $"Loading {templateLabel} playlists…";
        try
        {
            var playlists = await EchoDiscoverCatalogService.FetchPlaylistTemplateAsync(
                templateKey, region, _musicCollection?.Tracks ?? [],
                _echoDownloadManager?.CompletedTrackIds(), _echoDownloadManager?.CompletedDownloadsByKey(),
                EnsureEchoDiscoverHttp(), cts.Token);
            if (cts.IsCancellationRequested || _closing) return;
            _echoDiscoverAllPlaylists = playlists;
            if (!string.Equals(SelectedDiscoverCategory(), "All", StringComparison.OrdinalIgnoreCase))
                EchoDiscoverCategoryCombo.SelectedIndex = 0;
            ApplyEchoDiscoverCategoryFilter();
            EchoDiscoverStatusText.Text = playlists.Count > 0
                ? $"{templateLabel} · {playlists.Count} playlists ({playlists.Sum(p => p.Tracks.Count)} tracks)"
                : $"No {templateLabel} playlists right now. Check your connection and refresh.";
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            if (!_closing) EchoDiscoverStatusText.Text = $"Could not load {templateLabel}: {ex.Message}";
        }
    }

    private void ActOnSelectedEchoDownloadJob(Action<EchoPlaylistDownloadManager, EchoDownloadJob> action)
    {
        if (EchoDownloadsList.SelectedItem is not EchoDownloadJob job) return;
        action(EnsureEchoDownloadManager(), job);
        RefreshEchoDownloadsView();
        RefreshEchoDownloadsBadge();
        RefreshCommands();
    }

    private void OnEchoDownloadsSelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized) return;
        RefreshCommands();
    }

    private void RefreshEchoDiscoverDownloadedBadges()
    {
        if (_echoDiscoverAllPlaylists.Count == 0 || _echoDownloadManager is null) return;
        var completedIds = _echoDownloadManager.CompletedTrackIds();
        var byKey = _echoDownloadManager.CompletedDownloadsByKey();
        // Anti-shake guard: download progress ticks fire every ~220 ms, but
        // badges only change when the completed/skipped set changes.
        // Re-resolving + resetting ItemsSource on every tick rebuilt both
        // lists and reset scroll/selection, making the page vibrate while
        // downloading. Skip the rebuild entirely when nothing changed.
        var signature = string.Join(",", completedIds.OrderBy(static id => id, StringComparer.OrdinalIgnoreCase)) +
                        "|" + string.Join(",", byKey.OrderBy(static kv => kv.Key, StringComparer.OrdinalIgnoreCase).Select(static kv => kv.Key + "=" + kv.Value));
        if (string.Equals(signature, _echoDiscoverBadgeSignature, StringComparison.Ordinal)) return;
        _echoDiscoverBadgeSignature = signature;
        _echoDiscoverAllPlaylists = EchoLibraryResolver.ResolvePlaylists(
            _echoDiscoverAllPlaylists,
            _musicCollection?.Tracks ?? [],
            completedIds,
            byKey);
        ApplyEchoDiscoverCategoryFilter();
    }

    private void OpenEchoSubMode(EchoSubMode mode)
    {
        if (!_unified) return;
        _mediaSection = MediaSection.Music;
        _echoStageOpen = false;
        if (_panel != ShellPanel.Music) ShowPanel(ShellPanel.Music);
        else UpdateMediaSurface();
        SetEchoSubMode(mode);
    }

    private void SetEchoSubMode(EchoSubMode mode)
    {
        _echoSubMode = mode;
        EchoModeLibraryBtn.IsChecked = mode == EchoSubMode.Library;
        EchoModeDiscoverBtn.IsChecked = mode == EchoSubMode.Discover;
        EchoModeDownloadsBtn.IsChecked = mode == EchoSubMode.Downloads;

        MusicLibraryToolbar.Visibility = mode == EchoSubMode.Library ? Visibility.Visible : Visibility.Collapsed;
        MusicLibraryBody.Visibility = mode == EchoSubMode.Library ? Visibility.Visible : Visibility.Collapsed;
        if (mode == EchoSubMode.Library)
        {
            EnsureMediaLibraryPopulated(MediaSection.Music);
            if (_echoDownloadManager is { } dlMgr)
            {
                var readyAudio = dlMgr.CompletedAudioFiles();
                if (readyAudio.Count > 0) _ = SyncDownloadedAudioTracksIntoLibraryAsync(readyAudio);
            }
            RebuildMusicMixShelf();
        }
        else
            MusicMixShelfScroll.Visibility = Visibility.Collapsed;

        EchoDiscoverView.Visibility = mode == EchoSubMode.Discover ? Visibility.Visible : Visibility.Collapsed;
        EchoDownloadsView.Visibility = mode == EchoSubMode.Downloads ? Visibility.Visible : Visibility.Collapsed;

        if (mode == EchoSubMode.Discover && !_echoDiscoverLoadedOnce)
        {
            _echoDiscoverLoadedOnce = true;
            _ = RefreshEchoDiscoverAsync(forceRefresh: false);
        }
        else if (mode == EchoSubMode.Downloads)
        {
            RefreshEchoDownloadsView();
        }
        RefreshCommands();
    }

    private void OnEchoDiscoverFilterChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized || !_unified) return;
        if (ReferenceEquals(sender, EchoDiscoverRegionCombo))
        {
            // Region change keeps an active playlist template (Android
            // parity) but clears any genre section.
            _echoDiscoverActiveGenre = null;
            SyncEchoDiscoverChipChecks();
            _ = RefreshEchoDiscoverAsync(forceRefresh: false);
        }
        else
            ApplyEchoDiscoverCategoryFilter();
    }

    private void OnEchoDiscoverOfflineToggled(object sender, RoutedEventArgs e)
    {
        if (!_initialized || !_unified) return;
        var offline = EchoDiscoverOfflineToggle.IsChecked == true;
        EnsureEchoDownloadManager().SetOfflineMode(offline);
        ClearEchoDiscoverModes();
        _ = RefreshEchoDiscoverAsync(forceRefresh: false);
    }

    private void OnEchoDlBitrateChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized || EchoDlBitrateCombo.SelectedItem is not ComboBoxItem item) return;
        if (int.TryParse(item.Tag?.ToString(), out var kbps) && kbps > 0)
            _echoTargetBitrateKbps = kbps;
    }

    private string SelectedDiscoverRegion() =>
        (EchoDiscoverRegionCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "Global";

    private string SelectedDiscoverCategory() =>
        (EchoDiscoverCategoryCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "All";

    private async Task RefreshEchoDiscoverAsync(bool forceRefresh)
    {
        // Refresh re-runs the active mode (Android _reload parity): template
        // or genre sections refetch instead of falling back to charts.
        if (_echoDiscoverActiveTemplate is { } activeTemplate)
        {
            var key = activeTemplate;
            _echoDiscoverActiveTemplate = null;
            await SelectEchoDiscoverTemplateAsync(key);
            return;
        }
        if (_echoDiscoverActiveGenre is { } activeGenre)
        {
            var label = activeGenre;
            _echoDiscoverActiveGenre = null;
            await SelectEchoDiscoverGenreAsync(label);
            return;
        }

        var cts = NewEchoDiscoverFetchCts();

        var region = SelectedDiscoverRegion();
        var offline = EchoDiscoverOfflineToggle.IsChecked == true;
        EchoDiscoverStatusText.Text = offline
            ? $"Loading offline & cached charts ({region})…"
            : $"Fetching charts & free MP3 catalogs ({region})…";

        try
        {
            var localTracks = _musicCollection?.Tracks ?? [];
            var dlIds = _echoDownloadManager?.CompletedTrackIds();
            var dlByKey = _echoDownloadManager?.CompletedDownloadsByKey();
            // Local-library charts (Most Played / Recently Played / Favorites)
            // replace the static offline collections when present.
            var localCharts = BuildEchoLocalCharts(region);
            var (playlists, summary, _) = await EchoDiscoverCatalogService.FetchAllAsync(
                _profilePath,
                region,
                offline,
                forceRefresh,
                localTracks,
                dlIds,
                EnsureEchoDiscoverHttp(),
                cts.Token,
                localCharts.Count > 0 ? localCharts : null,
                dlByKey);

            if (cts.IsCancellationRequested || _closing) return;
            _echoDiscoverAllPlaylists = playlists;
            ApplyEchoDiscoverCategoryFilter();
            EchoDiscoverStatusText.Text = summary;
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            if (!_closing) EchoDiscoverStatusText.Text = $"Could not load charts: {ex.Message}";
        }
    }

    private void ApplyEchoDiscoverCategoryFilter()
    {
        var category = SelectedDiscoverCategory();
        var selectedId = (EchoDiscoverPlaylistsList.SelectedItem as EchoCuratedPlaylist)?.Id;
        var filtered = string.Equals(category, "All", StringComparison.OrdinalIgnoreCase)
            ? _echoDiscoverAllPlaylists
            : _echoDiscoverAllPlaylists.Where(p => string.Equals(p.Category, category, StringComparison.OrdinalIgnoreCase)).ToArray();

        _echoDiscoverVisiblePlaylists = filtered;
        EchoDiscoverPlaylistsList.ItemsSource = filtered;
        var match = filtered.FirstOrDefault(p => string.Equals(p.Id, selectedId, StringComparison.OrdinalIgnoreCase)) ?? filtered.FirstOrDefault();
        EchoDiscoverPlaylistsList.SelectedItem = match;
        UpdateSelectedDiscoverPlaylistDetails();
        RefreshCommands();
    }

    private void OnEchoDiscoverPlaylistSelected(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized) return;
        UpdateSelectedDiscoverPlaylistDetails();
        RefreshCommands();
    }

    private void OnEchoDiscoverTrackSelected(object sender, SelectionChangedEventArgs e)
    {
        if (!_initialized) return;
        RefreshCommands();
    }

    private void OnEchoDiscoverTrackDoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (_initialized && EchoDiscoverTracksList.SelectedItem is EchoCatalogTrack)
            _ = PreviewOrPlayDiscoverTrackAsync();
    }

    private void UpdateSelectedDiscoverPlaylistDetails()
    {
        if (EchoDiscoverPlaylistsList.SelectedItem is not EchoCuratedPlaylist pl)
        {
            EchoDiscoverHeroTitle.Text = "Select a playlist or chart";
            EchoDiscoverHeroMeta.Text = "Browse Trending, Free MP3 (CC), Afrobeats, Lo-Fi, Electronic, Classical, or Self-Hosted sources.";
            EchoDiscoverTracksList.ItemsSource = Array.Empty<EchoCatalogTrack>();
            return;
        }

        EchoDiscoverHeroTitle.Text = pl.Title;
        var inLib = pl.Tracks.Count(t => t.IsInLocalLibrary);
        EchoDiscoverHeroMeta.Text = $"{pl.Subtitle} · {pl.Tracks.Count} tracks · {inLib} in Library · {pl.DownloadableCount} downloadable MP3";
        // Preserve the user's track selection across rebuilds (download
        // badge refreshes) instead of snapping back to the first track,
        // which made the list jump/shake while downloads were running.
        var previousTrackId = (EchoDiscoverTracksList.SelectedItem as EchoCatalogTrack)?.Id;
        EchoDiscoverTracksList.ItemsSource = pl.Tracks;
        var restoreIndex = previousTrackId is not null
            ? pl.Tracks.ToList().FindIndex(t => string.Equals(t.Id, previousTrackId, StringComparison.OrdinalIgnoreCase))
            : -1;
        if (restoreIndex >= 0)
            EchoDiscoverTracksList.SelectedIndex = restoreIndex;
        else if (pl.Tracks.Count > 0)
            EchoDiscoverTracksList.SelectedIndex = 0;
    }

    private void OnEchoDiscoverSearchKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Enter)
        {
            e.Handled = true;
            _ = SearchEchoDiscoverAsync();
        }
    }

    private void UpdateEchoEngineButtonState()
    {
        if (EchoDiscoverEngineIcon is null || EchoDiscoverEngineLabel is null) return;
        var hasYt = MediaEngineLocator.IsYtDlpAvailable;
        var hasFf = MediaEngineLocator.IsFfmpegAvailable;
        EchoDiscoverEngineIcon.Glyph = hasYt ? "\uE945" : "\uE896";
        EchoDiscoverEngineLabel.Text = hasYt && hasFf
            ? "Engine Ready"
            : (hasYt ? "yt-dlp (No FFmpeg)" : "Install Engine");
    }

    private async Task InstallOrVerifyEchoEngineAsync()
    {
        EchoDiscoverStatusText.Text = "Checking / installing Media Engine (yt-dlp + FFmpeg)…";
        var (ok, msg) = await MediaEngineLocator.InstallOrUpdateYtDlpAsync(EnsureEchoDiscoverHttp(), _lifetime.Token);
        if (_closing) return;
        UpdateEchoEngineButtonState();
        EchoDiscoverStatusText.Text = msg;
        ShowMakawToast(msg);
        if (ok) await RefreshEchoDiscoverAsync(forceRefresh: false);
    }

    private async Task SearchEchoDiscoverAsync()
    {
        var query = (EchoDiscoverSearchBox.Text ?? "").Trim();
        if (string.IsNullOrEmpty(query))
        {
            EchoDiscoverSearchBox.Focus(FocusState.Programmatic);
            EchoDiscoverStatusText.Text = "Enter a song, artist, or YouTube URL to search.";
            return;
        }

        ClearEchoDiscoverModes();
        var cts = NewEchoDiscoverFetchCts();
        var region = SelectedDiscoverRegion();
        EchoDiscoverStatusText.Text = $"Searching YouTube, Deezer, Audius & Apple for “{query}”…";

        try
        {
            var found = await YouTubeCuratedCatalogProvider.SearchLiveAsync(query, region, EnsureEchoDiscoverHttp(), cts.Token);
            if (cts.IsCancellationRequested || _closing) return;
            if (found is null || found.Tracks.Count == 0)
            {
                EchoDiscoverStatusText.Text = $"No tracks found for “{query}”. Try artist + song title.";
                return;
            }

            var resolved = EchoLibraryResolver.ResolvePlaylists(
                [found],
                _musicCollection?.Tracks ?? [],
                _echoDownloadManager?.CompletedTrackIds(),
                _echoDownloadManager?.CompletedDownloadsByKey());

            var combined = resolved
                .Concat(_echoDiscoverAllPlaylists.Where(p => !p.Id.StartsWith("search-", StringComparison.OrdinalIgnoreCase)))
                .ToArray();
            _echoDiscoverAllPlaylists = combined;
            if (!string.Equals(SelectedDiscoverCategory(), "All", StringComparison.OrdinalIgnoreCase))
            {
                EchoDiscoverCategoryCombo.SelectedIndex = 0;
            }
            ApplyEchoDiscoverCategoryFilter();
            EchoDiscoverPlaylistsList.SelectedItem = resolved[0];
            EchoDiscoverStatusText.Text = $"Found {found.Tracks.Count} playable/downloadable track(s) for “{query}”";
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            if (!_closing) EchoDiscoverStatusText.Text = $"Search failed: {ex.Message}";
        }
    }

    private async Task ShowEchoDownloadFormatDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        if (EchoDiscoverPlaylistsList.SelectedItem is not EchoCuratedPlaylist pl ||
            EchoDiscoverTracksList.SelectedItem is not EchoCatalogTrack track) return;

        var panel = new StackPanel { Spacing = 8, MinWidth = 440 };
        panel.Children.Add(new TextBlock
        {
            Text = $"{track.Title} — {track.Artist} ({track.DurationLabel})",
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap,
        });

        EchoDownloadFormatOption selectedFormat = EchoDownloadFormatOption.Presets[1]; // Classic MP3 (160K) default
        string? lastSection = null;
        foreach (var fmt in EchoDownloadFormatOption.Presets)
        {
            if (fmt.Section != lastSection)
            {
                lastSection = fmt.Section;
                panel.Children.Add(new TextBlock
                {
                    Text = fmt.Section,
                    FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                    FontSize = 13,
                    Margin = new Thickness(0, 6, 0, 2),
                });
            }
            var captured = fmt;
            var rb = new RadioButton
            {
                GroupName = "EchoFormatGroup",
                IsChecked = captured.Id == selectedFormat.Id,
                Content = $"{captured.Title}  ·  {captured.EstimateSizeLabel(track.DurationSeconds)}\n{captured.Subtitle}",
            };
            AutomationProperties.SetAutomationId(rb, $"EchoFmt_{captured.Id}");
            rb.Checked += (_, _) => selectedFormat = captured;
            panel.Children.Add(rb);
        }

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Choose Download Format & Quality",
            Content = new ScrollViewer { MaxHeight = 440, Content = panel },
            PrimaryButtonText = "Download",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "EchoDownloadFormatsDialog");

        ContentDialogResult res;
        _modalDialogOpen = true;
        try { res = await dlg.ShowAsync(); }
        finally { _modalDialogOpen = false; }

        if (res != ContentDialogResult.Primary) return;

        var idx = pl.Tracks.ToList().FindIndex(t => string.Equals(t.Id, track.Id, StringComparison.OrdinalIgnoreCase));
        var mgr = EnsureEchoDownloadManager();
        // MP3 and MP4 singles alike land directly in the chosen downloads
        // folder (flat layout) — no separate Videos detour.
        var rootFolder = CurrentDownloadsRoot();
        var (_, msg, _) = mgr.EnqueueTrackWithFormat(pl, track, Math.Max(1, idx + 1), rootFolder, selectedFormat, skipExisting: true);
        RefreshEchoDownloadsBadge();
        RefreshEchoDownloadsView();
        EchoDiscoverStatusText.Text = msg;
        ShowMakawToast(msg);
    }

    /// <summary>Plays a non-library audio file (preview cache / downloads
    /// fallback) through the same Echo machinery as PlaySelectedTrack:
    /// lyrics load, stage sync, EQ profile, dock + transport timer.
    /// Library files should prefer LoadMusicAsync + PlaySelectedTrack.</summary>
    private bool PlayEchoPreviewFile(string path, string title, string artist, string album, string genre, int year, int durationSeconds, bool recordPlay)
    {
        FileStream? file = null;
        try
        {
            if (_activeVideo is not null) CloseVideoPlayer();
            var mime = EchoAudioSniffer.MimeFor(EchoAudioSniffer.SniffFile(path));
            var folder = Path.GetDirectoryName(path) ?? "";
            file = LocalMusicFile.Open(folder, path);
            var keepEchoStage = _unified && _echoStageOpen;
            StopMusicInternal(keepEchoStage);
            _musicPlayer = new MusicPlayer(
                file,
                mime,
                MusicVolume.Value / 100.0,
                title,
                artist,
                album,
                onTogglePlayPause: () => DispatcherQueue.TryEnqueue(() => Execute("MusicToggle")),
                onNext: () => DispatcherQueue.TryEnqueue(() => StepMusicTrack(1)),
                onPrevious: () => DispatcherQueue.TryEnqueue(() => StepMusicTrack(-1)),
                sourcePath: path);
            file = null; // The adapter owns the handle on success.
            _playingTrack = new MusicTrack(path, Path.GetFileName(path), mime, title, artist,
                durationSeconds > 0 ? TimeSpan.FromSeconds(durationSeconds) : null, album, genre, (uint)Math.Max(0, year));
            _musicAutoAdvanced = false;
            MusicNow.Text = string.IsNullOrEmpty(artist) ? title : $"{title} · {artist}";
            ToolTipService.SetToolTip(MusicNow, MusicNow.Text);
            UpdateMusicDockVisibility();
            if (_unified)
            {
                LoadLyricsForTrack(_playingTrack);
                if (recordPlay) RecordEchoTrackPlay(_playingTrack);
                UpdateActiveTrackRowState(path);
                if (_echoStageOpen) SyncEchoNowPlayingStage(_playingTrack);
            }
            _musicPlayer.Play();
            if (_unified && _audioEqProfile.Enabled)
            {
                _ = ApplyEqToActivePlayerAsync();
            }
            if (_musicTimer is null)
            {
                _musicTimer = DispatcherQueue.CreateTimer();
                _musicTimer.Interval = TimeSpan.FromMilliseconds(250);
                _musicTimer.Tick += (_, _) => RefreshMusicPlayback();
            }
            _musicTimer.Start();
            RefreshMusicPlayback();
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException or InvalidOperationException)
        {
            Debug.WriteLine($"Discover preview: {ex.GetType().Name} (0x{ex.HResult:X8})");
            return false;
        }
        finally { file?.Dispose(); }
    }

    private async Task PreviewOrPlayDiscoverTrackAsync()
    {
        if (EchoDiscoverTracksList.SelectedItem is not EchoCatalogTrack track) return;
        if (!string.IsNullOrWhiteSpace(track.ResolvedLocalPath) && File.Exists(track.ResolvedLocalPath))
        {
            // Downloaded video files belong to Cinema, not the Echo player.
            if (VideoItem.IsVideoPath(track.ResolvedLocalPath))
            {
                try { await OpenMediaFileAsync(track.ResolvedLocalPath, _lifetime.Token); }
                catch (Exception ex) when (ex is not OperationCanceledException)
                {
                    EchoDiscoverStatusText.Text = $"Could not play video: {ex.Message}";
                    ShowMakawToast(EchoDiscoverStatusText.Text);
                }
                return;
            }
            var folder = Path.GetDirectoryName(track.ResolvedLocalPath);
            if (!string.IsNullOrEmpty(folder))
            {
                OpenEchoSubMode(EchoSubMode.Library);
                await LoadMusicAsync(folder, track.ResolvedLocalPath, _lifetime.Token);
                if (SelectedTrack is { } selected && string.Equals(selected.Path, track.ResolvedLocalPath, StringComparison.OrdinalIgnoreCase))
                {
                    PlaySelectedTrack();
                    return;
                }
                // Scan didn't surface it (unusual extension): direct Echo playback.
                if (PlayEchoPreviewFile(track.ResolvedLocalPath, track.Title, track.Artist, track.Album, track.Genre, track.Year, track.DurationSeconds, recordPlay: true))
                    return;
            }
        }

        try
        {
            EchoDiscoverStatusText.Text = $"Fetching audio: {track.Title}…";
            var previewDir = Path.Combine(_profilePath, "echo-preview-cache");
            var (localPath, mime, err) = await EchoDiscoverCatalogService.ResolvePlayableAudioAsync(
                track, previewDir, EnsureEchoDiscoverHttp(), _lifetime.Token);
            if (_closing) return;

            if (string.IsNullOrEmpty(localPath) || !File.Exists(localPath))
            {
                var errMsg = err ?? $"No audio stream available for “{track.Title}”.";
                EchoDiscoverStatusText.Text = errMsg;
                ShowMakawToast(errMsg);
                return;
            }

            // Video containers go to Cinema via the established media
            // router; everything else plays in Echo via the shared helper.
            if (VideoItem.IsVideoPath(localPath))
            {
                await OpenMediaFileAsync(localPath, _lifetime.Token);
                EchoDiscoverStatusText.Text = $"Playing video: {track.Title} · {track.Artist}";
                return;
            }
            if (!PlayEchoPreviewFile(localPath, track.Title, track.Artist, track.Album, track.Genre, track.Year, track.DurationSeconds, recordPlay: false))
            {
                EchoDiscoverStatusText.Text = $"Playback unavailable: “{track.Title}” could not be decoded. Try downloading it as MP3 instead.";
                ShowMakawToast(EchoDiscoverStatusText.Text);
                return;
            }
            EchoDiscoverStatusText.Text = $"Playing: {track.Title} · {track.Artist}";
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            EchoDiscoverStatusText.Text = $"Playback unavailable: {ex.Message}";
        }
    }

    private string CurrentDownloadsRoot()
    {
        var raw = EchoDlFolderInput.Text.Trim();
        return string.IsNullOrWhiteSpace(raw) ? EchoPlaylistDownloadManager.DefaultDownloadsRoot : raw;
    }

    private void DownloadSelectedDiscoverPlaylist()
    {
        if (EchoDiscoverPlaylistsList.SelectedItem is not EchoCuratedPlaylist pl) return;
        var mgr = EnsureEchoDownloadManager();
        var (enqueued, nonDl, already) = mgr.EnqueuePlaylist(pl, CurrentDownloadsRoot(), _echoTargetBitrateKbps, skipExisting: true);
        RefreshEchoDownloadsBadge();
        RefreshEchoDownloadsView();

        if (enqueued == 0 && already == 0)
        {
            ShowMakawToast("This chart is preview/metadata-only (commercial rights). Use Sources… or Creative Commons / Free MP3 playlists to download MP3s.");
            EchoDiscoverStatusText.Text = $"“{pl.Title}” has {nonDl} chart-only tracks (no DRM-free MP3 URL).";
            return;
        }

        var msg = $"Queued {enqueued} track(s) from “{pl.Title}” as MP3";
        if (nonDl > 0) msg += $" ({nonDl} chart-only skipped)";
        EchoDiscoverStatusText.Text = msg;
        ShowMakawToast(msg);
    }

    private void DownloadSelectedDiscoverTrack()
    {
        if (EchoDiscoverPlaylistsList.SelectedItem is not EchoCuratedPlaylist pl ||
            EchoDiscoverTracksList.SelectedItem is not EchoCatalogTrack track) return;
        var idx = pl.Tracks.ToList().FindIndex(t => string.Equals(t.Id, track.Id, StringComparison.OrdinalIgnoreCase));
        var mgr = EnsureEchoDownloadManager();
        var (_, msg, _) = mgr.EnqueueTrack(pl, track, Math.Max(1, idx + 1), CurrentDownloadsRoot(), _echoTargetBitrateKbps, skipExisting: true);
        RefreshEchoDownloadsBadge();
        RefreshEchoDownloadsView();
        EchoDiscoverStatusText.Text = msg;
        ShowMakawToast(msg);
    }

    private void ExportSelectedDiscoverPlaylistM3u()
    {
        if (EchoDiscoverPlaylistsList.SelectedItem is not EchoCuratedPlaylist pl) return;
        var matched = pl.Tracks
            .Where(t => !string.IsNullOrWhiteSpace(t.ResolvedLocalPath) && File.Exists(t.ResolvedLocalPath))
            .Select(t => (t.Title, t.Artist, t.DurationSeconds, t.ResolvedLocalPath!))
            .ToArray();
        if (matched.Length == 0)
        {
            ShowMakawToast("No locally matched or downloaded tracks yet for .m3u8 export.");
            return;
        }
        var destDir = Path.Combine(CurrentDownloadsRoot(), EchoPlaylistDownloadManager.SanitizeSegment(pl.Title, "Echo Playlist"));
        var m3uPath = EchoLibraryResolver.WritePlaylistM3u8(destDir, pl.Title, matched);
        RegisterEchoPlaylistEntries(pl.Title, matched.Select(m => m.Item4).ToArray());
        EchoDiscoverStatusText.Text = $"Exported .m3u8 playlist ({matched.Length} tracks) -> {Path.GetFileName(m3uPath)}";
        ShowMakawToast($"Exported {Path.GetFileName(m3uPath)}");
    }

    private async Task BrowseEchoDownloadsFolderAsync()
    {
        try
        {
            var picked = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token);
            if (!string.IsNullOrWhiteSpace(picked))
            {
                EchoDlFolderInput.Text = picked;
                EchoPlaylistDownloadManager.SaveDownloadsRoot(_profilePath, picked);
                if (!_musicUserPickedCustomFolder && _musicCollection is not null)
                    _ = LoadMusicAsync(_musicCollection.Root, SelectedTrack?.Path, _lifetime.Token);
                RefreshCommands();
            }
        }
        catch (Exception ex) when (ex is COMException or UnauthorizedAccessException) { }
    }

    private async Task ShowEchoSelfHostedSourcesDialogAsync()
    {
        if (_modalDialogOpen || Root.XamlRoot is not { } root) return;
        var existing = EchoSelfHostedConfigStore.Load(_profilePath);

        var kindBox = new ComboBox { HorizontalAlignment = HorizontalAlignment.Stretch };
        kindBox.Items.Add(new ComboBoxItem { Content = "Custom Catalog JSON URL", Tag = "CustomJson" });
        kindBox.Items.Add(new ComboBoxItem { Content = "OpenSubsonic / Navidrome Server", Tag = "OpenSubsonic" });
        kindBox.Items.Add(new ComboBoxItem { Content = "Jellyfin Server", Tag = "Jellyfin" });
        kindBox.SelectedIndex = existing?.Kind switch
        {
            "OpenSubsonic" => 1,
            "Jellyfin" => 2,
            _ => 0,
        };
        AutomationProperties.SetAutomationId(kindBox, "EchoSourceKindCombo");

        var customJsonBox = new TextBox
        {
            Header = "Custom Catalog JSON URL (optional)",
            PlaceholderText = "https://example.org/echo-catalog.json",
            Text = existing?.CustomCatalogJsonUrl ?? "",
        };
        AutomationProperties.SetAutomationId(customJsonBox, "EchoSourceCustomJsonInput");

        var serverBox = new TextBox
        {
            Header = "Self-Hosted Server URL (optional)",
            PlaceholderText = "https://navidrome.local:4533",
            Text = existing?.ServerUrl ?? "",
        };
        AutomationProperties.SetAutomationId(serverBox, "EchoSourceServerInput");

        var userBox = new TextBox
        {
            Header = "Username (for OpenSubsonic / Jellyfin)",
            Text = existing?.Username ?? "",
        };
        AutomationProperties.SetAutomationId(userBox, "EchoSourceUserInput");

        var tokenBox = new PasswordBox
        {
            Header = "Password or API Token (DPAPI encrypted on this Windows user)",
            Password = existing?.ApiTokenOrPassword ?? "",
        };
        AutomationProperties.SetAutomationId(tokenBox, "EchoSourceTokenInput");

        var panel = new StackPanel { Spacing = 8, MinWidth = 420 };
        panel.Children.Add(kindBox);
        panel.Children.Add(customJsonBox);
        panel.Children.Add(serverBox);
        panel.Children.Add(userBox);
        panel.Children.Add(tokenBox);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Echo Self-Hosted & Custom Sources",
            Content = panel,
            PrimaryButtonText = "Save & Refresh",
            SecondaryButtonText = "Clear",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "EchoSourcesDialog");

        ContentDialogResult res;
        _modalDialogOpen = true;
        try { res = await dlg.ShowAsync(); }
        finally { _modalDialogOpen = false; }

        if (res == ContentDialogResult.Secondary)
        {
            EchoSelfHostedConfigStore.Clear(_profilePath);
            await RefreshEchoDiscoverAsync(forceRefresh: true);
        }
        else if (res == ContentDialogResult.Primary)
        {
            var kind = (kindBox.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "CustomJson";
            EchoSelfHostedConfigStore.Save(_profilePath, new EchoSelfHostedSourceConfig(
                serverBox.Text.Trim(),
                userBox.Text.Trim(),
                tokenBox.Password,
                kind,
                string.IsNullOrWhiteSpace(customJsonBox.Text) ? null : customJsonBox.Text.Trim()));
            await RefreshEchoDiscoverAsync(forceRefresh: true);
        }
    }

    private static ScrollViewer? FindDescendantScrollViewer(DependencyObject root)
    {
        if (root is ScrollViewer sv) return sv;
        var count = VisualTreeHelper.GetChildrenCount(root);
        for (var i = 0; i < count; i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            var found = FindDescendantScrollViewer(child);
            if (found is not null) return found;
        }
        return null;
    }

    private void RefreshEchoDownloadsBadge()
    {
        if (EchoDownloadsBadgeText is null) return;
        var jobs = _echoDownloadManager?.SnapshotJobs() ?? [];
        var active = jobs.Count(j => j.Status is EchoDownloadJobStatus.Queued or EchoDownloadJobStatus.Downloading or EchoDownloadJobStatus.Transcoding or EchoDownloadJobStatus.Tagging);
        EchoDownloadsBadgeText.Text = active > 0 ? $"Downloads ({active})" : "Downloads";
    }

    private void RefreshEchoDownloadsView()
    {
        var jobs = _echoDownloadManager?.SnapshotJobs() ?? [];
        // Anti-shake: progress ticks refresh this list several times a
        // second. Resetting ItemsSource without restoring selection and
        // scroll offset made the queue vibrate/jump while downloading.
        var selectedJobId = (EchoDownloadsList.SelectedItem as EchoDownloadJob)?.JobId;
        var scrollViewer = FindDescendantScrollViewer(EchoDownloadsList);
        var scrollOffset = scrollViewer?.VerticalOffset ?? 0;
        EchoDownloadsList.ItemsSource = null;
        var orderedJobs = jobs.Reverse().ToArray();
        EchoDownloadsList.ItemsSource = orderedJobs;
        if (selectedJobId is not null)
        {
            var restore = orderedJobs.FirstOrDefault(j => string.Equals(j.JobId, selectedJobId, StringComparison.OrdinalIgnoreCase));
            if (restore is not null) EchoDownloadsList.SelectedItem = restore;
        }
        if (scrollViewer is not null && scrollOffset > 0)
        {
            var offset = scrollOffset;
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                try { scrollViewer.ChangeView(null, offset, null, disableAnimation: true); } catch { }
            });
        }

        if (jobs.Count == 0)
        {
            EchoDlSummaryText.Text = "No MP3 downloads queued yet. Pick a playlist in Discover & Charts.";
        }
        else
        {
            var active = jobs.Count(j => j.Status is EchoDownloadJobStatus.Queued or EchoDownloadJobStatus.Downloading or EchoDownloadJobStatus.Transcoding or EchoDownloadJobStatus.Tagging);
            var done = jobs.Count(j => j.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting);
            var failed = jobs.Count(j => j.Status == EchoDownloadJobStatus.Failed);
            var paused = jobs.Count(j => j.Status == EchoDownloadJobStatus.Paused);
            EchoDlSummaryText.Text = $"{jobs.Count} total · {done} ready · {active} active · {paused} paused · {failed} failed";
        }
        RefreshEchoDownloadsBadge();
        RefreshCommands();
    }

    private void OnEchoDownloadPlaylistUpdated(string playlistTitle, string playlistFolder, string m3u8Path, IReadOnlyList<string> trackPaths)
    {
        if (_closing) return;
        _lastEchoDownloadedFolder = playlistFolder;
        _lastEchoDownloadedFirstTrack = trackPaths.FirstOrDefault();
        RegisterEchoPlaylistEntries(playlistTitle, trackPaths);
        _ = SyncDownloadedAudioTracksIntoLibraryAsync(trackPaths);
        if (_echoSubMode == EchoSubMode.Downloads) RefreshEchoDownloadsView();
        else RefreshEchoDownloadsBadge();

        // Refresh availability badges if Discover is open (signature-guarded
        // so repeated playlist updates don't rebuild the lists each time).
        RefreshEchoDiscoverDownloadedBadges();
    }

    private async Task AddSelectedDownloadToPlaylistAsync()
    {
        if (EchoDownloadsList.SelectedItem is not EchoDownloadJob job ||
            string.IsNullOrWhiteSpace(job.DestinationPath) ||
            !File.Exists(job.DestinationPath)) return;
        var track = await Task.Run(
            () => MusicLibrary.ReadSingleTrackAsync(job.DestinationPath, job.DestinationFolder, _lifetime.Token),
            _lifetime.Token);
        if (track is not null && !_closing)
        {
            await SyncDownloadedAudioTracksIntoLibraryAsync([job.DestinationPath]);
            await PromptAddSelectedToPlaylistAsync([track]);
        }
    }

    private void RegisterEchoPlaylistEntries(string playlistTitle, IReadOnlyList<string> trackPaths)
    {
        if (trackPaths.Count == 0) return;
        EnsurePlaylistsLoaded();
        if (!_musicPlaylists.TryGetValue(playlistTitle, out var list))
        {
            list = [];
            _musicPlaylists[playlistTitle] = list;
        }
        foreach (var path in trackPaths)
        {
            if (!list.Any(p => string.Equals(p, path, StringComparison.OrdinalIgnoreCase)))
                list.Add(path);
        }
        SavePlaylists();
        RefreshPlaylistCombo();
        RebuildMusicMixShelf();
    }

    private bool CanOpenDownloadedInEcho()
    {
        if (!string.IsNullOrEmpty(_lastEchoDownloadedFolder) && Directory.Exists(_lastEchoDownloadedFolder))
            return true;
        var jobs = _echoDownloadManager?.SnapshotJobs() ?? [];
        return jobs.Any(j => j.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting &&
                             File.Exists(j.DestinationPath));
    }

    private async Task PlaySelectedEchoDownloadAsync()
    {
        if (EchoDownloadsList.SelectedItem is EchoDownloadJob job)
            await PlayEchoDownloadJobAsync(job);
    }

    private void OnEchoDownloadsDoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (e.OriginalSource is FrameworkElement { DataContext: EchoDownloadJob job })
            _ = PlayEchoDownloadJobAsync(job);
    }

    /// <summary>Plays one completed download through the established Echo /
    /// Cinema paths (Android Downloads tap-to-play parity): video files go
    /// to Cinema, audio files load into the Echo library and play selected,
    /// with the shared preview player as fallback for unscanned files.</summary>
    private async Task PlayEchoDownloadJobAsync(EchoDownloadJob job)
    {
        var path = job.DestinationPath;
        if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
        {
            ShowMakawToast("Downloaded file not found. It may have been moved or deleted.");
            return;
        }
        if (job.IsVideo || VideoItem.IsVideoPath(path))
        {
            try { await OpenMediaFileAsync(path, _lifetime.Token); }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                ShowMakawToast($"Could not play video: {ex.Message}");
            }
            return;
        }
        var folder = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(folder))
        {
            OpenEchoSubMode(EchoSubMode.Library);
            await LoadMusicAsync(folder, path, _lifetime.Token);
            if (SelectedTrack is { } selected && string.Equals(selected.Path, path, StringComparison.OrdinalIgnoreCase))
            {
                PlaySelectedTrack();
                if (_playingTrack is not null && string.Equals(_playingTrack.Path, path, StringComparison.OrdinalIgnoreCase))
                    return;
                // Library playback rejected the file (e.g. legacy misnamed
                // container): fall through to sniffed-mime direct playback.
            }
        }
        if (!PlayEchoPreviewFile(path, job.Track.Title, job.Track.Artist, job.Track.Album, job.Track.Genre, job.Track.Year, job.Track.DurationSeconds, recordPlay: true))
        {
            ShowMakawToast($"“{job.Track.Title}” could not be decoded. Try re-downloading it as MP3.");
        }
    }

    private void OpenDownloadedInEchoLibrary()
    {
        var jobs = _echoDownloadManager?.SnapshotJobs() ?? [];
        var firstReady = jobs.FirstOrDefault(j =>
            j.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting &&
            File.Exists(j.DestinationPath));

        // Video downloads play in Cinema via the established media router,
        // not the Echo audio library (which cannot scan/play .mp4).
        if (firstReady is { } readyJob && (readyJob.IsVideo || VideoItem.IsVideoPath(readyJob.DestinationPath)))
        {
            var videoPath = readyJob.DestinationPath;
            StartWork(async token => { await OpenMediaFileAsync(videoPath, token); }, FocusMusic);
            return;
        }

        var folder = _lastEchoDownloadedFolder ?? firstReady?.DestinationFolder;
        var trackPath = _lastEchoDownloadedFirstTrack ?? firstReady?.DestinationPath;
        if (string.IsNullOrEmpty(folder) || !Directory.Exists(folder)) return;

        OpenEchoSubMode(EchoSubMode.Library);
        StartWork(async token =>
        {
            await LoadMusicAsync(folder, trackPath, token);
            if (!token.IsCancellationRequested && SelectedTrack is not null)
                PlaySelectedTrack();
        }, FocusMusic);
    }

    private void DisposeEchoDiscoverResources()
    {
        try { _echoDlUiRefreshTimer?.Stop(); } catch { }
        try { _echoDiscoverFetchCts?.Cancel(); _echoDiscoverFetchCts?.Dispose(); } catch { }
        try { _echoDownloadManager?.Dispose(); } catch { }
        try { _echoDiscoverHttp?.Dispose(); } catch { }
    }
}
