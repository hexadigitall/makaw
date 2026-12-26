using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Media;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.FileProperties;
using Microsoft.Windows.Storage.Pickers;
using Windows.Storage.Streams;
using Windows.System;
using Windows.UI.Core;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private enum MediaSection { Music, Video }

    private static readonly double[] VideoSpeedSteps = [1.0, 1.25, 1.5, 2.0, 0.5];
    private static readonly double[] VideoSubOffsetSteps = [0.0, 0.5, 1.0, -0.5, -1.0];
    private static readonly float[] PhotoZoomLadder = [0.25f, 0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f, 3.0f, 4.0f, 6.0f, 8.0f];

    private MediaSection _mediaSection = MediaSection.Music;
    private bool _photoPanning;
    private Windows.Foundation.Point _photoPanStartPoint;
    private double _photoPanStartH;
    private double _photoPanStartV;
    private bool _photoHighResLoaded;
    private VideoCollection? _videoCollection;
    private PhotoCollection? _photoCollection;
    private VideoItem? _activeVideo;
    private MediaPlayer? _videoPlayer;
    private MediaSource? _videoSource;
    private IRandomAccessStream? _videoRandomStream;
    private FileStream? _videoFileStream;
    private DispatcherQueueTimer? _videoTimer;
    private bool _updatingVideoScrub;
    private bool _videoMuted;
    private double _videoSpeed = 1.0;
    private IReadOnlyList<SubtitleCue> _videoSubtitles = [];
    private bool _videoSubtitlesEnabled;
    private double _videoSubOffsetSec;
    private double _pendingVideoResumeSec;
    private Dictionary<string, double> _videoProgress = new(StringComparer.OrdinalIgnoreCase);
    private bool _videoProgressLoaded;

    private string VideoProgressStorePath => Path.Combine(_profilePath, "video-progress.json");

    private PhotoItem? _activePhoto;
    private PhotoItem[] _visiblePhotos = [];
    private double _photoAngle;
    private int _photoLoadGeneration;
    private int _photoThumbGeneration;
    private int _videoThumbGeneration;
    private bool _videoUserPickedCustomFolder;
    private bool _autoLoadedMusic, _autoLoadedVideos, _autoLoadedPhotos;

    private bool IsVideoStageOpen => _unified && _panel == ShellPanel.Music && _mediaSection == MediaSection.Video && _activeVideo is not null;
    private bool IsEchoStageOpen => _unified && _panel == ShellPanel.Music && _echoStageOpen;
    private bool IsPhotoStageOpen => _unified && _panel == ShellPanel.Gallery && _activePhoto is not null;
    private bool IsMediaStageOpen => IsVideoStageOpen || IsEchoStageOpen;

    private VideoItem? SelectedVideo => VideoList.SelectedItem as VideoItem;
    private PhotoItem? SelectedPhoto => PhotoList.SelectedItem as PhotoItem;
    private bool CanBrowseVideos => _unified && CanWork && _panel == ShellPanel.Music && _mediaSection == MediaSection.Video && _activeVideo is null;
    private bool CanBrowsePhotos => _unified && CanWork && _panel == ShellPanel.Gallery && _activePhoto is null;

    private Control[] RegisterMediaCommands()
    {
        if (!_musicPreview) return [];
        if (_unified) MediaSectionSwitcher.Visibility = Visibility.Visible;
        GalleryNavigation.Visibility = _unified ? Visibility.Visible : Visibility.Collapsed;

        Add("MediaTabMusicCmd", () => SelectMediaSection(MediaSection.Music), () => _unified && !_closing && !StudioModalOrWork);
        Add("MediaTabVideoCmd", () => SelectMediaSection(MediaSection.Video), () => _unified && !_closing && !StudioModalOrWork);
        Add("Gallery", ShowGallery, () => _unified && _initialized && !_closing && !StudioModalOrWork, VirtualKey.Number6);

        Add("VideoChoose", StartVideoPicker, () => CanBrowseVideos);
        Add("VideoRefresh", () => ReadVideos(_videoCollection!.Root, SelectedVideo?.Path), () => CanBrowseVideos && _videoCollection is not null);
        Add("VideoPlaySelected", () => { if (SelectedVideo is { } v && _videoCollection is { } c) OpenVideo(v, c.Root); },
            () => CanBrowseVideos && SelectedVideo is not null);
        Add("VideoBack", CloseVideoPlayer, () => IsVideoStageOpen);
        Add("VideoPlayPause", ToggleVideoPlayPause, () => IsVideoStageOpen && _videoPlayer is not null);
        Add("VideoRewind", () => SeekVideoBy(TimeSpan.FromSeconds(-10)), () => IsVideoStageOpen && CanSeekVideo());
        Add("VideoForward", () => SeekVideoBy(TimeSpan.FromSeconds(10)), () => IsVideoStageOpen && CanSeekVideo());
        Add("VideoSpeed", CycleVideoSpeed, () => IsVideoStageOpen && _videoPlayer is not null);
        Add("VideoMute", ToggleVideoMute, () => IsVideoStageOpen && _videoPlayer is not null);
        Add("VideoSubtitleToggle", ToggleVideoSubtitles, () => IsVideoStageOpen);
        Add("VideoLoadSubtitle", () => _ = PickVideoSubtitleAsync(), () => IsVideoStageOpen);
        Add("VideoSubOffsetCycle", CycleVideoSubOffset, () => IsVideoStageOpen);

        Add("PhotoChoose", StartPhotoPicker, () => CanBrowsePhotos);
        Add("PhotoRefresh", () => ReadPhotos(_photoCollection!.Root, SelectedPhoto?.Path), () => CanBrowsePhotos && _photoCollection is not null);
        Add("PhotoOpenSelected", () => { if (SelectedPhoto is { } p && _photoCollection is { } c) OpenPhoto(p, c.Root); },
            () => CanBrowsePhotos && SelectedPhoto is not null);
        Add("PhotoBack", ClosePhotoLightbox, () => IsPhotoStageOpen);
        Add("PhotoPrev", () => StepPhoto(-1), () => IsPhotoStageOpen && CanStepPhoto(-1));
        Add("PhotoNext", () => StepPhoto(1), () => IsPhotoStageOpen && CanStepPhoto(1));
        Add("PhotoZoomIn", () => StepPhotoZoomDirection(1), () => IsPhotoStageOpen);
        Add("PhotoZoomOut", () => StepPhotoZoomDirection(-1), () => IsPhotoStageOpen);
        Add("PhotoZoomFit", ResetPhotoZoomToFit, () => IsPhotoStageOpen);
        Add("PhotoRotate", RotatePhoto, () => IsPhotoStageOpen);

        PhotoZoomViewer.AddHandler(UIElement.PointerWheelChangedEvent, new PointerEventHandler(OnPhotoViewportPointerWheelChanged), handledEventsToo: true);

        return
        [
            MediaTabMusic, MediaTabVideo, GalleryNavigation,
            VideoChoose, VideoRefresh, VideoPlaySelected, VideoBackButton, VideoPlayPauseButton,
            VideoRewindButton, VideoForwardButton, VideoSpeedButton, VideoMuteButton,
            VideoSubtitleButton, VideoLoadSubtitleButton, VideoSubOffsetButton,
            PhotoChoose, PhotoRefresh, PhotoOpenSelected, PhotoBackButton, PhotoPrevButton,
            PhotoNextButton, PhotoZoomInButton, PhotoZoomOutButton, PhotoZoomFitButton, PhotoRotateButton
        ];
    }

    private void ShowGallery()
    {
        if (!_unified) return;
        ShowPanel(ShellPanel.Gallery);
        if (!IsPhotoStageOpen) FocusPhotoLibrary();
    }

    private void SelectMediaSection(MediaSection section)
    {
        if (!_unified && section != MediaSection.Music) return;
        if (_unified && _echoStageOpen && section != MediaSection.Music) _echoStageOpen = false;
        _mediaSection = section;
        if (_panel != ShellPanel.Music) ShowPanel(ShellPanel.Music);
        else
        {
            UpdateMediaSurface();
            UpdateLayout();
        }
        EnsureMediaLibraryPopulated(section);
        if (section == MediaSection.Music) FocusMusic();
        else if (section == MediaSection.Video && !IsVideoStageOpen) FocusVideoLibrary();
    }

    private void EnsureMediaLibraryPopulated(MediaSection section)
    {
        if (!_unified) return;
        if (section == MediaSection.Music && _musicCollection is null && !_autoLoadedMusic)
        {
            _autoLoadedMusic = true;
            _musicUserPickedCustomFolder = false;
            var myMusic = Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);
            var dlRoot = CurrentDownloadsRoot();
            var folder = Directory.Exists(myMusic) ? myMusic : (Directory.Exists(dlRoot) ? dlRoot : null);
            if (folder is not null) _ = AutoLoadMusicAsync(folder);
        }
        else if (section == MediaSection.Video && _videoCollection is null && !_autoLoadedVideos)
        {
            _autoLoadedVideos = true;
            _videoUserPickedCustomFolder = false;
            var myVideos = Environment.GetFolderPath(Environment.SpecialFolder.MyVideos);
            var dlRoot = CurrentDownloadsRoot();
            var folder = Directory.Exists(myVideos) ? myVideos : (Directory.Exists(dlRoot) ? dlRoot : null);
            if (folder is not null) _ = AutoLoadVideosAsync(folder);
        }
    }

    private void EnsureGalleryPopulated()
    {
        if (!_unified || _photoCollection is not null || _autoLoadedPhotos) return;
        _autoLoadedPhotos = true;
        var folder = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
        if (Directory.Exists(folder)) _ = AutoLoadPhotosAsync(folder);
    }

    private async Task AutoLoadMusicAsync(string folder)
    {
        try { await LoadMusicAsync(folder, null, _lifetime.Token); }
        catch (OperationCanceledException) { }
    }

    private async Task AutoLoadVideosAsync(string folder)
    {
        try { await LoadVideosAsync(folder, null, _lifetime.Token); }
        catch (OperationCanceledException) { }
    }

    private async Task AutoLoadPhotosAsync(string folder)
    {
        try { await LoadPhotosAsync(folder, null, _lifetime.Token); }
        catch (OperationCanceledException) { }
    }

    private void UpdateMediaSurface()
    {
        var section = _unified ? _mediaSection : MediaSection.Music;
        MediaTabMusic.IsChecked = section == MediaSection.Music;
        MediaTabVideo.IsChecked = section == MediaSection.Video;

        MediaTopChrome.Visibility = _unified || IsMediaStageOpen ? Visibility.Collapsed : Visibility.Visible;
        if (_unified && LoungeLibraryBar is not null)
            LoungeLibraryBar.Visibility = !IsVideoStageOpen && !IsEchoStageOpen ? Visibility.Visible : Visibility.Collapsed;

        MusicSectionView.Visibility = section == MediaSection.Music && !IsEchoStageOpen ? Visibility.Visible : Visibility.Collapsed;
        VideoSectionView.Visibility = section == MediaSection.Video && !IsEchoStageOpen ? Visibility.Visible : Visibility.Collapsed;

        if (_unified)
        {
            Grid.SetRow(VideoSectionView, IsVideoStageOpen ? 0 : 1);
            Grid.SetRowSpan(VideoSectionView, IsVideoStageOpen ? 2 : 1);
        }

        VideoLibraryView.Visibility = _activeVideo is null ? Visibility.Visible : Visibility.Collapsed;
        VideoPlayerStage.Visibility = _activeVideo is not null ? Visibility.Visible : Visibility.Collapsed;
        VideoBackButton.Visibility = IsVideoStageOpen ? Visibility.Visible : Visibility.Collapsed;
        VideoPlayerTitle.Visibility = IsVideoStageOpen ? Visibility.Visible : Visibility.Collapsed;

        if (_panel == ShellPanel.Music)
        {
            TitleBarContext.Text = section switch
            {
                MediaSection.Video when _activeVideo is { } v => v.Title,
                _ => _unified ? "" : "Media Library · Music",
            };
        }
        UpdateMusicDockVisibility();
        UpdateTitleNavigation();
    }

    private void UpdateGallerySurface()
    {
        PhotoLibraryView.Visibility = _activePhoto is null ? Visibility.Visible : Visibility.Collapsed;
        PhotoLightboxStage.Visibility = _activePhoto is not null ? Visibility.Visible : Visibility.Collapsed;
        PhotoBackButton.Visibility = IsPhotoStageOpen ? Visibility.Visible : Visibility.Collapsed;
        PhotoLightboxTitle.Visibility = IsPhotoStageOpen ? Visibility.Visible : Visibility.Collapsed;
        PhotoMetaText.Visibility = IsPhotoStageOpen ? Visibility.Visible : Visibility.Collapsed;
        if (_panel == ShellPanel.Gallery) TitleBarContext.Text = _unified ? "" : "Image Gallery";
        UpdateTitleNavigation();
    }

    private async Task OpenMediaFileAsync(string path, CancellationToken token)
    {
        var folder = Path.GetDirectoryName(path);
        if (string.IsNullOrEmpty(folder)) throw new FileNotFoundException();

        if (PhotoItem.IsPhotoPath(path))
        {
            var loaded = await LoadPhotosAsync(folder, path, token);
            if (!loaded) throw new IOException("Could not read photo folder.");
            ShowPanel(ShellPanel.Gallery);
            if (SelectedPhoto is { } photo && _photoCollection is { } col) OpenPhoto(photo, col.Root);
            else UpdateGallerySurface();
            return;
        }

        if (VideoItem.IsVideoPath(path))
        {
            var loaded = await LoadVideosAsync(folder, path, token);
            if (!loaded) throw new IOException("Could not read video folder.");
            ShowPanel(ShellPanel.Music);
            _mediaSection = MediaSection.Video;
            if (SelectedVideo is { } video && _videoCollection is { } col) OpenVideo(video, col.Root);
            else UpdateMediaSurface();
            return;
        }

        if (MusicTrack.ContentTypeFor(path) is not null)
        {
            var loaded = await LoadMusicAsync(folder, path, token);
            if (!loaded) throw new IOException("Could not read music folder.");
            ShowPanel(ShellPanel.Music);
            _mediaSection = MediaSection.Music;
            UpdateMediaSurface();
            Execute("MusicPlaySelected");
        }
    }

    // ---- VIDEO LIBRARY & PLAYER ----

    private void FocusVideoLibrary()
    {
        if (_panel != ShellPanel.Music || _mediaSection != MediaSection.Video || IsVideoStageOpen) return;
        if (SelectedVideo is { } row) VideoList.ScrollIntoView(row);
        if (VideoList.Items.Count > 0 && VideoList.Focus(FocusState.Programmatic)) return;
        VideoChoose.Focus(FocusState.Programmatic);
    }

    private void StartVideoPicker()
    {
        var previous = Root.XamlRoot is { } root ? FocusManager.GetFocusedElement(root) as Control : null;
        var loaded = false;
        StartWork(async token =>
        {
            string? path;
            try { path = await DocumentPicker.PickFolderAsync(AppWindow.Id, token); }
            catch (Exception ex) when (ex is COMException or UnauthorizedAccessException)
            {
                token.ThrowIfCancellationRequested();
                SetVideoMessage("Windows couldn’t open the folder picker. Try Choose Folder again.");
                return;
            }
            if (path is not null)
            {
                _videoUserPickedCustomFolder = !IsDefaultVideoRoot(path);
                loaded = await LoadVideosAsync(path, null, token);
            }
        }, () =>
        {
            if (_panel != ShellPanel.Music || _mediaSection != MediaSection.Video) return;
            if (loaded) FocusVideoLibrary(); else RestorePickerFocus(previous, VideoChoose);
        });
    }

    private bool IsDefaultVideoRoot(string path)
    {
        try
        {
            var full = Path.GetFullPath(path).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            var myVideos = Environment.GetFolderPath(Environment.SpecialFolder.MyVideos);
            if (!string.IsNullOrWhiteSpace(myVideos) &&
                string.Equals(full, Path.GetFullPath(myVideos).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar), StringComparison.OrdinalIgnoreCase))
                return true;
            var dlRoot = CurrentDownloadsRoot();
            if (!string.IsNullOrWhiteSpace(dlRoot) &&
                string.Equals(full, Path.GetFullPath(dlRoot).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar), StringComparison.OrdinalIgnoreCase))
                return true;
        }
        catch { }
        return false;
    }

    private string ResolveVideoAllowedRoot(string collectionRoot, string videoPath)
    {
        static bool IsUnder(string rootDir, string filePath)
        {
            if (string.IsNullOrWhiteSpace(rootDir)) return false;
            try
            {
                var normRoot = Path.GetFullPath(rootDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
                var normFile = Path.GetFullPath(filePath);
                return normFile.StartsWith(normRoot, StringComparison.OrdinalIgnoreCase);
            }
            catch { return false; }
        }

        if (IsUnder(collectionRoot, videoPath)) return collectionRoot;
        var dlRoot = CurrentDownloadsRoot();
        if (IsUnder(dlRoot, videoPath)) return dlRoot;
        if (IsUnder(EchoPlaylistDownloadManager.DefaultDownloadsRoot, videoPath)) return EchoPlaylistDownloadManager.DefaultDownloadsRoot;
        var myVideos = Environment.GetFolderPath(Environment.SpecialFolder.MyVideos);
        if (IsUnder(myVideos, videoPath)) return myVideos;
        return Path.GetDirectoryName(videoPath) ?? collectionRoot;
    }

    private void ReadVideos(string root, string? selected) =>
        StartWork(async token => { await LoadVideosAsync(root, selected, token); }, FocusVideoLibrary);

    private async Task<bool> LoadVideosAsync(string root, string? selected, CancellationToken token)
    {
        SetVideoMessage("Reading videos in folder…");
        try
        {
            List<string> extraRoots = [];
            List<string> extraFiles = [];
            if (_unified)
            {
                var dlRoot = CurrentDownloadsRoot();
                if (!_videoUserPickedCustomFolder && !string.IsNullOrWhiteSpace(dlRoot) && Directory.Exists(dlRoot))
                    extraRoots.Add(dlRoot);
                var mgr = _echoDownloadManager ?? (string.IsNullOrWhiteSpace(_profilePath) ? null : EnsureEchoDownloadManager());
                if (mgr is not null && !_videoUserPickedCustomFolder)
                    extraFiles.AddRange(mgr.CompletedVideoFiles());
            }

            var collection = await Task.Run(
                () => MediaLibrary.ReadVideosUnifiedAsync(root, extraRoots, extraFiles, token),
                token);
            token.ThrowIfCancellationRequested();
            _videoCollection = collection;
            EnsureCinemaStateLoaded();
            RefreshVideoCategoriesAndBadges();
            var hasSeparateDl = extraRoots.Any(r =>
                !string.Equals(Path.GetFullPath(r).TrimEnd(Path.DirectorySeparatorChar), Path.GetFullPath(collection.Root).TrimEnd(Path.DirectorySeparatorChar), StringComparison.OrdinalIgnoreCase));
            VideoFolder.Text = hasSeparateDl ? "Videos + Downloads" : collection.Root;
            ToolTipService.SetToolTip(VideoFolder, hasSeparateDl ? $"{collection.Root}\n{string.Join("\n", extraRoots)}" : collection.Root);
            FilterVideos(selected);
            RefreshHomeDashboard();
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException or COMException)
        {
            token.ThrowIfCancellationRequested();
            SetVideoMessage("Makaw couldn’t read videos from that folder. Check access or choose another folder.");
            return false;
        }
    }

    private void FilterVideos(string? selected)
    {
        if (_videoCollection is not { } snapshot) return;
        var query = VideoSearch.Text.Trim();
        var rows = ApplyVideoCategoryFilter(snapshot.Videos).Where(v => v.Matches(query)).ToArray();
        VideoList.ItemsSource = rows;
        VideoList.SelectedItem = rows.FirstOrDefault(v => string.Equals(v.Path, selected, StringComparison.OrdinalIgnoreCase));
        if (_unified && VideoDetailsList is not null)
        {
            VideoDetailsList.ItemsSource = rows;
            if (_videoDetailsMode) VideoDetailsList.SelectedItem = VideoList.SelectedItem;
        }
        var summary = rows.Length == 0
            ? (query.Length == 0 ? "No supported videos (MP4, MKV, WEBM, MOV, WMV, AVI) in this folder." : "No videos match this filter.")
            : (rows.Length == 1 ? "1 video" : $"{rows.Length} videos");
        SetVideoMessage(snapshot.IsPartial ? $"Partial folder listing · {summary}." : summary);
        _ = LoadVideoThumbnailsAsync(snapshot.Root, rows, ++_videoThumbGeneration);
    }

    private async Task LoadVideoThumbnailsAsync(string root, VideoItem[] items, int generation)
    {
        foreach (var item in items.Take(36))
        {
            if (generation != _videoThumbGeneration || _closing) return;
            if (item.Thumbnail is not null) continue;
            try
            {
                var file = await StorageFile.GetFileFromPathAsync(item.Path);
                using var thumb = await file.GetThumbnailAsync(ThumbnailMode.VideosView, 240);
                if (thumb is not null && thumb.Size > 0)
                {
                    var bmp = new BitmapImage();
                    await bmp.SetSourceAsync(thumb);
                    if (generation == _videoThumbGeneration && !_closing) item.Thumbnail = bmp;
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException) { }
        }
    }

    private void OnVideoFilterChanged(object sender, TextChangedEventArgs args) => FilterVideos(SelectedVideo?.Path);
    private void OnVideoSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        UpdateVideoSelectionBar();
        RefreshCommands();
    }

    private void OnVideoKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter && Execute("VideoPlaySelected")) args.Handled = true;
        else if (args.Key == VirtualKey.Delete && Execute("VideoDeleteSelected")) args.Handled = true;
        else if (args.Key == VirtualKey.F2 && Execute("VideoRenameSelected")) args.Handled = true;
        else if (args.Key == VirtualKey.Escape && (_videoSelectMode || SelectedVideoItems.Length > 1)) { Execute("VideoClearSelection"); args.Handled = true; }
        else if (KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Menu) && args.Key == VirtualKey.A && _unified &&
            ((_unified && _videoDetailsMode ? VideoDetailsList.Items.Count : VideoList.Items.Count) > 0))
        {
            Execute("VideoSelectAll");
            args.Handled = true;
        }
    }

    private void OnVideoDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        if (args.OriginalSource is FrameworkElement { DataContext: VideoItem video })
        {
            VideoList.SelectedItem = video;
            Execute("VideoPlaySelected");
        }
    }

    private void OpenVideo(VideoItem video, string root)
    {
        try
        {
            StopMusic();
            DisposeVideoResources();

            var allowedRoot = ResolveVideoAllowedRoot(root, video.Path);
            _videoFileStream = LocalMusicFile.Open(allowedRoot, video.Path);
            _videoRandomStream = _videoFileStream.AsRandomAccessStream();
            _videoSource = MediaSource.CreateFromStream(_videoRandomStream, video.ContentType);
            _videoPlayer = new MediaPlayer
            {
                AutoPlay = true,
                Volume = VideoVolumeSlider.Value / 100.0,
                IsMuted = _videoMuted,
            };
            _videoPlayer.CommandManager.IsEnabled = false;
            EnsureCinemaStateLoaded();
            _videoSpeed = _cinemaSettings.DefaultSpeed;
            _videoPlayer.PlaybackSession.PlaybackRate = _videoSpeed;
            _videoPlayer.MediaEnded += OnVideoMediaEnded;
            _videoPlayer.Source = _videoSource;

            VideoElement.SetMediaPlayer(_videoPlayer);
            _activeVideo = video;
            VideoPlayerTitle.Text = video.Title;
            VideoSpeedButton.Content = $"{_videoSpeed:0.##}x";
            VideoMuteIcon.Glyph = _videoMuted ? "\uE74F" : "\uE767";

            _pendingVideoResumeSec = _cinemaSettings.AutoResume && _videoProgress.TryGetValue(video.Path, out var savedPos) && savedPos > 3.0 ? savedPos : 0;

            _videoSubtitles = [];
            _videoSubtitlesEnabled = false;
            _videoSubOffsetSec = 0;
            VideoSubOffsetButton.Content = "Sub 0.0s";
            VideoSubtitleOverlay.Visibility = Visibility.Collapsed;
            var siblingSub = MediaSidecarParser.TryFindSiblingSubtitle(video.Path);
            if (siblingSub is not null)
            {
                try
                {
                    _videoSubtitles = MediaSidecarParser.ParseSubtitles(siblingSub);
                    _videoSubtitlesEnabled = _cinemaSettings.AutoSubtitles && _videoSubtitles.Count > 0;
                }
                catch { }
            }
            VideoSubtitleButton.IsChecked = _videoSubtitlesEnabled;

            UpdateActiveVideoSeriesContinuity(video);
            if (_unified)
            {
                CancelVideoUpNextCountdown();
                ResetVideoAbLoopState();
                EnsureVideoIntrosLoaded();
                _videoSeriesOverrides.TryGetValue(video.Path, out var introOv);
                var introMeta = VideoTitleParser.Parse(video.FileName, introOv);
                _activeSeriesIntroKey = !string.IsNullOrWhiteSpace(introMeta.SeriesName) ? introMeta.SeriesName : video.Title;
            }
            ConfigureVideoSmtc(video, _nextEpisodeVideo);

            _videoTimer ??= CreateVideoTimer();
            _videoTimer.Start();

            UpdateMediaSurface();
            UpdateLayout();
            RefreshVideoPlayback();
            ResetVideoHudIdleTimer();
            RefreshHomeDashboard();
            VideoPlayPauseButton.Focus(FocusState.Programmatic);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException or InvalidOperationException)
        {
            DisposeVideoResources();
            _activeVideo = null;
            UpdateMediaSurface();
            SetVideoMessage("Can’t play this video. It may be locked, moved, or use an unsupported codec.");
            Debug.WriteLine($"Video play: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
    }

    private DispatcherQueueTimer CreateVideoTimer()
    {
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(250);
        timer.Tick += (_, _) => RefreshVideoPlayback();
        return timer;
    }

    private void RefreshVideoPlayback()
    {
        if (_closing || _videoPlayer is not { } player || _activeVideo is null) return;
        try
        {
            var session = player.PlaybackSession;
            var playing = session.PlaybackState == MediaPlaybackState.Playing;
            VideoPlayPauseIcon.Glyph = playing ? "\uE769" : "\uE768";
            ToolTipService.SetToolTip(VideoPlayPauseButton, playing ? "Pause (Space)" : "Play (Space)");
            if (_videoSmtc is { } smtc)
            {
                try
                {
                    var targetStatus = playing ? MediaPlaybackStatus.Playing : MediaPlaybackStatus.Paused;
                    if (smtc.PlaybackStatus != targetStatus) smtc.PlaybackStatus = targetStatus;
                }
                catch { }
            }

            var dur = session.NaturalDuration;
            var hasDur = IsValidMediaDuration(dur);
            if (_pendingVideoResumeSec > 0 && session.CanSeek && hasDur && dur > TimeSpan.FromSeconds(_pendingVideoResumeSec + 5))
            {
                var resumeAt = TimeSpan.FromSeconds(_pendingVideoResumeSec);
                _pendingVideoResumeSec = 0;
                session.Position = resumeAt;
                SetVideoMessage($"Resumed at {MusicTrack.FormatTime(resumeAt)}");
            }

            var pos = session.Position;
            VideoClock.Text = hasDur
                ? $"{MusicTrack.FormatTime(pos)} / {MusicTrack.FormatTime(dur)}"
                : MusicTrack.FormatTime(pos);

            if (_videoSubtitlesEnabled && _videoSubtitles.Count > 0)
            {
                var subLine = MediaSidecarParser.ActiveSubtitleText(_videoSubtitles, pos, TimeSpan.FromSeconds(_videoSubOffsetSec));
                VideoSubtitleText.Text = subLine;
                VideoSubtitleOverlay.Visibility = string.IsNullOrEmpty(subLine) ? Visibility.Collapsed : Visibility.Visible;
            }
            else
            {
                VideoSubtitleOverlay.Visibility = Visibility.Collapsed;
            }

            var canSeek = session.CanSeek && hasDur;
            _updatingVideoScrub = true;
            try
            {
                VideoScrubSlider.IsEnabled = canSeek;
                VideoScrubSlider.Maximum = hasDur ? Math.Max(1, dur.TotalSeconds) : 1;
                VideoScrubSlider.Value = hasDur ? Math.Clamp(pos.TotalSeconds, 0, dur.TotalSeconds) : 0;
            }
            finally { _updatingVideoScrub = false; }
            if (canSeek != VideoRewindButton.IsEnabled || (_unified && canSeek != VideoAbLoopButton.IsEnabled))
            {
                RefreshCommands();
            }
            RefreshVideoCraftOverlays(pos, hasDur ? dur : TimeSpan.Zero);
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
    }

    private static bool IsValidMediaDuration(TimeSpan duration) =>
        duration > TimeSpan.Zero && duration < TimeSpan.FromDays(30);

    private bool CanSeekVideo() => _videoPlayer is { PlaybackSession: { CanSeek: true } session } && IsValidMediaDuration(session.NaturalDuration);

    private void ToggleVideoPlayPause()
    {
        if (_videoPlayer is not { } player) return;
        if (player.PlaybackSession.PlaybackState == MediaPlaybackState.Playing) player.Pause();
        else player.Play();
        RefreshVideoPlayback();
        ResetVideoHudIdleTimer();
    }

    private void SeekVideoBy(TimeSpan offset)
    {
        if (_videoPlayer is not { PlaybackSession: { CanSeek: true } session } || !IsValidMediaDuration(session.NaturalDuration)) return;
        var target = TimeSpan.FromTicks(Math.Clamp((session.Position + offset).Ticks, 0, session.NaturalDuration.Ticks));
        session.Position = target;
        RefreshVideoPlayback();
        ResetVideoHudIdleTimer();
    }

    private void CycleVideoSpeed()
    {
        if (_videoPlayer is not { } player) return;
        var idx = Array.IndexOf(VideoSpeedSteps, _videoSpeed);
        _videoSpeed = VideoSpeedSteps[(idx + 1) % VideoSpeedSteps.Length];
        player.PlaybackSession.PlaybackRate = _videoSpeed;
        VideoSpeedButton.Content = $"{_videoSpeed:0.##}x";
    }

    private void ToggleVideoMute()
    {
        _videoMuted = !_videoMuted;
        if (_videoPlayer is { } player) player.IsMuted = _videoMuted;
        VideoMuteIcon.Glyph = _videoMuted ? "\uE74F" : "\uE767";
    }

    private void OnVideoVolumeChanged(object sender, RangeBaseValueChangedEventArgs args)
    {
        if (_videoPlayer is { } player) player.Volume = args.NewValue / 100.0;
    }

    private void OnVideoScrubValueChanged(object sender, RangeBaseValueChangedEventArgs args)
    {
        if (_updatingVideoScrub || _videoPlayer is not { PlaybackSession: { CanSeek: true } session }) return;
        var dur = session.NaturalDuration;
        if (IsValidMediaDuration(dur))
        {
            session.Position = TimeSpan.FromSeconds(Math.Clamp(args.NewValue, 0, dur.TotalSeconds));
        }
    }

    private void ToggleVideoSubtitles()
    {
        if (_videoSubtitles.Count == 0 && !_videoSubtitlesEnabled)
        {
            SetVideoMessage("No subtitle track loaded. Click Load .srt… to open a .srt or .vtt file.");
            VideoSubtitleButton.IsChecked = false;
            return;
        }
        _videoSubtitlesEnabled = !_videoSubtitlesEnabled;
        VideoSubtitleButton.IsChecked = _videoSubtitlesEnabled;
        RefreshVideoPlayback();
    }

    private void CycleVideoSubOffset()
    {
        var idx = Array.IndexOf(VideoSubOffsetSteps, _videoSubOffsetSec);
        _videoSubOffsetSec = VideoSubOffsetSteps[(idx + 1) % VideoSubOffsetSteps.Length];
        VideoSubOffsetButton.Content = $"Sub {_videoSubOffsetSec:+0.0;-0.0;0.0}s";
        RefreshVideoPlayback();
    }

    private async Task PickVideoSubtitleAsync()
    {
        VideoSubtitlesFlyout?.Hide();
        string? path;
        try
        {
            path = await DocumentPicker.PickFileByExtensionsAsync(AppWindow.Id, PickerLocationId.VideosLibrary, [".srt", ".vtt"], _lifetime.Token);
        }
        catch { return; }
        if (string.IsNullOrEmpty(path)) return;
        try
        {
            _videoSubtitles = MediaSidecarParser.ParseSubtitles(path);
            _videoSubtitlesEnabled = _videoSubtitles.Count > 0;
            VideoSubtitleButton.IsChecked = _videoSubtitlesEnabled;
            SetVideoMessage($"Loaded {_videoSubtitles.Count} subtitle cues from {Path.GetFileName(path)}");
            RefreshVideoPlayback();
        }
        catch
        {
            SetVideoMessage("Could not parse that subtitle file.");
        }
    }

    private void EnsureVideoProgressLoaded()
    {
        if (_videoProgressLoaded || string.IsNullOrEmpty(_profilePath)) return;
        _videoProgressLoaded = true;
        try
        {
            if (File.Exists(VideoProgressStorePath))
            {
                var parsed = JsonSerializer.Deserialize<Dictionary<string, double>>(File.ReadAllText(VideoProgressStorePath));
                if (parsed is not null) _videoProgress = new Dictionary<string, double>(parsed, StringComparer.OrdinalIgnoreCase);
            }
        }
        catch { }
    }

    private void SaveActiveVideoProgress()
    {
        if (_activeVideo is not { } video || _videoPlayer is null || string.IsNullOrEmpty(_profilePath)) return;
        try
        {
            EnsureVideoProgressLoaded();
            var session = _videoPlayer.PlaybackSession;
            var posSec = session.Position.TotalSeconds;
            var durSec = IsValidMediaDuration(session.NaturalDuration) ? session.NaturalDuration.TotalSeconds : 0.0;
            if (durSec > 10 && posSec > 3 && posSec < durSec - 5)
            {
                _videoProgress[video.Path] = Math.Round(posSec, 1);
            }
            else if (durSec > 10 && posSec >= durSec - 5)
            {
                _videoProgress.Remove(video.Path);
            }
            Directory.CreateDirectory(_profilePath);
            File.WriteAllText(VideoProgressStorePath, JsonSerializer.Serialize(_videoProgress));
            if (_unified)
            {
                _videoWatchHistory = MediaIntelligence.RecordWatchHistory(_profilePath, video.Path, video.Title, posSec, durSec);
            }
        }
        catch { }
    }

    private void CloseVideoPlayer()
    {
        if (_activeVideo is null) return;
        var closedPath = _activeVideo.Path;
        SaveActiveVideoProgress();
        if (_unified)
        {
            CancelVideoUpNextCountdown();
            ResetVideoAbLoopState();
            _videoHudIdleTimer?.Stop();
            RestoreVideoWindowPresenterIfNeeded();
            _videoHudHovered = false;
            _videoFlyoutOpen = false;
            VideoSubtitlesFlyout?.Hide();
            VideoToolsFlyout?.Hide();
            VideoTopTitlePill.Opacity = 1.0;
            VideoTopTitlePill.IsHitTestVisible = true;
            VideoBottomHudBar.Opacity = 1.0;
            VideoBottomHudBar.IsHitTestVisible = true;
            VideoSkipIntroButton.Visibility = Visibility.Collapsed;
        }
        if (_isFullScreen) SetFullScreen(false);
        DisposeVideoResources();
        _activeVideo = null;
        _nextEpisodeVideo = null;
        VideoNextEpisodeButton.Visibility = Visibility.Collapsed;
        _videoSubtitles = [];
        _videoSubtitlesEnabled = false;
        VideoSubtitleOverlay.Visibility = Visibility.Collapsed;
        RefreshVideoCategoriesAndBadges();
        FilterVideos(closedPath);
        UpdateMediaSurface();
        UpdateMusicDockVisibility();
        UpdateLayout();
        RefreshHomeDashboard();
        FocusVideoLibrary();
    }

    private void DisposeVideoResources()
    {
        _videoTimer?.Stop();
        DisposeVideoSmtc();
        if (_videoPlayer is not null) _videoPlayer.MediaEnded -= OnVideoMediaEnded;
        try { VideoElement.SetMediaPlayer(null); } catch { }
        try { _videoPlayer?.Dispose(); } catch { }
        _videoPlayer = null;
        try { _videoSource?.Dispose(); } catch { }
        _videoSource = null;
        try { _videoRandomStream?.Dispose(); } catch { }
        _videoRandomStream = null;
        try { _videoFileStream?.Dispose(); } catch { }
        _videoFileStream = null;
    }

    private void SetVideoMessage(string message)
    {
        VideoMessage.Text = message;
        if (_panel == ShellPanel.Music && _mediaSection == MediaSection.Video)
            FrameworkElementAutomationPeer.FromElement(VideoMessage)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    // ---- PHOTOS LIBRARY & LIGHTBOX ----

    private void FocusPhotoLibrary()
    {
        if (_panel != ShellPanel.Gallery || IsPhotoStageOpen) return;
        if (SelectedPhoto is { } row) PhotoList.ScrollIntoView(row);
        if (PhotoList.Items.Count > 0 && PhotoList.Focus(FocusState.Programmatic)) return;
        PhotoChoose.Focus(FocusState.Programmatic);
    }

    private void StartPhotoPicker()
    {
        var previous = Root.XamlRoot is { } root ? FocusManager.GetFocusedElement(root) as Control : null;
        var loaded = false;
        StartWork(async token =>
        {
            string? path;
            try { path = await DocumentPicker.PickFolderAsync(AppWindow.Id, token); }
            catch (Exception ex) when (ex is COMException or UnauthorizedAccessException)
            {
                token.ThrowIfCancellationRequested();
                SetPhotoMessage("Windows couldn’t open the folder picker. Try Choose Folder again.");
                return;
            }
            if (path is not null) loaded = await LoadPhotosAsync(path, null, token);
        }, () =>
        {
            if (_panel != ShellPanel.Gallery) return;
            if (loaded) FocusPhotoLibrary(); else RestorePickerFocus(previous, PhotoChoose);
        });
    }

    private void ReadPhotos(string root, string? selected) =>
        StartWork(async token => { await LoadPhotosAsync(root, selected, token); }, FocusPhotoLibrary);

    private async Task<bool> LoadPhotosAsync(string root, string? selected, CancellationToken token)
    {
        SetPhotoMessage("Reading photos in folder…");
        try
        {
            var collection = await Task.Run(() => MediaLibrary.ReadPhotosAsync(root, token), token);
            token.ThrowIfCancellationRequested();
            _photoCollection = collection;
            PhotoFolder.Text = collection.Root;
            ToolTipService.SetToolTip(PhotoFolder, collection.Root);
            FilterPhotos(selected);
            RefreshHomeDashboard();
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException or COMException)
        {
            token.ThrowIfCancellationRequested();
            SetPhotoMessage("Makaw couldn’t read photos from that folder. Check access or choose another folder.");
            return false;
        }
    }

    private void FilterPhotos(string? selected)
    {
        if (_photoCollection is not { } snapshot) return;
        var query = PhotoSearch.Text.Trim();
        _visiblePhotos = snapshot.Photos.Where(p => p.Matches(query)).ToArray();
        PhotoList.ItemsSource = _visiblePhotos;
        PhotoList.SelectedItem = _visiblePhotos.FirstOrDefault(p => string.Equals(p.Path, selected, StringComparison.OrdinalIgnoreCase));
        var summary = _visiblePhotos.Length == 0
            ? (query.Length == 0 ? "No supported photos (JPG, PNG, WEBP, BMP, GIF, TIFF) in this folder." : "No photos match this filter.")
            : (_visiblePhotos.Length == 1 ? "1 photo" : $"{_visiblePhotos.Length} photos");
        SetPhotoMessage(snapshot.IsPartial ? $"Partial folder listing · {summary}." : summary);
        _ = LoadPhotoThumbnailsAsync(snapshot.Root, _visiblePhotos, ++_photoThumbGeneration);
    }

    private async Task LoadPhotoThumbnailsAsync(string root, PhotoItem[] items, int generation)
    {
        foreach (var item in items.Take(48))
        {
            if (generation != _photoThumbGeneration || _closing) return;
            if (item.Thumbnail is not null) continue;
            try
            {
                var storage = await StorageFile.GetFileFromPathAsync(item.Path);
                using var thumb = await storage.GetThumbnailAsync(ThumbnailMode.PicturesView, 220);
                if (thumb is not null && thumb.Size > 0)
                {
                    var shellBmp = new BitmapImage();
                    await shellBmp.SetSourceAsync(thumb);
                    if (generation == _photoThumbGeneration && !_closing) item.Thumbnail = shellBmp;
                    continue;
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException) { }

            try
            {
                using var file = LocalMusicFile.Open(root, item.Path);
                using var stream = file.AsRandomAccessStream();
                var bmp = new BitmapImage { DecodePixelWidth = 220 };
                await bmp.SetSourceAsync(stream);
                if (generation == _photoThumbGeneration && !_closing) item.Thumbnail = bmp;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException) { }
        }
    }

    private void OnPhotoFilterChanged(object sender, TextChangedEventArgs args) => FilterPhotos(SelectedPhoto?.Path);
    private void OnPhotoSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        UpdatePhotoSelectionBar();
        RefreshCommands();
    }

    private void OnPhotoKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter && Execute("PhotoOpenSelected")) args.Handled = true;
        else if (args.Key == VirtualKey.Delete && Execute("PhotoDeleteSelected")) args.Handled = true;
        else if (args.Key == VirtualKey.F2 && Execute("PhotoRenameSelected")) args.Handled = true;
        else if (args.Key == VirtualKey.Escape && (_photoSelectMode || (PhotoList?.SelectedItems.Count ?? 0) > 1)) { Execute("PhotoClearSelection"); args.Handled = true; }
        else if (KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Menu) && args.Key == VirtualKey.A && _unified && _visiblePhotos.Length > 0)
        {
            Execute("PhotoSelectAll");
            args.Handled = true;
        }
    }

    private void OnPhotoDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        if (args.OriginalSource is FrameworkElement { DataContext: PhotoItem photo })
        {
            PhotoList.SelectedItem = photo;
            Execute("PhotoOpenSelected");
        }
    }

    private void OpenPhoto(PhotoItem photo, string root)
    {
        _activePhoto = photo;
        _photoAngle = 0;
        _photoPanning = false;
        _photoHighResLoaded = false;
        PhotoRotateTransform.Angle = 0;
        if (_unified) ResetPhotoStudioForNewPhoto(closePanel: false);
        PhotoZoomViewer.ChangeView(0, 0, 1.0f, disableAnimation: true);
        UpdatePhotoZoomBadge(1.0f);

        var idx = Array.IndexOf(_visiblePhotos, photo);
        PhotoLightboxTitle.Text = idx >= 0 && _visiblePhotos.Length > 0
            ? $"{photo.Title}  ({idx + 1} of {_visiblePhotos.Length})"
            : photo.Title;
        PhotoMetaText.Text = photo.SubtitleLabel;

        UpdateGallerySurface();
        UpdatePhotoViewportFit();
        UpdateLayout();
        RefreshHomeDashboard();
        if (_unified)
        {
            RefreshPhotoFilmstrip();
            if (_photoInfoOpen) _ = RefreshPhotoInfoInspectorAsync();
        }

        var generation = ++_photoLoadGeneration;
        _ = LoadPhotoSurfaceAsync(photo, root, generation);
    }

    private void OnPhotoZoomViewerSizeChanged(object sender, SizeChangedEventArgs e) => UpdatePhotoViewportFit();

    private void OnPhotoLightboxImageSizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (_unified && _photoCompareOriginal) UpdatePhotoSplitCurtainVisual();
    }

    private void UpdatePhotoViewportFit()
    {
        if (PhotoZoomViewer is null || PhotoLightboxImage is null) return;
        var maxW = Math.Max(240.0, PhotoZoomViewer.ViewportWidth - 40.0);
        var maxH = Math.Max(200.0, PhotoZoomViewer.ViewportHeight - 156.0);
        var sideways = (((int)_photoAngle % 180) + 180) % 180 == 90;
        var fitW = sideways ? maxH : maxW;
        var fitH = sideways ? maxW : maxH;
        PhotoLightboxImage.MaxWidth = fitW;
        PhotoLightboxImage.MaxHeight = fitH;
        if (PhotoOriginalImage is not null)
        {
            PhotoOriginalImage.MaxWidth = fitW;
            PhotoOriginalImage.MaxHeight = fitH;
        }
    }

    private Task LoadPhotoSurfaceAsync(PhotoItem photo, string root, int generation) =>
        DecodePhotoSurfaceBitmapAsync(photo, root, generation, decodeWidth: 2048, closeOnError: true);

    private Task UpgradePhotoResolutionAsync(PhotoItem photo, string root, int generation) =>
        DecodePhotoSurfaceBitmapAsync(photo, root, generation, decodeWidth: 4096, closeOnError: false);

    private async Task DecodePhotoSurfaceBitmapAsync(PhotoItem photo, string root, int generation, int decodeWidth, bool closeOnError)
    {
        try
        {
            using var file = LocalMusicFile.Open(root, photo.Path);
            using var randomStream = file.AsRandomAccessStream();
            var bitmap = new BitmapImage
            {
                DecodePixelWidth = decodeWidth,
                DecodePixelType = DecodePixelType.Logical,
            };
            await bitmap.SetSourceAsync(randomStream);
            if (generation == _photoLoadGeneration && !_closing && _activePhoto == photo && (closeOnError || !_unified || _photoEditState.IsIdentity))
            {
                PhotoLightboxImage.Source = bitmap;
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException)
        {
            if (closeOnError && generation == _photoLoadGeneration && !_closing)
            {
                ClosePhotoLightbox();
                SetPhotoMessage("Can’t display this photo. The file may have moved or use an unsupported format.");
            }
        }
    }

    private bool CanStepPhoto(int delta)
    {
        if (_activePhoto is null || _visiblePhotos.Length <= 1) return false;
        var idx = Array.IndexOf(_visiblePhotos, _activePhoto);
        return idx >= 0 && idx + delta >= 0 && idx + delta < _visiblePhotos.Length;
    }

    private void StepPhoto(int delta)
    {
        if (_activePhoto is null || _photoCollection is null || _visiblePhotos.Length == 0) return;
        var idx = Array.IndexOf(_visiblePhotos, _activePhoto);
        if (idx < 0) return;
        var nextIdx = idx + delta;
        if (nextIdx < 0 || nextIdx >= _visiblePhotos.Length) return;
        var next = _visiblePhotos[nextIdx];
        PhotoList.SelectedItem = next;
        OpenPhoto(next, _photoCollection.Root);
    }

    private void StepPhotoZoomDirection(int direction)
    {
        var current = PhotoZoomViewer.ZoomFactor;
        float target;
        if (direction > 0)
        {
            target = PhotoZoomLadder[^1];
            foreach (var step in PhotoZoomLadder)
            {
                if (step > current + 0.02f) { target = step; break; }
            }
        }
        else
        {
            target = PhotoZoomLadder[0];
            for (var i = PhotoZoomLadder.Length - 1; i >= 0; i--)
            {
                if (PhotoZoomLadder[i] < current - 0.02f) { target = PhotoZoomLadder[i]; break; }
            }
        }
        target = Math.Clamp(target, PhotoZoomViewer.MinZoomFactor, PhotoZoomViewer.MaxZoomFactor);
        PhotoZoomViewer.ChangeView(null, null, target, disableAnimation: false);
        UpdatePhotoZoomBadge(target);
    }

    private void ResetPhotoZoomToFit()
    {
        _photoPanning = false;
        PhotoZoomViewer.ChangeView(0, 0, 1.0f, disableAnimation: false);
        UpdatePhotoZoomBadge(1.0f);
    }

    private void UpdatePhotoZoomBadge(float zoom)
    {
        if (PhotoZoomFitButton is null) return;
        PhotoZoomFitButton.Content = Math.Abs(zoom - 1.0f) < 0.03f ? "Fit" : $"{Math.Round(zoom * 100):0}%";
        ToolTipService.SetToolTip(PhotoZoomFitButton, "Reset zoom to Fit (0)");
    }

    private void OnPhotoZoomViewChanged(object sender, ScrollViewerViewChangedEventArgs e)
    {
        var zoom = PhotoZoomViewer.ZoomFactor;
        UpdatePhotoZoomBadge(zoom);
        if (zoom >= 1.5f && !_photoHighResLoaded && _activePhoto is { } p && _photoCollection is { } col && (!_unified || _photoEditState.IsIdentity))
        {
            _photoHighResLoaded = true;
            _ = UpgradePhotoResolutionAsync(p, col.Root, _photoLoadGeneration);
        }
    }

    private void OnPhotoViewportDoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (!IsPhotoStageOpen) return;
        if (PhotoZoomViewer.ZoomFactor <= 1.05f)
            PhotoZoomViewer.ChangeView(null, null, 2.0f, disableAnimation: false);
        else
            ResetPhotoZoomToFit();
        e.Handled = true;
    }

    private void OnPhotoCanvasPointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!IsPhotoStageOpen || PhotoZoomViewer.ZoomFactor <= 1.02f) return;
        var ptr = e.GetCurrentPoint(PhotoZoomViewer);
        if (!ptr.Properties.IsLeftButtonPressed) return;
        _photoPanning = PhotoImageCanvas.CapturePointer(e.Pointer);
        _photoPanStartPoint = ptr.Position;
        _photoPanStartH = PhotoZoomViewer.HorizontalOffset;
        _photoPanStartV = PhotoZoomViewer.VerticalOffset;
        e.Handled = true;
    }

    private void OnPhotoCanvasPointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_photoPanning) return;
        var pos = e.GetCurrentPoint(PhotoZoomViewer).Position;
        var dx = pos.X - _photoPanStartPoint.X;
        var dy = pos.Y - _photoPanStartPoint.Y;
        PhotoZoomViewer.ChangeView(_photoPanStartH - dx, _photoPanStartV - dy, null, disableAnimation: true);
        e.Handled = true;
    }

    private void OnPhotoCanvasPointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (!_photoPanning) return;
        _photoPanning = false;
        PhotoImageCanvas.ReleasePointerCapture(e.Pointer);
        e.Handled = true;
    }

    private void OnPhotoViewportPointerWheelChanged(object sender, PointerRoutedEventArgs e)
    {
        if (!IsPhotoStageOpen) return;
        var props = e.GetCurrentPoint(PhotoZoomViewer).Properties;
        var delta = props.MouseWheelDelta;
        if (delta == 0) return;

        var ctrlDown = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down);
        if (ctrlDown)
        {
            StepPhotoZoomDirection(delta > 0 ? 1 : -1);
            e.Handled = true;
            return;
        }

        var shiftDown = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
        if (props.IsHorizontalMouseWheel || shiftDown)
        {
            var dir = props.IsHorizontalMouseWheel ? (delta > 0 ? 1 : -1) : (delta < 0 ? 1 : -1);
            if (CanStepPhoto(dir) && TryConsumeSeamlessTurn(220))
            {
                StepPhoto(dir);
                e.Handled = true;
            }
            return;
        }

        if (PhotoZoomViewer.ZoomFactor <= 1.02f)
        {
            var dir = delta < 0 ? 1 : -1;
            if (CanStepPhoto(dir) && TryConsumeSeamlessTurn(220))
            {
                StepPhoto(dir);
                e.Handled = true;
            }
        }
    }

    private void RotatePhoto()
    {
        if (_unified && (_photoEditOpen || !_photoEditState.IsIdentity))
        {
            ApplyPhotoEditMutation(s => s with { RotationDegrees = (s.RotationDegrees + 90) % 360 });
            return;
        }
        _photoAngle = (_photoAngle + 90) % 360;
        PhotoRotateTransform.Angle = _photoAngle;
        UpdatePhotoViewportFit();
    }

    private void ClosePhotoLightbox()
    {
        if (_activePhoto is null) return;
        if (_isFullScreen) SetFullScreen(false);
        ++_photoLoadGeneration;
        _photoPanning = false;
        _photoHighResLoaded = false;
        if (_unified) ResetPhotoStudioForNewPhoto(closePanel: true);
        _activePhoto = null;
        PhotoLightboxImage.Source = null;
        UpdatePhotoZoomBadge(1.0f);
        if (_unified)
        {
            _photoInfoOpen = false;
            PhotoInfoPanel.Visibility = Visibility.Collapsed;
            PhotoInfoCol.Width = new GridLength(0);
            PhotoInfoToggleButton.IsChecked = false;
            UpdatePhotoSplitCurtainVisual();
            PhotoOriginalImage.Source = null;
            RefreshPhotoFilmstrip();
        }
        UpdateGallerySurface();
        UpdateLayout();
        RefreshHomeDashboard();
        FocusPhotoLibrary();
    }

    private void SetPhotoMessage(string message)
    {
        PhotoMessage.Text = message;
        if (_panel == ShellPanel.Gallery)
            FrameworkElementAutomationPeer.FromElement(PhotoMessage)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }
}
