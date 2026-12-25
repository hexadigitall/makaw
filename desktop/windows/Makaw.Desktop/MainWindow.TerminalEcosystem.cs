using System.Collections.ObjectModel;
using System.Diagnostics;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private Control[] RegisterTerminalEcosystemCommands()
    {
        if (!_unified) return [];
        Add("StudioEcosystem", () => _ = ShowTerminalEcosystemAsync(),
            () => _unified && !_closing && !_modalDialogOpen,
            VirtualKey.E, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        return [TerminalEcosystemButton];
    }

    private async Task ShowTerminalEcosystemAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        var pendingRunbook = (Command: "", Shell: TerminalShellKind.PowerShell);
        var pendingAiCommand = "";
        var pendingSsh = (Executable: "", Arguments: "", Name: "");
        SshHostEntry? pendingSftp = null;
        var pendingSession = (ShellKind: TerminalShellKind.PowerShell, ProjectRoot: "");
        ContentDialog? dialog = null;
        try
        {
            var section = new StackPanel { Spacing = 14, Width = 760 };

            // ---------- 1. Toolchain ----------
            section.Children.Add(SectionTitle("Development Toolchain (PATH detection)"));
            var toolchainSummary = new TextBlock { Text = "Scanning PATH…", FontSize = 12 };
            AutomationProperties.SetAutomationId(toolchainSummary, "EcoToolchainSummary");
            section.Children.Add(toolchainSummary);
            var toolchainList = new ListView { Height = 150, SelectionMode = ListViewSelectionMode.None };
            AutomationProperties.SetAutomationId(toolchainList, "EcoToolchainList");
            section.Children.Add(toolchainList);
            var refreshToolchain = new Button { Content = "Refresh Toolchain", HorizontalAlignment = HorizontalAlignment.Left };
            AutomationProperties.SetAutomationId(refreshToolchain, "EcoToolchainRefresh");
            section.Children.Add(refreshToolchain);

            async Task LoadToolchainAsync()
            {
                toolchainSummary.Text = "Scanning PATH…";
                try
                {
                    var report = await TerminalEcosystem.DetectToolchainAsync(_lifetime.Token);
                    toolchainSummary.Text = report.Summary;
                    toolchainList.ItemsSource = report.Tools
                        .Select(t => t.Installed
                            ? $"[OK] {t.Name} · {t.Version} · {t.Location}"
                            : $"[--] {t.Name} · not found ({t.Command})")
                        .ToList();
                }
                catch (OperationCanceledException) { }
                catch (Exception ex) { toolchainSummary.Text = $"Toolchain scan failed: {ex.Message}"; }
            }
            refreshToolchain.Click += async (_, _) => await LoadToolchainAsync();

            // ---------- 2. Runbooks ----------
            section.Children.Add(SectionTitle("Project Runbooks (.makaw/runbooks.json)"));
            var runbookStatus = new TextBlock { Text = "Open a project to load or save runbooks.", FontSize = 12, TextWrapping = TextWrapping.Wrap };
            AutomationProperties.SetAutomationId(runbookStatus, "EcoRunbookStatus");
            var runbookCombo = new ComboBox { Width = 230, PlaceholderText = "Select runbook" };
            AutomationProperties.SetAutomationId(runbookCombo, "EcoRunbookCombo");
            var runbookName = new TextBox { PlaceholderText = "Runbook name", Width = 230 };
            AutomationProperties.SetAutomationId(runbookName, "EcoRunbookName");
            var runbookRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            runbookRow.Children.Add(runbookCombo);
            runbookRow.Children.Add(runbookName);
            section.Children.Add(runbookRow);
            var runbookSteps = new TextBox { AcceptsReturn = true, Height = 74, FontFamily = new FontFamily("Cascadia Code, Consolas"), PlaceholderText = "One command per line" };
            AutomationProperties.SetAutomationId(runbookSteps, "EcoRunbookSteps");
            section.Children.Add(runbookSteps);
            var runbookButtons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            var rbNew = new Button { Content = "New" };
            var rbSave = new Button { Content = "Save to Project" };
            var rbDelete = new Button { Content = "Delete" };
            var rbRun = new Button { Content = "Run in Shell" };
            AutomationProperties.SetAutomationId(rbNew, "EcoRunbookNew");
            AutomationProperties.SetAutomationId(rbSave, "EcoRunbookSave");
            AutomationProperties.SetAutomationId(rbDelete, "EcoRunbookDelete");
            AutomationProperties.SetAutomationId(rbRun, "EcoRunbookRun");
            runbookButtons.Children.Add(rbNew);
            runbookButtons.Children.Add(rbSave);
            runbookButtons.Children.Add(rbDelete);
            runbookButtons.Children.Add(rbRun);
            section.Children.Add(runbookButtons);
            section.Children.Add(runbookStatus);

            var runbooks = new List<RunbookEntry>();
            void ReloadRunbooks()
            {
                runbooks = _studio.Project is { } project
                    ? TerminalEcosystem.LoadRunbooks(project.Root).Runbooks
                    : [];
                runbookCombo.ItemsSource = runbooks.Select(r => r.Name).ToList();
                runbookCombo.SelectedIndex = runbooks.Count > 0 ? 0 : -1;
                runbookStatus.Text = _studio.Project is not { } p
                    ? "Open a project folder to load or save runbooks."
                    : runbooks.Count == 0
                        ? $"{TerminalEcosystem.RunbookPath(p.Root)} has no runbooks yet. Create one below."
                        : $"{runbooks.Count} runbook(s) in {TerminalEcosystem.RunbookPath(p.Root)}";
            }
            runbookCombo.SelectionChanged += (_, _) =>
            {
                var index = runbookCombo.SelectedIndex;
                if (index >= 0 && index < runbooks.Count)
                {
                    runbookName.Text = runbooks[index].Name;
                    runbookSteps.Text = string.Join("\n", runbooks[index].Steps);
                }
            };
            rbNew.Click += (_, _) =>
            {
                runbookCombo.SelectedIndex = -1;
                runbookName.Text = "";
                runbookSteps.Text = "";
                runbookStatus.Text = "Enter a name and one command per line, then choose Save to Project.";
                runbookName.Focus(FocusState.Programmatic);
            };
            rbSave.Click += (_, _) =>
            {
                if (_studio.Project is not { } project) { runbookStatus.Text = "Open a project folder before saving runbooks."; return; }
                var name = runbookName.Text.Trim();
                if (name.Length == 0) { runbookStatus.Text = "Enter a runbook name."; return; }
                var steps = runbookSteps.Text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList();
                if (steps.Count == 0) { runbookStatus.Text = "Add at least one command line."; return; }
                if (steps.Any(step => !TerminalTranscript.IsCommand(step) || step.Length > TerminalTranscript.CommandLimit))
                {
                    runbookStatus.Text = "A step is longer than 512 characters or contains unsupported control characters.";
                    return;
                }
                var existing = runbooks.FindIndex(r => string.Equals(r.Name, name, StringComparison.OrdinalIgnoreCase));
                var entry = existing >= 0 ? runbooks[existing] : new RunbookEntry();
                entry.Name = name;
                entry.Steps = steps;
                if (existing < 0) runbooks.Add(entry);
                try
                {
                    TerminalEcosystem.SaveRunbooks(project.Root, new RunbookDocument { Runbooks = runbooks });
                    ReloadRunbooks();
                    runbookStatus.Text = $"Saved runbook '{name}' ({steps.Count} step(s)).";
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
                {
                    runbookStatus.Text = $"Could not save runbook: {ex.Message}";
                }
            };
            rbDelete.Click += (_, _) =>
            {
                if (_studio.Project is not { } project || runbookCombo.SelectedIndex is < 0 || runbookCombo.SelectedIndex >= runbooks.Count) return;
                var name = runbooks[runbookCombo.SelectedIndex].Name;
                runbooks.RemoveAt(runbookCombo.SelectedIndex);
                try
                {
                    TerminalEcosystem.SaveRunbooks(project.Root, new RunbookDocument { Runbooks = runbooks });
                    ReloadRunbooks();
                    runbookStatus.Text = $"Removed runbook '{name}'.";
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
                {
                    runbookStatus.Text = $"Could not remove runbook: {ex.Message}";
                }
            };
            rbRun.Click += (_, _) =>
            {
                var index = runbookCombo.SelectedIndex;
                if (index < 0 || index >= runbooks.Count || _studio.Project is null)
                {
                    runbookStatus.Text = "Select a saved runbook in an open project first.";
                    return;
                }
                try
                {
                    var shell = _studioTerminal?.IsCustomShell == false ? _studioTerminal.Shell : SelectedTerminalShell();
                    var command = TerminalEcosystem.BuildRunbookCommand(runbooks[index], shell);
                    pendingRunbook = (command, shell);
                    dialog?.Hide();
                }
                catch (InvalidOperationException ex) { runbookStatus.Text = ex.Message; }
            };

            // ---------- 3. AI CLI Vault & Doctor ----------
            section.Children.Add(SectionTitle("AI CLI Tool Vault & Doctor (DPAPI)"));
            var providerNames = TerminalEcosystem.AiProviderCatalog.Select(p => $"{p.DisplayName} ({p.Command})").ToList();
            var aiProviderCombo = new ComboBox { ItemsSource = providerNames, SelectedIndex = 0, Width = 230 };
            AutomationProperties.SetAutomationId(aiProviderCombo, "EcoAiProvider");
            var aiKeyBox = new PasswordBox { PlaceholderText = "API key (encrypted with Windows DPAPI)", Width = 360 };
            AutomationProperties.SetAutomationId(aiKeyBox, "EcoAiKey");
            var aiRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            aiRow.Children.Add(aiProviderCombo);
            aiRow.Children.Add(aiKeyBox);
            section.Children.Add(aiRow);
            var aiButtons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            var aiSave = new Button { Content = "Save Key" };
            var aiClear = new Button { Content = "Clear Key" };
            var aiDoctor = new Button { Content = "Run Doctor" };
            var aiLaunch = new Button { Content = "Launch CLI in Shell" };
            AutomationProperties.SetAutomationId(aiSave, "EcoAiSave");
            AutomationProperties.SetAutomationId(aiClear, "EcoAiClear");
            AutomationProperties.SetAutomationId(aiDoctor, "EcoAiDoctor");
            AutomationProperties.SetAutomationId(aiLaunch, "EcoAiLaunch");
            aiButtons.Children.Add(aiSave);
            aiButtons.Children.Add(aiClear);
            aiButtons.Children.Add(aiDoctor);
            aiButtons.Children.Add(aiLaunch);
            section.Children.Add(aiButtons);
            var aiStatus = new TextBlock { Text = "Doctor not run yet.", FontSize = 12, TextWrapping = TextWrapping.Wrap };
            AutomationProperties.SetAutomationId(aiStatus, "EcoAiStatus");
            section.Children.Add(aiStatus);

            IReadOnlyList<AiDoctorResult>? doctorResults = null;
            aiProviderCombo.SelectionChanged += (_, _) => { doctorResults = null; aiStatus.Text = "Doctor not run yet."; };
            try { if (!string.IsNullOrEmpty(_profilePath) && TerminalEcosystem.HasAiKey(_profilePath, TerminalEcosystem.AiProviderCatalog[0].Provider)) aiStatus.Text = "A key is already saved for Claude Code."; } catch { }
            aiSave.Click += (_, _) =>
            {
                if (string.IsNullOrEmpty(_profilePath) || aiProviderCombo.SelectedIndex is < 0) return;
                try
                {
                    var provider = TerminalEcosystem.AiProviderCatalog[aiProviderCombo.SelectedIndex];
                    TerminalEcosystem.SaveAiKey(_profilePath, provider.Provider, aiKeyBox.Password);
                    aiKeyBox.Password = "";
                    aiStatus.Text = $"Saved {provider.DisplayName} key encrypted with Windows DPAPI (current user). It is never written in plaintext.";
                }
                catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or IOException or UnauthorizedAccessException)
                {
                    aiStatus.Text = $"Could not save key: {ex.Message}";
                }
            };
            aiClear.Click += (_, _) =>
            {
                if (string.IsNullOrEmpty(_profilePath) || aiProviderCombo.SelectedIndex is < 0) return;
                var provider = TerminalEcosystem.AiProviderCatalog[aiProviderCombo.SelectedIndex];
                TerminalEcosystem.RemoveAiKey(_profilePath, provider.Provider);
                aiStatus.Text = $"Removed saved key for {provider.DisplayName}.";
            };
            aiDoctor.Click += async (_, _) =>
            {
                aiStatus.Text = "Probing AI CLIs on PATH…";
                try
                {
                    doctorResults = await TerminalEcosystem.RunAiDoctorAsync(_profilePath, _lifetime.Token);
                    var lines = doctorResults.Select(r =>
                        $"{r.DisplayName} ({r.LaunchCommand}): {(r.CliInstalled ? r.CliVersion : "not found")} | key saved: {(r.KeyStored ? "yes" : "no")} | env: {(r.EnvKeyPresent ? "set" : "unset")} | {r.Status}");
                    aiStatus.Text = string.Join("\n", lines);
                }
                catch (OperationCanceledException) { }
                catch (Exception ex) { aiStatus.Text = $"Doctor failed: {ex.Message}"; }
            };
            aiLaunch.Click += (_, _) =>
            {
                if (aiProviderCombo.SelectedIndex is < 0) return;
                pendingAiCommand = TerminalEcosystem.AiProviderCatalog[aiProviderCombo.SelectedIndex].Command;
                dialog?.Hide();
            };

            // ---------- 4. Local Model Registry ----------
            section.Children.Add(SectionTitle("Local GGUF Model Registry (SHA-256 verified import)"));
            var modelFolder = new TextBox { PlaceholderText = "Folder containing .gguf files", Width = 520 };
            AutomationProperties.SetAutomationId(modelFolder, "EcoModelFolder");
            var modelBrowse = new Button { Content = "Browse…" };
            var modelRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            modelRow.Children.Add(modelFolder);
            modelRow.Children.Add(modelBrowse);
            section.Children.Add(modelRow);
            var modelScan = new Button { Content = "Scan Folder" };
            var modelCandidates = new ComboBox { Width = 520, PlaceholderText = "Scan a folder to list .gguf files" };
            AutomationProperties.SetAutomationId(modelCandidates, "EcoModelCandidates");
            AutomationProperties.SetAutomationId(modelScan, "EcoModelScan");
            var modelButtons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            var modelImport = new Button { Content = "Import Selected (copy + SHA-256)" };
            var modelVerify = new Button { Content = "Verify Selected" };
            var modelRemove = new Button { Content = "Remove Selected" };
            AutomationProperties.SetAutomationId(modelImport, "EcoModelImport");
            AutomationProperties.SetAutomationId(modelVerify, "EcoModelVerify");
            AutomationProperties.SetAutomationId(modelRemove, "EcoModelRemove");
            var modelRow2 = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            modelRow2.Children.Add(modelScan);
            modelRow2.Children.Add(modelCandidates);
            modelRow2.Children.Add(modelImport);
            section.Children.Add(modelRow2);
            var modelList = new ListView { Height = 110, SelectionMode = ListViewSelectionMode.Single };
            AutomationProperties.SetAutomationId(modelList, "EcoModelList");
            section.Children.Add(modelList);
            var modelButtonRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            modelButtonRow.Children.Add(modelVerify);
            modelButtonRow.Children.Add(modelRemove);
            section.Children.Add(modelButtonRow);
            var modelStatus = new TextBlock { Text = "Scan a folder for .gguf models, then import a copy into your profile.", FontSize = 12, TextWrapping = TextWrapping.Wrap };
            AutomationProperties.SetAutomationId(modelStatus, "EcoModelStatus");
            section.Children.Add(modelStatus);

            var modelEntries = new List<ModelRegistryEntry>();
            var scannedModels = new List<string>();
            void ReloadModels()
            {
                modelEntries = string.IsNullOrEmpty(_profilePath) ? [] : TerminalEcosystem.LoadModels(_profilePath).Models;
                modelList.ItemsSource = modelEntries.Select(m => $"{m.DisplayName} · {m.SizeBytes / 1048576.0:F1} MB · {m.Sha256[..Math.Min(12, m.Sha256.Length)]}…").ToList();
                modelList.SelectedIndex = modelEntries.Count > 0 ? 0 : -1;
            }
            modelBrowse.Click += async (_, _) =>
            {
                try
                {
                    var selected = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token);
                    if (selected is not null)
                    {
                        modelFolder.Text = selected;
                        modelScan.Focus(FocusState.Programmatic);
                    }
                }
                catch (Exception ex) when (ex is System.Runtime.InteropServices.COMException or UnauthorizedAccessException or OperationCanceledException)
                {
                    modelStatus.Text = "Folder picker was cancelled or unavailable.";
                }
            };
            modelScan.Click += (_, _) =>
            {
                var folder = modelFolder.Text.Trim();
                if (folder.Length == 0 || !Directory.Exists(folder)) { modelStatus.Text = "Choose an existing folder first."; return; }
                try
                {
                    scannedModels = TerminalEcosystem.ScanModelFiles(folder, _lifetime.Token).ToList();
                    modelCandidates.ItemsSource = scannedModels.Select(Path.GetFileName).ToList();
                    modelCandidates.SelectedIndex = scannedModels.Count > 0 ? 0 : -1;
                    modelStatus.Text = scannedModels.Count == 0
                        ? "No .gguf files found (depth 4, up to 200)."
                        : $"Found {scannedModels.Count} .gguf file(s). Select one and choose Import.";
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or OperationCanceledException)
                {
                    modelStatus.Text = $"Scan failed: {ex.Message}";
                }
            };
            modelImport.Click += async (_, _) =>
            {
                if (string.IsNullOrEmpty(_profilePath) || modelCandidates.SelectedIndex is < 0 || modelCandidates.SelectedIndex >= scannedModels.Count) return;
                var source = scannedModels[modelCandidates.SelectedIndex];
                modelStatus.Text = $"Hashing and copying {Path.GetFileName(source)}…";
                modelImport.IsEnabled = false;
                try
                {
                    var entry = await TerminalEcosystem.ImportModelAsync(_profilePath, source, _lifetime.Token);
                    ReloadModels();
                    modelStatus.Text = $"Imported {entry.DisplayName} ({entry.SizeBytes} bytes) · SHA-256 {entry.Sha256}";
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException or OperationCanceledException or ArgumentException)
                {
                    modelStatus.Text = $"Import failed: {ex.Message}";
                }
                finally { modelImport.IsEnabled = true; }
            };
            modelVerify.Click += async (_, _) =>
            {
                if (modelList.SelectedIndex is < 0 || modelList.SelectedIndex >= modelEntries.Count) return;
                var entry = modelEntries[modelList.SelectedIndex];
                modelStatus.Text = $"Verifying {entry.DisplayName}…";
                try
                {
                    var ok = await TerminalEcosystem.VerifyModelAsync(entry, _lifetime.Token);
                    modelStatus.Text = ok
                        ? $"Verified {entry.DisplayName}: SHA-256 matches the imported digest."
                        : $"Verification failed: {entry.DisplayName} is missing or changed on disk.";
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or OperationCanceledException)
                {
                    modelStatus.Text = $"Verification failed: {ex.Message}";
                }
            };
            modelRemove.Click += (_, _) =>
            {
                if (string.IsNullOrEmpty(_profilePath) || modelList.SelectedIndex is < 0 || modelList.SelectedIndex >= modelEntries.Count) return;
                var entry = modelEntries[modelList.SelectedIndex];
                var managed = !string.IsNullOrEmpty(entry.ManagedPath) && entry.ManagedPath.StartsWith(Path.Combine(_profilePath, "models"), StringComparison.OrdinalIgnoreCase);
                TerminalEcosystem.RemoveModel(_profilePath, entry, deleteManagedCopy: managed);
                ReloadModels();
                modelStatus.Text = managed
                    ? $"Removed {entry.DisplayName} from the registry and deleted the profile-managed copy; the original at {entry.SourcePath} is unchanged."
                    : $"Removed {entry.DisplayName} from the registry; no file bytes were deleted.";
            };

            // ---------- 5. SSH Hosts ----------
            section.Children.Add(SectionTitle("Saved SSH Hosts (OpenSSH via ConPTY)"));
            var sshList = new ListView { Height = 100, SelectionMode = ListViewSelectionMode.Single };
            AutomationProperties.SetAutomationId(sshList, "EcoSshList");
            section.Children.Add(sshList);
            var sshName = new TextBox { PlaceholderText = "Name", Width = 170 };
            var sshHost = new TextBox { PlaceholderText = "Host or IP", Width = 180 };
            var sshUser = new TextBox { PlaceholderText = "User", Width = 110 };
            var sshPort = new TextBox { PlaceholderText = "22", Width = 60, Text = "22" };
            var sshRow1 = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            sshRow1.Children.Add(sshName);
            sshRow1.Children.Add(sshHost);
            sshRow1.Children.Add(sshUser);
            sshRow1.Children.Add(sshPort);
            section.Children.Add(sshRow1);
            var sshIdentity = new TextBox { PlaceholderText = "Identity file (absolute path, optional)", Width = 520 };
            AutomationProperties.SetAutomationId(sshName, "EcoSshName");
            AutomationProperties.SetAutomationId(sshHost, "EcoSshHost");
            AutomationProperties.SetAutomationId(sshUser, "EcoSshUser");
            AutomationProperties.SetAutomationId(sshPort, "EcoSshPort");
            AutomationProperties.SetAutomationId(sshIdentity, "EcoSshIdentity");
            section.Children.Add(sshIdentity);
            var sshButtons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            var sshSave = new Button { Content = "Save Host" };
            var sshDelete = new Button { Content = "Delete Host" };
            var sshConnect = new Button { Content = "Connect in Shell" };
            var sshBrowseSftp = new Button { Content = "Browse SFTP" };
            AutomationProperties.SetAutomationId(sshBrowseSftp, "EcoSshBrowseSftp");
            AutomationProperties.SetAutomationId(sshConnect, "EcoSshConnect");
            AutomationProperties.SetAutomationId(sshSave, "EcoSshSave");
            AutomationProperties.SetAutomationId(sshDelete, "EcoSshDelete");
            sshButtons.Children.Add(sshSave);
            sshButtons.Children.Add(sshDelete);
            sshButtons.Children.Add(sshConnect);
            sshButtons.Children.Add(sshBrowseSftp);
            section.Children.Add(sshButtons);
            var sshStatus = new TextBlock { Text = "Hosts are stored in this profile; key files remain on disk.", FontSize = 12, TextWrapping = TextWrapping.Wrap };
            AutomationProperties.SetAutomationId(sshStatus, "EcoSshStatus");
            section.Children.Add(sshStatus);
            var sshHosts = new List<SshHostEntry>();
            void ReloadSshHosts()
            {
                sshHosts = string.IsNullOrEmpty(_profilePath) ? [] : TerminalEcosystem.LoadSshHosts(_profilePath).Hosts;
                sshList.ItemsSource = sshHosts.Select(h => $"{h.Name} · {h.User}@{h.Host}:{h.Port}").ToList();
                sshList.SelectedIndex = sshHosts.Count > 0 ? 0 : -1;
            }
            sshList.SelectionChanged += (_, _) =>
            {
                var index = sshList.SelectedIndex;
                if (index < 0 || index >= sshHosts.Count) return;
                var host = sshHosts[index];
                sshName.Text = host.Name;
                sshHost.Text = host.Host;
                sshUser.Text = host.User;
                sshPort.Text = host.Port.ToString();
                sshIdentity.Text = host.IdentityFile;
            };
            sshSave.Click += (_, _) =>
            {
                if (string.IsNullOrEmpty(_profilePath)) return;
                var entry = new SshHostEntry
                {
                    Name = sshName.Text,
                    Host = sshHost.Text,
                    User = sshUser.Text,
                    Port = int.TryParse(sshPort.Text.Trim(), out var port) ? port : 0,
                    IdentityFile = sshIdentity.Text,
                };
                var error = TerminalEcosystem.ValidateSshHost(entry, out var normalized);
                if (error is not null) { sshStatus.Text = error; return; }
                TerminalEcosystem.SaveSshHost(_profilePath, normalized);
                ReloadSshHosts();
                sshStatus.Text = $"Saved host '{normalized.Name}'.";
            };
            sshDelete.Click += (_, _) =>
            {
                if (string.IsNullOrEmpty(_profilePath) || sshList.SelectedIndex is < 0 || sshList.SelectedIndex >= sshHosts.Count) return;
                var name = sshHosts[sshList.SelectedIndex].Name;
                TerminalEcosystem.DeleteSshHost(_profilePath, name);
                ReloadSshHosts();
                sshStatus.Text = $"Removed host '{name}'.";
            };
            sshConnect.Click += (_, _) =>
            {
                var entry = new SshHostEntry
                {
                    Name = sshName.Text,
                    Host = sshHost.Text,
                    User = sshUser.Text,
                    Port = int.TryParse(sshPort.Text.Trim(), out var port) ? port : 0,
                    IdentityFile = sshIdentity.Text,
                };
                var error = TerminalEcosystem.ValidateSshHost(entry, out var normalized);
                if (error is not null) { sshStatus.Text = error; return; }
                var ssh = TerminalEcosystem.FindSshExecutable();
                if (ssh is null) { sshStatus.Text = "OpenSSH client (ssh.exe) was not found on this PC. Install the Windows OpenSSH Client optional feature and retry."; return; }
                pendingSsh = (ssh, TerminalEcosystem.BuildSshArguments(normalized), $"SSH {normalized.User}@{normalized.Host}");
                dialog?.Hide();
            };
            sshBrowseSftp.Click += (_, _) =>
            {
                var entry = new SshHostEntry
                {
                    Name = sshName.Text,
                    Host = sshHost.Text,
                    User = sshUser.Text,
                    Port = int.TryParse(sshPort.Text.Trim(), out var port) ? port : 0,
                    IdentityFile = sshIdentity.Text,
                };
                var error = TerminalEcosystem.ValidateSshHost(entry, out var normalized);
                if (error is not null) { sshStatus.Text = error; return; }
                pendingSftp = normalized;
                dialog?.Hide();
            };

            // ---------- 6. Persisted Shell Sessions ----------
            section.Children.Add(SectionTitle("Shell Session History (restart in saved shell and folder)"));
            var sessionsList = new ListView { Height = 110, SelectionMode = ListViewSelectionMode.Single };
            AutomationProperties.SetAutomationId(sessionsList, "EcoSessionsList");
            section.Children.Add(sessionsList);
            var sessionButtons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            var sessionReopen = new Button { Content = "Reopen in Saved Folder" };
            var sessionRemove = new Button { Content = "Remove Entry" };
            AutomationProperties.SetAutomationId(sessionReopen, "EcoSessionReopen");
            AutomationProperties.SetAutomationId(sessionRemove, "EcoSessionRemove");
            sessionButtons.Children.Add(sessionReopen);
            sessionButtons.Children.Add(sessionRemove);
            section.Children.Add(sessionButtons);
            var sessionStatus = new TextBlock { Text = "Sessions are recorded per profile. Reopen starts a fresh shell in the saved folder.", FontSize = 12, TextWrapping = TextWrapping.Wrap };
            AutomationProperties.SetAutomationId(sessionStatus, "EcoSessionStatus");
            section.Children.Add(sessionStatus);
            var sessions = new List<TerminalSessionRecord>();
            void ReloadSessions()
            {
                sessions = string.IsNullOrEmpty(_profilePath) ? [] : TerminalEcosystem.LoadSessions(_profilePath).Sessions;
                sessionsList.ItemsSource = sessions.Select(s =>
                    $"{s.Shell} · {s.ProjectRoot} · {s.Status}{(s.ExitCode is { } code ? $" ({code})" : "")} · {s.StartedUtc}").ToList();
                sessionsList.SelectedIndex = sessions.Count > 0 ? 0 : -1;
            }
            sessionReopen.Click += (_, _) =>
            {
                if (sessionsList.SelectedIndex is < 0 || sessionsList.SelectedIndex >= sessions.Count) return;
                var record = sessions[sessionsList.SelectedIndex];
                if (string.IsNullOrWhiteSpace(record.ProjectRoot) || !Directory.Exists(record.ProjectRoot))
                {
                    sessionStatus.Text = "The saved project folder no longer exists. Remove this entry or open the folder again.";
                    return;
                }
                if (record.ShellKind == "Custom") { sessionStatus.Text = "Custom remote sessions are not replayed automatically; reconnect from SSH Hosts."; return; }
                if (!Enum.TryParse<TerminalShellKind>(record.ShellKind, ignoreCase: true, out var kind)) kind = TerminalShellKind.PowerShell;
                pendingSession = (kind, record.ProjectRoot);
                dialog?.Hide();
            };
            sessionRemove.Click += (_, _) =>
            {
                if (string.IsNullOrEmpty(_profilePath) || sessionsList.SelectedIndex is < 0 || sessionsList.SelectedIndex >= sessions.Count) return;
                TerminalEcosystem.RemoveSession(_profilePath, sessions[sessionsList.SelectedIndex].Id);
                ReloadSessions();
                sessionStatus.Text = "Removed session entry.";
            };

            // ---------- 7. Language Packs (LSP & DAP) ----------
            section.Children.Add(SectionTitle("Language Packs (LSP & Code Intelligence)"));
            var langPackSummary = new TextBlock { Text = "Checking installed language servers…", FontSize = 12 };
            AutomationProperties.SetAutomationId(langPackSummary, "EcoLangPackSummary");
            section.Children.Add(langPackSummary);
            var langPackList = new ListView { Height = 170, SelectionMode = ListViewSelectionMode.None };
            AutomationProperties.SetAutomationId(langPackList, "EcoLangPackList");
            section.Children.Add(langPackList);
            var langPackRefresh = new Button { Content = "Scan Language Packs", HorizontalAlignment = HorizontalAlignment.Left };
            AutomationProperties.SetAutomationId(langPackRefresh, "EcoLangPackRefresh");
            section.Children.Add(langPackRefresh);

            void ReloadLanguagePacks()
            {
                var statuses = LspLanguagePackCatalog.DetectAll();
                var installed = statuses.Count(s => s.Installed);
                langPackSummary.Text = $"{installed} of {statuses.Count} language server packs installed on PATH";
                langPackList.ItemsSource = statuses.Select(s => s.Installed
                    ? $"[OK] {s.Spec.DisplayName} ({s.Spec.ServerKey}) · {s.ResolvedPath}"
                    : $"[--] {s.Spec.DisplayName} ({s.Spec.ServerKey}) · Install: {s.Spec.InstallCommand}").ToList();
            }
            langPackRefresh.Click += (_, _) => ReloadLanguagePacks();

            ReloadRunbooks();
            ReloadModels();
            ReloadSshHosts();
            ReloadSessions();
            ReloadLanguagePacks();

            var scroll = new ScrollViewer
            {
                Content = section,
                Height = 560,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            };

            var createdDialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Anvil Shell Ecosystem",
                Content = scroll,
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(createdDialog, "EcosystemDialog");
            dialog = createdDialog;
            _ = LoadToolchainAsync();
            await createdDialog.ShowAsync();

            if (pendingRunbook.Command.Length > 0)
            {
                await RunCommandInTerminalAsync(pendingRunbook.Command, pendingRunbook.Shell);
            }
            else if (pendingAiCommand.Length > 0)
            {
                await RunCommandInTerminalAsync(pendingAiCommand, _studioTerminal?.IsCustomShell == false ? _studioTerminal.Shell : SelectedTerminalShell());
            }
            else if (pendingSsh.Executable.Length > 0)
            {
                ShowPanel(ShellPanel.Studio);
                LaunchTerminalSession(TerminalShellKind.PowerShell, pendingCommand: null,
                    customExecutable: pendingSsh.Executable, customArguments: pendingSsh.Arguments, customName: pendingSsh.Name);
            }
            else if (pendingSftp is not null)
            {
                _modalDialogOpen = false;
                await ShowSftpDialogAsync(pendingSftp);
            }
            else if (pendingSession.ProjectRoot.Length > 0)
            {
                ShowPanel(ShellPanel.Studio);
                LaunchTerminalSession(pendingSession.ShellKind, pendingCommand: null, projectRootOverride: pendingSession.ProjectRoot);
            }
        }
        catch (Exception ex) when (ex is System.Runtime.InteropServices.COMException or InvalidOperationException)
        {
            Debug.WriteLine($"Ecosystem dialog: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
        finally
        {
            _modalDialogOpen = false;
        }
    }

    private static TextBlock SectionTitle(string text) => new()
    {
        Text = text,
        FontSize = 15,
        FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
        Margin = new Thickness(0, 4, 0, 0),
    };

    private async Task RunCommandInTerminalAsync(string command, TerminalShellKind shell)
    {
        if (!_unified) return;
        if (_panel != ShellPanel.Studio) ShowPanel(ShellPanel.Studio);
        if (!_terminalVisible) SetTerminalVisibility(true);
        if (_studioTerminal is { } live)
        {
            if (TerminalInteractiveReady)
            {
                var session = live;
                await Task.Run(() => { try { session.SendInputText(command + "\r"); } catch { } });
            }
            else
            {
                TerminalCommand.Text = command;
                SendTerminalInput(interrupt: false);
            }
            FocusStudioTerminal();
        }
        else if (!_terminalEnding && !_terminalStarting && !_terminalCleanupFailed)
        {
            LaunchTerminalSession(shell, pendingCommand: command);
        }
    }
}



