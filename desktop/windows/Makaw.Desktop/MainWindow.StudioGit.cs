using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private bool _studioGitOpen;
    private bool _studioGitLogMode;
    private bool _studioGitAssigning;
    private bool _studioFindVisible;
    private int _studioFindIndex = -1;
    private int _studioGitGeneration;
    private GitRepoStatus? _studioGitStatus;
    private int _studioSearchGeneration;

    private Control[] RegisterStudioGitCommands()
    {
        if (!_unified) return [];

        Add("StudioGitToggle", () =>
        {
            if (!_studioGitOpen && _studioPreviewVisible) StopStudioPreview();
            _studioGitOpen = !_studioGitOpen;
            StudioGitDrawer.Visibility = _studioGitOpen ? Visibility.Visible : Visibility.Collapsed;
            UpdateStudioRightPaneWidth();
            if (_studioGitOpen) _ = RefreshStudioGitAsync();
            RefreshCommands();
        }, () => InStudio && !_closing && !_studioClosePrompt);
        Add("StudioExplorerSideToggle", ToggleStudioExplorerSide, () => _unified && InStudio);

        Add("StudioGitRefresh", () => _ = RefreshStudioGitAsync(), () => InStudio && _studio.Project is not null);
        Add("StudioGitInit", () => _ = InitStudioGitAsync(), () => InStudio && _studio.Project is not null && _studioGitStatus is { IsRepo: false });
        Add("StudioGitNewBranch", () => _ = PromptNewGitBranchAsync(), () => InStudio && _studio.Project is not null && (_studioGitStatus?.IsRepo ?? false) && !_modalDialogOpen);
        Add("StudioGitModeChanges", () => SetStudioGitMode(logMode: false), () => InStudio);
        Add("StudioGitModeLog", () => SetStudioGitMode(logMode: true), () => InStudio);
        Add("StudioGitStageAll", () => _ = RunGitBulkActionAsync(StudioGit.StageAllAsync, "Staged all changes."), () =>
            InStudio && _studio.Project is not null && (_studioGitStatus?.IsRepo ?? false) && (_studioGitStatus?.Changes.Count ?? 0) > 0);
        Add("StudioGitUnstageAll", () => _ = RunGitBulkActionAsync(StudioGit.UnstageAllAsync, "Unstaged all changes."), () =>
            InStudio && _studio.Project is not null && (_studioGitStatus?.IsRepo ?? false) && (_studioGitStatus?.Changes.Any(c => c.IsStaged) ?? false));
        Add("StudioGitDiscard", () => _ = PromptDiscardGitChangeAsync(), () =>
            InStudio && _studio.Project is not null && (_studioGitStatus?.IsRepo ?? false) && StudioGitList.SelectedItem is GitFileChange && !_modalDialogOpen);

        Add("StudioGitCommit", () => _ = CommitStudioGitAsync(), () =>
            InStudio && _studio.Project is not null &&
            (_studioGitStatus?.IsRepo ?? false) &&
            !string.IsNullOrWhiteSpace(StudioGitCommitMessage.Text));

        Add("StudioNewFile", () => _ = PromptCreateStudioFileAsync(), () =>
            InStudio && CanUseStudio && !_modalDialogOpen);
        Add("StudioNewFolder", () => _ = PromptCreateStudioFolderAsync(), () =>
            InStudio && CanUseStudio && _studio.Project is not null && _studio.Folder is not null && !_modalDialogOpen);
        Add("StudioRenameItem", () => _ = PromptRenameStudioItemAsync(), () =>
            InStudio && CanUseStudio && _studio.Project is not null && StudioSelection is not null && !_modalDialogOpen);
        Add("StudioDeleteItem", () => _ = PromptDeleteStudioItemAsync(), () =>
            InStudio && CanUseStudio && _studio.Project is not null && SelectedStudioEntries.Length > 0 && !_modalDialogOpen);
        Add("StudioRevealItem", () => { if (StudioSelection is { } sel) Explorer.RevealFile(sel.Entry.Path); }, () =>
            InStudio && StudioSelection is not null);
        Add("StudioCopyPath", CopySelectedStudioPath, () => InStudio && StudioSelection is not null);
        Add("StudioSideExplorer", () => SetStudioSideMode(searchMode: false), () => InStudio);
        Add("StudioSideSearch", () => SetStudioSideMode(searchMode: true), () => InStudio && _studio.Project is not null);
        Add("StudioProjectSearchRun", () => _ = RunStudioProjectSearchAsync(), () => InStudio && _studio.Project is not null);

        Add("StudioFindToggle", ShowStudioFind, () => InStudio && _studio.Document is not null);
        Add("StudioFindPrev", () => FindNextInStudioEditor(forward: false), () => InStudio && _studio.Document is not null);
        Add("StudioFindNext", () => FindNextInStudioEditor(forward: true), () => InStudio && _studio.Document is not null);
        Add("StudioReplace", ReplaceCurrentInStudioEditor, () => CanUseStudio && _studio.Document is not null && !string.IsNullOrEmpty(StudioFindInput.Text));
        Add("StudioReplaceAll", ReplaceAllInStudioEditor, () => CanUseStudio && _studio.Document is not null && !string.IsNullOrEmpty(StudioFindInput.Text));
        Add("StudioFindClose", HideStudioFind, () => InStudio);

        StudioGitToggleButton.Visibility = Visibility.Visible;
        StudioNewFileButton.Visibility = Visibility.Visible;
        StudioNewFolderButton.Visibility = Visibility.Visible;
        StudioRenameItemButton.Visibility = Visibility.Visible;
        StudioDeleteItemButton.Visibility = Visibility.Visible;

        return [StudioGitToggleButton, StudioGitRefreshButton, StudioGitInitButton, StudioGitNewBranchButton,
            StudioGitModeChangesButton, StudioGitModeLogButton, StudioGitStageAllButton, StudioGitUnstageAllButton,
            StudioGitDiscardButton, StudioGitCommitButton,
            StudioSideExplorerButton, StudioSideSearchButton, StudioProjectSearchRunButton,
            StudioExplorerSideButton, StudioExplorerCloseButton, StudioGitCloseButton,
            StudioNewFileButton, StudioNewFolderButton, StudioRenameItemButton, StudioDeleteItemButton,
            StudioFindPrevButton, StudioFindNextButton, StudioReplaceButton, StudioReplaceAllButton, StudioFindCloseButton];
    }

    private void ShowStudioFind()
    {
        if (!_unified || _studio.Document is null) return;
        _studioFindVisible = true;
        StudioFindBar.Visibility = Visibility.Visible;
        StudioFindInput.Focus(FocusState.Programmatic);
        StudioFindInput.SelectAll();
    }

    private void HideStudioFind()
    {
        if (!_studioFindVisible) return;
        _studioFindVisible = false;
        StudioFindBar.Visibility = Visibility.Collapsed;
        FocusStudioEditor();
    }

    private void OnStudioFindInputChanged(object sender, TextChangedEventArgs args)
    {
        _studioFindIndex = -1;
        RefreshCommands();
        FindNextInStudioEditor(forward: true);
    }

    private void OnStudioFindKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter)
        {
            FindNextInStudioEditor(forward: true);
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.Escape)
        {
            HideStudioFind();
            args.Handled = true;
        }
    }

    private void FindNextInStudioEditor(bool forward)
    {
        var query = StudioFindInput.Text;
        var text = StudioEditor.Text ?? "";
        if (string.IsNullOrEmpty(query) || text.Length == 0)
        {
            StudioFindCount.Text = "";
            return;
        }

        int found;
        if (forward)
        {
            var start = Math.Clamp(_studioFindIndex + 1, 0, text.Length);
            found = text.IndexOf(query, start, StringComparison.OrdinalIgnoreCase);
            if (found < 0 && start > 0)
            {
                found = text.IndexOf(query, 0, StringComparison.OrdinalIgnoreCase);
            }
        }
        else
        {
            var searchEnd = _studioFindIndex > 0 ? Math.Min(_studioFindIndex - 1, text.Length - 1) : text.Length - 1;
            found = searchEnd >= 0 ? text.LastIndexOf(query, searchEnd, StringComparison.OrdinalIgnoreCase) : -1;
            if (found < 0 && text.Length > 0)
            {
                found = text.LastIndexOf(query, text.Length - 1, StringComparison.OrdinalIgnoreCase);
            }
        }

        if (found >= 0)
        {
            _studioFindIndex = found;
            StudioEditor.Focus(FocusState.Programmatic);
            StudioEditor.Select(found, query.Length);
            StudioFindInput.Focus(FocusState.Programmatic);
            StudioFindCount.Text = $"At char {found + 1}";
        }
        else
        {
            _studioFindIndex = -1;
            StudioFindCount.Text = "No matches";
        }
    }

    private void ReplaceCurrentInStudioEditor()
    {
        if (!CanUseStudio || _studio.Document is null) return;
        var query = StudioFindInput.Text;
        if (string.IsNullOrEmpty(query)) return;

        var replacement = StudioReplaceInput.Text ?? "";
        var text = StudioEditor.Text ?? "";
        var selStart = Math.Clamp(StudioEditor.SelectionStart, 0, text.Length);
        var selLen = Math.Clamp(StudioEditor.SelectionLength, 0, text.Length - selStart);

        if (selLen == query.Length &&
            string.Equals(text.Substring(selStart, selLen), query, StringComparison.OrdinalIgnoreCase))
        {
            var updated = string.Concat(text.AsSpan(0, selStart), replacement, text.AsSpan(selStart + selLen));
            StudioEditor.Text = updated;
            _studioFindIndex = selStart + Math.Max(0, replacement.Length - 1);
            StudioEditor.Select(selStart, replacement.Length);
            StudioFindCount.Text = "Replaced 1";
            FindNextInStudioEditor(forward: true);
            return;
        }

        FindNextInStudioEditor(forward: true);
    }

    private void ReplaceAllInStudioEditor()
    {
        if (!CanUseStudio || _studio.Document is null) return;
        var query = StudioFindInput.Text;
        if (string.IsNullOrEmpty(query)) return;

        var replacement = StudioReplaceInput.Text ?? "";
        var text = StudioEditor.Text ?? "";
        var count = 0;
        var sb = new System.Text.StringBuilder(text.Length);
        var index = 0;
        while (true)
        {
            var hit = text.IndexOf(query, index, StringComparison.OrdinalIgnoreCase);
            if (hit < 0)
            {
                sb.Append(text, index, text.Length - index);
                break;
            }
            sb.Append(text, index, hit - index);
            sb.Append(replacement);
            index = hit + query.Length;
            count++;
        }

        if (count == 0)
        {
            StudioFindCount.Text = "No matches";
            return;
        }

        StudioEditor.Text = sb.ToString();
        _studioFindIndex = -1;
        StudioFindCount.Text = count == 1 ? "Replaced 1 match" : $"Replaced {count} matches";
    }

    private void ToggleStudioLineComment()
    {
        if (!CanUseStudio || _studio.Document is not { } doc) return;
        if (StudioMonacoActive)
        {
            PostStudioMonacoMessage(new { type = "toggleComment" });
            return;
        }
        var ext = Path.GetExtension(doc.Path).ToLowerInvariant();
        var prefix = ext is ".ps1" or ".py" or ".sh" or ".yaml" or ".yml" or ".toml" ? "# " : "// ";

        var raw = StudioEditor.Text ?? "";
        var lineBreak = raw.Contains("\r\n", StringComparison.Ordinal) ? "\r\n"
            : raw.Contains('\r') ? "\r"
            : "\n";
        var normalized = StudioText.NormalizeEditor(raw);
        var selStart = MapOffsetToNormalized(raw, Math.Clamp(StudioEditor.SelectionStart, 0, raw.Length));
        var selEnd = MapOffsetToNormalized(raw, Math.Clamp(StudioEditor.SelectionStart + StudioEditor.SelectionLength, 0, raw.Length));

        var lines = normalized.Split('\n');
        var starts = new int[lines.Length];
        var offset = 0;
        for (var i = 0; i < lines.Length; i++)
        {
            starts[i] = offset;
            offset += lines[i].Length + 1;
        }

        var firstLine = 0;
        while (firstLine + 1 < lines.Length && starts[firstLine + 1] <= selStart) firstLine++;
        var effectiveEnd = selEnd > selStart ? selEnd - 1 : selEnd;
        var lastLine = firstLine;
        while (lastLine + 1 < lines.Length && starts[lastLine + 1] <= effectiveEnd) lastLine++;

        var anyNonBlank = false;
        var allCommented = true;
        var trimmedPrefix = prefix.TrimEnd();
        for (var i = firstLine; i <= lastLine; i++)
        {
            var trimmed = lines[i].TrimStart();
            if (trimmed.Length == 0) continue;
            anyNonBlank = true;
            if (!trimmed.StartsWith(trimmedPrefix, StringComparison.Ordinal))
            {
                allCommented = false;
                break;
            }
        }

        if (!anyNonBlank) return;

        for (var i = firstLine; i <= lastLine; i++)
        {
            var line = lines[i];
            var indentLen = 0;
            while (indentLen < line.Length && (line[indentLen] == ' ' || line[indentLen] == '\t')) indentLen++;
            if (indentLen == line.Length) continue;

            if (allCommented)
            {
                if (line.AsSpan(indentLen).StartsWith(prefix, StringComparison.Ordinal))
                {
                    lines[i] = string.Concat(line.AsSpan(0, indentLen), line.AsSpan(indentLen + prefix.Length));
                }
                else if (line.AsSpan(indentLen).StartsWith(trimmedPrefix, StringComparison.Ordinal))
                {
                    lines[i] = string.Concat(line.AsSpan(0, indentLen), line.AsSpan(indentLen + trimmedPrefix.Length));
                }
            }
            else
            {
                lines[i] = string.Concat(line.AsSpan(0, indentLen), prefix, line.AsSpan(indentLen));
            }
        }

        var updatedNormalized = string.Join('\n', lines);
        var updated = lineBreak == "\n" ? updatedNormalized : updatedNormalized.Replace("\n", lineBreak, StringComparison.Ordinal);
        StudioEditor.Text = updated;

        var newStartNorm = 0;
        for (var i = 0; i < firstLine; i++) newStartNorm += lines[i].Length + 1;
        var newEndNorm = newStartNorm;
        for (var i = firstLine; i <= lastLine; i++) newEndNorm += lines[i].Length + (i < lastLine ? 1 : 0);

        var mappedStart = MapNormalizedToTarget(updated, newStartNorm);
        var mappedEnd = MapNormalizedToTarget(updated, newEndNorm);
        StudioEditor.Select(mappedStart, Math.Max(0, mappedEnd - mappedStart));
    }

    private static int MapOffsetToNormalized(string raw, int rawOffset)
    {
        var count = 0;
        for (var i = 0; i < rawOffset && i < raw.Length; i++)
        {
            if (raw[i] == '\r' && i + 1 < raw.Length && raw[i + 1] == '\n') continue;
            count++;
        }
        return count;
    }

    private static int MapNormalizedToTarget(string target, int normOffset)
    {
        var count = 0;
        var i = 0;
        while (i < target.Length && count < normOffset)
        {
            if (target[i] == '\r' && i + 1 < target.Length && target[i + 1] == '\n') i++;
            i++;
            count++;
        }
        return i;
    }

    private void SetStudioGitMode(bool logMode)
    {
        _studioGitLogMode = logMode;
        StudioGitModeChangesButton.IsChecked = !logMode;
        StudioGitModeLogButton.IsChecked = logMode;
        var isRepo = _studioGitStatus?.IsRepo ?? false;
        StudioGitList.Visibility = !logMode ? Visibility.Visible : Visibility.Collapsed;
        StudioGitLogList.Visibility = logMode ? Visibility.Visible : Visibility.Collapsed;
        StudioGitBulkRow.Visibility = !logMode && isRepo ? Visibility.Visible : Visibility.Collapsed;
        StudioGitCommitRow.Visibility = !logMode && isRepo ? Visibility.Visible : Visibility.Collapsed;
        StudioGitDiffScroller.Visibility = !logMode ? Visibility.Visible : Visibility.Collapsed;
        StudioGitDiffRow.Height = !logMode ? new GridLength(132) : new GridLength(0);
        if (logMode)
        {
            StudioGitEmpty.Visibility = (_studioGitStatus?.RecentCommits.Count ?? 0) == 0 ? Visibility.Visible : Visibility.Collapsed;
            if (!isRepo) StudioGitEmpty.Text = "Initialize Git in this folder to view commit history.";
            else if ((_studioGitStatus?.RecentCommits.Count ?? 0) == 0) StudioGitEmpty.Text = "No commits yet on this repository.";
        }
        else
        {
            if (!isRepo)
            {
                StudioGitEmpty.Text = "Not a Git repository. Click Init Repo to initialize Git here.";
                StudioGitEmpty.Visibility = Visibility.Visible;
            }
            else
            {
                StudioGitEmpty.Text = "Working tree clean — no modified files.";
                StudioGitEmpty.Visibility = (_studioGitStatus?.Changes.Count ?? 0) == 0 ? Visibility.Visible : Visibility.Collapsed;
            }
        }
        RefreshCommands();
    }

    private async Task RefreshStudioGitAsync()
    {
        if (!_unified || _studio.Project is not { } project)
        {
            _studioGitStatus = null;
            StudioGitBranchLabel.Text = "Source Control";
            _studioGitAssigning = true;
            StudioGitBranchCombo.ItemsSource = Array.Empty<string>();
            StudioGitBranchCombo.IsEnabled = false;
            _studioGitAssigning = false;
            StudioGitInitButton.Visibility = Visibility.Collapsed;
            StudioGitList.ItemsSource = Array.Empty<GitFileChange>();
            StudioGitLogList.ItemsSource = Array.Empty<GitLogEntry>();
            StudioGitEmpty.Text = "Open a project folder to inspect Git changes.";
            StudioGitEmpty.Visibility = Visibility.Visible;
            StudioGitBulkRow.Visibility = Visibility.Collapsed;
            StudioGitCommitRow.Visibility = Visibility.Collapsed;
            StudioGitDiffOutput.Text = "";
            RefreshCommands();
            return;
        }

        var gen = ++_studioGitGeneration;
        var root = project.Root;
        var status = await Task.Run(() => StudioGit.GetStatusAsync(root, _lifetime.Token));
        if (gen != _studioGitGeneration || _closing) return;

        _studioGitStatus = status;
        _studioGitAssigning = true;
        if (!status.IsRepo)
        {
            StudioGitBranchLabel.Text = "Not a Git repo";
            StudioGitBranchCombo.ItemsSource = Array.Empty<string>();
            StudioGitBranchCombo.IsEnabled = false;
            StudioGitInitButton.Visibility = Visibility.Visible;
            StudioGitList.ItemsSource = Array.Empty<GitFileChange>();
            StudioGitLogList.ItemsSource = Array.Empty<GitLogEntry>();
            StudioGitDiffOutput.Text = "";
        }
        else
        {
            StudioGitBranchLabel.Text = $"Git · {status.Branch}";
            StudioGitBranchCombo.ItemsSource = status.Branches;
            StudioGitBranchCombo.SelectedItem = status.Branches.FirstOrDefault(b => string.Equals(b, status.Branch, StringComparison.Ordinal))
                ?? status.Branches.FirstOrDefault();
            StudioGitBranchCombo.IsEnabled = status.Branches.Count > 0;
            StudioGitInitButton.Visibility = Visibility.Collapsed;
            StudioGitList.ItemsSource = status.Changes;
            StudioGitLogList.ItemsSource = status.RecentCommits;
            if (status.Changes.Count == 0) StudioGitDiffOutput.Text = "";
        }
        _studioGitAssigning = false;
        SetStudioGitMode(_studioGitLogMode);
    }

    private async void OnStudioGitSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        RefreshCommands();
        if (_studio.Project is not { } project || StudioGitList.SelectedItem is not GitFileChange change)
        {
            StudioGitDiffOutput.Text = "";
            return;
        }

        var root = project.Root;
        var diff = await Task.Run(() => StudioGit.GetDiffAsync(root, change, _lifetime.Token));
        if (!_closing && StudioGitList.SelectedItem as GitFileChange == change)
        {
            StudioGitDiffOutput.Text = diff;
        }
    }

    private async void OnStudioGitBranchChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_studioGitAssigning || _studio.Project is not { } project ||
            StudioGitBranchCombo.SelectedItem is not string targetBranch ||
            _studioGitStatus is not { IsRepo: true } status ||
            string.Equals(targetBranch, status.Branch, StringComparison.Ordinal))
        {
            return;
        }

        if (HasAnyDirtyStudioTab)
        {
            _studioGitAssigning = true;
            StudioGitBranchCombo.SelectedItem = status.Branch;
            _studioGitAssigning = false;
            StudioMessageText("Save or discard unsaved editor tabs before switching Git branches.");
            return;
        }

        var res = await Task.Run(() => StudioGit.SwitchBranchAsync(project.Root, targetBranch, _lifetime.Token));
        if (res.ExitCode == 0)
        {
            StudioMessageText($"Switched to branch {targetBranch}.");
            await ReloadOpenCleanStudioTabsAndFolderAsync();
        }
        else
        {
            StudioMessageText(string.IsNullOrWhiteSpace(res.Output) ? $"Couldn’t switch to {targetBranch}." : res.Output.Trim().Split('\n')[0]);
        }
        await RefreshStudioGitAsync();
    }

    private async Task PromptNewGitBranchAsync()
    {
        if (_studio.Project is not { } project || Root.XamlRoot is not { } root) return;
        if (HasAnyDirtyStudioTab)
        {
            StudioMessageText("Save or discard unsaved editor tabs before creating a new branch.");
            return;
        }
        _modalDialogOpen = true;
        try
        {
            var box = new TextBox { PlaceholderText = "e.g., feature/media-craft", MaxLength = 80 };
            AutomationProperties.SetAutomationId(box, "StudioGitNewBranchInput");
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Create Git Branch",
                Content = box,
                PrimaryButtonText = "Create Branch",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "StudioGitNewBranchDialog");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var name = box.Text.Trim();
            if (!StudioGit.IsValidBranchName(name))
            {
                StudioMessageText("Enter a valid Git branch name without spaces or '..'.");
                return;
            }
            var res = await Task.Run(() => StudioGit.CreateBranchAsync(project.Root, name, _lifetime.Token));
            if (res.ExitCode == 0)
            {
                StudioMessageText($"Created and switched to branch {name}.");
                await ReloadOpenCleanStudioTabsAndFolderAsync();
            }
            else
            {
                StudioMessageText(string.IsNullOrWhiteSpace(res.Output) ? "Branch creation failed." : res.Output.Trim().Split('\n')[0]);
            }
            await RefreshStudioGitAsync();
        }
        finally { _modalDialogOpen = false; }
    }

    private async Task InitStudioGitAsync()
    {
        if (_studio.Project is not { } project) return;
        var res = await Task.Run(() => StudioGit.InitRepoAsync(project.Root, _lifetime.Token));
        StudioMessageText(res.ExitCode == 0 ? "Initialized Git repository." : res.Output.Trim());
        await RefreshStudioGitAsync();
    }

    private async Task RunGitBulkActionAsync(Func<string, CancellationToken, Task<(int ExitCode, string Output)>> op, string okMessage)
    {
        if (_studio.Project is not { } project) return;
        var res = await Task.Run(() => op(project.Root, _lifetime.Token));
        StudioMessageText(res.ExitCode == 0 ? okMessage : (string.IsNullOrWhiteSpace(res.Output) ? "Git operation failed." : res.Output.Trim().Split('\n')[0]));
        await RefreshStudioGitAsync();
    }

    private async Task PromptDiscardGitChangeAsync()
    {
        if (_studio.Project is not { } project || StudioGitList.SelectedItem is not GitFileChange change || Root.XamlRoot is not { } root)
            return;
        _modalDialogOpen = true;
        try
        {
            var actionNote = change.IsUntracked || change.IndexStatus == "A"
                ? $"Move untracked file “{change.Path}” to the Windows Recycle Bin?"
                : $"Discard local edits in “{change.Path}” and restore the committed version? This cannot be undone.";
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Discard Git changes?",
                Content = new TextBlock { Text = actionNote, TextWrapping = TextWrapping.Wrap },
                PrimaryButtonText = "Discard changes",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dialog, "StudioGitDiscardDialog");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var res = await Task.Run(() => StudioGit.DiscardChangeAsync(project.Root, change, _lifetime.Token));
            if (res.ExitCode == 0)
            {
                StudioMessageText($"Discarded changes in {change.Path}.");
                await ReloadOpenCleanStudioTabsAndFolderAsync();
            }
            else
            {
                StudioMessageText(string.IsNullOrWhiteSpace(res.Output) ? "Could not discard change." : res.Output.Trim().Split('\n')[0]);
            }
            await RefreshStudioGitAsync();
        }
        finally { _modalDialogOpen = false; }
    }

    private async Task ReloadOpenCleanStudioTabsAndFolderAsync()
    {
        if (_studio.Project is not { } project) return;
        if (_studio.Folder is { } folder)
        {
            try
            {
                var listing = await Task.Run(() => ProjectDisk.ReadFolder(project, folder.Path, _lifetime.Token));
                ApplyStudioFolder(listing, StudioSelection?.Entry.Path);
            }
            catch { }
        }
        foreach (var tab in _studioTabs.ToArray())
        {
            if (tab.IsDirty) continue;
            if (!File.Exists(tab.Document.Path)) continue;
            try
            {
                var fresh = await Task.Run(() => ProjectDisk.ReadFile(project, tab.Document.Path, _lifetime.Token));
                tab.Document = fresh;
                tab.Draft = fresh.Text.Value;
                UpdateStudioTabHeader(tab);
                if (tab == ActiveStudioTab)
                {
                    _studio.SetDocument(fresh);
                    RenderStudioDocument();
                }
            }
            catch { }
        }
    }

    private void SetStudioSideMode(bool searchMode) => SetStudioSidebarTab(searchMode ? "search" : "explorer");

    private void SetStudioSidebarTab(string tab)
    {
        if (!_unified) return;
        var explorer = tab == "explorer";
        var search = tab == "search";
        var outline = tab == "outline";
        var problems = tab == "problems";

        StudioSideExplorerButton.IsChecked = explorer;
        StudioSideSearchButton.IsChecked = search;
        StudioSideOutlineButton.IsChecked = outline;
        StudioSideProblemsButton.IsChecked = problems;

        StudioExplorerToolbarScroller.Visibility = explorer ? Visibility.Visible : Visibility.Collapsed;
        StudioExplorerTreeView.Visibility = explorer ? Visibility.Visible : Visibility.Collapsed;
        StudioProjectSearchPanel.Visibility = search ? Visibility.Visible : Visibility.Collapsed;
        StudioOutlinePanel.Visibility = outline ? Visibility.Visible : Visibility.Collapsed;
        StudioProblemsPanel.Visibility = problems ? Visibility.Visible : Visibility.Collapsed;

        if (!explorer)
        {
            if (!_studioExplorerVisible)
            {
                _studioExplorerVisible = true;
                UpdateStudioExplorerWidth();
            }
        }
        if (search)
        {
            StudioProjectSearchInput.Focus(FocusState.Programmatic);
            StudioProjectSearchInput.SelectAll();
        }
        else if (outline) RefreshStudioOutline();
        else if (problems) RefreshStudioProblemsPanel();
    }

    private void OnStudioProjectSearchKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter)
        {
            args.Handled = true;
            _ = RunStudioProjectSearchAsync();
        }
    }

    private async Task RunStudioProjectSearchAsync()
    {
        if (_studio.Project is not { } project) return;
        var query = StudioProjectSearchInput.Text.Trim();
        if (query.Length == 0)
        {
            StudioProjectSearchList.ItemsSource = Array.Empty<ProjectSearchMatch>();
            StudioProjectSearchStatus.Text = "Enter text to search across project files.";
            return;
        }
        var gen = ++_studioSearchGeneration;
        StudioProjectSearchStatus.Text = "Searching project…";
        var matches = await Task.Run(() => ProjectSearch.Search(project.Root, query, _lifetime.Token));
        if (gen != _studioSearchGeneration || _closing) return;
        StudioProjectSearchList.ItemsSource = matches;
        StudioProjectSearchStatus.Text = matches.Count == 0
            ? $"No matches for “{query}”."
            : matches.Count == 1 ? "1 match" : $"{matches.Count} matches";
    }

    private void OnStudioProjectSearchItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is not ProjectSearchMatch match) return;
        var queryLen = StudioProjectSearchInput.Text.Trim().Length;
        OpenStudioFile(match.FullPath, reload: false, selectOffset: match.CharOffset, selectLength: queryLen);
    }

    private async Task PromptCreateStudioFolderAsync()
    {
        if (_studio.Project is not { } project || _studio.Folder is not { } folder || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var box = new TextBox { PlaceholderText = "e.g., services", MaxLength = 100 };
            AutomationProperties.SetAutomationId(box, "StudioNewFolderInput");
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "New Subfolder",
                Content = box,
                PrimaryButtonText = "Create",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "StudioNewFolderDialog");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var created = FileOperations.CreateFolder(folder.Path, box.Text);
            var refreshed = await Task.Run(() => ProjectDisk.ReadFolder(project, folder.Path, _lifetime.Token));
            ApplyStudioFolder(refreshed, created);
            StudioMessageText($"Created folder {Path.GetFileName(created)}.");
            _ = RefreshStudioGitAsync();
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            StudioMessageText(ex.Message);
        }
        finally { _modalDialogOpen = false; }
    }

    private async Task PromptRenameStudioItemAsync()
    {
        if (_studio.Project is not { } project || _studio.Folder is not { } folder || StudioSelection is not { } sel || Root.XamlRoot is not { } root)
            return;
        _modalDialogOpen = true;
        try
        {
            var box = new TextBox { Text = sel.Name, MaxLength = 120 };
            box.SelectAll();
            AutomationProperties.SetAutomationId(box, "StudioRenameInput");
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = $"Rename “{sel.Name}”",
                Content = box,
                PrimaryButtonText = "Rename",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "StudioRenameDialog");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var oldPath = sel.Entry.Path;
            var renamed = FileOperations.RenameItem(oldPath, box.Text);
            var refreshed = await Task.Run(() => ProjectDisk.ReadFolder(project, folder.Path, _lifetime.Token));
            ApplyStudioFolder(refreshed, renamed);
            foreach (var tab in _studioTabs.Where(t => string.Equals(t.Document.Path, oldPath, StringComparison.OrdinalIgnoreCase)).ToArray())
            {
                tab.Document = tab.Document with { Path = renamed };
                UpdateStudioTabHeader(tab);
                if (tab == ActiveStudioTab)
                {
                    _studio.SetDocument(tab.Document);
                    RenderStudioDocument();
                }
            }
            StudioMessageText($"Renamed to {Path.GetFileName(renamed)}.");
            _ = RefreshStudioGitAsync();
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            StudioMessageText(ex.Message);
        }
        finally { _modalDialogOpen = false; }
    }

    private async Task PromptDeleteStudioItemAsync()
    {
        var selected = SelectedStudioEntries;
        if (_studio.Project is not { } project || _studio.Folder is not { } folder || selected.Length == 0 || Root.XamlRoot is not { } root)
            return;
        _modalDialogOpen = true;
        try
        {
            var summary = selected.Length == 1
                ? $"Move “{selected[0].Name}” to the Windows Recycle Bin?"
                : $"Move {selected.Length} selected workspace items to the Windows Recycle Bin?";
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Move to Recycle Bin?",
                Content = new TextBlock { Text = summary, TextWrapping = TextWrapping.Wrap },
                PrimaryButtonText = "Move to Recycle Bin",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dialog, "StudioDeleteDialog");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var victims = selected.Select(s => s.Entry.Path).ToArray();
            foreach (var victim in victims) FileOperations.MoveToRecycleBin(victim);

            var tabsClosed = false;
            foreach (var victim in victims)
            {
                if (_studioTabs.Find(t => string.Equals(t.Document.Path, victim, StringComparison.OrdinalIgnoreCase)) is { } openTab)
                {
                    _changingStudioTabs = true;
                    _studioTabs.Remove(openTab);
                    StudioTabStrip.TabItems.Remove(openTab.Item);
                    _changingStudioTabs = false;
                    tabsClosed = true;
                }
            }
            if (tabsClosed)
            {
                if (_studioTabs.Count > 0)
                {
                    var next = _studioTabs[0];
                    StudioTabStrip.SelectedItem = next.Item;
                    _studio.SetDocument(next.Document);
                    _studio.Edit(next.Draft);
                }
                else
                {
                    _studio.SetDocument(null);
                }
                RenderStudioDocument();
            }
            _studioSelectMode = false;
            StudioProjectList.SelectionMode = ListViewSelectionMode.Extended;
            var refreshed = await Task.Run(() => ProjectDisk.ReadFolder(project, folder.Path, _lifetime.Token));
            ApplyStudioFolder(refreshed, null);
            StudioMessageText(selected.Length == 1 ? $"Moved {selected[0].Name} to Recycle Bin." : $"Moved {selected.Length} items to Recycle Bin.");
            _ = RefreshStudioGitAsync();
        }
        catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
        {
            StudioMessageText(ex.Message);
        }
        finally { _modalDialogOpen = false; }
    }

    private void CopySelectedStudioPath()
    {
        if (StudioSelection is not { } sel) return;
        var pkg = new Windows.ApplicationModel.DataTransfer.DataPackage();
        pkg.SetText(sel.Entry.Path);
        Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(pkg);
        StudioMessageText("Copied path to clipboard.");
    }

    private async void OnStudioGitStageToggleClick(object sender, RoutedEventArgs args)
    {
        if (_studio.Project is not { } project || sender is not FrameworkElement { Tag: GitFileChange change }) return;
        var root = project.Root;
        var res = change.IsStaged && !change.HasUnstaged
            ? await Task.Run(() => StudioGit.UnstageAsync(root, change.Path, _lifetime.Token))
            : await Task.Run(() => StudioGit.StageAsync(root, change.Path, _lifetime.Token));
        if (res.ExitCode != 0 && !string.IsNullOrWhiteSpace(res.Output))
        {
            StudioMessageText(res.Output.Trim());
        }
        await RefreshStudioGitAsync();
    }

    private void OnStudioGitCommitMessageChanged(object sender, TextChangedEventArgs args) => RefreshCommands();

    private async Task CommitStudioGitAsync()
    {
        if (_studio.Project is not { } project) return;
        var msg = StudioGitCommitMessage.Text.Trim();
        if (string.IsNullOrEmpty(msg)) return;

        var root = project.Root;
        var res = await Task.Run(() => StudioGit.CommitAsync(root, msg, _lifetime.Token));
        if (res.ExitCode == 0)
        {
            StudioGitCommitMessage.Text = "";
            StudioMessageText("Committed staged changes.");
        }
        else
        {
            StudioMessageText(string.IsNullOrWhiteSpace(res.Output) ? "Git commit failed. Stage files first." : res.Output.Trim().Split('\n')[0]);
        }
        await RefreshStudioGitAsync();
    }

    private async Task PromptCreateStudioFileAsync()
    {
        if (Root.XamlRoot is not { } root) return;
        if (_studio.Project is not { } project || _studio.Folder is not { } folder)
        {
            var dest = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, "untitled.txt", "Source / Text File", ".txt", _lifetime.Token);
            if (string.IsNullOrWhiteSpace(dest)) return;
            if (FileExclusionFilter.ShouldExclude(dest) || !StudioText.Supports(dest))
            {
                StudioMessageText("Choose a valid non-excluded UTF-8 source/text file path.");
                return;
            }
            try
            {
                if (!File.Exists(dest))
                {
                    using (File.Open(dest, FileMode.CreateNew, FileAccess.Write, FileShare.None)) { }
                }
                await OpenStandaloneStudioFileAsync(dest);
            }
            catch (Exception ex) when (IsStudioError(ex)) { ReportStudioError(ex, "create the file"); }
            return;
        }
        var box = new TextBox
        {
            PlaceholderText = "e.g., notes.txt or Main.cs",
            MaxLength = 120,
        };
        AutomationProperties.SetAutomationId(box, "StudioNewFileNameInput");
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "New File",
            Content = box,
            PrimaryButtonText = "Create",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

        var fileName = box.Text.Trim();
        if (string.IsNullOrEmpty(fileName) ||
            fileName != Path.GetFileName(fileName) ||
            fileName.Contains("..") ||
            FileExclusionFilter.ShouldExclude(fileName) ||
            !StudioText.Supports(fileName))
        {
            StudioMessageText("Enter a valid UTF-8 source/text filename without path separators (e.g., notes.txt, app.cs).");
            return;
        }

        var fullPath = Path.Combine(folder.Path, fileName);
        if (File.Exists(fullPath))
        {
            StudioMessageText($"{fileName} already exists in this folder.");
            return;
        }

        try
        {
            using (File.Open(fullPath, FileMode.CreateNew, FileAccess.Write, FileShare.None)) { }
            var refreshed = await Task.Run(() => ProjectDisk.ReadFolder(project, folder.Path, _lifetime.Token));
            ApplyStudioFolder(refreshed, fullPath);
            OpenStudioFile(fullPath, reload: false);
            _ = RefreshStudioGitAsync();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            StudioMessageText($"Couldn’t create {fileName}. Check folder permissions.");
        }
    }
}
