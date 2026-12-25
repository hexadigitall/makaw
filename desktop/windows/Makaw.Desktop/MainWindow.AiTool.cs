using System.Collections.ObjectModel;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml.Input;
using Windows.System;
using Windows.UI.Core;

namespace Makaw.Desktop;

/// <summary>
/// Makaw AI standalone chat tool (Gemini-style): one unified chat surface
/// over the configured provider registry (<see cref="AiProviderConfigStore"/>)
/// with streaming replies, provider/model switching, and seamless in-place
/// insertion into the active Folio tool (Docs Pro formatted content, Sheets
/// cells, Slides title/body, Jot/TeX text) reusing each tool's established
/// insert paths — no parallel editing stacks.
/// </summary>
public sealed partial class MainWindow
{
    private readonly ObservableCollection<AssistantMessage> _aiToolMessages = [];
    private AiProviderConfig? _aiConfig;
    private readonly AiChatService _aiChatService = new();
    private CancellationTokenSource? _aiToolCts;
    private bool _aiToolStreaming;

    private AiProviderConfig EnsureAiConfig()
    {
        if (_aiConfig is not null) return _aiConfig;
        var legacyPath = Path.Combine(_browserDataPath, "browser-assistant.json");
        _aiConfig = AiProviderConfigStore.Load(_profilePath, legacyPath);
        return _aiConfig;
    }

    private AiProviderEntry? ActiveAiProvider() => EnsureAiConfig().Active;

    private void SaveAiConfig()
    {
        if (_aiConfig is null) return;
        try { AiProviderConfigStore.Save(_profilePath, _aiConfig); } catch { }
        SyncAssistantBoxesToActiveProvider();
    }

    /// <summary>Keeps the Compass assistant's legacy endpoint boxes aligned
    /// with the active provider (its streaming now delegates to AiChatService).</summary>
    private void SyncAssistantBoxesToActiveProvider()
    {
        var active = _aiConfig?.Active;
        if (active is null) return;
        try
        {
            BrowserAssistantEndpointBox.Text = AiChatService.ResolveChatUri(active).ToString();
            BrowserAssistantModelBox.Text = active.Model;
            BrowserAssistantKeyBox.Password = active.ApiKey;
            SaveAssistantSettings();
        }
        catch { }
    }

    private Control[] RegisterAiToolCommands()
    {
        if (!_unified) return [];

        EnsureAiConfig();
        AiToolList.ItemsSource = _aiToolMessages;
        if (_aiToolMessages.Count == 0)
        {
            _aiToolMessages.Add(new AssistantMessage(
                "Makaw AI",
                "Ask anything, or use Insert to place a reply straight into your document, sheet, slides, Jot note, or TeX paper. Configure free/local and API providers via Providers…",
                DateTime.Now.ToString("HH:mm")));
        }
        RefreshAiProviderCombo();

        Add("AiToolOpen", ToggleAiToolPanel,
            () => _unified && _initialized && !_closing && !_modalDialogOpen, VirtualKey.A, VirtualKeyModifiers.Control | VirtualKeyModifiers.Menu);
        Add("AiToolClose", () => AiToolPanel.Visibility = Visibility.Collapsed,
            () => _unified && AiToolPanel.Visibility == Visibility.Visible);
        Add("AiToolSend", () => _ = SendAiToolPromptAsync(),
            () => _unified && !_aiToolStreaming && !string.IsNullOrWhiteSpace(AiToolInput.Text));
        Add("AiToolStop", () => _aiToolCts?.Cancel(),
            () => _unified && _aiToolStreaming);
        Add("AiToolClear", () =>
        {
            _aiToolMessages.Clear();
            RefreshCommands();
        }, () => _unified && !_aiToolStreaming && _aiToolMessages.Count > 0);
        Add("AiToolProviders", () => _ = ShowAiProvidersDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen);
        Add("AiToolRefreshModels", () => _ = RefreshAiModelsAsync(),
            () => _unified && !_aiToolStreaming && ActiveAiProvider() is not null);
        Add("AiToolExportMd", () => _ = ExportAiToolChatAsync(),
            () => _unified && _aiToolMessages.Count > 0);
        Add("AiInsertDocs", () => InsertAiReplyIntoDocs(),
            () => _unified && !_aiToolStreaming && _activeDocTool == ActiveDocTool.DocsStudio && LastAiReply() is not null);
        Add("AiInsertSheets", () => InsertAiReplyIntoSheets(),
            () => _unified && !_aiToolStreaming && _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && LastAiReply() is not null);
        Add("AiInsertSlides", () => InsertAiReplyIntoSlides(),
            () => _unified && !_aiToolStreaming && _activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null && LastAiReply() is not null);
        Add("AiInsertText", () => InsertAiReplyIntoText(),
            () => _unified && !_aiToolStreaming && (_activeDocTool == ActiveDocTool.Text || _activeDocTool == ActiveDocTool.LatexStudio) && LastAiReply() is not null);

        return
        [
            AiToolCloseBtn, AiProvidersBtn, AiModelsRefreshBtn, AiToolExportMdBtn, AiToolClearBtn,
            AiToolSendBtn, AiToolStopBtn,
            AiInsertDocsBtn, AiInsertSheetsBtn, AiInsertSlidesBtn, AiInsertTextBtn,
        ];
    }

