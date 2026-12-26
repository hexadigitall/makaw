using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private string _profilePath = "";
    private string _themePreference = "System";
    private bool _modalDialogOpen;
    private CancellationTokenSource? _updateCts;

    private sealed class ShellPreferencesDto
    {
        public string Theme { get; set; } = "System";
    }

    private string ShellPreferencesPath => Path.Combine(_profilePath, "shell-prefs.json");

    private Control[] RegisterHelpAndThemeCommands()
    {
        Add("HelpShortcuts", () => _ = ShowShortcutsDialogAsync(), () => _initialized && !_closing && !_studioClosePrompt,
            VirtualKey.F1, VirtualKeyModifiers.None);
        Add("CheckUpdates", () => _ = ShowUpdateDialogAsync(), () => _unified && _initialized && !_closing && !_studioClosePrompt);
        Add("AboutMakaw", () => _ = ShowAboutDialogAsync(), () => _initialized && !_closing && !_studioClosePrompt);
        Add("ThemeSystem", () => ApplyThemePreference("System"), () => _initialized && !_closing);
        Add("ThemeDark", () => ApplyThemePreference("Dark"), () => _initialized && !_closing);
        Add("ThemeLight", () => ApplyThemePreference("Light"), () => _initialized && !_closing);

        CheckUpdatesMenu.Visibility = _unified ? Visibility.Visible : Visibility.Collapsed;
        return [HelpShortcutsMenu, CheckUpdatesMenu, AboutMakawMenu, ThemeSystemMenu, ThemeDarkMenu, ThemeLightMenu];
    }

    private string ReadShellThemePreference()
    {
        if (string.IsNullOrEmpty(_profilePath)) return "System";
        try
        {
            var settings = MakawSettingsStore.Read(_profilePath);
            if (settings.Theme is "Dark" or "Light" or "System" &&
                File.Exists(Path.Combine(_profilePath, "makaw-settings.json")))
            {
                return settings.Theme;
            }
            if (!File.Exists(ShellPreferencesPath)) return "System";
            var parsed = JsonSerializer.Deserialize<ShellPreferencesDto>(File.ReadAllText(ShellPreferencesPath));
            if (parsed?.Theme is "Dark" or "Light" or "System")
            {
                return parsed.Theme;
            }
        }
        catch { }
        return "System";
    }

    private void LoadShellPreferences()
    {
        if (!string.IsNullOrEmpty(_profilePath))
        {
            var settings = MakawSettingsStore.Read(_profilePath);
            if (settings.Theme is "Dark" or "Light" or "System")
            {
                _themePreference = settings.Theme;
                return;
            }
        }
        _themePreference = ReadShellThemePreference();
    }

    private void SaveShellPreferences()
    {
        if (string.IsNullOrEmpty(_profilePath)) return;
        try
        {
            Directory.CreateDirectory(_profilePath);
            File.WriteAllText(ShellPreferencesPath, JsonSerializer.Serialize(new ShellPreferencesDto { Theme = _themePreference }));
            var cur = _appSettingsLoaded ? _appSettings : MakawSettingsStore.Read(_profilePath);
            if (!string.Equals(cur.Theme, _themePreference, StringComparison.Ordinal))
            {
                cur.Theme = _themePreference;
                _appSettings = cur;
                MakawSettingsStore.Save(_profilePath, cur);
            }
        }
        catch { }
    }

    private void ApplyThemePreference(string pref, bool save = true)
    {
        _themePreference = pref is "Dark" or "Light" ? pref : "System";
        var targetTheme = _themePreference switch
        {
            "Dark" => ElementTheme.Dark,
            "Light" => ElementTheme.Light,
            _ => ElementTheme.Default,
        };
        var themeChanged = Root.RequestedTheme != targetTheme;
        if (themeChanged) Root.RequestedTheme = targetTheme;
        var isSystem = _themePreference == "System";
        var isDark = _themePreference == "Dark";
        var isLight = _themePreference == "Light";
        if (ThemeSystemMenu.IsChecked != isSystem) ThemeSystemMenu.IsChecked = isSystem;
        if (ThemeDarkMenu.IsChecked != isDark) ThemeDarkMenu.IsChecked = isDark;
        if (ThemeLightMenu.IsChecked != isLight) ThemeLightMenu.IsChecked = isLight;
        if (themeChanged || !_titleBarThemeApplied) ApplyTitleBarTheme();
        if (save) SaveShellPreferences();
    }

    private async Task ShowShortcutsDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var stack = new StackPanel { Spacing = 10, Padding = new Thickness(0, 0, 12, 0) };

            void AddGroup(string heading, params (string Keys, string Description)[] rows)
            {
                stack.Children.Add(new TextBlock
                {
                    Text = heading,
                    FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                    FontSize = 13,
                    Margin = new Thickness(0, stack.Children.Count > 0 ? 6 : 0, 0, 2),
                });
                foreach (var (keys, desc) in rows)
                {
                    var row = new Grid { ColumnSpacing = 12 };
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(196) });
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    var keyText = new TextBlock
                    {
                        Text = keys,
                        FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Code, Consolas"),
                        FontSize = 12,
                        Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["AccentTextFillColorPrimaryBrush"],
                    };
                    var descText = new TextBlock
                    {
                        Text = desc,
                        FontSize = 12,
                        TextWrapping = TextWrapping.Wrap,
                        Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
                    };
                    Grid.SetColumn(descText, 1);
                    row.Children.Add(keyText);
                    row.Children.Add(descText);
                    stack.Children.Add(row);
                }
            }

            AddGroup("Global Navigation & Windows",
                ("Alt + Menu / Tab", "Show AccessKey KeyTips across every menu bar & ribbon"),
                ("Ctrl+K / Ctrl+P", "Open Command Palette / Quick Open"),
                ("Ctrl+1 .. Ctrl+6", "Perch, Lounge, Folio, Compass, Anvil, or Iris"),
                ("Alt+Left / Alt+Up", "Back within workspace / Up to parent folder"),
                ("Ctrl+`", "Toggle Anvil Shell (Terminal) from any workspace"),
                ("F11 / F1", "Full-Screen canvas / Keyboard Shortcuts"),
                ("Ctrl+O / Ctrl+Shift+O", "Open File / Open Folder"));

            AddGroup("Compass (Browser)",
                ("Ctrl+T / Ctrl+W / Ctrl+Tab", "New Tab / Close Tab / Cycle Tabs"),
                ("Ctrl+Shift+N / Ctrl+Shift+T", "New Private Tab / Reopen Closed Tab"),
                ("Ctrl+L / Alt+Left, Right", "Focus Omnibox / Web Back & Forward"),
                ("Ctrl+D / Ctrl+Shift+B", "Bookmark current page / Toggle Bookmarks Bar"),
                ("Ctrl+F / Ctrl+H / Ctrl+J", "Find on Page / History / Downloads"),
                ("Ctrl+Shift+A / Ctrl+ +/−/0", "Toggle AI Assistant / Zoom"));

            AddGroup("Folio (Documents, Shelf, Jot & Lounge/Iris)",
                ("Ctrl+N / Ctrl+L", "New Document / Focus Folio file filter"),
                ("Ctrl+C / Ctrl+X / Ctrl+V", "Copy / Cut / Paste files in Folio library"),
                ("F2 / Del / F5", "Rename, Recycle-Bin Delete, or Refresh folder"),
                ("Ctrl+S / Ctrl+Z / Ctrl+Y / Ctrl+Shift+Z", "Save, Undo & Redo across Docs, Sheets, Slides, TeX & Jot"),
                ("Ctrl+F / Ctrl+H", "Find or Find & Replace in Folio & Readers"),
                ("F5 / Shift+F5 / Ctrl+I", "Present Slides / Toggle PDF Inspector"),
                ("Ctrl+ +/−/0", "Zoom PDF or Iris Lightbox"),
                ("Space / K, J / L, S, F", "Cinema Play/Pause, -10s/+10s seek, Subtitles, Full-Screen"),
                ("Left / Right, R", "Iris Previous / Next Photo, Rotate 90°"));

            AddGroup("Anvil (Code Studio & Shell)",
                ("Ctrl+N / Ctrl+S / Ctrl+W / Ctrl+Tab", "New File / Save / Close / Cycle Tabs"),
                ("Ctrl+F / Ctrl+Shift+F", "Find & Replace in file / Find in all project files"),
                ("Ctrl+/", "Toggle line comment in editor"),
                ("Ctrl+B", "Toggle Project Explorer"),
                ("Ctrl+Shift+G / Ctrl+Shift+R", "GitHub & Remotes / Remote SFTP Files"),
                ("Ctrl+Shift+E / Ctrl+Shift+M", "Shell Ecosystem Hub / Maximize Shell"),
                ("F5", "Run active .ps1 / .py / .js / .bat / .sh script in Shell"));

            var scroll = new ScrollViewer
            {
                MinWidth = 480,
                MaxHeight = 420,
                Content = stack,
            };

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Keyboard Shortcuts",
                Content = scroll,
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dialog, "ShortcutsDialog");
            await dialog.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
        }
    }

    private async Task ShowAboutDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        var openUpdater = false;
        try
        {
            var ver = DesktopUpdateService.CurrentVersion;
            var stack = new StackPanel { Spacing = 8 };
            stack.Children.Add(new TextBlock
            {
                Text = $"Makaw Desktop v{ver.Major}.{ver.Minor}.{ver.Build}",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["BodyStrongTextBlockStyle"],
            });
            stack.Children.Add(new TextBlock
            {
                Text = "Windows 11 x64 · Native WinUI 3 / Windows App SDK",
                Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            });
            stack.Children.Add(new TextBlock
            {
                Text = "Five Integrated Systems: Home · Media · Documents · Browser · Studio",
                TextWrapping = TextWrapping.Wrap,
            });
            if (!string.IsNullOrEmpty(_profilePath))
            {
                stack.Children.Add(new TextBlock
                {
                    Text = $"Profile: {_profilePath}",
                    FontSize = 12,
                    TextWrapping = TextWrapping.Wrap,
                    Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorTertiaryBrush"],
                });
            }

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "About Makaw",
                Content = stack,
                PrimaryButtonText = _unified ? "Check for Updates" : "",
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dialog, "AboutDialog");
            if (await dialog.ShowAsync() == ContentDialogResult.Primary && _unified)
            {
                openUpdater = true;
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
        }

        if (openUpdater && !_closing)
        {
            await ShowUpdateDialogAsync();
        }
    }

    private async Task ShowUpdateDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        _updateCts?.Dispose();
        _updateCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var cts = _updateCts;

        var current = DesktopUpdateService.CurrentVersion;
        var currentStr = $"{current.Major}.{current.Minor}.{current.Build}";

        var statusText = new TextBlock
        {
            Text = $"Checking for Windows updates (current v{currentStr})…",
            TextWrapping = TextWrapping.Wrap,
            Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["BodyStrongTextBlockStyle"],
        };
        AutomationProperties.SetAutomationId(statusText, "UpdateStatusText");

        var detailsText = new TextBlock
        {
            Text = "Checking isolated windows-v* releases on GitHub…",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 12,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(detailsText, "UpdateDetailsText");

        var progressBar = new ProgressBar
        {
            IsIndeterminate = true,
            Minimum = 0,
            Maximum = 100,
            Visibility = Visibility.Visible,
        };
        AutomationProperties.SetAutomationId(progressBar, "UpdateProgress");

        var content = new StackPanel { Spacing = 10, MinWidth = 380 };
        content.Children.Add(statusText);
        content.Children.Add(progressBar);
        content.Children.Add(detailsText);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Makaw Windows Updates",
            Content = content,
            PrimaryButtonText = "Download",
            IsPrimaryButtonEnabled = false,
            SecondaryButtonText = "Releases Page",
            CloseButtonText = "Close",
            DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dialog, "UpdateDialog");

        DesktopUpdateInfo? availableUpdate = null;
        var downloading = false;

        dialog.PrimaryButtonClick += async (_, args) =>
        {
            if (availableUpdate is null || downloading) return;
            args.Cancel = true;
            downloading = true;
            dialog.IsPrimaryButtonEnabled = false;
            progressBar.IsIndeterminate = false;
            progressBar.Value = 0;
            progressBar.Visibility = Visibility.Visible;
            statusText.Text = $"Downloading {availableUpdate.AssetName ?? availableUpdate.Tag}…";

            try
            {
                var updatesDir = Path.Combine(_profilePath, "updates");
                var progress = new Progress<double>(pct =>
                {
                    progressBar.Value = Math.Clamp(pct * 100, 0, 100);
                });
                var savedPath = await DesktopUpdateService.DownloadUpdateAsync(availableUpdate, updatesDir, progress, cts.Token);
                progressBar.Value = 100;
                statusText.Text = $"Downloaded {Path.GetFileName(savedPath)}";
                detailsText.Text = $"Saved to {savedPath}. Revealing in Explorer…";
                try { Explorer.RevealFile(savedPath); } catch { }
            }
            catch (OperationCanceledException)
            {
                statusText.Text = "Update download cancelled.";
            }
            catch (Exception ex)
            {
                statusText.Text = "Download failed.";
                detailsText.Text = ex.Message;
                dialog.IsPrimaryButtonEnabled = true;
            }
            finally
            {
                downloading = false;
            }
        };

        dialog.SecondaryButtonClick += (_, _) =>
        {
            var targetUrl = availableUpdate?.ReleasePageUrl ?? DesktopUpdateService.ReleasesPageUrl;
            try
            {
                Process.Start(new ProcessStartInfo(targetUrl) { UseShellExecute = true });
            }
            catch { }
        };

        _ = Task.Run(async () =>
        {
            EnsureAppSettingsLoaded();
            var includeBeta = string.Equals(_appSettings.UpdateChannel, "Beta", StringComparison.OrdinalIgnoreCase);
            var result = await DesktopUpdateService.CheckForUpdateAsync(cts.Token, includeBeta);
            DispatcherQueue.TryEnqueue(() =>
            {
                if (cts.IsCancellationRequested || _closing) return;
                progressBar.Visibility = Visibility.Collapsed;
                progressBar.IsIndeterminate = false;

                switch (result.Status)
                {
                    case DesktopUpdateStatus.Available when result.Update is { } info:
                        availableUpdate = info;
                        var remoteStr = $"{info.Version.Major}.{info.Version.Minor}.{info.Version.Build}";
                        statusText.Text = $"Update available: Makaw Windows v{remoteStr}";
                        var notes = string.IsNullOrWhiteSpace(info.ReleaseNotes)
                            ? $"Tag {info.Tag} is ready to download."
                            : info.ReleaseNotes.Trim();
                        if (notes.Length > 420) notes = notes[..420] + "…";
                        detailsText.Text = info.AssetName is not null
                            ? $"Package: {info.AssetName}\n\n{notes}"
                            : notes;
                        dialog.IsPrimaryButtonEnabled = !string.IsNullOrWhiteSpace(info.DownloadUrl);
                        break;

                    case DesktopUpdateStatus.UpToDate:
                        statusText.Text = $"Makaw Windows v{currentStr} is up to date.";
                        detailsText.Text = result.Update is { } latest
                            ? $"Latest Windows release channel tag: {latest.Tag}."
                            : "No newer windows-v* release was found.";
                        break;

                    default:
                        statusText.Text = "Could not check for updates.";
                        detailsText.Text = result.ErrorMessage ?? "Check your internet connection or open GitHub Releases.";
                        break;
                }
            });
        }, cts.Token);

        try
        {
            await dialog.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            cts.Cancel();
            cts.Dispose();
            if (ReferenceEquals(_updateCts, cts)) _updateCts = null;
            _modalDialogOpen = false;
        }
    }
}
