using Makaw.Desktop.Application;
using Makaw.Desktop.Data;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.Web.WebView2.Core;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private readonly bool _browserPreview;
    private readonly string _shellTitle;
    private readonly string _browserDataPath;
    private readonly List<BrowserTab> _tabs = [];
    private readonly Stack<string> _closedBrowserTabs = new();
    private readonly BrowserSessionStore? _browserSessions;
    private BrowserSessionRead _browserRestore;
    private bool _browserSessionDirty;
    private Task<CoreWebView2Environment>? _webEnvironment;
    private int _tabSequence;
    private bool _changingTabs;
    private string _projectedAddressText = "";
    private bool _addressEdited;
    private BrowserTab? ActiveTab => BrowserTabStrip.SelectedItem is TabViewItem item
        ? _tabs.Find(tab => tab.Item == item) : null;
    private bool InBrowser => _browserPreview && !_closing && _panel == ShellPanel.Browser;
    private IReadOnlyList<OmniboxSuggestion> _browserSuggestions = [];

    private sealed class BrowserTab(TabViewItem item, TextBlock header, bool isPrivate = false)
    {
        internal TabViewItem Item { get; } = item;
        internal TextBlock Header { get; } = header;
        internal bool IsPrivate { get; } = isPrivate;
        internal bool IsPinned { get; set; }
        internal BrowserTabEngine? Engine { get; set; }
        internal string? InputError { get; set; }
        internal string? CommittedDestination { get; set; }
        internal Uri? PendingRestore { get; set; }
    }

    private Control[] RegisterBrowserCommands()
    {
        if (!_browserPreview) return [];
        BrowserNavigation.Visibility = Visibility.Visible;
        Add("Browser", ShowBrowser, () => _initialized && !_closing, VirtualKey.Number4);
        Add("BrowserNew", OpenBrowserTab, () => _initialized && !_closing && _tabs.Count < BrowserSession.TabLimit, VirtualKey.T);
        Add("BrowserNewPrivate", () => _ = OpenPrivateBrowserTabAsync(), () => _unified && _initialized && !_closing && _tabs.Count < BrowserSession.TabLimit);
        Add("BrowserCloseAllPrivate", () => _ = CloseAllPrivateTabsAsync(), () => _unified && InBrowser && _tabs.Any(t => t.IsPrivate));
        Add("BrowserReopenClosed", ReopenClosedBrowserTab, () => _unified && InBrowser && _closedBrowserTabs.Count > 0 && _tabs.Count < BrowserSession.TabLimit);
        Add("BrowserShieldSiteToggle", ToggleCurrentSiteShieldPause, () => _unified && InBrowser && ActiveTab?.Engine?.Address is not null);
        Add("BrowserClose", () => CloseBrowserTab(ActiveTab), () => InBrowser && ActiveTab is not null && !ActiveTab.IsPinned);
        Add("BrowserFocus", FocusAddress, () => InBrowser, VirtualKey.L);
        Add("BrowserGo", SubmitBrowserAddress, () => InBrowser && ActiveTab is { } tab &&
            tab.Engine?.State != BrowserLoadState.Starting && !string.IsNullOrWhiteSpace(BrowserAddressBox.Text));
        Add("BrowserBack", () => StepBrowser(false), () => InBrowser && ActiveTab?.Engine is { NeedsController: false, CanGoBack: true },
            VirtualKey.Left, VirtualKeyModifiers.Menu);
        Add("BrowserForward", () => StepBrowser(true), () => InBrowser && ActiveTab?.Engine is { NeedsController: false, CanGoForward: true },
            VirtualKey.Right, VirtualKeyModifiers.Menu);
        Add("BrowserReload", ReloadOrStopBrowser, () => InBrowser && ActiveTab?.Engine is { } engine &&
            (engine.IsLoading || (engine.Address is not null && engine.State is BrowserLoadState.Ready or BrowserLoadState.Failed)), VirtualKey.R);
        Add("BrowserZoomIn", () => AdjustBrowserZoom(0.15), () => InBrowser && ActiveTab?.Engine is not null, VirtualKey.Add);
        Add("BrowserZoomOut", () => AdjustBrowserZoom(-0.15), () => InBrowser && ActiveTab?.Engine is not null, VirtualKey.Subtract);
        Add("BrowserZoomReset", () => AdjustBrowserZoom(0, reset: true), () => InBrowser && ActiveTab?.Engine is not null, VirtualKey.Number0);
        Add("BrowserPopupAllowOnce", () =>
        {
            if (ActiveTab?.Engine is { LastBlockedPopupUri: { } uri } eng) eng.AllowBlockedPopup(uri);
        }, () => InBrowser && ActiveTab?.Engine?.LastBlockedPopupUri is not null);
        Add("BrowserPopupDismiss", () => ActiveTab?.Engine?.DismissBlockedPopup(),
            () => InBrowser && ActiveTab?.Engine?.LastBlockedPopupUri is not null);
        return [BrowserNavigation, BrowserBack, BrowserForward, BrowserReload,
            BrowserGo, BrowserZoomButton, BrowserPopupAllowButton,
            BrowserPopupDismissButton, BrowserNewPrivateMenu, BrowserCloseAllPrivateMenu, BrowserPrivateCloseAllBtn,
            BrowserReopenClosedMenu, BrowserShieldSiteMenu,
            .. RegisterBrowserDownloadsCommands()];
    }

    private void ShowBrowser()
    {
        ShowPanel(ShellPanel.Browser);
        if (_tabs.Count == 0) RestoreBrowserTabs();
        FocusAddress();
    }

    private void OpenBrowserTab()
    {
        if (!InBrowser) ShowPanel(ShellPanel.Browser);
        CreateBrowserTab(isPrivate: false);
        FocusAddress();
    }

    private async Task OpenPrivateBrowserTabAsync()
    {
        EnsureAppSettingsLoaded();
        if (_unified && _appSettings.RequirePinForIncognito && PrivacyGateService.IsConfigured(_profilePath))
        {
            var unlocked = await EnsurePrivacyGateUnlockedAsync("open a Private tab");
            if (!unlocked) return;
        }
        if (!InBrowser) ShowPanel(ShellPanel.Browser);
        CreateBrowserTab(isPrivate: true);
        if (BrowserPrivateSearchBox is not null && BrowserPrivateOverlay?.Visibility == Visibility.Visible)
            BrowserPrivateSearchBox.Focus(FocusState.Programmatic);
        else
            FocusAddress();
    }

    private void OnBrowserPrivateSearchKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key != VirtualKey.Enter) return;
        var text = BrowserPrivateSearchBox.Text.Trim();
        if (text.Length == 0) return;
        BrowserPrivateSearchBox.Text = string.Empty;
        OpenUrlInActiveTab(text);
        args.Handled = true;
    }

    private Task CloseAllPrivateTabsAsync()
    {
        var privTabs = _tabs.Where(t => t.IsPrivate).ToArray();
        if (privTabs.Length == 0) return Task.CompletedTask;
        var lastEngine = privTabs.Select(t => t.Engine).LastOrDefault(e => e is not null);
        _changingTabs = true;
        foreach (var t in privTabs)
        {
            _tabs.Remove(t);
            BrowserTabStrip.TabItems.Remove(t.Item);
            if (t.Engine is { } eng && ReferenceEquals(eng, lastEngine))
            {
                t.Engine = null;
                BrowserViewport.Children.Remove(eng.View);
            }
            else
            {
                ReleaseBrowserEngine(t);
            }
        }
        if (_tabs.Count == 0)
        {
            BrowserTabStrip.SelectedItem = AddBrowserTab(null, isPrivate: false).Item;
        }
        else if (ActiveTab is null)
        {
            BrowserTabStrip.SelectedItem = _tabs[^1].Item;
        }
        _changingTabs = false;
        ShowSelectedBrowserTab();
        ShowMakawToast("Incognito tabs closed and session data cleared");
        if (lastEngine is not null)
        {
            _ = ClearAndDisposePrivateEngineAsync(lastEngine);
        }
        return Task.CompletedTask;
    }

    private void ReopenClosedBrowserTab()
    {
        while (_closedBrowserTabs.Count > 0)
        {
            var url = _closedBrowserTabs.Pop();
            if (Uri.TryCreate(url, UriKind.Absolute, out var uri) && BrowserAddress.Allows(uri))
            {
                OpenUrlInNewTab(uri);
                return;
            }
        }
    }

    private void ToggleCurrentSiteShieldPause()
    {
        if (ActiveTab?.Engine?.Address is not { } uri) return;
        EnsureAppSettingsLoaded();
        var paused = BrowserContentShield.ToggleSitePause(uri.IdnHost);
        _appSettings.ShieldPausedHosts = [.. BrowserContentShield.GetPausedHosts()];
        MakawSettingsStore.Save(_profilePath, _appSettings);
        foreach (var tab in _tabs) tab.Engine?.SyncShieldSetting();
        UpdateBrowserSurface();
        BrowserStatus.Text = paused
            ? $"Shield paused on {uri.IdnHost}. Reloading page…"
            : $"Shield resumed on {uri.IdnHost}. Reloading page…";
        ActiveTab.Engine.Reload();
    }

    private void OpenUrlInActiveTab(string url)
    {
        if (BrowserAddress.Parse(url, out var address) != AddressError.None || address is null) return;
        if (!InBrowser) ShowPanel(ShellPanel.Browser);
        if (_tabs.Count == 0) CreateBrowserTab();
        if (ActiveTab is not { } tab) return;
        tab.InputError = null;
        _addressEdited = false;
        HideBrowserDownloads();
        _ = OpenInBrowserTabAsync(tab, address);
    }

    private void OpenUrlInNewTab(Uri target, bool isPrivate = false)
    {
        if (_closing || _tabs.Count >= BrowserSession.TabLimit) return;
        if (!InBrowser) ShowPanel(ShellPanel.Browser);
        _changingTabs = true;
        var tab = AddBrowserTab(null, isPrivate);
        BrowserTabStrip.SelectedItem = tab.Item;
        _changingTabs = false;
        if (!isPrivate) _browserSessionDirty = true;
        _addressEdited = false;
        _ = OpenInBrowserTabAsync(tab, target);
        UpdateBrowserSurface();
    }

    private BrowserTab AddBrowserTab(string? destination, bool isPrivate = false)
    {
        var pending = destination is null ? null : new Uri(destination, UriKind.Absolute);
        var defaultTitle = isPrivate ? "Private · New Tab" : (pending?.IdnHost ?? "New Tab");
        var header = new TextBlock { Text = defaultTitle, MaxWidth = 148, TextTrimming = TextTrimming.CharacterEllipsis };
        var item = new TabViewItem { Header = header, IsClosable = true };
        AutomationProperties.SetAutomationId(item, $"BrowserTab{++_tabSequence}");
        AutomationProperties.SetName(item, header.Text);
        ToolTipService.SetToolTip(item, isPrivate ? "Private Tab (not persisted)" : (destination ?? "New Tab"));
        var tab = new BrowserTab(item, header, isPrivate) { PendingRestore = pending, CommittedDestination = isPrivate ? null : destination };
        item.ContextFlyout = CreateBrowserTabContextFlyout(tab);
        _tabs.Add(tab);
        BrowserTabStrip.TabItems.Add(item);
        return tab;
    }

    private MenuFlyout CreateBrowserTabContextFlyout(BrowserTab tab)
    {
        var flyout = new MenuFlyout();
        var duplicate = new MenuFlyoutItem { Text = "Duplicate Tab" };
        duplicate.Click += (_, _) =>
        {
            if (tab.Engine?.Address is { } uri) OpenUrlInNewTab(uri, tab.IsPrivate);
            else if (tab.PendingRestore is { } pending) OpenUrlInNewTab(pending, tab.IsPrivate);
            else CreateBrowserTab(tab.IsPrivate);
        };
        var pin = new MenuFlyoutItem { Text = "Pin Tab" };
        pin.Click += (_, _) =>
        {
            tab.IsPinned = !tab.IsPinned;
            tab.Item.IsClosable = !tab.IsPinned;
            pin.Text = tab.IsPinned ? "Unpin Tab" : "Pin Tab";
            UpdateBrowserTabHeader(tab);
            ReorderPinnedTabs();
        };
        var closeOthers = new MenuFlyoutItem { Text = "Close Other Tabs" };
        closeOthers.Click += (_, _) =>
        {
            foreach (var other in _tabs.Where(t => t != tab && !t.IsPinned).ToArray())
            {
                CloseBrowserTab(other);
            }
        };
        var closeRight = new MenuFlyoutItem { Text = "Close Tabs to the Right" };
        closeRight.Click += (_, _) =>
        {
            var idx = _tabs.IndexOf(tab);
            if (idx < 0) return;
            foreach (var right in _tabs.Skip(idx + 1).Where(t => !t.IsPinned).ToArray())
            {
                CloseBrowserTab(right);
            }
        };
        var close = new MenuFlyoutItem { Text = "Close Tab" };
        close.Click += (_, _) => CloseBrowserTab(tab);
        flyout.Opening += (_, _) =>
        {
            pin.Text = tab.IsPinned ? "Unpin Tab" : "Pin Tab";
            close.IsEnabled = !tab.IsPinned;
            closeOthers.IsEnabled = _tabs.Any(t => t != tab && !t.IsPinned);
            var idx = _tabs.IndexOf(tab);
            closeRight.IsEnabled = idx >= 0 && _tabs.Skip(idx + 1).Any(t => !t.IsPinned);
        };
        flyout.Items.Add(duplicate);
        flyout.Items.Add(pin);
        flyout.Items.Add(new MenuFlyoutSeparator());
        flyout.Items.Add(closeOthers);
        flyout.Items.Add(closeRight);
        flyout.Items.Add(close);
        return flyout;
    }

    private void OnBrowserTabItemsChanged(TabView sender, Windows.Foundation.Collections.IVectorChangedEventArgs args)
    {
        if (_changingTabs || _tabs.Count == 0 || sender.TabItems.Count != _tabs.Count) return;
        var reordered = new List<BrowserTab>(_tabs.Count);
        foreach (var raw in sender.TabItems)
        {
            if (raw is TabViewItem tvi && _tabs.Find(t => t.Item == tvi) is { } match)
                reordered.Add(match);
        }
        if (reordered.Count == _tabs.Count)
        {
            _tabs.Clear();
            _tabs.AddRange(reordered);
            _browserSessionDirty = true;
        }
    }

    private void UpdateBrowserTabHeader(BrowserTab tab)
    {
        var rawTitle = tab.Engine is { } eng && (eng.State == BrowserLoadState.Ready || eng.Title != "New Tab")
            ? eng.Title
            : tab.PendingRestore?.IdnHost ?? "New Tab";
        var prefix = (tab.IsPinned ? "Pinned · " : "") + (tab.IsPrivate ? "Private · " : "");
        tab.Header.Text = prefix + rawTitle;
        AutomationProperties.SetName(tab.Item, tab.Header.Text);
    }

    private void ReorderPinnedTabs()
    {
        var selected = ActiveTab;
        var ordered = _tabs.Where(t => t.IsPinned).Concat(_tabs.Where(t => !t.IsPinned)).ToList();
        _changingTabs = true;
        _tabs.Clear();
        _tabs.AddRange(ordered);
        BrowserTabStrip.TabItems.Clear();
        foreach (var entry in ordered) BrowserTabStrip.TabItems.Add(entry.Item);
        if (selected is not null) BrowserTabStrip.SelectedItem = selected.Item;
        _changingTabs = false;
        _browserSessionDirty = true;
    }

    private static bool IsLoopbackUrl(string? url) =>
        Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.IsLoopback;

    private void RestoreBrowserTabs()
    {
        EnsureAppSettingsLoaded();
        _changingTabs = true;
        var startHomeOnly = _unified && string.Equals(_appSettings.StartupBehavior, "StartAtHome", StringComparison.OrdinalIgnoreCase);
        if (!startHomeOnly && _browserRestore.Session is { } session)
        {
            var destinations = _unified
                ? session.Tabs.Select(t => IsLoopbackUrl(t) ? null : t).ToArray()
                : session.Tabs.ToArray();
            if (_unified && destinations.All(d => d is null))
            {
                BrowserTabStrip.SelectedItem = AddBrowserTab(null).Item;
            }
            else
            {
                for (var i = 0; i < destinations.Length; i++)
                {
                    var tab = AddBrowserTab(destinations[i]);
                    if (session.PinnedIndices.Contains(i))
                    {
                        tab.IsPinned = true;
                        tab.Item.IsClosable = false;
                        UpdateBrowserTabHeader(tab);
                    }
                }
                BrowserTabStrip.SelectedItem = _tabs[Math.Clamp(session.SelectedIndex, 0, _tabs.Count - 1)].Item;
            }
        }
        else BrowserTabStrip.SelectedItem = AddBrowserTab(null).Item;
        _changingTabs = false;
        ShowSelectedBrowserTab();
    }

    private void CreateBrowserTab(bool isPrivate = false)
    {
        _changingTabs = true;
        BrowserTabStrip.SelectedItem = AddBrowserTab(null, isPrivate).Item;
        _changingTabs = false;
        if (!isPrivate) _browserSessionDirty = true;
        ShowSelectedBrowserTab();
    }

    private void CloseBrowserTab(BrowserTab? tab, bool force = false)
    {
        if (tab is null || !InBrowser) return;
        if (tab.IsPinned && !force) return;
        var index = _tabs.IndexOf(tab);
        if (index < 0) return;
        if (!tab.IsPrivate && !string.IsNullOrWhiteSpace(tab.CommittedDestination))
        {
            _closedBrowserTabs.Push(tab.CommittedDestination);
        }
        var selected = ActiveTab;
        var wasPrivate = tab.IsPrivate;
        _changingTabs = true;
        if (!wasPrivate) _browserSessionDirty = true;
        _tabs.RemoveAt(index);
        BrowserTabStrip.TabItems.Remove(tab.Item);
        var closingLastPrivate = wasPrivate && !_tabs.Any(t => t.IsPrivate);
        if (closingLastPrivate && tab.Engine is { } privEng)
        {
            tab.Engine = null;
            BrowserViewport.Children.Remove(privEng.View);
            _ = ClearAndDisposePrivateEngineAsync(privEng);
        }
        else
        {
            ReleaseBrowserEngine(tab);
        }

        var hasRegularRemaining = _tabs.Any(t => !t.IsPrivate);
        if (_tabs.Count == 0 || (!wasPrivate && !hasRegularRemaining))
        {
            // Android TabCloseTransition parity: closing the last regular tab
            // never auto-reveals an open Private tab.
            var fresh = AddBrowserTab(null, isPrivate: false);
            BrowserTabStrip.SelectedItem = fresh.Item;
        }
        else if (selected is not null && selected != tab)
        {
            BrowserTabStrip.SelectedItem = selected.Item;
        }
        else
        {
            var sameMode = _tabs.Where(t => t.IsPrivate == wasPrivate).ToList();
            var fallback = sameMode.Count > 0 ? sameMode[^1] : _tabs[Math.Min(index, _tabs.Count - 1)];
            BrowserTabStrip.SelectedItem = fallback.Item;
        }
        _changingTabs = false;
        ShowSelectedBrowserTab();
        if (tab == selected) FocusAddress();
    }

    private static async Task ClearAndDisposePrivateEngineAsync(BrowserTabEngine engine)
    {
        try { await engine.ClearPrivateProfileDataAsync(); }
        catch { }
        finally { engine.Dispose(); }
    }

    private void OnBrowserAddTab(TabView sender, object args) => Execute("BrowserNew");
    private void OnBrowserTabClose(TabView sender, TabViewTabCloseRequestedEventArgs args) =>
        CloseBrowserTab(_tabs.Find(tab => tab.Item == args.Tab));
    private void OnBrowserTabSelection(object sender, SelectionChangedEventArgs args)
    {
        if (_changingTabs || !_initialized || !InBrowser || ActiveTab is null) return;
        _browserSessionDirty = true;
        ShowSelectedBrowserTab();
    }

    private void ShowSelectedBrowserTab()
    {
        _addressEdited = false;
        HideBrowserFind();
        HideBrowserSuggestions();
        if (_showDownloads) SetBrowserDrawer(BrowserDrawerMode.None);
        // Restoring the strip itself does not start every renderer, only its active page.
        if (InBrowser && ActiveTab is { PendingRestore: { } address } tab)
        {
            tab.PendingRestore = null;
            _ = OpenInBrowserTabAsync(tab, address);
        }
        UpdateBrowserSurface();
    }

    private void FocusAddress()
    {
        HideBrowserDownloads();
        BrowserAddressBox.Focus(FocusState.Programmatic);
        BrowserAddressBox.SelectAll();
    }

    private void OnBrowserAddressChanged(object sender, TextChangedEventArgs args)
    {
        // TextChanged can be raised after the programmatic update has returned.
        // Treat that exact projection as display, not an unsent user draft.
        if (!InBrowser || BrowserAddressBox.Text == _projectedAddressText) return;
        _addressEdited = true;
        if (_unified) RefreshBrowserSuggestions();
        if (ActiveTab is { InputError: not null } tab)
        {
            tab.InputError = null;
            UpdateBrowserSurface();
        }
        else RefreshCommands();
    }

    private void OnBrowserAddressKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (_unified && BrowserSuggestPopup.Visibility == Visibility.Visible)
        {
            if (args.Key == VirtualKey.Down && _browserSuggestions.Count > 0)
            {
                var next = BrowserSuggestList.SelectedIndex + 1;
                if (next >= _browserSuggestions.Count) next = 0;
                BrowserSuggestList.SelectedIndex = next;
                args.Handled = true;
                return;
            }
            if (args.Key == VirtualKey.Up && _browserSuggestions.Count > 0)
            {
                var prev = BrowserSuggestList.SelectedIndex - 1;
                if (prev < 0) prev = _browserSuggestions.Count - 1;
                BrowserSuggestList.SelectedIndex = prev;
                args.Handled = true;
                return;
            }
        }
        if (args.Key == VirtualKey.Enter)
        {
            if (_unified && BrowserSuggestPopup.Visibility == Visibility.Visible &&
                BrowserSuggestList.SelectedItem is OmniboxSuggestion chosen)
            {
                HideBrowserSuggestions();
                OpenUrlInActiveTab(chosen.Url);
                args.Handled = true;
                return;
            }
            HideBrowserSuggestions();
            args.Handled = Execute("BrowserGo");
        }
        else if (args.Key == VirtualKey.Escape)
        {
            if (_unified && BrowserSuggestPopup.Visibility == Visibility.Visible)
            {
                HideBrowserSuggestions();
                args.Handled = true;
                return;
            }
            if (_addressEdited)
            {
                if (ActiveTab is { } tab) tab.InputError = null;
                ShowSelectedBrowserTab();
                args.Handled = true;
            }
        }
    }

    private void RefreshBrowserSuggestions()
    {
        if (!_unified || !_browserPreview) return;
        var q = BrowserAddressBox.Text.Trim();
        if (q.Length == 0)
        {
            HideBrowserSuggestions();
            return;
        }
        // Incognito zero-leak: never surface browsing history in Private tab suggestions.
        var historySource = ActiveTab?.IsPrivate == true ? [] : _browserHistory;
        _browserSuggestions = OmniboxSuggestionEngine.Rank(q, _browserBookmarks, historySource, 7);
        BrowserSuggestList.ItemsSource = _browserSuggestions;
        BrowserSuggestList.SelectedIndex = -1;
        BrowserSuggestPopup.Visibility = _browserSuggestions.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void HideBrowserSuggestions()
    {
        if (!_unified || BrowserSuggestPopup is null) return;
        BrowserSuggestPopup.Visibility = Visibility.Collapsed;
        BrowserSuggestList.SelectedIndex = -1;
    }

    private void OnBrowserSuggestionClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is OmniboxSuggestion chosen)
        {
            HideBrowserSuggestions();
            OpenUrlInActiveTab(chosen.Url);
        }
    }

    private void SubmitBrowserAddress()
    {
        HideBrowserSuggestions();
        if (ActiveTab is not { } tab) return;
        if (BrowserAddress.Parse(BrowserAddressBox.Text, out var address) != AddressError.None || address is null)
        {
            tab.InputError = "Enter an HTTPS address, local test address, or search terms. File links and other schemes are unavailable.";
            UpdateBrowserSurface();
            FocusAddress();
            return;
        }
        tab.InputError = null;
        _addressEdited = false;
        HideBrowserDownloads();
        _ = OpenInBrowserTabAsync(tab, address);
    }

    private void StepBrowser(bool forward)
    {
        if (ActiveTab is not { Engine: { } engine } tab) return;
        tab.InputError = null;
        _addressEdited = false;
        HideBrowserDownloads();
        if (forward) engine.Forward(); else engine.Back();
        UpdateBrowserSurface();
    }

    private void ReloadOrStopBrowser()
    {
        if (ActiveTab is not { Engine: { } engine } tab) return;
        if (engine.IsLoading)
        {
            engine.Stop();
            UpdateBrowserSurface();
            return;
        }
        if (engine.Address is not { } address) return;
        _addressEdited = false;
        tab.InputError = null;
        HideBrowserDownloads();
        if (engine.NeedsController) _ = OpenInBrowserTabAsync(tab, address);
        else engine.Reload();
    }

    private void AdjustBrowserZoom(double delta, bool reset = false)
    {
        if (ActiveTab?.Engine is not { } engine) return;
        engine.SetZoom(reset ? 1.0 : engine.ZoomFactor + delta);
        UpdateBrowserSurface();
    }

    private async Task OpenInBrowserTabAsync(BrowserTab tab, Uri address)
    {
        EnsureAppSettingsLoaded();
        if (tab.Engine is null || tab.Engine.NeedsController)
        {
            ReleaseBrowserEngine(tab);
            var allowDownloads = _downloadsPreview;
            var mobileUa = string.Equals(_appSettings.DesktopSiteMode, "Mobile", StringComparison.OrdinalIgnoreCase);
            var engine = tab.Engine = new BrowserTabEngine(
                !_unified && allowDownloads && !tab.IsPrivate ? args => BeginBrowserDownload(tab, args) : null,
                allowDownloads ? Path.Combine(_browserDataPath, "unapproved-downloads") : null,
                _unified ? uri => OpenUrlInNewTab(uri, tab.IsPrivate) : null,
                tab.IsPrivate,
                devToolsEnabled: _appSettings.DevToolsEnabled,
                sitePermissionDefault: _appSettings.SitePermissionDefault,
                mobileUserAgent: mobileUa,
                doNotTrack: _appSettings.DoNotTrack,
                requestPermission: _unified ? RequestSitePermissionAsync : null,
                resolveDirectDownload: allowDownloads ? ResolveDirectBrowserDownloadPath : null,
                onDirectDownloadStarted: allowDownloads ? (dlUri, path, op) => BeginDirectWebViewDownload(tab, dlUri, path, op) : null);
            var initZoom = Math.Clamp(_appSettings.DefaultZoomPercent, 50, 250) / 100.0;
            if (Math.Abs(initZoom - 1.0) > 0.01) engine.SetZoom(initZoom);
            AutomationProperties.SetName(engine.View, tab.IsPrivate ? "Private web page content" : "Web page content");
            engine.DestinationCommitted += destination =>
            {
                if (tab.IsPrivate) return;
                var accepted = BrowserSession.Destination(destination);
                if (tab.CommittedDestination == accepted) return;
                tab.CommittedDestination = accepted;
                _browserSessionDirty = true;
            };
            engine.VisitCommitted += (url, title) =>
            {
                if (!tab.IsPrivate) RecordBrowserVisit(url, title);
            };
            engine.FullScreenChanged += isFull => DispatcherQueue.TryEnqueue(() =>
            {
                if (InBrowser && tab == ActiveTab) SetFullScreen(isFull);
            });
            engine.Changed += () =>
            {
                // A background tab may update its own title but not another tab's address or message.
                if (engine.State == BrowserLoadState.Ready || engine.Title != "New Tab")
                {
                    UpdateBrowserTabHeader(tab);
                    ToolTipService.SetToolTip(tab.Item, tab.IsPrivate ? $"Incognito · {engine.Title}" : engine.Title);
                }
                if (tab == ActiveTab) UpdateBrowserSurface();
            };
            BrowserViewport.Children.Add(engine.View);
        }
        await tab.Engine.OpenAsync(address, GetBrowserEnvironmentAsync, _lifetime.Token);
    }

    private async Task<CoreWebView2PermissionState> RequestSitePermissionAsync(Uri uri, CoreWebView2PermissionKind kind)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root)
            return CoreWebView2PermissionState.Deny;
        _modalDialogOpen = true;
        try
        {
            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = $"{uri.IdnHost} wants permission",
                Content = $"Allow {uri.IdnHost} to access {kind}?",
                PrimaryButtonText = "Allow",
                CloseButtonText = "Block",
                DefaultButton = ContentDialogButton.Close,
            };
            var res = await dlg.ShowAsync();
            return res == ContentDialogResult.Primary ? CoreWebView2PermissionState.Allow : CoreWebView2PermissionState.Deny;
        }
        catch { return CoreWebView2PermissionState.Deny; }
        finally { _modalDialogOpen = false; }
    }

    private Task<CoreWebView2Environment> GetBrowserEnvironmentAsync()
    {
        if (_webEnvironment is null || _webEnvironment.IsFaulted || _webEnvironment.IsCanceled)
            _webEnvironment = CoreWebView2Environment.CreateWithOptionsAsync(null, _browserDataPath, null).AsTask();
        return _webEnvironment;
    }

    private void ReleaseBrowserEngine(BrowserTab tab)
    {
        if (tab.Engine is not { } engine) return;
        CancelTabDownload(tab);
        engine.Dispose();
        BrowserViewport.Children.Remove(engine.View);
        tab.Engine = null;
    }

    private async Task SaveBrowserTabsAsync()
    {
        if (_browserSessions is not { } store || !_browserSessionDirty || _tabs.Count == 0 ||
            _browserRestore.State == BrowserSessionState.Unavailable) return;
        // Only regular tabs exist here. Filter temporary loopback QA targets in unified mode.
        var snapshot = BrowserSession.Capture(
            _tabs.Select(tab => new BrowserTabAnchor(
                _unified && (tab.IsPrivate || IsLoopbackUrl(tab.CommittedDestination)) ? null : tab.CommittedDestination,
                tab.IsPrivate,
                tab.IsPinned)).ToArray(),
            ActiveTab is { } selected ? _tabs.IndexOf(selected) : 0);
        if (!await Task.Run(() => store.TrySave(snapshot)))
            System.Diagnostics.Debug.WriteLine("Browser tab positions could not be saved in this profile.");
    }

    private void DisposeBrowserTabs()
    {
        foreach (var tab in _tabs) ReleaseBrowserEngine(tab);
    }

    private void UpdateBrowserSurface()
    {
        if (!_browserPreview || !_initialized || _closing) return;
        var tab = ActiveTab;
        var engine = tab?.Engine;
        var state = engine?.State ?? BrowserLoadState.New;
        foreach (var entry in _tabs)
        {
            if (entry.Engine is not { } view) continue;
            var visible = InBrowser && (!_showDownloads || _unified) && entry == tab && state != BrowserLoadState.Failed;
            view.View.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            view.View.IsHitTestVisible = visible && state != BrowserLoadState.Failed;
        }
        if (!InBrowser) return;
        if (!_addressEdited)
        {
            _projectedAddressText = engine?.Address?.AbsoluteUri ?? "";
            if (BrowserAddressBox.Text != _projectedAddressText) BrowserAddressBox.Text = _projectedAddressText;
        }
        BrowserTabStrip.IsAddTabButtonVisible = _tabs.Count < BrowserSession.TabLimit;
        if (!_unified) BrowserDownloadsPanel.Visibility = InDownloads ? Visibility.Visible : Visibility.Collapsed;
        BrowserLoadProgress.Visibility = engine?.IsLoading == true ? Visibility.Visible : Visibility.Collapsed;
        BrowserReloadIcon.Glyph = engine?.IsLoading == true ? "\uE711" : "\uE72C";
        ToolTipService.SetToolTip(BrowserReload, engine?.IsLoading == true ? "Stop loading" : "Reload (Ctrl+R)");
        var zoomPct = (int)Math.Round((engine?.ZoomFactor ?? 1.0) * 100);
        BrowserZoomButton.Content = $"{zoomPct}%";
        BrowserZoomButton.Visibility = engine is not null && zoomPct != 100 ? Visibility.Visible : Visibility.Collapsed;

        if (engine?.LastBlockedPopupUri is { } popupUri)
        {
            BrowserPopupBannerText.Text = $"Shield blocked a pop-up from {popupUri.IdnHost}";
            BrowserPopupBanner.Visibility = Visibility.Visible;
        }
        else
        {
            BrowserPopupBanner.Visibility = Visibility.Collapsed;
        }

        var isPriv = tab?.IsPrivate == true;
        var privCount = _tabs.Count(t => t.IsPrivate);

        // Dedicated dark Incognito surface vs theme canvas
        if (isPriv)
        {
            BrowserAddressBar.Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Windows.UI.Color.FromArgb(255, 32, 33, 36));
            BrowserAddressBar.BorderBrush = new Microsoft.UI.Xaml.Media.SolidColorBrush(Windows.UI.Color.FromArgb(255, 124, 58, 237));
        }
        else
        {
            BrowserAddressBar.ClearValue(Microsoft.UI.Xaml.Controls.Border.BackgroundProperty);
            BrowserAddressBar.ClearValue(Microsoft.UI.Xaml.Controls.Border.BorderBrushProperty);
        }

        // Only cover the page for New Tab or hard Network Failure — never hide progressive web loads!
        var showNtp = (!_unified && InDownloads) || state is BrowserLoadState.New or BrowserLoadState.Failed;
        var showPrivateNtp = isPriv && state == BrowserLoadState.New && (!InDownloads || _unified);
        BrowserPrivateOverlay.Visibility = showPrivateNtp ? Visibility.Visible : Visibility.Collapsed;
        BrowserOverlay.Visibility = (showNtp && !showPrivateNtp) ? Visibility.Visible : Visibility.Collapsed;
        BrowserPrivateBadge.Visibility = isPriv ? Visibility.Visible : Visibility.Collapsed;
        if (BrowserPrivateBadgeText is not null)
            BrowserPrivateBadgeText.Text = privCount > 1 ? $"Incognito · {privCount}" : "Incognito";
        if (BrowserMobileUaMenu is not null)
            BrowserMobileUaMenu.IsChecked = engine?.IsMobileUserAgent ?? string.Equals(_appSettings.DesktopSiteMode, "Mobile", StringComparison.OrdinalIgnoreCase);

        var engineLabel = BrowserAddress.GetSearchEngineLabel();
        BrowserAddressBox.PlaceholderText = isPriv ? $"Search {engineLabel} Incognito or enter address…" : $"Search {engineLabel} or enter web address…";
        if (BrowserNewTabSearch is not null) BrowserNewTabSearch.PlaceholderText = $"Search {engineLabel} or enter an HTTPS address…";
        if (BrowserPrivateSearchBox is not null) BrowserPrivateSearchBox.PlaceholderText = $"Search {engineLabel} Incognito or enter an HTTPS address…";

        if (isPriv && _browserDrawer == BrowserDrawerMode.Assistant)
        {
            SetBrowserDrawer(BrowserDrawerMode.None);
        }
        UpdateOmniboxBookmarkAndShield(engine?.Address, state);
        if (_unified)
        {
            var sniffCount = engine?.SniffedCount ?? 0;
            BrowserMediaSnifferButton.Visibility = Visibility.Visible;
            BrowserMediaSnifferCount.Text = sniffCount > 0 ? $"Media ({sniffCount})" : "Media";
        }
        RefreshBookmarksBar();
        BrowserHeading.Text = state switch
        {
            BrowserLoadState.New when tab?.IsPrivate == true => "Private Tab",
            BrowserLoadState.New => _unified ? "Makaw Browser" : "New Tab",
            BrowserLoadState.Failed => "Page unavailable",
            _ => "Loading…",
        };
        BrowserExplanation.Text = state switch
        {
            BrowserLoadState.New when tab?.IsPrivate == true =>
                "Pages opened in a Private tab are isolated in an InPrivate profile and are never saved to History, Session Restore, Home, or AI Assistant.",
            BrowserLoadState.New when _browserRestore.State == BrowserSessionState.Unavailable =>
                "Previous tabs could not be restored. You can browse here, but changes will not be saved while this session is unavailable.",
            BrowserLoadState.New when _unified =>
                "Search the web, open saved bookmarks, or pick up where you left off across tabs.",
            BrowserLoadState.New when _browserSessions is not null && _downloadsPreview =>
                "Enter an HTTPS site, local test address, or search Google. Open tabs restore on reopen, and Downloads (Ctrl+J) lets you approve and save files.",
            BrowserLoadState.New when _browserSessions is not null =>
                "Enter an HTTPS site, local test address, or search Google. Regular tabs reopen after a normal close. Addresses with a query or fragment reopen blank.",
            BrowserLoadState.New when _downloadsPreview =>
                "Enter an HTTPS site, local test address, or search Google. Use Downloads (Ctrl+J) to approve and save website attachments.",
            BrowserLoadState.New => "Enter an HTTPS site, local test address, or search Google. Downloads, pop-ups and site permissions are off in this preview.",
            BrowserLoadState.Failed => engine!.Notice,
            _ => engine?.Notice ?? "",
        };
        var message = tab?.InputError ?? engine?.Notice ?? (_unified
            ? "Ready · Private-by-default browsing · Pop-up & download guard active"
            : $"Browser preview · up to {BrowserSession.TabLimit} tabs");
        if (message == PendingDownloadNotice)
            message = _activeDownload?.Owner == tab ? _activeDownload?.Phase switch
            {
                DownloadPhase.Waiting => PendingDownloadNotice,
                DownloadPhase.Transferring => "Download in progress. Open Downloads for status.",
                _ => "Open Downloads for status.",
            } : "Open Downloads to see this window's transfers.";
        if (BrowserStatus.Text != message)
        {
            BrowserStatus.Text = message;
            AutomationProperties.SetName(BrowserStatus, message);
            FrameworkElementAutomationPeer.FromElement(BrowserStatus)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
        }
        RefreshCommands();
    }
}
