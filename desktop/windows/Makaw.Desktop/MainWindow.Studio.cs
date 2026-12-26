using System.Runtime.InteropServices;
using Makaw.Desktop.Application;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private readonly StudioWorkspace _studio = new();
    private readonly List<StudioTab> _studioTabs = [];
    private readonly bool _studioPreview;
    private bool _studioExplorerVisible = true;
    private bool _studioAssigning;
    private bool _changingStudioTabs;
    private bool _studioClosePrompt;
    private double _studioExplorerWidth = 264;
    private bool _studioExplorerOnRight;
    private double _studioRightPaneWidth = 380;
    private int _studioTabSequence;

    private bool InStudio => _studioPreview && _panel == ShellPanel.Studio;
    private bool StudioModalOrWork => _studioClosePrompt || (InStudio && _working);
    private bool CanUseStudio => InStudio && CanWork && !_studioClosePrompt;
    private StudioEntry? StudioSelection => StudioProjectList.SelectedItem as StudioEntry;
    private bool HasAnyDirtyStudioTab => _studio.IsDirty || _studioTabs.Any(t => t.IsDirty);

    private sealed class StudioTab(StudioDocument document, TabViewItem item, TextBlock header)
    {
        internal StudioDocument Document { get; set; } = document;
        internal string Draft { get; set; } = document.Text.Value;
        internal TabViewItem Item { get; } = item;
        internal TextBlock Header { get; } = header;
        internal SftpRemoteBinding? Remote { get; set; }
        internal bool IsDirty => Draft != Document.Text.Value;
    }

    private StudioTab? ActiveStudioTab => StudioTabStrip.SelectedItem is TabViewItem item
        ? _studioTabs.Find(t => t.Item == item) : null;

    private sealed record StudioEntry(FolderEntry Entry)
    {
        public string Name => Entry.Name;
        public bool CanOpen => Entry.IsDirectory || StudioText.Supports(Entry.Path);
        public string Kind => Entry.IsDirectory ? "Folder" : CanOpen ? "Text" : "Not editable";
    }

    private Control[] RegisterStudioCommands()
    {
        if (_unified) StudioTabStrip.Visibility = Visibility.Visible;
        StudioNavigation.Visibility = _studioPreview ? Visibility.Visible : Visibility.Collapsed;
        Add("Studio", ShowStudio, () => _studioPreview && _initialized && !_closing && !_studioClosePrompt, VirtualKey.Number5);
        Add("StudioProject", PickStudioProject, () => CanUseStudio, VirtualKey.O, VirtualKeyModifiers.Control | VirtualKeyModifiers.Menu);
        Add("StudioOpenSingleFile", () => _ = PickAndOpenStudioFileAsync(), () => _unified && CanUseStudio && !_modalDialogOpen);
        Add("StudioSaveAs", () => _ = SaveStudioFileAsAsync(), () => _unified && CanUseStudio && _studio.Document is not null && !_modalDialogOpen);
        Add("StudioSaveAll", () => _ = SaveAllStudioFilesAsync(), () => _unified && CanUseStudio && _studioTabs.Any(t => t.IsDirty));
        Add("StudioCloseOtherTabs", CloseOtherStudioTabs, () => _unified && CanUseStudio && _studioTabs.Count > 1);
        Add("StudioCloseAllTabs", () => _ = CloseAllStudioTabsAsync(), () => _unified && CanUseStudio && _studioTabs.Count > 0);
        Add("StudioCloseProject", () => _ = CloseStudioProjectAsync(), () => _unified && CanUseStudio && _studio.Project is not null);
        Add("StudioRevealActiveFile", () => { if (_studio.Document is { } d) Explorer.RevealFile(d.Path); }, () => _unified && InStudio && _studio.Document is not null);
        Add("StudioCopyActivePath", CopyActiveStudioFilePath, () => _unified && InStudio && _studio.Document is not null);
        Add("StudioParent", () =>
        {
            if (_studio.Folder is { Parent: { } parent } folder) ReadStudioFolder(parent, folder.Path);
        }, () => CanUseStudio && _studio.Folder?.Parent is not null);
        Add("StudioRefresh", () =>
        {
            if (_studio.Folder is { } folder) ReadStudioFolder(folder.Path, StudioSelection?.Entry.Path);
        }, () => CanUseStudio && _studio.Folder is not null);
        Add("StudioOpenItem", OpenStudioItem, () => CanUseStudio && StudioSelection?.CanOpen == true);
        Add("StudioSave", SaveStudioFile, () => CanUseStudio && _studio.IsDirty, VirtualKey.S, shortcutContext: StudioEditorFocused);
        Add("StudioReload", () =>
        {
            if (_studio.Document is { } doc && _studioRemoteBindings.TryGetValue(doc.Path, out var remote))
                OpenRemoteSftpFile(remote.Host, remote.RemotePath, reload: true);
            else if (_studio.Document is { } localDoc)
                OpenStudioFile(localDoc.Path, reload: true);
        }, () => CanUseStudio && _studio.Document is not null);
        Add("StudioClose", CloseStudioFile, () => CanUseStudio && _studio.Document is not null);
        Add("StudioWrapToggle", ToggleStudioWordWrap, () => _unified && InStudio);
        return [StudioNavigation, StudioProjectMenu, StudioSaveMenu, StudioReloadMenu, StudioCloseMenu, StudioWrapMenu,
            StudioChoose, StudioSave, StudioWrapStatusButton, StudioParent, StudioRefresh, StudioOpenSelected];
    }

    private bool _studioWordWrap;

    private void ToggleStudioWordWrap()
    {
        _studioWordWrap = !_studioWordWrap;
        StudioEditor.TextWrapping = _studioWordWrap ? TextWrapping.Wrap : TextWrapping.NoWrap;
        var label = _studioWordWrap ? "Wrap: On" : "Wrap: Off";
        StudioWrapStatusButton.Content = label;
        StudioWrapMenu.Text = _studioWordWrap ? "Word Wrap: On" : "Word Wrap: Off";
        SyncStudioMonacoOptions();
    }

    private static string LanguageForPath(string path) => StudioCodeLanguage.Resolve(path).DisplayName;

    private void ShowStudio()
    {
        _terminalStandaloneMode = false;
        _terminalMaximized = false;
        ShowPanel(ShellPanel.Studio);
        ApplyTerminalLayout();
        UpdateTitleNavigation();
        FocusStudioEditor();
    }

    private bool StudioEditorFocused()
    {
        if (!InStudio || Root.XamlRoot is not { } root) return false;
        for (var element = FocusManager.GetFocusedElement(root) as DependencyObject; element is not null; element = VisualTreeHelper.GetParent(element))
        {
            if (element == StudioEditor || element == StudioMonacoWebView) return true;
        }
        return false;
    }

    private void FocusStudioEditor()
    {
        if (!InStudio) return;
        if (_studio.Document is not null)
        {
            if (StudioMonacoActive && StudioMonacoWebView.Focus(FocusState.Programmatic)) return;
            if (StudioEditor.Focus(FocusState.Programmatic)) return;
        }
        FocusStudioExplorer();
    }

    private void FocusStudioExplorer()
    {
        if (!InStudio) return;
        if (StudioSelection is { } selected) StudioProjectList.ScrollIntoView(selected);
        if (_studio.Folder?.Entries.Count > 0 && StudioProjectList.Focus(FocusState.Programmatic)) return;
        StudioChoose.Focus(FocusState.Programmatic);
    }

    private void PickStudioProject()
    {
        var previous = Root.XamlRoot is { } root ? FocusManager.GetFocusedElement(root) as Control : null;
        var changed = false;
        StartWork(async token =>
        {
            try
            {
                var path = await DocumentPicker.PickFolderAsync(AppWindow.Id, token);
                if (path is null) return;
                var listing = await Task.Run(() => ProjectDisk.OpenProject(path, token), token);
                token.ThrowIfCancellationRequested();
                if (listing.Project == _studio.Project) return;
                if (!await CanLeaveStudioDraftAsync("open another project")) return;
                token.ThrowIfCancellationRequested();
                ClearStudioTabs();
                StopStudioPreview();
                _studio.SetProject(listing);
                OnStudioProjectChangedForIde();
                RenderTerminalState();
                ApplyStudioFolder(listing.Folder, null);
                RenderStudioDocument();
                RefreshHomeDashboard();
                _ = RefreshStudioGitAsync();
                StudioMessageText("Project opened. Select a file in Explorer or open Terminal.");
                changed = true;
            }
            catch (Exception ex) when (IsStudioError(ex)) { ReportStudioError(ex, "open the project"); }
        }, () =>
        {
            if (changed) FocusStudioExplorer();
            else if (InStudio) RestorePickerFocus(previous, _studio.Document is not null ? StudioEditor : StudioChoose);
        });
    }

    private void ReadStudioFolder(string path, string? select)
    {
        if (_studio.Project is not { } project) return;
        StartWork(async token =>
        {
            try
            {
                var folder = await Task.Run(() => ProjectDisk.ReadFolder(project, path, token), token);
                token.ThrowIfCancellationRequested();
                ApplyStudioFolder(folder, select);
            }
            catch (Exception ex) when (IsStudioError(ex)) { ReportStudioError(ex, "read the folder"); }
        }, FocusStudioExplorer);
    }

    private void ApplyStudioFolder(FolderListing folder, string? select)
    {
        _studio.SetFolder(folder);
        var rows = folder.Entries.Select(item => new StudioEntry(item)).ToArray();
        var relative = Path.GetRelativePath(folder.Root, folder.Path);
        StudioFolderPath.Text = relative == "." ? "Project root" : relative;
        ToolTipService.SetToolTip(StudioFolderPath, folder.Path);
        StudioProjectRoot.Text = folder.Root;
        ToolTipService.SetToolTip(StudioProjectRoot, folder.Root);
        StudioProjectList.ItemsSource = rows;
        StudioProjectList.SelectedItem = rows.FirstOrDefault(row => row.Entry.Path == select);
        StudioListingHint.Text = folder.IsPartial ? $"{rows.Length} items · partial listing" : rows.Length == 0 ? "This folder has no visible items." : $"{rows.Length} items";
    }

    private void OpenStudioItem()
    {
        if (StudioSelection is not { } selected) return;
        if (selected.Entry.IsDirectory) ReadStudioFolder(selected.Entry.Path, null);
        else if (_unified && _studioTabs.Find(t => string.Equals(t.Document.Path, selected.Entry.Path, StringComparison.OrdinalIgnoreCase)) is { } existingTab)
        {
            StudioTabStrip.SelectedItem = existingTab.Item;
            FocusStudioEditor();
        }
        else if (!_unified && _studio.Document?.Path == selected.Entry.Path) FocusStudioEditor();
        else OpenStudioFile(selected.Entry.Path, reload: false);
    }

    private void OpenStudioFile(string path, bool reload, int? selectOffset = null, int selectLength = 0)
    {
        if (_studio.Project is not { } project) return;
        var selectedBefore = StudioSelection;
        var opened = false;
        StartWork(async token =>
        {
            try
            {
                var document = await Task.Run(() => ProjectDisk.ReadFile(project, path, token), token);
                token.ThrowIfCancellationRequested();

                if (_unified)
                {
                    var existing = _studioTabs.Find(t => string.Equals(t.Document.Path, document.Path, StringComparison.OrdinalIgnoreCase));
                    if (existing is not null)
                    {
                        if (reload && existing.IsDirty && !await CanLeaveSingleTabDraftAsync(existing, "reload this file from disk")) return;
                        existing.Document = document;
                        if (reload) existing.Draft = document.Text.Value;
                        UpdateStudioTabHeader(existing);
                        _changingStudioTabs = true;
                        StudioTabStrip.SelectedItem = existing.Item;
                        _changingStudioTabs = false;
                        _studio.SetDocument(existing.Document);
                        _studio.Edit(existing.Draft);
                    }
                    else
                    {
                        var header = new TextBlock { Text = Path.GetFileName(document.Path), MaxWidth = 150, TextTrimming = TextTrimming.CharacterEllipsis };
                        var item = new TabViewItem { Header = header, IsClosable = true };
                        AutomationProperties.SetAutomationId(item, $"StudioTab{++_studioTabSequence}");
                        ToolTipService.SetToolTip(item, document.Path);
                        var tab = new StudioTab(document, item, header);
                        _studioTabs.Add(tab);
                        _changingStudioTabs = true;
                        StudioTabStrip.TabItems.Add(item);
                        StudioTabStrip.SelectedItem = item;
                        _changingStudioTabs = false;
                        _studio.SetDocument(document);
                    }
                    RenderStudioDocument();
                    RefreshHomeDashboard();
                    StudioMessageText(reload ? "Reloaded from disk." : $"Opened {Path.GetFileName(document.Path)}.");
                    opened = true;
                }
                else
                {
                    if (!await CanLeaveStudioDraftAsync(reload ? "reload this file from disk" : "open another file")) return;
                    token.ThrowIfCancellationRequested();
                    _studio.SetDocument(document);
                    RenderStudioDocument();
                    StudioMessageText(reload ? "Reloaded the on-disk text." : "Opened for editing. Use Save to update the file.");
                    opened = true;
                }
            }
            catch (Exception ex) when (IsStudioError(ex)) { ReportStudioError(ex, reload ? "reload the file" : "open the file"); }
        }, () =>
        {
            if (opened || reload)
            {
                FocusStudioEditor();
                if (selectOffset is { } off && StudioEditor.Text is { } editorText)
                {
                    var mapped = MapNormalizedToTarget(editorText, off);
                    var len = Math.Clamp(selectLength, 0, Math.Max(0, editorText.Length - mapped));
                    StudioEditor.Select(mapped, len);
                    RevealOffsetInMonaco(off, selectLength);
                }
            }
            else if (InStudio) { StudioProjectList.SelectedItem = selectedBefore; FocusStudioExplorer(); }
        });
    }

    private void SaveStudioFile()
    {
        if (_studio.Document is not { } original) return;
        if (_studioRemoteBindings.TryGetValue(original.Path, out var remote))
        {
            var remoteDraft = _studio.Draft;
            StartWork(async token =>
            {
                try
                {
                    StudioMessageText($"Uploading {remote.RemotePath} to {remote.Host.Name}…");
                    var res = await SftpService.WriteTextFileAsync(remote, original, remoteDraft, _profilePath, token);
                    if (!res.Success || res.Value is null)
                    {
                        StudioMessageText($"Upload failed: {res.Summary}. Your draft is still open.");
                        return;
                    }
                    var updated = res.Value;
                    _studio.SetDocument(updated);
                    if (ActiveStudioTab is { } tab && string.Equals(tab.Document.Path, updated.Path, StringComparison.OrdinalIgnoreCase))
                    {
                        tab.Document = updated;
                        tab.Draft = updated.Text.Value;
                        UpdateStudioTabHeader(tab);
                    }
                    UpdateStudioEditorState();
                    RefreshHomeDashboard();
                    StudioMessageText($"Uploaded {remote.RemotePath} to {remote.Host.Name}.");
                }
                catch (Exception ex) when (IsStudioError(ex)) { ReportStudioError(ex, "upload the remote file"); }
            }, FocusStudioEditor);
            return;
        }
        if (_studio.Project is not { } project) return;
        var draft = _studio.Draft;
        StartWork(async token =>
        {
            try
            {
                StudioMessageText("Saving…");
                var updated = await Task.Run(() => ProjectDisk.Save(project, original, draft, token), token);
                // Keep the control, selection, and undo buffer intact across Save.
                _studio.SetDocument(updated);
                if (ActiveStudioTab is { } tab && string.Equals(tab.Document.Path, updated.Path, StringComparison.OrdinalIgnoreCase))
                {
                    tab.Document = updated;
                    tab.Draft = updated.Text.Value;
                    UpdateStudioTabHeader(tab);
                }
                UpdateStudioEditorState();
                RefreshHomeDashboard();
                NotifyStudioPreviewFileSaved();
                OnStudioDocumentSavedForIde(updated);
                _ = RefreshStudioGitAsync();
                StudioMessageText($"Saved {Path.GetFileName(updated.Path)}.");
            }
            catch (Exception ex) when (IsStudioError(ex)) { ReportStudioError(ex, "save the file"); }
        }, FocusStudioEditor);
    }

    private void CloseStudioFile()
    {
        if (_unified && ActiveStudioTab is { } tab)
        {
            CloseSpecificStudioTab(tab);
            return;
        }
        var closed = false;
        StartWork(async token =>
        {
            if (!await CanLeaveStudioDraftAsync("close this file")) return;
            token.ThrowIfCancellationRequested();
            _studio.SetDocument(null);
            RenderStudioDocument();
            StudioMessageText("File closed.");
            closed = true;
        }, () => { if (closed) FocusStudioExplorer(); else FocusStudioEditor(); });
    }

    private void CloseSpecificStudioTab(StudioTab tab)
    {
        StartWork(async token =>
        {
            if (!await CanLeaveSingleTabDraftAsync(tab, "close this tab")) return;
            token.ThrowIfCancellationRequested();
            var idx = _studioTabs.IndexOf(tab);
            if (idx < 0) return;
            _changingStudioTabs = true;
            _studioTabs.RemoveAt(idx);
            StudioTabStrip.TabItems.Remove(tab.Item);
            if (_studioTabs.Count > 0)
            {
                var next = _studioTabs[Math.Min(idx, _studioTabs.Count - 1)];
                StudioTabStrip.SelectedItem = next.Item;
                _studio.SetDocument(next.Document);
                _studio.Edit(next.Draft);
            }
            else
            {
                _studio.SetDocument(null);
            }
            _changingStudioTabs = false;
            _studioRemoteBindings.Remove(tab.Document.Path);
            CloseDocumentInMonaco(tab.Document.Path);
            OnStudioDocumentClosedForIde(tab.Document.Path);
            RenderStudioDocument();
            RefreshHomeDashboard();
        }, FocusStudioEditor);
    }

    private void OnStudioTabSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_changingStudioTabs || !_unified || ActiveStudioTab is not { } tab) return;
        _studio.SetDocument(tab.Document);
        _studio.Edit(tab.Draft);
        RenderStudioDocument();
        FocusStudioEditor();
    }

    private void OnStudioTabCloseRequested(TabView sender, TabViewTabCloseRequestedEventArgs args)
    {
        if (_studioTabs.Find(t => t.Item == args.Tab) is { } tab) CloseSpecificStudioTab(tab);
    }

    private void ClearStudioTabs()
    {
        _changingStudioTabs = true;
        _studioTabs.Clear();
        StudioTabStrip.TabItems.Clear();
        _changingStudioTabs = false;
        _studioRemoteBindings.Clear();
        ClearAllDocumentsInMonaco();
    }

    private async Task PickAndOpenStudioFileAsync()
    {
        if (!_unified || !CanUseStudio || _modalDialogOpen) return;
        try
        {
            var picked = await DocumentPicker.PickAnyFileAsync(AppWindow.Id, _lifetime.Token);
            if (string.IsNullOrWhiteSpace(picked)) return;
            await OpenStandaloneStudioFileAsync(picked);
        }
        catch (Exception ex) when (IsStudioError(ex)) { ReportStudioError(ex, "open the file"); }
    }

    private async Task OpenStandaloneStudioFileAsync(string path)
    {
        if (FileExclusionFilter.ShouldExclude(path) || !StudioText.Supports(path))
        {
            StudioMessageText("This file is excluded or uses a binary format that Anvil cannot edit.");
            return;
        }
        var parentDir = Path.GetDirectoryName(path);
        if (string.IsNullOrWhiteSpace(parentDir)) return;

        var insideCurrentProject = _studio.Project is { } proj &&
            path.StartsWith(proj.Root.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);

        if (!insideCurrentProject)
        {
            if (_studio.Project is not null && !await CanLeaveStudioDraftAsync("open a file outside the current project"))
                return;
            var listing = await Task.Run(() => ProjectDisk.OpenProject(parentDir, _lifetime.Token), _lifetime.Token);
            ClearStudioTabs();
            StopStudioPreview();
            _studio.SetProject(listing);
            OnStudioProjectChangedForIde();
            RenderTerminalState();
            ApplyStudioFolder(listing.Folder, path);
            _ = RefreshStudioGitAsync();
        }
        OpenStudioFile(path, reload: false);
    }

    private async Task SaveStudioFileAsAsync()
    {
        if (!_unified || _studio.Document is not { } original) return;
        var currentName = Path.GetFileName(original.Path);
        var stem = Path.GetFileNameWithoutExtension(currentName);
        if (string.IsNullOrEmpty(stem)) stem = currentName;
        var ext = Path.GetExtension(currentName);
        if (string.IsNullOrEmpty(ext)) ext = ".txt";

        var standardChoices = new (string Label, string Ext)[]
        {
            ("Python Script (.py)", ".py"),
            ("Bash / Shell Script (.sh)", ".sh"),
            ("JavaScript (.js)", ".js"),
            ("TypeScript (.ts)", ".ts"),
            ("C# Source (.cs)", ".cs"),
            ("JSON (.json)", ".json"),
            ("Markdown (.md)", ".md"),
            ("Plain Text (.txt)", ".txt"),
            ("HTML Document (.html)", ".html"),
            ("CSS Stylesheet (.css)", ".css"),
            ("PowerShell Script (.ps1)", ".ps1"),
            ("YAML (.yaml)", ".yaml"),
        };
        var choices = new List<(string Label, string Ext)>(standardChoices.Length + 1);
        var matchingCurrent = standardChoices.FirstOrDefault(c => string.Equals(c.Ext, ext, StringComparison.OrdinalIgnoreCase));
        if (!string.IsNullOrEmpty(matchingCurrent.Ext))
            choices.Add(matchingCurrent);
        else
            choices.Add(($"{ext.TrimStart('.').ToUpperInvariant()} File ({ext})", ext));
        foreach (var item in standardChoices)
        {
            if (!choices.Any(c => string.Equals(c.Ext, item.Ext, StringComparison.OrdinalIgnoreCase)))
                choices.Add(item);
        }

        var dest = await DocumentPicker.PickSaveFileWithChoicesAsync(AppWindow.Id, stem, choices, _lifetime.Token);
        if (string.IsNullOrWhiteSpace(dest)) return;
        if (FileExclusionFilter.ShouldExclude(dest))
        {
            StudioMessageText("Protected files cannot be overwritten from Anvil.");
            return;
        }
        try
        {
            var payload = dest.EndsWith(".sh", StringComparison.OrdinalIgnoreCase)
                ? (_studio.Draft ?? "").Replace("\r\n", "\n")
                : (_studio.Draft ?? "");
            await File.WriteAllTextAsync(dest, payload, new System.Text.UTF8Encoding(encoderShouldEmitUTF8Identifier: false), _lifetime.Token);
            if (_studio.Folder is { } curFolder &&
                string.Equals(Path.GetDirectoryName(dest), curFolder.Path, StringComparison.OrdinalIgnoreCase))
            {
                ReadStudioFolder(curFolder.Path, dest);
            }
            await OpenStandaloneStudioFileAsync(dest);
            ShowMakawToast($"Saved as {Path.GetFileName(dest)}");
            StudioMessageText($"Saved copy as {Path.GetFileName(dest)}.");
        }
        catch (Exception ex) when (IsStudioError(ex)) { ReportStudioError(ex, "save the file copy"); }
    }

    private async Task SaveAllStudioFilesAsync()
    {
        if (!_unified) return;
        var dirtyTabs = _studioTabs.Where(t => t.IsDirty && t.Remote is null).ToArray();
        if (dirtyTabs.Length == 0 || _studio.Project is not { } proj) return;
        var saved = 0;
        foreach (var tab in dirtyTabs)
        {
            try
            {
                var updated = await Task.Run(() => ProjectDisk.Save(proj, tab.Document, tab.Draft, _lifetime.Token), _lifetime.Token);
                tab.Document = updated;
                tab.Draft = updated.Text.Value;
                UpdateStudioTabHeader(tab);
                if (_studio.Document is { } cur && string.Equals(cur.Path, updated.Path, StringComparison.OrdinalIgnoreCase))
                {
                    _studio.SetDocument(updated);
                }
                OnStudioDocumentSavedForIde(updated);
                saved++;
            }
            catch (Exception ex) when (IsStudioError(ex))
            {
                ReportStudioError(ex, $"save {Path.GetFileName(tab.Document.Path)}");
                break;
            }
        }
        UpdateStudioEditorState();
        RefreshHomeDashboard();
        NotifyStudioPreviewFileSaved();
        _ = RefreshStudioGitAsync();
        if (saved > 0)
        {
            var msg = $"Saved {saved} file(s).";
            StudioMessageText(msg);
            ShowMakawToast(msg);
        }
    }

    private void CloseOtherStudioTabs()
    {
        if (!_unified || ActiveStudioTab is not { } keep) return;
        var others = _studioTabs.Where(t => t != keep).ToArray();
        if (others.Length == 0) return;
        StartWork(async token =>
        {
            foreach (var tab in others)
            {
                if (!await CanLeaveSingleTabDraftAsync(tab, $"close {Path.GetFileName(tab.Document.Path)}")) return;
                token.ThrowIfCancellationRequested();
                _changingStudioTabs = true;
                _studioTabs.Remove(tab);
                StudioTabStrip.TabItems.Remove(tab.Item);
                _changingStudioTabs = false;
                _studioRemoteBindings.Remove(tab.Document.Path);
                CloseDocumentInMonaco(tab.Document.Path);
                OnStudioDocumentClosedForIde(tab.Document.Path);
            }
            RenderStudioDocument();
            RefreshHomeDashboard();
            StudioMessageText("Closed other tabs.");
        }, FocusStudioEditor);
    }

    private async Task CloseAllStudioTabsAsync()
    {
        if (!_unified || _studioTabs.Count == 0) return;
        if (!await CanLeaveStudioDraftAsync("close all open tabs")) return;
        ClearStudioTabs();
        _studio.SetDocument(null);
        RenderStudioDocument();
        RefreshHomeDashboard();
        StudioMessageText("Closed all open tabs.");
    }

    private async Task CloseStudioProjectAsync()
    {
        if (!_unified || _studio.Project is null) return;
        if (!await CanLeaveStudioDraftAsync("close the current project")) return;
        ClearStudioTabs();
        StopStudioPreview();
        _studio.ClearProject();
        OnStudioProjectChangedForIde();
        StudioFolderPath.Text = "No project";
        ToolTipService.SetToolTip(StudioFolderPath, null);
        StudioProjectRoot.Text = "No project";
        ToolTipService.SetToolTip(StudioProjectRoot, null);
        StudioProjectList.ItemsSource = null;
        StudioListingHint.Text = "Open a project folder or single file to start editing.";
        RenderStudioDocument();
        RenderTerminalState();
        RefreshHomeDashboard();
        RefreshCommands();
        StudioMessageText("Project closed.");
    }

    private void CopyActiveStudioFilePath()
    {
        if (_studio.Document is not { } doc) return;
        var pkg = new Windows.ApplicationModel.DataTransfer.DataPackage();
        pkg.SetText(doc.Path);
        Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(pkg);
        ShowMakawToast("Copied file path");
        StudioMessageText($"Copied: {doc.Path}");
    }

    private void UpdateStudioTabHeader(StudioTab tab)
    {
        var name = tab.Remote is { } remote
            ? $"[{remote.Host.Name}] {Path.GetFileName(remote.RemotePath)}"
            : Path.GetFileName(tab.Document.Path);
        tab.Header.Text = tab.IsDirty ? $"● {name}" : name;
    }

    private async Task<bool> CanLeaveStudioDraftAsync(string action)
    {
        var dirtyDoc = _studio.IsDirty
            ? _studio.Document
            : _studioTabs.FirstOrDefault(t => t.IsDirty)?.Document;
        if (dirtyDoc is null) return true;
        return await ShowDiscardPromptAsync(dirtyDoc, action);
    }

    private Task<bool> CanLeaveSingleTabDraftAsync(StudioTab tab, string action) =>
        tab.IsDirty ? ShowDiscardPromptAsync(tab.Document, action) : Task.FromResult(true);

    private async Task<bool> ShowDiscardPromptAsync(StudioDocument document, string action)
    {
        if (Root.XamlRoot is not { } root) return false;
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Keep your unsaved changes?",
            Content = new TextBlock
            {
                Text = $"{Path.GetFileName(document.Path)} has unsaved changes. To {action}, discard this draft. The file on disk won’t be changed.",
                TextWrapping = TextWrapping.Wrap,
            },
            PrimaryButtonText = "Discard draft",
            CloseButtonText = "Keep editing",
            DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dialog, "StudioDraftPrompt");
        try { return await dialog.ShowAsync() == ContentDialogResult.Primary; }
        catch (Exception ex) when (ex is COMException or InvalidOperationException)
        {
            StudioMessageText("Makaw couldn’t show the unsaved-changes prompt. The draft is still open.");
            return false;
        }
    }

    private void RenderStudioDocument()
    {
        _studioAssigning = true;
        try
        {
            var document = _studio.Document;
            var largeMonaco = StudioUsesLargeFileFastPath(document);
            StudioEditor.Text = largeMonaco ? "" : _studio.Draft;
            StudioEditor.Select(0, 0);
            _studioMonacoLine = 1;
            _studioMonacoCol = 1;
            StudioEditorScroll.Visibility = document is null || largeMonaco ? Visibility.Collapsed : Visibility.Visible;
            StudioEditorContainer.Visibility = document is null || largeMonaco ? Visibility.Collapsed : Visibility.Visible;
            StudioEditor.Visibility = document is null || largeMonaco ? Visibility.Collapsed : Visibility.Visible;
            StudioEditorEmpty.Visibility = document is null ? Visibility.Visible : Visibility.Collapsed;
            StudioFile.Text = document is null
                ? "Editor"
                : _studioRemoteBindings.TryGetValue(document.Path, out var remote)
                    ? $"SFTP · {remote.Host.User}@{remote.Host.Host}:{remote.RemotePath}"
                    : _studio.Project is { } proj
                        ? Path.GetRelativePath(proj.Root, document.Path)
                        : Path.GetFileName(document.Path);
            ToolTipService.SetToolTip(StudioFile, document is null
                ? null
                : _studioRemoteBindings.TryGetValue(document.Path, out var tipRemote)
                    ? $"{tipRemote.Host.User}@{tipRemote.Host.Host}:{tipRemote.RemotePath}"
                    : document.Path);
            AutomationProperties.SetName(StudioEditor, document is null ? "Text editor" : $"Text editor: {Path.GetFileName(document.Path)}");
            if (document is not null && !largeMonaco && StudioText.NormalizeEditor(StudioEditor.Text) != document.Text.Value)
            {
                _studio.SetDocument(null);
                StudioEditorScroll.Visibility = Visibility.Collapsed;
                StudioEditorContainer.Visibility = Visibility.Collapsed;
                StudioEditor.Visibility = Visibility.Collapsed;
                StudioEditorEmpty.Visibility = Visibility.Visible;
                StudioFile.Text = "Editor";
                throw new StudioException(StudioFailure.InvalidText);
            }
            if (_unified && document is not null && !_studioPlainTextMode) EnsureStudioMonacoWeb();
            ApplyStudioEditorSurface();
            OpenActiveDocumentInMonaco();
            RunStudioHostDiagnostics();
            OnStudioDocumentOpenedForIde(_studio.Document);
            UpdateStudioGutter();
            UpdateStudioEditorState();
        }
        finally { _studioAssigning = false; }
    }

    private void OnStudioTextChanged(object sender, TextChangedEventArgs args)
    {
        if (_studioAssigning || _studio.Document is null) return;
        var normalized = StudioText.NormalizeEditor(StudioEditor.Text);
        _studio.Edit(normalized);
        if (ActiveStudioTab is { } tab && string.Equals(tab.Document.Path, _studio.Document.Path, StringComparison.OrdinalIgnoreCase))
        {
            tab.Draft = normalized;
            UpdateStudioTabHeader(tab);
        }
        if (!_studioSyncingFromMonaco)
        {
            SyncStudioMonacoValue(_studio.Document.Path, normalized);
            RunStudioHostDiagnostics();
        }
        OnStudioDocumentChangedForIde(_studio.Document, normalized);
        UpdateStudioGutter();
        UpdateStudioEditorState();
    }

    private void OnStudioSelectionChangedOrCursor(object sender, RoutedEventArgs args)
    {
        if (_studio.Document is not null) UpdateStudioEditorState();
    }

    private void UpdateStudioGutter()
    {
        if (StudioUsesLargeFileFastPath(_studio.Document))
        {
            StudioLineNumbers.Text = "";
            return;
        }
        var text = StudioEditor.Text ?? "";
        var lineCount = 1;
        for (var i = 0; i < text.Length && lineCount < 5000; i++)
        {
            if (text[i] == '\n') lineCount++;
        }
        var sb = new System.Text.StringBuilder(lineCount * 4);
        for (var n = 1; n <= lineCount; n++)
        {
            if (n > 1) sb.Append('\n');
            sb.Append(n);
        }
        StudioLineNumbers.Text = sb.ToString();
    }

    private void UpdateStudioEditorState()
    {
        if (_studio.Document is not { } doc)
        {
            StudioBufferState.Text = "No file open";
        }
        else
        {
            int line;
            int col;
            if (StudioMonacoActive)
            {
                line = _studioMonacoLine;
                col = _studioMonacoCol;
            }
            else
            {
                var pos = Math.Clamp(StudioEditor.SelectionStart, 0, StudioEditor.Text.Length);
                var text = StudioEditor.Text;
                line = 1;
                var lastNl = -1;
                for (var i = 0; i < pos; i++)
                {
                    if (text[i] == '\r')
                    {
                        if (i + 1 < pos && text[i + 1] == '\n') i++;
                        line++;
                        lastNl = i;
                    }
                    else if (text[i] == '\n')
                    {
                        line++;
                        lastNl = i;
                    }
                }
                col = pos - lastNl;
            }
            var remoteTag = _studioRemoteBindings.ContainsKey(doc.Path) ? " · SFTP" : "";
            var largeTag = doc.Text.IsLargeFile ? " · Large File" : "";
            StudioBufferState.Text = $"Ln {line}, Col {col} · {LanguageForPath(doc.Path)} · {(_studio.IsDirty ? "Modified" : "Saved")} · {doc.Text.FormatLabel}{largeTag}{remoteTag}";
        }
        RefreshCommands();
    }

    private void StudioMessageText(string text)
    {
        StudioMessage.Text = text;
        FrameworkElementAutomationPeer.FromElement(StudioMessage)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    private static bool IsStudioError(Exception ex) => ex is StudioException or IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException or COMException;

    private void ReportStudioError(Exception ex, string operation)
    {
        var message = ex switch
        {
            StudioException { Reason: StudioFailure.Changed } =>
                "The file or project changed on disk. Makaw didn’t overwrite it. Check the on-disk file before retrying.",
            StudioException { Reason: StudioFailure.InvalidText } => "This editor needs valid UTF-8, UTF-16, or ANSI text without binary NUL bytes.",
            StudioException { Reason: StudioFailure.TooLarge } => "This editor supports text files up to 16 MiB.",
            StudioException { Reason: StudioFailure.Unsupported } => "This file type can’t be edited in this preview.",
            StudioException { Reason: StudioFailure.UnsafeLocation } or ArgumentException or NotSupportedException =>
                "Choose an ordinary folder on a local NTFS drive. Links, alternate paths and protected items are not supported.",
            FileNotFoundException or DirectoryNotFoundException => "The file or folder is no longer there. Check Project Explorer and refresh.",
            UnauthorizedAccessException => $"Makaw can’t {operation}. Check Windows permissions or the file’s read-only setting.",
            IOException io when (io.HResult & 0xFFFF) is 32 or 33 => "The file is in use. Close the other editor and try again.",
            _ => $"Makaw couldn’t {operation}. Check the on-disk file or folder and try again.",
        };
        StudioMessageText(_studio.IsDirty ? $"{message} Your draft is still open." : message);
    }

    private void OnStudioSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        UpdateStudioSelectionBar();
        RefreshCommands();
    }

    private void OnStudioRowKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter) args.Handled = Execute("StudioOpenItem");
        else if (args.Key == VirtualKey.Delete && _unified) args.Handled = Execute("StudioDeleteItem");
        else if (args.Key == VirtualKey.F2 && _unified) args.Handled = Execute("StudioRenameItem");
        else if (args.Key == VirtualKey.Escape && _unified && (_studioSelectMode || SelectedStudioEntries.Length > 1))
        {
            args.Handled = Execute("StudioClearSelection");
        }
        else if (_unified && KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Menu) && args.Key == VirtualKey.A && StudioProjectList.Items.Count > 0)
        {
            args.Handled = Execute("StudioSelectAll");
        }
    }

    private void OnStudioDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        if (args.OriginalSource is FrameworkElement { DataContext: StudioEntry row } && row == StudioSelection)
            args.Handled = Execute("StudioOpenItem");
    }

    private void OnStudioSplitterDrag(object sender, DragDeltaEventArgs args) =>
        ResizeStudioExplorer(_studioExplorerOnRight ? -args.HorizontalChange : args.HorizontalChange);

    private void OnStudioSplitterKey(object sender, KeyRoutedEventArgs args) =>
        ResizeWithKey(args, d => ResizeStudioExplorer(_studioExplorerOnRight ? -d : d), 12);

    private void OnStudioExplorerSplitterDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        _studioExplorerWidth = 264;
        UpdateStudioExplorerWidth();
        SaveAnvilLayout();
    }

    private void ToggleStudioExplorerSide()
    {
        _studioExplorerOnRight = !_studioExplorerOnRight;
        UpdateStudioExplorerWidth();
        SaveAnvilLayout();
    }

    private void ResizeStudioExplorer(double delta)
    {
        _studioExplorerWidth = Math.Clamp(_studioExplorerWidth + delta, 160, 640);
        UpdateStudioExplorerWidth();
        SaveAnvilLayout();
    }

    private void OnStudioRightSplitterDrag(object sender, DragDeltaEventArgs args) =>
        ResizeStudioRightPane(-args.HorizontalChange);

    private void OnStudioRightSplitterKey(object sender, KeyRoutedEventArgs args) =>
        ResizeWithKey(args, d => ResizeStudioRightPane(-d), 12);

    private void OnStudioRightSplitterDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        _studioRightPaneWidth = 380;
        UpdateStudioRightPaneWidth();
        SaveAnvilLayout();
    }

    private void ResizeStudioRightPane(double delta)
    {
        _studioRightPaneWidth = Math.Clamp(_studioRightPaneWidth + delta, 240, 760);
        UpdateStudioRightPaneWidth();
        SaveAnvilLayout();
    }

    private void UpdateStudioRightPaneWidth()
    {
        if (!_unified) return;
        var open = _studioGitOpen || _studioPreviewVisible;
        if (!open)
        {
            StudioRightSplitter.Visibility = Visibility.Collapsed;
            StudioGitSpacerColumn.Width = StudioGitColumn.Width = new GridLength(0);
            return;
        }
        var maxW = StudioPage.ActualWidth > 0 ? Math.Max(260, StudioPage.ActualWidth * 0.55) : 760;
        var w = Math.Clamp(_studioRightPaneWidth, 240, maxW);
        StudioRightSplitter.Visibility = Visibility.Visible;
        StudioGitSpacerColumn.Width = new GridLength(8);
        StudioGitColumn.Width = new GridLength(w);
    }

    private void UpdateStudioExplorerWidth()
    {
        if (_unified && !_studioExplorerVisible)
        {
            StudioExplorerBorder.Visibility = StudioExplorerSplitter.Visibility = Visibility.Collapsed;
            StudioExLeftCol.Width = StudioExLeftSplitCol.Width = new GridLength(0);
            StudioExRightCol.Width = StudioExRightSplitCol.Width = new GridLength(0);
            return;
        }
        StudioExplorerBorder.Visibility = StudioExplorerSplitter.Visibility = Visibility.Visible;
        var maxW = StudioPage.ActualWidth > 0 ? Math.Max(180, StudioPage.ActualWidth * 0.52) : 640;
        var width = Math.Clamp(_studioExplorerWidth, 160, maxW);
        if (_unified && _studioExplorerOnRight)
        {
            StudioExLeftCol.Width = StudioExLeftSplitCol.Width = new GridLength(0);
            StudioExRightSplitCol.Width = new GridLength(4);
            StudioExRightCol.Width = new GridLength(width);
            Grid.SetColumn(StudioExplorerBorder, 4);
            Grid.SetColumn(StudioExplorerSplitter, 3);
        }
        else
        {
            StudioExRightCol.Width = StudioExRightSplitCol.Width = new GridLength(0);
            StudioExLeftCol.Width = new GridLength(width);
            StudioExLeftSplitCol.Width = new GridLength(4);
            Grid.SetColumn(StudioExplorerBorder, 0);
            Grid.SetColumn(StudioExplorerSplitter, 1);
        }
        if (StudioExplorerSideButton is not null)
        {
            ToolTipService.SetToolTip(StudioExplorerSideButton,
                _studioExplorerOnRight ? "Move Workspace to Left Side" : "Move Workspace to Right Side");
        }
    }

    private void ApplySplitterCursors()
    {
        try
        {
            var prop = typeof(UIElement).GetProperty("ProtectedCursor",
                System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic);
            if (prop is null) return;
            var we = Microsoft.UI.Input.InputSystemCursor.Create(Microsoft.UI.Input.InputSystemCursorShape.SizeWestEast);
            var ns = Microsoft.UI.Input.InputSystemCursor.Create(Microsoft.UI.Input.InputSystemCursorShape.SizeNorthSouth);
            foreach (var el in new UIElement?[] { SidebarSplitter, InspectorSplitter, StudioExplorerSplitter, StudioRightSplitter, TerminalSideSplitter })
            {
                if (el is not null) prop.SetValue(el, we);
            }
            if (TerminalSplitter is not null) prop.SetValue(TerminalSplitter, ns);
        }
        catch { }
    }
}
