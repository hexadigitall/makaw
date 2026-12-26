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
    private int _lastBrowserShortcutCols;
    private int _lastBrowserDiscoverCols;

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
        Add("BrowserSiteInfo", () => _ = ShowSiteInfoFlyoutAsync(),
            () => _unified && InBrowser);
        Add("BrowserReaderMode", () => _ = ToggleBrowserReaderModeAsync(),
            () => _unified && InBrowser && ActiveTab?.Engine?.State == BrowserLoadState.Ready);
        Add("BrowserTranslatePage", TranslateCurrentBrowserPage,
            () => _unified && InBrowser && ActiveTab?.Engine?.Address is not null);
        Add("BrowserToggleMobileUa", ToggleMobileUserAgent,
            () => _unified && InBrowser);
        Add("BrowserPrintPdf", () => _ = PrintOrExportPagePdfAsync(),
            () => _unified && InBrowser && ActiveTab?.Engine?.State == BrowserLoadState.Ready);
        Add("BrowserCaptureScreenshot", () => _ = CaptureBrowserScreenshotAsync(),
            () => _unified && InBrowser && ActiveTab?.Engine?.State == BrowserLoadState.Ready);
        Add("BrowserDevTools", () => ActiveTab?.Engine?.OpenDevTools(),
            () => _unified && InBrowser && ActiveTab?.Engine?.State == BrowserLoadState.Ready);
        Add("BrowserClearBrowsingData", () => _ = ShowClearBrowsingDataDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen);
        Add("BrowserExportBookmarks", () => _ = ExportBookmarksHtmlAsync(),
            () => _unified && _browserBookmarks.Count > 0 && !_modalDialogOpen);
        Add("BrowserImportBookmarks", () => _ = ImportBookmarksHtmlFromLibraryAsync(),
            () => _unified && !_closing && !_modalDialogOpen);

        return
        [
            BrowserBookmarkButton, BrowserBookmarksButton,
            BrowserHistoryButton, BrowserSiteInfoButton,
            BrowserFindButton, BrowserFindPrevButton, BrowserFindNextButton, BrowserFindCloseButton,
            BrowserDrawerCloseButton, DrawerDownloadsTab, DrawerBookmarksTab, DrawerHistoryTab, BrowserClearHistoryButton,
            BrowserRecentClearButton, BrowserExportBookmarksBtn, BrowserImportBookmarksBtn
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
        if (BrowserShieldBadge is not null)
        {
            BrowserShieldBadge.Visibility = BrowserContentShield.Enabled && !sitePaused && blocked > 0 ? Visibility.Visible : Visibility.Collapsed;
            BrowserShieldBadge.Text = blocked > 99 ? "99+" : blocked.ToString();
        }
        ToolTipService.SetToolTip(BrowserShieldButton, !BrowserContentShield.Enabled
            ? "Content Shield paused (click to resume)"
            : sitePaused
                ? $"Content Shield paused on {address?.IdnHost} (use Browser menu to resume)"
                : blocked > 0 ? $"Content Shield active · blocked {blocked} ad(s)/tracker(s)/pop-up(s)" : "Content Shield active (blocking ads, trackers & pop-unders)");

        if (state == BrowserLoadState.New) RefreshBrowserNewTab();
    }

    private void ToggleCurrentPageBookmark()
    {
        if (!_unified || _browserLibrary is null || ActiveTab is not { Engine: { Address: { } uri } eng } tab) return;
        _browserLibraryMutated = true;
        var isPriv = tab.IsPrivate;
        var title = eng.Title;
        var added = _browserLibrary.ToggleBookmark(uri.AbsoluteUri, title);
        _browserBookmarks = _browserLibrary.ReadBookmarks();
        RefreshBookmarksBar();
        RefreshBookmarksDrawer();
        UpdateBrowserSurface();
        var note = added
            ? (isPriv ? $"Bookmarked “{title}” (saved to Bookmarks)" : $"Bookmarked “{title}”")
            : $"Removed bookmark “{title}”";
        BrowserStatus.Text = note;
        if (isPriv && added) ShowMakawToast("Bookmark saved to regular Bookmarks");
    }

    private void ToggleBookmarksBar()
    {
        EnsureAppSettingsLoaded();
        _bookmarksBarVisible = !_bookmarksBarVisible;
        _appSettings.ShowBookmarksBar = _bookmarksBarVisible;
        MakawSettingsStore.Save(_profilePath, _appSettings);
        RefreshBookmarksBar();
    }

    private void RefreshBookmarksBar()
    {
        if (!_unified) return;
        BrowserBookmarksBarItems.Children.Clear();
        var isPriv = ActiveTab?.IsPrivate == true;
        var visible = InBrowser && _bookmarksBarVisible && !isPriv && _browserBookmarks.Count > 0;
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

    private int ComputeBrowserShortcutColumns()
    {
        var w = BrowserOverlay?.ActualWidth > 0 ? BrowserOverlay.ActualWidth : 1280;
        return w >= 1320 ? 6 : w >= 1040 ? 5 : w >= 780 ? 4 : w >= 520 ? 3 : 2;
    }

    private int ComputeBrowserDiscoverColumns()
    {
        var w = BrowserOverlay?.ActualWidth > 0 ? BrowserOverlay.ActualWidth : 1280;
        return w >= 1320 ? 4 : w >= 940 ? 3 : w >= 620 ? 2 : 1;
    }

    private void OnBrowserOverlaySizeChanged(object sender, SizeChangedEventArgs args)
    {
        if (!_unified || _closing || !_initialized || ActiveTab?.IsPrivate == true) return;
        var sCols = ComputeBrowserShortcutColumns();
        var dCols = ComputeBrowserDiscoverColumns();
        if (sCols != _lastBrowserShortcutCols) RefreshBrowserNewTab();
        else if (dCols != _lastBrowserDiscoverCols) RenderNewsDiscoverCards();
    }

    private void RefreshBrowserNewTab()
    {
        if (!_unified) return;
        if (ActiveTab?.IsPrivate == true)
        {
            BrowserQuickLinksPanel.Children.Clear();
            BrowserQuickLinksPanel.ColumnDefinitions.Clear();
            BrowserQuickLinksPanel.RowDefinitions.Clear();
            BrowserRecentHistorySection.Visibility = Visibility.Collapsed;
            BrowserRecentHistoryGrid.Children.Clear();
            return;
        }
        EnsureAppSettingsLoaded();
        BrowserQuickLinksPanel.Children.Clear();
        BrowserQuickLinksPanel.ColumnDefinitions.Clear();
        BrowserQuickLinksPanel.RowDefinitions.Clear();

        if (_appSettings.ShowNewTabShortcuts)
        {
            EnsureBrowserShortcutsLoaded();
            MergeBookmarksIntoShortcuts();
            var shortcutColors = new[] { "#3B82F6", "#6366F1", "#0EA5E9", "#64748B", "#EF4444", "#F59E0B", "#10B981", "#EC4899" };
            var tiles = new List<Button>();
            var shown = 0;
            foreach (var (title, url) in _browserShortcuts)
            {
                if (shown >= 12) break;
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
                tiles.Add(CreateQuickLinkButton(string.IsNullOrWhiteSpace(title) ? host : title, host, url, badge, colorHex));
                shown++;
            }

            _lastBrowserShortcutCols = ComputeBrowserShortcutColumns();
            var cols = _lastBrowserShortcutCols;
            for (var c = 0; c < cols; c++)
                BrowserQuickLinksPanel.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var rows = Math.Max(1, (int)Math.Ceiling(tiles.Count / (double)cols));
            for (var r = 0; r < rows; r++)
                BrowserQuickLinksPanel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            for (var i = 0; i < tiles.Count; i++)
            {
                var tile = tiles[i];
                Grid.SetRow(tile, i / cols);
                Grid.SetColumn(tile, i % cols);
                BrowserQuickLinksPanel.Children.Add(tile);
            }
        }

        var recent = _appSettings.ShowNewTabRecentHistory ? _browserHistory.Take(4).ToArray() : [];
        BrowserRecentHistorySection.Visibility = recent.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        BrowserRecentHistoryGrid.Children.Clear();
        BrowserRecentHistoryGrid.ColumnDefinitions.Clear();
        BrowserRecentHistoryGrid.RowDefinitions.Clear();
        if (recent.Length > 0)
        {
            var rCols = (BrowserOverlay?.ActualWidth ?? 1280) >= 1100 ? Math.Min(4, recent.Length) : Math.Min(2, recent.Length);
            for (var c = 0; c < rCols; c++)
                BrowserRecentHistoryGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var rRows = Math.Max(1, (int)Math.Ceiling(recent.Length / (double)rCols));
            for (var r = 0; r < rRows; r++)
                BrowserRecentHistoryGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            for (var i = 0; i < recent.Length; i++)
            {
                var entry = recent[i];
                var card = CreateRecentHistoryTile(entry);
                Grid.SetRow(card, i / rCols);
                Grid.SetColumn(card, i % rCols);
                BrowserRecentHistoryGrid.Children.Add(card);
            }
        }

        BrowserDiscoverSection.Visibility = _appSettings.ShowNewTabDiscover ? Visibility.Visible : Visibility.Collapsed;
        if (_appSettings.ShowNewTabDiscover) KickoffNewsDiscoverRefresh();
    }

    private Border CreateRecentHistoryTile(BrowserHistoryItem entry)
    {
        var openBtn = new Button
        {
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Padding = new Thickness(10, 8, 10, 8),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
            CornerRadius = new CornerRadius(8),
        };
        var labels = new StackPanel { Spacing = 2 };
        labels.Children.Add(new TextBlock
        {
            Text = entry.Title,
            Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["BodyStrongTextBlockStyle"],
            TextTrimming = TextTrimming.CharacterEllipsis,
        });
        labels.Children.Add(new TextBlock
        {
            Text = $"{entry.Host} · {entry.VisitedLabel}",
            FontSize = 11,
            Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            TextTrimming = TextTrimming.CharacterEllipsis,
        });
        openBtn.Content = labels;
        openBtn.Click += (_, _) => OpenUrlInActiveTab(entry.Url);

        var removeBtn = new Button
        {
            Tag = entry.Id,
            Padding = new Thickness(6),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
            VerticalAlignment = VerticalAlignment.Center,
            Content = new FontIcon { Glyph = "\uE711", FontSize = 10 },
        };
        ToolTipService.SetToolTip(removeBtn, "Remove this recent page");
        AutomationProperties.SetName(removeBtn, "Remove recent page");
        removeBtn.Click += OnBrowserRecentRemoveClick;

        var layout = new Grid { ColumnSpacing = 4 };
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        layout.Children.Add(openBtn);
        layout.Children.Add(removeBtn);
        Grid.SetColumn(removeBtn, 1);

        var border = new Border
        {
            CornerRadius = new CornerRadius(8),
            Background = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"],
            BorderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"],
            BorderThickness = new Thickness(1),
            Child = layout,
        };
        ToolTipService.SetToolTip(border, $"{entry.Title}\n{entry.Url}");
        return border;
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
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
            MinHeight = 64,
            Padding = new Thickness(12, 10, 12, 10),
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
        if (BrowserFindCountText is not null) BrowserFindCountText.Text = "";
        _ = ActiveTab?.Engine?.ClearFindSelectionAsync();
        RefreshCommands();
    }

    private async Task RunBrowserFindAsync(bool backwards)
    {
        var query = BrowserFindInput.Text;
        if (ActiveTab?.Engine is { } engine && !string.IsNullOrEmpty(query))
        {
            var (current, total) = await engine.FindInPageAsync(query, backwards);
            if (BrowserFindCountText is not null)
                BrowserFindCountText.Text = total == 0 ? "0 / 0" : $"{current} / {total}";
        }
    }

    private void OnBrowserFindInputChanged(object sender, TextChangedEventArgs args)
    {
        if (string.IsNullOrEmpty(BrowserFindInput.Text))
        {
            if (BrowserFindCountText is not null) BrowserFindCountText.Text = "";
            _ = ActiveTab?.Engine?.ClearFindSelectionAsync();
        }
        RefreshCommands();
    }

    private Task ShowSiteInfoFlyoutAsync()
    {
        if (ActiveTab?.Engine is not { } eng)
        {
            ShowMakawToast("Compass · New Tab");
            return Task.CompletedTask;
        }
        var uri = eng.Address;
        var host = uri?.IdnHost ?? "New Tab";
        var https = uri is not null && string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase);
        var blocked = eng.BlockedCount + eng.BlockedPopupCount + eng.BlockedDialogsCount;
        var paused = uri is not null && BrowserContentShield.IsSitePaused(host);

        var stack = new StackPanel { Spacing = 8, MinWidth = 260, Padding = new Thickness(4) };
        stack.Children.Add(new TextBlock
        {
            Text = uri is null ? "Compass New Tab" : https ? $"Connection is secure ({host})" : $"Connection not encrypted ({host})",
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap,
        });
        stack.Children.Add(new TextBlock
        {
            Text = ActiveTab.IsPrivate
                ? $"Incognito isolated · Shield blocked {blocked} item(s)"
                : $"Content Shield blocked {blocked} item(s) on this page",
            FontSize = 12,
            Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        });

        Flyout? flyout = null;
        if (uri is not null)
        {
            var shieldSwitch = new ToggleSwitch
            {
                Header = $"Makaw Shield on {host}",
                IsOn = BrowserContentShield.Enabled && !paused,
            };
            AutomationProperties.SetAutomationId(shieldSwitch, "SiteInfoShieldSwitch");
            shieldSwitch.Toggled += (_, _) =>
            {
                ToggleCurrentSiteShieldPause();
                flyout?.Hide();
            };
            stack.Children.Add(shieldSwitch);

            var copyBtn = new Button { Content = "Copy Page Link", HorizontalAlignment = HorizontalAlignment.Stretch };
            copyBtn.Click += (_, _) =>
            {
                var pkg = new Windows.ApplicationModel.DataTransfer.DataPackage();
                pkg.SetText(uri.AbsoluteUri);
                Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(pkg);
                ShowMakawToast("Copied page URL");
                flyout?.Hide();
            };
            stack.Children.Add(copyBtn);
        }

        var settingsBtn = new Button { Content = "Browser & Shield Settings…", HorizontalAlignment = HorizontalAlignment.Stretch };
        AutomationProperties.SetAutomationId(settingsBtn, "SiteInfoBrowserSettingsBtn");
        settingsBtn.Click += (_, _) =>
        {
            flyout?.Hide();
            Execute("OpenBrowserSettings");
        };
        stack.Children.Add(settingsBtn);

        flyout = new Flyout { Content = stack };
        flyout.ShowAt(BrowserSiteInfoButton);
        return Task.CompletedTask;
    }

    private async Task ToggleBrowserReaderModeAsync()
    {
        if (ActiveTab?.Engine is not { } eng) return;
        var dark = Root.ActualTheme == ElementTheme.Dark;
        if (!await eng.EnterReaderModeAsync(dark))
            ShowMakawToast("Could not extract article text for Reader Mode on this page.");
    }

    private void TranslateCurrentBrowserPage()
    {
        if (ActiveTab?.Engine?.Address is not { } uri) return;
        var translated = $"https://translate.google.com/translate?sl=auto&tl=en&u={Uri.EscapeDataString(uri.AbsoluteUri)}";
        OpenUrlInActiveTab(translated);
    }

    private void ToggleMobileUserAgent()
    {
        EnsureAppSettingsLoaded();
        var nextMobile = !string.Equals(_appSettings.DesktopSiteMode, "Mobile", StringComparison.OrdinalIgnoreCase);
        _appSettings.DesktopSiteMode = nextMobile ? "Mobile" : "Desktop";
        MakawSettingsStore.Save(_profilePath, _appSettings);
        ActiveTab?.Engine?.SetMobileUserAgent(nextMobile);
        UpdateBrowserSurface();
        ShowMakawToast(nextMobile ? "Switched to Mobile site" : "Switched to Desktop site");
    }

    private async Task PrintOrExportPagePdfAsync()
    {
        if (ActiveTab?.Engine is not { } eng || _modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Print or Save Page as PDF",
            Content = "Open the system Print dialog, or export this web page directly as a PDF document.",
            PrimaryButtonText = "Save PDF…",
            SecondaryButtonText = "Print Dialog…",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        ContentDialogResult res;
        _modalDialogOpen = true;
        try { res = await dlg.ShowAsync(); }
        finally { _modalDialogOpen = false; }

        if (res == ContentDialogResult.Secondary)
        {
            eng.ShowPrintUi();
        }
        else if (res == ContentDialogResult.Primary)
        {
            var outPath = await DocumentPicker.PickSaveFileAsync(
                AppWindow.Id,
                $"page-{DateTime.Now:yyyyMMdd-HHmmss}.pdf",
                "PDF Document",
                ".pdf",
                _lifetime.Token);
            if (!string.IsNullOrEmpty(outPath) && await eng.PrintToPdfAsync(outPath))
                ShowMakawToast($"Saved PDF: {Path.GetFileName(outPath)}");
        }
    }

    private async Task CaptureBrowserScreenshotAsync()
    {
        if (ActiveTab?.Engine is not { } eng || _modalDialogOpen || _closing) return;
        var outPath = await DocumentPicker.PickSaveFileAsync(
            AppWindow.Id,
            $"screenshot-{DateTime.Now:yyyyMMdd-HHmmss}.png",
            "PNG Image",
            ".png",
            _lifetime.Token);
        if (!string.IsNullOrEmpty(outPath) && await eng.CaptureScreenshotAsync(outPath))
            ShowMakawToast($"Saved screenshot: {Path.GetFileName(outPath)}");
    }

    private async Task ShowClearBrowsingDataDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        var rangeCombo = new ComboBox
        {
            Header = "Time Range",
            ItemsSource = new[] { "Last hour", "Last 24 hours", "Last 7 days", "All time" },
            SelectedIndex = 3,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(rangeCombo, "ClearDataRangeCombo");

        var histChk = new CheckBox { Content = "Browsing history", IsChecked = true };
        var cookiesChk = new CheckBox { Content = "Cookies and site data", IsChecked = true };
        var cacheChk = new CheckBox { Content = "Cached images and files", IsChecked = true };
        var dlChk = new CheckBox { Content = "Download history (keeps saved files on disk)", IsChecked = false };

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Clear Browsing Data",
            Content = new StackPanel { Spacing = 8, MinWidth = 380, Children = { rangeCombo, histChk, cookiesChk, cacheChk, dlChk } },
            PrimaryButtonText = "Clear Data",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "ClearBrowsingDataDialog");

        ContentDialogResult res;
        _modalDialogOpen = true;
        try { res = await dlg.ShowAsync(); }
        finally { _modalDialogOpen = false; }
        if (res != ContentDialogResult.Primary) return;

        DateTimeOffset? since = rangeCombo.SelectedIndex switch
        {
            0 => DateTimeOffset.UtcNow.AddHours(-1),
            1 => DateTimeOffset.UtcNow.AddHours(-24),
            2 => DateTimeOffset.UtcNow.AddDays(-7),
            _ => null,
        };

        if (histChk.IsChecked == true && _browserLibrary is not null)
        {
            _browserLibraryMutated = true;
            _browserLibrary.ClearHistorySince(since);
            _browserHistory = _browserLibrary.ReadHistory();
            if (_browserDrawer == BrowserDrawerMode.History) RefreshHistoryDrawer();
            RefreshBrowserNewTab();
        }

        Microsoft.Web.WebView2.Core.CoreWebView2BrowsingDataKinds kinds = 0;
        if (histChk.IsChecked == true) kinds |= Microsoft.Web.WebView2.Core.CoreWebView2BrowsingDataKinds.BrowsingHistory;
        if (cookiesChk.IsChecked == true) kinds |= Microsoft.Web.WebView2.Core.CoreWebView2BrowsingDataKinds.Cookies | Microsoft.Web.WebView2.Core.CoreWebView2BrowsingDataKinds.AllDomStorage;
        if (cacheChk.IsChecked == true) kinds |= Microsoft.Web.WebView2.Core.CoreWebView2BrowsingDataKinds.DiskCache;
        if (kinds != 0)
        {
            var regularEng = _tabs.Select(t => t.Engine).FirstOrDefault(e => e is not null && !e.IsPrivate);
            if (regularEng is not null) await regularEng.ClearProfileDataAsync(kinds, since);
        }

        if (dlChk.IsChecked == true) ClearCompletedDownloadsHistory();
        ShowMakawToast("Selected browsing data cleared");
    }

    private async Task ExportBookmarksHtmlAsync()
    {
        if (_browserBookmarks.Count == 0 || _modalDialogOpen || _closing) return;
        var path = await DocumentPicker.PickSaveFileAsync(
            AppWindow.Id,
            $"makaw-bookmarks-{DateTime.Now:yyyyMMdd}.html",
            "Netscape Bookmarks HTML",
            ".html",
            _lifetime.Token);
        if (string.IsNullOrEmpty(path)) return;
        var html = BrowserLibraryStore.ExportBookmarksHtml(_browserBookmarks);
        await File.WriteAllTextAsync(path, html, System.Text.Encoding.UTF8, _lifetime.Token);
        ShowMakawToast($"Exported {_browserBookmarks.Count} bookmarks");
    }

    private async Task ImportBookmarksHtmlFromLibraryAsync()
    {
        if (_browserLibrary is null || _modalDialogOpen || _closing) return;
        var path = await DocumentPicker.PickFileByExtensionsAsync(
            AppWindow.Id, Microsoft.Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary, [".html", ".htm"], _lifetime.Token);
        if (string.IsNullOrEmpty(path)) return;
        var html = await File.ReadAllTextAsync(path, _lifetime.Token);
        var items = PasswordVaultService.ImportNetscapeBookmarksHtml(html);
        var added = 0;
        foreach (var (url, title) in items)
        {
            if (!_browserLibrary.IsBookmarked(url))
            {
                _browserLibrary.ToggleBookmark(url, title);
                added++;
            }
        }
        _browserBookmarks = _browserLibrary.ReadBookmarks();
        RefreshBookmarksBar();
        RefreshBookmarksDrawer();
        ShowMakawToast($"Imported {added} bookmarks");
    }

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
