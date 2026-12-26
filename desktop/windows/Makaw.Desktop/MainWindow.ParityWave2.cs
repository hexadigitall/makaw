using System.Runtime.InteropServices;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private CancellationTokenSource? _docsAiInlineCts;
    private bool _docsAiInlineStreaming;
    private string? _docsAiPreStreamSnapshot;
    private DocPageLayout? _docsAiPreStreamLayout;
    private Dictionary<string, byte[]>? _docsAiPreStreamImages;
    private string _docsAiInlineSelection = "";

    private Control[] RegisterParityWave2Commands()
    {
        if (!_unified) return [];

        Add("OpenFolioTodos", () => _ = ShowFolioTodosDialogAsync(),
            () => _unified && CanWork && !_modalDialogOpen);
        Add("DocsNewApa7th", NewApa7thDocsDocument,
            () => _unified && CanWork && !_modalDialogOpen);
        Add("DocsExportApa7th", () => _ = ExportDocsStudioApa7thAsync(),
            () => _unified && _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocAiTransform", () =>
        {
            if (_activeDocTool == ActiveDocTool.DocsStudio) OpenDocsAiInlineBar();
            else _ = ShowDocumentAiTransformDialogAsync(null);
        }, () => _unified && (_activeDocTool is ActiveDocTool.DocsStudio or ActiveDocTool.Text) && !_modalDialogOpen);
        Add("DocsAiInlineAttachFile", () => _ = AttachFileToDocsAiInlineAsync(),
            () => _unified && _activeDocTool == ActiveDocTool.DocsStudio && !_docsAiInlineStreaming && !_modalDialogOpen);
        Add("DocsAiInlineRun", () => _ = RunDocsAiInlineAsync(),
            () => _unified && _activeDocTool == ActiveDocTool.DocsStudio && !_docsAiInlineStreaming && !_modalDialogOpen);
        Add("DocsAiInlineStop", () => _docsAiInlineCts?.Cancel(),
            () => _unified && _docsAiInlineStreaming);
        Add("DocsAiInlineUndo", UndoDocsAiInline,
            () => _unified && _activeDocTool == ActiveDocTool.DocsStudio && !_docsAiInlineStreaming && _docsAiPreStreamSnapshot is not null);
        Add("DocsAiInlineClose", CloseDocsAiInlineBar,
            () => _unified && DocsAiInlineBar.Visibility == Visibility.Visible);
        Add("PdfOcrCurrentPage", () => _ = ShowWindowsOcrDialogAsync(allPdfPages: false),
            () => _unified && CanWork && (HasPdf || (_panel == ShellPanel.Gallery && _activePhoto is not null)) && !_modalDialogOpen);
        Add("PdfOcrAllPages", () => _ = ShowWindowsOcrDialogAsync(allPdfPages: true),
            () => _unified && CanWork && HasPdf && !_modalDialogOpen);
        Add("ChangePrivacyPin", () => _ = ShowChangePrivacyPinDialogFlowAsync(),
            () => _unified && _initialized && !_closing && !_modalDialogOpen);

        return
        [
            DocsTodosButton, DocsNewTodoListButton,
            DocsAiTransformButton, DocsApaTemplateButton, DocsExportApaDocxButton,
            DocsAiInlineFileBtn, DocsAiInlineGoBtn, DocsAiInlineStopBtn, DocsAiInlineUndoBtn, DocsAiInlineCloseBtn,
            PdfOcrPageButton
        ];
    }

    private void DisposeParityWave2Resources()
    {
        _docsAiInlineCts?.Cancel();
        _docsAiInlineCts?.Dispose();
        _segmentedDownloads?.Dispose();
    }

    // ==================== 1. FOLIO JSON TODO LISTS CRUD STUDIO (WD-PARITY-TODOS) ====================

    private async Task ShowFolioTodosDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            if (string.IsNullOrEmpty(_profilePath)) return;

            var lists = FolioTodoStore.Load(_profilePath);
            if (lists.Count == 0)
            {
                lists.Add(FolioTodoStore.CreateList(_profilePath, "Reading & Tasks"));
            }

            var statusLabel = new TextBlock
            {
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(statusLabel, "TodoStatusLabel");

            var listsView = new ListView
            {
                Height = 230,
                SelectionMode = ListViewSelectionMode.Single,
            };
            AutomationProperties.SetAutomationId(listsView, "TodoListsView");

            var newListInput = new TextBox
            {
                PlaceholderText = "New list title…",
            };
            AutomationProperties.SetAutomationId(newListInput, "TodoNewListInput");

            var addListBtn = new Button { Content = "+ List" };
            var renameListBtn = new Button { Content = "Rename" };
            var delListBtn = new Button { Content = "Delete List" };
            AutomationProperties.SetAutomationId(addListBtn, "TodoAddListBtn");
            AutomationProperties.SetAutomationId(renameListBtn, "TodoRenameListBtn");
            AutomationProperties.SetAutomationId(delListBtn, "TodoDeleteListBtn");

            var filterCombo = new ComboBox
            {
                ItemsSource = new[] { "All", "Active", "Done" },
                SelectedIndex = 0,
                MinWidth = 100,
            };
            AutomationProperties.SetAutomationId(filterCombo, "TodoFilterCombo");

            var priorityCombo = new ComboBox
            {
                ItemsSource = new[] { "Normal", "High", "Low" },
                SelectedIndex = 0,
                MinWidth = 96,
            };
            AutomationProperties.SetAutomationId(priorityCombo, "TodoPriorityCombo");

            var newTaskInput = new TextBox
            {
                PlaceholderText = "Add a task…",
            };
            AutomationProperties.SetAutomationId(newTaskInput, "TodoNewTaskInput");

            var addTaskBtn = new Button
            {
                Content = "Add Task",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"],
            };
            AutomationProperties.SetAutomationId(addTaskBtn, "TodoAddTaskBtn");

            var tasksList = new ListView
            {
                Height = 210,
                SelectionMode = ListViewSelectionMode.Single,
            };
            AutomationProperties.SetAutomationId(tasksList, "TodoTasksList");

            var toggleBtn = new Button { Content = "Toggle Done" };
            var moveUpBtn = new Button { Content = "Up" };
            var moveDownBtn = new Button { Content = "Down" };
            var delTaskBtn = new Button { Content = "Delete Task" };
            var clearDoneBtn = new Button { Content = "Clear Done" };
            var exportMdBtn = new Button { Content = "Export .md" };
            AutomationProperties.SetAutomationId(toggleBtn, "TodoToggleTaskBtn");
            AutomationProperties.SetAutomationId(moveUpBtn, "TodoMoveUpBtn");
            AutomationProperties.SetAutomationId(moveDownBtn, "TodoMoveDownBtn");
            AutomationProperties.SetAutomationId(delTaskBtn, "TodoDeleteTaskBtn");
            AutomationProperties.SetAutomationId(clearDoneBtn, "TodoClearDoneBtn");
            AutomationProperties.SetAutomationId(exportMdBtn, "TodoExportMdBtn");

            var visibleTasks = new List<TodoTaskItem>();
            string? selectedListId = lists[0].Id;

            TodoListModel? CurrentList() => lists.FirstOrDefault(l => l.Id == selectedListId) ?? lists.FirstOrDefault();

            void ReloadTasks(string? selectTaskId = null)
            {
                visibleTasks.Clear();
                var active = CurrentList();
                if (active is null)
                {
                    tasksList.ItemsSource = Array.Empty<string>();
                    statusLabel.Text = "Create a todo list to begin.";
                    return;
                }

                var filter = filterCombo.SelectedItem as string ?? "All";
                foreach (var t in active.Tasks)
                {
                    if (filter == "Active" && t.IsCompleted) continue;
                    if (filter == "Done" && !t.IsCompleted) continue;
                    visibleTasks.Add(t);
                }

                tasksList.ItemsSource = visibleTasks.Select(t =>
                {
                    var mark = t.IsCompleted ? "[x]" : "[ ]";
                    var pri = string.Equals(t.Priority, "Normal", StringComparison.OrdinalIgnoreCase) ? "" : $" [{t.Priority}]";
                    var due = string.IsNullOrWhiteSpace(t.DueDate) ? "" : $" · due {t.DueDate}";
                    return $"{mark} {t.Title}{pri}{due}";
                }).ToArray();

                if (selectTaskId is not null)
                {
                    var idx = visibleTasks.FindIndex(t => t.Id == selectTaskId);
                    if (idx >= 0) tasksList.SelectedIndex = idx;
                }
                else if (visibleTasks.Count > 0 && tasksList.SelectedIndex < 0)
                {
                    tasksList.SelectedIndex = 0;
                }

                var doneCount = active.Tasks.Count(t => t.IsCompleted);
                statusLabel.Text = $"{active.Title}: {active.Tasks.Count} task(s) ({doneCount} completed) · Saved in folio-todos.json";
            }

            void ReloadLists(string? selectId = null, string? selectTaskId = null)
            {
                lists = FolioTodoStore.Load(_profilePath);
                if (selectId is not null) selectedListId = selectId;
                if (selectedListId is null || lists.All(l => l.Id != selectedListId))
                {
                    selectedListId = lists.FirstOrDefault()?.Id;
                }

                listsView.ItemsSource = lists.Select(l => $"{l.Title} ({l.Tasks.Count})").ToArray();
                var lIdx = selectedListId is null ? -1 : lists.FindIndex(l => l.Id == selectedListId);
                if (lIdx >= 0) listsView.SelectedIndex = lIdx;
                ReloadTasks(selectTaskId);
            }

            listsView.SelectionChanged += (_, _) =>
            {
                var idx = listsView.SelectedIndex;
                if (idx >= 0 && idx < lists.Count)
                {
                    selectedListId = lists[idx].Id;
                    ReloadTasks();
                }
            };

            filterCombo.SelectionChanged += (_, _) => ReloadTasks();

            addListBtn.Click += (_, _) =>
            {
                var name = string.IsNullOrWhiteSpace(newListInput.Text) ? $"List {lists.Count + 1}" : newListInput.Text.Trim();
                var created = FolioTodoStore.CreateList(_profilePath, name);
                newListInput.Text = "";
                ReloadLists(created.Id);
            };

            renameListBtn.Click += (_, _) =>
            {
                if (CurrentList() is not { } active) return;
                var newName = newListInput.Text.Trim();
                if (string.IsNullOrEmpty(newName))
                {
                    statusLabel.Text = "Type the new list title in the list box first.";
                    return;
                }
                FolioTodoStore.RenameList(_profilePath, active.Id, newName);
                newListInput.Text = "";
                ReloadLists(active.Id);
            };

            delListBtn.Click += (_, _) =>
            {
                if (CurrentList() is not { } active) return;
                FolioTodoStore.DeleteList(_profilePath, active.Id);
                ReloadLists();
            };

            addTaskBtn.Click += (_, _) =>
            {
                var active = CurrentList() ?? FolioTodoStore.CreateList(_profilePath, "Tasks");
                var title = newTaskInput.Text.Trim();
                if (string.IsNullOrEmpty(title))
                {
                    statusLabel.Text = "Enter a task title before clicking Add Task.";
                    return;
                }
                var pri = priorityCombo.SelectedItem as string ?? "Normal";
                var added = FolioTodoStore.AddTask(_profilePath, active.Id, title, pri);
                newTaskInput.Text = "";
                ReloadLists(active.Id, added.Id);
            };

            TodoTaskItem? SelectedTask()
            {
                var idx = tasksList.SelectedIndex;
                return idx >= 0 && idx < visibleTasks.Count ? visibleTasks[idx] : null;
            }

            toggleBtn.Click += (_, _) =>
            {
                if (CurrentList() is not { } active || SelectedTask() is not { } task) return;
                FolioTodoStore.ToggleTask(_profilePath, active.Id, task.Id);
                ReloadLists(active.Id, task.Id);
            };

            moveUpBtn.Click += (_, _) =>
            {
                if (CurrentList() is not { } active || SelectedTask() is not { } task) return;
                if (FolioTodoStore.MoveTask(_profilePath, active.Id, task.Id, -1))
                    ReloadLists(active.Id, task.Id);
            };

            moveDownBtn.Click += (_, _) =>
            {
                if (CurrentList() is not { } active || SelectedTask() is not { } task) return;
                if (FolioTodoStore.MoveTask(_profilePath, active.Id, task.Id, +1))
                    ReloadLists(active.Id, task.Id);
            };

            delTaskBtn.Click += (_, _) =>
            {
                if (CurrentList() is not { } active || SelectedTask() is not { } task) return;
                FolioTodoStore.DeleteTask(_profilePath, active.Id, task.Id);
                ReloadLists(active.Id);
            };

            clearDoneBtn.Click += (_, _) =>
            {
                if (CurrentList() is not { } active) return;
                var removed = FolioTodoStore.ClearCompleted(_profilePath, active.Id);
                ReloadLists(active.Id);
                if (removed > 0) ShowMakawToast($"Cleared {removed} completed task(s)");
            };

            ContentDialog? dialog = null;

            exportMdBtn.Click += async (_, _) =>
            {
                if (CurrentList() is not { } active) return;
                var folder = _docsLibraryListing?.Path;
                if (string.IsNullOrEmpty(folder) || !Directory.Exists(folder))
                {
                    folder = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
                }
                var safeStem = string.Concat(active.Title.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c)).Trim();
                if (string.IsNullOrWhiteSpace(safeStem)) safeStem = "todos";
                var outPath = Path.Combine(folder, $"{safeStem}.md");
                await Task.Run(() => FolioTodoStore.ExportListToMarkdownFile(outPath, active));
                statusLabel.Text = $"Exported {Path.GetFileName(outPath)}";
                ShowMakawToast($"Exported Todos: {Path.GetFileName(outPath)}");
                if (_showingDocsLibrary && _docsLibraryListing is not null)
                {
                    OpenDocumentsLibraryFolder(_docsLibraryListing.Path);
                }
            };

            ReloadLists(selectedListId);

            var leftPane = new StackPanel
            {
                Spacing = 6,
                Children =
                {
                    new TextBlock { Text = "Todo Lists", FontWeight = FontWeights.SemiBold },
                    listsView,
                    newListInput,
                    new StackPanel
                    {
                        Orientation = Orientation.Horizontal,
                        Spacing = 6,
                        Children = { addListBtn, renameListBtn, delListBtn },
                    },
                },
            };

            var addTaskRow = new Grid { ColumnSpacing = 6 };
            addTaskRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            addTaskRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            addTaskRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(newTaskInput, 0);
            Grid.SetColumn(priorityCombo, 1);
            Grid.SetColumn(addTaskBtn, 2);
            addTaskRow.Children.Add(newTaskInput);
            addTaskRow.Children.Add(priorityCombo);
            addTaskRow.Children.Add(addTaskBtn);

            var taskToolbar = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 6,
                Children = { filterCombo, toggleBtn, moveUpBtn, moveDownBtn, delTaskBtn, clearDoneBtn, exportMdBtn },
            };

            var rightPane = new StackPanel
            {
                Spacing = 8,
                Children =
                {
                    new TextBlock { Text = "Tasks", FontWeight = FontWeights.SemiBold },
                    addTaskRow,
                    tasksList,
                    taskToolbar,
                },
            };

            var grid = new Grid { ColumnSpacing = 14, MinWidth = 700 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(210) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            Grid.SetColumn(leftPane, 0);
            Grid.SetColumn(rightPane, 1);
            grid.Children.Add(leftPane);
            grid.Children.Add(rightPane);

            var rootPanel = new StackPanel
            {
                Spacing = 10,
                Children = { statusLabel, grid },
            };

            dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Folio Todo Lists Studio",
                Content = rootPanel,
                CloseButtonText = "Close",
            };
            AutomationProperties.SetAutomationId(dialog, "FolioTodosDialog");
            await dialog.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or ReaderException)
        {
            ShowIssue(ex.Message);
        }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    // ==================== 2. APA 7TH MANUSCRIPT & EXPORT (WD-PARITY-APASTYLE) ====================

    private void NewApa7thDocsDocument()
    {
        DisplayDocsStudio(
            path: null,
            title: "APA7-Manuscript.docx",
            markup: DocxWriter.Apa7thStarterTemplate,
            statusNote: "APA 7th Manuscript · Times New Roman 12 pt, 1\" margins, double spacing & hanging references",
            initialLayout: Domain.DocPageLayout.ForPreset(Domain.DocScholarlyPreset.Apa7th));
        ShowMakawToast("Opened APA 7th starter manuscript");
    }

    private async Task ExportDocsStudioApa7thAsync()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        var baseName = string.IsNullOrEmpty(_docsStudioPath)
            ? "APA7-Manuscript"
            : $"{Path.GetFileNameWithoutExtension(_docsStudioPath)}-APA7";
        var target = await DocumentPicker.PickSaveFileAsync(
            AppWindow.Id, baseName, "APA 7th Word Document (.docx)", ".docx", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        var markup = DocsEditorBox.Text ?? "";
        var title = Path.GetFileNameWithoutExtension(target);
        await Task.Run(() => DocxWriter.SaveDocx(target, markup, new DocxExportOptions(Apa7th: true, RunningHead: title), _docsEmbeddedImages));
        ShowMakawToast($"Exported APA 7th .docx: {Path.GetFileName(target)}");
        SetStatus($"Exported APA 7th .docx: {Path.GetFileName(target)}");
    }

    // ==================== 3. DOCUMENT AI TRANSFORMS & IN-PLACE CANVAS WRITER ====================

    private void OpenDocsAiInlineBar()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        EnsureAiConfig();
        var fullText = DocsEditorBox.Text ?? "";
        _docsAiInlineSelection = GetActiveDocsSelection();
        var hasSel = !string.IsNullOrWhiteSpace(_docsAiInlineSelection);
        var seed = hasSel
            ? _docsAiInlineSelection.Trim()
            : (DocumentAiTransformService.LooksLikeWritePrompt(fullText) ? fullText.Trim() : "");

        var defaultAction = string.IsNullOrWhiteSpace(fullText) || DocumentAiTransformService.LooksLikeWritePrompt(hasSel ? _docsAiInlineSelection : fullText)
            ? DocumentAiAction.WriteFullDocument
            : (!fullText.Contains("\n## ", StringComparison.Ordinal)
                ? DocumentAiAction.FormatAsFullDocument
                : DocumentAiAction.ContinueWriting);
        DocsAiInlineActionCombo.SelectedIndex = Math.Clamp((int)defaultAction, 0, 6);
        DocsAiInlineStyleCombo.SelectedIndex = _docsPageLayout.Preset switch
        {
            DocScholarlyPreset.Apa7th => 1,
            DocScholarlyPreset.Mla9 => 2,
            DocScholarlyPreset.Chicago => 3,
            DocScholarlyPreset.Ieee => 4,
            DocScholarlyPreset.UniversityCover => 5,
            _ => 0,
        };
        if (seed.Length > 0) DocsAiInlinePromptBox.Text = seed;
        else if (string.IsNullOrWhiteSpace(DocsAiInlinePromptBox.Text)) DocsAiInlinePromptBox.Text = "";

        var activeProv = ActiveAiProvider();
        DocsAiInlineStatusText.Text = activeProv is not null
            ? $"Ready ({activeProv.Name} · {activeProv.Model}) — generates headings, tables, quotes, headers & footnotes live onto this page."
            : "Ready — configure a provider in Makaw AI (Ctrl+Alt+A) → Providers… if needed.";

        DocsAiInlineBar.Visibility = Visibility.Visible;
        DocsAiInlinePromptBox.SelectAll();
        DocsAiInlinePromptBox.Focus(FocusState.Programmatic);
        RefreshCommands();
    }

    private void CloseDocsAiInlineBar()
    {
        if (_docsAiInlineStreaming) _docsAiInlineCts?.Cancel();
        DocsAiInlineBar.Visibility = Visibility.Collapsed;
        RefreshCommands();
    }

    private void OnDocsAiInlinePromptKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter &&
            !Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down))
        {
            args.Handled = true;
            _ = RunDocsAiInlineAsync();
        }
        else if (args.Key == VirtualKey.Escape)
        {
            args.Handled = true;
            CloseDocsAiInlineBar();
        }
    }

    private async Task AttachFileToDocsAiInlineAsync()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio || _docsAiInlineStreaming || _modalDialogOpen) return;
        try
        {
            var picked = await DocumentPicker.PickFileByExtensionsAsync(
                AppWindow.Id,
                Microsoft.Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary,
                [".docx", ".docm", ".dotx", ".pdf", ".odt", ".fodt", ".rtf", ".doc", ".txt", ".md", ".html", ".png", ".jpg", ".jpeg"],
                _lifetime.Token);
            if (string.IsNullOrWhiteSpace(picked)) return;

            var quoted = $"\"{picked}\"";
            var existing = (DocsAiInlinePromptBox.Text ?? "").Trim();
            DocsAiInlinePromptBox.Text = string.IsNullOrEmpty(existing)
                ? $"Complete and format in full detail: {quoted}"
                : (existing.Contains(picked, StringComparison.OrdinalIgnoreCase) ? existing : $"{existing} {quoted}");
            DocsAiInlineStatusText.Text = $"Attached {Path.GetFileName(picked)} — click Write on Page to generate onto this canvas.";
            DocsAiInlinePromptBox.Focus(FocusState.Programmatic);
        }
        catch (Exception ex) when (ex is COMException or OperationCanceledException or UnauthorizedAccessException) { }
    }

    private void UndoDocsAiInline()
    {
        if (_docsAiPreStreamSnapshot is not { } snap) return;
        if (_docsAiPreStreamImages is { } prevImgs)
        {
            _docsEmbeddedImages.Clear();
            foreach (var kv in prevImgs) _docsEmbeddedImages[kv.Key] = kv.Value;
        }
        if (_docsAiPreStreamLayout is { } prevLayout && prevLayout != _docsPageLayout)
            ApplyDocsPageLayout(prevLayout);
        _docsStudioAssigning = true;
        DocsEditorBox.Text = snap;
        _docsStudioAssigning = false;
        _docsUndoSnapshot = snap;
        RenderDocsStudioPreview();
        if (DocsProWebActive) SyncDocToDocsProWebView(force: true);
        UpdateDocsStudioStats();
        UpdateDocsProHelpText();
        DocsAiInlineUndoBtn.Visibility = Visibility.Collapsed;
        DocsAiInlineStatusText.Text = "Reverted last AI canvas write.";
        _docsAiPreStreamSnapshot = null;
        _docsAiPreStreamLayout = null;
        _docsAiPreStreamImages = null;
        RefreshCommands();
    }

    private async Task RunDocsAiInlineAsync()
    {
        if (_docsAiInlineStreaming || _activeDocTool != ActiveDocTool.DocsStudio) return;
        var action = (DocumentAiAction)Math.Clamp(DocsAiInlineActionCombo.SelectedIndex, 0, 6);
        var styleLabel = (DocsAiInlineStyleCombo.SelectedItem as ComboBoxItem)?.Content?.ToString() ?? "Standard Essay";
        DocScholarlyPreset? chosenPreset = DocsAiInlineStyleCombo.SelectedIndex switch
        {
            1 => DocScholarlyPreset.Apa7th,
            2 => DocScholarlyPreset.Mla9,
            3 => DocScholarlyPreset.Chicago,
            4 => DocScholarlyPreset.Ieee,
            5 => DocScholarlyPreset.UniversityCover,
            _ => null,
        };

        var curDoc = DocsEditorBox.Text ?? "";
        var promptText = (DocsAiInlinePromptBox.Text ?? "").Trim();
        var hasSel = !string.IsNullOrWhiteSpace(_docsAiInlineSelection);
        chosenPreset ??= DocumentAiTransformService.DetectPresetFromText(promptText.Length > 0 ? promptText : curDoc)
                         ?? (DocsAiInlineStyleCombo.SelectedIndex is 0 or 6 ? DocScholarlyPreset.Standard : null);

        _docsAiPreStreamSnapshot = curDoc;
        _docsAiPreStreamLayout = _docsPageLayout;
        _docsAiPreStreamImages = new Dictionary<string, byte[]>(_docsEmbeddedImages, StringComparer.OrdinalIgnoreCase);
        _docsAiInlineCts?.Dispose();
        _docsAiInlineCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        var token = _docsAiInlineCts.Token;

        _docsAiInlineStreaming = true;
        DocsAiInlineGoBtn.IsEnabled = false;
        DocsAiInlineStopBtn.Visibility = Visibility.Visible;
        DocsAiInlineUndoBtn.Visibility = Visibility.Collapsed;
        RefreshCommands();

        var effectivePromptText = promptText;
        var loadedFileNotice = "";
        if (DocumentAiSourceLoader.ContainsCandidateFilePath(promptText))
        {
            DocsAiInlineStatusText.Text = "Reading attached file(s) read-only…";
            var attachedImages = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            ResolvedAiSource resolved;
            try
            {
                resolved = await DocumentAiSourceLoader.ResolvePromptWithFilesAsync(promptText, attachedImages, token);
            }
            catch (OperationCanceledException)
            {
                _docsAiInlineStreaming = false;
                DocsAiInlineGoBtn.IsEnabled = true;
                DocsAiInlineStopBtn.Visibility = Visibility.Collapsed;
                DocsAiInlineStatusText.Text = "Cancelled.";
                RefreshCommands();
                return;
            }
            if (resolved.LoadedFileNames.Count == 0 && !string.IsNullOrWhiteSpace(resolved.ErrorMessage))
            {
                _docsAiInlineStreaming = false;
                DocsAiInlineGoBtn.IsEnabled = true;
                DocsAiInlineStopBtn.Visibility = Visibility.Collapsed;
                DocsAiInlineStatusText.Text = resolved.ErrorMessage;
                RefreshCommands();
                return;
            }
            if (resolved.LoadedFileNames.Count > 0)
            {
                foreach (var kv in attachedImages) _docsEmbeddedImages[kv.Key] = kv.Value;
                UpdateDocsProHelpText();
                effectivePromptText = resolved.EnrichedPrompt;
                loadedFileNotice = resolved.ImportedImageCount > 0
                    ? $"Loaded {string.Join(", ", resolved.LoadedFileNames)} ({resolved.ImportedImageCount} figure(s))"
                    : $"Loaded {string.Join(", ", resolved.LoadedFileNames)}";
            }
        }

        var inputForModel = action switch
        {
            DocumentAiAction.WriteFullDocument => effectivePromptText.Length > 0 ? effectivePromptText : (hasSel ? _docsAiInlineSelection : curDoc),
            DocumentAiAction.ContinueWriting => effectivePromptText.Length > 0 ? $"{curDoc}\n\n[Continue focusing on: {effectivePromptText}]" : curDoc,
            DocumentAiAction.FormatAsFullDocument => curDoc.Length > 0 && !DocumentAiTransformService.LooksLikeWritePrompt(curDoc)
                ? (effectivePromptText.Length > 0 ? $"{effectivePromptText}\n\n---\n{curDoc}" : curDoc)
                : (effectivePromptText.Length > 0 ? effectivePromptText : curDoc),
            _ => hasSel ? _docsAiInlineSelection : (curDoc.Length > 0 ? curDoc : effectivePromptText),
        };

        var replaceWholeDoc = action is DocumentAiAction.WriteFullDocument or DocumentAiAction.FormatAsFullDocument
                              || string.IsNullOrWhiteSpace(curDoc)
                              || (action != DocumentAiAction.ContinueWriting && DocumentAiTransformService.LooksLikeWritePrompt(curDoc));
        var replaceSelection = !replaceWholeDoc && hasSel &&
                               action is DocumentAiAction.Summarize or DocumentAiAction.Shorten or DocumentAiAction.Humanize or DocumentAiAction.Proofread;

        DocsAiInlineStatusText.Text = string.IsNullOrEmpty(loadedFileNotice)
            ? "Writing directly onto the Docs Pro page canvas…"
            : $"{loadedFileNotice} — writing directly onto the Docs Pro page canvas…";

        var sb = new System.Text.StringBuilder();
        var lastRenderTick = 0L;
        string? streamPrefix = replaceWholeDoc || replaceSelection || string.IsNullOrWhiteSpace(curDoc)
            ? null
            : curDoc.TrimEnd();

        try
        {
            var res = await DocumentAiTransformService.TransformWithProvidersAsync(
                _aiChatService,
                EnsureAiConfig(),
                action,
                inputForModel,
                styleLabel,
                chunk =>
                {
                    sb.Append(chunk);
                    var now = Environment.TickCount64;
                    if (now - lastRenderTick < 110) return;
                    lastRenderTick = now;
                    var partial = sb.ToString();
                    var combined = streamPrefix is not null ? $"{streamPrefix}\n\n{partial}" : partial;
                    DispatcherQueue.TryEnqueue(() =>
                    {
                        if (!_closing && _docsAiInlineStreaming)
                            StreamPreviewToDocsProCanvas(combined, chosenPreset);
                    });
                },
                (nextProv, nextModel, _) =>
                {
                    sb.Clear();
                    DispatcherQueue.TryEnqueue(() =>
                    {
                        if (!_closing)
                            DocsAiInlineStatusText.Text = $"Auto-switching → {nextProv.Name} · {nextModel}…";
                    });
                },
                token);

            var finalOut = res.OutputText;
            if (!string.IsNullOrWhiteSpace(finalOut))
            {
                if (streamPrefix is not null && !replaceWholeDoc && !replaceSelection)
                    ApplyAiGeneratedDocumentToDocsPro($"{streamPrefix}\n\n{finalOut}", chosenPreset, replaceDocument: true, replaceSelection: false);
                else
                    ApplyAiGeneratedDocumentToDocsPro(finalOut, chosenPreset, replaceDocument: replaceWholeDoc, replaceSelection: replaceSelection);

                DocsAiInlineUndoBtn.Visibility = Visibility.Visible;
                var prefix = string.IsNullOrEmpty(loadedFileNotice) ? "" : $"{loadedFileNotice} · ";
                DocsAiInlineStatusText.Text = $"Done ({res.ModeBadge}) · {prefix}Rendered natively onto Docs Pro page.";
                ShowMakawToast("Document written directly onto Docs Pro page");
            }
            else
            {
                StreamPreviewToDocsProCanvas(curDoc, null);
                DocsAiInlineStatusText.Text = string.IsNullOrWhiteSpace(res.Notes) ? "No text was generated." : res.Notes;
            }
        }
        catch (OperationCanceledException)
        {
            if (sb.Length > 0)
            {
                var partial = sb.ToString();
                if (streamPrefix is not null && !replaceWholeDoc && !replaceSelection)
                    ApplyAiGeneratedDocumentToDocsPro($"{streamPrefix}\n\n{partial}", chosenPreset, replaceDocument: true, replaceSelection: false);
                else
                    ApplyAiGeneratedDocumentToDocsPro(partial, chosenPreset, replaceDocument: replaceWholeDoc, replaceSelection: replaceSelection);
                DocsAiInlineUndoBtn.Visibility = Visibility.Visible;
                DocsAiInlineStatusText.Text = "Stopped — partial draft kept on page (Undo AI available).";
            }
            else
            {
                if (_docsAiPreStreamSnapshot is not null)
                    StreamPreviewToDocsProCanvas(_docsAiPreStreamSnapshot, null);
                DocsAiInlineStatusText.Text = "Cancelled.";
            }
        }
        finally
        {
            _docsAiInlineStreaming = false;
            DocsAiInlineGoBtn.IsEnabled = true;
            DocsAiInlineStopBtn.Visibility = Visibility.Collapsed;
            RefreshCommands();
        }
    }

    private async Task ShowDocumentAiTransformDialogAsync(DocumentAiAction? initialAction)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        if (_activeDocTool is not (ActiveDocTool.DocsStudio or ActiveDocTool.Text)) return;

        _modalDialogOpen = true;
        try
        {
            EnsureAppSettingsLoaded();
            var inDocsStudio = _activeDocTool == ActiveDocTool.DocsStudio;
            var fullDocText = inDocsStudio ? (DocsEditorBox.Text ?? "") : (TextDocEditor.Text ?? "");
            var activeSel = inDocsStudio ? GetActiveDocsSelection() : (TextDocEditor.SelectedText ?? "");
            var hasSelection = !string.IsNullOrWhiteSpace(activeSel);
            var rawSelStart = inDocsStudio ? DocsEditorBox.SelectionStart : TextDocEditor.SelectionStart;
            var rawSelLen = inDocsStudio ? DocsEditorBox.SelectionLength : TextDocEditor.SelectionLength;

            var initialPromptOrSource = hasSelection
                ? activeSel.Trim()
                : (DocumentAiTransformService.LooksLikeWritePrompt(fullDocText) ? fullDocText.Trim() : fullDocText);
            var autoDefaultAction = initialAction ?? (
                string.IsNullOrWhiteSpace(fullDocText) || DocumentAiTransformService.LooksLikeWritePrompt(initialPromptOrSource)
                    ? DocumentAiAction.WriteFullDocument
                    : DocumentAiAction.FormatAsFullDocument);

            var scopeLabel = new TextBlock
            {
                FontSize = 12,
                Text = hasSelection
                    ? $"Selected text ({activeSel.Length} chars) · Uses Docs Pro headers, headings, tables, quotes & footnotes"
                    : $"Document ({fullDocText.Length} chars) · Outputs native Docs Pro formatted structure",
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(scopeLabel, "DocAiScopeLabel");

            var actions = new[]
            {
                "Write Full Document",
                "Continue / Expand",
                "Rewrite & Format Full Doc",
                "Summarize",
                "Shorten",
                "Humanize",
                "Proofread",
            };
            var actionCombo = new ComboBox
            {
                ItemsSource = actions,
                SelectedIndex = Math.Clamp((int)autoDefaultAction, 0, actions.Length - 1),
                MinWidth = 210,
            };
            AutomationProperties.SetAutomationId(actionCombo, "DocAiActionCombo");

            var styles = new[]
            {
                "Standard Essay / Report",
                "APA 7th (Academic)",
                "MLA 9th",
                "Chicago",
                "IEEE (2-Column)",
                "University Cover Sheet",
                "Executive Brief",
            };
            var styleCombo = new ComboBox
            {
                ItemsSource = styles,
                SelectedIndex = _docsPageLayout.Preset switch
                {
                    DocScholarlyPreset.Apa7th => 1,
                    DocScholarlyPreset.Mla9 => 2,
                    DocScholarlyPreset.Chicago => 3,
                    DocScholarlyPreset.Ieee => 4,
                    DocScholarlyPreset.UniversityCover => 5,
                    _ => 0,
                },
                MinWidth = 175,
            };
            AutomationProperties.SetAutomationId(styleCombo, "DocAiStyleCombo");

            var runBtn = new Button
            {
                Content = "Generate",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"],
            };
            AutomationProperties.SetAutomationId(runBtn, "DocAiRunBtn");

            var modeBadge = new TextBlock
            {
                FontSize = 12,
                FontWeight = FontWeights.SemiBold,
                VerticalAlignment = VerticalAlignment.Center,
            };
            AutomationProperties.SetAutomationId(modeBadge, "DocAiModeBadge");

            var promptBox = new TextBox
            {
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                Height = 68,
                Text = initialPromptOrSource,
                Header = "Topic prompt or source text",
                PlaceholderText = "e.g., Write a full essay on issues with being independent",
            };
            AutomationProperties.SetAutomationId(promptBox, "DocAiPromptBox");

            var outputBox = new TextBox
            {
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                Height = 230,
                Header = "Generated Docs Pro document (editable before applying)",
                PlaceholderText = "Click Generate — Makaw AI will draft the full formatted document using headings, quotes, tables & footnotes…",
            };
            AutomationProperties.SetAutomationId(outputBox, "DocAiOutputBox");

            var notesLabel = new TextBlock
            {
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(notesLabel, "DocAiNotesLabel");

            var applyFullBtn = new Button
            {
                Content = "Apply to Document (Full Format)",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"],
                IsEnabled = false,
            };
            var replaceBtn = new Button { Content = hasSelection ? "Replace Selection" : "Replace All", IsEnabled = false };
            var insertBtn = new Button { Content = "Insert Below", IsEnabled = false };
            var copyBtn = new Button { Content = "Copy", IsEnabled = false };
            AutomationProperties.SetAutomationId(applyFullBtn, "DocAiApplyFullBtn");
            AutomationProperties.SetAutomationId(replaceBtn, "DocAiReplaceBtn");
            AutomationProperties.SetAutomationId(insertBtn, "DocAiInsertBtn");
            AutomationProperties.SetAutomationId(copyBtn, "DocAiCopyBtn");

            DocScholarlyPreset? ChosenPreset() => styleCombo.SelectedIndex switch
            {
                1 => DocScholarlyPreset.Apa7th,
                2 => DocScholarlyPreset.Mla9,
                3 => DocScholarlyPreset.Chicago,
                4 => DocScholarlyPreset.Ieee,
                5 => DocScholarlyPreset.UniversityCover,
                _ => null,
            };

            async Task ExecuteTransformAsync()
            {
                var action = (DocumentAiAction)Math.Clamp(actionCombo.SelectedIndex, 0, actions.Length - 1);
                var styleLabel = styles[Math.Clamp(styleCombo.SelectedIndex, 0, styles.Length - 1)];
                var inputText = promptBox.Text ?? "";
                runBtn.IsEnabled = false;
                modeBadge.Text = "Writing…";
                outputBox.Text = "";
                var sb = new System.Text.StringBuilder();
                try
                {
                    var res = await DocumentAiTransformService.TransformWithProvidersAsync(
                        _aiChatService,
                        EnsureAiConfig(),
                        action,
                        inputText,
                        styleLabel,
                        chunk =>
                        {
                            sb.Append(chunk);
                            var snapshot = sb.ToString();
                            DispatcherQueue.TryEnqueue(() =>
                            {
                                if (!_closing) outputBox.Text = snapshot;
                            });
                        },
                        (nextProv, nextModel, _) =>
                        {
                            sb.Clear();
                            DispatcherQueue.TryEnqueue(() =>
                            {
                                if (!_closing)
                                {
                                    outputBox.Text = "";
                                    modeBadge.Text = $"Switching → {nextProv.Name} · {nextModel}…";
                                }
                            });
                        },
                        _lifetime.Token);

                    if (!string.IsNullOrEmpty(res.OutputText)) outputBox.Text = res.OutputText;
                    modeBadge.Text = res.ModeBadge;
                    notesLabel.Text = res.Notes;
                    var hasOut = !string.IsNullOrWhiteSpace(outputBox.Text);
                    applyFullBtn.IsEnabled = hasOut;
                    replaceBtn.IsEnabled = hasOut;
                    insertBtn.IsEnabled = hasOut;
                    copyBtn.IsEnabled = hasOut;
                }
                catch (Exception ex) when (ex is OperationCanceledException or InvalidOperationException)
                {
                    modeBadge.Text = "Cancelled";
                }
                finally
                {
                    runBtn.IsEnabled = true;
                }
            }

            ContentDialog? dialog = null;

            runBtn.Click += async (_, _) => await ExecuteTransformAsync();

            void ApplyOutput(bool replaceDoc, bool replaceSel)
            {
                var text = outputBox.Text ?? "";
                if (string.IsNullOrWhiteSpace(text)) return;
                if (inDocsStudio)
                {
                    ApplyAiGeneratedDocumentToDocsPro(text, ChosenPreset(), replaceDoc, replaceSel);
                }
                else
                {
                    if (!replaceDoc && replaceSel && rawSelLen > 0 && rawSelStart + rawSelLen <= (TextDocEditor.Text ?? "").Length)
                    {
                        var cur = TextDocEditor.Text ?? "";
                        TextDocEditor.Text = string.Concat(cur.AsSpan(0, rawSelStart), text, cur.AsSpan(rawSelStart + rawSelLen));
                    }
                    else if (!replaceDoc && !replaceSel && !string.IsNullOrWhiteSpace(TextDocEditor.Text))
                    {
                        TextDocEditor.Text = $"{TextDocEditor.Text.TrimEnd()}\n\n{text}";
                    }
                    else
                    {
                        TextDocEditor.Text = text;
                    }
                }
                ShowMakawToast(replaceDoc ? "Applied full formatted document to Docs Pro" : "Inserted formatted AI content");
                dialog?.Hide();
            }

            applyFullBtn.Click += (_, _) => ApplyOutput(replaceDoc: true, replaceSel: false);
            replaceBtn.Click += (_, _) => ApplyOutput(replaceDoc: !hasSelection, replaceSel: hasSelection);
            insertBtn.Click += (_, _) => ApplyOutput(replaceDoc: false, replaceSel: false);

            copyBtn.Click += (_, _) =>
            {
                var pkg = new DataPackage();
                pkg.SetText(outputBox.Text ?? "");
                Clipboard.SetContent(pkg);
                ShowMakawToast("Copied AI result");
            };

            var topBar = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 8,
                Children = { actionCombo, styleCombo, runBtn },
            };
            var actionBar = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 8,
                Children = { applyFullBtn, replaceBtn, insertBtn, copyBtn },
            };
            var content = new StackPanel
            {
                Spacing = 10,
                MinWidth = 640,
                Children = { scopeLabel, topBar, modeBadge, promptBox, outputBox, notesLabel, actionBar },
            };

            dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Docs Pro AI Studio — Write · Format · Refine",
                Content = content,
                CloseButtonText = "Close",
            };
            AutomationProperties.SetAutomationId(dialog, "DocumentAiDialog");
            await dialog.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    // ==================== 4. WINDOWS NATIVE OCR STUDIO (WD-PARITY-OCR) ====================

    private async Task ShowWindowsOcrDialogAsync(bool allPdfPages = false, string? explicitImagePath = null)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var ocrStatus = new TextBlock
            {
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(ocrStatus, "OcrStatusLabel");

            var outputBox = new TextBox
            {
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                Height = 250,
                PlaceholderText = "Recognized OCR text will appear here…",
            };
            AutomationProperties.SetAutomationId(outputBox, "OcrOutputBox");

            var runCurrentBtn = new Button
            {
                Content = HasPdf ? "Run OCR (Current Page)" : "Run OCR (Active Image)",
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"],
            };
            var runAllBtn = new Button
            {
                Content = "OCR All PDF Pages",
                Visibility = HasPdf ? Visibility.Visible : Visibility.Collapsed,
            };
            var copyBtn = new Button { Content = "Copy Text", IsEnabled = false };
            var openDocsBtn = new Button { Content = "Open in Docs Studio", IsEnabled = false };
            var exportPdfBtn = new Button { Content = "Export Searchable PDF…", IsEnabled = false };
            AutomationProperties.SetAutomationId(runCurrentBtn, "OcrRunCurrentBtn");
            AutomationProperties.SetAutomationId(runAllBtn, "OcrRunAllBtn");
            AutomationProperties.SetAutomationId(copyBtn, "OcrCopyBtn");
            AutomationProperties.SetAutomationId(openDocsBtn, "OcrOpenInDocsBtn");
            AutomationProperties.SetAutomationId(exportPdfBtn, "OcrExportPdfBtn");

            var lastPages = new List<OcrPageResult>();

            async Task RunOcrAsync(bool fullPdf)
            {
                if (!WindowsOcrService.IsAvailable(out var lang))
                {
                    ocrStatus.Text = "Windows OCR engine is unavailable for current system languages.";
                    return;
                }

                runCurrentBtn.IsEnabled = false;
                runAllBtn.IsEnabled = false;
                try
                {
                    lastPages.Clear();
                    if (!string.IsNullOrEmpty(explicitImagePath))
                    {
                        ocrStatus.Text = $"Recognizing {Path.GetFileName(explicitImagePath)} ({lang})…";
                        lastPages.Add(await WindowsOcrService.RecognizeImageFileAsync(explicitImagePath, _lifetime.Token));
                    }
                    else if (_panel == ShellPanel.Gallery && _activePhoto is { } photo)
                    {
                        var fileName = Path.GetFileName(photo.Path);
                        if (!_photoEditState.IsIdentity && _photoSourcePixels is not null)
                        {
                            ocrStatus.Text = $"Recognizing edited view of {fileName} ({lang})…";
                            var editedBuf = await Task.Run(() => PhotoEditorEngine.ApplyEdits(_photoSourcePixels, _photoEditState), _lifetime.Token);
                            lastPages.Add(await WindowsOcrService.RecognizePixelBufferAsync(editedBuf, _lifetime.Token));
                        }
                        else
                        {
                            ocrStatus.Text = $"Recognizing {fileName} ({lang})…";
                            lastPages.Add(await WindowsOcrService.RecognizeImageFileAsync(photo.Path, _lifetime.Token));
                        }
                    }
                    else if (HasPdf && _reader.Current is { } current)
                    {
                        var startPage = fullPdf ? 1 : current.Page;
                        var endPage = fullPdf ? current.PageCount : current.Page;
                        ocrStatus.Text = $"Running Windows OCR ({lang}) on page(s) {startPage}..{endPage}…";
                        using var pdf = await PdfReader.OpenAsync(current.Source.Path, _lifetime.Token);
                        var ocrDone = false;
                        var progress = new Progress<(int Done, int Total)>(p =>
                        {
                            if (!ocrDone) ocrStatus.Text = $"OCR progress: {p.Done}/{p.Total} page(s) ({lang})…";
                        });
                        lastPages.AddRange(await WindowsOcrService.RecognizePdfPagesAsync(pdf, startPage, endPage, progress, _lifetime.Token));
                        ocrDone = true;
                    }
                    else
                    {
                        ocrStatus.Text = "Open a PDF page or Iris photo first to run OCR.";
                        return;
                    }

                    var combined = WindowsOcrService.CombinePagesText(lastPages);
                    outputBox.Text = string.IsNullOrWhiteSpace(combined) ? "(No recognizable text detected on page.)" : combined;
                    var hasText = !string.IsNullOrWhiteSpace(combined);
                    copyBtn.IsEnabled = hasText;
                    openDocsBtn.IsEnabled = hasText;
                    exportPdfBtn.IsEnabled = hasText;
                    var totalLines = lastPages.Sum(p => p.LineCount);
                    ocrStatus.Text = $"Completed Windows OCR ({lang}): {totalLines} line(s) across {lastPages.Count} page(s).";
                }
                catch (Exception ex) when (ex is ReaderException or IOException or InvalidOperationException or COMException)
                {
                    ocrStatus.Text = ex.Message;
                }
                finally
                {
                    runCurrentBtn.IsEnabled = true;
                    runAllBtn.IsEnabled = true;
                }
            }

            ContentDialog? dialog = null;

            runCurrentBtn.Click += async (_, _) => await RunOcrAsync(fullPdf: false);
            runAllBtn.Click += async (_, _) => await RunOcrAsync(fullPdf: true);

            copyBtn.Click += (_, _) =>
            {
                var pkg = new DataPackage();
                pkg.SetText(outputBox.Text ?? "");
                Clipboard.SetContent(pkg);
                ShowMakawToast("Copied OCR text to clipboard");
            };

            openDocsBtn.Click += (_, _) =>
            {
                var text = outputBox.Text ?? "";
                if (string.IsNullOrWhiteSpace(text)) return;
                var stem = HasPdf && _reader.Current is { } c
                    ? Path.GetFileNameWithoutExtension(c.Source.Path)
                    : _activePhoto is { } p ? Path.GetFileNameWithoutExtension(p.Path) : "OCR";
                dialog?.Hide();
                DisplayDocsStudio(null, $"{stem}-OCR.docx", $"# {stem} (OCR Extracted Text)\n\n{text}",
                    "OCR Extraction -> Docs Studio · Ready to edit or export");
            };

            exportPdfBtn.Click += async (_, _) =>
            {
                if (lastPages.Count == 0) return;
                var stem = HasPdf && _reader.Current is { } c
                    ? $"{Path.GetFileNameWithoutExtension(c.Source.Path)}-OCR"
                    : "OCR-Searchable";
                var folder = HasPdf && _reader.Current is { } rc
                    ? Path.GetDirectoryName(rc.Source.Path)
                    : Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
                Directory.CreateDirectory(folder ?? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments));
                var outPath = Path.Combine(folder!, $"{stem}.pdf");
                await Task.Run(() => WindowsOcrService.ExportSearchablePdf(outPath, stem, lastPages));
                ocrStatus.Text = $"Saved searchable OCR PDF: {outPath}";
                ShowMakawToast($"Saved {Path.GetFileName(outPath)}");
            };

            var btnRow = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 8,
                Children = { runCurrentBtn, runAllBtn, copyBtn, openDocsBtn, exportPdfBtn },
            };

            var content = new StackPanel
            {
                Spacing = 10,
                MinWidth = 600,
                Children = { ocrStatus, outputBox, btnRow },
            };

            dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Windows Native OCR",
                Content = content,
                CloseButtonText = "Close",
            };
            AutomationProperties.SetAutomationId(dialog, "WindowsOcrDialog");
            dialog.Opened += (_, _) => _ = RunOcrAsync(allPdfPages);
            await dialog.ShowAsync();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    // ==================== 5. CHANGE PRIVACY PIN DIALOG (WD-PARITY-PWGEN) ====================

    private Task ShowChangePrivacyPinDialogFlowAsync() =>
        Root.XamlRoot is { } root ? ShowChangePrivacyPinDialogAsync(root) : Task.CompletedTask;

    private async Task ShowChangePrivacyPinDialogAsync(XamlRoot root)
    {
        if (_modalDialogOpen || _closing || string.IsNullOrEmpty(_profilePath)) return;
        _modalDialogOpen = true;
        try
        {
            if (!PrivacyGateService.IsConfigured(_profilePath))
            {
                await EnsurePrivacyGateUnlockedInternalAsync("create a Privacy PIN", root);
                return;
            }

            var status = new TextBlock
            {
                Text = "Enter your current PIN and a new 4+ character PIN. Fresh PBKDF2-SHA256 salt will be generated.",
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(status, "ChangePinStatusLabel");

            var currentBox = new PasswordBox { Header = "Current PIN", PlaceholderText = "Enter current PIN" };
            var newBox = new PasswordBox { Header = "New PIN", PlaceholderText = "Enter new PIN (4+ chars)" };
            var confirmBox = new PasswordBox { Header = "Confirm New PIN", PlaceholderText = "Re-enter new PIN" };
            AutomationProperties.SetAutomationId(currentBox, "ChangePinCurrentBox");
            AutomationProperties.SetAutomationId(newBox, "ChangePinNewBox");
            AutomationProperties.SetAutomationId(confirmBox, "ChangePinConfirmBox");

            var changed = false;
            var dlg = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Change Privacy Gate PIN",
                Content = new StackPanel { Spacing = 10, MinWidth = 380, Children = { status, currentBox, newBox, confirmBox } },
                PrimaryButtonText = "Update PIN",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dlg, "ChangePrivacyPinDialog");
            dlg.PrimaryButtonClick += (_, args) =>
            {
                if (!string.Equals(newBox.Password.Trim(), confirmBox.Password.Trim(), StringComparison.Ordinal))
                {
                    status.Text = "New PIN entries do not match.";
                    args.Cancel = true;
                    return;
                }
                try
                {
                    PrivacyGateService.ChangePin(_profilePath, currentBox.Password, newBox.Password);
                    _privacySession.GrantUnlock(DateTimeOffset.UtcNow, _appSettings.PrivacyGateTimeoutSeconds);
                    changed = true;
                }
                catch (ReaderException ex)
                {
                    currentBox.Password = "";
                    status.Text = ex.Message;
                    args.Cancel = true;
                }
            };

            if (await dlg.ShowAsync() == ContentDialogResult.Primary && changed)
            {
                ShowMakawToast("Privacy Gate PIN updated");
                SetStatus("Privacy Gate PIN updated");
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }
}
