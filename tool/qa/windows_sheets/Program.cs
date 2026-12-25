using System.Security.Cryptography;
using System.Text;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;

var suite = new (string Name, Action Check)[]
{
    ("UTF-8 BOM, Unicode and first row is data", () =>
    {
        var sheet = Read("\uFEFFName,Units\r\nCafé 東京,12\r\n");
        Equal(2, sheet.RowCount);
        Equal(2, sheet.ColumnCount);
        Cell(sheet, "A1", "Name");
        Cell(sheet, "A2", "Café 東京");
        Cell(sheet, "B2", "12");
    }),
    ("CSV comma, escaped quotes and embedded CRLF", () =>
    {
        var sheet = Read("\"Cobalt, hinge\",\"He said \"\"go\"\".\",\"Top\r\nBottom\"\r\nAfter,42,");
        Cell(sheet, "A1", "Cobalt, hinge");
        Cell(sheet, "B1", "He said \"go\".");
        Cell(sheet, "C1", "Top\r\nBottom");
        Cell(sheet, "A2", "After");
        Cell(sheet, "C2", "");
    }),
    ("TSV uses tabs; CSV-style quotes retain tabs and newlines", () =>
    {
        var sheet = Read("Name\tData\n1,2,3\t\"One\tTwo\nThree\"", "LAB.TSV");
        Cell(sheet, "A2", "1,2,3");
        Cell(sheet, "B2", "One\tTwo\nThree");
        Equal(2, sheet.ColumnCount);
    }),
    ("No silent delimiter detection", () =>
    {
        var sheet = Read("a;b\nx;y");
        Equal(1, sheet.ColumnCount);
        Cell(sheet, "A2", "x;y");
        Cell(Read("a,b", "Lab.tsv"), "A1", "a,b");
    }),
    ("Ragged rows distinguish missing, explicit empty and quoted empty", () =>
    {
        var sheet = Read("A,B,C\nX\nY,,\"\"");
        Cell(sheet, "B2", null);
        Cell(sheet, "B3", "");
        Cell(sheet, "C3", "");
        Cell(sheet, "D1", null);
    }),
    ("No trimming, type inference, or formula evaluation", () =>
    {
        var sheet = Read(" 00 ,01/02/03,=1+2,TRUE,\"a\uFEFFb \"");
        Cell(sheet, "A1", " 00 ");
        Cell(sheet, "B1", "01/02/03");
        Cell(sheet, "C1", "=1+2");
        Cell(sheet, "D1", "TRUE");
        Cell(sheet, "E1", "a\uFEFFb ");
    }),
    ("Empty file and BOM-only file have no rows", () =>
    {
        foreach (var input in new[] { "", "\uFEFF" })
        {
            var sheet = Read(input);
            Equal(0, sheet.RowCount);
            Equal(0, sheet.ColumnCount);
            Cell(sheet, "A1", null);
        }
    }),
    ("Blank records retain coordinates without a phantom final row", () =>
    {
        var sheet = Read("\r\nA\n\nB\rC\r\n");
        Equal(5, sheet.RowCount);
        Cell(sheet, "A1", "");
        Cell(sheet, "A3", "");
        Cell(sheet, "A4", "B");
        Cell(sheet, "A5", "C");
    }),
    ("Terminal delimiter and literal quote at EOF", () =>
    {
        var sheet = Read("\"\"\"\",");
        Equal(1, sheet.RowCount);
        Cell(sheet, "A1", "\"");
        Cell(sheet, "B1", "");
    }),
    ("Unclosed multiline value rejected with logical row and column", () =>
        Throws<ReaderException>(() => Read("OK,A\r\ncover,\"not\r\nclosed"), "row 2, column 2")),
    ("Bare quote and suffix after a quoted field rejected", () =>
    {
        Throws<ReaderException>(() => Read("X,Y\"q"), "unquoted field");
        Throws<ReaderException>(() => Read("\"Yes\" x"), "after the closing quote");
    }),
    ("Malformed UTF-8 and UTF-16 are not silently decoded", () =>
    {
        Throws<ReaderException>(() => ReadBytes([0xC0, 0xAF]), "not valid UTF-8");
        Throws<ReaderException>(() => ReadBytes([0xFF, 0xFE, 0x41, 0x00]), "not valid UTF-8");
    }),
    ("Unexpected control characters rejected", () =>
        Throws<ReaderException>(() => Read("a,b\0binary"), "unexpected control character")),
    ("No private names, legacy or XLSX routed as delimited text", () =>
    {
        Throws<ReaderException>(() => Read("a,b", "password-export.csv"), "excluded");
        Throws<ReaderException>(() => Read("a,b", "not-text.xlsx"), "Choose a CSV or TSV");
        Throws<ReaderException>(() => Read("a,b", "old.xls"), "Choose a CSV or TSV");
    }),
    ("A1 addresses stay one-based, including maximum worksheet coordinates", () =>
    {
        foreach (var (name, row, column) in new[] { ("A1", 1, 1), ("z99", 99, 26), ("Aa502", 502, 27), ("Iv2", 2, 256), ("XFD1048576", 1048576, 16384) })
        {
            if (!SheetAddress.TryParse(name, out var address)) throw new Exception("Valid address refused.");
            Equal(new SheetAddress(row, column), address);
            Equal(name.ToUpperInvariant(), address.ToString());
        }
        foreach (var name in new[] { "A0", "A01", "1A", "XFE1", "A1048577", "$A$1", "A1 ", "A1\0", "A١", "A+1" })
            Equal(false, SheetAddress.TryParse(name, out _));
    }),
    ("Row limit accepts the boundary and then rejects, never clips", () =>
    {
        var input = string.Concat(Enumerable.Repeat("X\n", DelimitedSheetReader.MaxRows));
        Equal(DelimitedSheetReader.MaxRows, Read(input).RowCount);
        Throws<ReaderException>(() => Read(input + "Y"), "spreadsheet limits");
    }),
    ("Column limit accepts the boundary and then rejects, never clips", () =>
    {
        var input = new string(',', DelimitedSheetReader.MaxColumns - 1);
        var sheet = Read(input);
        Equal(DelimitedSheetReader.MaxColumns, sheet.ColumnCount);
        Cell(sheet, "IV1", "");
        Throws<ReaderException>(() => Read(input + ","), "spreadsheet limits");
    }),
    ("Total fields, including empty fields, obey the budget", () =>
    {
        const int perRow = 120;
        var row = new string(',', perRow - 1) + "\n";
        var input = string.Concat(Enumerable.Repeat(row, DelimitedSheetReader.MaxFields / perRow));
        Equal(DelimitedSheetReader.MaxFields / perRow, Read(input).RowCount);
        Throws<ReaderException>(() => Read(input + "X"), "spreadsheet limits");
    }),
    ("Per-field and decoded character limits", () =>
    {
        var boundary = new string('y', DelimitedSheetReader.MaxFieldCharacters);
        Cell(Read(boundary), "A1", boundary);
        Throws<ReaderException>(() => Read(boundary + "z"), "spreadsheet limits");
        var overflow = string.Concat(Enumerable.Repeat(boundary + "\n", DelimitedSheetReader.MaxCharacters / boundary.Length));
        Throws<ReaderException>(() => Read(overflow), "spreadsheet limits");
    }),
    ("Checks declared and actual bytes; failure preserves position", () =>
    {
        var bytes = new byte[DelimitedSheetReader.MaxBytes + 1];
        using var declared = new MemoryStream(bytes, writable: false) { Position = 3 };
        using var actual = new ReportedSmallStream(bytes) { Position = 1 };
        Throws<ReaderException>(() => DelimitedSheetReader.Read("Lab.csv", declared), "spreadsheet limits");
        Throws<ReaderException>(() => DelimitedSheetReader.Read("Lab.csv", actual), "spreadsheet limits");
        Equal(3L, declared.Position);
        Equal(1L, actual.Position);
    }),
    ("Read-only input, original position and hash preserved", () =>
    {
        var input = Encoding.UTF8.GetBytes("A,B\nfrom same handle,42");
        var hash = SHA256.HashData(input);
        using var stream = new MemoryStream(input, writable: false) { Position = 3 };
        Cell(DelimitedSheetReader.Read("Lab.csv", stream), "A1", "A");
        Cell(DelimitedSheetReader.Read("Lab.csv", stream), "B2", "42");
        Equal(3L, stream.Position);
        Equal(true, hash.SequenceEqual(SHA256.HashData(input)));
    }),
    ("Cancellation before or during reading does not return a partial sheet", () =>
    {
        using var stop = new CancellationTokenSource();
        using var stream = new CancelOnReadStream(Encoding.UTF8.GetBytes("A,B"), stop) { Position = 1 };
        Throws<OperationCanceledException>(() => DelimitedSheetReader.Read("Lab.csv", stream, stop.Token));
        Equal(1L, stream.Position);
        Throws<OperationCanceledException>(() => DelimitedSheetReader.Read("Lab.csv", stream, stop.Token));
        Equal(1, stream.ReadCount);
    }),
};

