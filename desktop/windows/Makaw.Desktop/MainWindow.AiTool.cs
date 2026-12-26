using System.Collections.ObjectModel;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.System;
using Windows.UI.Core;

namespace Makaw.Desktop;

internal sealed class AiChatSidebarItem
{
    public string Id { get; }
    public string Title { get; }
    public string MetaText { get; }
    public Visibility PinVisibility { get; }

    public AiChatSidebarItem(AiChatSession session)
    {
        Id = session.Id;
        Title = string.IsNullOrWhiteSpace(session.Title) ? "New Chat" : session.Title;
        var count = Math.Max(0, session.Messages.Count - (session.Messages.FirstOrDefault()?.Body == AiChatSessionStore.WelcomeText ? 1 : 0));
        MetaText = $"{count} msg{(count == 1 ? "" : "s")} · {session.UpdatedUtc.ToLocalTime():MMM d, HH:mm}";
        PinVisibility = session.Pinned ? Visibility.Visible : Visibility.Collapsed;
    }
}

/// <summary>
/// Makaw AI standalone Gemini-style chat studio: full-width workspace with
/// named persistent chats sidebar, multi-source attachments (files, links, repos, images),
/// auto-switching providers, rich WebView2 rendering, multi-format export, and
/// seamless insertion into Docs Pro, Sheets, Slides, TeX, and Jot.
/// </summary>
public sealed partial class MainWindow
{
    private readonly ObservableCollection<AssistantMessage> _aiToolMessages = [];
    private readonly ObservableCollection<AiChatSidebarItem> _aiChatItems = [];
    private readonly List<AiAttachmentRecord> _aiPendingAttachments = [];

    private AiChatWorkspaceState? _aiWorkspace;
    private AiProviderConfig? _aiConfig;
    private readonly AiChatService _aiChatService = new();
    private CancellationTokenSource? _aiToolCts;
    private bool _aiToolStreaming;
    private string? _aiLastSwitchNotice;
    private bool _aiSidebarVisible = true;
    private bool _aiUpdatingChatList;
    private bool _aiModeUpdating;
    private AiAssistantMode _aiMode = AiAssistantMode.Auto;

    private AiProviderConfig EnsureAiConfig()
    {
        if (_aiConfig is not null) return _aiConfig;
        var legacyPath = Path.Combine(_browserDataPath, "browser-assistant.json");
        _aiConfig = AiProviderConfigStore.Load(_profilePath, legacyPath);
        return _aiConfig;
    }

    private AiChatWorkspaceState EnsureAiWorkspace()
    {
        if (_aiWorkspace is not null) return _aiWorkspace;
        _aiWorkspace = AiChatSessionStore.Load(_profilePath);
        return _aiWorkspace;
    }

    private AiChatSession? ActiveAiChatSession()
    {
        var ws = EnsureAiWorkspace();
        var active = ws.Sessions.FirstOrDefault(s => string.Equals(s.Id, ws.ActiveSessionId, StringComparison.Ordinal));
        if (active is null && ws.Sessions.Count > 0)
        {
            active = ws.Sessions[0];
            ws.ActiveSessionId = active.Id;
        }
        return active;
    }

    private AiProviderEntry? ActiveAiProvider() => EnsureAiConfig().Active;

    private void SaveAiConfig()
    {
        if (_aiConfig is null) return;
        try { AiProviderConfigStore.Save(_profilePath, _aiConfig); } catch { }
        SyncAssistantBoxesToActiveProvider();
    }

    private void SaveAiWorkspace()
    {
        if (_aiWorkspace is null) return;
        try { AiChatSessionStore.Save(_profilePath, _aiWorkspace); } catch { }
    }

    /// <summary>Keeps the Compass assistant's legacy endpoint boxes aligned with the active provider.</summary>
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
        AiChatsList.ItemsSource = _aiChatItems;
        LoadActiveAiSessionIntoUi(refreshCommands: false);
        RefreshAiProviderCombo();
        RefreshAiRelevanceUi();

        Add("AiToolOpen", ToggleAiToolPanel,
            () => _unified && _initialized && !_closing && !_modalDialogOpen, VirtualKey.A, VirtualKeyModifiers.Control | VirtualKeyModifiers.Menu);
        Add("AiToolClose", () => AiToolPanel.Visibility = Visibility.Collapsed,
            () => _unified && AiToolPanel.Visibility == Visibility.Visible);
        Add("AiToolSend", () => _ = SendAiToolPromptAsync(),
            () => _unified && !_aiToolStreaming && (!string.IsNullOrWhiteSpace(AiToolInput.Text) || _aiPendingAttachments.Count > 0));
        Add("AiToolStop", () => _aiToolCts?.Cancel(),
            () => _unified && _aiToolStreaming);
        Add("AiToolClear", ClearActiveAiChat,
            () => _unified && !_aiToolStreaming && _aiToolMessages.Count > 0);
        Add("AiToolProviders", () => _ = ShowAiProvidersDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen);
        Add("AiToolAutoSwitch", ToggleAiAutoSwitch,
            () => _unified && !_closing);
        Add("AiToolRefreshModels", () => _ = RefreshAiModelsAsync(),
            () => _unified && !_aiToolStreaming && ActiveAiProvider() is not null);

        Add("AiToolNewChat", CreateNewAiChat, () => _unified && !_aiToolStreaming);
        Add("AiToolRenameChat", () => _ = RenameActiveAiChatDialogAsync(), () => _unified && !_closing && !_modalDialogOpen && ActiveAiChatSession() is not null);
        Add("AiToolPinChat", TogglePinActiveAiChat, () => _unified && ActiveAiChatSession() is not null);
        Add("AiToolDeleteChat", DeleteActiveAiChat, () => _unified && !_aiToolStreaming && ActiveAiChatSession() is not null);
        Add("AiToolToggleSidebar", ToggleAiChatsSidebar, () => _unified);

        Add("AiToolAttachFile", () => _ = AttachAiFileFromPickerAsync(), () => _unified && !_closing && !_modalDialogOpen);
        Add("AiToolAttachLink", () => _ = AttachAiLinkDialogAsync(), () => _unified && !_closing && !_modalDialogOpen);
        Add("AiToolAttachRepo", () => _ = AttachAiRepoFromPickerAsync(), () => _unified && !_closing && !_modalDialogOpen);
        Add("AiToolAttachImage", () => _ = AttachAiImageFromPickerAsync(), () => _unified && !_closing && !_modalDialogOpen);
        Add("AiToolClearAttachments", ClearPendingAiAttachments, () => _unified && _aiPendingAttachments.Count > 0);

        Add("AiToolExportMd", () => _ = ExportAiToolChatAsync(), () => _unified && _aiToolMessages.Count > 0);
        Add("AiToolExportDocx", () => _ = ExportAiContentAsAsync("docx"), () => _unified && LastAiReply() is not null);
        Add("AiToolExportPdf", () => _ = ExportAiContentAsAsync("pdf"), () => _unified && LastAiReply() is not null);
        Add("AiToolExportHtml", () => _ = ExportAiContentAsAsync("html"), () => _unified && LastAiReply() is not null);
        Add("AiToolExportXlsx", () => _ = ExportAiContentAsAsync("xlsx"), () => _unified && LastAiReply() is not null);
        Add("AiToolExportPptx", () => _ = ExportAiContentAsAsync("pptx"), () => _unified && LastAiReply() is not null);
        Add("AiToolExportTex", () => _ = ExportAiContentAsAsync("tex"), () => _unified && LastAiReply() is not null);
        Add("AiToolExportSvg", () => _ = ExportAiContentAsAsync("svg"), () => _unified && LastAiReply() is not null);
        Add("AiToolExportCode", () => _ = ExportAiContentAsAsync("code"), () => _unified && LastAiReply() is not null);

