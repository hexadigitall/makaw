using System.Text;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

namespace Makaw.Desktop;

/// <summary>
/// Compass New Tab Discover (WD-PARITY-NEWSDISCOVER): offline-cached
/// RSS/Atom news feed with cache-first rendering, background ETag
/// revalidation, category buckets + tap personalization, and editable
/// Speed Dial shortcuts — mirroring Android `browser_new_tab_view.dart` +
/// `discover_news_feed_widget.dart` + `news_feed_service.dart`.
/// </summary>
public sealed partial class MainWindow
{
    private NewsFeedService? _newsFeedService;
    private string _newsDiscoverBucket = "all";
    private bool _newsDiscoverRefreshInFlight;
    private bool _browserShortcutsLoaded;
    private readonly List<(string Title, string Url)> _browserShortcuts = [];

    private static readonly (string Id, string Suffix, string Label)[] NewsDiscoverBuckets =
    [
        ("all", "All", "All"),
        ("tech", "Tech", "Tech & AI"),
        ("business", "Business", "Business"),
        ("science", "Science", "Science"),
        ("world", "World", "World"),
    ];

    private Control[] RegisterNewsDiscoverCommands()
    {
        if (!_browserPreview) return [];

        foreach (var (id, suffix, _) in NewsDiscoverBuckets)
        {
            var capturedId = id;
            Add($"BrowserDiscoverBucket_{suffix}", () => SelectNewsDiscoverBucket(capturedId), () => _unified && !_closing);
        }
        Add("BrowserDiscoverRefresh", () => _ = RefreshNewsDiscoverAsync(force: true), () => _unified && !_closing);
        Add("BrowserEditShortcuts", () => _ = ShowEditBrowserShortcutsDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen);

        return
        [
            BrowserDiscoverBucketAllBtn, BrowserDiscoverBucketTechBtn, BrowserDiscoverBucketBusinessBtn,
            BrowserDiscoverBucketScienceBtn, BrowserDiscoverBucketWorldBtn,
            BrowserDiscoverRefreshBtn, BrowserEditShortcutsBtn,
        ];
    }

    private NewsFeedService EnsureNewsFeedService()
    {
        if (_newsFeedService is not null) return _newsFeedService;
        var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        http.DefaultRequestHeaders.UserAgent.ParseAdd("MakawBrowser/1.0");
        var service = new NewsFeedService(_profilePath, http);
        service.LoadCache();
        _newsFeedService = service;
        return service;
    }

    private ToggleButton[] NewsDiscoverBucketButtons() =>
    [
        BrowserDiscoverBucketAllBtn, BrowserDiscoverBucketTechBtn, BrowserDiscoverBucketBusinessBtn,
        BrowserDiscoverBucketScienceBtn, BrowserDiscoverBucketWorldBtn,
    ];

    private void SyncNewsDiscoverBucketChecks()
    {
        var buttons = NewsDiscoverBucketButtons();
        for (var i = 0; i < buttons.Length && i < NewsDiscoverBuckets.Length; i++)
            buttons[i].IsChecked = string.Equals(_newsDiscoverBucket, NewsDiscoverBuckets[i].Id, StringComparison.OrdinalIgnoreCase);
    }

    private void SelectNewsDiscoverBucket(string bucket)
    {
        _newsDiscoverBucket = bucket;
        SyncNewsDiscoverBucketChecks();
        RenderNewsDiscoverCards();
        KickoffNewsDiscoverRefresh();
    }

    /// <summary>Cache-first render, then background revalidation when the
    /// cache is stale (Android widget _staleAfter = 1 h).</summary>
    private void KickoffNewsDiscoverRefresh()
    {
        if (!_unified || _closing || ActiveTab?.IsPrivate == true) return;
        EnsureNewsFeedService();
        RenderNewsDiscoverCards();
        if (_newsDiscoverRefreshInFlight) return;
        if (!_newsFeedService!.IsStale()) return;
        _ = RefreshNewsDiscoverAsync(force: false);
    }

