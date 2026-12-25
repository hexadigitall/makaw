using System.Globalization;

namespace Makaw.Desktop.Domain;

// Worksheet coordinates are one-based, independent of the viewport or stored cells.
internal readonly record struct SheetAddress(int Row, int Column)
{
    internal const int LastRow = 1_048_576;
    internal const int LastColumn = 16_384;

    internal static bool TryParse(ReadOnlySpan<char> text, out SheetAddress address)
    {
        address = default;
        if (text.Length is < 2 or > 10) return false;
        var split = 0;
        var column = 0;
        while (split < text.Length && char.IsAsciiLetter(text[split]))
        {
            column = column * 26 + char.ToUpperInvariant(text[split++]) - 'A' + 1;
            if (column > LastColumn) return false;
        }
        if (column == 0 || split == text.Length || text[split] == '0' ||
            !int.TryParse(text[split..], NumberStyles.None, CultureInfo.InvariantCulture, out var row) ||
            row is < 1 or > LastRow) return false;
        // NumberStyles.None still permits a trailing U+0000. Only ASCII A1 is accepted.
        foreach (var digit in text[split..]) if (!char.IsAsciiDigit(digit)) return false;
        address = new(row, column);
        return true;
    }

    internal static string ColumnLabel(int column)
    {
        if (column is < 1 or > LastColumn) throw new ArgumentOutOfRangeException(nameof(column));
        Span<char> buffer = stackalloc char[3];
        var start = buffer.Length;
        for (var n = column; n > 0; n /= 26)
        {
            n--;
            buffer[--start] = (char)('A' + n % 26);
        }
        return new string(buffer[start..]);
    }

    public override string ToString() => ColumnLabel(Column) + Row.ToString(CultureInfo.InvariantCulture);
}
