using System.IO.Compression;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record XlsxSheet(
    string Name,
    int RowCount,
    int ColumnCount,
    IReadOnlyDictionary<(int Row, int Col), string> Cells,
    IReadOnlyDictionary<(int Row, int Col), string>? Formulas = null)
{
    internal string? ReadCell(int row, int col) => Cells.GetValueOrDefault((row, col));
    internal string? ReadFormula(int row, int col) => Formulas?.GetValueOrDefault((row, col));
}

internal sealed record XlsxWorkbook(string FileName, IReadOnlyList<XlsxSheet> Sheets);

internal static class XlsxWorkbookReader
{
    private const int MaxEntryBytes = 16 * 1024 * 1024;
    private const int MaxSheets = 32;
    private const int MaxRowsPerSheet = 5000;
    private const int MaxColsPerSheet = 200;

    private static readonly XNamespace MainNs = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
    private static readonly XNamespace RelNs = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    private static readonly XNamespace PkgRelNs = "http://schemas.openxmlformats.org/package/2006/relationships";

    internal static XlsxWorkbook Read(string fileName, Stream source, CancellationToken token = default)
    {
        token.ThrowIfCancellationRequested();
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules. Choose another spreadsheet.");

        try
        {
            using var archive = new ZipArchive(source, ZipArchiveMode.Read, leaveOpen: true);
            var sharedStrings = ReadSharedStrings(archive, token);
            var rels = ReadRelationships(archive, token);

            var workbookEntry = archive.GetEntry("xl/workbook.xml")
                ?? throw new ReaderException("Workbook metadata missing in this XLSX file.");
            var wbDoc = ReadXml(workbookEntry, token);

            var sheets = new List<XlsxSheet>();
            foreach (var sheetEl in wbDoc.Descendants(MainNs + "sheet").Take(MaxSheets))
            {
                token.ThrowIfCancellationRequested();
                var name = sheetEl.Attribute("name")?.Value?.Trim();
                if (string.IsNullOrEmpty(name)) name = $"Sheet {sheets.Count + 1}";

                var rid = sheetEl.Attribute(RelNs + "id")?.Value;
                if (string.IsNullOrEmpty(rid) || !rels.TryGetValue(rid, out var target)) continue;

                var entryPath = NormalizeZipTarget(target);
                var entry = archive.GetEntry(entryPath);
                if (entry is null) continue;

                sheets.Add(ReadSheet(name, entry, sharedStrings, token));
            }

            if (sheets.Count == 0)
                throw new ReaderException("No readable worksheets were found in this XLSX workbook.");

            return new XlsxWorkbook(fileName, sheets);
        }
        catch (Exception ex) when (ex is InvalidDataException or XmlException or IOException)
        {
            throw new ReaderException("Makaw couldn’t read this XLSX workbook cleanly. The file may be corrupted or unsupported.");
        }
    }

    private static List<string> ReadSharedStrings(ZipArchive archive, CancellationToken token)
    {
        var list = new List<string>();
        var entry = archive.GetEntry("xl/sharedStrings.xml");
        if (entry is null) return list;

        var doc = ReadXml(entry, token);
        foreach (var si in doc.Descendants(MainNs + "si"))
        {
            token.ThrowIfCancellationRequested();
            var value = string.Concat(si.Descendants(MainNs + "t").Select(t => t.Value));
            list.Add(value);
        }
        return list;
    }

    private static Dictionary<string, string> ReadRelationships(ZipArchive archive, CancellationToken token)
    {
        var map = new Dictionary<string, string>(StringComparer.Ordinal);
        var entry = archive.GetEntry("xl/_rels/workbook.xml.rels");
        if (entry is null) return map;

        var doc = ReadXml(entry, token);
        foreach (var rel in doc.Descendants(PkgRelNs + "Relationship"))
        {
            token.ThrowIfCancellationRequested();
            var id = rel.Attribute("Id")?.Value;
            var target = rel.Attribute("Target")?.Value;
            if (!string.IsNullOrEmpty(id) && !string.IsNullOrEmpty(target)) map[id] = target;
        }
        return map;
    }

