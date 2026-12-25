using Makaw.Desktop.Application;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using VirtualKey = Windows.System.VirtualKey;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private const string PendingDownloadNotice = "Download waiting for approval. Open Downloads to choose a save folder.";
    private const int DownloadRowLimit = 24;
    private readonly bool _downloadsPreview;
    private readonly DownloadStageJournal? _downloadJournal;
    private SegmentedDownloadManager? _segmentedDownloads;
    private bool _showDownloads;
    private int _downloadSequence;
    private DownloadRow? _activeDownload;
    private DispatcherQueueTimer? _downloadTimer;
    private CancellationTokenSource? _downloadPicker;
    private Task _downloadPickerWork = Task.CompletedTask;
    private Task _downloadFinish = Task.CompletedTask;
    private bool InDownloads => InBrowser && _showDownloads;
    private DownloadRow? SelectedWebViewDownload => (BrowserDownloadList.SelectedItem as ListViewItem)?.Tag as DownloadRow;
    private SegmentedDownloadItem? SelectedSegmentedDownload => (BrowserDownloadList.SelectedItem as ListViewItem)?.Tag as SegmentedDownloadItem;
    private DownloadRow? SelectedDownload => SelectedWebViewDownload;

    private static readonly int[] DownloadCapValuesKBps = [0, 256, 512, 1024, 5120];
    private bool _syncingDownloadCap;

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

    private Control[] RegisterBrowserDownloadsCommands()
    {
        if (!_downloadsPreview) return [];
        EnsureAppSettingsLoaded();
        _segmentedDownloads ??= new SegmentedDownloadManager(_downloadJournal, _appSettings.DownloadBandwidthCapKBps);
        BrowserDownloadsButton.Visibility = Visibility.Visible;
        SyncDownloadCapComboSelection();
        Add("BrowserDownloads", ShowBrowserDownloads, () => InBrowser && _downloadPicker is null, VirtualKey.J);
        Add("DownloadBackToPage", () => HideBrowserDownloads(focusToolbar: true), () => InDownloads && _downloadPicker is null);
        Add("DownloadChooseFolder", ChooseBrowserDownloadFolder, () => InDownloads && _downloadPicker is null &&
            SelectedWebViewDownload?.Phase == DownloadPhase.Waiting);
        Add("DownloadPauseResume", ToggleSelectedSegmentedPauseResume, () => InDownloads &&
            SelectedSegmentedDownload?.Status is SegmentedDownloadStatus.Downloading or SegmentedDownloadStatus.Probing or SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Failed);
        Add("DownloadCancel", CancelSelectedDownload, () => InDownloads && _downloadPicker is null &&
            (SelectedWebViewDownload?.Phase is DownloadPhase.Waiting or DownloadPhase.Transferring ||
             SelectedSegmentedDownload?.Status is SegmentedDownloadStatus.Downloading or SegmentedDownloadStatus.Probing or SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Queued));
        Add("DownloadAddUrl", () => _ = ShowAddSegmentedDownloadDialogAsync(), () => InDownloads && !_modalDialogOpen);
        Add("DownloadPauseAll", PauseAllSegmentedDownloads, () => InDownloads && (_segmentedDownloads?.Snapshot().Any(i => i.Status == SegmentedDownloadStatus.Downloading) ?? false));
        Add("DownloadResumeAll", ResumeAllSegmentedDownloads, () => InDownloads && (_segmentedDownloads?.Snapshot().Any(i => i.Status is SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Failed) ?? false));
        return [BrowserDownloadsButton, BrowserDownloadBack, BrowserDownloadChoose, BrowserDownloadCancel,
                BrowserDownloadAddUrlBtn, BrowserDownloadPauseAllBtn, BrowserDownloadResumeAllBtn, BrowserDownloadPauseResume];
    }

    private void ShowBrowserDownloads()
    {
        SetBrowserDrawer(BrowserDrawerMode.Downloads);
        RefreshSegmentedDownloadRows();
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

    private (bool Offered, string Notice) BeginBrowserDownload(BrowserTab tab, BrowserDownloadRequest request)
    {
        // A response isn't consent. Never launch a picker from an engine event.
        if (!InBrowser || InDownloads || tab != ActiveTab || _downloadPicker is not null)
            return (false, "A download outside the active page was blocked.");
        if (_activeDownload is not null) return (false, "Finish or cancel the current download first.");
        try
        {
            var row = new DownloadRow(request.Name, request.Address.GetComponents(UriComponents.SchemeAndServer, UriFormat.UriEscaped),
                new BrowserDownload(request, _downloadJournal)) { Owner = tab };
            _activeDownload = row;
            AddDownloadRow(row);
            _downloadTimer ??= CreateDownloadTimer();
            _downloadTimer.Start();
            UpdateDownloadRow(row);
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
            if (row.Transfer.Poll() is { } end) FinishDownload(row, end.Phase, end.Message);
            else if (SelectedDownload == row && InDownloads) UpdateDownloadProgress(row);
        }

        if (_segmentedDownloads is not null)
        {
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
        }
    }

    private void ToggleSelectedSegmentedPauseResume()
    {
        if (SelectedSegmentedDownload is not { } seg || _segmentedDownloads is null) return;
        if (seg.Status is SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Failed)
            _segmentedDownloads.ResumeItem(seg.Id);
        else
            _segmentedDownloads.PauseItem(seg.Id);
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

            var folderBox = new TextBox
            {
                Header = "Save Folder",
                Text = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads"),
            };
            AutomationProperties.SetAutomationId(folderBox, "SegDlFolderInput");

            var browseBtn = new Button { Content = "Browse…", VerticalAlignment = VerticalAlignment.Bottom };
            browseBtn.Click += async (_, _) =>
            {
                var picked = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token);
                if (!string.IsNullOrEmpty(picked)) folderBox.Text = picked;
            };

            var segCombo = new ComboBox
            {
                Header = "Parallel Range Segments",
                ItemsSource = new[] { "4 segments (Fastest)", "2 segments", "1 stream" },
                SelectedIndex = 0,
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
                Title = "Segmented Download (Multi-Range + Resume)",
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
                    started = _segmentedDownloads.EnqueueAsync(urlBox.Text, folderBox.Text, maxSegments: segCount).GetAwaiter().GetResult();
                }
                catch (ReaderException ex)
                {
                    errLabel.Text = ex.Message;
                    args.Cancel = true;
                }
            };

            if (await dlg.ShowAsync() == ContentDialogResult.Primary && started is not null)
            {
                _downloadTimer ??= CreateDownloadTimer();
                _downloadTimer.Start();
                RefreshSegmentedDownloadRows(selectId: started.Id);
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

    private void RefreshSegmentedDownloadRows(string? selectId = null)
    {
        if (!_downloadsPreview || _closing || _segmentedDownloads is null) return;
        var snap = _segmentedDownloads.Snapshot();
        var anyActive = false;

        foreach (var item in snap)
        {
            if (item.Status is SegmentedDownloadStatus.Downloading or SegmentedDownloadStatus.Probing or SegmentedDownloadStatus.Merging)
                anyActive = true;

            if (!_segmentedRows.TryGetValue(item.Id, out var ui))
            {
                var cap = new TextBlock { Text = item.FileName, TextTrimming = TextTrimming.CharacterEllipsis };
                var st = new TextBlock();
                var line = new Grid { ColumnSpacing = 12 };
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                line.Children.Add(cap);
                line.Children.Add(st);
                Grid.SetColumn(st, 1);
                var lvItem = new ListViewItem { HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = line, Tag = item };
                AutomationProperties.SetAutomationId(lvItem, $"SegDownload{++_downloadSequence}");
                if (BrowserDownloadList.Items.Count == DownloadRowLimit) BrowserDownloadList.Items.RemoveAt(DownloadRowLimit - 1);
                BrowserDownloadList.Items.Insert(0, lvItem);
                ui = (lvItem, st);
                _segmentedRows[item.Id] = ui;
            }

            ui.Status.Text = SegStatusLabel(item);
            AutomationProperties.SetName(ui.Item, $"{item.FileName}, {ui.Status.Text}");
            if (selectId == item.Id)
            {
                BrowserDownloadList.SelectedItem = ui.Item;
            }
        }

        if (!anyActive && _activeDownload is null)
        {
            _downloadTimer?.Stop();
        }
        UpdateDownloadsSurface();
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
        var activeTotal = (_activeDownload is null ? 0 : 1) + activeSegCount;
        BrowserDownloadLabel.Text = activeTotal == 0 ? "Downloads" : $"Downloads ({activeTotal})";
        AutomationProperties.SetName(BrowserDownloadsButton, BrowserDownloadLabel.Text);

        var wvRow = SelectedWebViewDownload;
        var segRow = SelectedSegmentedDownload;
        var hasSelection = wvRow is not null || segRow is not null;

        BrowserDownloadEmpty.Visibility = BrowserDownloadList.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        BrowserDownloadDetails.Visibility = hasSelection ? Visibility.Visible : Visibility.Collapsed;

        if (wvRow is not null)
        {
            BrowserDownloadChoose.Visibility = Visibility.Visible;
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
            var totalText = segRow.TotalBytes >= 0 ? $"{segRow.TotalBytes:N0} bytes" : "unknown size";
            BrowserDownloadBytes.Text = $"{segRow.BytesReceived:N0} of {totalText}{rate}";
            AutomationProperties.SetName(BrowserDownloadBytes, BrowserDownloadBytes.Text);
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
