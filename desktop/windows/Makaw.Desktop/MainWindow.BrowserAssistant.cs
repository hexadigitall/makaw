using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    public sealed class AssistantMessage(string role, string body, string timestamp) : INotifyPropertyChanged
    {
        private string _body = body;

        public string Role { get; } = role;
        public string Timestamp { get; } = timestamp;
        public bool IsUser => string.Equals(Role, "You", StringComparison.Ordinal);

        public string Body
        {
            get => _body;
            internal set
            {
                if (_body == value) return;
                _body = value;
                PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Body)));
            }
        }

        public event PropertyChangedEventHandler? PropertyChanged;
    }

    private sealed class AssistantSettings
    {
        public string EndpointUrl { get; set; } = "http://localhost:11434/v1/chat/completions";
        public string Model { get; set; } = "llama3.2";
        public string ApiKey { get; set; } = "";
    }

    private static readonly HttpClient AssistantHttp = new() { Timeout = TimeSpan.FromSeconds(120) };

    private readonly ObservableCollection<AssistantMessage> _assistantMessages = [];
    private AssistantSettings _assistantSettings = new();
    private CancellationTokenSource? _assistantCts;
    private bool _assistantStreaming;

    private string AssistantSettingsPath => Path.Combine(_browserDataPath, "browser-assistant.json");

    private Control[] RegisterBrowserAssistantCommands()
    {
        if (!_browserPreview || !_unified) return [];

        LoadAssistantSettings();
        BrowserAssistantList.ItemsSource = _assistantMessages;
        if (_assistantMessages.Count == 0)
        {
            _assistantMessages.Add(new AssistantMessage(
                "Makaw AI",
                "Ask a question or click Summarize Page. Connects to your configured OpenAI-compatible/Ollama endpoint, or extracts a local on-device digest when offline.",
                DateTime.Now.ToString("HH:mm")));
        }

        BrowserShieldButton.Visibility = Visibility.Visible;
        BrowserAssistantButton.Visibility = Visibility.Visible;
        DrawerAssistantTab.Visibility = Visibility.Visible;

        Add("BrowserShieldToggle", () =>
        {
            BrowserContentShield.Enabled = !BrowserContentShield.Enabled;
            foreach (var tab in _tabs) tab.Engine?.SyncShieldSetting();
            UpdateBrowserSurface();
            BrowserStatus.Text = BrowserContentShield.Enabled
                ? "Content Shield enabled (blocking ad, tracker, pop-up & overlay scripts)"
                : "Content Shield paused for this session";
        }, () => _unified && InBrowser);

        Add("BrowserAssistantDrawer", () =>
        {
            if (ActiveTab?.IsPrivate == true)
            {
                BrowserStatus.Text = "AI Assistant is disabled in Private tabs.";
                return;
            }
            if (!InBrowser) ShowPanel(ShellPanel.Browser);
            ToggleBrowserDrawer(BrowserDrawerMode.Assistant);
            if (_browserDrawer == BrowserDrawerMode.Assistant) BrowserAssistantInput.Focus(FocusState.Programmatic);
        }, () => _unified && _initialized && !_closing && ActiveTab?.IsPrivate != true, VirtualKey.A, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);

        Add("BrowserDrawerAssistantTab", () => SetBrowserDrawer(BrowserDrawerMode.Assistant),
            () => _unified && InBrowser && ActiveTab?.IsPrivate != true);

        Add("BrowserAssistantSend", () => _ = SendAssistantPromptAsync(null),
            () => _unified && InBrowser && ActiveTab?.IsPrivate != true && !_assistantStreaming && !string.IsNullOrWhiteSpace(BrowserAssistantInput.Text));

        Add("BrowserAssistantSummarize", () => _ = SendAssistantPromptAsync("Summarize this page clearly in concise bullet points."),
            () => _unified && InBrowser && ActiveTab?.IsPrivate != true && !_assistantStreaming);

        Add("BrowserAssistantStop", StopAssistantStreaming,
            () => _unified && _assistantStreaming);

        Add("BrowserAssistantClear", () =>
        {
            _assistantMessages.Clear();
            RefreshCommands();
        }, () => _unified && InBrowser && !_assistantStreaming && _assistantMessages.Count > 0);
        Add("BrowserAssistantExportMd", () => _ = ExportAssistantChatAsync(asPdf: false),
            () => _unified && InBrowser && _assistantMessages.Count > 0);
        Add("BrowserAssistantExportPdf", () => _ = ExportAssistantChatAsync(asPdf: true),
            () => _unified && InBrowser && _assistantMessages.Count > 0);

        Add("BrowserAssistantToggleConfig", () =>
        {
            BrowserAssistantConfigPanel.Visibility = BrowserAssistantConfigPanel.Visibility == Visibility.Visible
                ? Visibility.Collapsed
                : Visibility.Visible;
            if (BrowserAssistantConfigPanel.Visibility == Visibility.Collapsed)
            {
                SaveAssistantSettings();
            }
        }, () => _unified && InBrowser);

        return
        [
            BrowserShieldButton, BrowserAssistantButton, DrawerAssistantTab,
            BrowserAssistantSendButton, BrowserAssistantSummarizeButton, BrowserAssistantStopButton,
            BrowserAssistantClearButton, BrowserAssistantConfigButton,
            BrowserAssistantExportMdButton, BrowserAssistantExportPdfButton
        ];
    }

    private async Task ExportAssistantChatAsync(bool asPdf)
    {
        if (_assistantMessages.Count == 0 || _closing) return;
        var tupleList = _assistantMessages.Select(m => (m.Role, m.Timestamp, m.Body)).ToArray();
        var exportDir = Path.Combine(
            string.IsNullOrEmpty(_profilePath) ? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments) : _profilePath,
            "exports");
        Directory.CreateDirectory(exportDir);
        var stamp = DateTime.Now.ToString("yyyyMMdd-HHmmss");
        var outPath = Path.Combine(exportDir, asPdf ? $"makaw-ai-{stamp}.pdf" : $"makaw-ai-{stamp}.md");

        try
        {
            if (asPdf)
            {
                await Task.Run(() => AiChatExporter.ExportPdf(outPath, tupleList));
            }
            else
            {
                var md = AiChatExporter.BuildMarkdown(tupleList);
                await File.WriteAllTextAsync(outPath, md, Encoding.UTF8);
            }
            BrowserStatus.Text = $"Exported AI chat to {Path.GetFileName(outPath)}";
            ShowMakawToast($"Saved AI chat: {Path.GetFileName(outPath)}");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ReaderException)
        {
            ShowIssue(ex.Message);
        }
    }

    private void LoadAssistantSettings()
    {
        try
        {
            if (File.Exists(AssistantSettingsPath))
            {
                var parsed = JsonSerializer.Deserialize<AssistantSettings>(File.ReadAllText(AssistantSettingsPath));
                if (parsed is not null) _assistantSettings = parsed;
            }
        }
        catch { }

        BrowserAssistantEndpointBox.Text = _assistantSettings.EndpointUrl;
        BrowserAssistantModelBox.Text = _assistantSettings.Model;
        BrowserAssistantKeyBox.Password = _assistantSettings.ApiKey;
    }

    private void SaveAssistantSettings()
    {
        var ep = BrowserAssistantEndpointBox.Text.Trim();
        var model = BrowserAssistantModelBox.Text.Trim();
        _assistantSettings.EndpointUrl = string.IsNullOrEmpty(ep) ? "http://localhost:11434/v1/chat/completions" : ep;
        _assistantSettings.Model = string.IsNullOrEmpty(model) ? "llama3.2" : model;
        _assistantSettings.ApiKey = BrowserAssistantKeyBox.Password;
        try
        {
            Directory.CreateDirectory(_browserDataPath);
            File.WriteAllText(AssistantSettingsPath, JsonSerializer.Serialize(_assistantSettings));
        }
        catch { }
    }

    private void OnBrowserAssistantInputChanged(object sender, TextChangedEventArgs args) => RefreshCommands();

    private void OnBrowserAssistantInputKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter)
        {
            args.Handled = Execute("BrowserAssistantSend");
        }
    }

    private void StopAssistantStreaming()
    {
        _assistantCts?.Cancel();
    }

    private async Task SendAssistantPromptAsync(string? explicitPrompt)
    {
        if (_assistantStreaming) return;
        var prompt = explicitPrompt ?? BrowserAssistantInput.Text.Trim();
        if (string.IsNullOrEmpty(prompt)) return;

        if (explicitPrompt is null) BrowserAssistantInput.Text = "";
        SaveAssistantSettings();

        _assistantMessages.Add(new AssistantMessage("You", prompt, DateTime.Now.ToString("HH:mm")));
        var reply = new AssistantMessage("Makaw AI", "Analyzing page…", DateTime.Now.ToString("HH:mm"));
        _assistantMessages.Add(reply);
        BrowserAssistantList.ScrollIntoView(reply);

        _assistantCts?.Dispose();
        _assistantCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var token = _assistantCts.Token;
        _assistantStreaming = true;
        BrowserAssistantStopButton.Visibility = Visibility.Visible;
        RefreshCommands();

        (string Title, string Url, string Excerpt)? page = null;
        try
        {
            if (BrowserAssistantIncludePage.IsChecked == true && ActiveTab?.Engine is { State: BrowserLoadState.Ready } engine)
            {
                page = await engine.ExtractPageSnapshotAsync();
            }

            // Unified path: same AiChatService as the standalone AI tool,
            // with conversation history (previously stateless per prompt).
            var entry = EnsureAiConfig().Active;
            if (entry is not null)
            {
                var history = new List<AiChatMessage>();
                history.Add(new AiChatMessage("system", "You are Makaw AI inside the Makaw desktop app. Give concise, helpful answers."));
                if (page is { } p)
                {
                    history.Add(new AiChatMessage("user", $"Active page: {p.Title} ({p.Url})\nExcerpt:\n{p.Excerpt}"));
                }
                foreach (var m in _assistantMessages)
                {
                    if (ReferenceEquals(m, reply)) break;
                    if (m.Body.Length == 0 || m.Body == "Analyzing page…") continue;
                    history.Add(new AiChatMessage(m.IsUser ? "user" : "assistant", m.Body));
                }
                var sb = new StringBuilder();
                try
                {
                    await _aiChatService.StreamWithAutoFailoverAsync(
                        EnsureAiConfig(),
                        entry,
                        history,
                        chunk =>
                        {
                            sb.Append(chunk);
                            reply.Body = sb.ToString();
                        },
                        (_, _, _) => sb.Clear(),
                        token);
                    if (sb.Length > 0) return;
                    reply.Body = "Received empty response from endpoint.";
                    return;
                }
                catch (OperationCanceledException) { throw; }
                catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or TaskCanceledException)
                {
                    // Fall through to the on-device digest below.
                    _ = ex;
                }
            }

            reply.Body = BuildLocalFallbackDigest(prompt, page);
        }
        catch (OperationCanceledException)
        {
            if (reply.Body == "Analyzing page…") reply.Body = "Generation stopped.";
        }
        finally
        {
            _assistantStreaming = false;
            BrowserAssistantStopButton.Visibility = Visibility.Collapsed;
            RefreshCommands();
            BrowserAssistantList.ScrollIntoView(reply);
        }
    }


    private static string BuildLocalFallbackDigest(string prompt, (string Title, string Url, string Excerpt)? page)
    {
        if (page is not { } p || string.IsNullOrWhiteSpace(p.Excerpt))
        {
            return $"Local endpoint unreachable ({prompt}). Open a web page with \"Use active page\" checked for an instant on-device digest, or configure a running Ollama/OpenAI-compatible Endpoint above.";
        }

        var lines = p.Excerpt
            .Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .Take(6)
            .ToArray();

        var sb = new StringBuilder();
        sb.AppendLine($"On-Device Page Digest · {p.Title}");
        sb.AppendLine(p.Url);
        sb.AppendLine();
        foreach (var line in lines)
        {
            sb.AppendLine($"• {line}");
        }
        sb.AppendLine();
        sb.Append("(Configure Endpoint for full conversational AI via Ollama or OpenAI-compatible API.)");
        return sb.ToString();
    }
}
