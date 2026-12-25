using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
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
    private readonly Dictionary<string, SftpRemoteBinding> _studioRemoteBindings = new(StringComparer.OrdinalIgnoreCase);

    private Control[] RegisterStudioSftpCommands()
    {
        if (!_unified) return [];
        Add("StudioSftpExplorer", () => _ = ShowSftpDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen,
            VirtualKey.R, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        return [StudioSftpMenu];
    }

    private sealed record SftpListRow(SftpRemoteEntry Entry)
    {
        public string Display => Entry.IsDirectory
            ? $"[DIR]   {Entry.Name}   {Entry.Permissions}   {Entry.ModifiedLabel}"
            : $"[FILE]  {Entry.Name}   {FormatByteCount(Entry.SizeBytes)}   {Entry.Permissions}   {Entry.ModifiedLabel}";
    }

    private static string FormatByteCount(long bytes) => bytes switch
    {
        < 1024 => $"{bytes} B",
        < 1024 * 1024 => $"{bytes / 1024.0:F1} KB",
        _ => $"{bytes / (1024.0 * 1024.0):F1} MB",
    };

    private async Task ShowSftpDialogAsync(SshHostEntry? initialHost = null)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        (SshHostEntry Host, string RemotePath)? pendingOpen = null;
        try
        {
            var hosts = string.IsNullOrEmpty(_profilePath)
                ? new List<SshHostEntry>()
                : TerminalEcosystem.LoadSshHosts(_profilePath).Hosts;
            if (initialHost is not null && !hosts.Any(h => h.Name.Equals(initialHost.Name, StringComparison.OrdinalIgnoreCase)))
            {
                hosts.Insert(0, initialHost);
            }

            var sftpExe = SftpService.FindSftpExecutable();
            var hostCombo = new ComboBox { Width = 380, PlaceholderText = "Select a saved SSH host" };
            hostCombo.ItemsSource = hosts.Select(h => $"{h.Name} ({h.User}@{h.Host}:{h.Port})").ToList();
            AutomationProperties.SetAutomationId(hostCombo, "SftpHostCombo");
            AutomationProperties.SetName(hostCombo, "Saved SSH host");

            var refreshButton = new Button { Content = "Connect" };
            var upButton = new Button { Content = "Up" };
            AutomationProperties.SetAutomationId(refreshButton, "SftpRefreshButton");
            AutomationProperties.SetAutomationId(upButton, "SftpUpButton");
            var hostRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            hostRow.Children.Add(hostCombo);
            hostRow.Children.Add(refreshButton);
            hostRow.Children.Add(upButton);

            var pathInput = new TextBox { Width = 540, Text = ".", PlaceholderText = "Remote path (e.g. . or /var/www)" };
            var goButton = new Button { Content = "Go" };
            AutomationProperties.SetAutomationId(pathInput, "SftpPathInput");
            AutomationProperties.SetName(pathInput, "Remote directory path");
            AutomationProperties.SetAutomationId(goButton, "SftpGoButton");
            var pathRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            pathRow.Children.Add(pathInput);
            pathRow.Children.Add(goButton);

            var pathSummary = new TextBlock
            {
                Text = sftpExe is not null
                    ? $"OpenSSH SFTP ready ({sftpExe})."
                    : "OpenSSH sftp.exe not found on this PC.",
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(pathSummary, "SftpPathSummary");

            var entryList = new ListView { Height = 230, SelectionMode = ListViewSelectionMode.Single };
            entryList.DisplayMemberPath = nameof(SftpListRow.Display);
            AutomationProperties.SetAutomationId(entryList, "SftpEntryList");
            AutomationProperties.SetName(entryList, "Remote SFTP entries");

            var openButton = new Button { Content = "Open in Editor" };
            var downloadButton = new Button { Content = "Download…" };
            var uploadButton = new Button { Content = "Upload…" };
            var deleteButton = new Button { Content = "Delete" };
            AutomationProperties.SetAutomationId(openButton, "SftpOpenButton");
            AutomationProperties.SetAutomationId(downloadButton, "SftpDownloadButton");
            AutomationProperties.SetAutomationId(uploadButton, "SftpUploadButton");
            AutomationProperties.SetAutomationId(deleteButton, "SftpDeleteButton");
            var actionRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            actionRow.Children.Add(openButton);
            actionRow.Children.Add(downloadButton);
            actionRow.Children.Add(uploadButton);
            actionRow.Children.Add(deleteButton);

            var newFolderInput = new TextBox { Width = 340, PlaceholderText = "New remote folder name" };
            var createFolderButton = new Button { Content = "Create Folder" };
            AutomationProperties.SetAutomationId(newFolderInput, "SftpNewFolderInput");
            AutomationProperties.SetName(newFolderInput, "New remote folder name");
            AutomationProperties.SetAutomationId(createFolderButton, "SftpCreateFolderButton");
            var folderRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            folderRow.Children.Add(newFolderInput);
            folderRow.Children.Add(createFolderButton);

            var statusText = new TextBlock
            {
                Text = hosts.Count == 0
                    ? "No saved SSH hosts yet. Add a host in Anvil Shell Ecosystem (Ctrl+Shift+E)."
                    : "Ready.",
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(statusText, "SftpStatus");
            AutomationProperties.SetLiveSetting(statusText, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);

            var content = new StackPanel { Spacing = 8, Width = 680 };
            content.Children.Add(hostRow);
            content.Children.Add(pathRow);
            content.Children.Add(pathSummary);
            content.Children.Add(entryList);
            content.Children.Add(actionRow);
            content.Children.Add(folderRow);
            content.Children.Add(statusText);

            ContentDialog? dialog = null;
            var currentDir = ".";
            var rows = new List<SftpListRow>();
            var busy = false;
            var deleteArmedForPath = "";

            SshHostEntry? SelectedHost() =>
                hostCombo.SelectedIndex >= 0 && hostCombo.SelectedIndex < hosts.Count ? hosts[hostCombo.SelectedIndex] : null;
            SftpRemoteEntry? SelectedEntry() =>
                entryList.SelectedItem is SftpListRow row ? row.Entry : null;

            void ResetDeleteConfirm()
            {
                deleteArmedForPath = "";
                deleteButton.Content = "Delete";
                AutomationProperties.SetName(deleteButton, "Delete");
            }

            void ApplyEnabled()
            {
                var hasHost = SelectedHost() is not null;
                var entry = SelectedEntry();
                hostCombo.IsEnabled = !busy && hosts.Count > 0;
                refreshButton.IsEnabled = !busy && hasHost;
                upButton.IsEnabled = !busy && hasHost;
                pathInput.IsEnabled = !busy && hasHost;
                goButton.IsEnabled = !busy && hasHost;
                openButton.IsEnabled = !busy && hasHost && entry is not null;
                downloadButton.IsEnabled = !busy && hasHost && entry is { IsDirectory: false };
                uploadButton.IsEnabled = !busy && hasHost;
                deleteButton.IsEnabled = !busy && hasHost && entry is not null;
                newFolderInput.IsEnabled = !busy && hasHost;
                createFolderButton.IsEnabled = !busy && hasHost;
            }

            void SetBusy(bool value)
            {
                busy = value;
                if (value) ResetDeleteConfirm();
                ApplyEnabled();
            }

            async Task RefreshDirectoryAsync(string targetDir)
            {
                if (SelectedHost() is not { } host || busy) return;
                SetBusy(true);
                statusText.Text = $"Listing {host.Name}:{targetDir}…";
                try
                {
                    var result = await SftpService.ListDirectoryAsync(host, targetDir, _profilePath, _lifetime.Token);
                    if (!result.Success || result.Value is null)
                    {
                        rows = [];
                        entryList.ItemsSource = null;
                        statusText.Text = result.Summary;
                        return;
                    }

                    currentDir = result.Value.ResolvedPath;
                    pathInput.Text = currentDir;
                    pathSummary.Text = $"{host.User}@{host.Host}:{currentDir} ({result.Value.Entries.Count} items)";
                    rows = result.Value.Entries.Select(e => new SftpListRow(e)).ToList();
                    entryList.ItemsSource = rows;
                    if (rows.Count > 0) entryList.SelectedIndex = 0;
                    statusText.Text = $"Loaded {rows.Count} item(s) from {currentDir}.";
                }
                catch (OperationCanceledException) { statusText.Text = "Cancelled."; }
                finally
                {
                    SetBusy(false);
                }
            }

            void OpenSelectedEntry()
            {
                if (busy || SelectedHost() is not { } host || SelectedEntry() is not { } entry) return;
                if (entry.IsDirectory)
                {
                    _ = RefreshDirectoryAsync(entry.FullPath);
                    return;
                }
                if (FileExclusionFilter.ShouldExclude(entry.FullPath))
                {
                    statusText.Text = $"Blocked: '{entry.Name}' is a protected credential or metadata file.";
                    return;
                }
                if (!StudioText.Supports(entry.FullPath))
                {
                    statusText.Text = $"'{entry.Name}' is not a supported text/code file. Use Download… instead.";
                    return;
                }
                if (entry.SizeBytes > StudioText.ByteLimit)
                {
                    statusText.Text = $"'{entry.Name}' exceeds the {StudioText.ByteLimit / 1024} KiB editor limit. Use Download… instead.";
                    return;
                }
                pendingOpen = (host, entry.FullPath);
                dialog?.Hide();
            }

            hostCombo.SelectionChanged += (_, _) =>
            {
                ResetDeleteConfirm();
                currentDir = ".";
                pathInput.Text = ".";
                ApplyEnabled();
            };
            entryList.SelectionChanged += (_, _) =>
            {
                ResetDeleteConfirm();
                ApplyEnabled();
            };
            entryList.DoubleTapped += (_, args) =>
            {
                if (args.OriginalSource is FrameworkElement { DataContext: SftpListRow })
                {
                    OpenSelectedEntry();
                }
            };
            pathInput.KeyDown += (_, args) =>
            {
                if (args.Key == VirtualKey.Enter)
                {
                    args.Handled = true;
                    _ = RefreshDirectoryAsync(pathInput.Text);
                }
            };
            refreshButton.Click += (_, _) => _ = RefreshDirectoryAsync(pathInput.Text);
            goButton.Click += (_, _) => _ = RefreshDirectoryAsync(pathInput.Text);
            upButton.Click += (_, _) => _ = RefreshDirectoryAsync(SftpService.ParentPosix(currentDir));
            openButton.Click += (_, _) => OpenSelectedEntry();

            downloadButton.Click += async (_, _) =>
            {
                if (busy || SelectedHost() is not { } host || SelectedEntry() is not { IsDirectory: false } entry) return;
                if (FileExclusionFilter.ShouldExclude(entry.FullPath))
                {
                    statusText.Text = $"Blocked: '{entry.Name}' is a protected credential or metadata file.";
                    return;
                }
                string? destFolder;
                try { destFolder = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token); }
                catch (Exception ex) when (ex is COMException or UnauthorizedAccessException or OperationCanceledException)
                {
                    statusText.Text = "Folder picker was cancelled or unavailable.";
                    return;
                }
                if (destFolder is null) { statusText.Text = "Download cancelled."; return; }
                SetBusy(true);
                statusText.Text = $"Downloading {entry.Name}…";
                try
                {
                    var res = await SftpService.DownloadFileAsync(host, entry.FullPath, destFolder, _profilePath, _lifetime.Token);
                    statusText.Text = res.Success ? $"Downloaded to {res.Value}" : res.Summary;
                }
                catch (OperationCanceledException) { statusText.Text = "Download cancelled."; }
                finally { SetBusy(false); }
            };

            uploadButton.Click += async (_, _) =>
            {
                if (busy || SelectedHost() is not { } host) return;
                string? localFile;
                try { localFile = await DocumentPicker.PickAnyFileAsync(AppWindow.Id, _lifetime.Token); }
                catch (Exception ex) when (ex is COMException or UnauthorizedAccessException or OperationCanceledException)
                {
                    statusText.Text = "File picker was cancelled or unavailable.";
                    return;
                }
                if (localFile is null) { statusText.Text = "Upload cancelled."; return; }
                SetBusy(true);
                statusText.Text = $"Uploading {Path.GetFileName(localFile)}…";
                var uploaded = false;
                try
                {
                    var res = await SftpService.UploadFileAsync(host, localFile, currentDir, _profilePath, _lifetime.Token);
                    statusText.Text = res.Success ? $"Uploaded {res.Value}." : res.Summary;
                    uploaded = res.Success;
                }
                catch (OperationCanceledException) { statusText.Text = "Upload cancelled."; }
                finally { SetBusy(false); }
                if (uploaded) await RefreshDirectoryAsync(currentDir);
            };

            createFolderButton.Click += async (_, _) =>
            {
                if (busy || SelectedHost() is not { } host) return;
                var folderName = newFolderInput.Text.Trim();
                SetBusy(true);
                statusText.Text = $"Creating folder '{folderName}'…";
                var created = false;
                try
                {
                    var res = await SftpService.CreateDirectoryAsync(host, currentDir, folderName, _profilePath, _lifetime.Token);
                    statusText.Text = res.Success ? $"Created folder {res.Value}." : res.Summary;
                    if (res.Success) newFolderInput.Text = "";
                    created = res.Success;
                }
                catch (OperationCanceledException) { statusText.Text = "Cancelled."; }
                finally { SetBusy(false); }
                if (created) await RefreshDirectoryAsync(currentDir);
            };

            deleteButton.Click += async (_, _) =>
            {
                if (busy || SelectedHost() is not { } host || SelectedEntry() is not { } entry) return;
                if (!string.Equals(deleteArmedForPath, entry.FullPath, StringComparison.Ordinal))
                {
                    deleteArmedForPath = entry.FullPath;
                    deleteButton.Content = "Confirm Delete";
                    AutomationProperties.SetName(deleteButton, "Confirm Delete");
                    statusText.Text = $"Press Confirm Delete to remove {entry.Name} ({(entry.IsDirectory ? "folder" : "file")}).";
                    return;
                }

                ResetDeleteConfirm();
                SetBusy(true);
                statusText.Text = $"Deleting {entry.Name}…";
                var deleted = false;
                try
                {
                    var res = await SftpService.DeleteEntryAsync(host, entry.FullPath, entry.IsDirectory, _profilePath, _lifetime.Token);
                    statusText.Text = res.Success ? $"Deleted {entry.Name}." : res.Summary;
                    deleted = res.Success;
                }
                catch (OperationCanceledException) { statusText.Text = "Cancelled."; }
                finally { SetBusy(false); }
                if (deleted) await RefreshDirectoryAsync(currentDir);
            };

            var createdDialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Anvil Remote SFTP Files",
                Content = content,
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(createdDialog, "SftpDialog");
            dialog = createdDialog;

            if (hosts.Count > 0)
            {
                var idx = initialHost is not null
                    ? hosts.FindIndex(h => h.Name.Equals(initialHost.Name, StringComparison.OrdinalIgnoreCase))
                    : 0;
                hostCombo.SelectedIndex = idx >= 0 ? idx : 0;
            }
            ApplyEnabled();
            if (SelectedHost() is not null) _ = RefreshDirectoryAsync(".");

            await createdDialog.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException)
        {
            Debug.WriteLine($"SFTP dialog: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
        finally
        {
            _modalDialogOpen = false;
        }

        if (pendingOpen is { } target && !_closing)
        {
            OpenRemoteSftpFile(target.Host, target.RemotePath, reload: false);
        }
    }

    private void OpenRemoteSftpFile(SshHostEntry host, string remotePath, bool reload)
    {
        if (!_unified || _closing) return;
        if (_panel != ShellPanel.Studio) ShowPanel(ShellPanel.Studio);
        var opened = false;
        StartWork(async token =>
        {
            try
            {
                StudioMessageText(reload ? $"Reloading {remotePath}…" : $"Opening {remotePath} from {host.Name}…");
                var res = await SftpService.ReadTextFileAsync(host, remotePath, _profilePath, token);
                token.ThrowIfCancellationRequested();
                if (!res.Success || res.Value is null)
                {
                    StudioMessageText($"SFTP open failed: {res.Summary}");
                    return;
                }

                var document = res.Value.Document;
                var binding = res.Value.Binding;
                _studioRemoteBindings[document.Path] = binding;

                var existing = _studioTabs.Find(t => string.Equals(t.Document.Path, document.Path, StringComparison.OrdinalIgnoreCase));
                if (existing is not null)
                {
                    if (reload && existing.IsDirty && !await CanLeaveSingleTabDraftAsync(existing, "reload this remote file")) return;
                    existing.Document = document;
                    existing.Remote = binding;
                    if (reload || !existing.IsDirty) existing.Draft = document.Text.Value;
                    UpdateStudioTabHeader(existing);
                    _changingStudioTabs = true;
                    StudioTabStrip.SelectedItem = existing.Item;
                    _changingStudioTabs = false;
                    _studio.SetDocument(existing.Document);
                    _studio.Edit(existing.Draft);
                }
                else
                {
                    var header = new TextBlock { Text = $"[{host.Name}] {Path.GetFileName(remotePath)}", MaxWidth = 170, TextTrimming = TextTrimming.CharacterEllipsis };
                    var item = new TabViewItem { Header = header, IsClosable = true };
                    AutomationProperties.SetAutomationId(item, $"StudioTab{++_studioTabSequence}");
                    ToolTipService.SetToolTip(item, $"{host.User}@{host.Host}:{remotePath}");
                    var tab = new StudioTab(document, item, header) { Remote = binding };
                    UpdateStudioTabHeader(tab);
                    _studioTabs.Add(tab);
                    _changingStudioTabs = true;
                    StudioTabStrip.TabItems.Add(item);
                    StudioTabStrip.SelectedItem = item;
                    _changingStudioTabs = false;
                    _studio.SetDocument(document);
                }

                RenderStudioDocument();
                RefreshHomeDashboard();
                StudioMessageText(reload
                    ? $"Reloaded remote {remotePath} from {host.Name}."
                    : $"Opened remote {remotePath} from {host.Name}. Ctrl+S uploads changes.");
                opened = true;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException or StudioException)
            {
                StudioMessageText($"SFTP open failed: {ex.Message}");
            }
        }, () =>
        {
            if (opened || reload) FocusStudioEditor();
        });
    }
}
