using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Windows.UI.Core;
using VirtualKey = Windows.System.VirtualKey;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private sealed class TerminalTab
    {
        internal string Id { get; init; } = "";
        internal string Title { get; init; } = "PowerShell";
        internal PowerShellTerminal? Session { get; set; }
        internal StudioProject? Project { get; set; }
        internal string State { get; set; } = "";
        internal string LatestOutput { get; set; } = "";
        internal TerminalSessionRecord? Record { get; set; }
    }

    private enum TerminalDockPosition { Bottom, Right, Left }

    private readonly bool _terminalPreview;
    private readonly string _terminalScratch;
    private readonly List<TerminalTab> _terminalTabs = [];
    private const int TerminalTabLimit = 8;
    private int _terminalTabSequence;
    private TerminalTab? _activeTerminalTab;
    private string _idleTerminalState = "No PowerShell session";
    private string _idleTerminalOutput = "";
    private StudioProject? _lastTerminalProject;
    private DispatcherQueueTimer? _terminalTimer;
    private Task _terminalStop = Task.CompletedTask;
    private Control? _terminalReturnFocus;
    private readonly List<string> _terminalHistory = [];
    private int _terminalHistoryIndex = -1;
    private bool _terminalVisible, _terminalStandaloneMode, _terminalMaximized, _terminalStarting, _terminalEnding, _terminalPolling, _terminalSending, _terminalCleanupFailed;
    private ShellPanel? _terminalOriginPanel;
    private string _visibleTerminalOutput = "";
    private double _terminalHeight = 340;
    private double _terminalSideWidth = 420;
    private TerminalDockPosition _terminalDockPosition = TerminalDockPosition.Bottom;
    private bool _terminalWebInitialized, _terminalWebReady, _terminalWebFailed, _terminalTextMode;
    private Task? _terminalWebInit;
    private readonly Dictionary<string, StringBuilder> _terminalPendingRaw = new(StringComparer.Ordinal);
    private long _terminalBytesPushed, _terminalWebWrittenChars;

    private PowerShellTerminal? _studioTerminal
    {
        get => _activeTerminalTab?.Session;
        set { if (_activeTerminalTab is { } tab) tab.Session = value; }
    }

    private string _terminalState
    {
        get => _activeTerminalTab?.State ?? _idleTerminalState;
        set { if (_activeTerminalTab is { } tab) tab.State = value; else _idleTerminalState = value; }
    }

    private string _latestTerminalOutput
    {
        get => _activeTerminalTab?.LatestOutput ?? _idleTerminalOutput;
        set { if (_activeTerminalTab is { } tab) tab.LatestOutput = value; else _idleTerminalOutput = value; }
    }

    private TerminalSessionRecord? _terminalSessionRecord
    {
        get => _activeTerminalTab?.Record;
        set { if (_activeTerminalTab is { } tab) tab.Record = value; }
    }

    private bool InTerminal => InStudio && _terminalPreview && _terminalVisible;
    private bool CanSendTerminal => InTerminal && CanUseStudio && _studioTerminal is not null && !_terminalSending;
    private bool TerminalInteractiveReady => _terminalWebReady && !_terminalWebFailed && !_terminalTextMode;

    private Control[] RegisterTerminalCommands()
    {
        StudioTerminalToggle.Visibility = StudioTerminalStatusButton.Visibility = StudioTerminalMenu.Visibility = StudioTerminalNewMenu.Visibility = StudioTerminalCloseMenu.Visibility =
            _terminalPreview ? Visibility.Visible : Visibility.Collapsed;
        ShellNavigation.Visibility = _unified && _terminalPreview ? Visibility.Visible : Visibility.Collapsed;
        Add("OpenStandaloneShell", OpenStandaloneShell, () => _unified && _terminalPreview && CanWork && !_studioClosePrompt);
        Add("TerminalToggle", ToggleStudioTerminal, () => _terminalPreview && CanUseStudio);
        Add("TerminalMaximize", ToggleTerminalMaximize, () => _terminalPreview && CanUseStudio);
        Add("TerminalDockCycle", CycleTerminalDockPosition, () => _unified && _terminalPreview && CanUseStudio);
        Add("TerminalClear", ClearTerminalOutput, () => InTerminal);
        Add("TerminalTextToggle", ToggleTerminalTextMode, () => _terminalPreview && CanUseStudio);
        Add("TerminalNew", () => OpenNewPowerShell(), () => _terminalPreview && CanUseStudio && (_unified || _studio.Project is not null) &&
            _terminalTabs.Count < TerminalTabLimit && !_terminalEnding && !_terminalStarting && !_terminalCleanupFailed);
        Add("TerminalRunFile", RunActiveStudioScript, () => _unified && _terminalPreview && CanUseStudio &&
            _studio.Document is { } doc && IsRunnableScript(doc.Path) && !_terminalStarting && !_terminalEnding);
        Add("TerminalAskAi", AskAiAboutTerminalOutput, () => _unified && _terminalPreview && InTerminal);
        Add("TerminalRun", () => SendTerminalInput(interrupt: false), () => CanSendTerminal && TerminalTranscript.IsCommand(TerminalCommand.Text));
        Add("TerminalInterrupt", () => SendTerminalInput(interrupt: true), () => CanSendTerminal);
        Add("TerminalClose", CloseStudioTerminal, () => _terminalPreview && CanUseStudio && _activeTerminalTab is not null);
        // KeyboardAccelerator doesn't route OEM3 reliably. PreviewKeyDown also lets
        // native TextBox keep Ctrl+C when text is selected and prevents cross-pane close.
        if (_terminalPreview) Root.PreviewKeyDown += OnTerminalShortcut;
        return [ToolSwitchShell, ShellNavigation, HomeOpenShell, ShellOpenCodeStudioButton,
            StudioTerminalToggle, StudioTerminalStatusButton, StudioTerminalMenu, StudioTerminalNewMenu, StudioTerminalCloseMenu,
            TerminalMaximizeButton, TerminalDockPositionButton, TerminalHideButton, TerminalClearButton, TerminalTextModeButton, TerminalNew, TerminalRunFileButton, TerminalAskAiButton, TerminalRun, TerminalInterrupt, TerminalClose];
    }

    private void CycleTerminalDockPosition()
    {
        _terminalDockPosition = _terminalDockPosition switch
        {
            TerminalDockPosition.Bottom => TerminalDockPosition.Right,
            TerminalDockPosition.Right => TerminalDockPosition.Left,
            _ => TerminalDockPosition.Bottom,
        };
        if (!_terminalVisible) _terminalVisible = true;
        _terminalMaximized = false;
        EnsureTerminalWeb();
        ApplyTerminalLayout();
        ApplyTerminalMode();
        SaveAnvilLayout();
        FocusStudioTerminal();
    }

    private void OnTerminalShortcut(object sender, KeyRoutedEventArgs args)
    {
        if (!_initialized || _closing || _studioClosePrompt || args.KeyStatus.WasKeyDown || !KeyIsDown(VirtualKey.Control) ||
            KeyIsDown(VirtualKey.Shift) || KeyIsDown(VirtualKey.Menu) || KeyIsDown(VirtualKey.LeftWindows) || KeyIsDown(VirtualKey.RightWindows)) return;
        // VK_OEM_3 / physical grave accent key on the baseline US keyboard.
        if (args.Key == (VirtualKey)0xC0 || args.OriginalKey == (VirtualKey)0xC0 || args.KeyStatus.ScanCode == 0x29)
        {
            if (CanUseStudio)
            {
                args.Handled = Execute("TerminalToggle");
            }
            else if (_unified && _panel != ShellPanel.Studio)
            {
                OpenStandaloneShell();
                args.Handled = true;
            }
            return;
        }
        if (!CanUseStudio) return;
        if (args.Key == VirtualKey.W && TerminalFocusWithin(TerminalDock))
            args.Handled = Execute("TerminalClose");
        else if (args.Key == VirtualKey.C && ((TerminalFocusWithin(TerminalCommand) && TerminalCommand.SelectionLength == 0) ||
                 (TerminalFocusWithin(TerminalOutput) && TerminalOutput.SelectionLength == 0)))
            args.Handled = Execute("TerminalInterrupt");
    }

    private static bool KeyIsDown(VirtualKey key) =>
        (InputKeyboardSource.GetKeyStateForCurrentThread(key) & CoreVirtualKeyStates.Down) != 0;

    private bool TerminalFocusWithin(DependencyObject control)
    {
        if (!InTerminal || Root.XamlRoot is not { } root) return false;
        for (var element = FocusManager.GetFocusedElement(root) as DependencyObject; element is not null;
             element = VisualTreeHelper.GetParent(element))
        {
            if (element == control) return true;
        }
        return false;
    }

    private void OpenStandaloneShell()
    {
        if (!_unified || !_terminalPreview) return;
        var origin = _panel != ShellPanel.Studio ? _panel : _terminalOriginPanel;
        _terminalStandaloneMode = true;
        if (_panel != ShellPanel.Studio) ShowPanel(ShellPanel.Studio);
        _terminalOriginPanel = origin;
        _terminalVisible = true;
        _terminalMaximized = true;
        EnsureTerminalWeb();
        ApplyTerminalLayout();
        ApplyTerminalMode();
        RenderTerminalState();
        RenderTerminalOutput(force: true);
        UpdateTitleNavigation();
        if (_terminalTabs.Count == 0 && !_terminalEnding && !_terminalStarting && !_terminalCleanupFailed)
        {
            OpenNewPowerShell();
        }
        else
        {
            FocusStudioTerminal();
        }
    }

    private void ToggleStudioTerminal()
    {
        if (_terminalStandaloneMode && _terminalVisible)
        {
            var returnTo = _terminalOriginPanel is { } orig && orig != ShellPanel.Studio ? orig : ShellPanel.Home;
            _terminalStandaloneMode = false;
            _terminalMaximized = false;
            _terminalOriginPanel = null;
            ShowPanel(returnTo);
            return;
        }
        if (_terminalVisible)
        {
            SetTerminalVisibility(false);
            if (_terminalReturnFocus is not { IsEnabled: true, Visibility: Visibility.Visible } previous ||
                !previous.Focus(FocusState.Programmatic)) FocusStudioEditor();
            _terminalReturnFocus = null;
        }
        else
        {
            _terminalReturnFocus = Root.XamlRoot is { } root ? FocusManager.GetFocusedElement(root) as Control : null;
            SetTerminalVisibility(true);
            if (_unified && _terminalTabs.Count == 0 && !_terminalEnding && !_terminalStarting && !_terminalCleanupFailed)
            {
                OpenNewPowerShell();
            }
            else
            {
                FocusStudioTerminal();
            }
        }
    }

    private void ClearTerminalOutput()
    {
        _latestTerminalOutput = "";
        _visibleTerminalOutput = "";
        _studioTerminal?.Clear();
        TerminalOutput.Text = "";
        if (_activeTerminalTab is { } tab) PostTerminalWebMessage(new { type = "clear", id = tab.Id });
        FocusStudioTerminal();
    }

    private void SetTerminalVisibility(bool visible)
    {
        _terminalVisible = visible;
        if (!visible) _terminalMaximized = false;
        if (visible) EnsureTerminalWeb();
        ApplyTerminalLayout();
        ApplyTerminalMode();
        RenderTerminalState();
        if (visible) RenderTerminalOutput(force: true);
    }

    private void ToggleTerminalTextMode()
    {
        _terminalTextMode = !_terminalTextMode;
        ApplyTerminalMode();
        RenderTerminalOutput(force: true);
        FocusStudioTerminal();
    }

    private void ApplyTerminalMode()
    {
        if (!_terminalPreview || TerminalWebView is null || TerminalOutput is null || TerminalTextModeButton is null) return;
        var interactive = !_terminalTextMode && !_terminalWebFailed;
        TerminalWebView.Visibility = interactive ? Visibility.Visible : Visibility.Collapsed;
        // Keep the bounded transcript in the automation tree as a plain-text fallback
        // while the interactive xterm.js surface is on top.
        TerminalOutput.Visibility = Visibility.Visible;
        TerminalOutput.Opacity = interactive ? 0 : 1;
        TerminalOutput.IsHitTestVisible = !interactive;
        TerminalOutput.IsTabStop = !interactive;
        if (TerminalCommandRow is not null)
        {
            TerminalCommandRow.Height = interactive ? 0 : double.NaN;
            TerminalCommandRow.Opacity = interactive ? 0 : 1;
            TerminalCommandRow.IsHitTestVisible = !interactive;
        }
        var label = interactive ? "Text View" : "Interactive";
        if (!Equals(TerminalTextModeButton.Content, label)) TerminalTextModeButton.Content = label;
        var tip = interactive
            ? "Switch to the plain text transcript"
            : _terminalWebFailed ? "Interactive terminal unavailable; showing text transcript" : "Switch to the interactive xterm.js terminal";
        ToolTipService.SetToolTip(TerminalTextModeButton, tip);
        AutomationProperties.SetName(TerminalTextModeButton, label);
        if (interactive && _terminalVisible && InTerminal)
        {
            if (_activeTerminalTab is { } tab) PostTerminalWebMessage(new { type = "activate", id = tab.Id });
            else PostTerminalWebMessage(new { type = "fit" });
        }
    }

    private void EnsureTerminalWeb()
    {
        if (!_terminalPreview || _terminalWebInitialized || _terminalWebInit is not null || _terminalWebFailed) return;
        _terminalWebInit = InitializeTerminalWebAsync();
    }

    private async Task InitializeTerminalWebAsync()
    {
        try
        {
            var profile = string.IsNullOrEmpty(_profilePath)
                ? Path.Combine(Path.GetTempPath(), "MakawDesktopTerminal") : _profilePath;
            var dataPath = Path.Combine(profile, "terminal-webview2");
            Directory.CreateDirectory(dataPath);
            var environment = await CoreWebView2Environment.CreateWithOptionsAsync(null, dataPath, null).AsTask();
            await TerminalWebView.EnsureCoreWebView2Async(environment);
            var core = TerminalWebView.CoreWebView2 ?? throw new InvalidOperationException("Missing terminal WebView2 controller.");
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = true;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = true;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsZoomControlEnabled = false;
            core.WebMessageReceived += OnTerminalWebMessage;
            var assets = Path.Combine(AppContext.BaseDirectory, "Assets", "Terminal");
            core.SetVirtualHostNameToFolderMapping("makaw.terminal", assets, CoreWebView2HostResourceAccessKind.Allow);
            core.Navigate("https://makaw.terminal/terminal.html");
            _terminalWebInitialized = true;
        }
        catch (Exception ex)
        {
            _terminalWebFailed = true;
            Debug.WriteLine($"Terminal WebView: {ex.GetType().Name} (0x{ex.HResult:X8})");
            _terminalWebInit = null;
            if (!_closing) { ApplyTerminalMode(); RenderTerminalState(); }
        }
    }

    private void OnTerminalWebMessage(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        try
        {
            using var document = JsonDocument.Parse(args.WebMessageAsJson);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("type", out var typeElement)) return;
            var type = typeElement.GetString();
            if (type == "error")
            {
                var message = root.TryGetProperty("message", out var messageElement) ? messageElement.GetString() ?? "" : "";
                Debug.WriteLine($"Terminal WebView script error: {message}");
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing) return;
                    _terminalWebFailed = true;
                    _terminalWebReady = false;
                    AutomationProperties.SetName(TerminalWebView, "Interactive shell terminal (unavailable)");
                    ApplyTerminalMode();
                    RenderTerminalState();
                });
            }
            else if (type == "ready")
            {
                _terminalWebReady = true;
                AutomationProperties.SetName(TerminalWebView, "Interactive shell terminal (xterm.js ready)");
                UpdateTerminalWebHelpText();
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closing) return;
                    ApplyTerminalMode();
                    FlushTerminalPendingRaw();
                    RenderTerminalState();
                    if (TerminalInteractiveReady) FocusTerminalWeb();
                    else if (InTerminal) FocusStudioTerminal();
                });
            }
            else if (type == "written" && root.TryGetProperty("chars", out var charsElement) && charsElement.TryGetInt64(out var writtenChars))
            {
                _terminalWebWrittenChars = writtenChars;
                if (_terminalWebReady) UpdateTerminalWebHelpText();
            }
            else if (type == "input" && root.TryGetProperty("data", out var dataElement) &&
                     dataElement.GetString() is { Length: > 0 } data)
            {
                var target = FindTerminalTab(root.TryGetProperty("id", out var inputId) ? inputId.GetString() : null)?.Session;
                if (target is not null)
                {
                    _ = Task.Run(() => { try { target.SendInputText(data); } catch { } });
                }
            }
            else if (type == "resize" && root.TryGetProperty("cols", out var colsElement) && root.TryGetProperty("rows", out var rowsElement))
            {
                var tab = FindTerminalTab(root.TryGetProperty("id", out var resizeId) ? resizeId.GetString() : null);
                if (tab?.Session is { } resizing)
                {
                    var viewport = new TerminalViewport((short)Math.Clamp(colsElement.GetInt32(), 2, 400), (short)Math.Clamp(rowsElement.GetInt32(), 1, 200));
                    _ = Task.Run(() => { try { resizing.ResizeTo(viewport); } catch { } });
                }
            }
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or ObjectDisposedException)
        {
        }
    }

    private void PostTerminalWebMessage(object payload)
    {
        if (!_terminalWebReady || TerminalWebView.CoreWebView2 is not { } core) return;
        try { core.PostWebMessageAsJson(JsonSerializer.Serialize(payload)); }
        catch (Exception ex) when (ex is InvalidOperationException or ObjectDisposedException or COMException) { }
    }

    private TerminalTab? FindTerminalTab(string? id) =>
        id is null ? null : _terminalTabs.FirstOrDefault(tab => tab.Id == id);

    private void FlushTerminalPendingRaw()
    {
        if (_terminalPendingRaw.Count == 0) return;
        var pending = _terminalPendingRaw.ToArray();
        _terminalPendingRaw.Clear();
        foreach (var pair in pending)
        {
            if (pair.Value.Length > 0)
                PostTerminalWebMessage(new { type = "output", id = pair.Key, data = pair.Value.ToString() });
        }
    }

    private void PushTerminalRaw(string id, string raw)
    {
        if (raw.Length == 0) return;
        _terminalBytesPushed += raw.Length;
        if (_terminalWebReady)
        {
            PostTerminalWebMessage(new { type = "output", id, data = raw });
            UpdateTerminalWebHelpText();
        }
        else
        {
            if (!_terminalPendingRaw.TryGetValue(id, out var pending))
                _terminalPendingRaw[id] = pending = new StringBuilder();
            pending.Append(raw);
            if (pending.Length > 131072) pending.Remove(0, pending.Length - 131072);
        }
    }

    private void UpdateTerminalWebHelpText() =>
        AutomationProperties.SetHelpText(TerminalDock,
            $"xterm.js ready - {_terminalBytesPushed} characters streamed - {_terminalWebWrittenChars} written to terminal");

    private void FocusTerminalWeb()
    {
        if (!TerminalInteractiveReady) return;
        PostTerminalWebMessage(new { type = "focus" });
        TerminalWebView.Focus(FocusState.Programmatic);
    }

    private void ToggleTerminalMaximize()
    {
        if (_terminalStandaloneMode)
        {
            _terminalStandaloneMode = false;
            _terminalMaximized = false;
            ApplyTerminalLayout();
            UpdateTitleNavigation();
            return;
        }
        if (!_terminalVisible)
        {
            _terminalVisible = true;
            _terminalMaximized = true;
        }
        else
        {
            _terminalMaximized = !_terminalMaximized;
        }

        if (_terminalVisible) EnsureTerminalWeb();
        ApplyTerminalLayout();
        ApplyTerminalMode();
        RenderTerminalState();
        if (_terminalVisible)
        {
            RenderTerminalOutput(force: true);
            FocusStudioTerminal();
        }
    }

    private void ApplyTerminalLayout()
    {
        var visible = _terminalVisible;
        var maximized = visible && _terminalMaximized;
        var bottom = visible && !maximized && _terminalDockPosition == TerminalDockPosition.Bottom;
        var right = visible && !maximized && _terminalDockPosition == TerminalDockPosition.Right;
        var left = visible && !maximized && _terminalDockPosition == TerminalDockPosition.Left;

        StudioMainRow.Height = maximized ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
        StudioMainArea.Visibility = maximized ? Visibility.Collapsed : Visibility.Visible;
        StudioMessage.Visibility = Visibility.Visible;

        TerminalSplitter.Visibility = bottom ? Visibility.Visible : Visibility.Collapsed;
        TerminalBottomSplitterRow.Height = bottom ? new GridLength(4) : new GridLength(0);
        TerminalSideSplitter.Visibility = (right || left) ? Visibility.Visible : Visibility.Collapsed;
        TerminalLeftSplitterCol.Width = left ? new GridLength(4) : new GridLength(0);
        TerminalRightSplitterCol.Width = right ? new GridLength(4) : new GridLength(0);

        if (!visible)
        {
            TerminalBorder.Visibility = TerminalDock.Visibility = Visibility.Collapsed;
            TerminalLeftCol.Width = TerminalRightCol.Width = new GridLength(0);
            TerminalBottomRow.Height = new GridLength(0);
        }
        else
        {
            TerminalBorder.Visibility = TerminalDock.Visibility = Visibility.Visible;
            if (maximized)
            {
                TerminalLeftCol.Width = TerminalRightCol.Width = new GridLength(0);
                TerminalBottomRow.Height = new GridLength(1, GridUnitType.Star);
                Grid.SetRow(TerminalBorder, 0);
                Grid.SetRowSpan(TerminalBorder, 4);
                Grid.SetColumn(TerminalBorder, 0);
                Grid.SetColumnSpan(TerminalBorder, 5);
            }
            else if (right)
            {
                TerminalLeftCol.Width = new GridLength(0);
                TerminalBottomRow.Height = new GridLength(0);
                Grid.SetRow(TerminalBorder, 0);
                Grid.SetRowSpan(TerminalBorder, 4);
                Grid.SetColumn(TerminalBorder, 4);
                Grid.SetColumnSpan(TerminalBorder, 1);
                Grid.SetColumn(TerminalSideSplitter, 3);
            }
            else if (left)
            {
                TerminalRightCol.Width = new GridLength(0);
                TerminalBottomRow.Height = new GridLength(0);
                Grid.SetRow(TerminalBorder, 0);
                Grid.SetRowSpan(TerminalBorder, 4);
                Grid.SetColumn(TerminalBorder, 0);
                Grid.SetColumnSpan(TerminalBorder, 1);
                Grid.SetColumn(TerminalSideSplitter, 1);
            }
            else
            {
                TerminalLeftCol.Width = TerminalRightCol.Width = new GridLength(0);
                TerminalBottomRow.Height = GridLength.Auto;
                Grid.SetRow(TerminalBorder, 3);
                Grid.SetRowSpan(TerminalBorder, 1);
                Grid.SetColumn(TerminalBorder, 0);
                Grid.SetColumnSpan(TerminalBorder, 5);
            }
        }

        var termText = visible ? "Hide Terminal" : "Show Terminal";
        StudioTerminalMenu.Text = termText;
        StudioTerminalToggleLabel.Text = termText;
        StudioTerminalStatusLabel.Text = visible ? "Terminal: Open" : "Terminal";
        ToolTipService.SetToolTip(StudioTerminalToggle, $"{termText} (Ctrl+`)");
        AutomationProperties.SetName(StudioTerminalToggle, termText);
        TerminalMaximizeIcon.Glyph = maximized ? "\uE73F" : "\uE740";
        var tip = maximized ? "Restore Terminal Size (Ctrl+Shift+M)" : "Maximize Terminal (Ctrl+Shift+M)";
        ToolTipService.SetToolTip(TerminalMaximizeButton, tip);
        AutomationProperties.SetName(TerminalMaximizeButton, tip);
        if (TerminalDockPositionButton is not null)
        {
            TerminalDockPositionButton.Content = _terminalDockPosition switch
            {
                TerminalDockPosition.Right => "Right",
                TerminalDockPosition.Left => "Left",
                _ => "Bottom",
            };
        }
        ApplyTerminalHeight();
    }

    private void FocusStudioTerminal()
    {
        if (!InTerminal) return;
        if (TerminalInteractiveReady)
        {
            FocusTerminalWeb();
            return;
        }
        if (_studioTerminal is not null && TerminalCommand.Focus(FocusState.Programmatic)) return;
        if (TerminalNew.IsEnabled && TerminalNew.Focus(FocusState.Programmatic)) return;
        StudioTerminalToggle.Focus(FocusState.Programmatic);
    }

    private TerminalShellKind SelectedTerminalShell() => TerminalShellCombo.SelectedIndex switch
    {
        1 => TerminalShellKind.Cmd,
        2 => TerminalShellKind.GitBash,
        _ => TerminalShellKind.PowerShell,
    };

    private static bool IsRunnableScript(string path) => Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".ps1" or ".py" or ".js" or ".bat" or ".cmd" or ".sh" => true,
        _ => false,
    };

    private static string BuildRunScriptCommand(string filePath, TerminalShellKind shell)
    {
        var ext = Path.GetExtension(filePath).ToLowerInvariant();
        return (ext, shell) switch
        {
            (".ps1", TerminalShellKind.PowerShell) => $"& \"{filePath}\"",
            (".ps1", _) => $"powershell -NoProfile -ExecutionPolicy Bypass -File \"{filePath}\"",
            (".bat" or ".cmd", TerminalShellKind.Cmd) => $"\"{filePath}\"",
            (".bat" or ".cmd", _) => $"cmd /c \"\\\"{filePath}\\\"\"",
            (".py", _) => $"python \"{filePath}\"",
            (".js", _) => $"node \"{filePath}\"",
            (".sh", TerminalShellKind.GitBash) => $"bash \"{filePath.Replace('\\', '/')}\"",
            (".sh", _) => BuildBashInvocationForShell(filePath, shell),
            _ => $"\"{filePath}\"",
        };
    }

    private static string BuildBashInvocationForShell(string filePath, TerminalShellKind shell)
    {
        var unixPath = filePath.Replace('\\', '/');
        var gitBash = PowerShellTerminal.ResolveShell(TerminalShellKind.GitBash);
        if (gitBash is { ExePath: var bashExe })
        {
            return shell == TerminalShellKind.PowerShell
                ? $"& \"{bashExe}\" \"{unixPath}\""
                : $"\"{bashExe}\" \"{unixPath}\"";
        }
        return $"bash \"{unixPath}\"";
    }

    private void AskAiAboutTerminalOutput()
    {
        if (!_unified || !_terminalPreview) return;
        var shellName = _studioTerminal?.ShellDisplayName ?? SelectedTerminalShell().ToString();
        var rawOut = (_latestTerminalOutput ?? "").Trim();
        var snippet = rawOut.Length > 3500 ? rawOut[^3500..] : rawOut;
        if (string.IsNullOrWhiteSpace(snippet)) snippet = "No terminal output yet.";
        var contextHeader = new StringBuilder();
        if (_studio.Project is { } proj) contextHeader.AppendLine($"Project: {proj.Root}");
        if (_studio.Document is { } doc) contextHeader.AppendLine($"Active File: {doc.Path}");
        contextHeader.AppendLine($"Shell: {shellName}");
        contextHeader.AppendLine("--- Terminal Output ---");
        contextHeader.Append(snippet);

        if (AiToolPanel.Visibility != Visibility.Visible) ToggleAiToolPanel();
        AddPendingAttachment(new AiAttachmentRecord(
            Guid.NewGuid().ToString("N")[..8],
            "file",
            $"Terminal ({shellName})",
            $"terminal://{shellName}",
            contextHeader.ToString()));
        AiToolInput.Text = "Analyze this terminal output and give the exact fix or next command:";
        AiToolInput.Select(AiToolInput.Text.Length, 0);
        AiToolContextLabel.Text = $"Attached Terminal ({shellName}) transcript — press Send.";
        AiToolInput.Focus(FocusState.Programmatic);
    }

    private void RunActiveStudioScript()
    {
        if (!_unified || _studio.Document is not { } doc || !IsRunnableScript(doc.Path)) return;
        if (_studio.IsDirty)
        {
            StudioMessageText("Save your changes (Ctrl+S) before running this script.");
            return;
        }
        RunCommandInStudioTerminal(
            cmdForShell: shell => BuildRunScriptCommand(doc.Path, shell),
            statusMsg: $"Running {Path.GetFileName(doc.Path)} in Anvil Shell…");
    }

    private void RunCommandInStudioTerminal(Func<TerminalShellKind, string> cmdForShell, string? statusMsg = null)
    {
        if (!_unified) return;
        if (!_terminalVisible) SetTerminalVisibility(true);

        if (_studioTerminal is { } live)
        {
            var cmd = cmdForShell(live.Shell);
            TerminalCommand.Text = cmd;
            SendTerminalInput(interrupt: false);
            FocusStudioTerminal();
        }
        else if (!_terminalEnding && !_terminalStarting && !_terminalCleanupFailed)
        {
            var shell = SelectedTerminalShell();
            OpenNewPowerShell(pendingCommand: cmdForShell(shell));
        }
        if (!string.IsNullOrWhiteSpace(statusMsg)) StudioMessageText(statusMsg);
    }

    private void OpenNewPowerShell(string? pendingCommand = null) =>
        LaunchTerminalSession(SelectedTerminalShell(), pendingCommand);

    private void LaunchTerminalSession(TerminalShellKind shellKind, string? pendingCommand = null,
        string? customExecutable = null, string? customArguments = null, string? customName = null, string? projectRootOverride = null)
    {
        var explicitProject = _studio.Project;
        if (explicitProject is null && !_unified && projectRootOverride is null) return;
        if (customExecutable is null && PowerShellTerminal.ResolveShell(shellKind) is null)
        {
            if (!_terminalVisible) SetTerminalVisibility(true);
            OpenTerminalErrorTab(shellKind == TerminalShellKind.GitBash
                ? "Git Bash wasn’t found on this PC. Choose PowerShell or CMD."
                : $"{shellKind} isn’t available on this PC.", shellKind == TerminalShellKind.GitBash ? "Git Bash" : shellKind.ToString());
            return;
        }
        if (_terminalTabs.Count >= TerminalTabLimit)
        {
            SetStatus($"Shell tab limit ({TerminalTabLimit}) reached. Close a tab before opening another.");
            return;
        }
        if (!_terminalVisible) SetTerminalVisibility(true);
        EnsureTerminalWeb();
        var baseName = customName is not null
            ? (customName.StartsWith("SSH", StringComparison.OrdinalIgnoreCase) ? "SSH" : customName)
            : shellKind switch { TerminalShellKind.Cmd => "CMD", TerminalShellKind.GitBash => "Git Bash", _ => "PowerShell" };
        var number = ++_terminalTabSequence;
        var tab = new TerminalTab
        {
            Id = "t" + number,
            Title = $"{baseName} {number}",
            State = customName is not null ? $"Starting {customName}…" : shellKind switch
            {
                TerminalShellKind.Cmd => "Starting CMD…",
                TerminalShellKind.GitBash => "Starting Git Bash…",
                _ => "Starting PowerShell…",
            },
        };
        _terminalTabs.Add(tab);
        _activeTerminalTab = tab;
        _terminalStarting = true;
        _visibleTerminalOutput = "\u0000";
        TerminalCommand.Text = "";
        RefreshTerminalTabs();
        RenderTerminalState();
        if (!_terminalTextMode && _terminalWebReady) PostTerminalWebMessage(new { type = "activate", id = tab.Id });
        var viewport = GetTerminalViewport() ?? TerminalViewport.Default;
        StartWork(async token =>
        {
            try
            {
                var session = await Task.Run(() =>
                {
                    var target = explicitProject;
                    if (projectRootOverride is not null)
                        target = ProjectDisk.OpenProject(projectRootOverride, token).Project;
                    else if (target is null)
                        target = ProjectDisk.OpenProject(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), token).Project;
                    return customExecutable is not null
                        ? PowerShellTerminal.StartCustom(target!, _terminalScratch, viewport, token, customExecutable, customArguments ?? "", customName ?? "Shell")
                        : PowerShellTerminal.Start(target!, _terminalScratch, viewport, token, shellKind);
                }, token);
                if (!_terminalTabs.Contains(tab))
                {
                    _ = Task.Run(async () => { try { await session.DisposeAsync(); } catch { } });
                    return;
                }
                tab.Session = session;
                tab.Project = session.Project;
                tab.State = $"{session.ShellDisplayName} running";
                tab.Record = new TerminalSessionRecord
                {
                    Shell = session.ShellDisplayName,
                    ShellKind = session.IsCustomShell ? "Custom" : shellKind.ToString(),
                    ProjectRoot = session.Project.Root,
                    StartedUtc = DateTime.UtcNow.ToString("o"),
                    Status = "running",
                };
                _lastTerminalProject = session.Project;
                _activeTerminalTab = tab;
                _visibleTerminalOutput = "\u0000";
                TerminalCommand.Text = "";
                SaveTerminalSessionRecord(tab.Record);
                if (!_terminalTextMode && _terminalWebReady)
                {
                    PostTerminalWebMessage(new { type = "reset", id = tab.Id });
                    PostTerminalWebMessage(new { type = "activate", id = tab.Id });
                }
                RefreshTerminalTabs();
                RenderTerminalState();
                RenderTerminalOutput(force: true);
                _terminalTimer ??= CreateTerminalTimer();
                _terminalTimer.Start();
                if (!string.IsNullOrWhiteSpace(pendingCommand))
                {
                    if (TerminalInteractiveReady)
                    {
                        var command = pendingCommand;
                        _ = Task.Run(() => { try { session.SendInputText(command + "\r"); } catch { } });
                    }
                    else
                    {
                        TerminalCommand.Text = pendingCommand;
                        SendTerminalInput(interrupt: false);
                    }
                }
            }
            catch (Exception ex) when (IsTerminalError(ex))
            {
                TraceTerminalError(ex);
                var message = ex switch
                {
                    StudioException { Reason: StudioFailure.Changed } => "Project folder changed. Reopen it before starting a terminal.",
                    StudioException { Reason: StudioFailure.UnsafeLocation } => "Project folder is no longer supported. Choose an ordinary local NTFS folder.",
                    FileNotFoundException or DirectoryNotFoundException => "Shell or project folder is missing. Check selection and retry.",
                    Win32Exception { NativeErrorCode: 2 or 3 } => "Selected shell executable isn’t available. Check Windows and retry.",
                    UnauthorizedAccessException or Win32Exception { NativeErrorCode: 5 } => "Windows denied terminal access. Check permissions and retry.",
                    _ => "Terminal couldn’t start. Check the project folder and try New Session again.",
                };
                if (_terminalTabs.Contains(tab)) tab.State = message;
                else _idleTerminalState = message;
            }
            finally { _terminalStarting = false; RefreshTerminalTabs(); RenderTerminalState(); }
        }, FocusStudioTerminal);
    }

    private void OpenTerminalErrorTab(string message, string title)
    {
        var number = ++_terminalTabSequence;
        var tab = new TerminalTab { Id = "t" + number, Title = $"{title} {number}", State = message };
        _terminalTabs.Add(tab);
        _activeTerminalTab = tab;
        _visibleTerminalOutput = "\u0000";
        RefreshTerminalTabs();
        RenderTerminalState();
        RenderTerminalOutput(force: true);
        FocusStudioTerminal();
    }

    private void RefreshTerminalTabs()
    {
        if (!_terminalPreview || TerminalTabStrip is null) return;
        TerminalTabStrip.Children.Clear();
        foreach (var tab in _terminalTabs)
        {
            var id = tab.Id;
            var active = ReferenceEquals(tab, _activeTerminalTab);
            var tabButton = new Button
            {
                Content = tab.Title,
                FontSize = 11.5,
                Padding = new Thickness(8, 2, 8, 2),
                MinHeight = 24,
                CornerRadius = new CornerRadius(5),
                FontWeight = active ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal,
                Opacity = active ? 1.0 : 0.72,
            };
            ToolTipService.SetToolTip(tabButton, tab.State);
            AutomationProperties.SetAutomationId(tabButton, "TerminalTab_" + id);
            AutomationProperties.SetName(tabButton, "Shell tab " + tab.Title + (active ? " active" : ""));
            tabButton.Click += (_, _) => ActivateTerminalTab(id);
            TerminalTabStrip.Children.Add(tabButton);
            var close = new Button
            {
                Content = "\u00D7",
                FontSize = 11,
                Padding = new Thickness(5, 0, 5, 0),
                MinWidth = 22,
                MinHeight = 24,
                CornerRadius = new CornerRadius(5),
            };
            ToolTipService.SetToolTip(close, $"Close {tab.Title}");
            AutomationProperties.SetAutomationId(close, "TerminalTabClose_" + id);
            AutomationProperties.SetName(close, $"Close shell tab {tab.Title}");
            close.Click += (_, _) => _ = CloseTerminalTabAsync(id);
            TerminalTabStrip.Children.Add(close);
        }
        TerminalTabStrip.Visibility = _terminalTabs.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void ActivateTerminalTab(string id)
    {
        var tab = FindTerminalTab(id);
        if (tab is null) { RefreshTerminalTabs(); return; }
        _activeTerminalTab = tab;
        _lastTerminalProject = tab.Project ?? _lastTerminalProject;
        _terminalSending = false;
        _visibleTerminalOutput = "\u0000";
        TerminalCommand.Text = "";
        RefreshTerminalTabs();
        RenderTerminalState();
        RenderTerminalOutput(force: true);
        if (TerminalInteractiveReady && tab.Session is not null)
            PostTerminalWebMessage(new { type = "activate", id = tab.Id });
        RefreshCommands();
        FocusStudioTerminal();
    }

    private Task CloseTerminalTabAsync(string id)
    {
        var tab = FindTerminalTab(id);
        if (tab is null) return _terminalStop;
        var label = tab.Session?.ShellDisplayName ?? tab.Title;
        if (tab.Session is null)
        {
            RemoveTerminalTab(tab);
            if (_terminalTabs.Count == 0) _idleTerminalState = $"{label} session closed.";
            RefreshTerminalTabs();
            RenderTerminalState();
            RenderTerminalOutput(force: true);
            return _terminalStop;
        }
        return EndTerminalTabAsync(tab, $"{label} session closed.", focusAfter: ReferenceEquals(tab, _activeTerminalTab));
    }

    private void RemoveTerminalTab(TerminalTab tab)
    {
        var index = _terminalTabs.IndexOf(tab);
        if (index < 0) return;
        _terminalTabs.RemoveAt(index);
        if (ReferenceEquals(tab, _activeTerminalTab))
        {
            _activeTerminalTab = _terminalTabs.Count == 0 ? null : _terminalTabs[Math.Min(index, _terminalTabs.Count - 1)];
            _visibleTerminalOutput = "\u0000";
        }
        PostTerminalWebMessage(new { type = "dispose", id = tab.Id });
        RefreshTerminalTabs();
        RenderTerminalState();
        RenderTerminalOutput(force: true);
        if (TerminalInteractiveReady && _activeTerminalTab is { Session: not null } next)
            PostTerminalWebMessage(new { type = "activate", id = next.Id });
    }

    private void SaveTerminalSessionRecord(TerminalSessionRecord? record = null)
    {
        record ??= _terminalSessionRecord;
        if (record is null || string.IsNullOrEmpty(_profilePath)) return;
        try { TerminalEcosystem.SaveSession(_profilePath, record); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { Debug.WriteLine($"Terminal session history: {ex.GetType().Name}"); }
    }

    private DispatcherQueueTimer CreateTerminalTimer()
    {
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(33);
        timer.Tick += OnTerminalTick;
        return timer;
    }

    private async void OnTerminalTick(DispatcherQueueTimer sender, object args)
    {
        if (_terminalPolling || _terminalTabs.Count == 0) return;
        _terminalPolling = true;
        try
        {
            var interactive = TerminalInteractiveReady;
            foreach (var tab in _terminalTabs.ToArray())
            {
                if (tab.Session is not { } session) continue;
                // PTY sizing is owned by the xterm fit/resize bridge (or the initial launch viewport);
                // polling never resizes the shell, so switching to the text transcript preserves output.
                TerminalRead snapshot;
                string raw;
                try
                {
                    (snapshot, raw) = await Task.Run(() => (session.Read(null), interactive ? session.ReadRaw() : ""));
                }
                catch (Exception ex) when (IsTerminalError(ex))
                {
                    TraceTerminalError(ex);
                    if (tab.Session == session)
                        await EndTerminalTabAsync(tab, "Terminal connection lost. Choose New Session to retry.", focusAfter: false);
                    continue;
                }
                if (tab.Session != session) continue;
                tab.LatestOutput = session.TranscriptText;
                if (raw.Length > 0) PushTerminalRaw(tab.Id, raw);
                if (ReferenceEquals(tab, _activeTerminalTab)) RenderTerminalOutput();
                if (snapshot.ExitCode is { } code)
                    await EndTerminalTabAsync(tab, $"{session.ShellDisplayName} exited with code {code}.", focusAfter: false, exitCode: code);
                else if (snapshot.StreamClosed)
                    await EndTerminalTabAsync(tab, "Terminal output closed. Choose New Session to retry.", focusAfter: false);
            }
        }
        finally { _terminalPolling = false; }
    }

    private async void SendTerminalInput(bool interrupt)
    {
        if (_studioTerminal is not { } session) return;
        var input = TerminalCommand.Text;
        _terminalSending = true;
        RefreshCommands();
        try
        {
            await Task.Run(() => { if (interrupt) session.Interrupt(); else session.SendLine(input); });
            if (_studioTerminal == session)
            {
                if (!interrupt)
                {
                    var trimmed = input.Trim();
                    if (trimmed.Length > 0)
                    {
                        _terminalHistory.Add(trimmed);
                        if (_terminalHistory.Count > 100) _terminalHistory.RemoveAt(0);
                        _terminalHistoryIndex = -1;
                    }
                    if (TerminalCommand.Text == input) TerminalCommand.Text = "";
                }
                _terminalState = $"{session.ShellDisplayName} running";
                RenderTerminalState();
            }
        }
        catch (Exception ex) when (IsTerminalError(ex))
        {
            TraceTerminalError(ex);
            // The timer owns ordinary process exit, including the real exit code.
            if (_studioTerminal == session)
            {
                _terminalState = "Input wasn’t sent. Wait for PowerShell or close the session to retry.";
                RenderTerminalState();
            }
        }
        finally
        {
            if (_studioTerminal == session) { _terminalSending = false; RefreshCommands(); }
        }
    }

    private void CloseStudioTerminal()
    {
        if (_activeTerminalTab is not { } tab) return;
        var label = tab.Session?.ShellDisplayName ?? tab.Title;
        _ = EndTerminalTabAsync(tab, $"{label} session closed.", focusAfter: true);
    }

    private Task EndStudioTerminalAsync(string status, bool focusAfter, int? exitCode = null) =>
        _activeTerminalTab is { } tab ? EndTerminalTabAsync(tab, status, focusAfter, exitCode) : _terminalStop;

    private async Task EndAllTerminalTabsAsync()
    {
        foreach (var tab in _terminalTabs.ToArray())
        {
            var label = tab.Session?.ShellDisplayName ?? tab.Title;
            await EndTerminalTabAsync(tab, $"{label} session closed.", focusAfter: false);
        }
    }

    private Task EndTerminalTabAsync(TerminalTab tab, string status, bool focusAfter, int? exitCode = null)
    {
        if (!_terminalTabs.Contains(tab)) return _terminalStop;
        if (tab.Session is not { } session)
        {
            RemoveTerminalTab(tab);
            if (_terminalTabs.Count == 0) _idleTerminalState = status;
            RenderTerminalState();
            return _terminalStop;
        }
        tab.Session = null;
        _terminalEnding = true;
        if (ReferenceEquals(tab, _activeTerminalTab))
        {
            _terminalSending = false;
            _terminalState = "Closing PowerShell…";
            TerminalCommand.Text = "";
        }
        if (tab.Record is { } record)
        {
            record.ClosedUtc = DateTime.UtcNow.ToString("o");
            record.ExitCode = exitCode;
            record.Status = exitCode is { } code ? $"exited {code}" : "closed";
            SaveTerminalSessionRecord(record);
            tab.Record = null;
        }
        if (ReferenceEquals(tab, _activeTerminalTab)) RenderTerminalState();
        return _terminalStop = FinishTerminalTabAsync(tab, session, status, focusAfter);
    }

    private async Task FinishTerminalTabAsync(TerminalTab tab, PowerShellTerminal session, string status, bool focusAfter)
    {
        string? finalText = null;
        var nextStatus = status;
        try
        {
            // Close the owned job without waiting on a possibly blocked pipe write.
            finalText = await Task.Run(async () => { await session.DisposeAsync(); return session.TranscriptText; });
        }
        catch (Exception ex) when (IsTerminalError(ex))
        {
            TraceTerminalError(ex);
            nextStatus = "Terminal cleanup couldn’t be confirmed. Close Makaw before starting another session.";
            _terminalCleanupFailed = true;
        }
        finally
        {
            _terminalEnding = false;
            var wasActive = ReferenceEquals(tab, _activeTerminalTab);
            if (_terminalTabs.Contains(tab))
            {
                if (finalText is not null) tab.LatestOutput = finalText;
                RemoveTerminalTab(tab);
            }
            if (_terminalTabs.Count == 0)
            {
                _idleTerminalState = nextStatus;
                if (finalText is not null) _idleTerminalOutput = finalText;
            }
            if (!_closing)
            {
                RefreshTerminalTabs();
                RenderTerminalState();
                RenderTerminalOutput(force: true);
                if (focusAfter && (wasActive || _activeTerminalTab is null)) FocusStudioTerminal();
            }
        }
    }

    private void OnTerminalShellSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        if (!_initialized) return;
        RenderTerminalState();
    }

    private void RenderTerminalState()
    {
        if (!_terminalPreview || TerminalShellCombo is null || TerminalCommand is null ||
            TerminalOutput is null || TerminalState is null || TerminalDirectory is null) return;
        var shellName = _studioTerminal?.ShellDisplayName ?? SelectedTerminalShell() switch
        {
            TerminalShellKind.Cmd => "CMD",
            TerminalShellKind.GitBash => "Git Bash",
            _ => "PowerShell",
        };
        TerminalCommand.PlaceholderText = $"One {shellName} command · Enter to send";
        AutomationProperties.SetName(TerminalCommand, $"{shellName} command");
        TerminalOutput.PlaceholderText = $"{shellName} output appears here. Commands run with your Windows permissions.";
        var next = _terminalState;
        if (_studioTerminal is { } session && _studio.Project is not null && session.Project != _studio.Project)
            next += " · started in a different project";
        if (TerminalState.Text != next)
        {
            TerminalState.Text = next;
            FrameworkElementAutomationPeer.FromElement(TerminalState)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
        }
        TerminalDirectory.Text = (_lastTerminalProject, _studio.Project) switch
        {
            ({ } last, _) => $"Starting folder: {last.Root}",
            (_, { } project) => $"Next starting folder: {project.Root}",
            _ when _unified => $"Starting folder: {Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)}",
            _ => "Open Project before starting PowerShell.",
        };
        ToolTipService.SetToolTip(TerminalDirectory, TerminalDirectory.Text);

        RefreshCommands();
    }

    private void RenderTerminalOutput(bool force = false)
    {
        if (!InTerminal) return;
        if (!force && _visibleTerminalOutput == _latestTerminalOutput) return;
        if (!force && TerminalFocusWithin(TerminalOutput) && TerminalOutput.SelectionLength != 0) return;
        _visibleTerminalOutput = _latestTerminalOutput;
        TerminalOutput.Text = _visibleTerminalOutput;
        // The native textbox keeps normal selection/copy. A focused selection
        // defers refresh until released, so a burst never replaces copied text.
        TerminalOutput.Select(TerminalOutput.Text.Length, 0);
        ScrollTextBoxToBottom(TerminalOutput);
    }

    private static void ScrollTextBoxToBottom(DependencyObject root)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is ScrollViewer sv)
            {
                sv.ChangeView(null, sv.ScrollableHeight, null, disableAnimation: true);
                return;
            }
            ScrollTextBoxToBottom(child);
        }
    }

    private void OnTerminalSelectionChanged(object sender, RoutedEventArgs args)
    {
        if (TerminalOutput.SelectionLength == 0) DispatcherQueue.TryEnqueue(() => RenderTerminalOutput());
    }

    private void OnTerminalInputChanged(object sender, TextChangedEventArgs args) => RefreshCommands();

    private void OnTerminalInputKey(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter)
        {
            args.Handled = true;
            Execute("TerminalRun");
        }
        else if (args.Key == VirtualKey.Up && _terminalHistory.Count > 0)
        {
            _terminalHistoryIndex = _terminalHistoryIndex < 0 ? _terminalHistory.Count - 1 : Math.Max(0, _terminalHistoryIndex - 1);
            TerminalCommand.Text = _terminalHistory[_terminalHistoryIndex];
            TerminalCommand.Select(TerminalCommand.Text.Length, 0);
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.Down && _terminalHistory.Count > 0)
        {
            if (_terminalHistoryIndex < 0) return;
            _terminalHistoryIndex++;
            if (_terminalHistoryIndex >= _terminalHistory.Count)
            {
                _terminalHistoryIndex = -1;
                TerminalCommand.Text = "";
            }
            else
            {
                TerminalCommand.Text = _terminalHistory[_terminalHistoryIndex];
                TerminalCommand.Select(TerminalCommand.Text.Length, 0);
            }
            args.Handled = true;
        }
    }

    private TerminalViewport? GetTerminalViewport() => InTerminal && TerminalOutput.ActualWidth > 0 && TerminalOutput.ActualHeight > 0
        ? TerminalViewport.FromDips(TerminalOutput.ActualWidth, TerminalOutput.ActualHeight) : null;

    private void OnTerminalSplitterDrag(object sender, DragDeltaEventArgs args) => ResizeTerminal(-args.VerticalChange);

    private void OnTerminalSplitterKey(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key is not (VirtualKey.Up or VirtualKey.Down)) return;
        ResizeTerminal(args.Key == VirtualKey.Up ? 16 : -16);
        args.Handled = true;
    }

    private void OnTerminalSplitterDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        _terminalHeight = 340;
        ApplyTerminalHeight();
        SaveAnvilLayout();
    }

    private void OnTerminalSideSplitterDrag(object sender, DragDeltaEventArgs args) =>
        ResizeTerminalSide(_terminalDockPosition == TerminalDockPosition.Left ? args.HorizontalChange : -args.HorizontalChange);

    private void OnTerminalSideSplitterKey(object sender, KeyRoutedEventArgs args) =>
        ResizeWithKey(args, d => ResizeTerminalSide(_terminalDockPosition == TerminalDockPosition.Left ? d : -d), 16);

    private void OnTerminalSideSplitterDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        _terminalSideWidth = 420;
        ApplyTerminalHeight();
        SaveAnvilLayout();
    }

    private void ResizeTerminalSide(double delta)
    {
        _terminalSideWidth = Math.Clamp(_terminalSideWidth + delta, 260, 780);
        ApplyTerminalHeight();
        SaveAnvilLayout();
    }

    private void ResizeTerminal(double delta)
    {
        var maxH = StudioPage.ActualHeight > 0 ? Math.Max(260, StudioPage.ActualHeight - 130) : 760;
        _terminalHeight = Math.Clamp(_terminalHeight + delta, 140, maxH);
        ApplyTerminalHeight();
        SaveAnvilLayout();
    }

    private void ApplyTerminalHeight()
    {
        if (!InTerminal) return;
        if (_terminalMaximized)
        {
            TerminalDock.Height = double.NaN;
            TerminalDock.Width = double.NaN;
            return;
        }
        if (_terminalDockPosition == TerminalDockPosition.Bottom)
        {
            TerminalDock.Width = double.NaN;
            var maxH = StudioPage.ActualHeight > 0 ? Math.Max(220, StudioPage.ActualHeight - 130) : _terminalHeight;
            TerminalDock.Height = Math.Clamp(_terminalHeight, 140, maxH);
        }
        else
        {
            TerminalDock.Height = double.NaN;
            TerminalDock.Width = double.NaN;
            var maxW = StudioPage.ActualWidth > 0 ? Math.Max(280, StudioPage.ActualWidth * 0.65) : 780;
            var w = Math.Clamp(_terminalSideWidth, 260, maxW);
            if (_terminalDockPosition == TerminalDockPosition.Right)
            {
                TerminalRightCol.Width = new GridLength(w);
                TerminalLeftCol.Width = new GridLength(0);
            }
            else
            {
                TerminalLeftCol.Width = new GridLength(w);
                TerminalRightCol.Width = new GridLength(0);
            }
        }
        PostTerminalWebMessage(new { type = "fit" });
    }

    private sealed class AnvilLayoutState
    {
        public double ExplorerWidth { get; set; } = 276;
        public bool ExplorerOnRight { get; set; }
        public double RightPaneWidth { get; set; } = 380;
        public double TerminalHeight { get; set; } = 340;
        public double TerminalSideWidth { get; set; } = 420;
        public string TerminalDockPosition { get; set; } = "Bottom";
    }

    private void LoadAnvilLayout()
    {
        if (string.IsNullOrEmpty(_profilePath)) return;
        var path = Path.Combine(_profilePath, "anvil-layout.json");
        try
        {
            if (!File.Exists(path)) return;
            var s = JsonSerializer.Deserialize<AnvilLayoutState>(File.ReadAllText(path));
            if (s is null) return;
            _studioExplorerWidth = Math.Clamp(s.ExplorerWidth, 160, 640);
            _studioExplorerOnRight = s.ExplorerOnRight;
            _studioRightPaneWidth = Math.Clamp(s.RightPaneWidth, 240, 760);
            _terminalHeight = Math.Clamp(s.TerminalHeight, 140, 760);
            _terminalSideWidth = Math.Clamp(s.TerminalSideWidth, 260, 780);
            _terminalDockPosition = Enum.TryParse<TerminalDockPosition>(s.TerminalDockPosition, true, out var pos)
                ? pos : TerminalDockPosition.Bottom;
        }
        catch { }
    }

    private void SaveAnvilLayout()
    {
        if (string.IsNullOrEmpty(_profilePath) || !_initialized) return;
        try
        {
            Directory.CreateDirectory(_profilePath);
            var s = new AnvilLayoutState
            {
                ExplorerWidth = Math.Round(_studioExplorerWidth, 1),
                ExplorerOnRight = _studioExplorerOnRight,
                RightPaneWidth = Math.Round(_studioRightPaneWidth, 1),
                TerminalHeight = Math.Round(_terminalHeight, 1),
                TerminalSideWidth = Math.Round(_terminalSideWidth, 1),
                TerminalDockPosition = _terminalDockPosition.ToString(),
            };
            File.WriteAllText(Path.Combine(_profilePath, "anvil-layout.json"), JsonSerializer.Serialize(s));
        }
        catch { }
    }

    private static bool IsTerminalError(Exception ex) => IsStudioError(ex) ||
        ex is Win32Exception or InvalidOperationException or TimeoutException;

    private static void TraceTerminalError(Exception ex) => Debug.WriteLine($"Studio terminal: {ex.GetType().Name} (0x{ex.HResult:X8})");
}