    private void ToggleAiToolPanel()
    {
        var show = AiToolPanel.Visibility != Visibility.Visible;
        AiToolPanel.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
        if (show)
        {
            RefreshAiProviderCombo();
            UpdateAiContextLabel();
            AiToolInput.Focus(FocusState.Programmatic);
        }
        RefreshCommands();
    }

    private void RefreshAiProviderCombo()
    {
        var cfg = EnsureAiConfig();
        var selected = cfg.Active;
        AiProviderCombo.Items.Clear();
        foreach (var p in cfg.Providers.Where(p => p.Enabled))
        {
            AiProviderCombo.Items.Add(new ComboBoxItem
            {
                Content = $"{p.Name} · {p.Model}",
                Tag = p.Id,
                IsSelected = selected is not null && string.Equals(p.Id, selected.Id, StringComparison.Ordinal),
            });
        }
        if (AiProviderCombo.SelectedIndex < 0 && AiProviderCombo.Items.Count > 0)
            AiProviderCombo.SelectedIndex = 0;
        if (selected is not null)
            SyncAiModelSelection(selected.Model);
    }

    private void SyncAiModelSelection(string model)
    {
        if (string.IsNullOrWhiteSpace(model)) return;
        if (!AiModelCombo.Items.OfType<object>().Any(x => string.Equals(x?.ToString(), model, StringComparison.OrdinalIgnoreCase)))
        {
            AiModelCombo.Items.Add(model);
        }
        AiModelCombo.SelectedItem = model;
        AiModelCombo.Text = model;
    }

    private void OnAiProviderChanged(object sender, SelectionChangedEventArgs args)
    {
        if (!_initialized || _aiConfig is null) return;
        if (AiProviderCombo.SelectedItem is not ComboBoxItem { Tag: string id }) return;
        var entry = _aiConfig.Providers.FirstOrDefault(p => string.Equals(p.Id, id, StringComparison.Ordinal));
        if (entry is null) return;
        _aiConfig.ActiveId = entry.Id;
        SyncAiModelSelection(entry.Model);
        SaveAiConfig();
    }

    private AiProviderEntry? AiToolActiveEntry()
    {
        var active = ActiveAiProvider();
        if (active is null) return null;
        var model = AiModelCombo.Text?.Trim();
        if (string.IsNullOrWhiteSpace(model) || string.Equals(model, active.Model, StringComparison.Ordinal))
            return active;
        // Clone with picker-selected model (persisted on send).
        return new AiProviderEntry
        {
            Id = active.Id,
            Name = active.Name,
            Kind = active.Kind,
            BaseUrl = active.BaseUrl,
            ApiKey = active.ApiKey,
            Model = model,
            Enabled = active.Enabled,
        };
    }

    private async Task RefreshAiModelsAsync()
    {
        var entry = AiToolActiveEntry();
        if (entry is null) return;
        AiToolContextLabel.Text = $"Listing models for {entry.Name}…";
        try
        {
            var models = await _aiChatService.ListModelsAsync(entry, _lifetime.Token);
            AiModelCombo.Items.Clear();
            foreach (var m in models.Take(100))
                AiModelCombo.Items.Add(new ComboBoxItem { Content = m });
            if (!string.IsNullOrWhiteSpace(entry.Model))
                AiModelCombo.Text = entry.Model;
            AiToolContextLabel.Text = $"Listed {models.Count} model(s) for {entry.Name}.";
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or InvalidOperationException)
        {
            AiToolContextLabel.Text = $"Could not list models: {ex.Message}";
        }
    }

