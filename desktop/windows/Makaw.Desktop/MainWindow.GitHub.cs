using System.Diagnostics;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private Control[] RegisterStudioGitHubCommands()
    {
        if (!_unified) return [];
        Add("StudioGitHubPanel", () => _ = ShowGitHubDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen,
            VirtualKey.G, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        return [];
    }

    private async Task ShowGitHubDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        string? pendingUrl = null;
        try
        {
            var statusText = new TextBlock
            {
                Text = "Inspecting repository...",
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(statusText, "GitHubStatus");
            AutomationProperties.SetLiveSetting(statusText, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);

            var repoSummary = new TextBlock { Text = "Repository: (loading)", TextWrapping = TextWrapping.Wrap, FontSize = 13 };
            AutomationProperties.SetAutomationId(repoSummary, "GitHubRepoSummary");
            var authSummary = new TextBlock { Text = "GitHub CLI: (loading)", TextWrapping = TextWrapping.Wrap, FontSize = 12 };
            AutomationProperties.SetAutomationId(authSummary, "GitHubAuthSummary");

            var refresh = new Button { Content = "Refresh" };
            var fetch = new Button { Content = "Fetch" };
            var pull = new Button { Content = "Pull (Fast-Forward)" };
            var push = new Button { Content = "Push" };
            var open = new Button { Content = "Open on GitHub" };
            AutomationProperties.SetAutomationId(refresh, "GitHubRefreshButton");
            AutomationProperties.SetAutomationId(fetch, "GitHubFetchButton");
            AutomationProperties.SetAutomationId(pull, "GitHubPullButton");
            AutomationProperties.SetAutomationId(push, "GitHubPushButton");
            AutomationProperties.SetAutomationId(open, "GitHubOpenButton");

            var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            buttons.Children.Add(refresh);
            buttons.Children.Add(fetch);
            buttons.Children.Add(pull);
            buttons.Children.Add(push);
            buttons.Children.Add(open);

            var cloneInput = new TextBox
            {
                PlaceholderText = "owner/repo or https://github.com/owner/repo",
                Width = 400,
            };
            AutomationProperties.SetAutomationId(cloneInput, "GitHubCloneInput");
            AutomationProperties.SetName(cloneInput, "GitHub repository to clone");
            var clone = new Button { Content = "Clone..." };
            AutomationProperties.SetAutomationId(clone, "GitHubCloneButton");
            var cloneRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            cloneRow.Children.Add(cloneInput);
            cloneRow.Children.Add(clone);

            var output = new TextBox
            {
                IsReadOnly = true,
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                Height = 180,
                MinHeight = 0,
                FontFamily = new FontFamily("Cascadia Code, Consolas"),
                FontSize = 12,
                PlaceholderText = "Fetch, pull, push or clone output appears here.",
            };
            AutomationProperties.SetAutomationId(output, "GitHubOutput");
            AutomationProperties.SetName(output, "Git operation output");

            var content = new StackPanel { Spacing = 10, Width = 680 };
            content.Children.Add(repoSummary);
            content.Children.Add(authSummary);
            content.Children.Add(buttons);
            content.Children.Add(cloneRow);
            content.Children.Add(output);
            content.Children.Add(statusText);

            ContentDialog? dialog = null;
            var busy = false;
            var canFetch = false;
            var canPullPush = false;
            var canOpen = false;
            var pendingConfirm = "";

            void SetStatus(string message) => statusText.Text = message;
            void ResetConfirm()
            {
                pendingConfirm = "";
                pull.Content = "Pull (Fast-Forward)";
                push.Content = "Push";
                AutomationProperties.SetName(pull, "Pull Fast-Forward");
                AutomationProperties.SetName(push, "Push");
            }
            void ApplyEnabled()
            {
                refresh.IsEnabled = !busy;
                fetch.IsEnabled = !busy && canFetch;
                pull.IsEnabled = !busy && canPullPush;
                push.IsEnabled = !busy && canPullPush;
                open.IsEnabled = !busy && canOpen;
                clone.IsEnabled = !busy;
                cloneInput.IsEnabled = !busy;
            }
            void SetBusy(bool value)
            {
                busy = value;
                if (value) ResetConfirm();
                ApplyEnabled();
            }

            async Task RefreshAsync(bool announce = true)
            {
                if (announce) SetStatus("Inspecting repository and GitHub CLI...");
                try
                {
                    var repoTask = GitHubService.GetRepoInfoAsync(_studio.Project?.Root, _lifetime.Token);
                    var authTask = GitHubService.GetAuthStatusAsync(_lifetime.Token);
                    await Task.WhenAll(repoTask, authTask);
                    var repo = repoTask.Result;
                    var auth = authTask.Result;
                    canFetch = repo.IsRepo && repo.RemoteUrl.Length > 0;
                    canPullPush = repo.IsRepo && repo.Upstream.Length > 0;
                    canOpen = repo.WebUrl.Length > 0;
                    if (!repo.IsRepo)
                    {
                        repoSummary.Text = repo.Error;
                    }
                    else
                    {
                        var lines = new List<string>
                        {
                            $"Repository: {(_studio.Project?.Root ?? repo.Root)}",
                            $"Branch: {repo.Branch}" +
                            (repo.Upstream.Length > 0 ? $" -> {repo.Upstream} (ahead {repo.Ahead}, behind {repo.Behind})" : " (no upstream configured)"),
                            $"Changed files: {repo.ChangedFiles}",
                            $"Remote: {(repo.RemoteUrl.Length > 0 ? repo.RemoteUrl : "(none)")}",
                        };
                        if (repo.OwnerRepo.Length > 0)
                        {
                            var privacy = repo.IsPrivate is { } isPrivate ? (isPrivate ? "private" : "public") : "unknown visibility";
                            lines.Add($"GitHub: {repo.OwnerRepo} ({privacy}) - {repo.WebUrl}");
                            if (repo.Description.Length > 0) lines.Add($"Description: {repo.Description}");
                        }
                        else if (repo.RemoteUrl.Length > 0)
                        {
                            lines.Add("GitHub: remote is not a github.com repository");
                        }
                        repoSummary.Text = string.Join("\n", lines);
                    }
                    authSummary.Text = auth.GhInstalled
                        ? $"GitHub CLI (gh): {(auth.Authenticated ? auth.Detail : auth.Detail)}"
                        : $"GitHub CLI (gh): {auth.Detail}";
                    if (announce) SetStatus("Ready.");
                    ApplyEnabled();
                }
                catch (OperationCanceledException) { SetStatus("Cancelled."); }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
                {
                    SetStatus($"Refresh failed: {ex.Message}");
                }
            }

            async Task RunActionAsync(string label, Func<Task<GitCommandResult>> action, Func<GitCommandResult, string>? format = null)
            {
                if (busy) return;
                SetBusy(true);
                SetStatus($"{label}...");
                output.Text = $"{label}...";
                try
                {
                    var result = await action();
                    output.Text = format is null ? result.Summary : format(result);
                    SetStatus(result.Success ? $"{label} completed." : $"{label} failed (exit {result.ExitCode}{(result.TimedOut ? ", timed out" : "")}).");
                }
                catch (OperationCanceledException) { SetStatus($"{label} cancelled."); }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
                {
                    output.Text = ex.Message;
                    SetStatus($"{label} failed: {ex.Message}");
                }
                finally
                {
                    SetBusy(false);
                    await RefreshAsync(announce: false);
                }
            }

            refresh.Click += async (_, _) => { ResetConfirm(); await RefreshAsync(); };
            fetch.Click += async (_, _) =>
            {
                ResetConfirm();
                if (_studio.Project is not { } project) { SetStatus("Open an Anvil project folder first."); return; }
                await RunActionAsync("Fetch", () => GitHubService.FetchAsync(project.Root, _lifetime.Token));
            };
            pull.Click += async (_, _) =>
            {
                if (_studio.Project is not { } project) { SetStatus("Open an Anvil project folder first."); return; }
                if (pendingConfirm != "pull")
                {
                    ResetConfirm();
                    pendingConfirm = "pull";
                    pull.Content = "Confirm Pull (--ff-only)";
                    AutomationProperties.SetName(pull, "Confirm Pull Fast-Forward Only");
                    SetStatus($"Press Confirm Pull to run git pull --ff-only in {project.Root}.");
                    return;
                }
                ResetConfirm();
                await RunActionAsync("Pull", () => GitHubService.PullAsync(project.Root, _lifetime.Token));
            };
            push.Click += async (_, _) =>
            {
                if (_studio.Project is not { } project) { SetStatus("Open an Anvil project folder first."); return; }
                if (pendingConfirm != "push")
                {
                    ResetConfirm();
                    pendingConfirm = "push";
                    push.Content = "Confirm Push";
                    AutomationProperties.SetName(push, "Confirm Push");
                    SetStatus($"Press Confirm Push to run git push (no force) in {project.Root}.");
                    return;
                }
                ResetConfirm();
                await RunActionAsync("Push", () => GitHubService.PushAsync(project.Root, _lifetime.Token));
            };
            open.Click += (_, _) =>
            {
                if (!canOpen || _studio.Project is null) return;
                _ = OpenRepoInBrowserAsync();
            };
            async Task OpenRepoInBrowserAsync()
            {
                try
                {
                    var repo = await GitHubService.GetRepoInfoAsync(_studio.Project?.Root, _lifetime.Token);
                    if (repo.WebUrl.Length == 0) { SetStatus("No GitHub remote URL is available."); return; }
                    pendingUrl = repo.WebUrl;
                    dialog?.Hide();
                }
                catch (OperationCanceledException) { }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
                {
                    SetStatus($"Could not resolve GitHub URL: {ex.Message}");
                }
            }
            clone.Click += async (_, _) =>
            {
                var spec = cloneInput.Text.Trim();
                var normalized = GitHubService.ValidateCloneSpec(spec);
                if (normalized is null)
                {
                    SetStatus("Enter owner/repo or a GitHub repository URL (no spaces or options).");
                    return;
                }
                string? parent;
                try { parent = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token); }
                catch (Exception ex) when (ex is System.Runtime.InteropServices.COMException or UnauthorizedAccessException or OperationCanceledException)
                {
                    SetStatus("Folder picker was cancelled or unavailable.");
                    return;
                }
                if (parent is null) { SetStatus("Clone cancelled."); return; }
                var target = System.IO.Path.Combine(parent, GitHubService.CloneFolderName(normalized));
                await RunActionAsync("Clone", () => GitHubService.CloneAsync(parent, normalized, _lifetime.Token),
                    result => result.Success ? $"{result.Summary}\nCloned to: {target}\nUse Anvil Open Project to open the cloned folder." : result.Summary);
            };

            var createdDialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Anvil GitHub & Remotes",
                Content = content,
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(createdDialog, "GitHubDialog");
            dialog = createdDialog;
            ApplyEnabled();
            _ = RefreshAsync();
            await createdDialog.ShowAsync();
            if (!string.IsNullOrEmpty(pendingUrl) && !_closing)
            {
                OpenUrlInActiveTab(pendingUrl);
            }
        }
        catch (Exception ex) when (ex is System.Runtime.InteropServices.COMException or InvalidOperationException)
        {
            Debug.WriteLine($"GitHub dialog: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
        finally
        {
            _modalDialogOpen = false;
        }
    }
}
