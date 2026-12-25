using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Xml.Linq;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Atomic OOXML (.xlsx) and RFC 4180 CSV writer preserving both raw formulas (&lt;f&gt;)
/// and evaluated values (&lt;v&gt; / inlineStr) for full Excel and Google Sheets compatibility.
/// </summary>
internal static class XlsxWorkbookWriter
{
    private static readonly XNamespace MainNs = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
    private static readonly XNamespace RelNs = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";

    internal static void SaveXlsx(string path, SpreadsheetWorkbook workbook)
    {
        workbook.EvaluateAll();
        var sheetsCount = workbook.Sheets.Count;

        var contentTypes = new StringBuilder();
        contentTypes.AppendLine(@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>");
        contentTypes.AppendLine(@"<Types xmlns=""http://schemas.openxmlformats.org/package/2006/content-types"">");
        contentTypes.AppendLine(@"  <Default Extension=""rels"" ContentType=""application/vnd.openxmlformats-package.relationships+xml""/>");
        contentTypes.AppendLine(@"  <Default Extension=""xml"" ContentType=""application/xml""/>");
        contentTypes.AppendLine(@"  <Override PartName=""/xl/workbook.xml"" ContentType=""application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml""/>");
        for (var i = 1; i <= sheetsCount; i++)
        {
            contentTypes.AppendLine($@"  <Override PartName=""/xl/worksheets/sheet{i}.xml"" ContentType=""application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml""/>");
        }
        contentTypes.AppendLine(@"</Types>");

        const string rootRels = @"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">
  <Relationship Id=""rId1"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"" Target=""xl/workbook.xml""/>
</Relationships>";

        var wbXml = new XDocument(
            new XDeclaration("1.0", "UTF-8", "yes"),
            new XElement(MainNs + "workbook",
                new XAttribute(XNamespace.Xmlns + "r", RelNs),
                new XElement(MainNs + "sheets",
                    workbook.Sheets.Select((s, idx) => new XElement(MainNs + "sheet",
                        new XAttribute("name", s.Name),
                        new XAttribute("sheetId", idx + 1),
                        new XAttribute(RelNs + "id", $"rId{idx + 1}"))))));

        var wbRelsSb = new StringBuilder();
        wbRelsSb.AppendLine(@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>");
        wbRelsSb.AppendLine(@"<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">");
        for (var i = 1; i <= sheetsCount; i++)
        {
            wbRelsSb.AppendLine($@"  <Relationship Id=""rId{i}"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet"" Target=""worksheets/sheet{i}.xml""/>");
        }
        wbRelsSb.AppendLine(@"</Relationships>");

        var tmpPath = $"{path}.{Guid.NewGuid():N}.tmp";
        try
        {
            using (var fs = new FileStream(tmpPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            using (var zip = new ZipArchive(fs, ZipArchiveMode.Create, leaveOpen: false))
            {
                WriteText(zip, "[Content_Types].xml", contentTypes.ToString());
                WriteText(zip, "_rels/.rels", rootRels);
                WriteText(zip, "xl/_rels/workbook.xml.rels", wbRelsSb.ToString());
                var wbEntry = zip.CreateEntry("xl/workbook.xml");
                using (var s = wbEntry.Open()) wbXml.Save(s);

                for (var i = 0; i < sheetsCount; i++)
                {
                    var sheetDoc = BuildWorksheetXml(workbook.Sheets[i]);
                    var entry = zip.CreateEntry($"xl/worksheets/sheet{i + 1}.xml");
                    using var stream = entry.Open();
                    sheetDoc.Save(stream);
                }
            }
            File.Move(tmpPath, path, overwrite: true);
        }
        catch
        {
            try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
            throw;
        }
    }

    internal static void ExportCsv(string path, SpreadsheetSheet sheet)
    {
        var maxRow = sheet.RawInputs.Keys.Select(k => k.Row).DefaultIfEmpty(1).Max();
        var maxCol = sheet.RawInputs.Keys.Select(k => k.Col).DefaultIfEmpty(1).Max();
        var sb = new StringBuilder();
        for (var r = 1; r <= maxRow; r++)
        {
            var rowCells = new string[maxCol];
            for (var c = 1; c <= maxCol; c++)
            {
                var v = sheet.GetDisplay(r, c);
                rowCells[c - 1] = EscapeCsv(v);
            }
            sb.AppendLine(string.Join(',', rowCells));
        }
        File.WriteAllText(path, sb.ToString(), new UTF8Encoding(false));
    }

    private static string EscapeCsv(string value)
    {
        if (value.Contains('"') || value.Contains(',') || value.Contains('\n') || value.Contains('\r'))
            return $"\"{value.Replace("\"", "\"\"", StringComparison.Ordinal)}\"";
        return value;
    }

    private static XDocument BuildWorksheetXml(SpreadsheetSheet sheet)
    {
        var rowGroups = sheet.RawInputs
            .OrderBy(kv => kv.Key.Row)
            .ThenBy(kv => kv.Key.Col)
            .GroupBy(kv => kv.Key.Row);

        var rows = new List<XElement>();
        foreach (var group in rowGroups)
        {
            var rowEl = new XElement(MainNs + "row", new XAttribute("r", group.Key));
            foreach (var ((r, c), raw) in group)
            {
                var cellRef = $"{SpreadsheetWorkbook.ColumnName(c)}{r}";
                var disp = sheet.GetDisplay(r, c);
                if (raw.StartsWith('='))
                {
                    var cellEl = new XElement(MainNs + "c",
                        new XAttribute("r", cellRef),
                        new XElement(MainNs + "f", raw[1..]));
                    if (double.TryParse(disp, NumberStyles.Float, CultureInfo.InvariantCulture, out _))
                        cellEl.Add(new XElement(MainNs + "v", disp));
                    else
                    {
                        cellEl.SetAttributeValue("t", "str");
                        cellEl.Add(new XElement(MainNs + "v", disp));
                    }
                    rowEl.Add(cellEl);
                }
                else if (double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out var num) && double.IsFinite(num))
                {
                    rowEl.Add(new XElement(MainNs + "c",
                        new XAttribute("r", cellRef),
                        new XElement(MainNs + "v", num.ToString(CultureInfo.InvariantCulture))));
                }
                else
                {
                    rowEl.Add(new XElement(MainNs + "c",
                        new XAttribute("r", cellRef),
                        new XAttribute("t", "inlineStr"),
                        new XElement(MainNs + "is", new XElement(MainNs + "t", raw))));
                }
            }
            rows.Add(rowEl);
        }

        return new XDocument(
            new XDeclaration("1.0", "UTF-8", "yes"),
            new XElement(MainNs + "worksheet", new XElement(MainNs + "sheetData", rows)));
    }

    private static void WriteText(ZipArchive zip, string name, string content)
    {
        var entry = zip.CreateEntry(name);
        using var sw = new StreamWriter(entry.Open(), new UTF8Encoding(false));
        sw.Write(content);
    }
}