    private static XlsxSheet ReadSheet(string name, ZipArchiveEntry entry, IReadOnlyList<string> sharedStrings, CancellationToken token)
    {
        var doc = ReadXml(entry, token);
        var cells = new Dictionary<(int Row, int Col), string>();
        var formulas = new Dictionary<(int Row, int Col), string>();
        var maxRow = 0;
        var maxCol = 0;

        foreach (var rowEl in doc.Descendants(MainNs + "row"))
        {
            token.ThrowIfCancellationRequested();
            var explicitRow = int.TryParse(rowEl.Attribute("r")?.Value, out var rVal) ? rVal : maxRow + 1;
            if (explicitRow > MaxRowsPerSheet) break;

            var colFallback = 0;
            foreach (var cellEl in rowEl.Elements(MainNs + "c"))
            {
                var cellRef = cellEl.Attribute("r")?.Value;
                var (row, col) = ParseCellAddress(cellRef, explicitRow, ++colFallback);
                if (row is < 1 or > MaxRowsPerSheet || col is < 1 or > MaxColsPerSheet) continue;

                var fText = cellEl.Element(MainNs + "f")?.Value;
                if (!string.IsNullOrWhiteSpace(fText))
                {
                    formulas[(row, col)] = fText.StartsWith('=') ? fText : "=" + fText;
                    if (row > maxRow) maxRow = row;
                    if (col > maxCol) maxCol = col;
                }

                var value = ExtractCellValue(cellEl, sharedStrings);
                if (value.Length > 0)
                {
                    cells[(row, col)] = value;
                    if (row > maxRow) maxRow = row;
                    if (col > maxCol) maxCol = col;
                }
            }
        }

        return new XlsxSheet(name, Math.Max(1, maxRow), Math.Max(1, maxCol), cells, formulas);
    }

    private static string ExtractCellValue(XElement cellEl, IReadOnlyList<string> sharedStrings)
    {
        var type = cellEl.Attribute("t")?.Value ?? "";
        if (type == "inlineStr")
        {
            return string.Concat(cellEl.Descendants(MainNs + "t").Select(t => t.Value));
        }

        var v = cellEl.Element(MainNs + "v")?.Value;
        if (v is null) return "";

        return type switch
        {
            "s" => int.TryParse(v, out var idx) && idx >= 0 && idx < sharedStrings.Count ? sharedStrings[idx] : "",
            "b" => v == "1" ? "TRUE" : "FALSE",
            _ => v,
        };
    }

    private static (int Row, int Col) ParseCellAddress(string? reference, int fallbackRow, int fallbackCol)
    {
        if (string.IsNullOrEmpty(reference)) return (fallbackRow, fallbackCol);
        var col = 0;
        var row = 0;
        foreach (var ch in reference)
        {
            if (ch is >= 'A' and <= 'Z') col = col * 26 + (ch - 'A' + 1);
            else if (ch is >= 'a' and <= 'z') col = col * 26 + (ch - 'a' + 1);
            else if (ch is >= '0' and <= '9') row = row * 10 + (ch - '0');
        }
        return (row > 0 ? row : fallbackRow, col > 0 ? col : fallbackCol);
    }

    private static string NormalizeZipTarget(string target)
    {
        var trimmed = target.Replace('\\', '/').TrimStart('/');
        return trimmed.StartsWith("xl/", StringComparison.OrdinalIgnoreCase) ? trimmed : $"xl/{trimmed}";
    }

    private static XDocument ReadXml(ZipArchiveEntry entry, CancellationToken token)
    {
        if (entry.Length > MaxEntryBytes)
            throw new ReaderException("Worksheet XML exceeds the 16 MB safety limit.");

        using var stream = entry.Open();
        using var ms = new MemoryStream();
        var buffer = new byte[16 * 1024];
        var total = 0;
        while (true)
        {
            token.ThrowIfCancellationRequested();
            var read = stream.Read(buffer, 0, buffer.Length);
            if (read == 0) break;
            total += read;
            if (total > MaxEntryBytes)
                throw new ReaderException("Worksheet XML exceeds the 16 MB safety limit.");
            ms.Write(buffer, 0, read);
        }
        ms.Position = 0;
        return XDocument.Load(ms, LoadOptions.None);
    }
}
