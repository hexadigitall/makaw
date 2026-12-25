using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Security.Credentials.UI;
using Windows.System;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private readonly PrivacyGateSession _privacySession = new();
    private MakawAppSettings _appSettings = new();
    private bool _appSettingsLoaded;
    private DispatcherQueueTimer? _toastTimer;
    private bool _homeAllSystemsMode;

    private Control[] RegisterPrivacyAndSettingsCommands()
    {
        if (!_unified) return [];

        EnsureAppSettingsLoaded();

        Add("OpenSettings", () => _ = ShowUnifiedSettingsDialogAsync(),
            () => _unified && _initialized && !_closing && !_modalDialogOpen,
            (VirtualKey)188, VirtualKeyModifiers.Control);
        Add("OpenPrivateVault", () => _ = ShowPrivateVaultDialogAsync(),
            () => _unified && _initialized && !_closing && !_modalDialogOpen);
        Add("OpenPasswordManager", () => _ = ShowPasswordManagerDialogAsync(),
            () => _unified && _initialized && !_closing && !_modalDialogOpen);
        Add("LockPrivacyGate", LockPrivacyGate,
            () => _unified && _initialized && !_closing);

        Add("HomeActivityDocs", () => SetHomeActivityMode(allSystems: false),
            () => _unified && CanWork);
        Add("HomeActivityAll", () => SetHomeActivityMode(allSystems: true),
            () => _unified && CanWork);

        return
        [
            HomeActivityDocsToggle, HomeActivityAllToggle,
            BrowserPasswordsButton
        ];
    }

    private void EnsureAppSettingsLoaded()
    {
        if (_appSettingsLoaded || string.IsNullOrEmpty(_profilePath)) return;
        _appSettingsLoaded = true;
        _appSettings = MakawSettingsStore.Read(_profilePath);
        BrowserContentShield.Enabled = _appSettings.ContentShieldEnabled;
    }

    // ==================== 1. NON-INTRUSIVE GLOBAL TOAST ====================

    private void ShowMakawToast(string message)
    {
        if (!_unified || !_initialized || _closing || string.IsNullOrWhiteSpace(message) ||
            MakawToastText is null || MakawToastBorder is null) return;
        MakawToastText.Text = message;
        MakawToastBorder.Visibility = Visibility.Visible;

        _toastTimer ??= CreateToastTimer();
        _toastTimer.Stop();
        _toastTimer.Start();
    }

    private DispatcherQueueTimer CreateToastTimer()
    {
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(3.5);
        timer.IsRepeating = false;
        timer.Tick += (_, _) =>
        {
            if (MakawToastBorder is not null) MakawToastBorder.Visibility = Visibility.Collapsed;
        };
        return timer;
    }

    // ==================== 2. PRIVACY GATE (WD-PARITY-PVGATE) ====================

    private async Task<bool> EnsurePrivacyGateUnlockedAsync(string reason)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return false;
        _modalDialogOpen = true;
        try
        {
            return await EnsurePrivacyGateUnlockedInternalAsync(reason, root);
        }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task<bool> EnsurePrivacyGateUnlockedInternalAsync(string reason, XamlRoot root)
    {
        if (_privacySession.IsUnlocked(DateTimeOffset.UtcNow)) return true;
        if (string.IsNullOrEmpty(_profilePath)) return false;

        var configured = PrivacyGateService.IsConfigured(_profilePath);
        var cfg = PrivacyGateService.ReadConfig(_profilePath);

        if (!configured)
        {
            var pinBox = new PasswordBox
            {
                Header = "Create a Privacy PIN (4+ digits or characters)",
                PlaceholderText = "Enter PIN",
            };
            var confirmBox = new PasswordBox
            {
                Header = "Confirm Privacy PIN",
                PlaceholderText = "Re-enter PIN",
            };
            var status = new TextBlock
            {
                Text = $"Set a PIN to protect {reason}. Access stays locked if you cancel.",
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(pinBox, "PrivacyGatePinBox");
            AutomationProperties.SetAutomationId(confirmBox, "PrivacyGateConfirmBox");
            AutomationProperties.SetAutomationId(status, "PrivacyGateStatusLabel");

            var panel = new StackPanel
            {
                Spacing = 10,
                MinWidth = 360,
                Children = { status, pinBox, confirmBox },
            };

            var pinOk = false;
            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Set Up Privacy Gate",
                Content = panel,
                PrimaryButtonText = "Set PIN & Unlock",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dlg, "PrivacyGateDialog");
            dlg.PrimaryButtonClick += (_, args) =>
            {
                var p1 = pinBox.Password.Trim();
                var p2 = confirmBox.Password.Trim();
                if (p1.Length < 4)
                {
                    status.Text = "PIN must be at least 4 characters.";
                    args.Cancel = true;
                    return;
                }
                if (!string.Equals(p1, p2, StringComparison.Ordinal))
                {
                    status.Text = "PIN entries did not match. Try again.";
                    args.Cancel = true;
                    return;
                }

                PrivacyGateService.SetPin(_profilePath, p1, _appSettings.PrivacyGateTimeoutSeconds, _appSettings.AutoLockOnMinimize);
                _privacySession.GrantUnlock(DateTimeOffset.UtcNow, _appSettings.PrivacyGateTimeoutSeconds);
                pinOk = true;
            };

            try
            {
                if (await dlg.ShowAsync() != ContentDialogResult.Primary || !pinOk) return false;
                ShowMakawToast("Privacy Gate PIN set and unlocked");
                return true;
            }
            catch (Exception ex) when (ex is COMException or InvalidOperationException) { return false; }
        }
        else
        {
            var pinBox = new PasswordBox
            {
                Header = "Privacy PIN",
                PlaceholderText = "Enter Privacy PIN",
            };
            var status = new TextBlock
            {
                Text = $"Enter PIN or verify Windows Hello to {reason}.",
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            var helloBtn = new Button
            {
                Content = "Use Windows Hello",
                Visibility = Visibility.Collapsed,
            };
            AutomationProperties.SetAutomationId(pinBox, "PrivacyGatePinBox");
            AutomationProperties.SetAutomationId(status, "PrivacyGateStatusLabel");
            AutomationProperties.SetAutomationId(helloBtn, "PrivacyGateHelloButton");

            var helloVerified = false;
            ContentDialog? currentDialog = null;

            try
            {
                var avail = await UserConsentVerifier.CheckAvailabilityAsync();
                if (avail == UserConsentVerifierAvailability.Available)
                {
                    helloBtn.Visibility = Visibility.Visible;
                }
            }
            catch { }

            helloBtn.Click += async (_, _) =>
            {
                try
                {
                    var verify = await UserConsentVerifier.RequestVerificationAsync($"Unlock Makaw to {reason}");
                    if (verify == UserConsentVerificationResult.Verified)
                    {
                        helloVerified = true;
                        currentDialog?.Hide();
                    }
                    else
                    {
                        status.Text = "Windows Hello verification cancelled or failed.";
                    }
                }
                catch
                {
                    status.Text = "Windows Hello unavailable; enter Privacy PIN.";
                }
            };

            var panel = new StackPanel
            {
                Spacing = 10,
                MinWidth = 360,
                Children = { status, pinBox, helloBtn },
            };

            var pinVerified = false;
            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Privacy Gate Locked",
                Content = panel,
                PrimaryButtonText = "Unlock",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            currentDialog = dlg;
            AutomationProperties.SetAutomationId(dlg, "PrivacyGateDialog");
            dlg.PrimaryButtonClick += (_, args) =>
            {
                if (PrivacyGateService.VerifyPin(_profilePath, pinBox.Password))
                {
                    pinVerified = true;
                    return;
                }
                pinBox.Password = "";
                status.Text = "Incorrect Privacy PIN. Vault stays locked.";
                args.Cancel = true;
            };

            try
            {
                var res = await dlg.ShowAsync();
                if (helloVerified)
                {
                    _privacySession.GrantUnlock(DateTimeOffset.UtcNow, cfg.TimeoutSeconds);
                    ShowMakawToast("Unlocked via Windows Hello");
                    return true;
                }
                if (res == ContentDialogResult.Primary && pinVerified)
                {
                    _privacySession.GrantUnlock(DateTimeOffset.UtcNow, cfg.TimeoutSeconds);
                    return true;
                }
                return false;
            }
            catch (Exception ex) when (ex is COMException or InvalidOperationException) { return false; }
        }
    }

    private void LockPrivacyGate()
    {
        _privacySession.Lock();
        if (!string.IsNullOrEmpty(_profilePath))
        {
            PrivateVaultService.CleanTempArtifacts(_profilePath);
        }
        ShowMakawToast("Privacy Gate locked");
        SetStatus("Privacy Gate locked");
    }

    // ==================== 3. PRIVATE VAULT DIALOG (WD-PARITY-VAULT) ====================

    private async Task ShowPrivateVaultDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            if (!await EnsurePrivacyGateUnlockedInternalAsync("open Private Vault", root))
                return;

            var status = new TextBlock
            {
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(status, "VaultStatusLabel");

            var catCombo = new ComboBox
            {
                ItemsSource = new[] { "All", "Files", "Videos", "Downloads" },
                SelectedIndex = 0,
                MinWidth = 140,
            };
            AutomationProperties.SetAutomationId(catCombo, "VaultCategoryCombo");

            var lockBtn = new Button
            {
                Content = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 6,
                    Children =
                    {
                        new FontIcon { Glyph = "\uE72E", FontSize = 12 },
                        new TextBlock { Text = "Lock Vault" },
                    },
                },
            };
            AutomationProperties.SetName(lockBtn, "Lock Vault");
            AutomationProperties.SetAutomationId(lockBtn, "VaultLockButton");

            var list = new ListView
            {
                Height = 190,
                SelectionMode = ListViewSelectionMode.Single,
            };
            AutomationProperties.SetAutomationId(list, "VaultItemsList");

            var entries = new List<VaultEntry>();

            void ReloadVault(string? selectId = null)
            {
                entries.Clear();
                var cat = catCombo.SelectedItem as string ?? "All";
                entries.AddRange(PrivateVaultService.ListEntries(_profilePath, cat));
                list.ItemsSource = entries.Select(e => e.DisplayLabel).ToArray();
                if (selectId is not null)
                {
                    var idx = entries.FindIndex(e => e.Id == selectId);
                    if (idx >= 0) list.SelectedIndex = idx;
                }
                else if (entries.Count > 0)
                {
                    list.SelectedIndex = 0;
                }
                status.Text = entries.Count == 0
                    ? "Private Vault is empty. Protected payloads use Windows DPAPI inside hidden vault storage."
                    : $"{entries.Count} item(s) secured inside Private Vault (excluded from Folio Recents & search).";
            }

            var srcBox = new TextBox
            {
                Header = "File to Move Into Vault",
                PlaceholderText = @"C:\path\to\file.pdf",
            };
            AutomationProperties.SetAutomationId(srcBox, "VaultSourcePathBox");
            var srcBrowseBtn = new Button { Content = "Browse…", VerticalAlignment = VerticalAlignment.Bottom };
            var addBtn = new Button
            {
                Content = "Move to Vault",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"],
            };
            AutomationProperties.SetAutomationId(addBtn, "VaultAddButton");

            var restoreDirBox = new TextBox
            {
                Header = "Restore Destination Folder",
                Text = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
            };
            AutomationProperties.SetAutomationId(restoreDirBox, "VaultRestoreDirBox");
            var restoreBtn = new Button { Content = "Restore Selected" };
            var deleteBtn = new Button { Content = "Delete Permanently" };
            AutomationProperties.SetAutomationId(restoreBtn, "VaultRestoreButton");
            AutomationProperties.SetAutomationId(deleteBtn, "VaultDeleteButton");

            ContentDialog? dialog = null;

            catCombo.SelectionChanged += (_, _) => ReloadVault();

            srcBrowseBtn.Click += async (_, _) =>
            {
                var picked = await DocumentPicker.PickAnyFileAsync(AppWindow.Id, _lifetime.Token);
                if (!string.IsNullOrEmpty(picked)) srcBox.Text = picked;
            };

            addBtn.Click += async (_, _) =>
            {
                var src = srcBox.Text.Trim();
                if (string.IsNullOrEmpty(src)) { status.Text = "Choose or enter a file path first."; return; }
                try
                {
                    var cat = catCombo.SelectedItem as string ?? "Files";
                    if (cat == "All") cat = "Files";
                    var added = await Task.Run(() => PrivateVaultService.MoveFileToVault(_profilePath, src, cat, deleteOriginal: true));
                    srcBox.Text = "";
                    ReloadVault(added.Id);
                    status.Text = $"Secured '{added.OriginalName}' in Private Vault.";
                    ShowMakawToast($"Moved to Vault: {added.OriginalName}");
                }
                catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException or InvalidOperationException)
                {
                    status.Text = ex.Message;
                }
            };

            restoreBtn.Click += async (_, _) =>
            {
                var idx = list.SelectedIndex;
                if (idx < 0 || idx >= entries.Count) return;
                var target = entries[idx];
                var dest = restoreDirBox.Text.Trim();
                if (string.IsNullOrEmpty(dest)) { status.Text = "Enter a restore destination folder."; return; }
                try
                {
                    var outFile = await Task.Run(() => PrivateVaultService.RestoreFromVault(_profilePath, target.Id, dest));
                    ReloadVault();
                    status.Text = $"Restored '{Path.GetFileName(outFile)}' to {dest}.";
                    ShowMakawToast($"Restored from Vault: {Path.GetFileName(outFile)}");
                }
                catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException or InvalidOperationException)
                {
                    status.Text = ex.Message;
                }
            };

            deleteBtn.Click += (_, _) =>
            {
                var idx = list.SelectedIndex;
                if (idx < 0 || idx >= entries.Count) return;
                var target = entries[idx];
                PrivateVaultService.DeleteFromVault(_profilePath, target.Id);
                ReloadVault();
                status.Text = $"Deleted '{target.OriginalName}' from Private Vault.";
            };

            lockBtn.Click += (_, _) =>
            {
                LockPrivacyGate();
                dialog?.Hide();
            };

            ReloadVault();

            var topBar = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 8,
                Children = { catCombo, lockBtn },
            };

            var srcRow = new Grid { ColumnSpacing = 8 };
            srcRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            srcRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(srcBox, 0);
            Grid.SetColumn(srcBrowseBtn, 1);
            srcRow.Children.Add(srcBox);
            srcRow.Children.Add(srcBrowseBtn);

            var actionRow = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 8,
                Children = { addBtn, restoreBtn, deleteBtn },
            };

            var content = new StackPanel
            {
                Spacing = 10,
                MinWidth = 520,
                Children = { status, topBar, list, srcRow, restoreDirBox, actionRow },
            };

            dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Private Vault",
                Content = content,
                CloseButtonText = "Close",
            };
            AutomationProperties.SetAutomationId(dialog, "PrivateVaultDialog");
            await dialog.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    // ==================== 4. PASSWORD MANAGER & AUTOFILL (WD-PARITY-PASSWORDS) ====================

    private async Task ShowPasswordManagerDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            if (!await EnsurePrivacyGateUnlockedInternalAsync("open Password Manager", root))
                return;

            var status = new TextBlock
            {
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(status, "PwdStatusLabel");

            var activeUrl = InBrowser ? ActiveTab?.Engine?.Address?.AbsoluteUri : null;
            var matchedForSite = PasswordVaultService.FindMatchesForUrl(_profilePath, activeUrl);

            var fillBtn = new Button
            {
                Content = matchedForSite.Count > 0 ? $"Autofill {matchedForSite[0].Host}" : "Autofill Active Page",
                IsEnabled = matchedForSite.Count > 0 && ActiveTab?.Engine?.State == BrowserLoadState.Ready,
            };
            AutomationProperties.SetAutomationId(fillBtn, "PwdFillActiveButton");

            var list = new ListView
            {
                Height = 140,
                SelectionMode = ListViewSelectionMode.Single,
            };
            AutomationProperties.SetAutomationId(list, "PasswordEntriesList");

            var healthText = new TextBlock
            {
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(healthText, "PwdHealthSummaryText");
            var healthBanner = new Border
            {
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(10, 6, 10, 6),
                Background = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"],
                BorderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"],
                BorderThickness = new Thickness(1),
                Child = healthText,
            };

            var entries = new List<PasswordEntry>();
            void ReloadPasswords(string? selectId = null)
            {
                entries.Clear();
                entries.AddRange(PasswordVaultService.ListEntries(_profilePath));
                list.ItemsSource = entries.Select(e => e.DisplayLabel).ToArray();
                if (selectId is not null)
                {
                    var idx = entries.FindIndex(e => e.Id == selectId);
                    if (idx >= 0) list.SelectedIndex = idx;
                }
                else if (entries.Count > 0)
                {
                    list.SelectedIndex = 0;
                }

                var audit = PasswordVaultService.AuditHealth(_profilePath);
                healthText.Text = audit.Summary;

                matchedForSite = PasswordVaultService.FindMatchesForUrl(_profilePath, activeUrl);
                fillBtn.IsEnabled = (matchedForSite.Count > 0 || list.SelectedIndex >= 0) &&
                                    InBrowser && ActiveTab?.Engine?.State == BrowserLoadState.Ready;
                status.Text = $"{entries.Count} saved login(s) (Windows DPAPI encrypted in %PROFILE%\\passwords.dpapi).";
            }

            var originInput = new TextBox
            {
                Header = "Website Origin",
                PlaceholderText = "https://example.com",
                Text = ActiveTab?.Engine?.Address is { } curUri ? $"{curUri.Scheme}://{curUri.IdnHost}" : "",
            };
            var userInput = new TextBox { Header = "Username / Email", PlaceholderText = "user@example.com" };
            var secretInput = new PasswordBox { Header = "Password", PlaceholderText = "Enter or generate password" };
            AutomationProperties.SetAutomationId(originInput, "PwdOriginInput");
            AutomationProperties.SetAutomationId(userInput, "PwdUserInput");
            AutomationProperties.SetAutomationId(secretInput, "PwdSecretInput");

            var genLengthCombo = new ComboBox
            {
                ItemsSource = new[] { "12", "16", "20", "24", "32" },
                SelectedIndex = 2,
                MinWidth = 68,
            };
            var genSymbolsCheck = new CheckBox { Content = "Symbols", IsChecked = true };
            var genBtn = new Button { Content = "Generate Strong" };
            var strengthLabel = new TextBlock
            {
                FontSize = 12,
                VerticalAlignment = VerticalAlignment.Center,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(genLengthCombo, "PwdGenLengthCombo");
            AutomationProperties.SetAutomationId(genSymbolsCheck, "PwdGenSymbolsCheck");
            AutomationProperties.SetAutomationId(genBtn, "PwdGenerateButton");
            AutomationProperties.SetAutomationId(strengthLabel, "PwdStrengthLabel");

            var saveBtn = new Button
            {
                Content = "Save Login",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"],
            };
            var delBtn = new Button { Content = "Delete Selected" };
            var changePinBtn = new Button { Content = "Change PIN…" };
            var importBmBtn = new Button { Content = "Import Bookmarks (.html)…" };
            var importCsvBtn = new Button { Content = "Import Passwords (.csv)…" };
            AutomationProperties.SetAutomationId(saveBtn, "PwdSaveButton");
            AutomationProperties.SetAutomationId(delBtn, "PwdDeleteButton");
            AutomationProperties.SetAutomationId(changePinBtn, "PwdChangePinButton");
            AutomationProperties.SetAutomationId(importBmBtn, "PwdImportBookmarksButton");
            AutomationProperties.SetAutomationId(importCsvBtn, "PwdImportCsvButton");

            var launchChangePin = false;
            ContentDialog? dialog = null;

            secretInput.PasswordChanged += (_, _) =>
            {
                var pwd = secretInput.Password;
                if (string.IsNullOrEmpty(pwd))
                {
                    strengthLabel.Text = "";
                }
                else
                {
                    var (cls, _) = PasswordGeneratorService.ClassifyStrength(pwd);
                    var bits = PasswordGeneratorService.EstimateEntropyBits(pwd);
                    strengthLabel.Text = $"{cls} · {bits} bits";
                }
            };

            genBtn.Click += (_, _) =>
            {
                var len = int.TryParse(genLengthCombo.SelectedItem as string, out var parsed) ? parsed : 20;
                var generated = PasswordGeneratorService.Generate(new PasswordGeneratorOptions(
                    Length: len,
                    Symbols: genSymbolsCheck.IsChecked == true));
                secretInput.Password = generated;
                var pkg = new Windows.ApplicationModel.DataTransfer.DataPackage();
                pkg.SetText(generated);
                Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(pkg);
                ShowMakawToast("Generated & copied strong password");
            };

            changePinBtn.Click += (_, _) =>
            {
                launchChangePin = true;
                dialog?.Hide();
            };

            saveBtn.Click += (_, _) =>
            {
                try
                {
                    var saved = PasswordVaultService.SaveEntry(_profilePath, originInput.Text, userInput.Text, secretInput.Password);
                    secretInput.Password = "";
                    ReloadPasswords(saved.Id);
                    status.Text = $"Saved DPAPI login for {saved.Host}.";
                    ShowMakawToast($"Saved password for {saved.Host}");
                }
                catch (Exception ex) when (ex is ReaderException or IOException or InvalidOperationException)
                {
                    status.Text = ex.Message;
                }
            };

            delBtn.Click += (_, _) =>
            {
                var idx = list.SelectedIndex;
                if (idx < 0 || idx >= entries.Count) return;
                var victim = entries[idx];
                PasswordVaultService.DeleteEntry(_profilePath, victim.Id);
                ReloadPasswords();
                status.Text = $"Removed login for {victim.Host}.";
            };

            fillBtn.Click += async (_, _) =>
            {
                var chosen = matchedForSite.FirstOrDefault();
                if (chosen is null && list.SelectedIndex >= 0 && list.SelectedIndex < entries.Count)
                {
                    var sel = entries[list.SelectedIndex];
                    var verified = PasswordVaultService.FindMatchesForUrl(_profilePath, activeUrl)
                        .FirstOrDefault(m => m.Id == sel.Id);
                    chosen = verified;
                }
                if (chosen is null || ActiveTab?.Engine is not { } eng)
                {
                    status.Text = "No same-site credential matches the active Compass page.";
                    return;
                }
                var filled = await eng.FillCredentialsAsync(chosen.Username, chosen.Password);
                if (filled)
                {
                    ShowMakawToast($"Filled login for {chosen.Host}");
                    dialog?.Hide();
                }
                else
                {
                    status.Text = "No password field detected on the active page.";
                }
            };

            importBmBtn.Click += async (_, _) =>
            {
                var path = await DocumentPicker.PickFileByExtensionsAsync(
                    AppWindow.Id, Microsoft.Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary, [".html", ".htm"], _lifetime.Token);
                if (string.IsNullOrEmpty(path)) return;
                try
                {
                    var html = await File.ReadAllTextAsync(path, _lifetime.Token);
                    var items = PasswordVaultService.ImportNetscapeBookmarksHtml(html);
                    var added = 0;
                    if (_browserLibrary is not null)
                    {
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
                    }
                    status.Text = $"Imported {added} new bookmark(s) ({items.Count} parsed).";
                    ShowMakawToast($"Imported {added} bookmarks");
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    status.Text = ex.Message;
                }
            };

            importCsvBtn.Click += async (_, _) =>
            {
                var path = await DocumentPicker.PickFileByExtensionsAsync(
                    AppWindow.Id, Microsoft.Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary, [".csv"], _lifetime.Token);
                if (string.IsNullOrEmpty(path)) return;
                try
                {
                    var csv = await File.ReadAllTextAsync(path, _lifetime.Token);
                    var res = PasswordVaultService.ImportPasswordsCsv(_profilePath, csv);
                    ReloadPasswords();
                    status.Text = $"Imported {res.Imported} password(s) ({res.Skipped} skipped).";
                    ShowMakawToast($"Imported {res.Imported} passwords");
                }
                catch (Exception ex) when (ex is ReaderException or IOException or UnauthorizedAccessException)
                {
                    status.Text = ex.Message;
                }
            };

            ReloadPasswords();

            var credsRow = new Grid { ColumnSpacing = 8 };
            credsRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            credsRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            Grid.SetColumn(userInput, 0);
            Grid.SetColumn(secretInput, 1);
            credsRow.Children.Add(userInput);
            credsRow.Children.Add(secretInput);

            var genRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { genBtn, genLengthCombo, genSymbolsCheck, strengthLabel } };
            var btns1 = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { saveBtn, fillBtn, delBtn, changePinBtn } };
            var btns2 = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { importBmBtn, importCsvBtn } };

            var panel = new StackPanel
            {
                Spacing = 10,
                MinWidth = 540,
                Children = { status, healthBanner, list, originInput, credsRow, genRow, btns1, btns2 },
            };

            dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Password Manager & Autofill",
                Content = panel,
                CloseButtonText = "Close",
            };
            AutomationProperties.SetAutomationId(dialog, "PasswordManagerDialog");
            await dialog.ShowAsync();
            if (launchChangePin)
            {
                _ = DispatcherQueue.TryEnqueue(() => Execute("ChangePrivacyPin"));
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    // ==================== 5. UNIFIED GLOBAL SETTINGS DIALOG (WD-PARITY-SETTINGS) ====================

    private async Task ShowUnifiedSettingsDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            EnsureAppSettingsLoaded();

            var themes = new[] { "System", "Dark", "Light" };
            var themeCombo = new ComboBox
            {
                Header = "Appearance Theme",
                ItemsSource = themes,
                SelectedIndex = Math.Max(0, Array.IndexOf(themes, _themePreference)),
                HorizontalAlignment = HorizontalAlignment.Stretch,
            };
            AutomationProperties.SetAutomationId(themeCombo, "SettingsThemeCombo");

            var shieldCheck = new CheckBox
            {
                Content = "Enable Compass Content Shield (ad, pop-up & script dialog protection)",
                IsChecked = BrowserContentShield.Enabled,
            };
            AutomationProperties.SetAutomationId(shieldCheck, "SettingsShieldToggle");

            var timeouts = new[] { 30, 60, 180, 300 };
            var timeoutCombo = new ComboBox
            {
                Header = "Privacy Gate Session Timeout",
                ItemsSource = timeouts.Select(s => $"{s} seconds").ToArray(),
                SelectedIndex = Math.Max(0, Array.IndexOf(timeouts, _appSettings.PrivacyGateTimeoutSeconds)),
                HorizontalAlignment = HorizontalAlignment.Stretch,
            };
            AutomationProperties.SetAutomationId(timeoutCombo, "SettingsGateTimeoutCombo");

            var autoLockCheck = new CheckBox
            {
                Content = "Automatically lock Privacy Gate when Makaw is minimized",
                IsChecked = _appSettings.AutoLockOnMinimize,
            };
            AutomationProperties.SetAutomationId(autoLockCheck, "SettingsAutoLockToggle");

            var endpointBox = new TextBox
            {
                Header = "Compass AI Endpoint",
                Text = _assistantSettings.EndpointUrl,
            };
            var modelBox = new TextBox
            {
                Header = "Compass AI Model",
                Text = _assistantSettings.Model,
            };
            AutomationProperties.SetAutomationId(endpointBox, "SettingsEndpointInput");
            AutomationProperties.SetAutomationId(modelBox, "SettingsModelInput");

            var channels = new[] { "Stable", "Beta" };
            var channelCombo = new ComboBox
            {
                Header = "Update Channel",
                ItemsSource = channels,
                SelectedIndex = Math.Max(0, Array.IndexOf(channels, _appSettings.UpdateChannel)),
                HorizontalAlignment = HorizontalAlignment.Stretch,
            };
            AutomationProperties.SetAutomationId(channelCombo, "SettingsChannelCombo");

            var openVaultBtn = new Button { Content = "Open Private Vault…" };
            var openPwdBtn = new Button { Content = "Open Password Manager…" };
            var changePinBtn = new Button { Content = "Change PIN…" };
            var lockNowBtn = new Button { Content = "Lock Gate Now" };
            AutomationProperties.SetAutomationId(openVaultBtn, "SettingsOpenVaultButton");
            AutomationProperties.SetAutomationId(openPwdBtn, "SettingsOpenPasswordsButton");
            AutomationProperties.SetAutomationId(changePinBtn, "SettingsChangePinButton");
            AutomationProperties.SetAutomationId(lockNowBtn, "SettingsLockNowButton");

            var capValues = new[] { 0, 256, 512, 1024, 5120 };
            var capLabels = new[] { "Unlimited", "256 KB/s", "512 KB/s", "1 MB/s", "5 MB/s" };
            var dlCapCombo = new ComboBox
            {
                Header = "Download Bandwidth Cap",
                ItemsSource = capLabels,
                SelectedIndex = Math.Max(0, Array.IndexOf(capValues, _appSettings.DownloadBandwidthCapKBps)),
                HorizontalAlignment = HorizontalAlignment.Stretch,
            };
            AutomationProperties.SetAutomationId(dlCapCombo, "SettingsDownloadCapCombo");

            var launchAfter = "";
            ContentDialog? dlg = null;

            openVaultBtn.Click += (_, _) => { launchAfter = "vault"; dlg?.Hide(); };
            openPwdBtn.Click += (_, _) => { launchAfter = "passwords"; dlg?.Hide(); };
            changePinBtn.Click += (_, _) => { launchAfter = "changepin"; dlg?.Hide(); };
            lockNowBtn.Click += (_, _) => { LockPrivacyGate(); };

            var quickRow = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 8,
                Children = { openVaultBtn, openPwdBtn, changePinBtn, lockNowBtn },
            };

            var stack = new StackPanel
            {
                Spacing = 10,
                MinWidth = 460,
                Children =
                {
                    themeCombo,
                    shieldCheck,
                    timeoutCombo,
                    autoLockCheck,
                    dlCapCombo,
                    endpointBox,
                    modelBox,
                    channelCombo,
                    quickRow,
                },
            };

            dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Makaw Settings",
                Content = new ScrollViewer { MaxHeight = 440, Content = stack },
                PrimaryButtonText = "Save Settings",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dlg, "UnifiedSettingsDialog");

            var res = await dlg.ShowAsync();
            if (res == ContentDialogResult.Primary)
            {
                var chosenTheme = themeCombo.SelectedItem as string ?? "System";
                var shieldEnabled = shieldCheck.IsChecked == true;
                var timeoutIdx = Math.Clamp(timeoutCombo.SelectedIndex, 0, timeouts.Length - 1);
                var autoLock = autoLockCheck.IsChecked == true;
                var channel = channelCombo.SelectedItem as string ?? "Stable";
                var capIdx = Math.Clamp(dlCapCombo.SelectedIndex, 0, capValues.Length - 1);

                _appSettings = new MakawAppSettings
                {
                    Theme = chosenTheme,
                    ContentShieldEnabled = shieldEnabled,
                    PrivacyGateTimeoutSeconds = timeouts[timeoutIdx],
                    AutoLockOnMinimize = autoLock,
                    UpdateChannel = channel,
                    AiEndpointUrl = string.IsNullOrWhiteSpace(endpointBox.Text) ? _assistantSettings.EndpointUrl : endpointBox.Text.Trim(),
                    AiModel = string.IsNullOrWhiteSpace(modelBox.Text) ? _assistantSettings.Model : modelBox.Text.Trim(),
                    DownloadBandwidthCapKBps = capValues[capIdx],
                };
                MakawSettingsStore.Save(_profilePath, _appSettings);
                _segmentedDownloads?.SetBandwidthCapKBps(_appSettings.DownloadBandwidthCapKBps);
                SyncDownloadCapComboSelection();

                ApplyThemePreference(chosenTheme);
                BrowserContentShield.Enabled = shieldEnabled;
                foreach (var tab in _tabs) tab.Engine?.SyncShieldSetting();
                if (PrivacyGateService.IsConfigured(_profilePath))
                {
                    PrivacyGateService.UpdatePolicy(_profilePath, _appSettings.PrivacyGateTimeoutSeconds, autoLock);
                }

                _assistantSettings.EndpointUrl = _appSettings.AiEndpointUrl;
                _assistantSettings.Model = _appSettings.AiModel;
                if (BrowserAssistantEndpointBox is not null) BrowserAssistantEndpointBox.Text = _appSettings.AiEndpointUrl;
                if (BrowserAssistantModelBox is not null) BrowserAssistantModelBox.Text = _appSettings.AiModel;
                SaveAssistantSettings();

                UpdateBrowserSurface();
                ShowMakawToast("Settings saved");
                SetStatus("Saved Makaw Settings");
            }

            if (launchAfter == "vault") _ = DispatcherQueue.TryEnqueue(() => Execute("OpenPrivateVault"));
            else if (launchAfter == "passwords") _ = DispatcherQueue.TryEnqueue(() => Execute("OpenPasswordManager"));
            else if (launchAfter == "changepin") _ = DispatcherQueue.TryEnqueue(() => Execute("ChangePrivacyPin"));
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    // ==================== 6. UNIFIED PERCH ACTIVITY FEED (WD-PARITY-ACTIVITY) ====================

    private void SetHomeActivityMode(bool allSystems)
    {
        _homeAllSystemsMode = allSystems;
        HomeActivityDocsToggle.IsChecked = !allSystems;
        HomeActivityAllToggle.IsChecked = allSystems;
        RecentList.Visibility = allSystems ? Visibility.Collapsed : Visibility.Visible;
        RecentEmpty.Visibility = allSystems
            ? Visibility.Collapsed
            : (RecentList.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed);
        HomeActivityList.Visibility = allSystems ? Visibility.Visible : Visibility.Collapsed;
        if (allSystems) RefreshUnifiedActivityFeed();
    }

    private void RefreshUnifiedActivityFeed()
    {
        if (!_unified || !_initialized || !_homeAllSystemsMode) return;
        EnsureCinemaStateLoaded();
        var items = UnifiedActivityAggregator.BuildFeed(
            _recent,
            _browserHistory,
            _videoWatchHistory,
            _studio.Project?.Root,
            _playingTrack?.Title,
            _playingTrack?.Path);
        HomeActivityList.ItemsSource = items;
    }

    private void OnHomeActivityItemClick(object sender, ItemClickEventArgs args)
    {
        if (args.ClickedItem is not ActivityFeedItem item) return;
        switch (item.System)
        {
            case "Folio":
                RequestOpenFile(item.Target);
                break;
            case "Compass":
                OpenUrlInActiveTab(item.Target);
                break;
            case "Lounge":
            case "LoungeMusic":
                if (File.Exists(item.Target)) RequestOpenFile(item.Target);
                else ShowPanel(ShellPanel.Music);
                break;
            case "Anvil":
                ShowPanel(ShellPanel.Studio);
                break;
        }
    }

    private void DisposePrivacyAndSettingsResources()
    {
        _toastTimer?.Stop();
        _toastTimer = null;
        _privacySession.Lock();
        if (!string.IsNullOrEmpty(_profilePath))
        {
            PrivateVaultService.CleanTempArtifacts(_profilePath);
        }
    }
}