    private async Task RefreshNewsDiscoverAsync(bool force)
    {
        if (_closing || _newsDiscoverRefreshInFlight) return;
        var service = EnsureNewsFeedService();
        _newsDiscoverRefreshInFlight = true;
        if (BrowserDiscoverStatusText is not null)
            BrowserDiscoverStatusText.Text = "Updating Discover stories…";
        try
        {
            await service.RefreshAllAsync(_lifetime.Token, force, onProgress: () =>
            {
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (!_closing) RenderNewsDiscoverCards();
                });
            });
        }
        catch (OperationCanceledException) { }
        catch { }
        finally
        {
            _newsDiscoverRefreshInFlight = false;
        }
        if (_closing) return;
        DispatcherQueue.TryEnqueue(() =>
        {
            if (!_closing) RenderNewsDiscoverCards();
        });
    }

    private void RenderNewsDiscoverCards()
    {
        if (BrowserDiscoverCardsPanel is null) return;
        var service = EnsureNewsFeedService();
        _lastBrowserDiscoverCols = ComputeBrowserDiscoverColumns();
        var cols = _lastBrowserDiscoverCols;

        BrowserDiscoverCardsPanel.Children.Clear();
        BrowserDiscoverCardsPanel.ColumnDefinitions.Clear();
        BrowserDiscoverCardsPanel.RowDefinitions.Clear();
        for (var c = 0; c < cols; c++)
            BrowserDiscoverCardsPanel.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var cards = service.GetCardsForBucket(_newsDiscoverBucket, 24);
        if (cards.Count == 0)
        {
            BrowserDiscoverStatusText.Text = "No articles yet. Refresh to pull the latest stories.";
            BrowserDiscoverCardsPanel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var empty = new TextBlock
            {
                Text = "Discover stories will appear here once feeds sync.",
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            Grid.SetColumnSpan(empty, cols);
            BrowserDiscoverCardsPanel.Children.Add(empty);
            return;
        }
        var newest = service.NewestCachedTime();
        BrowserDiscoverStatusText.Text = newest is { } t
            ? $"{cards.Count} stories · updated {NewsFeedService.FormatTimeAgo(t)}"
            : $"{cards.Count} stories";

        var row = 0;
        var col = 0;
        for (var i = 0; i < cards.Count; i++)
        {
            var card = cards[i];
            var isLead = i == 0 && !string.IsNullOrWhiteSpace(card.ImageUrl) && cols >= 3;
            var span = isLead ? 2 : 1;
            if (col + span > cols)
            {
                row++;
                col = 0;
            }
            while (BrowserDiscoverCardsPanel.RowDefinitions.Count <= row)
                BrowserDiscoverCardsPanel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            var cardButton = isLead ? CreateNewsHeroCard(card) : CreateNewsGridCard(card);
            var captured = card;
            cardButton.Click += (_, _) =>
            {
                if (ActiveTab?.IsPrivate != true) service.RecordTap(captured.Category);
                OpenUrlInActiveTab(captured.Url);
            };
            Grid.SetRow(cardButton, row);
            Grid.SetColumn(cardButton, col);
            if (span > 1) Grid.SetColumnSpan(cardButton, span);
            BrowserDiscoverCardsPanel.Children.Add(cardButton);

            col += span;
            if (col >= cols)
            {
                row++;
                col = 0;
            }
        }
    }

    private Button CreateNewsHeroCard(NewsFeedItem card)
    {
        var panel = new StackPanel { Spacing = 8 };
        try
        {
            var image = new Image
            {
                Stretch = Stretch.UniformToFill,
                Height = 190,
                Source = new BitmapImage(new Uri(card.ImageUrl!)) { DecodePixelWidth = 900 },
            };
            AutomationProperties.SetAutomationId(image, $"BrowserDiscoverHeroImage_{card.Id}");
            panel.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(8),
                Child = image,
            });
        }
        catch { }
        panel.Children.Add(new TextBlock
        {
            Text = card.Title,
            FontSize = 16,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap,
            MaxLines = 2,
            TextTrimming = TextTrimming.CharacterEllipsis,
        });
        panel.Children.Add(new TextBlock
        {
            Text = $"{card.Source} · {NewsFeedService.FormatTimeAgo(card.SortTime)}",
            FontSize = 11.5,
            Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        });
        if (!string.IsNullOrWhiteSpace(card.Summary))
        {
            panel.Children.Add(new TextBlock
            {
                Text = card.Summary,
                FontSize = 12.5,
                TextWrapping = TextWrapping.Wrap,
                MaxLines = 3,
                TextTrimming = TextTrimming.CharacterEllipsis,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            });
        }
        var btn = new Button
        {
            Content = panel,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Top,
            Padding = new Thickness(14),
            CornerRadius = new CornerRadius(10),
        };
        ToolTipService.SetToolTip(btn, card.Url);
        AutomationProperties.SetAutomationId(btn, $"BrowserDiscoverCard_{card.Id}");
        AutomationProperties.SetName(btn, card.Title);
        return btn;
    }

    private Button CreateNewsGridCard(NewsFeedItem card)
    {
        var panel = new StackPanel { Spacing = 8 };
        if (!string.IsNullOrWhiteSpace(card.ImageUrl))
        {
            try
            {
                var image = new Image
                {
                    Height = 128,
                    Stretch = Stretch.UniformToFill,
                    Source = new BitmapImage(new Uri(card.ImageUrl)) { DecodePixelWidth = 480 },
                };
                panel.Children.Add(new Border
                {
                    CornerRadius = new CornerRadius(8),
                    Child = image,
                });
            }
            catch { }
        }
        panel.Children.Add(new TextBlock
        {
            Text = card.Title,
            FontSize = 13.5,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap,
            MaxLines = 3,
            TextTrimming = TextTrimming.CharacterEllipsis,
        });
        if (string.IsNullOrWhiteSpace(card.ImageUrl) && !string.IsNullOrWhiteSpace(card.Summary))
        {
            panel.Children.Add(new TextBlock
            {
                Text = card.Summary,
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                MaxLines = 3,
                TextTrimming = TextTrimming.CharacterEllipsis,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            });
        }
        panel.Children.Add(new TextBlock
        {
            Text = $"{card.Source} · {NewsFeedService.FormatTimeAgo(card.SortTime)}",
            FontSize = 11,
            Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        });

        var btn = new Button
        {
            Content = panel,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Top,
            Padding = new Thickness(12),
            CornerRadius = new CornerRadius(10),
        };
        ToolTipService.SetToolTip(btn, card.Url);
        AutomationProperties.SetAutomationId(btn, $"BrowserDiscoverCard_{card.Id}");
        AutomationProperties.SetName(btn, card.Title);
        return btn;
    }

    // ---------- Editable Speed Dial shortcuts (Android _showEditShortcutsDialog parity) ----------

    private string BrowserShortcutsPath => Path.Combine(_profilePath, "browser-shortcuts.json");

    private string RemovedShortcutsPath => Path.Combine(_profilePath, "browser-shortcuts-removed.json");
    private readonly HashSet<string> _removedShortcutUrls = new(StringComparer.OrdinalIgnoreCase);

    private void EnsureBrowserShortcutsLoaded()
    {
        if (_browserShortcutsLoaded) return;
        _browserShortcutsLoaded = true;
        try
        {
            if (!string.IsNullOrWhiteSpace(_profilePath) && File.Exists(RemovedShortcutsPath))
            {
                var rem = JsonSerializer.Deserialize<List<string>>(File.ReadAllText(RemovedShortcutsPath, Encoding.UTF8));
                if (rem is not null)
                {
                    foreach (var r in rem) if (!string.IsNullOrWhiteSpace(r)) _removedShortcutUrls.Add(r.Trim());
                }
            }
        }
        catch { }
        try
        {
            var path = BrowserShortcutsPath;
            if (!string.IsNullOrWhiteSpace(_profilePath) && File.Exists(path))
            {
                var parsed = JsonSerializer.Deserialize<List<string[]>>(File.ReadAllText(path, Encoding.UTF8));
                if (parsed is not null)
                {
                    foreach (var entry in parsed)
                    {
                        if (entry is { Length: >= 2 } && !string.IsNullOrWhiteSpace(entry[1]))
                            _browserShortcuts.Add((entry[0] ?? "", entry[1]));
                    }
                }
            }
        }
        catch { }
        if (_browserShortcuts.Count == 0 && _removedShortcutUrls.Count == 0)
        {
            foreach (var (title, url, _, _) in DefaultQuickLinks)
                _browserShortcuts.Add((title, url));
        }
        MergeBookmarksIntoShortcuts();
    }

    private void MergeBookmarksIntoShortcuts()
    {
        var seen = new HashSet<string>(_browserShortcuts.Select(s => s.Url), StringComparer.OrdinalIgnoreCase);
        var changed = false;
        foreach (var b in _browserBookmarks)
        {
            if (string.IsNullOrWhiteSpace(b.Url) || _removedShortcutUrls.Contains(b.Url) || !seen.Add(b.Url)) continue;
            _browserShortcuts.Add((string.IsNullOrWhiteSpace(b.Title) ? b.Host : b.Title, b.Url));
            changed = true;
        }
        if (changed) SaveBrowserShortcuts();
    }

    private void SaveRemovedShortcuts()
    {
        try
        {
            var path = RemovedShortcutsPath;
            if (string.IsNullOrWhiteSpace(_profilePath) || FileExclusionFilter.ShouldExclude(path)) return;
            Directory.CreateDirectory(_profilePath);
            var tmp = path + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(_removedShortcutUrls.OrderBy(u => u).ToList()), new UTF8Encoding(false));
            File.Move(tmp, path, overwrite: true);
        }
        catch { }
    }

    private void SaveBrowserShortcuts()
    {
        try
        {
            var path = BrowserShortcutsPath;
            if (string.IsNullOrWhiteSpace(_profilePath) || FileExclusionFilter.ShouldExclude(path)) return;
            Directory.CreateDirectory(_profilePath);
            var tmp = path + ".tmp";
            var payload = JsonSerializer.Serialize(_browserShortcuts.Select(s => new[] { s.Title, s.Url }).ToList());
            File.WriteAllText(tmp, payload, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            File.Move(tmp, path, overwrite: true);
        }
        catch { }
    }

    private async Task ShowEditBrowserShortcutsDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        EnsureBrowserShortcutsLoaded();
        var editing = new List<(string Title, string Url)>(_browserShortcuts);

        var listPanel = new StackPanel { Spacing = 6, MinWidth = 460 };
        var titleBox = new TextBox { PlaceholderText = "Title (optional)", Header = "Title" };
        AutomationProperties.SetAutomationId(titleBox, "BrowserShortcutAddTitleInput");
        var urlBox = new TextBox { PlaceholderText = "https://example.com/", Header = "URL" };
        AutomationProperties.SetAutomationId(urlBox, "BrowserShortcutAddUrlInput");
        var addButton = new Button
        {
            HorizontalAlignment = HorizontalAlignment.Left,
            Content = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 6,
                Children =
                {
                    new FontIcon { Glyph = "\uE710", FontSize = 12 },
                    new TextBlock { Text = "Add Shortcut" },
                },
            },
        };
        AutomationProperties.SetName(addButton, "Add Shortcut");
        AutomationProperties.SetAutomationId(addButton, "BrowserShortcutAddBtn");

        void RebuildList()
        {
            listPanel.Children.Clear();
            if (editing.Count == 0)
            {
                listPanel.Children.Add(new TextBlock
                {
                    Text = "No shortcuts. Add one below.",
                    FontSize = 12,
                    Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
                });
                return;
            }
            foreach (var entry in editing)
            {
                var captured = entry;
                var row = new Grid { ColumnSpacing = 8 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var label = new StackPanel { Spacing = 0 };
                label.Children.Add(new TextBlock { Text = captured.Title, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis });
                label.Children.Add(new TextBlock
                {
                    Text = captured.Url,
                    FontSize = 11,
                    Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
                    TextTrimming = TextTrimming.CharacterEllipsis,
                });
                row.Children.Add(label);
                var remove = new Button { Content = "Remove", Padding = new Thickness(8, 4, 8, 4), FontSize = 11.5 };
                remove.Click += (_, _) =>
                {
                    editing.Remove(captured);
                    RebuildList();
                };
                Grid.SetColumn(remove, 1);
                row.Children.Add(remove);
                listPanel.Children.Add(row);
            }
        }

        addButton.Click += (_, _) =>
        {
            var url = urlBox.Text.Trim();
            if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme is not ("http" or "https"))
            {
                ShowMakawToast("Enter a valid http(s) URL for the shortcut.");
                return;
            }
            var title = titleBox.Text.Trim();
            if (string.IsNullOrWhiteSpace(title)) title = uri.IdnHost;
            if (editing.Any(s => string.Equals(s.Url, uri.AbsoluteUri, StringComparison.OrdinalIgnoreCase)))
            {
                ShowMakawToast("That URL is already a shortcut.");
                return;
            }
            editing.Add((title, uri.AbsoluteUri));
            _removedShortcutUrls.Remove(uri.AbsoluteUri);
            titleBox.Text = "";
            urlBox.Text = "";
            RebuildList();
        };

        RebuildList();

        var panel = new StackPanel { Spacing = 10, MinWidth = 460 };
        panel.Children.Add(new ScrollViewer { MaxHeight = 320, Content = listPanel });
        panel.Children.Add(titleBox);
        panel.Children.Add(urlBox);
        panel.Children.Add(addButton);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Edit Shortcuts",
            Content = new ScrollViewer { MaxHeight = 520, Content = panel },
            PrimaryButtonText = "Save",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "BrowserShortcutsDialog");

        ContentDialogResult res;
        _modalDialogOpen = true;
        try { res = await dlg.ShowAsync(); }
        finally { _modalDialogOpen = false; }

        if (res != ContentDialogResult.Primary) return;
        var editedSet = new HashSet<string>(editing.Select(e => e.Url), StringComparer.OrdinalIgnoreCase);
        foreach (var old in _browserShortcuts)
        {
            if (!editedSet.Contains(old.Url)) _removedShortcutUrls.Add(old.Url);
        }
        _browserShortcuts.Clear();
        _browserShortcuts.AddRange(editing);
        SaveBrowserShortcuts();
        SaveRemovedShortcuts();
        RefreshBrowserNewTab();
    }

    private void OnBrowserRecentRemoveClick(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: long id }) return;
        if (!_unified || _browserLibrary is null) return;
        try { _browserLibrary.DeleteHistoryItem(id); } catch { return; }
        _browserLibraryMutated = true;
        _browserHistory = _browserLibrary.ReadHistory();
        if (_browserDrawer == BrowserDrawerMode.History) RefreshHistoryDrawer();
        RefreshBrowserNewTab();
    }
}