var passed = 0;
foreach (var test in suite)
{
    try { test.Check(); passed++; Console.WriteLine($"PASS: {test.Name}"); }
    catch (Exception error) { Console.WriteLine($"FAIL: {test.Name} — {error.Message}"); }
}
Console.WriteLine($"RESULT: {passed}/{suite.Length} CSV/TSV host cases passed.");
return passed == suite.Length ? 0 : 1;

static DelimitedSheet Read(string input, string name = "Lab.csv") => ReadBytes(Encoding.UTF8.GetBytes(input), name);
static DelimitedSheet ReadBytes(byte[] input, string name = "Lab.csv")
{
    using var stream = new MemoryStream(input, writable: false);
    return DelimitedSheetReader.Read(name, stream);
}

static void Cell(DelimitedSheet sheet, string name, string? expected)
{
    if (!SheetAddress.TryParse(name, out var address)) throw new Exception("Invalid test address.");
    Equal(expected, sheet.ReadCell(address));
}

static void Equal<T>(T expected, T actual)
{
    if (!EqualityComparer<T>.Default.Equals(expected, actual))
        throw new Exception($"Expected [{expected ?? (object)"missing"}]; observed [{actual ?? (object)"missing"}].");
}

static void Throws<T>(Action action, string? message = null) where T : Exception
{
    try { action(); }
    catch (T error) when (message is null || error.Message.Contains(message, StringComparison.Ordinal)) { return; }
    throw new Exception($"Expected {typeof(T).Name} ({message}).");
}

sealed class ReportedSmallStream(byte[] bytes) : MemoryStream(bytes, writable: false)
{
    public override long Length => 1;
}

sealed class CancelOnReadStream(byte[] bytes, CancellationTokenSource stop) : MemoryStream(bytes, writable: false)
{
    internal int ReadCount { get; private set; }
    public override int Read(Span<byte> buffer)
    {
        ReadCount++;
        stop.Cancel();
        return base.Read(buffer);
    }
}
