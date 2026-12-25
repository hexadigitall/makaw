using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics.Imaging;
using Windows.Media;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.FileProperties;
using Windows.Storage.Streams;
using Windows.UI;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private readonly Dictionary<string, SmartMixDefinition> _smartMixes = new(StringComparer.OrdinalIgnoreCase);
    private DispatcherQueueTimer? _musicVizTimer;
    private double _musicVizPhase;
    private int _musicArtGeneration;
    private IRandomAccessStream? _musicThumbStream;
    private Brush? _defaultMusicDockBackground;
    private Color _musicAccentColor = Color.FromArgb(255, 88, 166, 255);

    private List<VideoWatchHistoryEntry> _videoWatchHistory = [];
    private Dictionary<string, string> _videoSeriesOverrides = new(StringComparer.OrdinalIgnoreCase);
    private CinemaPlaybackSettings _cinemaSettings = new();
    private List<VideoSeriesGroup> _videoSeriesGroups = [];
    private string _selectedVideoCategory = "All Videos";
    private bool _assigningVideoCategories;
    private bool _cinemaStateLoaded;
    private VideoItem? _nextEpisodeVideo;
    private SystemMediaTransportControls? _videoSmtc;

    private Control[] RegisterMediaCraftCommands()
    {
        if (!_unified) return [];
        Add("MusicEditTags", () => _ = ShowMusicTagEditorAsync(),
            () => _unified && CanBrowseMusic && SelectedTrack is not null && !_modalDialogOpen);
        Add("VideoSetSeries", () => _ = ShowSetVideoSeriesDialogAsync(),
            () => _unified && CanBrowseVideos && SelectedVideo is not null && !_modalDialogOpen);
        Add("VideoSettings", () => _ = ShowCinemaSettingsDialogAsync(),
            () => _unified && _panel == ShellPanel.Music && _mediaSection == MediaSection.Video && !_modalDialogOpen);
        Add("VideoNextEpisode", PlayNextEpisode,
            () => _unified && IsVideoStageOpen && _nextEpisodeVideo is not null);
        return [MusicEditTagsButton, VideoSetSeriesButton, VideoSettingsButton, VideoNextEpisodeButton, VideoNextEpisodeMenu];
    }

    // ---------- ECHO CRAFT (Smart Mixes, Artwork + Ambient Backdrop, Visualizer, Tag Editor) ----------

    private void RebuildSmartMixes()
    {
        _smartMixes.Clear();
        if (!_unified || _musicCollection is null) return;
        EnsureMusicStatsLoaded();
        foreach (var mix in MusicPlayStatsStore.BuildExtendedSmartMixes(_musicCollection.Tracks, _musicPlayStats))
        {
            _smartMixes[mix.Label] = mix;
        }
        RebuildMusicMixShelf();
    }

    private async Task LoadTrackArtworkAndBackdropAsync(MusicTrack track, int generation)
    {
        ResetTrackArtworkAndBackdrop(keepVisualizer: true);
        if (!_unified || _closing) return;

        try
        {
            var file = await StorageFile.GetFileFromPathAsync(track.Path).AsTask(_lifetime.Token);
            using var thumb = await file.GetThumbnailAsync(ThumbnailMode.MusicView, 160).AsTask(_lifetime.Token);
            if (generation != _musicArtGeneration || _closing || thumb is null || thumb.Size == 0 || thumb.Type != ThumbnailType.Image) return;

            var mem = new InMemoryRandomAccessStream();
            await RandomAccessStream.CopyAsync(thumb, mem).AsTask(_lifetime.Token);
            if (generation != _musicArtGeneration || _closing) { mem.Dispose(); return; }

            mem.Seek(0);
            var bmp = new BitmapImage();
            await bmp.SetSourceAsync(mem);
            if (generation != _musicArtGeneration || _closing) { mem.Dispose(); return; }

            _musicThumbStream?.Dispose();
            _musicThumbStream = mem;
            MusicDockArtImage.Source = bmp;
            MusicDockArtImage.Visibility = Visibility.Visible;
            MusicDockArtGlyph.Visibility = Visibility.Collapsed;
            if (_echoStageOpen && _playingTrack == track) SyncEchoNowPlayingStage(track);

            mem.Seek(0);
            _musicPlayer?.UpdateMetadata(track.Title, track.Artist, track.Album, RandomAccessStreamReference.CreateFromStream(mem));

            mem.Seek(0);
            var decoder = await BitmapDecoder.CreateAsync(mem);
            var pixelWidth = (int)Math.Min(decoder.PixelWidth, 160);
            var pixelHeight = (int)Math.Min(decoder.PixelHeight, 160);
            if (pixelWidth > 0 && pixelHeight > 0)
            {
                var transform = new BitmapTransform { ScaledWidth = (uint)pixelWidth, ScaledHeight = (uint)pixelHeight };
                var data = await decoder.GetPixelDataAsync(
                    BitmapPixelFormat.Bgra8,
                    BitmapAlphaMode.Straight,
                    transform,
                    ExifOrientationMode.IgnoreExifOrientation,
                    ColorManagementMode.DoNotColorManage);
                var bytes = data.DetachPixelData();
                if (generation != _musicArtGeneration || _closing) return;
                var (r, g, b) = MediaColorSampler.ExtractAccentRgb(bytes, pixelWidth, pixelHeight);
                ApplyMusicAmbientAccent(Color.FromArgb(255, r, g, b));
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException or NotSupportedException)
        {
            Debug.WriteLine($"Music artwork: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
    }

    private void ApplyMusicAmbientAccent(Color accent)
    {
        _musicAccentColor = accent;
        _defaultMusicDockBackground ??= MusicDock.Background;

        var dark = Root.ActualTheme != ElementTheme.Light;
        var baseR = dark ? 24 : 244;
        var baseG = dark ? 26 : 246;
        var baseB = dark ? 32 : 250;
        var blend = dark ? 0.24 : 0.14;

        var mix1 = Color.FromArgb(255,
            (byte)Math.Clamp((int)Math.Round(baseR * (1 - blend) + accent.R * blend), 0, 255),
            (byte)Math.Clamp((int)Math.Round(baseG * (1 - blend) + accent.G * blend), 0, 255),
            (byte)Math.Clamp((int)Math.Round(baseB * (1 - blend) + accent.B * blend), 0, 255));
        var mix2 = Color.FromArgb(255, (byte)baseR, (byte)baseG, (byte)baseB);

        MusicDock.Background = new LinearGradientBrush
        {
            StartPoint = new Windows.Foundation.Point(0, 0),
            EndPoint = new Windows.Foundation.Point(1, 0),
            GradientStops =
            {
                new GradientStop { Color = mix1, Offset = 0.0 },
                new GradientStop { Color = mix2, Offset = 0.55 },
            },
        };

        var vizBrush = new SolidColorBrush(accent);
        MusicVizBar0.Fill = vizBrush;
        MusicVizBar1.Fill = vizBrush;
        MusicVizBar2.Fill = vizBrush;
        MusicVizBar3.Fill = vizBrush;
        MusicVizBar4.Fill = vizBrush;
        if (_echoStageOpen && _playingTrack is { } activeT) SyncEchoNowPlayingStage(activeT);
    }

    private void ResetTrackArtworkAndBackdrop(bool keepVisualizer = false)
    {
        if (!_unified) return;
        _musicThumbStream?.Dispose();
        _musicThumbStream = null;
        MusicDockArtImage.Source = null;
        MusicDockArtImage.Visibility = Visibility.Collapsed;
        MusicDockArtGlyph.Visibility = Visibility.Visible;
        if (_defaultMusicDockBackground is not null) MusicDock.Background = _defaultMusicDockBackground;
        _musicAccentColor = Color.FromArgb(255, 88, 166, 255);
        var defaultFill = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["AccentTextFillColorPrimaryBrush"];
        MusicVizBar0.Fill = defaultFill;
        MusicVizBar1.Fill = defaultFill;
        MusicVizBar2.Fill = defaultFill;
        MusicVizBar3.Fill = defaultFill;
        MusicVizBar4.Fill = defaultFill;
        if (!keepVisualizer) UpdateMusicVisualizer(playing: false, hidePanel: true);
    }

    private void UpdateMusicVisualizer(bool playing, bool hidePanel = false)
    {
        if (!_unified || MusicVisualizerPanel is null) return;
        if (hidePanel || _playingTrack is null)
        {
            _musicVizTimer?.Stop();
            MusicVisualizerPanel.Visibility = Visibility.Collapsed;
            return;
        }

        MusicVisualizerPanel.Visibility = Visibility.Visible;
        if (playing)
        {
            if (_musicVizTimer is null)
            {
                _musicVizTimer = DispatcherQueue.CreateTimer();
                _musicVizTimer.Interval = TimeSpan.FromMilliseconds(90);
                _musicVizTimer.Tick += (_, _) => StepMusicVisualizerBars();
            }
            if (!_musicVizTimer.IsRunning) _musicVizTimer.Start();
        }
        else
        {
            _musicVizTimer?.Stop();
            MusicVizBar0.Height = 4;
            MusicVizBar1.Height = 6;
            MusicVizBar2.Height = 5;
            MusicVizBar3.Height = 7;
            MusicVizBar4.Height = 4;
        }
    }

    private void StepMusicVisualizerBars()
    {
        if (_closing || _playback?.State != MusicPlaybackState.Playing)
        {
            _musicVizTimer?.Stop();
            return;
        }
        _musicVizPhase += 0.42;
        MusicVizBar0.Height = 4 + 13 * (0.5 + 0.5 * Math.Sin(_musicVizPhase));
        MusicVizBar1.Height = 4 + 14 * (0.5 + 0.5 * Math.Sin(_musicVizPhase + 1.1));
        MusicVizBar2.Height = 4 + 15 * (0.5 + 0.5 * Math.Sin(_musicVizPhase + 2.2));
        MusicVizBar3.Height = 4 + 14 * (0.5 + 0.5 * Math.Sin(_musicVizPhase + 3.3));
        MusicVizBar4.Height = 4 + 13 * (0.5 + 0.5 * Math.Sin(_musicVizPhase + 4.4));
    }

    private async Task ShowMusicTagEditorAsync()
    {
        if (_modalDialogOpen || _closing || SelectedTrack is not { } track || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var titleBox = new TextBox { Header = "Title", Text = track.Title, MaxLength = 160 };
            var artistBox = new TextBox { Header = "Artist", Text = track.Artist, MaxLength = 160 };
            var albumBox = new TextBox { Header = "Album", Text = track.Album, MaxLength = 160 };
            var genreBox = new TextBox { Header = "Genre", Text = track.Genre, MaxLength = 80 };
            var yearBox = new TextBox { Header = "Year", Text = track.Year > 0 ? track.Year.ToString() : "", MaxLength = 6 };
            AutomationProperties.SetAutomationId(titleBox, "MusicTagTitleInput");
            AutomationProperties.SetAutomationId(artistBox, "MusicTagArtistInput");
            AutomationProperties.SetAutomationId(albumBox, "MusicTagAlbumInput");
            AutomationProperties.SetAutomationId(genreBox, "MusicTagGenreInput");
            AutomationProperties.SetAutomationId(yearBox, "MusicTagYearInput");

            var panel = new StackPanel { Spacing = 8, Width = 440 };
            panel.Children.Add(new TextBlock
            {
                Text = track.FileName,
                FontSize = 12,
                TextTrimming = TextTrimming.CharacterEllipsis,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            });
            panel.Children.Add(titleBox);
            panel.Children.Add(artistBox);
            panel.Children.Add(albumBox);
            panel.Children.Add(genreBox);
            panel.Children.Add(yearBox);

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Edit Track Tags",
                Content = panel,
                PrimaryButtonText = "Save Tags",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "MusicTagEditorDialog");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var parsedYear = uint.TryParse(yearBox.Text.Trim(), out var y) ? y : 0u;
            var edit = new AudioTagEdit(titleBox.Text, artistBox.Text, albumBox.Text, genreBox.Text, parsedYear);

            var wasPlayingThis = _playingTrack is not null && string.Equals(_playingTrack.Path, track.Path, StringComparison.OrdinalIgnoreCase);
            if (wasPlayingThis) StopMusic();

            var (ok, message) = await AudioTagEditor.SaveTagsAsync(track.Path, edit, _lifetime.Token);
            if (ok && _musicCollection is not null)
            {
                var updatedTrack = track with
                {
                    Title = string.IsNullOrWhiteSpace(edit.Title) ? track.Title : edit.Title.Trim(),
                    Artist = edit.Artist.Trim(),
                    Album = edit.Album.Trim(),
                    Genre = edit.Genre.Trim(),
                    Year = edit.Year,
                };
                var updatedTracks = _musicCollection.Tracks
                    .Select(t => string.Equals(t.Path, track.Path, StringComparison.OrdinalIgnoreCase) ? updatedTrack : t)
                    .OrderBy(t => t.Title, NaturalSortComparer.Instance)
                    .ThenBy(t => t.FileName, NaturalSortComparer.Instance)
                    .ToArray();
                _musicCollection = _musicCollection with { Tracks = updatedTracks };
                RebuildSmartMixes();
                RefreshPlaylistCombo();
                FilterMusic(updatedTrack.Path);
            }
            SetMusicMessage(message);
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
        }
    }

    // ---------- CINEMA CRAFT (Series Continuity, SMTC, Watch History, Manual Overrides, Settings) ----------

    private void EnsureCinemaStateLoaded()
    {
        if (_cinemaStateLoaded || string.IsNullOrEmpty(_profilePath)) return;
        _cinemaStateLoaded = true;
        EnsureVideoProgressLoaded();
        _videoWatchHistory = MediaIntelligence.LoadWatchHistory(_profilePath);
        _videoSeriesOverrides = MediaIntelligence.LoadSeriesOverrides(_profilePath);
        _cinemaSettings = MediaIntelligence.LoadCinemaSettings(_profilePath);
    }

    private void RefreshVideoCategoriesAndBadges()
    {
        if (!_unified || _videoCollection is null) return;
        EnsureCinemaStateLoaded();

        var pairs = _videoCollection.Videos.Select(v => (v.Path, v.FileName)).ToArray();
        _videoSeriesGroups = VideoSeriesContinuity.BuildSeriesGroups(pairs, _videoSeriesOverrides).ToList();
        var watchedSet = new HashSet<string>(_videoWatchHistory.Select(h => h.Path), StringComparer.OrdinalIgnoreCase);

        foreach (var video in _videoCollection.Videos)
        {
            _videoSeriesOverrides.TryGetValue(video.Path, out var ov);
            var meta = VideoTitleParser.Parse(video.FileName, ov);
            var badgeParts = new List<string>(2);
            if (!string.IsNullOrEmpty(meta.BadgeText)) badgeParts.Add(meta.BadgeText);
            if (_videoProgress.TryGetValue(video.Path, out var resumeSec) && resumeSec > 3)
            {
                badgeParts.Add($"Resume {MusicTrack.FormatTime(TimeSpan.FromSeconds(resumeSec))}");
                video.ResumeLabel = $"Resume {MusicTrack.FormatTime(TimeSpan.FromSeconds(resumeSec))}";
                video.ResumePercent = video.Duration is { TotalSeconds: > 1 } d
                    ? Math.Clamp(resumeSec / d.TotalSeconds * 100.0, 2.0, 99.0)
                    : 25.0;
                video.IsWatched = false;
            }
            else if (watchedSet.Contains(video.Path))
            {
                badgeParts.Add("Watched");
                video.ResumeLabel = "";
                video.ResumePercent = 0;
                video.IsWatched = true;
            }
            else
            {
                video.ResumeLabel = "";
                video.ResumePercent = 0;
                video.IsWatched = false;
            }
            video.SeriesBadge = string.Join(" · ", badgeParts);
        }

        _assigningVideoCategories = true;
        try
        {
            var options = new List<string> { "All Videos", "Continue Watching", "Watch History", "Standalone" };
            options.AddRange(_videoSeriesGroups.Select(g => g.Label));
            VideoCategoryCombo.ItemsSource = options;
            if (options.Contains(_selectedVideoCategory))
                VideoCategoryCombo.SelectedItem = _selectedVideoCategory;
            else
            {
                _selectedVideoCategory = "All Videos";
                VideoCategoryCombo.SelectedIndex = 0;
            }
        }
        finally
        {
            _assigningVideoCategories = false;
        }
        SyncVideoFilterPillsAndCombo();
        RefreshContinueWatchingShelfAndGapBanner();
    }

    private IEnumerable<VideoItem> ApplyVideoCategoryFilter(IEnumerable<VideoItem> source)
    {
        if (!_unified) return source;
        EnsureCinemaStateLoaded();
        var list = source.ToArray();

        if (_selectedVideoCategory == "Continue Watching")
        {
            return list.Where(v => _videoProgress.TryGetValue(v.Path, out var sec) && sec > 3)
                .OrderBy(v => v.Title, NaturalSortComparer.Instance);
        }

        if (_selectedVideoCategory == "Watch History")
        {
            var order = _videoWatchHistory
                .Select((entry, index) => (entry.Path, index))
                .ToDictionary(x => x.Path, x => x.index, StringComparer.OrdinalIgnoreCase);
            return list.Where(v => order.ContainsKey(v.Path))
                .OrderBy(v => order[v.Path]);
        }

        if (_selectedVideoCategory == "Standalone")
        {
            return list.Where(v =>
            {
                _videoSeriesOverrides.TryGetValue(v.Path, out var ov);
                return !VideoTitleParser.Parse(v.FileName, ov).IsSeries;
            }).OrderBy(v => v.Title, NaturalSortComparer.Instance);
        }

        var series = _videoSeriesGroups.FirstOrDefault(g => g.Label == _selectedVideoCategory);
        if (series is not null)
        {
            var order = series.VideoPaths
                .Select((path, index) => (path, index))
                .ToDictionary(x => x.path, x => x.index, StringComparer.OrdinalIgnoreCase);
            return list.Where(v => order.ContainsKey(v.Path))
                .OrderBy(v => order[v.Path]);
        }

        return list.OrderBy(v => v.Title, NaturalSortComparer.Instance);
    }

    private void OnVideoCategoryChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_assigningVideoCategories) return;
        _selectedVideoCategory = VideoCategoryCombo.SelectedItem as string ?? "All Videos";
        SyncVideoFilterPillsAndCombo();
        RefreshContinueWatchingShelfAndGapBanner();
        FilterVideos(SelectedVideo?.Path);
    }

    private void UpdateActiveVideoSeriesContinuity(VideoItem video)
    {
        if (!_unified) return;
        EnsureCinemaStateLoaded();
        _videoWatchHistory = MediaIntelligence.RecordWatchHistory(
            _profilePath,
            video.Path,
            video.Title,
            _pendingVideoResumeSec,
            video.Duration?.TotalSeconds ?? 0);

        VideoItem? next = null;
        if (_videoCollection is not null)
        {
            var pairs = _videoCollection.Videos.Select(v => (v.Path, v.FileName)).ToArray();
            var nextPath = VideoSeriesContinuity.FindNextEpisodePath(video.Path, pairs, _videoSeriesOverrides);
            if (!string.IsNullOrEmpty(nextPath))
            {
                next = _videoCollection.Videos.FirstOrDefault(v => string.Equals(v.Path, nextPath, StringComparison.OrdinalIgnoreCase));
            }
        }
        _nextEpisodeVideo = next;
        VideoNextEpisodeButton.Visibility = next is not null ? Visibility.Visible : Visibility.Collapsed;
        ToolTipService.SetToolTip(VideoNextEpisodeButton, next is null ? "No next episode" : $"Next Episode: {next.Title}");
        RefreshCommands();
    }

    private void ConfigureVideoSmtc(VideoItem video, VideoItem? nextEpisode)
    {
        if (_videoPlayer is null) return;
        try
        {
            var smtc = _videoPlayer.SystemMediaTransportControls;
            smtc.IsEnabled = true;
            smtc.IsPlayEnabled = true;
            smtc.IsPauseEnabled = true;
            smtc.IsNextEnabled = nextEpisode is not null;
            smtc.PlaybackStatus = MediaPlaybackStatus.Playing;
            var updater = smtc.DisplayUpdater;
            updater.Type = MediaPlaybackType.Video;
            updater.VideoProperties.Title = video.Title;
            updater.Update();
            smtc.ButtonPressed += OnVideoSmtcButtonPressed;
            _videoSmtc = smtc;
        }
        catch { }
    }

    private void OnVideoSmtcButtonPressed(SystemMediaTransportControls sender, SystemMediaTransportControlsButtonPressedEventArgs args)
    {
        switch (args.Button)
        {
            case SystemMediaTransportControlsButton.Play:
            case SystemMediaTransportControlsButton.Pause:
                DispatcherQueue.TryEnqueue(() => Execute("VideoPlayPause"));
                break;
            case SystemMediaTransportControlsButton.Next:
                DispatcherQueue.TryEnqueue(() => Execute("VideoNextEpisode"));
                break;
        }
    }

    private void DisposeVideoSmtc()
    {
        if (_videoSmtc is not { } smtc) return;
        try
        {
            smtc.ButtonPressed -= OnVideoSmtcButtonPressed;
            smtc.PlaybackStatus = MediaPlaybackStatus.Closed;
            smtc.IsEnabled = false;
        }
        catch { }
        _videoSmtc = null;
    }

    private void OnVideoMediaEnded(MediaPlayer sender, object args)
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_closing || _activeVideo is null) return;
            if (_videoSmtc is { } smtc)
            {
                try { smtc.PlaybackStatus = MediaPlaybackStatus.Stopped; } catch { }
            }
            if (_unified && _cinemaSettings.AutoNextEpisode && _nextEpisodeVideo is not null)
            {
                StartVideoUpNextCountdown();
            }
        });
    }

    private void PlayNextEpisode()
    {
        if (_nextEpisodeVideo is not { } next || _videoCollection is null) return;
        SaveActiveVideoProgress();
        OpenVideo(next, _videoCollection.Root);
    }

    private async Task ShowSetVideoSeriesDialogAsync()
    {
        if (_modalDialogOpen || _closing || SelectedVideo is not { } video || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            EnsureCinemaStateLoaded();
            _videoSeriesOverrides.TryGetValue(video.Path, out var existing);
            var parsed = VideoTitleParser.Parse(video.FileName, existing);

            var seriesBox = new TextBox
            {
                Header = "Series name",
                Text = existing ?? parsed.SeriesName,
                PlaceholderText = "e.g., Cosmos",
                MaxLength = 120,
            };
            AutomationProperties.SetAutomationId(seriesBox, "VideoSeriesInput");

            var panel = new StackPanel { Spacing = 8, Width = 420 };
            panel.Children.Add(new TextBlock
            {
                Text = video.FileName,
                FontSize = 12,
                TextTrimming = TextTrimming.CharacterEllipsis,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            });
            panel.Children.Add(seriesBox);

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Set Video Series",
                Content = panel,
                PrimaryButtonText = "Save Series",
                SecondaryButtonText = "Reset to Auto",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "VideoSeriesDialog");
            var res = await dialog.ShowAsync();
            if (res == ContentDialogResult.Primary)
            {
                var name = seriesBox.Text.Trim();
                if (name.Length == 0) { SetVideoMessage("Enter a series name or choose Reset to Auto."); return; }
                MediaIntelligence.SetSeriesOverride(_profilePath, _videoSeriesOverrides, video.Path, name);
                RefreshVideoCategoriesAndBadges();
                FilterVideos(video.Path);
                SetVideoMessage($"Assigned '{video.Title}' to series '{name}'.");
            }
            else if (res == ContentDialogResult.Secondary)
            {
                MediaIntelligence.SetSeriesOverride(_profilePath, _videoSeriesOverrides, video.Path, "");
                RefreshVideoCategoriesAndBadges();
                FilterVideos(video.Path);
                SetVideoMessage($"Reset series classification for '{video.Title}' to automatic detection.");
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
        }
    }

    private async Task ShowCinemaSettingsDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            EnsureCinemaStateLoaded();
            var speeds = new[] { 0.5, 1.0, 1.25, 1.5, 2.0 };
            var speedCombo = new ComboBox
            {
                Header = "Default playback speed",
                ItemsSource = speeds.Select(s => $"{s:0.##}x").ToList(),
                SelectedIndex = Math.Max(0, Array.IndexOf(speeds, _cinemaSettings.DefaultSpeed)),
                HorizontalAlignment = HorizontalAlignment.Stretch,
            };
            AutomationProperties.SetAutomationId(speedCombo, "VideoSettingsSpeedCombo");

            var autoResume = new CheckBox { Content = "Automatically resume from last saved position", IsChecked = _cinemaSettings.AutoResume };
            var autoNext = new CheckBox { Content = "Automatically play next episode in series", IsChecked = _cinemaSettings.AutoNextEpisode };
            var autoSubs = new CheckBox { Content = "Automatically enable sibling .srt / .vtt subtitles", IsChecked = _cinemaSettings.AutoSubtitles };
            AutomationProperties.SetAutomationId(autoResume, "VideoSettingsAutoResumeToggle");
            AutomationProperties.SetAutomationId(autoNext, "VideoSettingsAutoNextToggle");
            AutomationProperties.SetAutomationId(autoSubs, "VideoSettingsAutoSubToggle");

            var clearHistoryBtn = new Button { Content = "Clear Watch History" };
            AutomationProperties.SetAutomationId(clearHistoryBtn, "VideoSettingsClearHistoryButton");
            var clearStatus = new TextBlock
            {
                Text = $"{_videoWatchHistory.Count} watch history record(s) saved.",
                FontSize = 12,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            clearHistoryBtn.Click += (_, _) =>
            {
                MediaIntelligence.ClearWatchHistory(_profilePath);
                _videoWatchHistory.Clear();
                RefreshVideoCategoriesAndBadges();
                FilterVideos(SelectedVideo?.Path);
                clearStatus.Text = "Watch history cleared.";
            };

            var panel = new StackPanel { Spacing = 10, Width = 420 };
            panel.Children.Add(speedCombo);
            panel.Children.Add(autoResume);
            panel.Children.Add(autoNext);
            panel.Children.Add(autoSubs);
            panel.Children.Add(clearHistoryBtn);
            panel.Children.Add(clearStatus);

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Cinema Playback Settings",
                Content = panel,
                PrimaryButtonText = "Save",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "VideoSettingsDialog");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var speedIdx = Math.Clamp(speedCombo.SelectedIndex, 0, speeds.Length - 1);
            _cinemaSettings = new CinemaPlaybackSettings
            {
                DefaultSpeed = speeds[speedIdx],
                AutoResume = autoResume.IsChecked == true,
                AutoNextEpisode = autoNext.IsChecked == true,
                AutoSubtitles = autoSubs.IsChecked == true,
            };
            MediaIntelligence.SaveCinemaSettings(_profilePath, _cinemaSettings);
            SetVideoMessage($"Saved Cinema settings ({_cinemaSettings.DefaultSpeed:0.##}x default speed).");
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
        }
    }
}
