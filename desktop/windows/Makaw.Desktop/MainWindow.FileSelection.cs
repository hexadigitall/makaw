using System.Runtime.InteropServices;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private bool _docsSelectMode;
    private bool _musicSelectMode;
    private bool _videoSelectMode;
    private bool _photoSelectMode;
    private bool _studioSelectMode;

    private MusicTrack[] SelectedMusicTracks =>
        MusicList?.SelectedItems.OfType<MusicTrack>().ToArray() ?? [];

    private VideoItem[] SelectedVideoItems =>
        (_unified && _videoDetailsMode ? VideoDetailsList?.SelectedItems : VideoList?.SelectedItems)
            ?.OfType<VideoItem>().ToArray() ?? [];

    private PhotoItem[] SelectedPhotoItems =>
        IsPhotoStageOpen && _activePhoto is { } active
            ? [active]
            : PhotoList?.SelectedItems.OfType<PhotoItem>().ToArray() ?? [];

    private StudioEntry[] SelectedStudioEntries =>
        StudioProjectList?.SelectedItems.OfType<StudioEntry>().ToArray() ?? [];

    private Control[] RegisterFileSelectionCommands()
    {
        if (!_unified) return [];

        Add("DocsLibSelectToggle", ToggleDocsSelectMode, () => CanWork && _panel == ShellPanel.Reader && _showingDocsLibrary);
        Add("DocsLibSelectAll", () => { DocsLibraryList.SelectAll(); UpdateDocsSelectionBar(); },
            () => CanWork && _panel == ShellPanel.Reader && _showingDocsLibrary && _docsLibraryRows.Length > 0);
        Add("DocsLibClearSelection", () =>
        {
            _docsSelectMode = false;
            DocsLibraryList.SelectionMode = ListViewSelectionMode.Extended;
            DocsLibraryList.SelectedItems.Clear();
            UpdateDocsSelectionBar();
            RefreshCommands();
        }, () => _panel == ShellPanel.Reader && _showingDocsLibrary);

        Add("MusicSelectModeToggle", ToggleMusicSelectMode, () => CanBrowseMusic);
        Add("MusicSelectAll", () => { MusicList.SelectAll(); UpdateMusicSelectionBar(); },
            () => CanBrowseMusic && MusicList.Items.Count > 0);
        Add("MusicClearSelection", ClearMusicSelectionMode, () => CanBrowseMusic);
        Add("MusicRevealSelected", () => { if (SelectedMusicTracks is [{ } first, ..]) Explorer.RevealFile(first.Path); },
            () => CanBrowseMusic && SelectedMusicTracks.Length > 0);
        Add("MusicRenameSelected", () => _ = RenameSelectedMusicAsync(),
            () => CanBrowseMusic && SelectedMusicTracks.Length == 1 && !_modalDialogOpen);
        Add("MusicDeleteSelected", () => _ = DeleteSelectedMusicAsync(),
            () => CanBrowseMusic && SelectedMusicTracks.Length > 0 && !_modalDialogOpen);

        Add("VideoSelectModeToggle", ToggleVideoSelectMode, () => CanBrowseVideos);
        Add("VideoSelectAll", SelectAllVideos, () => CanBrowseVideos && ((_unified && _videoDetailsMode ? VideoDetailsList.Items.Count : VideoList.Items.Count) > 0));
        Add("VideoClearSelection", ClearVideoSelectionMode, () => CanBrowseVideos);
        Add("VideoRevealSelected", () => { if (SelectedVideoItems is [{ } first, ..]) Explorer.RevealFile(first.Path); },
            () => CanBrowseVideos && SelectedVideoItems.Length > 0);
        Add("VideoRenameSelected", () => _ = RenameSelectedVideoAsync(),
            () => CanBrowseVideos && SelectedVideoItems.Length == 1 && !_modalDialogOpen);
        Add("VideoDeleteSelected", () => _ = DeleteSelectedVideosAsync(),
            () => CanBrowseVideos && SelectedVideoItems.Length > 0 && !_modalDialogOpen);

        Add("PhotoSelectModeToggle", TogglePhotoSelectMode, () => CanBrowsePhotos);
        Add("PhotoSelectAll", () => { PhotoList.SelectAll(); UpdatePhotoSelectionBar(); },
            () => CanBrowsePhotos && _visiblePhotos.Length > 0);
        Add("PhotoClearSelection", ClearPhotoSelectionMode, () => CanBrowsePhotos);
        Add("PhotoRevealSelected", () => { if (SelectedPhotoItems is [{ } first, ..]) Explorer.RevealFile(first.Path); },
            () => _panel == ShellPanel.Gallery && SelectedPhotoItems.Length > 0);
        Add("PhotoRenameSelected", () => _ = RenameSelectedPhotoAsync(),
            () => _panel == ShellPanel.Gallery && SelectedPhotoItems.Length == 1 && !_modalDialogOpen);
        Add("PhotoDeleteSelected", () => _ = DeleteSelectedPhotosAsync(),
            () => _panel == ShellPanel.Gallery && SelectedPhotoItems.Length > 0 && !_modalDialogOpen);

        Add("StudioSelectModeToggle", ToggleStudioSelectMode, () => InStudio && _studio.Folder is not null);
        Add("StudioSelectAll", () => { StudioProjectList.SelectAll(); UpdateStudioSelectionBar(); },
            () => InStudio && _studio.Folder is not null && StudioProjectList.Items.Count > 0);
        Add("StudioClearSelection", ClearStudioSelectionMode, () => InStudio);

        return
        [
            DocsLibSelectToggle, DocsSelectAllBtn, DocsSelCopyBtn, DocsSelCutBtn, DocsSelZipBtn, DocsSelDelBtn, DocsSelDoneBtn,
            MusicSelectModeButton, MusicSelectAllBtn, MusicSelQueueBtn, MusicSelPlaylistBtn, MusicSelRevealBtn, MusicSelRenameBtn, MusicSelDeleteBtn, MusicSelDoneBtn,
            VideoSelectModeButton, VideoSelectAllBtn, VideoSelSeriesBtn, VideoSelRevealBtn, VideoSelRenameBtn, VideoSelDeleteBtn, VideoSelDoneBtn,
            PhotoSelectModeButton, PhotoSelectAllBtn, PhotoSelRevealBtn, PhotoSelRenameBtn, PhotoSelDeleteBtn, PhotoSelDoneBtn,
            PhotoLightboxDeleteButton,
            StudioSelectModeButton, StudioSelectAllBtn, StudioSelDeleteBtn, StudioSelDoneBtn,
        ];
    }

    private static void SwitchListSelectionMode<T>(ListViewBase list, ListViewSelectionMode target)
    {
        var preserved = list.SelectedItems.OfType<T>().ToArray();
        list.SelectionMode = target;
        foreach (var item in preserved) list.SelectedItems.Add(item);
    }

    private void ToggleDocsSelectMode()
    {
        _docsSelectMode = !_docsSelectMode;
        SwitchListSelectionMode<DocsLibraryRow>(DocsLibraryList, _docsSelectMode ? ListViewSelectionMode.Multiple : ListViewSelectionMode.Extended);
        UpdateDocsSelectionBar();
        RefreshCommands();
    }

    private void ToggleMusicSelectMode()
    {
        _musicSelectMode = !_musicSelectMode;
        SwitchListSelectionMode<MusicTrack>(MusicList, _musicSelectMode ? ListViewSelectionMode.Multiple : ListViewSelectionMode.Extended);
        UpdateMusicSelectionBar();
        RefreshCommands();
    }

    private void ClearMusicSelectionMode()
    {
        _musicSelectMode = false;
        MusicList.SelectionMode = ListViewSelectionMode.Extended;
        MusicList.SelectedItems.Clear();
        UpdateMusicSelectionBar();
        RefreshCommands();
    }

    private void ToggleVideoSelectMode()
    {
        _videoSelectMode = !_videoSelectMode;
        var mode = _videoSelectMode ? ListViewSelectionMode.Multiple : ListViewSelectionMode.Extended;
        SwitchListSelectionMode<VideoItem>(VideoList, mode);
        SwitchListSelectionMode<VideoItem>(VideoDetailsList, mode);
        UpdateVideoSelectionBar();
        RefreshCommands();
    }

    private void SelectAllVideos()
    {
        if (_unified && _videoDetailsMode) VideoDetailsList.SelectAll();
        else VideoList.SelectAll();
        UpdateVideoSelectionBar();
    }

    private void ClearVideoSelectionMode()
    {
        _videoSelectMode = false;
        VideoList.SelectionMode = ListViewSelectionMode.Extended;
        VideoDetailsList.SelectionMode = ListViewSelectionMode.Extended;
        VideoList.SelectedItems.Clear();
        VideoDetailsList.SelectedItems.Clear();
        UpdateVideoSelectionBar();
        RefreshCommands();
    }

    private void TogglePhotoSelectMode()
    {
        _photoSelectMode = !_photoSelectMode;
        SwitchListSelectionMode<PhotoItem>(PhotoList, _photoSelectMode ? ListViewSelectionMode.Multiple : ListViewSelectionMode.Extended);
        UpdatePhotoSelectionBar();
        RefreshCommands();
    }

    private void ClearPhotoSelectionMode()
    {
        _photoSelectMode = false;
        PhotoList.SelectionMode = ListViewSelectionMode.Extended;
        PhotoList.SelectedItems.Clear();
        UpdatePhotoSelectionBar();
        RefreshCommands();
    }

    private void ToggleStudioSelectMode()
    {
        _studioSelectMode = !_studioSelectMode;
        SwitchListSelectionMode<StudioEntry>(StudioProjectList, _studioSelectMode ? ListViewSelectionMode.Multiple : ListViewSelectionMode.Extended);
        UpdateStudioSelectionBar();
        RefreshCommands();
    }

    private void ClearStudioSelectionMode()
    {
        _studioSelectMode = false;
        StudioProjectList.SelectionMode = ListViewSelectionMode.Extended;
        StudioProjectList.SelectedItems.Clear();
        UpdateStudioSelectionBar();
        RefreshCommands();
    }

    private void UpdateAllSelectionBars()
    {
        if (!_unified) return;
        UpdateDocsSelectionBar();
        UpdateMusicSelectionBar();
        UpdateVideoSelectionBar();
        UpdatePhotoSelectionBar();
        UpdateStudioSelectionBar();
    }

    private void UpdateDocsSelectionBar()
    {
        if (!_unified || DocsSelectionBar is null) return;
        var count = SelectedDocsLibraryRows.Count;
        DocsLibSelectToggle.IsChecked = _docsSelectMode;
        DocsSelectionBar.Visibility = (_docsSelectMode || count > 1) && _showingDocsLibrary ? Visibility.Visible : Visibility.Collapsed;
        DocsSelectionCountText.Text = count == 1 ? "1 selected" : $"{count} selected";
    }

    private void UpdateMusicSelectionBar()
    {
        if (!_unified || MusicSelectionBar is null) return;
        var count = SelectedMusicTracks.Length;
        MusicSelectModeButton.IsChecked = _musicSelectMode;
        MusicSelectionBar.Visibility = _musicSelectMode || count > 1 ? Visibility.Visible : Visibility.Collapsed;
        MusicSelectionCountText.Text = count == 1 ? "1 track selected" : $"{count} tracks selected";
        if (MusicSelRemovePlaylistBtn is not null)
            MusicSelRemovePlaylistBtn.Visibility = IsCustomPlaylistSelected ? Visibility.Visible : Visibility.Collapsed;
    }

    private void UpdateVideoSelectionBar()
    {
        if (!_unified || VideoSelectionBar is null) return;
        var count = SelectedVideoItems.Length;
        VideoSelectModeButton.IsChecked = _videoSelectMode;
        VideoSelectionBar.Visibility = _videoSelectMode || count > 1 ? Visibility.Visible : Visibility.Collapsed;
        VideoSelectionCountText.Text = count == 1 ? "1 video selected" : $"{count} videos selected";
    }

    private void UpdatePhotoSelectionBar()
    {
        if (!_unified || PhotoSelectionBar is null) return;
        var count = PhotoList?.SelectedItems.Count ?? 0;
        PhotoSelectModeButton.IsChecked = _photoSelectMode;
        PhotoSelectionBar.Visibility = (_photoSelectMode || count > 1) && !IsPhotoStageOpen ? Visibility.Visible : Visibility.Collapsed;
        PhotoSelectionCountText.Text = count == 1 ? "1 photo selected" : $"{count} photos selected";
    }

    private void UpdateStudioSelectionBar()
    {
        if (!_unified || StudioSelectionBar is null) return;
        var count = SelectedStudioEntries.Length;
        StudioSelectModeButton.IsChecked = _studioSelectMode;
        StudioSelectionBar.Visibility = _studioSelectMode || count > 1 ? Visibility.Visible : Visibility.Collapsed;
        StudioSelectionCountText.Text = count == 1 ? "1 item selected" : $"{count} items selected";
    }

    private void OnPhotoMenuAction(object sender, RoutedEventArgs e)
    {
        if (sender is not MenuFlyoutItem { Tag: string tag } item) return;
        var photo = (item.DataContext as PhotoItem) ?? SelectedPhoto;
        if (photo is null) return;
        PhotoList.SelectedItem = photo;

        switch (tag)
        {
            case "PhotoOpenSelected":
                if (_photoCollection is { } col) OpenPhoto(photo, col.Root);
                break;
            case "PhotoCtxRename":
                _ = RenameSelectedPhotoAsync();
                break;
            case "PhotoCtxReveal":
                Explorer.RevealFile(photo.Path);
                break;
            case "PhotoCtxDelete":
                _ = DeleteSelectedPhotosAsync();
                break;
        }
    }

    private async Task<bool> ConfirmRecycleBinDeleteAsync(string summary, string dialogId)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return false;
        _modalDialogOpen = true;
        try
        {
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Move to Recycle Bin",
                Content = new TextBlock { Text = summary, TextWrapping = TextWrapping.Wrap },
                PrimaryButtonText = "Move to Recycle Bin",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dialog, dialogId);
            return await dialog.ShowAsync() == ContentDialogResult.Primary;
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException)
        {
            return false;
        }
        finally
        {
            _modalDialogOpen = false;
        }
    }

    private async Task<string?> PromptRenameLocalFileAsync(string currentPath, string dialogId)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return null;
        var currentName = Path.GetFileName(currentPath);
        var box = new TextBox
        {
            Text = currentName,
            SelectionStart = 0,
            SelectionLength = Path.GetFileNameWithoutExtension(currentName).Length,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        var err = new TextBlock
        {
            Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.OrangeRed),
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Visibility = Visibility.Collapsed,
        };
        var panel = new StackPanel { Spacing = 8, MinWidth = 380 };
        panel.Children.Add(box);
        panel.Children.Add(err);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Rename file",
            Content = panel,
            PrimaryButtonText = "Rename",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dialog, dialogId);

        string? renamed = null;
        dialog.PrimaryButtonClick += (_, args) =>
        {
            try
            {
                renamed = FileOperations.RenameItem(currentPath, box.Text);
            }
            catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
            {
                err.Text = ex.Message;
                err.Visibility = Visibility.Visible;
                args.Cancel = true;
            }
        };

        _modalDialogOpen = true;
        try
        {
            await dialog.ShowAsync();
            return renamed;
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException)
        {
            return null;
        }
        finally
        {
            _modalDialogOpen = false;
        }
    }

    private async Task DeleteSelectedMusicAsync()
    {
        var items = SelectedMusicTracks;
        if (_musicCollection is not { } col || items.Length == 0) return;
        var prompt = items.Length == 1
            ? $"Move “{items[0].FileName}” to the Windows Recycle Bin?"
            : $"Move {items.Length} selected audio files to the Windows Recycle Bin?";
        if (!await ConfirmRecycleBinDeleteAsync(prompt, "MusicDeleteDialog")) return;

        try
        {
            if (_playingTrack is { } playing && items.Any(t => string.Equals(t.Path, playing.Path, StringComparison.OrdinalIgnoreCase)))
            {
                StopMusic();
            }
            await Task.Run(() =>
            {
                foreach (var t in items) FileOperations.MoveToRecycleBin(t.Path);
            });
            var deletedSet = new HashSet<string>(items.Select(t => t.Path), StringComparer.OrdinalIgnoreCase);
            EnsurePlaylistsLoaded();
            var changedPl = false;
            foreach (var list in _musicPlaylists.Values)
            {
                if (list.RemoveAll(p => deletedSet.Contains(p)) > 0) changedPl = true;
            }
            if (changedPl) SavePlaylists();
            _echoDownloadManager?.SyncDeletedPaths(deletedSet);
            _echoDiscoverBadgeSignature = null;
            RefreshEchoDiscoverDownloadedBadges();
            if (_echoSubMode == EchoSubMode.Downloads) RefreshEchoDownloadsView();
            _musicSelectMode = false;
            MusicList.SelectionMode = ListViewSelectionMode.Extended;
            ReadMusic(col.Root, null);
            var msg = items.Length == 1 ? $"Moved “{items[0].FileName}” to Recycle Bin" : $"Moved {items.Length} tracks to Recycle Bin";
            SetMusicMessage(msg);
            ShowMakawToast(msg);
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
    }

    private async Task RenameSelectedMusicAsync()
    {
        var items = SelectedMusicTracks;
        if (_musicCollection is not { } col || items.Length != 1) return;
        var track = items[0];
        var wasPlaying = _playingTrack is { } p && string.Equals(p.Path, track.Path, StringComparison.OrdinalIgnoreCase);
        if (wasPlaying) StopMusic();
        var renamed = await PromptRenameLocalFileAsync(track.Path, "MusicRenameDialog");
        if (!string.IsNullOrEmpty(renamed))
        {
            EnsurePlaylistsLoaded();
            var updatedPl = false;
            foreach (var list in _musicPlaylists.Values)
            {
                for (var i = 0; i < list.Count; i++)
                {
                    if (string.Equals(list[i], track.Path, StringComparison.OrdinalIgnoreCase))
                    {
                        list[i] = renamed;
                        updatedPl = true;
                    }
                }
            }
            if (updatedPl) SavePlaylists();
            ReadMusic(col.Root, renamed);
            ShowMakawToast($"Renamed to {Path.GetFileName(renamed)}");
        }
    }

    private async Task DeleteSelectedVideosAsync()
    {
        var items = SelectedVideoItems;
        if (_videoCollection is not { } col || items.Length == 0) return;
        var prompt = items.Length == 1
            ? $"Move “{items[0].FileName}” to the Windows Recycle Bin?"
            : $"Move {items.Length} selected videos to the Windows Recycle Bin?";
        if (!await ConfirmRecycleBinDeleteAsync(prompt, "VideoDeleteDialog")) return;

        try
        {
            if (_activeVideo is { } active && items.Any(v => string.Equals(v.Path, active.Path, StringComparison.OrdinalIgnoreCase)))
            {
                CloseVideoPlayer();
            }
            await Task.Run(() =>
            {
                foreach (var v in items) FileOperations.MoveToRecycleBin(v.Path);
            });
            _videoSelectMode = false;
            VideoList.SelectionMode = ListViewSelectionMode.Extended;
            VideoDetailsList.SelectionMode = ListViewSelectionMode.Extended;
            ReadVideos(col.Root, null);
            var msg = items.Length == 1 ? $"Moved “{items[0].FileName}” to Recycle Bin" : $"Moved {items.Length} videos to Recycle Bin";
            SetVideoMessage(msg);
            ShowMakawToast(msg);
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
    }

    private async Task RenameSelectedVideoAsync()
    {
        var items = SelectedVideoItems;
        if (_videoCollection is not { } col || items.Length != 1) return;
        var video = items[0];
        if (_activeVideo is { } active && string.Equals(active.Path, video.Path, StringComparison.OrdinalIgnoreCase))
        {
            CloseVideoPlayer();
        }
        var renamed = await PromptRenameLocalFileAsync(video.Path, "VideoRenameDialog");
        if (!string.IsNullOrEmpty(renamed))
        {
            ReadVideos(col.Root, renamed);
            ShowMakawToast($"Renamed to {Path.GetFileName(renamed)}");
        }
    }

    private async Task DeleteSelectedPhotosAsync()
    {
        var items = SelectedPhotoItems;
        if (_photoCollection is not { } col || items.Length == 0) return;
        var prompt = items.Length == 1
            ? $"Move “{items[0].FileName}” to the Windows Recycle Bin?"
            : $"Move {items.Length} selected photos to the Windows Recycle Bin?";
        if (!await ConfirmRecycleBinDeleteAsync(prompt, "PhotoDeleteDialog")) return;

        string? nextPhotoAfterLightbox = null;
        var reopenLightbox = false;
        if (IsPhotoStageOpen && _activePhoto is { } active)
        {
            reopenLightbox = true;
            var idx = Array.IndexOf(_visiblePhotos, active);
            if (idx >= 0)
            {
                if (idx + 1 < _visiblePhotos.Length) nextPhotoAfterLightbox = _visiblePhotos[idx + 1].Path;
                else if (idx - 1 >= 0) nextPhotoAfterLightbox = _visiblePhotos[idx - 1].Path;
            }
            ClosePhotoLightbox();
        }

        try
        {
            await Task.Run(() =>
            {
                foreach (var p in items) FileOperations.MoveToRecycleBin(p.Path);
            });
            _photoSelectMode = false;
            PhotoList.SelectionMode = ListViewSelectionMode.Extended;
            ReadPhotos(col.Root, nextPhotoAfterLightbox);
            var msg = items.Length == 1 ? $"Moved “{items[0].FileName}” to Recycle Bin" : $"Moved {items.Length} photos to Recycle Bin";
            SetPhotoMessage(msg);
            ShowMakawToast(msg);
            if (reopenLightbox && nextPhotoAfterLightbox is not null &&
                _visiblePhotos.FirstOrDefault(p => string.Equals(p.Path, nextPhotoAfterLightbox, StringComparison.OrdinalIgnoreCase)) is { } replacement)
            {
                OpenPhoto(replacement, col.Root);
            }
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            ShowIssue(ex.Message);
        }
    }

    private async Task RenameSelectedPhotoAsync()
    {
        var items = SelectedPhotoItems;
        if (_photoCollection is not { } col || items.Length != 1) return;
        var photo = items[0];
        var wasLightbox = IsPhotoStageOpen && _activePhoto is { } active && string.Equals(active.Path, photo.Path, StringComparison.OrdinalIgnoreCase);
        if (wasLightbox) ClosePhotoLightbox();
        var renamed = await PromptRenameLocalFileAsync(photo.Path, "PhotoRenameDialog");
        if (!string.IsNullOrEmpty(renamed))
        {
            ReadPhotos(col.Root, renamed);
            ShowMakawToast($"Renamed to {Path.GetFileName(renamed)}");
        }
    }
}
