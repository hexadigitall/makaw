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
    private bool _musicUserPickedCustomFolder;

    private string PlaylistsStorePath => Path.Combine(_profilePath, "media-playlists.json");

    private MusicTrack? SelectedTrack => MusicList.SelectedItem as MusicTrack;
    private bool CanBrowseMusic => CanWork && _panel == ShellPanel.Music;
    private bool CanStepTrack => !_closing && _musicCollection is not null && _visibleTracks.Length > 1;
    private bool IsCustomPlaylistSelected =>
        !string.IsNullOrEmpty(_selectedPlaylistName) &&
        !_smartMixes.ContainsKey(_selectedPlaylistName) &&
        _musicPlaylists.ContainsKey(_selectedPlaylistName);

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
        Add("MusicAddToPlaylist", () => _ = PromptAddSelectedToPlaylistAsync(), () => _unified && CanBrowseMusic && (SelectedMusicTracks.Length > 0 || SelectedTrack is not null) && !_modalDialogOpen);
        Add("MusicRemoveFromPlaylist", RemoveSelectedFromActivePlaylist, () => _unified && CanBrowseMusic && IsCustomPlaylistSelected && (SelectedMusicTracks.Length > 0 || SelectedTrack is not null));
        Add("MusicPlayPlaylist", () => { if (_selectedPlaylistName is { } p) PlayPlaylistByName(p); }, () => _unified && CanBrowseMusic && IsCustomPlaylistSelected);
        Add("MusicQueuePlaylist", () => { if (_selectedPlaylistName is { } p) QueuePlaylistByName(p); }, () => _unified && CanBrowseMusic && IsCustomPlaylistSelected);
        Add("MusicRenamePlaylist", () => { if (_selectedPlaylistName is { } p) _ = PromptRenamePlaylistAsync(p); }, () => _unified && CanBrowseMusic && IsCustomPlaylistSelected && !_modalDialogOpen);
        Add("MusicDeletePlaylist", () => { if (_selectedPlaylistName is { } p) _ = ConfirmDeletePlaylistAsync(p); }, () => _unified && CanBrowseMusic && IsCustomPlaylistSelected && !_modalDialogOpen);
        Add("MusicExportPlaylistM3u", () => { if (_selectedPlaylistName is { } p) _ = ExportPlaylistM3uAsync(p); }, () => _unified && CanBrowseMusic && IsCustomPlaylistSelected && !_modalDialogOpen);
        Add("MusicImportPlaylistM3u", () => _ = ImportPlaylistM3uAsync(), () => _unified && CanBrowseMusic && !_modalDialogOpen);
        Add("MusicManagePlaylists", () => _ = ShowManagePlaylistsDialogAsync(), () => _unified && CanBrowseMusic && !_modalDialogOpen);
        Add("MusicLyricsToggle", ToggleMusicLyrics, () => _unified && _panel == ShellPanel.Music);
        Add("MusicLoadLyrics", () => _ = PickLyricsFileAsync(), () => _unified && CanBrowseMusic);
        Add("MusicLyricsOffsetMinus", () => AdjustLyricsOffset(-0.5), () => _unified && _lyricsVisible);
        Add("MusicLyricsOffsetPlus", () => AdjustLyricsOffset(0.5), () => _unified && _lyricsVisible);

        if (_unified) RefreshPlaylistCombo();

        return [MediaNavigation, MusicChoose, MusicRefresh, MusicPlaySelected,
            MusicShuffleButton, MusicRepeatButton, MusicPrevTrackButton, MusicToggle, MusicNextTrackButton,
            MusicRewind, MusicForward, MusicStop,
            MusicNewPlaylistButton, MusicAddToPlaylistButton, MusicSelRemovePlaylistBtn,
            MusicLyricsToggleButton, MusicLoadLyricsButton, MusicLyricsOffsetMinus, MusicLyricsOffsetPlus];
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
        if (_unified) RebuildMusicMixShelf();
        RefreshCommands();
    }

    private MusicTrack BuildFallbackMusicTrack(string path)
    {
        var fileName = Path.GetFileName(path);
        var mime = MusicTrack.ContentTypeFor(fileName);
        if (mime is null)
        {
            var sniffed = EchoAudioSniffer.SniffFile(path);
            mime = sniffed is not EchoAudioContainer.Unknown ? EchoAudioSniffer.MimeFor(sniffed) : "audio/mpeg";
        }
        var stem = Path.GetFileNameWithoutExtension(fileName);
        return new MusicTrack(path, fileName, mime, string.IsNullOrWhiteSpace(stem) ? fileName : stem, "", null);
    }

    private IReadOnlyList<MusicTrack> ResolveTracksForPlaylist(string playlistName)
    {
        EnsurePlaylistsLoaded();
        if (_smartMixes.TryGetValue(playlistName, out var smartMix))
        {
            var set = new HashSet<string>(smartMix.TrackPaths, StringComparer.OrdinalIgnoreCase);
            return (_musicCollection?.Tracks ?? []).Where(t => set.Contains(t.Path)).ToArray();
        }
        if (!_musicPlaylists.TryGetValue(playlistName, out var paths) || paths.Count == 0) return [];

        var byPath = new Dictionary<string, MusicTrack>(StringComparer.OrdinalIgnoreCase);
        if (_musicCollection is not null)
        {
            foreach (var t in _musicCollection.Tracks) byPath[t.Path] = t;
        }
        var result = new List<MusicTrack>(paths.Count);
        foreach (var p in paths)
        {
            if (byPath.TryGetValue(p, out var known)) result.Add(known);
            else if (File.Exists(p) && !FileExclusionFilter.ShouldExclude(p)) result.Add(BuildFallbackMusicTrack(p));
        }
        return result;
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
            if (name.Length == 0 || string.Equals(name, "All Tracks", StringComparison.OrdinalIgnoreCase) || _smartMixes.ContainsKey(name))
            {
                SetMusicMessage("Enter a unique non-empty playlist name.");
                return;
            }
            EnsurePlaylistsLoaded();
            if (!_musicPlaylists.ContainsKey(name))
            {
                _musicPlaylists[name] = [];
                SavePlaylists();
            }
            RefreshPlaylistCombo();
            RebuildMusicMixShelf();
            RefreshCommands();
            SetMusicMessage($"Created playlist “{name}”. Select a track and click + To Playlist.");
        }
        finally { _modalDialogOpen = false; }
    }

    private async Task PromptAddSelectedToPlaylistAsync(IReadOnlyList<MusicTrack>? explicitTracks = null)
    {
        var targets = explicitTracks is { Count: > 0 }
            ? explicitTracks.ToArray()
            : SelectedMusicTracks is { Length: > 0 } sel ? sel : (SelectedTrack is { } one ? [one] : []);
        if (targets.Length == 0 || Root.XamlRoot is not { } root) return;
        EnsurePlaylistsLoaded();

        _modalDialogOpen = true;
        try
        {
            var targetPaths = targets.Select(t => t.Path).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            var headerText = new TextBlock
            {
                Text = targets.Length == 1
                    ? $"{targets[0].Title}{(string.IsNullOrWhiteSpace(targets[0].Artist) ? "" : $" · {targets[0].Artist}")}"
                    : $"{targets.Length} selected tracks",
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                TextTrimming = TextTrimming.CharacterEllipsis,
            };

            var inlineInput = new TextBox
            {
                PlaceholderText = "New playlist name…",
                MaxLength = 80,
            };
            AutomationProperties.SetAutomationId(inlineInput, "MusicInlineNewPlaylistInput");

            var inlineCreateBtn = new Button
            {
                Content = "+ Create",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawSecondaryButtonStyle"],
            };
            AutomationProperties.SetAutomationId(inlineCreateBtn, "MusicInlineNewPlaylistBtn");

            var inlineRow = new Grid { ColumnSpacing = 6 };
            inlineRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            inlineRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(inlineInput, 0);
            Grid.SetColumn(inlineCreateBtn, 1);
            inlineRow.Children.Add(inlineInput);
            inlineRow.Children.Add(inlineCreateBtn);

            var checklist = new StackPanel { Spacing = 4 };
            AutomationProperties.SetAutomationId(checklist, "MusicPlaylistChecklist");

            var emptyHint = new TextBlock
            {
                Text = "No playlists yet. Create one above to add your selection.",
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
                Visibility = _musicPlaylists.Count == 0 ? Visibility.Visible : Visibility.Collapsed,
            };

            var checkRows = new Dictionary<string, CheckBox>(StringComparer.OrdinalIgnoreCase);

            CheckBox AddPlaylistCheckRow(string playlistName, bool? initialChecked)
            {
                var count = _musicPlaylists.TryGetValue(playlistName, out var list) ? list.Count : 0;
                var cb = new CheckBox
                {
                    Content = $"{playlistName} ({count} track{(count == 1 ? "" : "s")})",
                    IsThreeState = initialChecked is null,
                    IsChecked = initialChecked,
                    Tag = playlistName,
                };
                AutomationProperties.SetName(cb, playlistName);
                checklist.Children.Add(cb);
                checkRows[playlistName] = cb;
                emptyHint.Visibility = Visibility.Collapsed;
                return cb;
            }

            foreach (var name in _musicPlaylists.Keys.OrderBy(k => k, StringComparer.OrdinalIgnoreCase))
            {
                var existing = _musicPlaylists[name];
                var hitCount = targetPaths.Count(p => existing.Any(e => string.Equals(e, p, StringComparison.OrdinalIgnoreCase)));
                bool? state = hitCount == targetPaths.Length ? true : (hitCount == 0 ? false : null);
                if (!string.IsNullOrEmpty(_selectedPlaylistName) && string.Equals(name, _selectedPlaylistName, StringComparison.OrdinalIgnoreCase))
                    state = true;
                AddPlaylistCheckRow(name, state);
            }

            void CreateInlinePlaylist()
            {
                var newName = inlineInput.Text.Trim();
                if (newName.Length == 0 || string.Equals(newName, "All Tracks", StringComparison.OrdinalIgnoreCase) || _smartMixes.ContainsKey(newName))
                {
                    inlineInput.Focus(FocusState.Programmatic);
                    return;
                }
                if (!_musicPlaylists.ContainsKey(newName))
                {
                    _musicPlaylists[newName] = [];
                    SavePlaylists();
                }
                if (checkRows.TryGetValue(newName, out var existingCb))
                {
                    existingCb.IsChecked = true;
                }
                else
                {
                    AddPlaylistCheckRow(newName, true);
                }
                inlineInput.Text = "";
                RefreshPlaylistCombo();
                RebuildMusicMixShelf();
            }

            inlineCreateBtn.Click += (_, _) => CreateInlinePlaylist();
            inlineInput.KeyDown += (_, args) =>
            {
                if (args.Key == VirtualKey.Enter)
                {
                    CreateInlinePlaylist();
                    args.Handled = true;
                }
            };

            var scroll = new ScrollViewer
            {
                MaxHeight = 260,
                Content = checklist,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            };

            var panel = new StackPanel { Spacing = 10, MinWidth = 390 };
            panel.Children.Add(headerText);
            panel.Children.Add(inlineRow);
            panel.Children.Add(emptyHint);
            panel.Children.Add(scroll);

            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Add to Playlist",
                Content = panel,
                PrimaryButtonText = "Save",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dlg, "MusicPlaylistPickerDialog");
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;

            var addedCount = 0;
            var removedCount = 0;
            foreach (var (name, cb) in checkRows)
            {
                if (!_musicPlaylists.TryGetValue(name, out var list)) continue;
                if (cb.IsChecked == true)
                {
                    foreach (var path in targetPaths)
                    {
                        if (!list.Any(p => string.Equals(p, path, StringComparison.OrdinalIgnoreCase)))
                        {
                            list.Add(path);
                            addedCount++;
                        }
                    }
                }
                else if (cb.IsChecked == false)
                {
                    var before = list.Count;
                    list.RemoveAll(p => targetPaths.Any(tp => string.Equals(tp, p, StringComparison.OrdinalIgnoreCase)));
                    removedCount += before - list.Count;
                }
            }

            SavePlaylists();
            RefreshPlaylistCombo();
            RebuildMusicMixShelf();
            FilterMusic(SelectedTrack?.Path ?? targets[0].Path);
            RefreshCommands();

            var summary = (addedCount, removedCount) switch
            {
                (> 0, > 0) => $"Updated playlists (+{addedCount}, -{removedCount}).",
                (> 0, 0) => targets.Length == 1
                    ? $"Added “{targets[0].Title}” to {addedCount} playlist(s)."
                    : $"Added {targets.Length} tracks to playlist(s).",
                (0, > 0) => $"Removed from {removedCount} playlist entry(s).",
                _ => "Playlist memberships saved.",
            };
            SetMusicMessage(summary);
            ShowMakawToast(summary);
        }
        finally { _modalDialogOpen = false; }
    }

    private void RemoveSelectedFromActivePlaylist()
    {
        if (!IsCustomPlaylistSelected || _selectedPlaylistName is not { } plName) return;
        EnsurePlaylistsLoaded();
        if (!_musicPlaylists.TryGetValue(plName, out var list)) return;
        var targets = SelectedMusicTracks is { Length: > 0 } sel ? sel : (SelectedTrack is { } one ? [one] : []);
        if (targets.Length == 0) return;

        var removed = 0;
        var toRemove = new HashSet<string>(targets.Select(t => t.Path), StringComparer.OrdinalIgnoreCase);
        removed = list.RemoveAll(p => toRemove.Contains(p));
        if (removed == 0) return;

        SavePlaylists();
        RefreshPlaylistCombo();
        RebuildMusicMixShelf();
        FilterMusic(null);
        RefreshCommands();
        var msg = $"Removed {removed} track(s) from “{plName}”.";
        SetMusicMessage(msg);
        ShowMakawToast(msg);
    }

    private void PlayPlaylistByName(string playlistName)
    {
        _selectedPlaylistName = playlistName;
        RefreshPlaylistCombo();
        RebuildMusicMixShelf();
        FilterMusic(null);
        if (_visibleTracks.Length > 0)
        {
            MusicList.SelectedItem = _visibleTracks[0];
            PlaySelectedTrack();
        }
        else
        {
            SetMusicMessage($"Playlist “{playlistName}” has no tracks yet.");
        }
    }

    private void QueuePlaylistByName(string playlistName)
    {
        var tracks = ResolveTracksForPlaylist(playlistName);
        if (tracks.Count == 0)
        {
            ShowMakawToast($"Playlist “{playlistName}” is empty.");
            return;
        }
        foreach (var t in tracks) _echoQueue.Enqueue(t);
        RefreshQueuePanel();
        var msg = $"Added {tracks.Count} track(s) from “{playlistName}” to Up Next queue.";
        SetMusicMessage(msg);
        ShowMakawToast(msg);
    }

    private async Task PromptRenamePlaylistAsync(string oldName)
    {
        if (_modalDialogOpen || Root.XamlRoot is not { } root) return;
        EnsurePlaylistsLoaded();
        if (!_musicPlaylists.TryGetValue(oldName, out var items)) return;

        _modalDialogOpen = true;
        try
        {
            var box = new TextBox { Text = oldName, MaxLength = 80 };
            box.SelectAll();
            AutomationProperties.SetAutomationId(box, "MusicRenamePlaylistInput");
            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = $"Rename Playlist “{oldName}”",
                Content = box,
                PrimaryButtonText = "Rename",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dlg, "MusicRenamePlaylistDialog");
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;

            var newName = box.Text.Trim();
            if (newName.Length == 0 || string.Equals(newName, "All Tracks", StringComparison.OrdinalIgnoreCase) || _smartMixes.ContainsKey(newName))
            {
                SetMusicMessage("Enter a valid playlist name.");
                return;
            }
            if (string.Equals(oldName, newName, StringComparison.OrdinalIgnoreCase)) return;
            if (_musicPlaylists.ContainsKey(newName))
            {
                SetMusicMessage($"Playlist “{newName}” already exists.");
                return;
            }
            _musicPlaylists.Remove(oldName);
            _musicPlaylists[newName] = items;
            if (string.Equals(_selectedPlaylistName, oldName, StringComparison.OrdinalIgnoreCase))
                _selectedPlaylistName = newName;
            SavePlaylists();
            RefreshPlaylistCombo();
            RebuildMusicMixShelf();
            FilterMusic(SelectedTrack?.Path);
            RefreshCommands();
            SetMusicMessage($"Renamed playlist to “{newName}”.");
        }
        finally { _modalDialogOpen = false; }
    }

    private async Task ConfirmDeletePlaylistAsync(string playlistName)
    {
        if (_modalDialogOpen || Root.XamlRoot is not { } root) return;
        EnsurePlaylistsLoaded();
        if (!_musicPlaylists.ContainsKey(playlistName)) return;

        _modalDialogOpen = true;
        try
        {
            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = $"Delete Playlist “{playlistName}”?",
                Content = "This removes the playlist entry from Echo. Your audio files on disk will NOT be deleted.",
                PrimaryButtonText = "Delete Playlist",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dlg, "MusicDeletePlaylistDialog");
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;

            _musicPlaylists.Remove(playlistName);
            if (string.Equals(_selectedPlaylistName, playlistName, StringComparison.OrdinalIgnoreCase))
                _selectedPlaylistName = null;
            SavePlaylists();
            RefreshPlaylistCombo();
            RebuildMusicMixShelf();
            FilterMusic(SelectedTrack?.Path);
            RefreshCommands();
            SetMusicMessage($"Deleted playlist “{playlistName}”.");
        }
        finally { _modalDialogOpen = false; }
    }

    private async Task ExportPlaylistM3uAsync(string playlistName)
    {
        var tracks = ResolveTracksForPlaylist(playlistName);
        if (tracks.Count == 0)
        {
            ShowMakawToast($"Playlist “{playlistName}” has no tracks to export.");
            return;
        }
        var suggested = EchoPlaylistDownloadManager.SanitizeSegment(playlistName, "Echo Playlist");
        string? savePath;
        try
        {
            savePath = await DocumentPicker.PickSaveFileAsync(
                AppWindow.Id,
                suggested,
                "M3U8 Playlist",
                ".m3u8",
                _lifetime.Token);
        }
        catch (Exception ex) when (ex is COMException or UnauthorizedAccessException or OperationCanceledException) { return; }
        if (string.IsNullOrWhiteSpace(savePath)) return;

        var dir = Path.GetDirectoryName(savePath) ?? Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);
        var m3uEntries = tracks.Select(t => (t.Title, t.Artist, (int)(t.Duration?.TotalSeconds ?? 0), t.Path)).ToArray();
        var written = EchoLibraryResolver.WritePlaylistM3u8(dir, Path.GetFileNameWithoutExtension(savePath), m3uEntries);
        ShowMakawToast($"Exported {tracks.Count} track(s) -> {Path.GetFileName(written)}");
    }

    private async Task ImportPlaylistM3uAsync()
    {
        string? filePath;
        try
        {
            filePath = await DocumentPicker.PickFileByExtensionsAsync(
                AppWindow.Id,
                PickerLocationId.MusicLibrary,
                [".m3u8", ".m3u"],
                _lifetime.Token);
        }
        catch (Exception ex) when (ex is COMException or UnauthorizedAccessException or OperationCanceledException) { return; }
        if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath)) return;

        var baseDir = Path.GetDirectoryName(filePath) ?? "";
        var foundPaths = new List<string>();
        foreach (var rawLine in File.ReadAllLines(filePath))
        {
            var line = rawLine.Trim();
            if (line.Length == 0 || line.StartsWith('#')) continue;
            var candidate = Path.IsPathRooted(line) ? line : Path.GetFullPath(Path.Combine(baseDir, line));
            if (File.Exists(candidate) && !FileExclusionFilter.ShouldExclude(candidate) && MusicTrack.ContentTypeFor(candidate) is not null)
                foundPaths.Add(candidate);
        }
        if (foundPaths.Count == 0)
        {
            ShowMakawToast("No existing local audio files found in that playlist.");
            return;
        }

        var plName = Path.GetFileNameWithoutExtension(filePath).Trim();
        if (string.IsNullOrWhiteSpace(plName)) plName = "Imported Playlist";
        RegisterEchoPlaylistEntries(plName, foundPaths);
        await SyncDownloadedAudioTracksIntoLibraryAsync(foundPaths);
        _selectedPlaylistName = plName;
        RefreshPlaylistCombo();
        RebuildMusicMixShelf();
        FilterMusic(foundPaths[0]);
        RefreshCommands();
        ShowMakawToast($"Imported “{plName}” ({foundPaths.Count} tracks)");
    }

    private async Task ShowManagePlaylistsDialogAsync()
    {
        if (_modalDialogOpen || Root.XamlRoot is not { } root) return;
        EnsurePlaylistsLoaded();

        string? deferredAction = null;
        string? deferredName = null;

        _modalDialogOpen = true;
        try
        {
            var newNameBox = new TextBox { PlaceholderText = "New playlist name…", MaxLength = 80 };
            AutomationProperties.SetAutomationId(newNameBox, "ManagePlaylistsNewInput");
            var newBtn = new Button
            {
                Content = "+ Create",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawSecondaryButtonStyle"],
            };
            AutomationProperties.SetAutomationId(newBtn, "ManagePlaylistsNewBtn");

            var newRow = new Grid { ColumnSpacing = 6 };
            newRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            newRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(newNameBox, 0);
            Grid.SetColumn(newBtn, 1);
            newRow.Children.Add(newNameBox);
            newRow.Children.Add(newBtn);

            var listPanel = new StackPanel { Spacing = 6 };
            AutomationProperties.SetAutomationId(listPanel, "ManagePlaylistsList");

            ContentDialog? dlg = null;

            void RebuildList()
            {
                listPanel.Children.Clear();
                if (_musicPlaylists.Count == 0)
                {
                    listPanel.Children.Add(new TextBlock
                    {
                        Text = "No custom playlists yet. Create one above or download a playlist in Discover.",
                        FontSize = 12,
                        TextWrapping = TextWrapping.Wrap,
                        Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
                    });
                    return;
                }

                foreach (var kv in _musicPlaylists.OrderBy(p => p.Key, StringComparer.OrdinalIgnoreCase))
                {
                    var plName = kv.Key;
                    var row = new Border
                    {
                        Padding = new Thickness(10, 8, 10, 8),
                        CornerRadius = new CornerRadius(6),
                        Background = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"],
                        BorderBrush = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"],
                        BorderThickness = new Thickness(1),
                    };
                    var grid = new Grid { ColumnSpacing = 8 };
                    grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

                    var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                    info.Children.Add(new TextBlock { Text = plName, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis });
                    info.Children.Add(new TextBlock
                    {
                        Text = $"{kv.Value.Count} track{(kv.Value.Count == 1 ? "" : "s")}",
                        FontSize = 11.5,
                        Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
                    });
                    Grid.SetColumn(info, 0);
                    grid.Children.Add(info);

                    var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
                    Button MakeBtn(string text, Action onClick)
                    {
                        var b = new Button { Content = text, Padding = new Thickness(8, 4, 8, 4), FontSize = 11.5 };
                        b.Click += (_, _) => onClick();
                        return b;
                    }
                    actions.Children.Add(MakeBtn("Play", () => { deferredAction = "play"; deferredName = plName; dlg?.Hide(); }));
                    actions.Children.Add(MakeBtn("Queue", () => QueuePlaylistByName(plName)));
                    actions.Children.Add(MakeBtn("Rename", () => { deferredAction = "rename"; deferredName = plName; dlg?.Hide(); }));
                    actions.Children.Add(MakeBtn("Export", () => { deferredAction = "export"; deferredName = plName; dlg?.Hide(); }));
                    actions.Children.Add(MakeBtn("Delete", () => { deferredAction = "delete"; deferredName = plName; dlg?.Hide(); }));
                    Grid.SetColumn(actions, 1);
                    grid.Children.Add(actions);

                    row.Child = grid;
                    listPanel.Children.Add(row);
                }
            }

            void CreateInDialog()
            {
                var name = newNameBox.Text.Trim();
                if (name.Length == 0 || string.Equals(name, "All Tracks", StringComparison.OrdinalIgnoreCase) || _smartMixes.ContainsKey(name))
                    return;
                if (!_musicPlaylists.ContainsKey(name))
                {
                    _musicPlaylists[name] = [];
                    SavePlaylists();
                    RefreshPlaylistCombo();
                    RebuildMusicMixShelf();
                }
                newNameBox.Text = "";
                RebuildList();
            }

            newBtn.Click += (_, _) => CreateInDialog();
            newNameBox.KeyDown += (_, args) =>
            {
                if (args.Key == VirtualKey.Enter) { CreateInDialog(); args.Handled = true; }
            };
            RebuildList();

            var content = new StackPanel { Spacing = 10, MinWidth = 480 };
            content.Children.Add(newRow);
            content.Children.Add(new ScrollViewer { MaxHeight = 320, Content = listPanel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });

            dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Manage Echo Playlists",
                Content = content,
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dlg, "MusicManagePlaylistsDialog");
            await dlg.ShowAsync();
        }
        finally { _modalDialogOpen = false; }

        if (deferredName is { } name)
        {
            switch (deferredAction)
            {
                case "play": PlayPlaylistByName(name); break;
                case "rename": await PromptRenamePlaylistAsync(name); break;
                case "export": await ExportPlaylistM3uAsync(name); break;
                case "delete": await ConfirmDeletePlaylistAsync(name); break;
            }
        }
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
        if (path is null && !string.IsNullOrWhiteSpace(_profilePath))
        {
            var cached = Path.Combine(_profilePath, "lyrics-cache", Path.GetFileNameWithoutExtension(track.Path) + ".lrc");
            if (File.Exists(cached) && !FileExclusionFilter.ShouldExclude(cached))
                path = cached;
        }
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
            if (path is not null)
            {
                _musicUserPickedCustomFolder = !IsDefaultEchoRoot(path);
                loaded = await LoadMusicAsync(path, null, token);
            }
        }, () =>
        {
            if (_panel != ShellPanel.Music) return;
            if (loaded) FocusMusic(); else RestorePickerFocus(previous, MusicChoose);
        });
    }

    private bool IsDefaultEchoRoot(string path)
    {
        try
        {
            var full = Path.GetFullPath(path).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            var myMusic = Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);
            if (!string.IsNullOrWhiteSpace(myMusic) &&
                string.Equals(full, Path.GetFullPath(myMusic).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar), StringComparison.OrdinalIgnoreCase))
                return true;
            var dlRoot = CurrentDownloadsRoot();
            if (!string.IsNullOrWhiteSpace(dlRoot) &&
                string.Equals(full, Path.GetFullPath(dlRoot).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar), StringComparison.OrdinalIgnoreCase))
                return true;
        }
        catch { }
        return false;
    }

    private string ResolveMusicAllowedRoot(string collectionRoot, string trackPath)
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

        if (IsUnder(collectionRoot, trackPath)) return collectionRoot;
        var dlRoot = CurrentDownloadsRoot();
        if (IsUnder(dlRoot, trackPath)) return dlRoot;
        var myMusic = Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);
        if (IsUnder(myMusic, trackPath)) return myMusic;
        return Path.GetDirectoryName(trackPath) ?? collectionRoot;
    }

    private void ReadMusic(string root, string? selected) =>
        StartWork(async token => { await LoadMusicAsync(root, selected, token); }, FocusMusic);

    private async Task<bool> LoadMusicAsync(string root, string? selected, CancellationToken token)
    {
        SetMusicMessage("Reading the selected music folder…");
        try
        {
            List<string> extraRoots = [];
            List<string> extraFiles = [];
            if (_unified)
            {
                EnsurePlaylistsLoaded();
                var mgr = EnsureEchoDownloadManager();
                var dlCompleted = mgr.CompletedAudioFiles();
                extraFiles.AddRange(dlCompleted);
                foreach (var pl in _musicPlaylists.Values)
                {
                    foreach (var p in pl)
                    {
                        if (!string.IsNullOrWhiteSpace(p) && File.Exists(p)) extraFiles.Add(p);
                    }
                }
                if (!_musicUserPickedCustomFolder)
                {
                    var dlRoot = CurrentDownloadsRoot();
                    var myMusic = Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);
                    if (!string.IsNullOrWhiteSpace(dlRoot) && Directory.Exists(dlRoot)) extraRoots.Add(dlRoot);
                    if (!string.IsNullOrWhiteSpace(myMusic) && Directory.Exists(myMusic)) extraRoots.Add(myMusic);
                }
            }

            var collection = await Task.Run(
                () => MusicLibrary.ReadUnifiedAsync(root, extraRoots, extraFiles, token),
                token);
            token.ThrowIfCancellationRequested();
            _musicCollection = collection;
            RebuildSmartMixes();
            RefreshPlaylistCombo();
            var myMusicDir = Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);
            var dlDir = _unified ? CurrentDownloadsRoot() : "";
            if (_unified && !_musicUserPickedCustomFolder &&
                !string.IsNullOrWhiteSpace(myMusicDir) && Directory.Exists(myMusicDir) &&
                !string.IsNullOrWhiteSpace(dlDir) && Directory.Exists(dlDir) &&
                !string.Equals(Path.GetFullPath(myMusicDir), Path.GetFullPath(dlDir), StringComparison.OrdinalIgnoreCase))
            {
                MusicFolder.Text = "Music + Downloads";
                ToolTipService.SetToolTip(MusicFolder, $"{collection.Root}\n{dlDir}");
            }
            else
            {
                MusicFolder.Text = collection.Root;
                ToolTipService.SetToolTip(MusicFolder, collection.Root);
            }
            FilterMusic(selected);
            if (_unified) RefreshEchoDiscoverDownloadedBadges();
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException or COMException)
        {
            token.ThrowIfCancellationRequested();
            SetMusicMessage("Makaw couldn’t read that local folder. Check access or choose another folder.");
            return false;
        }
    }

    internal async Task SyncDownloadedAudioTracksIntoLibraryAsync(IReadOnlyList<string> paths)
    {
        if (!_unified || _closing || paths.Count == 0) return;
        if (_musicCollection is null)
        {
            EnsureMediaLibraryPopulated(MediaSection.Music);
            return;
        }

        var existingPaths = new HashSet<string>(_musicCollection.Tracks.Select(t => t.Path), StringComparer.OrdinalIgnoreCase);
        var added = new List<MusicTrack>();
        foreach (var path in paths.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            if (string.IsNullOrWhiteSpace(path) || !File.Exists(path) || existingPaths.Contains(path) || VideoItem.IsVideoPath(path))
                continue;
            try
            {
                var allowedRoot = ResolveMusicAllowedRoot(_musicCollection.Root, path);
                var track = await Task.Run(() => MusicLibrary.ReadSingleTrackAsync(path, allowedRoot, _lifetime.Token), _lifetime.Token);
                if (track is not null && existingPaths.Add(track.Path))
                {
                    added.Add(track);
                }
            }
            catch (OperationCanceledException) { return; }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException) { }
        }
        if (added.Count == 0 || _closing || _musicCollection is null) return;

        var merged = _musicCollection.Tracks
            .Concat(added)
            .OrderBy(t => t.Title, NaturalSortComparer.Instance)
            .ThenBy(t => t.FileName, NaturalSortComparer.Instance)
            .ToArray();
        _musicCollection = _musicCollection with { Tracks = merged };
        RebuildSmartMixes();
        RefreshPlaylistCombo();
        FilterMusic(SelectedTrack?.Path);
        RebuildMusicMixShelf();
        RefreshEchoDiscoverDownloadedBadges();
        RefreshCommands();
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
                var inSnapshot = snapshot.Tracks.Where(t => set.Contains(t.Path)).ToList();
                var inSnapshotPaths = new HashSet<string>(inSnapshot.Select(t => t.Path), StringComparer.OrdinalIgnoreCase);
                var missingPaths = playlistPaths
                    .Where(p => !string.IsNullOrWhiteSpace(p) && !inSnapshotPaths.Contains(p) && File.Exists(p) && !FileExclusionFilter.ShouldExclude(p))
                    .Distinct(StringComparer.OrdinalIgnoreCase)
                    .ToArray();
                if (missingPaths.Length > 0)
                {
                    foreach (var p in missingPaths) inSnapshot.Add(BuildFallbackMusicTrack(p));
                    _ = SyncDownloadedAudioTracksIntoLibraryAsync(missingPaths);
                }
                source = inSnapshot;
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
            var allowedRoot = ResolveMusicAllowedRoot(collection.Root, track.Path);
            file = LocalMusicFile.Open(allowedRoot, track.Path);
            var sniffed = EchoAudioSniffer.SniffFile(track.Path);
            var playbackMime = sniffed is not EchoAudioContainer.Unknown
                ? EchoAudioSniffer.MimeFor(sniffed)
                : track.ContentType;
            StopMusicInternal(keepEchoStage);
            _musicPlayer = new MusicPlayer(
                file,
                playbackMime,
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
