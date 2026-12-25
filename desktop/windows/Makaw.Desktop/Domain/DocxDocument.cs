namespace Makaw.Desktop.Domain;

internal abstract record DocxBlock
{
    public abstract IEnumerable<string> TextRuns { get; }
    public abstract int VisualUnits { get; }
}

internal sealed record DocxParagraph(string Text, int HeadingLevel) : DocxBlock
{
    public override IEnumerable<string> TextRuns { get { yield return Text; } }
    public override int VisualUnits => 1;
}

internal sealed record DocxImage(byte[] Bytes, string FileName, string AltText = "Figure") : DocxBlock
{
    public override IEnumerable<string> TextRuns { get { yield break; } }
    public override int VisualUnits => 4;
}

internal sealed record DocxRow(IReadOnlyList<string> Cells, bool IsHeader);

internal sealed record DocxTable(IReadOnlyList<DocxRow> Rows) : DocxBlock
{
    public override IEnumerable<string> TextRuns => Rows.SelectMany(row => row.Cells);
    public override int VisualUnits => Rows.Count * Rows[0].Cells.Count;
}

internal sealed record DocxSection(IReadOnlyList<DocxBlock> Blocks)
{
    public IEnumerable<string> TextRuns => Blocks.SelectMany(block => block.TextRuns);
}

internal sealed record DocxDocument(
    IReadOnlyList<DocxSection> Sections,
    bool HasOmissions,
    DocPageLayout? Layout = null,
    IReadOnlyList<DocxFootnote>? Footnotes = null,
    string? CitationsJson = null,
    IReadOnlyList<DocxComment>? Comments = null)
{
    // Match whole runs of visible paragraph/cell text, but never across separate blocks.
    // The Reader invokes this with a 1-based starting position and wraps once.
    internal int? Find(string query, int start, CancellationToken cancellationToken, bool forward = true)
    {
        if (string.IsNullOrWhiteSpace(query)) return null;
        for (var offset = 0; offset < Sections.Count; offset++)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var index = forward
                ? (start - 1 + offset) % Sections.Count
                : ((start - 1 - offset) % Sections.Count + Sections.Count) % Sections.Count;
            if (Sections[index].TextRuns.Any(text => text.Contains(query, StringComparison.OrdinalIgnoreCase))) return index + 1;
        }
        return null;
    }
}
