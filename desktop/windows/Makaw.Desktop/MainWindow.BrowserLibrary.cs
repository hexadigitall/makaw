using Makaw.Desktop.Data;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private enum BrowserDrawerMode { None, Downloads, Bookmarks, History, Assistant }

    private BrowserLibraryStore? _browserLibrary;
    private IReadOnlyList<BrowserBookmark> _browserBookmarks = [];
    private IReadOnlyList<BrowserHistoryItem> _browserHistory = [];
    private BrowserDrawerMode _browserDrawer = BrowserDrawerMode.None;
    private bool _bookmarksBarVisible = true;
    private bool _browserFindVisible;
    private bool _browserLibraryMutated;

    private static readonly (string Title, string Url, string Badge, string ColorHex)[] DefaultQuickLinks =
    [
        ("Google", "https://www.google.com/", "G", "#3B82F6"),
        ("GitHub", "https://github.com/", "GH", "#6366F1"),
        ("MDN Web Docs", "https://developer.mozilla.org/", "M", "#0EA5E9"),
        ("Wikipedia", "https://www.wikipedia.org/", "W", "#64748B"),
        ("YouTube", "https://www.youtube.com/", "YT", "#EF4444"),
        ("Stack Overflow", "https://stackoverflow.com/", "SO", "#F59E0B"),
    ];

    private Control[] RegisterBrowserLibraryCommands()
    {
        if (!_browserPreview) return [];
        if (_unified)
        {
            BrowserBookmarkButton.Visibility = Visibility.Visible;
            BrowserFindButton.Visibility = Visibility.Visible;
            BrowserBookmarksButton.Visibility = Visibility.Visible;
            BrowserHistoryButton.Visibility = Visibility.Visible;
        }

        Add("BrowserBookmarkToggle", ToggleCurrentPageBookmark,
            () => _unified && InBrowser && ActiveTab?.Engine?.Address is not null);
        Add("BrowserBookmarksDrawer", () => ToggleBrowserDrawer(BrowserDrawerMode.Bookmarks),
            () => _unified && InBrowser);
        Add("BrowserHistoryDrawer", () =>
        {
            if (!InBrowser) ShowPanel(ShellPanel.Browser);
            ToggleBrowserDrawer(BrowserDrawerMode.History);
        }, () => _unified && _initialized && !_closing, VirtualKey.H);
        Add("BrowserBookmarksBarToggle", ToggleBookmarksBar,
            () => _unified && InBrowser, VirtualKey.B, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        Add("BrowserDrawerDownloadsTab", () => SetBrowserDrawer(BrowserDrawerMode.Downloads),
            () => InBrowser && _downloadsPreview && _downloadPicker is null);
        Add("BrowserDrawerBookmarksTab", () => SetBrowserDrawer(BrowserDrawerMode.Bookmarks),
            () => _unified && InBrowser);
        Add("BrowserDrawerHistoryTab", () => SetBrowserDrawer(BrowserDrawerMode.History),
            () => _unified && InBrowser);
        Add("BrowserDrawerClose", CloseBrowserDrawer,
            () => InBrowser && _browserDrawer != BrowserDrawerMode.None && _downloadPicker is null);
        Add("BrowserFindToggle", ToggleBrowserFind,
            () => _unified && InBrowser && ActiveTab?.Engine?.State == BrowserLoadState.Ready);
        Add("BrowserFindNext", () => _ = RunBrowserFindAsync(backwards: false),
            () => _unified && InBrowser && _browserFindVisible && !string.IsNullOrWhiteSpace(BrowserFindInput.Text));
        Add("BrowserFindPrev", () => _ = RunBrowserFindAsync(backwards: true),
            () => _unified && InBrowser && _browserFindVisible && !string.IsNullOrWhiteSpace(BrowserFindInput.Text));
        Add("BrowserFindClose", HideBrowserFind,
            () => _unified && InBrowser && _browserFindVisible);
        Add("BrowserClearHistory", ClearBrowserHistory,
            () => _unified && InBrowser && _browserHistory.Count > 0);

        return
        [
            BrowserBookmarkButton, BrowserBookmarksButton,
            BrowserHistoryButton,
            BrowserFindButton, BrowserFindPrevButton, BrowserFindNextButton, BrowserFindCloseButton,
            BrowserDrawerCloseButton, DrawerDownloadsTab, DrawerBookmarksTab, DrawerHistoryTab, BrowserClearHistoryButton,
            BrowserRecentClearButton
        ];
    }

    private void ApplyDeferredBrowserLibrary(IReadOnlyList<BrowserBookmark> bookmarks, IReadOnlyList<BrowserHistoryItem> history)
    {
        if (_closing || _browserLibraryMutated) return;
        _browserBookmarks = bookmarks;
        _browserHistory = history;
        if (InBrowser)
        {
            RefreshBookmarksBar();
            if (_browserDrawer == BrowserDrawerMode.Bookmarks) RefreshBookmarksDrawer();
            else if (_browserDrawer == BrowserDrawerMode.History) RefreshHistoryDrawer();
            if (ActiveTab?.Engine?.State == BrowserLoadState.New) RefreshBrowserNewTab();
            UpdateOmniboxBookmarkAndShield(ActiveTab?.Engine?.Address, ActiveTab?.Engine?.State ?? BrowserLoadState.New);
        }
        if (_paletteOpen) RefreshCommandPalette();
    }

    private void RecordBrowserVisit(string url, string title)
    {
        if (!_unified || _browserLibrary is null) return;
        _browserLibraryMutated = true;
        _browserLibrary.RecordVisit(url, title);
        _browserHistory = _browserLibrary.ReadHistory();
        if (_browserDrawer == BrowserDrawerMode.History) RefreshHistoryDrawer();
        RefreshHomeDashboard();
    }

    private bool IsCurrentPageBookmarked() =>
        _unified && ActiveTab?.Engine?.Address is { } uri &&
        _browserBookmarks.Any(b => string.Equals(b.Url, uri.AbsoluteUri, StringComparison.OrdinalIgnoreCase));

    private void UpdateOmniboxBookmarkAndShield(Uri? address, BrowserLoadState state)
    {
        if (address is { } uri)
        {
            var https = string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase);
            var loopback = uri.IsLoopback;
            BrowserSecurityIcon.Glyph = https ? "\uE72E" : (loopback ? "\uE774" : "\uE7BA");
            ToolTipService.SetToolTip(BrowserSecurityIcon, https
                ? "Secure HTTPS connection · Content & pop-up shield active"
                : (loopback ? "Local loopback connection" : "Unencrypted HTTP connection · Use caution"));
        }
        else
        {
            BrowserSecurityIcon.Glyph = "\uE721";
            ToolTipService.SetToolTip(BrowserSecurityIcon, "Search Google or enter web address");
        }

        if (!_unified) return;
        var saved = IsCurrentPageBookmarked();
        BrowserBookmarkIcon.Glyph = saved ? "\uE735" : "\uE734";
        BrowserBookmarkIcon.Foreground = saved
            ? (Brush)Microsoft.UI.Xaml.Application.Current.Resources["AccentTextFillColorPrimaryBrush"]
            : (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"];
        ToolTipService.SetToolTip(BrowserBookmarkButton, saved ? "Remove bookmark (Ctrl+D)" : "Bookmark this page (Ctrl+D)");
        AutomationProperties.SetName(BrowserBookmarkButton, saved ? "Remove bookmark" : "Bookmark this page");

        var sitePaused = address is { } currentAddr && BrowserContentShield.IsSitePaused(currentAddr.IdnHost);
        var blocked = (ActiveTab?.Engine?.BlockedCount ?? 0) + (ActiveTab?.Engine?.BlockedPopupCount ?? 0);
        BrowserShieldLabel.Text = !BrowserContentShield.Enabled
            ? "Shield Off"
            : sitePaused ? "Shield · Paused" : blocked > 0 ? $"Shield · {blocked}" : "Shield";
        ToolTipService.SetToolTip(BrowserShieldButton, !BrowserContentShield.Enabled
            ? "Content Shield paused (click to resume)"
            : sitePaused
                ? $"Content Shield paused on {address?.IdnHost} (use Browser menu to resume)"
                : blocked > 0 ? $"Content Shield active · blocked {blocked} ad(s)/tracker(s)/pop-up(s)" : "Content Shield active (blocking ads, trackers & pop-unders)");

        if (state == BrowserLoadState.New) RefreshBrowserNewTab();
    }

    private void ToggleCurrentPageBookmark()
    {
        if (!_unified || _browserLibrary is null || ActiveTab?.Engine?.Address is not { } uri) return;
        _browserLibraryMutated = true;
        var title = ActiveTab.Engine.Title;
        var added = _browserLibrary.ToggleBookmark(uri.AbsoluteUri, title);
        _browserBookmarks = _browserLibrary.ReadBookmarks();
        RefreshBookmarksBar();
        RefreshBookmarksDrawer();
        UpdateBrowserSurface();
        BrowserStatus.Text = added ? $"Bookmarked “{title}”" : $"Removed bookmark “{title}”";
    }

    private void ToggleBookmarksBar()
    {
        _bookmarksBarVisible = !_bookmarksBarVisible;
        RefreshBookmarksBar();
    }

    private void RefreshBookmarksBar()
    {
        if (!_unified) return;
        BrowserBookmarksBarItems.Children.Clear();
        var visible = InBrowser && _bookmarksBarVisible && _browserBookmarks.Count > 0;
        BrowserBookmarksBar.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
        if (!visible) return;

        foreach (var bookmark in _browserBookmarks.Take(12))
        {
            var label = new TextBlock
            {
                Text = bookmark.Title,
                FontSize = 12,
                MaxWidth = 150,
                TextTrimming = TextTrimming.CharacterEllipsis,
                VerticalAlignment = VerticalAlignment.Center
            };
            var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            content.Children.Add(new FontIcon { Glyph = "\uE735", FontSize = 11 });
            content.Children.Add(label);

            var pill = new Button
            {
                Content = content,
                Padding = new Thickness(8, 3, 8, 3),
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(4),
                Tag = bookmark.Url
            };
            ToolTipService.SetToolTip(pill, $"{bookmark.Title}\n{bookmark.Url}");
            pill.Click += (_, _) => OpenUrlInActiveTab(bookmark.Url);
            BrowserBookmarksBarItems.Children.Add(pill);
        }
    }

    private void ToggleBrowserDrawer(BrowserDrawerMode mode) =>
        SetBrowserDrawer(_browserDrawer == mode ? BrowserDrawerMode.None : mode);

    private void CloseBrowserDrawer() => SetBrowserDrawer(BrowserDrawerMode.None);

    private void SetBrowserDrawer(BrowserDrawerMode mode)
    {
        _browserDrawer = mode;
        _showDownloads = mode == BrowserDrawerMode.Downloads;

        BrowserDrawerBorder.Visibility = mode == BrowserDrawerMode.None ? Visibility.Collapsed : Visibility.Visible;
        BrowserDownloadsPanel.Visibility = mode == BrowserDrawerMode.Downloads ? Visibility.Visible : Visibility.Collapsed;
        BrowserBookmarksPanel.Visibility = mode == BrowserDrawerMode.Bookmarks ? Visibility.Visible : Visibility.Collapsed;
        BrowserHistoryPanel.Visibility = mode == BrowserDrawerMode.History ? Visibility.Visible : Visibility.Collapsed;
        BrowserAssistantPanel.Visibility = mode == BrowserDrawerMode.Assistant ? Visibility.Visible : Visibility.Collapsed;

        DrawerDownloadsTab.IsChecked = mode == BrowserDrawerMode.Downloads;
        DrawerBookmarksTab.IsChecked = mode == BrowserDrawerMode.Bookmarks;
        DrawerHistoryTab.IsChecked = mode == BrowserDrawerMode.History;
        DrawerAssistantTab.IsChecked = mode == BrowserDrawerMode.Assistant;

        BrowserDrawerTitle.Text = mode switch
        {
            BrowserDrawerMode.Downloads => "Downloads",
            BrowserDrawerMode.Bookmarks => "Bookmarks",
            BrowserDrawerMode.History => "History",
            BrowserDrawerMode.Assistant => "AI Assistant",
            _ => "",
        };

        if (mode == BrowserDrawerMode.Downloads) UpdateDownloadsSurface();
        else if (mode == BrowserDrawerMode.Bookmarks) RefreshBookmarksDrawer();
        else if (mode == BrowserDrawerMode.History) RefreshHistoryDrawer();

        UpdateBrowserSurface();
    }

    private void RefreshBookmarksDrawer()
    {
        if (!_unified) return;
        var query = BrowserBookmarksSearch.Text.Trim();
        var items = query.Length == 0
            ? _browserBookmarks.ToArray()
            : _browserBookmarks.Where(b =>
                b.Title.Contains(query, StringComparison.OrdinalIgnoreCase) ||
                b.Url.Contains(query, StringComparison.OrdinalIgnoreCase)).ToArray();

        BrowserBookmarksList.ItemsSource = items;
        BrowserBookmarksEmpty.Visibility = items.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        BrowserBookmarksEmpty.Text = query.Length == 0
            ? "No saved bookmarks yet. Click the star in the address bar (Ctrl+D) to save pages."
            : "No bookmarks match your filter.";
    }

    private void RefreshHistoryDrawer()
    {
        if (!_unified) return;
        var query = BrowserHistorySearch.Text.Trim();
        var items = query.Length == 0
            ? _browserHistory.ToArray()
            : _browserHistory.Where(h =>
                h.Title.Contains(query, StringComparison.OrdinalIgnoreCase) ||
                h.Url.Contains(query, StringComparison.OrdinalIgnoreCase)).ToArray();

        BrowserHistoryList.ItemsSource = items;
        BrowserHistoryEmpty.Visibility = items.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        BrowserHistoryEmpty.Text = query.Length == 0
            ? "Pages you visit in Browser will appear here."
            : "No history entries match your filter.";
        RefreshCommands();
    }

    private void ClearBrowserHistory()
    {
        if (!_unified || _browserLibrary is null) return;
        _browserLibraryMutated = true;
        _browserLibrary.ClearHistory();
        _browserHistory = [];
        RefreshHistoryDrawer();
        RefreshBrowserNewTab();
        BrowserStatus.Text = "Browser history cleared.";
    }

    private void RefreshBrowserNewTab()
    {
        if (!_unified) return;
        BrowserQuickLinksPanel.Children.Clear();

        // Editable Speed Dial (Android parity): persisted shortcuts seeded
        // from the defaults, with bookmarks merged in by URL.
        EnsureBrowserShortcutsLoaded();
        MergeBookmarksIntoShortcuts();
        var shortcutColors = new[] { "#3B82F6", "#6366F1", "#0EA5E9", "#64748B", "#EF4444", "#F59E0B", "#10B981", "#EC4899" };
        var shown = 0;
        foreach (var (title, url) in _browserShortcuts)
        {
            if (shown >= 11) break;
            // Keep the original default badges/colors for the seeded tiles.
            var badge = string.IsNullOrWhiteSpace(title) ? "★" : title[..1].ToUpperInvariant();
            var colorHex = shortcutColors[shown % shortcutColors.Length];
            foreach (var d in DefaultQuickLinks)
            {
                if (string.Equals(d.Url, url, StringComparison.OrdinalIgnoreCase))
                {
                    badge = d.Badge;
                    colorHex = d.ColorHex;
                    break;
                }
            }
            var host = Uri.TryCreate(url, UriKind.Absolute, out var u) ? u.IdnHost : url;
            BrowserQuickLinksPanel.Children.Add(CreateQuickLinkButton(string.IsNullOrWhiteSpace(title) ? host : title, host, url, badge, colorHex));
            shown++;
        }
        var editTile = CreateQuickLinkButton("Edit", "Shortcuts", "", "Edit", "#64748B", "\uE70F");
        AutomationProperties.SetAutomationId(editTile, "BrowserEditShortcutsTile");
        editTile.Click += (_, _) => _ = ShowEditBrowserShortcutsDialogAsync();
        BrowserQuickLinksPanel.Children.Add(editTile);

        var recent = _browserHistory.Take(4).ToArray();
        BrowserRecentHistorySection.Visibility = recent.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        BrowserRecentHistoryList.ItemsSource = recent;

        // Discover feed: cache-first render + background revalidation.
        KickoffNewsDiscoverRefresh();
    }

    private Button CreateQuickLinkButton(string title, string subtitle, string url, string badgeText, string colorHex, string? glyph = null)
    {
        var color = Windows.UI.Color.FromArgb(255,
            Convert.ToByte(colorHex.Substring(1, 2), 16),
            Convert.ToByte(colorHex.Substring(3, 2), 16),
            Convert.ToByte(colorHex.Substring(5, 2), 16));

        var badge = new Border
        {
            Width = 34,
            Height = 34,
            CornerRadius = new CornerRadius(8),
            Background = new SolidColorBrush(color),
            Child = glyph is not null
                ? new FontIcon
                {
                    Glyph = glyph,
                    FontSize = 18,
                    Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center
                }
                : new TextBlock
                {
                    Text = badgeText,
                    FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                    FontSize = 13,
                    Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center
                }
        };

        var labels = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        labels.Children.Add(new TextBlock
        {
            Text = title,
            Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["BodyStrongTextBlockStyle"],
            TextTrimming = TextTrimming.CharacterEllipsis
        });
        labels.Children.Add(new TextBlock
        {
            Text = subtitle,
            FontSize = 11,
            Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            TextTrimming = TextTrimming.CharacterEllipsis
        });

        var row = new Grid { ColumnSpacing = 10 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(badge);
        row.Children.Add(labels);
        Grid.SetColumn(labels, 1);

        var btn = new Button
        {
            Content = row,
            Width = 216,
            Padding = new Thickness(12, 10, 12, 10),
            Margin = new Thickness(0, 0, 8, 8),
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            CornerRadius = new CornerRadius(10)
        };
        ToolTipService.SetToolTip(btn, url);
        btn.Click += (_, _) => OpenUrlInActiveTab(url);
        return btn;
    }

    private void OnBrowserNewTabSearchKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key != VirtualKey.Enter) return;
        var text = BrowserNewTabSearch.Text.Trim();
        if (text.Length == 0) return;
        BrowserNewTabSearch.Text = string.Empty;
        OpenUrlInActiveTab(text);
        args.Handled = true;
    }

    private void OnBrowserBookmarksSearchChanged(object sender, TextChangedEventArgs args) => RefreshBookmarksDrawer();
    private void OnBrowserHistorySearchChanged(object sender, TextChangedEventArgs args) => RefreshHistoryDrawer();

    private void OnBrowserBookmarkItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is BrowserBookmark bookmark) OpenUrlInActiveTab(bookmark.Url);
    }

    private void OnBrowserHistoryItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is BrowserHistoryItem item) OpenUrlInActiveTab(item.Url);
    }

    private void OnRemoveBookmarkClick(object sender, RoutedEventArgs args)
    {
        if (_browserLibrary is null || sender is not FrameworkElement { Tag: string url }) return;
        _browserLibraryMutated = true;
        _browserLibrary.RemoveBookmark(url);
        _browserBookmarks = _browserLibrary.ReadBookmarks();
        RefreshBookmarksBar();
        RefreshBookmarksDrawer();
        UpdateBrowserSurface();
    }

    private void OnDeleteHistoryClick(object sender, RoutedEventArgs args)
    {
        if (_browserLibrary is null || sender is not FrameworkElement { Tag: long id }) return;
        _browserLibraryMutated = true;
        _browserLibrary.DeleteHistoryItem(id);
        _browserHistory = _browserLibrary.ReadHistory();
        RefreshHistoryDrawer();
        RefreshBrowserNewTab();
    }

    private void OnOpenLinkNewTabClick(object sender, RoutedEventArgs args)
    {
        var url = sender switch
        {
            FrameworkElement { Tag: string s } => s,
            FrameworkElement { DataContext: BrowserBookmark b } => b.Url,
            FrameworkElement { DataContext: BrowserHistoryItem h } => h.Url,
            _ => null,
        };
        if (url is not null && Uri.TryCreate(url, UriKind.Absolute, out var uri)) OpenUrlInNewTab(uri);
    }

    private void ToggleBrowserFind()
    {
        if (_browserFindVisible) HideBrowserFind();
        else ShowBrowserFind();
    }

    private void ShowBrowserFind()
    {
        if (!_unified || !InBrowser || ActiveTab?.Engine?.State != BrowserLoadState.Ready) return;
        _browserFindVisible = true;
        BrowserFindBar.Visibility = Visibility.Visible;
        BrowserFindInput.Focus(FocusState.Programmatic);
        BrowserFindInput.SelectAll();
        RefreshCommands();
    }

    private void HideBrowserFind()
    {
        if (!_browserFindVisible) return;
        _browserFindVisible = false;
        BrowserFindBar.Visibility = Visibility.Collapsed;
        _ = ActiveTab?.Engine?.ClearFindSelectionAsync();
        RefreshCommands();
    }

    private async Task RunBrowserFindAsync(bool backwards)
    {
        var query = BrowserFindInput.Text;
        if (ActiveTab?.Engine is { } engine && !string.IsNullOrEmpty(query))
        {
            await engine.FindInPageAsync(query, backwards);
        }
    }

    private void OnBrowserFindInputChanged(object sender, TextChangedEventArgs args) => RefreshCommands();

    private void OnBrowserFindKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter)
        {
            _ = RunBrowserFindAsync(backwards: KeyIsDown(VirtualKey.Shift));
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.Escape)
        {
            HideBrowserFind();
            args.Handled = true;
        }
    }
}
