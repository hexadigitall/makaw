using Makaw.Desktop.Domain;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private readonly List<TextBlock> _docxText = [];

    private void DisplayDocx(DocxSection section, bool hasOmissions, string position)
    {
        ResetDocxContent();
        foreach (var block in section.Blocks)
        {
            if (block is DocxParagraph paragraph)
                DocxBlocks.Children.Add(MakeDocxText(paragraph.Text, paragraph.HeadingLevel));
            else if (block is DocxTable table)
                DocxBlocks.Children.Add(MakeDocxTable(table));
        }
        DocxMode.Text = hasOmissions ? "Read-only DOCX preview · Some content is not shown." :
            "Read-only DOCX preview · Body text and simple tables, not Word layout.";
        AutomationProperties.SetName(DocxViewport, position);
        DocxViewport.Visibility = Visibility.Visible;
        DocxViewport.ChangeView(0, 0, null, disableAnimation: true);
    }

    private void ResetDocxContent()
    {
        _docxText.Clear();
        DocxBlocks.Children.Clear();
    }

    private TextBlock MakeDocxText(string value, int level = 0, bool headerCell = false)
    {
        var text = new TextBlock
        {
            Text = value, IsTextSelectionEnabled = true,
            TextWrapping = TextWrapping.Wrap,
            FontSize = level == 1 ? 23 : level > 1 ? 18 : 15,
            FontWeight = level != 0 || headerCell ? FontWeights.SemiBold : FontWeights.Normal,
        };
        AutomationProperties.SetAutomationId(text, $"DocxText{_docxText.Count}");
        if (level > 0) AutomationProperties.SetHeadingLevel(text, (AutomationHeadingLevel)level);
        _docxText.Add(text);
        return text;
    }

    private ScrollViewer MakeDocxTable(DocxTable table)
    {
        var columns = table.Rows[0].Cells.Count;
        var minimum = columns * 120d;
        var grid = new Grid { Width = minimum };
        for (var column = 0; column < columns; column++) grid.ColumnDefinitions.Add(new ColumnDefinition());
        var cellStyle = (Style)DocxViewport.Resources["DocxCellStyle"];
        for (var row = 0; row < table.Rows.Count; row++)
        {
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            for (var column = 0; column < columns; column++)
            {
                var text = MakeDocxText(table.Rows[row].Cells[column], headerCell: table.Rows[row].IsHeader);
                AutomationProperties.SetHelpText(text, $"Row {row + 1}, column {column + 1}{(table.Rows[row].IsHeader ? ", header" : "")}");
                var cell = new Border { Style = cellStyle, Child = text };
                Grid.SetRow(cell, row);
                Grid.SetColumn(cell, column);
                grid.Children.Add(cell);
            }
        }
        var scroller = new ScrollViewer
        {
            Content = grid, HorizontalScrollMode = ScrollMode.Enabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            ZoomMode = ZoomMode.Disabled, IsTabStop = true,
        };
        AutomationProperties.SetName(scroller, $"Table: {table.Rows.Count} rows, {columns} columns");
        scroller.SizeChanged += (_, args) => grid.Width = Math.Max(minimum, args.NewSize.Width - 1);
        return scroller;
    }

    private void HighlightDocxMatches(string? query)
    {
        TextBlock? first = null;
        var remaining = 128;
        foreach (var text in _docxText)
        {
            text.TextHighlighters.Clear();
            if (string.IsNullOrEmpty(query) || remaining == 0) continue;
            TextHighlighter? highlight = null;
            for (var start = 0; remaining > 0;)
            {
                var hit = text.Text.IndexOf(query, start, StringComparison.OrdinalIgnoreCase);
                if (hit < 0) break;
                highlight ??= new TextHighlighter();
                highlight.Ranges.Add(new TextRange { StartIndex = hit, Length = query.Length });
                first ??= text;
                remaining--;
                start = hit + query.Length;
            }
            if (highlight is not null) text.TextHighlighters.Add(highlight);
        }
        first?.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false });
    }
}
