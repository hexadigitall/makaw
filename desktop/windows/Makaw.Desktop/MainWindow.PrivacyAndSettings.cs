using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using Makaw.Desktop.Data;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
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

        Add("OpenSettings", () => OpenMakawSettings("General"),
            () => _unified && _initialized && !_closing && !_modalDialogOpen,
            (VirtualKey)188, VirtualKeyModifiers.Control);
        Add("OpenBrowserSettings", () => OpenMakawSettings("Browser"),
            () => _unified && _initialized && !_closing && !_modalDialogOpen);
        Add("CloseSettingsPanel", () => { MakawSettingsPanel.Visibility = Visibility.Collapsed; RefreshCommands(); },
            () => _unified && MakawSettingsPanel.Visibility == Visibility.Visible);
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
            BrowserPasswordsButton, BrowserSettingsMenu, ToolSwitchSettingsMenu, SettingsCloseBtn
        ];
    }

    private void EnsureAppSettingsLoaded()
    {
        if (_appSettingsLoaded || string.IsNullOrEmpty(_profilePath)) return;
        _appSettingsLoaded = true;
        _appSettings = MakawSettingsStore.Read(_profilePath);
        _appSettings.ShieldPausedHosts ??= [];
        BrowserContentShield.ApplySettings(_appSettings);
        BrowserAddress.SearchEngineId = string.IsNullOrWhiteSpace(_appSettings.SearchEngine) ? "Google" : _appSettings.SearchEngine;
        BrowserAddress.CustomSearchTemplate = _appSettings.CustomSearchUrl ?? "";
        _bookmarksBarVisible = _appSettings.ShowBookmarksBar;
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

    // ==================== 5. CATEGORIZED FULL-WORKSPACE MAKAW & BROWSER SETTINGS ====================

    private bool _syncingSettingsUi;
    private string _activeSettingsCategory = "General";

    private void OpenMakawSettings(string category = "General")
    {
        if (!_unified || _closing) return;
        EnsureAppSettingsLoaded();
        if (AiToolPanel is not null) AiToolPanel.Visibility = Visibility.Collapsed;
        MakawSettingsPanel.Visibility = Visibility.Visible;
        LoadSettingsIntoPanelUi();
        SelectSettingsCategory(category);
        RefreshCommands();
    }

    private void OnSettingsCategoryClick(object sender, RoutedEventArgs args)
    {
        if (sender is ToggleButton { Tag: string cat })
        {
            SelectSettingsCategory(cat);
        }
    }

    private void SelectSettingsCategory(string category)
    {
        _activeSettingsCategory = category;
        if (!string.IsNullOrEmpty(SettingsSearchBox.Text)) SettingsSearchBox.Text = "";
        ToggleButton[] navButtons =
        [
            SettingsCategoryGeneralBtn, SettingsCategoryBrowserBtn, SettingsCategoryPrivacyBtn,
            SettingsCategoryDownloadsBtn, SettingsCategoryVaultBtn, SettingsCategoryMediaAiBtn,
            SettingsCategorySystemBtn
        ];
        foreach (var b in navButtons)
            b.IsChecked = string.Equals(b.Tag as string, category, StringComparison.OrdinalIgnoreCase);

        SettingsCatGeneral.Visibility = category == "General" ? Visibility.Visible : Visibility.Collapsed;
        SettingsCatBrowser.Visibility = category == "Browser" ? Visibility.Visible : Visibility.Collapsed;
        SettingsCatPrivacy.Visibility = category == "Privacy" ? Visibility.Visible : Visibility.Collapsed;
        SettingsCatDownloads.Visibility = category == "Downloads" ? Visibility.Visible : Visibility.Collapsed;
        SettingsCatVault.Visibility = category == "Vault" ? Visibility.Visible : Visibility.Collapsed;
        SettingsCatMediaAi.Visibility = category == "MediaAi" ? Visibility.Visible : Visibility.Collapsed;
        SettingsCatSystem.Visibility = category == "System" ? Visibility.Visible : Visibility.Collapsed;

        SettingsHeaderTitle.Text = category switch
        {
            "Browser" => "Compass Browser Settings",
            "Privacy" => "Shields & Privacy",
            "Downloads" => "Downloads",
            "Vault" => "Privacy Gate & Vault",
            "MediaAi" => "Media, Audio & AI",
            "System" => "Storage, Updates & About",
            _ => "General & Appearance",
        };
        if (category == "System") RefreshStorageDiagnosticsText();
        if (category == "Privacy") RefreshPausedHostsListUi();
        if (category == "Vault") RefreshPinStatusText();
    }

    private void OnSettingsSearchChanged(object sender, TextChangedEventArgs args)
    {
        if (!_initialized || _closing || SettingsSearchBox is null || SettingsHeaderTitle is null) return;
        var q = SettingsSearchBox.Text.Trim();
        if (q.Length == 0)
        {
            SelectSettingsCategory(_activeSettingsCategory);
            return;
        }
        SettingsHeaderTitle.Text = $"Filtered Settings: “{q}”";
        var all = new (StackPanel Panel, string Text)[]
        {
            (SettingsCatGeneral, "general appearance theme dark light system startup workspace bookmarks bar"),
            (SettingsCatBrowser, "compass browser search engine google duckduckgo bing brave ecosia custom zoom mobile user agent devtools new tab shortcuts history discover permissions password bookmarks"),
            (SettingsCatPrivacy, "shield privacy ad tracker popup annoyance malware clickjacking tabnabbing notification drive-by https do not track paused clear browsing data"),
            (SettingsCatDownloads, "downloads default folder location ask bandwidth cap speed limit segments"),
            (SettingsCatVault, "privacy gate pin timeout auto lock incognito vault password manager"),
            (SettingsCatMediaAi, "media audio lyrics lrc cinema vault ai providers equalizer video"),
            (SettingsCatSystem, "storage cache webview2 profile updates stable beta export import reset shortcuts diagnostics"),
        };
        foreach (var (panel, keywords) in all)
        {
            panel.Visibility = keywords.Contains(q, StringComparison.OrdinalIgnoreCase)
                ? Visibility.Visible
                : Visibility.Collapsed;
        }
    }

    private static void SelectComboByTag(ComboBox combo, string tag)
    {
        for (var i = 0; i < combo.Items.Count; i++)
        {
            if (combo.Items[i] is ComboBoxItem item &&
                string.Equals(item.Tag?.ToString(), tag, StringComparison.OrdinalIgnoreCase))
            {
                combo.SelectedIndex = i;
                return;
            }
        }
        if (combo.Items.Count > 0) combo.SelectedIndex = 0;
    }

    private void LoadSettingsIntoPanelUi()
    {
        _syncingSettingsUi = true;
        try
        {
            SelectComboByTag(SettingsThemeCombo, _themePreference);
            SelectComboByTag(SettingsStartupCombo, _appSettings.StartupBehavior);
            SelectComboByTag(SettingsDefaultWorkspaceCombo, _appSettings.DefaultWorkspace);
            SettingsBookmarksBarToggle.IsChecked = _appSettings.ShowBookmarksBar;

            SelectComboByTag(BrowserSettingsSearchEngineCombo, _appSettings.SearchEngine);
            BrowserSettingsCustomSearchBox.Text = _appSettings.CustomSearchUrl ?? "";
            SelectComboByTag(BrowserSettingsDefaultZoomCombo, _appSettings.DefaultZoomPercent.ToString());
            SelectComboByTag(BrowserSettingsUaCombo, _appSettings.DesktopSiteMode);
            SelectComboByTag(BrowserSettingsPermissionsCombo, _appSettings.SitePermissionDefault);
            BrowserSettingsDevToolsToggle.IsChecked = _appSettings.DevToolsEnabled;
            BrowserSettingsNtpShortcutsToggle.IsChecked = _appSettings.ShowNewTabShortcuts;
            BrowserSettingsNtpHistoryToggle.IsChecked = _appSettings.ShowNewTabRecentHistory;
            BrowserSettingsNtpDiscoverToggle.IsChecked = _appSettings.ShowNewTabDiscover;

            SettingsShieldToggle.IsChecked = _appSettings.ContentShieldEnabled;
            SettingsBlockAdsToggle.IsChecked = _appSettings.BlockAds;
            SettingsBlockTrackersToggle.IsChecked = _appSettings.BlockTrackers;
            SettingsBlockPopupsToggle.IsChecked = _appSettings.BlockPopups;
            SettingsBlockAnnoyancesToggle.IsChecked = _appSettings.BlockAnnoyances;
            SettingsBlockMalwareToggle.IsChecked = _appSettings.BlockMalware;
            SettingsBlockClickjackingToggle.IsChecked = _appSettings.BlockClickjacking;
            SettingsBlockTabnabbingToggle.IsChecked = _appSettings.BlockTabnabbing;
            SettingsBlockNotificationsToggle.IsChecked = _appSettings.BlockNotifications;
            SettingsBlockDriveByToggle.IsChecked = _appSettings.BlockDriveByDownloads;
            SettingsHttpsOnlyToggle.IsChecked = _appSettings.HttpsOnlyMode;
            SettingsDoNotTrackToggle.IsChecked = _appSettings.DoNotTrack;

            BrowserSettingsDownloadDirBox.Text = GetPublicDefaultDownloadFolder();
            SettingsAskWhereToSaveToggle.IsChecked = _appSettings.AskWhereToSave;
            SelectComboByTag(SettingsDownloadCapCombo, _appSettings.DownloadBandwidthCapKBps.ToString());
            SelectComboByTag(SettingsDownloadSegmentsCombo, _appSettings.DownloadSegments.ToString());

            SelectComboByTag(SettingsGateTimeoutCombo, _appSettings.PrivacyGateTimeoutSeconds.ToString());
            SettingsAutoLockToggle.IsChecked = _appSettings.AutoLockOnMinimize;
            SettingsRequirePinIncognitoToggle.IsChecked = _appSettings.RequirePinForIncognito;

            SettingsAutoLyricsToggle.IsChecked = _appSettings.AutoFetchLyrics;
            SettingsSaveLrcToggle.IsChecked = _appSettings.SaveLrcLyrics;
            SettingsHideVaultCinemaToggle.IsChecked = _appSettings.HideVaultInCinema;

            SelectComboByTag(SettingsChannelCombo, _appSettings.UpdateChannel);
            SettingsAutoCheckUpdatesToggle.IsChecked = _appSettings.AutoCheckUpdates;

            RefreshPinStatusText();
            RefreshPausedHostsListUi();
            RefreshStorageDiagnosticsText();
        }
        finally
        {
            _syncingSettingsUi = false;
        }
    }

    private void OnMakawSettingChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_syncingSettingsUi || !_initialized || _closing) return;
        PersistSettingsFromPanelUi();
    }

    private void OnMakawSettingCheckClick(object sender, RoutedEventArgs args)
    {
        if (_syncingSettingsUi || !_initialized || _closing) return;
        PersistSettingsFromPanelUi();
    }

    private void OnMakawSettingLostFocus(object sender, RoutedEventArgs args)
    {
        if (_syncingSettingsUi || !_initialized || _closing) return;
        PersistSettingsFromPanelUi();
    }

    private void PersistSettingsFromPanelUi()
    {
        EnsureAppSettingsLoaded();
        static string TagOf(ComboBox c, string fallback) =>
            (c.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? fallback;

        var theme = TagOf(SettingsThemeCombo, _themePreference);
        _appSettings.Theme = theme;
        _appSettings.StartupBehavior = TagOf(SettingsStartupCombo, "ResumeLast");
        _appSettings.DefaultWorkspace = TagOf(SettingsDefaultWorkspaceCombo, "Home");
        _appSettings.ShowBookmarksBar = SettingsBookmarksBarToggle.IsChecked == true;
        _bookmarksBarVisible = _appSettings.ShowBookmarksBar;

        _appSettings.SearchEngine = TagOf(BrowserSettingsSearchEngineCombo, "Google");
        _appSettings.CustomSearchUrl = BrowserSettingsCustomSearchBox.Text.Trim();
        BrowserAddress.SearchEngineId = _appSettings.SearchEngine;
        BrowserAddress.CustomSearchTemplate = _appSettings.CustomSearchUrl;
        _appSettings.DefaultZoomPercent = int.TryParse(TagOf(BrowserSettingsDefaultZoomCombo, "100"), out var zp) ? zp : 100;
        _appSettings.DesktopSiteMode = TagOf(BrowserSettingsUaCombo, "Desktop");
        _appSettings.SitePermissionDefault = TagOf(BrowserSettingsPermissionsCombo, "Ask");
        _appSettings.DevToolsEnabled = BrowserSettingsDevToolsToggle.IsChecked == true;
        _appSettings.ShowNewTabShortcuts = BrowserSettingsNtpShortcutsToggle.IsChecked == true;
        _appSettings.ShowNewTabRecentHistory = BrowserSettingsNtpHistoryToggle.IsChecked == true;
        _appSettings.ShowNewTabDiscover = BrowserSettingsNtpDiscoverToggle.IsChecked == true;

        _appSettings.ContentShieldEnabled = SettingsShieldToggle.IsChecked == true;
        _appSettings.BlockAds = SettingsBlockAdsToggle.IsChecked == true;
        _appSettings.BlockTrackers = SettingsBlockTrackersToggle.IsChecked == true;
        _appSettings.BlockPopups = SettingsBlockPopupsToggle.IsChecked == true;
        _appSettings.BlockAnnoyances = SettingsBlockAnnoyancesToggle.IsChecked == true;
        _appSettings.BlockMalware = SettingsBlockMalwareToggle.IsChecked == true;
        _appSettings.BlockClickjacking = SettingsBlockClickjackingToggle.IsChecked == true;
        _appSettings.BlockTabnabbing = SettingsBlockTabnabbingToggle.IsChecked == true;
        _appSettings.BlockNotifications = SettingsBlockNotificationsToggle.IsChecked == true;
        _appSettings.BlockDriveByDownloads = SettingsBlockDriveByToggle.IsChecked == true;
        _appSettings.HttpsOnlyMode = SettingsHttpsOnlyToggle.IsChecked == true;
        _appSettings.DoNotTrack = SettingsDoNotTrackToggle.IsChecked == true;
        _appSettings.ShieldPausedHosts = [.. BrowserContentShield.GetPausedHosts()];

        _appSettings.DefaultDownloadFolder = BrowserSettingsDownloadDirBox.Text.Trim();
        _appSettings.AskWhereToSave = SettingsAskWhereToSaveToggle.IsChecked == true;
        _appSettings.DownloadBandwidthCapKBps = int.TryParse(TagOf(SettingsDownloadCapCombo, "0"), out var cap) ? cap : 0;
        _appSettings.DownloadSegments = int.TryParse(TagOf(SettingsDownloadSegmentsCombo, "4"), out var segs) ? segs : 4;

        _appSettings.PrivacyGateTimeoutSeconds = int.TryParse(TagOf(SettingsGateTimeoutCombo, "60"), out var tsec) ? tsec : 60;
        _appSettings.AutoLockOnMinimize = SettingsAutoLockToggle.IsChecked == true;
        _appSettings.RequirePinForIncognito = SettingsRequirePinIncognitoToggle.IsChecked == true;

        _appSettings.AutoFetchLyrics = SettingsAutoLyricsToggle.IsChecked == true;
        _appSettings.SaveLrcLyrics = SettingsSaveLrcToggle.IsChecked == true;
        _appSettings.HideVaultInCinema = SettingsHideVaultCinemaToggle.IsChecked == true;

        _appSettings.UpdateChannel = TagOf(SettingsChannelCombo, "Stable");
        _appSettings.AutoCheckUpdates = SettingsAutoCheckUpdatesToggle.IsChecked == true;

        MakawSettingsStore.Save(_profilePath, _appSettings);

        ApplyThemePreference(theme);
        BrowserContentShield.ApplySettings(_appSettings);
        _segmentedDownloads?.SetBandwidthCapKBps(_appSettings.DownloadBandwidthCapKBps);
        SyncDownloadCapComboSelection();

        var isMobile = string.Equals(_appSettings.DesktopSiteMode, "Mobile", StringComparison.OrdinalIgnoreCase);
        foreach (var tab in _tabs)
        {
            if (tab.Engine is not { } eng) continue;
            eng.SyncShieldSetting();
            eng.SetDevToolsEnabled(_appSettings.DevToolsEnabled);
            eng.SetSitePermissionPolicy(_appSettings.SitePermissionDefault, _appSettings.DoNotTrack);
            if (eng.IsMobileUserAgent != isMobile) eng.SetMobileUserAgent(isMobile);
        }
        if (PrivacyGateService.IsConfigured(_profilePath))
        {
            PrivacyGateService.UpdatePolicy(_profilePath, _appSettings.PrivacyGateTimeoutSeconds, _appSettings.AutoLockOnMinimize);
        }
        UpdateBrowserSurface();
    }

    private void RefreshPinStatusText()
    {
        if (SettingsPinStatusText is null) return;
        var configured = PrivacyGateService.IsConfigured(_profilePath);
        SettingsPinStatusText.Text = configured
            ? (_privacySession.IsUnlocked(DateTimeOffset.UtcNow)
                ? "PIN configured (PBKDF2-SHA256) · Gate currently UNLOCKED"
                : "PIN configured (PBKDF2-SHA256) · Gate LOCKED")
            : "No PIN configured (set one to lock Vault & Incognito with Privacy Gate)";
        if (SettingsRemovePinBtn is not null) SettingsRemovePinBtn.IsEnabled = configured;
        if (SettingsLockNowButton is not null) SettingsLockNowButton.IsEnabled = configured;
    }

    private void RefreshPausedHostsListUi()
    {
        if (SettingsPausedHostsPanel is null) return;
        SettingsPausedHostsPanel.Children.Clear();
        var hosts = BrowserContentShield.GetPausedHosts();
        if (hosts.Count == 0)
        {
            SettingsPausedHostsPanel.Children.Add(new TextBlock
            {
                Text = "No sites are paused. Every site receives full Content Shield protection.",
                FontSize = 12,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            });
            return;
        }
        foreach (var h in hosts)
        {
            var host = h;
            var row = new Grid { ColumnSpacing = 8 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(new TextBlock { Text = host, VerticalAlignment = VerticalAlignment.Center, FontSize = 12.5 });
            var remBtn = new Button { Content = "Resume Shield", Padding = new Thickness(8, 3, 8, 3), FontSize = 11.5 };
            remBtn.Click += (_, _) =>
            {
                BrowserContentShield.RemovePausedHost(host);
                _appSettings.ShieldPausedHosts = [.. BrowserContentShield.GetPausedHosts()];
                MakawSettingsStore.Save(_profilePath, _appSettings);
                foreach (var tab in _tabs) tab.Engine?.SyncShieldSetting();
                RefreshPausedHostsListUi();
                UpdateBrowserSurface();
            };
            Grid.SetColumn(remBtn, 1);
            row.Children.Add(remBtn);
            SettingsPausedHostsPanel.Children.Add(row);
        }
    }

    private void RefreshStorageDiagnosticsText()
    {
        if (SettingsStorageSummaryText is null || string.IsNullOrEmpty(_profilePath)) return;
        static string FmtBytes(long bytes) => bytes >= 1024 * 1024 ? $"{bytes / (1024.0 * 1024.0):0.1} MB" : $"{bytes / 1024.0:0.0} KB";
        static long DirSize(string p)
        {
            if (!Directory.Exists(p)) return 0;
            try { return Directory.EnumerateFiles(p, "*", SearchOption.AllDirectories).Sum(f => { try { return new FileInfo(f).Length; } catch { return 0L; } }); }
            catch { return 0; }
        }
        static long FileSize(string p) => File.Exists(p) ? new FileInfo(p).Length : 0;

        var webCache = DirSize(_browserDataPath);
        var libDb = FileSize(Path.Combine(_profilePath, BrowserLibraryStore.FileName));
        var updatesDir = DirSize(Path.Combine(_profilePath, "updates"));
        var exportsDir = DirSize(Path.Combine(_profilePath, "exports"));
        var vaultDir = DirSize(Path.Combine(_profilePath, "vault"));

        SettingsStorageSummaryText.Text =
            $"WebView2 Profile & Cache: {FmtBytes(webCache)} · Browser DB: {FmtBytes(libDb)} · Vault: {FmtBytes(vaultDir)} · Exports: {FmtBytes(exportsDir)} · Updates: {FmtBytes(updatesDir)}";

        var ver = DesktopUpdateService.CurrentVersion;
        var ffmpeg = MediaSnifferService.FindFfmpegPath() is { } ff ? ff : "Not found on PATH";
        SettingsAboutDiagnosticsText.Text =
            $"Makaw Windows Desktop v{ver.Major}.{ver.Minor}.{ver.Build} · Profile: {_profilePath} · FFmpeg: {ffmpeg}";
    }

    private void OnResetShieldsClick(object sender, RoutedEventArgs args)
    {
        var d = new MakawAppSettings();
        _appSettings.ContentShieldEnabled = d.ContentShieldEnabled;
        _appSettings.BlockAds = d.BlockAds;
        _appSettings.BlockTrackers = d.BlockTrackers;
        _appSettings.BlockPopups = d.BlockPopups;
        _appSettings.BlockAnnoyances = d.BlockAnnoyances;
        _appSettings.BlockMalware = d.BlockMalware;
        _appSettings.BlockClickjacking = d.BlockClickjacking;
        _appSettings.BlockTabnabbing = d.BlockTabnabbing;
        _appSettings.BlockNotifications = d.BlockNotifications;
        _appSettings.BlockDriveByDownloads = d.BlockDriveByDownloads;
        _appSettings.HttpsOnlyMode = d.HttpsOnlyMode;
        _appSettings.DoNotTrack = d.DoNotTrack;
        _appSettings.ShieldPausedHosts = [];
        BrowserContentShield.ApplySettings(_appSettings);
        MakawSettingsStore.Save(_profilePath, _appSettings);
        LoadSettingsIntoPanelUi();
        foreach (var tab in _tabs) tab.Engine?.SyncShieldSetting();
        UpdateBrowserSurface();
        ShowMakawToast("Reset Content Shield settings to default");
    }

    private async void OnPickDefaultDownloadDirClick(object sender, RoutedEventArgs args)
    {
        if (_modalDialogOpen || _closing) return;
        var picked = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token);
        if (string.IsNullOrEmpty(picked)) return;
        BrowserSettingsDownloadDirBox.Text = picked;
        PersistSettingsFromPanelUi();
        ShowMakawToast($"Download location updated: {picked}");
    }

    private async void OnSettingsChangePinClick(object sender, RoutedEventArgs args)
    {
        await ShowChangePrivacyPinDialogFlowAsync();
        RefreshPinStatusText();
    }

    private async void OnSettingsRemovePinClick(object sender, RoutedEventArgs args)
    {
        if (!PrivacyGateService.IsConfigured(_profilePath)) return;
        var unlocked = await EnsurePrivacyGateUnlockedAsync("remove Privacy Gate PIN");
        if (!unlocked) return;
        PrivacyGateService.RemovePin(_profilePath);
        _privacySession.Lock();
        RefreshPinStatusText();
        ShowMakawToast("Privacy Gate PIN removed");
    }

    private void OnSettingsLockNowClick(object sender, RoutedEventArgs args)
    {
        LockPrivacyGate();
        RefreshPinStatusText();
    }

    private async void OnSettingsClearCacheClick(object sender, RoutedEventArgs args)
    {
        var eng = _tabs.Select(t => t.Engine).FirstOrDefault(e => e is not null && !e.IsPrivate);
        if (eng is not null)
        {
            await eng.ClearProfileDataAsync(Microsoft.Web.WebView2.Core.CoreWebView2BrowsingDataKinds.DiskCache);
        }
        RefreshStorageDiagnosticsText();
        ShowMakawToast("Cleared WebView2 disk cache");
    }

    private void OnSettingsOpenProfileClick(object sender, RoutedEventArgs args)
    {
        if (string.IsNullOrEmpty(_profilePath)) return;
        try { Process.Start(new ProcessStartInfo(_profilePath) { UseShellExecute = true }); }
        catch { }
    }

    private async void OnSettingsExportJsonClick(object sender, RoutedEventArgs args)
    {
        if (_modalDialogOpen || _closing) return;
        var path = await DocumentPicker.PickSaveFileAsync(
            AppWindow.Id,
            $"makaw-settings-{DateTime.Now:yyyyMMdd}.json",
            "Makaw Settings JSON",
            ".json",
            _lifetime.Token);
        if (string.IsNullOrEmpty(path)) return;
        MakawSettingsStore.ExportSettingsJson(_profilePath, path);
        ShowMakawToast($"Exported settings to {Path.GetFileName(path)}");
    }

    private async void OnSettingsImportJsonClick(object sender, RoutedEventArgs args)
    {
        if (_modalDialogOpen || _closing) return;
        var path = await DocumentPicker.PickFileByExtensionsAsync(
            AppWindow.Id, Microsoft.Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary, [".json"], _lifetime.Token);
        if (string.IsNullOrEmpty(path)) return;
        try
        {
            _appSettings = MakawSettingsStore.ImportSettingsJson(_profilePath, path);
            BrowserContentShield.ApplySettings(_appSettings);
            BrowserAddress.SearchEngineId = _appSettings.SearchEngine;
            BrowserAddress.CustomSearchTemplate = _appSettings.CustomSearchUrl;
            _bookmarksBarVisible = _appSettings.ShowBookmarksBar;
            ApplyThemePreference(_appSettings.Theme);
            LoadSettingsIntoPanelUi();
            UpdateBrowserSurface();
            ShowMakawToast("Imported settings JSON");
        }
        catch (Exception ex) { ShowMakawToast($"Import failed: {ex.Message}"); }
    }

    private void OnSettingsResetDefaultsClick(object sender, RoutedEventArgs args)
    {
        _appSettings = MakawSettingsStore.ResetSettings(_profilePath);
        BrowserContentShield.ApplySettings(_appSettings);
        BrowserAddress.SearchEngineId = _appSettings.SearchEngine;
        BrowserAddress.CustomSearchTemplate = _appSettings.CustomSearchUrl;
        _bookmarksBarVisible = _appSettings.ShowBookmarksBar;
        ApplyThemePreference(_appSettings.Theme);
        LoadSettingsIntoPanelUi();
        UpdateBrowserSurface();
        ShowMakawToast("Reset all settings to defaults");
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