    private void OnAiToolInputChanged(object sender, TextChangedEventArgs args) => RefreshCommands();

    private void OnAiToolInputKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter &&
            !InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down))
        {
            args.Handled = Execute("AiToolSend");
        }
    }

    private string? LastAiReply() =>
        _aiToolMessages.LastOrDefault(m => !m.IsUser && m.Body.Length > 10 && m.Role == "Makaw AI")?.Body;

    private async Task SendAiToolPromptAsync()
    {
        if (_aiToolStreaming) return;
        var prompt = AiToolInput.Text.Trim();
        if (prompt.Length == 0) return;
        var entry = AiToolActiveEntry();
        if (entry is null)
        {
            AiToolContextLabel.Text = "No AI provider configured — open Providers… to add a free/local or API endpoint.";
            return;
        }
        // Persist picker model choice as the provider's model.
        if (!string.Equals(entry.Model, AiModelCombo.Text?.Trim(), StringComparison.Ordinal) && ActiveAiProvider() is { } live)
        {
            live.Model = entry.Model;
            SaveAiConfig();
            RefreshAiProviderCombo();
        }

        AiToolInput.Text = "";
        _aiToolMessages.Add(new AssistantMessage("You", prompt, DateTime.Now.ToString("HH:mm")));
        var reply = new AssistantMessage("Makaw AI", "Thinking…", DateTime.Now.ToString("HH:mm"));
        _aiToolMessages.Add(reply);
        AiToolList.ScrollIntoView(reply);

        _aiToolCts?.Dispose();
        _aiToolCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var token = _aiToolCts.Token;
        _aiToolStreaming = true;
        AiToolStopBtn.Visibility = Visibility.Visible;
        RefreshCommands();

        var messages = new List<AiChatMessage>
        {
            new("system", "You are Makaw AI, the built-in assistant inside the Makaw creative suite (Documents, Sheets, Slides, TeX, Jot, Echo music, Cinema, Compass browser, Anvil studio). Be concise, accurate, and practical. Use Markdown (headings, lists, tables, code fences) when it helps structure — your replies can be inserted into documents as formatted editable content."),
        };
        if (_activeDocTool == ActiveDocTool.DocsStudio && DocsEditorBox?.SelectedText is { Length: > 0 } sel)
        {
            messages.Add(new AiChatMessage("user", $"[Context: text selected in the open Docs Pro document]\n{sel}"));
        }
        foreach (var m in _aiToolMessages)
        {
            if (ReferenceEquals(m, reply)) break;
            if (m.Body.Length == 0 || m.Body == "Thinking…" || m.Body == "Analyzing page…") continue;
            messages.Add(new AiChatMessage(m.IsUser ? "user" : "assistant", m.Body));
        }

        var sb = new StringBuilder();
        try
        {
            await _aiChatService.StreamAsync(entry, messages, chunk =>
            {
                sb.Append(chunk);
                reply.Body = sb.ToString();
            }, token);
            if (sb.Length == 0) reply.Body = "Received an empty response from the provider. Check the model name in Providers…";
        }
        catch (OperationCanceledException)
        {
            if (sb.Length == 0) reply.Body = "Generation stopped.";
        }
        catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or TaskCanceledException)
        {
            reply.Body = sb.Length > 0
                ? sb.ToString()
                : $"Could not reach {entry.Name} ({ex.Message}). For free offline use, start Ollama (ollama serve) or LM Studio locally, or configure a free-tier Gemini/Groq/OpenRouter key in Providers….";
        }
        finally
        {
            _aiToolStreaming = false;
            AiToolStopBtn.Visibility = Visibility.Collapsed;
            RefreshCommands();
            AiToolList.ScrollIntoView(reply);
            UpdateAiContextLabel();
        }
    }

    private async Task ExportAiToolChatAsync()
    {
        if (_aiToolMessages.Count == 0 || _closing) return;
        try
        {
            var exportDir = Path.Combine(
                string.IsNullOrEmpty(_profilePath) ? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments) : _profilePath,
                "exports");
            Directory.CreateDirectory(exportDir);
            var stamp = DateTime.Now.ToString("yyyyMMdd-HHmmss");
            var outPath = Path.Combine(exportDir, $"makaw-ai-chat-{stamp}.md");
            var md = AiChatExporter.BuildMarkdown(_aiToolMessages.Select(m => (m.Role, m.Timestamp, m.Body)).ToArray());
            await File.WriteAllTextAsync(outPath, md, Encoding.UTF8);
            SetStatus($"Exported AI chat to {Path.GetFileName(outPath)}");
            ShowMakawToast($"Saved AI chat: {Path.GetFileName(outPath)}");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ReaderException)
        {
            ShowIssue(ex.Message);
        }
    }

    private void UpdateAiContextLabel()
    {
        if (AiToolContextLabel is null) return;
        AiToolContextLabel.Text = _activeDocTool switch
        {
            ActiveDocTool.DocsStudio => "Docs Pro document active — Insert adds formatted content at the cursor.",
            ActiveDocTool.SheetsStudio => _activeSpreadsheet is not null
                ? $"Sheets active at {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow} — Insert writes cells from the reply table/text."
                : "Sheets active — open a spreadsheet to insert into cells.",
            ActiveDocTool.SlidesStudio => "Slides active — Insert fills the current slide title/body.",
            ActiveDocTool.LatexStudio => "TeX active — Insert adds the reply to the LaTeX source at the cursor.",
            ActiveDocTool.Text => "Jot active — Insert adds the reply to the note at the cursor.",
            _ => ActiveAiProvider() is { } p ? $"General chat · {p.Name} · {p.Model}" : "General chat — configure a provider to begin.",
        };
    }

    // ---------- In-place insertion into Folio subtools ----------

    private void InsertAiReplyIntoDocs()
    {
        var reply = LastAiReply();
        if (reply is null) return;
        if (DocsProWebActive)
        {
            PostDocsProMessage(new { type = "execFormat", cmd = "insertHTML", value = MarkdownToHtmlLite(reply) });
            SetStatus("Inserted AI reply into Docs Pro document (formatted, editable)");
        }
        else
        {
            InsertIntoDocsEditor(reply.Trim() + "\n\n");
            SetStatus("Inserted AI reply into document source");
        }
        ShowMakawToast("Inserted into document — edit freely, then Save with Ctrl+S.");
    }

    private void InsertAiReplyIntoSheets()
    {
        var reply = LastAiReply();
        if (reply is null || _activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var grid = ParseAiTable(reply);
        if (grid.Count == 0) return;
        PushSheetUndo();
        var sheet = wb.Sheets[_activeSheetIndex];
        var startRow = Math.Max(1, _selectedSheetRow);
        var startCol = Math.Max(1, _selectedSheetCol);
        for (var r = 0; r < grid.Count; r++)
        {
            for (var c = 0; c < grid[r].Count; c++)
            {
                wb.SetCell(_activeSheetIndex, startRow + r, startCol + c, grid[r][c]);
            }
        }
        _sheetDirty = true;
        RenderInteractiveGrid(sheet);
        SyncFormulaBar();
        UpdateSheetStats(sheet);
        RefreshCommands();
        SetStatus($"Inserted AI table ({grid.Count} row(s)) at {SpreadsheetWorkbook.ColumnName(startCol)}{startRow}");
        ShowMakawToast("AI content written into sheet cells — edit formulas/values as needed.");
    }

    private void InsertAiReplyIntoSlides()
    {
        var reply = LastAiReply();
        if (reply is null || _activeDeck is not { Slides.Count: > 0 }) return;
        PushSlidesUndo();
        var lines = reply.Replace("\r\n", "\n").Split('\n').Select(l => l.Trim()).Where(l => l.Length > 0).ToArray();
        if (lines.Length == 0) return;
        if (string.IsNullOrWhiteSpace(SlideTitleInput.Text))
            SlideTitleInput.Text = lines[0].TrimStart('#', ' ').Length > 90 ? lines[0][..90] : lines[0].TrimStart('#', ' ');
        var bodyText = string.Join("\n", lines.Skip(1));
        if (bodyText.Length == 0) bodyText = reply.Trim();
        SlideBodyInput.Text = string.IsNullOrWhiteSpace(SlideBodyInput.Text)
            ? bodyText
            : SlideBodyInput.Text.TrimEnd() + "\n" + bodyText;
        // TextChanged handlers commit + render (established Slides path).
        SetStatus("Inserted AI reply into current slide");
        ShowMakawToast("AI content inserted into slide — edit title/body freely.");
    }

    private void InsertAiReplyIntoText()
    {
        var reply = LastAiReply();
        if (reply is null) return;
        if (_activeDocTool == ActiveDocTool.LatexStudio)
        {
            InsertIntoEquationTarget(EquationTarget.Latex, DocxWriter.CleanMarkdownText(reply) + "\n");
            SetStatus("Inserted AI reply into TeX source");
            return;
        }
        var box = TextDocEditor;
        var text = box.Text ?? "";
        var pos = Math.Clamp(box.SelectionStart, 0, text.Length);
        var len = Math.Clamp(box.SelectionLength, 0, text.Length - pos);
        box.Text = string.Concat(text.AsSpan(0, pos), reply.Trim(), text.AsSpan(pos + len));
        box.SelectionStart = pos + reply.Trim().Length;
        box.SelectionLength = 0;
        box.Focus(FocusState.Programmatic);
        SetStatus("Inserted AI reply into Jot note");
    }

    private static List<List<string>> ParseAiTable(string reply)
    {
        var lines = (reply ?? "").Replace("\r\n", "\n").Split('\n');
        var tableLines = lines.Select(l => l.Trim()).Where(l => l.StartsWith('|') && l.EndsWith('|') && l.Length > 2).ToList();
        var grid = new List<List<string>>();
        if (tableLines.Count > 0)
        {
            foreach (var l in tableLines)
            {
                if (Regex.IsMatch(l, @"^\|[\s:\-\|]+\|$")) continue;
                grid.Add(l.Trim('|').Split('|').Select(c => c.Trim().Trim('*', '`')).ToList());
            }
            return grid;
        }
        foreach (var l in lines)
        {
            var line = l.Trim();
            if (line.Length == 0) continue;
            if (line.Contains('\t')) grid.Add(line.Split('\t').Select(c => c.Trim()).ToList());
            else if (line.Count(ch => ch == ',') >= 1 && !line.StartsWith('-')) grid.Add(line.Split(',').Select(c => c.Trim()).ToList());
        }
        if (grid.Count == 0 && !string.IsNullOrWhiteSpace(reply))
            grid.Add([reply.Trim()]);
        return grid;
    }

    private static string MarkdownToHtmlLite(string markdown)
    {
        var sb = new StringBuilder();
        var lines = (markdown ?? "").Replace("\r\n", "\n").Split('\n');
        var inFence = false;
        var inList = false;
        void CloseList()
        {
            if (!inList) return;
            sb.AppendLine("</ul>");
            inList = false;
        }
        foreach (var raw in lines)
        {
            var line = raw.TrimEnd();
            var trimmed = line.Trim();
            if (trimmed.StartsWith("```", StringComparison.Ordinal))
            {
                if (inFence) { sb.AppendLine("</code></pre>"); inFence = false; }
                else { CloseList(); sb.AppendLine("<pre><code>"); inFence = true; }
                continue;
            }
            if (inFence) { sb.AppendLine(WebUtility.HtmlEncode(line)); continue; }
            if (trimmed.Length == 0) { CloseList(); continue; }
            if (trimmed.StartsWith("### ", StringComparison.Ordinal)) { CloseList(); sb.AppendLine($"<h3>{InlineMd(trimmed[4..])}</h3>"); continue; }
            if (trimmed.StartsWith("## ", StringComparison.Ordinal)) { CloseList(); sb.AppendLine($"<h2>{InlineMd(trimmed[3..])}</h2>"); continue; }
            if (trimmed.StartsWith("# ", StringComparison.Ordinal)) { CloseList(); sb.AppendLine($"<h1>{InlineMd(trimmed[2..])}</h1>"); continue; }
            if (trimmed.StartsWith("- ", StringComparison.Ordinal) || trimmed.StartsWith("* ", StringComparison.Ordinal))
            {
                if (!inList) { sb.AppendLine("<ul>"); inList = true; }
                sb.AppendLine($"<li>{InlineMd(trimmed[2..])}</li>");
                continue;
            }
            if (Regex.IsMatch(trimmed, @"^\d+\.\s+"))
            {
                CloseList();
                sb.AppendLine($"<p>{InlineMd(trimmed)}</p>");
                continue;
            }
            CloseList();
            sb.AppendLine($"<p>{InlineMd(trimmed)}</p>");
        }
        if (inFence) sb.AppendLine("</code></pre>");
        CloseList();
        return sb.ToString();
    }

    private static string InlineMd(string text)
    {
        var enc = WebUtility.HtmlEncode(text ?? "");
        enc = Regex.Replace(enc, @"\[([^\]]+)\]\((https?://[^)]+|mailto:[^)]+)\)", "<a href=\"$2\">$1</a>");
        enc = Regex.Replace(enc, @"\*\*([^*]+)\*\*", "<strong>$1</strong>");
        enc = Regex.Replace(enc, @"\*([^*]+)\*", "<em>$1</em>");
        enc = Regex.Replace(enc, @"`([^`]+)`", "<code>$1</code>");
        return enc;
    }

    // ---------- Providers dialog ----------

    private async Task ShowAiProvidersDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        var cfg = EnsureAiConfig();
        var editing = cfg.Providers.Select(p => new AiProviderEntry
        {
            Id = p.Id, Name = p.Name, Kind = p.Kind, BaseUrl = p.BaseUrl, ApiKey = p.ApiKey, Model = p.Model, Enabled = p.Enabled,
        }).ToList();
        var editingActiveId = cfg.ActiveId;

        var listCombo = new ComboBox { Header = "Provider / Agent endpoint", HorizontalAlignment = HorizontalAlignment.Stretch };
        AutomationProperties.SetAutomationId(listCombo, "AiProviderListCombo");
        var nameBox = new TextBox { Header = "Name" };
        AutomationProperties.SetAutomationId(nameBox, "AiProviderNameInput");
        var kindCombo = new ComboBox { Header = "Kind", HorizontalAlignment = HorizontalAlignment.Stretch };
        foreach (var k in AiProviderKinds.All)
            kindCombo.Items.Add(new ComboBoxItem { Content = k == AiProviderKinds.Gemini ? "Google Gemini (native audio + compat chat)" : k == AiProviderKinds.Ollama ? "Ollama (local, free)" : "OpenAI-compatible (OpenAI/Groq/OpenRouter/LM Studio/custom)", Tag = k });
        AutomationProperties.SetAutomationId(kindCombo, "AiProviderKindCombo");
        var urlBox = new TextBox { Header = "Base URL (e.g. https://api.groq.com/openai/v1 · http://localhost:11434)" };
        AutomationProperties.SetAutomationId(urlBox, "AiProviderUrlInput");
        var modelBox = new TextBox { Header = "Model" };
        AutomationProperties.SetAutomationId(modelBox, "AiProviderModelInput");
        var keyBox = new PasswordBox { Header = "API key (stored DPAPI-encrypted; leave empty for local)" };
        AutomationProperties.SetAutomationId(keyBox, "AiProviderKeyInput");
        var enabledBox = new CheckBox { Content = "Enabled" };
        var statusText = new TextBlock { FontSize = 11.5, TextWrapping = TextWrapping.Wrap, Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"] };
        AutomationProperties.SetAutomationId(statusText, "AiProvidersStatusText");

        AiProviderEntry? Selected() => (listCombo.SelectedItem is ComboBoxItem { Tag: string id })
            ? editing.FirstOrDefault(p => string.Equals(p.Id, id, StringComparison.Ordinal))
            : null;

        void LoadFields()
        {
            var sel = Selected();
            if (sel is null) return;
            nameBox.Text = sel.Name;
            urlBox.Text = sel.BaseUrl;
            modelBox.Text = sel.Model;
            keyBox.Password = sel.ApiKey;
            enabledBox.IsChecked = sel.Enabled;
            for (var i = 0; i < kindCombo.Items.Count; i++)
            {
                if (kindCombo.Items[i] is ComboBoxItem ci && string.Equals(ci.Tag?.ToString(), sel.Kind, StringComparison.Ordinal))
                {
                    kindCombo.SelectedIndex = i;
                    break;
                }
            }
            statusText.Text = string.Equals(sel.Id, editingActiveId, StringComparison.Ordinal) ? "Active provider." : "";
        }

        void RefreshList(string? selectId = null)
        {
            listCombo.Items.Clear();
            foreach (var p in editing)
            {
                listCombo.Items.Add(new ComboBoxItem
                {
                    Content = $"{p.Name} ({p.Kind})" + (string.Equals(p.Id, editingActiveId, StringComparison.Ordinal) ? " ★" : ""),
                    Tag = p.Id,
                    IsSelected = string.Equals(p.Id, selectId ?? editingActiveId, StringComparison.Ordinal),
                });
            }
            if (listCombo.SelectedIndex < 0 && listCombo.Items.Count > 0) listCombo.SelectedIndex = 0;
            LoadFields();
        }

        void CaptureFields()
        {
            var sel = Selected();
            if (sel is null) return;
            sel.Name = nameBox.Text.Trim();
            sel.Kind = (kindCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? AiProviderKinds.OpenAiCompatible;
            sel.BaseUrl = urlBox.Text.Trim();
            sel.Model = modelBox.Text.Trim();
            sel.ApiKey = keyBox.Password;
            sel.Enabled = enabledBox.IsChecked == true;
        }

        listCombo.SelectionChanged += (_, _) => LoadFields();

        var addBtn = new Button { Content = "Add provider" };
        AutomationProperties.SetAutomationId(addBtn, "AiProviderAddBtn");
        addBtn.Click += (_, _) =>
        {
            CaptureFields();
            var entry = new AiProviderEntry
            {
                Name = "New API provider",
                Kind = AiProviderKinds.OpenAiCompatible,
                BaseUrl = "https://api.groq.com/openai/v1",
                Model = "",
                Enabled = true,
            };
            editing.Add(entry);
            RefreshList(entry.Id);
        };
        var deleteBtn = new Button { Content = "Delete" };
        AutomationProperties.SetAutomationId(deleteBtn, "AiProviderDeleteBtn");
        deleteBtn.Click += (_, _) =>
        {
            var sel = Selected();
            if (sel is null || editing.Count <= 1) { statusText.Text = "Keep at least one provider."; return; }
            editing.Remove(sel);
            if (string.Equals(editingActiveId, sel.Id, StringComparison.Ordinal))
                editingActiveId = editing[0].Id;
            RefreshList(editingActiveId);
        };
        var activateBtn = new Button { Content = "Set active" };
        AutomationProperties.SetAutomationId(activateBtn, "AiProviderActivateBtn");
        activateBtn.Click += (_, _) =>
        {
            var sel = Selected();
            if (sel is null) return;
            CaptureFields();
            editingActiveId = sel.Id;
            RefreshList(sel.Id);
            statusText.Text = $"Active: {sel.Name}";
        };
        var testBtn = new Button { Content = "Test connection" };
        AutomationProperties.SetAutomationId(testBtn, "AiProviderTestBtn");
        testBtn.Click += async (_, _) =>
        {
            CaptureFields();
            var sel = Selected();
            if (sel is null) return;
            testBtn.IsEnabled = false;
            statusText.Text = $"Testing {sel.Name}…";
            try
            {
                var models = await new AiChatService().ListModelsAsync(sel, _lifetime.Token);
                statusText.Text = models.Count > 0
                    ? $"OK — {models.Count} model(s): {string.Join(", ", models.Take(5))}"
                    : "OK — endpoint reachable (no models listed).";
            }
            catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or TaskCanceledException)
            {
                statusText.Text = $"Failed: {ex.Message}";
            }
            finally { testBtn.IsEnabled = true; }
        };

        var btnRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        btnRow.Children.Add(addBtn);
        btnRow.Children.Add(deleteBtn);
        btnRow.Children.Add(activateBtn);
        btnRow.Children.Add(testBtn);

        var panel = new StackPanel { Spacing = 8, MinWidth = 460 };
        panel.Children.Add(listCombo);
        panel.Children.Add(nameBox);
        panel.Children.Add(kindCombo);
        panel.Children.Add(urlBox);
        panel.Children.Add(modelBox);
        panel.Children.Add(keyBox);
        panel.Children.Add(enabledBox);
        panel.Children.Add(btnRow);
        panel.Children.Add(statusText);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "AI Providers & Agents",
            Content = new ScrollViewer { MaxHeight = 560, Content = panel },
            PrimaryButtonText = "Save providers",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dialog, "AiProvidersDialog");

        RefreshList(editingActiveId);
        _modalDialogOpen = true;
        try
        {
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            CaptureFields();
            _aiConfig = new AiProviderConfig { Providers = editing, ActiveId = editingActiveId };
            SaveAiConfig();
            RefreshAiProviderCombo();
            UpdateAiContextLabel();
            ShowMakawToast("AI providers saved (API keys encrypted with DPAPI).");
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }
}