        Add("AiToolOpenInDocs", () => OpenAiReplyInDocsPro(), () => _unified && !_aiToolStreaming && LastAiReply() is not null);
        Add("AiToolOpenInSheets", () => OpenAiReplyInSheets(), () => _unified && !_aiToolStreaming && LastAiReply() is not null);
        Add("AiToolOpenInSlides", () => OpenAiReplyInSlides(), () => _unified && !_aiToolStreaming && LastAiReply() is not null);
        Add("AiToolOpenInLatex", () => OpenAiReplyInLatex(), () => _unified && !_aiToolStreaming && LastAiReply() is not null);
        Add("AiToolOpenInAnvil", () => _ = OpenAiReplyInAnvilAsync(LastAiReply() ?? ""), () => _unified && !_aiToolStreaming && LastAiReply() is not null);
        Add("AiToolExportBundle", () => _ = ExportAiBundleAsync(), () => _unified && !_aiToolStreaming && LastAiReply() is not null);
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
            AiNewChatBtn, AiRenameChatBtn, AiPinChatBtn, AiDeleteChatBtn, AiSidebarToggleBtn,
            AiToolCloseBtn, AiAutoSwitchBtn, AiProvidersBtn, AiModelsRefreshBtn, AiToolClearBtn,
            AiToolSendBtn, AiToolStopBtn, AiAttachFileBtn, AiAttachLinkBtn, AiAttachRepoBtn, AiAttachImageBtn, AiClearAttachmentsBtn,
            AiOpenInDocsBtn, AiOpenInSheetsBtn, AiOpenInSlidesBtn, AiOpenInLatexBtn, AiOpenInAnvilBtn, AiInsertDocsBtn, AiInsertSheetsBtn, AiInsertSlidesBtn, AiInsertTextBtn,
        ];
    }

    private void ToggleAiToolPanel()
    {
        var show = AiToolPanel.Visibility != Visibility.Visible;
        AiToolPanel.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
        if (show)
        {
            RefreshAiProviderCombo();
            RefreshAiChatSidebar();
            UpdateAiContextLabel();
            EnsureAiToolWeb();
            SyncAiToolWebTheme();
            SyncAiToolWebThread();
            RefreshAiRelevanceUi();
            AiToolInput.Focus(FocusState.Programmatic);
        }
        RefreshCommands();
    }

    // ---------- Named Chats Management ----------

    private void LoadActiveAiSessionIntoUi(bool refreshCommands = true)
    {
        var session = ActiveAiChatSession();
        _aiToolMessages.Clear();
        if (session is not null)
        {
            foreach (var m in session.Messages)
            {
                _aiToolMessages.Add(new AssistantMessage(m.Role, m.Body, m.Timestamp));
            }
            if (AiActiveChatTitle is not null) AiActiveChatTitle.Text = session.Title;
        }
        RefreshAiChatSidebar();
        SyncAiToolWebThread();
        RefreshAiRelevanceUi();
        if (refreshCommands) RefreshCommands();
    }

    private void RefreshAiChatSidebar()
    {
        if (AiChatsList is null) return;
        var ws = EnsureAiWorkspace();
        var q = AiChatSearchBox?.Text?.Trim() ?? "";
        var ordered = ws.Sessions
            .OrderByDescending(s => s.Pinned)
            .ThenByDescending(s => s.UpdatedUtc)
            .Where(s => q.Length == 0 ||
                        s.Title.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                        s.Messages.Any(m => m.Body.Contains(q, StringComparison.OrdinalIgnoreCase)))
            .ToList();

        _aiUpdatingChatList = true;
        try
        {
            _aiChatItems.Clear();
            foreach (var s in ordered) _aiChatItems.Add(new AiChatSidebarItem(s));
            var sel = _aiChatItems.FirstOrDefault(i => string.Equals(i.Id, ws.ActiveSessionId, StringComparison.Ordinal));
            AiChatsList.SelectedItem = sel;
        }
        finally
        {
            _aiUpdatingChatList = false;
        }
    }

    private void OnAiChatSearchChanged(object sender, TextChangedEventArgs e) => RefreshAiChatSidebar();

    private void OnAiChatSelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_aiUpdatingChatList || _aiToolStreaming) return;
        if (AiChatsList.SelectedItem is not AiChatSidebarItem item) return;
        var ws = EnsureAiWorkspace();
        if (string.Equals(ws.ActiveSessionId, item.Id, StringComparison.Ordinal)) return;
        ws.ActiveSessionId = item.Id;
        SaveAiWorkspace();
        LoadActiveAiSessionIntoUi();
        UpdateAiContextLabel();
    }

    private void CreateNewAiChat()
    {
        var ws = EnsureAiWorkspace();
        var fresh = AiChatSessionStore.CreateDefaultSession();
        ws.Sessions.Insert(0, fresh);
        ws.ActiveSessionId = fresh.Id;
        SaveAiWorkspace();
        LoadActiveAiSessionIntoUi();
        UpdateAiContextLabel();
        AiToolInput.Focus(FocusState.Programmatic);
    }

    private void TogglePinActiveAiChat()
    {
        var session = ActiveAiChatSession();
        if (session is null) return;
        session.Pinned = !session.Pinned;
        SaveAiWorkspace();
        RefreshAiChatSidebar();
        ShowMakawToast(session.Pinned ? $"Pinned “{session.Title}”" : $"Unpinned “{session.Title}”");
    }

    private void DeleteActiveAiChat()
    {
        var ws = EnsureAiWorkspace();
        var session = ActiveAiChatSession();
        if (session is null) return;
        ws.Sessions.Remove(session);
        if (ws.Sessions.Count == 0)
        {
            ws.Sessions.Add(AiChatSessionStore.CreateDefaultSession());
        }
        ws.ActiveSessionId = ws.Sessions.OrderByDescending(s => s.Pinned).ThenByDescending(s => s.UpdatedUtc).First().Id;
        SaveAiWorkspace();
        LoadActiveAiSessionIntoUi();
        UpdateAiContextLabel();
    }

    private void ClearActiveAiChat()
    {
        var session = ActiveAiChatSession();
        if (session is not null)
        {
            session.Messages.Clear();
            session.Messages.Add(new AiStoredMessage("Makaw AI", AiChatSessionStore.WelcomeText, DateTime.Now.ToString("HH:mm")));
            session.UpdatedUtc = DateTime.UtcNow;
            SaveAiWorkspace();
        }
        LoadActiveAiSessionIntoUi();
    }

    private void ToggleAiChatsSidebar()
    {
        _aiSidebarVisible = !_aiSidebarVisible;
        AiChatsSidebarCol.Width = _aiSidebarVisible ? new GridLength(252) : new GridLength(0);
        AiChatsSidebar.Visibility = _aiSidebarVisible ? Visibility.Visible : Visibility.Collapsed;
    }

    private async Task<ContentDialogResult> ShowAiDialogWithRetryAsync(ContentDialog dialog)
    {
        try { return await dialog.ShowAsync(); }
        catch (COMException) when (!_closing)
        {
            await Task.Delay(250);
            if (_closing || Root.XamlRoot is null) return ContentDialogResult.None;
            return await dialog.ShowAsync();
        }
    }

    private async Task RenameActiveAiChatDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        var session = ActiveAiChatSession();
        if (session is null) return;

        var titleBox = new TextBox
        {
            Header = "Chat Name",
            Text = session.Title,
            MinWidth = 380,
        };
        AutomationProperties.SetAutomationId(titleBox, "AiRenameChatInput");

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Rename Chat",
            Content = titleBox,
            PrimaryButtonText = "Save",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "AiRenameChatDialog");

        _modalDialogOpen = true;
        try
        {
            if (await ShowAiDialogWithRetryAsync(dlg) != ContentDialogResult.Primary) return;
            var next = (titleBox.Text ?? "").Trim();
            if (next.Length == 0) return;
            session.Title = next;
            session.UpdatedUtc = DateTime.UtcNow;
            if (AiActiveChatTitle is not null) AiActiveChatTitle.Text = next;
            SaveAiWorkspace();
            RefreshAiChatSidebar();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    // ---------- Multi-Source Attachments (File, Link, Repo, Image, Drag/Drop) ----------

    private void AddPendingAttachment(AiAttachmentRecord record)
    {
        if (_aiPendingAttachments.Count >= 6)
        {
            ShowMakawToast("Maximum 6 attachments per message reached.");
            return;
        }
        if (_aiPendingAttachments.Any(a => string.Equals(a.Source, record.Source, StringComparison.OrdinalIgnoreCase)))
            return;
        _aiPendingAttachments.Add(record);
        RebuildPendingAttachmentChips();
        RefreshAiRelevanceUi();
        RefreshCommands();
    }

    private void ClearPendingAiAttachments()
    {
        _aiPendingAttachments.Clear();
        RebuildPendingAttachmentChips();
        RefreshAiRelevanceUi();
        RefreshCommands();
    }

    private void RebuildPendingAttachmentChips()
    {
        if (AiAttachmentsChips is null || AiAttachmentsPanel is null) return;
        AiAttachmentsChips.Children.Clear();
        AiAttachmentsPanel.Visibility = _aiPendingAttachments.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

        foreach (var att in _aiPendingAttachments.ToArray())
        {
            var removeBtn = new Button
            {
                Content = "×",
                Padding = new Thickness(5, 1, 5, 1),
                FontSize = 11,
                MinHeight = 20,
            };
            removeBtn.Click += (_, _) =>
            {
                _aiPendingAttachments.RemoveAll(a => a.Id == att.Id);
                RebuildPendingAttachmentChips();
                RefreshCommands();
            };

            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            row.Children.Add(new TextBlock
            {
                Text = $"[{att.Kind.ToUpperInvariant()}] {att.Label}",
                FontSize = 11.5,
                VerticalAlignment = VerticalAlignment.Center,
            });
            row.Children.Add(removeBtn);

            AiAttachmentsChips.Children.Add(new Border
            {
                Padding = new Thickness(8, 3, 6, 3),
                CornerRadius = new CornerRadius(6),
                BorderThickness = new Thickness(1),
                BorderBrush = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"],
                Child = row,
            });
        }
    }

    private async Task AttachAiFileFromPickerAsync()
    {
        if (_closing) return;
        try
        {
            var path = await DocumentPicker.PickAnyFileAsync(AppWindow.Id, _lifetime.Token);
            if (string.IsNullOrWhiteSpace(path)) return;
            AiToolContextLabel.Text = $"Reading {Path.GetFileName(path)}…";
            var rec = await AiContextIngestionService.LoadFileAsync(path, _lifetime.Token);
            AddPendingAttachment(rec);
            AiToolContextLabel.Text = $"Attached {rec.Label}.";
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ReaderException or InvalidOperationException)
        {
            AiToolContextLabel.Text = $"Attachment error: {ex.Message}";
        }
    }

    private async Task AttachAiImageFromPickerAsync()
    {
        if (_closing) return;
        try
        {
            var path = await DocumentPicker.PickImageAsync(AppWindow.Id, _lifetime.Token);
            if (string.IsNullOrWhiteSpace(path)) return;
            AiToolContextLabel.Text = $"Loading image {Path.GetFileName(path)}…";
            var rec = await AiContextIngestionService.LoadFileAsync(path, _lifetime.Token);
            AddPendingAttachment(rec);
            AiToolContextLabel.Text = $"Attached image {rec.Label}.";
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ReaderException or InvalidOperationException)
        {
            AiToolContextLabel.Text = $"Image error: {ex.Message}";
        }
    }

    private async Task AttachAiRepoFromPickerAsync()
    {
        if (_closing) return;
        try
        {
            var folder = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token);
            if (string.IsNullOrWhiteSpace(folder)) return;
            AiToolContextLabel.Text = $"Indexing repo {Path.GetFileName(folder)}…";
            var rec = await AiContextIngestionService.LoadRepoFolderAsync(folder, _lifetime.Token);
            AddPendingAttachment(rec);
            AiToolContextLabel.Text = $"Indexed repository {rec.Label}.";
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
        {
            AiToolContextLabel.Text = $"Repo error: {ex.Message}";
        }
    }

    private async Task AttachAiLinkDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        var urlBox = new TextBox
        {
            Header = "Web Page or GitHub Repo URL",
            PlaceholderText = "https://github.com/owner/repo or https://example.com/docs",
            MinWidth = 440,
        };
        AutomationProperties.SetAutomationId(urlBox, "AiAttachLinkInput");

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Attach Web Link / GitHub URL",
            Content = urlBox,
            PrimaryButtonText = "Fetch & Attach",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "AiAttachLinkDialog");

        string? url = null;
        _modalDialogOpen = true;
        try
        {
            if (await ShowAiDialogWithRetryAsync(dlg) != ContentDialogResult.Primary) return;
            url = urlBox.Text?.Trim();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { return; }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }

        if (string.IsNullOrWhiteSpace(url)) return;
        try
        {
            AiToolContextLabel.Text = $"Fetching {url}…";
            var rec = await AiContextIngestionService.LoadLinkAsync(url, _lifetime.Token);
            AddPendingAttachment(rec);
            AiToolContextLabel.Text = $"Attached link: {rec.Label}.";
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or InvalidOperationException)
        {
            AiToolContextLabel.Text = $"Link fetch failed: {ex.Message}";
            ShowMakawToast($"Could not fetch link: {ex.Message}");
        }
    }

    private void OnAiToolDragOver(object sender, DragEventArgs e)
    {
        e.AcceptedOperation = e.DataView.Contains(StandardDataFormats.StorageItems)
            ? DataPackageOperation.Copy
            : DataPackageOperation.None;
    }

    private async void OnAiToolDrop(object sender, DragEventArgs e)
    {
        if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        try
        {
            var items = await e.DataView.GetStorageItemsAsync();
            foreach (var item in items.Take(4))
            {
                if (item is StorageFolder folder)
                {
                    AddPendingAttachment(await AiContextIngestionService.LoadRepoFolderAsync(folder.Path, _lifetime.Token));
                }
                else if (item is StorageFile file)
                {
                    AddPendingAttachment(await AiContextIngestionService.LoadFileAsync(file.Path, _lifetime.Token));
                }
            }
            AiToolContextLabel.Text = $"Attached {_aiPendingAttachments.Count} item(s).";
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ReaderException or InvalidOperationException)
        {
            AiToolContextLabel.Text = $"Drop failed: {ex.Message}";
        }
    }

    // ---------- Providers & Model Selection ----------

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
        if (AiAutoSwitchBtn is not null)
            AiAutoSwitchBtn.IsChecked = cfg.AutoSwitch;
    }

    private void ToggleAiAutoSwitch()
    {
        var cfg = EnsureAiConfig();
        cfg.AutoSwitch = !cfg.AutoSwitch;
        if (AiAutoSwitchBtn is not null) AiAutoSwitchBtn.IsChecked = cfg.AutoSwitch;
        SaveAiConfig();
        _aiLastSwitchNotice = null;
        UpdateAiContextLabel();
        ShowMakawToast(cfg.AutoSwitch
            ? "Auto-switch enabled: will fail over across configured free models."
            : "Auto-switch disabled: using only the selected model.");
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
        _aiLastSwitchNotice = null;
        SyncAiModelSelection(entry.Model);
        SaveAiConfig();
        UpdateAiContextLabel();
    }

    private AiProviderEntry? AiToolActiveEntry()
    {
        var active = ActiveAiProvider();
        if (active is null) return null;
        var model = AiModelCombo.Text?.Trim();
        if (string.IsNullOrWhiteSpace(model) || string.Equals(model, active.Model, StringComparison.Ordinal))
            return active;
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
        _aiToolMessages.Any(m => m.IsUser)
            ? _aiToolMessages.LastOrDefault(m => !m.IsUser && m.Body.Length > 10 && m.Role == "Makaw AI")?.Body
            : null;

    private string ActiveAiWorkspaceHint()
    {
        if (_panel == ShellPanel.Gallery) return "iris";
        if (_panel == ShellPanel.Studio) return "anvil";
        if (_panel == ShellPanel.Reader && !_showingDocsLibrary)
        {
            return _activeDocTool switch
            {
                ActiveDocTool.DocsStudio => "docs",
                ActiveDocTool.SheetsStudio => "sheets",
                ActiveDocTool.SlidesStudio => "slides",
                ActiveDocTool.LatexStudio => "latex",
                ActiveDocTool.Text => "jot",
                _ => "general",
            };
        }
        return "general";
    }

    private void OnAiModeChanged(object sender, SelectionChangedEventArgs args)
    {
        if (!_initialized || _aiModeUpdating || AiModeCombo is null) return;
        if (AiModeCombo.SelectedItem is ComboBoxItem { Tag: string tag } &&
            Enum.TryParse<AiAssistantMode>(tag, ignoreCase: true, out var parsed))
        {
            _aiMode = parsed;
            RefreshAiRelevanceUi();
            UpdateAiContextLabel();
        }
    }

    private void SelectAiMode(AiAssistantMode mode)
    {
        _aiMode = mode;
        if (AiModeCombo is null) return;
        _aiModeUpdating = true;
        try
        {
            var tagName = mode.ToString();
            for (var i = 0; i < AiModeCombo.Items.Count; i++)
            {
                if (AiModeCombo.Items[i] is ComboBoxItem ci &&
                    string.Equals(ci.Tag?.ToString(), tagName, StringComparison.OrdinalIgnoreCase))
                {
                    AiModeCombo.SelectedIndex = i;
                    break;
                }
            }
        }
        finally { _aiModeUpdating = false; }
        RefreshAiRelevanceUi();
        UpdateAiContextLabel();
    }

    private void RefreshAiRelevanceUi()
    {
        if (!_unified || AiDetectedKindText is null || AiSmartToolsChips is null) return;
        var lastReply = LastAiReply();
        var hasReply = !string.IsNullOrWhiteSpace(lastReply);
        var analysis = AiContentRelevanceService.Analyze(lastReply, _aiPendingAttachments, ActiveAiWorkspaceHint(), _aiMode);

        AiDetectedKindText.Text = analysis.BadgeText;
        if (AiSmartToolsLabel is not null)
        {
            AiSmartToolsLabel.Text = analysis.PrimaryKind == AiContentKind.Empty ? "Quick Start" : "Smart Tools";
        }

        var primaryStyle = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"];
        var secondaryStyle = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawSecondaryButtonStyle"];

        void ConfigureOpenBtn(Button? btn, AiWorkspaceTarget target)
        {
            if (btn is null) return;
            if (!hasReply || !analysis.RelevantTargets.Contains(target))
            {
                btn.Visibility = Visibility.Collapsed;
                return;
            }
            var isPrimary = analysis.RelevantTargets.Count > 0 && analysis.RelevantTargets[0] == target;
            btn.Style = isPrimary ? primaryStyle : secondaryStyle;
            btn.Padding = new Thickness(8, 4, 8, 4);
            btn.Height = 28;
            btn.FontSize = 11.5;
            btn.Visibility = Visibility.Visible;
        }

        ConfigureOpenBtn(AiOpenInDocsBtn, AiWorkspaceTarget.Docs);
        ConfigureOpenBtn(AiOpenInSheetsBtn, AiWorkspaceTarget.Sheets);
        ConfigureOpenBtn(AiOpenInSlidesBtn, AiWorkspaceTarget.Slides);
        ConfigureOpenBtn(AiOpenInLatexBtn, AiWorkspaceTarget.Latex);
        ConfigureOpenBtn(AiOpenInAnvilBtn, AiWorkspaceTarget.Anvil);

        var activeCanvas = _panel == ShellPanel.Reader && !_showingDocsLibrary ? _activeDocTool : ActiveDocTool.None;
        if (AiInsertDocsBtn is not null)
            AiInsertDocsBtn.Visibility = hasReply && activeCanvas == ActiveDocTool.DocsStudio ? Visibility.Visible : Visibility.Collapsed;
        if (AiInsertSheetsBtn is not null)
            AiInsertSheetsBtn.Visibility = hasReply && activeCanvas == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null ? Visibility.Visible : Visibility.Collapsed;
        if (AiInsertSlidesBtn is not null)
            AiInsertSlidesBtn.Visibility = hasReply && activeCanvas == ActiveDocTool.SlidesStudio && _activeDeck is not null ? Visibility.Visible : Visibility.Collapsed;
        if (AiInsertTextBtn is not null)
            AiInsertTextBtn.Visibility = hasReply && activeCanvas is ActiveDocTool.Text or ActiveDocTool.LatexStudio ? Visibility.Visible : Visibility.Collapsed;

        var canHandoff = hasReply && !_aiToolStreaming;
        if (AiSendToMenuBtn is not null) AiSendToMenuBtn.IsEnabled = canHandoff;
        if (AiSendOpenDocsItem is not null) AiSendOpenDocsItem.IsEnabled = canHandoff;
        if (AiSendOpenSheetsItem is not null) AiSendOpenSheetsItem.IsEnabled = canHandoff;
        if (AiSendOpenSlidesItem is not null) AiSendOpenSlidesItem.IsEnabled = canHandoff;
        if (AiSendOpenLatexItem is not null) AiSendOpenLatexItem.IsEnabled = canHandoff;
        if (AiSendOpenAnvilItem is not null) AiSendOpenAnvilItem.IsEnabled = canHandoff;
        if (AiSendInsertDocsItem is not null) AiSendInsertDocsItem.IsEnabled = canHandoff && activeCanvas == ActiveDocTool.DocsStudio;
        if (AiSendInsertSheetsItem is not null) AiSendInsertSheetsItem.IsEnabled = canHandoff && activeCanvas == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null;
        if (AiSendInsertSlidesItem is not null) AiSendInsertSlidesItem.IsEnabled = canHandoff && activeCanvas == ActiveDocTool.SlidesStudio && _activeDeck is not null;
        if (AiSendInsertTextItem is not null) AiSendInsertTextItem.IsEnabled = canHandoff && activeCanvas is ActiveDocTool.Text or ActiveDocTool.LatexStudio;
        if (AiToolExportMenuBtn is not null) AiToolExportMenuBtn.IsEnabled = _aiToolMessages.Count > 0;

        AiSmartToolsChips.Children.Clear();
        foreach (var tool in analysis.SmartTools)
        {
            var btn = new Button
            {
                Content = tool.Label,
                Style = secondaryStyle,
                Padding = new Thickness(9, 3, 9, 3),
                Height = 26,
                FontSize = 11.5,
            };
            ToolTipService.SetToolTip(btn, tool.Tooltip);
            AutomationProperties.SetName(btn, tool.Label);
            AutomationProperties.SetAutomationId(btn, $"AiSmartTool_{tool.Id}");
            var captured = tool;
            btn.Click += (_, _) => ApplySmartToolAction(captured);
            AiSmartToolsChips.Children.Add(btn);
        }
        if (AiSmartToolsBar is not null)
            AiSmartToolsBar.Visibility = analysis.SmartTools.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void ApplySmartToolAction(AiSmartToolAction action)
    {
        if (_closing || _aiToolStreaming) return;
        if (action.SwitchMode is { } mode)
            SelectAiMode(mode);
        AiToolInput.Text = action.Prompt;
        AiToolInput.Select(AiToolInput.Text.Length, 0);
        AiToolInput.Focus(FocusState.Programmatic);
        RefreshCommands();
        if (action.ImmediateSend)
            _ = SendAiToolPromptAsync();
    }

    private async Task SendAiToolPromptAsync()
    {
        if (_aiToolStreaming) return;
        var rawPrompt = AiToolInput.Text.Trim();
        if (rawPrompt.Length == 0 && _aiPendingAttachments.Count == 0) return;

        var entry = AiToolActiveEntry();
        if (entry is null)
        {
            AiToolContextLabel.Text = "No AI provider configured — open Providers… to add a free/local or API endpoint.";
            return;
        }
        if (!string.Equals(entry.Model, AiModelCombo.Text?.Trim(), StringComparison.Ordinal) && ActiveAiProvider() is { } live)
        {
            live.Model = entry.Model;
            SaveAiConfig();
            RefreshAiProviderCombo();
        }

        // Auto-ingest any inline local file paths pasted into the prompt (read-only).
        var sendAttachments = _aiPendingAttachments.ToList();
        ClearPendingAiAttachments();
        var cleanDisplayPrompt = rawPrompt;

        if (DocumentAiSourceLoader.ContainsCandidateFilePath(rawPrompt))
        {
            var dummyImgs = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            var resolved = await DocumentAiSourceLoader.ResolvePromptWithFilesAsync(rawPrompt, dummyImgs, _lifetime.Token);
            if (resolved.LoadedFileNames.Count > 0)
            {
                sendAttachments.Add(new AiAttachmentRecord(
                    Guid.NewGuid().ToString("N")[..8],
                    "file",
                    string.Join(", ", resolved.LoadedFileNames),
                    rawPrompt,
                    resolved.EnrichedPrompt));
            }
        }

        if (cleanDisplayPrompt.Length == 0)
            cleanDisplayPrompt = "Analyze and respond thoughtfully based on the attached content.";

        AiToolInput.Text = "";
        var stamp = DateTime.Now.ToString("HH:mm");
        var session = ActiveAiChatSession();
        if (session is not null)
        {
            if (session.Messages.Count == 1 && session.Messages[0].Body == AiChatSessionStore.WelcomeText)
            {
                session.Messages.Clear();
                _aiToolMessages.Clear();
            }
            if (string.Equals(session.Title, "New Chat", StringComparison.OrdinalIgnoreCase))
            {
                var suggested = AiChatSessionStore.SuggestTitle(cleanDisplayPrompt);
                session.Title = suggested;
                if (AiActiveChatTitle is not null) AiActiveChatTitle.Text = suggested;
            }
            session.Messages.Add(new AiStoredMessage("You", cleanDisplayPrompt, stamp, sendAttachments.Count > 0 ? sendAttachments : null));
            session.UpdatedUtc = DateTime.UtcNow;
            SaveAiWorkspace();
            RefreshAiChatSidebar();
        }

        _aiToolMessages.Add(new AssistantMessage("You", cleanDisplayPrompt, stamp));
        var reply = new AssistantMessage("Makaw AI", "Thinking…", DateTime.Now.ToString("HH:mm"));
        _aiToolMessages.Add(reply);
        if (session is not null)
            session.Messages.Add(new AiStoredMessage("Makaw AI", "Thinking…", reply.Timestamp));

        var replyMsgIndex = _aiToolMessages.Count - 1;
        AiToolList.ScrollIntoView(reply);
        SyncAiToolWebThread();

        _aiToolCts?.Dispose();
        _aiToolCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var token = _aiToolCts.Token;
        _aiToolStreaming = true;
        AiToolStopBtn.Visibility = Visibility.Visible;
        RefreshCommands();

        var modeInstruction = AiContentRelevanceService.BuildModeInstruction(_aiMode);
        var baseSystemPrompt = _activeDocTool == ActiveDocTool.DocsStudio && _panel == ShellPanel.Reader
            ? DocumentAiTransformService.BuildDocsProSystemPrompt(DocumentAiAction.WriteFullDocument, "Standard")
            : "You are Makaw AI, a full-featured creative and engineering assistant inside Makaw Desktop (Documents, Sheets, Slides, LaTeX/TeX, Jot, Echo, Cinema, Compass browser, Anvil IDE). " +
              "Format responses richly for full-width desktop display: use clean Markdown headings (# / ##), GFM Markdown tables (| Col | Col |) for structured or tabular/spreadsheet data (including live Excel `=SUM(...)` / `=IF(...)` formulas when building spreadsheet models), multi-slide `---` sections when asked for presentations, LaTeX math ($...$ and $$...$$) or full `.tex` sources, syntax-highlighted fenced code blocks (```python, ```csharp, ```html, ```latex, etc.), and clean self-contained ```svg vector diagrams (<svg viewBox=\"0 0 460 320\" xmlns=\"http://www.w3.org/2000/svg\">) when visuals help. Users can export or open your output directly in Docs Pro, Sheets, Slides, LaTeX, Anvil, DOCX, PDF, HTML, XLSX, PPTX, TeX, SVG, Markdown, and code files.";
        var systemPrompt = string.IsNullOrEmpty(modeInstruction) ? baseSystemPrompt : baseSystemPrompt + modeInstruction;

        var messages = new List<AiChatMessage> { new("system", systemPrompt) };
        if (_panel == ShellPanel.Reader)
        {
            if (_activeDocTool == ActiveDocTool.DocsStudio)
            {
                var sel = GetActiveDocsSelection();
                if (!string.IsNullOrWhiteSpace(sel))
                    messages.Add(new AiChatMessage("user", $"[Context: text selected in the open Docs Pro document]\n{sel}"));
                else if (!string.IsNullOrWhiteSpace(DocsEditorBox?.Text))
                    messages.Add(new AiChatMessage("user", $"[Context: current Docs Pro document]\n{DocsEditorBox.Text}"));
            }
            else if (_activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null)
            {
                var wbCtx = FolioAiWorkbookAndDeckService.BuildWorkbookContextSummary(_activeSpreadsheet, _activeSheetIndex, _selectedSheetRow, _selectedSheetCol);
                messages.Add(new AiChatMessage("user", $"[Context: active Makaw Sheets workbook]\n{wbCtx}"));
            }
            else if (_activeDocTool == ActiveDocTool.SlidesStudio && _activeDeck is not null)
            {
                var deckCtx = FolioAiWorkbookAndDeckService.BuildDeckContextSummary(_activeDeck, _activeSlideIndex);
                messages.Add(new AiChatMessage("user", $"[Context: active Makaw Slides presentation]\n{deckCtx}"));
            }
            else if (_activeDocTool == ActiveDocTool.LatexStudio && !string.IsNullOrWhiteSpace(LatexEditor?.Text))
            {
                messages.Add(new AiChatMessage("user", $"[Context: active Makaw LaTeX source]\n{LatexEditor.Text}"));
            }
            else if (_activeDocTool == ActiveDocTool.Text && !string.IsNullOrWhiteSpace(TextDocEditor?.Text))
            {
                messages.Add(new AiChatMessage("user", $"[Context: active Jot note]\n{TextDocEditor.Text}"));
            }
        }
        else if (_panel == ShellPanel.Studio)
        {
            if (_studio.Document is { } studioDoc)
            {
                var codePreview = _studio.Draft.Length > 24_000 ? _studio.Draft[..24_000] : _studio.Draft;
                messages.Add(new AiChatMessage("user", $"[Context: active file in Anvil IDE: {Path.GetFileName(studioDoc.Path)}]\n```\n{codePreview}\n```"));
            }
            if (_terminalVisible && !string.IsNullOrWhiteSpace(_latestTerminalOutput))
            {
                var termTail = _latestTerminalOutput.Length > 2500 ? _latestTerminalOutput[^2500..] : _latestTerminalOutput;
                messages.Add(new AiChatMessage("user", $"[Context: active Anvil Terminal output]\n{termTail}"));
            }
        }

        // Rebuild full conversation turns with any attached context & image URIs.
        if (session is not null)
        {
            for (var i = 0; i < session.Messages.Count - 1; i++)
            {
                var sm = session.Messages[i];
                if (string.IsNullOrWhiteSpace(sm.Body) || sm.Body == "Thinking…" || sm.Body == AiChatSessionStore.WelcomeText)
                    continue;
                var textContent = sm.Body;
                List<string>? imgUris = null;
                if (sm.Attachments is { Count: > 0 })
                {
                    var ctxSb = new StringBuilder(textContent);
                    foreach (var a in sm.Attachments)
                    {
                        ctxSb.AppendLine().AppendLine().AppendLine($"[Attached {a.Kind.ToUpperInvariant()}: {a.Label}]")
                             .AppendLine(a.ExtractedContext)
                             .AppendLine($"[/Attached {a.Kind.ToUpperInvariant()}]");
                        if (!string.IsNullOrWhiteSpace(a.ImageDataUri))
                        {
                            imgUris ??= [];
                            imgUris.Add(a.ImageDataUri);
                        }
                    }
                    textContent = ctxSb.ToString();
                }
                messages.Add(new AiChatMessage(
                    string.Equals(sm.Role, "You", StringComparison.OrdinalIgnoreCase) ? "user" : "assistant",
                    textContent,
                    imgUris));
            }
        }
        else
        {
            messages.Add(new AiChatMessage("user", cleanDisplayPrompt));
        }

        var sb = new StringBuilder();
        _aiLastSwitchNotice = null;
        try
        {
            var result = await _aiChatService.StreamWithAutoFailoverAsync(
                EnsureAiConfig(),
                entry,
                messages,
                chunk =>
                {
                    sb.Append(chunk);
                    reply.Body = sb.ToString();
                    SyncAiToolStreamingUpdate(replyMsgIndex, reply.Body);
                },
                (nextProvider, nextModel, _) =>
                {
                    sb.Clear();
                    DispatcherQueue.TryEnqueue(() =>
                    {
                        if (_closing) return;
                        AiToolContextLabel.Text = $"Switching to {nextProvider.Name} · {nextModel}…";
                    });
                },
                token);
            if (sb.Length == 0)
            {
                reply.Body = "Received an empty response from the provider. Check the model name in Providers…";
            }
            else if (result.Switched)
            {
                _aiLastSwitchNotice = $"Auto-switched → {result.UsedProvider.Name} · {result.UsedModel}";
            }
        }
        catch (OperationCanceledException)
        {
            if (sb.Length == 0) reply.Body = "Generation stopped.";
        }
        catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or TaskCanceledException)
        {
            reply.Body = sb.Length > 0
                ? sb.ToString()
                : $"Could not reach any configured AI model ({ex.Message}). Check Providers… to verify API keys or start Ollama locally.";
        }
        finally
        {
            _aiToolStreaming = false;
            AiToolStopBtn.Visibility = Visibility.Collapsed;
            if (session is not null && session.Messages.Count > 0)
            {
                session.Messages[^1] = new AiStoredMessage("Makaw AI", reply.Body, reply.Timestamp);
                session.UpdatedUtc = DateTime.UtcNow;
                SaveAiWorkspace();
                RefreshAiChatSidebar();
            }
            RefreshCommands();
            AiToolList.ScrollIntoView(reply);
            SyncAiToolWebThread();
            RefreshAiRelevanceUi();
            UpdateAiContextLabel();
        }
    }

    // ---------- Multi-Format Export ----------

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

    private async Task ExportAiContentAsAsync(string format, string? specificMarkdown = null)
    {
        var content = specificMarkdown ?? LastAiReply();
        if (string.IsNullOrWhiteSpace(content) || _closing) return;
        var title = ActiveAiChatSession()?.Title is { Length: > 0 } t ? t : "Makaw AI Output";
        var safeSlug = Regex.Replace(title, @"[^A-Za-z0-9_-]+", "-").Trim('-');
        if (safeSlug.Length == 0) safeSlug = "makaw-ai-output";

        var fmt = format.Trim().ToLowerInvariant();
        var (ext, label) = fmt switch
        {
            "docx" => (".docx", "Word Document"),
            "pdf" => (".pdf", "PDF Document"),
            "html" => (".html", "HTML Web Page"),
            "xlsx" => (".xlsx", "Excel Workbook"),
            "pptx" => (".pptx", "PowerPoint Presentation"),
            "tex" => (".tex", "LaTeX Document"),
            "svg" => (".svg", "SVG Vector Graphic"),
            "code" => AiMultiFormatExporter.DetectPrimaryCodeBlock(content) is var codeInfo ? (codeInfo.Extension, codeInfo.Label) : (".txt", "Source Code"),
            _ => (".md", "Markdown Document"),
        };

        try
        {
            var path = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, safeSlug, label, ext, _lifetime.Token);
            if (string.IsNullOrWhiteSpace(path)) return;
            await AiMultiFormatExporter.ExportAsync(content, fmt, path, title);
            SetStatus($"Exported {Path.GetFileName(path)} ({label})");
            ShowMakawToast($"Saved {Path.GetFileName(path)}");
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException or ReaderException)
        {
            ShowMakawToast($"Export failed: {ex.Message}");
        }
    }

    private async Task ExportAiBundleAsync(string? specificMarkdown = null)
    {
        var content = specificMarkdown ?? LastAiReply();
        if (string.IsNullOrWhiteSpace(content) || _closing) return;
        var title = ActiveAiChatSession()?.Title is { Length: > 0 } t && t != "New Chat" ? t : "Makaw AI Export";
        var slug = Regex.Replace(title, @"[^A-Za-z0-9_-]+", "-").Trim('-').ToLowerInvariant();
        if (slug.Length == 0) slug = "makaw-ai-output";
        var baseDir = Path.Combine(
            string.IsNullOrEmpty(_profilePath) ? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments) : _profilePath,
            "exports",
            $"bundle-{slug}");
        Directory.CreateDirectory(baseDir);

        try
        {
            string[] formats = ["docx", "pdf", "html", "xlsx", "pptx", "tex", "md"];
            foreach (var fmt in formats)
            {
                await AiMultiFormatExporter.ExportAsync(content, fmt, Path.Combine(baseDir, $"{slug}.{fmt}"), title);
            }
            SetStatus($"Exported {formats.Length}-format bundle to exports\\bundle-{slug}");
            ShowMakawToast($"Exported DOCX/PDF/HTML/XLSX/PPTX/TeX/MD bundle");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException or ReaderException)
        {
            ShowMakawToast($"Bundle export failed: {ex.Message}");
        }
    }

    private void EditAiPromptMessage(int msgIndex)
    {
        var session = ActiveAiChatSession();
        if (session is null || msgIndex < 0 || msgIndex >= session.Messages.Count || _aiToolStreaming) return;
        var msg = session.Messages[msgIndex];
        if (!string.Equals(msg.Role, "You", StringComparison.OrdinalIgnoreCase)) return;
        AiToolInput.Text = msg.Body;
        AiToolInput.Focus(FocusState.Programmatic);
        AiToolInput.Select(AiToolInput.Text.Length, 0);
        SetStatus("Loaded prompt into composer — edit and press Send.");
    }

    private async Task RegenerateAiReplyAsync(int msgIndex)
    {
        var session = ActiveAiChatSession();
        if (session is null || _aiToolStreaming) return;
        var searchEnd = msgIndex >= 0 && msgIndex < session.Messages.Count ? msgIndex : session.Messages.Count - 1;
        for (var i = searchEnd; i >= 0; i--)
        {
            if (string.Equals(session.Messages[i].Role, "You", StringComparison.OrdinalIgnoreCase))
            {
                var promptBody = session.Messages[i].Body;
                var atts = session.Messages[i].Attachments?.ToList();
                session.Messages.RemoveRange(i, session.Messages.Count - i);
                LoadActiveAiSessionIntoUi();
                if (atts is { Count: > 0 })
                {
                    foreach (var a in atts) AddPendingAttachment(a);
                }
                AiToolInput.Text = promptBody;
                await SendAiToolPromptAsync();
                return;
            }
        }
    }

    private void UpdateAiContextLabel()
    {
        if (AiToolContextLabel is null) return;
        if (!string.IsNullOrEmpty(_aiLastSwitchNotice))
        {
            AiToolContextLabel.Text = _aiLastSwitchNotice;
            return;
        }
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

    private void OpenAiReplyInDocsPro(string? specificMarkdown = null)
    {
        var reply = specificMarkdown ?? LastAiReply();
        if (string.IsNullOrWhiteSpace(reply)) return;
        if (_activeDocTool != ActiveDocTool.DocsStudio)
        {
            var title = (ActiveAiChatSession()?.Title is { Length: > 0 } st && st != "New Chat" ? st : "AI Draft") + ".docx";
            DisplayDocsStudio(path: null, title: title, markup: reply,
                statusNote: "Opened Makaw AI output directly on editable Docs Pro canvas",
                initialLayout: DocPageLayout.ForPreset(DocumentAiTransformService.DetectPresetFromText(reply) ?? DocScholarlyPreset.Standard));
        }
        else
        {
            if (_panel != ShellPanel.Reader) ShowPanel(ShellPanel.Reader);
            ApplyAiGeneratedDocumentToDocsPro(reply, requestedPreset: null, replaceDocument: false, replaceSelection: false);
        }
        AiToolPanel.Visibility = Visibility.Collapsed;
        SetStatus("Opened AI content in Docs Pro canvas");
        ShowMakawToast("Opened in Docs Pro — edit freely and Save/Export.");
    }

    private void OpenAiReplyInSheets(string? specificMarkdown = null)
    {
        var reply = specificMarkdown ?? LastAiReply();
        if (string.IsNullOrWhiteSpace(reply)) return;
        var stem = ActiveAiChatSession()?.Title is { Length: > 0 } st && st != "New Chat" ? st : "AI Workbook";
        var wb = new SpreadsheetWorkbook($"{stem}.xlsx", [new SpreadsheetSheet("Sheet1", 25, 10)]);
        var (sheetCount, rowCount, formulaCount) = FolioAiWorkbookAndDeckService.ApplyAiOutputToWorkbook(wb, 0, reply, replaceWorkbook: true);
        DisplaySpreadsheetStudio(path: null, title: $"{stem}.xlsx", workbook: wb,
            statusNote: $"Opened AI workbook ({sheetCount} sheet(s), {rowCount} row(s), {formulaCount} formula(s))");
        if (_panel != ShellPanel.Reader) ShowPanel(ShellPanel.Reader);
        _sheetDirty = true;
        AiToolPanel.Visibility = Visibility.Collapsed;
        SetStatus($"Opened AI workbook in Makaw Sheets ({formulaCount} formula(s))");
        ShowMakawToast($"Opened in Makaw Sheets ({sheetCount} sheet(s), {formulaCount} formula(s))");
    }

    private void OpenAiReplyInSlides(string? specificMarkdown = null)
    {
        var reply = specificMarkdown ?? LastAiReply();
        if (string.IsNullOrWhiteSpace(reply)) return;
        var stem = ActiveAiChatSession()?.Title is { Length: > 0 } st && st != "New Chat" ? st : "AI Presentation";
        var slides = FolioAiWorkbookAndDeckService.ParseAiSlidesDeck(reply, DeckThemeKind.EditorialLight);
        var deck = new PresentationDeck($"{stem}.pptx", DeckThemeKind.EditorialLight, slides);
        DisplaySlidesStudio(path: null, title: $"{stem}.pptx", deck: deck,
            statusNote: $"Opened AI presentation ({slides.Count} slide(s))");
        if (_panel != ShellPanel.Reader) ShowPanel(ShellPanel.Reader);
        _slidesDirty = true;
        AiToolPanel.Visibility = Visibility.Collapsed;
        SetStatus($"Opened {slides.Count}-slide deck in Makaw Slides");
        ShowMakawToast($"Opened {slides.Count} slides in Makaw Slides");
    }

    private void OpenAiReplyInLatex(string? specificMarkdown = null)
    {
        var reply = specificMarkdown ?? LastAiReply();
        if (string.IsNullOrWhiteSpace(reply)) return;
        var stem = ActiveAiChatSession()?.Title is { Length: > 0 } st && st != "New Chat" ? st : "AI Paper";
        var tex = reply.Contains(@"\documentclass", StringComparison.Ordinal)
            ? FolioAiWorkbookAndDeckService.ExtractCleanLatexSource(reply)
            : AiMultiFormatExporter.BuildLatexDocument(stem, reply);
        DisplayLatexStudio(path: null, title: $"{stem}.tex", source: tex,
            statusNote: "Opened AI content in Makaw LaTeX Workbench");
        if (_panel != ShellPanel.Reader) ShowPanel(ShellPanel.Reader);
        AiToolPanel.Visibility = Visibility.Collapsed;
        SetStatus("Opened AI content in Makaw LaTeX");
        ShowMakawToast("Opened in Makaw LaTeX — click Typeset or Export PDF.");
    }

    private async Task OpenAiReplyInAnvilAsync(string codeOrMarkdown)
    {
        if (string.IsNullOrWhiteSpace(codeOrMarkdown) || _closing) return;
        var (ext, label, content) = AiMultiFormatExporter.DetectPrimaryCodeBlock(codeOrMarkdown);
        var codeDir = Path.Combine(
            string.IsNullOrEmpty(_profilePath) ? Path.GetTempPath() : _profilePath,
            "ai-code");
        Directory.CreateDirectory(codeDir);
        var filePath = Path.Combine(codeDir, $"ai-snippet-{DateTime.Now:yyyyMMdd-HHmmss}{ext}");
        var normalized = ext == ".sh" ? content.Replace("\r\n", "\n") : content;
        await File.WriteAllTextAsync(filePath, normalized, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
        AiToolPanel.Visibility = Visibility.Collapsed;
        ShowStudio();
        await OpenStandaloneStudioFileAsync(filePath);
        SetStatus($"Opened AI {label} in Anvil IDE");
        ShowMakawToast($"Opened {Path.GetFileName(filePath)} in Anvil IDE");
    }

    private void RunAiCommandInTerminal(string codeOrMarkdown, string? lang)
    {
        if (!_unified || !_terminalPreview || string.IsNullOrWhiteSpace(codeOrMarkdown) || _closing) return;
        var fenced = string.IsNullOrWhiteSpace(lang) ? codeOrMarkdown : $"```{lang}\n{codeOrMarkdown}\n```";
        var (ext, _, content) = AiMultiFormatExporter.DetectPrimaryCodeBlock(fenced);
        var clean = (content ?? "").Replace("\r\n", "\n").Trim();
        if (clean.Length == 0) return;

        var isBash = string.Equals(ext, ".sh", StringComparison.OrdinalIgnoreCase) ||
                     string.Equals(lang, "bash", StringComparison.OrdinalIgnoreCase) ||
                     string.Equals(lang, "sh", StringComparison.OrdinalIgnoreCase);

        AiToolPanel.Visibility = Visibility.Collapsed;
        ShowStudio();
        if (!_terminalVisible) SetTerminalVisibility(true);

        var lines = clean.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (isBash && lines.Length > 2)
        {
            var dir = _studio.Project?.Root ?? _terminalScratch;
            Directory.CreateDirectory(dir);
            var scriptPath = Path.Combine(dir, $"ai_run_{DateTime.Now:yyyyMMdd_HHmmss}.sh");
            File.WriteAllText(scriptPath, clean + "\n", new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            RunCommandInStudioTerminal(shell => BuildRunScriptCommand(scriptPath, shell), $"Running {Path.GetFileName(scriptPath)} in Anvil Shell…");
            return;
        }

        if (isBash && _studioTerminal is null && PowerShellTerminal.ResolveShell(TerminalShellKind.GitBash) is not null)
            TerminalShellCombo.SelectedIndex = 2;

        var oneLiner = string.Join(isBash ? " && " : "; ", lines);
        if (oneLiner.Length > TerminalTranscript.CommandLimit)
        {
            var dir = _studio.Project?.Root ?? _terminalScratch;
            Directory.CreateDirectory(dir);
            var extOut = isBash ? ".sh" : ".ps1";
            var scriptPath = Path.Combine(dir, $"ai_run_{DateTime.Now:yyyyMMdd_HHmmss}{extOut}");
            File.WriteAllText(scriptPath, clean + "\n", new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            RunCommandInStudioTerminal(shell => BuildRunScriptCommand(scriptPath, shell), $"Running {Path.GetFileName(scriptPath)} in Anvil Shell…");
            return;
        }
        RunCommandInStudioTerminal(_ => oneLiner, "Running AI command in Anvil Shell…");
    }

    private void AppendExternalQaPairToAiChat(string userPrompt, string aiReply)
    {
        var session = ActiveAiChatSession();
        var stamp = DateTime.Now.ToString("HH:mm");
        if (session is not null)
        {
            if (session.Messages.Count == 1 && session.Messages[0].Body == AiChatSessionStore.WelcomeText)
            {
                session.Messages.Clear();
                _aiToolMessages.Clear();
            }
            session.Messages.Add(new AiStoredMessage("You", userPrompt, stamp));
            session.Messages.Add(new AiStoredMessage("Makaw AI", aiReply, stamp));
            session.UpdatedUtc = DateTime.UtcNow;
            SaveAiWorkspace();
            RefreshAiChatSidebar();
        }
        _aiToolMessages.Add(new AssistantMessage("You", userPrompt, stamp));
        _aiToolMessages.Add(new AssistantMessage("Makaw AI", aiReply, stamp));
        SyncAiToolWebThread();
    }

    private void InsertAiReplyIntoDocs()
    {
        var reply = LastAiReply();
        if (reply is null) return;
        var cur = DocsEditorBox?.Text ?? "";
        var hasSelection = !string.IsNullOrWhiteSpace(GetActiveDocsSelection());
        var replaceWhole = !hasSelection && (string.IsNullOrWhiteSpace(cur) || DocumentAiTransformService.LooksLikeWritePrompt(cur));
        ApplyAiGeneratedDocumentToDocsPro(reply, requestedPreset: null, replaceDocument: replaceWhole, replaceSelection: hasSelection);
        SetStatus(replaceWhole
            ? "Applied AI full-format document to Docs Pro"
            : "Inserted AI rich content into Docs Pro");
        ShowMakawToast("Inserted into document — edit freely, then Save with Ctrl+S.");
    }

    private void InsertAiReplyIntoSheets()
    {
        var reply = LastAiReply();
        if (reply is not null) InsertAiReplyIntoSheetsFromMarkdown(reply);
    }

    private void InsertAiReplyIntoSheetsFromMarkdown(string markdown)
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb)
        {
            OpenAiReplyInSheets(markdown);
            return;
        }
        PushSheetUndo();
        var (sheetCount, rowCount, formulaCount) = FolioAiWorkbookAndDeckService.ApplyAiOutputToWorkbook(wb, _activeSheetIndex, markdown, replaceWorkbook: false);
        if (sheetCount == 0)
        {
            var grid = ParseAiTable(markdown);
            if (grid.Count == 0) return;
            var sheet = wb.Sheets[_activeSheetIndex];
            var startRow = Math.Max(1, _selectedSheetRow);
            var startCol = Math.Max(1, _selectedSheetCol);
            for (var r = 0; r < grid.Count; r++)
            {
                for (var c = 0; c < grid[r].Count; c++)
                    wb.SetCell(_activeSheetIndex, startRow + r, startCol + c, grid[r][c]);
            }
            rowCount = grid.Count;
        }
        _sheetDirty = true;
        RenderInteractiveSheet(_activeSheetIndex);
        RefreshCommands();
        SetStatus($"Applied AI data ({rowCount} row(s), {formulaCount} formula(s)) to Makaw Sheets");
        ShowMakawToast("AI content written into spreadsheet — edit formulas/values freely.");
    }

    private void InsertAiReplyIntoSlides()
    {
        var reply = LastAiReply();
        if (reply is null || _activeDeck is not { Slides.Count: > 0 } deck) return;
        PushSlidesUndo();
        var parsed = FolioAiWorkbookAndDeckService.ParseAiSlidesDeck(reply, deck.Theme);
        if (parsed.Count >= 2)
        {
            deck.Slides.Clear();
            deck.Slides.AddRange(parsed);
            _activeSlideIndex = 0;
            _slidesDirty = true;
            RefreshSlidesFilmstrip();
            RenderActiveSlide(syncInputs: true);
            SetStatus($"Built {parsed.Count} slides from AI reply");
            ShowMakawToast($"Built {parsed.Count}-slide deck in Makaw Slides");
            return;
        }
        var lines = reply.Replace("\r\n", "\n").Split('\n').Select(l => l.Trim()).Where(l => l.Length > 0).ToArray();
        if (lines.Length == 0) return;
        if (string.IsNullOrWhiteSpace(SlideTitleInput.Text))
            SlideTitleInput.Text = lines[0].TrimStart('#', ' ').Length > 90 ? lines[0][..90] : lines[0].TrimStart('#', ' ');
        var bodyText = string.Join("\n", lines.Skip(1));
        if (bodyText.Length == 0) bodyText = reply.Trim();
        SlideBodyInput.Text = string.IsNullOrWhiteSpace(SlideBodyInput.Text)
            ? bodyText
            : SlideBodyInput.Text.TrimEnd() + "\n" + bodyText;
        SetStatus("Inserted AI reply into current slide");
        ShowMakawToast("AI content inserted into slide — edit title/body freely.");
    }

    private void InsertAiReplyIntoText()
    {
        var reply = LastAiReply();
        if (reply is null) return;
        if (_activeDocTool == ActiveDocTool.LatexStudio)
        {
            InsertIntoEquationTarget(EquationTarget.Latex, AiMultiFormatExporter.BuildLatexDocument(ActiveAiChatSession()?.Title ?? "AI TeX", reply) + "\n");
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

    private static string MarkdownToHtmlLite(string markdown) =>
        AiMultiFormatExporter.BuildStandaloneHtml("Makaw AI", markdown);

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
            if (await ShowAiDialogWithRetryAsync(dialog) != ContentDialogResult.Primary) return;
            CaptureFields();
            _aiConfig = new AiProviderConfig { Providers = editing, ActiveId = editingActiveId, AutoSwitch = cfg.AutoSwitch };
            _aiLastSwitchNotice = null;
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
