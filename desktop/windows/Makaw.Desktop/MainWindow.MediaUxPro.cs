using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Foundation;
using Windows.Graphics.Imaging;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.FileProperties;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private readonly EchoQueueManager _echoQueue = new();
    private readonly SleepTimerController _sleepTimer = new();
    private Dictionary<string, MusicPlayStatsEntry> _musicPlayStats = new(StringComparer.OrdinalIgnoreCase);
    private bool _musicStatsLoaded;
    private DispatcherQueueTimer? _sleepCountdownTimer;
    private int _musicRowThumbGeneration;
    private readonly Dictionary<string, BitmapImage> _trackArtworkCache = new(StringComparer.OrdinalIgnoreCase);
    private readonly List<string> _trackArtworkCacheOrder = [];
    private const int MaxTrackArtworkCacheItems = 120;
    private bool _echoStageOpen;
    private bool _queueDrawerTabSelected;

    private Dictionary<string, double> _videoIntroMarkers = new(StringComparer.OrdinalIgnoreCase);
    private bool _videoIntrosLoaded;
    private bool _videoDetailsMode;
    private double? _videoLoopStartSec;
    private double? _videoLoopEndSec;
    private DispatcherQueueTimer? _videoHudIdleTimer;
    private DispatcherQueueTimer? _videoOsdTimer;
    private DispatcherQueueTimer? _videoUpNextTimer;
    private int _videoUpNextSecondsLeft;
    private bool _videoCompactPip;
    private bool _videoHudHovered;
    private bool _videoFlyoutOpen;
    private string? _activeSeriesIntroKey;

    private bool _photoInfoOpen;

    private bool _echoStageQueueTab;

    private Control[] RegisterMediaUxProCommands()
    {
        if (!_unified) return [];

        Add("EchoExpandStage", ToggleEchoNowPlayingStage, () => _unified && _playingTrack is not null && !_closing);
        Add("MusicQueueToggle", ToggleMusicQueueDrawer, () => _unified && _panel == ShellPanel.Music && !_closing);
        Add("MusicSleepTimer", () => _ = ShowSleepTimerDialogAsync(), () => _unified && !_closing && !_modalDialogOpen);
        Add("MediaSidecarsHub", () => _ = ShowMediaSidecarsHubDialogAsync(), () => _unified && !_closing && !_modalDialogOpen);
        Add("UnifiedHistorySearch", () => _ = ShowUnifiedHistoryDialogAsync(), () => _unified && !_closing && !_modalDialogOpen);

        Add("VideoViewModeToggle", ToggleVideoLibraryViewMode, () => _unified && CanBrowseVideos);
        Add("VideoPipToggle", ToggleVideoCompactOverlay, () => _unified && IsVideoStageOpen);
        Add("VideoPlayAsAudio", PlayActiveVideoAsAudio, () => _unified && IsVideoStageOpen && _activeVideo is not null);
        Add("VideoMarkIntro", MarkVideoIntroEnd, () => _unified && IsVideoStageOpen && _activeVideo is not null && _videoPlayer is not null);
        Add("VideoSkipIntro", SkipVideoIntro, () => _unified && IsVideoStageOpen && VideoSkipIntroButton.Visibility == Visibility.Visible);
        Add("VideoAbLoop", CycleVideoAbLoop, () => _unified && IsVideoStageOpen && CanSeekVideo());
        Add("VideoExtractAudio", () => _ = ShowExtractVideoAudioDialogAsync(), () => _unified && IsVideoStageOpen && _activeVideo is not null && !_modalDialogOpen);
        Add("VideoCleanWatched", () => _ = CleanWatchedSeriesEpisodesAsync(), () => _unified && CanBrowseVideos && !_modalDialogOpen);

        Add("PhotoInfoToggle", TogglePhotoInfoPanel, () => _unified && IsPhotoStageOpen);

        return
        [
            MusicQueueToggleButton, MusicSleepButton, MusicSidecarsHubButton, EchoExpandStageButton,
            VideoViewModeButton, VideoCleanWatchedBtn,
            VideoPipButton, VideoPlayAsAudioButton, VideoMarkIntroButton, VideoSkipIntroButton, VideoAbLoopButton, VideoExtractAudioButton,
            PhotoInfoToggleButton,
        ];
    }

    private void DisposeMediaUxProResources()
    {
        _sleepCountdownTimer?.Stop();
        _videoHudIdleTimer?.Stop();
        _videoOsdTimer?.Stop();
        _videoUpNextTimer?.Stop();
        _trackArtworkCache.Clear();
        _trackArtworkCacheOrder.Clear();
        RestoreVideoWindowPresenterIfNeeded();
    }

    // ==================== 1. ECHO 2.0 (Play Stats, Row Art LRU, Mix Shelf, Queue, Sleep Timer, Now-Playing Stage) ====================

    private void EnsureMusicStatsLoaded()
    {
        if (_musicStatsLoaded || string.IsNullOrEmpty(_profilePath)) return;
        _musicStatsLoaded = true;
        _musicPlayStats = MusicPlayStatsStore.Load(_profilePath);
    }

    private void RecordEchoTrackPlay(MusicTrack track)
    {
        if (!_unified || string.IsNullOrEmpty(_profilePath)) return;
        EnsureMusicStatsLoaded();
        MusicPlayStatsStore.RecordPlay(_profilePath, _musicPlayStats, track.Path);
        if (_musicPlayStats.TryGetValue(track.Path, out var st) && st.PlayCount > 0)
            track.PlayCountBadge = $"{st.PlayCount}×";
    }

    private void UpdateActiveTrackRowState(string? activePath)
    {
        if (!_unified || _musicCollection is null) return;
        EnsureMusicStatsLoaded();
        foreach (var t in _musicCollection.Tracks)
        {
            t.IsActiveTrack = !string.IsNullOrEmpty(activePath) && string.Equals(t.Path, activePath, StringComparison.OrdinalIgnoreCase);
            t.PlayCountBadge = _musicPlayStats.TryGetValue(t.Path, out var st) && st.PlayCount > 0 ? $"{st.PlayCount}×" : "";
            if (_trackArtworkCache.TryGetValue(t.Path, out var cachedBmp))
                t.ArtworkSource = cachedBmp;
        }
    }

    private async Task LoadTrackRowThumbnailsAsync(MusicTrack[] tracks, int generation)
    {
        if (!_unified || _closing) return;
        foreach (var track in tracks.Take(40))
        {
            if (generation != _musicRowThumbGeneration || _closing) return;
            if (track.ArtworkSource is not null) continue;
            if (_trackArtworkCache.TryGetValue(track.Path, out var hit))
            {
                track.ArtworkSource = hit;
                continue;
            }
            try
            {
                var file = await StorageFile.GetFileFromPathAsync(track.Path).AsTask(_lifetime.Token);
                using var thumb = await file.GetThumbnailAsync(ThumbnailMode.MusicView, 80).AsTask(_lifetime.Token);
                if (generation != _musicRowThumbGeneration || _closing || thumb is null || thumb.Size == 0 || thumb.Type != ThumbnailType.Image) continue;
                var bmp = new BitmapImage();
                await bmp.SetSourceAsync(thumb);
                if (generation != _musicRowThumbGeneration || _closing) return;

                if (_trackArtworkCache.Count >= MaxTrackArtworkCacheItems && _trackArtworkCacheOrder.Count > 0)
                {
                    var oldest = _trackArtworkCacheOrder[0];
                    _trackArtworkCacheOrder.RemoveAt(0);
                    _trackArtworkCache.Remove(oldest);
                }
                _trackArtworkCache[track.Path] = bmp;
                _trackArtworkCacheOrder.Add(track.Path);
                track.ArtworkSource = bmp;
            }
            catch (OperationCanceledException) { return; }
            catch { }
        }
    }

    private void RebuildMusicMixShelf()
    {
        if (!_unified || MusicMixShelf is null || MusicMixShelfScroll is null) return;
        MusicMixShelf.Children.Clear();
        EnsurePlaylistsLoaded();
        if (_musicCollection is not { Tracks.Count: > 0 } && _musicPlaylists.Count == 0)
        {
            MusicMixShelfScroll.Visibility = Visibility.Collapsed;
            return;
        }

        void AddPillCard(string keyName, string subtitle, bool selected, bool isCustomPlaylist)
        {
            var btn = new Button
            {
                Padding = new Thickness(12, 7, 12, 7),
                CornerRadius = new CornerRadius(10),
                BorderThickness = new Thickness(1),
                Background = (Brush)Microsoft.UI.Xaml.Application.Current.Resources[selected ? "MakawAccentBrush" : "MakawCardBrush"],
                BorderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources[selected ? "MakawAccentBrush" : "MakawBorderBrush"],
                Foreground = selected
                    ? new SolidColorBrush(Microsoft.UI.Colors.White)
                    : (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorPrimaryBrush"],
            };
            var stack = new StackPanel { Spacing = 1 };
            stack.Children.Add(new TextBlock { Text = keyName, FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
            stack.Children.Add(new TextBlock
            {
                Text = subtitle,
                FontSize = 10.5,
                Opacity = selected ? 0.9 : 0.72,
            });
            btn.Content = stack;
            btn.Click += (_, _) =>
            {
                _selectedPlaylistName = string.Equals(keyName, "All Tracks", StringComparison.OrdinalIgnoreCase) ? null : keyName;
                RefreshPlaylistCombo();
                FilterMusic(SelectedTrack?.Path);
                RebuildMusicMixShelf();
                RefreshCommands();
            };
            if (isCustomPlaylist)
            {
                var capturedName = keyName;
                var flyout = new MenuFlyout();
                MenuFlyoutItem MakeItem(string text, string glyph, Action onClick)
                {
                    var item = new MenuFlyoutItem { Text = text, Icon = new FontIcon { Glyph = glyph } };
                    item.Click += (_, _) => onClick();
                    return item;
                }
                flyout.Items.Add(MakeItem("Play Playlist", "\uE768", () => PlayPlaylistByName(capturedName)));
                flyout.Items.Add(MakeItem("Add All to Up Next Queue", "\uE90B", () => QueuePlaylistByName(capturedName)));
                flyout.Items.Add(new MenuFlyoutSeparator());
                flyout.Items.Add(MakeItem("Rename Playlist…", "\uE8AC", () => _ = PromptRenamePlaylistAsync(capturedName)));
                flyout.Items.Add(MakeItem("Export .m3u8…", "\uE792", () => _ = ExportPlaylistM3uAsync(capturedName)));
                flyout.Items.Add(MakeItem("Delete Playlist…", "\uE74D", () => _ = ConfirmDeletePlaylistAsync(capturedName)));
                btn.ContextFlyout = flyout;
            }
            MusicMixShelf.Children.Add(btn);
        }

        AddPillCard("All Tracks", $"{_musicCollection?.Tracks.Count ?? 0} tracks", string.IsNullOrEmpty(_selectedPlaylistName), false);
        foreach (var mix in _smartMixes.Values)
        {
            var clean = mix.Label.Replace("Smart: ", "", StringComparison.Ordinal);
            AddPillCard(mix.Label, clean, string.Equals(_selectedPlaylistName, mix.Label, StringComparison.OrdinalIgnoreCase), false);
        }
        foreach (var pl in _musicPlaylists.OrderBy(p => p.Key, StringComparer.OrdinalIgnoreCase))
        {
            AddPillCard(pl.Key, $"{pl.Value.Count} track(s)", string.Equals(_selectedPlaylistName, pl.Key, StringComparison.OrdinalIgnoreCase), true);
        }

        // The mix shelf belongs to the Library sub-mode only; async library
        // loads must not resurrect it behind Discover/Downloads (bleed-through).
        MusicMixShelfScroll.Visibility = _echoSubMode == EchoSubMode.Library && MusicMixShelf.Children.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void OnMusicSideTabClick(object sender, RoutedEventArgs e)
    {
        var isQueue = ReferenceEquals(sender, MusicSideTabQueue);
        SetMusicSideDrawer(open: true, showQueueTab: isQueue);
    }

    private void OnMusicSideCloseClick(object sender, RoutedEventArgs e) => SetMusicSideDrawer(open: false, showQueueTab: _queueDrawerTabSelected);

    private void ToggleMusicQueueDrawer()
    {
        if (_lyricsVisible && _queueDrawerTabSelected) SetMusicSideDrawer(open: false, showQueueTab: true);
        else SetMusicSideDrawer(open: true, showQueueTab: true);
    }

    private void SetMusicSideDrawer(bool open, bool showQueueTab)
    {
        _lyricsVisible = open;
        _queueDrawerTabSelected = showQueueTab;
        MusicLyricsCol.Width = open ? new GridLength(310) : new GridLength(0);
        MusicLyricsPanel.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        MusicLyricsToggleButton.IsChecked = open && !showQueueTab;
        MusicQueueToggleButton.IsChecked = open && showQueueTab;
        MusicSideTabLyrics.IsChecked = !showQueueTab;
        MusicSideTabQueue.IsChecked = showQueueTab;
        MusicLyricsTabContent.Visibility = showQueueTab ? Visibility.Collapsed : Visibility.Visible;
        MusicQueueTabContent.Visibility = showQueueTab ? Visibility.Visible : Visibility.Collapsed;
        if (open && showQueueTab) RefreshQueuePanel();
        if (open && !showQueueTab && _playingTrack is { } t) LoadLyricsForTrack(t);
    }

    private void RefreshQueuePanel()
    {
        if (!_unified || MusicQueueList is null) return;
        MusicQueueList.ItemsSource = null;
        MusicQueueList.ItemsSource = _echoQueue.Items.ToArray();
        if (EchoStageQueueList is not null) EchoStageQueueList.ItemsSource = _echoQueue.Items.ToArray();
        MusicQueueCountLabel.Text = _echoQueue.Count == 0
            ? "Up Next queue is empty"
            : _echoQueue.Count == 1 ? "1 track queued" : $"{_echoQueue.Count} tracks queued";
    }

    private void OnTrackMenuAction(object sender, RoutedEventArgs e)
    {
        if (sender is not MenuFlyoutItem { Tag: string tag } item) return;
        var track = (item.DataContext as MusicTrack) ?? SelectedTrack;
        if (track is null) return;
        MusicList.SelectedItem = track;

        switch (tag)
        {
            case "MusicPlaySelected":
                PlaySelectedTrack();
                break;
            case "MusicCtxPlayNext":
                _echoQueue.PlayNext(track);
                RefreshQueuePanel();
                SetMusicMessage($"Queued next: {track.Title}");
                break;
            case "MusicCtxEnqueue":
                _echoQueue.Enqueue(track);
                RefreshQueuePanel();
                SetMusicMessage($"Added to Up Next queue: {track.Title}");
                break;
            case "MusicCtxEditTags":
                _ = ShowMusicTagEditorAsync();
                break;
            case "MusicCtxAddPlaylist":
                _ = PromptAddSelectedToPlaylistAsync([track]);
                break;
            case "MusicCtxRemoveFromPlaylist":
                RemoveSelectedFromActivePlaylist();
                break;
            case "MusicCtxRename":
                _ = RenameSelectedMusicAsync();
                break;
            case "MusicCtxReveal":
                Explorer.RevealFile(track.Path);
                break;
            case "MusicCtxDelete":
                _ = DeleteSelectedMusicAsync();
                break;
        }
    }

    private void OnEnqueueSelectedClick(object sender, RoutedEventArgs e)
    {
        if (SelectedTrack is not { } track) return;
        _echoQueue.Enqueue(track);
        RefreshQueuePanel();
        SetMusicMessage($"Added to Up Next queue: {track.Title}");
    }

    private void OnClearQueueClick(object sender, RoutedEventArgs e)
    {
        _echoQueue.Clear();
        RefreshQueuePanel();
        SetMusicMessage("Up Next queue cleared.");
    }

    private void OnMusicQueueItemClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is not MusicTrack track || _musicCollection is null) return;
        MusicList.SelectedItem = track;
        PlaySelectedTrack();
    }

    private void OnMusicDockExpandClick(object sender, RoutedEventArgs e) => ToggleEchoNowPlayingStage();
    private void OnEchoStageCloseClick(object sender, RoutedEventArgs e) => SetEchoNowPlayingStage(false);

    private void ToggleEchoNowPlayingStage() => SetEchoNowPlayingStage(!_echoStageOpen);

    private void SetEchoNowPlayingStage(bool open)
    {
        if (!_unified || EchoNowPlayingStage is null) return;
        if (open && _playingTrack is not null && _activeVideo is not null)
            CloseVideoPlayer();
        _echoStageOpen = open && _playingTrack is not null;
        if (_echoStageOpen && _panel != ShellPanel.Music)
        {
            _mediaSection = MediaSection.Music;
            ShowPanel(ShellPanel.Music);
        }
        EchoNowPlayingStage.Visibility = _echoStageOpen ? Visibility.Visible : Visibility.Collapsed;
        UpdateMusicDockVisibility();
        if (_echoStageOpen && _playingTrack is { } track)
        {
            SyncEchoNowPlayingStage(track);
            RefreshEchoStageTransport();
        }
        UpdateMediaSurface();
        UpdateLayout();
        RefreshCommands();
    }

    private void OnEchoStageTabClick(object sender, RoutedEventArgs e)
    {
        if (!_unified) return;
        _echoStageQueueTab = ReferenceEquals(sender, EchoStageTabQueue);
        EchoStageTabLyrics.IsChecked = !_echoStageQueueTab;
        EchoStageTabQueue.IsChecked = _echoStageQueueTab;
        EchoStageLyricsList.Visibility = _echoStageQueueTab ? Visibility.Collapsed : Visibility.Visible;
        EchoStageQueueList.Visibility = _echoStageQueueTab ? Visibility.Visible : Visibility.Collapsed;
        if (_echoStageQueueTab)
        {
            EchoStageQueueList.ItemsSource = null;
            EchoStageQueueList.ItemsSource = _echoQueue.Items.ToArray();
        }
        UpdateEchoStageLyricsEmptyState();
    }

    private void UpdateEchoStageLyricsEmptyState()
    {
        if (!_unified || EchoStageLyricsEmpty is null) return;
        EchoStageLyricsEmpty.Visibility = !_echoStageQueueTab && (_activeLyrics is null || _activeLyrics.Lines.Count == 0)
            ? Visibility.Visible
            : Visibility.Collapsed;
    }

    private void OnEchoStageSeekChanged(object sender, RangeBaseValueChangedEventArgs args)
    {
        if (_updatingMusicSeek || !_initialized || _closing || _musicPlayer is not { } player || _playback is not { CanSeek: true } pb || pb.Duration <= TimeSpan.Zero)
            return;
        player.SeekTo(TimeSpan.FromSeconds(Math.Clamp(args.NewValue, 0, pb.Duration.TotalSeconds)));
    }

    private void OnEchoStageVolumeChanged(object sender, RangeBaseValueChangedEventArgs args)
    {
        if (_updatingMusicSeek || !_initialized || _closing || MusicVolume is null) return;
        if (Math.Abs(MusicVolume.Value - args.NewValue) > 0.1)
            MusicVolume.Value = args.NewValue;
        TryMusicAction(player => player.SetVolume(args.NewValue / 100.0));
    }

    private void RefreshEchoStageTransport()
    {
        if (!_unified || !_echoStageOpen || EchoStageSeekSlider is null) return;
        var playing = _playback?.State == MusicPlaybackState.Playing;
        EchoStagePlayPauseIcon.Glyph = playing ? "\uE769" : "\uE768";
        ToolTipService.SetToolTip(EchoStagePlayPauseButton, playing ? "Pause" : "Play");
        EchoStageRepeatLabel.Text = MusicRepeatLabel.Text;
        EchoStageSleepLabel.Text = _sleepTimer.IsActive ? $"Sleep {_sleepTimer.Tick().BadgeText}" : "";
        if (_playback is { } pb)
        {
            EchoStageClock.Text = pb.Duration > TimeSpan.Zero
                ? $"{MusicTrack.FormatTime(pb.Position)} / {MusicTrack.FormatTime(pb.Duration)}"
                : MusicTrack.FormatTime(pb.Position);
            _updatingMusicSeek = true;
            try
            {
                EchoStageSeekSlider.IsEnabled = pb.CanSeek && pb.Duration > TimeSpan.Zero;
                EchoStageSeekSlider.Maximum = Math.Max(1, pb.Duration.TotalSeconds);
                if (pb.Duration > TimeSpan.Zero)
                    EchoStageSeekSlider.Value = Math.Clamp(pb.Position.TotalSeconds, 0, pb.Duration.TotalSeconds);
                if (Math.Abs(EchoStageVolumeSlider.Value - MusicVolume.Value) > 0.1)
                    EchoStageVolumeSlider.Value = MusicVolume.Value;
            }
            finally { _updatingMusicSeek = false; }
        }
        if (EchoPlayerTitleText is not null && _playingTrack is { } t)
            EchoPlayerTitleText.Text = string.IsNullOrEmpty(t.Artist) ? t.Title : $"{t.Title} · {t.Artist}";
    }

    private void SyncEchoNowPlayingStage(MusicTrack track)
    {
        if (!_unified || EchoStageTitle is null) return;
        EchoStageTitle.Text = track.Title;
        EchoStageSubtitle.Text = track.ArtistAlbumLabel;
        EchoStageSpecBadge.Text = string.IsNullOrEmpty(track.PlayCountBadge)
            ? track.FormatBadge
            : $"{track.FormatBadge} · {track.PlayCountBadge} played";
        if (EchoPlayerTitleText is not null)
            EchoPlayerTitleText.Text = string.IsNullOrEmpty(track.Artist) ? track.Title : $"{track.Title} · {track.Artist}";

        if (MusicDockArtImage.Source is ImageSource src)
        {
            EchoStageArtImage.Source = src;
            EchoStageArtImage.Visibility = Visibility.Visible;
            EchoStageArtGlyph.Visibility = Visibility.Collapsed;
        }
        else
        {
            EchoStageArtImage.Source = null;
            EchoStageArtImage.Visibility = Visibility.Collapsed;
            EchoStageArtGlyph.Visibility = Visibility.Visible;
        }

        EchoStageAmbientBackdrop.Background = new LinearGradientBrush
        {
            StartPoint = new Point(0, 0),
            EndPoint = new Point(1, 1),
            GradientStops =
            {
                new GradientStop { Color = Windows.UI.Color.FromArgb(95, _musicAccentColor.R, _musicAccentColor.G, _musicAccentColor.B), Offset = 0.0 },
                new GradientStop { Color = Windows.UI.Color.FromArgb(245, 11, 14, 20), Offset = 0.72 },
            },
        };

        EchoStageLyricsList.ItemsSource = _activeLyrics?.Lines;
        EchoStageQueueList.ItemsSource = _echoQueue.Items.ToArray();
        UpdateEchoStageLyricsEmptyState();
    }

    private async Task ShowSleepTimerDialogAsync()
    {
        if (_modalDialogOpen || Root.XamlRoot is not { } root) return;
        var modeBox = new ComboBox
        {
            Header = "Sleep Timer duration (10 s gentle fade-out)",
            ItemsSource = new[]
            {
                "Off (Cancel active timer)",
                "15 minutes",
                "30 minutes",
                "45 minutes",
                "60 minutes",
                "End of current track",
            },
            SelectedIndex = _sleepTimer.IsActive ? 0 : 2,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(modeBox, "SleepTimerPresetCombo");

        var status = new TextBlock
        {
            Text = _sleepTimer.IsActive
                ? $"Currently active: {_sleepTimer.Tick().BadgeText}"
                : "Audio smoothly fades out during the final 10 seconds before pausing.",
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        var panel = new StackPanel { Spacing = 10, MinWidth = 380 };
        panel.Children.Add(modeBox);
        panel.Children.Add(status);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Echo Sleep Timer",
            Content = panel,
            PrimaryButtonText = "Apply",
            CloseButtonText = "Close",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "MusicSleepDialog");

        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;
        }
        finally { _modalDialogOpen = false; }

        var curVol = MusicVolume.Value / 100.0;
        switch (modeBox.SelectedIndex)
        {
            case 0:
                CancelSleepTimer(restoreVolume: true);
                SetMusicMessage("Sleep timer cancelled.");
                return;
            case 1: _sleepTimer.StartMinutes(TimeSpan.FromMinutes(15), curVol); break;
            case 2: _sleepTimer.StartMinutes(TimeSpan.FromMinutes(30), curVol); break;
            case 3: _sleepTimer.StartMinutes(TimeSpan.FromMinutes(45), curVol); break;
            case 4: _sleepTimer.StartMinutes(TimeSpan.FromMinutes(60), curVol); break;
            case 5: _sleepTimer.StartEndOfTrack(curVol); break;
        }

        EnsureSleepCountdownTimer();
        UpdateSleepBadgeVisual();
        SetMusicMessage($"Sleep timer set ({_sleepTimer.Tick().BadgeText}).");
    }

    private void EnsureSleepCountdownTimer()
    {
        if (_sleepCountdownTimer is null)
        {
            _sleepCountdownTimer = DispatcherQueue.CreateTimer();
            _sleepCountdownTimer.Interval = TimeSpan.FromSeconds(1);
            _sleepCountdownTimer.Tick += (_, _) => OnSleepCountdownTick();
        }
        if (!_sleepCountdownTimer.IsRunning) _sleepCountdownTimer.Start();
    }

    private void OnSleepCountdownTick()
    {
        if (!_sleepTimer.IsActive || _closing)
        {
            _sleepCountdownTimer?.Stop();
            MusicDockSleepBadge.Visibility = Visibility.Collapsed;
            return;
        }

        var (shouldPause, effVol, badge) = _sleepTimer.Tick();
        if (shouldPause)
        {
            _sleepCountdownTimer?.Stop();
            TryMusicAction(p =>
            {
                p.Pause();
                p.SetVolume(effVol);
            });
            MusicDockSleepBadge.Visibility = Visibility.Collapsed;
            SetMusicMessage("Sleep timer finished (paused playback).");
            return;
        }

        if (_sleepTimer.Mode == SleepTimerMode.Minutes && _musicPlayer is { } player && _playback?.State == MusicPlaybackState.Playing)
        {
            player.SetVolume(effVol);
        }
        MusicDockSleepText.Text = $"Sleep {badge}";
        MusicDockSleepBadge.Visibility = Visibility.Visible;
    }

    private void CancelSleepTimer(bool restoreVolume)
    {
        _sleepCountdownTimer?.Stop();
        var wasActive = _sleepTimer.IsActive;
        var restore = _sleepTimer.Cancel();
        MusicDockSleepBadge.Visibility = Visibility.Collapsed;
        if (wasActive && restoreVolume && _musicPlayer is { } p)
        {
            p.SetVolume(restore);
        }
    }

    private void UpdateSleepBadgeVisual()
    {
        if (!_sleepTimer.IsActive)
        {
            MusicDockSleepBadge.Visibility = Visibility.Collapsed;
            return;
        }
        MusicDockSleepText.Text = $"Sleep {_sleepTimer.Tick().BadgeText}";
        MusicDockSleepBadge.Visibility = Visibility.Visible;
    }

    // ==================== 2. CINEMA 2.0 (Filter Pills, Continue Shelf, Details Mode, HUD Fade, PiP, Play-as-Audio, Intro Skip, A-B Loop, .m4a, Up Next) ====================

    private void EnsureVideoIntrosLoaded()
    {
        if (_videoIntrosLoaded || string.IsNullOrEmpty(_profilePath)) return;
        _videoIntrosLoaded = true;
        _videoIntroMarkers = VideoIntroMarkerStore.Load(_profilePath);
    }

    private void OnVideoFilterPillClick(object sender, RoutedEventArgs e)
    {
        if (sender is not ToggleButton { Tag: string category }) return;
        _selectedVideoCategory = category;
        SyncVideoFilterPillsAndCombo();
        FilterVideos(SelectedVideo?.Path);
    }

    private void SyncVideoFilterPillsAndCombo()
    {
        if (!_unified) return;
        VideoPillAll.IsChecked = _selectedVideoCategory == "All Videos";
        VideoPillContinue.IsChecked = _selectedVideoCategory == "Continue Watching";
        VideoPillMovies.IsChecked = _selectedVideoCategory == "Standalone";
        VideoPillHistory.IsChecked = _selectedVideoCategory == "Watch History";
        if (VideoCategoryCombo.ItemsSource is IList<string> opts && opts.Contains(_selectedVideoCategory))
        {
            _assigningVideoCategories = true;
            try { VideoCategoryCombo.SelectedItem = _selectedVideoCategory; }
            finally { _assigningVideoCategories = false; }
        }
    }

    private void ToggleVideoLibraryViewMode()
    {
        if (!_unified) return;
        _videoDetailsMode = !_videoDetailsMode;
        VideoList.Visibility = _videoDetailsMode ? Visibility.Collapsed : Visibility.Visible;
        VideoDetailsList.Visibility = _videoDetailsMode ? Visibility.Visible : Visibility.Collapsed;
        VideoViewModeButton.Content = _videoDetailsMode ? "Grid 16:9" : "Details";
    }

    private void OnVideoDetailsSelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_videoDetailsMode && VideoDetailsList.SelectedItem is VideoItem item)
            VideoList.SelectedItem = item;
        RefreshCommands();
    }

    private void RefreshContinueWatchingShelfAndGapBanner()
    {
        if (!_unified || _videoCollection is null) return;
        EnsureCinemaStateLoaded();

        // 1. Continue Watching Horizontal Shelf
        if (VideoContinueCardsPanel is not null && VideoContinueShelf is not null)
        {
            VideoContinueCardsPanel.Children.Clear();
            var resumes = _videoCollection.Videos
                .Where(v => _videoProgress.TryGetValue(v.Path, out var sec) && sec > 3)
                .Take(10)
                .ToArray();

            foreach (var v in resumes)
            {
                var cardBtn = new Button
                {
                    Padding = new Thickness(6),
                    CornerRadius = new CornerRadius(8),
                    BorderThickness = new Thickness(1),
                    Background = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["CardBackgroundFillColorSecondaryBrush"],
                    BorderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["CardStrokeColorDefaultBrush"],
                    Width = 224,
                };
                var stack = new StackPanel { Spacing = 4 };
                var title = new TextBlock { Text = v.Title, FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis };
                var sub = new TextBlock { Text = v.ResumeLabel, FontSize = 11, Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 56, 189, 248)) };
                var prog = new ProgressBar { Minimum = 0, Maximum = 100, Value = v.ResumePercent, Height = 3, Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 56, 189, 248)) };
                stack.Children.Add(title);
                stack.Children.Add(sub);
                stack.Children.Add(prog);
                cardBtn.Content = stack;
                cardBtn.Click += (_, _) =>
                {
                    if (_videoCollection is { } col) OpenVideo(v, col.Root);
                };
                VideoContinueCardsPanel.Children.Add(cardBtn);
            }
            VideoContinueShelf.Visibility = resumes.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        }

        // 2. Missing Episodes / Clean Watched Series Banner
        if (VideoSeriesBanner is not null && VideoSeriesGapText is not null)
        {
            var pairs = _videoCollection.Videos.Select(v => (v.Path, v.FileName)).ToArray();
            var gaps = VideoIntroMarkerStore.DetectMissingEpisodes(pairs, _videoSeriesOverrides);
            var selectedSeries = _videoSeriesGroups.FirstOrDefault(g => g.Label == _selectedVideoCategory);
            if (selectedSeries is not null)
            {
                var g = gaps.FirstOrDefault(x => string.Equals(x.SeriesName, selectedSeries.SeriesName, StringComparison.OrdinalIgnoreCase));
                VideoSeriesGapText.Text = g is not null && g.MissingEpisodes.Count > 0
                    ? $"Missing: {string.Join(", ", g.MissingEpisodes.Take(4))}"
                    : $"{selectedSeries.SeriesName} · {selectedSeries.VideoPaths.Count} episode(s)";
                VideoSeriesBanner.Visibility = Visibility.Visible;
            }
            else if (gaps.Count > 0)
            {
                var first = gaps[0];
                VideoSeriesGapText.Text = $"{first.SeriesName}: missing {string.Join(", ", first.MissingEpisodes.Take(3))}";
                VideoSeriesBanner.Visibility = Visibility.Visible;
            }
            else
            {
                VideoSeriesBanner.Visibility = Visibility.Collapsed;
            }
        }
    }

    private void OnVideoMenuAction(object sender, RoutedEventArgs e)
    {
        if (sender is not MenuFlyoutItem { Tag: string tag } item) return;
        var video = (item.DataContext as VideoItem) ?? SelectedVideo;
        if (video is null) return;
        VideoList.SelectedItem = video;

        switch (tag)
        {
            case "VideoPlaySelected":
                if (_videoCollection is { } col) OpenVideo(video, col.Root);
                break;
            case "VideoCtxPlayAsAudio":
                PlayVideoItemAsAudio(video);
                break;
            case "VideoCtxExtractAudio":
                if (_videoCollection is { } c2)
                {
                    _ = ShowExtractAudioForVideoAsync(video);
                }
                break;
            case "VideoCtxSetSeries":
                _ = ShowSetVideoSeriesDialogAsync();
                break;
            case "VideoCtxRename":
                _ = RenameSelectedVideoAsync();
                break;
            case "VideoCtxReveal":
                Explorer.RevealFile(video.Path);
                break;
            case "VideoCtxDelete":
                _ = DeleteSelectedVideosAsync();
                break;
        }
    }

    private void PlayActiveVideoAsAudio()
    {
        if (_activeVideo is not { } v) return;
        VideoToolsFlyout?.Hide();
        var startPos = _videoPlayer?.PlaybackSession.Position ?? TimeSpan.Zero;
        SaveActiveVideoProgress();
        CloseVideoPlayer();
        PlayVideoItemAsAudio(v, startPos);
    }

    private void PlayVideoItemAsAudio(VideoItem video, TimeSpan? startAt = null)
    {
        if (_videoCollection is not { } col) return;
        FileStream? file = null;
        try
        {
            file = LocalMusicFile.Open(col.Root, video.Path);
            StopMusic();
            var contentType = MusicTrack.ContentTypeFor(video.Path) ?? video.ContentType;
            var syntheticTrack = new MusicTrack(video.Path, video.FileName, contentType, video.Title, "Cinema Audio Mode", video.Duration, "Video Audio");
            _musicPlayer = new MusicPlayer(
                file,
                contentType,
                MusicVolume.Value / 100.0,
                syntheticTrack.Title,
                syntheticTrack.Artist,
                syntheticTrack.Album,
                onTogglePlayPause: () => DispatcherQueue.TryEnqueue(() => Execute("MusicToggle")),
                onNext: null,
                onPrevious: null,
                sourcePath: video.Path);
            file = null;
            _playingTrack = syntheticTrack;
            _musicAutoAdvanced = false;
            MusicNow.Text = $"{video.Title} · Cinema Audio";
            _mediaSection = MediaSection.Music;
            if (_panel != ShellPanel.Music) ShowPanel(ShellPanel.Music);
            else UpdateMediaSurface();
            UpdateMusicDockVisibility();
            _musicPlayer.Play();
            if (startAt is { } pos && pos > TimeSpan.FromSeconds(1))
            {
                _musicPlayer.SeekTo(pos);
            }
            if (_musicTimer is null)
            {
                _musicTimer = DispatcherQueue.CreateTimer();
                _musicTimer.Interval = TimeSpan.FromMilliseconds(250);
                _musicTimer.Tick += (_, _) => RefreshMusicPlayback();
            }
            _musicTimer.Start();
            RefreshMusicPlayback();
            SetMusicMessage($"Playing '{video.Title}' as audio in Echo.");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException or InvalidOperationException)
        {
            SetVideoMessage("Could not play this video stream as audio.");
        }
        finally { file?.Dispose(); }
    }

    private void ToggleVideoCompactOverlay()
    {
        if (!_unified || AppWindow is null) return;
        try
        {
            _videoCompactPip = !_videoCompactPip;
            if (_videoCompactPip)
            {
                AppWindow.SetPresenter(AppWindowPresenterKind.CompactOverlay);
                VideoPipButton.Opacity = 1.0;
                ShowVideoOsd("Picture-in-Picture");
            }
            else
            {
                AppWindow.SetPresenter(_isFullScreen ? AppWindowPresenterKind.FullScreen : AppWindowPresenterKind.Overlapped);
                ShowVideoOsd("Restored Window");
            }
        }
        catch
        {
            _videoCompactPip = false;
            SetVideoMessage("CompactOverlay Picture-in-Picture unavailable on this presenter.");
        }
    }

    private void RestoreVideoWindowPresenterIfNeeded()
    {
        if (!_videoCompactPip || AppWindow is null) return;
        _videoCompactPip = false;
        try
        {
            AppWindow.SetPresenter(_isFullScreen ? AppWindowPresenterKind.FullScreen : AppWindowPresenterKind.Overlapped);
        }
        catch { }
    }

    private void MarkVideoIntroEnd()
    {
        if (_activeVideo is not { } video || _videoPlayer is null) return;
        EnsureCinemaStateLoaded();
        EnsureVideoIntrosLoaded();
        _videoSeriesOverrides.TryGetValue(video.Path, out var ov);
        var meta = VideoTitleParser.Parse(video.FileName, ov);
        var key = !string.IsNullOrWhiteSpace(meta.SeriesName) ? meta.SeriesName : video.Title;
        var posSec = _videoPlayer.PlaybackSession.Position.TotalSeconds;
        VideoIntroMarkerStore.SetIntroEnd(_profilePath, _videoIntroMarkers, key, posSec);
        _activeSeriesIntroKey = key;
        ShowVideoOsd($"Intro marked at {MusicTrack.FormatTime(TimeSpan.FromSeconds(posSec))}");
        RefreshVideoPlayback();
    }

    private void SkipVideoIntro()
    {
        if (_videoPlayer is not { PlaybackSession: { CanSeek: true } session } || string.IsNullOrEmpty(_activeSeriesIntroKey)) return;
        EnsureVideoIntrosLoaded();
        if (_videoIntroMarkers.TryGetValue(_activeSeriesIntroKey, out var endSec) && endSec > session.Position.TotalSeconds)
        {
            session.Position = TimeSpan.FromSeconds(endSec);
            VideoSkipIntroButton.Visibility = Visibility.Collapsed;
            ShowVideoOsd("Skipped Intro");
        }
    }

    private void CycleVideoAbLoop()
    {
        if (_videoPlayer is not { PlaybackSession: { CanSeek: true } session }) return;
        var pos = session.Position.TotalSeconds;
        if (_videoLoopStartSec is null)
        {
            _videoLoopStartSec = pos;
            _videoLoopEndSec = null;
            VideoAbLoopButton.Content = $"A: {MusicTrack.FormatTime(TimeSpan.FromSeconds(pos))}";
            ShowVideoOsd($"Loop A = {MusicTrack.FormatTime(TimeSpan.FromSeconds(pos))}");
        }
        else if (_videoLoopEndSec is null && pos > _videoLoopStartSec.Value + 0.5)
        {
            _videoLoopEndSec = pos;
            VideoAbLoopButton.Content = $"A-B Active";
            ShowVideoOsd($"Loop A-B Set");
        }
        else
        {
            ResetVideoAbLoopState();
            ShowVideoOsd("A-B Loop Cleared");
        }
    }

    private void ResetVideoAbLoopState()
    {
        _videoLoopStartSec = null;
        _videoLoopEndSec = null;
        if (_unified && VideoAbLoopButton is not null) VideoAbLoopButton.Content = "A-B Loop";
    }

    private async Task ShowExtractVideoAudioDialogAsync()
    {
        if (_activeVideo is not { } v) return;
        VideoToolsFlyout?.Hide();
        await ShowExtractAudioForVideoAsync(v);
    }

    private async Task ShowExtractAudioForVideoAsync(VideoItem video)
    {
        if (_modalDialogOpen || Root.XamlRoot is not { } root) return;
        var hasRange = _videoLoopStartSec is { } a && _videoLoopEndSec is { } b && b > a;
        var outBox = new TextBox
        {
            Header = "Output .m4a audio path (source video remains untouched)",
            Text = MediaAudioExtractService.BuildDefaultM4aOutputPath(video.Path, isClip: hasRange),
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(outBox, "ExtractAudioOutputBox");

        var useRangeCheck = new CheckBox
        {
            Content = hasRange
                ? $"Trim A-B clip ({_videoLoopStartSec:0.1}s – {_videoLoopEndSec:0.1}s)"
                : "Extract full audio track (no A-B loop selected)",
            IsChecked = hasRange,
            IsEnabled = hasRange,
        };
        var ffmpegFound = !string.IsNullOrEmpty(MediaAudioExtractService.FindFfmpegExecutable());
        var status = new TextBlock
        {
            Text = ffmpegFound
                ? "ffmpeg.exe detected — lossless stream copy (-c:a copy) ready."
                : "ffmpeg.exe not found on PATH. Install FFmpeg or enter path only to validate.",
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        var panel = new StackPanel { Spacing = 10, MinWidth = 440 };
        panel.Children.Add(outBox);
        panel.Children.Add(useRangeCheck);
        panel.Children.Add(status);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Extract Lossless .m4a Audio",
            Content = panel,
            PrimaryButtonText = "Extract",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "VideoExtractAudioDialog");

        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;
        }
        finally { _modalDialogOpen = false; }

        var dst = outBox.Text.Trim().Trim('"');
        double? sA = useRangeCheck.IsChecked == true ? _videoLoopStartSec : null;
        double? sB = useRangeCheck.IsChecked == true ? _videoLoopEndSec : null;
        var (ok, msg) = await MediaAudioExtractService.ExtractAudioAsync(video.Path, dst, sA, sB, _lifetime.Token);
        SetVideoMessage(msg);
        if (ok) ShowMakawToast(msg);
    }

    private async Task CleanWatchedSeriesEpisodesAsync()
    {
        if (_modalDialogOpen || _videoCollection is null || Root.XamlRoot is not { } root) return;
        EnsureCinemaStateLoaded();
        var watched = new HashSet<string>(_videoWatchHistory.Select(h => h.Path), StringComparer.OrdinalIgnoreCase);
        var targets = ApplyVideoCategoryFilter(_videoCollection.Videos)
            .Where(v => watched.Contains(v.Path) && !_videoProgress.ContainsKey(v.Path))
            .ToArray();

        if (targets.Length == 0)
        {
            SetVideoMessage("No completed watched episodes in the current view to move to Recycle Bin.");
            return;
        }

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Clean Watched Episodes",
            Content = $"Move {targets.Length} completed watched episode(s) in this view to Windows Recycle Bin?",
            PrimaryButtonText = "Move to Recycle Bin",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dlg, "CleanWatchedDialog");

        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;
        }
        finally { _modalDialogOpen = false; }

        var moved = 0;
        foreach (var t in targets)
        {
            try { FileOperations.MoveToRecycleBin(t.Path); moved++; } catch { }
        }
        SetVideoMessage($"Moved {moved} watched episode(s) to Recycle Bin.");
        if (_videoCollection is { } col) ReadVideos(col.Root, null);
    }

    private void OnVideoStagePointerMoved(object sender, PointerRoutedEventArgs e) => ResetVideoHudIdleTimer();

    private void OnVideoHudPointerEntered(object sender, PointerRoutedEventArgs e)
    {
        _videoHudHovered = true;
        ResetVideoHudIdleTimer();
    }

    private void OnVideoHudPointerExited(object sender, PointerRoutedEventArgs e)
    {
        _videoHudHovered = false;
        ResetVideoHudIdleTimer();
    }

    private void OnVideoFlyoutOpening(object? sender, object e)
    {
        _videoFlyoutOpen = true;
        ResetVideoHudIdleTimer();
    }

    private void OnVideoFlyoutClosed(object? sender, object e)
    {
        _videoFlyoutOpen = false;
        ResetVideoHudIdleTimer();
    }

    private void OnVideoStageDoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (e.OriginalSource is DependencyObject d && IsInsideHudControl(d)) return;
        ToggleFullScreen();
        ShowVideoOsd(_isFullScreen ? "Full Screen" : "Windowed");
    }

    private bool IsInsideHudControl(DependencyObject element)
    {
        var cur = element;
        while (cur is not null && cur != VideoPlayerStage)
        {
            if (ReferenceEquals(cur, VideoTopTitlePill) || ReferenceEquals(cur, VideoBottomHudBar) || ReferenceEquals(cur, VideoUpNextCard))
                return true;
            cur = VisualTreeHelper.GetParent(cur);
        }
        return false;
    }

    private void ResetVideoHudIdleTimer()
    {
        if (!_unified || !IsVideoStageOpen) return;
        VideoTopTitlePill.Opacity = 1.0;
        VideoTopTitlePill.IsHitTestVisible = true;
        VideoBottomHudBar.Opacity = 1.0;
        VideoBottomHudBar.IsHitTestVisible = true;

        if (_videoHudIdleTimer is null)
        {
            _videoHudIdleTimer = DispatcherQueue.CreateTimer();
            _videoHudIdleTimer.Interval = TimeSpan.FromSeconds(2.5);
            _videoHudIdleTimer.IsRepeating = false;
            _videoHudIdleTimer.Tick += (_, _) =>
            {
                if (_closing || !IsVideoStageOpen || _videoPlayer is null) return;
                if (_videoPlayer.PlaybackSession.PlaybackState == MediaPlaybackState.Playing &&
                    !_modalDialogOpen && !_videoHudHovered && !_videoFlyoutOpen)
                {
                    VideoTopTitlePill.Opacity = 0.0;
                    VideoTopTitlePill.IsHitTestVisible = false;
                    VideoBottomHudBar.Opacity = 0.0;
                    VideoBottomHudBar.IsHitTestVisible = false;
                }
            };
        }
        _videoHudIdleTimer.Stop();
        _videoHudIdleTimer.Start();
    }

    private void ShowVideoOsd(string message)
    {
        if (!_unified || VideoOsdBorder is null || VideoOsdText is null) return;
        VideoOsdText.Text = message;
        VideoOsdBorder.Visibility = Visibility.Visible;
        if (_videoOsdTimer is null)
        {
            _videoOsdTimer = DispatcherQueue.CreateTimer();
            _videoOsdTimer.Interval = TimeSpan.FromMilliseconds(950);
            _videoOsdTimer.IsRepeating = false;
            _videoOsdTimer.Tick += (_, _) => VideoOsdBorder.Visibility = Visibility.Collapsed;
        }
        _videoOsdTimer.Stop();
        _videoOsdTimer.Start();
    }

    private void RefreshVideoCraftOverlays(TimeSpan pos, TimeSpan dur)
    {
        if (!_unified || _activeVideo is null || _videoPlayer is null) return;
        if (VideoStageTitleLabel is not null && VideoStageTitleLabel.Text != _activeVideo.Title)
            VideoStageTitleLabel.Text = _activeVideo.Title;

        // A-B Loop enforcement
        if (_videoLoopStartSec is { } a && _videoLoopEndSec is { } b && b > a && pos.TotalSeconds >= b && _videoPlayer.PlaybackSession.CanSeek)
        {
            _videoPlayer.PlaybackSession.Position = TimeSpan.FromSeconds(a);
        }

        // Skip Intro Pill visibility
        EnsureVideoIntrosLoaded();
        if (!string.IsNullOrEmpty(_activeSeriesIntroKey) &&
            _videoIntroMarkers.TryGetValue(_activeSeriesIntroKey, out var introEnd) &&
            pos.TotalSeconds >= 2.0 && pos.TotalSeconds < introEnd - 1.0 && dur.TotalSeconds > introEnd + 5.0)
        {
            VideoSkipIntroButton.Visibility = Visibility.Visible;
        }
        else
        {
            VideoSkipIntroButton.Visibility = Visibility.Collapsed;
        }
    }

    private void StartVideoUpNextCountdown()
    {
        if (!_unified || _nextEpisodeVideo is not { } next || VideoUpNextCard is null)
        {
            PlayNextEpisode();
            return;
        }
        CancelVideoUpNextCountdown();
        _videoUpNextSecondsLeft = 5;
        VideoUpNextTitleText.Text = next.Title;
        VideoUpNextCountdownText.Text = $"Up Next in {_videoUpNextSecondsLeft}s";
        VideoUpNextCard.Visibility = Visibility.Visible;

        _videoUpNextTimer ??= CreateUpNextTimer();
        _videoUpNextTimer.Start();
    }

    private DispatcherQueueTimer CreateUpNextTimer()
    {
        var t = DispatcherQueue.CreateTimer();
        t.Interval = TimeSpan.FromSeconds(1);
        t.Tick += (_, _) =>
        {
            if (_closing || !IsVideoStageOpen || VideoUpNextCard.Visibility != Visibility.Visible)
            {
                t.Stop();
                return;
            }
            _videoUpNextSecondsLeft--;
            if (_videoUpNextSecondsLeft <= 0)
            {
                t.Stop();
                VideoUpNextCard.Visibility = Visibility.Collapsed;
                PlayNextEpisode();
            }
            else
            {
                VideoUpNextCountdownText.Text = $"Up Next in {_videoUpNextSecondsLeft}s";
            }
        };
        return t;
    }

    private void CancelVideoUpNextCountdown()
    {
        _videoUpNextTimer?.Stop();
        if (_unified && VideoUpNextCard is not null) VideoUpNextCard.Visibility = Visibility.Collapsed;
    }

    private void OnVideoUpNextPlayClick(object sender, RoutedEventArgs e)
    {
        CancelVideoUpNextCountdown();
        PlayNextEpisode();
    }

    private void OnVideoUpNextCancelClick(object sender, RoutedEventArgs e) => CancelVideoUpNextCountdown();

    // ==================== 3. IRIS 2.0 (Bottom Filmstrip, EXIF & Histogram Flyout, Split-Compare Curtain) ====================

    private void RefreshPhotoFilmstrip()
    {
        if (!_unified || PhotoFilmstripList is null || PhotoFilmstripBar is null) return;
        if (!IsPhotoStageOpen || _visiblePhotos.Length <= 1)
        {
            PhotoFilmstripBar.Visibility = Visibility.Collapsed;
            PhotoFilmstripList.ItemsSource = null;
            return;
        }

        PhotoFilmstripList.ItemsSource = _visiblePhotos;
        PhotoFilmstripList.SelectedItem = _activePhoto;
        if (_activePhoto is not null) PhotoFilmstripList.ScrollIntoView(_activePhoto);
        PhotoFilmstripBar.Visibility = Visibility.Visible;
    }

    private void OnPhotoFilmstripItemClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is not PhotoItem photo || _photoCollection is null) return;
        PhotoList.SelectedItem = photo;
        OpenPhoto(photo, _photoCollection.Root);
    }

    private void TogglePhotoInfoPanel()
    {
        if (!_unified || !IsPhotoStageOpen) return;
        _photoInfoOpen = !_photoInfoOpen;
        PhotoInfoPanel.Visibility = _photoInfoOpen ? Visibility.Visible : Visibility.Collapsed;
        PhotoInfoCol.Width = _photoInfoOpen ? new GridLength(264) : new GridLength(0);
        PhotoInfoToggleButton.IsChecked = _photoInfoOpen;
        if (_photoInfoOpen) _ = RefreshPhotoInfoInspectorAsync();
    }

    private async Task RefreshPhotoInfoInspectorAsync()
    {
        if (!_unified || !_photoInfoOpen || _activePhoto is not { } photo || _photoCollection is not { } col) return;
        try
        {
            var info = new FileInfo(photo.Path);
            var dimensionsLabel = photo.DimensionsLabel;
            try
            {
                using var dimStream = LocalMusicFile.Open(col.Root, photo.Path);
                using var dimRas = dimStream.AsRandomAccessStream();
                var dimDecoder = await BitmapDecoder.CreateAsync(dimRas);
                if (dimDecoder.PixelWidth > 0 && dimDecoder.PixelHeight > 0)
                {
                    var mp = (dimDecoder.PixelWidth * (double)dimDecoder.PixelHeight) / 1_000_000.0;
                    dimensionsLabel = $"{dimDecoder.PixelWidth} × {dimDecoder.PixelHeight} px ({mp.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture)} MP)";
                }
            }
            catch { }

            var rows = PhotoExifAndHistogramService.BuildPhotoSummary(
                photo.Path,
                dimensionsLabel,
                photo.ExtensionBadge,
                info.Exists ? info.Length : 0,
                info.Exists ? info.LastWriteTime : default);

            PhotoExifRowsPanel.Children.Clear();
            foreach (var (k, v) in rows)
            {
                var line = new StackPanel { Spacing = 1 };
                line.Children.Add(new TextBlock { Text = k, FontSize = 11, Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 148, 163, 184)) });
                line.Children.Add(new TextBlock { Text = v, FontSize = 12, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White), TextWrapping = TextWrapping.Wrap });
                PhotoExifRowsPanel.Children.Add(line);
            }

            _photoSourcePixels ??= await DecodePhotoPixelsAsync(col.Root, photo.Path, maxDimension: 1400);
            if (!_photoInfoOpen || _activePhoto != photo) return;
            var bins = await Task.Run(() => PhotoExifAndHistogramService.ComputeLumaHistogram(_photoSourcePixels, 32));
            if (!_photoInfoOpen || _activePhoto != photo) return;

            PhotoHistogramBars.Children.Clear();
            var barBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(220, 96, 165, 250));
            foreach (var val in bins)
            {
                PhotoHistogramBars.Children.Add(new Microsoft.UI.Xaml.Shapes.Rectangle
                {
                    Width = 5,
                    Height = Math.Max(3.0, Math.Round(val * 64.0, 1)),
                    RadiusX = 1.5,
                    RadiusY = 1.5,
                    VerticalAlignment = VerticalAlignment.Bottom,
                    Fill = barBrush,
                });
            }
        }
        catch { }
    }

    private void OnPhotoSplitSliderChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_photoCompareOriginal) UpdatePhotoSplitCurtainVisual();
    }

    private void UpdatePhotoSplitCurtainVisual()
    {
        if (!_unified || PhotoOriginalImage is null || PhotoSplitDividerLine is null || PhotoSplitCompareBar is null) return;
        if (!_photoCompareOriginal)
        {
            PhotoSplitCompareBar.Visibility = Visibility.Collapsed;
            PhotoOriginalImage.Visibility = Visibility.Collapsed;
            PhotoSplitDividerLine.Visibility = Visibility.Collapsed;
            PhotoOriginalImage.Clip = null;
            return;
        }

        PhotoSplitCompareBar.Visibility = Visibility.Visible;
        PhotoOriginalImage.Visibility = Visibility.Visible;
        PhotoSplitDividerLine.Visibility = Visibility.Visible;

        var w = Math.Max(1.0, PhotoLightboxImage.ActualWidth > 0 ? PhotoLightboxImage.ActualWidth : 400.0);
        var h = Math.Max(1.0, PhotoLightboxImage.ActualHeight > 0 ? PhotoLightboxImage.ActualHeight : 300.0);
        var frac = Math.Clamp(PhotoSplitSlider.Value / 100.0, 0.02, 0.98);
        var splitX = w * frac;
        PhotoOriginalImage.Clip = new RectangleGeometry { Rect = new Rect(0, 0, splitX, h) };
        PhotoSplitDividerLine.Margin = new Thickness(splitX, 0, 0, 0);
    }

    // ==================== 4. SIDECARS HUB & UNIFIED CROSS-SYSTEM HISTORY SEARCH ====================

    private async Task ShowMediaSidecarsHubDialogAsync()
    {
        if (_modalDialogOpen || Root.XamlRoot is not { } root) return;
        var roots = new List<string>();
        if (_musicCollection is { Root.Length: > 0 } mc) roots.Add(mc.Root);
        if (_videoCollection is { Root.Length: > 0 } vc) roots.Add(vc.Root);
        var docs = Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);
        var vids = Environment.GetFolderPath(Environment.SpecialFolder.MyVideos);
        if (roots.Count == 0)
        {
            if (Directory.Exists(docs)) roots.Add(docs);
            if (Directory.Exists(vids)) roots.Add(vids);
        }

        var items = await Task.Run(() => MediaSidecarHubService.ScanSidecars(roots));
        var list = new ListView
        {
            ItemsSource = items.Select(i => $"{i.Kind} · {i.MediaTitle} ({i.CueCount} cues) — {i.SidecarFileName}").ToArray(),
            Height = 300,
        };
        if (items.Count == 0)
        {
            list.ItemsSource = new[] { "No .lrc, .srt, or .vtt sidecar files found in loaded Music/Video folders." };
        }
        AutomationProperties.SetAutomationId(list, "MediaSidecarsList");

        var panel = new StackPanel { Spacing = 8, MinWidth = 460 };
        panel.Children.Add(new TextBlock
        {
            Text = $"Found {items.Count} sidecar file(s) across Music & Video libraries.",
            FontSize = 12,
            Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        });
        panel.Children.Add(list);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Lyrics & Subtitles Sidecar Hub",
            Content = panel,
            CloseButtonText = "Close",
        };
        AutomationProperties.SetAutomationId(dlg, "MediaSidecarsDialog");

        _modalDialogOpen = true;
        try { await dlg.ShowAsync(); }
        finally { _modalDialogOpen = false; }
    }

    private async Task ShowUnifiedHistoryDialogAsync()
    {
        if (_modalDialogOpen || Root.XamlRoot is not { } root) return;
        EnsureCinemaStateLoaded();
        EnsureMusicStatsLoaded();

        var extra = new List<(string, string, string, string)>();
        foreach (var d in _recent.Take(40))
            extra.Add(("Folio", d.Title, d.PageLabel, d.Source.Path));
        foreach (var b in _browserHistory.Take(40))
            extra.Add(("Compass", b.Title, b.Host, b.Url));

        var searchBox = new TextBox { PlaceholderText = "Search Echo, Cinema, Folio & Compass history…", MaxLength = 120 };
        AutomationProperties.SetAutomationId(searchBox, "UnifiedHistorySearchBox");
        var list = new ListView { Height = 300 };
        AutomationProperties.SetAutomationId(list, "UnifiedHistoryList");

        void RefreshList()
        {
            var rows = MediaSidecarHubService.SearchUnifiedHistory(searchBox.Text, _videoWatchHistory, _musicPlayStats, extra);
            list.ItemsSource = rows.Count == 0
                ? new[] { "No history entries match this query." }
                : rows.Select(r => $"[{r.SystemName}] {r.Title} · {r.Subtitle}").ToArray();
        }
        searchBox.TextChanged += (_, _) => RefreshList();
        RefreshList();

        var panel = new StackPanel { Spacing = 8, MinWidth = 480 };
        panel.Children.Add(searchBox);
        panel.Children.Add(list);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Unified Cross-System History",
            Content = panel,
            CloseButtonText = "Close",
        };
        AutomationProperties.SetAutomationId(dlg, "UnifiedHistoryDialog");

        _modalDialogOpen = true;
        try { await dlg.ShowAsync(); }
        finally { _modalDialogOpen = false; }
    }
}
