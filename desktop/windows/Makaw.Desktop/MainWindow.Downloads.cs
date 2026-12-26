using System.Diagnostics;
using System.Text.Json;
using Makaw.Desktop.Application;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using VirtualKey = Windows.System.VirtualKey;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private const string PendingDownloadNotice = "Download waiting for approval. Open Downloads to choose a save folder.";
    private const int DownloadRowLimit = 64;
    private readonly bool _downloadsPreview;
    private readonly DownloadStageJournal? _downloadJournal;
    private SegmentedDownloadManager? _segmentedDownloads;
    private bool _showDownloads;
    private bool _downloadsVaultMode;
    private int _downloadSequence;
    private DownloadRow? _activeDownload;
    private DispatcherQueueTimer? _downloadTimer;
    private CancellationTokenSource? _downloadPicker;
    private Task _downloadPickerWork = Task.CompletedTask;
    private Task _downloadFinish = Task.CompletedTask;
    private bool InDownloads => InBrowser && _showDownloads;
    private DownloadRow? SelectedWebViewDownload => (BrowserDownloadList.SelectedItem as ListViewItem)?.Tag as DownloadRow;
    private SegmentedDownloadItem? SelectedSegmentedDownload => (BrowserDownloadList.SelectedItem as ListViewItem)?.Tag as SegmentedDownloadItem;
    private DirectWebViewRow? SelectedDirectDownload => (BrowserDownloadList.SelectedItem as ListViewItem)?.Tag as DirectWebViewRow;
    private DownloadHistoryEntry? SelectedHistoryDownload => (BrowserDownloadList.SelectedItem as ListViewItem)?.Tag as DownloadHistoryEntry;
    private DownloadRow? SelectedDownload => SelectedWebViewDownload;

    private static readonly int[] DownloadCapValuesKBps = [0, 256, 512, 1024, 5120];
    private bool _syncingDownloadCap;
    private bool _downloadHistoryLoaded;
    private readonly List<DownloadHistoryEntry> _publicDownloadHistory = [];
    private readonly List<DownloadHistoryEntry> _privateDownloadHistory = [];
    private readonly List<DirectWebViewRow> _directWebViewDownloads = [];

    private sealed class DownloadHistoryEntry
    {
        public string Id { get; set; } = "";
        public string Name { get; set; } = "";
        public string Url { get; set; } = "";
        public string FilePath { get; set; } = "";
        public long TotalBytes { get; set; } = -1;
        public long BytesReceived { get; set; }
        public string Status { get; set; } = "Saved";
        public string Message { get; set; } = "";
        public bool IsPrivate { get; set; }
        public string TimestampUtc { get; set; } = "";
    }

    private sealed class DirectWebViewRow(string id, string name, string url, string filePath, bool isPrivate, NativeDownloadOperation operation)
    {
        internal readonly string Id = id;
        internal readonly string Name = name;
        internal readonly string Url = url;
        internal readonly string FilePath = filePath;
        internal readonly bool IsPrivate = isPrivate;
        internal NativeDownloadOperation? Operation = operation;
        internal long BytesReceived;
        internal long TotalBytes = -1;
        internal string Status = "Downloading";
        internal string Message = "Saving file…";
        internal bool Persisted;
    }

    private sealed class DownloadRow(string name, string source, BrowserDownload transfer)
    {
        internal readonly string Name = name;
        internal readonly string Source = source;
        internal readonly ListViewItem Item = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch };
        internal readonly TextBlock Caption = new() { Text = name, TextTrimming = TextTrimming.CharacterEllipsis };
        internal readonly TextBlock Status = new();
        internal BrowserTab? Owner;
        internal readonly BrowserDownload Transfer = transfer;
        internal DownloadPhase Phase => Transfer.Phase;
    }

    private readonly Dictionary<string, (ListViewItem Item, TextBlock Status)> _segmentedRows = new(StringComparer.Ordinal);
    private readonly List<DownloadRow> _legacyWebViewRows = [];

    private string PublicDownloadsHistoryPath => Path.Combine(_profilePath, "downloads-history.json");
    private string PrivateDownloadsHistoryPath => Path.Combine(_profilePath, "private-downloads.json");

    private string GetPublicDefaultDownloadFolder()
    {
        EnsureAppSettingsLoaded();
        var configured = _appSettings.DefaultDownloadFolder?.Trim() ?? "";
        if (!string.IsNullOrEmpty(configured) && !FileExclusionFilter.ShouldExclude(configured))
        {
            try
            {
                Directory.CreateDirectory(configured);
                return configured;
            }
            catch { }
        }
        var fallback = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
        try { Directory.CreateDirectory(fallback); } catch { }
        return fallback;
    }

    private string GetPrivateDownloadsFolder()
    {
        var dir = Path.Combine(string.IsNullOrEmpty(_profilePath) ? _browserDataPath : _profilePath, "private-downloads");
        Directory.CreateDirectory(dir);
        return dir;
    }

    private void EnsureDownloadHistoriesLoaded()
    {
        if (_downloadHistoryLoaded || string.IsNullOrEmpty(_profilePath)) return;
        _downloadHistoryLoaded = true;
        try
        {
            if (File.Exists(PublicDownloadsHistoryPath))
            {
                var list = JsonSerializer.Deserialize<List<DownloadHistoryEntry>>(File.ReadAllText(PublicDownloadsHistoryPath));
                if (list is not null) _publicDownloadHistory.AddRange(list);
            }
        }
        catch { }
        try
        {
            if (File.Exists(PrivateDownloadsHistoryPath))
            {
                var list = JsonSerializer.Deserialize<List<DownloadHistoryEntry>>(File.ReadAllText(PrivateDownloadsHistoryPath));
                if (list is not null) _privateDownloadHistory.AddRange(list);
            }
        }
        catch { }
    }

    private void SaveDownloadHistories()
    {
        if (string.IsNullOrEmpty(_profilePath)) return;
        try
        {
            Directory.CreateDirectory(_profilePath);
            File.WriteAllText(PublicDownloadsHistoryPath, JsonSerializer.Serialize(_publicDownloadHistory.Take(100).ToList()));
            File.WriteAllText(PrivateDownloadsHistoryPath, JsonSerializer.Serialize(_privateDownloadHistory.Take(100).ToList()));
        }
        catch { }
    }

    private void UpsertDownloadHistoryEntry(DownloadHistoryEntry entry)
    {
        EnsureDownloadHistoriesLoaded();
        var list = entry.IsPrivate ? _privateDownloadHistory : _publicDownloadHistory;
        var idx = list.FindIndex(x => string.Equals(x.Id, entry.Id, StringComparison.Ordinal));
        if (idx >= 0) list[idx] = entry;
        else list.Insert(0, entry);
        SaveDownloadHistories();
    }

    private Control[] RegisterBrowserDownloadsCommands()
    {
        if (!_downloadsPreview) return [];
        EnsureAppSettingsLoaded();
        EnsureDownloadHistoriesLoaded();
        _segmentedDownloads ??= new SegmentedDownloadManager(_downloadJournal, _appSettings.DownloadBandwidthCapKBps);
        BrowserDownloadsButton.Visibility = Visibility.Visible;
        SyncDownloadCapComboSelection();
        Add("BrowserDownloads", ShowBrowserDownloads, () => InBrowser && _downloadPicker is null, VirtualKey.J);
        Add("DownloadBackToPage", () => HideBrowserDownloads(focusToolbar: true), () => InDownloads && _downloadPicker is null);
        Add("DownloadsTabPublic", () => SwitchDownloadsVaultMode(false), () => InDownloads);
        Add("DownloadsTabVault", () => _ = SwitchDownloadsVaultModeAsync(true), () => InDownloads && _unified);
        Add("DownloadChooseFolder", ChooseBrowserDownloadFolder, () => InDownloads && _downloadPicker is null &&
            SelectedWebViewDownload?.Phase == DownloadPhase.Waiting);
        Add("DownloadPauseResume", ToggleSelectedSegmentedPauseResume, () => InDownloads &&
            SelectedSegmentedDownload?.Status is SegmentedDownloadStatus.Downloading or SegmentedDownloadStatus.Probing or SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Failed);
        Add("DownloadCancel", CancelSelectedDownload, () => InDownloads && _downloadPicker is null &&
            (SelectedWebViewDownload?.Phase is DownloadPhase.Waiting or DownloadPhase.Transferring ||
             SelectedSegmentedDownload?.Status is SegmentedDownloadStatus.Downloading or SegmentedDownloadStatus.Probing or SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Queued ||
             SelectedDirectDownload?.Status == "Downloading"));
        Add("DownloadAddUrl", () => _ = ShowAddSegmentedDownloadDialogAsync(), () => InDownloads && !_modalDialogOpen);
        Add("DownloadPauseAll", PauseAllSegmentedDownloads, () => InDownloads && (_segmentedDownloads?.Snapshot().Any(i => i.Status == SegmentedDownloadStatus.Downloading) ?? false));
        Add("DownloadResumeAll", ResumeAllSegmentedDownloads, () => InDownloads && (_segmentedDownloads?.Snapshot().Any(i => i.Status is SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Failed) ?? false));
        Add("DownloadOpenFile", OpenSelectedDownloadedFile, () => InDownloads && GetSelectedDownloadFilePath() is { } p && File.Exists(p));
        Add("DownloadShowFolder", RevealSelectedDownloadedFile, () => InDownloads && GetSelectedDownloadFilePath() is { } p && (File.Exists(p) || Directory.Exists(Path.GetDirectoryName(p))));
        Add("DownloadCopyUrl", CopySelectedDownloadUrl, () => InDownloads && !string.IsNullOrWhiteSpace(GetSelectedDownloadUrl()));
        Add("DownloadRetry", RetrySelectedDownload, () => InDownloads && CanRetrySelectedDownload());
        Add("DownloadRemoveEntry", RemoveSelectedDownloadEntry, () => InDownloads && CanRemoveSelectedDownloadEntry());
        Add("DownloadDeleteDisk", DeleteSelectedDownloadFromDisk, () => InDownloads && GetSelectedDownloadFilePath() is { } p && File.Exists(p));
        Add("DownloadExportVault", ExportSelectedVaultFileToPublic, () => InDownloads && _downloadsVaultMode && GetSelectedDownloadFilePath() is { } p && File.Exists(p));
        Add("DownloadClearCompleted", ClearCompletedDownloadsHistory, () => InDownloads);
        return [BrowserDownloadsButton, BrowserDownloadBack, BrowserDownloadChoose, BrowserDownloadCancel,
                BrowserDownloadAddUrlBtn, BrowserDownloadPauseAllBtn, BrowserDownloadResumeAllBtn, BrowserDownloadPauseResume,
                DownloadsTabPublicBtn, DownloadsTabVaultBtn, BrowserDownloadClearDoneBtn,
                BrowserDownloadOpenFileBtn, BrowserDownloadFolderBtn, BrowserDownloadCopyUrlBtn,
                BrowserDownloadRetryBtn, BrowserDownloadRemoveBtn, BrowserDownloadDeleteBtn, BrowserDownloadExportVaultBtn];
    }

    private void SwitchDownloadsVaultMode(bool vault)
    {
        _downloadsVaultMode = vault;
        if (DownloadsTabPublicBtn is not null) DownloadsTabPublicBtn.IsChecked = !vault;
        if (DownloadsTabVaultBtn is not null) DownloadsTabVaultBtn.IsChecked = vault;
        if (BrowserDownloadVaultNotice is not null)
            BrowserDownloadVaultNotice.Visibility = vault ? Visibility.Visible : Visibility.Collapsed;
        RebuildDownloadListView();
    }

    private async Task SwitchDownloadsVaultModeAsync(bool vault)
    {
        if (vault && _unified && PrivacyGateService.IsConfigured(_profilePath))
        {
            var unlocked = await EnsurePrivacyGateUnlockedAsync("open Vault downloads");
            if (!unlocked)
            {
                SwitchDownloadsVaultMode(false);
                return;
            }
        }
        SwitchDownloadsVaultMode(vault);
    }

    private void ShowBrowserDownloads()
    {
        if (ActiveTab?.IsPrivate == true && !_downloadsVaultMode && _unified && !PrivacyGateService.IsConfigured(_profilePath))
        {
            _downloadsVaultMode = true;
        }
        if (DownloadsTabPublicBtn is not null) DownloadsTabPublicBtn.IsChecked = !_downloadsVaultMode;
        if (DownloadsTabVaultBtn is not null) DownloadsTabVaultBtn.IsChecked = _downloadsVaultMode;
        if (BrowserDownloadVaultNotice is not null)
            BrowserDownloadVaultNotice.Visibility = _downloadsVaultMode ? Visibility.Visible : Visibility.Collapsed;
        SetBrowserDrawer(BrowserDrawerMode.Downloads);
        RebuildDownloadListView();
        if (BrowserDownloadList.SelectedItem is ListViewItem lvi)
        {
            BrowserDownloadList.ScrollIntoView(lvi);
            if (lvi.Focus(FocusState.Programmatic)) return;
        }
        BrowserDownloadBack.Focus(FocusState.Programmatic);
    }

    private void HideBrowserDownloads(bool focusToolbar = false)
    {
        if (!_showDownloads) return;
        SetBrowserDrawer(BrowserDrawerMode.None);
        if (focusToolbar) BrowserDownloadsButton.Focus(FocusState.Programmatic);
    }

    private static string ResolveUniqueLocalFilePath(string folder, string fileName)
    {
        Directory.CreateDirectory(folder);
        var sanitized = BrowserDownloadName.FromSuggestedPath(fileName) ?? "download.bin";
        var candidate = Path.Combine(folder, sanitized);
        if (!File.Exists(candidate)) return candidate;
        var stem = Path.GetFileNameWithoutExtension(sanitized);
        var ext = Path.GetExtension(sanitized);
        for (var i = 1; i <= 500; i++)
        {
            var next = Path.Combine(folder, $"{stem} ({i}){ext}");
            if (!File.Exists(next)) return next;
        }
        return Path.Combine(folder, $"{stem}-{Guid.NewGuid():N}{ext}");
    }

    private string? ResolveDirectBrowserDownloadPath(Uri dlUri, string fileName, long totalBytes, bool isPrivate)
    {
        var folder = isPrivate ? GetPrivateDownloadsFolder() : GetPublicDefaultDownloadFolder();
        return ResolveUniqueLocalFilePath(folder, fileName);
    }

    private void BeginDirectWebViewDownload(BrowserTab tab, Uri dlUri, string targetPath, NativeDownloadOperation operation)
    {
        var row = new DirectWebViewRow(
            Guid.NewGuid().ToString("N")[..12],
            Path.GetFileName(targetPath),
            dlUri.AbsoluteUri,
            targetPath,
            tab.IsPrivate,
            operation);
        _directWebViewDownloads.Insert(0, row);
        if (tab.IsPrivate) _downloadsVaultMode = true;
        _downloadTimer ??= CreateDownloadTimer();
        _downloadTimer.Start();
        RebuildDownloadListView(selectTag: row);
        ShowMakawToast(tab.IsPrivate ? $"Private download started → Vault: {row.Name}" : $"Downloading {row.Name}");
    }

    private (bool Offered, string Notice) BeginBrowserDownload(BrowserTab tab, BrowserDownloadRequest request)
    {
        if (!InBrowser || _downloadPicker is not null)
            return (false, "A download outside the active window was blocked.");
        try
        {
            var row = new DownloadRow(request.Name, request.Address.GetComponents(UriComponents.SchemeAndServer, UriFormat.UriEscaped),
                new BrowserDownload(request, _downloadJournal)) { Owner = tab };
            _activeDownload = row;
            _legacyWebViewRows.Insert(0, row);
            _downloadTimer ??= CreateDownloadTimer();
            _downloadTimer.Start();

            EnsureAppSettingsLoaded();
            if (!_appSettings.AskWhereToSave && !tab.IsPrivate)
            {
                var targetDir = GetPublicDefaultDownloadFolder();
                _ = row.Transfer.ChooseFolderAsync(targetDir, row.Name, _lifetime.Token);
                RebuildDownloadListView(selectTag: row);
                return (true, $"Saving {row.Name} to Downloads…");
            }

            RebuildDownloadListView(selectTag: row);
            return (true, PendingDownloadNotice);
        }
        catch (Exception ex) when (BrowserDownload.IsError(ex))
        {
            if (_activeDownload is { } row)
            {
                FinishDownload(row, DownloadPhase.Failed, "Couldn't prepare this download.");
                return (true, "Couldn't prepare this download. No file was saved.");
            }
            BrowserDownload.TraceError(ex);
            return (false, "Couldn't prepare this download. No file was saved.");
        }
    }

    private void AddDownloadRow(DownloadRow row)
    {
        var line = new Grid { ColumnSpacing = 12 };
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        line.Children.Add(row.Caption);
        line.Children.Add(row.Status);
        Grid.SetColumn(row.Status, 1);
        row.Item.Content = line;
        row.Item.Tag = row;
        AutomationProperties.SetAutomationId(row.Item, $"BrowserDownload{++_downloadSequence}");
        ToolTipService.SetToolTip(row.Item, row.Name);
        if (BrowserDownloadList.Items.Count == DownloadRowLimit) BrowserDownloadList.Items.RemoveAt(DownloadRowLimit - 1);
        BrowserDownloadList.Items.Insert(0, row.Item);
        BrowserDownloadList.SelectedItem = row.Item;
    }

    private DispatcherQueueTimer CreateDownloadTimer()
    {
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(220);
        timer.Tick += (_, _) => CheckBrowserDownload();
        return timer;
    }

    private void CheckBrowserDownload()
    {
        if (_activeDownload is { } row)
        {
            if (row.Transfer.Poll() is { } end)
            {
                if (end.Phase == DownloadPhase.Saved)
                {
                    UpsertDownloadHistoryEntry(new DownloadHistoryEntry
                    {
                        Id = $"wv-{row.Name}-{DateTime.UtcNow.Ticks}",
                        Name = row.Name,
                        Url = row.Transfer.RequestAddress ?? row.Source,
                        FilePath = row.Transfer.SavedPath ?? Path.Combine(GetPublicDefaultDownloadFolder(), row.Name),
                        TotalBytes = row.Transfer.Total,
                        BytesReceived = row.Transfer.Received,
                        Status = "Saved",
                        Message = "Saved",
                        IsPrivate = false,
                        TimestampUtc = DateTime.UtcNow.ToString("o"),
                    });
                }
                FinishDownload(row, end.Phase, end.Message);
            }
            else if (SelectedDownload == row && InDownloads) UpdateDownloadProgress(row);
        }

        foreach (var d in _directWebViewDownloads)
        {
            if (d.Operation is not { } op) continue;
            try
            {
                d.BytesReceived = op.BytesReceived;
                d.TotalBytes = op.TotalBytesToReceive;
                var st = op.State;
                if (st == CoreWebView2DownloadState.Completed)
                {
                    d.Status = "Saved";
                    d.Message = $"Saved to {d.FilePath}";
                    op.Dispose();
                    d.Operation = null;
                    if (!d.Persisted)
                    {
                        d.Persisted = true;
                        UpsertDownloadHistoryEntry(new DownloadHistoryEntry
                        {
                            Id = d.Id,
                            Name = d.Name,
                            Url = d.Url,
                            FilePath = d.FilePath,
                            TotalBytes = d.TotalBytes,
                            BytesReceived = d.BytesReceived,
                            Status = "Saved",
                            Message = d.Message,
                            IsPrivate = d.IsPrivate,
                            TimestampUtc = DateTime.UtcNow.ToString("o"),
                        });
                    }
                }
                else if (st == CoreWebView2DownloadState.Interrupted)
                {
                    d.Status = "Failed";
                    d.Message = "Interrupted";
                    op.Dispose();
                    d.Operation = null;
                }
            }
            catch
            {
                try { d.Operation?.Dispose(); } catch { }
                d.Operation = null;
            }
        }

        if (_segmentedDownloads is not null)
        {
            foreach (var item in _segmentedDownloads.Snapshot())
            {
                if (item.Status is SegmentedDownloadStatus.Completed or SegmentedDownloadStatus.Failed or SegmentedDownloadStatus.Cancelled)
                {
                    UpsertDownloadHistoryEntry(new DownloadHistoryEntry
                    {
                        Id = item.Id,
                        Name = item.FileName,
                        Url = item.Url,
                        FilePath = item.FinalPath,
                        TotalBytes = item.TotalBytes,
                        BytesReceived = item.BytesReceived,
                        Status = SegStatusLabel(item),
                        Message = item.Message,
                        IsPrivate = item.IsPrivate,
                        TimestampUtc = DateTime.UtcNow.ToString("o"),
                    });
                }
            }
            RefreshSegmentedDownloadRows();
        }
    }

    private void ChooseBrowserDownloadFolder()
    {
        var row = SelectedDownload!;
        _downloadPicker = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        _downloadPickerWork = ChooseBrowserDownloadFolderAsync(row, _downloadPicker);
    }

    private async Task ChooseBrowserDownloadFolderAsync(DownloadRow row, CancellationTokenSource cancellation)
    {
        row.Transfer.Message = null;
        UpdateDownloadsSurface();
        try
        {
            var folder = await DocumentPicker.PickFolderAsync(AppWindow.Id, cancellation.Token);
            if (folder is null)
            {
                row.Transfer.Message = "No folder was chosen. Choose a folder again or cancel this request.";
                return;
            }
            await row.Transfer.ChooseFolderAsync(folder, row.Name, cancellation.Token);
            UpdateDownloadRow(row);
            UpdateBrowserSurface();
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        catch (Exception ex) when (BrowserDownload.IsError(ex))
        {
            if (row.Phase == DownloadPhase.Waiting)
            {
                var message = BrowserDownload.ErrorMessage(ex, "Can't use this folder. Choose a different folder and try again.");
                if (row.Transfer.HasDestination) FinishDownload(row, DownloadPhase.Failed, message);
                else row.Transfer.Message = message;
            }
        }
        finally
        {
            _downloadPicker = null;
            cancellation.Dispose();
            UpdateDownloadsSurface();
            if (InDownloads && SelectedDownload == row)
            {
                if (BrowserDownloadChoose.IsEnabled) BrowserDownloadChoose.Focus(FocusState.Programmatic);
                else if (BrowserDownloadCancel.IsEnabled) BrowserDownloadCancel.Focus(FocusState.Programmatic);
                else row.Item.Focus(FocusState.Programmatic);
            }
        }
    }

    private void FinishDownload(DownloadRow row, DownloadPhase result, string? message)
    {
        if (_activeDownload != row || row.Phase == DownloadPhase.Finishing) return;
        _downloadTimer?.Stop();
        _downloadPicker?.Cancel();
        row.Owner = null;
        _downloadFinish = FinishDownloadAsync(row, result, message);
    }

    private async Task FinishDownloadAsync(DownloadRow row, DownloadPhase result, string? message)
    {
        var completion = row.Transfer.FinishAsync(result, message);
        UpdateDownloadRow(row);
        await completion;
        _activeDownload = null;
        UpdateDownloadRow(row);
        UpdateBrowserSurface();
    }

    private void CancelTabDownload(BrowserTab tab)
    {
        if (_activeDownload is { } row && row.Owner == tab)
            FinishDownload(row, DownloadPhase.Cancelled, "The source tab closed or its engine stopped. No file was saved.");
    }

    private Task StopBrowserDownloadsAsync()
    {
        if (_activeDownload is { } row)
            FinishDownload(row, DownloadPhase.Cancelled, "Makaw closed before the download finished.");
        _segmentedDownloads?.CancelAll();
        _downloadTimer?.Stop();
        return Task.WhenAll(_downloadPickerWork, _downloadFinish);
    }

    private void OnDownloadSelection(object sender, SelectionChangedEventArgs args) => UpdateDownloadsSurface();

    private void CancelSelectedDownload()
    {
        if (SelectedWebViewDownload is { } row)
        {
            FinishDownload(row, DownloadPhase.Cancelled, "No file was saved.");
            return;
        }
        if (SelectedSegmentedDownload is { } seg)
        {
            _segmentedDownloads?.CancelItem(seg.Id);
            RefreshSegmentedDownloadRows();
            return;
        }
        if (SelectedDirectDownload is { } direct && direct.Operation is not null)
        {
            try { direct.Operation.Cancel(); direct.Operation.Dispose(); } catch { }
            direct.Operation = null;
            direct.Status = "Cancelled";
            direct.Message = "Cancelled by user";
            RebuildDownloadListView();
        }
    }

    private void ToggleSelectedSegmentedPauseResume()
    {
        if (SelectedSegmentedDownload is not { } seg || _segmentedDownloads is null) return;
        if (seg.Status is SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Failed)
        {
            _segmentedDownloads.ResumeItem(seg.Id);
            _downloadTimer ??= CreateDownloadTimer();
            _downloadTimer.Start();
        }
        else
        {
            _segmentedDownloads.PauseItem(seg.Id);
        }
        RefreshSegmentedDownloadRows();
    }

    private void PauseAllSegmentedDownloads()
    {
        _segmentedDownloads?.PauseAll();
        RefreshSegmentedDownloadRows();
        ShowMakawToast("Paused active transfers");
    }

    private void ResumeAllSegmentedDownloads()
    {
        _segmentedDownloads?.ResumeAll();
        _downloadTimer ??= CreateDownloadTimer();
        _downloadTimer.Start();
        RefreshSegmentedDownloadRows();
        ShowMakawToast("Resumed paused transfers");
    }

    private void SyncDownloadCapComboSelection()
    {
        if (BrowserDownloadCapCombo is null) return;
        _syncingDownloadCap = true;
        var idx = Array.IndexOf(DownloadCapValuesKBps, _appSettings.DownloadBandwidthCapKBps);
        BrowserDownloadCapCombo.SelectedIndex = idx >= 0 ? idx : 0;
        _syncingDownloadCap = false;
    }

    private void OnDownloadCapChanged(object sender, SelectionChangedEventArgs args)
    {
        if (!_initialized || _syncingDownloadCap || BrowserDownloadCapCombo is null) return;
        var idx = Math.Clamp(BrowserDownloadCapCombo.SelectedIndex, 0, DownloadCapValuesKBps.Length - 1);
        var kbps = DownloadCapValuesKBps[idx];
        EnsureAppSettingsLoaded();
        _appSettings.DownloadBandwidthCapKBps = kbps;
        if (!string.IsNullOrEmpty(_profilePath))
        {
            MakawSettingsStore.Save(_profilePath, _appSettings);
        }
        _segmentedDownloads?.SetBandwidthCapKBps(kbps);
        ShowMakawToast(kbps == 0 ? "Download bandwidth: Unlimited" : $"Download cap: {kbps} KB/s");
    }

    private async Task ShowAddSegmentedDownloadDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root || _segmentedDownloads is null) return;
        _modalDialogOpen = true;
        try
        {
            var urlBox = new TextBox
            {
                Header = "HTTP / HTTPS File URL",
                PlaceholderText = "https://example.com/archive.zip",
            };
            AutomationProperties.SetAutomationId(urlBox, "SegDlUrlInput");

            var isPriv = ActiveTab?.IsPrivate == true;
            var folderBox = new TextBox
            {
                Header = isPriv ? "Save Folder (Private Vault)" : "Save Folder",
                Text = isPriv ? GetPrivateDownloadsFolder() : GetPublicDefaultDownloadFolder(),
            };
            AutomationProperties.SetAutomationId(folderBox, "SegDlFolderInput");

            var browseBtn = new Button { Content = "Browse…", VerticalAlignment = VerticalAlignment.Bottom };
            browseBtn.Click += async (_, _) =>
            {
                var picked = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token);
                if (!string.IsNullOrEmpty(picked)) folderBox.Text = picked;
            };

            EnsureAppSettingsLoaded();
            var segDefaultIdx = _appSettings.DownloadSegments switch { 2 => 1, 1 => 2, _ => 0 };
            var segCombo = new ComboBox
            {
                Header = "Parallel Range Segments",
                ItemsSource = new[] { "4 segments (Fastest)", "2 segments", "1 stream" },
                SelectedIndex = segDefaultIdx,
            };
            AutomationProperties.SetAutomationId(segCombo, "SegDlSegmentsCombo");

            var folderRow = new Grid { ColumnSpacing = 8 };
            folderRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            folderRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(folderBox, 0);
            Grid.SetColumn(browseBtn, 1);
            folderRow.Children.Add(folderBox);
            folderRow.Children.Add(browseBtn);

            var errLabel = new TextBlock { FontSize = 12, Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["SystemFillColorCriticalBrush"] };

            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = isPriv ? "Private Vault Download (Isolated)" : "Segmented Download (Multi-Range + Resume)",
                Content = new StackPanel { Spacing = 10, MinWidth = 460, Children = { urlBox, folderRow, segCombo, errLabel } },
                PrimaryButtonText = "Start Download",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dlg, "SegmentedDownloadDialog");

            SegmentedDownloadItem? started = null;
            dlg.PrimaryButtonClick += (_, args) =>
            {
                var segCount = segCombo.SelectedIndex switch { 1 => 2, 2 => 1, _ => 4 };
                try
                {
                    started = _segmentedDownloads.EnqueueAsync(urlBox.Text, folderBox.Text, maxSegments: segCount, isPrivate: isPriv).GetAwaiter().GetResult();
                }
                catch (ReaderException ex)
                {
                    errLabel.Text = ex.Message;
                    args.Cancel = true;
                }
            };

            if (await dlg.ShowAsync() == ContentDialogResult.Primary && started is not null)
            {
                if (isPriv) _downloadsVaultMode = true;
                _downloadTimer ??= CreateDownloadTimer();
                _downloadTimer.Start();
                RebuildDownloadListView(selectTag: started);
                ShowMakawToast($"Started download: {started.FileName}");
            }
        }
        catch (Exception ex) when (ex is System.Runtime.InteropServices.COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private void OnDownloadSearchOrFilterChanged(object sender, object args)
    {
        if (!_initialized || _closing || BrowserDownloadList is null) return;
        RebuildDownloadListView();
    }

    private void RebuildDownloadListView(object? selectTag = null)
    {
        if (!_downloadsPreview || _closing || BrowserDownloadList is null) return;
        EnsureDownloadHistoriesLoaded();

        var previousTag = selectTag ?? (BrowserDownloadList.SelectedItem as ListViewItem)?.Tag;
        var query = BrowserDownloadSearchBox?.Text.Trim() ?? "";
        var filterIdx = BrowserDownloadFilterCombo?.SelectedIndex ?? 0;

        bool MatchesFilter(string status, string name, string url)
        {
            if (query.Length > 0 &&
                !name.Contains(query, StringComparison.OrdinalIgnoreCase) &&
                !url.Contains(query, StringComparison.OrdinalIgnoreCase))
                return false;
            return filterIdx switch
            {
                1 => status is "Downloading" or "Queued" or "Probing" or "Merging" or "Downloading (2x)" or "Downloading (3x)" or "Downloading (4x)" or "Choose a save folder",
                2 => status == "Paused",
                3 => status is "Saved" or "Completed",
                4 => status is "Failed" or "Cancelled",
                _ => true,
            };
        }

        _segmentedRows.Clear();
        BrowserDownloadList.Items.Clear();
        ListViewItem? toSelect = null;

        void AddRowItem(object tag, string idPrefix, string name, string statusLabel, string tooltip)
        {
            var cap = new TextBlock { Text = name, TextTrimming = TextTrimming.CharacterEllipsis };
            var st = new TextBlock { Text = statusLabel, FontSize = 12, VerticalAlignment = VerticalAlignment.Center };
            var line = new Grid { ColumnSpacing = 12 };
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.Children.Add(cap);
            line.Children.Add(st);
            Grid.SetColumn(st, 1);
            var lvi = new ListViewItem { HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = line, Tag = tag };
            AutomationProperties.SetAutomationId(lvi, $"{idPrefix}{++_downloadSequence}");
            AutomationProperties.SetName(lvi, $"{name}, {statusLabel}");
            ToolTipService.SetToolTip(lvi, tooltip);
            BrowserDownloadList.Items.Add(lvi);
            if (tag is SegmentedDownloadItem seg) _segmentedRows[seg.Id] = (lvi, st);
            if (ReferenceEquals(tag, previousTag)) toSelect = lvi;
        }

        var shownIds = new HashSet<string>(StringComparer.Ordinal);

        if (!_downloadsVaultMode)
        {
            foreach (var wv in _legacyWebViewRows)
            {
                var st = PhaseLabel(wv.Phase);
                if (!MatchesFilter(st, wv.Name, wv.Source)) continue;
                AddRowItem(wv, "BrowserDownload", wv.Name, st, wv.Name);
            }
        }

        foreach (var d in _directWebViewDownloads.Where(x => x.IsPrivate == _downloadsVaultMode))
        {
            shownIds.Add(d.Id);
            if (!MatchesFilter(d.Status, d.Name, d.Url)) continue;
            AddRowItem(d, "DirectDownload", d.Name, d.Status, d.FilePath);
        }

        if (_segmentedDownloads is not null)
        {
            foreach (var seg in _segmentedDownloads.Snapshot().Where(x => x.IsPrivate == _downloadsVaultMode).Reverse())
            {
                shownIds.Add(seg.Id);
                var st = SegStatusLabel(seg);
                if (!MatchesFilter(st, seg.FileName, seg.Url)) continue;
                AddRowItem(seg, "SegDownload", seg.FileName, st, seg.Url);
            }
        }

        var persisted = _downloadsVaultMode ? _privateDownloadHistory : _publicDownloadHistory;
        foreach (var hist in persisted)
        {
            if (shownIds.Contains(hist.Id)) continue;
            if (!MatchesFilter(hist.Status, hist.Name, hist.Url)) continue;
            AddRowItem(hist, "HistDownload", hist.Name, hist.Status, hist.FilePath);
        }

        if (toSelect is not null) BrowserDownloadList.SelectedItem = toSelect;
        else if (BrowserDownloadList.Items.Count > 0) BrowserDownloadList.SelectedIndex = 0;
        UpdateDownloadsSurface();
    }

    private void RefreshSegmentedDownloadRows(string? selectId = null)
    {
        if (!_downloadsPreview || _closing || _segmentedDownloads is null) return;
        var snap = _segmentedDownloads.Snapshot();
        var anyActive = _directWebViewDownloads.Any(d => d.Status == "Downloading");
        var needRebuild = false;

        foreach (var item in snap)
        {
            if (item.Status is SegmentedDownloadStatus.Downloading or SegmentedDownloadStatus.Probing or SegmentedDownloadStatus.Merging)
                anyActive = true;

            if (item.IsPrivate != _downloadsVaultMode) continue;
            if (_segmentedRows.TryGetValue(item.Id, out var ui))
            {
                ui.Status.Text = SegStatusLabel(item);
                AutomationProperties.SetName(ui.Item, $"{item.FileName}, {ui.Status.Text}");
                if (selectId == item.Id) BrowserDownloadList.SelectedItem = ui.Item;
            }
            else
            {
                needRebuild = true;
            }
        }

        if (needRebuild)
        {
            RebuildDownloadListView();
            return;
        }

        if (!anyActive && _activeDownload is null)
        {
            _downloadTimer?.Stop();
        }
        UpdateDownloadsSurface();
    }

    private string? GetSelectedDownloadFilePath()
    {
        if (SelectedWebViewDownload is { } wv && !string.IsNullOrWhiteSpace(wv.Transfer.SavedPath))
            return wv.Transfer.SavedPath;
        if (SelectedSegmentedDownload is { } seg && !string.IsNullOrWhiteSpace(seg.FinalPath))
            return seg.FinalPath;
        if (SelectedDirectDownload is { } direct && !string.IsNullOrWhiteSpace(direct.FilePath))
            return direct.FilePath;
        if (SelectedHistoryDownload is { } hist && !string.IsNullOrWhiteSpace(hist.FilePath))
            return hist.FilePath;
        return null;
    }

    private string? GetSelectedDownloadUrl() =>
        SelectedSegmentedDownload?.Url ?? SelectedDirectDownload?.Url ?? SelectedHistoryDownload?.Url ?? SelectedWebViewDownload?.Transfer.RequestAddress ?? SelectedWebViewDownload?.Source;

    private bool CanRetrySelectedDownload() =>
        (SelectedSegmentedDownload is { } seg && seg.Status is SegmentedDownloadStatus.Failed or SegmentedDownloadStatus.Cancelled) ||
        (SelectedDirectDownload is { } direct && direct.Status is "Failed" or "Cancelled") ||
        (SelectedHistoryDownload is { } hist && hist.Status is "Failed" or "Cancelled");

    private bool CanRemoveSelectedDownloadEntry() =>
        (SelectedSegmentedDownload is { } seg && seg.Status is SegmentedDownloadStatus.Completed or SegmentedDownloadStatus.Failed or SegmentedDownloadStatus.Cancelled) ||
        (SelectedDirectDownload is { } direct && direct.Status != "Downloading") ||
        SelectedHistoryDownload is not null ||
        (SelectedWebViewDownload is { } wv && wv.Phase is DownloadPhase.Saved or DownloadPhase.Failed or DownloadPhase.Cancelled);

    private void OpenSelectedDownloadedFile()
    {
        var path = GetSelectedDownloadFilePath();
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return;
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); }
        catch (Exception ex) { ShowMakawToast($"Could not open file: {ex.Message}"); }
    }

    private void RevealSelectedDownloadedFile()
    {
        var path = GetSelectedDownloadFilePath();
        if (string.IsNullOrEmpty(path)) return;
        try
        {
            if (File.Exists(path)) Explorer.RevealFile(path);
            else if (Path.GetDirectoryName(path) is { } dir && Directory.Exists(dir))
                Process.Start(new ProcessStartInfo(dir) { UseShellExecute = true });
        }
        catch { }
    }

    private void CopySelectedDownloadUrl()
    {
        var url = GetSelectedDownloadUrl();
        if (string.IsNullOrWhiteSpace(url)) return;
        var pkg = new Windows.ApplicationModel.DataTransfer.DataPackage();
        pkg.SetText(url);
        Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(pkg);
        ShowMakawToast("Copied download URL");
    }

    private void RetrySelectedDownload()
    {
        if (SelectedSegmentedDownload is { } seg && _segmentedDownloads is not null)
        {
            _segmentedDownloads.ResumeItem(seg.Id);
            _downloadTimer ??= CreateDownloadTimer();
            _downloadTimer.Start();
            RefreshSegmentedDownloadRows();
            return;
        }
        var url = GetSelectedDownloadUrl();
        if (string.IsNullOrWhiteSpace(url) || _segmentedDownloads is null) return;
        var isPriv = SelectedHistoryDownload?.IsPrivate ?? SelectedDirectDownload?.IsPrivate ?? false;
        var folder = isPriv ? GetPrivateDownloadsFolder() : GetPublicDefaultDownloadFolder();
        try
        {
            var item = _segmentedDownloads.EnqueueAsync(url, folder, isPrivate: isPriv).GetAwaiter().GetResult();
            _downloadTimer ??= CreateDownloadTimer();
            _downloadTimer.Start();
            RebuildDownloadListView(selectTag: item);
        }
        catch (Exception ex) { ShowMakawToast(ex.Message); }
    }

    private void RemoveSelectedDownloadEntry()
    {
        EnsureDownloadHistoriesLoaded();
        if (SelectedWebViewDownload is { } wv) _legacyWebViewRows.Remove(wv);
        else if (SelectedDirectDownload is { } d)
        {
            _directWebViewDownloads.Remove(d);
            _publicDownloadHistory.RemoveAll(h => h.Id == d.Id);
            _privateDownloadHistory.RemoveAll(h => h.Id == d.Id);
        }
        else if (SelectedSegmentedDownload is { } seg)
        {
            _segmentedDownloads?.CancelItem(seg.Id);
            _publicDownloadHistory.RemoveAll(h => h.Id == seg.Id);
            _privateDownloadHistory.RemoveAll(h => h.Id == seg.Id);
        }
        else if (SelectedHistoryDownload is { } hist)
        {
            _publicDownloadHistory.Remove(hist);
            _privateDownloadHistory.Remove(hist);
        }
        SaveDownloadHistories();
        RebuildDownloadListView();
    }

    private void DeleteSelectedDownloadFromDisk()
    {
        var path = GetSelectedDownloadFilePath();
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return;
        try
        {
            File.Delete(path);
            RemoveSelectedDownloadEntry();
            ShowMakawToast($"Deleted {Path.GetFileName(path)}");
        }
        catch (Exception ex) { ShowMakawToast($"Delete failed: {ex.Message}"); }
    }

    private void ExportSelectedVaultFileToPublic()
    {
        var path = GetSelectedDownloadFilePath();
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return;
        var dest = ResolveUniqueLocalFilePath(GetPublicDefaultDownloadFolder(), Path.GetFileName(path));
        File.Copy(path, dest, overwrite: false);
        ShowMakawToast($"Exported copy to Downloads: {Path.GetFileName(dest)}");
    }

    private void ClearCompletedDownloadsHistory()
    {
        EnsureDownloadHistoriesLoaded();
        _legacyWebViewRows.RemoveAll(r => r.Phase is DownloadPhase.Saved or DownloadPhase.Failed or DownloadPhase.Cancelled);
        _directWebViewDownloads.RemoveAll(d => d.Status != "Downloading");
        if (_downloadsVaultMode)
            _privateDownloadHistory.RemoveAll(h => h.Status is "Saved" or "Completed" or "Failed" or "Cancelled");
        else
            _publicDownloadHistory.RemoveAll(h => h.Status is "Saved" or "Completed" or "Failed" or "Cancelled");
        SaveDownloadHistories();
        RebuildDownloadListView();
        ShowMakawToast("Cleared completed download history");
    }

    private static string SegStatusLabel(SegmentedDownloadItem item) => item.Status switch
    {
        SegmentedDownloadStatus.Queued => "Queued",
        SegmentedDownloadStatus.Probing => "Probing",
        SegmentedDownloadStatus.Downloading => item.SegmentCount > 1 ? $"Downloading ({item.SegmentCount}x)" : "Downloading",
        SegmentedDownloadStatus.Paused => "Paused",
        SegmentedDownloadStatus.Merging => "Merging",
        SegmentedDownloadStatus.Completed => "Saved",
        SegmentedDownloadStatus.Cancelled => "Cancelled",
        _ => "Failed",
    };

    private void UpdateDownloadRow(DownloadRow row)
    {
        row.Status.Text = PhaseLabel(row.Phase);
        AutomationProperties.SetName(row.Item, $"{row.Name}, {row.Status.Text}");
        UpdateDownloadsSurface();
    }

    private void UpdateDownloadsSurface()
    {
        if (!_downloadsPreview || _closing) return;
        var activeSegCount = _segmentedDownloads?.Snapshot().Count(i => i.Status is SegmentedDownloadStatus.Downloading or SegmentedDownloadStatus.Probing or SegmentedDownloadStatus.Merging) ?? 0;
        var activeDirectCount = _directWebViewDownloads.Count(d => d.Status == "Downloading");
        var activeTotal = (_activeDownload is null ? 0 : 1) + activeSegCount + activeDirectCount;
        BrowserDownloadLabel.Text = activeTotal == 0 ? "Downloads" : $"Downloads ({activeTotal})";
        AutomationProperties.SetName(BrowserDownloadsButton, BrowserDownloadLabel.Text);

        if (BrowserDownloadSummaryText is not null)
        {
            var totalRate = (_segmentedDownloads?.Snapshot()
                .Where(i => i.Status == SegmentedDownloadStatus.Downloading)
                .Sum(i => i.BytesPerSecond) ?? 0);
            var rateBadge = totalRate > 1024 ? $" · {totalRate / 1024.0:0.0} KB/s" : "";
            BrowserDownloadSummaryText.Text = activeTotal == 0
                ? (_downloadsVaultMode ? "Vault downloads (isolated from History/Search)" : "Ready · Public transfers")
                : $"{activeTotal} active transfer(s){rateBadge}";
        }

        var wvRow = SelectedWebViewDownload;
        var segRow = SelectedSegmentedDownload;
        var dirRow = SelectedDirectDownload;
        var histRow = SelectedHistoryDownload;
        var hasSelection = wvRow is not null || segRow is not null || dirRow is not null || histRow is not null;

        BrowserDownloadEmpty.Visibility = BrowserDownloadList.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        BrowserDownloadEmpty.Text = _downloadsVaultMode
            ? "No Vault downloads yet. Downloads started in Incognito tabs appear here."
            : "No downloads in this window yet.";
        BrowserDownloadDetails.Visibility = hasSelection ? Visibility.Visible : Visibility.Collapsed;

        if (wvRow is not null)
        {
            BrowserDownloadChoose.Visibility = wvRow.Phase == DownloadPhase.Waiting ? Visibility.Visible : Visibility.Collapsed;
            BrowserDownloadPauseResume.Visibility = Visibility.Collapsed;
            BrowserDownloadSource.Text = wvRow.Source;
            var status = PhaseLabel(wvRow.Phase);
            var text = string.IsNullOrEmpty(wvRow.Transfer.Message) ? status : $"{status} — {wvRow.Transfer.Message}";
            if (BrowserDownloadStatus.Text != text)
            {
                BrowserDownloadStatus.Text = text;
                AutomationProperties.SetName(BrowserDownloadStatus, text);
                FrameworkElementAutomationPeer.FromElement(BrowserDownloadStatus)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            }
            UpdateDownloadProgress(wvRow);
        }
        else if (segRow is not null)
        {
            BrowserDownloadChoose.Visibility = Visibility.Collapsed;
            BrowserDownloadPauseResume.Visibility = Visibility.Visible;
            BrowserDownloadPauseResume.Content = segRow.Status is SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Failed ? "Resume" : "Pause";
            BrowserDownloadSource.Text = segRow.Url;
            var status = SegStatusLabel(segRow);
            var text = string.IsNullOrEmpty(segRow.Message) ? status : $"{status} — {segRow.Message}";
            if (BrowserDownloadStatus.Text != text)
            {
                BrowserDownloadStatus.Text = text;
                AutomationProperties.SetName(BrowserDownloadStatus, text);
                FrameworkElementAutomationPeer.FromElement(BrowserDownloadStatus)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            }
            var running = segRow.Status is SegmentedDownloadStatus.Downloading or SegmentedDownloadStatus.Probing or SegmentedDownloadStatus.Merging or SegmentedDownloadStatus.Paused;
            BrowserDownloadProgress.Visibility = running ? Visibility.Visible : Visibility.Collapsed;
            BrowserDownloadProgress.IsIndeterminate = running && segRow.TotalBytes <= 0;
            if (running && segRow.TotalBytes > 0) BrowserDownloadProgress.Value = Math.Clamp(100.0 * segRow.BytesReceived / segRow.TotalBytes, 0, 100);
            var rate = segRow.BytesPerSecond > 1024 ? $" · {segRow.BytesPerSecond / 1024.0:0.0} KB/s" : "";
            var eta = segRow.EtaSeconds is { } s ? (s >= 60 ? $" · ETA {s / 60}m {s % 60}s" : $" · ETA {s}s") : "";
            var totalText = segRow.TotalBytes >= 0 ? $"{segRow.TotalBytes:N0} bytes" : "unknown size";
            BrowserDownloadBytes.Text = $"{segRow.BytesReceived:N0} of {totalText}{rate}{eta}";
            AutomationProperties.SetName(BrowserDownloadBytes, BrowserDownloadBytes.Text);
        }
        else if (dirRow is not null)
        {
            BrowserDownloadChoose.Visibility = Visibility.Collapsed;
            BrowserDownloadPauseResume.Visibility = Visibility.Collapsed;
            BrowserDownloadSource.Text = dirRow.Url;
            BrowserDownloadStatus.Text = $"{dirRow.Status} — {dirRow.Message}";
            var running = dirRow.Status == "Downloading";
            BrowserDownloadProgress.Visibility = running ? Visibility.Visible : Visibility.Collapsed;
            BrowserDownloadProgress.IsIndeterminate = running && dirRow.TotalBytes <= 0;
            if (running && dirRow.TotalBytes > 0) BrowserDownloadProgress.Value = Math.Clamp(100.0 * dirRow.BytesReceived / dirRow.TotalBytes, 0, 100);
            var totalText = dirRow.TotalBytes >= 0 ? $"{dirRow.TotalBytes:N0} bytes" : "unknown size";
            BrowserDownloadBytes.Text = $"{dirRow.BytesReceived:N0} of {totalText}";
        }
        else if (histRow is not null)
        {
            BrowserDownloadChoose.Visibility = Visibility.Collapsed;
            BrowserDownloadPauseResume.Visibility = Visibility.Collapsed;
            BrowserDownloadProgress.Visibility = Visibility.Collapsed;
            BrowserDownloadSource.Text = string.IsNullOrWhiteSpace(histRow.Url) ? histRow.FilePath : histRow.Url;
            BrowserDownloadStatus.Text = string.IsNullOrWhiteSpace(histRow.Message) ? histRow.Status : $"{histRow.Status} — {histRow.Message}";
            BrowserDownloadBytes.Text = histRow.TotalBytes > 0 ? $"{histRow.BytesReceived:N0} of {histRow.TotalBytes:N0} bytes" : $"{histRow.BytesReceived:N0} bytes";
        }
        RefreshCommands();
    }

    private void UpdateDownloadProgress(DownloadRow row)
    {
        var running = row.Phase == DownloadPhase.Transferring;
        BrowserDownloadProgress.Visibility = running ? Visibility.Visible : Visibility.Collapsed;
        BrowserDownloadProgress.IsIndeterminate = running && row.Transfer.Total <= 0;
        if (running && row.Transfer.Total > 0) BrowserDownloadProgress.Value = Math.Clamp(100.0 * row.Transfer.Received / row.Transfer.Total, 0, 100);
        var size = row.Transfer.Total >= 0 ? $"{row.Transfer.Total:N0} bytes" : "unknown size";
        var text = running ? $"{row.Transfer.Received:N0} of {size}" : row.Phase == DownloadPhase.Saved ? $"{row.Transfer.Received:N0} bytes" :
            $"Size: {size}";
        if (BrowserDownloadBytes.Text != text)
        {
            BrowserDownloadBytes.Text = text;
            AutomationProperties.SetName(BrowserDownloadBytes, text);
        }
    }

    private static string PhaseLabel(DownloadPhase phase) => phase switch
    {
        DownloadPhase.Waiting => "Choose a save folder",
        DownloadPhase.Transferring => "Downloading",
        DownloadPhase.Finishing => "Finishing",
        DownloadPhase.Saved => "Saved",
        DownloadPhase.Cancelled => "Cancelled",
        _ => "Failed",
    };
}
