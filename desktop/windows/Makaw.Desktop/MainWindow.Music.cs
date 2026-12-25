using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.Windows.Storage.Pickers;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private enum MusicRepeatMode { Off, All, One }

    private readonly bool _musicPreview;
    private MusicCollection? _musicCollection;
    private MusicPlayer? _musicPlayer;
    private MusicTrack? _playingTrack;
    private MusicTrack[] _visibleTracks = [];
    private MusicPlayback? _playback;
    private DispatcherQueueTimer? _musicTimer;
    private bool _musicAutoAdvanced;
    private bool _updatingMusicSeek;
    private bool _musicShuffle;
    private MusicRepeatMode _musicRepeat = MusicRepeatMode.Off;
    private bool _lyricsVisible;
    private ParsedLyrics? _activeLyrics;
    private TimeSpan _lyricsOffset = TimeSpan.Zero;
    private int _lastActiveLyricIndex = -1;
    private Dictionary<string, List<string>> _musicPlaylists = new(StringComparer.OrdinalIgnoreCase);
    private bool _playlistsLoaded;
    private bool _assigningPlaylists;
    private string? _selectedPlaylistName;

    private string PlaylistsStorePath => Path.Combine(_profilePath, "media-playlists.json");

    private MusicTrack? SelectedTrack => MusicList.SelectedItem as MusicTrack;
    private bool CanBrowseMusic => CanWork && _panel == ShellPanel.Music;
    private bool CanStepTrack => !_closing && _musicCollection is not null && _visibleTracks.Length > 1;

    private Control[] RegisterMusicCommands()
    {
        if (!_musicPreview) return [];
        MediaNavigation.Visibility = Visibility.Visible;
        Add("Media", () => { ShowPanel(ShellPanel.Music); FocusMusic(); }, () => _initialized && !_closing, VirtualKey.Number2);
        Add("MusicChoose", StartMusicPicker, () => CanBrowseMusic);
        Add("MusicRefresh", () => ReadMusic(_musicCollection!.Root, SelectedTrack?.Path), () => CanBrowseMusic && _musicCollection is not null);
        Add("MusicPlaySelected", PlaySelectedTrack, () => CanBrowseMusic && SelectedTrack is not null);
        Add("MusicToggle", () =>
        {
            if (_playback?.State != MusicPlaybackState.Playing && _activeVideo is not null)
                CloseVideoPlayer();
            TryMusicAction(player =>
            {
                if (_playback?.State == MusicPlaybackState.Playing) player.Pause(); else player.Play();
            });
        }, () => !_closing && _musicPlayer is not null && _playback?.State is MusicPlaybackState.Playing or MusicPlaybackState.Paused or MusicPlaybackState.Ended);
        Add("MusicPrevTrack", () => StepMusicTrack(-1), () => CanStepTrack && _playingTrack is not null);
        Add("MusicNextTrack", () => StepMusicTrack(1), () => CanStepTrack && _playingTrack is not null);
        Add("MusicShuffleToggle", ToggleMusicShuffle, () => !_closing);
        Add("MusicRepeatCycle", CycleMusicRepeat, () => !_closing);
        Add("MusicRewind", () => TryMusicAction(player => player.SeekBy(TimeSpan.FromSeconds(-10))), CanSeekMusic);
        Add("MusicForward", () => TryMusicAction(player => player.SeekBy(TimeSpan.FromSeconds(10))), CanSeekMusic);
        Add("MusicStop", () => { StopMusic(); if (_panel == ShellPanel.Music) FocusMusic(); }, () => !_closing && _musicPlayer is not null);
        Add("MusicNewPlaylist", () => _ = PromptNewPlaylistAsync(), () => _unified && CanBrowseMusic && !_modalDialogOpen);
        Add("MusicAddToPlaylist", () => _ = PromptAddSelectedToPlaylistAsync(), () => _unified && CanBrowseMusic && SelectedTrack is not null && !_modalDialogOpen);
        Add("MusicLyricsToggle", ToggleMusicLyrics, () => _unified && _panel == ShellPanel.Music);
        Add("MusicLoadLyrics", () => _ = PickLyricsFileAsync(), () => _unified && CanBrowseMusic);
        Add("MusicLyricsOffsetMinus", () => AdjustLyricsOffset(-0.5), () => _unified && _lyricsVisible);
        Add("MusicLyricsOffsetPlus", () => AdjustLyricsOffset(0.5), () => _unified && _lyricsVisible);

        if (_unified) RefreshPlaylistCombo();

        return [MediaNavigation, MusicChoose, MusicRefresh, MusicPlaySelected,
            MusicShuffleButton, MusicRepeatButton, MusicPrevTrackButton, MusicToggle, MusicNextTrackButton,
            MusicRewind, MusicForward, MusicStop,
            MusicNewPlaylistButton, MusicAddToPlaylistButton, MusicLyricsToggleButton,
            MusicLoadLyricsButton, MusicLyricsOffsetMinus, MusicLyricsOffsetPlus];
    }

    private bool CanSeekMusic() => !_closing && _musicPlayer is not null && _playback?.CanSeek == true;

    private void ToggleMusicShuffle()
    {
        _musicShuffle = !_musicShuffle;
        MusicShuffleButton.IsChecked = _musicShuffle;
        SetMusicMessage(_musicShuffle ? "Shuffle enabled" : "Shuffle off");
    }

    private void CycleMusicRepeat()
    {
        _musicRepeat = _musicRepeat switch
        {
            MusicRepeatMode.Off => MusicRepeatMode.All,
            MusicRepeatMode.All => MusicRepeatMode.One,
            _ => MusicRepeatMode.Off,
        };
        var label = _musicRepeat switch
        {
            MusicRepeatMode.All => "All",
            MusicRepeatMode.One => "One",
            _ => "Off",
        };
        MusicRepeatLabel.Text = label;
        AutomationProperties.SetName(MusicRepeatButton, $"Repeat: {label}");
    }

    private void StepMusicTrack(int delta)
    {
        if (_musicCollection is null || _visibleTracks.Length == 0 || _playingTrack is null) return;
        var idx = Array.FindIndex(_visibleTracks, t => string.Equals(t.Path, _playingTrack.Path, StringComparison.OrdinalIgnoreCase));
        int nextIdx;
        if (_musicShuffle && _visibleTracks.Length > 1)
        {
            nextIdx = Random.Shared.Next(_visibleTracks.Length);
            if (nextIdx == idx) nextIdx = (idx + 1) % _visibleTracks.Length;
        }
        else
        {
            nextIdx = idx < 0 ? 0 : (idx + delta + _visibleTracks.Length) % _visibleTracks.Length;
        }
        var next = _visibleTracks[nextIdx];
        MusicList.SelectedItem = next;
        PlaySelectedTrack();
    }

    private void OnMusicSeekChanged(object sender, RangeBaseValueChangedEventArgs args)
    {
        if (_updatingMusicSeek || _closing || _musicPlayer is not { } player || _playback is not { CanSeek: true } pb || pb.Duration <= TimeSpan.Zero)
            return;
        player.SeekTo(TimeSpan.FromSeconds(Math.Clamp(args.NewValue, 0, pb.Duration.TotalSeconds)));
    }

    private void EnsurePlaylistsLoaded()
    {
        if (_playlistsLoaded || string.IsNullOrEmpty(_profilePath)) return;
        _playlistsLoaded = true;
        try
        {
            if (File.Exists(PlaylistsStorePath))
            {
                var parsed = JsonSerializer.Deserialize<Dictionary<string, List<string>>>(File.ReadAllText(PlaylistsStorePath));
                if (parsed is not null)
                {
                    _musicPlaylists = new Dictionary<string, List<string>>(parsed, StringComparer.OrdinalIgnoreCase);
                }
            }
        }
        catch { }
    }

    private void SavePlaylists()
    {
        if (string.IsNullOrEmpty(_profilePath)) return;
        try
        {
            Directory.CreateDirectory(_profilePath);
            File.WriteAllText(PlaylistsStorePath, JsonSerializer.Serialize(_musicPlaylists));
        }
        catch { }
    }

    private void RefreshPlaylistCombo()
    {
        EnsurePlaylistsLoaded();
        _assigningPlaylists = true;
        var items = new List<string> { "All Tracks" };
        items.AddRange(_smartMixes.Keys);
        items.AddRange(_musicPlaylists.Keys.OrderBy(k => k, StringComparer.OrdinalIgnoreCase));
        MusicPlaylistCombo.ItemsSource = items;
        if (!string.IsNullOrEmpty(_selectedPlaylistName) &&
            (_smartMixes.ContainsKey(_selectedPlaylistName) || _musicPlaylists.ContainsKey(_selectedPlaylistName)))
            MusicPlaylistCombo.SelectedItem = _selectedPlaylistName;
        else
        {
            _selectedPlaylistName = null;
            MusicPlaylistCombo.SelectedIndex = 0;
        }
        _assigningPlaylists = false;
    }

    private void OnMusicPlaylistChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_assigningPlaylists) return;
        var chosen = MusicPlaylistCombo.SelectedItem as string;
        _selectedPlaylistName = string.IsNullOrEmpty(chosen) || chosen == "All Tracks" ? null : chosen;
        FilterMusic(SelectedTrack?.Path);
    }

    private async Task PromptNewPlaylistAsync()
    {
        if (Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var box = new TextBox { PlaceholderText = "e.g., Focus Mix", MaxLength = 80 };
            AutomationProperties.SetAutomationId(box, "MusicNewPlaylistInput");
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Create Playlist",
                Content = box,
                PrimaryButtonText = "Create",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "MusicNewPlaylistDialog");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var name = box.Text.Trim();
            if (name.Length == 0 || string.Equals(name, "All Tracks", StringComparison.OrdinalIgnoreCase))
            {
                SetMusicMessage("Enter a non-empty playlist name.");
                return;
            }
            EnsurePlaylistsLoaded();
            if (!_musicPlaylists.ContainsKey(name))
            {
                _musicPlaylists[name] = [];
                SavePlaylists();
            }
            RefreshPlaylistCombo();
            SetMusicMessage($"Created playlist “{name}”. Select a track and click + To Playlist.");
        }
        finally { _modalDialogOpen = false; }
    }

    private async Task PromptAddSelectedToPlaylistAsync()
    {
        if (SelectedTrack is not { } track || Root.XamlRoot is not { } root) return;
        EnsurePlaylistsLoaded();
        if (_musicPlaylists.Count == 0)
        {
            await PromptNewPlaylistAsync();
            if (_musicPlaylists.Count == 0) return;
        }

        string? targetPlaylist = !string.IsNullOrEmpty(_selectedPlaylistName) && !_smartMixes.ContainsKey(_selectedPlaylistName)
            ? _selectedPlaylistName
            : null;
        if (string.IsNullOrEmpty(targetPlaylist))
        {
            var names = _musicPlaylists.Keys.OrderBy(k => k, StringComparer.OrdinalIgnoreCase).ToArray();
            if (names.Length == 1)
            {
                targetPlaylist = names[0];
            }
            else
            {
                _modalDialogOpen = true;
                try
                {
                    var combo = new ComboBox { ItemsSource = names, SelectedIndex = 0, HorizontalAlignment = HorizontalAlignment.Stretch };
                    AutomationProperties.SetAutomationId(combo, "MusicPickPlaylistCombo");
                    var dlg = new ContentDialog
                    {
                        XamlRoot = root,
                        RequestedTheme = Root.ActualTheme,
                        Title = $"Add “{track.Title}” to playlist",
                        Content = combo,
                        PrimaryButtonText = "Add",
                        CloseButtonText = "Cancel",
                        DefaultButton = ContentDialogButton.Primary,
                    };
                    if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;
                    targetPlaylist = combo.SelectedItem as string;
                }
                finally { _modalDialogOpen = false; }
            }
        }

        if (string.IsNullOrEmpty(targetPlaylist) || !_musicPlaylists.TryGetValue(targetPlaylist, out var list)) return;
        if (!list.Any(p => string.Equals(p, track.Path, StringComparison.OrdinalIgnoreCase)))
        {
            list.Add(track.Path);
            SavePlaylists();
        }
        SetMusicMessage($"Added “{track.Title}” to {targetPlaylist}.");
        if (_selectedPlaylistName is not null) FilterMusic(track.Path);
    }

    private void ToggleMusicLyrics()
    {
        if (_unified)
        {
            SetMusicSideDrawer(open: !(_lyricsVisible && !_queueDrawerTabSelected), showQueueTab: false);
            return;
        }
        _lyricsVisible = !_lyricsVisible;
        MusicLyricsToggleButton.IsChecked = _lyricsVisible;
        MusicLyricsPanel.Visibility = _lyricsVisible ? Visibility.Visible : Visibility.Collapsed;
        MusicLyricsCol.Width = _lyricsVisible ? new GridLength(320) : new GridLength(0);
        if (_lyricsVisible && _activeLyrics is null && (_playingTrack ?? SelectedTrack) is { } target)
        {
            LoadLyricsForTrack(target);
        }
    }

    private void AdjustLyricsOffset(double deltaSec)
    {
        _lyricsOffset = TimeSpan.FromSeconds(Math.Clamp(_lyricsOffset.TotalSeconds + deltaSec, -10.0, 10.0));
        MusicLyricsOffsetLabel.Text = $"Offset: {_lyricsOffset.TotalSeconds:+0.0;-0.0;0.0}s";
    }

    private void LoadLyricsForTrack(MusicTrack track, string? explicitPath = null)
    {
        _lastActiveLyricIndex = -1;
        var path = explicitPath ?? MediaSidecarParser.TryFindSiblingLyrics(track.Path);
        if (path is null)
        {
            _activeLyrics = null;
            MusicLyricsList.ItemsSource = Array.Empty<LyricLine>();
            if (_unified && EchoStageLyricsList is not null) EchoStageLyricsList.ItemsSource = Array.Empty<LyricLine>();
            MusicLyricsEmpty.Visibility = Visibility.Visible;
            if (_unified) UpdateEchoStageLyricsEmptyState();
            return;
        }
        try
        {
            _activeLyrics = MediaSidecarParser.ParseLrc(path);
            MusicLyricsList.ItemsSource = _activeLyrics.Lines;
            if (_unified && EchoStageLyricsList is not null) EchoStageLyricsList.ItemsSource = _activeLyrics.Lines;
            MusicLyricsEmpty.Visibility = _activeLyrics.Lines.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            if (_unified) UpdateEchoStageLyricsEmptyState();
        }
        catch
        {
            _activeLyrics = null;
            MusicLyricsList.ItemsSource = Array.Empty<LyricLine>();
            if (_unified && EchoStageLyricsList is not null) EchoStageLyricsList.ItemsSource = Array.Empty<LyricLine>();
            MusicLyricsEmpty.Visibility = Visibility.Visible;
            if (_unified) UpdateEchoStageLyricsEmptyState();
        }
    }

    private async Task PickLyricsFileAsync()
    {
        string? path;
        try
        {
            path = await DocumentPicker.PickFileByExtensionsAsync(AppWindow.Id, PickerLocationId.MusicLibrary, [".lrc", ".txt"], _lifetime.Token);
        }
        catch { return; }
        if (string.IsNullOrEmpty(path) || (_playingTrack ?? SelectedTrack) is not { } track) return;
        LoadLyricsForTrack(track, path);
        if (!_lyricsVisible) ToggleMusicLyrics();
    }

    private void OnMusicLyricLineClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is not LyricLine { Timestamp: { } ts } || _musicPlayer is null) return;
        var target = ts - _lyricsOffset;
        if (target < TimeSpan.Zero) target = TimeSpan.Zero;
        _musicPlayer.SeekTo(target);
        RefreshMusicPlayback();
    }

    private void FocusLocalSearch()
    {
        if (InBrowser) { ShowBrowserFind(); return; }
        if (InStudio && _unified) { ShowStudioFind(); return; }
        if (_unified && _panel == ShellPanel.Reader && _showingDocsLibrary)
        {
            DocsLibrarySearch.Focus(FocusState.Programmatic);
            DocsLibrarySearch.SelectAll();
            return;
        }
        if (_unified && _panel == ShellPanel.Reader && !_showingDocsLibrary && IsEditableDocTool)
        {
            ShowDocsFindReplace();
            return;
        }
        var field = _panel == ShellPanel.Gallery
            ? PhotoSearch
            : _panel == ShellPanel.Music
                ? (_unified && _mediaSection == MediaSection.Video ? VideoSearch : MusicSearch)
                : FindText;
        field.Focus(FocusState.Programmatic);
        field.SelectAll();
    }

    private void FocusMusic()
    {
        if (_panel != ShellPanel.Music) return;
        if (SelectedTrack is { } row) MusicList.ScrollIntoView(row);
        if (MusicList.Items.Count > 0 && MusicList.Focus(FocusState.Programmatic)) return;
        MusicChoose.Focus(FocusState.Programmatic);
    }

    private void StartMusicPicker()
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
                SetMusicMessage("Windows couldn’t open the folder picker. Try Choose Folder again.");
                return;
            }
            if (path is not null) loaded = await LoadMusicAsync(path, null, token);
        }, () =>
        {
            if (_panel != ShellPanel.Music) return;
            if (loaded) FocusMusic(); else RestorePickerFocus(previous, MusicChoose);
        });
    }

    private void ReadMusic(string root, string? selected) =>
        StartWork(async token => { await LoadMusicAsync(root, selected, token); }, FocusMusic);

    private async Task<bool> LoadMusicAsync(string root, string? selected, CancellationToken token)
    {
        SetMusicMessage("Reading the selected music folder…");
        try
        {
            var collection = await Task.Run(() => MusicLibrary.ReadAsync(root, token), token);
            token.ThrowIfCancellationRequested();
            _musicCollection = collection;
            RebuildSmartMixes();
            RefreshPlaylistCombo();
            MusicFolder.Text = collection.Root;
            ToolTipService.SetToolTip(MusicFolder, collection.Root);
            FilterMusic(selected);
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException or COMException)
        {
            token.ThrowIfCancellationRequested();
            SetMusicMessage("Makaw couldn’t read that local folder. Check access or choose another folder.");
            return false;
        }
    }

    private void FilterMusic(string? selected)
    {
        if (_musicCollection is not { } snapshot) return;
        var query = MusicSearch.Text.Trim();
        IEnumerable<MusicTrack> source = snapshot.Tracks;
        if (_unified && !string.IsNullOrEmpty(_selectedPlaylistName))
        {
            if (_smartMixes.TryGetValue(_selectedPlaylistName, out var smartMix))
            {
                var set = new HashSet<string>(smartMix.TrackPaths, StringComparer.OrdinalIgnoreCase);
                source = snapshot.Tracks.Where(t => set.Contains(t.Path));
            }
            else if (_musicPlaylists.TryGetValue(_selectedPlaylistName, out var playlistPaths))
            {
                var set = new HashSet<string>(playlistPaths, StringComparer.OrdinalIgnoreCase);
                source = snapshot.Tracks.Where(t => set.Contains(t.Path));
            }
        }
        var rows = source.Where(track => track.Matches(query)).ToArray();
        _visibleTracks = rows;
        MusicList.ItemsSource = rows;
        MusicList.SelectedItem = rows.FirstOrDefault(track => string.Equals(track.Path, selected, StringComparison.OrdinalIgnoreCase));
        if (_unified)
        {
            UpdateActiveTrackRowState(_playingTrack?.Path);
            _ = LoadTrackRowThumbnailsAsync(rows, ++_musicRowThumbGeneration);
            RebuildMusicMixShelf();
        }
        var scopeLabel = string.IsNullOrEmpty(_selectedPlaylistName) ? "" : $"[{_selectedPlaylistName}] · ";
        var summary = rows.Length == 0
            ? query.Length == 0 ? "No supported audio files (MP3, M4A, FLAC, WAV, AAC, OGG, WMA) found in this folder." : "No tracks match this filter."
            : rows.Length == 1 ? $"{scopeLabel}1 track" : $"{scopeLabel}{rows.Length} tracks";
        SetMusicMessage(snapshot.IsPartial ? $"Partial folder listing · {summary}. Choose a smaller folder to see the full list." : summary);
    }

    private void OnMusicFilterChanged(object sender, TextChangedEventArgs args) => FilterMusic(SelectedTrack?.Path);
    private void OnMusicSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        UpdateMusicSelectionBar();
        RefreshCommands();
    }

    private void OnMusicListKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter && Execute("MusicPlaySelected")) args.Handled = true;
        else if (args.Key == VirtualKey.Delete && Execute("MusicDeleteSelected")) args.Handled = true;
        else if (args.Key == VirtualKey.F2 && Execute("MusicRenameSelected")) args.Handled = true;
        else if (args.Key == VirtualKey.Escape && (_musicSelectMode || SelectedMusicTracks.Length > 1)) { Execute("MusicClearSelection"); args.Handled = true; }
        else if (KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Menu) && args.Key == VirtualKey.A && _unified && MusicList.Items.Count > 0)
        {
            Execute("MusicSelectAll");
            args.Handled = true;
        }
    }

    private void OnMusicDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        if (args.OriginalSource is FrameworkElement { DataContext: MusicTrack track } && track == SelectedTrack)
            Execute("MusicPlaySelected");
    }

    private void PlaySelectedTrack()
    {
        if (_musicCollection is not { } collection || SelectedTrack is not { } track) return;
        if (_playingTrack?.Path == track.Path && _musicPlayer is not null)
        {
            TryMusicAction(player => player.Play());
            return;
        }
        FileStream? file = null;
        var keepEchoStage = _unified && _echoStageOpen;
        try
        {
            if (_activeVideo is not null) CloseVideoPlayer();
            file = LocalMusicFile.Open(collection.Root, track.Path);
            StopMusicInternal(keepEchoStage);
            _musicPlayer = new MusicPlayer(
                file,
                track.ContentType,
                MusicVolume.Value / 100.0,
                track.Title,
                track.Artist,
                track.Album,
                onTogglePlayPause: () => DispatcherQueue.TryEnqueue(() => Execute("MusicToggle")),
                onNext: () => DispatcherQueue.TryEnqueue(() => StepMusicTrack(1)),
                onPrevious: () => DispatcherQueue.TryEnqueue(() => StepMusicTrack(-1)),
                sourcePath: track.Path);
            file = null; // The adapter owns the handle on success.
            _playingTrack = track;
            _musicAutoAdvanced = false;
            MusicNow.Text = string.IsNullOrEmpty(track.Artist) ? track.Title : $"{track.Title} · {track.Artist}";
            ToolTipService.SetToolTip(MusicNow, MusicNow.Text);
            UpdateMusicDockVisibility();
            if (_unified)
            {
                LoadLyricsForTrack(track);
                RecordEchoTrackPlay(track);
                UpdateActiveTrackRowState(track.Path);
                _ = LoadTrackArtworkAndBackdropAsync(track, ++_musicArtGeneration);
                if (_echoStageOpen) SyncEchoNowPlayingStage(track);
            }
            SetMusicMessage($"Selected: {track.FileName}");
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
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException or InvalidOperationException)
        {
            if (_playingTrack == track || _musicPlayer is null) StopMusic();
            SetMusicMessage("Can’t play this track. The file may have moved or is unavailable. Refresh or choose another track.");
            Debug.WriteLine($"Music file: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
        finally { file?.Dispose(); }
    }

    private void OnMusicVolumeChanged(object sender, RangeBaseValueChangedEventArgs args) =>
        TryMusicAction(player => player.SetVolume(args.NewValue / 100.0));

    private void TryMusicAction(Action<MusicPlayer> action)
    {
        if (_closing || _musicPlayer is not { } player) return;
        try { action(player); RefreshMusicPlayback(); }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { ReportMusicFailure(); }
    }

    private void RefreshMusicPlayback()
    {
        if (_closing || _musicPlayer is not { } player) return;
        try
        {
            _playback = player.Read();
            if (_playback.State == MusicPlaybackState.Failed) { ReportMusicFailure(); return; }
            var status = _playback.State == MusicPlaybackState.Opening ? "Opening…" : _playback.State.ToString();
            if (MusicTransport.Text != status)
            {
                MusicTransport.Text = status;
                FrameworkElementAutomationPeer.FromElement(MusicTransport)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            }
            var clock = _playback.Duration > TimeSpan.Zero
                ? $"{MusicTrack.FormatTime(_playback.Position)} / {MusicTrack.FormatTime(_playback.Duration)}" : "";
            if (MusicClock.Text != clock) MusicClock.Text = clock;
            var isPlaying = _playback.State == MusicPlaybackState.Playing;
            MusicToggleIcon.Glyph = isPlaying ? "\uE769" : "\uE768";
            AutomationProperties.SetName(MusicToggle, isPlaying ? "Pause" : "Play");
            ToolTipService.SetToolTip(MusicToggle, isPlaying ? "Pause" : "Play");
            UpdateMusicVisualizer(isPlaying);

            _updatingMusicSeek = true;
            try
            {
                MusicSeekSlider.IsEnabled = _playback.CanSeek && _playback.Duration > TimeSpan.Zero;
                MusicSeekSlider.Maximum = Math.Max(1, _playback.Duration.TotalSeconds);
                if (_playback.Duration > TimeSpan.Zero)
                    MusicSeekSlider.Value = Math.Clamp(_playback.Position.TotalSeconds, 0, _playback.Duration.TotalSeconds);
            }
            finally { _updatingMusicSeek = false; }
            if (_unified && _echoStageOpen) RefreshEchoStageTransport();

            if (_unified && (_lyricsVisible || _echoStageOpen) && _activeLyrics is { IsTimed: true } lyrics)
            {
                var lineIdx = MediaSidecarParser.ActiveLyricIndex(lyrics, _playback.Position, _lyricsOffset);
                if (lineIdx >= 0 && lineIdx != _lastActiveLyricIndex && lineIdx < lyrics.Lines.Count)
                {
                    _lastActiveLyricIndex = lineIdx;
                    MusicLyricsList.SelectedIndex = lineIdx;
                    MusicLyricsList.ScrollIntoView(lyrics.Lines[lineIdx]);
                    if (_echoStageOpen && EchoStageLyricsList is not null)
                    {
                        EchoStageLyricsList.SelectedIndex = lineIdx;
                        EchoStageLyricsList.ScrollIntoView(lyrics.Lines[lineIdx]);
                    }
                }
            }

            if (_playback.State == MusicPlaybackState.Ended && !_musicAutoAdvanced)
            {
                if (_unified && _sleepTimer.Mode == SleepTimerMode.EndOfTrack)
                {
                    CancelSleepTimer(restoreVolume: true);
                    SetMusicMessage("Sleep timer finished at end of track.");
                    RefreshCommands();
                    return;
                }
                if (_musicRepeat == MusicRepeatMode.One)
                {
                    player.Play();
                    RefreshCommands();
                    return;
                }
                if (_unified && _echoQueue.TryDequeueNext(out var queued) && queued is not null)
                {
                    _musicAutoAdvanced = true;
                    RefreshQueuePanel();
                    MusicList.SelectedItem = queued;
                    PlaySelectedTrack();
                    return;
                }
                if (_visibleTracks.Length > 1)
                {
                    _musicAutoAdvanced = true;
                    var idx = Array.FindIndex(_visibleTracks, t => string.Equals(t.Path, _playingTrack?.Path, StringComparison.OrdinalIgnoreCase));
                    if (_musicShuffle || _musicRepeat == MusicRepeatMode.All || (idx >= 0 && idx + 1 < _visibleTracks.Length))
                    {
                        StepMusicTrack(1);
                        return;
                    }
                }
            }
            RefreshCommands();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { ReportMusicFailure(); }
    }

    private void ReportMusicFailure()
    {
        StopMusic();
        SetMusicMessage("Windows couldn’t decode this track. Choose another MP3 or WAV file, or refresh to try again.");
    }

    private void UpdateMusicDockVisibility()
    {
        if (MusicDock is null) return;
        var inCinema = _unified && _panel == ShellPanel.Music && _mediaSection == MediaSection.Video;
        var show = !_isFullScreen &&
                   _musicPlayer is not null &&
                   !IsEchoStageOpen &&
                   !IsVideoStageOpen &&
                   !inCinema;
        MusicDock.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
    }

    private void StopMusic() => StopMusicInternal(keepEchoStage: false);

    private void StopMusicInternal(bool keepEchoStage)
    {
        _musicTimer?.Stop();
        var player = _musicPlayer;
        _musicPlayer = null;
        _playingTrack = null;
        _playback = null;
        try { player?.Dispose(); }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { Debug.WriteLine($"Music close: 0x{ex.HResult:X8}"); }
        ResetTrackArtworkAndBackdrop();
        UpdateMusicDockVisibility();
        if (_unified)
        {
            if (!keepEchoStage) CancelSleepTimer(restoreVolume: false);
            UpdateActiveTrackRowState(null);
            if (!keepEchoStage) SetEchoNowPlayingStage(false);
        }
        RefreshCommands();
    }

    private void SetMusicMessage(string message)
    {
        MusicMessage.Text = message;
        if (_panel == ShellPanel.Music)
            FrameworkElementAutomationPeer.FromElement(MusicMessage)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }
}
