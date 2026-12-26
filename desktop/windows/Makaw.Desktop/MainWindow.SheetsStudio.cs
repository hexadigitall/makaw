using System.Globalization;
using System.Runtime.InteropServices;
using Makaw.Desktop.Platform;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private const int SheetRowWindowSize = 100;
    private const int SheetColWindowSize = 32;

    private readonly DocumentUndoStack<SpreadsheetWorkbookSnapshot> _sheetUndo = new(80);
    private SpreadsheetWorkbook? _activeSpreadsheet;
    private string? _sheetFilePath;
    private int _activeSheetIndex;
    private int _selectedSheetRow = 1;
    private int _selectedSheetCol = 1;
    private int _sheetRowWindowStart = 1;
    private int _sheetColWindowStart = 1;
    private int _renderedSheetRowEnd;
    private int _renderedSheetColEnd;
    private bool _sheetDirty;
    private bool _sheetEditMode;
    private bool _sheetSyncingFormula;
    private string _sheetSearchQuery = "";
    private int _sheetsUntitledSeq;
    private readonly Dictionary<(int Row, int Col), Button> _sheetCellButtons = [];

    private Control[] RegisterSheetsStudioCommands()
    {
        if (!_unified) return [];

        Add("DocsNewSheet", () => _ = NewSpreadsheetDocumentAsync(empty: false), () => CanWork);
        Add("DocsNewBlankSheet", () => _ = NewSpreadsheetDocumentAsync(empty: true), () => CanWork);
        Add("SheetUndo", UndoSpreadsheet, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode && _sheetUndo.CanUndo, VirtualKey.Z);
        Add("SheetRedo", RedoSpreadsheet, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode && _sheetUndo.CanRedo, VirtualKey.Y);
        Add("SheetAddRow", AddSheetRow, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetDelRow", DeleteSheetRow, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is { Sheets.Count: > 0 } w && w.Sheets[_activeSheetIndex].RowCount > 1 && !_sheetEditMode);
        Add("SheetAddCol", AddSheetColumn, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetDelCol", DeleteSheetColumn, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is { Sheets.Count: > 0 } w && w.Sheets[_activeSheetIndex].ColumnCount > 1 && !_sheetEditMode);
        Add("SheetClearCell", ClearSelectedSheetCell, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetFillDown", FillDownSelectedSheetCell, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetToggleBold", ToggleSelectedCellBold, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetCycleFormat", CycleSelectedCellFormat, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetSortAsc", () => SortActiveSheet(ascending: true), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetSortDesc", () => SortActiveSheet(ascending: false), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetApplyFormula", ApplySheetFormulaBar, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetCancelFormula", CancelSheetFormulaEdit, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && _sheetEditMode);
        Add("SheetFnSum", () => InsertSheetFunctionTemplate("=SUM(B2:B4)"), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetFnAvg", () => InsertSheetFunctionTemplate("=AVERAGE(B2:B4)"), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetFnCount", () => InsertSheetFunctionTemplate("=COUNT(B2:B4)"), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetFnMin", () => InsertSheetFunctionTemplate("=MIN(B2:B4)"), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetFnMax", () => InsertSheetFunctionTemplate("=MAX(B2:B4)"), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetFnIf", () => InsertSheetFunctionTemplate("=IF(B2>0, \"Yes\", \"No\")"), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetRowsPrev", () => ShiftSheetWindow(-SheetRowWindowSize, 0), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && _sheetRowWindowStart > 1);
        Add("SheetRowsNext", () => ShiftSheetWindow(SheetRowWindowSize, 0), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is { Sheets.Count: > 0 } w && _renderedSheetRowEnd < w.Sheets[_activeSheetIndex].RowCount);
        Add("SheetColsPrev", () => ShiftSheetWindow(0, -SheetColWindowSize), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && _sheetColWindowStart > 1);
        Add("SheetColsNext", () => ShiftSheetWindow(0, SheetColWindowSize), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is { Sheets.Count: > 0 } w && _renderedSheetColEnd < w.Sheets[_activeSheetIndex].ColumnCount);
        Add("SheetAddTab", AddSheetTab, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetRenameTab", () => _ = RenameActiveSheetTabAsync(), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode && !_modalDialogOpen);
        Add("SheetDupTab", DuplicateActiveSheetTab, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetDelTab", DeleteActiveSheetTab, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is { Sheets.Count: > 1 } && !_sheetEditMode);
        Add("SheetSave", () => _ = SaveSpreadsheetAsync(saveAs: false), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null, VirtualKey.S);
        Add("SheetSaveAs", () => _ = SaveSpreadsheetAsync(saveAs: true), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null, VirtualKey.S, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        Add("SheetCopy", CopySelectedSheetCell, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetCut", () => { CopySelectedSheetCell(); ClearSelectedSheetCell(); }, () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetPaste", () => _ = PasteSheetClipboardAsync(), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null && !_sheetEditMode);
        Add("SheetPrint", () => _ = PrintSpreadsheetAsync(), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null, VirtualKey.P);
        Add("SheetExportCsv", () => _ = ExportSpreadsheetCsvAsync(), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetExportTsv", () => _ = ExportSpreadsheetTsvAsync(), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetExportOds", () => _ = ExportSpreadsheetOdsAsync(), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);
        Add("SheetExportPdf", () => _ = ExportSpreadsheetPdfAsync(), () => _activeDocTool == ActiveDocTool.SheetsStudio && _activeSpreadsheet is not null);

        SheetViewport.AddHandler(UIElement.PointerWheelChangedEvent, new PointerEventHandler(OnSheetViewportPointerWheelChanged), handledEventsToo: true);

        return
        [
            DocsNewSheetButton, SheetUndoButton, SheetRedoButton,
            SheetAddRowButton, SheetDelRowButton, SheetAddColButton, SheetDelColButton,
            SheetClearCellButton, SheetFillDownButton, SheetBoldButton, SheetFormatButton,
            SheetSortAscButton, SheetSortDescButton,
            SheetFnSumButton, SheetFnAvgButton, SheetFnCountButton, SheetFnMinButton, SheetFnMaxButton, SheetFnIfButton,
            SheetFormulaCancelButton, SheetFormulaApplyButton, SheetRowsPrevButton, SheetRowsNextButton, SheetColsPrevButton, SheetColsNextButton,
            SheetAddTabButton, SheetRenameTabButton, SheetDupTabButton, SheetDelTabButton,
            SheetSaveButton, SheetSaveAsButton, SheetExportCsvButton, SheetExportPdfButton
        ];
    }

    private async Task NewSpreadsheetDocumentAsync(bool empty = false)
    {
        if (!await ConfirmDiscardOrSaveActiveDocumentAsync("creating a new workbook")) return;
        var nextTitle = _activeDocTool == ActiveDocTool.SheetsStudio &&
                        ReaderTitle.Text.StartsWith("Untitled", StringComparison.OrdinalIgnoreCase)
            ? $"Untitled {_sheetsUntitledSeq = Math.Max(2, _sheetsUntitledSeq + 1)}.xlsx"
            : (_sheetsUntitledSeq = 1) == 1 ? "Untitled.xlsx" : "Untitled.xlsx";
        var wb = empty ? SpreadsheetWorkbook.CreateEmpty(nextTitle) : SpreadsheetWorkbook.CreateBlank(nextTitle);
        var label = empty ? "Blank Spreadsheet" : "New spreadsheet";
        DisplaySpreadsheetStudio(path: null, title: nextTitle, workbook: wb,
            statusNote: "Interactive Sheets Studio · Frozen Headers, 45+ Formulas, Row/Col/Sheet CRUD & Undo/Redo");
        ShowMakawToast($"{label} ({nextTitle})");
        SetStatus($"{label} created ({nextTitle})");
    }

    private void DisplaySpreadsheetStudio(string? path, string title, SpreadsheetWorkbook workbook, string statusNote)
    {
        UnloadCurrentDocumentResources(ActiveDocTool.SheetsStudio);
        HideAllDocumentViewports();
        _activeDocTool = ActiveDocTool.SheetsStudio;
        _activeSpreadsheet = workbook;
        _sheetFilePath = path;
        _activeExtraDocPath = path ?? "makaw-new://spreadsheet.xlsx";
        _activeSheetIndex = 0;
        _selectedSheetRow = 1;
        _selectedSheetCol = 1;
        _sheetRowWindowStart = 1;
        _sheetColWindowStart = 1;
        _sheetDirty = false;
        _sheetEditMode = false;
        _sheetSearchQuery = "";
        _sheetUndo.Clear();
        _showingDocsLibrary = false;

        SheetsRibbonBar.Visibility = Visibility.Visible;
        SheetsFormulaBar.Visibility = Visibility.Visible;
        SheetGridHost.Visibility = Visibility.Visible;
        DocxMode.Visibility = Visibility.Visible;
        DocxMode.Text = statusNote;
        SheetSearchInput.Text = "";
        SelectSheetsRibbonTab("Home", toggleCollapseIfSame: false);
        SetSheetEditMode(false);

        ReaderTitle.Text = title;
        RenderInteractiveSheet(0);

        ShowWorkspace(true);
        UpdateDocumentsViewMode();
        Title = $"{_shellTitle} — {title}";
        TitleBarContext.Text = "";
        UpdateUnifiedStatusBar();
    }

    private void PushSheetUndo()
    {
        if (_activeSpreadsheet is not { } wb) return;
        _sheetUndo.Push(wb.CaptureSnapshot(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol));
    }

    private void UndoSpreadsheet()
    {
        if (_activeSpreadsheet is not { } wb) return;
        var cur = wb.CaptureSnapshot(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol);
        if (!_sheetUndo.Undo(cur, out var prev)) return;
        (_activeSheetIndex, _selectedSheetRow, _selectedSheetCol) = wb.RestoreSnapshot(prev);
        _sheetDirty = true;
        RenderInteractiveSheet(_activeSheetIndex);
        RefreshCommands();
        SetStatus("Undid spreadsheet action");
    }

    private void RedoSpreadsheet()
    {
        if (_activeSpreadsheet is not { } wb) return;
        var cur = wb.CaptureSnapshot(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol);
        if (!_sheetUndo.Redo(cur, out var next)) return;
        (_activeSheetIndex, _selectedSheetRow, _selectedSheetCol) = wb.RestoreSnapshot(next);
        _sheetDirty = true;
        RenderInteractiveSheet(_activeSheetIndex);
        RefreshCommands();
        SetStatus("Redid spreadsheet action");
    }

    private void RenderInteractiveSheet(int sheetIndex)
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        _activeSheetIndex = Math.Clamp(sheetIndex, 0, wb.Sheets.Count - 1);

        SheetTabsStrip.Children.Clear();
        for (var i = 0; i < wb.Sheets.Count; i++)
        {
            var idx = i;
            var s = wb.Sheets[i];
            var flyout = new MenuFlyout();
            var renItem = new MenuFlyoutItem { Text = "Rename Sheet" };
            renItem.Click += (_, _) => { _activeSheetIndex = idx; _ = RenameActiveSheetTabAsync(); };
            var dupItem = new MenuFlyoutItem { Text = "Duplicate Sheet" };
            dupItem.Click += (_, _) => { _activeSheetIndex = idx; DuplicateActiveSheetTab(); };
            var delItem = new MenuFlyoutItem { Text = "Delete Sheet", IsEnabled = wb.Sheets.Count > 1 };
            delItem.Click += (_, _) => { _activeSheetIndex = idx; DeleteActiveSheetTab(); };
            flyout.Items.Add(renItem);
            flyout.Items.Add(dupItem);
            flyout.Items.Add(delItem);

            var btn = new ToggleButton
            {
                Content = s.Name,
                IsChecked = idx == _activeSheetIndex,
                ContextFlyout = flyout,
                Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawTitleSegmentStyle"],
            };
            AutomationProperties.SetAutomationId(btn, $"SheetTab{i}");
            btn.Click += (_, _) =>
            {
                _selectedSheetRow = 1;
                _selectedSheetCol = 1;
                _sheetRowWindowStart = 1;
                _sheetColWindowStart = 1;
                RenderInteractiveSheet(idx);
            };
            SheetTabsStrip.Children.Add(btn);
        }

        var sheet = wb.Sheets[_activeSheetIndex];
        _selectedSheetRow = Math.Clamp(_selectedSheetRow, 1, sheet.RowCount);
        _selectedSheetCol = Math.Clamp(_selectedSheetCol, 1, sheet.ColumnCount);

        RenderInteractiveGrid(sheet);
        SyncFormulaBar();
        UpdateSheetStats(sheet);
        RefreshCommands();
    }

    private void ShiftSheetWindow(int rowDelta, int colDelta)
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var sheet = wb.Sheets[_activeSheetIndex];
        _sheetRowWindowStart = Math.Clamp(_sheetRowWindowStart + rowDelta, 1, Math.Max(1, sheet.RowCount - SheetRowWindowSize + 1));
        _sheetColWindowStart = Math.Clamp(_sheetColWindowStart + colDelta, 1, Math.Max(1, sheet.ColumnCount - SheetColWindowSize + 1));
        RenderInteractiveGrid(sheet);
        SheetViewport.ChangeView(colDelta != 0 ? 0 : null, rowDelta != 0 ? 0 : null, null, disableAnimation: true);
        RefreshCommands();
    }

    private void RenderInteractiveGrid(SpreadsheetSheet sheet)
    {
        SheetColHeaderStrip.Children.Clear();
        SheetRowHeaderStrip.Children.Clear();
        SheetRowsPanel.Children.Clear();
        _sheetCellButtons.Clear();

        const double colWidth = 132;
        const double rowHeight = 32;

        _sheetRowWindowStart = Math.Clamp(_sheetRowWindowStart, 1, Math.Max(1, sheet.RowCount));
        _sheetColWindowStart = Math.Clamp(_sheetColWindowStart, 1, Math.Max(1, sheet.ColumnCount));
        _renderedSheetRowEnd = Math.Min(sheet.RowCount, _sheetRowWindowStart + SheetRowWindowSize - 1);
        _renderedSheetColEnd = Math.Min(sheet.ColumnCount, _sheetColWindowStart + SheetColWindowSize - 1);

        var needsPager = sheet.RowCount > SheetRowWindowSize || sheet.ColumnCount > SheetColWindowSize;
        SheetRangePagerPanel.Visibility = needsPager ? Visibility.Visible : Visibility.Collapsed;
        SheetRowsRangeLabel.Text = $"Rows {_sheetRowWindowStart}–{_renderedSheetRowEnd} / {sheet.RowCount}";
        SheetColsRangeLabel.Text = $"Cols {SpreadsheetWorkbook.ColumnName(_sheetColWindowStart)}–{SpreadsheetWorkbook.ColumnName(_renderedSheetColEnd)} / {sheet.ColumnCount} ({SpreadsheetWorkbook.ColumnName(sheet.ColumnCount)})";

        var headerBg = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"];
        var stripeBg = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawTableStripeBrush"];
        var borderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"];
        var accentBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawAccentBrush"];
        var tertiaryBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorTertiaryBrush"];
        var matchBg = new SolidColorBrush(Color.FromArgb(48, 59, 130, 246));

        // 1. Frozen Column Headers
        for (var c = _sheetColWindowStart; c <= _renderedSheetColEnd; c++)
        {
            var isCurCol = c == _selectedSheetCol;
            SheetColHeaderStrip.Children.Add(new Border
            {
                Width = colWidth,
                Height = 30,
                Background = headerBg,
                BorderBrush = isCurCol ? accentBrush : borderBrush,
                BorderThickness = isCurCol ? new Thickness(1, 0, 1, 2) : new Thickness(0, 0, 1, 1),
                Child = new TextBlock
                {
                    Text = SpreadsheetWorkbook.ColumnName(c),
                    FontWeight = FontWeights.SemiBold,
                    FontSize = 12,
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center,
                },
            });
        }

        // 2. Frozen Row Headers + 2D Data Rows
        for (var r = _sheetRowWindowStart; r <= _renderedSheetRowEnd; r++)
        {
            var isCurRow = r == _selectedSheetRow;
            SheetRowHeaderStrip.Children.Add(new Border
            {
                Width = 52,
                Height = rowHeight,
                Background = headerBg,
                BorderBrush = isCurRow ? accentBrush : borderBrush,
                BorderThickness = isCurRow ? new Thickness(0, 0, 2, 1) : new Thickness(0, 0, 1, 1),
                Child = new TextBlock
                {
                    Text = r.ToString(CultureInfo.InvariantCulture),
                    FontSize = 11.5,
                    FontWeight = isCurRow ? FontWeights.SemiBold : FontWeights.Normal,
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center,
                    Foreground = tertiaryBrush,
                },
            });

            var rowGrid = new Grid
            {
                Height = rowHeight,
                Background = r % 2 == 0 ? stripeBg : null,
                BorderBrush = borderBrush,
                BorderThickness = new Thickness(0, 0, 0, 1),
            };

            var colOffset = 0;
            for (var c = _sheetColWindowStart; c <= _renderedSheetColEnd; c++, colOffset++)
            {
                rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(colWidth) });
                var disp = sheet.GetFormattedDisplay(r, c);
                var style = sheet.GetStyle(r, c);
                var isSelected = r == _selectedSheetRow && c == _selectedSheetCol;
                var isMatch = _sheetSearchQuery.Length > 0 && disp.Contains(_sheetSearchQuery, StringComparison.OrdinalIgnoreCase);

                var cellR = r;
                var cellC = c;
                var isNum = double.TryParse(sheet.GetDisplay(r, c), NumberStyles.Any, CultureInfo.InvariantCulture, out _);

                var cellBtn = new Button
                {
                    HorizontalAlignment = HorizontalAlignment.Stretch,
                    VerticalAlignment = VerticalAlignment.Stretch,
                    HorizontalContentAlignment = isNum ? HorizontalAlignment.Right : HorizontalAlignment.Left,
                    Padding = new Thickness(8, 3, 8, 3),
                    CornerRadius = new CornerRadius(0),
                    Background = isMatch ? matchBg : new SolidColorBrush(Color.FromArgb(0, 0, 0, 0)),
                    BorderBrush = isSelected ? accentBrush : borderBrush,
                    BorderThickness = isSelected ? new Thickness(2) : new Thickness(0, 0, 1, 0),
                    Content = new TextBlock
                    {
                        Text = disp,
                        FontWeight = (r == 1 || style.Bold) ? FontWeights.SemiBold : FontWeights.Normal,
                        FontSize = 12.5,
                        TextTrimming = TextTrimming.CharacterEllipsis,
                    },
                };
                AutomationProperties.SetAutomationId(cellBtn, $"SheetCell_{SpreadsheetWorkbook.ColumnName(c)}{r}");
                cellBtn.Click += (_, _) =>
                {
                    SelectSheetCell(cellR, cellC, focusFormulaBar: true);
                };
                cellBtn.DoubleTapped += (_, _) =>
                {
                    SheetFormulaInput.Focus(FocusState.Programmatic);
                    SheetFormulaInput.SelectAll();
                };
                Grid.SetColumn(cellBtn, colOffset);
                rowGrid.Children.Add(cellBtn);
                _sheetCellButtons[(r, c)] = cellBtn;
            }

            SheetRowsPanel.Children.Add(rowGrid);
        }
    }

    private void OnSheetViewportViewChanged(object? sender, ScrollViewerViewChangedEventArgs args)
    {
        SheetColHeaderScroller.ChangeView(SheetViewport.HorizontalOffset, null, null, disableAnimation: true);
        SheetRowHeaderScroller.ChangeView(null, SheetViewport.VerticalOffset, null, disableAnimation: true);
    }

    private void OnSheetViewportPointerWheelChanged(object sender, PointerRoutedEventArgs e)
    {
        if (_activeDocTool != ActiveDocTool.SheetsStudio || _activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var sheet = wb.Sheets[_activeSheetIndex];
        var props = e.GetCurrentPoint(SheetViewport).Properties;
        var delta = props.MouseWheelDelta;
        if (delta == 0) return;

        var shiftDown = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
        if (props.IsHorizontalMouseWheel || shiftDown)
        {
            var panRight = props.IsHorizontalMouseWheel ? delta > 0 : delta < 0;
            if (panRight && SheetViewport.HorizontalOffset >= SheetViewport.ScrollableWidth - 2.0
                && _renderedSheetColEnd < sheet.ColumnCount && TryConsumeSeamlessTurn(260))
            {
                ShiftSheetWindow(0, SheetColWindowSize);
                e.Handled = true;
            }
            else if (!panRight && SheetViewport.HorizontalOffset <= 2.0
                && _sheetColWindowStart > 1 && TryConsumeSeamlessTurn(260))
            {
                ShiftSheetWindow(0, -SheetColWindowSize);
                DispatcherQueue.TryEnqueue(() =>
                {
                    SheetViewport.UpdateLayout();
                    SheetViewport.ChangeView(SheetViewport.ScrollableWidth, null, null, disableAnimation: true);
                });
                e.Handled = true;
            }
            return;
        }

        if (delta < 0 && SheetViewport.VerticalOffset >= SheetViewport.ScrollableHeight - 2.0
            && _renderedSheetRowEnd < sheet.RowCount && TryConsumeSeamlessTurn(260))
        {
            ShiftSheetWindow(SheetRowWindowSize, 0);
            e.Handled = true;
        }
        else if (delta > 0 && SheetViewport.VerticalOffset <= 2.0
            && _sheetRowWindowStart > 1 && TryConsumeSeamlessTurn(260))
        {
            ShiftSheetWindow(-SheetRowWindowSize, 0);
            DispatcherQueue.TryEnqueue(() =>
            {
                SheetViewport.UpdateLayout();
                SheetViewport.ChangeView(null, SheetViewport.ScrollableHeight, null, disableAnimation: true);
            });
            e.Handled = true;
        }
    }

    private void SelectSheetCell(int row, int col, bool focusFormulaBar = false, bool scrollIntoView = false)
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var sheet = wb.Sheets[_activeSheetIndex];
        var nextR = Math.Clamp(row, 1, sheet.RowCount);
        var nextC = Math.Clamp(col, 1, sheet.ColumnCount);

        var borderBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"];
        var accentBrush = (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawAccentBrush"];

        if (_sheetCellButtons.TryGetValue((_selectedSheetRow, _selectedSheetCol), out var oldBtn))
        {
            oldBtn.BorderBrush = borderBrush;
            oldBtn.BorderThickness = new Thickness(0, 0, 1, 0);
        }

        _selectedSheetRow = nextR;
        _selectedSheetCol = nextC;

        // Dynamically shift viewport window when selecting a cell outside the currently rendered block
        if (_selectedSheetRow < _sheetRowWindowStart || _selectedSheetRow > _renderedSheetRowEnd ||
            _selectedSheetCol < _sheetColWindowStart || _selectedSheetCol > _renderedSheetColEnd)
        {
            _sheetRowWindowStart = ((_selectedSheetRow - 1) / SheetRowWindowSize) * SheetRowWindowSize + 1;
            _sheetColWindowStart = ((_selectedSheetCol - 1) / SheetColWindowSize) * SheetColWindowSize + 1;
            RenderInteractiveGrid(sheet);
            RefreshCommands();
        }

        if (_sheetCellButtons.TryGetValue((_selectedSheetRow, _selectedSheetCol), out var newBtn))
        {
            newBtn.BorderBrush = accentBrush;
            newBtn.BorderThickness = new Thickness(2);
            if (scrollIntoView) newBtn.StartBringIntoView();
        }

        SetSheetEditMode(false);
        SyncFormulaBar();
        if (focusFormulaBar)
        {
            SheetFormulaInput.Focus(FocusState.Programmatic);
            SheetFormulaInput.SelectAll();
        }
    }

    private void SyncFormulaBar()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var sheet = wb.Sheets[_activeSheetIndex];
        SheetCellAddressBox.Text = $"{SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow}";
        _sheetSyncingFormula = true;
        SheetFormulaInput.Text = sheet.GetRaw(_selectedSheetRow, _selectedSheetCol);
        _sheetSyncingFormula = false;
        var style = sheet.GetStyle(_selectedSheetRow, _selectedSheetCol);
        SheetBoldButton.IsChecked = style.Bold;
        SheetFormatButton.Content = style.NumberFormat switch
        {
            SheetNumberFormat.Currency => "Fmt: $",
            SheetNumberFormat.Percent => "Fmt: %",
            SheetNumberFormat.Fixed2 => "Fmt: 0.00",
            _ => "Fmt: Gen",
        };
    }

    private void SetSheetEditMode(bool editing)
    {
        _sheetEditMode = editing;
        var text = editing ? "EDIT" : "READY";
        SheetEditModePill.Text = text;
        SheetModeBadge.Text = text;
        SheetEditModePill.Foreground = editing
            ? (Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawAccentBrush"]
            : (Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorTertiaryBrush"];
        RefreshCommands();
    }

    private void EnterSheetEditMode()
    {
        if (_activeDocTool != ActiveDocTool.SheetsStudio || _activeSpreadsheet is null) return;
        SetSheetEditMode(true);
        SheetFormulaInput.Focus(FocusState.Programmatic);
        SheetFormulaInput.Select(SheetFormulaInput.Text.Length, 0);
    }

    private void CancelSheetFormulaEdit()
    {
        SetSheetEditMode(false);
        SyncFormulaBar();
        SetStatus($"Cancelled edit on {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow}");
    }

    private void InsertSheetFunctionTemplate(string template)
    {
        if (_activeDocTool != ActiveDocTool.SheetsStudio || _activeSpreadsheet is null) return;
        _sheetSyncingFormula = true;
        SheetFormulaInput.Text = template;
        _sheetSyncingFormula = false;
        SetSheetEditMode(true);
        SheetFormulaInput.Focus(FocusState.Programmatic);
        SheetFormulaInput.Select(Math.Min(1, template.Length), Math.Max(0, template.Length - 1));
    }

    private void OnSheetFormulaTextChanged(object sender, TextChangedEventArgs args)
    {
        if (!_initialized || _sheetSyncingFormula || _activeDocTool != ActiveDocTool.SheetsStudio || _activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        if (SheetFormulaInput.FocusState == FocusState.Unfocused) return;
        var raw = wb.Sheets[_activeSheetIndex].GetRaw(_selectedSheetRow, _selectedSheetCol);
        var editing = (SheetFormulaInput.Text ?? "") != raw;
        if (editing != _sheetEditMode) SetSheetEditMode(editing);
    }

    private void UpdateSheetStats(SpreadsheetSheet sheet)
    {
        var nonEmpty = sheet.RawInputs.Count;
        var stats = SpreadsheetWorkbook.ComputeStats(sheet, 1, 1, sheet.RowCount, sheet.ColumnCount);
        var dirtyTag = _sheetDirty ? " · ● Unsaved" : "";
        SheetStatsLabel.Text = stats.NumericCount > 0
            ? $"{nonEmpty} cells · Sum: {Math.Round(stats.Sum, 4)} · Avg: {Math.Round(stats.Average, 2)}{dirtyTag}"
            : $"{nonEmpty} cells{dirtyTag}";
        PageStatus.Text = $"{_activeSpreadsheet!.Sheets.Count} sheet(s) · {sheet.RowCount} × {sheet.ColumnCount}";
    }

    private void OnSheetFormulaKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter)
        {
            ApplySheetFormulaBar();
            SelectSheetCell(_selectedSheetRow + 1, _selectedSheetCol, focusFormulaBar: false, scrollIntoView: true);
            args.Handled = true;
        }
        else if (args.Key == VirtualKey.Tab)
        {
            ApplySheetFormulaBar();
            SelectSheetCell(_selectedSheetRow, _selectedSheetCol + 1, focusFormulaBar: true, scrollIntoView: true);
            args.Handled = true;
        }
    }

    private void OnSheetAddressKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key != VirtualKey.Enter || _activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        if (SpreadsheetWorkbook.TryParseAddress(SheetCellAddressBox.Text, out var r, out var c))
        {
            var s = wb.Sheets[_activeSheetIndex];
            if (r > s.RowCount) s.RowCount = Math.Min(5000, r);
            if (c > s.ColumnCount) s.ColumnCount = Math.Min(200, c);
            if (r < _sheetRowWindowStart || r > _renderedSheetRowEnd || c < _sheetColWindowStart || c > _renderedSheetColEnd)
            {
                _sheetRowWindowStart = ((r - 1) / SheetRowWindowSize) * SheetRowWindowSize + 1;
                _sheetColWindowStart = ((c - 1) / SheetColWindowSize) * SheetColWindowSize + 1;
                RenderInteractiveGrid(s);
            }
            SelectSheetCell(r, c, focusFormulaBar: true, scrollIntoView: true);
            SetStatus($"Selected {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow}");
        }
        else
        {
            SyncFormulaBar();
        }
        args.Handled = true;
    }

    private void OnSheetGridKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (_activeDocTool != ActiveDocTool.SheetsStudio || _activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        if (KeyIsDown(VirtualKey.Control) && !KeyIsDown(VirtualKey.Menu))
        {
            if (args.Key == VirtualKey.C)
            {
                CopySelectedSheetCell();
                args.Handled = true;
                return;
            }
            if (args.Key == VirtualKey.V)
            {
                _ = PasteSheetClipboardAsync();
                args.Handled = true;
                return;
            }
        }
        var handled = true;
        switch (args.Key)
        {
            case VirtualKey.Up: SelectSheetCell(_selectedSheetRow - 1, _selectedSheetCol, scrollIntoView: true); break;
            case VirtualKey.Down: SelectSheetCell(_selectedSheetRow + 1, _selectedSheetCol, scrollIntoView: true); break;
            case VirtualKey.Left: SelectSheetCell(_selectedSheetRow, _selectedSheetCol - 1, scrollIntoView: true); break;
            case VirtualKey.Right: SelectSheetCell(_selectedSheetRow, _selectedSheetCol + 1, scrollIntoView: true); break;
            case VirtualKey.Delete: ClearSelectedSheetCell(); break;
            case VirtualKey.Enter: SheetFormulaInput.Focus(FocusState.Programmatic); SheetFormulaInput.SelectAll(); break;
            default: handled = false; break;
        }
        if (handled) args.Handled = true;
    }

    private void CopySelectedSheetCell()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        try
        {
            var pkg = new DataPackage();
            pkg.SetText(wb.Sheets[_activeSheetIndex].GetRaw(_selectedSheetRow, _selectedSheetCol));
            Clipboard.SetContent(pkg);
            SetStatus($"Copied {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow}");
        }
        catch { }
    }

    private async Task PasteSheetClipboardAsync()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        try
        {
            var view = Clipboard.GetContent();
            if (!view.Contains(StandardDataFormats.Text)) return;
            var text = await view.GetTextAsync();
            if (text is null) return;
            var firstCell = text.Split('\n')[0].Split('\t')[0].TrimEnd('\r');
            PushSheetUndo();
            wb.SetCell(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol, firstCell);
            _sheetDirty = true;
            var sheet = wb.Sheets[_activeSheetIndex];
            RenderInteractiveGrid(sheet);
            SyncFormulaBar();
            UpdateSheetStats(sheet);
            RefreshCommands();
            SetStatus($"Pasted into {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow}");
        }
        catch { }
    }

    private void ApplySheetFormulaBar()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var sheet = wb.Sheets[_activeSheetIndex];
        var nextRaw = SheetFormulaInput.Text ?? "";
        SetSheetEditMode(false);
        if (sheet.GetRaw(_selectedSheetRow, _selectedSheetCol) == nextRaw) return;
        PushSheetUndo();
        wb.SetCell(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol, nextRaw);
        _sheetDirty = true;
        RenderInteractiveGrid(sheet);
        UpdateSheetStats(sheet);
        RefreshCommands();
        SetStatus($"Updated {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow} = {sheet.GetFormattedDisplay(_selectedSheetRow, _selectedSheetCol)}");
    }

    private void OnSheetSearchChanged(object sender, TextChangedEventArgs args)
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        _sheetSearchQuery = SheetSearchInput.Text.Trim();
        RenderInteractiveGrid(wb.Sheets[_activeSheetIndex]);
    }

    private void AddSheetRow()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        PushSheetUndo();
        var sheet = wb.Sheets[_activeSheetIndex];
        wb.InsertRow(_activeSheetIndex, sheet.RowCount + 1);
        _sheetDirty = true;
        RenderInteractiveGrid(sheet);
        UpdateSheetStats(sheet);
        RefreshCommands();
        SetStatus($"Inserted row (now {sheet.RowCount} rows)");
    }

    private void DeleteSheetRow()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var sheet = wb.Sheets[_activeSheetIndex];
        if (sheet.RowCount <= 1) return;
        PushSheetUndo();
        wb.DeleteRow(_activeSheetIndex, _selectedSheetRow);
        _selectedSheetRow = Math.Clamp(_selectedSheetRow, 1, sheet.RowCount);
        _sheetDirty = true;
        RenderInteractiveGrid(sheet);
        SyncFormulaBar();
        UpdateSheetStats(sheet);
        RefreshCommands();
        SetStatus($"Deleted row (now {sheet.RowCount} rows)");
    }

    private void AddSheetColumn()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        PushSheetUndo();
        var sheet = wb.Sheets[_activeSheetIndex];
        wb.InsertColumn(_activeSheetIndex, sheet.ColumnCount + 1);
        _sheetDirty = true;
        RenderInteractiveGrid(sheet);
        UpdateSheetStats(sheet);
        RefreshCommands();
        SetStatus($"Added column {SpreadsheetWorkbook.ColumnName(sheet.ColumnCount)}");
    }

    private void DeleteSheetColumn()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var sheet = wb.Sheets[_activeSheetIndex];
        if (sheet.ColumnCount <= 1) return;
        PushSheetUndo();
        wb.DeleteColumn(_activeSheetIndex, _selectedSheetCol);
        _selectedSheetCol = Math.Clamp(_selectedSheetCol, 1, sheet.ColumnCount);
        _sheetDirty = true;
        RenderInteractiveGrid(sheet);
        SyncFormulaBar();
        UpdateSheetStats(sheet);
        RefreshCommands();
        SetStatus($"Deleted column (now {sheet.ColumnCount} cols)");
    }

    private void ClearSelectedSheetCell()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        PushSheetUndo();
        wb.SetCell(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol, "");
        _sheetDirty = true;
        var sheet = wb.Sheets[_activeSheetIndex];
        RenderInteractiveGrid(sheet);
        SyncFormulaBar();
        UpdateSheetStats(sheet);
        RefreshCommands();
        SetStatus($"Cleared {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow}");
    }

    private void FillDownSelectedSheetCell()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var sheet = wb.Sheets[_activeSheetIndex];
        var maxRow = Math.Max(_selectedSheetRow + 1, sheet.RawInputs.Keys.Select(k => k.Row).DefaultIfEmpty(_selectedSheetRow).Max());
        PushSheetUndo();
        wb.FillDown(_activeSheetIndex, _selectedSheetRow, maxRow, _selectedSheetCol);
        _sheetDirty = true;
        RenderInteractiveGrid(sheet);
        UpdateSheetStats(sheet);
        RefreshCommands();
        SetStatus($"Filled {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)}{_selectedSheetRow} down to row {Math.Min(maxRow, sheet.RowCount)}");
    }

    private void ToggleSelectedCellBold()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        PushSheetUndo();
        wb.ToggleCellBold(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol);
        _sheetDirty = true;
        RenderInteractiveGrid(wb.Sheets[_activeSheetIndex]);
        RefreshCommands();
    }

    private void CycleSelectedCellFormat()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        PushSheetUndo();
        var fmt = wb.CycleCellNumberFormat(_activeSheetIndex, _selectedSheetRow, _selectedSheetCol);
        _sheetDirty = true;
        RenderInteractiveGrid(wb.Sheets[_activeSheetIndex]);
        SyncFormulaBar();
        RefreshCommands();
        SetStatus($"Format set to {fmt}");
    }

    private void SortActiveSheet(bool ascending)
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        PushSheetUndo();
        wb.SortSheetByColumn(_activeSheetIndex, _selectedSheetCol, ascending);
        _sheetDirty = true;
        var sheet = wb.Sheets[_activeSheetIndex];
        RenderInteractiveGrid(sheet);
        SyncFormulaBar();
        UpdateSheetStats(sheet);
        RefreshCommands();
        SetStatus($"Sorted by column {SpreadsheetWorkbook.ColumnName(_selectedSheetCol)} ({(ascending ? "A→Z" : "Z→A")})");
    }

    private void AddSheetTab()
    {
        if (_activeSpreadsheet is not { } wb) return;
        PushSheetUndo();
        var nextNum = wb.Sheets.Count + 1;
        var name = $"Sheet{nextNum}";
        while (wb.Sheets.Any(s => s.Name.Equals(name, StringComparison.OrdinalIgnoreCase))) name = $"Sheet{++nextNum}";
        wb.Sheets.Add(new SpreadsheetSheet(name, 25, 10));
        _sheetDirty = true;
        RenderInteractiveSheet(wb.Sheets.Count - 1);
    }

    private async Task RenameActiveSheetTabAsync()
    {
        if (_modalDialogOpen || _closing || _activeSpreadsheet is not { Sheets.Count: > 0 } wb || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var curName = wb.Sheets[_activeSheetIndex].Name;
            var box = new TextBox { Text = curName, Header = "Sheet Tab Name", MaxLength = 31 };
            box.SelectAll();
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Rename Sheet",
                Content = box,
                PrimaryButtonText = "Rename",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            if (await dialog.ShowAsync() == ContentDialogResult.Primary)
            {
                PushSheetUndo();
                if (wb.RenameSheet(_activeSheetIndex, box.Text))
                {
                    _sheetDirty = true;
                    RenderInteractiveSheet(_activeSheetIndex);
                    SetStatus($"Renamed sheet to {wb.Sheets[_activeSheetIndex].Name}");
                }
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally { _modalDialogOpen = false; }
    }

    private void DuplicateActiveSheetTab()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        PushSheetUndo();
        var nextIdx = wb.DuplicateSheet(_activeSheetIndex);
        _sheetDirty = true;
        RenderInteractiveSheet(nextIdx);
        SetStatus($"Duplicated sheet: {wb.Sheets[nextIdx].Name}");
    }

    private void DeleteActiveSheetTab()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 1 } wb) return;
        PushSheetUndo();
        var removed = wb.Sheets[_activeSheetIndex].Name;
        if (wb.DeleteSheet(_activeSheetIndex))
        {
            _activeSheetIndex = Math.Clamp(_activeSheetIndex, 0, wb.Sheets.Count - 1);
            _sheetDirty = true;
            RenderInteractiveSheet(_activeSheetIndex);
            SetStatus($"Deleted sheet {removed}");
        }
    }

    private async Task SaveSpreadsheetAsync(bool saveAs)
    {
        if (_activeSpreadsheet is not { } wb) return;
        var target = _sheetFilePath;
        var curExt = string.IsNullOrEmpty(target) ? ".xlsx" : Path.GetExtension(target).ToLowerInvariant();
        var supportsInPlaceSave = curExt is ".xlsx" or ".ods" or ".fods" or ".csv" or ".tsv" or ".dif" or ".slk" or ".sylk" or ".gnumeric";

        if (saveAs || string.IsNullOrEmpty(target) || !supportsInPlaceSave)
        {
            var baseName = string.IsNullOrEmpty(target) ? "Spreadsheet" : Path.GetFileNameWithoutExtension(target);
            target = await DocumentPicker.PickSaveFileWithChoicesAsync(
                AppWindow.Id,
                baseName,
                [
                    ("Excel Workbook (.xlsx)", ".xlsx"),
                    ("OpenDocument Spreadsheet (.ods)", ".ods"),
                    ("Flat OpenDocument Sheet (.fods)", ".fods"),
                    ("CSV (Comma-delimited)", ".csv"),
                    ("TSV (Tab-delimited)", ".tsv"),
                    ("PDF Workbook (.pdf)", ".pdf"),
                    ("VisiCalc DIF (.dif)", ".dif"),
                    ("SYLK (.slk)", ".slk"),
                    ("Gnumeric Workbook (.gnumeric)", ".gnumeric"),
                ],
                _lifetime.Token);
            if (string.IsNullOrEmpty(target)) return;
        }

        var outExt = Path.GetExtension(target).ToLowerInvariant();
        var activeSheet = wb.Sheets[_activeSheetIndex];
        if (outExt == ".pdf")
        {
            var pdfName = Path.GetFileNameWithoutExtension(target);
            var blocks = SpreadsheetWorkbook.ExportPdfBlocks(activeSheet);
            await Task.Run(() => SimplePdfExporter.ExportDocumentPdf(target, pdfName, blocks));
            ShowMakawToast($"Exported PDF: {Path.GetFileName(target)}");
            SetStatus($"Exported PDF: {Path.GetFileName(target)}");
            return;
        }
        await Task.Run(() =>
        {
            switch (outExt)
            {
                case ".ods": OdfDocumentService.SaveOds(target, wb, isTemplate: false); break;
                case ".ots": OdfDocumentService.SaveOds(target, wb, isTemplate: true); break;
                case ".fods": OdfDocumentService.SaveFods(target, wb); break;
                case ".csv": XlsxWorkbookWriter.ExportCsv(target, activeSheet); break;
                case ".tsv": CoreOfficeFormatsService.ExportTsv(target, activeSheet); break;
                case ".dif": CoreOfficeFormatsService.SaveDif(target, activeSheet); break;
                case ".slk":
                case ".sylk": CoreOfficeFormatsService.SaveSylk(target, activeSheet); break;
                case ".gnumeric": CoreOfficeFormatsService.SaveGnumeric(target, wb); break;
                default: XlsxWorkbookWriter.SaveXlsx(target, wb); break;
            }
        });
        _sheetFilePath = target;
        _activeExtraDocPath = target;
        _sheetDirty = false;
        var name = Path.GetFileName(target);
        wb.FileName = name;
        ReaderTitle.Text = name;
        Title = $"{_shellTitle} — {name}";
        UpdateSheetStats(wb.Sheets[_activeSheetIndex]);
        SetStatus($"Saved {name}");
    }

    private async Task ExportSpreadsheetTsvAsync()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var baseName = Path.GetFileNameWithoutExtension(_sheetFilePath ?? wb.FileName);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "TSV (Tab-delimited)", ".tsv", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;
        var sheet = wb.Sheets[_activeSheetIndex];
        await Task.Run(() => CoreOfficeFormatsService.ExportTsv(target, sheet));
        SetStatus($"Exported TSV: {Path.GetFileName(target)}");
    }

    private async Task ExportSpreadsheetOdsAsync()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var baseName = Path.GetFileNameWithoutExtension(_sheetFilePath ?? wb.FileName);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "OpenDocument Spreadsheet (.ods)", ".ods", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;
        await Task.Run(() => OdfDocumentService.SaveOds(target, wb, isTemplate: false));
        SetStatus($"Exported ODS: {Path.GetFileName(target)}");
    }

    private async Task ExportSpreadsheetCsvAsync()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var baseName = Path.GetFileNameWithoutExtension(_sheetFilePath ?? wb.FileName);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "CSV (Comma-delimited)", ".csv", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        var sheet = wb.Sheets[_activeSheetIndex];
        await Task.Run(() => XlsxWorkbookWriter.ExportCsv(target, sheet));
        SetStatus($"Exported CSV: {Path.GetFileName(target)}");
    }

    private async Task PrintSpreadsheetAsync()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var baseName = Path.GetFileNameWithoutExtension(_sheetFilePath ?? wb.FileName);
        var tmpPdf = Path.Combine(Path.GetTempPath(), $"MakawPrint-{Guid.NewGuid():N}.pdf");
        var blocks = SpreadsheetWorkbook.ExportPdfBlocks(wb.Sheets[_activeSheetIndex]);
        await Task.Run(() => SimplePdfExporter.ExportDocumentPdf(tmpPdf, baseName, blocks));
        PrintFileViaShell(tmpPdf);
        SetStatus("Opened print dialog for spreadsheet PDF");
    }

    private async Task ExportSpreadsheetPdfAsync()
    {
        if (_activeSpreadsheet is not { Sheets.Count: > 0 } wb) return;
        var baseName = Path.GetFileNameWithoutExtension(_sheetFilePath ?? wb.FileName);
        var target = await DocumentPicker.PickSaveFileAsync(AppWindow.Id, baseName, "PDF Workbook (.pdf)", ".pdf", _lifetime.Token);
        if (string.IsNullOrEmpty(target)) return;

        var blocks = SpreadsheetWorkbook.ExportPdfBlocks(wb.Sheets[_activeSheetIndex]);
        await Task.Run(() => SimplePdfExporter.ExportDocumentPdf(target, baseName, blocks));
        SetStatus($"Exported PDF: {Path.GetFileName(target)}");
    }
}
