using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private Control[] RegisterHomeCommands()
    {
        if (!_unified) return [];

        Add("HomeLibDocs", () => OpenDocumentsLibraryFolder(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments)), () => CanWork);
        Add("HomeLibDownloads", () => OpenDocumentsLibraryFolder(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads")), () => CanWork);
        Add("HomeLibMusic", () =>
        {
            SelectMediaSection(MediaSection.Music);
            var folder = Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);
            if (Directory.Exists(folder)) ReadMusic(folder, null);
        }, () => CanWork && _musicPreview);
        Add("HomeLibVideos", () =>
        {
            SelectMediaSection(MediaSection.Video);
            var folder = Environment.GetFolderPath(Environment.SpecialFolder.MyVideos);
            if (Directory.Exists(folder)) ReadVideos(folder, null);
        }, () => CanWork && _musicPreview);
        Add("HomeLibPictures", () =>
        {
            ShowPanel(ShellPanel.Gallery);
            var folder = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
            if (Directory.Exists(folder)) ReadPhotos(folder, null);
        }, () => CanWork && _musicPreview);
        Add("HomeRemoveRecent", () =>
        {
            if (RecentList.SelectedItem is DocumentState doc) _ = RemoveRecentDocumentAsync(doc);
        }, () => CanWork && RecentList.SelectedItem is DocumentState);

        return [HomeLibDocsButton, HomeLibDownloadsButton, HomeLibMusicButton, HomeLibVideosButton, HomeLibPicturesButton, HomeRemoveRecentButton];
    }

    private void RefreshHomeDashboard()
    {
        if (!_initialized) return;

        var hour = DateTime.Now.Hour;
        HomeGreeting.Text = hour switch
        {
            < 12 => "Good morning",
            < 18 => "Good afternoon",
            _ => "Good evening",
        };

        var hasRecentDoc = _recent.Count > 0;
        HomeDocFallbackOpen.Visibility = hasRecentDoc ? Visibility.Collapsed : Visibility.Visible;

        // Browser Continue Card (exclude Private tabs so private browsing never leaks onto Home)
        HomeContinueBrowserCard.Visibility = _browserPreview ? Visibility.Visible : Visibility.Collapsed;
        if (_browserPreview)
        {
            var regularTabs = _tabs.Where(t => !t.IsPrivate).ToList();
            if (regularTabs.Count > 0)
            {
                var active = ActiveTab is { IsPrivate: false } current ? current : regularTabs[^1];
                var activeLabel = active.Header.Text;
                HomeBrowserSummary.Text = regularTabs.Count == 1
                    ? $"1 open tab · {activeLabel}"
                    : $"{regularTabs.Count} open tabs · {activeLabel}";
                HomeBrowserAction.Content = "Resume Compass";
            }
            else if (_browserRestore.Session is { Tabs.Count: > 0 } saved)
            {
                var nonBlank = saved.Tabs.Count(t => !string.IsNullOrEmpty(t) && !IsLoopbackUrl(t));
                HomeBrowserSummary.Text = nonBlank > 0
                    ? (nonBlank == 1 ? "1 saved tab ready to restore" : $"{nonBlank} saved tabs ready to restore")
                    : "Ready for fast, private-by-default browsing";
                HomeBrowserAction.Content = nonBlank > 0 ? "Restore Session" : "Open Compass";
            }
            else
            {
                HomeBrowserSummary.Text = "Ready for fast, private-by-default browsing";
                HomeBrowserAction.Content = "Open Compass";
            }
        }

        // Media Continue Card
        HomeContinueMediaCard.Visibility = _musicPreview ? Visibility.Visible : Visibility.Collapsed;
        if (_musicPreview)
        {
            if (_activeVideo is { } video)
            {
                HomeMediaSummary.Text = $"Cinema · {video.Title}";
                HomeMediaAction.Content = "Resume Cinema";
            }
            else if (_playingTrack is { } playing)
            {
                var stateLabel = _playback?.State switch
                {
                    MusicPlaybackState.Playing => "Playing now",
                    MusicPlaybackState.Paused => "Paused",
                    MusicPlaybackState.Ended => "Ended",
                    _ => "Loaded",
                };
                HomeMediaSummary.Text = $"{playing.Title} · {stateLabel}";
                HomeMediaAction.Content = "Open Lounge";
            }
            else if (_musicCollection is { } collection)
            {
                var folderName = Path.GetFileName(collection.Root.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
                if (string.IsNullOrEmpty(folderName)) folderName = collection.Root;
                HomeMediaSummary.Text = $"{collection.Tracks.Count} tracks · {folderName}";
                HomeMediaAction.Content = "Open Lounge";
            }
            else if (_videoCollection is { } vcol)
            {
                HomeMediaSummary.Text = $"{vcol.Videos.Count} videos loaded";
                HomeMediaAction.Content = "Open Lounge";
            }
            else
            {
                HomeMediaSummary.Text = "Echo Music & Cinema Video from your local libraries";
                HomeMediaAction.Content = "Open Lounge";
            }
        }

        // Studio Continue Card
        HomeContinueStudioCard.Visibility = _studioPreview ? Visibility.Visible : Visibility.Collapsed;
        if (_studioPreview)
        {
            if (_studio.Project is { } project)
            {
                var folderName = Path.GetFileName(project.Root.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
                if (string.IsNullOrEmpty(folderName)) folderName = project.Root;
                var docName = _studio.Document is { } doc ? Path.GetFileName(doc.Path) : null;
                var fileText = docName is not null
                    ? (_studio.IsDirty ? $"{docName} (unsaved)" : docName)
                    : $"{_studioTabs.Count} open tab(s)";
                HomeStudioSummary.Text = $"{folderName} · {fileText}";
                HomeStudioAction.Content = "Resume Anvil";
            }
            else
            {
                HomeStudioSummary.Text = "Multi-tab code editor & instant Shell";
                HomeStudioAction.Content = "Open Anvil";
            }
        }

        RefreshUnifiedActivityFeed();
    }

    private void OnRecentContextOpen(object sender, RoutedEventArgs args)
    {
        if (sender is FrameworkElement { DataContext: DocumentState doc })
        {
            RequestOpenFile(doc.Source.Path);
        }
    }

    private void OnRecentContextReveal(object sender, RoutedEventArgs args)
    {
        if (sender is FrameworkElement { DataContext: DocumentState doc })
        {
            Explorer.RevealFile(doc.Source.Path);
        }
    }

    private void OnRecentContextRemove(object sender, RoutedEventArgs args)
    {
        if (sender is FrameworkElement { DataContext: DocumentState doc })
        {
            _ = RemoveRecentDocumentAsync(doc);
        }
    }

    private async Task RemoveRecentDocumentAsync(DocumentState doc)
    {
        try
        {
            await Task.Run(() => _store.RemoveDocument(doc.Source.Id));
            _recent = await Task.Run(() => _store.ReadRecent(_docxPreview));
            RefreshHome();
            SetStatus($"Removed “{doc.Title}” from Recent (original file kept on disk).");
        }
        catch (Exception ex)
        {
            SetStatus($"Couldn’t remove from Recent: {ex.Message}");
        }
    }
}
