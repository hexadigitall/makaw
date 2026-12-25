namespace Makaw.Desktop.Domain;

// Delimited fields are literal text. The adapter never infers dates, types or formulas.
internal sealed class DelimitedSheet(string[][] rows, int columnCount)
{
    internal int RowCount => rows.Length;
    internal int ColumnCount { get; } = columnCount;

    // Null is a missing field (e.g. a ragged row); empty string is a present, empty field.
    internal string? ReadCell(SheetAddress address) => address.Row >= 1 && address.Row <= rows.Length &&
        address.Column >= 1 && address.Column <= rows[address.Row - 1].Length
        ? rows[address.Row - 1][address.Column - 1]
        : null;
}
