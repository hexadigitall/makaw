using System.Runtime.InteropServices;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private Control[] RegisterParityWave2Commands()
    {
        if (!_unified) return [];

        Add("OpenFolioTodos", () => _ = ShowFolioTodosDialogAsync(),
            () => _unified && CanWork && !_modalDialogOpen);
        Add("DocsNewApa7th", NewApa7thDocsDocument,
            () => _unified && CanWork && !_modalDialogOpen);
        Add("DocsExportApa7th", () => _ = ExportDocsStudioApa7thAsync(),
            () => _unified && _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocAiTransform", () => _ = ShowDocumentAiTransformDialogAsync(null),
            () => _unified && (_activeDocTool is ActiveDocTool.DocsStudio or ActiveDocTool.Text) && !_modalDialogOpen);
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
            PdfOcrPageButton
        ];
    }

    private void DisposeParityWave2Resources()
    {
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

    // ==================== 3. DOCUMENT AI TRANSFORMS (WD-PARITY-AITRANSFORM) ====================

    private async Task ShowDocumentAiTransformDialogAsync(DocumentAiAction? initialAction)
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        var editor = _activeDocTool switch
        {
            ActiveDocTool.DocsStudio => DocsEditorBox,
            ActiveDocTool.Text => TextDocEditor,
            _ => null,
        };
        if (editor is null) return;

        _modalDialogOpen = true;
        try
        {
            EnsureAppSettingsLoaded();
            var hasSelection = editor.SelectionLength > 0;
            var selStart = editor.SelectionStart;
            var selLen = editor.SelectionLength;
            var sourceText = hasSelection ? editor.SelectedText : (editor.Text ?? "");

            var scopeLabel = new TextBlock
            {
                FontSize = 12,
                Text = hasSelection
                    ? $"Scope: Selected text ({selLen} chars)"
                    : $"Scope: Full document ({sourceText.Length} chars)",
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(scopeLabel, "DocAiScopeLabel");

            var actions = new[] { "Summarize", "Shorten", "Humanize", "Proofread" };
            var actionCombo = new ComboBox
            {
                ItemsSource = actions,
                SelectedIndex = initialAction is { } ia ? (int)ia : 0,
                MinWidth = 150,
            };
            AutomationProperties.SetAutomationId(actionCombo, "DocAiActionCombo");

            var runBtn = new Button
            {
                Content = "Run Transform",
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

            var outputBox = new TextBox
            {
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                Height = 220,
                PlaceholderText = "Click Run Transform to generate or refine text…",
            };
            AutomationProperties.SetAutomationId(outputBox, "DocAiOutputBox");

            var notesLabel = new TextBlock
            {
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                Foreground = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
            };
            AutomationProperties.SetAutomationId(notesLabel, "DocAiNotesLabel");

            var replaceBtn = new Button { Content = hasSelection ? "Replace Selection" : "Replace Document", IsEnabled = false };
            var insertBtn = new Button { Content = "Insert Below", IsEnabled = false };
            var copyBtn = new Button { Content = "Copy Result", IsEnabled = false };
            AutomationProperties.SetAutomationId(replaceBtn, "DocAiReplaceBtn");
            AutomationProperties.SetAutomationId(insertBtn, "DocAiInsertBtn");
            AutomationProperties.SetAutomationId(copyBtn, "DocAiCopyBtn");

            async Task ExecuteTransformAsync()
            {
                var action = (DocumentAiAction)Math.Clamp(actionCombo.SelectedIndex, 0, 3);
                runBtn.IsEnabled = false;
                modeBadge.Text = "Running…";
                try
                {
                    var res = await DocumentAiTransformService.TransformAsync(
                        action,
                        sourceText,
                        _assistantSettings.EndpointUrl,
                        _assistantSettings.Model,
                        _assistantSettings.ApiKey,
                        _lifetime.Token);
                    outputBox.Text = res.OutputText;
                    modeBadge.Text = res.ModeBadge;
                    notesLabel.Text = res.Notes;
                    var hasOut = !string.IsNullOrWhiteSpace(res.OutputText);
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

            replaceBtn.Click += (_, _) =>
            {
                var replacement = outputBox.Text ?? "";
                if (string.IsNullOrWhiteSpace(replacement)) return;
                if (hasSelection && selStart + selLen <= (editor.Text ?? "").Length)
                {
                    var cur = editor.Text ?? "";
                    editor.Text = string.Concat(cur.AsSpan(0, selStart), replacement, cur.AsSpan(selStart + selLen));
                }
                else
                {
                    editor.Text = replacement;
                }
                ShowMakawToast("Applied AI transform to document");
                dialog?.Hide();
            };

            insertBtn.Click += (_, _) =>
            {
                var addition = outputBox.Text ?? "";
                if (string.IsNullOrWhiteSpace(addition)) return;
                var cur = editor.Text ?? "";
                editor.Text = string.IsNullOrEmpty(cur) ? addition : $"{cur.TrimEnd()}\n\n{addition}";
                ShowMakawToast("Inserted AI output below document");
                dialog?.Hide();
            };

            copyBtn.Click += (_, _) =>
            {
                var pkg = new DataPackage();
                pkg.SetText(outputBox.Text ?? "");
                Clipboard.SetContent(pkg);
                ShowMakawToast("Copied AI transform result");
            };

            var topBar = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 8,
                Children = { actionCombo, runBtn, modeBadge },
            };
            var actionBar = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 8,
                Children = { replaceBtn, insertBtn, copyBtn },
            };
            var content = new StackPanel
            {
                Spacing = 10,
                MinWidth = 560,
                Children = { scopeLabel, topBar, outputBox, notesLabel, actionBar },
            };

            dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Document AI Assistant (Summarize · Shorten · Humanize · Proofread)",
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
